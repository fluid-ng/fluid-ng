"""Checks a built zimbra-onlyoffice fluid-ng, independently of the builder.

Usage: python3 -I paquets/zimbra-onlyoffice/verifier.py <zimbra-onlyoffice.deb> <onlyoffice-documentserver.deb> [<zimbra-onlyoffice zcsplus.deb>]

Checks:
- every file taken from upstream is identical down to the md5;
- the package's md5sums match the content, entries root:root, parents before children, nothing out of scope;
- no maintainer script makes zimbra the owner of /opt/zimbra/onlyoffice, no script in bin/
  makes zimbra the owner of anything (ZS-176);
- list of the files that are fluid-ng's own;
- with the zcsplus package: tree differences from it.
"""
import collections
import hashlib
import re
import sys
import tarfile
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parents[1] / "outils"))
import deb  # noqa: E402

DS_AMONT, DS = "var/www/onlyoffice/documentserver/", "opt/zimbra/onlyoffice/documentserver/"
CONF_AMONT, CONF = "etc" + "/onlyoffice/documentserver/", DS + "server/Common/config/"
DOC_AMONT, DOC = "usr/share/doc/onlyoffice-documentserver/", "usr/share/doc/zimbra-onlyoffice/"
PREFIXES_ADMIS = ("opt/zimbra/onlyoffice/", "usr/share/doc/zimbra-onlyoffice/", "usr/lib/systemd/system/")


def controle(chemin):
    nom, brut = deb.lire_membre(chemin, "control.tar")
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r:") as t:
        return {m.name.removeprefix("./"): t.extractfile(m).read().decode() for m in t if m.isfile()}


def md5sums(texte):
    return {l[34:]: l[:32] for l in texte.splitlines() if l}


def parcourir(chemin):
    """Iterates over (name without ./, member, md5 or None) of data.tar."""
    nom, brut = deb.lire_membre(chemin, "data.tar")
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r|") as t:
        for m in t:
            h = None
            if m.isfile():
                f, md5 = t.extractfile(m), hashlib.md5()
                for bloc in iter(lambda: f.read(1 << 20), b""):
                    md5.update(bloc)
                h = md5.hexdigest()
            yield m.name.removeprefix("./").rstrip("/"), m, h


def scripts_de_l_arbre(chemin):
    """Content of the scripts under opt/zimbra/onlyoffice/bin/ (run by root, for the most part)."""
    nom, brut = deb.lire_membre(chemin, "data.tar")
    out = {}
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r|") as t:
        for m in t:
            n = m.name.removeprefix("./")
            if m.isfile() and n.startswith("opt/zimbra/onlyoffice/bin/") and m.size < 1 << 20:
                out[n] = t.extractfile(m).read().decode("utf-8", "replace")
    return out


def amont_de(nom):
    """Possible upstream paths: CONF is under DS, a config file can come from either."""
    return [la + nom[len(ici):] for ici, la in ((CONF, CONF_AMONT), (DS, DS_AMONT), (DOC, DOC_AMONT))
            if nom.startswith(ici)]


def main():
    fluidng, officiel = sys.argv[1], sys.argv[2]
    zcsplus = sys.argv[3] if len(sys.argv) > 3 else None
    erreurs = []

    # upstream fingerprints: the official md5sums, plus the configuration conffiles (absent from md5sums)
    ref = md5sums(controle(officiel)["md5sums"])
    for nom, m, h in parcourir(officiel):
        if h and nom.startswith(CONF_AMONT):
            ref[nom] = h

    ctl = controle(fluidng)
    declares = md5sums(ctl["md5sums"])
    vus, reps, propres = {}, set(), []
    identiques = 0
    for nom, m, h in parcourir(fluidng):
        if m.uname != "root" or m.gname != "root" or m.uid or m.gid:
            erreurs.append(f"owner {m.uname}:{m.gname}: {nom}")
        parent = nom.rsplit("/", 1)[0] if "/" in nom else "."
        if nom != "." and parent not in reps:
            erreurs.append(f"parent not emitted before: {nom}")
        if m.isdir():
            reps.add(nom)
            continue
        if not nom.startswith(PREFIXES_ADMIS):
            erreurs.append(f"out of scope: {nom}")
        if h is None:
            continue
        vus[nom] = h
        sources = [s for s in amont_de(nom) if s in ref]
        if not sources:
            propres.append(nom)
        elif any(ref[s] == h for s in sources):
            identiques += 1
        else:
            erreurs.append(f"differs from upstream: {nom}")

    # ZS-176: no maintainer script makes zimbra the owner of the tree (root runs the scripts)
    zs176 = r"""chown\s+(-\w+\s+)*-\w*R\w*\s+(-\w+\s+)*zimbra\S*\s+["']?/opt/zimbra/onlyoffice/?["']?(\s|[;&|]|$)"""
    for script, texte in ctl.items():
        if re.search(zs176, texte):
            erreurs.append(f"{script}: chown -R zimbra of /opt/zimbra/onlyoffice (ZS-176)")

    # ZS-176 again: no script in the tree makes zimbra the owner of anything. Run by root, they
    # execute binaries of the tree (zcsng3: generate-allfonts gave server/FileConverter/bin,
    # loaded by root through LD_LIBRARY_PATH, to zimbra).
    for n, texte in scripts_de_l_arbre(fluidng).items():
        for ligne in texte.splitlines():
            if not ligne.lstrip().startswith("#") and re.search(r"chown\s+(-\S+\s+)*zimbra\b", ligne):
                erreurs.append(f"{n}: \"{ligne.strip()}\" (ZS-176)")

    if vus != declares:
        manquants = sorted(set(vus) ^ set(declares))[:5]
        diff = [n for n in vus if n in declares and vus[n] != declares[n]][:5]
        erreurs.append(f"md5sums do not match: presence {manquants}, fingerprint {diff}")

    print(f"control:\n  " + ctl["control"].strip().replace("\n", "\n  "))
    print(f"\nfiles: {len(vus)}; identical to upstream: {identiques}; fluid-ng's own: {len(propres)}")
    for n in propres:
        print("  + " + n)

    if zcsplus:
        theirs = set(md5sums(controle(zcsplus)["md5sums"]))
        ours = set(vus)
        par_rep = lambda noms: collections.Counter("/".join(n.split("/")[:6]) for n in noms)
        print("\nin zcsplus 9.4, absent from fluid-ng (by directory):")
        for r, k in par_rep(theirs - ours).most_common(15):
            print(f"  {k:5}  {r}")
        print("in fluid-ng, absent from zcsplus 9.4 (by directory):")
        for r, k in par_rep(ours - theirs).most_common(15):
            print(f"  {k:5}  {r}")

    print("\nRESULT: " + ("pass" if not erreurs else f"fail, {len(erreurs)} fault(s)"))
    for e in erreurs[:30]:
        print("  ! " + e)
    sys.exit(1 if erreurs else 0)


if __name__ == "__main__":
    main()
