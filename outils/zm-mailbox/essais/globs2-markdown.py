#!/usr/bin/env python3
"""Essai de la table globs2 : *.md, *.markdown et *.mkd donnent text/markdown.

Le serveur type un document par son nom avec MimeDetect.detect(nom)
(com.zimbra.common.mime.MimeDetect) : il lit /opt/zimbra/conf/globs2 puis sa
surcharge globs2.zimbra, et, parmi les lignes dont le motif colle au nom, retient
celle du plus fort poids. SaveDocument retype un document à chaque enregistrement
par ce chemin (setDocContentType).

globs2 range *.md en application/x-genesis-rom au poids 50 et n'a rien pour
*.markdown ni *.mkd. Le patch 0035 ajoute à globs2.zimbra, au poids 60 comme les
autres surcharges de ce fichier, *.md, *.markdown et *.mkd en text/markdown ;
ils l'emportent donc. *.gen reste application/x-genesis-rom.

Cet essai reproduit la résolution de MimeDetect (poids, littéral, longueur) SANS
Java, et vérifie sur la table livrée :

    text/markdown               <- x.md, x.markdown, x.mkd
    application/x-genesis-rom    <- x.gen   (garde-fou : ne doit pas changer)

  python3 -I globs2-markdown.py [<arbre zm-mailbox> | <dossier conf> | <globs2>]

Deux modes, comme les autres essais :
- ARBRE : on lui donne un arbre zm-mailbox ; il lit store-conf/conf/globs2 et
  store-conf/conf/globs2.zimbra. Usage du CI, sur l'arbre construit, avant d'en
  faire une GA.
- INSTALLÉ : sans argument (défaut /opt/zimbra/conf/globs2), un dossier de conf,
  ou un chemin de globs2 directement. Sur une VM ou sur une table extraite du
  paquet construit. Si `zmjava` (ou `java` avec le classpath) est là, l'essai
  croise en plus le résultat du vrai MimeDetect (-n, par nom seul).

Sort 0 si les quatre cas sont conformes (et, le cas échéant, si le vrai
MimeDetect dit la même chose), 1 sinon, en nommant le cas fautif.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys

# Les quatre cas : nom -> type attendu.
CASES = [
    ("x.md", "text/markdown"),
    ("x.markdown", "text/markdown"),
    ("x.mkd", "text/markdown"),
    ("x.gen", "application/x-genesis-rom"),  # garde-fou : doit rester genesis
]

ARBRE_GLOBS = "store-conf/conf/globs2"


def glob_to_regex(glob):
    """Traduit un motif shared-mime-info en regex, comme MimeDetect.Glob.

    * -> .*, ? -> ., [..] classe de caractères, le reste échappé. MimeDetect
    compile sans ^ mais teste avec matches() (chaîne entière) : on fait fullmatch.
    """
    out = []
    i = 0
    while i < len(glob):
        c = glob[i]
        if c == "*":
            out.append(".*")
        elif c == "?":
            out.append(".")
        elif c == "[":
            out.append("[")
            i += 1
            if i < len(glob) and glob[i] == "!":
                out.append("^")
                i += 1
            while i < len(glob) and glob[i] != "]":
                if glob[i] in r"+()^$.{}[|\&":
                    out.append("\\")
                out.append(glob[i])
                i += 1
            if i >= len(glob):
                raise ValueError("motif de glob invalide : %r" % glob)
            out.append("]")
        else:
            if c in r"+()^$.{}[]|\&":
                out.append("\\")
            out.append(c)
        i += 1
    return "".join(out)


class Glob:
    """Un motif, comme MimeDetect.Glob : poids, littéral, regex."""

    def __init__(self, regex, priority=50):
        self.priority = priority
        self.regex = regex
        self.literal = not any(ch in regex for ch in "?*[")
        self.pattern = re.compile(glob_to_regex(regex), re.IGNORECASE)

    def sort_key(self):
        # MimeDetect range par compareTo croissant et detect() rend le PREMIER
        # motif qui colle. compareTo : plus fort poids d'abord ; puis littéral
        # avant non-littéral ; puis motif le plus long ; puis ordre alphabétique.
        return (-self.priority, 0 if self.literal else 1, -len(self.regex), self.regex)


def load_globs(globs2_path):
    """Charge globs2 puis globs2.zimbra, comme parseGlobs (chaque fichier + .zimbra).

    Rend la liste (Glob, type) triée dans l'ordre de detect(). Deux lignes de même
    (poids, motif) sont la même clé : la dernière chargée l'emporte, comme le TreeMap.
    """
    table = {}  # (priority, regex) -> (Glob, type)   la dernière écrase
    order = []
    for path in (globs2_path, globs2_path + ".zimbra"):
        try:
            text = pathlib.Path(path).read_text(encoding="utf-8", errors="replace")
        except FileNotFoundError:
            continue
        order.append(path)
        for line in text.splitlines():
            if not line or line.startswith("#"):
                continue
            tokens = line.split(":")
            if len(tokens) == 2:  # type:motif, poids 50 par défaut
                g = Glob(tokens[1])
                table[(50, tokens[1])] = (g, tokens[0])
            elif len(tokens) == 3:  # poids:type:motif
                prio = int(tokens[0])
                g = Glob(tokens[2], prio)
                table[(prio, tokens[2])] = (g, tokens[1])
            # autre : ligne ignorée (MimeDetect journalise un avertissement)
    if not order:
        raise SystemExit("globs2 introuvable : %s(.zimbra)" % globs2_path)
    entries = sorted(table.values(), key=lambda gt: gt[0].sort_key())
    return entries, order


def detect(entries, name):
    """Premier motif qui colle, dans l'ordre de tri — comme MimeDetect.detect(name)."""
    for g, mime in entries:
        if g.pattern.fullmatch(name):
            return mime
    return None


def resolve(arg):
    """-> (chemin de globs2, nom du mode). Accepte un arbre, un dossier, ou un globs2."""
    p = pathlib.Path(arg).resolve()
    if (p / ARBRE_GLOBS).is_file():
        return str(p / ARBRE_GLOBS), "arbre"
    if p.is_file():
        return str(p), "installé"
    if p.is_dir():
        cand = p / "globs2"
        if cand.is_file():
            return str(cand), "installé"
    raise SystemExit("%s : ni arbre zm-mailbox (%s) ni globs2" % (p, ARBRE_GLOBS))


def mimedetect_cmd():
    """Commande pour lancer le vrai MimeDetect, ou None si Java n'est pas là."""
    zmjava = shutil.which("zmjava") or "/opt/zimbra/bin/zmjava"
    if os.path.exists(zmjava) and os.access(zmjava, os.X_OK):
        return [zmjava, "com.zimbra.common.mime.MimeDetect"]
    return None


def cross_check_java(globs2_path):
    """Croise avec le vrai MimeDetect (-n, par nom). Rend (ok, lignes) ou (None, raison)."""
    cmd = mimedetect_cmd()
    if cmd is None:
        return None, "zmjava absent (contrôle de table seul)"
    lines, ok = [], True
    for name, want in CASES:
        try:
            out = subprocess.run(
                cmd + ["-n", "-g", globs2_path, name],
                capture_output=True, text=True, timeout=120,
            )
        except Exception as e:  # noqa: BLE001
            return None, "zmjava a échoué : %s" % e
        got = out.stdout.strip().splitlines()[-1].strip() if out.stdout.strip() else ""
        good = got == want
        ok = ok and good
        lines.append("    MimeDetect %-12s -> %-24s %s" % (name, got or "(rien)", "OK" if good else "ÉCART, attendu %s" % want))
    return ok, lines


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "/opt/zimbra/conf/globs2"
    globs2_path, mode = resolve(arg)
    entries, loaded = load_globs(globs2_path)

    print("globs2 : %s (mode %s, %d fichiers chargés)" % (globs2_path, mode, len(loaded)))
    ok = True
    for name, want in CASES:
        got = detect(entries, name)
        good = got == want
        ok = ok and good
        print("    %-12s -> %-24s %s" % (name, got or "(rien)", "OK" if good else "ÉCART, attendu %s" % want))

    jok, jlines = cross_check_java(globs2_path)
    if jok is None:
        print("  (%s)" % jlines)
    else:
        print("  croisé avec le vrai MimeDetect :")
        for ln in jlines:
            print(ln)
        ok = ok and jok

    print("CONFORME" if ok else "ÉCART")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
