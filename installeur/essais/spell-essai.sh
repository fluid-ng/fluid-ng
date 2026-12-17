#!/bin/bash
# Essays of the spell service left in the directory: spell_service_drop and spell_service_status of
# fluid-ng-installer, on fakes (zmprov), the functions read from the script itself (all before its dispatch). What is checked:
#  - a server whose entry lists spell in both attributes, zmspellctl gone, zcs-ng-spell active with its URL set: the
#    service is taken out of both, once, and said; a second run changes nothing;
#  - spell listed in one attribute only: that one goes, the other is not asked for;
#  - zmspellctl still there (Zimbra's own checker): nothing is touched;
#  - zcs-ng-spell not active (no file of settings), or zimbraSpellCheckURL empty: nothing is touched, the second is said;
#  - an entry that cannot be read, or a zmprov ms that fails: said as ALERT, nothing else changes, the run goes on;
#  - the other services of the entry stay as they are;
#  - status: an ALERT line while spell is listed and zmspellctl is gone, nothing otherwise.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/spell-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/spell-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « spell-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# shellcheck disable=SC1091
source "$T/fonctions.sh"
LOG=$T/installeur.log; : > "$LOG"
ZIMBRA=$T/zimbra; HOSTNAME=mail.essai.invalid
SPELL_SVC_FILE=$T/zcs-ng-spell.conf
mkdir -p "$ZIMBRA/bin"
A=$T/entree; J=$T/journal; mkdir -p "$A"
# The fake zmprov: -l gs <host> <attr>… prints « attr: value » lines; -l ms <host> [-attr value]… removes the value.
zmprov() {
    echo "zmprov $*" >> "$J"
    [ -z "${ILLISIBLE:-}" ] || [ "$2" != gs ] || return 1
    case $2 in
        gs) shift 3; local a; for a in "$@"; do [ ! -e "$A/$a" ] || sed "s/^/$a: /" "$A/$a"; done ;;
        ms) [ -z "${MS_ECHEC:-}" ] || return 1
            shift 3
            while [ $# -ge 2 ]; do
                case $1 in -*) grep -vxF "$2" "$A/${1#-}" > "$A/${1#-}.n"; mv "$A/${1#-}.n" "$A/${1#-}" ;; esac
                shift 2
            done ;;
    esac
}
as_zimbra() { eval "$1"; }
entree() { # entree <installed> <enabled>: a server entry with these services, plus mta, and the checker's URL
    rm -f "$A"/*; : > "$J"
    printf '%s\n' $1 > "$A/zimbraServiceInstalled"; printf '%s\n' $2 > "$A/zimbraServiceEnabled"
    [ -z "${SANS_URL:-}" ] && echo "http://127.0.0.1:7780/aspell.php" > "$A/zimbraSpellCheckURL"
    : > "$SPELL_SVC_FILE"; rm -f "$ZIMBRA/bin/zmspellctl"
}
liste() { cat "$A/$1" 2> /dev/null | tr '\n' ' '; }
nms() { grep -c 'zmprov -l ms' "$J"; }
declare -F spell_service_drop > /dev/null || { spell_service_drop() { :; }; spell_service_status() { :; }; }

echo "== 1. spell dans les deux attributs, le module actif"
entree "mta spell store" "mta spell store"
spell_service_drop > "$T/out" 2>&1
vrai "spell ôté de zimbraServiceInstalled" test "$(liste zimbraServiceInstalled)" = "mta store "
vrai "spell ôté de zimbraServiceEnabled" test "$(liste zimbraServiceEnabled)" = "mta store "
vrai "les autres services restent" bash -c "grep -qx mta '$A/zimbraServiceEnabled' && grep -qx store '$A/zimbraServiceEnabled'"
vrai "dit, une ligne" grep -q "spell checker: Zimbra's spell service removed" "$T/out"
: > "$J"; spell_service_drop > "$T/out" 2>&1
vrai "un second passage ne change rien (aucun ms, rien dit)" bash -c "[ \"$(nms)\" = 0 ] && [ ! -s '$T/out' ]"

echo "== 2. spell dans un seul attribut"
entree "mta spell store" "mta store"
spell_service_drop > "$T/out" 2>&1
vrai "ôté de zimbraServiceInstalled" test "$(liste zimbraServiceInstalled)" = "mta store "
vrai "un seul zmprov ms, sans l'autre attribut" bash -c "[ \"\$(grep -c 'zmprov -l ms' '$J')\" = 1 ] && ! grep -q -- '-zimbraServiceEnabled' '$J'"

echo "== 3. zmspellctl est encore là (le correcteur de Zimbra)"
entree "mta spell store" "mta spell store"; : > "$ZIMBRA/bin/zmspellctl"
spell_service_drop > "$T/out" 2>&1
vrai "rien touché" bash -c "[ \"$(nms)\" = 0 ] && [ \"$(liste zimbraServiceEnabled)\" = 'mta spell store ' ]"
st=$(spell_service_status 2>&1)
vrai "status se tait" test -z "$st"

echo "== 4. zcs-ng-spell n'est pas actif"
entree "mta spell store" "mta spell store"; rm -f "$SPELL_SVC_FILE"
spell_service_drop > "$T/out" 2>&1
vrai "rien touché" bash -c "[ \"$(nms)\" = 0 ] && [ \"$(liste zimbraServiceEnabled)\" = 'mta spell store ' ]"
st=$(spell_service_status 2>&1)
vrai "status le dit" grep -q 'ALERT spell checker' <<<"$st"

echo "== 5. zimbraSpellCheckURL vide"
SANS_URL=1 entree "mta spell store" "mta spell store"
spell_service_drop > "$T/out" 2>&1
vrai "rien touché, ALERT dite" bash -c "[ \"$(nms)\" = 0 ] && grep -q 'ALERT spell checker: zimbraSpellCheckURL is empty' '$T/out'"

echo "== 6. l'entrée ne se lit pas"
entree "mta spell store" "mta spell store"
ILLISIBLE=1 spell_service_drop > "$T/out" 2>&1; rc=$?
vrai "ALERT dite, code 0, rien changé" bash -c "[ $rc = 0 ] && grep -q \"ALERT spell checker: the server's entry is not readable\" '$T/out' && [ \"$(liste zimbraServiceEnabled)\" = 'mta spell store ' ]"

echo "== 7. zmprov ms échoue"
entree "mta spell store" "mta spell store"
MS_ECHEC=1 spell_service_drop > "$T/out" 2>&1; rc=$?
vrai "ALERT dite, code 0" bash -c "[ $rc = 0 ] && grep -q 'ALERT spell checker: zmprov ms' '$T/out'"

echo "== 8. status, le service est resté et le module est actif"
entree "mta spell store" "mta spell store"
st=$(spell_service_status 2>&1)
vrai "une ligne ALERT" grep -q 'ALERT spell checker: Zimbra.s spell service is still' <<<"$st"
spell_service_drop > /dev/null 2>&1
st=$(spell_service_status 2>&1)
vrai "puis plus rien une fois ôté" test -z "$st"

echo "spell-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
