#!/usr/bin/env python3
"""Mirror an upstream apt repository, binaries and sources, checking every byte against its signed Release.

    python3 outils/miroir/apt.py /srv/zcs-ng/miroir/apt [--depots 87,1000,1010,onlyoffice-1010]
                                 [--suites jammy,noble] [--sans-binaires] [--index-seuls] [--fils 4]

<dest>/<depot>/ is a copy of https://repo.zimbra.com/apt/<depot>/ that any static web server can serve as is:
apt still checks Zimbra's signature on it. The InRelease must be signed by the pinned key (outils/miroir/
zimbra-apt.asc, fingerprint below); each index must match the SHA-256 of the InRelease, each file the SHA-256
of its index.
A sync only adds:
- a file that exists here is never replaced; if upstream now gives other bytes for the same path, ours stays,
  theirs goes to <dest>/rejete/<stamp>/ (ALERTE: a published file never changes in a sane repository);
- the signed indexes of every run are kept in <dest>/<depot>/instantanes/<stamp>/, so any past state can be
  served again.
--index-seuls keeps the signed indexes only (InRelease, Packages, Sources) and fetches no file of the pool: what
outils/depot/controler.py reads to know upstream's names and versions.
Standard library and gpgv only. Appends what changed to <dest>/journal.jsonl.
"""

import argparse
import concurrent.futures
import datetime
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request

BASE = "https://repo.zimbra.com/apt/"
# Zimbra Packaging Services <packaging-devel@zimbra.com>; InRelease is signed by its subkey 5234D2B73B6996C7.
FINGERPRINT = "254F9170B966D193D6BAD300D5CEF8BF9BE6ED79"
KEY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "zimbra-apt.asc")
UA = {"User-Agent": "fluid-ng-miroir"}


def fetch(url, timeout=120):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=timeout) as r:
        return r.read()


def download(url, target, sha256, size):
    """Stream url into target.part, check size and SHA-256, then rename."""
    part = target + ".part"
    h, n = hashlib.sha256(), 0
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=300) as r, open(part, "wb") as f:
        for block in iter(lambda: r.read(1 << 20), b""):
            h.update(block)
            n += len(block)
            f.write(block)
    if n != size or h.hexdigest() != sha256:
        os.unlink(part)
        raise ValueError("%s : %d octets, sha256 %s, attendu %d, %s" % (url, n, h.hexdigest(), size, sha256))
    os.replace(part, target)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def dearmor(asc):
    """Binary OpenPGP key from an ASCII-armored one (gpgv wants a binary keyring)."""
    import base64
    lines = asc.decode().splitlines()
    body = lines[lines.index("") + 1:]
    body = [l for l in body if not l.startswith("-----") and not l.startswith("=")]
    return base64.b64decode("".join(body))


def verify(inrelease, workdir):
    """The signed text of an InRelease, once gpgv says it is signed by the pinned key."""
    head, sep, tail = inrelease.partition(b"-----END PGP SIGNATURE-----")
    if not inrelease.startswith(b"-----BEGIN PGP SIGNED MESSAGE-----") or not sep or tail.strip():
        raise ValueError("InRelease : du texte hors du bloc signé")
    keyring = os.path.join(workdir, "cle.gpg")
    if not os.path.exists(keyring):
        with open(keyring, "wb") as f:
            f.write(dearmor(open(KEY, "rb").read()))
    path = os.path.join(workdir, "InRelease")
    with open(path, "wb") as f:
        f.write(inrelease)
    # The text we parse is the one gpgv prints, what was signed, not what surrounds the signature.
    r = subprocess.run(["gpgv", "--homedir", workdir, "--status-fd", "2", "--keyring", keyring, "--output", "-", path],
                       capture_output=True, env={"LC_ALL": "C", "PATH": os.environ["PATH"]})
    status = r.stderr.decode(errors="replace")
    valid = [l.split() for l in status.splitlines() if l.startswith("[GNUPG:] VALIDSIG ")]
    # VALIDSIG <signing key fpr> ... <primary key fpr>: the primary is the last field
    if r.returncode or len(valid) != 1 or valid[0][-1] != FINGERPRINT:
        raise ValueError("signature refusée : %s" % status.strip()[-300:])
    return r.stdout.decode()


def release_hashes(text):
    hashes, on = {}, False
    for line in text.splitlines():
        if line.startswith("SHA256:"):
            on = True
        elif on and line.startswith(" "):
            h, size, name = line.split()
            hashes[name] = (h, int(size))
        else:
            on = False
    return hashes


def stanzas(text):
    for block in text.split("\n\n"):
        fields, last = {}, None
        for line in block.splitlines():
            if line.startswith((" ", "\t")) and last:
                fields[last] += "\n" + line.strip()
            elif ":" in line:
                last, _, value = line.partition(":")
                fields[last] = value.strip()
        if fields:
            yield fields


def index(base, rel, hashes, name):
    """An index file (Packages, Sources), from its .gz, checked against the Release."""
    for suffix in (".gz", ""):
        if rel + name + suffix in hashes:
            h, size = hashes[rel + name + suffix]
            data = fetch(base + name + suffix)
            if len(data) != size or hashlib.sha256(data).hexdigest() != h:
                raise ValueError("%s%s ne correspond pas au Release" % (name, suffix))
            return (gzip.decompress(data) if suffix else data).decode(), name + suffix, data
    raise ValueError("%s absent du Release" % name)


def safe(path):
    """A pool path from an index, refused if it could leave the mirror."""
    norm = os.path.normpath(path)
    if norm != path or not norm.startswith("pool/") or ".." in norm.split("/") or "\\" in norm:
        raise ValueError("chemin refusé dans un index : %r" % path)
    return norm


def files_of(packages, sources):
    """(path in the pool, sha256, size) of every file the indexes list."""
    out = {}
    for p in stanzas(packages or ""):
        out[safe(p["Filename"])] = (p["SHA256"], int(p["Size"]))
    for s in stanzas(sources or ""):
        for line in s.get("Checksums-Sha256", "").splitlines():
            if line.strip():
                h, size, name = line.split()
                out[safe(s["Directory"] + "/" + name)] = (h, int(size))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("dest")
    ap.add_argument("--base", default=BASE)
    ap.add_argument("--depots", default="87,1000,1010,onlyoffice-1010")
    ap.add_argument("--suites", default="jammy,noble")
    ap.add_argument("--sans-binaires", action="store_true", help="seulement les paquets sources")
    ap.add_argument("--index-seuls", action="store_true", help="les index signés, aucun fichier du pool")
    ap.add_argument("--cle", help=argparse.SUPPRESS)  # essays only: another key than Zimbra's, and its
    ap.add_argument("--empreinte", help=argparse.SUPPRESS)  # primary fingerprint
    ap.add_argument("--fils", type=int, default=4)
    args = ap.parse_args()
    if args.cle or args.empreinte:
        if not (args.cle and args.empreinte):
            ap.error("--cle et --empreinte vont ensemble")
        global KEY, FINGERPRINT
        KEY, FINGERPRINT = os.path.abspath(args.cle), args.empreinte.replace(" ", "").upper()
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    os.makedirs(args.dest, exist_ok=True)
    work = tempfile.mkdtemp(prefix=".travail.", dir=args.dest)
    os.chmod(work, 0o700)
    events, todo = [], {}
    try:
        for depot in args.depots.split(","):
            for suite in args.suites.split(","):
                url = "%s%s/dists/%s/" % (args.base, depot, suite)
                try:
                    inrelease = fetch(url + "InRelease")
                    text = verify(inrelease, work)
                except Exception as exc:
                    events.append({"depot": depot, "suite": suite, "evenement": "ÉCHEC InRelease", "erreur": str(exc)[:400]})
                    continue
                hashes = release_hashes(text)
                comps = [l.split(":", 1)[1].split() for l in text.splitlines() if l.startswith("Components:")][0]
                snap = os.path.join(args.dest, depot, "instantanes", stamp, suite)
                os.makedirs(snap, exist_ok=True)
                saved = {"InRelease": inrelease}
                packages = sources = ""
                for comp in comps:
                    try:
                        if not args.sans_binaires:
                            p, name, raw = index(url + comp + "/binary-amd64/", comp + "/binary-amd64/", hashes, "Packages")
                            packages += p + "\n\n"
                            saved[comp + "/binary-amd64/" + name] = raw
                        s, name, raw = index(url + comp + "/source/", comp + "/source/", hashes, "Sources")
                        sources += s + "\n\n"
                        saved[comp + "/source/" + name] = raw
                    except Exception as exc:
                        events.append({"depot": depot, "suite": suite, "evenement": "ÉCHEC index", "erreur": str(exc)[:400]})
                try:
                    listed = files_of(packages, sources)
                except Exception as exc:
                    events.append({"depot": depot, "suite": suite, "evenement": "ÉCHEC index", "erreur": str(exc)[:400]})
                    continue
                # The signed indexes, kept for this run, then served as the current state of the mirror.
                for top in (snap, os.path.join(args.dest, depot, "dists", suite)):
                    for rel, data in saved.items():
                        os.makedirs(os.path.dirname(os.path.join(top, rel)), exist_ok=True)
                        with open(os.path.join(top, rel) + ".tmp", "wb") as f:
                            f.write(data)
                        os.replace(os.path.join(top, rel) + ".tmp", os.path.join(top, rel))
                for path, (h, size) in listed.items():
                    if not args.index_seuls:
                        todo[(depot, path)] = (h, size)
                events.append({"depot": depot, "suite": suite, "evenement": "index vérifiés", "fichiers": len(listed)})

        def one(item):
            (depot, path), (h, size) = item
            target = os.path.join(args.dest, depot, path)
            if os.path.exists(target):
                if os.path.getsize(target) == size and sha256_file(target) == h:
                    return None
                quarantine = os.path.join(args.dest, "rejete", stamp, depot, path)
                os.makedirs(os.path.dirname(quarantine), exist_ok=True)
                download(args.base + depot + "/" + path, quarantine, h, size)
                return {"depot": depot, "fichier": path, "evenement": "ALERTE notre copie diffère de l'index signé de l'amont, la sienne gardée à part",
                        "garde": quarantine, "sha256": h}
            os.makedirs(os.path.dirname(target), exist_ok=True)
            download(args.base + depot + "/" + path, target, h, size)
            return {"depot": depot, "fichier": path, "evenement": "nouveau", "sha256": h, "taille": size}

        total = sum(s for _, s in todo.values())
        print("%d fichiers listés, %.1f Go" % (len(todo), total / 1e9), flush=True)
        done = 0
        with concurrent.futures.ThreadPoolExecutor(args.fils) as pool:
            futures = {pool.submit(one, item): item for item in todo.items()}
            for fut in concurrent.futures.as_completed(futures):
                (depot, path), (h, size) = futures[fut]
                try:
                    e = fut.result()
                except Exception as exc:
                    e = {"depot": depot, "fichier": path, "evenement": "ÉCHEC", "erreur": str(exc)[:400]}
                if e:
                    events.append(e)
                    if e["evenement"] != "nouveau":
                        print("%s %s : %s" % (depot, path, e["evenement"]), flush=True)
                done += 1
                if done % 100 == 0:
                    print("%d/%d" % (done, len(todo)), flush=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    with open(os.path.join(args.dest, "journal.jsonl"), "a") as f:
        for e in events:
            f.write(json.dumps(dict(e, passe=stamp), ensure_ascii=False) + "\n")
    bad = [e for e in events if any(w in e["evenement"] for w in ("ALERTE", "ÉCHEC"))]
    new = [e for e in events if e["evenement"] == "nouveau"]
    print("\npasse %s : %d nouveaux fichiers (%.1f Go), %d alerte(s) ou échec(s)" % (
        stamp, len(new), sum(e["taille"] for e in new) / 1e9, len(bad)))
    for e in bad:
        print("  %s %s %s %s" % (e["depot"], e.get("suite", ""), e.get("fichier", ""), e["evenement"]))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
