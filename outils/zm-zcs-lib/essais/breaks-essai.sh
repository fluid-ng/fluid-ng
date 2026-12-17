#!/bin/bash
# Essay for zm-zcs-lib 0002: zimbra-mbox-store-libs Breaks a zimbra-common-core-jar older than the one of its own build.
#
# Runs as root in a throw-away container (the build image of the series), apt offline: only local .deb files.
#   breaks-essai.sh <libs.deb> <version of zimbra-common-core-jar of the same build> <older version>
# The two zimbra-common-core-jar of the essay are empty packages with these versions (what apt checks is the
# version, not the content); zimbra-store-components is an empty package too.
#
# Expected with the 0002 package: the libraries alone on the older core jar are refused by apt --no-remove,
# libraries and the new core jar in one transaction are accepted, the new core jar first then the libraries
# are accepted. Expected failure (red) with a libraries package without the Breaks (9211): the first case succeeds.
set -u
LIBS=$1 NEW=$2 OLD=$3
[ -f "$LIBS" ] || { echo "arrêt : $LIBS absent"; exit 2; }
T=$(mktemp -d); cd "$T" || exit 2
fails=0
ok() { echo "ok   $1"; }
ko() { echo "ECHEC $1"; fails=$((fails + 1)); }

mk() { # name version
    mkdir -p "p-$1-$2/DEBIAN"
    printf 'Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: zcs-ng <zcs-ng@localhost>\nDescription: empty package for the essay\n' "$1" "$2" > "p-$1-$2/DEBIAN/control"
    dpkg-deb -b -Zgzip "p-$1-$2" "$1_$2_amd64.deb" > /dev/null
}
mk zimbra-store-components 1.0
mk zimbra-common-core-jar "$OLD"
mk zimbra-common-core-jar "$NEW"
OLDD=$PWD/zimbra-common-core-jar_${OLD}_amd64.deb NEWD=$PWD/zimbra-common-core-jar_${NEW}_amd64.deb
LIBSD=$(readlink -f "$LIBS")

echo "Breaks lu dans le paquet : $(dpkg-deb -f "$LIBSD" Breaks)"
reset() { dpkg -r zimbra-mbox-store-libs zimbra-common-core-jar > /dev/null 2>&1; dpkg -i "$OLDD" > /dev/null 2>&1 || ko "préparation : core-jar $OLD"; }
dpkg -i ./zimbra-store-components_1.0_amd64.deb > /dev/null 2>&1 || ko "préparation : zimbra-store-components"
reset

# 1. The libraries alone, the older core jar installed: refused, and nothing removed.
out=$(apt-get install --no-remove -y --allow-downgrades "$LIBSD" 2>&1); rc=$?
if [ $rc -ne 0 ] && ! dpkg -s zimbra-mbox-store-libs 2> /dev/null | grep -q '^Status: install ok installed'; then
    ok "1. bibliothèques seules sur le core-jar $OLD : refusées par apt --no-remove (code $rc)"
else
    ko "1. bibliothèques seules sur le core-jar $OLD : apt a installé (code $rc) ; sortie : $(echo "$out" | tail -3 | tr '\n' '|')"
fi
echo "$out" | grep -iE 'break|zimbra-common-core-jar' | head -4 | sed 's/^/     apt : /'
[ "$(dpkg -s zimbra-common-core-jar | sed -n 's/^Version: //p')" = "$OLD" ] && ok "1b. le core-jar installé est resté en $OLD" || ko "1b. le core-jar installé n'est plus en $OLD"

# 2. The libraries and the new core jar in one transaction: accepted.
reset
out=$(apt-get install --no-remove -y "$LIBSD" "$NEWD" 2>&1); rc=$?
v=$(dpkg -s zimbra-common-core-jar | sed -n 's/^Version: //p')
if [ $rc -eq 0 ] && [ "$v" = "$NEW" ] && dpkg -s zimbra-mbox-store-libs | grep -q '^Status: install ok installed'; then
    ok "2. bibliothèques et core-jar $NEW dans une transaction : acceptées"
else
    ko "2. bibliothèques et core-jar $NEW dans une transaction : code $rc, core-jar $v ; sortie : $(echo "$out" | tail -3 | tr '\n' '|')"
fi

# 3. The new core jar first, then the libraries: accepted.
reset; dpkg -r zimbra-common-core-jar > /dev/null 2>&1; dpkg -i "$NEWD" > /dev/null 2>&1
out=$(apt-get install --no-remove -y "$LIBSD" 2>&1); rc=$?
[ $rc -eq 0 ] && ok "3. core-jar $NEW d'abord, puis les bibliothèques : acceptées" || ko "3. code $rc ; sortie : $(echo "$out" | tail -3 | tr '\n' '|')"

echo "$fails échec(s)"
exit $((fails > 0))
