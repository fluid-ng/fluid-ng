#!/bin/bash
# Essay of zm-nginx-conf 0012 (the renaming), on a git tree of the series: every include of the old directory of the
# modules' routes is followed by the same include of the new one, and the client address is given under both names.
#   outils/zm-nginx-conf/essais/deux-repertoires.sh <zm-nginx-conf tree> [revision, default HEAD]
# Red on the series without 0012 (revision HEAD~1), green with it. Reads the tree with git, writes nothing.
set -u
Z=$(cd "${1:?arbre de zm-nginx-conf}" && pwd); REV=${2:-HEAD}
OLD=/etc/zcs-ng/nginx.d; NEW=/etc/fluid-ng/nginx.d
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
files=$(git -C "$Z" grep -l "include .*$OLD/" "$REV" -- conf/nginx | sed "s/^$REV://")
t "des includes de l'ancien répertoire dans les gabarits (8 attendus)" '[ "$(for f in $files; do git -C "$Z" show "$REV:$f" | grep -c "include .*$OLD/"; done | paste -sd+ - | bc)" = 8 ]'
for f in $files; do
    t "$(basename "$f") : chaque include ancien est suivi du neuf, même motif" \
      'git -C "$Z" show "$REV:$f" | python3 -I -c "
import re,sys
L=sys.stdin.read().split(chr(10))
for i,l in enumerate(L):
    m=re.match(r\"^(\s*include\s+)$OLD/(.*)\$\", l)
    if m and not (i+1<len(L) and L[i+1]==m.group(1)+\"$NEW/\"+m.group(2)): sys.exit(1)
"'
done
t "fluidng_client_addr défini une fois, comme zcsng_client_addr" '[ "$(git -C "$Z" show "$REV:conf/nginx/nginx.conf.web.template" | grep -c "^    map .* \$fluidng_client_addr {")" = 1 ]'
t "zcsng_client_addr toujours défini (les routes des modules d'avant)" '[ "$(git -C "$Z" show "$REV:conf/nginx/nginx.conf.web.template" | grep -c "^    map .* \$zcsng_client_addr {")" = 1 ]'
echo "deux-repertoires : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
