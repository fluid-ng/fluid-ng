#!/bin/bash
# Test of the time zone reproducibility fix (zm-timezones, GenerateData.java).
# Run it in the build container (JDK 8). GenerateData is standalone (only java.*),
# so we compile it alone, without ant. The tree given as argument is the PREPARED copy of zm-timezones
# (branch fluid-ng/<V>, two commits: base + our patch), so:
#   HEAD   = fixed version;  HEAD~1 = original version (base tag).
#
# Two checks:
#   1. REPRODUCIBILITY: the fixed generator, run TWICE with the same SOURCE_DATE_EPOCH at different
#      clock times, gives an AjxTimezoneData.js bit-for-bit identical.
#   2. CORRECTNESS: against the original, only the "Generated at" header line changes;
#      TRANSITION_YEAR and TIMEZONE_RULES are identical for the same year (the original is set on the
#      clock and the fixed one on SOURCE_DATE_EPOCH=now, so same year -> same output).
#
# Usage: repro-fuseaux.sh <prepared zm-timezones tree (branch fluid-ng/...)>
set -u
TZ_TREE=$(cd "${1:?usage: repro-fuseaux.sh <zm-timezones tree (fluid-ng branch)>}" && pwd)
REL=src/java/com/zimbra/kabuki/tools/tz/GenerateData.java
PKG=com/zimbra/kabuki/tools/tz
ICS="$TZ_TREE/conf/timezones.ics"
[ -f "$ICS" ] || { echo "input not found: $ICS" >&2; exit 1; }
command -v javac >/dev/null || { echo "javac missing (run in the build container)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
code=0

prepare() {  # $1 = git ref (HEAD fixed | HEAD~1 original), $2 = subfolder
  mkdir -p "$T/$2/$PKG"
  git -C "$TZ_TREE" show "$1:$REL" > "$T/$2/$PKG/GenerateData.java" || return 1
  ( cd "$T/$2" && javac "$PKG/GenerateData.java" ) || return 1
}
gen() {  # $1 = subfolder, $2 = SOURCE_DATE_EPOCH (empty = clock), $3 = output, $4 = TZ (optional)
  ( cd "$T/$1" && TZ="${4:-}" SOURCE_DATE_EPOCH="$2" java -cp . com.zimbra.kabuki.tools.tz.GenerateData -i "$ICS" -o "$3" )
}
regles() { grep -v 'Generated at' "$1"; }  # removes the only line that carries the generation time

prepare HEAD   corrige || { echo "compiling the fixed version failed" >&2; exit 1; }
prepare HEAD~1 origine || { echo "compiling the original version failed" >&2; exit 1; }

EPOCH=$(date +%s)
echo "== 1. reproducibility (same SOURCE_DATE_EPOCH=$EPOCH, two clock times) =="
gen corrige "$EPOCH" "$T/a.js"
sleep 2
gen corrige "$EPOCH" "$T/b.js"
if cmp -s "$T/a.js" "$T/b.js"; then
  echo "OK: the two outputs are bit-for-bit identical"
else
  echo "FAIL: they differ"; diff "$T/a.js" "$T/b.js" | head; code=1
fi

echo "== 2. correctness (transitions unchanged vs original, under several time zones) =="
# the fix forces now to UTC; we check that the transitions do not move even when the
# container is NOT in UTC (original on the clock in the zone $Z, fixed on SOURCE_DATE_EPOCH).
for Z in UTC Europe/Paris; do
  gen origine ""       "$T/o.js" "$Z"   # original: clock, in the zone $Z
  gen corrige "$EPOCH" "$T/c.js" "$Z"   # fixed: SOURCE_DATE_EPOCH (forces UTC internally)
  if diff <(regles "$T/o.js") <(regles "$T/c.js") >/dev/null; then
    echo "   TZ=$Z : OK (TRANSITION_YEAR + TIMEZONE_RULES identical; only the header changes)"
  else
    echo "   TZ=$Z : FAIL, differences outside the header:"; diff <(regles "$T/o.js") <(regles "$T/c.js") | head -20; code=1
  fi
done
echo "   original header: $(grep 'Generated at' "$T/o.js" | sed 's/^[[:space:]]*//')"
echo "   fixed header: $(grep 'Generated at' "$T/c.js" | sed 's/^[[:space:]]*//')"

[ "$code" -eq 0 ] && echo "TIME ZONES: pass" || echo "TIME ZONES: fail"
exit $code
