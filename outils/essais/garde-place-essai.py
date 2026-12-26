#!/usr/bin/env python3
"""Essay of the free-space guard in the launchers: with the minimum raised out of reach (GARDE_PLACE_MIN_GB), every
launcher of builds refuses BEFORE writing anything: exit non-zero, the message of the guard, the output directory not created.
Red on a tree without the guard (the launchers write, or fail otherwise), green with it.

  python3 -I outils/essais/garde-place-essai.py        on the forge (never on the Mac), from a checkout
"""
import glob
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
T = tempfile.mkdtemp(prefix="essai-gp-")
ENV = {"PATH": "/usr/bin:/bin", "HOME": T, "GARDE_PLACE_MIN_GB": "100000000"}
ok = ko = 0


def check(cond, name, detail=""):
    global ok, ko
    if cond:
        ok += 1
        print("ok", name)
    else:
        ko += 1
        print("ÉCHEC", name, detail)


def run(cmd, limit=30):
    """Run in its own process group, killed after limit seconds: on a tree WITHOUT the guard (the red run) a launcher goes on
    and really starts to build; the essay must not leave that running."""
    p = subprocess.Popen(cmd, env=ENV, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, cwd=T, start_new_session=True)
    try:
        out, err = p.communicate(timeout=limit)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, 9)
        out, err = p.communicate()
        return subprocess.CompletedProcess(cmd, 124, out, err + "\nnon refusé : coupé après %d s" % limit)
    return subprocess.CompletedProcess(cmd, p.returncode, out, err)


def refused(r, out):
    return r.returncode != 0 and "la construction ne part pas" in (r.stderr + r.stdout) and not os.path.exists(out)


# the recipes: the output directory is the last argument, the number of arguments differs from one recipe to the next
for recipe in sorted(glob.glob(os.path.join(ROOT, "paquets", "*", "construire.py"))):
    name = os.path.basename(os.path.dirname(recipe))
    done = False
    for count in (1, 2, 3):
        out = os.path.join(T, f"sortie-{name}-{count}")
        others = [os.path.join(T, "autre") for _ in range(count - 1)]
        r = run([sys.executable, "-I", recipe, *others, out])
        if refused(r, out):
            done = True
            break
    check(done, f"{name} : refuse avant d'écrire", (r.stderr + r.stdout)[-200:])

# the assembly of a depot
out = os.path.join(T, "depot-asm")
r = run([sys.executable, "-I", os.path.join(ROOT, "outils", "depot", "assembler.py"), out, "jammy"])
check(refused(r, out), "assembler.py : refuse avant d'écrire", (r.stderr + r.stdout)[-200:])

# the archives build
out = os.path.join(T, "travail-archives")
r = run(["bash", os.path.join(ROOT, "outils", "conteneur", "construire-archives.sh"), ROOT, out, "1", "jammy"])
check(refused(r, out), "construire-archives.sh : refuse avant d'écrire", (r.stderr + r.stdout)[-200:])

# the third-party build
d1, d2 = os.path.join(T, "depot-tiers"), os.path.join(T, "sortie-tiers")
os.makedirs(os.path.join(T, "rec")), os.makedirs(os.path.join(T, "src"))
r = run(["bash", os.path.join(ROOT, "outils", "paquets", "construire-tiers.sh"), "image", os.path.join(T, "rec"),
         os.path.join(T, "src"), d1, d2, "mode", "recette"])
check(refused(r, d1) and not os.path.exists(d2), "construire-tiers.sh : refuse avant d'écrire", (r.stderr + r.stdout)[-200:])

# above the minimum the guard lets go, and a non-numeric minimum refuses
r = subprocess.run(["sh", os.path.join(ROOT, "outils", "garde-place.sh"), os.path.join(T, "neuf", "sous")],
                   env=ENV | {"GARDE_PLACE_MIN_GB": "1"}, capture_output=True, text=True)
check(r.returncode == 0, "la garde laisse partir au-dessus du minimum, sur un dossier qui n'existe pas encore", r.stderr)
r = subprocess.run(["sh", os.path.join(ROOT, "outils", "garde-place.sh"), T], env=ENV | {"GARDE_PLACE_MIN_GB": "abc"},
                   capture_output=True, text=True)
check(r.returncode == 1, "un minimum non numérique refuse")

subprocess.run(["rm", "-rf", T])
print(f"{ok} ok, {ko} échec(s)")
sys.exit(1 if ko else 0)
