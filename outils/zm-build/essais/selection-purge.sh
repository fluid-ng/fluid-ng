#!/bin/bash
# Test of zm-build 0013 (sources/zm-build/10.1.21) without VM, with a real dpkg and empty packages:
#   outils/zm-build/essais/selection-purge.sh <zm-build tree with the series> <work directory>
# isInstalled, spellComponentsHoldApache and removeUnsupportedPackagesIfInstalled (Util/utilfunc.sh) and
# DEPRECATED_PACKAGES_IN_10 (Util/globals.sh), taken as they are from the tree, run in a throwaway jammy container,
# without network. The tree without 0013 is the control: the test fails there, so it sees what 0013 changes.
# MOTEUR: container (macOS, by default when present) or podman. IMAGE: a jammy image (fluid-ng-build:jammy).
set -uo pipefail
[ $# -eq 2 ] || { sed -n '2,7p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$1" && pwd)
W=$(mkdir -p "$2" && cd "$2" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy}
U=$Z/rpmconf/Install/Util/utilfunc.sh; G=$Z/rpmconf/Install/Util/globals.sh
grep -q '^removeUnsupportedPackagesIfInstalled()' "$U" || { echo "utilfunc.sh without the loop over removed packages: $U"; exit 2; }
T=$(mktemp -d "$W/selection-purge.XXXX"); mkdir "$T/essai" "$T/out"
# The functions, as the tree has them; without 0013, spellComponentsHoldApache is absent, and the loop does not call it.
for f in isInstalled spellComponentsHoldApache removeUnsupportedPackagesIfInstalled; do
  awk -v f="$f" '$0 ~ "^" f "\\(\\) \\{" {on=1} on {print} on && /^}/ {on=0}' "$U"
done > "$T/essai/fonctions.sh"
# The list, as globals.sh sets it: from its first line to the one without a trailing backslash.
awk '/^DEPRECATED_PACKAGES_IN_10=/ {on=1} on {print} on && !/\\$/ {on=0}' "$G" > "$T/essai/liste.sh"
cp "$E/selection-purge-conteneur.sh" "$T/essai/"
if [ "$MOTEUR" = container ]; then
  container run --rm -u root --network none --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/selection-purge-conteneur.sh
else
  podman run --rm --user root --network none --volume "$T/essai:/w/essai:ro" --volume "$T/out:/w/out" "$IMAGE" \
    /w/essai/selection-purge-conteneur.sh
fi
rc=$?
echo "logs: $T/out"
exit $rc
