#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Guard of an assembly: each third-party recipe that the line changes has its package in it, at the version of the recipe.

Usage: python3 -I outils/depot/tiers-recettes.py <jammy|noble> <assembly directory> <info.jsonl>
           --recettes <packages directory> --patchs <sources/packages/10.1.21> --depuis <n>

<info.jsonl>  chaine.py --info-seulement run on the recipes as they are (the file assembler.py --info reads): zname and pvers of each.
<assembly>    the directory assembler.py wrote (the .deb files under their canonical names).
--patchs, --depuis  the series of patches of the packages repository, and the number of the last patch of the previous GA (0127 for
              GA 154): the recipes that the patches after it touch (the thirdparty/<x> and zimbra/<x> paths of their diffs) are the
              recipes of the line.
--recettes    the recipes' tree (packages/): the iteration that the first line of <recipe>/<zname>/debian/changelog names
              (VERSION-1zimbra8.7b3ZAPPEND), when it gives one, is part of the version asked.

For each recipe of the line, the assembly must hold at least one package named zname (or zname-lib, -dev, -client, -server, -dbg), and
all of them must be at the recipe's version: pvers, the iteration when known, and "+zcsng<n>". Why: assembler.py --pool takes
whatever the pool holds, without asking the recipes: the first assembly of the rehearsal kit of GA 154 (2026-12-21) carried the
pool of GA 153, so the five packages that the patches 0128 to 0133 change (Mail-SPF 3.20261105, Net-Server 2.014, Cache-FastMmap
1.67, TimeDate 2.36, cluebringer 8.7b3) were the old ones, and nothing said so. Only the recipes of the line are asked, not the
whole chain: a recipe that no patch touches keeps the package of the pool it comes from.
Exit 0: all there. Exit 1: at least one recipe without its package at its version (each said, with the versions found).
Exit 2: a file unreadable or an argument wrong. Writes nothing. Standard library only.
"""

import argparse
import glob
import json
import os
import re
import sys

SUFFIXES = ("lib", "dev", "client", "server", "dbg")
DEB = re.compile(r"^(?P<n>[^_]+)_(?P<v>[^_]+)_(?P<a>[^_]+)\.deb$")
CHANGELOG = re.compile(r"^\S+ \((?:VERSION|[^-)]*)-(?P<it>[^)]*?)ZAPPEND\)")


def recipes_of_the_line(patches, since):
    out = {}
    for f in sorted(glob.glob(os.path.join(patches, "[0-9][0-9][0-9][0-9]-*.patch"))):
        if int(os.path.basename(f)[:4]) <= since:
            continue
        for line in open(f, encoding="utf-8", errors="replace"):
            m = re.match(r"^diff --git a/((?:thirdparty|zimbra)/[^/\s]+)/", line)
            if m:
                out.setdefault(m.group(1), set()).add(os.path.basename(f)[:4])
    return out


def iteration(recettes, recipe, zname):
    path = os.path.join(recettes, recipe, zname, "debian", "changelog")
    try:
        first = open(path, encoding="utf-8").readline()
    except OSError:
        return None
    m = CHANGELOG.match(first)
    it = m.group("it") if m else None
    return it if it and it == it.lower() and "iteration" not in it.lower() else None


def main(argv):
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("suite", choices=("jammy", "noble"))
    ap.add_argument("assembly")
    ap.add_argument("info")
    ap.add_argument("--recettes", required=True)
    ap.add_argument("--patchs", required=True)
    ap.add_argument("--depuis", type=int, required=True)
    try:
        a = ap.parse_args(argv[1:])
    except SystemExit:
        print("Usage: tiers-recettes.py <jammy|noble> <assembly> <info.jsonl> --recettes <dir> --patchs <dir> --depuis <n>",
              file=sys.stderr)
        return 2
    try:
        found = {}
        for f in os.listdir(a.assembly):
            m = DEB.match(f)
            if m:
                found.setdefault(m.group("n"), set()).add(m.group("v"))
        info = {}
        for l in open(a.info, encoding="utf-8"):
            if l.strip():
                e = json.loads(l)
                info[e.get("recette")] = e
        line = recipes_of_the_line(a.patchs, a.depuis)
    except (OSError, ValueError) as e:
        print("tiers-recettes: %s" % e, file=sys.stderr)
        return 2
    if not line:
        print("tiers-recettes: no recipe touched by the patches after %04d in %s" % (a.depuis, a.patchs), file=sys.stderr)
        return 2
    bad, ok = [], 0
    for r in sorted(line):
        e = info.get(r)
        if not e or not e.get("zname"):
            bad.append((r, "?", "recipe missing from info.jsonl (or failed): run chaine.py --info-seulement again", []))
            continue
        zname, pvers = e["zname"], e.get("pvers") or ""
        it = iteration(a.recettes, r, zname)
        pattern = re.compile(r"^%s-%s(\.[0-9.]+)?\+zcsng[0-9]+$" % (re.escape(pvers), re.escape(it))) if it \
            else re.compile(r"^%s(-[^+]*)?\+zcsng[0-9]+$" % re.escape(pvers))
        group = {n: sorted(v) for n, v in found.items() if n == zname or n in {"%s-%s" % (zname, s) for s in SUFFIXES}}
        want = "%s-%s" % (pvers, it) if it else pvers
        wrong = [(n, v) for n, vs in group.items() for v in vs if not pattern.match(v)]
        if group and not wrong:
            ok += 1
        else:
            have = ["%s %s" % (n, v) for n, vs in sorted(group.items()) for v in vs]
            bad.append((r, zname, want, have))
    print("tiers-recettes %s: %d recipe(s) of the line (patches after %04d), %d with their package at their version"
          % (a.suite, len(line), a.depuis, ok))
    for r, zname, want, have in bad:
        print("MISSING %s (patches %s): %s at %s not in the assembly (found: %s)"
              % (r, ", ".join(sorted(line[r])), zname, want, ", ".join(have) or "no package of this name"))
    if bad:
        print("%d recipe(s) without their package at their version: refused" % len(bad))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
