#!/bin/bash
# Tests of outils/depot/assembler.py --precedente (docs/fabrication.md, 'Assembling what we publish'):
#   outils/depot/essais/precedente.sh <work directory>
# Fake GA archives (zcs-*/packages/*.deb only), built here by faux-deb.py. Needs python3 and dpkg (an Ubuntu, or a
# build image); no container, no real archive, a few seconds.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# *//'; exit 2; }
command -v dpkg > /dev/null || { echo "dpkg missing: run on an Ubuntu, or in the build image"; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); A=$Z/outils/depot/assembler.py
N=$(cat "$Z/sources/revision-zcsng"); T=$(mktemp -d "$W/precedente.XXXX")
echec=0
attendu() { # attendu <label> <code> <pattern> -- command…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "FAIL $label (code $rc, expected $want, pattern '$pattern')"; sed 's/^/        /' <<<"$out" | tail -12; echec=1; fi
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

attendu "the upstream date (2026-12-04): timezone-data below the previous GA, refusal, both versions said" 1 \
  "BELOW PREVIOUS +zimbra-timezone-data $(q "$TZ_AMONT") amd64 < previous GA $(q "$TZ_113")" -- \
  python3 -I "$A" "$T/amont" jammy --archive "$AMONT" --precedente "$P113"
[ ! -e "$T/amont" ] && echo "ok    … nothing is written" || { echo "FAIL output written despite the refusal"; echec=1; }
attendu "the import date: all above, passes; zimbra-dnscache said absent, no refusal" 0 \
  "absent +zimbra-dnscache: in the previous GA, no longer in the set" -- \
  python3 -I "$A" "$T/import" jammy --archive "$IMPORT" --precedente "$P113"
attendu "… noted in assemblage.json: the archive, its checksum, 3 packages, 2 compared, 1 absent" 0 "^ok$" -- \
  python3 -I -c 'import hashlib, json, sys
r = json.load(open(sys.argv[1]))["ga_precedente"]
assert r["chemin"] == sys.argv[2] and r["sha256"] == hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest(), r
assert (r["paquets"], r["compares"], r["absents"]) == (3, 2, ["zimbra-dnscache"]), r
print("ok")' "$T/import/assemblage.json" "$P113"
attendu "the same archive on both sides: equal versions, passes" 0 "previous +.*: 2 package\(s\), 2 compared" -- \
  python3 -I "$A" "$T/egale" jammy --archive "$IMPORT" --precedente "$IMPORT"
attendu "previous archive of the other series: refusal" 1 "--precedente zcs-10\.1\.21_GA_113\.UBUNTU24_64\.essai\.tgz: not of the jammy suite" -- \
  python3 -I "$A" "$T/serie" jammy --archive "$IMPORT" --precedente "$T/zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz"
attendu "previous archive without a package: refusal" 1 "no package under zcs-\*/packages/" -- \
  python3 -I "$A" "$T/vide" jammy --archive "$IMPORT" --precedente "$T/zcs-10.1.21_GA_113.UBUNTU22_64.vide.tgz"
attendu "without --precedente: nothing is compared, ga_precedente is null" 0 "^None$" -- sh -c \
  'python3 -I "$1" "$2" jammy --archive "$3" > /dev/null && python3 -I -c "import json, sys; print(json.load(open(sys.argv[1]))[\"ga_precedente\"])" "$2/assemblage.json"' \
  _ "$A" "$T/sans" "$AMONT"
# One dpkg_compare for below_previous and below_zimbra: dpkg's 0 is yes, 1 is no, any other code (here 2, a version
# with a space, that dpkg refuses) is a refusal, never a "no" that lets a package through.
printf 'Package: zimbra-core\nVersion: 1.0 x\nArchitecture: amd64\n\n' > "$T/Packages-mal-forme"
attendu "dpkg_compare: 0 yes, 1 no, a version that dpkg refuses is a refusal (below_zimbra included)" 0 "^ok$" -- \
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
        sys.exit("passed without a refusal")
print("ok")' "$Z/outils/depot" "$T/Packages-mal-forme"
# versions-archive.py, the guard before a GA (docs/fabrication.md, step 0d): the whole archive against the previous one.
V=$Z/outils/depot/versions-archive.py
archive zcs-10.1.21_GA_2445.UBUNTU22_64.avant.tgz zimbra-common-mbox-db "10.1.21.1797822268-1.u22+zcsng2"
archive zcs-10.1.21_GA_2446.UBUNTU22_64.rouge.tgz zimbra-common-mbox-db "10.1.21.1797284117-1.u22+zcsng3"
archive zcs-10.1.21_GA_2446.UBUNTU22_64.vert.tgz zimbra-common-mbox-db "10.1.21.1797872402-1.u22+zcsng3" zimbra-neuf "1.0-1.u22+zcsng3"
attendu "guard of the versions, red: a higher +zcsng<n> under a lower date is a downgrade, both versions said" 1 \
  "BELOW PREVIOUS zimbra-common-mbox-db 10\.1\.21\.1797284117-1\.u22\+zcsng3 < previous GA 10\.1\.21\.1797822268-1\.u22\+zcsng2" -- \
  python3 -I "$V" jammy "$T/zcs-10.1.21_GA_2446.UBUNTU22_64.rouge.tgz" "$T/zcs-10.1.21_GA_2445.UBUNTU22_64.avant.tgz"
attendu "guard of the versions, green: all above, the new package is said" 0 "new: zimbra-neuf" -- \
  python3 -I "$V" jammy "$T/zcs-10.1.21_GA_2446.UBUNTU22_64.vert.tgz" "$T/zcs-10.1.21_GA_2445.UBUNTU22_64.avant.tgz"
attendu "guard of the versions: the previous archive has a package that the new one lacks, said, no refusal" 0 "absent from the new archive: zimbra-dnscache" -- \
  python3 -I "$V" jammy "$IMPORT" "$P113"
attendu "guard of the versions: archive of the other series: code 2" 2 "not of the jammy suite" -- \
  python3 -I "$V" jammy "$IMPORT" "$T/zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz"
head -c 300 "$IMPORT" > "$T/zcs-10.1.21_GA_243.UBUNTU22_64.coupee.tgz"
attendu "guard of the versions: a truncated archive is a refusal of code 2, not a Python trace" 2 "^versions-archive: " -- \
  python3 -I "$V" jammy "$T/zcs-10.1.21_GA_243.UBUNTU22_64.coupee.tgz" "$P113"
attendu "guard of the versions: the refusal names the archive that is at fault (the new one)" 2 "^versions-archive: new archive zcs-10\\.1\\.21_GA_113\\.UBUNTU24_64" -- \
  python3 -I "$V" jammy "$T/zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz" "$P113"
attendu "guard of the versions: … and the previous one" 2 "^versions-archive: previous archive zcs-10\\.1\\.21_GA_113\\.UBUNTU24_64" -- \
  python3 -I "$V" jammy "$IMPORT" "$T/zcs-10.1.21_GA_113.UBUNTU24_64.essai.tgz"
attendu "guard of the versions: a missing argument: code 2" 2 "Usage" -- python3 -I "$V" jammy "$IMPORT"
[ "$echec" = 0 ] && echo "RESULT: pass ($T)" || echo "RESULT: fail ($T)"
exit "$echec"
