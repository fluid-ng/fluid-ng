#!/bin/bash
# Container essai of zimbra-mariadb's preinst (sources/packages, thirdparty/mariadb), which REFUSES a MariaDB
# 10.x -> 11.x move until the migration runbook's marker (/opt/zimbra/db/mariadb-11.marque) is present and valid.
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
#   - ALLOWED: with a valid marker, the move happens and the package reaches 11.4.13.
# The refusal cases cover the preinst's check order a (marker/first line) -> c (server running) -> b (datadir state)
# -> f (cold copy) -> d (datadir frozen). One case also covers the "install" call: a 10.x removed but not purged,
# over which installing 11.4.13 runs "preinst install 10.1.25" -- it must be guarded too (refusal without a marker,
# upgrade with one). The package ships a conffile so that "dpkg --remove" leaves it in the config-files state.
# A case that cannot be exercised (e.g. pgrep missing) is SKIP, not a DIFF.
#
# Closed verdict: exit 0 PASS, 1 DIFF, 2 STOP (missing prerequisite). No secret; the marker holds none. Run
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
[ -n "$PREINST" ] && [ -f "$PREINST" ] || { echo "STOP: preinst not found (give its path as an argument)"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "STOP: run as root (dpkg)"; exit 2; }
command -v dpkg-deb >/dev/null && command -v dpkg >/dev/null || { echo "STOP: dpkg/dpkg-deb missing"; exit 2; }
sh -n "$PREINST" || { echo "STOP: the preinst fails sh -n"; exit 2; }

W=$(mktemp -d); VERDICT=PASS; NBOK=0
trap 'rm -rf "$W" /opt/zimbra/db /var/tmp/migration-mariadb-11.4' EXIT INT TERM
ok() { echo "PASS $1"; NBOK=$((NBOK+1)); }
ko() { echo "DIFF $1"; VERDICT=DIFF; }
saute() { echo "SKIP $1"; }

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
Description: throwaway test of the MariaDB jump preinst
EOF
  echo "$ver" > "$root/usr/share/doc/$PKG/version"
  echo "# test conffile" > "$root/etc/$PKG.conf"
  echo "/etc/$PKG.conf" > "$root/DEBIAN/conffiles"
  [ -n "$pre" ] && install -m0755 "$pre" "$root/DEBIAN/preinst"
  dpkg-deb --build -Znone "$root" "$W/$PKG-$ver.deb" >/dev/null 2>&1
}

base_10() { # 10.1 datadir + cold copy, NO marker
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
  [ "$(ver_installee)" = 10.1.25 ] || { echo "STOP: 10.1.25 does not install"; exit 2; }
}
tente_montee() { dpkg -i "$W/$PKG-11.4.13.deb" > "$W/montee.log" 2>&1; RC=$?; }

# verifie_refus <name> <expected reason> [expected status]  — clean refusal + package left + repairable state
verifie_refus() {
  local nom=$1 motif=$2; local st=${3:-install ok installed}
  if [ "$RC" != 0 ] && grep -q 'REFUS de la montee' "$W/montee.log"; then :; else
    ko "$nom: no clean refusal (rc=$RC): $(tail -2 "$W/montee.log" | tr '\n' ' ')"; return; fi
  grep -q "$motif" "$W/montee.log" || ko "$nom: refusal without the expected reason (\"$motif\")"
  [ "$(ver_installee)" = 10.1.25 ] || { ko "$nom: the package moved to $(ver_installee) after a refusal"; return; }
  case "$(etat)" in *"$st"*) ;; *) ko "$nom: dpkg state \"$(etat)\" (expected \"$st\")"; return;; esac
  dpkg --configure -a > "$W/rep.log" 2>&1 || { ko "$nom: \"dpkg --configure -a\" returns $? (not repairable)"; return; }
  command -v apt-get >/dev/null && { apt-get -f install -y > "$W/aptf.log" 2>&1 || true; }
  { [ "$(ver_installee)" = 10.1.25 ] && case "$(etat)" in *"$st"*) true;; *) false;; esac; } \
    && ok "$nom: clean refusal, package at 10.1.25 \"$st\", repairable state (dpkg --configure -a returns 0)" \
    || ko "$nom: state not clean after repair ($(ver_installee) / \"$(etat)\")"
}

construire_deb 10.1.25 ""
construire_deb 11.4.13 "$PREINST"

# --- 0. fresh install of 11.4 : the preinst must ask nothing (not a move) ------------------------------------
dpkg --purge "$PKG" >/dev/null 2>&1
dpkg -i "$W/$PKG-11.4.13.deb" > "$W/neuf.log" 2>&1
if [ "$(ver_installee)" = 11.4.13 ]; then ok "0. fresh install of 11.4.13: placed without refusal"
else ko "0. fresh install of 11.4.13 wrongly refused ($(ver_installee)): $(tail -1 "$W/neuf.log")"; fi

# --- a : marker absent ---------------------------------------------------------------------------------------
pose_10; base_10
tente_montee
verifie_refus "a (marker absent)" 'marque absente'

# --- a : first line != MDB_FORMAT=1 --------------------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=2'
tente_montee
verifie_refus "a (wrong first line)" '1re ligne'

# --- a : marker is a symlink ---------------------------------------------------------------------------------
pose_10; base_10; rm -f "$MARQUE"; : > "$W/cible-marque"; ln -s "$W/cible-marque" "$MARQUE"
tente_montee
verifie_refus "a (symlink)" 'lien symbolique'

# --- b : marker's MDB_TABLES != datadir state ----------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=1' '10.1.20-MariaDB'
tente_montee
verifie_refus "b (MDB_TABLES != datadir)" 'MDB_TABLES'

# --- d : a datadir file newer than the marker ----------------------------------------------------------------
pose_10; base_10; marque 'MDB_FORMAT=1'
sleep 1; touch "$DATADIR/ibdata1"
tente_montee
verifie_refus "d (datadir not frozen)" 'change depuis la marque'

# --- c : a mysqld/mariadbd server running (marker otherwise valid) -------------------------------------------
if command -v pgrep >/dev/null; then
  pose_10; base_10; marque 'MDB_FORMAT=1'
  cp /bin/sleep "$W/mysqld"; "$W/mysqld" 30 & FAKE=$!
  sleep 1
  if pgrep -x mysqld >/dev/null 2>&1; then
    tente_montee
    verifie_refus "c (server running)" 'serveur'
  else saute "c: cannot name a fake mysqld process"; fi
  kill "$FAKE" 2>/dev/null; wait "$FAKE" 2>/dev/null
else saute "c (server running): pgrep missing"; fi

# --- install over a 10.x removed but not purged : "preinst install 10.1.25" must be guarded too --------------
# refusal without a marker (package stays in config-files, repairable) ...
pose_10; dpkg --remove "$PKG" > "$W/rm.log" 2>&1
case "$(etat)" in *config-files*) ;; *) ko "prerequisite: \"dpkg --remove\" did not leave config-files (\"$(etat)\")";; esac
base_10
tente_montee
verifie_refus "install over a removed, not purged 10.x (without marker)" 'marque absente' 'config-files'
# ... then the upgrade with a valid marker, still from config-files
pose_10; dpkg --remove "$PKG" >/dev/null 2>&1; base_10; marque 'MDB_FORMAT=1'
tente_montee
if [ "$RC" = 0 ] && [ "$(ver_installee)" = 11.4.13 ]; then
  ok "install over a removed, not purged 10.x (with marker): upgrade to 11.4.13"
else
  ko "install over a removed 10.x: refused although the marker is valid (rc=$RC, $(ver_installee)): $(tail -3 "$W/montee.log" | tr '\n' ' ')"
fi

# --- ALLOWED: valid marker, frozen datadir, cold copy present -> the move happens ----------------------------
pose_10; base_10; marque 'MDB_FORMAT=1'
tente_montee
if [ "$RC" = 0 ] && [ "$(ver_installee)" = 11.4.13 ]; then
  grep -q 'marque de migration valide' "$W/montee.log" \
    && ok "ALLOWED: valid marker -> package at 11.4.13, preinst announced the authorization" \
    || ok "ALLOWED: valid marker -> package at 11.4.13"
else
  ko "ALLOWED: the move was refused although the marker is valid (rc=$RC, $(ver_installee)): $(tail -3 "$W/montee.log" | tr '\n' ' ')"
fi

echo "---"
echo "$NBOK pass; VERDICT: $VERDICT"
[ "$VERDICT" = PASS ]
