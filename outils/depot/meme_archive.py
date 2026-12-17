#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""C7 and C8 of controler.py. C7: under the same Zimbra archive number, only the services change.

The installer's route services (docs/installeur.md, 'The services route') updates only the closed list SERVICES and
their empty packages of transition; step 0 of full-upgrade refuses any other package that is behind (ours, or of the
archive), and the full route refuses an archive that does not change (same_ga_refusal). So a publication that
keeps the archive number of the one before it, and moves any package of the repository outside SERVICES (a jar
mailboxd loads, a module of its own, a third party), cannot be installed by full-upgrade: GA 142's first form did
(fluid-ng-2fa 0.9.5.2 -> 0.9.5.3 under archive 2441).

    meme_archive.problems(precedent, current, services) -> [text]

precedent, current: {(package, version, arch): anything}, the published index of one suite.
services: the names of SERVICES. Standard library only.
"""

import re

GA = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+\.GA\.([0-9]+)\.")


def archive_number(index):
    """The GA number of zimbra-core in the index: the highest, the index of a suite that only grows keeping the older ones; None when
    absent or when a version is unreadable."""
    numbers = set()
    for (name, version, _arch) in index:
        if name == "zimbra-core":
            m = GA.match(version)
            numbers.add(m.group(1) if m else None)
    if not numbers or None in numbers:
        return None
    return str(max(int(n) for n in numbers))


def allowed(name, services):
    """A service, or the empty package of transition that goes up with it (zcs-ng-<x> for fluid-ng-<x>)."""
    return name in services or (name.startswith("zcs-ng-") and "fluid-ng-" + name[len("zcs-ng-"):] in services)


def problems(precedent, current, services):
    before, after = archive_number(precedent), archive_number(current)
    if before is None or after is None:
        return ["unreadable archive number (zimbra-core: before %s, after %s): the check would prove nothing"
                % (before, after)]
    if before != after:
        return []
    # Every package of the index, not only ours: full-upgrade's step 0 takes any zimbra-*, zcs-ng-* or fluid-ng-* that
    # is behind (repo_versions), and a package of the archive that changes changes the archive (sv_archive_same).
    old = {}
    for (name, version, _arch) in precedent:
        old.setdefault(name, set()).add(version)
    out = []
    for (name, version, _arch) in sorted(current):
        if allowed(name, services):
            continue
        if version not in old.get(name, set()):
            was = ", ".join(sorted(old[name])) if name in old else "absent"
            out.append("%s %s (before: %s) changes under archive %s, outside SERVICES: full-upgrade will refuse it"
                       % (name, version, was, after))
    return out


def same_version_other_bytes(precedent, current):
    """C8: a package published under the same name, version and architecture as in the previous publication, with other
    bytes. apt sees no update, and what the old one pins (a Pre-Depends of a transition package, for one) stays.
    precedent, current: {(package, version, arch): (stanza, sha256, filename)}."""
    out = []
    for key in sorted(set(precedent) & set(current)):
        if precedent[key][1] != current[key][1]:
            out.append("%s %s %s: same name, version and architecture as in the previous publication, other "
                       "bytes (%s…, before %s…)" % (key + (current[key][1][:12], precedent[key][1][:12])))
    return out
