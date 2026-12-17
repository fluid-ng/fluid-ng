#!/bin/bash
# Runs reset-socket-conteneur.sh against the REAL MariaDB 11.4 of our packages, in a throwaway container:
#   outils/zm-core-utils/essais/reset-socket.sh <directory of the zimbra-mariadb + -lib 11.4.x .deb files> [image]
# Proves the two zmresetmysqlpassword fixes on 11.4 (zm-core-utils 0010; the echo of 0012 and 0014 is
# the same mechanism): reading the accounts in TWO columns (SELECT User, Host), and no password leak
# through the echo the 11.4 client makes of the failing query (only a stderr redirection cuts it).
# The .deb files are mounted read-only; nothing is laid down on the host. The image must carry libaio.so.1t64, python3
# and dpkg (a test bench noble image will do). MOTEUR: container (macOS, by default when present) or podman.
set -uo pipefail
[ $# -ge 1 ] || { sed -n '2,3p' "$0" | sed 's/^# *//'; exit 2; }
DEBS=$(cd "$1" && pwd)
IMAGE=${2:-zcsng-banc:noble-20261101}
E=$(cd "$(dirname "$0")" && pwd)
ls "$DEBS"/zimbra-mariadb_*.deb      >/dev/null 2>&1 || { echo "no zimbra-mariadb_*.deb in $DEBS"; exit 2; }
ls "$DEBS"/zimbra-mariadb-lib_*.deb  >/dev/null 2>&1 || { echo "no zimbra-mariadb-lib_*.deb in $DEBS"; exit 2; }
MOTEUR=${MOTEUR:-$(command -v container >/dev/null && echo container || echo podman)}
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --user 0 --network none \
    --volume "$DEBS:/debs:ro" --volume "$E:/e:ro" "$IMAGE" bash /e/reset-socket-conteneur.sh
else
  podman run --rm --platform linux/amd64 --user root --network none \
    --volume "$DEBS:/debs:ro" --volume "$E:/e:ro" "$IMAGE" bash /e/reset-socket-conteneur.sh
fi
