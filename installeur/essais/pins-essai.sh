#!/bin/bash
# Essays of the apt pins' new names (D.1, step S3 of the renaming): pins_new_from_old and pins_old_drop of fluid-ng-installer, the
# functions read from the script itself (all before its dispatch), on temporary files. What is checked:
#  - the new names are 00-fluid-ng-ga and 00-fluid-ng-above, which still sort before the repository's own pin;
#  - a pin under its old name is copied to the new one (same bytes, the old kept) at the start of a command that changes
#    something: at no moment is a package without a pin;
#  - the new one already there: left as it is; the old name alone, with nothing to copy to: nothing done;
#  - at the end of configure the old names go, when the new ones hold the packages: the GA's pin only if its new file is
#    there; the pin of the packages kept above also when none is kept any more (above_pin removed the new one).
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/pins-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/pins-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « pins-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
echo "== 1. les noms"
vrai "le GA pin: 00-fluid-ng-ga" test "${GA_PIN##*/}" = 00-fluid-ng-ga
vrai "le pin des gardés au-dessus : 00-fluid-ng-above" test "${ABOVE_PIN##*/}" = 00-fluid-ng-above
vrai "ils passent avant le pin du dépôt (ordre des fichiers)" bash -c "[[ '${GA_PIN##*/}' < 'fluid-ng' ]] && [[ '${ABOVE_PIN##*/}' < 'fluid-ng' ]]"
declare -F pins_new_from_old > /dev/null || { pins_new_from_old() { return 9; }; pins_old_drop() { return 9; }; }
D=$T/prefs; mkdir -p "$D"
GA_PIN=$D/00-fluid-ng-ga; ABOVE_PIN=$D/00-fluid-ng-above; GA_PIN_OLD=$D/00-zcs-ng-ga; ABOVE_PIN_OLD=$D/00-zcs-ng-au-dessus
fresh() { rm -f "$D"/*; }
pin() { printf 'Package: %s\nPin: version 1.0\nPin-Priority: 1002\n' "$2" > "$1"; }

echo "== 2. au début d'une commande"
fresh; pin "$GA_PIN_OLD" zimbra-core; pin "$ABOVE_PIN_OLD" zcs-ng-front
pins_new_from_old > "$T/out" 2>&1
vrai "les deux anciens copiés sous les noms neufs, mêmes octets" bash -c "cmp -s '$GA_PIN_OLD' '$GA_PIN' && cmp -s '$ABOVE_PIN_OLD' '$ABOVE_PIN'"
vrai "les anciens gardés" bash -c "[ -f '$GA_PIN_OLD' ] && [ -f '$ABOVE_PIN_OLD' ]"
vrai "dit" grep -q "also set under its new name" "$T/out"
fresh; pin "$GA_PIN_OLD" ancien; pin "$GA_PIN" neuf
pins_new_from_old > "$T/out" 2>&1
vrai "le neuf déjà là : laissé tel quel, rien dit" bash -c "grep -q neuf '$GA_PIN' && [ ! -s '$T/out' ]"
fresh
pins_new_from_old > "$T/out" 2>&1
vrai "aucun pin : rien ne se passe" bash -c "[ -z \"\$(ls '$D')\" ] && [ ! -s '$T/out' ]"

echo "== 3. à la fin de configure"
fresh; pin "$GA_PIN_OLD" zimbra-core; pin "$GA_PIN" zimbra-core; pin "$ABOVE_PIN_OLD" zcs-ng-front; pin "$ABOVE_PIN" zcs-ng-front
pins_old_drop > "$T/out" 2>&1
vrai "les anciens ôtés, les neufs gardés" bash -c "[ ! -e '$GA_PIN_OLD' ] && [ ! -e '$ABOVE_PIN_OLD' ] && [ -f '$GA_PIN' ] && [ -f '$ABOVE_PIN' ]"
fresh; pin "$GA_PIN_OLD" zimbra-core
pins_old_drop > "$T/out" 2>&1
vrai "le pin de la GA ancien sans le neuf : gardé (rien ne le remplace)" test -f "$GA_PIN_OLD"
fresh; pin "$ABOVE_PIN_OLD" zcs-ng-front
pins_old_drop > "$T/out" 2>&1
vrai "le pin des gardés ancien sans le neuf (plus aucun gardé) : ôté" test ! -e "$ABOVE_PIN_OLD"

echo "pins-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
