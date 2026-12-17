#!/bin/sh
# zcs-ng : usr/bin/documentserver-flush-cache d'ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 dans amont.json), adapté comme zcsplus : chemins /opt/zimbra, propriétaire root (ZS-176, depuis zcsng4),
# ni nginx système ni rechargement. Comme chez zcsplus, {{HASH_POSTFIX}} n'est pas substitué dans
# api.js : on garde le comportement du paquet zcsplus 9.4.0.129.
# Les options -h/--hash et -r/--restart restent acceptées et sont sans effet.

[ "$(id -u)" -eq 0 ] || { echo "Root privileges required" >&2; exit 1; }
umask 022

while [ "$1" != "" ]; do
	case $1 in

		-h | --hash )
			if [ "$2" != "" ]; then
				shift
			fi
		;;

                -r | --restart )
                        if [ "$2" != "" ]; then
                                shift
                        fi
                ;;

	esac
	shift
done

API_PATH="/opt/zimbra/onlyoffice/documentserver/web-apps/apps/api/documents/api.js"
cp -f ${API_PATH}.tpl ${API_PATH}
rm -f ${API_PATH}.gz
