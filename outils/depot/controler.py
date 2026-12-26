#!/usr/bin/env python3
"""Check a published repository before it is served: what depot.py verifier checks, then what a publication
must hold.

    python3 -I outils/depot/controler.py <repository> --assemblage <assembler.py output>... --amont <mirror>
            [--cle-publique <.asc file>] [--valide-jours N] [--precedent <repository>]

<mirror> is a copy of our mirror of Zimbra's repositories (outils/miroir/apt.py): <mirror>/<repository>/dists/<suite>/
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
C7  With --precedent, the repository of the previous publication: under the same archive number (zimbra-core), no
    package of the repository (ours, the archive's, a third party) outside SERVICES (and SERVICES_SCRIPT, the installer's)
    changes or arrives (meme_archive.py); a new number allows everything.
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
    ap.add_argument("--assemblage", action="append", required=True, help="assembler.py output, one per suite")
    ap.add_argument("--amont", required=True, help="copy of our mirror of Zimbra's repositories")
    ap.add_argument("--cle-publique", default=depot.PUBLIC_KEY)
    ap.add_argument("--valide-jours", type=int, default=0, help="the --valide-jours of the publication (0: none)")
    ap.add_argument("--precedent", help="the repository of the previous publication (C7)")
    ap.add_argument("--installeur", default=os.path.join(HERE, "..", "..", "installeur", "fluid-ng-installer"),
                    help="the installer, where C7 reads SERVICES")
    ap.add_argument("--cle-amont", help=argparse.SUPPRESS)  # tests only: another key than Zimbra's
    args = ap.parse_args()
    repo = os.path.abspath(args.depot)
    zapt = mirror_module()
    if args.cle_amont:
        zapt.KEY = os.path.abspath(args.cle_amont)
        zapt.FINGERPRINT = depot.primary_fingerprint(depot.dearmor(open(zapt.KEY, "rb").read()))
    results = []

    def report(check, label, problems, detail=""):
        results.append(not problems)
        print("%-6s %s  %s%s" % ("OK" if not problems else "FAIL", check, label, (" : " + detail) if detail else ""))
        for p in problems:
            print("         " + p)

    print("--- C1, depot.py verifier")
    code = depot.verify_repo(argparse.Namespace(depot=repo, cle_publique=args.cle_publique))
    report("C1", "repository read again by depot.py verifier", ["verifier : code %d" % code] if code else [])

    assemblies = {}
    for d in args.assemblage:
        r = json.load(open(os.path.join(d, "assemblage.json"), encoding="utf-8"))
        if r["suite"] in assemblies:
            sys.exit("REFUSED : two assemblies for %s" % r["suite"])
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
                    problems3.append("%s : published, with no assembly given" % suite)
                continue
            index, _ = depot.current_index(repo, suite, keyring)
            if not index:
                problems3.append("%s : nothing published" % suite)
                continue
            published[suite] = index
            text = keyring.verify(os.path.join(top, "InRelease")).decode()
            date = email.utils.parsedate_to_datetime(release_field(text, "Date"))
            until = release_field(text, "Valid-Until")
            if date > now + datetime.timedelta(minutes=5):
                problems2.append("%s : Date %s in the future" % (suite, date.isoformat()))
            if args.valide_jours == 0:
                if until:
                    problems2.append("%s : Valid-Until %s, while the rule is to set none" % (suite, until))
            elif not until:
                problems2.append("%s : no Valid-Until, %d days expected" % (suite, args.valide_jours))
            else:
                limit = email.utils.parsedate_to_datetime(until)
                if limit <= now:
                    problems2.append("%s : Valid-Until %s passed" % (suite, until))
                elif limit > date + datetime.timedelta(days=args.valide_jours, minutes=1):
                    problems2.append("%s : Valid-Until %s beyond %d days" % (suite, until, args.valide_jours))
        report("C2", "Valid-Until by the rule (%s)" % ("none" if args.valide_jours == 0 else
                                                       "%d days" % args.valide_jours), problems2)

        problems4, ours, modules, kept_old, older_listed = [], 0, 0, 0, 0
        revision = assembler.our_revision()
        # The previous publication's index, read first: a package already published with the very same bytes keeps its place (C3 : an older
        # version stays in the index of a suite that only grows ; C4 : the +zcsng<m> of an earlier build, m < n, GA 152).
        olds_pre = {}
        if args.precedent:
            for suite in published:
                olds_pre[suite], _ = depot.current_index(os.path.abspath(args.precedent), suite, keyring)
        for suite, r in sorted(assemblies.items()):
            if suite not in published:
                continue
            index = published[suite]
            if not any(e.get("type") == "chaine" for e in r["entrees"]):
                problems3.append("%s : assembly without --chaine, not a whole publication" % suite)
            for e in r["refuses"]:
                problems3.append("%s : refused at assembly, %s : %s" % (suite, e["fichier"], e["raison"]))
            for m in r["dependances_non_satisfaites"]:
                problems3.append("%s : unsatisfied dependency, %s → %s" % (suite, m["paquet"], m["depend"]))
            assembled = {(p["paquet"], p["version"], p["architecture"]): p for p in r["paquets"]}
            for key in sorted(set(index) | set(assembled)):
                if key not in assembled:
                    before_same = olds_pre.get(suite, {}).get(key)
                    if before_same is not None and before_same[1] == index[key][1] and any(
                            n == key[0] and a == key[2] for (n, _v, a) in assembled):
                        older_listed += 1   # an older version of a package the assembly replaces, published before, same bytes
                        continue
                    problems3.append("%s : %s %s %s published, absent from the assembly" % ((suite,) + key))
                elif key not in index:
                    problems3.append("%s : %s %s %s assembled, not published" % ((suite,) + key))
                elif index[key][1] != assembled[key]["sha256"]:
                    problems3.append("%s : %s %s %s published with other bytes than the assembled ones" % ((suite,) + key))
            if r.get("revision_zcsng") != revision:
                problems4.append("%s : assembled with +zcsng%s, sources/revision-zcsng says %d"
                                 % (suite, r.get("revision_zcsng"), revision))
            for (name, version, arch), p in sorted(assembled.items()):
                if all(o.startswith("paquets:") for o in p["origines"]):
                    modules += 1
                    if not re.search(r"-(zcsng|fluidng)[0-9]+$", version):
                        problems4.append("%s : %s %s (paquets/) without -zcsng<m> or -fluidng<m>" % (suite, name, version))
                else:
                    ours += 1
                    if not version.endswith("+zcsng%d" % revision):
                        older = re.search(r"\+zcsng([0-9]+)$", version)
                        before_same = olds_pre.get(suite, {}).get((name, version, arch))
                        if older and int(older.group(1)) < revision and before_same is not None and before_same[1] == p["sha256"]:
                            kept_old += 1   # assembler.py's narrow exception: same name, version, architecture and bytes already published
                            continue
                        problems4.append("%s : %s %s without +zcsng%d" % (suite, name, version, revision))
        report("C3", "current index of each suite = its assembly, whole", problems3,
               ", ".join("%s %d packages" % (s, len(i)) for s, i in sorted(published.items()))
               + ("; %d older versions of replaced packages, already published, same bytes" % older_listed if older_listed else ""))
        report("C4", "revisions", problems4, "%d built by us in +zcsng%d (%d of them keep the +zcsng<m> of an earlier build: same bytes already "
               "published), %d of paquets/ in -zcsng<m>" % (ours, revision, kept_old, modules))

        problems5, details5 = [], []
        for suite, index in sorted(published.items()):
            upstream, read = upstream_versions(zapt, args.amont, suite, work)
            if not read:
                problems5.append("%s : no upstream index read in %s: the check would prove nothing"
                                 % (suite, args.amont))
                continue
            names = {n for n, _ in upstream}
            same_name = 0
            for (name, version, arch) in sorted(index):
                if (name, version) in upstream:
                    problems5.append("%s : %s %s, name and version of upstream (%s)"
                                     % (suite, name, version, upstream[(name, version)]))
                same_name += name in names
            details5.append("%s : %d upstream packages read (%s), %d of ours carry an upstream name"
                            % (suite, len(upstream), " ".join(read), same_name))
        report("C5", "no upstream name and version", problems5, " ; ".join(details5))

        # The rules of each suite: assembler.py's EXCLUDED, and what its assembly left out on demand (--exclure).
        problems6, seen = [], []
        rules = {suite: set(assembler.EXCLUDED) | set(r["regles_d_exclusion"]) for suite, r in assemblies.items()}
        every_rule = set(assembler.EXCLUDED).union(*rules.values())
        for suite, index in sorted(published.items()):
            for (name, version, arch) in sorted(index):
                if name in rules.get(suite, set(assembler.EXCLUDED)):
                    problems6.append("%s : %s %s in the index" % (suite, name, version))
        for base, dirs, files in os.walk(os.path.join(repo, "pool")):
            dirs.sort()
            for f in sorted(files):
                if any(f.startswith(name + "_") for name in every_rule):
                    problems6.append("%s in the pool" % os.path.relpath(os.path.join(base, f), repo))
        for suite, r in sorted(assemblies.items()):
            missing = sorted(set(assembler.EXCLUDED) - set(r["regles_d_exclusion"]))
            if missing:
                problems6.append("%s : assembled without the exclusion rule for %s" % (suite, ", ".join(missing)))
            seen += ["%s %s %s" % (suite, e["paquet"], e["version"]) for e in r["exclus"] if e["paquet"] in rules[suite]]
        report("C6", "excluded by rule (%s) : neither index nor pool" % (", ".join(sorted(every_rule)) or "no rule"), problems6,
               ("offered and set aside at assembly : " + ", ".join(seen)) if seen else "none offered at assembly")

        if args.precedent:
            text = open(args.installeur, encoding="utf-8").read()
            m = re.search(r'^SERVICES="([^"]+)"$', text, re.M)
            if not m:
                raise ValueError("SERVICES not found in %s" % args.installeur)
            services = m.group(1).replace("$MODULE_PREFIX", "fluid-ng").split()
            # The packages of ours with no service of their own that ride the services route (the installer's SERVICES_SCRIPT, sv_vide):
            # allowed to change like the services.
            m2 = re.search(r'^SERVICES_SCRIPT="([^"]*)"$', text, re.M)
            if m2:
                services += m2.group(1).replace("$MODULE_PREFIX", "fluid-ng").split()
            problems7, details7, olds = [], [], {}
            before = os.path.abspath(args.precedent)
            for suite, index in sorted(published.items()):
                old, _ = depot.current_index(before, suite, keyring)
                olds[suite] = old
                if not old:
                    problems7.append("%s : nothing published in %s" % (suite, before))
                    continue
                problems7 += ["%s : %s" % (suite, t) for t in meme_archive.problems(old, index, services)]
                details7.append("%s : archive %s, before %s" % (suite, meme_archive.archive_number(index),
                                                               meme_archive.archive_number(old)))
            report("C7", "under the same archive, only the services change (%s)" % " ".join(services), problems7,
                   " ; ".join(details7))
            problems8, same = [], 0
            for suite, index in sorted(published.items()):
                old = olds[suite]
                problems8 += ["%s : %s" % (suite, t) for t in meme_archive.same_version_other_bytes(old, index)]
                same += len(set(old) & set(index))
            report("C8", "same version, same bytes as in the previous publication", problems8,
                   "%d common packages" % same)
    except (depot.Refus, OSError, ValueError) as e:
        report("--", "check interrupted", [str(e)])
    finally:
        keyring.close()
        shutil.rmtree(work, ignore_errors=True)
    bad = results.count(False)
    print("\n%d check(s), %d failed : %s" % (len(results), bad, "the repository can be served" if not bad else
                                             "DO NOT SERVE"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
