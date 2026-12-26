#!/bin/bash
# The suspension of cron and of apt's two timers during an installation, and what happens when its record is lost (the maintainer's
# machine, 26-12: cron stopped for good after an installation that was done, the drop-in of ours still there, no record).
# The functions are read from the installer (everything before its dispatch) and played on a model of systemd kept in
# a temporary directory: a unit with a drop-in of ours does not start (its condition fails), a stop stops, an enabled state
# is a word. What is checked, red before and green after:
#  - the record kept (a failure, then the run again): everything back as before;
#  - the record lost (the state directory erased), then the installation run again: cron running, no drop-in, the timers back;
#  - a configure on a server in that state: it repairs it, and says so;
#  - a new installation on a machine whose cron was stopped: started at the end, and said; masked: an ALERT;
#  - status: cron stopped is an ALERT with the command; not in a window of ours (a record and a drop-in), not when it runs.
#   bash installeur/essais/suspension-essai.sh                       (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/suspension-essai.sh        (the red run, on the base)
# Any user, no network, nothing written outside a temporary directory. « ok … » or « ÉCHEC … », then the total; code 0 without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC the dispatch of the installer is not found"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else nok "$1 (no /$3/ in: $(head -c 300 <<<"$2" | tr '\n' '|'))"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then nok "$1 (found /$3/)"; else ok "$1"; fi; }

# shellcheck disable=SC1091
source "$T/fonctions.sh"
# The installer has its own check(): the essay's helpers are laid again after it.
check() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1 (got '$2', expected '$3')"; fi; }
LOG=$T/installeur.log; : > "$LOG"
SAID=$T/said
say() { echo "$*" >> "$SAID"; }
fail() { say "ERROR: $*"; exit 1; }
self_cmd() { echo "fluid-ng-installer $1"; }
SYS=$T/systemd; U=$T/units
INSTALL_TIMERS=$T/state/apt-minuteries; UPG_STATE=$T/state/etat
CRON_DROPIN=$SYS/cron.service.d/$TIMER_DROPIN
timer_dropin() { echo "$SYS/$1.d/$TIMER_DROPIN"; }
cron_own_group() { return 1; }
# The model of systemd. A unit: units/<name>.enabled (a word), units/<name>.active (yes/no).
systemctl() {
    local a=() x q=0; for x in "$@"; do case $x in --quiet) q=1 ;; --value | -p) ;; *) a+=("$x") ;; esac; done
    local cmd=${a[0]:-} u=${a[1]:-}
    case $cmd in
        show) case ${a[1]:-} in LoadState) echo loaded ;; KillMode) echo process ;; ActiveState) [ "$(cat "$U/${a[2]}.active")" = yes ] && echo active || echo inactive ;; esac ;;
        is-enabled) cat "$U/$u.enabled" 2>/dev/null || return 1 ;;
        is-active) if [ "$(cat "$U/$u.active" 2>/dev/null)" = yes ]; then [ $q = 1 ] || echo active; return 0; else [ $q = 1 ] || echo inactive; return 3; fi ;;
        stop) echo no > "$U/$u.active" ;;
        start) [ -e "$SYS/$u.d/$TIMER_DROPIN" ] || echo yes > "$U/$u.active"; return 0 ;;
        daemon-reload | unmask) return 0 ;;
    esac
}
unit() { mkdir -p "$U"; echo "$2" > "$U/$1.enabled"; echo "$3" > "$U/$1.active"; }
world() { # world <cron active yes|no> <cron enabled>
    rm -rf "$SYS" "$U" "$T/state" "$SAID"; mkdir -p "$SYS" "$U" "$T/state"; : > "$SAID"
    unit cron.service "${2:-enabled}" "$1"; unit apt-daily.timer enabled yes; unit apt-daily-upgrade.timer enabled yes
}
state_of() { local u; for u in cron.service apt-daily.timer apt-daily-upgrade.timer; do printf '%s:%s ' "$u" "$(cat "$U/$u.active")"; done; }
dropins() { find "$SYS" -name "$TIMER_DROPIN" 2>/dev/null | wc -l | tr -d ' '; }
BACK="cron.service:yes apt-daily.timer:yes apt-daily-upgrade.timer:yes "
declare -F suspension_repair > /dev/null || suspension_repair() { return 9; }
declare -F cron_ensure > /dev/null || cron_ensure() { return 9; }
declare -F cron_alert > /dev/null || cron_alert() { return 9; }

echo "== 1. the record kept: a failure, then the run again"
world yes
timers_suspend "$INSTALL_TIMERS" > /dev/null
check "suspended: cron and the timers stopped, three drop-ins" "$(state_of)|$(dropins)" "cron.service:no apt-daily.timer:no apt-daily-upgrade.timer:no |3"
timers_suspend "$INSTALL_TIMERS" > /dev/null
install_done
check "the run again, then done: all back as before" "$(state_of)|$(dropins)" "$BACK|0"
check "the record is gone" "$(kv_get "$INSTALL_TIMERS" CRON_UNIT)$(kv_get "$INSTALL_TIMERS" APT_TIMERS)" ""

echo "== 2. the record lost (the state directory erased), then the installation run again"
world yes
timers_suspend "$INSTALL_TIMERS" > /dev/null
rm -rf "$T/state"                                  # what the failure left: the drop-ins, cron stopped, no record
check "before the rerun: cron stopped, the drop-ins there" "$(state_of)|$(dropins)" "cron.service:no apt-daily.timer:no apt-daily-upgrade.timer:no |3"
: > "$SAID"
timers_suspend "$INSTALL_TIMERS" > /dev/null
has "the rerun takes our drop-in for ours, and says so" "$(cat "$SAID")" "our suspension was found with no record: taken as ours, before: active"
hasnt "… and does not say « stopped before, nothing to suspend »" "$(cat "$SAID")" "stopped before, nothing to suspend"
check "the record says cron was active" "$(kv_get "$INSTALL_TIMERS" CRON_UNIT)" active
has "the record says the timers were running" "$(kv_get "$INSTALL_TIMERS" APT_TIMERS)" "apt-daily.timer:enabled:active apt-daily-upgrade.timer:enabled:active"
install_done
check "the installation done: cron running, no drop-in, the timers back" "$(state_of)|$(dropins)" "$BACK|0"

echo "== 3. the record lost, the installation of the other run done: configure repairs"
world no
mkdir -p "$SYS/cron.service.d" "$SYS/apt-daily.timer.d" "$SYS/apt-daily-upgrade.timer.d"
for u in cron.service apt-daily.timer apt-daily-upgrade.timer; do printf '[Unit]\nConditionPathExists=!x\n' > "$SYS/$u.d/$TIMER_DROPIN"; echo no > "$U/$u.active"; done
suspension_repair
check "the drop-ins removed, cron and the timers started" "$(state_of)|$(dropins)" "$BACK|0"
has "said" "$(cat "$SAID")" "suspension of ours found with no record to give it back .*drop-in\(s\) removed for cron.service apt-daily.timer apt-daily-upgrade.timer"
: > "$SAID"; suspension_repair
check "played again: nothing said, nothing changed" "$(cat "$SAID" | wc -l | tr -d ' ')|$(state_of)" "0|$BACK"
# a window of ours (a record in the upgrade's state): never repaired
world yes
timers_suspend "$UPG_STATE" > /dev/null
suspension_repair
check "a window of ours (record in the upgrade's state): the drop-ins stay" "$(dropins)|$(state_of)" "3|cron.service:no apt-daily.timer:no apt-daily-upgrade.timer:no "

echo "== 4. a new installation on a machine whose cron was stopped"
world no
timers_suspend "$INSTALL_TIMERS" > /dev/null
has "cron stopped before, nothing to suspend" "$(cat "$SAID")" "stopped before, nothing to suspend"
install_done
check "the installation done: cron started, whatever it was" "$(cat "$U/cron.service.active")" yes
has "said: Zimbra needs it" "$(cat "$SAID")" "cron.service: was stopped, started: Zimbra needs it"
world no masked
install_done
check "masked and stopped: left, an ALERT with the command" "$(cat "$U/cron.service.active")" no
has "… the ALERT" "$(cat "$SAID")" "ALERT cron.service: masked and stopped: .* systemctl unmask cron.service && systemctl start cron.service"
world yes
install_done
hasnt "cron already running: nothing said about it" "$(cat "$SAID")" "cron.service: was stopped"

echo "== 5. status"
world no
: > "$SAID"; cron_alert
has "cron stopped, no drop-in: an ALERT with the command" "$(cat "$SAID")" "ALERT cron.service: not running: .* To start it: systemctl start cron.service"
world no
mkdir -p "$SYS/cron.service.d"; printf '[Unit]\n' > "$CRON_DROPIN"
: > "$SAID"; cron_alert
has "cron stopped by a drop-in of ours with no record: the command removes it" "$(cat "$SAID")" "rm -f .*cron.service.d/$TIMER_DROPIN && systemctl daemon-reload && systemctl start cron.service"
world yes
timers_suspend "$INSTALL_TIMERS" > /dev/null; : > "$SAID"
cron_alert
check "a window of ours (record and drop-in): no ALERT, cron_status_say says it" "$(cat "$SAID" | wc -l | tr -d ' ')" 0
world yes; : > "$SAID"; cron_alert
check "cron running: nothing" "$(cat "$SAID" | wc -l | tr -d ' ')" 0

echo "suspension-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
