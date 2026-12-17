#!/bin/bash
# Essay of packages 0128: zimbra-cluebringer does not ship webui/ (its iteration is 1zimbra8.7b3).
# The install step of the recipe (debian/rules, override_dh_auto_install) is run for real on the pinned source tarball,
# in a scratch directory, with a stand-in of dh_listpackages: what lands in debian/<package>/OZCS is read.
#   outils/paquets/essais/cluebringer-sans-webui.sh <packages git tree> <zimbra-cluebringer source .tar.xz> [revision, default HEAD]
# Needs make and tar (the build container has them). Red on the series without 0128 (HEAD~1), green with it.
set -u
Z=$(cd "${1:?packages tree}" && pwd); SRC=$(cd "$(dirname "${2:?source tar.xz}")" && pwd)/$(basename "$2"); REV=${3:-HEAD}
R=thirdparty/cluebringer/zimbra-cluebringer
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
tar -xJf "$SRC" -C "$T" || { echo "ÉCHEC: source illisible"; exit 1; }
S=$(ls -d "$T"/zimbra-cluebringer* | head -n 1)
rm -rf "$S/debian" "$S/rpm"; mkdir -p "$S/debian" "$T/bin"
git -C "$Z" show "$REV:$R/debian/rules" > "$S/debian/rules" || { echo "ÉCHEC: debian/rules absent de $REV"; exit 1; }
printf '#!/bin/sh\necho zimbra-cluebringer\n' > "$T/bin/dh_listpackages"; chmod 755 "$T/bin/dh_listpackages"
( cd "$S" && PATH="$T/bin:$PATH" make -s -f debian/rules override_dh_auto_install ) > "$T/make.log" 2>&1 || { echo "ÉCHEC: debian/rules en erreur"; tail -5 "$T/make.log"; exit 1; }
P="$S/debian/zimbra-cluebringer"
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
t "OZCS has no webui/" '[ ! -e "$P/OZCS/webui" ]'
t "OZCS keeps contrib, docs and database" '[ -d "$P/OZCS/contrib" ] && [ -d "$P/OZCS/docs" ] && [ -d "$P/OZCS/database" ]'
t "the daemon, its tool and its libraries are there (cbpolicyd, cbpadmin, cbp, awitpt)" \
  '[ -f "$P/OZCB/cbpolicyd" ] && [ -f "$P/OZCB/cbpadmin" ] && [ -d "$P/OZCL/policyd-2.1/cbp" ] && [ -d "$P/OZCL/policyd-2.1/awitpt" ]'
t "the quota module and the schema it needs are still shipped" '[ -f "$P/OZCL/policyd-2.1/cbp/modules/Quotas.pm" ] && [ -f "$P/OZCS/database/quotas.tsql" ]'
t "the spec (RPM) does not copy webui either" '[ "$(git -C "$Z" show "$REV:$R/rpm/SPECS/cluebringer.spec" | grep -c "cp -r webui")" = 0 ]'
top=$(git -C "$Z" show "$REV:$R/debian/changelog" | head -n 1)
t "the changelog's first entry carries the new iteration (1zimbra8.7b3), not the old one" '[ "${top#*1zimbra8.7b3ZAPPEND}" != "$top" ]'
t "the spec's Release carries it too" 'git -C "$Z" show "$REV:$R/rpm/SPECS/cluebringer.spec" | grep -q "^Release: *1zimbra8.7b3ZAPPEND"'
t "the pinned source name of the Makefile is unchanged (1zimbra8.7b2.22.04)" 'git -C "$Z" show "$REV:thirdparty/cluebringer/Makefile" | grep -q "1zimbra8.7b2.22.04.tar.xz"'
echo "cluebringer-sans-webui : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
