#!/bin/bash
# The proxy restarted by Zimbra's configuration daemon in the middle of a module's install: configure waits for that
# restart before the modules (proxy_settle), and tries a failed install once more when the proxy is back. The functions
# are read from the installer; the daemon, the proxy and the module are fakes.
#   bash installeur/essais/proxy-essai.sh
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
for f in proxy_pid proxy_ready proxy_settle module_retry; do take "$f"; done
ZIMBRA=$T/zimbra; mkdir -p "$ZIMBRA/log"; SAID=$T/said; PROXY_SETTLE_ROUNDS=150
say() { echo "$*" >> "$SAID"; }
ev() { echo "$*" >> "$SAID"; }
# The proxy runs when its pid file is there.
as_zimbra() { [ -s "$ZIMBRA/log/nginx.pid" ]; }
sleep() { command sleep 0.05; }
reset() { echo 100 > "$ZIMBRA/log/nginx.pid"; : > "$SAID"; : > "$T/runs"; }
# The daemon's restart, a little after the setting: the proxy gone for a moment, then another master.
daemon_restarts() { ( command sleep 0.4; rm -f "$ZIMBRA/log/nginx.pid"; command sleep 0.6; echo 200 > "$ZIMBRA/log/nginx.pid" ) & }
# A module's install that checks the proxy half way, as fluid-ng-gateway-config does, and gives up if it is gone.
module_run() { echo "$1" >> "$T/runs"; command sleep 0.6; [ -s "$ZIMBRA/log/nginx.pid" ]; }

echo "-- the defect: without waiting, the restart falls in the middle of the install"
reset; daemon_restarts
module_run gateway; check "the install fails" "$?" 1
wait

echo "-- the daemon's restart is waited for, then the module installs at the first try"
reset; daemon_restarts
proxy_settle 100
module_run gateway; check "the install passes" "$?" 0
has "said: it waits" "$(cat "$SAID")" "waiting for Zimbra's configuration daemon"
has "said: restarted" "$(cat "$SAID")" "proxy: restarted with the new settings"
has "the screens are told what is waited for" "$(cat "$SAID")" "note note=Waiting for Zimbra to restart its proxy"
wait

echo "-- the restart already made when we look: no wait"
reset; echo 200 > "$ZIMBRA/log/nginx.pid"; SECONDS=0; proxy_settle 100
check "at once" "$((SECONDS < 2))" 1

echo "-- no restart at all: bounded, said, goes on"
reset; PROXY_SETTLE_ROUNDS=4; proxy_settle 100; check "code 0" "$?" 0
has "said" "$(cat "$SAID")" "not restarted by the configuration daemon, going on"
PROXY_SETTLE_ROUNDS=150

echo "-- no proxy before (none on this server): nothing waited, nothing said"
reset; proxy_settle ""; check "silent" "$(wc -c < "$SAID" | tr -d ' ')" 0

echo "-- the safety net: a failed install is tried once more, once the proxy is back"
reset; rm -f "$ZIMBRA/log/nginx.pid"; ( command sleep 0.3; echo 200 > "$ZIMBRA/log/nginx.pid" ) &
module_retry gateway 1; check "the second try passes" "$?" 0
check "one more run, not two" "$(wc -l < "$T/runs" | tr -d ' ')" 1
has "said with the code of the first" "$(cat "$SAID")" "module gateway: install failed \(code 1\); waiting for the proxy, then one more try"
wait
reset; module_run() { echo "$1" >> "$T/runs"; return 5; }
module_retry gateway 5; check "a failure that stays keeps its code" "$?" 5
check "one more run only" "$(wc -l < "$T/runs" | tr -d ' ')" 1

echo "-- a first restart already behind the reading, the one still owed is waited for"
module_run() { echo "$1" >> "$T/runs"; command sleep 0.6; [ -s "$ZIMBRA/log/nginx.pid" ]; }
reset; echo 150 > "$ZIMBRA/log/nginx.pid"; before=$(proxy_pid); daemon_restarts
proxy_settle "$before"; module_run gateway; check "the install passes" "$?" 0
wait

echo "-- wired in configure"
c=$(sed -n '/^configure() {$/,/^}$/p' "$I")
has "noted after the settings" "$(grep -A4 -x '    smtp_origip_setting' <<<"$c")" 'proxy_before=\$\(proxy_pid\)'
check "noted, then the reload, then waited for, then the modules" \
    "$(grep -nE 'proxy_before=\$|zmproxyctl reload|proxy_settle "\$proxy_before"|module_run "\$m"' <<<"$c" | sed -E 's/^[0-9]+:[[:space:]]*//; s/.*zmproxyctl reload.*/reload/; s/.*proxy_before=.*/note/; s/.*proxy_settle.*/settle/; s/.*module_run.*/run/' | tr '\n' ' ')" \
    "note reload settle run "
has "a failed install goes to the safety net" "$c" 'module_retry "\$m" "\$mrc"'

echo "$n checks, $bad FAIL"
[ "$bad" = 0 ]
