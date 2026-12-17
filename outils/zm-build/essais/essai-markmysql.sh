#!/bin/sh
# Test of markMysqlUpgraded (zm-build 0016, rpmconf/Install/zmsetup.pl): the subroutine writes the datadir state
# file under the RIGHT name for the server's major version (mariadb_upgrade_info on MariaDB 11, mysql_upgrade_info
# on 10.x) and treats the datadir as ALREADY marked when EITHER name is present (as the installer reads them).
# So a fresh 11.4 install no longer writes mysql_upgrade_info (which mariadb-upgrade 11.4 ignores and deletes),
# and the next GA does not rerun a full mariadb-upgrade for nothing.
#
# We EXTRACT the real subroutine from the patched zmsetup.pl (argument, default /opt/zimbra/libexec/zmsetup.pl) and
# give it stubs (getLocalConfig -> test datadir; detail -> trace; runAsZimbra -> system) plus a FAKE
# /opt/zimbra/common/bin/mysql_upgrade that prints the version read from /tmp/faux-version. No real MariaDB needed.
# Run AS ROOT in a throwaway container (it replaces /opt/zimbra/common/bin/mysql_upgrade and restores it).
# Closed verdict: PASS if each case writes/omits what it should, DIFF otherwise, STOP if patch 0016 is missing.
#
#   sh essai-markmysql.sh [path/zmsetup.pl]
set -u
ZMSETUP=${1:-/opt/zimbra/libexec/zmsetup.pl}
[ -f "$ZMSETUP" ] || { echo "STOP: zmsetup.pl not found ($ZMSETUP)"; exit 2; }
grep -q 'sub markMysqlUpgraded' "$ZMSETUP" || { echo "STOP: markMysqlUpgraded missing from $ZMSETUP"; exit 2; }
grep -q 'mariadb_upgrade_info' "$ZMSETUP" || { echo "STOP: $ZMSETUP does not carry patch 0016 (mariadb_upgrade_info missing)"; exit 2; }
command -v perl >/dev/null || { echo "STOP: perl missing"; exit 2; }
W=$(mktemp -d); VERDICT=PASS
ko() { echo "DIFF: $*"; VERDICT=DIFF; }

FU=/opt/zimbra/common/bin/mysql_upgrade
mkdir -p "$(dirname "$FU")"
[ -e "$FU" ] && cp -p "$FU" "$W/reel" 2>/dev/null
restaure() { if [ -e "$W/reel" ]; then cp -p "$W/reel" "$FU"; else rm -f "$FU"; fi; rm -rf "$W" /tmp/faux-version; }
trap restaure EXIT INT TERM
cat > "$FU" <<'EOF'
#!/bin/sh
[ "$1" = --version ] && echo "mysql_upgrade Ver 1.0 Distrib $(cat /tmp/faux-version 2>/dev/null), for Linux on x86_64"
EOF
chmod +x "$FU"

# harness.pl: stubs + the REAL extracted subroutine + a call. The datadir is $ARGV[0].
{ printf '%s\n' 'use strict; use warnings;' \
    'our $DATADIR = $ARGV[0];' \
    'sub getLocalConfig { my $k = shift; return ($k eq "mysql_data_directory") ? $DATADIR : ""; }' \
    'sub detail { print "  detail: @_\n"; }' \
    'sub runAsZimbra { my $c = shift; return system("/bin/sh","-c",$c); }'
  sed -n '/^sub markMysqlUpgraded/,/^}/p' "$ZMSETUP"
  printf '%s\n' 'markMysqlUpgraded();'
} > "$W/harness.pl"
perl -c "$W/harness.pl" >/dev/null 2>&1 || { echo "STOP: the extracted subroutine does not compile"; exit 2; }

# case 1: fresh datadir, 11.4 server -> mariadb_upgrade_info (and NOT mysql_upgrade_info)
D="$W/d1"; mkdir -p "$D"; printf '%s' '11.4.13-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l1" 2>&1
{ [ -f "$D/mariadb_upgrade_info" ] && [ "$(cat "$D/mariadb_upgrade_info")" = '11.4.13-MariaDB' ]; } || ko "case 1: mariadb_upgrade_info missing or wrong ($(cat "$D/mariadb_upgrade_info" 2>/dev/null))"
[ -f "$D/mysql_upgrade_info" ] && ko "case 1: mysql_upgrade_info wrongly written on an 11.4"
echo "case 1 (fresh 11.4): $(ls "$D" | tr '\n' ' ')"

# case 2: replay -> idempotent (nothing changes, no other name created)
cp "$D/mariadb_upgrade_info" "$W/av2"
perl "$W/harness.pl" "$D" >"$W/l2" 2>&1
cmp -s "$D/mariadb_upgrade_info" "$W/av2" || ko "case 2: mariadb_upgrade_info changed on the second pass"
[ -f "$D/mysql_upgrade_info" ] && ko "case 2: mysql_upgrade_info created on the second pass"
echo "case 2 (11.4 replay): unchanged"

# case 3: fresh datadir, 10.1 server -> mysql_upgrade_info (and NOT mariadb_upgrade_info)
D="$W/d3"; mkdir -p "$D"; printf '%s' '10.1.25-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l3" 2>&1
{ [ -f "$D/mysql_upgrade_info" ] && [ "$(cat "$D/mysql_upgrade_info")" = '10.1.25-MariaDB' ]; } || ko "case 3: mysql_upgrade_info missing or wrong"
[ -f "$D/mariadb_upgrade_info" ] && ko "case 3: mariadb_upgrade_info wrongly written on a 10.x"
echo "case 3 (fresh 10.1): $(ls "$D" | tr '\n' ' ')"

# case 4: datadir ALREADY marked mysql_upgrade_info (old 10.x) + 11.4 server -> rewrites NOTHING (reads both names)
D="$W/d4"; mkdir -p "$D"; printf '%s' '10.1.25-MariaDB' > "$D/mysql_upgrade_info"; printf '%s' '11.4.13-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l4" 2>&1
[ -f "$D/mariadb_upgrade_info" ] && ko "case 4: mariadb_upgrade_info created although mysql_upgrade_info existed (must read both names and do nothing)"
[ "$(cat "$D/mysql_upgrade_info")" = '10.1.25-MariaDB' ] || ko "case 4: mysql_upgrade_info changed"
echo "case 4 (already marked, 11.4): $(ls "$D" | tr '\n' ' ')"

echo "VERDICT: $VERDICT"
[ "$VERDICT" = PASS ]
