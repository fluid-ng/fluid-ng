#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essais of fluid-ng-migrer, on made-up modules: E7 (state moved whole), E9 (accounts keep their
# numbers), E9a (accounts renamed at once: a socket that carries another module's group), E9b (old units stopped,
# sockets and timers first, links removed by their path), E11 (the administrator's drop-ins), and the migrer's side
# of E10 (dpkg says « upgrade », never « remove ») and of E12 (a mailbox extension, a link to its package's jar, made
# again under its new name in the window only, and never left with a dead link). Also: the guard of avant without
# global, global run twice, both orders of dpkg, a move cut short and taken up again, a rotation file that names an
# account, the way back, an extension at root under a lib/ext of zimbra's (e2), a file named after the module in a
# moved path (n2: renamed, refused when its new name is there, given its old name back by retour, absent and said
# in the journal), and in a moved drop-in directory (n2b). E8 (the console's audit chain) is C.3's.
#
# On a throwaway machine only: root, systemd as PID 1, Ubuntu 22.04 or 24.04, dpkg free (unattended-upgrades
# stopped), nothing of zcs-ng, fluid-ng or Zimbra installed: global renames every zcs-ng-* account it finds.
# Two made-up modules, zcs-ng-essai-a and zcs-ng-essai-b, are built as packages, installed under their old names,
# then moved to fluid-ng-essai-a and fluid-ng-essai-b as the renaming GA does: global (the installer's gesture),
# then the new package (its preinst runs avant, its postinst apres) and the empty package of the old name, a rise of
# the same package, in one order (scenario 1) and in the other (scenario 2); and the way back of an extension that
# never left its old name; suite, after a move and on a first installation.
#   essai-a: a service with StateDirectory= and a drop-in of the administrator, its socket, a template socket
#            (Accept=yes) with one connection held, files in /etc, /var/lib and /var/log (under a parent of its own),
#            a rotation file in /etc/logrotate.d whose create and su lines name its account; a setting named after
#            the module in its /etc, which its service reads (EnvironmentFile=, as the webmail's), declared
#            --renommer; a file of its socket's drop-in declared --renommer, that never exists;
#   essai-b: a service, a socket at essai-a's group (as the webmail's group on convert's socket), a timer every two
#            seconds, a log directory whose file is append-only (scenario 2), a mailbox extension: a directory that
#            holds one link to the jar the package brings, as zcs-ng-convert-config makes it; a file declared
#            --renommer that never exists; a drop-in of its service whose file is named after the module (as the
#            webmail's -config makes it), declared --renommer.
# The empty package pre-depends on the new one, as the plan says; scenario 2 forces it.
# Each protection has its red: the gesture without it, shown on the machine (a socket at a group not renamed yet, a
# service stopped without its socket, a writer during the move), or a mutant of the script, which must then do the
# harm the protection prevents.
#
# Usage: FLUIDNG_ESSAI_JETABLE=oui essai-migrer.sh <fluid-ng-migrer>
# Last line: « essai-migrer : OK » or « essai-migrer : ÉCHEC »; on a failure the outputs stay in $W/toutes.log.
set -u
umask 022
SRC=${1:?usage : FLUIDNG_ESSAI_JETABLE=oui essai-migrer.sh <fluid-ng-migrer>}
MIG=/usr/lib/fluid-ng/fluid-ng-migrer
MEM=/var/lib/fluid-ng/migrer
JOURNAL=/var/log/fluid-ng-installer.log
SYSD=/etc/systemd/system
EXT=/opt/zimbra/lib/ext
FEN=FLUIDNG_MIGRER_FENETRE=mailbox-arrete
ROT=/etc/logrotate.d/zcs-ng-essai-a

echec=0
ok() { echo "ok : $*"; }
ko() { echo "ÉCHEC : $*"; echec=1; }
saute() { echo "sauté : $*"; }
# vrai|faux <description> <command...>: the command must succeed, or fail.
vrai() {
  local d=$1
  shift
  if "$@" > "$W/vrai.log" 2>&1; then ok "$d"; else ko "$d : $(tail -n 3 "$W/vrai.log" | tr '\n' ' ')"; fi
}
faux() { local d=$1; shift; if "$@" > "$W/vrai.log" 2>&1; then ko "$d"; else ok "$d"; fi; }
# attendu <description> <code> <command...>: the output goes to $W/sortie.log, and is kept in $W/toutes.log.
attendu() {
  local d=$1 c=$2 r
  shift 2
  "$@" > "$W/sortie.log" 2>&1
  r=$?
  { echo "== $d"; cat "$W/sortie.log"; } >> "$W/toutes.log"
  if [ "$r" -eq "$c" ]; then ok "$d (code $r)"; else
    ko "$d : code $r, attendu $c : $(tail -n 4 "$W/sortie.log" | tr '\n' ' ')"
  fi
}
dit() { grep -qF -- "$1" "$W/sortie.log"; }

# --- the machine must be a throwaway one
[ "${FLUIDNG_ESSAI_JETABLE:-}" = oui ] || { echo "refus : FLUIDNG_ESSAI_JETABLE=oui manque"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "refus : à lancer en root"; exit 2; }
[ -d /run/systemd/system ] || { echo "refus : systemd n'est pas le PID 1 ici"; exit 2; }
[ -x "$SRC" ] || { echo "refus : $SRC n'est pas exécutable"; exit 2; }
for c in $(cut -d: -f1 /etc/passwd /etc/group | grep -E '^(zcs-ng|fluid-ng)-' | grep -v -e '-essai-'); do
  echo "refus : le compte $c existe : cette machine porte zcs-ng ou fluid-ng"
  exit 2
done
if dpkg-query -W -f '${Package}\n' 'zcs-ng-*' 'fluid-ng-*' 2> /dev/null | grep -v -e '-essai-' | grep -q .; then
  echo "refus : un paquet zcs-ng-* ou fluid-ng-* est connu de dpkg sur cette machine"
  exit 2
fi
[ ! -e /opt/zimbra/bin/zmcontrol ] || { echo "refus : Zimbra est installé ici"; exit 2; }
if [ -e "$MIG" ] && dpkg -S "$MIG" > /dev/null 2>&1; then echo "refus : $MIG vient d'un paquet"; exit 2; fi
for x in dpkg-deb python3 lsattr chattr setpriv; do
  command -v "$x" > /dev/null || { echo "refus : $x manque"; exit 2; }
done

W=$(mktemp -d /tmp/essai-migrer.XXXXXX)
SECRET="secret-de-garde-$$-$RANDOM$RANDOM"
OPT_CREE=non
[ -e /opt/zimbra ] || OPT_CREE=oui
ROT_CREE=non
[ -e /etc/logrotate.d ] || ROT_CREE=oui
ZIMBRA_CREE=non
TENEURS=

# --- the made-up modules, as packages
unite() { printf '%s\n' "$2" > "$1"; }
# racine_a <dir> <prefix>: essai-a's units under that prefix (zcs-ng or fluid-ng)
racine_a() {
  local d=$1/usr/lib/systemd/system p=$2
  mkdir -p "$d"
  unite "$d/$p-essai-a.service" "[Unit]
Description=essai $p-essai-a
[Service]
User=$p-essai-a
Group=$p-essai-a
EnvironmentFile=/etc/$p-essai-a/$p-essai-a.conf
StateDirectory=$p-essai-a
StateDirectoryMode=0700
ExecStart=/bin/sh -c 'echo \"\$\$(id -un) \$\${ESSAI_DROPIN:-sans}\" >> \"\$\${STATE_DIRECTORY}/demarrages\"; \\
  exec sleep infinity'
[Install]
WantedBy=multi-user.target"
  unite "$d/$p-essai-a.socket" "[Socket]
ListenStream=/run/$p-essai-a.sock
SocketUser=$p-essai-a
SocketGroup=$p-essai-a
SocketMode=0660
[Install]
WantedBy=sockets.target"
  unite "$d/$p-essai-a-g.socket" "[Socket]
ListenStream=/run/$p-essai-a-g.sock
Accept=yes
[Install]
WantedBy=sockets.target"
  unite "$d/$p-essai-a-g@.service" "[Service]
User=$p-essai-a
StandardInput=socket
ExecStart=/bin/sleep 900"
}
# racine_b <dir> <prefix>
racine_b() {
  local d=$1/usr/lib/systemd/system p=$2
  mkdir -p "$d"
  unite "$d/$p-essai-b.service" "[Unit]
Description=essai $p-essai-b
[Service]
User=$p-essai-b
Group=$p-essai-b
StateDirectory=$p-essai-b
StateDirectoryMode=0700
ExecStart=/bin/sh -c 'echo \"\$\$(id -un)\" >> \"\$\${STATE_DIRECTORY}/demarrages\"; exec sleep infinity'
[Install]
WantedBy=multi-user.target"
  unite "$d/$p-essai-b-a.socket" "[Socket]
ListenStream=/run/$p-essai-b-a.sock
SocketUser=$p-essai-b
SocketGroup=$p-essai-a
SocketMode=0660
Service=$p-essai-b.service
[Install]
WantedBy=sockets.target"
  unite "$d/$p-essai-b-etat.timer" "[Timer]
OnActiveSec=1s
OnUnitActiveSec=2s
AccuracySec=100ms
[Install]
WantedBy=timers.target"
  unite "$d/$p-essai-b-etat.service" "[Service]
Type=oneshot
User=$p-essai-b
ExecStart=/bin/sleep 1"
  mkdir -p "$1/usr/lib/$p-essai-b"
  echo "jar $p" > "$1/usr/lib/$p-essai-b/$p-essai-b.jar"
}
UNITES_A="essai-a.service essai-a.socket essai-a-g.socket essai-a-g@.service"
UNITES_B="essai-b.service essai-b-a.socket essai-b-etat.timer essai-b-etat.service"
A_ACTIVER_A="essai-a.socket essai-a-g.socket essai-a.service"
A_ACTIVER_B="essai-b-a.socket essai-b-etat.timer essai-b.service"
CONF_A=/etc/zcs-ng-essai-a/zcs-ng-essai-a.conf
CONF_N=/etc/fluid-ng-essai-a/fluid-ng-essai-a.conf
ABSENT_B=/var/lib/zcs-ng-essai-b/zcs-ng-essai-b.etat
ELEMENTS_A="--chemin /etc/zcs-ng-essai-a --chemin /var/lib/zcs-ng-essai-a --chemin /var/log/zcs-ng-essai/a"
ABSENT_A=$SYSD/zcs-ng-essai-a.socket.d/zcs-ng-essai-a-socket.conf
DROP_B=$SYSD/zcs-ng-essai-b.service.d/zcs-ng-essai-b-config.conf
DROP_BN=$SYSD/fluid-ng-essai-b.service.d/fluid-ng-essai-b-config.conf
ELEMENTS_A="$ELEMENTS_A --renommer $CONF_A --renommer $ABSENT_A"
ELEMENTS_B="--chemin /var/lib/zcs-ng-essai-b --chemin-ajout-seul /var/log/zcs-ng-essai/b"
ELEMENTS_B="$ELEMENTS_B --extension $EXT/zcs-ng-essai-b --renommer $ABSENT_B --renommer $DROP_B"
JAR_A=/usr/lib/zcs-ng-essai-b/zcs-ng-essai-b.jar
JAR_N=/usr/lib/fluid-ng-essai-b/fluid-ng-essai-b.jar
pref() { local p=$1 u; shift; for u in "$@"; do printf '%s-%s ' "$p" "$u"; done; }
avec_unites() { local u; for u in "$@"; do printf -- '--unite zcs-ng-%s ' "$u"; done; }

# control <dir> <name> <version> [« Field: value »]
control() {
  mkdir -p "$1/DEBIAN"
  {
    echo "Package: $2"
    echo "Version: $3"
    echo "Architecture: all"
    echo "Maintainer: essai <essai@exemple.test>"
    [ -z "${4:-}" ] || echo "$4"
    echo "Description: essai de fluid-ng-migrer"
  } > "$1/DEBIAN/control"
}
script() { printf '#!/bin/sh\nset -e\n%s\n' "$3" > "$1/DEBIAN/$2"; chmod 0755 "$1/DEBIAN/$2"; }
construire() {
  dpkg-deb --root-owner-group --build "$1" "$W/deb/$2.deb" > /dev/null || { echo "dpkg-deb $2"; exit 2; }
}
# compte <name> [other group]: the lines of a postinst that make the group, the user in it, and the other group
compte() {
  echo "getent group $1 > /dev/null || groupadd --system $1"
  echo "getent passwd $1 > /dev/null ||"
  echo "  useradd --system -g $1 --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin $1"
  [ -z "${2:-}" ] || echo "getent group $2 > /dev/null || groupadd --system $2"
}
# ancien <m> <units to enable>: the old package, 1.0. Its prerm does nothing on upgrade, its postrm runs
# daemon-reload outside of its case, as the real ones do (C.0 § 6 and § 9).
ancien() {
  local m=$1 d=$W/src/zcs-ng-$1-1.0 g= c=
  shift
  [ "$m" != essai-b ] || g=zcs-ng-essai-a
  # essai-a's setting, named after the module: its service does not start without it
  [ "$m" != essai-a ] || c="install -d -m 0750 -g zcs-ng-essai-a /etc/zcs-ng-essai-a
[ -e $CONF_A ] || echo ESSAI_REGLAGE=1 > $CONF_A"
  if [ "$m" = essai-a ]; then racine_a "$d" zcs-ng; else racine_b "$d" zcs-ng; fi
  control "$d" "zcs-ng-$m" 1.0
  script "$d" postinst "case \"\$1\" in configure)
$(compte "zcs-ng-$m" $g)
$c
systemctl daemon-reload
systemctl enable --now $(pref zcs-ng "$@") ;;
esac"
  script "$d" prerm "case \"\$1\" in remove) systemctl stop $(pref zcs-ng "$@") || true ;; esac"
  script "$d" postrm "case \"\$1\" in purge) userdel zcs-ng-$m || true; groupdel zcs-ng-$m || true ;; esac
systemctl daemon-reload || true"
  construire "$d" "zcs-ng-$m-1.0"
}
# vide <m>: the empty package of the old name, 2.0, a rise of the same package, without Breaks nor Replaces; it
# pre-depends on the new one (plan, § 3.5).
vide() {
  local d=$W/src/zcs-ng-$1-2.0
  mkdir -p "$d/usr/share/doc/zcs-ng-$1"
  echo "paquet vide de transition" > "$d/usr/share/doc/zcs-ng-$1/README"
  control "$d" "zcs-ng-$1" 2.0 "Pre-Depends: fluid-ng-$1 (= 2.0)"
  construire "$d" "zcs-ng-$1-2.0"
}
# nouveau <m> <elements> <units of the module> <units to stop on remove>: the new package, 2.0.
nouveau() {
  local m=$1 e=$2 u=$3 s=$4 d=$W/src/fluid-ng-$1-2.0 g=
  [ "$m" != essai-b ] || g=fluid-ng-essai-a
  if [ "$m" = essai-a ]; then racine_a "$d" fluid-ng; else racine_b "$d" fluid-ng; fi
  control "$d" "fluid-ng-$m" 2.0
  script "$d" preinst "case \"\$1\" in install|upgrade) $MIG avant fluid-ng-$m $u $e ;; esac"
  script "$d" postinst "case \"\$1\" in configure)
$(compte "fluid-ng-$m" $g)
systemctl daemon-reload
$MIG apres fluid-ng-$m ;;
esac"
  script "$d" prerm "case \"\$1\" in remove) systemctl stop $s || true ;; esac"
  script "$d" postrm "systemctl daemon-reload || true"
  construire "$d" "fluid-ng-$m-2.0"
}
mkdir -p "$W/deb" "$W/src"
ancien essai-a $A_ACTIVER_A
ancien essai-b $A_ACTIVER_B
vide essai-a
vide essai-b
nouveau essai-a "$ELEMENTS_A" "$(avec_unites $UNITES_A)" "$(pref fluid-ng $A_ACTIVER_A)"
nouveau essai-b "$ELEMENTS_B" "$(avec_unites $UNITES_B)" "$(pref fluid-ng $A_ACTIVER_B)"
DEB=$W/deb

# --- a machine at the old names, and its way back to nothing
nettoyer() {
  local p u
  for p in $TENEURS; do kill "$p" 2> /dev/null; done
  TENEURS=
  pkill -f '^/opt/zimbra/mailbox[d]/essai' 2> /dev/null
  for u in $(systemctl list-units --all --plain --no-legend 'zcs-ng-essai-*' 'fluid-ng-essai-*' 2> /dev/null |
    awk '{ print ($1 == "*" || $1 == "●") ? $2 : $1 }'); do systemctl stop "$u" > /dev/null 2>&1; done
  for p in fluid-ng-essai-a fluid-ng-essai-b zcs-ng-essai-a zcs-ng-essai-b; do
    dpkg --purge --force-depends "$p" > /dev/null 2>&1
  done
  for u in zcs-ng-essai-a zcs-ng-essai-b fluid-ng-essai-a fluid-ng-essai-b; do
    userdel "$u" > /dev/null 2>&1
    groupdel "$u" > /dev/null 2>&1
  done
  chattr -R -a /var/log/zcs-ng-essai /var/log/fluid-ng-essai > /dev/null 2>&1
  rm -rf /etc/zcs-ng-essai-a /etc/fluid-ng-essai-a /var/lib/zcs-ng-essai-a /var/lib/fluid-ng-essai-a \
    /var/lib/zcs-ng-essai-b /var/lib/fluid-ng-essai-b /var/log/zcs-ng-essai /var/log/fluid-ng-essai \
    "$EXT/zcs-ng-essai-b" "$EXT/fluid-ng-essai-b" "$EXT/fluid-ng-essai-b.migrer" "$EXT/zcs-ng-essai-b.migrer" \
    /run/systemd/system/fluid-ng-essai-sonde.socket
  find "$SYSD" -maxdepth 2 \( -name 'zcs-ng-essai*' -o -name 'fluid-ng-essai*' \) -exec rm -rf {} + 2> /dev/null
  rm -rf "$MEM"
  rm -f "$ROT" "$ROT.migrer~" /etc/logrotate.d/fluid-ng-essai-a
  [ $OPT_CREE = non ] || rm -rf /opt/zimbra
  [ $ROT_CREE = non ] || rmdir /etc/logrotate.d 2> /dev/null
  systemctl daemon-reload
  systemctl reset-failed 'zcs-ng-essai-*' 'fluid-ng-essai-*' > /dev/null 2>&1
}
installer_migrer() { install -D -m 0755 "$1" "$MIG"; }

# releve <path> [name left out]: inodes, types, owners and modes in numbers, sizes, link targets, contents
releve() {
  (
    cd "$1" || exit 1
    if [ -n "${2:-}" ]; then
      find . -path "./$2" -prune -o -printf '%i %y %U:%G %m %s %p -> %l\n' | LC_ALL=C sort
      find . -path "./$2" -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum
    else
      find . -printf '%i %y %U:%G %m %s %p -> %l\n' | LC_ALL=C sort
      find . -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum
    fi
  ) | sha256sum | cut -c1-64
}
# fiche <file>: its inode, owner and mode in numbers, size and digest, on one line
fiche() { printf '%s %s\n' "$(stat -c '%i %u:%g %a %s' "$1")" "$(sha256sum < "$1" | cut -c1-64)"; }
uid() { getent passwd "$1" | cut -d: -f3; }
gid() { getent group "$1" | cut -d: -f3; }
ids() { stat -c '%u:%g %a' "$1"; }
connexion() { # connects to a socket and leaves: the connection waits in its queue until someone accepts it
  python3 -c 'import socket, sys; s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.close()' "$1"
}
teneur() { # holds a connection on a socket, so that an instance of its template runs
  python3 -c 'import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(900)' "$1" &
  TENEURS="$TENEURS $!"
  sleep 1
}
instances() { systemctl list-units --plain --no-legend "$1" 2> /dev/null | grep -c running; }
dpkg_upgrade() { tail -n +$((N_DPKG + 1)) /var/log/dpkg.log | grep -qE " upgrade $1(:all)? 1\.0 2\.0$"; }
deux_upgrades() { dpkg_upgrade zcs-ng-essai-a && dpkg_upgrade zcs-ng-essai-b; }
dpkg_remove() { tail -n +$((N_DPKG + 1)) /var/log/dpkg.log | grep -qE " remove (zcs-ng|fluid-ng)-essai-"; }
consigne() { tail -n +$((N_JOURNAL + 1)) "$JOURNAL" 2> /dev/null | grep -qF -- "$1"; }
liens_anciens() { find "$SYSD" -maxdepth 2 -type l -name 'zcs-ng-essai*' | grep -q .; }
# ext_forme <dir> <name> <target>: the extension is a directory that holds that one link, aimed at that target
ext_forme() { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(ls -A "$1")" = "$2" ] && [ "$(readlink "$1/$2")" = "$3" ]; }
# rotation_nomme <account>: the rotation file's create and su lines name that account, and only it
rotation_nomme() {
  [ "$(grep -cE "^    (create 0640 root $1|su $1 $1)\$" "$ROT")" = 2 ] &&
    [ "$(grep -cE '^    (create|su) ' "$ROT")" = 2 ] && grep -qxF '/var/log/zcs-ng-essai/a/journal {' "$ROT"
}
# logrotate_lit: logrotate reads the rotation file, and knows the accounts it names
logrotate_lit() { local s; s=$(logrotate -d "$ROT" 2>&1) && ! grep -qE 'unknown (user|group)' <<< "$s"; }
# logrotate_inconnu: logrotate says an account the rotation file names does not exist; it stops at the first
# error, and the create line, before su, names the group
logrotate_inconnu() { logrotate -d "$ROT" 2>&1 | grep -qE 'unknown (user|group)'; }
# lien_mort: a link of the extension, under either name, leads nowhere
lien_mort() { find "$EXT/zcs-ng-essai-b" "$EXT/fluid-ng-essai-b" -xtype l 2> /dev/null | grep -q .; }
installe() { [ "$(dpkg-query -W -f '${Status}' "$1" 2> /dev/null)" = "install ok installed" ]; }
en_marche() { systemctl list-units --plain --no-legend --state=active,activating,deactivating "$1" | grep -q .; }
usermod_refuse() { # usermod -l must refuse; if it does not, the name is put back
  if usermod -l fluid-ng-essai-a zcs-ng-essai-a 2> /dev/null; then
    usermod -l zcs-ng-essai-a fluid-ng-essai-a
    return 1
  fi
}
ordre_dit() { # global said the sockets and timers stopped first, the services after
  local d e u
  d=$(grep -n "arrêtées d'abord" "$W/sortie.log" | head -n 1)
  e=$(grep -n "arrêtées ensuite" "$W/sortie.log" | head -n 1)
  for u in zcs-ng-essai-a.socket zcs-ng-essai-a-g.socket zcs-ng-essai-b-a.socket zcs-ng-essai-b-etat.timer; do
    case $d in *" $u"*) ;; *) return 1 ;; esac
  done
  case $e in *" zcs-ng-essai-a.service"*) ;; *) return 1 ;; esac
  [ "${d%%:*}" -lt "${e%%:*}" ]
}

# preparer [ajout-seul]: the two modules at their old names, running, with their files; the starting point noted.
preparer() {
  nettoyer
  installer_migrer "$SRC"
  N_DPKG=$(wc -l < /var/log/dpkg.log 2> /dev/null || echo 0)
  N_JOURNAL=$(wc -l < "$JOURNAL" 2> /dev/null || echo 0)
  dpkg -i "$DEB/zcs-ng-essai-a-1.0.deb" "$DEB/zcs-ng-essai-b-1.0.deb" > "$W/prep.log" 2>&1 ||
    { ko "installation des anciens paquets : $(tail -n 3 "$W/prep.log" | tr '\n' ' ')"; return 1; }
  install -d -o root -g zcs-ng-essai-a -m 0750 /etc/zcs-ng-essai-a
  echo "reglage=1" > /etc/zcs-ng-essai-a/essai.conf
  chgrp zcs-ng-essai-a /etc/zcs-ng-essai-a/essai.conf && chmod 0640 /etc/zcs-ng-essai-a/essai.conf
  printf '%s\n' "$SECRET" > /var/lib/zcs-ng-essai-a/secret
  chown zcs-ng-essai-a: /var/lib/zcs-ng-essai-a/secret && chmod 0600 /var/lib/zcs-ng-essai-a/secret
  mkdir -p /var/lib/zcs-ng-essai-a/sous && echo x > /var/lib/zcs-ng-essai-a/sous/x
  ln -s secret /var/lib/zcs-ng-essai-a/lien
  echo y > "/var/lib/zcs-ng-essai-a/un nom"
  install -d -o root -g zcs-ng-essai-a -m 0750 /var/log/zcs-ng-essai
  install -d -o zcs-ng-essai-a -g zcs-ng-essai-a -m 0750 /var/log/zcs-ng-essai/a
  echo "ligne" > /var/log/zcs-ng-essai/a/journal
  echo "donnee" > /var/lib/zcs-ng-essai-b/donnee
  install -d -o root -g zcs-ng-essai-b -m 0750 /var/log/zcs-ng-essai/b
  echo '{"n":1}' > /var/log/zcs-ng-essai/b/audit.jsonl
  AS=non
  if [ "${1:-}" = ajout-seul ] && chattr +a /var/log/zcs-ng-essai/b/audit.jsonl 2> /dev/null; then AS=oui; fi
  mkdir -p "$EXT/zcs-ng-essai-b" && ln -s "$JAR_A" "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar"
  mkdir -p "$SYSD/zcs-ng-essai-a.service.d"
  printf '[Service]\nEnvironment=ESSAI_DROPIN=oui\n' > "$SYSD/zcs-ng-essai-a.service.d/admin.conf"
  mkdir -p "${DROP_B%/*}"
  printf '[Service]\nEnvironment=ESSAI_CONFIG=oui\n' > "$DROP_B"
  C_DROPB=$(fiche "$DROP_B")
  install -d /etc/logrotate.d
  printf '%s\n' '/var/log/zcs-ng-essai/a/journal {' '    weekly' '    missingok' \
    '    create 0640 root zcs-ng-essai-a' '    su zcs-ng-essai-a zcs-ng-essai-a' '}' > "$ROT"
  chmod 0644 "$ROT"
  I_ROT=$(ids "$ROT")
  systemctl daemon-reload && systemctl restart zcs-ng-essai-a.service
  teneur /run/zcs-ng-essai-a-g.sock
  sleep 1
  U_A=$(uid zcs-ng-essai-a) U_B=$(uid zcs-ng-essai-b) G_A=$(gid zcs-ng-essai-a) G_B=$(gid zcs-ng-essai-b)
  R_ETC=$(releve /etc/zcs-ng-essai-a zcs-ng-essai-a.conf) R_LIB=$(releve /var/lib/zcs-ng-essai-a demarrages)
  C_CONF=$(fiche "$CONF_A")
  R_LOG=$(releve /var/log/zcs-ng-essai/a) R_LIBB=$(releve /var/lib/zcs-ng-essai-b demarrages)
  R_LOGB=$(releve /var/log/zcs-ng-essai/b)
  I_AUDIT=$(stat -c %i /var/log/zcs-ng-essai/b/audit.jsonl)
  P_LOG=$(ids /var/log/zcs-ng-essai)
  L_A=$(readlink "$SYSD/sockets.target.wants/zcs-ng-essai-a.socket")
  D_A=$(cat /var/lib/zcs-ng-essai-a/demarrages)
  local u
  for u in $(pref zcs-ng $A_ACTIVER_A $A_ACTIVER_B); do
    systemctl is-active --quiet "$u" || { ko "préparation : $u n'est pas en marche"; return 1; }
  done
  [ "$(instances 'zcs-ng-essai-a-g@*')" -ge 1 ] || { ko "préparation : aucune instance du gabarit"; return 1; }
  [ "$(tail -n 1 <<< "$D_A")" = "zcs-ng-essai-a oui" ] || { ko "préparation : drop-in non lu ($D_A)"; return 1; }
  [ -n "$L_A" ] || { ko "préparation : zcs-ng-essai-a.socket n'est pas activé"; return 1; }
  [ -f "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar" ] || { ko "préparation : l'extension ne mène pas au jar"; return 1; }
  return 0
}

# --- the checks once a module is moved
verifier_a() {
  vrai "E9 : fluid-ng-essai-a garde l'uid $U_A et le gid $G_A ; zcs-ng-essai-a n'existe plus" \
    test "$(uid fluid-ng-essai-a):$(gid fluid-ng-essai-a):$(uid zcs-ng-essai-a)$(gid zcs-ng-essai-a)" = "$U_A:$G_A:"
  local u pid
  for u in $(pref fluid-ng $A_ACTIVER_A); do vrai "E9 : $u en marche" systemctl is-active --quiet "$u"; done
  pid=$(systemctl show -p MainPID --value fluid-ng-essai-a.service)
  vrai "E9 : le service neuf tourne sous l'uid $U_A" test "$(awk '/^Uid:/ { print $2 }' "/proc/$pid/status")" = "$U_A"
  vrai "E7 : /var/lib/fluid-ng-essai-a : inodes, propriétaires, modes et contenus inchangés" \
    test "$(releve /var/lib/fluid-ng-essai-a demarrages)" = "$R_LIB"
  vrai "E7 : /etc/fluid-ng-essai-a inchangé, hors du réglage renommé" \
    test "$(releve /etc/fluid-ng-essai-a fluid-ng-essai-a.conf)" = "$R_ETC"
  vrai "n2 : le réglage renommé fluid-ng-essai-a.conf dans le chemin déplacé, inode et contenu gardés, sans l'ancien" \
    test "$(fiche "$CONF_N")" = "$C_CONF" -a ! -e /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf -a \
    ! -L /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf
  vrai "n2 : la mémoire du module note le renommage" grep -qxF "renomme aller $CONF_A" "$MEM/fluid-ng-essai-a"
  vrai "n2 : le journal le dit" consigne "renommé : /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf → $CONF_N"
  vrai "n2b : le fichier de drop-in déclaré, jamais là, est dit au journal" \
    consigne "à renommer absent sous ses deux noms : $ABSENT_A"
  vrai "E7 : /var/log/fluid-ng-essai/a inchangé" test "$(releve /var/log/fluid-ng-essai/a)" = "$R_LOG"
  vrai "E7 : /var/log/fluid-ng-essai a le propriétaire et le mode de l'ancien parent ($P_LOG)" \
    test "$(ids /var/log/fluid-ng-essai)" = "$P_LOG"
  for u in /etc/zcs-ng-essai-a /var/lib/zcs-ng-essai-a /var/log/zcs-ng-essai/a; do
    vrai "E7 : $u est un lien vers son nom neuf" test "$(readlink "$u")" = "$(sed 's/zcs-ng/fluid-ng/g' <<< "$u")"
  done
  vrai "E7, E11 : le service neuf lit l'état d'avant et le drop-in suivi (« fluid-ng-essai-a oui » ajouté)" \
    test "$(cat /var/lib/fluid-ng-essai-a/demarrages)" = "$D_A
fluid-ng-essai-a oui"
  vrai "E11 : le drop-in est sous le nom neuf, plus sous l'ancien" \
    test -f "$SYSD/fluid-ng-essai-a.service.d/admin.conf" -a ! -e "$SYSD/zcs-ng-essai-a.service.d"
  u=$SYSD/sockets.target.wants/fluid-ng-essai-a.socket
  vrai "E9b : liens d'activation refaits sous les noms neufs" \
    test "$(readlink "$u")" = "$(sed 's/zcs-ng/fluid-ng/g' <<< "$L_A")" -a -e "$u"
}
verifier_b() {
  vrai "E9 : fluid-ng-essai-b garde l'uid $U_B et le gid $G_B" \
    test "$(uid fluid-ng-essai-b):$(gid fluid-ng-essai-b):$(uid zcs-ng-essai-b)" = "$U_B:$G_B:"
  local u
  for u in $(pref fluid-ng $A_ACTIVER_B); do vrai "E9 : $u en marche" systemctl is-active --quiet "$u"; done
  vrai "E9a : le socket de b au groupe de a est au gid $G_A" test "$(stat -c %g /run/fluid-ng-essai-b-a.sock)" = "$G_A"
  vrai "E7 : /var/lib/fluid-ng-essai-b inchangé" test "$(releve /var/lib/fluid-ng-essai-b demarrages)" = "$R_LIBB"
  vrai "E7 : /var/log/fluid-ng-essai/b inchangé" test "$(releve /var/log/fluid-ng-essai/b)" = "$R_LOGB"
  vrai "n2 : le fichier déclaré, absent sous ses deux noms, est dit au journal" \
    consigne "à renommer absent sous ses deux noms : $ABSENT_B"
  vrai "n2b : le drop-in de b déplacé, son fichier renommé fluid-ng-essai-b-config.conf, inode et contenu gardés" \
    test "$(fiche "$DROP_BN")" = "$C_DROPB" -a ! -e "${DROP_BN%/*}/zcs-ng-essai-b-config.conf" -a \
    ! -e "${DROP_B%/*}"
  vrai "n2b : la mémoire de b note le renommage" grep -qxF "renomme aller $DROP_B" "$MEM/fluid-ng-essai-b"
  vrai "E12 : hors de la fenêtre, l'extension garde son nom, et son lien vise le jar neuf" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_N"
  vrai "E12 : pas de nom neuf hors de la fenêtre" test ! -e "$EXT/fluid-ng-essai-b"
  faux "E12 : aucun lien mort, le paquet vide posé" lien_mort
  if [ "$AS" = oui ]; then
    vrai "ajout seul : audit.jsonl garde son inode et son attribut" \
      test "$(stat -c %i /var/log/fluid-ng-essai/b/audit.jsonl)" = "$I_AUDIT" -a \
      -n "$(lsattr /var/log/fluid-ng-essai/b/audit.jsonl | cut -d' ' -f1 | tr -cd a)"
  fi
}
verifier_commun() {
  faux "E9b : aucun lien zcs-ng-essai* restant parmi les unités de l'administrateur" liens_anciens
  vrai "E10 (côté migrateur) : dpkg dit « upgrade » des deux paquets anciens" deux_upgrades
  faux "E10 (côté migrateur) : dpkg ne dit jamais « remove »" dpkg_remove
  vrai "journal : renommages consignés" consigne "utilisateur zcs-ng-essai-a → fluid-ng-essai-a"
  faux "journal : aucun contenu de fichier (le secret de l'essai n'y est pas)" grep -qF "$SECRET" "$JOURNAL"
  faux "sorties : le secret de l'essai n'y est pas" grep -qF "$SECRET" "$W/toutes.log"
}

# ============================================================ scenario 1: the empty packages come after the new ones
echo "== scénario 1 : paquets neufs d'abord, paquets vides ensuite"
if preparer; then
  # The guard: no new package unpacks before global.
  attendu "garde : fluid-ng-essai-a refusé avant le global" 1 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "garde : le refus dit de lancer l'installeur" dit "lancez"
  faux "garde : fluid-ng-essai-a n'est pas installé" installe fluid-ng-essai-a
  vrai "garde : rien n'a bougé (état, drop-in, comptes, service)" test \
    "$(releve /var/lib/zcs-ng-essai-a demarrages)" = "$R_LIB" -a -d "$SYSD/zcs-ng-essai-a.service.d" -a \
    "$(uid zcs-ng-essai-a)" = "$U_A" -a "$(systemctl is-active zcs-ng-essai-a.service)" = active
  # E9a, red: a socket of the new names, at a group not renamed yet, does not start.
  printf '[Socket]\nListenStream=/run/fluid-ng-essai-sonde.sock\nAccept=yes\nSocketGroup=fluid-ng-essai-a\n' \
    > /run/systemd/system/fluid-ng-essai-sonde.socket
  systemctl daemon-reload
  faux "E9a rouge : un socket au groupe fluid-ng-essai-a ne démarre pas tant que le groupe n'est pas renommé" \
    systemctl start fluid-ng-essai-sonde.socket
  systemctl reset-failed fluid-ng-essai-sonde.socket 2> /dev/null
  # E9b, red: the service stopped alone, its socket left: a connection starts it again, usermod refuses.
  systemctl stop zcs-ng-essai-a.service
  connexion /run/zcs-ng-essai-a.sock
  sleep 1
  vrai "E9b rouge : le socket laissé relance le service" systemctl is-active --quiet zcs-ng-essai-a.service
  vrai "E9b rouge : usermod -l refuse alors l'utilisateur" usermod_refuse
  D_A=$(cat /var/lib/zcs-ng-essai-a/demarrages)
  # What global would do; then a process of a zcs-ng account outside of its units: refused, nothing changed.
  attendu "etat global" 0 "$MIG" etat global
  vrai "etat global : il dit les comptes" grep -q "prévu : utilisateurs \[.*zcs-ng-essai-a" "$W/sortie.log"
  setpriv --reuid="$U_B" --regid="$G_B" --clear-groups sleep 600 &
  INTRUS=$!
  sleep 1
  attendu "global, un processus de zcs-ng-essai-b hors de ses unités : refus" 1 "$MIG" global
  vrai "le refus nomme le processus" dit "hors d'une unité"
  vrai "rien n'a changé : comptes, unités, mémoire" test "$(uid zcs-ng-essai-b)" = "$U_B" -a \
    "$(systemctl is-active zcs-ng-essai-b.service)" = active -a ! -e "$MEM/global"
  kill "$INTRUS"
  wait "$INTRUS" 2> /dev/null
  # global
  attendu "global" 0 "$MIG" global
  vrai "E9b : sockets et minuteries arrêtés avant les services (sortie)" ordre_dit
  faux "E9b : plus aucune unité zcs-ng-essai* en marche, instances du gabarit comprises" en_marche 'zcs-ng-essai-*'
  faux "E9b : aucun lien zcs-ng-essai* restant" liens_anciens
  vrai "E9a : comptes et groupes renommés d'un coup, numéros gardés" test \
    "$(uid fluid-ng-essai-a):$(uid fluid-ng-essai-b):$(gid fluid-ng-essai-a):$(gid fluid-ng-essai-b)" = \
    "$U_A:$U_B:$G_A:$G_B"
  vrai "E9a vert : le socket au groupe fluid-ng-essai-a démarre" systemctl start fluid-ng-essai-sonde.socket
  vrai "rotation : le fichier nomme fluid-ng-essai-a dans create et su, le reste inchangé" \
    rotation_nomme fluid-ng-essai-a
  vrai "rotation : propriétaire et mode gardés ($I_ROT), aucun fichier de passage" \
    test "$(ids "$ROT")" = "$I_ROT" -a ! -e "$ROT.migrer~"
  vrai "rotation : la sortie le dit" dit "rotation réécrite : $ROT"
  if command -v logrotate > /dev/null; then
    vrai "rotation : logrotate -d le lit, comptes connus" logrotate_lit
  else
    saute "rotation : logrotate absent, son avis n'est pas pris"
  fi
  systemctl stop fluid-ng-essai-sonde.socket
  rm -f /run/systemd/system/fluid-ng-essai-sonde.socket
  systemctl daemon-reload
  S_PW=$(cat /etc/passwd /etc/group | sha256sum)
  S_MEM=$(sha256sum < "$MEM/global")
  attendu "global rejoué" 0 "$MIG" global
  vrai "global rejoué : rien à faire" dit "rien à faire"
  vrai "global rejoué : comptes et mémoire inchangés" test "$(cat /etc/passwd /etc/group | sha256sum)" = "$S_PW" -a \
    "$(sha256sum < "$MEM/global")" = "$S_MEM"
  attendu "n2 : etat de fluid-ng-essai-a" 0 "$MIG" etat fluid-ng-essai-a $(avec_unites $UNITES_A) $ELEMENTS_A
  vrai "n2 : etat dit le renommage prévu" \
    dit "prévu : fichier (renommer) /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf → $CONF_N"
  # n2, refusal: the new name of the setting already there, in the old path. Nothing moves; nothing is overwritten.
  echo intrus > /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf
  attendu "n2 : nom neuf du réglage déjà présent : refus" 1 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "n2 : le refus le dit" dit "n'y est pas renommé, rien n'est écrasé"
  vrai "n2 : rien n'a bougé : /etc, l'état, le réglage et l'intrus" test ! -L /etc/zcs-ng-essai-a -a \
    ! -L /var/lib/zcs-ng-essai-a -a "$(fiche "$CONF_A")" = "$C_CONF" -a \
    "$(cat /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf)" = intrus
  rm -f /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf
  # E7, refusals: a new path present and not empty; a file in append-only. Nothing moves, not even the others.
  mkdir /var/lib/fluid-ng-essai-a && echo intrus > /var/lib/fluid-ng-essai-a/intrus
  attendu "E7 : neuf présent et différent : refus" 1 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "E7 : le refus le dit" dit "existe déjà"
  vrai "E7 : rien n'a bougé, ni l'état, ni /etc, ni le drop-in" test ! -L /var/lib/zcs-ng-essai-a -a \
    ! -L /etc/zcs-ng-essai-a -a -d "$SYSD/zcs-ng-essai-a.service.d" -a \
    "$(cat /var/lib/fluid-ng-essai-a/intrus)" = intrus -a "$(releve /var/lib/zcs-ng-essai-a demarrages)" = "$R_LIB"
  rm -rf /var/lib/fluid-ng-essai-a
  if chattr +a /var/log/zcs-ng-essai/a/journal 2> /dev/null; then
    attendu "E7 : fichier en ajout seul sous --chemin : refus" 1 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
    vrai "E7 : le refus nomme l'ajout seul" dit "ajout seul"
    chattr -a /var/log/zcs-ng-essai/a/journal
  else
    saute "E7 : ajout seul, le système de fichiers de /var/log ne garde pas les attributs"
  fi
  mkdir /etc/fluid-ng-essai-a
  # the new packages, the old ones still at 1.0
  attendu "fluid-ng-essai-a, l'ancien encore à 1.0" 0 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "E11 : la sortie dit le drop-in suivi" dit "drop-in de l'administrateur suivi"
  vrai "E7 : le répertoire neuf vide est remplacé" dit "répertoire vide ôté : /etc/fluid-ng-essai-a"
  attendu "suite : fluid-ng-essai-a prend la suite de zcs-ng-essai-a" 0 "$MIG" suite fluid-ng-essai-a
  # n2b, refusal: the new name of the drop-in's file already there, in the old drop-in. Nothing moves.
  printf '# intrus\n' > "${DROP_B%/*}/fluid-ng-essai-b-config.conf"
  attendu "n2b : nom neuf du fichier de drop-in déjà présent : refus" 1 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "n2b : le refus le dit" dit "n'y est pas renommé, rien n'est écrasé"
  vrai "n2b : rien n'a bougé : l'état de b, le drop-in, son fichier et l'intrus" test ! -L /var/lib/zcs-ng-essai-b \
    -a ! -e "${DROP_BN%/*}" -a "$(fiche "$DROP_B")" = "$C_DROPB" -a \
    "$(cat "${DROP_B%/*}/fluid-ng-essai-b-config.conf")" = "# intrus"
  rm -f "${DROP_B%/*}/fluid-ng-essai-b-config.conf"
  attendu "fluid-ng-essai-b, l'ancien encore à 1.0" 0 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E12 : hors de la fenêtre, l'extension garde son nom ; son lien vise déjà le jar neuf" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_N"
  vrai "E12 : la sortie le dit" dit "extension laissée"
  attendu "paquets vides" 0 dpkg -i "$DEB/zcs-ng-essai-a-2.0.deb" "$DEB/zcs-ng-essai-b-2.0.deb"
  verifier_a
  verifier_b
  verifier_commun
  # E12: the window with mailboxd running, then the window with mailboxd stopped.
  bash -c 'exec -a /opt/zimbra/mailboxd/essai sleep 600' &
  TENEURS="$TENEURS $!"
  sleep 1
  attendu "E12 : fenêtre dite, mailboxd en marche (l'installeur rejoue apres)" 0 env "$FEN" "$MIG" apres \
    fluid-ng-essai-b
  vrai "E12 : mailboxd en marche, l'extension garde son nom" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_N"
  vrai "E12 : pas de nom neuf, mailboxd en marche" test ! -e "$EXT/fluid-ng-essai-b"
  pkill -f '^/opt/zimbra/mailbox[d]/essai'
  sleep 1
  attendu "E12 : fenêtre, mailboxd arrêté" 0 env "$FEN" "$MIG" apres fluid-ng-essai-b
  vrai "E12 : l'extension est refaite sous le nom neuf, son lien sous le nom neuf, vers le jar neuf" \
    ext_forme "$EXT/fluid-ng-essai-b" fluid-ng-essai-b.jar "$JAR_N"
  vrai "E12 : l'ancien répertoire est ôté, sans lien (mailboxd chargerait l'extension deux fois)" \
    test ! -e "$EXT/zcs-ng-essai-b" -a ! -L "$EXT/zcs-ng-essai-b"
  faux "E12 : aucun lien mort" lien_mort
  # Idempotence: each verb run again does nothing.
  S_PW=$(cat /etc/passwd /etc/group | sha256sum)
  N_D=$(wc -l < /var/lib/fluid-ng-essai-a/demarrages)
  for v in "global" "avant fluid-ng-essai-a" "avant fluid-ng-essai-b" "apres fluid-ng-essai-a" \
    "apres fluid-ng-essai-b"; do
    attendu "rejoué : $v" 0 "$MIG" $v
    vrai "rejoué : $v ne fait rien" dit "rien à faire"
  done
  attendu "rejoué : fluid-ng-essai-a réinstallé (preinst upgrade)" 0 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "rejoué : comptes inchangés, service non relancé, état inchangé" test \
    "$(cat /etc/passwd /etc/group | sha256sum)" = "$S_PW" -a \
    "$(wc -l < /var/lib/fluid-ng-essai-a/demarrages)" = "$N_D" -a \
    "$(releve /var/lib/fluid-ng-essai-a demarrages)" = "$R_LIB"
  # The way back: each module, then global; then the old packages again. n2 first: the setting's old name there
  # again, in the new path: refused, nothing stopped, nothing overwritten.
  echo intrus > /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf
  attendu "n2 retour : l'ancien nom du réglage présent : refus" 1 "$MIG" retour fluid-ng-essai-a
  vrai "n2 retour : le refus le dit" dit "n'y est pas renommé, rien n'est écrasé"
  vrai "n2 retour : rien n'a bougé, le service neuf tourne" test -L /etc/zcs-ng-essai-a -a \
    "$(systemctl is-active fluid-ng-essai-a.service)" = active -a "$(fiche "$CONF_N")" = "$C_CONF" -a \
    "$(cat /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf)" = intrus
  rm -f /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf
  attendu "retour de fluid-ng-essai-a" 0 "$MIG" retour fluid-ng-essai-a
  attendu "retour de fluid-ng-essai-b, dans la fenêtre" 0 env "$FEN" "$MIG" retour fluid-ng-essai-b
  attendu "retour global" 0 "$MIG" retour global
  vrai "retour : comptes et groupes aux anciens noms, numéros gardés" test \
    "$(uid zcs-ng-essai-a):$(uid zcs-ng-essai-b):$(gid zcs-ng-essai-a):$(gid zcs-ng-essai-b):$(uid fluid-ng-essai-a)" \
    = "$U_A:$U_B:$G_A:$G_B:"
  vrai "retour : l'état aux anciens chemins, inchangé, sans lien" test ! -L /var/lib/zcs-ng-essai-a -a \
    "$(releve /var/lib/zcs-ng-essai-a demarrages)" = "$R_LIB" -a \
    "$(releve /etc/zcs-ng-essai-a zcs-ng-essai-a.conf)" = "$R_ETC" -a \
    "$(releve /var/log/zcs-ng-essai/a)" = "$R_LOG" -a "$(releve /var/lib/zcs-ng-essai-b demarrages)" = "$R_LIBB"
  vrai "retour : l'extension refaite sous l'ancien nom, vers le jar que l'ancien paquet remis apportera" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_A"
  vrai "retour : les chemins neufs ne sont plus là" test ! -e /var/lib/fluid-ng-essai-a -a \
    ! -e /etc/fluid-ng-essai-a -a ! -e /var/log/fluid-ng-essai -a ! -e "$EXT/fluid-ng-essai-b"
  vrai "retour : le fichier de rotation nomme de nouveau zcs-ng-essai-a" rotation_nomme zcs-ng-essai-a
  vrai "n2 retour : le réglage a repris son ancien nom, même inode ; le nom neuf n'est plus là" \
    test "$(fiche "$CONF_A")" = "$C_CONF" -a ! -e /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf
  faux "n2 retour : la mémoire ne note plus de renommage" grep -q '^renomme ' "$MEM/fluid-ng-essai-a"
  vrai "n2b retour : le drop-in de b sous l'ancien nom d'unité, son fichier sous l'ancien nom, même inode" \
    test "$(fiche "$DROP_B")" = "$C_DROPB" -a ! -e "${DROP_BN%/*}" -a \
    ! -e "${DROP_B%/*}/fluid-ng-essai-b-config.conf"
  faux "n2b retour : la mémoire de b ne note plus de renommage" grep -q '^renomme ' "$MEM/fluid-ng-essai-b"
  vrai "n2 retour : le journal le dit" \
    consigne "renommé : /etc/fluid-ng-essai-a/fluid-ng-essai-a.conf → /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf"
  vrai "retour : drop-in et liens aux anciens noms" test -f "$SYSD/zcs-ng-essai-a.service.d/admin.conf" -a \
    -L "$SYSD/sockets.target.wants/zcs-ng-essai-a.socket" -a ! -e "$SYSD/sockets.target.wants/fluid-ng-essai-a.socket"
  attendu "retour : les anciens paquets remis" 0 dpkg -i --force-downgrade "$DEB/zcs-ng-essai-a-1.0.deb" \
    "$DEB/zcs-ng-essai-b-1.0.deb"
  dpkg --purge fluid-ng-essai-a fluid-ng-essai-b > /dev/null 2>&1
  vrai "retour : l'ancien service repart, sous l'ancien nom, sur son état et son drop-in" test \
    "$(tail -n 1 /var/lib/zcs-ng-essai-a/demarrages)" = "zcs-ng-essai-a oui"
  vrai "retour : l'ancien paquet remis, l'extension mène à son jar" test -f "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar"
fi

# ============================================================ scenario 2: the empty packages come first
echo "== scénario 2 : paquets vides d'abord (fichiers d'unité partis, unités encore en marche), b avant a"
if preparer ajout-seul; then
  attendu "paquets vides avant tout" 0 dpkg -i --force-depends "$DEB/zcs-ng-essai-a-2.0.deb" \
    "$DEB/zcs-ng-essai-b-2.0.deb"
  vrai "les fichiers d'unité anciens sont partis" test ! -e /usr/lib/systemd/system/zcs-ng-essai-a.service
  vrai "les unités anciennes tournent encore, « not-found »" systemctl is-active --quiet zcs-ng-essai-a.service
  attendu "global, fichiers d'unité partis" 0 "$MIG" global
  faux "E9b : les unités sans fichier sont arrêtées aussi" en_marche 'zcs-ng-essai-*'
  faux "E9b : leurs liens sont ôtés par leur chemin" liens_anciens
  attendu "fluid-ng-essai-b d'abord, l'ancien déjà vide" 0 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E9a : b configuré avant a, son socket au groupe de a est en marche" \
    systemctl is-active --quiet fluid-ng-essai-b-a.socket
  attendu "fluid-ng-essai-a ensuite, l'ancien déjà vide" 0 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  verifier_a
  verifier_b
  [ "$AS" = oui ] || saute "ajout seul : le système de fichiers de /var/log ne garde pas les attributs"
  verifier_commun
fi

# ============================================================ counter-proofs: without its protection, the harm
# mutant <name> <sed expression>: a copy of the script without one protection, installed in its place.
mutant() {
  sed -e "$2" "$SRC" > "$W/mutant-$1"
  chmod 0755 "$W/mutant-$1"
  if cmp -s "$SRC" "$W/mutant-$1"; then ko "mutant $1 : l'expression ne change rien"; return 1; fi
  install -m 0755 "$W/mutant-$1" "$MIG"
}
echo "== contre-épreuves"
if preparer && mutant garde 's/^global_fait() {$/global_fait() { return 0/'; then
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant garde : déballé avant le global, le compte neuf naît d'un useradd, à un autre uid que $U_A" \
    test -n "$(uid fluid-ng-essai-a)" -a "$(uid fluid-ng-essai-a)" != "$U_A"
fi
if preparer && mutant ordre 's/_p=\$(d_abord "\$@")/_p=$(ensuite "$@")/; s/_s=\$(ensuite "\$@")/_s=$(d_abord "$@")/'
then
  connexion /run/zcs-ng-essai-a.sock
  "$MIG" global > "$W/sortie.log" 2>&1
  r=$?
  vrai "mutant ordre : services d'abord, le socket relance le service, global n'aboutit pas (code $r)" test "$r" != 0
  vrai "mutant ordre : zcs-ng-essai-a n'est pas renommé" test "$(uid zcs-ng-essai-a)" = "$U_A"
fi
if preparer && mutant liens 's/rm -f -- "\$_l" || echec "lien \$_l non ôté"/: "$_l"/'; then
  "$MIG" global > /dev/null 2>&1
  vrai "mutant liens : des liens zcs-ng-essai* restent" liens_anciens
fi
if preparer && mutant lien 's/if \[ "\$3" = oui \]; then ln -s/if false; then ln -s/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant lien : l'ancien chemin ne mène plus à l'état" test ! -e /var/lib/zcs-ng-essai-a
fi
if preparer && mutant ecrase 's/ETAT=conflit RAISON="\$2 existe déjà/ETAT=remplacer RAISON="\$2 existe déjà/'; then
  "$MIG" global > /dev/null 2>&1
  mkdir /var/lib/fluid-ng-essai-a && echo intrus > /var/lib/fluid-ng-essai-a/intrus
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant ecrase : sans le refus d'avance, /etc a déjà bougé quand l'état ne peut pas bouger" \
    test -L /etc/zcs-ng-essai-a
fi
if preparer && mutant dropin 's/for _d in \$(dropins "\$_u"); do prevoir aller/for _d in; do prevoir aller/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant dropin : le service neuf démarre sans le drop-in de l'administrateur" \
    test "$(tail -n 1 /var/lib/fluid-ng-essai-a/demarrages)" = "fluid-ng-essai-a sans"
fi
if preparer && mutant fenetre 's/^fenetre() {/fenetre() { return 0;/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant fenetre : un module seul, hors de la fenêtre, renomme l'extension" test ! -e "$EXT/zcs-ng-essai-b"
fi
if preparer && mutant mailboxd 's/^mailboxd_tourne() {/mailboxd_tourne() { return 1;/'; then
  "$MIG" global > /dev/null 2>&1
  bash -c 'exec -a /opt/zimbra/mailboxd/essai sleep 600' &
  TENEURS="$TENEURS $!"
  sleep 1
  env "$FEN" dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant mailboxd : dans la fenêtre, mailboxd en marche, l'extension est renommée" \
    test ! -e "$EXT/zcs-ng-essai-b"
fi
# Rotation, red: without the rewrite, the file names an account that is gone; logrotate stops on it.
if preparer && mutant rotation 's/^  for _f in \$ROT_A; do reecrire_rotation/  for _f in; do reecrire_rotation/'; then
  "$MIG" global > /dev/null 2>&1
  vrai "mutant rotation : le fichier nomme encore zcs-ng-essai-a, qui n'existe plus" \
    test "$(rotation_nomme zcs-ng-essai-a && echo oui):$(getent passwd zcs-ng-essai-a)" = oui:
  if command -v logrotate > /dev/null; then
    vrai "mutant rotation : logrotate -d dit le compte inconnu" logrotate_inconnu
  fi
fi
# E12, red as the relecture asked: the extension made again in the window, its link left on its old target; the
# empty package takes the old jar away, the link leads nowhere.
if preparer && mutant cible 's/^      _xt2=\$(neuf "\$_xt") _xe2=/      _xt2=$_xt _xe2=/'; then
  "$MIG" global > /dev/null 2>&1
  env "$FEN" dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  dpkg -i "$DEB/zcs-ng-essai-b-2.0.deb" >> "$W/sortie.log" 2>&1
  vrai "mutant cible : extension refaite, puis paquet vide posé : lien mort" lien_mort
fi
# E12, red out of the window: the links left on the old jar; the empty package takes it away.
if preparer && mutant viser 's/^  elif \[ "\$1" = aller \] && \[ -n "\$_xv" \]; then$/  elif false; then/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  dpkg -i "$DEB/zcs-ng-essai-b-2.0.deb" >> "$W/sortie.log" 2>&1
  vrai "mutant viser : hors de la fenêtre, paquet vide posé : lien mort" lien_mort
fi
# E12, the way back of an extension that kept its old name (installed out of the window, never in it): its links go
# back to the old jar, then the new package goes; no dead link. Red: without that, the purge leaves them dead.
retour_vise() { # global, the new package out of the window, its retour, its purge
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  "$MIG" retour fluid-ng-essai-b > "$W/sortie.log" 2>&1
  R_VISE=$?
  dpkg --purge fluid-ng-essai-b >> "$W/sortie.log" 2>&1
}
if preparer; then
  "$MIG" global > /dev/null 2>&1
  attendu "E12 retour : fluid-ng-essai-b posé hors de la fenêtre" 0 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E12 retour : l'extension garde son nom, ses liens vers le jar neuf" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_N"
  attendu "E12 retour : retour de fluid-ng-essai-b, hors de la fenêtre" 0 "$MIG" retour fluid-ng-essai-b
  vrai "E12 retour : ses liens visent de nouveau l'ancien jar" \
    ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_A"
  vrai "E12 retour : la sortie le dit" dit "ses liens visent de nouveau l'ancien jar"
  attendu "E12 retour : rejoué, rien à faire" 0 "$MIG" retour fluid-ng-essai-b
  vrai "E12 retour : rejoué, la sortie le dit" dit "rien à faire"
  attendu "E12 retour : le paquet neuf purgé" 0 dpkg --purge fluid-ng-essai-b
  faux "E12 retour : aucun lien mort" lien_mort
  vrai "E12 retour : le jar se lit par le lien" test -f "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar"
fi
if preparer && mutant retour-vise \
  's/^  if \[ "\$1" = retour \] && \[ ! -d "\$_xd" \] && \[ -d "\$_xa" \]; then _xd=\$_xa _xs=oui; fi$/  :/'; then
  retour_vise
  vrai "mutant retour-vise : retour hors de la fenêtre, puis purge du paquet neuf : lien mort" \
    test "$R_VISE" = 0 -a "$(lien_mort && echo mort)" = mort
fi
# n2, reds. Without the rename, the setting keeps its old name in the moved path: the new service, which reads
# the new name, does not start, and the postinst fails. Without the refusal before anything moves, the path has
# moved when the rename stops on the new name already there (mv -n leaves it: nothing is overwritten). Without the
# line in the memory, retour leaves the setting under its new name in the old path.
if preparer && mutant renommer 's/^  for _x in \$RENOMMER; do prevoir_fichier/  for _x in; do prevoir_fichier/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant renommer : le réglage garde son ancien nom dans le chemin déplacé, le service neuf ne démarre pas" \
    test -f /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf -a ! -e "$CONF_N" -a \
    "$(systemctl is-active fluid-ng-essai-a.service)" != active
fi
ECRASE_F='s/^  elif \[ -e "\$_a" \] || \[ -L "\$_a" \]; then$/  elif false; then/'
if preparer && mutant ecrase-fichier "$ECRASE_F"; then
  "$MIG" global > /dev/null 2>&1
  echo intrus > /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  r=$?
  vrai "mutant ecrase-fichier : sans le refus d'avance, /etc a déjà bougé quand le réglage ne peut pas l'être" \
    test -L /etc/zcs-ng-essai-a -a "$(fiche /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf)" = "$C_CONF" -a \
    "$(cat "$CONF_N")" = intrus
  # Which echec speaks depends on coreutils (mv -n's code when it skips): only the failure is judged.
  vrai "mutant ecrase-fichier : le renommage s'arrête, dpkg -i échoue (code $r)" test "$r" != 0
  vrai "mutant ecrase-fichier : le journal porte l'échec" consigne "échec : "
fi
# The red of the second guard (the old name gone after mv -n): without it and without the refusal before anything
# moves, where mv -n gives 0 when it skips (coreutils 8.32, Ubuntu 22.04's), nothing stops: dpkg -i passes, the
# setting keeps its old name, and the new service starts on the file that was there under the new name, which the
# service records (EnvironmentFile= overrides the drop-in's Environment=). Where mv -n gives non-0, its own echec
# stops first, and the guard has no red to show here.
SANS_GARDE='s/^    \[ ! -e "\$_de" \] && \[ ! -L "\$_de" \] || echec/    true || echec/'
if preparer && mutant ecrase-sans-garde "$ECRASE_F; $SANS_GARDE"; then
  mkdir -p "$W/mvn" && : > "$W/mvn/de" && : > "$W/mvn/a"
  if mv -n -T -- "$W/mvn/de" "$W/mvn/a" 2> /dev/null; then mvn=0; else mvn=$?; fi
  rm -f -- "$W/mvn/de" "$W/mvn/a"
  "$MIG" global > /dev/null 2>&1
  echo ESSAI_DROPIN=intrus > /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  r=$?
  if [ "$mvn" = 0 ]; then
    vrai "mutant ecrase-sans-garde : mv -n rend 0 quand il saute, rien n'arrête, dpkg -i passe (code $r)" \
      test "$r" = 0
    vrai "mutant ecrase-sans-garde : le réglage garde son ancien nom, le service neuf tourne" \
      test "$(fiche /etc/fluid-ng-essai-a/zcs-ng-essai-a.conf)" = "$C_CONF" -a \
      "$(systemctl is-active fluid-ng-essai-a.service)" = active
    vrai "mutant ecrase-sans-garde : le service neuf a démarré sur le fichier intrus" \
      grep -qxF "fluid-ng-essai-a intrus" /var/lib/fluid-ng-essai-a/demarrages
  else
    saute "mutant ecrase-sans-garde : mv -n rend $mvn quand il saute, son échec arrête avant la garde"
    vrai "mutant ecrase-sans-garde : dpkg -i échoue (code $r)" test "$r" != 0
  fi
fi
if preparer && mutant sans-marque \
  's/^    \[ "\$_s" != renommer \] || marquer "\$MEM_MOD" renomme/    [ "$_s" != renommer ] || : "$MEM_MOD" renomme/'
then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  "$MIG" retour fluid-ng-essai-a >> "$W/sortie.log" 2>&1
  vrai "mutant sans-marque : retour laisse le réglage sous son nom neuf, dans l'ancien chemin" \
    test -f /etc/zcs-ng-essai-a/fluid-ng-essai-a.conf -a ! -e "$CONF_A"
fi
# e2: lib/ext at zimbra, as zmfixperms -extended leaves it, and the extension's directory at root:root 0755, as
# zcs-ng-convert-config makes it: zimbra, who writes there, cannot. Refused from avant, nothing changed, with what to
# do; given to zimbra, the extension is aimed out of the window, then made again in it, by zimbra. Red: without the
# check, avant moves the state, then apres stops on the first link: the postinst fails, the module stays stopped.
zimbra_ext() { # lib/ext at zimbra; the account zimbra made if the machine has none
  [ $OPT_CREE = oui ] || { saute "e2 : /opt/zimbra existait avant l'essai, lib/ext reste à root"; return 1; }
  if ! getent passwd zimbra > /dev/null; then
    { getent group zimbra > /dev/null || groupadd --system zimbra; } &&
      useradd --system -g zimbra --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin zimbra ||
      { ko "e2 : compte zimbra non créé"; return 1; }
    ZIMBRA_CREE=oui
  fi
  chown zimbra:zimbra "$EXT"
}
a_zimbra() { test "$(stat -c %U "$1")" = zimbra; }
if preparer && zimbra_ext; then
  "$MIG" global > /dev/null 2>&1
  vrai "e2 : lib/ext à zimbra, l'extension à root:root 0755" \
    test "$(stat -c %U "$EXT"):$(stat -c '%U:%G %a' "$EXT/zcs-ng-essai-b")" = "zimbra:root:root 755"
  attendu "e2 : fluid-ng-essai-b refusé dès avant" 1 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "e2 : le refus dit quoi faire" dit "chown zimbra:zimbra $EXT/zcs-ng-essai-b"
  vrai "e2 : rien n'a bougé, l'état de b est à son ancien chemin" test ! -L /var/lib/zcs-ng-essai-b -a \
    ! -e /var/lib/fluid-ng-essai-b -a "$(releve /var/lib/zcs-ng-essai-b demarrages)" = "$R_LIBB"
  vrai "e2 : l'extension mène encore à l'ancien jar" ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_A"
  faux "e2 : fluid-ng-essai-b n'est pas installé" installe fluid-ng-essai-b
  chown zimbra:zimbra "$EXT/zcs-ng-essai-b"
  attendu "e2 : l'extension rendue à zimbra, fluid-ng-essai-b posé hors de la fenêtre" 0 \
    dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "e2 : ses liens visent le jar neuf" ext_forme "$EXT/zcs-ng-essai-b" zcs-ng-essai-b.jar "$JAR_N"
  vrai "e2 : le lien est posé par zimbra" a_zimbra "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar"
  attendu "e2 : paquet vide" 0 dpkg -i "$DEB/zcs-ng-essai-b-2.0.deb"
  attendu "e2 : fenêtre, mailboxd arrêté" 0 env "$FEN" "$MIG" apres fluid-ng-essai-b
  vrai "e2 : l'extension refaite sous le nom neuf" ext_forme "$EXT/fluid-ng-essai-b" fluid-ng-essai-b.jar "$JAR_N"
  vrai "e2 : le répertoire neuf est à zimbra" a_zimbra "$EXT/fluid-ng-essai-b"
  vrai "e2 : l'ancien répertoire est ôté" test ! -e "$EXT/zcs-ng-essai-b" -a ! -L "$EXT/zcs-ng-essai-b"
  faux "e2 : aucun lien mort" lien_mort
fi
if preparer && zimbra_ext && mutant proprio 's/^ext_a_auteur() {$/ext_a_auteur() { return 0/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant proprio : l'état de b est déplacé, puis apres s'arrête au premier lien de l'extension" \
    test -L /var/lib/zcs-ng-essai-b -a "$(readlink "$EXT/zcs-ng-essai-b/zcs-ng-essai-b.jar")" = "$JAR_A"
  vrai "mutant proprio : le postinst de fluid-ng-essai-b échoue, le module reste arrêté" \
    test "$(installe fluid-ng-essai-b && echo oui):$(systemctl is-active fluid-ng-essai-b.service)" != oui:active
fi
# A stop between mv and ln (a copy of the script that leaves there), then the true script run again: it makes the
# link after its mark « lier ». Red: the same stop without the mark, the run again leaves the old path without link.
COUPE='s/^  mv -T -- "\$1" "\$2" || echec "mv \$1 \$2"$/&; exit 2/'
if preparer && mutant coupe "$COUPE"; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "reprise : coupé entre mv et ln, /etc/zcs-ng-essai-a est parti sans son lien" \
    test ! -e /etc/zcs-ng-essai-a -a ! -L /etc/zcs-ng-essai-a -a -d /etc/fluid-ng-essai-a
  installer_migrer "$SRC"
  attendu "reprise : le vrai script rejoué" 0 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
  vrai "reprise : la sortie le dit" dit "lien posé à la reprise : /etc/zcs-ng-essai-a"
  for u in /etc/zcs-ng-essai-a /var/lib/zcs-ng-essai-a /var/log/zcs-ng-essai/a; do
    vrai "reprise : $u est un lien vers son nom neuf" test "$(readlink "$u")" = "$(sed 's/zcs-ng/fluid-ng/g' <<< "$u")"
  done
  vrai "reprise : /etc/fluid-ng-essai-a inchangé, le réglage renommé après la reprise" test \
    "$(releve /etc/fluid-ng-essai-a fluid-ng-essai-a.conf)" = "$R_ETC" -a "$(fiche "$CONF_N")" = "$C_CONF"
  faux "reprise : aucune marque restée" grep -qE '^(lier|revoir) ' "$MEM/fluid-ng-essai-a"
fi
if preparer && mutant sans-lier "$COUPE; s/|| marquer \"\$MEM_MOD\" lier/|| : \"\$MEM_MOD\" lier/"; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  installer_migrer "$SRC"
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  vrai "mutant sans-lier : rejoué, /etc/zcs-ng-essai-a reste sans lien" \
    test ! -e /etc/zcs-ng-essai-a -a ! -L /etc/zcs-ng-essai-a
fi
# E7, red: a writer the global gesture did not stop (here root's) writes during the move: the digests differ and
# the migrer stops (its code 2, dpkg's 1), where a plain mv would say nothing. Run again while it writes: stopped
# again, after its mark « revoir »; once it stops: the digest taken again, said, and the path let go.
# Red of the mark: without it, the run again lets the path go while the writer still writes.
ecrivain() {
  (while :; do echo x >> /var/lib/zcs-ng-essai-b/donnee; done) 2> /dev/null &
  ECRIVAIN=$!
  TENEURS="$TENEURS $ECRIVAIN"
  sleep 1
}
if preparer; then
  "$MIG" global > /dev/null 2>&1
  ecrivain
  attendu "E7 rouge : un écrivain pendant le déplacement : arrêt" 1 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E7 rouge : la sortie dit le relevé changé" dit "changés pendant le déplacement"
  attendu "E7 : rejoué, l'écrivain toujours là : arrêt encore" 1 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E7 : la sortie dit que l'arbre change encore" dit "change encore"
  kill "$ECRIVAIN"
  wait "$ECRIVAIN" 2> /dev/null
  attendu "E7 : rejoué, l'écrivain arrêté" 0 dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  vrai "E7 : le relevé est refait et dit" dit "relevé refait : /var/lib/fluid-ng-essai-b ne change plus"
  vrai "E7 : le lien de l'ancien nom est là" test "$(readlink /var/lib/zcs-ng-essai-b)" = /var/lib/fluid-ng-essai-b
  vrai "journal : le relevé refait y est" consigne "relevé refait : /var/lib/fluid-ng-essai-b"
fi
if preparer && mutant sans-revoir 's/^  marquer "\$MEM_MOD" revoir/  : "$MEM_MOD" revoir/'; then
  "$MIG" global > /dev/null 2>&1
  ecrivain
  dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb" > "$W/sortie.log" 2>&1
  attendu "mutant sans-revoir : rejoué, l'écrivain toujours là, le chemin passe" 0 \
    dpkg -i "$DEB/fluid-ng-essai-b-2.0.deb"
  kill "$ECRIVAIN"
  wait "$ECRIVAIN" 2> /dev/null
fi
# suite on a server that never had the module: a first installation. Red: without the line « suite oui », a module
# that ran under its old name is taken for a first installation, and its postinst skips what the old one did on an
# upgrade.
nettoyer
installer_migrer "$SRC"
attendu "suite : serveur sans zcs-ng, global sans rien à faire" 0 "$MIG" global
attendu "suite : fluid-ng-essai-a installé à neuf" 0 dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb"
attendu "suite : installé à neuf, première installation" 1 "$MIG" suite fluid-ng-essai-a
vrai "suite : la sortie le dit" dit "première installation"
if preparer && mutant sans-suite 's/^  \[ \$SUITE = non \] || echo "suite oui"/  true || echo "suite oui"/'; then
  "$MIG" global > /dev/null 2>&1
  dpkg -i "$DEB/fluid-ng-essai-a-2.0.deb" > "$W/sortie.log" 2>&1
  attendu "mutant sans-suite : le module déplacé est pris pour une première installation" 1 \
    "$MIG" suite fluid-ng-essai-a
fi

nettoyer
rm -f "$MIG"
rmdir /usr/lib/fluid-ng /var/lib/fluid-ng 2> /dev/null
if [ $ZIMBRA_CREE = oui ]; then userdel zimbra > /dev/null 2>&1; groupdel zimbra > /dev/null 2>&1; fi
if [ $echec = 0 ]; then
  rm -rf "$W"
  echo "essai-migrer : OK"
  exit 0
fi
echo "sorties gardées : $W/toutes.log"
echo "essai-migrer : ÉCHEC"
exit 1
