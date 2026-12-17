#!/bin/bash
# Dummy packages for the repository essays, built in a build image with its dpkg-deb (zstd on Ubuntu), into /w/out:
#   <suite>/bon/       what may be published
#   <suite>/v2/        a second revision (+zcsng2)
#   <suite>/autre/     the same version as bon/ with other bytes: must be refused
#   <suite>/mauvais/   one per rule of depot.py: name, missing revision, epoch, other Ubuntu release, architecture
set -euo pipefail
O=/w/out
deb() { # deb <dir> <name> <version> <arch> <content>
  local d; d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/opt/zimbra/essai"
  echo "$5" > "$d/opt/zimbra/essai/$2"
  printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: essai <essai@localhost>\nDescription: paquet factice\n essai du dépôt fluid-ng\n' \
    "$2" "$3" "$4" > "$d/DEBIAN/control"
  mkdir -p "$O/$1"
  dpkg-deb --root-owner-group -b "$d" "$O/$1/${2}_${3}_$4.deb" > /dev/null
}
for s in 22:jammy 24:noble; do
  n=${s%%:*}; suite=${s##*:}; o=$([ "$n" = 22 ] && echo 24 || echo 22)
  deb "$suite/bon" zimbra-essai "1.0-1.u$n+zcsng1" amd64 "un"
  deb "$suite/bon" fluid-ng-essai-tout "1.0-zcsng1" all "tout"
  deb "$suite/v2" zimbra-essai "1.0-1.u$n+zcsng2" amd64 "deux"
  deb "$suite/autre" zimbra-essai "1.0-1.u$n+zcsng1" amd64 "autre contenu"
  deb "$suite/mauvais/nom" autre-paquet "1.0-zcsng1" amd64 "x"
  deb "$suite/mauvais/revision" zimbra-essai "1.0-1.u$n" amd64 "x"
  deb "$suite/mauvais/epoque" zimbra-essai "1:1.0-1.u$n+zcsng1" amd64 "x"
  deb "$suite/mauvais/serie" zimbra-essai "1.0-1.u$o+zcsng1" amd64 "x"
  deb "$suite/mauvais/arch" zimbra-essai "1.0-1.u$n+zcsng1" i386 "x"
done
ar t "$O/jammy/bon/zimbra-essai_1.0-1.u22+zcsng1_amd64.deb" | tr '\n' ' '; echo
find "$O" -name '*.deb' | wc -l
