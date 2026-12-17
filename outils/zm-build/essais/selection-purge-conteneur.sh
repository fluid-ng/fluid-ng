#!/bin/bash
# Inside a throwaway jammy container, as root (started by outils/zm-build/essais/selection-purge.sh): install.sh's
# purge of the old spell checker (removeUnsupportedPackagesIfInstalled), with empty packages that dpkg installs for
# real.
#   1. today's server: zimbra-spell-components 2.0.24 without httpd nor PHP, and fluid-ng-spell that depends on it. It
#      must stay installed, and not be selected for purge;
#   2. upstream's server: zimbra-spell-components 2.0.23 holds zimbra-httpd and zimbra-php. Everything is purged;
#   3. a package of the list that another installed package still depends on: dpkg refuses the purge, and the
#      package must stay installed, selected to install, with the reason said;
#   4. Zimbra's apr libraries, zimbra-apr-util-lib and zimbra-apr-lib, which hold zimbra-apache-base, and that
#      nothing else needs: the three are purged.
set -uo pipefail
OUT=/w/out
exec > >(tee "$OUT/essai.log") 2>&1
TEE=$!
n_ok=0; n_ko=0
ok() { echo "OK     $*"; n_ok=$((n_ok + 1)); }
ko() { echo "FAIL   $*"; n_ko=$((n_ko + 1)); }

# As install.sh sets them on Ubuntu (Util/utilfunc.sh, getPlatformVars).
PACKAGEEXT=deb; PACKAGEQUERY='dpkg -s'; PACKAGERM='dpkg --purge'
. /w/essai/liste.sh
. /w/essai/fonctions.sh

paquet() { # paquet <name> <version> [<Depends>]: an empty package, installed by dpkg (dependencies checked)
  local d; d=$(mktemp -d)
  mkdir "$d/DEBIAN"
  { printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: test <test@example.invalid>\n' "$1" "$2"
    [ -z "${3:-}" ] || printf 'Depends: %s\n' "$3"
    printf 'Description: stand-in for the test\n'; } > "$d/DEBIAN/control"
  dpkg-deb --build "$d" "/tmp/$1.deb" > /dev/null && rm -rf "$d"
  dpkg -i "/tmp/$1.deb" >> "$OUT/dpkg.log" 2>&1 || ko "stand-in $1 $2: $(tail -n 2 "$OUT/dpkg.log")"
}
etat() { dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | tr -d ' '; }
# Installed packages that dpkg has selected for removal: a purge it refused leaves this.
a_retirer() { dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1 ~ /^[pr]i/ { print $2 }' | paste -sd' ' -; }

echo "--- 1. zimbra-spell-components 2.0.24, without httpd nor PHP, and fluid-ng-spell that depends on it"
paquet zimbra-httpd 2.4.62-1zimbra8.7b1.22.04
paquet zimbra-php 8.3.36-1zimbra8.7b1.22.04
paquet zimbra-spell-components 2.0.24-1zimbra8.8b1.22.04+zcsng1
paquet fluid-ng-spell 0.1.0-zcsng4 'zimbra-spell-components (>= 2.0.24)'
paquet zimbra-spell 10.1.21.GA.6.UBUNTU22.64+zcsng1 'zimbra-spell-components, zimbra-httpd, zimbra-php'
removeUnsupportedPackagesIfInstalled > "$OUT/cas1.txt" 2>&1
for p in zimbra-spell zimbra-httpd zimbra-php; do
  [ -z "$(etat $p)" ] || [ "$(etat $p)" = un ] || [ "$(etat $p)" = pn ] && ok "$p purged" || ko "$p: state $(etat $p)"
done
[ "$(etat zimbra-spell-components)" = ii ] && ok "zimbra-spell-components kept, in ii" \
  || ko "zimbra-spell-components: state $(etat zimbra-spell-components), expected ii"
[ "$(etat fluid-ng-spell)" = ii ] && ok "fluid-ng-spell in ii" || ko "fluid-ng-spell: state $(etat fluid-ng-spell)"
r=$(a_retirer); [ -z "$r" ] && ok "no installed package marked for removal" || ko "marked for removal: $r"
grep -q 'zimbra-spell-components FOUND, kept' "$OUT/cas1.txt" && ok "install.sh says so: kept" \
  || ko "no \"kept\" line: $(grep -A3 'Remove zimbra-spell-components' "$OUT/cas1.txt" | tr '\n' ' ')"

echo "--- 2. upstream's zimbra-spell-components 2.0.23, which holds httpd and PHP"
dpkg --purge fluid-ng-spell zimbra-spell-components >> "$OUT/dpkg.log" 2>&1
paquet zimbra-httpd 2.4.62-1zimbra8.7b1.22.04
paquet zimbra-php 8.3.36-1zimbra8.7b1.22.04
paquet zimbra-spell-components 2.0.23-1zimbra8.8b1.22.04 'zimbra-httpd, zimbra-php'
paquet zimbra-spell 10.1.21.GA.6.UBUNTU22.64+zcsng1 'zimbra-spell-components, zimbra-httpd, zimbra-php'
removeUnsupportedPackagesIfInstalled > "$OUT/cas2.txt" 2>&1
for p in zimbra-spell zimbra-spell-components zimbra-httpd zimbra-php; do
  [ -z "$(etat $p)" ] || [ "$(etat $p)" = un ] || [ "$(etat $p)" = pn ] && ok "$p purged" || ko "$p: state $(etat $p)"
done
r=$(a_retirer); [ -z "$r" ] && ok "no installed package marked for removal" || ko "marked for removal: $r"

echo "--- 3. zimbra-apache-base, which another installed package still depends on: dpkg refuses its purge"
paquet zimbra-apache-base 1.0.0-1zimbra8.7b1.22.04
paquet zimbra-tiers-essai 1.0 'zimbra-apache-base'
removeUnsupportedPackagesIfInstalled > "$OUT/cas3.txt" 2>&1
[ "$(etat zimbra-apache-base)" = ii ] && ok "zimbra-apache-base kept, in ii" \
  || ko "zimbra-apache-base: state $(etat zimbra-apache-base), expected ii"
r=$(a_retirer); [ -z "$r" ] && ok "no installed package marked for removal" || ko "marked for removal: $r"
grep -q 'kept: dpkg refused to purge it' "$OUT/cas3.txt" && ok "install.sh says so: kept, purge refused" \
  || ko "no \"kept\" line: $(grep -A3 'Remove zimbra-apache-base' "$OUT/cas3.txt" | tr '\n' ' ')"
grep -q 'zimbra-tiers-essai depends on zimbra-apache-base' "$OUT/cas3.txt" && ok "install.sh says what holds it" \
  || ko "the dependent is not named: $(grep -A4 'Remove zimbra-apache-base' "$OUT/cas3.txt" | tr '\n' ' ')"

echo "--- 4. Zimbra's apr libraries, which hold zimbra-apache-base, and that nothing else needs"
dpkg --purge zimbra-tiers-essai zimbra-apache-base >> "$OUT/dpkg.log" 2>&1
paquet zimbra-apache-base 1.0.0-1zimbra8.7b1.22.04
paquet zimbra-apr-lib 1.5.2-1zimbra8.7b1.22.04 'zimbra-apache-base'
paquet zimbra-apr-util-lib 1.6.1-1zimbra8.7b3.22.04 'zimbra-apr-lib (>= 1.5.2-1zimbra8.7b1), zimbra-apache-base'
removeUnsupportedPackagesIfInstalled > "$OUT/cas4.txt" 2>&1
for p in zimbra-apr-util-lib zimbra-apr-lib zimbra-apache-base; do
  [ -z "$(etat $p)" ] || [ "$(etat $p)" = un ] || [ "$(etat $p)" = pn ] && ok "$p purged" || ko "$p: state $(etat $p)"
done
r=$(a_retirer); [ -z "$r" ] && ok "no installed package marked for removal" || ko "marked for removal: $r"

echo "=== selection-purge: $n_ok OK, $n_ko FAIL ==="
rc=0; [ "$n_ko" = 0 ] && echo "RESULT: pass" || { echo "RESULT: fail"; rc=1; }
# The container stops with this shell: the tee must have written everything first.
exec >&- 2>&-
wait "$TEE" 2>/dev/null
exit "$rc"
