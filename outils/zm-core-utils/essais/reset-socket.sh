#!/bin/bash
# Joue reset-socket-conteneur.sh contre la VRAIE MariaDB 11.4 de nos paquets, dans un conteneur jetable :
#   outils/zm-core-utils/essais/reset-socket.sh <répertoire des .deb zimbra-mariadb + -lib 11.4.x> [image]
# Prouve les deux correctifs de zmresetmysqlpassword sur 11.4 (zm-core-utils 0010 ; l'écho de 0012 et 0014 est
# le même mécanisme) : la lecture des comptes en DEUX colonnes (SELECT User, Host), et l'absence de fuite du mot
# de passe par l'écho que le client 11.4 fait de la requête en erreur (seul un détournement de stderr la coupe).
# Les .deb sont montés en lecture seule ; rien n'est posé sur l'hôte. L'image doit porter libaio.so.1t64, python3
# et dpkg (une noble de banc d'essai convient). MOTEUR : container (macOS, par défaut si présent) ou podman.
set -uo pipefail
[ $# -ge 1 ] || { sed -n '2,3p' "$0" | sed 's/^# *//'; exit 2; }
DEBS=$(cd "$1" && pwd)
IMAGE=${2:-zcsng-banc:noble-20261101}
E=$(cd "$(dirname "$0")" && pwd)
ls "$DEBS"/zimbra-mariadb_*.deb      >/dev/null 2>&1 || { echo "pas de zimbra-mariadb_*.deb dans $DEBS"; exit 2; }
ls "$DEBS"/zimbra-mariadb-lib_*.deb  >/dev/null 2>&1 || { echo "pas de zimbra-mariadb-lib_*.deb dans $DEBS"; exit 2; }
MOTEUR=${MOTEUR:-$(command -v container >/dev/null && echo container || echo podman)}
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --user 0 --network none \
    --volume "$DEBS:/debs:ro" --volume "$E:/e:ro" "$IMAGE" bash /e/reset-socket-conteneur.sh
else
  podman run --rm --platform linux/amd64 --user root --network none \
    --volume "$DEBS:/debs:ro" --volume "$E:/e:ro" "$IMAGE" bash /e/reset-socket-conteneur.sh
fi
