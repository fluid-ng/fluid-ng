#!/bin/bash
# The events of the installer for a program that follows it (FLUIDNG_INSTALLER_EVENTS, docs/installeur.md « Events »): ev, ev_step,
# ev_fail, fail(), plan_print, status_ev, the reasons set by the check and the hosts, the apt step of the modules. The functions are
# read from the installer (everything before its dispatch) and played on a temporary directory. What is checked: every line is JSON
# (python3 -c json), UTF-8, with v, t, ev; quotes, backslashes, new lines and accents are carried; the file is made with mode 600
# and only appended to; without the variable nothing is written and nothing changes; the identifiers of the steps and the reasons
# that are documented are all there; a failure is emitted once, with its reason.
#   bash installeur/essais/evenements-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
command -v python3 > /dev/null || { echo "FAIL python3 absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
n_dispatch=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$I" | cut -d: -f1)
[ -n "$n_dispatch" ] || { echo "FAIL dispatch not found"; exit 1; }
head -n $((n_dispatch - 1)) "$I" > "$T/fonctions.sh"
# shellcheck disable=SC1091
source "$T/fonctions.sh"
# The helpers of the essay, laid after the installer's own (check() is one of them).
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
LOG=$T/installeur.log; : > "$LOG"
STATE=$T/state
say() { echo "$*" >> "$LOG"; }
EVF=$T/evenements.jsonl
validate() { # every line of the file is a JSON object with v, t, ev
    python3 -I - "$1" <<'EOF'
import json, sys
for i, l in enumerate(open(sys.argv[1], encoding="utf-8"), 1):
    o = json.loads(l)
    assert o["v"] == 1 and isinstance(o["t"], str) and o["t"].endswith("Z") and o["ev"] in ("step", "note", "done", "fail"), (i, o)
print("ok")
EOF
}
field() { python3 -I -c 'import json,sys; l=[json.loads(x) for x in open(sys.argv[1], encoding="utf-8")]; print(json.dumps(l[int(sys.argv[2])].get(sys.argv[3]), ensure_ascii=False))' "$1" "$2" "$3"; }
count() { wc -l < "$1" | tr -d ' '; }

echo "-- without the variable: nothing"
EV_FILE=""; rm -f "$EVF"
ev_step check start; ev note x=y; ev_fail a b
check "no file is made" "$([ -e "$EVF" ] && echo yes || echo no)" no

echo "-- a line is a JSON object"
EV_FILE=$EVF; rm -f "$EVF"
ev_step check start
ev_step zimbra start 3 6
ev note text=$'a "quoted" word, a back\\slash,\nand a new line, tab\there, é à ü and 漢字'
ev done urls='@{"webmail":"https://m.example.org/ng/"}' password_file=/root/p flag=@true
check "every line is valid" "$(validate "$EVF")" ok
check "four lines" "$(count "$EVF")" 4
check "the file is mode 600" "$(stat -c %a "$EVF")" 600
check "step: the identifier and the state" "$(field "$EVF" 0 step)$(field "$EVF" 0 state)" '"check""start"'
check "n and of are numbers" "$(field "$EVF" 1 n) $(field "$EVF" 1 of)" "3 6"
check "the text carries the quotes and the accents" "$(field "$EVF" 2 text)" '"a \"quoted\" word, a back\\slash, and a new line, tab here, é à ü and 漢字"'
check "an object is written as it is" "$(field "$EVF" 3 urls)" '{"webmail": "https://m.example.org/ng/"}'
check "true is a boolean" "$(field "$EVF" 3 flag)" true
before=$(count "$EVF"); ev_step check ok
check "the file is appended to, not rewritten" "$(count "$EVF")" $((before + 1))

echo "-- a failure, once, with its reason"
rm -f "$EVF"; EV_FAILED=; EV_REASON=
ev_fail repo_403 "apt.eyona.com refuses" "run again" "detail line"
ev_fail dns "second"
check "one fail line only" "$(count "$EVF")" 1
check "reason, hint, resume" "$(field "$EVF" 0 reason) $(field "$EVF" 0 hint_en) $(field "$EVF" 0 resume)" '"repo_403" "run again" true'
rm -f "$EVF"; EV_FAILED=; EV_REASON=hosts_refused
( fail "hosts file: the line of the hosts file is wrong" ) > /dev/null 2>&1
check "fail() emits the fail event with the reason set" "$(field "$EVF" 0 reason) $(field "$EVF" 0 ev)" '"hosts_refused" "fail"'
has_msg=$(field "$EVF" 0 reason_en); case $has_msg in *"hosts file"*) ok "… and its text" ;; *) ko "… its text is $has_msg" ;; esac
rm -f "$EVF"; EV_FAILED=; EV_REASON=
( fail "something else" ) > /dev/null 2>&1
check "a fail without a reason is « error »" "$(field "$EVF" 0 reason)" '"error"'
check "the first reason set stays (ev_reason)" "$(EV_REASON=; ev_reason dns; ev_reason ports_busy; echo "$EV_REASON")" dns

echo "-- the plan"
python3 -I -c 'import json,sys; o=json.loads(sys.stdin.read()); ids=[s["id"] for s in o["steps"]]; print(" ".join(ids)); assert all(isinstance(s["weight"], int) for s in o["steps"])' < <(plan_print) > "$T/plan"
check "the steps, in order, with a weight each" "$(cat "$T/plan")" "check hosts zimbra modules configure status"

echo "-- the apt step of the modules emits its events"
rm -f "$EVF"; EV_FAILED=; EV_REASON=
wait_apt() { :; }
APT_MODULES_WAITS="0"
mkdir -p "$T/bin"; PATH=$T/bin:$PATH
cat > "$T/bin/apt-get" <<'EOF'
#!/bin/bash
case " $* " in
  *" update "*) printf 'Err:1 https://apt.eyona.com noble InRelease\n  403  Forbidden [IP: 1.2.3.4 443]\nE: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  403  Forbidden [IP: 1.2.3.4 443]\n'; exit 100 ;;
esac
EOF
chmod +x "$T/bin/apt-get"
apt_modules_step zcs-ng-front > /dev/null 2>&1; rc=$?
check "the step ends with 100" "$rc" 100
check "start, then the failure with its code" "$(field "$EVF" 0 step) $(field "$EVF" 0 state) $(field "$EVF" 1 ev) $(field "$EVF" 1 reason)" '"modules" "start" "fail" "repo_403"'
check "every line is valid" "$(validate "$EVF")" ok

echo "-- the reasons the check and the hosts give, and the dispatch"
for r in not_root system_unsupported hostname dns hosts_loopback hosts_refused hosts_loopback_first memory archive ports_busy nft_missing python3_missing no_perl no_syslog opt_symlink disk zimbra_user installsh_failed installsh_stopped repo_403 repo_429 repo_5xx repo_unreachable status_faults; do
    grep -qE "(ev_reason|EV_REASON=|HOSTS_REASON=|why=|ev_fail |reason=)[^;]*\b$r\b|repo_\\\$code|\b$r\)" "$I" && ok "the reason $r is in the installer" || ko "the reason $r is not in the installer"
done
grep -q '^    plan)      plan_print ;;$' "$I" && ok "the dispatch has plan" || ko "the dispatch has no plan"
grep -q 'status_ev' "$I" && grep -q 'configure_ev' "$I" && ok "configure and status go through their events" || ko "no configure_ev or status_ev"

echo "-- the file: a link, a file open to others, a file that is not a file: nothing written, said once"
ev_reset() { EV_CHECKED=; EV_FAILED=; EV_STEP=; EV_REASON=; : > "$LOG"; }
victim=$T/victim; echo keep > "$victim"; chmod 600 "$victim"; rm -f "$T/lien"; ln -s "$victim" "$T/lien"
ev_reset; EV_FILE=$T/lien; ev_step check start; ev_step check ok
check "a symbolic link: the target is not touched" "$(cat "$victim")" keep
check "… and the refusal is said once" "$(grep -c 'refused (it is a symbolic link)' "$LOG")" 1
check "… the variable is dropped: nothing more is tried" "$EV_FILE" ""
ev_reset; EV_FILE=$T/ouvert; : > "$EV_FILE"; chmod 644 "$EV_FILE"; ev_step check start; ev_step check ok
check "a file in mode 644: nothing written" "$(wc -c < "$T/ouvert" | tr -d ' ')" 0
check "… the mode is said" "$(grep -c 'its mode is 644, over 600' "$LOG")" 1
ev_reset; EV_FILE=$T/dossier; mkdir -p "$EV_FILE"; ev_step check start
check "a directory: refused" "$(grep -c 'not a regular file' "$LOG")" 1
ev_reset; EV_FILE=$T/bon; rm -f "$EV_FILE"; ev_step check start; ev_step check ok
check "a file that is not there: made, mode 600" "$(stat -c %a "$EV_FILE")" 600
check "… two lines" "$(count "$EV_FILE")" 2
ev_reset; EV_FILE=$T/bon; ev_step hosts start; ev_step hosts ok
check "a file of ours at 600: appended to" "$(count "$EV_FILE")" 4
ev_reset; EV_FILE=$T/bon2; rm -f "$EV_FILE"; ev_step modules start; ev_fail repo_403 "the repository refuses" "" "x"
check "the failure carries the step it happened in" "$(field "$EV_FILE" 1 step)" '"modules"'
EVF=$T/evenements.jsonl
echo "-- the skipped steps of a resumed installation"
ev_reset; EV_FILE=$T/reprise; rm -f "$EV_FILE"; installed() { return 0; }; STATE=$T/state
install_zimbra >/dev/null 2>&1
check "hosts and zimbra skipped, said" "$(field "$EV_FILE" 0 step)$(field "$EV_FILE" 0 state)$(field "$EV_FILE" 1 step)$(field "$EV_FILE" 1 state)" '"hosts""skip""zimbra""skip"'

echo "-- the failure of the check carries the sentence that refused, and a hint"
say() { EV_LAST=$*; echo "$*" >> "$LOG"; }
ev_reset; EV_FILE=$T/refus; rm -f "$EV_FILE"
( say "archive folder: /var/local can be written by others: extract the archive under /opt"; ev_reason archive; EV_FAILEN=$EV_WHY; ev_step check start; ev_fail archive "checks failed, nothing has been changed" ) 2>/dev/null
check "reason_en is the sentence that refused, not « checks failed »" "$(field "$EV_FILE" 1 reason_en)" '"archive folder: /var/local can be written by others: extract the archive under /opt"'
check "hint_en says what to do" "$(field "$EV_FILE" 1 hint_en)" '"Extract the archive under /opt, as root, and run the installer from its folder."'
ev_reset; EV_FILE=$T/refus2; rm -f "$EV_FILE"; EV_FAILEN=
( ev_step modules start; ev_fail repo_404 "apt repository answers 404" ) 2>/dev/null
check "any repo_<code> has the hint to run again" "$(field "$EV_FILE" 1 hint_en | grep -c '^"Run the installer again when the repository answers')" 1
check "without a refusal sentence, the message of fail() stays" "$(field "$EV_FILE" 1 reason_en)" '"apt repository answers 404"'
grep -q 'ev done urls="@$u" admin="$ADMIN" password_file=' "$I" && ok "the done event carries the administrator's full address (admin)" || ko "the done event has no admin field"
echo "-- modules not chosen yet: the check of the screens does not say a module is left out"
later() { if modules_later; then echo yes; else echo no; fi; }
check "screens program (events), no MODULES: later" "$(MODULES= EV_FILE=/x later)" yes
check "whiptail screens, no MODULES: later" "$(MODULES= EV_FILE= FLUIDNG_INSTALLER_MODULES_LATER=1 later)" yes
check "command line, no MODULES: told" "$(MODULES= EV_FILE= later)" no
check "MODULES chosen: told" "$(MODULES=fluid-ng-front EV_FILE=/x later)" no
check "both messages ask modules_later" "$(grep -c '\[ "\$\(SPELL\|CONVERT\)" = yes \] && ! modules_later; then' "$I")" 2
echo "-- the log a failure points to: install.sh's once it exists, the installer's own before"
t=$(sed -n '/^ev_log() /p' "$I"); eval "$t"
STATE=$T/before-after; mkdir -p "$STATE"
check "before install.sh: the installer's log" "$(ev_log 2> /dev/null)" "$LOG"
echo x > "$STATE/install.log"; check "after: install.sh's" "$(ev_log 2> /dev/null)" "$STATE/install.log"
RUN_START=$(date +%s); touch -d '2 days ago' "$STATE/install.log"; check "one of an earlier run: the installer's log" "$(ev_log 2> /dev/null)" "$LOG"
echo "evenements-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
