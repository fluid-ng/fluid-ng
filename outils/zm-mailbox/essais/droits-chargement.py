#!/usr/bin/env python3
"""LOADING test of the rights: no setAttrs right may list a forbidden attribute.

This is the check mailboxd makes at startup, which admin-delegue-groupe.py cannot reach: that test calls
the admin SOAP, so it needs a mailboxd ALREADY started - it never sees a failure AT startup. Now RightManager
loads all the right definitions at startup; for a right `type="setAttrs"`, AttrRight.addAttr calls
HardRules.checkForbiddenAttr on each attribute, and a forbidden attribute makes the loading fail there, so the
startup too (Jetty goes down, "permission denied: delegated admin is not allowed to modify <attr>").

This test models that check WITHOUT mailboxd: it reads the forbidden set in HardRules.java (the source of
truth) and walks all the shipped rights (store-conf/conf/rights/*.xml). It reports every forbidden attribute
present in a setAttrs right - what the startup would refuse. The `getAttrs` rights (read) are not concerned:
addAttr does not call the check there.

  python3 -I droits-chargement.py [<zm-mailbox tree> | <directory of installed rights>]

Two modes:
- TREE: it is given a zm-mailbox tree. The forbidden set is read in HardRules.java (the source of truth), the
  rights in store-conf/conf/rights. This is the CI use, on the built tree, before making a GA of it: it spots
  zimbraIsAdminGroup listed in a setAttrs right, which 0031 removes.
- INSTALLED: without an argument (default /opt/zimbra/conf/rights) or with a rights directory. On a VM,
  HardRules is compiled (not a file), so the forbidden set is taken as KNOWN: zimbraIsAdminAccount and
  zimbraIsAdminGroup (after 0031). On a fixed target: PASS. On a GA.7 control: DIFF, because GA.7 still lists
  the attribute in a setAttrs right (GA.7 does not forbid it, so mailboxd starts anyway: this is the state that
  0031 closes).

Exits 0 if no setAttrs right lists a forbidden attribute, 1 otherwise, naming the right and the attribute.
"""
import pathlib
import re
import sys

HARDRULES = "store/src/java/com/zimbra/cs/account/accesscontrol/HardRules.java"
ARBRE_RIGHTS = "store-conf/conf/rights"
# After 0031 (HardRules is compiled on a VM, it cannot be read there).
FORBIDDEN_CONNU = {"zimbraisadminaccount", "zimbraisadmingroup"}
DEFAUT_INSTALLE = "/opt/zimbra/conf/rights"


def forbidden_attrs(arbre):
    """The forbidden set, read in HardRules.java (forbiddenAttr.add(Provisioning.A_<name>...))."""
    text = (arbre / HARDRULES).read_text(encoding="utf-8")
    names = re.findall(r"forbiddenAttr\.add\(\s*Provisioning\.A_(\w+)\s*\.toLowerCase\(\)\s*\)", text)
    if not names:
        raise SystemExit("HardRules.java: no forbidden attribute found (unexpected format)")
    return {n.lower() for n in names}


def resolve(path):
    """-> (rights directory, forbidden set, mode name). Accepts a tree or a rights directory."""
    p = pathlib.Path(path).resolve()
    if (p / HARDRULES).exists() and (p / ARBRE_RIGHTS).is_dir():
        return p / ARBRE_RIGHTS, forbidden_attrs(p), "tree"
    for sous in ("", ARBRE_RIGHTS, "conf/rights", "rights"):
        d = p / sous if sous else p
        if d.is_dir() and list(d.glob("*.xml")):
            return d, set(FORBIDDEN_CONNU), "installed"
    raise SystemExit("%s: neither a zm-mailbox tree nor a rights directory (*.xml)" % p)


def setattrs_violations(rights_dir, forbidden):
    """For each right of type=setAttrs, the listed attributes that are forbidden."""
    viol = []
    for xml in sorted(rights_dir.glob("*.xml")):
        name, rtype = None, None
        for line in xml.read_text(encoding="utf-8").splitlines():
            m = re.search(r'<right\s+name="([^"]+)"[^>]*\btype="([^"]+)"', line)
            if m:
                name, rtype = m.group(1), m.group(2)
            if "</right>" in line:
                name, rtype = None, None
            a = re.search(r'<a\s+n="([^"]+)"', line)
            if a and rtype == "setAttrs" and a.group(1).lower() in forbidden:
                viol.append((xml.name, name, a.group(1)))
    return viol


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAUT_INSTALLE
    rights_dir, forbidden, mode = resolve(path)
    print("mode %s (%s) ; forbidden attributes: %s" % (mode, rights_dir, ", ".join(sorted(forbidden))))
    viol = setattrs_violations(rights_dir, forbidden)
    if not viol:
        print("PASS  no setAttrs right lists a forbidden attribute ; mailboxd would load the rights")
        return 0
    print("DIFF  %d setAttrs right(s) list a forbidden attribute (mailboxd would NOT start):" % len(viol))
    for fichier, droit, attr in viol:
        print("  %s : right \"%s\" lists \"%s\"" % (fichier, droit, attr))
    return 1


if __name__ == "__main__":
    sys.exit(main())
