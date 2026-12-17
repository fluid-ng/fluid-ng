#!/usr/bin/env python3
"""The links a package does not declare, and the version bounds that do not hold (docs/dependances-tiers.md,
section 6).

    python3 -I outils/dependances/liens.py --producteurs <répertoire|.deb>... [--references <répertoire|.deb>...]
                                           [--cache <fichier>] [--] <.deb>...

(--producteurs and --references take several values: end them with -- or with another option.)

Links. For every ELF object of the packages checked, each NEEDED that its RUNPATH (else its RPATH) resolves to a
file of another package must have that package in its Depends or Pre-Depends, by name: a dependency through a third
package does not count. The producers are the packages where the NEEDED are looked for (a directory is searched
recursively); the packages checked count among them. A NEEDED that resolves to no producer is left to Ubuntu, unless
it is an orphan (below). -dbg and -dbgsym packages are not checked, nor anything under usr/lib/debug.
A link listed in EXCEPTIONS is reported apart, with its reason, and never counts as undeclared.

Orphans. A NEEDED that resolves to no producer, but that an older version of a producer (--references) shipped in a
directory of the object's search path, is an orphan link: the library left our packages, most often because its
producer changed soname (libldap-2.5.so.0 to libldap.so.2) and the object was not rebuilt. The loader then takes a
library of the system of the same name, or none. It is reported whether or not the package declares the producer.
Every package of --references named like a producer is read for it.

Bounds. For each declared link, every version of the producer known here that the Depends accepts must ship the
library at the path where the object finds it, and must define every symbol version the object needs
(.gnu.version_r: OPENSSL_3.2.0 of libssl.so.3; defined in .gnu.version_d). The versions known are those of the
producers, and of --references: older packages, such as our mirror of Zimbra's repository, of which only the packages
named like a producer are read. A version that the Depends accepts and that lacks the file, or some symbol version,
is reported, with what it lacks.

Prints one JSON object: {"liens_non_declares": [...], "liens_exceptes": [...], "liens_orphelins": [...],
"bornes_insuffisantes": [...]}.
- A link: {"paquet", "soname", "producteur", "objets" (how many objects of the package need it), "exemple" (one of
  them)}, plus "raison" for an exception.
- An orphan: {"paquet", "soname", "producteur" (who shipped it), "versions" (the known versions of the producer that
  shipped it), "chemin" (where), "objets", "exemple"}.
- A bound: {"paquet", "soname", "producteur", "declare" (what the Depends says of the producer),
  "version_producteur" (a version it accepts), "manque" (the symbol versions that version lacks), "exemple"}, plus
  "fichier_absent" (the library path) when that version does not ship the library at all; "manque" then lists every
  symbol version needed, possibly none.
Exit code 0 whatever it finds: chaine.py records the result of each recipe in chaine.jsonl without failing it;
making it fatal is for assembler.py, later.
--cache keeps, for each package read, its library paths and the symbol versions they define, keyed by path, size
and mtime.
Standard library and outils/depot/depot.py; a zstd-compressed package needs Python 3.14, or dpkg-deb.
"""

import argparse
import bz2
import functools
import gzip
import io
import json
import lzma
import os
import posixpath
import re
import struct
import subprocess
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "depot"))
import depot  # noqa: E402

# Links that are known and left as they are, each with its reason. Taking one out, or adding one, is a decision
# made in the code, not on the command line. Keyed by (package, producer), for both suites.
EXCEPTIONS = {
    ("zimbra-clamav", "zimbra-curl-lib"):
        "clamav se construit contre le libcurl d'Ubuntu et charge le nôtre par son RUNPATH ; "
        "le construire contre zimbra-curl-dev est différé (docs/dependances-tiers.md, section 4)",
    ("zimbra-clamav-lib", "zimbra-curl-lib"):
        "clamav se construit contre le libcurl d'Ubuntu et charge le nôtre par son RUNPATH ; "
        "le construire contre zimbra-curl-dev est différé (docs/dependances-tiers.md, section 4)",
}
DEBUG = ("-dbg", "-dbgsym")
CACHE_FORMAT = 2
DEPENDENCY = re.compile(r"^\s*([^\s(:\[]+)(?::\S+)?\s*(?:\(\s*(<<|<=|>=|>>|=|<|>)\s*([^)\s]+)\s*\))?")


# ----- reading a package -----

def data_tar(path):
    """The data.tar of a .deb, uncompressed, as bytes."""
    with open(path, "rb") as f:
        if f.read(8) != b"!<arch>\n":
            raise ValueError("%s : pas un paquet Debian" % path)
        while True:
            head = f.read(60)
            if len(head) < 60:
                break
            name = head[:16].decode("ascii", "replace").strip().rstrip("/")
            size = int(head[48:58].decode("ascii").strip())
            if not name.startswith("data.tar"):
                f.seek(size + size % 2, 1)
                continue
            raw, comp = f.read(size), name[len("data.tar"):]
            if comp == "":
                return raw
            if comp == ".gz":
                return gzip.decompress(raw)
            if comp == ".xz":
                return lzma.decompress(raw)
            if comp == ".bz2":
                return bz2.decompress(raw)
            if comp == ".zst":
                try:
                    from compression import zstd  # Python 3.14
                    return zstd.decompress(raw)
                except ImportError:
                    try:
                        r = subprocess.run(["dpkg-deb", "--fsys-tarfile", path], capture_output=True)
                    except FileNotFoundError:
                        raise ValueError("%s : zstd, et ni Python 3.14 ni dpkg-deb" % path)
                    if r.returncode:
                        raise ValueError("%s : dpkg-deb ne lit pas le paquet" % path)
                    return r.stdout
            raise ValueError("%s : %s inconnu" % (path, name))
    raise ValueError("%s : data.tar absent" % path)


def members(path):
    """(absolute path in the package, tarfile member, open tarfile) of every entry of the package's data."""
    with tarfile.open(fileobj=io.BytesIO(data_tar(path)), mode="r:") as t:
        for m in t:
            name = posixpath.normpath("/" + m.name.lstrip("./"))
            yield name, m, t


def control(path):
    """Package name, version, and its Pre-Depends and Depends as clauses: [[(name, operator, version)...]...]."""
    fields = depot.parse_control(depot.control_text(path), path)
    clauses = []
    for kind in ("Pre-Depends", "Depends"):
        for clause in (depot.field(fields, kind) or "").replace("\n", " ").split(","):
            alternatives = [m.groups() for m in (DEPENDENCY.match(a) for a in clause.split("|")) if m]
            if alternatives:
                clauses.append(alternatives)
    return depot.field(fields, "Package"), depot.field(fields, "Version"), clauses


# ----- versions, as dpkg compares them -----

def _order(c):
    if c.isdigit():
        return 0
    if c.isalpha():
        return ord(c)
    if c == "~":
        return -1
    return ord(c) + 256


def _verrevcmp(a, b):
    i = j = 0
    while i < len(a) or j < len(b):
        first_diff = 0
        while (i < len(a) and not a[i].isdigit()) or (j < len(b) and not b[j].isdigit()):
            ac = _order(a[i]) if i < len(a) else 0
            bc = _order(b[j]) if j < len(b) else 0
            if ac != bc:
                return ac - bc
            i += 1
            j += 1
        while i < len(a) and a[i] == "0":
            i += 1
        while j < len(b) and b[j] == "0":
            j += 1
        while i < len(a) and a[i].isdigit() and j < len(b) and b[j].isdigit():
            if not first_diff:
                first_diff = ord(a[i]) - ord(b[j])
            i += 1
            j += 1
        if i < len(a) and a[i].isdigit():
            return 1
        if j < len(b) and b[j].isdigit():
            return -1
        if first_diff:
            return first_diff
    return 0


def vercmp(a, b):
    """<0, 0 or >0, as dpkg --compare-versions."""
    def split(v):
        epoch, rest = v.split(":", 1) if ":" in v else ("0", v)
        upstream, _, revision = rest.rpartition("-") if "-" in rest else (rest, "", "")
        return int(epoch or 0), upstream, revision
    (ea, ua, ra), (eb, ub, rb) = split(a), split(b)
    return (ea - eb) or _verrevcmp(ua, ub) or _verrevcmp(ra, rb)


OPS = {"<<": lambda c: c < 0, "<=": lambda c: c <= 0, "<": lambda c: c <= 0, "=": lambda c: c == 0,
       ">=": lambda c: c >= 0, ">": lambda c: c >= 0, ">>": lambda c: c > 0}


def accepts(clauses, producer, version):
    """Whether the Depends let this version of the producer in: in every clause that names the producer, one of
    the alternatives that name it allows that version. The other alternatives of a clause do not matter here."""
    for clause in clauses:
        mine = [(op, ver) for name, op, ver in clause if name == producer]
        if mine and not any(op is None or OPS[op](vercmp(version, ver)) for op, ver in mine):
            return False
    return True


def declared(clauses, producer):
    return ", ".join(" | ".join(n + (" (%s %s)" % (op, v) if op else "") for n, op, v in clause)
                     for clause in clauses if any(n == producer for n, _, _ in clause))


# ----- ELF -----

def dynamic(data):
    """SONAME, NEEDED, RUNPATH, RPATH, the symbol versions needed from each library (verneed: {soname: [...]}) and
    those defined (verdef), from the PT_DYNAMIC segment of an ELF object; None when it has none (static,
    relocatable, or not an ELF object)."""
    if len(data) < 52 or data[:4] != b"\x7fELF" or data[4] not in (1, 2) or data[5] not in (1, 2):
        return None
    e = "<" if data[5] == 1 else ">"
    if data[4] == 2:  # ELF64: p_type, p_flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_align
        (phoff,) = struct.unpack_from(e + "Q", data, 0x20)
        phentsize, phnum = struct.unpack_from(e + "HH", data, 0x36)
        ph, dyn, pick = e + "IIQQQQQQ", e + "qQ", (0, 2, 3, 5)
    else:             # ELF32: p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, p_align
        (phoff,) = struct.unpack_from(e + "I", data, 0x1C)
        phentsize, phnum = struct.unpack_from(e + "HH", data, 0x2A)
        ph, dyn, pick = e + "IIIIIIII", e + "iI", (0, 1, 2, 4)
    loads, segment = [], None
    for i in range(phnum):
        f = struct.unpack_from(ph, data, phoff + i * phentsize)
        ptype, offset, vaddr, filesz = (f[k] for k in pick)
        if ptype == 1:      # PT_LOAD
            loads.append((vaddr, offset, filesz))
        elif ptype == 2:    # PT_DYNAMIC
            segment = (offset, filesz)
    if not segment:
        return None
    entries, step = [], struct.calcsize(dyn)
    for pos in range(segment[0], segment[0] + segment[1] - step + 1, step):
        tag, val = struct.unpack_from(dyn, data, pos)
        if tag == 0:        # DT_NULL
            break
        entries.append((tag, val))

    def tag_value(tag):
        return next((v for t, v in entries if t == tag), None)

    def file_offset(address):
        return next((offset + address - vaddr for vaddr, offset, size in loads
                     if address is not None and vaddr <= address < vaddr + size), None)

    base = file_offset(tag_value(5))  # DT_STRTAB, an address
    if base is None:
        return None

    def string(o):
        return data[base + o:data.index(b"\0", base + o)].decode("utf-8", "replace")

    out = {"soname": None, "needed": [], "runpath": None, "rpath": None, "verneed": {}, "verdef": []}
    for tag, val in entries:
        if tag == 1:        # DT_NEEDED
            out["needed"].append(string(val))
        elif tag == 14:     # DT_SONAME
            out["soname"] = string(val)
        elif tag == 29:     # DT_RUNPATH
            out["runpath"] = string(val)
        elif tag == 15:     # DT_RPATH
            out["rpath"] = string(val)
    # .gnu.version_r: Elf_Verneed (vn_version, vn_cnt, vn_file, vn_aux, vn_next), each followed by vn_cnt
    # Elf_Vernaux (vna_hash, vna_flags, vna_other, vna_name, vna_next); the same layout in ELF32 and ELF64.
    pos, count = file_offset(tag_value(0x6ffffffe)), tag_value(0x6fffffff) or 0  # DT_VERNEED, DT_VERNEEDNUM
    for _ in range(count if pos is not None else 0):
        _, cnt, vn_file, vn_aux, vn_next = struct.unpack_from(e + "HHIII", data, pos)
        names, aux = set(), pos + vn_aux
        for _ in range(cnt):
            _, _, _, vna_name, vna_next = struct.unpack_from(e + "IHHII", data, aux)
            names.add(string(vna_name))
            if not vna_next:
                break
            aux += vna_next
        library = string(vn_file)
        out["verneed"][library] = sorted(set(out["verneed"].get(library, [])) | names)
        if not vn_next:
            break
        pos += vn_next
    # .gnu.version_d: Elf_Verdef (vd_version, vd_flags, vd_ndx, vd_cnt, vd_hash, vd_aux, vd_next); the first
    # Elf_Verdaux (vda_name, vda_next) names the version. VER_FLG_BASE (1) is the file's own name.
    pos, count = file_offset(tag_value(0x6ffffffc)), tag_value(0x6ffffffd) or 0  # DT_VERDEF, DT_VERDEFNUM
    for _ in range(count if pos is not None else 0):
        _, flags, _, cnt, _, vd_aux, vd_next = struct.unpack_from(e + "HHHHIII", data, pos)
        if cnt and not flags & 1:
            (vda_name,) = struct.unpack_from(e + "I", data, pos + vd_aux)
            out["verdef"].append(string(vda_name))
        if not vd_next:
            break
        pos += vd_next
    out["verdef"] = sorted(set(out["verdef"]))
    return out


def search_path(info, obj):
    """The directories the dynamic loader tries from this object's own entries: RUNPATH, else RPATH."""
    value = info["runpath"] if info["runpath"] is not None else (info["rpath"] or "")
    origin = posixpath.dirname(obj)
    return [posixpath.normpath(d.replace("${ORIGIN}", origin).replace("$ORIGIN", origin))
            for d in value.split(":") if d]


def read_elf(f, head):
    try:
        return dynamic(head + f.read())
    except (struct.error, ValueError, IndexError):
        return None


# ----- producers -----

def package_info(path):
    """Name, version, and every path of the package whose name has .so in it: links with what they point to
    (cibles), ELF files with the symbol versions they define (versions)."""
    name, version, _ = control(path)
    paths, targets, versions = [], {}, {}
    for full, m, t in members(path):
        if ".so" not in posixpath.basename(full):
            continue
        if m.issym():
            target = m.linkname if m.linkname.startswith("/") else posixpath.join(posixpath.dirname(full), m.linkname)
            targets[full] = posixpath.normpath(target)
        elif m.islnk():
            targets[full] = posixpath.normpath("/" + m.linkname.lstrip("./"))
        elif m.isfile():
            f = t.extractfile(m)
            head = f.read(4)
            if head == b"\x7fELF":
                info = read_elf(f, head)
                versions[full] = info["verdef"] if info else []
        else:
            continue
        paths.append(full)
    return {"paquet": name, "version": version, "chemins": sorted(paths), "cibles": targets, "versions": versions}


def resolve(info, path):
    """The ELF file a library path of this package leads to, through its links; None if the package has none."""
    for _ in range(16):
        if path not in info["cibles"]:
            break
        path = info["cibles"][path]
    return path if path in info["versions"] else None


class Cache:
    """package_info() of each .deb, kept in a JSON file between runs, keyed by path, size and mtime."""

    def __init__(self, path):
        self.path, self.entries = path, {}
        if path and os.path.exists(path):
            try:
                loaded = json.load(open(path, encoding="utf-8"))
                if loaded.get("format") == CACHE_FORMAT:
                    self.entries = loaded["paquets"]
            except (ValueError, KeyError, AttributeError):
                self.entries = {}

    def info(self, deb):
        st, key = os.stat(deb), os.path.abspath(deb)
        hit = self.entries.get(key)
        if not hit or hit["taille"] != st.st_size or hit["mtime_ns"] != st.st_mtime_ns:
            hit = dict(package_info(deb), taille=st.st_size, mtime_ns=st.st_mtime_ns)
            self.entries[key] = hit
        return hit

    def save(self):
        if not self.path:
            return
        kept = {}
        for key, hit in self.entries.items():
            try:
                st = os.stat(key)
            except OSError:
                continue
            if hit["taille"] == st.st_size and hit["mtime_ns"] == st.st_mtime_ns:
                kept[key] = hit
        with open(self.path + ".tmp", "w", encoding="utf-8") as f:
            json.dump({"format": CACHE_FORMAT, "paquets": kept}, f)
        os.replace(self.path + ".tmp", self.path)


def debs_under(items):
    out = []
    for item in items:
        if os.path.isdir(item):
            for root, _, files in os.walk(item):
                out.extend(os.path.join(root, f) for f in files if f.endswith(".deb"))
        else:
            out.append(item)
    return sorted(set(out))


# ----- the check -----

def check(checked, producers, cache_path=None, references=()):
    """{"liens_non_declares", "liens_exceptes", "liens_orphelins", "bornes_insuffisantes"} for the checked
    packages."""
    cache = Cache(cache_path)
    index, known = {}, {}
    for deb in debs_under(list(producers) + list(checked)):
        info = cache.info(deb)
        for lib in info["chemins"]:
            index.setdefault(lib, set()).add(info["paquet"])
        known.setdefault(info["paquet"], []).append(info)
    found, needs, unresolved = {}, {}, {}
    for path in sorted(checked):
        package, _, clauses = control(path)
        if package.endswith(DEBUG):
            continue
        depends = {name for clause in clauses for name, _, _ in clause}
        for name, m, t in members(path):
            if not m.isfile() or name.startswith("/usr/lib/debug/"):
                continue
            f = t.extractfile(m)
            head = f.read(4)
            if head != b"\x7fELF":
                continue
            info = read_elf(f, head)
            if not info:
                continue
            dirs = search_path(info, name)
            for so in info["needed"]:
                lib = next((d + "/" + so for d in dirs if d + "/" + so in index), None)
                if lib is None:
                    # No producer ships it: Ubuntu's, or an orphan (looked for once the references are read).
                    if dirs:
                        miss = unresolved.setdefault((package, so), {"dirs": [], "objets": 0, "exemple": name})
                        miss["dirs"] += [d for d in dirs if d not in miss["dirs"]]
                        miss["objets"] += 1
                    continue
                owners = index[lib] - {package}
                if not owners:
                    continue
                if owners & depends:
                    # Every declared link has a bound to check: the file, and the symbol versions if any.
                    for producer in sorted(owners & depends):
                        need = needs.setdefault((package, so, producer), {
                            "lib": lib, "versions": set(), "clauses": clauses, "exemple": name})
                        need["versions"].update(info["verneed"].get(so, []))
                    continue
                for producer in sorted(owners):
                    link = found.setdefault((package, so, producer), {
                        "paquet": package, "soname": so, "producteur": producer, "objets": 0, "exemple": name})
                    link["objets"] += 1
    # The references: for the bounds, the producers of the declared links; for the orphans, any producer.
    wanted = {producer for _, _, producer in needs} | (set(known) if unresolved else set())
    older = {}
    for deb in debs_under(references) if references else []:
        if any(os.path.basename(deb).startswith(w + "_") for w in wanted):
            info = cache.info(deb)
            known.setdefault(info["paquet"], []).append(info)
            for lib in info["chemins"]:
                older.setdefault(lib, {}).setdefault(info["paquet"], set()).add(info["version"])
    orphans = []
    for (package, so), miss in sorted(unresolved.items()):
        for path in (d + "/" + so for d in miss["dirs"]):
            for producer, versions in sorted(older.get(path, {}).items()):
                orphans.append({"paquet": package, "soname": so, "producteur": producer,
                                "versions": sorted(versions, key=functools.cmp_to_key(vercmp)), "chemin": path,
                                "objets": miss["objets"], "exemple": miss["exemple"]})
    bounds = []
    for (package, so, producer), need in sorted(needs.items()):
        seen = set()
        for info in sorted(known.get(producer, []), key=functools.cmp_to_key(
                lambda a, b: vercmp(a["version"], b["version"]))):
            if info["version"] in seen:
                continue
            seen.add(info["version"])
            if not accepts(need["clauses"], producer, info["version"]):
                continue
            bound = {"paquet": package, "soname": so, "producteur": producer,
                     "declare": declared(need["clauses"], producer), "version_producteur": info["version"]}
            real = resolve(info, need["lib"])
            if real is None:
                # An accepted version that does not ship the library (a soname change): it lacks everything.
                bounds.append(dict(bound, manque=sorted(need["versions"]), fichier_absent=need["lib"],
                                   exemple=need["exemple"]))
                continue
            missing = sorted(need["versions"] - set(info["versions"][real]))
            if missing:
                bounds.append(dict(bound, manque=missing, exemple=need["exemple"]))
    cache.save()
    undeclared, excepted = [], []
    for (package, _, producer), link in sorted(found.items()):
        reason = EXCEPTIONS.get((package, producer))
        if reason:
            excepted.append(dict(link, raison=reason))
        else:
            undeclared.append(link)
    return {"liens_non_declares": undeclared, "liens_exceptes": excepted, "liens_orphelins": orphans,
            "bornes_insuffisantes": bounds}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--producteurs", nargs="+", required=True, metavar="RÉPERTOIRE|DEB")
    ap.add_argument("--references", nargs="+", default=[], metavar="RÉPERTOIRE|DEB")
    ap.add_argument("--cache")
    ap.add_argument("debs", nargs="+", metavar="DEB")
    args = ap.parse_args()
    json.dump(check(args.debs, args.producteurs, args.cache, args.references), sys.stdout, ensure_ascii=False,
              indent=1)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
