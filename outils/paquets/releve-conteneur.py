#!/usr/bin/env python3
"""Inside the build container (releve.py runs it): the Ubuntu packages each recipe needs, and those the image lacks.

    python3 /w/outils/releve-conteneur.py <recipe>...       (recipes in build-order, as chaine.order gives them)

For each recipe, in a copy of /w/recettes (make may write while it parses):
- what its build installs: make -n build, $(PKG_EXTRACT) replaced by a marker, so that every install the build
  would run is seen, whatever target or variable (UBUNTU.def, $(BUILD_PLATFORM)) it comes from;
- what its packaging declares: Build-Depends, Build-Depends-Indep and Build-Depends-Arch of every debian/control of
  the recipe;
then each Ubuntu name (zimbra-* are the chain's) against the packages installed in this image, provided names
included. Writes one JSON line per recipe on stdout. Standard library, make, dpkg-query.
"""

import glob
import json
import os
import re
import shutil
import subprocess
import sys

# Not starting with @, + or -: make would take them for a recipe prefix and strip them.
MARK = "FLUIDNG_PKG_EXTRACT_MARK"
STOP = {"&&", "||", ";", "|", "\\", ")", "fi", "then", "else"}


def installed():
    """{name: provider} of every installed package and every name an installed package provides."""
    out = subprocess.run(["dpkg-query", "-W", "-f", "${Package}\t${db:Status-Abbrev}\t${Provides}\n"],
                         capture_output=True, text=True).stdout
    have = {}
    for line in out.splitlines():
        name, status, provides = (line.split("\t") + ["", ""])[:3]
        if not status.startswith("ii"):
            continue
        have.setdefault(name, name)
        for p in provides.split(","):
            p = p.strip().split(" ")[0].split(":")[0]
            if p:
                have.setdefault(p, name)
    return have


def make_installs(recipe_dir):
    """Names given to $(PKG_EXTRACT) by a dry run of the build, and make's complaint if any."""
    names, notes = [], []
    for target in ("build", "pkgadd"):
        r = subprocess.run(["make", "-n", target, "PKG_EXTRACT=" + MARK], cwd=recipe_dir, capture_output=True,
                           text=True)
        if r.returncode == 0 or MARK in r.stdout:
            break
        notes.append("make -n %s: %s" % (target, (r.stderr.strip().splitlines() or ["?"])[-1][:160]))
    for line in r.stdout.replace("\\\n", " ").splitlines():  # a command continued over lines is one line
        parts = line.split(MARK)
        for after in parts[1:]:
            for tok in after.replace(";", " ; ").split():
                if tok in STOP:
                    break
                if tok.startswith("-") or tok.startswith("$") or "=" in tok:
                    continue
                names.append(tok)
        if "apt-get" in line and MARK not in line and "purge" not in line:
            notes.append("apt-get without PKG_EXTRACT: %s" % line.strip()[:160])
    return names, notes


FIELDS = ("Build-Depends", "Build-Depends-Indep", "Build-Depends-Arch")


def control_depends(recipe_dir):
    """[(field, [alternative names])] of every debian/control under the recipe."""
    groups = []
    for path in sorted(glob.glob(os.path.join(recipe_dir, "**", "debian", "control"), recursive=True)):
        text = open(path, encoding="utf-8", errors="replace").read()
        source = re.split(r"\n[ \t]*\n", text)[0] + "\n"  # a blank line may hold spaces
        for field in FIELDS:
            m = re.search(r"^%s:(.*(?:\n[ \t].*)*)" % re.escape(field), source, re.M)
            if not m:
                continue
            for dep in m.group(1).replace("\n", " ").split(","):
                alts = []
                for alt in dep.split("|"):
                    alt = re.sub(r"\[.*?\]|<.*?>|\(.*?\)", " ", alt).strip()
                    name = alt.split(" ")[0].split(":")[0] if alt else ""
                    if name and not name.startswith("$"):
                        alts.append(name)
                if alts:
                    groups.append((field, alts))
    return groups


def main():
    have = installed()
    shutil.rmtree("/tmp/w", ignore_errors=True)
    shutil.copytree("/w/recettes", "/tmp/w", symlinks=True)
    for recette in sys.argv[1:]:
        d = os.path.join("/tmp/w/packages", recette)
        line = {"recette": recette}
        if not os.path.isdir(d):
            line["erreur"] = "directory missing"
            print(json.dumps(line, ensure_ascii=False), flush=True)
            continue
        installs, notes = make_installs(d)
        groups = control_depends(d)
        ubuntu_installs = sorted(set(n for n in installs if not n.startswith("zimbra-")))
        missing = []
        for n in ubuntu_installs:
            if n not in have:
                missing.append({"nom": n, "source": "PKG_EXTRACT"})
        seen = set()
        for field, alts in groups:
            if all(a.startswith("zimbra-") for a in alts):
                continue
            key = " | ".join(alts)
            if key in seen:
                continue
            seen.add(key)
            if not any(a in have for a in alts):
                missing.append({"nom": key, "source": field})
        line.update({"pkg_extract": ubuntu_installs,
                     "zimbra_pkg_extract": sorted(set(n for n in installs if n.startswith("zimbra-"))),
                     "build_depends": sorted(seen), "manquants": missing, "notes": notes})
        print(json.dumps(line, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
