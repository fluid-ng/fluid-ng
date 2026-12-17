#!/usr/bin/env python3
"""Compare nos versions de paquets tiers à la plus haute que Zimbra publie, pour le même nom.

    python3 -I outils/paquets/versions-tiers.py --notres <nos .deb | Packages> \\
        --zimbra <racine miroir apt | Packages>... [--suite jammy] [--rapport versions.json]
        [--controle] [--tous]

Lecture seule. Ne construit rien, ne touche à aucun dépôt : lit des .deb (dpkg-deb -f) et des fichiers Packages
(apt), compare les versions avec `dpkg --compare-versions`, écrit un rapport.

But : un paquet à nous ne doit JAMAIS être en dessous de celui que Zimbra publie pour le même nom. Sinon le pin 1001
propose une descente, et un serveur qui migre depuis Zimbra (ses paquets viennent de Zimbra) garderait les siens.
Exemple vu : zimbra-aspell-ca 2.1.5.1-1zimbra8.7b1.22.04+zcsng1 (à nous) < 2.1.5.1-1zimbra8.8b1.22.04 (Zimbra).

--notres : un répertoire de .deb (lus récursivement) ou un fichier Packages ; notre version par nom (la plus haute
    si plusieurs). Sous apt, nos paquets portent +zcsng<n> ; `dpkg --compare-versions` le gère (8.7b1 < 8.8b1 que le
    suffixe soit là ou non), donc on compare les versions entières, sans rien retirer.
--zimbra : une ou plusieurs racines à parcourir pour les index Packages (texte, .gz ou .xz ; un seul par
    répertoire, dépôts 87, 1000, 1010, onlyoffice-1010...), ou des fichiers précis ; version la PLUS HAUTE par nom.
    Important : le tag de distribution (.22.04 / .24.04) est DANS la version. Comparer jammy à noble n'a pas de sens ;
    pointer --notres et --zimbra sur la MÊME suite (nos .deb jammy contre les Packages jammy du miroir), et relancer
    pour noble. --suite ne sert qu'à titrer le rapport.

Sortie : les paquets où la nôtre est plus basse (< : à corriger) ou égale (= : même version, à vérifier octet par
octet avec comparer.py). Avec --tous, aussi ceux où l'on est devant (>) et ceux absents de chez Zimbra.
--controle : code de sortie 1 s'il existe au moins un « < » (pour la fabrication). Sans --controle, le code est 0
sauf erreur de lecture : c'est un relevé.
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
    """(nom, arch, version) de chaque bloc d'un fichier Packages (texte, .gz ou .xz)."""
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
    """Tous les fichiers Packages/Packages.gz sous les racines (ou les racines qui sont déjà des fichiers)."""
    for racine in racines:
        if os.path.isfile(racine):
            yield racine
            continue
        for dp, _dn, fns in os.walk(racine):
            # un seul index par répertoire : texte, sinon .gz, sinon .xz
            for cand in ("Packages", "Packages.gz", "Packages.xz"):
                if cand in fns:
                    yield os.path.join(dp, cand)
                    break


def vcmp(a, op, b):
    """dpkg --compare-versions a op b (op : lt, eq, gt...)."""
    return subprocess.run(["dpkg", "--compare-versions", a, op, b]).returncode == 0


def plus_haute(versions):
    m = versions[0]
    for v in versions[1:]:
        if vcmp(v, "gt", m):
            m = v
    return m


def nos_versions(chemin):
    """nom -> notre version la plus haute, depuis un répertoire de .deb ou un fichier Packages."""
    brut = {}
    if os.path.isdir(chemin):
        for deb in sorted(glob.glob(os.path.join(chemin, "**", "*.deb"), recursive=True)):
            r = subprocess.run(["dpkg-deb", "-f", deb, "Package", "Version"],
                               capture_output=True, text=True)
            if r.returncode != 0:
                sys.stderr.write("lecture impossible : %s\n" % deb)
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
    """nom -> version la plus haute publiée par Zimbra, tous dépôts/architectures confondus."""
    brut = {}
    for f in fichiers_packages(racines):
        for nom, _arch, ver in lire_packages(f):
            brut.setdefault(nom, []).append(ver)
    return {nom: plus_haute(vs) for nom, vs in brut.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--notres", required=True, help="répertoire de nos .deb, ou un fichier Packages")
    ap.add_argument("--zimbra", required=True, nargs="+", help="racines de miroir apt, ou des fichiers Packages")
    ap.add_argument("--suite", default="", help="étiquette pour le rapport (jammy / noble)")
    ap.add_argument("--rapport", help="écrire le détail JSON ici")
    ap.add_argument("--controle", action="store_true", help="code de sortie 1 s'il existe un « < »")
    ap.add_argument("--tous", action="store_true", help="montrer aussi « > » et « absent chez Zimbra »")
    args = ap.parse_args()

    notres = nos_versions(args.notres)
    zimbra = versions_zimbra(args.zimbra)
    if not notres:
        sys.stderr.write("aucun paquet à nous lu depuis %s\n" % args.notres)
        return 2
    if not zimbra:
        sys.stderr.write("aucun Packages Zimbra lu depuis %s\n" % " ".join(args.zimbra))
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
    print("=== Versions tiers%s : %d à nous, %d chez Zimbra ===" % (titre, len(notres), len(zimbra)))
    print("\n-- EN DESSOUS de Zimbra (%d) : à corriger --" % len(dessous))
    for nom, notre, leur in dessous:
        print("  %-40s  nous %-28s  <  Zimbra %s" % (nom, notre, leur))
    print("\n-- ÉGAL à Zimbra (%d) : même version, vérifier les octets (comparer.py) --" % len(egal))
    for nom, notre, leur in egal:
        print("  %-40s  %s" % (nom, notre))
    if args.tous:
        print("\n-- DEVANT Zimbra (%d) --" % len(devant))
        for nom, notre, leur in devant:
            print("  %-40s  nous %-28s  >  Zimbra %s" % (nom, notre, leur))
        print("\n-- absents de chez Zimbra (%d) --" % len(absent))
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
        print("\nRapport : %s" % args.rapport)

    print("\nBilan%s : %d en dessous, %d égaux, %d devant, %d absents de chez Zimbra."
          % (titre, len(dessous), len(egal), len(devant), len(absent)))
    if args.controle and dessous:
        sys.stderr.write("CONTRÔLE : %d paquet(s) en dessous de Zimbra.\n" % len(dessous))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
