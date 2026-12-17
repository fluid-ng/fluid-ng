#!/bin/bash
# Bench of the series of construire-archives.sh: parallel and sequential, the memory threshold, a failed series,
# signals during the builds and during the preparation, repeated distributions, the lock, the images expected
# (FLUIDNG_IMAGE_ATTENDUE_<DIST>), the environment given to the containers and to the preparation, and the former
# names of the settings (ZCSNG_SERIES and the others), read after the new ones. Nothing is built: a fake
# podman and a fake preparer-sources.sh write what they do in a journal, with the time. The real preparer-sources.sh
# is asked only for the address it clones from (a clone that fails).
#
#   bash outils/conteneur/essais/series-paralleles.sh
#
# Needs bash, flock (util-linux), python3 and coreutils: a container of the bench image does. One line per check,
# "ok ..." or "FAIL ...", then "series-paralleles : N ok, M FAIL"; code 0 only without FAIL.
set -u
for v in ZCSNG_SERIES ZCSNG_SERIES_SEUIL_GIO ZCSNG_MIROIR_GIT ZCSNG_IMAGE_ATTENDUE_NOBLE ZCSNG_IMAGE_ATTENDUE_JAMMY \
         ZCSNG_AMONT_GIT ZCSNG_GIT_ZIMBRA ZCSNG_GIT_KS ZCSNG_BUILD_NO; do
    unset "$v" "FLUIDNG_${v#*_}"
done
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/construire-archives.sh
[ -f "$SCRIPT" ] || { echo "FAIL $SCRIPT missing"; exit 1; }
for c in flock python3; do command -v "$c" > /dev/null || { echo "FAIL $c missing"; exit 1; }; done
B=$(mktemp -d) || exit 1
trap 'rm -rf "${B:?}"' EXIT
A=$B/arbre; E=$B/etat; W=$B/travail; J=$E/journal
mkdir -p "$A/sources" "$A/outils/conteneur" "$B/bin" "$B/verrous"
echo 1 > "$A/sources/revision-zcsng"
: > "$A/outils/conteneur/Containerfile"; : > "$A/outils/conteneur/Containerfile.noble"
echo 'exit 0' > "$A/outils/conteneur/construire-zcs.sh"

# The fake preparation: preparer-sources.sh <tree> <workspace>.
cat > "$A/outils/conteneur/preparer-sources.sh" <<'EOF'
d=$(basename "$2")
now() { date +%s.%N; }
# A lock's descriptor seen here is a leak (by its target: under Rosetta, 7 to 10 are the translator's).
ls -l /proc/$$/fd | grep -q '\.lock$' && echo "$(now) fuite prep-$d" >> "$BANC_ETAT/journal"
echo "$(now) prep-debut $d" >> "$BANC_ETAT/journal"
echo "$(now) prep-amont $d ${FLUIDNG_AMONT_GIT:-none} ${ZCSNG_AMONT_GIT:-none}" >> "$BANC_ETAT/journal"
[ -e "$BANC_ETAT/echec-prep-$d" ] && { echo "$(now) prep-echec $d" >> "$BANC_ETAT/journal"; exit 1; }
sleep "$(cat "$BANC_ETAT/prep-duree" 2> /dev/null || echo 0.1)"
mkdir -p "$2"
echo "$(now) prep-fin $d" >> "$BANC_ETAT/journal"
EOF
# The fake podman: build, image inspect (the ID in image-<dist>, "image not known" without it), run (notes the
# image it runs on, sleeps duree-<dist>, exits code-<dist>, stops on TERM) and stop (TERM to the run).
cat > "$B/bin/podman" <<'EOF'
#!/bin/bash
now() { date +%s.%N; }
opt() { local want=$1 prev="" a; shift; for a in "$@"; do [ "$prev" = "$want" ] && { echo "$a"; return; }; prev=$a; done; }
ls -l /proc/$$/fd | grep -q '\.lock$' && echo "$(now) fuite podman-$1" >> "$BANC_ETAT/journal"
case $1 in
    build)
        d=$(opt -t "$@"); d=${d#fluid-ng-build-}
        echo "$(now) build-debut $d" >> "$BANC_ETAT/journal"
        [ -e "$BANC_ETAT/echec-build-$d" ] && exit 1
        sleep 0.05; echo "$(now) build-fin $d" >> "$BANC_ETAT/journal"; echo 0123456789ab ;;
    image)
        [ "${2:-}" = inspect ] || { echo "$(now) inattendu $*" >> "$BANC_ETAT/journal"; exit 1; }
        d=${*: -1}; d=${d#fluid-ng-build-}
        echo "$(now) inspect $d" >> "$BANC_ETAT/journal"
        [ -e "$BANC_ETAT/image-$d" ] || { echo "Error: fluid-ng-build-$d: image not known" >&2; exit 125; }
        cat "$BANC_ETAT/image-$d" ;;
    run)
        d=$(opt --name "$@"); d=${d#fluid-ng-build-}
        # The image: the argument just before the command (bash).
        img=""; prev=""; for a in "$@"; do [ "$a" = bash ] && { img=$prev; break; }; prev=$a; done
        echo "$(now) run-image $d $img" >> "$BANC_ETAT/journal"
        # The environment given to the container: every value after -e.
        e=""; prev=""; for a in "$@"; do [ "$prev" = -e ] && e="$e $a"; prev=$a; done
        echo "$(now) run-env $d$e" >> "$BANC_ETAT/journal"
        # creation-<dist>: the seconds before the container exists (podman stop finds nothing until then)
        echo "$(now) run-lance $d" >> "$BANC_ETAT/journal"
        sleep "$(cat "$BANC_ETAT/creation-$d" 2> /dev/null || echo 0)"
        echo $$ > "$BANC_ETAT/run-$d.pid"
        echo "$(now) run-debut $d" >> "$BANC_ETAT/journal"
        trap 'echo "$(now) run-arret $d" >> "$BANC_ETAT/journal"; kill "$s" 2> /dev/null; exit 143' TERM
        sleep "$(cat "$BANC_ETAT/duree-$d" 2> /dev/null || echo 0.5)" & s=$!
        wait "$s"
        c=$(cat "$BANC_ETAT/code-$d" 2> /dev/null || echo 0)
        echo "container output $d"; echo "FIN rc=$c"
        echo "$(now) run-fin $d" >> "$BANC_ETAT/journal"
        exit "$c" ;;
    stop)
        shift; [ "${1:-}" = -t ] && shift 2
        for n in "$@"; do
            d=${n#fluid-ng-build-}; echo "$(now) stop $d" >> "$BANC_ETAT/journal"
            p=$(cat "$BANC_ETAT/run-$d.pid" 2> /dev/null) || { echo "$(now) stop-sans-conteneur $d" >> "$BANC_ETAT/journal"; continue; }
            kill -TERM "$p" 2> /dev/null
        done ;;
    *) echo "$(now) inattendu $*" >> "$BANC_ETAT/journal"; exit 1 ;;
esac
EOF
chmod +x "$B/bin/podman"

ok=0; ko=0
check() { # check <label> <command>...
    if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "FAIL $1"; ko=$((ko + 1)); fi
}
reset() { # reset [file=value]...: a fresh state, then the behaviour of the fakes
    local kv
    rm -rf "${E:?}" "${W:?}"; mkdir -p "$E"; : > "$J"
    for kv in "$@"; do echo "${kv#*=}" > "$E/${kv%%=*}"; done
}
run() { # run [VAR=value]... -- <distributions>...: the script in the foreground; RC, $B/out, $B/err
    local vars=()
    while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
    env PATH="$B/bin:$PATH" BANC_ETAT="$E" XDG_RUNTIME_DIR="$B/verrous" ${vars[@]+"${vars[@]}"} \
        bash "$SCRIPT" "$A" "$W" 95 "$@" > "$B/out" 2> "$B/err"
    RC=$?
}
# A job put in the background by bash starts with SIGINT ignored, and a signal ignored at entry cannot be
# trapped: the launcher gives the script SIGINT back, as a command typed in a terminal has it, in a process
# group of its own (the bench's "Ctrl-C" goes to that group).
LAUNCH='import os, signal, sys
signal.signal(signal.SIGINT, signal.SIG_DFL)
os.setsid()
os.execvp(sys.argv[1], sys.argv[1:])'
start_bg() { # start_bg [VAR=value]... -- <distributions>...: the script in its own process group; PID
    local vars=()
    while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
    python3 -I -c "$LAUNCH" env PATH="$B/bin:$PATH" BANC_ETAT="$E" XDG_RUNTIME_DIR="$B/verrous" \
        ${vars[@]+"${vars[@]}"} bash "$SCRIPT" "$A" "$W" 95 "$@" > "$B/out" 2> "$B/err" &
    PID=$!
}
wait_bg() { # wait_bg: the script's code in RC, killed after 20 s; T, the seconds it took after the signal
    local t0 dog
    t0=$(date +%s.%N)
    ( sleep 20; kill -KILL -- -"$PID" 2> /dev/null ) & dog=$!
    wait "$PID"; RC=$?
    kill "$dog" 2> /dev/null; wait "$dog" 2> /dev/null
    T=$(awk -v a="$t0" -v b="$(date +%s.%N)" 'BEGIN { printf "%.1f", b - a }')
}
until_seen() { # until_seen <event> <dist>: up to 10 s
    local i
    for i in $(seq 1 100); do ev "$1" "$2" > /dev/null && return 0; sleep 0.1; done
    return 1
}
ev() { awk -v e="$1" -v d="$2" '$2 == e && $3 == d { print $1; f = 1; exit } END { exit !f }' "$J"; }
before() { # before <event> <dist> <event> <dist>: the first happened before the second
    local a b
    a=$(ev "$1" "$2") && b=$(ev "$3" "$4") && awk -v a="$a" -v b="$b" 'BEGIN { exit !(a < b) }'
}
none() { ! grep -qE "$1" "$J"; }
image_of() { awk -v d="$1" '$2 == "run-image" && $3 == d { print $4; exit }' "$J"; }
env_of() { # env_of <dist>: the NAME=value given by -e to its container, sorted, on one line
    awk -v d="$1" '$2 == "run-env" && $3 == d { for (i = 4; i <= NF; i++) print $i; exit }' "$J" \
        | LC_ALL=C sort | tr '\n' ' '
}
# amont_of <dist>: what its preparation got, FLUIDNG_AMONT_GIT then ZCSNG_AMONT_GIT ("none" when unset)
amont_of() { awk -v d="$1" '$2 == "prep-amont" && $3 == d { print $4, $5; exit }' "$J"; }
fin_is() { [ "$(cat "$W/$1.fin" 2> /dev/null)" = "$2" ]; }
out_has() { grep -qF -- "$1" "$B/out"; }
err_has() { grep -qF -- "$1" "$B/err"; }
line_of() { grep -nF -- "$1" "$B/out" | head -n 1 | cut -d: -f1; }
in_order() { # in_order <text>...: each line of the output after the previous one
    local prev=0 n t
    for t in "$@"; do n=$(line_of "$t"); [ -n "$n" ] && [ "$n" -gt "$prev" ] || return 1; prev=$n; done
}
gone() { # gone <dist>: its fake run is no longer alive
    local p
    p=$(cat "$E/run-$1.pid" 2> /dev/null) || return 0
    ! kill -0 "$p" 2> /dev/null
}
lock_free() { flock -n "$B/verrous/fluid-ng-build-$1.lock" true; }
lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a < b) }'; }

# 1. Parallel: both containers run together; preparations and image builds one after the other, before them.
reset duree-noble=1.5 duree-jammy=1.5
run FLUIDNG_SERIES=parallele -- noble jammy
check "parallel: code 0" [ "$RC" = 0 ]
check "parallel: noble.fin 0, jammy.fin 0" eval 'fin_is noble 0 && fin_is jammy 0'
check "parallel: mode line" out_has "series: in parallel (FLUIDNG_SERIES=parallele)"
check "parallel: the two containers run together" \
    eval 'before run-debut jammy run-fin noble && before run-debut noble run-fin jammy'
check "parallel: preparation and image of noble before the preparation of jammy" \
    eval 'before prep-fin noble prep-debut jammy && before build-fin noble prep-debut jammy'
check "parallel: everything is prepared before the first container" before build-fin jammy run-debut noble
check "parallel: outputs copied in order, then the codes" \
    in_order "container output noble" "noble: rc=0" "container output jammy" "jammy: rc=0"
check "parallel: <dist>.sortie written" eval 'grep -q "FIN rc=0" "$W/noble.sortie" && grep -q "FIN rc=0" "$W/jammy.sortie"'
check "parallel: no lock descriptor in podman nor in the preparation" none ' fuite '
check "parallel: locks free at the end" eval 'lock_free noble && lock_free jammy'
check "parallel, without FLUIDNG_IMAGE_ATTENDUE: both images built, none inspected, the container on the tag" \
    eval 'ev build-fin noble > /dev/null && ev build-fin jammy > /dev/null && none " inspect " \
          && [ "$(image_of noble)" = fluid-ng-build-noble ] && [ "$(image_of jammy)" = fluid-ng-build-jammy ]'

# 2. Sequential, forced: one container after the other, in the order of the existing script.
reset duree-noble=0.5 duree-jammy=0.5
run FLUIDNG_SERIES=sequentiel FLUIDNG_SERIES_SEUIL_GIO=0 -- noble jammy
check "sequential: code 0" [ "$RC" = 0 ]
check "sequential: mode line" out_has "series: one after the other (FLUIDNG_SERIES=sequentiel)"
check "sequential: jammy prepared after noble ends" before run-fin noble prep-debut jammy
check "sequential: outputs in order" \
    in_order "container output noble" "noble: rc=0" "container output jammy" "jammy: rc=0"

# 3. The memory threshold, and the values refused.
reset duree-noble=0.3 duree-jammy=0.3
run FLUIDNG_SERIES_SEUIL_GIO=0 -- noble jammy
check "threshold 0: in parallel, MemTotal read" \
    eval 'out_has "series: in parallel (MemTotal " && out_has " GiB, threshold 0 GiB)" && before run-debut jammy run-fin noble'
reset duree-noble=0.3 duree-jammy=0.3
run FLUIDNG_SERIES_SEUIL_GIO=100000 -- noble jammy
check "threshold 100000: one after the other" \
    eval 'out_has "below the threshold of 100000 GiB)" && before run-fin noble run-debut jammy'
mem=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
if [ "$mem" -lt $((24 * 1048576)) ]; then
    reset; run -- noble jammy
    check "default threshold: 24 GiB" out_has "below the threshold of 24 GiB)"
fi
reset; run FLUIDNG_SERIES=parallele -- noble
UNE="series: one after the other (a single distribution)"
check "a single distribution: no parallel" eval '[ "$RC" = 0 ] && out_has "$UNE"'
reset; run FLUIDNG_SERIES=ensemble -- noble jammy
check "FLUIDNG_SERIES=ensemble: code 2, nothing started" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && err_has "FLUIDNG_SERIES"'
reset; run FLUIDNG_SERIES_SEUIL_GIO=4x -- noble jammy
check "FLUIDNG_SERIES_SEUIL_GIO=4x: code 2, nothing started" eval '[ "$RC" = 2 ] && [ ! -s "$J" ]'

# 4. A failed series: the other one goes to its end, both codes are kept, the script says 1.
reset duree-noble=1.5 duree-jammy=0.2 code-jammy=3
run FLUIDNG_SERIES=parallele -- noble jammy
check "jammy fails (parallel): code 1" [ "$RC" = 1 ]
check "jammy fails (parallel): noble.fin 0, jammy.fin 3" eval 'fin_is noble 0 && fin_is jammy 3'
check "jammy fails (parallel): noble goes to the end, nothing is stopped" \
    eval 'ev run-fin noble > /dev/null && none " (stop|run-arret) "'
check "jammy fails (parallel): failure named" err_has "jammy: failed"
reset duree-noble=0.2 duree-jammy=0.2 code-noble=4
run FLUIDNG_SERIES=sequentiel -- noble jammy
check "noble fails (sequential): jammy is built anyway, code 1" \
    eval '[ "$RC" = 1 ] && fin_is noble 4 && fin_is jammy 0'
reset echec-prep-noble=1 duree-jammy=0.2
run FLUIDNG_SERIES=parallele -- noble jammy
check "noble preparation fails: noble.fin 1, no noble container, jammy built, code 1" \
    eval '[ "$RC" = 1 ] && fin_is noble 1 && fin_is jammy 0 && ! ev run-debut noble > /dev/null'
reset echec-build-jammy=1 duree-noble=0.2
run FLUIDNG_SERIES=parallele -- noble jammy
check "jammy image fails: jammy.fin 1, no jammy container, noble built, code 1" \
    eval '[ "$RC" = 1 ] && fin_is jammy 1 && fin_is noble 0 && ! ev run-debut jammy > /dev/null'

# 5. Signals while both containers run: TERM to the script alone, INT to its whole group (a Ctrl-C), HUP to
#    the script alone. Both containers are stopped by name. Sent to the group, INT also reaches podman run
#    itself (in its subshell, it runs in the foreground): the fake dies of it, the real one passes it to the
#    container.
for s in TERM:main:143 INT:groupe:130 HUP:main:129; do
    sig=${s%%:*}; to=${s#*:}; to=${to%%:*}; code=${s##*:}
    reset duree-noble=30 duree-jammy=30
    start_bg FLUIDNG_SERIES=parallele -- noble jammy
    if until_seen run-debut noble && until_seen run-debut jammy; then
        if [ "$to" = groupe ]; then kill -"$sig" -- -"$PID"; else kill -"$sig" "$PID"; fi
        wait_bg
        check "$sig ($to): code $code, in ${T} s" eval '[ "$RC" = "$code" ] && lt "$T" 10'
        check "$sig ($to): both containers stopped by name" eval 'ev stop noble > /dev/null && ev stop jammy > /dev/null'
        [ "$to" = groupe ] || check "$sig ($to): the stop by name ran for both" \
            eval 'ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null'
        check "$sig ($to): no container is left" eval 'gone noble && gone jammy'
        check "$sig ($to): noble.fin and jammy.fin written, not zero" \
            eval '[ -s "$W/noble.fin" ] && [ -s "$W/jammy.fin" ] && ! fin_is noble 0 && ! fin_is jammy 0'
        check "$sig ($to): locks free" eval 'lock_free noble && lock_free jammy'
    else
        echo "FAIL $sig ($to): the two containers did not start"; ko=$((ko + 1))
        kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
    fi
done

# 5b. TERM while the containers are still being created: the first podman stop finds nothing, the next ones
#     stop them once they exist.
reset duree-noble=30 duree-jammy=30 creation-noble=2 creation-jammy=2
start_bg FLUIDNG_SERIES=parallele -- noble jammy
if until_seen run-lance noble && until_seen run-lance jammy; then
    kill -TERM "$PID"; wait_bg
    check "TERM during creation: code 143, in ${T} s" eval '[ "$RC" = 143 ] && lt "$T" 10'
    check "TERM during creation: first stop without container, then stop of both" \
        eval 'ev stop-sans-conteneur noble > /dev/null && ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null'
    check "TERM during creation: no container is left" eval 'gone noble && gone jammy'
else
    echo "FAIL TERM during creation: the containers did not start"; ko=$((ko + 1))
    kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
fi

# 6. A signal during the preparation of noble, before any podman run: nothing starts, the preparation is
#    stopped, both .fin are written.
for s in TERM:main:143 INT:groupe:130; do
    sig=${s%%:*}; to=${s#*:}; to=${to%%:*}; code=${s##*:}
    reset prep-duree=4
    start_bg FLUIDNG_SERIES=parallele -- noble jammy
    if until_seen prep-debut noble; then
        if [ "$to" = groupe ]; then kill -"$sig" -- -"$PID"; else kill -"$sig" "$PID"; fi
        wait_bg
        check "$sig ($to) during the preparation: code $code, in ${T} s" eval '[ "$RC" = "$code" ] && lt "$T" 3'
        check "$sig ($to) during the preparation: neither image nor container" none ' (build-debut|run-debut|stop) '
        check "$sig ($to) during the preparation: noble.fin and jammy.fin at $code" eval 'fin_is noble "$code" && fin_is jammy "$code"'
        sleep 4.5
        check "$sig ($to) during the preparation: the preparation is stopped" eval '! ev prep-fin noble > /dev/null'
    else
        echo "FAIL $sig ($to): the preparation did not start"; ko=$((ko + 1))
        kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
    fi
done

# 7. Repeated or unknown distributions: code 2, nothing done.
reset; run -- noble noble
check "noble noble: code 2, nothing done" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "twice: noble"'
reset; run -- noble focal
check "noble focal: code 2, nothing done" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "unknown distribution: focal"'

# 8. The lock: a build of noble already running for this user refuses the second one, before anything.
reset
flock -o "$B/verrous/fluid-ng-build-noble.lock" sleep 30 & holder=$!
for i in $(seq 1 50); do lock_free noble || break; sleep 0.1; done
run FLUIDNG_SERIES=parallele -- jammy noble
check "noble lock held: code 2, nothing done" \
    eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "a noble build is already running"'
kill "$holder" 2> /dev/null; wait "$holder" 2> /dev/null
reset duree-noble=0.2
run -- noble
check "lock released: noble builds" eval '[ "$RC" = 0 ] && fin_is noble 0'

# 9. The images expected: no image built, the container on the ID checked; any other ID, or none, stops everything
#    before the first preparation, code 2; a value that is not an ID stops before podman is asked.
NI=cee2687556d6a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a
JI=d81f1d6cc3cc0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796
reset image-noble=$NI image-jammy=$JI duree-noble=0.5 duree-jammy=0.5
run FLUIDNG_SERIES=parallele FLUIDNG_IMAGE_ATTENDUE_NOBLE=cee2687556d6 FLUIDNG_IMAGE_ATTENDUE_JAMMY=sha256:$JI -- noble jammy
check "images expected (short ID, full sha256:): code 0, noble.fin 0, jammy.fin 0" \
    eval '[ "$RC" = 0 ] && fin_is noble 0 && fin_is jammy 0'
check "images expected: none built, both inspected before the first preparation" \
    eval 'none " build-debut " && before inspect jammy prep-debut noble'
check "images expected: each container on the full checked ID, not on the tag" \
    eval '[ "$(image_of noble)" = "$NI" ] && [ "$(image_of jammy)" = "$JI" ]'
check "images expected: each one said not rebuilt" \
    eval 'out_has "noble: image $NI (fluid-ng-build-noble, FLUIDNG_IMAGE_ATTENDUE_NOBLE), not rebuilt" \
          && out_has "jammy: image $JI (fluid-ng-build-jammy, FLUIDNG_IMAGE_ATTENDUE_JAMMY), not rebuilt"'
check "images expected: preparations done, still in order" before prep-fin noble prep-debut jammy
reset image-noble=$NI image-jammy=$JI duree-noble=0.2 duree-jammy=0.2
run FLUIDNG_SERIES=sequentiel FLUIDNG_IMAGE_ATTENDUE_NOBLE=$NI -- noble jammy
check "noble expected alone (sequential): noble neither built nor on the tag, jammy built and on the tag, code 0" \
    eval '[ "$RC" = 0 ] && ! ev build-debut noble > /dev/null && ev build-fin jammy > /dev/null \
          && [ "$(image_of noble)" = "$NI" ] && [ "$(image_of jammy)" = fluid-ng-build-jammy ] && ! ev inspect jammy > /dev/null'
reset image-noble=$NI image-jammy=$JI
run FLUIDNG_SERIES=sequentiel FLUIDNG_IMAGE_ATTENDUE_NOBLE=$NI FLUIDNG_IMAGE_ATTENDUE_JAMMY=d81f1d6cc3cd -- noble jammy
check "jammy of another ID: code 2, no preparation, image or container, no .fin" \
    eval '[ "$RC" = 2 ] && none " (prep-debut|build-debut|run-lance) " && [ ! -e "$W/noble.fin" ] && [ ! -e "$W/jammy.fin" ]'
check "jammy of another ID: both IDs named" \
    err_has "FLUIDNG_IMAGE_ATTENDUE_JAMMY=d81f1d6cc3cd: fluid-ng-build-jammy is the image \"$JI\"; nothing is built"
reset image-jammy=$JI
run FLUIDNG_IMAGE_ATTENDUE_NOBLE=$NI -- noble jammy
check "noble expected but absent: code 2, nothing built, the absence named" \
    eval '[ "$RC" = 2 ] && none " (prep-debut|build-debut|run-lance) " \
          && err_has "FLUIDNG_IMAGE_ATTENDUE_NOBLE=$NI: no image fluid-ng-build-noble; nothing is built"'
for v in cee268 CEE2687556D6 cee2687556d6x "cee2687556d6 x" "sha256:"; do
    reset image-noble=$NI
    run FLUIDNG_IMAGE_ATTENDUE_NOBLE="$v" -- noble
    check "FLUIDNG_IMAGE_ATTENDUE_NOBLE='$v': code 2, podman not even asked" \
        eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && err_has "FLUIDNG_IMAGE_ATTENDUE_NOBLE: image ID expected"'
done
reset image-noble=$NI duree-noble=0.2
run FLUIDNG_IMAGE_ATTENDUE_JAMMY=pas-un-id -- noble
check "FLUIDNG_IMAGE_ATTENDUE_JAMMY with jammy not asked: no effect, noble built on the tag" \
    eval '[ "$RC" = 0 ] && ev build-fin noble > /dev/null && [ "$(image_of noble)" = fluid-ng-build-noble ]'
reset image-noble=$NI image-jammy=$JI duree-noble=30 duree-jammy=30
start_bg FLUIDNG_SERIES=parallele FLUIDNG_IMAGE_ATTENDUE_NOBLE=$NI FLUIDNG_IMAGE_ATTENDUE_JAMMY=$JI -- noble jammy
if until_seen run-debut noble && until_seen run-debut jammy; then
    kill -TERM "$PID"; wait_bg
    check "images expected, TERM: code 143, both containers stopped by name" \
        eval '[ "$RC" = 143 ] && ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null && gone noble && gone jammy'
else
    echo "FAIL images expected, TERM: the two containers did not start"; ko=$((ko + 1))
    kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
fi

# 10. The former names (ZCSNG_SERIES and the others): read when the new one is not set, with a notice on stderr;
#     the new one wins. The container and the preparation get the new names only; ZCSNG_PKG_SUFFIX stays, the Zimbra
#     patches read it.
SANS="FLUIDNG_BUILD_NO=95 ZCSNG_PKG_SUFFIX=+zcsng1 "
reset duree-noble=0.2
run -- noble
check "environment: the container gets FLUIDNG_BUILD_NO and ZCSNG_PKG_SUFFIX, the preparation no upstream" \
    eval '[ "$RC" = 0 ] && [ "$(env_of noble)" = "$SANS" ] && [ "$(amont_of noble)" = "none none" ]'
check "no former name set: no notice" eval '! err_has "former name"'
reset duree-noble=0.2 duree-jammy=0.2
run ZCSNG_SERIES=sequentiel -- noble jammy
check "ZCSNG_SERIES alone: read as FLUIDNG_SERIES, said on stderr" \
    eval '[ "$RC" = 0 ] && out_has "series: one after the other (FLUIDNG_SERIES=sequentiel)" \
          && err_has "ZCSNG_SERIES: former name, read as FLUIDNG_SERIES"'
reset duree-noble=0.2 duree-jammy=0.2
run FLUIDNG_SERIES=parallele ZCSNG_SERIES=sequentiel -- noble jammy
check "FLUIDNG_SERIES and ZCSNG_SERIES: the new one wins, no notice" \
    eval '[ "$RC" = 0 ] && out_has "series: in parallel (FLUIDNG_SERIES=parallele)" && ! err_has "former name"'
reset; run ZCSNG_SERIES=ensemble -- noble jammy
check "ZCSNG_SERIES=ensemble: refused as the new name would be, code 2, nothing started" \
    eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && err_has "FLUIDNG_SERIES: \"parallele\" or \"sequentiel\" expected"'
reset duree-noble=0.2 duree-jammy=0.2
run ZCSNG_SERIES_SEUIL_GIO=100000 -- noble jammy
check "ZCSNG_SERIES_SEUIL_GIO alone: read" \
    eval 'out_has "below the threshold of 100000 GiB)" \
          && err_has "ZCSNG_SERIES_SEUIL_GIO: former name, read as FLUIDNG_SERIES_SEUIL_GIO"'
reset image-noble=$NI duree-noble=0.2
run ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI -- noble
check "ZCSNG_IMAGE_ATTENDUE_NOBLE alone: the image checked, not rebuilt, named under the new name" \
    eval '[ "$RC" = 0 ] && none " build-debut " && [ "$(image_of noble)" = "$NI" ] \
          && out_has "noble: image $NI (fluid-ng-build-noble, FLUIDNG_IMAGE_ATTENDUE_NOBLE), not rebuilt" \
          && err_has "ZCSNG_IMAGE_ATTENDUE_NOBLE: former name, read as FLUIDNG_IMAGE_ATTENDUE_NOBLE"'
reset image-jammy=$JI duree-jammy=0.2
run FLUIDNG_IMAGE_ATTENDUE_JAMMY=$JI ZCSNG_IMAGE_ATTENDUE_JAMMY=d81f1d6cc3cd -- jammy
check "FLUIDNG_ and ZCSNG_IMAGE_ATTENDUE_JAMMY: the new one wins" \
    eval '[ "$RC" = 0 ] && [ "$(image_of jammy)" = "$JI" ]'
mkdir -p "$B/miroir/Zimbra/zm-build.git"
MIR=$(cd "$B/miroir" && pwd)
AVEC="FLUIDNG_BUILD_NO=95 FLUIDNG_GIT_KS=/home/build/miroir/kohlschutter FLUIDNG_GIT_ZIMBRA=/home/build/miroir/Zimbra"
AVEC="$AVEC ZCSNG_PKG_SUFFIX=+zcsng1 "
for var in FLUIDNG_MIROIR_GIT ZCSNG_MIROIR_GIT; do
    reset duree-noble=0.2
    run "$var=$B/miroir" -- noble
    check "$var: the container gets FLUIDNG_GIT_ZIMBRA and FLUIDNG_GIT_KS, the preparation FLUIDNG_AMONT_GIT" \
        eval '[ "$RC" = 0 ] && [ "$(env_of noble)" = "$AVEC" ] && [ "$(amont_of noble)" = "$MIR/Zimbra none" ]'
done
check "ZCSNG_MIROIR_GIT: said on stderr" err_has "ZCSNG_MIROIR_GIT: former name, read as FLUIDNG_MIROIR_GIT"
# The real preparer-sources.sh, for the address it clones from only: a tree with one repository, nothing at the
# address, so the clone fails and names it. git may clone local paths only (GIT_ALLOW_PROTOCOL=file): a name that the
# script would not read sends it to its default address on the network, which then fails at once, without a request.
PREP=$(cd "$(dirname "$0")/.." && pwd)/preparer-sources.sh
T=$B/arbre-prep; mkdir -p "$T/sources/zm-essai/10.1.21"
echo 10.1.21 > "$T/sources/zm-essai/10.1.21/base"; echo 0 > "$T/sources/zm-essai/10.1.21/arbre"
prep() { rm -rf "${B:?}/w-prep"; env GIT_ALLOW_PROTOCOL=file "$@" bash "$PREP" "$T" "$B/w-prep" 2>&1; }
o=$(prep FLUIDNG_AMONT_GIT="$B/neuf")
check "preparer-sources.sh: FLUIDNG_AMONT_GIT read" \
    eval '[[ $o == *"zm-essai: clone of $B/neuf/zm-essai.git failed"* ]]'
o=$(prep ZCSNG_AMONT_GIT="$B/ancien")
check "preparer-sources.sh: ZCSNG_AMONT_GIT alone read, said" \
    eval '[[ $o == *"zm-essai: clone of $B/ancien/zm-essai.git failed"* ]] \
          && [[ $o == *"ZCSNG_AMONT_GIT: former name, read as FLUIDNG_AMONT_GIT"* ]]'
o=$(prep FLUIDNG_AMONT_GIT="$B/neuf" ZCSNG_AMONT_GIT="$B/ancien")
check "preparer-sources.sh: both names, the new one wins" \
    eval '[[ $o == *"zm-essai: clone of $B/neuf/zm-essai.git failed"* ]] && [[ $o != *"former name"* ]]'

echo "series-paralleles : $ok ok, $ko FAIL"
[ "$ko" = 0 ]
