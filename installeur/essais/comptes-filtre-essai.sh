#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# The system accounts of the mail filter: the answers given to zmsetup name them in the mail domain (write_answers), and configure
# makes the ones a server lacks (train_account_make, train_accounts_repair). The functions are read from the installer (everything before its
# dispatch) and played with a fake zmprov. What is checked: the three lines in the answers file are in the mail domain, not the server's; an
# account that exists is left alone; an empty setting or one that names a missing account gets a new account, in the mail domain, with
# zmsetup's attributes, and the setting points at it; the quarantine has its message lifetime; a zmprov that fails is an ALERT, not a failure;
# played twice, the second time changes nothing.
#   bash installeur/essais/comptes-filtre-essai.sh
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
check() { if [ "$2" = "$3" ]; then ok "$1"; else ko "$1 (got '$2', expected '$3')"; fi; }
has() { if grep -qE -- "$3" <<<"$2"; then ok "$1"; else ko "$1 (no /$3/ in: $(head -c 300 <<<"$2" | tr '\n' '|'))"; fi; }
LOG=$T/log; : > "$LOG"; STATE=$T/state; SAID=$T/said
say() { echo "$*" >> "$SAID"; }
self_cmd() { echo "installer $1"; }
HOSTNAME=mail.example.org; DOMAIN=example.org; ADMIN=admin@example.org; IP=203.0.113.7; ZIMBRA_PACKAGES="zimbra-core"; TIMEZONE=UTC
echo "-- the answers given to zmsetup"
mkdir -p "$STATE"; echo pw > "$STATE/admin-password"; APT_REPOSITORY=fluid-ng; APT_URI=https://apt.eyona.com; FIRST_DAY_OF_WEEK=1; SPELL=no; CONVERT=no; MODULES=""
( write_answers "$T/zmconfig" ) > "$T/wa.out" 2>&1 || cat "$T/wa.out"
for k in TRAINSASPAM TRAINSAHAM VIRUSQUARANTINE; do
    v=$(sed -n "s/^$k=\"\(.*\)\"$/\1/p" "$T/zmconfig")
    case $v in *@example.org) ok "$k is in the mail domain ($v)" ;; *) ko "$k is not in the mail domain: '$v'" ;; esac
done
check "the three are different" "$(sed -n 's/^\(TRAINSASPAM\|TRAINSAHAM\|VIRUSQUARANTINE\)="\(.*\)"$/\2/p' "$T/zmconfig" | sort -u | wc -l | tr -d ' ')" 3
check "none is in the server's own domain" "$(grep -c '@mail.example.org' "$T/zmconfig")" 0
echo "-- configure makes what a server lacks"
# the fake zmprov: a state directory of settings and accounts; as_zimbra "zmprov -l ..." answers from it, and the batch on stdin changes it
Z=$T/z; mkdir -p "$Z"
as_zimbra() {
    echo "$1" >> "$Z/calls"
    case $1 in
        "zmprov -l gcf "*) a=${1#zmprov -l gcf }; [ -f "$Z/cf.$a" ] && echo "$a: $(cat "$Z/cf.$a")" ;;
        "zmprov fc config") echo fc >> "$Z/flush" ;;
        "zmprov -l mcf "*) set -- $1; echo "$5" > "$Z/cf.$4" ;;
        "zmprov -l ga "*) set -- $1; [ -f "$Z/acct.$4" ] && echo "zimbraId: id-$4" ;;
        "zmprov -l") [ -z "${ZFAIL:-}" ] || return 1
            while read -r l; do echo "$l" >> "$Z/batch"
                set -- $l
                case $1 in ca) : > "$Z/acct.$2" ;; mcf) echo "$3" > "$Z/cf.$2" ;; esac
            done ;;
    esac
}
reset() { rm -rf "$Z"; mkdir -p "$Z"; : > "$SAID"; }
reset; : > "$Z/acct.spam.old@example.org"; echo spam.old@example.org > "$Z/cf.zimbraSpamIsSpamAccount"
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."
check "a setting that names an account that exists: nothing made" "$(ls "$Z" | grep -c batch)" 0
has "… said" "$(cat "$SAID")" "already names an account that exists"
reset; echo spam.ghost@mail.example.org > "$Z/cf.zimbraSpamIsSpamAccount"
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."
new=$(cat "$Z/cf.zimbraSpamIsSpamAccount")
case $new in spam.*@example.org) ok "an account that does not exist: a new one in the mail domain ($new)" ;; *) ko "the setting is '$new'" ;; esac
has "… with zmsetup's attributes" "$(cat "$Z/batch")" "amavisBypassSpamChecks TRUE zimbraAttachmentsIndexingEnabled FALSE zimbraIsSystemResource TRUE zimbraIsSystemAccount TRUE zimbraHideInGal TRUE zimbraMailQuota 0"
has "… said, with the old name" "$(cat "$SAID")" "was spam.ghost@mail.example.org \(an account that does not exist\): spam\..*@example.org made"
reset
train_account_make zimbraAmavisQuarantineAccount virus-quarantine "System account for Anti-virus quarantine." zimbraMailMessageLifetime 30d
has "an empty setting: an account is made, with the quarantine's message lifetime" "$(cat "$Z/batch")" "ca virus-quarantine\..*@example.org .* zimbraMailMessageLifetime 30d description"
has "… and the setting points at it" "$(cat "$Z/cf.zimbraAmavisQuarantineAccount")" "^virus-quarantine\..*@example.org$"
reset; TRAIN_CHANGED=; train_accounts_repair
check "a change flushes mailboxd's configuration cache once" "$(wc -l < "$Z/flush" | tr -d ' ')" 1
check "the three settings are set" "$(ls "$Z" | grep -c '^cf\.')" 3
cp -r "$Z" "$T/z1"; : > "$SAID"; rm -f "$Z/batch" "$Z/flush"; TRAIN_CHANGED=; train_accounts_repair
check "played twice: no flush" "$(ls "$Z" | grep -c flush)" 0
check "played twice: no new account" "$(ls "$Z" | grep -c '^acct\.')" 3
check "… nothing batched" "$(ls "$Z" | grep -c batch)" 0
reset; echo spam.ghost@mail.example.org > "$Z/cf.zimbraSpamIsSpamAccount"; ZFAIL=1
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."; rc=$?
check "zmprov fails: code 0 (configure goes on)" "$rc" 0
has "… an ALERT with the command to run again" "$(cat "$SAID")" "ALERT mail filter: the account .* could not be made.*installer configure"
unset ZFAIL
reset; echo 'x;touch /tmp/pwn-comptes@example.org' > "$Z/cf.zimbraSpamIsSpamAccount"
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."
check "a setting that is no address (a ; and a command) is never sent to a shell: no call carries it" "$(grep -c 'touch' "$Z/calls")" 0
has "… and the sentence says it was not an address" "$(cat "$SAID")" "was not an address: spam\..*@example.org made"
case $(cat "$Z/cf.zimbraSpamIsSpamAccount") in spam.*@example.org) ok "… and it is treated as no account: a new one is made" ;; *) ko "the setting is '$(cat "$Z/cf.zimbraSpamIsSpamAccount")'" ;; esac
reset; echo 'a$(touch /tmp/pwn2)b@example.org' > "$Z/cf.zimbraSpamIsSpamAccount"
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."
check "a $( ) in the setting: not sent either" "$(grep -c 'touch' "$Z/calls")" 0
reset; : > "$Z/hold"; echo spam.ghost@mail.example.org > "$Z/cf.zimbraSpamIsSpamAccount"
as_zimbra() { echo "$1" >> "$Z/calls"; case $1 in "zmprov -l gcf "*) a=${1#zmprov -l gcf }; [ -f "$Z/cf.$a" ] && echo "$a: $(cat "$Z/cf.$a")" ;; "zmprov -l ga "*) return 0 ;; "zmprov -l") cat > /dev/null ;; esac; }
train_account_make zimbraSpamIsSpamAccount spam "System account for spam training."
has "a batch that says nothing and an account that is not there: no « set », an ALERT" "$(cat "$SAID")" "ALERT mail filter: the account .* could not be made"
echo "-- the quarantine account: the only one whose change restarts the mail filter"
as_zimbra() {
    case $1 in
        "zmprov -l gcf "*) a=${1#zmprov -l gcf }; [ -f "$Z/cf.$a" ] && echo "$a: $(cat "$Z/cf.$a")" ;;
        "zmprov -l mcf "*) set -- $1; echo "$5" > "$Z/cf.$4" ;;
        "zmprov -l ga "*) set -- $1; [ -f "$Z/acct.$4" ] && echo "zimbraId: id-$4" ;;
        "zmprov -l") while read -r l; do set -- $l; [ "$1" != ca ] || : > "$Z/acct.$2"; done ;;
    esac
}
reset; QUARANTINE_CHANGED=; TRAIN_CHANGED=; train_accounts_repair
check "made: noted" "$QUARANTINE_CHANGED" 1
QUARANTINE_CHANGED=; TRAIN_CHANGED=; train_accounts_repair
check "there already: not noted" "$QUARANTINE_CHANGED" ""
rm -f "$Z/cf.zimbraSpamIsSpamAccount"; QUARANTINE_CHANGED=; TRAIN_CHANGED=; train_accounts_repair
check "only a training account made: not noted" "$QUARANTINE_CHANGED|$TRAIN_CHANGED" "|1"
echo "-- the wiring"
grep -q '^    train_accounts_repair$' "$I" && ok "configure calls train_accounts_repair" || ko "configure does not call it"
echo "comptes-filtre-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
