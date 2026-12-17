"""Compare the packages of a fluid-ng archive with those installed on a zcsplus server.

Usage : python3 -I outils/migration/versions.py <archive zcs .tgz | répertoire de .deb> <inventaire>

<inventaire> is the output of, on the server:
    dpkg-query -W -f='${Package} ${Version} ${db:Status-Abbrev}\\n' 'zimbra-*' 'zcs-ng-*' 'nalp*' 'zcsplus-*'

For each package, says whether apt would replace it: « monte » (ours is newer), « ÉGALE » (same version
string: apt keeps the installed one, whatever its content), « DESCEND » (ours is older: only a pin of
1000 or more makes apt take it). Then lists what is installed and not provided by the archive: it stays
in place unless removed. Exit code 1 if any package is « ÉGALE » or « DESCEND ».
"""
import re
import sys
import tarfile
from pathlib import Path


def _order(c):
    if c == "~":
        return -1
    if c.isdigit():
        return 0
    if c.isalpha():
        return ord(c)
    return ord(c) + 256


def _compare_part(a, b):
    while a or b:
        la, lb = re.match(r"[^0-9]*", a).group(0), re.match(r"[^0-9]*", b).group(0)
        for i in range(max(len(la), len(lb))):
            ca = _order(la[i]) if i < len(la) else 0
            cb = _order(lb[i]) if i < len(lb) else 0
            if ca != cb:
                return -1 if ca < cb else 1
        a, b = a[len(la):], b[len(lb):]
        na, nb = re.match(r"[0-9]*", a).group(0), re.match(r"[0-9]*", b).group(0)
        if int(na or 0) != int(nb or 0):
            return -1 if int(na or 0) < int(nb or 0) else 1
        a, b = a[len(na):], b[len(nb):]
    return 0


def _split(version):
    epoch, rest = (version.split(":", 1) if ":" in version else ("0", version))
    upstream, revision = (rest.rsplit("-", 1) if "-" in rest else (rest, "0"))
    return int(epoch), upstream, revision


def compare(a, b):
    """dpkg --compare-versions, as -1, 0 or 1."""
    ea, ua, ra = _split(a)
    eb, ub, rb = _split(b)
    if ea != eb:
        return -1 if ea < eb else 1
    return _compare_part(ua, ub) or _compare_part(ra, rb)


def ours(source):
    """{package: version} from the .deb file names of an archive or a directory."""
    path = Path(source)
    if path.is_dir():
        names = [p.name for p in path.glob("*.deb")]
    else:
        with tarfile.open(path, mode="r:gz") as t:
            names = [m.name.rsplit("/", 1)[-1] for m in t if m.name.endswith(".deb")]
    found = {}
    for name in names:
        parts = name[:-4].split("_")
        if len(parts) == 3:
            found[parts[0]] = parts[1]
    return found


def installed(path):
    found = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[2].startswith("ii"):
            found[fields[0]] = fields[1]
    return found


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    provided, present = ours(sys.argv[1]), installed(sys.argv[2])
    blocking = 0
    print("Paquets de l'archive déjà installés :")
    for name in sorted(set(provided) & set(present)):
        verdict = {1: "monte", 0: "ÉGALE", -1: "DESCEND"}[compare(provided[name], present[name])]
        blocking += verdict != "monte"
        print(f"  {verdict:8} {name:40} installé {present[name]:36} archive {provided[name]}")
    print("\nInstallés, absents de l'archive (restent en place si on ne les retire pas) :")
    for name in sorted(set(present) - set(provided)):
        print(f"  {name:48} {present[name]}")
    print("\nDans l'archive, pas installés :", ", ".join(sorted(set(provided) - set(present))) or "aucun")
    print(f"\nRÉSULTAT : {'aucun blocage' if not blocking else f'{blocking} paquet(s) que apt ne remplacerait pas'}")
    sys.exit(1 if blocking else 0)


if __name__ == "__main__":
    main()
