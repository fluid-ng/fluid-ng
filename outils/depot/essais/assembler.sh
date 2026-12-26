#!/bin/bash
# Tests of outils/depot/assembler.py (docs/fabrication.md, 'Assembling what we publish'):
#   outils/depot/essais/assembler.sh <travail> <archive GA 22.04> <archive GA 24.04>
# Fake chain pools and modules built in the jammy build image (pools.sh), the real archives, the keyring
# package built here; then every rule, and depot.py publier --essai on the result.
# MOTEUR: container (macOS) or podman; IMAGE_JAMMY: the build image. dpkg-deb here (construire.py).
set -uo pipefail
# These essays build in a throwaway work dir: the 25 Go guard of the launchers is not theirs to apply.
export GARDE_PLACE_MIN_GB=${GARDE_PLACE_MIN_GB:-1}
[ $# -eq 3 ] || { sed -n '2,6p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); A22=$2; A24=$3
A=$Z/outils/depot/assembler.py; D=$Z/outils/depot/depot.py
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-fluid-ng-build:jammy-amd64}
T=$(mktemp -d "$W/essai.XXXX"); P=$T/pools
REV=$(tr -d ' \n' < "$Z/sources/revision-zcsng")   # the n of this build: the fake third-party packages carry it
echec=0
attendu() { # attendu <label> <code> <pattern> -- command…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "FAIL $label (code $rc, expected $want, pattern '$pattern')"; sed 's/^/        /' <<<"$out" | tail -12; echec=1; fi
}
mkdir -p "$P"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta --network none --env N="$REV" --volume "$E:/w/scripts:ro" --volume "$P:/w/out" "$IMAGE_JAMMY" /w/scripts/pools.sh
else
  podman run --rm --network none --env N="$REV" --userns=keep-id:uid=1001,gid=1001 --volume "$E:/w/scripts:ro" --volume "$P:/w/out" "$IMAGE_JAMMY" /w/scripts/pools.sh
fi > /dev/null 2>&1 || { echo "fake pools: failure"; exit 1; }
python3 -I "$Z/paquets/fluid-ng-archive-keyring/construire.py" "$T/trousseau" > /dev/null || { echo "keyring: failure"; exit 1; }
KR=$T/trousseau/fluid-ng-archive-keyring_2026.11.08-fluidng1_all.deb

# The counts follow the archives given: their packages/*.deb, as assembler.py takes them. jammy: the archive, 2 of
# pool a, 1 of pool b, 1 module (the other excluded) and the keyring; noble: the archive and the keyring.
debs() { tar -tzf "$1" | grep -cE '^zcs-[^/]*/packages/[^/]*\.deb$'; }
J=$(( $(debs "$A22") + 5 )); N=$(( $(debs "$A24") + 1 ))
jammy=(--archive "$A22" --pool "$P/a" --pool "$P/b" --paquet "$P/m" --paquet "$T/trousseau" --paquet "$KR" --exclure fluid-ng-exclu)
attendu "jammy: $J kept, 2 refused, 2 excluded, code 1" 1 "jammy: $J package\(s\) ready .* 2 refused, 2 excluded" -- \
  python3 -I "$A" "$T/jammy" jammy "${jammy[@]}"
attendu "jammy, --tolerer-refus: code 0" 0 "$J package" -- python3 -I "$A" "$T/jammy-tolere" jammy "${jammy[@]}" --tolerer-refus
attendu "fluid-ng-exclu excluded by --exclure, -dbg excluded, no rule in the code" 0 "^fluid-ng-exclu 1\.0-zcsng1 excluded on request \(--exclure\)$" -- \
  python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
for e in r["exclus"]:
    print(e["paquet"], e["version"], e["raison"])
assert {e["paquet"] for e in r["exclus"]} == {"fluid-ng-exclu", "zimbra-openssl-dbg"}
assert r["regles_d_exclusion"] == {"fluid-ng-exclu": "excluded on request (--exclure)"}
assert {x["fichier"].split("_")[0] for x in r["refuses"]} == {"zimbra-sans-suffixe", "zimbra-autre-serie"}
assert sorted(p["paquet"] for p in r["paquets"] if len(p["origines"]) > 1) == ["fluid-ng-archive-keyring", "zimbra-libessai"]' "$T/jammy/assemblage.json"
n=$(ls "$T/jammy"/*.deb | wc -l | tr -d ' ')
[ "$n" = "$J" ] && [ ! -e "$T/jammy/fluid-ng-exclu_1.0-zcsng1_amd64.deb" ] && echo "ok    $J .deb written, fluid-ng-exclu absent" \
  || { echo "FAIL $n .deb written, or fluid-ng-exclu present"; echec=1; }
# sbom.json, as the product SBOM's contract names it (docs/sbom-produit.md): purl, property, product.
attendu "jammy: sbom.json under fluid-ng's names" 0 "^fluid-ng-depot-jammy $J$" -- python3 -I -c 'import json, sys
b = json.load(open(sys.argv[1]))
c = b["components"]
assert all(x["purl"].startswith("pkg:deb/fluid-ng/") for x in c), [x["purl"] for x in c][:2]
assert {p["name"] for x in c for p in x["properties"]} == {"fluid-ng:origine"}, c[0]["properties"]
print(b["metadata"]["component"]["name"], len(c))' "$T/jammy/sbom.json"
attendu "jammy: dependencies of the -components reported" 0 "zimbra-core-components" -- \
  python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["dependances_non_satisfaites"])' "$T/jammy/assemblage.json"
attendu "--exiger-dependances: code 1" 1 "unmet zimbra-\* dependencies" -- \
  python3 -I "$A" "$T/exige" jammy "${jammy[@]}" --tolerer-refus --exiger-dependances
attendu "noble: 24.04 archive and keyring" 0 "noble: $N package\(s\) ready .* 0 refused, 0 excluded" -- \
  python3 -I "$A" "$T/noble" noble --archive "$A24" --paquet "$KR"
attendu "conflict: nothing is written" 1 "CONFLICT .*zimbra-openssl" -- python3 -I "$A" "$T/conflit" jammy --pool "$P/a" --pool "$P/c" --tolerer-refus
[ ! -e "$T/conflit" ] && echo "ok    conflict output absent" || { echo "FAIL conflict output present"; echec=1; }
attendu "archive of the other series refused" 1 "not of the jammy suite" -- python3 -I "$A" "$T/serie" jammy --archive "$A24"
# An archive whose packages are not under zcs-*/packages/: refused, not read as empty (the counts above follow it).
mkdir -p "$T/vide/autre/packages" && cp "$KR" "$T/vide/autre/packages/" \
  && tar -czf "$T/zcs-10.1.21_GA_1.UBUNTU22_64.vide.tgz" -C "$T/vide" autre
attendu "archive without zcs-*/packages/*.deb refused" 1 "no zcs-\*/packages/\*\.deb in it" -- \
  python3 -I "$A" "$T/vide-sortie" jammy --archive "$T/zcs-10.1.21_GA_1.UBUNTU22_64.vide.tgz"
[ ! -e "$T/vide-sortie" ] && echo "ok    … nothing is written" || { echo "FAIL output written for an archive without packages"; echec=1; }
attendu "--garder-dbg and --exclure" 0 "jammy: 3 package\(s\) ready .* 2 refused, 1 excluded" -- \
  python3 -I "$A" "$T/options" jammy --pool "$P/a" --pool "$P/b" --garder-dbg --exclure zimbra-jetty-distribution --tolerer-refus
attendu "non-empty output refused" 1 "is not empty" -- python3 -I "$A" "$T/jammy" jammy --pool "$P/b"
attendu "depot.py publier --essai accepts the $J" 0 "dry run: nothing is written" -- \
  python3 -I "$D" publier "$T/depot-essai" jammy "$T/jammy" --gnupghome "$T" --essai
# Against what is already published (--publie): a pool with the zimbra-openssl of c/, same name and version as a/'s,
# other bytes, as a trial GA built apart met the repository (2026-11-09); then a/'s own bytes, a republication.
OSSL=zimbra-openssl_3.5.1-1zimbra8.8b1.22.04+zcsng${REV}_amd64.deb
for d in publie-autre publie-meme; do mkdir -p "$T/$d/pool/jammy/z/zimbra-openssl"; done
cp "$P/c/$OSSL" "$T/publie-autre/pool/jammy/z/zimbra-openssl/"; cp "$P/a/$OSSL" "$T/publie-meme/pool/jammy/z/zimbra-openssl/"
HA=$(shasum -a 256 "$P/a/$OSSL" | cut -d' ' -f1); HC=$(shasum -a 256 "$P/c/$OSSL" | cut -d' ' -f1)
attendu "--publie: same name and version in the pool, other bytes: refusal, both checksums" 1 \
  "ALREADY PUBLISHED +zimbra-openssl 3\.5\.1-1zimbra8\.8b1\.22\.04\+zcsng${REV} amd64: in the pool of $T/publie-autre, sha256 $HC; here \(pool:.*\), sha256 $HA" -- \
  python3 -I "$A" "$T/publie-1" jammy --pool "$P/a" --publie "$T/publie-autre" --tolerer-refus
[ ! -e "$T/publie-1" ] && echo "ok    … nothing is written" || { echo "FAIL output written despite the refusal"; echec=1; }
attendu "--publie: the same bytes, a republication: it passes, and says so" 0 \
  "already published +zimbra-openssl 3\.5\.1-1zimbra8\.8b1\.22\.04\+zcsng${REV} amd64, same bytes \($T/publie-meme\)" -- \
  python3 -I "$A" "$T/publie-2" jammy --pool "$P/a" --publie "$T/publie-meme" --tolerer-refus
attendu "… noted in assemblage.json, the package written" 0 "^zimbra-openssl$" -- python3 -I -c 'import json, os, sys
r = json.load(open(os.path.join(sys.argv[1], "assemblage.json")))
assert r["depots_publies"] == [sys.argv[2]], r["depots_publies"]
assert os.path.isfile(os.path.join(sys.argv[1], sys.argv[3]))
for e in r["deja_publies_identiques"]:
    print(e["paquet"])' "$T/publie-2" "$T/publie-meme" "$OSSL"
attendu "--publie on a directory without pool/: refusal" 1 "not a repository \(pool/ missing\)" -- \
  python3 -I "$A" "$T/publie-3" jammy --pool "$P/a" --publie "$T/trousseau" --tolerer-refus
[ "$echec" = 0 ] && echo "RESULT: pass ($T)" || echo "RESULT: fail ($T)"
exit "$echec"
