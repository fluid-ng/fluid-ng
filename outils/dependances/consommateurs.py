"""Consumers: for every package, the zimbra libraries its ELF objects load through their RUNPATH, and what its
Depends say for each: the producing package, an Ubuntu package standing in for it, or nothing."""
import json, os, re, sys

rows = [json.loads(l) for l in open(sys.argv[1])]
# soname -> {directory: producing package}
where = {}
for r in rows:
    pkg = r["fields"]["Package"]
    for o in r["objects"]:
        if o["soname"] and o["path"].startswith("opt/zimbra/"):
            where.setdefault(o["soname"], {})["/" + os.path.dirname(o["path"])] = pkg
    for path, target in r["links"]:                      # libfoo.so.N -> libfoo.so.N.M.K
        name = os.path.basename(path)
        if re.search(r"\.so\.\d+$", name) and path.startswith("opt/zimbra/"):
            where.setdefault(name, {}).setdefault("/" + os.path.dirname(path), pkg)


def dep_names(f):
    out = []
    for part in (f.get("Depends", "") + "," + f.get("Pre-Depends", "")).split(","):
        alts = [a.strip().split(" ")[0].split(":")[0] for a in part.split("|") if a.strip()]
        out.append(alts)
    return [a for a in out if a]


def stand_in(soname, deps):
    """An Ubuntu package in Depends that is named after the library (libssl3, libldap-2.5-0, libxml2...)."""
    stem = re.sub(r"\.so(\..*)?$", "", soname).lower().replace("_", "-")
    flat = {n for alts in deps for n in alts}
    hits = sorted(n for n in flat if not n.startswith("zimbra-") and n.startswith(stem.split("-")[0])
                  and n not in ("libc6",))
    return hits


report = {}
for r in rows:
    f = r["fields"]
    pkg = f["Package"]
    deps = dep_names(f)
    flat = {n for alts in deps for n in alts}
    need = {}
    for o in r["objects"]:
        dirs = []
        for d in (o["runpath"] or "").split(":"):
            if d:
                dirs.append(d.replace("$ORIGIN", "/" + os.path.dirname(o["path"])))
        for so in o["needed"]:
            prov = where.get(so, {})
            hit = next((prov[d] for d in dirs if d in prov), None)
            if hit and hit != pkg:
                need.setdefault(so, set()).add(hit)
    if not need:
        continue
    lines = []
    for so in sorted(need):
        for prod in sorted(need[so]):
            if prod in flat:
                state = "declared"
            else:
                sub = stand_in(so, deps)
                state = ("Ubuntu substitute: " + ", ".join(sub)) if sub else "nothing"
            lines.append({"soname": so, "producteur": prod, "etat": state})
    report[pkg] = {"version": f["Version"], "source": f.get("Source", pkg), "liens": lines}

json.dump(report, open(sys.argv[2], "w"), indent=1, ensure_ascii=False)
for pkg in sorted(report):
    bad = [l for l in report[pkg]["liens"] if l["etat"] != "declared"]
    if bad:
        print(pkg)
        for l in bad:
            print(f'   {l["soname"]:26} {l["producteur"]:26} {l["etat"]}')
