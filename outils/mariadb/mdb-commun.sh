# mdb-commun.sh: the functions of migration-11.4.sh (docs/migration-mariadb-11.4.md). Sourced, never run.
# The caller sets:
#   ZIMBRA DATA SOCK PIDF ERRLOG MYCNF         the server, as Zimbra's localconfig describes it
#   DBUSER DBACCOUNT                            the system user it runs as, and Zimbra's account in the base
#   W SEC                                       the work directory and its secret subdirectory (root, 0700)
#   R_CNF U_CNF                                 options files with the passwords of root and of the zimbra account
#   Z_CNF                                       root's password again, in a file only DBUSER reads (mariadb-upgrade)
#   COPY MARK                                   the cold copy of the datadir, and the mark that upgrade asks for
# and defines die (stop with a message), fail (count an ÉCHEC line) and alert (count an ALERTE line).
# No password is ever printed or put on a command line: the clients read them from the options files. The clients
# go by their mysql* names, which the 10.1 package ships and the 11.4 one keeps as links to the mariadb* programs.

BIN=$ZIMBRA/common/bin
APP_EXCL="'mysql','information_schema','performance_schema','sys','test'"
LOG_MARK=0                                     # byte offset in the error log
EXPECTED_SQL_MODE=NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION

# The [client] section of an options file for this password, quoted for the options file reader (backslash and
# double quote escaped), written 0600 for its owner ($2 = file, $3 = owner).
write_cnf() { # $1 password, $2 file, $3 owner
  local p=${1//\\/\\\\}
  p=${p//\"/\\\"}
  (umask 077 && printf '[client]\npassword="%s"\n' "$p" > "$2") || return 1
  chown "$3" "$2"
}
# Run as DBUSER with a clean environment: no LD_LIBRARY_PATH nor ~/.my.cnf from a login profile.
as_db() { runuser -u "$DBUSER" -- env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent "$@"; }
# A client of the running server, as root over the socket; the options file comes first, as the clients require.
# $1 a client by its MySQL name: its MariaDB name when the installed version has it (11.x warns at each call of the
# old names), else the old one (10.1 has no other).
tool() {
  local n
  case $1 in mysql) n=mariadb ;; mysql_upgrade) n=mariadb-upgrade ;; mysql*) n=mariadb-${1#mysql} ;; *) n=$1 ;; esac
  if [ -x "$BIN/$n" ]; then echo "$BIN/$n"; else echo "$BIN/$1"; fi
}
cli() { local t=$1 cnf=$2; shift 2; "$(tool "$t")" --defaults-extra-file="$cnf" -S "$SOCK" -u root "$@"; }
sql() { cli mysql "$R_CNF" -N -B "$@"; }
# Lines of a tool's output, never one that names a password.
clean_out() { grep -viE 'passw' | cut -c1-200; }
count() { if [ "$1" = -i ]; then grep -ciE "$2"; else grep -cE "$1"; fi || true; } # matching lines of stdin

log_mark() { LOG_MARK=$(stat -c %s "$ERRLOG" 2> /dev/null || echo 0); }
log_since() { # the error log since the mark; all of it if it was rotated since
  local size; size=$(stat -c %s "$ERRLOG" 2> /dev/null || echo 0)
  if [ "$size" -lt "$LOG_MARK" ]; then cat "$ERRLOG" 2> /dev/null; else tail -c +$((LOG_MARK + 1)) "$ERRLOG" 2> /dev/null; fi
}
log_count() { log_since | count "$@"; }
log_errors() { log_since | grep -E '\[ERROR\]' | head -n "${1:-5}" | sed 's/^/   /' | clean_out; }
journal() {
  local s; s=$(log_since)
  printf 'journal : %s lignes, [ERROR] %s, [Warning] %s, reprise après incident %s, « Shutdown complete » %s, « Shutdown completed; log sequence number » %s\n' \
    "$(printf '%s\n' "$s" | count .)" "$(printf '%s\n' "$s" | count '\[ERROR\]')" "$(printf '%s\n' "$s" | count '\[Warning\]')" \
    "$(printf '%s\n' "$s" | count -i 'crash recovery|starting recovery|not shut ?down normally')" \
    "$(printf '%s\n' "$s" | count ': Shutdown complete$')" "$(printf '%s\n' "$s" | count 'Shutdown completed; log sequence number')"
}

server_pids() { pgrep -u "$DBUSER" -x 'mysqld|mariadbd' 2> /dev/null || true; }
# The Zimbra daemons that zmcontrol stop must have stopped (as fluid-ng-installer lists them).
zimbra_daemons() { pgrep -u "$DBUSER" -l -x 'slapd|mysqld|mariadbd|java|nginx|memcached|clamd|freshclam|opendkim' 2> /dev/null || true; }
# The same, without MariaDB's own server, which runs during the migration (abandon checks the rest are down).
zimbra_daemons_hors_db() { zimbra_daemons | grep -vE ' (mysqld|mariadbd)$' || true; }
# Window for the entry checks that confirm the daemons are down (before and abandon): MIGRATION_DOWN_TRIES samples
# MIGRATION_DOWN_NAP seconds apart, so (MIGRATION_DOWN_TRIES-1) * MIGRATION_DOWN_NAP = 60 s end to end (no sleep
# follows the last sample), long enough to outlast the handful of seconds of java a zimbra crontab job spawns even
# with Zimbra stopped (zmstatuslog runs zmcontrol status every two minutes; ~9 s per even minute, measured). A single
# glance that falls in that window would take the brief java for a running Zimbra. The essays may shorten it through
# the environment; production keeps these fixed. Shortening is safe: a smaller window can only refuse a transient job
# it would have tolerated, never pass a daemon set that truly stays up. (after's own stop waits 30 s inline, 11 3.)
MIGRATION_DOWN_TRIES=${MIGRATION_DOWN_TRIES:-13}
MIGRATION_DOWN_NAP=${MIGRATION_DOWN_NAP:-5}
# True once $1 (a reader: zimbra_daemons or zimbra_daemons_hors_db) reports nothing, sampled over a bounded window
# ($2 samples $3 seconds apart, ($2-1)*$3 seconds end to end; it stops at the first clear reading). Leaves the last
# reading in ZIMBRA_DAEMONS_LAST for the caller's message.
zimbra_down_within() {
    local reader=$1 tries=$2 nap=$3 i
    for (( i = 1; ; i++ )); do
        ZIMBRA_DAEMONS_LAST=$("$reader")
        [ -z "$ZIMBRA_DAEMONS_LAST" ] && return 0
        [ "$i" -ge "$tries" ] && return 1
        sleep "$nap"
    done
}
wait_up() { # $1 seconds: true once the server answers ping (ping answers even when access is denied)
  local i=0
  while [ "$i" -lt "$1" ]; do
    cli mysqladmin "$R_CNF" ping > /dev/null 2>&1 && return 0
    i=$((i + 2)); sleep 2
  done
  return 1
}
wait_gone() { # $1 pid: no bound, a line every minute; MariaDB decides how long a slow shutdown takes
  local i=0
  while kill -0 "$1" 2> /dev/null; do
    sleep 2; i=$((i + 2))
    [ $((i % 60)) = 0 ] && echo "   arrêt en cours depuis $i s"
  done
  return 0
}

# Start the server installed, as Zimbra does it: mysql.server under DBUSER (mysqld_safe, my.cnf, external locking).
# mysql.server waits 120 s for a ping; we wait 900 s more, since the first start of a new major version converts
# the redo log. A recovery after a crash means the previous stop was not clean: stop.
server_start() { # $1 expected major version (10 or 11)
  local t0=$SECONDS v
  [ -z "$(server_pids)" ] || die "un serveur MariaDB tourne déjà (pid $(server_pids | tr '\n' ' '))"
  log_mark
  su - "$DBUSER" -c "$ZIMBRA/bin/mysql.server start" < /dev/null > "$W/mysql.server-start.txt" 2>&1
  if ! wait_up 900; then journal; log_errors 10; die "MariaDB ne répond pas après 900 s"; fi
  v=$(sql -e 'SELECT VERSION()')
  echo "MariaDB démarrée en $((SECONDS - t0)) s : $v"
  journal
  [ "$(log_count -i 'crash recovery|starting recovery|not shut ?down normally')" = 0 ] \
    || die "MariaDB a fait une reprise après incident : l'arrêt d'avant n'était pas propre"
  [ "${v%%.*}" = "$1" ] || die "MariaDB en $v, la version majeure attendue est $1"
}
# Stop the running server, slowly (innodb_fast_shutdown=0: the change buffer merged and the undo logs purged, the
# redo log no longer needed) or normally, and wait for its process, without a bound.
server_stop() { # $1 = slow|normal
  local pid t0
  pid=$(cat "$PIDF" 2> /dev/null); [ -n "$pid" ] || die "pas de pid dans $PIDF"
  log_mark
  if [ "$1" = slow ]; then
    sql -e "SET GLOBAL innodb_fast_shutdown = 0" || die "SET GLOBAL innodb_fast_shutdown = 0 refusé"
    [ "$(sql -e 'SELECT @@GLOBAL.innodb_fast_shutdown')" = 0 ] || die "innodb_fast_shutdown n'est pas 0"
    echo "innodb_fast_shutdown = 0"
  fi
  t0=$SECONDS
  cli mysqladmin "$R_CNF" shutdown || die "mysqladmin shutdown refusé"
  wait_gone "$pid"
  echo "arrêt $(if [ "$1" = slow ]; then echo lent; else echo normal; fi) en $((SECONDS - t0)) s"
  journal
  [ "$(log_count '\[ERROR\]')" = 0 ] || { log_errors; die "[ERROR] dans le journal de l'arrêt"; }
  [ "$(log_count ': Shutdown complete$')" -ge 1 ] && [ "$(log_count 'Shutdown completed; log sequence number')" -ge 1 ] \
    || die "l'arrêt ne finit pas par « Shutdown completed; log sequence number » et « Shutdown complete »"
  [ -z "$(server_pids)" ] || die "un serveur MariaDB tourne encore (pid $(server_pids | tr '\n' ' '))"
}

# The state files of the datadir: mysql_upgrade_info (MariaDB 10), mariadb_upgrade_info (from 11, which removes
# the old name each time its mariadb-upgrade runs). Prints both, with their owner.
upgrade_state() {
  local f
  for f in mysql_upgrade_info mariadb_upgrade_info; do
    if [ -f "$DATA/$f" ]; then echo "$f : $(head -c 64 "$DATA/$f" | tr -d '\0\n') ($(stat -c %U "$DATA/$f"))"
    else echo "$f : absent"; fi
  done
}
# The version the system tables are at: mariadb_upgrade_info first, then the old name; empty without either.
tables_version() {
  local f
  for f in mariadb_upgrade_info mysql_upgrade_info; do
    [ -f "$DATA/$f" ] && { head -c 64 "$DATA/$f" | tr -d '\0\n'; return 0; }
  done
  return 0
}
installed_mariadb() { dpkg-query -W -f '${Version}' zimbra-mariadb 2> /dev/null; }
# A package version without its epoch nor its Debian revision: 11.4.13 for 1:11.4.13-1zimbra…
upstream_version() { local v=$1; [[ $v == *:* ]] && v=${v#*:}; [[ $v == *-* ]] && v=${v%-*}; echo "$v"; }

# my.cnf: the options of its [mysqld] section that zmmycnf does not write. zmmycnf's own are read by MariaDB 11.4;
# any other may stop it at its first start (« unknown variable »), and is said so before the window.
ZMMYCNF_KEYS="basedir datadir socket pid-file bind-address port user tmpdir external-locking slow_query_log
slow_query_log_file general_log_file long_query_time log_queries_not_using_indexes thread_cache_size max_connections
query_cache_type sort_buffer_size read_buffer_size table_open_cache innodb_data_file_path innodb_buffer_pool_size
innodb_log_file_size innodb_log_buffer_size innodb_file_per_table innodb_open_files innodb_max_dirty_pages_pct
innodb_flush_method innodb_flush_log_at_trx_commit max_allowed_packet sql_mode explicit_defaults_for_timestamp"
# The option names (as written) that zmmycnf does not write, in the sections mysqld reads, and any !include line,
# which brings options from elsewhere.
mycnf_foreign_keys() {
  awk -v known="$ZMMYCNF_KEYS" '
    BEGIN { n = split(known, k, /[ \n]+/); for (i = 1; i <= n; i++) { u = k[i]; gsub(/-/, "_", u); ok[u] = 1 } }
    /^[[:space:]]*!/ { line = $0; sub(/^[[:space:]]*/, "", line); print line; next }
    /^[[:space:]]*\[/ { s = $0; gsub(/[][[:space:]]/, "", s); next }
    s ~ /^(mysqld|server|mariadb|mysqld-[0-9.]+|mariadb-[0-9.]+)$/ && /^[[:space:]]*[A-Za-z]/ {
      key = $0; sub(/^[[:space:]]*/, "", key); sub(/[[:space:]]*(=.*)?$/, "", key)
      u = key; gsub(/-/, "_", u)
      if (!(u in ok)) print key
    }' "$MYCNF"
}
mycnf_value() { # $1 key in [mysqld]: its value, empty if absent
  awk -v want="$1" '
    /^[[:space:]]*\[/ { s = $0; gsub(/[][[:space:]]/, "", s); next }
    s == "mysqld" {
      line = $0; sub(/^[[:space:]]*/, "", line)
      key = line; sub(/[[:space:]]*=.*$/, "", key)
      if (key == want) { v = line; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]*$/, "", v); print v }
    }' "$MYCNF" | tail -n 1
}

# Readings of the running server, in $W/<kind>-<tag>.txt: variables, schemas, tables, exact row counts, items per
# mailbox and type (Zimbra), database accounts, and a fingerprint of every table. Names and numbers, no data.
readings() { # $1 tag
  local t=$1 g
  sql > "$W/vars-$t.txt" <<'EOF' || die "relevé des variables"
SELECT 'version', VERSION() UNION ALL SELECT 'sql_mode', @@GLOBAL.sql_mode
UNION ALL SELECT 'character_set_server', @@GLOBAL.character_set_server UNION ALL SELECT 'collation_server', @@GLOBAL.collation_server
UNION ALL SELECT 'explicit_defaults_for_timestamp', @@GLOBAL.explicit_defaults_for_timestamp
UNION ALL SELECT 'lower_case_table_names', @@lower_case_table_names UNION ALL SELECT 'default_storage_engine', @@GLOBAL.default_storage_engine;
EOF
  sql -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name NOT IN ($APP_EXCL) ORDER BY 1" \
    > "$W/bases-$t.txt" || die "relevé des bases"
  sql <<EOF | sql > "$W/tables-$t.txt" || die "comptes des tables"
SELECT CONCAT('SELECT ''', table_schema, '.', table_name, ''', COUNT(*) FROM \`', table_schema, '\`.\`', table_name, '\`;')
FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ($APP_EXCL)
ORDER BY table_schema, table_name;
EOF
  : > "$W/mailbox-$t.txt"; : > "$W/boites-$t.txt"
  if [ "$(sql -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'zimbra' AND table_name = 'mailbox'")" = 1 ]; then
    sql -e "SELECT id, group_id FROM zimbra.mailbox ORDER BY id" > "$W/mailbox-$t.txt" || die "relevé des boîtes"
    for g in $(cut -f2 "$W/mailbox-$t.txt" | sort -un); do
      sql -e "SELECT mailbox_id, type, COUNT(*) FROM mboxgroup$g.mail_item GROUP BY mailbox_id, type ORDER BY mailbox_id, type" \
        || die "relevé du groupe $g"
    done > "$W/boites-$t.txt"
  fi
  sql -e "SELECT CONCAT(user, '@', host) FROM mysql.user ORDER BY 1" > "$W/comptes-$t.txt" || die "relevé des comptes"
  # The systemd units in failure, one name per line, sorted; none without systemd (a container).
  if [ -d /run/systemd/system ]; then
    systemctl list-units --failed --plain --no-legend 2> /dev/null | awk '{print $1}' | LC_ALL=C sort -u > "$W/failed-$t.txt"
  else
    rm -f "$W/failed-$t.txt"
  fi
  fingerprints "$t"
  echo "relevés $t : $(wc -l < "$W/bases-$t.txt") bases, $(wc -l < "$W/tables-$t.txt") tables, $(awk -F'\t' '{s += $2} END {print s + 0}' "$W/tables-$t.txt") lignes en tout, $(wc -l < "$W/mailbox-$t.txt") boîtes, $(wc -l < "$W/comptes-$t.txt") comptes de base"
  printf '   %s\n' "$(tr '\t' '=' < "$W/vars-$t.txt" | tr '\n' ' ')"
}
# A fingerprint of each table, computed by the server and the same whatever its version or the dump tool: the row
# count, and the exact sum of a 60-bit digest of each row (every column in HEX, NULL apart), so the order of the
# rows does not count. TIMESTAMP columns are read in UTC.
fingerprints() { # $1 tag
  { echo "SET time_zone = '+00:00';"; fingerprint_queries; } | sql > "$W/empreintes-$1.txt" || die "empreintes des tables"
}
fingerprint_queries() { # one SELECT per table, written by the server from information_schema
  sql <<EOF
SET SESSION group_concat_max_len = 1048576;
SELECT CONCAT('SELECT ''', c.table_schema, '.', c.table_name, ''', COUNT(*), IFNULL(SUM(CAST(CONV(LEFT(SHA1(CONCAT_WS(0x1f, ',
  GROUP_CONCAT(CONCAT('IFNULL(HEX(\`', c.column_name, '\`), ''-'')') ORDER BY c.ordinal_position SEPARATOR ', '),
  ')), 15), 16, 10) AS UNSIGNED)), 0) FROM \`', c.table_schema, '\`.\`', c.table_name, '\`;')
FROM information_schema.columns c JOIN information_schema.tables t
  ON t.table_schema = c.table_schema AND t.table_name = c.table_name
WHERE t.table_type = 'BASE TABLE' AND c.table_schema NOT IN ($APP_EXCL)
GROUP BY c.table_schema, c.table_name ORDER BY c.table_schema, c.table_name;
EOF
}

# The logical backup, before the switch: each application database, then the mysql schema and the grants of every
# account (password hashes: in $SEC). Kept until cleanup; the switch itself does not need them.
dumps() {
  local d="$W/dumps" rc=0 db u
  install -d -m 700 "$d"
  for db in $(cat "$W/bases-avant.txt"); do
    cli mysqldump "$R_CNF" --single-transaction --skip-dump-date --hex-blob --order-by-primary --routines --events \
      --triggers --no-tablespaces --databases "$db" > "$d/$db.sql" 2> "$d/$db.err" || rc=1
  done
  echo "dumps : code $rc, $(ls "$d"/*.sql 2> /dev/null | wc -l) bases, $(du -sk "$d" | cut -f1) Ko"
  cat "$d"/*.err 2> /dev/null | head -n 5 | sed 's/^/   /' | clean_out
  [ $rc = 0 ] || die "dump d'une base en erreur ($d/*.err)"
  cli mysqldump "$R_CNF" --skip-dump-date --add-drop-table --databases mysql > "$SEC/mysql-schema.sql" \
    || die "dump du schéma mysql"
  : > "$SEC/grants.sql"
  while IFS= read -r u; do
    sql -e "SHOW GRANTS FOR $u" | sed 's/$/;/' >> "$SEC/grants.sql" || die "SHOW GRANTS"
  done < <(sql -e "SELECT CONCAT(QUOTE(user), '@', QUOTE(host)) FROM mysql.user WHERE user <> '' ORDER BY 1")
  echo "schéma mysql : $(wc -l < "$SEC/mysql-schema.sql") lignes ; droits : $(wc -l < "$SEC/grants.sql") instructions"
}

# The manifest of a stopped datadir: the sha256 of every file, by path, sorted.
manifest() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum); }
cold_copy() {
  local odd n b
  [ ! -e "$COPY" ] || die "$COPY existe déjà"
  [ -z "$(server_pids)" ] || die "copie demandée, serveur en marche"
  # cp -a would copy a link, not what it points to: the copy would miss a database kept elsewhere.
  odd=$(find "$DATA" ! -type f ! -type d | head -n 3)
  [ -z "$odd" ] || die "le datadir contient autre chose que des fichiers et des répertoires (liens ?) : $(printf '%s ' $odd)"
  install -d -m 700 "$(dirname "$COPY")"
  cp -a "$DATA" "$COPY" || die "copie de $DATA"
  manifest "$DATA" > "$W/manifeste-datadir.txt" || die "manifeste du datadir"
  manifest "$COPY" > "$W/manifeste-copie.txt" || die "manifeste de la copie"
  cmp -s "$W/manifeste-datadir.txt" "$W/manifeste-copie.txt" || die "la copie n'a pas le manifeste du datadir"
  n=$(wc -l < "$W/manifeste-copie.txt"); b=$(du -sb "$COPY" | cut -f1)
  MANIFEST_SHA=$(sha256sum < "$W/manifeste-copie.txt" | cut -d' ' -f1)
  echo "copie froide : $n fichiers, $b octets, manifeste ${MANIFEST_SHA:0:16}…, identique au datadir"
}

# The readings of after against those of before.
# - Strict (ÉCHEC): the databases, the tables, the accounts of before, sql_mode, explicit_defaults_for_timestamp
#   at 0, lower_case_table_names.
# - Read before concluding (ALERTE): row counts, items per mailbox, fingerprints, other variables, accounts added
#   other than mariadb.sys, systemd units in failure after and not before. Zimbra has run between the two readings
#   (upgrade starts it): its own writes, the purge of the trash for one, change some rows without the migration being
#   at fault.
compare_readings() { # $1 tag before, $2 tag after
  local a=$1 p=$2 k va vp n
  for k in bases; do
    if cmp -s "$W/$k-$a.txt" "$W/$k-$p.txt"; then echo "$k : identiques ($(wc -l < "$W/$k-$a.txt"))"
    else fail "$k différentes"; diff "$W/$k-$a.txt" "$W/$k-$p.txt" | head -n 10 | sed 's/^/   /'; fi
  done
  if cmp -s <(cut -f1 "$W/tables-$a.txt") <(cut -f1 "$W/tables-$p.txt"); then echo "tables : identiques ($(wc -l < "$W/tables-$a.txt"))"
  else fail "tables différentes"; diff <(cut -f1 "$W/tables-$a.txt") <(cut -f1 "$W/tables-$p.txt") | head -n 10 | sed 's/^/   /'; fi
  for k in tables boites empreintes; do
    if cmp -s "$W/$k-$a.txt" "$W/$k-$p.txt"; then echo "$k : mêmes valeurs ($(wc -l < "$W/$k-$a.txt") lignes)"
    else
      n=$(diff "$W/$k-$a.txt" "$W/$k-$p.txt" | count '^>')
      alert "$k : $n ligne(s) différente(s), à lire (Zimbra a tourné entre les deux relevés) : $W/$k-$a.txt et $W/$k-$p.txt"
      diff "$W/$k-$a.txt" "$W/$k-$p.txt" | head -n 10 | sed 's/^/   /'
    fi
  done
  n=$(comm -23 "$W/comptes-$a.txt" "$W/comptes-$p.txt" | wc -l)
  [ "$n" = 0 ] || { fail "$n compte(s) de base disparu(s)"; comm -23 "$W/comptes-$a.txt" "$W/comptes-$p.txt" | sed 's/^/   /'; }
  n=$(comm -13 "$W/comptes-$a.txt" "$W/comptes-$p.txt" | grep -vx 'mariadb.sys@localhost' | wc -l)
  [ "$n" = 0 ] || { alert "$n compte(s) de base en plus"; comm -13 "$W/comptes-$a.txt" "$W/comptes-$p.txt" | sed 's/^/   /'; }
  echo "comptes de base : avant $(wc -l < "$W/comptes-$a.txt"), après $(wc -l < "$W/comptes-$p.txt") ($(grep -cx 'mariadb.sys@localhost' "$W/comptes-$p.txt") mariadb.sys@localhost)"
  if [ -r "$W/failed-$a.txt" ] && [ -r "$W/failed-$p.txt" ]; then
    n=$(LC_ALL=C comm -13 "$W/failed-$a.txt" "$W/failed-$p.txt" | wc -l)
    if [ "$n" = 0 ]; then
      echo "unités en échec : aucune de plus qu'avant ($(wc -l < "$W/failed-$a.txt") avant)"
    else
      alert "$n unité(s) systemd en échec après, et pas avant (systemctl status <unité>)"
      LC_ALL=C comm -13 "$W/failed-$a.txt" "$W/failed-$p.txt" | sed 's/^/   /'
    fi
  fi
  for k in sql_mode character_set_server collation_server explicit_defaults_for_timestamp lower_case_table_names default_storage_engine; do
    va=$(awk -F'\t' -v k=$k '$1 == k {print $2}' "$W/vars-$a.txt"); vp=$(awk -F'\t' -v k=$k '$1 == k {print $2}' "$W/vars-$p.txt")
    echo "$k : $va → $vp"
    case $k in
      sql_mode|lower_case_table_names) [ "$va" = "$vp" ] || fail "$k n'est plus celui de la 10.1" ;;
      explicit_defaults_for_timestamp) [ "$vp" = 0 ] || fail "explicit_defaults_for_timestamp n'est pas 0" ;;
      *) [ "$va" = "$vp" ] || alert "$k a changé" ;;
    esac
  done
}

# The checks of the base on the new version: CHECK TABLE of everything, a second mariadb-upgrade with nothing left to
# do (run as DBUSER, as Zimbra runs it), mysql.user a view over mysql.global_priv, mariadb.sys there, and Zimbra's
# account entering with its localconfig password.
check_base() {
  local out="$W/check.txt" rc bad v
  cli mysqlcheck "$R_CNF" --all-databases --check > "$out" 2>&1; rc=$?
  bad=$(grep -ciE '^(error|warning)[[:space:]]*:' "$out")
  echo "$(basename "$(tool mysqlcheck)") : code $rc, $(count '[[:space:]]OK$' < "$out") tables OK, $(grep -ciE '^note[[:space:]]*:' "$out") notes, $bad erreurs ou avertissements"
  grep -iE -B1 '^(error|warning)[[:space:]]*:' "$out" | head -n 10 | sed 's/^/   /' | clean_out
  [ $rc = 0 ] && [ "$bad" = 0 ] || fail "CHECK TABLE n'est pas propre ($out)"
  as_db "$(tool mysql_upgrade)" --defaults-extra-file="$Z_CNF" -S "$SOCK" -u root > "$W/mysql_upgrade-2.txt" 2>&1
  echo "second mariadb-upgrade : $(count 'already upgraded' < "$W/mysql_upgrade-2.txt") « already upgraded »"
  [ "$(count 'already upgraded' < "$W/mysql_upgrade-2.txt")" -ge 1 ] || fail "le second mariadb-upgrade a encore du travail ($W/mysql_upgrade-2.txt)"
  v=$(sql -e "SELECT table_type FROM information_schema.tables WHERE table_schema = 'mysql' AND table_name = 'user'")
  echo "mysql.user : $v ; mariadb.sys@localhost : $(sql -e "SELECT COUNT(*) FROM mysql.global_priv WHERE user = 'mariadb.sys' AND host = 'localhost'")"
  [ "$v" = VIEW ] || fail "mysql.user n'est pas une vue"
  [ "$(cli mysql "$U_CNF" -N -B -e 'SELECT 1' --user="$DBACCOUNT" 2>&1 | count '^1$')" = 1 ] \
    && echo "connexion $DBACCOUNT : 1" || fail "le compte $DBACCOUNT n'entre plus avec le mot de passe du localconfig"
}

# The mark that fluid-ng-installer upgrade asks for (docs/installeur.md, 'MariaDB from one major version to the next').
# KEY=value lines, MDB_FORMAT=1 first, no secret. Written last, through a temporary file of the same directory then
# mv, so it is never read half written.
mark_write() { # $1 tables version, $2 end of the slow shutdown (UTC)
  local tmp
  tmp=$(mktemp "$MARK.XXXXXX") || die "écriture de la marque"
  printf 'MDB_FORMAT=1\nMDB_TABLES=%s\nMDB_DATADIR=%s\nMDB_COPIE=%s\nMDB_MANIFESTE=%s\nMDB_ARRET_LENT=%s\n' \
    "$1" "$DATA" "$COPY" "$MANIFEST_SHA" "$2" > "$tmp" && chmod 644 "$tmp" && chown root:root "$tmp" && mv -f "$tmp" "$MARK" \
    || { rm -f "$tmp"; die "écriture de la marque"; }
}
mark_value() { sed -n "s/^$1=//p" "$MARK" | head -n 1; }
# The installer's rules but one: a file of root's, not a link, MDB_FORMAT=1 first, the tables of the datadir as the
# mark saw them, no server running, nothing in the datadir newer than the mark, the copy there. The installer also
# wants the mark newer than the closing of access by prepare-upgrade, which only it knows. Prints why not.
mark_ok() {
  [ -f "$MARK" ] && [ ! -L "$MARK" ] || { echo "pas de marque ($MARK)"; return 1; }
  [ "$(stat -c %u "$MARK")" = 0 ] || { echo "la marque n'est pas à root"; return 1; }
  [ "$(head -n 1 "$MARK")" = MDB_FORMAT=1 ] || { echo "première ligne de la marque : « $(head -n 1 "$MARK" | cut -c1-40) »"; return 1; }
  [ "$(mark_value MDB_DATADIR)" = "$DATA" ] || { echo "la marque vise $(mark_value MDB_DATADIR), pas $DATA"; return 1; }
  [ "$(mark_value MDB_TABLES)" = "$(tables_version)" ] || { echo "tables en « $(tables_version) », la marque dit « $(mark_value MDB_TABLES) »"; return 1; }
  [ -z "$(pgrep -x 'mysqld|mariadbd' 2> /dev/null)" ] || { echo "un serveur MariaDB tourne"; return 1; }
  [ -z "$(find "$DATA" -newer "$MARK" -print -quit)" ] || { echo "le datadir a changé depuis la marque : $(find "$DATA" -newer "$MARK" -print -quit)"; return 1; }
  [ -d "$(mark_value MDB_COPIE)" ] || { echo "pas de copie en $(mark_value MDB_COPIE)"; return 1; }
  return 0
}
