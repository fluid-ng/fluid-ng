#!/bin/bash
# Test of zm-nginx-conf 0009 without VM: the access log keeps the path of /ng and /ngadmin without their query string,
# in the request and in the Referer, and logs every other request byte for byte as before.
#   outils/zm-nginx-conf/essais/journal-ng.sh <zm-nginx-conf> <debs> <work directory>
# <zm-nginx-conf> is a git tree of the series, 0009 its last commit. <debs> holds the zimbra-nginx package we ship
# (jammy) and the zimbra-*-lib packages its binary needs (cyrus-sasl, openssl, heimdal): the test runs our nginx, not
# Ubuntu's. The web server templates of the series are rendered by rendre.py, in front of a fake mailboxd; the http
# context gets the log block of nginx.conf.web.template as 0009 writes it (its maps, log_format and access_log), and,
# beside it, the log_format of 0008 under another name, to another file: each request is logged by both. MOTEUR:
# container (macOS, by default when present) or podman. IMAGE: a jammy image (fluid-ng-build:jammy-amd64).
set -uo pipefail
[ $# -eq 3 ] || { sed -n '2,10p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd)
Z=$(cd "$1" && pwd); P=$(cd "$2" && pwd); W=$(mkdir -p "$3" && cd "$3" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy-amd64}
WEB=conf/nginx/nginx.conf.web.template
[ "$(git -C "$Z" log -1 --format=%s)" = "Log /ng and /ngadmin without their query string" ] \
    || { echo "le dernier commit de $Z n'est pas zm-nginx-conf 0009"; exit 2; }
ls "$P"/zimbra-nginx_*_amd64.deb > /dev/null 2>&1 || { echo "$P: no zimbra-nginx package"; exit 2; }
ko=0
check() { if eval "$2"; then echo "PASS  $1"; else echo "DIFF  $1"; ko=1; fi; }

# --- In the tree ------------------------------------------------------------------------------------------------------
T=$(mktemp -d "$W/journal-ng.XXXX"); mkdir "$T/essai" "$T/out" "$T/essai/gabarits"
git -C "$Z" show "HEAD:$WEB" > "$T/web-0009"; git -C "$Z" show "HEAD~1:$WEB" > "$T/web-0008"
# The log block as 0009 writes it, from its comment to the access_log; that of 0008, from its comment.
awk '/^    # zcs-ng: the access log keeps/{on=1} on{print} on && /^    access_log /{exit}' "$T/web-0009" > "$T/bloc-0009"
awk '/^    # Enable Access logs for web traffic/{on=1} on{print} on && /^    access_log /{exit}' "$T/web-0008" > "$T/bloc-0008"
check "0009 touches only nginx.conf.web.template" '[ "$(git -C "$Z" diff --name-only HEAD~1 HEAD)" = "$WEB" ]'
check "a single log_format in the templates, that of nginx.conf.web.template" \
    '[ "$(git -C "$Z" grep -c log_format HEAD -- conf/nginx | sed "s/^HEAD://")" = "$WEB:1" ]'
check "the log_format of 0009 reads the two maps, and no longer \$request_uri or \$http_referer" \
    'f=$(sed -n "/log_format upstream/,/;\$/p" "$T/bloc-0009"); grep -qF "\$host\$zcsng_log_request_uri " <<< "$f" && grep -qF "\"\$zcsng_log_referer\"" <<< "$f" && ! grep -qE "\\\$(request_uri|http_referer)" <<< "$f"'
check "the block of 0009: two map, the log_format, the access_log, a single ProxyConfGen variable (web.logfile)" \
    '[ "$(grep -c "^    map " "$T/bloc-0009")" = 2 ] && [ "$(grep -o "\${[^}]*}" "$T/bloc-0009" | sort -u)" = "\${web.logfile}" ] && tail -n 1 "$T/bloc-0009" | grep -qxF "    access_log \${web.logfile} upstream;"'
awk '/^    # zcs-ng: the access log keeps/{s=1} !s{print} s && /^    access_log /{s=0}' "$T/web-0009" > "$T/reste-0009"
awk '/^    # Enable Access logs for web traffic/{s=1} !s{print} s && /^    access_log /{s=0}' "$T/web-0008" > "$T/reste-0008"
check "outside the block, 0009 changes nothing in the template" 'cmp -s "$T/reste-0009" "$T/reste-0008"'
sed 's#\${web.logfile}#/w/out/apres.log#' "$T/bloc-0009" > "$T/essai/journal-0009.conf"
sed -e 's#\${web.logfile}#/w/out/avant.log#' -e 's/log_format upstream /log_format avant_0009 /' \
    -e 's/ upstream;$/ avant_0009;/' "$T/bloc-0008" > "$T/essai/journal-0008.conf"

# --- In a container ---------------------------------------------------------------------------------------------------
git -C "$Z" archive HEAD conf/nginx | tar -xf - -C "$T/essai/gabarits" --strip-components=2
cp "$E/rendre.py" "$E/faux-mailboxd.py" "$E/journal-ng-conteneur.sh" "$T/essai/"
mkdir "$T/essai/debs"; cp "$P"/zimbra-*.deb "$T/essai/debs/"
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta -u root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/journal-ng-conteneur.sh
else
  podman run --rm --user root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/journal-ng-conteneur.sh
fi
rc=$?
echo "logs: $T/out"
[ $rc = 0 ] && [ $ko = 0 ]
