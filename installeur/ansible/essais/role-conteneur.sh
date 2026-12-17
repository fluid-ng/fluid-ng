#!/bin/bash
# Inside a throwaway noble or jammy container (SUITE), as root (started by installeur/ansible/essais/role.sh): every
# step of the role against faux-installeur, on this container itself (connection local).
set -uo pipefail
SUITE=${SUITE:-noble}
A=/w/installeur/ansible
OUT=/w/out
M=/essai/monde
INV=/essai/inventaire
ST=/root/fluid-ng-installer
# A password that must never show: no_log on every task that handles it.
MDP='Essai-mdp_0xC0FFEE.nulle-part'
echec=0
exec > >(tee "$OUT/essai.log") 2>&1

# --- Tools: ansible-core, sudo and python3-apt from the release pocket only -----------------------------------------
# On jammy, from jammy-updates too: the ansible-core of the release pocket (2.12.0-1) does not install, the one of
# jammy-updates (2.12.0-1ubuntu0.1) does.
rm -f /etc/apt/sources.list.d/*
# fr.archive.ubuntu.com, a mirror of every pocket: an outage of archive.ubuntu.com stops no test.
echo "deb http://fr.archive.ubuntu.com/ubuntu $SUITE main universe" > /etc/apt/sources.list
[ "$SUITE" != jammy ] || echo 'deb http://fr.archive.ubuntu.com/ubuntu jammy-updates main universe' >> /etc/apt/sources.list
{ apt-get -q update && DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends ansible-core sudo python3-apt; } \
  > "$OUT/outils.log" 2>&1 || { echo "outils : échec, voir outils.log"; exit 1; }
echo "ansible-core $(dpkg-query -W -f='${Version}' ansible-core)"

# --- What the role is given: two GA archives, two module packages, an inventory ------------------------------------
mkdir -p "$M" /essai/paquets "$INV/group_vars/fluid_ng"
head -c 20000 /dev/urandom > /essai/ga4.tgz
head -c 20000 /dev/urandom > /essai/ga5.tgz
GA4=$(sha256sum /essai/ga4.tgz | cut -d' ' -f1); GA5=$(sha256sum /essai/ga5.tgz | cut -d' ' -f1)
module() { # module <name>: an empty package with its /usr/sbin/<name>-config, as a fluid-ng module has
    local d=/essai/paquets/$1
    mkdir -p "$d/DEBIAN" "$d/usr/sbin"
    printf 'Package: %s\nVersion: 0.0.1-essai\nArchitecture: all\nMaintainer: essai <essai@exemple.test>\nDescription: essai\n' "$1" > "$d/DEBIAN/control"
    printf '#!/bin/sh\nexit 0\n' > "$d/usr/sbin/$1-config"; chmod 755 "$d/usr/sbin/$1-config"
    dpkg-deb -b --root-owner-group "$d" "/essai/paquets/${1}_0.0.1-essai_all.deb" > /dev/null
}
module zcs-ng-admin; module zcs-ng-eas
module zcs-ng-convert; module zcs-ng-front; module zcs-ng-office
ADMIN_SHA=$(sha256sum /essai/paquets/zcs-ng-admin_0.0.1-essai_all.deb | cut -d' ' -f1)
deb_sha() { sha256sum "/essai/paquets/${1}_0.0.1-essai_all.deb" | cut -d' ' -f1; }
cat > "$INV/hosts.yml" <<'EOF'
fluid_ng:
  hosts:
    mail.exemple.test:
      ansible_connection: local
      ansible_python_interpreter: /usr/bin/python3
EOF
cat > "$INV/group_vars/fluid_ng/main.yml" <<EOF
fluid_ng_domain: exemple.test
fluid_ng_firewall: oui
fluid_ng_installer_src: $A/essais/faux-installeur
fluid_ng_archive_local: /essai/ga4.tgz
fluid_ng_archive: /var/tmp/zcs-ga4.tgz
fluid_ng_archive_sha256: $GA4
fluid_ng_admin_networks: [192.0.2.0/24]
fluid_ng_modules: [zcs-ng-admin]
fluid_ng_modules_source: files
fluid_ng_module_files:
  - src: /essai/paquets/zcs-ng-admin_0.0.1-essai_all.deb
    sha256: $ADMIN_SHA
fluid_ng_poll_interval: 2
EOF
# The new GA, for prepare-upgrade and upgrade: downloaded by get_url (file://), checked against its hash.
GA5_VARS=(-e "fluid_ng_archive_local=" -e "fluid_ng_archive_url=file:///essai/ga5.tgz" -e "fluid_ng_archive=/var/tmp/zcs-ga5.tgz"
          -e "fluid_ng_archive_sha256=$GA5")

# --- The tests ------------------------------------------------------------------------------------------------
ok()  { echo "OK    $*"; }
bad() { echo "ÉCHEC $*"; echec=1; }
calls() { cat "$M/appels" 2>/dev/null | wc -l; }
# play <name> <0: must pass | 1: must fail> <changed wanted: a number, or « + » for at least one, « - » for any>
#      <the installer's commands expected, separated by spaces, or « - » for none> [ansible-playbook arguments]
play() {
    local name=$1 want=$2 changed=$3 cmds=$4 rc got before after
    shift 4
    before=$(calls)
    ( cd "$A" && ansible-playbook -i "$INV" fluid-ng.yml "$@" ) > "$OUT/$name.log" 2>&1; rc=$?
    after=$(calls)
    got=$(sed -n "$((before + 1)),${after}p" "$M/appels" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')
    [ -n "$got" ] || got=-
    local recap; recap=$(grep -o 'changed=[0-9]*' "$OUT/$name.log" | tail -n 1 | cut -d= -f2)
    local why=""
    { [ "$want" = 0 ] && [ $rc = 0 ]; } || { [ "$want" = 1 ] && [ $rc != 0 ]; } || why="$why code $rc"
    [ "$got" = "$cmds" ] || why="$why appels « $got », attendu « $cmds »"
    case $changed in
        -) ;;
        +) [ "${recap:-0}" -ge 1 ] || why="$why changed=${recap:-?}, attendu au moins 1" ;;
        *) [ "${recap:-x}" = "$changed" ] || why="$why changed=${recap:-?}, attendu $changed" ;;
    esac
    if [ -z "$why" ]; then ok "$name (code $rc, changed=${recap:-?}, appels : $got)"; else bad "$name :$why (voir $name.log)"; fi
}
has() { # has <name> <text>: the run's output says it (YAML doubles an apostrophe between single quotes; JSON, the
    # output of ansible-core 2.12 on jammy, which knows no callback_result_format, escapes a double quote)
    # grep reads it all: with -q it would leave at the first match, and sed, still writing a log larger than its
    # buffer, would die of SIGPIPE, which pipefail turns into a failure. YAML folds a long string at a space, the
    # next line indented: newlines and runs of spaces read as one space, the text is found whole.
    sed -e "s/''/'/g" -e 's/\\"/"/g' "$OUT/$1.log" | tr -s '\n ' '  ' | grep -F -- "$2" > /dev/null && ok "$1 dit « $2 »" || bad "$1 ne dit pas « $2 »"
}
conf_has() { # conf_has <n>-<command> <line> | conf_lacks ...
    grep -qx -- "$2" "$M/$1.conf" && ok "réponses de $1 : $2" || bad "réponses de $1 : pas de « $2 »"
}
conf_lacks() {
    ! grep -q -- "^$2=" "$M/$1.conf" && ok "réponses de $1 : sans $2" || bad "réponses de $1 : $2 présent"
}

echo "--- les lignes de configure qui disent un changement"
# fluid_ng__configure_changes, as Ansible renders it from vars/main.yml, on lines of the installer, tested as run.yml
# tests the output (search, multiline). « 1 »: the line tells a change, « 0 »: it does not. The firewall loaded, in
# both roles, then every other « pare-feu : » line the installer prints, and an ALERT that names the firewall.
cat > /essai/lignes <<'EOF'
1 pare-feu : ports internes fermés au réseau
1 pare-feu : ports internes fermés au réseau, console ouverte à 192.0.2.0/24 2001:db8::/64
1 pare-feu : ports internes fermés au réseau, 9071 ouvert à tous (OPEN_CONSOLE=ngadmin), 7071 à 192.0.2.0/24 seulement
1 pare-feu : ports internes fermés au réseau, 9071 ouvert à tous (OPEN_CONSOLE=all), 7071 fermé au réseau
1 pare-feu : ports internes fermés au réseau, console ouverte à 192.0.2.0/24 ; 9071 gardé fermé au reste du réseau tant que ses protections ne sont pas vérifiées (OPEN_CONSOLE=ngadmin)
0 ALERT console : 9071 était ouvert à tout le réseau alors que zcs-ng-2fa n'est pas en marche (/usr/sbin/zcs-ng-2fa-config status) ; 1 administrateur(s) sans « second facteur exigé, verrouillage après 10 codes faux » : refermé au réseau, sauf depuis ADMIN_NETWORKS ; configure le rouvre à la fin, ses protections vérifiées
0 ALERT console : 9071 ouvert à tout le réseau (OPEN_CONSOLE=ngadmin), pour /ngadmin/ seul, la console d'administration de Zimbra réservée à ADMIN_NETWORKS ; le second facteur des administrateurs est la seule barrière ; 1 administrateur(s) sur 3 sans second facteur enrôlé : d'ici là, qui a son mot de passe l'enrôle à sa place
0 ALERT console : zcs-ng-2fa n'est pas en marche (/usr/sbin/zcs-ng-2fa-config status) : 9071 fermé au réseau, sauf depuis ADMIN_NETWORKS (OPEN_CONSOLE=ngadmin) ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » l'ouvrira, ceci réglé
0 ALERT console : administrateurs non lus, LDAP illisible ; le débit de 9071 n'est pas borné comme l'écrit l'installeur : 9071 fermé au réseau, sauf depuis ADMIN_NETWORKS (OPEN_CONSOLE=all) ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » l'ouvrira, ceci réglé
0 ALERT console : 9071 tenu fermé au réseau, sauf depuis ADMIN_NETWORKS (OPEN_CONSOLE=ngadmin) : zcs-ng-2fa n'est pas en marche (/usr/sbin/zcs-ng-2fa-config status) ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » l'ouvrira, ceci réglé
0 ALERT console : 9071 ouvert seulement à ADMIN_NETWORKS (OPEN_CONSOLE=all) : ses protections sont là, mais la règle qui l'ouvre à tout le réseau n'est pas chargée ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » la pose
0 ALERT console : table inet fluid_ng non chargée : l'ouverture de 9071 à tout le réseau (OPEN_CONSOLE=ngadmin) n'y est pas ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » la pose, ses protections vérifiées
0 ALERT ADMIN_NETWORKS : 0.0.0.0/0 laisse entrer tout le réseau sur 7071, la console d'administration de Zimbra en direct, et sur 9071 ; et, pendant une mise à jour, sur tous les ports de Zimbra, 25 compris. Pour ouvrir la console seule, OPEN_CONSOLE (docs/installeur.md, 'Console open to the network')
1 pare-feu : 443 ouvert à OFFICE_CLIENTS seulement (192.0.2.10 2001:db8::10)
1 pare-feu : retiré (FIREWALL=non)
1 pare-feu : retiré (FIREWALL=externe)
1 pare-feu : 7073 fermé au réseau, pour la passerelle MCP ; le reste au pare-feu en amont (FIREWALL=externe)
1 pare-feu : retiré (FIREWALL=externe, plus de passerelle MCP) : 7073 n'est plus fermé sur ce serveur ; les mots de passe d'application « MCP — … » restent dans les comptes, à révoquer depuis le webmail (Applications connectées)
0 pare-feu : déjà à jour
1 réglage : débit de la console borné par adresse (9071 : 10 requêtes/s, rafale de 300, 100 requêtes en cours ; au-delà, 429)
1 réglage : débit de la console retiré, la console hors de MODULES
1 réglage : débit de la console borné par adresse (9071 : 10 requêtes/s, rafale de 300, 100 requêtes en cours ; au-delà, 429 ; la console d'administration de Zimbra réservée à ADMIN_NETWORKS, 403 ailleurs)
0 console : débit borné par adresse (9071 : 10 requêtes/s, rafale de 300, 100 requêtes en cours ; au-delà, 429)
0 ALERT console : le débit de 9071 n'est pas borné comme l'écrit l'installeur (/etc/zcs-ng/nginx.d/zcs-ng-console.global.conf, /etc/zcs-ng/nginx.d/zcs-ng-console.admin.conf absents ou changés) ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » les repose
1 administrateurs : 3 compte(s) réglé(s) : second facteur exigé, verrouillage après 10 codes faux
0 administrateurs : 4 compte(s), à chacun : second facteur exigé, verrouillage après 10 codes faux
0 administrateurs : 2 sur 4 sans second facteur enrôlé : chacun l'enrôle par le webmail ; d'ici là, qui a son mot de passe peut l'enrôler à sa place
0 ALERT administrateurs : 1 compte(s) toujours sans « second facteur exigé, verrouillage après 10 codes faux », zmprov ne les a pas réglés ; « /root/zcs-ng-installer configure /root/zcs-ng.conf » le reprend
0 ALERT administrateurs : second facteur non imposé, zcs-ng-2fa absent (sans lui, personne ne peut en enrôler un)
0 ALERT administrators: 1 account(s) still without 'second factor required, lockout after 10 wrong codes', zmprov did not set them; '/root/zcs-ng-installer configure /root/zcs-ng.conf' takes it again
0 ALERT administrators: second factor not enforced, zcs-ng-2fa absent (without it, nobody can enrol one)
0 firewall: none (FIREWALL=no); the relay admits only OFFICE_CLIENTS, by its own list
0 firewall: 443 is open to no mail server
0 ALERT console: 9071 closed to the network, except from ADMIN_NETWORKS (OPEN_CONSOLE=ngadmin): administrators not read, LDAP unreadable; '/root/zcs-ng-installer configure /root/zcs-ng.conf' will open it, this settled
0 apt repository: test key APT_KEY=/root/fluid-ng-apt-essai.asc (primary 32FDEA8E693E0A523394D8607E786603F8B66473; subkeys DB994BDDFB9B10D7E85E5864124735B446ABC52D 4BEBF761F9869708A4ADBD3913F5FC8F0FA49B92) instead of the delivered key: tests only, never in production
0 apt repository: already up to date (fluid-ng, https://apt.exemple.test)
0 apt repository: left as it is (APT_REPOSITORY=no)
0 apt repository: ALERT, the installed zimbra-core does not carry zcsngConfigureApt; apt sources left as they are
1 apt repository: zcs-ng apt: /etc/apt/keyrings/zcs-ng-apt.asc written
1 dépôt apt : /etc/apt/sources.list.d/zcs-ng.sources écrit
1 apt repository: /etc/apt/sources.list.d/zcs-ng.sources written
1 module zcs-ng-office-ds: installed, relay for office.exemple.test
0 dépôt apt : clé d'essai APT_KEY=/root/fluid-ng-apt-essai.asc (principale 32FDEA8E693E0A523394D8607E786603F8B66473 ; sous-clés DB994BDDFB9B10D7E85E5864124735B446ABC52D 4BEBF761F9869708A4ADBD3913F5FC8F0FA49B92) à la place de la clé livrée : essais seulement, jamais en production
1 dépôt apt : zcs-ng apt: /etc/apt/keyrings/zcs-ng-apt.asc written
0 dépôt apt : déjà à jour (fluid-ng, https://apt.exemple.test)
0 dépôt apt : laissé tel quel (APT_REPOSITORY=non)
0 dépôt apt : ALERTE, le zimbra-core installé ne porte pas zcsngConfigureApt ; sources apt laissées telles quelles
0 pare-feu : en place
0 pare-feu : en place, 443 ouvert à OFFICE_CLIENTS seulement
0 pare-feu : 443 n'est ouvert à aucun serveur de courrier
0 pare-feu : absent
0 pare-feu : aucun (FIREWALL=non) ; le relais n'admet qu'OFFICE_CLIENTS, par sa propre liste
0 pare-feu : externe (déclaré) : en amont, fermer au réseau tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 et udp 11211 ; n'ouvrir 7071 et 9071 qu'à 192.0.2.0/24 2001:db8::/64
0 pare-feu : externe (déclaré) : en amont, fermer au réseau tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 et udp 11211 ; n'ouvrir 7071 et 9071 à personne (ADMIN_NETWORKS vide)
0 pare-feu : externe (déclaré) : en amont, n'ouvrir 443 qu'à OFFICE_CLIENTS (192.0.2.10 2001:db8::10) et fermer 8000 au réseau
0 pare-feu : externe (déclaré) : en amont, fermer au réseau tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 et udp 11211 ; ouvrir 9071 à tous (OPEN_CONSOLE=all) ; n'ouvrir 7071 qu'à 192.0.2.0/24
0 pare-feu : nft absent (apt install nftables), ou FIREWALL=non
0 pare-feu : nft absent (apt install nftables) : avec FIREWALL=externe, la passerelle MCP demande quand même la table qui ferme 7073 sur ce serveur
0 pare-feu : en place, 7073 fermé au réseau pour la passerelle MCP
0 ALERT pare-feu : la table qui ferme 7073 pour la passerelle MCP n'est pas en place (dix lectures, la première : nft, code 1 : Error: No such file or directory) : 7073 est OUVERT à tout ce que laisse passer le pare-feu en amont, alors qu'il doit être filtré par le pare-feu. « /root/zcs-ng-installer configure /root/zcs-ng.conf » la repose
0 ALERT pare-feu : la table qui ferme 7073 pour la passerelle MCP ne sera pas rechargée au démarrage : son unité (fluid-ng-pare-feu.service) n'est pas activée : après le prochain démarrage, 7073 sera OUVERT au réseau, alors qu'il doit être filtré par le pare-feu. « /root/zcs-ng-installer configure /root/zcs-ng.conf » la réactive
0 ALERT OnlyOffice : https://office.exemple.test/healthcheck rend 000 (machine office absente, certificat, pare-feu ou OFFICE_CLIENTS) : elle peut venir après, l'édition l'attendra
1 firewall: internal ports closed to the network
1 firewall: internal ports closed to the network, console open to 192.0.2.0/24 2001:db8::/64
1 firewall: internal ports closed to the network, 9071 open to everyone (OPEN_CONSOLE=ngadmin), 7071 to 192.0.2.0/24 only
1 firewall: internal ports closed to the network, 9071 open to everyone (OPEN_CONSOLE=all), 7071 closed to the network
1 firewall: 443 open to OFFICE_CLIENTS only (192.0.2.10 2001:db8::10)
1 firewall: removed (FIREWALL=no)
1 firewall: removed (FIREWALL=external)
1 firewall: 7073 closed to the network, for the MCP gateway; the rest left to the upstream firewall (FIREWALL=external)
1 firewall: removed (FIREWALL=external, no more MCP gateway): 7073 is no longer closed on this server
0 firewall: already up to date
0 firewall: in place
0 firewall: in place, 443 open to OFFICE_CLIENTS only
0 firewall: missing (ten reads, the first: nft, code 1)
0 firewall: external (declared): upstream, open 443 to OFFICE_CLIENTS (192.0.2.10 2001:db8::10) only and close 8000 to the network
0 ALERT firewall: the table that closes 7073 for the MCP gateway is not in place (ten reads, the first: nft, code 1)
1 setting: console rate limit bounded per address (9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429)
1 setting: console rate limit removed, the console is not in MODULES
0 console: rate limit bounded per address (9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429)
1 setting: trusted peers for X-Forwarded-For: this server
1 setting: zimbraMailTrustedIP = 192.0.2.10 127.0.0.1
0 setting: zimbraMailTrustedIP already up to date
1 module zcs-ng-front: installed
1 administrators: 3 account(s) set: second factor required, lockout after 10 wrong codes
0 ALERT administrators: 1 account(s) still without 'second factor required, lockout after 10 wrong codes', zmprov did not set them
EOF
cat > /essai/lignes.yml <<EOF
- hosts: localhost
  connection: local
  gather_facts: false
  vars_files: [$A/roles/fluid_ng/vars/main.yml]
  tasks:
    - name: Lignes de l'installeur, sous l'expression du rôle
      ansible.builtin.copy:
        dest: /essai/lignes.res
        mode: "0644"
        content: |
          {% for l in lookup('ansible.builtin.file', '/essai/lignes').splitlines() %}
          {{ (l[2:] is search(fluid_ng__configure_changes, multiline=True)) | ternary('1', '0') }} {{ l }}
          {% endfor %}
EOF
( cd "$A" && ansible-playbook -i localhost, -e ansible_python_interpreter=/usr/bin/python3 /essai/lignes.yml ) \
  > "$OUT/lignes.log" 2>&1 || bad "lignes : le playbook a échoué (voir lignes.log)"
n=0
while read -r got want line; do
    [ -n "$got" ] || continue
    n=$((n + 1))
    if [ "$got" = "$want" ]; then
        if [ "$want" = 1 ]; then ok "ligne comptée : $line"; else ok "ligne non comptée : $line"; fi
    elif [ "$want" = 1 ]; then bad "ligne non comptée, à tort : $line"
    else bad "ligne comptée, à tort : $line"; fi
done < /essai/lignes.res
[ "$n" = "$(grep -c . /essai/lignes)" ] && ok "lignes : $n lues" || bad "lignes : $n lues sur $(grep -c . /essai/lignes)"

echo "--- refus avant tout"
play sans-etape 1 - -
has sans-etape "fluid_ng_step"
play statut-vierge 1 - - -e fluid_ng_step=status
has statut-vierge "fluid-ng.conf missing"
play ancien-nom 1 - - -e fluid_ng_step=check -e zcs_ng_modules=x
has ancien-nom "zcs_ng_modules: the role is called fluid_ng"
play mdp-interdit 1 - - -e fluid_ng_step=check -e "fluid_ng_admin_password=essai\$avec-un-dollar"
has mdp-interdit "12 to 128 characters"
play diese 1 - - -e fluid_ng_step=check -e "fluid_ng_timezone=Europe/Paris#x"
has diese "TIMEZONE: no line break"
play deux-archives 1 - - -e fluid_ng_step=check -e fluid_ng_archive_url=file:///essai/ga4.tgz
has deux-archives "not both"
# FIREWALL without a default: fluid_ng_firewall required, one of the installer's three words; refused before the
# first task, missing as empty.
cp "$INV/group_vars/fluid_ng/main.yml" /essai/group-vars.garde
grep -v '^fluid_ng_firewall:' /essai/group-vars.garde > "$INV/group_vars/fluid_ng/main.yml"
play pare-feu-absent 1 - - -e fluid_ng_step=check
has pare-feu-absent "missing required arguments: fluid_ng_firewall"
cp /essai/group-vars.garde "$INV/group_vars/fluid_ng/main.yml"
play pare-feu-vide 1 - - -e fluid_ng_step=check -e fluid_ng_firewall=
has pare-feu-vide "fluid_ng_firewall must be one of"

echo "--- check et install sur un serveur vierge"
play check-vierge 0 + check -e fluid_ng_step=check
conf_lacks 1-check MODULES
conf_has 1-check "ARCHIVE_SHA256=$GA4"
conf_has 1-check "ADMIN_NETWORKS=192.0.2.0/24"
conf_has 1-check "FIREWALL=oui"
[ "$(stat -c %a /root/fluid-ng.conf)" = 600 ] && ok "fluid-ng.conf en 0600" || bad "fluid-ng.conf en $(stat -c %a /root/fluid-ng.conf)"
# After check-vierge, which the tests read as 1-check. The English words, which the installer keeps
# inside; the French ones stay accepted (FIREWALL=oui above).
play pare-feu-anglais 0 - check -e fluid_ng_step=check -e fluid_ng_firewall=external
conf_has "$(cat "$M/n")-check" "FIREWALL=external"
# A bare yes or no in YAML is a boolean: written as the word, which the installer reads.
play pare-feu-booleen 0 - check -e fluid_ng_step=check -e '{"fluid_ng_firewall": true, "fluid_ng_hsts": false}'
conf_has "$(cat "$M/n")-check" "FIREWALL=yes"
conf_has "$(cat "$M/n")-check" "HSTS=no"
# OnlyOffice waits with MODULES: the installer's check refuses OFFICE without its modules in MODULES.
OFFICE_VIERGE='{"fluid_ng_office": "distant", "fluid_ng_office_url": "https://office.exemple.test/",
  "fluid_ng_modules": ["zcs-ng-admin", "zcs-ng-convert", "zcs-ng-front", "zcs-ng-office"]}'
play check-vierge-office 0 - check -e fluid_ng_step=check -e "$OFFICE_VIERGE"
conf_lacks "$(cat "$M/n")-check" MODULES
conf_lacks "$(cat "$M/n")-check" OFFICE
conf_lacks "$(cat "$M/n")-check" OFFICE_URL
echo "--- the archive as a folder (fluid_ng_archive_folder), on a virgin server"
# A .tgz of a folder with the installer at its top (here faux-installeur) and its manifest. The role compares the sum of the
# .tgz whichever way it came, and extracts only a folder that is its own: one already there must be exactly the archive's.
NAME=fluid-ng-ga150a-ubuntu24-amd64
mkdir -p "/essai/dossier/$NAME"
cp "$A/essais/faux-installeur" "/essai/dossier/$NAME/fluid-ng-installer"; chmod 755 "/essai/dossier/$NAME/fluid-ng-installer"
( cd "/essai/dossier/$NAME" && sha256sum fluid-ng-installer > MANIFEST.sha256 )
tar czf "/essai/$NAME.tgz" -C /essai/dossier "$NAME"
FOLD=$(sha256sum "/essai/$NAME.tgz" | cut -d' ' -f1)
FOLDER_ARGS=(-e fluid_ng_archive_folder=true -e "fluid_ng_archive_local=/essai/$NAME.tgz" -e "fluid_ng_archive=/var/tmp/$NAME.tgz")
play dossier-somme-fausse 1 - - -e fluid_ng_step=check "${FOLDER_ARGS[@]}" -e fluid_ng_archive_sha256=0000000000000000000000000000000000000000000000000000000000000000
has dossier-somme-fausse "the archive is not the one named"
[ ! -e "/opt/$NAME" ] && ok "RED: a .tgz of another sum is not extracted (copy from the controller)" || bad "a .tgz of another sum was extracted"
mkdir -p "/opt/$NAME"; echo "not the archive's" > "/opt/$NAME/MANIFEST.sha256"
play dossier-deja-la 1 - - -e fluid_ng_step=check "${FOLDER_ARGS[@]}" -e "fluid_ng_archive_sha256=$FOLD"
has dossier-deja-la "is not exactly this archive's folder"
[ ! -e "/opt/$NAME/fluid-ng-installer" ] && ok "RED: a folder already there that is not the archive's is not used, nor completed" || bad "a foreign folder was completed"
rm -rf /opt/fluid-ng-ga150a-ubuntu24-amd64
play dossier-vert 0 - check -e fluid_ng_step=check "${FOLDER_ARGS[@]}" -e "fluid_ng_archive_sha256=$FOLD"
[ -x "/opt/$NAME/fluid-ng-installer" ] && ok "GREEN: the archive extracted under /opt, its installer is the one that ran" || bad "the folder is not under /opt"
N=$(cat "$M/n")
conf_lacks "$N-check" ARCHIVE; conf_lacks "$N-check" ARCHIVE_SHA256
play dossier-deuxieme 0 - check -e fluid_ng_step=check "${FOLDER_ARGS[@]}" -e "fluid_ng_archive_sha256=$FOLD"
rm -rf /opt/fluid-ng-ga150a-ubuntu24-amd64

# The previous name's state directory is alone (a first installation that failed under an older installer): the
# password is written there, and the installer moves it; a new directory made beside it would leave the old one aside.
install -d -m 700 /root/zcs-ng-installer
play install 0 + "install configure" -e fluid_ng_step=install -e "fluid_ng_admin_password=$MDP" --diff -vvv
conf_lacks "$(( $(cat "$M/n") - 1 ))-install" MODULES
conf_has "$(cat "$M/n")-configure" "MODULES=zcs-ng-admin"
[ "$(cat "$M/mot-de-passe")" = donne ] && ok "install a pris le mot de passe donné" || bad "install a tiré son mot de passe"
[ "$(cat $ST/admin-password)" = "$MDP" ] && ok "admin-password : le mot de passe, sans saut de ligne" || bad "admin-password : autre contenu"
[ "$(stat -c %a $ST/admin-password) $(stat -c %a $ST)" = "600 700" ] && ok "admin-password en 0600, $ST en 0700" \
    || bad "admin-password en $(stat -c %a $ST/admin-password), $ST en $(stat -c %a $ST)"
[ ! -e /root/zcs-ng-installer ] && ok "le répertoire de l'ancien nom, seul, a été déplacé : le mot de passe n'a pas fait un répertoire neuf à côté" \
    || bad "l'ancien répertoire de l'installeur est resté à côté du neuf"
dpkg-query -W -f='${db:Status-Abbrev}' zcs-ng-admin | grep -q '^ii' && ok "zcs-ng-admin installé" || bad "zcs-ng-admin absent"

echo "--- install rejoué : status seulement, rien ne change"
cp /root/fluid-ng.conf /essai/conf-avant
play install-rejoue 0 0 status -e fluid_ng_step=install -e "fluid_ng_admin_password=$MDP"
play install-ecart 1 - - -e fluid_ng_step=install -e '{"fluid_ng_trusted_proxies": ["192.0.2.2"]}'
has install-ecart "fluid_ng_step=configure"
cmp -s /root/fluid-ng.conf /essai/conf-avant && ok "install-ecart : fichier de réponses inchangé" || bad "install-ecart : fichier de réponses changé"

echo "--- configure"
play configure 0 + configure -e fluid_ng_step=configure -e '{"fluid_ng_trusted_proxies": ["192.0.2.2"]}'
conf_has "$(cat "$M/n")-configure" "TRUSTED_PROXIES=192.0.2.2"
has configure "setting: zimbraMailTrustedIP = "
dpkg -i /essai/paquets/zcs-ng-eas_0.0.1-essai_all.deb > /dev/null
play module-hors-liste 1 - - -e fluid_ng_step=configure
has module-hors-liste "fluid-ng-eas: installed outside fluid_ng_modules"
play prepare-hors-liste 1 - - -e fluid_ng_step=prepare-upgrade "${GA5_VARS[@]}"
dpkg -r zcs-ng-eas > /dev/null
play configure-check 0 - - -e fluid_ng_step=configure --check
play statut 0 0 status -e fluid_ng_step=status
play statut-ecart 0 0 status -e fluid_ng_step=status -e '{"fluid_ng_trusted_proxies": ["192.0.2.3"]}'
has statut-ecart "inventory would write: fluid_ng_step=configure"
play statut-check 0 0 status -e fluid_ng_step=status --check

echo "--- check sur un serveur installé, un module sans son paquet : le rôle le posera au configure"
dpkg -r zcs-ng-admin > /dev/null
play check-a-poser 0 - check -e fluid_ng_step=check
has check-a-poser "module zcs-ng-admin: package missing, which the Ansible role sets before configure"
conf_has "$(cat "$M/n")-check" "MODULES=zcs-ng-admin"
dpkg-query -W -f='${db:Status-Abbrev}' zcs-ng-admin 2>/dev/null | grep -q '^ii' \
    && bad "check-a-poser : le paquet posé par check" || ok "check-a-poser : rien de posé"

echo "--- le verrou de dpkg tenu : le rôle attend avant le paquet du module"
# As apt's timers given back at the end of install, one of them catching up: a stand-in holds the lock for 12 s.
dpkg -r zcs-ng-admin > /dev/null
rm -f /essai/verrou-pris /essai/verrou-rendu
python3 -I -c '
import fcntl, time
f = open("/var/lib/dpkg/lock-frontend", "a"); fcntl.lockf(f, fcntl.LOCK_EX)
open("/essai/verrou-pris", "w").close(); time.sleep(12)
open("/essai/verrou-rendu", "w").write("%d" % time.time())' &
tenant=$!
for i in $(seq 1 50); do [ -e /essai/verrou-pris ] && break; sleep 0.2; done
play verrou 0 + configure -e fluid_ng_step=configure -e '{"fluid_ng_trusted_proxies": ["192.0.2.2"]}'
wait $tenant
has verrou "FAILED - RETRYING"
has verrou "apt and dpkg free"
pose=$(date -d "$(grep ' install zcs-ng-admin:all ' /var/log/dpkg.log | tail -n 1 | cut -d' ' -f1-2)" +%s 2>/dev/null)
rendu=$(cat /essai/verrou-rendu 2>/dev/null)
if [ -n "$pose" ] && [ -n "$rendu" ] && [ "$pose" -ge "$rendu" ]; then ok "zcs-ng-admin posé après le verrou rendu ($pose, $rendu)"
else bad "zcs-ng-admin posé à ${pose:-?}, verrou rendu à ${rendu:-?}"; fi

echo "--- mise à jour"
play prepare 0 + prepare-upgrade -e fluid_ng_step=prepare-upgrade "${GA5_VARS[@]}"
conf_has "$(cat "$M/n")-prepare-upgrade" "ARCHIVE_SHA256=$GA5"
[ "$(sha256sum /var/tmp/zcs-ga5.tgz | cut -d' ' -f1)" = "$GA5" ] && ok "archive GA.5 téléchargée, empreinte conforme" || bad "archive GA.5"
play prepare-rejoue 0 0 - -e fluid_ng_step=prepare-upgrade "${GA5_VARS[@]}"
has prepare-rejoue "nothing runs again"
play configure-fenetre 1 - - -e fluid_ng_step=configure
has configure-fenetre 'in the state "prepared"'
play install-fenetre 1 - - -e fluid_ng_step=install
play upgrade-sans-instantane 1 - - -e fluid_ng_step=upgrade "${GA5_VARS[@]}"
has upgrade-sans-instantane "fluid_ng_snapshot_taken=true"
play upgrade 0 + upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
# The access, in the installer's words: taken from upgrade's output, then from etat (ACCESS) once done; status the same.
has upgrade "Upgrade done. Access: fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)."
play upgrade-rejoue 0 0 - -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has upgrade-rejoue "nothing runs again"
has upgrade-rejoue "Access: fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)."
play statut-fermeture 1 - status -e fluid_ng_step=status
has statut-fermeture "accès : fermeture de mise à jour (état « done ») : fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)"
play reopen 0 + reopen -e fluid_ng_step=reopen "${GA5_VARS[@]}"
play reopen-rejoue 0 0 reopen -e fluid_ng_step=reopen "${GA5_VARS[@]}"
has reopen-rejoue "access: nothing to reopen"
play upgrade-sans-prepare 1 + upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has upgrade-sans-prepare "upgrade suit prepare-upgrade"
# A resumption after « failed-packages » (our packages not brought up, after install.sh): the snapshot still asked for,
# the answers written again, then upgrade, which the installer resumes without install.sh; reopen after it. The state
# is the installer of before's, in French (echec-paquets, ACCES): the role reads it in English, and the installer
# rewrites it once, the old file kept as etat.pre-english.
install -d -m 700 /root/fluid-ng-installer/maj
printf 'ETAT=echec-paquets\nARCHIVE_SHA256=%s\nACCES=fermé à tous (port 25 compris), sauf la boucle locale\n' "$GA5" \
  > /root/fluid-ng-installer/maj/etat
play reprise-paquets-sans-instantane 1 - - -e fluid_ng_step=upgrade "${GA5_VARS[@]}"
has reprise-paquets-sans-instantane "fluid_ng_snapshot_taken=true"
play reprise-paquets 0 + upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has reprise-paquets "Upgrade done. Access: fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)."
grep -qx 'ETAT=echec-paquets' /root/fluid-ng-installer/maj/etat.pre-english && grep -qx 'STATE=done' /root/fluid-ng-installer/maj/etat \
  && ok "reprise-paquets : l'état français réécrit en anglais, l'ancien gardé (etat.pre-english)" \
  || bad "reprise-paquets : état $(sed -n 's/^STATE=//p' /root/fluid-ng-installer/maj/etat | tail -n 1), etat.pre-english $(ls /root/fluid-ng-installer/maj/etat.pre-english 2>&1)"
play reprise-paquets-rejoue 0 0 - -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has reprise-paquets-rejoue "Access: fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)."
play reprise-paquets-reopen 0 + reopen -e fluid_ng_step=reopen "${GA5_VARS[@]}"
has reprise-paquets-reopen "accès : rouvert"
# A state still under the installer's previous name (a prepare-upgrade of the previous installer, or one that has not
# moved it yet): the role reads it there, and the window is still shut to configure.
mv /root/fluid-ng-installer /root/zcs-ng-installer-attente
install -d -m 700 /root/zcs-ng-installer/maj
printf 'ETAT=prepare\nARCHIVE_SHA256=%s\n' "$GA5" > /root/zcs-ng-installer/maj/etat
play etat-ancien-nom 1 - - -e fluid_ng_step=configure
has etat-ancien-nom 'in the state "prepared"'
rm -rf /root/zcs-ng-installer
mv /root/zcs-ng-installer-attente /root/fluid-ng-installer
# A resumption after « failed-removal » (route of zcsplus: the removal of its packages failed, before install.sh): the
# fake upgrade ends there (retrait-echoue); the snapshot still asked for; then upgrade, which plays the removal again,
# up to « done »; reopen after it.
play retrait-prepare 0 + prepare-upgrade -e fluid_ng_step=prepare-upgrade "${GA5_VARS[@]}"
touch "$M/retrait-echoue"
play retrait-echec 1 - upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
rm -f "$M/retrait-echoue"
has retrait-echec "il rejoue le retrait des paquets de zcsplus, puis install.sh"
e=$(sed -n 's/^STATE=//p' /root/fluid-ng-installer/maj/etat | tail -n 1)
[ "$e" = failed-removal ] && ok "retrait-echec : état failed-removal" || bad "retrait-echec : état ${e:-aucun}"
play retrait-sans-instantane 1 - - -e fluid_ng_step=upgrade "${GA5_VARS[@]}"
has retrait-sans-instantane "fluid_ng_snapshot_taken=true"
play retrait-reprise 0 + upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has retrait-reprise "resuming after 'failed-removal': the removal of the zcsplus packages is replayed, then install.sh"
has retrait-reprise "Upgrade done. Access: fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (192.0.2.0/24)."
play retrait-reopen 0 + reopen -e fluid_ng_step=reopen "${GA5_VARS[@]}"
has retrait-reopen "accès : rouvert"
# The access said in English, as the installer says it (/essai/monde/anglais): step_upgrade relays
# « access: » (the default phrase otherwise), and reopen counts « access: reopened » as its one change.
touch "$M/anglais"
play anglais-prepare 0 + prepare-upgrade -e fluid_ng_step=prepare-upgrade "${GA5_VARS[@]}"
play anglais-upgrade 0 + upgrade -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true "${GA5_VARS[@]}"
has anglais-upgrade "Upgrade done. Access: closed (port 25 included), except from ADMIN_NETWORKS (192.0.2.0/24)."
play anglais-reopen 0 1 reopen -e fluid_ng_step=reopen "${GA5_VARS[@]}"
has anglais-reopen "access: reopened (closed since "
rm -f "$M/anglais"

echo "--- la console ouverte au réseau (fluid_ng_open_console, OPEN_CONSOLE)"
# « no » by default, written. A value out of the list: refused by argument_specs, before the first task. A French word:
# written as given, and read by the real installer's own case (faux-installeur), in English.
conf_has 1-check "OPEN_CONSOLE=no"
has check-vierge "OPEN_CONSOLE lu : no"
play console-autre 1 - - -e fluid_ng_step=check -e fluid_ng_open_console=oui
has console-autre "fluid_ng_open_console must be one of"
has console-autre "got: oui"
play console-tout 0 - check -e fluid_ng_step=check -e fluid_ng_open_console=tout
conf_has "$(cat "$M/n")-check" "OPEN_CONSOLE=tout"
has console-tout "OPEN_CONSOLE lu : all"

echo "--- la clé d'essai (fluid_ng_apt_key, APT_KEY)"
printf 'clé d essai du banc\n' > /essai/cle-essai.asc
play cle-autre-depot 1 - - -e fluid_ng_step=check -e fluid_ng_apt_key=/essai/cle-essai.asc
has cle-autre-depot "with fluid_ng_apt_repository: fluid-ng"
[ ! -e /root/fluid-ng-apt-essai.asc ] && ok "cle-autre-depot : rien de copié" || bad "cle-autre-depot : la clé copiée malgré le refus"
play cle-essai 0 - check -e fluid_ng_step=check -e fluid_ng_apt_key=/essai/cle-essai.asc -e fluid_ng_apt_repository=fluid-ng
conf_has "$(cat "$M/n")-check" "APT_KEY=/root/fluid-ng-apt-essai.asc"
conf_has "$(cat "$M/n")-check" "APT_REPOSITORY=fluid-ng"
cmp -s /essai/cle-essai.asc /root/fluid-ng-apt-essai.asc && [ "$(stat -c '%a %U:%G' /root/fluid-ng-apt-essai.asc)" = "644 root:root" ] \
    && ok "cle-essai : la clé copiée en /root/fluid-ng-apt-essai.asc, root, 0644" || bad "cle-essai : clé absente, autre ou d'autres droits"
# Le nom neuf du dépôt : argument_specs et validate.yml l'acceptent avec la clé d'essai, qui est celle de notre dépôt sous l'un
# ou l'autre de ses noms. La clé est recopiée de zéro : celle du jeu d'avant est retirée.
rm -f /root/fluid-ng-apt-essai.asc
play cle-essai-fluid-ng 0 - check -e fluid_ng_step=check -e fluid_ng_apt_key=/essai/cle-essai.asc -e fluid_ng_apt_repository=fluid-ng
conf_has "$(cat "$M/n")-check" "APT_KEY=/root/fluid-ng-apt-essai.asc"
conf_has "$(cat "$M/n")-check" "APT_REPOSITORY=fluid-ng"
cmp -s /essai/cle-essai.asc /root/fluid-ng-apt-essai.asc && [ "$(stat -c '%a %U:%G' /root/fluid-ng-apt-essai.asc)" = "644 root:root" ] \
    && ok "cle-essai-fluid-ng : la clé copiée en /root/fluid-ng-apt-essai.asc, root, 0644" || bad "cle-essai-fluid-ng : clé absente, autre ou d'autres droits"
play cle-sans 0 - check -e fluid_ng_step=check
conf_lacks "$(cat "$M/n")-check" APT_KEY

echo "--- les zimlets sans paquet d'un serveur zcsplus (fluid_ng_orphan_zimlets, ORPHAN_ZIMLETS)"
# Empty by default: the key left out. A value out of the list: refused by argument_specs, before the first task. A
# French word: written as given, and read by the real installer's own case (faux-installeur), in English.
conf_lacks 1-check ORPHAN_ZIMLETS
play orphelins-autre 1 - - -e fluid_ng_step=check -e fluid_ng_orphan_zimlets=peut-etre
has orphelins-autre "fluid_ng_orphan_zimlets must be one of"
has orphelins-autre "got: peut-etre"
play orphelins-retirer 0 - check -e fluid_ng_step=check -e fluid_ng_orphan_zimlets=retirer
conf_has "$(cat "$M/n")-check" "ORPHAN_ZIMLETS=retirer"
has orphelins-retirer "ORPHAN_ZIMLETS lu : remove"

echo "--- OnlyOffice sur le serveur de courrier (fluid_ng_office, OFFICE)"
# Refused by the role before the installer runs: nothing called, no package installed.
OM='"fluid_ng_modules": ["zcs-ng-admin", "zcs-ng-convert", "zcs-ng-front", "zcs-ng-office"]'
play office-url-sans-distant 1 - - -e fluid_ng_step=check -e fluid_ng_office_url=https://office.exemple.test/
has office-url-sans-distant "go with fluid_ng_office: remote"
play office-autre 1 - - -e fluid_ng_step=check -e fluid_ng_office=ailleurs
has office-autre "fluid_ng_office"
play office-url-http 1 - - -e fluid_ng_step=check -e "{\"fluid_ng_office\": \"distant\", \"fluid_ng_office_url\": \"http://office.exemple.test/\", $OM}"
has office-url-http "fluid_ng_office_url: https://"
play office-ca-relatif 1 - - -e fluid_ng_step=check \
  -e "{\"fluid_ng_office\": \"distant\", \"fluid_ng_office_url\": \"https://office.exemple.test/\", \"fluid_ng_office_ca\": \"relais.pem\", $OM}"
has office-ca-relatif "fluid_ng_office_ca: an absolute path"
play office-sans-module 1 - - -e fluid_ng_step=check -e '{"fluid_ng_office": "distant", "fluid_ng_office_url": "https://office.exemple.test/"}'
has office-sans-module "needs, in fluid_ng_modules, fluid-ng-office, and fluid-ng-convert"
play office-ds-en-distant 1 - - -e fluid_ng_step=check -e '{"fluid_ng_office": "distant", "fluid_ng_office_url": "https://office.exemple.test/",
  "fluid_ng_modules": ["zcs-ng-convert", "zcs-ng-front", "zcs-ng-office", "zcs-ng-office-ds"]}'
play office-sans-front 1 - - -e fluid_ng_step=check -e '{"fluid_ng_office": "distant", "fluid_ng_office_url": "https://office.exemple.test/",
  "fluid_ng_modules": ["zcs-ng-convert", "zcs-ng-office"]}'
play office-convert-non 1 - - -e fluid_ng_step=check -e "{\"fluid_ng_office\": \"distant\", \"fluid_ng_office_url\": \"https://office.exemple.test/\", \"fluid_ng_convert\": \"non\", $OM}"
play office-convert-no 1 - - -e fluid_ng_step=check -e "{\"fluid_ng_office\": \"remote\", \"fluid_ng_office_url\": \"https://office.exemple.test/\", \"fluid_ng_convert\": \"no\", $OM}"
has office-convert-no "fluid_ng_convert not no"
play office-module-sans-office 1 - - -e fluid_ng_step=check -e "{$OM}"
has office-module-sans-office "neither fluid-ng-office nor fluid-ng-office-ds"
play office-local-sans-ds 1 - - -e fluid_ng_step=check -e "{\"fluid_ng_office\": \"local\", $OM}"
has office-local-sans-ds "fluid-ng-office and fluid-ng-office-ds"
dpkg-query -W -f='${db:Status-Abbrev}' zcs-ng-office 2>/dev/null | grep -q '^ii' && bad "refus : zcs-ng-office posé" || ok "refus : rien de posé"
# check, the modules to come named to the installer: the keys written, and read by the installer's own functions.
DIST="\"fluid_ng_office\": \"distant\", \"fluid_ng_office_url\": \"https://office.exemple.test/\", $OM"
play office-check 0 - check -e fluid_ng_step=check -e "{$DIST}"
conf_has "$(cat "$M/n")-check" "OFFICE=distant"
conf_has "$(cat "$M/n")-check" "OFFICE_URL=https://office.exemple.test/"
conf_lacks "$(cat "$M/n")-check" OFFICE_CA
conf_has "$(cat "$M/n")-check" "MODULES=zcs-ng-admin zcs-ng-convert zcs-ng-front zcs-ng-office"
has office-check "OnlyOffice lu : OFFICE=remote OFFICE_URL=https://office.exemple.test/ OFFICE_CA=/root/fluid-ng-installer/office-ca.pem"
has office-check "module zcs-ng-office: package missing, which the Ansible role sets before configure"
play office-ca-systeme 0 - check -e fluid_ng_step=check -e "{$DIST, \"fluid_ng_office_ca\": \"systeme\"}"
conf_has "$(cat "$M/n")-check" "OFFICE_CA="
has office-ca-systeme "OFFICE_CA=(vide)"
# The English words: remote, system; written as given, read by the installer's own functions.
DIST_EN="\"fluid_ng_office\": \"remote\", \"fluid_ng_office_url\": \"https://office.exemple.test/\", $OM"
play office-check-anglais 0 - check -e fluid_ng_step=check -e "{$DIST_EN, \"fluid_ng_office_ca\": \"system\"}"
conf_has "$(cat "$M/n")-check" "OFFICE=remote"
conf_has "$(cat "$M/n")-check" "OFFICE_CA="
has office-check-anglais "OnlyOffice lu : OFFICE=remote OFFICE_URL=https://office.exemple.test/ OFFICE_CA=(vide)"
play office-ca-chemin 0 - check -e fluid_ng_step=check \
  -e "{\"fluid_ng_office\": \"distant\", \"fluid_ng_office_url\": \"https://office.exemple.test:09443\", \"fluid_ng_office_ca\": \"/root/relais.pem\", $OM}"
conf_has "$(cat "$M/n")-check" "OFFICE_URL=https://office.exemple.test:09443"
conf_has "$(cat "$M/n")-check" "OFFICE_CA=/root/relais.pem"
has office-ca-chemin "OnlyOffice lu : OFFICE=remote OFFICE_URL=https://office.exemple.test:9443/ OFFICE_CA=/root/relais.pem"
# configure: the packages, then the keys; status says nothing differs; the inventory without OnlyOffice would write
# another file.
FICHIERS="\"fluid_ng_module_files\": [$(for m in zcs-ng-admin zcs-ng-convert zcs-ng-front zcs-ng-office; do
  printf '{"src": "/essai/paquets/%s_0.0.1-essai_all.deb", "sha256": "%s"},' "$m" "$(deb_sha "$m")"; done | sed 's/,$//')]"
play office-configure 0 + configure -e fluid_ng_step=configure -e "{$DIST, $FICHIERS}"
conf_has "$(cat "$M/n")-configure" "OFFICE=distant"
has office-configure "module zcs-ng-office: installed"
dpkg-query -W -f='${db:Status-Abbrev}' zcs-ng-office 2>/dev/null | grep -q '^ii' && ok "zcs-ng-office posé" || bad "zcs-ng-office absent"
play office-statut 0 0 status -e fluid_ng_step=status -e "{$DIST, $FICHIERS}"
grep -q "inventory would write" "$OUT/office-statut.log" && bad "office-statut : un écart signalé" || ok "office-statut : aucun écart"
play office-statut-sans 0 0 status -e fluid_ng_step=status
has office-statut-sans "inventory would write: fluid_ng_step=configure"

echo "--- le mot de passe"
n=$(grep -rlF -- "$MDP" "$OUT" | grep -c .)
[ "$n" = 0 ] && ok "mot de passe absent de toutes les sorties (-vvv et --diff compris)" || bad "mot de passe dans $n sortie(s)"

echo
[ $echec = 0 ] && echo "rôle : tout OK" || echo "rôle : des ÉCHEC"
exit $echec
