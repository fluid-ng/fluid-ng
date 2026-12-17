#!/bin/bash
# nginx 1.30 bench without VM: our zimbra-nginx in a throwaway jammy container, without network, in front of fake
# backends (dans-banc.sh, faux-backend.py).
#   outils/nginx/essais/banc.sh <debs> <work directory> [correctif|temoin]
# <debs> holds the zimbra-nginx package under test and the zimbra-*-lib packages its binary needs (openssl,
# cyrus-sasl, heimdal). temoin: a package built without nginx_upstream_keepalive_async_init.patch, which must fail
# the route lookup with a 500. MOTEUR: container (macOS, by default when present) or podman. IMAGE: an image of the
# package's series with curl and python3 (fluid-ng-build:jammy-amd64 by default). PAQUETS: the paquets/ directory
# holding the nginx snippets of fluid-ng-office and fluid-ng-front (this tree's by default). VERSION: the nginx version
# expected (1.30.6 by default). ZMNC (required): a git tree of zm-nginx-conf with the series applied; the bench takes
# the login block of its nginx.conf.web.template.
set -uo pipefail
[ $# -ge 2 ] || { sed -n '2,12p' "$0" | sed 's/^# *//'; exit 2; }
[ -r "${ZMNC:-}/conf/nginx/nginx.conf.web.template" ] \
  || { echo "ZMNC: a zm-nginx-conf tree with the series (conf/nginx/nginx.conf.web.template)"; exit 2; }
E=$(cd "$(dirname "$0")" && pwd)
P=$(cd "$1" && pwd); W=$(mkdir -p "$2" && cd "$2" && pwd)
ATTENDU=${3:-correctif}
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy-amd64}
ls "$P"/zimbra-nginx_*_amd64.deb > /dev/null 2>&1 || { echo "$P: no zimbra-nginx package"; exit 2; }
T=$(mktemp -d "$W/banc.XXXX"); mkdir "$T/banc" "$T/out" "$T/banc/debs"
cp "$E/dans-banc.sh" "$E/faux-backend.py" "$ZMNC/conf/nginx/nginx.conf.web.template" "$T/banc/"
cp "$P"/zimbra-*.deb "$T/banc/debs/"
PAQUETS=${PAQUETS:-$E/../../../paquets}
cp "$PAQUETS/fluid-ng-office/racine/usr/lib/fluid-ng-office/fluid-ng-office.https.conf.in" \
   "$PAQUETS/fluid-ng-front/racine/usr/lib/fluid-ng-front/fluid-ng-front.https.conf.in" "$T/banc/" || exit 2
echo "work directory: $T"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta --network none -u root --env ATTENDU="$ATTENDU" --env VERSION="${VERSION:-1.30.6}" \
    --volume "$T/banc:/w/banc:ro" --volume "$T/out:/w/out" "$IMAGE" bash /w/banc/dans-banc.sh
else
  podman run --rm --arch amd64 --network none -u root --env ATTENDU="$ATTENDU" --env VERSION="${VERSION:-1.30.6}" \
    -v "$T/banc:/w/banc:ro" -v "$T/out:/w/out" "$IMAGE" bash /w/banc/dans-banc.sh
fi
rc=$?
echo "code $rc"
exit $rc
