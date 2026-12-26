#!/bin/bash
# The apt step of the modules (apt_modules_step, apt_refusal): the repository that refuses (403), that is overloaded (429, 5xx),
# that does not answer, then that comes back; the spaced tries, the one sentence, the count of updates and of fetches, apt's own
# lines kept in the log and not said. The functions are read from the installer and played with a fake apt-get (in PATH) that
# answers what the essay says.
#   bash installeur/essais/apt-modules-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 400 <<<"$2" | tr '\n' '|'))"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then ko "$1 (found /$3/ in: $(head -c 300 <<<"$2" | tr '\n' '|'))"; else ok "$1"; fi; }
for f in apt_refusal apt_modules_step; do
    t=$(sed -n "/^$f() {/,/^}\$/p" "$I"); [ -n "$t" ] && eval "$t" || { ko "$f is not in the installer"; exit 1; }
done
STATE=$T/state; SAID=$T/said
say() { echo "$*" >> "$SAID"; }
wait_apt() { :; }
ev_reason() { :; }; ev_step() { :; }
APT_MODULES_WAITS="0 0 0"
mkdir -p "$T/bin"; PATH=$T/bin:$PATH
# The fake apt-get: update answers the next file of $T/script (one per call), install answers 0 or $T/install-code.
cat > "$T/bin/apt-get" <<'EOF'
#!/bin/bash
T=$(dirname "$(dirname "$0")")
args=" $* "
case $args in
  *" update "*)
    echo update >> "$T/calls"
    k=$(grep -c update "$T/calls"); f=$T/script.$k; [ -f "$f" ] || f=$T/script.last
    cat "$f"; exit "$(cat "$f.code" 2>/dev/null || echo 0)" ;;
  *" install "*)
    echo "install $*" >> "$T/calls"; echo "Reading package lists..."
    if [ -f "$T/install-fail" ]; then cat "$T/install-fail"; exit 100; fi
    exit 0 ;;
esac
EOF
chmod +x "$T/bin/apt-get"
reset() { rm -rf "$T/state" "$T/calls" "$T/said" "$T"/script.* "$T/install-fail"; : > "$T/calls"; : > "$SAID"; }
ok_update() { printf 'Hit:1 https://apt.eyona.com noble InRelease\nGet:2 https://apt.eyona.com noble/main amd64 Packages [12 kB]\nReading package lists...\n'; }
forbidden() { printf 'Err:1 https://apt.eyona.com noble InRelease\n  403  Forbidden [IP: 203.0.113.70 443]\nReading package lists...\nE: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  403  Forbidden [IP: 203.0.113.70 443]\nE: The repository '"'"'https://apt.eyona.com noble InRelease'"'"' is no longer signed.\n'; }

echo "-- apt_refusal"
forbidden > "$T/o"; check "403 Forbidden: the host and the code" "$(apt_refusal "$T/o")" "apt.eyona.com 403"
printf 'Err:1 https://apt.eyona.com noble InRelease\n  503  Service Unavailable [IP: 1.2.3.4 443]\n' > "$T/o"; check "an Err: line alone, the code on the next line" "$(apt_refusal "$T/o")" "apt.eyona.com 503"
printf "W: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  Temporary failure resolving 'apt.eyona.com'\n" > "$T/o"; check "no name resolution: unreachable" "$(apt_refusal "$T/o")" "apt.eyona.com unreachable"
ok_update > "$T/o"; apt_refusal "$T/o" > /dev/null && ko "a clean update has no refusal" || ok "a clean update has no refusal"

echo "-- the repository refuses (403)"
reset; forbidden > "$T/script.last"; echo 100 > "$T/script.last.code"
out=$(apt_modules_step zcs-ng-front zcs-ng-admin 2>&1); rc=$?
check "the code is 100" "$rc" 100
check "a 403 is not tried again: one update" "$(grep -c update "$T/calls")" 1
has "one sentence names the repository, the refusal, what is done and what is missing" "$(cat "$SAID")" "apt repository: apt.eyona.com refuses this machine \(403 Forbidden\)\. Zimbra is installed; the modules are missing\. Run the installer again"
has "… and the count of updates and of fetches from our repository" "$(cat "$SAID")" "1 apt-get update run\(s\) for the modules"
hasnt "apt's own lines are not said" "$(cat "$SAID")" "Failed to fetch|Reading package lists|InRelease"
has "… they are in the log" "$(cat "$STATE/apt-modules.log")" "E: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  403"
check "no install attempted" "$(grep -c '^install' "$T/calls")" 0

echo "-- 5xx, then the repository answers: the step goes on"
reset; printf 'Err:1 https://apt.eyona.com noble InRelease\n  503  Service Unavailable [IP: 1.2.3.4 443]\nE: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  503  Service Unavailable [IP: 1.2.3.4 443]\n' > "$T/script.1"; echo 100 > "$T/script.1.code"
ok_update > "$T/script.last"
apt_modules_step zcs-ng-front >/dev/null 2>&1; rc=$?
check "ok" "$rc" 0
check "two updates, one install" "$(grep -c update "$T/calls")|$(grep -c '^install' "$T/calls")" "2|1"
has "the try said" "$(cat "$SAID")" "no answer yet, another try in 0 s"
has "the modules said installed" "$(cat "$SAID")" "apt: modules installed: zcs-ng-front"
has "2 updates, 3 lines of fetches from our repository (the refused one, then two)" "$(cat "$SAID")" "2 apt-get update run\(s\) for the modules, 3 line\(s\)"

echo "-- clean from the first try: a single update"
reset; ok_update > "$T/script.last"
apt_modules_step zcs-ng-front zcs-ng-admin >/dev/null 2>&1; check "ok" "$?" 0
check "one update" "$(grep -c update "$T/calls")" 1
check "no 'no answer yet'" "$(grep -c 'no answer yet' "$SAID")" 0
check "the install got both packages" "$(grep '^install' "$T/calls" | grep -c 'zcs-ng-front zcs-ng-admin')" 1

echo "-- another failure is not retried"
reset; printf 'E: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  404  Not Found [IP: 1.2.3.4 443]\n' > "$T/script.last"; echo 100 > "$T/script.last.code"
apt_modules_step zcs-ng-front >/dev/null 2>&1; rc=$?
check "100 at once" "$rc" 100
check "one try only" "$(grep -c update "$T/calls")" 1
has "said with its code" "$(cat "$SAID")" "apt.eyona.com answers 404 to this machine"

echo "-- the update passes, the install is refused"
reset; ok_update > "$T/script.last"; printf 'E: Failed to fetch https://apt.eyona.com/pool/main/z/zcs-ng-front.deb  403  Forbidden [IP: 1.2.3.4 443]\n' > "$T/install-fail"
apt_modules_step zcs-ng-front >/dev/null 2>&1; rc=$?
check "the code of apt-get install" "$rc" 100
has "said, with the refusal and the way on" "$(cat "$SAID")" "the installation of the modules \(zcs-ng-front\) failed \(code 100\), apt.eyona.com answers 403\. Zimbra is installed; run the installer again"

echo "-- no package asked: nothing done"
reset; apt_modules_step; check "ok" "$?" 0; check "no call" "$(wc -l < "$T/calls" | tr -d ' ')" 0

echo "apt-modules-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
