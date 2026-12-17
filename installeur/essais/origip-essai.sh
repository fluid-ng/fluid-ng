#!/bin/bash
# Essays of the originating-IP setting: smtp_origip_setting of fluid-ng-installer, on fakes (zmprov, zmlocalconfig), the
# functions read from the script itself (all before its dispatch). The fakes keep their state in files of a temporary
# directory. What is checked:
#  - a configure on Zimbra's value (TRUE) sets zimbraSmtpSendAddOriginatingIP to FALSE, once, and lays the mark;
#  - a second one changes nothing (no mcf); an administrator who puts TRUE back afterwards is not overruled (the mark);
#  - an attribute already FALSE (by hand, before) is left and marked, with no mcf;
#  - an unreadable attribute is left, said, not marked: the next configure looks at it again;
#  - after the setting the cache of mailboxd is flushed (zmprov fc config) and mailboxd's own view (zmprov gcf, without -l) must read FALSE,
#    else the mark is not laid and the way out is said; mailboxd not running: nothing to flush (21-12, GA 153: LDAP said FALSE, mailboxd TRUE);
#  - nothing else is written: zimbraSmtpSendAddMailer is never read or set.
# Any user, no network, nothing written outside a temporary directory; to run on the forge:
#   bash installeur/essais/origip-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/origip-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « origip-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# shellcheck disable=SC1091
source "$T/fonctions.sh"
LOG=$T/installeur.log; : > "$LOG"
A=$T/attrs; C=$T/cache; M=$T/marques; J=$T/journal
mkdir -p "$A" "$C" "$M"
# Two views of the attribute, as on a real server: LDAP (zmprov -l, file $A) and the cache of mailboxd (zmprov without -l, file $C),
# which only « zmprov fc config » brings up to date. mcf writes LDAP only.
zmprov() { # zmprov [-l] gcf <attr> | zmprov -l mcf <attr> <value> | zmprov fc config
    echo "zmprov $*" >> "$J"
    local l=0; [ "${1:-}" != -l ] || { l=1; shift; }
    [ -z "${ILLISIBLE:-}" ] || [ "${2:-}" != "$ILLISIBLE" ] || return 1
    case $1 in
        gcf) if [ $l = 1 ]; then [ ! -e "$A/$2" ] || printf '%s: %s\n' "$2" "$(cat "$A/$2")"
             else [ ! -e "$C/$2" ] || printf '%s: %s\n' "$2" "$(cat "$C/$2")"; fi ;;
        mcf) [ $l = 1 ] || return 1; printf '%s' "$3" > "$A/$2" ;;
        fc)  [ -z "${FC_ECHEC:-}" ] || return 1; [ -n "${FC_SANS_EFFET:-}" ] || cp "$A"/* "$C"/ ;;
    esac
}
zmmailboxdctl() { [ -z "${MBOXD_ARRETE:-}" ]; }  # status: 0 when mailboxd runs
zmlocalconfig() { # zmlocalconfig -m nokey <key> | zmlocalconfig -e <key>=<value>
    echo "zmlocalconfig $*" >> "$J"
    case $1 in
        -m) [ ! -e "$M/$3" ] || cat "$M/$3" ;;
        -e) printf '%s' "${2#*=}" > "$M/${2%%=*}" ;;
    esac
}
as_zimbra() { eval "$1"; }
# reset <LDAP value> [<value in mailboxd, default: the same>]: mailboxd read the attribute before the setting
reset() { rm -f "$A"/* "$C"/* "$M"/*; : > "$J"; printf '%s' "$1" > "$A/zimbraSmtpSendAddOriginatingIP"; printf '%s' TRUE > "$A/zimbraSmtpSendAddMailer"
          printf '%s' "${2:-$1}" > "$C/zimbraSmtpSendAddOriginatingIP"; cp "$A/zimbraSmtpSendAddMailer" "$C/"; }
vue() { cat "$C/$1" 2> /dev/null; }   # the value mailboxd reads
val() { cat "$A/$1" 2> /dev/null; }
nmcf() { grep -c 'zmprov -l mcf' "$J" || true; }
MARQUE=fluidng_kex_origip_done

echo "== 1. un configure sur la valeur de Zimbra (TRUE)"
reset TRUE
smtp_origip_setting > "$T/out" 2>&1
vrai "zimbraSmtpSendAddOriginatingIP passe à FALSE" test "$(val zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "une seule écriture" test "$(nmcf)" = 1
vrai "mailboxd lit FALSE (le cache de la configuration est vidé, 21-12 : 53 minutes après, il lisait encore TRUE)" test "$(vue zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "la marque est posée" test -e "$M/$MARQUE"
vrai "zimbraSmtpSendAddMailer n'est ni lu ni écrit" bash -c "! grep -q AddMailer '$J'"

echo "== 2. un second configure ne change rien"
: > "$J"
smtp_origip_setting > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "la valeur n'est même pas relue (la marque suffit)" bash -c "! grep -q 'gcf' '$J'"

echo "== 3. l'administrateur remet TRUE après : jamais repris"
printf '%s' TRUE > "$A/zimbraSmtpSendAddOriginatingIP"; : > "$J"
smtp_origip_setting > "$T/out" 2>&1
vrai "TRUE gardé" test "$(val zimbraSmtpSendAddOriginatingIP)" = TRUE
vrai "aucun mcf" test "$(nmcf)" = 0

echo "== 4. déjà FALSE avant le premier configure"
reset FALSE
smtp_origip_setting > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "FALSE gardé" test "$(val zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "la marque est posée" test -e "$M/$MARQUE"

echo "== 5. une valeur qui n'est ni TRUE ni FALSE : laissée, marquée"
reset autre
smtp_origip_setting > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "valeur gardée" test "$(val zimbraSmtpSendAddOriginatingIP)" = autre
vrai "la marque est posée" test -e "$M/$MARQUE"

echo "== 6. un attribut illisible : laissé, dit, non marqué"
reset TRUE
ILLISIBLE=zimbraSmtpSendAddOriginatingIP smtp_origip_setting > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "l'alerte est dite" grep -q 'ALERT originating IP' "$T/out"
vrai "pas de marque" test ! -e "$M/$MARQUE"
smtp_origip_setting > "$T/out" 2>&1
vrai "le configure suivant le passe à FALSE" test "$(val zimbraSmtpSendAddOriginatingIP)" = FALSE

echo "== 7. le cache n'est pas vidé alors que mailboxd tourne : dit, non marqué, repris au configure suivant"
reset TRUE
FC_ECHEC=1 smtp_origip_setting > "$T/out" 2>&1
vrai "FALSE écrit dans LDAP" test "$(val zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "mailboxd lit encore TRUE" test "$(vue zimbraSmtpSendAddOriginatingIP)" = TRUE
vrai "l'alerte dit la commande à lancer" grep -q 'zmprov fc config' "$T/out"
vrai "pas de marque" test ! -e "$M/$MARQUE"
smtp_origip_setting > "$T/out" 2>&1
vrai "le configure suivant vide le cache : mailboxd lit FALSE" test "$(vue zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "la marque est posée" test -e "$M/$MARQUE"

echo "== 8. mailboxd arrêté : rien à vider, il lit LDAP à son démarrage ; marque posée"
reset TRUE
FC_ECHEC=1 MBOXD_ARRETE=1 smtp_origip_setting > "$T/out" 2>&1
vrai "FALSE écrit dans LDAP" test "$(val zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "pas d'alerte" bash -c "! grep -q ALERT '$T/out'"
vrai "la marque est posée" test -e "$M/$MARQUE"

echo "== 9. déjà FALSE dans LDAP mais TRUE dans mailboxd (le cas de la 153 posée à la main) : le cache est vidé"
reset FALSE TRUE
smtp_origip_setting > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "mailboxd lit FALSE" test "$(vue zimbraSmtpSendAddOriginatingIP)" = FALSE
vrai "la marque est posée" test -e "$M/$MARQUE"

echo "== 10. le vidage réussit mais mailboxd lit encore autre chose que FALSE : dit, non marqué"
reset TRUE
FC_SANS_EFFET=1 smtp_origip_setting > "$T/out" 2>&1
vrai "mailboxd lit encore TRUE" test "$(vue zimbraSmtpSendAddOriginatingIP)" = TRUE
vrai "la seconde alerte est dite (la valeur lue après le vidage)" grep -q 'mailboxd reads zimbraSmtpSendAddOriginatingIP as « TRUE » after the flush' "$T/out"
vrai "pas de marque" test ! -e "$M/$MARQUE"

echo
echo "origip-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
