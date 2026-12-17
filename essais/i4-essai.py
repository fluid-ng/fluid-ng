"""Essay of I4's reading of the last upgrade (serveur.last_upgrade_failed_units), on a fake installer directory: the
state under way, the state that reopen filed in its passage, a passage without a state, none, a name that is not a
passage's. No root, no systemd: python3 -I essais/i4-essai.py [directory of serveur.py, essais/ by default]."""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))))
import serveur  # noqa: E402

ok = ko = 0
roots = []


def check(label, got, want):
    global ok, ko
    if got == want:
        print("ok", label)
        ok += 1
    else:
        print("ÉCHEC", label, ": lu", got, ", attendu", want)
        ko += 1


def passage(root, name, failed=None, state=True, under_way=False):
    """maj/<name>/ with releve-avant.failed (one unit a line) and, when state, its etat: filed there by reopen, or
    maj/etat while the upgrade is under way."""
    d = os.path.join(root, "maj", name)
    os.makedirs(d)
    if failed is not None:
        with open(os.path.join(d, "releve-avant.failed"), "w") as f:
            f.write("".join(u + "\n" for u in failed))
    if state:
        with open(os.path.join(root, "maj", "etat") if under_way else os.path.join(d, "etat"), "w") as f:
            f.write("ETAT=%s\nDIR=%s\nFERME=hier\n" % ("fait" if under_way else "ouvert", d))


def case():
    root = tempfile.mkdtemp()
    roots.append(root)
    serveur.INSTALLER = root
    return root


r = case()
check("a. aucun répertoire maj", serveur.last_upgrade_failed_units(), (None, None))
os.makedirs(os.path.join(r, "maj"))
check("b. maj vide", serveur.last_upgrade_failed_units(), (None, None))

r = case()
passage(r, "20261120-100000", ["ancien.service"])
passage(r, "20261124-090000", ["a.service", "b.service"], under_way=True)
check("c. mise à jour en cours : maj/etat, son DIR", serveur.last_upgrade_failed_units(),
      ({"a.service", "b.service"}, "20261124-090000"))

r = case()
passage(r, "20261120-100000", ["ancien.service"])
passage(r, "20261124-090000", ["a.service"])
check("d. après reopen : l'etat rangé du passage le plus récent", serveur.last_upgrade_failed_units(),
      ({"a.service"}, "20261124-090000"))
passage(r, "20261125-080000", state=False)
check("e. le plus récent sans etat (prepare-upgrade refusé avant la fermeture) : sauté",
      serveur.last_upgrade_failed_units(), ({"a.service"}, "20261124-090000"))
passage(r, "20261199-999999-copie", ["copie.service"])
passage(r, "zz", ["zz.service"])
check("f. un nom hors du motif de passage : ignoré", serveur.last_upgrade_failed_units(),
      ({"a.service"}, "20261124-090000"))

r = case()
passage(r, "20261124-090000", state=False)
check("g. un passage, sans etat : rien", serveur.last_upgrade_failed_units(), (None, None))

r = case()
passage(r, "20261124-090000", None)
check("h. l'etat rangé, sans relevé des unités : rien", serveur.last_upgrade_failed_units(), (None, None))

for r in roots:
    shutil.rmtree(r)
print("i4-essai : %d ok, %d ÉCHEC" % (ok, ko))
sys.exit(1 if ko else 0)
