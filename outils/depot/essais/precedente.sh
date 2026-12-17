#!/bin/bash
# Essays of outils/depot/assembler.py --precedente (docs/fabrication.md, 'Assembling what we publish'):
#   outils/depot/essais/precedente.sh <travail>
# Fake GA archives (zcs-*/packages/*.deb only), built here by faux-deb.py. Needs python3 and dpkg (an Ubuntu, or a
# build image); no container, no real archive, a few seconds.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# *//'; exit 2; }
command -v dpkg > /dev/null || { echo "dpkg absent : sur un Ubuntu, ou dans l'image de construction"; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); A=$Z/outils/depot/assembler.py
N=$(cat "$Z/sources/revision-zcsng"); T=$(mktemp -d "$W/precedente.XXXX")
echec=0
attendu() { # attendu <libellé> <code> <motif> -- commande…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -12; echec=1; fi
}
# archive <file name> [<package> <version>]... : a GA archive with only its packages, under zcs-essai/packages/
archive() {
  local f=$1 d; shift; d=$(mktemp -d "$T/a.XXXX"); mkdir -p "$d/zcs-essai/packages"
  while [ $# -ge 2 ]; do
    python3 -I "$E/faux-deb.py" "$d/zcs-essai/packages/${1}_${2}_amd64.deb" "$1" "$2" || exit 1; shift 2
  done
  tar -C "$d" -czf "$T/$f" zcs-essai || exit 1
}
TZ_113=4.0.0.1794232800-1.u22+zcsng$N; TZ_AMONT=4.0.0.1793337383-1.u22+zcsng$N; TZ_IMPORT=4.0.0.1796323139-1.u22+zcsng$N
archive zcs-10.1.21_GA_113.UBUNTU22_64.essai.tgz zimbra-core "10.1.21.GA.113.UBUNTU22.64+zcsng$N" \
  zimbra-timezone-data "$TZ_113" zimbra-dnscache "10.1.21.GA.113.UBUNTU22.64+zcsng$N"
archive zcs-10.1.21_GA_243.UBUNTU22_64.amont.tgz zimbra-core "10.1.21.GA.243.UBUNTU22.64+zcsng$N" \
  zimbra-timezone-data "$TZ_AMONT"
archive zcs-10.1.21_GA_243.UBUNTU22_64.import.tgz zimbra-core "10.1.21.GA.243.UBUNTU22.64+zcsng$N" \
  zimbra-timezone-data "$TZ_IMPORT"
archive zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz zimbra-core "10.1.21.GA.113.UBUNTU24.64+zcsng$N"
archive zcs-10.1.21_GA_113.UBUNTU22_64.vide.tgz
P113=$T/zcs-10.1.21_GA_113.UBUNTU22_64.essai.tgz; AMONT=$T/zcs-10.1.21_GA_243.UBUNTU22_64.amont.tgz
IMPORT=$T/zcs-10.1.21_GA_243.UBUNTU22_64.import.tgz
q() { sed 's/[.+]/\\&/g' <<<"$1"; }

attendu "la date de l'amont (2026-12-04) : timezone-data sous la GA précédente, refus, les deux versions dites" 1 \
  "SOUS PRÉCÉDENTE +zimbra-timezone-data $(q "$TZ_AMONT") amd64 < GA précédente $(q "$TZ_113")" -- \
  python3 -I "$A" "$T/amont" jammy --archive "$AMONT" --precedente "$P113"
[ ! -e "$T/amont" ] && echo "ok    … rien n'est écrit" || { echo "ÉCHEC sortie écrite malgré le refus"; echec=1; }
attendu "la date de l'import : tout au-dessus, passe ; zimbra-dnscache dit absent, sans refus" 0 \
  "absent +zimbra-dnscache : dans la GA précédente, plus dans l'ensemble" -- \
  python3 -I "$A" "$T/import" jammy --archive "$IMPORT" --precedente "$P113"
attendu "… noté dans assemblage.json : l'archive, son empreinte, 3 paquets, 2 comparés, 1 absent" 0 "^ok$" -- \
  python3 -I -c 'import hashlib, json, sys
r = json.load(open(sys.argv[1]))["ga_precedente"]
assert r["chemin"] == sys.argv[2] and r["sha256"] == hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest(), r
assert (r["paquets"], r["compares"], r["absents"]) == (3, 2, ["zimbra-dnscache"]), r
print("ok")' "$T/import/assemblage.json" "$P113"
attendu "la même archive des deux côtés : versions égales, passe" 0 "précédente +.*: 2 paquet\(s\), 2 comparé\(s\)" -- \
  python3 -I "$A" "$T/egale" jammy --archive "$IMPORT" --precedente "$IMPORT"
attendu "archive précédente de l'autre série : refus" 1 "--precedente zcs-10\.1\.21_GA_113\.UBUNTU24_64\.essai\.tgz : pas de la série jammy" -- \
  python3 -I "$A" "$T/serie" jammy --archive "$IMPORT" --precedente "$T/zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz"
attendu "archive précédente sans paquet : refus" 1 "aucun paquet sous zcs-\*/packages/" -- \
  python3 -I "$A" "$T/vide" jammy --archive "$IMPORT" --precedente "$T/zcs-10.1.21_GA_113.UBUNTU22_64.vide.tgz"
attendu "sans --precedente : rien n'est comparé, ga_precedente vaut null" 0 "^None$" -- sh -c \
  'python3 -I "$1" "$2" jammy --archive "$3" > /dev/null && python3 -I -c "import json, sys; print(json.load(open(sys.argv[1]))[\"ga_precedente\"])" "$2/assemblage.json"' \
  _ "$A" "$T/sans" "$AMONT"
# One dpkg_compare for below_previous and below_zimbra: dpkg's 0 is yes, 1 is no, any other code (here 2, a version
# with a space, that dpkg refuses) is a refusal, never a « no » that lets a package through.
printf 'Package: zimbra-core\nVersion: 1.0 x\nArchitecture: amd64\n\n' > "$T/Packages-mal-forme"
attendu "dpkg_compare : 0 oui, 1 non, une version que dpkg refuse est un refus (below_zimbra compris)" 0 "^ok$" -- \
  python3 -I -c 'import sys
sys.path.insert(0, sys.argv[1])
import assembler, depot
assert assembler.dpkg_compare("1.0", "lt", "2.0") is True
assert assembler.dpkg_compare("2.0", "lt", "1.0") is False
for call in (lambda: assembler.dpkg_compare("1.0 x", "lt", "2.0"),
             lambda: assembler.below_zimbra([sys.argv[2]], {("zimbra-core", "10.1.21.GA.243", "amd64"): {}})):
    try:
        call()
    except depot.Refus as e:
        assert "code 2" in str(e), e
    else:
        sys.exit("passé sans refus")
print("ok")' "$Z/outils/depot" "$T/Packages-mal-forme"
[ "$echec" = 0 ] && echo "RÉSULTAT : conforme ($T)" || echo "RÉSULTAT : en échec ($T)"
exit "$echec"
