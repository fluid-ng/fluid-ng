#!/usr/bin/env python3
"""Tests of the third-party packages our recipe patches change, run as root on an installed server.

    sudo python3 -I essais/tiers.py <versions.def> [--rapport tiers.json] [--groupes curl,nginx] [--sans-comptes]
                                    [--planter]

<versions.def> is the one of the packages series the archive was built from (sources/packages/<version>,
applied): every expected version is read there, none is written here. Each package is used, not only
asked its version: a TLS handshake through our OpenSSL, EICAR found by clamd inside a RAR, a set and a get
on memcached, a stored procedure in MariaDB, a mail delivered by Postfix, a search in OpenLDAP...

Nothing is changed for good. Files go to a private temporary directory, removed at the end. The memcached
key, the MariaDB database and the test account (Postfix delivery; none with --sans-comptes) are deleted
whatever happens. Passwords (MariaDB, LDAP, Java truststore) go from localconfig to a 0600 file or to the
environment of one command: never on a command line, never printed.

D2 creates a stored procedure. It runs on our build of zimbra-mariadb (packages 0025): when the version has no
+zcsng, D2 does not run and reports ALERTE, unless --planter.
"""

import argparse
import glob
import imaplib
import os
import pwd
import re
import secrets
import shlex
import shutil
import smtplib
import socket
import ssl
import stat
import struct
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
import zlib
from email.message import EmailMessage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import Fail, Skip, Suite, Warn, fatal, request, resolve, tls_context  # noqa: E402

ZIMBRA = "/opt/zimbra"
COMMON = ZIMBRA + "/common"
LIB = COMMON + "/lib"
CA = ZIMBRA + "/conf/ca/ca.pem"
JAVA_HOME = LIB + "/jvm/java"
NGINX = COMMON + "/sbin/nginx"
PERL5LIB = LIB + "/perl5/x86_64-linux-gnu-thread-multi:" + LIB + "/perl5"

suite = Suite("fluid-ng, essais des paquets tiers")

# Source package -> versions.def variable: the packages our patches 0008 to 0028 change.
PACKAGES = {
    "zimbra-openssl": "OPENSSL_VERSION",
    "zimbra-curl": "CURL_VERSION",
    "zimbra-clamav": "CLAMAV_VERSION",
    "zimbra-clamav-db": "CLAMAV_DB_VERSION",
    "zimbra-unbound": "UNBOUND_VERSION",
    "zimbra-libevent": "LIBEVENT_VERSION",
    "zimbra-memcached": "MEMCACHED_VERSION",
    "zimbra-zeromq": "ZMQ_VERSION",
    "zimbra-openjdk": "JDK_VERSION",
    "zimbra-jetty-distribution": "JETTY_DISTRIBUTION_VERSION",
    "zimbra-net-snmp": "SNMP_VERSION",
    "zimbra-libxml2": "XML_VERSION",
    "zimbra-aspell": "ASPELL_VERSION",
    "zimbra-postfix": "POSTFIX_VERSION",
    "zimbra-openldap": "LDAP_VERSION",
    "zimbra-mariadb": "MARIADB_VERSION",
    "zimbra-nginx": "NGINX_VERSION",
}
NEEDED_VARIABLES = sorted(set(PACKAGES.values()) | {"NSS_CERTDATA_DATE", "NSS_CERTDATA_VERSION"})

# Sonames that the upgrades replaced: nothing may still ask for them.
OLD_SONAMES = [
    (r"libxml2\.so\.2", "libxml2 2.15 (0021) : libxml2.so.16"),
    (r"libnetsnmp\w*\.so\.35", "net-snmp 5.9.5.2 (0019) : .so.45"),
    (r"lib(ldap|ldap_r|lber)-2\.4\.so\.2", "OpenLDAP 2.5"),
    (r"lib(ssl|crypto)\.so\.1\.(0\.0|1)", "OpenSSL 3"),
]
# Libraries the JDK asks for only to draw (AWT, sound): a server without X may lack them.
JDK_GRAPHICAL = re.compile(r"^lib(X\w*|xcb\w*|asound|GL\w*|gtk\w*|gdk\w*|cups|fontconfig|freetype)\.so")
SYSTEM_LIB_DIRS = ["/lib/x86_64-linux-gnu", "/usr/lib/x86_64-linux-gnu", "/lib64", "/usr/lib64", "/lib", "/usr/lib"]
EICAR = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$" + "EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"  # split: not a test file here


def run(cmd, user=None, stdin=None, env=None, timeout=300):
    """Runs a command (a list), as root or as another user, detached from the terminal as serveur.py's sh does
    (zmprov's line editing, its questions). Returns (code, stdout and stderr)."""
    if user:
        cmd = ["su", "-", user, "-c", shlex.join(cmd)]
    feed = {"input": stdin} if stdin is not None else {"stdin": subprocess.DEVNULL}
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env={**os.environ, **(env or {})},
                           start_new_session=True, **feed)
    except FileNotFoundError:
        return 127, "%s : introuvable" % cmd[0]
    except subprocess.TimeoutExpired:
        return 124, "%s : pas de réponse en %d s" % (cmd[0], timeout)
    return p.returncode, p.stdout + p.stderr


def need(path, what=None):
    if not os.path.exists(path):
        raise Skip("%s absent%s" % (path, " (%s)" % what if what else ""))
    return path


def read_versions(path):
    """NAME := value lines of a versions.def, with $(NAME) references expanded."""
    raw = {}
    for line in open(path, encoding="utf-8"):
        m = re.match(r"^([A-Za-z0-9_-]+)\s*:=\s*(.*?)\s*$", line)
        if m:
            raw[m.group(1)] = m.group(2)

    def expand(value, depth=0):
        if depth > 10:
            return value
        return re.sub(r"\$\(([A-Za-z0-9_-]+)\)", lambda m: expand(raw.get(m.group(1), ""), depth + 1), value)
    return {k: expand(v) for k, v in raw.items()}


def processes():
    """(pid, executable, command line) of every process."""
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        try:
            exe = os.readlink("/proc/%s/exe" % d)
            cmdline = open("/proc/%s/cmdline" % d, "rb").read().split(b"\0")
        except OSError:
            continue
        yield int(d), exe, [a.decode("utf-8", "replace") for a in cmdline if a]


def process(exe_path):
    for pid, exe, cmdline in processes():
        if exe == exe_path:
            return pid, cmdline
    return None, None


def maps(pid):
    try:
        return {line.split(None, 5)[5].strip() for line in open("/proc/%d/maps" % pid) if len(line.split(None, 5)) == 6}
    except OSError:
        return set()


# -- ELF -------------------------------------------------------------------------------------------

def elf_dynamic(path):
    """NEEDED, RUNPATH (or RPATH) and SONAME of a 64-bit little-endian ELF object, read from its dynamic
    section without loading it. None if the file is not one."""
    with open(path, "rb") as f:
        head = f.read(64)
        if len(head) < 64 or head[:4] != b"\x7fELF" or head[4] != 2 or head[5] != 1:
            return None
        if struct.unpack_from("<H", head, 16)[0] not in (2, 3):  # executable or shared object
            return None
        phoff = struct.unpack_from("<Q", head, 32)[0]
        phentsize, phnum = struct.unpack_from("<HH", head, 54)
        f.seek(phoff)
        table = f.read(phentsize * phnum)
        loads, dynamic = [], None
        for i in range(phnum):
            p_type, _, p_offset, p_vaddr, _, p_filesz, _, _ = struct.unpack_from("<IIQQQQQQ", table, i * phentsize)
            if p_type == 1:
                loads.append((p_vaddr, p_offset, p_filesz))
            elif p_type == 2:
                dynamic = (p_offset, p_filesz)
        if not dynamic:
            return None
        f.seek(dynamic[0])
        raw = f.read(dynamic[1])
        entries = []
        for i in range(0, len(raw) - 15, 16):
            tag, value = struct.unpack_from("<qQ", raw, i)
            if tag == 0:
                break
            entries.append((tag, value))
        strtab = next((v for t, v in entries if t == 5), None)
        strsz = next((v for t, v in entries if t == 10), 0)
        offset = next((o + strtab - va for va, o, size in loads if strtab is not None and va <= strtab < va + size), None)
        if offset is None:
            return None
        f.seek(offset)
        strings = f.read(strsz)

    def string(i):
        end = strings.find(b"\0", i)
        return strings[i:end if end >= 0 else None].decode("utf-8", "replace")
    out = {"needed": [], "runpath": [], "soname": None}
    for tag, value in entries:
        if tag == 1:
            out["needed"].append(string(value))
        elif tag in (15, 29):
            out["runpath"] += [d for d in string(value).split(":") if d]
        elif tag == 14:
            out["soname"] = string(value)
    return out


def elf_objects(root):
    """(path, dynamic section) of every ELF executable and shared object under root, links not followed."""
    for top, dirs, files in os.walk(root):
        for name in files:
            path = os.path.join(top, name)
            try:
                st = os.lstat(path)
                if not stat.S_ISREG(st.st_mode) or st.st_size < 64:
                    continue
                info = elf_dynamic(path)
            except OSError:
                continue
            if info:
                yield path, info


def system_libraries():
    """Names the dynamic loader finds without a RUNPATH: its cache, and the default directories."""
    names = set()
    code, out = run(["ldconfig", "-p"])
    if code == 0:
        names |= {m.group(1) for m in re.finditer(r"^\s*(\S+) \((?:[^)]*x86-64[^)]*)\)", out, re.M)}
    for d in SYSTEM_LIB_DIRS:
        try:
            names |= set(os.listdir(d))
        except OSError:
            pass
    return names


def resolves(path, info, name, system):
    origin = os.path.dirname(path)
    for d in info["runpath"]:
        d = d.replace("${ORIGIN}", origin).replace("$ORIGIN", origin)
        if os.path.exists(os.path.join(d, name)):
            return True
    return name in system


# -- tests: versions and libraries -----------------------------------------------------------------

@suite.test("V1", "versions", "Paquets installés : les versions de versions.def")
def installed_versions(ctx):
    code, out = run(["dpkg-query", "-W", "-f", "${Package}\t${source:Package}\t${Version}\t${db:Status-Abbrev}\n",
                     "zimbra-*"])
    rows = [line.split("\t") for line in out.splitlines() if line.count("\t") == 3]
    installed = [(p, s, v) for p, s, v, status in rows if status.startswith("ii")]
    if not installed:
        raise Skip("aucun paquet zimbra-* installé")
    bad, seen = [], set()
    for package, source, version in installed:
        variable = PACKAGES.get(source)
        if not variable:
            continue
        seen.add(source)
        if not version.startswith(ctx.versions[variable] + "-"):
            bad.append("%s %s (attendu %s)" % (package, version, ctx.versions[variable]))
    if bad:
        raise Fail(" ; ".join(bad))
    absent = sorted(set(PACKAGES) - seen)
    return "%d sources à la bonne version%s" % (len(seen), ", absentes : " + " ".join(absent) if absent else "")


@suite.test("B1", "bibliotheques", "Aucun binaire de /opt/zimbra/common ne demande un soname remplacé")
def old_sonames(ctx):
    need(COMMON)
    bad = []
    for path, info in ctx.elf():
        for name in info["needed"]:
            for pattern, why in OLD_SONAMES:
                if re.fullmatch(pattern, name):
                    bad.append("%s → %s (%s)" % (path[len(COMMON) + 1:], name, why))
    if bad:
        raise Fail("%d : %s" % (len(bad), " ; ".join(bad[:12]) + (" …" if len(bad) > 12 else "")))
    return "%d objets ELF lus" % len(ctx.elf())


@suite.test("B2", "bibliotheques", "Toutes les bibliothèques demandées se trouvent")
def unresolved(ctx):
    need(COMMON)
    system = system_libraries()
    missing, by_environment, jdk = [], [], 0
    for path, info in ctx.elf():
        for name in info["needed"]:
            if resolves(path, info, name, system):
                continue
            if path.startswith(LIB + "/jvm/") and JDK_GRAPHICAL.match(name):
                jdk += 1
            elif os.path.exists(os.path.join(LIB, name)):  # found only if LD_LIBRARY_PATH names it
                by_environment.append("%s → %s" % (path[len(COMMON) + 1:], name))
            else:
                missing.append("%s → %s" % (path[len(COMMON) + 1:], name))

    def some(items):
        return "%d : %s" % (len(items), " ; ".join(items[:12]) + (" …" if len(items) > 12 else ""))
    if missing:
        raise Fail("introuvables " + some(missing))
    if by_environment:
        raise Warn("dans %s mais sans RUNPATH qui y mène " % LIB + some(by_environment))
    return "rien d'introuvable%s" % (" (hors %d bibliothèques graphiques du JDK)" % jdk if jdk else "")


@suite.test("B3", "bibliotheques", "Aucun processus ne garde une bibliothèque remplacée")
def mapped_old(ctx):
    old, deleted = [], set()
    for pid, exe, cmdline in processes():
        names = maps(pid)
        comm = os.path.basename(exe)
        for path in names:
            if not path.startswith(ZIMBRA + "/"):
                continue
            if path.endswith("(deleted)"):
                deleted.add(comm)
            base = os.path.basename(path.split(" ")[0])
            if any(re.fullmatch(p + r"(\.\d+)*", base) for p, _ in OLD_SONAMES):
                old.append("%s (%d) : %s" % (comm, pid, base))
    if old:
        raise Fail(" ; ".join(sorted(set(old))[:10]))
    if deleted:
        raise Warn("fichiers remplacés encore chargés, redémarrer : " + ", ".join(sorted(deleted)))
    return "rien d'ancien en mémoire"


# -- OpenSSL, curl ---------------------------------------------------------------------------------

@suite.test("O1", "openssl", "openssl version")
def openssl_version(ctx):
    _, out = run([need(COMMON + "/bin/openssl"), "version"])
    if not out.startswith("OpenSSL %s " % ctx.versions["OPENSSL_VERSION"]):
        raise Fail(out.strip())
    return out.strip()


@suite.test("O2", "openssl", "Poignée de main TLS de notre openssl avec le proxy (443)")
def openssl_handshake(ctx):
    binary = need(COMMON + "/bin/openssl")
    need(NGINX, "proxy")
    args = [binary, "s_client", "-connect", "%s:443" % ctx.address, "-servername", ctx.host, "-brief"]
    args += ["-CAfile", CA] if os.path.exists(CA) else []
    args += ["-CApath", "/etc/ssl/certs"] if os.path.isdir("/etc/ssl/certs") else []
    code, out = run(args, stdin="", timeout=30)
    if "CONNECTION ESTABLISHED" not in out:
        raise Fail(out.strip()[-300:])
    protocol = re.search(r"Protocol version: (\S+)", out)
    verified = re.search(r"Verification: (.*)", out)
    detail = "%s, vérification : %s" % (protocol.group(1) if protocol else "?", verified.group(1).strip() if verified else "?")
    if verified and verified.group(1).strip() != "OK":
        raise Warn(detail)
    return detail


@suite.test("C1", "curl", "curl --version, lié à notre OpenSSL")
def curl_version(ctx):
    _, out = run([need(COMMON + "/bin/curl"), "--version"])
    first = out.splitlines()[0] if out else ""
    if not first.startswith("curl %s " % ctx.versions["CURL_VERSION"]):
        raise Fail(first)
    if "OpenSSL/%s" % ctx.versions["OPENSSL_VERSION"] not in first:
        raise Fail("pas lié à OpenSSL %s : %s" % (ctx.versions["OPENSSL_VERSION"], first))
    return first


@suite.test("C2", "curl", "Bundle de racines de curl : celui de NSS versions.def")
def curl_bundle(ctx):
    path = need(COMMON + "/share/curl/ca-bundle.crt")
    text = open(path, encoding="utf-8", errors="replace").read()
    count = text.count("-----BEGIN CERTIFICATE-----")
    ctx.bundle_count = count
    date = time.asctime(time.gmtime(int(ctx.versions["NSS_CERTDATA_DATE"])))
    if "Certificate data from Mozilla as of: %s GMT" % date not in text:
        found = re.search(r"Certificate data from Mozilla (.*)", text)
        raise Fail("données datées %r, attendu %s GMT" % (found.group(1) if found else None, date))
    if count < 100:
        raise Fail("%d racines seulement" % count)
    return "%d racines, NSS %s (%s)" % (count, ctx.versions["NSS_CERTDATA_VERSION"], date)


@suite.test("C3", "curl", "curl en HTTPS vers le serveur, avec son bundle")
def curl_https(ctx):
    binary = need(COMMON + "/bin/curl")
    need(NGINX, "proxy")
    base = [binary, "-sS", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "30",
            "--connect-to", "%s:443:%s:443" % (ctx.host, ctx.address), "https://%s/" % ctx.host]
    code, out = run(base)
    if code == 0 and out.strip() in ("200", "302"):
        return "HTTP %s, certificat vérifié par le bundle" % out.strip()
    if code == 60 and os.path.exists(CA):  # a certificate of Zimbra's own CA: the bundle cannot know it
        code, out = run(base[:1] + ["--cacert", CA] + base[1:])
        if code == 0 and out.strip() in ("200", "302"):
            return "HTTP %s, certificat de l'autorité de Zimbra" % out.strip()
    raise Fail("curl %d : %s" % (code, out.strip()[-200:]))


# -- ClamAV ----------------------------------------------------------------------------------------

def clamd_address():
    conf = need(ZIMBRA + "/conf/clamd.conf")
    text = open(conf, encoding="utf-8", errors="replace").read()
    local = re.search(r"^\s*LocalSocket\s+(\S+)", text, re.M)
    if local and os.path.exists(local.group(1)):
        return socket.AF_UNIX, local.group(1)
    port = re.search(r"^\s*TCPSocket\s+(\d+)", text, re.M)
    if port:
        addr = re.search(r"^\s*TCPAddr\s+(\S+)", text, re.M)
        return socket.AF_INET, (addr.group(1) if addr else "127.0.0.1", int(port.group(1)))
    raise Skip("clamd n'écoute pas (ni LocalSocket présent ni TCPSocket)")


def clamd(command, data=None):
    family, address = clamd_address()
    with socket.socket(family, socket.SOCK_STREAM) as s:
        s.settimeout(120)
        try:
            s.connect(address)
        except OSError as e:
            raise Skip("clamd injoignable : %s" % e)
        s.sendall(b"z" + command + b"\0")
        if data is not None:
            for i in range(0, len(data), 8192):
                chunk = data[i:i + 8192]
                s.sendall(struct.pack(">I", len(chunk)) + chunk)
            s.sendall(struct.pack(">I", 0))
        reply = b""
        while not reply.endswith(b"\0"):
            part = s.recv(4096)
            if not part:
                break
            reply += part
    return reply.rstrip(b"\0").decode("utf-8", "replace")


def rar_stored(name, data):
    """A RAR 4 archive holding one file, stored without compression."""
    def block(body):
        return struct.pack("<H", zlib.crc32(body) & 0xFFFF) + body
    marker = b"Rar!\x1a\x07\x00"
    main = block(struct.pack("<BHHHI", 0x73, 0, 13, 0, 0))
    fname = name.encode()
    dos_time = (((2026 - 1980) << 25) | (11 << 21) | (8 << 16))
    fields = struct.pack("<BHHIIBIIBBHI", 0x74, 0x8000, 32 + len(fname), len(data), len(data), 0,  # MS-DOS
                         zlib.crc32(data) & 0xFFFFFFFF, dos_time, 20, 0x30, len(fname), 0x20)
    end = block(struct.pack("<BHH", 0x7B, 0x4000, 7))
    return marker + main + block(fields + fname) + data + end


@suite.test("K1", "clamav", "clamd : version et base de signatures")
def clamd_version(ctx):
    reply = clamd(b"VERSION")
    if not reply.startswith("ClamAV %s/" % ctx.versions["CLAMAV_VERSION"]):
        raise Fail(reply)
    return reply


@suite.test("K2", "clamav", "clamd trouve EICAR")
def clamd_eicar(ctx):
    reply = clamd(b"INSTREAM", EICAR.encode())
    if not reply.endswith("FOUND"):
        raise Fail(reply)
    return reply


@suite.test("K3", "clamav", "clamd trouve EICAR dans un RAR (unrar de libclamav)")
def clamd_eicar_rar(ctx):
    reply = clamd(b"INSTREAM", rar_stored("eicar.com", EICAR.encode()))  # sent to clamd, never written
    if not reply.endswith("FOUND"):
        raise Fail(reply)
    return reply


# -- memcached, libevent, unbound ------------------------------------------------------------------

def memcached_address():
    pid, cmdline = process(COMMON + "/bin/memcached")
    if not pid:
        raise Skip("memcached ne tourne pas")
    addr, port = "127.0.0.1", 11211
    for i, a in enumerate(cmdline):
        if a == "-l" and i + 1 < len(cmdline):
            first = cmdline[i + 1].split(",")[0]
            addr = "127.0.0.1" if first in ("0.0.0.0", "::", "") else first
        elif a == "-p" and i + 1 < len(cmdline):
            port = int(cmdline[i + 1])
    return pid, addr, port


def memcached(addr, port, line):
    with socket.create_connection((addr, port), 10) as s:
        s.sendall(line)
        reply = b""
        while not re.search(rb"(END|STORED|DELETED|NOT_FOUND|ERROR[^\r]*|VERSION [^\r]*)\r\n$", reply):
            part = s.recv(4096)
            if not part:
                break
            reply += part
    return reply.decode("utf-8", "replace")


@suite.test("M1", "memcached", "memcached : version")
def memcached_version(ctx):
    _, addr, port = memcached_address()
    reply = memcached(addr, port, b"version\r\n").strip()
    if reply != "VERSION %s" % ctx.versions["MEMCACHED_VERSION"]:
        raise Fail(reply)
    return reply


@suite.test("M2", "memcached", "memcached : set, get et delete d'une clé jetable")
def memcached_set_get(ctx):
    _, addr, port = memcached_address()
    key, value = "fluidng-essai-%s" % ctx.run_id, secrets.token_hex(16)
    try:
        stored = memcached(addr, port, ("set %s 0 60 %d\r\n%s\r\n" % (key, len(value), value)).encode())
        if stored.strip() != "STORED":
            raise Fail("set : " + stored.strip())
        got = memcached(addr, port, ("get %s\r\n" % key).encode())
        if "\r\n%s\r\nEND" % value not in got:
            raise Fail("get : " + got.strip()[:100])
    finally:
        memcached(addr, port, ("delete %s\r\n" % key).encode())
    return "%s:%d" % (addr, port)


@suite.test("M3", "memcached", "memcached tourne sur notre libevent")
def memcached_libevent(ctx):
    pid, _, _ = memcached_address()
    libs = [p for p in maps(pid) if "libevent" in p]
    if not libs:
        raise Fail("aucune libevent chargée")
    if not all(p.startswith(LIB + "/") for p in libs):
        raise Fail("libevent du système : " + ", ".join(sorted(libs)))
    return ", ".join(sorted(os.path.basename(p) for p in libs))


def dns_query(name, server, port=53):
    qid = secrets.randbits(16)
    question = b"".join(bytes([len(p)]) + p.encode() for p in name.strip(".").split(".")) + b"\0"
    packet = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0) + question + struct.pack(">HH", 1, 1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(10)
        s.sendto(packet, (server, port))
        reply, _ = s.recvfrom(4096)
    rid, flags, qd, an = struct.unpack_from(">HHHH", reply, 0)
    if rid != qid:
        raise Fail("réponse DNS d'un autre identifiant")
    pos = 12 + len(question) + 4
    addresses = []
    for _ in range(an):
        while reply[pos] not in (0,) and reply[pos] < 0xC0:
            pos += reply[pos] + 1
        pos += 2 if reply[pos] >= 0xC0 else 1
        rtype, _, _, rdlength = struct.unpack_from(">HHIH", reply, pos)
        pos += 10
        if rtype == 1 and rdlength == 4:
            addresses.append(socket.inet_ntoa(reply[pos:pos + 4]))
        pos += rdlength
    return flags & 0xF, addresses


@suite.test("U1", "unbound", "unbound -V")
def unbound_version(ctx):
    _, out = run([need(COMMON + "/sbin/unbound"), "-V"])
    if "Version %s" % ctx.versions["UNBOUND_VERSION"] not in out:
        raise Fail(out.strip().splitlines()[0] if out.strip() else "rien")
    return "Version " + ctx.versions["UNBOUND_VERSION"]


@suite.test("U2", "unbound", "Le cache DNS répond (localhost)")
def unbound_query(ctx):
    pid, _ = process(COMMON + "/sbin/unbound")
    if not pid:
        raise Skip("zimbra-dnscache ne tourne pas")
    conf = open(need(ZIMBRA + "/conf/unbound.conf"), encoding="utf-8", errors="replace").read()
    interfaces = re.findall(r"^\s*interface:\s*(\S+)", conf, re.M) or ["127.0.0.1"]
    port = re.search(r"^\s*port:\s*(\d+)", conf, re.M)
    server = next((i.split("@")[0] for i in interfaces if re.fullmatch(r"[\d.]+(@\d+)?", i)), "127.0.0.1")
    server = "127.0.0.1" if server == "0.0.0.0" else server
    rcode, addresses = dns_query("localhost", server, int(port.group(1)) if port else 53)
    if rcode != 0 or "127.0.0.1" not in addresses:
        raise Fail("rcode %d, réponses %s" % (rcode, addresses))
    return "localhost → 127.0.0.1 par %s" % server


# -- zeromq, rrdtool -------------------------------------------------------------------------------

def perl(code, *args, timeout=120):
    return run(["/usr/bin/perl", "-e", code, *args], env={"PERL5LIB": PERL5LIB}, timeout=timeout)


@suite.test("Z1", "zeromq", "ZMQ::LibZMQ3 (amavis) charge notre libzmq")
def zmq_version(ctx):
    code, out = perl('use ZMQ::LibZMQ3; printf "%d.%d.%d", ZMQ::LibZMQ3::zmq_version();')
    if code != 0:
        if "Can't locate ZMQ/LibZMQ3.pm" in out:
            raise Skip("ZMQ::LibZMQ3 absent")
        raise Fail(out.strip()[-200:])
    if out.strip() != ctx.versions["ZMQ_VERSION"]:
        raise Fail("libzmq %s" % out.strip())
    return "libzmq " + out.strip()


@suite.test("Z2", "zeromq", "amavisd publie son état par ZeroMQ")
def zmq_amavis(ctx):
    sock = ZIMBRA + "/data/tmp/amavisd-zmq.sock"
    if not os.path.exists(sock):
        raise Skip("pas de %s (amavis absent ou sans ZeroMQ)" % sock)
    if not stat.S_ISSOCK(os.stat(sock).st_mode):
        raise Fail("%s n'est pas une socket" % sock)
    users = [os.path.basename(exe) for pid, exe, cmdline in processes() if any(LIB + "/libzmq" in p for p in maps(pid))]
    if not users:
        raise Fail("aucun processus ne charge notre libzmq")
    return "socket présente ; libzmq chargée par %d processus" % len(users)


@suite.test("P1", "rrdtool", "RRDs : create, update, info et fetch, comme zmlogger et zmrrdfetch")
def rrd_calls(ctx):
    # rrdtool is built without its graph functions (packages 0049): these are the calls Zimbra makes. A gauge and a
    # counter, one value left out (« U »), as zmlogger writes them; info and fetch as zmrrdfetch reads them.
    code, out = perl(r"""
use RRDs; my ($d) = @ARGV; my $t = 1700000010;
RRDs::create("$d/e.rrd", "--start", $t - 30, "--step", 30, "DS:g:GAUGE:60:U:U", "DS:c:COUNTER:60:U:U",
             "RRA:AVERAGE:0.9999:1:40");
die "create: " . RRDs::error() if RRDs::error();
for my $i (1 .. 10) {
    my $g = $i == 6 ? "U" : 10 * $i;
    RRDs::update("$d/e.rrd", ($t + 30 * $i) . ":$g:" . (300 * $i));
    die "update: " . RRDs::error() if RRDs::error();
}
my $info = RRDs::info("$d/e.rrd");
die "info: " . RRDs::error() if RRDs::error();
print "info $info->{step} $info->{'rra[0].pdp_per_row'}\n";
my ($start, $step, $names, $data) = RRDs::fetch("$d/e.rrd", "AVERAGE", "--start", $t + 30, "--end", $t + 300,
                                                "--resolution", 30);
die "fetch: " . RRDs::error() if RRDs::error();
print "fetch $start $step @$names\n";
for my $i (0 .. $#$data) { print "row ", $start + $step * $i, " ", join(" ", map { defined $_ ? $_ : "U" } @{$data->[$i]}), "\n"; }
""", ctx.tmp)
    if code != 0:
        if "Can't locate RRDs.pm" in out:
            raise Skip("RRDs absent")
        raise Fail(out.strip()[-200:])
    lines = out.split("\n")
    if "info 30 1" not in lines:
        raise Fail("info : pas le pas de 30 s ni rra[0].pdp_per_row 1 : " + out.strip()[:150])
    head = [l for l in lines if l.startswith("fetch ")]
    if not head or head[0].split()[3:] != ["g", "c"]:
        raise Fail("fetch : pas les sources g et c : " + (head[0] if head else out.strip()[:150]))
    rows = {}
    for l in lines:
        if l.startswith("row "):
            _, when, g, c = l.split()
            rows[int(when)] = (g, c)
    t0, want = 1700000010, {}
    for i in range(2, 11):  # the first update only starts the counter
        want[t0 + 30 * i] = ("U" if i == 6 else 10.0 * i, 10.0)
    bad = []
    for when, (g, c) in sorted(want.items()):
        got = rows.get(when)
        if got is None:
            bad.append("%d absente" % when)
            continue
        gv = got[0] if got[0] == "U" else float(got[0])
        if gv != g or got[1] == "U" or abs(float(got[1]) - c) > 1e-6:
            bad.append("%d : %s %s, attendu %s %s" % (when, got[0], got[1], g, c))
    if bad:
        raise Fail("fetch : " + " ; ".join(bad[:3]))
    return "%d lignes relues : la jauge, la valeur absente et le débit du compteur (10/s)" % len(want)


# -- Mail::DKIM (packages 0109 and 0110) -----------------------------------------------------------

DKIM_PL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dkim.pl")


def dkim(*args):
    """essais/dkim.pl with the server's Perl modules and OpenSSL configuration: its « label : value » lines."""
    code, out = run(["/usr/bin/perl", need(DKIM_PL), *args], env={"PERL5LIB": PERL5LIB}, timeout=120)
    if code != 0:
        for module, what in (("Mail/DKIM", "Mail::DKIM"), ("Mail/SpamAssassin.pm", "SpamAssassin")):
            if "Can't locate " + module in out:
                raise Skip(what + " absent")
        raise Fail(out.strip()[-200:])
    lines = {}
    for line in out.splitlines():
        if " : " in line:
            label, value = line.split(" : ", 1)
            lines[label] = value
    return lines


def dkim_keys(ctx):
    """RSA keys of 1024 and 2048 bits, for this test only, made by the system's openssl with the system's
    configuration (an environment of its own): the keys do not depend on the server's OpenSSL, only the checks do."""
    d = os.path.join(ctx.tmp, "dkim")
    keys = [os.path.join(d, "k%d.pem" % bits) for bits in (1024, 2048)]
    if all(os.path.exists(k) for k in keys):
        return d
    need("/usr/bin/openssl", "openssl du système")
    os.makedirs(d, mode=0o700, exist_ok=True)
    for bits, key in zip((1024, 2048), keys):
        p = subprocess.run(["/usr/bin/openssl", "genrsa", "-traditional", "-out", key, str(bits)], capture_output=True,
                           text=True, timeout=120, env={"PATH": "/usr/bin:/bin"}, stdin=subprocess.DEVNULL)
        if p.returncode != 0 or not os.path.exists(key):
            raise Fail("clé RSA de %d bits : %s" % (bits, (p.stdout + p.stderr).strip()[-150:]))
    return d


@suite.test("S1", "dkim", "amavisd charge Mail::DKIM (Amavis::DKIM), sans Crypt::PK")
def dkim_amavis(ctx):
    r = dkim("amavis")
    if "Can't locate Amavis/DKIM.pm" in r.get("Amavis::DKIM", ""):
        raise Skip("amavisd absent")
    for label, want in (("use Mail::DKIM d'Amavis::DKIM", "chargés"), ("Amavis::DKIM", "chargé"),
                        ("Crypt::PK chargés", "aucun")):
        if r.get(label) != want:
            raise Fail("%s : %s" % (label, r.get(label, "pas de réponse")))
    return "Mail::DKIM::Verifier %s ; Amavis::DKIM chargé ; aucun Crypt::PK" % r.get("Mail::DKIM::Verifier")


@suite.test("S2", "dkim", "SpamAssassin : le greffon DKIM est chargé et son service actif")
def dkim_spamassassin(ctx):
    # the .pre files of SpamAssassin's LOCAL_RULES_DIR, as amavisd loads them (amavisd.conf leaves the paths to it)
    site = need(ZIMBRA + "/data/spamassassin/localrules", "SpamAssassin")
    r = dkim("spamassassin", site, tempfile.mkdtemp(dir=ctx.tmp))
    if r.get("greffon DKIM") != "chargé":
        raise Fail("greffon DKIM %s : aucun .pre de %s ne le charge" % (r.get("greffon DKIM", "?"), site))
    if r.get("service DKIM") != "actif":
        raise Fail("service DKIM : %s" % r.get("service DKIM", "pas de réponse"))
    # shown, not judged: ARC_SIGNED, ARC_VALID and ARC_INVALID hit only when Mail::DKIM::ARC::Verifier loads
    return "greffon chargé, service actif, ARC %s, Mail::DKIM::Verifier %s" % (
        r.get("ARC", "pas de réponse"), r.get("Mail::DKIM::Verifier"))


@suite.test("S3", "dkim", "Signatures DKIM RSA de 1024 et 2048 bits vérifiées ; corps modifié refusé")
def dkim_rsa(ctx):
    keys, seen = dkim_keys(ctx), []
    for bits in ("1024", "2048"):
        r = dkim("rsa", keys, bits)
        signed, altered = r.get("signé", "pas de réponse"), r.get("corps modifié", "pas de réponse")
        if not signed.startswith("pass "):
            raise Fail("%s bits, message signé : %s" % (bits, signed))
        if not altered.startswith("fail ") or "body has been altered" not in altered:
            raise Fail("%s bits, corps modifié : %s" % (bits, altered))
        if r.get("Crypt::PK chargés") != "aucun":
            raise Fail("%s bits : Crypt::PK chargés : %s" % (bits, r.get("Crypt::PK chargés")))
        seen.append(bits)
    return "%s bits : pass, puis fail sur le corps modifié" % " et ".join(seen)


@suite.test("S4", "dkim", "Signature DKIM sans h=, sans From dans h= ou sans bh= : invalide (RFC 6376, 3.5)")
def dkim_required_tags(ctx):
    # upstream's t/verifier-required-tags.t, which runs whole at every build, carried to the server's modules
    r = dkim("sans-h", dkim_keys(ctx))
    # the first two cases show the hand-made signature is sound, so the last three fail for the tag alone
    want = [("h=from:subject, en-tête signé", "pass"), ("h=from:subject, From changé", "fail"),
            ("sans h=, From changé", "invalid"), ("h=subject sans From, From changé", "invalid"),
            ("sans bh=, en-tête signé", "invalid")]
    bad = ["%s : %s (attendu %s)" % (label, r.get(label, "pas de réponse"), result)
           for label, result in want if not r.get(label, "").startswith(result + " ")]
    if bad:
        raise Fail(" ; ".join(bad))
    return "sans h= : %s ; sans From : %s ; sans bh= : %s" % (
        r["sans h=, From changé"], r["h=subject sans From, From changé"], r["sans bh=, en-tête signé"])


# -- Java, Jetty -----------------------------------------------------------------------------------

@suite.test("J1", "java", "java -version : Corretto de versions.def")
def java_version(ctx):
    _, out = run([need(JAVA_HOME + "/bin/java"), "-version"])
    if ctx.versions["JDK_VERSION"] not in out:
        raise Fail(" / ".join(out.strip().splitlines()[:2]))
    return out.strip().splitlines()[1] if len(out.strip().splitlines()) > 1 else out.strip()


@suite.test("J2", "java", "Truststore de mailboxd : lisible, autant de racines que le bundle de curl")
def java_truststore(ctx):
    keytool = need(JAVA_HOME + "/bin/keytool")
    path, password = ctx.localconfig("mailboxd_truststore", "mailboxd_truststore_password")
    if not path or not os.path.exists(path):
        raise Fail("truststore %r absent" % path)
    code, out = run([keytool, "-list", "-keystore", path, "-storepass:env", "FLUIDNG_TRUSTSTORE"],
                    env={"FLUIDNG_TRUSTSTORE": password or "changeit", "LANG": "C", "LC_ALL": "C"})
    m = re.search(r"contains (\d+) entr", out)
    if code != 0 or not m:
        raise Fail(ctx.clean(out.strip()[-200:]))
    count = int(m.group(1))
    bundle = getattr(ctx, "bundle_count", None)
    if bundle and count != bundle:
        raise Warn("%d entrées, le bundle de curl en a %d (même NSS attendu)" % (count, bundle))
    return "%d entrées%s" % (count, ", comme le bundle de curl" if bundle else "")


@suite.test("J3", "java", "Jetty de versions.def, et mailboxd répond")
def jetty(ctx):
    jars = glob.glob(COMMON + "/jetty_home/lib/jetty-server-*.jar")
    if not jars:
        raise Skip("pas de jetty_home")
    wanted = "jetty-server-%s.jar" % ctx.versions["JETTY_DISTRIBUTION_VERSION"]
    if wanted not in map(os.path.basename, jars):
        raise Fail("jetty installé : " + ", ".join(map(os.path.basename, jars)))
    port = ctx.server_attr("zimbraMailPort") or "8080"
    try:
        status, _, _ = request("localhost", "127.0.0.1", "/", port=int(port), tls=False, timeout=60)
    except OSError as e:
        ssl_port = ctx.server_attr("zimbraMailSSLPort") or "8443"
        try:
            status, _, _ = request("localhost", "127.0.0.1", "/", port=int(ssl_port), tls=tls_context(verify=False), timeout=60)
            port = ssl_port
        except OSError:
            raise Fail("mailboxd ne répond ni sur %s ni sur %s : %s" % (port, ssl_port, e))
    if status >= 500:
        raise Fail("mailboxd : HTTP %d" % status)
    return "%s ; mailboxd HTTP %d sur %s" % (wanted, status, port)


@suite.test("J4", "java", "mailboxd tourne sur notre JDK")
def mailboxd_jdk(ctx):
    for pid, exe, cmdline in processes():
        if os.path.basename(exe) == "java" and any("jetty" in a for a in cmdline):
            if not os.path.realpath(exe).startswith(os.path.realpath(LIB + "/jvm") + "/"):
                raise Fail("java de mailboxd : " + exe)
            return exe
    raise Skip("mailboxd ne tourne pas")


# -- net-snmp, libxml2, the spell checker, aspell -------------------------------------------------

@suite.test("N1", "net-snmp", "net-snmp : soname 45, et ses outils le chargent")
def netsnmp(ctx):
    libs = glob.glob(LIB + "/libnetsnmp.so.*")
    if not libs:
        raise Skip("zimbra-net-snmp absent")
    if not os.path.exists(LIB + "/libnetsnmp.so.45"):
        raise Fail("pas de libnetsnmp.so.45 : " + ", ".join(map(os.path.basename, libs)))
    old = [os.path.basename(p) for p in libs if re.search(r"\.so\.35", p)]
    if old:
        raise Fail("ancien soname encore là : " + ", ".join(old))
    tool = COMMON + "/bin/snmpget"
    if not os.path.exists(tool):
        return "libnetsnmp.so.45 (pas d'outil installé pour le charger)"
    _, out = run([tool, "-V"])
    if "version: %s" % ctx.versions["SNMP_VERSION"] not in out:
        raise Fail(out.strip())
    return out.strip()


@suite.test("X1", "libxml2", "libxml2.so.16 présente, libxml2.so.2 partie")
def libxml2_files(ctx):
    if not glob.glob(LIB + "/libxml2.so*"):
        raise Skip("zimbra-libxml2-lib absent")
    if not os.path.exists(LIB + "/libxml2.so.16"):
        raise Fail("pas de libxml2.so.16")
    left = glob.glob(LIB + "/libxml2.so.2*")
    if left:
        code, owner = run(["dpkg", "-S", left[0]])
        raise (Fail if code == 0 else Warn)("%s %s" % (", ".join(map(os.path.basename, left)),
                                                       "fournie par " + owner.split(":")[0] if code == 0 else "orpheline"))
    return os.path.basename(os.path.realpath(LIB + "/libxml2.so.16"))


# The spell checker of Zimbra (zimbra-spell: httpd and PHP serving aspell.php) left the archive (zm-build 0010,
# packages 0058): fluid-ng-spell answers at the same address. An upgrade purges these packages with zimbra-spell.
OLD_CHECKER = ["zimbra-spell", "zimbra-apache", "zimbra-apache-components", "zimbra-php", "zimbra-httpd",
               "zimbra-apr-util", "zimbra-apr", "zimbra-apache-base"]


def installed_package(name):
    code, out = run(["dpkg-query", "-W", "-f", "${db:Status-Abbrev}", name])
    return code == 0 and out.startswith("ii")


@suite.test("H1", "correcteur", "Pas de reste du correcteur de Zimbra (httpd, PHP, apr) sans zimbra-spell")
def old_checker(ctx):
    left = [p for p in OLD_CHECKER if installed_package(p)]
    if "zimbra-spell" in left:
        return "correcteur de Zimbra encore en place : %s" % " ".join(left)
    if left:
        raise Fail("restés sans zimbra-spell : " + " ".join(left))
    return "aucun de : " + " ".join(OLD_CHECKER)


def spell(ctx, dictionary, text):
    urls = [u for u in (ctx.server_attr("zimbraSpellCheckURL", many=True) or []) if u]
    if not urls:
        raise Skip("pas de zimbraSpellCheckURL")
    ours = installed_package("fluid-ng-spell")
    if not ours and not os.path.exists(ZIMBRA + "/data/httpd/htdocs/aspell.php"):
        raise Skip("ni fluid-ng-spell ni zimbra-spell")
    if ours and not urls[0].startswith("http://127.0.0.1:7780/"):
        raise Fail("fluid-ng-spell installé, mais zimbraSpellCheckURL vaut %s" % urls[0])
    body = urllib.parse.urlencode({"dictionary": dictionary, "text": text}).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(urls[0], data=body), timeout=60) as r:
            answer = r.read().decode("utf-8", "replace")
            powered = r.headers.get("X-Powered-By", "")
    except OSError as e:
        raise Fail("%s : %s" % (urls[0], e))
    if ours and powered:
        raise Fail("fluid-ng-spell installé, mais %s répond avec %s" % (urls[0], powered))
    found = {line.split(":", 1)[0]: line.split(":", 1)[1].split(",") for line in answer.splitlines() if ":" in line}
    return found, "fluid-ng-spell" if ours else "httpd et PHP"


@suite.test("H3", "correcteur", "Correcteur : français")
def spell_fr(ctx):
    found, by = spell(ctx, "fr", "bonjuor maison")
    if "maison" in found or "bonjour" not in found.get("bonjuor", []):
        raise Fail("réponse : %r" % found)
    return "bonjuor → %s (%s)" % (", ".join(found["bonjuor"][:3]), by)


@suite.test("H4", "correcteur", "Correcteur : allemand")
def spell_de(ctx):
    found, by = spell(ctx, "de", "Hauss Katze")
    if "Katze" in found or "Haus" not in found.get("Hauss", []):
        raise Fail("réponse : %r" % found)
    return "Hauss → %s (%s)" % (", ".join(found["Hauss"][:3]), by)


@suite.test("A1", "aspell", "aspell --version")
def aspell_version(ctx):
    _, out = run([need(COMMON + "/bin/aspell"), "--version"])
    if "Aspell %s" % ctx.versions["ASPELL_VERSION"] not in out:
        raise Fail(out.strip())
    return out.strip()


# -- Postfix ---------------------------------------------------------------------------------------

@suite.test("T1", "postfix", "postconf mail_version, postfix check")
def postfix_version(ctx):
    _, out = run([need(COMMON + "/sbin/postconf"), "-h", "mail_version"])
    if out.strip() != ctx.versions["POSTFIX_VERSION"]:
        raise Fail("mail_version " + out.strip())
    code, check = run([COMMON + "/sbin/postfix", "check"])
    if code != 0:
        raise Fail("postfix check : " + check.strip()[-200:])
    if check.strip():
        raise Warn("postfix check : " + check.strip()[-200:])
    return "mail_version " + out.strip()


@suite.test("T2", "postfix", "SMTP sur 25 : STARTTLS")
def postfix_starttls(ctx):
    need(COMMON + "/sbin/postconf")
    try:
        with smtplib.SMTP("127.0.0.1", 25, timeout=30) as s:
            s.ehlo("essai-tiers.invalid")
            if not s.has_extn("starttls"):
                raise Fail("STARTTLS non annoncé")
            s.starttls(context=tls_context(verify=False))
            s.ehlo("essai-tiers.invalid")
            version = s.sock.version()
    except OSError as e:
        raise Fail(str(e))
    return version


@suite.test("T3", "postfix", "Un envoi local est livré (SMTP, amavis, LMTP)")
def postfix_delivery(ctx):
    need(COMMON + "/sbin/postconf")
    account = ctx.account()
    subject = "fluid-ng essai tiers %s" % ctx.run_id
    message = EmailMessage()
    message["From"], message["To"], message["Subject"] = account, account, subject
    message.set_content("Essai de livraison des paquets tiers.\n")
    with smtplib.SMTP("127.0.0.1", 25, timeout=60) as s:
        s.send_message(message)
    deadline = time.monotonic() + 240
    while time.monotonic() < deadline:
        code, out = run(["zmmailbox", "-z", "-m", account, "s", "-t", "message", 'subject:"%s"' % subject], user="zimbra")
        if code == 0 and re.search(r"^\s*1\.\s", out, re.M):
            return "livré à %s" % account
        time.sleep(5)
    raise Fail("pas livré en 240 s")


# -- OpenLDAP, MariaDB -----------------------------------------------------------------------------

@suite.test("L1", "openldap", "slapd et ldapsearch de versions.def")
def openldap_version(ctx):
    slapd = need(COMMON + "/libexec/slapd", "zimbra-openldap-server")
    _, out = run([slapd, "-VV"])
    if "slapd %s" % ctx.versions["LDAP_VERSION"] not in out:
        raise Fail(out.strip().splitlines()[0] if out.strip() else "rien")
    _, client = run([need(COMMON + "/bin/ldapsearch"), "-VV"])
    if "ldapsearch %s" % ctx.versions["LDAP_VERSION"] not in client:
        raise Fail(client.strip().splitlines()[0] if client.strip() else "ldapsearch : rien")
    return "slapd et ldapsearch " + ctx.versions["LDAP_VERSION"]


@suite.test("L2", "openldap", "Recherche authentifiée de l'entrée du serveur")
def openldap_search(ctx):
    ldapsearch = need(COMMON + "/bin/ldapsearch")
    url, dn, password, starttls = ctx.localconfig("ldap_url", "zimbra_ldap_userdn", "zimbra_ldap_password",
                                                  "ldap_starttls_supported")
    if not url or not password:
        raise Skip("localconfig sans ldap_url ou mot de passe LDAP")
    url = url.split()[0]
    pwfile = ctx.secret_file("ldap", password)
    args = [ldapsearch, "-x", "-H", url, "-D", dn, "-y", pwfile, "-LLL", "-b", "cn=servers,cn=zimbra", "-s", "one",
            "(cn=%s)" % ctx.host, "dn"]
    if url.startswith("ldap://") and starttls == "1":
        args.insert(2, "-ZZ")
    code, out = run(args, env={"LDAPTLS_CACERT": CA, "LDAPTLS_REQCERT": "demand"}, timeout=60)
    if code != 0 or "dn: cn=%s,cn=servers,cn=zimbra" % ctx.host not in out:
        raise Fail(ctx.clean(out.strip()[-200:]))
    return "%s%s : cn=%s trouvé" % (url, " (StartTLS)" if "-ZZ" in args else "", ctx.host)


def mysql(ctx, sql, timeout=120):
    client = need(COMMON + "/bin/mysql", "zimbra-mariadb")
    socket_path, user, password = ctx.localconfig("mysql_socket", "zimbra_mysql_user", "zimbra_mysql_password")
    if not password:
        raise Skip("localconfig sans zimbra_mysql_password")
    quoted = password.replace("\\", "\\\\").replace('"', '\\"')
    options = ctx.secret_file("mysql", '[client]\nuser="%s"\npassword="%s"\nsocket="%s"\n' % (user or "zimbra", quoted, socket_path))
    code, out = run([client, "--defaults-file=" + options, "-N", "-B"], stdin=sql, timeout=timeout)
    return code, ctx.clean(out)


@suite.test("D1", "mariadb", "MariaDB : version")
def mariadb_version(ctx):
    code, out = mysql(ctx, "SELECT VERSION();\n")
    if code != 0 or not out.strip().startswith(ctx.versions["MARIADB_VERSION"] + "-"):
        raise Fail(out.strip()[-200:])
    return out.strip()


def package_version(name):
    """Version of an installed package (dpkg status ii), or None."""
    code, out = run(["dpkg-query", "-W", "-f", "${db:Status-Abbrev}\t${Version}", name])
    status, _, version = out.partition("\t")
    return version.strip() if code == 0 and status.startswith("ii") else None


@suite.test("D2", "mariadb", "MariaDB : procédure stockée dans une base jetable (0025)")
def mariadb_procedure(ctx):
    version = package_version("zimbra-mariadb")
    if not version:
        raise Skip("zimbra-mariadb n'est pas installé")
    if "+zcsng" not in version and "+fluidng" not in version and not ctx.planter:
        raise Warn("pas lancé : zimbra-mariadb %s n'est pas de notre construction (pas de +zcsng). "
                   "--planter pour le lancer quand même"
                   % version)
    db = "fluidng_essai_%s" % ctx.run_id
    ctx.mysql_db = db
    sql = ("CREATE DATABASE `{d}`;\nCREATE PROCEDURE `{d}`.p(OUT n INT) SELECT 42 INTO n;\n"
           "CALL `{d}`.p(@n);\nSELECT @n;\nDROP DATABASE `{d}`;\n").format(d=db)
    code, out = mysql(ctx, sql)
    if code != 0:
        if "2013" in out or "2006" in out:
            raise Fail("le serveur a coupé la connexion (plantage ?) : " + out.strip()[-150:])
        raise Fail(out.strip()[-200:])
    if out.strip().splitlines()[-1:] != ["42"]:
        raise Fail("CALL rend %r" % out.strip())
    ctx.mysql_db = None
    return "CREATE PROCEDURE, CALL et DROP passent"


@suite.test("D3", "mariadb", "mysql_upgrade a laissé sa marque (mysql_upgrade_info)")
def mariadb_upgrade_info(ctx):
    datadir, = ctx.localconfig("mysql_data_directory")
    path = os.path.join(datadir or ZIMBRA + "/db/data", "mysql_upgrade_info")
    if not os.path.exists(path):
        raise Warn("pas de %s : mysql_upgrade n'est jamais allé au bout" % path)
    mark = open(path, encoding="utf-8", errors="replace").read().strip("\0\n ")
    if not mark.startswith(ctx.versions["MARIADB_VERSION"]):
        raise Warn("marque %r" % mark)
    return mark


# -- nginx -----------------------------------------------------------------------------------------

NGINX_MODULES = ["--with-http_ssl_module", "--with-http_v2_module", "--with-mail", "--with-mail_ssl_module",
                 "--without-http_scgi_module", "--without-http_uwsgi_module", "zmmodules/http/sso",
                 "zmmodules/http/upstreamzmauth", "zmmodules/mail/zmauth", "zmmodules/mail/throttle"]


@suite.test("G1", "nginx", "nginx -V : version, OpenSSL, modules")
def nginx_build(ctx):
    _, out = run([need(NGINX), "-V"])
    if "nginx version: nginx/%s" % ctx.versions["NGINX_VERSION"] not in out:
        raise Fail(out.strip().splitlines()[0] if out.strip() else "rien")
    built = re.search(r"built with OpenSSL (\S+)", out)
    running = re.search(r"running with OpenSSL (\S+)", out)
    openssl = (running or built).group(1) if (running or built) else "?"
    if openssl != ctx.versions["OPENSSL_VERSION"]:
        raise Fail("OpenSSL %s" % openssl)
    missing = [m for m in NGINX_MODULES if m not in out]
    if missing:
        raise Fail("absents de la configuration : " + " ".join(missing))
    return "nginx %s, OpenSSL %s, %d options attendues" % (ctx.versions["NGINX_VERSION"], openssl, len(NGINX_MODULES))


@suite.test("G2", "nginx", "443 répond, en HTTP/2 par ALPN")
def nginx_https(ctx):
    need(NGINX, "proxy")
    context = tls_context(verify=False)  # the protocol is tested here; the certificate just below
    context.set_alpn_protocols(["h2", "http/1.1"])
    try:
        with socket.create_connection((ctx.address, 443), 30) as raw:
            with context.wrap_socket(raw, server_hostname=ctx.host) as s:
                alpn, version = s.selected_alpn_protocol(), s.version()
    except OSError as e:
        raise Fail(str(e))
    if alpn != "h2":
        raise Fail("ALPN %r : HTTP/2 non proposé" % alpn)
    try:
        status, _, _ = request(ctx.host, ctx.address, "/", tls=tls_context(CA if os.path.exists(CA) else None))
    except ssl.SSLCertVerificationError as e:
        raise Warn("%s, ALPN h2, mais certificat refusé : %s" % (version, e.verify_message))
    if status not in (200, 302):
        raise Fail("GET / : HTTP %d" % status)
    return "%s, ALPN h2, GET / HTTP %d, certificat vérifié" % (version, status)


@suite.test("G3", "nginx", "IMAPS (993) par le proxy mail")
def nginx_imaps(ctx):
    need(NGINX, "proxy")
    try:
        with imaplib.IMAP4_SSL(ctx.address, 993, ssl_context=tls_context(verify=False), timeout=30) as m:
            welcome = m.welcome.decode("utf-8", "replace")
    except ConnectionRefusedError:
        raise Skip("rien sur 993")
    except OSError as e:
        raise Fail(str(e))
    if not welcome.startswith("* OK"):
        raise Fail(welcome)
    return welcome[:60]


# -- context ---------------------------------------------------------------------------------------

class Context:
    def __init__(self, args):
        self.versions = read_versions(args.versions)
        missing = [v for v in NEEDED_VARIABLES if not self.versions.get(v)]
        if missing:
            fatal("%s : pas de %s (le versions.def de la série packages ?)" % (args.versions, ", ".join(missing)))
        self.tmp = tempfile.mkdtemp(prefix="fluidng-tiers-")  # 0700, root's
        self.run_id = "%x" % int(time.time())
        self.with_accounts = not args.sans_comptes
        self.planter = args.planter
        self.secrets, self.accounts, self.mysql_db = set(), [], None
        self._elf, self._lc, self._server = None, {}, None
        self.zimbra = self._user_exists("zimbra")
        host = ""
        if self.zimbra:
            _, out = run(["zmhostname"], user="zimbra")
            host = out.strip().splitlines()[-1] if out.strip() else ""
        self.host = args.hote or host or socket.getfqdn()
        self.address = args.ip or resolve(self.host) or "127.0.0.1"

    @staticmethod
    def _user_exists(name):
        try:
            pwd.getpwnam(name)
            return True
        except KeyError:
            return False

    def elf(self):
        if self._elf is None:
            self._elf = list(elf_objects(COMMON))
        return self._elf

    def localconfig(self, *keys):
        """Values of localconfig keys, secrets included: kept here, never printed."""
        missing = [k for k in keys if k not in self._lc]
        if missing:
            if not self.zimbra:
                raise Skip("pas d'utilisateur zimbra")
            _, out = run(["zmlocalconfig", "-s", *missing], user="zimbra")
            for line in out.splitlines():
                m = re.match(r"^(\S+) = (.*)$", line)
                if m and m.group(1) in missing:
                    self._lc[m.group(1)] = m.group(2).strip()
                    if "password" in m.group(1) and m.group(2).strip():
                        self.secrets.add(m.group(2).strip())
        return [self._lc.get(k, "") for k in keys]

    def server_attr(self, name, many=False):
        if self._server is None:
            self._server = {}
            if self.zimbra:
                attrs = ["zimbraMailPort", "zimbraMailSSLPort", "zimbraSpellCheckURL"]
                _, out = run(["zmprov", "-l", "gs", self.host, *attrs], user="zimbra", timeout=120)
                for line in out.splitlines():
                    if ":" in line:
                        k, v = line.split(":", 1)
                        self._server.setdefault(k.strip(), []).append(v.strip())
        values = self._server.get(name, [])
        return values if many else (values[0] if values else None)

    def secret_file(self, name, content):
        path = os.path.join(self.tmp, name)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(content)
        return path

    def clean(self, text):
        for s in self.secrets:
            text = text.replace(s, "…")
        return text

    def account(self):
        if not self.with_accounts:
            raise Skip("sans comptes (--sans-comptes)")
        if not self.zimbra:
            raise Skip("pas d'utilisateur zimbra")
        _, out = run(["zmprov", "-l", "gcf", "zimbraDefaultDomainName"], user="zimbra")
        m = re.search(r"zimbraDefaultDomainName: (\S+)", out)
        name = "essai-tiers-%s@%s" % (self.run_id, m.group(1) if m else self.host)
        password = secrets.token_urlsafe(24)
        self.secrets.add(password)
        code, out = run(["zmprov", "-l"], user="zimbra", stdin="ca %s %s displayName 'Essai tiers'\n" % (name, password))
        if code != 0 or "ERROR" in out:
            raise Fail("compte d'essai refusé : " + self.clean(out)[-200:])
        self.accounts.append(name)
        return name

    def cleanup(self):
        if self.mysql_db:
            try:
                mysql(self, "DROP DATABASE IF EXISTS `%s`;\n" % self.mysql_db)
            except (Skip, Fail):
                pass
        if self.accounts:
            run(["zmprov"], user="zimbra", stdin="".join("da %s\n" % a for a in self.accounts), timeout=600)
            print("compte d'essai supprimé : " + " ".join(self.accounts))
        shutil.rmtree(self.tmp, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("versions", help="versions.def de la série packages dont l'archive est faite")
    ap.add_argument("--hote", help="nom public du serveur (zmhostname par défaut)")
    ap.add_argument("--ip", help="adresse à joindre (celle du nom par défaut)")
    ap.add_argument("--groupes", help="groupes ou identifiants à lancer, séparés par des virgules")
    ap.add_argument("--rapport", help="rapport JSON")
    ap.add_argument("--sans-comptes", action="store_true", help="ne crée aucun compte d'essai (T3 sauté)")
    ap.add_argument("--planter", action="store_true",
                    help="lance D2 même sur un zimbra-mariadb sans +zcsng (celui du dépôt 1010 tombe)")
    args = ap.parse_args()
    if os.geteuid() != 0:
        fatal("à lancer en root, sur le serveur")
    if not os.path.isfile(args.versions):
        fatal("%s : pas de fichier" % args.versions)
    ctx = Context(args)
    print("serveur %s (%s), versions de %s, essai %s\n" % (ctx.host, ctx.address, args.versions, ctx.run_id))
    try:
        suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    finally:
        ctx.cleanup()
    return suite.report(args.rapport, {"host": ctx.host, "run": ctx.run_id, "versions_def": os.path.abspath(args.versions)})


if __name__ == "__main__":
    sys.exit(main())
