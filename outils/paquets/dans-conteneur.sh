#!/bin/bash
# Runs inside the build container, without network.
#   dans-conteneur.sh info  thirdparty/<recette>   what the recipe expects (zname, pvers, source file)
#   dans-conteneur.sh build thirdparty/<recette>   builds it into /w/sortie
# /w/recettes holds packages/ and zimbra-package-stub/ (read-only), /w/sources the tarballs (read-only),
# /w/depot the packages the chain already built (read-only; a Packages index at its root).
set -euo pipefail
mode="$1"; recette="$2"
cp -a /w/recettes /tmp/w
cd "/tmp/w/packages/$recette"
info="$(make -s -f Makefile -f /w/outils/imprimer.mk imprimer 2>/dev/null | grep -E '^(psrc_file|psrc_extra|platform_dir|pvers|zname|makefiles)=' || true)"
if [ "$mode" = info ]; then
  echo "$info"
  echo "platform=$(sh /tmp/w/zimbra-package-stub/bin/get_plat_tag.sh)"
  exit 0
fi
# Every package of the chain carries the suffix (construire-tiers.sh, from sources/revision-zcsng).
[[ ${ZCSNG_PKG_SUFFIX:-} =~ ^\+zcsng[0-9]+$ ]] || { echo "ZCSNG_PKG_SUFFIX absent ou invalide : +zcsng<n> attendu" >&2; exit 2; }
eval "$(sed -E 's/^([a-z_]+)=(.*)$/\1="\2"/' <<<"$info")"
echo "recette $recette : ${zname:-?} ${pvers:-?}, plateforme $(sh /tmp/w/zimbra-package-stub/bin/get_plat_tag.sh)"
if [ -n "${psrc_file:-}" ]; then
  mkdir -p "$(dirname "$psrc_file")"
  src="/w/sources/$(basename "$psrc_file")"
  [ -f "$src" ] || { echo "source absente : $(basename "$psrc_file")" >&2; exit 2; }
  cp "$src" "$psrc_file"
  sha256sum "$psrc_file"
fi
# Second sources a recipe declares (psrc_extra, our patches of Zimbra/packages): same rule.
for extra in ${psrc_extra:-}; do
  mkdir -p "$(dirname "$extra")"
  [ -f "/w/sources/$(basename "$extra")" ] || { echo "source absente : $(basename "$extra")" >&2; exit 2; }
  cp "/w/sources/$(basename "$extra")" "$extra"
  sha256sum "$extra"
done
# zimbra-* build dependencies come from what the chain built before, nothing else.
deps="$(sed -n '/^Build-Depends/,/^[A-Z][a-zA-Z-]*:/p' zimbra-*/debian/control 2>/dev/null | grep -o 'zimbra-[a-z0-9.+-]*' | sort -u | tr '\n' ' ' || true)"
if [ -s /w/depot/Packages ]; then
  echo "deb [trusted=yes] file:/w/depot ./" | sudo tee /etc/apt/sources.list.d/chaine.list >/dev/null
  sudo rm -f /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources
  sudo apt-get -q update -o Dir::Etc::sourceparts=/etc/apt/sources.list.d >/dev/null 2>&1 || true
fi
if [ -n "$deps" ]; then
  echo "dépendances de construction : $deps"
  sudo apt-get -q -y --no-install-recommends install $deps > /w/sortie/dependances.log 2>&1 \
    || { tail -15 /w/sortie/dependances.log; exit 3; }
fi
make build > /w/sortie/construction.log 2>&1 || { tail -40 /w/sortie/construction.log; exit 1; }
cd "${platform_dir:-.}"
find . -maxdepth 2 \( -name '*.deb' -o -name '*.dsc' -o -name '*.changes' -o -name '*.buildinfo' -o -name '*.debian.tar.*' -o -name '*.orig.tar.*' \) -exec cp {} /w/sortie/ \;
cd /w/sortie && sha256sum ./*.deb
