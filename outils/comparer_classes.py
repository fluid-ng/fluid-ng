#!/usr/bin/env python3
"""Compare deux jars classe par classe : méthodes et champs (nom + signature), et chaînes constantes.

Usage : python3 -I comparer_classes.py <jar de référence> <jar construit> [--details N]

Lit les fichiers .class sans JVM (pool de constantes, champs, méthodes). Deux classes sont
« identiques en structure » si elles déclarent les mêmes champs et les mêmes méthodes, avec les
mêmes signatures. Les chaînes du pool (littéraux) sont comparées à part : elles trahissent un
changement de code qui ne touche pas aux signatures.
"""
import struct
import sys
import zipfile


def lire_classe(b):
    p = 10
    (n,) = struct.unpack('>H', b[8:10])
    pool = [None] * n
    i = 1
    while i < n:
        tag = b[p]
        if tag == 1:
            (l,) = struct.unpack('>H', b[p + 1:p + 3])
            pool[i] = ('utf8', b[p + 3:p + 3 + l].decode('utf-8', 'replace'))
            p += 3 + l
        elif tag in (3, 4):
            p += 5
        elif tag in (5, 6):
            p += 9
            i += 1
        elif tag == 7 or tag == 16 or tag == 19 or tag == 20:
            p += 3
        elif tag == 8:
            pool[i] = ('string', struct.unpack('>H', b[p + 1:p + 3])[0])
            p += 3
        elif tag in (9, 10, 11, 12, 17, 18):
            p += 5
        elif tag == 15:
            p += 4
        else:
            raise ValueError(f'tag {tag}')
        i += 1
    utf = lambda k: pool[k][1]
    p += 6
    (ni,) = struct.unpack('>H', b[p:p + 2])
    p += 2 + 2 * ni

    def membres():
        nonlocal p
        (c,) = struct.unpack('>H', b[p:p + 2])
        p += 2
        out = set()
        for _ in range(c):
            _, nom, desc, na = struct.unpack('>HHHH', b[p:p + 8])
            p += 8
            for _ in range(na):
                (l,) = struct.unpack('>I', b[p + 2:p + 6])
                p += 6 + l
            out.add(utf(nom) + utf(desc))
        return out

    champs = membres()
    methodes = membres()
    chaines = {utf(v[1]) for v in pool if v and v[0] == 'string'}
    return champs, methodes, chaines


def charger(jar):
    z = zipfile.ZipFile(jar)
    return {n[:-6]: lire_classe(z.read(n)) for n in z.namelist() if n.endswith('.class')}


def main():
    ref, nous = charger(sys.argv[1]), charger(sys.argv[2])
    details = int(sys.argv[sys.argv.index('--details') + 1]) if '--details' in sys.argv else 0
    communes = sorted(set(ref) & set(nous))
    struct_diff, chaines_diff = [], []
    for c in communes:
        (cr, mr, sr), (cn, mn, sn) = ref[c], nous[c]
        if cr != cn or mr != mn:
            struct_diff.append((c, sorted(mr - mn) + sorted('champ ' + x for x in cr - cn),
                                sorted(mn - mr) + sorted('champ ' + x for x in cn - cr)))
        elif sr != sn:
            chaines_diff.append((c, sorted(sr - sn), sorted(sn - sr)))
    print(f'{len(communes)} classes communes ; structure différente : {len(struct_diff)} ; '
          f'mêmes signatures mais chaînes différentes : {len(chaines_diff)}')
    for titre, liste in (('STRUCTURE', struct_diff), ('CHAÎNES', chaines_diff)):
        for c, moins, plus in liste[:details]:
            print(f'[{titre}] {c}')
            for x in moins[:6]:
                print('    réf seulement :', x[:140])
            for x in plus[:6]:
                print('    nous seulement:', x[:140])


if __name__ == '__main__':
    main()
