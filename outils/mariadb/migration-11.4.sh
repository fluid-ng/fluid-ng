#!/bin/bash
# migration-11.4.sh: MariaDB 10.1 to 11.4 on a Zimbra mailbox node, around fluid-ng-installer upgrade
# (docs/migration-mariadb-11.4.md). As root, on the node:
#   migration-11.4.sh check     read only, any time before the window: what the migration will need
#   migration-11.4.sh before    after prepare-upgrade and the snapshot: readings, logical backup, my.cnf, slow
#                               shutdown of 10.1, cold copy of the datadir, then the mark that upgrade asks for
#   migration-11.4.sh after     after upgrade, before reopen: MariaDB restarted alone, its checks, the readings
#                               compared with those of before, then Zimbra started again
#   migration-11.4.sh abandon   before upgrade only: my.cnf back as it was, the mark removed; then reopen
#   migration-11.4.sh cleanup   some days after reopen: the copy, the dumps and the secrets removed
#   migration-11.4.sh status    what is installed, the state files, the mark, the last results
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
fail() { echo "ÉCHEC $*"; NFAIL=$((NFAIL + 1)); }
alert() { echo "ALERTE $*"; NALERT=$((NALERT + 1)); }
finish() { # $1 the result line; exit 0 if it starts with « ok »
  echo; echo "$1"
  [ -z "$FIN" ] || echo "$1" > "$FIN"
  if [ -n "$TEE_PID" ]; then exec > /dev/null 2>&1; wait "$TEE_PID" 2> /dev/null; fi # its last lines written
  case $1 in ok*) exit 0 ;; *) exit 1 ;; esac
}
die() { echo "ARRÊT : $*"; finish "arrêt $CMD : $*"; }
cleanup_secrets() { rm -f "$R_CNF" "$U_CNF"; rm -rf "$ZD"; }
. "$HERE/mdb-commun.sh"

# --- Zimbra's side -------------------------------------------------------------------------------------------
as_zimbra() { su - "$DBUSER" -c "$1"; }
lc() { as_zimbra "$ZIMBRA/bin/zmlocalconfig -x -m nokey $1" 2> /dev/null; }       # a value of localconfig, never a secret
lc_secret() { as_zimbra "$ZIMBRA/bin/zmlocalconfig -s -m nokey $1" 2> /dev/null; } # a password, kept in a variable only
load_config() {
  [ "$(id -u)" = 0 ] || die "à lancer en root"
  [ -d "$ZIMBRA" ] && id "$DBUSER" > /dev/null 2>&1 || die "pas de Zimbra ici ($ZIMBRA, compte $DBUSER)"
  dpkg-query -W -f '${Status}' zimbra-store 2> /dev/null | grep -q 'install ok installed' \
    || die "zimbra-store n'est pas installé : ce n'est pas un nœud de boîtes, il n'a pas de base MariaDB à migrer"
  DATA=$(lc mysql_data_directory); DATA=${DATA:-$ZIMBRA/db/data}
  MYCNF=$(lc mysql_mycnf); MYCNF=${MYCNF:-$ZIMBRA/conf/my.cnf}
  SOCK=$(lc mysql_socket); SOCK=${SOCK:-$ZIMBRA/data/tmp/mysql/mysql.sock}
  PIDF=$(lc mysql_pidfile); PIDF=${PIDF:-$ZIMBRA/log/mysql.pid}
  ERRLOG=$(lc mysql_errlogfile); ERRLOG=${ERRLOG:-$ZIMBRA/log/mysql_error.log}
  DBACCOUNT=$(lc zimbra_mysql_user); DBACCOUNT=${DBACCOUNT:-zimbra}
  ANTISPAM=$(lc antispam_mysql_enabled)
  VERSION=$(installed_mariadb); UP=$(upstream_version "$VERSION"); MAJOR=${UP%%.*}
  [ -d "$DATA" ] || die "pas de datadir en $DATA"
  [ -f "$MYCNF" ] || die "pas de my.cnf en $MYCNF"
}
secrets() { # the options files, removed when the command ends; $1 = zimbra also writes the one mariadb-upgrade reads
  local p
  install -d -m 700 "$SEC" || die "répertoire $SEC"
  trap cleanup_secrets EXIT
  p=$(lc_secret mysql_root_password); [ -n "$p" ] || die "mysql_root_password illisible dans le localconfig"
  write_cnf "$p" "$R_CNF" root:root || die "écriture de $R_CNF"
  p=$(lc_secret zimbra_mysql_password); [ -n "$p" ] || die "zimbra_mysql_password illisible dans le localconfig"
  write_cnf "$p" "$U_CNF" root:root || die "écriture de $U_CNF"
  unset p
  if [ "${1:-}" = zimbra ]; then
    # A file zimbra reads, not a pipe: a pipe that root opens does not open again under zimbra through /dev/fd.
    install -d -m 700 -o "$DBUSER" -g "$(id -gn "$DBUSER")" "$ZD" && install -m 600 -o "$DBUSER" -g "$(id -gn "$DBUSER")" "$R_CNF" "$Z_CNF" \
      || die "écriture de $Z_CNF"
  fi
}
work_dir() { # the work directory, and the log of this command in it
  install -d -m 700 "$W" || die "répertoire $W"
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
gib() { awk -v b="$1" 'BEGIN {printf "%.1f Gio", b / 1073741824}'; }

# What before and after need, checked by check, and again by before.
node_checks() { # $1 = die (before) or fail (check)
  local how=$1 size need free largest odd
  say "zimbra-mariadb : ${VERSION:-absent} ; tables : $(tables_version || true)"
  [ -n "$VERSION" ] || $how "zimbra-mariadb n'est pas installé"
  case $ANTISPAM in [Tt][Rr][Uu][Ee]) $how "la base MariaDB de l'antispam est active (antispam_mysql_enabled) : hors du champ de ce document" ;; esac
  upgrade_state | sed 's/^/   /'
  [ ! -e "$DATA/mariadb_upgrade_info" ] || $how "mariadb_upgrade_info existe déjà : les tables ont vu une MariaDB 11"
  [ -e "$DATA/mysql_upgrade_info" ] || say "   mysql_upgrade_info absent : prepare-upgrade l'écrira, à la version du serveur, avant d'arrêter Zimbra"
  odd=$(find "$DATA" ! -type f ! -type d | head -n 3)
  [ -z "$odd" ] || $how "le datadir contient autre chose que des fichiers et des répertoires (liens ?) : $(printf '%s ' $odd)"
  size=$(du -sb "$DATA" | cut -f1); need=$((2 * size + 1073741824)); free=$(free_bytes "$W")
  say "datadir : $(gib "$size") ; $W : $(gib "$free") libres, il faut 2 × le datadir + 1 Gio, soit $(gib "$need") (la copie froide et les dumps)"
  [ "$free" -ge "$need" ] || $how "pas assez de place pour $W : $(gib "$free") libres, $(gib "$need") demandés ; MDB_WORK peut viser un autre disque"
  largest=$(find "$DATA" -type f -printf '%s\n' | sort -n | tail -n 1); free=$(free_bytes "$DATA")
  [ "$free" -ge $((${largest:-0} + ${largest:-0} / 5)) ] || alert "près du datadir : $(gib "$free") libres, le plus gros fichier fait $(gib "${largest:-0}") : mariadb-upgrade peut reconstruire une table à côté d'elle"
  while IFS= read -r k; do
    [ -n "$k" ] && alert "my.cnf : « $k » n'est pas une option de zmmycnf, à vérifier contre MariaDB 11.4 avant la fenêtre (une option inconnue l'empêche de démarrer)"
  done < <(mycnf_foreign_keys)
}

cmd_check() {
  load_config
  step "le nœud"
  if [ "${MAJOR:-0}" -ge 11 ] 2> /dev/null; then finish "ok check : zimbra-mariadb est déjà en $VERSION, rien à migrer"; fi
  node_checks fail
  step "le serveur"
  if [ -n "$(server_pids)" ]; then
    SEC=$(mktemp -d); R_CNF=$SEC/root.cnf U_CNF=$SEC/compte.cnf
    secrets
    say "sql_mode : $(sql -e 'SELECT @@GLOBAL.sql_mode') (celui de zmmycnf : $EXPECTED_SQL_MODE)"
    [ "$(sql -e 'SELECT @@GLOBAL.sql_mode')" = "$EXPECTED_SQL_MODE" ] \
      || alert "sql_mode n'est pas celui de zmmycnf : un administrateur l'a changé, before écrira le sien dans my.cnf"
    say "explicit_defaults_for_timestamp : $(sql -e 'SELECT @@GLOBAL.explicit_defaults_for_timestamp')"
    say "bases de boîtes : $(sql -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name LIKE 'mboxgroup%'") ; tables : $(sql -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema NOT IN ($APP_EXCL)")"
    rm -rf "$SEC"
  else
    say "MariaDB arrêtée : sql_mode et les comptes se liront dans before"
  fi
  step "la marque"
  if [ -e "$MARK" ]; then alert "une marque existe déjà ($MARK) : $(mark_ok || true)"; else say "pas de marque"; fi
  [ ! -e "$COPY" ] || fail "une copie froide existe déjà en $COPY"
  [ ! -e "$MYCNF.pre-mariadb-11.4" ] || fail "$MYCNF.pre-mariadb-11.4 existe : un passage précédent n'a pas été abandonné (abandon le remet)"
  if [ "$NFAIL" = 0 ]; then finish "ok check : $NALERT ALERTE"; else finish "échec check : $NFAIL ÉCHEC, $NALERT ALERTE"; fi
}

cmd_before() {
  local cur end
  load_config
  [ "$MAJOR" = 10 ] || die "zimbra-mariadb en ${VERSION:-absent}, pas en 10 : before vient avant upgrade"
  # zimbra_daemons also matches the brief java a zimbra crontab job spawns, so confirm over a bounded window rather
  # than at a single glance (docs/migration-mariadb-11.4.md), which a passing zmstatuslog would trip.
  zimbra_down_within zimbra_daemons "$MIGRATION_DOWN_TRIES" "$MIGRATION_DOWN_NAP" \
    || die "Zimbra tourne ($(printf '%s' "$ZIMBRA_DAEMONS_LAST" | tr '\n' ' ')) : prepare-upgrade d'abord, qui ferme l'accès et l'arrête"
  [ -f "$DATA/mysql_upgrade_info" ] || die "pas de mysql_upgrade_info : prepare-upgrade l'écrit avant d'arrêter Zimbra, lancez-le d'abord"
  [ ! -e "$MARK" ] || die "une marque existe déjà ($MARK) : status, ou abandon pour repartir"
  [ ! -e "$COPY" ] || die "une copie froide existe déjà en $COPY : un passage précédent ; abandon puis cleanup --force, ou MDB_WORK ailleurs"
  [ ! -e "$MYCNF.pre-mariadb-11.4" ] || die "$MYCNF.pre-mariadb-11.4 existe : un passage précédent n'a pas été abandonné (abandon le remet)"
  [ -z "$(server_pids)" ] || die "un serveur MariaDB tourne : un passage précédent arrêté en route ; abandon l'arrête"
  work_dir
  step "contrôles"
  node_checks die
  secrets

  step "MariaDB 10 seule"
  server_start 10

  step "relevés"
  readings avant
  step "sauvegardes logiques"
  dumps

  step "my.cnf : sql_mode et explicit_defaults_for_timestamp"
  # MariaDB 11.4 has a stricter sql_mode by default, and explicit_defaults_for_timestamp at 1. The values of 10.1
  # go into my.cnf: the ones zmmycnf writes on a new installation (zm-core-utils 0011), or the administrator's.
  cur=$(sql -e 'SELECT @@GLOBAL.sql_mode')
  [[ $cur =~ ^[A-Z_,]*$ ]] || die "sql_mode illisible : « $cur »"
  if [ "$cur" = "$EXPECTED_SQL_MODE" ]; then say "sql_mode de la 10.1 : $cur, celui de zmmycnf"
  else alert "sql_mode de la 10.1 : « $cur », pas celui de zmmycnf ($EXPECTED_SQL_MODE) : un administrateur l'a changé, c'est le sien qui est écrit"; fi
  # zminiutil rewrites its backup at each call: the first keeps the original my.cnf, the second goes elsewhere.
  as_zimbra "$ZIMBRA/libexec/zminiutil --backup=.pre-mariadb-11.4 --set --section=mysqld --key=sql_mode --value=$cur $MYCNF" \
    && as_zimbra "$ZIMBRA/libexec/zminiutil --backup=.migration-11.4 --set --section=mysqld --key=explicit_defaults_for_timestamp --value=0 $MYCNF" \
    && rm -f "$MYCNF.migration-11.4" || die "zminiutil sur $MYCNF"
  [ "$(mycnf_value sql_mode)" = "$cur" ] && [ "$(mycnf_value explicit_defaults_for_timestamp)" = 0 ] && [ -f "$MYCNF.pre-mariadb-11.4" ] \
    || die "my.cnf : les deux lignes ne sont pas écrites comme prévu"
  say "my.cnf : sql_mode = $cur, explicit_defaults_for_timestamp = 0 ; l'original en $MYCNF.pre-mariadb-11.4"

  step "arrêt lent"
  server_stop slow
  end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  stat -c %s "$ERRLOG" > "$W/journal-depart.txt" 2> /dev/null || echo 0 > "$W/journal-depart.txt"

  step "copie froide"
  cold_copy

  step "la marque"
  mark_write "$(tables_version)" "$end"
  mark_ok > "$W/marque-controle.txt" || die "la marque écrite ne passe pas ses propres règles : $(cat "$W/marque-controle.txt")"
  sed 's/^/   /' "$MARK"
  finish "ok before : 10.1 arrêtée lentement, copie froide vérifiée, marque posée ; lancez maintenant fluid-ng-installer upgrade, sans redémarrer la machine ni démarrer Zimbra"
}

cmd_after() {
  local tv up since n t
  load_config
  [ -f "$W/vars-avant.txt" ] || die "pas de relevés de before en $W"
  [ "$MAJOR" = 11 ] || die "zimbra-mariadb en ${VERSION:-absent} : upgrade n'a pas posé la 11"
  work_dir
  secrets zimbra

  step "l'état des tables"
  upgrade_state | sed 's/^/   /'
  tv=$(tables_version); up=$UP
  [ -f "$DATA/mariadb_upgrade_info" ] || fail "pas de mariadb_upgrade_info : mariadb-upgrade n'a pas fini sous upgrade"
  [[ $tv == "$up"* ]] || fail "les tables disent « $tv », zimbra-mariadb est en $up"
  [ ! -f "$DATA/mariadb_upgrade_info" ] || [ "$(stat -c %U "$DATA/mariadb_upgrade_info")" = "$DBUSER" ] \
    || alert "mariadb_upgrade_info n'est pas à $DBUSER : le prochain mariadb-upgrade, lancé en $DBUSER, ne pourra pas l'écrire (chown $DBUSER)"
  [ ! -e "$DATA/mysql_upgrade_info" ] || say "   mysql_upgrade_info est aussi là : la 11.4 ne lit que mariadb_upgrade_info"

  step "le journal de MariaDB depuis before"
  LOG_MARK=$(cat "$W/journal-depart.txt" 2> /dev/null || echo 0)
  journal
  n=$(log_count -i 'unknown (variable|option)'); [ "$n" = 0 ] || fail "$n ligne(s) « unknown variable » : une option de my.cnf que la 11.4 refuse"
  [ "$(log_count -i 'crash recovery|starting recovery|not shut ?down normally')" = 0 ] || fail "reprise après incident dans le journal"
  say "[ERROR] du premier démarrage, avant mariadb-upgrade (les tables système de la 10.1, attendues) :"
  log_since | grep -E '\[ERROR\]' | sed -E 's/^[0-9-]+ +[0-9:]+ +[0-9]+ +//' | sort | uniq -c | sort -rn | head -n 10 | sed 's/^/   /' | clean_out

  step "Zimbra arrêté, MariaDB seule"
  as_zimbra "$ZIMBRA/bin/zmcontrol stop" > "$W/zmcontrol-stop.txt" 2>&1
  zimbra_down_within zimbra_daemons 11 3 \
    || die "Zimbra ne s'arrête pas ($(printf '%s' "$ZIMBRA_DAEMONS_LAST" | tr '\n' ' '))"
  server_start 11
  [ "$(log_count '\[ERROR\]')" = 0 ] || { log_errors 10; fail "[ERROR] au démarrage de la 11.4 après mariadb-upgrade"; }

  step "vérifications"
  check_base
  step "relevés comparés à ceux de before"
  readings apres
  compare_readings avant apres

  step "Zimbra redémarré"
  server_stop normal
  since=$(stat -c %s "$ZIMBRA/log/mailbox.log" 2> /dev/null || echo 0)
  as_zimbra "$ZIMBRA/bin/zmcontrol start" > "$W/zmcontrol-start.txt" 2>&1
  for t in $(seq 1 60); do
    as_zimbra "$ZIMBRA/bin/zmcontrol status" > "$W/zmcontrol-status.txt" 2>&1 && break
    sleep 5
  done
  n=$(grep -ciE 'stopped|not running' "$W/zmcontrol-status.txt" || true)
  [ "$n" = 0 ] && say "zmcontrol status : $(count -i 'running' < "$W/zmcontrol-status.txt") services en marche" \
    || { fail "zmcontrol status : $n service(s) arrêté(s)"; grep -iE 'stopped|not running' "$W/zmcontrol-status.txt" | sed 's/^/   /'; }
  sleep 30
  n=$( (tail -c +$((since + 1)) "$ZIMBRA/log/mailbox.log" 2> /dev/null || true) | count 'SQLException|SQLSyntaxErrorException|SQLNonTransientConnectionException')
  [ "$n" = 0 ] && say "mailbox.log depuis le démarrage : aucune erreur SQL" || alert "mailbox.log depuis le démarrage : $n ligne(s) d'erreur SQL, à lire"

  if [ "$NFAIL" = 0 ]; then
    rm -f "$MARK"
    finish "ok after : MariaDB $up, $NALERT ALERTE à lire ; fluid-ng-installer reopen est le point sans retour"
  fi
  finish "échec after : $NFAIL ÉCHEC, $NALERT ALERTE ; ne pas rouvrir : le retour est l'instantané (docs/migration-mariadb-11.4.md, 'Rollback')"
}

cmd_abandon() {
  load_config
  [ "$MAJOR" = 10 ] || die "zimbra-mariadb en ${VERSION:-absent} : upgrade a déjà posé une autre MariaDB, le retour est l'instantané"
  # MariaDB may run here (before started the 10.1); the rest must be down. A bounded window, as at before, so a
  # passing zimbra crontab java (zmstatuslog) is not taken for a running Zimbra.
  zimbra_down_within zimbra_daemons_hors_db "$MIGRATION_DOWN_TRIES" "$MIGRATION_DOWN_NAP" \
    || die "Zimbra tourne : abandon suit before, avant upgrade"
  work_dir
  if [ -n "$(server_pids)" ]; then # before stopped on its way, with the 10.1 started
    secrets
    server_stop normal
  fi
  if [ -f "$MYCNF.pre-mariadb-11.4" ]; then
    cp -p "$MYCNF.pre-mariadb-11.4" "$MYCNF" && cmp -s "$MYCNF.pre-mariadb-11.4" "$MYCNF" && rm -f "$MYCNF.pre-mariadb-11.4" \
      || die "remise de $MYCNF"
    say "my.cnf remis tel qu'avant before"
  else
    say "pas de $MYCNF.pre-mariadb-11.4 : my.cnf n'a pas été touché"
  fi
  rm -f "$MARK" && say "marque effacée"
  finish "ok abandon : fluid-ng-installer reopen relance la GA en place sur la 10.1 ; la copie et les dumps restent en $W jusqu'à cleanup"
}

cmd_cleanup() {
  load_config
  [ "$MAJOR" -ge 11 ] 2> /dev/null || [ "${2:-}" = --force ] || die "zimbra-mariadb en ${VERSION:-absent} : la migration n'est pas faite (cleanup --force après un abandon)"
  [ "$MAJOR" -ge 11 ] 2> /dev/null || [ ! -e "$MYCNF.pre-mariadb-11.4" ] || die "$MYCNF.pre-mariadb-11.4 existe encore : abandon d'abord, qui remet my.cnf"
  [ ! -e "$MARK" ] || [ "${2:-}" = --force ] || die "la marque est encore là : after n'a pas fini"
  grep -q '^ok' "$W/after.fin" 2> /dev/null || [ "${2:-}" = --force ] || die "after n'a pas fini « ok » ($W/after.fin)"
  rm -rf "$W" "$ZD" && rm -f "$MYCNF.pre-mariadb-11.4" "$MARK" || die "effacement de $W"
  finish "ok cleanup : $W, la copie de my.cnf et la marque effacés"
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
