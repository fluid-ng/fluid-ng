#!/usr/bin/env python3
"""Essay of zm-nginx-conf 0011 without nginx: every upstream block of the templates that leads to mailboxd says
"keepalive 0;", and every other block is a known one.

Usage: keepalive.py <conf/nginx of a zm-nginx-conf tree>

Since nginx 1.29.7 an upstream block without a keepalive directive keeps idle connections to its servers. A block
leads to mailboxd when it uses zmauth, zmauth_zx or zmauth_admin. Some blocks are written only when an LDAP attribute
asks for them: their lines start with a ${web.*.upstream.disable} variable, which ProxyConfGen renders as "#" or as
nothing. Their "keepalive 0;" must carry the same variable, so that it is written with the block.

A block without zmauth fails unless it is in KNOWN, with the reason it keeps the nginx default: a new block must be
classified, as leading to mailboxd (zmauth and keepalive 0) or as known. Blocks that ProxyConfGen writes whole from a
variable (${web.upstream.chat}, ${web.upstream.onlyoffice.docservice}, ...) are not in the templates: this essay does
not see them.
"""
import glob
import os
import re
import sys

if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
    sys.exit(__doc__.split("\n\n")[1])

# Blocks without zmauth, by template and name, with the reason they keep the nginx 1.30 default.
KNOWN = {
    ("nginx.conf.docs.upstream.template", "docs-${server_id}"):
        "Zimbra Docs (port 9980), pas mailboxd : pas de recherche de route, donc pas le 500 ; "
        "le keepalive par défaut de la 1.30 n'y est pas essayé (aucun serveur docs sur nos VM)",
}

# An optional ${...disable} variable, then the directive.
PREFIX = r"^\s*(\$\{[\w.]+\.disable\}\s*)?"
START = re.compile(PREFIX + r"upstream\s+(\S+)")
END = re.compile(PREFIX + r"\}")
failed = mailboxd = known = unknown = 0
seen = set()
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.template"))):
    lines = open(path, encoding="utf-8").read().splitlines()
    i = 0
    while i < len(lines):
        m = START.match(lines[i])
        if not m:
            i += 1
            continue
        flag, name, first = (m.group(1) or "").strip(), m.group(2), i + 1
        body = []
        i += 1
        while i < len(lines) and not END.match(lines[i]):
            body.append(lines[i])
            i += 1
        where = "%s:%d %s%s" % (os.path.basename(path), first, flag + " " if flag else "", name)
        # Each body line with its own variable, the "{" line left out.
        directives = [(b.group(1) or "").strip() + " " + b.group(2) for b in
                      (re.match(PREFIX + r"(.*\S)", line) for line in body) if b and b.group(2) != "{"]
        if not any(re.search(r" zmauth(_zx|_admin)?;$", d) for d in directives):
            key = (os.path.basename(path), name)
            if key in KNOWN:
                seen.add(key)
                known += 1
                print("connu  %s : sans zmauth, %s" % (where, KNOWN[key]))
            else:
                unknown += 1
                print("ÉCHEC  %s : sans zmauth et hors de la liste des blocs connus : vers mailboxd, zmauth et "
                      "keepalive 0 ; sinon, l'ajouter à KNOWN avec sa raison" % where)
            continue
        mailboxd += 1
        want = (flag + " " if flag else " ") + "keepalive 0;"
        if want.strip() in [d.strip() for d in directives]:
            print("OK     %s : zmauth, keepalive 0" % where)
        else:
            print("ÉCHEC  %s : zmauth sans « %s »" % (where, want.strip()))
            failed += 1
for template, name in sorted(set(KNOWN) - seen):
    print("note   %s %s : bloc connu absent des gabarits" % (template, name))
print("blocs vers mailboxd : %d, sans keepalive 0 : %d" % (mailboxd, failed))
print("blocs sans zmauth : %d connu(s), %d inconnu(s)" % (known, unknown))
sys.exit(1 if failed or unknown or not mailboxd else 0)
