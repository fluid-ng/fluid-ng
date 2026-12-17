# SPDX-License-Identifier: AGPL-3.0-or-later
"""D4, le nom d'avant ne revient pas : aucune occurrence de « zcs-ng » hors de la liste.

Usage : python3 -I essais/nom.py [--racine DÉPÔT] [--liste FICHIER] [--aujourdhui AAAA-MM-JJ] [--limite CHEMIN]... [--detail]
        python3 -I essais/nom.py --essai

Parcourt les fichiers suivis par git du dépôt (git ls-files) et cherche le nom d'avant le renommage sous toutes ses
formes : zcs-ng, zcs_ng, zcsng, ZCSNG, ZCS_NG (sans tenir compte de la casse). Chaque occurrence doit être dans la liste ;
une ligne de la liste dit où, pour quel motif, pourquoi, et quand l'entrée part.

Format de la liste (une entrée par ligne, quatre champs séparés par une tabulation ; « # » commence un commentaire) :

    chemin <TAB> motif <TAB> raison <TAB> retrait

- chemin : un motif de chemin du dépôt (fnmatch : * couvre aussi les « / ») ;
- motif : une expression régulière cherchée dans la ligne (« . » : n'importe quelle ligne du fichier) ;
- raison : pourquoi le nom d'avant reste ici ;
- retrait : une date AAAA-MM-JJ, passée laquelle l'entrée devient une erreur, « jamais » (exception gardée, § 1.7 du
  plan de transition), ou un événement qui fixera la date (ex. « montée-de-zimbra ») : il est dit au rapport, pas jugé.

La garde échoue (code 1) pour : une occurrence hors liste ; une entrée dont la date est passée ; une entrée qui ne couvre
aucune occurrence (la liste ne doit pas garder ce qui est parti) ; une ligne de la liste mal formée. L'occurrence est jugée seule : elle n'est couverte que si elle tombe dans le texte qu'un
motif trouve dans la ligne. Sont lus aussi le nom des fichiers, la cible des liens et les octets des fichiers qui ne sont
pas du texte UTF-8 (ligne 0). Avec --limite (un motif de chemin, répétable), la garde ne regarde que ces chemins et ne juge
pas les entrées inutilisées : c'est la forme d'un CI de module.
"""
import fnmatch
import os
import re
import subprocess
import sys
import tempfile
from datetime import date
from pathlib import Path

NOM = re.compile(r"zcs[-_]?ng", re.IGNORECASE)


def lire_liste(chemin):
    entrees, erreurs = [], []
    for n, ligne in enumerate(Path(chemin).read_text(encoding="utf-8").splitlines(), 1):
        if not ligne.strip() or ligne.lstrip().startswith("#"):
            continue
        champs = ligne.split("\t")
        if len(champs) != 4 or not all(c.strip() for c in champs):
            erreurs.append(f"{chemin}:{n} : quatre champs séparés par une tabulation attendus")
            continue
        glob, motif, raison, retrait = (c.strip() for c in champs)
        try:
            re_motif = re.compile(motif)
        except re.error as e:
            erreurs.append(f"{chemin}:{n} : motif invalide : {e}")
            continue
        limite = None
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", retrait):
            limite = date.fromisoformat(retrait)
        elif retrait != "jamais" and not re.fullmatch(r"[a-zà-ÿ][a-zà-ÿ0-9-]*", retrait):
            erreurs.append(f"{chemin}:{n} : retrait « {retrait} » : une date, « jamais » ou un événement (minuscules, tirets)")
            continue
        entrees.append({"n": n, "glob": glob, "motif": re_motif, "raison": raison, "retrait": retrait, "limite": limite, "vues": 0})
    return entrees, erreurs


def occurrences(racine):
    """(chemin, numéro de ligne, texte) de chaque ligne qui porte le nom : dans le texte, dans le nom du fichier (ligne 0),
    dans la cible d'un lien (ligne 0) et, pour un fichier qui n'est pas du texte UTF-8, dans ses octets (ligne 0)."""
    fichiers = subprocess.run(["git", "ls-files", "-z"], cwd=racine, check=True, capture_output=True).stdout.split(b"\0")
    for brut in fichiers:
        if not brut:
            continue
        nom = brut.decode("utf-8", "replace")
        chemin = Path(racine) / nom
        if NOM.search(nom):
            yield nom, 0, f"(nom du fichier) {nom}"
        if chemin.is_symlink():
            cible = os.readlink(chemin)
            if NOM.search(cible):
                yield nom, 0, f"(lien vers) {cible}"
            continue
        if not chemin.is_file():
            continue
        try:
            octets = chemin.read_bytes()
        except OSError:
            continue
        try:
            texte = octets.decode("utf-8")
        except UnicodeDecodeError:
            if re.search(rb"zcs[-_]?ng", octets, re.IGNORECASE):
                yield nom, 0, "(octets d'un fichier qui n'est pas du texte UTF-8)"
            continue
        for n, ligne in enumerate(texte.splitlines(), 1):
            if NOM.search(ligne):
                yield nom, n, ligne


def fusionner(spans):
    """Les intervalles qui se touchent ou se recouvrent n'en font qu'un : le motif « . » couvre toute la ligne, pas un caractère."""
    out = []
    for d, f in sorted(spans):
        if out and d <= out[-1][1]:
            out[-1] = (out[-1][0], max(out[-1][1], f))
        else:
            out.append((d, f))
    return out


def juger(racine, liste, aujourdhui, limites=()):
    """Chaque occurrence est jugée seule : elle n'est couverte que si elle tombe dans le texte qu'un motif trouve dans la ligne
    (un motif qui couvre la première occurrence d'une ligne ne cache pas la seconde)."""
    entrees, erreurs = lire_liste(liste)
    hors = []
    for nom, n, ligne in occurrences(racine):
        if limites and not any(fnmatch.fnmatchcase(nom, g) for g in limites):
            continue
        # une ligne 0 (nom de fichier, cible de lien, octets) est jugée d'un bloc : un motif qui s'y trouve la couvre
        occ = [m.span() for m in NOM.finditer(ligne)] if n else [(0, len(ligne))]
        couvert = [False] * len(occ)
        for e in entrees:
            if not fnmatch.fnmatchcase(nom, e["glob"]):
                continue
            if n == 0:
                # une ligne 0 est jugée d'un bloc : un motif qui s'y trouve la couvre
                trouves = [(0, len(ligne))] if e["motif"].search(ligne) else []
            else:
                trouves = fusionner([m.span() for m in e["motif"].finditer(ligne)])
            for i, (d, f) in enumerate(occ):
                if any(td <= d and f <= tf for td, tf in trouves):
                    couvert[i] = True
                    e["vues"] += 1
        if not all(couvert):
            hors.append((nom, n, ligne.strip()))
    for e in entrees:
        if e["limite"] is not None and e["limite"] < aujourdhui:
            erreurs.append(f"{liste}:{e['n']} : entrée échue le {e['retrait']} ({e['glob']}) : {e['raison']}")
        # bornée à des chemins, la garde ne voit pas toutes les occurrences : elle ne juge pas les entrées inutilisées
        if e["vues"] == 0 and not limites:
            erreurs.append(f"{liste}:{e['n']} : entrée sans occurrence ({e['glob']}) : à ôter de la liste")
    return entrees, hors, erreurs


def rapport(entrees, hors, erreurs, detail):
    par_dossier = {}
    for nom, _, _ in hors:
        d = nom.split("/")[0] if "/" in nom else "."
        par_dossier[d] = par_dossier.get(d, 0) + 1
    evenements = sorted({e["retrait"] for e in entrees if e["limite"] is None and e["retrait"] != "jamais"})
    print(f"liste : {len(entrees)} entrées ; hors liste : {len(hors)} occurrence(s)")
    for d, n in sorted(par_dossier.items(), key=lambda x: -x[1]):
        print(f"  hors liste : {n:5d}  {d}")
    if evenements:
        print("retraits à dater : " + ", ".join(evenements))
    if detail:
        for nom, n, ligne in hors:
            print(f"  {nom}:{n}: {ligne[:140]}")
    for e in erreurs:
        print("  ! " + e)
    print("RÉSULTAT : " + ("conforme" if not hors and not erreurs else "échec"))


def essai():
    """Rouge puis vert, sur un dépôt jetable : chaque règle de la garde est jouée."""
    echec = 0

    def ko(m):
        nonlocal echec
        echec = 1
        print("ÉCHEC", m)

    def ok(m):
        print("ok   ", m)

    with tempfile.TemporaryDirectory() as t:
        racine = Path(t) / "depot"
        racine.mkdir()
        sh = lambda *a: subprocess.run(a, cwd=racine, check=True, capture_output=True)  # noqa: E731
        sh("git", "init", "-q")
        (racine / "a.sh").write_text("echo zcs-ng-front\nrien\n", encoding="utf-8")
        (racine / "b.md").write_text("ZCSNG_X=1\n", encoding="utf-8")
        (racine / "c.bin").write_bytes(b"\xff\xfezcs-ng\x00")
        sh("git", "add", "-A")
        liste = racine.parent / "liste.txt"
        aujourdhui = date(2026, 12, 6)

        def jouer(texte):
            liste.write_text(texte, encoding="utf-8")
            return juger(racine, liste, aujourdhui)

        _, hors, err = jouer("")
        (ok if len(hors) == 3 and not err else ko)(f"liste vide : trois occurrences hors liste, dont les octets d'un fichier qui n'est pas du texte ({len(hors)})")
        _, hors, err = jouer("a.sh\tzcs-ng-front\trenvoi\tjamais\nb.md\tZCSNG_\tlecture de l'ancien nom\tmontée-de-zimbra\nc.bin\t.\tdonnée binaire\tjamais\n")
        (ok if not hors and not err else ko)(f"liste complète : conforme ({hors}, {err})")
        _, hors, err = jouer("a.sh\tzcs-ng-front\trenvoi\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if len(hors) == 1 and hors[0][0] == "b.md" else ko)("une occurrence non listée est refusée")
        _, hors, err = jouer("a.sh\tautre-chose\trenvoi\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if len(hors) == 1 and hors[0][0] == "a.sh" else ko)("le motif doit couvrir la ligne : un chemin seul ne suffit pas")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\t2026-12-05\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if not hors and any("échue" in e for e in err) else ko)("une entrée échue est refusée")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\t2026-12-06\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if not hors and not err else ko)("le jour du retrait, l'entrée vaut encore")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\nd.txt\t.\tr\tjamais\n")
        (ok if not hors and any("sans occurrence" in e for e in err) else ko)("une entrée sans occurrence est refusée")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tsans-retrait\n")
        (ok if any("quatre champs" in e for e in err) else ko)("une ligne mal formée est refusée")
        _, hors, err = jouer("a.sh\t(\tr\tjamais\n")
        (ok if any("motif invalide" in e for e in err) else ko)("un motif invalide est refusé")
        _, hors, err = jouer("a.sh\t.\tr\tdemain-peut-etre?\n")
        (ok if any("retrait" in e for e in err) else ko)("un retrait qui n'est ni date, ni « jamais », ni événement est refusé")

        # chaque occurrence est jugée seule : un motif qui couvre la première occurrence d'une ligne ne cache pas la seconde
        (racine / "e.sh").write_text("echo zcs-ng-front et ZCSNG_AUTRE\n", encoding="utf-8")
        sh("git", "add", "e.sh")
        base = "a.sh\tzcs-ng-front\tr\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n"
        _, hors, err = jouer(base + "e.sh\tzcs-ng-front\tr\tjamais\n")
        (ok if [h[0] for h in hors] == ["e.sh"] else ko)(f"rouge : la seconde occurrence d'une ligne n'est pas cachée par la première ({hors})")
        _, hors, err = jouer(base + "e.sh\tzcs-ng-front|ZCSNG_AUTRE\tr\tjamais\n")
        (ok if not hors and not err else ko)(f"vert : un motif qui couvre les deux occurrences suffit ({hors}, {err})")
        # le nom d'un fichier, la cible d'un lien
        (racine / "zcs-ng-x.txt").write_text("rien\n", encoding="utf-8")
        os.symlink("zcs-ng-front.sh", racine / "lien")
        sh("git", "add", "zcs-ng-x.txt", "lien")
        avec = base + "e.sh\tzcs-ng-front|ZCSNG_AUTRE\tr\tjamais\n"
        _, hors, err = jouer(avec)
        (ok if sorted(h[0] for h in hors) == ["lien", "zcs-ng-x.txt"] else ko)(f"le nom d'un fichier et la cible d'un lien sont lus ({hors})")
        _, hors, err = jouer(avec + "zcs-ng-x.txt\t.\tr\tjamais\nlien\t.\tr\tjamais\n")
        (ok if not hors and not err else ko)(f"listés, ils passent ({hors}, {err})")
        # bornée à des chemins, la garde ne voit que ceux-là et ne juge pas les entrées inutilisées
        liste.write_text("a.sh\tzcs-ng-front\tr\tjamais\n", encoding="utf-8")
        _, hors, err = juger(racine, liste, aujourdhui, ("a.sh",))
        (ok if not hors and not err else ko)(f"bornée à un chemin : conforme ({hors}, {err})")
        _, hors, err = juger(racine, liste, aujourdhui, ("e.sh",))
        (ok if [h[0] for h in hors] == ["e.sh"] else ko)("bornée à un chemin : ce qui est dedans est jugé")
    print("ESSAI : " + ("ÉCHEC" if echec else "conforme"))
    return echec


def main():
    args = sys.argv[1:]
    if args == ["--essai"]:
        sys.exit(essai())
    limites = []
    options = {"--racine": ".", "--liste": str(Path(__file__).resolve().parent / "nom-liste.txt"), "--aujourdhui": date.today().isoformat()}
    detail = False
    while args:
        a = args.pop(0)
        if a == "--detail":
            detail = True
        elif a == "--limite" and args:
            limites.append(args.pop(0))
        elif a in options and args:
            options[a] = args.pop(0)
        else:
            raise SystemExit(__doc__)
    entrees, hors, erreurs = juger(options["--racine"], options["--liste"], date.fromisoformat(options["--aujourdhui"]), limites)
    rapport(entrees, hors, erreurs, detail)
    sys.exit(1 if hors or erreurs else 0)


if __name__ == "__main__":
    main()
