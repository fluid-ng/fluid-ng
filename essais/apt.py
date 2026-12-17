#!/usr/bin/env python3
"""After an installation: apt takes fluid-ng's packages from our source only (docs/fabrication.md, 'Apt repository').

    sudo python3 -I essais/apt.py [--mode fluid-ng|miroir-zimbra] [--sans-update]

On the installed server, as root. The mode is read from the source that zcsngConfigureApt wrote, unless
--mode says which one is expected. One line OK or ÉCHEC per point, exit code 0 only if all pass:
  1  the source: zcs-ng.sources, root, 0644, one stanza, this release, https, Signed-By on our keyring;
  2  its key: the expected primary key, and nothing else, in a keyring that only root can change;
  3  nothing of Zimbra: no source of theirs, their key in no global keyring (trusted.gpg, trusted.gpg.d);
  4  the pin: priority 1001 on our host with our repository, none in mirror mode;
  5  apt-get update: no warning about our source, no signature message at all;
  6  apt uses our source, and no zimbra.com address;
  7  the zimbra-* and zcs-ng-* packages: ours (+zcsng/-zcsng) at 1001, or 1002 for those of the installed GA, and
     in our repository (fluid-ng mode); in mirror mode, Zimbra's mirror offers nothing above ours;
  8  apt-get -s dist-upgrade: nothing of ours replaced by a package from elsewhere, nothing removed, nothing of ours
     taken down (a zimbra-* installed above our repository, which the pin at 1001 would take down);
  9  the packages of the installed GA (fluid-ng-installer's list): each installed at its version, its candidate, at
     1002 (the pin 00-fluid-ng-ga). Passes on a server that fluid-ng-installer did not set up, and on a machine without
     any zimbra-* package (the office machine, ROLE=office).
Standard library only, Python 3.10 or later.
"""

import argparse
import base64
import hashlib
import os
import re
import stat
import subprocess
import sys

APT = "/etc/apt"
SOURCE = APT + "/sources.list.d/zcs-ng.sources"
PIN = APT + "/preferences.d/zcs-ng"
# The packages of the installed GA, kept at their version by fluid-ng-installer (docs/installeur.md, 'GA packages'): its list, and the pin at 1002, in a file that comes before preferences.d/zcs-ng (apt takes the first entry that matches).
# Under the new names (00-fluid-ng-ga, /root/fluid-ng-installer) or the old ones (a server the installer of before the
# renaming set up, not yet gone through the new one): the new first.
GA_PIN_NAMES = (APT + "/preferences.d/00-fluid-ng-ga", APT + "/preferences.d/00-zcs-ng-ga")
GA_LIST_NAMES = ("/root/fluid-ng-installer/ga-paquets", "/root/zcs-ng-installer/ga-paquets")
GA_PIN = next((f for f in GA_PIN_NAMES if os.path.exists(f)), GA_PIN_NAMES[0])
GA_LIST = next((f for f in GA_LIST_NAMES if os.path.exists(f)), GA_LIST_NAMES[0])
ZIMBRA_FILES = [APT + "/sources.list.d/" + f for f in ("zimbra.list", "zimbra.sources", "zimbra-onlyoffice.list",
                                                       "zimbra-onlyoffice.sources")] + [APT + "/trusted.gpg.d/zimbra.gpg"]
# docs/fabrication.md, 'The mirrors' : our primary key ; Zimbra's, pinned in outils/miroir/apt.py.
OURS = "32FDEA8E693E0A523394D8607E786603F8B66473"
ZIMBRA = "254F9170B966D193D6BAD300D5CEF8BF9BE6ED79"
MODES = {
    "fluid-ng": {"component": "main", "primary": OURS,
               "keyrings": (APT + "/keyrings/zcs-ng-apt.asc", "/usr/share/keyrings/zcs-ng-archive-keyring.gpg")},
    "miroir-zimbra": {"component": "zimbra", "primary": ZIMBRA, "keyrings": (APT + "/keyrings/zimbra-apt.asc",)},
}
OURS_VERSION = re.compile(r"[+-](zcsng|fluidng)[0-9]+$")
SIGNATURE_WORDS = re.compile(r"NO_PUBKEY|BADSIG|EXPKEYSIG|EXPSIG|REVKEYSIG|not signed|signatures couldn't be verified|"
                             r"[Ss]ignature verification|invalid signature|Release file .* is not valid")

results = []


def note(name, ok, detail):
    results.append(ok)
    print("%-6s %s — %s" % ("OK" if ok else "ÉCHEC", name, detail), flush=True)


def info(text):
    print("       " + text, flush=True)


def run(cmd):
    # Detached from the terminal, stdin from /dev/null: no question of apt or dpkg waits at the keyboard.
    r = subprocess.run(cmd, capture_output=True, text=True, env=dict(os.environ, LC_ALL="C", LANG="C"),
                       stdin=subprocess.DEVNULL, start_new_session=True)
    return r.returncode, r.stdout + r.stderr


# ----- OpenPGP keys, read without gpg -----

def dearmor(data):
    if not data.lstrip().startswith(b"-----BEGIN PGP"):
        return data
    lines = data.decode("ascii", "replace").splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith("-----BEGIN PGP"))
    body, header = [], True
    for l in lines[start + 1:]:
        if header:
            header = l.strip() != ""
            continue
        if l.startswith("=") or l.startswith("-----END"):
            break
        body.append(l.strip())
    return base64.b64decode("".join(body))


def packets(data):
    i = 0
    while i < len(data):
        b = data[i]
        if not b & 0x80:
            raise ValueError("pas un paquet OpenPGP")
        if b & 0x40:
            tag, first = b & 0x3F, data[i + 1]
            if first < 192:
                length, i = first, i + 2
            elif first < 224:
                length, i = ((first - 192) << 8) + data[i + 2] + 192, i + 3
            elif first == 255:
                length, i = int.from_bytes(data[i + 2:i + 6], "big"), i + 6
            else:
                raise ValueError("longueur partielle")
        else:
            tag, kind = (b >> 2) & 0x0F, b & 3
            if kind == 3:
                length, i = len(data) - i - 1, i + 1
            else:
                n = (1, 2, 4)[kind]
                length, i = int.from_bytes(data[i + 1:i + 1 + n], "big"), i + 1 + n
        yield tag, data[i:i + length]
        i += length


def primary_keys(path):
    """Fingerprints (v4) of the primary keys of a keyring, binary or armored."""
    out = []
    for tag, body in packets(dearmor(open(path, "rb").read())):
        if tag == 6 and body[:1] == b"\x04":
            out.append(hashlib.sha1(b"\x99" + len(body).to_bytes(2, "big") + body).hexdigest().upper())
    return out


def root_only(path):
    """Owned by root, written by root only, and so are the directories above it."""
    p = os.path.abspath(path)
    while True:
        st = os.lstat(p)
        if st.st_uid != 0 or st.st_mode & 0o022 or (stat.S_ISLNK(st.st_mode) and p == os.path.abspath(path)):
            return False
        if p == "/":
            return True
        p = os.path.dirname(p)


# ----- the points -----

def stanza(path):
    fields, count = {}, 0
    for block in re.split(r"\n\s*\n", "\n".join(l for l in open(path, encoding="utf-8").read().splitlines()
                                                 if not l.lstrip().startswith("#"))):
        if block.strip():
            count += 1
            for line in block.splitlines():
                k, sep, v = line.partition(":")
                if sep:
                    fields[k.strip()] = v.strip()
    return fields, count


def check_source(mode, codename, allow_http):
    if not os.path.isfile(SOURCE):
        note("1 source", False, "%s absent" % SOURCE)
        return None, None
    st = os.stat(SOURCE)
    fields, count = stanza(SOURCE)
    uris = fields.get("URIs", "").split()
    want = MODES[mode]
    problems = []
    if st.st_uid != 0 or stat.S_IMODE(st.st_mode) != 0o644:
        problems.append("propriétaire ou droits (%d, %o)" % (st.st_uid, stat.S_IMODE(st.st_mode)))
    if count != 1:
        problems.append("%d paragraphes" % count)
    for k, v in (("Types", "deb"), ("Suites", codename), ("Components", want["component"]), ("Architectures", "amd64")):
        if fields.get(k) != v:
            problems.append("%s: %s, attendu %s" % (k, fields.get(k), v))
    if mode == "fluid-ng" and len(uris) != 1:
        problems.append("%d adresses" % len(uris))
    if mode == "miroir-zimbra" and [u.rsplit("/", 1)[-1] for u in uris] != ["87", "1000", "1010"]:
        problems.append("adresses %s, attendu …/87 …/1000 …/1010" % uris)
    if not all(u.startswith("https://") or (allow_http and u.startswith("http://")) for u in uris):
        problems.append("adresse hors https")
    if fields.get("Signed-By") not in want["keyrings"]:
        problems.append("Signed-By: %s" % fields.get("Signed-By"))
    note("1 source", not problems, "; ".join(problems) or "%s, %s %s/%s" % (mode, " ".join(uris), codename, want["component"]))
    return uris, fields.get("Signed-By")


def check_key(mode, keyring, expected):
    if not keyring or not os.path.isfile(keyring):
        note("2 clé", False, "trousseau %s absent" % keyring)
        return
    try:
        found = primary_keys(keyring)
    except (ValueError, IndexError) as e:
        note("2 clé", False, "%s illisible : %s" % (keyring, e))
        return
    safe = root_only(keyring) and stat.S_IMODE(os.stat(keyring).st_mode) & 0o444 == 0o444
    note("2 clé", found == [expected] and safe,
         "%s : %s ; à root seul : %s" % (keyring, ", ".join(found) or "aucune clé", "oui" if safe else "NON"))


def check_no_zimbra():
    left = [f for f in ZIMBRA_FILES if os.path.lexists(f)]
    def listing(single, directory):
        found = [single]
        if os.path.isdir(directory):
            found += [os.path.join(directory, f) for f in sorted(os.listdir(directory))]
        return found

    sources = listing(APT + "/sources.list", APT + "/sources.list.d")
    naming = [f for f in sources if os.path.isfile(f) and "zimbra.com" in open(f, encoding="utf-8", errors="replace").read()]
    trusted = listing(APT + "/trusted.gpg", APT + "/trusted.gpg.d")
    holding, unread = [], []
    for f in trusted:
        if os.path.isfile(f):
            try:
                if ZIMBRA in primary_keys(f):
                    holding.append(f)
            except (ValueError, IndexError):
                unread.append(os.path.basename(f))
    note("3 plus rien de Zimbra", not left and not naming and not holding,
         "fichiers de Zimbra : %s ; sources qui nomment zimbra.com : %s ; clé de Zimbra crue partout : %s%s" % (
             ", ".join(left) or "aucun", ", ".join(naming) or "aucune", ", ".join(holding) or "non",
             " (illisibles : %s)" % ", ".join(unread) if unread else ""))


def check_pin(mode, uris):
    if mode == "miroir-zimbra":
        note("4 pin", not os.path.lexists(PIN), "absent, comme attendu en miroir-zimbra" if not os.path.lexists(PIN)
             else "%s présent : il donnerait la priorité au miroir de Zimbra" % PIN)
        return
    if not os.path.isfile(PIN):
        note("4 pin", False, "%s absent" % PIN)
        return
    host = re.sub(r"^https?://([^/:]+).*$", r"\1", uris[0]) if uris else "?"
    fields = {}
    for line in open(PIN, encoding="utf-8").read().splitlines():
        k, sep, v = line.partition(":")
        if sep and k.strip() != "Explanation":
            fields[k.strip()] = v.strip()
    # The Package line of the pin names the generation of the modules: zcs-ng-* (before the renaming), fluid-ng-* (the
    # renaming's archive), or both during the transition (the transition packages keep the old name).
    pkgs_ok = fields.get("Package") in ("zimbra-* zcs-ng-*", "zimbra-* fluid-ng-*", "zimbra-* fluid-ng-* zcs-ng-*", "zimbra-* zcs-ng-* fluid-ng-*")
    want = dict(fields, **{"Pin": "origin " + host, "Pin-Priority": "1001"})
    note("4 pin", pkgs_ok and fields == want, ", ".join("%s: %s" % kv for kv in fields.items()))


def check_update(uris):
    rc, out = run(["apt-get", "update"])
    ours = [l for l in out.splitlines() if re.match(r"^(W|E|Err)", l) and any(u in l for u in uris)]
    signature = [l for l in out.splitlines() if SIGNATURE_WORDS.search(l)]
    others = [l for l in out.splitlines() if re.match(r"^(W|E):", l) and l not in ours and l not in signature]
    note("5 apt-get update", rc == 0 and not ours and not signature,
         "code %d ; sur notre source : %s ; signatures : %s" % (rc, "; ".join(ours)[:200] or "rien", "; ".join(signature)[:200] or "rien"))
    for l in others[:5]:
        info("autre avertissement : " + l[:160])


def check_in_use(mode, uris, codename):
    rc, out = run(["apt-cache", "policy"])
    component = MODES[mode]["component"]
    want = uris if mode == "fluid-ng" else [u for u in uris if u.endswith("/1010")]
    missing = [u for u in want if " %s %s/%s " % (u.rstrip("/"), codename, component) not in out]
    zimbra = sorted(set(re.findall(r"https?://[^ ]*zimbra\.com[^ ]*", out)))
    release = mode != "fluid-ng" or "o=zcs-ng," in out
    note("6 source en service", not missing and not zimbra and release,
         "absente : %s ; adresses zimbra.com : %s ; Origin zcs-ng : %s" % (
             ", ".join(missing) or "aucune", ", ".join(zimbra) or "aucune", "oui" if release else "NON"))


def installed_packages():
    rc, out = run(["dpkg-query", "-W", "-f=${Package} ${Version} ${db:Status-Abbrev}\n", "zimbra-*", "zcs-ng-*", "fluid-ng-*"])
    return {p: v for p, v, s in (l.split(None, 2) for l in out.splitlines() if len(l.split(None, 2)) == 3) if s.startswith("ii")}


def policy(packages):
    """{package: {installed, candidate, versions: {version: (priority, [origins])}}} from apt-cache policy."""
    rc, out = run(["apt-cache", "policy"] + sorted(packages))
    table, cur, ver = {}, None, None
    for line in out.splitlines():
        m = re.match(r"^(\S+):$", line)
        if m:
            cur, ver = table.setdefault(m.group(1), {"installed": None, "candidate": None, "versions": {}}), None
            continue
        if cur is None:
            continue
        m = re.match(r"^\s+(Installed|Candidate): (\S+)$", line)
        if m:
            cur[m.group(1).lower()] = m.group(2)
            continue
        m = re.match(r"^ (?:\*\*\*|   ) (\S+) (-?\d+)$", line)
        if m:
            ver = m.group(1)
            cur["versions"][ver] = (int(m.group(2)), [])
            continue
        m = re.match(r"^ {8}(-?\d+) (.+)$", line)
        if m and ver:
            cur["versions"][ver][1].append(m.group(2))
    return table


def check_packages(mode, uris):
    pkgs = installed_packages()
    if not pkgs:
        note("7 paquets", False, "aucun paquet zimbra-*, fluid-ng-* ni zcs-ng-* installé")
        return
    table = policy(pkgs)
    ours = {p for p, v in pkgs.items() if OURS_VERSION.search(v)}
    theirs = sorted(set(pkgs) - ours)
    taken = [p for p in sorted(ours) if table.get(p, {}).get("candidate") not in (pkgs[p], None)
             and not OURS_VERSION.search(table[p]["candidate"] or "")]
    if mode == "fluid-ng":
        held = ga_list()

        def from_us(p, v):
            prio, origins = table.get(p, {}).get("versions", {}).get(v, (None, []))
            wanted = (1001, 1002) if held.get(p) == v else (1001,)
            return prio in wanted and any(o.split()[0].rstrip("/") in [u.rstrip("/") for u in uris] for o in origins)
        absent = [p for p in sorted(ours) if not from_us(p, pkgs[p])]
        # Every name, none left out: the list is what an administrator acts on (Zimbra 8.7's leftovers on an old server).
        note("7 paquets", not theirs and not absent and not taken,
             "%d à nous ; hors de notre dépôt ou sans 1001 : %s ; d'ailleurs : %s ; candidat d'ailleurs : %s" % (
                 len(ours), ", ".join(absent) or "aucun", ", ".join(theirs) or "aucun", ", ".join(taken) or "aucun"))
    else:
        note("7 paquets", not taken,
             "%d à nous, %d de Zimbra (tiers) ; un des nôtres dont le candidat vient du miroir de Zimbra : %s" % (
                 len(ours), len(theirs), ", ".join("%s %s" % (p, table[p]["candidate"]) for p in taken) or "aucun"))


def ga_list():
    """{package: version} of the installed GA, as fluid-ng-installer wrote it; empty without the list."""
    try:
        return dict(l.split()[:2] for l in open(GA_LIST) if len(l.split()) >= 2)
    except OSError:
        return {}


def check_ga():
    held = ga_list()
    if not any(os.path.exists(d) for d in ("/root/fluid-ng-installer", "/root/zcs-ng-installer")):
        note("9 paquets de la GA", True, "pas posé par fluid-ng-installer : rien à tenir")
        return
    if not held and not any(p.startswith("zimbra-") for p in installed_packages()):
        # The office machine (ROLE=office): the installer's directory, but no Zimbra, hence no GA and no list. The
        # test is on dpkg, not on /opt/zimbra, which can outlive a removal.
        note("9 paquets de la GA", True, "aucun paquet zimbra-* installé (la machine office) : pas de GA, rien à tenir")
        return
    if not held:
        note("9 paquets de la GA", False, "%s absent : « fluid-ng-installer configure » le prend dans ARCHIVE" % GA_LIST)
        return
    if not os.path.isfile(GA_PIN):
        note("9 paquets de la GA", False, "%s absent : « fluid-ng-installer configure » le pose" % GA_PIN)
        return
    pkgs = installed_packages()
    table = policy(held)
    off = []
    for p, v in sorted(held.items()):
        row = table.get(p, {})
        prio = row.get("versions", {}).get(v, (None, []))[0]
        if pkgs.get(p) != v or row.get("candidate") != v or prio != 1002:
            off.append("%s (installé %s, candidat %s, priorité %s)" % (p, pkgs.get(p, "absent"), row.get("candidate"), prio))
    note("9 paquets de la GA", not off, "%d tenus à leur version installée, en 1002 ; en défaut : %s" % (
        len(held) - len(off), "; ".join(off[:5]) or "aucun"))


def check_dist_upgrade():
    rc, out = run(["apt-get", "-s", "dist-upgrade"])
    pkgs = installed_packages()
    replaced, removed, others = [], [], 0
    # The packages apt would take down: those of ours are named, every one (the installer aligns them, or says why not).
    lowered, block = [], False
    for line in out.splitlines():
        if line.startswith("The following packages will be DOWNGRADED"):
            block = True
            continue
        if block and line.startswith("  "):
            lowered += [n for n in line.split() if n.startswith(("zimbra-", "zcs-ng-"))]
            continue
        block = False
    for line in out.splitlines():
        m = re.match(r"^Inst (\S+) (?:\[(\S+)\] )?\((\S+) ", line)
        if m:
            name, new = m.group(1), m.group(3)
            if name.startswith(("zimbra-", "zcs-ng-")):
                if OURS_VERSION.search(pkgs.get(name, "") or "") and not OURS_VERSION.search(new):
                    replaced.append("%s %s → %s" % (name, pkgs[name], new))
            else:
                others += 1
        m = re.match(r"^Remv (\S+)", line)
        if m and m.group(1).startswith(("zimbra-", "zcs-ng-")):
            removed.append(m.group(1))
    note("8 apt-get -s dist-upgrade", rc == 0 and not replaced and not removed and not lowered,
         "code %d ; des nôtres remplacés par d'ailleurs : %s ; retirés : %s ; descendus : %s ; autres mises à jour "
         "proposées : %d" % (rc, "; ".join(replaced[:5]) or "aucun", ", ".join(removed[:5]) or "aucun",
                             ", ".join(lowered) or "aucun", others))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--mode", choices=sorted(MODES), help="mode attendu (par défaut : lu dans la source)")
    ap.add_argument("--sans-update", action="store_true", help="ne pas lancer apt-get update")
    # For the essays only (outils/depot/essais): a throwaway key.
    ap.add_argument("--empreinte", help=argparse.SUPPRESS)
    ap.add_argument("--accepter-http", action="store_true",
                    help="dépôt d'essai interne servi en http (apt vérifie toujours les signatures)")
    args = ap.parse_args()
    if os.geteuid() != 0:
        raise SystemExit("à lancer en root (sudo)")
    codename = dict(l.strip().split("=", 1) for l in open("/etc/os-release") if "=" in l).get("VERSION_CODENAME", "").strip('"')
    mode = args.mode
    if not mode and os.path.isfile(SOURCE):
        mode = "fluid-ng" if stanza(SOURCE)[0].get("Components") == "main" else "miroir-zimbra"
    mode = mode or "fluid-ng"
    print("dépôt apt de fluid-ng, mode %s%s, %s" % (mode, "" if args.mode else " (lu dans la source)", codename))
    uris, keyring = check_source(mode, codename, args.accepter_http)
    uris = uris or []
    check_key(mode, keyring, (args.empreinte or MODES[mode]["primary"]).replace(" ", "").upper())
    check_no_zimbra()
    check_pin(mode, uris)
    if not args.sans_update:
        check_update(uris)
    check_in_use(mode, uris, codename)
    check_packages(mode, uris)
    check_dist_upgrade()
    check_ga()
    print("\ndépôt apt : %d OK, %d ÉCHEC" % (results.count(True), results.count(False)))
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
