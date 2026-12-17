#!/usr/bin/env python3
"""Compare deux constructions d'un même paquet .deb et CLASSE chaque différence.

Lecture seule. Pour chaque paire (construction A, construction B) d'un même nom de fichier, on ouvre
control.tar et data.tar (ar ou dpkg-deb), on parse les tar en mémoire, et on range chaque écart dans :
  TAR_ORDER    ordre des membres dans le tar différent (même ensemble de noms)
  TAR_MTIME    un membre ne diffère que par sa date (mtime)
  TAR_META     mode / uid / gid / uname / gname / type
  TAR_ABSENT   membre présent d'un seul côté
  CONTENT      le CONTENU d'un fichier diffère (le cas grave) — pour un zip/jar/war, on DESCEND :
    ZIP_ORDER / ZIP_MTIME / ZIP_META / ZIP_ABSENT / ZIP_CONTENT (récursif jusqu'à 3 niveaux)

Un vrai écart de contenu de fichier (feuille non-zip) est nommé en entier : ce serait un changement
de source sous un numéro de version inchangé.

Usage : python3 -I comparer-deb.py <dirA> <dirB> <pkg1> [pkg2 ...]
"""
import hashlib, io, shutil, subprocess, sys, tarfile, zipfile


def sh(cmd):
    return subprocess.run(cmd, capture_output=True).stdout


def _have(cmd):
    return shutil.which(cmd) is not None


def _decompress(blob):
    """Décompresse un membre tar de .deb d'après ses octets magiques (zstd/gz/xz) ; sinon tel quel."""
    if blob[:4] == b"\x28\xb5\x2f\xfd":            # zstd
        return subprocess.run(["zstd", "-dc"], input=blob, capture_output=True).stdout
    if blob[:2] == b"\x1f\x8b":                     # gzip
        return subprocess.run(["gzip", "-dc"], input=blob, capture_output=True).stdout
    if blob[:6] == b"\xfd7zXZ\x00":                 # xz
        return subprocess.run(["xz", "-dc"], input=blob, capture_output=True).stdout
    return blob                                      # déjà un tar


def _ar_member(deb, prefix):
    for line in sh(["ar", "t", deb]).decode(errors="replace").splitlines():
        if line.strip().startswith(prefix):
            return line.strip()
    return None


def tar_bytes(deb, which):
    """Octets du tar DÉCOMPRESSÉ de la partie « control » ou « data » d'un .deb.

    Essaie ar (binutils) ; repli sur dpkg-deb (toujours présent sur un hôte Debian) si ar manque.
    Les deux donnent le même tar (mêmes chemins ./control…, ./usr/…), la comparaison est identique."""
    if _have("ar"):
        name = _ar_member(deb, which + ".tar")
        if name:
            return _decompress(sh(["ar", "p", deb, name]))
    if _have("dpkg-deb"):
        flag = "--ctrl-tarfile" if which == "control" else "--fsys-tarfile"
        return sh(["dpkg-deb", flag, deb])
    sys.exit("ni ar (binutils) ni dpkg-deb pour ouvrir %s" % deb)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def read_tar(blob):
    """tar (déjà décompressé) -> (ordre des noms, {nom: (info, sha_contenu|None, octets|None)})."""
    order, d = [], {}
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:") as tf:
        for m in tf:
            order.append(m.name)
            data = None
            if m.isreg():
                data = tf.extractfile(m).read()
            d[m.name] = (m, sha(data) if data is not None else None, data)
    return order, d


def meta_of(m):
    return (m.mode, m.uid, m.gid, m.uname, m.gname, m.type)


ZIPEXT = (".zip", ".jar", ".war", ".ear")


def is_zip(name, data):
    return data is not None and name.lower().endswith(ZIPEXT) and data[:2] == b"PK"


def zip_entries(blob):
    """zip -> (ordre, {nom: (ZipInfo, sha_contenu, octets)})."""
    order, d = [], {}
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        for zi in z.infolist():
            order.append(zi.filename)
            data = z.read(zi.filename)
            d[zi.filename] = (zi, sha(data), data)
    return order, d


def compare_zip(a, b, depth, cats, leaves, prefix):
    """Compare deux blobs zip ; remplit cats (ensemble de catégories) et leaves (vrais écarts)."""
    oa, da = zip_entries(a)
    ob, db = zip_entries(b)
    if oa != ob and set(oa) == set(ob):
        cats.add("ZIP_ORDER")
    for n in sorted(set(da) | set(db)):
        if n not in da or n not in db:
            cats.add("ZIP_ABSENT"); leaves.append("%s!%s (présent d'un seul côté)" % (prefix, n)); continue
        za, sa, ca = da[n]; zb, sb, cb = db[n]
        if sa == sb:
            if za.date_time != zb.date_time:
                cats.add("ZIP_MTIME")
            if (za.external_attr, za.compress_type, za.create_system) != (zb.external_attr, zb.compress_type, zb.create_system):
                cats.add("ZIP_META")
            continue
        # contenu différent
        if is_zip(n, ca) and is_zip(n, cb) and depth > 0:
            compare_zip(ca, cb, depth - 1, cats, leaves, prefix + "!" + n)
        else:
            cats.add("ZIP_CONTENT"); leaves.append("%s!%s" % (prefix, n))


def compare_tar(label, a_tar, b_tar, report):
    oa, da = read_tar(a_tar)
    ob, db = read_tar(b_tar)
    cats, leaves = set(), []
    if oa != ob and set(oa) == set(ob):
        cats.add("TAR_ORDER")
    for n in sorted(set(da) | set(db)):
        if n not in da or n not in db:
            cats.add("TAR_ABSENT"); leaves.append("%s %s (un seul côté)" % (label, n)); continue
        ma, sa, ca = da[n]; mb, sb, cb = db[n]
        if sa != sb or (sa is None and sb is None and ma.type != mb.type):
            if is_zip(n, ca) and is_zip(n, cb):
                compare_zip(ca, cb, 3, cats, leaves, "%s %s" % (label, n))
            elif ca is not None:
                cats.add("CONTENT"); leaves.append("%s %s" % (label, n))
            else:
                cats.add("TAR_META")
            continue
        if ma.mtime != mb.mtime:
            cats.add("TAR_MTIME")
        if meta_of(ma) != meta_of(mb):
            cats.add("TAR_META")
    report.setdefault("cats", set()).update(cats)
    report.setdefault("leaves", []).extend(leaves)
    report["lines"].append("  %-11s membres %d/%d ; écarts : %s"
                           % (label, len(da), len(db), ", ".join(sorted(cats)) or "aucun"))


def find(d, pkg):
    import os
    for f in sorted(os.listdir(d)):
        if f.startswith(pkg + "_") and f.endswith(".deb"):
            return os.path.join(d, f)
    return None


def main():
    dirA, dirB = sys.argv[1], sys.argv[2]
    pkgs = sys.argv[3:]
    summary = []
    for pkg in pkgs:
        dA, dB = find(dirA, pkg), find(dirB, pkg)
        rep = {"lines": []}
        print("\n### %s" % pkg)
        if not dA or not dB:
            print("  introuvable d'un côté"); continue
        ba, bb = open(dA, "rb").read(), open(dB, "rb").read()
        print("  .deb entier : %d vs %d octets ; sha %s vs %s"
              % (len(ba), len(bb), sha(ba)[:12], sha(bb)[:12]))
        if sha(ba) == sha(bb):
            print("  IDENTIQUE au bit près."); summary.append((pkg, set(), [])); continue
        for which in ("control", "data"):
            a = tar_bytes(dA, which)
            b = tar_bytes(dB, which)
            compare_tar(which, a, b, rep)
        for ln in rep["lines"]:
            print(ln)
        cats = rep.get("cats", set())
        leaves = rep.get("leaves", [])
        print("  catégories : %s" % (", ".join(sorted(cats)) or "aucune"))
        serious = [l for l in leaves if "présent d'un seul côté" not in l]
        if serious:
            print("  CONTENU réellement différent (%d) :" % len(serious))
            for l in serious[:40]:
                print("     - %s" % l)
            if len(serious) > 40:
                print("     … (+%d)" % (len(serious) - 40))
        summary.append((pkg, cats, serious))
    # tableau de synthèse
    print("\n\n## SYNTHÈSE")
    allcats = ["TAR_ORDER", "TAR_MTIME", "TAR_META", "TAR_ABSENT", "CONTENT",
               "ZIP_ORDER", "ZIP_MTIME", "ZIP_META", "ZIP_ABSENT", "ZIP_CONTENT"]
    print("%-32s %s" % ("paquet", " ".join(c.replace("TAR_", "T.").replace("ZIP_", "Z.")[:6] for c in allcats)))
    for pkg, cats, serious in summary:
        row = " ".join((" x   " if c in cats else "  .  ")[:6] for c in allcats)
        print("%-32s %s  %s" % (pkg, row, ("(%d feuilles contenu)" % len(serious)) if serious else ""))


if __name__ == "__main__":
    main()
