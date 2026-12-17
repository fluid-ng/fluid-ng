"""Classify each consumer link (package -> zimbra library it loads) for jammy and noble: the producer declared,
an Ubuntu package declared in its place, or nothing; and whether Ubuntu has the soname at all."""
import gzip, json, re, sys

cons = json.load(open("consommateurs.json"))
ubuntu = json.load(open("ubuntu-sonames.json"))


def depends(index):
    first = {}
    for b in gzip.open(index, "rt", encoding="utf-8").read().split("\n\n"):
        f = dict(re.findall(r"^([A-Za-z0-9-]+): (.*)$", b, re.M))
        if "Package" in f:
            first.setdefault(f["Package"], f)
    out = {}
    for p, f in first.items():
        names = set()
        for part in (f.get("Depends", "") + "," + f.get("Pre-Depends", "")).split(","):
            for a in part.split("|"):
                a = a.strip().split(" ")[0].split(":")[0]
                if a:
                    names.add(a)
        out[p] = names
    return out


deps = {"jammy": depends(sys.argv[1]), "noble": depends(sys.argv[2])}
rows = []
for pkg, info in sorted(cons.items()):
    for l in info["liens"]:
        row = {"paquet": pkg, "soname": l["soname"], "producteur": l["producteur"]}
        for suite in ("jammy", "noble"):
            d = deps[suite].get(pkg)
            if d is None:
                row[suite] = "absent from the repository"
                continue
            subs = ubuntu[suite].get(l["soname"], [])
            if l["producteur"] in d:
                row[suite] = "declared"
            elif any(s in d for s in subs):
                row[suite] = "Ubuntu: " + ",".join(s for s in subs if s in d)
            elif subs:
                row[suite] = "none (Ubuntu: " + ",".join(subs) + ")"
            else:
                row[suite] = "none, absent from Ubuntu"
        rows.append(row)
json.dump(rows, open("classement.json", "w"), indent=1, ensure_ascii=False)
for r in rows:
    if r["jammy"] != "declared" or r["noble"] != "declared":
        print(f'{r["paquet"]:32} {r["soname"]:20} {r["producteur"]:22} | {r["jammy"]:30} | {r["noble"]}')
print(len(rows), "links,", sum(1 for r in rows if r["jammy"] == "declared" and r["noble"] == "declared"), "declared everywhere")
