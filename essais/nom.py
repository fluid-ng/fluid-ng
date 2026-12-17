# SPDX-License-Identifier: AGPL-3.0-or-later
"""D4, the old name does not come back: no occurrence of "zcs-ng" outside the list.

Usage: python3 -I essais/nom.py [--racine REPO] [--liste FILE] [--aujourdhui YYYY-MM-DD] [--limite PATH]... [--detail]
       python3 -I essais/nom.py --essai

Walks the files git tracks in the repository (git ls-files) and looks for the name from before the renaming in all its
forms: zcs-ng, zcs_ng, zcsng, ZCSNG, ZCS_NG (case-insensitive). Every occurrence must be in the list; a line of the
list says where, for which pattern, why, and when the entry goes away.

List format (one entry per line, four fields separated by a tab; "#" starts a comment):

    path <TAB> pattern <TAB> reason <TAB> removal

- path: a path pattern of the repository (fnmatch: * also covers "/");
- pattern: a regular expression searched in the line ("." : any line of the file);
- reason: why the old name stays here;
- removal: a date YYYY-MM-DD, after which the entry becomes an error, "jamais" (the literal word, "never": a kept
  exception, § 1.7 of the transition plan), or an event that will set the date (e.g. "montée-de-zimbra"): it is
  said in the report, not judged.

The guard fails (code 1) for: an occurrence outside the list; an entry whose date has passed; an entry that covers no
occurrence (the list must not keep what is gone); a malformed line of the list. An occurrence is judged alone: it is covered only if it falls within the text that a
pattern finds in the line. File names, link targets and the bytes of files that are not UTF-8 text are read too
(line 0). With --limite (a path pattern, repeatable), the guard looks only at those paths and does not judge
unused entries: this is the form for a module's CI.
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
            erreurs.append(f"{chemin}:{n}: four fields separated by a tab expected")
            continue
        glob, motif, raison, retrait = (c.strip() for c in champs)
        try:
            re_motif = re.compile(motif)
        except re.error as e:
            erreurs.append(f"{chemin}:{n}: invalid pattern: {e}")
            continue
        limite = None
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", retrait):
            limite = date.fromisoformat(retrait)
        elif retrait != "jamais" and not re.fullmatch(r"[a-zà-ÿ][a-zà-ÿ0-9-]*", retrait):
            erreurs.append(f"{chemin}:{n}: removal '{retrait}': a date, 'jamais' or an event (lowercase, hyphens)")
            continue
        entrees.append({"n": n, "glob": glob, "motif": re_motif, "raison": raison, "retrait": retrait, "limite": limite, "vues": 0})
    return entrees, erreurs


def occurrences(racine):
    """(path, line number, text) of each line that carries the name: in the text, in the file name (line 0), in a
    link's target (line 0) and, for a file that is not UTF-8 text, in its bytes (line 0)."""
    fichiers = subprocess.run(["git", "ls-files", "-z"], cwd=racine, check=True, capture_output=True).stdout.split(b"\0")
    for brut in fichiers:
        if not brut:
            continue
        nom = brut.decode("utf-8", "replace")
        chemin = Path(racine) / nom
        if NOM.search(nom):
            yield nom, 0, f"(file name) {nom}"
        if chemin.is_symlink():
            cible = os.readlink(chemin)
            if NOM.search(cible):
                yield nom, 0, f"(link to) {cible}"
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
                yield nom, 0, "(bytes of a file that is not UTF-8 text)"
            continue
        for n, ligne in enumerate(texte.splitlines(), 1):
            if NOM.search(ligne):
                yield nom, n, ligne


def fusionner(spans):
    """Intervals that touch or overlap make one: the "." pattern covers the whole line, not one character."""
    out = []
    for d, f in sorted(spans):
        if out and d <= out[-1][1]:
            out[-1] = (out[-1][0], max(out[-1][1], f))
        else:
            out.append((d, f))
    return out


def juger(racine, liste, aujourdhui, limites=()):
    """Each occurrence is judged alone: it is covered only if it falls within the text that a pattern finds in the line
    (a pattern that covers the first occurrence of a line does not hide the second)."""
    entrees, erreurs = lire_liste(liste)
    # The list, when it is in the repository, is judged only by the entries that name it: its own lines quote the
    # patterns of the others, so an entry "essais/*" would find itself there and never be without occurrence.
    soi = os.path.relpath(os.path.realpath(liste), os.path.realpath(racine)).replace(os.sep, "/")
    hors = []
    for nom, n, ligne in occurrences(racine):
        if limites and not any(fnmatch.fnmatchcase(nom, g) for g in limites):
            continue
        # a line 0 (file name, link target, bytes) is judged as a whole: a pattern found in it covers it
        occ =[m.span() for m in NOM.finditer(ligne)] if n else [(0, len(ligne))]
        couvert = [False] * len(occ)
        for e in entrees:
            if not fnmatch.fnmatchcase(nom, e["glob"]) or (nom == soi and e["glob"] != soi):
                continue
            if n == 0:
                # a line 0 is judged as a whole: a pattern found in it covers it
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
            erreurs.append(f"{liste}:{e['n']}: entry expired on {e['retrait']} ({e['glob']}): {e['raison']}")
        # limited to paths, the guard does not see every occurrence: it does not judge unused entries
        if e["vues"] == 0 and not limites:
            erreurs.append(f"{liste}:{e['n']}: entry without occurrence ({e['glob']}): remove it from the list")
    return entrees, hors, erreurs


def rapport(entrees, hors, erreurs, detail):
    par_dossier = {}
    for nom, _, _ in hors:
        d = nom.split("/")[0] if "/" in nom else "."
        par_dossier[d] = par_dossier.get(d, 0) + 1
    evenements = sorted({e["retrait"] for e in entrees if e["limite"] is None and e["retrait"] != "jamais"})
    print(f"list: {len(entrees)} entries; outside the list: {len(hors)} occurrence(s)")
    for d, n in sorted(par_dossier.items(), key=lambda x: -x[1]):
        print(f"  outside the list: {n:5d}  {d}")
    if evenements:
        print("removals to date: " + ", ".join(evenements))
    if detail:
        for nom, n, ligne in hors:
            print(f"  {nom}:{n}: {ligne[:140]}")
    for e in erreurs:
        print("  ! " + e)
    print("RESULT: " + ("pass" if not hors and not erreurs else "fail"))


def essai():
    """Red then green, on a throwaway repository: each rule of the guard is played."""
    echec = 0

    def ko(m):
        nonlocal echec
        echec = 1
        print("FAIL", m)

    def ok(m):
        print("ok   ", m)

    with tempfile.TemporaryDirectory() as t:
        racine = Path(t) / "depot"
        racine.mkdir()
        sh = lambda *a: subprocess.run(a, cwd=racine, check=True, capture_output=True)  # noqa: E731
        sh("git", "init", "-q")
        (racine / "a.sh").write_text("echo zcs-ng-front\nnothing\n", encoding="utf-8")
        (racine / "b.md").write_text("ZCSNG_X=1\n", encoding="utf-8")
        (racine / "c.bin").write_bytes(b"\xff\xfezcs-ng\x00")
        sh("git", "add", "-A")
        liste = racine.parent / "liste.txt"
        aujourdhui = date(2026, 12, 6)

        def jouer(texte):
            liste.write_text(texte, encoding="utf-8")
            return juger(racine, liste, aujourdhui)

        _, hors, err = jouer("")
        (ok if len(hors) == 3 and not err else ko)(f"empty list: three occurrences outside the list, including the bytes of a file that is not text ({len(hors)})")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tredirect\tjamais\nb.md\tZCSNG_\treads the old name\tmontée-de-zimbra\nc.bin\t.\tbinary data\tjamais\n")
        (ok if not hors and not err else ko)(f"complete list: pass ({hors}, {err})")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tredirect\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if len(hors) == 1 and hors[0][0] == "b.md" else ko)("an unlisted occurrence is refused")
        _, hors, err = jouer("a.sh\tautre-chose\tredirect\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if len(hors) == 1 and hors[0][0] == "a.sh" else ko)("the pattern must cover the line: a path alone is not enough")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\t2026-12-05\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if not hors and any("expired" in e for e in err) else ko)("an expired entry is refused")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\t2026-12-06\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n")
        (ok if not hors and not err else ko)("on the removal day, the entry still holds")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tr\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\nd.txt\t.\tr\tjamais\n")
        (ok if not hors and any("without occurrence" in e for e in err) else ko)("an entry without occurrence is refused")
        _, hors, err = jouer("a.sh\tzcs-ng-front\tno-removal\n")
        (ok if any("four fields" in e for e in err) else ko)("a malformed line is refused")
        _, hors, err = jouer("a.sh\t(\tr\tjamais\n")
        (ok if any("invalid pattern" in e for e in err) else ko)("an invalid pattern is refused")
        _, hors, err = jouer("a.sh\t.\tr\ttomorrow-maybe?\n")
        (ok if any("removal" in e for e in err) else ko)("a removal that is neither a date, nor 'jamais', nor an event is refused")

        # each occurrence is judged alone: a pattern that covers the first occurrence of a line does not hide the second
        (racine / "e.sh").write_text("echo zcs-ng-front and ZCSNG_AUTRE\n", encoding="utf-8")
        sh("git", "add", "e.sh")
        base = "a.sh\tzcs-ng-front\tr\tjamais\nb.md\tZCSNG_\tr\tjamais\nc.bin\t.\tr\tjamais\n"
        _, hors, err = jouer(base + "e.sh\tzcs-ng-front\tr\tjamais\n")
        (ok if [h[0] for h in hors] == ["e.sh"] else ko)(f"red: the second occurrence of a line is not hidden by the first ({hors})")
        _, hors, err = jouer(base + "e.sh\tzcs-ng-front|ZCSNG_AUTRE\tr\tjamais\n")
        (ok if not hors and not err else ko)(f"green: a pattern that covers both occurrences is enough ({hors}, {err})")
        # a file's name, a link's target
        (racine / "zcs-ng-x.txt").write_text("nothing\n", encoding="utf-8")
        os.symlink("zcs-ng-front.sh", racine / "lien")
        sh("git", "add", "zcs-ng-x.txt", "lien")
        avec = base + "e.sh\tzcs-ng-front|ZCSNG_AUTRE\tr\tjamais\n"
        _, hors, err = jouer(avec)
        (ok if sorted(h[0] for h in hors) == ["lien", "zcs-ng-x.txt"] else ko)(f"a file's name and a link's target are read ({hors})")
        _, hors, err = jouer(avec + "zcs-ng-x.txt\t.\tr\tjamais\nlien\t.\tr\tjamais\n")
        (ok if not hors and not err else ko)(f"listed, they pass ({hors}, {err})")
        # limited to paths, the guard sees only those and does not judge unused entries
        liste.write_text("a.sh\tzcs-ng-front\tr\tjamais\n", encoding="utf-8")
        _, hors, err = juger(racine, liste, aujourdhui, ("a.sh",))
        (ok if not hors and not err else ko)(f"limited to one path: pass ({hors}, {err})")
        _, hors, err = juger(racine, liste, aujourdhui, ("e.sh",))
        (ok if [h[0] for h in hors] == ["e.sh"] else ko)("limited to one path: what is inside is judged")
        # the list in the repository: only the entries that name it judge it, so an entry "l/*" whose name is gone
        # from l/ does not find itself in the list's own lines
        (racine / "l").mkdir()
        dedans = racine / "l" / "liste.txt"
        dedans.write_text(avec + "zcs-ng-x.txt\t.\tr\tjamais\nlien\t.\tr\tjamais\nl/liste.txt\t(?i)zcs[-_]?ng\tr\tjamais\n"
                          "l/*\tzcs-ng-parti\tr\tjamais\n", encoding="utf-8")
        sh("git", "add", "l/liste.txt")
        _, hors, err = juger(racine, dedans, aujourdhui)
        (ok if not hors and [e for e in err if "without occurrence (l/*)" in e] == err and len(err) == 1 else ko)(
            f"the list judged by the entries that name it: an entry l/* without occurrence is refused ({hors}, {err})")
        (racine / "l" / "outil.sh").write_text("echo zcs-ng-parti\n", encoding="utf-8")
        sh("git", "add", "l/outil.sh")
        _, hors, err = juger(racine, dedans, aujourdhui)
        (ok if not hors and not err else ko)(f"with its occurrence back, the entry l/* holds ({hors}, {err})")
    print("TEST: " + ("FAIL" if echec else "pass"))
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
