#!/bin/bash
# Essay of ext_jars_unowned, of fluid-ng-installer, the function read from the script itself: the jars of lib/ext that no
# package owns, the modules' directories left out under both names (the links their configuration lays there have no
# package: fluid-ng-2fa/zetatwofactorauth.jar; zcs-ng-2fa's before the renaming). The F rehearsal of the GA 134 on a
# 24.04 server had the bilan say « ALERT lib/ext » of the two renamed directories: the exclusion read zcs-ng-* only.
#   bash installeur/essais/ext-jars-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/ext-jars-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « ext-jars-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
awk '/^ext_jars_unowned\(\) \{$/ { p = 1 } p { print } p && /^\}$/ { exit }' "$INST" > "$T/f.sh"
grep -q '^ext_jars_unowned()' "$T/f.sh" || { echo "ÉCHEC ext_jars_unowned introuvable dans $INST"; exit 1; }
Z=$T/zimbra
mkdir -p "$Z/lib/ext/fluid-ng-2fa" "$Z/lib/ext/fluid-ng-convert" "$Z/lib/ext/zcs-ng-2fa" "$Z/lib/ext/autre" "$Z/lib/ext/zextras"
ln -s /usr/lib/fluid-ng-2fa/zetatwofactorauth.jar "$Z/lib/ext/fluid-ng-2fa/zetatwofactorauth.jar"
ln -s /usr/lib/fluid-ng-convert/fluid-ng-convert.jar "$Z/lib/ext/fluid-ng-convert/fluid-ng-convert.jar"
ln -s /usr/lib/zcs-ng-2fa/zetatwofactorauth.jar "$Z/lib/ext/zcs-ng-2fa/zetatwofactorauth.jar"
: > "$Z/lib/ext/autre/a.jar"
: > "$Z/lib/ext/zextras/z.jar"
out=$( ZIMBRA=$Z; dpkg-query() { return 1; }; . "$T/f.sh"; ext_jars_unowned )
nb=0; ko=0
t() { nb=$((nb + 1)); if "${@:2}"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
t "les liens des modules sous leur nom neuf ne sont pas comptés" bash -c "! grep -q 'fluid-ng-' <<<\"\$1\"" _ "$out"
t "ceux de l'ancien nom non plus (montée en cours)" bash -c "! grep -q 'zcs-ng-' <<<\"\$1\"" _ "$out"
t "le jar d'une autre extension, sans paquet : compté" bash -c "grep -q 'ext/autre/a.jar' <<<\"\$1\"" _ "$out"
t "le jar de zextras, sans paquet : compté" bash -c "grep -q 'ext/zextras/z.jar' <<<\"\$1\"" _ "$out"
echo "ext-jars-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
