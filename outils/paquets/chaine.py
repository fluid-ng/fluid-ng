#!/usr/bin/env python3
"""Build the third-party packages of Zimbra/packages in build-order, offline, and compare each with upstream's.

    python3 outils/paquets/chaine.py --image zcsng-build:jammy-amd64 --suite jammy --recettes <dir> --travail <dir>
        [--amont https://repo.zimbra.com/apt/1010/] [--depuis thirdparty/openssl] [--nombre 10] [--continuer]
        [--references <répertoire>...] [--info-seulement]

<recettes> holds packages/ and zimbra-package-stub/. <travail> receives sources/ (checked tarballs), depot/ (what
the chain built, indexed, used as build dependencies of the next recipes), sorties/<recette>/ (logs, artefacts)
and chaine.jsonl (one line per recipe). Every build runs in a container without network
(outils/paquets/construire-tiers.sh); only the source fetch and the comparison talk to <amont>, which should be
our own mirror (file:///srv/zcs-ng/miroir/apt/1010/). A source pinned in outils/miroir/fichiers.json (second
sources, or a main source our patches changed) comes from --fichiers, our mirror of isolated files, instead; one
already in sources/ must match its pin, or the recipe is not built.
Each line of chaine.jsonl also says what the build read from <recettes>, as git names it (recipe_state): the tree
of packages/<recette>, the blob of every other makefile it includes, and whether the recipe was committed.
It also lists the links that the recipe's packages load through their RUNPATH but do not declare
(liens_non_declares, and liens_exceptes for the known ones; outils/dependances/liens.py, with depot/pool as
producers), the links to a library that only an older producer shipped (liens_orphelins, a soname change), and the
declared links whose Depends accepts a version of the producer that lacks the library or a symbol version they need
(bornes_insuffisantes; the versions known are those of depot/pool and of --references, older packages such as our
mirror of Zimbra's pool): a record only, the recipe does not fail on it.
--info-seulement builds nothing: it writes <travail>/info.jsonl, the same for every recipe of the current tree,
with zname and pvers, which assembler.py compares with the lines it keeps.
Before building anything, except with --seulement or --info-seulement, dependances.py checks every zimbra-* Depends
of the whole build-order against the versions the recipes build (<travail>/dependances.json); if one is not met, or
a recipe cannot be read, nothing is built and the exit code is 1.
"""

import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PINNED = os.path.join(HERE, "..", "miroir", "fichiers.json")
sys.path.insert(0, os.path.join(HERE, "..", "miroir"))
import fichiers  # noqa: E402
sys.path.insert(0, os.path.join(HERE, "..", "dependances"))
import liens  # noqa: E402
sys.path.insert(0, HERE)  # dependances.py, imported in main()


def pinned_entries(name):
    return [e for e in json.load(open(PINNED, encoding="utf-8"))["fichiers"]
            if os.path.basename(e["chemin"]) == name and e.get("sha256")]


def pinned_source(name, dest, mirror):
    """A source of a recipe listed, with its SHA-256, in outils/miroir/fichiers.json: taken from our mirror of
    isolated files when given, else from upstream (its URL, or the git archive of its commit). One already in
    <travail>/sources must match the pin too. Returns a message (None if already there), or raises."""
    entries = pinned_entries(name)
    if len(entries) != 1:
        raise ValueError("%s : %d entrée(s) épinglée(s) dans fichiers.json" % (name, len(entries)))
    e = entries[0]
    if os.path.exists(dest):
        got = fichiers.sha256_file(dest)
        if got != e["sha256"]:
            raise ValueError("%s déjà dans les sources : sha256 %s, épinglé %s" % (name, got, e["sha256"]))
        return None
    if mirror:
        part, got = fichiers.get("file://" + os.path.join(os.path.abspath(mirror), e["chemin"]), dest)
    else:
        part, got = fichiers.fetch(e, dest)
    if got != e["sha256"]:
        os.unlink(part)
        raise ValueError("%s : sha256 %s, épinglé %s" % (name, got, e["sha256"]))
    os.replace(part, dest)
    return "%s  %s (épinglé)" % (got, name)


def order(recettes):
    """The recipes of build-order, in order. A line ending with ":" (" RHEL6 only:") opens a platform section that is
    not ours: the indented lines under it are skipped, and the next unindented line is for every platform again.
    Until 2026-11-08 the first such header ended the list, and the 93 recipes after the two RHEL6 lines were never
    built. An indented line outside a section is refused rather than guessed."""
    out = []
    section = False
    for raw in open(os.path.join(recettes, "packages", "build-order")):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.endswith(":"):
            section = True
            continue
        if raw[:1].isspace():
            if not section:
                raise SystemExit("build-order : ligne indentée hors d'une section : %r" % line)
            continue
        section = False
        out.append(line)
    if len(out) != len(set(out)):
        raise SystemExit("build-order : recette en double")
    return out


def git(repo, *args):
    """git's answer, stripped, or None when it fails (no repository, unknown object)."""
    r = subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


# The recipe's directory in the build container (dans-conteneur.sh copies <recettes> to /tmp/w).
CONTAINER_RECETTES = "/tmp/w/"


def recipe_state(recettes, recette, makefiles):
    """What a build of <recette> reads from <recettes>, as git names it, for assembler.py to compare with the final
    tree: the tree of packages/<recette> at HEAD and whether that directory is committed (propre); the blob of the
    content of every other makefile the recipe includes (make's MAKEFILE_LIST, given by the info step), by its
    path in <recettes>. A makefile outside <recettes> is listed apart. None where git cannot tell."""
    packages = os.path.join(recettes, "packages")
    state = {"arbre_recettes": git(packages, "rev-parse", "HEAD^{tree}"),
             "arbre": git(packages, "rev-parse", "HEAD:" + recette),
             "propre": git(packages, "status", "--porcelain", "--", recette) == "",
             "partages": {}, "hors_recettes": []}
    here = CONTAINER_RECETTES + "packages/" + recette
    for entry in makefiles.split():
        path = os.path.normpath(os.path.join(here, entry))
        if path == here or path.startswith(here + "/") or path.startswith("/w/outils/"):
            continue  # in the recipe's tree, or ours (imprimer.mk)
        if not path.startswith(CONTAINER_RECETTES):
            state["hors_recettes"].append(path)
            continue
        rel = path[len(CONTAINER_RECETTES):]  # packages/package.def, zimbra-package-stub/...
        state["partages"][rel] = git(recettes, "hash-object", "--no-filters", "--", rel)
    return state


def step(args, mode, recette, sortie):
    cmd = [os.path.join(HERE, "construire-tiers.sh"), args.image, args.recettes, args.sources, args.depot, sortie,
           mode, recette]
    return subprocess.run(cmd, capture_output=True, text=True)


def in_container(args, script, *extra, writable_depot=False):
    moteur = os.environ.get("MOTEUR", "podman")
    cmd = [moteur, "run", "--rm"] + (["--arch", "amd64"] if moteur == "container" else []) + (
        ["--userns=keep-id:uid=2000,gid=2000"] if moteur == "podman" else []) + [
        "--network", "none",
        "--mount", "type=bind,source=%s,target=/w/depot%s" % (args.depot, "" if writable_depot else ",readonly"),
        "--mount", "type=bind,source=%s,target=/w/outils,readonly" % HERE,
        "--mount", "type=bind,source=%s,target=/w/travail,readonly" % args.travail,
        args.compare_image or args.image] + list(script) + list(extra)
    return subprocess.run(cmd, capture_output=True, text=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--image", required=True)
    ap.add_argument("--compare-image", help="image qui a python3, pour comparer (défaut : --image)")
    ap.add_argument("--suite", required=True)
    ap.add_argument("--recettes", required=True)
    ap.add_argument("--travail", required=True)
    ap.add_argument("--amont", default="https://repo.zimbra.com/apt/1010/")
    ap.add_argument("--fichiers", help="notre miroir des fichiers isolés (outils/miroir/fichiers.py)")
    ap.add_argument("--references", nargs="+", default=[], metavar="RÉPERTOIRE",
                    help="anciens paquets des producteurs, pour la borne de version (outils/dependances/liens.py)")
    ap.add_argument("--depuis")
    ap.add_argument("--nombre", type=int)
    ap.add_argument("--seulement", help="recettes séparées par des virgules ; sans le contrôle des dépendances")
    ap.add_argument("--continuer", action="store_true", help="ne pas s'arrêter au premier échec")
    ap.add_argument("--info-seulement", action="store_true",
                    help="ne rien construire : info.jsonl, ce que chaque recette de l'arbre courant lit et annonce")
    args = ap.parse_args()
    args.recettes = os.path.abspath(args.recettes)
    args.travail = os.path.abspath(args.travail)
    args.sources = os.path.join(args.travail, "sources")
    args.depot = os.path.join(args.travail, "depot")
    for d in (args.sources, os.path.join(args.depot, "pool"), os.path.join(args.travail, "sorties"),
              os.path.join(args.travail, "amont")):
        os.makedirs(d, exist_ok=True)
    todo = order(args.recettes)
    if args.seulement:
        todo = [r for r in todo if r in args.seulement.split(",")]
    if args.depuis:
        todo = todo[todo.index(args.depuis):]
    if args.nombre:
        todo = todo[:args.nombre]
    if args.info_seulement:
        return info_only(args, todo)
    # Before any build, over the whole build-order (--depuis and --nombre too): every zimbra-* Depends of the
    # recipes met by a recipe at its version (dependances.py), or nothing is built. Not with --seulement, which
    # rebuilds a few recipes of a tree already checked.
    if not args.seulement:
        import dependances  # here, not above: dependances imports chaine for order()
        rapport = os.path.join(args.travail, "dependances.json")
        if dependances.report(args.image, args.recettes, order(args.recettes), rapport):
            print("dépendances zimbra-* des recettes non satisfaites, ou recette illisible : rien n'est construit "
                  "(%s)" % rapport, flush=True)
            return 1
    journal = open(os.path.join(args.travail, "chaine.jsonl"), "a")
    failures = 0
    for recette in todo:
        t0 = time.time()
        res = {"recette": recette, "suite": args.suite}
        sortie = os.path.join(args.travail, "sorties", recette.replace("/", "_"))
        shutil.rmtree(sortie, ignore_errors=True)
        os.makedirs(sortie)
        info = step(args, "info", recette, sortie)
        fields = dict(l.split("=", 1) for l in info.stdout.splitlines() if "=" in l)
        res.update({k: fields.get(k, "") for k in ("zname", "pvers")})
        res.update(recipe_state(args.recettes, recette, fields.get("makefiles", "")))
        # The main source: pinned in fichiers.json when our recipe changed it (Zimbra's orig is then what the
        # recipe assembles, not what it downloads), else upstream's orig from the signed source index.
        bad = []
        src = os.path.basename(fields.get("psrc_file", ""))
        if src and pinned_entries(src):
            try:
                got = pinned_source(src, os.path.join(args.sources, src), args.fichiers)
                if got:
                    res["source"] = got
            except Exception as exc:
                res["source"] = "ÉCHEC " + str(exc)[:200]
                bad.append(res["source"])
        elif src and not os.path.exists(os.path.join(args.sources, src)):
            # Zimbra's noble index lacks 21 origs its jammy index has (apr, apr-util, httpd…); an orig is the
            # upstream tarball, the same bytes in every suite (none differs where both have it). Each index is
            # checked the same way: InRelease signed by the pinned key, then Sources, then the file.
            for suite in [args.suite] + [s for s in ("jammy", "noble") if s != args.suite]:
                got = subprocess.run([sys.executable, "-I", os.path.join(HERE, "source.py"), args.amont, suite,
                                      fields["zname"], fields["pvers"], os.path.join(args.sources, src)],
                                     capture_output=True, text=True)
                res["source"] = (got.stdout.strip() or got.stderr.strip())[:200]
                if got.returncode == 0:
                    if suite != args.suite:
                        res["source"] += " [index %s]" % suite
                    break
        for extra in fields.get("psrc_extra", "").split():
            try:
                got = pinned_source(os.path.basename(extra), os.path.join(args.sources, os.path.basename(extra)),
                                    args.fichiers)
                if got:
                    res.setdefault("sources_extra", []).append(got)
            except Exception as exc:
                bad.append("ÉCHEC " + str(exc)[:200])
                res.setdefault("sources_extra", []).append(bad[-1])
        if bad:  # a source that does not match its pin is never built from
            failures += 1
            res.update(code=2, fin_journal=bad, duree_s=round(time.time() - t0))
            journal.write(json.dumps(res, ensure_ascii=False) + "\n")
            journal.flush()
            print("%-45s ÉCHEC %4ds  sources : %s" % (recette, res["duree_s"], " | ".join(bad)[:150]), flush=True)
            if not args.continuer:
                break
            continue
        build = step(args, "build", recette, sortie)
        open(os.path.join(sortie, "etape.log"), "w").write(build.stdout + build.stderr)
        res["code"] = build.returncode
        debs = sorted(glob.glob(os.path.join(sortie, "*.deb")))
        if build.returncode == 0 and debs:
            pool = os.path.join(args.depot, "pool", fields.get("zname") or recette.split("/")[-1])
            os.makedirs(pool, exist_ok=True)
            for d in debs:
                shutil.copy(d, pool)
            idx = in_container(args, ["bash", "/w/outils/indexer.sh"], writable_depot=True)
            res["depot"] = idx.stdout.strip()
            res["paquets"] = []
            for d in debs:
                name, version, arch = os.path.basename(d).split("_")[:3]
                # Upstream's package has the same version, without our suffix (docs/fabrication.md).
                version = re.sub(r"\+zcsng[0-9]+$", "", version)
                theirs = os.path.join(args.travail, "amont", "_".join((name, version, arch)))
                if not os.path.exists(theirs):
                    subprocess.run([sys.executable, "-I", os.path.join(HERE, "source.py"), "--deb", args.amont,
                                    args.suite, name, version, theirs], capture_output=True, text=True)
                entry = {"deb": os.path.basename(d)}
                if os.path.exists(theirs):
                    rel = os.path.relpath
                    cmp = in_container(args, ["python3", "/w/outils/comparer.py"],
                                       "/w/travail/" + rel(d, args.travail), "/w/travail/" + rel(theirs, args.travail))
                    entry["ecarts"] = cmp.stdout.strip().splitlines()[-1] if cmp.stdout.strip() else cmp.stderr[-200:]
                    entry["identique_amont"] = cmp.returncode == 0
                else:
                    entry["ecarts"] = "pas de paquet amont de même version"
                res["paquets"].append(entry)
            # The links the recipe's packages load but do not declare, and the version bounds that do not hold
            # (outils/dependances/liens.py), with the chain's depot as producers: a record only, the recipe does
            # not fail on it.
            try:
                got = liens.check(debs, [os.path.join(args.depot, "pool")],
                                  os.path.join(args.travail, "liens-cache.json"), args.references)
                res["liens_non_declares"] = got["liens_non_declares"]
                for key in ("liens_exceptes", "liens_orphelins", "bornes_insuffisantes"):
                    if got[key]:
                        res[key] = got[key]
            except Exception as exc:  # the record must never stop the chain
                res["liens_erreur"] = str(exc)[:200]
        else:
            failures += 1
            res["fin_journal"] = (build.stdout + build.stderr).strip().splitlines()[-6:]
        res["duree_s"] = round(time.time() - t0)
        journal.write(json.dumps(res, ensure_ascii=False) + "\n")
        journal.flush()
        same = sum(1 for p in res.get("paquets", []) if p.get("identique_amont"))
        links = ""
        if res.get("liens_non_declares"):
            links = ", %d lien(s) non déclaré(s)" % len(res["liens_non_declares"])
        elif "liens_erreur" in res:
            links = ", liens non relevés"
        if res.get("liens_orphelins"):
            links += ", %d lien(s) orphelin(s)" % len(res["liens_orphelins"])
        if res.get("bornes_insuffisantes"):
            links += ", %d borne(s) insuffisante(s)" % len(res["bornes_insuffisantes"])
        print("%-45s %s %4ds  %d paquet(s), %d identiques à l'amont%s%s" % (
            recette, "OK   " if res["code"] == 0 else "ÉCHEC", res["duree_s"], len(res.get("paquets", [])), same,
            links, "" if res["code"] == 0 else " ; " + " | ".join(res["fin_journal"][-2:])[:150]), flush=True)
        if res["code"] and not args.continuer:
            break
    return 1 if failures else 0


def info_only(args, todo):
    """info.jsonl: zname, pvers and recipe_state of every recipe of todo, on the current tree; nothing built."""
    out = os.path.join(args.travail, "info.jsonl")
    scratch = tempfile.mkdtemp(prefix=".info.", dir=args.travail)
    failures = 0
    try:
        with open(out + ".tmp", "w", encoding="utf-8") as f:
            for recette in todo:
                info = step(args, "info", recette, scratch)
                fields = dict(l.split("=", 1) for l in info.stdout.splitlines() if "=" in l)
                line = {"recette": recette, "suite": args.suite, "code": info.returncode,
                        "zname": fields.get("zname", ""), "pvers": fields.get("pvers", "")}
                line.update(recipe_state(args.recettes, recette, fields.get("makefiles", "")))
                if info.returncode or not line["zname"]:
                    failures += 1
                    line["fin_journal"] = (info.stdout + info.stderr).strip().splitlines()[-4:]
                f.write(json.dumps(line, ensure_ascii=False) + "\n")
                print("%-45s %s %s %s" % (recette, "OK   " if not info.returncode and line["zname"] else "ÉCHEC",
                                          line["zname"], line["pvers"]), flush=True)
        os.replace(out + ".tmp", out)
    finally:
        shutil.rmtree(scratch, ignore_errors=True)
    print("%s : %d recettes, %d en échec" % (out, len(todo), failures))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
