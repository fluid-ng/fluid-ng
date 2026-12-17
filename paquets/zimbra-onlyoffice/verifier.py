"""Vérifie un zimbra-onlyoffice zcs-ng construit, indépendamment du constructeur.

Usage : python3 -I paquets/zimbra-onlyoffice/verifier.py <zimbra-onlyoffice.deb> <onlyoffice-documentserver.deb> [<zimbra-onlyoffice zcsplus.deb>]

Contrôles :
- tout fichier repris de l'amont est identique au md5 près ;
- md5sums du paquet conforme au contenu, entrées root:root, parents avant enfants, rien hors périmètre ;
- aucun script de maintenance ne rend /opt/zimbra/onlyoffice à zimbra, aucun script de bin/ ne
  rend quoi que ce soit à zimbra (ZS-176) ;
- liste des fichiers propres à zcs-ng ;
- avec le paquet zcsplus : écarts d'arborescence par rapport à lui.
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
    """Itère sur (nom sans ./, membre, md5 ou None) du data.tar."""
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
    """Contenu des scripts sous opt/zimbra/onlyoffice/bin/ (lancés par root, pour la plupart)."""
    nom, brut = deb.lire_membre(chemin, "data.tar")
    out = {}
    with tarfile.open(fileobj=deb.decompresseur(nom, brut), mode="r|") as t:
        for m in t:
            n = m.name.removeprefix("./")
            if m.isfile() and n.startswith("opt/zimbra/onlyoffice/bin/") and m.size < 1 << 20:
                out[n] = t.extractfile(m).read().decode("utf-8", "replace")
    return out


def amont_de(nom):
    """Chemins amont possibles : CONF est sous DS, un fichier de config peut venir de l'un ou de l'autre."""
    return [la + nom[len(ici):] for ici, la in ((CONF, CONF_AMONT), (DS, DS_AMONT), (DOC, DOC_AMONT))
            if nom.startswith(ici)]


def main():
    zcsng, officiel = sys.argv[1], sys.argv[2]
    zcsplus = sys.argv[3] if len(sys.argv) > 3 else None
    erreurs = []

    # empreintes amont : md5sums officiel, plus les conffiles de configuration (absents de md5sums)
    ref = md5sums(controle(officiel)["md5sums"])
    for nom, m, h in parcourir(officiel):
        if h and nom.startswith(CONF_AMONT):
            ref[nom] = h

    ctl = controle(zcsng)
    declares = md5sums(ctl["md5sums"])
    vus, reps, propres = {}, set(), []
    identiques = 0
    for nom, m, h in parcourir(zcsng):
        if m.uname != "root" or m.gname != "root" or m.uid or m.gid:
            erreurs.append(f"propriétaire {m.uname}:{m.gname} : {nom}")
        parent = nom.rsplit("/", 1)[0] if "/" in nom else "."
        if nom != "." and parent not in reps:
            erreurs.append(f"parent non émis avant : {nom}")
        if m.isdir():
            reps.add(nom)
            continue
        if not nom.startswith(PREFIXES_ADMIS):
            erreurs.append(f"hors périmètre : {nom}")
        if h is None:
            continue
        vus[nom] = h
        sources = [s for s in amont_de(nom) if s in ref]
        if not sources:
            propres.append(nom)
        elif any(ref[s] == h for s in sources):
            identiques += 1
        else:
            erreurs.append(f"diffère de l'amont : {nom}")

    # ZS-176 : aucun script de maintenance ne rend l'arbre à zimbra (root en exécute les scripts)
    zs176 = r"""chown\s+(-\w+\s+)*-\w*R\w*\s+(-\w+\s+)*zimbra\S*\s+["']?/opt/zimbra/onlyoffice/?["']?(\s|[;&|]|$)"""
    for script, texte in ctl.items():
        if re.search(zs176, texte):
            erreurs.append(f"{script} : chown -R zimbra de /opt/zimbra/onlyoffice (ZS-176)")

    # ZS-176 encore : aucun script de l'arbre ne rend quoi que ce soit à zimbra. Lancés par root, ils
    # exécutent des binaires de l'arbre (zcsng3 : generate-allfonts rendait server/FileConverter/bin,
    # chargé par root via LD_LIBRARY_PATH, à zimbra).
    for n, texte in scripts_de_l_arbre(zcsng).items():
        for ligne in texte.splitlines():
            if not ligne.lstrip().startswith("#") and re.search(r"chown\s+(-\S+\s+)*zimbra\b", ligne):
                erreurs.append(f"{n} : « {ligne.strip()} » (ZS-176)")

    if vus != declares:
        manquants = sorted(set(vus) ^ set(declares))[:5]
        diff = [n for n in vus if n in declares and vus[n] != declares[n]][:5]
        erreurs.append(f"md5sums non conforme : présence {manquants}, empreinte {diff}")

    print(f"control :\n  " + ctl["control"].strip().replace("\n", "\n  "))
    print(f"\nfichiers : {len(vus)} ; identiques à l'amont : {identiques} ; propres à zcs-ng : {len(propres)}")
    for n in propres:
        print("  + " + n)

    if zcsplus:
        theirs = set(md5sums(controle(zcsplus)["md5sums"]))
        ours = set(vus)
        par_rep = lambda noms: collections.Counter("/".join(n.split("/")[:6]) for n in noms)
        print("\nchez zcsplus 9.4, absents de zcs-ng (par répertoire) :")
        for r, k in par_rep(theirs - ours).most_common(15):
            print(f"  {k:5}  {r}")
        print("dans zcs-ng, absents de zcsplus 9.4 (par répertoire) :")
        for r, k in par_rep(ours - theirs).most_common(15):
            print(f"  {k:5}  {r}")

    print("\nRÉSULTAT : " + ("conforme" if not erreurs else f"{len(erreurs)} anomalie(s)"))
    for e in erreurs[:30]:
        print("  ! " + e)
    sys.exit(1 if erreurs else 0)


if __name__ == "__main__":
    main()
