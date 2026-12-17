#!/bin/bash
# In the CI of fluid-ng/ga: the guard of the old name (essais/nom.py), over the whole tree, then over the modules that have
# no ci.sh of their own (fluid-ng-office, fluid-ng-office-ds), which the whole pass must cover.
#   bash essais/garde-nom.sh            counts: the report, code 0 while the integration goes on
#   bash essais/garde-nom.sh --bloque   blocks: any occurrence outside the list is a failure (the GA of the renaming)
set -u
R=$(cd "$(dirname "$0")/.." && pwd)
cd "$R" || exit 2
mode=${1:-}
case $mode in ""|--bloque) ;; *) echo "usage : garde-nom.sh [--bloque]"; exit 2 ;; esac
echo "== le dépôt entier"
T=$(mktemp); python3 -I essais/nom.py > "$T" 2>&1; rc=$?
tail -12 "$T"; rm -f "$T"
echo "== les modules sans ci.sh : fluid-ng-office, fluid-ng-office-ds"
python3 -I essais/nom.py --limite 'paquets/fluid-ng-office/*' --limite 'paquets/fluid-ng-office-ds/*' 2>&1 | tail -3; rco=${PIPESTATUS[0]}
if [ "$mode" = --bloque ]; then exit $(( rc != 0 || rco != 0 )); fi
echo "(compte seulement : le code est 0 ; --bloque pour la GA de renommage)"
exit 0
