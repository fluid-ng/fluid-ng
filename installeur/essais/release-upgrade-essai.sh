#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# Tests of the system's change of series (do-release-upgrade 22.04 to 24.04): prepare_release_upgrade,
# release_holds_lift, release_lift_decide and held_check of fluid-ng-installer, the functions read from the script itself (all
# before its dispatch), with fakes of dpkg-query, apt-mark, the free room and the system's series. What is checked:
#  - prepare-release-upgrade holds every zimbra-*, fluid-ng-* and zcs-ng-* installed, keeps the list, leaves a hold of
#    someone else as it is and says so; refuses a server whose series is not the system's, a series with no step, and a disk
#    too short (nothing held then);
#  - the lift: the packages of its list that are still held are released; a package held by hand stays held;
#  - the decision and the loop of the holds played together (what upgrade_checks does, in this order): an ordinary update
#    with a hold of someone else (said, no stop), the update after prepare-release-upgrade (its holds said, accepted, to be
#    lifted), a hold by hand on a package of the archive (refused, with or without the list), our hold without its list (refused);
#  - the same GA number stays refused (same_ga_refusal), the wiring being read from the script (grep) and played by the
#    rehearsal on the copy of a server (docs/installeur.md, 'The system upgrade').
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/release-upgrade-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/release-upgrade-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « release-upgrade-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
faux() { local m=$1; shift; if "$@" > /dev/null 2>&1; then nok "$m"; else ok "$m"; fi; }

V22="10.1.21.GA.2436.UBUNTU22.64+zcsng1"
V24="10.1.21.GA.2436.UBUNTU24.64+zcsng1"
V26="10.1.21.GA.2436.UBUNTU26.64+zcsng1"

# run <scenario> <function and args…>: in a subshell, the fakes laid by the scenario; what is said in $T/dit, the apt-mark
# calls in $T/marks, the code returned.
run() {
    local sc=$1; shift
    : > "$T/dit"; : > "$T/marks"
    ( source "$T/fonctions.sh" 2> /dev/null
      LOG=$T/log; : > "$LOG"
      STATE=$T/etat; mkdir -p "$STATE"; RELEASE_STATE=$STATE/montee-systeme; UPG_STATE=$STATE/maj-etat
      say() { echo "$*" >> "$T/dit"; }
      fail() { echo "FAIL $*" >> "$T/dit"; exit 3; }
      HOST_SERIES=24; FREE_MB=20000; BUSY=""; CORE=$V22
      ARCHIVE_HAS=""; ZCSPLUS=""; ZCSPLUS_ADDONS_REFUSED=""; ZCSPLUS_OFFICE=zimbra-onlyoffice; ZCSPLUS_DROP=""
      # The folder prepare-release-upgrade is run from: the new version's, for Ubuntu 24. A scenario may change it.
      FOLDER_MODE=1; ARCHIVE=""; INSTALLER_DIR=$T/kit; mkdir -p "$INSTALLER_DIR"; KIT=2448.UBUNTU24
      HELD="" INSTALLED="zimbra-core zimbra-store fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin libssl3"
      eval "$sc"
      if [ -n "$KIT" ]; then echo "zcs-10.1.21_GA_${KIT}_64.20261224180000.tgz" > "$INSTALLER_DIR/FLUID_NG_ARCHIVE"; else rm -f "$INSTALLER_DIR/FLUID_NG_ARCHIVE"; fi
      series_of_host() { printf '%s' "$HOST_SERIES"; }
      installed() { return 0; }
      pkg_version() { [ "$1" = zimbra-core ] && echo "$CORE"; }
      free_mb() { echo "$FREE_MB"; }
      apt_busy_line() { echo "$BUSY"; }
      ZIMBRA=/opt/zimbra
      self_cmd() { echo "installeur $1 reponses"; }
      dpkg-query() {
          local p
          for p in $INSTALLED; do case " $HELD " in *" $p "*) echo "hi $p" ;; *) echo "ii $p" ;; esac; done
      }
      apt-mark() { echo "apt-mark $*" >> "$T/marks"; case $1 in hold) HELD="$HELD $2" ;; unhold) HELD=" ${HELD//$2/} " ;; esac; return 0; }
      archive_file() { [[ " $ARCHIVE_HAS " == *" $1 "* ]] && echo "/archive/$1.deb"; return 0; }
      own_version() { return 1; }
      suite3() { prepare_release_upgrade || return $?; : > "$T/marks"; HOST_SERIES=24; release_holds_lift; }
      # what upgrade_checks does with the holds, in its order: the decision, then the loop
      decide_loop() { release_lift_decide; held_check; }
      # prepare-release-upgrade, then a later update: its holds are in HELD, its list in the state
      after_prepare() { prepare_release_upgrade || return $?; HOST_SERIES=24; decide_loop; }
      "$@" )
}
declare -F release_series_admits > /dev/null && BASE=non || BASE=oui

echo "== 1. les tenues, avec la décision qui les précède"
run 'HELD=" linux-image-generic zimbra-foreign"; INSTALLED="$INSTALLED linux-image-generic zimbra-foreign"' decide_loop; rc=$?
vrai "mise à jour ordinaire, tenues d'un autre (un noyau, un zimbra-* hors de l'archive) : pas d'arrêt, code 0" test $rc = 0
vrai "… la tenue de zimbra-* hors de l'archive est dite, laissée à sa version" grep -q 'zimbra-foreign is held.*outside the archive' "$T/dit"
run 'HELD=" zimbra-core"; ARCHIVE_HAS="zimbra-core"' decide_loop; rc=$?
vrai "tenue à la main sur un paquet de l'archive, sans liste de prepare-release-upgrade : refusée" test $rc = 1
vrai "… avec « apt-mark unhold » dit" grep -q 'apt-mark unhold zimbra-core' "$T/dit"
run 'HOST_SERIES=22; ARCHIVE_HAS="zimbra-core zimbra-store fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin"' after_prepare; rc=$?
vrai "après prepare-release-upgrade, ses tenues sur des paquets de l'archive : acceptées, code 0" test $rc = 0
vrai "… dites, à lever par prepare-upgrade" grep -q 'held by prepare-release-upgrade, which prepare-upgrade will lift' "$T/dit"
vrai "… aucune « la mise à jour le change » (pas de refus)" bash -c "! grep -q 'the upgrade changes it' '$T/dit'"
run 'HOST_SERIES=22; HELD=" zimbra-foreign"; INSTALLED="$INSTALLED zimbra-foreign"; ARCHIVE_HAS="zimbra-core zimbra-store fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin zimbra-foreign"' after_prepare; rc=$?
vrai "après prepare-release-upgrade, une tenue à la main sur un paquet de l'archive : refusée, les nôtres non" bash -c "[ $rc = 1 ] && grep -q 'apt-mark unhold zimbra-foreign' '$T/dit' && ! grep -q 'apt-mark unhold zimbra-core' '$T/dit'"
run 'HELD=" zimbra-core"; ARCHIVE_HAS="zimbra-core"; kv_set "$RELEASE_STATE" TENUS=; ' decide_loop; rc=$?
vrai "liste vide (tenues déjà levées) : la tenue qui reste est celle d'un autre, refusée" test $rc = 1
vrai "RELEASE_LIFT et RELEASE_HELD existent dès le début du script (set -u)" bash -c "grep -q '^RELEASE_LIFT=\"\"; RELEASE_HELD=\"\"' '$INST'"

echo "== 2. prepare-release-upgrade"
run 'HOST_SERIES=22; HELD=" zimbra-foreign"; INSTALLED="$INSTALLED zimbra-foreign"' prepare_release_upgrade; rc=$?
vrai "un serveur en 22, 20 Go libres : code 0" test $rc = 0
vrai "tient zimbra-core, zimbra-store, fluid-ng-* et zcs-ng-*" bash -c "for p in zimbra-core zimbra-store fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin; do grep -qx \"apt-mark hold \$p\" '$T/marks' || exit 1; done"
vrai "ne tient pas libssl3 (pas à nous)" bash -c "! grep -q 'apt-mark hold libssl3' '$T/marks'"
vrai "ne touche pas le paquet déjà tenu par ailleurs" bash -c "! grep -q 'apt-mark hold zimbra-foreign' '$T/marks'"
vrai "… et le dit" grep -q 'already held otherwise.*zimbra-foreign' "$T/dit"
vrai "dit les deux gestes qui suivent (do-release-upgrade, puis full-upgrade)" bash -c "grep -q 'do-release-upgrade' '$T/dit' && grep -q 'full-upgrade' '$T/dit'"
run 'HOST_SERIES=22; FREE_MB=2500' prepare_release_upgrade; rc=$?
vrai "disque court (2500 Mo) : refusé" test $rc = 3
vrai "… avant de tenir quoi que ce soit" bash -c "! grep -q 'apt-mark hold' '$T/marks'"
run 'HOST_SERIES=24' prepare_release_upgrade; rc=$?
vrai "serveur déjà sur la série du système : refusé, rien tenu" bash -c "[ $rc = 3 ] && ! grep -q 'apt-mark hold' '$T/marks'"
run 'HOST_SERIES=24; CORE=$V24' prepare_release_upgrade; rc=$?
vrai "série sans pas (24 : aucun pas dans SERIES_STEPS) : refusé" bash -c "[ $rc = 3 ] && grep -q 'no system upgrade supported' '$T/dit'"

echo "== 2b. l'archive donnée : sans numéro plus haut que celui installé, rien ne pourrait être posé après do-release-upgrade"
C154="10.1.21.GA.2447.UBUNTU22.64+zcsng1"; C158="10.1.21.GA.2448.UBUNTU22.64+zcsng5"
refuse() { bash -c "[ $rc = 3 ] && ! grep -q 'apt-mark hold' '$T/marks'"; }
run "HOST_SERIES=22; CORE=$C154" prepare_release_upgrade; rc=$?
vrai "une 154 en 22.04, dossier 24.04 de la 158 (2448 > 2447) : passe, tient les paquets" bash -c "[ $rc = 0 ] && grep -qx 'apt-mark hold zimbra-core' '$T/marks'"
run "HOST_SERIES=22; CORE=$C158" prepare_release_upgrade; rc=$?
vrai "une 158 en 22.04, dossier 24.04 de la 159 (même 2448) : refusé, rien tenu" refuse
vrai "… la raison et quoi faire : le numéro, attendre une archive Zimbra neuve, rien changé" bash -c "grep -q '2448' '$T/dit' && grep -q 'new Zimbra archive' '$T/dit' && grep -q 'Nothing has been changed' '$T/dit'"
run "HOST_SERIES=22; CORE=$C158; KIT=2449.UBUNTU24" prepare_release_upgrade; rc=$?
vrai "une 158 en 22.04, archive 24.04 reconstruite (2449) : passe" test $rc = 0
run "HOST_SERIES=22; CORE=$C154; KIT=2448.UBUNTU22" prepare_release_upgrade; rc=$?
vrai "lancé depuis un dossier 22.04 (celui qui est installé) : refusé, rien tenu" refuse
vrai "… il dit de le lancer depuis le dossier de la version pour 24.04" grep -q 'folder of the new version for Ubuntu 24' "$T/dit"
run "HOST_SERIES=22; CORE=$C154; KIT=" prepare_release_upgrade; rc=$?
vrai "une archive qui ne dit pas son numéro : refusé, rien tenu" refuse
run "HOST_SERIES=22; CORE=$C154; FOLDER_MODE=; ARCHIVE=/opt/zcs-10.1.21_GA_2448.UBUNTU24_64.20261224180000.tgz" prepare_release_upgrade; rc=$?
vrai "ARCHIVE du fichier de réponses, en 24.04, numéro plus haut : passe" test $rc = 0

echo "== 3. la tenue levée"
run 'HOST_SERIES=22; HELD=" zimbra-foreign"; INSTALLED="$INSTALLED zimbra-foreign"' suite3
vrai "lève ce que prepare-release-upgrade a tenu" bash -c "grep -qx 'apt-mark unhold zimbra-core' '$T/marks' && grep -qx 'apt-mark unhold fluid-ng-front' '$T/marks'"
vrai "ne lève pas la tenue d'un autre" bash -c "! grep -q 'unhold zimbra-foreign' '$T/marks'"

echo "== 3b. un paquet tenu est un paquet installé (la route de la montée du système, répétée sur la copie, refusait « paquet absent »)"
# dq <what dpkg-query prints, or ABSENT>: office_pkg_installed with that state, in a subshell
dq() { ( source "$T/fonctions.sh" 2> /dev/null; s=$1; dpkg-query() { [ "$s" = ABSENT ] && return 1; printf '%s%s' "$s" 1.0; }; office_pkg_installed fluid-ng-front ); }
vrai "office_pkg_installed : un paquet tenu (hi) est installé" dq "hi "
vrai "… un paquet installé (ii) l'est" dq "ii "
faux "… un paquet marqué pour retrait (ri), non" dq "ri "
faux "… un paquet installé avec un drapeau d'erreur (iiR), non" dq "iiR"
faux "… un paquet retiré, configuration gardée (rc), non" dq "rc "
faux "… un paquet inconnu, non" dq ABSENT
vrai "le contrôle des modules passe par le même assistant (pkg_installed)" grep -q '        pkg_installed "[$]m" && continue' "$INST"
vrai "plus aucun état lu tel quel (« hold ok installed » ne passerait plus pour absent)" bash -c "! grep -q \"dpkg-query -W -f='[$]{Status}'\" '$INST'"

echo "== 3c. un paquet tenu est la version installée : pkg_version, la génération des modules, le verbe relancé"
pv() { ( source "$T/fonctions.sh" 2> /dev/null; s=$1; dpkg-query() { [ "$s" = ABSENT ] && return 1; printf '%s%s' "$s" "10.1.21.GA.2436.UBUNTU22.64+zcsng1"; }; pkg_version zimbra-core ); }
[ "$(pv 'hi ')" = 10.1.21.GA.2436.UBUNTU22.64+zcsng1 ] && ok "pkg_version : un zimbra-core tenu (hi) rend sa version" || nok "pkg_version : un zimbra-core tenu (hi) rend sa version"
[ "$(pv 'ii ')" = 10.1.21.GA.2436.UBUNTU22.64+zcsng1 ] && ok "… installé (ii), la même" || nok "… installé (ii), la même"
[ -z "$(pv 'rc ')" ] && ok "… retiré (rc), rien" || nok "… retiré (rc), rien"
gen() { ( source "$T/fonctions.sh" 2> /dev/null; fluidst=$1; oldst=$2
          dpkg-query() { case "${*: -1}" in 'fluid-ng-*') printf 'fluid-ng-front %s\n' "$fluidst" ;; 'zcs-ng-*') printf 'zcs-ng-front %s\n' "$oldst" ;; esac; }
          apt-cache() { echo "  Candidate: 1.0"; }
          module_generation; printf '%s' "$MODULE_PREFIX" ); }
[ "$(gen 'hi ' 'ii ')" = fluid-ng ] && ok "la génération : fluid-ng tenus (hi) avec les vides zcs-ng-* installés : celle du renommage" || nok "la génération : fluid-ng tenus (hi) avec les vides zcs-ng-* installés : celle du renommage"
[ "$(gen 'ii ' 'ii ')" = fluid-ng ] && ok "… fluid-ng installés (ii) : la même" || nok "… fluid-ng installés (ii) : la même"
[ "$(gen 'un ' 'hi ')" = zcs-ng ] && ok "… seuls des zcs-ng-* tenus : l'ancienne" || nok "… seuls des zcs-ng-* tenus : l'ancienne"
run 'HOST_SERIES=22; HELD=" zimbra-core"; INSTALLED="zimbra-core zimbra-store fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin"; pkg_version() { echo "$CORE"; }' prepare_release_upgrade; rc=$?
vrai "prepare-release-upgrade relancé, zimbra-core déjà tenu : code 0" test $rc = 0
vrai "dpkg -V du relevé d'avant lit aussi les paquets tenus (hi)" grep -q "awk '[$]1 ~ /^\\[ih\\]i[$]/ {print [$]2}'" "$INST"

echo "== 3b. la garde : une archive plus neuve que l'installeur"
run '' archive_newer_than_installer 2449; rc=$?
vrai "archive de la GA 2449, installeur écrit pour 2448 : refus (code 0), dit avec la GA et l'arbre à prendre" bash -c "[ $rc = 0 ] && grep -q \"the Zimbra archive is of GA 2449; this installer knows archives only up to GA 2448\" '$T/dit' && grep -q \"installer tree of the target GA\" '$T/dit'"
run '' archive_newer_than_installer 2448; rc=$?
vrai "archive de la GA 2448 : rien, rien de dit" bash -c "[ $rc = 1 ] && [ ! -s '$T/dit' ]"
run '' archive_newer_than_installer 2437; rc=$?
vrai "archive d'une GA plus ancienne : rien, rien de dit" bash -c "[ $rc = 1 ] && [ ! -s '$T/dit' ]"
vrai "le plus récent n'est pas une variable du script (la somme de configure ne bouge pas avec lui)" bash -c "! grep -q '^INSTALLER_ARCHIVE_GA=' '$INST'"

echo "== 4. le câblage, lu dans le script"
vrai "upgrade_checks : la garde suit la lecture de la GA de l'archive et met ok=0 (arrêt au pas 0)" bash -c 'grep -A3 "tb=\$GA_BASE; tn=\$GA_NUM" "$1" | grep -qF "! archive_newer_than_installer \"\$tn\" || ok=0"' _ "$INST"
vrai "upgrade_checks : le même numéro de GA reste refusé (same_ga_refusal), sans exception" bash -c "! grep -q 'release_series_admits' '$INST' && grep -q 'same_ga_refusal \"\$fn\" \"\$FROM\"; ok=0' '$INST'"
vrai "upgrade_checks : la décision (release_lift_decide) est prise avant la boucle des tenues (held_check)" bash -c "awk '/^upgrade_checks\\(\\)/ {f=1} f && /release_lift_decide/ {a=NR} f && /held_check \\|\\| ok=0/ {b=NR} END {exit !(a && b && a < b)}' '$INST'"
vrai "prepare_upgrade lève les tenues si RELEASE_LIFT, après les vérifications, avant les simulations" bash -c "awk '/^prepare_upgrade\\(\\)/ {f=1} f && /upgrade_checks \\|\\| fail/ {a=NR} f && /\\[ -z \"\\\$RELEASE_LIFT\" \\] \\|\\| release_holds_lift/ {b=NR} f && /apt_simulation \"/ {c=NR} END {exit !(a && b && c && a < b && b < c)}' '$INST'"
vrai "la commande est répartie (prepare-release-upgrade)" grep -q 'prepare-release-upgrade) prepare_release_upgrade ;;' "$INST"

# Two numbers per GA: the 24.04 archive of the installed GA is one above, a newer version for dpkg, and not the same GA.
vrai "22.04 n vers 24.04 n+1 : une montée pour dpkg" dpkg --compare-versions 10.1.21.GA.2450.UBUNTU24.64+zcsng1 gt 10.1.21.GA.2449.UBUNTU22.64+zcsng1
vrai "… et un numéro que la garde du même numéro ne voit pas" bash -c "grep -q 'if \[ \"\$fn\" = \"\$tn\" \]; then' '$INST'"

echo "release-upgrade-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
