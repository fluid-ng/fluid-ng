#!/bin/bash
# Test, on the real MariaDB 11.4.13 (our zimbra-mariadb .deb), of the two zmresetmysqlpassword fixes
# found by hand on a VM running MariaDB 11.4:
#   A - read the accounts in TWO columns (SELECT User, Host): with -N -B a tab INSIDE a value comes out as a literal
#       "\t", but the COLUMN separator is a real tab;
#   B - do not let the password leak when a SET PASSWORD fails: the 11.4 client copies the query (with
#       PASSWORD('<clear>')) to STDERR on error, and only redirecting stderr cuts it (no flag does; proved
#       separately). Positive control included: without the redirection, the password does leak.
# .deb mounted at /debs, extracted to /r. Run as root in a noble container (libaio + python3).
set -u
B=/r/opt/zimbra/common; export LD_LIBRARY_PATH=$B/lib
DATA=/data; SOCK=$DATA/m.sock; mkdir -p "$DATA"; chmod 777 "$DATA"
ok=0; ko=0
chk(){ if [ "$1" = ok ]; then echo "  PASS  $2"; ok=$((ok+1)); else echo "  DIFF  $2"; ko=$((ko+1)); fi; }
dpkg-deb -x "$(ls /debs/zimbra-mariadb_*.deb | head -1)" /r       # the 11.4 server/client
dpkg-deb -x "$(ls /debs/zimbra-mariadb-lib_*.deb | head -1)" /r   # libmariadb
"$B"/share/mysql/scripts/mariadb-install-db --no-defaults --basedir="$B" --datadir="$DATA" \
    --auth-root-authentication-method=normal --skip-test-db >/tmp/i.log 2>&1 || { echo "init KO"; tail /tmp/i.log; exit 2; }
start(){ "$B"/sbin/mariadbd --no-defaults --basedir="$B" --datadir="$DATA" --socket="$SOCK" "$@" --user=root >/tmp/d.log 2>&1 &
         MP=$!; for _ in $(seq 1 40); do [ -S "$SOCK" ] && return 0; sleep 0.5; done; echo "mysqld KO"; tail /tmp/d.log; exit 2; }
stop(){ kill "$MP" 2>/dev/null; wait "$MP" 2>/dev/null; }   # SIGTERM = clean shutdown, independent of the root password (which changes during the test)
m(){ "$B"/bin/mariadb --no-defaults -S "$SOCK" -u root "$@"; }
PW='Rr4kLmNo8pQ'; PWF=/tmp/.pw; ( umask 077; printf '%s' "$PW" > "$PWF" )

# --- cycle 1: the accounts, created in normal mode (as the installation does). root* already exist (install-db). ---
start
m 2>/dev/null <<SQL
CREATE OR REPLACE USER 'zimbra'@'localhost' IDENTIFIED BY 'old1';
CREATE OR REPLACE USER 'zimbra'@'%' IDENTIFIED BY 'old1';
CREATE OR REPLACE USER 'sockonly'@'localhost' IDENTIFIED VIA unix_socket;
GRANT ALL ON *.* TO 'zimbra'@'localhost';
SQL
stop

# --- cycle 2: the FIXED reset logic, under --skip-grant-tables ---
start --skip-grant-tables
db(){ m --protocol=socket "$@"; }
hostrows=$(db -N -B -Dmysql <<'EOF'
SELECT User, Host FROM mysql.user
 WHERE User IN ('zimbra', 'root') AND plugin IN ('', 'mysql_native_password');
EOF
)
echo "== A: rows read =="; printf '%s\n' "$hostrows" | sed 's/^/   /'
nz=$(printf '%s\n' "$hostrows" | grep -c '^zimbra'); hs=$(printf '%s\n' "$hostrows" | grep -c sockonly)
[ "$nz" = 2 ] && [ "$hs" = 0 ] && chk ok "A: SELECT User,Host reads the 2 zimbra accounts, filters out the unix_socket account" || chk x "A: accounts read nz=$nz sockonly=$hs"
bad=0; while IFS=$'\t' read -r u h; do [ -n "$u" ] && [ -z "$h" ] && bad=1; done <<< "$hostrows"
[ "$bad" = 0 ] && chk ok "A: each row splits into user AND host (no literal '\\t')" || chk x "A: a row does not split (escaped tab)"

# The echo is a client behavior on ERROR, independent of privileges: we trigger it with a query that carries the
# password and surely fails (missing table, ERROR 1146), a faithful stand-in for a "SET PASSWORD ... PASSWORD(...)"
# that would fail. We do it BEFORE the real SET PASSWORD: that one does FLUSH PRIVILEGES, which restores the privilege
# checks and changes root's password - after which "-u root" without a password can no longer reconnect.
echo "== B: forced error (query carrying the password, missing table) - leak? =="
printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW" | db -Dmysql >/tmp/fix.out 2>/dev/null
grep -qF -f "$PWF" /tmp/fix.out && chk x "B: LEAK despite stderr cut" || chk ok "B: stderr redirected -> the password does NOT leak on error"
printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW" | db -Dmysql >/tmp/wit.out 2>&1
grep -qF -f "$PWF" /tmp/wit.out && chk ok "B: control - WITHOUT the redirection, the password LEAKS (the 11.4 echo exists)" || chk x "B: control does not leak (the test does not exercise the echo)"

echo "== --force (zmmyinit pattern): stderr cut, the error is skipped, no leak =="
{ printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW"; printf "SELECT 42 AS a_tourne;\n"; } | db --force -Dmysql >/tmp/force.out 2>/dev/null
f_leak=no; grep -qF -f "$PWF" /tmp/force.out && f_leak=yes
f_cont=no; grep -q 'a_tourne' /tmp/force.out && grep -q 42 /tmp/force.out && f_cont=yes
[ "$f_leak" = no ] && [ "$f_cont" = yes ] && chk ok "--force: the next query runs, stderr cut, no leak" || chk x "--force: leak=$f_leak continues=$f_cont"

# The real SET PASSWORD last (FLUSH PRIVILEGES first): succeeds for every account read, stderr redirected.
echo "== B: real SET PASSWORD (after the echo tests) =="
if { printf 'FLUSH PRIVILEGES;\n'
     while IFS=$'\t' read -r u h; do [ -n "$u" ] || continue
       printf "SET PASSWORD FOR '%s'@'%s' = PASSWORD('%s');\n" "$u" "$h" "$PW"
     done <<< "$hostrows"
   } | db -Dmysql 2>/dev/null; then chk ok "B: SET PASSWORD of every account succeeds (2-column read)"; else chk x "B: SET PASSWORD failed"; fi
stop

# --- cycle 3: the new password is in place ---
start
if "$B"/bin/mariadb --no-defaults -S "$SOCK" -u zimbra --password="$PW" -e "SELECT 1" >/dev/null 2>&1; then
  chk ok "B: zimbra logs in with the new password (through the socket)"; else chk x "B: zimbra does not log in with the new password"; fi
stop; rm -f "$PWF"
echo; echo "VERDICT $ok PASS / $ko DIFF"; [ "$ko" = 0 ]
