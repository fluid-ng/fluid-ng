#!/bin/bash
# Essays of the removal of the empty packages of transition in fluid-ng-installer (docs/installeur.md, "Empty packages of
# transition"): transition_candidates and transition_remove, called by upgrade after the Recommends and before configure.
# The installer's functions are read from the script itself (all before its dispatch). The fakes: apt-get, apt-mark and
# dpkg-query, from files of the work directory (W/installes: « package status version », W/auto: names marked automatic).
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/transition-essai.sh
# Needs bash 4.4 or later, coreutils, awk, sed, grep. One line per check, « ok … » or « ÉCHEC … », then
# « transition-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
W=$T/w; B=$T/bin; D=$T/d
mkdir -p "$W" "$B" "$D" "$T/etat" "$T/info"
cat > "$T/reglages.sh" <<EOT
STATE=$T/etat; LOG=$T/installeur.log; TRANSITION_INFO=$T/info
PATH=$B:\$PATH
wait_apt() { :; }
EOT
# apt-get: appels notés ; « -s remove » rend W/simulation (code W/simulation-rc) ; « remove » retire les noms de W/installes.
cat > "$B/apt-get" <<'EOT'
#!/bin/bash
W=$ESSAI_T/w
echo "$*" >> "$W/apt-appels"
s=0; for a; do [ "$a" = -s ] && s=1; done
names=(); seen=0
for a; do [ $seen = 1 ] && names+=("$a"); [ "$a" = remove ] && seen=1; done
if [ $s = 1 ]; then cat "$W/simulation" 2>/dev/null; exit "$(cat "$W/simulation-rc" 2>/dev/null || echo 0)"; fi
[ "$(cat "$W/remove-rc" 2>/dev/null || echo 0)" = 0 ] || { echo "E: sous-processus en échec"; exit 100; }
for p in "${names[@]}"; do grep -v "^$p " "$W/installes" > "$W/installes.n"; mv "$W/installes.n" "$W/installes"; done
echo "Removing ${names[*]}"
EOT
cat > "$B/apt-mark" <<'EOT'
#!/bin/bash
W=$ESSAI_T/w
case $1 in
  showauto) shift; for p; do grep -qxF "$p" "$W/auto" && echo "$p"; done; exit 0 ;;
  manual) shift; for p; do echo "manual $p" >> "$W/mark-appels"; grep -vxF "$p" "$W/auto" > "$W/auto.n"; mv "$W/auto.n" "$W/auto"; done ;;
esac
EOT
# dpkg-query -W -f=<format> <names> : « status name version » de W/installes, par nom ; code 1 si le dernier est inconnu.
cat > "$B/dpkg-query" <<'EOT'
#!/bin/bash
W=$ESSAI_T/w
f=${2#-f=}; shift 2; rc=0
for p; do
  l=$(awk -v p="$p" '$1 == p { print $2 " " $3 }' "$W/installes")
  [ -n "$l" ] || { rc=1; continue; }
  st=${l% *}; v=${l#* }
  case $f in
    *Status-Abbrev*Version*) printf '%s  %s\n' "$st" "$v" ;;
    *Package*Version*) printf '%s %s\n' "$p" "$v" ;;
    *Status-Abbrev*Package*) printf '%s %s\n' "$st" "$p" ;;
    *Status-Abbrev*) printf '%s \n' "$st" ;;
  esac
done
exit $rc
EOT
chmod 755 "$B"/*
export ESSAI_T=$T
ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 6; fi; }
run() { ( . "$T/fonctions.sh"; . "$T/reglages.sh"; CHECKS=(); set +e; eval "$1"; echo "=="; [ ${#CHECKS[@]} = 0 ] || printf '%s\n' "${CHECKS[@]}" ) > "$T/out" 2>&1; }
has() { grep -qxF -- "$1" "$T/out"; }
hasnt() { ! grep -qF -- "$1" "$T/out"; }
same() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
calls() { same "$W/apt-appels" "$1"; }
installed() { awk -v p="$1" '$1 == p' "$W/installes" | grep -q .; }
world() { # the nine modules, their empty package beside; zcs-ng-office and -office-ds marked automatic
  rm -rf "$W" "$D" "$T/info"; mkdir -p "$W" "$D" "$T/info"; : > "$W/installes"; : > "$W/auto"
  local m
  for m in front admin 2fa eas gateway spell convert office office-ds; do
    echo "fluid-ng-$m ii 1.0-fluidng1" >> "$W/installes"; echo "zcs-ng-$m ii 1.0-zcsng1" >> "$W/installes"
  done
  echo zcs-ng-office >> "$W/auto"; echo zcs-ng-office-ds >> "$W/auto"
  printf '%s\n' "NOTE: Selected" > "$W/simulation"
  for m in front admin 2fa eas gateway spell convert office office-ds; do echo "Remv zcs-ng-$m [1.0-zcsng1]" >> "$W/simulation"; done
}
ALL="zcs-ng-front zcs-ng-admin zcs-ng-2fa zcs-ng-eas zcs-ng-gateway zcs-ng-spell zcs-ng-convert zcs-ng-office zcs-ng-office-ds"

# 1. Nominal: the nine go; the nine fluid-ng stay; the list and versions are kept; a second pass finds nothing.
world
run 'transition_remove "$D"'
check "retrait : un apt-get -s puis un apt-get remove des neuf" calls "-s -q remove $ALL
-q -y -o DPkg::Lock::Timeout=600 remove $ALL"
check "retrait : aucun zcs-ng-* ne reste" bash -c "! grep -q '^zcs-ng-' '$W/installes'"
check "retrait : les neuf fluid-ng-* restent" bash -c "[ \$(grep -c '^fluid-ng-' '$W/installes') = 9 ]"
check "retrait : la liste garde les neuf versions" bash -c "[ \$(grep -c -- ' 1.0-zcsng1$' '$D/transition-retires') = 9 ]"
check "retrait : bilan, neuf retirés" bash -c "grep -q '^empty packages of transition: 9 removed' '$T/out'"
check "retrait : aucune ALERT" hasnt ALERT
rm -f "$W/apt-appels"
run 'transition_remove "$D"'
check "seconde passe : rien à retirer, dit" has "empty packages of transition: none left"
check "seconde passe : apt-get n'est pas appelé" bash -c "[ ! -e '$W/apt-appels' ]"

# 2. Guards: a script of maintenance, a revision other than zcsng1, a fluid-ng missing or half installed, each keeps its package.
world; touch "$T/info/zcs-ng-front.postrm"
run 'transition_candidates | paste -sd" " -'
check "un script de maintenance : zcs-ng-front gardé" bash -c "! head -1 '$T/out' | grep -qw zcs-ng-front && head -1 '$T/out' | grep -qw zcs-ng-admin"
world; sed 's/^zcs-ng-eas ii 1.0-zcsng1/zcs-ng-eas ii 0.2.3-zcsng2/' "$W/installes" > "$W/i.n"; mv "$W/i.n" "$W/installes"
run 'transition_candidates | paste -sd" " -'
check "une révision autre que zcsng1 : zcs-ng-eas gardé" bash -c "! head -1 '$T/out' | grep -qw zcs-ng-eas"
world; grep -v '^fluid-ng-spell ' "$W/installes" > "$W/i.n"; mv "$W/i.n" "$W/installes"
run 'transition_candidates | paste -sd" " -'
check "fluid-ng-spell absent : zcs-ng-spell gardé" bash -c "! head -1 '$T/out' | grep -qw zcs-ng-spell"
world; sed 's/^fluid-ng-gateway ii/fluid-ng-gateway rc/' "$W/installes" > "$W/i.n"; mv "$W/i.n" "$W/installes"
run 'transition_candidates | paste -sd" " -'
check "fluid-ng-gateway à moitié installé : zcs-ng-gateway gardé" bash -c "! head -1 '$T/out' | grep -qw zcs-ng-gateway"
world; grep -v '^zcs-ng-' "$W/installes" > "$W/i.n"; mv "$W/i.n" "$W/installes"
run 'transition_remove "$D"'
check "aucun paquet vide installé : rien, dit" has "empty packages of transition: none left"

# 3. The simulation of apt: it removes another package, installs one, fails: ALERT, nothing removed, no apt-mark.
world; echo "Remv fluid-ng-front [1.0-fluidng1]" >> "$W/simulation"
run 'transition_remove "$D"'
check "la simulation retire aussi fluid-ng-front : ALERT, rien retiré" bash -c "grep -q '^ALERT empty packages of transition: nothing removed, the simulation would also remove fluid-ng-front' '$T/out' && [ \$(grep -c '^zcs-ng-' '$W/installes') = 9 ]"
check "la simulation retire aussi : un seul appel, la simulation" calls "-s -q remove $ALL"
world; echo "Inst libx [1.0]" >> "$W/simulation"
run 'transition_remove "$D"'
check "la simulation installe libx : ALERT" bash -c "grep -q 'the simulation would install libx' '$T/out'"
world; echo 100 > "$W/simulation-rc"
run 'transition_remove "$D"'
check "la simulation échoue : ALERT" bash -c "grep -q 'simulation failed' '$T/out'"

# 4. apt-get remove fails: ALERT, what is still installed is named.
world; echo 100 > "$W/remove-rc"
run 'transition_remove "$D"'
check "apt-get remove échoue : ALERT, les neuf nommés" bash -c "grep -q '^ALERT empty packages of transition: apt-get remove failed' '$T/out' && grep -q 'still installed: $ALL' '$T/out'"

# 5. The fluid-ng of a package that apt installed as a dependency (automatic) is marked manual before: a later
#    autoremove cannot take the module.
world; echo fluid-ng-office >> "$W/auto"; echo fluid-ng-front >> "$W/auto"
run 'transition_remove "$D"'
check "fluid-ng-office et fluid-ng-front automatiques : marqués manuels" bash -c "[ \"\$(sort '$W/mark-appels')\" = 'manual fluid-ng-front
manual fluid-ng-office' ]"
check "les marques sont gardées pour le retour" bash -c "[ \"\$(sort '$D/transition-marques-manuel')\" = 'fluid-ng-front
fluid-ng-office' ]"
world
run 'transition_remove "$D"'
check "tous manuels : aucune marque posée" bash -c "[ ! -e '$W/mark-appels' ]"

# 6. upgrade calls it, once, after the Recommends and before configure.
check "upgrade appelle transition_remove entre recommends_remove et configure" bash -c "grep -A3 '^    recommends_remove \"\$d\"\$' '$INST' | sed -n 2p | grep -q 'transition_remove \"\$d\"'"
# 7. The two other roads that never take upgrade call it too: the services route (after S3 healthy, only then) and the
#    Document Server's role.
check "route des services : appelée après « S3: services healthy », avec FU_DIR" bash -c "grep -A5 'say \"S3: services healthy at their new version\"' '$INST' | grep -q 'transition_remove \"\$FU_DIR\"'"
check "rôle du Document Server : appelée après repo_up, avant office_role_status" bash -c "sed -n '/^office_role_upgrade() {/,/^}/p' '$INST' | awk '/ repo_up /{a=NR} /transition_remove/{b=NR} /^    office_role_status/{c=NR} END{exit !(a && b>a && c>b)}'"
echo "transition-essai : $ok ok, $ko ÉCHEC"
[ $ko = 0 ]
