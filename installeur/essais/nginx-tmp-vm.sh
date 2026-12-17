#!/bin/bash
# Essay of nginx_tmp_owner on a real server: Zimbra running, its proxy on 443, as root (a VM of the rehearsal line).
# What is checked, with the real nginx and the installer's own function:
#  - the three directories under data/tmp/nginx put to nobody:zimbra, as an « nginx -t » typed as root leaves them: a POST of
#    2 MB through the proxy fails (HTTP 500, and « open() … failed (13: Permission denied) » in nginx's log) ;
#  - nginx_tmp_owner run (the installer's text, read from the script): the three directories are zimbra:zimbra, the same POST
#    no longer fails that way (no 500 from nginx, no new « Permission denied » line) ;
#  - the owners of before are put back at the end.
# Run as root, on the server, from the tree that holds the installer:
#   bash installeur/essais/nginx-tmp-vm.sh               (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/nginx-tmp-vm.sh      (the red run, on the base: the function is missing)
# One line per check, « ok … » or « ÉCHEC … », then « nginx-tmp-vm : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
[ "$(id -u)" = 0 ] || { echo "ÉCHEC must be run as root, sur un serveur Zimbra"; exit 1; }
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
Z=/opt/zimbra; D=$Z/data/tmp/nginx; LOG=$Z/log/nginx.log
[ -d "$D/client" ] && [ -f "$LOG" ] || { echo "ÉCHEC $D ou $LOG absent : pas un serveur Zimbra avec son proxy"; exit 1; }
T=$(mktemp -d)
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
before=$(stat -c '%U:%G' "$D/client" "$D/proxy" "$D/fastcgi" | tr '\n' ' ')
back() { local s i=0 o; for o in $before; do s=$(echo client proxy fastcgi | cut -d' ' -f$((i + 1))); chown -R "$o" "$D/$s"; i=$((i + 1)); done; rm -rf "${T:?}"; }
trap back EXIT
head -c 2097152 /dev/urandom | base64 -w0 > "$T/gros"
# post: one 2 MB POST through the proxy; the code, and the « Permission denied » lines it added to nginx's log
post() {
    local a b; a=$(grep -c 'Permission denied' "$LOG")
    code=$(curl -sk --max-time 60 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
        --data-binary @"$T/gros" https://127.0.0.1/service/soap/NoOpRequest)
    sleep 1; b=$(grep -c 'Permission denied' "$LOG"); denied=$((b - a))
}
chown -R nobody:zimbra "$D/client" "$D/proxy" "$D/fastcgi"
post
if [ "$code" = 500 ] && [ "$denied" -ge 1 ]; then ok "à nobody:zimbra : le POST de 2 Mo par le proxy tombe en 500, $denied ligne(s) « Permission denied » au journal"
else nok "à nobody:zimbra : attendu 500 et « Permission denied », vu HTTP $code et $denied ligne(s)"; fi
if ( source "$T/fonctions.sh" 2> /dev/null; ZIMBRA=$Z; say() { echo "dit : $*"; }; declare -F nginx_tmp_owner > /dev/null || exit 9; nginx_tmp_owner ); then
    ok "nginx_tmp_owner de l'installeur : lancée, code 0"
else nok "nginx_tmp_owner : absente ou en échec (code $?)"; fi
now=$(stat -c '%U:%G' "$D/client" "$D/proxy" "$D/fastcgi" | tr '\n' ' ')
[ "$now" = "zimbra:zimbra zimbra:zimbra zimbra:zimbra " ] && ok "les trois dossiers sont à zimbra:zimbra" || nok "les trois dossiers : $now"
post
# the answer may still be an error (the body is not a SOAP request, Zimbra says so): what must be gone is nginx's own failure
# on its temporary directory, the line « Permission denied » in its log
if [ "$denied" = 0 ]; then ok "après : le même POST n'échoue plus sur le dossier temporaire (HTTP $code de Zimbra, aucune ligne « Permission denied »)"
else nok "après : HTTP $code, $denied ligne(s) « Permission denied »"; fi
echo "nginx-tmp-vm : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
