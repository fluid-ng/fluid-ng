#!/usr/bin/env python3
"""Compare two builds of the same .deb package and CLASSIFY every difference.

Read only. For each pair (build A, build B) of the same file name, we open
control.tar and data.tar (ar or dpkg-deb), parse the tars in memory, and file every difference under:
  TAR_ORDER    order of the members in the tar differs (same set of names)
  TAR_MTIME    a member differs only by its date (mtime)
  TAR_META     mode / uid / gid / uname / gname / type
  TAR_ABSENT   member present on one side only
  CONTENT      the CONTENT of a file differs (the serious case) -- for a zip/jar/war, we DESCEND:
    ZIP_ORDER / ZIP_MTIME / ZIP_META / ZIP_ABSENT / ZIP_CONTENT (recursive, up to 3 levels)

A real file content difference (non-zip leaf) is named in full: it would be a source change under an
unchanged version number.

Usage: python3 -I comparer-deb.py <dirA> <dirB> <pkg1> [pkg2 ...]
"""
import hashlib, io, shutil, subprocess, sys, tarfile, zipfile


def sh(cmd):
    return subprocess.run(cmd, capture_output=True).stdout


def _have(cmd):
    return shutil.which(cmd) is not None


def _decompress(blob):
    """Decompress a tar member of a .deb from its magic bytes (zstd/gz/xz); otherwise as is."""
    if blob[:4] == b"\x28\xb5\x2f\xfd":            # zstd
        return subprocess.run(["zstd", "-dc"], input=blob, capture_output=True).stdout
    if blob[:2] == b"\x1f\x8b":                     # gzip
        return subprocess.run(["gzip", "-dc"], input=blob, capture_output=True).stdout
    if blob[:6] == b"\xfd7zXZ\x00":                 # xz
        return subprocess.run(["xz", "-dc"], input=blob, capture_output=True).stdout
    return blob                                      # already a tar


def _ar_member(deb, prefix):
    for line in sh(["ar", "t", deb]).decode(errors="replace").splitlines():
        if line.strip().startswith(prefix):
            return line.strip()
    return None


def tar_bytes(deb, which):
    """Bytes of the DECOMPRESSED tar of the "control" or "data" part of a .deb.

    Tries ar (binutils); falls back on dpkg-deb (always present on a Debian host) if ar is missing.
    Both give the same tar (same paths ./control..., ./usr/...), so the comparison is identical."""
    if _have("ar"):
        name = _ar_member(deb, which + ".tar")
        if name:
            return _decompress(sh(["ar", "p", deb, name]))
    if _have("dpkg-deb"):
        flag = "--ctrl-tarfile" if which == "control" else "--fsys-tarfile"
        return sh(["dpkg-deb", flag, deb])
    sys.exit("neither ar (binutils) nor dpkg-deb to open %s" % deb)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def read_tar(blob):
    """tar (already decompressed) -> (order of names, {name: (info, content_sha|None, bytes|None)})."""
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
    """zip -> (order, {name: (ZipInfo, content_sha, bytes)})."""
    order, d = [], {}
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        for zi in z.infolist():
            order.append(zi.filename)
            data = z.read(zi.filename)
            d[zi.filename] = (zi, sha(data), data)
    return order, d


def compare_zip(a, b, depth, cats, leaves, prefix):
    """Compare two zip blobs; fills cats (set of categories) and leaves (real differences)."""
    oa, da = zip_entries(a)
    ob, db = zip_entries(b)
    if oa != ob and set(oa) == set(ob):
        cats.add("ZIP_ORDER")
    for n in sorted(set(da) | set(db)):
        if n not in da or n not in db:
            cats.add("ZIP_ABSENT"); leaves.append("%s!%s (present on one side only)" % (prefix, n)); continue
        za, sa, ca = da[n]; zb, sb, cb = db[n]
        if sa == sb:
            if za.date_time != zb.date_time:
                cats.add("ZIP_MTIME")
            if (za.external_attr, za.compress_type, za.create_system) != (zb.external_attr, zb.compress_type, zb.create_system):
                cats.add("ZIP_META")
            continue
        # content differs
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
            cats.add("TAR_ABSENT"); leaves.append("%s %s (one side only)" % (label, n)); continue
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
    report["lines"].append("  %-11s members %d/%d; differences: %s"
                           % (label, len(da), len(db), ", ".join(sorted(cats)) or "none"))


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
            print("  not found on one side"); continue
        ba, bb = open(dA, "rb").read(), open(dB, "rb").read()
        print("  whole .deb: %d vs %d bytes ; sha %s vs %s"
              % (len(ba), len(bb), sha(ba)[:12], sha(bb)[:12]))
        if sha(ba) == sha(bb):
            print("  BIT-FOR-BIT IDENTICAL."); summary.append((pkg, set(), [])); continue
        for which in ("control", "data"):
            a = tar_bytes(dA, which)
            b = tar_bytes(dB, which)
            compare_tar(which, a, b, rep)
        for ln in rep["lines"]:
            print(ln)
        cats = rep.get("cats", set())
        leaves = rep.get("leaves", [])
        print("  categories: %s" % (", ".join(sorted(cats)) or "none"))
        serious = [l for l in leaves if "present on one side only" not in l]
        if serious:
            print("  CONTENT really different (%d):" % len(serious))
            for l in serious[:40]:
                print("     - %s" % l)
            if len(serious) > 40:
                print("     … (+%d)" % (len(serious) - 40))
        summary.append((pkg, cats, serious))
    # summary table
    print("\n\n## SUMMARY")
    allcats = ["TAR_ORDER", "TAR_MTIME", "TAR_META", "TAR_ABSENT", "CONTENT",
               "ZIP_ORDER", "ZIP_MTIME", "ZIP_META", "ZIP_ABSENT", "ZIP_CONTENT"]
    print("%-32s %s" % ("package", " ".join(c.replace("TAR_", "T.").replace("ZIP_", "Z.")[:6] for c in allcats)))
    for pkg, cats, serious in summary:
        row = " ".join((" x   " if c in cats else "  .  ")[:6] for c in allcats)
        print("%-32s %s  %s" % (pkg, row, ("(%d content leaves)" % len(serious)) if serious else ""))


if __name__ == "__main__":
    main()
