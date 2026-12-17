# SPDX-License-Identifier: AGPL-3.0-or-later
"""Construit le paquet vide de transition d'un module : zcs-ng-<module>, qui dépend du paquet neuf.

Usage : python3 -I outils/paquet_vide.py <répertoire du module : paquets/fluid-ng-<module>> <répertoire_sortie>

Le renommage en Fluid-NG donne à chaque module un nom de paquet neuf. L'ancien nom monte d'une version, vide :
sa version amont est celle du paquet neuf, au-dessus de toute version en service, et sa révision zcsng1 ; il a
un Pre-Depends exact sur le paquet neuf, donc dpkg configure le neuf avant de dépaqueter le vide, et aucun script
de maintenance, donc son retrait futur ne fait rien (les anciens prerm et postrm, eux, coupent le module et, pour
les modules à état, l'effacent : un Breaks ou un Conflicts ferait retirer l'ancien paquet). Il ne porte que le
renvoi /usr/sbin/zcs-ng-<module>-config vers la commande neuve, et sa doc.

Entrée : <répertoire du module>/source.json (paquet, version, revision, mainteneur, depot). Sortie : le .deb, sans
architecture (all), reproductible : deux constructions donnent les mêmes octets. Date des fichiers :
le champ date_vide du même fichier (obligatoire), lue dans le .deb vide publié ; SOURCE_DATE_EPOCH, si elle est posée,
doit lui être égale, sinon refus. Ni git ni heure courante : le paquet vide n'a pas d'historique propre.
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
        fichier = module / "paquet.json"  # le module écrit par nous (office) : pas de dépôt amont
    if not fichier.exists():
        # le Document Server : l'amont d'OnlyOffice, un chiffre de plus, comme le calcule son construire.py
        amont = json.loads((module / "amont.json").read_text(encoding="utf-8"))
        source = {"paquet": module.name, "version": amont["version_amont"].replace("-", ".") + "." + amont["rang"],
                  "revision": amont["revision"], "mainteneur": amont["mainteneur"], "date_vide": amont.get("date_vide")}
    else:
        source = json.loads(fichier.read_text(encoding="utf-8"))
    nouveau = source["paquet"]
    if not nouveau.startswith("fluid-ng-"):
        raise SystemExit(f"{module}/source.json : paquet « {nouveau} », « fluid-ng-<module> » attendu")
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
        raise SystemExit(f"{module} : date_vide manque (entier, date du .deb vide publié)")
    valeur = os.environ.get("SOURCE_DATE_EPOCH")
    if valeur and valeur != str(mtime):
        raise SystemExit(f"SOURCE_DATE_EPOCH {valeur} diffère de date_vide {mtime} ({module})")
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
