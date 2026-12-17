#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essay of fluid-ng-migrer's « dans » (the installer's own units, which global does not stop), read from the script itself:
# the unit full-upgrade runs in, zcs-ng-full-upgrade-<date>-<time>.service, is the installer's (the first rehearsal of the
# GA 134 on the copy had it stopped by global: SIGTERM to its main process); a module's unit is not.
#   bash paquets/fluid-ng-migrer/essai-dans.sh            (the script next to it)
#   MIG=<another fluid-ng-migrer> bash paquets/fluid-ng-migrer/essai-dans.sh     (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « essai-dans : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")" && pwd)
MIG=${MIG:-$R/racine/usr/lib/fluid-ng/fluid-ng-migrer}
[ -f "$MIG" ] || { echo "ÉCHEC $MIG absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
{ grep -E '^DE_L_INSTALLEUR=' "$MIG"
  awk '/^dans\(\) \{/ { p = 1 } p { print } p && /^\}/ { exit } p && /^dans\(\) \{ case .*; return 1; \}$/ { exit }' "$MIG"; } > "$T/f.sh"
grep -q '^dans()' "$T/f.sh" || { echo "ÉCHEC dans() introuvable dans $MIG"; exit 1; }
nb=0; ko=0
t() { # t <expected 0|1> <name> <what>
  local want=$1 n=$2 m=$3 rc
  ( . "$T/f.sh"; dans "$n" "$DE_L_INSTALLEUR" ); rc=$?
  nb=$((nb + 1))
  if [ "$rc" = "$want" ]; then echo "ok    $m"; else ko=$((ko + 1)); echo "ÉCHEC $m (code $rc, attendu $want)"; fi
}
t 0 zcs-ng-pare-feu.service "l'unité du pare-feu de l'installeur : la sienne"
t 0 zcs-ng-full-upgrade-20261207-000147.service "l'unité de full-upgrade : celle de l'installeur"
t 0 fluid-ng-full-upgrade-20261207-000147.service "la même sous le nom neuf"
t 1 zcs-ng-front.service "l'unité d'un module : pas à l'installeur"
t 1 zcs-ng-full-upgrade-essai.service "un nom qui ne finit pas en date et heure : pas à l'installeur"
t 1 zcs-ng-full-upgrade-20261207-000147.timer "un minuteur de ce nom : pas à l'installeur"
echo "essai-dans : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
