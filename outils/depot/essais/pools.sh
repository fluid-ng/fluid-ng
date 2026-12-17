#!/bin/bash
# Fake pools of the third-party chain, for assembler.py, built with the image's dpkg-deb, into /w/out:
#   a/   zimbra-openssl (+zcsng${N}), its -dbg, zimbra-libessai, one without suffix, one of the other release
#   b/   zimbra-libessai again, same bytes (a duplicate), zimbra-jetty (ends with PKG_OS_TAG)
#   c/   zimbra-openssl, same name and version as in a/, other bytes (a conflict)
#   m/   modules: fluid-ng-exclu (left out on demand, --exclure) and fluid-ng-essai-module
set -euo pipefail
O=/w/out
: "${N:?N = sources/revision-zcsng, given by assembler.sh}"
deb() { # deb <dir> <name> <version> <content>
  local d; d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/opt/zimbra/common"
  echo "$4" > "$d/opt/zimbra/common/$2"
  printf 'Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: essai <essai@localhost>\nDescription: dummy chain package\n' \
    "$2" "$3" > "$d/DEBIAN/control"
  mkdir -p "$O/$1"
  SOURCE_DATE_EPOCH=1794096000 dpkg-deb --root-owner-group -b "$d" "$O/$1/${2}_${3}_amd64.deb" > /dev/null
}
deb a zimbra-openssl "3.5.1-1zimbra8.8b1.22.04+zcsng${N}" "openssl"
deb a zimbra-openssl-dbg "3.5.1-1zimbra8.8b1.22.04+zcsng${N}" "symboles"
deb a zimbra-libessai "1.0-1zimbra8.7b1.22.04+zcsng${N}" "lib"
deb a zimbra-sans-suffixe "1.0-1zimbra8.7b1.22.04" "x"
deb a zimbra-autre-serie "1.0-1zimbra8.7b1.24.04+zcsng${N}" "x"
mkdir -p "$O/b"; cp "$O/a/zimbra-libessai_1.0-1zimbra8.7b1.22.04+zcsng${N}_amd64.deb" "$O/b/"
deb b zimbra-jetty-distribution "9.4.57.v20241219-2.u22+zcsng${N}" "jetty"
deb c zimbra-openssl "3.5.1-1zimbra8.8b1.22.04+zcsng${N}" "openssl, autres octets"
deb m fluid-ng-exclu "1.0-zcsng1" "factice"
deb m fluid-ng-essai-module "1.0-zcsng1" "module"
find "$O" -name '*.deb' | wc -l
