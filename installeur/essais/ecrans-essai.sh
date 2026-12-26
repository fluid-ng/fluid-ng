#!/bin/bash
# Essays of the screens of fluid-ng-installer, driven by tmux: the keys are sent, the screen is read, the answers
# file written is compared with the expected one. The children (check, install, configure, status, the apt step) are
# replaced by a fake program (FLUIDNG_INSTALLER_TUI_CMD): the screens and the file are proved here, the real chain by the
# installation of the VMs. On the build machine or a trial VM, as root (sudo), never on the Mac:
#   sudo bash installeur/essais/ecrans-essai.sh                        (the installer next to it)
#   INST=/path/to/another-installer sudo -E bash installeur/essais/ecrans-essai.sh
# Needs tmux and whiptail. One line per check, "ok ..." or "FAIL ...", then "ecrans-essai: N ok, M FAIL"; code 0 only
# without FAIL. Run against an installer without the screens, every check of a refusal and of a screen is red.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
command -v tmux > /dev/null && command -v whiptail > /dev/null || { echo "ecrans-essai: tmux and whiptail are needed"; exit 1; }
T=$(mktemp -d)
trap 'tmux kill-server 2> /dev/null; rm -rf "${T:?}"' EXIT
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1 (got '$2', wanted '$3')"; fi; }
mkdir -p "$T/tmp" "$T/work"
cp "$INST" "$T/work/fluid-ng-installer"; chmod 755 "$T/work/fluid-ng-installer"
[ ! -f "$(dirname "$INST")/fluid-ng-installer.fr" ] || cp "$(dirname "$INST")/fluid-ng-installer.fr" "$T/work/"
chmod 711 "$T"; chmod -R go+rX "$T/work"
# The fake of the children: it says what it is asked, in a log, and answers 0 (FAKE_CODE sets the code of one command).
cat > "$T/fake" <<'EOF'
#!/bin/bash
echo "$*" >> "${FAKE_LOG:-/dev/null}"
case $1 in
    check) echo "fake check: host $(sed -n 's/^HOSTNAME=//p' "$2")"; echo "keys: apt [$(sed -n 's/^APT_URI=//p' "$2")] ip [$(sed -n 's/^IP=//p' "$2")] ram [$(sed -n 's/^MIN_RAM_MB=//p' "$2")]"; echo "mods: [$(sed -n 's/^MODULES=//p' "$2")]"; echo "checks: ok"; [ "${FAKE_CODE_CHECK:-0}" = 0 ] || { echo "ERROR: fake check refuses"; exit "$FAKE_CODE_CHECK"; } ;;
    install) grep -E '^(MODULES|OPEN_CONSOLE)=' "$2" > "${FAKE_LOG:-/dev/null}.keys" 2>/dev/null; echo "fake install"; [ -z "${FAKE_LONG:-}" ] || echo "ERROR: install.sh: a refusal whose line is much longer than the screen is wide, and which ends with the reason: END-OF-LINE-MARK"; sleep "${FAKE_SLEEP:-1}"; [ -z "${FAKE_MARK:-}" ] || touch "$FAKE_MARK"; [ "${FAKE_CODE_INSTALL:-0}" = 0 ] || exit "$FAKE_CODE_INSTALL" ;;
    hosts-plan) [ -z "${FAKE_HOSTS:-}" ] || cat "$FAKE_HOSTS"; exit "${FAKE_HOSTS_CODE:-0}" ;;
    apt-modules) echo "fake apt: $*" ;;
    configure) echo "fake configure: modules $(sed -n 's/^MODULES=//p' "$2")" ;;
    status) echo "fake status" ;;
esac
exit 0
EOF
chmod 755 "$T/fake"
S=essai
env_base() { echo "TERM=xterm FLUIDNG_INSTALLER_TUI_ANY_TREE=1 FLUIDNG_INSTALLER_TUI_CMD=$T/fake FLUIDNG_INSTALLER_TUI_FILE=$T/answers TMPDIR=$T/tmp FAKE_LOG=$T/fake.log LC_ALL=C"; }
# start <extra env...> : the installer in a tmux window of 100 x 30, the code in $T/rc
start() {
    tmux kill-server 2> /dev/null; rm -f "$T/rc"
    tmux new-session -d -s $S -x "${COLS:-100}" -y "${ROWS:-30}" "cd $T/work && env $(env_base) $* ./fluid-ng-installer; echo \$? > $T/rc; sleep 1"
}
cap() { tmux capture-pane -p -t $S 2> /dev/null; }
keys() { tmux send-keys -t $S "$@"; }
# wait_for <text> [seconds]: the text on the screen, else the screen is left in $T/last
wait_for() {
    local i n=$(( ${2:-8} * 5 ))
    for ((i = 0; i < n; i++)); do cap > "$T/last"; grep -qF -- "$1" "$T/last" && return 0; sleep 0.2; done
    return 1
}
wait_rc() { local i; for ((i = 0; i < 100; i++)); do [ -f "$T/rc" ] && { cat "$T/rc"; return 0; }; sleep 0.2; done; echo none; }
# type <text> : clear the field of the input box, then type
type_in() { local i; for ((i = 0; i < 60; i++)); do keys BSpace; done; keys -l -- "$1"; }
body() { grep -vE '^#' "$1" | sed '/^$/d'; }
expect_screen() { if wait_for "$2" "${3:-8}"; then ok "$1"; else nok "$1 (not on the screen: $2; the screen: $(grep -v "^ *$" "$T/last" | tr -s " xq" | head -n 8 | tr "\n" "|"))"; fi; }
fresh() { rm -f "$T/answers" "$T"/answers.before-* "$T/fake.log" "$T/mark" "$T/rc"; rm -rf "$T/tmp" && mkdir -p "$T/tmp"; }
# The common way up to the summary, with the defaults of the essay: it types the name and the domain.
to_name() { expect_screen "$1: check shown" "fake check"; keys Enter; }
to_modules() { wait_for "Full name of this server" 6; type_in "mail.example.org"; keys Enter; wait_for "Mail domain" 4; type_in "example.org"; keys Enter; if wait_for "leads to no address" 8; then keys Enter; fi; }

flat() { tr -d '│┌┐└┘─├┤▒█' | tr '\n' ' ' | tr -s ' '; }
whole() { # whole <label> <text> [seconds]: the screen holds the text, whatever the wrapping
    local want i n=$(( ${3:-6} * 5 )); want=$(printf '%s' "$2" | tr '\n' ' ' | tr -s ' ')
    for ((i = 0; i < n; i++)); do cap | flat > "$T/flat"; grep -qF -- "$want" "$T/flat" && { ok "$1"; return 0; }; sleep 0.2; done
    nok "$1 (not whole on the screen: $want; the screen: $(head -c 400 "$T/flat"))"
}

# --- T6: without a terminal, as before (usage, code 2)
fresh
out=$(cd "$T/work" && env LC_ALL=C ./fluid-ng-installer < /dev/null 2>&1); rc=$?
check "T6 no terminal: code 2" "$rc" 2
case $out in *"fluid-ng-installer check"*) ok "T6 no terminal: the usage" ;; *) nok "T6 no terminal: the usage is not said" ;; esac

# --- T7: the refusals before any screen
fresh
mkdir -p "$T/nowt"; for f in /usr/bin/*; do [ "${f##*/}" = whiptail ] || ln -sf "$f" "$T/nowt/${f##*/}"; done
start PATH="$T/nowt:/usr/sbin:/sbin"
if wait_for "whiptail" 6; then ok "T7 no whiptail: said"; else nok "T7 no whiptail: not said"; fi
check "T7 no whiptail: code 2" "$(wait_rc)" 2
[ ! -f "$T/answers" ] && ok "T7 no whiptail: nothing written" || nok "T7 no whiptail: a file was written"
fresh; COLS=60 ROWS=15 start
wait_for "80 columns" 6 && ok "T7 small terminal: said" || nok "T7 small terminal: not said"
check "T7 small terminal: code 2" "$(wait_rc)" 2
fresh
start TERM=dumb
wait_for "known TERM" 6 && ok "T7 TERM dumb: said" || nok "T7 TERM dumb: not said"
check "T7 TERM dumb: code 2" "$(wait_rc)" 2
fresh
tmux kill-server 2> /dev/null; rm -f "$T/rc"
tmux new-session -d -s $S -x 100 -y 30 "cd $T/work && env $(env_base) FLUIDNG_INSTALLER_TUI_ANY_USER= setpriv --reuid=65534 --regid=65534 --clear-groups ./fluid-ng-installer; echo \$? > $T/rc; sleep 1"
wait_for "run as root" 6 && ok "T7 not root: said" || nok "T7 not root: not said"
check "T7 not root: code 1" "$(wait_rc)" 1
tmux kill-server 2> /dev/null

# --- T1: everything accepted, the client address of the SSH session proposed
fresh
start SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T1
to_modules
expect_screen "T1 modules screen" "Space to tick"
# the second factor is not spoken of on any screen: not offered, not asked, not advised
no_factor() { cap > "$T/last"; if grep -qiE "factor|2fa|authentication" "$T/last"; then nok "$1 (the second factor is on the screen)"; else ok "$1: no word of the second factor"; fi; }
no_factor "T1 modules"
grep -qiE "webmail" "$T/last" && grep -qi "console" "$T/last" && ok "T1 the modules screen shows the webmail and the console" || nok "T1 the modules screen lacks the webmail or the console"
keys Enter
expect_screen "T1 summary, straight after the modules: no firewall screen, no networks screen" "about 40 minutes"
no_factor "T1 summary"
check "T1 … no word of the firewall, of the networks, of an address" "$(grep -ciE 'firewall|networks|198\.51\.100|reachable' "$T/last")" 0
keys Enter
expect_screen "T1 done" "Installed." 40
no_factor "T1 done"
expect_screen "T1 done: Zimbra's old console is said closed, with where to read how to open it" "old administration console (7071)" 2
check "T1 … no mention of an address" "$(grep -c '198.51.100' "$T/last")" 0
keys Enter
check "T1 code 0" "$(wait_rc)" 0
cat > "$T/expect1" <<'EOF'
HOSTNAME=mail.example.org
DOMAIN=example.org
FIREWALL=yes
OPEN_CONSOLE=ngadmin
SPELL=no
CONVERT=no
MODULES=fluid-ng-front fluid-ng-admin fluid-ng-2fa
EOF
if diff <(body "$T/answers" | sort) <(sort "$T/expect1") > "$T/diff"; then ok "T1 the answers file is the expected one"; else nok "T1 the answers file differs: $(head -n 4 "$T/diff" | tr '\n' ' ')"; fi
check "T1 the children ran in order" "$(awk '{print $1}' "$T/fake.log" | tr '\n' ' ')" "check hosts-plan install apt-modules configure status "
check "T1 mode of the file" "$(stat -c %a "$T/answers")" 600
check "T1 the file given to install has neither MODULES nor OPEN_CONSOLE (the packages and the console are not there yet)" "$(cat "$T/fake.log.keys" 2>/dev/null | wc -l | tr -d ' ')" 0

# --- T2: the modules changed (gateway ticked, convert ticked)
fresh
start SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T2; to_modules
expect_screen "T2 modules" "Space to tick"
# webmail, console, gateway, ActiveSync, spell checker, convert: the gateway and convert are ticked
keys Down Down Space Down Down Down Space Enter
expect_screen "T2 summary" "about 40" 6
keys Enter; wait_for "Installed." 40; keys Enter
wait_rc > /dev/null
check "T2 MODULES" "$(sed -n 's/^MODULES=//p' "$T/answers")" "fluid-ng-front fluid-ng-admin fluid-ng-2fa fluid-ng-gateway fluid-ng-convert"
check "T2 SPELL no, CONVERT left to its default" "$(sed -n 's/^\(CONVERT\|SPELL\)=/\1=/p' "$T/answers" | tr '\n' ' ')" "SPELL=no "

# --- T3: what the file already says is respected: the firewall, the networks, the console left closed
fresh
printf 'HOSTNAME=keep.example.org\nDOMAIN=example.org\nFIREWALL=external\nOPEN_CONSOLE=no\nADMIN_NETWORKS=192.0.2.0/24\n' > "$T/answers"
start
expect_screen "T3 the file exists" "Resume"
keys Enter
to_name T3
wait_for "Full name of this server" 6; keys Enter; wait_for "Mail domain" 4; keys Enter; if wait_for "leads to no address" 8; then keys Enter; fi
wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter; wait_for "Installed." 40
check "T3 done: 7071 is not said closed when ADMIN_NETWORKS names networks" "$(cap | grep -c 'old administration console')" 0
keys Enter; wait_rc > /dev/null
check "T3 FIREWALL=external kept" "$(sed -n 's/^FIREWALL=//p' "$T/answers")" external
check "T3 OPEN_CONSOLE=no kept" "$(sed -n 's/^OPEN_CONSOLE=//p' "$T/answers")" no
check "T3 ADMIN_NETWORKS kept" "$(sed -n 's/^ADMIN_NETWORKS=//p' "$T/answers")" "192.0.2.0/24"
tmux kill-server 2> /dev/null

# --- T4: a file of the expert resumed: only the lines of the screens change
fresh
cat > "$T/answers" <<'EOF'
# my own comment, kept
HOSTNAME=old.example.org
DOMAIN=example.org
#ADMIN=admin@example.org
FIREWALL=yes
TRUSTED_PROXIES=192.0.2.2 192.0.2.3
HSTS=auto
MODULES=zcs-ng-front zcs-ng-admin zcs-ng-2fa
#OPEN_CONSOLE=no
EOF
cp "$T/answers" "$T/before"
start
expect_screen "T4 the file exists" "Resume"
keys Enter
to_name T4
wait_for "Full name of this server" 6; type_in "new.example.org"; keys Enter; wait_for "Mail domain" 4; keys Enter; if wait_for "leads to no address" 8; then keys Enter; fi
wait_for "Space to tick" 4; keys Enter
wait_for "about 40" 4; keys Enter; wait_for "Installed." 40; keys Enter; wait_rc > /dev/null
changed=$(diff "$T/before" "$T/answers" | grep -E '^[<>]' | sed 's/^[<>] //' | grep -v '^#' | sed 's/=.*//' | sort -u | tr '\n' ' ')
check "T4 only the keys of the screens changed" "$changed" "CONVERT HOSTNAME MODULES OPEN_CONSOLE SPELL "
grep -q "^TRUSTED_PROXIES=192.0.2.2 192.0.2.3$" "$T/answers" && grep -q "^# my own comment, kept$" "$T/answers" && grep -q "^HSTS=auto$" "$T/answers" && ok "T4 the expert lines and the comment are untouched" || nok "T4 an expert line was touched"
check "T4 the modules are written with the new names" "$(sed -n 's/^MODULES=//p' "$T/answers")" "fluid-ng-front fluid-ng-admin fluid-ng-2fa"
check "T4 the MODULES line did not move" "$(grep -n '^MODULES=' "$T/before" | cut -d: -f1)" "$(grep -n '^MODULES=' "$T/answers" | cut -d: -f1)"
ls "$T"/answers.before-* > /dev/null 2>&1 && ok "T4 a copy .before is kept at the write" || nok "T4 no copy .before"

# --- T5: a file that the installer refuses: said, left as it is until Install, the screens start again
fresh
printf 'BOGUS_KEY=1\nHOSTNAME=x.example.org\n' > "$T/answers"
start
expect_screen "T5 the refusal of the file is said" "is refused"
keys Enter; sleep 1
[ "$(cat "$T/answers")" = "$(printf 'BOGUS_KEY=1\nHOSTNAME=x.example.org')" ] && ok "T5 the refused file is left as it is until Install" || nok "T5 the refused file was touched"
keys Escape; tmux kill-server 2> /dev/null

# --- T8: Escape on the name screen asks to quit: nothing written, the temporary directory removed
fresh
start
to_name T8
wait_for "Full name of this server" 6
keys Escape
expect_screen "T8 the quit question" "Quit the screens"
keys Enter
check "T8 quit: code 0" "$(wait_rc)" 0
[ ! -f "$T/answers" ] && ok "T8 quit: no file" || nok "T8 quit: a file was written"
ls -d "$T"/tmp/fluid-ng-screens.* > /dev/null 2>&1 && nok "T8 the temporary directory stays" || ok "T8 the temporary directory is removed"

# --- T8b: a file present, Start again, then Quit: the file is untouched and no copy is made
fresh
printf 'HOSTNAME=keep.example.org\nDOMAIN=example.org\nFIREWALL=yes\n' > "$T/answers"
cp "$T/answers" "$T/before"
start
expect_screen "T8b the file question" "Start again"
keys Right Enter
to_name T8b
wait_for "Full name of this server" 6
keys Escape
expect_screen "T8b the quit question" "Quit the screens"
keys Enter
check "T8b quit: code 0" "$(wait_rc)" 0
cmp -s "$T/answers" "$T/before" && ok "T8b the file is as it was" || nok "T8b the file was changed"
ls "$T"/answers.before-* > /dev/null 2>&1 && nok "T8b a copy was made before Install" || ok "T8b no copy before Install"

# --- T13: a comment after a value is cut, the last line of a key wins; the firewall of the file stays, as the screens write it
fresh
printf 'HOSTNAME=a.example.org # a comment\nDOMAIN=example.org\nFIREWALL=non\nFIREWALL=externe # last wins\n' > "$T/answers"
start
expect_screen "T13 resume" "Resume"
keys Enter
to_name T13
wait_for "Full name of this server" 6
check "T13 the host name without the comment" "$(grep -c 'a.example.org #' "$T/last")" 0
keys Enter; wait_for "Mail domain" 4; keys Enter; if wait_for "leads to no address" 8; then keys Enter; fi
wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter; wait_for "Installed." 40; keys Enter; wait_rc > /dev/null
check "T13 the last FIREWALL line is the word the installer reads, external" "$(sed -n 's/^FIREWALL=//p' "$T/answers" | tail -n 1)" external
tmux kill-server 2> /dev/null

# --- T13b: two active lines of a key: kept as they are, no screen asks about them
fresh
printf 'HOSTNAME=a.example.org\nDOMAIN=example.org\nFIREWALL=yes\nADMIN_NETWORKS=192.0.2.1\n  ADMIN_NETWORKS=192.0.2.2\n' > "$T/answers"
start SSH_CONNECTION=
expect_screen "T13b resume" "Resume"
keys Enter
to_name T13b
wait_for "Full name of this server" 6; keys Enter; wait_for "Mail domain" 4; keys Enter; if wait_for "leads to no address" 8; then keys Enter; fi
wait_for "Space to tick" 4; keys Enter
wait_for "about 40" 4; keys Enter; wait_for "Installed." 40; keys Enter; wait_rc > /dev/null
check "T13b the ADMIN_NETWORKS lines of the file are kept as they are, no screen asks about them" "$(grep -c 'ADMIN_NETWORKS=' "$T/answers")|$(sed -n 's/^ *ADMIN_NETWORKS=//p' "$T/answers" | tail -n 1)" "2|192.0.2.2"

# --- T14: the keys of the answers file reach the check (the apt source, IP, MIN_RAM_MB): the provisional file carries them
fresh
printf 'HOSTNAME=a.example.org\nDOMAIN=example.org\nFIREWALL=yes\nAPT_URI=http://127.0.0.1:8150\nIP=192.0.2.9\nMIN_RAM_MB=2000\n' > "$T/answers"
start SSH_CONNECTION=
expect_screen "T14 resume" "Resume"
keys Enter
expect_screen "T14 the check was given the APT_URI of the file" "keys: apt [http://127.0.0.1:8150] ip [192.0.2.9] ram [2000]"
tmux kill-server 2> /dev/null

# --- T14b: MODULES of the file does not reach the check (their packages are not there yet on a blank machine)
fresh
printf 'HOSTNAME=a.example.org\nDOMAIN=example.org\nFIREWALL=yes\nMODULES=fluid-ng-front fluid-ng-admin\n' > "$T/answers"
start SSH_CONNECTION=
expect_screen "T14b resume" "Resume"
keys Enter
expect_screen "T14b the check was not given MODULES" "mods: []"
tmux kill-server 2> /dev/null

# --- T14c: Start again: the keys of the old file do not reach the check (the file will be dropped)
fresh
printf 'HOSTNAME=a.example.org\nDOMAIN=example.org\nFIREWALL=yes\nAPT_URI=http://127.0.0.1:8150\nIP=192.0.2.9\n' > "$T/answers"
start SSH_CONNECTION=
expect_screen "T14c the file question" "Start again"
keys Right Enter
expect_screen "T14c the check was given neither APT_URI nor IP" "keys: apt [] ip [] ram []"
tmux kill-server 2> /dev/null

# --- T9: French, and the same keys in both languages
fresh
start LC_ALL=C.UTF-8 FLUIDNG_INSTALLER_LANG=fr SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
expect_screen "T9 French check" "Vérification de la machine"
keys Enter
expect_screen "T9 French name screen" "Nom du serveur"
tmux kill-server 2> /dev/null
if [ -f "$T/work/fluid-ng-installer.fr" ]; then
    en=$(sed -n 's/^    \[\([a-z_0-9]*\)\]=".*/\1/p' "$T/work/fluid-ng-installer" | sort)
    fr=$(grep -vE '^(#|$)' "$T/work/fluid-ng-installer.fr" | sed 's/|.*//' | sort)
    check "T9 the keys of the two languages are the same" "$(echo "$fr" | tr '\n' ' ')" "$(echo "$en" | tr '\n' ' ')"
    longest=$(grep -vE '^(#|$)' "$T/work/fluid-ng-installer.fr" | sed 's/^[^|]*|//' | awk '{ n = split($0, p, "\\\\n"); for (i = 1; i <= n; i++) if (length(p[i]) > m) m = length(p[i]) } END { print m }')
    [ "$longest" -le 400 ] && ok "T9 no French text is absurdly long ($longest)" || nok "T9 a French text is too long"
else nok "T9 fluid-ng-installer.fr is missing"; fi

# --- T10: the host name that does not resolve (the 127.0.1.1 line is no longer a warning here: the summary says what the
# installation does about it, T13)
fresh
start
to_name T10; to_modules
expect_screen "T10 a name known to nobody, a 127.0.1.1 line or not: the modules screen follows the warning" "Space to tick" 10
check "T10 … no word of 127.0.1.1 on the screens" "$(grep -c '127.0.1.1' "$T/last")" 0
keys Enter; sleep 0.3; tmux kill-server 2> /dev/null
fresh
start
to_name T10b; wait_for "Full name of this server" 6; type_in "nowhere.invalid"; keys Enter; wait_for "Mail domain" 4; type_in "example.invalid"; keys Enter
expect_screen "T10 a name that does not resolve is said" "leads to no address"
keys Enter; tmux kill-server 2> /dev/null
fresh
start
to_name T10c; wait_for "Full name of this server" 6; type_in "mailserver"; keys Enter
expect_screen "T10 a name without a dot is refused" "is not a full host name"
keys Enter; tmux kill-server 2> /dev/null

# --- T11: the session cut during the installation: the child goes on; a lock held is said
fresh
start FAKE_SLEEP=4 FAKE_MARK="$T/mark" SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T11; to_modules; wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter
wait_for "Installing Zimbra" 6 && ok "T11 the progress screen" || nok "T11 no progress screen"
tmux kill-server; sleep 6
[ -f "$T/mark" ] && ok "T11 the install child went on after the session was cut" || nok "T11 the child stopped with the session"

# --- the failure of a child: said with the last lines, the code kept
fresh
start FAKE_CODE_INSTALL=7 SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T12; to_modules; wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter
expect_screen "T12 the failure is said" "stopped (code" 40
keys Enter
check "T12 the code is kept" "$(wait_rc)" 7
check "T12 configure did not run" "$(grep -c '^configure' "$T/fake.log")" 0

# --- T13: the summary says what the installation writes in the hosts file; T14: a refusal is said, and goes back
fresh
printf 'taken out: 127.0.1.1 mail.example.org mail\nput in: 203.0.113.7 mail.example.org mail\n' > "$T/hp"
start LC_ALL=C.UTF-8 FAKE_HOSTS="$T/hp" SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T13; to_modules; wait_for "Space to tick" 4; keys Enter
expect_screen "T13 the summary says the hosts file is rewritten" "will be rewritten" 6
expect_screen "T13 … the line taken out" "taken out: 127.0.1.1" 2
expect_screen "T13 … the line put in" "put in: 203.0.113.7" 2
tmux kill-server 2> /dev/null
fresh
start SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T13b; to_modules; wait_for "Space to tick" 4; keys Enter
expect_screen "T13 nothing to write: the summary does not speak of the hosts file" "about 40" 6
check "T13 … no word of it" "$(tmux capture-pane -p | grep -ci 'hosts file')" 0
tmux kill-server 2> /dev/null
fresh
printf 'mail.example.org leads to 10.1.1.1, which this machine does not hold. Write in the hosts file the line: 203.0.113.7 mail.example.org mail\n' > "$T/hp"
start LC_ALL=C.UTF-8 FAKE_HOSTS="$T/hp" FAKE_HOSTS_CODE=1 SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T14; to_modules; wait_for "Space to tick" 4; keys Enter
expect_screen "T14 a hosts file that install.sh would refuse is said before Install" "cannot go on" 6
whole "T14 … with the exact line, wrapped" "203.0.113.7 mail.example.org mail" 2
check "T14 … install did not run" "$(grep -c '^install' "$T/fake.log")" 0
tmux kill-server 2> /dev/null

# --- T15: the end of a failed install.sh is wrapped, not cut at the screen's width
fresh
start LC_ALL=C.UTF-8 FAKE_LONG=1 FAKE_CODE_INSTALL=7 SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
to_name T15; to_modules; wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter
expect_screen "T15 the reason at the end of a long line is on the screen" "END-OF-LINE-MARK" 40
keys Enter
tmux kill-server 2> /dev/null

# --- T16: no text is cut, at 80, 100 and 200 columns, in English and in French: the progress screen (the step and the note),
# the failure screen (the end of a long line), the closing screen. The box characters and the line breaks are not the
# text's: what is on the screen, joined, holds the whole text.
unset COLS
for cols in 80 100 200; do
    for lg in en fr; do
        COLS=$cols
        if [ $lg = en ]; then
            L="LC_ALL=C.UTF-8 FLUIDNG_INSTALLER_LANG=en"; note="Do not close this window. If the connection drops, the installation goes on: run the installer again to follow it."
            step="Installing Zimbra"; done_end="check the address, then accept the exception."
        else
            L="LC_ALL=C.UTF-8 FLUIDNG_INSTALLER_LANG=fr"; note="Ne fermez pas cette fenêtre. Si la connexion tombe, l'installation continue : relancez l'installeur pour la suivre."
            step="Installation de Zimbra"; done_end="vérifiez l'adresse, puis acceptez l'exception."
        fi
        fresh
        start $L FAKE_SLEEP=6 SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
        sleep 1; keys Enter; sleep 1
        wait_for_any() { local i; for ((i = 0; i < 60; i++)); do cap > "$T/last"; grep -qE "$1" "$T/last" && return 0; sleep 0.2; done; return 1; }
        # name, domain, then the screens in turn: Enter on each until the progress screen (a screen with the percentage)
        wait_for_any "Full name|Nom complet" && { type_in "mail.example.org"; keys Enter; }
        wait_for_any "Mail domain|Domaine de messagerie" && { type_in "example.org"; keys Enter; }
        for ((k = 0; k < 8; k++)); do
            sleep 1.2; cap > "$T/last"
            grep -q "%" "$T/last" && break
            keys Enter
        done
        whole "T16 $cols $lg: the step, whole" "$step" 6
        whole "T16 $cols $lg: the note, whole" "$note" 6
        grep -qE "setting:|install.sh:|APT_CONFIG" "$T/last" && nok "T16 $cols $lg: an internal line of the log on the progress screen" || ok "T16 $cols $lg: no internal line on the progress screen"
        wait_for_any "Installed|Installé" && whole "T16 $cols $lg: the closing screen, whole" "$done_end" 10
        keys Enter; tmux kill-server 2> /dev/null
    done
    COLS=$cols; fresh
    start LC_ALL=C.UTF-8 FLUIDNG_INSTALLER_LANG=en FAKE_LONG=1 FAKE_CODE_INSTALL=7 SSH_CONNECTION="198.51.100.7\ 51000\ 203.0.113.10\ 22"
    to_name T16; to_modules; wait_for "Space to tick" 4; keys Enter; wait_for "about 40" 4; keys Enter
    whole "T16 $cols en: the failure, the end of the long line, whole" "a refusal whose line is much longer than the screen is wide, and which ends with the reason: END-OF-LINE-MARK" 40
    keys Enter; tmux kill-server 2> /dev/null
done
unset COLS

echo "ecrans-essai: $nb ok, $ko FAIL" | sed "s/ok, $ko FAIL/ok, $ko FAIL/"
[ "$ko" = 0 ] && exit 0 || exit 1
