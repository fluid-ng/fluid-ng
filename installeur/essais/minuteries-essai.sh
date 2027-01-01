#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# apt's timers come back only after the LAST apt step (install alone; install, apt-modules, configure from the screens), and
# apt held by Ubuntu's automatic updates is named, waited for and resumed from without anything to do. The functions and the
# dispatch lines are read from the installer and played with fake systemctl, apt and steps.
#   bash installeur/essais/minuteries-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 500 <<<"$2" | tr '\n' '|'))"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then ko "$1 (found /$3/ in: $(head -c 400 <<<"$2" | tr '\n' '|'))"; else ok "$1"; fi; }
# A function of the installer, one line or several; absent is not an error here, the cases that need it fail.
take() {
    local t; t=$(sed -n "/^$1() {.*}\( *#.*\)\?\$/p" "$I" | head -n 1)
    [ -n "$t" ] || t=$(sed -n "/^$1() {/,/^}\$/p" "$I")
    [ -z "$t" ] || eval "$t"
}
for f in kv_get kv_set kv_del timers_suspend timers_restore timers_commands timers_kept install_done install_failed \
         configure_follows window_end window_open window_failed window_left configure_window configure_done screens_window_end \
         apt_modules_command \
         apt_automatic wait_apt; do take "$f"; done

STATE=$T/state; SAID=$T/said; ORDER=$T/order; INSTALL_TIMERS=$STATE/apt-minuteries; UPG_STATE=$T/upg
APT_TIMERS="apt-daily.timer apt-daily-upgrade.timer"; APT_AUTO_ROUNDS=1440
eval "$(grep '^APT_DIRE_ROUNDS=\|^APT_READ_ROUNDS=' "$I")"
say() { echo "$*" >> "$SAID"; }
ev() { echo "$*" >> "$T/events"; }
fail() { say "ERROR: $*"; [ -z "${ON_FAIL:-}" ] || "$ON_FAIL"; exit 1; }
timer_dropin() { echo "$T/systemd/$1.d/ours.conf"; }
timers_dropins() { echo "drop-ins"; }
cron_suspend() { echo "cron suspended" >> "$ORDER"; }
cron_restore() { echo "cron back" >> "$ORDER"; }
cron_kept() { :; }
suspension_repair() { :; }
cron_ensure() { :; }
systemctl() {
    case $1 in
        is-enabled) echo enabled ;;
        is-active) [ "${2:-}" = --quiet ] && return 1; echo active ;;
        start) echo "TIMERS BACK $2" >> "$ORDER" ;;
    esac
    return 0
}
no_upgrade_window() { :; }
# The dispatch of install calls the installer's own « check », without argument.
check() { if [ $# = 0 ]; then return 0; fi; if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
limites_begin() { :; }; limites_consume() { :; }; limites_mark() { :; }
configure_gen_write() { :; }
install_zimbra() { ON_FAIL=install_failed; timers_suspend "$INSTALL_TIMERS"; echo "apt: install.sh" >> "$ORDER"; }
configure_ev() { echo "apt: configure" >> "$ORDER"; return "${CONFIGURE_RC:-0}"; }
apt_modules_step() { echo "apt: modules" >> "$ORDER"; return "${MODULES_RC:-0}"; }
status_ev() { echo "status" >> "$ORDER"; echo "${APT_DIRE_ROUNDS:-}" > "$T/dire"; return "${STATUS_RC:-0}"; }
# The dispatch lines of the installer itself, in a function.
eval "command_() { local cmd=\$1; case \$cmd in
$(sed -n '/^    apt-modules) /p; /^    install)   no_upgrade_window/p; /^    configure) no_upgrade_window/p; /^    status) /p' "$I")
esac; }"
reset() { rm -rf "$T/state" "$T/systemd" "$T/events"; mkdir -p "$STATE"; : > "$SAID"; : > "$ORDER"; ON_FAIL=; CONFIGURE_RC=0; MODULES_RC=0; STATUS_RC=0; }
run() { ( command_ "$@" ) > "$T/out" 2>&1; }
back_after_last_apt() { # the first « TIMERS BACK » comes after the last « apt: » line
    awk '/^apt: / { last = NR } /^TIMERS BACK/ && !first { first = NR } END { print (first && first > last) ? "after" : first ? "before" : "never" }' "$ORDER"
}
dropins() { ls "$T"/systemd/*/ours.conf 2> /dev/null | wc -l | tr -d ' '; }

echo "-- install typed alone: the timers back at its end, after its configure"
reset; unset EV_FILE FLUIDNG_INSTALLER_MODULES_LATER
run install
check "after the last apt step" "$(back_after_last_apt)" after
check "no drop-in left, no record left" "$(dropins)|$(kv_get "$INSTALL_TIMERS" APT_TIMERS)" "0|"

for how in "EV_FILE=$T/events" FLUIDNG_INSTALLER_MODULES_LATER=1; do
    echo "-- the screens ($how): install, apt-modules, configure are three commands"
    reset; unset EV_FILE FLUIDNG_INSTALLER_MODULES_LATER; export "${how?}"
    run install
    check "install leaves them suspended" "$(back_after_last_apt)|$(dropins)" "never|2"
    has "… and says so" "$(cat "$SAID")" "apt timers: still suspended"
    run apt-modules answers zcs-ng-front
    check "apt-modules leaves them suspended" "$(back_after_last_apt)|$(dropins)" "never|2"
    run configure answers
    check "configure too: its status must not meet a late daily run" "$(back_after_last_apt)|$(dropins)" "never|2"
    run status answers
    check "the screens' status gives them back, after the last apt step" "$(back_after_last_apt)" after
    check "… once each" "$(grep -c '^TIMERS BACK' "$ORDER")" 2
    check "no drop-in left, no record left" "$(dropins)|$(kv_get "$INSTALL_TIMERS" APT_TIMERS)" "0|"
    check "… after the status itself" "$(grep -n '^status' "$ORDER" | tail -n 1 | cut -d: -f1)" "$(( $(grep -n '^TIMERS BACK' "$ORDER" | head -n 1 | cut -d: -f1) - 2 ))"
done

echo "-- the modules fail: suspended still, said; the resume (apt-modules, configure) gives them back"
reset; export FLUIDNG_INSTALLER_MODULES_LATER=1
run install
MODULES_RC=100; run apt-modules answers zcs-ng-front; rc=$?
check "the code of the step" "$rc" 100
check "not given back" "$(back_after_last_apt)|$(dropins)" "never|2"
has "… said, with how they come back" "$(cat "$SAID")" "a configure that succeeds"
MODULES_RC=0; run apt-modules answers zcs-ng-front; run configure answers; run status answers
check "given back by the resume" "$(back_after_last_apt)|$(dropins)" "after|0"

echo "-- configure fails: suspended still; configure run again gives them back"
reset; run install
CONFIGURE_RC=3; run configure answers; rc=$?
check "the code of configure" "$rc" 3
check "not given back" "$(back_after_last_apt)|$(dropins)" "never|2"
has "… said" "$(cat "$SAID")" "a configure that succeeds"
CONFIGURE_RC=0; run configure answers; run status answers
check "given back" "$(back_after_last_apt)|$(dropins)" "after|0"

echo "-- a resume on a server whose timers run (nothing recorded): apt-modules suspends them itself"
reset; run apt-modules answers zcs-ng-front
check "suspended before the modules" "$(dropins)" 2
run configure answers; run status answers
check "given back at the end" "$(back_after_last_apt)|$(dropins)" "after|0"

echo "-- the status finds faults: given back all the same, its code kept (configure's own, then the screens')"
reset; run install; STATUS_RC=1; run configure answers; rc=$?
check "configure's status fails: the code, the timers back" "$rc|$(dropins)" "1|0"
reset; run install; run configure answers; STATUS_RC=1; run status answers; rc=$?
check "the screens' status fails: the code, the timers back" "$rc|$(dropins)" "1|0"

echo "-- status typed by hand, after a failure: the suspension stays"
reset; run install; unset FLUIDNG_INSTALLER_MODULES_LATER; run status answers
check "nothing given back" "$(back_after_last_apt)|$(dropins)" "never|2"
export FLUIDNG_INSTALLER_MODULES_LATER=1

echo "-- configure typed alone, nothing suspended: the timers are not touched"
reset; unset FLUIDNG_INSTALLER_MODULES_LATER
run configure answers
check "no start, no drop-in" "$(grep -c '^TIMERS BACK' "$ORDER")|$(dropins)" "0|0"

echo "-- apt held by the automatic updates for half an hour: named, waited for, resumed alone"
sleep() { :; }
busy_for() { BUSY_N=$1; BUSY_WHAT=$2; : > "$T/calls"; }
apt_busy_line() { echo x >> "$T/calls"; [ "$(wc -l < "$T/calls")" -le "$BUSY_N" ] && echo "$BUSY_WHAT"; return 0; }
UU='unattended-upgrade running: 812 /usr/bin/python3 /usr/bin/unattended-upgrade'
reset; busy_for 360 "lock /var/lib/dpkg/lock-frontend held by 812 /usr/bin/python3 /usr/bin/unattended-upgrade"
( wait_apt ) > /dev/null 2>&1; check "it goes on" "$?" 0
has "named" "$(cat "$SAID")" "Ubuntu's automatic updates \(unattended-upgrades\)"
has "… nothing to do" "$(cat "$SAID")" "goes on by itself"
has "… shown while it waits" "$(cat "$SAID")" "automatic updates still running \(10 min\)"
has "… and the end said" "$(cat "$SAID")" "automatic updates have ended"
hasnt "no failure" "$(cat "$SAID")" "ERROR|still busy"
has "an event for the screens" "$(cat "$T/events" 2> /dev/null)" "note note=.*automatic updates"
reset; busy_for 200 "apt-daily-upgrade.service running"
( wait_apt ) > /dev/null 2>&1; check "apt-daily-upgrade alone: waited for too" "$?" 0
reset; busy_for 200 "$UU"
( wait_apt ) > /dev/null 2>&1; check "the process alone: waited for too" "$?" 0

echo "-- another holder: ten minutes, as before"
reset; busy_for 100000 "lock /var/lib/dpkg/lock-frontend held by 99 apt-get install x"
( wait_apt ) > /dev/null 2>&1; check "it fails" "$?" 1
check "… at the 120th round" "$(wc -l < "$T/calls" | tr -d ' ')" 120
hasnt "not called automatic updates" "$(cat "$SAID")" "automatic updates"
reset; busy_for 100000 "lock /var/lib/dpkg/lock-frontend held by 99 apt-get install x"
( wait_apt --dire ) > /dev/null 2>&1; check "--dire: returns 1" "$?" 1

echo "-- automatic updates that never end: two hours, then said by name"
reset; busy_for 100000 "$UU"
( wait_apt ) > /dev/null 2>&1; check "it fails" "$?" 1
has "… after two hours, the holder named" "$(cat "$SAID")" "apt is still busy after 120 minutes: unattended-upgrade running"
reset; busy_for 100000 "$UU"
( wait_apt --dire ) > /dev/null 2>&1; check "--dire (status) does not wait two hours" "$(( $(wc -l < "$T/calls") < 200 ))|$?" "1|0"

echo "-- status typed alone only reads: thirty seconds at most on apt, then « not checked »"
reset; busy_for 100000 "$UU"
( APT_DIRE_ROUNDS=$APT_READ_ROUNDS; wait_apt --dire ) > /dev/null 2>&1; check "returns 1" "$?" 1
check "… at the 6th look, 30 s at most" "$(wc -l < "$T/calls" | tr -d ' ')" 6
has "… the wait said as it is" "$(cat "$SAID")" "waiting 30 seconds at most"
has "… and what is given up, in seconds" "$(cat "$SAID")" "apt is still busy after 30 seconds: unattended-upgrade running"
reset; busy_for 100000 "lock /var/lib/dpkg/lock-frontend held by 99 apt-get install x"
( APT_DIRE_ROUNDS=$APT_READ_ROUNDS; wait_apt --dire ) > /dev/null 2>&1; check "another holder: 30 s too" "$(wc -l < "$T/calls" | tr -d ' ')" 6
reset; busy_for 100000 "$UU"
( wait_apt --dire ) > /dev/null 2>&1; check "at the end of configure and in the services route: ten minutes, as before" "$(wc -l < "$T/calls" | tr -d ' ')" 120
reset; busy_for 0 ""; rm -f "$T/dire"; run status; check "the command « status » takes the short wait" "$(cat "$T/dire" 2> /dev/null)" 6
reset; busy_for 0 ""; rm -f "$T/dire"; run configure answers; check "… the status at the end of configure does not" "$(cat "$T/dire" 2> /dev/null)" 120

echo "$n checks, $bad FAIL"
[ "$bad" = 0 ]
