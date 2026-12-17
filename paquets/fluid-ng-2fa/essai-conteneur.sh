#!/bin/bash
# Test of a built fluid-ng-2fa, in a disposable amd64 Ubuntu container, without Zimbra: install
# by dpkg, then the paths of fluid-ng-2fa-config under their real users. zmmailboxdctl and
# curl are replaced by stand-ins that keep a trace of their calls: the mailboxd stand-in
# "loads" the extension if, at its start, the link leads to a jar readable by zimbra; the
# curl one answers like mailboxd to the probe. python3 comes from the Ubuntu archive (network): status reads the
# core's jar with it.
#
# Usage (workstation, Apple "container"):
#   container run --rm --user 0:0 --arch amd64 --rosetta --memory 2g \
#     --volume "$PWD/paquets/fluid-ng-2fa:/home/essai" --volume "<directory of the .deb>:/home/deb" \
#     <Ubuntu image> /home/essai/essai-conteneur.sh /home/deb/fluid-ng-2fa_<version>_all.deb
set -u
DEB=${1:?usage: essai-conteneur.sh <fluid-ng-2fa.deb>}
echec=0
ok() { echo "ok: $*"; }
ko() { echo "FAIL: $*"; echec=1; }
attendu() { # attendu <description> <expected code> <command…>
  local d=$1 c=$2; shift 2
  "$@" >/tmp/sortie.log 2>&1
  local r=$?
  if [ "$r" -eq "$c" ]; then ok "$d (code $r)"; else ko "$d: code $r, expected $c: $(tail -n 3 /tmp/sortie.log | tr '\n' ' ')"; fi
}
appels() { [ -f "$T/zmmailboxdctl" ] && grep -c " restart" "$T/zmmailboxdctl" || echo 0; }

CONFIG=/usr/sbin/fluid-ng-2fa-config
JAR=/usr/lib/fluid-ng-2fa/zetatwofactorauth.jar
EXT=/opt/zimbra/lib/ext
DIR=$EXT/fluid-ng-2fa
LINK=$DIR/zetatwofactorauth.jar
T=/tmp/doublures
mkdir -p "$T"
chmod 1777 "$T" # the stand-ins write as zimbra and as nobody

# --- stand-ins: a cleanly installed Zimbra, tree owned by root as its packages leave it
useradd -r -U -d /opt/zimbra -s /bin/bash zimbra
install -d -o root -g root -m 0755 /opt/zimbra /opt/zimbra/lib "$EXT" "$EXT/twofactorauth" /opt/zimbra/bin
cat > /opt/zimbra/bin/zmmailboxdctl <<'EOF'
#!/bin/bash
T=/tmp/doublures
echo "$(id -un) $*" >> $T/zmmailboxdctl
case "$1" in
  status) [ -e $T/mailboxd-tourne ] && exit 0; exit 1 ;;
  restart|start)
    [ ! -e $T/mailboxd-bloque ] || sleep 300
    # What ExtensionUtil would do at start: one subdirectory per extension, each readable
    # file (link followed) enters its loader.
    rm -f $T/chargee
    if [ -r /opt/zimbra/lib/ext/fluid-ng-2fa/zetatwofactorauth.jar ] && [ ! -e $T/extension-cassee ]; then
      touch $T/chargee
    fi
    touch $T/mailboxd-tourne
    exit 0 ;;
  stop) rm -f $T/mailboxd-tourne $T/chargee; exit 0 ;;
esac
exit 1
EOF
chmod 755 /opt/zimbra/bin/zmmailboxdctl
# The probe: AUTH_REQUIRED if an extension registered the request, UNKNOWN_DOCUMENT if not.
cat > /usr/bin/curl <<'EOF'
#!/bin/bash
T=/tmp/doublures
echo "$(id -un) $*" >> $T/curl
[ -e $T/mailboxd-tourne ] || exit 7
if [ -e $T/chargee ]; then code=service.AUTH_REQUIRED; else code=service.UNKNOWN_DOCUMENT; fi
echo "<soap:Envelope xmlns:soap=\"http://www.w3.org/2003/05/soap-envelope\"><soap:Body><soap:Fault><soap:Detail><Error xmlns=\"urn:zimbra\"><Code>$code</Code></Error></soap:Detail></soap:Fault></soap:Body></soap:Envelope>"
EOF
chmod 755 /usr/bin/curl
touch "$T/mailboxd-tourne"
export FLUIDNG_2FA_DELAI_REDEMARRAGE=20 FLUIDNG_2FA_ATTENTE_CHARGEMENT=15

# Ubuntu from fr.archive.ubuntu.com, every pocket, security included: an outage of archive.ubuntu.com or
# security.ubuntu.com stops no test. The image names them in sources.list (jammy) or in ubuntu.sources
# (deb822, noble); ports.ubuntu.com (arm64) stays.
for f in /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources; do
  [ ! -f "$f" ] ||
    sed -i -E 's#http://(archive|security)\.ubuntu\.com/ubuntu#http://fr.archive.ubuntu.com/ubuntu#g' "$f"
done

# --- python3, for the core's check in status: installed before the package, since apt refuses to work next to a
# package installed with --force-depends
apt-get update -qq >/tmp/apt.log 2>&1 && apt-get install -y -qq --no-install-recommends python3 >>/tmp/apt.log 2>&1 \
  && ok "python3 installed: $(python3 -V 2>&1)" || ko "apt-get install python3: $(tail -n 3 /tmp/apt.log)"

# --- install: the package enables nothing, and nothing is within zimbra's reach
# --- the migrator: a separate package (Pre-Depends). Stand-in that logs its calls in /var/tmp/migrer.log and answers
# "suite" with the code in /var/tmp/migrer-suite (1: first install, 0: module moved, 3: refusal).
faux_migrer() {
  local d
  d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/usr/lib/fluid-ng"
  printf 'Package: fluid-ng-migrer\nVersion: 0.1.0\nArchitecture: all\nMaintainer: essai <essai@exemple.invalid>\nDescription: stand-in for the test\n' >"$d/DEBIAN/control"
  printf '#!/bin/sh\necho "$*" >>/var/tmp/migrer.log\n[ "$1" != suite ] || exit "$(cat /var/tmp/migrer-suite 2>/dev/null || echo 1)"\nexit 0\n' >"$d/usr/lib/fluid-ng/fluid-ng-migrer"
  chmod 0755 "$d/usr/lib/fluid-ng/fluid-ng-migrer"
  dpkg-deb --build "$d" /tmp/fluid-ng-migrer.deb >/dev/null && dpkg -i /tmp/fluid-ng-migrer.deb >/dev/null 2>&1 || ko "migrator stand-in"
  rm -rf "$d"
  : >/var/tmp/migrer.log
  echo 1 >/var/tmp/migrer-suite
}
faux_migrer

dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg -i (see /tmp/dpkg.log): $(tail -n 3 /tmp/dpkg.log)"
echo "dpkg: $(dpkg-query -W -f='${Status} ${Version}' fluid-ng-2fa)"
[ ! -e "$DIR" ] && [ "$(appels)" -eq 0 ] && ok "postinst enables nothing" || ko "postinst placed the link or restarted mailboxd"
# --- migrator: preinst passes the former items, postinst calls apres then suite
[ "$(grep '^avant ' /var/tmp/migrer.log | sort -u)" = 'avant fluid-ng-2fa --chemin /etc/zcs-ng-2fa --chemin /var/lib/zcs-ng-2fa --extension /opt/zimbra/lib/ext/zcs-ng-2fa --renommer /etc/zcs-ng-2fa/zcs-ng-2fa.conf' ] \
  && ok "preinst: avant fluid-ng-2fa, with the former items" || ko "preinst: $(grep '^avant ' /var/tmp/migrer.log | sort -u)"
grep -qx 'apres fluid-ng-2fa' /var/tmp/migrer.log && grep -qx 'suite fluid-ng-2fa' /var/tmp/migrer.log \
  && ok "postinst: apres, then suite" || ko "postinst: calls $(tr '\n' '|' </var/tmp/migrer.log)"
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "jar owned by root, 644" || ko "jar: $(stat -c '%U:%G %a' "$JAR")"
su -s /bin/bash zimbra -c "echo x >> $JAR" 2>/dev/null && ko "zimbra can write the jar"
su -s /bin/bash zimbra -c "touch /usr/lib/fluid-ng-2fa/essai" 2>/dev/null && ko "zimbra can write in the jar's tree"
su -s /bin/bash zimbra -c "test -r $JAR" && ok "jar readable by zimbra" || ko "jar unreadable by zimbra"
attendu "status before install" 3 "$CONFIG" status
attendu "usage" 2 "$CONFIG" autre
attendu "unknown option" 2 "$CONFIG" install --pirate
attendu "port refused" 2 "$CONFIG" install --port-admin '7071;id'

# --- prerequisites missing: clean failure, nothing left behind
mv /opt/zimbra/bin/zmmailboxdctl /opt/zimbra/bin/zmmailboxdctl.garde
attendu "install without zmmailboxdctl" 3 "$CONFIG" install
mv /opt/zimbra/bin/zmmailboxdctl.garde /opt/zimbra/bin/zmmailboxdctl
[ ! -e "$DIR" ] && ok "no link left" || ko "link left"

# --- another two-factor extension: refused, then set aside on request
echo "NE jar" > "$EXT/twofactorauth/zimbratwofactorauth.jar"
attendu "install next to the NE extension" 4 "$CONFIG" install
[ -f "$EXT/twofactorauth/zimbratwofactorauth.jar" ] && [ ! -e "$DIR" ] && ok "refusal: nothing touched" || ko "refusal: state modified"
grep -q 'zimbratwofactorauth.jar' /tmp/sortie.log && ok "refusal: the extension is named" || ko "refusal: extension not named"
attendu "status, other extension present" 1 "$CONFIG" status
attendu "install --ecarter-autre" 0 "$CONFIG" install --ecarter-autre
[ ! -e "$EXT/twofactorauth/zimbratwofactorauth.jar" ] && ok "NE extension set aside" || ko "NE extension still there"
ecarte=$(find /var/lib/fluid-ng-2fa/ecartes -type f -name '*zimbratwofactorauth.jar' | head -n 1)
[ -n "$ecarte" ] && [ "$(cat "$ecarte")" = "NE jar" ] && ok "NE extension kept: $ecarte" || ko "NE extension lost"
[ "$(stat -c '%U %a' /var/lib/fluid-ng-2fa/ecartes)" = "root 700" ] && ok "ecartes: root, 700" || ko "ecartes: $(stat -c '%U %a' /var/lib/fluid-ng-2fa/ecartes)"

# --- install: link, restart by zimbra, probe as nobody
[ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$JAR" ] && ok "link to the package's jar" || ko "link: $(ls -l "$LINK" 2>&1)"
[ "$(stat -c '%U:%G %a' "$DIR")" = "root:root 755" ] && ok "link directory owned by root, 755" || ko "directory: $(stat -c '%U:%G %a' "$DIR")"
[ "$(appels)" -eq 1 ] && ok "mailboxd restarted once" || ko "restarts: $(appels)"
grep -qv '^zimbra ' "$T/zmmailboxdctl" && ko "zmmailboxdctl called outside zimbra" || ok "zmmailboxdctl always as zimbra"
if [ ! -s "$T/curl" ]; then ko "probe never run"
elif grep -qv '^nobody ' "$T/curl"; then ko "probe outside nobody: $(grep -v '^nobody ' "$T/curl" | head -n 1)"
else ok "probe as nobody"; fi
grep -q 'https://127.0.0.1:7071/service/admin/soap' "$T/curl" && ok "probe on the admin port" || ko "probe: $(tail -n 1 "$T/curl")"
attendu "status active" 0 "$CONFIG" status
grep -qx 'chargee=oui' /tmp/sortie.log && ok "status: extension loaded" || ko "status: $(tr '\n' ' ' < /tmp/sortie.log)"

# --- the core: status reads LdapLockoutPolicy in zimbrastore.jar, under nobody. Without python3, without the jar,
# or with a jar nobody cannot read: coeur=inconnue, and the code stays. A class without the method: status fails.
CORE=/opt/zimbra/lib/jars/zimbrastore.jar
coeur() { grep -qx "coeur=$1" /tmp/sortie.log; }
fake_core() { # fake_core <content of LdapLockoutPolicy.class>
  python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("com/zimbra/cs/account/ldap/LdapLockoutPolicy.class", sys.argv[2])' "$CORE" "$1" && chmod 644 "$CORE"
}
coeur inconnue && ok "without the core's jar: coeur=inconnue, code kept" \
  || ko "without the core's jar: $(tr '\n' ' ' < /tmp/sortie.log)"
install -d -o root -g root -m 0755 /opt/zimbra/lib/jars
fake_core "failedSecondFactorLogin"
attendu "status, core without the method" 1 "$CONFIG" status
coeur non && grep -q 'zimbra-common-core-jar' /tmp/sortie.log && ok "core without the method: coeur=non, and says so" \
  || ko "core without the method: $(tr '\n' ' ' < /tmp/sortie.log)"
mv /usr/bin/python3 /usr/bin/python3.garde
attendu "status, without python3" 0 "$CONFIG" status
mv /usr/bin/python3.garde /usr/bin/python3
coeur inconnue && ok "without python3: coeur=inconnue" || ko "without python3: $(tr '\n' ' ' < /tmp/sortie.log)"
chmod 600 "$CORE"
attendu "status, core's jar unreadable by nobody" 0 "$CONFIG" status
coeur inconnue && ok "the core's jar is read as nobody" \
  || ko "core's jar owned by root 600: $(tr '\n' ' ' < /tmp/sortie.log)"
fake_core "failedSecondFactorLogin successfulSecondFactorLogin"
attendu "status, core with the method" 0 "$CONFIG" status
coeur oui && ok "core with the method: coeur=oui" || ko "core with the method: $(tr '\n' ' ' < /tmp/sortie.log)"

# --- replayable, and an extra file in the directory is removed (it would enter the loader)
echo intrus > "$DIR/intrus.jar"
attendu "install replayed" 0 "$CONFIG" install
[ ! -e "$DIR/intrus.jar" ] && ok "extra file removed" || ko "extra file left"
attendu "--port-admin" 0 "$CONFIG" install --port-admin 7072 --sans-redemarrage
grep -q '^PORT_ADMIN=7072$' /etc/fluid-ng-2fa/fluid-ng-2fa.conf && ok "port kept" || ko "port: $(cat /etc/fluid-ng-2fa/fluid-ng-2fa.conf)"
"$CONFIG" status >/dev/null 2>&1
grep -q '127.0.0.1:7072' "$T/curl" && ok "probe on the configured port" || ko "port not followed"
"$CONFIG" install --port-admin 7071 --sans-redemarrage >/dev/null 2>&1

# --- --sans-redemarrage, and mailboxd stopped: the link is placed, nothing is restarted
avant=$(appels)
# The new directory placed above goes: the next block starts from a machine without the new extension.
"$CONFIG" remove --sans-redemarrage >/dev/null 2>&1
[ ! -e "$DIR" ] || ko "remove: the new extension stays"
# --- rename: the former extension (zcs-ng-2fa), whose links already aim at this package's jar, carries the module.
# Never a second extension next to it: mailboxd would load it twice. The migrator renames it, not this -config.
FORMER=$EXT/zcs-ng-2fa
install -d -o root -g root -m 0755 "$FORMER"
ln -s /usr/lib/zcs-ng-2fa/zetatwofactorauth.jar "$FORMER/zetatwofactorauth.jar"
attendu "install, the former extension aims at the old jar: refusal" 1 "$CONFIG" install --sans-redemarrage
[ ! -e "$DIR" ] && ok "refusal: no new extension placed" || ko "refusal: new extension placed"
ln -sfn "$JAR" "$FORMER/zetatwofactorauth.jar"
touch "$FORMER/autre.jar"
attendu "install, the old directory holds something besides the link: refusal" 1 "$CONFIG" install --sans-redemarrage
rm -f "$FORMER/autre.jar"
attendu "install, the former extension aims at the new jar" 0 "$CONFIG" install --sans-redemarrage
[ ! -e "$DIR" ] && ok "install: no second extension next to the former one" || ko "install: two extensions"
"$CONFIG" status >/tmp/sortie.log 2>&1
grep -qx "lien=oui" /tmp/sortie.log && grep -qx "extension_ancienne=oui" /tmp/sortie.log && ok "status: the former link is authoritative, and says so" || ko "status: $(tr '\n' ' ' </tmp/sortie.log)"
attendu "remove, the former extension goes too" 0 "$CONFIG" remove --sans-redemarrage
[ ! -e "$FORMER" ] && [ ! -L "$FORMER" ] && ok "remove: the former extension is removed" || ko "remove: $FORMER stays"
attendu "install --sans-redemarrage" 0 "$CONFIG" install --sans-redemarrage
[ "$(appels)" -eq "$avant" ] && ok "--sans-redemarrage does not restart" || ko "--sans-redemarrage restarted"
rm -f "$T/mailboxd-tourne" "$T/chargee"
attendu "install, mailboxd stopped" 0 "$CONFIG" install
[ "$(appels)" -eq "$avant" ] && ok "mailboxd stopped: no restart" || ko "mailboxd stopped: restarted"
attendu "status, mailboxd stopped" 1 "$CONFIG" status
su -s /bin/bash zimbra -c '/opt/zimbra/bin/zmmailboxdctl start' >/dev/null

# --- zmfixperms: the lib/ext files go back to root 444 (a link is not one), and
# -extended makes zimbra the owner of /opt/zimbra/lib, links included, without following them
find "$EXT" -type f -exec chown root:root {} \;
find "$EXT" -type f -exec chmod 444 {} \;
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "zmfixperms: jar unchanged" || ko "zmfixperms: jar touched"
chown -R zimbra:zimbra /opt/zimbra/lib
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "zmfixperms -extended: jar unchanged, outside /opt" || ko "zmfixperms -extended: jar $(stat -c '%U:%G %a' "$JAR")"
attendu "status after zmfixperms -extended" 0 "$CONFIG" status

# --- the chain is zimbra's: root no longer writes there, zimbra places the link. A trap: zimbra
# replaced the directory with a link to a root directory.
install -d -o root -g root -m 0755 /root/piege
rm -rf "$DIR"; ln -s /root/piege "$DIR"; chown -h zimbra:zimbra "$DIR"
attendu "install, chain owned by zimbra, trapped directory" 0 "$CONFIG" install
[ -z "$(ls -A /root/piege)" ] && ok "trap: nothing written in /root/piege" || ko "trap: root wrote in /root/piege: $(ls -A /root/piege)"
[ -d "$DIR" ] && [ ! -L "$DIR" ] && [ "$(stat -c '%U' "$DIR")" = zimbra ] && ok "chain owned by zimbra: directory placed by zimbra" || ko "chain owned by zimbra: $(ls -ld "$DIR")"
[ "$(readlink "$LINK")" = "$JAR" ] && ok "chain owned by zimbra: correct link" || ko "chain owned by zimbra: link $(readlink "$LINK")"
attendu "status, chain owned by zimbra" 0 "$CONFIG" status

# --- the chain goes back to root (reinstall): a directory left by zimbra is redone by root
chown root:root /opt/zimbra/lib "$EXT"
attendu "install, chain back to root" 0 "$CONFIG" install
[ "$(stat -c '%U:%G %a' "$DIR")" = "root:root 755" ] && ok "directory redone by root" || ko "directory: $(stat -c '%U:%G %a' "$DIR")"

# --- nothing changes: install replayed does not restart mailboxd (the installer replays it on every configure)
CH=/var/lib/fluid-ng-2fa/chargee
attendu "install, first restart of the series" 0 "$CONFIG" install
avant=$(appels)
attendu "install replayed, nothing changes" 0 "$CONFIG" install
[ "$(appels)" -eq "$avant" ] && grep -q 'already active' /tmp/sortie.log && ok "nothing changes: mailboxd not restarted, and says so" \
  || ko "nothing changes: restarts $(( $(appels) - avant )), \"$(tail -n 1 /tmp/sortie.log)\""
[ "$(stat -c '%U %a' "$CH" 2>/dev/null)" = "root 600" ] && [ "$(cat "$CH")" = "$(sha256sum "$JAR" | cut -d' ' -f1)" ] \
  && ok "loaded jar fingerprint stored, root 600" || ko "fingerprint stored: $(ls -l "$CH" 2>&1)"
# Another jar than the one loaded (a package upgrade): restarted, and the new one recorded.
echo 0000 > "$CH"
avant=$(appels)
attendu "install, another jar than the loaded one" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ "$(cat "$CH")" = "$(sha256sum "$JAR" | cut -d' ' -f1)" ] \
  && ok "other jar: mailboxd restarted, fingerprint updated" || ko "other jar: restarts $(( $(appels) - avant )), fingerprint $(cat "$CH")"
# No record (a module installed before zcsng2): restarted once, then recorded.
rm -f "$CH"
avant=$(appels)
attendu "install, fingerprint missing" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ -s "$CH" ] && ok "fingerprint missing: mailboxd restarted, fingerprint stored" \
  || ko "fingerprint missing: restarts $(( $(appels) - avant ))"
# The extension does not answer although the link and the jar are right: restarted.
rm -f "$T/chargee"
avant=$(appels)
attendu "install, silent extension" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && ok "silent extension: mailboxd restarted" || ko "silent extension: restarts $(( $(appels) - avant ))"
attendu "status after the restart" 0 "$CONFIG" status
# A link put again (here, a file too many in the directory): restarted.
echo intrus > "$DIR/intrus.jar"
avant=$(appels)
attendu "install, link put back" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ ! -e "$DIR/intrus.jar" ] && ok "link put back: mailboxd restarted" || ko "link put back: restarts $(( $(appels) - avant ))"

# --- mailboxd restarted without loading the extension: the link is removed, the previous state restored
"$CONFIG" remove >/dev/null 2>&1
touch "$T/extension-cassee"
avant=$(appels)
attendu "install, extension not loaded" 5 "$CONFIG" install
rm -f "$T/extension-cassee"
[ ! -e /var/lib/fluid-ng-2fa/chargee ] && ok "extension not loaded: no fingerprint stored" || ko "extension not loaded: fingerprint stored"
[ ! -e "$DIR" ] && ok "extension not loaded: link removed" || ko "extension not loaded: link left"
[ "$(appels)" -eq $((avant + 2)) ] && ok "extension not loaded: mailboxd restarted again" || ko "restarts: $(( $(appels) - avant ))"

# --- mailboxd blocked: the delay holds
touch "$T/mailboxd-bloque"
debut=$SECONDS
attendu "install, mailboxd blocked" 5 "$CONFIG" install
duree=$((SECONDS - debut))
rm -f "$T/mailboxd-bloque"; pkill -x sleep
if [ "$duree" -le 120 ]; then ok "mailboxd blocked: delay held, ${duree} s"; else ko "mailboxd blocked: ${duree} s"; fi
su -s /bin/bash zimbra -c '/opt/zimbra/bin/zmmailboxdctl start' >/dev/null

# --- an upgrade restarts an active module whose jar changes; the same jar, no;
# FLUIDNG_2FA_SANS_REDEMARRAGE leaves the restart to the installer
attendu "install before the upgrade" 0 "$CONFIG" install
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg upgrade: $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq "$avant" ] && ok "reinstall of the same jar: mailboxd not restarted" || ko "same jar: restarts $(( $(appels) - avant ))"
echo 0000 > /var/lib/fluid-ng-2fa/chargee # mailboxd loaded a jar from before the upgrade
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg upgrade: $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq $((avant + 1)) ] && ok "upgrade, other jar: mailboxd restarted" || ko "upgrade: restarts $(( $(appels) - avant ))"
echo 0000 > /var/lib/fluid-ng-2fa/chargee
avant=$(appels)
FLUIDNG_2FA_SANS_REDEMARRAGE=1 dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg upgrade: $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq "$avant" ] && [ -L "$LINK" ] && ok "upgrade without restart: link kept, nothing restarted" || ko "upgrade without restart: restarted or link lost"

# --- remove: link removed, mailboxd restarted, the effect is stated
attendu "remove" 0 "$CONFIG" remove
grep -q 'no longer asks for a second factor' /tmp/sortie.log && ok "remove states the effect" || ko "remove does not state the effect"
[ ! -e "$DIR" ] && ok "remove: link removed" || ko "remove: link remaining"
[ ! -e /var/lib/fluid-ng-2fa/chargee ] && ok "remove: fingerprint forgotten" || ko "remove: fingerprint remaining"
attendu "status after remove" 3 "$CONFIG" status
attendu "remove replayed" 0 "$CONFIG" remove

# --- a removed module does not come back with an upgrade
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg upgrade: $(tail -n 3 /tmp/dpkg.log)"
[ ! -e "$DIR" ] && [ "$(appels)" -eq "$avant" ] && ok "removed module: the upgrade does not restore it" || ko "removed module restored by the upgrade"

# --- removal, then purge: the set-aside extensions stay
attendu "install before removal" 0 "$CONFIG" install
dpkg --remove fluid-ng-2fa >/tmp/dpkg.log 2>&1 || ko "dpkg --remove: $(tail -n 3 /tmp/dpkg.log)"
[ ! -e "$DIR" ] && ok "dpkg --remove removes the link" || ko "dpkg --remove leaves the link"
[ ! -e "$JAR" ] && ok "dpkg --remove removes the jar" || ko "dpkg --remove leaves the jar"
dpkg --purge fluid-ng-2fa >/tmp/dpkg.log 2>&1 || ko "dpkg --purge: $(tail -n 3 /tmp/dpkg.log)"
[ ! -e /etc/fluid-ng-2fa ] && ok "purge: configuration removed" || ko "purge: configuration remaining"
[ -n "$(find /var/lib/fluid-ng-2fa/ecartes -type f 2>/dev/null)" ] && ok "purge: set-aside extensions kept" || ko "purge: set-aside extensions lost"

# End of test: mailboxd was never touched outside zimbra, the probe never run outside nobody.
if [ -s "$T/zmmailboxdctl" ] && ! grep -qv '^zimbra ' "$T/zmmailboxdctl"; then ok "$(wc -l < "$T/zmmailboxdctl") calls to zmmailboxdctl, all as zimbra"; else ko "call to zmmailboxdctl outside zimbra"; fi
if [ -s "$T/curl" ] && ! grep -qv '^nobody ' "$T/curl"; then ok "$(wc -l < "$T/curl") probes, all as nobody"; else ko "probe outside nobody"; fi

[ "$echec" -eq 0 ] && echo "RESULT: pass" || echo "RESULT: fail"
exit "$echec"
