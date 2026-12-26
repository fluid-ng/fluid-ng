#!/bin/bash
# Tests of the nginx include directory and the installer's files in it (D.1, step S5b of the renaming): the choice of the
# generation by what zimbra-proxy provides, and nginx_old_files_drop, of fluid-ng-installer, the text read from the script
# itself (all before its dispatch), with fakes. What is checked:
#  - the proxy of before the renaming (no capability): the old directory, the old names (zcs-ng-installer.trusted-proxies,
#    zcs-ng-console.{global,admin}.conf), nothing removed;
#  - the proxy of the renaming (it provides fluid-ng-nginx-d): the new directory, fluid-ng-… names; the three files of before
#    are removed from the old directory (a bound defined twice is nginx's error), said, and the proxy owed a reload;
#  - nothing to remove: nothing said, no reload owed.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/nginx-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/nginx-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « nginx-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }
gen() { # gen <Provides of zimbra-proxy>: the variables the installer settles, in a subshell
    ( dpkg-query() { printf '%s\n' "$PROVIDES"; }
      PROVIDES=$1; source "$T/fonctions.sh" 2> /dev/null
      echo "NGINX_D=$NGINX_D PREFIX=${NGINX_PREFIX:-} TRUSTED=${TRUSTED_CONF##*/} GLOBAL=${CONSOLE_LIMIT_GLOBAL##*/} ADMIN=${CONSOLE_LIMIT_ADMIN##*/}"
      CONSOLE_TCP=9071 CONSOLE_RATE=10 CONSOLE_BURST=300 CONSOLE_CONN=100 OPEN_CONSOLE=ngadmin ADMIN_NETWORKS=192.0.2.0/24
      console_limit_global | grep -v '^#'; console_limit_admin | grep -v '^#' )
}

echo "== 1. le proxy d'avant le renommage"
out=$(gen "")
vrai "répertoire et noms d'avant" bash -c "grep -q 'NGINX_D=/etc/zcs-ng/nginx.d' <<<\"\$1\" && grep -q 'TRUSTED=zcs-ng-installer.trusted-proxies' <<<\"\$1\" && grep -q 'GLOBAL=zcs-ng-console.global.conf' <<<\"\$1\" && grep -q 'ADMIN=zcs-ng-console.admin.conf' <<<\"\$1\"" _ "$out"
vrai "le proxy d'avant : les fichiers de la console gardent \$zcsng_client_addr (la seule variable qu'il définit), zones neuves" bash -c "grep -q 'limit_req_zone \$zcsng_client_addr zone=fluidng_admin:' <<<\"\$1\" && grep -q 'geo \$zcsng_client_addr \$fluidng_admin_net' <<<\"\$1\" && grep -q 'limit_conn fluidng_admin_conn 100' <<<\"\$1\" && grep -q 'if (\$fluidng_classic_block)' <<<\"\$1\" && ! grep -q 'zcsng_admin\\|zcsng_classic' <<<\"\$1\"" _ "$out"
out=$(gen "zimbra-proxy-libs, autre-chose")
vrai "une autre capacité : la même chose" grep -q 'NGINX_D=/etc/zcs-ng/nginx.d' <<<"$out"

echo "== 2. le proxy du renommage (fluid-ng-nginx-d)"
out=$(gen "fluid-ng-nginx-d")
vrai "répertoire et noms neufs" bash -c "grep -q 'NGINX_D=/etc/fluid-ng/nginx.d' <<<\"\$1\" && grep -q 'TRUSTED=fluid-ng-installer.trusted-proxies' <<<\"\$1\" && grep -q 'GLOBAL=fluid-ng-console.global.conf' <<<\"\$1\" && grep -q 'ADMIN=fluid-ng-console.admin.conf' <<<\"\$1\"" _ "$out"
vrai "le proxy du renommage : les fichiers de la console emploient \$fluidng_client_addr, plus aucun zcsng_" bash -c "grep -q 'limit_req_zone \$fluidng_client_addr zone=fluidng_admin:' <<<\"\$1\" && grep -q 'geo \$fluidng_client_addr \$fluidng_admin_net' <<<\"\$1\" && ! grep -q 'zcsng_' <<<\"\$1\"" _ "$out"
out=$(gen "autre, fluid-ng-nginx-d, encore")
vrai "parmi d'autres capacités : reconnue" grep -q 'NGINX_D=/etc/fluid-ng/nginx.d' <<<"$out"

echo "== 2b. le proxy change dans le processus (l'archive l'installe après le départ de l'installeur)"
( dpkg-query() { printf '%s\n' "$PROVIDES"; }
  PROVIDES=""; source "$T/fonctions.sh" 2> /dev/null
  a="$NGINX_D"
  PROVIDES="fluid-ng-nginx-d"; module_generation_refresh
  echo "AVANT=$a APRES=$NGINX_D TRUSTED=${TRUSTED_CONF##*/} GLOBAL=${CONSOLE_LIMIT_GLOBAL%/*}/${CONSOLE_LIMIT_GLOBAL##*/} ROUTE=${FRONT_ROUTE%/*}" ) > "$T/refresh" 2>&1
vrai "avant : l'ancien répertoire ; après le renouvellement : le neuf, avec ses fichiers et la route du webmail" bash -c "grep -q 'AVANT=/etc/zcs-ng/nginx.d APRES=/etc/fluid-ng/nginx.d' '$T/refresh' && grep -q 'TRUSTED=fluid-ng-installer.trusted-proxies' '$T/refresh' && grep -q 'GLOBAL=/etc/fluid-ng/nginx.d/fluid-ng-console.global.conf' '$T/refresh' && grep -q 'ROUTE=/etc/fluid-ng/nginx.d' '$T/refresh'"

echo "== 2c. configure recalcule la génération avant tout, sur chaque route (une installation neuve : le proxy vient de l'archive)"
n=$(grep -n '^configure() {$' "$INST" | cut -d: -f1)
sed -n "$((n + 1)),\$p" "$INST" | grep -v '^[[:space:]]*#' | sed -n '1,3p' > "$T/debut-configure"
vrai "configure commence par installed, la suspension réparée, puis module_generation_refresh" bash -c "sed -n 1p '$T/debut-configure' | grep -q '^[[:space:]]*installed ||' && sed -n 2p '$T/debut-configure' | grep -qx '[[:space:]]*suspension_repair' && sed -n 3p '$T/debut-configure' | grep -qx '[[:space:]]*module_generation_refresh'"

echo "== 3. les anciens fichiers"
declare -F nginx_old_files_drop > /dev/null || nginx_old_files_drop() { return 9; }
# shellcheck disable=SC1091
source "$T/fonctions.sh" 2> /dev/null
LOG=$T/installeur.log; : > "$LOG"
O=$T/ancien; N=$T/neuf; mkdir -p "$O" "$N"
NGINX_D_OLD=$O; NGINX_D=$N
lay() { rm -f "$O"/* "$N"/*; for f in zcs-ng-installer.trusted-proxies zcs-ng-console.global.conf zcs-ng-console.admin.conf; do echo x > "$O/$f"; done; echo y > "$O/zcs-ng-front.https.conf"; }
lay; nginx_old_files_drop > "$T/out" 2>&1; rc=$?
vrai "le proxy du renommage : les trois fichiers de l'installeur ôtés, code 0 (un rechargement est dû)" bash -c "[ $rc = 0 ] && [ -z \"\$(ls '$O' | grep -v zcs-ng-front.https.conf)\" ]"
vrai "la route d'un module n'est pas à lui : gardée" test -e "$O/zcs-ng-front.https.conf"
vrai "dit" grep -q "the installer's files" "$T/out"
nginx_old_files_drop > "$T/out" 2>&1; rc=$?
vrai "rien à ôter : code 1, rien dit" bash -c "[ $rc = 1 ] && [ ! -s '$T/out' ]"
lay; NGINX_D=$O
nginx_old_files_drop > "$T/out" 2>&1; rc=$?
vrai "le proxy d'avant (même répertoire) : rien ôté, code 1" bash -c "[ $rc = 1 ] && [ -e '$O/zcs-ng-installer.trusted-proxies' ]"

echo "== 5. les dossiers temporaires de nginx rendus à zimbra:zimbra"
# own <client> <proxy> <fastcgi>: nginx_tmp_owner on three directories whose owner is given (« - »: absent), stat and chown faked;
# the chown calls in $T/chown, what is said in $T/dit
own() {
    local z=$T/z-$RANDOM; mkdir -p "$z/data/tmp/nginx"; : > "$T/chown"; : > "$T/dit"
    local s i=0; for s in client proxy fastcgi; do i=$((i + 1)); [ "${!i}" = - ] || { mkdir -p "$z/data/tmp/nginx/$s"; echo "${!i}" > "$z/own-$s"; }; done
    ( source "$T/fonctions.sh" 2> /dev/null
      ZIMBRA=$z
      say() { echo "$*" >> "$T/dit"; }
      stat() { cat "$ZIMBRA/own-${3##*/}"; }
      chown() { echo "chown $*" >> "$T/chown"; echo zimbra:zimbra > "$ZIMBRA/own-${3##*/}"; }
      nginx_tmp_owner; echo "rc=$?" >> "$T/dit" )
}
own nobody:zimbra nobody:zimbra nobody:zimbra
vrai "les trois à nobody:zimbra : rendus à zimbra:zimbra, chacun" bash -c "[ \"\$(wc -l < '$T/chown')\" = 3 ] && grep -q 'chown -R zimbra:zimbra .*/client\$' '$T/chown' && grep -q 'chown -R zimbra:zimbra .*/proxy\$' '$T/chown' && grep -q 'chown -R zimbra:zimbra .*/fastcgi\$' '$T/chown'"
vrai "dit une fois, avec le propriétaire d'avant" bash -c "[ \"\$(grep -c 'temporary directories given back to zimbra:zimbra: client (nobody:zimbra) proxy (nobody:zimbra) fastcgi (nobody:zimbra)' '$T/dit')\" = 1 ] && grep -q '^rc=0\$' '$T/dit'"
own zimbra:zimbra zimbra:zimbra zimbra:zimbra
vrai "déjà à zimbra:zimbra : rien changé, rien dit" bash -c "[ ! -s '$T/chown' ] && [ \"\$(cat '$T/dit')\" = rc=0 ]"
own zimbra:zimbra nobody:zimbra -
vrai "un seul à rendre, un dossier absent : le seul rendu, l'absent laissé" bash -c "[ \"\$(wc -l < '$T/chown')\" = 1 ] && grep -q '/proxy\$' '$T/chown' && grep -q 'proxy (nobody:zimbra)' '$T/dit' && ! grep -q 'fastcgi' '$T/dit'"
( source "$T/fonctions.sh" 2> /dev/null; ZIMBRA=$T/pas-de-zimbra; say() { echo "$*" >> "$T/dit2"; }; nginx_tmp_owner; echo "rc=$?" > "$T/rc2" )
vrai "pas de dossier data/tmp/nginx : rien, code 0" bash -c "[ \"\$(cat '$T/rc2')\" = rc=0 ] && [ ! -e '$T/dit2' ]"
vrai "configure l'appelle, avant le rechargement du proxy" bash -c 'awk "/^configure\\(\\)/ {f=1} f && /^    nginx_tmp_owner\$/ {a=NR} f && /if \\[ \\\$reload_proxy = 1 \\]/ {b=NR} END {exit !(a && b && a + 1 == b)}" "$1"' _ "$INST"
vrai "nginx -t reste sous zimbra dans l'installeur (jamais en root)" bash -c "! grep -n 'nginx -t' '$INST' | grep -v 'as_zimbra\\|say \\|^[0-9]*: *#\\|^[0-9]*:.*# ' | grep -q ."

echo "nginx-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
