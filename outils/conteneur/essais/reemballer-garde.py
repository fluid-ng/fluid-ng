#!/usr/bin/env python3
"""Guard of reemballer.py: the installer packed into an archive must know the archive's own GA number.
Seen for real: the GA 152's archive (2445) carried an installer with `local newest=2444`, which refused its own archive at full-upgrade.
Cases: (1) the real installer of this tree accepts the archive of GA 2445 (the GA of this tree); (2) an archive one GA newer than the
installer is refused, nothing written; (3) the same GA is accepted; (4) the archive file's name does not matter.
Run: python3 -I outils/conteneur/essais/reemballer-garde.py   (small: a tiny archive, no Zimbra)"""
import io, os, re, subprocess, sys, tarfile, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
TOOL = ROOT / "outils" / "conteneur" / "reemballer.py"
fails = 0


def check(label, ok):
    global fails
    print(("ok    " if ok else "ÉCHEC ") + label)
    fails += not ok


def tiny(dirp, ga):
    top = f"zcs-10.1.21_GA_{ga}.UBUNTU22_64.20261221052414"
    p = dirp / f"{top}.tgz"
    with tarfile.open(p, "w:gz") as t:
        d = tarfile.TarInfo(top); d.type = tarfile.DIRTYPE; d.mode = 0o755; t.addfile(d)
        data = b"x\n"; f = tarfile.TarInfo(top + "/install.sh"); f.size = len(data); f.mode = 0o755; t.addfile(f, io.BytesIO(data))
    return p


FAKE_SCREENS = b"\x7fELF\x02\x01\x01" + bytes(9) + b"\x02\x00\x3e\x00 fake screens program\n"  # ELF64, x86-64


def run(src, name, out, root=None, screens=True):
    """The tree of this repository has installeur/ecrans/: it is repacked with a fake program (screens=True), as the GA 157's archive is."""
    env = dict(os.environ, SOURCE_DATE_EPOCH="1797830654")
    opt = []
    if screens is True and not root:
        (out.parent / "ecrans-faux").write_bytes(FAKE_SCREENS)
        opt = ["--ecrans", str(out.parent / "ecrans-faux")]
    elif screens not in (True, False, None):
        opt = ["--ecrans", str(screens)]
    cmd = [sys.executable, "-I", str(TOOL)] + opt + [str(src), name, str(out)] + ([str(root)] if root else [])
    return subprocess.run(cmd, capture_output=True, text=True, env=env)


GA_OF_THIS_TREE = 2445  # raised with each GA, with `newest` of the installer
real = int(re.search(r"^\s*local newest=([0-9]+)\s*$", (ROOT / "installeur" / "fluid-ng-installer").read_text(encoding="utf-8"), re.M).group(1))
with tempfile.TemporaryDirectory() as t:
    t = Path(t)
    # 1. the archive of the GA of this tree, with the real installer
    r = run(tiny(t, GA_OF_THIS_TREE), "fluid-ng-ga152-ubuntu22-amd64", t / "o1")
    check(f"the real installer (newest={real}) accepts the archive of GA {GA_OF_THIS_TREE}, the one of this tree", r.returncode == 0)
    # 2. an archive one GA newer than the installer
    r = run(tiny(t, real + 1), "fluid-ng-ga999-ubuntu22-amd64", t / "o2")
    check(f"an archive of GA {real + 1} is refused (installer up to {real}), nothing written",
          r.returncode != 0 and "raise `newest`" in (r.stderr + r.stdout) and not (t / "o2").exists())
    # 3. a fake tree whose installer knows an older GA: its own archive
    fake = t / "arbre"
    for rel in ("installeur/fluid-ng-installer", "installeur/fluid-ng-installer.fr", "installeur/fluid-ng.conf.example",
                "outils/mariadb/migration-11.4.sh", "outils/mariadb/mdb-commun.sh", "LICENSE"):
        (fake / rel).parent.mkdir(parents=True, exist_ok=True)
        src = (ROOT / rel).read_text(encoding="utf-8")
        if rel == "installeur/fluid-ng-installer":
            src = src.replace(f"local newest={real}", f"local newest={real - 1}")
        (fake / rel).write_text(src, encoding="utf-8")
    r = run(tiny(t, real), "fluid-ng-ga999-ubuntu22-amd64", t / "o3", fake)
    check(f"an installer written for {real - 1} is refused with the archive of GA {real} (the GA 152 defect)", r.returncode != 0 and "raise `newest`" in (r.stderr + r.stdout))
    # 4. the file's name does not matter, the archive's folder does: an archive file called src.tgz is read by its folder
    p = t / "src.tgz"; p.write_bytes(tiny(t, real).read_bytes())
    r = run(p, "fluid-ng-ga152-ubuntu22-amd64", t / "o4")
    check("the GA is read in the archive's folder, not in the file's name", r.returncode == 0)
    # 5. the top folder of an archive made by another account (uid 1000, mode 0775) comes out root:root 0755 with no names (c1 of the review of the layout)
    top5 = "zcs-10.1.21_GA_%d.UBUNTU22_64.20261221052414" % GA_OF_THIS_TREE
    p5 = t / "tete.tgz"
    with tarfile.open(p5, "w:gz") as tf:
        d = tarfile.TarInfo(top5); d.type = tarfile.DIRTYPE; d.mode = 0o775; d.uid = d.gid = 1000; d.uname = d.gname = "ubuntu"; tf.addfile(d)
        data = b"x\n"; f = tarfile.TarInfo(top5 + "/install.sh"); f.size = len(data); f.mode = 0o755; tf.addfile(f, io.BytesIO(data))
    r = run(p5, "fluid-ng-ga152-ubuntu22-amd64", t / "o5")
    ok5 = r.returncode == 0
    if ok5:
        with tarfile.open(t / "o5" / "fluid-ng-ga152-ubuntu22-amd64.tgz") as tf:
            h = tf.getmember("fluid-ng-ga152-ubuntu22-amd64")
            ok5 = (h.uid, h.gid, h.uname, h.gname, h.mode & 0o777) == (0, 0, "", "", 0o755)
    check("the top folder of an archive made by uid 1000 (mode 0775) comes out root:root 0755, with no names", ok5)
    # 6. every file at the top of installeur/ (the installer, its French texts, the example of settings...) is in the archive that this tool makes
    #    (a file added to installeur/ and not to the list of reemballer.py would leave the screens in French, or the example, out of the archive)
    top6 = [f.name for f in (ROOT / "installeur").iterdir() if f.is_file() and f.name != ".DS_Store"]
    with tarfile.open(t / "o1" / "fluid-ng-ga152-ubuntu22-amd64.tgz") as tf:
        have = {m.name.split("/", 1)[1] for m in tf if "/" in m.name}
    missing = sorted(n for n in top6 if n not in have)
    # 7-9. the screens program: refused without it, in the archive and the manifest with it, refused when the tree has none
    r7 = run(tiny(t, GA_OF_THIS_TREE), "fluid-ng-ga152-ubuntu22-amd64", t / "o7", screens=False)
    check("a tree with installeur/ecrans/ is not repacked without --ecrans, nothing written", r7.returncode != 0 and "--ecrans" in r7.stderr and not (t / "o7").exists())
    with tarfile.open(t / "o1" / "fluid-ng-ga152-ubuntu22-amd64.tgz") as tf:
        names8 = {m.name.split("/", 1)[1]: m for m in tf if "/" in m.name}
        man8 = tf.extractfile(tf.getmember("fluid-ng-ga152-ubuntu22-amd64/MANIFEST.sha256")).read().decode()
    import hashlib
    h8 = hashlib.sha256(FAKE_SCREENS).hexdigest()
    check("the screens program, THIRD_PARTY.md and LICENSES-TIERS.txt are in the archive (0755 for the program) and in MANIFEST.sha256",
          all(n in names8 for n in ("fluid-ng-installer-screens", "THIRD_PARTY.md", "LICENSES-TIERS.txt"))
          and names8["fluid-ng-installer-screens"].mode & 0o777 == 0o755 and f"{h8}  fluid-ng-installer-screens\n" in man8 and "  THIRD_PARTY.md\n" in man8 and "  LICENSES-TIERS.txt\n" in man8)
    (t / "pas-elf").write_bytes(b"#!/bin/sh\n")
    r9 = run(tiny(t, GA_OF_THIS_TREE), "fluid-ng-ga152-ubuntu22-amd64", t / "o9", screens=t / "pas-elf")
    check("a program that is not an ELF executable is refused", r9.returncode != 0 and "ELF" in r9.stderr)
    (t / "arm64").write_bytes(FAKE_SCREENS[:18] + b"\xb7\x00" + FAKE_SCREENS[20:])
    r9b = run(tiny(t, GA_OF_THIS_TREE), "fluid-ng-ga152-ubuntu22-amd64", t / "o9b", screens=t / "arm64")
    check("an ELF program for arm64 is refused", r9b.returncode != 0 and "x86-64" in r9b.stderr)
    r10 = run(tiny(t, real), "fluid-ng-ga999-ubuntu22-amd64", t / "o10", fake, screens=t / "ecrans-faux")
    check("--ecrans with a tree that has no installeur/ecrans/ is refused", r10.returncode != 0 and "no installeur/ecrans" in r10.stderr)
    check("every file at the top of installeur/ is in the archive (" + ", ".join(sorted(top6)) + ")", not missing and "fluid-ng-installer.fr" in have)
    if missing:
        print("      missing from the archive:", " ".join(missing))
print("fails:", fails)
sys.exit(1 if fails else 0)
