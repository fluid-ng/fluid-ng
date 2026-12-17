#!/usr/bin/env python3
"""Searches Zimbra clones for the commits that carry the fixes of a version.

Usage: python3 -I chercher_commits.py <clones directory> <version> <identifiers file> [since YYYY-MM-DD]

For each repository, the base is the last 10.1.x tag less than or equal to the version (what
build.pl takes with --git-default-tag=<version>,<previous ones>). A commit found is
"in the base" if it is an ancestor of that tag, "out of the base" otherwise: it is then a fix
published on a branch but absent from what the published version would build.

Also searches for the ZS- security tickets, and any commit after <since> that mentions a vulnerability.
"""
import os
import re
import subprocess
import sys

MOTS = re.compile(r'\bZS-\d+|XSS|CVE-|MFA|password recovery|Content-Location|injection|RCE|vulnerab',
                  re.IGNORECASE)


def git(depot, *args):
    r = subprocess.run(['git', '-C', depot, *args], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ''


def cle(tag):
    return tuple(int(x) for x in tag.split('.'))


def base(depot, version):
    tags = [t for t in git(depot, 'tag', '-l', '10.1.*').split('\n') if re.fullmatch(r'10\.1\.\d+', t)]
    tags = [t for t in tags if cle(t) <= cle(version)]
    return max(tags, key=cle) if tags else None


def branches(depot, h):
    b = git(depot, 'branch', '-r', '--contains', h, '--format=%(refname:short)')
    b = [x.removeprefix('origin/') for x in b.split('\n') if x and 'HEAD' not in x]
    pref = [x for x in b if x == 'develop' or x.startswith('release/10.1')]
    return ','.join((pref or b)[:3]) + (f' (+{len(b) - 3})' if len(b) > 3 else '')


def main():
    racine, version, fichier = sys.argv[1], sys.argv[2], sys.argv[3]
    depuis = sys.argv[4] if len(sys.argv) > 4 else '2026-04-01'
    ids = open(fichier).read().split()
    print('id\trepo\tbase\tcommit\tdate\tstate\tbranches\tsubject')
    for depot in sorted(os.listdir(racine)):
        d = os.path.join(racine, depot)
        if not os.path.isdir(os.path.join(d, '.git')):
            continue
        b = base(d, version)
        # The same fix may exist in several copies (cherry-picked from one branch to
        # another): it is in the base if one of them is.
        groupes = {}
        lignes = git(d, 'log', '--all', f'--since={depuis}', '--format=%H\t%ad\t%s', '--date=short')
        for ligne in lignes.split('\n'):
            if not ligne:
                continue
            h, date, sujet = ligne.split('\t', 2)
            trouves = [i for i in ids if re.search(rf'\b{re.escape(i)}\b', sujet)]
            if not trouves and MOTS.search(sujet):
                trouves = ['(security)']
            for i in trouves:
                groupes.setdefault((i, sujet), []).append((h, date))
        for (i, sujet), copies in groupes.items():
            dans = [h for h, _ in copies
                    if b and subprocess.run(['git', '-C', d, 'merge-base', '--is-ancestor', h, b]).returncode == 0]
            h, date = (next((c for c in copies if c[0] in dans), copies[0]))
            etat = 'in the base' if dans else 'OUT OF BASE'
            print(f'{i}\t{depot}\t{b or "-"}\t{h[:10]}\t{date}\t{etat}\t{branches(d, h)}\t{sujet[:110]}')


if __name__ == '__main__':
    main()
