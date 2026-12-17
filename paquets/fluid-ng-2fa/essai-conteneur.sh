#!/bin/bash
# Essai d'un fluid-ng-2fa construit, dans un conteneur Ubuntu amd64 jetable, sans Zimbra : installation
# par dpkg, puis les chemins de fluid-ng-2fa-config sous leurs vrais utilisateurs. zmmailboxdctl et
# curl sont remplacés par des doublures qui gardent trace de leurs appels : la doublure de mailboxd
# « charge » l'extension si, à son démarrage, le lien mène à un jar lisible par zimbra ; celle de
# curl répond comme mailboxd à la sonde. python3 vient de l'archive Ubuntu (réseau) : status lit le jar
# du cœur avec.
#
# Usage (poste, conteneur Apple « container ») :
#   container run --rm --user 0:0 --arch amd64 --rosetta --memory 2g \
#     --volume "$PWD/paquets/fluid-ng-2fa:/home/essai" --volume "<répertoire du .deb>:/home/deb" \
#     <image Ubuntu> /home/essai/essai-conteneur.sh /home/deb/fluid-ng-2fa_<version>_all.deb
set -u
DEB=${1:?usage : essai-conteneur.sh <fluid-ng-2fa.deb>}
echec=0
ok() { echo "ok : $*"; }
ko() { echo "ÉCHEC : $*"; echec=1; }
attendu() { # attendu <description> <code attendu> <commande…>
  local d=$1 c=$2; shift 2
  "$@" >/tmp/sortie.log 2>&1
  local r=$?
  if [ "$r" -eq "$c" ]; then ok "$d (code $r)"; else ko "$d : code $r, attendu $c : $(tail -n 3 /tmp/sortie.log | tr '\n' ' ')"; fi
}
appels() { [ -f "$T/zmmailboxdctl" ] && grep -c " restart" "$T/zmmailboxdctl" || echo 0; }

CONFIG=/usr/sbin/fluid-ng-2fa-config
JAR=/usr/lib/fluid-ng-2fa/zetatwofactorauth.jar
EXT=/opt/zimbra/lib/ext
DIR=$EXT/fluid-ng-2fa
LINK=$DIR/zetatwofactorauth.jar
T=/tmp/doublures
mkdir -p "$T"
chmod 1777 "$T" # les doublures écrivent sous zimbra et sous nobody

# --- doublures : un Zimbra installé proprement, arborescence à root comme le laissent ses paquets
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
    # Ce que ferait ExtensionUtil au démarrage : un sous-répertoire par extension, chaque fichier
    # lisible (lien suivi) entre dans son chargeur.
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
# La sonde : AUTH_REQUIRED si une extension a enregistré la requête, UNKNOWN_DOCUMENT sinon.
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
  && ok "python3 installé : $(python3 -V 2>&1)" || ko "apt-get install python3 : $(tail -n 3 /tmp/apt.log)"

# --- installation : le paquet n'active rien, et rien n'est à portée de zimbra
# --- le migrateur : un paquet à part (Pre-Depends). Doublure qui note ses appels dans /var/tmp/migrer.log et répond
# à « suite » par le code de /var/tmp/migrer-suite (1 : première installation, 0 : module déplacé, 3 : refus).
faux_migrer() {
  local d
  d=$(mktemp -d)
  mkdir -p "$d/DEBIAN" "$d/usr/lib/fluid-ng"
  printf 'Package: fluid-ng-migrer\nVersion: 0.1.0\nArchitecture: all\nMaintainer: essai <essai@exemple.invalid>\nDescription: doublure pour l essai\n' >"$d/DEBIAN/control"
  printf '#!/bin/sh\necho "$*" >>/var/tmp/migrer.log\n[ "$1" != suite ] || exit "$(cat /var/tmp/migrer-suite 2>/dev/null || echo 1)"\nexit 0\n' >"$d/usr/lib/fluid-ng/fluid-ng-migrer"
  chmod 0755 "$d/usr/lib/fluid-ng/fluid-ng-migrer"
  dpkg-deb --build "$d" /tmp/fluid-ng-migrer.deb >/dev/null && dpkg -i /tmp/fluid-ng-migrer.deb >/dev/null 2>&1 || ko "doublure du migrateur"
  rm -rf "$d"
  : >/var/tmp/migrer.log
  echo 1 >/var/tmp/migrer-suite
}
faux_migrer

dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "dpkg -i (voir /tmp/dpkg.log) : $(tail -n 3 /tmp/dpkg.log)"
echo "dpkg : $(dpkg-query -W -f='${Status} ${Version}' fluid-ng-2fa)"
[ ! -e "$DIR" ] && [ "$(appels)" -eq 0 ] && ok "postinst n'active rien" || ko "postinst a posé le lien ou relancé mailboxd"
# --- migrateur : le preinst passe les éléments d'avant, le postinst appelle apres puis suite
[ "$(grep '^avant ' /var/tmp/migrer.log | sort -u)" = 'avant fluid-ng-2fa --chemin /etc/zcs-ng-2fa --chemin /var/lib/zcs-ng-2fa --extension /opt/zimbra/lib/ext/zcs-ng-2fa --renommer /etc/zcs-ng-2fa/zcs-ng-2fa.conf' ] \
  && ok "preinst : avant fluid-ng-2fa, avec les éléments d'avant" || ko "preinst : $(grep '^avant ' /var/tmp/migrer.log | sort -u)"
grep -qx 'apres fluid-ng-2fa' /var/tmp/migrer.log && grep -qx 'suite fluid-ng-2fa' /var/tmp/migrer.log \
  && ok "postinst : apres, puis suite" || ko "postinst : appels $(tr '\n' '|' </var/tmp/migrer.log)"
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "jar à root, 644" || ko "jar : $(stat -c '%U:%G %a' "$JAR")"
su -s /bin/bash zimbra -c "echo x >> $JAR" 2>/dev/null && ko "zimbra peut écrire le jar"
su -s /bin/bash zimbra -c "touch /usr/lib/fluid-ng-2fa/essai" 2>/dev/null && ko "zimbra peut écrire dans l'arbre du jar"
su -s /bin/bash zimbra -c "test -r $JAR" && ok "jar lisible par zimbra" || ko "jar illisible par zimbra"
attendu "status avant install" 3 "$CONFIG" status
attendu "usage" 2 "$CONFIG" autre
attendu "option inconnue" 2 "$CONFIG" install --pirate
attendu "port refusé" 2 "$CONFIG" install --port-admin '7071;id'

# --- prérequis absents : échec propre, rien de laissé
mv /opt/zimbra/bin/zmmailboxdctl /opt/zimbra/bin/zmmailboxdctl.garde
attendu "install sans zmmailboxdctl" 3 "$CONFIG" install
mv /opt/zimbra/bin/zmmailboxdctl.garde /opt/zimbra/bin/zmmailboxdctl
[ ! -e "$DIR" ] && ok "pas de lien laissé" || ko "lien laissé"

# --- une autre extension de double authentification : refus, puis écartée sur demande
echo "jar de la NE" > "$EXT/twofactorauth/zimbratwofactorauth.jar"
attendu "install à côté de l'extension NE" 4 "$CONFIG" install
[ -f "$EXT/twofactorauth/zimbratwofactorauth.jar" ] && [ ! -e "$DIR" ] && ok "refus : rien touché" || ko "refus : état modifié"
grep -q 'zimbratwofactorauth.jar' /tmp/sortie.log && ok "refus : l'extension est nommée" || ko "refus : extension non nommée"
attendu "status, autre extension présente" 1 "$CONFIG" status
attendu "install --ecarter-autre" 0 "$CONFIG" install --ecarter-autre
[ ! -e "$EXT/twofactorauth/zimbratwofactorauth.jar" ] && ok "extension NE écartée" || ko "extension NE encore là"
ecarte=$(find /var/lib/fluid-ng-2fa/ecartes -type f -name '*zimbratwofactorauth.jar' | head -n 1)
[ -n "$ecarte" ] && [ "$(cat "$ecarte")" = "jar de la NE" ] && ok "extension NE gardée : $ecarte" || ko "extension NE perdue"
[ "$(stat -c '%U %a' /var/lib/fluid-ng-2fa/ecartes)" = "root 700" ] && ok "écartées : root, 700" || ko "écartées : $(stat -c '%U %a' /var/lib/fluid-ng-2fa/ecartes)"

# --- installation : lien, relance par zimbra, sonde sous nobody
[ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$JAR" ] && ok "lien vers le jar du paquet" || ko "lien : $(ls -l "$LINK" 2>&1)"
[ "$(stat -c '%U:%G %a' "$DIR")" = "root:root 755" ] && ok "répertoire du lien à root, 755" || ko "répertoire : $(stat -c '%U:%G %a' "$DIR")"
[ "$(appels)" -eq 1 ] && ok "mailboxd relancé une fois" || ko "relances : $(appels)"
grep -qv '^zimbra ' "$T/zmmailboxdctl" && ko "zmmailboxdctl appelé hors de zimbra" || ok "zmmailboxdctl toujours sous zimbra"
if [ ! -s "$T/curl" ]; then ko "sonde jamais lancée"
elif grep -qv '^nobody ' "$T/curl"; then ko "sonde hors de nobody : $(grep -v '^nobody ' "$T/curl" | head -n 1)"
else ok "sonde sous nobody"; fi
grep -q 'https://127.0.0.1:7071/service/admin/soap' "$T/curl" && ok "sonde sur le port d'administration" || ko "sonde : $(tail -n 1 "$T/curl")"
attendu "status actif" 0 "$CONFIG" status
grep -qx 'chargee=oui' /tmp/sortie.log && ok "status : extension chargée" || ko "status : $(tr '\n' ' ' < /tmp/sortie.log)"

# --- the core: status reads LdapLockoutPolicy in zimbrastore.jar, under nobody. Without python3, without the jar,
# or with a jar nobody cannot read: coeur=inconnue, and the code stays. A class without the method: status fails.
CORE=/opt/zimbra/lib/jars/zimbrastore.jar
coeur() { grep -qx "coeur=$1" /tmp/sortie.log; }
fake_core() { # fake_core <content of LdapLockoutPolicy.class>
  python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("com/zimbra/cs/account/ldap/LdapLockoutPolicy.class", sys.argv[2])' "$CORE" "$1" && chmod 644 "$CORE"
}
coeur inconnue && ok "sans jar du cœur : coeur=inconnue, code gardé" \
  || ko "sans jar du cœur : $(tr '\n' ' ' < /tmp/sortie.log)"
install -d -o root -g root -m 0755 /opt/zimbra/lib/jars
fake_core "failedSecondFactorLogin"
attendu "status, cœur sans la méthode" 1 "$CONFIG" status
coeur non && grep -q 'zimbra-common-core-jar' /tmp/sortie.log && ok "cœur sans la méthode : coeur=non, et dit" \
  || ko "cœur sans la méthode : $(tr '\n' ' ' < /tmp/sortie.log)"
mv /usr/bin/python3 /usr/bin/python3.garde
attendu "status, sans python3" 0 "$CONFIG" status
mv /usr/bin/python3.garde /usr/bin/python3
coeur inconnue && ok "sans python3 : coeur=inconnue" || ko "sans python3 : $(tr '\n' ' ' < /tmp/sortie.log)"
chmod 600 "$CORE"
attendu "status, jar du cœur illisible par nobody" 0 "$CONFIG" status
coeur inconnue && ok "le jar du cœur se lit sous nobody" \
  || ko "jar du cœur à root 600 : $(tr '\n' ' ' < /tmp/sortie.log)"
fake_core "failedSecondFactorLogin successfulSecondFactorLogin"
attendu "status, cœur avec la méthode" 0 "$CONFIG" status
coeur oui && ok "cœur avec la méthode : coeur=oui" || ko "cœur avec la méthode : $(tr '\n' ' ' < /tmp/sortie.log)"

# --- rejouable, et un fichier de trop dans le répertoire est retiré (il entrerait dans le chargeur)
echo intrus > "$DIR/intrus.jar"
attendu "install rejoué" 0 "$CONFIG" install
[ ! -e "$DIR/intrus.jar" ] && ok "fichier de trop retiré" || ko "fichier de trop laissé"
attendu "--port-admin" 0 "$CONFIG" install --port-admin 7072 --sans-redemarrage
grep -q '^PORT_ADMIN=7072$' /etc/fluid-ng-2fa/fluid-ng-2fa.conf && ok "port gardé" || ko "port : $(cat /etc/fluid-ng-2fa/fluid-ng-2fa.conf)"
"$CONFIG" status >/dev/null 2>&1
grep -q '127.0.0.1:7072' "$T/curl" && ok "sonde sur le port configuré" || ko "port non suivi"
"$CONFIG" install --port-admin 7071 --sans-redemarrage >/dev/null 2>&1

# --- --sans-redemarrage, et mailboxd arrêté : le lien est posé, rien n'est relancé
avant=$(appels)
# Le répertoire neuf posé plus haut part : le bloc suivant part d'une machine sans extension neuve.
"$CONFIG" remove --sans-redemarrage >/dev/null 2>&1
[ ! -e "$DIR" ] || ko "remove : l'extension neuve reste"
# --- renommage : l'extension d'avant (zcs-ng-2fa), dont les liens visent déjà le jar de ce paquet, porte le module.
# Jamais une seconde extension à côté : mailboxd la chargerait deux fois. Le migrateur la renomme, pas ce -config.
FORMER=$EXT/zcs-ng-2fa
install -d -o root -g root -m 0755 "$FORMER"
ln -s /usr/lib/zcs-ng-2fa/zetatwofactorauth.jar "$FORMER/zetatwofactorauth.jar"
attendu "install, l'extension d'avant vise l'ancien jar : refus" 1 "$CONFIG" install --sans-redemarrage
[ ! -e "$DIR" ] && ok "refus : aucune extension neuve posée" || ko "refus : extension neuve posée"
ln -sfn "$JAR" "$FORMER/zetatwofactorauth.jar"
touch "$FORMER/autre.jar"
attendu "install, l'ancien répertoire tient autre chose que le lien : refus" 1 "$CONFIG" install --sans-redemarrage
rm -f "$FORMER/autre.jar"
attendu "install, l'extension d'avant vise le jar neuf" 0 "$CONFIG" install --sans-redemarrage
[ ! -e "$DIR" ] && ok "install : pas de seconde extension à côté de l'ancienne" || ko "install : deux extensions"
"$CONFIG" status >/tmp/sortie.log 2>&1
grep -qx "lien=oui" /tmp/sortie.log && grep -qx "extension_ancienne=oui" /tmp/sortie.log && ok "status : le lien d'avant fait foi, et il est dit" || ko "status : $(tr '\n' ' ' </tmp/sortie.log)"
attendu "remove, l'extension d'avant part aussi" 0 "$CONFIG" remove --sans-redemarrage
[ ! -e "$FORMER" ] && [ ! -L "$FORMER" ] && ok "remove : l'extension d'avant est ôtée" || ko "remove : $FORMER reste"
attendu "install --sans-redemarrage" 0 "$CONFIG" install --sans-redemarrage
[ "$(appels)" -eq "$avant" ] && ok "--sans-redemarrage ne relance pas" || ko "--sans-redemarrage a relancé"
rm -f "$T/mailboxd-tourne" "$T/chargee"
attendu "install, mailboxd arrêté" 0 "$CONFIG" install
[ "$(appels)" -eq "$avant" ] && ok "mailboxd arrêté : pas de relance" || ko "mailboxd arrêté : relancé"
attendu "status, mailboxd arrêté" 1 "$CONFIG" status
su -s /bin/bash zimbra -c '/opt/zimbra/bin/zmmailboxdctl start' >/dev/null

# --- zmfixperms : les fichiers de lib/ext reviennent à root 444 (un lien n'en est pas un), et
# -extended rend /opt/zimbra/lib à zimbra, liens compris, sans les suivre
find "$EXT" -type f -exec chown root:root {} \;
find "$EXT" -type f -exec chmod 444 {} \;
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "zmfixperms : jar inchangé" || ko "zmfixperms : jar touché"
chown -R zimbra:zimbra /opt/zimbra/lib
[ "$(stat -c '%U:%G %a' "$JAR")" = "root:root 644" ] && ok "zmfixperms -extended : jar inchangé, hors de /opt" || ko "zmfixperms -extended : jar $(stat -c '%U:%G %a' "$JAR")"
attendu "status après zmfixperms -extended" 0 "$CONFIG" status

# --- la chaîne est à zimbra : root n'y écrit plus, c'est zimbra qui pose le lien. Un piège : zimbra
# a remplacé le répertoire par un lien vers un répertoire de root.
install -d -o root -g root -m 0755 /root/piege
rm -rf "$DIR"; ln -s /root/piege "$DIR"; chown -h zimbra:zimbra "$DIR"
attendu "install, chaîne à zimbra, répertoire piégé" 0 "$CONFIG" install
[ -z "$(ls -A /root/piege)" ] && ok "piège : rien écrit dans /root/piege" || ko "piège : root a écrit dans /root/piege : $(ls -A /root/piege)"
[ -d "$DIR" ] && [ ! -L "$DIR" ] && [ "$(stat -c '%U' "$DIR")" = zimbra ] && ok "chaîne à zimbra : répertoire posé par zimbra" || ko "chaîne à zimbra : $(ls -ld "$DIR")"
[ "$(readlink "$LINK")" = "$JAR" ] && ok "chaîne à zimbra : lien correct" || ko "chaîne à zimbra : lien $(readlink "$LINK")"
attendu "status, chaîne à zimbra" 0 "$CONFIG" status

# --- la chaîne revient à root (réinstallation) : un répertoire laissé par zimbra est refait par root
chown root:root /opt/zimbra/lib "$EXT"
attendu "install, chaîne revenue à root" 0 "$CONFIG" install
[ "$(stat -c '%U:%G %a' "$DIR")" = "root:root 755" ] && ok "répertoire refait par root" || ko "répertoire : $(stat -c '%U:%G %a' "$DIR")"

# --- rien ne change : install rejoué ne relance pas mailboxd (l'installeur le rejoue à chaque configure)
CH=/var/lib/fluid-ng-2fa/chargee
attendu "install, première relance de la série" 0 "$CONFIG" install
avant=$(appels)
attendu "install rejoué, rien ne change" 0 "$CONFIG" install
[ "$(appels)" -eq "$avant" ] && grep -q 'déjà actif' /tmp/sortie.log && ok "rien ne change : mailboxd non relancé, et dit" \
  || ko "rien ne change : relances $(( $(appels) - avant )), « $(tail -n 1 /tmp/sortie.log) »"
[ "$(stat -c '%U %a' "$CH" 2>/dev/null)" = "root 600" ] && [ "$(cat "$CH")" = "$(sha256sum "$JAR" | cut -d' ' -f1)" ] \
  && ok "empreinte du jar chargé rangée, root 600" || ko "empreinte rangée : $(ls -l "$CH" 2>&1)"
# Another jar than the one loaded (a package upgrade): restarted, and the new one recorded.
echo 0000 > "$CH"
avant=$(appels)
attendu "install, un autre jar que celui chargé" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ "$(cat "$CH")" = "$(sha256sum "$JAR" | cut -d' ' -f1)" ] \
  && ok "autre jar : mailboxd relancé, empreinte mise à jour" || ko "autre jar : relances $(( $(appels) - avant )), empreinte $(cat "$CH")"
# No record (a module installed before zcsng2): restarted once, then recorded.
rm -f "$CH"
avant=$(appels)
attendu "install, empreinte absente" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ -s "$CH" ] && ok "empreinte absente : mailboxd relancé, empreinte rangée" \
  || ko "empreinte absente : relances $(( $(appels) - avant ))"
# The extension does not answer although the link and the jar are right: restarted.
rm -f "$T/chargee"
avant=$(appels)
attendu "install, extension muette" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && ok "extension muette : mailboxd relancé" || ko "extension muette : relances $(( $(appels) - avant ))"
attendu "status après la relance" 0 "$CONFIG" status
# A link put again (here, a file too many in the directory): restarted.
echo intrus > "$DIR/intrus.jar"
avant=$(appels)
attendu "install, lien remis" 0 "$CONFIG" install
[ "$(appels)" -eq $((avant + 1)) ] && [ ! -e "$DIR/intrus.jar" ] && ok "lien remis : mailboxd relancé" || ko "lien remis : relances $(( $(appels) - avant ))"

# --- mailboxd relancé sans charger l'extension : le lien est retiré, l'état d'avant remis
"$CONFIG" remove >/dev/null 2>&1
touch "$T/extension-cassee"
avant=$(appels)
attendu "install, extension non chargée" 5 "$CONFIG" install
rm -f "$T/extension-cassee"
[ ! -e /var/lib/fluid-ng-2fa/chargee ] && ok "extension non chargée : pas d'empreinte rangée" || ko "extension non chargée : empreinte rangée"
[ ! -e "$DIR" ] && ok "extension non chargée : lien retiré" || ko "extension non chargée : lien laissé"
[ "$(appels)" -eq $((avant + 2)) ] && ok "extension non chargée : mailboxd relancé de nouveau" || ko "relances : $(( $(appels) - avant ))"

# --- mailboxd bloqué : le délai tient
touch "$T/mailboxd-bloque"
debut=$SECONDS
attendu "install, mailboxd bloqué" 5 "$CONFIG" install
duree=$((SECONDS - debut))
rm -f "$T/mailboxd-bloque"; pkill -x sleep
if [ "$duree" -le 120 ]; then ok "mailboxd bloqué : délai tenu, ${duree} s"; else ko "mailboxd bloqué : ${duree} s"; fi
su -s /bin/bash zimbra -c '/opt/zimbra/bin/zmmailboxdctl start' >/dev/null

# --- une mise à jour relance un module actif dont le jar change ; le même jar, non ;
# FLUIDNG_2FA_SANS_REDEMARRAGE laisse la relance à l'installeur
attendu "install avant la mise à jour" 0 "$CONFIG" install
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "mise à jour dpkg : $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq "$avant" ] && ok "réinstallation du même jar : mailboxd non relancé" || ko "même jar : relances $(( $(appels) - avant ))"
echo 0000 > /var/lib/fluid-ng-2fa/chargee # mailboxd a chargé un jar d'avant la mise à jour
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "mise à jour dpkg : $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq $((avant + 1)) ] && ok "mise à jour, autre jar : mailboxd relancé" || ko "mise à jour : relances $(( $(appels) - avant ))"
echo 0000 > /var/lib/fluid-ng-2fa/chargee
avant=$(appels)
FLUIDNG_2FA_SANS_REDEMARRAGE=1 dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "mise à jour dpkg : $(tail -n 3 /tmp/dpkg.log)"
[ "$(appels)" -eq "$avant" ] && [ -L "$LINK" ] && ok "mise à jour sans relance : lien gardé, rien relancé" || ko "mise à jour sans relance : relancé ou lien perdu"

# --- remove : lien retiré, mailboxd relancé, l'effet est dit
attendu "remove" 0 "$CONFIG" remove
grep -q 'ne demande plus de second facteur' /tmp/sortie.log && ok "remove dit l'effet" || ko "remove ne dit pas l'effet"
[ ! -e "$DIR" ] && ok "remove : lien retiré" || ko "remove : lien restant"
[ ! -e /var/lib/fluid-ng-2fa/chargee ] && ok "remove : empreinte oubliée" || ko "remove : empreinte restante"
attendu "status après remove" 3 "$CONFIG" status
attendu "remove rejoué" 0 "$CONFIG" remove

# --- un module retiré ne revient pas avec une mise à jour
avant=$(appels)
dpkg --force-depends -i "$DEB" >/tmp/dpkg.log 2>&1 || ko "mise à jour dpkg : $(tail -n 3 /tmp/dpkg.log)"
[ ! -e "$DIR" ] && [ "$(appels)" -eq "$avant" ] && ok "module retiré : la mise à jour ne le rétablit pas" || ko "module retiré rétabli par la mise à jour"

# --- suppression, puis purge : les extensions écartées restent
attendu "install avant suppression" 0 "$CONFIG" install
dpkg --remove fluid-ng-2fa >/tmp/dpkg.log 2>&1 || ko "dpkg --remove : $(tail -n 3 /tmp/dpkg.log)"
[ ! -e "$DIR" ] && ok "dpkg --remove retire le lien" || ko "dpkg --remove laisse le lien"
[ ! -e "$JAR" ] && ok "dpkg --remove retire le jar" || ko "dpkg --remove laisse le jar"
dpkg --purge fluid-ng-2fa >/tmp/dpkg.log 2>&1 || ko "dpkg --purge : $(tail -n 3 /tmp/dpkg.log)"
[ ! -e /etc/fluid-ng-2fa ] && ok "purge : configuration retirée" || ko "purge : configuration restante"
[ -n "$(find /var/lib/fluid-ng-2fa/ecartes -type f 2>/dev/null)" ] && ok "purge : extensions écartées gardées" || ko "purge : extensions écartées perdues"

# Fin d'essai : mailboxd n'a jamais été touché hors de zimbra, la sonde jamais lancée hors de nobody.
if [ -s "$T/zmmailboxdctl" ] && ! grep -qv '^zimbra ' "$T/zmmailboxdctl"; then ok "$(wc -l < "$T/zmmailboxdctl") appels à zmmailboxdctl, tous sous zimbra"; else ko "appel à zmmailboxdctl hors de zimbra"; fi
if [ -s "$T/curl" ] && ! grep -qv '^nobody ' "$T/curl"; then ok "$(wc -l < "$T/curl") sondes, toutes sous nobody"; else ko "sonde hors de nobody"; fi

[ "$echec" -eq 0 ] && echo "RÉSULTAT : conforme" || echo "RÉSULTAT : en échec"
exit "$echec"
