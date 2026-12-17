#!/usr/bin/env python3
"""Mirror every public repository of an upstream GitHub organisation, without ever losing what we hold.

    python3 outils/miroir/git.py /srv/zcs-ng/miroir/git [--org Zimbra] [--depots zm-build,packages] [--fils 4]
                                 [--pause 2] [--reprises 2] [--attente 300]
    python3 outils/miroir/git.py /srv/zcs-ng/miroir/git --isoles nviennot/nginx-tcp-keepalive[,<owner>/<name>...]

Each repository becomes <dest>/<org>/<name>.git, a bare repository whose branches and tags are the upstream ones.
--isoles mirrors only the repositories named, owned by a user or an organisation, without listing anything: each
becomes <dest>/<owner>/<name>.git, under the same rules; owner and name must be plain names, and the URL is
rebuilt from them.
A sync only adds:
- a new branch or tag is created, a fast-forward is applied;
- a force-pushed branch or a moved tag is NOT applied: ours stays, and the upstream object is kept under
  refs/fluid-ng/rejete/<stamp>/... for review (ALERT: rewriting published history is how a source gets poisoned);
  those kept before the renaming stay under refs/zcsng/rejete/<stamp>/..., as published, and are read as well;
- a branch, tag or repository deleted upstream stays here.
Every run appends what changed to <dest>/journal.jsonl and keeps the org listing in <dest>/<org>.depots.json.
Each repository is left ready to be served read-only by a static web server (git update-server-info); the
quarantined refs/fluid-ng/rejete/* and refs/zcsng/rejete/* are published too, which is the point: anyone can see what
upstream rewrote.
GitHub limits anonymous clones from one address (seen: after ~160 clones in 6 min, the next ones fail with
"could not read Username"): --pause spaces the repositories of each thread, and the failed ones are tried again
at the end of the pass, --reprises times, --attente seconds apart. git never prompts for credentials here.
Standard library only; needs git >= 2.41 (fetch --porcelain).
"""

import argparse
import concurrent.futures
import datetime
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

API = "https://api.github.com/orgs/%s/repos?per_page=100&type=public&page=%d"
# The quarantine. The refs kept before the renaming, under the former prefix, stay as they are and are read for ever:
# published history is neither erased nor replaced, the mirror's rule.
REJETE = "refs/fluid-ng/rejete/"
REJETE_AVANT = "refs/zcsng/rejete/"
NAME = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]*$")


def checked(org, entry):
    """A listed repository, refused unless its name is a plain name and its URL the one we expect: the listing
    comes from the network, and both end up in a path and in a git command."""
    name = entry.get("name", "")
    if not NAME.match(name) or name.endswith(".git") or ".." in name:
        raise ValueError("name refused: %r" % name)
    url = "https://github.com/%s/%s.git" % (org, name)
    if entry.get("clone_url") != url:
        raise ValueError("%s: clone_url %r, expected %r" % (name, entry.get("clone_url"), url))
    return name, url


def isolated(spec):
    """A repository named by hand, <owner>/<name>: the owner ends up in a path too, so it follows the same rule."""
    owner, sep, name = spec.partition("/")
    if not sep or not NAME.match(owner) or ".." in owner:
        raise ValueError("repository refused: %r" % spec)
    name, url = checked(owner, {"name": name, "clone_url": "https://github.com/%s/%s.git" % (owner, name)})
    return {"owner": owner, "name": name, "clone_url": url, "default_branch": None}


def remote_head(path):
    """The branch upstream's HEAD points to, for a repository we did not list (no default_branch)."""
    r = git(path, "ls-remote", "--symref", "origin", "HEAD", check=False)
    for line in r.stdout.splitlines():
        if line.startswith("ref: refs/heads/") and line.endswith("\tHEAD"):
            return line[len("ref: refs/heads/"):-len("\tHEAD")]
    return None


def listing(org):
    """(repositories, refused entries) of an organisation."""
    repos, refused, page = [], [], 1
    while True:
        req = urllib.request.Request(API % (org, page), headers={"Accept": "application/vnd.github+json",
                                                               "User-Agent": "fluid-ng-miroir"})
        with urllib.request.urlopen(req, timeout=60) as r:
            batch = json.load(r)
        if not batch:
            return repos, refused
        for b in batch:
            try:
                name, url = checked(org, b)
            except ValueError as exc:
                refused.append(str(exc)[:300])
                continue
            repos.append({"name": name, "clone_url": url, "fork": b["fork"], "archived": b["archived"],
                          "pushed_at": b["pushed_at"], "default_branch": b["default_branch"]})
        page += 1


ENV = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ASKPASS="/bin/false", LC_ALL="C")


def git(repo, *args, check=True):
    return subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True, check=check, env=ENV)


def sync(dest, repo, stamp):
    """Fetch one repository; returns the list of events."""
    path = os.path.join(dest, repo["owner"], repo["name"] + ".git")
    events = []
    if not os.path.isdir(path):
        subprocess.run(["git", "init", "-q", "--bare", path], check=True, env=ENV)
        git(path, "remote", "add", "origin", repo["clone_url"])
        events.append({"evenement": "new repository"})
    # Every pass, so that a repository cloned another way (git clone --mirror) gets the same rules.
    git(path, "remote", "set-url", "origin", repo["clone_url"])
    git(path, "config", "--unset-all", "remote.origin.fetch", check=False)
    git(path, "config", "--unset-all", "remote.origin.mirror", check=False)
    git(path, "config", "remote.origin.tagOpt", "--no-tags")
    git(path, "config", "gc.auto", "0")
    git(path, "config", "fetch.fsckObjects", "true")
    for legacy in ("zeroPaddedFilemode", "badTimezone", "missingSpaceBeforeDate"):  # old commits, harmless
        git(path, "config", "fetch.fsck." + legacy, "ignore")
    # No '+': git refuses a non fast-forward or a tag that moves, and reports it as '!'. No --prune.
    r = git(path, "fetch", "--porcelain", "--no-prune", "--no-tags", "origin",
            "refs/heads/*:refs/heads/*", "refs/tags/*:refs/tags/*", check=False)
    kept = set(git(path, "for-each-ref", "--format=%(objectname) %(refname)", REJETE, REJETE_AVANT).stdout.split("\n"))
    kept = {(l.split(" ")[0], l.split(" ")[1].split("/", 4)[4]) for l in kept if l}
    rejected, refused = [], 0
    for line in r.stdout.splitlines():
        flag, old, new, ref = line[0], *line[2:].split(" ", 2)
        if flag in "=":
            continue
        refused += flag == "!"
        if flag == "!" and (new, ref[len("refs/"):]) in kept:
            events.append({"ref": ref, "evenement": "still rewritten upstream, already reported", "apres": new})
            continue
        if flag == "!":
            rejected.append(ref)
        events.append({"ref": ref, "drapeau": flag, "avant": old, "apres": new})
    for ref in rejected:
        keep = REJETE + "%s/%s" % (stamp, ref[len("refs/"):])
        k = git(path, "fetch", "--no-tags", "origin", "+%s:%s" % (ref, keep), check=False)
        events.append({"ref": ref, "evenement": "ALERT rewritten upstream, kept apart", "garde": keep,
                       "ok": k.returncode == 0})
    if r.returncode and not refused:
        events.append({"evenement": "FAIL fetch", "erreur": r.stderr.strip()[-400:]})
    head = repo.get("default_branch") or remote_head(path)
    if head and git(path, "show-ref", "--verify", "--quiet", "refs/heads/" + head, check=False).returncode == 0:
        git(path, "symbolic-ref", "HEAD", "refs/heads/" + head)
    # Lets a static web server publish the mirror (git's "dumb" HTTP): info/refs and objects/info/packs.
    git(path, "update-server-info", check=False)
    return [dict(e, depot=repo["name"], org=repo["owner"]) for e in events]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("dest")
    ap.add_argument("--org", default="Zimbra")
    ap.add_argument("--depots", help="only these repositories, comma-separated")
    ap.add_argument("--fils", type=int, default=4)
    ap.add_argument("--pause", type=float, default=2, help="seconds between two repositories of the same thread")
    ap.add_argument("--reprises", type=int, default=2, help="retries of failed repositories, at the end of the pass")
    ap.add_argument("--attente", type=float, default=300, help="seconds before each retry")
    ap.add_argument("--isoles", help="only these <owner>/<name> repositories, comma-separated, without listing")
    args = ap.parse_args()
    if args.isoles and args.depots:
        ap.error("--isoles and --depots exclude each other")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    os.makedirs(args.dest, exist_ok=True)
    events = []
    if args.isoles:
        repos = []
        for spec in args.isoles.split(","):
            try:
                repos.append(isolated(spec))
            except ValueError as exc:
                events.append({"depot": "?", "evenement": "ALERT isolated repository refused",
                               "erreur": str(exc)[:300]})
    else:
        repos, refused = listing(args.org)
        known_file = os.path.join(args.dest, args.org + ".depots.json")
        known = json.load(open(known_file)) if os.path.exists(known_file) else {}
        for r in repos:
            known[r["name"]] = dict(r, vu=stamp)
        gone = sorted(n for n, r in known.items() if r["vu"] != stamp)
        with open(known_file + ".tmp", "w") as f:
            json.dump(known, f, indent=1, sort_keys=True)
        os.replace(known_file + ".tmp", known_file)
        repos = [dict(r, owner=args.org) for r in repos]
        if args.depots:
            wanted = set(args.depots.split(","))
            repos = [r for r in repos if r["name"] in wanted]
        events += [{"depot": n, "evenement": "gone upstream, kept here"} for n in gone]
        events += [{"depot": "?", "evenement": "ALERT entry of the upstream listing refused", "erreur": r}
                   for r in refused]
    for owner in {r["owner"] for r in repos}:
        os.makedirs(os.path.join(args.dest, owner), exist_ok=True)

    def paced(repo):
        try:
            return sync(args.dest, repo, stamp)
        finally:
            time.sleep(args.pause)

    todo = repos
    for attempt in range(args.reprises + 1):
        if attempt:
            print("retry %d of %d failed repository(ies), in %ds" % (attempt, len(todo), args.attente), flush=True)
            time.sleep(args.attente)
        failed = []
        with concurrent.futures.ThreadPoolExecutor(args.fils) as pool:
            futures = {pool.submit(paced, r): r for r in todo}
            for fut in concurrent.futures.as_completed(futures):
                name, owner = futures[fut]["name"], futures[fut]["owner"]
                try:
                    got = fut.result()
                except Exception as exc:  # one repository must not stop the others
                    got = [{"depot": name, "org": owner, "evenement": "FAIL", "erreur": repr(exc)[:400]}]
                fetch_failed = any(e.get("evenement", "").startswith("FAIL") for e in got)
                if fetch_failed and attempt < args.reprises:
                    failed.append(futures[fut])
                    got = [e for e in got if not e.get("evenement", "").startswith("FAIL")]
                    got.append({"depot": name, "org": owner, "evenement": "failed, retried at the end of the pass"})
                events += got
                alerts = [e for e in got if "ALERT" in e.get("evenement", "") or "FAIL" in e.get("evenement", "")]
                news = [e for e in got if "drapeau" in e]
                print("%-40s %4d ref(s) changed%s" % (owner + "/" + name if args.isoles else name, len(news),
                                                       "; " + (alerts or got)[-1]["evenement"]
                                                       if alerts or fetch_failed else ""), flush=True)
        if not failed:
            break
        todo = failed
    with open(os.path.join(args.dest, "journal.jsonl"), "a") as f:
        for e in events:
            f.write(json.dumps(dict(e, passe=stamp, org=e.get("org") or ("?" if args.isoles else args.org)),
                               ensure_ascii=False) + "\n")
    bad = [e for e in events if any(w in e.get("evenement", "") for w in ("ALERT", "FAIL"))]
    gone = [e for e in events if e.get("evenement", "").startswith("gone")]
    print("\npass %s: %d repositories, %d changes, %d alert(s) or failure(s), %d gone" % (
        stamp, len(repos), len(events), len(bad), len(gone)))
    for e in bad:
        where = e.get("org", "") + "/" + e["depot"] if args.isoles and "org" in e else e["depot"]
        print("  %s %s %s%s" % (where, e.get("ref", ""), e["evenement"],
                                ": " + e["erreur"][:100] if e["depot"] == "?" else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
