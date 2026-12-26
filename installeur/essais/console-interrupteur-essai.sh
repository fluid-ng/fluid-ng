#!/bin/bash
# The console's own switch for the administrators' second factor (ADMIN_SECOND_FACTOR of the file of fluid-ng-admin), as
# the installer sets it before the console's install: console_second_factor_conf and what it rests on (second_factor_required,
# console_switch_wanted, console_switch_ok), read from the installer itself and played on a file of the essay.
#   bash installeur/essais/console-interrupteur-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
# The functions, as the installer has them.
one() { grep -E "^$1\(\) \{.*\}\$" "$I" | head -n 1; }
multi() { sed -n "/^$1() {\$/,/^}\$/p" "$I"; }
for f in console_open second_factor_required console_switch_wanted console_switch_ok; do
    t=$(one $f); [ -n "$t" ] && eval "$t" || { ko "$f is not in the installer"; exit 1; }
done
t=$(multi console_second_factor_conf); [ -n "$t" ] && eval "$t" || { ko "console_second_factor_conf is not in the installer"; exit 1; }
say() { echo "$*" >> "$T/said"; }
CONSOLE=fluid-ng-admin
CONSOLE_CONF=$T/conf/fluid-ng-admin.conf
fresh() { rm -rf "$T/conf" "$T/said"; mkdir -p "$T/conf"; }
body() { printf 'ADMIN_ZIMBRA=https://127.0.0.1:8443\nADMIN_RETENTION=24\nADMIN_SECOND_FACTOR=%s\n' "$1"; }

# yes: set to true, the other lines kept, no file made up when there was none
ADMIN_SECOND_FACTOR=yes; OPEN_CONSOLE=no
fresh; console_second_factor_conf
check "yes, no file: the file holds the switch at true" "$(cat "$CONSOLE_CONF" 2> /dev/null)" "ADMIN_SECOND_FACTOR=true"
fresh; body false > "$CONSOLE_CONF"; console_second_factor_conf
check "yes, false there: true, the other lines kept" "$(sort "$CONSOLE_CONF" | paste -sd' ' -)" "ADMIN_RETENTION=24 ADMIN_SECOND_FACTOR=true ADMIN_ZIMBRA=https://127.0.0.1:8443"
# OPEN_CONSOLE alone, ngadmin and all: it no longer requires the second factor: the switch is the operator's
for oc in ngadmin all; do
    ADMIN_SECOND_FACTOR=no; OPEN_CONSOLE=$oc
    fresh; body false > "$CONSOLE_CONF"; cp "$CONSOLE_CONF" "$T/avant"; console_second_factor_conf
    cmp -s "$T/avant" "$CONSOLE_CONF" && ok "OPEN_CONSOLE=$oc without yes: the file is untouched, the switch stays false" || ko "OPEN_CONSOLE=$oc without yes: the file changed"
    fresh; console_second_factor_conf
    [ ! -e "$CONSOLE_CONF" ] && ok "OPEN_CONSOLE=$oc without yes, no file: none made" || ko "OPEN_CONSOLE=$oc without yes: a file was made"
    console_switch_ok && ok "OPEN_CONSOLE=$oc without yes: the switch is not asked for (console_switch_ok)" || ko "OPEN_CONSOLE=$oc: console_switch_ok is false"
    second_factor_required && ko "OPEN_CONSOLE=$oc: second_factor_required is true" || ok "OPEN_CONSOLE=$oc: the second factor is not required"
done
# with yes, the console open or not: true
ADMIN_SECOND_FACTOR=yes; OPEN_CONSOLE=ngadmin
fresh; body false > "$CONSOLE_CONF"; console_second_factor_conf
check "yes with OPEN_CONSOLE=ngadmin: true" "$(grep -c '^ADMIN_SECOND_FACTOR=true$' "$CONSOLE_CONF")" 1
# no and a console not open: the file is the operator's, byte for byte, a false of theirs included; no file made
ADMIN_SECOND_FACTOR=no; OPEN_CONSOLE=no
fresh; body false > "$CONSOLE_CONF"; cp "$CONSOLE_CONF" "$T/avant"; console_second_factor_conf
cmp -s "$T/avant" "$CONSOLE_CONF" && ok "no: the file is untouched, byte for byte (a false of the operator's kept)" || ko "no: the file changed"
fresh; console_second_factor_conf
[ ! -e "$CONSOLE_CONF" ] && ok "no: no file is made" || ko "no: a file was made"
ADMIN_SECOND_FACTOR=no; OPEN_CONSOLE=no
fresh; body true > "$CONSOLE_CONF"; cp "$CONSOLE_CONF" "$T/avant"; console_second_factor_conf
cmp -s "$T/avant" "$CONSOLE_CONF" && ok "no: a true of the operator's is kept" || ko "no: a true was changed"
# a true already there is not written again
ADMIN_SECOND_FACTOR=yes
fresh; body true > "$CONSOLE_CONF"; i=$(stat -c '%i %Y' "$CONSOLE_CONF"); sleep 1; console_second_factor_conf
check "yes, true there: not written again (same inode, same time)" "$(stat -c '%i %Y' "$CONSOLE_CONF")" "$i"
check "yes, true there: nothing said" "$(cat "$T/said" 2> /dev/null)" ""
# another console name: not this file
CONSOLE=zcs-ng-admin; ADMIN_SECOND_FACTOR=yes
fresh; console_second_factor_conf
[ ! -e "$CONSOLE_CONF" ] && ok "a console with the former name: its file is not this one, nothing written" || ko "the former name wrote the file"
CONSOLE=fluid-ng-admin
# a failure is said, not silent
CONSOLE_CONF=/dev/null/conf/fluid-ng-admin.conf
fresh; console_second_factor_conf
case $(cat "$T/said" 2> /dev/null) in
    "ALERT console: the switch of the administrators' second factor could not be set in /dev/null/conf/fluid-ng-admin.conf (ADMIN_SECOND_FACTOR=true): the console does not require it") ok "a failure is said by an ALERT" ;;
    *) ko "a failure is not said: '$(cat "$T/said" 2> /dev/null)'" ;;
esac
console_switch_ok && ko "the switch is not ok after a failure" || ok "console_switch_ok is false when the switch cannot be set"
echo "console-interrupteur-essai: $((n - bad)) ok, $bad FAIL"
[ $bad = 0 ]
