# SPDX-License-Identifier: AGPL-3.0-or-later
"""Test of the empty transition packages (outils/paquet_vide.py), without dpkg or network.

Usage: python3 -I outils/paquets/essais/vide.py [paquets/fluid-ng-<module> ...]   (default: front, gateway, convert, admin, 2fa, office, office-ds, eas, spell)

For each module: two builds give the same bytes; the package carries the old name, an upstream that does not go below
the last shipped GA, with revision zcsng1, an exact Pre-Depends on the new package and no maintainer
script; it holds only the command's redirect, its doc and its copyright; the redirect calls the new command;
md5sums is right. Red: one more maintainer script, or a Depends instead of the Pre-Depends, or a version below
that of the last shipped GA, or a module at a revision other than fluidng1, fails the test.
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

# The version of each old empty package in the last shipped GA (GA 141, repository v1-48): the empty one never goes below.
# To update at each shipped GA. An equal version is allowed: the module has not changed, the empty one keeps its bytes
# (C8 of controler.py checks it on the repository).
EN_SERVICE = {"zcs-ng-front": "0.6.1-zcsng1", "zcs-ng-gateway": "0.3.1-zcsng1", "zcs-ng-convert": "0.2.2-zcsng1",
              "zcs-ng-admin": "0.10.1-zcsng1", "zcs-ng-2fa": "0.9.5.2-zcsng1", "zcs-ng-office": "0.2.0-zcsng1",
              "zcs-ng-office-ds": "10.0.0.169.1-zcsng1", "zcs-ng-eas": "0.2.2-zcsng1",
              "zcs-ng-spell": "0.2.2-zcsng1"}
SCRIPTS = {"preinst", "postinst", "prerm", "postrm", "config", "templates", "triggers", "conffiles"}


def comparer_parties(a, b):
    """Algorithm of deb-version(7), for one part (upstream or revision): letters, then digits, in turn."""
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
    """v > w for two versions without epoch, "upstream-revision"."""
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
        print(f"FAIL  {m}")

    for module in modules:
        s = paquet_vide.lire_source(module)
        with tempfile.TemporaryDirectory() as t:
            a = paquet_vide.construire(module, Path(t) / "a")
            b = paquet_vide.construire(module, Path(t) / "b")
            if a.read_bytes() == b.read_bytes():
                ok(f"{s['ancien']}: two builds, the same bytes")
            else:
                ko(f"{s['ancien']}: two different builds")
            controle, scripts, fichiers = lire(a)
        if controle.get("Package") == s["ancien"] and controle.get("Architecture") == "all":
            ok(f"{s['ancien']}: carries the old name")
        else:
            ko(f"{s['ancien']}: name or architecture: {controle.get('Package')} {controle.get('Architecture')}")
        v = controle.get("Version", "")
        if v.endswith("-zcsng1") and (v == EN_SERVICE[s["ancien"]] or plus_haute(v, EN_SERVICE[s["ancien"]])):
            ok(f"{s['ancien']}: {v}, not below {EN_SERVICE[s['ancien']]} (the last shipped GA)")
        else:
            ko(f"{s['ancien']}: version {v}, expected not below {EN_SERVICE[s['ancien']]}, at zcsng1")
        # A module that has an empty package never changes its revision alone: the empty one sets an exact Pre-Depends on
        # its version, so a module at fluidng2 under the same upstream version would leave two empty packages with the
        # same name and version, and different bytes. A change of binary or package raises the upstream version, the
        # revision stays fluidng1.
        if s["version_nouveau"].endswith("-fluidng1"):
            ok(f"{s['ancien']}: {s['nouveau']} at revision fluidng1")
        else:
            ko(f"{s['ancien']}: {s['nouveau']} {s['version_nouveau']}: revision other than fluidng1, raise the upstream version")
        if controle.get("Pre-Depends") == f"{s['nouveau']} (= {s['version_nouveau']})" and "Depends" not in controle:
            ok(f"{s['ancien']}: exact Pre-Depends on {s['nouveau']}, no Depends")
        else:
            ko(f"{s['ancien']}: dependencies: {controle.get('Pre-Depends')} / {controle.get('Depends')}")
        for rubrique in ("Breaks", "Conflicts", "Replaces", "Provides"):
            if rubrique in controle:
                ko(f"{s['ancien']}: {rubrique} set: would remove the old one, or take its files")
        if not scripts & SCRIPTS:
            ok(f"{s['ancien']}: no maintainer script")
        else:
            ko(f"{s['ancien']}: maintainer scripts: {sorted(scripts & SCRIPTS)}")
        voulus = {f"usr/sbin/{s['ancien']}-config", f"usr/share/doc/{s['ancien']}/README", f"usr/share/doc/{s['ancien']}/copyright"}
        if set(fichiers) == voulus:
            ok(f"{s['ancien']}: only the redirect, its doc and its copyright")
        else:
            ko(f"{s['ancien']}: files: {sorted(set(fichiers) ^ voulus)}")
        mode, texte = fichiers.get(f"usr/sbin/{s['ancien']}-config", (0, b""))
        if mode == 0o755 and f"exec /usr/sbin/{s['nouveau']}-config \"$@\"".encode() in texte and b">&2" in texte:
            ok(f"{s['ancien']}: the redirect calls {s['nouveau']}-config, with a warning on standard error")
        else:
            ko(f"{s['ancien']}: redirect: mode {oct(mode)}, {texte[:120]!r}")
        sommes = dict(ligne.split("  ", 1)[::-1] for ligne in controle.get("md5sums", "").splitlines())
        if sommes and all(hashlib.md5(fichiers[n][1]).hexdigest() == h for n, h in sommes.items()) and set(sommes) == set(fichiers):
            ok(f"{s['ancien']}: md5sums right")
        else:
            ko(f"{s['ancien']}: md5sums")
    print("RESULT:", "FAIL" if echec else "PASS")
    sys.exit(echec)


if __name__ == "__main__":
    main()
