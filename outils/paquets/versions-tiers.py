#!/usr/bin/env python3
"""Compares our versions of third-party packages with the highest one Zimbra publishes, for the same name.

    python3 -I outils/paquets/versions-tiers.py --notres <our .deb | Packages> \\
        --zimbra <apt mirror root | Packages>... [--suite jammy] [--rapport versions.json]
        [--controle] [--tous]

Read-only. Builds nothing, touches no repository: reads .deb files (dpkg-deb -f) and Packages files
(apt), compares the versions with `dpkg --compare-versions`, writes a report.

Goal: a package of ours must NEVER be below the one Zimbra publishes for the same name. Otherwise pin 1001
offers a downgrade, and a server migrating from Zimbra (its packages come from Zimbra) would keep its own.
Example seen: zimbra-aspell-ca 2.1.5.1-1zimbra8.7b1.22.04+zcsng1 (ours) < 2.1.5.1-1zimbra8.8b1.22.04 (Zimbra).

--notres: a directory of .deb files (read recursively) or a Packages file; our version per name (the highest
    if several). Under apt, our packages carry +zcsng<n>; `dpkg --compare-versions` handles it (8.7b1 < 8.8b1 whether
    the suffix is there or not), so whole versions are compared, with nothing removed.
--zimbra: one or more roots to walk for Packages indexes (text, .gz or .xz; one per
    directory, repositories 87, 1000, 1010, onlyoffice-1010...), or given files; the HIGHEST version per name.
    Important: the distribution tag (.22.04 / .24.04) is IN the version. Comparing jammy with noble makes no sense;
    point --notres and --zimbra at the SAME suite (our jammy .deb files against the mirror's jammy Packages), and run
    again for noble. --suite only titles the report.

Output: the packages where ours is lower (<: to fix) or equal (=: same version, to check byte by
byte with comparer.py). With --tous, also those where we are ahead (>) and those missing from Zimbra.
--controle: exit code 1 if there is at least one "<" (for the build). Without --controle, the code is 0
unless a read fails: it is a survey.
"""

import argparse
import glob
import gzip
import json
import lzma
import os
import subprocess
import sys


def lire_packages(chemin):
    """(name, arch, version) of each block of a Packages file (text, .gz or .xz)."""
    if chemin.endswith(".gz"):
        with gzip.open(chemin, "rt", encoding="utf-8", errors="replace") as f:
            texte = f.read()
    elif chemin.endswith(".xz"):
        with lzma.open(chemin, "rt", encoding="utf-8", errors="replace") as f:
            texte = f.read()
    else:
        with open(chemin, encoding="utf-8", errors="replace") as f:
            texte = f.read()
    for bloc in texte.split("\n\n"):
        nom = arch = ver = None
        for ligne in bloc.splitlines():
            if ligne.startswith("Package:"):
                nom = ligne.split(":", 1)[1].strip()
            elif ligne.startswith("Architecture:"):
                arch = ligne.split(":", 1)[1].strip()
            elif ligne.startswith("Version:"):
                ver = ligne.split(":", 1)[1].strip()
        if nom and ver:
            yield nom, arch, ver


def fichiers_packages(racines):
    """Every Packages/Packages.gz file under the roots (or the roots that are files already)."""
    for racine in racines:
        if os.path.isfile(racine):
            yield racine
            continue
        for dp, _dn, fns in os.walk(racine):
            # one index per directory: text, else .gz, else .xz
            for cand in ("Packages", "Packages.gz", "Packages.xz"):
                if cand in fns:
                    yield os.path.join(dp, cand)
                    break


def vcmp(a, op, b):
    """dpkg --compare-versions a op b (op: lt, eq, gt...)."""
    return subprocess.run(["dpkg", "--compare-versions", a, op, b]).returncode == 0


def plus_haute(versions):
    m = versions[0]
    for v in versions[1:]:
        if vcmp(v, "gt", m):
            m = v
    return m


def nos_versions(chemin):
    """name -> our highest version, from a directory of .deb files or a Packages file."""
    brut = {}
    if os.path.isdir(chemin):
        for deb in sorted(glob.glob(os.path.join(chemin, "**", "*.deb"), recursive=True)):
            r = subprocess.run(["dpkg-deb", "-f", deb, "Package", "Version"],
                               capture_output=True, text=True)
            if r.returncode != 0:
                sys.stderr.write("cannot read: %s\n" % deb)
                continue
            champs = {}
            for ligne in r.stdout.splitlines():
                cle, _, val = ligne.partition(":")
                champs[cle.strip()] = val.strip()
            nom, ver = champs.get("Package"), champs.get("Version")
            if nom and ver:
                brut.setdefault(nom, []).append(ver)
    else:
        for nom, _arch, ver in lire_packages(chemin):
            brut.setdefault(nom, []).append(ver)
    return {nom: plus_haute(vs) for nom, vs in brut.items()}


def versions_zimbra(racines):
    """name -> highest version published by Zimbra, across all repositories/architectures."""
    brut = {}
    for f in fichiers_packages(racines):
        for nom, _arch, ver in lire_packages(f):
            brut.setdefault(nom, []).append(ver)
    return {nom: plus_haute(vs) for nom, vs in brut.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--notres", required=True, help="directory of our .deb files, or a Packages file")
    ap.add_argument("--zimbra", required=True, nargs="+", help="apt mirror roots, or Packages files")
    ap.add_argument("--suite", default="", help="label for the report (jammy / noble)")
    ap.add_argument("--rapport", help="write the JSON detail here")
    ap.add_argument("--controle", action="store_true", help="exit code 1 if there is a \"<\"")
    ap.add_argument("--tous", action="store_true", help="also show \">\" and \"missing from Zimbra\"")
    args = ap.parse_args()

    notres = nos_versions(args.notres)
    zimbra = versions_zimbra(args.zimbra)
    if not notres:
        sys.stderr.write("no package of ours read from %s\n" % args.notres)
        return 2
    if not zimbra:
        sys.stderr.write("no Zimbra Packages read from %s\n" % " ".join(args.zimbra))
        return 2

    dessous, egal, devant, absent = [], [], [], []
    for nom in sorted(notres):
        notre = notres[nom]
        leur = zimbra.get(nom)
        if leur is None:
            absent.append((nom, notre))
        elif vcmp(notre, "lt", leur):
            dessous.append((nom, notre, leur))
        elif vcmp(notre, "eq", leur):
            egal.append((nom, notre, leur))
        else:
            devant.append((nom, notre, leur))

    titre = " (%s)" % args.suite if args.suite else ""
    print("=== Third-party versions%s: %d of ours, %d at Zimbra ===" % (titre, len(notres), len(zimbra)))
    print("\n-- BELOW Zimbra (%d): to fix --" % len(dessous))
    for nom, notre, leur in dessous:
        print("  %-40s  ours %-28s  <  Zimbra %s" % (nom, notre, leur))
    print("\n-- EQUAL to Zimbra (%d): same version, check the bytes (comparer.py) --" % len(egal))
    for nom, notre, leur in egal:
        print("  %-40s  %s" % (nom, notre))
    if args.tous:
        print("\n-- AHEAD of Zimbra (%d) --" % len(devant))
        for nom, notre, leur in devant:
            print("  %-40s  ours %-28s  >  Zimbra %s" % (nom, notre, leur))
        print("\n-- missing from Zimbra (%d) --" % len(absent))
        for nom, notre in absent:
            print("  %-40s  %s" % (nom, notre))

    if args.rapport:
        with open(args.rapport, "w", encoding="utf-8") as f:
            json.dump({"suite": args.suite,
                       "dessous": [{"nom": n, "notre": a, "zimbra": b} for n, a, b in dessous],
                       "egal": [{"nom": n, "notre": a, "zimbra": b} for n, a, b in egal],
                       "devant": [{"nom": n, "notre": a, "zimbra": b} for n, a, b in devant],
                       "absent": [{"nom": n, "notre": a} for n, a in absent]},
                      f, ensure_ascii=False, indent=2)
        print("\nReport: %s" % args.rapport)

    print("\nSummary%s: %d below, %d equal, %d ahead, %d missing from Zimbra."
          % (titre, len(dessous), len(egal), len(devant), len(absent)))
    if args.controle and dessous:
        sys.stderr.write("CHECK: %d package(s) below Zimbra.\n" % len(dessous))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
