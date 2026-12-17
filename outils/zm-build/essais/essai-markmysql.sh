#!/bin/sh
# Essai de markMysqlUpgraded (zm-build 0016, rpmconf/Install/zmsetup.pl) : la sous-routine écrit le fichier
# d'état du datadir au BON nom selon la majeure du serveur — mariadb_upgrade_info sur MariaDB 11, mysql_upgrade_info
# sur 10.x — et considère le datadir DÉJÀ marqué quand l'UN OU l'AUTRE nom est présent (comme l'installeur les lit).
# Ainsi une installation neuve en 11.4 n'écrit plus mysql_upgrade_info (que mariadb-upgrade 11.4 ignore et efface),
# donc la GA suivante ne relance pas un mariadb-upgrade complet pour rien.
#
# On EXTRAIT la vraie sous-routine du zmsetup.pl patché (argument, défaut /opt/zimbra/libexec/zmsetup.pl) et on lui
# donne des bouchons (getLocalConfig -> datadir d'essai ; detail -> trace ; runAsZimbra -> system) plus un FAUX
# /opt/zimbra/common/bin/mysql_upgrade qui imprime la version lue dans /tmp/faux-version. Aucun vrai MariaDB requis.
# À lancer EN ROOT dans un conteneur jetable (il remplace /opt/zimbra/common/bin/mysql_upgrade et le restaure).
# Verdict fermé : CONFORME si chaque cas écrit/omet ce qu'il faut, ÉCART sinon, ARRÊT si le patch 0016 manque.
#
#   sh essai-markmysql.sh [chemin/zmsetup.pl]
set -u
ZMSETUP=${1:-/opt/zimbra/libexec/zmsetup.pl}
[ -f "$ZMSETUP" ] || { echo "ARRÊT : zmsetup.pl introuvable ($ZMSETUP)"; exit 2; }
grep -q 'sub markMysqlUpgraded' "$ZMSETUP" || { echo "ARRÊT : markMysqlUpgraded absent de $ZMSETUP"; exit 2; }
grep -q 'mariadb_upgrade_info' "$ZMSETUP" || { echo "ARRÊT : $ZMSETUP ne porte pas le patch 0016 (mariadb_upgrade_info absent)"; exit 2; }
command -v perl >/dev/null || { echo "ARRÊT : perl absent"; exit 2; }
W=$(mktemp -d); VERDICT=CONFORME
ko() { echo "ÉCART : $*"; VERDICT=ÉCART; }

FU=/opt/zimbra/common/bin/mysql_upgrade
mkdir -p "$(dirname "$FU")"
[ -e "$FU" ] && cp -p "$FU" "$W/reel" 2>/dev/null
restaure() { if [ -e "$W/reel" ]; then cp -p "$W/reel" "$FU"; else rm -f "$FU"; fi; rm -rf "$W" /tmp/faux-version; }
trap restaure EXIT INT TERM
cat > "$FU" <<'EOF'
#!/bin/sh
[ "$1" = --version ] && echo "mysql_upgrade Ver 1.0 Distrib $(cat /tmp/faux-version 2>/dev/null), for Linux on x86_64"
EOF
chmod +x "$FU"

# harness.pl : bouchons + la VRAIE sous-routine extraite + un appel. Le datadir est $ARGV[0].
{ printf '%s\n' 'use strict; use warnings;' \
    'our $DATADIR = $ARGV[0];' \
    'sub getLocalConfig { my $k = shift; return ($k eq "mysql_data_directory") ? $DATADIR : ""; }' \
    'sub detail { print "  detail: @_\n"; }' \
    'sub runAsZimbra { my $c = shift; return system("/bin/sh","-c",$c); }'
  sed -n '/^sub markMysqlUpgraded/,/^}/p' "$ZMSETUP"
  printf '%s\n' 'markMysqlUpgraded();'
} > "$W/harness.pl"
perl -c "$W/harness.pl" >/dev/null 2>&1 || { echo "ARRÊT : la sous-routine extraite ne compile pas"; exit 2; }

# cas 1 : datadir neuf, serveur 11.4 -> mariadb_upgrade_info (et PAS mysql_upgrade_info)
D="$W/d1"; mkdir -p "$D"; printf '%s' '11.4.13-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l1" 2>&1
{ [ -f "$D/mariadb_upgrade_info" ] && [ "$(cat "$D/mariadb_upgrade_info")" = '11.4.13-MariaDB' ]; } || ko "cas 1 : mariadb_upgrade_info manquant ou faux ($(cat "$D/mariadb_upgrade_info" 2>/dev/null))"
[ -f "$D/mysql_upgrade_info" ] && ko "cas 1 : mysql_upgrade_info écrit à tort sur une 11.4"
echo "cas 1 (11.4 neuf) : $(ls "$D" | tr '\n' ' ')"

# cas 2 : rejouer -> idempotent (rien ne change, pas d'autre nom créé)
cp "$D/mariadb_upgrade_info" "$W/av2"
perl "$W/harness.pl" "$D" >"$W/l2" 2>&1
cmp -s "$D/mariadb_upgrade_info" "$W/av2" || ko "cas 2 : mariadb_upgrade_info modifié au second passage"
[ -f "$D/mysql_upgrade_info" ] && ko "cas 2 : mysql_upgrade_info créé au second passage"
echo "cas 2 (rejeu 11.4) : inchangé"

# cas 3 : datadir neuf, serveur 10.1 -> mysql_upgrade_info (et PAS mariadb_upgrade_info)
D="$W/d3"; mkdir -p "$D"; printf '%s' '10.1.25-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l3" 2>&1
{ [ -f "$D/mysql_upgrade_info" ] && [ "$(cat "$D/mysql_upgrade_info")" = '10.1.25-MariaDB' ]; } || ko "cas 3 : mysql_upgrade_info manquant ou faux"
[ -f "$D/mariadb_upgrade_info" ] && ko "cas 3 : mariadb_upgrade_info écrit à tort sur une 10.x"
echo "cas 3 (10.1 neuf) : $(ls "$D" | tr '\n' ' ')"

# cas 4 : datadir DÉJÀ marqué mysql_upgrade_info (10.x hérité) + serveur 11.4 -> NE réécrit RIEN (lit les deux noms)
D="$W/d4"; mkdir -p "$D"; printf '%s' '10.1.25-MariaDB' > "$D/mysql_upgrade_info"; printf '%s' '11.4.13-MariaDB' > /tmp/faux-version
perl "$W/harness.pl" "$D" >"$W/l4" 2>&1
[ -f "$D/mariadb_upgrade_info" ] && ko "cas 4 : mariadb_upgrade_info créé alors que mysql_upgrade_info existait (doit lire les deux noms et ne rien faire)"
[ "$(cat "$D/mysql_upgrade_info")" = '10.1.25-MariaDB' ] || ko "cas 4 : mysql_upgrade_info modifié"
echo "cas 4 (déjà marqué, 11.4) : $(ls "$D" | tr '\n' ' ')"

echo "VERDICT : $VERDICT"
[ "$VERDICT" = CONFORME ]
