#!/usr/bin/env python3
"""Compare two install archives of the same tree and the same number, built twice by construire-archives.sh.

    python3 -I comparer-archives.py <archive A .tgz> <archive B .tgz> <work dir>

Reads both archives as streams; their .deb go to <work dir>/a and <work dir>/b (<work dir> must not exist). Then:
- the files: the same top directory, the same paths, the same type; a link, the same target;
- the files other than .deb: the same SHA-256. Packages (dpkg-scanpackages) is compared without its Size, MD5sum,
  SHA1, SHA256 and SHA512 fields, which follow the bytes of the .deb, judged below; a .changes, without the lines
  that name its .buildinfo (whose bytes hold the build's date and host);
- the 16 packages that pkg-build.pl versions with an epoch: bit-for-bit identical, as two builds of the same tree
  give them since the reproducibility work;
- the other .deb: compared member by member by comparer-deb.py. A member whose content differs (CONTENT,
  ZIP_CONTENT) or that one side lacks (TAR_ABSENT, ZIP_ABSENT) is a difference; dates, order and metadata are listed.
  One exception, "times only", accepted and counted apart: every file whose content differs is a zip, known
  by its bytes and not its name (.jar, .war, .nar…), with the same members in the same order and the same contents,
  only their times changing (date and the UT and NTFS time fields), nested zips judged the same way, and in a .nar
  a history.xml whose lastModified attributes alone change, each a time (hexadecimal digits); ./md5sums, read as a table path -> hash (its lines may
  be sorted by hash: a changed hash moves its line), has the same paths on both sides, none twice, and a hash changes
  for those files only.
  Anything else stays a difference: a member's content, a member on one side, a file that is not a zip, another line of
  md5sums. Two builds a few minutes apart give such clock times, two sequential builds as well;
- the SHA-256 of the two archives: listed, not judged (tar keeps the build's mtimes and the directory's order).
One line per fact, "DIFF …" for a difference, the last one "comparer-archives: …". Code 0 without a difference, 1 with,
2 for a usage error.
"""
import hashlib
import importlib.util
import io
import os
import re
import struct
import sys
import tarfile
import zipfile

# The 16 packages of pkg-build.pl, versioned by epoch (outils/conteneur/essais/deux-noble-repro.sh).
EPOCH = """zimbra-common-core-jar zimbra-common-core-libs zimbra-common-mbox-conf zimbra-common-mbox-conf-attrs
zimbra-common-mbox-conf-msgs zimbra-common-mbox-conf-rights zimbra-common-mbox-db zimbra-common-mbox-docs
zimbra-common-mbox-native-lib zimbra-mbox-admin-console-war zimbra-mbox-conf zimbra-mbox-service
zimbra-mbox-store-libs zimbra-mbox-war zimbra-mbox-webclient-war zimbra-timezone-data""".split()
DIFF_CATS = {"CONTENT", "ZIP_CONTENT", "TAR_ABSENT", "ZIP_ABSENT"}
HASH_FIELDS = ("Size:", "MD5sum:", "SHA1:", "SHA256:", "SHA512:")
# Zip extra fields that hold times only: UT (extended timestamp) and NTFS.
TIME_EXTRAS = {0x5455, 0x000A}
# A lastModified attribute whose value is a time: milliseconds in hexadecimal, as junixsocket's history.xml has them.
LAST_MODIFIED = re.compile(rb"""\blastModified=("[0-9A-Fa-f]+"|'[0-9A-Fa-f]+')""")


def load_comparer_deb():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "comparer-deb.py")
    spec = importlib.util.spec_from_file_location("comparer_deb", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def file_sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def scan(archive, debdir):
    """archive -> (top directories, {path: (kind, mode, sha256 or link target, bytes of Packages or None)})."""
    tops, entries = set(), {}
    with tarfile.open(archive, "r|gz") as tf:
        for m in tf:
            name = m.name[2:] if m.name.startswith("./") else m.name
            top, _, rel = name.strip("/").partition("/")
            tops.add(top)
            if not rel:
                continue
            if m.isreg():
                h, keep, f = hashlib.sha256(), None, tf.extractfile(m)
                out = None
                if rel.endswith(".deb"):
                    out = open(os.path.join(debdir, os.path.basename(rel)), "xb")
                data = []
                for block in iter(lambda: f.read(1 << 20), b""):
                    h.update(block)
                    if out:
                        out.write(block)
                    elif os.path.basename(rel) == "Packages" or rel.endswith(".changes"):
                        data.append(block)
                if out:
                    out.close()
                if data:
                    keep = b"".join(data)
                entries[rel] = ("file", m.mode, h.hexdigest(), keep)
            elif m.issym() or m.islnk():
                entries[rel] = ("link", m.mode, m.linkname, None)
            elif m.isdir():
                entries[rel] = ("directory", m.mode, None, None)
            else:
                entries[rel] = ("type %s" % m.type.decode(errors="replace"), m.mode, None, None)
    return tops, entries


def members(cdeb, a, b):
    """comparer-deb.py on the control and data members of two .deb -> (categories, leaves)."""
    rep = {"lines": []}
    for which in ("control", "data"):
        cdeb.compare_tar(which, cdeb.tar_bytes(a, which), cdeb.tar_bytes(b, which), rep)
    return rep.get("cats", set()), rep.get("leaves", [])


def packages_without_hashes(blob):
    lines = blob.decode("utf-8", errors="replace").splitlines()
    return [ln for ln in lines if not ln.startswith(HASH_FIELDS)]


def changes_without_buildinfo(blob):
    """A .changes without the lines of its .buildinfo (Checksums-Sha1, Checksums-Sha256, Files): the lines whose last
    field ends with .buildinfo. Every other line is kept, in its order."""
    lines = blob.decode("utf-8", errors="replace").splitlines()
    return [ln for ln in lines if not (ln.startswith(" ") and ln.split() and ln.split()[-1].endswith(".buildinfo"))]


def is_zip_bytes(data):
    """A zip by its bytes, whatever its name: a local header or an empty archive, and readable as a zip."""
    if data is None or data[:4] not in (b"PK\x03\x04", b"PK\x05\x06"):
        return False
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            z.infolist()
        return True
    except (zipfile.BadZipFile, ValueError, OSError):
        return False


def extra_without_times(extra):
    """The extra field of a zip member without its time fields; the raw bytes when it cannot be parsed."""
    out, i = [], 0
    while i + 4 <= len(extra):
        fid, size = struct.unpack("<HH", extra[i:i + 4])
        if i + 4 + size > len(extra):
            return extra
        if fid not in TIME_EXTRAS:
            out.append(extra[i:i + 4 + size])
        i += 4 + size
    return b"".join(out) if i == len(extra) else extra


def zip_hours_only(a, b, name, depth=3):
    """Two zips of the same path: (True, None) when only times differ, else (False, why)."""
    with zipfile.ZipFile(io.BytesIO(a)) as za, zipfile.ZipFile(io.BytesIO(b)) as zb:
        ia, ib = za.infolist(), zb.infolist()
        if [i.filename for i in ia] != [i.filename for i in ib]:
            only = sorted(set(i.filename for i in ia) ^ set(i.filename for i in ib))
            return False, "%s: different members (%s)" % (name, ", ".join(only[:3]) or "same set, another order")
        if za.comment != zb.comment:
            return False, "%s: different zip comment" % name
        timed = False
        for x, y in zip(ia, ib):
            member = "%s!%s" % (name, x.filename)
            if (x.compress_type, x.external_attr, x.create_system, x.flag_bits) != \
                    (y.compress_type, y.external_attr, y.create_system, y.flag_bits):
                return False, "%s: different member attributes" % member
            if extra_without_times(x.extra) != extra_without_times(y.extra):
                return False, "%s: different extra field apart from times" % member
            if x.date_time != y.date_time or x.extra != y.extra:
                timed = True
            ca, cb = za.read(x), zb.read(y)
            if ca == cb:
                continue
            if name.endswith(".nar") and os.path.basename(x.filename) == "history.xml" \
                    and LAST_MODIFIED.sub(b"lastModified=''", ca) == LAST_MODIFIED.sub(b"lastModified=''", cb):
                timed = True
                continue
            if depth > 0 and is_zip_bytes(ca) and is_zip_bytes(cb):
                ok, why = zip_hours_only(ca, cb, member, depth - 1)
                if not ok:
                    return False, why
                timed = True
                continue
            return False, "%s: different content" % member
        if not timed:
            return False, "%s: different bytes with no time difference" % name
    return True, None


def md5sums_paths(blob):
    """./md5sums -> [(path, md5)], or None when a line is not "<md5>  <path>"."""
    out = []
    for ln in blob.decode("utf-8", errors="replace").splitlines():
        m = re.match(r"^([0-9a-f]{32}) [ *](.+)$", ln)
        if not m:
            return None
        out.append((m.group(2), m.group(1)))
    return out


def deb_hours_only(cdeb, a, b):
    """Two .deb with a content difference: (True, [files whose times alone change]) or (False, why)."""
    files, md5 = [], None
    for which in ("control", "data"):
        oa, da = cdeb.read_tar(cdeb.tar_bytes(a, which))
        ob, db = cdeb.read_tar(cdeb.tar_bytes(b, which))
        if set(da) != set(db):
            return False, "%s: member on one side only (%s)" % (which, ", ".join(sorted(set(da) ^ set(db))[:3]))
        for n in oa:
            (ma, sa, ca), (mb, sb, cb) = da[n], db[n]
            if sa == sb and ma.type == mb.type:
                continue
            if ca is None or cb is None:
                return False, "%s %s: different type" % (which, n)
            if which == "control" and n == "./md5sums":
                md5 = (ca, cb)
                continue
            if which != "data" or not (is_zip_bytes(ca) and is_zip_bytes(cb)):
                return False, "%s %s: different content, not a zip" % (which, n)
            ok, why = zip_hours_only(ca, cb, n)
            if not ok:
                return False, why
            files.append(n)
    if not files:
        return False, "no file with times only"
    if md5 is not None:
        # A table path -> hash, its lines in any order: dh_md5sums may sort them by hash, and a changed hash then
        # moves its line.
        la, lb = md5sums_paths(md5[0]), md5sums_paths(md5[1])
        if la is None or lb is None:
            return False, "./md5sums: unreadable line"
        ta, tb = dict(la), dict(lb)
        if len(ta) != len(la) or len(tb) != len(lb):
            return False, "./md5sums: a duplicate path"
        if set(ta) != set(tb):
            return False, "./md5sums: other paths (%s)" % ", ".join(sorted(set(ta) ^ set(tb))[:3])
        mine = {f[2:] if f.startswith("./") else f for f in files}
        for p in sorted(ta):
            if ta[p] != tb[p] and p not in mine:
                return False, "./md5sums: the checksum of %s changes, a file that is not times only" % p
    return True, files


def main():
    if len(sys.argv) != 4:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    arch_a, arch_b, work = sys.argv[1:]
    if os.path.exists(work):
        print("%s already exists" % work, file=sys.stderr)
        return 2
    deb_a, deb_b = os.path.join(work, "a"), os.path.join(work, "b")
    os.makedirs(deb_a)
    os.makedirs(deb_b)
    cdeb = load_comparer_deb()
    diffs = []

    def diff(text):
        diffs.append(text)
        print("DIFF " + text)

    sha_a, sha_b = file_sha256(arch_a), file_sha256(arch_b)
    print("archive A: %s, sha256 %s" % (arch_a, sha_a))
    print("archive B: %s, sha256 %s" % (arch_b, sha_b))
    tops_a, ent_a = scan(arch_a, deb_a)
    tops_b, ent_b = scan(arch_b, deb_b)
    if len(tops_a) != 1 or tops_a != tops_b:
        diff("top directory: %s against %s" % (" ".join(sorted(tops_a)), " ".join(sorted(tops_b))))
    else:
        print("top directory: %s, the same" % next(iter(tops_a)))

    only_a, only_b = sorted(set(ent_a) - set(ent_b)), sorted(set(ent_b) - set(ent_a))
    for side, names in (("A", only_a), ("B", only_b)):
        for n in names[:20]:
            diff("%s in %s only" % (n, side))
        if len(names) > 20:
            diff("… and %d others in %s only" % (len(names) - 20, side))
    common = sorted(set(ent_a) & set(ent_b))
    modes = [n for n in common if ent_a[n][1] != ent_b[n][1]]
    print("paths: %d against %d, %d in common; different modes: %d%s" % (
        len(ent_a), len(ent_b), len(common), len(modes), (" (%s)" % ", ".join(modes[:5])) if modes else ""))

    other_same, other_diff, packages_note, changes_same = 0, [], "", []
    debs = []
    for n in common:
        ka, kb = ent_a[n], ent_b[n]
        if ka[0] != kb[0]:
            diff("%s: %s against %s" % (n, ka[0], kb[0]))
            continue
        if ka[0] == "link" and ka[2] != kb[2]:
            diff("%s: link to %s against %s" % (n, ka[2], kb[2]))
        if ka[0] != "file":
            continue
        if n.endswith(".deb"):
            debs.append(n)
            continue
        if ka[2] == kb[2]:
            other_same += 1
        elif os.path.basename(n) == "Packages" and ka[3] is not None and kb[3] is not None \
                and packages_without_hashes(ka[3]) == packages_without_hashes(kb[3]):
            other_same += 1
            packages_note = " (%s identical without its checksum and size fields)" % n
        elif n.endswith(".changes") and ka[3] is not None and kb[3] is not None \
                and changes_without_buildinfo(ka[3]) == changes_without_buildinfo(kb[3]):
            other_same += 1
            changes_same.append(n)
        else:
            other_diff.append(n)
            diff("%s: different content" % n)
    if changes_same:
        print(".changes files identical without the lines of their .buildinfo: %d (%s%s)" % (
            len(changes_same), ", ".join(os.path.basename(c) for c in changes_same[:3]),
            " …" if len(changes_same) > 3 else ""))
    print("files other than .deb: %d identical, %d different%s" % (other_same, len(other_diff), packages_note))

    names = {os.path.basename(n).split("_")[0]: os.path.basename(n) for n in debs}
    epoch_same = 0
    for pkg in EPOCH:
        if pkg not in names:
            diff("%s: epoch package missing from both archives or from one" % pkg)
            continue
        a, b = os.path.join(deb_a, names[pkg]), os.path.join(deb_b, names[pkg])
        if file_sha256(a) == file_sha256(b):
            epoch_same += 1
        else:
            cats, leaves = members(cdeb, a, b)
            diff("%s: epoch package, different bytes; %s%s" % (
                names[pkg], ", ".join(sorted(cats)) or "identical members",
                ("; " + "; ".join(leaves[:10])) if leaves else ""))
    print("epoch packages: %d/%d bit-for-bit identical" % (epoch_same, len(EPOCH)))

    bit, same_content, hours, content_diff = 0, 0, 0, 0
    for pkg in sorted(set(names) - set(EPOCH)):
        a, b = os.path.join(deb_a, names[pkg]), os.path.join(deb_b, names[pkg])
        if file_sha256(a) == file_sha256(b):
            bit += 1
            print("OK %s: bit-for-bit identical" % names[pkg])
            continue
        cats, leaves = members(cdeb, a, b)
        if cats & DIFF_CATS:
            ok, why = deb_hours_only(cdeb, a, b)
            if ok:
                hours += 1
                print("OK %s: times only; %d file(s) whose times alone change: %s%s" % (
                    names[pkg], len(why), ", ".join(why[:5]), " …" if len(why) > 5 else ""))
                continue
            content_diff += 1
            diff("%s: %s; %s; not times only: %s" % (
                names[pkg], ", ".join(sorted(cats)), "; ".join(leaves[:10]) + (" …" if len(leaves) > 10 else ""), why))
        else:
            same_content += 1
            print("OK %s: same content; differences %s" % (names[pkg], ", ".join(sorted(cats)) or "none"))
    others = len(set(names) - set(EPOCH))
    print("other .deb: %d, of which %d bit-for-bit identical, %d with the same content, %d with times only, %d with a difference" % (
        others, bit, same_content, hours, content_diff))

    print("comparer-archives: epoch .deb %d/%d bit-for-bit; other .deb %d bit-for-bit, %d with the same content, "
          "%d with times only, %d with a difference; other than .deb %d identical, %d different; archives %s; %d DIFF" % (
              epoch_same, len(EPOCH), bit, same_content, hours, content_diff, other_same, len(other_diff),
              "identical" if sha_a == sha_b else "with different checksums", len(diffs)))
    return 1 if diffs else 0


if __name__ == "__main__":
    sys.exit(main())
