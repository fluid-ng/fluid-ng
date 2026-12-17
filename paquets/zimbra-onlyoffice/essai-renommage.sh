#!/bin/bash
# Essay of the relay's renaming in zimbra-onlyoffice, read in the files, on a tree or on a git revision:
# the unit is fluid-ng-onlyoffice-relais.service and the old one is no more in the package; the preinst gives the old unit to the
# migrator (avant, --unite) and stops both names; the postinst runs apres before it enables the new name; the package
# Pre-Depends on the migrator; the relay's directory in /run is the same in the unit, its nginx and zmonlyofficeconfig; the
# installer stops the relay under both names.
#   paquets/zimbra-onlyoffice/essai-renommage.sh            the tree this file is in
#   paquets/zimbra-onlyoffice/essai-renommage.sh <revision> a git revision of the repository (the red run: the base)
# One line per check, « ok … » or « ÉCHEC … », then « essai-renommage : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
if [ $# -ge 1 ]; then git -C "$R" archive "$1" paquets/zimbra-onlyoffice installeur/zcs-ng-installer | tar -x -C "$T"; R=$T; fi
P=$R/paquets/zimbra-onlyoffice; U=usr/lib/systemd/system
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
t "l'unité du relais porte le nom neuf, l'ancienne n'est plus dans le paquet" '[ -f "$P/racine/$U/fluid-ng-onlyoffice-relais.service" ] && [ ! -e "$P/racine/$U/zcs-ng-onlyoffice-relais.service" ]'
t "preinst : avant zimbra-onlyoffice avec l'ancienne unité" 'grep -q "fluid-ng-migrer avant zimbra-onlyoffice --unite zcs-ng-onlyoffice-relais.service" "$P/debian/preinst"'
t "preinst : les deux noms arrêtés" 'grep -q "systemctl stop fluid-ng-onlyoffice-relais" "$P/debian/preinst" && grep -q "systemctl stop zcs-ng-onlyoffice-relais" "$P/debian/preinst"'
t "postinst : apres avant l'activation du nom neuf" 'a=$(grep -n "fluid-ng-migrer apres zimbra-onlyoffice" "$P/debian/postinst" | head -1 | cut -d: -f1); b=$(grep -n "systemctl enable fluid-ng-onlyoffice-relais" "$P/debian/postinst" | head -1 | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]'
t "postinst : le relais redémarré sous le nom neuf" 'grep -q "systemctl restart fluid-ng-onlyoffice-relais" "$P/debian/postinst"'
t "prerm : le nom neuf arrêté et désactivé" 'grep -q "systemctl stop fluid-ng-onlyoffice-relais" "$P/debian/prerm" && grep -q "systemctl disable fluid-ng-onlyoffice-relais" "$P/debian/prerm"'
t "Pre-Depends: fluid-ng-migrer" 'grep -qx "Pre-Depends: fluid-ng-migrer" "$P/debian/control.in"'
t "le répertoire de /run : le même dans l'unité, le nginx du relais et zmonlyofficeconfig" 'grep -q "^RuntimeDirectory=fluid-ng-onlyoffice$" "$P/racine/$U/fluid-ng-onlyoffice-relais.service" && grep -q "/run/fluid-ng-onlyoffice/relais.pid" "$P/racine/opt/zimbra/onlyoffice/relais/nginx.conf" && grep -q "RELAIS_PID=/run/fluid-ng-onlyoffice/relais.pid" "$P/racine/opt/zimbra/onlyoffice/bin/zmonlyofficeconfig"'
t "l'installeur arrête le relais sous les deux noms" 'grep -q "^SIDE_UNITS=\"fluid-ng-onlyoffice-relais.service zcs-ng-onlyoffice-relais.service\"" "$R/installeur/zcs-ng-installer"'
echo "essai-renommage : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
