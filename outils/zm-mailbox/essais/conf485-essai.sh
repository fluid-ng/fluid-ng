#!/bin/bash
# Essay for zm-mailbox 0092: localconfig.xml of a machine is not replaced when zimbra-common-mbox-conf is installed over an older one.
# Runs as root in a throw-away container (build image of the series). No Zimbra, only dpkg and the package's own scripts.
#   conf485-essai.sh <old.deb> <new.deb> <old-style-newer.deb>
#     old.deb            : zimbra-common-mbox-conf as shipped before the fix (localconfig.xml owned by the package)
#     new.deb            : the package of the fix
#     old-style-newer.deb: a package WITHOUT the fix but of a newer version than old.deb (red run)
#     first-fix.deb      : (optional) the first version of the fix (postinst with mv -f over an existing file), for the red of 4d
# --force-depends: the dependencies of the package (Zimbra components) are not in the container; what is under test is the
# package's own files and maintainer scripts, which run the same way.
set -u
OLD=$(readlink -f "$1") NEW=$(readlink -f "$2") OLDN=$(readlink -f "$3") FIRST=${4:+$(readlink -f "$4")}
for f in "$OLD" "$NEW" "$OLDN"; do [ -f "$f" ] || { echo "arrêt : $f absent"; exit 2; }; done
L=/opt/zimbra/conf/localconfig.xml
PROD_MD5=353eeb4d2d51253b906e58f180fc5615
fails=0
ok() { echo "ok   $1"; }
ko() { echo "ECHEC $1"; fails=$((fails + 1)); }
inst() { dpkg --force-depends --auto-deconfigure -i "$1" > /tmp/dpkg.out 2>&1 || { echo "dpkg -i $1 : code $?"; cat /tmp/dpkg.out; }; }
reset() { dpkg --force-depends -P zimbra-common-mbox-conf > /dev/null 2>&1; rm -rf /opt/zimbra; }
machine_config() { mkdir -p /opt/zimbra/conf; printf '<localconfig>\n  <key name="machine_value"><value>KEEP-ME</value></key>\n</localconfig>\n' > $L; }
mdsum() { md5sum < "$1" | cut -d' ' -f1; }

echo "== 1. package of the fix over the old one, machine's config in place"
reset; inst "$OLD"; machine_config; before=$(mdsum $L)
inst "$NEW"
[ "$(mdsum $L)" = "$before" ] && ok "config of the machine unchanged after the upgrade" || ko "config replaced (md5 $(mdsum $L))"
[ ! -e $L.dpkg-keep ] && ok "no .dpkg-keep left" || ko ".dpkg-keep left"
[ -f $L.production ] && ok "localconfig.xml.production shipped" || ko ".production missing"
[ "$(mdsum $L.production)" = "$PROD_MD5" ] && ok ".production = skeleton $PROD_MD5" || ko ".production md5 $(mdsum $L.production)"

echo "== 2. fresh installation (no file): created from .production"
reset; inst "$NEW"
[ -f $L ] && [ "$(mdsum $L)" = "$PROD_MD5" ] && ok "localconfig.xml created from .production (md5 $PROD_MD5)" || ko "fresh install: file missing or different"
[ ! -e $L.dpkg-keep ] && ok "no .dpkg-keep left" || ko ".dpkg-keep left"

echo "== 3. route of the GA: the same package installed again over itself, machine's config in place"
reset; inst "$NEW"; machine_config; before=$(mdsum $L)
inst "$NEW"
[ "$(mdsum $L)" = "$before" ] && ok "config unchanged on a second installation of the same package" || ko "config replaced"
[ ! -e $L.dpkg-keep ] && ok "no .dpkg-keep left" || ko ".dpkg-keep left"

echo "== 4. owner and mode of the machine's config kept over the package of the fix"
id zimbra > /dev/null 2>&1 || useradd -r -M zimbra
reset; inst "$OLD"; machine_config; chmod 640 $L; chown zimbra:zimbra $L
inst "$NEW"
[ "$(stat -c %a $L)" = 640 ] && ok "mode 640 kept" || ko "mode $(stat -c %a $L)"
[ "$(stat -c %U:%G $L)" = zimbra:zimbra ] && ok "owner zimbra:zimbra kept" || ko "owner $(stat -c %U:%G $L)"

echo "== 4b. a stale .dpkg-keep must not overwrite the current file"
reset; inst "$OLD"; machine_config; before=$(mdsum $L)
printf '<localconfig>STALE</localconfig>\n' > $L.dpkg-keep
inst "$NEW"
[ "$(mdsum $L)" = "$before" ] && ok "current file kept, the stale copy did not overwrite it" || ko "current file replaced by a stale .dpkg-keep"
[ ! -e $L.dpkg-keep ] && ok "stale .dpkg-keep removed" || ko ".dpkg-keep left"

echo "== 4c. a symbolic link is kept as a link"
reset; inst "$OLD"; mkdir -p /srv/zl; printf '<localconfig>LINKED</localconfig>\n' > /srv/zl/real.xml
rm -f $L; ln -s /srv/zl/real.xml $L
inst "$NEW"
[ -L $L ] && [ "$(readlink $L)" = /srv/zl/real.xml ] && ok "link kept, target /srv/zl/real.xml" || ko "link lost ($(ls -l $L 2>&1))"
[ ! -e $L.dpkg-keep ] && [ ! -L $L.dpkg-keep ] && ok "no .dpkg-keep left" || ko ".dpkg-keep left"

echo "== 4d. the postinst alone, run with configure, over an existing file and an older .dpkg-keep (what 4b cannot tell apart)"
reset; inst "$NEW"; machine_config; before=$(mdsum $L)
printf '<localconfig>STALE</localconfig>\n' > $L.dpkg-keep
dpkg-deb -e "$NEW" /tmp/ctl-new; sh /tmp/ctl-new/postinst configure
[ "$(mdsum $L)" = "$before" ] && ok "postinst of the package: current file kept" || ko "postinst of the package replaced the current file"
[ ! -e $L.dpkg-keep ] && ok "stale .dpkg-keep removed" || ko ".dpkg-keep left"
if [ -n "$FIRST" ]; then
    machine_config; printf '<localconfig>STALE</localconfig>\n' > $L.dpkg-keep
    dpkg-deb -e "$FIRST" /tmp/ctl-first; sh /tmp/ctl-first/postinst configure
    if [ "$(mdsum $L)" = "$before" ]; then echo "ECHEC (red attendu) : le premier postinst n'a pas remplacé le fichier"; fails=$((fails + 1))
    else echo "ok   (rouge attendu) the first postinst (mv -f) replaced the current file with the stale copy"; fi
fi

echo "== 5. red run: old-style package of a newer version over the old one (no fix): the config is replaced"
reset; inst "$OLD"; machine_config; before=$(mdsum $L)
inst "$OLDN"
if [ "$(mdsum $L)" = "$before" ]; then echo "ECHEC (red attendu) : la config n'a pas été remplacée par le paquet sans correctif"; fails=$((fails + 1))
else echo "ok   (rouge attendu) config replaced by the skeleton, md5 $(mdsum $L)"; fi

echo "== bilan : $fails échec(s)"
exit $fails
