#!/bin/bash
# Essays of the old names of the installer's variables (D.1, step S2 of the renaming): env_old_names of fluid-ng-installer, the
# functions read from the script itself (all before its dispatch). What is checked, for each pair NEW:OLD of ENV_OLD_NAMES:
#  - the old name alone is read as the new one, said once, and unset;
#  - the new name alone is left as it is, nothing said;
#  - both set to the same value: accepted, the old one unset; to different values: refused, naming both;
#  - neither: nothing set, nothing said;
#  - the convert module is given its variable under both names (FLUID_NG_CONVERT_SANS_RELANCE for fluid-ng-convert-config,
#    ZCS_NG_CONVERT_SANS_RELANCE for zcs-ng-convert-config), read in the text of the installer.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/variables-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/variables-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « variables-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
declare -F env_old_names > /dev/null || { env_old_names() { return 9; }; ENV_OLD_NAMES="FLUIDNG_FULL_UPGRADE_DIR:ZCSNG_FULL_UPGRADE_DIR FLUIDNG_INSTALLER_ROUTE:ZCSNG_INSTALLER_ROUTE FLUIDNG_INSTALLER_VERROU:ZCSNG_INSTALLER_VERROU FLUID_NG_MODULES_TO_INSTALL:ZCS_NG_MODULES_A_POSER"; }
[ -n "${ENV_OLD_NAMES:-}" ] || ENV_OLD_NAMES="FLUIDNG_FULL_UPGRADE_DIR:ZCSNG_FULL_UPGRADE_DIR"

for pair in $ENV_OLD_NAMES; do
    new=${pair%%:*}; old=${pair#*:}
    echo "== $old -> $new"
    unset "$new" "$old" 2> /dev/null
    out=$( export "$old"=valeur; env_old_names 2>&1; echo "NEW=${!new-ABSENT} OLD=${!old-ABSENT}" )
    vrai "$old seule : lue comme $new, dite, l'ancienne ôtée" bash -c "grep -q 'old name of $new' <<<\"\$1\" && grep -q 'NEW=valeur OLD=ABSENT' <<<\"\$1\"" _ "$out"
    out=$( export "$new"=valeur; env_old_names 2>&1; echo "NEW=${!new-ABSENT} OLD=${!old-ABSENT}" )
    vrai "$new seule : intacte, rien dit" bash -c "! grep -q 'old name' <<<\"\$1\" && grep -q 'NEW=valeur OLD=ABSENT' <<<\"\$1\"" _ "$out"
    out=$( export "$new"=a "$old"=a; env_old_names 2>&1; echo "NEW=${!new-ABSENT} OLD=${!old-ABSENT}" )
    vrai "les deux égales : acceptées, l'ancienne ôtée" grep -q 'NEW=a OLD=ABSENT' <<<"$out"
    out=$( export "$new"=a "$old"=b; env_old_names 2>&1; echo "NEW=${!new-ABSENT}" )
    vrai "les deux différentes : refusé, les deux nommées" bash -c "grep -q 'ERROR' <<<\"\$1\" && grep -q '$new' <<<\"\$1\" && grep -q '$old' <<<\"\$1\" && ! grep -q '^NEW=' <<<\"\$1\"" _ "$out"
    out=$( env_old_names 2>&1; echo "NEW=${!new-ABSENT} OLD=${!old-ABSENT}" )
    vrai "aucune : rien posé, rien dit" bash -c "[ \"\$1\" = 'NEW=ABSENT OLD=ABSENT' ]" _ "$out"
done

echo "== le module de conversion reçoit sa variable sous les deux noms"
vrai "FLUID_NG_CONVERT_SANS_RELANCE et ZCS_NG_CONVERT_SANS_RELANCE exportées ensemble" grep -q 'export FLUID_NG_CONVERT_SANS_RELANCE=1 ZCS_NG_CONVERT_SANS_RELANCE=1' "$INST"

echo "variables-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
