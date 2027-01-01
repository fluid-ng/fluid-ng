#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
# The mail filter restarted by Zimbra's configuration daemon after configure gave it its quarantine account: configure
# waits for that restart before it returns (filter_settle), so that the status run next does not report as stopped the
# services that are restarting. The functions are read from the installer; the daemon and the services are fakes.
#   bash installeur/essais/filtre-relance-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'wait; rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 400 <<<"$2" | tr '\n' '|'))"; fi; }
take() {
    local t; t=$(sed -n "/^$1() {.*}\( *#.*\)\?\$/p" "$I" | head -n 1)
    [ -n "$t" ] || t=$(sed -n "/^$1() {/,/^}\$/p" "$I")
    if [ -n "$t" ]; then eval "$t"; else ko "$1 is in the installer"; fi
}
for f in filter_pid filter_settle; do take "$f"; done
ZIMBRA=$T/zimbra; mkdir -p "$ZIMBRA/log"; SAID=$T/said
eval "$(grep '^FILTER_SETTLE_SECONDS=' "$I")"
say() { echo "$*" >> "$SAID"; }
ev() { echo "$*" >> "$SAID"; }
# zmcontrol status: the filter is down while the file « down » is there.
services_down() { [ ! -e "$T/down" ] || echo "amavis Stopped"; }
sleep() { command sleep 0.05; }
reset() { echo 100 > "$ZIMBRA/log/amavisd.pid"; : > "$SAID"; rm -f "$T/down"; QUARANTINE_CHANGED=1; FILTER_SETTLE_SECONDS=20; }
# The daemon's restart, a little after the setting: services stopped for a moment, then another master.
daemon_restarts() { ( command sleep 0.4; : > "$T/down"; rm -f "$ZIMBRA/log/amavisd.pid"; command sleep 0.8; echo 200 > "$ZIMBRA/log/amavisd.pid"; command sleep 0.4; rm -f "$T/down" ) & }

echo "-- the defect: without waiting, the status falls in the middle of the restart"
reset; daemon_restarts; command sleep 0.7
check "a service reads as stopped" "$(services_down)" "amavis Stopped"
wait

echo "-- the restart is waited for, to the last service running"
reset; daemon_restarts
filter_settle 100
check "nothing stopped when it returns" "$(services_down)" ""
check "… and the master is the new one" "$(filter_pid)" 200
has "said: it waits" "$(cat "$SAID")" "waiting for Zimbra's configuration daemon to restart the mail filter"
has "said: restarted" "$(cat "$SAID")" "mail filter: restarted with the new settings"
has "the screens are told what is waited for" "$(cat "$SAID")" "note note=Waiting for Zimbra to restart its mail filter"
wait

echo "-- amavis is new and everything runs, then the MTA, restarted last, is down for a moment"
reset; echo 200 > "$ZIMBRA/log/amavisd.pid"; : > "$T/reads"; : > "$T/sleeps"
# By reading, not by time: the first is clean, the second falls on the MTA's turn.
services_down() { echo x >> "$T/reads"; [ "$(wc -l < "$T/reads")" != 2 ] || echo "mta Stopped"; }
sleep() { echo "$1" >> "$T/sleeps"; command sleep 0.05; }
filter_settle 100
check "it has seen the MTA's turn, and two clean readings after it" "$(wc -l < "$T/reads" | tr -d ' ')" 4
check "ten seconds between two clean readings" "$(grep -cx 10 "$T/sleeps")" 2
has "said: restarted" "$(cat "$SAID")" "mail filter: restarted with the new settings"
services_down() { [ ! -e "$T/down" ] || echo "amavis Stopped"; }
sleep() { command sleep 0.05; }

echo "-- the quarantine account untouched: nothing waited, nothing said"
reset; QUARANTINE_CHANGED=; filter_settle 100; check "silent" "$(wc -c < "$SAID" | tr -d ' ')" 0

echo "-- no restart at all: bounded, said, goes on"
reset; FILTER_SETTLE_SECONDS=2; SECONDS=0; filter_settle 100; check "code 0" "$?" 0
check "bounded" "$((SECONDS <= 4))" 1
has "said" "$(cat "$SAID")" "not restarted by the configuration daemon, going on"

echo "-- restarted and a service still stopped at the bound: said as such"
reset; FILTER_SETTLE_SECONDS=2; : > "$T/down"; echo 200 > "$ZIMBRA/log/amavisd.pid"; filter_settle 100; check "code 0" "$?" 0
has "said" "$(cat "$SAID")" "ALERT mail filter: restarted by the configuration daemon, and not all services running since"

echo "-- no filter on this server: nothing waited"
reset; rm -f "$ZIMBRA/log/amavisd.pid"; SECONDS=0; filter_settle ""; check "at once" "$((SECONDS < 2))" 1

echo "-- wired in configure"
c=$(sed -n '/^configure() {$/,/^}$/p' "$I")
has "the master is noted right after the accounts" "$(grep -A1 -x '    train_accounts_repair' <<<"$c")" 'filter_before=\$\(filter_pid\)'
check "waited for at the end of configure, after the modules" \
    "$(grep -nE 'module_run "\$m"|filter_settle "\$filter_before"' <<<"$c" | sed -E 's/^[0-9]+:[[:space:]]*//; s/.*filter_settle.*/settle/; s/.*module_run.*/run/' | tr '\n' ' ')" \
    "run settle "

echo "$n checks, $bad FAIL"
[ "$bad" = 0 ]
