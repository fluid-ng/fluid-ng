#!/bin/bash
# Why install.sh stopped by itself (install_sh_explain): a table of logs, each with the reason and the hint expected. The first three are real
# (the hosts file refused by install.sh, the repository that refuses with a 403, the repository not signed by the key of the archive, as seen on
# the machines); the others are the lines apt and dpkg write for the other known causes. An unknown cause says nothing here (the caller shows
# the last lines of the log). The function is read from the installer (everything before its dispatch).
#   bash installeur/essais/echecs-installsh-essai.sh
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
INSTALL_SH_TMP=$T
case_() { # case_ <label> <expected reason or "none"> <expected word in the sentence> <log text>
    printf '%s\n' "$4" > "$T/log"
    local r s h; r=$(install_sh_explain "$T/log")
    if [ "$2" = none ]; then [ -z "$r" ] && ok "$1: unknown, nothing said" || ko "$1: expected nothing, got '$r'"; return; fi
    if [ "${r%%|*}" != "$2" ]; then ko "$1: reason '${r%%|*}', expected $2"; return; fi
    s=$(cut -d'|' -f2 <<<"$r"); h=$(cut -d'|' -f3 <<<"$r")
    if [[ $s == *"$3"* ]] && [ -n "$h" ]; then ok "$1: $2, with its sentence and its hint"; else ko "$1: sentence '$s' lacks '$3', or no hint"; fi
}
case_ "the hosts file" hosts_refused "Please fix your /etc/hosts file" "Checking for installation prerequisites...
  ERROR: Installation can not proceeed.  Please fix your /etc/hosts file
  to contain:
  203.0.113.7 mail.example.org mail"
case_ "a 403 of the repository" repo_403 "403  Forbidden" "Get:1 https://apt.eyona.com noble InRelease
Err:1 https://apt.eyona.com noble InRelease
  403  Forbidden [IP: 203.0.113.57 443]
E: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  403  Forbidden [IP: 203.0.113.57 443]"
case_ "the repository not signed by the expected key (front, 26-12)" repo_unsigned "is not signed" "fluid-ng apt: W: GPG error: https://apt.eyona.com jammy InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 4BEBF761F9869708
fluid-ng apt: E: The repository 'https://apt.eyona.com jammy InRelease' is not signed.
ERROR: apt does not use https://apt.eyona.com (jammy/main): address, network or signature; see /tmp/install.log.X"
case_ "the repository does not answer" repo_unreachable "Could not resolve" "Err:1 https://apt.eyona.com noble InRelease
  Could not resolve 'apt.eyona.com'
E: Failed to fetch https://apt.eyona.com/dists/noble/InRelease  Could not resolve 'apt.eyona.com'"
case_ "a connection that times out" repo_unreachable "Connection timed out" "Err:1 https://apt.eyona.com noble InRelease
  Cannot initiate the connection to apt.eyona.com:443 (203.0.113.57). - connect (110: Connection timed out)"
case_ "a package that is not there" package_missing "Unable to locate package" "Reading package lists...
E: Unable to locate package zimbra-store"
case_ "apt busy" apt_busy "Could not get lock" "E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 1234 (unattended-upgr)"
case_ "no room" disk_full "No space left on device" "dpkg: error processing archive /x.deb (--unpack):
 cannot copy extracted data for './opt/zimbra/x' to '/opt/zimbra/x.dpkg-new': failed to write (No space left on device)"
case_ "apt's own message about room" disk_full "enough free space" "E: You don't have enough free space in /var/cache/apt/archives/."
# the log of install.sh itself names a file in /tmp where apt's lines are (what really happened on the 22.04, with a 403 of the repository)
printf 'Get:1 https://apt.eyona.com jammy InRelease\n  403  Forbidden [IP: 127.0.0.2 443]\nE: Failed to fetch\n' > "$T/install.log.Ab1Cd2"
case_ "a 403 that only the file named by the log shows" repo_403 "403  Forbidden" "Operations logged to $T/install.log.Ab1Cd2
...Unable to download packages from repository. System is not modified."

# install.sh's closing sentence in its log, the real cause in the file it names: the cause wins
FIN="Operations logged to $T/install.log.Zz9Yy8
...Unable to download packages from repository. System is not modified."
printf 'E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 99 (apt-get)\n' > "$T/install.log.Zz9Yy8"
case_ "apt busy under the closing sentence" apt_busy "Could not get lock" "$FIN"
printf 'failed to write (No space left on device)\n' > "$T/install.log.Zz9Yy8"
case_ "no room under the closing sentence" disk_full "No space left on device" "$FIN"
mktemp() { return 1; }
case_ "no room, and no temporary file to be had" disk_full "No space left on device" "$FIN"
unset -f mktemp
printf 'nothing that is known\n' > "$T/install.log.Zz9Yy8"
case_ "the closing sentence alone" repo_unreachable "Unable to download" "$FIN"

case_ "an unknown cause" none "" "Something nobody has seen before happened
and it said nothing that is known"
printf '' > "$T/log"; [ -z "$(install_sh_explain "$T/log")" ] && ok "an empty log: nothing" || ko "an empty log"
[ -z "$(install_sh_explain "$T/absent")" ] && ok "no log: nothing" || ko "no log"
grep -q 'without a failure line of zmsetup' "$I" && ko "the words « without a failure line of zmsetup » are still said to the visitor" || ok "never « without a failure line of zmsetup »"
echo "echecs-installsh-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
