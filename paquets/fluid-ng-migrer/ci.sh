#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# What the CI of fluid-ng-migrer must pass, in order: the script read by sh -n and dash -n, two identical builds,
# the checker, then the package's test on each Ubuntu followed (essai-conteneur.sh).
# The test of the script itself, essai-migrer.sh, needs systemd as PID 1 and renames accounts: a throwaway machine
# only, never here.
#
# Usage: paquets/fluid-ng-migrer/ci.sh <output directory>
# LANCER replaces the container command (by default, podman on the forge; never the workstation, rule of 07-12).
set -euo pipefail
SORTIE=${1:?usage: ci.sh <output directory>}
ICI=$(cd "$(dirname "$0")" && pwd)
CONTENEURS=$ICI/../../outils/conteneur
LANCER=${LANCER:-podman run --rm --user 0:0 --memory 2g}

SCRIPT=$ICI/racine/usr/lib/fluid-ng/fluid-ng-migrer
sh -n "$SCRIPT"
if command -v dash > /dev/null; then dash -n "$SCRIPT"; fi
bash "$ICI/essai-etat-aller.sh" | tail -n 1

mkdir -p "$SORTIE/a" "$SORTIE/b"
python3 -I "$ICI/construire.py" "$SORTIE/a" > /dev/null
python3 -I "$ICI/construire.py" "$SORTIE/b" > /dev/null
DEB=$(basename "$SORTIE"/a/*.deb)
cmp "$SORTIE/a/$DEB" "$SORTIE/b/$DEB"
echo "reproducible: $DEB"
python3 -I "$ICI/verifier.py" "$SORTIE/a/$DEB" | tail -n 1

# The same images, pinned by digest, as Zimbra's build.
for f in "$CONTENEURS/Containerfile" "$CONTENEURS/Containerfile.noble"; do
  image=$(sed -n 's/^FROM //p' "$f" | head -n 1)
  echo "test on $image"
  $LANCER --volume "$ICI:/home/essai" --volume "$SORTIE/a:/home/deb" "$image" \
    /home/essai/essai-conteneur.sh "/home/deb/$DEB" | tail -n 1
  # The internal renames, on a made-up module, with a systemctl of the test's own.
  $LANCER --env FLUIDNG_ESSAI_JETABLE=oui --volume "$ICI:/home/essai" "$image" \
    bash /home/essai/essai-interne.sh /home/essai/racine/usr/lib/fluid-ng/fluid-ng-migrer | tail -n 1
done
