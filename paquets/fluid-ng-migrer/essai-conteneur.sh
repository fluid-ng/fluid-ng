#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essay of a built fluid-ng-migrer, in a throwaway Ubuntu amd64 container, without systemd and without Zimbra: the
# package installs, brings its script and its copyright, runs no script of its own and depends on nothing; the
# script answers its usage, refuses any user but root, says that global has nothing to do on a server without
# zcs-ng and writes nothing for it, answers suite from its memory, and refuses it (3) outside root or without a
# memory that says avant finished, each refusal with its red (a mutant of the script); the package goes away
# whole, the migrer's memory stays (the way back reads it). The script's own essay, essai-migrer.sh, needs a
# throwaway machine with systemd.
#
# Usage (poste, conteneur Apple « container ») :
#   container run --rm --user 0:0 --arch amd64 --rosetta --memory 2g \
#     --volume "$PWD/paquets/fluid-ng-migrer:/home/essai" --volume "<répertoire du .deb>:/home/deb" \
#     <image Ubuntu> /home/essai/essai-conteneur.sh /home/deb/fluid-ng-migrer_<version>_all.deb
# Last line: « essai-conteneur : OK » or « essai-conteneur : ÉCHEC ».
set -u
DEB=${1:?usage : essai-conteneur.sh <fluid-ng-migrer.deb>}
MIG=/usr/lib/fluid-ng/fluid-ng-migrer
MEM=/var/lib/fluid-ng/migrer
JOURNAL=/var/log/fluid-ng-installer.log
echec=0
ok() { echo "ok : $*"; }
ko() { echo "ÉCHEC : $*"; echec=1; }
vrai() { local d=$1; shift; if "$@" > /tmp/vrai.log 2>&1; then ok "$d"; else ko "$d"; fi; }
attendu() { # attendu <description> <code attendu> <commande…>
  local d=$1 c=$2; shift 2
  "$@" > /tmp/sortie.log 2>&1
  local r=$?
  if [ "$r" -eq "$c" ]; then
    ok "$d (code $r)"
  else
    ko "$d : code $r, attendu $c : $(tail -n 3 /tmp/sortie.log | tr '\n' ' ')"
  fi
}
dit() { grep -qF -- "$1" /tmp/sortie.log; }

# A throwaway container only: the essay installs and purges a package.
if [ "$(id -u)" != 0 ] || [ -e /opt/zimbra ] || dpkg-query -W -f '${db:Status-Status} ${Package}\n' \
  'zcs-ng-*' 'fluid-ng-*' 2> /dev/null | grep -q '^installed '; then
  echo "essai-conteneur : refusé, root dans un conteneur jetable seulement (ni Zimbra, ni zcs-ng, ni fluid-ng)"
  exit 2
fi

echo "== paquet"
attendu "installation" 0 dpkg -i "$DEB"
vrai "le script, son copyright et leurs parents, rien d'autre" test \
  "$(dpkg -L fluid-ng-migrer | LC_ALL=C sort | tr '\n' ' ')" = "/. /usr /usr/lib /usr/lib/fluid-ng $MIG /usr/share \
/usr/share/doc /usr/share/doc/fluid-ng-migrer /usr/share/doc/fluid-ng-migrer/copyright "
vrai "le script : root:root, 0755" test "$(stat -c '%U:%G %a' "$MIG")" = "root:root 755"
vrai "aucun script de paquet" test -z "$(cd /var/lib/dpkg/info && ls fluid-ng-migrer.* | grep -vxE \
  'fluid-ng-migrer\.(list|md5sums)')"
vrai "aucune dépendance" test -z "$(dpkg-query -W -f '${Depends}${Pre-Depends}' fluid-ng-migrer)"
vrai "dash -n du script installé" dash -n "$MIG"

echo "== le script"
attendu "sans verbe : usage" 64 "$MIG"
attendu "verbe inconnu : usage" 64 "$MIG" bidule
attendu "apres sans paquet : usage" 64 "$MIG" apres
attendu "un paquet qui n'est pas fluid-ng-* : usage" 64 "$MIG" apres zcs-ng-front
attendu "suite avec un élément : usage" 64 "$MIG" suite fluid-ng-essai --chemin /var/lib/zcs-ng-essai
attendu "hors de root : refus" 1 setpriv --reuid=65534 --regid=65534 --clear-groups "$MIG" etat global
vrai "hors de root : la sortie le dit" dit "à lancer en root"
attendu "etat global, sans zcs-ng" 0 "$MIG" etat global
vrai "etat global : rien de prévu" dit "prévu : utilisateurs [], groupes [], en marche [], liens [], rotations []"
vrai "etat global : rien d'écrit, ni mémoire ni journal" test ! -e /var/lib/fluid-ng -a ! -e "$JOURNAL"
attendu "global, sans zcs-ng" 0 "$MIG" global
vrai "global : rien à faire" dit "rien à faire"
vrai "global : sa mémoire dit « fait », et rien d'autre ; pas de journal" test "$(cat "$MEM/global")" = "etat fait" \
  -a ! -e "$JOURNAL"
attendu "suite, sans mémoire : refus" 3 "$MIG" suite fluid-ng-essai
vrai "suite, sans mémoire : la sortie le dit" dit "rien dans la mémoire de fluid-ng-essai"
attendu "suite, hors de root : refus" 3 setpriv --reuid=65534 --regid=65534 --clear-groups "$MIG" suite \
  fluid-ng-essai
vrai "suite, hors de root : la sortie le dit" dit "à lancer en root"
# The memory's form, as the contract writes it (c1-decisions.md, § 2): « suite oui » once avant found the module.
install -d -m 0755 "$MEM"
printf '%s\n' 'etat fait' 'elements --chemin /var/lib/zcs-ng-essai' 'suite oui' > "$MEM/fluid-ng-essai"
attendu "suite, la mémoire dit oui" 0 "$MIG" suite fluid-ng-essai
vrai "suite : la sortie le dit" dit "fluid-ng-essai prend la suite"
attendu "suite d'un autre paquet, sans mémoire : refus" 3 "$MIG" suite fluid-ng-autre
memoire() { local p=$1; shift; printf '%s\n' "$@" > "$MEM/$p"; }
memoire fluid-ng-essai-r 'etat relance' 'elements --chemin /var/lib/zcs-ng-essai-r' 'suite oui'
attendu "suite, état relance et la mémoire dit oui" 0 "$MIG" suite fluid-ng-essai-r
memoire fluid-ng-essai-f 'etat fait' 'elements --chemin /var/lib/zcs-ng-essai-f'
attendu "suite, état fait sans « suite oui » : première installation" 1 "$MIG" suite fluid-ng-essai-f
vrai "suite : la sortie le dit" dit "première installation"
memoire fluid-ng-essai-c 'etat en-cours' 'elements --chemin /var/lib/zcs-ng-essai-c' 'suite oui'
attendu "suite, avant coupé (en-cours) : refus" 3 "$MIG" suite fluid-ng-essai-c
vrai "suite, avant coupé : la sortie le dit" dit "avant n'a pas abouti pour fluid-ng-essai-c (en-cours)"
memoire fluid-ng-essai-t 'etat retour' 'elements --chemin /var/lib/zcs-ng-essai-t' 'suite oui'
attendu "suite, module revenu (retour) : refus" 3 "$MIG" suite fluid-ng-essai-t
printf '' > "$MEM/fluid-ng-essai-v"
attendu "suite, mémoire vide : refus" 3 "$MIG" suite fluid-ng-essai-v

echo "== contre-épreuves de suite"
# mutant <name> <sed expression>: a copy of the installed script, changed; it must change.
mutant() {
  sed -e "$2" "$MIG" > "/tmp/mutant-$1" && chmod 0755 "/tmp/mutant-$1"
  if cmp -s "$MIG" "/tmp/mutant-$1"; then ko "mutant $1 : l'expression ne change rien"; return 1; fi
}
# Without the state's check, a memory that avant did not finish passes, and a missing one is a first installation.
if mutant etat 's/^      fait | relance) ;;$/      *) ;;/'; then
  attendu "mutant etat : avant coupé, suite répond oui" 0 /tmp/mutant-etat suite fluid-ng-essai-c
  attendu "mutant etat : sans mémoire, suite répond non" 1 /tmp/mutant-etat suite fluid-ng-autre
fi
# The refusal by 1, as before: the postinst would take it for a first installation.
if mutant code-memoire 's/; exit 3 ;;$/; exit 1 ;;/'; then
  attendu "mutant code-memoire : sans mémoire, suite répond 1" 1 /tmp/mutant-code-memoire suite fluid-ng-autre
fi
if mutant code-root 's/^\[ "\$VERBE" != suite \] || CODE_REFUS=3$/:/'; then
  attendu "mutant code-root : hors de root, suite répond 1" 1 setpriv --reuid=65534 --regid=65534 \
    --clear-groups /tmp/mutant-code-root suite fluid-ng-essai
fi

echo "== retrait"
attendu "retrait" 0 dpkg -r fluid-ng-migrer
vrai "retrait : le script et /usr/lib/fluid-ng sont partis" test ! -e "$MIG" -a ! -e /usr/lib/fluid-ng
vrai "retrait : le copyright est parti" test ! -e /usr/share/doc/fluid-ng-migrer
attendu "purge" 0 dpkg -P fluid-ng-migrer
vrai "purge : dpkg ne connaît plus le paquet" bash -c '! dpkg-query -W fluid-ng-migrer'
vrai "purge : la mémoire du migrateur reste, pour le retour" test -f "$MEM/fluid-ng-essai"

if [ $echec = 0 ]; then echo "essai-conteneur : OK"; else echo "essai-conteneur : ÉCHEC"; exit 1; fi
