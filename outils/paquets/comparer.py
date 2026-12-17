#!/usr/bin/env python3
"""Compare a package we built with upstream's package of the same version.

    python3 outils/paquets/comparer.py <notre.deb> <amont.deb>

Needs dpkg-deb. Compares the control fields that matter (dependencies, provides, conflicts), the list of files
with their modes and owners, and the sizes. A difference is not a failure by itself: it has to be explained before
our package replaces theirs. Exit code 1 when anything differs.

Our suffix (+zcsng<n>, docs/fabrication.md, 'Versions') is taken out of our control fields first: it is the one
difference of version we expect.
"""

import re
import subprocess
import sys

FIELDS = ("Package", "Version", "Architecture", "Depends", "Pre-Depends", "Recommends", "Provides", "Conflicts",
          "Replaces", "Breaks")
SUFFIX = re.compile(r"\+zcsng[0-9]+")


def control(deb):
    out = subprocess.run(["dpkg-deb", "-f", deb] + list(FIELDS), capture_output=True, text=True, check=True).stdout
    fields, last = {}, None
    for line in out.splitlines():
        if line.startswith(" ") and last:
            fields[last] += " " + line.strip()
        else:
            last, _, v = line.partition(":")
            fields[last] = v.strip()
    return fields


def contents(deb):
    out = subprocess.run(["dpkg-deb", "-c", deb], capture_output=True, text=True, check=True).stdout
    files = {}
    for line in out.splitlines():
        mode, owner, size, _, _, path = line.split(None, 5)
        files[path.split(" -> ")[0]] = (mode, owner, int(size))
    return files


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    ours, theirs = sys.argv[1:]
    diff = 0
    a = {k: SUFFIX.sub("", v) for k, v in control(ours).items()}
    b = control(theirs)
    for k in FIELDS:
        if a.get(k) != b.get(k):
            print("field %-12s ours: %s\n%18s upstream: %s" % (k, a.get(k), "", b.get(k)))
            diff += 1
    fa, fb = contents(ours), contents(theirs)
    for p in sorted(set(fa) | set(fb)):
        if p not in fb:
            print("only in ours       %s" % p)
            diff += 1
        elif p not in fa:
            print("missing in ours    %s" % p)
            diff += 1
        elif fa[p][:2] != fb[p][:2]:
            print("other permissions  %s: %s %s / upstream %s %s" % (p, fa[p][0], fa[p][1], fb[p][0], fb[p][1]))
            diff += 1
        elif fa[p][2] != fb[p][2]:
            print("other size         %s: %d / upstream %d" % (p, fa[p][2], fb[p][2]))
            diff += 1
    print("%s: %d files, %d difference(s) from %s" % (ours.rsplit("/", 1)[-1], len(fa), diff, theirs.rsplit("/", 1)[-1]))
    return 1 if diff else 0


if __name__ == "__main__":
    sys.exit(main())
