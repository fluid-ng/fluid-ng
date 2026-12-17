#!/bin/bash
# Essai d'un zimbra-onlyoffice construit, dans un conteneur Ubuntu amd64 jetable, sans Zimbra :
# installation par dpkg, propriété de l'arbre (ZS-176), lecture de tout l'arbre par zimbra, puis
# démarrage de docservice en zimbra jusqu'à ce que /healthcheck réponde.
#
# Usage (poste, conteneur Apple « container » ; image Ubuntu 24.04 amd64 quelconque) :
#   container run --rm --user 0:0 --arch amd64 --rosetta --memory 4g \
#     --volume "$PWD/paquets/zimbra-onlyoffice:/home/essai" --volume "<répertoire du .deb>:/home/deb" \
#     <image> /home/essai/essai-conteneur.sh /home/deb/zimbra-onlyoffice_<version>_amd64.deb
#
# Leçon de zcsng2 : vérifier la propriété ne suffit pas. Ce paquet donnait l'arbre à root, mais la
# configuration amont, en 0640, était devenue illisible pour docservice (EACCES au démarrage).
set -u
DEB=${1:?usage : essai-conteneur.sh <zimbra-onlyoffice.deb>}
echec=0
ko() { echo "ÉCHEC : $*"; echec=1; }

useradd -r -U -d /opt/zimbra -s /bin/bash zimbra
mkdir -p /opt/zimbra/log && chown root:root /opt/zimbra && chown zimbra:zimbra /opt/zimbra/log
# --- le migrateur : un paquet à part (Pre-Depends). Doublure qui note ses appels dans /var/tmp/migrer.log (la commande
# est appelée par le preinst et par le postinst : sans elle, l'installation s'arrête).
faux_migrer() {
  local d
  d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/usr/lib/fluid-ng"
  printf 'Package: fluid-ng-migrer\nVersion: 0.1.0\nArchitecture: all\nMaintainer: essai <essai@exemple.invalid>\nDescription: doublure pour l essai\n' >"$d/DEBIAN/control"
  printf '#!/bin/sh\necho "$*" >>/var/tmp/migrer.log\nexit 0\n' >"$d/usr/lib/fluid-ng/fluid-ng-migrer"
  chmod 0755 "$d/usr/lib/fluid-ng/fluid-ng-migrer"
  dpkg-deb --build "$d" /tmp/fluid-ng-migrer.deb >/dev/null && dpkg -i /tmp/fluid-ng-migrer.deb >/dev/null 2>&1 || ko "doublure du migrateur"
  rm -rf "$d"
  : >/var/tmp/migrer.log
}
[ "$(dpkg-deb -f "$DEB" Pre-Depends)" = fluid-ng-migrer ] || ko "Pre-Depends : $(dpkg-deb -f "$DEB" Pre-Depends)"
faux_migrer
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg -i (voir /tmp/dpkg.log)"
echo "dpkg : $(dpkg-query -W -f='${Status} ${Version}' zimbra-onlyoffice)"

grep -qx 'avant zimbra-onlyoffice --unite zcs-ng-onlyoffice-relais.service' /var/tmp/migrer.log || ko "le preinst n'a pas appelé « avant » avec l'ancienne unité : $(tr '\n' '|' </var/tmp/migrer.log)"
grep -qx 'apres zimbra-onlyoffice' /var/tmp/migrer.log || ko "le postinst n'a pas appelé « apres » : $(tr '\n' '|' </var/tmp/migrer.log)"
[ -f /usr/lib/systemd/system/fluid-ng-onlyoffice-relais.service ] && [ ! -e /usr/lib/systemd/system/zcs-ng-onlyoffice-relais.service ] || ko "l'unité du relais n'est pas sous son nom neuf seul"
OO=/opt/zimbra/onlyoffice; A=$OO/documentserver/App_Data; C=$OO/documentserver/server/Common/config
# ce qu'écrirait « zmonlyofficeconfig new » (il faut un Zimbra en marche)
echo '{}' > "$C/local.json"; chown root:zimbra "$C/local.json"; chmod 0640 "$C/local.json"
# ce qu'il lance ensuite, en root : polices, thèmes, caches js, api.js (zcsng3 : generate-allfonts
# rendait sdkjs, fonts et server/FileConverter/bin à zimbra)
"$OO/bin/documentserver-generate-allfonts.sh" true >/tmp/polices.log 2>&1 || ko "generate-allfonts (voir /tmp/polices.log)"
"$OO/bin/documentserver-flush-cache.sh" -r false >/tmp/flush.log 2>&1 || ko "flush-cache (voir /tmp/flush.log)"
su zimbra -c "cd /tmp && $OO/bin/documentserver-generate-allfonts.sh true" >/dev/null 2>&1 && ko "zimbra peut lancer generate-allfonts"

n=$(find "$OO" \( -path "$A/cache" -o -path "$OO/bin/process_id.json" \) -prune -o ! -user root -print | wc -l)
[ "$n" -eq 0 ] || ko "$n entrée(s) hors root, hors exceptions"
n=$(find "$OO" -perm -0002 ! -type l | wc -l)
[ "$n" -eq 0 ] || ko "$n entrée(s) modifiable(s) par tous"
# bin/jq pointe vers /usr/bin/jq, une dépendance absente d'ici : lien ignoré
illisibles=$(su zimbra -c "cd /tmp && find $OO ! -readable ! -path $OO/bin/jq 2>/dev/null; find $OO -type d ! -executable 2>/dev/null")
[ -z "$illisibles" ] || ko "illisible par zimbra : $(echo "$illisibles" | head -5 | tr '\n' ' ')"
su zimbra -c "cd /tmp && touch $OO/bin/zmonlyofficeconfig 2>/dev/null" && ko "zimbra peut modifier bin/zmonlyofficeconfig"
su zimbra -c "cd /tmp && touch $C/local.json 2>/dev/null" && ko "zimbra peut modifier local.json"
su zimbra -c "cd /tmp && touch $A/cache/essai" || ko "zimbra ne peut pas écrire dans App_Data/cache"

su zimbra -c "cd $OO/documentserver/server/DocService && NODE_ENV=onlyofficeconfig NODE_CONFIG_DIR=$C/ timeout 60 ./docservice" >/tmp/ds.log 2>&1 &
ouvert=0
for i in $(seq 1 50); do
  if (exec 3<>/dev/tcp/127.0.0.1/8000) 2>/dev/null; then ouvert=1; echo "docservice : port 8000 ouvert après ~${i} s"; break; fi
  sleep 1
done
if [ "$ouvert" -eq 1 ]; then
  exec 3<>/dev/tcp/127.0.0.1/8000
  printf 'GET /healthcheck HTTP/1.0\r\nHost: localhost\r\n\r\n' >&3
  ligne=$(timeout 10 head -n 1 <&3 | tr -d '\r')
  echo "healthcheck : $ligne"
  case "$ligne" in *" 200 "*) ;; *) ko "healthcheck : $ligne" ;; esac
else
  ko "docservice n'écoute pas sur 8000 : $(grep -h -E 'EACCES|Error' /tmp/ds.log /opt/zimbra/log/onlyoffice.log 2>/dev/null | head -2 | cut -c1-200)"
fi

[ "$echec" -eq 0 ] && echo "RÉSULTAT : conforme" || echo "RÉSULTAT : en échec"
exit "$echec"
