#!/usr/bin/env python3
"""Witness of zm-certificate-manager-store 0001 on the INSTALLED extension (GA 93 VM test sheet).

DigestRegex.java of the ga93-essai branch compiles its own two regexes, so it passes on any GA; this one reads the
class the packages installed. InstallCert.class, in the jar of /opt/zimbra/lib/ext/com_zimbra_cert_manager, holds the
digest check's regex as a string constant: « [a-zA-z0-9]* » without 0001 (ÉCART, rc 1), « [A-Za-z0-9]* » with it and
the other gone (CONFORME, rc 0). Read only.

  python3 -I digest-installe.py [<root>]        (default /: the installed system)
"""
import pathlib
import sys
import zipfile

CLASS = "com/zimbra/cert/InstallCert.class"
TYPO = b"[a-zA-z0-9]*"
FIXED = b"[A-Za-z0-9]*"


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/")
    ext = root / "opt/zimbra/lib/ext/com_zimbra_cert_manager"
    found = []
    for jar in sorted(ext.glob("*.jar")):
        with zipfile.ZipFile(jar) as z:
            if CLASS in z.namelist():
                found.append((jar, z.read(CLASS)))
    if len(found) != 1:
        print("ÉCART     %s dans %d jar(s) de %s, 1 attendu" % (CLASS, len(found), ext))
        return 1
    jar, data = found[0]
    typo, fixed = data.count(TYPO), data.count(FIXED)
    print("%s, %s : « %s » × %d, « %s » × %d" % (jar.name, CLASS, TYPO.decode(), typo, FIXED.decode(), fixed))
    if typo == 0 and fixed >= 1:
        print("CONFORME  InstallCert installé n'admet que [A-Za-z0-9] dans le digest")
        return 0
    if typo:
        print("ÉCART     InstallCert installé garde la classe [a-zA-z0-9] (sans 0001)")
        return 1
    print("ÉCART     ni l'une ni l'autre classe dans InstallCert installé")
    return 1


if __name__ == "__main__":
    sys.exit(main())
