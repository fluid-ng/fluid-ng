#!/bin/bash
# Container half of outils/mariadb/essais/migration.sh: the migration of docs/migration-mariadb-11.4.md played on a
# test data directory, in a throwaway container, as root, without network. Mounts (read only unless said):
#   /w/in    migration.sh's inputs: mariadb/ (the scripts), zm-core-utils/ (bin and libexec pieces), zmupgrade.pl
#            (zm-build's subs), zm-db-conf/ (db.sql, create_database.sql), installeur-fonctions.sh (optional)
#   /w/d10   the 10.1.25 packages of the GA.10: zimbra-mariadb, zimbra-mariadb-lib, zimbra-base, zimbra-openssl-lib,
#            zimbra-tcmalloc-lib, and libaio1 if the image lacks it
#   /w/d11   the 11.4 packages: zimbra-mariadb and zimbra-mariadb-lib, with what they need and the image lacks
#            (zimbra-openssl-lib of the same GA, libpcre2-posix3); empty: the migration itself is skipped
#   /w/out   the results (read-write)
set -uo pipefail
IN=/w/in D10=/w/d10 D11=/w/d11 O=/w/out
exec > >(tee "$O/essai.log") 2>&1
Z=/opt/zimbra
DATA=$Z/db/data SOCK=$Z/data/tmp/mysql/mysql.sock MYCNF=$Z/conf/my.cnf ERRLOG=$Z/log/mysql_error.log
MARK=$Z/db/mariadb-11.marque
W=/var/tmp/migration-mariadb-11.4
MIG=$IN/mariadb/migration-11.4.sh
G=/w/gen                                         # the options files of the generation, root's
ok=0 ko=0 skip=0
check() { if eval "$2"; then echo "PASS  $1"; ok=$((ok + 1)); else echo "DIFF  $1"; ko=$((ko + 1)); fi; }
skipped() { echo "SKIP  $1"; skip=$((skip + 1)); }
step() { echo; echo "== $(date +%T) $*"; }
keep_work() { # the readings, logs and verdicts of the work directory (not secret/, not the copy nor the dumps)
  [ -d "$W" ] || return 0
  install -d "$O/travail"
  find "$W" -maxdepth 1 -type f \( -name '*.txt' -o -name '*.log' -o -name '*.fin' \) -exec cp {} "$O/travail/" \;
}
finish() {
  cp "$ERRLOG" "$O/mysql_error.log" 2> /dev/null
  keep_work
  echo; echo "$ok pass, $ko diff, $skip skip"
  echo "$ok pass, $ko diff, $skip skip" > "$O/essai.fin"
  [ "$ko" = 0 ] && exit 0 || exit 1
}
fatal() { echo "STOP : $*"; ko=$((ko + 1)); finish; }
mig() { # mig <name> <arguments of migration-11.4.sh>: output in $O/<name>.out, code in RC
  local name=$1; shift
  bash "$MIG" "$@" > "$O/$name.out" 2>&1; RC=$?
  sed "s/^/    $name | /" "$O/$name.out"
}
as_z() { su - zimbra -c "$1"; }
fin_of() { cat "$W/$1.fin" 2> /dev/null; }

# --- Packages ----------------------------------------------------------------------------------------------------
stub() { # stub <package> <version>: an empty package, for a dependency outside this test
  local d=/w/stubs/$1
  install -d "$d/DEBIAN"
  printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: essai <essai@exemple.invalid>\nDescription: stub for a test\n' \
    "$1" "$2" > "$d/DEBIAN/control"
  dpkg-deb -b "$d" "/w/stubs/$1.deb" > /dev/null
}
step "GA.10 packages: MariaDB 10.1.25"
one() { ls "$1"/$2 2> /dev/null | head -n 1; }
P10=()
for p in 'libaio1_*.deb' 'zimbra-base_*.deb' 'zimbra-openssl-lib_*.deb' 'zimbra-tcmalloc-lib_*.deb' \
  'zimbra-mariadb-lib_10.1.25-*.deb' 'zimbra-mariadb_10.1.25-*.deb'; do
  f=$(one "$D10" "$p")
  if [ -n "$f" ]; then P10+=("$f")
  elif [ "$p" != 'libaio1_*.deb' ]; then fatal "no $p in the 10.1 packages"; fi
done
install -d /w/stubs
stub zimbra-store-base 1.0.0-essai; stub zimbra-store 10.1.21-essai
dpkg -i "${P10[@]}" /w/stubs/zimbra-store-base.deb /w/stubs/zimbra-store.deb > "$O/dpkg-10.1.txt" 2>&1 \
  || { tail -n 15 "$O/dpkg-10.1.txt"; fatal "dpkg -i of the 10.1 packages"; }
V10=$(dpkg-query -W -f '${Version}' zimbra-mariadb)
check "zimbra-mariadb $V10 installed" '[[ $V10 == 10.1.25-* ]]'
check "mysqld 10.1: no missing library" '! ldd $Z/common/sbin/mysqld | grep -q "not found"'

# --- A Zimbra node, as far as MariaDB goes ----------------------------------------------------------------------
step "a Zimbra node, as far as MariaDB goes: localconfig, mysql.server, zmcontrol"
id zimbra > /dev/null 2>&1 || useradd -r -U -d $Z -s /bin/bash zimbra
usermod -d $Z -s /bin/bash zimbra 2> /dev/null
install -d -o zimbra -g zimbra $Z $Z/bin $Z/libexec $Z/conf $Z/db $Z/db/data $Z/data $Z/data/tmp $Z/data/tmp/mysql \
  $Z/log $Z/mailboxd
printf 'export PATH=%s/bin:%s/common/bin:/usr/sbin:/usr/bin:/sbin:/bin\n' $Z $Z > $Z/.bash_profile
chown zimbra:zimbra $Z/.bash_profile
for f in mysql.server mysqladmin mysql zmshutil; do install -m 755 "$IN/zm-core-utils/bin/$f" "$Z/bin/$f"; done
install -m 755 "$IN/zm-core-utils/libexec/zminiutil" "$Z/libexec/zminiutil"
# The passwords: root's with the characters an options file and SQL must quote (no single quote: the fake
# localconfig below gives it through a shell assignment).
RPW='Ab3"x\y z$w#9Q' ZPW=$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')
LC=$Z/conf/localconfig.essai
{
  printf '%s\n' zimbra_user=zimbra zimbra_home=$Z mailboxd_directory=$Z/mailboxd zimbra_tmp_directory=$Z/data/tmp \
    mysql_data_directory=$DATA mysql_mycnf=$MYCNF mysql_socket=$SOCK mysql_pidfile=$Z/log/mysql.pid \
    mysql_errlogfile=$ERRLOG zimbra_mysql_shutdown_timeout=60 zimbra_mysql_user=zimbra antispam_mysql_enabled=FALSE
  printf 'mysql_root_password=%s\nzimbra_mysql_password=%s\n' "$RPW" "$ZPW"
} > $LC
chown zimbra:zimbra $LC; chmod 600 $LC
# zmlocalconfig, as the scripts use it: -m nokey <key> (passwords masked without -s), -q -m export, -x and -s.
cat > $Z/bin/zmlocalconfig <<'EOF'
#!/bin/bash
LC=/opt/zimbra/conf/localconfig.essai
secret=0 fmt=plain keys=()
while [ $# -gt 0 ]; do
  case $1 in -s) secret=1 ;; -x|-q) ;; -m) fmt=$2; shift ;; *) keys+=("$1") ;; esac
  shift
done
value() { sed -n "s/^$1=//p" "$LC" | head -n 1; }
if [ "$fmt" = export ]; then
  while IFS='=' read -r k v; do printf '%s=%q; export %s;\n' "$k" "$v" "$k"; done < "$LC"
  exit 0
fi
for k in "${keys[@]}"; do
  v=$(value "$k")
  [[ $k == *password* ]] && [ $secret = 0 ] && v='*'
  if [ "$fmt" = nokey ]; then printf '%s\n' "$v"; else printf '%s = %s\n' "$k" "$v"; fi
done
EOF
# zmcontrol: MariaDB is the only service of this node.
cat > $Z/bin/zmcontrol <<'EOF'
#!/bin/bash
case ${1:-} in
  start) /opt/zimbra/bin/mysql.server start ;;
  stop) /opt/zimbra/bin/mysql.server stop ;;
  status) if /opt/zimbra/bin/mysql.server status > /dev/null 2>&1; then printf 'Host essai\n\tmailbox                 Running\n'; exit 0
          else printf 'Host essai\n\tmailbox                 Stopped\n'; exit 1; fi ;;
  *) echo "zmcontrol (essai) : start, stop, status"; exit 1 ;;
esac
EOF
chmod 755 $Z/bin/zmlocalconfig $Z/bin/zmcontrol
# Under Rosetta, binfmt_misc replaces argv[0]: "su -" starts no login shell and never reads .bash_profile.
# The node's tools go into the default PATH as well (a real server reads zimbra's profile).
ln -sf $Z/bin/* /usr/local/bin/
: > $Z/log/mailbox.log; chown zimbra:zimbra $Z/log/mailbox.log
check "zmlocalconfig as zimbra: mysql_data_directory, password masked without -s" \
  '[ "$(as_z "zmlocalconfig -x -m nokey mysql_data_directory")" = $DATA ] && [ "$(as_z "zmlocalconfig -m nokey mysql_root_password")" = "*" ]'

# zmmycnf of 10.1.21, as on a GA.10 node: no sql_mode, no explicit_defaults_for_timestamp.
cat > "$MYCNF" <<'EOF'

[mysqld]

basedir        = /opt/zimbra/common
datadir        = /opt/zimbra/db/data
socket         = /opt/zimbra/data/tmp/mysql/mysql.sock
pid-file       = /opt/zimbra/log/mysql.pid
bind-address   = 127.0.0.1
port           = 7306
user           = zimbra
tmpdir         = /opt/zimbra/data/tmp

external-locking
slow_query_log = 1
slow_query_log_file = /opt/zimbra/log/myslow.log

general_log_file = /opt/zimbra/log/mysql-mailboxd.log

long_query_time  = 1
log_queries_not_using_indexes

thread_cache_size = 110
max_connections   = 110

# We do a lot of writes, query cache turns out to be not useful.
query_cache_type = 0

sort_buffer_size = 1048576
read_buffer_size = 1048576

# (Num mailbox groups * Num tables in each group) + padding
table_open_cache = 1200

innodb_data_file_path          = ibdata1:10M:autoextend
innodb_buffer_pool_size        = 536870912
innodb_log_file_size           = 524288000
innodb_log_buffer_size         = 8388608
innodb_file_per_table

# Value is: 200 + max_connections + 2 * table_open_cache
innodb_open_files              = 2710

innodb_max_dirty_pages_pct     = 30
innodb_flush_method            = O_DIRECT
innodb_flush_log_at_trx_commit = 0
max_allowed_packet             = 16777216

[mysqld_safe]

log-error      = /opt/zimbra/log/mysqld.log
pid-file     = /opt/zimbra/log/mysql.pid


EOF
chown zimbra:zimbra "$MYCNF"; chmod 640 "$MYCNF"
cp -p "$MYCNF" /w/my.cnf.origine

# --- The test data directory -------------------------------------------------------------------------------------
step "the test data directory, as zmmyinit creates it"
as_z "$Z/common/share/mysql/scripts/mysql_install_db --basedir=$Z/common --defaults-file=$MYCNF" > "$O/install-db.txt" 2>&1 \
  || { tail -n 5 "$O/install-db.txt"; fatal "mysql_install_db"; }
install -d -m 700 $G
cnf() { local p=${2//\\/\\\\}; p=${p//\"/\\\"}; printf '[client]\npassword="%s"\n' "$p" > "$1"; chmod 600 "$1"; }
sqlq() { local s=${1//\\/\\\\}; printf '%s' "${s//\'/\\\'}"; }
cnf $G/vide.cnf ""; cnf $G/root.cnf "$RPW"
gen() { $Z/common/bin/mysql --defaults-extra-file="$1" -S $SOCK -u root -N -B "${@:2}"; }
as_z "$Z/bin/mysql.server start" > "$O/mysql.server-gen.txt" 2>&1
check "mysql.server start (10.1, as zimbra)" 'gen $G/vide.cnf -e "SELECT VERSION()" | grep -q "^10\.1\.25"'
sed "s|@ZIMBRA_HOME@|$Z/|g" "$IN/zm-db-conf/db.sql" | gen $G/vide.cnf || fatal "db.sql"
H=$(cat /proc/sys/kernel/hostname)
{
  printf "DROP USER ''@'localhost'; DROP USER ''@'%s';\n" "$H"
  for h in localhost "$H" 127.0.0.1 ::1; do printf "SET PASSWORD FOR 'root'@'%s' = PASSWORD('%s');\n" "$h" "$(sqlq "$RPW")"; done
  printf "SET PASSWORD FOR 'zimbra' = PASSWORD('%s');\n" "$ZPW"
  printf "SET PASSWORD FOR 'zimbra'@'localhost' = PASSWORD('%s');\n" "$ZPW"
  printf "SET PASSWORD FOR 'zimbra'@'localhost.localdomain' = PASSWORD('%s');\n" "$ZPW"
} | gen $G/vide.cnf 2> "$O/mots-de-passe.err" || { cat "$O/mots-de-passe.err"; fatal "passwords"; }
check "root logs in with the localconfig password (quote, backslash, space, dollar)" \
  '[ "$(gen $G/root.cnf -e "SELECT 1")" = 1 ]'
check "zimbra logs in through the mysql wrapper of zm-core-utils" '[ "$(as_z "mysql -N -B -e \"SELECT 1\"")" = 1 ]'

step "test data: 8 mailboxes, each in its own group"
gen $G/root.cnf <<'EOF' || fatal "numbers table"
CREATE DATABASE essai_tmp; CREATE TABLE essai_tmp.d (i INT);
INSERT INTO essai_tmp.d VALUES (0), (1), (2), (3), (4), (5), (6), (7), (8), (9);
CREATE TABLE essai_tmp.n (i INT PRIMARY KEY)
  SELECT a.i + 10 * b.i + 100 * c.i + 1000 * e.i AS i FROM essai_tmp.d a, essai_tmp.d b, essai_tmp.d c, essai_tmp.d e;
SET NAMES utf8;
INSERT INTO zimbra.config (name, value, description) VALUES ('db.version', '120', 'db schema version'),
  ('index.version', '4', 'index version'), ('essai.clé', 'valeur accentuée : été, cœur, 10 €', 'essai');
EOF
for m in 1 2 3 4 5 6 7 8; do
  n=$((400 * m + 600)) c=$(((400 * m + 600) / 4))
  sed "s/\${DATABASE_NAME}/mboxgroup$m/g" "$IN/zm-db-conf/create_database.sql" | gen $G/root.cnf || fatal "group $m"
  gen $G/root.cnf <<EOF || fatal "data of mailbox $m"
SET NAMES utf8; SET FOREIGN_KEY_CHECKS = 0;
INSERT INTO zimbra.mailbox (id, group_id, account_id, index_volume_id, item_id_checkpoint, comment, version, last_soap_access)
  VALUES ($m, $m, CONCAT(LPAD($m, 8, '0'), '-0000-4000-8000-', LPAD($m, 12, '0')), 2, 50000,
  'essai-0$m@exemple.invalid', '2.8', 1767225600);
INSERT INTO mboxgroup$m.mail_item (mailbox_id, id, type, parent_id, folder_id, date, size, name, metadata,
  mod_metadata, change_date, mod_content, uuid)
SELECT $m, f.id, 1, 1, 1, 1700000000, 0, f.name, CONCAT('d1:n', CHAR_LENGTH(f.name), ':', f.name, 'e'), f.id, 1700000000, f.id,
  CONCAT(LPAD($m, 8, '0'), '-0001-4000-8000-', LPAD(f.id, 12, '0'))
FROM (SELECT 1 id, 'USER_ROOT' name UNION ALL SELECT 2, 'Inbox' UNION ALL SELECT 3, 'Trash' UNION ALL SELECT 4, 'Junk'
  UNION ALL SELECT 5, 'Sent' UNION ALL SELECT 6, 'Drafts' UNION ALL SELECT 7, 'Contacts' UNION ALL SELECT 10, 'Calendar'
  UNION ALL SELECT 13, 'Emailed Contacts' UNION ALL SELECT 15, 'Tasks' UNION ALL SELECT 16, 'Briefcase'
  UNION ALL SELECT 257, 'Projets été') f;
INSERT INTO mboxgroup$m.mail_item (mailbox_id, id, type, date, size, subject, metadata, mod_metadata, change_date, mod_content)
SELECT $m, 1000 + i, 4, 1700000000 + i * 600, 2, CONCAT('Fil n° ', i, ' : relevé des écarts'), 'd1:nl2:i2ee',
  1000 + i, 1700000000 + i * 600, 1000 + i FROM essai_tmp.n WHERE i < $c;
INSERT INTO mboxgroup$m.mail_item (mailbox_id, id, type, parent_id, folder_id, index_id, imap_id, date, size, locator,
  blob_digest, unread, flags, sender, recipients, subject, metadata, mod_metadata, change_date, mod_content, uuid)
SELECT $m, 2000 + i, 5, 1000 + i % $c, IF(i % 3 = 0, 5, IF(i % 7 = 0, 257, 2)), 2000 + i, 2000 + i, 1700000000 + i * 300,
  1500 + (i * 37) % 90000, '1', SUBSTRING(TO_BASE64(UNHEX(SHA1(CONCAT($m, ':', i)))), 1, 27), i % 2, IF(i % 2 = 0, 0, 16),
  'Élodie Fèvre <elodie.fevre@exemple.invalid>', 'Jérôme Æbischer <jerome@exemple.invalid>',
  CONCAT('Réunion n° ', i, ' — ordre du jour, coût estimé ', (i * 7) % 1000, ' €'),
  CONCAT('d1:fi', i % 5, 'e1:si', 1500 + (i * 37) % 90000, 'ee'), 5000 + i, 1700000000 + i * 300, 5000 + i,
  CONCAT(LPAD($m, 8, '0'), '-0005-4000-8000-', LPAD(i, 12, '0'))
FROM essai_tmp.n WHERE i < $n;
INSERT INTO mboxgroup$m.mail_item (mailbox_id, id, type, folder_id, date, size, subject, metadata, mod_metadata,
  change_date, mod_content)
SELECT $m, 30000 + i, 6, 7, 1700000000 + i, 300, CONCAT('Contact n° ', i, ' — Zoé Lefèvre'),
  CONCAT('d4:fldsd9:firstName3:Zoé8:lastName8:Lefèvre5:email', 22 + LENGTH(i), ':zoe', i, '@exemple.invalidee'),
  30000 + i, 1700000000 + i, 30000 + i FROM essai_tmp.n WHERE i < 100;
INSERT INTO mboxgroup$m.mail_item (mailbox_id, id, type, folder_id, date, size, subject, metadata, mod_metadata,
  change_date, mod_content, uuid)
SELECT $m, 40000 + i, 11, 10, 1700000000 + i * 86400, 900, CONCAT('Comité n° ', i, ' à Besançon'), 'd1:vi1ee',
  40000 + i, 1700000000 + i * 86400, 40000 + i, CONCAT(LPAD($m, 8, '0'), '-0011-4000-8000-', LPAD(i, 12, '0'))
FROM essai_tmp.n WHERE i < 50;
INSERT INTO mboxgroup$m.appointment (mailbox_id, uid, item_id, start_time, end_time)
SELECT $m, CONCAT('essai-', $m, '-', i, '@exemple.invalid'), 40000 + i, TIMESTAMP('2026-01-05 09:00:00') + INTERVAL i DAY,
  TIMESTAMP('2026-01-05 10:30:00') + INTERVAL i DAY FROM essai_tmp.n WHERE i < 50;
EOF
done
gen $G/root.cnf -e "DROP DATABASE essai_tmp"
ITEMS=$(gen $G/root.cnf -e "SELECT SUM(n) FROM (SELECT COUNT(*) n FROM mboxgroup1.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup2.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup3.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup4.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup5.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup6.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup7.mail_item UNION ALL SELECT COUNT(*) FROM mboxgroup8.mail_item) s")
echo "8 mailboxes, $ITEMS items, $(du -sm $DATA | cut -f1) MB"
# What zmsetup (zm-build 0006) or prepare-upgrade writes when the file is missing: the version of mysql_upgrade.
VUP=$(as_z "$Z/common/bin/mysql_upgrade --version" | sed -n 's/.* Distrib \([0-9][0-9A-Za-z.+~-]*\),.*/\1/p')
as_z "printf %s '$VUP' > $DATA/mysql_upgrade_info"
check "mysql_upgrade_info: $VUP, zimbra's" '[ "$(cat $DATA/mysql_upgrade_info)" = 10.1.25-MariaDB ] && [ "$(stat -c %U $DATA/mysql_upgrade_info)" = zimbra ]'

# --- The installer's check, as upgrade runs it ------------------------------------------------------------------
# apt's candidate: the 11.4 packages if given, else an empty zimbra-mariadb 11.4.13 (the check reads its version only).
step "apt's candidate and the installer's check"
install -d /w/depot /w/archive/packages
P11=()
for p in 'zimbra-mariadb-lib_11.4.*.deb' 'zimbra-mariadb_11.4.*.deb'; do f=$(one "$D11" "$p"); [ -n "$f" ] && P11+=("$f"); done
if [ ${#P11[@]} = 2 ]; then cp "${P11[@]}" /w/depot/; TARGET=$(dpkg-deb -f "${P11[1]}" Version)
else
  stub zimbra-mariadb 11.4.13-1zimbra8.7b1.essai; cp /w/stubs/zimbra-mariadb.deb /w/depot/; TARGET=11.4.13-1zimbra8.7b1.essai
  P11=()
fi
(cd /w/depot && dpkg-scanpackages -m . > Packages 2> /dev/null)
rm -f /etc/apt/sources.list.d/*
echo 'deb [trusted=yes] file:/w/depot ./' > /etc/apt/sources.list
apt-get update -q > "$O/apt-update.txt" 2>&1 || { tail -n 5 "$O/apt-update.txt"; fatal "apt-get update"; }
check "apt candidate: zimbra-mariadb $TARGET" \
  '[ "$(LC_ALL=C apt-cache policy zimbra-mariadb | awk '"'"'$1 == "Candidate:" {print $2}'"'"')" = "$TARGET" ]'
GATE=0
if [ -s "$IN/installeur-fonctions.sh" ]; then GATE=1; else skipped "installer check: fluid-ng-installer without mariadb_mark_ok"; fi
gate() { # gate <name>: the installer's MariaDB check before upgrade; prints PASS, REFUSED, NO JUMP or UNREADABLE
  (
    ZIMBRA=$Z LOG=$O/installeur.log ARCHIVE_DIR=/w/archive MDB_MARK=$MARK
    . "$IN/installeur-fonctions.sh"
    MYSQL_VERSION="" MYSQL_TABLES="" MYSQL_TABLES_FILE="" MDB_JUMP=""
    if ! { mysql_state && mariadb_major; }; then echo UNREADABLE; exit 0; fi
    [ -n "$MDB_JUMP" ] || { echo "NO JUMP"; exit 0; }
    if mariadb_mark_ok "$FERME"; then echo PASS; else echo REFUSED; fi
  ) > "$O/porte-$1.txt" 2>&1
  sed "s/^/    porte-$1 | /" "$O/porte-$1.txt" >&2
  tail -n 1 "$O/porte-$1.txt"
}

# --- check, Zimbra running --------------------------------------------------------------------------------------
step "check, Zimbra running"
mig check-1 check
check "check: code 0, 'ok check : 0 ALERT'" '[ $RC = 0 ] && grep -qx "ok check : 0 ALERT" $O/check-1.out'
check "check: sql_mode of 10.1 read, zmmycnf's" 'grep -q "^sql_mode : NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION " $O/check-1.out'
check "check wrote nothing: no work directory, no marker" '[ ! -e $W ] && [ ! -e $MARK ]'
# Two options zmmycnf does not write, in two sections mysqld reads; the one under [mysqld_safe] is not mysqld's.
awk '{ print } /^\[mysqld\]/ { print "innodb_additional_mem_pool_size = 8388608" }' /w/my.cnf.origine > "$MYCNF"
printf '[mariadb]\ninnodb_log_files_in_group = 2\n' >> "$MYCNF"
printf '[mysqld_safe]\nnice = 0\n' >> "$MYCNF"
mig check-2 check
check "check: two my.cnf options that zmmycnf does not write, as ALERT, the one under [mysqld_safe] not" \
  'grep -q "^ALERT my.cnf : innodb_additional_mem_pool_size is not" $O/check-2.out && grep -q "^ALERT my.cnf : innodb_log_files_in_group is not" $O/check-2.out && ! grep -q "my.cnf : nice is not" $O/check-2.out && grep -qx "ok check : 2 ALERT" $O/check-2.out'
cp -p /w/my.cnf.origine "$MYCNF"

# --- prepare-upgrade: access closed, Zimbra stopped -------------------------------------------------------------
step "prepare-upgrade (what it does for MariaDB): closing noted, Zimbra stopped"
FERME=$(date '+%F %T'); sleep 1
as_z "zmcontrol stop" > "$O/zmcontrol-stop-1.txt" 2>&1
check "Zimbra stopped: no mysqld" '[ -z "$(pgrep -x "mysqld|mariadbd")" ]'
if [ $GATE = 1 ]; then
  r=$(gate sans-marque)
  check "installer, without a marker: refusal" '[ "$r" = REFUSED ] && grep -q "no migration marker" $O/porte-sans-marque.txt'
fi
mig after-tot after
check "after before before: refusal, nothing written" '[ $RC != 0 ] && grep -q "no readings from before" $O/after-tot.out && [ ! -e $W/after.fin ]'

# --- before ------------------------------------------------------------------------------------------------------
step "before"
t0=$SECONDS
mig before-1 before
echo "before : $((SECONDS - t0)) s"
check "before: code 0, 'ok before'" '[ $RC = 0 ] && grep -q "^ok before : " $W/before.fin'
check "marker: root's, 0644, not a link, MDB_FORMAT=1 first" \
  '[ -f $MARK ] && [ ! -L $MARK ] && [ "$(stat -c "%U %a" $MARK)" = "root 644" ] && [ "$(head -n 1 $MARK)" = MDB_FORMAT=1 ]'
check "marker: MDB_TABLES, MDB_DATADIR, MDB_COPIE" \
  'grep -qx MDB_TABLES=10.1.25-MariaDB $MARK && grep -qx "MDB_DATADIR=$DATA" $MARK && grep -qx "MDB_COPIE=$W/copie-10.1" $MARK'
check "marker: MDB_MANIFESTE, the sha256 of the copy's manifest" \
  'grep -qx "MDB_MANIFESTE=$(sha256sum < $W/manifeste-copie.txt | cut -d" " -f1)" $MARK'
check "cold copy: manifest equal to the datadir's, and to the datadir as it is" \
  'cmp -s $W/manifeste-copie.txt $W/manifeste-datadir.txt && cmp -s $W/manifeste-copie.txt <(cd $DATA && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum)'
check "slow shutdown: innodb_fast_shutdown = 0, log without [ERROR], 'Shutdown complete'" \
  'grep -qx "innodb_fast_shutdown = 0" $O/before-1.out && grep -A1 "^slow stop in " $O/before-1.out | grep -q "\[ERROR\] 0, .*\"Shutdown complete\" 1, \"Shutdown completed; log sequence number\" 1$"'
check "my.cnf: sql_mode and explicit_defaults_for_timestamp = 0 written, the original in .pre-mariadb-11.4" \
  'grep -qE "^sql_mode *= *NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION$" $MYCNF && grep -qE "^explicit_defaults_for_timestamp *= *0$" $MYCNF && cmp -s $MYCNF.pre-mariadb-11.4 /w/my.cnf.origine && [ ! -e $MYCNF.migration-11.4 ]'
check "my.cnf stays zimbra's" '[ "$(stat -c %U $MYCNF)" = zimbra ]'
check "readings and checksums: 10 databases, 8 mailboxes" \
  '[ "$(wc -l < $W/bases-avant.txt)" = 10 ] && [ "$(wc -l < $W/mailbox-avant.txt)" = 8 ] && [ -s $W/empreintes-avant.txt ]'
check "dumps: one per database, the mysql schema and the grants in secret/" \
  '[ "$(ls $W/dumps/*.sql | wc -l)" = 10 ] && [ -s $W/secret/mysql-schema.sql ] && [ -s $W/secret/grants.sql ]'
check "options files erased: secret/ without .cnf, no zimbra directory" \
  '[ -z "$(ls $W/secret/*.cnf 2> /dev/null)" ] && [ ! -e $Z/data/tmp/migration-mariadb ]'
check "no server runs after before" '[ -z "$(pgrep -x "mysqld|mariadbd")" ]'
if [ $GATE = 1 ]; then
  r=$(gate marque-1)
  check "installer, valid marker: passes" '[ "$r" = PASS ]'
fi
h=$(sha256sum < $MARK)
mig before-2 before
check "before a second time: refusal, marker unchanged" '[ $RC != 0 ] && grep -q "a marker already exists" $O/before-2.out && [ "$(sha256sum < $MARK)" = "$h" ]'

# A passing job of zimbra's crontab (zmstatuslog, a few seconds of java) must not be taken for a running Zimbra:
# before started while a short-lived java is there waits it out and reaches the next check (the marker, already there),
# rather than dying on "Zimbra is running". The single-glance code died there. The window is cut for the test.
cp /bin/sleep $Z/java; chmod 755 $Z/java; chown zimbra:zimbra $Z/java; su zimbra -s /bin/bash -c "$Z/java 4 &"
export MIGRATION_DOWN_TRIES=30 MIGRATION_DOWN_NAP=1
mig before-java before
unset MIGRATION_DOWN_TRIES MIGRATION_DOWN_NAP
check "before tolerates a passing crontab java and reaches the marker check" \
  '[ $RC != 0 ] && grep -q "a marker already exists" $O/before-java.out && ! grep -q "Zimbra is running" $O/before-java.out'
pkill -x -u zimbra java 2> /dev/null; sleep 1; rm -f $Z/java

# --- A restart of the machine between before and upgrade --------------------------------------------------------
step "a restart between before and upgrade: Zimbra comes back on 10.1"
as_z "zmcontrol start" > /dev/null 2>&1; sleep 2; as_z "zmcontrol stop" > /dev/null 2>&1
if [ $GATE = 1 ]; then
  r=$(gate marque-perimee)
  check "installer, stale marker: refusal ('has changed since the marker')" '[ "$r" = REFUSED ] && grep -q "has changed since the marker" $O/porte-marque-perimee.txt'
fi
mig status-1 status
check "status: marker not valid, the datadir changed" 'grep -q "^marque : non valide, the datadir has changed since the marker" $O/status-1.out'
as_z "zmcontrol start" > /dev/null 2>&1
mig abandon-1 abandon
check "abandon, 10.1 running: stopped, my.cnf put back, marker erased" \
  '[ $RC = 0 ] && [ -z "$(pgrep -x "mysqld|mariadbd")" ] && cmp -s $MYCNF /w/my.cnf.origine && [ ! -e $MYCNF.pre-mariadb-11.4 ] && [ ! -e $MARK ]'
mig cleanup-1 cleanup
check "cleanup without --force after an abandon: refusal" '[ $RC != 0 ] && [ -d $W ]'
mig cleanup-2 cleanup --force
check "cleanup --force: work directory erased" '[ $RC = 0 ] && [ ! -e $W ]'
mig before-3 before                             # the same window: prepare-upgrade is not run again

check "before again: 'ok before'" '[ $RC = 0 ] && grep -q "^ok before : " $W/before.fin'
if [ $GATE = 1 ]; then
  r=$(gate marque-2)
  check "installer, new marker: passes" '[ "$r" = PASS ]'
fi

# --- upgrade: the 11.4 packages, then zmupgrade's start and mysql_upgrade (zm-build 0006) ------------------------
if [ ${#P11[@]} != 2 ]; then
  skipped "upgrade and after: no 11.4 packages"
  finish
fi
step "upgrade: the 11.4 packages, then startSql and doMysqlUpgrade of zmupgrade"
# Their dependencies the image lacks, when given: in the same dpkg run, as the GA brings them in one apt transaction.
D11DEP=()
for p in 'zimbra-openssl-lib_*.deb' 'libpcre2-posix3_*.deb'; do f=$(one "$D11" "$p"); [ -n "$f" ] && D11DEP+=("$f"); done
echo "11.4 packages: $(printf '%s ' "${P11[@]##*/}")${D11DEP[@]+$(printf '%s ' "${D11DEP[@]##*/}")}"
dpkg -i ${D11DEP[@]+"${D11DEP[@]}"} "${P11[@]}" > "$O/dpkg-11.4.txt" 2>&1; rc=$?
if [ $rc != 0 ]; then
  grep -iE 'depends|dépend' "$O/dpkg-11.4.txt" | head -n 10
  dpkg -i --force-depends ${D11DEP[@]+"${D11DEP[@]}"} "${P11[@]}" >> "$O/dpkg-11.4.txt" 2>&1
fi
check "dpkg -i of the 11.4 packages: without a forced dependency" '[ $rc = 0 ]'
V11=$(dpkg-query -W -f '${Version}' zimbra-mariadb)
check "zimbra-mariadb $V11 installed" '[[ $V11 == 11.4.* ]]'
check "mariadbd 11.4: no missing library" '! ldd $Z/common/sbin/mariadbd 2> /dev/null | grep -q "not found" && [ -x $Z/common/sbin/mariadbd ]'
check "the package install did not start the database" '[ -z "$(pgrep -x "mysqld|mariadbd")" ]'
# mysql.server leaves without a word when mysqld_safe is not there, and startSql would then try for 20 minutes.
for f in common/bin/mysqld_safe common/bin/mysql_upgrade common/bin/mysqladmin common/bin/mysql; do
  [ -x "$Z/$f" ] || fatal "the 11.4 package lacks $Z/$f"
done
t0=$SECONDS; LOG11=$(stat -c %s "$ERRLOG" 2> /dev/null || echo 0)   # the 11.4's own lines start here
perl -I "$IN" "$IN/zmupgrade.pl" > "$O/zmupgrade.out" 2>&1; rc=$?
tail -c +$((LOG11 + 1)) "$ERRLOG" > "$O/journal-11.4-premier.txt"
cp "$Z/data/tmp/mysql_upgrade.out" "$O/" 2> /dev/null
sed 's/^/    zmupgrade | /' "$O/zmupgrade.out"
echo "zmupgrade (startSql, doMysqlUpgrade) : $((SECONDS - t0)) s"
check "startSql then doMysqlUpgrade: code 0" '[ $rc = 0 ] && grep -q "Running mysql_upgrade...done" $O/zmupgrade.out'
check "mariadb_upgrade_info at the package's version, zimbra's; mysql_upgrade_info removed" \
  '[[ "$(cat $DATA/mariadb_upgrade_info 2> /dev/null)" == ${V11%%-*}* ]] && [ "$(stat -c %U $DATA/mariadb_upgrade_info)" = zimbra ] && [ ! -e $DATA/mysql_upgrade_info ]'
check "first start of 11.4: 'Upgrading redo log', without crash recovery" \
  'grep -q "Upgrading redo log" $O/journal-11.4-premier.txt && ! grep -qiE "crash recovery|starting recovery|not shut ?down normally" $O/journal-11.4-premier.txt'
echo "[ERROR] of the first start:"; grep -E '\[ERROR\]' $O/journal-11.4-premier.txt | sed -E 's/^[0-9-]+ +[0-9:]+ +[0-9]+ +//' | cut -c1-160 | sort | uniq -c | sed 's/^/   /'
as_z "zmcontrol stop" > /dev/null 2>&1; as_z "zmcontrol start" > "$O/zmcontrol-start-11.txt" 2>&1
check "Zimbra restarted on 11.4 (STARTSERVERS)" 'as_z "zmcontrol status" > /dev/null'

# --- after -------------------------------------------------------------------------------------------------------
step "after"
t0=$SECONDS
mig after-1 after
echo "after : $((SECONDS - t0)) s"
check "after: code 0, 'ok after', 0 ALERT" '[ $RC = 0 ] && grep -q "^ok after : MariaDB ${V11%%-*}, 0 ALERT" $W/after.fin'
check "after: the 11.4 clients under their MariaDB name, no 'Deprecated program name'" '! grep -q "Deprecated program name" $O/after-1.out'
check "readings: databases, tables, rows, mailboxes, base accounts kept, identical checksums" \
  'for k in bases tables boites empreintes; do cmp -s $W/$k-avant.txt $W/$k-apres.txt || exit 1; done; [ -z "$(comm -23 $W/comptes-avant.txt $W/comptes-apres.txt)" ]'
check "accounts: mariadb.sys@localhost added, no other" \
  '[ "$(comm -13 $W/comptes-avant.txt $W/comptes-apres.txt)" = mariadb.sys@localhost ]'
check "variables: sql_mode, explicit_defaults_for_timestamp = 0 on 11.4" \
  'grep -qx "sql_mode	NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION" $W/vars-apres.txt && grep -qx "explicit_defaults_for_timestamp	0" $W/vars-apres.txt'
check "mariadb-check clean, second mariadb-upgrade 'already upgraded', mysql.user a view" \
  'grep -q "0 errors or warnings" $O/after-1.out && grep -q "^second mariadb-upgrade: [1-9]" $O/after-1.out && grep -q "^mysql.user: VIEW" $O/after-1.out'
check "restart of 11.4 in after: no [ERROR]" '! grep -q "^FAIL \[ERROR\] at the start" $O/after-1.out'
check "marker erased, Zimbra running" '[ ! -e $MARK ] && as_z "zmcontrol status" > /dev/null'
check "options files erased, zimbra's too" '[ -z "$(ls $W/secret/*.cnf 2> /dev/null)" ] && [ ! -e $Z/data/tmp/migration-mariadb ] && [ -z "$(ls $Z/data/tmp/mysql_upgrade.*.cnf 2> /dev/null)" ]'
if [ $GATE = 1 ]; then
  r=$(gate apres-migration)
  check "installer, after the migration: no more jump, no more marker requested" '[ "$r" = "NO JUMP" ]'
fi
keep_work
mig cleanup-3 cleanup
check "cleanup: work directory and my.cnf copy erased" '[ $RC = 0 ] && [ ! -e $W ] && [ ! -e $MYCNF.pre-mariadb-11.4 ]'
check "the root password appears in no output of the test" '! grep -rqF -- "$RPW" $O'
finish
