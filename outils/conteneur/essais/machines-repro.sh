#!/bin/bash
# Proof that two build machines make the same archives from the same tree and the same number: the build host's
# name fixed (--build-hostname=build.fluid-ng.invalid), SOURCE_DATE_EPOCH guarded, the images of each directory merged
# in name order (zm-ajax and zm-admin-ajax 0001). Two modes, as the user who owns /srv/travail.
#
# 1. On each of the two machines, in a screen of its own (one build at a time on a machine, so it waits for the
#    other build screens first):
#
#   FLUIDNG_IMAGE_ATTENDUE_NOBLE=<ID> FLUIDNG_IMAGE_ATTENDUE_JAMMY=<ID> \
#     screen -S construction-machines bash <branch>/outils/conteneur/essais/machines-repro.sh construire <commit> <sha256 of the tar> <no>
#
#    The same commit, tar, number and images on both machines. The two IDs (podman images): the images
#    fluid-ng-build-noble and fluid-ng-build-jammy of the first machine, copied to the second by podman save and load,
#    which keeps their ID; neither build makes one (construire-archives.sh, "Images"). The tree built is
#    /srv/travail/fluid-ng-<commit>.tar (git archive --prefix=fluid-ng-<commit>/ <commit>), with its own
#    construire-archives.sh, as a GA is built. The git mirror is /srv/travail/miroir-git.
#    Writes /srv/travail/machines-<no>/ (must not exist: rootless podman leaves files the user cannot remove,
#    podman unshare rm -rf), the verdict in /srv/travail/machines-<no>.fin, the detail in machines-<no>-resume.txt.
#    What the comparison needs is in /srv/travail/machines-<no>/resultat/: fiche.txt, noms.txt, both archives (hard
#    links), the cache-buster lists, the inventory of what the build downloaded and of the mirror's references.
#
# 2. On one machine, with the other's resultat/ copied there (any directory):
#
#   bash <branch>/outils/conteneur/essais/machines-repro.sh comparer <result A> <result B>
#
#    Writes /srv/travail/machines-<no>-comparaison/ (must not exist), the verdict in
#    /srv/travail/machines-<no>-comparaison.fin, the detail in machines-<no>-comparaison-resume.txt.
#
# <branch>: the tree of this script (machines-debs.py, comparer-archives.py and comparer-deb.py beside it).
#
# Before building, what the build would stop on later: the tree is the one of the fixes, junixsocket is in the
# mirror at its tag, and every base of sources/*/10.1.21 that preparer-sources.sh takes from the mirror resolves
# there to its base-commit (zm-ajax 33df2daa and zm-admin-ajax 6e2d28a7 among them).
# Criteria of the comparison: the same commit, tar, number, images and SOURCE_DATE_EPOCH on both sides, and two
# machines of different names; for each series, comparer-archives.py without a difference; machines-debs.py without a
# difference on the packages of each side (no name of either machine, build.fluid-ng.invalid at its six places and nowhere
# else, the sorted image merger in the web client and the admin console); the cache-buster lists identical.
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
    [[ $CM =~ ^[0-9a-f]{7,40}$ ]] || { echo "stop: commit \"$CM\" unreadable"; exit 2; }
    [[ $NUM =~ ^[0-9]+$ ]] || { echo "stop: number \"$NUM\" unreadable"; exit 2; }
    local P=$T/machines-$NUM R=$T/machines-$NUM-resume.txt F=$T/machines-$NUM.fin
    # A proof already built keeps its result and its verdict: a second launch stops before touching them.
    [ ! -e "$P" ] || { echo "stop: $P already exists (remove it first: podman unshare rm -rf $P)"; exit 2; }
    fin() { echo "$1" > "$F"; echo "$1" | tee -a "$R"; exit 0; }
    note() { tee -a "$R"; }
    cd "$T" || exit 1
    rm -f "$F"
    : > "$R"
    # The former names ZCSNG_IMAGE_ATTENDUE_<DIST>, read when the new ones are not set, until the next complete build.
    local IN=${FLUIDNG_IMAGE_ATTENDUE_NOBLE:-${ZCSNG_IMAGE_ATTENDUE_NOBLE:-}}
    local IJ=${FLUIDNG_IMAGE_ATTENDUE_JAMMY:-${ZCSNG_IMAGE_ATTENDUE_JAMMY:-}}
    [ -n "$IN" ] && [ -n "$IJ" ] \
        || fin "stop: FLUIDNG_IMAGE_ATTENDUE_NOBLE and FLUIDNG_IMAGE_ATTENDUE_JAMMY expected, the IDs of the copied images (podman images)"
    for c in podman flock screen git sha256sum tar; do command -v "$c" > /dev/null || fin "stop: $c missing"; done
    [ "$(sha256sum "fluid-ng-$CM.tar" 2> /dev/null | cut -d' ' -f1)" = "$TS" ] || fin "stop: fluid-ng-$CM.tar missing or with a checksum other than $TS"
    [ -n "$(machine_names)" ] || fin "stop: no readable machine name (hostname)"

    # --- The mirror: what preparer-sources.sh and build.pl take from it.
    [ -d "$M/Zimbra/zm-build.git" ] || fin "stop: $M/Zimbra/zm-build.git missing"
    local j
    j=$(git ls-remote "$M/kohlschutter/junixsocket.git" 'refs/tags/junixsocket-parent-2.0.4^{}' 2> /dev/null | cut -f1)
    [ -n "$j" ] || j=$(git ls-remote "$M/kohlschutter/junixsocket.git" 'refs/tags/junixsocket-parent-2.0.4' 2> /dev/null | cut -f1)
    [ "$j" = 9c9cd3927a4feaa870bfb6d1e2e84b5d1705fee2 ] \
        || fin "stop: the mirror lacks kohlschutter/junixsocket.git at tag junixsocket-parent-2.0.4 (9c9cd39): python3 outils/miroir/git.py $M --isoles kohlschutter/junixsocket"

    # One build at a time on the machine: any other build screen (not this one) is waited for.
    while screen -ls 2> /dev/null | grep -v "${STY:-^$}" \
            | grep -qE '\.(rp[0-9]+|office|ga[0-9]+|construction[^[:space:]]*|passe-[^[:space:]]*|envoi-[^[:space:]]*)[[:space:]]'; do
        sleep 60
    done
    local free
    free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 30 ] || fin "stop: ${free:-?} G free under $T, 30 expected (one build of both series, kept)"
    mkdir "$P" && tar -C "$P" -xf "fluid-ng-$CM.tar" || fin "stop: extracting fluid-ng-$CM.tar under $P"
    local Z=$P/fluid-ng-$CM RES=$P/resultat
    local CA=$Z/outils/conteneur/construire-archives.sh CZ=$Z/outils/conteneur/construire-zcs.sh
    [ -f "$CA" ] && [ -f "$CZ" ] || fin "stop: fluid-ng-$CM.tar does not hold fluid-ng-$CM/outils/conteneur (git archive prefix)"
    grep -q -- '--build-hostname=build.fluid-ng.invalid' "$CZ" && grep -q 'is in the future' "$CZ" \
        && grep -q 'zm-ajax.remote=fluid-ng' "$CZ" && grep -q 'zm-admin-ajax.remote=fluid-ng' "$CZ" \
        && ls "$Z"/sources/zm-ajax/10.1.21/0001-*.patch "$Z"/sources/zm-admin-ajax/10.1.21/0001-*.patch > /dev/null 2>&1 \
        || fin "stop: fluid-ng-$CM lacks the fixed name, the SOURCE_DATE_EPOCH guard and zm-ajax/zm-admin-ajax 0001 (not the tree for reproducibility between machines)"
    mkdir "$RES" || fin "stop: $RES"
    {
        echo "== $(date '+%F %T') proof between machines, build: fluid-ng-$CM, no. $NUM"
        echo "construire-archives.sh of the tar: $(sha256sum "$CA" | cut -d' ' -f1); machines-repro.sh: $(sha256sum "$SELF" | cut -d' ' -f1)"
        echo "junixsocket: $j"
    } | note
    # Every base that preparer-sources.sh clones (all of sources/*/10.1.21 but packages, built elsewhere): its ref
    # in the mirror (git clone --branch <base>) must be its base-commit, and the commit must be there. The proof also
    # stops on a base without base-commit, which preparer-sources.sh accepts: it checks only the bases that have one.
    # The loop runs in a pipe: the differences are counted from its lines.
    local d repo base want got k
    for d in "$Z"/sources/*/10.1.21; do
        repo=$(basename "$(dirname "$d")")
        [ "$repo" = packages ] && continue
        base=$(cat "$d/base"); want=$(cat "$d/base-commit" 2> /dev/null)
        got=$(git -C "$M/Zimbra/$repo.git" rev-parse -q --verify "$base^{commit}" 2> /dev/null)
        if [ -z "$want" ]; then
            echo "base $repo $base: no base-commit in sources/ (${got:-missing from the mirror})"
        elif [ "$got" = "$want" ] && git -C "$M/Zimbra/$repo.git" cat-file -e "$want^{commit}" 2> /dev/null; then
            echo "base $repo $base = ${want:0:12}: in the mirror"
        else
            echo "base $repo $base: ${got:-missing from the mirror}, ${want:0:12} expected (base-commit)"
        fi
    done 2>&1 | note
    k=$(grep -c -E '^base .*(no base-commit|expected \(base-commit\))' "$R")
    [ "$k" = 0 ] || fin "stop: $k base(s) without base-commit, or that the mirror does not give at their base-commit (the proof requires a base-commit; preparer-sources.sh would stop on a different base-commit)"
    for want in zm-ajax:33df2daa zm-admin-ajax:6e2d28a7; do
        grep -q "^base ${want%%:*} [^ ]* = ${want#*:}" "$R" || fin "stop: ${want%%:*} ${want#*:} not seen in the mirror"
    done
    echo "zm-ajax 33df2daa and zm-admin-ajax 6e2d28a7: in the mirror, at their tag 10.1.21" | note
    local g
    for g in "$M"/*/*.git; do
        git -C "$g" for-each-ref --format="%(objectname) %(refname)" 2> /dev/null | sed "s|^|${g#"$M"/} |"
    done | LC_ALL=C sort > "$RES/miroir-refs.txt"

    # --- The build: both series, in the machine's own mode, on the copied images.
    local t0 t1 rc nf jf
    t0=$(date +%s)
    echo "build: start $(date '+%F %T') ($t0)" | note
    # Under both names: the commit built may be from before the renaming, when construire-archives.sh read
    # ZCSNG_IMAGE_ATTENDUE_<DIST> and ZCSNG_MIROIR_GIT.
    FLUIDNG_IMAGE_ATTENDUE_NOBLE=$IN FLUIDNG_IMAGE_ATTENDUE_JAMMY=$IJ FLUIDNG_MIROIR_GIT=$M \
    ZCSNG_IMAGE_ATTENDUE_NOBLE=$IN ZCSNG_IMAGE_ATTENDUE_JAMMY=$IJ ZCSNG_MIROIR_GIT=$M \
        bash "$CA" "$Z" "$P/construction" "$NUM" noble jammy > "$P/construction.log" 2>&1
    rc=$?
    t1=$(date +%s)
    nf=$(cat "$P/construction/noble.fin" 2> /dev/null || echo absent); jf=$(cat "$P/construction/jammy.fin" 2> /dev/null || echo absent)
    {
        echo "build: construire-archives code $rc, noble.fin=$nf, jammy.fin=$jf, in $(hm $((t1 - t0)))"
        grep -m 1 '^series: ' "$P/construction.log"
        grep -E '^(noble|jammy): image [0-9a-f]{64} ' "$P/construction.log"
    } | note
    [ "$rc$nf$jf" = 000 ] \
        || fin "stop, build: code $rc, noble.fin=$nf, jammy.fin=$jf, \"$(tail -n 1 "$P/construction.log" | cut -c1-200)\" (logs $P/construction/<series>/<series>-$NUM.log)"
    [ "$(grep -cE '^(noble|jammy): image [0-9a-f]{64} \(fluid-ng-build-(noble|jammy), (FLUIDNG_IMAGE_ATTENDUE|ZCSNG_IMAGE_ATTENDUE)_(NOBLE|JAMMY)\), not rebuilt$' "$P/construction.log")" = 2 ] \
        || fin "stop, build: the two images are not reported as \"not rebuilt\" ($P/construction.log)"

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
        echo "series : $(grep -m 1 '^series: ' "$P/construction.log" | sed 's/^series: //')"
        echo "debut : $(date -d "@$t0" '+%F %T %z')"
        echo "fin : $(date -d "@$t1" '+%F %T %z')"
        echo "duree : $(hm $((t1 - t0)))"
        echo "construire-archives : $(sha256sum "$CA" | cut -d' ' -f1)"
        echo "miroir-refs : $(sha256sum < "$RES/miroir-refs.txt" | cut -d' ' -f1) ($(wc -l < "$RES/miroir-refs.txt") references)"
        echo "bases : zm-ajax 33df2daa zm-admin-ajax 6e2d28a7 dans le miroir"
    } > "$RES/fiche.txt"
    machine_names > "$RES/noms.txt"
    for s in $UNITS; do
        u=$(ubuntu_of "$s")
        img=$(grep -m 1 -oE "^$s: image [0-9a-f]{64}" "$P/construction.log" | awk '{ print $3 }')
        echo "image $s : $img" >> "$RES/fiche.txt"
        sde=$(cat "$P/construction/$s.sortie" "$P/construction/$s/$s-$NUM.log" 2> /dev/null \
              | grep -m 1 -oE 'SOURCE_DATE_EPOCH=[0-9]+' | cut -d= -f2)
        echo "sde $s : ${sde:-absent}" >> "$RES/fiche.txt"
        if [ -z "$sde" ]; then prob="$prob; $s: SOURCE_DATE_EPOCH missing from $s.sortie and from the log"
        elif [ "$sde" -gt "$t0" ]; then prob="$prob; $s: SOURCE_DATE_EPOCH $sde after the start $t0"
        fi
        if grep -qh 'WARNING reproducibility' "$P/construction/$s.sortie" "$P/construction/$s/$s-$NUM.log" 2> /dev/null; then
            prob="$prob; $s: reproducibility warning in the log"
        fi
        a=$(find "$P/construction/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
        if [ "$(grep -c . <<< "$a")" != 1 ]; then
            prob="$prob; $s: $(grep -c . <<< "$a") archive(s) GA_$NUM $u under $P/construction/$s/BUILDS"
        elif ln "$a" "$RES/" 2> /dev/null || cp "$a" "$RES/"; then
            echo "archive $s : $(basename "$a") $(sha256sum "$a" | cut -d' ' -f1)" >> "$RES/fiche.txt"
        else
            prob="$prob; $s: copy of $a into $RES"
        fi
        # The cache-buster lists (zm-web-client and zm-admin-console 0001): build/zcsng-cachebust-<webapp>.txt.
        for ab in zimbra zimbraAdmin; do
            a=$(find "$P/construction/$s" -maxdepth 4 -path '*/build/*' -name "zcsng-cachebust-$ab.txt" 2> /dev/null)
            if [ "$(grep -c . <<< "$a")" != 1 ]; then
                prob="$prob; $s: $(grep -c . <<< "$a") list(s) zcsng-cachebust-$ab.txt under $P/construction/$s"
            else
                cp "$a" "$RES/cachebust-$s-$ab.txt" || prob="$prob; $s: copy of $a"
            fi
        done
        # What the build downloaded or published into its caches (ivy, zcs-deps, maven): the artifacts only.
        ( cd "$P/construction/$s/cache" 2> /dev/null \
              && find . -type f \( -name '*.jar' -o -name '*.pom' -o -name '*.zip' -o -name '*.war' -o -name '*.nar' \
                                   -o -name '*.tar.gz' -o -name '*.tgz' \) -print0 \
              | LC_ALL=C sort -z | xargs -0 -r sha256sum ) > "$RES/entrees-$s.txt"
        echo "entrees $s : $(wc -l < "$RES/entrees-$s.txt") files" >> "$RES/fiche.txt"
    done
    cp "$P/construction.log" "$RES/construction.log"
    { echo "-- fiche.txt"; cat "$RES/fiche.txt"; echo "-- noms.txt: $(wc -l < "$RES/noms.txt")"; } | note
    [ -z "$prob" ] || fin "stop, incomplete result: ${prob#; } (see $RES and $P/construction)"
    fin "done $(date '+%F %T'): two archives GA_$NUM in $(hm $((t1 - t0))), result $RES (copy it to the other machine, then machines-repro.sh comparer)"
}

# ---------------------------------------------------------------------------------------------------------------
comparer() {
    [ $# -eq 2 ] || usage
    local A B
    A=$(cd "$1" 2> /dev/null && pwd) || { echo "stop: $1 unreadable"; exit 2; }
    B=$(cd "$2" 2> /dev/null && pwd) || { echo "stop: $2 unreadable"; exit 2; }
    [ -f "$A/fiche.txt" ] && [ -f "$B/fiche.txt" ] || { echo "stop: fiche.txt missing from $A or $B (not a result of construire)"; exit 2; }
    val() { sed -n "s/^$2 : //p" "$1/fiche.txt" | head -n 1; }
    local NUM
    NUM=$(val "$A" numero)
    [[ $NUM =~ ^[0-9]+$ ]] || { echo "stop: number \"$NUM\" unreadable in $A/fiche.txt"; exit 2; }
    local C=$T/machines-$NUM-comparaison R=$T/machines-$NUM-comparaison-resume.txt F=$T/machines-$NUM-comparaison.fin
    [ ! -e "$C" ] || { echo "stop: $C already exists (remove it first)"; exit 2; }
    fin() { echo "$1" > "$F"; echo "$1" | tee -a "$R"; exit 0; }
    note() { tee -a "$R"; }
    cd "$T" || exit 1
    rm -f "$F"
    : > "$R"
    local CMP=$ICI/comparer-archives.py MD=$ICI/machines-debs.py
    [ -f "$CMP" ] && [ -f "$MD" ] && [ -f "$ICI/comparer-deb.py" ] \
        || fin "stop: comparer-archives.py, comparer-deb.py or machines-debs.py missing from $ICI"
    command -v python3 > /dev/null || fin "stop: python3 missing"
    # comparer-deb.py reads a .deb with ar and the decompressor of its members (zstd for these packages) when ar
    # is there, with dpkg-deb otherwise.
    if command -v ar > /dev/null; then
        command -v zstd > /dev/null || fin "stop: ar without zstd, comparer-deb.py could not read the zstd members of the .deb"
    else
        command -v dpkg-deb > /dev/null || fin "stop: neither ar nor dpkg-deb (comparer-deb.py)"
    fi
    {
        echo "== $(date '+%F %T') proof between machines, comparison: no. $NUM"
        echo "A: $A; B: $B"
        echo "machines-repro.sh: $(sha256sum "$SELF" | cut -d' ' -f1); comparer-archives.py: $(sha256sum "$CMP" | cut -d' ' -f1)"
        echo "comparer-deb.py: $(sha256sum "$ICI/comparer-deb.py" | cut -d' ' -f1); machines-debs.py: $(sha256sum "$MD" | cut -d' ' -f1)"
    } | note

    # --- The same inputs, two machines.
    local k ecarts="" s ab x y
    for k in commit tar numero "image noble" "image jammy" "sde noble" "sde jammy" bases; do
        x=$(val "$A" "$k"); y=$(val "$B" "$k")
        if [ -z "$x" ] || [ "$x" != "$y" ] || { [ "${k%% *}" = sde ] && ! [[ $x =~ ^[0-9]+$ ]]; }; then
            echo "DIFF $k: \"$x\" in A, \"$y\" in B" | note; ecarts="$ecarts ${k// /-}"
        else
            echo "$k: $x, on both sides" | note
        fi
    done
    [ -z "$ecarts" ] || fin "stop: A and B are not two builds of the same inputs ($ecarts)"
    x=$(val "$A" machine); y=$(val "$B" machine)
    [ -n "$x" ] && [ "$x" != "$y" ] || fin "stop: A and B come from the same machine"
    [ -s "$A/noms.txt" ] && [ -s "$B/noms.txt" ] || fin "stop: noms.txt empty in A or in B"
    for k in series noyau podman "systeme de fichiers" coeurs duree miroir-refs "entrees noble" "entrees jammy"; do
        echo "$k: A $(val "$A" "$k"); B $(val "$B" "$k")"
    done | note
    if cmp -s "$A/miroir-refs.txt" "$B/miroir-refs.txt"; then
        echo "mirror: the same references on both sides (no criterion)" | note
    else
        echo "mirror: different references, $(LC_ALL=C comm -3 "$A/miroir-refs.txt" "$B/miroir-refs.txt" | wc -l) lines (no criterion, see both miroir-refs.txt)" | note
    fi
    local free
    free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 15 ] || fin "stop: ${free:-?} G free under $T, 15 expected (the packages of both series, on both sides)"
    mkdir "$C" && LC_ALL=C sort -u "$A/noms.txt" "$B/noms.txt" > "$C/noms.txt" || fin "stop: $C"

    # --- Each series.
    local u fa fb sa sb c n
    for s in $UNITS; do
        u=$(ubuntu_of "$s")
        fa=$(find "$A" -maxdepth 1 -name "zcs-10.1.21_GA_$NUM.$u.*.tgz"); fb=$(find "$B" -maxdepth 1 -name "zcs-10.1.21_GA_$NUM.$u.*.tgz")
        if [ "$(grep -c . <<< "$fa")" != 1 ] || [ "$(grep -c . <<< "$fb")" != 1 ]; then
            echo "DIFF $s: $(grep -c . <<< "$fa") archive(s) GA_$NUM $u in A, $(grep -c . <<< "$fb") in B" | note
            ecarts="$ecarts $s"; continue
        fi
        sa=$(sha256sum "$fa" | cut -d' ' -f1); sb=$(sha256sum "$fb" | cut -d' ' -f1)
        { [ "$(val "$A" "archive $s")" = "$(basename "$fa") $sa" ] && [ "$(val "$B" "archive $s")" = "$(basename "$fb") $sb" ]; } \
            || { echo "DIFF $s: an archive no longer has the checksum of its fiche.txt (damaged copy?)" | note; ecarts="$ecarts $s-copie"; continue; }
        [ "$sa" = "$sb" ] && echo "$s: archives bit-for-bit identical ($sa)" | note \
            || echo "$s: archives with different checksums (no criterion: tar keeps the build's times)" | note
        python3 -I "$CMP" "$fa" "$fb" "$C/cmp-$s" > "$C/comparaison-$s.txt" 2>&1
        c=$?
        { echo "$s, comparer-archives.py A against B (code $c):"; grep '^DIFF ' "$C/comparaison-$s.txt" | head -n 20 | cut -c1-300
          tail -n 1 "$C/comparaison-$s.txt"; } | note
        [ "$c" = 0 ] || ecarts="$ecarts $s-archives"
        for x in a b; do
            n=$(find "$C/cmp-$s/$x" -maxdepth 1 -name '*.deb' 2> /dev/null | wc -l)
            [ "$n" -gt 0 ] || { echo "DIFF $s: no .deb under $C/cmp-$s/$x" | note; ecarts="$ecarts $s-debs-$x"; continue; }
            python3 -I "$MD" "$C/noms.txt" "$C/cmp-$s/$x"/*.deb > "$C/machines-$s-$x.txt" 2>&1
            c=$?
            { echo "$s, machines-debs.py side $(tr a-b A-B <<< "$x") (code $c):"; grep -v '^DIFF machine name' "$C/machines-$s-$x.txt" \
                  | grep -v '^packages read' | cut -c1-300 | head -n 20
              grep -c '^DIFF machine name' "$C/machines-$s-$x.txt" | sed 's/^/  places with a machine name: /'; } | note
            [ "$c" = 0 ] || ecarts="$ecarts $s-machines-$x"
        done
        # Machine names in the archive's other files (install scripts, Packages, .changes…): reported only.
        n=$(for x in "$fa" "$fb"; do tar -xzOf "$x" --wildcards --exclude='*.deb' '*' 2> /dev/null; done \
            | grep -a -c -i -F -f "$C/noms.txt")
        echo "$s: lines holding a machine name in the archive's files other than the .deb: ${n:-?} (no criterion)" | note
        for ab in zimbra zimbraAdmin; do
            x=$A/cachebust-$s-$ab.txt; y=$B/cachebust-$s-$ab.txt
            if [ -s "$x" ] && head -n 1 "$x" | grep -q '^# zcs-ng cachebust ' && cmp -s "$x" "$y"; then
                echo "$s: cachebust list $ab identical ($(head -n 1 "$x" | sed 's/^# zcs-ng cachebust //'))" | note
            else
                echo "DIFF $s: cachebust lists $ab different or missing ($(diff "$x" "$y" 2> /dev/null | grep -c '^[<>]') lines)" | note
                ecarts="$ecarts $s-cachebust-$ab"
            fi
        done
        if cmp -s "$A/entrees-$s.txt" "$B/entrees-$s.txt"; then
            echo "$s: the same $(wc -l < "$A/entrees-$s.txt") files downloaded or published into the caches (no criterion)" | note
        else
            echo "$s: different caches, $(LC_ALL=C comm -3 "$A/entrees-$s.txt" "$B/entrees-$s.txt" | wc -l) lines (no criterion, see entrees-$s.txt)" | note
        fi
    done
    [ -z "$ecarts" ] || fin "DIFF$ecarts: the two machines do not give the same archives (see $R)"
    fin "done $(date '+%F %T'): PASS, noble and jammy without a difference between the two machines, whose names are in no package (see $R)"
}

case $MODE in
    construire) construire "$@" ;;
    comparer) comparer "$@" ;;
    *) usage ;;
esac
