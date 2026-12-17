"""Map sonames to the Ubuntu packages that ship them under (usr/)lib/x86_64-linux-gnu, from the Contents-amd64.gz
of a suite (one per argument: suite=path). Reads consommateurs.json for the sonames, writes ubuntu-sonames.json."""
import gzip, json, re, sys

want = {l["soname"] for p in json.load(open("consommateurs.json")).values() for l in p["liens"]}
out = {}
for arg in sys.argv[1:]:
    suite, path = arg.split("=", 1)
    found = {}
    with gzip.open(path, "rt", encoding="utf-8", errors="replace") as f:
        for line in f:
            name_path, _, pkgs = line.rstrip("\n").rpartition(" ")
            name_path = name_path.strip()
            name = name_path.rsplit("/", 1)[-1]
            if name in want and re.match(r"^(usr/)?lib/x86_64-linux-gnu/[^/]+$", name_path):
                found.setdefault(name, set()).update(p.rsplit("/", 1)[-1] for p in pkgs.split(","))
    out[suite] = {k: sorted(v) for k, v in found.items()}
json.dump(out, open("ubuntu-sonames.json", "w"), indent=1)
