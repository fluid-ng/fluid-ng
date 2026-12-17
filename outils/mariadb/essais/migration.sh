#!/bin/bash
# Essay of docs/migration-mariadb-11.4.md, without VM:
#   outils/mariadb/essais/migration.sh <travail> <paquets 10.1> [<paquets 11.4>]
# In a throwaway jammy container, as root, without network: Zimbra's 10.1.25 packages installed by dpkg, a test data
# directory (zm-db-conf's schema, eight mailboxes, accented text), our mysql.server, mysqladmin, mysql and zminiutil,
# then check, before, after, abandon and cleanup of outils/mariadb/migration-11.4.sh. Between before and after, the
# 11.4 packages by dpkg, then zmupgrade's startSql and doMysqlUpgrade, taken as they are from zm-build. Around them,
# the installer's check of the mark (fluid-ng-installer, extracted as it is): refused without a mark, passed with one,
# refused once the data directory has changed since, no longer asked for after the migration.
# <paquets 10.1>: zimbra-mariadb and zimbra-mariadb-lib 10.1.25, zimbra-base, zimbra-openssl-lib,
# zimbra-tcmalloc-lib (and libaio1 if the image lacks it). <paquets 11.4>: zimbra-mariadb and zimbra-mariadb-lib,
# with zimbra-openssl-lib of the same GA and libpcre2-posix3 if the image lacks them; without them, everything up to
# upgrade only. Trees, with our series applied (sources/<repo>/<version>):
# ZM_CORE_UTILS, ZM_BUILD, ZM_DB_CONF. INSTALLEUR: fluid-ng-installer (installeur/ of this repository by default).
# MOTEUR: container (macOS, by default when present) or podman. IMAGE: zcsng-build:jammy-amd64 by default.
set -uo pipefail
[ $# -ge 2 ] && [ $# -le 3 ] || { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); M=$(cd "$E/.." && pwd); R=$(cd "$M/../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
D10=$(cd "$2" && pwd) || exit 2
D11=${3:-}; [ -z "$D11" ] || D11=$(cd "$D11" && pwd) || exit 2
MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-zcsng-build:jammy-amd64}
INSTALLEUR=${INSTALLEUR:-$R/installeur/fluid-ng-installer}
for v in ZM_CORE_UTILS ZM_BUILD ZM_DB_CONF; do [ -d "${!v:-}" ] || { echo "$v : l'arbre manque"; exit 2; }; done
CU=$ZM_CORE_UTILS/src; [ -d "$CU/bin" ] || CU=$ZM_CORE_UTILS
U=$ZM_BUILD/rpmconf/Upgrade/zmupgrade.pm; S=$ZM_BUILD/rpmconf/Install/zmsetup.pl
DB=$ZM_DB_CONF/src/db/mysql; [ -d "$DB" ] || DB=$ZM_DB_CONF
grep -q '^sub markMysqlUpgraded' "$S" || { echo "zmsetup.pl sans le patch 0006 de zm-build : $S"; exit 2; }
T=$(mktemp -d "$W/migration.XXXX"); I=$T/in; mkdir -p "$I/mariadb" "$I/zm-core-utils/bin" "$I/zm-core-utils/libexec" \
  "$I/zm-db-conf" "$T/out" "$T/vide"
cp "$M"/mdb-commun.sh "$M"/migration-11.4.sh "$I/mariadb/"; cp "$E/migration-conteneur.sh" "$I/"
for f in mysql.server mysqladmin mysql zmshutil; do cp "$CU/bin/$f" "$I/zm-core-utils/bin/"; done
cp "$CU/libexec/zminiutil" "$I/zm-core-utils/libexec/"
cp "$DB/db.sql" "$DB/create_database.sql" "$I/zm-db-conf/"

# zmupgrade's startSql, isSqlRunning and doMysqlUpgrade, with zmsetup's runAsZimbra, as they are, around the
# localconfig of the container and zmsetup's log.
{
  cat <<'EOF'
use strict;
package main;
my %lc = map { chomp; split(/=/, $_, 2) } do { open(my $f, '<', '/opt/zimbra/conf/localconfig.essai') or die; <$f> };
our $logfile = "/w/out/zmsetup.log";
our $SU = "su - zimbra -c ";
sub getLocalConfig { return $lc{$_[0]}; }
sub detail { open(my $l, '>>', $logfile); print $l "$_[0]\n"; close $l; }
sub progress { print $_[0]; detail($_[0]); }
EOF
  awk '/^sub runAsZimbra \{/,/^}/' "$S"
  printf '\npackage zmupgrade;\nuse File::Temp qw(tempfile);\nmy $su = "su - zimbra -c";\n'
  awk '/^sub isSqlRunning/,/^}/' "$U"; awk '/^sub startSql/,/^}/' "$U"; awk '/^sub doMysqlUpgrade/,/^}/' "$U"
  cat <<'EOF'

package main;
exit(1) if (zmupgrade::startSql());
exit(zmupgrade::doMysqlUpgrade() ? 1 : 0);
EOF
} > "$I/zmupgrade.pl"
for s in runAsZimbra isSqlRunning startSql doMysqlUpgrade; do
  grep -q "^sub $s" "$I/zmupgrade.pl" || { echo "zm-build : sub $s introuvable"; exit 2; }
done

# The installer's functions that upgrade runs on MariaDB, extracted as they are: a one-line function, or the lines
# from its name to the first « } » at the start of a line.
FONCTIONS="say as_zimbra mysql_version mysql_data_dir mysql_info_file mysql_tables mysql_state archive_file"
FONCTIONS="$FONCTIONS upstream_version mariadb_target mariadb_major mark_value mariadb_mark_ok"
if [ -f "$INSTALLEUR" ] && grep -q '^mariadb_mark_ok() {' "$INSTALLEUR"; then
  awk -v want="$FONCTIONS" '
    BEGIN { n = split(want, w, " "); for (i = 1; i <= n; i++) ok[w[i]] = 1 }
    inside { print; if ($0 ~ /^}/) inside = 0; next }
    /^[A-Za-z_][A-Za-z0-9_]*\(\)[ \t]*\{/ {
      name = $0; sub(/\(\).*/, "", name)
      if (!(name in ok)) next
      found[name] = 1; print
      line = $0; sub(/[ \t]+#.*$/, "", line)
      if (line !~ /\}[ \t]*$/) inside = 1
    }
    END { for (k in ok) if (!(k in found)) { print "fonction introuvable : " k > "/dev/stderr"; bad = 1 }; exit bad }' \
    "$INSTALLEUR" > "$I/installeur-fonctions.sh" || exit 2
  echo "installeur : $(sha256sum "$INSTALLEUR" | cut -c1-16), $(grep -c '() *{' "$I/installeur-fonctions.sh") fonctions extraites"
else
  echo "installeur sans mariadb_mark_ok ($INSTALLEUR) : son contrôle est sauté"
fi
echo "mdb-commun.sh $(sha256sum "$M/mdb-commun.sh" | cut -c1-16), migration-11.4.sh $(sha256sum "$M/migration-11.4.sh" | cut -c1-16)"

if [ "$MOTEUR" = container ]; then
  container run --rm --arch amd64 --rosetta --network none -u root -c 4 -m 4G \
    --volume "$I:/w/in:ro" --volume "$D10:/w/d10:ro" --volume "${D11:-$T/vide}:/w/d11:ro" --volume "$T/out:/w/out" \
    "$IMAGE" bash /w/in/migration-conteneur.sh
else
  podman run --rm --user root --network none \
    --volume "$I:/w/in:ro" --volume "$D10:/w/d10:ro" --volume "${D11:-$T/vide}:/w/d11:ro" --volume "$T/out:/w/out" \
    "$IMAGE" bash /w/in/migration-conteneur.sh
fi
rc=$?
echo "journaux : $T/out"
exit $rc
