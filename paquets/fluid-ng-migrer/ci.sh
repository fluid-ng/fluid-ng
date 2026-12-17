#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# What the CI of fluid-ng-migrer must pass, in order: the script read by sh -n and dash -n, two identical builds,
# the checker, then the package's essay on each Ubuntu followed (essai-conteneur.sh).
# The essay of the script itself, essai-migrer.sh, needs systemd as PID 1 and renames accounts: a throwaway machine
# only, never here.
#
# Usage: paquets/fluid-ng-migrer/ci.sh <répertoire de sortie>
# LANCER replaces the container command (by default, Apple's container under Rosetta).
set -euo pipefail
SORTIE=${1:?usage : ci.sh <répertoire de sortie>}
ICI=$(cd "$(dirname "$0")" && pwd)
CONTENEURS=$ICI/../../outils/conteneur
LANCER=${LANCER:-container run --rm --user 0:0 --arch amd64 --rosetta --memory 2g}

SCRIPT=$ICI/racine/usr/lib/fluid-ng/fluid-ng-migrer
sh -n "$SCRIPT"
if command -v dash > /dev/null; then dash -n "$SCRIPT"; fi
bash "$ICI/essai-etat-aller.sh" | tail -n 1

mkdir -p "$SORTIE/a" "$SORTIE/b"
python3 -I "$ICI/construire.py" "$SORTIE/a" > /dev/null
python3 -I "$ICI/construire.py" "$SORTIE/b" > /dev/null
DEB=$(basename "$SORTIE"/a/*.deb)
cmp "$SORTIE/a/$DEB" "$SORTIE/b/$DEB"
echo "reproductible : $DEB"
python3 -I "$ICI/verifier.py" "$SORTIE/a/$DEB" | tail -n 1

# The same images, pinned by digest, as Zimbra's build.
for f in "$CONTENEURS/Containerfile" "$CONTENEURS/Containerfile.noble"; do
  image=$(sed -n 's/^FROM //p' "$f" | head -n 1)
  echo "essai sur $image"
  $LANCER --volume "$ICI:/home/essai" --volume "$SORTIE/a:/home/deb" "$image" \
    /home/essai/essai-conteneur.sh "/home/deb/$DEB" | tail -n 1
done
