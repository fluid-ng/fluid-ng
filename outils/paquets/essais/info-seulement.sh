#!/bin/bash
# Test of chaine.py --info-seulement and of what each line records (recipe_state), in a real build container:
# fake recipes in a git repository, make run by dans-conteneur.sh, MAKEFILE_LIST printed by imprimer.mk.
#   outils/paquets/essais/info-seulement.sh <work directory>
# MOTEUR: container (macOS) or podman; IMAGE: a build image with make (fluid-ng-build:jammy-amd64 by default).
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); T=$(mktemp -d "$W/info.XXXX")
export MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-fluid-ng-build:jammy-amd64}
echec=0
R=$T/recettes; mkdir -p "$R/packages/thirdparty/alpha" "$R/packages/thirdparty/beta" "$R/zimbra-package-stub/bin"
printf 'thirdparty/alpha\n RHEL6 only:\n  thirdparty/rhel\nthirdparty/beta\n' > "$R/packages/build-order"
printf 'PKG_ROOT = ../..\n' > "$R/packages/package.def"
printf 'ALPHA_VERSION = 1.0\nBETA_VERSION = 2.5\n' > "$R/packages/versions.def"
printf 'BETA_EXTRA = oui\n' > "$R/packages/beta.def"
printf 'include ../../package.def\ninclude ../../versions.def\nzname = zimbra-alpha\npvers = $(ALPHA_VERSION)\n' \
  > "$R/packages/thirdparty/alpha/Makefile"
printf 'include ../../package.def\ninclude ../../versions.def\ninclude ../../beta.def\nzname = zimbra-beta\npvers = $(BETA_VERSION)\n' \
  > "$R/packages/thirdparty/beta/Makefile"
printf '#!/bin/sh\necho UBUNTU22_64\n' > "$R/zimbra-package-stub/bin/get_plat_tag.sh"
git -C "$R/packages" init -q && git -C "$R/packages" add -A \
  && git -C "$R/packages" -c user.name=essai -c user.email=essai@localhost commit -q -m recettes
python3 -I "$Z/outils/paquets/chaine.py" --image "$IMAGE" --suite jammy --recettes "$R" --travail "$T/travail" \
  --info-seulement > "$T/sortie.txt" 2>&1
rc=$?
[ $rc = 0 ] && echo "ok    chaine.py --info-seulement: code 0" || { echo "FAIL  chaine.py --info-seulement: code $rc"; cat "$T/sortie.txt"; echec=1; }
[ ! -e "$T/travail/chaine.jsonl" ] && echo "ok    nothing built, no chaine.jsonl" || { echo "FAIL  chaine.jsonl written"; echec=1; }
python3 -I - "$T/travail/info.jsonl" "$R" <<'EOF' || echec=1
import json, subprocess, sys
info, recettes = sys.argv[1], sys.argv[2]
git = lambda repo, *a: subprocess.run(["git", "-C", repo] + list(a), capture_output=True, text=True).stdout.strip()
lines = {l["recette"]: l for l in map(json.loads, open(info))}
ok = True
def check(label, cond):
    global ok
    print(("ok    " if cond else "FAIL  ") + label)
    ok = ok and cond
check("two recipes, the RHEL6 section left out", sorted(lines) == ["thirdparty/alpha", "thirdparty/beta"])
a, b = lines["thirdparty/alpha"], lines["thirdparty/beta"]
check("zname and pvers read by make: zimbra-alpha 1.0, zimbra-beta 2.5",
      (a["zname"], a["pvers"], b["zname"], b["pvers"]) == ("zimbra-alpha", "1.0", "zimbra-beta", "2.5"))
check("tree of the recipe = git rev-parse HEAD:<recipe>, clean recipes",
      a["arbre"] == git(recettes + "/packages", "rev-parse", "HEAD:thirdparty/alpha") and a["propre"] and b["propre"])
check("tree of the recipes = HEAD^{tree}", a["arbre_recettes"] == git(recettes + "/packages", "rev-parse", "HEAD^{tree}"))
want = {p: git(recettes, "hash-object", p) for p in ("packages/package.def", "packages/versions.def", "packages/beta.def")}
check("alpha: package.def and versions.def, by their blob (MAKEFILE_LIST)",
      a["partages"] == {k: want[k] for k in ("packages/package.def", "packages/versions.def")})
check("beta: beta.def as well, included by its Makefile", b["partages"] == want)
check("nothing outside the recipes", a["hors_recettes"] == [] and b["hors_recettes"] == [])
sys.exit(0 if ok else 1)
EOF
[ "$echec" = 0 ] && echo "RESULT: pass ($T)" || echo "RESULT: fail ($T)"
exit "$echec"
