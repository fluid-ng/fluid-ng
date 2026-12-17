#!/bin/bash
# Test of the INITIALIZATION of a MariaDB 11.4 database by a FRESH install, in a container, with the real
# zimbra-mariadb 11.4 package. It replays zmmyinit's init sequence (not the full script, which needs the whole
# zimbra runtime, but what it does to the database):
#   mysql_install_db -> mariadbd start -> root login with an empty password -> db.sql load
#   (creation of the zimbra user) -> SET PASSWORD root -> zmmypasswd sequence (zimbra password) ->
#   JDBC-style login (TCP, password) as zimbra@127.0.0.1:7306.
#
# Since MariaDB 10.4, mysql_install_db authenticates root by socket (unix_socket) by default; the init
# logs in as root with an empty password, so it needs the "normal" method. The test shows it
# before and after, two phases on fresh datadirs, using the "zimbra" system user:
#   CONTROL: mysql_install_db WITHOUT --auth-root-authentication-method=normal -> the root password login
#            is REFUSED (auth: ERROR 1698, or 1045 "Access denied for user 'root'@'localhost'").
#            Any other failure (socket, 2002, etc.) = STOP, no false green.
#   NORMAL: mysql_install_db WITH the normal method -> root with an empty password logs in, db.sql loads,
#            SET PASSWORD root (--force), zmmypasswd sequence for zimbra, and zimbra@127.0.0.1:7306 with a
#            password (TCP) logs in.
#
# Run AS ROOT in a noble/jammy container that has the package's system dependencies. No secret: the
# test passwords are fixed and throwaway, through an option file / standard input.
#
#   bash essai-mdb-neuf.sh <zimbra-mariadb 11.4 .deb directory>   (default: ./sorties/thirdparty_mariadb)
#
# db.sql: set DBSQL=<path> to load the real one (/opt/zimbra/db/db.sql, shipped by zimbra-core); otherwise a
# built-in representative db.sql creates zimbra@'%'/localhost/localhost.localdomain. Writes /tmp/mdb-neuf.fin
# (verdict) and /tmp/mdb-neuf.txt (log).
set -u
PKGS=${1:-./sorties/thirdparty_mariadb}
Z=/opt/zimbra
CN=$Z/common
MYCNF=$Z/my.cnf
DATA=$Z/db/data
SOCK=$Z/db/mysql.sock
PORT=7306
RPW='Essai-Root-7306'               # test root password, throwaway
ZPW='Essai-Zimbra-7306'             # test zimbra password, throwaway (neither one on a command line)
R=/tmp/mdb-neuf.txt; : > "$R"
VERDICT=PASS
note() { echo "$*" | tee -a "$R"; }
ecart() { VERDICT=DIFF; note "DIFF: $*"; }
stop() { echo "STOP: $*" | tee /tmp/mdb-neuf.fin >&2; mdb_stop 2>/dev/null; exit 2; }
[ "$(id -u)" = 0 ] || stop "run as root in the container"

# --- package ---
for p in "$PKGS"/zimbra-mariadb-lib_*.deb "$PKGS"/zimbra-mariadb_*.deb; do
  d=$(ls $p 2>/dev/null | head -1); [ -n "$d" ] || stop "package missing: $p"
  dpkg-deb -x "$d" / || stop "extraction of $(basename "$d")"
  note "extracted $(basename "$d")"
done
[ -x "$CN/share/mysql/scripts/mysql_install_db" ] || stop "$CN/share/mysql/scripts/mysql_install_db missing from the package"
MARIADBD=$CN/sbin/mariadbd; [ -x "$MARIADBD" ] || MARIADBD=$CN/bin/mariadbd
MYSQL=$CN/bin/mysql; [ -x "$MYSQL" ] || MYSQL=$CN/bin/mariadb
MYSADMIN=$CN/bin/mysqladmin; [ -x "$MYSADMIN" ] || MYSADMIN=$CN/bin/mariadb-admin
note "mariadbd: $MARIADBD; client: $MYSQL; version: $("$MARIADBD" --version 2>/dev/null | head -1)"

# --- user and directories, as in production ---
getent passwd zimbra >/dev/null 2>&1 || useradd --system --home-dir "$Z" --shell /bin/bash zimbra
mkdir -p "$DATA" "$Z/log" "$Z/data/tmp" "$Z/db"
# [client] carries the socket AND the port: without a [client] section, the client takes the compiled-in default
# socket, not the [mysqld] one (that is what gave a false 2002 "refused" in the first draft).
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
[client]
socket        = $SOCK
port          = $PORT
EOF
chown -R zimbra:zimbra "$Z/db" "$Z/log" "$Z/data" "$MYCNF"

asz() { su zimbra -s /bin/bash -c "$1"; }                       # runs as zimbra, like zmmyinit
mdb_start() { asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd.log 2>&1 &"; }
sock_up() { for _ in $(seq 1 30); do [ -S "$SOCK" ] && return 0; sleep 1; done; return 1; }
root_empty() { asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e \"$1\" 2>&1"; }   # root, empty password
# root with the RPW password, through an option file (never in argv)
root_pw() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o"; asz "'$MYSQL' --defaults-extra-file='$o' -e \"$1\" 2>&1"; local r=$?; rm -f "$o"; return $r; }
mdb_stop() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o" 2>/dev/null; asz "'$MYSADMIN' --defaults-extra-file='$o' shutdown 2>/dev/null" || asz "'$MYSADMIN' --defaults-file='$MYCNF' -u root --password= shutdown 2>/dev/null" || { pkill -u zimbra -f "[m]ariadbd" 2>/dev/null; sleep 2; }; rm -f "$o"; }
fresh() { mdb_stop 2>/dev/null; sleep 1; rm -rf "$DATA"/* "$SOCK"; chown -R zimbra:zimbra "$Z/db"; }

# =================== CONTROL: socket method, root by password must be REFUSED (auth) ======================
note "== CONTROL (mysql_install_db socket method, default) =="
fresh
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' >> $Z/log/install-temoin.log 2>&1" || note "   (control install_db nonzero code, noted)"
mdb_start
sock_up || stop "control: mariadbd did not open its socket ($(tail -3 $Z/log/mariadbd.log 2>/dev/null | tr '\n' ' '))"
out=$(root_empty "show databases")
if [ -z "$out" ] || ! echo "$out" | grep -qiE 'ERROR'; then
  ecart "the control should refuse root by password (socket method), yet the login succeeded"
elif echo "$out" | grep -qE 'ERROR 1698|ERROR 1045|Access denied for user .root.@.localhost.'; then
  note "   root with an empty password: REFUSED (auth) as expected: $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-120)"
else
  stop "control inconclusive: the failure is not an authentication refusal (1698/1045): $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-140)"
fi
mdb_stop

# =================== FIXED: normal method, the whole fresh path must work =================================
note "== FIXED (mysql_install_db --auth-root-authentication-method=normal) =="
fresh
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' --auth-root-authentication-method=normal >> $Z/log/install-corrige.log 2>&1" || stop "mysql_install_db --auth-root-authentication-method=normal failed: $(tail -3 $Z/log/install-corrige.log | tr '\n' ' ')"
mdb_start
sock_up || stop "fixed: mariadbd did not open its socket"
out=$(root_empty "select 1")
echo "$out" | grep -qiE 'ERROR' && stop "root with an empty password refused after the normal method: $(echo "$out" | grep -E 'ERROR' | head -1)"
note "   root with an empty password: LOGGED IN"

# db.sql: the real one if DBSQL is set, otherwise a representative one that creates zimbra like the GA ('%',
# localhost, localhost.localdomain), with an initial password that the zmmypasswd sequence then changes.
if [ -n "${DBSQL:-}" ] && [ -f "$DBSQL" ]; then
  note "   db.sql: real $DBSQL ($(wc -l < "$DBSQL" | tr -d ' ') lines)"
  install -o zimbra -g zimbra -m 0640 "$DBSQL" "$Z/db/db.sql"
else
  note "   db.sql: built-in representative (zimbra@'%'/localhost/localhost.localdomain)"
  cat > "$Z/db/db.sql" <<EOF
CREATE DATABASE IF NOT EXISTS zimbra;
GRANT ALL ON *.* TO 'zimbra'@'%' IDENTIFIED BY 'zimbra';
GRANT ALL ON *.* TO 'zimbra'@'localhost' IDENTIFIED BY 'zimbra';
GRANT ALL ON *.* TO 'zimbra'@'localhost.localdomain' IDENTIFIED BY 'zimbra';
FLUSH PRIVILEGES;
EOF
  chown zimbra:zimbra "$Z/db/db.sql"
fi
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= < '$Z/db/db.sql' 2>&1")
echo "$out" | grep -qiE 'ERROR' && stop "loading db.sql refused: $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-160)"
note "   db.sql loaded"

# SET PASSWORD root with --force (missing host forms tolerated), password on standard input.
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= --force 2>&1 <<SQL
SET PASSWORD FOR 'root'@'localhost' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'127.0.0.1' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'::1' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'localhost.localdomain' = PASSWORD('$RPW');
SQL")
root_pw "select 1" >/dev/null 2>&1 || stop "root does not log in with its password after SET PASSWORD (--force): $(echo "$out" | grep -E 'ERROR' | head -1)"
note "   SET PASSWORD root (--force): root logs in by password"

# zmmypasswd sequence for zimbra, as root-by-password (mysql_as_root), password on standard input.
out=$(root_pw "SET PASSWORD FOR 'zimbra' = PASSWORD('$ZPW'); SET PASSWORD FOR 'zimbra'@'localhost' = PASSWORD('$ZPW'); SET PASSWORD FOR 'zimbra'@'localhost.localdomain' = PASSWORD('$ZPW');")
echo "$out" | grep -qiE 'ERROR' && ecart "zmmypasswd sequence (SET PASSWORD zimbra) failed: $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-160)"
note "   SET PASSWORD zimbra done"

# JDBC-style login: TCP on 127.0.0.1:7306, by PASSWORD, as zimbra. Password through an option file.
OPTS=$(mktemp); printf '[client]\nuser=zimbra\npassword=%s\nhost=127.0.0.1\nport=%s\nprotocol=tcp\n' "$ZPW" "$PORT" > "$OPTS"; chown zimbra:zimbra "$OPTS"
if asz "'$MYSQL' --defaults-extra-file='$OPTS' -e 'select current_user(), @@port' 2>/tmp/zim-conn.err"; then
  note "   zimbra@127.0.0.1:$PORT by password (TCP): LOGGED IN"
else
  ecart "zimbra@127.0.0.1:$PORT by password (TCP) REFUSED: $(tr -d '\n' < /tmp/zim-conn.err | tail -c 160)"
fi
rm -f "$OPTS"
mdb_stop

note "VERDICT $VERDICT $(date '+%F %T')"
echo "VERDICT $VERDICT" > /tmp/mdb-neuf.fin
echo "end: /tmp/mdb-neuf.fin -> $(cat /tmp/mdb-neuf.fin)"
