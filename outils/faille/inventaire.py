#!/usr/bin/env python3
"""Inventory of the third-party packages of fluid-ng: a CycloneDX SBOM, and the known vulnerabilities of each
component, from OSV (and NVD for what OSV does not know), and from CPANSA for the Perl modules.

    python3 -I outils/faille/inventaire.py --paquets <Zimbra/packages checkout> [--cache <dir>]
        [--sbom sbom.json] [--json inventaire.json] [--rapport inventaire.md] [--nvd] [--hors-ligne]
        [--cpansa cpan-security-advisory.json]

Read-only. It reads versions.def, perl-versions.def and thirdparty/*/Makefile of our series of Zimbra/packages,
and outils/faille/composants.json (exposure and how to find each component). It sends public data only (names,
versions, commits of public tags) to public services:
  - git ls-remote on the upstream repositories, to know the commit of the tag we build, and the later releases;
  - api.osv.dev, querybatch then one GET per vulnerability;
  - with --nvd, services.nvd.nist.gov for the components OSV says nothing about (one request every 6.5 s,
    the public rate limit).
Everything fetched is kept in --cache, so that a second run, or --hors-ligne, asks nothing.

--cpansa is the cpan-security-advisory.json of a release of the CPAN Security Group's database
(github.com/briandfoy/cpan-security-advisory), checked against its signature beforehand: a local file, read as
data, whose commit and sha256 go into the JSON report so that the inventory can be replayed. A Perl module that
CPANSA does not list has no advisory there, and counts as evaluated.

The "fixed" version is an estimate: from the ranges of the record when it gives versions (curl, Bitnami,
GitHub advisories, NVD), otherwise the first later release that is not in the record's list of affected tags.
It says nothing of the release date: the 8-day rule is checked by hand.
"""

import argparse
import concurrent.futures
import datetime
import hashlib
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
OSV = "https://api.osv.dev/v1"
NVD = "https://services.nvd.nist.gov/rest/json/cves/2.0"
AGENT = "fluid-ng-inventaire/1"
ORDER = ["entree", "sortie", "local", "construction", "donnees"]
GRAVE = 7.0


# --- Make variables -------------------------------------------------------------------------------------------

ASSIGN = re.compile(r"^([A-Za-z0-9_.-]+)\s*:?=\s*(.*?)\s*$")
REF = re.compile(r"\$\(([A-Za-z0-9_.-]+)\)")


def read_defs(path):
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.lstrip().startswith("#"):
                continue
            m = ASSIGN.match(line.rstrip("\n"))
            if m:
                out[m.group(1)] = m.group(2)
    return out


def expand(value, env, depth=0):
    if depth > 10:
        return value
    return REF.sub(lambda m: expand(env.get(m.group(1), ""), env, depth + 1) if m.group(1) in env else m.group(0),
                   value)


def logical_lines(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read().replace("\\\n", " ")
    return text.splitlines()


def read_recipe(path, defs):
    """Simple assignments of a recipe Makefile, expanded, and the zimbra-* packages its build installs."""
    local = {}
    deps = set()
    for line in logical_lines(path):
        m = ASSIGN.match(line)
        if m and not line.startswith(("\t", " ")) and "$(shell" not in line:
            local[m.group(1)] = m.group(2)
        if "PKG_EXTRACT" in line:
            deps.update(re.findall(r"\b(zimbra-[a-z0-9-]*[a-z0-9])", line))
    env = dict(defs)
    env.update(local)
    return {k: expand(v, env) for k, v in local.items()}, deps


# --- Versions --------------------------------------------------------------------------------------------------

PRERELEASE = re.compile(r"(alpha|beta|rc|pre|dev|test|snap)", re.I)


def vkey(v):
    parts = re.split(r"[._+-]", v)
    return [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in parts]


def vlt(a, b):
    return vkey(a) < vkey(b)


def tag_regex(template):
    rx = re.escape(template)
    rx = rx.replace(re.escape("{v_}"), r"(?P<u>[0-9][0-9_]*[0-9a-z]?)")
    rx = rx.replace(re.escape("{v-}"), r"(?P<d>[0-9][0-9-]*[0-9a-z]?)")
    rx = rx.replace(re.escape("{v}"), r"(?P<v>[0-9][0-9.]*[0-9a-z]?)")
    return re.compile("^" + rx + "$")


def tag_version(rx, tag):
    m = rx.match(tag)
    if not m:
        return None
    g = m.groupdict()
    if g.get("v"):
        return g["v"]
    if g.get("u"):
        return g["u"].replace("_", ".")
    if g.get("d"):
        return g["d"].replace("-", ".")
    return None


def tag_for(template, version):
    return (template.replace("{v_}", version.replace(".", "_"))
            .replace("{v-}", version.replace(".", "-")).replace("{v}", version))


# --- Network, with a cache -------------------------------------------------------------------------------------

class Net:
    def __init__(self, cache, offline, log):
        self.cache = cache
        self.offline = offline
        self.log = log
        self.last_nvd = 0.0
        os.makedirs(cache, exist_ok=True)

    def _path(self, kind, key):
        safe = re.sub(r"[^A-Za-z0-9._-]", "_", key)[:180]
        d = os.path.join(self.cache, kind)
        os.makedirs(d, exist_ok=True)
        return os.path.join(d, safe + ".json")

    def cached(self, kind, key, fetch):
        p = self._path(kind, key)
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f:
                return json.load(f)
        if self.offline:
            return None
        value = fetch()
        if value is not None:
            tmp = p + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(value, f)
            os.replace(tmp, p)
        return value

    def store(self, kind, key, value):
        p = self._path(kind, key)
        with open(p + ".tmp", "w", encoding="utf-8") as f:
            json.dump(value, f)
        os.replace(p + ".tmp", p)

    def http_json(self, url, body=None, tries=3):
        data = json.dumps(body).encode() if body is not None else None
        headers = {"User-Agent": AGENT}
        if data is not None:
            headers["Content-Type"] = "application/json"
        for i in range(tries):
            try:
                req = urllib.request.Request(url, data=data, headers=headers)
                with urllib.request.urlopen(req, timeout=90) as r:
                    return json.load(r)
            except urllib.error.HTTPError as e:
                if e.code == 404:
                    return {}
                if i == tries - 1:
                    raise
            except (urllib.error.URLError, TimeoutError):
                if i == tries - 1:
                    raise
            time.sleep(3 * (i + 1))
        return None

    def tags(self, repo):
        """{tag: commit} of a repository, annotated tags peeled."""
        def fetch():
            env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
            out = subprocess.run(["git", "ls-remote", "--tags", repo], capture_output=True, text=True,
                                 timeout=180, env=env)
            if out.returncode != 0:
                self.log(f"git ls-remote {repo}: {out.stderr.strip()[:200]}")
                return None
            tags = {}
            for line in out.stdout.splitlines():
                sha, _, ref = line.partition("\t")
                name = ref.removeprefix("refs/tags/")
                if name.endswith("^{}"):
                    tags[name[:-3]] = sha
                else:
                    tags.setdefault(name, sha)
            return tags
        return self.cached("git", repo, fetch) or {}

    def vuln(self, vid):
        return self.cached("osv", vid, lambda: self.http_json(f"{OSV}/vulns/{urllib.parse.quote(vid)}"))

    def nvd_cve(self, cve):
        def fetch():
            wait = 6.5 - (time.time() - self.last_nvd)
            if wait > 0:
                time.sleep(wait)
            self.last_nvd = time.time()
            d = self.http_json(f"{NVD}?" + urllib.parse.urlencode({"cveId": cve})) or {}
            return (d.get("vulnerabilities") or [None])[0]
        return self.cached("nvd-cve", cve, fetch)

    def nvd(self, cpe):
        def fetch():
            wait = 6.5 - (time.time() - self.last_nvd)
            if wait > 0:
                time.sleep(wait)
            self.last_nvd = time.time()
            out, start = [], 0
            while True:
                d = self.http_json(f"{NVD}?" + urllib.parse.urlencode({"cpeName": cpe, "startIndex": start}))
                if not d:
                    return out
                out.extend(d.get("vulnerabilities", []))
                start += d.get("resultsPerPage", 0)
                if not d.get("resultsPerPage") or start >= d.get("totalResults", 0):
                    return out
                time.sleep(6.5)
                self.last_nvd = time.time()
        return self.cached("nvd", cpe, fetch)


# --- Severity --------------------------------------------------------------------------------------------------

def roundup(x):
    i = round(x * 100000)
    return i / 100000.0 if i % 10000 == 0 else (math.floor(i / 10000) + 1) / 10.0


def cvss3(vector):
    """Base score of a CVSS 3.0/3.1 vector."""
    try:
        m = dict(p.split(":", 1) for p in vector.split("/")[1:])
        scope = m["S"]
        av = {"N": .85, "A": .62, "L": .55, "P": .2}[m["AV"]]
        ac = {"L": .77, "H": .44}[m["AC"]]
        pr = {"N": .85, "L": .68 if scope == "C" else .62, "H": .5 if scope == "C" else .27}[m["PR"]]
        ui = {"N": .85, "R": .62}[m["UI"]]
        c, i, a = ({"H": .56, "L": .22, "N": 0}[m[k]] for k in ("C", "I", "A"))
    except (KeyError, ValueError):
        return None
    iss = 1 - (1 - c) * (1 - i) * (1 - a)
    impact = 6.42 * iss if scope == "U" else 7.52 * (iss - 0.029) - 3.25 * (iss - 0.02) ** 15
    if impact <= 0:
        return 0.0
    expl = 8.22 * av * ac * pr * ui
    return roundup(min(impact + expl, 10)) if scope == "U" else roundup(min(1.08 * (impact + expl), 10))


LABELS = {"critical": 9.0, "high": 7.0, "moderate": 4.0, "medium": 4.0, "low": 0.1}


def label(score):
    if score is None:
        return "?"
    return "critique" if score >= 9 else "haute" if score >= 7 else "moyenne" if score >= 4 else "faible"


def osv_score(rec):
    best = None
    for s in rec.get("severity") or []:
        if s.get("type") in ("CVSS_V3", "CVSS_V3_1") or str(s.get("score", "")).startswith("CVSS:3"):
            v = cvss3(s.get("score", ""))
            if v is not None:
                best = max(best or 0, v)
    if best is None:
        word = str((rec.get("database_specific") or {}).get("severity", "")).lower()
        if word in LABELS:
            best = LABELS[word]
    return best


# --- Fixed versions --------------------------------------------------------------------------------------------

def version_ranges(rec):
    """Event lists expressed in versions: SEMVER and ECOSYSTEM ranges, and, for GIT ranges, the version ranges
    OSV extracted from the CPEs and the CNA's data (database_specific.extracted_events)."""
    for aff in rec.get("affected", []):
        for rg in aff.get("ranges", []):
            if rg.get("type") in ("SEMVER", "ECOSYSTEM"):
                yield rg.get("events", [])
            for ex in (rg.get("database_specific") or {}).get("extracted_events", []) or []:
                if isinstance(ex, dict) and isinstance(ex.get("range"), list):
                    yield ex["range"]


def fixed_from_ranges(rec, version):
    """Fix version for the range our version is in. Returns (fix, known, last): known is False when no versioned
    range holds our version, "affected" when one does but names no fix; last is the highest last_affected."""
    found, held, last = None, False, None
    for events in version_ranges(rec):
        intro = None
        for ev in events + [{}]:
            if "introduced" in ev or not ev:
                if intro is not None and (intro == "0" or not vlt(version, intro)):
                    held = True  # open range: affected, no fix
                intro = ev.get("introduced")
            elif "fixed" in ev and intro is not None:
                if (intro == "0" or not vlt(version, intro)) and vlt(version, ev["fixed"]):
                    held = True
                    if found is None or vlt(ev["fixed"], found):
                        found = ev["fixed"]
                intro = None
            elif "last_affected" in ev and intro is not None:
                if (intro == "0" or not vlt(version, intro)) and not vlt(ev["last_affected"], version):
                    held = True
                    if last is None or vlt(last, ev["last_affected"]):
                        last = ev["last_affected"]
                intro = None
    return found, ("affected" if held and not found else held), last


def fixed_from_tags(rec, version, releases, rx):
    """First later release that is not among the affected tags of the record."""
    affected = set()
    for aff in rec.get("affected", []):
        for t in aff.get("versions", []):
            affected.add(tag_version(rx, t) or t)
    if not affected:
        return None
    later = [v for v in releases if vlt(version, v) and v not in affected]
    return min(later, key=vkey) if later else None


def nvd_fix(item, version, product):
    fixes = []
    for conf in item["cve"].get("configurations", []):
        for node in conf.get("nodes", []):
            for m in node.get("cpeMatch", []):
                crit = m.get("criteria", "")
                if f":{product}:" not in crit or not m.get("vulnerable"):
                    continue
                end = m.get("versionEndExcluding")
                start = m.get("versionStartIncluding") or m.get("versionStartExcluding")
                if end and (not start or not vlt(version, start)) and vlt(version, end):
                    fixes.append(end)
    return min(fixes, key=vkey) if fixes else None


def nvd_score(item):
    metrics = item["cve"].get("metrics", {})
    for k in ("cvssMetricV31", "cvssMetricV30"):
        for m in metrics.get(k, []):
            return m["cvssData"]["baseScore"]
    for m in metrics.get("cvssMetricV40", []):
        return m["cvssData"]["baseScore"]
    for m in metrics.get("cvssMetricV2", []):
        return m["cvssData"]["baseScore"]
    return None


# --- Inventory -------------------------------------------------------------------------------------------------

def components(paquets, table):
    defs = read_defs(os.path.join(paquets, "versions.def"))
    defs.update(read_defs(os.path.join(paquets, "perl-versions.def")))
    recettes = table["recettes"]
    out, by_zname = [], {}
    tp = os.path.join(paquets, "thirdparty")
    for r in sorted(os.listdir(tp)):
        mk = os.path.join(tp, r, "Makefile")
        if not os.path.isfile(mk):
            continue
        vars_, deps = read_recipe(mk, defs)
        info = dict(recettes.get(r, {}))
        perl = r.startswith("perl-")
        if r.startswith("aspell-") and r != "aspell-zimbra":
            info.setdefault("exposition", "donnees")
            info.setdefault("role", "dictionnaire aspell")
        elif r == "aspell-zimbra":
            info.setdefault("exposition", "donnees")
            info.setdefault("role", "dictionnaire aspell de Zimbra")
        elif perl:
            info.setdefault("exposition", "entree" if r in table.get("perl_contenu", []) else "local")
            info.setdefault("role", "module Perl")
            if r in table.get("perl_cpe", {}):
                info["cpe"] = table["perl_cpe"][r]
        info.setdefault("exposition", "local")
        info.setdefault("role", "")
        c = {"recette": r, "nom": vars_.get("pname", r), "version": vars_.get("pvers", ""),
             "source": vars_.get("purl", ""), "zname": vars_.get("zname", "zimbra-" + r), "deps": sorted(deps),
             **info}
        out.append(c)
        by_zname[c["zname"]] = r
    # Reverse build dependencies: which recipes install this one's packages to build.
    for c in out:
        users = set()
        for other in out:
            for d in other["deps"]:
                base = re.sub(r"-(dev|lib|libs|devel)$", "", d)
                if by_zname.get(d) == c["recette"] or by_zname.get(base) == c["recette"]:
                    if other["recette"] != c["recette"]:
                        users.add(other["recette"])
        c["dependants"] = sorted(users)
    return out


def purl(c):
    v = urllib.parse.quote(c["version"], safe=".-_+")
    if c["recette"].startswith("perl-"):
        return f"pkg:cpan/{urllib.parse.quote(c['nom'], safe='-_.')}@{v}"
    if c["recette"] == "jetty-distribution":
        return f"pkg:maven/org.eclipse.jetty/jetty-distribution@{v}"
    q = "?download_url=" + urllib.parse.quote(c["source"], safe="") if c["source"].startswith("http") else ""
    return f"pkg:generic/{urllib.parse.quote(c['nom'], safe='-_.')}@{v}{q}"


def sbom(comps, serial_seed, timestamp):
    return {
        "bomFormat": "CycloneDX", "specVersion": "1.5",
        "serialNumber": "urn:uuid:" + str(uuid.uuid5(uuid.NAMESPACE_URL, "zcs-ng-tiers:" + serial_seed)),
        "version": 1,
        "metadata": {"timestamp": timestamp,
                     "component": {"type": "application", "name": "zcs-ng-tiers", "version": serial_seed}},
        "components": [{
            "type": "library", "bom-ref": purl(c), "name": c["nom"], "version": c["version"], "purl": purl(c),
            "properties": [{"name": "zcsng:recette", "value": c["recette"]},
                           {"name": "zcsng:exposition", "value": c["exposition"]}],
        } for c in comps],
    }


def osv_queries(c, net):
    """OSV queries of a component, and the release list and tag pattern used to estimate fixes."""
    s = c.get("osv") or {}
    if c["exposition"] == "donnees" or not c["version"]:
        return [], [], None, "non interrogé"
    if "ecosysteme" in s:
        return [{"package": {"name": s["nom"], "ecosystem": s["ecosysteme"]}, "version": c["version"]}], [], None, \
            f"OSV {s['ecosysteme']}/{s['nom']}"
    if "maven" in s:
        return [{"package": {"name": a, "ecosystem": "Maven"}, "version": c["version"]} for a in s["maven"]], [], \
            None, "OSV Maven"
    if "git" in s:
        tags = net.tags(s["git"])
        rx = tag_regex(s["tag"])
        tag = tag_for(s["tag"], c["version"])
        releases = sorted({v for t in tags if (v := tag_version(rx, t)) and not PRERELEASE.search(t)}, key=vkey)
        if tag not in tags:
            return [], releases, rx, f"tag {tag} introuvable"
        return [{"commit": tags[tag]}], releases, rx, f"OSV commit {tag}"
    return [], [], None, "non couvert par OSV"


def run_osv(queries, net):
    """querybatch, then the pages beyond the first. Returns a list of vulnerability id sets."""
    if net.offline:
        return [set(net.cached("osvq", json.dumps(q, sort_keys=True), lambda: None) or []) for q in queries]
    results = []
    for i in range(0, len(queries), 500):
        part = queries[i:i + 500]
        d = net.http_json(f"{OSV}/querybatch", {"queries": part}) or {}
        if len(d.get("results", [])) != len(part):
            raise SystemExit(f"OSV querybatch: {len(d.get('results', []))} answers for {len(part)} queries")
        for q, r in zip(part, d["results"]):
            ids = {v["id"] for v in r.get("vulns", [])}
            tok = r.get("next_page_token")
            while tok:
                more = net.http_json(f"{OSV}/query", dict(q, page_token=tok)) or {}
                ids |= {v["id"] for v in more.get("vulns", [])}
                tok = more.get("next_page_token")
            net.store("osvq", json.dumps(q, sort_keys=True), sorted(ids))
            results.append(ids)
    return results


def analyse(c, ids, releases, rx, net):
    """Group the records by CVE, give each a score and an estimated fix."""
    groups = {}
    for vid in sorted(ids):
        rec = net.vuln(vid) or {}
        aliases = [vid] + list(rec.get("aliases") or [])
        key = next((a for a in aliases if a.startswith("CVE-")), vid)
        g = groups.setdefault(key, {"id": key, "sources": [], "score": None, "fix": None, "resume": ""})
        g["sources"].append(vid)
        sc = osv_score(rec)
        if sc is not None:
            g["score"] = max(g["score"] or 0, sc)
        fix, known, last = fixed_from_ranges(rec, c["version"])
        if not fix and last and releases:
            # "last affected: X": the first release after X fixes it.
            fix = next((r for r in releases if vlt(last, r)), None)
        if known == "affected" and not fix:
            g["sans_correctif"] = True
        if not fix and not known and rx:
            fix = fixed_from_tags(rec, c["version"], releases, rx)
            if fix:
                g["par_tags"] = True
        if fix and (g["fix"] is None or vlt(g["fix"], fix)):
            g["fix"] = fix
        if not g["resume"]:
            g["resume"] = (rec.get("summary") or rec.get("details") or "").strip().split("\n")[0][:160]
    return list(groups.values())


def analyse_nvd(c, net):
    items = net.nvd(c["cpe"].replace("{v}", c["version"])) or []
    product = c["cpe"].split(":")[4]
    out = []
    for it in items:
        desc = next((d["value"] for d in it["cve"].get("descriptions", []) if d.get("lang") == "en"), "")
        out.append({"id": it["cve"]["id"], "sources": ["NVD"], "score": nvd_score(it),
                    "fix": nvd_fix(it, c["version"], product), "resume": desc.split("\n")[0][:160]})
    return out


CPAN_CLAUSE = re.compile(r"^\s*(<=|>=|==|!=|<|>|=)?\s*v?([0-9][0-9._]*)\s*$")


def perl_vkey(v):
    """A CPAN version as a tuple that compares like version.pm: 1.634 is v1.634.0, 1.6 is v1.600.0."""
    v = v.strip().lstrip("v").split("_")[0].rstrip(".")
    parts = v.split(".")
    if len(parts) <= 2:
        frac = parts[1] if len(parts) == 2 else ""
        frac += "0" * (-len(frac) % 3)
        nums = [int(parts[0] or 0)] + [int(frac[i:i + 3]) for i in range(0, len(frac), 3)]
    else:
        nums = [int(x or 0) for x in parts]
    while len(nums) > 1 and nums[-1] == 0:
        nums.pop()
    return tuple(nums)


def cpan_clause(version, clause):
    """One clause of a CPANSA range ("<1.643", ">=2.053", a bare version), or None when unreadable."""
    m = CPAN_CLAUSE.match(clause)
    if not m:
        return None
    op, ref, v = m.group(1) or "==", perl_vkey(m.group(2)), perl_vkey(version)
    return {"<": v < ref, "<=": v <= ref, ">": v > ref, ">=": v >= ref, "==": v == ref, "=": v == ref,
            "!=": v != ref}[op]


def cpan_affected(version, ranges):
    """True when one range (clauses joined by commas) holds, False when none does, None when one is unreadable."""
    unreadable = False
    for r in ranges:
        results = [cpan_clause(version, x) for x in str(r).split(",") if x.strip()]
        if None in results:
            unreadable = True
        elif results and all(results):
            return True
    return None if unreadable else False


def analyse_cpansa(c, db, net, with_nvd):
    """The CPANSA advisories that cover the version of a Perl module. An unreadable range counts as affected."""
    dist = db["dists"].get(c["nom"])
    out, seen = [], set()
    for a in (dist or {}).get("advisories", []):
        if a["id"] in seen or cpan_affected(c["version"], a.get("affected_versions") or []) is False:
            continue
        seen.add(a["id"])
        fixes = [m.group(2) for f in a.get("fixed_versions") or [] for x in str(f).split(",")
                 if (m := CPAN_CLAUSE.match(x)) and m.group(1) in (">=", ">")]
        cves = a.get("cves") or []
        score = LABELS.get((a.get("severity") or "").lower())
        if with_nvd:
            scores = [nvd_score(item) for cve in cves if (item := net.nvd_cve(cve))]
            if any(x is not None for x in scores):
                score = max(x for x in scores if x is not None)
        out.append({"id": cves[0] if cves else a["id"], "sources": ["CPANSA"], "cpansa": a["id"], "cves": cves,
                    "score": score, "fix": min(fixes, key=perl_vkey) if fixes else None,
                    "resume": " ".join(a.get("description", "").split())[:160]})
    return out


def summarise(c, vulns):
    counts = {"critique": 0, "haute": 0, "moyenne": 0, "faible": 0, "?": 0}
    for v in vulns:
        counts[label(v["score"])] += 1
    grave = sorted((v for v in vulns if (v["score"] or 0) >= GRAVE), key=lambda v: (-(v["score"] or 0), v["id"]))
    fixes = [v["fix"] for v in grave if v["fix"]]
    unknown = sum(1 for v in grave if not v["fix"])
    return {"compte": counts, "graves": grave, "fix_graves": max(fixes, key=vkey) if fixes else None,
            "graves_sans_fix": unknown, "max": max((v["score"] or 0 for v in vulns), default=0)}


def markdown(comps):
    evaluated = sum(1 for c in comps if c["evaluee"])
    skipped = sorted(c["recette"] for c in comps if not c["evaluee"])
    lines = [f"**{evaluated} recettes évaluées sur {len(comps)}.** Une recette « non évaluée » n'a été cherchée dans "
             f"aucune base (ni OSV, ni NVD par CPE, ni CPANSA) : aucun chiffre ne dit qu'elle est saine. "
             f"Non évaluées ({len(skipped)}) : {', '.join(skipped)}.", "",
             "| Recette | Version | Exposition | Crit. | Haute | Moy. | Faible | ? | CVE graves (les plus hautes) "
             "| Corrige les graves (estimé) | Dépendants à la construction | Source |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for c in sorted(comps, key=lambda c: (ORDER.index(c["exposition"]), -c["resume"]["max"], c["recette"])):
        if c["recette"].startswith("aspell-") or c["exposition"] == "donnees":
            continue
        s = c["resume"]
        top = ", ".join(f"{v['id']} ({v['score']})" for v in s["graves"][:4])
        if any(v.get("par_tags") for v in s["graves"]):
            fixnote = " (en partie par les tags)"
        else:
            fixnote = ""
        if len(s["graves"]) > 4:
            top += f", +{len(s['graves']) - 4}"
        fix = (s["fix_graves"] or "") + (fixnote if s["fix_graves"] else "")
        if s["graves_sans_fix"]:
            fix += f" ({s['graves_sans_fix']} sans version)"
        n = s["compte"]
        counts = (f"{n['critique']} | {n['haute']} | {n['moyenne']} | {n['faible']} | {n['?']}" if c["evaluee"]
                  else "non évalué | — | — | — | —")
        lines.append(f"| {c['recette']} | {c['version']} | {c['exposition']} | {counts} | {top} | {fix} | "
                     f"{', '.join(c['dependants'][:6])}{' …' if len(c['dependants']) > 6 else ''} | {c['interrogation']} |")
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--paquets", required=True, help="checkout of our Zimbra/packages series")
    ap.add_argument("--composants", default=os.path.join(HERE, "composants.json"))
    ap.add_argument("--cache", default=os.path.join(tempfile.gettempdir(), "fluid-ng-inventaire"))
    ap.add_argument("--sbom", help="CycloneDX SBOM to write")
    ap.add_argument("--json", help="full inventory to write")
    ap.add_argument("--rapport", help="Markdown table to write (stdout otherwise)")
    ap.add_argument("--nvd", action="store_true", help="ask NVD for the components OSV knows nothing about")
    ap.add_argument("--hors-ligne", action="store_true", help="use the cache only")
    ap.add_argument("--cpansa", help="cpan-security-advisory.json of a CPANSA release, for the Perl modules")
    args = ap.parse_args()

    log = lambda m: print(m, file=sys.stderr)  # noqa: E731
    with open(args.composants, encoding="utf-8") as f:
        table = json.load(f)
    net = Net(args.cache, args.hors_ligne, log)
    cpansa, cpansa_ref = None, None
    if args.cpansa:
        with open(args.cpansa, "rb") as f:
            raw = f.read()
        cpansa = json.loads(raw)
        meta = cpansa.get("meta") or {}
        cpansa_ref = {"commit": meta.get("commit"), "date": meta.get("date"), "sha256": hashlib.sha256(raw).hexdigest()}
    comps = components(args.paquets, table)

    head = subprocess.run(["git", "-C", args.paquets, "rev-parse", "HEAD"], capture_output=True, text=True)
    seed = head.stdout.strip() or "inconnu"
    epoch = os.environ.get("SOURCE_DATE_EPOCH")
    when = datetime.datetime.fromtimestamp(int(epoch), datetime.timezone.utc) if epoch else \
        datetime.datetime.now(datetime.timezone.utc)
    stamp = when.replace(microsecond=0).isoformat()
    if args.sbom:
        with open(args.sbom, "w", encoding="utf-8") as f:
            json.dump(sbom(comps, seed, stamp), f, indent=1, ensure_ascii=False)

    plans = []
    for c in comps:
        qs, releases, rx, how = osv_queries(c, net)
        plans.append((c, qs, releases, rx, how))
    flat = [q for _, qs, _, _, _ in plans for q in qs]
    answers = iter(run_osv(flat, net))
    per = []
    for c, qs, releases, rx, how in plans:
        ids = set()
        for _ in qs:
            ids |= next(answers)
        per.append((c, ids, releases, rx, how, bool(qs)))

    # Fetch the records in parallel (cached), then group them.
    every = sorted({i for _, ids, _, _, _, _ in per for i in ids})
    log(f"{len(comps)} composants, {len(flat)} requêtes OSV, {len(every)} fiches")
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        list(pool.map(net.vuln, every))

    for c, ids, releases, rx, how, asked in per:
        vulns = analyse(c, ids, releases, rx, net)
        c["interrogation"] = how
        # Evaluated: at least one database was asked about this version. Zero CVEs means nothing otherwise.
        c["evaluee"] = asked
        if not vulns and args.nvd and c.get("cpe") and c["exposition"] != "donnees" and c["version"]:
            vulns = analyse_nvd(c, net)
            c["interrogation"] = how + " ; NVD par CPE"
            c["evaluee"] = True
        if cpansa and c["recette"].startswith("perl-"):
            vulns += analyse_cpansa(c, cpansa, net, args.nvd)
            listed = c["nom"] in cpansa["dists"]
            c["interrogation"] = how + (" ; CPANSA" if listed else " ; CPANSA, aucun avis pour ce module")
            c["evaluee"] = True
        if args.nvd:
            # OSV records made from the CVE list carry the CNA's score only: CVSS 4 alone, or nothing. NVD
            # gives a computed score (its own 3.1, or the CNA's 4.0).
            for v in vulns:
                if v["score"] is None and v["id"].startswith("CVE-"):
                    item = net.nvd_cve(v["id"])
                    if item:
                        v["score"] = nvd_score(item)
                        v["sources"].append("NVD (score)")
                        if not v["fix"]:
                            v["fix"] = nvd_fix(item, c["version"], (c.get("cpe") or "::::?").split(":")[4])
        c["vulnerabilites"] = vulns
        c["resume"] = summarise(c, vulns)
        c["purl"] = purl(c)

    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"paquets": seed, "date": stamp, "cpansa": cpansa_ref,
                       "evaluees": sum(1 for c in comps if c["evaluee"]), "total": len(comps), "composants": comps},
                      f, indent=1, ensure_ascii=False)
    table_md = markdown(comps)
    if args.rapport:
        with open(args.rapport, "w", encoding="utf-8") as f:
            f.write(table_md)
    else:
        sys.stdout.write(table_md)


if __name__ == "__main__":
    main()
