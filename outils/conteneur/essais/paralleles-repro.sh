#!/bin/bash
# Test of the parallel series of construire-archives.sh, on the machine that is to build in parallel: one tree,
# one number, built twice, the series one after the other (FLUIDNG_SERIES=sequentiel) then together
# (FLUIDNG_SERIES=parallele), and the archives of each series compared. As the user who owns /srv/travail, in a
# screen of its own; one build at a time on the machine, so it waits for the other build screens first:
#
#   FLUIDNG_IMAGE_ATTENDUE_NOBLE=<ID> FLUIDNG_IMAGE_ATTENDUE_JAMMY=<ID> \
#     screen -S construction-paralleles bash <branche>/outils/conteneur/essais/paralleles-repro.sh <commit> <tar sha256> <number> [control]
#
# The two IDs (podman images): the images fluid-ng-build-noble and fluid-ng-build-jammy of the control's machine, copied
# here by podman save and load. Both builds run on them and build none (construire-archives.sh, "Images"): built
# again, an image comes out of a new apt-get, and the control would differ from the parallel build by its image.
# <branche>: the tree of this script, whose construire-archives.sh builds and comparer-archives.py compares.
# The tree built is /srv/travail/fluid-ng-<commit>.tar (git archive --prefix=fluid-ng-<commit>/ <commit>): its
# preparer-sources.sh, construire-zcs.sh, Containerfiles and sources/ are the ones used.
# <control>: a directory with <series>/BUILDS/ of the same commit and number built elsewhere (/srv/travail/ga<n°> by
# default), compared with the parallel build, reported without a criterion.
#
# /srv/travail/paralleles/ must not exist (rootless podman leaves files the user cannot remove: podman unshare
# rm -rf). It keeps fluid-ng-<commit>/, seq/ and par/ (the builds, both kept), seq.log and par.log, memoire-seq.txt
# and memoire-par.txt (a sample every 30 s), comparaison-<series>.txt and temoin-<series>.txt. The verdict, one line,
# goes to /srv/travail/paralleles.fin, the detail to /srv/travail/paralleles-resume.txt.
#
# Criteria: both builds whole (code 0, both .fin at 0) and in the mode asked; in parallel, both containers seen
# running together; for each series, comparer-archives.py without a difference between the two builds. Memory, to set
# FLUIDNG_SERIES_SEUIL_GIO: per container, the most anonymous memory (anon of its cgroup's memory.stat), its
# memory.peak (page cache included, so above the need) and the most RSS of its processes; for the machine, the
# lowest MemAvailable.
set -u
[ $# -ge 3 ] || { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
CM=$1; TS=$2; NUM=$3
T=/srv/travail
M=$T/miroir-git
P=$T/paralleles
R=$T/paralleles-resume.txt
TEMOIN=${4:-$T/ga$NUM}
ICI=$(cd "$(dirname "$0")" && pwd)
NOUVEAU=$(cd "$ICI/.." && pwd)/construire-archives.sh
CMP=$ICI/comparer-archives.py
SAMPLER=""
trap '[ -z "$SAMPLER" ] || kill "$SAMPLER" 2> /dev/null' EXIT
# A test already played keeps its verdict and its summary: a second launch stops before touching them.
[ ! -e "$P" ] || { echo "stop: $P already exists (erase it first: podman unshare rm -rf $P)"; exit 2; }
fin() { echo "$1" > "$T/paralleles.fin"; echo "$1" | tee -a "$R"; exit 0; }
note() { tee -a "$R"; }
cd "$T" || exit 1
rm -f paralleles.fin
: > "$R"
[[ $CM =~ ^[0-9a-f]{7,40}$ ]] || fin "stop: commit \"$CM\" unreadable"
[[ $NUM =~ ^[0-9]+$ ]] || fin "stop: number \"$NUM\" unreadable"
[ -f "$NOUVEAU" ] && [ -f "$CMP" ] && [ -f "$ICI/comparer-deb.py" ] \
    || fin "stop: construire-archives.sh, comparer-archives.py or comparer-deb.py missing from the test tree"
grep -q FLUIDNG_SERIES "$NOUVEAU" || fin "stop: $NOUVEAU does not know FLUIDNG_SERIES (not the branch tree)"
grep -q FLUIDNG_IMAGE_ATTENDUE_NOBLE "$NOUVEAU" || fin "stop: $NOUVEAU does not know FLUIDNG_IMAGE_ATTENDUE_NOBLE (not the branch tree)"
# The former names ZCSNG_IMAGE_ATTENDUE_<DIST>, read when the new ones are not set, until the next complete build.
IN=${FLUIDNG_IMAGE_ATTENDUE_NOBLE:-${ZCSNG_IMAGE_ATTENDUE_NOBLE:-}}
IJ=${FLUIDNG_IMAGE_ATTENDUE_JAMMY:-${ZCSNG_IMAGE_ATTENDUE_JAMMY:-}}
[ -n "$IN" ] && [ -n "$IJ" ] \
    || fin "stop: FLUIDNG_IMAGE_ATTENDUE_NOBLE and FLUIDNG_IMAGE_ATTENDUE_JAMMY expected, the IDs of the copied images (podman images)"
[ "$(sha256sum "fluid-ng-$CM.tar" 2> /dev/null | cut -d' ' -f1)" = "$TS" ] || fin "stop: fluid-ng-$CM.tar missing or of another hash than $TS"
[ -d "$M/Zimbra/zm-build.git" ] || fin "stop: $M/Zimbra/zm-build.git missing"
for c in python3 podman flock screen; do command -v "$c" > /dev/null || fin "stop: $c missing"; done
command -v dpkg-deb > /dev/null || command -v ar > /dev/null || fin "stop: neither dpkg-deb nor ar (comparer-deb.py)"
# One build at a time on the machine: any other build screen (not this one) is waited for.
while screen -ls 2> /dev/null | grep -v "${STY:-^$}" \
        | grep -qE '\.(rp[0-9]+|office|ga[0-9]+|construction[^[:space:]]*|passe-[^[:space:]]*|envoi-[^[:space:]]*)[[:space:]]'; do
    sleep 60
done
free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
[ "${free:-0}" -ge 50 ] || fin "stop: ${free:-?} G free under $T, 50 expected (two builds of both series, kept)"
mkdir "$P" && tar -C "$P" -xf "fluid-ng-$CM.tar" || fin "stop: extraction of fluid-ng-$CM.tar under $P failed"
Z=$P/fluid-ng-$CM
[ -d "$Z/outils/conteneur" ] || fin "stop: fluid-ng-$CM.tar does not hold fluid-ng-$CM/ (git archive prefix)"
{
    echo "== $(date '+%F %T') parallel series: fluid-ng-$CM, no. $NUM"
    echo "machine: $(hostname -s), $(nproc) cores, MemTotal $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) kB, kernel $(uname -r), $(podman --version 2>&1 | head -n 1)"
    echo "construire-archives.sh of the test: $(sha256sum "$NOUVEAU" | cut -d' ' -f1)"
    echo "images expected, none rebuilt: noble $IN, jammy $IJ"
    echo "comparer-archives.py : $(sha256sum "$CMP" | cut -d' ' -f1) ; comparer-deb.py : $(sha256sum "$ICI/comparer-deb.py" | cut -d' ' -f1)"
} | note

# --- Memory: one line every 30 s, "date time dispo=<kB> noble=<anon>/<peak>/<rss> jammy=..." (kB, "-" when
# the container is not running or the value cannot be read).
cgroup_of() { # cgroup_of <container>: the directory of its cgroup v2, from its first process
    local pid cg
    pid=$(podman inspect --format '{{.State.Pid}}' "$1" 2> /dev/null) || return 1
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    cg=$(awk -F: '$1 == "0" { print $3; exit }' "/proc/$pid/cgroup" 2> /dev/null)
    [ -n "$cg" ] && [ -d "/sys/fs/cgroup$cg" ] && echo "/sys/fs/cgroup$cg"
}
sample() { # sample <file>: until the test ends
    local s line cg anon peak rss p
    while kill -0 "$$" 2> /dev/null; do
        line="$(date '+%F %T') dispo=$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
        for s in noble jammy; do
            anon=-; peak=-; rss=-
            if cg=$(cgroup_of "fluid-ng-build-$s"); then
                anon=$(awk '$1 == "anon" { printf "%d", $2 / 1024 }' "$cg/memory.stat" 2> /dev/null); [ -n "$anon" ] || anon=-
                peak=$(awk '{ printf "%d", $1 / 1024 }' "$cg/memory.peak" 2> /dev/null); [ -n "$peak" ] || peak=-
                rss=$({ while read -r p; do awk '/^VmRSS:/ { print $2 }' "/proc/$p/status"; done < "$cg/cgroup.procs"; } 2> /dev/null \
                      | awk '{ t += $1 } END { print t + 0 }')
            fi
            line="$line $s=$anon/$peak/$rss"
        done
        echo "$line" >> "$1"
        sleep 30
    done
}
memory() { # memory <file>: the summary line
    awk '
        function g(k) { return sprintf("%.1f", k / 1048576) }
        { split($3, d, "="); if (n == 0 || d[2] + 0 < low) { low = d[2] + 0; when = $1 " " $2 }; n++; both = 1
          for (i = 4; i <= NF; i++) {
              split($i, kv, "="); split(kv[2], v, "/"); s = kv[1]
              if (v[3] == "-") { both = 0; continue }
              seen[s] = 1
              if (v[1] != "-" && v[1] + 0 > anon[s]) anon[s] = v[1] + 0
              if (v[1] != "-") hasanon[s] = 1
              if (v[2] != "-" && v[2] + 0 > peak[s]) peak[s] = v[2] + 0
              if (v[2] != "-") haspeak[s] = 1
              if (v[3] + 0 > rss[s]) rss[s] = v[3] + 0
          }
          if (both) together++ }
        END {
            printf "MemAvailable min %s GiB (%s)", g(low), when
            split("noble jammy", order, " ")
            for (j = 1; j <= 2; j++) {
                s = order[j]
                if (!(s in seen)) { printf " ; %s : never seen", s; continue }
                printf " ; %s : anon %s GiB, memory.peak %s GiB, RSS %s GiB", s, \
                    (s in hasanon) ? g(anon[s]) : "?", (s in haspeak) ? g(peak[s]) : "?", g(rss[s])
            }
            printf " ; %d samples, both together in %d\n", n, together + 0
        }' "$1"
}
hm() { printf '%d h %02d' $(($1 / 3600)) $(($1 % 3600 / 60)); }

# --- The two builds.
declare -A DUREE=()
build() { # build <seq|par> <FLUIDNG_SERIES> <the mode line expected>
    local d=$P/$1 t0 t1 rc nf jf
    sample "$P/memoire-$1.txt" & SAMPLER=$!
    t0=$(date +%s)
    echo "$1 : start $(date '+%F %T')" | note
    FLUIDNG_IMAGE_ATTENDUE_NOBLE=$IN FLUIDNG_IMAGE_ATTENDUE_JAMMY=$IJ FLUIDNG_MIROIR_GIT=$M FLUIDNG_SERIES=$2 \
        bash "$NOUVEAU" "$Z" "$d" "$NUM" noble jammy > "$P/$1.log" 2>&1
    rc=$?
    t1=$(date +%s)
    kill "$SAMPLER" 2> /dev/null; wait "$SAMPLER" 2> /dev/null; SAMPLER=""
    DUREE[$1]=$(hm $((t1 - t0)))
    nf=$(cat "$d/noble.fin" 2> /dev/null || echo absent); jf=$(cat "$d/jammy.fin" 2> /dev/null || echo absent)
    {
        echo "$1 : construire-archives code $rc, noble.fin=$nf, jammy.fin=$jf, in ${DUREE[$1]}"
        grep -m 1 '^series: ' "$P/$1.log"
        grep -E '^(noble|jammy): image [0-9a-f]{64} ' "$P/$1.log"
        echo "$1 : memory: $(memory "$P/memoire-$1.txt")"
    } | note
    [ "$rc$nf$jf" = 000 ] \
        || fin "stop $1: code $rc, noble.fin=$nf, jammy.fin=$jf, \"$(tail -n 1 "$P/$1.log" | cut -c1-200)\" (logs $d/<series>/<series>-$NUM.log, $P/$1.log)"
    [ "$(grep -cE '^(noble|jammy): image [0-9a-f]{64} \(fluid-ng-build-(noble|jammy), FLUIDNG_IMAGE_ATTENDUE_(NOBLE|JAMMY)\), not rebuilt$' "$P/$1.log")" = 2 ] \
        || fin "stop $1: the two images are not said \"not rebuilt\" ($P/$1.log)"
    grep -q "^series: $3 " "$P/$1.log" || fin "stop $1: not in \"$3\" mode ($(grep -m 1 '^series' "$P/$1.log"))"
}
build seq sequentiel "one after the other"
build par parallele "in parallel"
ensemble=$(memory "$P/memoire-par.txt" | sed -n 's/.*both together in \([0-9]*\)$/\1/p')
[ "${ensemble:-0}" -gt 0 ] || fin "stop par: the two containers are never seen together (memoire-par.txt)"

# --- The archives of each series, seq against par; the control against par, reported only.
ecarts=""
for s in noble jammy; do
    case $s in noble) u=UBUNTU24_64 ;; jammy) u=UBUNTU22_64 ;; esac
    a=$(find "$P/seq/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
    b=$(find "$P/par/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
    if [ "$(grep -c . <<< "$a")" != 1 ] || [ "$(grep -c . <<< "$b")" != 1 ]; then
        echo "$s : $(grep -c . <<< "$a") archive(s) GA_$NUM $u sequential, $(grep -c . <<< "$b") parallel" | note
        ecarts="$ecarts $s"; continue
    fi
    python3 -I "$CMP" "$a" "$b" "$P/cmp-$s" > "$P/comparaison-$s.txt" 2>&1
    c=$?
    { echo "$s, sequential against parallel (code $c):"; grep '^DIFF ' "$P/comparaison-$s.txt" | head -n 20 | cut -c1-300
      tail -n 1 "$P/comparaison-$s.txt"; } | note
    [ "$c" = 0 ] || ecarts="$ecarts $s"
    w=$(find "$TEMOIN/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null | head -n 1)
    if [ -n "$w" ]; then
        python3 -I "$CMP" "$w" "$b" "$P/temoin-cmp-$s" > "$P/temoin-$s.txt" 2>&1
        c=$?
        { echo "$s, control $w against parallel (code $c, no criterion):"; grep '^DIFF ' "$P/temoin-$s.txt" | head -n 10 | cut -c1-300
          tail -n 1 "$P/temoin-$s.txt"; } | note
    else
        echo "$s : no control under $TEMOIN/$s/BUILDS" | note
    fi
done
mp=$(memory "$P/memoire-par.txt" | cut -d';' -f1-3)
[ -z "$ecarts" ] || fin "DIFF$ecarts: sequential and parallel differ (see $R)"
fin "done $(date '+%F %T'): PASS, noble and jammy without a difference between sequential (${DUREE[seq]}) and parallel (${DUREE[par]}); parallel: $mp (see $R)"
