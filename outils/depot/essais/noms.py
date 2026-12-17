#!/usr/bin/env python3
"""Names and versions the depot tools accept, with the renaming's: fluid-ng-* packages and -fluidng<m> versions,
as the zimbra-* and zcs-ng-* ones of before. depot.check_package, assembler.check_revision and assembler.OURS, called
directly; nothing is written.

    python3 -I outils/depot/essais/noms.py       one line per check, then « noms : N ok, M ÉCHEC »; code 0 only without ÉCHEC
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import depot  # noqa: E402
import assembler  # noqa: E402

nb = ko = 0


def verdict(label, ok):
    global nb, ko
    nb += 1
    if not ok:
        ko += 1
    print(("ok    " if ok else "ÉCHEC ") + label)


def pkg(name, version, arch="amd64"):
    f = [["Package", name], ["Version", version], ["Architecture", arch], ["Description", "essai"]]
    try:
        depot.check_package(f, "jammy", "%s_%s_%s.deb" % (name, version, arch))
        return True
    except depot.Refus:
        return False


verdict("zimbra-core 10.1.21.GA.2436.UBUNTU22.64+zcsng1 : accepté", pkg("zimbra-core", "10.1.21.GA.2436.UBUNTU22.64+zcsng1"))
verdict("zcs-ng-front 0.4.7-zcsng1 : accepté (le paquet vide d'avant)", pkg("zcs-ng-front", "0.4.7-zcsng1", "all"))
verdict("fluid-ng-front 0.5.0-fluidng1 : accepté", pkg("fluid-ng-front", "0.5.0-fluidng1"))
verdict("fluid-ng-migrer 0.1.0-fluidng1 : accepté", pkg("fluid-ng-migrer", "0.1.0-fluidng1", "all"))
verdict("zimbra-core +fluidng1 : accepté (la montée de Zimbra)", pkg("zimbra-core", "10.1.22.GA.1.UBUNTU22.64+fluidng1"))
verdict("fluid-ng-front sans révision à nous : refusé", not pkg("fluid-ng-front", "0.5.0"))
verdict("fluid-ng-front avec une époque : refusé", not pkg("fluid-ng-front", "1:0.5.0-fluidng1"))
verdict("un nom hors de nos trois familles : refusé", not pkg("autre-chose", "1.0-fluidng1"))
verdict("révision d'un paquet de paquets/ : -zcsng<m> ou -fluidng<m>", all(
    (lambda v: (assembler.check_revision(v, "paquets:x", 1, "b") or True))(v) for v in ("0.4.7-zcsng1", "0.5.0-fluidng1")))
try:
    assembler.check_revision("0.5.0", "paquets:x", 1, "b")
    verdict("paquets/ sans révision : refusé", False)
except depot.Refus:
    verdict("paquets/ sans révision : refusé", True)
verdict("dépendances : fluid-ng- compte parmi les nôtres", "fluid-ng-" in assembler.OURS)
print("noms : %d ok, %d ÉCHEC" % (nb - ko, ko))
sys.exit(1 if ko else 0)
