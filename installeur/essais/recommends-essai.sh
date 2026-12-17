#!/bin/bash
# Essays of the Recommends of our modules in fluid-ng-installer (docs/installeur.md, 'Recommends of the modules'):
# recommends_remove, the removal that upgrade makes of what GA 110 and 111 left (the list of the series, installed,
# held by a Recommends only, installed with one of our zcs-ng-* packages according to apt's history, then the guard of
# apt-get -s remove), and install_sh_apt_config, the APT_CONFIG that install.sh runs under. The installer's functions
# are read from the script itself (all before its dispatch), its paths moved into a work directory. The fakes: apt-get,
# dpkg-query and apt-config, from files of the work directory; apt's history is written here, a rotation in gzip.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/recommends-essai.sh
# Needs bash 4.4 or later, coreutils, gzip, awk, sed, grep. One line per check, « ok … » or « ÉCHEC … », then
# « recommends-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
# The series is read from os-release: moved here, as the other paths.
head -n $((n - 1)) "$INST" | sed "s|/etc/os-release|$T/os-release|g" > "$T/fonctions.sh"
W=$T/w; B=$T/bin; H=$T/apt
mkdir -p "$W" "$B" "$H" "$T/etat"
cat > "$T/reglages.sh" <<EOF
STATE=$T/etat; LOG=$T/installeur.log; APT_HISTORY=$H; APT_NOREC_CONF=$T/etat/apt-sans-recommends.conf
PATH=$B:\$PATH
wait_apt() { :; }
EOF

# apt-get: its calls noted in W/apt-appels. « -s … autoremove » prints W/autoremove (code W/autoremove-rc);
# « -s … remove » prints W/simulation (code W/simulation-rc); « remove » without -s takes its names out of W/installes,
# unless W/remove-rc says otherwise.
cat > "$B/apt-get" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
echo "$*" >> "$W/apt-appels"
s=0; for a; do [ "$a" = -s ] && s=1; done
case "$s ${*: -1}" in
  "1 autoremove") cat "$W/autoremove" 2>/dev/null; exit "$(cat "$W/autoremove-rc" 2>/dev/null || echo 0)" ;;
esac
names=(); seen=0
for a; do [ $seen = 1 ] && names+=("$a"); [ "$a" = remove ] && seen=1; done
if [ $s = 1 ]; then cat "$W/simulation" 2>/dev/null; exit "$(cat "$W/simulation-rc" 2>/dev/null || echo 0)"; fi
rc=$(cat "$W/remove-rc" 2>/dev/null || echo 0)
[ "$rc" = 0 ] || { echo "E: sous-processus en échec"; exit "$rc"; }
for p in "${names[@]}"; do grep -v "^$p " "$W/installes" > "$W/installes.n"; mv "$W/installes.n" "$W/installes"; done
echo "Removing ${names[*]}"
EOF
# dpkg-query -W -f=<format> <names>: from W/installes, « name version » a line.
cat > "$B/dpkg-query" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
f=${2#-f=}; shift 2
for p; do
  v=$(awk -v p="$p" '$1 == p { print $2 }' "$W/installes")
  [ -n "$v" ] || continue
  case $f in
    *Status-Abbrev*) printf 'ii  %s\n' "$p" ;;
    *) printf '%s %s\n' "$p" "$v" ;;
  esac
done
EOF
# apt-config shell v APT::Install-Recommends/b: « false » when the file APT_CONFIG names says "0", unless
# W/conf-d-recommends exists (a file of apt.conf.d that says "1", read after it); « true » otherwise.
cat > "$B/apt-config" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
echo "APT_CONFIG=${APT_CONFIG:-} $*" >> "$W/apt-config-appels"
if [ ! -e "$W/conf-d-recommends" ] && [ -n "${APT_CONFIG:-}" ] && grep -qx 'APT::Install-Recommends "0";' "$APT_CONFIG"; then
  echo "v='false'"
else
  echo "v='true'"
fi
EOF
chmod 755 "$B"/*
export ESSAI_T=$T

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 6; fi; }
run() { # run <snippet>: the installer's functions loaded, then the settings; output in $T/out, CHECKS after « == »
  ( unset APT_CONFIG; . "$T/fonctions.sh"; . "$T/reglages.sh"; CHECKS=(); set +e; eval "$1"; echo "=="; printf '%s\n' "${CHECKS[@]}" ) > "$T/out" 2>&1
}
has() { grep -qxF -- "$1" "$T/out"; }   # one whole line of the output
hasnt() { ! grep -qF -- "$1" "$T/out"; } # no line with it
same() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
said() { sed -n '/^==$/q;p' "$T/out"; }  # what was said, before the checks
noalert() { ! said | grep -q 'ALERT'; }
calls() { same "$W/apt-appels" "$1"; }
D=$T/d
world() { # world: a jammy server after GA 111, in small. The list: pa pb pc pd. Installed: pa pb pc pd px zimbra-a.
          # Held by a Recommends only: pa pb pc px (pd is needed by Depends). History: a rotation in gzip, where
          # zcs-ng-convert came with pa and pb; history.log, where pc came alone, before, and an upgrade of zcs-ng-front
          # that brought pd.
  rm -rf "$W" "$H" "$D"; mkdir -p "$W" "$H" "$D"
  echo 'ID=ubuntu
VERSION_CODENAME=jammy' > "$T/os-release"
  printf '%s\n' "pa 1.0" "pb 2.0" "pc 3.0" "pd 4.0" "px 5.0" "zimbra-a 10.1.16" > "$W/installes"
  printf '%s\n' "NOTE: This is only a simulation!" "Remv pa [1.0]" "Remv pb [2.0]" "Remv pc [3.0]" "Remv px [5.0]" > "$W/autoremove"
  printf '%s\n' "Remv pa [1.0]" "Remv pb [2.0]" > "$W/simulation"
  printf '%s\n' "" "Start-Date: 2026-11-25  15:41:14" \
    "Commandline: apt-get -q -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold install zcs-ng-convert" \
    "Install: pa:amd64 (1.0, automatic), zcs-ng-convert:amd64 (0.1.0+zcsng5), pb:all (2.0, automatic)" \
    "End-Date: 2026-11-25  15:42:30" | gzip > "$H/history.log.1.gz"
  printf '%s\n' "" "Start-Date: 2026-10-20  10:55:17" "Commandline: apt-get install pc" "Install: pc:amd64 (3.0)" \
    "End-Date: 2026-10-20  10:55:20" "" "Start-Date: 2026-11-25  15:22:51" "Commandline: apt-get install --only-upgrade zcs-ng-front" \
    "Install: pd:amd64 (4.0, automatic)" "Upgrade: zcs-ng-front:amd64 (1.0, 1.1)" "End-Date: 2026-11-25  15:23:00" > "$H/history.log"
}
SIM="-s -o APT::AutoRemove::RecommendsImportant=0 autoremove"

# 1. The series' list: jammy's is the 135 measured on the copy (R8) less libreoffice-math and poppler-data, which the
# conversion needs; noble has none.
world
run 'echo "$RECOMMENDS_GONE_JAMMY" | wc -w; recommends_gone_list | tr " " "\n" | grep -cx tilix'
check "jammy : 133 paquets dans la liste, tilix parmi eux" same <(sed -n 1,2p "$T/out") $'133\n1'
run 'recommends_gone_list | tr " " "\n" | grep -cxE "libreoffice-math|poppler-data"'
check "jammy : ni libreoffice-math ni poppler-data, que la conversion demande" same <(sed -n 1p "$T/out") 0
run 'recommends_gone_list | wc -w'
check "jammy : recommends_gone_list rend la liste" same <(sed -n 1p "$T/out") 133
sed -i 's/jammy/noble/' "$T/os-release"
run 'recommends_gone_list | wc -w'
check "noble : aucune liste" same <(sed -n 1p "$T/out") 0
run 'recommends_remove "$D"'
check "noble : rien retiré, dit au bilan" has "Recommends: no list for this series, nothing removed"
check "noble : apt-get n'est pas appelé" calls ""
check "noble : aucune ALERT" noalert

# 2. The nominal case: pa and pb go; pc is kept (installed before, alone), said; pd (Depends) and px (out of the list)
#    are not touched.
world
run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
check "retrait : les quatre ensembles, pa et pb seulement" calls "$SIM
-s -q remove pa pb
-q -y -o DPkg::Lock::Timeout=600 remove pa pb"
check "retrait : pc gardé, dit" has "Recommends: kept, which apt's history does not show installed with our modules: pc"
check "retrait : la liste retirée, avec les versions" same "$D/recommends-retires" $'pa 1.0\npb 2.0'
check "retrait : pa et pb ne sont plus installés, le reste l'est" same "$W/installes" $'pc 3.0\npd 4.0\npx 5.0\nzimbra-a 10.1.16'
check "retrait : le bilan dit deux paquets et la durée" \
  grep -qE "^Recommends: 2 package\(s\) removed in [0-9]+ s, which only our modules' Recommends held \(list and versions: $D/recommends-retires\)$" "$T/out"
check "retrait : aucune ALERT" noalert
check "retrait : la sortie d'apt au journal" grep -q '^Removing pa pb$' "$D/recommends-retrait.log"
check "retrait : les simulations gardées" test -s "$D/recommends-autoremove.simulation" -a -s "$D/recommends-retrait.simulation"

# 3. Nothing of the list held by a Recommends only: nothing said in an ALERT, no removal simulated.
world
printf '%s\n' "Remv px [5.0]" > "$W/autoremove"
run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
check "rien de tenu : rien à retirer" has "Recommends: nothing to remove"
check "rien de tenu : une seule simulation" calls "$SIM"
check "rien de tenu : aucune ALERT" noalert

# 4. apt's history: none readable; or none of its transactions installed a zcs-ng-* (one only upgraded one): nothing
#    goes, and the ALERT names what would have gone.
for c in aucun sans-module; do
  world
  case $c in
    aucun) rm -f "$H"/history.log* ;;
    sans-module) rm -f "$H/history.log.1.gz" ;;
  esac
  run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
  check "historique $c : ALERT, avec ce qui serait parti" \
    has "ALERT Recommends: nothing removed, apt's history shows no transaction of our modules; these would have gone: pa pb pc"
  check "historique $c : rien retiré" calls "$SIM"
  check "historique $c : au bilan" has "Recommends: nothing removed (ALERT above)"
done
# A rotation that is not gzip is read as it is (zcat -f), and a transaction's Install line read to its last package.
world
zcat "$H/history.log.1.gz" > "$H/history.log.2"; rm -f "$H/history.log.1.gz"
run 'recommends_ours'
check "historique en clair : pa, pb et zcs-ng-convert, rien d'autre" same <(sed '/^==$/,$d' "$T/out") $'pa\npb\nzcs-ng-convert'

# 5. The guard: the simulation removes more than the candidates (a Zimbra, a package of the base), fails, or installs:
#    nothing goes, and the ALERT says why.
for c in zimbra base echec installe; do
  world
  case $c in
    zimbra) echo "Remv zimbra-a [10.1.16]" >> "$W/simulation"; why="the simulation would also remove zimbra-a" ;;
    base) echo "Remv snapd [2.6]" >> "$W/simulation"; why="the simulation would also remove snapd" ;;
    echec) echo 100 > "$W/simulation-rc"; why="simulation failed" ;;
    installe) echo "Inst xterm (1.0 Ubuntu:22.04/jammy [amd64])" >> "$W/simulation"; why="the simulation would install xterm" ;;
  esac
  run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
  check "garde $c : ALERT" has "ALERT Recommends: nothing removed, $why (see $D/recommends-retrait.simulation)"
  check "garde $c : rien retiré" calls "$SIM
-s -q remove pa pb"
  check "garde $c : au bilan" has "Recommends: nothing removed (ALERT above)"
done

# 6. Failures: the simulation of autoremove; apt-get remove itself (what is still installed is named).
world
echo 100 > "$W/autoremove-rc"
run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
check "autoremove -s en échec : ALERT, rien retiré" \
  has "ALERT Recommends: nothing removed, autoremove simulation failed (see $D/recommends-autoremove.simulation)"
check "autoremove -s en échec : une seule simulation" calls "$SIM"
world
echo 100 > "$W/remove-rc"
run 'RECOMMENDS_GONE_JAMMY="pa pb pc pd"; recommends_remove "$D"'
check "apt-get remove en échec : ALERT, ce qui reste nommé" \
  has "ALERT Recommends: apt-get remove failed (see $D/recommends-retrait.log); still installed: pa pb"
check "apt-get remove en échec : au bilan" has "Recommends: removal failed (ALERT above)"

# 7. install.sh's APT_CONFIG: the file says no Recommends, and apt-config, under it, agrees; a file of apt.conf.d that
#    says otherwise, or an APT_CONFIG already set, leave install.sh as before, with an ALERT.
world
run 'install_sh_apt_config; echo "rendu=$INSTALL_SH_APT_CONFIG"; echo "env=${APT_CONFIG-absent}"'
check "APT_CONFIG : le fichier rendu" has "rendu=$T/etat/apt-sans-recommends.conf"
check "APT_CONFIG : il dit 0" same "$T/etat/apt-sans-recommends.conf" 'APT::Install-Recommends "0";'
check "APT_CONFIG : dit au terminal" has "install.sh: without the Recommends (APT_CONFIG=$T/etat/apt-sans-recommends.conf)"
check "APT_CONFIG : apt-config lu sous lui, en booléen" \
  same "$W/apt-config-appels" "APT_CONFIG=$T/etat/apt-sans-recommends.conf shell v APT::Install-Recommends/b"
check "APT_CONFIG : l'installeur ne le prend pas pour lui" has "env=absent"
world
: > "$W/conf-d-recommends"
run 'install_sh_apt_config; echo "rendu=$INSTALL_SH_APT_CONFIG"'
check "apt.conf.d l'emporte : rien rendu" has "rendu="
check "apt.conf.d l'emporte : ALERT" \
  has "ALERT Recommends: apt-config says v='true' under APT_CONFIG=$T/etat/apt-sans-recommends.conf (a file in apt.conf.d takes precedence), install.sh keeps the Recommends of what it installs"
world
run 'APT_CONFIG=/x/apt.conf; install_sh_apt_config; echo "rendu=$INSTALL_SH_APT_CONFIG"'
check "APT_CONFIG déjà posé : rien rendu" has "rendu="
check "APT_CONFIG déjà posé : ALERT" \
  has "ALERT Recommends: APT_CONFIG already set (/x/apt.conf), install.sh keeps the Recommends of what it installs"
check "APT_CONFIG déjà posé : apt-config n'est pas lu" test ! -e "$W/apt-config-appels"

echo "recommends-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
