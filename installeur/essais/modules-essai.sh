#!/bin/bash
# Tests of the modules' names (D.1, step S6 of the renaming): module_generation, norm_modules, module_names_refresh of
# fluid-ng-installer, the text read from the script itself (all before its dispatch), with fakes of dpkg-query and apt-cache.
# What is checked:
#  - the generation is the packages': one fluid-ng-<module> installed, or offered by the repository the server has, is the
#    renaming's (MODULE_PREFIX=fluid-ng); none of either, the old one (zcs-ng); a module of before installed, none of the
#    renaming's, with the renaming already offered (a server about to move): the old one;
#  - the module constants, the commands, the webmail's route, the spell checker's file and the services' list follow it;
#  - MODULES of the answers, and a state written before, are read in the names of the generation, whichever way they are
#    written; a word that is not a module is left;
#  - after the packages moved in a process, module_generation_refresh flips all of it, MODULES included.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/modules-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/modules-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « modules-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
# gen <installed|none> <candidate|none> [then installed|none]: the variables of the generation, from a subshell
gen() {
    ( INSTALLED=$1; CANDIDATE=$2
      dpkg-query() {
          local pat=${*: -1}
          case "$INSTALLED:$pat" in
              none:*) ;;
              old:zcs-ng-*) printf 'zcs-ng-front ii \n' ;;
              old:*) ;;
              installed:fluid-ng-*) printf 'fluid-ng-front ii \n' ;;
          esac
      }
      apt-cache() { if [ "$CANDIDATE" = none ]; then echo "  Candidate: (none)"; else echo "  Candidate: 1.0"; fi; }
      source "$T/fonctions.sh" 2> /dev/null
      MODULES="zcs-ng-front fluid-ng-spell autre"; module_names_refresh
      echo "PREFIX=$MODULE_PREFIX CONSOLE=$CONSOLE TFA=$TFA FRONT=$FRONT ROUTE=${FRONT_ROUTE##*/} SPELL=${SPELL_SVC_FILE##*/} SERVICES=$SERVICES MODULES=$MODULES"
      if [ -n "${3:-}" ]; then
          INSTALLED=$3; module_generation_refresh
          echo "AFTER PREFIX=$MODULE_PREFIX CONSOLE=$CONSOLE FRONT=$FRONT MODULES=$MODULES"
      fi )
}

echo "== 1. la génération"
out=$(gen none none)
vrai "ni paquet fluid-ng ni candidat : l'ancienne" grep -q 'PREFIX=zcs-ng ' <<<"$out"
out=$(gen installed none)
vrai "un paquet fluid-ng installé : celle du renommage" grep -q 'PREFIX=fluid-ng ' <<<"$out"
out=$(gen none offered)
vrai "un candidat fluid-ng dans le dépôt : celle du renommage" grep -q 'PREFIX=fluid-ng ' <<<"$out"

out=$(gen old offered)
vrai "un module d'avant posé, le renommage offert (un serveur qui va monter) : l'ancienne" grep -q 'PREFIX=zcs-ng ' <<<"$out"
vrai "… ses noms : zcs-ng-admin, zcs-ng-front.https.conf, MODULES en zcs-ng-" bash -c "grep -q 'CONSOLE=zcs-ng-admin' <<<\"\$1\" && grep -q 'ROUTE=zcs-ng-front.https.conf' <<<\"\$1\" && grep -q 'MODULES=zcs-ng-front zcs-ng-spell autre\$' <<<\"\$1\"" _ "$out"

echo "== 2. les noms qui la suivent"
out=$(gen none none)
vrai "génération d'avant : zcs-ng-admin, zcs-ng-2fa-config, zcs-ng-front.https.conf, zcs-ng-spell.conf" bash -c "grep -q 'CONSOLE=zcs-ng-admin' <<<\"\$1\" && grep -q 'TFA=/usr/sbin/zcs-ng-2fa-config' <<<\"\$1\" && grep -q 'ROUTE=zcs-ng-front.https.conf' <<<\"\$1\" && grep -q 'SPELL=zcs-ng-spell.conf' <<<\"\$1\"" _ "$out"
vrai "… les services de la liste" grep -q 'SERVICES=zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway ' <<<"$out"
out=$(gen installed none)
vrai "génération du renommage : fluid-ng-admin, fluid-ng-2fa-config, fluid-ng-front.https.conf, fluid-ng-spell.conf" bash -c "grep -q 'CONSOLE=fluid-ng-admin' <<<\"\$1\" && grep -q 'TFA=/usr/sbin/fluid-ng-2fa-config' <<<\"\$1\" && grep -q 'ROUTE=fluid-ng-front.https.conf' <<<\"\$1\" && grep -q 'SPELL=fluid-ng-spell.conf' <<<\"\$1\"" _ "$out"
vrai "… les services de la liste" grep -q 'SERVICES=fluid-ng-front fluid-ng-admin fluid-ng-eas fluid-ng-gateway ' <<<"$out"

echo "== 3. MODULES, quelle que soit l'écriture"
out=$(gen none none)
vrai "génération d'avant : tout en zcs-ng-, le mot qui n'est pas un module laissé" grep -q 'MODULES=zcs-ng-front zcs-ng-spell autre$' <<<"$out"
out=$(gen installed none)
vrai "génération du renommage : tout en fluid-ng-, le mot qui n'est pas un module laissé" grep -q 'MODULES=fluid-ng-front fluid-ng-spell autre$' <<<"$out"

echo "== 4. les paquets bougent dans le processus"
out=$(gen none none installed)
vrai "avant : zcs-ng ; après le renouvellement : fluid-ng, les modules renommés" bash -c "grep -q '^PREFIX=zcs-ng ' <<<\"\$1\" && grep -q '^AFTER PREFIX=fluid-ng CONSOLE=fluid-ng-admin FRONT=fluid-ng-front MODULES=fluid-ng-front fluid-ng-spell autre\$' <<<\"\$1\"" _ "$out"

echo "== 5. les limites d'envoi : l'ordre réel, install, puis les paquets, puis configure ou upgrade"
# etape <words>: run in a subshell with the fakes of pkg_installed (PKG), limites_status (ST) and limites_install (IRC, logged
# in JRN), the installer's mark in a temporary directory. Words:
#   pkg=installed|absent, st=<status code>, irc=<code of the install>,
#   mark  what the command install does;
#   conf:<MODULES, commas> what the command configure does: limites_begin, limites_first_on, the arguments the loop would give
#         and whether it would skip, limites_consume; prints MODULES as it was given (nothing names the module in it);
#   up    what an upgrade does: limites_first_on, limites_consume (never limites_begin).
etape() {
    ( PKG=absent; ST=3; IRC=0; JRN=$T/journal-$$; : > "$JRN"
      dpkg-query() { case "${*: -1}" in fluid-ng-*) printf 'fluid-ng-front ii \n' ;; esac; }
      apt-cache() { echo "  Candidate: (none)"; }
      source "$T/fonctions.sh" 2> /dev/null
      STATE=$T/etat-$$; LIMITES_NEW=$STATE/limites-neuve
      pkg_installed() { [ "$PKG" = installed ]; }
      limites_status() { return "$ST"; }
      limites_install() { echo "install $*" >> "$JRN"; return "$IRC"; }
      say() { echo "say: $*" >> "$JRN"; }
      fail() { echo "fail: $*" >> "$JRN"; }
      for w in "$@"; do
          case $w in
              pkg=*) PKG=${w#pkg=} ;;
              st=*) ST=${w#st=} ;;
              irc=*) IRC=${w#irc=} ;;
              mark) limites_mark; echo "mark: $([ -e "$LIMITES_NEW" ] && echo oui || echo non)" ;;
              conf:*) unset LIMITES_ON; MODULES=${w#conf:}; MODULES=${MODULES//,/ }; given=$MODULES
                      : > "$JRN"; limites_begin; limites_first_on; limites_args
                      off=non; limites_off fluid-ng-limites && off=oui
                      echo "conf: MODULES=$([ "$MODULES" = "$given" ] && echo inchangé || echo "CHANGÉ $MODULES") ARGS=${MODULE_ARGS[*]} OFF=$off JOURNAL=$(tr '\n' '|' < "$JRN")"
                      limites_consume; echo "marque après : $([ -e "$LIMITES_NEW" ] && echo oui || echo non)" ;;
              up) unset LIMITES_ON; MODULES=fluid-ng-front; : > "$JRN"; limites_first_on
                  echo "up: JOURNAL=$(tr '\n' '|' < "$JRN")"; limites_consume
                  echo "marque après : $([ -e "$LIMITES_NEW" ] && echo oui || echo non)" ;;
          esac
      done
      rm -rf "$STATE" )
}
out=$(etape mark pkg=installed st=3 conf:fluid-ng-front conf:fluid-ng-front)
vrai "install sans le paquet : la marque est posée" grep -q '^mark: oui' <<<"$out"
vrai "… le premier configure, paquet posé : install --defauts actives, MODULES intact, marque retirée" bash -c "grep -q '^conf: MODULES=inchangé .*JOURNAL=install --defauts actives|say: module fluid-ng-limites: installed' <<<\"\$1\" && grep -q '^marque après : non' <<<\"\$1\"" _ "$out"
vrai "… le configure d'après : rien rejoué, la marque n'est plus là" bash -c "[ \$(grep -c '^conf: .*JOURNAL=\$' <<<\"\$1\") = 1 ]" _ "$out"
out=$(etape mark pkg=installed irc=3 conf:fluid-ng-front)
vrai "prérequis absent (code 3) : une ALERT, pas d'arrêt" grep -q 'ALERT module fluid-ng-limites: not switched on, nothing changed' <<<"$out"
out=$(etape mark pkg=installed irc=6 conf:fluid-ng-front)
vrai "classes de l'administrateur (code 6) : une ALERT, pas d'arrêt" grep -q 'ALERT module fluid-ng-limites: not switched on, nothing changed' <<<"$out"
out=$(etape mark pkg=installed irc=1 conf:fluid-ng-front)
vrai "autre échec de l'install : fail" grep -q 'fail: module fluid-ng-limites: install failed' <<<"$out"
out=$(etape mark conf:fluid-ng-front pkg=installed conf:fluid-ng-front)
vrai "premier configure sans le paquet : la marque part ; le paquet posé ensuite n'est pas allumé" bash -c "[ \$(grep -c 'install' <<<\"\$1\") = 0 ] && [ \$(grep -c '^marque après : non' <<<\"\$1\") = 2 ]" _ "$out"
out=$(etape mark pkg=installed up conf:fluid-ng-front)
vrai "upgrade avant tout configure : n'allume rien, et met fin à la marque" bash -c "grep -q '^up: JOURNAL=\$' <<<\"\$1\" && grep -q '^marque après : non' <<<\"\$1\" && ! grep -q 'install' <<<\"\$1\"" _ "$out"
vrai "… le configure d'après la GA suivante : rien n'est allumé, MODULES intact" grep -q '^conf: MODULES=inchangé ARGS=--defauts proposees OFF=oui JOURNAL=$' <<<"$out"
out=$(etape pkg=installed st=3 conf:fluid-ng-front)
vrai "serveur existant (pas de marque), paquet posé : rien d'allumé, MODULES intact" grep -q '^conf: MODULES=inchangé ARGS=--defauts proposees .*JOURNAL=$' <<<"$out"
out=$(etape pkg=installed mark conf:fluid-ng-front)
vrai "install rejoué sur un serveur où le paquet est déjà là : pas de marque" grep -q '^mark: non' <<<"$out"
out=$(etape pkg=installed st=3 conf:fluid-ng-front,fluid-ng-limites)
vrai "serveur existant, module nommé par l'administrateur et coupé : proposées, sauté" grep -q 'ARGS=--defauts proposees OFF=oui' <<<"$out"
out=$(etape pkg=installed st=0 conf:fluid-ng-front,fluid-ng-limites)
vrai "serveur existant, module nommé et allumé (status 0) : rejoué, proposées" grep -q 'ARGS=--defauts proposees OFF=non' <<<"$out"
out=$(etape pkg=installed st=1 conf:fluid-ng-front,fluid-ng-limites)
vrai "serveur existant, nommé, état partiel (status 1) : rejoué pour le réparer" grep -q 'OFF=non' <<<"$out"
out=$(etape mark pkg=installed conf:fluid-ng-front,fluid-ng-limites)
vrai "fresh, nommé par l'administrateur : la boucle l'allume (actives), first_on ne le refait pas" bash -c "grep -q 'ARGS=--defauts actives OFF=non JOURNAL=\$' <<<\"\$1\"" _ "$out"
vrai "le dispatch : install laisse la marque, configure la lit (limites_begin) et la termine" bash -c "grep -q '^    install) .*install_done && limites_mark' \"$INST\" && grep -q '^    configure) .*limites_begin && configure_window && { configure_ev || window_left; } && limites_consume' \"$INST\""
vrai "l'upgrade met fin à la marque après son configure, sans limites_begin" bash -c "[ \$(grep -c '^    configure && limites_consume && configure_gen_write\$' \"$INST\") = 1 ] && [ \$(grep -c 'limites_begin' \"$INST\") = 3 ]"
vrai "status dit le module allumé hors de MODULES (module_status)" grep -q '|| ! pkg_installed "\$LIMITES_MODULE" || module_status "\$LIMITES_MODULE"' "$INST"
vrai "la route des services met fin à la marque une fois les services sains" bash -c "grep -A3 'transition_remove \"\$FU_DIR\"; say' \"$INST\" | grep -q '^        limites_consume\$'"
vrai "son nom n'est pas dans MODULE_NAMES" bash -c "! (source '$T/fonctions.sh' 2>/dev/null; [[ \" \$MODULE_NAMES \" == *' limites '* ]])"

echo "== 6. les classes de l'administrateur avant la mise à jour (A12 c4, c5)"
# cls <on|off> <archive: writes|plain> <value of smtpd_restriction_classes>: what limites_classes_alert says and returns, with the fakes
# of the three reads.
cls() {
    ( ON=$1; AR=$2; CL=$3
      dpkg-query() { :; }; apt-cache() { echo "  Candidate: (none)"; }
      source "$T/fonctions.sh" 2> /dev/null
      declare -F limites_classes_alert > /dev/null || { echo "FONCTION ABSENTE"; exit 0; }
      limites_cbpolicyd_on() { [ "$ON" = on ]; }
      limites_classes() { printf '%s\n' "$CL"; }
      limites_archive_class() { [ "$AR" = writes ]; }
      say() { echo "say: $*"; }
      limites_classes_alert; echo "rc=$?" )
}
out=$(cls on writes fluidng_policy_sasl); vrai "la seule classe du module : silence, 0" test "$out" = "rc=0"
out=$(cls on writes ""); vrai "aucune classe : silence, 0" test "$out" = "rc=0"
out=$(cls on plain "maclasse, fluidng_policy_sasl"); vrai "archive qui n'écrit pas la classe, une classe de l'administrateur : ALERT qui la nomme, 0, sans dire qu'elle se perd" bash -c "grep -q 'ALERT postfix: cbpolicyd is on and smtpd_restriction_classes names maclasse;' <<<\"\$1\" && ! grep -q 'names .*fluidng_policy_sasl' <<<\"\$1\" && grep -q '^rc=0' <<<\"\$1\" && ! grep -q 'lost' <<<\"\$1\"" _ "$out"
out=$(cls on writes "maclasse, fluidng_policy_sasl"); vrai "archive qui écrit la classe, une classe de l'administrateur : refus (1), qui la nomme" bash -c "grep -q 'names maclasse and cbpolicyd is on' <<<\"\$1\" && grep -q '^rc=1' <<<\"\$1\"" _ "$out"
out=$(cls off writes "maclasse"); vrai "cbpolicyd éteint : silence, 0 (rien ne l'écrit)" test "$out" = "rc=0"
# The real limites_archive_class, on a small archive of two packages built here (dpkg-deb), with a fake of dpkg-query -S.
if command -v dpkg-deb > /dev/null; then
    for v in avec sans grand; do
        d=$T/arch-$v; mkdir -p "$d/packages" "$T/b-$v/DEBIAN" "$T/b-$v/opt/zimbra/conf"
        printf 'Package: zimbra-core\nVersion: 1\nArchitecture: all\nMaintainer: x <x@x>\nDescription: essai\n' > "$T/b-$v/DEBIAN/control"
        if [ $v = avec ]; then echo 'POSTCONF smtpd_restriction_classes fluidng_policy_sasl' > "$T/b-$v/opt/zimbra/conf/zmconfigd.cf"
        elif [ $v = grand ]; then { echo 'POSTCONF smtpd_restriction_classes fluidng_policy_sasl'; head -c 4000000 /dev/zero | tr '\0' 'x' | fold -w 78; } > "$T/b-$v/opt/zimbra/conf/zmconfigd.cf"
        else echo 'POSTCONF smtpd_helo_required yes' > "$T/b-$v/opt/zimbra/conf/zmconfigd.cf"; fi
        chmod -R go+rX "$T/b-$v"; chmod 755 "$T/b-$v/DEBIAN"   # the essay runs under umask 077
        dpkg-deb --build "$T/b-$v" "$d/packages/zimbra-core_1_all.deb" > /dev/null 2>&1 || nok "l'archive d'essai ne se construit pas"
    done
    arch() { ( AD=$1; dpkg-query() { echo "zimbra-core: /opt/zimbra/conf/zmconfigd.cf"; }; apt-cache() { :; }
               source "$T/fonctions.sh" 2> /dev/null; ARCHIVE_DIR=$AD; limites_archive_class; echo "rc=$?" ); }
    vrai "limites_archive_class : l'archive dont le zmconfigd.cf écrit la classe : oui" test "$(arch "$T/arch-avec")" = "rc=0"
    vrai "limites_archive_class : un fichier de 4 Mo, la classe à la ligne 1 (grep -q sort avant la fin de tar, sous pipefail) : oui" test "$(arch "$T/arch-grand")" = "rc=0"
    vrai "limites_archive_class : l'archive dont il ne l'écrit pas : non" test "$(arch "$T/arch-sans")" = "rc=1"
    mkdir -p "$T/arch-vide/packages"
vrai "limites_archive_class : une archive sans le paquet : non" test "$(arch "$T/arch-vide")" = "rc=1"
else
    echo "ok    (dpkg-deb absent : limites_archive_class non jouée ici)"
fi
vrai "upgrade_checks refuse sur le retour 1" grep -q '^    limites_classes_alert || ok=0$' "$INST"

echo "modules-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
