#!/usr/bin/env python3
"""Rapproche chaque fichier texte d'un paquet zcsplus de son équivalent FOSS.

Usage : python3 -I comparer_foss.py <répertoire du paquet> <répertoire des sources FOSS> [<répertoire des diffs>]

Pour chaque fichier texte, cherche dans les sources les fichiers de même nom
(ou d'un alias connu) et garde celui dont le diff est le plus court. Écrit un
tableau sur la sortie standard et, si demandé, un diff unifié par fichier.
"""
import difflib
import os
import sys

ALIAS = {
    'zimbra': ['zimbra', 'zimbra.init', 'zimbra-init', 'zmcontrol.init'],
    'zimbra.bashrc': ['zimbra.bashrc', '.bashrc', 'bashrc', 'zimbra-bashrc'],
}


def est_texte(chemin):
    with open(chemin, 'rb') as f:
        debut = f.read(8192)
    return b'\0' not in debut


def lire(chemin):
    with open(chemin, encoding='utf-8', errors='replace') as f:
        return f.read().splitlines(keepends=True)


def main():
    paquet, foss = sys.argv[1], sys.argv[2]
    sortie = sys.argv[3] if len(sys.argv) > 3 else None
    index = {}
    for racine, reps, fichiers in os.walk(foss):
        reps[:] = [r for r in reps if r != '.git']
        for nom in fichiers:
            index.setdefault(nom, []).append(os.path.join(racine, nom))
    if sortie:
        os.makedirs(sortie, exist_ok=True)
    for nom in sorted(os.listdir(paquet)):
        chemin = os.path.join(paquet, nom)
        if not os.path.isfile(chemin) or not est_texte(chemin):
            continue
        ours = lire(chemin)
        candidats = []
        for alias in ALIAS.get(nom, [nom]):
            candidats += index.get(alias, []) + index.get(alias + '.in', [])
        meilleur = None
        for c in candidats:
            if not est_texte(c):
                continue
            d = list(difflib.unified_diff(lire(c), ours, c, chemin, n=3))
            plus = sum(1 for l in d if l.startswith('+') and not l.startswith('+++'))
            moins = sum(1 for l in d if l.startswith('-') and not l.startswith('---'))
            if meilleur is None or plus + moins < meilleur[1] + meilleur[2]:
                meilleur = (c, plus, moins, d)
        if meilleur is None:
            print(f'{nom}\t-\tABSENT des sources FOSS\t{len(ours)} lignes')
            continue
        c, plus, moins, d = meilleur
        etat = 'IDENTIQUE' if plus + moins == 0 else f'+{plus} -{moins}'
        print(f'{nom}\t{os.path.relpath(c, foss)}\t{etat}\t{len(ours)} lignes')
        if sortie and d:
            with open(os.path.join(sortie, nom + '.diff'), 'w', encoding='utf-8') as f:
                f.writelines(d)


if __name__ == '__main__':
    main()
