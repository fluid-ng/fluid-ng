#!/bin/bash
# Essays of the modules' names (D.1, step S6 of the renaming): module_generation, norm_modules, module_names_refresh of
# fluid-ng-installer, the text read from the script itself (all before its dispatch), with fakes of dpkg-query and apt-cache.
# What is checked:
#  - the generation is the packages': one fluid-ng-<module> installed, or offered by the repository the server has, is the
#    renaming's (MODULE_PREFIX=fluid-ng); none of either, the old one (zcs-ng); a module of before installed, none of the
#    renaming's, with the renaming already offered (a server about to move): the old one;
#  - the module constants, the commands, the webmail's route, the spell checker's file and the services' list follow it;
#  - MODULES of the answers, and a state written before, are read in the names of the generation, whichever way they are
#    written; a word that is not a module is left;
#  - after the packages moved in a process, module_generation_refresh flips all of it, MODULES included.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/modules-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/modules-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « modules-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
# gen <installed|none> <candidate|none> [then installed|none]: the variables of the generation, from a subshell
gen() {
    ( INSTALLED=$1; CANDIDATE=$2
      dpkg-query() {
          local pat=${*: -1}
          case "$INSTALLED:$pat" in
              none:*) ;;
              old:zcs-ng-*) printf 'zcs-ng-front ii \n' ;;
              old:*) ;;
              installed:fluid-ng-*) printf 'fluid-ng-front ii \n' ;;
          esac
      }
      apt-cache() { if [ "$CANDIDATE" = none ]; then echo "  Candidate: (none)"; else echo "  Candidate: 1.0"; fi; }
      source "$T/fonctions.sh" 2> /dev/null
      MODULES="zcs-ng-front fluid-ng-spell autre"; module_names_refresh
      echo "PREFIX=$MODULE_PREFIX CONSOLE=$CONSOLE TFA=$TFA FRONT=$FRONT ROUTE=${FRONT_ROUTE##*/} SPELL=${SPELL_SVC_FILE##*/} SERVICES=$SERVICES MODULES=$MODULES"
      if [ -n "${3:-}" ]; then
          INSTALLED=$3; module_generation_refresh
          echo "AFTER PREFIX=$MODULE_PREFIX CONSOLE=$CONSOLE FRONT=$FRONT MODULES=$MODULES"
      fi )
}

echo "== 1. la génération"
out=$(gen none none)
vrai "ni paquet fluid-ng ni candidat : l'ancienne" grep -q 'PREFIX=zcs-ng ' <<<"$out"
out=$(gen installed none)
vrai "un paquet fluid-ng installé : celle du renommage" grep -q 'PREFIX=fluid-ng ' <<<"$out"
out=$(gen none offered)
vrai "un candidat fluid-ng dans le dépôt : celle du renommage" grep -q 'PREFIX=fluid-ng ' <<<"$out"

out=$(gen old offered)
vrai "un module d'avant posé, le renommage offert (un serveur qui va monter) : l'ancienne" grep -q 'PREFIX=zcs-ng ' <<<"$out"
vrai "… ses noms : zcs-ng-admin, zcs-ng-front.https.conf, MODULES en zcs-ng-" bash -c "grep -q 'CONSOLE=zcs-ng-admin' <<<\"\$1\" && grep -q 'ROUTE=zcs-ng-front.https.conf' <<<\"\$1\" && grep -q 'MODULES=zcs-ng-front zcs-ng-spell autre\$' <<<\"\$1\"" _ "$out"

echo "== 2. les noms qui la suivent"
out=$(gen none none)
vrai "génération d'avant : zcs-ng-admin, zcs-ng-2fa-config, zcs-ng-front.https.conf, zcs-ng-spell.conf" bash -c "grep -q 'CONSOLE=zcs-ng-admin' <<<\"\$1\" && grep -q 'TFA=/usr/sbin/zcs-ng-2fa-config' <<<\"\$1\" && grep -q 'ROUTE=zcs-ng-front.https.conf' <<<\"\$1\" && grep -q 'SPELL=zcs-ng-spell.conf' <<<\"\$1\"" _ "$out"
vrai "… les services de la liste" grep -q 'SERVICES=zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway ' <<<"$out"
out=$(gen installed none)
vrai "génération du renommage : fluid-ng-admin, fluid-ng-2fa-config, fluid-ng-front.https.conf, fluid-ng-spell.conf" bash -c "grep -q 'CONSOLE=fluid-ng-admin' <<<\"\$1\" && grep -q 'TFA=/usr/sbin/fluid-ng-2fa-config' <<<\"\$1\" && grep -q 'ROUTE=fluid-ng-front.https.conf' <<<\"\$1\" && grep -q 'SPELL=fluid-ng-spell.conf' <<<\"\$1\"" _ "$out"
vrai "… les services de la liste" grep -q 'SERVICES=fluid-ng-front fluid-ng-admin fluid-ng-eas fluid-ng-gateway ' <<<"$out"

echo "== 3. MODULES, quelle que soit l'écriture"
out=$(gen none none)
vrai "génération d'avant : tout en zcs-ng-, le mot qui n'est pas un module laissé" grep -q 'MODULES=zcs-ng-front zcs-ng-spell autre$' <<<"$out"
out=$(gen installed none)
vrai "génération du renommage : tout en fluid-ng-, le mot qui n'est pas un module laissé" grep -q 'MODULES=fluid-ng-front fluid-ng-spell autre$' <<<"$out"

echo "== 4. les paquets bougent dans le processus"
out=$(gen none none installed)
vrai "avant : zcs-ng ; après le renouvellement : fluid-ng, les modules renommés" bash -c "grep -q '^PREFIX=zcs-ng ' <<<\"\$1\" && grep -q '^AFTER PREFIX=fluid-ng CONSOLE=fluid-ng-admin FRONT=fluid-ng-front MODULES=fluid-ng-front fluid-ng-spell autre\$' <<<\"\$1\"" _ "$out"

echo "modules-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
