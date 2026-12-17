#!/usr/bin/env python3
"""Every zimbra-* Depends of the recipes' debian/control, met by a recipe of build-order at its version, without
building anything.

    python3 -I outils/paquets/dependances.py --image zcsng-tiers:jammy-def --recettes <dir> [--rapport dep.json]

The recipes are those of build-order, read by chaine.order. One container of <image>, without network, runs
dependances-conteneur.py over all of them: the version each recipe builds (its debian/changelog, the stub's tokens
replaced with what make says), and the zimbra-* Depends and Pre-Depends of its control. Each of them must be met by
a package of a recipe, at its version (dpkg --compare-versions). A name no recipe builds (a package of the archive)
is listed apart, and does not fail. Exit code 1 if a Depends is not met, or if a recipe could not be read. Before a
pass of ten hours: an assembly refused on a Depends found nothing more than this. chaine.py runs it (report) before
building anything, except with --seulement.
MOTEUR: container (macOS) or podman, as construire-tiers.sh.
"""

import argparse
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import chaine  # noqa: E402


def run(image, recettes, recipes):
    moteur = os.environ.get("MOTEUR", "podman")
    opts = ["--arch", "amd64"] if moteur == "container" else []
    if moteur == "podman":
        opts = ["--userns=keep-id:uid=2000,gid=2000"]
    cmd = [moteur, "run", "--rm"] + opts + ["--network", "none",
           "--mount", "type=bind,source=%s,target=/w/recettes,readonly" % recettes,
           "--mount", "type=bind,source=%s,target=/w/outils,readonly" % HERE,
           image, "python3", "/w/outils/dependances-conteneur.py"] + recipes
    r = subprocess.run(cmd, capture_output=True, text=True)
    lines = [json.loads(l) for l in r.stdout.splitlines() if l.startswith("{")]
    bilan = [l["bilan"] for l in lines if "bilan" in l]
    lines = [l for l in lines if "recette" in l]
    if r.returncode or len(lines) != len(recipes) or not bilan:
        sys.exit("conteneur : code %d, %d recettes sur %d\n%s" % (r.returncode, len(lines), len(recipes), r.stderr[-2000:]))
    return lines, bilan[0]


def report(image, recettes, recipes, rapport=None):
    """The check over <recipes>, what it found printed, and written to <rapport> when given. 1 if a Depends is not
    met or a recipe could not be read, else 0. chaine.py calls it before any build."""
    lines, bilan = run(image, recettes, recipes)
    unread = [l["recette"] for l in lines if not l["paquets"]]
    print("%s : %d recettes (chaine.order), %d paquets, %d dépendance(s) zimbra-* non satisfaite(s)"
          % (image, len(recipes), bilan["paquets"], len(bilan["non_satisfaites"])))
    for u in bilan["non_satisfaites"]:
        print("  NON SATISFAITE  " + u)
    for r in unread:
        print("  ILLISIBLE       %s : aucun paquet lu" % r)
    for l in lines:
        for n in l.get("notes", []):
            print("  note %-37s %s" % (l["recette"], n))
    print("hors des recettes (l'archive, ou un nom virtuel), sans effet : %s" % ("; ".join(bilan["hors_recettes"]) or "aucun"))
    if rapport:
        with open(rapport, "w", encoding="utf-8") as f:
            json.dump({"image": image, "recettes": recettes, "lignes": lines, "bilan": bilan}, f, indent=1,
                      ensure_ascii=False)
            f.write("\n")
    return 1 if bilan["non_satisfaites"] or unread else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--image", required=True)
    ap.add_argument("--recettes", required=True, help="le répertoire --recettes de chaine.py")
    ap.add_argument("--rapport")
    args = ap.parse_args()
    recettes = os.path.abspath(args.recettes)
    return report(args.image, recettes, chaine.order(recettes), args.rapport)


if __name__ == "__main__":
    sys.exit(main())
