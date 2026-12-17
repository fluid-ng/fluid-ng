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


def run(src, name, out, root=None):
    env = dict(os.environ, SOURCE_DATE_EPOCH="1797830654")
    cmd = [sys.executable, "-I", str(TOOL), str(src), name, str(out)] + ([str(root)] if root else [])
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
                "outils/mariadb/migration-11.4.sh", "outils/mariadb/mdb-commun.sh"):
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
print("fails:", fails)
sys.exit(1 if fails else 0)
