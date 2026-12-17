#!/bin/bash
# Essay of packages 0132: zimbra-perl-mail-spf moves to 3.20261105 (cbpolicyd loads Mail::SPF for its CheckSPF module).
# The recipe takes the tarball of the current maintainer (MBRADSHAW), built with Makefile.PL (no Module::Build), and ships no man page of
# the two programs it does not ship. The essay reads the version and the pin, reads the package the chain built, runs real SPF
# evaluations with the zimbra-perl modules of the chain, a real resolver and a small local name server, loads cbpolicyd's CheckSPF with it, and plays the
# test suite of the tarball with the Ubuntu modules (throwaway container, root, network for apt).
#   outils/paquets/essais/mail-spf.sh <packages git tree> <zcs-ng tree> <directory with the tarball> <pool of the chain: .../depot/pool> <the .deb the chain built> <zimbra-cluebringer .deb> [revision, default HEAD]
# Red on the series without 0132 (HEAD~1: 2.9.0 in the recipe) by its version and its pin only (v2.009 in perl-versions.def, 3.20261105 wanted); the
# SpamAssassin side is a non-regression essay (mail-spf-spamassassin.sh: SPF_PASS and SPF_FAIL with 2.9.0 as well).
set -u
P=$(cd "${1:?packages tree}" && pwd); Z=$(cd "${2:?zcs-ng tree}" && pwd); D=$(cd "${3:?tarball dir}" && pwd); POOL=$(cd "${4:?pool}" && pwd); DEB=${5:?deb}; CB=${6:?cluebringer deb}; REV=${7:-HEAD}
WANT=3.20261105
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
have=$(git -C "$P" show "$REV:perl-versions.def" | awk '$1=="MAIL_SPF"{print $3}')
t "the recipe takes Mail-SPF $WANT (it says: ${have:-nothing})" '[ "$have" = "$WANT" ]'
tar="$D/Mail-SPF-$WANT.tar.gz"; sum=$(sha256sum "$tar" 2>/dev/null | cut -c1-64)
pin=$(python3 -I -c '
import json,sys
for e in json.load(open(sys.argv[1]))["fichiers"]:
    if e["chemin"].endswith("/Mail-SPF-" + sys.argv[2] + ".tar.gz"): print(e["sha256"]); break' "$Z/outils/miroir/fichiers.json" "$WANT")
t "the tarball is pinned in fichiers.json, with its sha256" '[ -n "$sum" ] && [ "$sum" = "$pin" ]'
t "the package is $WANT, has no man page of programs it does not ship, no Module::Build" \
  '[ "$(dpkg-deb -f "$DEB" Version | cut -d- -f1)" = "$WANT" ] && ! dpkg-deb -c "$DEB" | grep -q "man/man1" && ! dpkg-deb -f "$DEB" Depends | grep -qi "module-build"'
X="$T/x"; mkdir -p "$X"
for p in zimbra-perl-base zimbra-perl-error zimbra-perl-netaddr-ip zimbra-perl-net-dns zimbra-perl-net-dns-resolver-programmable zimbra-perl-uri \
         zimbra-perl-config-inifiles zimbra-perl-dbi zimbra-perl-net-cidr zimbra-perl-net-cidr-lite zimbra-perl-timedate zimbra-perl-net-server zimbra-perl-cache-fastmmap zimbra-perl-socket; do
  f=$(ls "$POOL/$p"/*.deb 2>/dev/null | sort -V | tail -n 1); [ -n "$f" ] && dpkg-deb -x "$f" "$X"
done
dpkg-deb -x "$DEB" "$X"; dpkg-deb -x "$CB" "$X"
L="$X/opt/zimbra/common/lib/perl5"; ARCH=$(find "$L" -maxdepth 1 -type d -name '*linux*' | head -n 1)
INC="-I $L -I $ARCH -I $X/opt/zimbra/common/lib/policyd-2.1"
cat > "$T/spf.pl" <<'PL'
use strict; use warnings;
use Mail::SPF; use Net::DNS; use Net::DNS::Nameserver; use Net::DNS::Resolver;
# a real resolver against a small name server of the chain's Net::DNS (local): example.net has one SPF record, nothing else exists
my $port = 15353;
my $zone = qq(\$ORIGIN example.net.\n\@ IN SOA mname rname 2026 2h 1h 2w 1h\n\@ IN TXT "v=spf1 ip4:192.0.2.0/24 -all"\n);
open my $zfh, '<', \$zone or die "zone: $!";
my $ns = Net::DNS::Nameserver->new(LocalAddr => ['127.0.0.1'], LocalPort => $port, Verbose => 0, ZoneFile => $zfh) or die "name server: $!";
$ns->start_server(60);
sleep 2;
my $res = Net::DNS::Resolver->new(nameservers => ['127.0.0.1'], port => $port, retry => 1, retrans => 1);
my $srv = Mail::SPF::Server->new(dns_resolver => $res);
my @out;
for my $ip ('192.0.2.5', '198.51.100.9') {
  my $r = $srv->process(Mail::SPF::Request->new(versions => [1], scope => 'mfrom', identity => 'user@example.net', ip_address => $ip));
  push @out, "$ip=" . $r->code;
}
my $r = eval { $srv->process(Mail::SPF::Request->new(versions => [1], scope => 'mfrom', identity => 'user@no-such.example', ip_address => '192.0.2.5')) };
push @out, 'nxdomain=' . (defined $r ? $r->code : 'died');
print "version $Mail::SPF::Server::VERSION ", join(' ', @out), "\n";
$ns->stop_server;
PL
perl $INC "$T/spf.pl" > "$T/spf.out" 2>&1; cat "$T/spf.out" | head -3
t "real SPF evaluations with the modules of the chain: 192.0.2.5 pass, 198.51.100.9 fail, unknown domain none" 'grep -q "192.0.2.5=pass 198.51.100.9=fail nxdomain=none" "$T/spf.out"'
perl $INC -e 'require cbp::modules::CheckSPF; print "CheckSPF loaded\n"' > "$T/cb.out" 2>&1; head -3 "$T/cb.out"
t "cbpolicyd's CheckSPF module loads with it" 'grep -q "CheckSPF loaded" "$T/cb.out"'
( apt-get update -qq && apt-get install -y -qq liberror-perl libnet-dns-perl libnetaddr-ip-perl liburi-perl libnet-dns-resolver-programmable-perl ) >/dev/null 2>&1
mkdir -p "$T/src" && tar -xzf "$tar" -C "$T/src"
( cd "$T/src/Mail-SPF-$WANT" && perl Makefile.PL >/dev/null 2>&1 && make >/dev/null 2>&1 && make test > "$T/test.log" 2>&1 )
t "the test suite of the tarball passes ($(grep -E '^Files=' "$T/test.log" | cut -c1-60))" 'grep -q "^Result: PASS" "$T/test.log"'
echo "mail-spf : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
