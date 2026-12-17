#!/bin/bash
# Prepare the fluid-ng branches of the Zimbra repositories we patch, for zm-build.
#
# Usage: preparer-sources.sh <fluid-ng checkout> <workspace> [version]
#
# For each sources/<repo>/<version>/ (files: base = upstream tag, arbre = expected tree,
# *.patch = git format-patch series), clone the upstream repository at <base>, apply the
# patches with git am, check the resulting tree, and push it as branch fluid-ng/<version>
# into the bare repository <workspace>/src/<repo>.git. build.pl then takes it through
# --git-overrides <repo>.remote=fluid-ng and fluid-ng.url-prefix=<workspace>/src.
#
# zm-build is the build driver itself: it is also checked out in <workspace>/zm-build.
# The script refuses to touch an existing checkout: build.pl, run with
# ENV_GIT_UPDATE_INCLUDE=__aucun__, would keep an old one without saying so.
set -euo pipefail
FLUIDNG=$(cd "$1" && pwd); W=$(mkdir -p "$2" && cd "$2" && pwd); V=${3:-10.1.21}
# Our mirror of the Zimbra organisation, not GitHub: nothing of the build is fetched from upstream.
# It is served as static files (git "dumb" HTTP), which cannot make a shallow clone. FLUIDNG_AMONT_GIT was named
# ZCSNG_AMONT_GIT before the renaming: the former name is read when the new one is not set, with a notice, until the
# next complete build.
if [ -z "${FLUIDNG_AMONT_GIT:-}" ] && [ -n "${ZCSNG_AMONT_GIT:-}" ]; then
    FLUIDNG_AMONT_GIT=$ZCSNG_AMONT_GIT
    echo "ZCSNG_AMONT_GIT: former name, read as FLUIDNG_AMONT_GIT" >&2
fi
AMONT=${FLUIDNG_AMONT_GIT:-https://miroir.eyona.com/git/Zimbra}
mkdir -p "$W/src"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for d in "$FLUIDNG"/sources/*/"$V"; do
    repo=$(basename "$(dirname "$d")")
    # The recipes of the third-party packages (Zimbra/packages) are built by outils/paquets, not by zm-build.
    [ "$repo" = packages ] && continue
    base=$(cat "$d/base"); want=$(cat "$d/arbre")
    if [ "$repo" != zm-build ] && [ -e "$W/$repo" ]; then
        echo "$repo: $W/$repo already exists, build.pl would keep it as it is. Stopping." >&2; exit 1
    fi
    git clone -q --branch "$base" "$AMONT/$repo.git" "$tmp/$repo" 2>/dev/null \
        || { echo "$repo: clone of $AMONT/$repo.git failed. Stopping." >&2; exit 1; }
    # Pin the starting point by commit, not only by tag: a tag can be moved. The content is already
    # pinned by `arbre` (post-patch tree), but this checks the exact base commit BEFORE the patches,
    # for a clear error if the mirror's tag ever drifts. Only when a base-commit file is present.
    if [ -f "$d/base-commit" ]; then
        want_commit=$(cat "$d/base-commit"); got_commit=$(git -C "$tmp/$repo" rev-parse HEAD)
        if [ "$got_commit" != "$want_commit" ]; then
            echo "$repo: base $base = $got_commit, expected $want_commit (base-commit). Did the tag move? Stopping." >&2; exit 1
        fi
    fi
    # --keep-cr: a patch of a file with CRLF line endings (zm-ajax 0003, ZMsg_fr.properties) keeps its CRs; no other patch has one.
    git -C "$tmp/$repo" switch -q -c "fluid-ng/$V"
    git -C "$tmp/$repo" -c user.name=zcs-ng -c user.email=zcs-ng@localhost \
        am -q --keep-cr --whitespace=nowarn --committer-date-is-author-date "$d"/*.patch
    got=$(git -C "$tmp/$repo" rev-parse "HEAD^{tree}")
    if [ "$got" != "$want" ]; then
        echo "$repo: tree $got, expected $want. Stopping." >&2; exit 1
    fi
    [ -d "$W/src/$repo.git" ] || git init -q --bare "$W/src/$repo.git"
    git -C "$W/src/$repo.git" config receive.shallowUpdate true
    git -C "$tmp/$repo" push -q --force "$W/src/$repo.git" "fluid-ng/$V:refs/heads/fluid-ng/$V"
    echo "$repo: $base + $(ls "$d"/*.patch | wc -l | tr -d ' ') patchs, arbre $got"
done

if [ -e "$W/zm-build" ]; then
    have=$(git -C "$W/zm-build" rev-parse "HEAD^{tree}")
    want=$(cat "$FLUIDNG/sources/zm-build/$V/arbre")
    [ "$have" = "$want" ] || { echo "zm-build: $W/zm-build n'est pas sur fluid-ng/$V. Arret." >&2; exit 1; }
else
    git clone -q --branch "fluid-ng/$V" "$W/src/zm-build.git" "$W/zm-build"
fi
echo "zm-build: $W/zm-build on fluid-ng/$V"
