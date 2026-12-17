#!/bin/bash
# Essay of the installer of before on a state written by the installer in English: the
# installer of the GA 141 (French) reads any ETAT as an update in progress, and the new one keeps a line ETAT=nouvel-installeur
# in the state it rewrites (state_translate). So the five commands of the old installer that open on the state
# (no_upgrade_window for install and configure, prepare_upgrade, prepare_release_upgrade, upgrade, reopen) must refuse, and the
# state file must stay as it was, byte for byte.
# The old installer is a file, INST_OLD, or the GA 141's tag in the git clone around this script (ga141). Without either,
# the essay says so and ends 0 (a build machine has no clone: send the file).
# Any user, no network, nothing written outside a temporary directory. On the build machine, not on the Mac:
#   INST_OLD=<the GA 141's fluid-ng-installer> bash installeur/essais/ancien-installeur-essai.sh
# One line per check, "ok ..." or "FAIL ...", then "ancien-installeur-essai: N ok, M FAIL"; code 0 only without FAIL.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OLD=${INST_OLD:-}
if [ -z "$OLD" ] && git -C "$R" rev-parse --verify -q ga141 > /dev/null 2>&1; then
    git -C "$R" show ga141:installeur/fluid-ng-installer > "$T/old-installer" && OLD=$T/old-installer
fi
[ -n "$OLD" ] && [ -f "$OLD" ] || { echo "SKIP no installer of the GA 141 (INST_OLD, or the tag ga141 in a git clone)"; echo "ancien-installeur-essai: 0 ok, 0 FAIL"; exit 0; }
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$OLD" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of the old installer is not found"; exit 1; }
head -n $((n - 1)) "$OLD" > "$T/functions.sh"

# The state as the installer in English leaves it after an update: the new keys, and the one ETAT line the old reads.
mkdir -p "$T/upg"
printf '%s\n' "ETAT=nouvel-installeur" "STATE=prepared" "DIR=/x" "CLOSED_AT=2026-12-01 10:00:00" "PACKAGES=zimbra-core" > "$T/upg/etat"
SUM=$(sha256sum < "$T/upg/etat")

play() {  # the body to play with the old installer's functions; the exit code is the body's
    ( # shellcheck disable=SC1091
      source "$T/functions.sh"
      UPG_STATE=$T/upg/etat; LOG=$T/installer.log; : > "$LOG"
      fail() { echo "REFUSED: $*"; exit 1; }
      eval "$1" )
}
for gate in no_upgrade_window prepare_upgrade prepare_release_upgrade upgrade reopen; do
    out=$(play "$gate" 2>&1 < /dev/null); rc=$?
    if [ $rc != 0 ] && grep -q '^REFUSED' <<<"$out" && grep -q 'nouvel-installeur' <<<"$out"; then ok "$gate: refused, for the state nouvel-installeur ($(grep -m1 '^REFUSED' <<<"$out" | cut -c1-70))"
    else nok "$gate: code $rc, said: $(head -n 2 <<<"$out" | cut -c1-100)"; fi
    if [ "$(sha256sum < "$T/upg/etat")" = "$SUM" ]; then ok "$gate: the state file is as it was"
    else nok "$gate: the state file has changed"; fi
done
echo "installer of before: $OLD, sha256 $(sha256sum < "$OLD" | cut -c1-16), $(wc -l < "$OLD") lines"
echo "ancien-installeur-essai: $((nb - ko)) ok, $ko FAIL"
[ $ko = 0 ]
