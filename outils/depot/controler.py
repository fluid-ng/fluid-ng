#!/usr/bin/env python3
"""Check a published repository before it is served: what depot.py verifier checks, then what a publication
must hold.

    python3 -I outils/depot/controler.py <dépôt> --assemblage <sortie d'assembler.py>... --amont <miroir>
            [--cle-publique <fichier .asc>] [--valide-jours N] [--precedent <dépôt>]

<miroir> is a copy of our mirror of Zimbra's repositories (outils/miroir/apt.py): <miroir>/<dépôt>/dists/<suite>/
with its InRelease and binary indexes; nothing else of it is read.

C1  depot.py verifier: the signature of every index, each Release against its files, the pool against the
    indexes, SHA256SUMS.
C2  Valid-Until of each current Release, by the rule (docs/fabrication.md, 'Publishing'): absent while
    --valide-jours is 0; else present, ahead, and no further than N days after Date.
C3  The current index of each suite is its assembly, exactly: the same packages with the same SHA-256. And the
    assembly is a whole one: the full chain (--chaine), nothing refused, every dependency satisfied.
C4  Every package we built (chain, archive) carries this build's +zcsng<n> (sources/revision-zcsng); a package
    of paquets/ its own -zcsng<m>.
C5  No package published under a name and a version that upstream has: Zimbra's indexes are read once gpgv
    has checked their signature against the pinned key (outils/miroir/apt.py).
C6  Nothing that an assembly left out by rule (assembler.py's EXCLUDED, and its own --exclure) in an index or in the
    pool; and every assembly carries EXCLUDED.
C7  With --precedent, the repository of the publication before: under the same archive number (zimbra-core), no
    package of the repository (ours, the archive's, a third party) outside SERVICES changes or arrives
    (meme_archive.py); a new number allows everything.
C8  With --precedent too: no package under the same name, version and architecture as in the publication
    before with other bytes (meme_archive.same_version_other_bytes).
Reads, never writes. Exit code 0 only when every check passes. Standard library and gpgv.
"""

import argparse
import datetime
import email.utils
import importlib.util
import json
import os
import re
import shutil
import sys
import tempfile
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import depot  # noqa: E402
import assembler  # noqa: E402
import meme_archive  # noqa: E402


def mirror_module():
    """outils/miroir/apt.py, loaded from its path: python3-apt also installs a module named apt."""
    spec = importlib.util.spec_from_file_location("fluidng_miroir_apt", os.path.join(HERE, "..", "miroir", "apt.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def release_field(text, name):
    for line in text.splitlines():
        if line.startswith(name + ":"):
            return line.split(":", 1)[1].strip()
    return None


def upstream_versions(zapt, mirror, suite, work):
    """{(package, version): repository} of every binary index of <mirror>/*/dists/<suite>, signature checked,
    and the repositories read."""
    found, read = {}, []
    for name in sorted(os.listdir(mirror)):
        top = os.path.join(mirror, name, "dists", suite)
        if not os.path.isfile(os.path.join(top, "InRelease")):
            continue
        url = "file://" + urllib.request.pathname2url(os.path.abspath(top)) + "/"
        text = zapt.verify(open(os.path.join(top, "InRelease"), "rb").read(), work)
        hashes = zapt.release_hashes(text)
        comps = (release_field(text, "Components") or "").split()
        for comp in comps:
            rel = comp + "/binary-amd64/"
            if not any(k.startswith(rel + "Packages") for k in hashes):
                continue
            packages, _, _ = zapt.index(url + rel, rel, hashes, "Packages")
            for p in zapt.stanzas(packages):
                if p.get("Package") and p.get("Version"):
                    found[(p["Package"], p["Version"])] = name
        read.append(name)
    return found, read


def main():
    os.umask(0o022)
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("depot")
    ap.add_argument("--assemblage", action="append", required=True, help="sortie d'assembler.py, une par suite")
    ap.add_argument("--amont", required=True, help="copie de notre miroir des dépôts de Zimbra")
    ap.add_argument("--cle-publique", default=depot.PUBLIC_KEY)
    ap.add_argument("--valide-jours", type=int, default=0, help="le --valide-jours de la publication (0 : aucun)")
    ap.add_argument("--precedent", help="le dépôt de la publication d'avant (C7)")
    ap.add_argument("--installeur", default=os.path.join(HERE, "..", "..", "installeur", "fluid-ng-installer"),
                    help="l'installeur, d'où C7 lit SERVICES")
    ap.add_argument("--cle-amont", help=argparse.SUPPRESS)  # essays only: another key than Zimbra's
    args = ap.parse_args()
    repo = os.path.abspath(args.depot)
    zapt = mirror_module()
    if args.cle_amont:
        zapt.KEY = os.path.abspath(args.cle_amont)
        zapt.FINGERPRINT = depot.primary_fingerprint(depot.dearmor(open(zapt.KEY, "rb").read()))
    results = []

    def report(check, label, problems, detail=""):
        results.append(not problems)
        print("%-6s %s  %s%s" % ("OK" if not problems else "ÉCHEC", check, label, (" : " + detail) if detail else ""))
        for p in problems:
            print("         " + p)

    print("--- C1, depot.py verifier")
    code = depot.verify_repo(argparse.Namespace(depot=repo, cle_publique=args.cle_publique))
    report("C1", "dépôt relu par depot.py verifier", ["verifier : code %d" % code] if code else [])

    assemblies = {}
    for d in args.assemblage:
        r = json.load(open(os.path.join(d, "assemblage.json"), encoding="utf-8"))
        if r["suite"] in assemblies:
            sys.exit("REFUS : deux assemblages pour %s" % r["suite"])
        assemblies[r["suite"]] = r

    keyring = depot.Keyring(args.cle_publique)
    work = tempfile.mkdtemp(prefix="fluid-ng-controle.")
    try:
        now = datetime.datetime.now(datetime.timezone.utc)
        published, problems2, problems3 = {}, [], []
        for suite in sorted(depot.SUITES):
            top = os.path.join(repo, "dists", suite)
            if suite not in assemblies:
                if os.path.lexists(top):
                    problems3.append("%s : publiée, sans assemblage donné" % suite)
                continue
            index, _ = depot.current_index(repo, suite, keyring)
            if not index:
                problems3.append("%s : rien de publié" % suite)
                continue
            published[suite] = index
            text = keyring.verify(os.path.join(top, "InRelease")).decode()
            date = email.utils.parsedate_to_datetime(release_field(text, "Date"))
            until = release_field(text, "Valid-Until")
            if date > now + datetime.timedelta(minutes=5):
                problems2.append("%s : Date %s dans le futur" % (suite, date.isoformat()))
            if args.valide_jours == 0:
                if until:
                    problems2.append("%s : Valid-Until %s, alors que la règle est de n'en pas mettre" % (suite, until))
            elif not until:
                problems2.append("%s : pas de Valid-Until, %d jours attendus" % (suite, args.valide_jours))
            else:
                limit = email.utils.parsedate_to_datetime(until)
                if limit <= now:
                    problems2.append("%s : Valid-Until %s dépassé" % (suite, until))
                elif limit > date + datetime.timedelta(days=args.valide_jours, minutes=1):
                    problems2.append("%s : Valid-Until %s au-delà de %d jours" % (suite, until, args.valide_jours))
        report("C2", "Valid-Until selon la règle (%s)" % ("aucun" if args.valide_jours == 0 else
                                                          "%d jours" % args.valide_jours), problems2)

        problems4, ours, modules = [], 0, 0
        revision = assembler.our_revision()
        for suite, r in sorted(assemblies.items()):
            if suite not in published:
                continue
            index = published[suite]
            if not any(e.get("type") == "chaine" for e in r["entrees"]):
                problems3.append("%s : assemblage sans --chaine, pas une publication entière" % suite)
            for e in r["refuses"]:
                problems3.append("%s : refusé à l'assemblage, %s : %s" % (suite, e["fichier"], e["raison"]))
            for m in r["dependances_non_satisfaites"]:
                problems3.append("%s : dépendance non satisfaite, %s → %s" % (suite, m["paquet"], m["depend"]))
            assembled = {(p["paquet"], p["version"], p["architecture"]): p for p in r["paquets"]}
            for key in sorted(set(index) | set(assembled)):
                if key not in assembled:
                    problems3.append("%s : %s %s %s publié, absent de l'assemblage" % ((suite,) + key))
                elif key not in index:
                    problems3.append("%s : %s %s %s assemblé, pas publié" % ((suite,) + key))
                elif index[key][1] != assembled[key]["sha256"]:
                    problems3.append("%s : %s %s %s publié avec d'autres octets que ceux assemblés" % ((suite,) + key))
            if r.get("revision_zcsng") != revision:
                problems4.append("%s : assemblé avec +zcsng%s, sources/revision-zcsng dit %d"
                                 % (suite, r.get("revision_zcsng"), revision))
            for (name, version, arch), p in sorted(assembled.items()):
                if all(o.startswith("paquets:") for o in p["origines"]):
                    modules += 1
                    if not re.search(r"-(zcsng|fluidng)[0-9]+$", version):
                        problems4.append("%s : %s %s (paquets/) sans -zcsng<m> ni -fluidng<m>" % (suite, name, version))
                else:
                    ours += 1
                    if not version.endswith("+zcsng%d" % revision):
                        problems4.append("%s : %s %s sans +zcsng%d" % (suite, name, version, revision))
        report("C3", "index courant de chaque suite = son assemblage, entier", problems3,
               ", ".join("%s %d paquets" % (s, len(i)) for s, i in sorted(published.items())))
        report("C4", "révisions", problems4, "%d construits par nous en +zcsng%d, %d de paquets/ en -zcsng<m>"
               % (ours, revision, modules))

        problems5, details5 = [], []
        for suite, index in sorted(published.items()):
            upstream, read = upstream_versions(zapt, args.amont, suite, work)
            if not read:
                problems5.append("%s : aucun index de l'amont lu dans %s : le contrôle ne prouverait rien"
                                 % (suite, args.amont))
                continue
            names = {n for n, _ in upstream}
            same_name = 0
            for (name, version, arch) in sorted(index):
                if (name, version) in upstream:
                    problems5.append("%s : %s %s, nom et version de l'amont (%s)"
                                     % (suite, name, version, upstream[(name, version)]))
                same_name += name in names
            details5.append("%s : %d paquets de l'amont lus (%s), %d des nôtres portent un nom de l'amont"
                            % (suite, len(upstream), " ".join(read), same_name))
        report("C5", "aucun nom et version de l'amont", problems5, " ; ".join(details5))

        # The rules of each suite: assembler.py's EXCLUDED, and what its assembly left out on demand (--exclure).
        problems6, seen = [], []
        rules = {suite: set(assembler.EXCLUDED) | set(r["regles_d_exclusion"]) for suite, r in assemblies.items()}
        every_rule = set(assembler.EXCLUDED).union(*rules.values())
        for suite, index in sorted(published.items()):
            for (name, version, arch) in sorted(index):
                if name in rules.get(suite, set(assembler.EXCLUDED)):
                    problems6.append("%s : %s %s dans l'index" % (suite, name, version))
        for base, dirs, files in os.walk(os.path.join(repo, "pool")):
            dirs.sort()
            for f in sorted(files):
                if any(f.startswith(name + "_") for name in every_rule):
                    problems6.append("%s dans le pool" % os.path.relpath(os.path.join(base, f), repo))
        for suite, r in sorted(assemblies.items()):
            missing = sorted(set(assembler.EXCLUDED) - set(r["regles_d_exclusion"]))
            if missing:
                problems6.append("%s : assemblé sans la règle d'exclusion de %s" % (suite, ", ".join(missing)))
            seen += ["%s %s %s" % (suite, e["paquet"], e["version"]) for e in r["exclus"] if e["paquet"] in rules[suite]]
        report("C6", "exclus par règle (%s) : ni index ni pool" % (", ".join(sorted(every_rule)) or "aucune règle"), problems6,
               ("offerts et écartés à l'assemblage : " + ", ".join(seen)) if seen else "aucun offert à l'assemblage")

        if args.precedent:
            text = open(args.installeur, encoding="utf-8").read()
            m = re.search(r'^SERVICES="([^"]+)"$', text, re.M)
            if not m:
                raise ValueError("SERVICES introuvable dans %s" % args.installeur)
            services = m.group(1).replace("$MODULE_PREFIX", "fluid-ng").split()
            problems7, details7, olds = [], [], {}
            before = os.path.abspath(args.precedent)
            for suite, index in sorted(published.items()):
                old, _ = depot.current_index(before, suite, keyring)
                olds[suite] = old
                if not old:
                    problems7.append("%s : rien de publié dans %s" % (suite, before))
                    continue
                problems7 += ["%s : %s" % (suite, t) for t in meme_archive.problems(old, index, services)]
                details7.append("%s : archive %s, avant %s" % (suite, meme_archive.archive_number(index),
                                                              meme_archive.archive_number(old)))
            report("C7", "sous la même archive, seuls les services changent (%s)" % " ".join(services), problems7,
                   " ; ".join(details7))
            problems8, same = [], 0
            for suite, index in sorted(published.items()):
                old = olds[suite]
                problems8 += ["%s : %s" % (suite, t) for t in meme_archive.same_version_other_bytes(old, index)]
                same += len(set(old) & set(index))
            report("C8", "même version, mêmes octets que dans la publication d'avant", problems8,
                   "%d paquets communs" % same)
    except (depot.Refus, OSError, ValueError) as e:
        report("--", "contrôle interrompu", [str(e)])
    finally:
        keyring.close()
        shutil.rmtree(work, ignore_errors=True)
    bad = results.count(False)
    print("\n%d contrôle(s), %d en échec : %s" % (len(results), bad, "le dépôt peut être servi" if not bad else
                                                 "NE PAS SERVIR"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
