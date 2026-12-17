#!/bin/bash
# Test of zm-build 0006 (sources/zm-build/10.1.21) without VM, against a real MariaDB:
#   outils/zm-build/essais/mysql-upgrade.sh <zm-build tree with the series> <work directory>
# doMysqlUpgrade and isSqlRunning (zmupgrade.pm), runAsZimbra, markMysqlUpgraded and the opening of the log
# (zmsetup.pl), taken as they are from the tree, run in a throwaway jammy container against jammy's MariaDB 10.6.7
# (universe, release pocket only; the container reaches the network for apt only).
# MOTEUR: container (macOS, by default when present) or podman. IMAGE: a jammy image (fluid-ng-build:jammy).
set -uo pipefail
[ $# -eq 2 ] || { sed -n '2,7p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$1" && pwd)
W=$(mkdir -p "$2" && cd "$2" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy}
U=$Z/rpmconf/Upgrade/zmupgrade.pm; S=$Z/rpmconf/Install/zmsetup.pl
grep -q '^sub markMysqlUpgraded' "$S" || { echo "zmsetup.pl without patch 0006: $S"; exit 2; }
T=$(mktemp -d "$W/mysql-upgrade.XXXX"); mkdir "$T/essai" "$T/out"
awk '/^sub doMysqlUpgrade/,/^}/' "$U" > "$T/essai/doMysqlUpgrade.pl"
awk '/^sub isSqlRunning/,/^}/' "$U" > "$T/essai/isSqlRunning.pl"
awk '/^sub runAsZimbra \{/,/^}/' "$S" > "$T/essai/runAsZimbra.pl"
awk '/^sub markMysqlUpgraded/,/^}/' "$S" > "$T/essai/markMysqlUpgraded.pl"
grep -n 'sysopen(LOGFILE\|chmod(0600, \\\*LOGFILE' "$S" > "$T/essai/log-lignes.txt"
cp "$E/mysql-upgrade-conteneur.sh" "$T/essai/"
if [ "$MOTEUR" = container ]; then
  container run --rm -u root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" /w/essai/mysql-upgrade-conteneur.sh
else
  podman run --rm --user root --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" /w/essai/mysql-upgrade-conteneur.sh
fi
rc=$?
echo "logs: $T/out"
exit $rc
