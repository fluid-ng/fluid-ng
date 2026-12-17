#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Test of fluid-ng-migrer's etat_aller and etat_retour, read from the script itself, in a temporary directory:
# what the way there and the way back say of an old path and its new name, in every state they can be in. The case of a purge: after a purge of the
# new package, the old name is still the link the migrer made, to a new name that is gone; it is "fait" (the new
# package makes the new name again, and the link is whole once more), not a conflict that stops the installation; the way
# back follows the same rule.
#   bash paquets/fluid-ng-migrer/essai-etat-aller.sh            (the script next to it)
#   MIG=<another fluid-ng-migrer> bash paquets/fluid-ng-migrer/essai-etat-aller.sh     (the red run, on the base)
# One line per check, "ok …" or "FAIL …", then "essai-etat-aller: N ok, M FAIL"; code 0 only without FAIL.
set -u
R=$(cd "$(dirname "$0")" && pwd)
MIG=${MIG:-$R/racine/usr/lib/fluid-ng/fluid-ng-migrer}
SH=${SH:-sh}
[ -f "$MIG" ] || { echo "FAIL $MIG missing"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
for f in etat_aller etat_retour; do
  awk -v f="$f" '$0 ~ "^" f "\\(\\) \\{" { p = 1 } p { print } p && /^\}/ { exit }' "$MIG" >> "$T/f.sh"
  grep -q "^$f()" "$T/f.sh" || { echo "FAIL $f() not found in $MIG"; exit 1; }
done
nb=0; ko=0
# t <expected state> <description> <setup commands, run in a fresh directory where the old path is ./vieux and the new ./neuf>
# (the way there), r the same for the way back.
t() { sens aller "$@"; }
r() { sens retour "$@"; }
sens() {
  local fn=etat_$1 want=$2 m="$1: $3" d got
  d=$(mktemp -d -p "$T")
  ( cd "$d" && eval "$4" )
  got=$(cd "$d" && "$SH" -c '. "$1"; "$2" vieux neuf; echo "$ETAT"' sh "$T/f.sh" "$fn" 2>&1)
  nb=$((nb + 1))
  if [ "$got" = "$want" ]; then echo "ok    $m"; else ko=$((ko + 1)); echo "FAIL  $m (read \"$got\", expected \"$want\")"; fi
}
t absent "neither the old name nor the new one" ':'
t fait "the old name is gone, the new one is there" 'mkdir neuf'
t deplacer "the old directory alone: to move" 'mkdir vieux'
t remplacer "the old directory, the new one empty: to replace" 'mkdir vieux neuf'
t conflit "the old directory, the new one not empty: nothing is overwritten" 'mkdir vieux neuf; echo x > neuf/x'
t conflit "the new one is a link" 'mkdir vieux; ln -s autre neuf'
t fait "the old name is a link to the new one, which is there" 'mkdir neuf; ln -s neuf vieux'
t fait "the old name is a link to the new one, gone (purge): fait" 'ln -s neuf vieux'
t conflit "the old name is a link to another name" 'mkdir neuf autre; ln -s autre vieux'
t conflit "the old name is a link to another name, the new one gone" 'ln -s autre vieux'
# The way back: etat_retour, with the same states.
r absent "neither the old name nor the new one" ':'
r fait "the old name is there, the new one is gone" 'mkdir vieux'
r conflit "both exist" 'mkdir vieux neuf'
r revenir "the old name is gone, the new one is there" 'mkdir neuf'
r conflit "the new one is a link" 'mkdir vieux; ln -s autre neuf'
r revenir "the old name is a link to the new one, which is there" 'mkdir neuf; ln -s neuf vieux'
r fait "the old name is a link to the new one, gone (purge): fait" 'ln -s neuf vieux'
r conflit "the old name is a link to another name" 'mkdir neuf autre; ln -s autre vieux'
r conflit "the old name is a link to another name, the new one gone" 'ln -s autre vieux'
echo "essai-etat-aller: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
