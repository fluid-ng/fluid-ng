"""Inside a container: for each .deb of a directory, its control fields, its shlibs/symbols files, and for each
ELF object its SONAME, NEEDED and RUNPATH. One JSON object per package on stdout. Reads only.

    python3 -I scan.py <directory of .deb> > scan.jsonl      (in a container with dpkg-deb and readelf)
"""
import json, os, subprocess, sys, tempfile

def run(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True).stdout

def dynamic(path):
    out = run("readelf", "-d", "-W", path)
    info = {"soname": None, "needed": [], "runpath": None}
    for line in out.splitlines():
        if "(SONAME)" in line:
            info["soname"] = line.split("[", 1)[1].rstrip("]")
        elif "(NEEDED)" in line:
            info["needed"].append(line.split("[", 1)[1].rstrip("]"))
        elif "(RUNPATH)" in line or "(RPATH)" in line:
            info["runpath"] = line.split("[", 1)[1].rstrip("]")
    return info

for name in sorted(os.listdir(sys.argv[1])):
    if not name.endswith(".deb"):
        continue
    deb = os.path.join(sys.argv[1], name)
    fields = {}
    for k in ("Package", "Version", "Architecture", "Source", "Depends", "Pre-Depends", "Provides", "Replaces",
              "Breaks", "Conflicts"):
        v = run("dpkg-deb", "-f", deb, k).strip()
        if v:
            fields[k] = v
    with tempfile.TemporaryDirectory() as t:
        run("dpkg-deb", "-e", deb, t + "/c")
        ctl = {}
        for f in ("shlibs", "symbols"):
            p = os.path.join(t, "c", f)
            if os.path.exists(p):
                ctl[f] = open(p, encoding="utf-8", errors="replace").read()
        run("dpkg-deb", "-x", deb, t + "/x")
        objects = []
        for root, dirs, files in os.walk(t + "/x"):
            for fn in files:
                p = os.path.join(root, fn)
                if os.path.islink(p) or not os.path.isfile(p):
                    continue
                with open(p, "rb") as fh:
                    if fh.read(4) != b"\x7fELF":
                        continue
                d = dynamic(p)
                d["path"] = os.path.relpath(p, t + "/x")
                objects.append(d)
        links = []
        for root, dirs, files in os.walk(t + "/x"):
            for fn in files:
                p = os.path.join(root, fn)
                if os.path.islink(p) and "/lib/" in p and ".so" in fn:
                    links.append([os.path.relpath(p, t + "/x"), os.readlink(p)])
    print(json.dumps({"deb": name, "fields": fields, "control": ctl, "objects": objects, "links": links}))
