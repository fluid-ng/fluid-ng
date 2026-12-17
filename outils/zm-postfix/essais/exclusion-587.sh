#!/bin/bash
# Essay of zm-postfix 0002 (the renaming's GA), on a git tree of the series: the services 465 (smtps) and submission
# (587) of conf/postfix/master.cf.in exclude aNULL, ARIA and CAMELLIA on the service itself (a reload of Postfix writes
# master.cf again from this file); the service of port 25 (smtpd) does not.
#   outils/zm-postfix/essais/exclusion-587.sh <zm-postfix tree> [revision, default HEAD]
# Red on the series without 0002 (HEAD~1), green with it. Reads the tree with git, writes nothing.
set -u
Z=$(cd "${1:?arbre de zm-postfix}" && pwd); REV=${2:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
git -C "$Z" show "$REV:conf/postfix/master.cf.in" > "$T/m" 2> /dev/null
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
# the lines of one service: from its first column-0 name to the next one
svc() { awk -v s="$1" '/^[a-z0-9]/ { on = ($1 == s) } on' "$T/m"; }
L='-o smtpd_tls_exclude_ciphers=aNULL:ARIA:CAMELLIA'
t "smtps (465) : l'exclusion sur le service" '[ "$(svc 465 | grep -cF -- "$L")" = 1 ]'
t "submission (587) : l'exclusion sur le service" '[ "$(svc submission | grep -cF -- "$L")" = 1 ]'
t "smtpd (25) : pas d'exclusion sur le service" '[ "$(svc smtpd | grep -c smtpd_tls_exclude_ciphers)" = 0 ]'
t "une seule ligne de ce réglage par service, nulle part ailleurs" '[ "$(grep -c smtpd_tls_exclude_ciphers "$T/m")" = 2 ]'
echo "exclusion-587 : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
