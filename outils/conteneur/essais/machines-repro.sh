#!/bin/bash
# Proof that two build machines make the same archives from the same tree and the same number: the build host's
# name fixed (--build-hostname=build.zcs-ng.invalid), SOURCE_DATE_EPOCH guarded, the images of each directory merged
# in name order (zm-ajax and zm-admin-ajax 0001). Two modes, as the user who owns /srv/travail.
#
# 1. On each of the two machines, in a screen of its own (one build at a time on a machine, so it waits for the
#    other build screens first):
#
#   ZCSNG_IMAGE_ATTENDUE_NOBLE=<ID> ZCSNG_IMAGE_ATTENDUE_JAMMY=<ID> \
#     screen -S construction-machines bash <branche>/outils/conteneur/essais/machines-repro.sh construire <commit> <sha256 du tar> <n°>
#
#    The same commit, tar, number and images on both machines. The two IDs (podman images): the images
#    zcsng-build-noble and zcsng-build-jammy of the first machine, copied to the second by podman save and load,
#    which keeps their ID; neither build makes one (construire-archives.sh, « Images »). The tree built is
#    /srv/travail/fluid-ng-<commit>.tar (git archive --prefix=fluid-ng-<commit>/ <commit>), with its own
#    construire-archives.sh, as a GA is built. The git mirror is /srv/travail/miroir-git.
#    Writes /srv/travail/machines-<n°>/ (must not exist: rootless podman leaves files the user cannot remove,
#    podman unshare rm -rf), the verdict in /srv/travail/machines-<n°>.fin, the detail in machines-<n°>-resume.txt.
#    What the comparison needs is in /srv/travail/machines-<n°>/resultat/: fiche.txt, noms.txt, both archives (hard
#    links), the cache-buster lists, the inventory of what the build downloaded and of the mirror's references.
#
# 2. On one machine, with the other's resultat/ copied there (any directory):
#
#   bash <branche>/outils/conteneur/essais/machines-repro.sh comparer <résultat A> <résultat B>
#
#    Writes /srv/travail/machines-<n°>-comparaison/ (must not exist), the verdict in
#    /srv/travail/machines-<n°>-comparaison.fin, the detail in machines-<n°>-comparaison-resume.txt.
#
# <branche>: the tree of this script (machines-debs.py, comparer-archives.py and comparer-deb.py beside it).
#
# Before building, what the build would stop on later: the tree is the one of the fixes, junixsocket is in the
# mirror at its tag, and every base of sources/*/10.1.21 that preparer-sources.sh takes from the mirror resolves
# there to its base-commit (zm-ajax 33df2daa and zm-admin-ajax 6e2d28a7 among them).
# Criteria of the comparison: the same commit, tar, number, images and SOURCE_DATE_EPOCH on both sides, and two
# machines of different names; for each series, comparer-archives.py without gap; machines-debs.py without gap on
# the packages of each side (no name of either machine, build.zcs-ng.invalid at its six places and nowhere else,
# the sorted image merger in the web client and the admin console); the cache-buster lists identical.
# Reported without a criterion: the SHA-256 of the archives, machine names in the archives' other files, the
# mirror's references, what each build downloaded (ivy, zcs-deps), the build modes, kernels and file systems.
set -u
usage() { sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[ $# -ge 1 ] || usage
MODE=$1; shift
T=/srv/travail
M=$T/miroir-git
ICI=$(cd "$(dirname "$0")" && pwd)
SELF=$ICI/$(basename "$0")
UNITS="noble jammy"
ubuntu_of() { case $1 in noble) echo UBUNTU24_64 ;; jammy) echo UBUNTU22_64 ;; esac; }
hm() { printf '%d h %02d' $(($1 / 3600)) $(($1 % 3600 / 60)); }

# The names of this machine: as hostname gives them, its short and full names, and the full names of its
# addresses. Only what can be a machine's name (machines-debs.py refuses the others).
machine_names() {
    { hostname; hostname -s; hostname -f; hostname -A | tr ' ' '\n'; } 2> /dev/null \
        | grep -xE '[A-Za-z0-9][A-Za-z0-9.-]+[A-Za-z0-9]' | grep -vE '^[0-9.]+$' \
        | grep -vixE 'localhost|localhost\.localdomain|localdomain|ubuntu' | LC_ALL=C sort -u
}

# ---------------------------------------------------------------------------------------------------------------
construire() {
    [ $# -eq 3 ] || usage
    local CM=$1 TS=$2 NUM=$3
    [[ $CM =~ ^[0-9a-f]{7,40}$ ]] || { echo "arrêt : commit « $CM » illisible"; exit 2; }
    [[ $NUM =~ ^[0-9]+$ ]] || { echo "arrêt : numéro « $NUM » illisible"; exit 2; }
    local P=$T/machines-$NUM R=$T/machines-$NUM-resume.txt F=$T/machines-$NUM.fin
    # A proof already built keeps its result and its verdict: a second launch stops before touching them.
    [ ! -e "$P" ] || { echo "arrêt : $P existe déjà (à effacer d'abord : podman unshare rm -rf $P)"; exit 2; }
    fin() { echo "$1" > "$F"; echo "$1" | tee -a "$R"; exit 0; }
    note() { tee -a "$R"; }
    cd "$T" || exit 1
    rm -f "$F"
    : > "$R"
    local IN=${ZCSNG_IMAGE_ATTENDUE_NOBLE:-} IJ=${ZCSNG_IMAGE_ATTENDUE_JAMMY:-}
    [ -n "$IN" ] && [ -n "$IJ" ] \
        || fin "arrêt : ZCSNG_IMAGE_ATTENDUE_NOBLE et ZCSNG_IMAGE_ATTENDUE_JAMMY attendus, les ID des images copiées (podman images)"
    for c in podman flock screen git sha256sum tar; do command -v "$c" > /dev/null || fin "arrêt : $c absent"; done
    [ "$(sha256sum "fluid-ng-$CM.tar" 2> /dev/null | cut -d' ' -f1)" = "$TS" ] || fin "arrêt : fluid-ng-$CM.tar absent ou d'une autre empreinte que $TS"
    [ -n "$(machine_names)" ] || fin "arrêt : aucun nom de machine lisible (hostname)"

    # --- The mirror: what preparer-sources.sh and build.pl take from it.
    [ -d "$M/Zimbra/zm-build.git" ] || fin "arrêt : $M/Zimbra/zm-build.git absent"
    local j
    j=$(git ls-remote "$M/kohlschutter/junixsocket.git" 'refs/tags/junixsocket-parent-2.0.4^{}' 2> /dev/null | cut -f1)
    [ -n "$j" ] || j=$(git ls-remote "$M/kohlschutter/junixsocket.git" 'refs/tags/junixsocket-parent-2.0.4' 2> /dev/null | cut -f1)
    [ "$j" = 9c9cd3927a4feaa870bfb6d1e2e84b5d1705fee2 ] \
        || fin "arrêt : le miroir n'a pas kohlschutter/junixsocket.git au tag junixsocket-parent-2.0.4 (9c9cd39) : python3 outils/miroir/git.py $M --isoles kohlschutter/junixsocket"

    # One build at a time on the machine: any other build screen (not this one) is waited for.
    while screen -ls 2> /dev/null | grep -v "${STY:-^$}" \
            | grep -qE '\.(rp[0-9]+|office|ga[0-9]+|construction[^[:space:]]*|passe-[^[:space:]]*|envoi-[^[:space:]]*)[[:space:]]'; do
        sleep 60
    done
    local free
    free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 30 ] || fin "arrêt : ${free:-?} G libres sous $T, 30 attendus (une construction des deux séries, gardée)"
    mkdir "$P" && tar -C "$P" -xf "fluid-ng-$CM.tar" || fin "arrêt : extraction de fluid-ng-$CM.tar sous $P"
    local Z=$P/fluid-ng-$CM RES=$P/resultat
    local CA=$Z/outils/conteneur/construire-archives.sh CZ=$Z/outils/conteneur/construire-zcs.sh
    [ -f "$CA" ] && [ -f "$CZ" ] || fin "arrêt : fluid-ng-$CM.tar ne porte pas fluid-ng-$CM/outils/conteneur (préfixe du git archive)"
    grep -q -- '--build-hostname=build.zcs-ng.invalid' "$CZ" && grep -q 'est dans le futur' "$CZ" \
        && grep -q 'zm-ajax.remote=zcsng' "$CZ" && grep -q 'zm-admin-ajax.remote=zcsng' "$CZ" \
        && ls "$Z"/sources/zm-ajax/10.1.21/0001-*.patch "$Z"/sources/zm-admin-ajax/10.1.21/0001-*.patch > /dev/null 2>&1 \
        || fin "arrêt : fluid-ng-$CM n'a pas le nom fixe, la garde de SOURCE_DATE_EPOCH et zm-ajax/zm-admin-ajax 0001 (pas l'arbre de la reproductibilité entre machines)"
    mkdir "$RES" || fin "arrêt : $RES"
    {
        echo "== $(date '+%F %T') preuve entre machines, construction : fluid-ng-$CM, n° $NUM"
        echo "construire-archives.sh du tar : $(sha256sum "$CA" | cut -d' ' -f1) ; machines-repro.sh : $(sha256sum "$SELF" | cut -d' ' -f1)"
        echo "junixsocket : $j"
    } | note
    # Every base that preparer-sources.sh clones (all of sources/*/10.1.21 but packages, built elsewhere): its ref
    # in the mirror (git clone --branch <base>) must be its base-commit, and the commit must be there. The proof also
    # stops on a base without base-commit, which preparer-sources.sh accepts: it checks only the bases that have one.
    # The loop runs in a pipe: the gaps are counted from its lines.
    local d repo base want got k
    for d in "$Z"/sources/*/10.1.21; do
        repo=$(basename "$(dirname "$d")")
        [ "$repo" = packages ] && continue
        base=$(cat "$d/base"); want=$(cat "$d/base-commit" 2> /dev/null)
        got=$(git -C "$M/Zimbra/$repo.git" rev-parse -q --verify "$base^{commit}" 2> /dev/null)
        if [ -z "$want" ]; then
            echo "base $repo $base : pas de base-commit dans sources/ (${got:-absent du miroir})"
        elif [ "$got" = "$want" ] && git -C "$M/Zimbra/$repo.git" cat-file -e "$want^{commit}" 2> /dev/null; then
            echo "base $repo $base = ${want:0:12} : dans le miroir"
        else
            echo "base $repo $base : ${got:-absente du miroir}, ${want:0:12} attendu (base-commit)"
        fi
    done 2>&1 | note
    k=$(grep -c -E '^base .*(pas de base-commit|attendu \(base-commit\))' "$R")
    [ "$k" = 0 ] || fin "arrêt : $k base(s) sans base-commit ou que le miroir ne donne pas à leur base-commit (la preuve exige un base-commit ; preparer-sources.sh s'arrêterait sur un base-commit différent)"
    for want in zm-ajax:33df2daa zm-admin-ajax:6e2d28a7; do
        grep -q "^base ${want%%:*} [^ ]* = ${want#*:}" "$R" || fin "arrêt : ${want%%:*} ${want#*:} pas vu dans le miroir"
    done
    echo "zm-ajax 33df2daa et zm-admin-ajax 6e2d28a7 : dans le miroir, à leur tag 10.1.21" | note
    local g
    for g in "$M"/*/*.git; do
        git -C "$g" for-each-ref --format="%(objectname) %(refname)" 2> /dev/null | sed "s|^|${g#"$M"/} |"
    done | LC_ALL=C sort > "$RES/miroir-refs.txt"

    # --- The build: both series, in the machine's own mode, on the copied images.
    local t0 t1 rc nf jf
    t0=$(date +%s)
    echo "construction : début $(date '+%F %T') ($t0)" | note
    ZCSNG_IMAGE_ATTENDUE_NOBLE=$IN ZCSNG_IMAGE_ATTENDUE_JAMMY=$IJ ZCSNG_MIROIR_GIT=$M \
        bash "$CA" "$Z" "$P/construction" "$NUM" noble jammy > "$P/construction.log" 2>&1
    rc=$?
    t1=$(date +%s)
    nf=$(cat "$P/construction/noble.fin" 2> /dev/null || echo absent); jf=$(cat "$P/construction/jammy.fin" 2> /dev/null || echo absent)
    {
        echo "construction : construire-archives code $rc, noble.fin=$nf, jammy.fin=$jf, en $(hm $((t1 - t0)))"
        grep -m 1 '^séries : ' "$P/construction.log"
        grep -E '^(noble|jammy) : image [0-9a-f]{64} ' "$P/construction.log"
    } | note
    [ "$rc$nf$jf" = 000 ] \
        || fin "arrêt construction : code $rc, noble.fin=$nf, jammy.fin=$jf, « $(tail -n 1 "$P/construction.log" | cut -c1-200) » (journaux $P/construction/<série>/<série>-$NUM.log)"
    [ "$(grep -cE '^(noble|jammy) : image [0-9a-f]{64} \(zcsng-build-(noble|jammy), ZCSNG_IMAGE_ATTENDUE_(NOBLE|JAMMY)\), pas reconstruite$' "$P/construction.log")" = 2 ] \
        || fin "arrêt construction : les deux images ne sont pas dites « pas reconstruite » ($P/construction.log)"

    # --- The result: everything is collected first, then any problem stops the proof (the result stays to read).
    local s u a sde img ab prob=""
    {
        echo "commit : $CM"
        echo "tar : $TS"
        echo "numero : $NUM"
        echo "machine : $(hostname -s 2> /dev/null)"
        echo "noyau : $(uname -r)"
        echo "podman : $(podman --version 2>&1 | head -n 1)"
        echo "systeme de fichiers : $(stat -f -c %T "$T")"
        echo "coeurs : $(nproc) ; MemTotal : $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) kB"
        echo "series : $(grep -m 1 '^séries : ' "$P/construction.log" | sed 's/^séries : //')"
        echo "debut : $(date -d "@$t0" '+%F %T %z')"
        echo "fin : $(date -d "@$t1" '+%F %T %z')"
        echo "duree : $(hm $((t1 - t0)))"
        echo "construire-archives : $(sha256sum "$CA" | cut -d' ' -f1)"
        echo "miroir-refs : $(sha256sum < "$RES/miroir-refs.txt" | cut -d' ' -f1) ($(wc -l < "$RES/miroir-refs.txt") références)"
        echo "bases : zm-ajax 33df2daa zm-admin-ajax 6e2d28a7 dans le miroir"
    } > "$RES/fiche.txt"
    machine_names > "$RES/noms.txt"
    for s in $UNITS; do
        u=$(ubuntu_of "$s")
        img=$(grep -m 1 -oE "^$s : image [0-9a-f]{64}" "$P/construction.log" | awk '{ print $4 }')
        echo "image $s : $img" >> "$RES/fiche.txt"
        sde=$(cat "$P/construction/$s.sortie" "$P/construction/$s/$s-$NUM.log" 2> /dev/null \
              | grep -m 1 -oE 'SOURCE_DATE_EPOCH=[0-9]+' | cut -d= -f2)
        echo "sde $s : ${sde:-absent}" >> "$RES/fiche.txt"
        if [ -z "$sde" ]; then prob="$prob ; $s : SOURCE_DATE_EPOCH absent de $s.sortie et du journal"
        elif [ "$sde" -gt "$t0" ]; then prob="$prob ; $s : SOURCE_DATE_EPOCH $sde après le début $t0"
        fi
        if grep -qh 'AVERTISSEMENT reproductibilité' "$P/construction/$s.sortie" "$P/construction/$s/$s-$NUM.log" 2> /dev/null; then
            prob="$prob ; $s : AVERTISSEMENT reproductibilité dans le journal"
        fi
        a=$(find "$P/construction/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
        if [ "$(grep -c . <<< "$a")" != 1 ]; then
            prob="$prob ; $s : $(grep -c . <<< "$a") archive(s) GA_$NUM $u sous $P/construction/$s/BUILDS"
        elif ln "$a" "$RES/" 2> /dev/null || cp "$a" "$RES/"; then
            echo "archive $s : $(basename "$a") $(sha256sum "$a" | cut -d' ' -f1)" >> "$RES/fiche.txt"
        else
            prob="$prob ; $s : copie de $a dans $RES"
        fi
        # The cache-buster lists (zm-web-client and zm-admin-console 0001): build/zcsng-cachebust-<webapp>.txt.
        for ab in zimbra zimbraAdmin; do
            a=$(find "$P/construction/$s" -maxdepth 4 -path '*/build/*' -name "zcsng-cachebust-$ab.txt" 2> /dev/null)
            if [ "$(grep -c . <<< "$a")" != 1 ]; then
                prob="$prob ; $s : $(grep -c . <<< "$a") liste(s) zcsng-cachebust-$ab.txt sous $P/construction/$s"
            else
                cp "$a" "$RES/cachebust-$s-$ab.txt" || prob="$prob ; $s : copie de $a"
            fi
        done
        # What the build downloaded or published into its caches (ivy, zcs-deps, maven): the artifacts only.
        ( cd "$P/construction/$s/cache" 2> /dev/null \
              && find . -type f \( -name '*.jar' -o -name '*.pom' -o -name '*.zip' -o -name '*.war' -o -name '*.nar' \
                                   -o -name '*.tar.gz' -o -name '*.tgz' \) -print0 \
              | LC_ALL=C sort -z | xargs -0 -r sha256sum ) > "$RES/entrees-$s.txt"
        echo "entrees $s : $(wc -l < "$RES/entrees-$s.txt") fichiers" >> "$RES/fiche.txt"
    done
    cp "$P/construction.log" "$RES/construction.log"
    { echo "-- fiche"; cat "$RES/fiche.txt"; echo "-- noms : $(wc -l < "$RES/noms.txt")"; } | note
    [ -z "$prob" ] || fin "arrêt, résultat incomplet :${prob# ;} (voir $RES et $P/construction)"
    fin "fini $(date '+%F %T') : deux archives GA_$NUM en $(hm $((t1 - t0))), résultat $RES (à copier sur l'autre machine, puis machines-repro.sh comparer)"
}

# ---------------------------------------------------------------------------------------------------------------
comparer() {
    [ $# -eq 2 ] || usage
    local A B
    A=$(cd "$1" 2> /dev/null && pwd) || { echo "arrêt : $1 illisible"; exit 2; }
    B=$(cd "$2" 2> /dev/null && pwd) || { echo "arrêt : $2 illisible"; exit 2; }
    [ -f "$A/fiche.txt" ] && [ -f "$B/fiche.txt" ] || { echo "arrêt : fiche.txt absent de $A ou de $B (pas un résultat de construire)"; exit 2; }
    val() { sed -n "s/^$2 : //p" "$1/fiche.txt" | head -n 1; }
    local NUM
    NUM=$(val "$A" numero)
    [[ $NUM =~ ^[0-9]+$ ]] || { echo "arrêt : numéro « $NUM » illisible dans $A/fiche.txt"; exit 2; }
    local C=$T/machines-$NUM-comparaison R=$T/machines-$NUM-comparaison-resume.txt F=$T/machines-$NUM-comparaison.fin
    [ ! -e "$C" ] || { echo "arrêt : $C existe déjà (à effacer d'abord)"; exit 2; }
    fin() { echo "$1" > "$F"; echo "$1" | tee -a "$R"; exit 0; }
    note() { tee -a "$R"; }
    cd "$T" || exit 1
    rm -f "$F"
    : > "$R"
    local CMP=$ICI/comparer-archives.py MD=$ICI/machines-debs.py
    [ -f "$CMP" ] && [ -f "$MD" ] && [ -f "$ICI/comparer-deb.py" ] \
        || fin "arrêt : comparer-archives.py, comparer-deb.py ou machines-debs.py absent de $ICI"
    command -v python3 > /dev/null || fin "arrêt : python3 absent"
    # comparer-deb.py reads a .deb with ar and the decompressor of its members (zstd for these packages) when ar
    # is there, with dpkg-deb otherwise.
    if command -v ar > /dev/null; then
        command -v zstd > /dev/null || fin "arrêt : ar sans zstd, comparer-deb.py ne lirait pas les membres zstd des .deb"
    else
        command -v dpkg-deb > /dev/null || fin "arrêt : ni ar ni dpkg-deb (comparer-deb.py)"
    fi
    {
        echo "== $(date '+%F %T') preuve entre machines, comparaison : n° $NUM"
        echo "A : $A ; B : $B"
        echo "machines-repro.sh : $(sha256sum "$SELF" | cut -d' ' -f1) ; comparer-archives.py : $(sha256sum "$CMP" | cut -d' ' -f1)"
        echo "comparer-deb.py : $(sha256sum "$ICI/comparer-deb.py" | cut -d' ' -f1) ; machines-debs.py : $(sha256sum "$MD" | cut -d' ' -f1)"
    } | note

    # --- The same inputs, two machines.
    local k ecarts="" s ab x y
    for k in commit tar numero "image noble" "image jammy" "sde noble" "sde jammy" bases; do
        x=$(val "$A" "$k"); y=$(val "$B" "$k")
        if [ -z "$x" ] || [ "$x" != "$y" ] || { [ "${k%% *}" = sde ] && ! [[ $x =~ ^[0-9]+$ ]]; }; then
            echo "ÉCART $k : « $x » en A, « $y » en B" | note; ecarts="$ecarts ${k// /-}"
        else
            echo "$k : $x, des deux côtés" | note
        fi
    done
    [ -z "$ecarts" ] || fin "arrêt : A et B ne sont pas deux constructions des mêmes entrées ($ecarts)"
    x=$(val "$A" machine); y=$(val "$B" machine)
    [ -n "$x" ] && [ "$x" != "$y" ] || fin "arrêt : A et B viennent de la même machine"
    [ -s "$A/noms.txt" ] && [ -s "$B/noms.txt" ] || fin "arrêt : noms.txt vide en A ou en B"
    for k in series noyau podman "systeme de fichiers" coeurs duree miroir-refs "entrees noble" "entrees jammy"; do
        echo "$k : A $(val "$A" "$k") ; B $(val "$B" "$k")"
    done | note
    if cmp -s "$A/miroir-refs.txt" "$B/miroir-refs.txt"; then
        echo "miroir : les mêmes références des deux côtés (sans critère)" | note
    else
        echo "miroir : références différentes, $(LC_ALL=C comm -3 "$A/miroir-refs.txt" "$B/miroir-refs.txt" | wc -l) lignes (sans critère, voir les deux miroir-refs.txt)" | note
    fi
    local free
    free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 15 ] || fin "arrêt : ${free:-?} G libres sous $T, 15 attendus (les paquets des deux séries, des deux côtés)"
    mkdir "$C" && LC_ALL=C sort -u "$A/noms.txt" "$B/noms.txt" > "$C/noms.txt" || fin "arrêt : $C"

    # --- Each series.
    local u fa fb sa sb c n
    for s in $UNITS; do
        u=$(ubuntu_of "$s")
        fa=$(find "$A" -maxdepth 1 -name "zcs-10.1.21_GA_$NUM.$u.*.tgz"); fb=$(find "$B" -maxdepth 1 -name "zcs-10.1.21_GA_$NUM.$u.*.tgz")
        if [ "$(grep -c . <<< "$fa")" != 1 ] || [ "$(grep -c . <<< "$fb")" != 1 ]; then
            echo "ÉCART $s : $(grep -c . <<< "$fa") archive(s) GA_$NUM $u en A, $(grep -c . <<< "$fb") en B" | note
            ecarts="$ecarts $s"; continue
        fi
        sa=$(sha256sum "$fa" | cut -d' ' -f1); sb=$(sha256sum "$fb" | cut -d' ' -f1)
        { [ "$(val "$A" "archive $s")" = "$(basename "$fa") $sa" ] && [ "$(val "$B" "archive $s")" = "$(basename "$fb") $sb" ]; } \
            || { echo "ÉCART $s : une archive n'a plus l'empreinte de sa fiche (copie abîmée ?)" | note; ecarts="$ecarts $s-copie"; continue; }
        [ "$sa" = "$sb" ] && echo "$s : archives identiques au bit près ($sa)" | note \
            || echo "$s : archives d'empreintes différentes (sans critère : tar garde les heures de la construction)" | note
        python3 -I "$CMP" "$fa" "$fb" "$C/cmp-$s" > "$C/comparaison-$s.txt" 2>&1
        c=$?
        { echo "$s, comparer-archives.py A contre B (code $c) :"; grep '^ÉCART ' "$C/comparaison-$s.txt" | head -n 20 | cut -c1-300
          tail -n 1 "$C/comparaison-$s.txt"; } | note
        [ "$c" = 0 ] || ecarts="$ecarts $s-archives"
        for x in a b; do
            n=$(find "$C/cmp-$s/$x" -maxdepth 1 -name '*.deb' 2> /dev/null | wc -l)
            [ "$n" -gt 0 ] || { echo "ÉCART $s : aucun .deb sous $C/cmp-$s/$x" | note; ecarts="$ecarts $s-debs-$x"; continue; }
            python3 -I "$MD" "$C/noms.txt" "$C/cmp-$s/$x"/*.deb > "$C/machines-$s-$x.txt" 2>&1
            c=$?
            { echo "$s, machines-debs.py côté $(tr a-b A-B <<< "$x") (code $c) :"; grep -v '^ÉCART nom de machine' "$C/machines-$s-$x.txt" \
                  | grep -v '^paquets lus' | cut -c1-300 | head -n 20
              grep -c '^ÉCART nom de machine' "$C/machines-$s-$x.txt" | sed 's/^/  endroits avec un nom de machine : /'; } | note
            [ "$c" = 0 ] || ecarts="$ecarts $s-machines-$x"
        done
        # Machine names in the archive's other files (install scripts, Packages, .changes…): reported only.
        n=$(for x in "$fa" "$fb"; do tar -xzOf "$x" --wildcards --exclude='*.deb' '*' 2> /dev/null; done \
            | grep -a -c -i -F -f "$C/noms.txt")
        echo "$s : lignes portant un nom de machine dans les fichiers de l'archive autres que les .deb : ${n:-?} (sans critère)" | note
        for ab in zimbra zimbraAdmin; do
            x=$A/cachebust-$s-$ab.txt; y=$B/cachebust-$s-$ab.txt
            if [ -s "$x" ] && head -n 1 "$x" | grep -q '^# zcs-ng cachebust ' && cmp -s "$x" "$y"; then
                echo "$s : liste cachebust $ab identique ($(head -n 1 "$x" | sed 's/^# zcs-ng cachebust //'))" | note
            else
                echo "ÉCART $s : listes cachebust $ab différentes ou absentes ($(diff "$x" "$y" 2> /dev/null | grep -c '^[<>]') lignes)" | note
                ecarts="$ecarts $s-cachebust-$ab"
            fi
        done
        if cmp -s "$A/entrees-$s.txt" "$B/entrees-$s.txt"; then
            echo "$s : les mêmes $(wc -l < "$A/entrees-$s.txt") fichiers téléchargés ou publiés dans les caches (sans critère)" | note
        else
            echo "$s : caches différents, $(LC_ALL=C comm -3 "$A/entrees-$s.txt" "$B/entrees-$s.txt" | wc -l) lignes (sans critère, voir entrees-$s.txt)" | note
        fi
    done
    [ -z "$ecarts" ] || fin "ÉCART$ecarts : les deux machines ne donnent pas les mêmes archives (voir $R)"
    fin "fini $(date '+%F %T') : CONFORME, noble et jammy sans écart entre les deux machines, dont les noms ne sont dans aucun paquet (voir $R)"
}

case $MODE in
    construire) construire "$@" ;;
    comparer) comparer "$@" ;;
    *) usage ;;
esac
