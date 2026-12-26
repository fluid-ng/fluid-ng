#!/bin/bash
# The Forwarded header of Jetty (jetty_forwarded_fix, jetty_forwarded_status): the line « <Set name="forwardedHeader">bogus</Set> »
# put after the forwardedForHeader one in jetty.xml.in when it is not there, with its indentation, a dated copy, a restart owed only
# when the file changed, nothing done twice; status reads it. The functions are read from the installer (everything before its dispatch)
# and played on a temporary directory. Any user, no network, nothing outside a temporary directory.
#   bash installeur/essais/jetty-essai.sh
# Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
n_dispatch=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$I" | cut -d: -f1)
[ -n "$n_dispatch" ] || { echo "FAIL dispatch not found"; exit 1; }
head -n $((n_dispatch - 1)) "$I" > "$T/fonctions.sh"
# shellcheck disable=SC1091
source "$T/fonctions.sh"
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 300 <<<"$2" | tr '\n' '|'))"; fi; }
LOG=$T/log; : > "$LOG"; STATE=$T/state; SAID=$T/said
say() { echo "$*" >> "$SAID"; }
self_cmd() { echo "installer $1"; }
JETTY_IN=$T/jetty.xml.in; JETTY_XML=$T/jetty.xml
shipped() { # Zimbra's file, the lines around the customizer as shipped (tabs)
    printf '<Configure>\n\t\t<Call name="addCustomizer">\n\t\t\t<Arg>\n\t\t\t\t<New class="org.eclipse.jetty.server.ForwardedRequestCustomizer">\n\t\t\t\t\t<Set name="forwardedForHeader">bogus</Set>\n\t\t\t\t\t<Set name="forwardedPortAsAuthority">false</Set>\n\t\t\t\t</New>\n\t\t\t</Arg>\n\t\t</Call>\n</Configure>\n' > "$JETTY_IN"
    rm -rf "$STATE"; : > "$SAID"
}

echo "-- the line is put where Zimbra's file lacks it"
shipped; cp "$JETTY_IN" "$T/avant"
jetty_forwarded_fix; rc=$?
check "changed: code 0, a restart is owed" "$rc" 0
check "the line follows forwardedForHeader, with its indentation (five tabs)" "$(sed -n '6p' "$JETTY_IN" | cat -A | tr -d '\n')" '^I^I^I^I^I<Set name="forwardedHeader">bogus</Set>$'
check "one line more, nothing else touched" "$(diff "$T/avant" "$JETTY_IN" | grep -c '^[<>]')" 1
check "a dated copy in the state directory" "$(ls "$STATE"/jetty.xml.in.* 2>/dev/null | wc -l | tr -d ' ')" 1
check "… equal to the file before" "$(cmp "$T/avant" "$(ls "$STATE"/jetty.xml.in.*)" && echo same)" same
has "said, with the way back" "$(cat "$SAID")" "put in .*the copy of before is .*to put it back: cat"
echo "-- played twice: nothing"
: > "$SAID"; cp "$JETTY_IN" "$T/apres"
jetty_forwarded_fix; rc=$?
check "second time: code 1, no restart owed" "$rc" 1
check "… the file does not change" "$(cmp "$T/apres" "$JETTY_IN" && echo same)" same
check "… no second copy" "$(ls "$STATE"/jetty.xml.in.* | wc -l | tr -d ' ')" 1
check "… nothing said" "$(wc -c < "$SAID" | tr -d ' ')" 0
echo "-- the new file is written only when it is the old one plus the line; a failed write puts the copy back"
shipped; cp "$JETTY_IN" "$T/avant"
awk() { return 1; }
jetty_forwarded_fix; rc=$?
unset -f awk
check "awk fails: code 1, the file is the same to the byte" "$rc$(cmp "$T/avant" "$JETTY_IN" && echo same)" 1same
has "… an ALERT, the line to put by hand" "$(cat "$SAID")" "ALERT jetty: the new .* could not be made.*by hand"
check "… no copy made" "$(ls "$STATE"/jetty.xml.in.* 2>/dev/null | wc -l | tr -d ' ')" 0
shipped; cp "$JETTY_IN" "$T/avant"
awk() { command awk "$@" | head -n 5; }   # a full /tmp: the new file is cut, awk says 0
jetty_forwarded_fix; rc=$?
unset -f awk
check "a truncated new file: code 1, the file is the same to the byte" "$rc$(cmp "$T/avant" "$JETTY_IN" && echo same)" 1same
has "… said: not the old one plus the line" "$(cat "$SAID")" "is not the old one plus the line"
shipped; cp "$JETTY_IN" "$T/avant"
CATFAIL=1
cat() { if [ -n "${CATFAIL:-}" ] && [ "${1:-}" != "$STATE/none" ]; then CATFAIL=; head -c 60 "$1"; return 1; fi; command cat "$@"; }
jetty_forwarded_fix; rc=$?
unset -f cat
check "the write fails: code 1, the copy is put back, the file is the old one to the byte" "$rc$(cmp "$T/avant" "$JETTY_IN" && echo same)" 1same
has "… said" "$(cat "$SAID")" "the write of .* failed, the copy .* was put back"
shipped; cp "$JETTY_IN" "$T/avant"
cat() { CATSEEN=$((${CATSEEN:-0} + 1)); if [ "$CATSEEN" -le 2 ]; then return 1; fi; command cat "$@"; }
CATSEEN=0; jetty_forwarded_fix; rc=$?
unset -f cat; unset CATSEEN
check "the write fails and the copy cannot be put back: code 1" "$rc" 1
has "… said so, with the command to restore it by hand" "$(cat "$SAID")" "could not be put back: restore it by hand \(cat "
shipped; : > "$SAID"; jetty_forwarded_fix; check "and then, played as it should: changed" "$?" 0
echo "-- a file that has the line already (a Jetty that carries it), and a file without the customizer"
printf '<Set name="forwardedForHeader">bogus</Set>\n<Set name="forwardedHeader">bogus</Set>\n' > "$JETTY_IN"; cp "$JETTY_IN" "$T/avant"; rm -rf "$STATE"
jetty_forwarded_fix; rc=$?
check "the line there already: untouched, code 1" "$rc$(cmp "$T/avant" "$JETTY_IN" && echo same)" 1same
printf '<Configure/>\n' > "$JETTY_IN"; : > "$SAID"; jetty_forwarded_fix; rc=$?
check "no forwardedForHeader line to follow: code 1, untouched" "$rc$(cat "$JETTY_IN")" '1<Configure/>'
has "… an ALERT with the line to put by hand" "$(cat "$SAID")" "ALERT jetty: .*has no forwardedForHeader line.*forwardedHeader"
JETTY_IN=$T/absent.xml.in; jetty_forwarded_fix; check "no file: code 1, nothing" "$?" 1
JETTY_IN=$T/jetty.xml.in
echo "-- status"
shipped; : > "$SAID"; jetty_forwarded_status; rc=$?
check "the template without the line: a fault" "$rc" 1
has "… said, with the command" "$(cat "$SAID")" "no forwardedHeader line.*installer configure"
jetty_forwarded_fix >/dev/null; printf '<Set name="forwardedForHeader">bogus</Set>\n' > "$JETTY_XML"; : > "$SAID"; jetty_forwarded_status; rc=$?
check "the template has it, mailboxd not restarted yet: not a fault" "$rc" 0
has "… an ALERT that says to restart" "$(cat "$SAID")" "ALERT jetty: .*not yet in .*zmmailboxdctl restart"
printf '<Set name="forwardedHeader">bogus</Set>\n' > "$JETTY_XML"; : > "$SAID"; jetty_forwarded_status; rc=$?
check "both have it: ok, said" "$rc" 0
has "… said" "$(cat "$SAID")" "forwardedHeader is set to bogus"
echo "-- the wiring"
grep -q '^    jetty_forwarded_fix && { restart_mailbox=1; MAILBOXD_OWED=1; }$' "$I" && ok "configure puts the line and owes the restart" || ko "configure does not call jetty_forwarded_fix"
grep -q 'jetty_forwarded_status || bad="$bad jetty"' "$I" && ok "status reads it, a fault when the template lacks it" || ko "status does not read it"
echo "jetty-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
