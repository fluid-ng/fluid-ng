#!/usr/bin/env python3
"""Tests of an installed fluid-ng server, run as root on the server itself.

    sudo python3 essais/serveur.py [--rapport serveur.json] [--groupes installation,securite]
                                   [--marqueurs exterieur.json] [--sans-comptes]
                                   [--console-ouverte non|ngadmin|tout]

Four groups: installation, fonctionnel, amavis, securite. A security test names the attack it replays.
The tests create throwaway accounts in the default class of service, with random passwords given
to zmprov by stdin and never printed, and delete them at the end, whatever happens.

The server trusts its own addresses, so a forged header cannot be replayed from here: that is
exterieur.py's job, from another machine. Given its report (--marqueurs), this suite then reads
the server's logs to see what the forgeries became.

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
ROUTES = " and ".join(ROUTE_DIRS)   # for the messages


def route_files(suffix=""):
    """[(directory, name, path)] of the files of the route directories, the new directory first, names sorted."""
    return [(d, f, os.path.join(d, f)) for d in ROUTE_DIRS if os.path.isdir(d) for f in sorted(os.listdir(d)) if f.endswith(suffix)]
NGINX_INCLUDES = ZIMBRA + "/conf/nginx/includes"

suite = Suite("fluid-ng, server tests")


# Commands never see the terminal the tests run in (screen, tmux, an SSH session with a tty), as under cron:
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
    """The text without these names (accounts, passwords, server, domain): what the tests print has none of them."""
    for name in sorted({n for n in names if n}, key=len, reverse=True):
        text = text.replace(name, "…")
    return text


class Context:
    def __init__(self, args):
        _, out = zm("zmhostname")
        self.host = args.hote or out.strip().splitlines()[-1]
        self.address = args.ip or resolve(self.host)
        if not self.address:
            fatal("address of %s not found: give --ip" % self.host)
        self.tls = tls_context(CA if os.path.exists(CA) else None)
        self.domain = (zmprov_values("gcf zimbraDefaultDomainName", "zimbraDefaultDomainName") or [self.host])[0]
        self.server_id = (zmprov_values("gs %s zimbraId" % self.host, "zimbraId") or [""])[0]
        # The proxy's mode, the server's or else the global one: "redirect" is what our installation sets, but an
        # upgrade keeps the administrator's choice, and "https" does not open port 80 at all.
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
        one, said by every test that needs it, and read again by the next."""
        if self._services is None:
            services = set(zmprov_values("gs %s zimbraServiceEnabled" % self.host, "zimbraServiceEnabled"))
            if not services:
                raise Fail("the server's zimbraServiceEnabled is unreadable")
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
            raise Skip("no accounts (--sans-comptes)")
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
                raise Fail("creation of the test account refused (zmprov through mailboxd, rc=%d): %s"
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
                raise Fail("mailbox of the test account not created in 600 s: " + self.masked(out)[-200:])
            if time.monotonic() - t0 > 20:
                print("note: creation of the mailbox of test account %s took %d s (slow storage?)"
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
        rest = ", remaining: %d (letters %s)" % (len(left), letters) if left else ""
        print("test accounts deleted: %d%s" % (len(self.accounts) - len(left), rest))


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

@suite.test("I1", "installation", "All Zimbra services are running")
def services(ctx):
    _, out = zm("zmcontrol status", timeout=300)
    rows = re.findall(r"^\s*(\S[^\n]*?)\s{2,}(Running|Stopped)\s*$", out, re.M)
    if not rows:
        raise Fail("zmcontrol status unreadable: " + out[:200])
    stopped = [name for name, state in rows if state != "Running"]
    if stopped:
        raise Fail("stopped: " + ", ".join(stopped))
    return "%d services" % len(rows)


@suite.test("I2", "installation", "Installed version")
def version(ctx):
    _, out = zm("zmcontrol -v")
    return out.strip().splitlines()[-1] if out.strip() else "unknown"


@suite.test("I3", "installation", "Nothing secret lingers after the installation",
            "reading of the installation passwords by another user of the system")
def installer_leftovers(ctx):
    bad = []
    for inst in INSTALLER_DIRS:
        if not os.path.isdir(inst):
            continue
        for name in os.listdir(inst):
            st = os.stat(os.path.join(inst, name))
            if name.startswith("zmconfig"):
                bad.append("%s/%s was not erased" % (inst, name))
            elif st.st_uid != 0 or st.st_mode & 0o077:
                bad.append("%s/%s in %o" % (inst, name, st.st_mode & 0o777))
    for name in os.listdir(ZIMBRA):
        if name.startswith("config."):
            st = os.stat(os.path.join(ZIMBRA, name))
            if st.st_mode & 0o077:
                bad.append("%s/%s in %o" % (ZIMBRA, name, st.st_mode & 0o777))
    if bad:
        raise Fail("; ".join(bad))
    return "nothing readable beyond root"


# A run directory of the installer, as prepare-upgrade names it (date +%Y%m%d-%H%M%S).
PASSAGE_NAME = re.compile(r"[0-9]{8}-[0-9]{6}")


def last_upgrade_state():
    """The state file of the last upgrade: maj/etat while one is under way; after reopen, which files it as
    maj/<YYYYMMDD-HHMMSS>/etat, the newest run (by name) that has one. A run without one is skipped: the state
    is written when access closes, so a prepare-upgrade refused before that left no upgrade there. None without any."""
    for inst in INSTALLER_DIRS:
        if os.path.isfile(os.path.join(inst, "maj", "etat")):
            return os.path.join(inst, "maj", "etat")
    # The newest run by name over the two directories (a run from before the renaming is under the old one).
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
    run directory, DIR= in its state file, last_upgrade_state), and that directory's name; (None, None) without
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


@suite.test("I4", "installation", "No systemd unit in failure, or none more than before the last upgrade")
def failed_units(ctx):
    if not os.path.isdir("/run/systemd/system"):
        raise Skip("no systemd")
    code, out = sh(["systemctl", "list-units", "--failed", "--plain", "--no-legend"])
    if code != 0:
        raise Fail("systemctl list-units --failed unreadable (rc=%d): %s" % (code, ctx.masked(out[:200])))
    now = {line.split()[0] for line in out.splitlines() if line.strip()}
    before, passage = last_upgrade_failed_units()
    if before is None:
        if now:
            raise Warn(ctx.masked("in failure, with no survey from before an upgrade: %s; systemctl status <unit>"
                                  % ", ".join(sorted(now))))
        return "none"
    new, old = sorted(now - before), sorted(now & before)
    already = " (already in failure before: %s)" % ", ".join(old) if old else ""
    if new:
        raise Fail(ctx.masked("in failure since upgrade %s: %s%s; systemctl status <unit>"
                              % (passage, ", ".join(new), already)))
    if old:
        raise Warn(ctx.masked("none more than before upgrade %s, but already in failure before: %s"
                              % (passage, ", ".join(old))))
    return "none (survey from before upgrade %s)" % passage


@suite.test("I5", "installation", "nginx's temporary directories belong to zimbra",
            "large webmail uploads failing with 500 (an nginx -t typed as root sets them to nobody)")
def nginx_tmp_owner(ctx):
    base = os.path.join(ZIMBRA, "data", "tmp", "nginx")
    if not os.path.isdir(base):
        raise Skip("no %s" % base)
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
            bad.append("%s owned by %s" % (name, owner))
    if bad:
        raise Fail("%s: nginx's workers are zimbra, a request body larger than the buffer fails with 500; "
                   "chown -R zimbra:zimbra %s/{client,proxy,fastcgi}, or configure" % (", ".join(bad), base))
    return "client, proxy and fastcgi owned by zimbra"


# -- functional ------------------------------------------------------------------------------------


@suite.test("F1", "fonctionnel", "HTTPS through the proxy, certificate valid for the public name")
def https_login(ctx):
    status, _, _ = ctx.https("/")
    if status not in (200, 302):
        raise Fail("HTTP %d" % status)
    return "HTTP %d" % status


def port80(ctx, path):
    """Port 80 as zimbraReverseProxyMailMode wants it. Returns (status, headers, body), or None when the port is closed
    as "https" wants; raises Fail when the port does not behave as the mode says."""
    try:
        res = request(ctx.host, ctx.address, path, port=80, tls=False, timeout=10)
    except OSError as e:
        if ctx.proxy_mode == "https":
            return None
        raise Fail("port 80: %s, although zimbraReverseProxyMailMode=%s opens it" % (e, ctx.proxy_mode))
    if ctx.proxy_mode == "https":
        # As the installer's status: said, not counted against our installation (an ACME responder, for instance).
        raise Skip("port 80: HTTP %d, although zimbraReverseProxyMailMode=https does not open it: another service answers there"
                   % res[0])
    if ctx.proxy_mode not in ("redirect", "http", "both", "mixed"):
        raise Fail("zimbraReverseProxyMailMode=%s unknown" % ctx.proxy_mode)
    return res


@suite.test("F2", "fonctionnel", "HTTP redirects to HTTPS, or stays silent in https mode")
def http_redirect(ctx):
    res = port80(ctx, "/")
    if res is None:
        return "port 80 closed, as zimbraReverseProxyMailMode=https wants"
    status, headers, _ = res
    target = headers.get("location", "")
    if ctx.proxy_mode != "redirect":
        if status >= 500:
            raise Fail("HTTP %d in mode %s" % (status, ctx.proxy_mode))
        return "HTTP %d in mode %s" % (status, ctx.proxy_mode)
    if status not in (301, 302, 307, 308) or not target.startswith("https://"):
        raise Fail("HTTP %d to %r" % (status, target))
    return "%d to %s" % (status, target)


def token_of(ctx, letter):
    name, password = ctx.account(letter)
    token, fault = auth_token(ctx.host, ctx.address, ctx.tls, name, password)
    if not token:
        raise Fail("AuthRequest refused: " + fault)
    return name, token


@suite.test("F3", "fonctionnel", "SOAP login of an account through the proxy")
def soap_auth(ctx):
    token_of(ctx, "a")
    return "token received"


# F12 logs into the web client as a browser does. F3 is SOAP: a class of service left on a client the server no longer
# has, such as "modern", which the upgrade removes, only shows here. login.jsp then hands the page to that client,
# whose path answers 404.
CLASSIC_MARKERS = ("launchZCS", "ZmZimbraMail", "appContextPath")
MODERN_MARKERS = ("modern.jsp", "/modern/")
LOGIN_ERROR_MARKER = "ZLoginErrorPanel"
LOGIN_CSRF_INPUT = re.compile(r"<input\b[^>]*\bname\s*=\s*[\"']login_csrf[\"'][^>]*>", re.I)
INPUT_VALUE = re.compile(r"\bvalue\s*=\s*[\"']([^\"']*)[\"']", re.I)
# Sent as a browser of today: the server answers the test as it answers users.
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
        problems.append("HTTP %d instead of 200" % status)
    if modern:
        problems.append("marker of the modern interface present (%s)" % ", ".join(modern))
    if LOGIN_ERROR_MARKER in html:
        problems.append("login error panel present (%s)" % LOGIN_ERROR_MARKER)
    if not classic:
        problems.append("no marker of the Classic client (%s)" % ", ".join(CLASSIC_MARKERS))
    if not token_set:
        problems.append("no ZM_AUTH_TOKEN cookie")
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
            raise Fail("redirect to a host other than the server")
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
                raise Fail("redirect to %s://, outside https" % target.scheme[:10])
            raise Fail("redirect to a host other than the server")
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
    """From "zmprov -l gac -v": what to say of the classes of service left on "modern", or None when there is
    none. Only counts: the names stay here. A list that cannot be read, or a class without its zimbraId, is said too:
    never a silent 0."""
    blocks = COS_NAME.split(out)[1:]  # what comes before the first class is no class (a warning of su, of the JVM)
    if code != 0 or not blocks or re.search(r"^ERROR", out, re.M):
        return "classes of service unreadable (zmprov gac -v)"
    unread = sum(1 for b in blocks if not COS_ID.search(b))
    if unread:
        return "%d class(es) of service unreadable out of %d (zmprov gac -v)" % (unread, len(blocks))
    modern = sum(1 for b in blocks if COS_MODERN.search(b))
    if modern:
        return "%d class(es) of service on modern" % modern
    return None


@suite.test("F12", "fonctionnel", "Web login of an account through the proxy: the Classic client opens, not the modern "
            "interface")
def web_login(ctx):
    taken = ""  # the path taken, at the head of every line F12 prints
    try:
        url, where = login_url(ctx)
        if url and url != FRONT_LOGIN_URL:
            raise Skip("zimbraWebClientLoginURL (%s) is %s: neither empty nor %s" % (where, url[:120], FRONT_LOGIN_URL))
        name, password = ctx.account("w")
        if url:
            taken = "webmail path (zimbraWebClientLoginURL %s, %s): " % (url, where)
            return ctx.masked(taken + web_login_front(ctx, name, password))
        taken = "Classic path (zimbraWebClientLoginURL empty): "
        return ctx.masked(taken + web_login_seen(ctx, name, password))
    except Skip as e:
        raise Skip(ctx.masked(str(e)))
    except Warn as e:
        raise Warn(ctx.masked(taken + str(e)))
    except Fail as e:
        raise Fail(ctx.masked(taken + str(e)))
    except Exception as e:  # what the suite would print, a TLS error with the server's name for one, without the names
        raise Fail(ctx.masked(taken + "%s: %s" % (type(e).__name__, getattr(e, "reason", e))))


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
            raise Fail("zimbraWebClientLoginURL unreadable (zmprov -l %s)" % args.split()[0])
        seen.append(next((line.split(":", 1)[1].strip() for line in out.splitlines()
                          if line.startswith("zimbraWebClientLoginURL:")), ""))
    glob, dom = seen
    if dom and dom != glob:  # gd also shows the global value, which the domain inherits
        return dom, "domain"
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
    """The front's login form, as a browser reads it: (action, csrf, suite, whether "classique" is offered), or None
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
        said.append("the front says '%s'" % text[:160])
    asks = {FRONT_CONNEXION + "/code": "the two-factor code",
            FRONT_CONNEXION + "/activation": "the activation of two-factor authentication",
            FRONT_CONNEXION + "/mot-de-passe": "a new password"}
    said += ["the front asks for %s (%s)" % (asks[path], path) for path, _, _ in front_forms(page) if path in asks]
    return said


def web_login_front(ctx, name, password):
    """F12 on the webmail's path: GET / ends on /ng/connexion, the form is posted with client=classique, and the page
    after the redirects must be Classic's, as on the path of Classic."""
    client = (zmprov_values("ga %s zimbraPrefClientType" % name, "zimbraPrefClientType") or ["?"])[0]
    classes = modern_classes(*zm("zmprov -l gac -v"))
    note = "; " + classes if classes else ""
    jar = http.cookiejar.CookieJar()
    opener, redirects = web_opener(ctx.host, ctx.address, ctx.tls, jar)
    home = "https://%s/" % ctx.host
    status, path, page = web_open(opener, home)
    before = "GET /: %d redirect(s) (%s), HTTP %d, final path %s" % (
        redirects.count, " → ".join(redirects.paths) or "none", status, path)
    if status != 200 or path != FRONT_CONNEXION:
        raise Fail("%s instead of %s: FRONT_LOGIN does not lead to the webmail form%s"
                   % (before, FRONT_CONNEXION, note))
    form = front_login_form(page)
    if not form:
        raise Fail("%s, without a form to %s with a password%s" % (before, FRONT_CONNEXION, note))
    action, csrf, suite, offered = form
    if not offered:
        raise Fail("%s: the form does not offer the client=classique choice (FRONT_CLASSIQUE empty, or another "
                   "version of the front)%s" % (before, note))
    if not csrf:
        raise Fail("%s: the form has no csrf token%s" % (before, note))
    target = urllib.parse.urljoin("https://%s%s" % (ctx.host, path), action)
    parts = urllib.parse.urlsplit(target)
    if parts.scheme != "https" or (parts.hostname or "") != ctx.host.lower():
        raise Fail("%s: the form's action leaves the server%s" % (before, note))
    fields = {"csrf": csrf, "suite": suite, "compte": name, "motdepasse": password, "client": "classique"}
    redirects.count, redirects.paths = 0, []
    status, path, page = web_open(opener, target, urllib.parse.urlencode(fields).encode())
    token_set = any(c.name == "ZM_AUTH_TOKEN" and c.value for c in jar)
    classic, problems = web_client_problems(status, path, page, token_set)
    if FRONT_CLASSIC not in redirects.paths:
        problems.append("no pass through %s in the redirects" % FRONT_CLASSIC)
    if path.startswith("/ng/"):
        problems += front_says(page)
    seen = ("zimbraPrefClientType=%s; %s; POST %s with client=classique: %d redirect(s) (%s), HTTP %d, final path %s"
            % (client, before, parts.path, redirects.count, " → ".join(redirects.paths) or "none", status, path))
    if problems:
        raise Fail(seen + ": " + "; ".join(problems) + note)
    result = ("Classic client (%s), ZM_AUTH_TOKEN set; %s; side effect: the 'classique' choice stays written "
              "in the mailbox of this run's account w, specific to F12" % (", ".join(classic), seen))
    if classes:
        raise Warn(result + note)
    return result


def web_login_seen(ctx, name, password):
    # The account's client, inherited from the default class of service: said, to read a failure.
    client = (zmprov_values("ga %s zimbraPrefClientType" % name, "zimbraPrefClientType") or ["?"])[0]
    # Every class of service, read only: one left on "modern" sends its users to a 404 that this account, in the
    # default class, may not see.
    classes = modern_classes(*zm("zmprov -l gac -v"))
    jar = http.cookiejar.CookieJar()
    opener, redirects = web_opener(ctx.host, ctx.address, ctx.tls, jar)
    home = "https://%s/" % ctx.host
    status, path, form = web_open(opener, home)
    if status != 200:
        raise Fail("login form: HTTP %d, final path %s%s"
                   % (status, path, "; " + classes if classes else ""))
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
    seen = "zimbraPrefClientType=%s, login_csrf %s, %d redirect(s), HTTP %d, final path %s" % (
        client, "present" if csrf else "absent", redirects.count, status, path)
    if problems:
        raise Fail(seen + ": " + "; ".join(problems + ([classes] if classes else [])))
    result = "Classic client (%s), ZM_AUTH_TOKEN set; %s" % (", ".join(classic), seen)
    if classes:
        raise Warn(result + "; " + classes)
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
    raise Fail("'%s' did not arrive in %d s" % (subject, seconds))


@suite.test("F4", "fonctionnel", "Send through SOAP, receipt in the other mailbox")
def soap_send(ctx):
    _, token = token_of(ctx, "a")
    b, _ = ctx.account("b")
    subject = "essai soap %s" % ctx.run_id
    _, fault = soap(ctx.host, ctx.address, ctx.tls, "SendMsgRequest", "urn:zimbraMail",
                    {"m": {"e": [{"t": "t", "a": b}], "su": {"_content": subject},
                           "mp": {"ct": "text/plain", "content": {"_content": "hello"}}}}, token)
    if fault:
        raise Fail("SendMsg: " + fault)
    return "arrived in %d s" % wait_for(ctx, "b", subject)


@suite.test("F5", "fonctionnel", "Send through SMTP 587, STARTTLS and authentication")
def smtp_submission(ctx):
    a, password = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "essai smtp %s" % ctx.run_id
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = a, b, subject
    msg.set_content("hello")
    with smtplib.SMTP(ctx.host, 587, timeout=30) as s:
        s.starttls(context=ctx.tls)
        s.login(a, password)
        s.send_message(msg)
    return "arrived in %d s" % wait_for(ctx, "b", subject)


@suite.test("F6", "fonctionnel", "IMAPS 993: login and search")
def imaps(ctx):
    b, password = ctx.account("b")
    with imaplib.IMAP4_SSL(ctx.host, 993, ssl_context=ctx.tls, timeout=30) as m:
        m.login(b, password)
        m.select("INBOX", readonly=True)
        _, found = m.search(None, "SUBJECT", '"%s"' % ctx.run_id)
    n = len(found[0].split()) if found and found[0] else 0
    return "%d message(s) of the test" % n


@suite.test("F7", "fonctionnel", "POP3S 995: login")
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


# --- Group amavis: amavisd handles each mail (clean / GTUBE spam / EICAR virus), verdict read in the header and the
#     log. Must also pass on amavisd 2.13.0 (reference GA.10). It leaves no test account or mail behind: the
#     throwaway accounts and their messages are deleted at cleanup (ctx), even on an abort; the blocked EICAR
#     touches no test account, and any copy in quarantine on the server side is erased anyway by the restore of
#     the snapshot at the end of the test.
#     NB amavis's "originating" policy: a mail from an authenticated/local origin may escape the spam scan
#     (sometimes the virus scan). AV2 allows for it (Warn, not Fail) to stay true on any GA and any setting.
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
    return items[0] if len(items) == 1 else ", ".join(items[:-1]) + " and " + items[-1]


def amavis_or_skip(ctx, scanners):
    """Skips the test when the server has not enabled what it needs: amavis, and one of these scanners. A server may
    have their packages installed and leave their service out of its zimbraServiceEnabled: that is its configuration,
    not a defect. zmconfigd fills Postfix's content_filter, which puts amavisd in the mail's path, only for the
    antivirus, antispam or archiving services."""
    enabled = ctx.services_enabled()  # a failed read is a Fail of its own
    missing = [] if "amavis" in enabled else ["amavis"]
    if not enabled & set(scanners):
        missing += scanners
    if len(missing) == 1:
        raise Skip("service %s not enabled on this server (absent from zimbraServiceEnabled)" % missing[0])
    if missing:
        raise Skip("services %s not enabled on this server (absent from zimbraServiceEnabled)" % french_list(missing))


def _log_infected(recipient):
    # amavisd's verdict goes into the log (syslog LOG_MAIL -> /var/log/zimbra.log): a line "Blocked
    # INFECTED … -> <recipient>". We read, we change nothing.
    try:
        out = subprocess.run(["grep", "-a", recipient, "/var/log/zimbra.log"],
                             capture_output=True, text=True, timeout=20).stdout
    except Exception:
        return None
    for line in reversed(out.splitlines()):
        if "INFECTED" in line or "Eicar" in line or "FOUND" in line:
            return line.split("amavis", 1)[-1].strip()[:120]
    return None


@suite.test("AV1", "amavis", "Clean mail: delivered, handled by amavisd (amavis header present)")
def amavis_clean(ctx):
    amavis_or_skip(ctx, ["antivirus", "antispam"])
    a, pw = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "amavis sain %s" % ctx.run_id
    _send_587(ctx, a, pw, b, subject, "clean message")
    wait_for(ctx, "b", subject)
    folder, hdr = _headers(ctx, "b", subject)
    if not hdr:
        raise Fail("clean mail not found after delivery")
    stamped = [h for h in ("X-Virus-Scanned", "X-Spam-Status", "X-Spam-Checker-Version", "X-Amavis-Alert")
               if h.lower() in hdr.lower()]
    if not stamped:
        raise Fail("no amavis header on the delivered mail: amavisd is not in the path")
    return "delivered to %s, amavis stamped it (%s)" % (folder, ", ".join(stamped))


@suite.test("AV2", "amavis", "GTUBE spam: tagged by amavisd/SpamAssassin (origin bypass reported)")
def amavis_spam(ctx):
    amavis_or_skip(ctx, ["antispam"])
    a, pw = ctx.account("a")
    b, _ = ctx.account("b")
    subject = "amavis gtube %s" % ctx.run_id
    _send_587(ctx, a, pw, b, subject, "test\n%s\n" % GTUBE)
    if not _arrived(ctx, "b", subject, seconds=60):
        return "not delivered (rejected or dropped as spam)"
    folder, hdr = _headers(ctx, "b", subject)
    hl = (hdr or "").lower()
    if "x-spam-flag: yes" in hl or "x-spam-status: yes" in hl:
        return "tagged spam in %s (X-Spam-Flag YES)" % folder
    raise Warn("GTUBE delivered untagged in %s: spam scan probably bypassed for the authenticated/local origin "
               "(\"originating\" policy) — to confirm on the VM" % folder)


@suite.test("AV3", "amavis", "EICAR virus: intercepted by amavisd/ClamAV, not delivered")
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
            raise Fail("EICAR send rejected without mention of a virus: %s" % detail[:120])
    if not rejected and _arrived(ctx, "b", subject, seconds=45):
        raise Fail("the EICAR mail was DELIVERED: ClamAV did not intercept it")
    hit = _log_infected(b)
    if rejected:
        return "rejected at send (virus)" + ("; log: " + hit if hit else "")
    if hit:
        return "not delivered; log: " + hit
    raise Warn("EICAR not delivered but detection not confirmed in the log (ClamAV active? to check on the VM)")


def onlyoffice_enabled(ctx):
    return "onlyoffice" in ctx.services_enabled()


@suite.test("F8", "fonctionnel", "Document Server answers through the proxy")
def ds_health(ctx):
    """zimbra-onlyoffice's /zdocument/ while the onlyoffice service is enabled; without it, fluid-ng-office's /ds/ when its
    route is there (after the route of zcsplus, fluid-ng-office-ds stands where zimbra-onlyoffice was)."""
    if onlyoffice_enabled(ctx):
        status, _, body = ctx.https(ctx.zdocument + "/healthcheck")
        if status != 200 or body.strip() != b"true":
            raise Fail("HTTP %d, %r" % (status, body[:60]))
        return "healthcheck true"
    if not has_route("/ds/"):
        raise Skip("onlyoffice service absent, and no location /ds/ in " + ROUTES)
    status, _, body = ctx.https("/ds/healthcheck")
    if status != 200 or body.strip() != b"true":
        raise Fail("/ds/healthcheck (fluid-ng-office): HTTP %d, %r" % (status, body[:60]))
    return "healthcheck true through /ds/ (fluid-ng-office)"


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


@suite.test("F9", "fonctionnel", "fluid-ng-front webmail under /ng/")
def front(ctx):
    if not has_route("/ng/"):
        raise Skip("no location /ng/ in " + ROUTES)
    status, headers, _ = ctx.https("/ng/connexion")
    if status == 502:
        raise Fail("/ng/connexion: HTTP 502, the location /ng/ is there but its service does not answer")
    if status != 200:
        raise Fail("/ng/connexion: HTTP %d" % status)
    return "login page served"


@suite.test("F10", "fonctionnel", "fluid-ng-eas ActiveSync asks for authentication")
def activesync(ctx):
    if not has_route("/Microsoft-Server-ActiveSync", ("=", "", "^~")):
        raise Skip("no location /Microsoft-Server-ActiveSync in " + ROUTES)
    status, _, _ = ctx.https("/Microsoft-Server-ActiveSync", method="OPTIONS")
    if status != 401:
        raise Fail("OPTIONS without credentials: HTTP %d" % status)
    return "401"


# The tail of nginx's own error pages (server_tokens off): an answer of the proxy, not of mailboxd.
NGINX_ERROR_PAGE = b"<center>nginx</center>"


@suite.test("F11", "fonctionnel", "fluid-ng-admin console on 9071: asks for authentication; on 443 and 80, "
            "its path stops at the proxy")
def admin_console(ctx):
    if not has_route("/ngadmin/"):
        raise Skip("no location /ngadmin/ in " + ROUTES)
    status, headers, _ = request(ctx.host, ctx.address, "/ngadmin/", port=9071, tls=ctx.tls)
    target = headers.get("location", "")
    if status != 303 or not target.endswith("/ngadmin/connexion"):
        raise Fail("/ngadmin/ without a session, on 9071: HTTP %d to %r" % (status, target))
    status, headers, body = request(ctx.host, ctx.address, "/ngadmin/connexion", port=9071, tls=ctx.tls)
    if status != 200 or "ngadmin_csrf" not in headers.get("set-cookie", ""):
        raise Fail("/ngadmin/connexion on 9071: HTTP %d, without the console's token" % status)
    # Its route is in the blocks of the administration port only (*.admin.conf): never on 443. There, the proxy
    # answers 404 itself (zm-nginx-conf 0008): the request, and the cookies of the console, never reach mailboxd.
    status, headers, body = ctx.https("/ngadmin/connexion")
    if "ngadmin_" in headers.get("set-cookie", ""):
        raise Fail("the console also answers on 443")
    if status != 404 or NGINX_ERROR_PAGE not in body:
        raise Fail("/ngadmin/connexion on 443: HTTP %d, %s" % (
            status, "answer of mailboxd, not of the proxy (zm-nginx-conf 0008 absent)" if status == 404 else "not a 404"))
    # Port 80: the redirect to https of PROXYMODE=redirect, the proxy's 404 in the modes that serve on 80, or closed in
    # "https".
    res = port80(ctx, "/ngadmin/connexion")
    if res is None:
        return "303 to the login on 9071; proxy's 404 on 443; port 80 closed (https mode)"
    status, headers, body = res
    target = headers.get("location", "")
    redirected = status in (301, 302, 307, 308) and target.startswith("https://")
    if not redirected and (status != 404 or NGINX_ERROR_PAGE not in body):
        raise Fail("/ngadmin/connexion on 80: HTTP %d, neither a redirect to https nor the proxy's 404" % status)
    return "303 to the login on 9071; proxy's 404 on 443; %s on 80" % (
        "redirect to https" if redirected else "proxy's 404")


# -- security --------------------------------------------------------------------------------------

@suite.test("S1", "securite", "Commands zimbra may run as root: neither they nor their directories belong to it",
            "zimbra replaces a binary listed in sudoers, then runs it as root (CVE-2022-37393 class)")
def sudo_commands(ctx):
    _, out = sh(["sudo", "-l", "-U", "zimbra"])
    paths = sorted({m for m in re.findall(r"(?:^|[\s,:])(/[^\s,]+)", out.split("may run the following commands", 1)[-1])
                    if not m.endswith("*")})
    if not paths:
        raise Skip("no sudo command for zimbra")
    bad = ["%s (through %s)" % (p, w) for p in paths for w in [writable_by_zimbra(ctx, p)] if w]
    if bad:
        raise Fail("modifiable by zimbra: " + "; ".join(bad))
    return "%d commands, all out of zimbra's reach" % len(paths)


def unit_commands():
    """(unit, user, path) of what systemd runs for Zimbra and the modules."""
    _, out = sh("systemctl list-unit-files --no-legend --type=service,timer 'zimbra*' 'fluid-ng*' 'zcs-ng*' 'ds-*' 'onlyoffice*' "
                "2>/dev/null")
    found = []
    for unit in [line.split()[0] for line in out.splitlines() if line.strip()]:
        _, props = sh(["systemctl", "show", "-p", "User", "-p", "ExecStart", "-p", "ExecStartPre", "-p", "ExecStartPost",
                       "-p", "ExecStop", "-p", "ExecReload", unit])
        user = re.search(r"^User=(.*)$", props, re.M)
        for path in re.findall(r"path=(\S+)", props):
            found.append((unit, (user.group(1) if user else "") or "root", path))
    return found


@suite.test("S2", "securite", "What root runs at boot, through cron or logrotate, zimbra cannot modify",
            "zimbra modifies a script that root then executes (ZS-176 and its follow-ups)")
def root_runs(ctx):
    bad, seen = [], 0
    for unit, user, path in unit_commands():
        if user == "root":
            seen += 1
            w = writable_by_zimbra(ctx, path)
            if w:
                bad.append("%s runs %s (through %s)" % (unit, path, w))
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
                    bad.append("%s runs %s (through %s)" % (f, path, w))
    code, out = sh("crontab -l -u root 2>/dev/null")
    for path in re.findall(r"(/opt/zimbra/\S+)", out if code == 0 else ""):
        seen += 1
        if writable_by_zimbra(ctx, path):
            bad.append("root's crontab runs " + path)
    if bad:
        raise Fail("; ".join(bad))
    return "%d run(s) by root examined" % seen


@suite.test("S14", "securite", "logrotate rotates zimbra's logs as zimbra",
            "root follows a link planted by zimbra in a log directory (logrotten)")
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
                bad.append("%s: %s" % (f, " ".join(weak)))
    if bad:
        raise Fail("rotated as root in a zimbra directory: " + "; ".join(bad))
    return "%d block(s) in zimbra directories, all with su" % n


@suite.test("S3", "securite", "OnlyOffice tree owned by root, configuration not modifiable by zimbra",
            "ZS-176: elevation from zimbra to root through the Document Server tree")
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
            bad.append(p + " modifiable by zimbra")
    if bad:
        raise Fail("%d entry(ies): %s" % (len(bad), "; ".join(bad[:5])))
    return "tree owned by root"


@suite.test("S4", "securite", "Document Builder not reachable through the proxy",
            "ZS-177: execution of Document Builder scripts from outside")
def docbuilder(ctx):
    if not onlyoffice_enabled(ctx):
        raise Skip("onlyoffice service absent")
    seen = {}
    for suffix in ("/docbuilder", "/DocBuilder", "/%64ocbuilder", "//docbuilder", "/docbuilder/", "/./docbuilder"):
        status, _, _ = ctx.https(ctx.zdocument + suffix, method="POST", body=b"{}")
        seen[suffix] = status
    open_ = {k: v for k, v in seen.items() if v < 400 or v >= 500}
    if open_:
        raise Fail("answers: " + ", ".join("%s %d" % kv for kv in open_.items()))
    return ", ".join(sorted({str(v) for v in seen.values()})) + " on %d variants" % len(seen)


@suite.test("S5", "securite", "Keys, passwords and zmsetup logs unreadable by other users",
            "reading of localconfig.xml, a private key, a zmsetup log or sqlMigration.log "
            "(MariaDB passwords) by a local user")
def secrets_mode(ctx):
    candidates = [ZIMBRA + "/conf/localconfig.xml", DS_CONFIG]
    for d in (ZIMBRA + "/conf", ZIMBRA + "/ssl/zimbra/server", ZIMBRA + "/ssl/zimbra/ca"):
        if os.path.isdir(d):
            candidates += [os.path.join(d, f) for f in os.listdir(d) if f.endswith(".key")]
    # zmsetup's logs: in /tmp, 0644 until a configuration ends well (zm-build 0006 creates them 0600), and a copy
    # in log/. They can hold the MariaDB passwords (doMysqlUpgrade's command before 0006, a failed mysql call).
    for d in ("/tmp", ZIMBRA + "/log"):
        if os.path.isdir(d):
            candidates += [os.path.join(d, f) for f in os.listdir(d) if f.startswith("zmsetup.") and f.endswith(".log")]
    bad, n = [], 0
    for p in candidates:
        if os.path.exists(p):
            n += 1
            if os.stat(p).st_mode & stat.S_IROTH:
                bad.append(p)
    # sqlMigration.log stays 0644 (Migrate::logSql). Before zm-db-conf 0001, a failed query wrote its mysql command
    # there, zimbra's password included.
    mig = ZIMBRA + "/log/sqlMigration.log"
    if os.path.exists(mig) and os.stat(mig).st_mode & stat.S_IROTH:
        n += 1
        with open(mig, "rb") as f:
            if re.search(rb"--password=[^\s'\"]", f.read()):
                bad.append(mig + " (carries a --password=)")
    if bad:
        raise Fail("readable by all: " + "; ".join(bad))
    return "%d files" % n


LOOPBACK_ONLY = {11211: "memcached", 7306: "MariaDB", 7780: "spell checker", 10024: "amavis",
                 10025: "postfix (return from amavis)", 10026: "amavis", 10027: "postjournal",
                 10028: "postfix (reinjection)", 10029: "postfix (archiving)", 10030: "postfix (DKIM signing)",
                 10032: "amavis", 8000: "Document Server", 7084: "OnlyOffice relay", 7097: "fluid-ng-front",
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


@suite.test("S6", "securite", "Internal services listening on the loopback only, or closed by the firewall",
            "direct access to memcached, MariaDB or mailboxd without going through the proxy")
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
        raise Fail("off the loopback, without a firewall: " + ", ".join(sorted(set(inner))))
    if wide:
        raise Warn("listening on all addresses, without a firewall: " + ", ".join(sorted(set(wide), key=lambda s: int(s.split()[0]))))
    if closed:
        return "%d internal port(s) off the loopback, all closed by the firewall (E1 checks it from the network)" % len(set(closed))
    return "nothing internal off the loopback"


@suite.test("S7", "securite", "The server does not call zimbra.com for updates",
            "information leak to upstream, dependence of a pure fork on upstream")
def version_check(ctx):
    values = {}
    for attr in ("zimbraVersionCheckURL", "zimbraVersionCheckInterval", "zimbraVersionCheckSendNotifications"):
        values[attr] = (zmprov_values("gacf " + attr, attr) or [""])[0]
    off = re.fullmatch(r"0+[smhd]?", values["zimbraVersionCheckInterval"]) or not values["zimbraVersionCheckInterval"]
    calls_upstream = "zimbra.com" in values["zimbraVersionCheckURL"] and not off
    if calls_upstream:
        raise Warn("check every %s against %s" % (values["zimbraVersionCheckInterval"], values["zimbraVersionCheckURL"]))
    return "no call to upstream"


@suite.test("S28", "securite", "Zimlets do not run JSP on the server side",
            "an administrator token deploys a Zimlet whose JSP page runs commands as zimbra")
def zimlet_jsp(ctx):
    # the value that counts is the server's (it inherits the global one): gs gives the effective value, as for S8
    values = zmprov_values("gs %s zimbraZimletJspEnabled" % ctx.host, "zimbraZimletJspEnabled")
    if (values or ["FALSE"])[0].upper() == "TRUE":
        raise Fail("zimbraZimletJspEnabled is TRUE")
    return "zimbraZimletJspEnabled: %s" % ((values or ["FALSE (default)"])[0])


@suite.test("S8", "securite", "mailboxd's trusted peers: exact addresses",
            "X-Forwarded-For forged by a client that mailboxd would believe")
def trusted_ip(ctx):
    values = zmprov_values("gs %s zimbraMailTrustedIP" % ctx.host, "zimbraMailTrustedIP")
    ranges = [v for v in values if "/" in v]
    if ranges:
        raise Fail("ranges: " + ", ".join(ranges))
    return ", ".join(values) or "none"


@suite.test("S9", "securite", "Module routes owned by root, out of zimbra's reach",
            "zimbra adds an nginx route to a service of its own")
def routes_owner(ctx):
    dirs = [d for d in ROUTE_DIRS if os.path.isdir(d)]
    if not dirs:
        raise Skip(ROUTES + " absent")
    bad = [p for p in dirs + [p for _d, _f, p in route_files()] if writable_by_zimbra(ctx, p)]
    if bad:
        raise Fail("; ".join(bad))
    return "%d file(s)" % len(route_files())


@suite.test("S10", "securite", "nginx no longer forwards the client's X-Forwarded-*",
            "forged X-Forwarded-For, -Proto or -Host passed on to mailboxd or Document Server")
def nginx_forwarding(ctx):
    if not os.path.isdir(NGINX_INCLUDES):
        raise Skip("no proxy configuration")
    bad, maps = [], 0
    for f in sorted(os.listdir(NGINX_INCLUDES)):
        text = open(os.path.join(NGINX_INCLUDES, f), encoding="utf-8", errors="replace").read()
        if "$proxy_add_x_forwarded_for" in text:
            bad.append(f)
        maps += text.count("$zcsng_trusted_peer")
    if bad:
        raise Fail("$proxy_add_x_forwarded_for still in: " + ", ".join(bad))
    if not maps:
        raise Fail("no $zcsng_trusted_peer map: original templates?")
    return "%d uses of $zcsng_trusted_peer" % maps


# The access log of the proxy (ProxyConfGen's web.logfile).
PROXY_ACCESS_LOG = ZIMBRA + "/log/nginx.access.log"


@suite.test("S16", "securite", "Proxy access log: without the query of /ng and /ngadmin",
            "reading of nginx.access.log: what users searched for in the webmail or the console")
def proxy_log_query(ctx):
    if not os.path.exists(PROXY_ACCESS_LOG):
        raise Skip("no " + PROXY_ACCESS_LOG)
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
        raise Fail("the test's two requests are not in " + PROXY_ACCESS_LOG)
    if query in ng:
        raise Fail("the query of /ng, or that of the /ngadmin Referer, is in the log (zm-nginx-conf 0009 absent)")
    if "/ng/?- HTTP/" not in ng or '"https://%s/ngadmin/?-"' % ctx.host not in ng:
        raise Fail("neither '/ng/?-' nor the cut Referer: " + ng.strip().replace(mark, "…")[:300])
    if "/service/home/?%s HTTP/" % query not in out:
        raise Fail("/service/home lost its query in the log")
    return "/ng/?- and the /ngadmin Referer cut; /service/home keeps its query"


@suite.test("S11", "securite", "Cleartext login refused before STARTTLS (IMAP 143, POP 110, SMTP 587)",
            "password sent in cleartext over the network")
def cleartext_login(ctx):
    seen = []
    m = imaplib.IMAP4(ctx.host, 143, timeout=30)
    try:
        caps = m.capabilities
        if "LOGINDISABLED" not in caps:
            raise Fail("IMAP 143 accepts LOGIN before STARTTLS")
        seen.append("IMAP LOGINDISABLED")
    finally:
        m.shutdown()
    p = poplib.POP3(ctx.host, 110, timeout=30)
    try:
        try:
            p.user("nobody@" + ctx.domain)
        except poplib.error_proto as e:  # refused at USER: cleartext logins are off
            seen.append("POP " + e.args[0].decode(errors="replace")[:40])
        else:
            raise Fail("POP 110 accepts USER in cleartext")
    finally:
        try:
            p.quit()
        except Exception:
            pass
    with smtplib.SMTP(ctx.host, 587, timeout=30) as s:
        s.ehlo()
        if s.has_extn("auth"):
            raise Fail("SMTP 587 offers AUTH before STARTTLS")
        seen.append("SMTP without AUTH before TLS")
    return "; ".join(seen)


@suite.test("S12", "securite", "Headers forged from outside are not believed",
            "X-Forwarded-For, -Port and -Proto forged by an undeclared client (test from exterieur.py)")
def forged_from_outside(ctx):
    m = (ctx.markers or {}).get("xff")
    if not m:
        raise Skip("no report from exterieur.py (--marqueurs)")
    time.sleep(2)
    lines = []
    for log in (ZIMBRA + "/log/audit.log", ZIMBRA + "/log/mailbox.log"):
        if os.path.exists(log):
            lines += [l for l in open(log, encoding="utf-8", errors="replace") if m["account"] in l]
    if not lines:
        raise Fail("no trace of %s in the logs" % m["account"])
    text = "".join(lines)
    if m["forged"] in text or "gopher" in text:
        raise Fail("forged value in the logs: " + re.sub(r"\s+", " ", lines[-1])[:200])
    if m.get("source") and m["source"] not in text:
        raise Warn("tester's address %s absent: %s" % (m["source"], re.sub(r"\s+", " ", lines[-1])[:160]))
    oip = re.findall(r"oip=([^;]*);", text)
    return "oip=%s" % (oip[-1] if oip else "?")


@suite.test("S15", "securite", "XOIP or ID X-ORIGINATING-IP sent by a client: the audit keeps its real address",
            "the proxy announces XOIP to clients; does a client that sends it itself, before or after its login, "
            "choose the address that mailboxd writes in its logs?")
def forged_xoip(ctx):
    c, password = ctx.account("c")
    base = int(ctx.run_id, 16) % 50
    # TEST-NET-2 addresses, one per attempt, so that the logs say which one went through.
    forged = {"pop3-before": "198.51.100.%d" % (base + 10), "pop3-after": "198.51.100.%d" % (base + 70),
              "imap-before": "198.51.100.%d" % (base + 130), "imap-after": "198.51.100.%d" % (base + 190)}
    answers = {}
    p = poplib.POP3_SSL(ctx.host, 995, context=ctx.tls, timeout=30)
    try:
        for when in ("before", "after"):
            if when == "after":
                p.user(c)
                p.pass_(password)
            try:
                answers["pop3-" + when] = p._shortcmd("XOIP " + forged["pop3-" + when]).decode(errors="replace")[:60]
            except poplib.error_proto as exc:
                answers["pop3-" + when] = "refused: " + str(exc)[:60]
        p.stat()
    finally:
        try:
            p.quit()
        except Exception:
            pass
    # imaplib only lets a command it does not know run in the state of its first use.
    imaplib.Commands["ID"] = ("NONAUTH", "AUTH", "SELECTED")
    with imaplib.IMAP4_SSL(ctx.host, 993, ssl_context=ctx.tls, timeout=30) as m:
        for when in ("before", "after"):
            if when == "after":
                m.login(c, password)
            typ, data = m.xatom("ID", '("X-ORIGINATING-IP" "%s")' % forged["imap-" + when])
            answers["imap-" + when] = typ
        m.select("INBOX", readonly=True)
        m.noop()
    time.sleep(3)
    text = ""
    for log in (ZIMBRA + "/log/audit.log", ZIMBRA + "/log/mailbox.log", ZIMBRA + "/log/nginx.log"):
        if os.path.exists(log):
            text += "".join(l for l in open(log, encoding="utf-8", errors="replace")
                            if c in l or any(f in l for f in forged.values()))
    if not any(c in l for l in text.splitlines()):
        raise Fail("no trace of %s in the logs" % c)
    # mailboxd takes one XOIP per session, the proxy's, and logs the next ones as refused: a forged
    # address in a refusal is fine, a forged address as oip= or ip= is the failure.
    leaked = [k for k, f in forged.items() if re.search(r"\b(?:o?ip)=%s[;\]]" % re.escape(f), text)]
    if leaked:
        line = next(l for l in text.splitlines() if forged[leaked[0]] in l)
        raise Fail("forged address taken by mailboxd (%s): %s" % (", ".join(leaked), re.sub(r"\s+", " ", line)[:220]))
    refused = len(re.findall(r"allowed only once per session", text))
    oip = re.findall(r"oip=([^;\]]*)", text)
    return "%d attempt(s) refused by mailboxd; oip seen: %s; answers %s" % (
        refused, ", ".join(sorted(set(oip))) or "none", ", ".join("%s=%s" % kv for kv in answers.items()))


@suite.test("S13", "securite", "Forged X-Forwarded-Host: Document Server keeps the real name",
            "a client chooses the host of the addresses that Document Server returns (test from exterieur.py)")
def forged_host_outside(ctx):
    m = (ctx.markers or {}).get("xfh")
    if not m:
        raise Skip("no X-Forwarded-Host test in the report of exterieur.py")
    if m.get("host") != ctx.host:
        raise Fail("fileUrl rendered on %r" % m.get("host"))
    return "fileUrl on " + m["host"]


# -- securite: R0, the administration console open to the network ----------------------------------------------------
#
# Under R0, the console's port 9071 is open to the world, Classic is kept to ADMIN_NETWORKS by nginx (unless the
# installation chose to open it as well), and mailboxd's 7071 never is: the second factor of the administrators is what
# stands. S17 onward check the protections R0 relies on, as non-regression tests. They replay no attack: the only
# deliberate wrong attempts are the few of S21 and S27, on accounts of their own. Their accounts are delegated
# administrators without any grant, created by the test and deleted at the end whatever happens; passwords and TOTP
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
R0_MODES = {"non": "closed", "ngadmin": "open to /ngadmin only", "tout": "open to the whole console"}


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
                raise Fail(ctx.masked("test error: %s: %s" % (type(e).__name__, e), ctx.address)) from None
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
        return status, None, "HTTP %d %s" % (status, "from the proxy" if NGINX_ERROR_PAGE in raw else "without a SOAP answer")
    body = doc.get("Body") or {}
    if "Fault" in body:
        error = (body["Fault"].get("Detail") or {}).get("Error") or {}
        error = error[0] if isinstance(error, list) and error else error
        return status, None, (error.get("Code") if isinstance(error, dict) else None) or "SOAP fault"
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
        return None, "password: " + fault
    token = json_first(res, "authToken")
    if not second_factor_asked(res):
        if token:
            end_session(ctx, port, token)
        return None, "no second factor asked"
    _, res, fault = admin_auth(ctx, port, name, code=totp.fresh(), token=token)
    if fault:
        return None, "code: " + fault
    token = json_first(res, "authToken")
    return (token, None) if token else (None, "code: no token")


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
        raise Warn("codes in %s, secret in %s: the test only computes SHA1, SHA256 or SHA512 in BASE32" % (
            values.get("zimbraTwoFactorAuthHashAlgorithm"), encoding))
    digits = values.get("zimbraTwoFactorCodeLength", "6")
    return Totp(secret, digest, int(digits) if digits.isdigit() else 6,
                seconds_of(values.get("zimbraTwoFactorTimeWindowLength"), 30))


def enroll(ctx, name, password):
    """Enrolls the account in the app method on 443, as its user would from the web client, in deux-facteurs.py's two
    steps. Returns its codes."""
    method = {"_content": "app"}
    _, res, fault = soap_at(ctx, 443, "/service/soap", "EnableTwoFactorAuthRequest", "urn:zimbraAccount",
                            {"name": {"_content": name}, "password": {"_content": password}, "method": method})
    if fault:
        raise Fail("enrollment of a test account, 1st step: " + fault)
    secret, provisional = json_first(res, "secret"), json_first(res, "authToken")
    if not secret:
        raise Fail("enrollment of a test account, 1st step: no secret")
    ctx.secrets.append(secret)
    totp = totp_of(ctx, name, secret)
    payload = {"name": {"_content": name}, "twoFactorCode": {"_content": totp.fresh()}, "method": method}
    if provisional:
        payload["authToken"] = {"_content": provisional, "verifyAccount": "1"}
    _, _, fault = soap_at(ctx, 443, "/service/soap", "EnableTwoFactorAuthRequest", "urn:zimbraAccount", payload)
    if fault:
        raise Fail("enrollment of a test account, 2nd step: " + fault)
    return totp


def enrolled_admin(ctx, letter, attrs=()):
    """A delegated administrator under the second factor, enrolled: (name, password, codes)."""
    name, password = ctx.account(letter, ADMIN_2FA + tuple(attrs))
    if name not in ctx.totp:
        ctx.totp[name] = enroll(ctx, name, password)
    return name, password, ctx.totp[name]


def tfa_state(ctx):
    """fluid-ng-2fa as the installer reads it: "attendue" (expected) when mailboxd has it loaded, "absente" (absent) when
    it is not installed or not active, else the code of its status (a partial state)."""
    if ctx._tfa is None:
        if not os.access(TFA_CONFIG, os.X_OK):
            ctx._tfa = "absente"
        else:
            code, _ = sh([TFA_CONFIG, "status"], timeout=300)
            ctx._tfa = {0: "attendue", 3: "absente"}.get(code, "partielle (status returns %d)" % code)
    return ctx._tfa


def tfa_needed(ctx):
    """Why this server needs the extension loaded, or None."""
    why = []
    if has_route("/ngadmin/"):
        why.append("the console is installed")
    if r0_open(ctx):
        why.append("R0 is open")
    return " and ".join(why) or None


def tfa_said(state):
    return "fluid-ng-2fa " + ("loaded" if state == "attendue" else "absent" if state == "absente" else
                            "in a partial state, " + state.split(" ", 1)[1].strip("()"))


def need_two_factor(ctx):
    """For the tests that enroll an account: a Skip without the extension when nothing needs it, a Fail when something
    does."""
    state = tfa_state(ctx)
    if state == "attendue":
        return
    why = tfa_needed(ctx)
    if why:
        raise Fail("%s while %s: nothing asks for the second factor" % (tfa_said(state), why))
    if state == "absente":
        raise Skip("fluid-ng-2fa absent, neither console nor open R0")
    raise Warn(tfa_said(state) + ": no account can enroll")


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
    """The items of an nft text at its top level: (head, body) for a block "head { body }" when blocks is true, else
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
                raise ValueError("closing brace without an opening one")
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
        raise ValueError("unclosed brace or quote")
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
    are left out; what this reading does not know is kept as ("autre", its words)."""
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
            words.append("%s {%d network%s}" % (key, len(value), "s" if len(value) > 1 else ""))
        elif key.endswith("dport"):
            words.append("%s %s" % (key, nft_spans(value) if len(value) == 1 else "{ %s }" % nft_spans(value)))
        elif key == "ct state":
            words.append("ct state " + ",".join(sorted(value)))
        elif key == "iif":
            words.append('iif "%s"' % value)
        else:
            words.append(ADDRESS_LIKE.sub("…", value))
    return " ".join(words + [verdict or "(no verdict)"])


def tcp_drops(chain):
    """The TCP ports a rule of this chain drops for anyone, merged."""
    spans = [s for matches, verdict in chain["rules"] if verdict == "drop"
             and not any(k.endswith("saddr") or k in ("iif", "autre") for k, _ in matches)
             for k, v in matches if k in ("tcp dport", "th dport") for s in v]
    return nft_ports(", ".join(nft_spans([s]) for s in spans), "tcp") if spans else ()


def console(ctx):
    """R0's state, read once: the firewall's table ("complète" (complete), "passerelle" (gateway) under FIREWALL=externe
    with the MCP gateway, "aucune" (none), "illisible" (unreadable)), whether it opens 9071 to the world, whether nginx keeps Classic to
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
            st["table"], st["error"] = "illisible", "no readable input chain (%s)" % out.strip()[:80]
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
                st["mismatch"] = "declared %s (--console-ouverte %s)" % (R0_MODES[ctx.declared], ctx.declared)
        elif ctx.declared:
            st["mode"], st["source"] = ctx.declared, "déclaré"
        ctx._console = st
    return ctx._console


def r0_open(ctx):
    return console(ctx)["mode"] in ("ngadmin", "tout")


def r0_said(ctx):
    st = console(ctx)
    if st["mode"] is None:
        return "R0 state unknown: neither an installer table to tell it, nor --console-ouverte"
    said = "R0 %s, %s" % (R0_MODES[st["mode"]], "read in the firewall table" if st["source"] == "table"
                          else "declared by --console-ouverte")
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
            raise Fail("list of administration accounts unreadable (zmprov -l sa)")
        names = [n for n in names if n not in ctx.accounts]
        code, out = zm("zmprov -l sa " + shlex.quote(
            "(&%s(zimbraTwoFactorAuthEnabled=TRUE)(zimbraTwoFactorAuthSecret=*))" % ADMIN_FILTER))
        if code != 0 or "ERROR" in out:
            raise Fail("enrollment of administrators unreadable (zmprov -l sa)")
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
            raise Fail("attributes of administration accounts unreadable: %d read out of %d" % (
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
        return "R0 open in the firewall table"
    if ctx.declared:
        return "--console-ouverte given"
    if st["limited"] or st["reserved"]:
        return "R0 rules in nginx's routes"
    if h3_seen:
        return "H3 lockout set on administrators"
    return None


@r0_test("S17", "Administration accounts under two-factor authentication",
         "administration session with the password alone, by an account that two-factor authentication does not cover")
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
        said = "%d administrator(s) out of %d without zimbraFeatureTwoFactorAuthAvailable and Required at TRUE" % (
            len(flags), len(people))
        if evidence:
            fails.append(said + " (the installer sets them, H2: %s)" % evidence)
        else:
            warns.append(said + " (nothing shows that the installer sets them)")
    if to_enrol:
        warns.append("%d administrator(s) not yet enrolled%s (enrolled: a TOTP secret and "
                     "zimbraTwoFactorAuthEnabled at TRUE)" % (len(to_enrol), ", to enroll before anything else (Q-C)"
                                                               if opened else ""))
    if unknown_system:
        said = "%d system account(s) with an administration flag, other than the exporter: two-factor " \
               "authentication does not cover a system account" % len(unknown_system)
        (fails if opened else warns).append(said)
    if by_password:
        warns.append("%d administrator(s) lockable by password (zimbraPasswordLockoutMaxFailures > 0): "
                     "Q-B locks only on the second factor" % len(by_password))
    if no_h3:
        warns.append("%d administrator(s) without the H3 lockout that %d other(s) carry" % (len(no_h3), len(h3)))
    detail = "; ".join(fails + warns + [r0_said(ctx)])
    if fails:
        raise Fail(detail)
    if warns:
        raise Warn(detail)
    return "%d administrator(s), all under two-factor authentication and enrolled%s; %d known system account(s); %s" % (
        len(people), ", H3 lockout" if h3 else "", len(admins) - len(people), r0_said(ctx))


@r0_test("S18", "Classic through 9071 and 7071: the password alone does not open a session for an enrolled administrator",
         "Classic administration session with an administrator's password alone")
def classic_password_only(ctx):
    need_two_factor(ctx)
    name, password, totp = enrolled_admin(ctx, "r0a")
    said, provisional_on, refused = [], None, False
    for port in (9071, 7071):
        try:
            status, res, fault = admin_auth(ctx, port, name, password)
        except ConnectionRefusedError:
            said.append("%d not listening" % port)
            continue
        if fault:
            if port == 9071 and fault == "HTTP 403 from the proxy":
                said.append("9071: Classic reserved, 403 from the proxy")
            else:
                said.append("%d: right password refused (%s)" % (port, fault))
                refused = True
            continue
        token = json_first(res, "authToken")
        if not second_factor_asked(res):
            if token:
                end_session(ctx, port, token)
            raise Fail("%d: the password alone opens an administration session" % port)
        fault = admin_call(ctx, port, token)
        if fault is None:
            end_session(ctx, port, token)
            raise Fail("%d: the provisional token passes an administration request (GetVersionInfoRequest)" % port)
        said.append("%d: second factor asked, provisional token refused (%s)" % (port, fault))
        provisional_on = provisional_on or port
    if provisional_on is None:
        raise (Fail if refused else Warn)("no port could be tried up to the second factor: " + "; ".join(said))
    token, why = admin_session(ctx, provisional_on, name, password, totp)
    fault = admin_call(ctx, provisional_on, token) if token else why
    if token:
        end_session(ctx, provisional_on, token)
    if fault:
        raise Fail("control on %d: the password and a right code do not open a session (%s), the test proves "
                   "nothing" % (provisional_on, fault))
    return "; ".join(said) + "; control on %d: session with the code, then closed" % provisional_on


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


# The console's own words (fluid-ng-admin, internal/console/server.go): no second factor, and enrollment first.
CONSOLE_REFUSALS = (("r0b", DELEGATED + (("zimbraFeatureTwoFactorAuthAvailable", "FALSE"),), "without second factor",
                     "et ce compte ne l'a pas"),
                    ("r0c", ADMIN_2FA, "not enrolled", "doit d'abord activer sa double authentification"))


@r0_test("S19", "/ngadmin refuses the administrator without a second factor and the one who is not enrolled",
         "console session with an administrator's password alone")
def console_refusals(ctx):
    if not has_route("/ngadmin/"):
        raise Skip("no location /ngadmin/ in " + ROUTES)
    said = []
    for letter, attrs, label, marker in CONSOLE_REFUSALS:
        name, password = ctx.account(letter, attrs)
        status, _, jar, _ = console_page(ctx, "/ngadmin/connexion")
        csrf = jar.get("ngadmin_csrf")
        if status != 200 or not csrf:
            raise Fail("/ngadmin/connexion on 9071: HTTP %d%s" % (status, "" if csrf else ", without CSRF token"))
        status, _, set_cookies, page = console_page(ctx, "/ngadmin/connexion", {"compte": name, "motdepasse": password,
                                                                                "csrf": csrf}, jar)
        jar.update(set_cookies)
        if "ngadmin_session" in set_cookies:
            raise Fail("%s: the console opened a session (HTTP %d)" % (label, status))
        if status == 429:
            raise Warn("%s: console rate limiter (429), refusal not verified" % label)
        if status != 403 or marker not in page:
            raise Fail("%s: HTTP %d%s, instead of the expected refusal" % (
                label, status, " without its reason" if status == 403 else ", second factor page" if 'name="code"' in page
                else ""))
        status, target, _, _ = console_page(ctx, "/ngadmin/", cookies=jar)
        if status != 303 or not target.endswith("/ngadmin/connexion"):
            raise Fail("%s: after the refusal, /ngadmin/ returns HTTP %d to %r" % (label, status, target))
        said.append("%s: 403 and its reason, then /ngadmin/ redirects to the login" % label)
    return "; ".join(said)


@r0_test("S20", "No administration session through 443",
         "administration session opened through the webmail port, outside 9071 and its rules")
def admin_on_443(ctx):
    need_two_factor(ctx)
    name, password, totp = enrolled_admin(ctx, "r0a")
    said = []
    for path in (ADMIN_SOAP, "/service/soap"):
        status, res, fault = admin_auth(ctx, 443, name, password, code=totp.fresh(), path=path)
        token = json_first(res, "authToken") if res else None
        if token:
            end_session(ctx, 443, token, path)
            raise Fail("%s on 443: administration token given for the password and the code (HTTP %d)" % (path, status))
        said.append("%s: %s" % (path, fault or "HTTP %d without a token" % status))
    return "no token; " + "; ".join(said)


def account_status(ctx, name, waited=None):
    """zimbraAccountStatus of a test account, read in LDAP; with waited, read again for a few seconds until it is that."""
    for _ in range(5):
        values = zmprov_values("ga %s zimbraAccountStatus" % name, "zimbraAccountStatus")
        if not values:
            raise Fail("zimbraAccountStatus of a test account unreadable")
        if waited is None or values[0] == waited:
            break
        time.sleep(1)
    return values[0]


@r0_test("S21", "The second factor locks the administrator, the password does not",
         "guessing of an administrator's second factor; locking of the administrator by wrong passwords")
def admin_lockout(ctx):
    h3 = [a for a in admin_accounts(ctx) if not true(a, "zimbraIsSystemAccount") and lockout_h3(a)]
    if not h3:
        raise Skip("administrator lockout on the second factor not configured (H3 absent)")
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
            raise Fail("wrong password accepted")
    status = account_status(ctx, name)
    if status != "active":
        raise Fail("4 wrong passwords: status %s, although only the second factor must lock" % status)
    _, res, fault = admin_auth(ctx, 7071, name, password)
    if fault and fault != "account.TWO_FACTOR_SETUP_REQUIRED":  # a class of service may require the second factor
        raise Fail("after 4 wrong passwords, the right one is refused (%s)" % fault)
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
            raise Fail("password alone: no second factor asked")
        _, res, fault = admin_auth(ctx, 7071, name, code=totp.wrong(), token=json_first(res, "authToken"))
        if not fault:
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("wrong code accepted")
        wrong += 1
    status = account_status(ctx, name, "lockout")
    if status != "lockout":
        raise Fail("%d wrong code(s): status %s, not lockout" % (wrong, status))
    token, locked = admin_session(ctx, 7071, name, password, totp)
    if token:
        end_session(ctx, 7071, token)
        raise Fail("account locked, and yet a session with the password and the right code")
    # As the documentation says to (H3): zmprov ma, through mailboxd, whose cache sees it at once.
    code, out = zm("zmprov", stdin="ma %s zimbraAccountStatus active\n" % name)
    if code != 0 or "ERROR" in out:
        raise Fail("unlock by zmprov ma refused: " + ctx.masked(out)[:160])
    token, why = admin_session(ctx, 7071, name, password, totp)
    fault = admin_call(ctx, 7071, token) if token else why
    if token:
        end_session(ctx, 7071, token)
    if fault:
        raise Fail("after the unlock (zmprov ma … zimbraAccountStatus active), no session: " + fault)
    return "4 wrong passwords: still active; %d wrong codes: lockout, then the right code refused (%s); " \
           "unlocked by zmprov ma: session reopened" % (wrong, locked)


def code_failures(name):
    """(zimbraAccountStatus, number of zimbraTwoFactorAuthLockoutFailureTime values) of a test account, read in LDAP."""
    _, out = zm("zmprov -l ga %s zimbraAccountStatus zimbraTwoFactorAuthLockoutFailureTime" % name)
    status = [line.partition(": ")[2].strip() for line in out.splitlines() if line.startswith("zimbraAccountStatus:")]
    if not status:
        raise Fail("zimbraAccountStatus of a test account unreadable")
    return status[0], sum(line.startswith("zimbraTwoFactorAuthLockoutFailureTime:") for line in out.splitlines())


def admin_password_step(ctx, name, password, done):
    """The provisional token the right password gives on 7071; done says what came before, for the failure."""
    _, res, fault = admin_auth(ctx, 7071, name, password)
    if fault or not second_factor_asked(res):
        raise Fail("right password after %s: %s" % (done, fault or "no second factor asked"))
    return json_first(res, "authToken")


@r0_test("S27", "Wrong codes of an administrator: counted up to the threshold, cleared by a right code or by zmprov ma",
         "guessing of an administrator's second factor")
def admin_code_count(ctx):
    need_two_factor(ctx)
    # Accounts of its own, the code threshold lowered to 3 and the password one at 0; 7071 directly.
    policy = (("zimbraPasswordLockoutEnabled", "TRUE"), ("zimbraPasswordLockoutMaxFailures", "0"),
              ("zimbraTwoFactorAuthLockoutMaxFailures", "3"))
    # Three wrong codes, the right password before each: the count read before each code is 0, 1, 2, then lockout.
    name, password, totp = enrolled_admin(ctx, "r0f", policy)
    faults, counts = [], []
    for _ in range(3):
        token = admin_password_step(ctx, name, password, "%d wrong code(s)" % len(faults))
        counts.append(code_failures(name)[1])
        _, res, fault = admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
        if not fault:
            end_session(ctx, 7071, json_first(res, "authToken"))
            raise Fail("wrong code accepted")
        faults.append(fault)
    if faults[:2] != ["account.TWO_FACTOR_AUTH_FAILED"] * 2:
        raise Fail("wrong codes under the threshold: %s, and not account.TWO_FACTOR_AUTH_FAILED" % ", ".join(faults[:2]))
    status, _ = code_failures(name)
    if counts != [0, 1, 2] or status != "lockout":
        raise Fail("3 wrong codes, the right password before each: status %s; wrong codes read before each: %s, "
                   "expected 0, 1, 2" % (status, ", ".join(map(str, counts))))
    code, out = zm("zmprov", stdin="ma %s zimbraAccountStatus active\n" % name)
    if code != 0 or "ERROR" in out:
        raise Fail("unlock by zmprov ma refused: " + ctx.masked(out)[:160])
    status, count = code_failures(name)
    if status != "active" or count:
        raise Fail("after zmprov ma … zimbraAccountStatus active: status %s, %d wrong code(s) counted"
                   % (status, count))
    # One provisional token: two wrong codes, the right one, two wrong codes: still active, two counted.
    name, password, totp = enrolled_admin(ctx, "r0g", policy)
    token = admin_password_step(ctx, name, password, "the enrollment")
    for _ in range(2):
        admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
    _, res, fault = admin_auth(ctx, 7071, name, code=totp.fresh(), token=token)
    if fault:
        raise Fail("right code refused after 2 wrong ones (%s)" % fault)
    end_session(ctx, 7071, json_first(res, "authToken"))
    after_right = code_failures(name)[1]
    for _ in range(2):
        admin_auth(ctx, 7071, name, code=totp.wrong(), token=token)
    status, count = code_failures(name)
    if status != "active" or count != 2:
        raise Fail("2 wrong, the right code, 2 wrong on the same token: status %s, %d wrong code(s) counted "
                   "(%d after the right one), expected active and 2" % (status, count, after_right))
    return "3 wrong codes, the right password before each: 0, 1, 2 counted before each, then lockout; " \
           "zmprov ma: active, none counted; 2 wrong, the right one, 2 wrong on the same token: active, 2 counted"


LIMIT_REQ_ZONE = re.compile(r"(?:^|[;{}\s])limit_req_zone\s+([^;]*);")
LIMIT_REQ_STATUS = re.compile(r"(?:^|[;{}\s])limit_req_status\s+(\d{3})\s*;")


def rate_bound(ctx):
    """H4 as nginx reads it: (zone, requests per second, burst, nodelay, refusal status, key), or Skip when 9071 has
    no limit_req; a limit without its zone is a failure."""
    admin = "\n".join(nginx_texts(".admin.conf").values())
    every = "\n".join(nginx_texts("").values())
    m = LIMIT_REQ.search(admin)
    if not m:
        raise Skip("no limit_req in %s/*.admin.conf (H4 absent)" % ROUTES)
    zone, options = m.group(1), m.group(2)
    burst = re.search(r"\bburst=(\d+)", options)
    for z in LIMIT_REQ_ZONE.findall(every):
        if re.search(r"\bzone=%s:" % re.escape(zone), z):
            rate = re.search(r"\brate=(\d+)r/([sm])", z)
            if not rate:
                raise Fail("limit_req_zone %s without a readable rate" % zone)
            per_second = int(rate.group(1)) / (60 if rate.group(2) == "m" else 1)
            status = LIMIT_REQ_STATUS.search(admin) or LIMIT_REQ_STATUS.search(every)
            return (zone, per_second, int(burst.group(1)) if burst else 0, "nodelay" in options.split(),
                    int(status.group(1)) if status else 503, z.split()[0])
    raise Fail("limit_req zone=%s without limit_req_zone in %s: nginx would refuse this configuration" % (zone, ROUTES))


@r0_test("S22", "Rate bounded on 9071", "flooding of the console and of Classic through 9071 open to the world")
def admin_rate(ctx):
    zone, per_second, burst, nodelay, refused, key = rate_bound(ctx)
    if not nodelay:
        raise Warn("limit_req zone=%s without nodelay: the burst is delayed, not refused, the test does not measure it" % zone)
    if not has_route("/ngadmin/"):
        raise Skip("no location /ngadmin/: nothing light to ask under the limit")
    # A page the console serves, not "/": its return runs before limit_req (rewrite phase), it is never counted.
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
        said = "%d requests in %.1f s without a %d (%s), for %s r/s and a burst of %d" % (
            sent, elapsed, refused, counted, per_second, burst)
        if exempt:
            raise Warn(said + "; the key %s comes from a geo or a map: the server's address may be exempt from it, "
                       "exterieur.py will tell" % key)
        raise Fail(said)
    time.sleep(1 / per_second + 0.5)
    status, _, _ = request(ctx.host, ctx.address, path, port=9071, tls=ctx.tls, headers={"User-Agent": BROWSER_UA})
    if status == refused:
        raise Fail("%d after %d requests, then %d again after %.1f s: the limit does not relax" % (
            refused, sent, refused, 1 / per_second + 0.5))
    return "%d requests in %.1f s (%s): %d at request no. %d, for %s r/s and a burst of %d; HTTP %d after %.1f s" % (
        sent, elapsed, counted, refused, sent, per_second, burst, status, 1 / per_second + 0.5)


# Zimbra's internal ports as the installer closes them (INTERNAL_TCP), but 9071: closed to the world whatever R0 says,
# 7071 among them.
CLOSED_TCP = ((389, 389), (636, 636), (3306, 3306), (3310, 3310), (7000, 8999), (10024, 10032), (10663, 10663),
              (11211, 11211), (23232, 23233))


@r0_test("S23", "The firewall follows R0: 9071 open to the world if declared, 7071 never",
         "access from the world to 7071 or to an internal port, through a rule that opens too wide")
def firewall_r0(ctx):
    st = console(ctx)
    if st["table"] == "aucune" and not st["file"]:
        raise Skip("no installer table (FIREWALL=non, or external without a gateway)")
    if st["table"] in ("aucune", "illisible"):
        raise Fail("table inet %s %s: %s" % (NFT_TABLE, "not loaded although %s exists" % FIREWALL_RULES
                                                 if st["table"] == "aucune" else "unreadable", st["error"]))
    chain = st["chain"]
    if st["table"] == "passerelle":
        if world_open(chain, 7073):
            raise Fail("FIREWALL=externe with the MCP gateway: 7073 is not closed to the world")
        return "FIREWALL=externe with the MCP gateway: 7073 closed here; 7071, 9071 and the rest are up to the upstream " \
               "firewall (exterieur.py E1, from the network)"
    opened = [p for a, b in CLOSED_TCP for p in range(a, b + 1) if world_open(chain, p)]
    if opened:
        raise Fail("open to the world through the table: %d internal port(s)%s, including %s" % (
            len(opened), ", 7071 among them" if 7071 in opened else "", ", ".join(str(p) for p in opened[:5])))
    if st["open"]:
        if ctx.declared == "non":
            raise Fail("9071 open to the world although R0 is declared closed (--console-ouverte non)")
        if ctx.declared == "ngadmin" and not st["reserved"]:
            raise Fail("9071 open to the world, /ngadmin only declared, but nothing reserves Classic to ADMIN_NETWORKS "
                       "(no return 403 in %s/*.admin.conf)" % ROUTES)
        raise Warn("R0 in force: 9071 open to the world (%s); 7071 and the internal ports closed; S17, S25 and S26 "
                   "are strict" % R0_MODES[st["mode"]])
    if ctx.declared in ("ngadmin", "tout"):
        raise Warn("R0 declared %s (--console-ouverte %s), but the table closes 9071 to the world" % (
            R0_MODES[ctx.declared], ctx.declared))
    return "7071, 9071 and the internal ports closed to the world (R0 closed)"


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
        return ["no readable table inet %s" % NFT_TABLE]
    diffs = []
    for name, want in expected.items():
        have = loaded.get(name)
        if have is None:
            diffs.append("chain %s absent" % name)
            continue
        if have["spec"] != want["spec"]:
            diffs.append("chain %s: %s instead of %s" % (name, nft_spec_said(have["spec"]), nft_spec_said(want["spec"])))
        if not have["rules"] and want["rules"]:
            diffs.append("chain %s empty" % name)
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
            diffs.append("no rule drops the internal ports")
        elif spans_minus(want_drops, have_drops):
            diffs.append("the dropping rule no longer covers: " + nft_spans(spans_minus(want_drops, have_drops)))
        if want_drops != have_drops:
            extra = [r for r in extra if not (r[1] == "drop" and any(k.endswith("dport") for k, _ in r[0]))]
            missing = [r for r in missing if not (r[1] == "drop" and any(k.endswith("dport") for k, _ in r[0]))]
        diffs += ["extra rule: " + nft_describe(r) for r in extra]
        diffs += ["missing rule: " + nft_describe(r) for r in missing]
        if not extra and not missing and want_drops == have_drops:
            diffs.append("chain %s: the same rules, in another order" % name)
    diffs += ["extra chain: %s" % name for name in loaded if name not in expected]
    return diffs


@r0_test("S24", "The loaded table is the one the installer wrote",
         "rule added or removed by hand, or table lost, that nothing signals")
def firewall_loaded(ctx):
    if not os.path.exists(FIREWALL_RULES):
        raise Skip("no %s (FIREWALL=non, or external without a gateway)" % FIREWALL_RULES)
    try:
        with open(FIREWALL_RULES, encoding="utf-8") as f:
            expected = nft_parse(f.read())
    except (OSError, ValueError) as e:
        raise Fail("%s unreadable: %s" % (FIREWALL_RULES, e))
    if not expected:
        raise Fail("no table inet %s in %s" % (NFT_TABLE, FIREWALL_RULES))
    # Read again for a few seconds: one reading on 22.04 once missed a rule that was there (the installer's status).
    first, reads = None, 0
    for reads in range(1, 6):
        try:
            code, out = sh(["nft", "list", "table", "inet", NFT_TABLE], timeout=60)
        except FileNotFoundError:
            code, out = 1, "nft absent"
        try:
            diffs = nft_compare(expected, nft_parse(out)) if code == 0 else ["table not loaded: " + out.strip()[:100]]
        except ValueError as e:
            diffs = ["table unreadable: %s" % e]
        if not diffs:
            break
        first = first or diffs
        time.sleep(1)
    code, out = sh(["systemctl", "is-enabled", FIREWALL_UNIT], timeout=60)
    unit = out.strip().splitlines()[-1] if out.strip() else "unreadable"
    problems = ["the loaded table differs from the written rules (five reads, the first: %s)" % "; ".join(first[:6])
                ] if diffs else []
    if unit != "enabled":
        problems.append("unit %s: %s, the table would not be reloaded at boot" % (FIREWALL_UNIT, unit))
    if problems:
        raise Fail("; ".join(problems))
    rules = sum(len(c["rules"]) for c in expected.values())
    return "%d rule(s), the same as in %s%s; unit enabled" % (
        rules, FIREWALL_RULES, "" if reads == 1 else " (at read %d)" % reads)


# The values never reach Python: awk counts them in zimbra's shell, and only the counts come back.
PREAUTH_COUNT = ("zmprov -l gad -v 2>&1 | awk '/^# name /{d++} /^zimbraPreAuthKey:/{k++} /^ERROR/{e++} "
                 "END{printf \"domaines=%d cles=%d erreurs=%d\\n\", d, k, e}'; exit ${PIPESTATUS[0]}")


@r0_test("S25", "No domain preauth key when R0 is open",
         "administration token through preauthentication, without a second factor, through 9071 open to the world")
def preauth_keys(ctx):
    """As strict as the installer's status (console_open_status): under "tout", /service/preauth is reached on 9071
    from the whole network, and a key is a failure. Under "ngadmin", nginx answers it 403 outside ADMIN_NETWORKS (H5,
    which E8 of exterieur.py checks from outside): a warning that says so, while that reserve is in nginx's routes, and
    a failure when it is not. R0's state unknown (no table of the installer, no --console-ouverte): a warning."""
    code, out = zm(PREAUTH_COUNT)
    m = re.search(r"domaines=(\d+) cles=(\d+) erreurs=(\d+)", out)
    if code != 0 or not m or int(m.group(3)) or not int(m.group(1)):
        raise Fail("domains unreadable (zmprov -l gad -v)")
    domains, keys = int(m.group(1)), int(m.group(2))
    st = console(ctx)
    said = "%d domain(s) out of %d with a preauth key" % (keys, domains)
    if st["mode"] == "non":
        raise Skip("R0 closed: " + said)
    if not keys:
        return "no preauth key on %d domain(s); %s" % (domains, r0_said(ctx))
    said += ": it gives an administrator token without the second factor"
    if st["mode"] == "tout":
        raise Fail(said + ", through 9071 open to the whole network; " + r0_said(ctx))
    if st["mode"] == "ngadmin" and st["reserved"]:
        raise Warn(said + ". Outside ADMIN_NETWORKS, 9071 returns /service/preauth as 403 (H5, which E8 of exterieur.py "
                   "checks): it passes only from ADMIN_NETWORKS, as long as that reserve holds; " + r0_said(ctx))
    if st["mode"] == "ngadmin":
        raise Fail(said + ", and nginx's routes do not reserve Classic to ADMIN_NETWORKS (H5): 9071 leads to "
                   "/service/preauth from the whole network; " + r0_said(ctx))
    if st["mode"] is None:
        raise Warn(said + "; " + r0_said(ctx))
    raise Fail(said + "; unexpected R0 state: %s" % st["mode"])


@r0_test("S26", "The two-factor authentication extension is loaded",
         "Classic and the console with the password alone, the extension absent or half installed")
def two_factor_loaded(ctx):
    state, why = tfa_state(ctx), tfa_needed(ctx)
    if state == "attendue":
        return "fluid-ng-2fa loaded by mailboxd" + (" (%s)" % why if why else "")
    if why:
        raise Fail("%s while %s: nothing asks for the second factor" % (tfa_said(state), why))
    if state == "absente":
        raise Skip("fluid-ng-2fa absent, neither console nor open R0")
    evidence = h2_evidence(ctx, None)
    if evidence:
        raise Fail("%s, while the installer imposes the second factor on administrators (%s)" % (
            tfa_said(state), evidence))
    raise Warn(tfa_said(state) + ": to repair before an upgrade")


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
    print("signed request written to %s (valid 10 min)" % path)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hote", help="public name of the server (zmhostname by default)")
    ap.add_argument("--ip", help="address to reach (the name's by default)")
    ap.add_argument("--groupes", help="groups or identifiers to run, separated by commas")
    ap.add_argument("--rapport", help="JSON report")
    ap.add_argument("--marqueurs", help="report of exterieur.py, to read what the forgeries became")
    ap.add_argument("--sans-comptes", action="store_true", help="creates no test account")
    ap.add_argument("--console-ouverte", type=console_mode, metavar="non|ngadmin|tout",
                    help="R0 as the answers file chooses it (OPEN_CONSOLE), when the firewall table does not say "
                         "so; given, it also says that the installer knows R0, and so imposes two-factor "
                         "authentication on administrators")
    ap.add_argument("--requete-ds", metavar="FILE", help="only writes a signed ConvertService request for exterieur.py")
    args = ap.parse_args()
    if os.geteuid() != 0:
        fatal("to be run as root, on the server")
    ctx = Context(args)
    if args.requete_ds:
        ds_request(ctx, args.requete_ds)
        return 0
    print("server %s (%s), domain %s, test %s\n" % (ctx.host, ctx.address, ctx.domain, ctx.run_id))
    try:
        suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    finally:
        ctx.cleanup()
    return suite.report(args.rapport, {"host": ctx.host, "run": ctx.run_id})


if __name__ == "__main__":
    sys.exit(main())
