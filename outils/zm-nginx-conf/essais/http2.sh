#!/bin/bash
# Essay of zm-nginx-conf 0010 without VM: the web server blocks turn HTTP/2 on with "http2 on" (nginx 1.25.1 and
# later) instead of the http2 parameter of listen, which nginx 1.30 still takes but reports as deprecated.
#   outils/zm-nginx-conf/essais/http2.sh <zm-nginx-conf> <debs> <travail>
# <zm-nginx-conf> is a git tree of the series, 0010 in it. <debs> holds the zimbra-nginx package under test
# and the zimbra-*-lib packages its binary needs (cyrus-sasl, openssl, heimdal). The web server templates of the
# series are rendered by rendre.py (mail mode both) in front of a fake mailboxd, and served by our nginx over TLS.
# NGINX_VERSION: the version of the package (1.30.6 by default); with the 1.24 package, nginx -t must refuse the
# rendering: that is the coupling packages 0067 writes down. MOTEUR: container (macOS, by default when present) or
# podman. IMAGE: an image of the package's series with curl, openssl and python3
# (zcsng-build:jammy-amd64 by default).
set -uo pipefail
[ $# -eq 3 ] || { sed -n '2,11p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd)
Z=$(cd "$1" && pwd); P=$(cd "$2" && pwd); W=$(mkdir -p "$3" && cd "$3" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-zcsng-build:jammy-amd64}
NGINX_VERSION=${NGINX_VERSION:-1.30.6}
SUJET='Turn HTTP/2 on with "http2 on" instead of the listen parameter'
ls "$P"/zimbra-nginx_*_amd64.deb > /dev/null 2>&1 || { echo "$P : pas de paquet zimbra-nginx"; exit 2; }
ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; else echo "ÉCART     $1"; ko=1; fi; }

# --- In the tree ------------------------------------------------------------------------------------------------------
C=$(git -C "$Z" log --format='%H %s' | awk -v s="$SUJET" 'substr($0, 42) == s {print $1; exit}')
check "0010 est dans la série" '[ -n "$C" ]'
check "0010 ne touche que les deux gabarits HTTPS du web" \
    '[ "$(git -C "$Z" diff --name-only "$C~1" "$C" | tr "\n" " ")" = "conf/nginx/nginx.conf.web.https.default.template conf/nginx/nginx.conf.web.https.template " ]'
check "plus aucun listen avec http2 dans les gabarits" '! git -C "$Z" grep -q "listen.*http2" HEAD -- conf/nginx'
check "« http2 on; » une fois dans chacun des deux gabarits" \
    '[ "$(git -C "$Z" grep -c "^    http2  *on;$" HEAD -- conf/nginx | sed "s/^HEAD://" | tr "\n" " ")" = "conf/nginx/nginx.conf.web.https.default.template:1 conf/nginx/nginx.conf.web.https.template:1 " ]'

# --- In a container ---------------------------------------------------------------------------------------------------
T=$(mktemp -d "$W/http2.XXXX"); mkdir "$T/essai" "$T/out" "$T/essai/gabarits" "$T/essai/debs"
git -C "$Z" archive HEAD conf/nginx | tar -xf - -C "$T/essai/gabarits" --strip-components=2
cp "$E/rendre.py" "$E/faux-mailboxd.py" "$E/http2-conteneur.sh" "$T/essai/"
cp "$P"/zimbra-*.deb "$T/essai/debs/"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta --network none -u root --env NGINX_VERSION="$NGINX_VERSION" \
    --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" bash /w/essai/http2-conteneur.sh
else
  podman run --rm --network none --user root --env NGINX_VERSION="$NGINX_VERSION" \
    --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" bash /w/essai/http2-conteneur.sh
fi
rc=$?
echo "journaux : $T/out"
[ $rc = 0 ] && [ $ko = 0 ]
