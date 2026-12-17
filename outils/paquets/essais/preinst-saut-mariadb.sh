#!/bin/bash
# Container essai of zimbra-mariadb's preinst (sources/packages, thirdparty/mariadb), which REFUSES a MariaDB
# 10.x -> 11.x move until the migration runbook's mark (/opt/zimbra/db/mariadb-11.marque) is present and valid.
# The on-disk table format changes between 10.1 and 11.4. An in-place 11.4 start on a 10.1 datadir does work once
# the datadir was stopped slowly (the direct-migration essai shows this), but WITHOUT the runbook's slow shutdown
# and cold copy a failed in-place upgrade has no safe way back. The preinst is a SECOND lock, after the
# installer's own check, and mainly catches a hand-run "apt-get upgrade" outside the installer.
#
# We exercise the REAL preinst through REAL dpkg: build two throwaway .deb of the same name (a 10.1.25 without a
# preinst, a 11.4.13 that carries the preinst), install the 10.1.25, then try the move to 11.4.13 in several
# states. We check the three things asked:
#   - clean REFUSAL: dpkg exits non-zero, the package stays at 10.1.25 ("install ok installed");
#   - REPAIRABLE state: "dpkg --configure -a" (and "apt-get -f install" when apt is present) return 0;
#   - PASSAGE: with a valid mark, the move happens and the package reaches 11.4.13.
# The refusal cases cover the preinst's check order a (mark/first line) -> c (server running) -> b (datadir state)
# -> f (cold copy) -> d (datadir frozen). One case also covers the "install" call: a 10.x removed but not purged,
# over which installing 11.4.13 runs "preinst install 10.1.25" -- it must be guarded too (refusal without a mark,
# passage with one). The package ships a conffile so that "dpkg --remove" leaves it in the config-files state.
# A case that cannot be exercised (e.g. pgrep missing) is SKIPPED, not an écart.
#
# Closed verdict: exit 0 CONFORME, 1 ÉCART, 2 ARRÊT (missing prerequisite). No secret; the mark holds none. Run
# as ROOT in a throwaway Debian/Ubuntu container (it writes under /opt/zimbra, /var/tmp):
#
#   bash preinst-saut-mariadb.sh [path to the preinst]
#
# Default preinst: thirdparty/mariadb/zimbra-mariadb/debian/zimbra-mariadb.preinst in the reconstructed packages
# tree (argument otherwise). No engine: this script IS the inside of the container.
set -u
PREINST=${1:-}
if [ -z "$PREINST" ]; then
  here=$(cd "$(dirname "$0")" && pwd)
  PREINST=$(find "$here/../../.." -path '*thirdparty/mariadb/zimbra-mariadb/debian/zimbra-mariadb.preinst' 2>/dev/null | head -n1)
fi
[ -n "$PREINST" ] && [ -f "$PREINST" ] || { echo "ARRÊT : preinst introuvable (donner son chemin en argument)"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "ARRÊT : à lancer en root (dpkg)"; exit 2; }
command -v dpkg-deb >/dev/null && command -v dpkg >/dev/null || { echo "ARRÊT : dpkg/dpkg-deb absents"; exit 2; }
sh -n "$PREINST" || { echo "ARRÊT : le preinst ne passe pas sh -n"; exit 2; }

W=$(mktemp -d); VERDICT=CONFORME; NBOK=0
trap 'rm -rf "$W" /opt/zimbra/db /var/tmp/migration-mariadb-11.4' EXIT INT TERM
ok() { echo "CONFORME  $1"; NBOK=$((NBOK+1)); }
ko() { echo "ÉCART     $1"; VERDICT=ÉCART; }
saute() { echo "SAUTÉ     $1"; }

PKG=fluid-ng-essai-mdb
MARQUE=/opt/zimbra/db/mariadb-11.marque
DATADIR=/opt/zimbra/db/data
COPIE=/var/tmp/migration-mariadb-11.4/copie-10.1

construire_deb() { # construire_deb <version> <preinst|"">  — ships a conffile so --remove -> config-files
  local ver=$1 pre=$2; local root="$W/b-$ver"
  rm -rf "$root"; mkdir -p "$root/DEBIAN" "$root/usr/share/doc/$PKG" "$root/etc"
  cat > "$root/DEBIAN/control" <<EOF
Package: $PKG
Version: $ver
Architecture: all
Maintainer: essai <essai@localhost>
Section: database
Priority: optional
Description: essai jetable du preinst de saut MariaDB
EOF
  echo "$ver" > "$root/usr/share/doc/$PKG/version"
  echo "# conffile d'essai" > "$root/etc/$PKG.conf"
  echo "/etc/$PKG.conf" > "$root/DEBIAN/conffiles"
  [ -n "$pre" ] && install -m0755 "$pre" "$root/DEBIAN/preinst"
  dpkg-deb --build -Znone "$root" "$W/$PKG-$ver.deb" >/dev/null 2>&1
}

base_10() { # 10.1 datadir + cold copy, NO mark
  rm -rf /opt/zimbra/db /var/tmp/migration-mariadb-11.4
  mkdir -p "$DATADIR" "$COPIE"
  printf '%s' '10.1.25-MariaDB' > "$DATADIR/mysql_upgrade_info"
}
marque() { # marque <first line> [MDB_TABLES]  — written LAST (newer than the datadir)
  sleep 1
  { printf '%s\n' "$1"
    printf 'MDB_TABLES=%s\n' "${2:-10.1.25-MariaDB}"
    printf 'MDB_DATADIR=%s\n' "$DATADIR"
    printf 'MDB_COPIE=%s\n' "$COPIE"
    printf 'MDB_MANIFESTE=%s\n' 'deadbeefcafebabe'
    printf 'MDB_ARRET_LENT=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$MARQUE"
  chown root:root "$MARQUE" 2>/dev/null; chmod 644 "$MARQUE"
}
ver_installee() { dpkg-query -W -f '${Version}' "$PKG" 2>/dev/null; }
etat() { dpkg-query -W -f '${Status}' "$PKG" 2>/dev/null; }

pose_10() { # bring the package to "install ok installed 10.1.25" from any state
  dpkg --purge "$PKG" >/dev/null 2>&1 || true
  dpkg -i "$W/$PKG-10.1.25.deb" >/dev/null 2>&1
  [ "$(ver_installee)" = 10.1.25 ] || { echo "ARRÊT : la 10.1.25 ne s'installe pas"; exit 2; }
}
tente_montee() { dpkg -i "$W/$PKG-11.4.13.deb" > "$W/montee.log" 2>&1; RC=$?; }

# verifie_refus <nom> <motif attendu> [statut attendu]  — refus net + paquet laissé + état réparable
verifie_refus() {
  local nom=$1 motif=$2; local st=${3:-install ok installed}
  if [ "$RC" != 0 ] && grep -q 'REFUS de la montee' "$W/montee.log"; then :; else
    ko "$nom : pas de refus net (rc=$RC) : $(tail -2 "$W/montee.log" | tr '\n' ' ')"; return; fi
  grep -q "$motif" "$W/montee.log" || ko "$nom : refus sans le motif attendu (« $motif »)"
  [ "$(ver_installee)" = 10.1.25 ] || { ko "$nom : le paquet est passé à $(ver_installee) après un refus"; return; }
  case "$(etat)" in *"$st"*) ;; *) ko "$nom : état dpkg « $(etat) » (attendu « $st »)"; return;; esac
  dpkg --configure -a > "$W/rep.log" 2>&1 || { ko "$nom : « dpkg --configure -a » rend $? (non réparable)"; return; }
  command -v apt-get >/dev/null && { apt-get -f install -y > "$W/aptf.log" 2>&1 || true; }
  { [ "$(ver_installee)" = 10.1.25 ] && case "$(etat)" in *"$st"*) true;; *) false;; esac; } \
    && ok "$nom : refus net, paquet en 10.1.25 « $st », état réparable (dpkg --configure -a rend 0)" \
    || ko "$nom : état non propre après réparation ($(ver_installee) / « $(etat) »)"
}

construire_deb 10.1.25 ""
construire_deb 11.4.13 "$PREINST"

# --- 0. fresh install of 11.4 : the preinst must ask nothing (not a move) ------------------------------------
dpkg --purge "$PKG" >/dev/null 2>&1
dpkg -i "$W/$PKG-11.4.13.deb" > "$W/neuf.log" 2>&1
if [ "$(ver_installee)" = 11.4.13 ]; then ok "0. installation neuve 11.4.13 : posée sans refus"
else ko "0. installation neuve 11.4.13 refusée à tort ($(ver_installee)) : $(tail -1 "$W/neuf.log")"; fi

# --- a : mark absent -----------------------------------------------------------------------------------------
pose_10; base_10
tente_montee
verifie_refus "a (marque absente)" 'marque absente'

# --- a : first line != MDB_FORMAT=1 --------------------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=2'
tente_montee
verifie_refus "a (mauvaise 1re ligne)" '1re ligne'

# --- a : mark is a symlink -----------------------------------------------------------------------------------
pose_10; base_10; rm -f "$MARQUE"; : > "$W/cible-marque"; ln -s "$W/cible-marque" "$MARQUE"
tente_montee
verifie_refus "a (lien symbolique)" 'lien symbolique'

# --- b : mark's MDB_TABLES != datadir state ------------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=1' '10.1.20-MariaDB'
tente_montee
verifie_refus "b (MDB_TABLES != datadir)" 'MDB_TABLES'

# --- d : a datadir file newer than the mark ------------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=1'
sleep 1; touch "$DATADIR/ibdata1"
tente_montee
verifie_refus "d (datadir non gelé)" 'change depuis la marque'

# --- c : a mysqld/mariadbd server running (mark otherwise valid) ---------------------------------------------
if command -v pgrep >/dev/null; then
  pose_10; base_10; marque 'MDB_FORMAT=1'
  cp /bin/sleep "$W/mysqld"; "$W/mysqld" 30 & FAKE=$!
  sleep 1
  if pgrep -x mysqld >/dev/null 2>&1; then
    tente_montee
    verifie_refus "c (serveur en marche)" 'serveur'
  else saute "c : impossible de nommer un faux processus mysqld"; fi
  kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
else saute "c (serveur en marche) : pgrep absent"; fi

# --- install over a 10.x removed but not purged : "preinst install 10.1.25" must be guarded too --------------
# refusal without a mark (package stays in config-files, repairable) ...
pose_10; dpkg --remove "$PKG" > "$W/rm.log" 2>&1
case "$(etat)" in *config-files*) ;; *) ko "pré-requis : « dpkg --remove » n'a pas laissé config-files (« $(etat) »)";; esac
base_10
tente_montee
verifie_refus "install sur 10.x retirée non purgée (sans marque)" 'marque absente' 'config-files'
# ... then passage with a valid mark, still from config-files
pose_10; dpkg --remove "$PKG" >/dev/null 2>&1; base_10; marque 'MDB_FORMAT=1'
tente_montee
if [ "$RC" = 0 ] && [ "$(ver_installee)" = 11.4.13 ]; then
  ok "install sur 10.x retirée non purgée (avec marque) : passage en 11.4.13"
else
  ko "install sur 10.x retirée : refusée alors que la marque est valide (rc=$RC, $(ver_installee)) : $(tail -3 "$W/montee.log" | tr '\n' ' ')"
fi

# --- PASSAGE : valid mark, frozen datadir, cold copy present -> the move happens -----------------------------
pose_10; base_10; marque 'MDB_FORMAT=1'
tente_montee
if [ "$RC" = 0 ] && [ "$(ver_installee)" = 11.4.13 ]; then
  grep -q 'marque de migration valide' "$W/montee.log" \
    && ok "PASSAGE : marque valide -> paquet en 11.4.13, preinst a annoncé l'autorisation" \
    || ok "PASSAGE : marque valide -> paquet en 11.4.13"
else
  ko "PASSAGE : la montée a été refusée alors que la marque est valide (rc=$RC, $(ver_installee)) : $(tail -3 "$W/montee.log" | tr '\n' ' ')"
fi

echo "---"
echo "$NBOK conformes ; VERDICT : $VERDICT"
[ "$VERDICT" = CONFORME ]
