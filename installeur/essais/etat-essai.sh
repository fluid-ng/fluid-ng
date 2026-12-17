#!/bin/bash
# Essays of the installer's state directory (D.1, step S2c of the renaming): state_dir of fluid-ng-installer, the functions
# read from the script itself (all before its dispatch). What is checked, on temporary directories:
#  - a state left under the old name (/root/zcs-ng-installer) is moved to the new one at the start of a command that changes
#    something (configure, upgrade, the unit of full-upgrade), with its files intact, and said;
#  - the commands that only read (check, status, full-upgrade --lu and --suivre) read it where it is, and move nothing;
#  - a state under the old name whose lock is held (a run under way): refused, nothing moved (needs flock);
#  - both directories present: the new one is used, the old one left, said; neither: nothing happens.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/etat-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/etat-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « etat-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
HAVE_FLOCK=0; command -v flock > /dev/null && HAVE_FLOCK=1
[ $HAVE_FLOCK = 1 ] || flock() { return 0; }   # no flock here: the lock is taken as free (case 3 is played where flock is)
declare -F state_dir > /dev/null || state_dir() { echo "base : pas de state_dir" >&2; return 9; }
NEW=$T/neuf; OLD=$T/ancien
fresh() { rm -rf "${T:?}/neuf" "${T:?}/ancien"; mkdir -p "$OLD/maj"; echo secret > "$OLD/jwt"; : > "$OLD/verrou"; echo etat > "$OLD/maj/etat"; }
run() { # run <args...>: state_dir in a subshell with the two directories of this essay; prints STATE and the messages
    ( STATE=$NEW; STATE_OLD=$OLD; state_dir "$@"; echo "STATE=$STATE" ) 2>&1
}

echo "== 1. un état sous l'ancien nom, une commande qui change quelque chose"
for c in configure upgrade "full-upgrade --unite"; do
    fresh
    out=$(run $c)
    vrai "$c : déplacé, fichiers intacts, dit" bash -c "[ ! -e '$OLD' ] && [ \"\$(cat '$NEW/jwt')\" = secret ] && [ \"\$(cat '$NEW/maj/etat')\" = etat ] && grep -q 'state moved' <<<\"\$1\" && grep -q 'STATE=$NEW' <<<\"\$1\"" _ "$out"
done

echo "== 2. les commandes qui lisent seulement"
for c in check status "full-upgrade --lu" "full-upgrade --suivre"; do
    fresh
    out=$(run $c)
    vrai "$c : rien déplacé, l'état est lu où il est" bash -c "[ -d '$OLD' ] && [ ! -e '$NEW' ] && grep -q 'STATE=$OLD' <<<\"\$1\"" _ "$out"
done

echo "== 3. un passage tourne sous l'ancien nom"
if [ $HAVE_FLOCK = 1 ]; then
    fresh
    ( flock -n 9 && sleep 5 ) 9> "$OLD/verrou" &
    sleep 1
    out=$(run configure)
    vrai "verrou tenu : refusé, rien déplacé" bash -c "[ -d '$OLD' ] && [ ! -e '$NEW' ] && grep -q 'is still going' <<<\"\$1\" && ! grep -q '^STATE=' <<<\"\$1\"" _ "$out"
    wait
else
    echo "(flock absent ici : ce cas se joue sur la forge)"
fi

echo "== 4. les deux répertoires, ou aucun"
fresh; mkdir -p "$NEW"
out=$(run configure)
vrai "les deux : le neuf est utilisé, l'ancien laissé et dit" bash -c "[ -d '$OLD' ] && grep -q 'still exists next to' <<<\"\$1\" && grep -q 'STATE=$NEW' <<<\"\$1\"" _ "$out"
rm -rf "${T:?}/neuf" "${T:?}/ancien"
out=$(run configure)
vrai "aucun : rien ne se passe, rien n'est dit" bash -c "[ \"\$1\" = 'STATE=$NEW' ]" _ "$out"

echo "etat-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
