#!/bin/bash
# Essays of the installer's gestures towards fluid-ng-migrer (D.1, step S7 of the renaming): migrer_prepare, migrer_after,
# migrer_back_* of fluid-ng-installer, the text read from the script itself (all before its dispatch), with fakes of the
# migrator, dpkg-query, apt-cache and apt-get. What is checked:
#  - the order: the package alone, then « global », and FLUIDNG_MIGRER_FENETRE=mailbox-arrete is in the environment of both;
#  - code 1 of the migrator: the route stops, its message said as it is; code 2: stops, says how to go on;
#  - after apt: « apres <module> » for each fluid-ng module installed (not the migrator, not a -config), the names renewed;
#  - the way back: « retour <module> » for each, then « retour global »;
#  - no migrator offered nor installed, modules of before installed, the renaming's generation offered: refused;
#  - no migrator and nothing of the renaming: nothing done, nothing refused.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/migrer-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/migrer-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « migrer-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
# run <scenario> <function and args…>: in a subshell, the fakes laid by the scenario; the trace in $T/trace, the said in $T/dit
run() {
    local sc=$1; shift
    : > "$T/trace"; : > "$T/dit"
    ( source "$T/fonctions.sh" 2> /dev/null
      LOG=$T/log; : > "$LOG"; D=$T/d; mkdir -p "$D"
      say() { echo "$*" >> "$T/dit"; }
      fail() { echo "FAIL $*" >> "$T/dit"; exit 3; }
      MIGRER_BIN=fluid-ng-migrer; MIGRER_HAVE=1; MIGRER_OFFERED=1; FLUID_OFFERED=1; MIGRER_RC=0; MODULE_PREFIX=fluid-ng; OLD_INSTALLED=; NEW_INSTALLED="fluid-ng-migrer fluid-ng-front fluid-ng-admin fluid-ng-admin-config"
      eval "$sc"
      migrer_have() { [ "$MIGRER_HAVE" = 1 ]; }
      migrer_offered() { [ "$MIGRER_OFFERED" = 1 ]; }
      fluid_ng_offered() { [ "$FLUID_OFFERED" = 1 ]; }
      fluid-ng-migrer() { echo "migrer $* env=${FLUIDNG_MIGRER_FENETRE:-}" >> "$T/trace"; echo "message du migrateur"; return "${MIGRER_RC}"; }
      apt-get() { echo "apt-get $* env=${FLUIDNG_MIGRER_FENETRE:-}" >> "$T/trace"; MIGRER_HAVE=1; return 0; }
      dpkg-query() { case "$*" in *zcs-ng-*) for p in $OLD_INSTALLED; do echo "$p ${ST:-ii} "; done ;; *fluid-ng-*) for p in $NEW_INSTALLED; do echo "$p ${ST:-ii} "; done ;; esac; }
      as_zimbra() { echo "zimbra $*" >> "$T/trace"; }
      module_generation_refresh() { echo refresh >> "$T/trace"; }
      "$@" )
}

echo "== 1. l'ordre : le paquet seul, puis global, dans la fenêtre"
run 'MIGRER_HAVE=0' migrer_prepare "$T/d"; rc=$?
vrai "code 0" test $rc = 0
vrai "apt-get install fluid-ng-migrer, seul, la fenêtre dite" grep -q '^apt-get .*install --no-install-recommends fluid-ng-migrer env=mailbox-arrete$\|^apt-get .*install .*fluid-ng-migrer env=$' "$T/trace"
vrai "puis global, FLUIDNG_MIGRER_FENETRE=mailbox-arrete" grep -q '^migrer global env=mailbox-arrete$' "$T/trace"
vrai "dans cet ordre" bash -c "[ \"\$(sed -n 1p '$T/trace' | cut -c1-7)\" = apt-get ] && [ \"\$(sed -n 2p '$T/trace' | cut -c1-14)\" = 'migrer global ' ]"
run 'MIGRER_HAVE=1' migrer_prepare "$T/d"
vrai "déjà posé : pas d'apt, global seul" bash -c "! grep -q apt-get '$T/trace' && grep -q '^migrer global' '$T/trace'"

echo "== 2. les codes du global"
run 'MIGRER_RC=1' migrer_prepare "$T/d"; rc=$?
vrai "code 1 : la route s'arrête" test $rc = 3
vrai "… son message est dit tel quel" grep -q 'message du migrateur' "$T/dit"
run 'MIGRER_RC=2' migrer_prepare "$T/d"; rc=$?
vrai "code 2 : la route s'arrête, relancer ou retour global" bash -c "[ $rc = 3 ] && grep -q 'retour global' '$T/dit'"

echo "== 3. après apt : apres, module par module"
run '' migrer_after "$T/d"
vrai "génération renouvelée d'abord" bash -c "[ \"\$(sed -n 1p '$T/trace')\" = refresh ]"
vrai "apres fluid-ng-front et fluid-ng-admin" bash -c "grep -q '^migrer apres fluid-ng-front ' '$T/trace' && grep -q '^migrer apres fluid-ng-admin ' '$T/trace'"
vrai "ni le migrateur ni un -config" bash -c "! grep -q 'apres fluid-ng-migrer' '$T/trace' && ! grep -q 'apres fluid-ng-admin-config' '$T/trace'"
run 'ST=hi' migrer_after "$T/d"
vrai "paquets tenus (« hi ») : apres fluid-ng-front et fluid-ng-admin comme à « ii »" bash -c "grep -q '^migrer apres fluid-ng-front ' '$T/trace' && grep -q '^migrer apres fluid-ng-admin ' '$T/trace'"
run 'MIGRER_RC=2' migrer_after "$T/d"; rc=$?
vrai "code 2 d'un module : la route s'arrête" test $rc = 3

echo "== 4. le retour"
run '' migrer_back_modules "$T/d"
vrai "retour fluid-ng-front et fluid-ng-admin" bash -c "grep -q '^migrer retour fluid-ng-front ' '$T/trace' && grep -q '^migrer retour fluid-ng-admin ' '$T/trace'"
run '' migrer_back_global "$T/d"
vrai "retour global" grep -q '^migrer retour global ' "$T/trace"

echo "== 4b. la fenêtre des modules : un seul arrêt de mailboxd"
run '' migrer_window_open "$T/d"
vrai "mailboxd arrêté, la variable posée" grep -q 'zimbra zmmailboxdctl stop' "$T/trace"
run '' bash -c 'true'
run '' eval 'migrer_window_open "$T/d"; apt-get install x; migrer_after "$T/d"; migrer_window_close "$T/d"'
vrai "stop, apt dans la fenêtre, apres, start, dans cet ordre" bash -c "l() { grep -n -E \"\$1\" '$T/trace' | head -n1 | cut -d: -f1; }; [ \$(l 'ctl stop') -lt \$(l 'apt-get install x env=mailbox-arrete') ] && [ \$(l 'apt-get install x') -lt \$(l 'migrer apres') ] && [ \$(l 'migrer apres') -lt \$(l 'ctl start') ]"
run 'MIGRER_HAVE=0' migrer_window_open "$T/d"
vrai "sans migrateur : rien arrêté" bash -c "! grep -q zimbra '$T/trace'"

echo "== 5. le migrateur est ôté"
run 'MIGRER_HAVE=0; MIGRER_OFFERED=0; MODULE_PREFIX=zcs-ng; OLD_INSTALLED="zcs-ng-front"' migrer_prepare "$T/d"; rc=$?
vrai "modules d'avant posés, renommage offert, plus de migrateur : refusé" bash -c "[ $rc = 3 ] && grep -q 'direct upgrade' '$T/dit'"
run 'MIGRER_HAVE=0; MIGRER_OFFERED=0; FLUID_OFFERED=0; MODULE_PREFIX=zcs-ng; OLD_INSTALLED="zcs-ng-front"' migrer_prepare "$T/d"; rc=$?
vrai "génération d'avant, le renommage non offert : rien fait, rien refusé (code 1)" bash -c "[ $rc = 1 ] && ! grep -q . '$T/trace'"

echo "== 6. le migrateur est lancé par son chemin, hors de tout PATH (l'essai de la GA 134 sur la copie : « command not found », code 127)"
mkdir -p "$T/usr"
printf '#!/bin/sh\necho "migrer reel $*" >> "%s"\nexit 0\n' "$T/trace" > "$T/usr/fluid-ng-migrer"; chmod 755 "$T/usr/fluid-ng-migrer"
: > "$T/trace"
( source "$T/fonctions.sh" 2> /dev/null
  say() { :; }; fail() { echo "FAIL $*" >> "$T/dit"; exit 3; }
  MIGRER_BIN=$T/usr/fluid-ng-migrer
  migrer_run "$T/l" global ); rc=$?
vrai "migrer_run lance le fichier que MIGRER_BIN nomme, sans fonction ni PATH : code 0" bash -c "[ $rc = 0 ] && grep -q 'migrer reel global' '$T/trace'"
vrai "le chemin du paquet est celui par défaut" grep -qF 'MIGRER_BIN=${MIGRER_BIN:-/usr/lib/fluid-ng/fluid-ng-migrer}' "$T/fonctions.sh"
( source "$T/fonctions.sh" 2> /dev/null; MIGRER_BIN=$T/usr/fluid-ng-migrer; migrer_have ); rc=$?
vrai "migrer_have : vrai pour un fichier exécutable" test "$rc" = 0
( source "$T/fonctions.sh" 2> /dev/null; MIGRER_BIN=$T/usr/absent; migrer_have ); rc=$?
vrai "migrer_have : faux sans fichier" test "$rc" != 0

echo "migrer-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
