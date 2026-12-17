#!/bin/bash
# Essays of fluid-ng-installer's OnlyOffice path (docs/installeur.md, 'OnlyOffice: two packages' and « La machine office »):
#   installeur/essais/office.sh <travail>
# On the host: the key the installer writes on the office machine is outils/depot/zcs-ng-apt.asc as it is. Then, in a
# throwaway jammy container, as root: ROLE=office (check, install, configure, status, upgrade and their refusals) against
# fake packages that dpkg installs for real from a file repository; then OFFICE=local and distant on a fake mail server.
# nftables is real; the container takes it, with iproute2, from the jammy release pocket only (frozen since 2022).
# MOTEUR: container (macOS) or podman; IMAGE_JAMMY: the build image.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,8p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); I=$(cd "$E/.." && pwd); R=$(cd "$I/.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-zcsng-build:jammy-amd64}
rc=0
# The block of office_apt_key, between the key's own markers.
if sed -n '/^office_apt_key() {/,/^}/p' "$I/fluid-ng-installer" | sed -n '/^-----BEGIN PGP/,/^-----END PGP/p' \
     | cmp -s - "$R/outils/depot/zcs-ng-apt.asc"; then
  echo "ok    clé du dépôt dans l'installeur : outils/depot/zcs-ng-apt.asc telle quelle"
else
  echo "ÉCHEC clé du dépôt dans l'installeur : différente de outils/depot/zcs-ng-apt.asc"; rc=1
fi
T=$(mktemp -d "$W/office.XXXX")
# 6 GB: the office machine's check asks for 4 GiB, and the mail server's alert on memory is computed from it.
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta -u root --cap-add CAP_NET_ADMIN --memory 6G \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE_JAMMY" /w/installeur/essais/office-conteneur.sh
else
  podman run --rm --user root --cap-add NET_ADMIN --memory 6g \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE_JAMMY" /w/installeur/essais/office-conteneur.sh
fi
r=$?; [ $r = 0 ] || rc=$r
echo "journaux : $T"
exit $rc
