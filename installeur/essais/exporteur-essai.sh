#!/bin/bash
# Essay of the exporter's account in the administrators' filter (D.1, step S5 of the renaming): SYSTEM_ADMIN_FILTER of
# fluid-ng-installer leaves out the exporter under both names (fluid-ng-exporter, and zcs-ng-exporter from before the renaming:
# a server the installer of before it set up still has it), and the alert names the new one. The full case, with accounts
# in a directory, is mise-a-jour-conteneur.sh (the forge).
#   bash installeur/essais/exporteur-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/exporteur-essai.sh        (the red run, on the base)
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }
f=$(grep -m1 '^SYSTEM_ADMIN_FILTER=' "$INST")
vrai "le filtre laisse de côté fluid-ng-exporter" grep -qF '(!(uid=fluid-ng-exporter))' <<<"$f"
vrai "… et zcs-ng-exporter, d'avant le renommage" grep -qF '(!(uid=zcs-ng-exporter))' <<<"$f"
vrai "l'ALERT nomme fluid-ng-exporter" grep -q 'besides those of Zimbra and fluid-ng-exporter' "$INST"
vrai "le commentaire nomme les deux" grep -q 'fluid-ng-exporter@, or zcs-ng-exporter@' "$INST"
echo "exporteur-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
