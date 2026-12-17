#!/usr/bin/env python3
"""Tests of outils/faille/sbom-produit.py, on made-up packages, standard library only:

    python3 -I outils/faille/essais/sbom-produit.py <empty work directory>

A series of recipes (one tiers recipe), three .deb per suite (the tiers one; a package of the Zimbra archive with
jars of every kind; one of our modules with a Go binary and its own SBOM), Zimbra ivy.xml, a tree naming an image
by digest; then an empty transition package, one that ships a jar, one that ships a Go binary, a family the
table does not define, and a module rebuilt from the upstream .deb the first module's SBOM declares (linked to it;
another upstream sum, or a tree of another version, refused); last, the contract's names (product, properties, purl
of our packages), and those of inventaire.py's SBOM. Each point prints OK or FAIL; the exit code is 0 only if all
pass.
"""

import gzip
import hashlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import tarfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(os.path.dirname(HERE), "sbom-produit.py")
EPOCH = 1794096000
DIGEST = "ab" * 32
AMONT = "c8" * 32
results = []


def check(n, title, ok, detail=""):
    results.append(ok)
    print("%s %s %s%s" % (n, "OK" if ok else "FAIL", title, (": " + str(detail)) if detail and not ok else ""))


def tar_gz(files):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.GNU_FORMAT) as t:
        for name, data in files:
            info = tarfile.TarInfo(name)
            info.size, info.mtime, info.mode = len(data), EPOCH, 0o644
            t.addfile(info, io.BytesIO(data))
    return gzip.compress(raw.getvalue(), 9, mtime=0)


def ar_member(name, data):
    head = "%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name, EPOCH, 0, 0, "100644", len(data))
    return head.encode("ascii") + data + (b"\n" if len(data) % 2 else b"")


def deb(path, name, version, files):
    control = "Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: test\nDescription: test\n" % (name, version)
    blob = b"!<arch>\n" + ar_member("debian-binary", b"2.0\n") + \
        ar_member("control.tar.gz", tar_gz([("./control", control.encode())])) + ar_member("data.tar.gz", tar_gz(files))
    with open(path, "wb") as f:
        f.write(blob)


def jar(entries):
    raw = io.BytesIO()
    with zipfile.ZipFile(raw, "w") as z:
        for name, data in entries:
            z.writestr(zipfile.ZipInfo(name, (2026, 11, 1, 0, 0, 0)), data)
    return raw.getvalue()


def pom(g, a, v):
    return ("META-INF/maven/%s/%s/pom.properties" % (g, a), ("groupId=%s\nartifactId=%s\nversion=%s\n" % (g, a, v)).encode())


def uvarint(n):
    out = b""
    while True:
        b = n & 0x7f
        n >>= 7
        if n:
            out += bytes([b | 0x80])
        else:
            return out + bytes([b])


def go_binary(version, deps):
    """An ELF-looking blob carrying Go 1.18+ build information, larger than 1 MiB, on a 16-byte boundary, after a
    decoy magic off the boundary (as in a binary that links debug/buildinfo)."""
    mod = "path\texample.org/essai\nmod\texample.org/essai\t(devel)\t\n" + "".join("dep\t%s\t%s\t\n" % d for d in deps)
    sentinel = b"0123456789abcdef"
    modb = sentinel + mod.encode() + sentinel
    header = b"\xff Go buildinf:" + bytes([8, 2]) + b"\0" * 16
    body = header + uvarint(len(version)) + version.encode() + uvarint(len(modb)) + modb
    decoy = b"\xff Go buildinf:" + bytes([8, 2]) + b"\0" * 16 + uvarint(7) + b"go0.0.0"
    blob = b"\x7fELF" + b"\0" * 3 + decoy + b"\0" * (1 << 20)
    blob += b"\0" * (-len(blob) % 16)
    # A second decoy, on the boundary this time, whose modinfo is not framed by its sentinels.
    blob += b"\xff Go buildinf:" + bytes([8, 2]) + b"\0" * 16 + uvarint(7) + b"go9.9.9" + uvarint(5) + b"xxxxx"
    blob += b"\0" * (-len(blob) % 16)
    # A third, on the boundary and well framed, whose version is not a Go version.
    faux = b"0123456789abcdef" + b"dep\texample.org/faux\tv9.9.9\t\n" + b"0123456789abcdef"
    blob += b"\xff Go buildinf:" + bytes([8, 2]) + b"\0" * 16 + uvarint(7) + b"zz9.9.9" + uvarint(len(faux)) + faux
    blob += b"\0" * (-len(blob) % 16)
    return blob + body


def truncated_binary(how):
    """An ELF-looking blob that ends inside the build information of its only magic, on the boundary: none is read.
    flags: before its flags; modinfo: inside a modinfo that looks framed; varint: inside a varint."""
    blob = b"\x7fELF" + b"\0" * (1 << 20)
    blob += b"\0" * (-len(blob) % 16)
    head = b"\xff Go buildinf:" + bytes([8, 2]) + b"\0" * 16
    if how == "flags":
        return blob + b"\xff Go buildinf:" + bytes([8])
    if how == "modinfo":
        mod = b"0123456789abcdef" + b"dep\texample.org/tronc\tv8.8.8\t\n" + b"0123456789abcdef"
        return blob + head + uvarint(7) + b"go8.8.8" + uvarint(len(mod) + 100) + mod
    return blob + head + bytes([0x80])


def run(args, cwd):
    return subprocess.run([sys.executable, "-I", TOOL] + args, capture_output=True, text=True, cwd=cwd)


def main():
    work = sys.argv[1]
    if os.listdir(work):
        sys.exit("the work directory must be empty")
    # Recipes: foo, built as zimbra-foo.
    rec = os.path.join(work, "recettes")
    os.makedirs(os.path.join(rec, "thirdparty", "foo"))
    open(os.path.join(rec, "versions.def"), "w").write("FOO_VERSION = 1.2.3\n")
    open(os.path.join(rec, "perl-versions.def"), "w").write("")
    open(os.path.join(rec, "thirdparty", "foo", "Makefile"), "w").write(
        "pvers := $(FOO_VERSION)\npname := foo\npurl := https://example.test/foo-$(pvers).tar.gz\nzname := zimbra-$(pname)\n")
    table = {"_doc": [], "recettes": {
        "foo": {"exposition": "sortie", "cpe": "cpe:2.3:a:example:foo:{v}:*:*:*:*:*:*:*"},
        "bar": {"exposition": "local"},
        "partie": {"exposition": "local", "hors_ga": "removed by a patch"}},
        "perl_contenu": [], "perl_cpe": {},
        "paquets": {"zimbra-core": {"famille": "zimbra", "exposition": "entree"},
                    "fluid-ng-essai": {"famille": "module", "exposition": "entree"}},
        "zimbra": {"nom": "zimbra-collaboration", "version_de": "zimbra-core", "exposition": "entree",
                   "cpe": "cpe:2.3:a:zimbra:collaboration:{v}:*:*:*:*:*:*:*"},
        "jars": {"vieux-2.0.jar": {"groupe": "org.example", "artefact": "vieux", "note": "patched"}},
        "jars_zimbra": "^zimbra",
        "tiers_modules": {"https://github.com/bigskysoftware/htmx": {"purl": "pkg:npm/htmx.org@{v}", "nom": "htmx.org"},
                          "https://example.test/lib": {"purl": "pkg:npm/lib@{v}", "nom": "lib"}}}
    comp = os.path.join(work, "composants.json")
    json.dump(table, open(comp, "w"))
    ivy = os.path.join(work, "ivy")
    os.makedirs(ivy)
    open(os.path.join(ivy, "ivy.xml"), "w").write(
        '<ivy-module version="2.0"><dependencies><dependency org="org.ivy" name="lib" rev="3.1"/></dependencies></ivy-module>')
    def arbre(name, source):
        tree = os.path.join(work, name)
        os.makedirs(os.path.join(tree, "outils"))
        os.makedirs(os.path.join(tree, "paquets", "fluid-ng-essai"))
        open(os.path.join(tree, "outils", "x.sh"), "w").write("podman run docker.io/library/ubuntu@sha256:%s\n" % DIGEST)
        json.dump(source, open(os.path.join(tree, "paquets", "fluid-ng-essai", "source.json"), "w"))
        subprocess.run(["git", "init", "-q", tree], check=True)
        subprocess.run(["git", "-C", tree, "add", "outils/x.sh", "paquets/fluid-ng-essai/source.json"], check=True)
        return tree
    source = {"version": "0.1.0", "revision": "zcsng1",
              "veille": {"tiers": ["https://github.com/bigskysoftware/htmx (2.0.11, see THIRD_PARTY.md)",
                                   "https://example.test/lib (1.0)"]}}
    tree = arbre("arbre", source)
    tree_version = arbre("arbre-version", dict(source, version="9.9.9"))
    tree_inconnu = arbre("arbre-inconnu", dict(source, veille={"tiers": ["https://example.test/autre (3.0)"]}))
    # The packages, the same in both suites.
    mystere = jar([("x.class", b"x")])
    inner = jar([pom("org.inner", "inner", "4.0")])
    jars = [("opt/zimbra/lib/jars/a-1.0.jar", jar([pom("org.a", "a", "1.0"), pom("org.b", "b", "2.0")])),
            ("opt/zimbra/lib/jars/lib-3.1.jar", jar([("y.class", b"y")])),
            ("opt/zimbra/lib/jars/vieux-2.0.jar", jar([("z.class", b"z")])),
            ("opt/zimbra/lib/jars/zimbrastore.jar", jar([("s.class", b"s")])),
            ("opt/zimbra/lib/jars/mystere-0.1.jar", mystere),
            ("opt/zimbra/lib/jars/ombre-1.0.jar", jar([pom("org.x", "x", "1"), pom("org.y", "y", "2")])),
            ("opt/zimbra/jetty/webapps/app.war", jar([("WEB-INF/lib/inner-4.0.jar", inner)]))]
    binary = go_binary("go1.27.4", [("golang.org/x/net", "v0.62.0")])
    own_sbom = {"bomFormat": "CycloneDX", "specVersion": "1.5", "metadata": {"component": {"name": "fluid-ng-essai"}},
                "components": [{"name": "go", "purl": "pkg:golang/stdlib@go1.27.4"},
                               {"name": "golang.org/x/net", "purl": "pkg:golang/golang.org/x/net@v0.61.0"},
                               {"name": "htmx.org", "version": "2.0.11", "purl": "pkg:npm/htmx.org@2.0.11"},
                               {"name": "onlyoffice-documentserver", "version": "10.0.0-169",
                                "purl": "pkg:deb/onlyoffice/onlyoffice-documentserver@10.0.0-169?arch=amd64",
                                "hashes": [{"alg": "SHA-256", "content": AMONT}]},
                               {"name": "jdk", "scope": "excluded", "purl": "pkg:oci/jdk@sha256%3A" + "cd" * 32}]}
    for suite in ("jammy", "noble"):
        d = os.path.join(work, suite)
        os.makedirs(d)
        deb(os.path.join(d, "zimbra-foo_1.2.3-1_amd64.deb"), "zimbra-foo", "1.2.3-1", [("opt/zimbra/lib/libfoo.so", b"so")])
        deb(os.path.join(d, "zimbra-core_10.1.21.GA.4+zcsng1_amd64.deb"), "zimbra-core", "10.1.21.GA.4+zcsng1", jars)
        p = os.path.join(d, "fluid-ng-essai_0.1.0-zcsng1_amd64.deb")
        deb(p, "fluid-ng-essai", "0.1.0-zcsng1", [("usr/lib/fluid-ng-essai/fluid-ng-essai", binary),
                                                ("usr/lib/fluid-ng-essai/tronque", truncated_binary("flags")),
                                                ("usr/lib/fluid-ng-essai/tronque-modinfo", truncated_binary("modinfo")),
                                                ("usr/lib/fluid-ng-essai/tronque-varint", truncated_binary("varint"))])
        # jammy's own SBOM declares the third party that noble's leaves out (jammy is read first).
        extra_decl = [{"name": "lib", "version": "1.0", "purl": "pkg:npm/lib@1.0"}] if suite == "jammy" else []
        json.dump(dict(own_sbom, components=own_sbom["components"] + extra_decl), open(p + ".sbom.json", "w"))
    base = ["--version", "106", "--date", "2026-11-16", "--recettes", rec, "--serie", "jammy=" + os.path.join(work, "jammy"),
            "--serie", "noble=" + os.path.join(work, "noble"), "--ivy", ivy, "--arbre", tree, "--composants", comp]
    out = os.path.join(work, "sortie")
    r = run(base + ["--sortie", out], work)
    check("S1", "the tool passes, and writes its four files", r.returncode == 0 and all(
        os.path.isfile(os.path.join(out, f)) for f in ("composants.cdx.json", "produit.json", "SHA256SUMS", "controle.json")),
        r.stderr[-400:])
    if r.returncode:
        return 1
    bom = json.load(open(os.path.join(out, "composants.cdx.json")))
    prod = json.load(open(os.path.join(out, "produit.json")))
    ctl = json.load(open(os.path.join(out, "controle.json")))
    by = {c["purl"]: c for c in prod["composants"]}
    props = {c["purl"]: {p["name"]: p["value"] for p in c["properties"]} for c in bom["components"]}
    check("S2", "both files describe the same purls, each with its class in the CycloneDX",
          set(by) == set(props) and all("veille-cve:exposition" in p for p in props.values()) and
          bom["specVersion"] == "1.6" and prod["schema"] == 1 and prod["type"] == "produit" and prod["version"] == "106")
    foo = by.get("pkg:generic/foo@1.2.3?download_url=https%3A%2F%2Fexample.test%2Ffoo-1.2.3.tar.gz", {})
    check("S3", "the shipped recipe, with its class, its CPE, its package and both suites",
          foo.get("exposition") == "sortie" and foo.get("cpe") == "cpe:2.3:a:example:foo:1.2.3:*:*:*:*:*:*:*" and
          foo.get("paquets") == ["zimbra-foo"] and foo.get("series") == ["jammy", "noble"], foo)
    want = {"pkg:maven/org.a/a@1.0": "pom.properties", "pkg:maven/org.b/b@2.0": "pom.properties, embarqué",
            "pkg:maven/org.ivy/lib@3.1": "ivy.xml de Zimbra", "pkg:maven/org.example/vieux@2.0": "table jars : patched",
            "pkg:maven/org.inner/inner@4.0": "pom.properties", "pkg:generic/mystere@0.1": "non identifié",
            "pkg:maven/org.x/x@1": "pom.properties, le premier de plusieurs", "pkg:maven/org.y/y@2": "pom.properties, embarqué"}
    got = {p: props.get(p, {}).get("fluid-ng:identification") for p in want}
    check("S4", "each jar by the right path: pom.properties, embedded, ivy.xml, table, in a .war, unidentified, "
          "shaded without a pom of its name",
          got == want, got)
    check("S5", "a jar takes the class of the package that ships it", all(by[p]["exposition"] == "entree" for p in want))
    check("S6", "Zimbra's jar is counted with Zimbra, not as a component; the unidentified one is counted",
          ctl["jars_zimbra"] == 1 and not any("zimbrastore" in p for p in by) and
          list(ctl["jars_non_identifies"]) == ["mystere-0.1.jar"], (ctl["jars_zimbra"], ctl["jars_non_identifies"]))
    check("S7", "the binary's Go modules, with the module's class",
          by.get("pkg:golang/stdlib@go1.27.4", {}).get("exposition") == "entree" and
          "pkg:golang/golang.org/x/net@v0.62.0" in by and "pkg:golang/golang.org/x/net@v0.61.0" not in by)
    verdict = ctl["sbom_des_paquets"].get("fluid-ng-essai (jammy)", "")
    check("S8", "the difference between the binary and the package's SBOM is reported", verdict.startswith("écart") and "v0.61.0" in verdict,
          verdict)
    check("S9", "what the package's SBOM declares on top: js, opaque OnlyOffice, the image excluded at build",
          by.get("pkg:npm/htmx.org@2.0.11", {}).get("famille") == "js" and
          by.get("pkg:oci/jdk@sha256%3A" + "cd" * 32, {}).get("exposition") == "construction" and
          prod["limites"] == [{"purl": "pkg:deb/onlyoffice/onlyoffice-documentserver@10.0.0-169?arch=amd64",
                               "limite": "composant opaque : dépendances internes non inventoriées"}])
    z = by.get("pkg:generic/zimbra-collaboration@10.1.21", {})
    check("S10", "Zimbra, at the version of zimbra-core, with its CPE",
          z.get("cpe") == "cpe:2.3:a:zimbra:collaboration:10.1.21:*:*:*:*:*:*:*" and z.get("paquets") == ["zimbra-core"], z)
    im = [c for c in prod["composants"] if c["famille"] == "image"]
    check("S11", "the image named by its digest in the tree, at build",
          len(im) == 2 and any(DIGEST in c["purl"] and c["exposition"] == "construction" for c in im), im)
    cj = ctl["composants_json"]
    check("S12", "the recipes of composants.json missing: from the suite, or not shipped, with their reason",
          cj["absentes_de_la_serie"] == ["bar", "partie"] and
          {d["recette"]: d["raison"] for d in cj["non_livrees"]} == {"bar": "AUCUNE : à expliquer", "partie": "removed by a patch"},
          cj)
    check("S13", "the exclusions stated at the top of both files",
          prod["exclus"][0]["quoi"].startswith("les paquets Ubuntu") and
          any(p["name"] == "fluid-ng:exclus" for p in bom["metadata"]["properties"]))
    sums = open(os.path.join(out, "SHA256SUMS")).read()
    check("S14", "SHA256SUMS lists both files", all(
        "%s  %s" % (hashlib.sha256(open(os.path.join(out, f), "rb").read()).hexdigest(), f) in sums
        for f in ("composants.cdx.json", "produit.json")))
    out2 = os.path.join(work, "sortie-bis")
    run(base + ["--sortie", out2], work)
    check("S15", "two passes give the same bytes", all(
        open(os.path.join(out, f), "rb").read() == open(os.path.join(out2, f), "rb").read()
        for f in ("composants.cdx.json", "produit.json", "SHA256SUMS", "controle.json")))
    pub = os.path.join(work, "produits")
    r1 = run(base + ["--sortie", out2, "--publier", pub], work)
    r2 = run(base + ["--sortie", out2, "--publier", pub], work)
    dest = os.path.join(pub, "fluid-ng", "106")
    check("S16", "publication, twice: produits/fluid-ng/106/ and its three files, nothing else",
          r1.returncode == 0 and r2.returncode == 0 and os.path.isdir(dest) and
          sorted(os.listdir(dest)) == ["SHA256SUMS", "composants.cdx.json", "produit.json"] and
          os.listdir(os.path.join(pub, "fluid-ng")) == ["106"], os.listdir(pub) if os.path.isdir(pub) else pub)
    deb(os.path.join(work, "jammy", "zimbra-inconnu_1.0_amd64.deb"), "zimbra-inconnu", "1.0", [("x", b"x")])
    out3 = os.path.join(work, "sortie-refus")
    r = run(base + ["--sortie", out3], work)
    check("S17", "an unknown package stops everything, and nothing is written",
          r.returncode == 2 and "zimbra-inconnu" in r.stderr and not os.path.exists(out3), r.stderr[-300:])
    extra = ctl.get("tiers_de_source_json_absents_du_sbom_du_paquet")
    check("S18", "a third party of source.json that the package's SBOM leaves out is taken from source.json, and reported "
          "for its suite only (jammy declares it); the one it declares is not taken twice",
          by.get("pkg:npm/lib@1.0", {}).get("exposition") == "entree" and
          extra == ["fluid-ng-essai (noble) : pkg:npm/lib@1.0"], extra)
    go_files = ctl["binaires_go"].get("fluid-ng-essai", [])
    check("S19", "the Go binary read at its real section, after three fake magics: off the boundary, badly framed, "
          "at a version that is not Go's; a binary that ends before its flags, in a modinfo or in a "
          "varint gives none",
          not any(v in by for v in ("pkg:golang/stdlib@go0.0.0", "pkg:golang/stdlib@go9.9.9", "pkg:golang/stdlib@zz9.9.9",
                                    "pkg:golang/example.org/faux@v9.9.9", "pkg:golang/stdlib@go8.8.8",
                                    "pkg:golang/example.org/tronc@v8.8.8")) and
          "pkg:golang/stdlib@go1.27.4" in by and go_files == ["usr/lib/fluid-ng-essai/fluid-ng-essai"], go_files)
    os.unlink(os.path.join(work, "jammy", "zimbra-inconnu_1.0_amd64.deb"))
    for n, t_, mot in (("S20", tree_version, "9.9.9-zcsng1"), ("S21", tree_inconnu, "example.test/autre")):
        o = os.path.join(work, "sortie-" + n)
        r = run([a if a != tree else t_ for a in base] + ["--sortie", o], work)
        check(n, {"S20": "a source.json of another version than the shipped package stops everything",
                  "S21": "a third party of source.json that tiers_modules does not know stops everything"}[n],
              r.returncode == 2 and mot in r.stderr and not os.path.exists(o), r.stderr[-300:])
    # An empty transition package: the former name of a module, carrying only its command's forwarder and its doc.
    table2 = dict(table, paquets=dict(table["paquets"], **{"ancien-essai": {"famille": "transition", "exposition": "local"}}))
    comp2 = os.path.join(work, "composants-transition.json")
    json.dump(table2, open(comp2, "w"))
    base2 = [a if a != comp else comp2 for a in base]
    vide = [("usr/sbin/ancien-essai-config", b'#!/bin/sh\nexec fluid-ng-essai-config "$@"\n'),
            ("usr/share/doc/ancien-essai/copyright", b"x")]
    for suite in ("jammy", "noble"):
        deb(os.path.join(work, suite, "ancien-essai_0.1.0-zcsng1_all.deb"), "ancien-essai", "0.1.0-zcsng1", vide)
    o = os.path.join(work, "sortie-S22")
    r = run(base2 + ["--sortie", o], work)
    ok = r.returncode == 0
    if ok:
        p22 = [c for c in json.load(open(os.path.join(o, "produit.json")))["composants"] if c["nom"] == "ancien-essai"]
        c22 = json.load(open(os.path.join(o, "controle.json")))
        ok = (len(p22) == 2 and {(c["famille"], c["exposition"]) for c in p22} == {("paquet", "local")} and
              c22.get("paquets_de_transition") == ["ancien-essai (jammy)", "ancien-essai (noble)"] and
              c22.get("paquets_inconnus") == [] and not any(k.startswith("ancien-essai") for k in c22["sbom_des_paquets"]))
    check("S22", "an empty transition package: in the SBOM as a package, at its class, listed apart in "
          "controle.json, neither unknown nor read as a module", ok, r.stderr[-300:])
    deb(os.path.join(work, "jammy", "ancien-essai_0.1.0-zcsng1_all.deb"), "ancien-essai", "0.1.0-zcsng1",
        vide + [("usr/share/java/a-1.0.jar", jar([pom("org.a", "a", "1.0")]))])
    o = os.path.join(work, "sortie-S23")
    r = run(base2 + ["--sortie", o], work)
    check("S23", "a transition package that ships a jar stops everything, and nothing is written",
          r.returncode == 2 and "ships code" in r.stderr and "a-1.0.jar" in r.stderr and not os.path.exists(o),
          r.stderr[-300:])
    deb(os.path.join(work, "jammy", "ancien-essai_0.1.0-zcsng1_all.deb"), "ancien-essai", "0.1.0-zcsng1",
        vide + [("usr/sbin/ancien-essai", go_binary("go1.27.4", [("golang.org/x/net", "v0.62.0")]))])
    o = os.path.join(work, "sortie-S25")
    r = run(base2 + ["--sortie", o], work)
    check("S25", "a transition package that ships a Go binary stops everything, and nothing is written",
          r.returncode == 2 and "ships code" in r.stderr and "usr/sbin/ancien-essai" in r.stderr and not os.path.exists(o),
          r.stderr[-300:])
    for suite in ("jammy", "noble"):
        os.unlink(os.path.join(work, suite, "ancien-essai_0.1.0-zcsng1_all.deb"))
    table3 = dict(table, paquets=dict(table["paquets"], **{"zimbra-core": {"famille": "zimbr", "exposition": "entree"}}))
    comp3 = os.path.join(work, "composants-famille.json")
    json.dump(table3, open(comp3, "w"))
    o = os.path.join(work, "sortie-S24")
    r = run([a if a != comp else comp3 for a in base] + ["--sortie", o], work)
    check("S24", "a family the table does not define stops everything, and nothing is written",
          r.returncode == 2 and "family 'zimbr'" in r.stderr and not os.path.exists(o), r.stderr[-300:])
    # A module rebuilt from an upstream .deb, with no SBOM of its own: paquets/<module>/amont.json in the tree.
    table4 = dict(table, paquets=dict(table["paquets"], **{"zimbra-oo-essai": {"famille": "module", "exposition": "entree"}}))
    comp4 = os.path.join(work, "composants-amont.json")
    json.dump(table4, open(comp4, "w"))
    upstream = {"paquet_amont": "onlyoffice-documentserver", "version_amont": "10.0.0-169", "sha256": AMONT,
                "revision": "zcsng6"}
    def arbre_amont(name, a):
        t_ = arbre(name, source)
        os.makedirs(os.path.join(t_, "paquets", "zimbra-oo-essai"))
        json.dump(a, open(os.path.join(t_, "paquets", "zimbra-oo-essai", "amont.json"), "w"))
        return t_
    for suite in ("jammy", "noble"):
        deb(os.path.join(work, suite, "zimbra-oo-essai_10.0.0.169-zcsng6_amd64.deb"), "zimbra-oo-essai",
            "10.0.0.169-zcsng6", [("opt/zimbra/onlyoffice/documentserver/x", b"x")])
    def with_amont(name, a):
        swap = {comp: comp4, tree: arbre_amont(name, a)}
        return [swap.get(x, x) for x in base]
    base4 = with_amont("arbre-amont", upstream)
    o = os.path.join(work, "sortie-S26")
    r = run(base4 + ["--sortie", o], work)
    ok = r.returncode == 0
    if ok:
        p26 = {c["purl"]: c for c in json.load(open(os.path.join(o, "produit.json")))["composants"]}
        ds = p26.get("pkg:deb/onlyoffice/onlyoffice-documentserver@10.0.0-169?arch=amd64", {})
        c26 = json.load(open(os.path.join(o, "controle.json")))
        ok = (ds.get("paquets") == ["fluid-ng-essai", "zimbra-oo-essai"] and ds.get("series") == ["jammy", "noble"] and
              ds.get("sha256") == [AMONT] and c26.get("modules_lies_par_amont_json") == [
                  "zimbra-oo-essai (%s) : %s" % (s_, ds["purl"]) for s_ in ("jammy", "noble")])
    check("S26", "a module rebuilt from the upstream .deb another package's SBOM declares is linked to that component, "
          "in both suites, and said in controle.json", ok, r.stderr[-300:] if r.returncode else "")
    for n, a, mot in (("S27", dict(upstream, sha256="ef" * 32), "declared by no package SBOM"),
                      ("S28", dict(upstream, revision="zcsng7"), "10.0.0.169-zcsng7")):
        o = os.path.join(work, "sortie-" + n)
        r = run(with_amont("arbre-" + n, a) + ["--sortie", o], work)
        check(n, {"S27": "an upstream sum no package SBOM declares stops everything, and nothing is written",
                  "S28": "an amont.json of another version than the shipped package stops everything"}[n],
              r.returncode == 2 and mot in r.stderr and "zimbra-oo-essai" in r.stderr and not os.path.exists(o),
              r.stderr[-300:])
    # The contract's names, in the first pass's files and in the SBOM of inventaire.py (the tiers inventory).
    spec = importlib.util.spec_from_file_location("inventaire", os.path.join(os.path.dirname(HERE), "inventaire.py"))
    inv = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(inv)
    tiers = inv.sbom([{"recette": "foo", "nom": "foo", "version": "1.2.3", "exposition": "sortie",
                       "source": "https://example.test/foo-1.2.3.tar.gz"}], "106", "2026-11-16T00:00:00Z")
    names = sorted({p["name"] for c in bom["components"] + tiers["components"] for p in c["properties"]} |
                   {p["name"] for p in bom["metadata"]["properties"]})
    debs = sorted(c["purl"] for c in prod["composants"] if c["famille"] == "paquet")
    meta = bom["metadata"]["component"]
    check("S29", "the contract's names are fluid-ng's: the product, its bom-ref, every property, the purl of each "
          "of our packages, and the product and properties of the tiers inventory",
          prod["produit"] == ctl["produit"] == meta["name"] == "fluid-ng" and meta["bom-ref"] == "fluid-ng@106" and
          all(n.startswith(("veille-cve:", "fluid-ng:")) for n in names) and
          debs and all(p.startswith("pkg:deb/fluid-ng/") for p in debs) and
          tiers["metadata"]["component"]["name"] == "fluid-ng-tiers",
          (prod["produit"], meta, [n for n in names if not n.startswith(("veille-cve:", "fluid-ng:"))],
           [p for p in debs if not p.startswith("pkg:deb/fluid-ng/")][:2], tiers["metadata"]["component"]["name"]))
    print("%d OK, %d FAIL" % (results.count(True), results.count(False)))
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
