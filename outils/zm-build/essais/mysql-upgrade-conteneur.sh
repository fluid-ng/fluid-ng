#!/bin/bash
# Test of zm-build 0006 in a throwaway jammy container, against a real MariaDB (jammy's 10.6.7, from universe,
# release pocket only): the subs of the patch, extracted as they are from zmupgrade.pm and zmsetup.pl by
# mysql-upgrade.sh, which runs this script.
#   /w/essai : the extracted subs and this script (read only), /w/out : results
set -uo pipefail
E=/w/essai; O=/w/out
ok=0; ko=0
check() { if eval "$2"; then echo "PASS  $1"; ok=$((ok+1)); else echo "DIFF  $1"; ko=$((ko+1)); fi; }

arch=$(dpkg --print-architecture)
rm -f /etc/apt/sources.list.d/*
# fr.archive.ubuntu.com, a mirror of every pocket: an outage of archive.ubuntu.com stops no test; ports (arm64)
# stays.
if [ "$arch" = amd64 ]; then echo 'deb http://fr.archive.ubuntu.com/ubuntu jammy main universe' > /etc/apt/sources.list
else echo 'deb http://ports.ubuntu.com/ubuntu-ports jammy main universe' > /etc/apt/sources.list; fi
apt-get update -q > "$O/apt.log" 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
    mariadb-server mariadb-client procps >> "$O/apt.log" 2>&1 || { echo "apt failed"; tail -20 "$O/apt.log"; exit 1; }

# --- A Zimbra-like layout -------------------------------------------------------------------------------------
useradd -r -d /opt/zimbra -s /bin/bash zimbra
install -d -o zimbra -g zimbra /opt/zimbra /opt/zimbra/data /opt/zimbra/data/tmp /opt/zimbra/data/tmp/mysql \
    /opt/zimbra/db /opt/zimbra/db/data /opt/zimbra/log /opt/zimbra/conf
install -d /opt/zimbra/common/bin /opt/zimbra/bin
for t in mysql_upgrade mysql mysqlcheck mariadb mariadb-check mariadb-upgrade; do
    ln -s "/usr/bin/$t" "/opt/zimbra/common/bin/$t"
done
SOCK=/opt/zimbra/data/tmp/mysql/mysql.sock
# innodb_use_native_aio = 0: InnoDB uses neither io_uring nor libaio. A container's default seccomp filter may refuse
# io_uring (rootless podman: io_uring_setup gives ENOSYS, and mariadbd aborts at start-up); this keeps the filter as
# it is. The test is about the upgrade subs, not about InnoDB's I/O path.
cat > /opt/zimbra/conf/my.cnf <<EOF
[mysqld]
basedir = /usr
datadir = /opt/zimbra/db/data
socket = $SOCK
pid-file = /opt/zimbra/log/mysql.pid
bind-address = 127.0.0.1
port = 7306
user = zimbra
skip-name-resolve
innodb_use_native_aio = 0
EOF
chmod 644 /opt/zimbra/conf/my.cnf
# Characters an options file must quote: a double quote, a hash, a space, a dollar.
MDP='Ab3"x#y z$w9Q'
export ESSAI_MDP=$MDP
{ printf '[client]\nuser=root\npassword="'; printf '%s' "$MDP" | sed 's/["\\]/\\&/g'; printf '"\n'; } > /opt/zimbra/conf/.essai-admin.cnf
chown zimbra:zimbra /opt/zimbra/conf/.essai-admin.cnf; chmod 600 /opt/zimbra/conf/.essai-admin.cnf
cat > /opt/zimbra/bin/mysqladmin <<EOF
#!/bin/sh
exec /usr/bin/mariadb-admin --defaults-extra-file=/opt/zimbra/conf/.essai-admin.cnf -S $SOCK "\$@"
EOF
chmod 755 /opt/zimbra/bin/mysqladmin

start_db() {
    su - zimbra -c "/usr/sbin/mariadbd --defaults-file=/opt/zimbra/conf/my.cnf >> /opt/zimbra/log/mysqld.log 2>&1 &"
    for _ in $(seq 1 60); do [ -S $SOCK ] && /opt/zimbra/bin/mysqladmin ping >/dev/null 2>&1 && return 0; sleep 1; done
    return 1
}
stop_db() { kill "$(cat /opt/zimbra/log/mysql.pid 2>/dev/null)" 2>/dev/null; for _ in $(seq 1 60); do [ -e /opt/zimbra/log/mysql.pid ] || return 0; sleep 1; done; }

mariadb-install-db --defaults-file=/opt/zimbra/conf/my.cnf --user=zimbra > "$O/install-db.log" 2>&1 || { echo "install-db failed"; exit 1; }
echo "install-db : mysql_upgrade_info $( [ -e /opt/zimbra/db/data/mysql_upgrade_info ] && echo present || echo absent)"
su - zimbra -c "/usr/sbin/mariadbd --defaults-file=/opt/zimbra/conf/my.cnf >> /opt/zimbra/log/mysqld.log 2>&1 &"
for _ in $(seq 1 60); do [ -S $SOCK ] && break; sleep 1; done
printf "ALTER USER root@localhost IDENTIFIED VIA mysql_native_password USING PASSWORD('%s');\n" "$MDP" | mariadb -S $SOCK -u root \
    || { echo "root password refused"; exit 1; }
check "the server answers with the password (mysqladmin wrapper)" '/opt/zimbra/bin/mysqladmin ping >/dev/null 2>&1'

# --- The harness: the subs of the patch, with localconfig and the log as zmsetup has them -----------------------
H=/w/harnais.pl
{
    cat <<'EOF'
use strict;
package main;
our %lc = (zimbra_tmp_directory => "/opt/zimbra/data/tmp", mysql_socket => "/opt/zimbra/data/tmp/mysql/mysql.sock",
           mysql_mycnf => "/opt/zimbra/conf/my.cnf", mysql_data_directory => "/opt/zimbra/db/data",
           mysql_root_password => $ENV{ESSAI_MDP});
our $logfile = "/w/out/zmsetup.log";
our $SU = "su - zimbra -c ";
sub getLocalConfig { return $lc{$_[0]}; }
sub detail { open(my $l, '>>', $logfile); print $l "$_[0]\n"; close $l; }
sub progress { print $_[0]; detail($_[0]); }
EOF
    cat "$E/runAsZimbra.pl" "$E/markMysqlUpgraded.pl"
    printf '\npackage zmupgrade;\nuse File::Temp qw(tempfile);\nmy $su = "su - zimbra -c";\n'
    cat "$E/isSqlRunning.pl" "$E/doMysqlUpgrade.pl"
    cat <<'EOF'

package main;
my $what = shift;
if ($what eq 'upgrade') { exit(zmupgrade::doMysqlUpgrade() ? 1 : 0); }
if ($what eq 'mark') { markMysqlUpgraded(); exit 0; }
die "upgrade or mark\n";
EOF
} > $H
perl -c $H 2>&1 | sed 's/^/perl -c : /'

# Every command line on the machine, sampled while the harness runs.
sample() { : > "$O/cmdlines.$1"; while [ -e /w/echantillon ]; do
    for f in /proc/[0-9]*/cmdline; do { tr '\0' ' ' < "$f"; } 2>/dev/null; echo; done >> "$O/cmdlines.$1"; done; }
run() { # run <name> <harness arg>: output in $O/<name>.out, rc in RC
    touch /w/echantillon; sample "$1" & local s=$!
    perl $H "$2" > "$O/$1.out" 2>&1; RC=$?
    rm -f /w/echantillon; wait $s
    sed "s/^/    $1 | /" "$O/$1.out"
}
leaks() { grep -c -F 'x#y z' "$O/cmdlines.$1"; }
INFO=/opt/zimbra/db/data/mysql_upgrade_info

# 1. No mysql_upgrade_info (a data directory from zmmyinit before the patch): mysql_upgrade runs in full.
rm -f $INFO
run complet upgrade
check "1. without mysql_upgrade_info: returns 0, 'done.'" '[ $RC = 0 ] && grep -q "Running mysql_upgrade...done\." $O/complet.out'
check "1. the file is written by mysql_upgrade" '[ -s $INFO ]'
check "1. the sampling saw mysql_upgrade and its children ($(wc -l < $O/cmdlines.complet) lines sampled)" \
    'grep -q "mysql_upgrade --defaults-file=/opt/zimbra/data/tmp/mysql_upgrade\." $O/cmdlines.complet && grep -q -- "--defaults-file=/tmp/mysql_upgrade-" $O/cmdlines.complet'
check "1. the password appears in no command line" '[ "$(leaks complet)" = 0 ]'
check "1. nor in the zmsetup log" '! grep -q -F "x#y z" $O/zmsetup.log'
check "1. the log holds the command, without the password" 'grep -q -- "--defaults-file=/opt/zimbra/data/tmp/mysql_upgrade\..*\.cnf -S" $O/zmsetup.log'
check "1. the options file is removed" '[ -z "$(ls /opt/zimbra/data/tmp/mysql_upgrade.*.cnf 2>/dev/null)" ]'
check "1. mysql_upgrade did run (phases in its output)" 'grep -q "Phase" /opt/zimbra/data/tmp/mysql_upgrade.out'

# 2. Same version: nothing to do.
run meme upgrade
check "2. same version: returns 0, 'not needed'" '[ $RC = 0 ] && grep -q "not needed, the tables are at $(cat $INFO) already\." $O/meme.out'

# 3. markMysqlUpgraded, as after zmmyinit: writes the version that mysql_upgrade compares.
rm -f $INFO
run marque mark
check "3. markMysqlUpgraded writes $(cat $INFO 2>/dev/null) (zimbra's, no newline)" '[ "$(stat -c %U $INFO)" = zimbra ] && [ "$(tail -c1 $INFO | od -An -c | tr -d " ")" != "\n" ]'
run apres-marque upgrade
check "3. then mysql_upgrade does nothing" '[ $RC = 0 ] && grep -q "not needed" $O/apres-marque.out'
n0=$(wc -l < $O/zmsetup.log); run marque-2 mark
check "3. a file already there is not written again" '[ "$(wc -l < $O/zmsetup.log)" = "$n0" ]'

# 4. Wrong password: mysql_upgrade fails, the upgrade stops.
ESSAI_MDP=faux; export ESSAI_MDP; rm -f $INFO
run faux upgrade
check "4. wrong password: returns 1, 'failed (exit status N)'" '[ $RC = 1 ] && grep -q "Running mysql_upgrade...failed (exit status [1-9]" $O/faux.out'
ESSAI_MDP=$MDP; export ESSAI_MDP

# 5. The server stops under mysql_upgrade: a stand-in that stops it and fails like mysql_upgrade does
#    ("Lost connection", exit 1).
rm /opt/zimbra/common/bin/mysql_upgrade
cat > /opt/zimbra/common/bin/mysql_upgrade <<'EOF'
#!/bin/sh
kill -TERM "$(cat /opt/zimbra/log/mysql.pid)"
echo "ERROR 2013 (HY000) at line 657: Lost connection to MySQL server during query"; echo "FATAL ERROR: Upgrade failed"; exit 1
EOF
chmod 755 /opt/zimbra/common/bin/mysql_upgrade
run plante upgrade
check "5. server stopped under mysql_upgrade: returns 1, failure announced" '[ $RC = 1 ] && grep -q "failed (exit status 1)" $O/plante.out'
rm -f /opt/zimbra/log/mysql.pid; start_db

# 6. mysql_upgrade says 0 but the server no longer answers: wait two minutes, then stop.
cat > /opt/zimbra/common/bin/mysql_upgrade <<'EOF'
#!/bin/sh
kill "$(cat /opt/zimbra/log/mysql.pid)"; sleep 3; exit 0
EOF
t0=$(date +%s); run muet upgrade; t1=$(date +%s)
check "6. returns 0 but the server is silent: returns 1 after $((t1 - t0)) s" '[ $RC = 1 ] && grep -q "failed: mysqld does not answer after it" $O/muet.out && [ $((t1 - t0)) -ge 120 ]'

# 7. The server restarts within the wait (as mysqld_safe does): the upgrade goes on.
cat > /opt/zimbra/common/bin/mysql_upgrade <<'EOF'
#!/bin/sh
exit 0
EOF
stop_db; ( sleep 12; start_db ) & r=$!
run relance upgrade; wait $r
check "7. server restarted during the wait: returns 0" '[ $RC = 0 ] && grep -q "done\." $O/relance.out'

# --- zmsetup's log: created 0600, an existing 0644 file restricted, a symbolic link refused -------------------
L=$(grep -h 'sysopen(LOGFILE' "$E/log-lignes.txt" | sed 's/^[0-9]*://')
C=$(grep -h 'chmod(0600' "$E/log-lignes.txt" | sed 's/^[0-9]*://')
journal() { perl -e 'use strict; use Fcntl qw(O_WRONLY O_CREAT O_TRUNC O_NOFOLLOW); my $logfile = $ARGV[0]; '"$L $C"' print LOGFILE "x\n"; close LOGFILE;' "$1" 2>&1; }
rm -f /tmp/zl1; journal /tmp/zl1
check "log: created 0600" '[ "$(stat -c %a /tmp/zl1)" = 600 ]'
: > /tmp/zl2; chmod 644 /tmp/zl2; journal /tmp/zl2
check "log: a 0644 file already there goes to 0600" '[ "$(stat -c %a /tmp/zl2)" = 600 ]'
ln -s /tmp/cible /tmp/zl3; out=$(journal /tmp/zl3)
check "log: a symbolic link is refused ($out)" '[ ! -e /tmp/cible ] && grep -q "Can.t open" <<<"$out"'

echo "$ok pass, $ko diff"
[ $ko = 0 ]
