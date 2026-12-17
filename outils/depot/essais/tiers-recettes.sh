#!/bin/bash
# Essay of outils/depot/tiers-recettes.py (docs/fabrication.md, step 1b): red while a third-party recipe that the line changes has no
# package in the assembly at its version (the case of the rehearsal kit of GA 154: the pool of the previous GA, five recipes changed by the
# patches packages 0128-0133, one of them, cluebringer, by its iteration alone), green once every one has it. Fake packages and
# recipes only (faux-deb.py), nothing written outside a temporary directory.
#   bash outils/depot/essais/tiers-recettes.sh
set -u
E=$(cd "$(dirname "$0")" && pwd); R=$(cd "$E/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
fails=0; nb=0
attendu() { # attendu <label> <code> <pattern> -- command…
  local label=$1 want=$2 pattern=$3; shift 4; nb=$((nb+1))
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -8; fails=$((fails+1)); fi
}
# The patches of the packages repository: 0127 (the previous GA's last) touches thirdparty/old, 0128 cluebringer, 0129 perl-net-server and a shared file.
mkdir -p "$T/patchs" "$T/recettes/thirdparty/cluebringer/zimbra-cluebringer/debian" "$T/recettes/thirdparty/perl-net-server/zimbra-perl-net-server/debian"
printf 'diff --git a/thirdparty/old/Makefile b/thirdparty/old/Makefile\n' > "$T/patchs/0127-old.patch"
printf 'diff --git a/thirdparty/cluebringer/Makefile b/thirdparty/cluebringer/Makefile\n' > "$T/patchs/0128-cluebringer.patch"
printf 'diff --git a/perl-versions.def b/perl-versions.def\ndiff --git a/thirdparty/perl-net-server/Makefile b/thirdparty/perl-net-server/Makefile\n' > "$T/patchs/0129-net-server.patch"
echo 'zimbra-cluebringer (VERSION-1zimbra8.7b3ZAPPEND) unstable; urgency=low' > "$T/recettes/thirdparty/cluebringer/zimbra-cluebringer/debian/changelog"
echo 'zimbra-perl-net-server (VERSION-ITERATIONZAPPEND) unstable; urgency=low' > "$T/recettes/thirdparty/perl-net-server/zimbra-perl-net-server/debian/changelog"
cat > "$T/info.jsonl" <<'J'
{"recette": "thirdparty/cluebringer", "zname": "zimbra-cluebringer", "pvers": "2.1.0.0.cf484f"}
{"recette": "thirdparty/perl-net-server", "zname": "zimbra-perl-net-server", "pvers": "2.014"}
{"recette": "thirdparty/old", "zname": "zimbra-old", "pvers": "1.0"}
J
faux() { python3 -I "$E/faux-deb.py" "$1/$2_$3_$4.deb" "$2" "$3" > /dev/null || exit 1; }
fabriquer() { # fabriquer <dir> <cluebringer iteration> <net-server version>
  mkdir -p "$1"; faux "$1" zimbra-cluebringer "2.1.0.0.cf484f-$2.22.04+zcsng4" amd64; faux "$1" zimbra-perl-net-server "$3.22.04+zcsng4" all
  faux "$1" zimbra-old "0.5-1zimbra8.7b1.22.04+zcsng1" all   # a recipe that no patch of the line touches: never asked
}
fabriquer "$T/vert" 1zimbra8.7b3 2.014-1zimbra8.7b1
fabriquer "$T/ancien" 1zimbra8.7b2 2.009-1zimbra8.7b1
fabriquer "$T/iteration" 1zimbra8.7b2 2.014-1zimbra8.7b1
fabriquer "$T/absent" 1zimbra8.7b3 2.014-1zimbra8.7b1; rm "$T"/absent/zimbra-perl-net-server_*
fabriquer "$T/mele" 1zimbra8.7b3 2.014-1zimbra8.7b1; faux "$T/mele" zimbra-perl-net-server "2.009-1zimbra8.7b1.22.04+zcsng1" all
fabriquer "$T/dev" 1zimbra8.7b3 2.014-1zimbra8.7b1; faux "$T/dev" zimbra-cluebringer-dev "2.1.0.0.cf484f-1zimbra8.7b3.22.04+zcsng4" amd64
G="python3 -I $R/outils/depot/tiers-recettes.py jammy"; A="$T/info.jsonl --recettes $T/recettes --patchs $T/patchs --depuis 127"
attendu "every recipe of the line has its package: passes, the recipe of 0127 and the shared file are not asked" 0 "2 recipe\(s\) of the line .*2 with" -- $G "$T/vert" $A
attendu "the pool of the previous GA (cluebringer 8.7b2, Net-Server 2.009): refused, both said with the versions found" 1 "MISSING thirdparty/perl-net-server \(patches 0129\).*2\.009" -- $G "$T/ancien" $A
attendu "… cluebringer too, at its iteration" 1 "MISSING thirdparty/cluebringer \(patches 0128\): zimbra-cluebringer at 2\.1\.0\.0\.cf484f-1zimbra8\.7b3 not in the assembly" -- $G "$T/ancien" $A
attendu "an iteration alone (cluebringer 8.7b3 against 8.7b2, the same upstream version): refused, 1 recipe" 1 "^1 recipe\(s\) without" -- $G "$T/iteration" $A
attendu "a package that is absent: refused, no package of this name" 1 "no package of this name" -- $G "$T/absent" $A
attendu "the old and the new version together: refused" 1 "MISSING thirdparty/perl-net-server" -- $G "$T/mele" $A
attendu "a -dev beside the package, both right: passes" 0 "2 with their package" -- $G "$T/dev" $A
attendu "info.jsonl missing: code 2" 2 "tiers-recettes: " -- $G "$T/vert" "$T/rien.jsonl" --recettes "$T/recettes" --patchs "$T/patchs" --depuis 127
attendu "no recipe after the given patch: code 2" 2 "no recipe touched" -- $G "$T/vert" $A --depuis 129 2>&1
attendu "unknown series: code 2" 2 "Usage" -- python3 -I "$R/outils/depot/tiers-recettes.py" xenial "$T/vert" $A
echo "tiers-recettes : $((nb - fails)) ok, $fails ÉCHEC"
[ "$fails" = 0 ]
