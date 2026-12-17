#!/bin/bash
# Control test of the log mode fix (zm-core-utils 0008/0009).
# Run AS ROOT on a VM / a container with Zimbra installed (rsyslog + logrotate + zmfixperms).
# Base GA = control (0644, a non-zimbra account reads); target = pass (0640 group zimbra, it no longer reads).
#
# Checks:
#   1. zimbra.log and zimbra-stats.log are 0640, group zimbra;
#   2. a process running as zimbra still reads zimbra.log (the logger: zmswatch/zmlogprocess run as zimbra);
#   3. a NON-zimbra account (here nobody, like a module's service account) can NOT read it;
#   4. after "logrotate -f", the rotated file keeps 0640 and the zimbra group;
#   5. after an rm + a message, rsyslog recreates it as syslog:adm 0640 (SAFE default, documented: not
#      open to the world), then zmfixperms sets syslog:zimbra 0640 back.
# v2 (2026-11-10): after the rm of step 5, rsyslog is sent a HUP. It keeps writing to the open, now deleted, file
# and recreates /var/log/zimbra.log only when it reopens it; without the HUP the file stayed absent, zmfixperms had
# nothing to fix, and step 5 failed on every GA.
set -u
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 2; }
ZL=/var/log/zimbra.log; ZS=/var/log/zimbra-stats.log
code=0
ok(){ echo "  OK   $*"; }
ko(){ echo "  FAIL $*"; code=1; }
infos(){ stat -c '%a %U:%G' "$1" 2>/dev/null; }

echo "== 1. mode and group, live =="
for f in "$ZL" "$ZS"; do
  [ -f "$f" ] || { ko "$f missing"; continue; }
  read -r m og <<<"$(stat -c '%a %U:%G' "$f")"
  g=${og#*:}
  { [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "$f = $m $og" || ko "$f = $m $og (expected 640 …:zimbra)"
done

echo "== 2. the logger (zimbra) reads =="
if su -s /bin/sh zimbra -c "head -c1 '$ZL' >/dev/null 2>&1"; then ok "zimbra reads $ZL"; else ko "zimbra does not read $ZL"; fi

echo "== 3. a non-zimbra account (nobody) does not read =="
if su -s /bin/sh nobody -c "head -c1 '$ZL' >/dev/null 2>&1"; then ko "nobody READS $ZL (world-read not closed)"; else ok "nobody does not read $ZL"; fi

echo "== 4. forced rotation: mode and group kept =="
if logrotate -f /etc/logrotate.d/zimbra >/dev/null 2>&1; then
  sleep 1; read -r m og <<<"$(stat -c '%a %U:%G' "$ZL")"; g=${og#*:}
  { [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "after rotation $ZL = $m $og" || ko "after rotation $ZL = $m $og"
else ko "logrotate -f failed"; fi

echo "== 5. recreated by rsyslog, then fixed by zmfixperms =="
rm -f "$ZL"
systemctl kill -s HUP rsyslog.service 2>/dev/null || kill -HUP "$(cat /run/rsyslogd.pid 2>/dev/null)" 2>/dev/null
sleep 1; logger -p local0.info "test zcs-ng journaux-mode $$"; sleep 2
if [ -f "$ZL" ]; then
  echo "   rsyslog recreated $ZL = $(infos "$ZL") (syslog:adm 0640 expected: safe default, no world-read)"
  read -r m _ <<<"$(stat -c '%a %U:%G' "$ZL")"
  [ "$m" = 640 ] && ok "no world-read in the window ($m)" || ko "mode $m in the window (expected 640)"
else echo "   (rsyslog did not recreate it right away; going on)"; fi
echo "   zmfixperms…"
/opt/zimbra/libexec/zmfixperms >/dev/null 2>&1
read -r m og <<<"$(stat -c '%a %U:%G' "$ZL")"; g=${og#*:}
{ [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "zmfixperms set back $ZL = $m $og" || ko "zmfixperms: $ZL = $m $og (expected 640 …:zimbra)"

echo "== 6. nginx.log (secondary) =="
if [ -f /opt/zimbra/log/nginx.log ]; then
  read -r m _ <<<"$(stat -c '%a %U:%G' /opt/zimbra/log/nginx.log)"
  [ "$m" = 640 ] && ok "nginx.log = $m" || ko "nginx.log = $m (expected 640)"
else echo "  (no nginx.log on this host)"; fi

[ "$code" = 0 ] && echo "LOGS: pass" || echo "LOGS: fail"
exit $code
