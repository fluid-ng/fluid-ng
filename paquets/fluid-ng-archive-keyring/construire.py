"""Builds fluid-ng-archive-keyring: the public key of the apt repository, as a package.

Usage: python3 -I paquets/fluid-ng-archive-keyring/construire.py <output_directory>
       python3 -I paquets/fluid-ng-archive-keyring/construire.py <output_directory> --cle <.asc file> --version <v>

Without options, the key is outils/depot/zcs-ng-apt.asc, checked against cle.json (checksum of the file,
primary key, signing subkey), and the version is the one in cle.json. --cle and --version are for tests,
with a throwaway key: nothing is then checked against cle.json.
The key is placed in binary form in /usr/share/keyrings, never in /etc/apt/trusted.gpg.d.
Two builds give the same bytes (dates from cle.json, or SOURCE_DATE_EPOCH) with the same dpkg-deb: the
publication builds it in its pinned image, and the report names the dpkg-deb. Standard library and dpkg-deb, the only
way the package is written: another writer (Python 3.14's compression.zstd) would give other bytes for the same
version, and outils/depot/depot.py refuses a version already published with other bytes.
"""
import argparse
import calendar
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE_DEPOT = ICI.parents[1]
sys.path.insert(0, str(RACINE_DEPOT / "outils"))
sys.path.insert(0, str(RACINE_DEPOT / "outils" / "depot"))
import deb  # noqa: E402
import depot  # noqa: E402

CLE = json.loads((ICI / "cle.json").read_text(encoding="utf-8"))
NOM = CLE["paquet"]
TROUSSEAU = f"usr/share/keyrings/{NOM}.gpg"
COPYRIGHT = f"usr/share/doc/{NOM}/copyright"


def parents(chemin):
    """The directories above a path, root ("") included."""
    out = []
    while chemin:
        chemin = os.path.dirname(chemin)
        out.append(chemin)
    return out


def taille_kio(fichiers):
    """Installed-Size: the bytes of the files, plus one KiB per directory, root included."""
    reps = {p for nom, _ in fichiers for p in parents(nom)}
    return (sum(len(contenu) for _, contenu in fichiers) + 1023) // 1024 + len(reps)


def construire(paquet, controle, md5sums, fichiers, mtime):
    """The files staged in a tree and built by dpkg-deb: root:root, dates clamped to SOURCE_DATE_EPOCH. Returns the
    dpkg-deb version."""
    with tempfile.TemporaryDirectory(dir=paquet.parent) as tmp:
        arbre = Path(tmp) / "arbre"
        (arbre / "DEBIAN").mkdir(parents=True)
        for nom, contenu in fichiers + [("DEBIAN/control", controle), ("DEBIAN/md5sums", md5sums)]:
            p = arbre / nom
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(contenu)
            os.chmod(p, 0o644)
        chemins = [arbre] + sorted(arbre.rglob("*"))
        for p in chemins:
            if p.is_dir():
                os.chmod(p, 0o755)
        for p in reversed(chemins):
            os.utime(p, (mtime, mtime))
        r = subprocess.run(["dpkg-deb", "--root-owner-group", "-Zzstd", "-z15", "--build", str(arbre), str(paquet)],
                           env=os.environ | {"SOURCE_DATE_EPOCH": str(mtime)}, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(f"dpkg-deb --build {paquet.name}: {r.stderr.strip()}")
    v = subprocess.run(["dpkg-deb", "--version"], capture_output=True, text=True, check=True).stdout
    return v.splitlines()[0]


def lire_cle(chemin, essai):
    """The key in binary, and its fingerprints; checked against cle.json outside of tests."""
    brut = Path(chemin).read_bytes()
    if not essai and hashlib.sha256(brut).hexdigest() != CLE["sha256_cle"]:
        raise SystemExit(f"{chemin}: file checksum differs from cle.json (key published again: update cle.json)")
    binaire = depot.dearmor(brut) if brut.lstrip().startswith(b"-----BEGIN") else brut
    principales, sous_cles = depot.key_fingerprints(binaire)
    if len(principales) != 1:
        raise SystemExit(f"{chemin}: {len(principales)} primary keys, exactly one expected")
    if not essai and (principales[0] != CLE["empreinte"] or CLE["sous_cle"] not in sous_cles):
        raise SystemExit(f"{chemin}: key {principales[0]}, subkeys {sous_cles}: differs from cle.json")
    return binaire, principales[0], sous_cles


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("sortie")
    ap.add_argument("--cle", help="tests: another public key (.asc or binary)")
    ap.add_argument("--version", help="tests: the package version, without revision")
    args = ap.parse_args()
    essai = bool(args.cle)
    if essai != bool(args.version):
        raise SystemExit("--cle and --version go together")
    sortie = Path(args.sortie).resolve()
    deb.garder_place(sortie)
    sortie.mkdir(parents=True, exist_ok=True)
    version = f"{args.version or CLE['version']}-{CLE['revision']}"
    binaire, empreinte, sous_cles = lire_cle(args.cle or RACINE_DEPOT / CLE["cle"], essai)
    mtime = int(os.environ.get("SOURCE_DATE_EPOCH") or calendar.timegm(time.strptime(CLE["date"], "%Y-%m-%d")))

    racine = ICI / "racine"
    fichiers = [(TROUSSEAU, binaire)]
    fichiers += [(f.relative_to(racine).as_posix(), f.read_bytes())
                 for f in sorted(p for p in racine.rglob("*") if p.is_file())]
    fichiers.append((COPYRIGHT, (f"Public key of the Fluid-NG apt repository.\nPrimary key: {empreinte}\n"
                                 f"Subkeys: {', '.join(sous_cles)}\n").encode()))
    controle = (ICI / "debian" / "control.in").read_text(encoding="utf-8").format(
        version=version, mainteneur=CLE["mainteneur"], empreinte=empreinte, sous_cle=", ".join(sous_cles),
        taille_kio=taille_kio(fichiers)).encode()
    md5sums = "".join(f"{hashlib.md5(contenu).hexdigest()}  {nom}\n" for nom, contenu in sorted(fichiers)).encode()
    paquet = sortie / f"{NOM}_{version}_all.deb"
    dpkg_deb = construire(paquet, controle, md5sums, fichiers, mtime)

    rapport = {"paquet": paquet.name, "sha256": deb.sha256(paquet), "taille": paquet.stat().st_size,
               "cle_principale": empreinte, "sous_cles": sous_cles, "essai": essai,
               "dpkg_deb": dpkg_deb}
    (sortie / (paquet.name + ".json")).write_text(json.dumps(rapport, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(rapport, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
