#!/bin/bash
# Bench of construire-zcs.sh before build.pl: the guard against a SOURCE_DATE_EPOCH in the future, computed from the
# prepared branches or set from outside, and, read in the script, the build.pl call (the fixed build host name, a
# --git-overrides for every repository of sources/, the settings under their new names FLUIDNG_*), and the former
# names of the settings (ZCSNG_GIT_ZIMBRA, ZCSNG_GIT_KS, ZCSNG_BUILD_NO), read after the new ones. Nothing is built:
# fake prepared branches under /home/build/w/src, and a junixsocket mirror that does not exist, so a run that passes
# the guard stops at the junixsocket check (code 2, "junixsocket : "), before build.pl.
#
#   bash outils/conteneur/essais/garde-sde.sh
#
# Only in a throwaway container of the build image (GNU date, git): construire-zcs.sh works in /home/build/w and
# writes links in ~ and the git configuration of the user. The bench refuses to run if /home/build/w exists. One line
# per check, "ok ..." or "FAIL ...", then "garde-sde : N ok, M FAIL"; code 0 only without FAIL.
set -u
unset SOURCE_DATE_EPOCH FLUIDNG_GIT_ZIMBRA ZCSNG_GIT_ZIMBRA FLUIDNG_GIT_KS ZCSNG_GIT_KS FLUIDNG_BUILD_NO ZCSNG_BUILD_NO
SCRIPT=$(cd "$(dirname "$0")/.." && pwd)/construire-zcs.sh
FLUIDNG=$(cd "$(dirname "$0")/../../.." && pwd)
[ -f "$SCRIPT" ] || { echo "FAIL $SCRIPT missing"; exit 1; }
[ -e /home/build/w ] && { echo "FAIL /home/build/w exists: this bench only runs in a disposable container"; exit 1; }
date -d @0 > /dev/null 2>&1 || { echo "FAIL GNU date missing"; exit 1; }
SRC=/home/build/w/src
mkdir -p "$SRC" || exit 1
trap 'rm -rf /home/build/w' EXIT
ok=0; ko=0
pass() { echo "ok $1"; ok=$((ok + 1)); }
fail() { echo "FAIL $1"; ko=$((ko + 1)); }
utc() { date -u -d "@$1" '+%Y-%m-%d %H:%M:%S UTC'; }

# A prepared branch fluid-ng/10.1.21 whose last commit has the committer date $2 and the subject $3.
branch() {
    rm -rf "$SRC/$1.git"
    git init -q -b fluid-ng/10.1.21 "$SRC/$1.git" || exit 1
    GIT_AUTHOR_DATE="@$2 +0000" GIT_COMMITTER_DATE="@$2 +0000" git -C "$SRC/$1.git" \
        -c user.name=zcs-ng -c user.email=zcs-ng@localhost commit -q --allow-empty -m "$3" || exit 1
}
# Runs the script; OUT, its output (both streams), RC, its code. run_env: without a junixsocket mirror of its own.
# git may reach local paths only (GIT_ALLOW_PROTOCOL=file): a mirror name that the script would not read sends it to
# its default address on the network, which then fails at once, without a request.
run_env() {
    OUT=$(env GIT_ALLOW_PROTOCOL=file ZCSNG_PKG_SUFFIX=+zcsng1 "$@" bash "$SCRIPT" banc 2>&1); RC=$?
}
run() { run_env FLUIDNG_GIT_KS=/home/build/w/absent "$@"; }
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
passed_guard() { [ "$RC" = 2 ] && has "junixsocket : " && ! has "is in the future"; }
stopped_by_guard() { [ "$RC" = 2 ] && has "is in the future" && ! has "junixsocket : "; }
show() { printf '%s\n' "$OUT" | sed 's/^/    /' | head -12; }

now=$(date +%s)
past=$((now - 86400)); future=$((now + 7200))

# 1. Computed, in the past: the guard lets it through.
branch zm-un "$past" "Yesterday's patch"
run
passed_guard && has "SOURCE_DATE_EPOCH=$past " && pass "1 computed, past: the guard lets it through ($past)" \
    || { fail "1 computed, past: rc=$RC"; show; }

# 2. Computed, in the future, next to a branch in the past: stopped, the right repository and commit named.
branch zm-deux "$future" "Patch dated in the future"
run
if stopped_by_guard && has "SOURCE_DATE_EPOCH=$future ($(utc "$future")) is in the future" \
    && has "zm-deux, branch fluid-ng/10.1.21, commit $(git -C "$SRC/zm-deux.git" log -1 --format=%h) \"Patch dated in the future\"" \
    && has "sources/zm-deux/10.1.21" && has "wait until $(utc "$future")" && ! has "zm-un"; then
    pass "2 computed, future: stop with code 2, zm-deux and its commit named, UTC times, what to do"
else
    fail "2 computed, future: rc=$RC"; show
fi
rm -rf "$SRC/zm-deux.git"

# 3. A Date: ahead by one minute only is refused as well.
branch zm-trois "$((now + 60))" "One minute ahead"
run
stopped_by_guard && has "zm-trois" && pass "3 computed, one minute ahead: stop" || { fail "3 one minute ahead: rc=$RC"; show; }
rm -rf "$SRC/zm-trois.git"

# 4 and 5. Set from outside: in the future, stopped without naming a repository; in the past, let through.
run SOURCE_DATE_EPOCH="$future"
stopped_by_guard && has "Origin: set from outside." && ! has "zm-un" \
    && pass "4 set from outside, future: stop with code 2, origin stated" || { fail "4 set, future: rc=$RC"; show; }
run SOURCE_DATE_EPOCH="$past"
passed_guard && pass "5 set from outside, past: the guard lets it through" || { fail "5 set, past: rc=$RC"; show; }

# 6. Not an integer: the earlier check stops first, as before.
run SOURCE_DATE_EPOCH="tomorrow"
[ "$RC" = 2 ] && has "is not an integer" && ! has "is in the future" && ! has "junixsocket : " \
    && pass "6 not an integer: the earlier stop, unchanged" || { fail "6 not an integer: rc=$RC"; show; }

# 7. The date of zm-build 0016 (Date: Wed, 11 Nov 2026 14:00:00 +0100), once past: let through.
if [ "$now" -gt 1794402000 ]; then
    branch zm-un 1794402000 "Date de zm-build 0016"
    run
    passed_guard && has "SOURCE_DATE_EPOCH=1794402000 " && pass "7 zm-build 0016 date, past: the guard lets it through" \
        || { fail "7 0016 date: rc=$RC"; show; }
else
    echo "SKIP 7: the clock says $(utc "$now"), before the zm-build 0016 date"
fi

# 8. The build.pl call: the fixed host name, once; a --git-overrides remote and branch for every repository of
# sources/ that build.pl clones (all but packages, built by outils/paquets, and zm-build, checked out by
# preparer-sources.sh), and for no other.
call=$(sed -n '/\.\/build\.pl /,/"\$@"/p' "$SCRIPT")
n=$(printf '%s\n' "$call" | grep -o -- '--build-hostname=' | wc -l | tr -d ' ')
[ "$n" = 1 ] && printf '%s\n' "$call" | grep -q -- '--build-hostname=build\.fluid-ng\.invalid \\$' \
    && pass "8a build.pl: --build-hostname=build.fluid-ng.invalid, once" || fail "8a build.pl: --build-hostname seen $n times, or another name"
cloned() {
    local d r
    for d in "$FLUIDNG"/sources/*/10.1.21; do
        r=$(basename "$(dirname "$d")")
        [ "$r" = packages ] || [ "$r" = zm-build ] || echo "$r"
    done
}
want=$(cloned | LC_ALL=C sort)
got=$(printf '%s\n' "$call" | grep -oE -- '--git-overrides [a-z0-9-]+\.remote=fluid-ng' | sed -E 's/^--git-overrides ([a-z0-9-]+)\.remote=fluid-ng$/\1/' | LC_ALL=C sort)
br=$(printf '%s\n' "$call" | grep -oE -- '--git-overrides [a-z0-9-]+\.branch=fluid-ng/10\.1\.21' | sed -E 's/^--git-overrides ([a-z0-9-]+)\.branch=.*/\1/' | LC_ALL=C sort)
if [ -n "$want" ] && [ "$want" = "$got" ] && [ "$want" = "$br" ]; then
    pass "8b build.pl: fluid-ng remote and branch for the $(printf '%s\n' "$want" | wc -l | tr -d ' ') repositories of sources/ ($(printf '%s ' $want))"
else
    fail "8b build.pl: repositories of sources/ and --git-overrides differ"
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/    remote /'
    diff <(printf '%s\n' "$want") <(printf '%s\n' "$br") | sed 's/^/    branch /'
fi

# 8d. zm-web-client 0027 reads the archive number in ZCSNG_BUILD_NO (the name the patches of the series keep): the script gives it from
# FLUIDNG_BUILD_NO, with the same default as --build-no (the first build of archive 2447 stopped on "ZCSNG_BUILD_NO absent").
if grep -qxF 'export ZCSNG_BUILD_NO=${FLUIDNG_BUILD_NO:-1}' "$SCRIPT"; then
    pass "8d ZCSNG_BUILD_NO is exported from FLUIDNG_BUILD_NO, as --build-no is given"
else
    fail "8d ZCSNG_BUILD_NO is not exported from FLUIDNG_BUILD_NO"
fi
# 8c. The build.pl call reads the settings under their new names, and none under its former one.
if printf '%s\n' "$call" | grep -qF -- '--build-no=${FLUIDNG_BUILD_NO:-1} ' \
    && printf '%s\n' "$call" | grep -qF -- 'gh-zm.url-prefix="$FLUIDNG_GIT_ZIMBRA" ' \
    && printf '%s\n' "$call" | grep -qF -- 'gh-ks.url-prefix="$FLUIDNG_GIT_KS" ' \
    && ! printf '%s\n' "$call" | grep -qE 'ZCSNG_GIT_ZIMBRA|ZCSNG_GIT_KS|ZCSNG_BUILD_NO'; then
    pass "8c build.pl: --build-no, gh-zm and gh-ks from FLUIDNG_BUILD_NO, FLUIDNG_GIT_ZIMBRA and FLUIDNG_GIT_KS"
else
    fail "8c build.pl: --build-no, gh-zm or gh-ks not from the new names"
    printf '%s\n' "$call" | grep -E -- '--build-no=|url-prefix=' | sed 's/^/    /'
fi

# 9. The former names, read when the new one is not set, with a notice before build.pl; the new one wins.
run
passed_guard && has "junixsocket : /home/build/w/absent/junixsocket.git " && ! has "former name" \
    && pass "9a FLUIDNG_GIT_KS read, no notice" || { fail "9a FLUIDNG_GIT_KS: rc=$RC"; show; }
run_env ZCSNG_GIT_KS=/home/build/w/ancien
passed_guard && has "junixsocket : /home/build/w/ancien/junixsocket.git " \
    && has "ZCSNG_GIT_KS: former name, read as FLUIDNG_GIT_KS" \
    && pass "9b ZCSNG_GIT_KS alone: read, said" || { fail "9b ZCSNG_GIT_KS alone: rc=$RC"; show; }
run_env FLUIDNG_GIT_KS=/home/build/w/neuf ZCSNG_GIT_KS=/home/build/w/ancien
passed_guard && has "junixsocket : /home/build/w/neuf/junixsocket.git " && ! has "ancien" && ! has "former name" \
    && pass "9c FLUIDNG_GIT_KS and ZCSNG_GIT_KS: the new one wins" || { fail "9c both: rc=$RC"; show; }
run ZCSNG_GIT_ZIMBRA=/home/build/w/zimbra ZCSNG_BUILD_NO=7
passed_guard && has "ZCSNG_GIT_ZIMBRA: former name, read as FLUIDNG_GIT_ZIMBRA" \
    && has "ZCSNG_BUILD_NO: former name, read as FLUIDNG_BUILD_NO" \
    && pass "9d ZCSNG_GIT_ZIMBRA and ZCSNG_BUILD_NO alone: read, said" || { fail "9d: rc=$RC"; show; }
run FLUIDNG_GIT_ZIMBRA=/home/build/w/z2 ZCSNG_GIT_ZIMBRA=/home/build/w/zimbra FLUIDNG_BUILD_NO=8 ZCSNG_BUILD_NO=7
passed_guard && ! has "former name" && pass "9e both names set: no notice" || { fail "9e: rc=$RC"; show; }

echo "garde-sde : $ok ok, $ko FAIL"
[ "$ko" = 0 ]
