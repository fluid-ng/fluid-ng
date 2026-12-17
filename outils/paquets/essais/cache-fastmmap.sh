#!/bin/bash
# Essay of packages 0130: zimbra-perl-cache-fastmmap moves to 1.67 (cbpolicyd keeps its groups and policies in a
# Cache::FastMmap shared by its processes). The recipe leaves t/2.t and t/23.t out of dh_auto_test, because they load Test::Deep, which
# the chain image does not have; this essay plays them with Test::Deep, and checks the package the chain built.
#   outils/paquets/essais/cache-fastmmap.sh <packages git tree> <zcs-ng tree> <directory with the tarball> <the .deb the chain built> [revision, default HEAD]
# Needs a build container with network for one apt-get install (libtest-deep-perl, Ubuntu archive, throwaway container).
# Red on the series without 0130 (HEAD~1: 1.43 in the recipe).
set -u
P=$(cd "${1:?packages tree}" && pwd); Z=$(cd "${2:?zcs-ng tree}" && pwd); D=$(cd "${3:?tarball dir}" && pwd); DEB=${4:?deb}; REV=${5:-HEAD}
WANT=1.67
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
have=$(git -C "$P" show "$REV:perl-versions.def" | awk '$1=="CACHE_FASTMMAP"{print $3}')
t "the recipe takes Cache-FastMmap $WANT (it says: ${have:-nothing})" '[ "$have" = "$WANT" ]'
tar="$D/Cache-FastMmap-$WANT.tar.gz"; sum=$(sha256sum "$tar" 2>/dev/null | cut -c1-64)
pin=$(python3 -I -c '
import json,sys
for e in json.load(open(sys.argv[1]))["fichiers"]:
    if e["chemin"].endswith("/Cache-FastMmap-" + sys.argv[2] + ".tar.gz"): print(e["sha256"]); break' "$Z/outils/miroir/fichiers.json" "$WANT")
t "the tarball is pinned in fichiers.json, with its sha256" '[ -n "$sum" ] && [ "$sum" = "$pin" ]'
t "the package is $WANT, depends on perl, perlapi and zimbra-perl-base only (no Test::Deep)" \
  '[ "$(dpkg-deb -f "$DEB" Version | cut -d- -f1)" = "$WANT" ] && ! dpkg-deb -f "$DEB" Depends | grep -qi "test-deep" && dpkg-deb -f "$DEB" Depends | grep -q zimbra-perl-base'
mkdir -p "$T/x"; dpkg-deb -x "$DEB" "$T/x"
L=$(dirname "$(find "$T/x" -name FastMmap.pm | head -n 1)")/..
t "the package carries FastMmap.pm and its FastMmap.so under /opt/zimbra/common/lib/perl5" \
  'find "$T/x/opt/zimbra/common/lib/perl5" -name FastMmap.pm | grep -q . && find "$T/x/opt/zimbra/common/lib/perl5" -name FastMmap.so | grep -q .'
cat > "$T/use.pl" <<'PL'
use strict; use warnings;
use Cache::FastMmap;
# the options of PolicyD's awitpt/cache.pm: strings (raw_values), a file made at start, removed at exit
my $f = shift;
my %opt = (page_size => 2048, num_pages => 1000, expire_time => 300, raw_values => 1, unlink_on_exit => 1);
my $c = Cache::FastMmap->new(%opt, share_file => $f, init_file => 1);
my @kids;
for my $k (1 .. 3) {
  my $pid = fork; die "fork: $!" unless defined $pid;
  if (!$pid) { my $cc = Cache::FastMmap->new(%opt, share_file => $f, unlink_on_exit => 0); $cc->set("k$k-$_", "value-$k-$_") for 1 .. 50; exit 0 }
  push @kids, $pid;
}
waitpid($_, 0) for @kids;
my $ok = 0; for my $k (1 .. 3) { for (1 .. 50) { my $v = $c->get("k$k-$_"); $ok++ if defined $v && $v eq "value-$k-$_" } }
print "version $Cache::FastMmap::VERSION, $ok of 150 keys written by three processes read back\n";
exit($ok == 150 ? 0 : 1);
PL
A=$(find "$T/x/opt/zimbra/common/lib/perl5" -name FastMmap.pm -printf '%h\n' | head -n 1); A=${A%/Cache}
perl -I "$A" "$T/use.pl" "$T/share.bin" > "$T/use.out" 2>&1; cat "$T/use.out"
t "the module of the package loads in the system perl, three processes share one file, $WANT" 'grep -q "version $WANT, 150 of 150" "$T/use.out"'
# the two test files the chain leaves out, with Test::Deep (Ubuntu archive, this throwaway container)
( apt-get update -qq && apt-get install -y -qq libtest-deep-perl ) >/dev/null 2>&1
mkdir -p "$T/src" && tar -xzf "$tar" -C "$T/src"
( cd "$T/src/Cache-FastMmap-$WANT" && perl Makefile.PL >/dev/null 2>&1 && make >/dev/null 2>&1 && make test > "$T/test.log" 2>&1 )
t "the whole test suite passes with Test::Deep, t/2.t and t/23.t included ($(grep -E '^Files=' "$T/test.log" | cut -c1-60))" 'grep -q "^Result: PASS" "$T/test.log"'
echo "cache-fastmmap : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
