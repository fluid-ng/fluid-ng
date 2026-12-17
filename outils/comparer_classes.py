#!/usr/bin/env python3
"""Compares two jars class by class: methods and fields (name + signature), and constant strings.

Usage: python3 -I comparer_classes.py <reference jar> <built jar> [--details N]

Reads the .class files without a JVM (constant pool, fields, methods). Two classes are
"identical in structure" if they declare the same fields and the same methods, with the
same signatures. The pool's strings (literals) are compared separately: they reveal a
code change that does not touch the signatures.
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
            struct_diff.append((c, sorted(mr - mn) + sorted('field ' + x for x in cr - cn),
                                sorted(mn - mr) + sorted('field ' + x for x in cn - cr)))
        elif sr != sn:
            chaines_diff.append((c, sorted(sr - sn), sorted(sn - sr)))
    print(f'{len(communes)} common classes; different structure: {len(struct_diff)}; '
          f'same signatures but different strings: {len(chaines_diff)}')
    for titre, liste in (('STRUCTURE', struct_diff), ('STRINGS', chaines_diff)):
        for c, moins, plus in liste[:details]:
            print(f'[{titre}] {c}')
            for x in moins[:6]:
                print('    ref only :', x[:140])
            for x in plus[:6]:
                print('    ours only:', x[:140])


if __name__ == '__main__':
    main()
