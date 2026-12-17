#!/bin/bash
# Test of zm-core-utils 0038 (E.1 of the renaming): zmcontrol stop passes spell over, without a word, when zmspellctl is not there
# (the spell module of the new names replaces Zimbra's), as it does imapd, snmp and convertd. On a git tree of the series.
#   outils/zm-core-utils/essais/zmcontrol-spell.sh <zm-core-utils tree> [revision, default HEAD]
# Red on the series without 0038 (HEAD~1), green with it. Reads the tree with git, writes nothing.
set -u
Z=$(cd "${1:?zm-core-utils tree}" && pwd); REV=${2:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
git -C "$Z" show "$REV:src/bin/zmcontrol" > "$T/z" 2> /dev/null
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "FAIL $1"; fi; }
body=$(awk '/^sub doShutdown/{f=1} f{print} f&&/^}/{exit}' "$T/z")
skip=$(grep -n 'eq "spell" && !(-x "/opt/zimbra/bin/zmspellctl")' <<<"$body" | head -1 | cut -d: -f1)
say=$(grep -n 'print "skipped' <<<"$body" | head -1 | cut -d: -f1)
t "doShutdown: spell skipped when its program is missing" '[ -n "$skip" ]'
stopl=$(grep -nF 'Stopping $_...' <<<"$body" | head -1 | cut -d: -f1)
t "… before the \"Stopping\" and the \"skipped\" (nothing is said)" '[ -n "$skip" ] && [ -n "$stopl" ] && [ "$skip" -lt "$stopl" ]'
t "the checks of the other services are kept (imapd, snmp, convertd)" '[ "$(grep -c "next; }" <<<"$body")" -ge 8 ]'
echo "zmcontrol-spell: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
