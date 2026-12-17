#!/bin/bash
# Proof of mechanism A (reproducibility): TWO noble builds of the SAME tree, at the SAME GA number,
# at DIFFERENT clock times, then the comparison of the 16 epoch packages of pkg-build.pl.
# To run on the build machine.
#
# The tree given as argument MUST carry the branch repro-mecanisme-a (SOURCE_DATE_EPOCH exported in
# construire-zcs.sh + patch zm-pkg-tool 0002). Same source -> same bytes: everything that no longer
# differs proves the clock no longer leaks. What still differs (expected): the INTERNAL timestamps
# of the jar/war and the precompiled JSPs (upstream ant build), outside this prototype.
#
# Usage:  deux-noble-repro.sh <fluid-ng tree (branch repro-mecanisme-a)> [GA number, default 99]
# Space: a noble build takes ~8 GB; the .deb are collected, then the build tree is removed
# before the second one (podman unshare rm). Output: repro.cmp (comparison), repro-r1.log / repro-r2.log.
set -u
ARBRE=$(cd "${1:?usage: deux-noble-repro.sh <tree> [GA]}" && pwd)
GA=${2:-99}
BASE=/srv/travail
CMP="$ARBRE/outils/conteneur/essais/comparer-deb.py"
PKGS="zimbra-common-core-jar zimbra-common-core-libs zimbra-common-mbox-conf \
zimbra-common-mbox-conf-attrs zimbra-common-mbox-conf-msgs zimbra-common-mbox-conf-rights \
zimbra-common-mbox-db zimbra-common-mbox-docs zimbra-common-mbox-native-lib \
zimbra-mbox-admin-console-war zimbra-mbox-conf zimbra-mbox-service zimbra-mbox-store-libs \
zimbra-mbox-war zimbra-mbox-webclient-war zimbra-timezone-data"

cd "$BASE"
free=$(df --output=avail -BG "$BASE" | tail -1 | tr -dc 0-9)
[ "${free:-0}" -ge 9 ] || { echo "space: ${free:-?} G free, 9 expected" | tee repro.fin; exit 1; }

construire() {  # $1 = output directory; the mirror under both names: the tree may be from before the renaming
  local m=${FLUIDNG_MIROIR_GIT:-${ZCSNG_MIROIR_GIT:-$BASE/miroir-git}}
  FLUIDNG_MIROIR_GIT=$m ZCSNG_MIROIR_GIT=$m \
    bash "$ARBRE/outils/conteneur/construire-archives.sh" "$ARBRE" "$1" "$GA" noble
}

recolte() {  # $1 = build directory, $2 = destination of the .deb (flattened)
  mkdir -p "$2"
  for tgz in "$1"/noble/BUILDS/*/zcs-*.tgz; do
    [ -e "$tgz" ] || continue
    tar -C "$2" --wildcards -xzf "$tgz" '*/packages/*.deb' 2>/dev/null
  done
  find "$2" -mindepth 2 -name '*.deb' -exec mv -f {} "$2/" \; 2>/dev/null
  find "$2" -mindepth 1 -type d -empty -delete 2>/dev/null
  # fallback: if the tgz gave nothing, take the .deb where the build left them
  if [ "$(find "$2" -maxdepth 1 -name '*.deb' | wc -l)" -eq 0 ]; then
    find "$1" -name '*.deb' -exec cp -n {} "$2/" \; 2>/dev/null
  fi
}

menage() {  # removes the build tree, root-owned files included (rootless podman)
  podman unshare rm -rf "$1" 2>/dev/null || rm -rf "$1" 2>/dev/null
}

# The real result of a build is in <dir>/noble.fin: construire-archives.sh returns 0 even
# when the series failed (its loop does "continue" on failure). A failed build is NEVER collected
# (we would compare the .deb of a half-done build), and its tree is kept (so its log
# noble/noble-<GA>.log) for investigation: no menage on failure.
rc_reel() { cat "$1/noble.fin" 2>/dev/null || echo 1; }

: > repro.debut
echo "r1 start $(date -u +%FT%TZ)" | tee -a repro.debut
construire "$BASE/repro-r1" > repro-r1.log 2>&1
r1=$(rc_reel "$BASE/repro-r1")
echo "r1 rc=$r1 $(date -u +%FT%TZ)" | tee -a repro.debut
if [ "$r1" != 0 ]; then
  echo "r1: build failed (noble.fin=$r1) — no collection and no comparison; tree kept." \
    | tee -a repro.debut repro.fin
  echo "FAIL r1. Log: $BASE/repro-r1/noble/noble-$GA.log and repro-r1.log."
  exit 1
fi
recolte "$BASE/repro-r1" "$BASE/deb-r1"
echo "r1: $(find "$BASE/deb-r1" -maxdepth 1 -name '*.deb' | wc -l) .deb collected" | tee -a repro.debut
menage "$BASE/repro-r1"   # frees the space for r2; deb-r1 is kept

sleep 120   # a clearly different build time: if the clock leaked, r1 and r2 would differ
echo "r2 start $(date -u +%FT%TZ)" | tee -a repro.debut
construire "$BASE/repro-r2" > repro-r2.log 2>&1
r2=$(rc_reel "$BASE/repro-r2")
echo "r2 rc=$r2 $(date -u +%FT%TZ)" | tee -a repro.debut
if [ "$r2" != 0 ]; then
  echo "r2: build failed (noble.fin=$r2) — no comparison; tree kept." \
    | tee -a repro.debut repro.fin
  echo "FAIL r2. Log: $BASE/repro-r2/noble/noble-$GA.log and repro-r2.log."
  exit 1
fi
recolte "$BASE/repro-r2" "$BASE/deb-r2"
echo "r2: $(find "$BASE/deb-r2" -maxdepth 1 -name '*.deb' | wc -l) .deb collected" | tee -a repro.debut

echo "==== comparison of the 16 (r1 vs r2) ====" | tee repro.cmp
python3 -I "$CMP" "$BASE/deb-r1" "$BASE/deb-r2" $PKGS 2>&1 | tee -a repro.cmp

menage "$BASE/repro-r2"
echo "end $(date -u +%FT%TZ)" | tee -a repro.debut
echo "DONE (r1 rc=$r1, r2 rc=$r2). See repro.cmp, repro-r1.log, repro-r2.log."
[ "$r1" -eq 0 ] && [ "$r2" -eq 0 ]
