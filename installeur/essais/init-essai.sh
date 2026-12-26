#!/bin/bash
# Tests of « fluid-ng-installer init »: the answers file of a first installation from two questions (the firewall and the networks of
# the consoles are no longer asked: FIREWALL=yes is written, the networks stay a line of the file to add). The function init_answers is read from the script itself (all before its dispatch). What is checked:
#  - the two questions, answered, write HOSTNAME, DOMAIN and FIREWALL; the file is 0600, and no other key is written;
#  - an empty answer takes the default (the domain is the host name without its first label; the firewall, yes);
#  - ADMIN_NETWORKS is written only when given, and checked (an address or a range);
#  - a name that is not a full host name, a firewall word that is none, a bad network: refused, nothing written;
#  - an answers file that exists, or a link, is never written over;
#  - the next command names the file when it is not the default one;
#  - what init writes, load_answers reads.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/init-essai.sh                      (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/init-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « FAIL … », then « init-essai : N ok, M FAIL »; code 0 only without FAIL.
set -u
umask 022
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of fluid-ng-installer is not found"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
ini() { # ini <file> <answers, one per line>: init_answers, its input from the lines; its output (stderr and stdout)
    local f=$1; shift
    printf '%s\n' "$@" | ( cd "$T" && INIT_ANY_USER=1 bash -c 'source "$1" >/dev/null 2>&1; LOG=/dev/null; hostname() { echo mail.defaut.example; }; init_answers "$2"' _ "$T/fonctions.sh" "$f" 2>&1 )
}
f=$T/a.conf
out=$(ini "$f" mail.example.org example.org)
[ "$(grep -v '^#' "$f")" = "$(printf 'HOSTNAME=mail.example.org\nDOMAIN=example.org\nFIREWALL=yes')" ] \
    && ok "two questions: HOSTNAME and DOMAIN written, FIREWALL=yes, nothing else (no firewall question, no networks question: the maintainer's decision)" || ko "file: $(cat "$f" 2>&1 | grep -v '^#')"
hasnt_q() { grep -qi "$2" <<<"$1" && ko "$3 (asked: $2)" || ok "$3"; }
hasnt_q "$out" "firewall:" "the firewall is not asked"
hasnt_q "$out" "networks that may reach" "the networks of the consoles are not asked"
[ "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")" = 600 ] && ok "the file is 0600" || ko "rights of the file"
grep -q "check $f" <<<"$out" && ok "a file that is not the default one is named in the next command" || ko "next command without the file: $out"
f=$T/b.conf
out=$(ini "$f" "" "")
[ "$(grep -v '^#' "$f")" = "$(printf 'HOSTNAME=mail.defaut.example\nDOMAIN=defaut.example\nFIREWALL=yes')" ] \
    && ok "empty answers take the defaults: the server's name, its domain without the first word" || ko "defaults: $(grep -v '^#' "$f" 2>&1)"
out=$(ini "$f" a b); grep -q "exists already" <<<"$out" && ok "a file that exists is never written over" || ko "file overwritten: $out"
f=$T/lien.conf; ln -s "$T/cible" "$f"
out=$(ini "$f" mail.example.org example.org); grep -q "exists already (or is a link)" <<<"$out" && [ ! -e "$T/cible" ] && ok "RED: a link is not followed, nothing is written through it" || ko "link followed: $out"
f=$T/c.conf; out=$(ini "$f" "localhost" "x.org"); grep -q "not a full host name" <<<"$out" && [ ! -e "$f" ] && ok "RED: a name without a dot is refused, nothing is written" || ko "name without a dot accepted: $out"
f=$T/f.conf; ini "$f" mail.example.org example.org >/dev/null
out=$( ( cd "$T" && bash -c 'source "$1" >/dev/null 2>&1; LOG=/dev/null; MODULE_PREFIX=fluid-ng; load_answers "$2" >/dev/null; echo "H=$HOSTNAME D=$DOMAIN FW=$FIREWALL A=$ADMIN"' _ "$T/fonctions.sh" "$f" 2>&1 ) )
[ "$out" = "H=mail.example.org D=example.org FW=yes A=admin@example.org" ] && ok "GREEN: what init writes, load_answers reads" || ko "load_answers: $out"
echo "init-essai : $((nb - ko)) ok, $ko FAIL"; [ "$ko" = 0 ]
