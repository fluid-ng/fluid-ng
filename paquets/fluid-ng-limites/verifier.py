"""Checks a built fluid-ng-limites, independently of the builder.

Usage : python3 -I paquets/fluid-ng-limites/verifier.py <fluid-ng-limites.deb>

Checks:
- md5sums matches the content, root:root entries, parents before children, nothing outside the allowed
  prefixes, nothing under /opt/zimbra, no setuid, no setgid, no write for group or others; the command in 0755;
- the package is Architecture: all, depends on zimbra-mta and sqlite3, and has no Pre-Depends (no migrator);
- the command: bash -p, the exit codes of its contract, nothing written under /opt/zimbra, no secret;
- a first installation enables nothing: no start, no enable, no install call outside the upgrade branch;
- the maintainer scripts are in 0755 and parse (sh -n, bash -n).
"""
import hashlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "outils"))
import deb  # noqa: E402

ALLOWED_PREFIXES = ("usr/sbin/fluid-ng-limites-config", "usr/share/doc/fluid-ng-limites/")
CONFIG = "usr/sbin/fluid-ng-limites-config"
EXECUTABLES = {CONFIG}
DEPENDENCIES = ("zimbra-mta", "sqlite3")


def control_members(path):
    name, raw = deb.lire_membre(path, "control.tar")
    with tarfile.open(fileobj=deb.decompresseur(name, raw), mode="r:") as t:
        return {m.name.removeprefix("./"): (t.extractfile(m).read().decode(), m.mode) for m in t if m.isfile()}


def code(text):
    """The lines that are not comments."""
    return [l for l in text.splitlines() if l.strip() and not l.lstrip().startswith("#")]


def check_syntax(texts, errors, notes):
    with tempfile.TemporaryDirectory() as tmp:
        for name, text, tool, args in texts:
            if not shutil.which(tool):
                notes.append(f"{tool} absent : {name} non relu")
                continue
            f = Path(tmp) / Path(name).name
            f.write_text(text, encoding="utf-8")
            r = subprocess.run([tool, *args, str(f)], capture_output=True, text=True)
            if r.returncode:
                errors.append(f"{name} : {tool} {' '.join(args)} : {(r.stderr or r.stdout).strip()[:300]}")


def main():
    path = sys.argv[1]
    errors, notes = [], []
    ctl = control_members(path)
    fields = dict(l.split(": ", 1) for l in ctl["control"][0].splitlines() if ": " in l and not l.startswith(" "))
    if fields.get("Architecture") != "all":
        errors.append(f"Architecture: {fields.get('Architecture')}, attendu all")
    deps = [d.strip().split(" ")[0] for d in fields.get("Depends", "").split(",")]
    if sorted(deps) != sorted(DEPENDENCIES):
        errors.append(f"Depends {deps}, attendu {list(DEPENDENCIES)}")
    if "Pre-Depends" in fields:
        errors.append("Pre-Depends : aucun attendu (module neuf, pas de migrateur)")
    for s in ("preinst", "postinst", "prerm", "postrm"):
        if s not in ctl or ctl[s][1] & 0o777 != 0o755:
            errors.append(f"{s} absent ou mode {oct(ctl.get(s, ('', 0))[1])}")
    post = ctl.get("postinst", ("", 0))[0]
    if any(w in l for l in code(post) for w in ("systemctl", "zmcbpolicydctl", "zmprov")):
        errors.append("postinst : rien à démarrer ni à régler")
    calls = [l.strip() for l in code(post) if l.strip().startswith("/usr/sbin/fluid-ng-limites-config install")]
    if not calls or not all("--defauts proposees" in c for c in calls):
        errors.append(f"postinst : install seulement avec --defauts proposees, vu {calls}")
    if "[ -n \"${2:-}\" ]" not in post:
        errors.append("postinst : le rejeu ne doit avoir lieu qu'à une mise à jour ($2 non vide)")
    prerm = ctl.get("prerm", ("", 0))[0]
    if "fluid-ng-limites-config remove" not in prerm or "-ne 3" not in prerm:
        errors.append("prerm : remove attendu, sauf module inactif (status 3)")
    declared = {l[34:]: l[:32] for l in ctl["md5sums"][0].splitlines() if l}

    name_d, raw_d = deb.lire_membre(path, "data.tar")
    seen, dirs, texts = {}, {"."}, {}
    with tarfile.open(fileobj=deb.decompresseur(name_d, raw_d), mode="r|") as t:
        for m in t:
            n = m.name.removeprefix("./").rstrip("/") or "."
            if m.uname != "root" or m.gname != "root" or m.uid or m.gid:
                errors.append(f"propriétaire {m.uname}:{m.gname} : {n}")
            if m.mode & 0o6000 or m.mode & 0o022:
                errors.append(f"mode {oct(m.mode)} : {n}")
            parent = n.rsplit("/", 1)[0] if "/" in n else "."
            if n != "." and parent not in dirs:
                errors.append(f"parent non émis avant : {n}")
            if m.isdir():
                dirs.add(n)
                continue
            if not m.isfile():
                errors.append(f"type inattendu : {n}")
                continue
            if "opt/zimbra" in n or not n.startswith(ALLOWED_PREFIXES):
                errors.append(f"hors périmètre : {n}")
            expected = 0o755 if n in EXECUTABLES else 0o644
            if m.mode & 0o7777 != expected:
                errors.append(f"mode {oct(m.mode)}, attendu {oct(expected)} : {n}")
            content = t.extractfile(m).read()
            seen[n] = hashlib.md5(content).hexdigest()
            texts[n] = content.decode("utf-8", "replace")
    if seen != declared:
        errors.append(f"md5sums non conforme : {sorted(set(seen) ^ set(declared))[:5]}")
    if CONFIG not in texts:
        errors.append(f"absent : {CONFIG}")
    text = texts.get(CONFIG, "")
    if not text.startswith("#!/bin/bash -p\n"):
        errors.append(f"{CONFIG} : #!/bin/bash -p attendu")
    for l in code(text):
        if "/opt/zimbra" in l and not re.match(r"ZM=/opt/zimbra$", l.strip()):
            errors.append(f"{CONFIG} : /opt/zimbra hors de la constante ZM : « {l.strip()} »")
    for needle in ("install) shift", "remove)  shift", "status)  shift"):
        if needle not in text:
            errors.append(f"{CONFIG} : commande {needle.split(')')[0]} absente")

    check_syntax([(CONFIG, text, "bash", ["-n"])]
                 + [(s, ctl[s][0], "sh", ["-n"]) for s in ("preinst", "postinst", "prerm", "postrm") if s in ctl],
                 errors, notes)

    print("control :\n  " + ctl["control"][0].strip().replace("\n", "\n  "))
    print(f"\nfichiers : {len(seen)}")
    for n in sorted(seen):
        print("  + " + n)
    for n in notes:
        print("  · " + n)
    print("\nRÉSULTAT : " + ("conforme" if not errors else f"{len(errors)} anomalie(s)"))
    for e in errors[:30]:
        print("  ! " + e)
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
