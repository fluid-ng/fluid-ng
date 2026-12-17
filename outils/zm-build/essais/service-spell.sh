#!/bin/bash
# Test of zm-build 0010 (sources/zm-build/10.1.21) without VM: on an upgrade that purged zimbra-spell, zmsetup leaves
# the spell service out of zimbraServiceEnabled, and no longer takes the server for a spell server.
#   outils/zm-build/essais/service-spell.sh <zm-build tree with the series>
# getInstalledPackages, isEnabled and configSetEnabledServices (zmsetup.pl), with @packageList and %packageServiceMap,
# taken as they are from the tree, then from the base tag as a control, run by perl against stand-ins: dpkg -s is a
# list of installed packages, zmprov gs prints the services of the server in LDAP, setLdapServerConfig records what it
# would write. Perl only, no container.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,8p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); R=$(cd "$E/../../.." && pwd); Z=$(cd "$1" && pwd)
S=$Z/rpmconf/Install/zmsetup.pl
BASE=$(cat "$R/sources/zm-build/10.1.21/base")
grep -q 'zimbra-spell is not installed: left out' "$S" || { echo "zmsetup.pl without patch 0010: $S"; exit 2; }
ko=0
check() { if eval "$2"; then echo "PASS      $1"; else echo "DIFF      $1"; ko=1; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

extract() {  # <zmsetup.pl> <output>
    { awk '/^my @packageList = \(/,/^\);/' "$1"
      awk '/^my %packageServiceMap = \(/,/^\);/' "$1"
      for s in getInstalledPackages isEnabled configSetEnabledServices; do awk "/^sub $s \\{/,/^}/" "$1"; done
      echo '1;'
    } > "$2"
}
extract "$S" "$T/arbre.pl"
git -C "$Z" show "$BASE:rpmconf/Install/zmsetup.pl" > "$T/base-zmsetup.pl"
extract "$T/base-zmsetup.pl" "$T/base.pl"
for f in arbre base; do
    check "$f: the three functions and the two tables extracted" \
      '[ "$(grep -cE "^(sub (getInstalledPackages|isEnabled|configSetEnabledServices) \{|my (@packageList|%packageServiceMap) = \()" "$T/$f.pl")" = 5 ]'
done

# zmprov gs <server>: the services of the server, from the environment (SERVICES_INSTALLED, SERVICES_ENABLED).
cat > "$T/zmprov" <<'SH'
#!/bin/sh
for s in $SERVICES_INSTALLED; do echo "zimbraServiceInstalled: $s"; done
for s in $SERVICES_ENABLED; do echo "zimbraServiceEnabled: $s"; done
SH
chmod +x "$T/zmprov"
cat > "$T/harnais.pl" <<'PL'
# The globals zmsetup.pl declares, and stand-ins for what the three functions call.
our (%config, %options, %configStatus, %enabledPackages, %installedPackages, %prevInstalledPackages, %enabledServices,
     %installedWebapps, @installedServiceList, @enabledServiceList, @webappList, $newinstall, $debug, $ZMPROV);
my @installed = split ' ', $ENV{PACKAGES};
my @writes;
sub detail {}
sub progress { print STDERR @_ }
sub configLog {}
sub startLdap { 0 }
sub isNetwork { 0 }
sub runAsZimbra { 0 }
sub runAsRoot { 0 }
sub isInstalled { my $p = shift; return scalar grep { $_ eq $p } @installed }
sub getLocalConfig { my $k = shift; return { zimbra_server_hostname => "srv.test", ldap_url => "ldap://srv.test:389" }->{$k} }
sub setLdapServerConfig { shift if @_ % 2; push @writes, [@_]; 0 }
$newinstall = 0; $ZMPROV = $ENV{ZMPROV}; %config = (HOSTNAME => "srv.test");
@webappList = qw(service zimbra zimbraAdmin zimlet); %installedWebapps = map { $_ => "Enabled" } @webappList;
do $ENV{ZMSETUP} or die "do $ENV{ZMSETUP}: $@ $!";
getInstalledPackages();
my $spell = isEnabled("zimbra-spell") ? 1 : 0;
configSetEnabledServices();
my %w; for my $c (@writes) { my @a = @$c; while (@a) { my ($k, $v) = splice @a, 0, 2; push @{$w{$k}}, $v } }
print "spell_serveur=$spell\n";
print "installed=", join(",", sort @{$w{zimbraServiceInstalled} || []}), "\n";
print "enabled=", join(",", sort @{$w{zimbraServiceEnabled} || []}), "\n";
PL
joue() {  # <name> <tree|base> <installed packages> <services installed in LDAP> <services enabled in LDAP>
    ZMSETUP="$T/$2.pl" ZMPROV="$T/zmprov" PACKAGES="$3" SERVICES_INSTALLED="$4" SERVICES_ENABLED="$5" \
        perl "$T/harnais.pl" > "$T/$1.out" 2> "$T/$1.err"
    sed "s/^/  $1: /" "$T/$1.out"
}
sans="zimbra-core zimbra-ldap zimbra-mta zimbra-store"
avec="$sans zimbra-spell zimbra-apache"
ldap="stats ldap mta mailbox spell"

echo "--- upgrade that purged zimbra-spell, spell still in LDAP"
joue purge arbre "$sans" "$ldap" "$ldap"
check "tree: no longer a spell checker server (no aspell.php URL)" 'grep -qx "spell_serveur=0" "$T/purge.out"'
check "tree: spell out of zimbraServiceEnabled" \
  'grep -q "^enabled=" "$T/purge.out" && ! grep "^enabled=" "$T/purge.out" | grep -qw spell'
check "tree: spell out of zimbraServiceInstalled" '! grep "^installed=" "$T/purge.out" | grep -qw spell'
check "tree: the other services stay (mailbox, mta, ldap, stats)" \
  '[ "$(grep "^enabled=" "$T/purge.out" | grep -ow -E "mailbox|mta|ldap|stats" | sort -u | tr "\n" " ")" = "ldap mailbox mta stats " ]'
check "tree: zmsetup says so" 'grep -q "Service spell enabled, but zimbra-spell is not installed" "$T/purge.err"'

echo "--- control: the tag $BASE, same server"
joue temoin base "$sans" "$ldap" "$ldap"
check "base: the control reads spell_serveur=1" 'grep -qx "spell_serveur=1" "$T/temoin.out"'
check "base: writes other than the tree's" 'grep "^enabled=" "$T/temoin.out" | grep -qw spell'

echo "--- zimbra-spell still installed: nothing changes"
joue garde arbre "$avec" "$ldap" "$ldap"
check "tree, zimbra-spell installed: spell checker server, spell enabled and installed" \
  'grep -qx "spell_serveur=1" "$T/garde.out" && grep "^enabled=" "$T/garde.out" | grep -qw spell && grep "^installed=" "$T/garde.out" | grep -qw spell'
check "tree, zimbra-spell installed: no message" '! grep -q "zimbra-spell is not installed" "$T/garde.err"'
check "tree and base, zimbra-spell installed: same writes" \
  'joue garde-base base "$avec" "$ldap" "$ldap" > /dev/null; cmp -s "$T/garde.out" "$T/garde-base.out"'

echo "--- spell already removed from LDAP (fluid-ng-spell-config install): nothing changes"
joue retire arbre "$sans" "stats ldap mta mailbox" "stats ldap mta mailbox"
check "tree and base, no spell anywhere: same writes, no message" \
  'joue retire-base base "$sans" "stats ldap mta mailbox" "stats ldap mta mailbox" > /dev/null; cmp -s "$T/retire.out" "$T/retire-base.out" && ! grep -q "not installed" "$T/retire.err"'

[ $ko = 0 ] && echo "service-spell: pass" || echo "service-spell: fail"
exit $ko
