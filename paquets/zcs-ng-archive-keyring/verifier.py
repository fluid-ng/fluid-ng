"""Vérifie un paquet zcs-ng-archive-keyring, sans dpkg.

Usage : python3 -I paquets/zcs-ng-archive-keyring/verifier.py <paquet.deb> [--empreinte <clé principale> --sous-cle <sous-clé>]

Contrôles : champs de control (nom, all, Multi-Arch, révision zcsng, aucune dépendance) ; aucun script de
mainteneur ; exactement le trousseau et sa documentation, à root, 0644 et 0755 ; md5sums conformes ; le
trousseau binaire, avec une seule clé principale, celle de cle.json (ou --empreinte), et la sous-clé qui
signe le dépôt ; rien sous /etc. Code 0 si tout est conforme.
"""
import argparse
import hashlib
import json
import re
import sys
import tarfile
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parents[1] / "outils"))
sys.path.insert(0, str(ICI.parents[1] / "outils" / "depot"))
import deb  # noqa: E402
import depot  # noqa: E402

CLE = json.loads((ICI / "cle.json").read_text(encoding="utf-8"))
TROUSSEAU = "usr/share/keyrings/zcs-ng-archive-keyring.gpg"
ATTENDUS = {TROUSSEAU, "usr/share/doc/zcs-ng-archive-keyring/README.zcs-ng", "usr/share/doc/zcs-ng-archive-keyring/copyright"}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("paquet")
    ap.add_argument("--empreinte", default=CLE["empreinte"])
    ap.add_argument("--sous-cle", default=CLE["sous_cle"])
    args = ap.parse_args()
    fautes = []

    nom, brut = deb.lire_membre(args.paquet, "control.tar")
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r:") as t:
        membres = {m.name.lstrip("./"): m for m in t.getmembers() if m.isfile()}
        controle = t.extractfile(membres["control"]).read().decode("utf-8")
        md5sums = t.extractfile(membres["md5sums"]).read().decode("utf-8") if "md5sums" in membres else ""
    scripts = sorted(set(membres) - {"control", "md5sums"})
    if scripts:
        fautes.append(f"scripts de mainteneur : {scripts}")
    champs = dict(re.findall(r"^([A-Za-z-]+): (.*)$", controle, re.M))
    for cle, valeur in (("Package", "zcs-ng-archive-keyring"), ("Architecture", "all"), ("Multi-Arch", "foreign")):
        if champs.get(cle) != valeur:
            fautes.append(f"{cle} : {champs.get(cle)}, attendu {valeur}")
    if not re.fullmatch(r"[0-9][0-9.]*-zcsng[0-9]+", champs.get("Version", "")):
        fautes.append(f"Version : {champs.get('Version')}")
    for cle in ("Depends", "Pre-Depends", "Conflicts", "Breaks", "Replaces", "Provides"):
        if cle in champs:
            fautes.append(f"{cle} présent")

    nom, brut = deb.lire_membre(args.paquet, "data.tar")
    contenus = {}
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r:") as t:
        for m in t.getmembers():
            chemin = m.name.lstrip("./").rstrip("/")
            if m.uid or m.gid or m.uname not in ("root", "") or m.gname not in ("root", ""):
                fautes.append(f"{chemin or '/'} : propriétaire {m.uname}:{m.gname}")
            if m.isdir():
                if m.mode & 0o7777 != 0o755:
                    fautes.append(f"{chemin or '/'} : mode {m.mode:o}")
            elif m.isfile():
                contenus[chemin] = t.extractfile(m).read()
                if m.mode & 0o7777 != 0o644:
                    fautes.append(f"{chemin} : mode {m.mode:o}")
            else:
                fautes.append(f"{chemin} : ni fichier ni répertoire")
            if chemin.startswith("etc"):
                fautes.append(f"{chemin} : sous /etc")
    if set(contenus) != ATTENDUS:
        fautes.append(f"fichiers : {sorted(set(contenus) ^ ATTENDUS)} en trop ou manquants")
    attendu_md5 = {n: h for h, _, n in (l.partition("  ") for l in md5sums.splitlines())}
    for n, contenu in contenus.items():
        if attendu_md5.get(n) != hashlib.md5(contenu).hexdigest():
            fautes.append(f"{n} : md5sums")

    trousseau = contenus.get(TROUSSEAU, b"")
    if trousseau.lstrip().startswith(b"-----BEGIN"):
        fautes.append("trousseau armé : binaire attendu")
    principales, sous_cles = depot.key_fingerprints(trousseau) if trousseau else ([], [])
    if principales != [args.empreinte.replace(" ", "").upper()]:
        fautes.append(f"clés principales {principales}, attendu {args.empreinte}")
    if args.sous_cle.replace(" ", "").upper() not in sous_cles:
        fautes.append(f"sous-clé de signature {args.sous_cle} absente ({sous_cles})")

    for f in fautes:
        print("FAUTE  " + f)
    print(f"{Path(args.paquet).name} : {champs.get('Version')}, clé {principales[0] if principales else '?'}, "
          f"{len(sous_cles)} sous-clé(s), {len(contenus)} fichiers : {'conforme' if not fautes else f'{len(fautes)} faute(s)'}")
    return 1 if fautes else 0


if __name__ == "__main__":
    sys.exit(main())
