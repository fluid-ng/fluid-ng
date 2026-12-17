#!/usr/bin/env python3
"""Inside the build container (dependances.py runs it): the versions the recipes build, and the zimbra-* Depends of
their debian/control, without building.

    python3 /w/outils/dependances-conteneur.py <recette>...      (recipes in build-order, as chaine.order gives them)

For each recipe, in a copy of /w/recettes (make may write while it parses): pvers, PKG_ITERATION, PKG_APPEND,
PKG_OS_TAG, pname and pname_lc from make (imprimer.mk), then, for each debian/control of the recipe, the version its
debian/changelog gives, with the stub's tokens replaced as replace-pkginfo and replace-perl-modinfo replace them
(VERSION, ITERATION, PKG_OS_TAG, ZAPPEND; MODNAME, MODNORMNAME). Every binary package of the control is taken at that
version, and ${binary:Version} and ${source:Version} with it. The zimbra-* Depends and Pre-Depends of the control
are read with the same tokens replaced. Then each of them is checked against the packages of all the recipes, with
dpkg --compare-versions. Writes one JSON line per recipe, then one line "bilan". Standard library, make, dpkg.
"""

import glob
import json
import os
import re
import shutil
import subprocess
import sys

OPS = {"<<": "lt", "<=": "le", "=": "eq", ">=": "ge", ">>": "gt"}


def make_fields(recipe_dir):
    r = subprocess.run(["make", "-s", "-f", "Makefile", "-f", "/w/outils/imprimer.mk", "imprimer"], cwd=recipe_dir,
                       capture_output=True, text=True)
    fields = dict(l.split("=", 1) for l in r.stdout.splitlines() if "=" in l)
    return fields, r.returncode


def replace_tokens(text, f):
    # The order of the stub's replace-pkginfo: VERSION, ITERATION, PKG_OS_TAG, ZAPPEND; then replace-perl-modinfo's,
    # MODNAME and MODNORMNAME, for the recipes that have them (pname, pname_lc).
    for token, key in (("VERSION", "pvers"), ("ITERATION", "pkg_iteration"), ("PKG_OS_TAG", "pkg_os_tag"),
                       ("ZAPPEND", "pkg_append")):
        text = text.replace(token, f.get(key, ""))
    if f.get("pname"):
        text = text.replace("MODNAME", f["pname"])
    if f.get("pname_lc"):
        text = text.replace("MODNORMNAME", f["pname_lc"])
    return text


def stanzas(text):
    return [s for s in re.split(r"\n[ \t]*\n", text) if s.strip()]


def field(stanza, name):
    m = re.search(r"^%s:(.*(?:\n[ \t].*)*)" % re.escape(name), stanza, re.M)
    return m.group(1).replace("\n", " ").strip() if m else ""


def parse_clauses(value):
    """[[(name, op, version)]] of a Depends value, alternatives kept together; ${...} left out."""
    out = []
    for clause in value.split(","):
        alts = []
        for alt in clause.split("|"):
            alt = re.sub(r"\[.*?\]|<.*?>", " ", alt).strip()
            m = re.match(r"^([^\s(:]+)(?::\S+)?\s*(?:\(\s*(<<|<=|=|>=|>>)\s*([^)\s]+)\s*\))?", alt)
            if m and not m.group(1).startswith("$"):
                alts.append((m.group(1), m.group(2), m.group(3)))
        if alts:
            out.append(alts)
    return out


def read_recipe(recette, d):
    fields, rc = make_fields(d)
    line = {"recette": recette, "pvers": fields.get("pvers", ""), "iteration": fields.get("pkg_iteration", ""),
            "paquets": {}, "depends": [], "notes": []}
    if rc:
        line["notes"].append("make imprimer : code %d" % rc)
    for control in sorted(glob.glob(os.path.join(d, "**", "debian", "control"), recursive=True)):
        changelog = os.path.join(os.path.dirname(control), "changelog")
        version = ""
        if os.path.isfile(changelog):
            first = open(changelog, encoding="utf-8", errors="replace").readline()
            m = re.match(r"^\S+ \(([^)]+)\)", first)
            version = replace_tokens(m.group(1), fields) if m else ""
        if not version:
            line["notes"].append("%s : pas de version lisible dans debian/changelog" % os.path.relpath(control, d))
            continue
        text = replace_tokens(open(control, encoding="utf-8", errors="replace").read(), fields)
        # dpkg's substitution variables for a package of the same source: its version.
        text = text.replace("${binary:Version}", version).replace("${source:Version}", version)
        for st in stanzas(text)[1:]:
            name = field(st, "Package")
            if not name:
                continue
            line["paquets"][name] = version
            for f in ("Pre-Depends", "Depends"):
                for alts in parse_clauses(field(st, f)):
                    if any(n.startswith("zimbra-") for n, _, _ in alts):
                        line["depends"].append({"paquet": name, "alternatives": alts})
    return line


def satisfied(have, alts):
    for n, op, v in alts:
        for got in have.get(n, []):
            if op is None or subprocess.run(["dpkg", "--compare-versions", got, OPS[op], v]).returncode == 0:
                return True
    return False


def main():
    shutil.rmtree("/tmp/w", ignore_errors=True)
    shutil.copytree("/w/recettes", "/tmp/w", symlinks=True)
    lines = []
    for recette in sys.argv[1:]:
        d = os.path.join("/tmp/w/packages", recette)
        if not os.path.isdir(d):
            lines.append({"recette": recette, "paquets": {}, "depends": [], "notes": ["répertoire absent"]})
            continue
        lines.append(read_recipe(recette, d))
    have = {}
    for l in lines:
        for n, v in l["paquets"].items():
            have.setdefault(n, []).append(v)
    unmet, outside = [], set()
    for l in lines:
        l["non_satisfaites"] = []
        for dep in l["depends"]:
            alts = dep["alternatives"]
            if satisfied(have, alts):
                continue
            text = " | ".join("%s%s" % (n, " (%s %s)" % (o, v) if o else "") for n, o, v in alts)
            # A name no recipe builds (a package of the archive, or a virtual one): said apart.
            if not any(n in have for n, _, _ in alts):
                outside.add(text)
                continue
            built = "; ".join("%s %s" % (n, "/".join(have[n])) for n, _, _ in alts if n in have)
            l["non_satisfaites"].append("%s → %s (construit : %s)" % (dep["paquet"], text, built))
            unmet.append(l["non_satisfaites"][-1])
        print(json.dumps(l, ensure_ascii=False), flush=True)
    print(json.dumps({"bilan": {"recettes": len(lines), "paquets": sum(len(l["paquets"]) for l in lines),
                                "non_satisfaites": unmet, "hors_recettes": sorted(outside)}}, ensure_ascii=False))


if __name__ == "__main__":
    main()
