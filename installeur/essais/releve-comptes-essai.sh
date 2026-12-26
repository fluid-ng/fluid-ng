#!/bin/bash
# The survey of an upgrade and the mail filter's accounts its configure makes: a server of before the GA 157 has none
# in its mail domain, configure makes up to three, and the survey after had three accounts more than the one before. They
# are left out by their names, and only them: any other difference, a loss included, still stops. The functions are read
# from the installer (all before its dispatch) and played with a fake directory.
#   bash installeur/essais/releve-comptes-essai.sh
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
LOG=$T/log; : > "$LOG"; SAID=$T/said; : > "$SAID"
say() { echo "$*" >> "$SAID"; }
HOSTNAME=mail.example.org; DOMAIN=example.org
# The upgrade's state, as the installer keeps it (kv_set), without what only a real run has.
UPG_STATE=$T/etat
state_get() { kv_get "$UPG_STATE" "$1"; }
state_set() { kv_set "$UPG_STATE" "$@"; }
# The directory: one file per account, named by its address; the settings of the filter.
D=$T/annuaire; SET=$T/reglages
ldap_count() { # the only filters of survey: a class, and for the accounts the names left out
    local f=$1 a c=0
    case $f in *zimbraAccount*) ;; *) echo 1; return ;; esac
    for a in "$D"/*; do
        [ -e "$a" ] || continue
        grep -qF "(zimbraMailDeliveryAddress=${a##*/})" <<<"$f" || c=$((c + 1))
    done
    echo "$c"
}
as_zimbra() {
    case $1 in
        "zmprov -l gcf "*) a=${1#zmprov -l gcf }; [ -f "$SET/$a" ] && echo "$a: $(cat "$SET/$a")" ;;
        "zmprov -l ga "*) set -- $1; [ -f "$D/$4" ] && echo "zimbraId: id-$4" ;;
        "zmprov -l mcf "*) set -- $1; echo "$5" > "$SET/$4" ;;
        "zmprov -l") local l; while read -r l; do set -- $l; [ "$1" != ca ] || : > "$D/$2"; done ;;
        *mysql*) echo 118 ;;
    esac
}
survey_failed() { :; }
ATTRS="zimbraSpamIsSpamAccount zimbraSpamIsNotSpamAccount zimbraAmavisQuarantineAccount"
# A server with three people, and <n> of the filter's three settings naming an account that does not exist.
server() { # server <n to make>
    rm -rf "$D" "$SET" "$UPG_STATE"; mkdir -p "$D" "$SET"; : > "$SAID"
    local u a i=0
    for u in ann bob cat; do : > "$D/$u@example.org"; done
    for a in $ATTRS; do
        i=$((i + 1))
        if [ "$i" -le "$1" ]; then echo "gone$i@mail.example.org" > "$SET/$a"; else : > "$D/sys$i@example.org"; echo "sys$i@example.org" > "$SET/$a"; fi
    done
}
accounts() { sed -n 's/^ldap\.zimbraAccount=//p' "$1"; }
upgrade_configure() { state_set STATE=in-progress; train_accounts_repair; }

for made in 0 1 2 3; do
    echo "-- $made account(s) made by the upgrade's configure"
    server "$made"; state_set STATE=preparing; survey "$T/avant"
    upgrade_configure
    survey "$T/apres"
    check "the directory has $made more" "$(ls "$D" | wc -l | tr -d ' ')" "$(( $(accounts "$T/avant") + made ))"
    diff "$T/avant" "$T/apres" > /dev/null; check "the survey is the one before" "$?" 0
    check "$made name(s) noted" "$(state_get TRAIN_MADE | wc -w | tr -d ' ')" "$made"
    # A resume: configure finds the accounts, makes none, and the survey still agrees.
    upgrade_configure; survey "$T/apres2"
    diff "$T/avant" "$T/apres2" > /dev/null; check "a resume too" "$?" 0
done

echo "-- an account lost while others are made: it stops"
for made in 1 2 3; do
    server "$made"; state_set STATE=preparing; survey "$T/avant"
    upgrade_configure; rm "$D/bob@example.org"
    survey "$T/apres"
    check "$made made, one lost: one fewer" "$(accounts "$T/apres")" "$(( $(accounts "$T/avant") - 1 ))"
done
echo "-- an account made by anything else: it stops"
server 2; state_set STATE=preparing; survey "$T/avant"; upgrade_configure; : > "$D/spam.0123456789ab@example.org"; survey "$T/apres"
check "one more" "$(accounts "$T/apres")" "$(( $(accounts "$T/avant") + 1 ))"
echo "-- configure outside an upgrade notes nothing"
server 3; train_accounts_repair
check "no state written" "$([ -e "$UPG_STATE" ] && echo written || echo none)" none

echo "$n checks, $bad FAIL"
[ "$bad" = 0 ]
