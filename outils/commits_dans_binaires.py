#!/usr/bin/env python3
"""Tells, commit by commit, whether a fix published on a branch is in compiled binaries.

Usage: python3 -I commits_dans_binaires.py <clone> <base> <branch> <since> <until>
            <base tree> <binary attrs.xml> <jar>...

Candidates: commits of <branch> missing from <base>, without merges, dated from <since> to <until>.
Fingerprints of a commit, taken from its added lines:
  - the Java classes it creates (new .java file) → is the class in a jar?
  - string literals of at least 10 characters missing from the base tree → in a jar?
  - the LDAP attributes it adds to attrs.xml → in the shipped attrs.xml?
Verdict: "present" if at least one fingerprint is found and none is missing, "absent" if
none is found, "partial" otherwise, "?" if the commit has no usable fingerprint.
"""
import os
import re
import subprocess
import sys
import zipfile

LITTERAL = re.compile(r'"((?:[^"\\]|\\.){10,120})"')
ATTR = re.compile(r'<attr\s[^>]*name="([A-Za-z0-9]+)"')


def git(depot, *args):
    return subprocess.run(['git', '-C', depot, *args], capture_output=True, text=True).stdout


IDENT = re.compile(r'\b[A-Za-z_][A-Za-z0-9_]{5,}\b')


def charger_jars(chemins):
    """Shipped classes, all their bytes, and the bytes grouped by top-level class."""
    classes, octets, par_classe = set(), [], {}
    for c in chemins:
        with zipfile.ZipFile(c) as z:
            for n in z.namelist():
                if n.endswith('.class'):
                    nom = n[:-6].replace('/', '.')
                    classes.add(nom)
                    b = z.read(n)
                    octets.append(b)
                    par_classe.setdefault(nom.split('$')[0], []).append(b)
    return classes, b'\0'.join(octets), {k: b'\0'.join(v) for k, v in par_classe.items()}


def identifiants_ajoutes(arbre, fichier, ajouts):
    """Names (methods, fields, referenced classes) added to a Java file and missing from its
    base version: they go into the constant pool of the compiled class."""
    chemin = os.path.join(arbre, fichier)
    if not os.path.exists(chemin):
        return set()
    avant = set(IDENT.findall(open(chemin, encoding='utf-8', errors='replace').read()))
    return {i for i in IDENT.findall('\n'.join(ajouts)) if i not in avant}


def texte_base(arbre):
    morceaux = []
    for racine, reps, fichiers in os.walk(arbre):
        reps[:] = [r for r in reps if r != '.git']
        for f in fichiers:
            if f.endswith(('.java', '.xml', '.properties')):
                with open(os.path.join(racine, f), encoding='utf-8', errors='replace') as h:
                    morceaux.append(h.read())
    return '\n'.join(morceaux)


def main():
    clone, base, branche, depuis, jusqua, arbre, attrs = sys.argv[1:8]
    jars = sys.argv[8:]
    classes, octets, par_classe = charger_jars(jars)
    attrs_livres = set(ATTR.findall(open(attrs, encoding='utf-8', errors='replace').read()))
    connu = texte_base(arbre)
    liste = git(clone, 'log', '--no-merges', f'--since={depuis}', f'--until={jusqua}',
                '--format=%H\t%ad\t%s', '--date=short', f'{base}..{branche}').strip().split('\n')
    print('verdict\tcommit\tdate\tfingerprints\tnames\tsubject')
    for ligne in liste:
        if not ligne:
            continue
        h, date, sujet = ligne.split('\t', 2)
        diff = git(clone, 'show', '--format=', '--unified=0', h)
        fichier, nouveau = None, False
        emp = []  # (kind, value, found)
        ajouts = {}  # Java file existing in the base → added lines
        for l in diff.split('\n'):
            if l.startswith('diff --git'):
                fichier, nouveau = l.split(' b/')[-1], False
            elif l.startswith('new file mode'):
                nouveau = True
            elif l.startswith('+++'):
                if nouveau and fichier and fichier.endswith('.java') and '/src/java/' in fichier and 'test' not in fichier.lower():
                    nom = fichier.split('/src/java/', 1)[1][:-5].replace('/', '.')
                    emp.append(('classe', nom, nom in classes))
            elif l.startswith('+') and fichier:
                if fichier.endswith('attrs.xml'):
                    for a in ATTR.findall(l):
                        emp.append(('attr', a, a in attrs_livres))
                elif fichier.endswith('.java') and 'test' not in fichier.lower():
                    for s in LITTERAL.findall(l):
                        if s not in connu and '\\' not in s:
                            emp.append(('string', s, s.encode() in octets))
                    if not nouveau and '/src/java/' in fichier:
                        ajouts.setdefault(fichier, []).append(l[1:])
        vues = {}
        for nature, valeur, trouvee in emp:
            vues[(nature, valeur)] = trouvee
        n, t = sum(vues.values()), len(vues)
        verdict = '?' if t == 0 else ('present' if n == t else ('absent' if n == 0 else 'partial'))
        # Weaker fingerprint: the names added to an existing class, searched in that class
        # only. A local variable name may be missing (compiled without -g:vars).
        ni = ti = 0
        for f, lignes in ajouts.items():
            cls = f.split('/src/java/', 1)[1][:-5].replace('/', '.')
            b = par_classe.get(cls, b'')
            for i in identifiants_ajoutes(arbre, f, lignes):
                ti += 1
                ni += i.encode() in b
        if verdict == '?' and ti:
            r = ni / ti
            verdict = 'present~' if r >= 0.6 else ('absent~' if r <= 0.2 else 'partial~')
        print(f'{verdict}\t{h[:10]}\t{date}\t{n}/{t}\t{ni}/{ti}\t{sujet[:100]}')


if __name__ == '__main__':
    main()
