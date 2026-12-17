#!/usr/bin/env python3
"""Check, in the .deb of one build, what the build machine leaves in its packages.

    python3 -I machines-debs.py <names file> <deb>...

1. None of the names of <names file> appears in any file of any package. The file has one name per line: the names
   of the build machines, as hostname, hostname -s and hostname -f give them. Every regular file of data.tar and
   control.tar is read, with the members of a zip (jar, war…) down to two levels and a gzip-compressed file. The
   match ignores case. A name with a dot (a full name) is sought as is; a name without one (a short name) only where
   no letter or digit touches it, so that it is not found inside a longer word.
2. The fixed name build.zcs-ng.invalid appears at the six places where build.pl writes the build host
   (zimbra.buildinfo.host), and nowhere else: BuildInfoGenerated in zimbrastore.jar (zimbra-common-core-jar) and
   five files of zimbra-ldap.
3. The image merger packaged with the web client and with the admin console (the zm-ajax and zm-admin-ajax jars in
   WEB-INF/lib, the ones the build published and then used) is the sorted one: its ImageMerger.class holds the method
   sortedByName (zm-ajax and zm-admin-ajax 0001).
One line per fact, « ÉCART … » for a gap, the last one « machines-debs : … ». Code 0 without gap, 1 with, 2 for a
usage error.
"""
import gzip
import importlib.util
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import zipfile

FIXED = b"build.zcs-ng.invalid"
# Where build.pl's zimbra.buildinfo.host ends up (GA.9, both series): package, part and path, member of a zip.
EXPECTED = {
    ("zimbra-common-core-jar", "data ./opt/zimbra/lib/jars/zimbrastore.jar :: com/zimbra/cs/util/BuildInfoGenerated.class"),
    ("zimbra-ldap", "data ./opt/zimbra/common/etc/openldap/zimbra/schema/zimbra.ldif"),
    ("zimbra-ldap", "data ./opt/zimbra/common/etc/openldap/zimbra/schema/zimbra.schema"),
    ("zimbra-ldap", "data ./opt/zimbra/common/etc/openldap/zimbra/zimbra_defaultcos.ldif"),
    ("zimbra-ldap", "data ./opt/zimbra/common/etc/openldap/zimbra/zimbra_defaultexternalcos.ldif"),
    ("zimbra-ldap", "data ./opt/zimbra/common/etc/openldap/zimbra/zimbra_globalconfig.ldif"),
}
# The merger jars: package, path pattern in data.tar.
MERGERS = (
    ("zimbra-mbox-webclient-war", re.compile(r"^\./opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/lib/zm-ajax-[^/]+\.jar$")),
    ("zimbra-mbox-admin-console-war",
     re.compile(r"^\./opt/zimbra/jetty_base/webapps/zimbraAdmin/WEB-INF/lib/zm-admin-ajax-[^/]+\.jar$")),
)
MERGER_CLASS = "com/zimbra/kabuki/tools/img/ImageMerger.class"
SORTED_MARK = b"sortedByName"
# Names that are not a machine's: refused in the names file, they would match everywhere or nowhere useful.
NOT_NAMES = {"localhost", "localhost.localdomain", "localdomain", "ubuntu"}


def load_comparer_deb():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "comparer-deb.py")
    spec = importlib.util.spec_from_file_location("comparer_deb", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def tar_bytes(cdeb, deb, part):
    """The uncompressed tar of a .deb's control or data part: dpkg-deb first, which reads every compression it
    knows (zstd included, without the zstd command); comparer-deb.py's reader (ar, then the decompressor) otherwise."""
    if shutil.which("dpkg-deb"):
        flag = "--ctrl-tarfile" if part == "control" else "--fsys-tarfile"
        r = subprocess.run(["dpkg-deb", flag, deb], capture_output=True)
        if r.returncode == 0:
            return r.stdout
        raise SystemExit("dpkg-deb %s %s : %s" % (flag, deb, r.stderr.decode(errors="replace").strip()))
    return cdeb.tar_bytes(deb, part)


def name_pattern(names):
    parts = []
    for n in names:
        e = re.escape(n.encode())
        parts.append(e if "." in n else rb"(?<![A-Za-z0-9])" + e + rb"(?![A-Za-z0-9])")
    return re.compile(b"|".join(parts), re.IGNORECASE)


def context(data, m):
    a, b = max(0, m.start() - 50), min(len(data), m.end() + 30)
    s = data[a:m.start()] + b"<" + m.group(0) + b">" + data[m.end():b]
    return re.sub(rb"[^\x20-\x7e]", b".", s).decode()


def walk(data, where, visit, depth=0):
    """visit(data, where) for a file, then for each member of a zip or the content of a gzip, two levels down."""
    visit(data, where)
    if depth >= 2:
        return
    if data[:4] == b"PK\x03\x04":
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                for n in z.namelist():
                    if not n.endswith("/"):
                        walk(z.read(n), where + " :: " + n, visit, depth + 1)
        except zipfile.BadZipFile:
            pass
    elif data[:2] == b"\x1f\x8b":
        try:
            walk(gzip.decompress(data), where + " :: (gunzip)", visit, depth + 1)
        except (OSError, EOFError):
            pass


def main():
    if len(sys.argv) < 3:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    with open(sys.argv[1], encoding="utf-8") as f:
        names = sorted({l.strip() for l in f if l.strip()})
    bad = [n for n in names if n.lower() in NOT_NAMES or len(n) < 3 or not re.fullmatch(r"[A-Za-z0-9.-]+", n)]
    if not names or bad:
        print("noms : %s" % ("aucun" if not names else "refusés, pas des noms de machine : " + " ".join(bad)),
              file=sys.stderr)
        return 2
    debs = sys.argv[2:]
    cdeb = load_comparer_deb()
    pat = name_pattern(names)
    gaps = []

    def gap(text):
        gaps.append(text)
        print("ÉCART " + text)

    found_names, found_fixed, mergers = [], {}, {}
    for deb in debs:
        pkg = os.path.basename(deb).split("_")[0]

        def visit(data, where):
            for m in pat.finditer(data):
                found_names.append((pkg, where, context(data, m)))
            n = data.count(FIXED)
            if n:
                found_fixed[(pkg, where)] = found_fixed.get((pkg, where), 0) + n

        for part in ("control", "data"):
            with tarfile.open(fileobj=io.BytesIO(tar_bytes(cdeb, deb, part)), mode="r:") as tf:
                for m in tf:
                    if not m.isreg():
                        continue
                    data = tf.extractfile(m).read()
                    walk(data, "%s %s" % (part, m.name), visit)
                    if part == "data":
                        for want_pkg, path_re in MERGERS:
                            if pkg == want_pkg and path_re.match(m.name):
                                mergers.setdefault(pkg, []).append((m.name, data))
    print("paquets lus : %d ; noms cherchés : %s" % (len(debs), " ".join(names)))

    # 1. The machine names.
    places = sorted({(p, w) for p, w, _ in found_names})
    for p, w in places[:30]:
        ctx = [c for pp, ww, c in found_names if (pp, ww) == (p, w)]
        gap("nom de machine dans %s | %s (%d fois) : %s" % (p, w, len(ctx), ctx[0]))
    if len(places) > 30:
        gap("… et %d autres endroits portent un nom de machine" % (len(places) - 30))
    if not places:
        print("noms de machine : aucun, dans aucun paquet")

    # 2. The fixed name, at the six places and nowhere else.
    got = set(found_fixed)
    for p, w in sorted(EXPECTED - got):
        gap("%s absent de %s | %s" % (FIXED.decode(), p, w))
    for p, w in sorted(got - EXPECTED):
        gap("%s en plus dans %s | %s (%d fois)" % (FIXED.decode(), p, w, found_fixed[(p, w)]))
    if got == EXPECTED:
        print("%s : aux %d endroits attendus, et nulle part ailleurs (%d occurrences)"
              % (FIXED.decode(), len(EXPECTED), sum(found_fixed.values())))

    # 3. The merger jars.
    for want_pkg, _ in MERGERS:
        jars = mergers.get(want_pkg, [])
        if not any(os.path.basename(d).split("_")[0] == want_pkg for d in debs):
            gap("%s : paquet absent" % want_pkg)
            continue
        if len(jars) != 1:
            gap("%s : %d jar d'assemblage d'images, 1 attendu" % (want_pkg, len(jars)))
            continue
        path, data = jars[0]
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as z:
                cls = z.read(MERGER_CLASS)
        except (zipfile.BadZipFile, KeyError):
            gap("%s : %s sans %s" % (want_pkg, os.path.basename(path), MERGER_CLASS))
            continue
        if SORTED_MARK in cls:
            print("%s : %s, assemblage trié (%s)" % (want_pkg, os.path.basename(path), SORTED_MARK.decode()))
        else:
            gap("%s : %s, assemblage NON trié (pas de %s dans ImageMerger.class)"
                % (want_pkg, os.path.basename(path), SORTED_MARK.decode()))

    print("machines-debs : %d paquets, %d endroits avec un nom de machine, %s à %d endroits sur %d attendus, %d ÉCART"
          % (len(debs), len(places), FIXED.decode(), len(got & EXPECTED), len(EXPECTED), len(gaps)))
    return 1 if gaps else 0


if __name__ == "__main__":
    sys.exit(main())
