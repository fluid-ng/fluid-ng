#!/bin/bash
# Essai, sur la vraie MariaDB 11.4.13 (nos .deb zimbra-mariadb), des deux correctifs de zmresetmysqlpassword
# trouvés à la main sur une VM en MariaDB 11.4 :
#   A — lire les comptes en DEUX colonnes (SELECT User, Host) : en -N -B une tabulation DANS une valeur sort « \t »
#       littéral, mais le séparateur de COLONNES est une vraie tabulation ;
#   B — ne pas laisser fuir le mot de passe quand un SET PASSWORD échoue : le client 11.4 recopie la requête (avec
#       PASSWORD('<clair>')) sur STDERR à l'erreur, et seul un détournement de stderr la coupe (aucun drapeau ne le
#       fait ; prouvé à part). Témoin positif inclus : sans le détournement, le mot de passe fuit bien.
# .deb montés en /debs, extraits en /r. Lancer en root dans un conteneur noble (libaio + python3).
set -u
B=/r/opt/zimbra/common; export LD_LIBRARY_PATH=$B/lib
DATA=/data; SOCK=$DATA/m.sock; mkdir -p "$DATA"; chmod 777 "$DATA"
ok=0; ko=0
chk(){ if [ "$1" = ok ]; then echo "  CONFORME  $2"; ok=$((ok+1)); else echo "  ÉCART     $2"; ko=$((ko+1)); fi; }
dpkg-deb -x "$(ls /debs/zimbra-mariadb_*.deb | head -1)" /r       # le serveur/le client 11.4
dpkg-deb -x "$(ls /debs/zimbra-mariadb-lib_*.deb | head -1)" /r   # libmariadb
"$B"/share/mysql/scripts/mariadb-install-db --no-defaults --basedir="$B" --datadir="$DATA" \
    --auth-root-authentication-method=normal --skip-test-db >/tmp/i.log 2>&1 || { echo "init KO"; tail /tmp/i.log; exit 2; }
start(){ "$B"/sbin/mariadbd --no-defaults --basedir="$B" --datadir="$DATA" --socket="$SOCK" "$@" --user=root >/tmp/d.log 2>&1 &
         MP=$!; for _ in $(seq 1 40); do [ -S "$SOCK" ] && return 0; sleep 0.5; done; echo "mysqld KO"; tail /tmp/d.log; exit 2; }
stop(){ kill "$MP" 2>/dev/null; wait "$MP" 2>/dev/null; }   # SIGTERM = arrêt propre, indépendant du mot de passe root (qui change en cours d'essai)
m(){ "$B"/bin/mariadb --no-defaults -S "$SOCK" -u root "$@"; }
PW='Rr4kLmNo8pQ'; PWF=/tmp/.pw; ( umask 077; printf '%s' "$PW" > "$PWF" )

# --- cycle 1 : les comptes, créés en mode normal (comme l'installation). root* existent déjà (install-db). ---
start
m 2>/dev/null <<SQL
CREATE OR REPLACE USER 'zimbra'@'localhost' IDENTIFIED BY 'old1';
CREATE OR REPLACE USER 'zimbra'@'%' IDENTIFIED BY 'old1';
CREATE OR REPLACE USER 'sockonly'@'localhost' IDENTIFIED VIA unix_socket;
GRANT ALL ON *.* TO 'zimbra'@'localhost';
SQL
stop

# --- cycle 2 : la logique de reset CORRIGÉE, sous --skip-grant-tables ---
start --skip-grant-tables
db(){ m --protocol=socket "$@"; }
hostrows=$(db -N -B -Dmysql <<'EOF'
SELECT User, Host FROM mysql.user
 WHERE User IN ('zimbra', 'root') AND plugin IN ('', 'mysql_native_password');
EOF
)
echo "== A : lignes lues =="; printf '%s\n' "$hostrows" | sed 's/^/   /'
nz=$(printf '%s\n' "$hostrows" | grep -c '^zimbra'); hs=$(printf '%s\n' "$hostrows" | grep -c sockonly)
[ "$nz" = 2 ] && [ "$hs" = 0 ] && chk ok "A : SELECT User,Host lit les 2 comptes zimbra, filtre le compte unix_socket" || chk x "A : comptes lus nz=$nz sockonly=$hs"
bad=0; while IFS=$'\t' read -r u h; do [ -n "$u" ] && [ -z "$h" ] && bad=1; done <<< "$hostrows"
[ "$bad" = 0 ] && chk ok "A : chaque ligne se coupe en user ET host (pas de « \\t » littéral)" || chk x "A : une ligne ne se coupe pas (tabulation échappée)"

# L'écho est un comportement du client sur ERREUR, indépendant des droits : on le déclenche par une requête qui porte
# le mot de passe et échoue à coup sûr (table absente, ERROR 1146), stand-in fidèle d'un « SET PASSWORD … PASSWORD(…) »
# qui échouerait. On le fait AVANT le vrai SET PASSWORD : celui-ci fait FLUSH PRIVILEGES, qui rétablit le contrôle des
# droits et change le mot de passe de root — après quoi « -u root » sans mot de passe ne se reconnecte plus.
echo "== B : erreur forcée (requête portant le mot de passe, table absente) — fuite ? =="
printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW" | db -Dmysql >/tmp/fix.out 2>/dev/null
grep -qF -f "$PWF" /tmp/fix.out && chk x "B : FUITE malgré stderr coupé" || chk ok "B : stderr détourné -> le mot de passe ne fuit PAS sur erreur"
printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW" | db -Dmysql >/tmp/wit.out 2>&1
grep -qF -f "$PWF" /tmp/wit.out && chk ok "B : témoin — SANS détournement, le mot de passe FUIT (l'écho 11.4 existe)" || chk x "B : témoin ne fuit pas (l'essai n'exerce pas l'écho)"

echo "== --force (motif zmmyinit) : stderr coupé, l'erreur est passée, pas de fuite =="
{ printf "SELECT '%s' FROM mysql.no_such_table;\n" "$PW"; printf "SELECT 42 AS a_tourne;\n"; } | db --force -Dmysql >/tmp/force.out 2>/dev/null
f_leak=no; grep -qF -f "$PWF" /tmp/force.out && f_leak=yes
f_cont=no; grep -q 'a_tourne' /tmp/force.out && grep -q 42 /tmp/force.out && f_cont=yes
[ "$f_leak" = no ] && [ "$f_cont" = yes ] && chk ok "--force : la requête suivante tourne, stderr coupé, pas de fuite" || chk x "--force : fuite=$f_leak continue=$f_cont"

# Le vrai SET PASSWORD en dernier (FLUSH PRIVILEGES d'abord) : réussit pour tous les comptes lus, stderr détourné.
echo "== B : SET PASSWORD réel (après les tests d'écho) =="
if { printf 'FLUSH PRIVILEGES;\n'
     while IFS=$'\t' read -r u h; do [ -n "$u" ] || continue
       printf "SET PASSWORD FOR '%s'@'%s' = PASSWORD('%s');\n" "$u" "$h" "$PW"
     done <<< "$hostrows"
   } | db -Dmysql 2>/dev/null; then chk ok "B : SET PASSWORD de tous les comptes réussit (lecture 2 colonnes)"; else chk x "B : SET PASSWORD a échoué"; fi
stop

# --- cycle 3 : le nouveau mot de passe est bien en place ---
start
if "$B"/bin/mariadb --no-defaults -S "$SOCK" -u zimbra --password="$PW" -e "SELECT 1" >/dev/null 2>&1; then
  chk ok "B : zimbra entre avec le nouveau mot de passe (par le socket)"; else chk x "B : zimbra n'entre pas avec le nouveau mot de passe"; fi
stop; rm -f "$PWF"
echo; echo "VERDICT $ok CONFORME / $ko ÉCART"; [ "$ko" = 0 ]
