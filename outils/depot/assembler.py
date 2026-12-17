#!/usr/bin/env python3
"""Gather, for one suite, the packages to publish in our apt repository into one directory, for depot.py publier.

    python3 outils/depot/assembler.py <sortie> <jammy|noble>
            [--chaine <travail de chaine.py> --recettes <répertoire> --info <info.jsonl>
             [--sans-arbre <raison> --arbre-ancien <arbre>...]]      the whole third-party chain
            [--pool <répertoire>]...      other packages of the chain (searched recursively)
            [--archive <zcs-….tgz>]...    packages built by zm-build (packages/*.deb of the archive)
            [--paquet <.deb|répertoire>]... modules (paquets/*), and anything built apart
            [--publie <dépôt>]...         a repository already published (depot.py layout), to check against
            [--zimbra <dists>]...         Zimbra's apt mirror dists for THIS suite, to refuse any package below Zimbra's
            [--precedente <zcs-….tgz>]    the previous GA's archive, same suite, to refuse any package below its own
            [--garder-dbg] [--exclure <nom>]... [--tolerer-refus] [--exiger-dependances]

--chaine takes, for every recipe of build-order (read by chaine.order from --recettes, the directory chaine.py was
given: one reading only), the packages of its last build: sorties/<recette>/*.deb, which must be what chaine.jsonl
lists for it. A recipe of build-order that has no package (never built, last build failed, sorties/ unlike
chaine.jsonl), or a recipe of chaine.jsonl that build-order does not name, stops everything, whatever
--tolerer-refus: a publication carries every recipe or none. The only exceptions are two explicit lists below:
NO_PACKAGE, per suite, of the recipes that legitimately build no package there; RETIRED, of the recipes taken out of
build-order on purpose, whose lines a pass built before them still has (left out, never published, listed).
Each kept line is then compared with the final tree, which --info describes (chaine.py --info-seulement, run on
--recettes as they are now): the same zname and pvers; and, when the line says what its build read (chaine.py
recipe_state), the same tree of packages/<recette>, committed, and the same blob for every shared makefile.
versions.def is shared by every recipe: a change of its blob alone is reported, zname and pvers decide. A line
without that record (built before chaine.py wrote it) is accepted only with --sans-arbre <raison>, and one
--arbre-ancien or more: those recipes, the reason, and git diff --stat from each old tree to the final one go into
assemblage.json, for the check made by hand.
Each package goes through the very checks of depot.py publier (name zimbra-*, fluid-ng-* or zcs-ng-*, our revision
+zcsng<n> or -zcsng<n>, no epoch, amd64 or all, no mark of the other Ubuntu release): what would be refused
there is refused here, and listed. What we build (--chaine, --pool, --archive) must carry this build's
+zcsng<n>, n being sources/revision-zcsng; a package of paquets/ (--paquet) its own -zcsng<m>.
One package per (name, version, architecture): the same bytes from two origins are kept once, different bytes
stop everything and nothing is written. The same holds against what is already published: with --publie, a package
whose name, version and architecture are in that repository's pool (pool/<suite>/…, never replaced) with other bytes
stops everything, both SHA-256 said; a new content needs a new version. The same bytes are a republication, kept and
listed (depot.py publier then skips them). Without it, depot.py publier refuses the same, but only at publication:
a trial GA built apart (2026-11-09) had packages of pkg-build.pl under the versions the repository published,
with other bytes, and the VM saw them as downgrades.
--precedente takes the archive of the previous GA, of the same suite. A kept package whose name it has must not be
below it, as dpkg --compare-versions says: apt would not upgrade it, and the installer's full-upgrade refuses the
whole archive. On 2026-12-04, zimbra-timezone-data took the upstream date of a patch, 4.0.0.1793337383, below the
4.0.0.1794232800 of GA 113, and only the upgrade on a VM saw it. A name of the previous archive that the set no longer
has is only listed: a package retired on purpose (zimbra-dnscache).
-dbg and -dbgsym packages are left out unless --garder-dbg. Some packages are left out by rule, whatever the
inputs (EXCLUDED below, said in the output), others by --exclure.
Writes into <sortie>, which must be new or empty: the .deb files under their canonical name, linked when
possible, else copied and checked; assemblage.json (inputs and their SHA-256, counts per origin, kept,
duplicates, refused, excluded); sbom.json (CycloneDX: one component per package, with the components of
its own SBOM when <paquet>.sbom.json lies next to it).
The dependencies on zimbra-*, fluid-ng-* and zcs-ng-* (Depends, Pre-Depends, Provides included) must be satisfied within
the set: those that are not are listed, and --exiger-dependances makes them fatal (the full set of a
publication). Versions are compared as dpkg does.
Exit code 0, or 1 if a package is refused (unless --tolerer-refus), two differ under the same name, or a recipe
lacks its packages.
Standard library and depot.py; dpkg-deb for zstd packages when Python is older than 3.14.
"""

import argparse
import datetime
import gzip
import json
import lzma
import os
import re
import shutil
import subprocess
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import depot  # noqa: E402
sys.path.insert(1, os.path.join(HERE, "..", "paquets"))
import chaine  # noqa: E402  (order: build-order read as the chain reads it)

# Left out whatever the inputs. Putting one in or taking one out of this list is a decision, made in the code, not on
# the command line. Empty since fluid-ng-2fa entered the v1 (decided 2026-11-12).
EXCLUDED = {}
# Recipes of build-order that legitimately build no package for a suite, with the reason. Never guessed: a recipe
# is listed here by a decision, made in the code. For a listed recipe, its last build must have succeeded with no
# package (chaine.jsonl, sorties/); one that builds packages again is refused until this list is corrected.
NO_PACKAGE = {
    "jammy": {},
    "noble": {},
}
# Recipes taken out of build-order on purpose, with the reason. A pass built before that keeps their lines in
# chaine.jsonl, and their sorties/: those are left out, never published, and listed in assemblage.json. A recipe
# listed here that build-order still names is refused: the list is no longer right. Never guessed: a recipe is listed
# here by a decision, made in the code.
RETIRED = {
    **{r: "recettes 0058 : le correcteur sans httpd ni PHP (fluid-ng-spell)"
       for r in ("thirdparty/apr", "thirdparty/apr-util", "thirdparty/httpd", "thirdparty/php", "zimbra/apache-base",
                 "zimbra/apache-components")},
    **{r: "recettes 0114 : plus de zimbra-dnscache, la résolution des noms est au système"
       for r in ("thirdparty/unbound", "zimbra/dnscache-base", "zimbra/dnscache-components")},
}
DEBUG = ("-dbg", "-dbgsym")
RELEASE_OF_ARCHIVE = {"UBUNTU22_64": "jammy", "UBUNTU24_64": "noble"}
DEB_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.+~_:-]*\.deb$")
REVISION_FILE = os.path.join(HERE, "..", "..", "sources", "revision-zcsng")


def our_revision():
    """n of +zcsng<n>, the one revision of every package this build made (docs/fabrication.md, 'Versions')."""
    with open(REVISION_FILE, encoding="utf-8") as f:
        value = f.read().strip()
    if not value.isdigit():
        raise depot.Refus("sources/revision-zcsng : un entier attendu, pas %r" % value[:20])
    return int(value)


def check_revision(version, origin, n, basename):
    """What we build carries +zcsng<n> of this build; a package of paquets/ carries its own -zcsng<m>."""
    if origin.startswith("paquets:"):
        if not re.search(r"-(zcsng|fluidng)[0-9]+$", version):
            raise depot.Refus("%s : version %r sans révision -zcsng<m> ou -fluidng<m> (paquets/)" % (basename, version))
    elif not version.endswith("+zcsng%d" % n):
        raise depot.Refus("%s : version %r sans le +zcsng%d de cette construction (sources/revision-zcsng)"
                          % (basename, version, n))


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True)
    if r.returncode:
        raise depot.Refus("git -C %s %s : %s" % (repo, " ".join(args), r.stderr.strip()[-200:]))
    return r.stdout


VERSIONS_DEF = "packages/versions.def"


def against_final(recipes, last, recettes, suite, info_path, sans_arbre, anciens):
    """Problems of the kept lines against the final tree (info.jsonl), and the record for assemblage.json."""
    packages = os.path.join(recettes, "packages")
    final = git(packages, "rev-parse", "HEAD^{tree}").strip()
    info = {}
    with open(info_path, encoding="utf-8") as f:
        for line in f:
            if line.strip():
                e = json.loads(line)
                if e.get("suite") != suite:
                    raise depot.Refus("%s : %s décrite pour %s, pas pour %s" % (info_path, e.get("recette"), e.get("suite"), suite))
                info[e.get("recette")] = e
    trees = {e.get("arbre_recettes") for e in info.values()}
    if trees != {final}:
        raise depot.Refus("%s décrit l'arbre %s, les recettes sont à %s : relancer chaine.py --info-seulement"
                          % (info_path, ", ".join(sorted(str(t) for t in trees)), final))
    problems, without, versions_changed = [], [], []
    for r in recipes:
        entry = last.get(r)
        if entry is None or entry.get("code") != 0 or r in NO_PACKAGE.get(suite, {}):
            continue  # already refused, or nothing published for it
        now = info.get(r)
        if now is None or now.get("code") != 0 or not now.get("zname"):
            problems.append((r, "absente d'info.jsonl, ou en échec : relancer chaine.py --info-seulement"))
            continue
        for k in ("zname", "pvers"):
            if entry.get(k) != now.get(k):
                problems.append((r, "%s %r à la construction, %r dans l'arbre final" % (k, entry.get(k), now.get(k))))
        if entry.get("arbre") is None:
            without.append(r)
            continue
        if not entry.get("propre"):
            problems.append((r, "construite depuis une recette modifiée, pas commitée"))
        if not now.get("propre"):
            problems.append((r, "modifiée, pas commitée, dans les recettes d'aujourd'hui"))
        if entry["arbre"] != now.get("arbre"):
            problems.append((r, "recette changée depuis sa construction : arbre %s, %s dans l'arbre final"
                             % (entry["arbre"][:12], str(now.get("arbre"))[:12])))
        before, after = entry.get("partages") or {}, now.get("partages") or {}
        for path in sorted(set(before) | set(after)):
            if before.get(path) == after.get(path):
                continue
            if path == VERSIONS_DEF and path in before and path in after:
                versions_changed.append(r)
            else:
                problems.append((r, "%s changé depuis sa construction (%s, %s dans l'arbre final)"
                                 % (path, str(before.get(path))[:12], str(after.get(path))[:12])))
        if entry.get("hors_recettes") != now.get("hors_recettes"):
            problems.append((r, "makefiles hors des recettes : %s à la construction, %s aujourd'hui"
                             % (entry.get("hors_recettes"), now.get("hors_recettes"))))
    record = {"info": os.path.abspath(info_path), "info_sha256": depot.sha256_file(info_path), "arbre_final": final,
              "versions_def_changee_pvers_identiques": versions_changed}
    if without and not sans_arbre:
        for r in without:
            problems.append((r, "ligne sans arbre (construite avant que chaine.py l'écrive) : --sans-arbre <raison> "
                             "et --arbre-ancien pour l'accepter"))
    elif sans_arbre:
        if not without:
            raise depot.Refus("--sans-arbre : toutes les lignes ont leur arbre, l'option est de trop")
        if not anciens:
            raise depot.Refus("--sans-arbre demande au moins un --arbre-ancien, pour le git diff --stat")
        diffs = {}
        for t in anciens:
            if subprocess.run(["git", "-C", packages, "cat-file", "-e", t + "^{tree}"], capture_output=True).returncode:
                raise depot.Refus("--arbre-ancien %s : pas un arbre de %s" % (t, packages))
            diffs[t] = git(packages, "diff", "--stat", t, final, "--")
        record["sans_arbre"] = {"raison": sans_arbre, "recettes": without, "git_diff_stat": diffs}
    return problems, record


def chain_candidates(work, recettes, suite, info_path, sans_arbre=None, anciens=()):
    """(origin, path) of the packages of the last build of every recipe of build-order, and the input's record.
    Raises, after listing them, when a recipe lacks its packages or differs from the final tree: nothing is
    assembled then."""
    work, recettes = os.path.abspath(work), os.path.abspath(recettes)
    try:
        recipes = chaine.order(recettes)  # the chain's own reading of build-order, never a second one
    except SystemExit as e:
        raise depot.Refus("build-order refusé par chaine.order : %s" % e)
    if not recipes:
        raise depot.Refus("%s/packages/build-order : aucune recette" % recettes)
    journal = os.path.join(work, "chaine.jsonl")
    if not os.path.isfile(journal):
        raise depot.Refus("%s absent : pas un répertoire de travail de chaine.py" % journal)
    last = {}  # a recipe built again (--seulement) has a later line, which is the one that counts
    with open(journal, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            if not line.strip():
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                raise depot.Refus("%s, ligne %d : pas du JSON" % (journal, n))
            if entry.get("suite") != suite:
                raise depot.Refus("%s, ligne %d : %s construite pour %s, pas pour %s"
                                  % (journal, n, entry.get("recette"), entry.get("suite"), suite))
            last[entry.get("recette")] = entry
    problems, out, per_recipe = [], [], {}
    for r in recipes:
        entry, sortie = last.get(r), os.path.join(work, "sorties", r.replace("/", "_"))
        if entry is None:
            problems.append((r, "jamais construite dans cette passe"))
            continue
        if entry.get("code") != 0:
            problems.append((r, "dernière construction en échec (code %s)" % entry.get("code")))
            continue
        listed = sorted(p.get("deb") or "" for p in entry.get("paquets") or [])
        on_disk = sorted(f for f in os.listdir(sortie) if f.endswith(".deb")) if os.path.isdir(sortie) else []
        if r in NO_PACKAGE.get(suite, {}):
            if listed or on_disk:
                problems.append((r, "listée sans paquet pour %s (NO_PACKAGE), mais en a %d : la liste n'est plus juste"
                                 % (suite, max(len(listed), len(on_disk)))))
            else:
                per_recipe[r] = []
            continue
        if not listed:
            problems.append((r, "aucun paquet pour sa dernière construction dans chaine.jsonl"))
            continue
        if on_disk != listed:
            problems.append((r, "sorties/%s : %d .deb sur le disque, %d dans chaine.jsonl, pas les mêmes"
                             % (os.path.basename(sortie), len(on_disk), len(listed))))
            continue
        for f in listed:
            p = os.path.join(sortie, f)
            if os.path.islink(p) or not os.path.isfile(p):
                raise depot.Refus("%s : pas un fichier ordinaire" % p)
            out.append(("chaine:" + work, p))
        per_recipe[r] = listed
    retired = {}
    for r in sorted(r for r in last if r not in recipes):
        if r in RETIRED:
            e = last[r]
            retired[r] = {"raison": RETIRED[r], "code": e.get("code"),
                          "paquets_laisses": sorted(p.get("deb") or "" for p in e.get("paquets") or [])}
        else:
            problems.append((r, "dans chaine.jsonl, absente de build-order : ces recettes ne sont pas celles de la passe"))
    for r in sorted(set(RETIRED) & set(recipes)):
        problems.append((r, "dans RETIRED, mais build-order la nomme toujours : la liste n'est plus juste"))
    for r in sorted(set(NO_PACKAGE.get(suite, {})) - set(recipes)):
        problems.append((r, "dans NO_PACKAGE pour %s, absente de build-order" % suite))
    try:
        tree_problems, trees = against_final(recipes, last, recettes, suite, info_path, sans_arbre, anciens)
    except (depot.Refus, OSError, ValueError) as e:  # listed with the others, not instead of them
        tree_problems, trees = [("arbre final", str(e))], {}
    problems += tree_problems
    if problems:
        for r, why in problems:
            print("RECETTE          %s : %s" % (r, why))
        raise depot.Refus("passe %s : %d problème(s) de recette (paquets, build-order, arbre final), sur %d recettes :"
                          " rien n'est écrit" % (work, len(problems), len(recipes)))
    for r, why in retired.items():
        print("RETIRÉE          %s : %d paquet(s) de sa dernière construction laissé(s) de côté (%s)"
              % (r, len(why["paquets_laisses"]), why["raison"]))
    for r in trees["versions_def_changee_pvers_identiques"]:
        print("versions.def     %s : changé depuis sa construction, zname et pvers identiques" % r)
    if "sans_arbre" in trees:
        sa = trees["sans_arbre"]
        print("SANS ARBRE       %d recette(s) acceptées sans arbre : %s" % (len(sa["recettes"]), sa["raison"]))
        for t, stat in sa["git_diff_stat"].items():
            print("                 git diff --stat %s %s : %s" % (t[:12], trees["arbre_final"][:12],
                                                                (stat.strip().splitlines() or ["aucune différence"])[-1].strip()))
    record = {"type": "chaine", "chemin": work, "recettes": recettes,
              "build_order_sha256": depot.sha256_file(os.path.join(recettes, "packages", "build-order")),
              "nombre_de_recettes": len(recipes), "paquets": len(out), "par_recette": per_recipe,
              "sans_paquet": dict(NO_PACKAGE.get(suite, {})), "retirees": retired, "arbres": trees}
    return out, record


def candidates(args, staging):
    """(origin, path) of every package offered; archives are unpacked into staging (their .deb only)."""
    out, inputs = [], []
    if args.chaine:
        found, record = chain_candidates(args.chaine, args.recettes, args.suite, args.info, args.sans_arbre,
                                         args.arbre_ancien)
        out += found
        inputs.append(record)
    for pool in args.pool:
        if not os.path.isdir(pool):
            raise depot.Refus("pool %s : pas un répertoire" % pool)
        found = 0
        for base, dirs, files in os.walk(pool):
            dirs.sort()
            for f in sorted(files):
                if f.endswith(".deb"):
                    p = os.path.join(base, f)
                    if os.path.islink(p) or not os.path.isfile(p):
                        raise depot.Refus("%s : pas un fichier ordinaire" % p)
                    out.append(("pool:" + os.path.abspath(pool), p))
                    found += 1
        inputs.append({"type": "pool", "chemin": os.path.abspath(pool), "paquets": found})
    for archive in args.archive:
        m = re.search(r"(UBUNTU\d\d_64)", os.path.basename(archive))
        if not m or RELEASE_OF_ARCHIVE.get(m.group(1)) != args.suite:
            raise depot.Refus("archive %s : pas de la série %s" % (os.path.basename(archive), args.suite))
        target = os.path.join(staging, "archive-%d" % len(inputs))
        os.makedirs(target)
        found = 0
        with tarfile.open(archive, "r:gz") as t:
            for member in t:
                parts = member.name.split("/")
                if len(parts) == 3 and parts[0].startswith("zcs-") and parts[1] == "packages" and parts[2].endswith(".deb"):
                    if not member.isfile() or not DEB_NAME.match(parts[2]):
                        raise depot.Refus("archive %s : membre refusé %r" % (os.path.basename(archive), member.name))
                    with t.extractfile(member) as src, open(os.path.join(target, parts[2]), "wb") as dst:
                        shutil.copyfileobj(src, dst, 1 << 20)
                    out.append(("archive:" + os.path.basename(archive), os.path.join(target, parts[2])))
                    found += 1
        inputs.append({"type": "archive", "chemin": os.path.abspath(archive), "sha256": depot.sha256_file(archive),
                       "paquets": found})
    for item in args.paquet:
        paths = [item] if item.endswith(".deb") else sorted(
            os.path.join(b, f) for b, _, fs in os.walk(item) for f in fs if f.endswith(".deb"))
        for p in paths:
            if os.path.islink(p) or not os.path.isfile(p):
                raise depot.Refus("%s : pas un fichier ordinaire" % p)
            out.append(("paquets:" + os.path.abspath(item), p))
        inputs.append({"type": "paquets", "chemin": os.path.abspath(item), "paquets": len(paths)})
    return out, inputs


def place(src, target, sha):
    """A hard link when on the same file system, else a copy, checked."""
    try:
        os.link(src, target)
    except OSError:
        shutil.copyfile(src, target)
        if depot.sha256_file(target) != sha:
            raise depot.Refus("%s : copie différente de l'original" % src)
    os.chmod(target, 0o644)


def _order(c):
    if c is None or c.isdigit():
        return 0
    if c.isalpha():
        return ord(c)
    return -1 if c == "~" else ord(c) + 256


def _verrevcmp(a, b):
    """dpkg's verrevcmp: non-digit parts by _order, digit parts as numbers."""
    i = j = 0
    while i < len(a) or j < len(b):
        first_diff = 0
        while (i < len(a) and not a[i].isdigit()) or (j < len(b) and not b[j].isdigit()):
            ac, bc = _order(a[i] if i < len(a) else None), _order(b[j] if j < len(b) else None)
            if ac != bc:
                return ac - bc
            i, j = i + 1, j + 1
        while i < len(a) and a[i] == "0":
            i += 1
        while j < len(b) and b[j] == "0":
            j += 1
        while i < len(a) and a[i].isdigit() and j < len(b) and b[j].isdigit():
            first_diff = first_diff or ord(a[i]) - ord(b[j])
            i, j = i + 1, j + 1
        if i < len(a) and a[i].isdigit():
            return 1
        if j < len(b) and b[j].isdigit():
            return -1
        if first_diff:
            return first_diff
    return 0


def vercmp(a, b):
    """Debian version comparison, as dpkg --compare-versions: <0, 0 or >0."""
    def split(v):
        epoch, sep, rest = v.partition(":")
        if not sep:
            epoch, rest = "0", v
        upstream, sep, revision = rest.rpartition("-")
        return int(epoch or 0), (upstream if sep else rest), (revision if sep else "")
    (ea, ua, ra), (eb, ub, rb) = split(a), split(b)
    return (ea > eb) - (ea < eb) or _verrevcmp(ua, ub) or _verrevcmp(ra, rb)


OPS = {"<<": lambda c: c < 0, "<=": lambda c: c <= 0, "=": lambda c: c == 0, ">=": lambda c: c >= 0, ">>": lambda c: c > 0,
       "<": lambda c: c <= 0, ">": lambda c: c >= 0}
OURS = ("zimbra-", "zcs-ng-", "fluid-ng-")


def unresolved(kept, controls):
    """Dependencies on zimbra-*, fluid-ng-* or zcs-ng-* that no package of the set satisfies (Depends, Pre-Depends). An
    alternative that names another package is left to Ubuntu."""
    have = {}
    for (name, version, arch), fields in controls.items():
        have.setdefault(name, []).append(version)
        for prov in (depot.field(fields, "Provides") or "").split(","):
            m = re.match(r"^\s*([^\s(:]+)(?::\S+)?\s*(?:\(\s*=\s*([^)\s]+)\s*\))?", prov)
            if m and m.group(1):
                have.setdefault(m.group(1), []).append(m.group(2))
    missing = []
    for (name, version, arch), fields in sorted(controls.items()):
        for kind in ("Pre-Depends", "Depends"):
            for clause in (depot.field(fields, kind) or "").replace("\n", " ").split(","):
                alternatives = []
                for alt in clause.split("|"):
                    m = re.match(r"^\s*([^\s(:\[]+)(?::\S+)?\s*(?:\(\s*(<<|<=|>=|>>|=|<|>)\s*([^)\s]+)\s*\))?", alt)
                    if m:
                        alternatives.append(m.groups())
                if not alternatives or not all(a[0].startswith(OURS) for a in alternatives):
                    continue
                def ok(dep, op, ver):
                    return any(v is not None and (op is None or OPS[op](vercmp(v, ver))) or (v is None and op is None)
                               for v in have.get(dep, []))
                if not any(ok(*a) for a in alternatives):
                    missing.append({"paquet": name, "depend": clause.strip()})
    return missing


def sbom(suite, kept, now):
    components = []
    for (name, version, arch), k in sorted(kept.items()):
        c = {"type": "application", "name": name, "version": version,
             "purl": "pkg:deb/zcs-ng/%s@%s?arch=%s&distro=%s" % (name, version, arch, suite),
             "hashes": [{"alg": "SHA-256", "content": k["sha256"]}],
             "properties": [{"name": "zcs-ng:origine", "value": o} for o in k["origines"]]}
        for src in k["sources"]:
            side = src + ".sbom.json"
            if os.path.isfile(side):
                try:
                    inner = json.load(open(side, encoding="utf-8")).get("components", [])
                except ValueError:
                    inner = []
                if inner:
                    c["components"] = inner
                break
        components.append(c)
    return {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
            "metadata": {"timestamp": now, "component": {"type": "application", "name": "zcs-ng-depot-" + suite}},
            "components": components}


def published_against(repos, suite, kept):
    """Each kept package against the pools of the published repositories: (conflicts, republications)."""
    conflicts, same = [], []
    for repo in repos:
        if not os.path.isdir(os.path.join(repo, "pool")):
            raise depot.Refus("--publie %s : pas un dépôt (pool/ absent)" % repo)
        for (name, version, arch), k in sorted(kept.items()):
            path = os.path.join(repo, "pool", suite, name[0], name, "%s_%s_%s.deb" % (name, version, arch))
            if not os.path.isfile(path):
                continue
            sha = depot.sha256_file(path)
            if sha == k["sha256"]:
                same.append({"paquet": name, "version": version, "architecture": arch, "depot": os.path.abspath(repo)})
            else:
                conflicts.append("%s %s %s : au pool de %s, sha256 %s ; ici (%s), sha256 %s"
                                 % (name, version, arch, os.path.abspath(repo), sha, k["origines"][0], k["sha256"]))
    return conflicts, same


def below_zimbra(roots, kept):
    """Each kept package against the HIGHEST version Zimbra publishes for the same name: the barrier
    « aucun de nos paquets sous celui de Zimbra ». Our +zcsng<n> keeps a same-upstream rebuild above
    Zimbra's; a package below means our recipe lags (the apt pin would then propose a downgrade, and a
    server migrating from Zimbra would keep its own). roots: Packages files, or dirs walked for them —
    point them at the SAME suite's dists (the .22.04/.24.04 tag is in the version). Needs dpkg."""
    def _open(f):
        if f.endswith(".gz"):
            return gzip.open(f, "rt", encoding="utf-8", errors="replace")
        if f.endswith(".xz"):
            return lzma.open(f, "rt", encoding="utf-8", errors="replace")
        return open(f, "rt", encoding="utf-8", errors="replace")

    highest = {}
    for root in roots:
        if os.path.isfile(root):
            root_files = [root]
        else:
            root_files = []
            for dp, _dn, fns in os.walk(root):
                # one index per directory is enough; prefer plain, then .gz, then .xz
                for cand in ("Packages", "Packages.gz", "Packages.xz"):
                    if cand in fns:
                        root_files.append(os.path.join(dp, cand))
                        break
            # refuse per root, named: an empty root (a missing repo × suite) would silently let a
            # package below Zimbra through. The caller must point --zimbra at complete, fresh dists.
            if not root_files:
                raise depot.Refus("--zimbra : aucun index Packages/.gz/.xz sous %s "
                                  "(dépôt × suite absent ou miroir incomplet)" % root)
        names_here = set()
        for f in root_files:
            with _open(f) as fh:
                text = fh.read()
            for block in text.split("\n\n"):
                name = version = None
                for line in block.splitlines():
                    if line.startswith("Package:"):
                        name = line.split(":", 1)[1].strip()
                    elif line.startswith("Version:"):
                        version = line.split(":", 1)[1].strip()
                if name and version:
                    names_here.add(name)
                    if name not in highest or dpkg_compare(version, "gt", highest[name]):
                        highest[name] = version
        print("zimbra  %-48s  %d noms (%d index)" % (root, len(names_here), len(root_files)))
    below = []
    for (name, version, arch), _k in sorted(kept.items()):
        theirs = highest.get(name)
        if theirs is not None and dpkg_compare(version, "lt", theirs):
            below.append({"paquet": name, "version": version, "architecture": arch, "zimbra": theirs})
    return below


def dpkg_compare(a, op, b):
    """dpkg --compare-versions a op b, for below_zimbra and below_previous: True on 0, False on 1. Any other code (a
    version dpkg refuses, dpkg failing) is a refusal, never a « no » that would let a package through. Needs dpkg."""
    rc = subprocess.run(["dpkg", "--compare-versions", a, op, b]).returncode
    if rc not in (0, 1):
        raise depot.Refus("dpkg --compare-versions %s %s %s : code %d" % (a, op, b, rc))
    return rc == 0


def below_previous(archive, suite, staging, kept):
    """Each kept package against the package of the same name in the previous GA's archive, same suite:
    (record of that archive for assemblage.json, the kept packages below it)."""
    base = os.path.basename(archive)
    m = re.search(r"(UBUNTU\d\d_64)", base)
    if not m or RELEASE_OF_ARCHIVE.get(m.group(1)) != suite:
        raise depot.Refus("--precedente %s : pas de la série %s" % (base, suite))
    target = os.path.join(staging, "precedente")
    os.makedirs(target)
    theirs = {}
    with tarfile.open(archive, "r:gz") as t:
        for member in t:
            parts = member.name.split("/")
            if len(parts) == 3 and parts[0].startswith("zcs-") and parts[1] == "packages" and parts[2].endswith(".deb"):
                if not member.isfile() or not DEB_NAME.match(parts[2]):
                    raise depot.Refus("--precedente %s : membre refusé %r" % (base, member.name))
                path = os.path.join(target, parts[2])
                with t.extractfile(member) as src, open(path, "wb") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
                fields = depot.parse_control(depot.control_text(path), parts[2])
                os.remove(path)
                name, version = depot.field(fields, "Package"), depot.field(fields, "Version")
                if not name or not version:
                    raise depot.Refus("--precedente %s : %s sans Package ni Version" % (base, parts[2]))
                if name not in theirs or dpkg_compare(version, "gt", theirs[name]):
                    theirs[name] = version
    if not theirs:
        raise depot.Refus("--precedente %s : aucun paquet sous zcs-*/packages/" % base)
    ours = {name for name, _version, _arch in kept}
    below = []
    for (name, version, arch), _k in sorted(kept.items()):
        prev = theirs.get(name)
        if prev is not None and dpkg_compare(version, "lt", prev):
            below.append({"paquet": name, "version": version, "architecture": arch, "precedente": prev})
    record = {"chemin": os.path.abspath(archive), "sha256": depot.sha256_file(archive), "paquets": len(theirs),
              "compares": len(set(theirs) & ours), "absents": sorted(set(theirs) - ours)}
    return record, below


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("sortie")
    ap.add_argument("suite", choices=sorted(depot.SUITES))
    ap.add_argument("--chaine", help="répertoire de travail de chaine.py : toutes les recettes de build-order")
    ap.add_argument("--recettes", help="avec --chaine : le répertoire --recettes donné à chaine.py")
    ap.add_argument("--info", help="avec --chaine : info.jsonl de chaine.py --info-seulement, sur l'arbre final")
    ap.add_argument("--sans-arbre", metavar="RAISON", help="accepter les lignes de chaine.jsonl sans arbre, pour cette raison")
    ap.add_argument("--arbre-ancien", action="append", default=[], help="avec --sans-arbre : un arbre de construction")
    ap.add_argument("--pool", action="append", default=[])
    ap.add_argument("--archive", action="append", default=[])
    ap.add_argument("--paquet", action="append", default=[])
    ap.add_argument("--publie", action="append", default=[], metavar="DÉPÔT",
                    help="un dépôt déjà publié (pool/ de depot.py) : même nom, version et architecture, mêmes octets")
    ap.add_argument("--zimbra", action="append", default=[], metavar="DISTS",
                    help="barrière : des dists du miroir apt de Zimbra pour CETTE suite (ou des fichiers Packages) ; "
                         "refuse si un paquet retenu est sous la version Zimbra du même nom. Besoin de dpkg.")
    ap.add_argument("--precedente", metavar="ARCHIVE",
                    help="l'archive de la GA précédente, même série : refuse si un paquet retenu est sous sa version du "
                         "même nom (dpkg --compare-versions). Besoin de dpkg.")
    ap.add_argument("--garder-dbg", action="store_true")
    ap.add_argument("--exclure", action="append", default=[], help="un paquet de plus à laisser de côté")
    ap.add_argument("--tolerer-refus", action="store_true", help="code 0 même avec des paquets refusés")
    ap.add_argument("--exiger-dependances", action="store_true",
                    help="code 1 si une dépendance zimbra-*, fluid-ng-* ou zcs-ng-* n'est pas satisfaite dans l'ensemble")
    args = ap.parse_args()
    if not (bool(args.chaine) == bool(args.recettes) == bool(args.info)):
        ap.error("--chaine, --recettes et --info vont ensemble")
    if (args.sans_arbre or args.arbre_ancien) and not args.chaine:
        ap.error("--sans-arbre et --arbre-ancien vont avec --chaine")
    if args.arbre_ancien and not args.sans_arbre:
        ap.error("--arbre-ancien va avec --sans-arbre")
    out = os.path.abspath(args.sortie)
    if os.path.exists(out) and os.listdir(out):
        print("REFUS : %s n'est pas vide" % out, file=sys.stderr)
        return 1
    os.makedirs(out, exist_ok=True)
    staging = os.path.join(out, ".travail")
    os.makedirs(staging)
    excluded_rules = dict(EXCLUDED, **{n: "exclu à la demande (--exclure)" for n in args.exclure})
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat()
    kept, refused, excluded, conflicts, per_origin, controls = {}, [], [], [], {}, {}
    try:
        revision = our_revision()
        offered, inputs = candidates(args, staging)
        for origin, path in offered:
            count = per_origin.setdefault(origin.split(":")[0] + ":" + os.path.basename(origin.split(":", 1)[1]),
                                          {"offerts": 0, "retenus": 0, "doublons": 0, "refusés": 0, "exclus": 0})
            count["offerts"] += 1
            base = os.path.basename(path)
            try:
                fields = depot.parse_control(depot.control_text(path), base)
                name = depot.field(fields, "Package") or "?"
                if name in excluded_rules or name.endswith(DEBUG) and not args.garder_dbg:
                    reason = excluded_rules.get(name, "paquet de débogage (--garder-dbg pour le garder)")
                    excluded.append({"paquet": name, "version": depot.field(fields, "Version"), "origine": origin, "raison": reason})
                    count["exclus"] += 1
                    continue
                key = depot.check_package(fields, args.suite, base)
                check_revision(key[1], origin, revision, base)
            except depot.Refus as e:
                refused.append({"fichier": base, "origine": origin, "raison": str(e)})
                count["refusés"] += 1
                continue
            sha = depot.sha256_file(path)
            if key in kept:
                if kept[key]["sha256"] == sha:
                    kept[key]["origines"].append(origin)
                    kept[key]["sources"].append(path)
                    count["doublons"] += 1
                else:
                    conflicts.append("%s %s %s : %s (%s…) et %s (%s…)" % (key + (kept[key]["origines"][0], kept[key]["sha256"][:12],
                                                                             origin, sha[:12])))
                continue
            kept[key] = {"sha256": sha, "taille": os.path.getsize(path), "origines": [origin], "sources": [path]}
            controls[key] = fields
            count["retenus"] += 1

        for rule, reason in sorted(excluded_rules.items()):
            print("EXCLU PAR RÈGLE  %s : %s" % (rule, reason))
        for e in excluded:
            print("exclu            %s %s (%s)" % (e["paquet"], e["version"], e["origine"]))
        for r in refused:
            print("REFUSÉ           %s (%s) : %s" % (r["fichier"], r["origine"], r["raison"]))
        if conflicts:
            for c in conflicts:
                print("CONFLIT          " + c)
            shutil.rmtree(out)
            print("REFUS : %d paquet(s) de même nom, version et architecture mais d'octets différents : rien n'est écrit"
                  % len(conflicts), file=sys.stderr)
            return 1
        published, republished = published_against(args.publie, args.suite, kept)
        if published:
            for c in published:
                print("DÉJÀ PUBLIÉ      " + c)
            shutil.rmtree(out)
            print("REFUS : %d paquet(s) déjà publiés sous le même nom, version et architecture avec d'autres octets : il faut"
                  " une nouvelle version (sources/revision-zcsng) ; rien n'est écrit" % len(published), file=sys.stderr)
            return 1
        for r in republished:
            print("déjà publié      %s %s %s, mêmes octets (%s)" % (r["paquet"], r["version"], r["architecture"], r["depot"]))

        below = below_zimbra(args.zimbra, kept) if args.zimbra else []
        for b in below:
            print("SOUS ZIMBRA      %s %s %s < Zimbra %s" % (b["paquet"], b["version"], b["architecture"], b["zimbra"]))
        if below:
            shutil.rmtree(out)
            # Two different remedies, depending on the package (we do not classify each here):
            #  - a third-party RECIPE package (packages/thirdparty/*): raise the recipe to Zimbra's
            #    iteration, no epoch (e.g. 1zimbra8.8b1), as openssl/aspell-ca do in their changelog;
            #  - an ARCHIVE package (built by zm-build, e.g. a zimbra-* of the 10.1.x release): Zimbra
            #    has moved on (a new 10.1.x), so the fix is to REBASE onto the up-to-date upstream, not
            #    to touch a recipe. This is deliberate ("we only ship what is up to date").
            # Emergency exit, to be logged: publish once WITHOUT --zimbra.
            print("REFUS : %d paquet(s) sous la version publiée par Zimbra pour le même nom ; rien n'est écrit.\n"
                  "  - paquet d'une recette tiers : monter la recette au niveau de Zimbra (sans epoch) ;\n"
                  "  - paquet de l'archive (zm-build) : rebaser sur l'amont à jour, pas une recette ;\n"
                  "  sortie d'urgence, à consigner : publier une fois SANS --zimbra."
                  % len(below), file=sys.stderr)
            return 1

        previous = None
        if args.precedente:
            previous, under = below_previous(args.precedente, args.suite, staging, kept)
            print("précédente       %s : %d paquet(s), %d comparé(s)"
                  % (os.path.basename(args.precedente), previous["paquets"], previous["compares"]))
            for name in previous["absents"]:
                print("absent           %s : dans la GA précédente, plus dans l'ensemble" % name)
            for b in under:
                print("SOUS PRÉCÉDENTE  %s %s %s < GA précédente %s" % (b["paquet"], b["version"], b["architecture"],
                                                                     b["precedente"]))
            if under:
                shutil.rmtree(out)
                print("REFUS : %d paquet(s) sous leur version de la GA précédente (%s) : apt ne les monterait pas, et"
                      " full-upgrade refuse l'archive ; rien n'est écrit. Un correctif repris de l'amont prend la date"
                      " de son import chez nous (docs/fabrication.md)." % (len(under), os.path.basename(args.precedente)),
                      file=sys.stderr)
                return 1

        for (name, version, arch), k in sorted(kept.items()):
            place(k["sources"][0], os.path.join(out, "%s_%s_%s.deb" % (name, version, arch)), k["sha256"])
        missing = unresolved(kept, controls)
        for m in missing:
            print("DÉPENDANCE       %s → %s : rien dans l'ensemble ne la satisfait" % (m["paquet"], m["depend"]))
        report = {"suite": args.suite, "date": now, "revision_zcsng": revision, "entrees": inputs, "par_origine": per_origin,
                  "dependances_non_satisfaites": missing,
                  "depots_publies": [os.path.abspath(r) for r in args.publie], "deja_publies_identiques": republished,
                  "ga_precedente": previous,
                  "retenus": len(kept), "refuses": refused, "exclus": excluded,
                  "regles_d_exclusion": excluded_rules, "debogage_garde": args.garder_dbg,
                  "paquets": [{"paquet": n, "version": v, "architecture": a, "sha256": k["sha256"], "taille": k["taille"],
                               "origines": k["origines"]} for (n, v, a), k in sorted(kept.items())]}
        with open(os.path.join(out, "assemblage.json"), "w", encoding="utf-8") as f:
            json.dump(report, f, indent=2, ensure_ascii=False)
            f.write("\n")
        with open(os.path.join(out, "sbom.json"), "w", encoding="utf-8") as f:
            json.dump(sbom(args.suite, kept, now), f, indent=2, ensure_ascii=False)
            f.write("\n")
    except depot.Refus as e:
        shutil.rmtree(out, ignore_errors=True)
        print("REFUS : %s" % e, file=sys.stderr)
        return 1
    finally:
        shutil.rmtree(staging, ignore_errors=True)

    print("\n%-56s %8s %8s %8s %8s %8s" % ("origine", "offerts", "retenus", "doublons", "refusés", "exclus"))
    for origin, c in per_origin.items():
        print("%-56s %8d %8d %8d %8d %8d" % (origin[:56], c["offerts"], c["retenus"], c["doublons"], c["refusés"], c["exclus"]))
    print("\n%s : %d paquet(s) prêts dans %s, %d refusé(s), %d exclu(s), %d dépendance(s) zimbra-* non satisfaite(s) ;"
          " assemblage.json, sbom.json" % (args.suite, len(kept), out, len(refused), len(excluded), len(missing)))
    if missing and args.exiger_dependances:
        return 1
    return 1 if refused and not args.tolerer_refus else 0


if __name__ == "__main__":
    sys.exit(main())
