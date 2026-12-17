#!/usr/bin/env python3
"""Test of the globs2 table: *.md, *.markdown and *.mkd give text/markdown.

The server types a document by its name with MimeDetect.detect(name)
(com.zimbra.common.mime.MimeDetect): it reads /opt/zimbra/conf/globs2 then its
globs2.zimbra override, and, among the lines whose pattern matches the name, keeps
the one with the highest weight. SaveDocument retypes a document on each save
through this path (setDocContentType).

globs2 files *.md under application/x-genesis-rom at weight 50 and has nothing for
*.markdown or *.mkd. Patch 0035 adds to globs2.zimbra, at weight 60 like the
other overrides of that file, *.md, *.markdown and *.mkd as text/markdown;
so they win. *.gen stays application/x-genesis-rom.

This test reproduces MimeDetect's resolution (weight, literal, length) WITHOUT
Java, and checks on the shipped table:

    text/markdown               <- x.md, x.markdown, x.mkd
    application/x-genesis-rom    <- x.gen   (safeguard: must not change)

  python3 -I globs2-markdown.py [<zm-mailbox tree> | <conf directory> | <globs2>]

Two modes, like the other tests:
- TREE: it is given a zm-mailbox tree; it reads store-conf/conf/globs2 and
  store-conf/conf/globs2.zimbra. Used by the CI, on the built tree, before making
  a GA of it.
- INSTALLED: no argument (default /opt/zimbra/conf/globs2), a conf directory,
  or a globs2 path directly. On a VM or on a table extracted from the
  built package. If `zmjava` (or `java` with the classpath) is there, the test
  also cross-checks the result of the real MimeDetect (-n, by name only).

Exits 0 if the four cases pass (and, where applicable, if the real
MimeDetect says the same), 1 otherwise, naming the failing case.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys

# The four cases: name -> expected type.
CASES = [
    ("x.md", "text/markdown"),
    ("x.markdown", "text/markdown"),
    ("x.mkd", "text/markdown"),
    ("x.gen", "application/x-genesis-rom"),  # safeguard: must stay genesis
]

ARBRE_GLOBS = "store-conf/conf/globs2"


def glob_to_regex(glob):
    """Translates a shared-mime-info pattern into a regex, like MimeDetect.Glob.

    * -> .*, ? -> ., [..] character class, the rest escaped. MimeDetect
    compiles without ^ but tests with matches() (whole string): we use fullmatch.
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
                raise ValueError("invalid glob pattern: %r" % glob)
            out.append("]")
        else:
            if c in r"+()^$.{}[]|\&":
                out.append("\\")
            out.append(c)
        i += 1
    return "".join(out)


class Glob:
    """A pattern, like MimeDetect.Glob: weight, literal, regex."""

    def __init__(self, regex, priority=50):
        self.priority = priority
        self.regex = regex
        self.literal = not any(ch in regex for ch in "?*[")
        self.pattern = re.compile(glob_to_regex(regex), re.IGNORECASE)

    def sort_key(self):
        # MimeDetect sorts by ascending compareTo and detect() returns the FIRST
        # pattern that matches. compareTo: highest weight first; then literal
        # before non-literal; then longest pattern; then alphabetical order.
        return (-self.priority, 0 if self.literal else 1, -len(self.regex), self.regex)


def load_globs(globs2_path):
    """Loads globs2 then globs2.zimbra, like parseGlobs (each file + .zimbra).

    Returns the (Glob, type) list sorted in detect() order. Two lines with the same
    (weight, pattern) are the same key: the last one loaded wins, like the TreeMap.
    """
    table = {}  # (priority, regex) -> (Glob, type)   the last one overwrites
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
            if len(tokens) == 2:  # type:pattern, weight 50 by default
                g = Glob(tokens[1])
                table[(50, tokens[1])] = (g, tokens[0])
            elif len(tokens) == 3:  # weight:type:pattern
                prio = int(tokens[0])
                g = Glob(tokens[2], prio)
                table[(prio, tokens[2])] = (g, tokens[1])
            # other: line ignored (MimeDetect logs a warning)
    if not order:
        raise SystemExit("globs2 not found: %s(.zimbra)" % globs2_path)
    entries = sorted(table.values(), key=lambda gt: gt[0].sort_key())
    return entries, order


def detect(entries, name):
    """First pattern that matches, in sort order, like MimeDetect.detect(name)."""
    for g, mime in entries:
        if g.pattern.fullmatch(name):
            return mime
    return None


def resolve(arg):
    """-> (globs2 path, mode name). Accepts a tree, a directory, or a globs2."""
    p = pathlib.Path(arg).resolve()
    if (p / ARBRE_GLOBS).is_file():
        return str(p / ARBRE_GLOBS), "tree"
    if p.is_file():
        return str(p), "installed"
    if p.is_dir():
        cand = p / "globs2"
        if cand.is_file():
            return str(cand), "installed"
    raise SystemExit("%s: neither a zm-mailbox tree (%s) nor a globs2" % (p, ARBRE_GLOBS))


def mimedetect_cmd():
    """Command to run the real MimeDetect, or None if Java is not there."""
    zmjava = shutil.which("zmjava") or "/opt/zimbra/bin/zmjava"
    if os.path.exists(zmjava) and os.access(zmjava, os.X_OK):
        return [zmjava, "com.zimbra.common.mime.MimeDetect"]
    return None


def cross_check_java(globs2_path):
    """Cross-checks with the real MimeDetect (-n, by name). Returns (ok, lines) or (None, reason)."""
    cmd = mimedetect_cmd()
    if cmd is None:
        return None, "zmjava missing (table check only)"
    lines, ok = [], True
    for name, want in CASES:
        try:
            out = subprocess.run(
                cmd + ["-n", "-g", globs2_path, name],
                capture_output=True, text=True, timeout=120,
            )
        except Exception as e:  # noqa: BLE001
            return None, "zmjava failed: %s" % e
        got = out.stdout.strip().splitlines()[-1].strip() if out.stdout.strip() else ""
        good = got == want
        ok = ok and good
        lines.append("    MimeDetect %-12s -> %-24s %s" % (name, got or "(none)", "OK" if good else "DIFF, expected %s" % want))
    return ok, lines


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "/opt/zimbra/conf/globs2"
    globs2_path, mode = resolve(arg)
    entries, loaded = load_globs(globs2_path)

    print("globs2: %s (mode %s, %d files loaded)" % (globs2_path, mode, len(loaded)))
    ok = True
    for name, want in CASES:
        got = detect(entries, name)
        good = got == want
        ok = ok and good
        print("    %-12s -> %-24s %s" % (name, got or "(none)", "OK" if good else "DIFF, expected %s" % want))

    jok, jlines = cross_check_java(globs2_path)
    if jok is None:
        print("  (%s)" % jlines)
    else:
        print("  cross-checked with the real MimeDetect:")
        for ln in jlines:
            print(ln)
        ok = ok and jok

    print("PASS" if ok else "DIFF")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
