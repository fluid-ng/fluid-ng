#!/usr/bin/env python3
"""A minimal .deb for the essays, standard library only (no dpkg-deb on macOS):

    python3 -I outils/depot/essais/faux-deb.py <sortie.deb> <paquet> <version> [<contenu>] [--depends <champ>]

debian-binary, control.tar.gz (./control) and data.tar.gz (one file, opt/zimbra/essai/<paquet>), with fixed
dates: the same arguments give the same bytes.
"""

import argparse
import gzip
import io
import tarfile

EPOCH = 1794096000


def tar_gz(files):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as t:
        for name, data in files:
            info = tarfile.TarInfo(name)
            info.size, info.mtime, info.mode, info.uname, info.gname = len(data), EPOCH, 0o644, "root", "root"
            t.addfile(info, io.BytesIO(data))
    return gzip.compress(raw.getvalue(), 9, mtime=0)


def ar_member(name, data):
    head = "%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, EPOCH, 0, 0, "100644", len(data))
    return head.encode("ascii") + data + (b"\n" if len(data) % 2 else b"")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("sortie")
    ap.add_argument("paquet")
    ap.add_argument("version")
    ap.add_argument("contenu", nargs="?", default="essai")
    ap.add_argument("--depends")
    ap.add_argument("--architecture", default="amd64")
    a = ap.parse_args()
    control = "Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: essai <essai@localhost>\n" % (
        a.paquet, a.version, a.architecture)
    if a.depends:
        control += "Depends: %s\n" % a.depends
    control += "Description: paquet factice des essais\n"
    out = b"!<arch>\n" + ar_member("debian-binary", b"2.0\n")
    out += ar_member("control.tar.gz", tar_gz([("./control", control.encode())]))
    out += ar_member("data.tar.gz", tar_gz([("./opt/zimbra/essai/" + a.paquet, (a.contenu + "\n").encode())]))
    with open(a.sortie, "wb") as f:
        f.write(out)


if __name__ == "__main__":
    main()
