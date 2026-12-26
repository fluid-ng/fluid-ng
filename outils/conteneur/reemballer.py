# SPDX-License-Identifier: AGPL-3.0-or-later
"""Repacks a Zimbra archive with the installer at its top (GA 150a on, the GA of the name: fluid-ng-ga<n>-ubuntu<22|24>-amd64).

Usage: python3 -I outils/conteneur/reemballer.py [--ecrans <binary>] <archive zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz> <name> <output directory> [<tree>]
       --ecrans <binary> is the screens program built from installeur/ecrans/ (see its build line in THIRD_PARTY.md): it goes next to the installer as
       fluid-ng-installer-screens (0755) with THIRD_PARTY.md and LICENSES-TIERS.txt, all three in MANIFEST.sha256. A tree that has installeur/ecrans/
       is not repacked without it, and a tree that has not is not repacked with it (nothing is left out, nothing is added by chance).
       <tree> is the tree the installer, the example of settings and the MariaDB migration are taken from: the public one (default: this one).
       <name> is fluid-ng-ga<n>-ubuntu<22|24>-amd64 (for example fluid-ng-ga152-ubuntu22-amd64): the archive's folder and the file <name>.tgz; any other name is refused.

The folder <name> holds ours at its top, and the archive's own content (install.sh, packages/, util/, bin/, README.txt…),
unchanged, in <name>/zimbra/ (the public archive of the GA 157 on; the archives of before kept it at the top, and the installer reads both):
  fluid-ng-installer        the installer (installeur/fluid-ng-installer), 0755
  fluid-ng-installer-screens  the screens program (--ecrans), 0755, with THIRD_PARTY.md and LICENSES-TIERS.txt (the third-party licences, kept with the binary)
  fluid-ng-installer.fr   the French texts of the installer's screens (read as data, checked against MANIFEST.sha256)
  fluid-ng.conf.example   the example of settings
  README.txt              the first commands (Zimbra's own README.txt is in zimbra/)
  LICENSE                 the licence of the tree the installer is taken from
  install.sh              says to use fluid-ng-installer and stops (1): Zimbra's own install.sh is in zimbra/, run by the installer
  zimbra/                 the archive, unchanged
  outils/mariadb/         migration-11.4.sh and mdb-commun.sh, which full-upgrade runs (beside the installer, as in the tree)
  FLUID_NG_ARCHIVE        the name of the archive it was made from (its GA number is read there)
  MANIFEST.sha256         the SHA-256 of every other file of the folder, in the order of the tar: the installer checks it
Same inputs, same bytes: members in the archive's order then ours in a fixed order, owners 0:0, no write bit for the group nor
the others (the installer, run as root, refuses a folder that someone else could change), dates of the archive's
members kept and SOURCE_DATE_EPOCH (mandatory) for ours, gzip without name nor date.
"""
import gzip
import hashlib
import io
import os
import re
import sys
import tarfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
STUB = """#!/bin/sh
echo "Do not run install.sh by hand: use ./fluid-ng-installer (the first commands are in README.txt)." >&2
echo "Zimbra's own install.sh is in zimbra/: the installer runs it, with the checks that go before and after." >&2
exit 1
"""
README = """Fluid-NG, GA {ga}: Zimbra 10.1.21 with its installer.

You are in the extracted archive. Everything is done as root, on one server. Zimbra's own files (install.sh, packages/,
util/, its README) are in zimbra/: the installer runs them, do not run install.sh by hand.

  ./fluid-ng-installer                              # the questions on screens, in a terminal of 80 x 24 or more, then the installation
  ./fluid-ng-installer init                         # or three questions: the server's name, the mail domain, the firewall
  ./fluid-ng-installer check                        # changes nothing
  ./fluid-ng-installer install                      # 25 to 30 minutes

The installer reads this folder: there is no archive to name and no sum to give. Keep the folder where apt can read it
(under /opt, not under /root nor /var/tmp). The reference is docs/installeur.md of the Fluid-NG documentation.
"""


def check_ga(top, root):
    """The installer put at the top must know this archive's GA (its archive_newer_than_installer refuses a newer one, at the
    terminal of full-upgrade): the number is read in the archive's top folder, the installer's in its function."""
    m_num = re.search(r"_GA_([0-9]+)\.", top)
    m_new = re.search(r"^\s*local newest=([0-9]+)\s*$", (root / "installeur" / "fluid-ng-installer").read_text(encoding="utf-8"), re.M)
    if not m_num or not m_new:
        raise SystemExit(f"{top}: cannot read the archive's GA number in its folder name, or `local newest=` in the installer: not repacked")
    if int(m_num.group(1)) > int(m_new.group(1)):
        raise SystemExit(f"{top}: archive of GA {m_num.group(1)}, installer that knows archives up to GA {m_new.group(1)} only: raise `newest` in "
                         "archive_newer_than_installer first (it would refuse its own archive at full-upgrade)")


def main():
    argv = sys.argv[1:]
    screens = None
    if argv[:1] == ["--ecrans"]:
        if len(argv) < 2:
            raise SystemExit(__doc__)
        screens, argv = Path(argv[1]), argv[2:]
    if len(argv) not in (3, 4):
        raise SystemExit(__doc__)
    src, name, out = Path(argv[0]), argv[1], Path(argv[2])
    root = Path(argv[3]).resolve() if len(argv) == 4 else ROOT
    has_screens = (root / "installeur" / "ecrans" / "THIRD_PARTY.md").is_file()
    if has_screens and screens is None:
        raise SystemExit("the tree has installeur/ecrans/: give the built program with --ecrans <binary> (the archive would go out without its screens)")
    if screens is not None and not has_screens:
        raise SystemExit("--ecrans given but the tree has no installeur/ecrans/: not repacked")
    if screens is not None:
        head = screens.read_bytes()[:20]
        # ELF magic, 64-bit class (byte 4), x86-64 machine (bytes 18-19 = 0x3E 0x00): an arm64 or a 32-bit program does not go in
        if len(head) < 20 or head[:4] != b"\x7fELF" or head[4] != 2 or head[18:20] != b"\x3e\x00":
            raise SystemExit(f"{screens}: not an ELF 64-bit x86-64 executable: not repacked")
    if "SOURCE_DATE_EPOCH" not in os.environ:
        raise SystemExit("SOURCE_DATE_EPOCH is mandatory (the date of the files we add)")
    sde = int(os.environ["SOURCE_DATE_EPOCH"])
    m_ga = re.fullmatch(r"fluid-ng-ga([0-9]+[a-z]?)-ubuntu(22|24)-amd64", name)
    if not m_ga:
        raise SystemExit(f"{name}: the name must be fluid-ng-ga<n>-ubuntu<22|24>-amd64 (the README names the GA from it)")
    ga = m_ga.group(1)
    manifest = []
    buf = io.BytesIO()
    with tarfile.open(src, "r:gz") as old, tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as new:
        top = None
        for m in old:
            parts = m.name.split("/", 1)
            if top is None:
                top = parts[0]
                check_ga(top, root)
            if parts[0] != top:
                raise SystemExit(f"{m.name}: two top folders in the archive")
            if m.name == top and m.isdir():
                m.name = name
                # The top folder like the rest: root, no names, no write for the group nor the others (an archive made by another
                # account would give a folder that the installer, run as root, refuses).
                m.uid = m.gid = 0
                m.uname = m.gname = ""
                m.mode &= ~0o022
                new.addfile(m)
                z = tarfile.TarInfo(name + "/zimbra")  # Zimbra's files go in here, right after the top
                z.type, z.mode, z.mtime = tarfile.DIRTYPE, 0o755, m.mtime
                new.addfile(z)
                continue
            m.name = name + "/zimbra/" + parts[1]
            if m.islnk():
                m.linkname = name + "/zimbra/" + m.linkname.split("/", 1)[1]
            m.uid = m.gid = 0
            m.uname = m.gname = ""
            m.mode &= ~0o022  # no write for the group nor the others: the installer refuses such a folder (run as root)
            if m.isfile():
                data = old.extractfile(m).read()
                manifest.append((hashlib.sha256(data).hexdigest(), m.name[len(name) + 1:]))
                new.addfile(m, io.BytesIO(data))
            else:
                new.addfile(m)
        if top is None:
            raise SystemExit("empty archive")
        added = [
            ("fluid-ng-installer", (root / "installeur" / "fluid-ng-installer").read_bytes(), 0o755),
            ("fluid-ng-installer.fr", (root / "installeur" / "fluid-ng-installer.fr").read_bytes(), 0o644),
            ("fluid-ng.conf.example", (root / "installeur" / "fluid-ng.conf.example").read_bytes(), 0o644),
            ("outils/mariadb/migration-11.4.sh", (root / "outils" / "mariadb" / "migration-11.4.sh").read_bytes(), 0o755),
            ("outils/mariadb/mdb-commun.sh", (root / "outils" / "mariadb" / "mdb-commun.sh").read_bytes(), 0o644),
            ("README.txt", README.format(ga=ga).encode(), 0o644),
            ("LICENSE", (root / "LICENSE").read_bytes(), 0o644),
            ("install.sh", STUB.encode(), 0o755),
            ("FLUID_NG_ARCHIVE", (src.name + "\n").encode(), 0o644),
        ]
        if screens is not None:
            added[2:2] = [
                ("fluid-ng-installer-screens", screens.read_bytes(), 0o755),
                ("THIRD_PARTY.md", (root / "installeur" / "ecrans" / "THIRD_PARTY.md").read_bytes(), 0o644),
                ("LICENSES-TIERS.txt", (root / "installeur" / "ecrans" / "LICENSES-TIERS.txt").read_bytes(), 0o644),
            ]
        taken = {rel for _, rel in manifest}
        made = set()
        for rel, data, mode in added:
            if rel in taken:
                raise SystemExit(f"{rel}: already in the archive, not replaced")
            parent = ""
            for part in rel.split("/")[:-1]:  # the directories above, explicit and 0755 (an implicit one would take the umask)
                parent = parent + "/" + part if parent else part
                if parent not in made:
                    made.add(parent)
                    d = tarfile.TarInfo(f"{name}/{parent}")
                    d.type, d.mode, d.mtime = tarfile.DIRTYPE, 0o755, sde
                    new.addfile(d)
            info = tarfile.TarInfo(f"{name}/{rel}")
            info.size, info.mode, info.mtime = len(data), mode, sde
            new.addfile(info, io.BytesIO(data))
            manifest.append((hashlib.sha256(data).hexdigest(), rel))
        text = "".join(f"{h}  {rel}\n" for h, rel in manifest).encode()
        info = tarfile.TarInfo(f"{name}/MANIFEST.sha256")
        info.size, info.mode, info.mtime = len(text), 0o644, sde
        new.addfile(info, io.BytesIO(text))
    out.mkdir(parents=True, exist_ok=True)
    target = out / (name + ".tgz")
    with open(target, "wb") as f, gzip.GzipFile(filename="", mode="wb", fileobj=f, compresslevel=9, mtime=0) as z:
        z.write(buf.getvalue())
    print(f"{target} {hashlib.sha256(target.read_bytes()).hexdigest()} {len(manifest)} files in the manifest")


if __name__ == "__main__":
    main()
