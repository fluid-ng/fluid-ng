#!/bin/bash
# fluid-ng: usr/bin/documentserver-pluginsmanager from ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 in amont.json), adapted as zcsplus did: /opt/zimbra paths, root owner (ZS-176, since zcsng4),
# no systemd restart. Root only (ZS-176; upstream checks UID 101, that of its user
# ds, which zcsplus had kept, and zcsng1 to 3 also accepted zimbra). Manual tool: fluid-ng does not call it at
# installation, whereas zcsplus downloaded the default plugins with it then.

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

