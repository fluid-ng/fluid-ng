"""Checks a fluid-ng-archive-keyring package.

Usage: python3 -I paquets/fluid-ng-archive-keyring/verifier.py <package.deb> [--empreinte <primary key> --sous-cle <subkey>]

Checks: control fields (name, all, Multi-Arch, fluidng revision, no dependency); no maintainer
script; exactly the keyring and its documentation, owned by root, 0644 and 0755; md5sums matching; the
binary keyring, with a single primary key, the one of cle.json (or --empreinte), and the subkey that
signs the repository; nothing under /etc. Code 0 if all is in order.
Read without dpkg with Python 3.14 or later, through dpkg-deb otherwise (outils/deb.py).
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
NOM = CLE["paquet"]
TROUSSEAU = f"usr/share/keyrings/{NOM}.gpg"
ATTENDUS = {TROUSSEAU, f"usr/share/doc/{NOM}/README.fluid-ng", f"usr/share/doc/{NOM}/copyright"}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("paquet")
    ap.add_argument("--empreinte", default=CLE["empreinte"])
    ap.add_argument("--sous-cle", default=CLE["sous_cle"])
    args = ap.parse_args()
    fautes = []

    with tarfile.open(fileobj=deb.tar_membre(args.paquet, "control.tar"), mode="r:") as t:
        membres = {m.name.lstrip("./"): m for m in t.getmembers() if m.isfile()}
        controle = t.extractfile(membres["control"]).read().decode("utf-8")
        md5sums = t.extractfile(membres["md5sums"]).read().decode("utf-8") if "md5sums" in membres else ""
    scripts = sorted(set(membres) - {"control", "md5sums"})
    if scripts:
        fautes.append(f"maintainer scripts: {scripts}")
    champs = dict(re.findall(r"^([A-Za-z-]+): (.*)$", controle, re.M))
    for cle, valeur in (("Package", NOM), ("Architecture", "all"), ("Multi-Arch", "foreign")):
        if champs.get(cle) != valeur:
            fautes.append(f"{cle}: {champs.get(cle)}, expected {valeur}")
    if not re.fullmatch(r"[0-9][0-9.]*-fluidng[0-9]+", champs.get("Version", "")):
        fautes.append(f"Version: {champs.get('Version')}")
    for cle in ("Depends", "Pre-Depends", "Conflicts", "Breaks", "Replaces", "Provides"):
        if cle in champs:
            fautes.append(f"{cle} present")

    contenus = {}
    with tarfile.open(fileobj=deb.tar_membre(args.paquet, "data.tar"), mode="r:") as t:
        for m in t.getmembers():
            chemin = m.name.lstrip("./").rstrip("/")
            if m.uid or m.gid or m.uname not in ("root", "") or m.gname not in ("root", ""):
                fautes.append(f"{chemin or '/'}: owner {m.uname}:{m.gname}")
            if m.isdir():
                if m.mode & 0o7777 != 0o755:
                    fautes.append(f"{chemin or '/'}: mode {m.mode:o}")
            elif m.isfile():
                contenus[chemin] = t.extractfile(m).read()
                if m.mode & 0o7777 != 0o644:
                    fautes.append(f"{chemin}: mode {m.mode:o}")
            else:
                fautes.append(f"{chemin}: neither file nor directory")
            if chemin.startswith("etc"):
                fautes.append(f"{chemin}: under /etc")
    if set(contenus) != ATTENDUS:
        fautes.append(f"files: {sorted(set(contenus) ^ ATTENDUS)} extra or missing")
    attendu_md5 = {n: h for h, _, n in (l.partition("  ") for l in md5sums.splitlines())}
    if set(attendu_md5) != set(contenus):
        fautes.append(f"md5sums: {sorted(set(attendu_md5) ^ set(contenus))} extra or missing")
    for n, contenu in contenus.items():
        if attendu_md5.get(n) != hashlib.md5(contenu).hexdigest():
            fautes.append(f"{n}: md5sums")

    trousseau = contenus.get(TROUSSEAU, b"")
    if trousseau.lstrip().startswith(b"-----BEGIN"):
        fautes.append("armored keyring: binary expected")
    principales, sous_cles = depot.key_fingerprints(trousseau) if trousseau else ([], [])
    if principales != [args.empreinte.replace(" ", "").upper()]:
        fautes.append(f"primary keys {principales}, expected {args.empreinte}")
    if args.sous_cle.replace(" ", "").upper() not in sous_cles:
        fautes.append(f"signing subkey {args.sous_cle} missing ({sous_cles})")

    for f in fautes:
        print("FAULT  " + f)
    print(f"{Path(args.paquet).name} : {champs.get('Version')}, key {principales[0] if principales else '?'}, "
          f"{len(sous_cles)} subkey(s), {len(contenus)} files : {'conforme' if not fautes else f'fail, {len(fautes)} fault(s)'}")
    return 1 if fautes else 0


if __name__ == "__main__":
    sys.exit(main())
