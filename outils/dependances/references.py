#!/usr/bin/env python3
"""The older versions of the producers, for the version bound of outils/dependances/liens.py (chaine.py
--references).

    python3 -I outils/dependances/references.py <suite> <out dir> [--base https://repo.zimbra.com/apt/] [--depot 1010]
                                                [--seulement <package>...]

The signed indexes of the suite come from outils/miroir/apt.py --index-seuls, into <out dir>/index/, and are read
again here: the InRelease checked by gpgv against the pinned key of apt.py, each Packages against the SHA-256 that
the InRelease gives. The producers are, in that Packages, every zimbra-* package of Section libs, in every version
the index lists: the packages that ship a shared library (docs/dependances-tiers.md, section 1), and no list
written here. Each one is downloaded from <base>, checked against the size and SHA-256 of the Packages, into
<out dir>/<name>_<version>_<arch>.deb.
A rerun resumes: a file already there with the right SHA-256 is kept, one with other bytes is fetched again.
Nothing is removed.
Writes <out dir>/references.json: the suite, the depot, the origin, the SHA-256 and Date of the InRelease, the rule,
and every file with its package, version, SHA-256, size, URL and what was done (downloaded, already there, redone,
or FAIL). Exit code 0 when every file is there with its SHA-256.
--seulement keeps only these producers (a test against the real index); --cle and --empreinte replace the pinned
key, for the tests only. Standard library, gpgv, and outils/miroir/apt.py.
"""

import argparse
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
MIROIR = os.path.join(HERE, "..", "miroir")
sys.path.insert(0, MIROIR)
import apt  # noqa: E402

RULE = "zimbra-* packages of Section libs in the signed Packages of the suite, all versions"


def signed_packages(top, suite):
    """(text of the Packages of every component, SHA-256 and Date of the InRelease), checked as apt does."""
    inrelease = open(os.path.join(top, "InRelease"), "rb").read()
    work = tempfile.mkdtemp(prefix=".verif.")
    try:
        os.chmod(work, 0o700)
        text = apt.verify(inrelease, work)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    fields = dict(l.split(":", 1) for l in text.splitlines() if ":" in l and not l.startswith(" "))
    if fields.get("Suite", "").strip() != suite and fields.get("Codename", "").strip() != suite:
        raise ValueError("InRelease: suite %r, expected %r" % (fields.get("Suite", "").strip(), suite))
    hashes = apt.release_hashes(text)
    packages = ""
    for comp in fields.get("Components", "").split():
        for suffix in (".gz", ""):
            rel = comp + "/binary-amd64/Packages" + suffix
            if rel in hashes:
                data = open(os.path.join(top, rel), "rb").read()
                h, size = hashes[rel]
                if len(data) != size or hashlib.sha256(data).hexdigest() != h:
                    raise ValueError("%s does not match the InRelease" % rel)
                packages += (gzip.decompress(data) if suffix else data).decode() + "\n\n"
                break
        else:
            raise ValueError("%s/binary-amd64/Packages missing from the InRelease" % comp)
    return packages, {"sha256": hashlib.sha256(inrelease).hexdigest(), "date": fields.get("Date", "").strip()}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("suite")
    ap.add_argument("sortie")
    ap.add_argument("--base", default=apt.BASE)
    ap.add_argument("--depot", default="1010")
    ap.add_argument("--seulement", nargs="+")
    ap.add_argument("--cle", help=argparse.SUPPRESS)
    ap.add_argument("--empreinte", help=argparse.SUPPRESS)
    args = ap.parse_args()
    if bool(args.cle) != bool(args.empreinte):
        ap.error("--cle and --empreinte go together")
    base = args.base if args.base.endswith("/") else args.base + "/"
    os.makedirs(args.sortie, exist_ok=True)
    index_dir = os.path.join(args.sortie, "index")
    cmd = [sys.executable, "-I", os.path.join(MIROIR, "apt.py"), index_dir, "--base", base, "--depots", args.depot,
           "--suites", args.suite, "--index-seuls"]
    if args.cle:
        cmd += ["--cle", args.cle, "--empreinte", args.empreinte]
        apt.KEY, apt.FINGERPRINT = os.path.abspath(args.cle), args.empreinte.replace(" ", "").upper()
    got = subprocess.run(cmd, capture_output=True, text=True)
    if got.returncode:
        print("apt.py --index-seuls: failed\n" + (got.stdout + got.stderr).strip()[-800:])
        return 1
    try:
        packages, inrelease = signed_packages(os.path.join(index_dir, args.depot, "dists", args.suite), args.suite)
    except Exception as exc:
        print("index refused: %s" % exc)
        return 1
    chosen = [p for p in apt.stanzas(packages)
              if p.get("Package", "").startswith("zimbra-") and p.get("Section") == "libs"
              and (not args.seulement or p["Package"] in args.seulement)]
    files, failures = [], 0
    for p in sorted(chosen, key=lambda p: (p["Package"], p["Version"])):
        path, sha, size = apt.safe(p["Filename"]), p["SHA256"], int(p["Size"])
        name = "%s_%s_%s.deb" % (p["Package"], p["Version"].split(":", 1)[-1], p["Architecture"])
        target, url = os.path.join(args.sortie, name), base + args.depot + "/" + path
        if os.path.exists(target) and os.path.getsize(target) == size and apt.sha256_file(target) == sha:
            state = "already there"
        else:
            state = "redone" if os.path.exists(target) else "downloaded"
            try:
                apt.download(url, target, sha, size)
            except Exception as exc:
                state, failures = "FAIL " + str(exc)[:300], failures + 1
        files.append({"paquet": p["Package"], "version": p["Version"], "fichier": name, "sha256": sha, "taille": size,
                      "url": url, "etat": state})
    record = {"suite": args.suite, "depot": args.depot, "origine": base, "inrelease": inrelease, "regle": RULE,
              "fichiers": files}
    with open(os.path.join(args.sortie, "references.json.tmp"), "w", encoding="utf-8") as f:
        json.dump(record, f, ensure_ascii=False, indent=1)
    os.replace(os.path.join(args.sortie, "references.json.tmp"), os.path.join(args.sortie, "references.json"))
    count = {}
    for f in files:
        key = f["etat"] if not f["etat"].startswith("FAIL") else "FAIL"
        count[key] = count.get(key, 0) + 1
    print("%s %s: %d producer(s) in %d file(s), %.1f MB; %s" % (
        args.depot, args.suite, len({f["paquet"] for f in files}), len(files), sum(f["taille"] for f in files) / 1e6,
        ", ".join("%d %s" % (n, k) for k, n in sorted(count.items())) or "none"))
    for f in files:
        if f["etat"].startswith("FAIL"):
            print("  %s: %s" % (f["fichier"], f["etat"]))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
