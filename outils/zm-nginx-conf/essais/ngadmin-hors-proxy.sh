#!/bin/bash
# Test of zm-nginx-conf 0008 without VM: the console path (/ngadmin/, /ngadmin) stops at the proxy on ports 80 and
# 443, and never reaches mailboxd with the cookies of the console.
#   outils/zm-nginx-conf/essais/ngadmin-hors-proxy.sh <zm-nginx-conf> <work directory>
# <zm-nginx-conf> is a git tree of the series (preparer-sources.sh's fluid-ng/<version>, or the series applied with git
# am on the base tag); 0008 is found by its subject, later patches leave its server templates as they are. The web
# server templates of three variants (the base tag, the series without 0008, the series up to 0008) are rendered by
# rendre.py and served by stock nginx in front of a fake mailboxd, in a throwaway noble container. MOTEUR: container
# (macOS, by default when present) or podman. IMAGE: a noble image (fluid-ng-build:noble-amd64).
set -uo pipefail
[ $# -eq 2 ] || { sed -n '2,9p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); R=$(cd "$E/../../.." && pwd)
Z=$(cd "$1" && pwd); W=$(mkdir -p "$2" && cd "$2" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:noble-amd64}
B=$(cat "$R/sources/zm-nginx-conf/10.1.21/base")
N=conf/nginx/nginx.conf.web
STOP='location ^~ /ngadmin/ { return 404; }'
FOUR="$N.http.default.template $N.http.template $N.https.default.template $N.https.template"
C=$(git -C "$Z" log --format='%H %s' | awk '{h=$1; sub(/^[^ ]+ /, "")} $0 == "Stop the console path at the proxy on ports 80 and 443" {print h; exit}')
[ -n "$C" ] || { echo "$Z : pas de zm-nginx-conf 0008"; exit 2; }
git -C "$Z" rev-parse -q --verify "$B^{commit}" > /dev/null || { echo "zm-nginx-conf : pas de tag $B dans $Z"; exit 2; }
ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; else echo "ÉCART     $1"; ko=1; fi; }

# --- In the tree ------------------------------------------------------------------------------------------------------
check "0008 ne touche que les quatre gabarits des ports 80 et 443" \
    '[ "$(git -C "$Z" diff --name-only "$C~1" "$C" | sort | tr "\n" " ")" = "$(echo $FOUR | tr " " "\n" | sort | tr "\n" " ")" ]'
for f in $FOUR; do
    check "$(basename "$f") : les deux arrêts, une fois chacun" \
        '[ "$(git -C "$Z" show "$C:$f" | grep -cF "$STOP")" = 1 ] && [ "$(git -C "$Z" show "$C:$f" | grep -cF "location = /ngadmin { return 404; }")" = 1 ]'
done
check "gabarits du port d'administration : inchangés par 0008, sans /ngadmin" \
    'git -C "$Z" diff --quiet "$C~1" "$C" -- "$N.admin.default.template" "$N.admin.template" && ! git -C "$Z" grep -q ngadmin "$C" -- "$N.admin.default.template" "$N.admin.template"'
check "port du certificat client (sso) : aucun proxy_pass, location / en 403, inchangés par 0008" \
    '(for f in "$N.sso.default.template" "$N.sso.template"; do git -C "$Z" show "$C:$f" | grep -q proxy_pass && exit 1; git -C "$Z" show "$C:$f" | grep -A1 "^    location / {" | grep -q "return 403;" || exit 1; done) && git -C "$Z" diff --quiet "$C~1" "$C" -- "$N.sso.default.template" "$N.sso.template"'
check "includes OnlyOffice, Docs et Chat, rendus vides par l'essai : aucun /ngadmin" \
    '! git -C "$Z" grep -q ngadmin "$C" -- conf/nginx/nginx.conf.onlyoffice.common.template conf/nginx/nginx.conf.docs.common.template conf/nginx/nginx.conf.chat.common.template'

# --- In a container ---------------------------------------------------------------------------------------------------
T=$(mktemp -d "$W/ngadmin.XXXX"); mkdir "$T/essai" "$T/out"
for v in tag 0007 0008; do
    case $v in tag) rev=$B ;; 0007) rev=$C~1 ;; 0008) rev=$C ;; esac
    mkdir "$T/essai/gabarits-$v"
    git -C "$Z" archive "$rev" conf/nginx | tar -xf - -C "$T/essai/gabarits-$v" --strip-components=2
done
cp "$E/rendre.py" "$E/faux-mailboxd.py" "$E/ngadmin-hors-proxy-conteneur.sh" "$T/essai/"
cp "$R/paquets/fluid-ng-admin/racine/usr/lib/fluid-ng-admin/fluid-ng-admin.admin.conf" "$T/essai/"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta -u root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/ngadmin-hors-proxy-conteneur.sh
else
  podman run --rm --user root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/ngadmin-hors-proxy-conteneur.sh
fi
rc=$?
echo "logs: $T/out"
[ $rc = 0 ] && [ $ko = 0 ]
