#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# Tests of fluid-ng-installer's upgrade (docs/installeur.md, 'Upgrading an installation'):
#   installeur/essais/mise-a-jour.sh <travail>
# In a throwaway jammy container, as root, against a fake Zimbra and fake packages that dpkg installs for real:
# prepare-upgrade, upgrade and reopen, their refusals, their failures and their states. nftables is real; the
# container takes it, with iproute2, from the jammy release pocket only (frozen since 2022). Then, without network, in
# a noble container and in a jammy one: two binaries of one source, one kept above our repository (meme-source), and
# install.sh watched: a failure line of zmsetup, a hang, the bound, what is checked after it (install-sh); the systemd
# units in failure read before and after an upgrade and a migration of MariaDB (releve-essai).
# MOTEUR: container (macOS) or podman; IMAGE_JAMMY, IMAGE_NOBLE: the build images.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,10p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); I=$(cd "$E/.." && pwd); RACINE=$(cd "$I/.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE_JAMMY=${IMAGE_JAMMY:-zcsng-build:jammy-amd64}
IMAGE_NOBLE=${IMAGE_NOBLE:-zcsng-build:noble-amd64}
# The gateway's reading of our table, firewall_closes_7073, has its reference in its package, in this repository. The
# fake gateway of the container test carries a copy of it, whole; the installer's nft_drops_7073 its awk program,
# indented otherwise. Both are compared to it before anything runs, and the least difference stops the tests.
G=$(cd "$I/.." && pwd)/paquets/fluid-ng-gateway/racine/usr/sbin/fluid-ng-gateway-config
fonction() { sed -n '/^'"$2"'() {$/,/^}$/p' "$1"; }
# The awk program alone, without indentation, nor the call around it (its variable, its input).
programme() {
  fonction "$1" "$2" | sed -n '/awk -v port=/,/END { exit found/p' \
    | sed -e 's/^[[:space:]]*//' -e '1s/^awk -v port="[^"]*" .$//' -e '$s/. <<<.*$//'
}
for f in "$G" "$E/mise-a-jour-conteneur.sh" "$I/fluid-ng-installer"; do
  [ -f "$f" ] || { echo "ÉCHEC copies de firewall_closes_7073 : $f absent"; exit 1; }
done
if [ -z "$(fonction "$G" firewall_closes_7073)" ] \
  || ! cmp -s <(fonction "$G" firewall_closes_7073) <(fonction "$E/mise-a-jour-conteneur.sh" firewall_closes_7073); then
  echo "ÉCHEC firewall_closes_7073 : la copie de mise-a-jour-conteneur.sh n'est plus celle de $G"; exit 1
fi
if [ "$(programme "$G" firewall_closes_7073 | wc -l)" -lt 10 ] \
  || ! cmp -s <(programme "$G" firewall_closes_7073) <(programme "$I/fluid-ng-installer" nft_drops_7073); then
  echo "ÉCHEC nft_drops_7073 : son programme awk n'est plus celui de firewall_closes_7073 ($G)"; exit 1
fi
echo "ok    copies de firewall_closes_7073 : celle de l'essai et le programme de nft_drops_7073 conformes à $G"
# The keywords of the answers file and the state of an update, in English, apt's timers across the screens' commands
# and configure's generation: bash only, before the containers.
for e in mots-cles-essai.sh etat-anglais-essai.sh minuteries-essai.sh configure-gen-essai.sh messages-anglais-essai.sh services-essai.sh origip-essai.sh proxy-essai.sh filtre-relance-essai.sh releve-comptes-essai.sh comptes-filtre-essai.sh reprise-archive-essai.sh; do
  bash "$E/$e" > "$W/$e.log" 2>&1; r=$?
  tail -n 1 "$W/$e.log"
  [ $r = 0 ] || { grep -E '^(FAIL|ÉCHEC)' "$W/$e.log"; echo "ÉCHEC $e (le journal : $W/$e.log)"; exit 1; }
done
T=$(mktemp -d "$W/maj.XXXX")
if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta -u root --cap-add CAP_NET_ADMIN \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE_JAMMY" /w/installeur/essais/mise-a-jour-conteneur.sh
else
  podman run --rm --user root --cap-add NET_ADMIN \
    --volume "$I:/w/installeur:ro" --volume "$T:/w/out" "$IMAGE_JAMMY" /w/installeur/essais/mise-a-jour-conteneur.sh
fi
rc=$?
echo "journaux : $T"
for image in "$IMAGE_NOBLE" "$IMAGE_JAMMY"; do
  t=$(mktemp -d "$W/meme-source.XXXX")
  if [ "$MOTEUR" = container ]; then
    container run --rm --arch amd64 --rosetta --network none -u root \
      --volume "$I:/w/installeur:ro" --volume "$t:/w/out" "$image" /w/installeur/essais/meme-source-conteneur.sh
  else
    podman run --rm --user root --network none \
      --volume "$I:/w/installeur:ro" --volume "$t:/w/out" "$image" /w/installeur/essais/meme-source-conteneur.sh
  fi
  r=$?; [ $r = 0 ] || rc=$r
  echo "journaux : $t"
  t=$(mktemp -d "$W/install-sh.XXXX")
  if [ "$MOTEUR" = container ]; then
    container run --rm --arch amd64 --rosetta --network none -u root \
      --volume "$I:/w/installeur:ro" --volume "$t:/w/out" "$image" /w/installeur/essais/install-sh-conteneur.sh
  else
    podman run --rm --user root --network none \
      --volume "$I:/w/installeur:ro" --volume "$t:/w/out" "$image" /w/installeur/essais/install-sh-conteneur.sh
  fi
  r=$?; [ $r = 0 ] || rc=$r
  echo "journaux : $t"
  # The installer and the MariaDB migration's functions, read only, where releve-essai.sh finds them.
  if [ "$MOTEUR" = container ]; then
    container run --rm --arch amd64 --rosetta --network none -u root --volume "$I:/w/zcs-ng/installeur:ro" \
      --volume "$RACINE/outils/mariadb:/w/zcs-ng/outils/mariadb:ro" "$image" bash /w/zcs-ng/installeur/essais/releve-essai.sh
  else
    podman run --rm --user root --network none --volume "$I:/w/zcs-ng/installeur:ro" \
      --volume "$RACINE/outils/mariadb:/w/zcs-ng/outils/mariadb:ro" "$image" bash /w/zcs-ng/installeur/essais/releve-essai.sh
  fi
  r=$?; [ $r = 0 ] || rc=$r
  # The keys of the apt repository (APT_KEY, the key the archive delivers): the installer, our key and the test key, and
  # Zimbra's own key, read only, where cle-essai.sh finds them.
  if [ "$MOTEUR" = container ]; then
    container run --rm --arch amd64 --rosetta --network none -u root --volume "$I:/w/zcs-ng/installeur:ro" \
      --volume "$RACINE/outils/depot:/w/zcs-ng/outils/depot:ro" --volume "$RACINE/outils/miroir:/w/zcs-ng/outils/miroir:ro" \
      "$image" bash /w/zcs-ng/installeur/essais/cle-essai.sh
  else
    podman run --rm --user root --network none --volume "$I:/w/zcs-ng/installeur:ro" \
      --volume "$RACINE/outils/depot:/w/zcs-ng/outils/depot:ro" --volume "$RACINE/outils/miroir:/w/zcs-ng/outils/miroir:ro" \
      "$image" bash /w/zcs-ng/installeur/essais/cle-essai.sh
  fi
  r=$?; [ $r = 0 ] || rc=$r
done
exit $rc
