#!/bin/bash
# Essai de l'INITIALISATION d'une base MariaDB 11.4 par une installation NEUVE, en conteneur, avec le vrai
# paquet zimbra-mariadb 11.4. Il rejoue la séquence d'init de zmmyinit — pas le script complet (qui exige tout
# le runtime zimbra), mais ce qu'elle fait de la base :
#   mysql_install_db -> démarrage de mariadbd -> connexion root par mot de passe vide -> chargement de db.sql
#   (création de l'utilisateur zimbra) -> SET PASSWORD root -> séquence zmmypasswd (mot de passe zimbra) ->
#   connexion de type JDBC (TCP, mot de passe) en zimbra@127.0.0.1:7306.
#
# Depuis MariaDB 10.4, mysql_install_db authentifie root par socket (unix_socket) par défaut ; l'init se
# connecte en root par mot de passe vide, donc elle a besoin de la méthode « normal ». L'essai le montre par
# renversement, deux phases sur des datadir neufs, en utilisant l'utilisateur système « zimbra » :
#   TÉMOIN : mysql_install_db SANS --auth-root-authentication-method=normal -> la connexion root par mot de
#            passe est REFUSÉE (auth : ERROR 1698, ou 1045 « Access denied for user 'root'@'localhost' »).
#            Tout autre échec (socket, 2002, etc.) = ARRÊT, pas de faux vert.
#   NORMAL : mysql_install_db AVEC la méthode normal -> root par mot de passe vide se connecte, db.sql charge,
#            SET PASSWORD root (--force), séquence zmmypasswd pour zimbra, et zimbra@127.0.0.1:7306 par mot de
#            passe (TCP) se connecte.
#
# À lancer EN ROOT dans un conteneur noble/jammy ayant les dépendances système du paquet. Aucun secret : les
# mots de passe d'essai sont fixes et jetables, par fichier d'options / entrée standard.
#
#   bash essai-mdb-neuf.sh <dossier des .deb zimbra-mariadb 11.4>   (défaut : ./sorties/thirdparty_mariadb)
#
# db.sql : pose DBSQL=<chemin> pour charger le vrai (/opt/zimbra/db/db.sql, livré par zimbra-core) ; sinon un
# db.sql représentatif intégré crée zimbra@'%'/localhost/localhost.localdomain. Écrit /tmp/mdb-neuf.fin
# (verdict) et /tmp/mdb-neuf.txt (journal).
set -u
PKGS=${1:-./sorties/thirdparty_mariadb}
Z=/opt/zimbra
CN=$Z/common
MYCNF=$Z/my.cnf
DATA=$Z/db/data
SOCK=$Z/db/mysql.sock
PORT=7306
RPW='Essai-Root-7306'               # mot de passe root d'essai, jetable
ZPW='Essai-Zimbra-7306'             # mot de passe zimbra d'essai, jetable (ni l'un ni l'autre sur une ligne de commande)
R=/tmp/mdb-neuf.txt; : > "$R"
VERDICT=CONFORME
note() { echo "$*" | tee -a "$R"; }
ecart() { VERDICT=ÉCART; note "ÉCART : $*"; }
stop() { echo "ARRÊT : $*" | tee /tmp/mdb-neuf.fin >&2; mdb_stop 2>/dev/null; exit 2; }
[ "$(id -u)" = 0 ] || stop "à lancer en root dans le conteneur"

# --- paquet ---
for p in "$PKGS"/zimbra-mariadb-lib_*.deb "$PKGS"/zimbra-mariadb_*.deb; do
  d=$(ls $p 2>/dev/null | head -1); [ -n "$d" ] || stop "paquet absent : $p"
  dpkg-deb -x "$d" / || stop "extraction de $(basename "$d")"
  note "extrait $(basename "$d")"
done
[ -x "$CN/share/mysql/scripts/mysql_install_db" ] || stop "$CN/share/mysql/scripts/mysql_install_db absent du paquet"
MARIADBD=$CN/sbin/mariadbd; [ -x "$MARIADBD" ] || MARIADBD=$CN/bin/mariadbd
MYSQL=$CN/bin/mysql; [ -x "$MYSQL" ] || MYSQL=$CN/bin/mariadb
MYSADMIN=$CN/bin/mysqladmin; [ -x "$MYSADMIN" ] || MYSADMIN=$CN/bin/mariadb-admin
note "mariadbd : $MARIADBD ; client : $MYSQL ; version : $("$MARIADBD" --version 2>/dev/null | head -1)"

# --- utilisateur et répertoires, comme en production ---
getent passwd zimbra >/dev/null 2>&1 || useradd --system --home-dir "$Z" --shell /bin/bash zimbra
mkdir -p "$DATA" "$Z/log" "$Z/data/tmp" "$Z/db"
# [client] porte le socket ET le port : sans section [client], le client prend le socket compilé par défaut,
# pas celui du [mysqld] (c'est ce qui donnait un faux « refusé » 2002 au premier jet).
cat > "$MYCNF" <<EOF
[mysqld]
basedir       = $CN
datadir       = $DATA
socket        = $SOCK
port          = $PORT
user          = zimbra
bind-address  = 127.0.0.1
pid-file      = $Z/db/mysqld.pid
tmpdir        = $Z/data/tmp
[client]
socket        = $SOCK
port          = $PORT
EOF
chown -R zimbra:zimbra "$Z/db" "$Z/log" "$Z/data" "$MYCNF"

asz() { su zimbra -s /bin/bash -c "$1"; }                       # exécute en tant que zimbra, comme zmmyinit
mdb_start() { asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd.log 2>&1 &"; }
sock_up() { for _ in $(seq 1 30); do [ -S "$SOCK" ] && return 0; sleep 1; done; return 1; }
root_empty() { asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e \"$1\" 2>&1"; }   # root, mot de passe vide
# root avec le mot de passe RPW, par fichier d'options (jamais en argv)
root_pw() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o"; asz "'$MYSQL' --defaults-extra-file='$o' -e \"$1\" 2>&1"; local r=$?; rm -f "$o"; return $r; }
mdb_stop() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o" 2>/dev/null; asz "'$MYSADMIN' --defaults-extra-file='$o' shutdown 2>/dev/null" || asz "'$MYSADMIN' --defaults-file='$MYCNF' -u root --password= shutdown 2>/dev/null" || { pkill -u zimbra -f "[m]ariadbd" 2>/dev/null; sleep 2; }; rm -f "$o"; }
fresh() { mdb_stop 2>/dev/null; sleep 1; rm -rf "$DATA"/* "$SOCK"; chown -R zimbra:zimbra "$Z/db"; }

# =================== TÉMOIN : méthode socket, root par mot de passe doit être REFUSÉ (auth) ===============
note "== TÉMOIN (mysql_install_db méthode socket, défaut) =="
fresh
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' >> $Z/log/install-temoin.log 2>&1" || note "   (install_db témoin code non nul — relevé)"
mdb_start
sock_up || stop "témoin : mariadbd n'a pas ouvert son socket ($(tail -3 $Z/log/mariadbd.log 2>/dev/null | tr '\n' ' '))"
out=$(root_empty "show databases")
if [ -z "$out" ] || ! echo "$out" | grep -qiE 'ERROR'; then
  ecart "le témoin devrait refuser root par mot de passe (méthode socket), or la connexion a réussi"
elif echo "$out" | grep -qE 'ERROR 1698|ERROR 1045|Access denied for user .root.@.localhost.'; then
  note "   root par mot de passe vide : REFUSÉ (auth) comme attendu — $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-120)"
else
  stop "témoin non concluant : l'échec n'est pas un refus d'authentification (1698/1045) — $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-140)"
fi
mdb_stop

# =================== CORRIGÉ : méthode normal, tout le chemin neuf doit marcher ===========================
note "== CORRIGÉ (mysql_install_db --auth-root-authentication-method=normal) =="
fresh
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' --auth-root-authentication-method=normal >> $Z/log/install-corrige.log 2>&1" || stop "mysql_install_db --auth-root-authentication-method=normal a échoué : $(tail -3 $Z/log/install-corrige.log | tr '\n' ' ')"
mdb_start
sock_up || stop "corrigé : mariadbd n'a pas ouvert son socket"
out=$(root_empty "select 1")
echo "$out" | grep -qiE 'ERROR' && stop "root par mot de passe vide refusé après la méthode normal — $(echo "$out" | grep -E 'ERROR' | head -1)"
note "   root par mot de passe vide : CONNECTÉ"

# db.sql : le vrai si DBSQL est posé, sinon un représentatif qui crée zimbra comme la GA ('%', localhost,
# localhost.localdomain), avec un mot de passe initial que la séquence zmmypasswd changera ensuite.
if [ -n "${DBSQL:-}" ] && [ -f "$DBSQL" ]; then
  note "   db.sql : réel $DBSQL ($(wc -l < "$DBSQL" | tr -d ' ') lignes)"
  install -o zimbra -g zimbra -m 0640 "$DBSQL" "$Z/db/db.sql"
else
  note "   db.sql : représentatif intégré (zimbra@'%'/localhost/localhost.localdomain)"
  cat > "$Z/db/db.sql" <<EOF
CREATE DATABASE IF NOT EXISTS zimbra;
GRANT ALL ON *.* TO 'zimbra'@'%' IDENTIFIED BY 'zimbra';
GRANT ALL ON *.* TO 'zimbra'@'localhost' IDENTIFIED BY 'zimbra';
GRANT ALL ON *.* TO 'zimbra'@'localhost.localdomain' IDENTIFIED BY 'zimbra';
FLUSH PRIVILEGES;
EOF
  chown zimbra:zimbra "$Z/db/db.sql"
fi
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= < '$Z/db/db.sql' 2>&1")
echo "$out" | grep -qiE 'ERROR' && stop "chargement de db.sql refusé : $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-160)"
note "   db.sql chargé"

# SET PASSWORD root avec --force (formes d'hôte absentes tolérées), mot de passe sur l'entrée standard.
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= --force 2>&1 <<SQL
SET PASSWORD FOR 'root'@'localhost' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'127.0.0.1' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'::1' = PASSWORD('$RPW');
SET PASSWORD FOR 'root'@'localhost.localdomain' = PASSWORD('$RPW');
SQL")
root_pw "select 1" >/dev/null 2>&1 || stop "root ne se connecte pas avec son mot de passe après SET PASSWORD (--force) — $(echo "$out" | grep -E 'ERROR' | head -1)"
note "   SET PASSWORD root (--force) : root se connecte par mot de passe"

# Séquence de zmmypasswd pour zimbra, en root-par-mot-de-passe (mysql_as_root), mot de passe sur l'entrée standard.
out=$(root_pw "SET PASSWORD FOR 'zimbra' = PASSWORD('$ZPW'); SET PASSWORD FOR 'zimbra'@'localhost' = PASSWORD('$ZPW'); SET PASSWORD FOR 'zimbra'@'localhost.localdomain' = PASSWORD('$ZPW');")
echo "$out" | grep -qiE 'ERROR' && ecart "séquence zmmypasswd (SET PASSWORD zimbra) en échec — $(echo "$out" | grep -E 'ERROR' | head -1 | cut -c1-160)"
note "   SET PASSWORD zimbra passé"

# Connexion de type JDBC : TCP sur 127.0.0.1:7306, par MOT DE PASSE, en zimbra. Mot de passe par fichier d'options.
OPTS=$(mktemp); printf '[client]\nuser=zimbra\npassword=%s\nhost=127.0.0.1\nport=%s\nprotocol=tcp\n' "$ZPW" "$PORT" > "$OPTS"; chown zimbra:zimbra "$OPTS"
if asz "'$MYSQL' --defaults-extra-file='$OPTS' -e 'select current_user(), @@port' 2>/tmp/zim-conn.err"; then
  note "   zimbra@127.0.0.1:$PORT par mot de passe (TCP) : CONNECTÉ"
else
  ecart "zimbra@127.0.0.1:$PORT par mot de passe (TCP) REFUSÉ : $(tr -d '\n' < /tmp/zim-conn.err | tail -c 160)"
fi
rm -f "$OPTS"
mdb_stop

note "VERDICT $VERDICT $(date '+%F %T')"
echo "VERDICT $VERDICT" > /tmp/mdb-neuf.fin
echo "fin : /tmp/mdb-neuf.fin -> $(cat /tmp/mdb-neuf.fin)"
