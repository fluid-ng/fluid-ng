#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Guard before a GA: no branch that a review found CONFORME stays outside the line without a written word.

Usage: python3 -I outils/depot/branches-non-jointes.py <line> <register> [--remote <name>]

<line>      the ref of the line the GA is built on (for example origin/fluid-ng/ga153).
<register>  a text file, one branch per line, fields separated by « | » (« # » opens a comment line):
              <branch> | joined                 the branch is in the line: `git log --cherry-pick --right-only <line>...<branch>` is empty
              <branch> | taken | <commit>       its content entered the line under another form (renumbered patches, merged by hand):
                                                <commit> must be an ancestor of the line: that is all the tool proves, the
                                                author names the commit that carries the content of the branch
              <branch> | set aside | <reason>   not in this GA, and it says why in writing (the GA that takes it, or the decision)
            The branch is resolved as given (`origin/x`, `priv/y`, `local-name`): fetch every remote first.
--remote    lists, as a notice that never fails, the branches of that remote that carry commits the line does not have and that
            the register does not name: the register is fed by the review (docs/fabrication.md, step 0c); this is the net
            under it, not a proof.

Exit code 0 when every line of the register passes; 1 otherwise. Nothing is written.
"""
import subprocess
import sys


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True)


def absents(line, branch):
    r = git("log", "--cherry-pick", "--right-only", "--no-merges", "--format=%h %s", "%s...%s" % (line, branch))
    return r.returncode, [l for l in r.stdout.splitlines() if l]


def main(argv):
    remote = None
    if "--remote" in argv:
        i = argv.index("--remote")
        if i + 1 >= len(argv):
            print("FAIL --remote needs the name of a remote"); return 2
        remote = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    if len(argv) != 2:
        print(__doc__.split("\n\n")[0]); return 2
    line, register = argv
    if git("rev-parse", "--verify", "-q", line + "^{commit}").returncode:
        print("FAIL the line %s does not exist" % line); return 1
    fail = 0
    named = set()
    for n, raw in enumerate(open(register, encoding="utf-8"), 1):
        text = raw.strip()
        if not text or text.startswith("#"):
            continue
        f = [x.strip() for x in text.split("|")]
        if len(f) < 2:
            print("FAIL register line %d: « %s » is not « branch | state [| word] »" % (n, text)); fail = 1; continue
        branch, state, word = f[0], f[1], (f[2] if len(f) > 2 else "")
        named.add(branch)
        if git("rev-parse", "--verify", "-q", branch + "^{commit}").returncode:
            print("FAIL %s: unknown branch (fetch its remote)" % branch); fail = 1; continue
        if state == "joined":
            rc, lost = absents(line, branch)
            if rc:
                print("FAIL %s: git log failed" % branch); fail = 1
            elif lost:
                print("FAIL %s: declared joined, %d commit(s) are not in the line:" % (branch, len(lost)))
                for l in lost[:12]:
                    print("        " + l)
                fail = 1
            else:
                print("ok   %s: joined" % branch)
        elif state == "taken":
            if not word or git("rev-parse", "--verify", "-q", word + "^{commit}").returncode:
                print("FAIL %s: « taken » needs a commit of the line (got « %s »)" % (branch, word)); fail = 1
            elif git("merge-base", "--is-ancestor", word, line).returncode:
                print("FAIL %s: commit %s is not in the line" % (branch, word)); fail = 1
            else:
                print("ok   %s: taken by %s" % (branch, word))
        elif state == "set aside":
            if len(word) < 12:
                print("FAIL %s: « set aside » needs its reason in writing" % branch); fail = 1
            else:
                print("ok   %s: set aside (%s)" % (branch, word))
        else:
            print("FAIL %s: state « %s » unknown (joined, taken, set aside)" % (branch, state)); fail = 1
    if remote:
        r = git("for-each-ref", "--format=%(refname:short)", "refs/remotes/%s/" % remote)
        for b in r.stdout.split():
            if b in named or b.endswith("/HEAD"):
                continue
            rc, lost = absents(line, b)
            if not rc and lost:
                print("note %s: %d commit(s) not in the line, not in the register" % (b, len(lost)))
    print("branches-non-jointes: %s" % ("FAIL" if fail else "ok"))
    return fail


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
