#!/bin/bash
# Essay of zm-mta 0002 and zm-ldap-utilities 0012: when the policy service (cbpolicyd) does not answer, the sender list lets
# every RCPT pass, and the end of the message defers the authenticated sessions only (451 4.3.5); the others pass. The service is
# asked once per session step, whatever the session is.
#   outils/zm-mta/essais/secours-politique.sh <zm-mta git tree> <zm-ldap-utilities git tree> <zimbra-postfix.deb> <lib deb>... \
#       [-- <revision of zm-mta> <revision of zm-ldap-utilities>]
# Runs as root in a throw-away container (Ubuntu 22.04 with python3, perl, shadow tools): it installs the debs with dpkg -x, starts the
# real Postfix of Zimbra (3.10.14) on 127.0.0.1:2525 with the lists expanded from the templates of the tree, a small policy service
# on 127.0.0.1:10031 that counts its requests, and saslauthd for AUTH. Red on the series before the change (HEAD~1), green with it.
set -u
MTA=$(cd "$1" && pwd); LU=$(cd "$2" && pwd); shift 2
DEBS=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do DEBS+=("$1"); shift; done
[ "${1:-}" = -- ] && shift
RM=${1:-HEAD}; RL=${2:-HEAD}
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
git config --global --add safe.directory '*' 2>/dev/null
mt() { git -C "$MTA" show "$RM:zmconfigd/$1" 2>/dev/null; }
lu() { git -C "$LU" show "$RL:conf/zmconfigd.cf" 2>/dev/null; }

# --- the text of the lists, read from the tree
calls() { mt "$1" | grep -c 'check_policy_service'; }
t "sender list: one call to the policy service, which lets the request pass when it does not answer" \
  '[ "$(calls smtpd_sender_restrictions.cf)" = 1 ] && mt smtpd_sender_restrictions.cf | grep "check_policy_service" | grep -q "default_action=DUNNO"'
t "end of message: authenticated sessions go to the class, the others to one call that lets the request pass" \
  'mt smtpd_end_of_data_restrictions.cf | grep -q "^check_sasl_access static:fluidng_policy_sasl\$" && [ "$(calls smtpd_end_of_data_restrictions.cf)" = 1 ] && mt smtpd_end_of_data_restrictions.cf | grep "check_policy_service" | grep -q "default_action=DUNNO"'
t "the class asks the service once, with the global default action, and ends with permit" \
  '[ "$(calls fluidng_policy_sasl.cf)" = 1 ] && ! mt fluidng_policy_sasl.cf | grep check_policy_service | grep -q default_action && [ "$(mt fluidng_policy_sasl.cf | tail -n 1)" = permit ]'
t "zmconfigd: the class is set with the service" \
  'lu | grep -q "POSTCONF smtpd_restriction_classes fluidng_policy_sasl" && lu | grep -q "POSTCONF fluidng_policy_sasl FILE zmconfigd/fluidng_policy_sasl.cf"'
t "zmconfigd: without the service smtpd_restriction_classes is left as it is" \
  '[ "$(lu | grep -c smtpd_restriction_classes)" = 1 ] && [ "$(lu | awk "/if SERVICE !cbpolicyd/{f=1} f&&/smtpd_restriction_classes|fluidng_policy_sasl/{n++} /^\tfi/{f=0} END{print n+0}")" = 0 ]'

# --- the real Postfix
for d in "${DEBS[@]}"; do dpkg -x "$d" / || { echo "dpkg -x $d"; exit 2; }; done
PF=/opt/zimbra/common
export LD_LIBRARY_PATH=$PF/lib
QUIET='ldap" configuration'
getent group postdrop >/dev/null || groupadd -r postdrop
getent passwd postfix >/dev/null || useradd -r -U -s /usr/sbin/nologin postfix
getent passwd essai >/dev/null || useradd -m essai
echo 'essai:essai-secret' | chpasswd
# the lists, as zmconfigd writes them: lines of the template, the conditions of the service on, joined by ", "
expand() {  # <template text on stdin>
  python3 -I -c '
import re, sys
out = []
for l in sys.stdin.read().splitlines():
    l = l.strip()
    if not l: continue
    m = re.match(r"^%%contains VAR:zimbraServiceEnabled cbpolicyd\^ (.*)%%$", l)
    if m: l = m.group(1)
    elif l.startswith("%%"): continue
    out.append(l.replace("%%zimbraCBPolicydBindPort%%", "10031"))
print(", ".join(out))'
}
SENDER=$(mt smtpd_sender_restrictions.cf | expand); EOM=$(mt smtpd_end_of_data_restrictions.cf | expand); CLASS=$(mt fluidng_policy_sasl.cf | expand)
if [ -n "${EOMX:-}" ]; then EOM="$EOMX"; CLASS=""; fi
mkdir -p /tmp/pf /var/lib/pfx /var/spool/pfx
CLASSES=""; [ -z "$CLASS" ] || CLASSES="smtpd_restriction_classes = fluidng_policy_sasl
fluidng_policy_sasl = $CLASS"
cat > /tmp/pf/main.cf <<EOF
compatibility_level = 3.10
meta_directory = $PF/conf
command_directory = $PF/sbin
daemon_directory = $PF/libexec
shlib_directory = no
data_directory = /var/lib/pfx
queue_directory = /var/spool/pfx
mail_owner = postfix
default_privs = nobody
setgid_group = postdrop
myhostname = essai.example.net
mydomain = example.net
mydestination =
inet_interfaces = 127.0.0.1
inet_protocols = ipv4
mynetworks = 127.0.0.0/8
default_transport = discard:
smtpd_sasl_auth_enable = yes
smtpd_sasl_type = cyrus
smtpd_sasl_security_options = noanonymous
smtpd_tls_auth_only = no
smtpd_relay_restrictions = permit_mynetworks, permit_sasl_authenticated, reject
smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated
smtpd_sender_restrictions = $SENDER
smtpd_end_of_data_restrictions = $EOM
$CLASSES
smtpd_delay_reject = yes
alias_maps =
alias_database =
maillog_file = /var/log/pfx.log
EOF
cat > /tmp/pf/master.cf <<'EOF'
127.0.0.1:2525 inet n - n - - smtpd
pickup    unix  n       -       n       60      1       pickup
cleanup   unix  n       -       n       -       0       cleanup
qmgr      unix  n       -       n       300     1       qmgr
rewrite   unix  -       -       n       -       -       trivial-rewrite
bounce    unix  -       -       n       -       0       bounce
defer     unix  -       -       n       -       0       bounce
discard   unix  -       -       n       -       -       discard
error     unix  -       -       n       -       -       error
postlog   unix-dgram n  -       n       -       1       postlogd
proxymap  unix  -       -       n       -       -       proxymap
proxywrite unix -       -       n       -       1       proxymap
anvil     unix  -       -       n       -       1       anvil
scache    unix  -       -       n       -       1       scache
flush     unix  n       -       n       1000?   0       flush
verify    unix  -       -       n       -       1       verify
trace     unix  -       -       n       -       0       bounce
EOF
mkdir -p /opt/zimbra/conf/sasl2 /var/run/saslauthd
echo 'pwcheck_method: saslauthd
saslauthd_path: /var/run/saslauthd/mux
mech_list: plain login' > /opt/zimbra/conf/sasl2/smtpd.conf
$PF/sbin/saslauthd -a shadow -m /var/run/saslauthd -n 1 >/tmp/saslauthd.log 2>&1
ldd $PF/sbin/saslauthd | grep 'not found'
sleep 1; $PF/sbin/testsaslauthd -u essai -p essai-secret -f /var/run/saslauthd/mux 2>&1 | head -n 2; head -n 5 /tmp/saslauthd.log
$PF/sbin/postfix -c /tmp/pf set-permissions >/tmp/pf/setperm.log 2>&1 || grep -v "$QUIET" /tmp/pf/setperm.log
$PF/sbin/postfix -c /tmp/pf start >/tmp/pf/start.log 2>&1 || { grep -v "$QUIET" /tmp/pf/start.log; echo "postfix does not start"; exit 2; }
for i in $(seq 1 20); do (exec 3<>/dev/tcp/127.0.0.1/2525) 2>/dev/null && break; sleep 0.5; done

ls -ld /var/run/saslauthd /var/run/saslauthd/mux; su -s /bin/bash postfix -c "LD_LIBRARY_PATH=$PF/lib $PF/sbin/testsaslauthd -u essai -p essai-secret -f /var/run/saslauthd/mux" 2>&1 | head -n 2
cat > /tmp/policy.py <<'PY'
import socketserver, sys
log = open('/tmp/policy.log', 'a', buffering=1)
class H(socketserver.StreamRequestHandler):
    def handle(self):
        req = {}
        for raw in self.rfile:
            l = raw.decode().strip()
            if l == '':
                log.write('state=%s sasl=%s\n' % (req.get('protocol_state'), req.get('sasl_username', '-')))
                self.wfile.write(b'action=DUNNO\n\n'); self.wfile.flush(); req = {}
            elif '=' in l:
                k, v = l.split('=', 1); req[k] = v
class S(socketserver.ThreadingTCPServer):
    allow_reuse_address = True; daemon_threads = True
S(('127.0.0.1', 10031), H).serve_forever()
PY
cat > /tmp/client.py <<'PY'
import smtplib, sys
auth = sys.argv[1] == 'auth'
s = smtplib.SMTP('127.0.0.1', 2525, timeout=30); s.ehlo('client.example.net')
if auth: s.login('essai', 'essai-secret')
rc = re = '-'
try:
    s.mail('essai@example.net')
    c, m = s.rcpt('dest@example.org'); rc = str(c)
    try:
        c, m = s.data('Subject: essai\r\n\r\ncorps\r\n'); re = '%d %s' % (c, m.decode()[:12])
    except smtplib.SMTPDataError as e: re = '%d %s' % (e.smtp_code, e.smtp_error.decode()[:12])
except smtplib.SMTPRecipientsRefused as e:
    rc = str(list(e.recipients.values())[0][0])
except smtplib.SMTPSenderRefused as e: rc = 'sender %d' % e.smtp_code
print('RCPT=%s EOM=%s' % (rc, re))
try: s.quit()
except Exception: pass
PY
policy_up() { : > /tmp/policy.log; python3 /tmp/policy.py & PID=$!; sleep 1; }
policy_down() { kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; sleep 1; }
run() { python3 /tmp/client.py "$1" 2>&1 | tail -n 1; }
states() { grep -c "state=$1" /tmp/policy.log; }

policy_up
R=$(run plain); echo "# service up, no AUTH:  $R; requests: RCPT $(states RCPT), END-OF-MESSAGE $(states END-OF-MESSAGE)"
t "service up, no AUTH: accepted, asked once at RCPT and once at the end of the message" '[[ "$R" == "RCPT=250 EOM=250 "* ]] && [ "$(states RCPT)" = 1 ] && [ "$(states END-OF-MESSAGE)" = 1 ]'
: > /tmp/policy.log
R=$(run auth); echo "# service up, AUTH:     $R; requests: RCPT $(states RCPT), END-OF-MESSAGE $(states END-OF-MESSAGE)"
t "service up, AUTH: accepted, asked once at RCPT and once at the end of the message (no double count)" '[[ "$R" == "RCPT=250 EOM=250 "* ]] && [ "$(states RCPT)" = 1 ] && [ "$(states END-OF-MESSAGE)" = 1 ]'
policy_down
R=$(run plain); echo "# service down, no AUTH: $R"
t "service down, no AUTH: accepted" '[[ "$R" == "RCPT=250 EOM=250 "* ]]'
R=$(run auth); echo "# service down, AUTH:    $R"
t "service down, AUTH: RCPT passes, the end of the message answers 451 4.3.5" '[[ "$R" == "RCPT=250 EOM=451 4.3.5"* ]]'
$PF/sbin/postfix -c /tmp/pf stop >/dev/null 2>&1
[ "$ko" = 0 ] || tail -n 25 /var/log/pfx.log
echo "secours-politique : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
