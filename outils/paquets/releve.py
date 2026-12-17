#!/usr/bin/env python3
"""Survey of the Ubuntu packages the third-party recipes need, against a build image.

    python3 -I outils/paquets/releve.py --image zcsng-tiers:jammy-def --recettes <dir> [--rapport releve.json]

The recipes are those of build-order, read by chaine.order (the chain's own reading, never another). One container of
<image>, without network, runs releve-conteneur.py over all of them: what each build installs ($(PKG_EXTRACT), from
a dry run of make on that platform), what each debian/control declares (Build-Depends, -Indep, -Arch), and whether
the image has it, installed or provided. Then, recipe by recipe, what the image lacks, and the names of
Containerfile.tiers (DEPENDANCES, EN_COURS) that no recipe asks for. Exit code 1 if anything is lacking.
MOTEUR: container (macOS) or podman, as construire-tiers.sh.
"""

import argparse
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import chaine  # noqa: E402


def containerfile_lists(path):
    """{ARG name: [packages]} of the package lists of Containerfile.tiers."""
    text = open(path, encoding="utf-8").read()
    out = {}
    for m in re.finditer(r'^ARG (\w+)="((?:[^"\\]|\\\n)*)"', text, re.M):
        out[m.group(1)] = m.group(2).replace("\\\n", " ").split()
    return out


def run(image, recettes, recipes):
    moteur = os.environ.get("MOTEUR", "podman")
    opts = ["--arch", "amd64"] if moteur == "container" else []
    if moteur == "podman":
        opts = ["--userns=keep-id:uid=2000,gid=2000"]
    cmd = [moteur, "run", "--rm"] + opts + ["--network", "none",
           "--mount", "type=bind,source=%s,target=/w/recettes,readonly" % recettes,
           "--mount", "type=bind,source=%s,target=/w/outils,readonly" % HERE,
           image, "python3", "/w/outils/releve-conteneur.py"] + recipes
    r = subprocess.run(cmd, capture_output=True, text=True)
    lines = [json.loads(l) for l in r.stdout.splitlines() if l.startswith("{")]
    if r.returncode or len(lines) != len(recipes):
        sys.exit("conteneur : code %d, %d recettes sur %d\n%s" % (r.returncode, len(lines), len(recipes), r.stderr[-2000:]))
    return lines


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--image", required=True)
    ap.add_argument("--recettes", required=True, help="le répertoire --recettes de chaine.py")
    ap.add_argument("--containerfile", default=os.path.join(HERE, "Containerfile.tiers"))
    ap.add_argument("--rapport")
    args = ap.parse_args()
    recettes = os.path.abspath(args.recettes)
    recipes = chaine.order(recettes)
    lines = run(args.image, recettes, recipes)
    lists = containerfile_lists(args.containerfile)
    listed = set(lists.get("DEPENDANCES", [])) | set(lists.get("EN_COURS", []))
    asked = set()
    lacking = {}
    for l in lines:
        for n in l.get("pkg_extract", []):
            asked.add(n)
        for g in l.get("build_depends", []):
            asked.update(g.split(" | "))
        if l.get("manquants"):
            lacking[l["recette"]] = l["manquants"]
    print("%s : %d recettes (chaine.order), %d noms Ubuntu demandés, %d recette(s) à qui l'image manque"
          % (args.image, len(recipes), len(asked), len(lacking)))
    for r, missing in sorted(lacking.items()):
        print("  %-42s %s" % (r, ", ".join("%s (%s)" % (m["nom"], m["source"]) for m in missing)))
    for l in lines:
        for n in l.get("notes", []):
            print("  note %-37s %s" % (l["recette"], n))
    unused = sorted(listed - asked)
    print("dans DEPENDANCES ou EN_COURS, demandés par aucune recette : %s" % (" ".join(unused) or "aucun"))
    union = sorted({m["nom"] for ms in lacking.values() for m in ms})
    print("à ajouter : %s" % (" ".join(union) or "rien"))
    if args.rapport:
        with open(args.rapport, "w", encoding="utf-8") as f:
            json.dump({"image": args.image, "recettes": recettes, "nombre": len(recipes), "lignes": lines,
                       "manquants": lacking, "a_ajouter": union, "inutiles": unused}, f, indent=1, ensure_ascii=False)
            f.write("\n")
    return 1 if lacking else 0


if __name__ == "__main__":
    sys.exit(main())
