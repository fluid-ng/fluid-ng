#!/usr/bin/env python3
"""Tests of a fluid-ng server from another machine, as a client of the network would see it.

    python3 essais/exterieur.py --hote mail.example.org [--ip 192.0.2.10] [--ca ca.pem]
                                [--requete-ds requete.json] [--rapport exterieur.json]
                                [--console-ouverte non|ngadmin|tout]

What is exposed, which TLS versions are accepted, whether the MTA relays for anyone, and what a
forged X-Forwarded-* becomes. The forgeries need the server's own logs to be judged: this suite
writes markers into its report, and serveur.py --marqueurs reads them back on the server.
No account and no password are needed here.

With --console-ouverte, the operator says what the answers file chose for R0 (OPEN_CONSOLE), and that
this machine is outside ADMIN_NETWORKS: E1 then expects 9071 as declared and never 7071, and E8 checks
that Classic stays closed on 9071 while /ngadmin is open.
"""

import argparse
import concurrent.futures
import json
import os
import random
import secrets
import smtplib
import socket
import ssl
import sys
import urllib.parse
import warnings

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import (Connection, Fail, Skip, Suite, Warn, auth_token, console_mode, fatal, request, resolve,  # noqa: E402
                    tls_context)

suite = Suite("fluid-ng, tests from outside")

PUBLIC = {22: "ssh", 25: "smtp", 80: "http", 110: "pop3", 143: "imap", 443: "https", 465: "smtps", 587: "submission",
          993: "imaps", 995: "pop3s"}
# Reachable from outside, each of these bypasses the proxy or a filter.
INTERNAL = {7025: "LMTP (bypasses the antispam)", 7306: "MariaDB", 3306: "MariaDB", 11211: "memcached",
            8080: "mailboxd HTTP", 8443: "mailboxd HTTPS", 7110: "mailboxd POP", 7143: "mailboxd IMAP",
            7993: "mailboxd IMAPS", 7995: "mailboxd POP3S", 7072: "mailboxd (extensions)",
            7073: "mailboxd (SMTP authentication, saslauthd)", 7026: "milter", 8000: "Document Server",
            7084: "OnlyOffice relay", 7097: "fluid-ng-front", 7780: "spell checker", 10024: "amavis",
            10025: "postfix (return from amavis)", 10026: "amavis", 10027: "postjournal", 10028: "postfix (reinjection)",
            10029: "postfix (archiving)", 10030: "postfix (DKIM signing)", 10031: "policyd", 10032: "amavis",
            23232: "amavis-services (ZeroMQ)", 23233: "amavis-services (SNMP)", 7171: "zmconfigd"}
SENSITIVE = {7071: "administration console", 9071: "administration console (proxy)", 389: "LDAP", 636: "LDAPS"}
R0_MODES = {"non": "closed", "ngadmin": "open to /ngadmin only", "tout": "open to the whole console"}


class Context:
    def __init__(self, args):
        self.host = args.hote
        self.address = args.ip or resolve(self.host)
        if not self.address:
            fatal("address of %s not found: give --ip" % self.host)
        self.tls = tls_context(args.ca)
        self.domain = args.domaine or self.host
        self.ds_request = json.load(open(args.requete_ds, encoding="utf-8")) if args.requete_ds else None
        self.markers = {}
        self.console = args.console_ouverte  # R0 as declared, seen from outside ADMIN_NETWORKS
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            probe.connect((self.address, 443))
            self.source = probe.getsockname()[0]  # the address the server sees us from
        finally:
            probe.close()

    def https(self, path, **kw):
        return request(self.host, self.address, path, tls=self.tls, **kw)


def is_open(address, port, timeout=2):
    try:
        with socket.create_connection((address, port), timeout):
            return True
    except OSError:
        return False


@suite.test("E1", "exposition", "Only the public ports answer from the network",
            "direct access to an internal service: LMTP, MariaDB, memcached, mailboxd, Document Server")
def ports(ctx):
    # Zimbra's internal ranges whole: 7074 was found this way. It is zimbraDocumentEditingCallbackPort
    # (zimbra-attrs.xml, since 10.0.0); which process listens on it is not established. In
    # parallel: behind a firewall that drops, each closed port costs its whole timeout.
    every = sorted(set(PUBLIC) | set(INTERNAL) | set(SENSITIVE) | set(range(7000, 9000)) | set(range(10024, 10033)) |
                   {10663, 11211, 23232, 23233, 3306, 3310})
    with concurrent.futures.ThreadPoolExecutor(128) as pool:
        opened = [p for p, up in zip(every, pool.map(lambda p: is_open(ctx.address, p, 1.5), every)) if up]
    internal = ["%d %s" % (p, INTERNAL.get(p, "internal port")) for p in opened if p not in PUBLIC and p not in SENSITIVE]
    sensitive = ["%d %s" % (p, SENSITIVE[p]) for p in opened if p in SENSITIVE]
    public = ", ".join(str(p) for p in opened if p in PUBLIC)
    if ctx.console:
        return r0_ports(ctx, opened, internal, public)
    if internal:
        raise Fail("reachable: " + ", ".join(internal) + " (public: %s)" % public)
    if sensitive:
        raise Warn("reachable, should be kept for administration: " + ", ".join(sensitive) + " (public: %s)" % public)
    return "public: " + public


def r0_ports(ctx, opened, internal, public):
    """E1 under a declared R0, from outside ADMIN_NETWORKS: 7071 never reachable, 9071 as declared."""
    fails, warns = list(internal), ["%d %s" % (p, SENSITIVE[p]) for p in opened if p in (389, 636)]
    if 7071 in opened:
        fails.append("7071 %s, never open to the world" % SENSITIVE[7071])
    if 9071 in opened and ctx.console == "non":
        fails.append("9071 %s, while R0 is declared closed" % SENSITIVE[9071])
    if 9071 not in opened and ctx.console != "non":
        warns.append("9071 closed, while R0 is declared %s" % R0_MODES[ctx.console])
    if fails:
        raise Fail("reachable: " + ", ".join(fails) + " (public: %s)" % public)
    if warns:
        raise Warn("; ".join(warns) + " (public: %s)" % public)
    return "public: %s; R0 %s%s" % (public, R0_MODES[ctx.console], ", 9071 reachable" if 9071 in opened else "")


def handshake(port, ctx, version, server_name, address):
    """None if TLS `version` is accepted, else why not. Raises Skip if this client cannot offer it."""
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    c.check_hostname, c.verify_mode = False, ssl.CERT_NONE
    try:
        with warnings.catch_warnings():  # offering an old version is the point here
            warnings.simplefilter("ignore", DeprecationWarning)
            c.minimum_version = c.maximum_version = version
        c.set_ciphers("DEFAULT:@SECLEVEL=0")
    except (ValueError, ssl.SSLError) as e:
        raise Skip("this client cannot offer %s: %s" % (version.name, e))
    try:
        with socket.create_connection((address, port), 5) as s:
            with c.wrap_socket(s, server_hostname=server_name):
                return None
    except ssl.SSLError as e:
        if "NO_PROTOCOLS_AVAILABLE" in str(e) or "no protocols available" in str(e):
            raise Skip("this client cannot offer " + version.name)
        return e.reason or str(e)
    except OSError as e:
        return str(e)


@suite.test("E2", "exposition", "TLS 1.0 and 1.1 refused, TLS 1.2 accepted (443, 465, 993, 995)",
            "downgrade to a broken TLS version")
def tls_versions(ctx):
    accepted_old, refused_new, skipped = [], [], []
    for port in (443, 465, 993, 995):
        if not is_open(ctx.address, port):
            continue
        for version in (ssl.TLSVersion.TLSv1, ssl.TLSVersion.TLSv1_1):
            try:
                if handshake(port, ctx, version, ctx.host, ctx.address) is None:
                    accepted_old.append("%d %s" % (port, version.name))
            except Skip:
                skipped.append(version.name)
        why = handshake(port, ctx, ssl.TLSVersion.TLSv1_2, ctx.host, ctx.address)
        if why:
            refused_new.append("%d: %s" % (port, why))
    if accepted_old:
        raise Fail("accepted: " + ", ".join(accepted_old))
    if refused_new:
        raise Fail("TLS 1.2 refused: " + ", ".join(refused_new))
    if skipped:
        raise Warn("TLS 1.2 accepted; old versions not tried, this client does not offer them: " + ", ".join(sorted(set(skipped))))
    return "old versions refused"


class SMTPAt(smtplib.SMTP):
    """SMTP to an address, under a name: STARTTLS checks the certificate against the name."""

    def __init__(self, name, address, port, timeout=10):
        self.address = address
        super().__init__(name, port, timeout=timeout)

    def _get_socket(self, host, port, timeout):
        return socket.create_connection((self.address, port), timeout, self.source_address)


@suite.test("E3", "exposition", "Valid certificate on every TLS port",
            "server spoofing with a certificate the client should not have accepted")
def certificates(ctx):
    bad, ok = [], []
    for port in (443, 465, 993, 995):
        if not is_open(ctx.address, port):
            continue
        try:
            with socket.create_connection((ctx.address, port), 5) as s:
                with ctx.tls.wrap_socket(s, server_hostname=ctx.host):
                    ok.append(str(port))
        except ssl.SSLError as e:
            bad.append("%d: %s" % (port, e.reason or e))
    for port in (25, 587):
        try:
            with SMTPAt(ctx.host, ctx.address, port) as s:
                s.starttls(context=ctx.tls)
                ok.append("%d STARTTLS" % port)
        except (ssl.SSLError, smtplib.SMTPException) as e:
            bad.append("%d STARTTLS: %s" % (port, e))
        except OSError:
            pass
    if bad:
        raise Fail("; ".join(bad))
    return ", ".join(ok)


@suite.test("E4", "exposition", "The MTA does not relay for just anyone", "open relay: spam sent through the server")
def open_relay(ctx):
    with smtplib.SMTP(ctx.address, 25, timeout=30) as s:
        s.ehlo("essai.example")
        s.mail("<relais@example.org>")
        code, text = s.rcpt("<cible@example.net>")
        s.rset()
    if code < 400:
        raise Fail("RCPT to an outside domain accepted: %d %s" % (code, text.decode(errors="replace")))
    return "%d %s" % (code, text.decode(errors="replace")[:60])


@suite.test("E5", "forgerie", "Forged X-Forwarded-For, -Port and -Proto (judged by serveur.py --marqueurs)",
            "a client poses as another address in the audit and the access rules")
def forged_forwarding(ctx):
    account = "essai-xff-%s@%s" % (secrets.token_hex(4), ctx.domain)
    forged = "198.51.100.%d" % random.randint(1, 254)  # TEST-NET-2: never a real client
    token, fault = auth_token(ctx.host, ctx.address, ctx.tls, account, secrets.token_urlsafe(12),
                              headers={"X-Forwarded-For": forged, "X-Forwarded-Port": "1", "X-Forwarded-Proto": "gopher"})
    if token:
        raise Fail("an account that does not exist got a token")
    ctx.markers["xff"] = {"account": account, "forged": forged, "source": ctx.source}
    return "marker %s, forged address %s, source %s" % (account, forged, ctx.source)


@suite.test("E6", "forgerie", "Forged X-Forwarded-Host toward Document Server",
            "a client picks the host of the URLs that Document Server sends back")
def forged_host(ctx):
    if not ctx.ds_request:
        raise Skip("no signed request (serveur.py --requete-ds)")
    status, _, raw = ctx.https(ctx.ds_request["path"], method="POST", body=ctx.ds_request["body"],
                               headers={"Accept": "application/json", "X-Forwarded-Host": "evil.example",
                                        "X-Forwarded-Proto": "http"}, timeout=90)
    try:
        answer = json.loads(raw)
    except ValueError:
        raise Fail("HTTP %d, unreadable response" % status)
    url = answer.get("fileUrl", "")
    if not url:
        raise Fail("no fileUrl: error %s" % answer.get("error"))
    where = urllib.parse.urlsplit(url)
    ctx.markers["xfh"] = {"host": where.hostname, "scheme": where.scheme}
    if where.hostname != ctx.host or where.scheme != "https":
        raise Fail("fileUrl given on %s://%s" % (where.scheme, where.hostname))
    return "fileUrl on %s://%s" % (where.scheme, where.hostname)


@suite.test("E7", "exposition", "HTTP hardening headers", "downgrade to HTTP, software version shown")
def http_headers(ctx):
    _, headers, _ = ctx.https("/")
    notes = []
    if "strict-transport-security" not in headers:
        notes.append("no Strict-Transport-Security")
    server = headers.get("server", "")
    if any(ch.isdigit() for ch in server):
        notes.append("Server: " + server)
    status, _, _ = ctx.https("/", method="TRACE")
    if status < 400:
        notes.append("TRACE accepted (%d)" % status)
    if notes:
        raise Warn("; ".join(notes))
    return "HSTS, version hidden, TRACE refused"


# Classic under R0 "ngadmin": on 9071, nginx answers 403 to every path but /ngadmin (H5), whatever its spelling, to
# an address outside ADMIN_NETWORKS. Paths and statuses only: nothing here signs in.
CLASSIC_PATHS = ("/zimbraAdmin/", "/zimbraAdmin", "//zimbraAdmin/", "/ngadmin/../zimbraAdmin/", "/%7AimbraAdmin/",
                 "/service/admin/soap", "/ngadmin/../service/admin/soap", "/service/preauth")


def cookie_names(ctx, path):
    """GET on 9071: (status, the name of every cookie set), each Set-Cookie read, not the last one only."""
    conn = Connection(ctx.host, ctx.address, 9071, ctx.tls, 30)
    try:
        conn.request("GET", path)
        res = conn.getresponse()
        res.read()
        return res.status, [c.split("=", 1)[0].strip() for c in res.msg.get_all("Set-Cookie") or []]
    finally:
        conn.close()


@suite.test("E8", "exposition", "Classic closed to the network on 9071, /ngadmin open",
            "guessing an administrator's password through Classic, from any address")
def classic_closed(ctx):
    if ctx.console != "ngadmin":
        raise Skip("Classic open to the network by choice (--console-ouverte tout)" if ctx.console == "tout" else
                   "R0 not declared open to /ngadmin only (--console-ouverte ngadmin)")
    if not is_open(ctx.address, 9071, 5):
        raise Fail("9071 unreachable, while R0 is declared open to /ngadmin")
    wrong = []
    for path in CLASSIC_PATHS:
        status, _, _ = request(ctx.host, ctx.address, path, port=9071, tls=ctx.tls)
        if status != 403:
            wrong.append("%s: HTTP %d" % (path, status))
    status, headers, _ = request(ctx.host, ctx.address, "/ngadmin/", port=9071, tls=ctx.tls)
    if status != 303 or not headers.get("location", "").endswith("/ngadmin/connexion"):
        wrong.append("/ngadmin/: HTTP %d, not the redirect to the sign-in page" % status)
    status, cookies = cookie_names(ctx, "/ngadmin/connexion")
    if status != 200 or "ngadmin_csrf" not in cookies:
        wrong.append("/ngadmin/connexion: HTTP %d%s" % (status, ", without the console token" if status == 200 else ""))
    if wrong:
        raise Fail("; ".join(wrong))
    return "%d Classic paths at 403; /ngadmin/ redirects to the sign-in page, which is served" % len(CLASSIC_PATHS)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hote", required=True, help="public name of the server")
    ap.add_argument("--ip", help="address to reach (the name's address by default)")
    ap.add_argument("--ca", help="extra authority to trust, Zimbra's for instance")
    ap.add_argument("--domaine", help="domain of the accounts (the server name by default)")
    ap.add_argument("--requete-ds", help="signed request written by serveur.py --requete-ds")
    ap.add_argument("--groupes", help="groups or ids to run, comma-separated")
    ap.add_argument("--rapport", help="JSON report, to give afterwards to serveur.py --marqueurs")
    ap.add_argument("--console-ouverte", type=console_mode, metavar="non|ngadmin|tout",
                    help="R0 as the answers file chooses it (OPEN_CONSOLE), seen from a machine outside "
                         "ADMIN_NETWORKS")
    args = ap.parse_args()
    ctx = Context(args)
    print("server %s (%s), seen from %s\n" % (ctx.host, ctx.address, ctx.source))
    suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    code = suite.report(args.rapport, {"host": ctx.host, **ctx.markers})
    if args.rapport:
        print("markers for serveur.py --marqueurs: " + args.rapport)
    return code


if __name__ == "__main__":
    sys.exit(main())
