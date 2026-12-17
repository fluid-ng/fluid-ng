#!/usr/bin/env python3
"""Witness of zm-oauth-social 0001 (CVE-2026-93631) on the INSTALLED extension, or on an unpacked zimbra-store.

0001 lives in the extension's own jar, /opt/zimbra/lib/ext/zm-oauth-social/zmoauthsocial.jar: the new class
OAuth2StateNonces, and in OAuth2ResourceUtilities the refusal « The authorization was not started by this session. ».
Without 0001 neither is there (ÉCART, rc 1); with it both are (CONFORME, rc 0). The common jar,
/opt/zimbra/lib/ext-common/zm-oauth-social-common.jar, must hold neither class: mailboxd asks it first (lib/ext-common
is the parent of the extensions' class loader), so a copy there would be the one in use. Read only. The behaviour
itself is tried by rappel-oauth.py, on a throwaway VM.

  python3 -I nonce-installe.py [<root>]        (default /: the installed system)
"""
import pathlib
import sys
import zipfile

NONCES = "com/zimbra/oauth/utilities/OAuth2StateNonces.class"
UTILS = "com/zimbra/oauth/utilities/OAuth2ResourceUtilities.class"
REFUSAL = b"The authorization was not started by this session."


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/")
    jar = root / "opt/zimbra/lib/ext/zm-oauth-social/zmoauthsocial.jar"
    common = root / "opt/zimbra/lib/ext-common/zm-oauth-social-common.jar"
    if not jar.is_file():
        print("ÉCART     %s absent" % jar)
        return 1
    with zipfile.ZipFile(jar) as z:
        names = set(z.namelist())
        nonces = NONCES in names
        refusal = UTILS in names and REFUSAL in z.read(UTILS)
    shadowed = []
    if common.is_file():
        with zipfile.ZipFile(common) as z:
            shadowed = [c.rsplit("/", 1)[1] for c in (NONCES, UTILS) if c in z.namelist()]
    print("%s : OAuth2StateNonces %s, refus de 0001 dans OAuth2ResourceUtilities %s ; jar commun : %s" % (
        jar.name, "présente" if nonces else "absente", "présent" if refusal else "absent",
        "absent" if not common.is_file() else (", ".join(shadowed) if shadowed else "sans ces classes")))
    if shadowed:
        print("ÉCART     le jar commun, chargé d'abord, porte %s" % ", ".join(shadowed))
        return 1
    if nonces and refusal:
        print("CONFORME  le rappel OAuth installé n'est accepté que dans la session qui l'a lancé (0001)")
        return 0
    if not nonces and not refusal:
        print("ÉCART     zm-oauth-social installé sans 0001")
        return 1
    print("ÉCART     0001 à moitié : une seule des deux marques")
    return 1


if __name__ == "__main__":
    sys.exit(main())
