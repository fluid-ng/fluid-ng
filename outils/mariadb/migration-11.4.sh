#!/bin/bash
# migration-11.4.sh: MariaDB 10.1 to 11.4 on a Zimbra mailbox node, around fluid-ng-installer upgrade
# (docs/migration-mariadb-11.4.md). As root, on the node:
#   migration-11.4.sh check     read only, any time before the window: what the migration will need
#   migration-11.4.sh before    after prepare-upgrade and the snapshot: readings, logical backup, my.cnf, slow
#                               shutdown of 10.1, cold copy of the datadir, then the marker that 'upgrade' asks for
#   migration-11.4.sh after     after upgrade, before reopen: MariaDB restarted alone, its checks, the readings
#                               compared with those of before, then Zimbra started again
#   migration-11.4.sh abandon   only before 'upgrade': my.cnf back as it was, the marker removed; then reopen
#   migration-11.4.sh cleanup   some days after reopen: the copy, the dumps and the secrets removed
#   migration-11.4.sh status    what is installed, the state files, the marker, the last results
# MDB_WORK: the work directory, /var/tmp/migration-mariadb-11.4 by default (root, 0700). Each command but check and
# status writes <command>.log and a one-line <command>.fin there.
set -uo pipefail
umask 077
HERE=$(cd "$(dirname "$0")" && pwd)
ZIMBRA=/opt/zimbra
W=${MDB_WORK:-/var/tmp/migration-mariadb-11.4}
SEC=$W/secret
COPY=$W/copie-10.1
MARK=$ZIMBRA/db/mariadb-11.marque
ZD=$ZIMBRA/data/tmp/migration-mariadb          # zimbra's: the options file mariadb-upgrade reads, run as zimbra
DBUSER=zimbra
R_CNF=$SEC/root.cnf U_CNF=$SEC/compte.cnf Z_CNF=$ZD/root.cnf
CMD=${1:-}
NFAIL=0 NALERT=0
FIN=""                                          # the .fin file of the command, once its directory exists
TEE_PID=""                                      # the tee that copies the output into <command>.log

say() { echo "$*"; }
step() { echo; echo "== $(date '+%F %T') $*"; }
fail() { echo "FAIL $*"; NFAIL=$((NFAIL + 1)); }
alert() { echo "ALERT $*"; NALERT=$((NALERT + 1)); }
finish() { # $1 the result line; exit 0 if it starts with "ok"
  echo; echo "$1"
  [ -z "$FIN" ] || echo "$1" > "$FIN"
  if [ -n "$TEE_PID" ]; then exec > /dev/null 2>&1; wait "$TEE_PID" 2> /dev/null; fi # its last lines written
  case $1 in ok*) exit 0 ;; *) exit 1 ;; esac
}
die() { echo "STOP: $*"; finish "arrêt $CMD : $*"; }
cleanup_secrets() { rm -f "$R_CNF" "$U_CNF"; rm -rf "$ZD"; }
. "$HERE/mdb-commun.sh"

# --- Zimbra's side -------------------------------------------------------------------------------------------
as_zimbra() { su - "$DBUSER" -c "$1"; }
lc() { as_zimbra "$ZIMBRA/bin/zmlocalconfig -x -m nokey $1" 2> /dev/null; }       # a value of localconfig, never a secret
lc_secret() { as_zimbra "$ZIMBRA/bin/zmlocalconfig -s -m nokey $1" 2> /dev/null; } # a password, kept in a variable only
load_config() {
  [ "$(id -u)" = 0 ] || die "run as root"
  [ -d "$ZIMBRA" ] && id "$DBUSER" > /dev/null 2>&1 || die "no Zimbra here ($ZIMBRA, account $DBUSER)"
  dpkg-query -W -f '${Status}' zimbra-store 2> /dev/null | grep -q 'install ok installed' \
    || die "zimbra-store is not installed: this is not a mailbox node, it has no MariaDB database to migrate"
  DATA=$(lc mysql_data_directory); DATA=${DATA:-$ZIMBRA/db/data}
  MYCNF=$(lc mysql_mycnf); MYCNF=${MYCNF:-$ZIMBRA/conf/my.cnf}
  SOCK=$(lc mysql_socket); SOCK=${SOCK:-$ZIMBRA/data/tmp/mysql/mysql.sock}
  PIDF=$(lc mysql_pidfile); PIDF=${PIDF:-$ZIMBRA/log/mysql.pid}
  ERRLOG=$(lc mysql_errlogfile); ERRLOG=${ERRLOG:-$ZIMBRA/log/mysql_error.log}
  DBACCOUNT=$(lc zimbra_mysql_user); DBACCOUNT=${DBACCOUNT:-zimbra}
  ANTISPAM=$(lc antispam_mysql_enabled)
  VERSION=$(installed_mariadb); UP=$(upstream_version "$VERSION"); MAJOR=${UP%%.*}
  [ -d "$DATA" ] || die "no datadir at $DATA"
  [ -f "$MYCNF" ] || die "no my.cnf at $MYCNF"
}
secrets() { # the options files, removed when the command ends; $1 = zimbra also writes the one mariadb-upgrade reads
  local p
  install -d -m 700 "$SEC" || die "directory $SEC"
  trap cleanup_secrets EXIT
  p=$(lc_secret mysql_root_password); [ -n "$p" ] || die "mysql_root_password unreadable in the localconfig"
  write_cnf "$p" "$R_CNF" root:root || die "writing $R_CNF"
  p=$(lc_secret zimbra_mysql_password); [ -n "$p" ] || die "zimbra_mysql_password unreadable in the localconfig"
  write_cnf "$p" "$U_CNF" root:root || die "writing $U_CNF"
  unset p
  if [ "${1:-}" = zimbra ]; then
    # A file zimbra reads, not a pipe: a pipe that root opens does not open again under zimbra through /dev/fd.
    install -d -m 700 -o "$DBUSER" -g "$(id -gn "$DBUSER")" "$ZD" && install -m 600 -o "$DBUSER" -g "$(id -gn "$DBUSER")" "$R_CNF" "$Z_CNF" \
      || die "writing $Z_CNF"
  fi
}
work_dir() { # the work directory, and the log of this command in it
  install -d -m 700 "$W" || die "directory $W"
  FIN=$W/$CMD.fin; rm -f "$FIN"
  exec > >(tee -a "$W/$CMD.log") 2>&1
  TEE_PID=$!
  echo "== migration-11.4.sh $CMD, $(date '+%F %T'), mdb-commun.sh $(sha256sum "$HERE/mdb-commun.sh" | cut -c1-16)"
}
free_bytes() { # free bytes on the filesystem of $1, or of its nearest existing parent
  local p=$1
  while [ ! -e "$p" ]; do p=$(dirname "$p"); done
  df -P -B1 "$p" | awk 'NR == 2 {print $4}'
}
gib() { awk -v b="$1" 'BEGIN {printf "%.1f GiB", b / 1073741824}'; }

# What before and after need, checked by check, and again by before.
node_checks() { # $1 = die (before) or fail (check)
  local how=$1 size need free largest odd
  say "zimbra-mariadb : ${VERSION:-absent} ; tables : $(tables_version || true)"
  [ -n "$VERSION" ] || $how "zimbra-mariadb is not installed"
  case $ANTISPAM in [Tt][Rr][Uu][Ee]) $how "the antispam MariaDB database is active (antispam_mysql_enabled): outside the scope of this document" ;; esac
  upgrade_state | sed 's/^/   /'
  [ ! -e "$DATA/mariadb_upgrade_info" ] || $how "mariadb_upgrade_info already exists: the tables have seen a MariaDB 11"
  [ -e "$DATA/mysql_upgrade_info" ] || say "   mysql_upgrade_info absent : prepare-upgrade will write it, at the server's version, before stopping Zimbra"
  odd=$(find "$DATA" ! -type f ! -type d | head -n 3)
  [ -z "$odd" ] || $how "the datadir holds something other than files and directories (links?): $(printf '%s ' $odd)"
  size=$(du -sb "$DATA" | cut -f1); need=$((2 * size + 1073741824)); free=$(free_bytes "$W")
  say "datadir : $(gib "$size") ; $W : $(gib "$free") free, needs 2 × the datadir + 1 GiB, i.e. $(gib "$need") (the cold copy and the dumps)"
  [ "$free" -ge "$need" ] || $how "not enough space for $W : $(gib "$free") free, $(gib "$need") needed; MDB_WORK can point to another disk"
  largest=$(find "$DATA" -type f -printf '%s\n' | sort -n | tail -n 1); free=$(free_bytes "$DATA")
  [ "$free" -ge $((${largest:-0} + ${largest:-0} / 5)) ] || alert "near the datadir : $(gib "$free") free, the largest file is $(gib "${largest:-0}") : mariadb-upgrade may rebuild a table next to it"
  while IFS= read -r k; do
    [ -n "$k" ] && alert "my.cnf : $k is not a zmmycnf option, to check against MariaDB 11.4 before the window (an unknown option keeps it from starting)"
  done < <(mycnf_foreign_keys)
}

cmd_check() {
  load_config
  step "the node"
  if [ "${MAJOR:-0}" -ge 11 ] 2> /dev/null; then finish "ok check : zimbra-mariadb is already at $VERSION, nothing to migrate"; fi
  node_checks fail
  step "the server"
  if [ -n "$(server_pids)" ]; then
    SEC=$(mktemp -d); R_CNF=$SEC/root.cnf U_CNF=$SEC/compte.cnf
    secrets
    say "sql_mode : $(sql -e 'SELECT @@GLOBAL.sql_mode') (zmmycnf's : $EXPECTED_SQL_MODE)"
    [ "$(sql -e 'SELECT @@GLOBAL.sql_mode')" = "$EXPECTED_SQL_MODE" ] \
      || alert "sql_mode is not zmmycnf's: an administrator changed it, before will write theirs into my.cnf"
    say "explicit_defaults_for_timestamp : $(sql -e 'SELECT @@GLOBAL.explicit_defaults_for_timestamp')"
    say "mailbox databases : $(sql -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name LIKE 'mboxgroup%'") ; tables : $(sql -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema NOT IN ($APP_EXCL)")"
    rm -rf "$SEC"
  else
    say "MariaDB stopped : sql_mode and the accounts will be read in before"
  fi
  step "the marker"
  if [ -e "$MARK" ]; then alert "a marker already exists ($MARK): $(mark_ok || true)"; else say "no marker"; fi
  [ ! -e "$COPY" ] || fail "a cold copy already exists at $COPY"
  [ ! -e "$MYCNF.pre-mariadb-11.4" ] || fail "$MYCNF.pre-mariadb-11.4 exists: a previous run was not abandoned (abandon puts it back)"
  if [ "$NFAIL" = 0 ]; then finish "ok check : $NALERT ALERT"; else finish "échec check : $NFAIL FAIL, $NALERT ALERT"; fi
}

cmd_before() {
  local cur end
  load_config
  [ "$MAJOR" = 10 ] || die "zimbra-mariadb is ${VERSION:-absent}, not 10: 'before' comes before 'upgrade'"
  # zimbra_daemons also matches the brief java a zimbra crontab job spawns, so confirm over a bounded window rather
  # than at a single glance (docs/migration-mariadb-11.4.md), which a passing zmstatuslog would trip.
  zimbra_down_within zimbra_daemons "$MIGRATION_DOWN_TRIES" "$MIGRATION_DOWN_NAP" \
    || die "Zimbra is running ($(printf '%s' "$ZIMBRA_DAEMONS_LAST" | tr '\n' ' ')) : prepare-upgrade first, which closes access and stops it"
  [ -f "$DATA/mysql_upgrade_info" ] || die "no mysql_upgrade_info : prepare-upgrade writes it before stopping Zimbra, run it first"
  [ ! -e "$MARK" ] || die "a marker already exists ($MARK): status, or abandon to start over"
  [ ! -e "$COPY" ] || die "a cold copy already exists at $COPY : a previous run ; abandon then cleanup --force, or MDB_WORK elsewhere"
  [ ! -e "$MYCNF.pre-mariadb-11.4" ] || die "$MYCNF.pre-mariadb-11.4 exists : a previous run was not abandoned (abandon puts it back)"
  [ -z "$(server_pids)" ] || die "a MariaDB server is running : a previous run stopped on the way ; abandon stops it"
  work_dir
  step "checks"
  node_checks die
  secrets

  step "MariaDB 10 alone"
  server_start 10

  step "readings"
  readings avant
  step "logical backups"
  dumps

  step "my.cnf: sql_mode and explicit_defaults_for_timestamp"
  # MariaDB 11.4 has a stricter sql_mode by default, and explicit_defaults_for_timestamp at 1. The values of 10.1
  # go into my.cnf: the ones zmmycnf writes on a new installation (zm-core-utils 0011), or the administrator's.
  cur=$(sql -e 'SELECT @@GLOBAL.sql_mode')
  [[ $cur =~ ^[A-Z_,]*$ ]] || die "sql_mode unreadable : '$cur'"
  if [ "$cur" = "$EXPECTED_SQL_MODE" ]; then say "sql_mode of 10.1 : $cur, zmmycnf's"
  else alert "sql_mode of 10.1 : '$cur', not zmmycnf's ($EXPECTED_SQL_MODE) : an administrator changed it, theirs is the one written"; fi
  # zminiutil rewrites its backup at each call: the first keeps the original my.cnf, the second goes elsewhere.
  as_zimbra "$ZIMBRA/libexec/zminiutil --backup=.pre-mariadb-11.4 --set --section=mysqld --key=sql_mode --value=$cur $MYCNF" \
    && as_zimbra "$ZIMBRA/libexec/zminiutil --backup=.migration-11.4 --set --section=mysqld --key=explicit_defaults_for_timestamp --value=0 $MYCNF" \
    && rm -f "$MYCNF.migration-11.4" || die "zminiutil on $MYCNF"
  [ "$(mycnf_value sql_mode)" = "$cur" ] && [ "$(mycnf_value explicit_defaults_for_timestamp)" = 0 ] && [ -f "$MYCNF.pre-mariadb-11.4" ] \
    || die "my.cnf : the two lines are not written as expected"
  say "my.cnf : sql_mode = $cur, explicit_defaults_for_timestamp = 0 ; the original at $MYCNF.pre-mariadb-11.4"

  step "slow shutdown"
  server_stop slow
  end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  stat -c %s "$ERRLOG" > "$W/journal-depart.txt" 2> /dev/null || echo 0 > "$W/journal-depart.txt"

  step "cold copy"
  cold_copy

  step "the marker"
  mark_write "$(tables_version)" "$end"
  mark_ok > "$W/marque-controle.txt" || die "the marker written does not pass its own rules: $(cat "$W/marque-controle.txt")"
  sed 's/^/   /' "$MARK"
  finish "ok before : 10.1 stopped slowly, cold copy verified, marker set; now run fluid-ng-installer upgrade, without rebooting the machine or starting Zimbra"
}

cmd_after() {
  local tv up since n t
  load_config
  [ -f "$W/vars-avant.txt" ] || die "no readings from before in $W"
  [ "$MAJOR" = 11 ] || die "zimbra-mariadb is ${VERSION:-absent}: 'upgrade' did not install 11"
  work_dir
  secrets zimbra

  step "the state of the tables"
  upgrade_state | sed 's/^/   /'
  tv=$(tables_version); up=$UP
  [ -f "$DATA/mariadb_upgrade_info" ] || fail "no mariadb_upgrade_info: mariadb-upgrade did not finish under upgrade"
  [[ $tv == "$up"* ]] || fail "the tables say '$tv', zimbra-mariadb is at $up"
  [ ! -f "$DATA/mariadb_upgrade_info" ] || [ "$(stat -c %U "$DATA/mariadb_upgrade_info")" = "$DBUSER" ] \
    || alert "mariadb_upgrade_info is not owned by $DBUSER : the next mariadb-upgrade, run as $DBUSER, will not be able to write it (chown $DBUSER)"
  [ ! -e "$DATA/mysql_upgrade_info" ] || say "   mysql_upgrade_info is also there : 11.4 reads only mariadb_upgrade_info"

  step "MariaDB's log since before"
  LOG_MARK=$(cat "$W/journal-depart.txt" 2> /dev/null || echo 0)
  journal
  n=$(log_count -i 'unknown (variable|option)'); [ "$n" = 0 ] || fail "$n line(s) 'unknown variable': a my.cnf option that 11.4 refuses"
  [ "$(log_count -i 'crash recovery|starting recovery|not shut ?down normally')" = 0 ] || fail "crash recovery in the log"
  say "[ERROR] of the first start, before mariadb-upgrade (the system tables of 10.1, expected) :"
  log_since | grep -E '\[ERROR\]' | sed -E 's/^[0-9-]+ +[0-9:]+ +[0-9]+ +//' | sort | uniq -c | sort -rn | head -n 10 | sed 's/^/   /' | clean_out

  step "Zimbra stopped, MariaDB alone"
  as_zimbra "$ZIMBRA/bin/zmcontrol stop" > "$W/zmcontrol-stop.txt" 2>&1
  zimbra_down_within zimbra_daemons 11 3 \
    || die "Zimbra does not stop ($(printf '%s' "$ZIMBRA_DAEMONS_LAST" | tr '\n' ' '))"
  server_start 11
  [ "$(log_count '\[ERROR\]')" = 0 ] || { log_errors 10; fail "[ERROR] at the start of 11.4 after mariadb-upgrade"; }

  step "checks"
  check_base
  step "readings compared with those of before"
  readings apres
  compare_readings avant apres

  step "Zimbra restarted"
  server_stop normal
  since=$(stat -c %s "$ZIMBRA/log/mailbox.log" 2> /dev/null || echo 0)
  as_zimbra "$ZIMBRA/bin/zmcontrol start" > "$W/zmcontrol-start.txt" 2>&1
  for t in $(seq 1 60); do
    as_zimbra "$ZIMBRA/bin/zmcontrol status" > "$W/zmcontrol-status.txt" 2>&1 && break
    sleep 5
  done
  n=$(grep -ciE 'stopped|not running' "$W/zmcontrol-status.txt" || true)
  [ "$n" = 0 ] && say "zmcontrol status : $(count -i 'running' < "$W/zmcontrol-status.txt") services running" \
    || { fail "zmcontrol status: $n service(s) stopped"; grep -iE 'stopped|not running' "$W/zmcontrol-status.txt" | sed 's/^/   /'; }
  sleep 30
  n=$( (tail -c +$((since + 1)) "$ZIMBRA/log/mailbox.log" 2> /dev/null || true) | count 'SQLException|SQLSyntaxErrorException|SQLNonTransientConnectionException')
  [ "$n" = 0 ] && say "mailbox.log depuis le démarrage : aucune erreur SQL" || alert "mailbox.log depuis le démarrage : $n ligne(s) d'erreur SQL, à lire"

  if [ "$NFAIL" = 0 ]; then
    rm -f "$MARK"
    finish "ok after : MariaDB $up, $NALERT ALERT to read ; fluid-ng-installer reopen is the point of no return"
  fi
  finish "échec after : $NFAIL FAIL, $NALERT ALERT ; do not reopen : the way back is the snapshot (docs/migration-mariadb-11.4.md, 'Rollback')"
}

cmd_abandon() {
  load_config
  [ "$MAJOR" = 10 ] || die "zimbra-mariadb is ${VERSION:-absent}: 'upgrade' already installed another MariaDB, the way back is the snapshot"
  # MariaDB may run here (before started the 10.1); the rest must be down. A bounded window, as at before, so a
  # passing zimbra crontab java (zmstatuslog) is not taken for a running Zimbra.
  zimbra_down_within zimbra_daemons_hors_db "$MIGRATION_DOWN_TRIES" "$MIGRATION_DOWN_NAP" \
    || die "Zimbra is running: 'abandon' follows 'before', before 'upgrade'"
  work_dir
  if [ -n "$(server_pids)" ]; then # before stopped on its way, with the 10.1 started
    secrets
    server_stop normal
  fi
  if [ -f "$MYCNF.pre-mariadb-11.4" ]; then
    cp -p "$MYCNF.pre-mariadb-11.4" "$MYCNF" && cmp -s "$MYCNF.pre-mariadb-11.4" "$MYCNF" && rm -f "$MYCNF.pre-mariadb-11.4" \
      || die "putting back $MYCNF"
    say "my.cnf put back as it was before before ran"
  else
    say "no $MYCNF.pre-mariadb-11.4 : my.cnf was not touched"
  fi
  rm -f "$MARK" && say "marker erased"
  finish "ok abandon : fluid-ng-installer reopen restarts the GA in place on 10.1 ; the copy and the dumps stay in $W until cleanup"
}

cmd_cleanup() {
  load_config
  [ "$MAJOR" -ge 11 ] 2> /dev/null || [ "${2:-}" = --force ] || die "zimbra-mariadb is ${VERSION:-absent} : the migration is not done (cleanup --force after an abandon)"
  [ "$MAJOR" -ge 11 ] 2> /dev/null || [ ! -e "$MYCNF.pre-mariadb-11.4" ] || die "$MYCNF.pre-mariadb-11.4 still exists : abandon first, which puts my.cnf back"
  [ ! -e "$MARK" ] || [ "${2:-}" = --force ] || die "the marker is still there: 'after' did not finish"
  grep -q '^ok' "$W/after.fin" 2> /dev/null || [ "${2:-}" = --force ] || die "after did not finish 'ok' ($W/after.fin)"
  rm -rf "$W" "$ZD" && rm -f "$MYCNF.pre-mariadb-11.4" "$MARK" || die "erasing $W"
  finish "ok cleanup : $W, the my.cnf copy and the marker erased"
}

cmd_status() {
  local f
  load_config
  say "zimbra-mariadb : ${VERSION:-absent} ; serveur : $(if [ -n "$(server_pids)" ]; then echo en marche; else echo arrêté; fi)"
  upgrade_state
  if [ -e "$MARK" ]; then
    if r=$(mark_ok); then say "marque : valide"; else say "marque : non valide, $r"; fi
    sed 's/^/   /' "$MARK"
  else say "marque : aucune"; fi
  say "my.cnf : sql_mode = $(mycnf_value sql_mode), explicit_defaults_for_timestamp = $(mycnf_value explicit_defaults_for_timestamp) ; copie .pre-mariadb-11.4 $([ -f "$MYCNF.pre-mariadb-11.4" ] && echo présente || echo absente)"
  if [ -d "$W" ]; then
    say "$W : $(du -sh "$W" 2> /dev/null | cut -f1), copie froide $([ -d "$COPY" ] && echo présente || echo absente)"
    for f in before after abandon; do [ -f "$W/$f.fin" ] && say "   $f : $(cat "$W/$f.fin")"; done
  else say "$W : absent"; fi
  exit 0
}

case $CMD in
  check) cmd_check ;;
  before) cmd_before ;;
  after) cmd_after ;;
  abandon) cmd_abandon ;;
  cleanup) cmd_cleanup "$@" ;;
  status) cmd_status ;;
  *) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 2 ;;
esac
