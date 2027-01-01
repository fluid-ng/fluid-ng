#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
# The archive of a resumption (resume_archive_check): the one of prepare-upgrade up to install.sh; once install.sh has run,
# a corrected one of the same Zimbra GA or a later one, for the same system, so that a server stopped by a defect of the
# installer can be finished.
#   bash installeur/essais/reprise-archive-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
nd=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$I" | cut -d: -f1)
head -n $((nd - 1)) "$I" > "$T/fonctions.sh"
# shellcheck disable=SC1091
source "$T/fonctions.sh"
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
LOG=$T/log; : > "$LOG"; SAID=$T/said; UPG_STATE=$T/etat
say() { echo "$*" >> "$SAID"; }
fail() { say "ERROR: $*"; exit 1; }
state_get() { kv_get "$UPG_STATE" "$1"; }
state_set() { kv_set "$UPG_STATE" "$@"; }
archive_problem() { echo "${PROBLEM:-}"; }
TO=10.1.21.GA.2448.UBUNTU22.64+zcsng1
run() { # run <state> <sum of the archive offered> <its name>
    : > "$SAID"; printf 'ARCHIVE_SHA256=old\nTO=%s\n' "$TO" > "$UPG_STATE"
    ( FOLDER_MODE=; ARCHIVE_SHA256=$2; ARCHIVE=/x/$3; resume_archive_check "$1" ) > "$T/out" 2>&1; rc=$?
}
name() { echo "zcs-10.1.21_GA_$1.UBUNTU$2_64.20261224180000.tgz"; }
said() { grep -qE -- "$2" "$SAID" && ok "$1" || ko "$1 (no /$2/ in: $(tr '\n' '|' < "$SAID"))"; }
run failed-check old "$(name 2448 22)"; check "the same archive: nothing said" "$rc|$(wc -c < "$SAID" | tr -d ' ')" "0|0"
for st in failed-check failed-packages failed-configure failed-2fa; do
    run "$st" new "$(name 2448 22)"; check "$st, a corrected archive of the same GA: taken" "$rc|$(state_get ARCHIVE_SHA256)" "0|new"
done
said "… said" "ALERT archive: not the one of prepare-upgrade"
run failed-check new "$(name 2460 22)"; check "a later GA: taken" "$rc" 0
run failed-check new "$(name 2436 22)"; check "an older GA: refused" "$rc|$(state_get ARCHIVE_SHA256)" "1|old"
said "… saying which" "of GA 2436, older than"
run failed-check new "$(name 2448 24)"; check "another system: refused" "$rc" 1
run failed-check new archive.tgz; check "a name that does not say its GA: refused" "$rc" 1
PROBLEM="archive: checksum differs" run failed-check new "$(name 2448 22)"; check "a broken archive: refused" "$rc|$(state_get ARCHIVE_SHA256)" "1|old"
for st in prepared waiting-install; do
    run "$st" new "$(name 2448 22)"; check "$st: only the archive of prepare-upgrade" "$rc|$(state_get ARCHIVE_SHA256)" "1|old"
done
run failed-check new "zcs-10.1.22_GA_2460.UBUNTU22_64.20270101000000.tgz"; check "another version of Zimbra: refused" "$rc|$(state_get ARCHIVE_SHA256)" "1|old"
# The folder, what a customer has: the name is the one FLUID_NG_ARCHIVE carries.
mkdir -p "$T/kit"; name 2448 22 > "$T/kit/FLUID_NG_ARCHIVE"
folder() { : > "$SAID"; printf 'ARCHIVE_SHA256=old\nTO=%s\n' "$TO" > "$UPG_STATE"
    ( FOLDER_MODE=1; INSTALLER_DIR=$T/kit; ARCHIVE_SHA256=new; ARCHIVE=; resume_archive_check failed-check ) > "$T/out" 2>&1; rc=$?; }
folder; check "a folder of the same GA: taken" "$rc|$(state_get ARCHIVE_SHA256)" "0|new"
name 2436 22 > "$T/kit/FLUID_NG_ARCHIVE"; folder; check "a folder of an older GA: refused" "$rc|$(state_get ARCHIVE_SHA256)" "1|old"
grep -qx '    resume_archive_check "$etat"' "$I" && ok "upgrade asks it" || ko "upgrade does not call resume_archive_check"
echo "$n checks, $bad FAIL"
[ "$bad" = 0 ]
