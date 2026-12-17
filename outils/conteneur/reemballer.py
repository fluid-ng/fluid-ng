# SPDX-License-Identifier: AGPL-3.0-or-later
"""Repacks a Zimbra archive with the installer at its top (GA 150a).

Usage: python3 -I outils/conteneur/reemballer.py <archive zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz> <name> <output directory>
       <name> is fluid-ng-ga150a-ubuntu<22|24>-amd64: the archive's folder and the file <name>.tgz.

The folder is the archive's own content (install.sh, packages/, util/…), unchanged, renamed to <name>, with at its top:
  zcs-ng-installer        the installer (installeur/zcs-ng-installer), 0755
  fluid-ng.conf.example   the example of settings
  FLUID-NG-README.txt     the first commands (the archive has a README.txt of its own)
  FLUID_NG_ARCHIVE        the name of the archive it was made from (its GA number is read there)
  MANIFEST.sha256         the SHA-256 of every other file of the folder, in the order of the tar: the installer checks it
Same inputs, same bytes: members in the archive's order then ours in a fixed order, owners 0:0, dates of the archive's
members kept and SOURCE_DATE_EPOCH (mandatory) for ours, gzip without name nor date.
"""
import gzip
import hashlib
import io
import os
import sys
import tarfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
README = """Fluid-NG, GA 150a: Zimbra 10.1.21 with its installer.

You are in the extracted archive. Everything is done as root, on one server.

  cp fluid-ng.conf.example /root/zcs-ng.conf      # then fill it in: HOSTNAME, DOMAIN, FIREWALL
  ./zcs-ng-installer check   /root/zcs-ng.conf    # changes nothing
  ./zcs-ng-installer install /root/zcs-ng.conf    # 25 to 30 minutes

The installer reads this folder: there is no archive to name and no sum to give. Keep the folder where apt can read it
(under /var/tmp or /opt, not under /root). The reference: docs/installeur.md of https://github.com/fluid-ng/fluid-ng.
"""


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    src, name, out = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3])
    if "SOURCE_DATE_EPOCH" not in os.environ:
        raise SystemExit("SOURCE_DATE_EPOCH is mandatory (the date of the files we add)")
    sde = int(os.environ["SOURCE_DATE_EPOCH"])
    out.mkdir(parents=True, exist_ok=True)
    manifest = []
    buf = io.BytesIO()
    with tarfile.open(src, "r:gz") as old, tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as new:
        top = None
        for m in old:
            parts = m.name.split("/", 1)
            if top is None:
                top = parts[0]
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
            if m.isfile():
                data = old.extractfile(m).read()
                manifest.append((hashlib.sha256(data).hexdigest(), m.name[len(name) + 1:]))
                new.addfile(m, io.BytesIO(data))
            else:
                new.addfile(m)
        if top is None:
            raise SystemExit("empty archive")
        added = [
            ("zcs-ng-installer", (ROOT / "installeur" / "zcs-ng-installer").read_bytes(), 0o755),
            ("fluid-ng.conf.example", (ROOT / "installeur" / "fluid-ng.conf.example").read_bytes(), 0o644),
            ("FLUID-NG-README.txt", README.encode(), 0o644),
            ("FLUID_NG_ARCHIVE", (src.name + "\n").encode(), 0o644),
        ]
        taken = {rel for _, rel in manifest}
        for rel, data, mode in added:
            if rel in taken:
                raise SystemExit(f"{rel}: already in the archive, not replaced")
            info = tarfile.TarInfo(f"{name}/{rel}")
            info.size, info.mode, info.mtime = len(data), mode, sde
            new.addfile(info, io.BytesIO(data))
            manifest.append((hashlib.sha256(data).hexdigest(), rel))
        text = "".join(f"{h}  {rel}\n" for h, rel in manifest).encode()
        info = tarfile.TarInfo(f"{name}/MANIFEST.sha256")
        info.size, info.mode, info.mtime = len(text), 0o644, sde
        new.addfile(info, io.BytesIO(text))
    target = out / (name + ".tgz")
    with open(target, "wb") as f, gzip.GzipFile(filename="", mode="wb", fileobj=f, compresslevel=9, mtime=0) as z:
        z.write(buf.getvalue())
    print(f"{target} {hashlib.sha256(target.read_bytes()).hexdigest()} {len(manifest)} files in the manifest")


if __name__ == "__main__":
    main()
