#!/usr/bin/env python3
"""Tests of the proxy (Zimbra's nginx) of an installed fluid-ng server, run as root on the server itself.

    sudo python3 essais/proxy.py [--rapport proxy.json] [--limitation] [--hote NOM] [--ip ADRESSE]

Written for the move of nginx from 1.24 to 1.30: the same run, before and after the packages are
replaced, shows what changed. It covers what the proxy does itself: its configuration and ports,
TLS and HTTP/2, the web routes with and without a route lookup, large bodies both ways, the mail
proxy (IMAP and POP3, implicit TLS and STARTTLS), its connections to mailboxd, the /ds/ route,
and its logs. With --limitation, it also tries the IMAP login limit: that changes two global
settings for about a minute, restarts the proxy twice, and puts the settings back.

One throwaway account, with a random password given to zmprov by stdin and never printed, is
deleted at the end, whatever happens. Logs are read for counts and kinds of messages only.
"""

import argparse
import hashlib
import imaplib
import os
import poplib
import re
import secrets
import shlex
import smtplib
import socket
import ssl
import subprocess
import sys
import time
import warnings
from email import message_from_bytes, policy
from email.message import EmailMessage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import (Connection, Fail, Skip, Suite, Warn, auth_token, fatal, resolve, soap,  # noqa: E402
                    tls_context)

ZIMBRA = "/opt/zimbra"
CA = ZIMBRA + "/conf/ca/ca.pem"
NGINX = ZIMBRA + "/common/sbin/nginx"
NGINX_CONF = ZIMBRA + "/conf/nginx.conf"
ERROR_LOG = ZIMBRA + "/log/nginx.log"
ACCESS_LOG = ZIMBRA + "/log/nginx.access.log"
ROUTES = "/etc/zcs-ng/nginx.d"
PACKAGES = ("zimbra-nginx", "zimbra-proxy-components", "zimbra-proxy")
# Ports nginx must hold, and those it must not (Postfix's).
NGINX_PORTS = (80, 443, 110, 143, 993, 995)
POSTFIX_PORTS = (25, 465, 587)
LIMIT_ATTRS = ("zimbraReverseProxyIPLoginImapLimit", "zimbraReverseProxyIPLoginImapLimitTime")
LIMIT = 3

suite = Suite("fluid-ng, essais du proxy")

# Same as serveur.py: no command sees the terminal the essay runs in.
DETACHED = {"start_new_session": True}


def sh(cmd, user=None, stdin=None, timeout=600):
    """Runs a command, as root or as another user, detached from the terminal. Returns (code, stdout and stderr)."""
    if user:
        cmd = ["su", "-", user, "-c", cmd if isinstance(cmd, str) else shlex.join(cmd)]
    feed = {"input": stdin} if stdin is not None else {"stdin": subprocess.DEVNULL}
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, shell=isinstance(cmd, str),
                       **feed, **DETACHED)
    return p.returncode, p.stdout + p.stderr


def zm(cmd, stdin=None, timeout=600):
    return sh(cmd, user="zimbra", stdin=stdin, timeout=timeout)


def zmprov_values(args, attribute):
    _, out = zm("zmprov -l " + args)
    return [line.split(":", 1)[1].strip() for line in out.splitlines() if line.startswith(attribute + ":")]


def sha(data):
    return hashlib.sha256(data).hexdigest()


def log_kind(line):
    """What an nginx error line says, without its context: no client, server, login, request or upstream."""
    text = re.sub(r"^\S+ \S+ \[\w+\] \d+#\d+: (\*\d+ )?", "", line.strip())
    return text.split(", client:")[0][:120]


class Context:
    def __init__(self, args):
        _, out = zm("zmhostname")
        self.host = args.hote or out.strip().splitlines()[-1]
        self.address = args.ip or resolve(self.host)
        if not self.address:
            fatal("adresse de %s introuvable : donnez --ip" % self.host)
        self.ca = CA if os.path.exists(CA) else None
        self.tls = tls_context(self.ca)
        self.domain = (zmprov_values("gcf zimbraDefaultDomainName", "zimbraDefaultDomainName") or [self.host])[0]
        self.run_id = "%x" % int(time.time())
        self.agent = "fluid-ng-essai-proxy-" + self.run_id
        self.limitation = args.limitation
        self.name = self.password = self.token = None
        self.limit_before = None  # the IMAP limit settings while the essay has changed them
        # Where the logs stood before the essay: only what comes after is read.
        self.log_start = {p: os.path.getsize(p) if os.path.exists(p) else 0 for p in (ERROR_LOG, ACCESS_LOG)}

    def account(self):
        if self.name:
            return self.name, self.password
        name = "essai-proxy-%s@%s" % (self.run_id, self.domain)
        password = secrets.token_urlsafe(24)
        code, out = zm("zmprov -l", stdin="ca %s %s displayName 'Essai proxy'\n" % (name, password))
        if code != 0 or "ERROR" in out:
            raise Fail("création du compte d'essai refusée : " + out.replace(password, "…")[:200])
        self.name, self.password = name, password
        print("compte d'essai : %s" % name, flush=True)
        # As in serveur.py: the mailbox is made here, before the timed steps, and slow storage may take a minute.
        t0 = time.monotonic()
        while True:
            code, out = zm("zmmailbox -z -m %s gaf" % name, timeout=300)
            if code == 0 or time.monotonic() - t0 > 600:
                break
            time.sleep(5)
        if code != 0:
            raise Fail("boîte du compte d'essai non créée en 600 s : " + out[-200:])
        return name, password

    def auth(self):
        """The account's token, and the headers that make the proxy look its route up (cookie)."""
        name, password = self.account()
        if not self.token:
            token, fault = auth_token(self.host, self.address, self.tls, name, password,
                                      headers={"User-Agent": self.agent})
            if not token:
                raise Fail("AuthRequest refusée : " + fault)
            self.token = token
        return self.token, {"Cookie": "ZM_AUTH_TOKEN=" + self.token, "User-Agent": self.agent}

    def fetch(self, path, headers=None, method="GET", body=None, timeout=60):
        """One HTTPS request, read whole. Returns (status, body bytes)."""
        conn = Connection(self.host, self.address, 443, self.tls, timeout)
        try:
            conn.request(method, path, body=body, headers={"User-Agent": self.agent, **(headers or {})})
            res = conn.getresponse()
            return res.status, res.read()
        finally:
            conn.close()

    def cleanup(self):
        if self.limit_before is not None:
            try:
                restore_limit(self)
            except Exception as e:  # the account goes all the same
                print("ARRÊT : limitation IMAP pas rendue proprement : %s" % e, flush=True)
        if self.name:
            # Not -l: in LDAP mode, zmprov would leave the mailbox and its blobs behind, after a prompt.
            zm("zmprov", stdin="da %s\n" % self.name)
            left = zm("zmprov -l ga %s zimbraId" % self.name)[0] == 0
            print("compte d'essai supprimé : %s" % ("non, il reste " + self.name if left else "oui"))


# -- configuration -----------------------------------------------------------------------------------

@suite.test("P1", "proxy", "nginx du proxy : version, paquets, configuration acceptée par nginx -t")
def nginx_config(ctx):
    _, out = sh([NGINX, "-v"])
    m = re.search(r"nginx version: nginx/(\S+)", out)
    if not m:
        raise Fail("nginx -v illisible : " + out[:120])
    _, out = sh(["dpkg-query", "-W", "-f", "${Package} ${Version}\\n"] + list(PACKAGES))
    packages = " ; ".join(line for line in out.splitlines() if line.strip())
    code, out = zm(shlex.join([NGINX, "-t", "-c", NGINX_CONF]))
    if code != 0:
        lines = [line for line in out.splitlines() if "[emerg]" in line] or out.strip().splitlines()[-1:]
        raise Fail("nginx -t code %d : %s" % (code, log_kind(lines[0]) if lines else ""))
    warns = sorted({log_kind(line) for line in out.splitlines() if "[warn]" in line})
    detail = "nginx %s ; %s" % (m.group(1), packages)
    if warns:
        raise Warn("%s ; %d avertissement(s) de nginx -t : %s" % (detail, len(warns), " | ".join(warns)))
    return detail + " ; nginx -t sans avertissement"


@suite.test("P2", "proxy", "Ports : le web et le courrier à nginx, la soumission SMTP à Postfix")
def listeners(ctx):
    _, out = sh(["ss", "-Hltnp"])
    owners = {}
    for line in out.splitlines():
        cols = line.split()
        if len(cols) < 4 or ":" not in cols[3]:
            continue
        port = int(cols[3].rsplit(":", 1)[1])
        owners.setdefault(port, set()).update(re.findall(r'\("([^"]+)",pid=', line))
    nginx = sorted(p for p, who in owners.items() if "nginx" in who)
    bad = ["%d sans nginx" % p for p in NGINX_PORTS if "nginx" not in owners.get(p, ())]
    bad += ["%d à nginx" % p for p in POSTFIX_PORTS if "nginx" in owners.get(p, ())]
    if bad:
        raise Fail(" ; ".join(bad) + " (nginx écoute sur %s)" % " ".join(map(str, nginx)))
    return "nginx écoute sur %s" % " ".join(map(str, nginx))


# -- TLS and HTTP/2 ----------------------------------------------------------------------------------

def handshake(ctx, port, version=None, alpn=None):
    """A TLS handshake checked against Zimbra's CA. Returns (protocol, ALPN choice)."""
    c = tls_context(ctx.ca)
    if version:
        with warnings.catch_warnings():  # TLS 1.1 is deprecated in the ssl module: that is the point
            warnings.simplefilter("ignore", DeprecationWarning)
            c.minimum_version = c.maximum_version = version
        if version < ssl.TLSVersion.TLSv1_2:  # so that a refusal is the server's, not this client's defaults
            c.set_ciphers("DEFAULT:@SECLEVEL=0")
    if alpn:
        c.set_alpn_protocols(alpn)
    with socket.create_connection((ctx.address, port), 15) as s:
        with c.wrap_socket(s, server_hostname=ctx.host) as t:
            return t.version(), t.selected_alpn_protocol()


@suite.test("P3", "proxy", "TLS sur 443, 993 et 995 : chaîne vérifiée, 1.2 et 1.3 acceptés, 1.1 refusé ; h2 sur 443")
def tls_versions(ctx):
    seen, bad = [], []
    for port in (443, 993, 995):
        for v in (ssl.TLSVersion.TLSv1_2, ssl.TLSVersion.TLSv1_3):
            try:
                handshake(ctx, port, v)
            except (OSError, ssl.SSLError) as e:
                bad.append("%d refuse %s : %s" % (port, v.name, str(e)[:80]))
        try:
            handshake(ctx, port, ssl.TLSVersion.TLSv1_1)
            bad.append("%d accepte TLS 1.1" % port)
        except ssl.SSLError as e:
            if "NO_PROTOCOLS_AVAILABLE" in str(e).upper() or "no protocols available" in str(e):
                raise Warn("ce client ne sait plus offrir TLS 1.1 : le refus n'est pas prouvé")
        except OSError:
            pass  # the server closed the connection: refused
        seen.append(str(port))
    _, chosen = handshake(ctx, 443, alpn=["h2", "http/1.1"])
    if chosen != "h2":
        bad.append("443 : ALPN %r au lieu de h2" % chosen)
    if bad:
        raise Fail(" ; ".join(bad))
    return "443, 993, 995 : 1.2 et 1.3 acceptés, 1.1 refusé ; ALPN h2 sur 443"


@suite.test("P4", "proxy", "HTTP/2 de bout en bout : la page de connexion servie à curl en HTTP/2")
def http2_request(ctx):
    if not os.path.exists("/usr/bin/curl"):
        raise Skip("pas de curl")
    args = ["curl", "-sS", "--http2", "-o", "/dev/null", "-w", "%{http_version} %{http_code}", "-A", ctx.agent,
            "--resolve", "%s:443:%s" % (ctx.host, ctx.address), "https://%s/" % ctx.host]
    if ctx.ca:
        args[1:1] = ["--cacert", ctx.ca]
    code, out = sh(args, timeout=60)
    if code != 0 or out.split()[:1] != ["2"] or not re.fullmatch(r"[23]\d\d", (out.split() + ["", ""])[1]):
        raise Fail("curl code %d : %s" % (code, out.strip()[:120]))
    return "HTTP/%s %s" % tuple(out.split()[:2])


# -- web ---------------------------------------------------------------------------------------------

@suite.test("P5", "proxy", "Web : connexion SOAP, puis GetInfo et REST avec recherche de route")
def web_lookup(ctx):
    token, headers = ctx.auth()
    res, fault = soap(ctx.host, ctx.address, ctx.tls, "GetInfoRequest", "urn:zimbraAccount", {"sections": "mbox"},
                      token, headers)
    if fault:
        raise Fail("GetInfo : " + fault)
    if res.get("name") != ctx.name:
        raise Fail("GetInfo répond pour un autre compte")
    status, _ = ctx.fetch("/service/home/~/inbox?fmt=json", headers)
    if status != 200:
        raise Fail("REST /service/home/~/inbox : HTTP %d" % status)
    return "GetInfo et REST en 200, routés par le jeton"


def message(ctx, subject, size):
    """A message to the account with a random attachment. Returns (bytes, sha256 of the attachment)."""
    blob = os.urandom(size)
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = ctx.name, ctx.name, subject
    msg.set_content("essai du proxy")
    msg.add_attachment(blob, maintype="application", subtype="octet-stream", filename="essai.bin")
    return msg.as_bytes(policy=policy.SMTP), sha(blob)


def attachment_sha(raw):
    for part in message_from_bytes(raw, policy=policy.default).iter_attachments():
        return sha(part.get_content())
    return None


@suite.test("P6", "proxy", "Web : un message de 5 Mo déposé par SOAP, sa pièce relue par REST, même empreinte")
def web_large(ctx):
    token, headers = ctx.auth()
    raw, digest = message(ctx, "essai proxy gros %s" % ctx.run_id, 5_000_000)
    t0 = time.monotonic()
    res, fault = soap(ctx.host, ctx.address, ctx.tls, "AddMsgRequest", "urn:zimbraMail",
                      {"m": {"l": "2", "content": {"_content": raw.decode("ascii")}}}, token, headers)
    up = time.monotonic() - t0
    if fault:
        raise Fail("AddMsg : " + fault)
    ident = res["m"][0]["id"]
    t0 = time.monotonic()
    status, body = ctx.fetch("/service/home/~/?id=%s&part=2" % ident, headers)
    down = time.monotonic() - t0
    if status != 200:
        raise Fail("REST de la pièce : HTTP %d" % status)
    if sha(body) != digest:
        raise Fail("pièce relue de %d octets, empreinte différente" % len(body))
    return "%.1f Mo montés en %.1f s, %d octets relus en %.1f s, même empreinte" % (len(raw) / 1e6, up, len(body), down)


# -- mail --------------------------------------------------------------------------------------------

def imap_find(m, subject):
    m.select("INBOX", readonly=True)
    _, found = m.search(None, "SUBJECT", '"%s"' % subject)
    ids = found[0].split() if found and found[0] else []
    if not ids:
        return None
    _, data = m.fetch(ids[-1], "(BODY.PEEK[])")
    return next(part[1] for part in data if isinstance(part, tuple))


def pop_find(p, subject):
    count, _ = p.stat()
    for i in range(count, 0, -1):
        raw = b"\r\n".join(p.retr(i)[1])
        if message_from_bytes(raw, policy=policy.default)["Subject"] == subject:
            return raw
    return None


@suite.test("P7", "proxy", "Courrier : remis sur 25 avec 1 Mo joint, relu par IMAP 993 et 143, POP3 995 et 110, "
            "même empreinte")
def mail_paths(ctx):
    name, password = ctx.account()
    subject = "essai proxy courrier %s" % ctx.run_id
    raw, digest = message(ctx, subject, 1_000_000)
    with smtplib.SMTP(ctx.host, 25, timeout=60) as s:
        s.sendmail(name, [name], raw)
    seen, end = [], time.monotonic() + 120
    # IMAP 993, AUTHENTICATE PLAIN when offered; the first read also waits for the delivery.
    while True:
        with imaplib.IMAP4_SSL(ctx.host, 993, ssl_context=ctx.tls, timeout=60) as m:
            if "AUTH=PLAIN" in m.capabilities:
                m.authenticate("PLAIN", lambda _: ("\0%s\0%s" % (name, password)).encode())
                how = "993 AUTHENTICATE PLAIN"
            else:
                m.login(name, password)
                how = "993 LOGIN (AUTH=PLAIN non annoncé)"
            got = imap_find(m, subject)
        if got or time.monotonic() > end:
            break
        time.sleep(3)
    if not got:
        raise Fail("message remis sur 25 pas arrivé en 120 s")
    seen.append((how, attachment_sha(got)))
    # IMAP 143, STARTTLS, then LOGIN with the password as a literal: what nginx parses on the way to the lookup.
    m = imaplib.IMAP4(ctx.host, 143, timeout=60)
    try:
        m.starttls(ssl_context=ctx.tls)
        m.literal = password.encode()
        typ, _ = m._simple_command("LOGIN", name)
        if typ != "OK":
            raise Fail("143 : LOGIN en littéral refusé")
        m.state = "AUTH"
        seen.append(("143 STARTTLS, LOGIN en littéral", attachment_sha(imap_find(m, subject) or b"")))
    finally:
        try:
            m.logout()
        except Exception:
            pass
    for port, how in ((995, "995"), (110, "110 STLS")):
        if port == 995:
            p = poplib.POP3_SSL(ctx.host, 995, context=ctx.tls, timeout=60)
        else:
            p = poplib.POP3(ctx.host, 110, timeout=60)
            p.stls(context=ctx.tls)
        try:
            p.user(name)
            p.pass_(password)
            seen.append((how, attachment_sha(pop_find(p, subject) or b"")))
        finally:
            p.quit()
    bad = [how for how, d in seen if d != digest]
    if bad:
        raise Fail("pièce absente ou différente par : " + ", ".join(bad))
    return "même empreinte par " + ", ".join(how for how, _ in seen)


# -- connections to mailboxd ---------------------------------------------------------------------------

def nginx_to_mailboxd():
    """Established connections from nginx to a port java listens on (mailboxd, its lookup extension)."""
    _, out = sh(["ss", "-Hltnp"])
    java = {int(line.split()[3].rsplit(":", 1)[1]) for line in out.splitlines() if '("java",' in line}
    _, out = sh(["ss", "-Htnp", "state", "established"])
    found = []
    for line in out.splitlines():
        cols = line.split()
        if len(cols) >= 4 and '("nginx",' in line and ":" in cols[3]:
            port = int(cols[3].rsplit(":", 1)[1])
            if port in java:
                found.append(port)
    return found


@suite.test("P8", "proxy", "Rafale de 60 requêtes : toutes servies, aucune connexion gardée vers mailboxd")
def burst(ctx):
    _, headers = ctx.auth()
    statuses = {}
    rest = 0
    for i in range(60):
        path, h = ("/service/home/~/inbox?fmt=json", headers) if i % 2 else ("/", None)
        status, _ = ctx.fetch(path, h)
        statuses[status] = statuses.get(status, 0) + 1
        rest += i % 2 and status == 200
    time.sleep(3)
    kept = nginx_to_mailboxd()
    detail = ", ".join("%d × %d" % (n, s) for s, n in sorted(statuses.items()))
    if any(s >= 400 for s in statuses) or rest != 30:
        raise Fail("réponses : %s ; REST en 200 : %d sur 30" % (detail, rest))
    if kept:
        raise Fail("%d connexion(s) de nginx vers mailboxd encore ouvertes 3 s après (ports %s) ; réponses %s"
                   % (len(kept), " ".join(map(str, sorted(set(kept)))), detail))
    return "réponses %s ; aucune connexion de nginx vers mailboxd 3 s après" % detail


# -- module routes -----------------------------------------------------------------------------------

def has_location(path):
    if not os.path.isdir(ROUTES):
        return False
    for f in sorted(os.listdir(ROUTES)):
        p = os.path.join(ROUTES, f)
        if os.path.isfile(p) and re.search(r"^\s*location\s+(\^~\s+)?%s\s*\{" % re.escape(path),
                                           open(p, encoding="utf-8", errors="replace").read(), re.M):
            return True
    return False


@suite.test("P9", "proxy", "Route /ds/ de l'office : santé servie, /ds/info et /ds/internal refusés")
def ds_route(ctx):
    if not has_location("/ds/"):
        raise Skip("pas de location /ds/ dans " + ROUTES)
    status, body = ctx.fetch("/ds/healthcheck")
    if status != 200 or body.strip() != b"true":
        raise Fail("/ds/healthcheck : HTTP %d, %r" % (status, body[:40]))
    refused = []
    for path in ("/ds/info/info.json", "/ds/internal/cluster/inactive"):
        status, _ = ctx.fetch(path)
        if status not in (403, 404):
            raise Fail("%s : HTTP %d" % (path, status))
        refused.append("%s %d" % (path, status))
    return "healthcheck true ; " + ", ".join(refused)


# -- IMAP login limit --------------------------------------------------------------------------------

def proxy_restart(ctx):
    code, out = zm("zmproxyctl restart", timeout=300)
    if code != 0:
        raise Fail("zmproxyctl restart code %d : %s" % (code, out.strip()[-160:]))
    # Waits on 443, not 993: a connection to 993 would count against the limit.
    end = time.monotonic() + 120
    while time.monotonic() < end:
        try:
            if ctx.fetch("/", timeout=10)[0] in (200, 302):
                return
        except OSError:
            pass
        time.sleep(2)
    raise Fail("le proxy ne répond pas sur 443 120 s après son redémarrage")


def restore_limit(ctx):
    before, ctx.limit_before = ctx.limit_before, None
    args = " ".join("%s %s" % (a, shlex.quote(before[a])) for a in LIMIT_ATTRS)
    code, out = zm("zmprov -l mcf " + args)
    print("limitation IMAP rendue (%s) : code %d" % (", ".join("%s=%s" % (a, before[a] or "''") for a in LIMIT_ATTRS),
                                                       code), flush=True)
    proxy_restart(ctx)


def imap_attempt(ctx, name, password):
    """One IMAPS connection and LOGIN, on a bare socket: ("ok", "") or ("refus", what the proxy said)."""
    with socket.create_connection((ctx.address, 993), 30) as s, ctx.tls.wrap_socket(s, server_hostname=ctx.host) as t:
        f = t.makefile("rb")
        greeting = f.readline().decode(errors="replace").strip()
        if not greeting.startswith("* OK"):
            return "refus", greeting
        t.sendall(('a1 LOGIN "%s" "%s"\r\n' % (name, password)).encode())
        while True:
            line = f.readline().decode(errors="replace").strip()
            if not line or line.startswith("a1 ") or line.startswith("* BYE"):
                break
        if line.startswith("a1 OK"):
            t.sendall(b"a2 LOGOUT\r\n")
            return "ok", ""
        return "refus", line


@suite.test("P10", "proxy", "Limitation des connexions IMAP : à %d par minute, la suivante refusée avec le message "
            "de Zimbra, POP3 non touché" % LIMIT)
def login_limit(ctx):
    if not ctx.limitation:
        raise Skip("sans --limitation")
    name, password = ctx.account()
    ctx.limit_before = {a: (zmprov_values("gcf " + a, a) or [""])[0] for a in LIMIT_ATTRS}
    message_text = (zmprov_values("gcf zimbraReverseProxyIpThrottleMsg", "zimbraReverseProxyIpThrottleMsg")
                    or ["Login rejected from this IP"])[0]
    code, out = zm("zmprov -l mcf %s %d %s 60" % (LIMIT_ATTRS[0], LIMIT, LIMIT_ATTRS[1]))
    if code != 0:
        raise Fail("zmprov mcf code %d : %s" % (code, out.strip()[-160:]))
    proxy_restart(ctx)
    outcomes = [imap_attempt(ctx, name, password) for _ in range(LIMIT + 2)]
    p = poplib.POP3_SSL(ctx.host, 995, context=ctx.tls, timeout=60)
    try:
        p.user(name)
        p.pass_(password)
        pop = "POP3 accepté"
    except poplib.error_proto as e:
        pop = "POP3 refusé : " + e.args[0].decode(errors="replace")[:80]
    finally:
        try:
            p.quit()
        except Exception:
            pass
    restore_limit(ctx)
    after = imap_attempt(ctx, name, password)
    accepted = 0
    while accepted < len(outcomes) and outcomes[accepted][0] == "ok":
        accepted += 1
    refusals = outcomes[accepted:]
    detail = "%d acceptée(s) puis %d refusée(s) : %s ; %s ; après retour du réglage : %s" % (
        accepted, len(refusals), refusals[0][1][:80] if refusals else "aucune", pop,
        "IMAP accepté" if after[0] == "ok" else "IMAP refusé : " + after[1][:80])
    if not refusals or any(r[0] != "refus" for r in refusals) or not all(message_text in r[1] for r in refusals):
        raise Fail(detail)
    if pop != "POP3 accepté" or after[0] != "ok":
        raise Fail(detail)
    if accepted != LIMIT:
        raise Warn(detail + " (compteur déjà entamé avant l'essai ?)")
    return detail


# -- logs --------------------------------------------------------------------------------------------

def new_lines(ctx, path):
    if not os.path.exists(path):
        return []
    with open(path, "rb") as f:
        size = os.path.getsize(path)
        f.seek(ctx.log_start[path] if ctx.log_start[path] <= size else 0)  # rotated: read it all
        return f.read().decode("utf-8", errors="replace").splitlines()


@suite.test("P11", "proxy", "Journaux du proxy pendant l'essai : aucune réponse 5xx à nos requêtes, rien au-dessus "
            "de [warn]")
def logs(ctx):
    time.sleep(1)
    statuses = {}
    for line in new_lines(ctx, ACCESS_LOG):
        if '"%s"' % ctx.agent in line:
            m = re.search(r'" (\d{3}) ', line)
            statuses[m.group(1) if m else "?"] = statuses.get(m.group(1) if m else "?", 0) + 1
    levels, kinds = {}, {}
    for line in new_lines(ctx, ERROR_LOG):
        m = re.match(r"^\S+ \S+ \[(\w+)\]", line)
        if not m:
            continue
        levels[m.group(1)] = levels.get(m.group(1), 0) + 1
        if m.group(1) in ("warn", "error", "crit", "alert", "emerg"):
            k = "[%s] %s" % (m.group(1), log_kind(line))
            kinds[k] = kinds.get(k, 0) + 1
    detail = "nos requêtes au journal d'accès : %s ; nginx.log : %s" % (
        ", ".join("%s × %d" % (s, n) for s, n in sorted(statuses.items())) or "aucune",
        ", ".join("%s %d" % (lvl, n) for lvl, n in sorted(levels.items())) or "rien")
    if not statuses:
        raise Fail(detail)
    if any(s.startswith("5") for s in statuses):
        raise Fail(detail)
    if kinds:
        raise Warn(detail + " ; " + " | ".join("%s (%d)" % (k, n) for k, n in sorted(kinds.items())))
    return detail


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hote", help="nom public du serveur (zmhostname par défaut)")
    ap.add_argument("--ip", help="adresse à joindre (celle du nom par défaut)")
    ap.add_argument("--groupes", help="identifiants à lancer, séparés par des virgules")
    ap.add_argument("--rapport", help="rapport JSON")
    ap.add_argument("--limitation", action="store_true",
                    help="essaie la limitation IMAP : deux réglages globaux changés une minute, puis rendus")
    args = ap.parse_args()
    if os.geteuid() != 0:
        fatal("à lancer en root, sur le serveur")
    ctx = Context(args)
    print("serveur %s (%s), domaine %s, essai %s\n" % (ctx.host, ctx.address, ctx.domain, ctx.run_id), flush=True)
    try:
        suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    finally:
        ctx.cleanup()
    return suite.report(args.rapport, {"host": ctx.host, "run": ctx.run_id})


if __name__ == "__main__":
    sys.exit(main())
