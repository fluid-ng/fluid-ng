#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Test of a built fluid-ng-migrer, in a throwaway Ubuntu amd64 container, without systemd and without Zimbra: the
# package installs, brings its script and its copyright, runs no script of its own and depends on nothing; the
# script answers its usage, refuses any user but root, says that global has nothing to do on a server without
# zcs-ng and writes nothing for it, answers suite from its memory, and refuses it (3) outside root or without a
# memory that says avant finished, each refusal with its red (a mutant of the script); the package goes away
# whole, the migrer's memory stays (the way back reads it). The script's own test, essai-migrer.sh, needs a
# throwaway machine with systemd.
#
# Usage (on the forge; nothing runs on the workstation):
#   podman run --rm --user 0:0 --memory 2g \
#     --volume "$PWD/paquets/fluid-ng-migrer:/home/essai" --volume "<.deb directory>:/home/deb" \
#     <Ubuntu image> /home/essai/essai-conteneur.sh /home/deb/fluid-ng-migrer_<version>_all.deb
# Last line: "essai-conteneur: OK" or "essai-conteneur: FAIL".
set -u
DEB=${1:?usage: essai-conteneur.sh <fluid-ng-migrer.deb>}
MIG=/usr/lib/fluid-ng/fluid-ng-migrer
MEM=/var/lib/fluid-ng/migrer
JOURNAL=/var/log/fluid-ng-installer.log
echec=0
ok() { echo "ok: $*"; }
ko() { echo "FAIL: $*"; echec=1; }
vrai() { local d=$1; shift; if "$@" > /tmp/vrai.log 2>&1; then ok "$d"; else ko "$d"; fi; }
attendu() { # attendu <description> <expected code> <command…>
  local d=$1 c=$2; shift 2
  "$@" > /tmp/sortie.log 2>&1
  local r=$?
  if [ "$r" -eq "$c" ]; then
    ok "$d (code $r)"
  else
    ko "$d: code $r, expected $c: $(tail -n 3 /tmp/sortie.log | tr '\n' ' ')"
  fi
}
dit() { grep -qF -- "$1" /tmp/sortie.log; }

# A throwaway container only: the test installs and purges a package.
if [ "$(id -u)" != 0 ] || [ -e /opt/zimbra ] || dpkg-query -W -f '${db:Status-Status} ${Package}\n' \
  'zcs-ng-*' 'fluid-ng-*' 2> /dev/null | grep -q '^installed '; then
  echo "essai-conteneur: refused, root in a throwaway container only (no Zimbra, no zcs-ng, no fluid-ng)"
  exit 2
fi

echo "== package"
attendu "installation" 0 dpkg -i "$DEB"
vrai "the script, its table, its copyright and their parents, nothing else" test \
  "$(dpkg -L fluid-ng-migrer | LC_ALL=C sort | tr '\n' ' ')" = "/. /usr /usr/lib /usr/lib/fluid-ng $MIG /usr/lib/fluid-ng/noms-internes.tsv /usr/share \
/usr/share/doc /usr/share/doc/fluid-ng-migrer /usr/share/doc/fluid-ng-migrer/copyright "
vrai "the script: root:root, 0755" test "$(stat -c '%U:%G %a' "$MIG")" = "root:root 755"
vrai "the table of the internal renames: root:root, 0644" test "$(stat -c '%U:%G %a' /usr/lib/fluid-ng/noms-internes.tsv)" = "root:root 644"
vrai "no maintainer script" test -z "$(cd /var/lib/dpkg/info && ls fluid-ng-migrer.* | grep -vxE \
  'fluid-ng-migrer\.(list|md5sums)')"
vrai "no dependency" test -z "$(dpkg-query -W -f '${Depends}${Pre-Depends}' fluid-ng-migrer)"
vrai "dash -n of the installed script" dash -n "$MIG"

echo "== the script"
attendu "no verb: usage" 64 "$MIG"
attendu "unknown verb: usage" 64 "$MIG" bogus
attendu "apres without a package: usage" 64 "$MIG" apres
attendu "a package that is not fluid-ng-*: usage" 64 "$MIG" apres zcs-ng-front
attendu "suite with an element: usage" 64 "$MIG" suite fluid-ng-essai --chemin /var/lib/zcs-ng-essai
attendu "not root: refusal" 1 setpriv --reuid=65534 --regid=65534 --clear-groups "$MIG" etat global
vrai "not root: the output says so" dit "must run as root"
attendu "etat global, without zcs-ng" 0 "$MIG" etat global
vrai "etat global: nothing planned" dit "planned: users [], groups [], running [], links [], rotations []"
vrai "etat global: nothing written, neither memory nor log" test ! -e /var/lib/fluid-ng -a ! -e "$JOURNAL"
attendu "global, without zcs-ng" 0 "$MIG" global
vrai "global: nothing to do" dit "nothing to do"
vrai "global: its memory says \"fait\", and nothing else; no log" test "$(cat "$MEM/global")" = "etat fait" \
  -a ! -e "$JOURNAL"
attendu "suite, without memory: refusal" 3 "$MIG" suite fluid-ng-essai
vrai "suite, without memory: the output says so" dit "nothing in the memory of fluid-ng-essai"
attendu "suite, not root: refusal" 3 setpriv --reuid=65534 --regid=65534 --clear-groups "$MIG" suite \
  fluid-ng-essai
vrai "suite, not root: the output says so" dit "must run as root"
# The memory's form, as the contract writes it (c1-decisions.md, § 2): "suite oui" once avant found the module.
install -d -m 0755 "$MEM"
printf '%s\n' 'etat fait' 'elements --chemin /var/lib/zcs-ng-essai' 'suite oui' > "$MEM/fluid-ng-essai"
attendu "suite, the memory says yes" 0 "$MIG" suite fluid-ng-essai
vrai "suite: the output says so" dit "fluid-ng-essai takes over"
attendu "suite of another package, without memory: refusal" 3 "$MIG" suite fluid-ng-other
memoire() { local p=$1; shift; printf '%s\n' "$@" > "$MEM/$p"; }
memoire fluid-ng-essai-r 'etat relance' 'elements --chemin /var/lib/zcs-ng-essai-r' 'suite oui'
attendu "suite, state relance and the memory says yes" 0 "$MIG" suite fluid-ng-essai-r
memoire fluid-ng-essai-f 'etat fait' 'elements --chemin /var/lib/zcs-ng-essai-f'
attendu "suite, state fait without \"suite oui\": first installation" 1 "$MIG" suite fluid-ng-essai-f
vrai "suite: the output says so" dit "first installation"
memoire fluid-ng-essai-c 'etat en-cours' 'elements --chemin /var/lib/zcs-ng-essai-c' 'suite oui'
attendu "suite, avant cut short (en-cours): refusal" 3 "$MIG" suite fluid-ng-essai-c
vrai "suite, avant cut short: the output says so" dit "avant did not finish for fluid-ng-essai-c (en-cours)"
memoire fluid-ng-essai-t 'etat retour' 'elements --chemin /var/lib/zcs-ng-essai-t' 'suite oui'
attendu "suite, module moved back (retour): refusal" 3 "$MIG" suite fluid-ng-essai-t
printf '' > "$MEM/fluid-ng-essai-v"
attendu "suite, empty memory: refusal" 3 "$MIG" suite fluid-ng-essai-v

echo "== counter-checks of suite"
# mutant <name> <sed expression>: a copy of the installed script, changed; it must change.
mutant() {
  sed -e "$2" "$MIG" > "/tmp/mutant-$1" && chmod 0755 "/tmp/mutant-$1"
  if cmp -s "$MIG" "/tmp/mutant-$1"; then ko "mutant $1: the expression changes nothing"; return 1; fi
}
# Without the state's check, a memory that avant did not finish passes, and a missing one is a first installation.
if mutant etat 's/^      fait | relance) ;;$/      *) ;;/'; then
  attendu "mutant etat: avant cut short, suite answers yes" 0 /tmp/mutant-etat suite fluid-ng-essai-c
  attendu "mutant etat: without memory, suite answers no" 1 /tmp/mutant-etat suite fluid-ng-other
fi
# The refusal by 1, as before: the postinst would take it for a first installation.
if mutant code-memoire 's/; exit 3 ;;$/; exit 1 ;;/'; then
  attendu "mutant code-memoire: without memory, suite answers 1" 1 /tmp/mutant-code-memoire suite fluid-ng-other
fi
if mutant code-root 's/^\[ "\$VERBE" != suite \] || CODE_REFUS=3$/:/'; then
  attendu "mutant code-root: not root, suite answers 1" 1 setpriv --reuid=65534 --regid=65534 \
    --clear-groups /tmp/mutant-code-root suite fluid-ng-essai
fi

echo "== removal"
attendu "removal" 0 dpkg -r fluid-ng-migrer
vrai "removal: the script and /usr/lib/fluid-ng are gone" test ! -e "$MIG" -a ! -e /usr/lib/fluid-ng
vrai "removal: the copyright is gone" test ! -e /usr/share/doc/fluid-ng-migrer
attendu "purge" 0 dpkg -P fluid-ng-migrer
vrai "purge: dpkg no longer knows the package" bash -c '! dpkg-query -W fluid-ng-migrer'
vrai "purge: the migrator's memory stays, for the way back" test -f "$MEM/fluid-ng-essai"

if [ $echec = 0 ]; then echo "essai-conteneur: OK"; else echo "essai-conteneur: FAIL"; exit 1; fi
