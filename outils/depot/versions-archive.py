#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Guard before a GA: no package of the new archive is below the one of the previous GA's archive.

Usage: python3 -I outils/depot/versions-archive.py <suite> <new archive .tgz> <previous archive .tgz>

<suite>  jammy or noble; both archives must be of that suite.

Reads every package under zcs-*/packages/ of both archives and compares, as `dpkg --compare-versions` does, each name
that both have. The `+zcsng<n>` suffix does not catch a downgrade: dpkg reads the upstream version first, and a package
whose version carries the date of its last patch goes down if a new patch is dated before that of the previous GA
(2026-12-21: five packages of zm-mailbox at 10.1.21.1797284117 after 10.1.21.1797822268). Apt would not upgrade it, and the
installer's full-upgrade refuses the whole archive.
Exit 0: none below (the names only in one of the two archives are listed). Exit 1: at least one below, each said with both
versions. Exit 2: unreadable archive, other suite, or a missing dpkg. Writes nothing. Needs dpkg.
The same reading is done by assembler.py --precedente on the packages it keeps (docs/fabrication.md, step 1); this one
runs on the build's archive, before any repacking or assembly.
"""

import os
import sys
import tarfile
import tempfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import assembler  # noqa: E402
import depot  # noqa: E402


def main(argv):
    if len(argv) != 4 or argv[1] not in depot.SUITES:
        print(__doc__.split("\n\n")[0] + "\n\n" + "Usage: versions-archive.py <jammy|noble> <new archive> <previous archive>",
              file=sys.stderr)
        return 2
    suite, new, old = argv[1:]
    try:
        with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
            new_name, ours = assembler.archive_versions(new, suite, t1, "new archive")
            old_name, theirs = assembler.archive_versions(old, suite, t2, "previous archive")
            below = [(n, ours[n], theirs[n]) for n in sorted(set(ours) & set(theirs))
                     if assembler.dpkg_compare(ours[n], "lt", theirs[n])]
    except (depot.Refus, OSError, tarfile.TarError, EOFError, zlib.error) as e:
        print("versions-archive: %s" % e, file=sys.stderr)
        return 2
    print("%s: %d package(s); %s: %d; compared %d" % (new_name, len(ours), old_name, len(theirs), len(set(ours) & set(theirs))))
    for n in sorted(set(theirs) - set(ours)):
        print("absent from the new archive: %s" % n)
    for n in sorted(set(ours) - set(theirs)):
        print("new: %s" % n)
    for n, v, p in below:
        print("BELOW PREVIOUS %s %s < previous GA %s" % (n, v, p))
    if below:
        print("%d package(s) below the previous GA: refused" % len(below))
        return 1
    print("none below the previous GA")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
