#!/bin/bash
# Runs one step for one third-party recipe of Zimbra/packages, in a container without network.
#
#   outils/paquets/construire-tiers.sh <image> <recipes> <sources> <repository> <output> info|build thirdparty/<recipe>
#
# <recipes> holds packages/ and zimbra-package-stub/ (our branches, from our mirror); <sources> the
# tarballs the recipe would download, already checked (outils/paquets/source.py); <repository> the packages
# the chain built before, with a Packages index. All three are mounted read-only.
# MOTEUR=container (macOS), podman or docker.
set -euo pipefail
[ $# -eq 7 ] || { sed -n '2,10p' "$0"; exit 2; }
"$(dirname "$0")/../garde-place.sh" "$4" || exit 1  # before anything is created
image="$1"; recettes="$(cd "$2" && pwd)"; sources="$(cd "$3" && pwd)"; mkdir -p "$4" "$5"
depot="$(cd "$4" && pwd)"; sortie="$(cd "$5" && pwd)"; mode="$6"; recette="$7"
outils="$(cd "$(dirname "$0")" && pwd)"
# One suffix for every Debian version, "+zcsng<n>" (docs/fabrication.md, 'Versions'): package.def of our
# branch of packages appends it (patch 0007).
rev="$(cat "$outils/../../sources/revision-zcsng" 2>/dev/null)" || rev=
[[ $rev =~ ^[0-9]+$ ]] || { echo "sources/revision-zcsng: integer expected" >&2; exit 2; }
moteur="${MOTEUR:-podman}"
arch=()
[ "$moteur" = container ] && arch=(--arch amd64)
# Rootless podman: the image's build user (uid 2000, Containerfile.tiers) is the caller on the host.
[ "$moteur" = podman ] && arch=(--userns=keep-id:uid=2000,gid=2000)
exec "$moteur" run --rm "${arch[@]}" --network none --env ZCSNG_PKG_SUFFIX="+zcsng$rev" \
  --mount "type=bind,source=$recettes,target=/w/recettes,readonly" \
  --mount "type=bind,source=$sources,target=/w/sources,readonly" \
  --mount "type=bind,source=$depot,target=/w/depot,readonly" \
  --mount "type=bind,source=$outils,target=/w/outils,readonly" \
  --mount "type=bind,source=$sortie,target=/w/sortie" \
  "$image" bash /w/outils/dans-conteneur.sh "$mode" "$recette"
