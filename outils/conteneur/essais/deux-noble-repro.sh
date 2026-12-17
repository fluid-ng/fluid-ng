#!/bin/bash
# Preuve du mécanisme A (reproductibilité) : DEUX constructions noble du MÊME arbre, au MÊME numéro de
# GA, à des heures d'horloge DIFFÉRENTES, puis la comparaison des 16 paquets d'epoch de pkg-build.pl.
# À lancer sur la machine de construction.
#
# L'arbre passé en argument DOIT porter la branche repro-mecanisme-a (SOURCE_DATE_EPOCH exporté dans
# construire-zcs.sh + patch zm-pkg-tool 0002). Même source -> mêmes octets : tout ce qui ne diffère
# plus prouve que l'horloge ne fuit plus. Ce qui diffère encore (attendu) : les horodatages INTERNES
# des jar/war et les JSP précompilés (build ant amont), hors de ce prototype.
#
# Usage :  deux-noble-repro.sh <arbre fluid-ng (branche repro-mecanisme-a)> [numéro de GA, défaut 99]
# Place : une construction noble prend ~8 Go ; on récolte les .deb puis on efface l'arbre de build
# avant la seconde (podman unshare rm). Sortie : repro.cmp (comparaison), repro-r1.log / repro-r2.log.
set -u
ARBRE=$(cd "${1:?usage: deux-noble-repro.sh <arbre> [GA]}" && pwd)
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
[ "${free:-0}" -ge 9 ] || { echo "place : ${free:-?} G libres, 9 attendus" | tee repro.fin; exit 1; }

construire() {  # $1 = répertoire de sortie
  ZCSNG_MIROIR_GIT="${ZCSNG_MIROIR_GIT:-$BASE/miroir-git}" \
    bash "$ARBRE/outils/conteneur/construire-archives.sh" "$ARBRE" "$1" "$GA" noble
}

recolte() {  # $1 = répertoire de build, $2 = destination des .deb (aplatis)
  mkdir -p "$2"
  for tgz in "$1"/noble/BUILDS/*/zcs-*.tgz; do
    [ -e "$tgz" ] || continue
    tar -C "$2" --wildcards -xzf "$tgz" '*/packages/*.deb' 2>/dev/null
  done
  find "$2" -mindepth 2 -name '*.deb' -exec mv -f {} "$2/" \; 2>/dev/null
  find "$2" -mindepth 1 -type d -empty -delete 2>/dev/null
  # repli : si le tgz n'a rien donné, prendre les .deb là où le build les a laissés
  if [ "$(find "$2" -maxdepth 1 -name '*.deb' | wc -l)" -eq 0 ]; then
    find "$1" -name '*.deb' -exec cp -n {} "$2/" \; 2>/dev/null
  fi
}

menage() {  # efface l'arbre de build, root compris (rootless podman)
  podman unshare rm -rf "$1" 2>/dev/null || rm -rf "$1" 2>/dev/null
}

# Le vrai résultat d'une construction est dans <dir>/noble.fin : construire-archives.sh rend 0 même
# quand la série a échoué (sa boucle « continue » sur l'échec). On ne récolte JAMAIS une construction
# ratée — on comparerait des .deb d'un build à moitié fait — et on garde son arbre (donc son journal
# noble/noble-<GA>.log) pour l'investigation : pas de menage sur échec.
rc_reel() { cat "$1/noble.fin" 2>/dev/null || echo 1; }

: > repro.debut
echo "r1 début $(date -u +%FT%TZ)" | tee -a repro.debut
construire "$BASE/repro-r1" > repro-r1.log 2>&1
r1=$(rc_reel "$BASE/repro-r1")
echo "r1 rc=$r1 $(date -u +%FT%TZ)" | tee -a repro.debut
if [ "$r1" != 0 ]; then
  echo "r1 : construction en échec (noble.fin=$r1) — ni récolte ni comparaison ; arbre gardé." \
    | tee -a repro.debut repro.fin
  echo "ÉCHEC r1. Journal : $BASE/repro-r1/noble/noble-$GA.log et repro-r1.log."
  exit 1
fi
recolte "$BASE/repro-r1" "$BASE/deb-r1"
echo "r1 : $(find "$BASE/deb-r1" -maxdepth 1 -name '*.deb' | wc -l) .deb récoltés" | tee -a repro.debut
menage "$BASE/repro-r1"   # libère la place pour r2 ; on garde deb-r1

sleep 120   # heure de build nettement différente : si l'horloge fuyait, r1 et r2 différeraient
echo "r2 début $(date -u +%FT%TZ)" | tee -a repro.debut
construire "$BASE/repro-r2" > repro-r2.log 2>&1
r2=$(rc_reel "$BASE/repro-r2")
echo "r2 rc=$r2 $(date -u +%FT%TZ)" | tee -a repro.debut
if [ "$r2" != 0 ]; then
  echo "r2 : construction en échec (noble.fin=$r2) — pas de comparaison ; arbre gardé." \
    | tee -a repro.debut repro.fin
  echo "ÉCHEC r2. Journal : $BASE/repro-r2/noble/noble-$GA.log et repro-r2.log."
  exit 1
fi
recolte "$BASE/repro-r2" "$BASE/deb-r2"
echo "r2 : $(find "$BASE/deb-r2" -maxdepth 1 -name '*.deb' | wc -l) .deb récoltés" | tee -a repro.debut

echo "==== comparaison des 16 (r1 vs r2) ====" | tee repro.cmp
python3 -I "$CMP" "$BASE/deb-r1" "$BASE/deb-r2" $PKGS 2>&1 | tee -a repro.cmp

menage "$BASE/repro-r2"
echo "fin $(date -u +%FT%TZ)" | tee -a repro.debut
echo "FINI (r1 rc=$r1, r2 rc=$r2). Voir repro.cmp, repro-r1.log, repro-r2.log."
[ "$r1" -eq 0 ] && [ "$r2" -eq 0 ]
