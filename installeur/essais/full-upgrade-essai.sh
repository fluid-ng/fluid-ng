#!/bin/bash
# Tests 1 and 2 of fluid-ng-installer full-upgrade (docs/installeur.md, 'A single command: full-upgrade'), on fakes.
# 1: each row of the design's two tables (what the command runs; the stop and the resumption), with the exact sentence
# expected, the three cases of step 2 (k1) and the stopped command's last message said again (k2) among them. 2: nothing
# changed until 0c has « oui ». The installer's functions are read from the script itself (all before its dispatch),
# with its paths moved into a work directory. The fakes: the installer (check, prepare-upgrade, upgrade, status, from
# scenario files), migration-11.4.sh (check, before, after, status, on a small world: mark, cold copy, my.cnf's copy,
# server), systemd-run (which runs the unit's part in the background, as the unit would), systemctl, nft, dpkg-query.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/full-upgrade-essai.sh
# Needs bash 4.3 or later, coreutils, util-linux (flock), awk, sed, grep. One line per check, « ok … » or « ÉCHEC … »,
# then « full-upgrade-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer; REAL_MIG=$R/outils/mariadb/migration-11.4.sh
for f in "$INST" "$REAL_MIG"; do [ -f "$f" ] || { echo "ÉCHEC $f absent"; exit 1; }; done
command -v flock > /dev/null || { echo "ÉCHEC flock absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export ESSAI_T=$T
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
W=$T/w; B=$T/bin; S=$T/etat-installeur
FAUX=$B/faux-installeur; MIG=$B/fausse-migration; CONF=$T/zcs-ng.conf
FUC="$FAUX full-upgrade $CONF"; LU="$FAUX full-upgrade --lu $CONF"; REOPEN="$FAUX reopen $CONF"
P1=$S/maj/p1
mkdir -p "$B" "$T/zimbra/bin" "$T/zimbra/conf" "$T/tmp"
: > "$T/zimbra/bin/zmcontrol"; chmod 700 "$T/zimbra/bin/zmcontrol"; : > "$T/zimbra/conf/localconfig.xml"
# The GA's archive: readable, its one .deb not a package. The route services reads in it no installed zimbra-core: the
# route complète, whose step 0 these essais play.
mkdir -p "$T/a/zcs-essai/packages"; echo "pas un paquet" > "$T/a/zcs-essai/packages/zimbra-core.deb"
tar czf "$T/archive.tgz" -C "$T/a" zcs-essai; rm -rf "$T/a"; : > "$CONF"
SUM=$(sha256sum "$T/archive.tgz" | cut -d' ' -f1)

# The installer's paths and answers, after its functions; the clock of the launches' directories, one a call.
cat > "$T/reglages.sh" <<EOF
STATE=$S; UPG=$S/maj; UPG_STATE=$S/maj/etat; LOG=$T/installeur.log; INSTALL_TIMERS=$S/apt-minuteries
FU_BASE=$S/full-upgrade; FU_MDB_WORK=$W/mdb; MDB_MARK=$W/marque; MAINT_RULES=$W/maintenance.nft; ZIMBRA=$T/zimbra
FU_SELF=$FAUX; FU_CONF=$CONF; FU_MIG=\${FU_MIG_ESSAI:-$MIG}; conf=$CONF; SV_TMP=$T/tmp
SV_TRACE=$S/services-en-cours; CONFIGURE_GEN_FILE=$S/configure-gen
ROLE=""; FIREWALL=yes; MODULES=""; OPEN_CONSOLE=""; ADMIN_NETWORKS=""
ARCHIVE=\${ARCHIVE_FU_ESSAI:-$T/archive.tgz}; ARCHIVE_SHA256=\${ARCHIVE_SHA256_ESSAI:-$SUM}
ZCSPLUS_ADDONS=\${ZCSPLUS_ADDONS_ESSAI:-}; ORPHAN_ZIMLETS=\${ORPHAN_ZIMLETS_ESSAI:-}; FU_OPT=\${FU_OPT_ESSAI:-}
PATH=$B:\$PATH
fu_stamp() { local n; n=\$(( \$(cat $W/horloge 2>/dev/null || echo 0) + 1 )); echo \$n > $W/horloge; printf '20261124-%06d\n' \$n; }
if [ -n "\${TTY_ESSAI:-}" ]; then fu_tty() { true; }; fi
EOF

# The installer: line 1 of W/scen/<command>, the KEY=value to set in etat (« - »: none); line 2, the code; the rest,
# the output. Each call noted in W/appels, with « verrou » when run under the lock.
cat > "$FAUX" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w; E=$ESSAI_T/etat-installeur/maj/etat
echo "$1${FLUIDNG_INSTALLER_VERROU:+ verrou}" >> "$W/appels"
[ -z "${FLUIDNG_INSTALLER_ROUTE:-}" ] || echo "$1 $FLUIDNG_INSTALLER_ROUTE" >> "$W/routes"
f=$W/scen/$1
[ -f "$f" ] || { echo "faux : pas de scénario pour $1"; exit 99; }
kv=$(sed -n 1p "$f")
if [ "$kv" != - ]; then
    mkdir -p "${E%/*}"
    for a in $kv; do k=${a%%=*}; { grep -v "^$k=" "$E" 2>/dev/null; echo "$a"; } > "$E.n"; mv "$E.n" "$E"; done
fi
tail -n +3 "$f"
exit "$(sed -n 2p "$f")"
EOF
# migration-11.4.sh: status read from the world, its lines as cmd_status writes them (checked below against the real
# one); check, before and after by W/scen/mig-<command>.
cat > "$MIG" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w; M=$W/mdb
echo "migration $1" >> "$W/appels"
s=$(cat "$W/scen/mig-$1" 2>/dev/null)
fin() { mkdir -p "$M"; echo "$2" > "$M/$1.fin"; echo; echo "$2"; }
case $1/$s in
    status/*)
        echo "zimbra-mariadb : 10.1.48 ; serveur : $(if [ -e "$W/serveur" ]; then echo en marche; else echo arrêté; fi)"
        if [ ! -e "$W/marque" ]; then echo "marque : aucune"
        elif [ "$(cat "$W/marque")" = valide ]; then echo "marque : valide"
        else echo "marque : non valide, MDB_DATADIR plus récent qu'elle"; fi
        echo "my.cnf : sql_mode = X, explicit_defaults_for_timestamp = 0 ; copie .pre-mariadb-11.4 $([ -e "$W/my.cnf.pre" ] && echo présente || echo absente)"
        if [ -d "$M" ]; then
            echo "$M : 1,0G, copie froide $([ -d "$M/copie-10.1" ] && echo présente || echo absente)"
            for f in before after abandon; do [ -f "$M/$f.fin" ] && echo "   $f : $(cat "$M/$f.fin")"; done
        else echo "$M : absent"; fi
        exit 0 ;;
    check/echec) echo "ÉCHEC une copie froide existe déjà"; echo; echo "échec check : 1 ÉCHEC, 0 ALERT"; exit 1 ;;
    check/*) echo "pas de marque"; echo; echo "ok check : 0 ALERT"; exit 0 ;;
    before/controles)
        echo "ARRÊT : pas de mysql_upgrade_info : prepare-upgrade l'écrit avant d'arrêter Zimbra, lancez-le d'abord"; echo
        echo "arrêt before : pas de mysql_upgrade_info : prepare-upgrade l'écrit avant d'arrêter Zimbra, lancez-le d'abord"; exit 1 ;;
    before/milieu) touch "$W/my.cnf.pre" "$W/serveur"; fin before "arrêt before : zminiutil sur /opt/zimbra/conf/my.cnf"; exit 1 ;;
    before/*)
        mkdir -p "$M/copie-10.1"; touch "$W/my.cnf.pre"; echo valide > "$W/marque"
        [ "$s" != alerte ] || echo "ALERT sql_mode de la 10.1 : « X », pas celui de zmmycnf (Y) : un administrateur l'a changé, c'est le sien qui est écrit"
        fin before "ok before : 10.1 arrêtée lentement, copie froide vérifiée, marque posée ; lancez maintenant fluid-ng-installer upgrade, sans redémarrer la machine ni démarrer Zimbra"; exit 0 ;;
    after/echec) fin after "échec after : 1 ÉCHEC, 0 ALERT ; ne pas rouvrir : le retour est l'instantané (docs/migration-mariadb-11.4.md, 'Rollback')"; exit 1 ;;
    after/*)
        echo "ALERT mailbox.log depuis le démarrage : 3 ligne(s) d'erreur SQL, à lire"; rm -f "$W/marque"
        fin after "ok after : MariaDB 11.4.4, 1 ALERT à lire ; fluid-ng-installer reopen est le point sans retour"; exit 0 ;;
esac
echo "fausse migration : $1 inconnu"; exit 99
EOF
# systemd-run: its arguments kept; the unit's part run in the background, its output appended to sortie.log, as the
# unit would. « refus »: systemd-run fails; « meurt »: the unit ends without its code.
cat > "$B/systemd-run" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
printf '%s\n' "$@" > "$W/systemd-run.args"
s=$(cat "$W/scen/systemd-run" 2>/dev/null)
[ "$s" != refus ] || exit 1
d=""; for a; do case $a in --setenv=FLUIDNG_FULL_UPGRADE_DIR=*) d=${a#--setenv=FLUIDNG_FULL_UPGRADE_DIR=} ;; esac; done
if [ "$s" = meurt ]; then
    bash -c 'sleep 1; echo "(unité tuée)"' >> "$d/sortie.log" 2>&1 < /dev/null &
else
    FLUIDNG_FULL_UPGRADE_DIR=$d bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; full_upgrade_unit' \
        "$ESSAI_T/bin/faux-installeur" "$ESSAI_T" >> "$d/sortie.log" 2>&1 < /dev/null &
fi
echo $! > "$W/unite.pid"
EOF
# systemctl show -p ActiveState --value: active while the fake unit's process lives, or as W/etat-unite says. Any other
# call noted in W/systemctl-appels; reset-failed fails when W/scen/reset-failed says « refus ».
cat > "$B/systemctl" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
if [ "$1" = show ]; then
    p=$(cat "$W/unite.pid" 2>/dev/null)
    if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo active; else cat "$W/etat-unite" 2>/dev/null || echo inactive; fi
    exit 0
fi
echo "$*" >> "$W/systemctl-appels"
[ "$1" != reset-failed ] || [ "$(cat "$W/scen/reset-failed" 2>/dev/null)" != refus ] || exit 1
exit 0
EOF
printf '#!/bin/bash\nexit 1\n' > "$B/nft"
cat > "$B/dpkg-query" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
case "$*" in
    *zimbra-mariadb*) echo "ii $(cat "$W/mariadb" 2>/dev/null || echo 10.1.48-1zimbra8.7b4.UBUNTU22+zcsng2)" ;;
    *'${Package}'*) echo "ii  zimbra-core"; [ ! -e "$W/zcsplus" ] || echo "ii  zcsplus-chat" ;;
esac
EOF
chmod 700 "$B"/*

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 14; fi; }
has() { grep -qxF -- "$1" "$T/out"; }                   # a whole line of the output
hasall() { local l; for l; do has "$l" || { echo "      absente : $l"; return 1; }; done; }
lacks() { ! grep -qF -- "$1" "$T/out"; }
same() { [ "$(cat "$1" 2>/dev/null)" = "$2" ] || { echo "      $1 :"; sed 's/^/      | /' "$1" 2>/dev/null; return 1; }; }
called() { same "$W/appels" "$1"; }                     # the fakes called, in order
rcis() { [ "$RC" = "$1" ]; }
nounit() { [ ! -e "$W/systemd-run.args" ]; }
# order <file> <prefix>...: each prefix begins a line of the file, below the one before.
order() {
    local f=$1 prev=0 n p; shift
    for p; do
        n=$(grep -nF -- "$p" "$f" | awk -F: -v m="$prev" '$1 > m { print $1; exit }')
        [ -n "$n" ] || { echo "      introuvable après la ligne $prev : $p"; return 1; }
        prev=$n
    done
}
last() { compgen -G "$S/full-upgrade/*" | LC_ALL=C sort | tail -n 1; }
scen() { local c=$1 kv=$2 rc=$3; shift 3; { echo "$kv"; echo "$rc"; printf '%s\n' "$@"; } > "$W/scen/$c"; }
mscen() { echo "$2" > "$W/scen/mig-$1"; }
etat() { mkdir -p "$S/maj"; printf '%s\n' "$@" > "$S/maj/etat"; }
again() { : > "$W/appels"; rm -f "$W/systemd-run.args" "$W/unite.pid"; } # a relaunch: calls and unit counted anew
# fu <answers> [VAR=value...]: full-upgrade at the terminal as the dispatch calls it ($0 is the installer); the answers
# on its standard input; output in $T/out, code in RC. It returns once the fake unit has ended, as at the terminal.
fu() {
    local a=$1; shift
    [ "${ESSAI_RETARD_FU:-0}" = 0 ] || sleep "$ESSAI_RETARD_FU" # a loaded machine, played: the checks must not depend on how long a step takes
    printf '%b' "$a" > "$T/reponses"
    env "$@" bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; set +e; full_upgrade' "$FAUX" "$T" < "$T/reponses" > "$T/out" 2>&1
    RC=$?
}
A0="ALERT memory: 4000 MB; the zcs-ng-convert service can take 1500 more, 9500 MB advised"
A1="ALERT paquets sans source : 1 zimbra-* installé(s) qu'aucune source apt ne porte, hors de la GA : zimbra-vieux"
AS="ALERT sql_mode de la 10.1 : « X », pas celui de zmmycnf (Y) : un administrateur l'a changé, c'est le sien qui est écrit"
ASQL="ALERT mailbox.log depuis le démarrage : 3 ligne(s) d'erreur SQL, à lire"
AOUV="ALERT accès : fermeture de mise à jour voulue depuis hier (état « done »), mais sa table n'est pas chargée : l'accès est OUVERT. « systemctl restart fluid-ng-maintenance.service » la recharge"
READY="ready: Zimbra stopped, access closed. Take the machine's snapshot now, then:"
BEFORE_OK="ok before : 10.1 arrêtée lentement, copie froide vérifiée, marque posée ; lancez maintenant fluid-ng-installer upgrade, sans redémarrer la machine ni démarrer Zimbra"
N1="The way back on this route is the snapshot of the machine taken before this command, VM running with its memory (or VM powered off). Going back to it loses everything the accounts did between it and the closure: mail received and sent, calendar, settings, passwords."
N2="full-upgrade: on this route, the snapshot that counts is 'snap-1', the one given to full-upgrade; there is nothing to type, the rest runs on its own."
SNAP_N2="On this route, the snapshot that counts is 'snap-1', the one given to full-upgrade."
ABANDON="The first part of the MariaDB migration was left half done. Nothing is done on its own; in this order: $MIG abandon; then $MIG cleanup --force, which also erases the migration's logs and .fin files ($W/mdb); then $FUC"
# A new world: no state, no launch; the scenarios of a plain run, without a jump of MariaDB (MDB empty).
monde() {
    rm -rf "$W" "$S"; mkdir -p "$W/scen" "$S"; : > "$S/verrou"
    scen check - 0 "système : faux" "$A0"
    scen prepare-upgrade "ETAT=prepare DIR=$P1 FERME=hier MDB=" 0 "$A0" "$READY" "  x upgrade"
    scen upgrade "ETAT=fait FAIT=maintenant" 0 "Upgrade done. Checks:"
    scen status - 1 "services : tous en marche" "accès : fermeture de mise à jour depuis hier (état « done ») : ADMIN_NETWORKS"
}
mdb() { scen prepare-upgrade "ETAT=prepare DIR=$P1 FERME=hier MDB=10.1→11.4" 0 "$A0" "$READY"; mscen before ok; mscen after ok; }
step() { echo "full-upgrade stopped at step $1 ($2). Its last message (whole output: $3/pas-$1.log):"; }

# --- the fake follows the real one ------------------------------------------------------------------------------------
check "P1 la fausse migration écrit son status comme cmd_status" \
    grep -qF 'serveur : $(if [ -n "$(server_pids)" ]; then echo en marche; else echo arrêté; fi)' "$REAL_MIG"
check "P2 marque : valide / aucune, comme cmd_status" \
    bash -c "grep -qF 'say \"marque : valide\"' '$REAL_MIG' && grep -qF 'say \"marque : aucune\"' '$REAL_MIG'"
check "P3 copie de my.cnf et copie froide, comme cmd_status" bash -c "grep -qF 'copie .pre-mariadb-11.4 \$([ -f \"\$MYCNF.pre-mariadb-11.4\" ] && echo présente || echo absente)' '$REAL_MIG' && grep -qF 'copie froide \$([ -d \"\$COPY\" ] && echo présente || echo absente)' '$REAL_MIG'"
check "P4 MDB_WORK par défaut, celui où full-upgrade lit les .fin" grep -qF 'W=${MDB_WORK:-/var/tmp/migration-mariadb-11.4}' "$REAL_MIG"
check "P5 les ALERT de tête existent : erreur SQL (after), second facteur, OUVERT (status)" bash -c "grep -qF \"ligne(s) d'erreur SQL\" '$REAL_MIG' && grep -qF 'second factor not enforced' '$INST' && grep -qF \"access is OPEN\" '$INST'"
fu_lead_reads() { local lead; lead=$(sed -n "s/^FU_LEAD='\(.*\)'$/\1/p" "$INST")
  [ -n "$lead" ] && grep -qF 'is OPEN $1' "$INST" && grep -qF 'will be OPEN $1' "$INST" && grep -qE "$lead" <<<"7073 is OPEN to the network" \
    && grep -qE "$lead" <<<"7073 will be OPEN to the network"; }
check "P5b les deux ALERT de la passerelle MCP (« is OPEN », « will be OPEN ») passent FU_LEAD, donc vont en tête du bilan" fu_lead_reads
check "P6 la valeur par défaut de full-upgrade est celle de la migration" grep -qxF 'FU_MDB_WORK=/var/tmp/migration-mariadb-11.4' "$INST"

# --- Q5: the line of status with FIREWALL=non; after its list, the end of the line of externe (n1) -----------------
I5="389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233"
EXT="firewall: external (declared): upstream,"
# fw <ROLE> <OPEN_CONSOLE> <ADMIN_NETWORKS> <function>: what the installer says, with FIREWALL=non
fw() {
    bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; FIREWALL=no ROLE=$2 OPEN_CONSOLE=$3 ADMIN_NETWORKS=$4
        OFFICE_CLIENTS=192.0.2.10; "$5"' "$FAUX" "$T" "$@" 2>&1
}
fw "" no "" firewall_non_line > "$T/out"
check "Q5a ADMIN_NETWORKS vide : la liste, puis 7071 et 9071 à personne" same "$T/out" "FIREWALL=no: Zimbra's internal ports (tcp $I5; udp 11211) listen on the network; your firewall must close them; open 7071 and 9071 to nobody (ADMIN_NETWORKS empty)."
( . "$T/fonctions.sh"; FIREWALL=yes; OPEN_CONSOLE=""; ADMIN_NETWORKS=""; ROLE=""
  l=$(firewall_non_line); r=$(firewall_rules); t=$(sed -n 's/.*(tcp \(.*\); udp 11211).*/\1/p' <<<"$l")
  grep -qF "tcp dport { $t } counter drop" <<<"$r" && grep -qF "udp dport 11211 counter drop" <<<"$r" ) > "$T/out" 2>&1
check "Q5b la liste est celle que jette la table de FIREWALL=oui" [ $? = 0 ]
check "Q5c status la dit, avec FIREWALL=non" grep -qF '[ "$FIREWALL" != no ] || say "$(firewall_non_line)"' "$INST"
fw "" no 192.0.2.0/24 firewall_non_line > "$T/out"
check "Q5d ADMIN_NETWORKS : 7071 et 9071 à eux seuls" same "$T/out" "FIREWALL=no: Zimbra's internal ports (tcp $I5; udp 11211) listen on the network; your firewall must close them; open 7071 and 9071 to 192.0.2.0/24 only."
fw "" all 192.0.2.0/24 firewall_non_line > "$T/out"
check "Q5e OPEN_CONSOLE : 9071 à tous, 7071 à ADMIN_NETWORKS" same "$T/out" "FIREWALL=no: Zimbra's internal ports (tcp $I5; udp 11211) listen on the network; your firewall must close them; open 9071 to everyone (OPEN_CONSOLE=all); open 7071 to 192.0.2.0/24 only."
fw office no "" office_firewall_status > "$T/out"
check "Q5f machine office : le relais, puis ce que doit faire le pare-feu" same "$T/out" "firewall: none (FIREWALL=no); the relay admits only OFFICE_CLIENTS, by its own list
FIREWALL=no: no table here; your firewall must open 443 to OFFICE_CLIENTS (192.0.2.10) only and close 8000 to the network."
# The line of externe, word for word as before n1, in its five cases; the line of FIREWALL=non ends as it does.
: > "$T/q5"; : > "$T/q5h"
for c in "office|no||$EXT open 443 to OFFICE_CLIENTS (192.0.2.10) only and close 8000 to the network" \
    "|all|192.0.2.0/24|$EXT close to the network tcp $I5 and udp 11211; open 9071 to everyone (OPEN_CONSOLE=all); open 7071 to 192.0.2.0/24 only" \
    "|all||$EXT close to the network tcp $I5 and udp 11211; open 9071 to everyone (OPEN_CONSOLE=all); open 7071 to nobody (ADMIN_NETWORKS empty)" \
    "|no|192.0.2.0/24|$EXT close to the network tcp $I5 and udp 11211; open 7071 and 9071 to 192.0.2.0/24 only" \
    "|no||$EXT close to the network tcp $I5 and udp 11211; open 7071 and 9071 to nobody (ADMIN_NETWORKS empty)"; do
    IFS='|' read -r r o n want <<<"$c"
    e=$(fw "$r" "$o" "$n" firewall_upstream); f=$(fw "$r" "$o" "$n" firewall_non_line)
    [ "$e" = "$want" ] || echo "externe ($r/$o/$n) : $e" >> "$T/q5"
    e=${e#"$EXT "}; [ "$r" = office ] || e=${e#"close to the network tcp $I5 and udp 11211; "}
    case $f in *"must $e."|*"must close them; $e.") ;; *) echo "non ($r/$o/$n) : $f" >> "$T/q5h" ;; esac
done
cp "$T/q5" "$T/out"
check "Q5g la ligne d'externe, mot pour mot celle d'avant, dans ses cinq cas" [ ! -s "$T/q5" ]
cp "$T/q5h" "$T/out"
check "Q5h celle de FIREWALL=non finit comme elle, dans les cinq cas" [ ! -s "$T/q5h" ]

# --- the dispatch, where it changes nothing -------------------------------------------------------------------------
bash "$INST" > "$T/out" 2>&1; RC=$?
check "U1 l'aide nomme full-upgrade" bash -c "[ $RC = 2 ] && grep -qF 'fluid-ng-installer full-upgrade [--lu|--suivre] <answers file>' '$T/out'"
if [ "$(id -u)" != 0 ]; then
    bash "$INST" full-upgrade --lu "$CONF" > "$T/out" 2>&1; RC=$?
    check "U2 hors root : une phrase, rien d'autre" bash -c "[ $RC = 1 ] && [ \"\$(cat '$T/out')\" = 'full-upgrade runs as root: sudo $INST full-upgrade --lu <answers file>' ]"
fi

# --- test 2, and the refusals of steps 0, 0b and 0c: nothing changed but the launch's directory ----------------------
# The world as a list of files and their sums, the launches' directories, the fakes' call log and clock aside.
world() {
    (cd "$T" && find etat-installeur w zimbra archive.tgz \( -path etat-installeur/full-upgrade -o -path w/appels \
        -o -path w/horloge \) -prune -o -print 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
        if [ -f "$f" ]; then echo "$f $(sha256sum < "$f" | cut -c1-16)"; else echo "$f"; fi; done)
}
monde; world > "$T/avant"
fu 'snap-1\nnon\n' TTY_ESSAI=1
world > "$T/apres"
check "E2a « non » à 0c : refus dit" hasall "ERROR: answer other than 'yes'. Nothing has been changed" "$N1" \
    "ALERT of step 0, to read before continuing:" "  $A0" "Name of this snapshot:" "Snapshot that counts: 'snap-1'." \
    "Type yes to start:" \
    "Then, without asking anything: prepare-upgrade (closing access, backups, stopping Zimbra), migration-11.4.sh before if MariaDB changes major version, upgrade (install.sh, about half an hour), migration-11.4.sh after if MariaDB changes major version, then the report. Access stays closed: reopen is typed separately."
check "E2b « non » : code 1, aucune unité" bash -c "[ $RC = 1 ] && [ ! -e '$W/systemd-run.args' ]"
check "E2c « non » : seules les lectures du pas 0 ont tourné" called "check
migration check"
check "E2d « non » : le système est celui d'avant" diff "$T/avant" "$T/apres"
check "E2e « non » : ni instantané ni départ écrits" bash -c "L=\$(compgen -G '$S/full-upgrade/*'); [ ! -e \"\$L/instantane\" ] && [ ! -e \"\$L/depart\" ]"
monde; fu 'snap-1\noui\n'
check "A1 sans terminal : refus avant toute lecture" bash -c "grep -qxF \"ERROR: full-upgrade waits for 'yes' at the terminal, and there is none (ssh -t; without a terminal, the three commands). Nothing has been changed\" '$T/out' && [ ! -s '$W/appels' ] && [ $RC = 1 ]"
monde; scen check - 1 "memory: 1 MB, at least 8000 are needed" "ERROR: checks failed, nothing has been changed"
fu 'snap-1\noui\n' TTY_ESSAI=1
check "A2 check en échec : son message, puis l'arrêt du pas 0" bash -c "[ $RC = 1 ] && [ ! -e '$W/systemd-run.args' ]" && \
    check "A2 phrases" hasall "ERROR: checks failed, nothing has been changed" "ERROR: step 0: check failed, see above. Nothing has been changed"
monde; mscen check echec; fu 'snap-1\noui\n' TTY_ESSAI=1
check "A3 migration-11.4.sh check en échec" hasall "échec check : 1 ÉCHEC, 0 ALERT" "ERROR: step 0: migration-11.4.sh check failed, see above. Nothing has been changed"
monde; echo 11.4.4-1zimbra.UBUNTU22+zcsng1 > "$W/mariadb"; fu 'snap-1\nnon\n' TTY_ESSAI=1
check "A4 zimbra-mariadb en 11 : pas de check de migration" bash -c "grep -qxF 'MariaDB: zimbra-mariadb 11.4.4, the check of the migration to 11.4 does not apply' '$T/out'" && \
    check "A4 appels : check seul" called "check"
monde; fu 'snap-1\noui\n' TTY_ESSAI=1 ARCHIVE_SHA256_ESSAI=0000
check "A5 empreinte de l'archive" has "ERROR: archive: checksum differs from ARCHIVE_SHA256. Nothing has been changed"
monde; fu 'snap-1\noui\n' TTY_ESSAI=1 FU_MIG_ESSAI=$T/absent/migration-11.4.sh
check "A6 arbre absent" has "ERROR: fluid-ng tree: $T/absent/migration-11.4.sh is missing; full-upgrade runs from the fluid-ng tree (installeur/fluid-ng-installer), which carries the MariaDB migration. Nothing has been changed"
monde; touch "$W/zcsplus"; fu 'snap-1\noui\n' TTY_ESSAI=1 ZCSPLUS_ADDONS_ESSAI=remove
check "A7 zcsplus sans ORPHAN_ZIMLETS : refus, aucune question (0b)" bash -c "grep -qxF \"ERROR: zcsplus: full-upgrade asks no question, and ZCSPLUS_ADDONS or ORPHAN_ZIMLETS is missing from the answers file (docs/migration-zcsplus.md); otherwise, the three commands, which ask for them at the terminal. Nothing has been changed\" '$T/out' && ! grep -qF 'Name of this snapshot' '$T/out'"
monde; touch "$W/zcsplus"; fu 'snap-1\nnon\n' TTY_ESSAI=1 ZCSPLUS_ADDONS_ESSAI=remove ORPHAN_ZIMLETS_ESSAI=keep
check "A8 zcsplus avec les deux réponses : 0b passe" has "zcsplus: ZCSPLUS_ADDONS=remove, ORPHAN_ZIMLETS=keep"
monde; fu '\noui\n' TTY_ESSAI=1
check "A9 nom d'instantané vide" has "ERROR: no snapshot name. Nothing has been changed"
monde; touch "$W/maintenance.nft"; fu 'snap-1\noui\n' TTY_ESSAI=1
check "A10 fermeture sans état" has "ERROR: access is closed for an upgrade with no known state: read this before continuing. Nothing has been changed"
monde; fu 'snap-1\noui\n' TTY_ESSAI=1 MDB_WORK=/ailleurs
check "A11 MDB_WORK ailleurs" has "ERROR: MDB_WORK=/ailleurs: full-upgrade reads the migration in its default directory, $W/mdb; for another one, the three commands. Nothing has been changed"

# --- a whole run, then the report ------------------------------------------------------------------------------------
monde; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "B1 passage entier sans saut de MariaDB : code 0" rcis 0
check "B2 dans l'ordre ; prepare-upgrade et upgrade sous le verrou tenu" called "check
migration check
prepare-upgrade verrou
upgrade verrou
status"
check "B3 l'unité : datée, exec, KillMode=process, entrée fermée, sortie ajoutée, environnement fixé, needrestart suspendu" same "$W/systemd-run.args" "--quiet
--unit=fluid-ng-full-upgrade-20261124-000001
--service-type=exec
-p
KillMode=process
-p
StandardInput=null
-p
StandardOutput=append:$L/sortie.log
-p
StandardError=append:$L/sortie.log
--setenv=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
--setenv=LANG=C.UTF-8
--setenv=HOME=/root
--setenv=NEEDRESTART_SUSPEND=1
--setenv=FLUIDNG_FULL_UPGRADE_DIR=$L
$FAUX
full-upgrade
--unite
$CONF"
check "B4 après prepare-upgrade, l'instantané qui vaut ici (n2)" order "$T/out" "$READY" "$N2"
check "B11 FLUIDNG_INSTALLER_ROUTE=full-upgrade, à upgrade seul (o1)" same "$W/routes" "upgrade full-upgrade"
check "B5 le bilan, dans l'ordre" order "$T/out" "== step 5: report" \
    "None of the three leading ALERT (access OPEN, second factor not enforced, SQL error)." "Durations:" \
    "  step 0, readings: " "  step 1, prepare-upgrade: " "  step 3, upgrade: " "Other ALERT:" "  $A0" "status :" \
    "  services : tous en marche" "Snapshot that counts: 'snap-1'." "Output: $L; run: $P1" \
    "To reopen to everyone (point of no return; access closed since hier):" "  $REOPEN"
check "B6 sans ALERT de tête, pas de rubrique « à lire avant tout »" lacks "ALERT to read before anything else:"
check "B7 sortie.log garde tout ce que le terminal a vu" cmp -s "$T/out" "$L/sortie.log"
check "B8 code de l'unité" same "$L/rc" 0
check "B9 sortie.log en 0600, le répertoire en 0700" bash -c "[ \"\$(stat -c %a '$L/sortie.log')\" = 600 ] && [ \"\$(stat -c %a '$L')\" = 700 ]"
monde; scen status - 1 "$AOUV" "services : tous en marche"
scen check - 0 "$A0" "ALERT administrators: second factor not enforced, zcs-ng-2fa absent (without it, nobody can enrol one)"
fu 'snap-1\noui\n' TTY_ESSAI=1
check "B10 les ALERT de tête passent avant les durées" order "$T/out" "== step 5: report" "ALERT to read before anything else:" \
    "  ALERT administrators: second factor not enforced" "  $AOUV" "Durations:"

# --- with the jump of MariaDB: steps 2 and 4 --------------------------------------------------------------------------
monde; mdb; fu 'snap-1\noui\n' TTY_ESSAI=1
check "C1 saut de MariaDB : code 0" rcis 0
check "C2 before entre prepare-upgrade et upgrade, after ensuite" called "check
migration check
prepare-upgrade verrou
migration status
migration before
upgrade verrou
migration after
status"
check "C3 erreur SQL d'after en tête du bilan" order "$T/out" "== step 5: report" "ALERT to read before anything else:" "  $ASQL" "Durations:" \
    "  step 2, migration-11.4.sh before: " "  step 4, migration-11.4.sh after: " "Other ALERT:"
check "C4 rien à taper entre before et upgrade" has "full-upgrade: upgrade follows, on its own."

# --- step 1 stopped ---------------------------------------------------------------------------------------------------
monde; scen prepare-upgrade - 1 "MariaDB : tables en 10.1" "ERROR: apt simulation failed; seuls la source apt et le pin des paquets gardés au-dessus du dépôt ont pu changer, ceux d'avant sont dans /x/systeme.tgz" "apt timers: put back"
fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "D1 pas 1 avant la fermeture : son dernier message redit, puis la relance (k2)" same "$L/arret" "$(step 1 prepare-upgrade "$L")
  ERROR: apt simulation failed; seuls la source apt et le pin des paquets gardés au-dessus du dépôt ont pu changer, ceux d'avant sont dans /x/systeme.tgz
  apt timers: put back
Nothing is closed. After the fix, rerun: $FUC"
check "D1 code 1, et l'arrêt dit au terminal" bash -c "[ $RC = 1 ] && grep -qxF 'Nothing is closed. After the fix, rerun: $FUC' '$T/out'"
monde; scen prepare-upgrade "ETAT=preparation DIR=$P1 FERME=hier MDB=" 1 "ERROR: zmcontrol stop a échoué, voir /x/arret.log" "minuteries d'apt : gardées suspendues, reopen les remettra"
fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
CLOSED="Access is closed (state 'preparing'). To abandon and reopen: $REOPEN"
check "D2 pas 1, fermeture posée : « l'accès est fermé », reopen" same "$L/arret" "$(step 1 prepare-upgrade "$L")
  ERROR: zmcontrol stop a échoué, voir /x/arret.log
  minuteries d'apt : gardées suspendues, reopen les remettra
$CLOSED"
again; fu ''
check "D2 relance : l'arrêt précédent redit, l'état, la reprise ; rien lancé" bash -c "[ $RC = 1 ] && [ ! -s '$W/appels' ] && [ ! -e '$W/systemd-run.args' ]" && \
    check "D2 relance : phrases" hasall "Previous stop ($L):" "  $CLOSED" "state 'preparing'." "$CLOSED"
monde; scen check - 0 "$A0"; scen prepare-upgrade "ETAT=prepare DIR=$P1 FERME=hier MDB=" 0 "$A0" "$A1" "$READY"
fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "D3 ALERT nouvelle au pas 1 : arrêt avant install.sh ; celle du pas 0 n'y est pas" same "$L/arret" "full-upgrade stopped at step 1 (prepare-upgrade): ALERT absent from step 0, so never read:
  $A1
Access is closed and Zimbra is stopped; install.sh has not run. Read them; then, to continue: $LU
To abandon: $REOPEN"
check "D3 upgrade n'a pas tourné" called "check
migration check
prepare-upgrade verrou"
again; fu '' TTY_ESSAI=1
check "D4 relance sans --lu : refus, l'ALERT redite" bash -c "[ $RC = 1 ] && [ ! -s '$W/appels' ]" && \
    check "D4 phrases" hasall "  $A1" "ERROR: read them; then, to continue: $LU. Nothing has been changed"
again; fu 'oui\n' TTY_ESSAI=1 FU_OPT_ESSAI=--lu
check "D5 relance avec --lu : l'instantané gardé, reprise au pas 3, jusqu'au bilan" bash -c "[ $RC = 0 ]" && \
    check "D5 phrases" hasall "state 'prepared': resuming at step 3 (upgrade)" "Snapshot that counts: 'snap-1'." && \
    check "D5 appels" called "upgrade verrou
status"
again; fu 'oui\n' TTY_ESSAI=1 FU_OPT_ESSAI=--lu
check "D6 --lu sans ALERT en attente : refus" has "ERROR: --lu lifts the stop of a previous run on a new ALERT, and there is none: rerun without --lu. Nothing has been changed"

# --- a relaunch forgets the units of stopped launches --------------------------------------------------
# resets: the reset-failed calls, one a line.
resets() { same <(grep '^reset-failed' "$W/systemctl-appels" 2>/dev/null) "$1"; }
U1=fluid-ng-full-upgrade-20261124-000001
monde; scen check - 0 "$A0"; scen prepare-upgrade "ETAT=prepare DIR=$P1 FERME=hier MDB=" 0 "$A0" "$A1" "$READY"
fu 'snap-1\noui\n' TTY_ESSAI=1; L1=$(last)
check "D7 l'arrêt voulu au pas 1 : son code, 1, écrit" same "$L1/rc" 1
again; echo failed > "$W/etat-unite"; fu 'non\n' TTY_ESSAI=1 FU_OPT_ESSAI=--lu
check "D7 --lu puis « non » : rien d'oublié, rien de lancé" bash -c "[ $RC = 1 ] && [ ! -s '$W/systemctl-appels' ] && [ ! -e '$W/systemd-run.args' ]"
again; fu 'oui\n' TTY_ESSAI=1 FU_OPT_ESSAI=--lu; L2=$(last)
FORGOT="unit $U1, launch stopped (code 1): forgotten by systemd (reset-failed); its files stay in $L1"
check "D7 --lu puis « oui » : l'unité du lancement arrêté oubliée, une fois" resets "reset-failed $U1"
check "D7 dit avant la nouvelle unité, au terminal et dans sortie.log" order "$T/out" "$FORGOT" "== steps 3 to 5 in unit" && \
    check "D7 sortie.log" grep -qxF -- "$FORGOT" "$L2/sortie.log"
check "D7 la suite jusqu'au bilan, code 0" bash -c "[ $RC = 0 ] && [ \"\$(cat '$L2/rc')\" = 0 ]"
check "D7 les fichiers du lancement arrêté restent" bash -c "[ -s '$L1/arret' ] && [ -s '$L1/sortie.log' ] && [ -s '$L1/rc' ]"
# The report alone (step 5): no question, and the unit of the stopped launch forgotten all the same.
monde; etat "ETAT=fait" "DIR=$P1" "FERME=hier" "MDB="
mkdir -p "$S/full-upgrade/20261124-000001"; echo "$U1" > "$S/full-upgrade/20261124-000001/unite"; echo 1 > "$S/full-upgrade/20261124-000001/rc"
echo 1 > "$W/horloge"; echo failed > "$W/etat-unite"; fu ''
check "D7b bilan seul : sans question ni terminal, jusqu'au bout" bash -c "[ $RC = 0 ] && ! grep -qF 'Type yes' '$T/out'" && \
    check "D7b phrase" has "state 'done': resuming at step 5 (report)"
check "D7b l'unité du lancement arrêté oubliée, une fois" resets "reset-failed $U1"
check "D7b dit avant la nouvelle unité" order "$T/out" "unit $U1, launch stopped (code 1): forgotten by systemd (reset-failed); its files stay in $S/full-upgrade/20261124-000001" "== steps 5 to 5 in unit"
# Launches that are not stops of full-upgrade, each alone: code 0 and no code (killed), their units failed; a stop whose
# unit is no longer failed.
monde; etat "ETAT=prepare" "DIR=$P1" "FERME=hier" "MDB="
for n in 1 2; do mkdir -p "$S/full-upgrade/20261124-00000$n"; echo "fluid-ng-full-upgrade-20261124-00000$n" > "$S/full-upgrade/20261124-00000$n/unite"; done
echo 0 > "$S/full-upgrade/20261124-000001/rc"
echo 2 > "$W/horloge"; echo failed > "$W/etat-unite"; fu 'snap-1\noui\n' TTY_ESSAI=1
check "D8a code 0, sans code, unités en échec : rien d'oublié" bash -c "[ $RC = 0 ] && ! grep -q '^reset-failed' '$W/systemctl-appels' 2>/dev/null"
check "D8a rien n'est dit" lacks "forgotten by systemd"
monde; etat "ETAT=prepare" "DIR=$P1" "FERME=hier" "MDB="
mkdir -p "$S/full-upgrade/20261124-000001"; echo "$U1" > "$S/full-upgrade/20261124-000001/unite"; echo 1 > "$S/full-upgrade/20261124-000001/rc"
echo 1 > "$W/horloge"; echo inactive > "$W/etat-unite"; fu 'snap-1\noui\n' TTY_ESSAI=1
check "D8b arrêt dont l'unité n'est plus en échec : rien d'oublié" bash -c "[ $RC = 0 ] && ! grep -q '^reset-failed' '$W/systemctl-appels' 2>/dev/null"
# reset-failed refused: an ALERT, said, and in the report's other ALERT.
monde; etat "ETAT=prepare" "DIR=$P1" "FERME=hier" "MDB="
mkdir -p "$S/full-upgrade/20261124-000001"; echo "$U1" > "$S/full-upgrade/20261124-000001/unite"; echo 1 > "$S/full-upgrade/20261124-000001/rc"
echo 1 > "$W/horloge"; echo failed > "$W/etat-unite"; echo refus > "$W/scen/reset-failed"; fu 'snap-1\noui\n' TTY_ESSAI=1
REFUSED="ALERT unit $U1, launch stopped: systemctl reset-failed refused; the checks will count it as failed since the upgrade"
check "D9 reset-failed refusé : ALERT dite, la suite continue" bash -c "[ $RC = 0 ]" && check "D9 phrase" has "$REFUSED"
check "D9 dans les autres ALERT du bilan" order "$T/out" "== step 5: report" "Other ALERT:" "  $REFUSED" "status :"

# --- step 2 (k1) ------------------------------------------------------------------------------------------------------
monde; mdb; mscen before controles; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "E1 before arrêté à ses contrôles : son dernier message, puis la relance" same "$L/arret" "$(step 2 "migration-11.4.sh before" "$L")
  arrêt before : pas de mysql_upgrade_info : prepare-upgrade l'écrit avant d'arrêter Zimbra, lancez-le d'abord
After the fix, rerun: $FUC"
again; mscen before ok; fu 'oui\n' TTY_ESSAI=1
check "E1 relance : aucun des quatre, before rejoué" bash -c "[ $RC = 0 ] && [ \$(grep -c '^migration before$' '$W/appels') = 1 ]" && \
    check "E1 phrase" has "state 'prepared', MariaDB 10.1→11.4: resuming at step 2 (migration-11.4.sh before)"
monde; mdb; mscen before milieu; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "E2 before arrêté en route : abandon, cleanup --force, relance ; rien fait seul" same "$L/arret" "$(step 2 "migration-11.4.sh before" "$L")
  arrêt before : zminiutil sur /opt/zimbra/conf/my.cnf
$ABANDON"
again; fu 'oui\n' TTY_ESSAI=1
check "E2 relance : refus au terminal, la même phrase ; status seul lu" bash -c "[ $RC = 1 ] && [ ! -e '$W/systemd-run.args' ]" && \
    check "E2 phrase" has "$ABANDON" && check "E2 appels" called "migration status"
monde; mdb; mscen before alerte; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "E3 ALERT nouvelle au pas 2 : arrêt, abandon par la migration puis reopen" same "$L/arret" "full-upgrade stopped at step 2 (migration-11.4.sh before): ALERT absent from step 0, so never read:
  $AS
Access is closed and Zimbra is stopped; install.sh has not run. Read them; then, to continue: $LU
To abandon: $MIG abandon, then $REOPEN"
again; fu 'oui\n' TTY_ESSAI=1 FU_OPT_ESSAI=--lu
check "E3 relance --lu : before fini « ok », marque valide, pas rejoué" bash -c "[ $RC = 0 ] && ! grep -q '^migration before$' '$W/appels'" && \
    check "E3 phrase" has "== step 2: migration-11.4.sh before already done ($BEFORE_OK), mark valid: not replayed"

# --- step 3 -----------------------------------------------------------------------------------------------------------
for s in waiting-install failed-removal failed-check failed-packages failed-configure failed-2fa; do
    monde; scen upgrade "STATE=$s" 1 "ERROR: the survey after is not the one before" "accès toujours fermé. Après correction, relancez $FUC : install.sh ne sera pas rejoué"
    fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
    check "F1 $s : arrêt, la relance de full-upgrade" same "$L/arret" "$(step 3 upgrade "$L")
  ERROR: the survey after is not the one before
  accès toujours fermé. Après correction, relancez $FUC : install.sh ne sera pas rejoué
After the fix, rerun: $FUC"
    again; scen upgrade "ETAT=fait" 0 "Mise à jour faite."; fu 'oui\n' TTY_ESSAI=1
    check "F1 $s : relance au pas 3, jusqu'au bilan" bash -c "[ $RC = 0 ] && grep -qxF 'state '\\''$s'\\'': resuming at step 3 (upgrade)' '$T/out'" && \
        check "F1 $s : appels" called "upgrade verrou
status"
    case $s in
        waiting-install) u="upgrade (waits for install.sh, left running, to end, then judges its run)" ;;
        failed-removal) u="upgrade (removal of the zcsplus packages replayed, then install.sh, about half an hour)" ;;
        *) u="upgrade (resumption after '$s': install.sh is not replayed)" ;;
    esac
    check "F1 $s : la ligne « Ensuite » dit ce que fera upgrade (o2)" \
        has "Then, without asking anything: $u, then the report. Access stays closed: reopen is typed separately."
done
monde; scen upgrade "STATE=failed-install" 1 "ERROR: install.sh a rendu 1, voir /x/install.log" "access still closed. install.sh failed: go back to the snapshot taken after prepare-upgrade (upgrade does not rerun install.sh)"
fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "F2 failed-install : l'instantané, rien d'autre ; lequel vaut ici (n2)" same "$L/arret" "$(step 3 upgrade "$L")
  ERROR: install.sh a rendu 1, voir /x/install.log
  access still closed. install.sh failed: go back to the snapshot taken after prepare-upgrade (upgrade does not rerun install.sh)
Go back to the snapshot 'snap-1'.
$SNAP_N2"
again; fu ''
check "F2 relance : l'état et l'instantané ; rien lancé" bash -c "[ $RC = 1 ] && [ ! -s '$W/appels' ] && [ ! -e '$W/systemd-run.args' ]" && \
    check "F2 phrases" hasall "state 'failed-install'." "Go back to the snapshot 'snap-1'."
etat "ETAT=en-cours" "DIR=$P1" "FERME=hier" "MDB="
again; fu ''
check "F3 en-cours (arrêt brutal) : l'instantané" hasall "state 'in-progress'." "Go back to the snapshot 'snap-1'."

# --- step 4 -----------------------------------------------------------------------------------------------------------
monde; mdb; mscen after echec; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "G1 after en échec : ne pas rouvrir ; l'instantané, ou la relance qui rejoue after" same "$L/arret" "$(step 4 "migration-11.4.sh after" "$L")
  échec after : 1 ÉCHEC, 0 ALERT ; ne pas rouvrir : le retour est l'instantané (docs/migration-mariadb-11.4.md, 'Rollback')
Do not reopen. The way back is the snapshot 'snap-1'; or, after the fix, rerun: $FUC, which replays migration-11.4.sh after
$SNAP_N2"
again; mscen after ok; fu 'oui\n' TTY_ESSAI=1
check "G1 relance : after rejoué, puis le bilan" bash -c "[ $RC = 0 ] && grep -qxF 'state '\\''done'\\'', MariaDB 10.1→11.4: resuming at step 4 (migration-11.4.sh after)' '$T/out'" && \
    check "G1 appels" called "migration after
status"

# --- a boot, a reopen, the report alone -------------------------------------------------------------------------------
monde; etat "ETAT=prepare" "DIR=$P1" "FERME=hier" "MDB="
mkdir -p "$S/full-upgrade/20261124-000001"; echo "$P1" > "$S/full-upgrade/20261124-000001/passage"
echo snap-1 > "$S/full-upgrade/20261124-000001/instantane"; echo fluid-ng-full-upgrade-20261124-000001 > "$S/full-upgrade/20261124-000001/unite"
echo 1 > "$W/horloge"; fu 'oui\n' TTY_ESSAI=1
check "H1 redémarrage après prepare-upgrade : rien n'est reparti, la relance dit l'état et le pas suivant" bash -c "[ $RC = 0 ]" && \
    check "H1 phrases" hasall "state 'prepared': resuming at step 3 (upgrade)" "Snapshot that counts: 'snap-1'." && \
    check "H1 appels" called "upgrade verrou
status"
monde; echo meurt > "$W/scen/systemd-run"; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "H2 unité tuée : le suivi le dit" bash -c "[ $RC = 1 ]" && \
    check "H2 phrase" has "unit fluid-ng-full-upgrade-20261124-000001 ended without writing its code (refused at the lock, stopped, or the machine restarted): see above, $L/sortie.log and 'systemctl status fluid-ng-full-upgrade-20261124-000001'; rerunning full-upgrade says the state and the next step"
monde; echo refus > "$W/scen/systemd-run"; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last)
check "H3 systemd-run refuse : dit, rien lancé" bash -c "[ $RC = 1 ] && grep -qxF 'ERROR: systemd-run refuses unit fluid-ng-full-upgrade-20261124-000001: nothing has been started' '$T/out' && grep -qxF 'ERROR: systemd-run refuses unit fluid-ng-full-upgrade-20261124-000001: nothing has been started' '$L/sortie.log'"
monde; mkdir -p "$S/full-upgrade/20261124-000001"; echo "$S/maj/p0" > "$S/full-upgrade/20261124-000001/passage"
echo snap-0 > "$S/full-upgrade/20261124-000001/instantane"; echo 1 > "$W/horloge"
scen prepare-upgrade - 1 "même GA (110) : install.sh purgerait zimbra-* et les modules ; les correctifs d'une GA passent par apt" "ERROR: upgrade checks failed, nothing has been changed"
fu 'snap-2\noui\n' TTY_ESSAI=1; L=$(last)
check "I1 après reopen : nouveau passage, l'instantané redemandé" bash -c "grep -qxF \"$N1\" '$T/out' && ! grep -qF 'snap-0' '$T/out'"
check "I1 même GA : le refus de prepare-upgrade redit, sa sortie nommée" same "$L/arret" "$(step 1 prepare-upgrade "$L")
  ERROR: upgrade checks failed, nothing has been changed
Nothing is closed. After the fix, rerun: $FUC"
monde; etat "ETAT=fait" "DIR=$P1" "FERME=hier" "MDB="; fu ''
check "J1 fait, sans saut : le bilan seul, sans question ni terminal" bash -c "[ $RC = 0 ] && ! grep -qF 'Type yes' '$T/out'" && \
    check "J1 phrase" has "state 'done': resuming at step 5 (report)" && check "J1 appels" called "status"

# --- the lock, --suivre, the unit's own checks ------------------------------------------------------------------------
# The lock is held until the checks are done (killed below), not for a fixed time: how long fu takes on a loaded machine
# must not matter (before, « sleep 4 » made K1 and K2 depend on the load).
monde; mkdir -p "$S"; flock "$S/verrou" sleep 600 & LK=$!
for _ in $(seq 100); do flock -n "$S/verrou" true || break; sleep 0.1; done # at most 10 s: a lock never taken shows in K1
fu 'snap-1\noui\n' TTY_ESSAI=1
check "K1 verrou pris par une autre commande" has "ERROR: another run of fluid-ng-installer is in progress. Nothing has been changed"
mkdir -p "$S/full-upgrade/20261124-000009"; echo fluid-ng-full-upgrade-20261124-000009 > "$S/full-upgrade/20261124-000009/unite"
echo active > "$W/etat-unite"; fu 'snap-1\noui\n' TTY_ESSAI=1
check "K2 verrou pris par full-upgrade : --suivre" has "ERROR: full-upgrade is already running (unit fluid-ng-full-upgrade-20261124-000009): '$FAUX full-upgrade --suivre $CONF' follows it"
pkill -P "$LK"; wait "$LK" 2>/dev/null # flock runs sleep as its child: the lock goes with it
monde; fu 'snap-1\noui\n' TTY_ESSAI=1; L=$(last); again; fu '' FU_OPT_ESSAI=--suivre; L2=$(last)
check "L1 --suivre sans unité en cours : le dernier passage, entier, sans passage neuf" bash -c "[ \"\$(head -n 1 '$T/out')\" = 'no full-upgrade in progress; the last one, $L/sortie.log:' ] && [ \"\$(tail -n +2 '$T/out')\" = \"\$(cat '$L/sortie.log')\" ] && [ '$L2' = '$L' ] && [ ! -s '$W/appels' ]"
monde; etat "ETAT=prepare" "DIR=$P1" "FERME=hier" "MDB="; d=$S/full-upgrade/20261124-000001; mkdir -p "$d"
echo 1 > "$d/depart"; echo snap-1 > "$d/instantane"
FLUIDNG_FULL_UPGRADE_DIR=$d bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; full_upgrade_unit' "$FAUX" "$T" > "$T/out" 2>&1
check "M1 l'état a changé entre le terminal et l'unité : arrêt, rien lancé" same "$d/arret" "full-upgrade stopped before step 1: the state has changed to 'prepared' since the reading at the terminal.
After the fix, rerun: $FUC"
check "M1 code 1 écrit, aucun appel" bash -c "[ \"\$(cat '$d/rc')\" = 1 ] && [ ! -s '$W/appels' ]"
FLUIDNG_FULL_UPGRADE_DIR=$T/ailleurs bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; full_upgrade_unit' "$FAUX" "$T" > "$T/out" 2>&1
check "M2 --unite hors de son répertoire : refus" has "ERROR: full-upgrade --unite: started by full-upgrade itself, in its unit"

# --- o1, o4: the real functions' texts, with and without the route --------------------------------------------------
# real <code> [VAR=value...]: the installer's functions and settings, Zimbra's commands stubbed, then <code>.
real() {
    local c=$1; shift
    env "$@" bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; as_zimbra() { :; }; dpkg-query() { printf "ii "; }
        eval "$2"' "$FAUX" "$T" "$c" > "$T/out" 2>&1
}
monde; real 'UPG_ROUTE=full-upgrade UPG_PHASE=packages; upgrade_failed'
check "O1a échec d'upgrade sur cette route : la relance de full-upgrade, seule" bash -c "grep -qxF 'access still closed. After the fix, rerun $FUC: install.sh will not be replayed' '$T/out' && ! grep -qF '$FAUX upgrade ' '$T/out'"
monde; real 'UPG_PHASE=packages; upgrade_failed'
check "O1b hors de cette route : la relance d'upgrade, comme avant" has "access still closed. After the fix, rerun $FAUX upgrade $CONF: install.sh will not be replayed"
monde; real 'UPG_ROUTE=full-upgrade UPG_PHASE=removal; upgrade_failed'
check "O1c failed-removal sur cette route" has "access still closed, Zimbra stopped; install.sh did not run. After the fix, rerun $FUC: it replays the removal of the zcsplus packages, then install.sh. Otherwise, go back to the snapshot taken after prepare-upgrade"
monde; real 'UPG_ROUTE=full-upgrade UPG_PHASE=install INSTALL_SH_LEFT=1; upgrade_failed'
check "O1d waiting-install sur cette route" has "access still closed. Rerun $FUC: it waits for install.sh to end, then judges its run (failure lines, mailbox, MariaDB) and finishes the upgrade, without reopening. If install.sh fails, go back to the snapshot taken after prepare-upgrade"
monde; etat "REMOVED_SERVICES=chat=zcsplus-chat"; real 'UPG_ROUTE=full-upgrade; zcsplus_ldap_note; echo'
check "O1e annuaire changé au retrait, sur cette route" grep -qF "Resume with $FUC, which redoes the removal without putting anything back in the directory" "$T/out"
r=$(grep -nxF 'UPG_ROUTE=${FLUIDNG_INSTALLER_ROUTE:-}; unset FLUIDNG_INSTALLER_ROUTE' "$INST" | cut -d: -f1)
v=$(grep -nxF '       unset FLUIDNG_INSTALLER_VERROU' "$INST" | cut -d: -f1)
check "O1f le dispatch lit la route sous le verrou, puis la retire de l'environnement" bash -c "[ -n '$r' ] && [ -n '$v' ] && [ '$r' -gt '$v' ]"
real 'same_ga_refusal 109 10.1.21.GA.109.UBUNTU22.64+zcsng1'
check "O4 même GA : le numéro de l'archive, avec le zimbra-core installé" same "$T/out" "same GA of the Zimbra archive, installed and offered: GA 109 (zimbra-core 10.1.21.GA.109.UBUNTU22.64+zcsng1; a fluid-ng GA may keep the previous one's archive). install.sh would purge zimbra-* and the modules; fixes within a GA go through apt"
check "O4 upgrade_checks le dit par same_ga_refusal" grep -qxF '        same_ga_refusal "$fn" "$FROM"; ok=0' "$INST"

# --- k7: reopen refuses « done » while the migration's mark is there; the rest of reopen stubbed at its first call -----
K7="ERROR: state 'done': MariaDB changed major version (10.1→11.4) and the migration marker is still there ($W/marque): migration-11.4.sh after did not finish 'ok'. Do not reopen: play after, or go back to the snapshot taken after prepare-upgrade"
# k7 <MDB> <aucune|fichier|lien>: the state « done » with that MDB, the mark as said, then the real reopen.
k7() { monde; etat STATE=done "DIR=$P1" "MDB=$1"; cp "$S/maj/etat" "$T/etat-k7"
    case $2 in fichier) echo MDB_FORMAT=1 > "$W/marque" ;; lien) ln -s "$W/nulle-part" "$W/marque" ;; esac
    real 'side_units_start() { echo "suite de reopen"; exit 0; }; reopen'; }
k7_refused() { has "$K7" && lacks "suite de reopen" && cmp -s "$S/maj/etat" "$T/etat-k7"; }
k7_passed() { has "suite de reopen" && lacks "migration marker"; }
k7 10.1→11.4 fichier
check "K7a fait, MDB et la marque : refus, rien de changé" k7_refused
k7 10.1→11.4 lien
check "K7b fait, MDB et un lien cassé à la place de la marque : refus" k7_refused
k7 10.1→11.4 aucune
check "K7c fait, MDB, plus de marque (after fini « ok ») : la suite de reopen" k7_passed
k7 "" fichier
check "K7d fait sans saut de MariaDB, une marque là : la suite de reopen" k7_passed

# --- reopen forgets the unit of a launch that ended well and that systemd keeps « failed » (second start under apt) ---
monde; U2=fluid-ng-full-upgrade-20261124-000002; U3=fluid-ng-full-upgrade-20261124-000003
for n in 1 2 3; do mkdir -p "$S/full-upgrade/20261124-00000$n"; echo "fluid-ng-full-upgrade-20261124-00000$n" > "$S/full-upgrade/20261124-00000$n/unite"; done
echo 0 > "$S/full-upgrade/20261124-000001/rc"; echo 1 > "$S/full-upgrade/20261124-000002/rc"
echo failed > "$W/etat-unite"; : > "$W/systemctl-appels"; real 'fu_forget_done'
check "R1 reopen : l'unité d'un lancement fini (code 0) restée « failed » est oubliée, seule" resets "reset-failed $U1"
check "R1 dit, avec le dossier du lancement" has "unit $U1: failed for systemd whereas its launch ended (code 0): forgotten (reset-failed); its files stay in $S/full-upgrade/20261124-000001"
check "R1 un arrêt (code 1) et un lancement sans code : laissés" bash -c "! grep -q '$U2\|$U3' '$W/systemctl-appels' && ! grep -qF '$U2' '$T/out' && ! grep -qF '$U3' '$T/out'"
echo inactive > "$W/etat-unite"; : > "$W/systemctl-appels"; real 'fu_forget_done'
check "R2 l'unité n'est plus en échec : rien d'oublié, rien de dit" bash -c "! grep -q '^reset-failed' '$W/systemctl-appels' && [ ! -s '$T/out' ]"
echo failed > "$W/etat-unite"; mkdir -p "$W/scen"; echo refus > "$W/scen/reset-failed"; real 'fu_forget_done'; rm -f "$W/scen/reset-failed"
check "R3 reset-failed refusé : une ALERT, la commande à la main" has "ALERT unit $U1: failed for systemd whereas its launch ended (code 0); systemctl reset-failed refused: run 'systemctl reset-failed $U1' by hand"

# --- the guard « archive plus neuve que l'installeur »: at the terminal, before the route is chosen and before 0c (GA 136) ---
monde; ln -sf "$T/archive.tgz" "$T/zcs-10.1.21_GA_2449.UBUNTU22_64.20261207140000.tgz"
scen check - 0 "$A0"; fu 'snap-1\noui\n' TTY_ESSAI=1 ARCHIVE_FU_ESSAI="$T/zcs-10.1.21_GA_2449.UBUNTU22_64.20261207140000.tgz"
check "G1 archive de la GA 2449, installeur écrit pour 2448 : refus au terminal, code 1" bash -c "[ $RC = 1 ]"
check "G1 le message dit les deux GA et le geste" has "the Zimbra archive is of GA 2449; this installer knows archives only up to GA 2448. Take the installer tree of the target GA (the one in its kit), then rerun from that tree: installeur/fluid-ng-installer full-upgrade <the answers file>"
check "G1 refus dit" has "ERROR: archive newer than the installer, see above. Nothing has been changed"
check "G1 ni pas 0, ni question, ni unité" bash -c "! grep -qF 'step 0: readings' '$T/out' && ! grep -qF 'Type yes' '$T/out' && ! grep -qF 'Name of this snapshot' '$T/out' && [ ! -e '$W/systemd-run.args' ]"
rm -f "$T/zcs-10.1.21_GA_2449.UBUNTU22_64.20261207140000.tgz"
monde; ln -sf "$T/archive.tgz" "$T/zcs-10.1.21_GA_2448.UBUNTU22_64.20261207140000.tgz"
scen check - 0 "$A0"; fu 'snap-1\nnon\n' TTY_ESSAI=1 ARCHIVE_FU_ESSAI="$T/zcs-10.1.21_GA_2448.UBUNTU22_64.20261207140000.tgz"
check "G2 archive de la GA 2448 : la garde se tait, le pas 0 et 0c suivent" bash -c "! grep -qF 'newer than' '$T/out' && grep -qF 'step 0: readings' '$T/out' && grep -qF 'Type yes' '$T/out'"
rm -f "$T/zcs-10.1.21_GA_2448.UBUNTU22_64.20261207140000.tgz"
check "G3 la garde passe avant le choix de la route (sv_step0), pas après" bash -c 'awk "/^fu_terminal\\(\\)/ {f=1} f && /fu_archive_guard/ {a=NR} f && /sv_step0; then sv_confirm/ {b=NR} END {exit !(a && b && a < b)}" "$1"' _ "$INST"

# --- An nft unit and its drop-in of nftables.service, written, rewritten when changed, removed with the unit ----
# nftu <code>: the real nft_unit, maintenance_remove..., the drop-ins under W, systemctl noted in W/systemctl, install
# without -o and -g (no root here).
nftu() {
    real "NFT_DROPIN_DIR=$W/nftables.service.d; systemctl() { echo \"systemctl \$*\" >> $W/systemctl; }
        install() { local a=(); while [ \$# -gt 0 ]; do case \$1 in -o|-g) shift ;; *) a+=(\"\$1\") ;; esac; shift; done; command install \"\${a[@]}\"; }
        $1"
}
NU=$W/zcs-ng-essai.service; ND=$W/nftables.service.d/zcs-ng-essai.conf
NDT=$(printf '[Service]\nExecStartPost=-/usr/bin/systemctl --no-block try-restart zcs-ng-essai.service')
NSTOP="ExecStop=/usr/sbin/nft 'add table inet zcs_ng_essai; delete table inet zcs_ng_essai'"
nft_put() { : > "$W/systemctl"; nftu "nft_unit $NU essai $W/essai.nft zcs_ng_essai; echo rc=\$?"; }
nft_written() { has rc=0 && grep -qxF -- "$NSTOP" "$NU" && same "$ND" "$NDT" \
    && same "$W/systemctl" "$(printf 'systemctl daemon-reload\nsystemctl reenable zcs-ng-essai.service')"; }
monde; nft_put
check "N1 l'unité (ExecStop qui tient une table absente) et son drop-in, écrits ; daemon-reload, reenable" nft_written
check "N1 le drop-in relance l'unité après le start de nftables, sans attendre, si elle est active" \
    grep -qxF 'ExecStartPost=-/usr/bin/systemctl --no-block try-restart zcs-ng-essai.service' "$ND"
nft_put
check "N2 rien de changé : rien d'écrit, ni daemon-reload" bash -c "grep -qx rc=1 '$T/out' && [ ! -s '$W/systemctl' ]"
rm -f "$ND"; nft_put
check "N3 le drop-in ôté à la main : reposé" nft_written
echo "[Service]" > "$ND"; nft_put
check "N4 le drop-in changé : réécrit" nft_written
rm -f "$ND"; f=$(sed "s|^ExecStop=.*|ExecStop=/usr/sbin/nft delete table inet zcs_ng_essai|" "$NU"); echo "$f" > "$NU"; nft_put
check "N5 une unité d'avant la 111 (ExecStop seul, pas de drop-in) : réécrite, le drop-in posé" nft_written
monde; mkdir -p "$W/nftables.service.d"; : > "$W/maintenance.nft"; : > "$W/fluid-ng-maintenance.service"
: > "$W/nftables.service.d/fluid-ng-maintenance.conf"
nftu "MAINT_UNIT=$W/fluid-ng-maintenance.service; maintenance_remove; echo fini"
check "N6 maintenance_remove : l'unité, ses règles et son drop-in ôtés, le répertoire vide aussi" \
    bash -c "grep -qx fini '$T/out' && [ ! -e '$W/fluid-ng-maintenance.service' ] && [ ! -e '$W/maintenance.nft' ] && [ ! -e '$W/nftables.service.d' ]"
mkdir -p "$W/nftables.service.d"; : > "$W/fluid-ng-maintenance.service"; : > "$W/nftables.service.d/fluid-ng-maintenance.conf"
: > "$W/nftables.service.d/autre.conf"
nftu "MAINT_UNIT=$W/fluid-ng-maintenance.service; maintenance_remove; echo fini"
check "N6 un drop-in d'un autre dans le répertoire : gardé, avec le répertoire" \
    bash -c "grep -qx fini '$T/out' && [ ! -e '$W/nftables.service.d/fluid-ng-maintenance.conf' ] && [ -e '$W/nftables.service.d/autre.conf' ]"
check "N7 FIREWALL=non et externe ôtent le drop-in avec l'unité" \
    grep -qxF '            rm -f "$FIREWALL_UNIT" "$FIREWALL_RULES" "$(nft_dropin "$FIREWALL_UNIT")"; nft_dropin_dir_tidy' "$INST"

# --- a step ends with its command, not with a daemon it leaves holding stderr; the snapshot name cut in characters ----
monde; d=$T/pas; rm -rf "$d"; mkdir -p "$d"
bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; FU_DIR=$2; s=$(date +%s)
    fu_step 9 essai bash -c "echo un; sleep 8 >&2 & echo deux; exit 3"; rc=$?
    echo "rc=$rc duree=$(( $(date +%s) - s ))"' "$FAUX" "$T" "$d" > "$T/out" 2>&1
check "S1 le pas finit avec sa commande, pas avec le fils qui garde stderr ; son code" \
    bash -c "grep -qxE 'rc=3 duree=[0-4]' '$T/out'"
check "S1 sa sortie, suivie puis gardée dans pas-9.log ; sa durée" bash -c "[ \"\$(sed -n '/^== step 9: essai /,/^rc=/p' '$T/out' | sed '1d;\$d')\" = \"\$(printf 'un\ndeux')\" ] && [ \"\$(cat '$d/pas-9.log')\" = \"\$(printf 'un\ndeux')\" ] && grep -qxP '9\\tessai\\t[0-4]' '$d/durees'"
monde; a=$(printf 'a%.0s' {1..199}); fu "${a}é-reste\nnon\n" TTY_ESSAI=1 LC_ALL=C
check "S2 nom d'instantané coupé à 200 caractères, sans couper un é, même sous LC_ALL=C" has "Snapshot that counts: '${a}é'."

echo "full-upgrade-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
