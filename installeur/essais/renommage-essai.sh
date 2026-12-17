#!/bin/bash
# Test of renaming_pending: a server set up by the installer of before the renaming has its firewall rules and the console's
# nginx bounds under the old names; full-upgrade, which has nothing to update when the GA is the same, says so and gives the
# command (configure), instead of leaving the administrator with a red status only.
#   - old files only: the alert, naming each file and the command;
#   - new files beside the old ones: nothing said (configure has laid them);
#   - no file of before: nothing said;
#   - the nothing-to-update branch of full-upgrade calls it.
# The functions are read from the script itself (all before its dispatch); the paths are variables, set to a temporary directory.
#   bash installeur/essais/renommage-essai.sh
#   INST=<another fluid-ng-installer> bash installeur/essais/renommage-essai.sh       (the red run, on the base)
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of fluid-ng-installer is not found"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
run() { ( source "$T/fonctions.sh" >/dev/null 2>&1
          say() { echo "$*"; }
          self_cmd() { echo "/x/fluid-ng-installer $1 /x/answers"; }
          FIREWALL_RULES_OLD=$T/old/pare-feu.nft; FIREWALL_RULES=$T/new/pare-feu.nft
          NGINX_D_OLD=$T/old/nginx.d; NGINX_D_NEW=$T/new/nginx.d
          CONSOLE_LIMIT_GLOBAL=$T/new/nginx.d/fluid-ng-console.global.conf; CONSOLE_LIMIT_ADMIN=$T/new/nginx.d/fluid-ng-console.admin.conf; TRUSTED_CONF=$T/new/nginx.d/fluid-ng-installer.trusted-proxies
          eval "$1" ) 2>&1; }
mkdir -p "$T/old/nginx.d" "$T/new/nginx.d"
out=$(run 'renaming_pending')
[ -z "$out" ] && ok "no file of before: nothing said" || ko "said without a file of before: $out"
: > "$T/old/pare-feu.nft"; : > "$T/old/nginx.d/zcs-ng-console.global.conf"
out=$(run 'renaming_pending')
{ grep -q "^ALERT renaming:" <<<"$out" && grep -q "pare-feu.nft" <<<"$out" && grep -q "zcs-ng-console.global.conf" <<<"$out" && grep -q " configure " <<<"$out"; } \
    && ok "old files only: the alert names both files and the command" || ko "alert missing or incomplete: $out"
: > "$T/new/pare-feu.nft"; : > "$T/new/nginx.d/fluid-ng-console.global.conf"
out=$(run 'renaming_pending')
[ -z "$out" ] && ok "new files laid beside the old ones: nothing said" || ko "said although configure laid the new files: $out"
rm -f "$T/new/pare-feu.nft"
out=$(run 'renaming_pending')
{ grep -q "pare-feu.nft" <<<"$out" && ! grep -q "console.global" <<<"$out"; } && ok "only the file still missing is named" || ko "wrong file named: $out"
# the case the GA 150 server showed: the new names are there, with the header of the installer of before
rm -f "$T/old/pare-feu.nft" "$T/old/nginx.d/zcs-ng-console.global.conf"
printf '# Written by zcs-ng-installer. Do not edit.\n' > "$T/new/pare-feu.nft"
printf '# Written by fluid-ng-installer. Do not edit.\n' > "$T/new/nginx.d/fluid-ng-console.global.conf"
out=$(run 'renaming_pending')
{ grep -q "^ALERT renaming:" <<<"$out" && grep -q "new/pare-feu.nft" <<<"$out" && ! grep -q "console.global" <<<"$out"; } && ok "new names with the old header: the alert names that file only" || ko "old header not seen: $out"
printf '# Written by fluid-ng-installer. Do not edit.\n' > "$T/new/pare-feu.nft"
out=$(run 'renaming_pending')
[ -z "$out" ] && ok "every header of the new installer: nothing said" || ko "said although every header is new: $out"
grep -q 'nothing to update: \$SV_WHY"; renaming_pending; exit 0' "$INST" && ok "full-upgrade says it when it has nothing to update" || ko "full-upgrade does not call renaming_pending"
echo "renommage-essai : $((nb - ko)) ok, $ko FAIL"; [ "$ko" = 0 ]
