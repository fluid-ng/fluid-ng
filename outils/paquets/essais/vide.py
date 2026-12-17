# SPDX-License-Identifier: AGPL-3.0-or-later
"""Essai des paquets vides de transition (outils/paquet_vide.py), sans dpkg ni réseau.

Usage : python3 -I outils/paquets/essais/vide.py [paquets/fluid-ng-<module> ...]   (par défaut : front, gateway, convert, admin, 2fa, office, office-ds, eas, spell)

Pour chaque module : deux constructions donnent les mêmes octets ; le paquet porte l'ancien nom, un amont qui ne passe pas au-dessous
de la dernière GA livrée avec la révision zcsng1, un Pre-Depends exact sur le paquet neuf et aucun script de
maintenance ; il ne contient que le renvoi de la commande, sa doc et son copyright ; le renvoi appelle la commande neuve ;
md5sums dit vrai. Rouge : un script de maintenance de plus, ou un Depends au lieu du Pre-Depends, ou une version au-dessous
de celle de la dernière GA livrée, ou un module en révision autre que fluidng1, fait échouer l'essai.
"""
import hashlib
import io
import re
import sys
import tarfile
import tempfile
from pathlib import Path

RACINE = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(RACINE / "outils"))
import deb  # noqa: E402
import paquet_vide  # noqa: E402

# La version de chaque ancien paquet vide dans la dernière GA livrée (la GA 141, dépôt v1-48) : le vide ne passe jamais au-dessous.
# À mettre à jour à chaque GA livrée. Une version égale est permise : le module n'a pas changé, le vide garde ses octets
# (C8 de controler.py le vérifie sur le dépôt).
EN_SERVICE = {"zcs-ng-front": "0.6.1-zcsng1", "zcs-ng-gateway": "0.3.1-zcsng1", "zcs-ng-convert": "0.2.2-zcsng1",
              "zcs-ng-admin": "0.10.1-zcsng1", "zcs-ng-2fa": "0.9.5.2-zcsng1", "zcs-ng-office": "0.2.0-zcsng1",
              "zcs-ng-office-ds": "10.0.0.169.1-zcsng1", "zcs-ng-eas": "0.2.2-zcsng1",
              "zcs-ng-spell": "0.2.2-zcsng1"}
SCRIPTS = {"preinst", "postinst", "prerm", "postrm", "config", "templates", "triggers", "conffiles"}


def comparer_parties(a, b):
    """Algorithme de deb-version(7), pour une partie (amont ou révision) : lettres, puis chiffres, tour à tour."""
    def poids(c):
        if c == "~":
            return -1
        if c == "":
            return 0
        return ord(c) if c.isalpha() else ord(c) + 256

    while a or b:
        pa, pb = re.match(r"\D*", a).group(), re.match(r"\D*", b).group()
        a, b = a[len(pa):], b[len(pb):]
        for x, y in zip(pa.ljust(max(len(pa), len(pb))), pb.ljust(max(len(pa), len(pb)))):
            px, py = poids(x.strip()), poids(y.strip())
            if px != py:
                return -1 if px < py else 1
        na, nb = re.match(r"\d*", a).group(), re.match(r"\d*", b).group()
        a, b = a[len(na):], b[len(nb):]
        if int(na or 0) != int(nb or 0):
            return -1 if int(na or 0) < int(nb or 0) else 1
    return 0


def plus_haute(v, w):
    """v > w pour deux versions sans époque, « amont-révision »."""
    (ua, _, ra), (uw, _, rw) = v.partition("-"), w.partition("-")
    if (c := comparer_parties(ua, uw)) != 0:
        return c > 0
    return comparer_parties(ra, rw) > 0


def lire(paquet):
    _, brut = deb.lire_membre(paquet, "control.tar")
    nom_c, brut_c = deb.lire_membre(paquet, "control.tar")
    controle, scripts = {}, set()
    with tarfile.open(fileobj=deb.decompresseur(nom_c, brut_c), mode="r|") as t:
        for m in t:
            if m.isfile():
                nom = m.name.removeprefix("./")
                texte = t.extractfile(m).read()
                if nom == "control":
                    for ligne in texte.decode().splitlines():
                        if ligne and not ligne.startswith(" ") and ":" in ligne:
                            k, _, v = ligne.partition(":")
                            controle[k] = v.strip()
                elif nom == "md5sums":
                    controle["md5sums"] = texte.decode()
                else:
                    scripts.add(nom)
    nom_d, brut_d = deb.lire_membre(paquet, "data.tar")
    fichiers = {}
    with tarfile.open(fileobj=deb.decompresseur(nom_d, brut_d), mode="r|") as t:
        for m in t:
            if m.isfile():
                fichiers[m.name.removeprefix("./")] = (m.mode, t.extractfile(m).read())
    return controle, scripts, fichiers


def main():
    modules = [Path(a).resolve() for a in sys.argv[1:]] or [RACINE / "paquets" / f"fluid-ng-{m}" for m in ("front", "gateway", "convert", "admin", "2fa", "office", "office-ds", "eas", "spell")]
    echec = 0
    ok = lambda m: print(f"ok    {m}")  # noqa: E731

    def ko(m):
        nonlocal echec
        echec = 1
        print(f"ÉCHEC {m}")

    for module in modules:
        s = paquet_vide.lire_source(module)
        with tempfile.TemporaryDirectory() as t:
            a = paquet_vide.construire(module, Path(t) / "a")
            b = paquet_vide.construire(module, Path(t) / "b")
            if a.read_bytes() == b.read_bytes():
                ok(f"{s['ancien']} : deux constructions, les mêmes octets")
            else:
                ko(f"{s['ancien']} : deux constructions différentes")
            controle, scripts, fichiers = lire(a)
        if controle.get("Package") == s["ancien"] and controle.get("Architecture") == "all":
            ok(f"{s['ancien']} : porte l'ancien nom")
        else:
            ko(f"{s['ancien']} : nom ou architecture : {controle.get('Package')} {controle.get('Architecture')}")
        v = controle.get("Version", "")
        if v.endswith("-zcsng1") and (v == EN_SERVICE[s["ancien"]] or plus_haute(v, EN_SERVICE[s["ancien"]])):
            ok(f"{s['ancien']} : {v}, pas au-dessous de {EN_SERVICE[s['ancien']]} (la dernière GA livrée)")
        else:
            ko(f"{s['ancien']} : version {v}, pas au-dessous de {EN_SERVICE[s['ancien']]} attendue, en zcsng1")
        # Un module qui a un vide ne change jamais de révision seule : le vide pose un Pre-Depends exact sur sa version,
        # donc un module en fluidng2 sous la même version amont laisserait deux vides de mêmes nom et version, d'octets
        # différents. Un changement de binaire ou de paquet monte la version amont, la révision reste fluidng1.
        if s["version_nouveau"].endswith("-fluidng1"):
            ok(f"{s['ancien']} : {s['nouveau']} en révision fluidng1")
        else:
            ko(f"{s['ancien']} : {s['nouveau']} {s['version_nouveau']} : révision autre que fluidng1, version amont à monter")
        if controle.get("Pre-Depends") == f"{s['nouveau']} (= {s['version_nouveau']})" and "Depends" not in controle:
            ok(f"{s['ancien']} : Pre-Depends exact sur {s['nouveau']}, pas de Depends")
        else:
            ko(f"{s['ancien']} : dépendances : {controle.get('Pre-Depends')} / {controle.get('Depends')}")
        for rubrique in ("Breaks", "Conflicts", "Replaces", "Provides"):
            if rubrique in controle:
                ko(f"{s['ancien']} : {rubrique} posé : ferait retirer l'ancien, ou prendre ses fichiers")
        if not scripts & SCRIPTS:
            ok(f"{s['ancien']} : aucun script de maintenance")
        else:
            ko(f"{s['ancien']} : scripts de maintenance : {sorted(scripts & SCRIPTS)}")
        voulus = {f"usr/sbin/{s['ancien']}-config", f"usr/share/doc/{s['ancien']}/README", f"usr/share/doc/{s['ancien']}/copyright"}
        if set(fichiers) == voulus:
            ok(f"{s['ancien']} : seulement le renvoi, sa doc et son copyright")
        else:
            ko(f"{s['ancien']} : fichiers : {sorted(set(fichiers) ^ voulus)}")
        mode, texte = fichiers.get(f"usr/sbin/{s['ancien']}-config", (0, b""))
        if mode == 0o755 and f"exec /usr/sbin/{s['nouveau']}-config \"$@\"".encode() in texte and b">&2" in texte:
            ok(f"{s['ancien']} : le renvoi appelle {s['nouveau']}-config, avec un avertissement sur la sortie d'erreur")
        else:
            ko(f"{s['ancien']} : renvoi : mode {oct(mode)}, {texte[:120]!r}")
        sommes = dict(ligne.split("  ", 1)[::-1] for ligne in controle.get("md5sums", "").splitlines())
        if sommes and all(hashlib.md5(fichiers[n][1]).hexdigest() == h for n, h in sommes.items()) and set(sommes) == set(fichiers):
            ok(f"{s['ancien']} : md5sums conforme")
        else:
            ko(f"{s['ancien']} : md5sums")
    print("RÉSULTAT :", "ÉCHEC" if echec else "vert")
    sys.exit(echec)


if __name__ == "__main__":
    main()
