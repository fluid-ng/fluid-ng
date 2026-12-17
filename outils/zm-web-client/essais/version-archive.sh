#!/bin/bash
# Essay of zm-web-client 0027: the version of zimbra-mbox-webclient-war ends with the archive number
# (ZCSNG_BUILD_NO): <release>.<commit time>.<archive number>. The block that computes it is taken out of
# pkg-builder.pl and played with the values the build can give it.
#   outils/zm-web-client/essais/version-archive.sh <zm-web-client git tree> [revision, default HEAD]
# Needs perl. Red on the series without 0027 (HEAD~1), green with it.
set -u
Z=$(cd "${1:?zm-web-client tree}" && pwd); REV=${2:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
git -C "$Z" show "$REV:pkg-builder.pl" > "$T/pkg-builder.pl" || { echo "ÉCHEC: pkg-builder.pl absent de $REV"; exit 1; }
nb=0; ko=0
t() { nb=$((nb + 1)); if [ "$2" = ok ]; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }

# the lines from the assignment of _version_ts to the end of the block that follows it, before @cmd
awk '/_version_ts} = \$pkg_info->\{version\}/ {on=1} /^   my @cmd = \(/ {on=0} on' "$T/pkg-builder.pl" > "$T/bloc.pl"
cat > "$T/jeu.pl" <<'PERL'
use strict; use warnings;
sub Die { die join(" ", @_) . "\n"; }
my $pkg_name = "zimbra-mbox-webclient-war";
my $pkg_info = { version => "10.1.21" };
my $timestamp = 1796644800;
PERL
cat "$T/bloc.pl" >> "$T/jeu.pl"
echo 'print $pkg_info->{_version_ts}, "\n";' >> "$T/jeu.pl"

lire() { env -i PATH="$PATH" "$@" perl "$T/jeu.pl" 2>&1; }
r=$(lire ZCSNG_BUILD_NO=9209); [ "$r" = "10.1.21.1796644800.9209" ] && t "archive 9209: version 10.1.21.1796644800.9209" ok || t "archive 9209: version 10.1.21.1796644800.9209 (got: $r)" no
r=$(lire ZCSNG_BUILD_NO=2445); [ "$r" = "10.1.21.1796644800.2445" ] && t "archive 2445: the number follows the archive" ok || t "archive 2445: the number follows the archive (got: $r)" no
for v in "" "12a" "-1" "9209 " "0x10" "1.2"; do
    r=$(lire "ZCSNG_BUILD_NO=$v"); case $r in *"needs the archive number"*) t "ZCSNG_BUILD_NO='$v' stops the build" ok ;; *) t "ZCSNG_BUILD_NO='$v' stops the build (got: $r)" no ;; esac
done
r=$(lire); case $r in *"needs the archive number"*) t "no ZCSNG_BUILD_NO stops the build" ok ;; *) t "no ZCSNG_BUILD_NO stops the build (got: $r)" no ;; esac
r=$(lire "ZCSNG_BUILD_NO=$(printf '9209\nx')"); case $r in *"needs the archive number"*) t "a number followed by a newline and text stops the build" ok ;; *) t "a number followed by a newline and text stops the build (got: $r)" no ;; esac
# the dependency written for a hard dependency reuses _version_ts: the line is still there, nothing else was changed
grep -q 'PKG_GRAPH{$_}->{_version_ts}-' "$T/pkg-builder.pl" && t "the hard-dependency line still reads _version_ts" ok || t "the hard-dependency line still reads _version_ts" no
# one package only in this script
[ "$(grep -c '^   "zimbra-[a-z-]*" => {' "$T/pkg-builder.pl")" = 1 ] && t "pkg-builder.pl builds one package only" ok || t "pkg-builder.pl builds one package only" no
echo "version-archive : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
