# SPDX-License-Identifier: AGPL-3.0-or-later
"""Repacks a Zimbra archive with the installer at its top (GA 150a on, the GA of the name: fluid-ng-ga<n>-ubuntu<22|24>-amd64).

Usage: python3 -I outils/conteneur/reemballer.py <archive zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz> <name> <output directory> [<tree>]
       <tree> is the tree the installer, the example of settings and the MariaDB migration are taken from: the public one (default: this one).
       <name> is fluid-ng-ga<n>-ubuntu<22|24>-amd64 (for example fluid-ng-ga152-ubuntu22-amd64): the archive's folder and the file <name>.tgz; any other name is refused.

The folder is the archive's own content (install.sh, packages/, util/…), unchanged, renamed to <name>, with at its top:
  fluid-ng-installer        the installer (installeur/fluid-ng-installer), 0755
  fluid-ng-installer.fr   the French texts of the installer's screens (read as data, checked against MANIFEST.sha256)
  fluid-ng.conf.example   the example of settings
  FLUID-NG-README.txt     the first commands (the archive has a README.txt of its own)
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
README = """Fluid-NG, GA {ga}: Zimbra 10.1.21 with its installer.

You are in the extracted archive. Everything is done as root, on one server.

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
    if len(sys.argv) not in (4, 5):
        raise SystemExit(__doc__)
    src, name, out = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3])
    root = Path(sys.argv[4]).resolve() if len(sys.argv) == 5 else ROOT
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
            else:
                m.name = name + "/" + parts[1]
            if m.islnk():
                m.linkname = name + "/" + m.linkname.split("/", 1)[1]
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
            ("FLUID-NG-README.txt", README.format(ga=ga).encode(), 0o644),
            ("FLUID_NG_ARCHIVE", (src.name + "\n").encode(), 0o644),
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
