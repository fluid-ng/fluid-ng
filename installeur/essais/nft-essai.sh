#!/bin/bash
# Essays of the nftables tables' new names (D.1, step S4 of the renaming): firewall_rules, office_firewall_rules and the
# retirement of the old unit, file and table of fluid-ng-installer, the functions read from the script itself (all before its
# dispatch). What is checked:
#  - the tables are fluid_ng and fluid_ng_maintenance (inet), the units fluid-ng-pare-feu and fluid-ng-maintenance;
#  - the rules file declares and deletes the OLD table, then the new one, in the one file that nft loads in one transaction:
#    the old table goes and the new one comes in the same instant, the table is never without its rules;
#  - NO RULE IS MISSING between the two: the rules of the installer of before the renaming (the base commit, read from git) and
#    this installer's, for the same answers, are the same text once the table's name is changed, outside the declaration of
#    the old table (mail server, FIREWALL=oui and externe, the office machine);
#  - the retirement of the old unit, its file and its table happens only once the new table is loaded, or with « force ».
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/nft-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/nft-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « nft-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
BASE=${BASE_REV:-d11e09f}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
fonctions() { # fonctions <installer> <out>: the text before the dispatch
    local n; n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$1" | cut -d: -f1)
    [ -n "$n" ] || return 1
    head -n $((n - 1)) "$1" > "$2"
}
fonctions "$INST" "$T/neuf.sh" || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# the rules of an installer, for answers: printed on the standard output; the answers are the variables of the call
rules_of() { # rules_of <functions file> <ROLE> <FIREWALL>
    ( set +u; source "$1"; LOG=$T/l.log; : > "$LOG"
      ROLE=$2; FIREWALL=$3; MTA_AUTH_TCP=7073; CONSOLE_TCP=9071; ADMIN_NETWORKS="192.0.2.0/24 2001:db8::/32"; OPEN_CONSOLE=no
      OFFICE_CLIENTS="198.51.100.10 2001:db8:1::10"; OFFICE_DS_ALLOW=""; HOSTNAME=mail.essai.invalid; OFFICE_DS_MODULE=zcs-ng-office-ds
      console_open() { return 1; }; gateway_present() { return 0; }; gateway_wanted() { return 0; }
      firewall_rules 2>/dev/null )
}
# shellcheck disable=SC1091
source "$T/neuf.sh"
LOG=$T/installeur.log; : > "$LOG"

echo "== 1. les noms"
vrai "table du pare-feu : fluid_ng" test "${NFT_TABLE:-}" = fluid_ng
vrai "table de la fermeture de mise à jour : fluid_ng_maintenance" test "${NFT_MAINT:-}" = fluid_ng_maintenance
vrai "unité du pare-feu : fluid-ng-pare-feu.service" test "${FIREWALL_UNIT##*/}" = fluid-ng-pare-feu.service
vrai "unité de la fermeture : fluid-ng-maintenance.service" test "${MAINT_UNIT##*/}" = fluid-ng-maintenance.service
vrai "les anciens noms connus pour être retirés" bash -c "[ '${NFT_TABLE_OLD:-}' = zcs_ng ] && [ '${NFT_MAINT_OLD:-}' = zcs_ng_maintenance ] && [[ '${FIREWALL_UNIT_OLD:-}' == */zcs-ng-pare-feu.service ]]"

echo "== 2. une seule transaction : l'ancienne table part, la neuve vient"
for spec in "mail oui" "mail externe" "office non"; do
    set -- $spec
    out=$(rules_of "$T/neuf.sh" $1 $2)
    vrai "$1 / FIREWALL=$2 : l'ancienne déclarée puis ôtée, puis la neuve, dans le même fichier" bash -c "
      a=\$(grep -n '^table inet zcs_ng\$' <<<\"\$1\" | head -1 | cut -d: -f1); b=\$(grep -n '^delete table inet zcs_ng\$' <<<\"\$1\" | head -1 | cut -d: -f1)
      c=\$(grep -n '^table inet fluid_ng {' <<<\"\$1\" | head -1 | cut -d: -f1)
      [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ -n \"\$c\" ] && [ \"\$a\" -lt \"\$b\" ] && [ \"\$b\" -lt \"\$c\" ]" _ "$out"
done

echo "== 3. aucune règle ne manque entre l'ancien et le nouveau"
if git -C "$R" cat-file -e "$BASE:installeur/fluid-ng-installer" 2> /dev/null; then
    git -C "$R" show "$BASE:installeur/fluid-ng-installer" > "$T/base-complet.sh"
    fonctions "$T/base-complet.sh" "$T/ancien.sh"
    for spec in "mail oui" "mail externe" "office non"; do
        set -- $spec
        rules_of "$T/ancien.sh" $1 $2 | sed 's/zcs_ng/fluid_ng/g' > "$T/a.txt"
        # the new one without the declaration of the old table (its two lines), the rest unchanged
        rules_of "$T/neuf.sh" $1 $2 | grep -Ev '^(table|delete table) inet zcs_ng$' > "$T/b.txt"
        vrai "$1 / FIREWALL=$2 : les mêmes règles, la table seule changeant de nom ($(wc -l < "$T/b.txt" | tr -d ' ') lignes)" bash -c "[ -s '$T/b.txt' ] && grep -v 'Written by' '$T/a.txt' | cmp -s - <(grep -v 'Written by' '$T/b.txt')"
    done
else
    echo "(git ou $BASE absents : ce cas se joue dans le dépôt)"
fi

echo "== 4. le retrait de l'ancien"
unset FIREWALL_RULES_OLD
D=$T/sys; mkdir -p "$D/etc" "$D/sysd"
FIREWALL_UNIT_OLD=$D/sysd/zcs-ng-pare-feu.service; FIREWALL_RULES_OLD=$D/etc/pare-feu.nft; NFT_DROPIN_DIR=$D/sysd/nftables.service.d
nft_dropin() { local u=${1##*/}; echo "$NFT_DROPIN_DIR/${u%.service}.conf"; }
J=$T/journal
systemctl() { echo "systemctl $*" >> "$J"; return 0; }
nft() { echo "nft $*" >> "$J"; [ "${NEW_LOADED:-1}" = 1 ] || { [ "$1" = list ] && return 1; }; return 0; }
lay() { rm -rf "$D"; mkdir -p "$D/etc" "$D/sysd"; : > "$FIREWALL_UNIT_OLD"; : > "$FIREWALL_RULES_OLD"; : > "$J"; }
lay; NEW_LOADED=1 firewall_old_retire > "$T/out" 2>&1
vrai "la neuve chargée : l'ancienne unité, son fichier de règles ôtés, dits" bash -c "[ ! -e '$FIREWALL_UNIT_OLD' ] && [ ! -e '$FIREWALL_RULES_OLD' ] && grep -q 'the old unit' '$T/out' && grep -q 'disable --now zcs-ng-pare-feu.service' '$J'"
vrai "et sa table ôtée" grep -q "nft delete table inet zcs_ng" "$J"
lay; NEW_LOADED=0 firewall_old_retire > "$T/out" 2>&1
vrai "la neuve pas chargée : l'ancienne est gardée (rien ne la remplace)" bash -c "[ -e '$FIREWALL_UNIT_OLD' ] && [ -e '$FIREWALL_RULES_OLD' ]"
lay; NEW_LOADED=0 firewall_old_retire force > "$T/out" 2>&1
vrai "force (aucun pare-feu voulu) : ôtée sans la condition" bash -c "[ ! -e '$FIREWALL_UNIT_OLD' ] && [ ! -e '$FIREWALL_RULES_OLD' ]"
rm -rf "$D"; mkdir -p "$D/sysd"; : > "$J"
firewall_old_retire > "$T/out" 2>&1
vrai "rien d'ancien : rien ne se passe, rien n'est dit" bash -c "[ ! -s '$T/out' ] && [ ! -s '$J' ]"

echo "nft-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
