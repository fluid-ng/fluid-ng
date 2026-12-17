#!/bin/bash
# Test of the Depends check that chaine.py runs before any build (dependances.py), in a real build container:
# two fake recipes, zimbra-beta asking zimbra-alpha at a release its recipe does not build.
#   outils/paquets/essais/dependances.sh <work directory>
# MOTEUR: container (macOS) or podman; IMAGE: a build image with make, dpkg and python3 (fluid-ng-build:jammy-amd64 by
# default). The builds the chain then tries fail: the fake recipes have no build target, the test needs none.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,6p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); T=$(mktemp -d "$W/dep.XXXX")
export MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy-amd64}
echec=0
vrai() { # vrai <label> -- <command>...: the command must succeed
  local label="$1"; shift 2
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "FAIL $label"; echec=1; fi
}
faux() { # faux <label> -- <command>...: the command must fail
  local label="$1"; shift 2
  if "$@" > /dev/null 2>&1; then echo "FAIL $label"; echec=1; else echo "ok    $label"; fi
}
R=$T/recettes; P=$R/packages
recipe() { # recipe <name> <version> <Depends or empty>: a recipe whose control builds zimbra-<name>
  local d="$P/thirdparty/$1"
  mkdir -p "$d/zimbra-$1/debian"
  printf 'include ../../package.def\nzname = zimbra-%s\npvers = %s\nPKG_ITERATION = 1zimbra8.7b1\n' "$1" "$2" > "$d/Makefile"
  printf 'Source: zimbra-%s\n\nPackage: zimbra-%s\nArchitecture: amd64\n' "$1" "$1" > "$d/zimbra-$1/debian/control"
  [ -n "$3" ] && printf 'Depends: %s\n' "$3" >> "$d/zimbra-$1/debian/control"
  printf 'zimbra-%s (VERSION-ITERATIONZAPPEND) unstable; urgency=medium\n' "$1" > "$d/zimbra-$1/debian/changelog"
}
commit() { git -C "$P" add -A && git -C "$P" -c user.name=essai -c user.email=essai@localhost commit -q -m "$1"; }
chaine() { # chaine <name> <options>...: chaine.py on <R>, its output in <T>/<name>.txt, its code in <T>/<name>.code
  local n="$1"; shift
  python3 -I "$Z/outils/paquets/chaine.py" --image "$IMAGE" --suite jammy --recettes "$R" --travail "$T/$n" "$@" \
    > "$T/$n.txt" 2>&1
  echo $? > "$T/$n.code"
}
code() { [ "$(cat "$T/$1.code")" = "$2" ]; }
lines() { [ "$(grep -c '' "$T/$1/chaine.jsonl" 2> /dev/null)" = "$2" ]; }
unmet() { python3 -I -c 'import json, sys; sys.exit(len(json.load(open(sys.argv[1]))["bilan"]["non_satisfaites"]) != int(sys.argv[2]))' "$T/$1/dependances.json" "$2"; }

mkdir -p "$P" "$R/zimbra-package-stub/bin"
printf 'thirdparty/alpha\nthirdparty/beta\n' > "$P/build-order"
printf 'PKG_ROOT = ../..\n' > "$P/package.def"
printf '#!/bin/sh\necho UBUNTU22_64\n' > "$R/zimbra-package-stub/bin/get_plat_tag.sh"
recipe alpha 1.0 ""
recipe beta 2.5 "zimbra-alpha (>= 1.0-1zimbra8.7b2ZAPPEND), zimbra-ailleurs"
git -C "$P" init -q && commit "wrong tree"
MSG="UNMET           zimbra-beta → zimbra-alpha (>= 1.0-1zimbra8.7b2) (built: zimbra-alpha 1.0-1zimbra8.7b1)"

echo "-- wrong tree: beta asks alpha 1zimbra8.7b2, its recipe builds 1zimbra8.7b1"
chaine faux
vrai "whole pass: code 1" -- code faux 1
vrai "whole pass: the dependency named, with what the recipe builds" -- grep -qF "$MSG" "$T/faux.txt"
vrai "whole pass: \"nothing is built\", the report named" -- grep -qF "nothing is built ($T/faux/dependances.json)" "$T/faux.txt"
vrai "whole pass: nothing built, no chaine.jsonl nor output" -- test ! -e "$T/faux/chaine.jsonl" -a ! -e "$T/faux/sorties/thirdparty_alpha"
vrai "whole pass: dependances.json, one unmet" -- unmet faux 1
chaine depuis --depuis thirdparty/beta
vrai "--depuis thirdparty/beta: whole build-order checked, code 1, nothing built" -- \
  bash -c '[ "$(cat "$1.code")" = 1 ] && grep -qF "$2" "$1.txt" && [ ! -e "$1/chaine.jsonl" ]' _ "$T/depuis" "$MSG"
chaine seulement --seulement thirdparty/alpha
vrai "--seulement thirdparty/alpha: no check, no dependances.json" -- \
  bash -c '! grep -q "unmet zimbra-\* dependency(ies)" "$1.txt" && [ ! -e "$1/dependances.json" ]' _ "$T/seulement"
vrai "--seulement thirdparty/alpha: the build tried, one line in chaine.jsonl" -- lines seulement 1
chaine info --info-seulement
vrai "--info-seulement: code 0, two lines in info.jsonl, no check" -- \
  bash -c '[ "$(cat "$1.code")" = 0 ] && [ "$(grep -c "" "$1/info.jsonl")" = 2 ] && [ ! -e "$1/dependances.json" ]' _ "$T/info"

echo "-- fixed tree, and a third recipe without debian/control"
recipe beta 2.5 "zimbra-alpha (>= 1.0-1zimbra8.7b1ZAPPEND), zimbra-ailleurs"
mkdir -p "$P/thirdparty/gamma"
printf 'include ../../package.def\nzname = zimbra-gamma\npvers = 3.0\n' > "$P/thirdparty/gamma/Makefile"
printf 'thirdparty/alpha\nthirdparty/beta\nthirdparty/gamma\n' > "$P/build-order"
commit "unreadable"
chaine illisible
vrai "unreadable recipe: code 1, named, nothing built" -- \
  bash -c '[ "$(cat "$1.code")" = 1 ] && grep -qF "UNREADABLE      thirdparty/gamma: no package read" "$1.txt" && [ ! -e "$1/chaine.jsonl" ]' _ "$T/illisible"

echo "-- fixed tree, two recipes"
printf 'thirdparty/alpha\nthirdparty/beta\n' > "$P/build-order"
commit "fixed tree"
chaine bon
vrai "fixed tree: 0 unmet" -- grep -qF "2 recipes (chaine.order), 2 packages, 0 unmet zimbra-* dependency(ies)" "$T/bon.txt"
vrai "fixed tree: zimbra-ailleurs reported separately, no effect" -- grep -qF "no effect: zimbra-ailleurs" "$T/bon.txt"
vrai "fixed tree: dependances.json, none unmet" -- unmet bon 0
vrai "fixed tree: the pass goes on, alpha tried (chaine.jsonl)" -- bash -c 'grep -q "\"recette\": \"thirdparty/alpha\"" "$1"' _ "$T/bon/chaine.jsonl"
faux "fixed tree: no \"nothing is built\"" -- grep -qF "nothing is built" "$T/bon.txt"

[ "$echec" = 0 ] && echo "RESULT: pass ($T)" || echo "RESULT: fail ($T)"
exit "$echec"
