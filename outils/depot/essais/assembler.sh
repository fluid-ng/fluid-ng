#!/bin/bash
# Essays of outils/depot/assembler.py (docs/fabrication.md, 'Assembling what we publish'):
#   outils/depot/essais/assembler.sh <travail> <archive GA 22.04> <archive GA 24.04>
# Fake chain pools and modules built in the jammy build image (pools.sh), the real archives, the keyring
# package built here; then every rule, and depot.py publier --essai on the result.
# MOTEUR: container (macOS) or podman; IMAGE_JAMMY: the build image. Python 3.14+ here (construire.py).
set -uo pipefail
[ $# -eq 3 ] || { sed -n '2,6p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); A22=$2; A24=$3
A=$Z/outils/depot/assembler.py; D=$Z/outils/depot/depot.py
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-zcsng-build:jammy-amd64}
T=$(mktemp -d "$W/essai.XXXX"); P=$T/pools
echec=0
attendu() { # attendu <libellé> <code> <motif> -- commande…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -12; echec=1; fi
}
mkdir -p "$P"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta --network none --volume "$E:/w/scripts:ro" --volume "$P:/w/out" "$IMAGE_JAMMY" /w/scripts/pools.sh
else
  podman run --rm --network none --userns=keep-id:uid=1001,gid=1001 --volume "$E:/w/scripts:ro" --volume "$P:/w/out" "$IMAGE_JAMMY" /w/scripts/pools.sh
fi > /dev/null 2>&1 || { echo "pools factices : échec"; exit 1; }
python3 -I "$Z/paquets/zcs-ng-archive-keyring/construire.py" "$T/trousseau" > /dev/null || { echo "trousseau : échec"; exit 1; }
KR=$T/trousseau/zcs-ng-archive-keyring_2026.11.08-zcsng1_all.deb

jammy=(--archive "$A22" --pool "$P/a" --pool "$P/b" --paquet "$P/m" --paquet "$T/trousseau" --paquet "$KR" --exclure fluid-ng-exclu)
attendu "jammy : 32 retenus, 2 refusés, 2 exclus, code 1" 1 "jammy : 32 paquet\(s\) prêts .* 2 refusé\(s\), 2 exclu\(s\)" -- \
  python3 -I "$A" "$T/jammy" jammy "${jammy[@]}"
attendu "jammy, --tolerer-refus : code 0" 0 "32 paquet" -- python3 -I "$A" "$T/jammy-tolere" jammy "${jammy[@]}" --tolerer-refus
attendu "fluid-ng-exclu exclu par --exclure, -dbg exclu, aucune règle dans le code" 0 "^fluid-ng-exclu 1\.0-zcsng1 exclu à la demande \(--exclure\)$" -- \
  python3 -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
for e in r["exclus"]:
    print(e["paquet"], e["version"], e["raison"])
assert {e["paquet"] for e in r["exclus"]} == {"fluid-ng-exclu", "zimbra-openssl-dbg"}
assert r["regles_d_exclusion"] == {"fluid-ng-exclu": "exclu à la demande (--exclure)"}
assert {x["fichier"].split("_")[0] for x in r["refuses"]} == {"zimbra-sans-suffixe", "zimbra-autre-serie"}
assert sorted(p["paquet"] for p in r["paquets"] if len(p["origines"]) > 1) == ["zcs-ng-archive-keyring", "zimbra-libessai"]' "$T/jammy/assemblage.json"
n=$(ls "$T/jammy"/*.deb | wc -l | tr -d ' ')
[ "$n" = 32 ] && [ ! -e "$T/jammy/fluid-ng-exclu_1.0-zcsng1_amd64.deb" ] && echo "ok    32 .deb écrits, fluid-ng-exclu absent" \
  || { echo "ÉCHEC $n .deb écrits, ou fluid-ng-exclu présent"; echec=1; }
attendu "jammy : dépendances des -components signalées" 0 "zimbra-core-components" -- \
  python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["dependances_non_satisfaites"])' "$T/jammy/assemblage.json"
attendu "--exiger-dependances : code 1" 1 "dépendance\(s\) zimbra-\* non satisfaite" -- \
  python3 -I "$A" "$T/exige" jammy "${jammy[@]}" --tolerer-refus --exiger-dependances
attendu "noble : archive 24.04 et trousseau" 0 "noble : 28 paquet\(s\) prêts .* 0 refusé\(s\), 0 exclu\(s\)" -- \
  python3 -I "$A" "$T/noble" noble --archive "$A24" --paquet "$KR"
attendu "conflit : rien n'est écrit" 1 "CONFLIT .*zimbra-openssl" -- python3 -I "$A" "$T/conflit" jammy --pool "$P/a" --pool "$P/c" --tolerer-refus
[ ! -e "$T/conflit" ] && echo "ok    sortie du conflit absente" || { echo "ÉCHEC sortie du conflit présente"; echec=1; }
attendu "archive de l'autre série refusée" 1 "pas de la série jammy" -- python3 -I "$A" "$T/serie" jammy --archive "$A24"
attendu "--garder-dbg et --exclure" 0 "jammy : 3 paquet\(s\) prêts .* 2 refusé\(s\), 1 exclu\(s\)" -- \
  python3 -I "$A" "$T/options" jammy --pool "$P/a" --pool "$P/b" --garder-dbg --exclure zimbra-jetty-distribution --tolerer-refus
attendu "sortie non vide refusée" 1 "n'est pas vide" -- python3 -I "$A" "$T/jammy" jammy --pool "$P/b"
attendu "depot.py publier --essai accepte les 32" 0 "essai : rien n'est écrit" -- \
  python3 -I "$D" publier "$T/depot-essai" jammy "$T/jammy" --gnupghome "$T" --essai
# Against what is already published (--publie): a pool with the zimbra-openssl of c/, same name and version as a/'s,
# other bytes, as a trial GA built apart met the repository (2026-11-09); then a/'s own bytes, a republication.
OSSL=zimbra-openssl_3.5.1-1zimbra8.8b1.22.04+zcsng1_amd64.deb
for d in publie-autre publie-meme; do mkdir -p "$T/$d/pool/jammy/z/zimbra-openssl"; done
cp "$P/c/$OSSL" "$T/publie-autre/pool/jammy/z/zimbra-openssl/"; cp "$P/a/$OSSL" "$T/publie-meme/pool/jammy/z/zimbra-openssl/"
HA=$(shasum -a 256 "$P/a/$OSSL" | cut -d' ' -f1); HC=$(shasum -a 256 "$P/c/$OSSL" | cut -d' ' -f1)
attendu "--publie : même nom et version au pool, autres octets : refus, les deux empreintes" 1 \
  "DÉJÀ PUBLIÉ +zimbra-openssl 3\.5\.1-1zimbra8\.8b1\.22\.04\+zcsng1 amd64 : au pool de $T/publie-autre, sha256 $HC ; ici \(pool:.*\), sha256 $HA" -- \
  python3 -I "$A" "$T/publie-1" jammy --pool "$P/a" --publie "$T/publie-autre" --tolerer-refus
[ ! -e "$T/publie-1" ] && echo "ok    … rien n'est écrit" || { echo "ÉCHEC sortie écrite malgré le refus"; echec=1; }
attendu "--publie : les mêmes octets, une republication : elle passe, dite" 0 \
  "déjà publié +zimbra-openssl 3\.5\.1-1zimbra8\.8b1\.22\.04\+zcsng1 amd64, mêmes octets \($T/publie-meme\)" -- \
  python3 -I "$A" "$T/publie-2" jammy --pool "$P/a" --publie "$T/publie-meme" --tolerer-refus
attendu "… notée dans assemblage.json, le paquet écrit" 0 "^zimbra-openssl$" -- python3 -I -c 'import json, os, sys
r = json.load(open(os.path.join(sys.argv[1], "assemblage.json")))
assert r["depots_publies"] == [sys.argv[2]], r["depots_publies"]
assert os.path.isfile(os.path.join(sys.argv[1], sys.argv[3]))
for e in r["deja_publies_identiques"]:
    print(e["paquet"])' "$T/publie-2" "$T/publie-meme" "$OSSL"
attendu "--publie sur un répertoire sans pool/ : refus" 1 "pas un dépôt \(pool/ absent\)" -- \
  python3 -I "$A" "$T/publie-3" jammy --pool "$P/a" --publie "$T/trousseau" --tolerer-refus
[ "$echec" = 0 ] && echo "RÉSULTAT : conforme ($T)" || echo "RÉSULTAT : en échec ($T)"
exit "$echec"
