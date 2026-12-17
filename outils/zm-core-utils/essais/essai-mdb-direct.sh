#!/bin/bash
# Test of the DIRECT IN-PLACE MariaDB migration path 10.1.25 -> 11.4.13, in a container, with the real
# zimbra-mariadb packages. It tries the runbook's "direct first" path (migration WITHIN the installer's
# upgrade window): an in-place jump 10.1 -> 11.4, which is not the recommended upgrade one major version at
# a time, but which this path takes on for a database stopped slowly.
#
# Steps, on ONE datadir:
#   1. 10.1.25 packages unpacked, mysql_install_db, start, db.sql loaded, a few InnoDB test rows, and
#      mysql_upgrade_info written at version 10.1.25 (as markMysqlUpgraded does on a server already in service).
#      BEFORE readings: @@version, the version header (datadir state file), row count and checksum.
#   2. SLOW stop (innodb_fast_shutdown=0), checked clean in the log ("Shutdown completed", no [ERROR]).
#   3. 11.4.13 packages unpacked ON TOP (as install.sh puts the new MariaDB in place), FIRST start of
#      11.4 on the 10.1 datadir (conversion of the redo log).
#   4. mariadb-upgrade as zm-build 0006 runs it (doMysqlUpgrade: --defaults-file=<root option file> -S
#      socket). AFTER readings: @@version=11.4.13, mariadb_upgrade_info=11.4.13, row count and checksum.
#   5. SECOND mariadb-upgrade: must say "already upgraded" and redo nothing.
#
# CLOSED verdict: PASS only if EACH check saw what it expects; INCONCLUSIVE if a case could not
# be exercised (no 10.1 datadir, unclean stop); DIFF on a defect (11.4 does not start on the
# 10.1 datadir, mariadb-upgrade fails, data lost, second upgrade redoes everything). STOP on a missing
# prerequisite. Exit 0 PASS, 1 DIFF, 2 STOP, 3 INCONCLUSIVE.
#
#   bash essai-mdb-direct.sh <10.1.25 .deb directory> <11.4.13 .deb directory>
#
# AS ROOT, noble/jammy container with the system dependencies, --network none. db.sql: DBSQL=<path> (default
# /srv/travail/essai-mdb-neuf/db.sql); otherwise a built-in representative db.sql. No secret: the test root
# password is fixed and throwaway, always through an option file (never in argv). Log /tmp/mdb-direct.txt,
# verdict /tmp/mdb-direct.fin.
set -u
PKG_1010=${1:?usage: essai-mdb-direct.sh <10.1.25 .deb directory> <11.4.13 .deb directory>}
PKG_114=${2:?usage: essai-mdb-direct.sh <10.1.25 .deb directory> <11.4.13 .deb directory>}
Z=/opt/zimbra; CN=$Z/common; MYCNF=$Z/my.cnf; DATA=$Z/db/data; SOCK=$Z/db/mysql.sock; PORT=7306
RPW='Essai-Root-7306'                 # test root password, throwaway, never in argv
DBSQL=${DBSQL:-/srv/travail/essai-mdb-neuf/db.sql}
R=/tmp/mdb-direct.txt; : > "$R"; FIN=/tmp/mdb-direct.fin; OUT=${OUT:-/e/out}
VERDICT=PASS
note() { echo "$*" | tee -a "$R"; }
ecart() { VERDICT=DIFF; note "DIFF: $*"; }
nonconcl() { [ "$VERDICT" = DIFF ] || VERDICT=INCONCLUSIVE; note "INCONCLUSIVE: $*"; }
# logs: copied to $OUT (throwaway container); the last 30 lines of each mariadbd/mysqld log on
# each STOP or DIFF, so we always know WHY, and not an empty "log:".
affiche_journaux() { local f; for f in "$Z/log/mariadbd.log" "$Z/log/mariadbd-114.log"; do [ -f "$f" ] && { note "   --- last 30 lines of $(basename "$f") ---"; tail -n 30 "$f" | sed 's/^/     /' | tee -a "$R"; }; done; }
cp_journaux() { mkdir -p "$OUT" 2>/dev/null; local f; for f in "$Z/log"/*.log "$R" "$FIN"; do [ -f "$f" ] && cp -p "$f" "$OUT/" 2>/dev/null; done; }
mdb_stop() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o" 2>/dev/null
  { [ -n "${MYSADMIN:-}" ] && asz "'$MYSADMIN' --defaults-extra-file='$o' shutdown 2>/dev/null"; } \
    || { [ -n "${MYSADMIN:-}" ] && asz "'$MYSADMIN' --defaults-file='$MYCNF' -u root --password= shutdown 2>/dev/null"; } \
    || { pkill -u zimbra -f 'mariadbd|mysqld' 2>/dev/null; sleep 3; }; rm -f "$o"; }
fin() { [ "$VERDICT" = PASS ] || affiche_journaux; note "== VERDICT: $VERDICT =="; echo "$VERDICT" > "$FIN"; cp_journaux; }
stop() { note "STOP: $*"; mdb_stop 2>/dev/null; affiche_journaux; echo "STOP: $*" > "$FIN"; cp_journaux; exit 2; }
code_de() { case "$VERDICT" in PASS) return 0;; DIFF) return 1;; INCONCLUSIVE) return 3;; *) return 1;; esac; }
[ "$(id -u)" = 0 ] || stop "run as root in the container"

asz() { su zimbra -s /bin/bash -c "$1"; }
poser_debs() { local dir=$1 d n=0; for p in "$dir"/zimbra-mariadb-lib_*.deb "$dir"/zimbra-mariadb_*.deb; do
    d=$(ls $p 2>/dev/null | head -1); [ -n "$d" ] || continue; dpkg-deb -x "$d" / || stop "extraction of $(basename "$d")"; note "   unpacked $(basename "$d")"; n=$((n+1)); done
  [ "$n" -ge 2 ] || stop "zimbra-mariadb(-lib) packages missing from $dir"; }
# The server and the tools by the version unpacked: 11.4 ships mariadbd/mariadb-upgrade/mariadb-admin;
# 10.1 ships sbin/mysqld, bin/mysql_upgrade, bin/mysqladmin. We take the first present in this order, and
# a named STOP if none is. (dpkg-deb -x leaves both side by side after 11.4; the 11.4-first order
# picks the 11.4 binaries once unpacked.)
premier_exe() { local c; for c in "$@"; do [ -x "$c" ] && { echo "$c"; return 0; }; done; return 1; }
resoudre() {
  MARIADBD=$(premier_exe "$CN/sbin/mariadbd" "$CN/bin/mariadbd" "$CN/sbin/mysqld" "$CN/bin/mysqld") || stop "neither mariadbd nor mysqld in $CN (sbin/bin) after extraction"
  MYSQL=$(premier_exe "$CN/bin/mariadb" "$CN/bin/mysql") || stop "neither mariadb nor mysql (client) in $CN/bin"
  MYSADMIN=$(premier_exe "$CN/bin/mariadb-admin" "$CN/bin/mysqladmin") || stop "neither mariadb-admin nor mysqladmin in $CN/bin"
  UPG=$(premier_exe "$CN/bin/mariadb-upgrade" "$CN/bin/mysql_upgrade") || stop "neither mariadb-upgrade nor mysql_upgrade in $CN/bin"
  UPGVER=$("$UPG" --version 2>/dev/null | sed -n 's/.*Distrib \([0-9][0-9A-Za-z.+~-]*\),.*/\1/p'); }
mdb_start() { asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd.log 2>&1 &"; }
sock_up() { for _ in $(seq 1 40); do [ -S "$SOCK" ] && asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e 'select 1' >/dev/null 2>&1" && return 0; [ -S "$SOCK" ] && root_pw 'select 1' >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
root_empty() { asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -N -B -e \"$1\" 2>&1"; }
root_pw() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o"; asz "'$MYSQL' --defaults-extra-file='$o' -N -B -e \"$1\" 2>&1"; local r=$?; rm -f "$o"; return $r; }

# --- user, directories, minimal my.cnf (no version-specific sql_mode: NO_AUTO_CREATE_USER
#     no longer exists in 11.4; my.cnf compatibility is the runbook's business, not this test's) ---
getent passwd zimbra >/dev/null 2>&1 || useradd --system --home-dir "$Z" --shell /bin/bash zimbra
mkdir -p "$DATA" "$Z/log" "$Z/data/tmp" "$Z/db"
cat > "$MYCNF" <<EOF
[mysqld]
basedir       = $CN
datadir       = $DATA
socket        = $SOCK
port          = $PORT
user          = zimbra
bind-address  = 127.0.0.1
pid-file      = $Z/db/mysqld.pid
tmpdir        = $Z/data/tmp
innodb_data_file_path = ibdata1:10M:autoextend
innodb_buffer_pool_size = 128M
innodb_use_native_aio = 0
[client]
socket        = $SOCK
port          = $PORT
EOF
chown -R zimbra:zimbra "$Z/db" "$Z/log" "$Z/data" "$MYCNF"
INFO="$DATA/mysql_upgrade_info"; INFO2="$DATA/mariadb_upgrade_info"

# =================== PHASE 1: a real 10.1.25 datadir =====================================================
note "== PHASE 1: MariaDB 10.1.25 datadir =="
poser_debs "$PKG_1010"; resoudre
note "   mariadbd: $("$MARIADBD" --version 2>/dev/null | head -1); mariadb-upgrade: ${UPGVER:-?}"
case "$UPGVER" in 10.1.*) : ;; *) stop "the packages in $PKG_1010 are not a 10.1 (mariadb-upgrade says \"${UPGVER:-?}\")";; esac
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' >> $Z/log/install-1010.log 2>&1" \
  || stop "mysql_install_db 10.1.25 failed: $(tail -3 $Z/log/install-1010.log | tr '\n' ' ')"
mdb_start; sock_up || stop "10.1.25 did not open its socket ($(tail -3 $Z/log/mariadbd.log 2>/dev/null | tr '\n' ' '))"
note "   10.1.25 started, @@version = $(root_empty 'select @@version')"
# db.sql (the GA's real one if present) + SET PASSWORD root
if [ -f "$DBSQL" ]; then note "   db.sql: real $DBSQL ($(wc -l < "$DBSQL" | tr -d ' ') lines)"; install -o zimbra -g zimbra -m 0640 "$DBSQL" "$Z/db/db.sql"
else note "   db.sql: built-in representative"; printf "CREATE DATABASE IF NOT EXISTS zimbra;\nGRANT ALL ON *.* TO 'zimbra'@'localhost' IDENTIFIED BY 'zimbra';\nFLUSH PRIVILEGES;\n" > "$Z/db/db.sql"; chown zimbra:zimbra "$Z/db/db.sql"; fi
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= < '$Z/db/db.sql' 2>&1"); echo "$out" | grep -qiE 'ERROR' && stop "loading db.sql refused: $(echo "$out" | grep -iE 'ERROR' | head -1 | cut -c1-160)"
asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= --force 2>&1 <<SQL
SET PASSWORD FOR 'root'@'localhost' = PASSWORD('$RPW');
SQL" >/dev/null
# a few InnoDB test rows + a db.version, to prove the data goes through the migration
root_pw "CREATE DATABASE IF NOT EXISTS essai_mdb;
 CREATE TABLE essai_mdb.t (id INT PRIMARY KEY, v VARCHAR(64)) ENGINE=InnoDB;
 INSERT INTO essai_mdb.t VALUES (1,'alpha'),(2,'bravo'),(3,'charlie'),(4,'delta'),(5,'echo'),(6,'foxtrot'),(7,'golf'),(8,'hotel'),(9,'india'),(10,'juliet');" >/dev/null 2>&1 \
  || { ecart "cannot create the InnoDB test rows on 10.1: $(root_pw 'select 1')"; }
AV_N=$(root_pw "SELECT COUNT(*) FROM essai_mdb.t"); AV_S=$(root_pw "SELECT IFNULL(SUM(CRC32(v)),0) FROM essai_mdb.t")
AV_VER=$(root_pw 'select @@version')   # root has a password since the SET PASSWORD: through an option file
# mysql_upgrade_info at version 10.1.25, as on a server already in service (markMysqlUpgraded)
asz "printf %s '$UPGVER' > '$INFO'"; note "   mysql_upgrade_info written: $(cat "$INFO" 2>/dev/null)"
note "   BEFORE: @@version=$AV_VER; datadir state header=$(cat "$INFO" 2>/dev/null); essai_mdb.t rows=$AV_N checksum=$AV_S"
[ "${AV_N:-0}" = 10 ] || nonconcl "the 10 test rows are not in place on 10.1 (COUNT=$AV_N): migration cannot be exercised"

# --- SLOW stop ---
note "== PHASE 2: slow stop (innodb_fast_shutdown=0) =="
root_pw "SET GLOBAL innodb_fast_shutdown=0" >/dev/null 2>&1
fs=$(root_pw 'SELECT @@GLOBAL.innodb_fast_shutdown'); note "   innodb_fast_shutdown = ${fs:-?} (expected 0)"
avant_arret=$(wc -l < "$Z/log/mariadbd.log" 2>/dev/null || echo 0)   # [ERROR] is judged ONLY on the lines AFTER
mdb_stop; sleep 3
arret_propre=0
if root_pw 'select 1' >/dev/null 2>&1 || asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e 'select 1' >/dev/null 2>&1"; then
  nonconcl "10.1 still answers after the slow stop"
elif [ "${fs:-1}" != 0 ]; then
  nonconcl "innodb_fast_shutdown=${fs:-?}, not 0: slow stop not proven"
else
  apres=$(tail -n +"$((avant_arret + 1))" "$Z/log/mariadbd.log" 2>/dev/null)
  if ! printf '%s\n' "$apres" | grep -qiE 'Shutdown completed|Shutdown complete'; then
    nonconcl "no \"Shutdown complete\" after the stop request (stop lines: $(printf '%s' "$apres" | tr '\n' ' ' | cut -c1-200))"
  elif printf '%s\n' "$apres" | grep -qE '\[ERROR\]'; then
    nonconcl "[ERROR] AFTER the stop request: $(printf '%s\n' "$apres" | grep -E '\[ERROR\]' | tail -1 | cut -c1-140)"
  else
    arret_propre=1; note "   clean slow stop (fast_shutdown=0, \"Shutdown complete\", no [ERROR] after the stop request)"
  fi
fi
# If the slow stop is NOT proven clean, we do NOT judge the first 11.4 start (INCONCLUSIVE, not DIFF).
if [ "${arret_propre:-0}" != 1 ]; then note "   slow stop not proven clean -> phase 3 is not judged"; fin; code_de; exit $?; fi

# =================== PHASE 3: first start of 11.4 on the 10.1 datadir ====================================
note "== PHASE 3: 11.4.13 packages on top, first start on the 10.1 datadir =="
poser_debs "$PKG_114"; resoudre
note "   mariadbd: $("$MARIADBD" --version 2>/dev/null | head -1); mariadb-upgrade: ${UPGVER:-?}"
case "$UPGVER" in 11.4.*) : ;; *) stop "the packages in $PKG_114 are not an 11.4 (mariadb-upgrade says \"${UPGVER:-?}\")";; esac
# The log is recreated BY zimbra through the >> (the $Z/log directory belongs to zimbra); creating it as root here
# would make it unwritable by zimbra (nohup would fail without starting mariadbd; that was the defect).
rm -f "$Z/log/mariadbd-114.log"
asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd-114.log 2>&1 &"
if sock_up; then note "   11.4 STARTED on the 10.1 datadir; @@version = $(root_pw 'select @@version')"
  grep -qiE 'Upgrading redo log|log sequence|InnoDB.*start' "$Z/log/mariadbd-114.log" && note "   (redo log conversion seen in the log)"
elif [ -s "$Z/log/mariadbd-114.log" ]; then
  # the log shows a real start failure of 11.4 on the 10.1 datadir: it is a DIFF of the direct path.
  ecart "11.4 DOES NOT START on the 10.1 datadir (slow stop proven clean): the direct path does not hold; 11.4 log below"
  fin; code_de; exit $?
else
  # no log line: mariadbd was not started at all -> a defect of the test, not a migration failure.
  stop "mariadbd 11.4 left no log line: the server was not started (a defect of the test, not a migration failure)"
fi

# =================== PHASE 4: mariadb-upgrade (as zm-build 0006) ==========================================
note "== PHASE 4: mariadb-upgrade =="
O1=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n[mysql_upgrade]\nuser=root\npassword=%s\n' "$RPW" "$SOCK" "$RPW" > "$O1"; chown zimbra:zimbra "$O1"
asz "'$UPG' --defaults-extra-file='$O1' -S '$SOCK' > $Z/log/upgrade1.log 2>&1"; rc=$?
note "   mariadb-upgrade rc=$rc; end: $(tail -n 2 "$Z/log/upgrade1.log" | tr '\n' ' ' | cut -c1-200)"
[ "$rc" = 0 ] || ecart "mariadb-upgrade failed (rc=$rc): $(grep -iE 'error|fail' "$Z/log/upgrade1.log" | head -1 | cut -c1-160)"
AP_VER=$(root_pw 'select @@version'); AP_N=$(root_pw "SELECT COUNT(*) FROM essai_mdb.t"); AP_S=$(root_pw "SELECT IFNULL(SUM(CRC32(v)),0) FROM essai_mdb.t")
INFOVAL=$(cat "$INFO2" 2>/dev/null || cat "$INFO" 2>/dev/null)
note "   AFTER: @@version=$AP_VER; datadir state header=$INFOVAL; essai_mdb.t rows=$AP_N checksum=$AP_S"
case "$AP_VER" in 11.4.*) note "   server at 11.4" ;; *) ecart "after migration, @@version=\"$AP_VER\", expected 11.4.*" ;; esac
case "$INFOVAL" in 11.4.*) note "   state header (mariadb_upgrade_info) = $INFOVAL" ;; *) ecart "mariadb_upgrade_info=\"${INFOVAL:-absent}\", expected 11.4.*" ;; esac
[ -f "$INFO2" ] || note "   NOTE: 11.4 did not write mariadb_upgrade_info (wrote $(ls "$DATA"/*upgrade_info 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '))"
if [ "${AP_N:-x}" = "${AV_N:-y}" ] && [ "${AP_S:-x}" = "${AV_S:-y}" ]; then note "   data preserved (rows $AV_N->$AP_N, checksum $AV_S->$AP_S)"
else ecart "data changed by the migration: rows $AV_N->$AP_N, checksum $AV_S->$AP_S"; fi

# =================== PHASE 5: second mariadb-upgrade ("already upgraded") ================================
note "== PHASE 5: second mariadb-upgrade (must redo nothing) =="
asz "'$UPG' --defaults-extra-file='$O1' -S '$SOCK' > $Z/log/upgrade2.log 2>&1"; rc2=$?
note "   second mariadb-upgrade rc=$rc2; $(tail -n 2 "$Z/log/upgrade2.log" | tr '\n' ' ' | cut -c1-200)"
if grep -qiE 'already upgraded|is already up to date|No upgrade required' "$Z/log/upgrade2.log"; then note "   \"already upgraded\": the second pass redoes nothing"
elif [ "$rc2" = 0 ] && ! grep -qiE 'Running|Phase .*/.*:|Fixing|Upgrading' "$Z/log/upgrade2.log"; then note "   silent second pass (nothing rerun), rc=0"
else ecart "the second mariadb-upgrade redid steps instead of saying \"already upgraded\": $(grep -iE 'Phase|Running|Fixing|Upgrading' "$Z/log/upgrade2.log" | head -1 | cut -c1-140)"; fi
rm -f "$O1"; mdb_stop

fin; code_de; exit $?
