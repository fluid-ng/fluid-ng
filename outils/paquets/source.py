#!/usr/bin/env python3
"""Fetch the upstream tarball of a third-party package from a signed apt source index, for an offline build.

    python3 outils/paquets/source.py <dépôt apt> <suite> <paquet source> <version> <fichier de sortie>
    python3 outils/paquets/source.py --deb <dépôt apt> <suite> <paquet binaire> <version complète> <fichier de sortie>

    python3 outils/paquets/source.py file:///srv/zcs-ng/miroir/apt/1010/ jammy zimbra-altermime 0.3.20100505 \\
        build/src/altermime-0.3.20100505.tar.gz

The chain of trust is the mirror's: InRelease signed by the pinned key, Sources by the InRelease, the
.orig.tar.* by Sources. A recipe copies its download to zimbra-<name>_<version>.orig.tar.gz unchanged, so the
orig is the tarball the recipe took from upstream. --deb fetches a binary package the same way, to compare
ours with upstream's. Standard library and gpgv only.
"""

import hashlib
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "miroir"))
import apt  # noqa: E402


def main():
    args = sys.argv[1:]
    deb = args[:1] == ["--deb"]
    if deb:
        args = args[1:]
    if len(args) != 5:
        sys.exit(__doc__)
    base, suite, name, version, out = args
    base = base.rstrip("/") + "/"
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    work = tempfile.mkdtemp(prefix=".source.", dir=os.path.dirname(os.path.abspath(out)))
    os.chmod(work, 0o700)
    try:
        url = "%sdists/%s/" % (base, suite)
        text = apt.verify(apt.fetch(url + "InRelease"), work)
        hashes = apt.release_hashes(text)
        comps = [l.split(":", 1)[1].split() for l in text.splitlines() if l.startswith("Components:")][0]
        if deb:
            for comp in comps:
                packages, _, _ = apt.index(url + comp + "/binary-amd64/", comp + "/binary-amd64/", hashes, "Packages")
                for p in apt.stanzas(packages):
                    if p.get("Package") == name and p.get("Version") == version:
                        part = os.path.join(work, "deb")
                        apt.download(base + apt.safe(p["Filename"]), part, p["SHA256"], int(p["Size"]))
                        shutil.move(part, out)
                        print("%s  %s  (%s)" % (p["SHA256"], out, p["Filename"]))
                        return 0
            sys.exit("pas de %s %s dans %s %s" % (name, version, base, suite))
        for comp in comps:
            sources, _, _ = apt.index(url + comp + "/source/", comp + "/source/", hashes, "Sources")
            for s in apt.stanzas(sources):
                if s.get("Package") != name or s.get("Version", "").split("-")[0].split(":")[-1] != version:
                    continue
                for line in filter(str.strip, s.get("Checksums-Sha256", "").splitlines()):
                    h, size, f = line.split()
                    if ".orig.tar." in f:
                        path = apt.safe(s["Directory"] + "/" + f)
                        part = os.path.join(work, "orig")
                        apt.download(base + path, part, h, int(size))
                        shutil.move(part, out)
                        print("%s  %s  (%s %s, %s)" % (h, out, name, s["Version"], path))
                        return 0
        sys.exit("pas de .orig.tar.* pour %s %s dans %s %s" % (name, version, base, suite))
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
