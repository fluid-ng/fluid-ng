#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Essays of C7 and C8 (outils/depot/meme_archive.py). C7: under the same archive number only the services change.
C8: no package under the same name, version and architecture as in the publication before, with other bytes.

    python3 -I outils/depot/essais/meme-archive.py

No network, no gpg, no dpkg: the indexes are dictionaries. Each case says what it shows; the first is the defect seen
at the GA 142's first form (fluid-ng-2fa 0.9.5.2 -> 0.9.5.3 under archive 2441, refused by full-upgrade's step 0).
Exit code 0 when every case gives what it should."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import meme_archive as m  # noqa: E402

SERVICES = ["fluid-ng-front", "fluid-ng-admin", "fluid-ng-eas", "fluid-ng-gateway"]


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
    print("%-5s %s%s" % ("ok" if good else "ÉCHEC", label, "" if good else " : %r" % got))
    failed += not good


base = dict(fluid_ng_2fa="0.9.5.2-fluidng1", fluid_ng_front="0.6.1-fluidng1", fluid_ng_gateway="0.3.1-fluidng1",
            zcs_ng_front="0.6.1-zcsng1", fluid_ng_migrer="0.1.0-fluidng1")
old = index(2441, **base)

case("rouge de la GA 142 : fluid-ng-2fa monte sous l'archive 2441",
     m.problems(old, index(2441, **{**base, "fluid_ng_2fa": "0.9.5.3-fluidng1"}), SERVICES), 1,
     "fluid-ng-2fa 0.9.5.3-fluidng1")
case("les services seuls changent sous la même archive : rien",
     m.problems(old, index(2441, **{**base, "fluid_ng_front": "0.6.2-fluidng1", "fluid_ng_gateway": "0.3.2-fluidng1",
                                    "zcs_ng_front": "0.6.2-zcsng1"}), SERVICES), 0)
case("rien ne change : rien", m.problems(old, index(2441, **base), SERVICES), 0)
case("archive neuve (2442) : fluid-ng-2fa et le migrateur peuvent monter",
     m.problems(old, index(2442, **{**base, "fluid_ng_2fa": "0.9.5.3-fluidng1", "fluid_ng_migrer": "0.1.1-fluidng1"}),
                SERVICES), 0)
case("même archive : un module neuf hors des services est dit",
     m.problems(old, index(2441, **{**base, "fluid_ng_convert": "0.1.0-fluidng1"}), SERVICES), 1, "fluid-ng-convert")
case("même archive : le migrateur qui monte est dit aussi",
     m.problems(old, index(2441, **{**base, "fluid_ng_migrer": "0.1.1-fluidng1"}), SERVICES), 1, "fluid-ng-migrer")
case("même archive : un tiers qui monte (zimbra-nginx) est dit",
     m.problems(old, {**index(2441, **base), ("zimbra-nginx", "1.30.9-1zimbra8.8b9ZAPPEND+zcsng1", "amd64"): 1},
                SERVICES), 1,
     "zimbra-nginx 1.30.9-1zimbra8.8b9ZAPPEND+zcsng1")
case("même archive : zimbra-core qui change de révision sous le même numéro est dit",
     m.problems(old, {**{k: v for k, v in old.items() if k[0] != "zimbra-core"},
                      ("zimbra-core", "10.1.21.GA.2441.UBUNTU22.64+zcsng2", "amd64"): 1}, SERVICES), 1, "zimbra-core")
case("zimbra-core absent : le contrôle ne prouve rien, il le dit",
     m.problems({k: v for k, v in old.items() if k[0] != "zimbra-core"}, old, SERVICES), 1, "illisible")
case("le vide de transition d'un service monte avec lui, seul : rien",
     m.problems(old, index(2441, **{**base, "zcs_ng_front": "0.6.2-zcsng1"}), SERVICES), 0)


# C8: the same version with other bytes.
vide_old = {("zcs-ng-eas", "0.2.2-zcsng1", "all"): ("", "1" * 64, ""),
            ("fluid-ng-eas", "0.2.2-fluidng1", "amd64"): ("", "2" * 64, "")}
vide_new = {("zcs-ng-eas", "0.2.2-zcsng1", "all"): ("", "3" * 64, ""),
            ("fluid-ng-eas", "0.2.3-fluidng1", "amd64"): ("", "4" * 64, "")}
case("C8 rouge de la GA 143 : le vide zcs-ng-eas 0.2.2-zcsng1 refait avec d'autres octets",
     m.same_version_other_bytes(vide_old, vide_new), 1, "zcs-ng-eas 0.2.2-zcsng1 all")
case("C8 : mêmes octets : rien", m.same_version_other_bytes(vide_old, dict(vide_old)), 0)
case("C8 : version neuve, octets neufs : rien",
     m.same_version_other_bytes(vide_old, {("zcs-ng-eas", "0.2.3-zcsng1", "all"): ("", "5" * 64, "")}), 0)
case("C8 : un paquet de moins : rien", m.same_version_other_bytes(vide_old, {}), 0)

print("\n%s" % ("tout est conforme" if not failed else "%d cas en échec" % failed))
sys.exit(1 if failed else 0)
