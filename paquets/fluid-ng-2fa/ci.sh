#!/bin/bash
# Ce que le CI de fluid-ng-2fa doit passer, dans l'ordre : veille de l'amont, deux constructions
# identiques, vérificateur, puis essai du paquet sur chaque Ubuntu suivie.
#
# Usage : paquets/fluid-ng-2fa/ci.sh <clone maldua> <jars : archive zcs .tgz ou répertoire> <répertoire de sortie>
# LANCER remplace la commande de conteneur (par défaut, conteneur Apple sous Rosetta).
# HORS_LIGNE=1 saute la veille, seule étape en ligne.
set -euo pipefail
CLONE=$(cd "${1:?usage : ci.sh <clone maldua> <jars> <sortie>}" && pwd)
JARS=${2:?usage : ci.sh <clone maldua> <jars> <sortie>}
SORTIE=${3:?usage : ci.sh <clone maldua> <jars> <sortie>}
ICI=$(cd "$(dirname "$0")" && pwd)
CONTENEURS=$ICI/../../outils/conteneur
LANCER_ESSAI=${LANCER_ESSAI:-container run --rm --user 0:0 --arch amd64 --rosetta --memory 2g}

# Veille : un tag plus récent que celui de source.json chez Maldua, ou le nôtre déplacé. Le jar ne
# lie aucune dépendance : le classpath est celui de zimbra 10.1.21, présent sur le serveur.
if [ "${HORS_LIGNE:-0}" != 1 ]; then
  depot=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["depot"])' "$ICI/source.json")
  tag=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["tag"])' "$ICI/source.json")
  objet=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["objet_tag"])' "$ICI/source.json")
  distants=$(GIT_TERMINAL_PROMPT=0 git ls-remote --tags "$depot.git" 'v*')
  if ! grep -qxF "$objet"$'\t'"refs/tags/$tag" <<<"$distants"; then
    echo "veille : le tag $tag de l'amont ne vise plus $objet" >&2
    exit 1
  fi
  dernier=$(sed -n 's#.*refs/tags/\(v[0-9.]*\)$#\1#p' <<<"$distants" | sort -V | tail -n 1)
  [ "$dernier" = "$tag" ] && echo "veille : $tag est le dernier tag" || echo "veille : AVERTISSEMENT, $dernier publié chez l'amont (nous : $tag)"
fi

mkdir -p "$SORTIE/a" "$SORTIE/b"
python3 -I "$ICI/construire.py" "$CLONE" "$JARS" "$SORTIE/a" >/dev/null
python3 -I "$ICI/construire.py" "$CLONE" "$JARS" "$SORTIE/b" >/dev/null
DEB=$(basename "$SORTIE"/a/*.deb)
cmp "$SORTIE/a/$DEB" "$SORTIE/b/$DEB"
echo "reproductible : $DEB"
python3 -I "$ICI/verifier.py" "$SORTIE/a/$DEB" | tail -n 1
# Le paquet vide de transition zcs-ng-2fa : mêmes octets deux fois, Pre-Depends exact, aucun script.
python3 -I "$ICI/../../outils/paquets/essais/vide.py" "$ICI" | tail -n 1
# Le nom d'avant ne revient pas dans ce module, hors de la liste (essais/nom.py).
python3 -I "$ICI/../../essais/nom.py" --racine "$ICI/../.." --limite "paquets/fluid-ng-2fa/*"

# Mêmes images, épinglées par digest, que la construction de Zimbra.
for f in "$CONTENEURS/Containerfile" "$CONTENEURS/Containerfile.noble"; do
  image=$(sed -n 's/^FROM //p' "$f" | head -n 1)
  echo "essai sur $image"
  $LANCER_ESSAI --volume "$ICI:/home/essai" --volume "$SORTIE/a:/home/deb" "$image" \
    /home/essai/essai-conteneur.sh "/home/deb/$DEB" | tail -n 1
done
