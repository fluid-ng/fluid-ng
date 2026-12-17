#!/bin/bash
# Bench of construire-zcs.sh before build.pl: the guard against a SOURCE_DATE_EPOCH in the future, computed from the
# prepared branches or set from outside, and, read in the script, the build.pl call (the fixed build host name, a
# --git-overrides for every repository of sources/). Nothing is built: fake prepared branches under
# /home/build/w/src, and a junixsocket mirror that does not exist, so a run that passes the guard stops at the
# junixsocket check (code 2, « junixsocket : »), before build.pl.
#
#   bash outils/conteneur/essais/garde-sde.sh
#
# Only in a throwaway container of the build image (GNU date, git): construire-zcs.sh works in /home/build/w and
# writes links in ~ and the git configuration of the user. The bench refuses to run if /home/build/w exists. One line
# per check, « ok … » or « ÉCHEC … », then « garde-sde : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
unset SOURCE_DATE_EPOCH ZCSNG_GIT_ZIMBRA
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/construire-zcs.sh
FLUIDNG=$(cd "$(dirname "$0")/../../.." && pwd)
[ -f "$SCRIPT" ] || { echo "ÉCHEC $SCRIPT absent"; exit 1; }
[ -e /home/build/w ] && { echo "ÉCHEC /home/build/w existe : ce banc ne tourne que dans un conteneur jetable"; exit 1; }
date -d @0 > /dev/null 2>&1 || { echo "ÉCHEC date GNU absente"; exit 1; }
SRC=/home/build/w/src
mkdir -p "$SRC" || exit 1
trap 'rm -rf /home/build/w' EXIT
ok=0; ko=0
pass() { echo "ok $1"; ok=$((ok + 1)); }
fail() { echo "ÉCHEC $1"; ko=$((ko + 1)); }
utc() { date -u -d "@$1" '+%Y-%m-%d %H:%M:%S UTC'; }

# A prepared branch zcsng/10.1.21 whose last commit has the committer date $2 and the subject $3.
branch() {
    rm -rf "$SRC/$1.git"
    git init -q -b zcsng/10.1.21 "$SRC/$1.git" || exit 1
    GIT_AUTHOR_DATE="@$2 +0000" GIT_COMMITTER_DATE="@$2 +0000" git -C "$SRC/$1.git" \
        -c user.name=zcs-ng -c user.email=zcs-ng@localhost commit -q --allow-empty -m "$3" || exit 1
}
# Runs the script; OUT, its output (both streams), RC, its code.
run() {
    OUT=$(env ZCSNG_PKG_SUFFIX=+zcsng1 ZCSNG_GIT_KS=/home/build/w/absent "$@" bash "$SCRIPT" banc 2>&1); RC=$?
}
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
passed_guard() { [ "$RC" = 2 ] && has "junixsocket : " && ! has "est dans le futur"; }
stopped_by_guard() { [ "$RC" = 2 ] && has "est dans le futur" && ! has "junixsocket : "; }
show() { printf '%s\n' "$OUT" | sed 's/^/    /' | head -12; }

now=$(date +%s)
past=$((now - 86400)); future=$((now + 7200))

# 1. Computed, in the past: the guard lets it through.
branch zm-un "$past" "Patch d'hier"
run
passed_guard && has "SOURCE_DATE_EPOCH=$past " && pass "1 calculé, passé : la garde laisse passer ($past)" \
    || { fail "1 calculé, passé : rc=$RC"; show; }

# 2. Computed, in the future, next to a branch in the past: stopped, the right repository and commit named.
branch zm-deux "$future" "Patch daté dans le futur"
run
if stopped_by_guard && has "SOURCE_DATE_EPOCH=$future ($(utc "$future")) est dans le futur" \
    && has "zm-deux, branche zcsng/10.1.21, commit $(git -C "$SRC/zm-deux.git" log -1 --format=%h) « Patch daté dans le futur »" \
    && has "sources/zm-deux/10.1.21" && has "attendre $(utc "$future")" && ! has "zm-un"; then
    pass "2 calculé, futur : arrêt code 2, zm-deux et son commit nommés, heures UTC, quoi faire"
else
    fail "2 calculé, futur : rc=$RC"; show
fi
rm -rf "$SRC/zm-deux.git"

# 3. A Date: ahead by one minute only is refused as well.
branch zm-trois "$((now + 60))" "Une minute d'avance"
run
stopped_by_guard && has "zm-trois" && pass "3 calculé, une minute d'avance : arrêt" || { fail "3 une minute d'avance : rc=$RC"; show; }
rm -rf "$SRC/zm-trois.git"

# 4 and 5. Set from outside: in the future, stopped without naming a repository; in the past, let through.
run SOURCE_DATE_EPOCH="$future"
stopped_by_guard && has "Origine : posé de l'extérieur." && ! has "zm-un" \
    && pass "4 posé de l'extérieur, futur : arrêt code 2, origine dite" || { fail "4 posé, futur : rc=$RC"; show; }
run SOURCE_DATE_EPOCH="$past"
passed_guard && pass "5 posé de l'extérieur, passé : la garde laisse passer" || { fail "5 posé, passé : rc=$RC"; show; }

# 6. Not an integer: the earlier check stops first, as before.
run SOURCE_DATE_EPOCH="demain"
[ "$RC" = 2 ] && has "n'est pas un entier" && ! has "est dans le futur" && ! has "junixsocket : " \
    && pass "6 pas un entier : l'arrêt d'avant, inchangé" || { fail "6 pas un entier : rc=$RC"; show; }

# 7. The date of zm-build 0016 (Date: Wed, 11 Nov 2026 14:00:00 +0100), once past: let through.
if [ "$now" -gt 1794402000 ]; then
    branch zm-un 1794402000 "Date de zm-build 0016"
    run
    passed_guard && has "SOURCE_DATE_EPOCH=1794402000 " && pass "7 date de zm-build 0016, passée : la garde laisse passer" \
        || { fail "7 date de 0016 : rc=$RC"; show; }
else
    echo "SAUTÉ 7 : l'horloge dit $(utc "$now"), avant la date de zm-build 0016"
fi

# 8. The build.pl call: the fixed host name, once; a --git-overrides remote and branch for every repository of
# sources/ that build.pl clones (all but packages, built by outils/paquets, and zm-build, checked out by
# preparer-sources.sh), and for no other.
call=$(sed -n '/\.\/build\.pl /,/"\$@"/p' "$SCRIPT")
n=$(printf '%s\n' "$call" | grep -o -- '--build-hostname=' | wc -l | tr -d ' ')
[ "$n" = 1 ] && printf '%s\n' "$call" | grep -q -- '--build-hostname=build\.zcs-ng\.invalid \\$' \
    && pass "8a build.pl : --build-hostname=build.zcs-ng.invalid, une fois" || fail "8a build.pl : --build-hostname vu $n fois, ou autre nom"
cloned() {
    local d r
    for d in "$FLUIDNG"/sources/*/10.1.21; do
        r=$(basename "$(dirname "$d")")
        [ "$r" = packages ] || [ "$r" = zm-build ] || echo "$r"
    done
}
want=$(cloned | LC_ALL=C sort)
got=$(printf '%s\n' "$call" | grep -oE -- '--git-overrides [a-z0-9-]+\.remote=zcsng' | sed -E 's/^--git-overrides ([a-z0-9-]+)\.remote=zcsng$/\1/' | LC_ALL=C sort)
br=$(printf '%s\n' "$call" | grep -oE -- '--git-overrides [a-z0-9-]+\.branch=zcsng/10\.1\.21' | sed -E 's/^--git-overrides ([a-z0-9-]+)\.branch=.*/\1/' | LC_ALL=C sort)
if [ -n "$want" ] && [ "$want" = "$got" ] && [ "$want" = "$br" ]; then
    pass "8b build.pl : remote et branche zcsng pour les $(printf '%s\n' "$want" | wc -l | tr -d ' ') dépôts de sources/ ($(printf '%s ' $want))"
else
    fail "8b build.pl : dépôts de sources/ et --git-overrides différents"
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/    remote /'
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$br") | sed 's/^/    branche /'
fi

echo "garde-sde : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
