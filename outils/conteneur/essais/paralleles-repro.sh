#!/bin/bash
# Essay of the parallel series of construire-archives.sh, on the machine that is to build in parallel: one tree,
# one number, built twice, the series one after the other (ZCSNG_SERIES=sequentiel) then together
# (ZCSNG_SERIES=parallele), and the archives of each series compared. As the user who owns /srv/travail, in a
# screen of its own; one build at a time on the machine, so it waits for the other build screens first:
#
#   ZCSNG_IMAGE_ATTENDUE_NOBLE=<ID> ZCSNG_IMAGE_ATTENDUE_JAMMY=<ID> \
#     screen -S construction-paralleles bash <branche>/outils/conteneur/essais/paralleles-repro.sh <commit> <sha256 du tar> <n°> [témoin]
#
# The two IDs (podman images): the images zcsng-build-noble and zcsng-build-jammy of the witness's machine, copied
# here by podman save and load. Both builds run on them and build none (construire-archives.sh, « Images »): built
# again, an image comes out of a new apt-get, and the witness would differ from the parallel build by its image.
# <branche>: the tree of this script, whose construire-archives.sh builds and comparer-archives.py compares.
# The tree built is /srv/travail/fluid-ng-<commit>.tar (git archive --prefix=fluid-ng-<commit>/ <commit>): its
# preparer-sources.sh, construire-zcs.sh, Containerfiles and sources/ are the ones used.
# <témoin>: a directory with <série>/BUILDS/ of the same commit and number built elsewhere (/srv/travail/ga<n°> by
# default), compared with the parallel build, reported without a criterion.
#
# /srv/travail/paralleles/ must not exist (rootless podman leaves files the user cannot remove: podman unshare
# rm -rf). It keeps fluid-ng-<commit>/, seq/ and par/ (the builds, both kept), seq.log and par.log, memoire-seq.txt
# and memoire-par.txt (a sample every 30 s), comparaison-<série>.txt and temoin-<série>.txt. The verdict, one line,
# goes to /srv/travail/paralleles.fin, the detail to /srv/travail/paralleles-resume.txt.
#
# Criteria: both builds whole (code 0, both .fin at 0) and in the mode asked; in parallel, both containers seen
# running together; for each series, comparer-archives.py without gap between the two builds. Memory, to set
# ZCSNG_SERIES_SEUIL_GIO: per container, the most anonymous memory (anon of its cgroup's memory.stat), its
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
# An essay already played keeps its verdict and its summary: a second launch stops before touching them.
[ ! -e "$P" ] || { echo "arrêt : $P existe déjà (à effacer d'abord : podman unshare rm -rf $P)"; exit 2; }
fin() { echo "$1" > "$T/paralleles.fin"; echo "$1" | tee -a "$R"; exit 0; }
note() { tee -a "$R"; }
cd "$T" || exit 1
rm -f paralleles.fin
: > "$R"
[[ $CM =~ ^[0-9a-f]{7,40}$ ]] || fin "arrêt : commit « $CM » illisible"
[[ $NUM =~ ^[0-9]+$ ]] || fin "arrêt : numéro « $NUM » illisible"
[ -f "$NOUVEAU" ] && [ -f "$CMP" ] && [ -f "$ICI/comparer-deb.py" ] \
    || fin "arrêt : construire-archives.sh, comparer-archives.py ou comparer-deb.py absent de l'arbre de l'essai"
grep -q ZCSNG_SERIES "$NOUVEAU" || fin "arrêt : $NOUVEAU ne connaît pas ZCSNG_SERIES (pas l'arbre de la branche)"
grep -q ZCSNG_IMAGE_ATTENDUE_NOBLE "$NOUVEAU" || fin "arrêt : $NOUVEAU ne connaît pas ZCSNG_IMAGE_ATTENDUE_NOBLE (pas l'arbre de la branche)"
IN=${ZCSNG_IMAGE_ATTENDUE_NOBLE:-}; IJ=${ZCSNG_IMAGE_ATTENDUE_JAMMY:-}
[ -n "$IN" ] && [ -n "$IJ" ] \
    || fin "arrêt : ZCSNG_IMAGE_ATTENDUE_NOBLE et ZCSNG_IMAGE_ATTENDUE_JAMMY attendus, les ID des images copiées (podman images)"
[ "$(sha256sum "fluid-ng-$CM.tar" 2> /dev/null | cut -d' ' -f1)" = "$TS" ] || fin "arrêt : fluid-ng-$CM.tar absent ou d'une autre empreinte que $TS"
[ -d "$M/Zimbra/zm-build.git" ] || fin "arrêt : $M/Zimbra/zm-build.git absent"
for c in python3 podman flock screen; do command -v "$c" > /dev/null || fin "arrêt : $c absent"; done
command -v dpkg-deb > /dev/null || command -v ar > /dev/null || fin "arrêt : ni dpkg-deb ni ar (comparer-deb.py)"
# One build at a time on the machine: any other build screen (not this one) is waited for.
while screen -ls 2> /dev/null | grep -v "${STY:-^$}" \
        | grep -qE '\.(rp[0-9]+|office|ga[0-9]+|construction[^[:space:]]*|passe-[^[:space:]]*|envoi-[^[:space:]]*)[[:space:]]'; do
    sleep 60
done
free=$(df --output=avail -BG "$T" | tail -1 | tr -dc 0-9)
[ "${free:-0}" -ge 50 ] || fin "arrêt : ${free:-?} G libres sous $T, 50 attendus (deux constructions des deux séries, gardées)"
mkdir "$P" && tar -C "$P" -xf "fluid-ng-$CM.tar" || fin "arrêt : extraction de fluid-ng-$CM.tar sous $P"
Z=$P/fluid-ng-$CM
[ -d "$Z/outils/conteneur" ] || fin "arrêt : fluid-ng-$CM.tar ne porte pas fluid-ng-$CM/ (préfixe du git archive)"
{
    echo "== $(date '+%F %T') séries en parallèle : fluid-ng-$CM, n° $NUM"
    echo "machine : $(hostname -s), $(nproc) cœurs, MemTotal $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) kB, noyau $(uname -r), $(podman --version 2>&1 | head -n 1)"
    echo "construire-archives.sh de l'essai : $(sha256sum "$NOUVEAU" | cut -d' ' -f1)"
    echo "images attendues, aucune reconstruite : noble $IN, jammy $IJ"
    echo "comparer-archives.py : $(sha256sum "$CMP" | cut -d' ' -f1) ; comparer-deb.py : $(sha256sum "$ICI/comparer-deb.py" | cut -d' ' -f1)"
} | note

# --- Memory: one line every 30 s, « date time dispo=<kB> noble=<anon>/<peak>/<rss> jammy=… » (kB, « - » when
# the container is not running or the value cannot be read).
cgroup_of() { # cgroup_of <container>: the directory of its cgroup v2, from its first process
    local pid cg
    pid=$(podman inspect --format '{{.State.Pid}}' "$1" 2> /dev/null) || return 1
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    cg=$(awk -F: '$1 == "0" { print $3; exit }' "/proc/$pid/cgroup" 2> /dev/null)
    [ -n "$cg" ] && [ -d "/sys/fs/cgroup$cg" ] && echo "/sys/fs/cgroup$cg"
}
sample() { # sample <file>: until the essay ends
    local s line cg anon peak rss p
    while kill -0 "$$" 2> /dev/null; do
        line="$(date '+%F %T') dispo=$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
        for s in noble jammy; do
            anon=-; peak=-; rss=-
            if cg=$(cgroup_of "zcsng-build-$s"); then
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
            printf "MemAvailable mini %s Gio (%s)", g(low), when
            split("noble jammy", order, " ")
            for (j = 1; j <= 2; j++) {
                s = order[j]
                if (!(s in seen)) { printf " ; %s : jamais vu", s; continue }
                printf " ; %s : anon %s Gio, memory.peak %s Gio, RSS %s Gio", s, \
                    (s in hasanon) ? g(anon[s]) : "?", (s in haspeak) ? g(peak[s]) : "?", g(rss[s])
            }
            printf " ; %d échantillons, les deux ensemble dans %d\n", n, together + 0
        }' "$1"
}
hm() { printf '%d h %02d' $(($1 / 3600)) $(($1 % 3600 / 60)); }

# --- The two builds.
declare -A DUREE=()
build() { # build <seq|par> <ZCSNG_SERIES> <the mode line expected>
    local d=$P/$1 t0 t1 rc nf jf
    sample "$P/memoire-$1.txt" & SAMPLER=$!
    t0=$(date +%s)
    echo "$1 : début $(date '+%F %T')" | note
    ZCSNG_IMAGE_ATTENDUE_NOBLE=$IN ZCSNG_IMAGE_ATTENDUE_JAMMY=$IJ ZCSNG_MIROIR_GIT=$M ZCSNG_SERIES=$2 \
        bash "$NOUVEAU" "$Z" "$d" "$NUM" noble jammy > "$P/$1.log" 2>&1
    rc=$?
    t1=$(date +%s)
    kill "$SAMPLER" 2> /dev/null; wait "$SAMPLER" 2> /dev/null; SAMPLER=""
    DUREE[$1]=$(hm $((t1 - t0)))
    nf=$(cat "$d/noble.fin" 2> /dev/null || echo absent); jf=$(cat "$d/jammy.fin" 2> /dev/null || echo absent)
    {
        echo "$1 : construire-archives code $rc, noble.fin=$nf, jammy.fin=$jf, en ${DUREE[$1]}"
        grep -m 1 '^séries : ' "$P/$1.log"
        grep -E '^(noble|jammy) : image [0-9a-f]{64} ' "$P/$1.log"
        echo "$1 : mémoire : $(memory "$P/memoire-$1.txt")"
    } | note
    [ "$rc$nf$jf" = 000 ] \
        || fin "arrêt $1 : code $rc, noble.fin=$nf, jammy.fin=$jf, « $(tail -n 1 "$P/$1.log" | cut -c1-200) » (journaux $d/<série>/<série>-$NUM.log, $P/$1.log)"
    [ "$(grep -cE '^(noble|jammy) : image [0-9a-f]{64} \(zcsng-build-(noble|jammy), ZCSNG_IMAGE_ATTENDUE_(NOBLE|JAMMY)\), pas reconstruite$' "$P/$1.log")" = 2 ] \
        || fin "arrêt $1 : les deux images ne sont pas dites « pas reconstruite » ($P/$1.log)"
    grep -q "^séries : $3 " "$P/$1.log" || fin "arrêt $1 : pas en « $3 » ($(grep -m 1 '^séries' "$P/$1.log"))"
}
build seq sequentiel "l'une après l'autre"
build par parallele "en parallèle"
ensemble=$(memory "$P/memoire-par.txt" | sed -n 's/.*les deux ensemble dans \([0-9]*\)$/\1/p')
[ "${ensemble:-0}" -gt 0 ] || fin "arrêt par : les deux conteneurs ne sont jamais vus ensemble (memoire-par.txt)"

# --- The archives of each series, seq against par; the witness against par, reported only.
ecarts=""
for s in noble jammy; do
    case $s in noble) u=UBUNTU24_64 ;; jammy) u=UBUNTU22_64 ;; esac
    a=$(find "$P/seq/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
    b=$(find "$P/par/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null)
    if [ "$(grep -c . <<< "$a")" != 1 ] || [ "$(grep -c . <<< "$b")" != 1 ]; then
        echo "$s : $(grep -c . <<< "$a") archive(s) GA_$NUM $u en séquentiel, $(grep -c . <<< "$b") en parallèle" | note
        ecarts="$ecarts $s"; continue
    fi
    python3 -I "$CMP" "$a" "$b" "$P/cmp-$s" > "$P/comparaison-$s.txt" 2>&1
    c=$?
    { echo "$s, séquentiel contre parallèle (code $c) :"; grep '^ÉCART ' "$P/comparaison-$s.txt" | head -n 20 | cut -c1-300
      tail -n 1 "$P/comparaison-$s.txt"; } | note
    [ "$c" = 0 ] || ecarts="$ecarts $s"
    w=$(find "$TEMOIN/$s/BUILDS" -name "zcs-10.1.21_GA_$NUM.$u.*.tgz" 2> /dev/null | head -n 1)
    if [ -n "$w" ]; then
        python3 -I "$CMP" "$w" "$b" "$P/temoin-cmp-$s" > "$P/temoin-$s.txt" 2>&1
        c=$?
        { echo "$s, témoin $w contre parallèle (code $c, sans critère) :"; grep '^ÉCART ' "$P/temoin-$s.txt" | head -n 10 | cut -c1-300
          tail -n 1 "$P/temoin-$s.txt"; } | note
    else
        echo "$s : pas de témoin sous $TEMOIN/$s/BUILDS" | note
    fi
done
mp=$(memory "$P/memoire-par.txt" | cut -d';' -f1-3)
[ -z "$ecarts" ] || fin "ÉCART$ecarts : séquentiel et parallèle diffèrent (voir $R)"
fin "fini $(date '+%F %T') : CONFORME, noble et jammy sans écart entre séquentiel (${DUREE[seq]}) et parallèle (${DUREE[par]}) ; parallèle : $mp (voir $R)"
