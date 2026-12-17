#!/bin/bash
# What the CI of fluid-ng-2fa must pass, in order: upstream watch, two identical builds, the verifier,
# then a test of the package on each supported Ubuntu.
#
# Usage: paquets/fluid-ng-2fa/ci.sh <maldua clone> <jars: zcs .tgz archive or directory> <output directory>
# LANCER replaces the container command (by default, podman on the forge; never the workstation, rule of 07-12).
# HORS_LIGNE=1 skips the watch, the only online step.
set -euo pipefail
CLONE=$(cd "${1:?usage: ci.sh <maldua clone> <jars> <output>}" && pwd)
JARS=${2:?usage: ci.sh <maldua clone> <jars> <output>}
SORTIE=${3:?usage: ci.sh <maldua clone> <jars> <output>}
ICI=$(cd "$(dirname "$0")" && pwd)
CONTENEURS=$ICI/../../outils/conteneur
LANCER_ESSAI=${LANCER_ESSAI:-podman run --rm --user 0:0 --memory 2g}

# Watch: a tag at Maldua newer than the one in source.json, or ours moved. The jar links no
# dependency: the classpath is zimbra 10.1.21's, present on the server.
if [ "${HORS_LIGNE:-0}" != 1 ]; then
  depot=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["depot"])' "$ICI/source.json")
  tag=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["tag"])' "$ICI/source.json")
  objet=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["objet_tag"])' "$ICI/source.json")
  distants=$(GIT_TERMINAL_PROMPT=0 git ls-remote --tags "$depot.git" 'v*')
  if ! grep -qxF "$objet"$'\t'"refs/tags/$tag" <<<"$distants"; then
    echo "watch: the upstream tag $tag no longer points to $objet" >&2
    exit 1
  fi
  dernier=$(sed -n 's#.*refs/tags/\(v[0-9.]*\)$#\1#p' <<<"$distants" | sort -V | tail -n 1)
  [ "$dernier" = "$tag" ] && echo "watch: $tag is the latest tag" || echo "watch: WARNING, $dernier published upstream (ours: $tag)"
fi

mkdir -p "$SORTIE/a" "$SORTIE/b"
python3 -I "$ICI/construire.py" "$CLONE" "$JARS" "$SORTIE/a" >/dev/null
python3 -I "$ICI/construire.py" "$CLONE" "$JARS" "$SORTIE/b" >/dev/null
DEB=$(basename "$SORTIE"/a/*.deb)
cmp "$SORTIE/a/$DEB" "$SORTIE/b/$DEB"
echo "reproducible: $DEB"
python3 -I "$ICI/verifier.py" "$SORTIE/a/$DEB" | tail -n 1
# The empty transitional package zcs-ng-2fa: the same bytes twice, exact Pre-Depends, no script.
python3 -I "$ICI/../../outils/paquets/essais/vide.py" "$ICI" | tail -n 1
# The former name does not come back in this module, outside of the list (essais/nom.py).
python3 -I "$ICI/../../essais/nom.py" --racine "$ICI/../.." --limite "paquets/fluid-ng-2fa/*"

# The same images, pinned by digest, as the Zimbra build.
for f in "$CONTENEURS/Containerfile" "$CONTENEURS/Containerfile.noble"; do
  image=$(sed -n 's/^FROM //p' "$f" | head -n 1)
  echo "test on $image"
  $LANCER_ESSAI --volume "$ICI:/home/essai" --volume "$SORTIE/a:/home/deb" "$image" \
    /home/essai/essai-conteneur.sh "/home/deb/$DEB" | tail -n 1
done
