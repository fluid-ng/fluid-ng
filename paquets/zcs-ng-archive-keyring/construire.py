"""Construit zcs-ng-archive-keyring : la clé publique du dépôt apt, en paquet.

Usage : python3 -I paquets/zcs-ng-archive-keyring/construire.py <répertoire_sortie>
        python3 -I paquets/zcs-ng-archive-keyring/construire.py <répertoire_sortie> --cle <fichier .asc> --version <v>

Sans option, la clé est outils/depot/zcs-ng-apt.asc, vérifiée contre cle.json (empreinte du fichier, clé
principale, sous-clé de signature), et la version est celle de cle.json. --cle et --version servent aux
essais, avec une clé jetable : rien n'est alors vérifié contre cle.json.
La clé est posée sous forme binaire dans /usr/share/keyrings, jamais dans /etc/apt/trusted.gpg.d.
Deux constructions donnent les mêmes octets (dates de cle.json, ou SOURCE_DATE_EPOCH).
Python 3.14 ou plus (compression.zstd), bibliothèque standard seule.
"""
import argparse
import calendar
import hashlib
import io
import json
import lzma
import os
import sys
import tarfile
import tempfile
import time
from compression import zstd
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE_DEPOT = ICI.parents[1]
sys.path.insert(0, str(RACINE_DEPOT / "outils"))
sys.path.insert(0, str(RACINE_DEPOT / "outils" / "depot"))
import deb  # noqa: E402
import depot  # noqa: E402

CLE = json.loads((ICI / "cle.json").read_text(encoding="utf-8"))
TROUSSEAU = "usr/share/keyrings/zcs-ng-archive-keyring.gpg"
COPYRIGHT = "usr/share/doc/zcs-ng-archive-keyring/copyright"


class Archive:
    """data.tar en écriture : parents émis avant leur contenu, racine comprise, md5sums tenu à jour."""

    def __init__(self, tar, mtime):
        self.tar, self.mtime = tar, mtime
        self.reps, self.md5sums, self.octets = set(), {}, 0

    def _info(self, nom, type_, mode):
        ti = tarfile.TarInfo("./" + nom)
        ti.type, ti.mode, ti.mtime = type_, mode, self.mtime
        ti.uid = ti.gid = 0
        ti.uname = ti.gname = "root"
        return ti

    def repertoire(self, nom):
        nom = nom.rstrip("/")
        if nom in self.reps:
            return
        if nom:
            self.repertoire(os.path.dirname(nom))
        self.tar.addfile(self._info(nom + "/" if nom else "", tarfile.DIRTYPE, 0o755))
        self.reps.add(nom)

    def fichier(self, nom, contenu, mode=0o644):
        self.repertoire(os.path.dirname(nom))
        ti = self._info(nom, tarfile.REGTYPE, mode)
        ti.size = len(contenu)
        self.tar.addfile(ti, io.BytesIO(contenu))
        self.md5sums[nom] = hashlib.md5(contenu).hexdigest()
        self.octets += len(contenu)


def tar_controle(chemin, fichiers, mtime):
    with lzma.open(chemin, "wb", preset=6) as xz, tarfile.open(fileobj=xz, mode="w", format=tarfile.GNU_FORMAT) as t:
        ti = tarfile.TarInfo("./")
        ti.type, ti.mode, ti.mtime, ti.uname, ti.gname = tarfile.DIRTYPE, 0o755, mtime, "root", "root"
        t.addfile(ti)
        for nom, contenu, mode in fichiers:
            ti = tarfile.TarInfo("./" + nom)
            ti.size, ti.mode, ti.mtime, ti.uname, ti.gname = len(contenu), mode, mtime, "root", "root"
            t.addfile(ti, io.BytesIO(contenu))


def lire_cle(chemin, essai):
    """La clé en binaire, et ses empreintes ; contrôlée contre cle.json hors essai."""
    brut = Path(chemin).read_bytes()
    if not essai and hashlib.sha256(brut).hexdigest() != CLE["sha256_cle"]:
        raise SystemExit(f"{chemin} : empreinte de fichier différente de cle.json (clé republiée : mettre cle.json à jour)")
    binaire = depot.dearmor(brut) if brut.lstrip().startswith(b"-----BEGIN") else brut
    principales, sous_cles = depot.key_fingerprints(binaire)
    if len(principales) != 1:
        raise SystemExit(f"{chemin} : {len(principales)} clés principales, une seule attendue")
    if not essai and (principales[0] != CLE["empreinte"] or CLE["sous_cle"] not in sous_cles):
        raise SystemExit(f"{chemin} : clé {principales[0]}, sous-clés {sous_cles} : différent de cle.json")
    return binaire, principales[0], sous_cles


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("sortie")
    ap.add_argument("--cle", help="essais : une autre clé publique (.asc ou binaire)")
    ap.add_argument("--version", help="essais : la version du paquet, sans révision")
    args = ap.parse_args()
    essai = bool(args.cle)
    if essai != bool(args.version):
        raise SystemExit("--cle et --version vont ensemble")
    sortie = Path(args.sortie).resolve()
    sortie.mkdir(parents=True, exist_ok=True)
    version = f"{args.version or CLE['version']}-{CLE['revision']}"
    binaire, empreinte, sous_cles = lire_cle(args.cle or RACINE_DEPOT / CLE["cle"], essai)
    mtime = int(os.environ.get("SOURCE_DATE_EPOCH") or calendar.timegm(time.strptime(CLE["date"], "%Y-%m-%d")))

    with tempfile.TemporaryDirectory(dir=sortie) as tmp:
        tmp = Path(tmp)
        data_zst, control_xz = tmp / "data.tar.zst", tmp / "control.tar.xz"
        with zstd.ZstdFile(data_zst, "w", level=15) as z, tarfile.open(fileobj=z, mode="w|", format=tarfile.GNU_FORMAT) as t:
            archive = Archive(t, mtime)
            archive.fichier(TROUSSEAU, binaire)
            racine = ICI / "racine"
            for f in sorted(p for p in racine.rglob("*") if p.is_file()):
                archive.fichier(f.relative_to(racine).as_posix(), f.read_bytes())
            archive.fichier(COPYRIGHT, (f"Clé publique du dépôt apt de zcs-ng.\nClé principale : {empreinte}\n"
                                        f"Sous-clés : {', '.join(sous_cles)}\n").encode())
        controle = (ICI / "debian" / "control.in").read_text(encoding="utf-8").format(
            version=version, mainteneur=CLE["mainteneur"], empreinte=empreinte, sous_cle=", ".join(sous_cles),
            taille_kio=(archive.octets + 1023) // 1024 + len(archive.reps)).encode()
        md5sums = "".join(f"{h}  {n}\n" for n, h in sorted(archive.md5sums.items())).encode()
        tar_controle(control_xz, [("control", controle, 0o644), ("md5sums", md5sums, 0o644)], mtime)
        paquet = sortie / f"zcs-ng-archive-keyring_{version}_all.deb"
        deb.assembler(paquet, control_xz, data_zst, mtime)

    rapport = {"paquet": paquet.name, "sha256": deb.sha256(paquet), "taille": paquet.stat().st_size,
               "cle_principale": empreinte, "sous_cles": sous_cles, "essai": essai}
    (sortie / (paquet.name + ".json")).write_text(json.dumps(rapport, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(rapport, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
