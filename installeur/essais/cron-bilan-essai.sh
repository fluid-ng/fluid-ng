#!/bin/bash
# Tests of the GA 131's two installer changes, on fakes, as the other tests read the installer's functions from
# the script itself (all before its dispatch), with its paths moved into a work directory:
#  1. cron.service suspended for the window of an installation or an upgrade (timers_suspend, timers_restore,
#     timers_kept, status): stopped, kept from starting by a drop-in, given back as it was; left alone under cron's own
#     control group; masked or disabled by the administrator during the window: left stopped; a resumed run keeps the
#     first record; the line a failure leaves gives it back.
#  2. the end bilans (BILAN_FIN) read LDAP once more before saying « illisible », for every count of the administrators
#     (admin_status, console_open_alert: they all come through ldap_user_ids); a plain status does not. That the three
#     callers of the end (status mise-a-jour, fu_report's status, the status after install) carry BILAN_FIN is read in
#     the installer's text (the rest of status needs a whole Zimbra: mise-a-jour-conteneur.sh plays it).
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/cron-bilan-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/cron-bilan-essai.sh      (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « cron-bilan-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
B=$T/bin; U=$T/unites; J=$T/journal; S=$T/etat; D=$T/dropins
mkdir -p "$B" "$U" "$S" "$D"; : > "$J"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# The fake systemctl: a unit is a file « <enabled> <active> <masked> » in $U; start is skipped while a
# ConditionPathExists=!<file> of its drop-in finds the file, as systemd does; every call is noted.
cat > "$B/systemctl" <<'EOF'
#!/bin/bash
U=$ESSAI_U; D=$ESSAI_D
echo "systemctl $*" >> "$ESSAI_J"
cmd=$1; shift
quiet=0; units=(); props=""; value=0
while [ $# -gt 0 ]; do
    case $1 in --quiet) quiet=1 ;; --value) value=1 ;; -p) props=$2; shift ;; -*) ;; *) units+=("$1") ;; esac
    shift
done
u=${units[0]:-}
lire() { read -r EN AC MA < "$U/$u"; }
case $cmd in
    daemon-reload) exit 0 ;;
    show)
        if [ -e "$U/$u" ]; then lire; ls=loaded; [ "$MA" = 1 ] && ls=masked; else ls=not-found; AC=inactive; fi
        case $props in
            LoadState) echo "$ls" ;;
            ActiveState) echo "$AC" ;;
            KillMode) [ -e "$U/$u.killmode" ] && cat "$U/$u.killmode" || echo process ;;
        esac
        exit 0 ;;
    is-active) [ -e "$U/$u" ] && lire || AC=inactive; [ $quiet = 1 ] || echo "$AC"; [ "$AC" = active ] ;;
    is-enabled) [ -e "$U/$u" ] || exit 1; lire; if [ "$MA" = 1 ]; then echo masked; exit 1; fi; echo "$EN"; [ "$EN" = enabled ] ;;
    stop) [ -e "$U/$u" ] && { lire; echo "$EN inactive $MA" > "$U/$u"; } ; exit 0 ;;
    start)
        [ -e "$U/$u" ] || exit 5
        lire; [ "$MA" = 1 ] && exit 1
        for c in $(cat "$D/$u.d/"*.conf 2>/dev/null | sed -n 's/^ConditionPathExists=!//p'); do [ -e "$c" ] && exit 0; done
        echo "$EN active $MA" > "$U/$u"; exit 0 ;;
esac
exit 0
EOF
chmod +x "$B/systemctl"
export ESSAI_U=$U ESSAI_D=$D ESSAI_J=$J

# shellcheck disable=SC1091
source "$T/fonctions.sh"
STATE=$S; LOG=$T/installeur.log; : > "$LOG"
PATH=$B:$PATH
# The drop-ins go into $D, not in the system's (the fake systemctl reads them there).
timer_dropin() { echo "$D/$1.d/$TIMER_DROPIN"; }
CRON_SERVICE=${CRON_SERVICE:-cron.service}   # absent from the base installer: the red run then fails check by check
CRON_DROPIN=$D/$CRON_SERVICE.d/$TIMER_DROPIN
unite() { echo "$2" > "$U/$1"; }
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"
etat() { cat "$U/$1"; }
F=$S/maj-etat
reset() { rm -f "$F"; : > "$J"; rm -rf "$D"; mkdir -p "$D"; unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"; }

echo "== 1. cron.service suspendue pendant la fenêtre"
reset; unite cron.service "enabled active 0"
out=$(timers_suspend "$F" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "suspend : ce que cron était, noté (CRON_UNIT=active)" grep -qx 'CRON_UNIT=active' "$F"
vrai "suspend : cron arrêtée (systemctl stop cron.service)" bash -c "grep -qx 'systemctl stop cron.service' '$J' && [ \"\$(cat '$U/cron.service')\" = 'enabled inactive 0' ]"
vrai "suspend : drop-in de l'installeur posé, de condition échouante" grep -qxF "ConditionPathExists=!$CRON_DROPIN" "$CRON_DROPIN"
vrai "suspend : un start de cron ne la relance pas (un démarrage de la machine non plus)" bash -c "systemctl start cron.service; [ \"\$(cat '$U/cron.service')\" = 'enabled inactive 0' ]"
vrai "suspend : la ligne le dit, sans nom de machine" grep -q "cron.service: suspended until the end (before: active)" <<<"$out"
vrai "suspend : les minuteries d'apt restent suspendues comme avant (APT_TIMERS noté)" grep -qx 'APT_TIMERS=apt-daily.timer:enabled:active apt-daily-upgrade.timer:disabled:inactive' "$F"
out=$(cron_status_say "$F"); printf '%s\n' "$out" > "$T/out"
vrai "status (cron_status_say, que status appelle) : dit cron suspendue, le relevé et ce qui la remet" grep -qF "cron.service: suspended (survey in $F; by hand: rm -f $CRON_DROPIN && systemctl daemon-reload && systemctl start cron.service)" "$T/out"
mv "$CRON_DROPIN" "$CRON_DROPIN.parti"
out=$(cron_status_say "$F")
vrai "status : sans le drop-in, il ne dit pas cron suspendue (le relevé seul ne suffit pas)" test -z "$out"
mv "$CRON_DROPIN.parti" "$CRON_DROPIN"
grep -q "cron_status_say" "$INST" && ok "status appelle cron_status_say (lu dans l'installeur)" || nok "status n'appelle pas cron_status_say"
out=$(timers_kept "$F" "reopen les remettra" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "kept : la ligne d'un échec nomme cron et le moyen de la remettre à la main" grep -qF "cron.service: still suspended, reopen les remettra (by hand: rm -f $CRON_DROPIN && systemctl daemon-reload && systemctl start cron.service)" <<<"$out"
out=$(timers_restore "$F" 2>&1); rc=$?; printf '%s\n' "$out" > "$T/out"
vrai "restore : code 0" test "$rc" = 0
vrai "restore : cron active de nouveau, drop-in parti, relevé effacé" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ] && [ ! -e '$CRON_DROPIN' ] && ! grep -q CRON_UNIT '$F' 2>/dev/null"
vrai "restore : la ligne le dit" grep -q "cron.service: put back as before (active)" <<<"$out"

echo "== 2. le même relevé suffit à un arrêt au milieu : la commande à la main remet cron"
reset; unite cron.service "enabled active 0"
timers_suspend "$F" > /dev/null 2>&1
cmd=$(cron_commands "$F")
vrai "la commande à la main (rm du drop-in, daemon-reload, start) remet cron" bash -c "cd '$T' && PATH='$B':\$PATH ESSAI_U='$U' ESSAI_D='$D' ESSAI_J='$J' bash -c '$cmd' && [ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ]"

echo "== 3. cron lance l'installeur (groupe de contrôle de cron.service) : la garde suit KillMode"
printf '0::/system.slice/cron.service\n' > "$T/cgroup"
reset; unite cron.service "enabled active 0"; echo control-group > "$U/cron.service.killmode"
out=$(CRON_CGROUP_FILE=$T/cgroup timers_suspend "$F" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "KillMode=control-group sous cron : relevé CRON_UNIT=in-cron" grep -qx 'CRON_UNIT=in-cron' "$F"
vrai "… cron non arrêtée, aucun drop-in" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ] && [ ! -e '$CRON_DROPIN' ] && ! grep -q 'stop cron.service' '$J'"
vrai "… une ALERT le dit, sans rien dire de Zimbra que l'installeur ne fait" grep -q "ALERT cron.service: keeps running during the window" "$T/out"
timers_restore "$F" > /dev/null 2>&1
vrai "… la remise efface le relevé et ne touche pas cron" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ] && ! grep -q CRON_UNIT '$F' 2>/dev/null"
reset; unite cron.service "enabled active 0"; : > "$U/cron.service.killmode"
CRON_CGROUP_FILE=$T/cgroup timers_suspend "$F" > /dev/null 2>&1
vrai "KillMode illisible sous cron : la garde joue (in-cron)" grep -qx 'CRON_UNIT=in-cron' "$F"
reset; unite cron.service "enabled active 0"; echo process > "$U/cron.service.killmode"
out=$(CRON_CGROUP_FILE=$T/cgroup timers_suspend "$F" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "KillMode=process sous cron (jammy et noble) : pas de garde, cron suspendue, relevé active" bash -c "grep -qx 'CRON_UNIT=active' '$F' && grep -q 'systemctl stop cron.service' '$J' && [ -e '$CRON_DROPIN' ]"
timers_restore "$F" > /dev/null 2>&1
vrai "… et remise" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ] && [ ! -e '$CRON_DROPIN' ]"
rm -f "$U/cron.service.killmode"

echo "== 4. sans cron.service, ou arrêtée avant"
reset; rm -f "$U/cron.service"
out=$(timers_suspend "$F" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "absente : dite, rien suspendu" bash -c "grep -q 'cron.service: not in systemd' "$T/out" && ! grep -q 'stop cron.service' '$J'"
timers_restore "$F" > /dev/null 2>&1
reset; unite cron.service "enabled inactive 0"
timers_suspend "$F" > /dev/null 2>&1; timers_restore "$F" > /dev/null 2>&1
vrai "arrêtée avant : ni arrêtée ni relancée" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled inactive 0' ] && ! grep -q 'start cron.service' '$J'"

echo "== 5. l'administrateur change cron pendant la fenêtre"
reset; unite cron.service "enabled active 0"
timers_suspend "$F" > /dev/null 2>&1
unite cron.service "disabled inactive 0"
out=$(timers_restore "$F" 2>&1); printf '%s\n' "$out" > "$T/out"
vrai "désactivée pendant la fenêtre : laissée arrêtée, dit, drop-in parti" bash -c "grep -q 'cron.service: disabled during the window, left stopped' "$T/out" && [ ! -e '$CRON_DROPIN' ] && [ \"\$(cat '$U/cron.service')\" = 'disabled inactive 0' ]"

echo "== 6. un passage repris garde le premier relevé"
reset; unite cron.service "enabled active 0"
timers_suspend "$F" > /dev/null 2>&1
timers_suspend "$F" > /dev/null 2>&1
vrai "repris : cron arrêtée au premier passage, le relevé dit toujours active" grep -qx 'CRON_UNIT=active' "$F"
timers_restore "$F" > /dev/null 2>&1
vrai "repris : remise active" bash -c "[ \"\$(cat '$U/cron.service')\" = 'enabled active 0' ]"

echo "== 7. les bilans de fin relisent LDAP une fois avant « not counted, LDAP unreadable » (admin_status et console_open_alert)"
installed() { return 0; }
tfa_present() { return 0; }
TFA_ENROLLED='zimbraTwoFactorAuthEnabled=TRUE'
BILAN_LDAP_PAUSE=0
OPEN_CONSOLE=admin; ADMIN_SECOND_FACTOR=yes; CONSOLE_TCP=9071
# The fake ldap_search: the first LDAP_ECHECS reads fail (the calls are counted in a file, the reads run in $(...)).
ldap_search() { local c; c=$(cat "$T/appels"); echo $((c + 1)) > "$T/appels"; [ "$c" -lt "${LDAP_ECHECS:-0}" ] && return 1; printf 'dn: uid=a,ou=people,dc=x\nzimbraId: id1\n\ndn: uid=b,ou=people,dc=x\nzimbraId: id2\n\n'; }
lire() { echo 0 > "$T/appels"; LDAP_ECHECS=$1; "${@:2}" > "$T/out" 2>&1; echo $? > "$T/rc"; }
lire 1 admin_status
vrai "admin_status ordinaire, une lecture en échec : « not counted, LDAP unreadable » tout de suite" grep -q "not counted, LDAP unreadable" "$T/out"
export BILAN_FIN=1
lire 1 admin_status
vrai "admin_status au bilan de fin, une lecture en échec : les comptes sont comptés (« administrators: N compte(s) » ou le défaut dit en chiffres)" bash -c "! grep -q 'not counted' '$T/out' && grep -qE 'administrators: [0-9]+ account|administrator.* of [0-9]+' '$T/out'"
lire 2 admin_status
vrai "admin_status au bilan de fin, la même lecture en échec deux fois : l'ALERT d'aujourd'hui" grep -q "ALERT administrators: not counted, LDAP unreadable" "$T/out"
lire 99 admin_status
vrai "admin_status au bilan de fin, LDAP muet : l'ALERT d'aujourd'hui, une seule relecture par lecture (8 appels : 4 lectures et leurs 4 secondes)" bash -c "grep -q 'not counted' '$T/out' && [ \"\$(cat '$T/appels')\" = 8 ]"
lire 0 admin_status
vrai "admin_status au bilan de fin, LDAP répond : une lecture par compte, aucune attente (4 appels)" test "$(cat "$T/appels")" = 4
lire 1 console_open_alert
vrai "console_open_alert au bilan de fin, une lecture en échec : pas « illisible »" bash -c "! grep -q 'unreadable' '$T/out' && grep -q 'administrator' '$T/out'"
unset BILAN_FIN
lire 1 console_open_alert
vrai "console_open_alert ordinaire, une lecture en échec : « LDAP illisible » tout de suite" grep -q "LDAP unreadable" "$T/out"
for k in 'BILAN_FIN=1 "$FU_SELF" status "$FU_CONF"' 'limites_mark && BILAN_FIN=1 status' '[ "${1:-}" != mise-a-jour ] || BILAN_FIN=1' 'BILAN_FIN=1 console_open_alert' 'BILAN_FIN=1 console_table_alert'; do
    vrai "l'installeur porte « $k » (lu)" grep -qF "$k" "$INST"
done

echo "cron-bilan-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
