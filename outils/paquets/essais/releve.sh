#!/bin/bash
# Essay of releve.py, the survey of the Ubuntu packages the recipes need, in a real build container: fake recipes
# whose installs come from a per-platform variable, a line continued over two, a target prefixed with @, and whose
# debian/control has Build-Depends-Indep over two lines, an alternative, a blank line holding spaces.
#   outils/paquets/essais/releve.sh <travail>
# MOTEUR: container (macOS) or podman; IMAGE: a build image with make and python3 (zcsng-build:jammy-amd64 by default).
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,6p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); T=$(mktemp -d "$W/releve.XXXX")
export MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-zcsng-build:jammy-amd64}
echec=0
R=$T/recettes; P=$R/packages
mkdir -p "$P/thirdparty/alpha" "$P/thirdparty/beta/zimbra-beta/debian" "$P/thirdparty/rhel" "$R/zimbra-package-stub/bin"
printf 'thirdparty/alpha\n RHEL6 only:\n  thirdparty/rhel\nthirdparty/beta\n' > "$P/build-order"
printf 'BUILD_PLATFORM ?= $(shell sh ../../../zimbra-package-stub/bin/get_plat_tag.sh)\n' > "$P/package.def"
printf '#!/bin/sh\necho UBUNTU22_64\n' > "$R/zimbra-package-stub/bin/get_plat_tag.sh"
# alpha: one name only on Ubuntu 22.04 and 24.04, as the recipes' UBUNTU.def and $(BUILD_PLATFORM) give them.
cat > "$P/thirdparty/alpha/Makefile" <<'EOF'
include ../../package.def
extra = $(if $(filter UBUNTU22_64 UBUNTU24_64,$(BUILD_PLATFORM)),fluidng-essai-absent-a)$(if $(filter RHEL9_64,$(BUILD_PLATFORM)),fluidng-essai-rhel)
build: pkgadd
	echo construit
pkgadd:
	@$(PKG_EXTRACT) zimbra-perl-base make \
	  $(extra) && true
EOF
# beta: no install of its own; its control declares, in the source paragraph only.
printf 'build:\n\techo construit\n' > "$P/thirdparty/beta/Makefile"
printf 'Source: zimbra-beta\nBuild-Depends: make, zimbra-base, awk | fluidng-essai-absent-c\nBuild-Depends-Indep: fluidng-essai-absent-b (>= 1.0) [amd64],\n perl\n  \nPackage: zimbra-beta\nBuild-Depends-Arch: fluidng-essai-binaire\n' \
  > "$P/thirdparty/beta/zimbra-beta/debian/control"
printf 'build:\n\t$(PKG_EXTRACT) fluidng-essai-rhel6\n' > "$P/thirdparty/rhel/Makefile"
printf 'ARG DEPENDANCES="make perl \\\n fluidng-essai-inutile"\nARG EN_COURS="fluidng-essai-absent-a"\nARG EXECUTION="fluidng-essai-execution"\n' \
  > "$T/Containerfile"
python3 -I "$Z/outils/paquets/releve.py" --image "$IMAGE" --recettes "$R" --containerfile "$T/Containerfile" \
  --rapport "$T/releve.json" > "$T/sortie.txt" 2>&1
rc=$?
[ $rc = 1 ] && echo "ok    releve.py : code 1, il manque des paquets" || { echo "ÉCHEC releve.py : code $rc, 1 attendu"; cat "$T/sortie.txt"; echec=1; }
python3 -I - "$T/releve.json" "$T/sortie.txt" <<'EOF' || echec=1
import json, sys
r = json.load(open(sys.argv[1]))
out = open(sys.argv[2], encoding="utf-8").read()
lines = {l["recette"]: l for l in r["lignes"]}
ok = True
def check(label, cond):
    global ok
    print(("ok    " if cond else "ÉCHEC ") + label)
    ok = ok and cond
check("deux recettes (chaine.order), la section RHEL6 écartée", r["nombre"] == 2 and sorted(lines) == ["thirdparty/alpha", "thirdparty/beta"])
a, b = lines["thirdparty/alpha"], lines["thirdparty/beta"]
check("alpha : make -n, variable de plateforme, ligne continuée, préfixe @",
      a["pkg_extract"] == ["fluidng-essai-absent-a", "make"] and a["zimbra_pkg_extract"] == ["zimbra-perl-base"])
check("alpha : manque ce que l'image n'a pas, même listé dans EN_COURS",
      a["manquants"] == [{"nom": "fluidng-essai-absent-a", "source": "PKG_EXTRACT"}])
check("beta : paragraphe source seul, Build-Depends-Indep sur deux lignes, zimbra-* écartés",
      b["build_depends"] == ["awk | fluidng-essai-absent-c", "fluidng-essai-absent-b", "make", "perl"])
check("beta : une alternative fournie (awk, par mawk) suffit ; manque fluidng-essai-absent-b",
      b["manquants"] == [{"nom": "fluidng-essai-absent-b", "source": "Build-Depends-Indep"}])
check("à ajouter : les deux, rien de plus", r["a_ajouter"] == ["fluidng-essai-absent-a", "fluidng-essai-absent-b"])
check("demandé par aucune recette : fluidng-essai-inutile (EXECUTION n'est pas relevé)", r["inutiles"] == ["fluidng-essai-inutile"])
check("sortie : une ligne par recette à qui l'image manque", "2 recette(s) à qui l'image manque" in out)
sys.exit(0 if ok else 1)
EOF
[ "$echec" = 0 ] && echo "RÉSULTAT : conforme ($T)" || echo "RÉSULTAT : en échec ($T)"
exit "$echec"
