#!/usr/bin/env python3
"""Tests of an installed fluid-ng server, run as root on the server itself.

    sudo python3 essais/serveur.py [--rapport serveur.json] [--groupes installation,securite]
                                   [--marqueurs exterieur.json] [--sans-comptes]
                                   [--console-ouverte non|ngadmin|tout]

Four groups: installation, fonctionnel, amavis, securite. A security test names the attack it replays.
The tests create throwaway accounts in the default class of service, with random passwords given
to zmprov by stdin and never printed, and delete them at the end, whatever happens.


S17 onward check what R0 relies on, the administration console open to the network. They read its
state on the server itself: the loaded firewall table and the module routes of nginx. Where these
do not tell (no table of the installer), --console-ouverte says what the answers file chose
(OPEN_CONSOLE).
"""

import argparse
import base64
import grp
import hashlib
import hmac
import html
import http.client
import http.cookiejar
import imaplib
import ipaddress
import json
import os
import poplib
import pwd
import re
import secrets
import shlex
import smtplib
import socket
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from email.message import EmailMessage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import (Connection, Fail, Skip, Suite, Warn, auth_token, console_mode, fatal, request, resolve,  # noqa: E402
                    soap, tls_context)

ZIMBRA = "/opt/zimbra"
CA = ZIMBRA + "/conf/ca/ca.pem"
OO = ZIMBRA + "/onlyoffice"
DS_CONFIG = OO + "/documentserver/server/Common/config/local.json"
# The installer's state directory and the proxy's include directory, under the new names once the renaming's GA is on the
# server (the GA 134: the installer works in /root/fluid-ng-installer, the routes are under the fluid-ng directory), the
# old ones before it. Both are read when both exist, the new one first: the proxy of the renaming includes both directories
# (zm-nginx-conf 0012), a file left in the old one is read by nginx, so it is read here; a server of before the renaming
# has the old one alone.
INSTALLER_DIRS = [d for d in ("/root/fluid-ng-installer", "/root/zcs-ng-installer") if os.path.isdir(d)] or ["/root/zcs-ng-installer"]
ROUTE_DIRS = [d for d in ("/etc/fluid-ng/nginx.d", "/etc/zcs-ng/nginx.d") if os.path.isdir(d)] or ["/etc/zcs-ng/nginx.d"]
ROUTES = " et ".join(ROUTE_DIRS)   # for the messages


def route_files(suffix=""):
    """[(directory, name, path)] of the files of the route directories, the new directory first, names sorted."""
    return [(d, f, os.path.join(d, f)) for d in ROUTE_DIRS if os.path.isdir(d) for f in sorted(os.listdir(d)) if f.endswith(suffix)]
NGINX_INCLUDES = ZIMBRA + "/conf/nginx/includes"

suite = Suite("fluid-ng, essais du serveur")


# Commands never see the terminal the essays run in (screen, tmux, an SSH session with a tty), as under cron:
# - zmprov without a command, its commands on stdin, turns on line editing, which takes the controlling terminal
#   when there is one (stty on /dev/tty) and waits there: a session of its own leaves it none;
# - a question (zmprov's confirm, in LDAP mode) reads stdin: without input, it reads /dev/null, not the keyboard.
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


def hide(text, *names):
    """The text without these names (accounts, passwords, server, domain): what the essays print has none of them."""
    for name in sorted({n for n in names if n}, key=len, reverse=True):
        text = text.replace(name, "…")
    return text


class Context:
    def __init__(self, args):
        _, out = zm("zmhostname")
        self.host = args.hote or out.strip().splitlines()[-1]
        self.address = args.ip or resolve(self.host)
        if not self.address:
            fatal("adresse de %s introuvable : donnez --ip" % self.host)
        self.tls = tls_context(CA if os.path.exists(CA) else None)
        self.domain = (zmprov_values("gcf zimbraDefaultDomainName", "zimbraDefaultDomainName") or [self.host])[0]
        self.server_id = (zmprov_values("gs %s zimbraId" % self.host, "zimbraId") or [""])[0]
        # The proxy's mode, the server's or else the global one: « redirect » is what our installation sets, but an
        # upgrade keeps the administrator's choice, and « https » does not open port 80 at all.
        self.proxy_mode = (zmprov_values("gs %s zimbraReverseProxyMailMode" % self.host, "zimbraReverseProxyMailMode")
                           or zmprov_values("gcf zimbraReverseProxyMailMode", "zimbraReverseProxyMailMode")
                           or ["redirect"])[0]
        self.zdocument = "/zdocument/" + base64.b64encode(self.server_id.encode()).decode()
        self.with_accounts = not args.sans_comptes
        self.markers = json.load(open(args.marqueurs, encoding="utf-8")) if args.marqueurs else None
        self.run_id = "%x" % int(time.time())
        self.accounts = {}  # name -> password, for this run only
        self.declared = args.console_ouverte  # R0 as the answers file says it, when the operator gives it
        self.secrets = []  # TOTP secrets of this run's accounts, hidden like their passwords
        self.totp = {}  # name -> codes of an account this run enrolled
        self._admins = self._console = self._tfa = None
        self.zimbra_uid = pwd.getpwnam("zimbra").pw_uid
        self.zimbra_gids = {g.gr_gid for g in grp.getgrall() if "zimbra" in g.gr_mem} | {pwd.getpwnam("zimbra").pw_gid}
        self._services = None

    def https(self, path, **kw):
        return request(self.host, self.address, path, tls=self.tls, **kw)

    def services_enabled(self):
        """The server's zimbraServiceEnabled, read once per run. A server always has some: an empty read is a failed
        one, said by every essay that needs it, and read again by the next."""
        if self._services is None:
            services = set(zmprov_values("gs %s zimbraServiceEnabled" % self.host, "zimbraServiceEnabled"))
            if not services:
                raise Fail("zimbraServiceEnabled du serveur illisible")
            self._services = services
        return self._services

    def masked(self, text, *names):
        """The text without the server's name, the domain, the test accounts, their passwords and TOTP secrets, nor
        these names."""
        accounts = [part for a in self.accounts for part in (a, a.split("@")[0])]
        return hide(text, self.host, self.domain, *accounts, *self.accounts.values(), *self.secrets, *names)

    def account(self, letter, attrs=()):
        """The run's account of this letter, created at its first use with these (attribute, value) pairs: set at
        creation, before mailboxd has the account in its cache."""
        if not self.with_accounts:
            raise Skip("sans comptes (--sans-comptes)")
        name = "essai-%s-%s@%s" % (letter, self.run_id, self.domain)
        if name not in self.accounts:
            password = secrets.token_urlsafe(24)
            extra = "".join(" %s %s" % pair for pair in attrs)
            # Through mailboxd (zmprov without -l), as an administrator would: with the second factor mandatory, the
            # direct LDAP path refuses zimbraFeatureTwoFactorAuth* (its JVM does not have the extension deployed),
            # while mailboxd, where it is, accepts them. In batch mode a zmprov command is judged by its ERROR
            # lines; the whole output, masked, goes into the report.
            code, out = zm("zmprov", stdin="ca %s %s displayName 'Essai %s'%s\n" % (name, password, letter.upper(), extra))
            if code != 0 or re.search(r"^ERROR", out, re.M):
                raise Fail("création du compte d'essai refusée (zmprov par mailboxd, rc=%d) : %s"
                           % (code, self.masked(out, name, name.split("@")[0], password)))
            self.accounts[name] = password
            # mailboxd creates the mailbox on first use, and with it, for each of the first mailboxes, a database
            # mboxgroup<n> of some twenty tables. On slow storage that took 45 to 90 s (2026-11-08, VM on a ZFS pool
            # of disks), during which deliveries and SOAP calls of other mailboxes wait: the timed tests failed on a
            # 30 s read timeout. The mailbox is made here, with time to spare, so that they measure the service.
            # zmmailbox gives up on its own read timeout while mailboxd goes on creating: ask again until it answers.
            t0 = time.monotonic()
            while True:
                code, out = zm("zmmailbox -z -m %s gaf" % name, timeout=300)
                if code == 0 or time.monotonic() - t0 > 600:
                    break
                time.sleep(5)
            if code != 0:
                raise Fail("boîte du compte d'essai non créée en 600 s : " + self.masked(out)[-200:])
            if time.monotonic() - t0 > 20:
                print("note : création de la boîte du compte d'essai %s en %d s (stockage lent ?)"
                      % (letter, time.monotonic() - t0))
        return name, self.accounts[name]

    def cleanup(self):
        if not self.accounts:
            return
        # Not -l: in LDAP mode, zmprov would leave the mailbox and its blobs behind, after a prompt.
        zm("zmprov", stdin="".join("da %s\n" % a for a in self.accounts))
        left = [a for a in self.accounts if zm("zmprov -l ga %s zimbraId" % a)[0] == 0]
        # By letter: with the run's number, printed at the start, they make the addresses, which are not printed.
        letters = ", ".join(a.split("-")[1] for a in left)
        rest = ", restants : %d (lettres %s)" % (len(left), letters) if left else ""
        print("comptes d'essai supprimés : %d%s" % (len(self.accounts) - len(left), rest))


def writable_by_zimbra(ctx, path, depth=0):
    """Whether the zimbra user can change this path, or replace it through a parent directory or
    the target of a link. Returns the weak point, or None."""
    p = os.path.abspath(path)
    while True:
        try:
            st = os.lstat(p)
        except FileNotFoundError:
            return None
        mode = st.st_mode
        if stat.S_ISLNK(mode):  # a link's own mode means nothing: its owner and its target do
            if st.st_uid == ctx.zimbra_uid:
                return p
            if depth < 8:
                weak = writable_by_zimbra(ctx, os.path.join(os.path.dirname(p), os.readlink(p)), depth + 1)
                if weak:
                    return weak
        elif st.st_uid == ctx.zimbra_uid or (mode & stat.S_IWGRP and st.st_gid in ctx.zimbra_gids) or \
                (mode & stat.S_IWOTH and not (stat.S_ISDIR(mode) and mode & stat.S_ISVTX)):
            return p
        if p == "/":
            return None
        p = os.path.dirname(p)


# -- installation ----------------------------------------------------------------------------------

@suite.test("I1", "installation", "Tous les services Zimbra tournent")
def services(ctx):
    _, out = zm("zmcontrol status", timeout=300)
    rows = re.findall(r"^\s*(\S[^\n]*?)\s{2,}(Running|Stopped)\s*$", out, re.M)
    if not rows:
        raise Fail("zmcontrol status illisible : " + out[:200])
    stopped = [name for name, state in rows if state != "Running"]
    if stopped:
        raise Fail("arrêtés : " + ", ".join(stopped))
    return "%d services" % len(rows)


@suite.test("I2", "installation", "Version installée")
def version(ctx):
    _, out = zm("zmcontrol -v")
    return out.strip().splitlines()[-1] if out.strip() else "inconnue"


@suite.test("I3", "installation", "Rien de secret ne traîne après l'installation",
            "lecture des mots de passe d'installation par un autre utilisateur du système")
def installer_leftovers(ctx):
    bad = []
    for inst in INSTALLER_DIRS:
        if not os.path.isdir(inst):
            continue
        for name in os.listdir(inst):
            st = os.stat(os.path.join(inst, name))
            if name.startswith("zmconfig"):
                bad.append("%s/%s n'a pas été effacé" % (inst, name))
            elif st.st_uid != 0 or st.st_mode & 0o077:
                bad.append("%s/%s en %o" % (inst, name, st.st_mode & 0o777))
    for name in os.listdir(ZIMBRA):
        if name.startswith("config."):
            st = os.stat(os.path.join(ZIMBRA, name))
            if st.st_mode & 0o077:
                bad.append("%s/%s en %o" % (ZIMBRA, name, st.st_mode & 0o777))
    if bad:
        raise Fail(" ; ".join(bad))
    return "rien de lisible au-delà de root"


# A passage directory of the installer, as prepare-upgrade names it (date +%Y%m%d-%H%M%S).
PASSAGE_NAME = re.compile(r"[0-9]{8}-[0-9]{6}")


def last_upgrade_state():
    """The state file of the last upgrade: maj/etat while one is under way; after reopen, which files it as
    maj/<AAAAMMJJ-HHMMSS>/etat, the newest passage (by name) that has one. A passage without one is skipped: the state
    is written when access closes, so a prepare-upgrade refused before that left no upgrade there. None without any."""
    for inst in INSTALLER_DIRS:
        if os.path.isfile(os.path.join(inst, "maj", "etat")):
            return os.path.join(inst, "maj", "etat")
    # The newest passage by name over the two directories (a passage of before the renaming is under the old one).
    passages = []
    for inst in INSTALLER_DIRS:
        maj = os.path.join(inst, "maj")
        try:
            passages += [(n, os.path.join(maj, n)) for n in os.listdir(maj) if PASSAGE_NAME.fullmatch(n)]
        except OSError:
            continue
    for n, d in sorted(passages, reverse=True):
        if os.path.isfile(os.path.join(d, "etat")):
            return os.path.join(d, "etat")
    return None


def last_upgrade_failed_units():
    """The units in failure before the last upgrade, as the installer surveyed them (releve-avant.failed in the
    passage directory, DIR= in its state file, last_upgrade_state), and that directory's name; (None, None) without
    that survey."""
    state = last_upgrade_state()
    if state is None:
        return None, None
    try:
        with open(state) as f:
            dirs = [line[4:].strip() for line in f if line.startswith("DIR=/")]
        with open(os.path.join(dirs[-1], "releve-avant.failed")) as f:
            return {line.strip() for line in f if line.strip()}, os.path.basename(dirs[-1].rstrip("/"))
    except (OSError, IndexError):
        return None, None


@suite.test("I4", "installation", "Aucune unité systemd en échec, ou aucune de plus qu'avant la dernière mise à jour")
def failed_units(ctx):
    if not os.path.isdir("/run/systemd/system"):
        raise Skip("sans systemd")
    code, out = sh(["systemctl", "list-units", "--failed", "--plain", "--no-legend"])
    if code != 0:
        raise Fail("systemctl list-units --failed illisible (rc=%d) : %s" % (code, ctx.masked(out[:200])))
    now = {line.split()[0] for line in out.splitlines() if line.strip()}
    before, passage = last_upgrade_failed_units()
    if before is None:
        if now:
            raise Warn(ctx.masked("en échec, sans relevé d'avant une mise à jour : %s ; systemctl status <unité>"
                                  % ", ".join(sorted(now))))
        return "aucune"
    new, old = sorted(now - before), sorted(now & before)
    already = " (déjà en échec avant : %s)" % ", ".join(old) if old else ""
    if new:
        raise Fail(ctx.masked("en échec depuis la mise à jour %s : %s%s ; systemctl status <unité>"
                              % (passage, ", ".join(new), already)))
    if old:
        raise Warn(ctx.masked("aucune de plus qu'avant la mise à jour %s, mais déjà en échec avant : %s"
                              % (passage, ", ".join(old))))
    return "aucune (relevé d'avant la mise à jour %s)" % passage


@suite.test("I5", "installation", "Les dossiers temporaires de nginx sont à zimbra",
            "gros envois du webmail en 500 (un nginx -t tapé en root les met à nobody)")
def nginx_tmp_owner(ctx):
    base = os.path.join(ZIMBRA, "data", "tmp", "nginx")
    if not os.path.isdir(base):
        raise Skip("pas de %s" % base)
    bad = []
    for name in ("client", "proxy", "fastcgi"):
        path = os.path.join(base, name)
        if not os.path.isdir(path):
            continue
        st = os.stat(path)
        try:
            owner = pwd.getpwuid(st.st_uid).pw_name
        except KeyError:
            owner = str(st.st_uid)
        if owner != "zimbra":
            bad.append("%s à %s" % (name, owner))
    if bad:
        raise Fail("%s : les workers de nginx sont zimbra, un corps de requête plus gros que le tampon tombe en 500 ; "
                   "chown -R zimbra:zimbra %s/{client,proxy,fastcgi}, ou configure" % (", ".join(bad), base))
    return "client, proxy et fastcgi à zimbra"


# -- fonctionnel -----------------------------------------------------------------------------------


@suite.test("F1", "fonctionnel", "HTTPS par le proxy, certificat valide pour le nom public")
def https_login(ctx):
    status, _, _ = ctx.https("/")
    if status not in (200, 302):
        raise Fail("HTTP %d" % status)
    return "HTTP %d" % status


def port80(ctx, path):
    """Port 80 as zimbraReverseProxyMailMode wants it. Returns (status, headers, body), or None when the port is closed
    as « https » wants; raises Fail when the port does not behave as the mode says."""
    try:
        res = request(ctx.host, ctx.address, path, port=80, tls=False, timeout=10)
    except OSError as e:
        if ctx.proxy_mode == "https":
            return None
        raise Fail("port 80 : %s, alors que zimbraReverseProxyMailMode=%s l'ouvre" % (e, ctx.proxy_mode))
    if ctx.proxy_mode == "https":
        # As the installer's status: said, not counted against our installation (an ACME responder, for instance).
        raise Skip("port 80 : HTTP %d, alors que zimbraReverseProxyMailMode=https ne l'ouvre pas : un autre service y répond"
                   % res[0])
    if ctx.proxy_mode not in ("redirect", "http", "both", "mixed"):
        raise Fail("zimbraReverseProxyMailMode=%s inconnu" % ctx.proxy_mode)
    return res


@suite.test("F2", "fonctionnel", "HTTP renvoie vers HTTPS, ou se tait en mode https")
def http_redirect(ctx):
    res = port80(ctx, "/")
    if res is None:
        return "port 80 fermé, comme le veut zimbraReverseProxyMailMode=https"
    status, headers, _ = res
    target = headers.get("location", "")
    if ctx.proxy_mode != "redirect":
        if status >= 500:
            raise Fail("HTTP %d en mode %s" % (status, ctx.proxy_mode))
        return "HTTP %d en mode %s" % (status, ctx.proxy_mode)
    if status not in (301, 302, 307, 308) or not target.startswith("https://"):
        raise Fail("HTTP %d vers %r" % (status, target))
    return "%d vers %s" % (status, target)


def token_of(ctx, letter):
    name, password = ctx.account(letter)
    token, fault = auth_token(ctx.host, ctx.address, ctx.tls, name, password)
    if not token:
        raise Fail("AuthRequest refusée : " + fault)
    return name, token


@suite.test("F3", "fonctionnel", "Connexion SOAP d'un compte par le proxy")
def soap_auth(ctx):
    token_of(ctx, "a")
    return "jeton reçu"


# F12 logs into the web client as a browser does. F3 is SOAP: a class of service left on a client the server no longer
# has, such as « modern », which the upgrade removes, only shows here. login.jsp then hands the page to that client,
# whose path answers 404.
CLASSIC_MARKERS = ("launchZCS", "ZmZimbraMail", "appContextPath")
MODERN_MARKERS = ("modern.jsp", "/modern/")
LOGIN_ERROR_MARKER = "ZLoginErrorPanel"
LOGIN_CSRF_INPUT = re.compile(r"<input\b[^>]*\bname\s*=\s*[\"']login_csrf[\"'][^>]*>", re.I)
INPUT_VALUE = re.compile(r"\bvalue\s*=\s*[\"']([^\"']*)[\"']", re.I)
# Sent as a browser of today: the server answers the essay as it answers users.
BROWSER_UA = "Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"


def login_csrf(html):
    """The login_csrf of the login form, or None."""
    tag = LOGIN_CSRF_INPUT.search(html)
    value = INPUT_VALUE.search(tag.group(0)) if tag else None
    return value.group(1) if value else None


def web_client_problems(status, path, html, token_set):
    """What keeps the page after login from being the Classic client. Returns (Classic markers found, problems)."""
    classic = [m for m in CLASSIC_MARKERS if m in html]
    modern = [m for m in MODERN_MARKERS if m in html or m in path]
    problems = []
    if status != 200:
        problems.append("HTTP %d au lieu de 200" % status)
    if modern:
        problems.append("marqueur de l'interface moderne présent (%s)" % ", ".join(modern))
    if LOGIN_ERROR_MARKER in html:
        problems.append("panneau d'erreur de connexion présent (%s)" % LOGIN_ERROR_MARKER)
    if not classic:
        problems.append("aucun marqueur du client Classic (%s)" % ", ".join(CLASSIC_MARKERS))
    if not token_set:
        problems.append("pas de cookie ZM_AUTH_TOKEN")
    return classic, problems


def script_cookie(host, name, value):
    """A cookie as the login page's script sets it: for this host only, on /, for the session."""
    return http.cookiejar.Cookie(
        version=0, name=name, value=value, port=None, port_specified=False, domain=host.lower(),
        domain_specified=False, domain_initial_dot=False, path="/", path_specified=True, secure=False, expires=None,
        discard=True, comment=None, comment_url=None, rest={})


class PinnedHTTPS(urllib.request.HTTPSHandler):
    """HTTPS to the server's address under its public name, as F1: the name goes into SNI, Host and the certificate
    check. A redirect to another host is refused."""

    def __init__(self, host, address, tls):
        super().__init__(context=tls)
        self.name, self.address, self.tls = host.lower(), address, tls

    def https_open(self, req):
        return self.do_open(self._connection, req)

    def _connection(self, host, timeout=30, **_):
        name, _, port = host.partition(":")
        if name.lower() != self.name:
            raise Fail("renvoi vers un autre hôte que le serveur")
        return Connection(name, self.address, int(port or 443), self.tls, timeout)


class PinnedRedirects(urllib.request.HTTPRedirectHandler):
    """Follows redirects, counts them and keeps their paths (no query), only to https on the pinned host: http, ftp or
    another host is refused."""

    def __init__(self, host):
        self.name, self.count, self.paths = host.lower(), 0, []

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        if target.scheme != "https" or (target.hostname or "") != self.name:
            fp.close()
            if target.scheme != "https":
                raise Fail("renvoi vers %s://, hors de https" % target.scheme[:10])
            raise Fail("renvoi vers un autre hôte que le serveur")
        self.count += 1
        self.paths.append(target.path or "/")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def web_opener(host, address, tls, jar):
    """An opener with only the handlers F12 needs: pinned HTTPS, its redirects, cookies, and errors as HTTPError. No
    proxy from the environment, no plain HTTP, no FTP, no file. Returns (opener, redirects)."""
    redirects = PinnedRedirects(host)
    opener = urllib.request.OpenerDirector()
    for handler in (PinnedHTTPS(host, address, tls), redirects, urllib.request.HTTPCookieProcessor(jar),
                    urllib.request.HTTPDefaultErrorHandler(), urllib.request.HTTPErrorProcessor(),
                    urllib.request.UnknownHandler()):
        opener.add_handler(handler)
    opener.addheaders = [("User-Agent", BROWSER_UA)]
    return opener, redirects


def web_open(opener, url, data=None):
    """One page through the opener, redirects followed. Returns (status, final path, text)."""
    try:
        res = opener.open(url, data, timeout=60)
    except urllib.error.HTTPError as e:  # 4xx, 5xx, or a redirect loop: the answer is what was seen
        res = e
    try:
        body = res.read(4 << 20) if res.fp else b""
    finally:
        res.close()
    url = getattr(res, "url", None) or getattr(res, "filename", None) or url
    return res.getcode(), urllib.parse.urlsplit(url).path or "/", body.decode("utf-8", "replace")


COS_NAME = re.compile(r"^# name .*$", re.M)
COS_ID = re.compile(r"^zimbraId:\s*\S", re.M)
COS_MODERN = re.compile(r"^zimbraPrefClientType:\s*modern\s*$", re.M)


def modern_classes(code, out):
    """From « zmprov -l gac -v »: what to say of the classes of service left on « modern », or None when there is
    none. Only counts: the names stay here. A list that cannot be read, or a class without its zimbraId, is said too:
    never a silent 0."""
    blocks = COS_NAME.split(out)[1:]  # what comes before the first class is no class (a warning of su, of the JVM)
    if code != 0 or not blocks or re.search(r"^ERROR", out, re.M):
        return "classes de service illisibles (zmprov gac -v)"
    unread = sum(1 for b in blocks if not COS_ID.search(b))
    if unread:
        return "%d classe(s) de service illisible(s) sur %d (zmprov gac -v)" % (unread, len(blocks))
    modern = sum(1 for b in blocks if COS_MODERN.search(b))
    if modern:
        return "%d classe(s) de service sur modern" % modern
    return None


@suite.test("F12", "fonctionnel", "Connexion web d'un compte par le proxy : le client Classic s'ouvre, pas l'interface "
            "moderne")
def web_login(ctx):
    taken = ""  # the path taken, at the head of every line F12 prints
    try:
        url, where = login_url(ctx)
        if url and url != FRONT_LOGIN_URL:
            raise Skip("zimbraWebClientLoginURL (%s) vaut %s : ni vide, ni %s" % (where, url[:120], FRONT_LOGIN_URL))
        name, password = ctx.account("w")
        if url:
            taken = "chemin du webmail (zimbraWebClientLoginURL %s, %s) : " % (url, where)
            return ctx.masked(taken + web_login_front(ctx, name, password))
        taken = "chemin de Classic (zimbraWebClientLoginURL vide) : "
        return ctx.masked(taken + web_login_seen(ctx, name, password))
    except Skip as e:
        raise Skip(ctx.masked(str(e)))
    except Warn as e:
        raise Warn(ctx.masked(taken + str(e)))
    except Fail as e:
        raise Fail(ctx.masked(taken + str(e)))
    except Exception as e:  # what the suite would print, a TLS error with the server's name for one, without the names
        raise Fail(ctx.masked(taken + "%s : %s" % (type(e).__name__, getattr(e, "reason", e))))


# FRONT_LOGIN (installer) sets zimbraWebClientLoginURL to /ng/: the login page of Classic then hands the browser to the
# webmail's, /ng/connexion. There, an account opens Classic by choosing it (client=classique, offered when the front
# has FRONT_CLASSIQUE): the front writes the choice in the mailbox, then /ng/classique sets ZM_AUTH_TOKEN and sends the
# browser to Classic. Any other value of the attribute is a login F12 does not know.
FRONT_LOGIN_URL = "/ng/"
FRONT_CONNEXION = "/ng/connexion"
FRONT_CLASSIC = "/ng/classique"
FORM = re.compile(r"<form\b([^>]*)>(.*?)</form>", re.I | re.S)
INPUT_TAG = re.compile(r"<input\b[^>]*>", re.I)
ATTRIBUTE = re.compile(r"""([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))""")
FRONT_ERROR = re.compile(r"<p\b[^>]*\bclass\s*=\s*[\"']erreur[\"'][^>]*>(.*?)</p>", re.I | re.S)


def login_url(ctx):
    """zimbraWebClientLoginURL as the account's domain sees it: the domain's value, else the global one. Returns (value,
    where it was read). A read that fails is said: never taken for an empty value."""
    seen = []
    for args in ("gcf zimbraWebClientLoginURL", "gd %s zimbraWebClientLoginURL" % ctx.domain):
        code, out = zm("zmprov -l " + args)
        if code != 0 or re.search(r"^ERROR", out, re.M):
            raise Fail("zimbraWebClientLoginURL illisible (zmprov -l %s)" % args.split()[0])
        seen.append(next((line.split(":", 1)[1].strip() for line in out.splitlines()
                          if line.startswith("zimbraWebClientLoginURL:")), ""))
    glob, dom = seen
    if dom and dom != glob:  # gd also shows the global value, which the domain inherits
        return dom, "domaine"
    return glob, "global"


def tag_attributes(tag):
    """The attributes of an HTML tag that have a value, entities decoded, names in lower case; the first one wins."""
    found = {}
    for m in ATTRIBUTE.finditer(tag):
        found.setdefault(m.group(1).lower(), html.unescape(next(v for v in m.group(2, 3, 4) if v is not None)))
    return found


def front_forms(page):
    """The forms of a page: (path of the action, action, attributes of their inputs)."""
    for m in FORM.finditer(page):
        action = tag_attributes("<form " + m.group(1)).get("action", "")
        yield urllib.parse.urlsplit(action).path, action, [tag_attributes(t) for t in INPUT_TAG.findall(m.group(2))]


def front_login_form(page):
    """The front's login form, as a browser reads it: (action, csrf, suite, whether « classique » is offered), or None
    when no form of the page posts to /ng/connexion with a password."""
    for path, action, inputs in front_forms(page):
        if path != FRONT_CONNEXION or not any(i.get("name") == "motdepasse" for i in inputs):
            continue
        hidden = {i.get("name"): i.get("value", "") for i in inputs if i.get("type", "").lower() == "hidden"}
        offered = any(i.get("name") == "client" and i.get("type", "").lower() == "radio"
                      and i.get("value") == "classique" for i in inputs)
        return action, hidden.get("csrf"), hidden.get("suite", ""), offered
    return None


def front_says(page):
    """What a page of the front says when the login stays there: its error, or what it asks before opening."""
    said = []
    error = FRONT_ERROR.search(page)
    if error:
        text = " ".join(html.unescape(re.sub(r"<[^>]+>", " ", error.group(1))).split())
        said.append("le front dit « %s »" % text[:160])
    asks = {FRONT_CONNEXION + "/code": "le code de double authentification",
            FRONT_CONNEXION + "/activation": "l'activation de la double authentification",
            FRONT_CONNEXION + "/mot-de-passe": "un nouveau mot de passe"}
    said += ["le front demande %s (%s)" % (asks[path], path) for path, _, _ in front_forms(page) if path in asks]
    return said


def web_login_front(ctx, name, password):
    """F12 on the webmail's path: GET / ends on /ng/connexion, the form is posted with client=classique, and the page
    after the redirects must be Classic's, as on the path of Classic."""
    client = (zmprov_values("ga %s zimbraPrefClientType" % name, "zimbraPrefClientType") or ["?"])[0]
    classes = modern_classes(*zm("zmprov -l gac -v"))
    note = " ; " + classes if classes else ""
    jar = http.cookiejar.CookieJar()
    opener, redirects = web_opener(ctx.host, ctx.address, ctx.tls, jar)
    home = "https://%s/" % ctx.host
    status, path, page = web_open(opener, home)
    before = "GET / : %d renvoi(s) (%s), HTTP %d, chemin final %s" % (
        redirects.count, " → ".join(redirects.paths) or "aucun", status, path)
    if status != 200 or path != FRONT_CONNEXION:
        raise Fail("%s au lieu de %s : FRONT_LOGIN ne mène pas au formulaire du webmail%s"
                   % (before, FRONT_CONNEXION, note))
    form = front_login_form(page)
    if not form:
        raise Fail("%s, sans formulaire vers %s avec un mot de passe%s" % (before, FRONT_CONNEXION, note))
    action, csrf, suite, offered = form
    if not offered:
        raise Fail("%s : le formulaire ne propose pas le choix client=classique (FRONT_CLASSIQUE vide, ou une autre "
                   "version du front)%s" % (before, note))
    if not csrf:
        raise Fail("%s : le formulaire n'a pas de jeton csrf%s" % (before, note))
    target = urllib.parse.urljoin("https://%s%s" % (ctx.host, path), action)
    parts = urllib.parse.urlsplit(target)
    if parts.scheme != "https" or (parts.hostname or "") != ctx.host.lower():
        raise Fail("%s : l'action du formulaire sort du serveur%s" % (before, note))
    fields = {"csrf": csrf, "suite": suite, "compte": name, "motdepasse": password, "client": "classique"}
    redirects.count, redirects.paths = 0, []
    status, path, page = web_open(opener, target, urllib.parse.urlencode(fields).encode())
    token_set = any(c.name == "ZM_AUTH_TOKEN" and c.value for c in jar)
    classic, problems = web_client_problems(status, path, page, token_set)
    if FRONT_CLASSIC not in redirects.paths:
        problems.append("pas de passage par %s dans les renvois" % FRONT_CLASSIC)
    if path.startswith("/ng/"):
        problems += front_says(page)
    seen = ("zimbraPrefClientType=%s ; %s ; POST %s avec client=classique : %d renvoi(s) (%s), HTTP %d, chemin final %s"
            % (client, before, parts.path, redirects.count, " → ".join(redirects.paths) or "aucun", status, path))
    if problems:
        raise Fail(seen + " : " + " ; ".join(problems) + note)
    result = ("client Classic (%s), ZM_AUTH_TOKEN posé ; %s ; effet de bord : le choix « classique » reste écrit "
              "dans la boîte du compte w de ce passage, propre à F12" % (", ".join(classic), seen))
    if classes:
        raise Warn(result + note)
    return result


def web_login_seen(ctx, name, password):
    # The account's client, inherited from the default class of service: said, to read a failure.
    client = (zmprov_values("ga %s zimbraPrefClientType" % name, "zimbraPrefClientType") or ["?"])[0]
    # Every class of service, read only: one left on « modern » sends its users to a 404 that this account, in the
    # default class, may not see.
    classes = modern_classes(*zm("zmprov -l gac -v"))
    jar = http.cookiejar.CookieJar()
    opener, redirects = web_opener(ctx.host, ctx.address, ctx.tls, jar)
    home = "https://%s/" % ctx.host
    status, path, form = web_open(opener, home)
    if status != 200:
        raise Fail("formulaire de connexion : HTTP %d, chemin final %s%s"
                   % (status, path, " ; " + classes if classes else ""))
    csrf = login_csrf(form)
    # The login page's script sets ZM_TEST, to see that the browser keeps cookies: set here as the page would.
    jar.set_cookie(script_cookie(ctx.host, "ZM_TEST", "true"))
    fields = {"loginOp": "login", "username": name, "password": password, "client": "preferred"}
    if csrf:
        fields["login_csrf"] = csrf
    redirects.count = 0
    status, path, page = web_open(opener, home, urllib.parse.urlencode(fields).encode())
    token_set = any(c.name == "ZM_AUTH_TOKEN" and c.value for c in jar)
    classic, problems = web_client_problems(status, path, page, token_set)
    seen = "zimbraPrefClientType=%s, login_csrf %s, %d renvoi(s), HTTP %d, chemin final %s" % (
        client, "présent" if csrf else "absent", redirects.count, status, path)
    if problems:
        raise Fail(seen + " : " + " ; ".join(problems + ([classes] if classes else [])))
    result = "client Classic (%s), ZM_AUTH_TOKEN posé ; %s" % (", ".join(classic), seen)
    if classes:
        raise Warn(result + " ; " + classes)
    return result


def wait_for(ctx, letter, subject, seconds=90):
    _, token = token_of(ctx, letter)
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        res, fault = soap(ctx.host, ctx.address, ctx.tls, "SearchRequest", "urn:zimbraMail",
                          {"types": "message", "query": 'subject:"%s"' % subject, "limit": 5}, token)
        if res and res.get("m"):
            return round(seconds - (end - time.monotonic()))
        time.sleep(3)
    raise Fail("« %s » pas arrivé en %d s" % (subject, seconds))


@suite.test("F4", "fonctionnel", "Envoi par SOAP, réception dans l'autre boîte")
def soap_send(ctx):
    _, token = token_of(ctx, "a")
    b, _ = ctx.account("b")
    subject = "essai soap %s" % ctx.run_id
    _, fault = soap(ctx.host, ctx.address, ctx.tls, "SendMsgRequest", "urn:zimbraMail",
                    {"m": {"e": [{"t": "t", "a": b}], "su": {"_content": subject},
                           "mp": {"ct": "text/plain", "content": {"_content": "bonjour"}}}}, token)
    if fault:
        raise Fail("SendMsg : " + fault)
    return "arrivé en %d s" % wait_for(ctx, "b", subject)


@suite.test("F5", "fonctionnel", "Envoi par SMTP 587, STARTTLS et authentification")
def smtp_submission(ctx):
    a, password = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "essai smtp %s" % ctx.run_id
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = a, b, subject
    msg.set_content("bonjour")
    with smtplib.SMTP(ctx.host, 587, timeout=30) as s:
        s.starttls(context=ctx.tls)
        s.login(a, password)
        s.send_message(msg)
    return "arrivé en %d s" % wait_for(ctx, "b", subject)


@suite.test("F6", "fonctionnel", "IMAPS 993 : connexion et recherche")
def imaps(ctx):
    b, password = ctx.account("b")
    with imaplib.IMAP4_SSL(ctx.host, 993, ssl_context=ctx.tls, timeout=30) as m:
        m.login(b, password)
        m.select("INBOX", readonly=True)
        _, found = m.search(None, "SUBJECT", '"%s"' % ctx.run_id)
    n = len(found[0].split()) if found and found[0] else 0
    return "%d message(s) de l'essai" % n


@suite.test("F7", "fonctionnel", "POP3S 995 : connexion")
def pop3s(ctx):
    b, password = ctx.account("b")
    p = poplib.POP3_SSL(ctx.host, 995, context=ctx.tls, timeout=30)
    try:
        p.user(b)
        p.pass_(password)
        count, _ = p.stat()
    finally:
        p.quit()
    return "%d message(s)" % count


# --- Groupe amavis : amavisd traite chaque mail (sain / spam GTUBE / virus EICAR), verdict lu dans l'en-tête et le
#     journal. Doit passer aussi sur amavisd 2.13.0 (référence GA.10). Il ne laisse ni compte ni mail d'essai : les
#     comptes jetables et leurs messages sont supprimés au nettoyage (ctx), même en cas d'arrêt ; l'EICAR bloqué ne
#     touche aucun compte d'essai, et une éventuelle copie en quarantaine côté serveur est de toute façon effacée par
#     la restauration de l'instantané en fin d'essai.
#     NB politique « originating » d'amavis : un mail d'une origine authentifiée/locale peut échapper au scan spam
#     (parfois virus). AV2 en tient compte (Warn, pas Fail) pour rester vrai sur toute GA et tout réglage.
GTUBE = "XJS*C4JDBQADN1.NSBN3*2IDNEN*GTUBE-STANDARD-ANTI-UBE-TEST-EMAIL*C.34X"
EICAR = r'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'


def _send_587(ctx, frm, pw, to, subject, body, attach=None):
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = frm, to, subject
    msg.set_content(body)
    if attach is not None:
        msg.add_attachment(attach.encode(), maintype="application", subtype="octet-stream", filename="eicar.txt")
    with smtplib.SMTP(ctx.host, 587, timeout=30) as s:
        s.starttls(context=ctx.tls)
        s.login(frm, pw)
        s.send_message(msg)


def _headers(ctx, letter, subject):
    name, password = ctx.account(letter)
    with imaplib.IMAP4_SSL(ctx.host, 993, ssl_context=ctx.tls, timeout=30) as m:
        m.login(name, password)
        for folder in ("INBOX", "Junk"):
            try:
                m.select(folder, readonly=True)
            except Exception:
                continue
            _, found = m.search(None, "SUBJECT", '"%s"' % subject)
            ids = found[0].split() if found and found[0] else []
            if ids:
                _, data = m.fetch(ids[-1], "(BODY.PEEK[HEADER])")
                for part in data:
                    if isinstance(part, tuple):
                        return folder, part[1].decode("utf-8", "replace")
    return None, None


def _arrived(ctx, letter, subject, seconds=45):
    try:
        wait_for(ctx, letter, subject, seconds=seconds)
        return True
    except Fail:
        return False


def french_list(items):
    return items[0] if len(items) == 1 else ", ".join(items[:-1]) + " et " + items[-1]


def amavis_or_skip(ctx, scanners):
    """Skips the essay when the server has not enabled what it needs: amavis, and one of these scanners. A server may
    have their packages installed and leave their service out of its zimbraServiceEnabled: that is its configuration,
    not a defect. zmconfigd fills Postfix's content_filter, which puts amavisd in the mail's path, only for the
    antivirus, antispam or archiving services."""
    enabled = ctx.services_enabled()  # a failed read is a Fail of its own
    missing = [] if "amavis" in enabled else ["amavis"]
    if not enabled & set(scanners):
        missing += scanners
    if len(missing) == 1:
        raise Skip("service %s non activé sur ce serveur (absent de zimbraServiceEnabled)" % missing[0])
    if missing:
        raise Skip("services %s non activés sur ce serveur (absents de zimbraServiceEnabled)" % french_list(missing))


def _log_infected(recipient):
    # Le verdict d'amavisd va dans le journal (syslog LOG_MAIL -> /var/log/zimbra.log) : une ligne « Blocked
    # INFECTED … -> <recipient> ». On lit, on ne modifie rien.
    try:
        out = subprocess.run(["grep", "-a", recipient, "/var/log/zimbra.log"],
                             capture_output=True, text=True, timeout=20).stdout
    except Exception:
        return None
    for line in reversed(out.splitlines()):
        if "INFECTED" in line or "Eicar" in line or "FOUND" in line:
            return line.split("amavis", 1)[-1].strip()[:120]
    return None


@suite.test("AV1", "amavis", "Mail sain : livré, traité par amavisd (en-tête amavis présent)")
def amavis_clean(ctx):
    amavis_or_skip(ctx, ["antivirus", "antispam"])
    a, pw = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "amavis sain %s" % ctx.run_id
    _send_587(ctx, a, pw, b, subject, "message propre")
    wait_for(ctx, "b", subject)
    folder, hdr = _headers(ctx, "b", subject)
    if not hdr:
        raise Fail("mail sain introuvable après livraison")
    stamped = [h for h in ("X-Virus-Scanned", "X-Spam-Status", "X-Spam-Checker-Version", "X-Amavis-Alert")
               if h.lower() in hdr.lower()]
    if not stamped:
        raise Fail("aucun en-tête amavis sur le mail livré : amavisd n'est pas dans le chemin")
    return "livré dans %s, amavis a tamponné (%s)" % (folder, ", ".join(stamped))


@suite.test("AV2", "amavis", "Spam GTUBE : tagué par amavisd/SpamAssassin (contournement d'origine signalé)")
def amavis_spam(ctx):
    amavis_or_skip(ctx, ["antispam"])
    a, pw = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "amavis gtube %s" % ctx.run_id
    _send_587(ctx, a, pw, b, subject, "test\n%s\n" % GTUBE)
    if not _arrived(ctx, "b", subject, seconds=60):
        return "non livré (rejeté ou jeté comme spam)"
    folder, hdr = _headers(ctx, "b", subject)
    hl = (hdr or "").lower()
    if "x-spam-flag: yes" in hl or "x-spam-status: yes" in hl:
        return "tagué spam dans %s (X-Spam-Flag YES)" % folder
    raise Warn("GTUBE livré non tagué dans %s : scan spam probablement contourné pour l'origine authentifiée/locale "
               "(politique « originating ») — à confirmer côté VM" % folder)


@suite.test("AV3", "amavis", "Virus EICAR : intercepté par amavisd/ClamAV, non livré")
def amavis_eicar(ctx):
    amavis_or_skip(ctx, ["antivirus"])
    a, pw = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "amavis eicar %s" % ctx.run_id
    rejected = False
    try:
        _send_587(ctx, a, pw, b, subject, "test virus", attach=EICAR)
    except smtplib.SMTPResponseException as e:
        rejected = True
        detail = ("%s %s" % (e.smtp_code, e.smtp_error)).lower()
        if "virus" not in detail and "infected" not in detail and "eicar" not in detail:
            raise Fail("envoi EICAR rejeté sans mention de virus : %s" % detail[:120])
    if not rejected and _arrived(ctx, "b", subject, seconds=45):
        raise Fail("le mail EICAR a été LIVRÉ : ClamAV ne l'a pas intercepté")
    hit = _log_infected(b)
    if rejected:
        return "rejeté à l'envoi (virus)" + (" ; journal : " + hit if hit else "")
    if hit:
        return "non livré ; journal : " + hit
    raise Warn("EICAR non livré mais détection non confirmée au journal (ClamAV actif ? à vérifier côté VM)")


def onlyoffice_enabled(ctx):
    return "onlyoffice" in ctx.services_enabled()


@suite.test("F8", "fonctionnel", "Document Server répond par le proxy")
def ds_health(ctx):
    """zimbra-onlyoffice's /zdocument/ while the onlyoffice service is enabled; without it, fluid-ng-office's /ds/ when its
    route is there (after the route of zcsplus, fluid-ng-office-ds stands where zimbra-onlyoffice was)."""
    if onlyoffice_enabled(ctx):
        status, _, body = ctx.https(ctx.zdocument + "/healthcheck")
        if status != 200 or body.strip() != b"true":
            raise Fail("HTTP %d, %r" % (status, body[:60]))
        return "healthcheck true"
    if not has_route("/ds/"):
        raise Skip("service onlyoffice absent, et pas de location /ds/ dans " + ROUTES)
    status, _, body = ctx.https("/ds/healthcheck")
    if status != 200 or body.strip() != b"true":
        raise Fail("/ds/healthcheck (fluid-ng-office) : HTTP %d, %r" % (status, body[:60]))
    return "healthcheck true par /ds/ (fluid-ng-office)"


# A route is the argument of a location block in the module routes, comments left out: a mention elsewhere (a longer
# path that starts the same, /ngadmin for /ng, or a comment) is none. Quoted strings are read first, so a # inside one
# opens no comment.
LOCATION = re.compile(r"(?:^|(?<=[;{}]))\s*location\s+(=|\^~|~\*?)?\s*(\"[^\"]*\"|'[^']*'|[^\s{;]+)\s*\{", re.M)
QUOTED_OR_COMMENT = re.compile(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|#[^\n]*")


def route_locations():
    """The (modifier, path) of every location of ROUTES; the modifier is "" for a plain prefix."""
    found = set()
    for _d, _f, p in route_files():
        if not os.path.isfile(p):
            continue
        text = open(p, encoding="utf-8", errors="replace").read()
        text = QUOTED_OR_COMMENT.sub(lambda m: "" if m.group(0).startswith("#") else m.group(0), text)
        found.update((mod, path.strip("\"'")) for mod, path in LOCATION.findall(text))
    return found


def has_route(path, modifiers=("", "^~")):
    """A location of exactly this path, with one of these modifiers (by default a prefix one, never a regex)."""
    return any(mod in modifiers and p == path for mod, p in route_locations())


@suite.test("F9", "fonctionnel", "Webmail fluid-ng-front sous /ng/")
def front(ctx):
    if not has_route("/ng/"):
        raise Skip("pas de location /ng/ dans " + ROUTES)
    status, headers, _ = ctx.https("/ng/connexion")
    if status == 502:
        raise Fail("/ng/connexion : HTTP 502, la location /ng/ est là mais son service ne répond pas")
    if status != 200:
        raise Fail("/ng/connexion : HTTP %d" % status)
    return "page de connexion servie"


@suite.test("F10", "fonctionnel", "ActiveSync fluid-ng-eas demande une authentification")
def activesync(ctx):
    if not has_route("/Microsoft-Server-ActiveSync", ("=", "", "^~")):
        raise Skip("pas de location /Microsoft-Server-ActiveSync dans " + ROUTES)
    status, _, _ = ctx.https("/Microsoft-Server-ActiveSync", method="OPTIONS")
    if status != 401:
        raise Fail("OPTIONS sans identifiants : HTTP %d" % status)
    return "401"


# The tail of nginx's own error pages (server_tokens off): an answer of the proxy, not of mailboxd.
NGINX_ERROR_PAGE = b"<center>nginx</center>"


@suite.test("F11", "fonctionnel", "Console fluid-ng-admin sur 9071 : demande une authentification ; sur 443 et 80, "
            "son chemin s'arrête au proxy")
def admin_console(ctx):
    if not has_route("/ngadmin/"):
        raise Skip("pas de location /ngadmin/ dans " + ROUTES)
    status, headers, _ = request(ctx.host, ctx.address, "/ngadmin/", port=9071, tls=ctx.tls)
    target = headers.get("location", "")
    if status != 303 or not target.endswith("/ngadmin/connexion"):
        raise Fail("/ngadmin/ sans session, sur 9071 : HTTP %d vers %r" % (status, target))
    status, headers, body = request(ctx.host, ctx.address, "/ngadmin/connexion", port=9071, tls=ctx.tls)
    if status != 200 or "ngadmin_csrf" not in headers.get("set-cookie", ""):
        raise Fail("/ngadmin/connexion sur 9071 : HTTP %d, sans le jeton de la console" % status)
    # Its route is in the blocks of the administration port only (*.admin.conf): never on 443. There, the proxy
    # answers 404 itself (zm-nginx-conf 0008): the request, and the cookies of the console, never reach mailboxd.
    status, headers, body = ctx.https("/ngadmin/connexion")
    if "ngadmin_" in headers.get("set-cookie", ""):
        raise Fail("la console répond aussi sur 443")
    if status != 404 or NGINX_ERROR_PAGE not in body:
        raise Fail("/ngadmin/connexion sur 443 : HTTP %d, %s" % (
            status, "réponse de mailboxd, pas du proxy (zm-nginx-conf 0008 absent)" if status == 404 else "pas un 404"))
    # Port 80: the redirect to https of PROXYMODE=redirect, the proxy's 404 in the modes that serve on 80, or closed in
    # « https ».
    res = port80(ctx, "/ngadmin/connexion")
    if res is None:
        return "303 vers la connexion sur 9071 ; 404 du proxy sur 443 ; port 80 fermé (mode https)"
    status, headers, body = res
    target = headers.get("location", "")
    redirected = status in (301, 302, 307, 308) and target.startswith("https://")
    if not redirected and (status != 404 or NGINX_ERROR_PAGE not in body):
        raise Fail("/ngadmin/connexion sur 80 : HTTP %d, ni renvoi vers https ni 404 du proxy" % status)
    return "303 vers la connexion sur 9071 ; 404 du proxy sur 443 ; %s sur 80" % (
        "renvoi vers https" if redirected else "404 du proxy")


# -- securite --------------------------------------------------------------------------------------

@suite.test("S1", "securite", "Commandes que zimbra peut lancer en root : ni elles ni leurs dossiers ne lui appartiennent",
            "zimbra remplace un binaire listé dans sudoers, puis le lance en root (classe de CVE-2022-37393)")
def sudo_commands(ctx):
    _, out = sh(["sudo", "-l", "-U", "zimbra"])
    paths = sorted({m for m in re.findall(r"(?:^|[\s,:])(/[^\s,]+)", out.split("may run the following commands", 1)[-1])
                    if not m.endswith("*")})
    if not paths:
        raise Skip("aucune commande sudo pour zimbra")
    bad = ["%s (par %s)" % (p, w) for p in paths for w in [writable_by_zimbra(ctx, p)] if w]
    if bad:
        raise Fail("modifiable par zimbra : " + " ; ".join(bad))
    return "%d commandes, toutes hors de portée de zimbra" % len(paths)


def unit_commands():
    """(unit, user, path) of what systemd runs for Zimbra and the modules."""
    _, out = sh("systemctl list-unit-files --no-legend --type=service,timer 'zimbra*' 'zcs-ng*' 'ds-*' 'onlyoffice*' 2>/dev/null")
    found = []
    for unit in [line.split()[0] for line in out.splitlines() if line.strip()]:
        _, props = sh(["systemctl", "show", "-p", "User", "-p", "ExecStart", "-p", "ExecStartPre", "-p", "ExecStartPost",
                       "-p", "ExecStop", "-p", "ExecReload", unit])
        user = re.search(r"^User=(.*)$", props, re.M)
        for path in re.findall(r"path=(\S+)", props):
            found.append((unit, (user.group(1) if user else "") or "root", path))
    return found


@suite.test("S2", "securite", "Ce que root lance au démarrage, par cron ou logrotate, zimbra ne peut pas le modifier",
            "zimbra modifie un script que root exécute ensuite (ZS-176 et sa suite)")
def root_runs(ctx):
    bad, seen = [], 0
    for unit, user, path in unit_commands():
        if user == "root":
            seen += 1
            w = writable_by_zimbra(ctx, path)
            if w:
                bad.append("%s lance %s (par %s)" % (unit, path, w))
    crons = ["/etc/crontab"] + ["/etc/cron.d/" + f for f in os.listdir("/etc/cron.d")]
    for f in crons + ["/etc/logrotate.d/" + f for f in os.listdir("/etc/logrotate.d")]:
        if not os.path.isfile(f):
            continue
        for line in open(f, encoding="utf-8", errors="replace"):
            line = line.split("#", 1)[0]
            if "/opt/zimbra" not in line or re.search(r"\bsu\b|sudo -u|runuser|\bzimbra\s+/", line):
                continue
            for path in [p.rstrip(";") for p in re.findall(r"(/opt/zimbra/\S+)", line)]:
                if not (os.path.isfile(path) and os.access(path, os.X_OK)):
                    continue  # a log or a directory, not something run
                seen += 1
                w = writable_by_zimbra(ctx, path)
                if w:
                    bad.append("%s lance %s (par %s)" % (f, path, w))
    code, out = sh("crontab -l -u root 2>/dev/null")
    for path in re.findall(r"(/opt/zimbra/\S+)", out if code == 0 else ""):
        seen += 1
        if writable_by_zimbra(ctx, path):
            bad.append("crontab de root lance " + path)
    if bad:
        raise Fail(" ; ".join(bad))
    return "%d lancement(s) par root examinés" % seen


@suite.test("S14", "securite", "logrotate tourne les journaux de zimbra sous zimbra",
            "root suit un lien posé par zimbra dans un dossier de journaux (logrotten)")
def logrotate_user(ctx):
    bad, n = [], 0
    for f in sorted(os.listdir("/etc/logrotate.d")):
        text = open("/etc/logrotate.d/" + f, encoding="utf-8", errors="replace").read()
        text = re.sub(r"#[^\n]*", "", text)
        for head, block in re.findall(r"([^{}]+)\{([^}]*)\}", text):
            paths = [p for p in head.split() if p.startswith("/")]
            weak = [p for p in paths if writable_by_zimbra(ctx, os.path.dirname(p))]
            if not weak:
                continue
            n += 1
            if not re.search(r"^\s*su\s+\S+", block, re.M):
                bad.append("%s : %s" % (f, " ".join(weak)))
    if bad:
        raise Fail("tournés en root dans un dossier de zimbra : " + " ; ".join(bad))
    return "%d bloc(s) dans des dossiers de zimbra, tous avec su" % n


@suite.test("S3", "securite", "Arbre OnlyOffice à root, configuration non modifiable par zimbra",
            "ZS-176 : élévation de zimbra à root par l'arbre de Document Server")
def onlyoffice_tree(ctx):
    if not os.path.isdir(OO):
        raise Skip("zimbra-onlyoffice absent")
    cache, pid = OO + "/documentserver/App_Data/cache", OO + "/bin/process_id.json"
    bad = []
    for root, dirs, files in os.walk(OO):
        if root.startswith(cache):
            dirs[:] = []
            continue
        for name in dirs + files:
            p = os.path.join(root, name)
            st = os.lstat(p)
            if p in (pid, cache):  # Document Server's own: written by docservice, run by nobody
                continue
            if st.st_uid != 0:
                bad.append(p)
            elif not stat.S_ISLNK(st.st_mode) and st.st_mode & stat.S_IWOTH:
                bad.append(p + " (o+w)")
    for p in (DS_CONFIG, OO + "/bin/zmonlyofficeconfig"):
        if os.path.exists(p) and writable_by_zimbra(ctx, p):
            bad.append(p + " modifiable par zimbra")
    if bad:
        raise Fail("%d entrée(s) : %s" % (len(bad), " ; ".join(bad[:5])))
    return "arbre à root"


@suite.test("S4", "securite", "Document Builder inaccessible par le proxy",
            "ZS-177 : exécution de scripts Document Builder depuis l'extérieur")
def docbuilder(ctx):
    if not onlyoffice_enabled(ctx):
        raise Skip("service onlyoffice absent")
    seen = {}
    for suffix in ("/docbuilder", "/DocBuilder", "/%64ocbuilder", "//docbuilder", "/docbuilder/", "/./docbuilder"):
        status, _, _ = ctx.https(ctx.zdocument + suffix, method="POST", body=b"{}")
        seen[suffix] = status
    open_ = {k: v for k, v in seen.items() if v < 400 or v >= 500}
    if open_:
        raise Fail("répond : " + ", ".join("%s %d" % kv for kv in open_.items()))
    return ", ".join(sorted({str(v) for v in seen.values()})) + " sur %d variantes" % len(seen)


@suite.test("S5", "securite", "Clés, mots de passe et journaux de zmsetup illisibles pour les autres utilisateurs",
            "lecture de localconfig.xml, d'une clé privée, d'un journal de zmsetup ou de sqlMigration.log "
            "par un autre utilisateur")
def secrets_mode(ctx):
    candidates = [ZIMBRA + "/conf/localconfig.xml", DS_CONFIG]
    for d in (ZIMBRA + "/conf", ZIMBRA + "/ssl/zimbra/server", ZIMBRA + "/ssl/zimbra/ca"):
        if os.path.isdir(d):
            candidates += [os.path.join(d, f) for f in os.listdir(d) if f.endswith(".key")]
    # zmsetup's logs: in /tmp (zm-build 0006 creates them 0600), and a copy in log/. They must hold no MariaDB password.
    for d in ("/tmp", ZIMBRA + "/log"):
        if os.path.isdir(d):
            candidates += [os.path.join(d, f) for f in os.listdir(d) if f.startswith("zmsetup.") and f.endswith(".log")]
    bad, n = [], 0
    for p in candidates:
        if os.path.exists(p):
            n += 1
            if os.stat(p).st_mode & stat.S_IROTH:
                bad.append(p)
    # sqlMigration.log stays 0644 (Migrate::logSql): it must carry no password option (zm-db-conf 0001).
    mig = ZIMBRA + "/log/sqlMigration.log"
    if os.path.exists(mig) and os.stat(mig).st_mode & stat.S_IROTH:
        n += 1
        with open(mig, "rb") as f:
            if re.search(rb"--password=[^\s'\"]", f.read()):
                bad.append(mig + " (porte une option de mot de passe)")
    if bad:
        raise Fail("lisible par tous : " + " ; ".join(bad))
    return "%d fichiers" % n


LOOPBACK_ONLY = {11211: "memcached", 7306: "MariaDB", 7780: "correcteur", 10024: "amavis",
                 10025: "postfix (retour d'amavis)", 10026: "amavis", 10027: "postjournal",
                 10028: "postfix (réinjection)", 10029: "postfix (archivage)", 10030: "postfix (signature DKIM)",
                 10032: "amavis", 8000: "Document Server", 7084: "relais OnlyOffice", 7097: "fluid-ng-front",
                 23232: "amavis-services (ZeroMQ)", 23233: "amavis-services (SNMP)"}
PUBLIC = {22, 25, 80, 110, 143, 443, 465, 587, 993, 995}


def firewall_drops():
    """The TCP ports the fluid-ng firewall drops, as a predicate (always false without it)."""
    code, out = sh(["nft", "list", "table", "inet", NFT_TABLE])
    rule = re.search(r"tcp dport \{([^}]*)\}[^\n]*drop", out) if code == 0 else None
    spans = []
    for item in (rule.group(1).split(",") if rule else []):
        a, _, b = item.strip().partition("-")
        if a.isdigit():
            spans.append((int(a), int(b or a)))
    return lambda port: any(a <= port <= b for a, b in spans)


@suite.test("S6", "securite", "Services internes à l'écoute sur la seule boucle locale, ou fermés par le pare-feu",
            "accès direct à memcached, MariaDB ou mailboxd sans passer par le proxy")
def listeners(ctx):
    _, out = sh(["ss", "-Hlntp"])
    dropped = firewall_drops()
    wide, inner, closed = [], [], []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 4:
            continue
        local = parts[3]
        addr, port = local.rsplit(":", 1)
        port = int(port)
        if addr.strip("[]") in ("127.0.0.1", "::1") or addr.startswith("127."):
            continue
        proc = re.search(r'\("([^"]+)"', line)
        label = "%d (%s)" % (port, proc.group(1) if proc else "?")
        if port in PUBLIC:
            continue
        if dropped(port):
            closed.append(port)
        elif port in LOOPBACK_ONLY:
            inner.append(label + " " + LOOPBACK_ONLY[port])
        else:
            wide.append(label)
    if inner:
        raise Fail("hors boucle locale, sans pare-feu : " + ", ".join(sorted(set(inner))))
    if wide:
        raise Warn("à l'écoute sur toutes les adresses, sans pare-feu : " + ", ".join(sorted(set(wide), key=lambda s: int(s.split()[0]))))
    if closed:
        return "%d port(s) internes hors boucle locale, tous fermés par le pare-feu (E1 le vérifie du réseau)" % len(set(closed))
    return "rien d'interne hors boucle locale"


@suite.test("S7", "securite", "Le serveur n'appelle pas zimbra.com pour les mises à jour",
            "fuite d'informations vers l'amont, dépendance d'un fork pur à l'amont")
def version_check(ctx):
    values = {}
    for attr in ("zimbraVersionCheckURL", "zimbraVersionCheckInterval", "zimbraVersionCheckSendNotifications"):
        values[attr] = (zmprov_values("gacf " + attr, attr) or [""])[0]
    off = re.fullmatch(r"0+[smhd]?", values["zimbraVersionCheckInterval"]) or not values["zimbraVersionCheckInterval"]
    calls_upstream = "zimbra.com" in values["zimbraVersionCheckURL"] and not off
    if calls_upstream:
        raise Warn("vérification toutes les %s vers %s" % (values["zimbraVersionCheckInterval"], values["zimbraVersionCheckURL"]))
    return "pas d'appel à l'amont"


@suite.test("S28", "securite", "Les Zimlets n'exécutent pas de JSP côté serveur",
            "un jeton d'administrateur déploie une Zimlet dont une page JSP lance des commandes sous zimbra")
def zimlet_jsp(ctx):
    # the value that counts is the server's (it inherits the global one): gs gives the effective value, as for S8
    values = zmprov_values("gs %s zimbraZimletJspEnabled" % ctx.host, "zimbraZimletJspEnabled")
    if (values or ["FALSE"])[0].upper() == "TRUE":
        raise Fail("zimbraZimletJspEnabled est à TRUE")
    return "zimbraZimletJspEnabled : %s" % ((values or ["FALSE (défaut)"])[0])


@suite.test("S8", "securite", "Pairs de confiance de mailboxd : des adresses exactes",
            "zimbraMailTrustedIP : des adresses exactes, jamais une plage")
def trusted_ip(ctx):
    values = zmprov_values("gs %s zimbraMailTrustedIP" % ctx.host, "zimbraMailTrustedIP")
    ranges = [v for v in values if "/" in v]
    if ranges:
        raise Fail("plages : " + ", ".join(ranges))
    return ", ".join(values) or "aucun"


@suite.test("S9", "securite", "Routes des modules à root, hors de portée de zimbra",
            "zimbra ajoute une route nginx vers un service à lui")
def routes_owner(ctx):
    dirs = [d for d in ROUTE_DIRS if os.path.isdir(d)]
    if not dirs:
        raise Skip(ROUTES + " absent")
    bad = [p for p in dirs + [p for _d, _f, p in route_files()] if writable_by_zimbra(ctx, p)]
    if bad:
        raise Fail(" ; ".join(bad))
    return "%d fichier(s)" % len(route_files())


# The access log of the proxy (ProxyConfGen's web.logfile).
PROXY_ACCESS_LOG = ZIMBRA + "/log/nginx.access.log"


@suite.test("S16", "securite", "Journal d'accès du proxy : sans la requête de /ng et /ngadmin",
            "lecture de nginx.access.log : ce que les utilisateurs ont cherché dans le webmail ou la console")
def proxy_log_query(ctx):
    if not os.path.exists(PROXY_ACCESS_LOG):
        raise Skip("pas de " + PROXY_ACCESS_LOG)
    # The User-Agent finds the two lines; the query is random, and must not be in the first one.
    mark = "fluid-ng-essai-%s" % secrets.token_hex(6)
    query = "q=%s" % secrets.token_hex(8)
    ctx.https("/ng/?" + query, headers={"User-Agent": mark, "Referer": "https://%s/ngadmin/?%s" % (ctx.host, query)})
    ctx.https("/service/home/?" + query, headers={"User-Agent": mark + "-hors"})
    ng = out = None
    for _ in range(20):
        with open(PROXY_ACCESS_LOG, encoding="utf-8", errors="replace") as f:
            f.seek(max(0, os.path.getsize(PROXY_ACCESS_LOG) - (1 << 20)))
            for line in f:
                if '"%s"' % mark in line:
                    ng = line
                elif '"%s-hors"' % mark in line:
                    out = line
        if ng and out:
            break
        time.sleep(0.5)
    if not ng or not out:
        raise Fail("les deux requêtes de l'essai ne sont pas dans " + PROXY_ACCESS_LOG)
    if query in ng:
        raise Fail("la requête de /ng, ou celle du Referer en /ngadmin, est au journal (zm-nginx-conf 0009 absent)")
    if "/ng/?- HTTP/" not in ng or '"https://%s/ngadmin/?-"' % ctx.host not in ng:
        raise Fail("ni « /ng/?- » ni le Referer coupé : " + ng.strip().replace(mark, "…")[:300])
    if "/service/home/?%s HTTP/" % query not in out:
        raise Fail("/service/home a perdu sa requête au journal")
    return "/ng/?- et le Referer en /ngadmin coupés ; /service/home garde sa requête"


@suite.test("S11", "securite", "Connexion en clair refusée avant STARTTLS (IMAP 143, POP 110, SMTP 587)",
            "mot de passe envoyé en clair sur le réseau")
def cleartext_login(ctx):
    seen = []
    m = imaplib.IMAP4(ctx.host, 143, timeout=30)
    try:
        caps = m.capabilities
        if "LOGINDISABLED" not in caps:
            raise Fail("IMAP 143 accepte LOGIN avant STARTTLS")
        seen.append("IMAP LOGINDISABLED")
    finally:
        m.shutdown()
    p = poplib.POP3(ctx.host, 110, timeout=30)
    try:
        try:
            p.user("personne@" + ctx.domain)
        except poplib.error_proto as e:  # refused at USER: cleartext logins are off
            seen.append("POP " + e.args[0].decode(errors="replace")[:40])
        else:
            raise Fail("POP 110 accepte USER en clair")
    finally:
        try:
            p.quit()
        except Exception:
            pass
    with smtplib.SMTP(ctx.host, 587, timeout=30) as s:
        s.ehlo()
        if s.has_extn("auth"):
            raise Fail("SMTP 587 propose AUTH avant STARTTLS")
        seen.append("SMTP sans AUTH avant TLS")
    return " ; ".join(seen)


# -- securite: R0, the administration console open to the network ----------------------------------------------------
#
# Under R0, the console's port 9071 is open to the world, Classic is kept to ADMIN_NETWORKS by nginx (unless the
# installation chose to open it as well), and mailboxd's 7071 never is: the second factor of the administrators is what
# stands. S17 onward check the protections R0 relies on, as non-regression essays. They replay no attack: the only
# deliberate wrong attempts are the few of S21 and S27, on accounts of their own. Their accounts are delegated
# administrators without any grant, created by the essay and deleted at the end whatever happens; passwords and TOTP
# secrets are never printed, and every result goes through ctx.masked. They change nothing else on the server.

# The firewall under its new names (fluid-ng, from the renaming) or the old ones (a server the installer of before the renaming
# set up, not yet gone through the new one): the new first. NFT_TABLES: the table's name under each.
FIREWALL_RULES_NAMES = ("/etc/fluid-ng/pare-feu.nft", "/etc/zcs-ng/pare-feu.nft")
FIREWALL_UNIT_NAMES = ("fluid-ng-pare-feu.service", "zcs-ng-pare-feu.service")
NFT_TABLES = ("fluid_ng", "zcs_ng")
FIREWALL_RULES = next((f for f in FIREWALL_RULES_NAMES if os.path.exists(f)), FIREWALL_RULES_NAMES[0])
FIREWALL_UNIT = FIREWALL_UNIT_NAMES[0] if FIREWALL_RULES == FIREWALL_RULES_NAMES[0] else FIREWALL_UNIT_NAMES[1]
NFT_TABLE = NFT_TABLES[0] if FIREWALL_RULES == FIREWALL_RULES_NAMES[0] else NFT_TABLES[1]
TFA_CONFIG = "/usr/sbin/fluid-ng-2fa-config"
ADMIN_SOAP = "/service/admin/soap"
# The only system account with an administration flag that fluid-ng sets up: fluid-ng-admin's exporter, in the default domain.
EXPORTER = "fluid-ng-exporter"
EXPORTER_OLD = "zcs-ng-exporter"   # before the renaming: the account of a server the installer of before it set up
ADMIN_FILTER = "(|(zimbraIsAdminAccount=TRUE)(zimbraIsDomainAdminAccount=TRUE)(zimbraIsDelegatedAdminAccount=TRUE))"
ADMIN_ATTRS = ("zimbraIsSystemAccount", "zimbraFeatureTwoFactorAuthAvailable", "zimbraFeatureTwoFactorAuthRequired",
               "zimbraPasswordLockoutEnabled", "zimbraPasswordLockoutMaxFailures", "zimbraTwoFactorAuthLockoutMaxFailures",
               "zimbraPasswordLockoutDuration", "zimbraPasswordLockoutFailureLifetime")
# A delegated administrator without any grant: it may authenticate as an administrator, and do nothing more.
DELEGATED = (("zimbraIsDelegatedAdminAccount", "TRUE"),)
ADMIN_2FA = DELEGATED + (("zimbraFeatureTwoFactorAuthAvailable", "TRUE"), ("zimbraFeatureTwoFactorAuthRequired", "TRUE"),
                         ("zimbraTwoFactorAuthMethodAllowed", "app"))
R0_MODES = {"non": "fermé", "ngadmin": "ouvert à /ngadmin seul", "tout": "ouvert à toute la console"}


def r0_test(ident, title, attack):
    """A test of the securite group whose every word, whatever way it ends, goes through ctx.masked, the server's
    address too."""
    def register(f):
        def run(ctx):
            try:
                return ctx.masked(f(ctx) or "", ctx.address)
            except (Skip, Warn, Fail) as e:
                raise type(e)(ctx.masked(str(e), ctx.address)) from None
            except Exception as e:  # a test that breaks is a failure, said without a name either
                raise Fail(ctx.masked("erreur de l'essai : %s: %s" % (type(e).__name__, e), ctx.address)) from None
        run.__name__, run.__doc__ = f.__name__, f.__doc__
        suite.test(ident, "securite", title, attack)(run)
        return f
    return register


def true(record, attribute):
    return record.get(attribute, "").upper() == "TRUE"


def number(record, attribute):
    value = record.get(attribute, "")
    return int(value) if value.isdigit() else -1


def json_values(obj, key):
    """Every value under this key, anywhere in a JSON answer."""
    found = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k == key:
                found += v if isinstance(v, list) else [v]
            found += json_values(v, key)
    elif isinstance(obj, list):
        for v in obj:
            found += json_values(v, key)
    return found


def json_first(obj, key):
    values = json_values(obj, key)
    value = values[0] if values else None
    return value.get("_content") if isinstance(value, dict) else value


def soap_at(ctx, port, path, request_name, namespace, payload, token=None):
    """A SOAP call in JSON to the server's address on this port. Returns (HTTP status, response body or None, fault code
    or None): codes only, never the fault's text, which may name the account. A failed connection raises OSError."""
    envelope = {"Body": {request_name: dict({"_jsns": namespace}, **payload)}}
    if token:
        envelope["Header"] = {"context": {"_jsns": "urn:zimbra", "authToken": token}}
    status, _, raw = request(ctx.host, ctx.address, path, "POST", None, envelope, port=port, tls=ctx.tls, timeout=120)
    try:
        doc = json.loads(raw) if raw.lstrip()[:1] == b"{" else None
    except ValueError:
        doc = None
    if not isinstance(doc, dict):
        return status, None, "HTTP %d %s" % (status, "du proxy" if NGINX_ERROR_PAGE in raw else "sans réponse SOAP")
    body = doc.get("Body") or {}
    if "Fault" in body:
        error = (body["Fault"].get("Detail") or {}).get("Error") or {}
        error = error[0] if isinstance(error, list) and error else error
        return status, None, (error.get("Code") if isinstance(error, dict) else None) or "faute SOAP"
    return status, body.get(request_name.replace("Request", "Response")) or {}, None


def admin_auth(ctx, port, name, password=None, code=None, token=None, path=ADMIN_SOAP):
    """An administrator's AuthRequest, in the shapes fluid-ng-admin uses: (HTTP status, response or None, fault code)."""
    payload = {"account": {"by": "name", "_content": name}}
    if password is not None:
        payload["password"] = {"_content": password}
    if token:
        payload["authToken"] = {"_content": token, "verifyAccount": True}
    if code:
        payload["twoFactorCode"] = {"_content": code}
    return soap_at(ctx, port, path, "AuthRequest", "urn:zimbraAdmin", payload)


def second_factor_asked(response):
    return str(json_first(response, "twoFactorAuthRequired")).lower() == "true"


def admin_call(ctx, port, token):
    """An anodyne administration request with this token: the fault code, or None when it went through."""
    return soap_at(ctx, port, ADMIN_SOAP, "GetVersionInfoRequest", "urn:zimbraAdmin", {}, token)[2]


def end_session(ctx, port, token, path=ADMIN_SOAP):
    try:
        soap_at(ctx, port, path, "EndSessionRequest", "urn:zimbraAccount", {"logoff": True}, token)
    except OSError:
        pass


def admin_session(ctx, port, name, password, totp):
    """The password, then a fresh code with the provisional token, as Classic and the console sign in.
    Returns (full token, None) or (None, why)."""
    _, res, fault = admin_auth(ctx, port, name, password)
    if fault:
        return None, "mot de passe : " + fault
    token = json_first(res, "authToken")
    if not second_factor_asked(res):
        if token:
            end_session(ctx, port, token)
        return None, "aucun second facteur demandé"
    _, res, fault = admin_auth(ctx, port, name, code=totp.fresh(), token=token)
    if fault:
        return None, "code : " + fault
    token = json_first(res, "authToken")
    return (token, None) if token else (None, "code : pas de jeton")


# -- TOTP, as essais/deux-facteurs.py computes it (RFC 6238); the secret stays in memory and in ctx.secrets.

TOTP_HASHES = {"SHA1": hashlib.sha1, "SHA256": hashlib.sha256, "SHA512": hashlib.sha512}
TOTP_ATTRS = ("zimbraTwoFactorAuthHashAlgorithm", "zimbraTwoFactorCodeLength", "zimbraTwoFactorTimeWindowLength",
              "zimbraTwoFactorAuthSecretEncoding")


def seconds_of(value, default):
    """A Zimbra duration (30s, 1m, 500ms, or a bare number of seconds), in seconds."""
    m = re.fullmatch(r"(\d+)(ms|s|m|h|d)?", (value or "").strip())
    if not m:
        return default
    n, unit = int(m.group(1)), m.group(2) or "s"
    return n / 1000 if unit == "ms" else n * {"s": 1, "m": 60, "h": 3600, "d": 86400}[unit]


class Totp:
    def __init__(self, secret, digest, digits, step):
        clean = secret.replace(" ", "").upper()
        self.key = base64.b32decode(clean + "=" * (-len(clean) % 8))
        self.digest, self.digits, self.step, self.last = digest, digits, max(1, int(step)), -1

    def at(self, counter):
        mac = hmac.new(self.key, counter.to_bytes(8, "big"), self.digest).digest()
        offset = mac[-1] & 0x0F
        return str((int.from_bytes(mac[offset:offset + 4], "big") & 0x7FFFFFFF) % 10 ** self.digits).zfill(self.digits)

    def fresh(self):
        """A code of a time step not used yet: the server may refuse a code twice."""
        while True:
            counter = int(time.time()) // self.step
            if counter > self.last:
                self.last = counter
                return self.at(counter)
            time.sleep(self.step - time.time() % self.step + 1)

    def wrong(self):
        """A code that no time step near now gives."""
        counter = int(time.time()) // self.step
        valid = {self.at(counter + d) for d in range(-3, 4)}
        return next(c for c in (self.at(counter + d) for d in range(50, 200)) if c not in valid)


def attributes(out):
    """{attribute: first value} of a zmprov listing."""
    values = {}
    for line in out.splitlines():
        k, sep, v = line.partition(": ")
        if sep and not line.startswith("#"):
            values.setdefault(k.strip(), v.strip())
    return values


def totp_of(ctx, name, secret):
    """The codes of this account as the server computes them: its own settings, else the global ones."""
    _, out = zm("zmprov -l ga %s %s" % (name, " ".join(TOTP_ATTRS)))
    values = attributes(out)
    for attribute in TOTP_ATTRS:
        if attribute not in values:
            values.update(attributes(zm("zmprov -l gcf " + attribute)[1]))
    digest = TOTP_HASHES.get(values.get("zimbraTwoFactorAuthHashAlgorithm", "SHA1").upper())
    encoding = values.get("zimbraTwoFactorAuthSecretEncoding", "BASE32").upper()
    if not digest or encoding != "BASE32":
        raise Warn("codes en %s, secret en %s : l'essai ne calcule que SHA1, SHA256 ou SHA512 en BASE32" % (
            values.get("zimbraTwoFactorAuthHashAlgorithm"), encoding))
    digits = values.get("zimbraTwoFactorCodeLength", "6")
    return Totp(secret, digest, int(digits) if digits.isdigit() else 6,
                seconds_of(values.get("zimbraTwoFactorTimeWindowLength"), 30))


def enrol(ctx, name, password):
    """Enrolls the account in the app method on 443, as its user would from the web client, in deux-facteurs.py's two
    steps. Returns its codes."""
    method = {"_content": "app"}
    _, res, fault = soap_at(ctx, 443, "/service/soap", "EnableTwoFactorAuthRequest", "urn:zimbraAccount",
                            {"name": {"_content": name}, "password": {"_content": password}, "method": method})
    if fault:
        raise Fail("enrôlement d'un compte d'essai, 1re étape : " + fault)
    secret, provisional = json_first(res, "secret"), json_first(res, "authToken")
    if not secret:
        raise Fail("enrôlement d'un compte d'essai, 1re étape : pas de secret")
    ctx.secrets.append(secret)
    totp = totp_of(ctx, name, secret)
    payload = {"name": {"_content": name}, "twoFactorCode": {"_content": totp.fresh()}, "method": method}
    if provisional:
        payload["authToken"] = {"_content": provisional, "verifyAccount": "1"}
    _, _, fault = soap_at(ctx, 443, "/service/soap", "EnableTwoFactorAuthRequest", "urn:zimbraAccount", payload)
    if fault:
        raise Fail("enrôlement d'un compte d'essai, 2e étape : " + fault)
    return totp


def enrolled_admin(ctx, letter, attrs=()):
    """A delegated administrator under the second factor, enrolled: (name, password, codes)."""
    name, password = ctx.account(letter, ADMIN_2FA + tuple(attrs))
    if name not in ctx.totp:
        ctx.totp[name] = enrol(ctx, name, password)
    return name, password, ctx.totp[name]


def tfa_state(ctx):
    """fluid-ng-2fa as the installer reads it: « attendue » when mailboxd has it loaded, « absente » when it is not
    installed or not active, else the code of its status (a partial state)."""
    if ctx._tfa is None:
        if not os.access(TFA_CONFIG, os.X_OK):
            ctx._tfa = "absente"
        else:
            code, _ = sh([TFA_CONFIG, "status"], timeout=300)
            ctx._tfa = {0: "attendue", 3: "absente"}.get(code, "partielle (status rend %d)" % code)
    return ctx._tfa


def tfa_needed(ctx):
    """Why this server needs the extension loaded, or None."""
    why = []
    if has_route("/ngadmin/"):
        why.append("la console est installée")
    if r0_open(ctx):
        why.append("R0 est ouvert")
    return " et ".join(why) or None


def tfa_said(state):
    return "fluid-ng-2fa " + ("chargé" if state == "attendue" else "absent" if state == "absente" else
                            "dans un état partiel, " + state.split(" ", 1)[1].strip("()"))


def need_two_factor(ctx):
    """For the essays that enroll an account: SAUTÉ without the extension when nothing needs it, ÉCHEC when something
    does."""
    state = tfa_state(ctx)
    if state == "attendue":
        return
    why = tfa_needed(ctx)
    if why:
        raise Fail("%s alors que %s : rien ne demande le second facteur" % (tfa_said(state), why))
    if state == "absente":
        raise Skip("fluid-ng-2fa absent, ni console ni R0 ouvert")
    raise Warn(tfa_said(state) + " : aucun compte ne peut s'enrôler")


# -- R0's state, read on the server: nginx's module routes and the firewall's loaded table.

CLASSIC_RESERVED = re.compile(r"(?:^|[;{}\s])if\s*\(\s*\$\w+[^)]*\)\s*\{\s*return\s+403\s*;")
LIMIT_REQ = re.compile(r"(?:^|[;{}\s])limit_req\s+zone=(\w+)([^;]*);")


def nginx_texts(suffix):
    """{file: text without its comments} of the module routes whose name ends in suffix."""
    texts = {}
    for d, f, p in route_files(suffix):
        if os.path.isfile(p):
            text = open(p, encoding="utf-8", errors="replace").read()
            texts[os.path.join(d, f)] = QUOTED_OR_COMMENT.sub(lambda m: "" if m.group(0).startswith("#") else m.group(0), text)
    return texts


# nft lists a table its own way: counters added, sets sorted, ranges merged (7000-7999 and 8000-8999 make 7000-8999),
# long sets cut across lines, maybe numbers for names under -n. This reads the file and the listing alike into rules as
# nft means them; an independent reading, not the installer's own.
NFT_PRIORITIES = {"raw": -300, "mangle": -150, "dstnat": -100, "filter": 0, "security": 50, "srcnat": 100}
NFT_TOKEN = re.compile(r'\{[^{}]*\}|"[^"]*"|!=|[^\s{}"]+')
CT_BITS = {1: "invalid", 2: "established", 4: "related", 8: "new", 64: "untracked"}
ADDRESS_LIKE = re.compile(r"\b\d{1,3}(?:\.\d{1,3}){3}(?:/\d+)?|\b[0-9a-f]{0,4}(?::[0-9a-f]{0,4}){2,}(?:/\d+)?", re.I)


def nft_split(text, blocks):
    """The items of an nft text at its top level: (head, body) for a block « head { body } » when blocks is true, else
    (statement, None), a statement ending at a newline or a ; outside braces and quotes."""
    items, depth, buf, head, quoted = [], 0, [], None, False
    for ch in text:
        if ch == '"':
            quoted = not quoted
        if quoted or ch == '"':
            buf.append(ch)
            continue
        if ch == "{":
            depth += 1
            if depth == 1 and blocks:
                head, buf = "".join(buf).strip(), []
                continue
        elif ch == "}":
            depth -= 1
            if depth < 0:
                raise ValueError("accolade fermante sans ouvrante")
            if depth == 0 and blocks:
                items.append((head, "".join(buf)))
                buf, head = [], None
                continue
        elif ch in "\n;" and depth == 0:
            if "".join(buf).strip():
                items.append(("".join(buf).strip(), None))
            buf = []
            continue
        buf.append(ch)
    if depth or quoted:
        raise ValueError("accolade ou guillemet non fermé")
    if "".join(buf).strip():
        items.append(("".join(buf).strip(), None))
    return items


def nft_items(token):
    return [x for x in re.split(r"[\s,]+", token.strip("{} ")) if x]


def nft_ports(token, proto):
    spans = []
    for x in nft_items(token):
        a, _, b = x.partition("-")
        try:
            spans.append(tuple(int(p) if p.isdigit() else socket.getservbyname(p, "tcp" if proto == "th" else proto)
                               for p in (a, b or a)))
        except OSError:
            raise ValueError(x) from None
    merged = []
    for a, b in sorted(spans):
        if merged and a <= merged[-1][1] + 1:
            merged[-1] = (merged[-1][0], max(merged[-1][1], b))
        else:
            merged.append((a, b))
    return tuple(merged)


def nft_networks(token):
    nets = set()
    for x in nft_items(token):
        try:
            nets.add(str(ipaddress.ip_network(x, strict=False)))
        except ValueError:
            nets.add(x)  # a named set, read as such
    return frozenset(nets)


def nft_states(token):
    states = set()
    for x in nft_items(token):
        if re.fullmatch(r"0x[0-9a-f]+|\d+", x, re.I):
            states.update(name for bit, name in CT_BITS.items() if int(x, 0) & bit)
        else:
            states.add(x)
    return frozenset(states)


def nft_rule(statement):
    """A rule as nft means it: (sorted matches, verdict). Each match is (key, canonical value); counters and comments
    are left out; what this reading does not know is kept as (« autre », its words)."""
    tokens, matches, other, verdict, i = NFT_TOKEN.findall(statement), [], [], None, 0
    while i < len(tokens):
        t, nxt = tokens[i], tokens[i + 1] if i + 1 < len(tokens) else None
        value_at = i + 2
        if nxt in ("saddr", "daddr", "dport", "state") and value_at < len(tokens) and tokens[value_at] in ("==", "eq"):
            value_at += 1
        value = tokens[value_at] if value_at < len(tokens) else None
        negated = value in ("!=", "ne")
        try:
            if t == "counter":
                i += 1
            elif t in ("packets", "bytes") and nxt and nxt.isdigit() or t == "comment" and nxt:
                i += 2
            elif t in ("iif", "iifname") and nxt:
                v = nxt.strip('"')
                matches.append(("iif", "lo" if v in ("lo", "1") else v))
                i += 2
            elif t == "ct" and nxt == "state" and value and not negated:
                matches.append(("ct state", nft_states(value)))
                i = value_at + 1
            elif t in ("ip", "ip6") and nxt in ("saddr", "daddr") and value and not negated:
                matches.append(("%s %s" % (t, nxt), nft_networks(value)))
                i = value_at + 1
            elif t in ("tcp", "udp", "th") and nxt == "dport" and value and not negated:
                matches.append(("%s dport" % t, nft_ports(value, t)))
                i = value_at + 1
            elif t in ("accept", "drop", "reject", "return", "continue") and verdict is None:
                verdict, i = t, i + 1
            elif t in ("jump", "goto") and nxt and verdict is None:
                verdict, i = "%s %s" % (t, nxt), i + 2
            else:
                other.append(t)
                i += 1
        except ValueError:
            other.append(t)
            i += 1
    if other:
        matches.append(("autre", " ".join(other)))
    return tuple(sorted(matches, key=lambda m: m[0])), verdict


def nft_spec(statement, spec):
    m = re.fullmatch(r"type\s+(\w+)\s+hook\s+(\w+)(?:\s+device\s+\S+)?\s+priority\s+(.+)", statement)
    if not m:
        spec["autre"] = statement
        return
    spec.update(type=m.group(1), hook=m.group(2))
    p = re.fullmatch(r"([a-z]+|-?\d+)\s*(?:([+-])\s*(\d+))?", m.group(3).strip())
    base = (NFT_PRIORITIES.get(p.group(1)) if p.group(1).isalpha() else int(p.group(1))) if p else None
    spec["priority"] = m.group(3).strip() if base is None else \
        base + (int(p.group(3)) * (1 if p.group(2) == "+" else -1) if p.group(2) else 0)


def nft_parse(text):
    """{chain: {"spec": hook, priority and policy, "rules": [rules]}} of the last table inet fluid_ng (or zcs_ng, before the renaming) of this text, or
    None when it has none. Raises ValueError on braces that do not match."""
    text = QUOTED_OR_COMMENT.sub(lambda m: "" if m.group(0).startswith("#") else m.group(0), text)
    tables = [body for head, body in nft_split(text, True) if body is not None and head.split() in (["table", "inet", "fluid_ng"], ["table", "inet", "zcs_ng"])]
    if not tables:
        return None
    chains = {}
    for head, body in nft_split(tables[-1], True):
        words = (head or "").split()
        if body is None or len(words) != 2 or words[0] != "chain":
            continue
        spec, rules = {}, []
        for statement, _ in nft_split(body, False):
            first = statement.split()[0]
            if first == "type":
                nft_spec(statement, spec)
            elif first == "policy":
                spec["policy"] = statement.split()[-1]
            elif first != "comment":
                rules.append(nft_rule(statement))
        chains[words[1]] = {"spec": spec, "rules": rules}
    return chains


def nft_world(chain, port, family, proto="tcp"):
    """What this chain does with a new connection to this port, from an address nobody named, on a network interface:
    the first rule that surely matches decides, an accept that may match is taken as one, the policy last."""
    for matches, verdict in chain["rules"]:
        if verdict is None:
            continue  # a counter or a log alone lets the packet go on
        possible = sure = True
        for key, value in matches:
            if key == "iif":
                possible, sure = possible and value != "lo", False
            elif key == "ct state":
                possible = possible and "new" in value
            elif key in ("ip saddr", "ip6 saddr"):
                possible = possible and key == ("ip saddr" if family == 4 else "ip6 saddr") and \
                    bool(value & {"0.0.0.0/0", "::/0"})
            elif key in ("ip daddr", "ip6 daddr"):
                possible, sure = possible and key == ("ip daddr" if family == 4 else "ip6 daddr"), False
            elif key.endswith(" dport"):
                possible = possible and key.split()[0] in (proto, "th") and any(a <= port <= b for a, b in value)
            else:
                sure = False
        if not possible:
            continue
        if verdict not in ("drop", "reject"):
            return "accept" if verdict == "accept" else verdict  # a jump: what follows is not known, so not closed
        if sure:
            return verdict
    return chain["spec"].get("policy", "accept")


def world_open(chain, port):
    return any(nft_world(chain, port, family) not in ("drop", "reject") for family in (4, 6))


def nft_spans(spans):
    return ", ".join("%d" % a if a == b else "%d-%d" % (a, b) for a, b in spans)


def nft_describe(rule):
    """A rule in nft's words, the networks counted and never named."""
    matches, verdict = rule
    words = []
    for key, value in matches:
        if key.endswith("addr"):
            words.append("%s {%d réseau%s}" % (key, len(value), "x" if len(value) > 1 else ""))
        elif key.endswith("dport"):
            words.append("%s %s" % (key, nft_spans(value) if len(value) == 1 else "{ %s }" % nft_spans(value)))
        elif key == "ct state":
            words.append("ct state " + ",".join(sorted(value)))
        elif key == "iif":
            words.append('iif "%s"' % value)
        else:
            words.append(ADDRESS_LIKE.sub("…", value))
    return " ".join(words + [verdict or "(sans verdict)"])


def tcp_drops(chain):
    """The TCP ports a rule of this chain drops for anyone, merged."""
    spans = [s for matches, verdict in chain["rules"] if verdict == "drop"
             and not any(k.endswith("saddr") or k in ("iif", "autre") for k, _ in matches)
             for k, v in matches if k in ("tcp dport", "th dport") for s in v]
    return nft_ports(", ".join(nft_spans([s]) for s in spans), "tcp") if spans else ()


def console(ctx):
    """R0's state, read once: the firewall's table (« complète », « passerelle » under FIREWALL=externe with the MCP
    gateway, « aucune », « illisible »), whether it opens 9071 to the world, whether nginx keeps Classic to
    ADMIN_NETWORKS (H5) and bounds the rate on 9071 (H4), and the mode they make, else the declared one."""
    if ctx._console is None:
        admin_conf = "\n".join(nginx_texts(".admin.conf").values())
        st = {"file": os.path.exists(FIREWALL_RULES), "reserved": bool(CLASSIC_RESERVED.search(admin_conf)),
              "limited": bool(LIMIT_REQ.search(admin_conf)), "chain": None, "open": None, "mode": None, "source": None,
              "error": None, "mismatch": None}
        try:
            code, out = sh(["nft", "list", "table", "inet", NFT_TABLE], timeout=60)
        except FileNotFoundError:
            code, out = 1, "No such file or directory (nft absent)"
        chains = None
        if code == 0:
            try:
                chains = nft_parse(out)
            except ValueError as e:
                out = str(e)
        if code != 0:
            st["table"] = "aucune" if "No such file or directory" in out else "illisible"
            st["error"] = out.strip()[:120]
        elif not chains or "input" not in chains:
            st["table"], st["error"] = "illisible", "pas de chaîne input lisible (%s)" % out.strip()[:80]
        else:
            st["chain"] = chain = chains["input"]
            marked = False
            if st["file"]:
                with open(FIREWALL_RULES, encoding="utf-8", errors="replace") as f:
                    marked = any(line.startswith("# FIREWALL=externe") for line in f)
            st["table"] = "passerelle" if marked or tcp_drops(chain) == ((7073, 7073),) else "complète"
            if st["table"] == "complète":
                st["open"] = world_open(chain, 9071)
        if st["open"] is not None:
            st["mode"] = ("ngadmin" if st["reserved"] else "tout") if st["open"] else "non"
            st["source"] = "table"
            if ctx.declared and ctx.declared != st["mode"]:
                st["mismatch"] = "déclaré %s (--console-ouverte %s)" % (R0_MODES[ctx.declared], ctx.declared)
        elif ctx.declared:
            st["mode"], st["source"] = ctx.declared, "déclaré"
        ctx._console = st
    return ctx._console


def r0_open(ctx):
    return console(ctx)["mode"] in ("ngadmin", "tout")


def r0_said(ctx):
    st = console(ctx)
    if st["mode"] is None:
        return "état de R0 inconnu : ni table de l'installeur qui le dise, ni --console-ouverte"
    said = "R0 %s, %s" % (R0_MODES[st["mode"]], "lu dans la table du pare-feu" if st["source"] == "table"
                          else "déclaré par --console-ouverte")
    return said + (" (%s)" % st["mismatch"] if st["mismatch"] else "")


def admin_accounts(ctx):
    """Every account with an administration flag, this run's left out: ADMIN_ATTRS' values, its name, and whether it
    is enrolled: zimbraTwoFactorAuthEnabled at TRUE and a TOTP secret, as the installer's TFA_ENROLLED (the secret's
    presence only, from an LDAP filter: the value never leaves zmprov). Read once; a failed read is a failure, never an
    empty list."""
    if ctx._admins is None:
        code, out = zm("zmprov -l sa " + shlex.quote(ADMIN_FILTER))
        names = [line.strip().lower() for line in out.splitlines() if re.fullmatch(r"[^\s@#:]+@[^\s@]+", line.strip())]
        if code != 0 or "ERROR" in out or not names:
            raise Fail("liste des comptes d'administration illisible (zmprov -l sa)")
        names = [n for n in names if n not in ctx.accounts]
        code, out = zm("zmprov -l sa " + shlex.quote(
            "(&%s(zimbraTwoFactorAuthEnabled=TRUE)(zimbraTwoFactorAuthSecret=*))" % ADMIN_FILTER))
        if code != 0 or "ERROR" in out:
            raise Fail("enrôlement des administrateurs illisible (zmprov -l sa)")
        enrolled = {line.strip().lower() for line in out.splitlines() if "@" in line}
        code, out = zm("zmprov -l", stdin="".join("ga %s %s\n" % (n, " ".join(ADMIN_ATTRS)) for n in names))
        blocks, current = {}, None
        for line in out.splitlines():
            line = re.sub(r"^(?:prov> ?)+", "", line)
            m = re.match(r"# name (\S+)", line)
            if m:
                current = blocks.setdefault(m.group(1).lower(), {})
                continue
            k, sep, v = line.partition(": ")
            if sep and current is not None:
                current.setdefault(k.strip(), v.strip())
        if code != 0 or "ERROR" in out or set(blocks) != set(names):
            raise Fail("attributs des comptes d'administration illisibles : %d lu(s) sur %d" % (
                len(set(blocks) & set(names)), len(names)))
        ctx._admins = [dict(blocks[n], name=n, enrolled=n in enrolled) for n in names]
    return ctx._admins


def lockout_h3(record):
    """The administrators' lockout of H3 (decision Q-B): on the second factor only."""
    return true(record, "zimbraPasswordLockoutEnabled") and number(record, "zimbraPasswordLockoutMaxFailures") == 0 and \
        number(record, "zimbraTwoFactorAuthLockoutMaxFailures") > 0


def h2_evidence(ctx, h3_seen):
    """What shows that this server's installer imposes the second factor on administrators (H2), or None. H2 came with
    R0 (H1), the rate bound (H4), Classic kept to ADMIN_NETWORKS (H5) and the lockout of H3; an installer without any of
    them shows nothing, and S17 then only warns."""
    st = console(ctx)
    if st["open"]:
        return "R0 ouvert dans la table du pare-feu"
    if ctx.declared:
        return "--console-ouverte donné"
    if st["limited"] or st["reserved"]:
        return "règles de R0 dans les routes de nginx"
    if h3_seen:
        return "verrouillage H3 posé sur des administrateurs"
    return None


@r0_test("S17", "Comptes d'administration sous double authentification",
         "session d'administration au seul mot de passe, par un compte que la double authentification ne couvre pas")
def admins_two_factor(ctx):
    admins = admin_accounts(ctx)
    exporters = {"%s@%s" % (n, ctx.domain.lower()) for n in (EXPORTER, EXPORTER_OLD)}
    people = [a for a in admins if not true(a, "zimbraIsSystemAccount")]
    unknown_system = [a for a in admins if true(a, "zimbraIsSystemAccount") and a["name"] not in exporters]
    flags = [a for a in people if not (true(a, "zimbraFeatureTwoFactorAuthAvailable")
                                       and true(a, "zimbraFeatureTwoFactorAuthRequired"))]
    to_enrol = [a for a in people if a not in flags and not a["enrolled"]]
    h3 = [a for a in people if lockout_h3(a)]
    no_h3 = [a for a in people if a not in h3] if h3 else []
    by_password = [a for a in people if true(a, "zimbraPasswordLockoutEnabled")
                   and number(a, "zimbraPasswordLockoutMaxFailures") > 0]
    evidence, opened = h2_evidence(ctx, h3), r0_open(ctx)
    fails, warns = [], []
    if flags:
        said = "%d administrateur(s) sur %d sans zimbraFeatureTwoFactorAuthAvailable et Required à TRUE" % (
            len(flags), len(people))
        if evidence:
            fails.append(said + " (l'installeur les pose, H2 : %s)" % evidence)
        else:
            warns.append(said + " (rien ne montre que l'installeur les pose)")
    if to_enrol:
        warns.append("%d administrateur(s) pas encore enrôlé(s)%s (enrôlé : un secret TOTP et "
                     "zimbraTwoFactorAuthEnabled à TRUE)" % (len(to_enrol), ", à enrôler avant tout (Q-C)"
                                                              if opened else ""))
    if unknown_system:
        said = "%d compte(s) système avec un drapeau d'administration, autre(s) que l'exporteur : la double " \
               "authentification ne couvre pas un compte système" % len(unknown_system)
        (fails if opened else warns).append(said)
    if by_password:
        warns.append("%d administrateur(s) verrouillable(s) au mot de passe (zimbraPasswordLockoutMaxFailures > 0) : "
                     "Q-B ne verrouille que sur le second facteur" % len(by_password))
    if no_h3:
        warns.append("%d administrateur(s) sans le verrouillage H3 que portent %d autre(s)" % (len(no_h3), len(h3)))
    detail = " ; ".join(fails + warns + [r0_said(ctx)])
    if fails:
        raise Fail(detail)
    if warns:
        raise Warn(detail)
    return "%d administrateur(s), tous sous double authentification et enrôlés%s ; %d compte(s) système connu(s) ; %s" % (
        len(people), ", verrouillage H3" if h3 else "", len(admins) - len(people), r0_said(ctx))


@r0_test("S18", "Classic par 9071 et 7071 : le mot de passe seul n'ouvre pas de session à un administrateur enrôlé",
         "session d'administration de Classic avec le seul mot de passe d'un administrateur")
def classic_password_only(ctx):
    need_two_factor(ctx)
    name, password, totp = enrolled_admin(ctx, "r0a")
    said, provisional_on, refused = [], None, False
    for port in (9071, 7071):
        try:
            status, res, fault = admin_auth(ctx, port, name, password)
        except ConnectionRefusedError:
            said.append("%d sans écoute" % port)
            continue
        if fault:
            if port == 9071 and fault == "HTTP 403 du proxy":
                said.append("9071 : Classic réservé, 403 du proxy")
            else:
                said.append("%d : mot de passe juste refusé (%s)" % (port, fault))
                refused = True
            continue
        token = json_first(res, "authToken")
        if not second_factor_asked(res):
            if token:
                end_session(ctx, port, token)
            raise Fail("%d : le mot de passe seul ouvre une session d'administration" % port)
        fault = admin_call(ctx, port, token)
        if fault is None:
            end_session(ctx, port, token)
            raise Fail("%d : le jeton provisoire passe une requête d'administration (GetVersionInfoRequest)" % port)
        said.append("%d : second facteur demandé, jeton provisoire refusé (%s)" % (port, fault))
        provisional_on = provisional_on or port
    if provisional_on is None:
        raise (Fail if refused else Warn)("aucun port n'a pu être essayé jusqu'au second facteur : " + " ; ".join(said))
    token, why = admin_session(ctx, provisional_on, name, password, totp)
    fault = admin_call(ctx, provisional_on, token) if token else why
    if token:
        end_session(ctx, provisional_on, token)
    if fault:
        raise Fail("témoin sur %d : le mot de passe et un code juste n'ouvrent pas de session (%s), l'essai ne prouve "
                   "rien" % (provisional_on, fault))
    return " ; ".join(said) + " ; témoin sur %d : session avec le code, puis fermée" % provisional_on


def console_page(ctx, path, form=None, cookies=None):
    """One request to the console on 9071, as a browser: (status, Location, {name: value} of every Set-Cookie, the
    page's text). A form is posted, same-origin."""
    headers = {"User-Agent": BROWSER_UA}
    body = None
    if cookies:
        headers["Cookie"] = "; ".join("%s=%s" % kv for kv in cookies.items())
    if form is not None:
        body = urllib.parse.urlencode(form)
        headers.update({"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://%s:9071" % ctx.host})
    conn = Connection(ctx.host, ctx.address, 9071, ctx.tls, 60)
    try:
        conn.request("POST" if form is not None else "GET", path, body=body, headers=headers)
        res = conn.getresponse()
        page = res.read(1 << 20)
        set_cookies = {}
        for line in res.msg.get_all("Set-Cookie") or []:
            cookie, _, rest = line.partition("=")
            set_cookies[cookie.strip()] = rest.split(";", 1)[0]
        return res.status, res.getheader("Location", ""), set_cookies, html.unescape(page.decode("utf-8", "replace"))
    finally:
        conn.close()


# The console's own words (fluid-ng-admin, internal/console/server.go): no second factor, and enrolment first.
CONSOLE_REFUSALS = (("r0b", DELEGATED + (("zimbraFeatureTwoFactorAuthAvailable", "FALSE"),), "sans second facteur",
                     "et ce compte ne l'a pas"),
                    ("r0c", ADMIN_2FA, "non enrôlé", "doit d'abord activer sa double authentification"))


@r0_test("S19", "/ngadmin refuse l'administrateur sans second facteur et celui qui n'est pas enrôlé",
         "session de la console par le mot de passe seul d'un administrateur")
def console_refusals(ctx):
    if not has_route("/ngadmin/"):
        raise Skip("pas de location /ngadmin/ dans " + ROUTES)
    said = []
    for letter, attrs, label, marker in CONSOLE_REFUSALS:
        name, password = ctx.account(letter, attrs)
        status, _, jar, _ = console_page(ctx, "/ngadmin/connexion")
        csrf = jar.get("ngadmin_csrf")
        if status != 200 or not csrf:
            raise Fail("/ngadmin/connexion sur 9071 : HTTP %d%s" % (status, "" if csrf else ", sans jeton CSRF"))
        status, _, set_cookies, page = console_page(ctx, "/ngadmin/connexion", {"compte": name, "motdepasse": password,
                                                                                "csrf": csrf}, jar)
        jar.update(set_cookies)
        if "ngadmin_session" in set_cookies:
            raise Fail("%s : la console a ouvert une session (HTTP %d)" % (label, status))
        if status == 429:
            raise Warn("%s : limiteur de la console (429), refus non vérifié" % label)
        if status != 403 or marker not in page:
            raise Fail("%s : HTTP %d%s, au lieu du refus attendu" % (
                label, status, " sans son motif" if status == 403 else ", page du second facteur" if 'name="code"' in page
                else ""))
        status, target, _, _ = console_page(ctx, "/ngadmin/", cookies=jar)
        if status != 303 or not target.endswith("/ngadmin/connexion"):
            raise Fail("%s : après le refus, /ngadmin/ rend HTTP %d vers %r" % (label, status, target))
        said.append("%s : 403 et son motif, puis /ngadmin/ renvoie vers la connexion" % label)
    return " ; ".join(said)


@r0_test("S20", "Pas de session d'administration par le 443",
         "session d'administration ouverte par le port du webmail, hors de 9071 et de ses règles")
def admin_on_443(ctx):
    need_two_factor(ctx)
    name, password, totp = enrolled_admin(ctx, "r0a")
    said = []
    for path in (ADMIN_SOAP, "/service/soap"):
        status, res, fault = admin_auth(ctx, 443, name, password, code=totp.fresh(), path=path)
        token = json_first(res, "authToken") if res else None
        if token:
            end_session(ctx, 443, token, path)
            raise Fail("%s sur 443 : jeton d'administration rendu au mot de passe et au code (HTTP %d)" % (path, status))
        said.append("%s : %s" % (path, fault or "HTTP %d sans jeton" % status))
    return "aucun jeton ; " + " ; ".join(said)


def account_status(ctx, name, waited=None):
    """zimbraAccountStatus of a test account, read in LDAP; with waited, read again for a few seconds until it is that."""
    for _ in range(5):
        values = zmprov_values("ga %s zimbraAccountStatus" % name, "zimbraAccountStatus")
        if not values:
            raise Fail("zimbraAccountStatus d'un compte d'essai illisible")
        if waited is None or values[0] == waited:
            break
        time.sleep(1)
    return values[0]


@r0_test("S21", "Le second facteur verrouille l'administrateur, le mot de passe non",
         "devinette du second facteur d'un administrateur ; verrouillage de l'administrateur par ses mots de passe faux")
def admin_lockout(ctx):
    h3 = [a for a in admin_accounts(ctx) if not true(a, "zimbraIsSystemAccount") and lockout_h3(a)]
    if not h3:
        raise Skip("verrouillage des administrateurs sur le second facteur non configuré (H3 absent)")
    need_two_factor(ctx)
    # The administrators' policy, the threshold lowered to 3 on the test accounts: the few deliberate failures below.
    policy = (("zimbraPasswordLockoutEnabled", "TRUE"), ("zimbraPasswordLockoutMaxFailures", "0"),
              ("zimbraTwoFactorAuthLockoutMaxFailures", "3")) + tuple(
        (k, h3[0][k]) for k in ("zimbraPasswordLockoutDuration", "zimbraPasswordLockoutFailureLifetime")
        if re.fullmatch(r"\d+(ms|s|m|h|d)?", h3[0].get(k, "")))
    # 7071 directly, without X-Forwarded-For: the filter by address does not count them, the rest of the run is not
    # held back.
    name, password = ctx.account("r0e", DELEGATED + policy)
    for _ in range(4):
        _, res, fault = admin_auth(ctx, 7071, name, secrets.token_urlsafe(18))
        if not fault:
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("mot de passe faux accepté")
    status = account_status(ctx, name)
    if status != "active":
        raise Fail("4 mots de passe faux : statut %s, alors que seul le second facteur doit verrouiller" % status)
    _, res, fault = admin_auth(ctx, 7071, name, password)
    if fault and fault != "account.TWO_FACTOR_SETUP_REQUIRED":  # a class of service may require the second factor
        raise Fail("après 4 mots de passe faux, le juste est refusé (%s)" % fault)
    if res and json_first(res, "authToken") and not second_factor_asked(res):
        end_session(ctx, 7071, json_first(res, "authToken"))
    name, password, totp = enrolled_admin(ctx, "r0d", policy)
    wrong = 0
    for _ in range(3):
        _, res, fault = admin_auth(ctx, 7071, name, password)
        if fault:
            break
        if not second_factor_asked(res):
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("mot de passe seul : aucun second facteur demandé")
        _, res, fault = admin_auth(ctx, 7071, name, code=totp.wrong(), token=json_first(res, "authToken"))
        if not fault:
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("code faux accepté")
        wrong += 1
    status = account_status(ctx, name, "lockout")
    if status != "lockout":
        raise Fail("%d code(s) faux : statut %s, pas lockout" % (wrong, status))
    token, locked = admin_session(ctx, 7071, name, password, totp)
    if token:
        end_session(ctx, 7071, token)
        raise Fail("compte verrouillé, et pourtant une session au mot de passe et au code juste")
    # As the documentation says to (H3): zmprov ma, through mailboxd, whose cache sees it at once.
    code, out = zm("zmprov", stdin="ma %s zimbraAccountStatus active\n" % name)
    if code != 0 or "ERROR" in out:
        raise Fail("déverrouillage par zmprov ma refusé : " + ctx.masked(out)[:160])
    token, why = admin_session(ctx, 7071, name, password, totp)
    fault = admin_call(ctx, 7071, token) if token else why
    if token:
        end_session(ctx, 7071, token)
    if fault:
        raise Fail("après déverrouillage (zmprov ma … zimbraAccountStatus active), pas de session : " + fault)
    return "4 mots de passe faux : toujours active ; %d codes faux : lockout, puis le code juste refusé (%s) ; " \
           "déverrouillé par zmprov ma : session rouverte" % (wrong, locked)


def code_failures(name):
    """(zimbraAccountStatus, number of zimbraTwoFactorAuthLockoutFailureTime values) of a test account, read in LDAP."""
    _, out = zm("zmprov -l ga %s zimbraAccountStatus zimbraTwoFactorAuthLockoutFailureTime" % name)
    status = [line.partition(": ")[2].strip() for line in out.splitlines() if line.startswith("zimbraAccountStatus:")]
    if not status:
        raise Fail("zimbraAccountStatus d'un compte d'essai illisible")
    return status[0], sum(line.startswith("zimbraTwoFactorAuthLockoutFailureTime:") for line in out.splitlines())


def admin_password_step(ctx, name, password, done):
    """The provisional token the right password gives on 7071; done says what came before, for the failure."""
    _, res, fault = admin_auth(ctx, 7071, name, password)
    if fault or not second_factor_asked(res):
        raise Fail("mot de passe juste après %s : %s" % (done, fault or "aucun second facteur demandé"))
    return json_first(res, "authToken")


@r0_test("S27", "Codes faux d'un administrateur : comptés jusqu'au seuil, effacés par un code juste ou par zmprov ma",
         "devinette du second facteur d'un administrateur")
def admin_code_count(ctx):
    need_two_factor(ctx)
    # Accounts of its own, the code threshold lowered to 3 and the password one at 0; 7071 directly.
    policy = (("zimbraPasswordLockoutEnabled", "TRUE"), ("zimbraPasswordLockoutMaxFailures", "0"),
              ("zimbraTwoFactorAuthLockoutMaxFailures", "3"))
    # Three wrong codes, the right password before each: the count read before each code is 0, 1, 2, then lockout.
    name, password, totp = enrolled_admin(ctx, "r0f", policy)
    faults, counts = [], []
    for _ in range(3):
        token = admin_password_step(ctx, name, password, "%d code(s) faux" % len(faults))
        counts.append(code_failures(name)[1])
        _, res, fault = admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
        if not fault:
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("code faux accepté")
        faults.append(fault)
    if faults[:2] != ["account.TWO_FACTOR_AUTH_FAILED"] * 2:
        raise Fail("codes faux sous le seuil : %s, et non account.TWO_FACTOR_AUTH_FAILED" % ", ".join(faults[:2]))
    status, _ = code_failures(name)
    if counts != [0, 1, 2] or status != "lockout":
        raise Fail("3 codes faux, le mot de passe juste avant chacun : statut %s ; codes faux lus avant chacun : %s, "
                   "attendus 0, 1, 2" % (status, ", ".join(map(str, counts))))
    code, out = zm("zmprov", stdin="ma %s zimbraAccountStatus active\n" % name)
    if code != 0 or "ERROR" in out:
        raise Fail("déverrouillage par zmprov ma refusé : " + ctx.masked(out)[:160])
    status, count = code_failures(name)
    if status != "active" or count:
        raise Fail("après zmprov ma … zimbraAccountStatus active : statut %s, %d code(s) faux comptés"
                   % (status, count))
    # One provisional token: two wrong codes, the right one, two wrong codes: still active, two counted.
    name, password, totp = enrolled_admin(ctx, "r0g", policy)
    token = admin_password_step(ctx, name, password, "l'enrôlement")
    for _ in range(2):
        admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
    _, res, fault = admin_auth(ctx, 7071, name, code=totp.fresh(), token=token)
    if fault:
        raise Fail("code juste refusé après 2 faux (%s)" % fault)
    end_session(ctx, 7071, json_first(res, "authToken"))
    after_right = code_failures(name)[1]
    for _ in range(2):
        admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
    status, count = code_failures(name)
    if status != "active" or count != 2:
        raise Fail("2 faux, le code juste, 2 faux sur un même jeton : statut %s, %d code(s) faux comptés "
                   "(%d après le juste), attendus active et 2" % (status, count, after_right))
    return "3 codes faux, le mot de passe juste avant chacun : 0, 1, 2 comptés avant chacun, puis lockout ; " \
           "zmprov ma : active, aucun compté ; 2 faux, le juste, 2 faux sur un même jeton : active, 2 comptés"


LIMIT_REQ_ZONE = re.compile(r"(?:^|[;{}\s])limit_req_zone\s+([^;]*);")
LIMIT_REQ_STATUS = re.compile(r"(?:^|[;{}\s])limit_req_status\s+(\d{3})\s*;")


def rate_bound(ctx):
    """H4 as nginx reads it: (zone, requests per second, burst, nodelay, refusal status, key), or Skip when 9071 has
    no limit_req; a limit without its zone is a failure."""
    admin = "\n".join(nginx_texts(".admin.conf").values())
    every = "\n".join(nginx_texts("").values())
    m = LIMIT_REQ.search(admin)
    if not m:
        raise Skip("pas de limit_req dans %s/*.admin.conf (H4 absent)" % ROUTES)
    zone, options = m.group(1), m.group(2)
    burst = re.search(r"\bburst=(\d+)", options)
    for z in LIMIT_REQ_ZONE.findall(every):
        if re.search(r"\bzone=%s:" % re.escape(zone), z):
            rate = re.search(r"\brate=(\d+)r/([sm])", z)
            if not rate:
                raise Fail("limit_req_zone %s sans débit lisible" % zone)
            per_second = int(rate.group(1)) / (60 if rate.group(2) == "m" else 1)
            status = LIMIT_REQ_STATUS.search(admin) or LIMIT_REQ_STATUS.search(every)
            return (zone, per_second, int(burst.group(1)) if burst else 0, "nodelay" in options.split(),
                    int(status.group(1)) if status else 503, z.split()[0])
    raise Fail("limit_req zone=%s sans limit_req_zone dans %s : nginx refuserait cette configuration" % (zone, ROUTES))


@r0_test("S22", "Débit borné sur 9071", "inondation de la console et de Classic par 9071 ouvert au monde")
def admin_rate(ctx):
    zone, per_second, burst, nodelay, refused, key = rate_bound(ctx)
    if not nodelay:
        raise Warn("limit_req zone=%s sans nodelay : la rafale est retardée, pas refusée, l'essai ne la mesure pas" % zone)
    if not has_route("/ngadmin/"):
        raise Skip("pas de location /ngadmin/ : rien de léger à demander sous la limite")
    # A page the console serves, not « / »: its return runs before limit_req (rewrite phase), it is never counted.
    path, seen, sent, conn, broken = "/ngadmin/connexion", {}, 0, None, 0
    t0 = time.monotonic()
    try:
        while sent < min(5000, burst + 25 + per_second * (time.monotonic() - t0)):
            try:
                if conn is None:
                    conn = Connection(ctx.host, ctx.address, 9071, ctx.tls, 30)
                conn.request("GET", path, headers={"User-Agent": BROWSER_UA})
                res = conn.getresponse()
                res.read()
            except (http.client.HTTPException, ConnectionError):
                if conn:
                    conn.close()
                conn, broken = None, broken + 1
                if broken > 20:
                    raise
                continue
            sent += 1
            seen[res.status] = seen.get(res.status, 0) + 1
            if res.status == refused:
                break
            if res.will_close:
                conn.close()
                conn = None
    finally:
        if conn:
            conn.close()
    elapsed = time.monotonic() - t0
    counted = ", ".join("%d × %d" % (n, s) for s, n in sorted(seen.items()))
    exempt = re.search(r"\b(?:geo|map)\s+[^{;]*%s\s*\{" % re.escape(key), "\n".join(nginx_texts("").values()))
    if refused not in seen:
        said = "%d requêtes en %.1f s sans un %d (%s), pour %s r/s et une rafale de %d" % (
            sent, elapsed, refused, counted, per_second, burst)
        if exempt:
            raise Warn(said + " ; la clé %s vient d'un geo ou d'un map : l'adresse du serveur en est peut-être exemptée, "
                       "exterieur.py le dira" % key)
        raise Fail(said)
    time.sleep(1 / per_second + 0.5)
    status, _, _ = request(ctx.host, ctx.address, path, port=9071, tls=ctx.tls, headers={"User-Agent": BROWSER_UA})
    if status == refused:
        raise Fail("%d après %d requêtes, puis encore %d après %.1f s : la limite ne se relâche pas" % (
            refused, sent, refused, 1 / per_second + 0.5))
    return "%d requêtes en %.1f s (%s) : %d à la %de, pour %s r/s et une rafale de %d ; HTTP %d après %.1f s" % (
        sent, elapsed, counted, refused, sent, per_second, burst, status, 1 / per_second + 0.5)


# Zimbra's internal ports as the installer closes them (INTERNAL_TCP), but 9071: closed to the world whatever R0 says,
# 7071 among them.
CLOSED_TCP = ((389, 389), (636, 636), (3306, 3306), (3310, 3310), (7000, 8999), (10024, 10032), (10663, 10663),
              (11211, 11211), (23232, 23233))


@r0_test("S23", "Le pare-feu suit R0 : 9071 au monde si déclaré, 7071 jamais",
         "accès du monde à 7071 ou à un port interne, par une règle qui ouvre trop large")
def firewall_r0(ctx):
    st = console(ctx)
    if st["table"] == "aucune" and not st["file"]:
        raise Skip("pas de table de l'installeur (FIREWALL=non, ou externe sans passerelle)")
    if st["table"] in ("aucune", "illisible"):
        raise Fail("table inet %s %s : %s" % (NFT_TABLE, "non chargée alors que %s existe" % FIREWALL_RULES
                                                  if st["table"] == "aucune" else "illisible", st["error"]))
    chain = st["chain"]
    if st["table"] == "passerelle":
        if world_open(chain, 7073):
            raise Fail("FIREWALL=externe avec la passerelle MCP : 7073 n'est pas fermé au monde")
        return "FIREWALL=externe avec la passerelle MCP : 7073 fermé ici ; 7071, 9071 et le reste relèvent du pare-feu " \
               "en amont (exterieur.py E1, depuis le réseau)"
    opened = [p for a, b in CLOSED_TCP for p in range(a, b + 1) if world_open(chain, p)]
    if opened:
        raise Fail("ouverts au monde par la table : %d port(s) interne(s)%s, dont %s" % (
            len(opened), ", 7071 compris" if 7071 in opened else "", ", ".join(str(p) for p in opened[:5])))
    if st["open"]:
        if ctx.declared == "non":
            raise Fail("9071 ouvert au monde alors que R0 est déclaré fermé (--console-ouverte non)")
        if ctx.declared == "ngadmin" and not st["reserved"]:
            raise Fail("9071 ouvert au monde, /ngadmin seul déclaré, mais rien ne réserve Classic à ADMIN_NETWORKS "
                       "(pas de return 403 dans %s/*.admin.conf)" % ROUTES)
        raise Warn("R0 en vigueur : 9071 ouvert au monde (%s) ; 7071 et les ports internes fermés ; S17, S25 et S26 "
                   "sont stricts" % R0_MODES[st["mode"]])
    if ctx.declared in ("ngadmin", "tout"):
        raise Warn("R0 déclaré %s (--console-ouverte %s), mais la table ferme 9071 au monde" % (
            R0_MODES[ctx.declared], ctx.declared))
    return "7071, 9071 et les ports internes fermés au monde (R0 fermé)"


def nft_spec_said(spec):
    return " ".join("%s %s" % (k, spec[k]) for k in ("type", "hook", "priority", "policy", "autre") if k in spec)


def spans_minus(spans, others):
    """The ports of spans that others do not cover."""
    left = []
    for a, b in spans:
        for c, d in others:
            if c <= a <= d:
                a = d + 1
            elif a < c <= b:
                left.append((a, c - 1))
                a = d + 1
            if a > b:
                break
        if a <= b:
            left.append((a, b))
    return tuple(left)


def nft_compare(expected, loaded):
    """What the loaded table does differently from the written rules, in named messages; nothing when they are the same.
    Rules are compared as nft means them, in their order."""
    if not loaded:
        return ["pas de table inet %s lisible" % NFT_TABLE]
    diffs = []
    for name, want in expected.items():
        have = loaded.get(name)
        if have is None:
            diffs.append("chaîne %s absente" % name)
            continue
        if have["spec"] != want["spec"]:
            diffs.append("chaîne %s : %s au lieu de %s" % (name, nft_spec_said(have["spec"]), nft_spec_said(want["spec"])))
        if not have["rules"] and want["rules"]:
            diffs.append("chaîne %s vide" % name)
            continue
        if have["rules"] == want["rules"]:
            continue
        extra, missing = list(have["rules"]), []
        for rule in want["rules"]:
            if rule in extra:
                extra.remove(rule)
            else:
                missing.append(rule)
        want_drops, have_drops = tcp_drops(want), tcp_drops(have)
        if want_drops and not have_drops:
            diffs.append("aucune règle ne jette les ports internes")
        elif spans_minus(want_drops, have_drops):
            diffs.append("la règle qui jette ne couvre plus : " + nft_spans(spans_minus(want_drops, have_drops)))
        if want_drops != have_drops:
            extra = [r for r in extra if not (r[1] == "drop" and any(k.endswith("dport") for k, _ in r[0]))]
            missing = [r for r in missing if not (r[1] == "drop" and any(k.endswith("dport") for k, _ in r[0]))]
        diffs += ["règle en trop : " + nft_describe(r) for r in extra]
        diffs += ["règle manquante : " + nft_describe(r) for r in missing]
        if not extra and not missing and want_drops == have_drops:
            diffs.append("chaîne %s : les mêmes règles, dans un autre ordre" % name)
    diffs += ["chaîne en trop : %s" % name for name in loaded if name not in expected]
    return diffs


@r0_test("S24", "La table chargée est celle que l'installeur a écrite",
         "règle ajoutée ou retirée à la main, ou table perdue, que rien ne signale")
def firewall_loaded(ctx):
    if not os.path.exists(FIREWALL_RULES):
        raise Skip("pas de %s (FIREWALL=non, ou externe sans passerelle)" % FIREWALL_RULES)
    try:
        with open(FIREWALL_RULES, encoding="utf-8") as f:
            expected = nft_parse(f.read())
    except (OSError, ValueError) as e:
        raise Fail("%s illisible : %s" % (FIREWALL_RULES, e))
    if not expected:
        raise Fail("pas de table inet %s dans %s" % (NFT_TABLE, FIREWALL_RULES))
    # Read again for a few seconds: one reading on 22.04 once missed a rule that was there (the installer's status).
    first, reads = None, 0
    for reads in range(1, 6):
        try:
            code, out = sh(["nft", "list", "table", "inet", NFT_TABLE], timeout=60)
        except FileNotFoundError:
            code, out = 1, "nft absent"
        try:
            diffs = nft_compare(expected, nft_parse(out)) if code == 0 else ["table non chargée : " + out.strip()[:100]]
        except ValueError as e:
            diffs = ["table illisible : %s" % e]
        if not diffs:
            break
        first = first or diffs
        time.sleep(1)
    code, out = sh(["systemctl", "is-enabled", FIREWALL_UNIT], timeout=60)
    unit = out.strip().splitlines()[-1] if out.strip() else "illisible"
    problems = ["la table chargée diffère des règles écrites (cinq lectures, la première : %s)" % " ; ".join(first[:6])
                ] if diffs else []
    if unit != "enabled":
        problems.append("unité %s : %s, la table ne serait pas rechargée au démarrage" % (FIREWALL_UNIT, unit))
    if problems:
        raise Fail(" ; ".join(problems))
    rules = sum(len(c["rules"]) for c in expected.values())
    return "%d règle(s), les mêmes que dans %s%s ; unité activée" % (
        rules, FIREWALL_RULES, "" if reads == 1 else " (à la lecture %d)" % reads)


# The values never reach Python: awk counts them in zimbra's shell, and only the counts come back.
PREAUTH_COUNT = ("zmprov -l gad -v 2>&1 | awk '/^# name /{d++} /^zimbraPreAuthKey:/{k++} /^ERROR/{e++} "
                 "END{printf \"domaines=%d cles=%d erreurs=%d\\n\", d, k, e}'; exit ${PIPESTATUS[0]}")


@r0_test("S25", "Pas de clé de préauth de domaine quand R0 est ouvert",
         "jeton d'administration par la préauthentification, sans second facteur, par 9071 ouvert au monde")
def preauth_keys(ctx):
    """As strict as the installer's status (console_open_status): under « tout », /service/preauth is reached on 9071
    from the whole network, and a key is a failure. Under « ngadmin », nginx answers it 403 outside ADMIN_NETWORKS (H5,
    which E8 of exterieur.py checks from outside): a warning that says so, while that reserve is in nginx's routes, and
    a failure when it is not. R0's state unknown (no table of the installer, no --console-ouverte): a warning."""
    code, out = zm(PREAUTH_COUNT)
    m = re.search(r"domaines=(\d+) cles=(\d+) erreurs=(\d+)", out)
    if code != 0 or not m or int(m.group(3)) or not int(m.group(1)):
        raise Fail("domaines illisibles (zmprov -l gad -v)")
    domains, keys = int(m.group(1)), int(m.group(2))
    st = console(ctx)
    said = "%d domaine(s) sur %d avec une clé de préauth" % (keys, domains)
    if st["mode"] == "non":
        raise Skip("R0 fermé : " + said)
    if not keys:
        return "aucune clé de préauth sur %d domaine(s) ; %s" % (domains, r0_said(ctx))
    said += " : elle donne un jeton d'administrateur sans le second facteur"
    if st["mode"] == "tout":
        raise Fail(said + ", par 9071 ouvert à tout le réseau ; " + r0_said(ctx))
    if st["mode"] == "ngadmin" and st["reserved"]:
        raise Warn(said + ". Hors d'ADMIN_NETWORKS, 9071 renvoie /service/preauth en 403 (H5, qu'E8 d'exterieur.py "
                   "vérifie) : elle ne passe que depuis ADMIN_NETWORKS, tant que cette réserve tient ; " + r0_said(ctx))
    if st["mode"] == "ngadmin":
        raise Fail(said + ", et les routes de nginx ne réservent pas Classic à ADMIN_NETWORKS (H5) : 9071 mène à "
                   "/service/preauth depuis tout le réseau ; " + r0_said(ctx))
    if st["mode"] is None:
        raise Warn(said + " ; " + r0_said(ctx))
    raise Fail(said + " ; état de R0 inattendu : %s" % st["mode"])


@r0_test("S26", "L'extension de double authentification est chargée",
         "Classic et la console au seul mot de passe, l'extension absente ou à moitié installée")
def two_factor_loaded(ctx):
    state, why = tfa_state(ctx), tfa_needed(ctx)
    if state == "attendue":
        return "fluid-ng-2fa chargé par mailboxd" + (" (%s)" % why if why else "")
    if why:
        raise Fail("%s alors que %s : rien ne demande le second facteur" % (tfa_said(state), why))
    if state == "absente":
        raise Skip("fluid-ng-2fa absent, ni console ni R0 ouvert")
    evidence = h2_evidence(ctx, None)
    if evidence:
        raise Fail("%s, alors que l'installeur impose le second facteur aux administrateurs (%s)" % (
            tfa_said(state), evidence))
    raise Warn(tfa_said(state) + " : à réparer avant une mise à jour")


def ds_request(ctx, path):
    """Writes, for exterieur.py, a ConvertService request signed with Document Server's secret.
    The file stays root's; it converts a public text file of Document Server itself."""
    config = json.load(open(DS_CONFIG, encoding="utf-8"))
    secret = config["services"]["CoAuthoring"]["secret"]["inbox"]["string"].encode()

    def b64(b):
        return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
    source = "https://%s%s/web-apps/apps/api/documents/api.js" % (ctx.host, ctx.zdocument)
    body = {"async": False, "filetype": "txt", "outputtype": "pdf", "key": "essai%x" % time.time_ns(), "url": source,
            "title": "essai.txt"}
    claims = {**body, "exp": int(time.time()) + 600}
    head, payload = b64(json.dumps({"alg": "HS256", "typ": "JWT"}).encode()), b64(json.dumps(claims).encode())
    body["token"] = head + "." + payload + "." + b64(hmac.new(secret, (head + "." + payload).encode(), hashlib.sha256).digest())
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump({"path": ctx.zdocument + "/ConvertService.ashx", "body": body}, f)
    print("requête signée écrite dans %s (valable 10 min)" % path)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hote", help="nom public du serveur (zmhostname par défaut)")
    ap.add_argument("--ip", help="adresse à joindre (celle du nom par défaut)")
    ap.add_argument("--groupes", help="groupes ou identifiants à lancer, séparés par des virgules")
    ap.add_argument("--rapport", help="rapport JSON")
    ap.add_argument("--marqueurs", help="rapport d'exterieur.py")
    ap.add_argument("--sans-comptes", action="store_true", help="ne crée aucun compte d'essai")
    ap.add_argument("--console-ouverte", type=console_mode, metavar="non|ngadmin|tout",
                    help="R0 tel que le fichier de réponses le choisit (OPEN_CONSOLE), quand la table du pare-feu ne le dit "
                         "pas ; donné, il dit aussi que l'installeur connaît R0, et impose donc la double authentification "
                         "aux administrateurs")
    ap.add_argument("--requete-ds", metavar="FICHIER", help="écrit seulement une requête ConvertService signée pour exterieur.py")
    args = ap.parse_args()
    if os.geteuid() != 0:
        fatal("à lancer en root, sur le serveur")
    ctx = Context(args)
    if args.requete_ds:
        ds_request(ctx, args.requete_ds)
        return 0
    print("serveur %s (%s), domaine %s, essai %s\n" % (ctx.host, ctx.address, ctx.domain, ctx.run_id))
    try:
        suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    finally:
        ctx.cleanup()
    return suite.report(args.rapport, {"host": ctx.host, "run": ctx.run_id})


if __name__ == "__main__":
    sys.exit(main())
