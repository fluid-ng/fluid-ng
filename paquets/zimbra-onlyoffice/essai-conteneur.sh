#!/bin/bash
# Test of a built zimbra-onlyoffice, in a throwaway Ubuntu amd64 container, without Zimbra:
# installation by dpkg, ownership of the tree (ZS-176), the whole tree read by zimbra, then
# docservice started as zimbra until /healthcheck answers.
#
# Usage (workstation, Apple container "container"; any Ubuntu 24.04 amd64 image):
#   container run --rm --user 0:0 --arch amd64 --rosetta --memory 4g \
#     --volume "$PWD/paquets/zimbra-onlyoffice:/home/essai" --volume "<.deb directory>:/home/deb" \
#     <image> /home/essai/essai-conteneur.sh /home/deb/zimbra-onlyoffice_<version>_amd64.deb
#
# Lesson from zcsng2: checking ownership is not enough. This package gave the tree to root, but the
# upstream configuration, in 0640, had become unreadable for docservice (EACCES at startup).
set -u
DEB=${1:?usage: essai-conteneur.sh <zimbra-onlyoffice.deb>}
echec=0
ko() { echo "FAIL: $*"; echec=1; }

useradd -r -U -d /opt/zimbra -s /bin/bash zimbra
mkdir -p /opt/zimbra/log && chown root:root /opt/zimbra && chown zimbra:zimbra /opt/zimbra/log
# --- the migrator: a separate package (Pre-Depends). A stand-in that logs its calls in /var/tmp/migrer.log (the command
# is called by the preinst and by the postinst: without it, the installation stops).
faux_migrer() {
  local d
  d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/usr/lib/fluid-ng"
  printf 'Package: fluid-ng-migrer\nVersion: 0.1.0\nArchitecture: all\nMaintainer: test <test@example.invalid>\nDescription: stand-in for the test\n' >"$d/DEBIAN/control"
  printf '#!/bin/sh\necho "$*" >>/var/tmp/migrer.log\nexit 0\n' >"$d/usr/lib/fluid-ng/fluid-ng-migrer"
  chmod 0755 "$d/usr/lib/fluid-ng/fluid-ng-migrer"
  dpkg-deb --build "$d" /tmp/fluid-ng-migrer.deb >/dev/null && dpkg -i /tmp/fluid-ng-migrer.deb >/dev/null 2>&1 || ko "migrator stand-in"
  rm -rf "$d"
  : >/var/tmp/migrer.log
}
[ "$(dpkg-deb -f "$DEB" Pre-Depends)" = fluid-ng-migrer ] || ko "Pre-Depends: $(dpkg-deb -f "$DEB" Pre-Depends)"
faux_migrer
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg -i (see /tmp/dpkg.log)"
echo "dpkg: $(dpkg-query -W -f='${Status} ${Version}' zimbra-onlyoffice)"

grep -qx 'avant zimbra-onlyoffice --unite zcs-ng-onlyoffice-relais.service' /var/tmp/migrer.log || ko "the preinst did not call \"avant\" with the old unit: $(tr '\n' '|' </var/tmp/migrer.log)"
grep -qx 'apres zimbra-onlyoffice' /var/tmp/migrer.log || ko "the postinst did not call \"apres\": $(tr '\n' '|' </var/tmp/migrer.log)"
[ -f /usr/lib/systemd/system/fluid-ng-onlyoffice-relais.service ] && [ ! -e /usr/lib/systemd/system/zcs-ng-onlyoffice-relais.service ] || ko "the relay unit is not under its new name alone"
OO=/opt/zimbra/onlyoffice; A=$OO/documentserver/App_Data; C=$OO/documentserver/server/Common/config
# what "zmonlyofficeconfig new" would write (it needs a running Zimbra)
echo '{}' > "$C/local.json"; chown root:zimbra "$C/local.json"; chmod 0640 "$C/local.json"
# what it runs next, as root: fonts, themes, js caches, api.js (zcsng3: generate-allfonts
# gave sdkjs, fonts and server/FileConverter/bin to zimbra)
"$OO/bin/documentserver-generate-allfonts.sh" true >/tmp/polices.log 2>&1 || ko "generate-allfonts (see /tmp/polices.log)"
"$OO/bin/documentserver-flush-cache.sh" -r false >/tmp/flush.log 2>&1 || ko "flush-cache (see /tmp/flush.log)"
su zimbra -c "cd /tmp && $OO/bin/documentserver-generate-allfonts.sh true" >/dev/null 2>&1 && ko "zimbra can run generate-allfonts"

n=$(find "$OO" \( -path "$A/cache" -o -path "$OO/bin/process_id.json" \) -prune -o ! -user root -print | wc -l)
[ "$n" -eq 0 ] || ko "$n entries not owned by root, exceptions aside"
n=$(find "$OO" -perm -0002 ! -type l | wc -l)
[ "$n" -eq 0 ] || ko "$n world-writable entries"
# bin/jq points to /usr/bin/jq, a dependency missing here: link ignored
illisibles=$(su zimbra -c "cd /tmp && find $OO ! -readable ! -path $OO/bin/jq 2>/dev/null; find $OO -type d ! -executable 2>/dev/null")
[ -z "$illisibles" ] || ko "unreadable by zimbra: $(echo "$illisibles" | head -5 | tr '\n' ' ')"
su zimbra -c "cd /tmp && touch $OO/bin/zmonlyofficeconfig 2>/dev/null" && ko "zimbra can modify bin/zmonlyofficeconfig"
su zimbra -c "cd /tmp && touch $C/local.json 2>/dev/null" && ko "zimbra can modify local.json"
su zimbra -c "cd /tmp && touch $A/cache/essai" || ko "zimbra cannot write in App_Data/cache"

su zimbra -c "cd $OO/documentserver/server/DocService && NODE_ENV=onlyofficeconfig NODE_CONFIG_DIR=$C/ timeout 60 ./docservice" >/tmp/ds.log 2>&1 &
ouvert=0
for i in $(seq 1 50); do
  if (exec 3<>/dev/tcp/127.0.0.1/8000) 2>/dev/null; then ouvert=1; echo "docservice: port 8000 open after ~${i} s"; break; fi
  sleep 1
done
if [ "$ouvert" -eq 1 ]; then
  exec 3<>/dev/tcp/127.0.0.1/8000
  printf 'GET /healthcheck HTTP/1.0\r\nHost: localhost\r\n\r\n' >&3
  ligne=$(timeout 10 head -n 1 <&3 | tr -d '\r')
  echo "healthcheck: $ligne"
  case "$ligne" in *" 200 "*) ;; *) ko "healthcheck: $ligne" ;; esac
else
  ko "docservice does not listen on 8000: $(grep -h -E 'EACCES|Error' /tmp/ds.log /opt/zimbra/log/onlyoffice.log 2>/dev/null | head -2 | cut -c1-200)"
fi

[ "$echec" -eq 0 ] && echo "RESULT: pass" || echo "RESULT: fail"
exit "$echec"
