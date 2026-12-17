#!/usr/bin/env python3
"""Tests of a fluid-ng server from another machine, as a client of the network would see it.

    python3 essais/exterieur.py --hote mail.example.org [--ip 192.0.2.10] [--ca ca.pem]
                                [--requete-ds requete.json] [--rapport exterieur.json]
                                [--console-ouverte non|ngadmin|tout]

What is exposed, which TLS versions are accepted, and whether the MTA relays for anyone.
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

suite = Suite("fluid-ng, essais depuis l'extérieur")

PUBLIC = {22: "ssh", 25: "smtp", 80: "http", 110: "pop3", 143: "imap", 443: "https", 465: "smtps", 587: "submission",
          993: "imaps", 995: "pop3s"}
# Reachable from outside, each of these bypasses the proxy or a filter.
INTERNAL = {7025: "LMTP (contourne l'antispam)", 7306: "MariaDB", 3306: "MariaDB", 11211: "memcached",
            8080: "mailboxd HTTP", 8443: "mailboxd HTTPS", 7110: "mailboxd POP", 7143: "mailboxd IMAP",
            7993: "mailboxd IMAPS", 7995: "mailboxd POP3S", 7072: "mailboxd (extensions)",
            7073: "mailboxd (authentification SMTP, saslauthd)", 7026: "milter", 8000: "Document Server",
            7084: "relais OnlyOffice", 7097: "fluid-ng-front", 7780: "correcteur", 10024: "amavis",
            10025: "postfix (retour d'amavis)", 10026: "amavis", 10027: "postjournal", 10028: "postfix (réinjection)",
            10029: "postfix (archivage)", 10030: "postfix (signature DKIM)", 10031: "policyd", 10032: "amavis",
            23232: "amavis-services (ZeroMQ)", 23233: "amavis-services (SNMP)", 7171: "zmconfigd"}
SENSITIVE = {7071: "console d'administration", 9071: "console d'administration (proxy)", 389: "LDAP", 636: "LDAPS"}
R0_MODES = {"non": "fermé", "ngadmin": "ouvert à /ngadmin seul", "tout": "ouvert à toute la console"}


class Context:
    def __init__(self, args):
        self.host = args.hote
        self.address = args.ip or resolve(self.host)
        if not self.address:
            fatal("adresse de %s introuvable : donnez --ip" % self.host)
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


@suite.test("E1", "exposition", "Seuls les ports publics répondent depuis le réseau",
            "accès direct à un service interne : LMTP, MariaDB, memcached, mailboxd, Document Server")
def ports(ctx):
    # Zimbra's internal ranges whole: 7074 was found this way. It is zimbraDocumentEditingCallbackPort
    # (zimbra-attrs.xml, since 10.0.0); which process listens on it is not established. In
    # parallel: behind a firewall that drops, each closed port costs its whole timeout.
    every = sorted(set(PUBLIC) | set(INTERNAL) | set(SENSITIVE) | set(range(7000, 9000)) | set(range(10024, 10033)) |
                   {10663, 11211, 23232, 23233, 3306, 3310})
    with concurrent.futures.ThreadPoolExecutor(128) as pool:
        opened = [p for p, up in zip(every, pool.map(lambda p: is_open(ctx.address, p, 1.5), every)) if up]
    internal = ["%d %s" % (p, INTERNAL.get(p, "port interne")) for p in opened if p not in PUBLIC and p not in SENSITIVE]
    sensitive = ["%d %s" % (p, SENSITIVE[p]) for p in opened if p in SENSITIVE]
    public = ", ".join(str(p) for p in opened if p in PUBLIC)
    if ctx.console:
        return r0_ports(ctx, opened, internal, public)
    if internal:
        raise Fail("joignables : " + ", ".join(internal) + " (publics : %s)" % public)
    if sensitive:
        raise Warn("joignables, à réserver à l'administration : " + ", ".join(sensitive) + " (publics : %s)" % public)
    return "publics : " + public


def r0_ports(ctx, opened, internal, public):
    """E1 under a declared R0, from outside ADMIN_NETWORKS: 7071 never reachable, 9071 as declared."""
    fails, warns = list(internal), ["%d %s" % (p, SENSITIVE[p]) for p in opened if p in (389, 636)]
    if 7071 in opened:
        fails.append("7071 %s, jamais ouvert au monde" % SENSITIVE[7071])
    if 9071 in opened and ctx.console == "non":
        fails.append("9071 %s, alors que R0 est déclaré fermé" % SENSITIVE[9071])
    if 9071 not in opened and ctx.console != "non":
        warns.append("9071 fermé, alors que R0 est déclaré %s" % R0_MODES[ctx.console])
    if fails:
        raise Fail("joignables : " + ", ".join(fails) + " (publics : %s)" % public)
    if warns:
        raise Warn(" ; ".join(warns) + " (publics : %s)" % public)
    return "publics : %s ; R0 %s%s" % (public, R0_MODES[ctx.console], ", 9071 joignable" if 9071 in opened else "")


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
        raise Skip("ce client ne sait pas proposer %s : %s" % (version.name, e))
    try:
        with socket.create_connection((address, port), 5) as s:
            with c.wrap_socket(s, server_hostname=server_name):
                return None
    except ssl.SSLError as e:
        if "NO_PROTOCOLS_AVAILABLE" in str(e) or "no protocols available" in str(e):
            raise Skip("ce client ne sait pas proposer " + version.name)
        return e.reason or str(e)
    except OSError as e:
        return str(e)


@suite.test("E2", "exposition", "TLS 1.0 et 1.1 refusés, TLS 1.2 accepté (443, 465, 993, 995)",
            "rétrogradation vers une version de TLS cassée")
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
            refused_new.append("%d : %s" % (port, why))
    if accepted_old:
        raise Fail("acceptés : " + ", ".join(accepted_old))
    if refused_new:
        raise Fail("TLS 1.2 refusé : " + ", ".join(refused_new))
    if skipped:
        raise Warn("TLS 1.2 accepté ; versions anciennes non essayées, ce client ne les propose pas : " + ", ".join(sorted(set(skipped))))
    return "anciennes versions refusées"


class SMTPAt(smtplib.SMTP):
    """SMTP to an address, under a name: STARTTLS checks the certificate against the name."""

    def __init__(self, name, address, port, timeout=10):
        self.address = address
        super().__init__(name, port, timeout=timeout)

    def _get_socket(self, host, port, timeout):
        return socket.create_connection((self.address, port), timeout, self.source_address)


@suite.test("E3", "exposition", "Certificat valide sur chaque port TLS",
            "usurpation du serveur par un certificat que le client n'aurait pas dû accepter")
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
            bad.append("%d : %s" % (port, e.reason or e))
    for port in (25, 587):
        try:
            with SMTPAt(ctx.host, ctx.address, port) as s:
                s.starttls(context=ctx.tls)
                ok.append("%d STARTTLS" % port)
        except (ssl.SSLError, smtplib.SMTPException) as e:
            bad.append("%d STARTTLS : %s" % (port, e))
        except OSError:
            pass
    if bad:
        raise Fail(" ; ".join(bad))
    return ", ".join(ok)


@suite.test("E4", "exposition", "Le MTA ne relaie pas pour n'importe qui", "relais ouvert : envoi de spam par le serveur")
def open_relay(ctx):
    with smtplib.SMTP(ctx.address, 25, timeout=30) as s:
        s.ehlo("essai.example")
        s.mail("<relais@example.org>")
        code, text = s.rcpt("<cible@example.net>")
        s.rset()
    if code < 400:
        raise Fail("RCPT vers un domaine extérieur accepté : %d %s" % (code, text.decode(errors="replace")))
    return "%d %s" % (code, text.decode(errors="replace")[:60])


@suite.test("E7", "exposition", "En-têtes HTTP de durcissement", "rétrogradation en HTTP, version du logiciel affichée")
def http_headers(ctx):
    _, headers, _ = ctx.https("/")
    notes = []
    if "strict-transport-security" not in headers:
        notes.append("pas de Strict-Transport-Security")
    server = headers.get("server", "")
    if any(ch.isdigit() for ch in server):
        notes.append("Server: " + server)
    status, _, _ = ctx.https("/", method="TRACE")
    if status < 400:
        notes.append("TRACE accepté (%d)" % status)
    if notes:
        raise Warn(" ; ".join(notes))
    return "HSTS, version masquée, TRACE refusé"


# Classic under R0 « ngadmin »: on 9071, nginx answers 403 to every path but /ngadmin (H5), whatever its spelling, to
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


@suite.test("E8", "exposition", "Classic fermé au réseau sur 9071, /ngadmin ouvert",
            "devinette du mot de passe d'un administrateur par Classic, depuis n'importe quelle adresse")
def classic_closed(ctx):
    if ctx.console != "ngadmin":
        raise Skip("Classic ouvert au réseau par choix (--console-ouverte tout)" if ctx.console == "tout" else
                   "R0 non déclaré ouvert à /ngadmin seul (--console-ouverte ngadmin)")
    if not is_open(ctx.address, 9071, 5):
        raise Fail("9071 injoignable, alors que R0 est déclaré ouvert à /ngadmin")
    wrong = []
    for path in CLASSIC_PATHS:
        status, _, _ = request(ctx.host, ctx.address, path, port=9071, tls=ctx.tls)
        if status != 403:
            wrong.append("%s : HTTP %d" % (path, status))
    status, headers, _ = request(ctx.host, ctx.address, "/ngadmin/", port=9071, tls=ctx.tls)
    if status != 303 or not headers.get("location", "").endswith("/ngadmin/connexion"):
        wrong.append("/ngadmin/ : HTTP %d, pas le renvoi vers la connexion" % status)
    status, cookies = cookie_names(ctx, "/ngadmin/connexion")
    if status != 200 or "ngadmin_csrf" not in cookies:
        wrong.append("/ngadmin/connexion : HTTP %d%s" % (status, ", sans le jeton de la console" if status == 200 else ""))
    if wrong:
        raise Fail(" ; ".join(wrong))
    return "%d chemins de Classic en 403 ; /ngadmin/ renvoie vers la connexion, qui est servie" % len(CLASSIC_PATHS)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hote", required=True, help="nom public du serveur")
    ap.add_argument("--ip", help="adresse à joindre (celle du nom par défaut)")
    ap.add_argument("--ca", help="autorité de plus à croire, celle de Zimbra par exemple")
    ap.add_argument("--domaine", help="domaine des comptes (le nom du serveur par défaut)")
    ap.add_argument("--requete-ds", help="requête signée écrite par serveur.py --requete-ds")
    ap.add_argument("--groupes", help="groupes ou identifiants à lancer, séparés par des virgules")
    ap.add_argument("--rapport", help="rapport JSON, à donner ensuite à serveur.py --marqueurs")
    ap.add_argument("--console-ouverte", type=console_mode, metavar="non|ngadmin|tout",
                    help="R0 tel que le fichier de réponses le choisit (OPEN_CONSOLE), vu d'une machine hors "
                         "d'ADMIN_NETWORKS")
    args = ap.parse_args()
    ctx = Context(args)
    print("serveur %s (%s), vu depuis %s\n" % (ctx.host, ctx.address, ctx.source))
    suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    code = suite.report(args.rapport, {"host": ctx.host, **ctx.markers})
    if args.rapport:
        print("marqueurs pour serveur.py --marqueurs : " + args.rapport)
    return code


if __name__ == "__main__":
    sys.exit(main())
