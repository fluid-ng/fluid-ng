#!/usr/bin/env python3
"""The narrow exception of assembler.py to the +zcsng<n> rule (GA 152): a package keeps the n of an earlier build only if
its name, version, architecture and sha256 are those of an entry already in the pool of a --publie repository.

    python3 -I outils/depot/essais/assembler-ancien-n.py       one line per case, then "ancien-n: N ok, M FAIL"; code 0 only without FAIL

Three cases of the decision, and the control that a package of this build's n needs nothing. Fake packages made by
faux-deb.py (standard library), the real assembler.py run as a program; the n of the build is read from
sources/revision-zcsng and the old one is n - 1 (the test skips itself if n is 1: there is no older n).
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import assembler  # noqa: E402

ASSEMBLER = os.path.join(HERE, "..", "assembler.py")
FAUX = os.path.join(HERE, "faux-deb.py")
nb = ko = 0


def verdict(label, ok, detail=""):
    global nb, ko
    nb += 1
    if not ok:
        ko += 1
    print(("ok    " if ok else "FAIL  ") + label)
    if not ok and detail:
        print("        " + detail.replace("\n", "\n        ")[-1500:])


def faux(directory, name, version, content):
    os.makedirs(directory, exist_ok=True)
    out = os.path.join(directory, "%s_%s_amd64.deb" % (name, version))
    subprocess.run([sys.executable, "-I", FAUX, out, name, version, content], check=True)
    return out


def published(root, deb):
    """Put a .deb in the pool of a fake published repository, where depot.py publier lays it."""
    name = os.path.basename(deb).split("_")[0]
    d = os.path.join(root, "pool", "jammy", name[0], name)
    os.makedirs(d, exist_ok=True)
    shutil.copy(deb, d)


def run(out, pool, publie):
    r = subprocess.run([sys.executable, "-I", ASSEMBLER, out, "jammy", "--pool", pool, "--publie", publie],
                       capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def main():
    n = assembler.our_revision()
    if n < 2:
        print("skipped: sources/revision-zcsng is %d, there is no older n" % n)
        return 0
    old = "1.0-1zimbra8.8b1.22.04+zcsng%d" % (n - 1)
    now = "1.0-1zimbra8.8b1.22.04+zcsng%d" % n
    T = tempfile.mkdtemp(prefix="ancien-n.")
    try:
        # 1. same bytes at the old n, already published: accepted, said, listed.
        pool1 = os.path.join(T, "pool1")
        d1 = faux(pool1, "zimbra-tiers", old, "tiers")
        pub1 = os.path.join(T, "pub1")
        published(pub1, d1)
        rc, out = run(os.path.join(T, "out1"), pool1, pub1)
        listed = []
        if os.path.exists(os.path.join(T, "out1", "assemblage.json")):
            listed = [e["paquet"] for e in json.load(open(os.path.join(T, "out1", "assemblage.json"))).get("garde_son_n", [])]
        verdict("same bytes at the old n, published: accepted (code 0), said, listed in garde_son_n",
                rc == 0 and "keeps its +zcsng<n>" in out and listed == ["zimbra-tiers"]
                and os.path.exists(os.path.join(T, "out1", "zimbra-tiers_%s_amd64.deb" % old)), "%s\n%s" % (rc, out))
        # 2. other bytes at the old n, the old bytes published: refused.
        pool2 = os.path.join(T, "pool2")
        faux(pool2, "zimbra-tiers", old, "autre contenu")
        rc, out = run(os.path.join(T, "out2"), pool2, pub1)
        verdict("other bytes at the old n (the published ones differ): refused, code 1, the package not in the output",
                rc == 1 and "without the +zcsng%d of this build" % n in out
                and not os.path.exists(os.path.join(T, "out2", "zimbra-tiers_%s_amd64.deb" % old)),
                "%s\n%s" % (rc, out))
        # 3. the old n absent from the published repository: refused.
        pool3 = os.path.join(T, "pool3")
        faux(pool3, "zimbra-tiers", old, "tiers")
        pub3 = os.path.join(T, "pub3")
        os.makedirs(os.path.join(pub3, "pool", "jammy"))
        rc, out = run(os.path.join(T, "out3"), pool3, pub3)
        verdict("the old n not in the published repository: refused, code 1",
                rc == 1 and "without the +zcsng%d of this build" % n in out, "%s\n%s" % (rc, out))
        # 5. the exception is narrow: not a package of paquets/ without its -zcsng<m>/-fluidng<m>, not a version without +zcsng<m>,
        #    not an m above n, even when the very same bytes are published.
        for label, name, version, via in (
                ("a package of paquets/ without -zcsng<m> or -fluidng<m>, its bytes published", "fluid-ng-essai-m", "1.0-1", "--paquet"),
                ("a version without +zcsng<m>, its bytes published", "zimbra-sans", "1.0-1zimbra8.8b1.22.04", "--pool"),
                ("a +zcsng<m> with m above n, its bytes published", "zimbra-futur", "1.0-1zimbra8.8b1.22.04+zcsng%d" % (n + 1), "--pool")):
            d = os.path.join(T, "pool5-" + name)
            deb = faux(d, name, version, "x")
            pub = os.path.join(T, "pub5-" + name)
            published(pub, deb)
            r = subprocess.run([sys.executable, "-I", ASSEMBLER, os.path.join(T, "out5-" + name), "jammy", via, d, "--publie", pub],
                               capture_output=True, text=True)
            verdict(label + ": refused, code 1", r.returncode == 1 and "REFUSED" in r.stdout
                    and not os.path.exists(os.path.join(T, "out5-" + name, os.path.basename(deb))), "%s\n%s%s" % (r.returncode, r.stdout, r.stderr))
        # 4. the n of this build needs no publication.
        pool4 = os.path.join(T, "pool4")
        faux(pool4, "zimbra-tiers", now, "neuf")
        rc, out = run(os.path.join(T, "out4"), pool4, pub3)
        verdict("a package of this build's n: accepted without being published (code 0)", rc == 0, "%s\n%s" % (rc, out))
    finally:
        shutil.rmtree(T, ignore_errors=True)
    print("ancien-n: %d ok, %d FAIL" % (nb - ko, ko))
    return 1 if ko else 0


if __name__ == "__main__":
    sys.exit(main())
