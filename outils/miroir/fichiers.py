#!/usr/bin/env python3
"""Mirror the isolated files the build takes outside git and apt (bootstrap jars, binaries, databases).

    python3 outils/miroir/fichiers.py /srv/zcs-ng/miroir/fichiers [--liste outils/miroir/fichiers.json]
                                      [--git /srv/zcs-ng/miroir/git]

Each file lands in <dest>/<chemin> and is never replaced. A file listed with a sha256 must match it. A file
listed without one is pinned on first sight, in <dest>/epingles.json, and must match that pin afterwards: report
the pin into fichiers.json so it is reviewed. If upstream now serves other bytes, ours stays, theirs goes to
<dest>/rejete/<stamp>/ (ALERTE); --reverifier asks upstream again for what we already hold.
An entry with "git" and "commit" instead of "url" is the uncompressed git archive of that commit (with "prefixe"):
made from our git mirror (outils/miroir/git.py) with --git, else from a fresh clone of its URL. git checks every
object against the commit; the sha256 then also pins git's tar output, which does not depend on its version.
Standard library and git only.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
# Same rule as outils/miroir/git.py: a plain name, and an URL rebuilt from it.
NAME = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]*$")
COMMIT = re.compile(r"^[0-9a-f]{40}$")
GIT_ENV = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ASKPASS="/bin/false", LC_ALL="C")
# No user or system configuration when archiving: core.autocrlf, core.attributesFile or tar.umask would change
# the archive.
ARCHIVE_ENV = dict(GIT_ENV, GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)


def github_repo(url):
    """(owner, name) of https://github.com/<owner>/<name>.git, refused unless the URL is exactly that."""
    parts = (url or "").split("/")
    if len(parts) == 5 and parts[:3] == ["https:", "", "github.com"] and parts[4].endswith(".git"):
        owner, name = parts[3], parts[4][:-len(".git")]
        if all(NAME.match(p) and ".." not in p for p in (owner, name)) and not name.endswith(".git") and \
                url == "https://github.com/%s/%s.git" % (owner, name):
            return owner, name
    raise ValueError("dépôt git refusé : %r" % url)


def git_archive(e, target, mirror=None):
    """Write the git archive an entry pins to target.part; returns (part, sha256)."""
    owner, name = github_repo(e.get("git"))
    commit, prefix = e.get("commit", ""), e.get("prefixe", "")
    if not COMMIT.match(commit):
        raise ValueError("commit refusé : %r" % commit)
    if prefix and not (prefix.endswith("/") and NAME.match(prefix[:-1]) and ".." not in prefix):
        raise ValueError("préfixe refusé : %r" % prefix)
    part = target + ".part"
    with tempfile.TemporaryDirectory(prefix=".git-archive.") as tmp:
        if mirror:
            repo = os.path.join(os.path.abspath(mirror), owner, name + ".git")
            if not os.path.isdir(repo):
                raise ValueError("%s/%s absent du miroir git %s" % (owner, name, mirror))
        else:
            repo = os.path.join(tmp, name + ".git")
            r = subprocess.run(["git", "-c", "transfer.fsckObjects=true", "clone", "-q", "--bare", e["git"], repo],
                               capture_output=True, text=True, env=GIT_ENV)
            if r.returncode:
                raise ValueError("clone de %s : %s" % (e["git"], r.stderr.strip()[-300:]))
        r = subprocess.run(["git", "-C", repo, "rev-parse", "--verify", "--quiet", commit + "^{commit}"],
                           capture_output=True, text=True, env=ARCHIVE_ENV)
        if r.stdout.strip() != commit:
            raise ValueError("commit %s absent de %s/%s %s" % (commit, owner, name, r.stderr.strip()[-200:]))
        with open(part, "wb") as f:
            r = subprocess.run(["git", "-C", repo, "archive", "--format=tar", "--prefix=" + prefix, commit],
                               stdout=f, stderr=subprocess.PIPE, env=ARCHIVE_ENV)
        if r.returncode:
            os.unlink(part)
            raise ValueError("git archive %s : %s" % (commit, r.stderr.decode(errors="replace").strip()[-300:]))
    return part, sha256_file(part)


def origin(e):
    return e.get("url") or "%s@%s" % (e.get("git"), e.get("commit"))


def fetch(e, target, git_mirror=None):
    if e.get("git"):
        return git_archive(e, target, git_mirror)
    return get(e["url"], target)


def get(url, target):
    part = target + ".part"
    h = hashlib.sha256()
    req = urllib.request.Request(url, headers={"User-Agent": "fluid-ng-miroir"})
    with urllib.request.urlopen(req, timeout=300) as r, open(part, "wb") as f:
        for block in iter(lambda: r.read(1 << 20), b""):
            h.update(block)
            f.write(block)
    return part, h.hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("dest")
    ap.add_argument("--liste", default=os.path.join(HERE, "fichiers.json"))
    ap.add_argument("--reverifier", action="store_true", help="redemander à l'amont même ce qu'on a déjà")
    ap.add_argument("--git", help="notre miroir git (outils/miroir/git.py), pour les entrées « git »")
    args = ap.parse_args()
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    entries = json.load(open(args.liste))["fichiers"]
    pins_file = os.path.join(args.dest, "epingles.json")
    pins = json.load(open(pins_file)) if os.path.exists(pins_file) else {}
    events = []
    for e in entries:
        rel = os.path.normpath(e["chemin"])
        if rel.startswith(("/", "..")) or ".." in rel.split("/"):
            events.append({"chemin": e["chemin"], "evenement": "ÉCHEC chemin refusé"})
            continue
        target = os.path.join(args.dest, rel)
        want = e.get("sha256") or pins.get(rel, {}).get("sha256")
        if os.path.exists(target):
            have = sha256_file(target)
            if want and have != want:
                events.append({"chemin": rel, "evenement": "ALERTE notre copie ne correspond pas à l'épingle", "sha256": have})
                continue
            if not want:
                pins[rel] = {"sha256": have, "vu": stamp, "url": origin(e)}
            if not args.reverifier:
                events.append({"chemin": rel, "evenement": "déjà là", "sha256": have})
                continue
            # Ask upstream again: if it now serves other bytes, that is worth knowing.
        os.makedirs(os.path.dirname(target), exist_ok=True)
        try:
            part, got = fetch(e, target, args.git)
        except Exception as exc:
            events.append({"chemin": rel, "evenement": "ÉCHEC téléchargement" if not os.path.exists(target)
                           else "amont injoignable, notre copie reste", "erreur": str(exc)[:300]})
            continue
        want = want or pins.get(rel, {}).get("sha256")
        if os.path.exists(target):
            if got == sha256_file(target):
                os.unlink(part)
                events.append({"chemin": rel, "evenement": "inchangé", "sha256": got})
            else:
                quarantine = os.path.join(args.dest, "rejete", stamp, rel)
                os.makedirs(os.path.dirname(quarantine), exist_ok=True)
                os.replace(part, quarantine)
                events.append({"chemin": rel, "evenement": "ALERTE l'amont sert d'autres octets, gardés à part",
                               "sha256": got, "garde": quarantine})
        elif want and got != want:
            quarantine = os.path.join(args.dest, "rejete", stamp, rel)
            os.makedirs(os.path.dirname(quarantine), exist_ok=True)
            os.replace(part, quarantine)
            events.append({"chemin": rel, "evenement": "ALERTE empreinte différente de l'épingle", "sha256": got,
                           "attendu": want, "garde": quarantine})
        else:
            os.replace(part, target)
            if not want:
                pins[rel] = {"sha256": got, "vu": stamp, "url": origin(e)}
            events.append({"chemin": rel, "evenement": "nouveau" + ("" if want else ", épinglé au premier vu"),
                           "sha256": got, "taille": os.path.getsize(target)})
    with open(pins_file + ".tmp", "w") as f:
        json.dump(pins, f, indent=1, sort_keys=True)
    os.replace(pins_file + ".tmp", pins_file)
    with open(os.path.join(args.dest, "journal.jsonl"), "a") as f:
        for ev in events:
            f.write(json.dumps(dict(ev, passe=stamp), ensure_ascii=False) + "\n")
    for ev in events:
        print("%-80s %s %s" % (ev["chemin"], ev["evenement"], ev.get("sha256", "")[:16]))
    bad = [ev for ev in events if any(w in ev["evenement"] for w in ("ALERTE", "ÉCHEC"))]
    print("\npasse %s : %d fichiers, %d alerte(s) ou échec(s)" % (stamp, len(events), len(bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
