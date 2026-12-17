#!/bin/bash
# Essay of zm-jython 0001: the services of a server are those of the last answer of zmprov gs. A service taken out of LDAP
# is stopped for zmconfigd at its next load; the others stay; a failed read, an empty one and an answer without
# zimbraServiceEnabled leave the services as they are. The real Jython of the build (2.5.2) runs the real jylibs of the tree; only
# `commands` (zmprov) and `logmsg` are replaced.
#   outils/zm-jython/essais/services-retires.sh <zm-jython git tree> <jython-standalone jar> [revision, default HEAD]
# Needs java (the build container has it). Red on the series without 0001 (HEAD~1), green with it. Writes in a
# temporary directory only.
set -u
Z=$(cd "${1:?zm-jython tree}" && pwd); JAR=$(cd "$(dirname "${2:?jython jar}")" && pwd)/$(basename "$2"); REV=${3:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/jylibs"
for f in config.py serverconfig.py; do git -C "$Z" show "$REV:jylibs/$f" > "$T/jylibs/$f" || { echo "ÉCHEC: $f absent de $REV"; exit 1; }; done
cat > "$T/jylibs/logmsg.py" <<'PY'
class Log:
	@staticmethod
	def logMsg(level, msg):
		pass
PY
cat > "$T/jylibs/commands.py" <<'PY'
# zmprov gs <host>: the answer is set by the case before each load
class Entry:
	def __init__(self, k, v): self.k, self.v = k, v
	def getKey(self): return self.k
	def getValue(self): return self.v
class GS:
	desc = "Server config"
	def __init__(self): self.rc = 0; self.services = []; self.output = []; self.status = 0
	def execute(self, args):
		self.output = []
		if self.services: self.output.append(Entry("zimbraServiceEnabled", self.services))
		self.output.append(Entry("zimbraServiceHostname", "mta.essai"))
		return self.rc
gs = GS()
commands = {"gs": gs}
PY
cat > "$T/essai.py" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import commands, serverconfig
nb = 0; ko = 0
def t(name, cond):
	global nb, ko
	nb += 1
	if cond: print "ok    " + name
	else:
		ko += 1; print "FAIL " + name
c = serverconfig.ServerConfig()
commands.gs.services = ["mailbox", "mta", "cbpolicyd"]
c.load("h")
t("first load: cbpolicyd, mailbox, mailboxd, mta and sasl are running", c.getServices("cbpolicyd") and c.getServices("mailbox") and c.getServices("mailboxd") and c.getServices("mta") and c.getServices("sasl"))
commands.gs.services = ["mailbox", "mta"]
c.load("h")
t("cbpolicyd taken out of LDAP: stopped at the next load", not c.getServices("cbpolicyd"))
t("the others are still running (mailbox, mailboxd, mta, sasl)", c.getServices("mailbox") and c.getServices("mailboxd") and c.getServices("mta") and c.getServices("sasl"))
commands.gs.services = ["mailbox", "mta", "cbpolicyd"]
c.load("h")
t("put back: running again", c.getServices("cbpolicyd"))
# zmprov fails: nothing is forgotten (a failed read must not stop the services)
commands.gs.rc = 1
commands.gs.services = ["mailbox"]
r = c.load("h")
t("zmprov fails: load gives up and keeps the services it had", r is None and c.getServices("cbpolicyd") and c.getServices("mta"))
commands.gs.rc = 0
# an answer without zimbraServiceEnabled (a partial read): the same
class NoSvc:
	desc = "Server config"; status = 0
	def __init__(self): self.output = [commands.Entry("zimbraServiceHostname", "mta.essai")]
	def execute(self, a): return 0
commands.commands["gs"] = NoSvc()
r = c.load("h")
t("answer without zimbraServiceEnabled: the services it had are kept", c.getServices("cbpolicyd") and c.getServices("mta"))
# an empty answer: the same
commands.gs.services = []
commands.gs.output = []
class Empty:
	desc = "Server config"; status = 0; output = []
	def execute(self, a): return 0
commands.commands["gs"] = Empty()
r = c.load("h")
t("empty answer: load gives up and keeps the services it had", r is None and c.getServices("cbpolicyd"))
print "services-retires : %d ok, %d FAIL" % (nb - ko, ko)
sys.exit(ko)
PY
java -jar "$JAR" "$T/essai.py" "$T/jylibs"
