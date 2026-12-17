#!/bin/sh
# fluid-ng: usr/bin/documentserver-flush-cache from ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 in amont.json), adapted as zcsplus did: /opt/zimbra paths, root owner (ZS-176, since zcsng4),
# no system nginx and no reload. As in zcsplus, {{HASH_POSTFIX}} is not substituted in
# api.js: we keep the behavior of the zcsplus 9.4.0.129 package.
# The -h/--hash and -r/--restart options are still accepted and have no effect.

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
