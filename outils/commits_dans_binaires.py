#!/usr/bin/env python3
"""Dit, commit par commit, si un correctif publié sur une branche est dans des binaires compilés.

Usage : python3 -I commits_dans_binaires.py <clone> <base> <branche> <depuis> <jusqu'à>
            <arbre de la base> <attrs.xml binaire> <jar>...

Candidats : commits de <branche> absents de <base>, sans les fusions, datés de <depuis> à <jusqu'à>.
Empreintes d'un commit, prises dans ses lignes ajoutées :
  - les classes Java qu'il crée (fichier .java nouveau) → la classe est-elle dans un jar ?
  - les chaînes littérales d'au moins 10 caractères absentes de l'arbre de la base → dans un jar ?
  - les attributs LDAP qu'il ajoute à attrs.xml → dans le attrs.xml livré ?
Verdict : « présent » si au moins une empreinte est trouvée et aucune n'est absente, « absent » si
aucune n'est trouvée, « partiel » sinon, « ? » si le commit n'a pas d'empreinte exploitable.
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
    """Classes livrées, tous leurs octets, et les octets regroupés par classe de premier niveau."""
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
    """Noms (méthodes, champs, classes référencées) ajoutés à un fichier Java et absents de sa
    version de base : ils passent dans le pool de constantes de la classe compilée."""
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
    print('verdict\tcommit\tdate\tempreintes\tnoms\tsujet')
    for ligne in liste:
        if not ligne:
            continue
        h, date, sujet = ligne.split('\t', 2)
        diff = git(clone, 'show', '--format=', '--unified=0', h)
        fichier, nouveau = None, False
        emp = []  # (nature, valeur, trouvée)
        ajouts = {}  # fichier Java existant dans la base → lignes ajoutées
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
                            emp.append(('chaîne', s, s.encode() in octets))
                    if not nouveau and '/src/java/' in fichier:
                        ajouts.setdefault(fichier, []).append(l[1:])
        vues = {}
        for nature, valeur, trouvee in emp:
            vues[(nature, valeur)] = trouvee
        n, t = sum(vues.values()), len(vues)
        verdict = '?' if t == 0 else ('présent' if n == t else ('absent' if n == 0 else 'partiel'))
        # Empreinte plus faible : les noms ajoutés à une classe existante, cherchés dans cette
        # classe seulement. Un nom de variable locale peut manquer (compilation sans -g:vars).
        ni = ti = 0
        for f, lignes in ajouts.items():
            cls = f.split('/src/java/', 1)[1][:-5].replace('/', '.')
            b = par_classe.get(cls, b'')
            for i in identifiants_ajoutes(arbre, f, lignes):
                ti += 1
                ni += i.encode() in b
        if verdict == '?' and ti:
            r = ni / ti
            verdict = 'présent~' if r >= 0.6 else ('absent~' if r <= 0.2 else 'partiel~')
        print(f'{verdict}\t{h[:10]}\t{date}\t{n}/{t}\t{ni}/{ti}\t{sujet[:100]}')


if __name__ == '__main__':
    main()
