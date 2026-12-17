#!/bin/bash
# Essai du chemin DIRECT de migration MariaDB 10.1.25 -> 11.4.13 EN PLACE, en conteneur, avec les vrais
# paquets zimbra-mariadb. Il éprouve le chemin « direct d'abord » du runbook (migration DANS la fenêtre de
# l'upgrade de l'installeur) : un saut en place 10.1 -> 11.4, qui n'est pas la montée recommandée une majeure à
# la fois, mais que ce chemin assume sur une base arrêtée lentement.
#
# Déroulé, sur UN datadir :
#   1. Paquets 10.1.25 posés, mysql_install_db, démarrage, db.sql chargé, quelques lignes InnoDB d'essai, et
#      mysql_upgrade_info écrit à la version 10.1.25 (comme markMysqlUpgraded sur un serveur déjà en service).
#      Relevés AVANT : @@version, l'en-tête de version (fichier d'état du datadir), nombre et somme des lignes.
#   2. Arrêt LENT (innodb_fast_shutdown=0), vérifié propre au journal (« Shutdown completed », sans [ERROR]).
#   3. Paquets 11.4.13 posés PAR-DESSUS (comme install.sh pose la nouvelle MariaDB), PREMIER démarrage de la
#      11.4 sur le datadir 10.1 (conversion du journal de reprise).
#   4. mariadb-upgrade comme le fait zm-build 0006 (doMysqlUpgrade : --defaults-file=<fichier d'options root> -S
#      socket). Relevés APRÈS : @@version=11.4.13, mariadb_upgrade_info=11.4.13, nombre et somme des lignes.
#   5. SECOND mariadb-upgrade : doit dire « already upgraded » et ne rien refaire.
#
# Verdict FERMÉ : CONFORME seulement si CHAQUE contrôle a vu ce qu'il attend ; NON CONCLUANT si un cas n'a pas
# pu être exercé (pas de datadir 10.1, arrêt non propre) ; ÉCART si un défaut (la 11.4 ne démarre pas sur le
# datadir 10.1, mariadb-upgrade échoue, données perdues, second upgrade qui refait tout). ARRÊT sur pré-requis
# manquant. Exit 0 CONFORME, 1 ÉCART, 2 ARRÊT, 3 NON CONCLUANT.
#
#   bash essai-mdb-direct.sh <dossier .deb 10.1.25> <dossier .deb 11.4.13>
#
# EN ROOT, conteneur noble/jammy avec les dépendances système, --network none. db.sql : DBSQL=<chemin> (par
# défaut /srv/travail/essai-mdb-neuf/db.sql) ; sinon un db.sql représentatif intégré. Aucun secret : le mot de
# passe root d'essai est fixe et jetable, toujours par fichier d'options (jamais en argv). Journal /tmp/mdb-direct.txt,
# verdict /tmp/mdb-direct.fin.
set -u
PKG_1010=${1:?usage : essai-mdb-direct.sh <dossier .deb 10.1.25> <dossier .deb 11.4.13>}
PKG_114=${2:?usage : essai-mdb-direct.sh <dossier .deb 10.1.25> <dossier .deb 11.4.13>}
Z=/opt/zimbra; CN=$Z/common; MYCNF=$Z/my.cnf; DATA=$Z/db/data; SOCK=$Z/db/mysql.sock; PORT=7306
RPW='Essai-Root-7306'                 # mot de passe root d'essai, jetable, jamais en argv
DBSQL=${DBSQL:-/srv/travail/essai-mdb-neuf/db.sql}
R=/tmp/mdb-direct.txt; : > "$R"; FIN=/tmp/mdb-direct.fin; OUT=${OUT:-/e/out}
VERDICT=CONFORME
note() { echo "$*" | tee -a "$R"; }
ecart() { VERDICT=ÉCART; note "ÉCART : $*"; }
nonconcl() { [ "$VERDICT" = ÉCART ] || VERDICT=NON_CONCLUANT; note "NON CONCLUANT : $*"; }
# journaux : copiés dans $OUT (conteneur jetable) ; les 30 dernières lignes de chaque mariadbd/mysqld à
# chaque ARRÊT ou ÉCART, pour qu'on sache toujours POURQUOI, et pas « journal : » vide.
affiche_journaux() { local f; for f in "$Z/log/mariadbd.log" "$Z/log/mariadbd-114.log"; do [ -f "$f" ] && { note "   --- 30 dernières lignes de $(basename "$f") ---"; tail -n 30 "$f" | sed 's/^/     /' | tee -a "$R"; }; done; }
cp_journaux() { mkdir -p "$OUT" 2>/dev/null; local f; for f in "$Z/log"/*.log "$R" "$FIN"; do [ -f "$f" ] && cp -p "$f" "$OUT/" 2>/dev/null; done; }
mdb_stop() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o" 2>/dev/null
  { [ -n "${MYSADMIN:-}" ] && asz "'$MYSADMIN' --defaults-extra-file='$o' shutdown 2>/dev/null"; } \
    || { [ -n "${MYSADMIN:-}" ] && asz "'$MYSADMIN' --defaults-file='$MYCNF' -u root --password= shutdown 2>/dev/null"; } \
    || { pkill -u zimbra -f 'mariadbd|mysqld' 2>/dev/null; sleep 3; }; rm -f "$o"; }
fin() { [ "$VERDICT" = CONFORME ] || affiche_journaux; note "== VERDICT : $VERDICT =="; echo "$VERDICT" > "$FIN"; cp_journaux; }
stop() { note "ARRÊT : $*"; mdb_stop 2>/dev/null; affiche_journaux; echo "ARRÊT : $*" > "$FIN"; cp_journaux; exit 2; }
code_de() { case "$VERDICT" in CONFORME) return 0;; ÉCART) return 1;; NON_CONCLUANT) return 3;; *) return 1;; esac; }
[ "$(id -u)" = 0 ] || stop "à lancer en root dans le conteneur"

asz() { su zimbra -s /bin/bash -c "$1"; }
poser_debs() { local dir=$1 d n=0; for p in "$dir"/zimbra-mariadb-lib_*.deb "$dir"/zimbra-mariadb_*.deb; do
    d=$(ls $p 2>/dev/null | head -1); [ -n "$d" ] || continue; dpkg-deb -x "$d" / || stop "extraction de $(basename "$d")"; note "   posé $(basename "$d")"; n=$((n+1)); done
  [ "$n" -ge 2 ] || stop "paquets zimbra-mariadb(-lib) absents de $dir"; }
# Le serveur et les outils selon la version posée : 11.4 livre mariadbd/mariadb-upgrade/mariadb-admin ;
# 10.1 livre sbin/mysqld, bin/mysql_upgrade, bin/mysqladmin. On prend le premier présent dans cet ordre, et
# un ARRÊT nommé si aucun ne l'est. (dpkg-deb -x laisse les deux côte à côte après 11.4 ; l'ordre 11.4 d'abord
# fait prendre les binaires 11.4 une fois posés.)
premier_exe() { local c; for c in "$@"; do [ -x "$c" ] && { echo "$c"; return 0; }; done; return 1; }
resoudre() {
  MARIADBD=$(premier_exe "$CN/sbin/mariadbd" "$CN/bin/mariadbd" "$CN/sbin/mysqld" "$CN/bin/mysqld") || stop "ni mariadbd ni mysqld dans $CN (sbin/bin) après extraction"
  MYSQL=$(premier_exe "$CN/bin/mariadb" "$CN/bin/mysql") || stop "ni mariadb ni mysql (client) dans $CN/bin"
  MYSADMIN=$(premier_exe "$CN/bin/mariadb-admin" "$CN/bin/mysqladmin") || stop "ni mariadb-admin ni mysqladmin dans $CN/bin"
  UPG=$(premier_exe "$CN/bin/mariadb-upgrade" "$CN/bin/mysql_upgrade") || stop "ni mariadb-upgrade ni mysql_upgrade dans $CN/bin"
  UPGVER=$("$UPG" --version 2>/dev/null | sed -n 's/.*Distrib \([0-9][0-9A-Za-z.+~-]*\),.*/\1/p'); }
mdb_start() { asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd.log 2>&1 &"; }
sock_up() { for _ in $(seq 1 40); do [ -S "$SOCK" ] && asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e 'select 1' >/dev/null 2>&1" && return 0; [ -S "$SOCK" ] && root_pw 'select 1' >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
root_empty() { asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -N -B -e \"$1\" 2>&1"; }
root_pw() { local o; o=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n' "$RPW" "$SOCK" > "$o"; chown zimbra:zimbra "$o"; asz "'$MYSQL' --defaults-extra-file='$o' -N -B -e \"$1\" 2>&1"; local r=$?; rm -f "$o"; return $r; }

# --- utilisateur, répertoires, my.cnf minimal (sans sql_mode propre à une version : NO_AUTO_CREATE_USER
#     n'existe plus en 11.4 ; la compat du my.cnf est l'affaire du runbook, pas de cet essai) ---
getent passwd zimbra >/dev/null 2>&1 || useradd --system --home-dir "$Z" --shell /bin/bash zimbra
mkdir -p "$DATA" "$Z/log" "$Z/data/tmp" "$Z/db"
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
innodb_data_file_path = ibdata1:10M:autoextend
innodb_buffer_pool_size = 128M
innodb_use_native_aio = 0
[client]
socket        = $SOCK
port          = $PORT
EOF
chown -R zimbra:zimbra "$Z/db" "$Z/log" "$Z/data" "$MYCNF"
INFO="$DATA/mysql_upgrade_info"; INFO2="$DATA/mariadb_upgrade_info"

# =================== PHASE 1 : un vrai datadir 10.1.25 ===================================================
note "== PHASE 1 : datadir MariaDB 10.1.25 =="
poser_debs "$PKG_1010"; resoudre
note "   mariadbd : $("$MARIADBD" --version 2>/dev/null | head -1) ; mariadb-upgrade : ${UPGVER:-?}"
case "$UPGVER" in 10.1.*) : ;; *) stop "les paquets de $PKG_1010 ne sont pas une 10.1 (mariadb-upgrade dit « ${UPGVER:-?} »)";; esac
asz "'$CN/share/mysql/scripts/mysql_install_db' --basedir='$CN' --defaults-file='$MYCNF' >> $Z/log/install-1010.log 2>&1" \
  || stop "mysql_install_db 10.1.25 a échoué : $(tail -3 $Z/log/install-1010.log | tr '\n' ' ')"
mdb_start; sock_up || stop "la 10.1.25 n'a pas ouvert son socket ($(tail -3 $Z/log/mariadbd.log 2>/dev/null | tr '\n' ' '))"
note "   10.1.25 démarrée, @@version = $(root_empty 'select @@version')"
# db.sql (le vrai de la GA si présent) + SET PASSWORD root
if [ -f "$DBSQL" ]; then note "   db.sql : réel $DBSQL ($(wc -l < "$DBSQL" | tr -d ' ') lignes)"; install -o zimbra -g zimbra -m 0640 "$DBSQL" "$Z/db/db.sql"
else note "   db.sql : représentatif intégré"; printf "CREATE DATABASE IF NOT EXISTS zimbra;\nGRANT ALL ON *.* TO 'zimbra'@'localhost' IDENTIFIED BY 'zimbra';\nFLUSH PRIVILEGES;\n" > "$Z/db/db.sql"; chown zimbra:zimbra "$Z/db/db.sql"; fi
out=$(asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= < '$Z/db/db.sql' 2>&1"); echo "$out" | grep -qiE 'ERROR' && stop "chargement de db.sql refusé : $(echo "$out" | grep -iE 'ERROR' | head -1 | cut -c1-160)"
asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= --force 2>&1 <<SQL
SET PASSWORD FOR 'root'@'localhost' = PASSWORD('$RPW');
SQL" >/dev/null
# quelques lignes InnoDB d'essai + un db.version, pour prouver que les données traversent la migration
root_pw "CREATE DATABASE IF NOT EXISTS essai_mdb;
 CREATE TABLE essai_mdb.t (id INT PRIMARY KEY, v VARCHAR(64)) ENGINE=InnoDB;
 INSERT INTO essai_mdb.t VALUES (1,'alpha'),(2,'bravo'),(3,'charlie'),(4,'delta'),(5,'echo'),(6,'foxtrot'),(7,'golf'),(8,'hotel'),(9,'india'),(10,'juliet');" >/dev/null 2>&1 \
  || { ecart "impossible de créer les lignes d'essai InnoDB sur la 10.1 : $(root_pw 'select 1')"; }
AV_N=$(root_pw "SELECT COUNT(*) FROM essai_mdb.t"); AV_S=$(root_pw "SELECT IFNULL(SUM(CRC32(v)),0) FROM essai_mdb.t")
AV_VER=$(root_pw 'select @@version')   # root a un mot de passe depuis le SET PASSWORD : par fichier d'options
# mysql_upgrade_info à la version 10.1.25, comme sur un serveur déjà en service (markMysqlUpgraded)
asz "printf %s '$UPGVER' > '$INFO'"; note "   mysql_upgrade_info écrit : $(cat "$INFO" 2>/dev/null)"
note "   AVANT : @@version=$AV_VER ; en-tête d'état du datadir=$(cat "$INFO" 2>/dev/null) ; essai_mdb.t lignes=$AV_N somme=$AV_S"
[ "${AV_N:-0}" = 10 ] || nonconcl "les 10 lignes d'essai ne sont pas en place sur la 10.1 (COUNT=$AV_N) : migration non exerçable"

# --- arrêt LENT ---
note "== PHASE 2 : arrêt lent (innodb_fast_shutdown=0) =="
root_pw "SET GLOBAL innodb_fast_shutdown=0" >/dev/null 2>&1
fs=$(root_pw 'SELECT @@GLOBAL.innodb_fast_shutdown'); note "   innodb_fast_shutdown = ${fs:-?} (attendu 0)"
avant_arret=$(wc -l < "$Z/log/mariadbd.log" 2>/dev/null || echo 0)   # on ne juge les [ERROR] QUE sur les lignes d'APRÈS
mdb_stop; sleep 3
arret_propre=0
if root_pw 'select 1' >/dev/null 2>&1 || asz "'$MYSQL' --defaults-file='$MYCNF' -u root --password= -e 'select 1' >/dev/null 2>&1"; then
  nonconcl "la 10.1 répond encore après l'arrêt lent"
elif [ "${fs:-1}" != 0 ]; then
  nonconcl "innodb_fast_shutdown=${fs:-?}, pas 0 : arrêt lent non prouvé"
else
  apres=$(tail -n +"$((avant_arret + 1))" "$Z/log/mariadbd.log" 2>/dev/null)
  if ! printf '%s\n' "$apres" | grep -qiE 'Shutdown completed|Shutdown complete'; then
    nonconcl "pas de « Shutdown complete » après la demande d'arrêt (lignes d'arrêt : $(printf '%s' "$apres" | tr '\n' ' ' | cut -c1-200))"
  elif printf '%s\n' "$apres" | grep -qE '\[ERROR\]'; then
    nonconcl "[ERROR] APRÈS la demande d'arrêt : $(printf '%s\n' "$apres" | grep -E '\[ERROR\]' | tail -1 | cut -c1-140)"
  else
    arret_propre=1; note "   arrêt lent propre (fast_shutdown=0, « Shutdown complete », aucun [ERROR] après la demande d'arrêt)"
  fi
fi
# Si l'arrêt lent n'est PAS prouvé propre, on NE juge PAS le premier démarrage 11.4 (NON CONCLUANT, pas ÉCART).
if [ "${arret_propre:-0}" != 1 ]; then note "   arrêt lent non prouvé propre -> on ne juge pas la phase 3"; fin; code_de; exit $?; fi

# =================== PHASE 3 : premier démarrage de la 11.4 sur le datadir 10.1 ==========================
note "== PHASE 3 : paquets 11.4.13 par-dessus, premier démarrage sur le datadir 10.1 =="
poser_debs "$PKG_114"; resoudre
note "   mariadbd : $("$MARIADBD" --version 2>/dev/null | head -1) ; mariadb-upgrade : ${UPGVER:-?}"
case "$UPGVER" in 11.4.*) : ;; *) stop "les paquets de $PKG_114 ne sont pas une 11.4 (mariadb-upgrade dit « ${UPGVER:-?} »)";; esac
# Le journal est recréé PAR zimbra via le >> (le dossier $Z/log est à zimbra) ; le créer en root ici le
# rendrait non inscriptible par zimbra (nohup échouerait sans lancer mariadbd — c'était le défaut).
rm -f "$Z/log/mariadbd-114.log"
asz "nohup '$MARIADBD' --defaults-file='$MYCNF' >> $Z/log/mariadbd-114.log 2>&1 &"
if sock_up; then note "   11.4 DÉMARRÉE sur le datadir 10.1 ; @@version = $(root_pw 'select @@version')"
  grep -qiE 'Upgrading redo log|log sequence|InnoDB.*start' "$Z/log/mariadbd-114.log" && note "   (conversion du journal de reprise vue au journal)"
elif [ -s "$Z/log/mariadbd-114.log" ]; then
  # le journal montre un vrai échec de démarrage de la 11.4 sur le datadir 10.1 : c'est un ÉCART du chemin direct.
  ecart "la 11.4 NE DÉMARRE PAS sur le datadir 10.1 (arrêt lent prouvé propre) : le chemin direct ne tient pas — journal 11.4 ci-dessous"
  fin; code_de; exit $?
else
  # aucune ligne de journal : mariadbd n'a pas été lancé du tout -> défaut de l'essai, pas un échec de migration.
  stop "mariadbd 11.4 n'a laissé aucune ligne de journal : le serveur n'a pas été lancé (défaut de l'essai, pas un échec de la migration)"
fi

# =================== PHASE 4 : mariadb-upgrade (comme zm-build 0006) =====================================
note "== PHASE 4 : mariadb-upgrade =="
O1=$(mktemp); printf '[client]\nuser=root\npassword=%s\nsocket=%s\n[mysql_upgrade]\nuser=root\npassword=%s\n' "$RPW" "$SOCK" "$RPW" > "$O1"; chown zimbra:zimbra "$O1"
asz "'$UPG' --defaults-extra-file='$O1' -S '$SOCK' > $Z/log/upgrade1.log 2>&1"; rc=$?
note "   mariadb-upgrade rc=$rc ; fin : $(tail -n 2 "$Z/log/upgrade1.log" | tr '\n' ' ' | cut -c1-200)"
[ "$rc" = 0 ] || ecart "mariadb-upgrade a échoué (rc=$rc) : $(grep -iE 'error|fail' "$Z/log/upgrade1.log" | head -1 | cut -c1-160)"
AP_VER=$(root_pw 'select @@version'); AP_N=$(root_pw "SELECT COUNT(*) FROM essai_mdb.t"); AP_S=$(root_pw "SELECT IFNULL(SUM(CRC32(v)),0) FROM essai_mdb.t")
INFOVAL=$(cat "$INFO2" 2>/dev/null || cat "$INFO" 2>/dev/null)
note "   APRÈS : @@version=$AP_VER ; en-tête d'état du datadir=$INFOVAL ; essai_mdb.t lignes=$AP_N somme=$AP_S"
case "$AP_VER" in 11.4.*) note "   serveur en 11.4" ;; *) ecart "après migration, @@version=« $AP_VER », attendu 11.4.*" ;; esac
case "$INFOVAL" in 11.4.*) note "   en-tête d'état (mariadb_upgrade_info) = $INFOVAL" ;; *) ecart "mariadb_upgrade_info=« ${INFOVAL:-absent} », attendu 11.4.*" ;; esac
[ -f "$INFO2" ] || note "   NOTE : la 11.4 n'a pas écrit mariadb_upgrade_info (écrit $(ls "$DATA"/*upgrade_info 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '))"
if [ "${AP_N:-x}" = "${AV_N:-y}" ] && [ "${AP_S:-x}" = "${AV_S:-y}" ]; then note "   données préservées (lignes $AV_N->$AP_N, somme $AV_S->$AP_S)"
else ecart "données modifiées par la migration : lignes $AV_N->$AP_N, somme $AV_S->$AP_S"; fi

# =================== PHASE 5 : second mariadb-upgrade (« already upgraded ») =============================
note "== PHASE 5 : second mariadb-upgrade (ne doit rien refaire) =="
asz "'$UPG' --defaults-extra-file='$O1' -S '$SOCK' > $Z/log/upgrade2.log 2>&1"; rc2=$?
note "   second mariadb-upgrade rc=$rc2 ; $(tail -n 2 "$Z/log/upgrade2.log" | tr '\n' ' ' | cut -c1-200)"
if grep -qiE 'already upgraded|is already up to date|No upgrade required' "$Z/log/upgrade2.log"; then note "   « already upgraded » : le second passage ne refait rien"
elif [ "$rc2" = 0 ] && ! grep -qiE 'Running|Phase .*/.*:|Fixing|Upgrading' "$Z/log/upgrade2.log"; then note "   second passage silencieux (rien relancé), rc=0"
else ecart "le second mariadb-upgrade a refait des étapes au lieu de dire « already upgraded » : $(grep -iE 'Phase|Running|Fixing|Upgrading' "$Z/log/upgrade2.log" | head -1 | cut -c1-140)"; fi
rm -f "$O1"; mdb_stop

fin; code_de; exit $?
