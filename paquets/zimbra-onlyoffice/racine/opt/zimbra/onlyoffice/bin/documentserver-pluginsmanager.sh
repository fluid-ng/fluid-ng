#!/bin/bash
# zcs-ng : usr/bin/documentserver-pluginsmanager d'ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 dans amont.json), adapté comme zcsplus : chemins /opt/zimbra, propriétaire root (ZS-176, depuis zcsng4),
# pas de redémarrage systemd. Réservé à root (ZS-176 ; l'amont teste l'UID 101 de son utilisateur
# ds, que zcsplus avait laissé, et zcsng1 à 3 acceptaient aussi zimbra). Outil manuel : zcs-ng ne l'appelle pas à
# l'installation, alors que zcsplus y téléchargeait les plugins par défaut.

[ "$(id -u)" -eq 0 ] || { echo "Root privileges required" >&2; exit 1; }
umask 022

while [ "$1" != "" ]; do
	case $1 in

		-r | --restart )
			if [ "$2" != "" ]; then
				RESTART_CONDITION=$2
				shift
			fi
		;;

		-k | --k8s )
			if [ "$2" != "" ]; then
				K8S_CONTAINER=$2
				shift
			fi
		;;

		* ) args+=("$1");
	esac
	shift
done

DIR="/opt/zimbra/onlyoffice/documentserver"
export LD_LIBRARY_PATH="$DIR/server/FileConverter/bin"
PLUGIN_MANAGER="$DIR/server/tools/pluginsmanager"
PLUGIN_DIR="$DIR/sdkjs-plugins/"

"${PLUGIN_MANAGER}" --directory=\"${PLUGIN_DIR}\" "${args[@]}"

