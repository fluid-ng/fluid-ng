#!/bin/bash
# Essay of zm-core-utils 0039: zmpostconf, the only way for zmconfigd to write main.cf, accepts the classes of the policy
# service (smtpd_restriction_classes, fluidng_policy_sasl) and, in the sender and end-of-message lists, the groups in braces of that one form
# `{ inet:host:port, default_action=DUNNO }`; every other brace is still refused.
#   outils/zm-core-utils/essais/zmpostconf-classes.sh <zm-core-utils git tree> <zimbra-postfix.deb> <lib deb>... [-- <revision>]
# Runs as root in a throw-away container (Ubuntu 22.04, perl): zmpostconf of the tree runs on the real Postfix 3.10.14 of Zimbra, on a
# main.cf under /opt/zimbra/common/conf. Red on the series without 0039 (HEAD~1), green with it.
set -u
Z=$(cd "${1:?zm-core-utils tree}" && pwd); shift
DEBS=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do DEBS+=("$1"); shift; done
[ "${1:-}" = -- ] && shift
REV=${1:-HEAD}
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
git config --global --add safe.directory '*' 2>/dev/null
for d in "${DEBS[@]}"; do dpkg -x "$d" / || { echo "dpkg -x $d"; exit 2; }; done
export LD_LIBRARY_PATH=/opt/zimbra/common/lib
PF=/opt/zimbra/common
CONF=$PF/conf
mkdir -p $CONF /run; chown root:root $CONF; chmod 755 $CONF
printf 'myhostname = essai.example.net\nsmtpd_sender_restrictions = permit_mynetworks\n' > $CONF/main.cf; chmod 644 $CONF/main.cf
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
git -C "$Z" show "$REV:src/libexec/zmpostconf" > "$T/zmpostconf" || { echo "zmpostconf absent de $REV"; exit 2; }
zp() { perl "$T/zmpostconf" "$@" 2>"$T/err"; }
val() { $PF/sbin/postconf -c $CONF -h "$1" 2>/dev/null; }
sum() { sha256sum < $CONF/main.cf | cut -c1-64; }
G='{ inet:localhost:10031, default_action=DUNNO }'

zp -e "smtpd_sender_restrictions=check_policy_service $G, permit_mynetworks"
t "sender list with the group in braces: accepted and written" '[ "$(val smtpd_sender_restrictions)" = "check_policy_service $G, permit_mynetworks" ]'
zp -e "smtpd_end_of_data_restrictions=check_sasl_access static:fluidng_policy_sasl, check_policy_service $G"
t "end-of-message list with the class and the group: accepted and written" '[ "$(val smtpd_end_of_data_restrictions)" = "check_sasl_access static:fluidng_policy_sasl, check_policy_service $G" ]'
zp -e "smtpd_restriction_classes=fluidng_policy_sasl" "fluidng_policy_sasl=check_policy_service inet:localhost:10031, permit"
t "the class and its definition: accepted and written" '[ "$(val smtpd_restriction_classes)" = fluidng_policy_sasl ] && [ "$(val fluidng_policy_sasl)" = "check_policy_service inet:localhost:10031, permit" ]'

b=$(sum)
refused() { zp -e "$1"; rc=$?; [ $rc = 2 ] && [ "$(sum)" = "$b" ]; }
t "the group in the recipient list: refused, main.cf unchanged" 'refused "smtpd_recipient_restrictions=check_policy_service $G, permit"'
t "another default action: refused" 'refused "smtpd_sender_restrictions=check_policy_service { inet:localhost:10031, default_action=OK }"'
t "a group with a text of its own: refused" 'refused "smtpd_sender_restrictions=check_policy_service { evil }"'
t "a brace beside the group: refused" 'refused "smtpd_sender_restrictions=check_policy_service $G }, permit"'
t "a quote: refused" 'refused "smtpd_end_of_data_restrictions=check_policy_service inet:localhost:10031\"x"'
t "a class other than ours in smtpd_restriction_classes: refused" 'refused "smtpd_restriction_classes=fluidng_policy_sasl, local_only"'
t "a key outside the list: refused" 'refused "smtpd_policy_service_default_action=DUNNO"'
zp -X fluidng_policy_sasl; t "the class definition removed with -X" '[ -z "$(val fluidng_policy_sasl)" ] || [ "$(val fluidng_policy_sasl)" = "$($PF/sbin/postconf -d -h fluidng_policy_sasl 2>/dev/null)" ]'
zp --check; c=$?; t "--check passes on the result" '[ $c = 0 ]'
echo "zmpostconf-classes : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
