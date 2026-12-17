#!/bin/bash
# Essay of the Depends check that chaine.py runs before any build (dependances.py), in a real build container:
# two fake recipes, zimbra-beta asking zimbra-alpha at a release its recipe does not build.
#   outils/paquets/essais/dependances.sh <travail>
# MOTEUR: container (macOS) or podman; IMAGE: a build image with make, dpkg and python3 (zcsng-build:jammy-amd64 by
# default). The builds the chain then tries fail: the fake recipes have no build target, the essay needs none.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,6p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd); T=$(mktemp -d "$W/dep.XXXX")
export MOTEUR=${MOTEUR:-$(command -v container > /dev/null && echo container || echo podman)}
IMAGE=${IMAGE:-zcsng-build:jammy-amd64}
echec=0
vrai() { # vrai <label> -- <command>...: the command must succeed
  local label="$1"; shift 2
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "ÉCHEC $label"; echec=1; fi
}
faux() { # faux <label> -- <command>...: the command must fail
  local label="$1"; shift 2
  if "$@" > /dev/null 2>&1; then echo "ÉCHEC $label"; echec=1; else echo "ok    $label"; fi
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
git -C "$P" init -q && commit "arbre faux"
MSG="NON SATISFAITE  zimbra-beta → zimbra-alpha (>= 1.0-1zimbra8.7b2) (construit : zimbra-alpha 1.0-1zimbra8.7b1)"

echo "-- arbre faux : beta demande alpha 1zimbra8.7b2, sa recette construit 1zimbra8.7b1"
chaine faux
vrai "passe entière : code 1" -- code faux 1
vrai "passe entière : la dépendance nommée, avec ce que la recette construit" -- grep -qF "$MSG" "$T/faux.txt"
vrai "passe entière : « rien n'est construit », le rapport nommé" -- grep -qF "rien n'est construit ($T/faux/dependances.json)" "$T/faux.txt"
vrai "passe entière : rien de construit, pas de chaine.jsonl ni de sortie" -- test ! -e "$T/faux/chaine.jsonl" -a ! -e "$T/faux/sorties/thirdparty_alpha"
vrai "passe entière : dependances.json, une non satisfaite" -- unmet faux 1
chaine depuis --depuis thirdparty/beta
vrai "--depuis thirdparty/beta : tout build-order contrôlé, code 1, rien de construit" -- \
  bash -c '[ "$(cat "$1.code")" = 1 ] && grep -qF "$2" "$1.txt" && [ ! -e "$1/chaine.jsonl" ]' _ "$T/depuis" "$MSG"
chaine seulement --seulement thirdparty/alpha
vrai "--seulement thirdparty/alpha : pas de contrôle, pas de dependances.json" -- \
  bash -c '! grep -q "dépendance(s) zimbra-\*" "$1.txt" && [ ! -e "$1/dependances.json" ]' _ "$T/seulement"
vrai "--seulement thirdparty/alpha : la construction tentée, une ligne dans chaine.jsonl" -- lines seulement 1
chaine info --info-seulement
vrai "--info-seulement : code 0, deux lignes dans info.jsonl, pas de contrôle" -- \
  bash -c '[ "$(cat "$1.code")" = 0 ] && [ "$(grep -c "" "$1/info.jsonl")" = 2 ] && [ ! -e "$1/dependances.json" ]' _ "$T/info"

echo "-- arbre corrigé, et une troisième recette sans debian/control"
recipe beta 2.5 "zimbra-alpha (>= 1.0-1zimbra8.7b1ZAPPEND), zimbra-ailleurs"
mkdir -p "$P/thirdparty/gamma"
printf 'include ../../package.def\nzname = zimbra-gamma\npvers = 3.0\n' > "$P/thirdparty/gamma/Makefile"
printf 'thirdparty/alpha\nthirdparty/beta\nthirdparty/gamma\n' > "$P/build-order"
commit "illisible"
chaine illisible
vrai "recette illisible : code 1, nommée, rien de construit" -- \
  bash -c '[ "$(cat "$1.code")" = 1 ] && grep -qF "ILLISIBLE       thirdparty/gamma : aucun paquet lu" "$1.txt" && [ ! -e "$1/chaine.jsonl" ]' _ "$T/illisible"

echo "-- arbre corrigé, deux recettes"
printf 'thirdparty/alpha\nthirdparty/beta\n' > "$P/build-order"
commit "arbre corrigé"
chaine bon
vrai "arbre corrigé : 0 non satisfaite" -- grep -qF "2 recettes (chaine.order), 2 paquets, 0 dépendance(s) zimbra-* non satisfaite(s)" "$T/bon.txt"
vrai "arbre corrigé : zimbra-ailleurs dit à part, sans effet" -- grep -qF "sans effet : zimbra-ailleurs" "$T/bon.txt"
vrai "arbre corrigé : dependances.json, aucune non satisfaite" -- unmet bon 0
vrai "arbre corrigé : la passe continue, alpha tenté (chaine.jsonl)" -- bash -c 'grep -q "\"recette\": \"thirdparty/alpha\"" "$1"' _ "$T/bon/chaine.jsonl"
faux "arbre corrigé : pas de « rien n'est construit »" -- grep -qF "rien n'est construit" "$T/bon.txt"

[ "$echec" = 0 ] && echo "RÉSULTAT : conforme ($T)" || echo "RÉSULTAT : en échec ($T)"
exit "$echec"
