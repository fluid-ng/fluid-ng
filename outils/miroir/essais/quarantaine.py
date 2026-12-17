#!/usr/bin/env python3
"""Tests of the quarantine of outils/miroir/git.py: a branch force-pushed or a tag moved upstream stays ours, the
upstream object is kept apart under refs/fluid-ng/rejete/<stamp>/..., reported once, and published. The refs kept
before the renaming, under refs/zcsng/rejete/, stay as they are and are read as well: published history is neither
erased nor replaced. No network: the upstream is a bare repository in a temporary directory (file:// URL).

    python3 -I outils/miroir/essais/quarantaine.py

Needs git >= 2.41 (fetch --porcelain), as git.py does. One line per case, "ok ..." or "FAIL ...", then
"quarantaine : N ok, M FAIL"; code 0 only without FAIL."""
import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile

ICI = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("miroir_git", ICI.parent / "git.py")
mg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mg)

ENV = dict(os.environ, GIT_AUTHOR_NAME="e", GIT_AUTHOR_EMAIL="e@e", GIT_COMMITTER_NAME="e", GIT_COMMITTER_EMAIL="e@e",
           GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null", LC_ALL="C")
ok = ko = 0


def check(label, good, detail=""):
    global ok, ko
    print(("ok " if good else "FAIL ") + label + ("" if good else " : " + str(detail)[:400]))
    if good:
        ok += 1
    else:
        ko += 1


def git(*a, cwd=None):
    r = subprocess.run(["git", *map(str, a)], cwd=cwd, env=ENV, capture_output=True, text=True)
    if r.returncode:
        sys.exit("git %s : %s" % (" ".join(map(str, a)), r.stderr))
    return r.stdout.strip()


def refs(path, prefix):
    """{refname: object} under a prefix."""
    out = git("--git-dir", path, "for-each-ref", "--format=%(refname) %(objectname)", prefix)
    return dict(line.split(" ") for line in out.splitlines())


def said(events, what):
    """The refs of the events that say what."""
    return sorted(e["ref"] for e in events if e.get("evenement") == what)


with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t)
    up = t / "amont.git"
    git("init", "-q", "--bare", "-b", "main", up)
    w = t / "travail"
    git("init", "-q", "-b", "main", w)
    (w / "f").write_text("1")
    git("add", "f", cwd=w)
    git("commit", "-q", "-m", "un", cwd=w)
    c1 = git("rev-parse", "HEAD", cwd=w)
    git("tag", "v1", cwd=w)
    git("push", "-q", up, "main", "v1", cwd=w)
    repo = {"owner": "Zimbra", "name": "zm-essai", "clone_url": "file://%s" % up, "default_branch": "main"}

    # Two mirrors of the same upstream: the first one meets the rewrite with the new tool, the second one has already
    # kept it under the former prefix, as the tool did before the renaming.
    d1, d2 = t / "miroir", t / "miroir-avant"
    mg.sync(str(d1), repo, "20261221T000000Z")
    mg.sync(str(d2), repo, "20261221T000000Z")
    m1, m2 = d1 / "Zimbra" / "zm-essai.git", d2 / "Zimbra" / "zm-essai.git"
    check("first pass: main and v1 as upstream", refs(m1, "refs/heads/") == {"refs/heads/main": c1}
          and refs(m1, "refs/tags/") == {"refs/tags/v1": c1}, refs(m1, "refs/"))

    # Upstream rewrites: main force-pushed to a commit that does not descend from c1, v1 moved there.
    git("checkout", "-q", "--orphan", "autre", cwd=w)
    (w / "f").write_text("2")
    git("add", "f", cwd=w)
    git("commit", "-q", "-m", "deux", cwd=w)
    c2 = git("rev-parse", "HEAD", cwd=w)
    git("tag", "-f", "v1", cwd=w)
    git("push", "-q", "--force", up, "autre:main", "v1", cwd=w)

    ev = mg.sync(str(d1), repo, "20261221T010000Z")
    want = {"refs/fluid-ng/rejete/20261221T010000Z/heads/main": c2, "refs/fluid-ng/rejete/20261221T010000Z/tags/v1": c2}
    check("rewritten upstream: main and v1 stay ours", refs(m1, "refs/heads/") == {"refs/heads/main": c1}
          and refs(m1, "refs/tags/") == {"refs/tags/v1": c1}, refs(m1, "refs/"))
    check("rewritten upstream: kept apart under refs/fluid-ng/rejete/<stamp>/", refs(m1, "refs/fluid-ng/") == want,
          refs(m1, "refs/"))
    check("rewritten upstream: nothing written under refs/zcsng/rejete/", refs(m1, "refs/zcsng/rejete/") == {},
          refs(m1, "refs/"))
    gardes = sorted(e.get("garde", "") for e in ev if e.get("evenement") == "ALERT rewritten upstream, kept apart"
                    and e.get("ok"))
    check("rewritten upstream: one alert per ref, naming where it is kept", gardes == sorted(want), ev)
    ev = mg.sync(str(d1), repo, "20261221T020000Z")
    check("next pass: already reported, nothing kept again",
          said(ev, "still rewritten upstream, already reported") == ["refs/heads/main", "refs/tags/v1"]
          and refs(m1, "refs/fluid-ng/") == want and not said(ev, "ALERT rewritten upstream, kept apart"), ev)
    info = (m1 / "info" / "refs").read_text()
    check("the quarantine is published (info/refs)", all(r in info for r in want), info)

    # The second mirror: what the tool kept before the renaming, under the former prefix.
    avant = {"refs/zcsng/rejete/20261201T000000Z/heads/main": c2, "refs/zcsng/rejete/20261201T000000Z/tags/v1": c2}
    for r in avant:
        git("--git-dir", m2, "fetch", "-q", "--no-tags", "file://%s" % up, "+refs/%s:%s" % (r.split("/", 4)[4], r))
    ev = mg.sync(str(d2), repo, "20261221T030000Z")
    check("kept before the renaming: read, already reported",
          said(ev, "still rewritten upstream, already reported") == ["refs/heads/main", "refs/tags/v1"]
          and not said(ev, "ALERT rewritten upstream, kept apart"), ev)
    check("kept before the renaming: left as published, nothing kept again under the new prefix",
          refs(m2, "refs/zcsng/rejete/") == avant and refs(m2, "refs/fluid-ng/") == {}, refs(m2, "refs/"))
    check("kept before the renaming: main and v1 stay ours", refs(m2, "refs/heads/") == {"refs/heads/main": c1}
          and refs(m2, "refs/tags/") == {"refs/tags/v1": c1}, refs(m2, "refs/"))
    info = (m2 / "info" / "refs").read_text()
    check("kept before the renaming: still published (info/refs)", all(r in info for r in avant), info)

print("quarantaine : %d ok, %d FAIL" % (ok, ko))
sys.exit(1 if ko else 0)
