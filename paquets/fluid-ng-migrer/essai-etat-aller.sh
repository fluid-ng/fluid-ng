#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essay of fluid-ng-migrer's etat_aller and etat_retour, read from the script itself, in a temporary directory:
# what the way there and the way back say of an old path and its new name, in every state they can be in. The case of a purge: after a purge of the
# new package, the old name is still the link the migrer made, to a new name that is gone; it is « fait » (the new
# package makes the new name again, and the link is whole once more), not a conflict that stops the installation; the way
# back follows the same rule.
#   bash paquets/fluid-ng-migrer/essai-etat-aller.sh            (the script next to it)
#   MIG=<another fluid-ng-migrer> bash paquets/fluid-ng-migrer/essai-etat-aller.sh     (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « essai-etat-aller : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")" && pwd)
MIG=${MIG:-$R/racine/usr/lib/fluid-ng/fluid-ng-migrer}
SH=${SH:-sh}
[ -f "$MIG" ] || { echo "ÉCHEC $MIG absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
for f in etat_aller etat_retour; do
  awk -v f="$f" '$0 ~ "^" f "\\(\\) \\{" { p = 1 } p { print } p && /^\}/ { exit }' "$MIG" >> "$T/f.sh"
  grep -q "^$f()" "$T/f.sh" || { echo "ÉCHEC $f() introuvable dans $MIG"; exit 1; }
done
nb=0; ko=0
# t <expected state> <description> <setup commands, run in a fresh directory where the old path is ./vieux and the new ./neuf>
# (the way there), r the same for the way back.
t() { sens aller "$@"; }
r() { sens retour "$@"; }
sens() {
  local fn=etat_$1 want=$2 m="$1 : $3" d got
  d=$(mktemp -d -p "$T")
  ( cd "$d" && eval "$4" )
  got=$(cd "$d" && "$SH" -c '. "$1"; "$2" vieux neuf; echo "$ETAT"' sh "$T/f.sh" "$fn" 2>&1)
  nb=$((nb + 1))
  if [ "$got" = "$want" ]; then echo "ok    $m"; else ko=$((ko + 1)); echo "ÉCHEC $m (lu « $got », attendu « $want »)"; fi
}
t absent "ni l'ancien nom ni le neuf" ':'
t fait "l'ancien nom n'existe plus, le neuf est là" 'mkdir neuf'
t deplacer "l'ancien répertoire seul : à déplacer" 'mkdir vieux'
t remplacer "l'ancien répertoire, le neuf vide : à remplacer" 'mkdir vieux neuf'
t conflit "l'ancien répertoire, le neuf n'est pas vide : rien n'est écrasé" 'mkdir vieux neuf; echo x > neuf/x'
t conflit "le neuf est un lien" 'mkdir vieux; ln -s autre neuf'
t fait "l'ancien nom est un lien vers le neuf, qui est là" 'mkdir neuf; ln -s neuf vieux'
t fait "l'ancien nom est un lien vers le neuf, disparu (purge) : fait" 'ln -s neuf vieux'
t conflit "l'ancien nom est un lien vers un autre nom" 'mkdir neuf autre; ln -s autre vieux'
t conflit "l'ancien nom est un lien vers un autre nom, le neuf disparu" 'ln -s autre vieux'
# The way back: etat_retour, with the same states.
r absent "ni l'ancien nom ni le neuf" ':'
r fait "l'ancien nom est là, le neuf n'existe plus" 'mkdir vieux'
r conflit "les deux existent" 'mkdir vieux neuf'
r revenir "l'ancien nom n'existe plus, le neuf est là" 'mkdir neuf'
r conflit "le neuf est un lien" 'mkdir vieux; ln -s autre neuf'
r revenir "l'ancien nom est un lien vers le neuf, qui est là" 'mkdir neuf; ln -s neuf vieux'
r fait "l'ancien nom est un lien vers le neuf, disparu (purge) : fait" 'ln -s neuf vieux'
r conflit "l'ancien nom est un lien vers un autre nom" 'mkdir neuf autre; ln -s autre vieux'
r conflit "l'ancien nom est un lien vers un autre nom, le neuf disparu" 'ln -s autre vieux'
echo "essai-etat-aller : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
