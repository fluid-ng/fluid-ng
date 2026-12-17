# SPDX-License-Identifier: AGPL-3.0-or-later
"""Builds a module's empty transition package: zcs-ng-<module>, which depends on the new package.

Usage: python3 -I outils/paquet_vide.py <module directory: paquets/fluid-ng-<module>> <output_directory>

The Fluid-NG renaming gives each module a new package name. The old name goes up one version, empty:
its upstream version is the new package's, above any version in service, and its revision zcsng1; it has
an exact Pre-Depends on the new package, so dpkg configures the new one before unpacking the empty one, and no
maintainer script, so its later removal does nothing (the old prerm and postrm stop the module and, for
modules with state, erase it: a Breaks or a Conflicts would have the old package removed). It ships only the
redirect /usr/sbin/zcs-ng-<module>-config to the new command, and its doc.

Input: <module directory>/source.json (paquet, version, revision, mainteneur, depot). Output: the .deb, with no
architecture (all), reproducible: two builds give the same bytes. File dates:
the date_vide field of the same file (required), read from the published empty .deb; SOURCE_DATE_EPOCH, if set,
must equal it, else refused. Neither git nor the current time: the empty package has no history of its own.
"""
import hashlib
import io
import json
import lzma
import os
import sys
import tarfile
import tempfile
from compression import zstd
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI))
import deb  # noqa: E402

REVISION_VIDE = "zcsng1"


def lire_source(module):
    fichier = module / "source.json"
    if not fichier.exists():
        fichier = module / "paquet.json"  # the module we wrote (office): no upstream repository
    if not fichier.exists():
        # the Document Server: OnlyOffice's upstream, one more digit, as its construire.py computes it
        amont = json.loads((module / "amont.json").read_text(encoding="utf-8"))
        source = {"paquet": module.name, "version": amont["version_amont"].replace("-", ".") + "." + amont["rang"],
                  "revision": amont["revision"], "mainteneur": amont["mainteneur"], "date_vide": amont.get("date_vide")}
    else:
        source = json.loads(fichier.read_text(encoding="utf-8"))
    nouveau = source["paquet"]
    if not nouveau.startswith("fluid-ng-"):
        raise SystemExit(f"{module}/source.json: package \"{nouveau}\", \"fluid-ng-<module>\" expected")
    nom = nouveau.removeprefix("fluid-ng-")
    return {
        "ancien": f"zcs-ng-{nom}",
        "nouveau": nouveau,
        "module": nom,
        "version": f"{source['version']}-{REVISION_VIDE}",
        "version_nouveau": f"{source['version']}-{source['revision']}",
        "mainteneur": source["mainteneur"],
        "depot": source.get("depot", ""),
        "date_vide": source.get("date_vide"),
    }


def renvoi(s):
    return (
        "#!/bin/sh\n"
        f"# {s['ancien']}-config : l'ancien nom de {s['nouveau']}-config, gardé le temps de la transition.\n"
        f"echo \"{s['ancien']}-config : ancien nom de {s['nouveau']}-config, à utiliser désormais.\" >&2\n"
        f"exec /usr/sbin/{s['nouveau']}-config \"$@\"\n"
    ).encode()


def lisez_moi(s):
    return (
        f"{s['ancien']} : paquet de transition\n\n"
        f"Ce paquet est vide. Le module s'appelle maintenant {s['nouveau']} : c'est lui qui porte le programme,\n"
        f"les unités, les chemins et la commande {s['nouveau']}-config.\n\n"
        f"Ce paquet ne contient que le renvoi /usr/sbin/{s['ancien']}-config, qui appelle {s['nouveau']}-config\n"
        f"avec une ligne d'avertissement, et ce fichier. Il n'a aucun script de maintenance : le retirer ne touche\n"
        f"ni la configuration ni l'état du module. Il sera retiré à la montée de Zimbra ; d'ici là, le garder.\n"
    ).encode()


def copyright_texte(s):
    return (
        f"{s['ancien']} : paquet de transition, sans code.\n"
        f"Le code, sous AGPL-3.0-or-later, et sa licence sont dans {s['nouveau']} (/usr/share/doc/{s['nouveau']}/copyright)"
        + (f" ;\nsource correspondante : {s['depot']}.\n" if s["depot"] else ".\n")
    ).encode()


class Archive:
    """data.tar being written: parents emitted before their content, root included, md5sums kept up to date."""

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

    def fichier(self, nom, contenu, mode):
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


def construire(module, sortie):
    s = lire_source(module)
    sortie.mkdir(parents=True, exist_ok=True)
    mtime = s["date_vide"]
    if not isinstance(mtime, int) or isinstance(mtime, bool) or mtime <= 0:
        raise SystemExit(f"{module}: date_vide missing (integer, date of the published empty .deb)")
    valeur = os.environ.get("SOURCE_DATE_EPOCH")
    if valeur and valeur != str(mtime):
        raise SystemExit(f"SOURCE_DATE_EPOCH {valeur} differs from date_vide {mtime} ({module})")
    with tempfile.TemporaryDirectory(dir=sortie) as tmp:
        tmp = Path(tmp)
        data_zst, control_xz = tmp / "data.tar.zst", tmp / "control.tar.xz"
        with zstd.ZstdFile(data_zst, "w", level=15) as z, tarfile.open(fileobj=z, mode="w|", format=tarfile.GNU_FORMAT) as t:
            archive = Archive(t, mtime)
            archive.fichier(f"usr/sbin/{s['ancien']}-config", renvoi(s), 0o755)
            archive.fichier(f"usr/share/doc/{s['ancien']}/README", lisez_moi(s), 0o644)
            archive.fichier(f"usr/share/doc/{s['ancien']}/copyright", copyright_texte(s), 0o644)
        controle = (
            f"Package: {s['ancien']}\nVersion: {s['version']}\nArchitecture: all\nMaintainer: {s['mainteneur']}\n"
            f"Installed-Size: {(archive.octets + 1023) // 1024 + len(archive.reps)}\n"
            f"Pre-Depends: {s['nouveau']} (= {s['version_nouveau']})\nSection: oldlibs\nPriority: optional\n"
            + (f"Homepage: {s['depot']}\n" if s["depot"] else "")
            + f"Description: paquet de transition vers {s['nouveau']}\n"
            f" Paquet vide : le module s'appelle maintenant {s['nouveau']}. Il ne porte que le renvoi\n"
            f" de la commande {s['ancien']}-config vers {s['nouveau']}-config. Aucun script de maintenance.\n"
        ).encode()
        md5sums = "".join(f"{h}  {n}\n" for n, h in sorted(archive.md5sums.items())).encode()
        tar_controle(control_xz, [("control", controle, 0o644), ("md5sums", md5sums, 0o644)], mtime)
        paquet = sortie / f"{s['ancien']}_{s['version']}_all.deb"
        deb.assembler(paquet, control_xz, data_zst, mtime)
    return paquet


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    paquet = construire(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
    print(json.dumps({"paquet": paquet.name, "sha256": deb.sha256(paquet), "taille": paquet.stat().st_size}, indent=2))


if __name__ == "__main__":
    main()
