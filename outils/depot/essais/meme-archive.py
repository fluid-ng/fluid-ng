#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Tests of C7 and C8 (outils/depot/meme_archive.py). C7: under the same archive number only the services change.
C8: no package under the same name, version and architecture as in the previous publication, with other bytes.

    python3 -I outils/depot/essais/meme-archive.py

No network, no gpg, no dpkg: the indexes are dictionaries. Each case says what it shows; the first is the defect seen
at the GA 142's first form (fluid-ng-2fa 0.9.5.2 -> 0.9.5.3 under archive 2441, refused by full-upgrade's step 0).
Exit code 0 when every case gives what it should."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import meme_archive as m  # noqa: E402

SERVICES = ["fluid-ng-front", "fluid-ng-admin", "fluid-ng-eas", "fluid-ng-gateway", "fluid-ng-spell"]


def index(ga, **ours):
    """zimbra-core of archive <ga>, a third party, and our packages {name: version}."""
    out = {("zimbra-core", "10.1.21.GA.%s.UBUNTU22.64+zcsng1" % ga, "amd64"): 1,
           ("zimbra-nginx", "1.30.9-1zimbra8.8b8ZAPPEND+zcsng1", "amd64"): 1}
    for name, version in ours.items():
        out[(name.replace("_", "-"), version, "all")] = 1
    return out


failed = 0


def case(label, got, want_count, motif=""):
    global failed
    good = len(got) == want_count and all(motif in t for t in got)
    print("%-5s %s%s" % ("ok" if good else "FAIL", label, "" if good else ": %r" % got))
    failed += not good


base = dict(fluid_ng_2fa="0.9.5.2-fluidng1", fluid_ng_front="0.6.1-fluidng1", fluid_ng_gateway="0.3.1-fluidng1",
            zcs_ng_front="0.6.1-zcsng1", fluid_ng_migrer="0.1.0-fluidng1")
old = index(2441, **base)

case("red of GA 142: fluid-ng-2fa goes up under archive 2441",
     m.problems(old, index(2441, **{**base, "fluid_ng_2fa": "0.9.5.3-fluidng1"}), SERVICES), 1,
     "fluid-ng-2fa 0.9.5.3-fluidng1")
case("only the services change under the same archive: nothing",
     m.problems(old, index(2441, **{**base, "fluid_ng_front": "0.6.2-fluidng1", "fluid_ng_gateway": "0.3.2-fluidng1",
                                    "zcs_ng_front": "0.6.2-zcsng1"}), SERVICES), 0)
case("nothing changes: nothing", m.problems(old, index(2441, **base), SERVICES), 0)
case("the spell checker goes up under the same archive: nothing",
     m.problems({**old, ("fluid-ng-spell", "0.1.0-fluidng1", "all"): 1},
                {**old, ("fluid-ng-spell", "0.1.1-fluidng1", "all"): 1}, SERVICES), 0)
case("new archive (2442): fluid-ng-2fa and the migrator may go up",
     m.problems(old, index(2442, **{**base, "fluid_ng_2fa": "0.9.5.3-fluidng1", "fluid_ng_migrer": "0.1.1-fluidng1"}),
                SERVICES), 0)
case("same archive: a new module outside the services is reported",
     m.problems(old, index(2441, **{**base, "fluid_ng_convert": "0.1.0-fluidng1"}), SERVICES), 1, "fluid-ng-convert")
case("same archive: the migrator going up is reported too",
     m.problems(old, index(2441, **{**base, "fluid_ng_migrer": "0.1.1-fluidng1"}), SERVICES), 1, "fluid-ng-migrer")
case("same archive: a third party going up (zimbra-nginx) is reported",
     m.problems(old, {**index(2441, **base), ("zimbra-nginx", "1.30.9-1zimbra8.8b9ZAPPEND+zcsng1", "amd64"): 1},
                SERVICES), 1,
     "zimbra-nginx 1.30.9-1zimbra8.8b9ZAPPEND+zcsng1")
case("same archive: zimbra-core changing revision under the same number is reported",
     m.problems(old, {**{k: v for k, v in old.items() if k[0] != "zimbra-core"},
                      ("zimbra-core", "10.1.21.GA.2441.UBUNTU22.64+zcsng2", "amd64"): 1}, SERVICES), 1, "zimbra-core")
case("zimbra-core absent: the check proves nothing, and says so",
     m.problems({k: v for k, v in old.items() if k[0] != "zimbra-core"}, old, SERVICES), 1, "unreadable")
case("the transition stub of a service goes up with it, alone: nothing",
     m.problems(old, index(2441, **{**base, "zcs_ng_front": "0.6.2-zcsng1"}), SERVICES), 0)


# C8: the same version with other bytes.
vide_old = {("zcs-ng-eas", "0.2.2-zcsng1", "all"): ("", "1" * 64, ""),
            ("fluid-ng-eas", "0.2.2-fluidng1", "amd64"): ("", "2" * 64, "")}
vide_new = {("zcs-ng-eas", "0.2.2-zcsng1", "all"): ("", "3" * 64, ""),
            ("fluid-ng-eas", "0.2.3-fluidng1", "amd64"): ("", "4" * 64, "")}
case("C8 red of GA 143: the stub zcs-ng-eas 0.2.2-zcsng1 rebuilt with other bytes",
     m.same_version_other_bytes(vide_old, vide_new), 1, "zcs-ng-eas 0.2.2-zcsng1 all")
case("C8: same bytes: nothing", m.same_version_other_bytes(vide_old, dict(vide_old)), 0)
case("C8: new version, new bytes: nothing",
     m.same_version_other_bytes(vide_old, {("zcs-ng-eas", "0.2.3-zcsng1", "all"): ("", "5" * 64, "")}), 0)
case("C8: one package fewer: nothing", m.same_version_other_bytes(vide_old, {}), 0)

# A suite's index only grows (GA 152): it keeps the zimbra-core of the earlier archive beside the new one.
grown = {**index(2444), **index(2445)}
case("archive_number: two zimbra-core in the index, the highest (2445)", [] if m.archive_number(grown) == "2445" else ["got %r" % m.archive_number(grown)], 0)
case("archive_number: a number below 10 does not win by its text (2444, 999)", [] if m.archive_number({**index(2444), **index(999)}) == "2444" else ["bad"], 0)
case("C7 on the grown index, the archive changing: nothing to refuse", m.problems(index(2444), grown, SERVICES), 0)
case("archive_number: one unreadable version: None", [] if m.archive_number({("zimbra-core", "x", "amd64"): 1, **index(2445)}) is None else ["bad"], 0)

print("\n%s" % ("all pass" if not failed else "%d case(s) FAIL" % failed))
sys.exit(1 if failed else 0)
