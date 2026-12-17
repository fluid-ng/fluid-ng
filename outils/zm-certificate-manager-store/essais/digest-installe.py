#!/usr/bin/env python3
"""Control of zm-certificate-manager-store 0001 on the INSTALLED extension (GA 93 VM test sheet).

DigestRegex.java of the ga93-essai branch compiles its own two regexes, so it passes on any GA; this one reads the
class the packages installed. InstallCert.class, in the jar of /opt/zimbra/lib/ext/com_zimbra_cert_manager, holds the
digest check's regex as a string constant: « [a-zA-z0-9]* » without 0001 (DIFF, rc 1), « [A-Za-z0-9]* » with it and
the other gone (PASS, rc 0). Read only.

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
        print("DIFF  %s in %d jar(s) of %s, 1 expected" % (CLASS, len(found), ext))
        return 1
    jar, data = found[0]
    typo, fixed = data.count(TYPO), data.count(FIXED)
    print("%s, %s: \"%s\" × %d, \"%s\" × %d" % (jar.name, CLASS, TYPO.decode(), typo, FIXED.decode(), fixed))
    if typo == 0 and fixed >= 1:
        print("PASS  the installed InstallCert admits only [A-Za-z0-9] in the digest")
        return 0
    if typo:
        print("DIFF  the installed InstallCert keeps the class [a-zA-z0-9] (without 0001)")
        return 1
    print("DIFF  neither class in the installed InstallCert")
    return 1


if __name__ == "__main__":
    sys.exit(main())
