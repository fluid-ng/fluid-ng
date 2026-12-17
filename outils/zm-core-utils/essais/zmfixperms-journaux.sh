#!/bin/sh
# Container test (root): proves, at the zmfixperms level, the "logs" fix,
# before and after, on /var/log/zimbra.log and /var/log/zimbra-stats.log.
#
# Why this test. On the GA.9 -> GA 93 upgrade, the VM test journaux-mode.sh
# showed that zmfixperms (run on every update) had the last word on
# /var/log/zimbra.log and set it back to syslog:adm 0644, overriding zmsyslogsetup and
# logrotate, already fixed. The fix corrects THIS block. This test isolates the
# "if [ -d /var/log/ ]; then ... fi" block as it ACTUALLY is in the zmfixperms
# of each GA, runs it on the Ubuntu branch (syslog_user=syslog, syslog_group=adm,
# zimbra_group=zimbra) against logs prepared as syslog:adm 0644 (as rsyslog
# recreates them after a deletion), then compares before (GA.9) and after (GA 93).
#
# It is the fast unit test bench, complementing the VM test journaux-mode.sh which,
# for its part, replays the full zmfixperms end to end on a rebuilt GA.
#
# Usage:
#   zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>
# Both paths point to the opt/zimbra/libexec/zmfixperms file extracted from the
# zimbra-core package of each GA (dpkg-deb -x <core>.deb DIR then DIR/opt/zimbra/
# libexec/zmfixperms). Run as root in a throwaway container: it writes to
# /var/log and creates the syslog/zimbra accounts when needed.
set -u

AVANT="${1:?usage: zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>}"
APRES="${2:?usage: zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>}"

fail() { echo "STOP: $*" >&2; exit 2; }

[ -r "$AVANT" ] || fail "zmfixperms GA.9 unreadable: $AVANT"
[ -r "$APRES" ] || fail "zmfixperms GA 93 unreadable: $APRES"
[ "$(id -u)" = 0 ] || fail "run as root (real chown/chmod on /var/log)"
[ -d /var/log ] || fail "/var/log missing"

# Accounts and groups expected on an Ubuntu base: syslog (rsyslog writer,
# primary group adm) and zimbra. Only what is missing is created.
ensure_group() { getent group "$1" >/dev/null 2>&1 || groupadd "$1" || fail "groupadd $1"; }
ensure_user()  { id "$1" >/dev/null 2>&1 || useradd -M -N -s /usr/sbin/nologin -g "$2" "$1" || fail "useradd $1"; }
ensure_group adm
ensure_group zimbra
ensure_user syslog adm
ensure_user zimbra zimbra

# The /var/log block, from "if [ -d /var/log/ ]; then" to the first "fi" in
# column 0 (the block's fi; the inner fi/done are indented).
extract_block() {
  awk '/^if \[ -d \/var\/log\/ \]; then/{f=1} f{print} f&&/^fi$/{exit}' "$1"
}

# rsyslog recreates both logs as syslog:adm 0644 after a deletion.
prepare() {
  for zl in /var/log/zimbra.log /var/log/zimbra-stats.log; do
    rm -f "$zl"
    : > "$zl"
    chown syslog:adm "$zl"
    chmod 0644 "$zl"
  done
}

# Runs the real block of the given file, Ubuntu branch, in an isolated subshell.
run_varlog_block() {
  _file="$1"
  _block=$(extract_block "$_file")
  [ -n "$_block" ] || fail "/var/log block not found in $_file"
  (
    syslog_user=syslog; syslog_group=adm
    zimbra_user=zimbra; zimbra_group=zimbra
    printMsg() { :; }
    eval "$_block"
  )
}

state() { stat -c '%a %U:%G' "$1" 2>/dev/null; }

check_phase() {
  _label="$1"; _file="$2"; _elog="$3"; _estats="$4"
  prepare
  run_varlog_block "$_file"
  _slog=$(state /var/log/zimbra.log)
  _sstats=$(state /var/log/zimbra-stats.log)
  echo "-- $_label"
  echo "   zimbra.log       = $_slog (expected $_elog)"
  echo "   zimbra-stats.log = $_sstats (expected $_estats)"
  [ "$_slog" = "$_elog" ] && [ "$_sstats" = "$_estats" ]
}

echo "=== zmfixperms logs test: before and after, GA.9 -> GA 93 ==="
AV_OK=0; AP_OK=0

# BEFORE (GA.9): the block sets zimbra.log back to syslog:adm 0644 and does not touch
# zimbra-stats.log, which so stays syslog:adm 0644. Both world-readable.
if check_phase "BEFORE (GA.9)" "$AVANT" "644 syslog:adm" "644 syslog:adm"; then
  echo "   => world-readable, DIFF (defect present)"
  AV_OK=1
else
  echo "   => unexpected BEFORE state"
fi

# AFTER (GA 93): both logs as syslog:zimbra 0640, closed to the world.
if check_phase "AFTER (GA 93)" "$APRES" "640 syslog:zimbra" "640 syslog:zimbra"; then
  echo "   => 0640 syslog:zimbra on both, PASS"
  AP_OK=1
else
  echo "   => unexpected AFTER state"
fi

echo
if [ "$AV_OK" = 1 ] && [ "$AP_OK" = 1 ]; then
  echo "BEFORE/AFTER PROVEN: DIFF on GA.9, PASS on GA 93."
  exit 0
fi
echo "FAIL: before/after not proven (BEFORE=$AV_OK AFTER=$AP_OK)."
exit 1
