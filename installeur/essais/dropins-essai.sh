#!/bin/bash
# Essays of the drop-ins' new names (D.1, step S3b of the renaming): timer_dropins_migrate and the names of the drop-ins in
# fluid-ng-installer, the functions read from the script itself (all before its dispatch), on temporary directories. What is checked:
#  - the new names: fluid-ng-installer.conf (the suspensions of the apt timers, cron and zimbra during an upgrade's window)
#    and fluid-ng-egress.conf (the Document Server's sorties);
#  - a suspension an installer of before the renaming left in a window is rewritten under the new name, content and path:
#    these drop-ins quote their own path (ConditionPathExists=!<path>), so a plain rename would break the suspension (rouge);
#  - one already under the new name is left, the old one removed; none: nothing happens;
#  - the egress drop-in's temporary file and its old name in the text: the old one is removed when the new is laid.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/dropins-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/dropins-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « dropins-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
systemctl() { return 0; }
declare -F timer_dropins_migrate > /dev/null || timer_dropins_migrate() { return 9; }
SYSTEMD_DIR=$T/systemd
OLD=zcs-ng-installer.conf; NEW=fluid-ng-installer.conf

echo "== 1. les noms"
vrai "le drop-in des suspensions : fluid-ng-installer.conf" test "${TIMER_DROPIN:-}" = "$NEW"
vrai "le drop-in des sorties du Document Server : fluid-ng-egress.conf" bash -c "[[ '$OFFICE_EGRESS_DROPIN' == */fluid-ng-egress.conf ]]"
vrai "son ancien nom connu, pour l'ôter" bash -c "[[ '${OFFICE_EGRESS_DROPIN_OLD:-}' == */zcs-ng-egress.conf ]]"

echo "== 2. une suspension laissée par un installeur d'avant le renommage"
rm -rf "$SYSTEMD_DIR"; mkdir -p "$SYSTEMD_DIR/cron.service.d" "$SYSTEMD_DIR/zimbra.service.d"
for u in cron.service zimbra.service; do
    printf '# fluid-ng-installer: %s suspended\n[Unit]\nConditionPathExists=!%s/%s.d/%s\n' "$u" "$SYSTEMD_DIR" "$u" "$OLD" > "$SYSTEMD_DIR/$u.d/$OLD"
done
timer_dropins_migrate > "$T/out" 2>&1
vrai "cron : sous le nom neuf, l'ancien ôté" bash -c "[ -f '$SYSTEMD_DIR/cron.service.d/$NEW' ] && [ ! -e '$SYSTEMD_DIR/cron.service.d/$OLD' ]"
vrai "zimbra : de même" bash -c "[ -f '$SYSTEMD_DIR/zimbra.service.d/$NEW' ] && [ ! -e '$SYSTEMD_DIR/zimbra.service.d/$OLD' ]"
vrai "le contenu cite son nouveau chemin (la suspension tient)" grep -q "ConditionPathExists=!$SYSTEMD_DIR/cron.service.d/$NEW" "$SYSTEMD_DIR/cron.service.d/$NEW"
vrai "et plus l'ancien nom" bash -c "! grep -q '$OLD' '$SYSTEMD_DIR/cron.service.d/$NEW'"
vrai "dit" grep -q "taken over under the name $NEW" "$T/out"

echo "== 3. le nom neuf déjà là, ou rien"
rm -rf "$SYSTEMD_DIR"; mkdir -p "$SYSTEMD_DIR/cron.service.d"
echo ancien > "$SYSTEMD_DIR/cron.service.d/$OLD"; echo neuf > "$SYSTEMD_DIR/cron.service.d/$NEW"
timer_dropins_migrate > "$T/out" 2>&1
vrai "les deux : le neuf gardé tel quel, l'ancien ôté" bash -c "grep -q neuf '$SYSTEMD_DIR/cron.service.d/$NEW' && [ ! -e '$SYSTEMD_DIR/cron.service.d/$OLD' ]"
rm -rf "$SYSTEMD_DIR"; mkdir -p "$SYSTEMD_DIR"
timer_dropins_migrate > "$T/out" 2>&1
vrai "aucun : rien ne se passe, rien n'est dit" bash -c "[ ! -s '$T/out' ]"

echo "dropins-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
