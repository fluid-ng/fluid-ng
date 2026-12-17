#!/usr/bin/env python3 -I
"""The order of the versions across the renaming's archive, by the real dpkg.

For each package of the archive in service, the version of the same package in the new archive must sort ABOVE it
(`dpkg --compare-versions new gt old`), or apt would never replace it. Lists the refused ones; exit code 1 if any.

    python3 -I essais/suffixe.py --ancienne <dir of .deb or file "name version" lines> --neuve <same>
    python3 -I essais/suffixe.py --ancienne ... --neuve ... --suffixe-neuf   # the rename of the suffix is applied to the old
                                                                             # versions to see what a rename WITHOUT a
                                                                             # numbering of its own would give

A line « name version » or a directory of .deb files (read by dpkg-deb). dpkg must be there: on the Mac, run it on the forge.
"""
import argparse, os, re, shutil, subprocess, sys


def read(src):
    out = {}
    if os.path.isdir(src):
        for f in sorted(os.listdir(src)):
            if f.endswith(".deb"):
                p = os.path.join(src, f)
                r = subprocess.run(["dpkg-deb", "-f", p, "Package", "Version"], capture_output=True, text=True, check=True)
                d = dict(l.split(": ", 1) for l in r.stdout.splitlines() if ": " in l)
                out[d["Package"]] = d["Version"]
    else:
        for l in open(src, encoding="utf-8"):
            parts = l.split()
            if len(parts) >= 2 and not l.startswith("#"):
                out[parts[0]] = parts[1]
    return out


def cmp(new, old, op):
    return subprocess.run(["dpkg", "--compare-versions", new, op, old]).returncode == 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ancienne", required=True)
    ap.add_argument("--neuve", required=True)
    ap.add_argument("--suffixe-neuf", action="store_true", help="the old versions with +zcsng<n> read as +fluidng<n> (the red case)")
    a = ap.parse_args()
    if not shutil.which("dpkg"):
        print("ÉCHEC dpkg absent : à lancer sur la forge (Debian ou Ubuntu)"); return 2
    old, new = read(a.ancienne), read(a.neuve)
    if a.suffixe_neuf:
        new = {p: re.sub(r"\+zcsng([0-9]+)$", r"+fluidng\1", v) for p, v in old.items()}
    refused, unchanged, compared = [], 0, 0
    for p in sorted(set(old) & set(new)):
        compared += 1
        if new[p] == old[p]:
            unchanged += 1      # the same package, not rebuilt: nothing to replace, nothing refused
        elif not cmp(new[p], old[p], "gt"):
            refused.append("%s %s !> %s" % (p, new[p], old[p]))
    for r in refused:
        print("REFUSÉ", r)
    print("suffixe : %d paquet(s) comparé(s), %d inchangé(s), %d refusé(s)" % (compared, unchanged, len(refused)))
    return 1 if refused else 0


sys.exit(main())
