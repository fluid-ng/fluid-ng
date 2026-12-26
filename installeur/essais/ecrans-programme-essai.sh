#!/bin/bash
# The screens program (fluid-ng-installer-screens): tui_screens_program and its place in tui_main. The function is read from the
# installer (everything before its dispatch) and played on a temporary folder with a fake program. What is checked: nothing printed when the
# program is absent, a link, not executable, writable by group or others, not listed in MANIFEST.sha256, listed with another sum, or when its
# --selftest fails or hangs; its path printed when all holds; FLUIDNG_INSTALLER_SCREENS=whiptail keeps the whiptail screens; the reason in the
# log; tui_main starts it with --installer and --answers, after the lock, and does not need whiptail for it.
#   bash installeur/essais/ecrans-programme-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
nd=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$I" | cut -d: -f1)
head -n $((nd - 1)) "$I" > "$T/fonctions.sh"
# shellcheck disable=SC1091
source "$T/fonctions.sh"
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
LOG=$T/log; : > "$LOG"
INSTALLER_DIR=$T/dir; mkdir -p "$INSTALLER_DIR"
P=$INSTALLER_DIR/fluid-ng-installer-screens
mk() { # mk <selftest exit code> [sleep]
    rm -f "$P"; printf '#!/bin/sh\n[ "$1" = --selftest ] && { %s exit %s; }\nexit 0\n' "${2:+sleep $2;}" "$1" > "$P"; chmod 755 "$P"
    printf '%s  fluid-ng-installer-screens\n' "$(sha256sum "$P" | cut -d' ' -f1)" > "$INSTALLER_DIR/MANIFEST.sha256"
}
unset FLUIDNG_INSTALLER_SCREENS; FLUIDNG_INSTALLER_SCREENS_WAIT=1
check "no program: nothing, nothing in the log" "$(tui_screens_program; wc -c < "$LOG" | tr -d ' ')" 0
mk 0
check "a usable program: its path" "$(tui_screens_program)" "$P"
check "FLUIDNG_INSTALLER_SCREENS=whiptail: nothing" "$(FLUIDNG_INSTALLER_SCREENS=whiptail tui_screens_program)" ""
: > "$LOG"; mk 1
check "--selftest returns 1: nothing" "$(tui_screens_program)" ""
check "… the reason is in the log" "$(grep -c 'selftest did not return 0' "$LOG")" 1
mk 0 5; : > "$LOG"
check "--selftest hangs: nothing, after the wait" "$(tui_screens_program)" ""
mk 0; chmod 644 "$P"; : > "$LOG"
check "not executable: nothing" "$(tui_screens_program)" ""
mk 0; chmod 775 "$P"; : > "$LOG"
check "writable by the group: nothing" "$(tui_screens_program)" ""
check "… the reason is in the log" "$(grep -c 'writable by group or others' "$LOG")" 1
mk 0; : > "$INSTALLER_DIR/MANIFEST.sha256"; : > "$LOG"
check "not listed in MANIFEST.sha256: nothing" "$(tui_screens_program)" ""
check "… the reason is in the log" "$(grep -c 'no line for it' "$LOG")" 1
mk 0; printf '%s  fluid-ng-installer-screens\n' "$(printf x | sha256sum | cut -d' ' -f1)" > "$INSTALLER_DIR/MANIFEST.sha256"; : > "$LOG"
check "listed with another sum: nothing" "$(tui_screens_program)" ""
mk 0; mv "$P" "$T/real"; ln -s "$T/real" "$P"; : > "$LOG"
check "a link: nothing" "$(tui_screens_program)" ""
rm -f "$P"
grep -q 'if \[ -n "$running" \] || ! installed; then prog=$(tui_screens_program); fi' "$I" && ok "tui_main looks for it on a machine without Zimbra, or where an installation runs" || ko "tui_main does not look for it"
grep -q '\[ -z "$prog" \] || exec "$prog" --installer "$TUI_SELF" --answers "$TUI_FILE"' "$I" && ok "tui_main starts it with --installer and --answers" || ko "tui_main does not start it"
run=$(grep -n 'if \[ -e "$STATE/verrou" \] && ! flock -n "$STATE/verrou" true; then running=1; fi' "$I" | head -1 | cut -d: -f1); ex=$(grep -n 'exec "$prog" --installer' "$I" | head -1 | cut -d: -f1); ins=$(grep -n '^    if installed; then$' "$I" | tail -1 | cut -d: -f1)
[ -n "$run" ] && [ -n "$ex" ] && [ -n "$ins" ] && [ "$run" -lt "$ex" ] && [ "$ex" -lt "$ins" ] && ok "… an installation that runs is looked for, and the program started, before the test of an installation that was cut" || ko "the order of the tests: run=$run exec=$ex installed=$ins"
echo "-- tui_main starts the program, played for real (a pseudo-terminal, a copy of the installer, a program that notes its arguments)"
if command -v script > /dev/null 2>&1; then
    R=$T/run; mkdir -p "$R"; cp "$I" "$R/fluid-ng-installer"; chmod 755 "$R/fluid-ng-installer"
    printf '#!/bin/sh\n[ "$1" = --selftest ] && exit 0\nprintf "%%s\\n" "$@" > %s/args\nexit 0\n' "$T" > "$R/fluid-ng-installer-screens"; chmod 755 "$R/fluid-ng-installer-screens"
    printf '%s  fluid-ng-installer-screens\n' "$(sha256sum "$R/fluid-ng-installer-screens" | cut -d' ' -f1)" > "$R/MANIFEST.sha256"
    rm -f "$T/args"
    FLUIDNG_INSTALLER_TUI_ANY_USER=1 FLUIDNG_INSTALLER_TUI_ANY_TREE=1 FLUIDNG_INSTALLER_TUI_FILE=$T/rep.conf FLUIDNG_INSTALLER_LANG=fr TERM=xterm \
        script -qec "$R/fluid-ng-installer" /dev/null > /dev/null 2>&1
    check "the program got --installer, --answers and --lang, in this order (en: the French file is not in this folder, so the screens fall back to English)" "$(tr '\n' ' ' < "$T/args" 2>/dev/null)" "--installer $R/fluid-ng-installer --answers $T/rep.conf --lang en "
    rm -f "$T/args"
    FLUIDNG_INSTALLER_SCREENS=whiptail FLUIDNG_INSTALLER_TUI_ANY_USER=1 FLUIDNG_INSTALLER_TUI_ANY_TREE=1 FLUIDNG_INSTALLER_TUI_FILE=$T/rep.conf TERM=xterm \
        script -qec "$R/fluid-ng-installer" /dev/null > /dev/null 2>&1 < /dev/null
    [ ! -e "$T/args" ] && ok "FLUIDNG_INSTALLER_SCREENS=whiptail: the program is not started" || ko "the program was started although whiptail was asked"
else
    echo "script is not there: the played start is not tried"
fi
echo "-- relaunched while an installation runs: followed, never offered to be finished (played: a lock held, the program or not)"
if command -v script > /dev/null 2>&1 && command -v flock > /dev/null 2>&1; then
    R2=$T/run2; mkdir -p "$R2" "$T/st"
    cp "$I" "$R2/fluid-ng-installer"; chmod 755 "$R2/fluid-ng-installer"
    python3 -I - "$R2/fluid-ng-installer" "$T/st" "$T/inst.log" <<'PY'
import re, sys
p, st, lg = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
s = re.sub(r"^STATE=.*$", "STATE=" + st, s, count=1, flags=re.M)
s = re.sub(r"^LOG=.*$", "LOG=" + lg, s, count=1, flags=re.M)
open(p, "w", encoding="utf-8").write(s)
PY
    printf '2026-12-26 07:00:00 installation: install.sh, non-interactive (25 to 30 minutes)\n' > "$T/inst.log"
    printf '#!/bin/sh\n[ "$1" = --selftest ] && exit 0\nprintf "%%s\\n" "$@" > %s/args2\nexit 0\n' "$T" > "$R2/fluid-ng-installer-screens"; chmod 755 "$R2/fluid-ng-installer-screens"
    printf '%s  fluid-ng-installer-screens\n' "$(sha256sum "$R2/fluid-ng-installer-screens" | cut -d' ' -f1)" > "$R2/MANIFEST.sha256"
    play() { # play <lock file> : the installer relaunched while that lock is held; its output in $T/out
        rm -f "$T/args2" "$T/out"; : > "$T/st/$1"
        flock "$T/st/$1" sleep 20 & holder=$!; sleep 1
        FLUIDNG_INSTALLER_TUI_ANY_USER=1 FLUIDNG_INSTALLER_TUI_ANY_TREE=1 FLUIDNG_INSTALLER_TUI_FILE=$T/rep2.conf TERM=xterm \
            script -qec "$R2/fluid-ng-installer" "$T/out" > /dev/null 2>&1
        kill $holder 2>/dev/null; wait $holder 2>/dev/null
    }
    play verrou
    [ -s "$T/args2" ] && ok "the install lock held: the screens program is started, to follow" || ko "the install lock held: the program was not started"
    play screens.lock
    [ -s "$T/args2" ] && ok "the program's own lock held: the program is started" || ko "screens.lock held: the program was not started"
    rm -f "$R2/fluid-ng-installer-screens"; rm -f "$T/st/screens.lock"
    play verrou
    check "without the program: the message says an installation is running, and where" "$(grep -c 'already running' "$T/out")" 1
    check "… with its last line" "$(grep -c 'install.sh, non-interactive' "$T/out")" 1
    check "… and the command to follow it" "$(grep -c 'tail -f ' "$T/out")" 1
    check "… it offers nothing to finish" "$(grep -ciE 'Install them|installation was cut|Resume with' "$T/out")" 0
else
    echo "script or flock is not there: the relaunch is not played"
fi
echo "ecrans-programme-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
