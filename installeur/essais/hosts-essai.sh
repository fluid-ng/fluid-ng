#!/bin/bash
# The hosts file, as install.sh reads it (checkRequired of util/utilfunc.sh), and what the installer does about it: hosts_plan,
# hosts_report (the check), hosts_apply (the installation), hosts_plan_print (the screens), host_ip, cloud_hosts_alert, and the
# other refusals of install.sh on a machine without Zimbra (install_sh_refusals). The functions are read from the installer
# and played on a file of the essay; install.sh's own condition is replayed from its text (installsh_checkrequired below).
# Four states of the file, each « red before, green after »: no line for the name, the 127.0.1.1 line, the right line, a
# wrong address; and the 127.0.0.1 line that begins with the name.
#   bash installeur/essais/hosts-essai.sh
# Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 300 <<<"$2" | tr '\n' '|'))"; fi; }
hasnt() { if grep -qE -- "$3" <<<"$2"; then ko "$1 (found /$3/)"; else ok "$1"; fi; }
for f in hosts_short machine_ips hosts_dns_ip host_ip host_ip_resolve host_ip_note hosts_exact_line hosts_render hosts_verdict hosts_plan_done hosts_plan \
         hosts_refusal hosts_changes hosts_repair_address hosts_repair_advice directory_listens_elsewhere hosts_cloud_ahead cloud_hosts_value cloud_hosts_localhost cloud_hosts_managed cloud_tmpl_render cloud_hosts_note cloud_hosts_alert hosts_report hosts_apply hosts_plan_print install_sh_refusals; do
    t=$(grep -E "^$f\(\) \{.*\}\$" "$I" | head -n 1); [ -n "$t" ] || t=$(sed -n "/^$f() {/,/^}\$/p" "$I")
    [ -n "$t" ] && eval "$t" || { ko "$f is not in the installer"; exit 1; }
done
SAID=$T/said
say() { echo "$*" >> "$SAID"; }
fail() { say "ERROR: $*"; exit 1; }
installed() { return 1; }
HOSTNAME=mail.example.org; IP=203.0.113.7
HOSTS_FILE=$T/hosts; CLOUD_CFG=$T/cloud/none
HOSTS_PLAN=none; HOSTS_NEW=; HOSTS_WHY=
HOST_SAID=; HOST_IP_RES=; HOST_SAID_SET=
machine_ips() { echo 203.0.113.7; }
eval "$(declare -f hosts_dns_ip | sed '1s/^hosts_dns_ip/real_dns_ip/')"
hosts_dns_ip() { echo "${DNSIP:-}"; }

# install.sh's condition, from util/utilfunc.sh (checkRequired): the 127.0.0.1 entry must be localhost (getent hosts 127.0.0.1
# gives the first line of that address, and its first name), then the first line that names the host must begin with an
# address of a valid form, and have two fields at least. Returns 1 where install.sh exits 1.
installsh_checkrequired() { # installsh_checkrequired <file>
    local f=$1 first_lo H_LINE ip
    first_lo=$(awk '{ sub(/#.*/, ""); if ($1 == "127.0.0.1" && NF >= 2) { print $2; exit } }' "$f")
    if [ -n "$first_lo" ] && [ "$first_lo" != localhost ] && [ "$first_lo" != localhost.localdomain ]; then return 1; fi
    H_LINE=$(sed -e 's/#.*//' "$f" | awk -v h="$HOSTNAME" '{ for (i = 2; i <= NF; i++) { if ($i == h) { print $0; } } }')
    ip=$(echo ${H_LINE} | awk '{ print $1 }')
    [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    [ "$(echo ${H_LINE} | awk '{ print NF }')" -ge 2 ] || return 1
    return 0
}
base() { printf '127.0.0.1 localhost\n\n# The following lines are desirable for IPv6 capable hosts\n::1 localhost ip6-localhost ip6-loopback\nff02::1 ip6-allnodes\nff02::2 ip6-allrouters\n'; }
fresh() { : > "$SAID"; rm -f "$HOSTS_FILE" "$HOSTS_FILE".fluid-ng-*; base > "$HOSTS_FILE"; }

echo "-- the four states, red before and green after"
# 1. no line for the name: only localhost (the machine of the failure)
fresh
installsh_checkrequired "$HOSTS_FILE" && ko "1 before: install.sh accepts a file without a line for the name (it did not)" || ok "1 red: install.sh refuses the file with « 127.0.0.1 localhost » only"
cp "$HOSTS_FILE" "$T/avant"
hosts_report; rc=$?
check "1 the check: passes, says it" "$rc" 0
has "1 the check says the line it will write" "$(cat "$SAID")" "put in: 203.0.113.7 mail.example.org mail"
check "1 the check wrote nothing" "$(cmp "$T/avant" "$HOSTS_FILE" && echo same)" same
( hosts_apply ); rc=$?
check "1 the installation: ok" "$rc" 0
installsh_checkrequired "$HOSTS_FILE" && ok "1 green: install.sh accepts the file" || ko "1 after: install.sh still refuses"
check "1 the last line is the name's" "$(tail -n 1 "$HOSTS_FILE")" "203.0.113.7 mail.example.org mail"
check "1 the other lines as they were" "$(head -n -1 "$HOSTS_FILE" | cmp - "$T/avant" && echo same)" same
bak=$(ls "$HOSTS_FILE".fluid-ng-* 2>/dev/null | head -n 1)
[ -n "$bak" ] && [ "$(cmp "$bak" "$T/avant" && echo same)" = same ] && ok "1 the dated copy holds the file of before" || ko "1 no dated copy of the file of before"
has "1 said, with the way back" "$(cat "$SAID")" "rewritten for install.sh, the copy of before is .*hosts.fluid-ng-[0-9]{8}-[0-9]{6}"
: > "$SAID"; cp "$HOSTS_FILE" "$T/apres"
( hosts_apply ); check "1 played again: ok" "$?" 0
check "1 played again: the file does not change" "$(cmp "$T/apres" "$HOSTS_FILE" && echo same)" same
check "1 played again: no second copy" "$(ls "$HOSTS_FILE".fluid-ng-* | wc -l | tr -d ' ')" 1

# 2. the 127.0.1.1 line of Ubuntu
fresh; printf '127.0.1.1 mail.example.org mail\n' >> "$HOSTS_FILE"
installsh_checkrequired "$HOSTS_FILE" && ok "2 (install.sh reads 127.0.1.1 as an address: it stops later, in Zimbra)" || ko "2 install.sh refuses the 127.0.1.1 line"
cp "$HOSTS_FILE" "$T/avant"
hosts_report; check "2 the check passes" "$?" 0
has "2 the check says the replaced line and the new one" "$(cat "$SAID")" "taken out: 127.0.1.1 mail.example.org mail"
has "2 … and the new one" "$(cat "$SAID")" "put in: 203.0.113.7 mail.example.org mail"
( hosts_apply )
hasnt "2 green: no line of 127.x holds the name" "$(cat "$HOSTS_FILE")" "^127\.[0-9.]+ .*mail\.example\.org"
grep -qx '203.0.113.7 mail.example.org mail' "$HOSTS_FILE" && ok "2 the right line is there" || ko "2 the right line is missing"
installsh_checkrequired "$HOSTS_FILE" && ok "2 install.sh accepts the file" || ko "2 install.sh refuses it"
# the other names of the 127.0.1.1 line stay
fresh; printf '127.0.1.1 mail.example.org mail localmail\n' >> "$HOSTS_FILE"
( hosts_apply )
grep -qx '127.0.1.1 localmail' "$HOSTS_FILE" && ok "2b the other name of the line stays, the line with it" || ko "2b the other name was lost: $(grep localmail "$HOSTS_FILE")"
# the 127.0.0.1 line that begins with the name (Debian, Red Hat): install.sh's own refusal about MySQL
fresh; printf '127.0.0.1 mail.example.org mail localhost\n' > "$HOSTS_FILE"; base | tail -n +2 >> "$HOSTS_FILE"
installsh_checkrequired "$HOSTS_FILE" && ko "2c before: install.sh accepts a 127.0.0.1 line that begins with the name" || ok "2c red: install.sh refuses the 127.0.0.1 line that begins with the name"
( hosts_apply )
installsh_checkrequired "$HOSTS_FILE" && ok "2c green: after, it accepts" || ko "2c after: it refuses: $(head -n 3 "$HOSTS_FILE" | tr '\n' '|')"
grep -qx '127.0.0.1 localhost' "$HOSTS_FILE" && ok "2c the line is « 127.0.0.1 localhost »" || ko "2c the 127.0.0.1 line is $(grep -m1 '^127.0.0.1' "$HOSTS_FILE")"
# a 127.0.0.1 line with another first name, which the name does not explain: refused, nothing written
fresh; printf '127.0.0.1 otherhost localhost\n' > "$HOSTS_FILE"; cp "$HOSTS_FILE" "$T/avant"
hosts_report; check "2d the check refuses" "$?" 1
has "2d … and says the 127.0.0.1 line" "$(cat "$SAID")" "127.0.0.1 line of .* begins with 'otherhost'"
( hosts_apply ) >/dev/null 2>&1; check "2d the installation refuses before any write" "$(cmp "$T/avant" "$HOSTS_FILE" && echo same)" same

# 3. the right line is there
fresh; printf '203.0.113.7 mail.example.org mail\n' >> "$HOSTS_FILE"
installsh_checkrequired "$HOSTS_FILE" && ok "3 install.sh accepts it" || ko "3 install.sh refuses the right line"
cp "$HOSTS_FILE" "$T/avant"
hosts_report; check "3 the check passes" "$?" 0
has "3 and says it holds the line" "$(cat "$SAID")" "holds the line install.sh wants"
( hosts_apply ); check "3 the file is as it was" "$(cmp "$T/avant" "$HOSTS_FILE" && echo same)" same
check "3 no copy made" "$(ls "$HOSTS_FILE".fluid-ng-* 2>/dev/null | wc -l | tr -d ' ')" 0
# the right line, and a 127.0.1.1 line of the same name after it: the loopback one goes
fresh; printf '203.0.113.7 mail.example.org mail\n127.0.1.1 mail.example.org\n' >> "$HOSTS_FILE"
( hosts_apply )
hasnt "3b the 127.0.1.1 line of the name is gone" "$(cat "$HOSTS_FILE")" "^127\.0\.1\.1"
check "3b the right line is there once" "$(grep -c '^203.0.113.7 mail.example.org' "$HOSTS_FILE")" 1

# 4. a wrong address: a line for the name with an address this machine does not hold
fresh; printf '10.9.9.9 mail.example.org mail\n' >> "$HOSTS_FILE"; cp "$HOSTS_FILE" "$T/avant"
installsh_checkrequired "$HOSTS_FILE" && ok "4 (install.sh does not look at the address: it would go on)" || ko "4 install.sh refuses"
hosts_report; check "4 the check refuses: the first line holds another address" "$?" 1
has "4 … says the line, and the address of the machine" "$(cat "$SAID")" "10.9.9.9 mail.example.org mail.*does not hold 203.0.113.7"
has "4 … gives the exact line" "$(cat "$SAID")" "'203.0.113.7 mail.example.org mail'"
( hosts_apply ) >/dev/null 2>&1; check "4 the installation refuses, the file untouched" "$(cmp "$T/avant" "$HOSTS_FILE" && echo same)" same
check "4 no copy made" "$(ls "$HOSTS_FILE".fluid-ng-* 2>/dev/null | wc -l | tr -d ' ')" 0

echo "-- host_ip, the screens, cloud-init, the refusals"
fresh; printf '127.0.1.1 mail.example.org mail\n' >> "$HOSTS_FILE"
getent() { if [ "$1" = ahostsv4 ]; then printf '127.0.1.1       STREAM mail.example.org\n'; fi; }
DNSIP=203.0.113.7; check "5 the name on 127.0.1.1 in the file, right in the DNS: the DNS's address" "$(host_ip)" 203.0.113.7
DNSIP=; check "5 … the DNS says nothing, the machine has one address: its own (a missing DNS does not stop the installation)" "$(host_ip)" 203.0.113.7
installed() { return 0; }; DNSIP=203.0.113.7
check "5 an installed machine: the resolver's answer, as before" "$(host_ip)" 127.0.1.1
installed() { return 1; }; unset -f getent
fresh; : > "$SAID"
out=$(hosts_plan_print); rc=$?
check "6 the screens: plan printed, code 0" "$rc" 0
has "6 … the line put in" "$out" "put in: 203.0.113.7 mail.example.org mail"
fresh; printf '203.0.113.7 mail.example.org mail\n' >> "$HOSTS_FILE"
out=$(hosts_plan_print); check "6 the screens, nothing to do: nothing printed" "$out|$?" "|0"
fresh; IP=10.1.1.1; out=$(hosts_plan_print); rc=$?
check "6 the screens: an address the machine does not hold, code 1" "$rc" 1
has "6 … with the exact line" "$out" "'203.0.113.7 mail.example.org mail'"
IP=203.0.113.7
mkdir -p "$T/cloud/d"; CLOUD_TMPL=$T/cloud/hosts.tmpl
tmpl() { printf '# comment\n127.0.1.1 {{fqdn}} {{hostname}}\n127.0.0.1 localhost\n::1 ip6-localhost\n' > "$CLOUD_TMPL"; rm -f "$CLOUD_TMPL".fluid-ng-*; }
printf 'hostname: x\nmanage_etc_hosts: true\n' > "$T/cloud/c.cfg"; CLOUD_CFG="$T/cloud/c.cfg"
tmpl; fresh; hosts_report >/dev/null
has "7 cloud-init manages the file: the check says its template is corrected too" "$(cat "$SAID")" "cloud-init manages the file .*corrects its template"
hasnt "7 … no ALERT while the template is there" "$(cat "$SAID")" "ALERT hosts file"
tmpl; fresh; ( hosts_apply ) >/dev/null 2>&1
check "7 the install corrects the template: the 127.0.1.1 line is gone" "$(grep -c '127.0.1.1' "$CLOUD_TMPL")" 0
has "7 … our line is in its place" "$(cat "$CLOUD_TMPL")" "^203.0.113.7 mail.example.org mail$"
check "7 … the rest stays (localhost, ip6-localhost, the comment)" "$(grep -c 'localhost\|^# comment' "$CLOUD_TMPL")" 3
check "7 … a dated copy of the template" "$(ls "$CLOUD_TMPL".fluid-ng-* 2>/dev/null | wc -l | tr -d ' ')" 1
has "7 … said, with the way back" "$(cat "$SAID")" "template .* is corrected too.*cat .* > $CLOUD_TMPL"
cp "$CLOUD_TMPL" "$T/tmpl1"; fresh; ( hosts_apply ) >/dev/null 2>&1
check "7 played twice: the template does not change" "$(cmp "$T/tmpl1" "$CLOUD_TMPL" && echo same)" same
check "7 … and makes no second copy" "$(ls "$CLOUD_TMPL".fluid-ng-* 2>/dev/null | wc -l | tr -d ' ')" 1
rm -f "$CLOUD_TMPL"; fresh; ( hosts_apply ) >/dev/null 2>&1
has "7 no template: an ALERT, with the line to put" "$(cat "$SAID")" "ALERT hosts file: cloud-init manages it .*template .* is not there"
printf '# comment\n203.0.113.7 {{fqdn}} {{hostname}}\n127.0.0.1 localhost\n' > "$CLOUD_TMPL"; rm -f "$CLOUD_TMPL".fluid-ng-*; fresh; ( hosts_apply ) >/dev/null 2>&1
check "7 a template already on this address with {{fqdn}}: our line replaces it, no second line" "$(grep -c '203.0.113.7' "$CLOUD_TMPL")" 1
has "7 … and it is ours" "$(cat "$CLOUD_TMPL")" "^203.0.113.7 mail.example.org mail$"
tmpl; fresh; printf '203.0.113.7 mail.example.org mail\n' >> "$HOSTS_FILE"; hosts_report >/dev/null
hasnt "7 … nothing said when the file is already right" "$(cat "$SAID")" "ALERT hosts file"
# the user data say true, a file of cloud.cfg.d says false: the last word is the instance's (true); the other way round, false
printf 'manage_etc_hosts: false\n' > "$T/cloud/d/99-x.cfg"; printf 'manage_etc_hosts: true\n' > "$T/cloud/inst.txt"
CLOUD_CFG="$T/cloud/c.cfg $T/cloud/d $T/cloud/inst.txt"; check "7 false in cloud.cfg.d, true in the instance's data: managed" "$(cloud_hosts_managed)" "$T/cloud/inst.txt"
printf 'manage_etc_hosts: true\n' > "$T/cloud/c.cfg"; rm -f "$T/cloud/inst.txt"; CLOUD_CFG="$T/cloud/c.cfg $T/cloud/d"
check "7 true in cloud.cfg, false in cloud.cfg.d after it: not managed" "$(cloud_hosts_managed)" ""
fresh; hosts_report >/dev/null; hasnt "7 … no word about cloud-init" "$(cat "$SAID")" "cloud-init"
printf 'manage_etc_hosts: false\n' > "$T/cloud/c.cfg"; rm -f "$T/cloud/d/99-x.cfg"; fresh; hosts_report >/dev/null
hasnt "7 manage_etc_hosts: false: no word about cloud-init" "$(cat "$SAID")" "cloud-init"
# the other spellings of cloud-init: quotes, yes/on/1 are true; localhost is another mode, no template
for v in '"true"' "'true'" yes on 1 True template; do
    printf 'manage_etc_hosts: %s\n' "$v" > "$T/cloud/c.cfg"; CLOUD_CFG="$T/cloud/c.cfg"
    check "7 manage_etc_hosts: $v is managed" "$(cloud_hosts_managed)" "$T/cloud/c.cfg"
done
printf 'manage_etc_hosts: "false"\n' > "$T/cloud/c.cfg"; check "7 \"false\" in quotes is not managed" "$(cloud_hosts_managed)" ""
printf 'manage_etc_hosts: localhost   # old\n' > "$T/cloud/c.cfg"; CLOUD_CFG="$T/cloud/c.cfg"
check "7 localhost: not the template mode" "$(cloud_hosts_managed)" ""
tmpl; cp "$CLOUD_TMPL" "$T/tmpl0"; fresh; ( hosts_apply ) >/dev/null 2>&1
has "7 localhost: an ALERT that says the line will not stay and what to set" "$(cat "$SAID")" "ALERT hosts file: cloud-init .*manage_etc_hosts: localhost\) adds .*127.0.1.1.*false.*or true"
check "7 localhost: the template is left alone" "$(cmp "$T/tmpl0" "$CLOUD_TMPL" && echo same)" same
check "7 localhost: no copy of the template" "$(ls "$CLOUD_TMPL".fluid-ng-* 2>/dev/null | wc -l | tr -d ' ')" 0
fresh; printf '203.0.113.7 mail.example.org mail\n' >> "$HOSTS_FILE"; ( hosts_apply ) >/dev/null 2>&1
has "7 localhost, the file already right: the ALERT all the same" "$(cat "$SAID")" "ALERT hosts file: cloud-init .*localhost"
fresh; hosts_report >/dev/null; has "7 localhost: the check says it too" "$(cat "$SAID")" "ALERT hosts file: cloud-init .*localhost"
CLOUD_CFG=$T/cloud/none
# an installed machine is never touched
installed() { return 0; }; fresh; cp "$HOSTS_FILE" "$T/avant"; ( hosts_apply ); check "8 a machine with Zimbra: the file is not touched" "$(cmp "$T/avant" "$HOSTS_FILE" && echo same)" same
installed() { return 1; }
# install.sh's other refusals: rsyslog or syslog-ng
mkdir -p "$T/bin"; for c in awk sed df getent grep cat ls tr head tail wc mktemp cmp diff date cp mv rm; do ln -sf "$(command -v $c)" "$T/bin/$c"; done
: > "$SAID"; ( PATH=$T/bin; install_sh_refusals ) >/dev/null; has "9 no rsyslogd, no syslog-ng: refused" "$(cat "$SAID")" "rsyslog or syslog-ng must be installed"
printf '#!/bin/sh\n' > "$T/bin/rsyslogd"; chmod +x "$T/bin/rsyslogd"
: > "$SAID"; ( PATH=$T/bin; install_sh_refusals ) >/dev/null; hasnt "9 with rsyslogd: not refused for it" "$(cat "$SAID")" "rsyslog or syslog-ng"

echo "-- the DNS asked directly, the hosts file left out (systemd-resolved's stub answers from the hosts file too)"
cat > "$T/dns.py" <<'PY'
import socket, struct, sys
mode = sys.argv[1]
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind((sys.argv[3] if len(sys.argv) > 3 else "127.0.0.1", int(sys.argv[4]) if len(sys.argv) > 4 else 0))
open(sys.argv[2], "w").write(str(s.getsockname()[1]))
def name_at(q):
    i = 12; out = []
    while q[i]:
        out.append(q[i + 1:i + 1 + q[i]].decode()); i += q[i] + 1
    return ".".join(out), i + 5
while True:
    q, a = s.recvfrom(512)
    nm, end = name_at(q)
    h = q[:2]; qs = q[12:end]
    if mode == "refused":
        r = h + struct.pack(">HHHHH", 0x8185, 1, 0, 0, 0) + qs
    elif mode == "servfail":
        r = h + struct.pack(">HHHHH", 0x8182, 1, 0, 0, 0) + qs
    elif mode == "badid":
        r = bytes([h[0] ^ 0xFF, h[1]]) + struct.pack(">HHHHH", 0x8180, 1, 0, 0, 0) + qs
    elif nm == "mail.example.org":
        if mode == "cname":
            ans = b"\xc0\x0c" + struct.pack(">HHIH", 5, 1, 60, 6) + b"\x03alt\xc0\x0c"
            ans += b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + bytes([203, 0, 113, 7])
            n_an = 2
        else:
            ans = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + bytes([203, 0, 113, 7]); n_an = 1
        r = h + struct.pack(">HHHHH", 0x8180, 1, n_an, 0, 0) + qs + ans
    else:
        r = h + struct.pack(">HHHHH", 0x8183, 1, 0, 0, 0) + qs
    s.sendto(r, a)
PY
for m in plain cname; do
    rm -f "$T/port"; python3 -I "$T/dns.py" $m "$T/port" & dpid=$!
    for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/port" ] && break; sleep 0.3; done
    printf 'nameserver 127.0.0.1\nsearch example.org\n' > "$T/upstream"
    RESOLV_UPSTREAM=$T/upstream; DNS_PORT=$(cat "$T/port")
    check "10 the DNS answers ($m): its address, whatever the hosts file says" "$(real_dns_ip mail.example.org)" 203.0.113.7
    check "10 a name the DNS does not know ($m): nothing" "$(real_dns_ip nowhere.example.org)" ""
    kill $dpid 2>/dev/null; wait $dpid 2>/dev/null
done
for mode in refused servfail badid; do
    rm -f "$T/port" "$T/port2"; python3 -I "$T/dns.py" $mode "$T/port" 127.0.0.1 & p1=$!
    for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/port" ] && break; sleep 0.3; done
    python3 -I "$T/dns.py" plain "$T/port2" 127.0.0.2 "$(cat "$T/port")" & p2=$!
    for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/port2" ] && break; sleep 0.3; done
    printf 'nameserver 127.0.0.1\nnameserver 127.0.0.2\n' > "$T/upstream"; RESOLV_UPSTREAM=$T/upstream; DNS_PORT=$(cat "$T/port")
    check "10 the first server answers $mode: the next one is asked" "$(real_dns_ip mail.example.org)" 203.0.113.7
    kill $p1 $p2 2>/dev/null; wait $p1 $p2 2>/dev/null
done
RESOLV_UPSTREAM=$T/upstream; DNS_PORT=9
getent() { echo "127.0.1.1       STREAM mail.example.org"; }
check "10 nobody answers: the system resolver, as before" "$(real_dns_ip mail.example.org)" 127.0.1.1
RESOLV_UPSTREAM=$T/none; check "10 no stub (no file of the servers it forwards to): the system resolver" "$(real_dns_ip mail.example.org)" 127.0.1.1
unset -f getent; RESOLV_UPSTREAM=/run/systemd/resolve/resolv.conf; DNS_PORT=53

echo "-- the machine's own address when the name leads to none it holds (a NAT) or leads nowhere"
HOSTNAME=mail.example.org
nat_ip() { host_ip; }
getent() { if [ "$1" = -s ]; then [ -z "${FILES_OUT:-}" ] || printf '%s       STREAM mail.example.org\n' "$FILES_OUT"; elif [ "$1" = ahostsv4 ]; then [ -z "${GETENT_OUT:-}" ] || printf '%s       STREAM mail.example.org\n' "$GETENT_OUT"; fi; }
machine_ips() { printf '%s' "${MIPS:-203.0.113.7}"; [ -z "${MIPS2:-}" ] || printf '\n%s' "$MIPS2"; echo; }
unset MIPS2; GETENT_OUT=198.51.100.9; DNSIP=198.51.100.9
check "11 NAT: the DNS leads to an address the machine does not hold, the machine has one: its own" "$(host_ip)" 203.0.113.7
has "11 … the note says NAT, both addresses, and the forwarding" "$(host_ip_note)" "leads mail.example.org to 198.51.100.9, this server holds 203.0.113.7: normal behind a NAT.*forwarded"
GETENT_OUT=; DNSIP=
check "11 no DNS, nothing in the hosts file: the machine's own address" "$(host_ip)" 203.0.113.7
has "11 … the note says the DNS is silent and that mail from outside waits" "$(host_ip_note)" "DNS says nothing of mail.example.org.*Mail from outside waits"
GETENT_OUT=127.0.1.1; DNSIP=
check "11 only a 127.0.1.1 line and no DNS: the machine's own address" "$(host_ip)" 203.0.113.7
GETENT_OUT=203.0.113.7; DNSIP=203.0.113.7
check "11 the DNS is right: its address" "$(host_ip)" 203.0.113.7
check "11 … and no note" "$(host_ip_note)" ""
GETENT_OUT=198.51.100.9; DNSIP=198.51.100.9; MIPS2=192.0.2.5
check "11 two addresses, the DNS leads to neither: the DNS's address is kept (the check refuses, the line is for the administrator)" "$(host_ip)" 198.51.100.9
check "11 … no note" "$(host_ip_note)" ""
unset MIPS2; FILES_OUT=198.51.100.9; GETENT_OUT=198.51.100.9; DNSIP=198.51.100.9
check "11 a line of the hosts file, non-127, an address the machine does not hold: the administrator's, kept (refused as before)" "$(host_ip)" 198.51.100.9
check "11 … and no NAT note: the two sentences would disagree" "$(host_ip_note)" ""
FILES_OUT=127.0.1.1; GETENT_OUT=127.0.1.1; DNSIP=198.51.100.9
check "11 only a 127.0.1.1 line, the DNS leads elsewhere: the machine's address" "$(host_ip)" 203.0.113.7
FILES_OUT=; GETENT_OUT=198.51.100.9; DNSIP=198.51.100.9
HOSTNAME=mail.example.org; hosts_dns_ip() { echo asked >> "$T/asks"; echo "${DNSIP:-}"; }; rm -f "$T/asks"; GETENT_OUT=127.0.1.1
host_ip_resolve; host_ip_note >/dev/null
check "11 the DNS is asked once for the check and its note" "$(wc -l < "$T/asks" | tr -d ' ')" 1
hosts_dns_ip() { echo "${DNSIP:-}"; }
GETENT_OUT=198.51.100.9; installed() { return 0; }
check "11 a machine with Zimbra: untouched" "$(host_ip)" 198.51.100.9
check "11 … no note" "$(host_ip_note)" ""
installed() { return 1; }; unset -f getent; machine_ips() { echo 203.0.113.7; }; DNSIP=; GETENT_OUT=

echo "-- a server that has Zimbra, the name back on 127.0.1.1: the commands the check says, pasted as they are"
STATE=$T/state-installed; installed() { return 0; }
machine_ips() { echo 10.0.0.5; }; DNSIP=203.0.113.7   # behind a NAT
pasted() { sed -n 's/^    \(cp -p .*\)$/\1/p' "$SAID"; }
booted() { sed -e "s/{{fqdn}}/$HOSTNAME/g" -e "s/{{hostname}}/mail/g" "$CLOUD_TMPL"; }   # what cloud-init writes at a start
for how in plain cloud; do
    : > "$SAID"; HOSTS_FILE=$T/hosts-$how; { base; echo "127.0.1.1 mail.example.org mail"; } > "$HOSTS_FILE"; cp "$HOSTS_FILE" "$T/avant"
    CLOUD_TMPL=$T/cloud/$how.tmpl; mkdir -p "$T/cloud"; printf '127.0.1.1 {{fqdn}} {{hostname}}\n127.0.0.1 localhost\n' > "$CLOUD_TMPL"
    if [ "$how" = cloud ]; then printf 'manage_etc_hosts: true\n' > "$T/cloud/$how.cfg"; CLOUD_CFG=$T/cloud/$how.cfg; else CLOUD_CFG=$T/cloud/none; fi
    cp "$CLOUD_TMPL" "$T/tmpl-avant"
    hosts_repair_advice
    check "$how: the check changes nothing" "$(cmp -s "$HOSTS_FILE" "$T/avant" && cmp -s "$CLOUD_TMPL" "$T/tmpl-avant" && echo same)" same
    check "$how: as many file commands as needed" "$(pasted | wc -l | tr -d ' ')" "$([ $how = cloud ] && echo 2 || echo 1)"
    check "$how: the last line to paste restarts Zimbra, after the files" "$(sed -n 's/^    //p' "$SAID" | tail -n 1)" "su - zimbra -c 'zmcontrol restart'"
    [ "$how" != cloud ] || check "cloud: the template before the hosts file" "$(pasted | head -n 1 | grep -c 'tmpl')" 1
    has "$how: the machine's own address, behind a NAT" "$(cat "$SAID")" "put in: 10.0.0.5 mail.example.org mail"
    bash -c "$(pasted)"
    installsh_checkrequired "$HOSTS_FILE" && ok "$how: after the paste, install.sh takes the file" || ko "$how: the file is refused after the paste"
    check "$how: the old file is kept" "$(cmp -s "$(ls "$HOSTS_FILE".before-fluid-ng-* | head -n 1)" "$T/avant" && echo kept)" kept
    command sleep 1.1; bash -c "$(pasted)"
    check "$how: pasted twice, the first copy is still there" "$(cmp -s "$(ls "$HOSTS_FILE".before-fluid-ng-* | head -n 1)" "$T/avant" && echo kept)" kept
    has "$how: localhost stays" "$(cat "$HOSTS_FILE")" "^127.0.0.1 localhost$"
    if [ "$how" = cloud ]; then
        base > "$T/demarre"; booted >> "$T/demarre"
        installsh_checkrequired "$T/demarre" && ok "cloud: after a start, the line holds" || ko "cloud: the name is back on 127.x after a start: $(tr '\n' '|' < "$T/demarre")"
    fi
done
HOSTS_FILE=$T/hosts
printf 'manage_etc_hosts: true\n' > "$T/cloud/nt.cfg"; CLOUD_CFG=$T/cloud/nt.cfg; CLOUD_TMPL=$T/cloud/absent.tmpl
: > "$SAID"; { base; echo "127.0.1.1 mail.example.org mail"; } > "$HOSTS_FILE"; hosts_repair_advice
has "cloud-init without its template: said" "$(cat "$SAID")" "its template $CLOUD_TMPL is not there"
echo "-- corrected by hand, never restarted: the template would undo it at the next start"
CLOUD_TMPL=$T/cloud/ahead.tmpl; printf '127.0.1.1 {{fqdn}} {{hostname}}\n127.0.0.1 localhost\n' > "$CLOUD_TMPL"; CLOUD_CFG=$T/cloud/nt.cfg
: > "$SAID"; ( IP=10.0.0.5; hosts_cloud_ahead )
has "an ALERT before the restart" "$(cat "$SAID")" "ALERT hosts file: cloud-init rewrites it at every start"
bash -c "$(pasted)"; base > "$T/demarre"; booted >> "$T/demarre"
installsh_checkrequired "$T/demarre" && ok "after the paste and a start, the line holds" || ko "the name is back on 127.x: $(tr '\n' '|' < "$T/demarre")"
: > "$SAID"; ( IP=10.0.0.5; hosts_cloud_ahead ); check "then nothing said" "$(wc -c < "$SAID" | tr -d ' ')" 0
CLOUD_CFG=$T/cloud/none; : > "$SAID"; ( IP=10.0.0.5; hosts_cloud_ahead ); check "without cloud-init: nothing said" "$(wc -c < "$SAID" | tr -d ' ')" 0
grep -qx '        ! installed || hosts_cloud_ahead' "$I" && ok "the check asks it for a server that has Zimbra" || ko "check does not call hosts_cloud_ahead"
CLOUD_CFG=$T/cloud/none
machine_ips() { printf '10.0.0.5\n10.0.0.6\n'; }; DNSIP=203.0.113.7
: > "$SAID"; { base; echo "127.0.1.1 mail.example.org mail"; } > "$HOSTS_FILE"; hosts_repair_advice
check "several addresses and a DNS elsewhere: no command" "$(pasted | wc -l | tr -d ' ')" 0
has "… the line to write is said" "$(cat "$SAID")" "<the address of this server> mail.example.org mail"
echo "-- the line corrected, Zimbra not restarted: the directory listens where the name led at its start"
as_zimbra() { :; }; ss() { printf 'LISTEN 0 1024 %s 0.0.0.0:*\n' $LISTEN; }
LISTEN=127.0.1.1:389; directory_listens_elsewhere 10.0.0.5 && ok "seen" || ko "not seen: the check would say ok"
for LISTEN in 10.0.0.5:389 0.0.0.0:389 '*:389' '[::]:389' "127.0.0.1:389 10.0.0.5:389"; do
    directory_listens_elsewhere 10.0.0.5 && ko "$LISTEN: refused" || ok "$LISTEN: fine"
done
as_zimbra() { echo "ldap://10.9.9.9:389"; }; ss() { printf 'LISTEN 0 1024 10.9.9.9:389 0.0.0.0:*\n'; }
directory_listens_elsewhere 10.0.0.5 && ko "a directory bound on purpose elsewhere: refused" || ok "ldap_bind_url set: left alone"
as_zimbra() { :; }
ss() { :; }; directory_listens_elsewhere 10.0.0.5 && ko "Zimbra stopped: refused" || ok "Zimbra stopped: nothing said"
grep -qF 'elif installed && directory_listens_elsewhere "$IP"; then' "$I" && ok "the check refuses it" || ko "check does not call directory_listens_elsewhere"
grep -qx '        ! installed || hosts_repair_advice' "$I" && ok "the check says it for a server that has Zimbra" || ko "check does not call hosts_repair_advice"
machine_ips() { echo 203.0.113.7; }; installed() { return 1; }
grep -F 'is not held by this machine$(installed' "$I" | grep -qF 'hosts_exact_line' && ok "12 an address the machine does not hold: the line to write is said" || ko "12 the check names no line to write"
echo "hosts-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
