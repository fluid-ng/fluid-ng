#!/bin/bash
# Essays of the state of an update, in English: the keys and values of $UPG/etat, and the one-time rewrite of a
# state written by the installer of before (ETAT, FERME, PAQUETS ... ; prepare, echec-install ...). What is checked:
#  - state_translate: each old key and each old value becomes the new one, a line without "=" is kept, the ETAT line that
#    remains says nouvel-installeur (the installer of before reads any ETAT as an update in progress, and refuses);
#  - state_migrate (a command that takes the lock): the file is rewritten, the old one kept as etat.pre-english, nothing
#    left half-written, and a second run changes nothing;
#  - state_get on an old file for status and check, which change nothing: the new values, the file untouched;
#  - state_set: the marker line is there, the old state is rewritten first.
# The functions are read from the script itself (all before its dispatch). Any user, no network, nothing written outside a
# temporary directory. On the build machine, not on the Mac:
#   bash installeur/essais/etat-anglais-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/etat-anglais-essai.sh        (the red run, on the base)
# One line per check, "ok ..." or "FAIL ...", then "etat-anglais-essai: N ok, M FAIL"; code 0 only without FAIL.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of fluid-ng-installer is not found"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/functions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
check() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# a fresh state directory and the old file in it; then a subshell with the functions, $1 the command to play
old_state() { rm -rf "$T/upg"; mkdir -p "$T/upg"; printf '%s\n' "$@" > "$T/upg/etat"; }
play() {  # the command (a status or check one: set CMD), then the body
    ( # shellcheck disable=SC1091
      source "$T/functions.sh"
      UPG_STATE=$T/upg/etat; LOG=$T/installer.log; : > "$LOG"; cmd=${CMD:-upgrade}; FU_OPT=${FUO:-}
      fail() { echo "FAIL-CALLED: $*"; exit 1; }
      eval "$1" )
}

echo "== values and keys"
while IFS='|' read -r oldv newv; do
    old_state "ETAT=$oldv" "DIR=/x"
    got=$(play 'state_translate < "$UPG_STATE"' | sed -n 's/^STATE=//p')
    [ "$got" = "$newv" ] && ok "ETAT=$oldv -> STATE=$newv" || nok "ETAT=$oldv -> got '$got', wanted '$newv'"
done <<'EOF'
preparation|preparing
prepare|prepared
en-cours|in-progress
attente-install|waiting-install
fait|done
ouvert|opened
echec-retrait|failed-removal
echec-controle|failed-check
echec-paquets|failed-packages
echec-configure|failed-configure
echec-install|failed-install
echec-2fa|failed-2fa
EOF
while IFS='|' read -r oldline newline; do
    old_state "ETAT=prepare" "$oldline"
    out=$(play 'state_translate < "$UPG_STATE"')
    grep -qxF -- "$newline" <<<"$out" && ! grep -qxF -- "$oldline" <<<"$out" && ok "$oldline -> $newline" || nok "$oldline -> $newline (got: $(tr '\n' ' ' <<<"$out"))"
done <<'EOF'
FERME=2026-12-01 10:00:00|CLOSED_AT=2026-12-01 10:00:00
PAQUETS=zimbra-core a|PACKAGES=zimbra-core a
UNITES=relais.service|UNITS=relais.service
ACCES=fermé à tous|ACCESS=fermé à tous
FAIT=2026-12-01 11:00:00|DONE_AT=2026-12-01 11:00:00
OUVERT=2026-12-01 12:00:00|OPENED_AT=2026-12-01 12:00:00
ZCSPLUS_PAQUETS=a b|ZCSPLUS_PACKAGES=a b
INSTALL_SH_DEBUT=123|INSTALL_SH_START=123
INSTALL_SH_MARQUE=m|INSTALL_SH_MARK=m
ATTRS_LAISSES=a b|ATTRS_LEFT=a b
DFA=attendue|TFA=expected
DFA=absente|TFA=absent
ZCSPLUS=oui|ZCSPLUS=yes
ZIMBRA_UNIT=absente|ZIMBRA_UNIT=absent
CRON_UNIT=dans-cron|CRON_UNIT=in-cron
CRON_UNIT=absente|CRON_UNIT=absent
MAILBOXD=a-relancer|MAILBOXD=to-restart
MAILBOXD=fait|MAILBOXD=done
EOF
old_state "ETAT=prepare" "# a comment" "DIR=/x" "MDB=10.1"
out=$(play 'state_translate < "$UPG_STATE"')
check "a comment, DIR and MDB are kept as they are" grep -qxF -e "# a comment" -e "DIR=/x" -e "MDB=10.1" <<<"$out"
[ "$(grep -c '^ETAT=nouvel-installeur$' <<<"$out")" = 1 ] && [ "$(grep -c '^ETAT=' <<<"$out")" = 1 ] && ok "one ETAT line left, nouvel-installeur" || nok "the ETAT line: $(grep '^ETAT' <<<"$out")"

echo "== state_migrate (a command that takes the lock)"
old_state "ETAT=echec-install" "FERME=2026-12-01 10:00:00" "FAILED_STEP=extraction"
cp "$T/upg/etat" "$T/avant"
play 'state_migrate' > /dev/null 2>&1; cp "$T/installer.log" "$T/log1"
check "the file is rewritten: STATE=failed-install, CLOSED_AT, FAILED_STEP kept" bash -c "grep -qx 'STATE=failed-install' $T/upg/etat && grep -qx 'CLOSED_AT=2026-12-01 10:00:00' $T/upg/etat && grep -qx 'FAILED_STEP=extraction' $T/upg/etat && ! grep -q '^FERME=' $T/upg/etat"
check "the old file is kept as etat.pre-english, byte for byte" cmp -s "$T/avant" "$T/upg/etat.pre-english"
check "ETAT=nouvel-installeur stays, alone" bash -c "[ \$(grep -c '^ETAT=' $T/upg/etat) = 1 ] && grep -qx 'ETAT=nouvel-installeur' $T/upg/etat"
check "no temporary file left beside it" bash -c "[ -z \"\$(ls -A $T/upg | grep -v -x -e etat -e etat.pre-english)\" ]"
cp "$T/upg/etat" "$T/apres"
play 'state_migrate' > /dev/null 2>&1
check "a second run changes nothing" cmp -s "$T/apres" "$T/upg/etat"
check "and does not touch the old copy" cmp -s "$T/avant" "$T/upg/etat.pre-english"
check "the log says it" grep -q 'state: rewritten in English' "$T/log1"

echo "== status and check: a translated copy, the file untouched"
old_state "ETAT=prepare" "FERME=2026-12-01 10:00:00"
cp "$T/upg/etat" "$T/avant"
got=$(CMD=status play 'state_get STATE; state_get CLOSED_AT')
[ "$got" = "$(printf 'prepared\n2026-12-01 10:00:00')" ] && ok "status reads STATE=prepared and CLOSED_AT from the old file" || nok "status read: $got"
check "the old file is as it was, and there is no etat.pre-english" bash -c "cmp -s $T/avant $T/upg/etat && [ ! -e $T/upg/etat.pre-english ]"
got=$(CMD=check play 'state_get STATE')
[ "$got" = prepared ] && ok "check reads it too" || nok "check read: $got"
got=$(CMD=full-upgrade FUO= play 'state_get STATE')
[ "$got" = prepared ] && ok "full-upgrade at the terminal reads it too" || nok "full-upgrade at the terminal: $got"
for o in --lu --suivre; do
    got=$(CMD=full-upgrade FUO=$o play 'state_get STATE; state_get CLOSED_AT')
    [ "$got" = "$(printf 'prepared\n2026-12-01 10:00:00')" ] && ok "full-upgrade $o (no lock): reads the translated state" || nok "full-upgrade $o: $got"
done
check "full-upgrade at the terminal, --lu and --suivre: the old file is as it was, no etat.pre-english" bash -c "cmp -s $T/avant $T/upg/etat && [ ! -e $T/upg/etat.pre-english ]"
CMD=full-upgrade FUO=--unite play 'state_get STATE' > /dev/null 2>&1
check "full-upgrade --unite (it takes the lock): the state is rewritten" bash -c "grep -qx 'STATE=prepared' $T/upg/etat && [ -e $T/upg/etat.pre-english ]"
echo "== an unknown value is refused, the key and the value named"
for kv in ETAT=inconnu DFA=peut-etre MAILBOXD=bientot; do
    old_state "ETAT=prepare" "$kv"; [ "$kv" = ETAT=inconnu ] && old_state "$kv"
    out=$(play 'state_translate < "$UPG_STATE"' 2>&1; echo "rc=$?")
    grep -q "state: ${kv%%=*}=${kv#*=} is not" <<<"$out" && grep -q 'rc=1' <<<"$out" && ok "$kv: state_translate refuses, naming both" || nok "$kv: $(tr '\n' ' ' <<<"$out" | cut -c1-140)"
    cp "$T/upg/etat" "$T/avant"
    out=$(CMD=status play 'state_get STATE' 2>&1)
    grep -q 'FAIL-CALLED: state:' <<<"$out" && cmp -s "$T/avant" "$T/upg/etat" && ok "$kv: status stops, the file untouched" || nok "$kv: status: $(tr '\n' ' ' <<<"$out" | cut -c1-140)"
    play 'state_migrate' > /dev/null 2>&1
    cmp -s "$T/avant" "$T/upg/etat" && [ ! -e "$T/upg/etat.pre-english" ] && ok "$kv: a refused migration leaves the file as it was, and no copy" || nok "$kv: the migration changed the file, or left a copy"
    # r5: the check is made once, in the main shell (state_get is read inside $(...), where a fail would not stop the run)
    out=$(CMD=status play 'state_translation_check; echo REACHED' 2>&1)
    grep -q 'FAIL-CALLED: state:' <<<"$out" && ! grep -q REACHED <<<"$out" && cmp -s "$T/avant" "$T/upg/etat" && ok "$kv: status stops at the check in the main shell, the file untouched" || nok "$kv: check: $(tr '\n' ' ' <<<"$out" | cut -c1-140)"
    out=$(CMD=upgrade play 'state_translation_check; echo REACHED' 2>&1)
    [ "$out" = REACHED ] && ok "$kv: a command that holds the lock is not stopped by the check (state_migrate says it)" || nok "$kv: lock command: $(tr '\n' ' ' <<<"$out" | cut -c1-140)"
done
echo "== a known old state passes the check, and nothing is written"
old_state "ETAT=prepare" "FERME=2026-12-01 10:00:00"; cp "$T/upg/etat" "$T/avant"
out=$(CMD=status play 'state_translation_check; echo REACHED' 2>&1)
[ "$out" = REACHED ] && cmp -s "$T/avant" "$T/upg/etat" && [ ! -e "$T/upg/etat.pre-english" ] && ok "status: a known old state passes, the file untouched" || nok "known state: $(tr '\n' ' ' <<<"$out" | cut -c1-140)"
out=$(CMD=status play 'rm -f "$UPG_STATE"; state_translation_check; echo REACHED' 2>&1)
[ "$out" = REACHED ] && ok "status: no state file, nothing to check" || nok "no file: $out"

echo "== state_set"
old_state "ETAT=prepare" "FERME=2026-12-01 10:00:00"
play 'state_set STATE=in-progress' > /dev/null 2>&1
check "the old state is rewritten first, then STATE=in-progress is set" bash -c "grep -qx 'STATE=in-progress' $T/upg/etat && grep -qx 'CLOSED_AT=2026-12-01 10:00:00' $T/upg/etat && [ -e $T/upg/etat.pre-english ]"
rm -rf "$T/upg"; mkdir -p "$T/upg"
play 'state_set STATE=preparing' > /dev/null 2>&1
check "a new state carries the marker: ETAT=nouvel-installeur" bash -c "grep -qx 'ETAT=nouvel-installeur' $T/upg/etat && grep -qx 'STATE=preparing' $T/upg/etat"
check "and needs no old copy" bash -c "[ ! -e $T/upg/etat.pre-english ]"
[ "$(play 'state_get STATE')" = preparing ] && ok "state_get STATE reads it" || nok "state_get STATE"
rm -rf "$T/upg"
[ -z "$(play 'state_get STATE')" ] && ok "no file: empty, nothing made" || nok "no file"
check "no state file made by a read" bash -c "[ ! -e $T/upg/etat ]"
echo "etat-anglais-essai: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
