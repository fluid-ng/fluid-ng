#!/usr/bin/env python3
"""Essays of outils/dependances/liens.py, on packages and ELF objects made here (standard library only):

    python3 -I outils/dependances/essais/liens.py

Each ELF object is the least the loader would read: a header, a PT_LOAD, a PT_DYNAMIC and its string table, in
ELF64 little-endian or ELF32 big-endian. Each .deb is debian-binary, control.tar.gz and a data.tar (gz, xz, and
zst when Python has it). Exit code 1 if a point fails.
"""

import gzip
import importlib.util
import io
import json
import lzma
import os
import shutil
import struct
import sys
import tarfile
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("liens", os.path.join(HERE, "..", "liens.py"))
liens = importlib.util.module_from_spec(spec)
spec.loader.exec_module(liens)

EPOCH = 1794096000
BASE = 0x400000


def elf(needed=(), soname=None, runpath=None, rpath=None, bits=64, big=False, verneed=None, verdef=None):
    """An ELF shared object with these dynamic entries; verneed {library: [versions]} and verdef [versions] give
    it a .gnu.version_r and a .gnu.version_d."""
    e = ">" if big else "<"
    verneed, verdef = verneed or {}, verdef or []
    strings, offsets = b"\0", {}
    for s in (list(needed) + [x for x in (soname, runpath, rpath) if x] + list(verneed)
              + [v for vs in verneed.values() for v in vs] + list(verdef) + ["base"]):
        if s not in offsets:
            offsets[s] = len(strings)
            strings += s.encode() + b"\0"
    tags = [(1, offsets[n]) for n in needed]
    tags += [(14, offsets[soname])] if soname else []
    tags += [(29, offsets[runpath])] if runpath else []
    tags += [(15, offsets[rpath])] if rpath else []
    ehsize, phentsize = (64, 56) if bits == 64 else (52, 32)
    strtab_off = ehsize + 2 * phentsize
    vn_off = (strtab_off + len(strings) + 3) & ~3
    vn = b""
    for i, (lib, names) in enumerate(verneed.items()):  # Elf_Verneed, then its Elf_Vernaux
        last = i == len(verneed) - 1
        vn += struct.pack(e + "HHIII", 1, len(names), offsets[lib], 16, 0 if last else 16 + 16 * len(names))
        for j, n in enumerate(names):
            vn += struct.pack(e + "IHHII", 0, 0, 2 + j, offsets[n], 0 if j == len(names) - 1 else 16)
    vd_off = vn_off + len(vn)
    vd = b""
    defs = [("base", 1)] + [(n, 0) for n in verdef] if verdef else []
    for i, (n, flags) in enumerate(defs):              # Elf_Verdef and its one Elf_Verdaux
        vd += struct.pack(e + "HHHHIII", 1, flags, i + 1, 1, 0, 20, 0 if i == len(defs) - 1 else 28)
        vd += struct.pack(e + "II", offsets[n], 0)
    dyn_off = (vd_off + len(vd) + 7) & ~7
    tags += [(0x6ffffffe, BASE + vn_off), (0x6fffffff, len(verneed))] if verneed else []
    tags += [(0x6ffffffc, BASE + vd_off), (0x6ffffffd, len(defs))] if defs else []
    tags += [(5, BASE + strtab_off), (0, 0)]
    dynfmt = e + ("qQ" if bits == 64 else "iI")
    dyn = b"".join(struct.pack(dynfmt, t, v) for t, v in tags)
    total = dyn_off + len(dyn)
    ident = b"\x7fELF" + bytes([2 if bits == 64 else 1, 2 if big else 1, 1]) + b"\0" * 9
    if bits == 64:
        head = ident + struct.pack(e + "HHIQQQIHHHHHH", 3, 62, 1, 0, ehsize, 0, 0, ehsize, phentsize, 2, 64, 0, 0)
        load = struct.pack(e + "IIQQQQQQ", 1, 5, 0, BASE, BASE, total, total, 0x1000)
        dynamic = struct.pack(e + "IIQQQQQQ", 2, 6, dyn_off, BASE + dyn_off, BASE + dyn_off, len(dyn), len(dyn), 8)
    else:
        head = ident + struct.pack(e + "HHIIIIIHHHHHH", 3, 8, 1, 0, ehsize, 0, 0, ehsize, phentsize, 2, 40, 0, 0)
        load = struct.pack(e + "IIIIIIII", 1, 0, BASE, BASE, total, total, 5, 0x1000)
        dynamic = struct.pack(e + "IIIIIIII", 2, dyn_off, BASE + dyn_off, BASE + dyn_off, len(dyn), len(dyn), 6, 4)
    body = head + load + dynamic + strings
    body += b"\0" * (vn_off - len(body)) + vn + vd
    return body + b"\0" * (dyn_off - len(body)) + dyn


def tar(entries):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as t:
        for name, data in entries:
            info = tarfile.TarInfo("./" + name.lstrip("/"))
            info.mtime, info.uname, info.gname = EPOCH, "root", "root"
            if isinstance(data, tuple):     # ("->", target): a symbolic link
                info.type, info.linkname, info.mode = tarfile.SYMTYPE, data[1], 0o777
                t.addfile(info)
            else:
                info.size, info.mode = len(data), 0o755
                t.addfile(info, io.BytesIO(data))
    return raw.getvalue()


def deb(path, package, entries, depends=None, pre_depends=None, comp="gz", version="1.0-1+zcsng1"):
    control = "Package: %s\nVersion: %s\nArchitecture: amd64\n" % (package, version)
    control += "Pre-Depends: %s\n" % pre_depends if pre_depends else ""
    control += "Depends: %s\n" % depends if depends else ""
    control += "Description: essai\n"
    data = tar(entries)
    if comp == "gz":
        data = gzip.compress(data, mtime=0)
    elif comp == "xz":
        data = lzma.compress(data)
    elif comp == "zst":
        from compression import zstd
        data = zstd.compress(data)
    parts = [("debian-binary", b"2.0\n"), ("control.tar.gz", gzip.compress(tar([("control", control.encode())]),
                                                                          mtime=0)), ("data.tar." + comp, data)]
    with open(path, "wb") as f:
        f.write(b"!<arch>\n")
        for name, blob in parts:
            f.write(("%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, 0, 0, 0, "100644", len(blob))).encode())
            f.write(blob + (b"\n" if len(blob) % 2 else b""))
    return path


def main():
    work = tempfile.mkdtemp(prefix="liens.")
    failures = 0

    def expect(label, got, want):
        nonlocal failures
        if got == want:
            print("ok    " + label)
        else:
            print("ÉCHEC %s\n        obtenu  %r\n        attendu %r" % (label, got, want))
            failures += 1

    try:
        P, C = os.path.join(work, "producteurs"), os.path.join(work, "controles")
        os.makedirs(P)
        os.makedirs(C)
        L = "/opt/zimbra/common/lib"
        zst = sys.version_info >= (3, 14)
        deb(P + "/libfoo.deb", "zimbra-libfoo-lib", [
            (L + "/libfoo.so.1.2.3", elf(soname="libfoo.so.1")), (L + "/libfoo.so.1", ("->", "libfoo.so.1.2.3"))],
            comp="xz")
        deb(P + "/curl.deb", "zimbra-curl-lib", [(L + "/libcurl.so.4.8.0", elf(soname="libcurl.so.4")),
                                                 (L + "/libcurl.so.4", ("->", "libcurl.so.4.8.0"))])
        deb(P + "/a.deb", "zimbra-a", [("/opt/a/libdup.so.1", elf(soname="libdup.so.1"))])
        deb(P + "/b.deb", "zimbra-b", [("/opt/b/libdup.so.1", elf(soname="libdup.so.1"))],
            comp="zst" if zst else "gz")
        user = elf(needed=["libfoo.so.1", "libc.so.6"], runpath=L)

        def one(package, entries, **kw):
            path = deb(os.path.join(C, package + ".deb"), package, entries, **kw)
            got = liens.check([path], [P])
            return ([(l["paquet"], l["soname"], l["producteur"], l["objets"]) for l in got["liens_non_declares"]],
                    [(l["paquet"], l["producteur"]) for l in got["liens_exceptes"]])

        expect("lien déclaré, avec une version", one("zimbra-bon", [("/opt/zimbra/common/bin/bon", user)],
                                                     depends="libc6 (>= 2.34), zimbra-libfoo-lib (>= 1.2)"), ([], []))
        expect("lien non déclaré", one("zimbra-oubli", [("/opt/zimbra/common/bin/oubli", user)], depends="libc6"),
               ([("zimbra-oubli", "libfoo.so.1", "zimbra-libfoo-lib", 1)], []))
        expect("deux objets, un lien", one("zimbra-deux", [("/opt/zimbra/common/bin/x", user),
                                                          ("/opt/zimbra/common/bin/y", user)]),
               ([("zimbra-deux", "libfoo.so.1", "zimbra-libfoo-lib", 2)], []))
        expect("une alternative suffit", one("zimbra-alt", [("/opt/zimbra/common/bin/alt", user)],
                                             depends="libfoo1 | zimbra-libfoo-lib:amd64"), ([], []))
        expect("Pre-Depends compte", one("zimbra-pre", [("/opt/zimbra/common/bin/pre", user)],
                                         pre_depends="zimbra-libfoo-lib"), ([], []))
        expect("$ORIGIN résolu", one("zimbra-origine", [("/opt/zimbra/common/bin/o",
                                                         elf(needed=["libfoo.so.1"], runpath="$ORIGIN/../lib"))]),
               ([("zimbra-origine", "libfoo.so.1", "zimbra-libfoo-lib", 1)], []))
        expect("RPATH sans RUNPATH", one("zimbra-rpath", [("/opt/zimbra/common/bin/r",
                                                           elf(needed=["libfoo.so.1"], rpath=L))]),
               ([("zimbra-rpath", "libfoo.so.1", "zimbra-libfoo-lib", 1)], []))
        expect("RUNPATH l'emporte sur RPATH", one("zimbra-deuxchemins", [(
            "/opt/zimbra/common/bin/d", elf(needed=["libfoo.so.1"], runpath="/opt/ailleurs", rpath=L))]), ([], []))
        expect("sans RUNPATH ni RPATH, rien", one("zimbra-nu", [("/opt/zimbra/common/bin/n",
                                                                 elf(needed=["libfoo.so.1"]))]), ([], []))
        expect("le paquet lui-même", one("zimbra-soi", [(L + "/libbar.so.1", elf(soname="libbar.so.1")),
                                                        ("/opt/zimbra/common/bin/s",
                                                         elf(needed=["libbar.so.1"], runpath=L))]), ([], []))
        expect("le premier répertoire du RUNPATH", one("zimbra-ordre", [(
            "/opt/zimbra/common/bin/o", elf(needed=["libdup.so.1"], runpath="/opt/b:/opt/a"))], depends="zimbra-b"),
            ([], []))
        expect("le premier répertoire, non déclaré", one("zimbra-ordre2", [(
            "/opt/zimbra/common/bin/o", elf(needed=["libdup.so.1"], runpath="/opt/b:/opt/a"))], depends="zimbra-a"),
            ([("zimbra-ordre2", "libdup.so.1", "zimbra-b", 1)], []))
        expect("ELF32 grand-boutiste", one("zimbra-gb", [("/opt/zimbra/common/bin/g", elf(
            needed=["libfoo.so.1"], runpath=L, bits=32, big=True))], comp="xz"),
            ([("zimbra-gb", "libfoo.so.1", "zimbra-libfoo-lib", 1)], []))
        expect("paquet -dbg ignoré", one("zimbra-oubli-dbg", [("/opt/zimbra/common/bin/oubli", user)]), ([], []))
        expect("usr/lib/debug ignoré", one("zimbra-debug", [("/usr/lib/debug/.build-id/ab/cd.debug", user)]),
               ([], []))
        expect("fichier qui n'est pas ELF", one("zimbra-texte", [("/opt/zimbra/common/bin/script",
                                                                  b"#!/bin/sh\necho\n")]), ([], []))
        expect("ELF tronqué", one("zimbra-tronque", [("/opt/zimbra/common/bin/t", user[:40])]), ([], []))
        expect("exception, avec sa raison", one("zimbra-clamav", [("/opt/zimbra/common/bin/clamscan", elf(
            needed=["libcurl.so.4"], runpath=L))], depends="libcurl4"), ([], [("zimbra-clamav", "zimbra-curl-lib")]))

        for bits, big in ((64, False), (32, True)):
            got = liens.dynamic(elf(needed=["libv.so.1"], soname="libw.so.1", verneed={"libv.so.1": ["V_1", "V_2"]},
                                    verdef=["W_1", "W_2"], bits=bits, big=big))
            expect("versions de symboles lues (ELF%d)" % bits, (got["verneed"], got["verdef"]),
                   ({"libv.so.1": ["V_1", "V_2"]}, ["W_1", "W_2"]))
        for a, b, want in (("1.0~rc1", "1.0", -1), ("1:0.1", "2.0", 1), ("3.0.9-1zimbra8.8b1.22.04", "3.5.9-1zimbra8.7b1", -1),
                           ("3.5.9-1zimbra8.8b1.22.04+zcsng1", "3.5.9-1zimbra8.7b1", 1), ("1.0", "1.0-0", 0),
                           ("1.0a", "1.0+", -1), ("2.10", "2.9", 1)):
            got = liens.vercmp(a, b)
            expect("vercmp %s %s" % (a, b), (got > 0) - (got < 0), want)

        # zimbra-libv-lib: 2.0 among the producers defines V_1 and V_2; 1.0, only in the references, V_1 alone.
        R = os.path.join(work, "references")
        os.makedirs(R)
        deb(P + "/libv-2.deb", "zimbra-libv-lib", [
            (L + "/libv.so.1.2", elf(soname="libv.so.1", verdef=["V_1", "V_2"])), (L + "/libv.so.1", ("->", "libv.so.1.2"))],
            version="2.0-1+zcsng1")
        deb(R + "/zimbra-libv-lib_1.0-1_amd64.deb", "zimbra-libv-lib",
            [(L + "/libv.so.1", elf(soname="libv.so.1", verdef=["V_1"]))], version="1.0-1")
        with open(R + "/zimbra-autre_1.0-1_amd64.deb", "wb") as f:
            f.write(b"pas un paquet : jamais lu, faute de producteur de ce nom")
        v2 = elf(needed=["libv.so.1"], runpath=L, verneed={"libv.so.1": ["V_1", "V_2"]})

        def bound(package, obj, depends, refs=(R,)):
            path = deb(os.path.join(C, package + ".deb"), package, [("/opt/zimbra/common/bin/b", obj)], depends=depends)
            got = liens.check([path], [P], references=list(refs))
            return [(b["paquet"], b["declare"], b["version_producteur"], b["manque"]) for b in got["bornes_insuffisantes"]]

        expect("borne : (>= 2.0) suffit", bound("zimbra-borne1", v2, "zimbra-libv-lib (>= 2.0)"), [])
        expect("borne : (>= 1.0) laisse passer la 1.0, sans V_2", bound("zimbra-borne2", v2, "zimbra-libv-lib (>= 1.0)"),
               [("zimbra-borne2", "zimbra-libv-lib (>= 1.0)", "1.0-1", ["V_2"])])
        expect("borne : sans version", bound("zimbra-borne3", v2, "zimbra-libv-lib"),
               [("zimbra-borne3", "zimbra-libv-lib", "1.0-1", ["V_2"])])
        expect("borne : la 1.0 inconnue sans références", bound("zimbra-borne4", v2, "zimbra-libv-lib (>= 1.0)", refs=()), [])
        expect("borne : V_1 seul, la 1.0 suffit", bound("zimbra-borne5", elf(
            needed=["libv.so.1"], runpath=L, verneed={"libv.so.1": ["V_1"]}), "zimbra-libv-lib (>= 1.0)"), [])
        expect("borne : (= 2.0-1+zcsng1)", bound("zimbra-borne6", v2, "zimbra-libv-lib (= 2.0-1+zcsng1)"), [])
        expect("borne : (<< 2.0) n'accepte que la 1.0", bound("zimbra-borne7", v2, "zimbra-libv-lib (<< 2.0)"),
               [("zimbra-borne7", "zimbra-libv-lib (<< 2.0)", "1.0-1", ["V_2"])])
        expect("borne : en alternative, la nôtre compte", bound("zimbra-borne8", v2, "libv1 | zimbra-libv-lib (>= 1.0)"),
               [("zimbra-borne8", "libv1 | zimbra-libv-lib (>= 1.0)", "1.0-1", ["V_2"])])
        expect("borne : en alternative, (>= 2.0) suffit", bound("zimbra-borne10", v2, "libv1 | zimbra-libv-lib (>= 2.0)"),
               [])
        expect("borne : un lien non déclaré n'en a pas", bound("zimbra-borne9", v2, "libc6"), [])

        # A soname change, as OpenLDAP 2.5 to 2.6: zimbra-libw-lib 2.0, among the producers, ships libw.so.2 only;
        # 1.0, only in the references, shipped libw.so.1. Apart from P and R, so that the cache points below count
        # the same packages.
        P2, R2 = os.path.join(work, "producteurs2"), os.path.join(work, "references2")
        os.makedirs(P2)
        os.makedirs(R2)
        deb(P2 + "/libw-2.deb", "zimbra-libw-lib", [
            (L + "/libw.so.2.0.0", elf(soname="libw.so.2", verdef=["W_2"])), (L + "/libw.so.2", ("->", "libw.so.2.0.0"))],
            version="2.0-1+zcsng1")
        deb(R2 + "/zimbra-libw-lib_1.0-1_amd64.deb", "zimbra-libw-lib", [
            (L + "/libw.so.1.0.0", elf(soname="libw.so.1")), (L + "/libw.so.1", ("->", "libw.so.1.0.0"))],
            version="1.0-1")
        old_user = elf(needed=["libw.so.1", "libc.so.6"], runpath=L)

        def soname(package, obj, depends, refs=(R2,)):
            path = deb(os.path.join(C, package + ".deb"), package, [("/opt/zimbra/common/bin/w", obj)], depends=depends)
            got = liens.check([path], [P2], references=list(refs))
            return ([(o["paquet"], o["soname"], o["producteur"], o["versions"], o["objets"])
                     for o in got["liens_orphelins"]],
                    [(b["paquet"], b["version_producteur"], b["manque"], b.get("fichier_absent"))
                     for b in got["bornes_insuffisantes"]],
                    [(l["paquet"], l["soname"]) for l in got["liens_non_declares"]])

        expect("orphelin : NEEDED sans producteur, qu'une ancienne version livrait",
               soname("zimbra-ancien", old_user, "zimbra-libw-lib (>= 1.0)"),
               ([("zimbra-ancien", "libw.so.1", "zimbra-libw-lib", ["1.0-1"], 1)], [], []))
        expect("orphelin : même sans le déclarer", soname("zimbra-ancien2", old_user, "libc6"),
               ([("zimbra-ancien2", "libw.so.1", "zimbra-libw-lib", ["1.0-1"], 1)], [], []))
        expect("orphelin : sans références, laissé à Ubuntu",
               soname("zimbra-ancien3", old_user, "zimbra-libw-lib (>= 1.0)", refs=()), ([], [], []))
        expect("orphelin : hors du RUNPATH, rien", soname("zimbra-ailleurs", elf(
            needed=["libw.so.1"], runpath="/opt/ailleurs"), "zimbra-libw-lib"), ([], [], []))
        expect("orphelin : sans RUNPATH ni RPATH, rien", soname("zimbra-nu2", elf(needed=["libw.so.1"]), "libc6"),
               ([], [], []))
        new_user = elf(needed=["libw.so.2"], runpath=L, verneed={"libw.so.2": ["W_2"]})
        expect("borne : (>= 1.0) accepte la 1.0, qui n'a pas libw.so.2",
               soname("zimbra-neuf1", new_user, "zimbra-libw-lib (>= 1.0)"),
               ([], [("zimbra-neuf1", "1.0-1", ["W_2"], L + "/libw.so.2")], []))
        expect("borne : sans version, la 1.0 aussi", soname("zimbra-neuf2", new_user, "zimbra-libw-lib"),
               ([], [("zimbra-neuf2", "1.0-1", ["W_2"], L + "/libw.so.2")], []))
        expect("borne : (>= 2.0) suffit au changement de soname",
               soname("zimbra-neuf3", new_user, "zimbra-libw-lib (>= 2.0)"), ([], [], []))
        expect("borne : sans versions de symboles, le fichier manque quand même",
               soname("zimbra-neuf4", elf(needed=["libw.so.2"], runpath=L), "zimbra-libw-lib (>= 1.0)"),
               ([], [("zimbra-neuf4", "1.0-1", [], L + "/libw.so.2")], []))

        cache = os.path.join(work, "cache.json")
        path = deb(os.path.join(C, "zimbra-cache.deb"), "zimbra-cache", [("/opt/zimbra/common/bin/c", user)])
        first = liens.check([path], [P], cache)
        expect("cache : même résultat", liens.check([path], [P], cache), first)
        held = json.load(open(cache))["paquets"]
        expect("cache : un paquet par .deb", len(held), 6)
        deb(P + "/libfoo.deb", "zimbra-libfoo-lib", [(L + "/libautre.so.1", elf(soname="libautre.so.1"))])
        os.utime(P + "/libfoo.deb", ns=(0, 1))
        expect("cache : un producteur refait est relu", liens.check([path], [P], cache),
               {"liens_non_declares": [], "liens_exceptes": [], "liens_orphelins": [], "bornes_insuffisantes": []})
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("%d point(s) en échec" % failures if failures else "tout est conforme")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
