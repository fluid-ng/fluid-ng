#!/bin/bash
# Essay of zm-mta 0001: the policy service (cbpolicyd) is called from the sender list (every RCPT, on 25, 465 and 587) and at
# the end of the message; the recipient list does not call it.
#   outils/zm-mta/essais/listes-politique.sh <zm-mta git tree> [revision, default HEAD]
# Red on the series without 0001 (HEAD~1), green with it. Reads the tree with git, writes nothing.
# The count itself (+1.0 per recipient, 3 recipients = +3.0) is played on a VM.
set -u
Z=$(cd "${1:?zm-mta tree}" && pwd); REV=${2:-HEAD}
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
calls() { git -C "$Z" show "$REV:zmconfigd/$1" 2>/dev/null | grep -c 'check_policy_service.*zimbraCBPolicydBindPort'; }
t "recipient list: no call to the policy service" '[ "$(calls smtpd_recipient_restrictions.cf)" = 0 ]'
t "sender list: one call, kept" '[ "$(calls smtpd_sender_restrictions.cf)" = 1 ]'
t "end of message: one call, kept" '[ "$(calls smtpd_end_of_data_restrictions.cf)" = 1 ]'
t "recipient list: nothing else of it moved (the line before and after are there)" \
  '[ "$(git -C "$Z" show "$REV:zmconfigd/smtpd_recipient_restrictions.cf" | grep -c -e "^reject_non_fqdn_recipient\$" -e "check_client_access lmdb:/opt/zimbra/conf/postfix_blacklist")" = 2 ]'
echo "listes-politique : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
