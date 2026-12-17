#!/bin/bash
# Build the fluid-ng FOSS install archives on a native amd64 Linux host with rootless podman.
#
# Usage: construire-archives.sh <fluid-ng checkout> <work dir> <build no> [noble|jammy]...
#
# One workspace per distribution (<work dir>/<dist>), each prepared by preparer-sources.sh,
# then construire-zcs.sh runs in the matching image (Containerfile.noble, Containerfile).
# The container user "build" (uid 1001) is mapped to the calling user, so the workspace
# stays owned by that user.
#
# Series. A build takes most of the memory of an 8-12 GB machine: there, the distributions are
# built one after the other. With two distributions and MemTotal at or above ZCSNG_SERIES_SEUIL_GIO
# (GiB, 24 by default, set on the peak measured by essais/paralleles-repro.sh: both containers together
# reached a memory.peak of 10.0 GiB, the machine 8.3 GiB in use), the two
# containers run together. The preparations and the image builds still go one after the other, before
# both containers start; then the script waits for both. ZCSNG_SERIES=parallele or sequentiel forces
# the mode. The two builds share nothing they write: each has its workspace (sources, caches, BUILDS),
# its container zcsng-build-<dist>, its log and its <dist>.fin.
#
# Result: <work dir>/<dist>/BUILDS/*/zcs-*.tgz, log <work dir>/<dist>/<dist>-<build no>.log,
# <work dir>/<dist>.sortie (what the container printed: the log's tail and « FIN rc=… »), copied to
# the standard output when that build is over, in the order asked, and <work dir>/<dist>.fin with
# the exit code. The script exits non-zero if ANY requested distribution failed (after building the
# others), so a caller can trust its exit code; the per-distribution detail stays in <dist>.fin.
# 2 is a usage error, before anything is built: an unknown or repeated distribution, a build of the
# same distribution already running for this user, or an image that is not the one expected (below).
# 128+n: stopped by signal n.
#
# Images. By default each distribution builds its image (podman build -t zcsng-build-<dist>), as it
# always did. With ZCSNG_IMAGE_ATTENDUE_NOBLE or ZCSNG_IMAGE_ATTENDUE_JAMMY set to an image ID (12 to 64
# hex digits, « sha256: » allowed), that distribution builds none: the image tagged zcsng-build-<dist>
# must already be there with that ID, checked for every distribution before anything starts, and its
# container runs on that ID, not on the tag. An image copied by podman save and load keeps its ID but
# not its build cache: built again, it would come out of a new apt-get, another image, or none at all
# without the network.
#
# One build of a distribution at a time, per user: the container name is fixed, and --replace would
# kill the container of the other build. A lock (flock) on $XDG_RUNTIME_DIR/zcsng-build-<dist>.lock
# refuses the second build instead. podman never gets the lock's descriptor, so no process of podman
# can keep it once the build is over.
#
# Stopping: INT, TERM and HUP stop the step running (preparation or image build) and the containers by
# name (podman stop), wait for them, then write the .fin of every distribution still without one. Every
# step runs in the background, waited for, so that the trap fires at once. Without the trap, a signal sent
# to the script alone (kill <pid>) would leave the builds running, and so would a Ctrl-C during a
# preparation or an image build: a non-interactive bash starts its background jobs with SIGINT ignored.
#
# ZCSNG_MIROIR_GIT: our git mirror of the Zimbra organisation as a local directory (it holds
# Zimbra/<repo>.git, outils/miroir/git.py). preparer-sources.sh then clones from it, and build.pl takes
# every Zimbra repository there, mounted read-only in the container. Without it, both go to
# https://miroir.eyona.com/git/Zimbra: fine for a few clones, not for a whole build. In "dumb" HTTP each
# loose object is one request, and a whole build from one address looks like a crawl to the site's
# protection (2026-11-07: the address was banned).
set -uo pipefail
[ $# -ge 3 ] || { echo "usage : construire-archives.sh <arbre fluid-ng> <travail> <n°> [noble|jammy]..." >&2; exit 2; }
FLUIDNG=$(cd "$1" && pwd) || exit 2; DIR=$2; NO=$3; shift 3
[ $# -gt 0 ] || set -- noble jammy
declare -A seen=()
for dist in "$@"; do
    case $dist in
        noble|jammy) ;;
        *) echo "distribution inconnue : $dist" >&2; exit 2 ;;
    esac
    [ -z "${seen[$dist]:-}" ] || { echo "distribution demandée deux fois : $dist (un seul espace de travail par distribution)" >&2; exit 2; }
    seen[$dist]=1
done
DISTS=("$@")
C="$FLUIDNG/outils/conteneur"
# One suffix for every Debian version of the build, "+zcsng<n>" (docs/fabrication.md, 'Versions').
REV=$(cat "$FLUIDNG/sources/revision-zcsng" 2>/dev/null) || REV=
[[ $REV =~ ^[0-9]+$ ]] || { echo "sources/revision-zcsng : un entier attendu" >&2; exit 2; }

# The mode, from ZCSNG_SERIES or the memory.
case ${ZCSNG_SERIES:-} in
    ''|parallele|sequentiel) ;;
    *) echo "ZCSNG_SERIES : « parallele » ou « sequentiel » attendu, pas « $ZCSNG_SERIES »" >&2; exit 2 ;;
esac
SEUIL=${ZCSNG_SERIES_SEUIL_GIO:-24}
[[ $SEUIL =~ ^[0-9]+$ ]] || { echo "ZCSNG_SERIES_SEUIL_GIO : un entier attendu (Gio)" >&2; exit 2; }
mem=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null); [[ ${mem:-} =~ ^[0-9]+$ ]] || mem=0
gio=$(awk -v k="$mem" 'BEGIN { printf "%.1f", k / 1048576 }')
if [ ${#DISTS[@]} -lt 2 ]; then
    PAR=0; mode="une seule distribution"
elif [ -n "${ZCSNG_SERIES:-}" ]; then
    [ "$ZCSNG_SERIES" = parallele ] && PAR=1 || PAR=0; mode="ZCSNG_SERIES=$ZCSNG_SERIES"
elif [ "$mem" -ge $((SEUIL * 1048576)) ]; then
    PAR=1; mode="MemTotal $gio Gio, seuil $SEUIL Gio"
else
    PAR=0; mode="MemTotal $gio Gio, sous le seuil de $SEUIL Gio"
fi

miroir=()
if [ -n "${ZCSNG_MIROIR_GIT:-}" ]; then
    M=$(cd "$ZCSNG_MIROIR_GIT" && pwd) || exit 2
    [ -d "$M/Zimbra/zm-build.git" ] || { echo "$M/Zimbra/zm-build.git absent : pas un miroir de Zimbra" >&2; exit 2; }
    export ZCSNG_AMONT_GIT="$M/Zimbra"
    # junixsocket (kohlschutter) sort du miroir comme les dépôts Zimbra ; preparer-sources.sh ne le
    # touche pas (non patché, cloné par build.pl), seul construire-zcs.sh en a besoin via gh-ks.
    miroir=(-v "$M:/home/build/miroir:ro" \
            -e ZCSNG_GIT_ZIMBRA=/home/build/miroir/Zimbra \
            -e ZCSNG_GIT_KS=/home/build/miroir/kohlschutter)
fi

# The locks: descriptor 8 for noble, 9 for jammy, held until the script ends. Every command started
# below gets them closed (8>&- 9>&-).
command -v flock > /dev/null || { echo "flock absent (util-linux) : pas de verrou par distribution" >&2; exit 2; }
VERROUS=${XDG_RUNTIME_DIR:-/tmp}
for dist in "${DISTS[@]}"; do
    v="$VERROUS/zcsng-build-$dist.lock"
    case $dist in
        noble) fd=8; exec 8>> "$v" ;;
        jammy) fd=9; exec 9>> "$v" ;;
    esac || { echo "verrou $v : ouverture impossible" >&2; exit 2; }
    flock -n "$fd" || { echo "une construction $dist tourne déjà pour cet utilisateur (verrou $v)" >&2; exit 2; }
done
OUT=$(mkdir -p "$DIR" && cd "$DIR" && pwd) || exit 2
for dist in "${DISTS[@]}"; do rm -f "$OUT/$dist.fin" "$OUT/$dist.sortie"; done

# The images expected (ZCSNG_IMAGE_ATTENDUE_<DIST>): all checked here, before any preparation. IMAGE is
# what the container runs on: the tag, or the ID checked; ATTENDUE, the distributions that build no image.
declare -A IMAGE=() ATTENDUE=()
for dist in "${DISTS[@]}"; do
    IMAGE[$dist]=zcsng-build-$dist
    case $dist in
        noble) var=ZCSNG_IMAGE_ATTENDUE_NOBLE ;;
        jammy) var=ZCSNG_IMAGE_ATTENDUE_JAMMY ;;
    esac
    [ -n "${!var:-}" ] || continue
    want=${!var#sha256:}
    [[ $want =~ ^[0-9a-f]{12,64}$ ]] \
        || { echo "$var : un ID d'image attendu (12 à 64 chiffres hexadécimaux), pas « ${!var} »" >&2; exit 2; }
    got=$(podman image inspect --format '{{.Id}}' "zcsng-build-$dist" 2> /dev/null 8>&- 9>&-) \
        || { echo "$var=$want : pas d'image zcsng-build-$dist ; rien n'est construit" >&2; exit 2; }
    got=${got#sha256:}
    [[ $got =~ ^[0-9a-f]{64}$ ]] && [ "${got:0:${#want}}" = "$want" ] \
        || { echo "$var=$want : zcsng-build-$dist est l'image « $got » ; rien n'est construit" >&2; exit 2; }
    IMAGE[$dist]=$got; ATTENDUE[$dist]=1
    echo "$dist : image $got (zcsng-build-$dist, $var), pas reconstruite"
done

CUR=""            # the step running now (preparation or image build), in the background
declare -A RUN=() # distribution -> the subshell around its podman run
stop_all() { # stop_all <signal number>
    trap '' INT TERM HUP
    echo "arrêt : signal $1, arrêt des constructions en cours" >&2
    local dist i
    if [ -n "$CUR" ]; then kill -TERM "$CUR" 2> /dev/null; wait "$CUR" 2> /dev/null; fi
    for dist in "${!RUN[@]}"; do podman stop -t 20 "zcsng-build-$dist" > /dev/null 2>&1 8>&- 9>&-; done
    # A container still being created when the signal came escapes the first stop: stop again while its
    # podman run lives, then wait for it. One that outlives the tries is named, not waited for.
    for dist in "${!RUN[@]}"; do
        for i in $(seq 1 30); do
            kill -0 "${RUN[$dist]}" 2> /dev/null || break
            sleep 1
            podman stop -t 20 "zcsng-build-$dist" > /dev/null 2>&1 8>&- 9>&-
        done
        if kill -0 "${RUN[$dist]}" 2> /dev/null; then
            echo "zcsng-build-$dist ne s'arrête pas : podman stop zcsng-build-$dist à refaire" >&2
        else
            wait "${RUN[$dist]}" 2> /dev/null
        fi
    done
    for dist in "${DISTS[@]}"; do
        [ -s "$OUT/$dist.fin" ] || echo $((128 + $1)) > "$OUT/$dist.fin"
        echo "$dist : rc=$(cat "$OUT/$dist.fin")"
    done
    exit $((128 + $1))
}
trap 'stop_all 2' INT
trap 'stop_all 15' TERM
trap 'stop_all 1' HUP

step() { # step <command>...: in the background, waited for, so that a signal reaches the trap at once
    "$@" 8>&- 9>&- &
    CUR=$!
    wait "$CUR"
    local rc=$?
    CUR=""
    return $rc
}
prepare() { # prepare <dist>: the workspace and the image (none when expected); 1 in <dist>.fin on failure
    local dist=$1 file
    case $dist in
        noble) file=Containerfile.noble ;;
        jammy) file=Containerfile ;;
    esac
    step bash "$C/preparer-sources.sh" "$FLUIDNG" "$OUT/$dist" \
        && cp "$C/construire-zcs.sh" "$OUT/$dist/construire-zcs.sh" \
        && { [ -n "${ATTENDUE[$dist]:-}" ] || step podman build -q -t "zcsng-build-$dist" -f "$C/$file" "$C" > /dev/null; } \
        || { echo 1 > "$OUT/$dist.fin"; return 1; }
}
start() { # start <dist>: its container, in the background; the code goes to <dist>.fin
    local dist=$1
    # --init: bash as PID 1 would ignore SIGTERM, and stopping the unit would leave the
    # container running.
    ( podman run --rm --init --replace --name "zcsng-build-$dist" \
          --userns=keep-id:uid=1001,gid=1001 --network host \
          -e ZCSNG_BUILD_NO="$NO" -e ZCSNG_PKG_SUFFIX="+zcsng$REV" -v "$OUT/$dist:/home/build/w" ${miroir[@]+"${miroir[@]}"} "${IMAGE[$dist]}" \
          bash /home/build/w/construire-zcs.sh "$dist-$NO" > "$OUT/$dist.sortie" 2>&1 8>&- 9>&-
      echo $? > "$OUT/$dist.fin" ) &
    RUN[$dist]=$!
}
finish() { # finish <dist>: wait for its container, then copy what it printed
    local dist=$1
    wait "${RUN[$dist]}"
    unset "RUN[$dist]"
    cat "$OUT/$dist.sortie" 2> /dev/null
    echo "$dist : rc=$(cat "$OUT/$dist.fin" 2> /dev/null)"
}

if [ "$PAR" = 1 ]; then
    echo "séries : en parallèle ($mode)"
    for dist in "${DISTS[@]}"; do prepare "$dist"; done
    for dist in "${DISTS[@]}"; do [ -e "$OUT/$dist.fin" ] || start "$dist"; done
    for dist in "${DISTS[@]}"; do [ -z "${RUN[$dist]:-}" ] || finish "$dist"; done
else
    echo "séries : l'une après l'autre ($mode)"
    for dist in "${DISTS[@]}"; do
        prepare "$dist" || continue
        start "$dist"
        finish "$dist"
    done
fi

# On construit toutes les distributions demandées, puis on rend 1 si l'une a échoué : un code 0 sur une
# série ratée a déjà trompé un appelant (ga*.sh écrivant rc=0). Le détail reste dans <dist>.fin.
rc=0
for dist in "${DISTS[@]}"; do
    [ "$(cat "$OUT/$dist.fin" 2>/dev/null)" = 0 ] || { echo "$dist : échec (voir $OUT/$dist.fin)" >&2; rc=1; }
done
exit $rc
