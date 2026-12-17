#!/bin/bash
# Essays of the copy of zcsplus's documents in fluid-ng-installer (docs/migration-zcsplus.md, 'The zcsplus documents'): briefcase_scan, briefcase_plan (prepare-upgrade), briefcase_copy and briefcase_clear (upgrade: the copy,
# then the erasing of what the volume holds the same), on zcsplus's route and off it, on small trees of a work
# directory, with the real rsync. The installer's functions are read from the script itself (all before its dispatch);
# $ZIMBRA, the owner, zmlocalconfig and the state's ZCSPLUS are moved into the work directory. Then mutants of the
# copy's command, of the scan, of the erasing, of the room and of the route's test, each of which must fail at least
# one check.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/briefcase-essai.sh
# Needs bash 4.4 or later, GNU coreutils and findutils, rsync. One line per check, « ok … » or « ÉCHEC … » (« SAUTÉ … »
# for the volume's owner without a second group of one's own), then « briefcase-essai : N ok, M ÉCHEC » ; code 0 only
# without ÉCHEC.
set -u
umask 022
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
command -v rsync > /dev/null || { echo "ÉCHEC rsync absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
O=$T/opt; S=$O/store; B=$O/store-briefcase; B2=$O/store-briefcase2; D=$T/passage; W=$T/w; J=$T/passage/documents-zcsplus.log
ME=$(id -un); MG=$(id -gn)
# a second group of one's own, for the volume's owner (empty: that check is SAUTÉ)
G2=$(id -Gn | tr ' ' '\n' | grep -vxF "$MG" | head -n 1)
cat > "$T/reglages.sh" <<EOF
ZIMBRA=$O; BRIEFCASE_PREFIX=$O/store-briefcase; LOG=$T/installeur.log; STATE=$T/etat
BRIEFCASE_OWNER=$ME; BRIEFCASE_GROUP=$MG
# zmlocalconfig -x -m nokey zimbra_store_directory: W/store-dir, empty when absent
as_zimbra() { case \$1 in *zimbra_store_directory*) cat "$W/store-dir" 2>/dev/null ;; *) return 1 ;; esac; }
# zcsplus's route: ZCSPLUS for prepare-upgrade, the state's ZCSPLUS for upgrade; a snippet sets ZCSPLUS= to leave it
ZCSPLUS=yes
state_get() { [ "\$1" = ZCSPLUS ] && echo "\$ZCSPLUS"; }
EOF

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 8; fi; }
F=$T/fonctions.sh
run() { # run <snippet>: the installer's functions (F), then the settings; output in $T/out: what was said, then
        # « rc=… », then « == » and the CHECKS
  ( . "$F"; . "$T/reglages.sh"; CHECKS=(); set +e; eval "$1"; echo "rc=$?"; echo "=="; printf '%s\n' "${CHECKS[@]}" ) > "$T/out" 2>&1
}
has() { grep -qxF -- "$1" "$T/out"; }
hasnt() { ! grep -qF -- "$1" "$T/out"; }
same() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
# the state of a tree: every entry, its type, mode, mtime and, for a file, its sum
tree() { ( cd "$1" && find . -printf '%y %m %TY-%Tm-%Td_%TT %p\n' | LC_ALL=C sort && find . -type f -exec sha256sum {} + | LC_ALL=C sort -k2 ); }
# the files of a tree saved by tree, in another directory, with the same bytes
holds() { ( cd "$2" && grep -E '^[0-9a-f]{64}  ' "$1" | sha256sum --quiet -c - ) > /dev/null 2>&1; }
export -f tree holds
OLD='2025-09-28 14:19:57'
world() { # world: a volume S with mailboxes 2 and 5, zcsplus's B with mailboxes 5 and 6
  rm -rf "$O" "$D" "$W" "$T/ailleurs" "$T/vrai-store" "$T/vrai-b"
  mkdir -p "$S/0/5/msg/84" "$S/0/2/msg/0" "$B/0/5/msg/84" "$B/0/6/msg/3" "$D" "$W"
  printf '%s\n' "$S" > "$W/store-dir"
  echo "un message" > "$S/0/2/msg/0/286-207.msg"
  echo "un autre" > "$S/0/5/msg/84/345800-452000.msg"
  head -c 70000 /dev/zero | tr '\0' a > "$B/0/5/msg/84/345903-452165.msg"
  echo "document 345885" > "$B/0/5/msg/84/345885-452138.msg"
  echo "document 15769" > "$B/0/6/msg/3/15769-14599.msg"
  # 345885 is already in S, the same bytes, another date (a copy made by hand, earlier)
  cp "$B/0/5/msg/84/345885-452138.msg" "$S/0/5/msg/84/345885-452138.msg"
  touch -d '2026-11-25 23:00:00' "$S/0/5/msg/84/345885-452138.msg"
  chmod 640 "$S"/0/*/msg/*/*.msg "$B/0/5/msg/84/345885-452138.msg"; chmod 644 "$B/0/5/msg/84/345903-452165.msg" "$B/0/6/msg/3/15769-14599.msg"
  find "$S" -type d -exec chmod 750 {} +; chmod 755 "$S"
  find "$B" -type d -exec chmod 755 {} +
  find "$S" "$B" -type d -exec touch -d "$OLD" {} +
  touch -d '2026-11-05 13:50:03' "$B" "$B/0" "$B/0/5" "$B/0/5/msg" "$B/0/5/msg/84"
}
world2() { # world, and store-briefcase2 for store2: one file, 1 MB rounded up
  world; mkdir -p "$O/store2/0/7/msg/1" "$B2/0/7/msg/1"; echo "d7" > "$B2/0/7/msg/1/9-9.msg"
}
DOC="(docs/migration-zcsplus.md, 'The zcsplus documents')"
LEFT="zcsplus documents: $B remains, 3 file(s); off the zcsplus route, upgrade does not touch it: to be erased by hand, once the documents are opened $DOC"

# 1. Nothing of zcsplus: nothing said, nothing done.
world; rm -rf "$B"
run 'briefcase_plan'
check "sans store-briefcase : plan muet, code 0" bash -c 'grep -qx rc=0 "$1/out" && [ "$(sed -n "/^rc=/q;p" "$1/out")" = "" ]' _ "$T"
run 'briefcase_copy "$D"'
check "sans store-briefcase : copie muette, code 0, aucun contrôle" same "$T/out" $'rc=0\n=='

# 1b. Off zcsplus's route: said, never copied, erased nor refused, whatever is there (here, a file of the volume that
#     differs, and a file of the prefix).
world; echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"; echo x > "$O/store-briefcase.tgz"
tree "$S" > "$W/s-avant"; tree "$B" > "$W/b-avant"
run 'ZCSPLUS=; briefcase_plan'
check "hors route : plan, la ligne" has "$LEFT"
check "hors route : plan, le fichier du préfixe dit" has "zcsplus documents: $O/store-briefcase.tgz is not a directory: left as it is"
check "hors route : plan, code 0 malgré le fichier différent" bash -c 'grep -qx rc=0 "$1/out" && ! grep -q "different" "$1/out"' _ "$T"
run 'ZCSPLUS=; briefcase_copy "$D"'
check "hors route : copie, code 0, rien dit avant le bilan" bash -c '[ "$(sed -n "/^rc=/q;p" "$1/out")" = "" ] && grep -qx rc=0 "$1/out"' _ "$T"
check "hors route : copie, la ligne au bilan" bash -c 'sed -n "/^==\$/,\$p" "$1/out" | grep -qxF "$2"' _ "$T" "$LEFT"
check "hors route : rien copié ni effacé, pas de journal" \
  bash -c 'diff "$1/s-avant" <(tree "$2") >/dev/null && diff "$1/b-avant" <(tree "$3") >/dev/null && [ ! -e "$4" ]' _ "$W" "$S" "$B" "$J"

# 2. The nominal case: two files to copy (one in a mailbox the volume does not have), one already there, the same;
#    then all three erased from store-briefcase, and store-briefcase itself.
world
tree "$B" > "$W/b-avant"; tree "$S" > "$W/s-avant"
i345885=$(stat -c %i "$S/0/5/msg/84/345885-452138.msg")
run 'briefcase_plan'
check "plan : la ligne, les comptes" has "zcsplus documents: $B for $S: 3 file(s), 2 to copy (1 MB), 1 already there, identical, 3 director(ies) to create; upgrade copies them without overwriting anything, then erases from $B what the volume holds identically, and $B itself once empty"
check "plan : code 0" has rc=0
check "plan : rien changé" bash -c 'diff "$1/b-avant" <(tree "$2") >/dev/null && diff "$1/s-avant" <(tree "$3") >/dev/null' _ "$W" "$B" "$S"
run 'briefcase_copy "$D"'
check "copie : code 0" has rc=0
check "copie : dite" has "zcsplus documents: 2 file(s) of $B copied into $S, log $J"
check "copie : le contrôle du bilan" has "zcsplus documents: the 3 file(s) of $B are in $S (2 copied by this pass); 3 erased from $B, then itself; log $J"
check "copie : le volume a les octets de store-briefcase d'avant" holds "$W/b-avant" "$S"
check "copie : store-briefcase effacé" bash -c '[ ! -e "$1" ] && [ ! -L "$1" ]' _ "$B"
check "copie : fichiers neufs en 640 (644 moins l'umask 027)" bash -c '[ "$(stat -c %a "$1/0/5/msg/84/345903-452165.msg" "$1/0/6/msg/3/15769-14599.msg" | sort -u)" = 640 ]' _ "$S"
check "copie : répertoires neufs en 750 (755 moins 027)" bash -c '[ "$(stat -c %a "$1/0/6" "$1/0/6/msg" "$1/0/6/msg/3" | sort -u)" = 750 ]' _ "$S"
check "copie : 345885, déjà là, pas récrit (même inode, même date)" \
  bash -c '[ "$(stat -c "%i %y" "$1")" = "$2 2026-11-25 23:00:00.000000000 $(date -d "2026-11-25 23:00:00" +%z)" ]' _ "$S/0/5/msg/84/345885-452138.msg" "$i345885"
check "copie : modes des répertoires du volume inchangés (755 en haut, 750 dessous)" \
  bash -c '[ "$(stat -c %a "$1")" = 755 ] && [ "$(stat -c %a "$1/0" "$1/0/5" "$1/0/5/msg" "$1/0/5/msg/84" "$1/0/2/msg/0" | sort -u)" = 750 ]' _ "$S"
check "copie : dates des répertoires du volume inchangées, hors ceux qui ont reçu un fichier ou un répertoire" \
  bash -c 'for x in "" /0/5 /0/5/msg /0/2 /0/2/msg /0/2/msg/0; do [ "$(stat -c %y "$1$x" | cut -c1-19)" = "$2" ] || exit 1; done' _ "$S" "$OLD"
check "copie : le journal a les lignes de rsync (2 fichiers, 3 répertoires créés), rien de rsync pour 345885" \
  bash -c 'grep -c "^>f+++++++++ " "$1" | grep -qx 2 && grep -c "^cd+++++++++ " "$1" | grep -qx 3 && ! grep -E "^[^e].*345885" "$1"' _ "$J"
check "copie : aucune ligne de rsync qui touche un répertoire existant" bash -c '! grep -E "^\.d" "$1"' _ "$J"
check "copie : le journal dit les 3 effacés, aucun gardé" bash -c 'grep -c "^erased " "$1" | grep -qx 3 && ! grep -q "^kept " "$1"' _ "$J"
cp "$J" "$W/journal-1"; tree "$S" > "$W/s-apres"
run 'briefcase_copy "$D"'
check "reprise après l'effacement : muette, code 0, rien touché" \
  bash -c '[ "$(cat "$1/out")" = "$(printf "rc=0\n==")" ] && cmp -s "$2/journal-1" "$3" && diff "$2/s-apres" <(tree "$4") >/dev/null' _ "$T" "$W" "$J" "$S"

# 2b. An rsync that says it copied and did not: the reading after the copy stops upgrade, nothing erased.
world; tree "$B" > "$W/b-avant"
run 'rsync() { return 0; }; briefcase_copy "$D"'
check "rsync muet : upgrade s'arrête, dit par la relecture" has "ERROR: zcsplus documents: after the copy, 2 file(s) of $B still missing from $S, 0 different, see $J"
check "rsync muet : aucun contrôle de bilan" hasnt "are in $S"
check "rsync muet : store-briefcase intact" bash -c 'diff "$1/b-avant" <(tree "$2") >/dev/null' _ "$W" "$B"

# 2c. A resumption after an erasing cut short: the files are in the volume, one is already erased from store-briefcase.
world
cp -a "$B/0/5/msg/84/345903-452165.msg" "$S/0/5/msg/84/"; mkdir -p "$S/0/6/msg/3"; cp -a "$B/0/6/msg/3/15769-14599.msg" "$S/0/6/msg/3/"
rm -f "$B/0/5/msg/84/345885-452138.msg"
run 'briefcase_copy "$D"'
check "effacement repris : code 0, rien copié, le reste effacé" has "zcsplus documents: the 2 file(s) of $B are in $S (0 copied by this pass); 2 erased from $B, then itself; log $J"
check "effacement repris : store-briefcase effacé, rsync pas lancé" bash -c '[ ! -e "$1" ] && ! grep -q " rsync " "$2"' _ "$B" "$J"

# 2d. A file of store-briefcase that is the volume's own (a hard link): copied as there, never erased; the rest is,
#     and store-briefcase stays, with an ALERT.
world
rm -f "$B/0/5/msg/84/345885-452138.msg"; ln "$S/0/5/msg/84/345885-452138.msg" "$B/0/5/msg/84/345885-452138.msg"
run 'briefcase_copy "$D"'
check "lien dur : code 0" has rc=0
check "lien dur : l'ALERT" has "ALERT zcsplus documents: $B remains, 1 file(s) kept (the volume's own file, or not erased), see $J $DOC"
check "lien dur : le bilan" has "zcsplus documents: the 3 file(s) of $B are in $S (2 copied by this pass); 2 erased from $B, 1 kept: $B remains (ALERT above)"
check "lien dur : gardé des deux côtés, le reste de store-briefcase parti" \
  bash -c '[ "$1/0/5/msg/84/345885-452138.msg" -ef "$2/0/5/msg/84/345885-452138.msg" ] && [ "$(find "$1" | wc -l)" = 6 ] && [ ! -e "$1/0/6" ]' _ "$B" "$S"

# 2e. briefcase_clear alone, on what upgrade never hands it: a file that differs, a file absent from the volume, a
#     hard link; only the file there with the same bytes goes.
world
echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"
echo "lien" > "$S/0/5/msg/84/286-207.msg"; ln "$S/0/5/msg/84/286-207.msg" "$B/0/5/msg/84/286-207.msg"
tree "$S" > "$W/s-avant"
run 'briefcase_clear "$B" "$S" "$D/j"; echo "$BRIEFCASE_GONE $BRIEFCASE_KEPT"'
check "effacement seul : 1 effacé (345885), 3 gardés" bash -c 'grep -qx "1 3" "$1/out" && [ ! -e "$2/0/5/msg/84/345885-452138.msg" ] && [ -f "$2/0/5/msg/84/345903-452165.msg" ] && [ -f "$2/0/6/msg/3/15769-14599.msg" ] && [ -f "$2/0/5/msg/84/286-207.msg" ]' _ "$T" "$B"
check "effacement seul : le volume inchangé" bash -c 'diff "$1/s-avant" <(tree "$2") >/dev/null' _ "$W" "$S"

# 3. A file of the volume that differs: refused by prepare-upgrade, nothing copied nor erased by upgrade.
world
echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"
tree "$S" > "$W/s-avant"; tree "$B" > "$W/b-avant"
run 'briefcase_plan'
check "différent : plan refusé" has rc=1
check "différent : dit" has "zcsplus documents: $B: 1 entries already in $S, but different, of another type, or a link: to be compared by hand, nothing is overwritten"
run 'briefcase_copy "$D"'
check "différent : upgrade s'arrête, rien copié" has "ERROR: zcsplus documents: nothing has been copied, see the lines above"
check "différent : volume et store-briefcase inchangés" \
  bash -c 'diff "$1/s-avant" <(tree "$2") >/dev/null && diff "$1/b-avant" <(tree "$3") >/dev/null' _ "$W" "$S" "$B"

# 4. Links: inside store-briefcase; in the volume where store-briefcase has a directory (rsync would replace it by a
#    directory); store-briefcase itself; the volume itself (accepted: rsync follows it, Zimbra too).
world
ln -s 345885-452138.msg "$B/0/5/msg/84/lien.msg"
run 'briefcase_plan'
check "lien dans store-briefcase : refusé" has "zcsplus documents: $B: 1 entries that are neither a file nor a directory (a link, for example): to be settled by hand, nothing is copied"
world
mkdir -p "$T/ailleurs/msg/3"; ln -s "$T/ailleurs" "$S/0/6"
tree "$T/ailleurs" > "$W/ailleurs-avant"
run 'briefcase_plan'
check "lien dans le volume : refusé" has "zcsplus documents: $B: 1 entries already in $S, but different, of another type, or a link: to be compared by hand, nothing is overwritten"
run 'briefcase_copy "$D"'
check "lien dans le volume : le lien et sa cible restent" bash -c '[ -L "$1/0/6" ] && diff "$2/ailleurs-avant" <(tree "$3/ailleurs") >/dev/null' _ "$S" "$W" "$T"
world
mv "$B" "$T/vrai-b"; ln -s "$T/vrai-b" "$B"; tree "$T/vrai-b" > "$W/b-avant"
run 'briefcase_plan'
check "store-briefcase en lien : refusé" has "zcsplus documents: $B is a link: to be settled by hand (the directory itself in its place), nothing is copied or erased"
check "store-briefcase en lien : plan refusé" has rc=1
run 'ZCSPLUS=; briefcase_plan'
check "store-briefcase en lien, hors route : dit tel" has "zcsplus documents: $B is a link: left as it is"
run 'briefcase_copy "$D"'
check "store-briefcase en lien : rien copié ni effacé" bash -c '[ -L "$1" ] && diff "$2/b-avant" <(tree "$3/vrai-b") >/dev/null && [ ! -e "$4/0/6" ]' _ "$B" "$W" "$T" "$S"
world
mv "$S" "$T/vrai-store"; ln -s "$T/vrai-store" "$S"; tree "$B" > "$W/b-avant"
run 'briefcase_plan'
check "volume en lien : accepté, la ligne" has "zcsplus documents: $B for $S: 3 file(s), 2 to copy (1 MB), 1 already there, identical, 3 director(ies) to create; upgrade copies them without overwriting anything, then erases from $B what the volume holds identically, and $B itself once empty"
check "volume en lien : plan code 0" has rc=0
run 'briefcase_copy "$D"'
check "volume en lien : copié à travers le lien, qui reste un lien ; store-briefcase effacé" \
  bash -c '[ -L "$1" ] && holds "$2/b-avant" "$3/vrai-store" && [ ! -e "$4" ]' _ "$S" "$W" "$T" "$B"
check "volume en lien : le bilan" has "zcsplus documents: the 3 file(s) of $B are in $S (2 copied by this pass); 3 erased from $B, then itself; log $J"

# 4b. store-briefcase and the volume overlapping: the same directory, or one inside the other.
world; printf '%s\n' "$B" > "$W/store-dir"; tree "$B" > "$W/b-avant"
run 'briefcase_plan'
check "même répertoire : refusé" has "zcsplus documents: $B and $B are the same directory, or one is inside the other: to be settled by hand, nothing is copied or erased"
run 'briefcase_copy "$D"'
check "même répertoire : rien effacé" bash -c 'grep -q "^ERROR" "$1/out" && diff "$2/b-avant" <(tree "$3") >/dev/null' _ "$T" "$W" "$B"
world; printf '%s\n' "$B/0" > "$W/store-dir"
run 'briefcase_plan'
check "volume dans store-briefcase : refusé" has "zcsplus documents: $B and $B/0 are the same directory, or one is inside the other: to be settled by hand, nothing is copied or erased"
world; printf '%s\n' "$O" > "$W/store-dir"
run 'briefcase_plan'
check "store-briefcase dans le volume : refusé" has "zcsplus documents: $B and $O are the same directory, or one is inside the other: to be settled by hand, nothing is copied or erased"

# 5. Owner: an entry of store-briefcase not at BRIEFCASE_OWNER:BRIEFCASE_GROUP (here, the group asked is root's); a
#    directory of the volume where the copy goes, not at it (rsync in root would give it).
world
run 'BRIEFCASE_GROUP=root; briefcase_plan'
check "propriétaire : refusé, avec la commande" has "zcsplus documents: $B: 11 entries not owned by $ME:root (the copy would carry their owner onto the directories of $S): chown -R $ME:root $B first"
run 'BRIEFCASE_GROUP=groupe-inconnu-zcsng; briefcase_plan'
check "groupe inconnu : refusé" has "zcsplus documents: $B unreadable (find, or $ME:groupe-inconnu-zcsng unknown): to be settled by hand, nothing is copied"
if [ -n "$G2" ]; then
  world; chgrp "$G2" "$S/0/5"
  run 'briefcase_plan'
  check "répertoire du volume d'un autre groupe : refusé" has "zcsplus documents: $S: 1 directories the copy goes through that are not owned by $ME:$MG (the copy would give them that owner): to be checked by hand, nothing is copied"
  check "répertoire du volume d'un autre groupe : plan refusé" has rc=1
else
  echo "SAUTÉ répertoire du volume d'un autre groupe : $ME n'a pas de second groupe"
fi

# 6. Another directory of the prefix: store-briefcase2 stands for store2 (there), store-briefcase.old for store.old
#    (absent: refused); a file of the prefix is only said.
world2
run 'briefcase_plan'
check "store-briefcase2 : sa ligne, pour store2" has "zcsplus documents: $B2 for $O/store2: 1 file(s), 1 to copy (1 MB), 0 already there, identical; upgrade copies them without overwriting anything, then erases from $B2 what the volume holds identically, and $B2 itself once empty"
check "store-briefcase2 : code 0" has rc=0
run 'briefcase_copy "$D"'
check "store-briefcase2 : copié dans store2, store-briefcase dans store, les deux effacés" \
  bash -c '[ -f "$1/store2/0/7/msg/1/9-9.msg" ] && [ -f "$1/store/0/6/msg/3/15769-14599.msg" ] && [ ! -e "$2" ] && [ ! -e "$3" ]' _ "$O" "$B" "$B2"
world
mkdir -p "$O/store-briefcase.old/0"; echo x > "$O/store-briefcase.tgz"
run 'briefcase_plan'
check "store-briefcase.old : refusé, store.old absent" has "zcsplus documents: $O/store-briefcase.old holds the documents of $O/store.old, which is not a directory: to be settled by hand $DOC"
check "store-briefcase.tgz : dit, sans refus de sa part" has "zcsplus documents: $O/store-briefcase.tgz is not a directory: left as it is"
check "store-briefcase.old : plan refusé" has rc=1
run 'briefcase_copy "$D"'
check "store-briefcase.old : upgrade s'arrête avant toute copie" bash -c '[ ! -e "$1/0/6" ] && [ -d "$2" ]' _ "$S" "$B"

# 7. zimbra_store_directory unreadable; rsync absent, with and without a file to copy.
world; : > "$W/store-dir"
run 'briefcase_plan'
check "zimbra_store_directory illisible : refusé" has "zcsplus documents: zimbra_store_directory unreadable or not a directory (''): $O/store-briefcase* matches no volume; to be settled by hand $DOC"
world
run 'command() { [ "${2:-}" != rsync ] && builtin command "$@"; }; briefcase_plan'
check "rsync absent, deux fichiers à copier : refusé" has "zcsplus documents: rsync is missing, the copy needs it: apt-get install rsync first"
cp -a "$B/0/5/msg/84/345903-452165.msg" "$S/0/5/msg/84/"; mkdir -p "$S/0/6/msg/3"; cp -a "$B/0/6/msg/3/15769-14599.msg" "$S/0/6/msg/3/"
run 'command() { [ "${2:-}" != rsync ] && builtin command "$@"; }; briefcase_plan'
check "rsync absent, rien à copier : code 0" bash -c 'grep -qx rc=0 "$1/out" && ! grep -q "rsync is missing" "$1/out"' _ "$T"

# 8. The room, summed per file system: store (1 MB) and store2 (1 MB) on the same one as $ZIMBRA. prepare-upgrade
#    wants 2 MB and the packages' 4096; upgrade, after install.sh, the 2 MB alone.
world2
run 'free_mb() { echo 4097; }; briefcase_plan'
check "place, plan : la somme et les paquets" has "space: 4097 MB free under $O/store2, 4098 needed (zcsplus documents, with the 4096 MB of the packages)"
check "place, plan : code 1" has rc=1
run 'free_mb() { echo 4098; }; briefcase_plan'
check "place, plan : 4098 suffisent" has rc=0
tree "$B" > "$W/b-avant"
run 'free_mb() { echo 1; }; briefcase_copy "$D"'
check "place, copie : la somme" has "space: 1 MB free under $O/store2, 2 needed (zcsplus documents)"
check "place, copie : upgrade s'arrête, rien copié ni effacé" \
  bash -c 'grep -qxF "ERROR: zcsplus documents: not enough space, nothing has been copied; rerun upgrade once there is room" "$1/out" && [ ! -e "$2/0/6" ] && diff "$3/b-avant" <(tree "$4") >/dev/null' _ "$T" "$S" "$W" "$B"
run 'free_mb() { echo 2; }; briefcase_copy "$D"'
check "place, copie : 2 suffisent" has rc=0
# store2 on another file system (stat's %d of it, stubbed): the 4096 only where $ZIMBRA is, 1 MB on each.
world2
STAT2='stat() { if [ "${3:-}" = %d ] && [ "${5:-}" = "$ZIMBRA/store2" ]; then echo 999999; else command stat "$@"; fi; }'
run "$STAT2"'; free_mb() { case $1 in */store2) echo 1 ;; *) echo 4097 ;; esac; }; briefcase_plan'
check "place, deux systèmes de fichiers : les paquets sur celui de \$ZIMBRA seul, 1 Mo sur l'autre" has rc=0
run "$STAT2"'; free_mb() { case $1 in */store2) echo 1 ;; *) echo 4096 ;; esac; }; briefcase_plan'
check "place, deux systèmes de fichiers : 4096 ne suffisent pas là où est \$ZIMBRA" \
  has "space: 4096 MB free under $O/store, 4097 needed (zcsplus documents, with the 4096 MB of the packages)"

# 9. Mutants: each must fail at least one check of the cases below, played again on the mutated functions.
mutant() { # mutant <name> <text> <its replacement>
  local before=$ko n0=$ok n1=$ko t
  t=$(< "$T/fonctions.sh")
  [[ $t == *"$2"* ]] || { echo "ÉCHEC mutant $1 : texte introuvable"; ko=$((ko + 1)); return; }
  printf '%s\n' "${t//"$2"/"$3"}" > "$T/m.sh"
  F=$T/m.sh
  { m_copie; m_different; m_muet; m_hors_route; m_lien_dur; m_seul; m_recouvrement; m_place; m_volume_lien; m_groupe; } > "$T/mutant.txt"
  F=$T/fonctions.sh
  if [ "$ko" -gt "$n1" ]; then echo "ok mutant tué : $1 ($((ko - n1)) ÉCHEC)"; ok=$((n0 + 1)); ko=$before
  else echo "ÉCHEC mutant vivant : $1"; ok=$n0; ko=$((before + 1)); fi
}
m_copie() {
  world; i345885=$(stat -c %i "$S/0/5/msg/84/345885-452138.msg"); tree "$B" > "$W/b-avant"
  run 'briefcase_copy "$D"'
  check "m : code 0" has rc=0
  check "m : 345885 pas récrit" bash -c '[ "$(stat -c "%i %y" "$1" | cut -d. -f1)" = "$2 2026-11-25 23:00:00" ]' _ "$S/0/5/msg/84/345885-452138.msg" "$i345885"
  check "m : fichiers neufs en 640" bash -c '[ "$(stat -c %a "$1/0/5/msg/84/345903-452165.msg" "$1/0/6/msg/3/15769-14599.msg" | sort -u)" = 640 ]' _ "$S"
  check "m : modes du volume" bash -c '[ "$(stat -c %a "$1")" = 755 ] && [ "$(stat -c %a "$1/0" "$1/0/5" "$1/0/5/msg" "$1/0/5/msg/84" | sort -u)" = 750 ]' _ "$S"
  check "m : dates du volume" bash -c 'for x in "" /0/5 /0/5/msg /0/2; do [ "$(stat -c %y "$1$x" | cut -c1-19)" = "$2" ] || exit 1; done' _ "$S" "$OLD"
  check "m : copiés, store-briefcase effacé" bash -c 'holds "$1/b-avant" "$2" && [ ! -e "$3" ]' _ "$W" "$S" "$B"
}
m_different() {
  world; echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"
  run 'briefcase_plan'
  check "m : différent refusé" has rc=1
  run 'briefcase_copy "$D"'
  check "m : différent pas écrasé" bash -c '[ "$(cat "$1/0/5/msg/84/345903-452165.msg")" = "autre contenu" ] && [ ! -e "$1/0/6" ]' _ "$S"
}
m_muet() {
  world
  run 'rsync() { return 0; }; briefcase_copy "$D"'
  check "m : rsync qui ne copie rien, vu à la relecture" grep -qF "ERROR: zcsplus documents: after the copy, 2 file(s) of $B still missing from $S" "$T/out"
  check "m : rsync muet, rien effacé" bash -c '[ -f "$1/0/5/msg/84/345885-452138.msg" ]' _ "$B"
}
m_hors_route() {
  world; echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"
  run 'ZCSPLUS=; briefcase_plan'
  check "m : hors route, plan code 0" has rc=0
  world
  run 'ZCSPLUS=; briefcase_copy "$D"'
  check "m : hors route, rien copié ni effacé" bash -c '[ ! -e "$1/0/6" ] && [ ! -e "$1/0/5/msg/84/345903-452165.msg" ] && [ -f "$2/0/5/msg/84/345885-452138.msg" ]' _ "$S" "$B"
}
m_lien_dur() {
  world; rm -f "$B/0/5/msg/84/345885-452138.msg"; ln "$S/0/5/msg/84/345885-452138.msg" "$B/0/5/msg/84/345885-452138.msg"
  run 'briefcase_copy "$D"'
  check "m : lien dur gardé" bash -c '[ "$1/0/5/msg/84/345885-452138.msg" -ef "$2/0/5/msg/84/345885-452138.msg" ]' _ "$B" "$S"
}
m_seul() {
  world; echo "autre contenu" > "$S/0/5/msg/84/345903-452165.msg"
  run 'briefcase_clear "$B" "$S" "$D/j"'
  check "m : effacement seul, le différent gardé" bash -c '[ -f "$1/0/5/msg/84/345903-452165.msg" ] && [ -f "$1/0/6/msg/3/15769-14599.msg" ]' _ "$B"
}
m_recouvrement() {
  world; printf '%s\n' "$B" > "$W/store-dir"
  run 'briefcase_plan'
  check "m : même répertoire refusé" has rc=1
  world; printf '%s\n' "$O" > "$W/store-dir"
  run 'briefcase_plan'
  check "m : store-briefcase dans le volume refusé" has rc=1
}
m_place() {
  world2
  run 'free_mb() { echo 4097; }; briefcase_plan'
  check "m : place du plan, avec les paquets" has rc=1
  run 'free_mb() { echo 1; }; briefcase_copy "$D"'
  check "m : place de la copie, sommée" bash -c '[ ! -e "$1/0/6" ] && [ -d "$2" ]' _ "$S" "$B"
  world2
  run "$STAT2"'; free_mb() { case $1 in */store2) echo 1 ;; *) echo 4097 ;; esac; }; briefcase_plan'
  check "m : les paquets sur le seul système de fichiers de \$ZIMBRA" has rc=0
}
m_volume_lien() {
  world; mv "$S" "$T/vrai-store"; ln -s "$T/vrai-store" "$S"
  run 'briefcase_plan'
  check "m : volume en lien accepté" has rc=0
}
m_groupe() {
  [ -n "$G2" ] || return 0
  world; chgrp "$G2" "$S/0/5"
  run 'briefcase_plan'
  check "m : répertoire du volume d'un autre groupe refusé" has rc=1
}
mutant "sans --ignore-existing" "--omit-dir-times --ignore-existing --itemize-changes" "--omit-dir-times --itemize-changes"
mutant "sans --omit-dir-times" "--no-perms --omit-dir-times" "--no-perms"
mutant "sans --no-perms" "rsync -a --no-perms" "rsync -a"
mutant "umask 022" "( umask 027; rsync" "( umask 022; rsync"
mutant "pas de comparaison des fichiers déjà là" 'elif cmp -s "$d/$rel" "$t/$rel"; then same' 'elif true; then same'
mutant "copie hors de la route" 'if [ "$(state_get ZCSPLUS)" != yes ]; then' 'if false; then'
mutant "plan hors de la route comme sur la route" 'if [ "$ZCSPLUS" != yes ]; then' 'if false; then'
mutant "pas de relecture après la copie" '[ "${BRIEFCASE_TODO[$i]}" = 0 ] && [ "${BRIEFCASE_SAME[$i]}" = "${BRIEFCASE_N[$i]}" ]' 'true'
mutant "effacement d'un lien dur" '[ ! "$d/$rel" -ef "$t/$rel" ] && ' ''
mutant "effacement sans comparaison" 'cmp -s -- "$d/$rel" "$t/$rel"' 'true'
mutant "recouvrement non vu" '[ "$d" -ef "$t" ] || [ "$rd" = "$rt" ] || [[ $rt == "$rd"/* || $rd == "$rt"/* ]]' 'false'
mutant "l'un dans l'autre non vu" '[[ $rt == "$rd"/* || $rd == "$rt"/* ]]' 'false'
mutant "place non sommée" 'mb[$f]=$(( ${mb[$f]:-0} + BRIEFCASE_MB[i] ))' 'mb[$f]=$(( BRIEFCASE_MB[i] ))'
mutant "place sans les paquets" 'need_space "${at[$f]}" $(( mb[$f] + $1 ))' 'need_space "${at[$f]}" $(( mb[$f] ))'
mutant "paquets sur tout système de fichiers" 'if [ "$f" = "$z" ] && [ "$1" != 0 ]; then' 'if [ "$1" != 0 ]; then'
mutant "volume en lien refusé" 'if [ ! -d "$t" ]; then' 'if [ ! -d "$t" ] || [ -L "$t" ]; then'
[ -z "$G2" ] || mutant "propriétaire du volume non vu" 'vown=$((vown + 1)); fi' ':; fi'

echo "briefcase-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
