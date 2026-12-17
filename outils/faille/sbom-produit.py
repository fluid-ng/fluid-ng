#!/usr/bin/env python3
"""Product SBOM of a fluid-ng GA: every component of what fluid-ng ships, each with its exposure class, for veille-cve
(the single detection tool; the correction stays in CI).

    python3 -I outils/faille/sbom-produit.py --version 106 --date 2026-11-16 --recettes <Zimbra/packages series>
        --serie jammy=<directory of the GA's .deb for 22.04> --serie noble=<the same for 24.04>
        [--ivy <directory of ivy.xml>]... [--arbre <fluid-ng tree>] [--composants composants.json]
        --sortie <directory> [--publier <veille-cve's products directory>]

Read-only, offline. It aggregates what exists, and reads the shipped bytes where nothing says more:
  - tiers: the recipes of our Zimbra/packages series, as outils/faille/inventaire.py reads them, with their class
    from composants.json; only the recipes whose package is in the GA (by its zname) are in the SBOM;
  - zimbra: Zimbra itself, one component (its version from zimbra-core), with its CPE;
  - jar: every .jar of every package (and the .jar inside a .jar or a .war, one level), by its
    META-INF/maven/*/pom.properties; without one, by the Zimbra ivy.xml files given with --ivy (org, name and rev
    of the jar the build copied as <name>-<rev>.jar), then by the "jars" table of composants.json. Zimbra's own jars
    are counted with Zimbra. A jar left unidentified is in the SBOM as pkg:generic, counted, never left out;
  - go: the modules of every Go binary, by its build information (the section the go command writes, read here
    without the go command), checked against the package's own SBOM (<deb>.sbom.json beside it, or the components
    of the package in the sbom.json that outils/depot/assembler.py writes beside the packages): a package SBOM that
    is empty while the binary carries modules, or that differs from it, is said;
  - onlyoffice: the components of fluid-ng-office-ds's own SBOM (Document Server), as an opaque component: its
    internal dependencies are not inventoried, and produit.json says so. A module rebuilt from an upstream .deb
    (paquets/<module>/amont.json in --arbre, as zimbra-onlyoffice) is linked to the component a package SBOM
    declares with that .deb's SHA-256; none declaring it stops everything (two upstream sums that differ, or the
    upstream's components missing);
  - image: the container images the build and the tests name by digest (image@sha256:…) in the tree's tracked
    scripts, Containerfiles and JSON files (source.json names the JDK image of the Java modules);
  - paquet: each .deb itself, with its SHA-256 (no CVE source knows them; they carry what they ship).
The installed Ubuntu packages are not in it: veille-cve's per-host inventory (dpkg) covers them.

Each module's paquets/<module>/source.json, in --arbre, must give the version of its package (the tree is the
GA's), and each third party its veille.tiers names must be in the SBOM: one the package's own SBOM does not declare
is taken from source.json (tiers_modules of composants.json gives its purl) and said in controle.json; one
tiers_modules does not know stops everything.
Each package of the GA must be known: a tiers package by its recipe, a module, a package of the Zimbra archive, a
meta-package or an empty transition package by the "paquets" table of composants.json. An unknown package, a family
that table does not define, a transition package that ships a jar or a Go binary, or a component without an exposure
class, stops everything and nothing is written. The transition packages, which keep a module's former name while it
is renamed, are in the SBOM as packages, listed apart in controle.json, and never read as modules.

Writes into --sortie: composants.cdx.json (CycloneDX 1.6, the class in the property veille-cve:exposition, ours
prefixed fluid-ng:, our packages as pkg:deb/fluid-ng/…, the product fluid-ng by default), produit.json
(veille-cve's "produit" inventory, schema 1: the same purl), SHA256SUMS of the two, and controle.json
(counts per class and family, what is unidentified, unknown or missing). Both are reproducible: the date is --date,
the serial number is derived from the content. --publier copies the three files into
<products>/<produit>/<version>/, through a temporary directory renamed at the end.
Standard library; dpkg-deb, Python 3.14's compression.zstd or zstd for zstd packages.
"""

import argparse
import collections
import datetime
import gzip
import hashlib
import importlib.util
import io
import json
import lzma
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import uuid
import xml.etree.ElementTree as ET
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ORDER = ["entree", "sortie", "local", "construction", "donnees"]
FAMILLES = ["tiers", "zimbra", "amont", "jar", "go", "js", "onlyoffice", "image", "paquet"]
# The namespace of our properties, and of the purl of our packages (docs/sbom-produit.md, "Names").
NS = "fluid-ng"
# The families of the "paquets" table of composants.json (a package a recipe builds takes "tiers").
TABLE_FAMILLES = ["module", "zimbra", "meta", "transition"]
EXCLUS = [{"quoi": "les paquets Ubuntu installés (base du système et dépendances d'exécution)",
           "pourquoi": "l'inventaire par hôte de veille-cve les couvre, par dpkg"}]
OPAQUE = "composant opaque : dépendances internes non inventoriées"


def load_inventaire():
    spec = importlib.util.spec_from_file_location("inventaire", os.path.join(HERE, "inventaire.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class Refus(Exception):
    pass


# --- .deb -----------------------------------------------------------------------------------------------------

def ar_members(blob):
    if blob[:8] != b"!<arch>\n":
        raise Refus("not an ar archive")
    out, i = {}, 8
    while i + 60 <= len(blob):
        head = blob[i:i + 60]
        name = head[:16].decode("ascii").strip().rstrip("/")
        size = int(head[48:58].decode("ascii").strip())
        out[name] = blob[i + 60:i + 60 + size]
        i += 60 + size + (size & 1)
    return out


def unzstd(data):
    try:
        from compression import zstd  # Python 3.14
        return zstd.decompress(data)
    except ImportError:
        pass
    if shutil.which("zstd"):
        return subprocess.run(["zstd", "-dc"], input=data, capture_output=True, check=True).stdout
    raise Refus("zstd package: neither compression.zstd (Python 3.14), nor zstd, nor dpkg-deb")


def member_tar(name, data):
    if name.endswith(".zst"):
        data = unzstd(data)
    elif name.endswith(".xz"):
        data = lzma.decompress(data)
    elif name.endswith(".gz"):
        data = gzip.decompress(data)
    elif not name.endswith(".tar"):
        raise Refus("member %s: unknown compression" % name)
    return tarfile.open(fileobj=io.BytesIO(data))


def read_deb(path):
    """(control fields, data tar) of a .deb."""
    with open(path, "rb") as f:
        blob = f.read()
    members = ar_members(blob)
    control = next((n for n in members if n.startswith("control.tar")), None)
    data = next((n for n in members if n.startswith("data.tar")), None)
    if not control or not data:
        raise Refus("%s: control.tar or data.tar missing" % path)
    with member_tar(control, members[control]) as t:
        text = t.extractfile(next(m for m in t if m.name.lstrip("./") == "control")).read().decode("utf-8")
    fields, key = {}, None
    for line in text.splitlines():
        if line[:1] in (" ", "\t") and key:
            fields[key] += "\n" + line.strip()
        elif ":" in line:
            key, value = line.split(":", 1)
            fields[key] = value.strip()
    if data.endswith(".zst") and shutil.which("dpkg-deb"):
        tar_bytes = subprocess.run(["dpkg-deb", "--fsys-tarfile", path], capture_output=True, check=True).stdout
        return fields, hashlib.sha256(blob).hexdigest(), tarfile.open(fileobj=io.BytesIO(tar_bytes))
    return fields, hashlib.sha256(blob).hexdigest(), member_tar(data, members[data])


# --- jars -----------------------------------------------------------------------------------------------------

def properties(text):
    out = {}
    for line in text.decode("utf-8", "replace").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def manifest(text):
    out, key = {}, None
    for line in text.decode("utf-8", "replace").splitlines():
        if line.startswith(" ") and key:
            out[key] += line[1:]
        elif ":" in line:
            key, value = line.split(":", 1)
            out[key] = value.strip()
    return out


def jar_contents(blob, depth=0):
    """pom.properties of a jar, its manifest, and the jars inside it (one level)."""
    try:
        z = zipfile.ZipFile(io.BytesIO(blob))
    except zipfile.BadZipFile:
        return None
    names = z.namelist()
    poms = []
    for n in sorted(names):
        if n.startswith("META-INF/maven/") and n.endswith("/pom.properties"):
            p = properties(z.read(n))
            if p.get("groupId") and p.get("artifactId") and p.get("version"):
                poms.append((p["groupId"], p["artifactId"], p["version"]))
    mf = manifest(z.read("META-INF/MANIFEST.MF")) if "META-INF/MANIFEST.MF" in names else {}
    inner = []
    if depth == 0:
        for n in sorted(names):
            if n.endswith(".jar"):
                b = z.read(n)
                inner.append((os.path.basename(n), b))
    return {"poms": poms, "manifest": mf, "inner": inner}


def ivy_index(paths):
    """<name>-<rev>.jar → [(org, name, rev)] from every ivy.xml under the given paths."""
    index, files = collections.defaultdict(set), []
    for root in paths:
        for d, _, fs in os.walk(root):
            files += [os.path.join(d, f) for f in fs if f == "ivy.xml"]
    for f in sorted(files):
        try:
            r = ET.parse(f).getroot()
        except ET.ParseError:
            continue
        for dep in r.iter("dependency"):
            org, name, rev = dep.get("org"), dep.get("name"), dep.get("rev")
            if org and name and rev and "$" not in rev:
                index["%s-%s.jar" % (name, rev)].add((org, name, rev))
    return index, len(files)


def maven_purl(group, artifact, version):
    q = lambda s: urllib.parse.quote(s, safe=".-_+")  # noqa: E731
    return "pkg:maven/%s/%s@%s" % (q(group), q(artifact), q(version))


def stem_version(filename):
    """name and version of a jar named <name>-<version>.jar; version None without one."""
    stem = filename[:-4] if filename.endswith(".jar") else filename
    m = re.match(r"^(.*?)-(\d[\w.+~-]*)$", stem)
    return (m.group(1), m.group(2)) if m else (stem, None)


def identify_jar(filename, info, ivy, table):
    """[(how, purl, name, version)]: the jar itself first, then what it embeds by its pom.properties."""
    poms = info["poms"]
    name, version = stem_version(filename)
    out = []
    if poms:
        own = [p for p in poms if "%s-%s.jar" % (p[1], p[2]) == filename] or \
              [p for p in poms if p[1] == name] or [p for p in poms if filename.startswith(p[1])]
        how = "pom.properties"
        if not own:
            own = poms[:1]
            if len(poms) > 1:
                how = "pom.properties, le premier de plusieurs"
        first = own[0]
        out.append((how, maven_purl(*first), first[0] + ":" + first[1], first[2]))
        for p in poms:
            if p != first:
                out.append(("pom.properties, embarqué", maven_purl(*p), p[0] + ":" + p[1], p[2]))
        return out
    hits = sorted(ivy.get(filename, ()))
    if len(hits) == 1:
        org, n, rev = hits[0]
        return [("ivy.xml de Zimbra", maven_purl(org, n, rev), org + ":" + n, rev)]
    entry = table.get("jars", {}).get(filename)
    if entry:
        if entry.get("zimbra"):
            return [("zimbra", None, filename, None)]
        v = entry.get("version", version)
        how = "table jars" + (" : " + entry["note"] if entry.get("note") else "")
        return [(how, maven_purl(entry["groupe"], entry.get("artefact", name), v),
                 entry["groupe"] + ":" + entry.get("artefact", name), v)]
    if re.match(table.get("jars_zimbra", "^$"), filename):
        return [("zimbra", None, filename, None)]
    v = version or info["manifest"].get("Implementation-Version") or info["manifest"].get("Bundle-Version") or "inconnue"
    return [("non identifié", "pkg:generic/%s@%s" % (urllib.parse.quote(name, safe=".-_+"),
                                                      urllib.parse.quote(v.split()[0], safe=".-_+")), name, v)]


# --- Go -------------------------------------------------------------------------------------------------------

GO_MAGIC = b"\xff Go buildinf:"


def uvarint(b, i):
    x = s = 0
    while True:
        c = b[i]
        i += 1
        x |= (c & 0x7f) << s
        if c < 0x80:
            return x, i
        s += 7


def go_buildinfo(blob):
    """(go version, main module, [(module path, version)]) from a Go binary built by Go 1.18 or later, or None."""
    i = 0
    while True:
        # As Go's own reader (debug/buildinfo): the section starts on a 16-byte boundary; a binary that links
        # debug/buildinfo carries the magic a second time, elsewhere. Go reads the data section only; reading the
        # whole file, a candidate that does not parse (its modinfo not framed by its sentinels) is passed over.
        i = blob.find(GO_MAGIC, i)
        if i < 0 or len(blob) - i < 32:
            return None
        if i % 16:
            i = (i + 15) & ~15
            continue
        got = buildinfo_at(blob, i)
        if got:
            return got
        i += 16


def buildinfo_at(blob, i):
    if not blob[i + 15] & 2:
        return None
    try:
        p = i + 32
        n, p = uvarint(blob, p)
        version = blob[p:p + n].decode("utf-8", "replace")
        p += n
        n, p = uvarint(blob, p)
    except IndexError:
        return None
    mod = blob[p:p + n]
    if not version.startswith("go") or len(mod) != n or (mod and (len(mod) < 33 or mod[-17:-16] != b"\n")):
        return None
    mod = mod[16:-16]
    deps, main = [], None
    for line in mod.decode("utf-8", "replace").splitlines():
        f = line.split("\t")
        if f[0] == "mod" and len(f) >= 2:
            main = f[1]
        elif f[0] == "dep" and len(f) >= 3:
            deps.append((f[1], f[2]))
        elif f[0] == "=>" and len(f) >= 3 and deps:
            deps[-1] = (f[1], f[2])
    return version, main, deps


def famille_of(purl):
    """The family of a component a package's own SBOM declares, by its purl type."""
    kind = purl.split(":", 1)[1].split("/", 1)[0] if purl.startswith("pkg:") else ""
    if purl.startswith("pkg:deb/onlyoffice/"):
        return "onlyoffice"
    return {"golang": "go", "maven": "jar", "npm": "js", "oci": "image"}.get(kind, "amont")


def go_purl(path, version):
    return "pkg:golang/%s@%s" % (urllib.parse.quote(path, safe="/.-_~"), urllib.parse.quote(version, safe=".-_+"))


# --- images ---------------------------------------------------------------------------------------------------

IMAGE = re.compile(r"([a-z0-9][a-z0-9._/-]*[a-z0-9](?::[A-Za-z0-9._-]+)?)@sha256:([0-9a-f]{64})")


def images(tree):
    files = subprocess.run(["git", "-C", tree, "ls-files"], capture_output=True, text=True, check=True).stdout.split()
    found = collections.defaultdict(set)
    for f in files:
        if not (f.startswith(("outils/", "paquets/", "essais/", "installeur/")) and
                (f.endswith((".sh", ".py", ".json")) or "Containerfile" in f)):
            continue
        try:
            text = open(os.path.join(tree, f), encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for ref, digest in IMAGE.findall(text):
            found[(ref, digest)].add(f)
    out = []
    for (ref, digest), where in sorted(found.items()):
        repo, _, tag = ref.partition(":")
        name = repo.rsplit("/", 1)[-1]
        q = "?repository_url=" + urllib.parse.quote(repo, safe="") + ("&tag=" + urllib.parse.quote(tag) if tag else "")
        out.append({"purl": "pkg:oci/%s@sha256%%3A%s%s" % (name, digest, q), "nom": repo, "version": "sha256:" + digest,
                    "fichiers": sorted(where)})
    return out


# --- the SBOM -------------------------------------------------------------------------------------------------

class Components:
    """Components by purl, merged across packages and series: the most exposed class wins."""

    def __init__(self):
        self.by = {}

    def add(self, famille, purl, nom, version, exposition, paquet=None, serie=None, sha256=None, **extra):
        if exposition not in ORDER:
            raise Refus("%s: exposure class %r" % (purl, exposition))
        c = self.by.setdefault(purl, {"famille": famille, "purl": purl, "nom": nom, "version": version,
                                      "exposition": exposition, "paquets": set(), "series": set(), "sha256": set()})
        if ORDER.index(exposition) < ORDER.index(c["exposition"]):
            c["exposition"] = exposition
        if paquet:
            c["paquets"].add(paquet)
        if serie:
            c["series"].add(serie)
        if sha256:
            c["sha256"].add(sha256)
        for k, v in extra.items():
            if isinstance(v, (set, list)):
                c.setdefault(k, set()).update(v)
            else:
                c.setdefault(k, v)
        return c


def classify_packages(debs, comps_tiers, table):
    """Each package to (kind, detail): ("tiers", recipe), ("module"|"zimbra"|"meta"|"transition", class)."""
    znames = {c["zname"]: c for c in comps_tiers}
    out, unknown = {}, []
    for name in sorted(debs):
        entry = table.get("paquets", {}).get(name)
        if entry and entry.get("recette"):
            out[name] = ("tiers", entry["recette"])
            continue
        if entry:
            if entry.get("famille") not in TABLE_FAMILLES:
                raise Refus("%s: family %r in the paquets table of composants.json, not one of %s"
                            % (name, entry.get("famille"), ", ".join(TABLE_FAMILLES)))
            out[name] = (entry["famille"], entry)
            continue
        hit = [z for z in znames if name == z or name.startswith(z + "-")]
        if hit:
            out[name] = ("tiers", znames[max(hit, key=len)]["recette"])
        else:
            unknown.append(name)
    return out, unknown


def build(args, table, inv):
    comps_tiers = inv.components(args.recettes, table)
    by_recipe = {c["recette"]: c for c in comps_tiers}
    ivy, ivy_files = ivy_index(args.ivy)
    C = Components()
    ctl = {"jars": collections.Counter(), "jars_non_identifies": collections.defaultdict(set),
           "jars_zimbra": collections.defaultdict(set), "jars_du_paquet": collections.defaultdict(set), "go": {}, "paquets_inconnus": [], "paquets_transition": [], "recettes_livrees": set(),
           "zimbra_version": None, "series": {}}
    for serie, directory in args.serie:
        debs = {}
        for f in sorted(os.listdir(directory)):
            if f.endswith(".deb"):
                debs.setdefault(f.split("_")[0], []).append(os.path.join(directory, f))
        assembled = {}
        side = os.path.join(directory, "sbom.json")
        if os.path.isfile(side):
            for c in json.load(open(side, encoding="utf-8")).get("components", []):
                assembled[c["name"]] = c.get("components", [])
        kinds, unknown = classify_packages(debs, comps_tiers, table)
        ctl["paquets_inconnus"] += ["%s (%s)" % (n, serie) for n in unknown]
        ctl["series"][serie] = {"paquets": sum(len(v) for v in debs.values())}
        for name in sorted(debs):
            if name in unknown:
                continue
            kind, detail = kinds[name]
            for path in debs[name]:
                fields, sha, data = read_deb(path)
                if fields.get("Package") != name:
                    raise Refus("%s: the package is named %s" % (path, fields.get("Package")))
                version, arch = fields["Version"], fields.get("Architecture", "all")
                if kind == "tiers":
                    r = by_recipe[detail]
                    exposition = r["exposition"]
                    ctl["recettes_livrees"].add(detail)
                else:
                    exposition = detail["exposition"]
                deb_purl = "pkg:deb/%s/%s@%s?arch=%s&distro=%s" % (
                    NS, name, urllib.parse.quote(version, safe=".-_+~"), arch, serie)
                C.add("paquet", deb_purl, name, version, exposition, serie=serie, sha256=sha,
                      recette=detail if kind == "tiers" else None)
                if kind == "zimbra" and name == table["zimbra"]["version_de"]:
                    ctl["zimbra_version"] = re.match(r"^(\d+\.\d+\.\d+)", version).group(1)
                # The package's own SBOM: beside the .deb, or in the assembler's sbom.json.
                declared, meta = None, {}
                if os.path.isfile(path + ".sbom.json"):
                    own = json.load(open(path + ".sbom.json", encoding="utf-8"))
                    declared, meta = own.get("components", []), own.get("metadata", {}).get("component", {})
                elif name in assembled:
                    declared = assembled[name]
                known = known_hashes(declared, meta, deb_purl)
                scan(C, ctl, name, serie, exposition, data, ivy, table, kind, known)
                if kind == "transition":
                    code = sorted(m.name.lstrip("./") for m in data if m.isfile() and m.name.endswith((".jar", ".war")))
                    code += sorted(ctl["go"].get(name, {}))
                    if code:
                        raise Refus("%s: transition package that ships code (%s): an empty package ships no jar "
                                    "and no Go binary" % (path, ", ".join(code)))
                    ctl["paquets_transition"].append("%s (%s)" % (name, serie))
                declare(C, ctl, name, serie, exposition, declared, kind)
                if kind == "module":
                    module_source(C, ctl, args.arbre, name, version, serie, exposition, table)
                    upstream = module_upstream(args.arbre, name, version)
                    if upstream:
                        ctl.setdefault("amont", []).append((name, serie, exposition, upstream))
    link_upstream(C, ctl)
    # Tiers recipes: those the GA ships.
    for r in sorted(ctl["recettes_livrees"]):
        c = by_recipe[r]
        paquets = sorted(p["nom"] for p in C.by.values() if p["famille"] == "paquet" and p.get("recette") == r)
        series = set().union(*(p["series"] for p in C.by.values() if p["famille"] == "paquet" and p.get("recette") == r))
        x = C.add("tiers", inv.purl(c), c["nom"], c["version"], c["exposition"], recette=r, cpe=c.get("cpe"))
        x["paquets"].update(paquets)
        x["series"].update(series)
        if c.get("cpe"):
            x["cpe"] = c["cpe"].replace("{v}", c["version"])
    # Zimbra itself.
    z = table["zimbra"]
    if ctl["zimbra_version"]:
        v = ctl["zimbra_version"]
        x = C.add("zimbra", "pkg:generic/%s@%s" % (z["nom"], v), z["nom"], v, z["exposition"])
        x["cpe"] = z["cpe"].replace("{v}", v)
        for p in C.by.values():
            if p["famille"] == "paquet" and p.get("zimbra"):
                x["paquets"].add(p["nom"])
                x["series"].update(p["series"])
    # Images, named by digest in the tree.
    for im in images(args.arbre):
        C.add("image", im["purl"], im["nom"], im["version"], "construction", fichiers=set(im["fichiers"]))
    return C, ctl, comps_tiers, ivy_files


def known_hashes(declared, meta, deb_purl):
    """SHA-256 → purl of what the package's own SBOM names by its hash: the jar it builds (its metadata component,
    taken as the package itself), and the components it lists with a hash."""
    out = {}
    for h in meta.get("hashes", []):
        if h.get("alg") == "SHA-256":
            out[h["content"]] = deb_purl
    for c in declared or []:
        if c.get("scope") == "excluded":
            continue
        for h in c.get("hashes", []):
            if h.get("alg") == "SHA-256":
                out[h["content"]] = c.get("purl") or deb_purl
    return out


def scan(C, ctl, paquet, serie, exposition, data, ivy, table, kind, known):
    """The jars and the Go binaries a package ships."""
    for m in data:
        if not m.isfile():
            continue
        base = os.path.basename(m.name)
        if base.endswith((".jar", ".war")):
            blob = data.extractfile(m).read()
            info = jar_contents(blob)
            if info is None:
                continue
            todo = [(base, blob, info)] if base.endswith(".jar") else []
            todo += [(n, b, jar_contents(b, 1)) for n, b in info["inner"]]
            for name, b, inf in todo:
                if inf is None:
                    continue
                sha = hashlib.sha256(b).hexdigest()
                if sha in known:
                    # Named by the package's own SBOM: the package's own jar, or one of its declared components.
                    ctl["jars"]["SBOM du paquet"] += 1
                    ctl["jars_du_paquet"][name].add(paquet)
                    continue
                for how, purl, nom, version in identify_jar(name, inf, ivy, table):
                    ctl["jars"][how.split(" : ")[0]] += 1
                    if how == "zimbra":
                        ctl["jars_zimbra"][name].add(paquet)
                        continue
                    if how == "non identifié":
                        ctl["jars_non_identifies"][name].add(paquet)
                    c = C.add("jar", purl, nom, version, exposition, paquet=paquet, serie=serie,
                              sha256=sha if not how.endswith("embarqué") else None, fichiers={name},
                              identification=how)
                    if how.endswith("embarqué"):
                        c.setdefault("embarque_dans", set()).add(name)
        elif m.size > 1 << 20:
            f = data.extractfile(m)
            head = f.read(4)
            if head != b"\x7fELF":
                continue
            blob = head + f.read()
            bi = go_buildinfo(blob)
            if not bi:
                continue
            version, main, deps = bi
            ctl["go"].setdefault(paquet, {})[m.name.lstrip("./")] = {"go": version, "module": main,
                                                                      "modules": sorted(deps)}
            C.add("go", "pkg:golang/stdlib@" + version, "go", version, exposition, paquet=paquet, serie=serie)
            for path, v in deps:
                C.add("go", go_purl(path, v), path, v, exposition, paquet=paquet, serie=serie)
    if kind == "zimbra":
        for p in C.by.values():
            if p["famille"] == "paquet" and p["nom"] == paquet:
                p["zimbra"] = True


def declare(C, ctl, paquet, serie, exposition, declared, kind):
    """The package's own SBOM: every component with a purl taken from it (what it lists as excluded, being for the
    build only, as construction); its Go modules checked against the binaries."""
    if kind != "module":
        return
    seen = ctl["go"].get(paquet, {})
    constated = set()
    for b in seen.values():
        constated.add(("stdlib", b["go"]))
        constated |= set(b["modules"])
    decl = set()
    for c in declared or []:
        purl = c.get("purl", "")
        if not purl:
            continue
        excluded = c.get("scope") == "excluded"
        if purl.startswith("pkg:golang/") and not excluded:
            path, _, v = purl[len("pkg:golang/"):].partition("@")
            decl.add((urllib.parse.unquote(path), urllib.parse.unquote(v)))
            if constated:
                # the binary says what is linked: a module only declared is an "écart" (difference), not a component
                continue
        ctl.setdefault("declares", collections.defaultdict(set))[(paquet, serie)].add(purl)
        famille = famille_of(purl)
        version = c.get("version") or urllib.parse.unquote(purl.rpartition("@")[2].split("?")[0])
        x = C.add(famille, purl, c.get("name", purl), version, "construction" if excluded else exposition,
                  paquet=paquet, serie=serie, limite=OPAQUE if famille == "onlyoffice" else None,
                  declare_par={paquet})
        for h in c.get("hashes", []):
            if h.get("alg") == "SHA-256":
                x["sha256"].add(h["content"])
    key = "%s (%s)" % (paquet, serie)
    if declared is None:
        verdict = "SBOM du paquet absent"
    elif constated and not decl:
        verdict = "SBOM du paquet vide, le binaire porte %d modules" % len(constated)
    elif decl != constated and constated:
        verdict = "écart : déclaré seul %s ; binaire seul %s" % (sorted(decl - constated), sorted(constated - decl))
    else:
        verdict = "conforme" if constated else "sans binaire Go"
    ctl.setdefault("sbom_paquets", {})[key] = verdict


TIERS = re.compile(r"^(https?://\S+?)\s*\(([0-9][\w.+~-]*)")


def module_upstream(tree, paquet, version):
    """paquets/<module>/amont.json of the tree, for a module rebuilt from an upstream .deb: the version it gives
    (upstream version, rank, revision, as construire.py forms it) must be the package's (the tree is the GA's)."""
    path = os.path.join(tree, "paquets", paquet, "amont.json")
    if not os.path.isfile(path):
        return None
    a = json.load(open(path, encoding="utf-8"))
    missing = [k for k in ("paquet_amont", "version_amont", "sha256", "revision") if not a.get(k)]
    if missing:
        raise Refus("%s: paquets/%s/amont.json without %s" % (paquet, paquet, ", ".join(missing)))
    want = a["version_amont"].replace("-", ".") + ("." + a["rang"] if a.get("rang") else "") + "-" + a["revision"]
    if want != version:
        raise Refus("%s: %s in paquets/%s/amont.json, %s shipped: --arbre is not the GA's tree"
                    % (paquet, want, paquet, version))
    return a


def link_upstream(C, ctl):
    """Each module rebuilt from an upstream .deb ships what that .deb ships: it joins the component a package SBOM
    declares with the upstream's SHA-256 (fluid-ng-office-ds's Document Server for zimbra-onlyoffice). None
    declaring it stops everything: the two upstream sums differ, or no package of the GA describes the upstream."""
    for paquet, serie, exposition, a in ctl.get("amont", []):
        hits = [c for c in C.by.values() if c["famille"] != "paquet" and a["sha256"] in c["sha256"]]
        if not hits:
            raise Refus("%s (%s): upstream %s %s of paquets/%s/amont.json (SHA-256 %s) declared by no package SBOM: "
                        "its components would be missing from the SBOM"
                        % (paquet, serie, a["paquet_amont"], a["version_amont"], paquet, a["sha256"]))
        for c in sorted(hits, key=lambda c: c["purl"]):
            if c["purl"] in ctl.get("declares", {}).get((paquet, serie), ()):
                continue  # the package's own SBOM declares it
            C.add(c["famille"], c["purl"], c["nom"], c["version"], exposition, paquet=paquet, serie=serie,
                  declare_par={"amont.json"})
            ctl.setdefault("amont_lies", []).append("%s (%s) : %s" % (paquet, serie, c["purl"]))


def module_source(C, ctl, tree, paquet, version, serie, exposition, table):
    """paquets/<module>/source.json of the tree: its version must be the package's (the tree is the GA's), and
    each third party of veille.tiers must be in the SBOM. One its package's own SBOM does not declare is taken from
    source.json, through tiers_modules of composants.json, and said; one tiers_modules does not know stops
    everything."""
    path = os.path.join(tree, "paquets", paquet, "source.json")
    if not os.path.isfile(path):
        return
    src = json.load(open(path, encoding="utf-8"))
    if src.get("version") and src.get("revision"):
        want = "%s-%s" % (src["version"], src["revision"])
        if want != version:
            raise Refus("%s: %s in paquets/%s/source.json, %s shipped: --arbre is not the GA's tree"
                        % (paquet, want, paquet, version))
    for entry in (src.get("veille") or {}).get("tiers", []):
        m = TIERS.match(entry)
        known = m and table.get("tiers_modules", {}).get(m.group(1))
        if not known:
            raise Refus("%s: third party '%s' of source.json, with no entry in tiers_modules of composants.json"
                        % (paquet, entry))
        purl = known["purl"].replace("{v}", m.group(2))
        if purl in ctl.get("declares", {}).get((paquet, serie), ()):
            continue  # the package's own SBOM declares it, in this suite
        C.add(famille_of(purl), purl, known["nom"], m.group(2), exposition, paquet=paquet, serie=serie,
              declare_par={"source.json"})
        ctl.setdefault("tiers_hors_sbom_du_paquet", []).append("%s (%s) : %s" % (paquet, serie, purl))


def cyclonedx(C, args, ctl):
    comps = sorted(C.by.values(), key=lambda c: (FAMILLES.index(c["famille"]), c["purl"]))
    out = []
    for c in comps:
        x = {"type": {"paquet": "application", "zimbra": "application", "image": "container",
                      "onlyoffice": "application"}.get(c["famille"], "library"),
             "bom-ref": c["purl"], "name": c["nom"], "version": c["version"], "purl": c["purl"]}
        if c.get("cpe"):
            x["cpe"] = c["cpe"]
        if c["sha256"]:
            x["hashes"] = [{"alg": "SHA-256", "content": h} for h in sorted(c["sha256"])]
        props = [{"name": "veille-cve:exposition", "value": c["exposition"]},
                 {"name": NS + ":famille", "value": c["famille"]}]
        for k in ("recette", "identification", "limite"):
            if c.get(k):
                props.append({"name": NS + ":" + k, "value": c[k]})
        for k in ("paquets", "series", "fichiers", "embarque_dans", "declare_par"):
            if c.get(k):
                props.append({"name": NS + ":" + k, "value": " ".join(sorted(c[k]))})
        x["properties"] = props
        out.append(x)
    body = json.dumps(out, sort_keys=True, ensure_ascii=False).encode("utf-8")
    serial = uuid.uuid5(uuid.NAMESPACE_URL,
                        "%s-produit:%s:%s" % (args.produit, args.version, hashlib.sha256(body).hexdigest()))
    return {
        "bomFormat": "CycloneDX", "specVersion": "1.6", "serialNumber": "urn:uuid:" + str(serial), "version": 1,
        "metadata": {
            "timestamp": args.date + "T00:00:00Z",
            "component": {"type": "application", "bom-ref": args.produit + "@" + args.version, "name": args.produit,
                          "version": args.version},
            "properties": [{"name": NS + ":exclus", "value": "%s : %s" % (e["quoi"], e["pourquoi"])} for e in EXCLUS] +
                          [{"name": NS + ":series", "value": " ".join(s for s, _ in args.serie)}],
        },
        "components": out,
    }


def produit(bom, args):
    comps = []
    limites = []
    for x in bom["components"]:
        p = {k["name"]: k["value"] for k in x["properties"]}
        c = {"purl": x["purl"], "nom": x["name"], "version": x["version"], "exposition": p["veille-cve:exposition"],
             "famille": p[NS + ":famille"]}
        if x.get("cpe"):
            c["cpe"] = x["cpe"]
        if p.get(NS + ":paquets"):
            c["paquets"] = p[NS + ":paquets"].split()
        if p.get(NS + ":series"):
            c["series"] = p[NS + ":series"].split()
        if x.get("hashes"):
            c["sha256"] = [h["content"] for h in x["hashes"]]
        comps.append(c)
        if p.get(NS + ":limite"):
            limites.append({"purl": x["purl"], "limite": p[NS + ":limite"]})
    return {"schema": 1, "type": "produit", "produit": args.produit, "version": args.version,
            "collecte": args.date + "T00:00:00Z",
            "sbom": {"format": "CycloneDX", "version_spec": "1.6", "fichier": "composants.cdx.json"},
            "exclus": EXCLUS, "limites": limites, "composants": comps}


def controle(C, ctl, comps_tiers, table, ivy_files, args):
    counts = collections.defaultdict(collections.Counter)
    for c in C.by.values():
        counts[c["famille"]][c["exposition"]] += 1
    listed = set(table["recettes"])
    shipped = ctl["recettes_livrees"]
    in_series = {c["recette"] for c in comps_tiers}
    missing = sorted(listed - shipped)
    explained = {r: table["recettes"][r].get("hors_ga") for r in missing}
    return {
        "produit": args.produit, "version": args.version, "series": ctl["series"],
        "comptes": {f: {e: counts[f][e] for e in ORDER if counts[f][e]} for f in FAMILLES if counts[f]},
        "total": len(C.by),
        "par_classe": {e: sum(counts[f][e] for f in FAMILLES) for e in ORDER},
        "composants_json": {
            "recettes": len(listed), "dans_le_sbom": len(listed & shipped),
            "absentes_de_la_serie": sorted(listed - in_series),
            "non_livrees": [{"recette": r, "raison": explained[r] or "AUCUNE : à expliquer"} for r in missing],
        },
        "recettes_de_la_serie": len(in_series), "recettes_livrees": len(shipped),
        "jars": dict(ctl["jars"]),
        "jars_non_identifies": {k: sorted(v) for k, v in sorted(ctl["jars_non_identifies"].items())},
        "jars_zimbra": len(ctl["jars_zimbra"]),
        "jars_nommes_par_le_sbom_du_paquet": {k: sorted(v) for k, v in sorted(ctl["jars_du_paquet"].items())},
        "ivy_xml": ivy_files,
        "sbom_des_paquets": dict(sorted(ctl.get("sbom_paquets", {}).items())),
        "tiers_de_source_json_absents_du_sbom_du_paquet": ctl.get("tiers_hors_sbom_du_paquet", []),
        "binaires_go": {p: sorted(v) for p, v in sorted(ctl["go"].items())},
        "paquets_inconnus": ctl["paquets_inconnus"],
        "paquets_de_transition": ctl["paquets_transition"],
        "modules_lies_par_amont_json": ctl.get("amont_lies", []),
    }


def write(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, ensure_ascii=False, sort_keys=False)
        f.write("\n")


def publish(sortie, base, produit_, version):
    dest = os.path.join(base, produit_, version)
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="." + version + ".", dir=os.path.dirname(dest))
    for f in ("produit.json", "composants.cdx.json", "SHA256SUMS"):
        shutil.copy2(os.path.join(sortie, f), os.path.join(tmp, f))
    if os.path.isdir(dest):
        old = dest + ".ancien"
        os.rename(dest, old)
        os.rename(tmp, dest)
        shutil.rmtree(old)
    else:
        os.rename(tmp, dest)
    return dest


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--produit", default=NS)
    ap.add_argument("--version", required=True, help="the GA's number, as veille-cve's version_produit")
    ap.add_argument("--date", required=True, help="the GA's date, YYYY-MM-DD")
    ap.add_argument("--recettes", required=True, help="checkout of our Zimbra/packages series")
    ap.add_argument("--serie", action="append", required=True, type=lambda s: tuple(s.split("=", 1)),
                    help="<suite>=<directory of that suite's .deb>, once per suite")
    ap.add_argument("--ivy", action="append", default=[], help="directory holding Zimbra's ivy.xml files")
    ap.add_argument("--arbre", default=os.path.dirname(os.path.dirname(HERE)), help="fluid-ng tree, for the images")
    ap.add_argument("--composants", default=os.path.join(HERE, "composants.json"))
    ap.add_argument("--sortie", required=True)
    ap.add_argument("--publier", help="veille-cve's products directory")
    args = ap.parse_args()
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args.date):
        ap.error("--date YYYY-MM-DD")
    datetime.date.fromisoformat(args.date)
    table = json.load(open(args.composants, encoding="utf-8"))
    try:
        C, ctl, comps_tiers, ivy_files = build(args, table, load_inventaire())
        if ctl["paquets_inconnus"]:
            raise Refus("packages with no recipe and no entry in 'paquets' of composants.json: " +
                        ", ".join(ctl["paquets_inconnus"]))
    except Refus as e:
        print("stopped: %s; nothing is written" % e, file=sys.stderr)
        return 2
    bom = cyclonedx(C, args, ctl)
    prod = produit(bom, args)
    assert sorted(c["purl"] for c in prod["composants"]) == sorted(c["purl"] for c in bom["components"])
    ctl_out = controle(C, ctl, comps_tiers, table, ivy_files, args)
    os.makedirs(args.sortie, exist_ok=True)
    write(os.path.join(args.sortie, "composants.cdx.json"), bom)
    write(os.path.join(args.sortie, "produit.json"), prod)
    with open(os.path.join(args.sortie, "SHA256SUMS"), "w", encoding="utf-8") as f:
        for n in ("composants.cdx.json", "produit.json"):
            with open(os.path.join(args.sortie, n), "rb") as g:
                f.write("%s  %s\n" % (hashlib.sha256(g.read()).hexdigest(), n))
    write(os.path.join(args.sortie, "controle.json"), ctl_out)
    print(json.dumps({k: ctl_out[k] for k in ("total", "par_classe", "comptes", "jars")}, ensure_ascii=False))
    print("unidentified jars: %d; recipes of composants.json absent from the SBOM: %d"
          % (len(ctl_out["jars_non_identifies"]), len(ctl_out["composants_json"]["non_livrees"])))
    if args.publier:
        print("published: " + publish(args.sortie, args.publier, args.produit, args.version))
    return 0


if __name__ == "__main__":
    sys.exit(main())
