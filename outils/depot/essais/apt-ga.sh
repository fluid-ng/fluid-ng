#!/bin/bash
# essais/apt.py, points 7, 8 and 9, with the pin of the installed GA (docs/installeur.md, 'GA packages'): a
# package of the GA installed, our repository (in files, pinned at 1001) offering it and the next GA. In a throwaway
# jammy container, as root, without network; /w is the fluid-ng tree:
#   container run --rm --arch amd64 --rosetta --network none -u 0 -v "$PWD:/w:ro" zcsng-build:jammy-amd64 \
#     bash /w/outils/depot/essais/apt-ga.sh
set -uo pipefail
ok=0; ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; ok=$((ok+1)); else echo "ÉCART     $1"; ko=$((ko+1)); fi; }
W=$(mktemp -d); chmod 755 "$W"; cd "$W"
deb() { mkdir -p "b/DEBIAN"; printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: essai\nDescription: essai\n' "$2" "$3" > b/DEBIAN/control
        dpkg-deb -b b "$1/${2}_${3}_all.deb" > /dev/null; rm -rf b; }
G=10.1.21.GA.8.UBUNTU22.64+zcsng8; N=10.1.21.GA.9.UBUNTU22.64+zcsng9
mkdir -p repo inst; deb repo zimbra-core "$G"; deb repo zimbra-core "$N"; deb inst zimbra-core "$G"
index() { # the repository's index, written by hand, then apt-get update
  for f in repo/*.deb; do dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo; done > repo/Packages
  printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum repo/Packages | cut -d' ' -f1)" "$(stat -c %s repo/Packages)" > repo/Release
  apt-get update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d -qq 2>/dev/null
}
U="file:$W/repo"
echo "deb [trusted=yes] $U ./" > /etc/apt/sources.list.d/essai.list
printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/zcs-ng
index
py() { python3 -I - "$@" <<'EOF'
import importlib.util, sys
s = importlib.util.spec_from_file_location("verif", "/w/essais/apt.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
getattr(m, sys.argv[1])(*sys.argv[2:]) if sys.argv[1] != "check_packages" else m.check_packages("fluid-ng", [sys.argv[2]])
EOF
}
# The office machine (ROLE=office): the installer's directory, a fluid-ng-* package, no zimbra-*. Nothing to hold.
mkdir -p inst-office /root/zcs-ng-installer; deb inst-office fluid-ng-office-ds 9.0.4-zcsng1; dpkg -i inst-office/*.deb > /dev/null
py check_ga > o.txt; check "9 sans aucun zimbra-* (la machine office) : OK, rien à tenir" \
  'grep -q "^OK     9 paquets de la GA — aucun paquet zimbra-\* installé (la machine office) : pas de GA, rien à tenir" o.txt'
dpkg -P fluid-ng-office-ds > /dev/null; rmdir /root/zcs-ng-installer
dpkg -i inst/*.deb > /dev/null
# Without fluid-ng-installer's state: nothing to hold.
py check_ga > a.txt; check "9 sans fluid-ng-installer : OK, rien à tenir" 'grep -q "^OK     9 paquets de la GA — pas posé par fluid-ng-installer" a.txt'
mkdir -p /root/zcs-ng-installer
py check_ga > a2.txt; check "9 Zimbra installé, la liste absente : toujours ÉCHEC, et la commande" \
  'grep -q "^ÉCHEC  9 .*ga-paquets absent : « fluid-ng-installer configure » le prend dans ARCHIVE" a2.txt'
echo "zimbra-core $G" > /root/zcs-ng-installer/ga-paquets
py check_ga > b.txt; check "9 la liste sans le pin : ÉCHEC, et la commande" 'grep -q "^ÉCHEC  9 .*00-fluid-ng-ga absent : « fluid-ng-installer configure » le pose" b.txt'
printf '# essai\n\nPackage: zimbra-core\nPin: version %s\nPin-Priority: 1002\n' "$G" > /etc/apt/preferences.d/00-zcs-ng-ga
py check_ga > c.txt; check "9 le pin en place : OK, 1 tenu" 'grep -q "^OK     9 paquets de la GA — 1 tenus" c.txt'
py check_packages "$U" > d.txt; check "7 en fluid-ng : le paquet de la GA en 1002 compte comme le nôtre" 'grep -q "^OK     7 paquets" d.txt'
LC_ALL=C apt-cache policy zimbra-core > pol.txt
check "témoin : apt-cache policy le donne en 1002, candidat, et la GA suivante en 1001" \
  'grep -q " \*\*\* $G 1002" pol.txt && grep -q "^     $N 1001" pol.txt && grep -q "Candidate: $G" pol.txt'
sed -i "s/^Pin: version .*/Pin: version 10.1.21.GA.7/" /etc/apt/preferences.d/00-zcs-ng-ga
py check_ga > e.txt; check "9 le pin sur une autre version : ÉCHEC, le paquet nommé, son candidat la GA suivante" \
  'grep -q "^ÉCHEC  9 .*zimbra-core (installé $G, candidat $N, priorité 1001)" e.txt'
py check_packages "$U" > f.txt; check "7 sans le bon pin : toujours OK (le nôtre, en 1001) ; c'est le point 9 qui le dit" 'grep -q "^OK     7" f.txt'
# 8: a zimbra-* installed above our repository, as from Zimbra's mirror (the same upstream, another revision): the pin
# at 1001 takes it down in apt-get dist-upgrade, and point 8 names it.
py check_dist_upgrade > g.txt; check "8 rien des nôtres à descendre : OK, « descendus : aucun »" 'grep -q "^OK     8 .*descendus : aucun" g.txt'
deb repo zimbra-essai-dessus 2.0-1zimbra8.7b1.22.04+zcsng1; mkdir -p inst2; deb inst2 zimbra-essai-dessus 2.0-1zimbra8.8b1.22.04
index; dpkg -i inst2/*.deb > /dev/null
py check_dist_upgrade > h.txt; check "8 un zimbra-* au-dessus de notre dépôt : ÉCHEC, nommé dans « descendus »" \
  'grep -q "^ÉCHEC  8 .*descendus : zimbra-essai-dessus ;" h.txt'
echo "essai-apt-ga : $ok conformes, $ko écarts"
[ $ko = 0 ]
