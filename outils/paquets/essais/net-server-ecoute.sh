#!/bin/bash
# Essay of packages 0129: zimbra-perl-net-server moves to 2.014. cbpolicyd runs on Net::Server::PreFork and is told
# host=localhost. The essay reads the version of the recipe, the pin of the tarball, runs the test suite of that version, and starts
# a PreFork server configured the way cbpolicyd does it: on a host without IPv6 it must listen at 127.0.0.1.
#   outils/paquets/essais/net-server-ecoute.sh <packages git tree> <zcs-ng tree> <directory of the Net-Server tarballs> [revision, default HEAD]
# Play it in a container whose IPv6 is switched off (podman run --sysctl net.ipv6.conf.all.disable_ipv6=1
# --sysctl net.ipv6.conf.default.disable_ipv6=1 --sysctl net.ipv6.conf.lo.disable_ipv6=1). Red on the series without 0129 (HEAD~1: 2.009).
set -u
P=$(cd "${1:?packages tree}" && pwd); Z=$(cd "${2:?zcs-ng tree}" && pwd); D=$(cd "${3:?tarballs}" && pwd); REV=${4:-HEAD}
WANT=2.014
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
have=$(git -C "$P" show "$REV:perl-versions.def" | awk '$1=="NET_SERVER"{print $3}')
t "the recipe takes Net-Server $WANT (it says: ${have:-nothing})" '[ "$have" = "$WANT" ]'
tar="$D/Net-Server-$WANT.tar.gz"
sum=$(sha256sum "$tar" 2>/dev/null | cut -c1-64)
pin=$(python3 -I -c '
import json,sys
for e in json.load(open(sys.argv[1]))["fichiers"]:
    if e["chemin"].endswith("/Net-Server-" + sys.argv[2] + ".tar.gz"): print(e["sha256"]); break' "$Z/outils/miroir/fichiers.json" "$WANT")
t "the recipe applies no patch to 2.014 (no patch file, empty series, no Patch line in the spec)" \
  '! git -C "$P" ls-tree -r --name-only "$REV" -- thirdparty/perl-net-server | grep -q "patches/Net-Server-2.009-RT132245" && [ -z "$(git -C "$P" show "$REV:thirdparty/perl-net-server/zimbra-perl-net-server/debian/patches/series" | tr -d "[:space:]")" ] && ! git -C "$P" show "$REV:thirdparty/perl-net-server/zimbra-perl-net-server/rpm/SPECS/net-server.spec" | grep -qiE "^(Patch[0-9]*:|%patch)"'
t "the tarball is pinned in fichiers.json, with its sha256" '[ -n "$sum" ] && [ "$sum" = "$pin" ]'
mkdir -p "$T/src" && tar -xzf "$tar" -C "$T/src" 2>/dev/null
S="$T/src/Net-Server-$WANT"
( cd "$S" && perl Makefile.PL >/dev/null 2>&1 && make >/dev/null 2>&1 && make test > "$T/test.log" 2>&1 )
t "the test suite of $WANT passes ($(grep -E '^Files=' "$T/test.log" | cut -c1-70))" 'grep -q "^Result: PASS" "$T/test.log"'
cat > "$T/srv.pl" <<'PL'
use strict; use warnings;
package T; use base 'Net::Server::PreFork';
sub process_request { my $s = shift; print "ok\n"; }
package main;
# the way cbpolicyd starts it: host from its configuration file, port, no ipv given
T->run(host => 'localhost', port => 10031, min_servers => 1, max_servers => 2, min_spare_servers => 1, max_spare_servers => 1,
       background => 0, log_level => 0, setsid => 0);
PL
perl -I "$S/lib" "$T/srv.pl" >/dev/null 2>"$T/srv.err" & pid=$!
sleep 3
t "a PreFork server told host=localhost listens at 127.0.0.1:10031" 'timeout 3 bash -c "exec 3<>/dev/tcp/127.0.0.1/10031" 2>/dev/null'
kill $pid 2>/dev/null; wait $pid 2>/dev/null
v6=$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null || echo ?)
echo "(IPv6 disabled in this container: $v6 ; localhost resolves to: $(getent ahosts localhost | awk '{print $1}' | sort -u | tr '\n' ' '))"
echo "net-server-ecoute : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
