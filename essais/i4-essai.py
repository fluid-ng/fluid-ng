"""Test of I4's reading of the last upgrade (serveur.last_upgrade_failed_units), on fake installer directories: the
state under way, the state that reopen filed in its run directory, a run without a state, none, a name that is not a
run's, and the new and old installer directories together. No root, no systemd:
    python3 -I essais/i4-essai.py [directory of serveur.py, essais/ by default]"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))))
import serveur  # noqa: E402

# The fake directories go in serveur.INSTALLER_DIRS, the list serveur.py reads. A module takes any new attribute: set
# under a name serveur.py no longer reads, they would be ignored without an error, and serveur.py would read the
# server's own directories under /root instead.
if not isinstance(getattr(serveur, "INSTALLER_DIRS", None), list):
    sys.exit("i4-essai: serveur.py has no INSTALLER_DIRS list; this test would not reach what it reads")

ok = ko = 0
roots = []


def check(label, got, want):
    global ok, ko
    if got == want:
        print("ok", label)
        ok += 1
    else:
        print("FAIL", label + ": got", str(got) + ", expected", want)
        ko += 1


def passage(root, name, failed=None, state=True, under_way=False):
    """maj/<name>/ with releve-avant.failed (one unit a line) and, when state, its etat: filed there by reopen, or
    maj/etat while the upgrade is under way. The state is as the installer's state_set leaves it: one line a key, the
    last set last, ETAT=nouvel-installeur beside STATE=, and OPENED_AT= once reopen has filed it."""
    d = os.path.join(root, "maj", name)
    os.makedirs(d)
    if failed is not None:
        with open(os.path.join(d, "releve-avant.failed"), "w") as f:
            f.write("".join(u + "\n" for u in failed))
    if state:
        lines = ["DIR=%s" % d, "CLOSED_AT=2026-11-24 09:00:00", "ETAT=nouvel-installeur"]
        lines += ["STATE=done"] if under_way else ["STATE=opened", "OPENED_AT=2026-11-24 09:40:00"]
        with open(os.path.join(root, "maj", "etat") if under_way else os.path.join(d, "etat"), "w") as f:
            f.write("".join(line + "\n" for line in lines))


def case(n=1):
    """n fake installer directories, the new one first, as INSTALLER_DIRS lists them; the first one when n is 1."""
    dirs = [tempfile.mkdtemp() for _ in range(n)]
    roots.extend(dirs)
    serveur.INSTALLER_DIRS = dirs
    return dirs[0] if n == 1 else dirs


r = case()
check("a. no maj directory", serveur.last_upgrade_failed_units(), (None, None))
os.makedirs(os.path.join(r, "maj"))
check("b. maj empty", serveur.last_upgrade_failed_units(), (None, None))

r = case()
passage(r, "20261120-100000", ["ancien.service"])
passage(r, "20261124-090000", ["a.service", "b.service"], under_way=True)
check("c. upgrade under way: maj/etat, its DIR", serveur.last_upgrade_failed_units(),
      ({"a.service", "b.service"}, "20261124-090000"))

r = case()
passage(r, "20261120-100000", ["ancien.service"])
passage(r, "20261124-090000", ["a.service"])
check("d. after reopen: the filed etat of the latest run", serveur.last_upgrade_failed_units(),
      ({"a.service"}, "20261124-090000"))
passage(r, "20261125-080000", state=False)
check("e. the latest without etat (prepare-upgrade refused before closing): skipped",
      serveur.last_upgrade_failed_units(), ({"a.service"}, "20261124-090000"))
passage(r, "20261199-999999-copie", ["copie.service"])
passage(r, "zz", ["zz.service"])
check("f. a name outside the run pattern: ignored", serveur.last_upgrade_failed_units(),
      ({"a.service"}, "20261124-090000"))

r = case()
passage(r, "20261124-090000", state=False)
check("g. one run, without etat: nothing", serveur.last_upgrade_failed_units(), (None, None))

r = case()
passage(r, "20261124-090000", None)
check("h. the filed etat, without the unit list: nothing", serveur.last_upgrade_failed_units(), (None, None))

new, old = case(2)
passage(new, "20261120-100000", ["nouveau.service"])
passage(old, "20261124-090000", ["ancien.service"])
check("i. two installer directories: the latest run of both, here the old one's", serveur.last_upgrade_failed_units(),
      ({"ancien.service"}, "20261124-090000"))
passage(old, "20261201-080000", ["c.service"], under_way=True)
check("j. an upgrade under way in the old directory: before any filed run", serveur.last_upgrade_failed_units(),
      ({"c.service"}, "20261201-080000"))
passage(new, "20261130-080000", ["d.service"], under_way=True)
check("k. under way in both: the new directory first, whatever the run names", serveur.last_upgrade_failed_units(),
      ({"d.service"}, "20261130-080000"))

for r in roots:
    shutil.rmtree(r)
print("i4-essai: %d ok, %d FAIL" % (ok, ko))
sys.exit(1 if ko else 0)
