"""Builds zimbra-onlyoffice (fluid-ng) from the official ONLYOFFICE Document Server .deb.

Usage: python3 -I paquets/zimbra-onlyoffice/construire.py <onlyoffice-documentserver.deb> <output_directory>

The vendor's files, binaries included, are taken byte for byte. Only these change:
- their location: var/www/onlyoffice → opt/zimbra/onlyoffice, like the zcsplus package;
- the configuration: the vendor's, plus onlyofficeconfig.json (NODE_ENV) generated here;
- the Zimbra glue (racine/) and the maintainer scripts (debian/).
Optional variable: SOURCE_DATE_EPOCH (date of the added entries; by default, the upstream package's).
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
sys.path.insert(0, str(ICI.parents[1] / "outils"))
import deb  # noqa: E402

AMONT = json.loads((ICI / "amont.json").read_text(encoding="utf-8"))

# paths in data.tar, without "./"
DS_AMONT = "var/www/onlyoffice/documentserver/"
DS = "opt/zimbra/onlyoffice/documentserver/"
CONF_AMONT = "etc" + "/onlyoffice/documentserver/"
CONF = DS + "server/Common/config/"
CONF_ECARTEE = ("nginx/", "logrotate/")
DOC_AMONT = "usr/share/doc/onlyoffice-documentserver/"
DOC = "usr/share/doc/zimbra-onlyoffice/"
SCRIPTS_AMONT = "usr/bin/"
SCHEMA = DS + "server/schema/mysql/createdb.sql"
BINAIRES = (DS + "server/DocService/docservice", DS + "server/FileConverter/converter")
PREFIXES_ADMIS = ("opt/zimbra/onlyoffice/", "usr/share/doc/zimbra-onlyoffice/", "usr/lib/systemd/system/")
RESTES_INTERDITS = ("/var/www/onlyoffice", "/var/lib/onlyoffice", "etc" + "/onlyoffice")


def destination(nom):
    """fluid-ng path of an upstream file, or None if it is not taken."""
    if nom.startswith(DS_AMONT):
        return DS + nom[len(DS_AMONT):]
    if nom.startswith(CONF_AMONT):
        reste = nom[len(CONF_AMONT):]
        return None if (reste + "/").startswith(CONF_ECARTEE) else CONF + reste
    if nom.startswith(DOC_AMONT):
        return DOC + nom[len(DOC_AMONT):]
    return None


class Lecteur:
    """Wraps a read stream to compute md5 and sha256 on the way."""

    def __init__(self, flux):
        self.flux, self.md5, self.sha = flux, hashlib.md5(), hashlib.sha256()

    def read(self, n=-1):
        b = self.flux.read(n)
        self.md5.update(b)
        self.sha.update(b)
        return b


class Archive:
    """data.tar being written: parent directories emitted before their content, md5sums kept up to date."""

    def __init__(self, tar, mtime):
        self.tar, self.mtime = tar, mtime
        self.reps, self.md5sums, self.sha, self.octets = set(), {}, {}, 0

    def _info(self, nom, type_, mode, mtime=None):
        ti = tarfile.TarInfo("./" + nom)
        ti.type, ti.mode, ti.mtime = type_, mode, self.mtime if mtime is None else mtime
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

    def fichier(self, nom, flux, taille, mode, mtime=None):
        self.repertoire(os.path.dirname(nom))
        ti = self._info(nom, tarfile.REGTYPE, mode, mtime)
        ti.size = taille
        lecteur = Lecteur(flux)
        self.tar.addfile(ti, lecteur)
        self.md5sums[nom] = lecteur.md5.hexdigest()
        self.sha[nom] = lecteur.sha.hexdigest()
        self.octets += taille

    def octets_fichier(self, nom, contenu, mode):
        self.fichier(nom, io.BytesIO(contenu), len(contenu), mode)

    def lien(self, nom, cible):
        self.repertoire(os.path.dirname(nom))
        ti = self._info(nom, tarfile.SYMTYPE, 0o777)
        ti.linkname = cible
        self.tar.addfile(ti)


def remplacer_chemins(valeur):
    if isinstance(valeur, dict):
        return {k: remplacer_chemins(v) for k, v in valeur.items()}
    if isinstance(valeur, list):
        return [remplacer_chemins(v) for v in valeur]
    if isinstance(valeur, str):
        return valeur.replace("/" + DS_AMONT.rstrip("/"), "/" + DS.rstrip("/"))
    return valeur


def fusionner(base, surcharge):
    for k, v in surcharge.items():
        if isinstance(v, dict) and isinstance(base.get(k), dict):
            fusionner(base[k], v)
        else:
            base[k] = v
    return base


def chaines(valeur, chemin=""):
    if isinstance(valeur, dict):
        for k, v in valeur.items():
            yield from chaines(v, f"{chemin}.{k}" if chemin else k)
    elif isinstance(valeur, list):
        for i, v in enumerate(valeur):
            yield from chaines(v, f"{chemin}[{i}]")
    elif isinstance(valeur, str):
        yield chemin, valeur


def onlyofficeconfig(production_linux):
    """The vendor's production-linux.json, paths moved, then fluid-ng overrides."""
    conf = remplacer_chemins(json.loads(production_linux))
    fusionner(conf, json.loads((ICI / "configuration" / "surcharges.json").read_text(encoding="utf-8")))
    restes = [(c, v) for c, v in chaines(conf) if any(r in v for r in RESTES_INTERDITS)]
    if restes:
        raise SystemExit(f"onlyofficeconfig.json: upstream paths not moved: {restes}")
    return (json.dumps(conf, indent=2, ensure_ascii=False) + "\n").encode()


def createdb(schema):
    """The vendor's MySQL schema, preceded by the creation of the database in Zimbra's MariaDB (like zcsplus)."""
    entete = (ICI / "configuration" / "createdb-entete.sql").read_bytes()
    return entete + schema


def tar_controle(chemin, fichiers, mtime):
    with lzma.open(chemin, "wb", preset=6) as xz, tarfile.open(fileobj=xz, mode="w", format=tarfile.GNU_FORMAT) as t:
        ti = tarfile.TarInfo("./")
        ti.type, ti.mode, ti.mtime, ti.uname, ti.gname = tarfile.DIRTYPE, 0o755, mtime, "root", "root"
        t.addfile(ti)
        for nom, contenu, mode in fichiers:
            ti = tarfile.TarInfo("./" + nom)
            ti.size, ti.mode, ti.mtime, ti.uname, ti.gname = len(contenu), mode, mtime, "root", "root"
            t.addfile(ti, io.BytesIO(contenu))


def compresseur(chemin):
    P = zstd.CompressionParameter
    try:
        return zstd.ZstdFile(chemin, "w", options={P.compression_level: 15, P.nb_workers: os.cpu_count() or 1})
    except (zstd.ZstdError, ValueError):
        return zstd.ZstdFile(chemin, "w", level=15)


def main():
    source, sortie = Path(sys.argv[1]), Path(sys.argv[2])
    deb.garder_place(sortie)
    sortie.mkdir(parents=True, exist_ok=True)

    empreinte = deb.sha256(source)
    if empreinte != AMONT["sha256"]:
        raise SystemExit(f"{source}: SHA-256 {empreinte}, expected {AMONT['sha256']} (amont.json)")
    nom_c, brut_c = deb.lire_membre(source, "control.tar")
    with tarfile.open(fileobj=deb.decompresseur(nom_c, brut_c), mode="r:") as t:
        controle_amont = t.extractfile("./control").read().decode()
    champs = dict(l.split(": ", 1) for l in controle_amont.splitlines() if ": " in l and not l.startswith(" "))
    if champs.get("Version") != AMONT["version_amont"] or champs.get("Package") != AMONT["paquet_amont"]:
        raise SystemExit(f"unexpected upstream package: {champs.get('Package')} {champs.get('Version')}")

    version = AMONT["version_amont"].replace("-", ".") + "-" + AMONT["revision"]
    nom_d, brut_d = deb.lire_membre(source, "data.tar")
    del brut_c
    gardes, ecartes, scripts = {}, {}, {}
    production_linux = schema = None
    mtime = None

    with tempfile.TemporaryDirectory(dir=sortie) as tmp:
        data_zst, control_xz = Path(tmp) / "data.tar.zst", Path(tmp) / "control.tar.xz"
        with compresseur(data_zst) as z, tarfile.open(fileobj=z, mode="w|", format=tarfile.GNU_FORMAT) as out, \
                tarfile.open(fileobj=deb.decompresseur(nom_d, brut_d), mode="r|") as amont:
            archive = None
            for m in amont:
                nom = m.name.removeprefix("./").removeprefix("/")
                if mtime is None:
                    mtime = int(os.environ.get("SOURCE_DATE_EPOCH", m.mtime))
                    archive = Archive(out, mtime)
                    archive.repertoire(DS)
                if nom.startswith(SCRIPTS_AMONT) and m.isfile() and os.path.basename(nom) in AMONT["scripts_adaptes"]:
                    scripts[os.path.basename(nom)] = hashlib.sha256(amont.extractfile(m).read()).hexdigest()
                    continue
                dest = destination(nom) if nom else None
                if dest is None:
                    if not m.isdir():
                        racine = "/".join(nom.split("/")[:4])
                        ecartes[racine] = ecartes.get(racine, 0) + 1
                    continue
                if m.isdir():
                    archive.repertoire(dest)
                elif m.isfile():
                    if nom == CONF_AMONT + "production-linux.json":
                        production_linux = amont.extractfile(m).read()
                        archive.octets_fichier(dest, production_linux, m.mode)
                    elif dest == SCHEMA:
                        schema = amont.extractfile(m).read()
                        archive.octets_fichier(dest, schema, m.mode)
                    else:
                        archive.fichier(dest, amont.extractfile(m), m.size, m.mode, m.mtime)
                    gardes[dest] = m.size
                else:
                    raise SystemExit(f"upstream entry of unexpected type ({m.type!r}): {nom}")
            del brut_d

            # upstream scripts adapted by hand: the adaptation holds only for the verified version
            for nom, attendu in AMONT["scripts_adaptes"].items():
                if scripts.get(nom) != attendu:
                    raise SystemExit(f"upstream usr/bin/{nom}: SHA-256 {scripts.get(nom)}, expected {attendu} "
                                     "→ review racine/opt/zimbra/onlyoffice/bin/" + nom + ".sh then amont.json")
            if production_linux is None or schema is None:
                raise SystemExit("production-linux.json or createdb.sql missing from the upstream package")

            # fluid-ng additions
            racine = ICI / "racine"
            for f in sorted(p for p in racine.rglob("*") if p.is_file()):
                rel = f.relative_to(racine).as_posix()
                archive.octets_fichier(rel, f.read_bytes(), 0o755 if os.access(f, os.X_OK) else 0o644)
            archive.octets_fichier(CONF + "onlyofficeconfig.json", onlyofficeconfig(production_linux), 0o640)
            archive.octets_fichier("opt/zimbra/onlyoffice/bin/createdb.sql", createdb(schema), 0o644)
            archive.lien("opt/zimbra/onlyoffice/bin/jq", "/usr/bin/jq")

        hors_perimetre = [n for n in archive.md5sums if not n.startswith(PREFIXES_ADMIS)]
        if hors_perimetre:
            raise SystemExit(f"files out of scope: {hors_perimetre[:5]}")

        controle = (ICI / "debian" / "control.in").read_text(encoding="utf-8").format(
            version=version, mainteneur=AMONT["mainteneur"], taille_kio=(archive.octets + 1023) // 1024 + len(archive.reps),
            version_amont=AMONT["version_amont"], sha256_amont=AMONT["sha256"]).encode()
        md5sums = "".join(f"{h}  {n}\n" for n, h in sorted(archive.md5sums.items())).encode()
        fichiers = [("control", controle, 0o644), ("md5sums", md5sums, 0o644)]
        for script in ("preinst", "postinst", "prerm", "postrm"):
            fichiers.append((script, (ICI / "debian" / script).read_bytes(), 0o755))
        tar_controle(control_xz, fichiers, mtime)

        paquet = sortie / f"zimbra-onlyoffice_{version}_amd64.deb"
        deb.assembler(paquet, control_xz, data_zst, mtime)

    rapport = {
        "paquet": paquet.name,
        "sha256": deb.sha256(paquet),
        "taille": paquet.stat().st_size,
        "amont": {"paquet": AMONT["paquet_amont"], "version": AMONT["version_amont"], "sha256": AMONT["sha256"]},
        "binaires_officiels_inchanges": {n: archive.sha[n] for n in BINAIRES},
        "fichiers": len(archive.md5sums),
        "fichiers_amont_repris": len(gardes),
        "ecartes": dict(sorted(ecartes.items())),
    }
    (sortie / (paquet.name + ".json")).write_text(json.dumps(rapport, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(rapport, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
