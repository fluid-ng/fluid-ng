#!/bin/bash
# essais/apt.py, points 7, 8 and 9, with the pin of the installed GA (docs/installeur.md, 'GA packages'): a
# package of the GA installed, our repository (in files, pinned at 1001) offering it and the next GA. In a throwaway
# jammy container, as root, without network; /w is the fluid-ng tree:
#   container run --rm --arch amd64 --rosetta --network none -u 0 -v "$PWD:/w:ro" fluid-ng-build:jammy-amd64 \
#     bash /w/outils/depot/essais/apt-ga.sh
set -uo pipefail
ok=0; ko=0
check() { if eval "$2"; then echo "PASS  $1"; ok=$((ok+1)); else echo "DIFF  $1"; ko=$((ko+1)); fi; }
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
py check_ga > o.txt; check "9 without any zimbra-* (the office machine): OK, nothing to hold" \
  'grep -q "^OK     9 GA packages — no zimbra-\* package installed (the office machine): no GA, nothing to hold" o.txt'
dpkg -P fluid-ng-office-ds > /dev/null; rmdir /root/zcs-ng-installer
dpkg -i inst/*.deb > /dev/null
# Without fluid-ng-installer's state: nothing to hold.
py check_ga > a.txt; check "9 without fluid-ng-installer: OK, nothing to hold" 'grep -q "^OK     9 GA packages — not set up by fluid-ng-installer" a.txt'
mkdir -p /root/zcs-ng-installer
py check_ga > a2.txt; check "9 Zimbra installed, the list absent: still FAIL, and the command" \
  'grep -q "^FAIL   9 .*ga-paquets missing: \"fluid-ng-installer configure\" takes it from ARCHIVE" a2.txt'
echo "zimbra-core $G" > /root/zcs-ng-installer/ga-paquets
py check_ga > b.txt; check "9 the list without the pin: FAIL, and the command" 'grep -q "^FAIL   9 .*00-fluid-ng-ga missing: \"fluid-ng-installer configure\" writes it" b.txt'
printf '# test\n\nPackage: zimbra-core\nPin: version %s\nPin-Priority: 1002\n' "$G" > /etc/apt/preferences.d/00-zcs-ng-ga
py check_ga > c.txt; check "9 the pin in place: OK, 1 held" 'grep -q "^OK     9 GA packages — 1 held" c.txt'
py check_packages "$U" > d.txt; check "7 in fluid-ng: the GA package at 1002 counts as ours" 'grep -q "^OK     7 packages" d.txt'
LC_ALL=C apt-cache policy zimbra-core > pol.txt
check "control: apt-cache policy gives it at 1002, candidate, and the next GA at 1001" \
  'grep -q " \*\*\* $G 1002" pol.txt && grep -q "^     $N 1001" pol.txt && grep -q "Candidate: $G" pol.txt'
sed -i "s/^Pin: version .*/Pin: version 10.1.21.GA.7/" /etc/apt/preferences.d/00-zcs-ng-ga
py check_ga > e.txt; check "9 the pin on another version: FAIL, the package named, its candidate the next GA" \
  'grep -q "^FAIL   9 .*zimbra-core (installed $G, candidate $N, priority 1001)" e.txt'
py check_packages "$U" > f.txt; check "7 without the right pin: still OK (ours, at 1001); point 9 is the one that says it" 'grep -q "^OK     7" f.txt'
# 8: a zimbra-* installed above our repository, as from Zimbra's mirror (the same upstream, another revision): the pin
# at 1001 takes it down in apt-get dist-upgrade, and point 8 names it.
py check_dist_upgrade > g.txt; check "8 none of ours to downgrade: OK, \"downgraded: none\"" 'grep -q "^OK     8 .*downgraded: none" g.txt'
deb repo zimbra-essai-dessus 2.0-1zimbra8.7b1.22.04+zcsng1; mkdir -p inst2; deb inst2 zimbra-essai-dessus 2.0-1zimbra8.8b1.22.04
index; dpkg -i inst2/*.deb > /dev/null
py check_dist_upgrade > h.txt; check "8 a zimbra-* above our repository: FAIL, named in \"downgraded\"" \
  'grep -q "^FAIL   8 .*downgraded: zimbra-essai-dessus;" h.txt'
echo "essai-apt-ga : $ok pass, $ko diff"
[ $ko = 0 ]
