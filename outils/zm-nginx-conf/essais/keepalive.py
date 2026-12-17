#!/usr/bin/env python3
"""Test of zm-nginx-conf 0011 without nginx: every upstream block of the templates that leads to mailboxd says
"keepalive 0;", and every other block is a known one.

Usage: keepalive.py <conf/nginx of a zm-nginx-conf tree>

Since nginx 1.29.7 an upstream block without a keepalive directive keeps idle connections to its servers. A block
leads to mailboxd when it uses zmauth, zmauth_zx or zmauth_admin. Some blocks are written only when an LDAP attribute
asks for them: their lines start with a ${web.*.upstream.disable} variable, which ProxyConfGen renders as "#" or as
nothing. Their "keepalive 0;" must carry the same variable, so that it is written with the block.

A block without zmauth fails unless it is in KNOWN, with the reason it keeps the nginx default: a new block must be
classified, as leading to mailboxd (zmauth and keepalive 0) or as known. Blocks that ProxyConfGen writes whole from a
variable (${web.upstream.chat}, ${web.upstream.onlyoffice.docservice}, ...) are not in the templates: this test does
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
        "Zimbra Docs (port 9980), not mailboxd: no route lookup, so not the 500; "
        "the default keepalive of 1.30 is not tried there (no docs server on our VMs)",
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
                print("known  %s: without zmauth, %s" % (where, KNOWN[key]))
            else:
                unknown += 1
                print("FAIL   %s: without zmauth and not in the list of known blocks: to mailboxd, zmauth and "
                      "keepalive 0; otherwise, add it to KNOWN with its reason" % where)
            continue
        mailboxd += 1
        want = (flag + " " if flag else " ") + "keepalive 0;"
        if want.strip() in [d.strip() for d in directives]:
            print("OK     %s: zmauth, keepalive 0" % where)
        else:
            print("FAIL   %s: zmauth without \"%s\"" % (where, want.strip()))
            failed += 1
for template, name in sorted(set(KNOWN) - seen):
    print("note   %s %s: known block missing from the templates" % (template, name))
print("blocks to mailboxd: %d, without keepalive 0: %d" % (mailboxd, failed))
print("blocks without zmauth: %d known, %d unknown" % (known, unknown))
sys.exit(1 if failed or unknown or not mailboxd else 0)
