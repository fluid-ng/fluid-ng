#!/usr/bin/env python3
"""Essay of keepalive.py itself: the templates of the series pass, and each altered copy fails as it should.

Usage: keepalive-essai.py <conf/nginx of a zm-nginx-conf tree with the series>

Cases: the series as is; an unknown block without zmauth; a block to mailboxd without "keepalive 0;"; a conditional
block whose "keepalive 0;" lost its ${...disable} variable; the known block gone from the templates.
"""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
    sys.exit(__doc__.split("\n\n")[1])
SRC = sys.argv[1]
KEEPALIVE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "keepalive.py")
WEB = "nginx.conf.web.template"
LOGIN = "    ${web.login.upstream.disable}    keepalive 0;\n"
ok = ko = 0


def run(alter):
    """Copy the templates, apply alter(dir), run keepalive.py: (code, output)."""
    with tempfile.TemporaryDirectory() as d:
        for f in glob.glob(os.path.join(SRC, "*.template")):
            shutil.copy(f, d)
        alter(d)
        p = subprocess.run([sys.executable, "-I", KEEPALIVE, d], capture_output=True, text=True)
        return p.returncode, p.stdout + p.stderr


def edit(d, name, old, new, count):
    """Replace old by new in template name, which must hold old exactly count times."""
    path = os.path.join(d, name)
    t = open(path, encoding="utf-8").read()
    if t.count(old) != count:
        raise SystemExit("%s : « %s » %d fois au lieu de %d" % (name, old.strip(), t.count(old), count))
    open(path, "w", encoding="utf-8").write(t.replace(old, new, 1))


def unknown_block(d):
    with open(os.path.join(d, "nginx.conf.essai.template"), "w", encoding="utf-8") as f:
        f.write("upstream essai_inconnu\n{\n    server 127.0.0.1:9999;\n}\n")


def check(label, alter, code, *patterns):
    global ok, ko
    rc, out = run(alter)
    good = rc == code and all(re.search(p, out, re.M) for p in patterns)
    print("%s %s (code %d)" % ("CONFORME " if good else "ÉCART    ", label, rc))
    if good:
        ok += 1
    else:
        ko += 1
        print("  " + out.strip().replace("\n", "\n  "))


check("la série : 12 blocs vers mailboxd avec keepalive 0, un bloc connu sans zmauth",
      lambda d: None, 0,
      r"^blocs vers mailboxd : 12, sans keepalive 0 : 0$", r"^blocs sans zmauth : 1 connu\(s\), 0 inconnu\(s\)$",
      r"^connu  nginx\.conf\.docs\.upstream\.template:\d+ docs-\$\{server_id\} : ")
check("un bloc inconnu sans zmauth : ÉCHEC",
      unknown_block, 1,
      r"^ÉCHEC  nginx\.conf\.essai\.template:1 essai_inconnu : sans zmauth et hors de la liste",
      r"^blocs sans zmauth : 1 connu\(s\), 1 inconnu\(s\)$")
check("un bloc vers mailboxd sans keepalive 0 (login) : ÉCHEC",
      lambda d: edit(d, WEB, LOGIN, "", 2), 1,
      r"^ÉCHEC  nginx\.conf\.web\.template:\d+ \$\{web\.login\.upstream\.disable\} \$\{web\.login\.upstream\.name\} : ",
      r"^blocs vers mailboxd : 12, sans keepalive 0 : 1$")
check("un keepalive 0 sans la variable de son bloc (login) : ÉCHEC",
      lambda d: edit(d, WEB, LOGIN, "        keepalive 0;\n", 2), 1,
      r"^ÉCHEC  nginx\.conf\.web\.template:\d+ \$\{web\.login\.upstream\.disable\} \$\{web\.login\.upstream\.name\} : ",
      r"^blocs vers mailboxd : 12, sans keepalive 0 : 1$")
check("le bloc connu absent des gabarits : dit, sans échec",
      lambda d: os.remove(os.path.join(d, "nginx.conf.docs.upstream.template")), 0,
      r"^note   nginx\.conf\.docs\.upstream\.template docs-\$\{server_id\} : bloc connu absent",
      r"^blocs sans zmauth : 0 connu\(s\), 0 inconnu\(s\)$")
print("%d CONFORME, %d ÉCART" % (ok, ko))
sys.exit(1 if ko else 0)
