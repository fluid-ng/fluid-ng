#!/bin/bash
# Bench of the series of construire-archives.sh: parallel and sequential, the memory threshold, a failed series,
# signals during the builds and during the preparation, repeated distributions, the lock, the images expected
# (ZCSNG_IMAGE_ATTENDUE_<DIST>). Nothing is built: a fake
# podman and a fake preparer-sources.sh write what they do in a journal, with the time.
#
#   bash outils/conteneur/essais/series-paralleles.sh
#
# Needs bash, flock (util-linux), python3 and coreutils: a container of the bench image does. One line per check,
# « ok … » or « ÉCHEC … », then « series-paralleles : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
unset ZCSNG_SERIES ZCSNG_SERIES_SEUIL_GIO ZCSNG_MIROIR_GIT ZCSNG_IMAGE_ATTENDUE_NOBLE ZCSNG_IMAGE_ATTENDUE_JAMMY
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/construire-archives.sh
[ -f "$SCRIPT" ] || { echo "ÉCHEC $SCRIPT absent"; exit 1; }
for c in flock python3; do command -v "$c" > /dev/null || { echo "ÉCHEC $c absent"; exit 1; }; done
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
[ -e "$BANC_ETAT/echec-prep-$d" ] && { echo "$(now) prep-echec $d" >> "$BANC_ETAT/journal"; exit 1; }
sleep "$(cat "$BANC_ETAT/prep-duree" 2> /dev/null || echo 0.1)"
mkdir -p "$2"
echo "$(now) prep-fin $d" >> "$BANC_ETAT/journal"
EOF
# The fake podman: build, image inspect (the ID in image-<dist>, « image not known » without it), run (notes the
# image it runs on, sleeps duree-<dist>, exits code-<dist>, stops on TERM) and stop (TERM to the run).
cat > "$B/bin/podman" <<'EOF'
#!/bin/bash
now() { date +%s.%N; }
opt() { local want=$1 prev="" a; shift; for a in "$@"; do [ "$prev" = "$want" ] && { echo "$a"; return; }; prev=$a; done; }
ls -l /proc/$$/fd | grep -q '\.lock$' && echo "$(now) fuite podman-$1" >> "$BANC_ETAT/journal"
case $1 in
    build)
        d=$(opt -t "$@"); d=${d#zcsng-build-}
        echo "$(now) build-debut $d" >> "$BANC_ETAT/journal"
        [ -e "$BANC_ETAT/echec-build-$d" ] && exit 1
        sleep 0.05; echo "$(now) build-fin $d" >> "$BANC_ETAT/journal"; echo 0123456789ab ;;
    image)
        [ "${2:-}" = inspect ] || { echo "$(now) inattendu $*" >> "$BANC_ETAT/journal"; exit 1; }
        d=${*: -1}; d=${d#zcsng-build-}
        echo "$(now) inspect $d" >> "$BANC_ETAT/journal"
        [ -e "$BANC_ETAT/image-$d" ] || { echo "Error: zcsng-build-$d: image not known" >&2; exit 125; }
        cat "$BANC_ETAT/image-$d" ;;
    run)
        d=$(opt --name "$@"); d=${d#zcsng-build-}
        # The image: the argument just before the command (bash).
        img=""; prev=""; for a in "$@"; do [ "$a" = bash ] && { img=$prev; break; }; prev=$a; done
        echo "$(now) run-image $d $img" >> "$BANC_ETAT/journal"
        # creation-<dist>: the seconds before the container exists (podman stop finds nothing until then)
        echo "$(now) run-lance $d" >> "$BANC_ETAT/journal"
        sleep "$(cat "$BANC_ETAT/creation-$d" 2> /dev/null || echo 0)"
        echo $$ > "$BANC_ETAT/run-$d.pid"
        echo "$(now) run-debut $d" >> "$BANC_ETAT/journal"
        trap 'echo "$(now) run-arret $d" >> "$BANC_ETAT/journal"; kill "$s" 2> /dev/null; exit 143' TERM
        sleep "$(cat "$BANC_ETAT/duree-$d" 2> /dev/null || echo 0.5)" & s=$!
        wait "$s"
        c=$(cat "$BANC_ETAT/code-$d" 2> /dev/null || echo 0)
        echo "sortie du conteneur $d"; echo "FIN rc=$c"
        echo "$(now) run-fin $d" >> "$BANC_ETAT/journal"
        exit "$c" ;;
    stop)
        shift; [ "${1:-}" = -t ] && shift 2
        for n in "$@"; do
            d=${n#zcsng-build-}; echo "$(now) stop $d" >> "$BANC_ETAT/journal"
            p=$(cat "$BANC_ETAT/run-$d.pid" 2> /dev/null) || { echo "$(now) stop-sans-conteneur $d" >> "$BANC_ETAT/journal"; continue; }
            kill -TERM "$p" 2> /dev/null
        done ;;
    *) echo "$(now) inattendu $*" >> "$BANC_ETAT/journal"; exit 1 ;;
esac
EOF
chmod +x "$B/bin/podman"

ok=0; ko=0
check() { # check <label> <command>...
    if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); fi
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
# group of its own (the bench's « Ctrl-C » goes to that group).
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
lock_free() { flock -n "$B/verrous/zcsng-build-$1.lock" true; }
lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a < b) }'; }

# 1. Parallel: both containers run together; preparations and image builds one after the other, before them.
reset duree-noble=1.5 duree-jammy=1.5
run ZCSNG_SERIES=parallele -- noble jammy
check "parallèle : code 0" [ "$RC" = 0 ]
check "parallèle : noble.fin 0, jammy.fin 0" eval 'fin_is noble 0 && fin_is jammy 0'
check "parallèle : ligne du mode" out_has "séries : en parallèle (ZCSNG_SERIES=parallele)"
check "parallèle : les deux conteneurs tournent ensemble" \
    eval 'before run-debut jammy run-fin noble && before run-debut noble run-fin jammy'
check "parallèle : préparation et image de noble avant la préparation de jammy" \
    eval 'before prep-fin noble prep-debut jammy && before build-fin noble prep-debut jammy'
check "parallèle : tout est préparé avant le premier conteneur" before build-fin jammy run-debut noble
check "parallèle : sorties recopiées dans l'ordre, puis les codes" \
    in_order "sortie du conteneur noble" "noble : rc=0" "sortie du conteneur jammy" "jammy : rc=0"
check "parallèle : <dist>.sortie écrits" eval 'grep -q "FIN rc=0" "$W/noble.sortie" && grep -q "FIN rc=0" "$W/jammy.sortie"'
check "parallèle : aucun descripteur de verrou chez podman ni la préparation" none ' fuite '
check "parallèle : verrous libres à la fin" eval 'lock_free noble && lock_free jammy'
check "parallèle, sans ZCSNG_IMAGE_ATTENDUE : les deux images construites, aucune inspectée, le conteneur sur le tag" \
    eval 'ev build-fin noble > /dev/null && ev build-fin jammy > /dev/null && none " inspect " \
          && [ "$(image_of noble)" = zcsng-build-noble ] && [ "$(image_of jammy)" = zcsng-build-jammy ]'

# 2. Sequential, forced: one container after the other, in the order of the existing script.
reset duree-noble=0.5 duree-jammy=0.5
run ZCSNG_SERIES=sequentiel ZCSNG_SERIES_SEUIL_GIO=0 -- noble jammy
check "séquentiel : code 0" [ "$RC" = 0 ]
check "séquentiel : ligne du mode" out_has "séries : l'une après l'autre (ZCSNG_SERIES=sequentiel)"
check "séquentiel : jammy préparé après la fin de noble" before run-fin noble prep-debut jammy
check "séquentiel : sorties dans l'ordre" \
    in_order "sortie du conteneur noble" "noble : rc=0" "sortie du conteneur jammy" "jammy : rc=0"

# 3. The memory threshold, and the values refused.
reset duree-noble=0.3 duree-jammy=0.3
run ZCSNG_SERIES_SEUIL_GIO=0 -- noble jammy
check "seuil 0 : en parallèle, MemTotal relevé" \
    eval 'out_has "séries : en parallèle (MemTotal " && out_has " Gio, seuil 0 Gio)" && before run-debut jammy run-fin noble'
reset duree-noble=0.3 duree-jammy=0.3
run ZCSNG_SERIES_SEUIL_GIO=100000 -- noble jammy
check "seuil 100000 : l'une après l'autre" \
    eval 'out_has "sous le seuil de 100000 Gio)" && before run-fin noble run-debut jammy'
mem=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
if [ "$mem" -lt $((24 * 1048576)) ]; then
    reset; run -- noble jammy
    check "seuil par défaut : 24 Gio" out_has "sous le seuil de 24 Gio)"
fi
reset; run ZCSNG_SERIES=parallele -- noble
UNE="séries : l'une après l'autre (une seule distribution)"
check "une seule distribution : pas de parallèle" eval '[ "$RC" = 0 ] && out_has "$UNE"'
reset; run ZCSNG_SERIES=ensemble -- noble jammy
check "ZCSNG_SERIES=ensemble : code 2, rien de lancé" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && err_has "ZCSNG_SERIES"'
reset; run ZCSNG_SERIES_SEUIL_GIO=4x -- noble jammy
check "ZCSNG_SERIES_SEUIL_GIO=4x : code 2, rien de lancé" eval '[ "$RC" = 2 ] && [ ! -s "$J" ]'

# 4. A failed series: the other one goes to its end, both codes are kept, the script says 1.
reset duree-noble=1.5 duree-jammy=0.2 code-jammy=3
run ZCSNG_SERIES=parallele -- noble jammy
check "jammy rate (parallèle) : code 1" [ "$RC" = 1 ]
check "jammy rate (parallèle) : noble.fin 0, jammy.fin 3" eval 'fin_is noble 0 && fin_is jammy 3'
check "jammy rate (parallèle) : noble va jusqu'au bout, rien n'est arrêté" \
    eval 'ev run-fin noble > /dev/null && none " (stop|run-arret) "'
check "jammy rate (parallèle) : échec nommé" err_has "jammy : échec"
reset duree-noble=0.2 duree-jammy=0.2 code-noble=4
run ZCSNG_SERIES=sequentiel -- noble jammy
check "noble rate (séquentiel) : jammy construit quand même, code 1" \
    eval '[ "$RC" = 1 ] && fin_is noble 4 && fin_is jammy 0'
reset echec-prep-noble=1 duree-jammy=0.2
run ZCSNG_SERIES=parallele -- noble jammy
check "préparation de noble ratée : noble.fin 1, pas de conteneur noble, jammy construit, code 1" \
    eval '[ "$RC" = 1 ] && fin_is noble 1 && fin_is jammy 0 && ! ev run-debut noble > /dev/null'
reset echec-build-jammy=1 duree-noble=0.2
run ZCSNG_SERIES=parallele -- noble jammy
check "image de jammy ratée : jammy.fin 1, pas de conteneur jammy, noble construit, code 1" \
    eval '[ "$RC" = 1 ] && fin_is jammy 1 && fin_is noble 0 && ! ev run-debut jammy > /dev/null'

# 5. Signals while both containers run: TERM to the script alone, INT to its whole group (a Ctrl-C), HUP to
#    the script alone. Both containers are stopped by name. Sent to the group, INT also reaches podman run
#    itself (in its subshell, it runs in the foreground): the fake dies of it, the real one passes it to the
#    container.
for s in TERM:main:143 INT:groupe:130 HUP:main:129; do
    sig=${s%%:*}; to=${s#*:}; to=${to%%:*}; code=${s##*:}
    reset duree-noble=30 duree-jammy=30
    start_bg ZCSNG_SERIES=parallele -- noble jammy
    if until_seen run-debut noble && until_seen run-debut jammy; then
        if [ "$to" = groupe ]; then kill -"$sig" -- -"$PID"; else kill -"$sig" "$PID"; fi
        wait_bg
        check "$sig ($to) : code $code, en ${T} s" eval '[ "$RC" = "$code" ] && lt "$T" 10'
        check "$sig ($to) : les deux conteneurs arrêtés par leur nom" eval 'ev stop noble > /dev/null && ev stop jammy > /dev/null'
        [ "$to" = groupe ] || check "$sig ($to) : l'arrêt par le nom a joué pour les deux" \
            eval 'ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null'
        check "$sig ($to) : aucun conteneur ne reste" eval 'gone noble && gone jammy'
        check "$sig ($to) : noble.fin et jammy.fin écrits, non nuls" \
            eval '[ -s "$W/noble.fin" ] && [ -s "$W/jammy.fin" ] && ! fin_is noble 0 && ! fin_is jammy 0'
        check "$sig ($to) : verrous libres" eval 'lock_free noble && lock_free jammy'
    else
        echo "ÉCHEC $sig ($to) : les deux conteneurs ne sont pas partis"; ko=$((ko + 1))
        kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
    fi
done

# 5b. TERM while the containers are still being created: the first podman stop finds nothing, the next ones
#     stop them once they exist.
reset duree-noble=30 duree-jammy=30 creation-noble=2 creation-jammy=2
start_bg ZCSNG_SERIES=parallele -- noble jammy
if until_seen run-lance noble && until_seen run-lance jammy; then
    kill -TERM "$PID"; wait_bg
    check "TERM pendant la création : code 143, en ${T} s" eval '[ "$RC" = 143 ] && lt "$T" 10'
    check "TERM pendant la création : premier arrêt sans conteneur, puis arrêt des deux" \
        eval 'ev stop-sans-conteneur noble > /dev/null && ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null'
    check "TERM pendant la création : aucun conteneur ne reste" eval 'gone noble && gone jammy'
else
    echo "ÉCHEC TERM pendant la création : les conteneurs ne sont pas lancés"; ko=$((ko + 1))
    kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
fi

# 6. A signal during the preparation of noble, before any podman run: nothing starts, the preparation is
#    stopped, both .fin are written.
for s in TERM:main:143 INT:groupe:130; do
    sig=${s%%:*}; to=${s#*:}; to=${to%%:*}; code=${s##*:}
    reset prep-duree=4
    start_bg ZCSNG_SERIES=parallele -- noble jammy
    if until_seen prep-debut noble; then
        if [ "$to" = groupe ]; then kill -"$sig" -- -"$PID"; else kill -"$sig" "$PID"; fi
        wait_bg
        check "$sig ($to) pendant la préparation : code $code, en ${T} s" eval '[ "$RC" = "$code" ] && lt "$T" 3'
        check "$sig ($to) pendant la préparation : ni image ni conteneur" none ' (build-debut|run-debut|stop) '
        check "$sig ($to) pendant la préparation : noble.fin et jammy.fin à $code" eval 'fin_is noble "$code" && fin_is jammy "$code"'
        sleep 4.5
        check "$sig ($to) pendant la préparation : la préparation est arrêtée" eval '! ev prep-fin noble > /dev/null'
    else
        echo "ÉCHEC $sig ($to) : la préparation n'est pas partie"; ko=$((ko + 1))
        kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
    fi
done

# 7. Repeated or unknown distributions: code 2, nothing done.
reset; run -- noble noble
check "noble noble : code 2, rien de fait" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "deux fois : noble"'
reset; run -- noble focal
check "noble focal : code 2, rien de fait" eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "inconnue : focal"'

# 8. The lock: a build of noble already running for this user refuses the second one, before anything.
reset
flock -o "$B/verrous/zcsng-build-noble.lock" sleep 30 & holder=$!
for i in $(seq 1 50); do lock_free noble || break; sleep 0.1; done
run ZCSNG_SERIES=parallele -- jammy noble
check "verrou de noble tenu : code 2, rien de fait" \
    eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && [ ! -e "$W" ] && err_has "une construction noble tourne déjà"'
kill "$holder" 2> /dev/null; wait "$holder" 2> /dev/null
reset duree-noble=0.2
run -- noble
check "verrou rendu : noble se construit" eval '[ "$RC" = 0 ] && fin_is noble 0'

# 9. The images expected: no image built, the container on the ID checked; any other ID, or none, stops everything
#    before the first preparation, code 2; a value that is not an ID stops before podman is asked.
NI=cee2687556d6a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a
JI=d81f1d6cc3cc0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796
reset image-noble=$NI image-jammy=$JI duree-noble=0.5 duree-jammy=0.5
run ZCSNG_SERIES=parallele ZCSNG_IMAGE_ATTENDUE_NOBLE=cee2687556d6 ZCSNG_IMAGE_ATTENDUE_JAMMY=sha256:$JI -- noble jammy
check "images attendues (ID court, sha256: entier) : code 0, noble.fin 0, jammy.fin 0" \
    eval '[ "$RC" = 0 ] && fin_is noble 0 && fin_is jammy 0'
check "images attendues : aucune construite, les deux inspectées avant la première préparation" \
    eval 'none " build-debut " && before inspect jammy prep-debut noble'
check "images attendues : chaque conteneur sur l'ID entier contrôlé, pas sur le tag" \
    eval '[ "$(image_of noble)" = "$NI" ] && [ "$(image_of jammy)" = "$JI" ]'
check "images attendues : chacune dite, pas reconstruite" \
    eval 'out_has "noble : image $NI (zcsng-build-noble, ZCSNG_IMAGE_ATTENDUE_NOBLE), pas reconstruite" \
          && out_has "jammy : image $JI (zcsng-build-jammy, ZCSNG_IMAGE_ATTENDUE_JAMMY), pas reconstruite"'
check "images attendues : préparations faites, toujours dans l'ordre" before prep-fin noble prep-debut jammy
reset image-noble=$NI image-jammy=$JI duree-noble=0.2 duree-jammy=0.2
run ZCSNG_SERIES=sequentiel ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI -- noble jammy
check "noble attendue seule (séquentiel) : noble ni construite ni sur le tag, jammy construite et sur le tag, code 0" \
    eval '[ "$RC" = 0 ] && ! ev build-debut noble > /dev/null && ev build-fin jammy > /dev/null \
          && [ "$(image_of noble)" = "$NI" ] && [ "$(image_of jammy)" = zcsng-build-jammy ] && ! ev inspect jammy > /dev/null'
reset image-noble=$NI image-jammy=$JI
run ZCSNG_SERIES=sequentiel ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI ZCSNG_IMAGE_ATTENDUE_JAMMY=d81f1d6cc3cd -- noble jammy
check "jammy d'un autre ID : code 2, ni préparation ni image ni conteneur, aucun .fin" \
    eval '[ "$RC" = 2 ] && none " (prep-debut|build-debut|run-lance) " && [ ! -e "$W/noble.fin" ] && [ ! -e "$W/jammy.fin" ]'
check "jammy d'un autre ID : les deux ID nommés" \
    err_has "ZCSNG_IMAGE_ATTENDUE_JAMMY=d81f1d6cc3cd : zcsng-build-jammy est l'image « $JI » ; rien n'est construit"
reset image-jammy=$JI
run ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI -- noble jammy
check "noble attendue mais absente : code 2, rien de construit, l'absence nommée" \
    eval '[ "$RC" = 2 ] && none " (prep-debut|build-debut|run-lance) " \
          && err_has "ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI : pas d'"'"'image zcsng-build-noble ; rien n'"'"'est construit"'
for v in cee268 CEE2687556D6 cee2687556d6x "cee2687556d6 x" "sha256:"; do
    reset image-noble=$NI
    run ZCSNG_IMAGE_ATTENDUE_NOBLE="$v" -- noble
    check "ZCSNG_IMAGE_ATTENDUE_NOBLE=« $v » : code 2, podman pas même interrogé" \
        eval '[ "$RC" = 2 ] && [ ! -s "$J" ] && err_has "ZCSNG_IMAGE_ATTENDUE_NOBLE : un ID d'"'"'image attendu"'
done
reset image-noble=$NI duree-noble=0.2
run ZCSNG_IMAGE_ATTENDUE_JAMMY=pas-un-id -- noble
check "ZCSNG_IMAGE_ATTENDUE_JAMMY pour jammy non demandé : sans effet, noble construit sur le tag" \
    eval '[ "$RC" = 0 ] && ev build-fin noble > /dev/null && [ "$(image_of noble)" = zcsng-build-noble ]'
reset image-noble=$NI image-jammy=$JI duree-noble=30 duree-jammy=30
start_bg ZCSNG_SERIES=parallele ZCSNG_IMAGE_ATTENDUE_NOBLE=$NI ZCSNG_IMAGE_ATTENDUE_JAMMY=$JI -- noble jammy
if until_seen run-debut noble && until_seen run-debut jammy; then
    kill -TERM "$PID"; wait_bg
    check "images attendues, TERM : code 143, les deux conteneurs arrêtés par leur nom" \
        eval '[ "$RC" = 143 ] && ev run-arret noble > /dev/null && ev run-arret jammy > /dev/null && gone noble && gone jammy'
else
    echo "ÉCHEC images attendues, TERM : les deux conteneurs ne sont pas partis"; ko=$((ko + 1))
    kill -KILL -- -"$PID" 2> /dev/null; wait "$PID" 2> /dev/null
fi

echo "series-paralleles : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
