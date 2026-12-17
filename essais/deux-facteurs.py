#!/usr/bin/env python3
"""fluid-ng-2fa on a real Zimbra: docs/fluid-ng-2fa.md, 'Test procedure on the FOSS GA.3 VM', steps 1 to 3 and 5 to 7.

    python3 -I essais/deux-facteurs.py --vm-jetable --paquet fluid-ng-2fa_0.9.5-zcsng1_all.deb
                                       [--temoin zetatwofactorauth-0.9.5-temoin-sans-correctif.jar]
                                       [--points 1,2,3,5,6,7]

For a throwaway VM only (--vm-jetable says so): it purges and reinstalls the package, runs
zmfixperms -extended and restarts mailboxd about ten times, 20 to 40 minutes in all. Run it as an
ordinary user with sudo.
Throwaway accounts and class of service: random passwords given to zmprov on stdin, never printed, deleted
at the end through SOAP (zmprov without -l: in LDAP mode it would leave the mailboxes behind). Nothing
secret is printed: no password, token, secret or code.
SOAP goes to the proxy on https://127.0.0.1 and to 127.0.0.1:7071, checked against Zimbra's CA under the
server's name. TOTP codes are computed here (RFC 6238, standard library).
Step 5, the two defects of Maldua 0.9.5: with --temoin, first with the control jar (no fix: the defects
must show), then with the package (they must be refused). The code sent by email goes to a local mailbox
of the VM, read with zmmailbox.
One line OK or FAIL per point; exit code 0 only if all pass. Step 4 (an enrollment made under the Network
Edition) needs the fleet: not here.

Point 8 (--points 8, without --paquet): the lockout, on the two counters (wrong codes, wrong passwords), on some
twenty throwaway accounts of its own: the code threshold at 3, the password one at 0 or 3, lockout and failure
lifetimes of 60 s where a case needs them, delegated administrators for 7071 and 9071, application passwords for
IMAP, POP, the MTA's port and EAS (when fluid-ng-eas is installed). Each line gives the status and the counts read in
LDAP; a line that says HARNESS proves nothing either way. About 15 minutes.

Across an upgrade (docs/installeur.md, 'Upgrading an installation'), no package handled:

    python3 -I essais/deux-facteurs.py --vm-jetable --avant-maj ~/enrolement-2fa.json    # before prepare-upgrade
    python3 -I essais/deux-facteurs.py --vm-jetable --apres-maj ~/enrolement-2fa.json    # after upgrade

--avant-maj enrolls an account (app method) that stays, with its class of service, an application password and
its scratch codes; its secrets go to the file (0600, created, never overwritten). --apres-maj checks that the
same secret, an unused scratch code and the application password still work, and the password alone no longer
does; then it deletes the account, the class of service and the file. On a failure it keeps all three.
"""

import argparse
import base64
import hashlib
import hmac
import imaplib
import json
import os
import poplib
import re
import secrets
import socket
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import request, tls_context  # noqa: E402

ZIMBRA = "/opt/zimbra"
CA = ZIMBRA + "/conf/ca/ca.pem"
MAILBOX_LOG = ZIMBRA + "/log/mailbox.log"
EXT_DIR = ZIMBRA + "/lib/ext/fluid-ng-2fa"
LINK = EXT_DIR + "/zetatwofactorauth.jar"
JAR = "/usr/lib/fluid-ng-2fa/zetatwofactorauth.jar"
CONFIG = "/usr/sbin/fluid-ng-2fa-config"
CONTROL_DIR = "/usr/lib/fluid-ng-2fa-temoin"
CONTROL = CONTROL_DIR + "/zetatwofactorauth.jar"
EXTENSION_LINE = "Initialized extension twofactorauth"
PROBE = (b'<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope"><soap:Body>'
         b'<GetClearTwoFactorAuthDataStatusRequest xmlns="urn:zimbraAdmin"/></soap:Body></soap:Envelope>')

results = []
harnessed = []  # the cases the harness could not play: neither OK nor FAIL, and the exit code is not 0
accounts = {}  # name -> password, this run only
RUN = secrets.token_hex(3)


# ----- shell -----

def sh(cmd, stdin=None, timeout=1800, null_stdin=False):
    feed = {"input": stdin} if stdin is not None else ({"stdin": subprocess.DEVNULL} if null_stdin else {})
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, **feed)
        return r.returncode, r.stdout + r.stderr
    except subprocess.TimeoutExpired:
        return 124, "timed out: %s" % " ".join(cmd[:4])


def sudo(*cmd, timeout=1800):
    return sh(["sudo"] + list(cmd), timeout=timeout)


# zmprov and zmmailbox never see the terminal this runs in (screen, tmux, ssh -t). sudo -i gives them one, a pty of
# its own (use_pty), where zmprov without a command, its commands on stdin, turns on line editing, which takes the
# terminal (stty -icanon min 1 < /dev/tty) and waits at the keyboard. setsid -w runs the command in a session
# without a terminal, under sudo, which keeps the user's terminal for its own password (a session of our own, here,
# would leave sudo none: its credentials are kept per terminal). Without input, stdin is /dev/null: no question
# waits either (zmprov's confirmation in LDAP mode).
def zm(cmd, stdin=None, timeout=900):
    return sh(["sudo", "-u", "zimbra", "-i", "setsid", "-w"] + cmd, stdin=stdin, timeout=timeout, null_stdin=True)


def note(name, ok, detail):
    results.append(ok)
    print("%-6s %s — %s" % ("OK" if ok else "FAIL", name, detail), flush=True)


def harness(name, detail):
    harnessed.append(name)
    print("%-6s %s — %s" % ("HARNESS", name, detail), flush=True)


def say(text):
    print("       " + text, flush=True)


def yes(flag):
    return "yes" if flag else "NO"


def scrub(text):
    for pw in accounts.values():
        text = text.replace(pw, "…")
    return text.strip()[-300:]


# ----- context -----

H = DOMAIN = TLS = None
STEP, DIGITS, HASH = 30, 6, hashlib.sha1


def gcf(attr, default):
    out = zm(["zmprov", "-l", "gcf", attr])[1]
    m = re.search(r"^%s:\s*(\S+)" % attr, out, re.M)
    return m.group(1) if m else default


def ca_file():
    if os.access(CA, os.R_OK):
        return CA
    rc, out = sh(["sudo", "cat", CA])
    fd, path = tempfile.mkstemp(suffix=".pem")
    os.write(fd, out.encode())
    os.close(fd)
    return path


def duration(value, default):
    m = re.match(r"^(\d+)(ms|s|m|h|d)?$", value or "")
    if not m:
        return default
    n, unit = int(m.group(1)), m.group(2) or "s"
    return n / 1000 if unit == "ms" else n * {"s": 1, "m": 60, "h": 3600, "d": 86400}[unit]


def init():
    """The server, its CA and its TOTP settings, read on the VM."""
    global H, DOMAIN, TLS, STEP, DIGITS, HASH
    H = zm(["zmhostname"])[1].strip().splitlines()[-1]
    DOMAIN = gcf("zimbraDefaultDomainName", H)
    TLS = tls_context(ca_file())
    STEP = int(duration(gcf("zimbraTwoFactorTimeWindowLength", "30s"), 30))
    DIGITS = int(gcf("zimbraTwoFactorCodeLength", "6"))
    HASH = {"SHA1": hashlib.sha1, "SHA256": hashlib.sha256, "SHA512": hashlib.sha512}[
        gcf("zimbraTwoFactorAuthHashAlgorithm", "SHA1").upper()]


# ----- SOAP -----

def soap(req, payload, token=None, ns="urn:zimbraAccount", port=443, path="/service/soap"):
    """(response body, fault code, fault reason)."""
    envelope = {"Body": {req: dict({"_jsns": ns}, **payload)}}
    if token:
        envelope["Header"] = {"context": {"_jsns": "urn:zimbra", "authToken": token}}
    try:
        status, headers, raw = request(H, "127.0.0.1", path, "POST", None, envelope, port=port, tls=TLS, timeout=360)
    except OSError as e:
        return None, "connection", str(e)[:200]
    # A fault comes back as JSON with HTTP 500; anything else not JSON is the proxy's own answer.
    kind = headers.get("content-type", "")
    try:
        doc = json.loads(raw) if "json" in kind or raw[:1] in (b"{", b"[") else None
    except ValueError:
        doc = None
    if not isinstance(doc, dict):
        return None, "HTTP %d" % status, "non-JSON response (%s): %s" % (kind or "no Content-Type",
                                                                       raw[:120].decode("utf-8", "replace").strip())
    body = doc.get("Body", {})
    if "Fault" in body:
        fault = body["Fault"]
        return None, fault.get("Detail", {}).get("Error", {}).get("Code", "?"), fault.get("Reason", {}).get("Text", "")
    return body.get(req.replace("Request", "Response"), {}), None, None


def text(v):
    if isinstance(v, list):
        v = v[0] if v else None
    if isinstance(v, dict):
        v = v.get("_content")
    return v


def find(obj, key):
    """Every value under this key, anywhere in a JSON response."""
    out = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k == key:
                out += v if isinstance(v, list) else [v]
            out += find(v, key)
    elif isinstance(obj, list):
        for v in obj:
            out += find(v, key)
    return out


def first(obj, key):
    values = find(obj, key)
    return text(values[0]) if values else None


def el(value):
    return {"_content": value}


def login(name, password=None, code=None, token=None):
    payload = {"account": {"by": "name", "_content": name}}
    if password is not None:
        payload["password"] = el(password)
    if token:
        payload["authToken"] = {"_content": token, "verifyAccount": "1"}
    if code:
        payload["twoFactorCode"] = el(code)
    return soap("AuthRequest", payload)


def needs_second_factor(res):
    return str(first(res, "twoFactorAuthRequired")).lower() == "true"


def whoami(token):
    res, code, _ = soap("GetInfoRequest", {"sections": "mbox"}, token)
    return text(res.get("name")) if res else None


def fault(code, why):
    return "%s (%s)" % (code, (why or "")[:120])


# ----- TOTP -----

used = {}  # secret -> last time step used


def totp(secret, step):
    key = base64.b32decode(secret.replace(" ", "").upper() + "=" * (-len(secret.replace(" ", "")) % 8))
    mac = hmac.new(key, step.to_bytes(8, "big"), HASH).digest()
    offset = mac[-1] & 0x0F
    return str((int.from_bytes(mac[offset:offset + 4], "big") & 0x7FFFFFFF) % 10 ** DIGITS).zfill(DIGITS)


def fresh_totp(secret):
    """A code of a time step not used yet for this secret: a server may refuse a code twice."""
    while True:
        step = int(time.time()) // STEP
        if step > used.get(secret, -1):
            used[secret] = step
            return totp(secret, step)
        time.sleep(STEP - time.time() % STEP + 1)


def wrong_totp(secret):
    step = int(time.time()) // STEP
    valid = {totp(secret, step + d) for d in range(-3, 4)}
    return next(c for c in (totp(secret, step + d) for d in range(50, 200)) if c not in valid)


# ----- accounts -----

def zmprov(lines):
    return zm(["zmprov"], stdin=lines)


COS = "essai-2fa-%s" % RUN
COS_ID = None


def create_cos():
    global COS_ID
    rc, out = zmprov("cc %s zimbraFeatureTwoFactorAuthAvailable TRUE zimbraFeatureAppSpecificPasswordsEnabled TRUE "
                     "zimbraTwoFactorAuthMethodAllowed app zimbraFeatureMobileSyncEnabled TRUE\n" % COS)
    m = re.search(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", out)
    if rc != 0 or not m:
        raise SystemExit("test class of service refused: " + out.strip()[-200:])
    COS_ID = m.group(0)
    print("test class of service: %s" % COS)


def account(letter, *attrs):
    name = "essai-2fa-%s-%s@%s" % (letter, RUN, DOMAIN)
    password = "Z" + secrets.token_hex(16)
    accounts[name] = password
    # en_US: the verification email is written in the sender's language, and email_code reads it.
    rc, out = zmprov("ca %s %s zimbraCOSId %s zimbraPrefLocale en_US %s\n" % (name, password, COS_ID, " ".join(attrs)))
    if rc != 0 or "ERROR" in out:
        raise SystemExit("test account refused: " + scrub(out))
    # The mailbox now, not at the first SOAP call: on a slow disk, creating the first mailboxes (a mboxgroup
    # database each) takes 30 to 135 s, longer than the proxy waits. zmmailbox gives up sooner still
    # (remote.TIMEOUT) while mailboxd goes on: ask again until it answers, 600 s at most.
    start, tries = time.time(), 0
    while True:
        tries += 1
        rc, out = zm(["zmmailbox", "-z", "-m", name, "gaf"], timeout=300)
        if rc == 0 or time.time() - start > 600:
            break
        time.sleep(5)
    if rc != 0:
        raise SystemExit("test account's mailbox not created in %d s, %d attempt(s) (code %d): %s" % (
            time.time() - start, tries, rc, scrub(out)))
    say("account %s: mailbox created in %d s (%d attempt(s))" % (letter, time.time() - start, tries))
    return name, password


def log_count(phrase):
    rc, out = sudo("grep", "-c", "-F", phrase, MAILBOX_LOG)
    return int(out.split()[0]) if out.split() and out.split()[0].isdigit() else 0


def attrs(name, *keys):
    out = zm(["zmprov", "-l", "ga", name] + list(keys))[1]
    values = {}
    for line in out.splitlines():
        k, sep, v = line.partition(": ")
        if sep and not line.startswith("#"):
            values.setdefault(k, []).append(v)
    return values


def cleanup():
    if accounts:
        zmprov("".join("da %s\n" % a for a in accounts))
        left = [a for a in accounts if zm(["zmprov", "-l", "ga", a, "zimbraId"])[0] == 0]
        print("test accounts deleted: %d%s" % (len(accounts) - len(left), ", left: " + " ".join(left) if left else ""))
    if COS_ID:
        rc, _ = zmprov("dc %s\n" % COS)
        print("test class of service deleted: %s" % ("yes" if rc == 0 else "NO"))


# ----- two-factor flows -----

def enable_app(name, password, session=None):
    """The two steps of the app method. (secret, scratch codes, full token) or raises with the fault."""
    res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "password": el(password), "method": el("app")},
                          session)
    if code and session is None and "no valid authtoken" in fault(code, why):
        # The Network Edition's extension (a zcsplus server, before its upgrade) wants a session for the first step:
        # the password logs in first, and the second step goes in that session too.
        lres, lcode, lwhy = login(name, password)
        if lcode:
            raise RuntimeError("step 1, login: " + fault(lcode, lwhy))
        session = first(lres, "authToken")
        res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "password": el(password), "method": el("app")},
                              session)
    if code:
        raise RuntimeError("step 1: " + fault(code, why))
    secret, temp = first(res, "secret"), first(res, "authToken")
    if not secret or not (temp or session):
        raise RuntimeError("step 1: neither secret nor provisional token")
    if temp:
        # session is None on fluid-ng-2fa, so the call is unchanged there; the Network extension wants it here too.
        res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "authToken": {"_content": temp, "verifyAccount": "1"},
                                                             "twoFactorCode": el(fresh_totp(secret)), "method": el("app")},
                              session)
    else:
        res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "twoFactorCode": el(fresh_totp(secret)),
                                                             "method": el("app")}, session)
    if code:
        raise RuntimeError("step 2: " + fault(code, why))
    scratch = [text(c) for c in find(res, "scratchCode")]
    return secret, scratch, first(res, "authToken")


def login_2fa(name, password, code_of):
    """Password, then the second factor. (full token, None) or (None, why)."""
    res, code, why = login(name, password)
    if code:
        return None, "password: " + fault(code, why)
    if not needs_second_factor(res):
        return None, "no second factor asked"
    res, code, why = login(name, code=code_of(), token=first(res, "authToken"))
    if code:
        return None, "second factor: " + fault(code, why)
    return first(res, "authToken"), None


class IMAPS(imaplib.IMAP4_SSL):
    """IMAPS on 127.0.0.1, under the server's name."""

    def _create_socket(self, timeout):
        sock = socket.create_connection(("127.0.0.1", self.port), timeout)
        return self.ssl_context.wrap_socket(sock, server_hostname=H)


def imap_login(name, password):
    try:
        m = IMAPS(H, 993, ssl_context=TLS, timeout=30)
    except (OSError, imaplib.IMAP4.error) as e:
        return "connection: %s" % str(e)[:100]
    try:
        m.login(name, password)
        m.logout()
        return None
    except imaplib.IMAP4.error as e:
        return "refused (%s)" % str(e)[:80]


seen_mail = set()


def email_code(mailbox, sender, seconds=120):
    """The verification code of the latest message from <sender> in <mailbox>, read with zmmailbox."""
    end = time.time() + seconds
    while time.time() < end:
        out = zm(["zmmailbox", "-z", "-m", mailbox, "search", "-t", "message", "--limit", "50", "in:inbox"])[1]
        for mid in re.findall(r"^\s*\d+\.\s+(-?\d+)\s", out, re.M):
            if mid in seen_mail:
                continue
            msg = zm(["zmmailbox", "-z", "-m", mailbox, "gm", mid])[1]
            m = re.search(r"verification code:\s*([A-Za-z0-9]{6,32})", msg)
            if sender in msg and m:
                seen_mail.add(mid)
                return m.group(1)
        time.sleep(3)
    return None


def enable_email(name, password, session, mailbox):
    """The email method for <name>, by its own session: code sent to <mailbox>, read, sent back."""
    res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "password": el(password), "email": el(mailbox),
                                                         "method": el("email")}, session)
    if code:
        return "step 1: " + fault(code, why)
    got = email_code(mailbox, name)
    if not got:
        return "code never arrived in %s" % mailbox
    res, code, why = soap("EnableTwoFactorAuthRequest", {"name": el(name), "twoFactorCode": el(got), "method": el("email")},
                          session)
    return "step 2: " + fault(code, why) if code else None


# ----- the extension -----

def probe():
    try:
        _, _, raw = request(H, "127.0.0.1", "/service/admin/soap", "POST", {"Content-Type": "application/soap+xml; charset=utf-8"},
                            PROBE, port=7071, tls=TLS, timeout=15)
    except OSError:
        return "unknown"
    return "yes" if b"service.AUTH_REQUIRED" in raw else "no" if b"service.UNKNOWN_DOCUMENT" in raw else "unknown"


def wait_probe(want, seconds=600):
    end = time.time() + seconds
    while time.time() < end:
        if probe() == want:
            return True
        time.sleep(5)
    return False


def config(*args):
    return sudo(CONFIG, *args, timeout=1200)


def extension_starts():
    rc, out = sudo("grep", "-c", EXTENSION_LINE, MAILBOX_LOG)
    return int(out.split()[0]) if out.split() and out.split()[0].isdigit() else 0


def mailboxd_pid():
    for f in ("zmmailboxd_java.pid", "mailboxd.pid"):
        rc, out = sudo("cat", ZIMBRA + "/log/" + f)
        if rc == 0 and out.strip().isdigit():
            return out.strip()
    rc, out = sh(["pgrep", "-o", "-u", "zimbra", "-f", "java.*(jetty|mailboxd)"])
    return out.strip() or None


def readlink(path):
    rc, out = sudo("readlink", path)
    return out.strip() if rc == 0 else None


def installed():
    rc, out = sh(["dpkg-query", "-W", "-f=${Status}", "fluid-ng-2fa"])
    return "install ok installed" in out


def ensure_package_mode():
    """Steps 3, 5 and 6 need the package's extension loaded."""
    if readlink(LINK) == JAR and probe() == "yes":
        return True
    if not installed():
        raise SystemExit("fluid-ng-2fa is not installed: run points 1 and 2 too, or dpkg -i")
    rc, out = config("install")
    return rc == 0 and wait_probe("yes")


# ----- the steps -----

def step1(deb):
    print("\n== 1. Package")
    digest = hashlib.sha256(open(deb, "rb").read()).hexdigest()
    sums = os.path.join(os.path.dirname(os.path.abspath(deb)), "SHA256SUMS")
    if os.path.exists(sums):
        listed = [l.split()[0] for l in open(sums) if l.strip().endswith(os.path.basename(deb))]
        note("1 checksum", listed == [digest], "sha256 %s…, %s" % (digest[:16], "matches SHA256SUMS" if listed == [digest] else "SHA256SUMS says %s" % listed))
    else:
        say("checksum %s (no SHA256SUMS beside it)" % digest)
    if installed():
        rc, out = sudo("dpkg", "--purge", "fluid-ng-2fa")
        say("already installed: purged first (code %d)" % rc)
    before = extension_starts()
    rc, out = sudo("dpkg", "-i", deb)
    note("1 dpkg -i", rc == 0, "code %d" % rc)
    rc, out = config("status")
    note("1 first installation inert", rc == 3 and "lien=non" in out and readlink(LINK) is None
         and extension_starts() == before, "status %d (%s), mailboxd not restarted" % (rc, " ".join(out.split())))


def step2():
    print("\n== 2. Activation")
    rc, out = config("install")
    note("2 install", rc == 0 and "active" in out, "code %d: %s" %(rc, out.strip().splitlines()[-1] if out.strip() else ""))
    rc, out = config("status")
    note("2 status", rc == 0 and all(f in out for f in ("lien=oui", "autre=non", "mailboxd=oui", "chargee=oui")),
         "code %d (%s)" % (rc, " ".join(out.split())))
    rc, out = sudo("grep", EXTENSION_LINE, MAILBOX_LOG)
    last = out.strip().splitlines()[-1] if out.strip() else ""
    note("2 mailbox.log", "com.btactic" in last, last[-140:])
    say("zmfixperms -extended (several minutes)")
    rc, out = sudo(ZIMBRA + "/libexec/zmfixperms", "-extended", timeout=3600)
    note("2 zmfixperms -extended", rc == 0, "code %d" % rc)
    rc, out = config("status")
    owner = sudo("stat", "-c", "%U:%G %a", JAR, os.path.dirname(JAR))[1].split()
    note("2 after -extended", rc == 0 and owner[:1] == ["root:root"] and owner[2:3] == ["root:root"],
         "status %d; jar %s, directory %s" % (rc, " ".join(owner[:2]), " ".join(owner[2:4])))
    rc, out = config("install")
    link_owner = sudo("stat", "-c", "%U", EXT_DIR)[1].strip()
    note("2 install, chain owned by zimbra", rc == 0 and readlink(LINK) == JAR,
         "code %d; link directory owned by %s" % (rc, link_owner))


def step3():
    print("\n== 3. Functional (app method)")
    ensure_package_mode()
    a, pa = account("a")
    try:
        secret, scratch, token = enable_app(a, pa)
        enabled = attrs(a, "zimbraTwoFactorAuthEnabled").get("zimbraTwoFactorAuthEnabled") == ["TRUE"]
        note("3 enabling by the app", bool(token) and len(scratch) > 0 and enabled,
             "secret then code; %d scratch codes; zimbraTwoFactorAuthEnabled %s" % (len(scratch), "TRUE" if enabled else "absent"))
    except RuntimeError as e:
        note("3 enabling by the app", False, str(e))
        return
    token, why = login_2fa(a, pa, lambda: fresh_totp(secret))
    note("3 login with TOTP", bool(token) and whoami(token) == a, why or "full token, GetInfo returns the account")
    session = token
    code = scratch[0]
    token, why = login_2fa(a, pa, lambda: code)
    note("3 login with a scratch code", bool(token), why or "accepted")
    token, why = login_2fa(a, pa, lambda: code)
    note("3 scratch code replayed", token is None and why.startswith("second factor"), why or "ACCEPTED a second time")
    token, why = login_2fa(a, pa, lambda: wrong_totp(secret))
    note("3 wrong code", token is None and why.startswith("second factor"), why or "ACCEPTED")
    res, code_, why = soap("CreateAppSpecificPasswordRequest", {"appName": "essai-imap"}, session)
    app_password = first(res, "pw") if res else None  # an attribute, A_PASSWORD (CreateAppSpecificPasswordResponse)
    imap_app = imap_login(a, app_password) if app_password else "no application password: " + fault(code_, why)
    note("3 application password on IMAP", imap_app is None, imap_app or "IMAPS login accepted")
    imap_main = imap_login(a, pa)
    note("3 main password refused on IMAP", imap_main is not None and imap_main.startswith("refused"),
         imap_main or "ACCEPTED despite two-factor authentication")
    res, code_, why = soap("DisableTwoFactorAuthRequest", {"method": el("app")}, session)
    left = attrs(a, "zimbraTwoFactorAuthEnabled", "zimbraAppSpecificPassword")
    res2, code2, why2 = login(a, pa)
    plain = res2 is not None and not needs_second_factor(res2) and bool(first(res2, "authToken"))
    note("3 DisableTwoFactorAuth with method", code_ is None and left.get("zimbraTwoFactorAuthEnabled") != ["TRUE"]
         and not left.get("zimbraAppSpecificPassword") and plain,
         (fault(code_, why) + "; " if code_ else "") + "enabled: %s; application passwords left: %d; password alone afterwards: %s" % (
             "yes" if left.get("zimbraTwoFactorAuthEnabled") == ["TRUE"] else "no", len(left.get("zimbraAppSpecificPassword", [])),
             "accepted" if plain else fault(code2, why2) if code2 else "second factor asked"))

    q, pq = account("q", "zimbraFeatureTwoFactorAuthRequired", "TRUE")
    res, code_, why = login(q, pq)
    note("3 Required: login without enabling refused", code_ == "account.TWO_FACTOR_SETUP_REQUIRED",
         fault(code_, why) if code_ else "ACCEPTED")
    try:
        secret_q, _, token = enable_app(q, pq)
        token, why = login_2fa(q, pq, lambda: fresh_totp(secret_q))
        note("3 Required: forced enabling, then login", bool(token), why or "enabled without a session, then TOTP accepted")
        res, code_, why = soap("DisableTwoFactorAuthRequest", {"method": el("app")}, token)
        still = attrs(q, "zimbraTwoFactorAuthEnabled").get("zimbraTwoFactorAuthEnabled") == ["TRUE"]
        note("3 Required: last method cannot be disabled", code_ is not None and still,
             fault(code_, why) if code_ else "DISABLED despite Required")
    except RuntimeError as e:
        note("3 Required: forced enabling, then login", False, str(e))


def defects(mode, mailbox):
    """Step 5 in one mode: "control" (the defects must show) or "package" (they must be refused)."""
    tag = "[%s]" % mode
    expect_defect = mode == "control"
    x, px = account("x" + mode[0])
    y, py = account("y" + mode[0])
    z, pz = account("z" + mode[0])

    # Defect 1: x's code, presented for y.
    res, code_, why = login(x, px)
    session_x = first(res, "authToken") if res else None
    res, code_, why = soap("EnableTwoFactorAuthRequest", {"name": el(x), "password": el(px), "email": el(mailbox),
                                                          "method": el("email")}, session_x)
    got = email_code(mailbox, x) if not code_ else None
    if not got:
        note("5 defect 1 %s" % tag, False, "x's code never received: %s" % (fault(code_, why) if code_ else "timed out"))
    else:
        # The fault only says "authentication failed for []": the reason is in mailbox.log.
        mismatch = "auth token doesn't match the named account"
        logged = log_count(mismatch)
        res, code_, why = soap("EnableTwoFactorAuthRequest", {"name": el(y), "twoFactorCode": el(got), "method": el("email")},
                               session_x)
        logged = log_count(mismatch) - logged
        stolen = first(res, "authToken") if res else None
        owner = whoami(stolen) if stolen else None
        y_state = attrs(y, "zimbraTwoFactorAuthMethodEnabled", "zimbraTwoFactorAuthEnabled")
        if expect_defect:
            note("5 defect 1 %s" % tag, owner == y,
                 "y's token obtained by x, GetInfo returns y: defect present, expected without the fix" if owner == y
                 else "defect NOT reproduced: %s" % (fault(code_, why) if code_ else "token of %s" % owner))
        else:
            untouched = not y_state.get("zimbraTwoFactorAuthMethodEnabled") and y_state.get("zimbraTwoFactorAuthEnabled") != ["TRUE"]
            note("5 defect 1 %s" % tag, code_ == "account.AUTH_FAILED" and untouched and logged > 0,
                 "%s; y unchanged: %s; mailbox.log \"%s\": %s" % (
                     fault(code_, why) if code_ else "ACCEPTED: token of %s" % owner, yes(untouched), mismatch,
                     "yes" if logged > 0 else "NO"))

    # Defect 2: z, on by email only, then the app method's first step without a session.
    res, code_, why = login(z, pz)
    session_z = first(res, "authToken") if res else None
    failed = enable_email(z, pz, session_z, mailbox)
    methods = attrs(z, "zimbraTwoFactorAuthMethodEnabled").get("zimbraTwoFactorAuthMethodEnabled", [])
    if failed or methods != ["email"]:
        note("5 defect 2 %s" % tag, False, "z not enabled by email alone: %s; methods %s" % (failed or "", methods))
        return
    res, code_, why = soap("EnableTwoFactorAuthRequest", {"name": el(z), "password": el(pz), "method": el("app")})
    secret = first(res, "secret") if res else None
    if expect_defect:
        note("5 defect 2 %s" % tag, bool(secret),
             "TOTP secret returned for the password alone: defect present, expected without the fix" if secret
             else "defect NOT reproduced: %s" % (fault(code_, why) if code_ else "no secret"))
    else:
        note("5 defect 2 %s" % tag, code_ == "service.AUTH_REQUIRED" and not secret,
             fault(code_, why) if code_ else "SECRET RETURNED without a session")


def step5(control, mailbox):
    print("\n== 5. The two defects of Maldua 0.9.5, email method")
    zmprov("mc %s zimbraTwoFactorAuthMethodAllowed app zimbraTwoFactorAuthMethodAllowed email\n" % COS)
    if control:
        digest = hashlib.sha256(open(control, "rb").read()).hexdigest()
        sudo("install", "-d", "-m", "755", "-o", "root", "-g", "root", CONTROL_DIR)
        sudo("install", "-m", "644", "-o", "root", "-g", "root", control, CONTROL)
        swap = "ln -sfn %s %s.temoin && mv -Tf %s.temoin %s" % (CONTROL, LINK, LINK, LINK)
        owner = sudo("stat", "-c", "%U", EXT_DIR)[1].strip()
        rc, out = sudo("sh", "-c", swap) if owner == "root" else zm(["sh", "-c", swap])
        zm(["zmmailboxdctl", "restart"], timeout=900)
        loaded = wait_probe("yes")
        print("\n######## CONTROL MODE: jar WITHOUT the fix, sha256 %s…, link -> %s, loaded: %s ########"
              % (digest[:16], readlink(LINK), "yes" if loaded else "NO"))
        if readlink(LINK) == CONTROL and loaded:
            defects("control", mailbox)
        else:
            note("5 control setup", False, "link %s, extension loaded: %s" % (readlink(LINK), loaded))
        rc, out = config("install")
        sudo("rm", "-rf", CONTROL_DIR)
        say("package back: install code %d, link -> %s" % (rc, readlink(LINK)))
    ensure_package_mode()
    print("\n######## PACKAGE MODE: fluid-ng-2fa installed, link -> %s, loaded: %s ########"
          % (readlink(LINK), "yes" if probe() == "yes" else "NO"))
    defects("package", mailbox)


def step6():
    print("\n== 6. Removal and reinstallation")
    ensure_package_mode()
    r, pr = account("r")
    try:
        secret, _, _ = enable_app(r, pr)
    except RuntimeError as e:
        note("6 account enrolled", False, str(e))
        return
    rc, out = config("remove")
    res, code_, why = login(r, pr)
    plain = res is not None and not needs_second_factor(res) and bool(first(res, "authToken"))
    note("6 remove: password alone (documented effect)", rc == 0 and probe() == "no" and plain,
         "code %d; extension %s; login %s" % (rc, "absent" if probe() == "no" else "PRESENT",
                                              "with the password alone" if plain else fault(code_, why) if code_ else "second factor asked"))
    rc, out = config("install")
    token, why = login_2fa(r, pr, lambda: fresh_totp(secret))
    note("6 install: the code is asked again, same secret", rc == 0 and bool(token), why or "code %d; TOTP of the earlier secret accepted" % rc)


def step7(deb):
    print("\n== 7. Upgrade and purge")
    ensure_package_mode()
    pid = mailboxd_pid()
    rc, out = sudo("dpkg", "-i", deb)
    wait_probe("yes")
    pid2 = mailboxd_pid()
    note("7 dpkg -i of the same package restarts mailboxd", rc == 0 and pid2 and pid2 != pid and probe() == "yes",
         "code %d; mailboxd %s" % (rc, "restarted" if pid2 != pid else "NOT restarted"))
    rc, out = sudo("env", "FLUIDNG_2FA_SANS_REDEMARRAGE=1", "dpkg", "-i", deb)
    pid3 = mailboxd_pid()
    note("7 FLUIDNG_2FA_SANS_REDEMARRAGE=1: no restart", rc == 0 and pid3 == pid2,
         "code %d; mailboxd %s" % (rc, "not restarted" if pid3 == pid2 else "RESTARTED"))
    kept = sudo("sh", "-c", "[ -n \"$(ls -A /var/lib/fluid-ng-2fa/ecartes 2>/dev/null)\" ]")[0] == 0
    rc, out = sudo("dpkg", "--purge", "fluid-ng-2fa")
    gone_conf = sudo("test", "-e", "/etc/fluid-ng-2fa")[0] != 0
    gone_jar = sudo("test", "-e", JAR)[0] != 0
    gone_link = readlink(LINK) is None
    state = sudo("test", "-d", "/var/lib/fluid-ng-2fa/ecartes")[0] == 0
    note("7 dpkg --purge", rc == 0 and gone_conf and gone_jar and gone_link and state == kept and probe() == "no",
         "code %d; /etc/fluid-ng-2fa removed: %s; jar and link removed: %s; set-aside files %s (%s before); extension absent: %s" % (
             rc, yes(gone_conf), yes(gone_jar and gone_link), "kept" if state else "absent", "not empty" if kept else "empty",
             yes(probe() == "no")))
    rc, _ = sudo("dpkg", "-i", deb)
    rc2, _ = config("install")
    say("package back in service for what follows: dpkg -i %d, install %d" % (rc, rc2))


# ----- point 8: the lockout counters -----

TFA_FAILED = "account.TWO_FACTOR_AUTH_FAILED"
CODES = 3  # zimbraTwoFactorAuthLockoutMaxFailures of the test accounts
PASSWORDS = 3  # zimbraPasswordLockoutMaxFailures of the accounts that count passwords too (0 on the others)
SHORT = 60  # seconds: zimbraPasswordLockoutDuration or zimbraPasswordLockoutFailureLifetime, where a case wants them
LOCK_ATTRS = ("zimbraAccountStatus", "zimbraTwoFactorAuthLockoutFailureTime", "zimbraPasswordLockoutFailureTime",
              "zimbraPasswordLockoutLockedTime")
below = []  # (way, fault) of each wrong code sent under the threshold, for P2
SASLAUTHD_CONF = "/opt/zimbra/conf/saslauthd.conf"
MTA_URL = []  # (port, path) of the URL saslauthd posts the MTA's AuthRequest to, read once


class Broken(Exception):
    """The case could not be set up: its line says HARNESS and proves nothing either way."""


class Lock:
    """An account's lockout state, read in LDAP."""

    def __init__(self, name):
        v = attrs(name, *LOCK_ATTRS)
        self.status = (v.get("zimbraAccountStatus") or ["?"])[0]
        self.codes = len(v.get("zimbraTwoFactorAuthLockoutFailureTime", []))
        self.passwords = len(v.get("zimbraPasswordLockoutFailureTime", []))
        self.locked = bool(v.get("zimbraPasswordLockoutLockedTime"))

    def __str__(self):
        return "%s, codes %d, passwords %d%s" % (self.status, self.codes, self.passwords,
                                                ", LockedTime set" if self.locked else "")

    def clear(self):
        return self.status == "active" and not (self.codes or self.passwords or self.locked)


class POP3S(poplib.POP3_SSL):
    """POP3S on 127.0.0.1, under the server's name."""

    def _create_socket(self, timeout):
        sock = socket.create_connection(("127.0.0.1", self.port), timeout)
        return self.context.wrap_socket(sock, server_hostname=H)


def pop_login(name, password):
    try:
        p = POP3S(H, 995, timeout=30, context=TLS)
    except (OSError, poplib.error_proto) as e:
        return "connection: %s" % str(e)[:100]
    try:
        p.user(name)
        p.pass_(password)
        p.quit()
        return None
    except poplib.error_proto as e:
        return "refused (%s)" % str(e)[:80]


def mta_url():
    """The port and path of zimbra_url's first URL in saslauthd.conf, where saslauthd posts the MTA's AuthRequest; its
    host is this server, reached on 127.0.0.1. A case that needs it says HARNESS when the line cannot be read."""
    if not MTA_URL:
        rc, conf = sudo("cat", SASLAUTHD_CONF)
        m = re.search(r"^zimbra_url:\s*https://[^/:\s]+(?::(\d+))?(/\S*)", conf, re.M) if rc == 0 else None
        if not m:
            raise Broken("zimbra_url of %s unreadable: %s" % (
                SASLAUTHD_CONF, "no https URL" if rc == 0 else scrub(conf).strip()[-120:]))
        MTA_URL.append((int(m.group(1) or 443), m.group(2)))
    return MTA_URL[0]


def auth(name, password=None, code=None, token=None, admin=False, port=None, path=None):
    """An AuthRequest: the account's on 443, the administrator's on 7071 (admin), or on another port and path."""
    payload = {"account": {"by": "name", "_content": name}}
    if password is not None:
        payload["password"] = el(password)
    if token:
        payload["authToken"] = {"_content": token, "verifyAccount": "1"}
    if code:
        payload["twoFactorCode"] = el(code)
    if admin:
        return soap("AuthRequest", payload, ns="urn:zimbraAdmin", port=port or 7071, path="/service/admin/soap")
    return soap("AuthRequest", payload, port=port or 443, path=path or "/service/soap")


def mta_login(name, password):
    """An AuthRequest as saslauthd sends it for the MTA (urn:zimbraAccount, on zimbra_url's port and path): None when a
    session came back."""
    port, path = mta_url()
    res, code, why = auth(name, password, port=port, path=path)
    if code:
        return fault(code, why)
    return None if first(res, "authToken") and not needs_second_factor(res) else "no session"


def eas_login(name, password):
    """OPTIONS on /Microsoft-Server-ActiveSync with these credentials, through the proxy: None on HTTP 200."""
    basic = base64.b64encode(("%s:%s" % (name, password)).encode()).decode()
    try:
        status, _, _ = request(H, "127.0.0.1", "/Microsoft-Server-ActiveSync", "OPTIONS",
                               {"Authorization": "Basic " + basic}, tls=TLS, timeout=120)
    except OSError as e:
        return "connection: %s" % str(e)[:100]
    return None if status == 200 else "HTTP %d" % status


def way(admin, port=None):
    return str(port or (7071 if admin else 443))


def lock_account(letter, admin=False, enroll=True, **policy):
    """A test account under the lockout: CODES wrong codes lock it, passwords count only where policy says so. A
    delegated administrator with admin, for 7071 and 9071. (name, password, secret or None, session or None)."""
    values = {"zimbraPasswordLockoutEnabled": "TRUE", "zimbraPasswordLockoutMaxFailures": "0",
              "zimbraTwoFactorAuthLockoutMaxFailures": str(CODES)}
    values.update(policy)
    if admin:
        values["zimbraIsDelegatedAdminAccount"] = "TRUE"
    try:
        name, password = account("v" + letter, *("%s %s" % kv for kv in values.items()))
    except SystemExit as e:
        raise Broken(str(e))
    if not enroll:
        return name, password, None, None
    try:
        secret, _, session = enable_app(name, password)
    except RuntimeError as e:
        raise Broken("enrollment: %s" % e)
    return name, password, secret, session


def app_password(session):
    res, code, why = soap("CreateAppSpecificPasswordRequest", {"appName": "essai-verrou"}, session)
    if not (res and first(res, "pw")):
        raise Broken("application password: " + (fault(code, why) if code else "none"))
    return first(res, "pw")


def provisional(name, password, admin=False, port=None):
    """The provisional token the right password gives on this way."""
    res, code, why = auth(name, password, admin=admin, port=port)
    if code or not needs_second_factor(res) or not first(res, "authToken"):
        raise Broken("right password on %s: %s" % (way(admin, port), fault(code, why) if code else
                                                   "no second factor asked"))
    return first(res, "authToken")


def wrong_codes(name, secret, n, admin=False, token=None, password=None, together=False):
    """n wrong codes: all on this provisional token, or each after the right password, or with it in the same
    request (together). Their fault codes, "SESSION" where one came back."""
    faults = []
    for _ in range(n):
        if together:
            code = auth(name, password, code=wrong_totp(secret), admin=admin)[1]
        else:
            code = auth(name, code=wrong_totp(secret), token=token or provisional(name, password, admin),
                        admin=admin)[1]
        faults.append(code or "SESSION")
    return faults


def wrong_passwords(name, n, admin=False):
    return [auth(name, "X" + secrets.token_hex(16), admin=admin)[1] or "SESSION" for _ in range(n)]


def locked(name, secret, admin=False, token=None, password=None):
    """CODES wrong codes on one provisional token; Broken unless the account is then in lockout."""
    wrong_codes(name, secret, CODES, admin, token=token or provisional(name, password, admin))
    state = Lock(name)
    if state.status != "lockout":
        raise Broken("%d wrong codes on one token: %s" % (CODES, state))
    return state


def unlock(name, ldap):
    """zmprov ma … zimbraAccountStatus active through mailboxd, or in LDAP (-l) then zmprov fc account."""
    if ldap:
        rc, out = zm(["zmprov", "-l"], stdin="ma %s zimbraAccountStatus active\n" % name)
        if rc == 0 and "ERROR" not in out:
            rc, out = zmprov("fc account %s\n" % name)
    else:
        rc, out = zmprov("ma %s zimbraAccountStatus active\n" % name)
    if rc != 0 or "ERROR" in out:
        raise Broken("zmprov%s ma: code %d, %s" % (" -l" if ldap else "", rc, scrub(out)))


def p1(admin, how):
    """P1: CODES wrong codes in a row lock the account. The accounts of one token count passwords too, at
    PASSWORDS: they also give P14's codes alone."""
    title = {"avant": "the right password before each code", "jeton": "on a single provisional token",
             "requete": "the password and the code in the same request"}[how]
    policy = {"zimbraPasswordLockoutMaxFailures": str(PASSWORDS)} if how == "jeton" else {}
    name, password, secret, _ = lock_account("1%s%s" % (how[0], way(admin)[0]), admin, **policy)
    token = provisional(name, password, admin) if how == "jeton" else None
    faults = wrong_codes(name, secret, CODES, admin, token=token, password=password, together=how == "requete")
    below.extend((way(admin), f) for f in faults[:CODES - 1])
    state = Lock(name)
    note("8 P1 %s, %s" % (way(admin), title), state.status == "lockout",
         "%d wrong codes (%s): %s" % (CODES, ", ".join(faults), state))
    if how == "jeton":
        note("8 P14 %s, codes alone" % way(admin),state.status == "lockout" and state.passwords == 0, str(state))


def p3():
    """P3: the right password leaves the code count as it is, on 443 and on 7071."""
    name, password, secret, _ = lock_account("3", admin=True)
    for admin in (False, True):
        if Lock(name).codes == 0:
            wrong_codes(name, secret, 1, admin, password=password)
        before = Lock(name)
        provisional(name, password, admin)
        after = Lock(name)
        note("8 P3 %s, the right password and the wrong codes counted" % way(admin),
             after.status == "active" and after.codes == before.codes > 0, "before: %s; after: %s" % (before, after))


def p4(admin):
    """P4: a right code empties the count. On 7071, all on one provisional token; on 443, whose right code ends its
    token, the third group on a token of the right password."""
    name, password, secret, _ = lock_account("4" + way(admin)[0], admin)
    token = provisional(name, password, admin)
    below.extend((way(admin), f) for f in wrong_codes(name, secret, CODES - 1, admin, token=token))
    res, code, why = auth(name, code=fresh_totp(secret), token=token, admin=admin)
    right = Lock(name)
    if not admin:
        token = provisional(name, password)
    last = wrong_codes(name, secret, CODES - 1, admin, token=token)
    state = Lock(name)
    then = ", on one token" if admin else ", the password before"
    note("8 P4 %s, %d wrong, the right code, %d wrong%s" % (way(admin), CODES - 1, CODES - 1, then),
         not code and state.status == "active" and state.codes == CODES - 1,
         "right code %s, then: %s; end (%s): %s" % (fault(code, why) if code else "accepted", right, ", ".join(last),
                                                    state))


def p5():
    """P5: with zimbraPasswordLockoutMaxFailures at 0, wrong passwords on 7071 lock nothing and record nothing."""
    name, _, _, _ = lock_account("5", admin=True, enroll=False)
    faults = wrong_passwords(name, PASSWORDS + 1, admin=True)
    state = Lock(name)
    note("8 P5 7071, password threshold at 0", "SESSION" not in faults and state.status == "active"
         and state.passwords == 0, "%d wrong passwords: %s" % (len(faults), state))


def app_ways(case):
    """The ways an application password signs in: IMAP, POP, the MTA's (named by zimbra_url's port), and EAS when
    fluid-ng-eas is installed (else said). Without a readable zimbra_url, the case says HARNESS."""
    ways = [("IMAP", imap_login), ("POP", pop_login), (str(mta_url()[0]), mta_login)]
    if sh(["dpkg-query", "-W", "-f=${Status}", "fluid-ng-eas"])[1].startswith("install ok installed"):
        ways.append(("EAS", eas_login))
    else:
        say("%s EAS: fluid-ng-eas is not installed, not applicable" % case)
    return ways


def p6():
    """P6: an application password on IMAP, POP, the MTA's port and EAS leaves the code count as it is; wrong ones on
    IMAP lock nothing."""
    name, password, secret, session = lock_account("6")
    app = app_password(session)
    ways = app_ways("P6")
    for label, login_with in ways:
        if Lock(name).codes == 0:
            wrong_codes(name, secret, 1, password=password)
        before = Lock(name)
        refused = login_with(name, app)
        after = Lock(name)
        note("8 P6 %s, the application password" % label, refused is None and after.status == "active"
             and after.codes == before.codes > 0,
             "%s; before: %s; after: %s" % (refused or "accepted", before, after))
    before = Lock(name)
    refused = [imap_login(name, "X" + secrets.token_hex(16)) for _ in range(CODES)]
    after = Lock(name)
    note("8 P6 IMAP, wrong application passwords", all(refused) and after.status == "active"
         and after.codes == before.codes, "%d refused; before: %s; after: %s" % (
             sum(map(bool, refused)), before, after))


def p7():
    """P7: a locked account is refused everywhere: 7071, 9071, 443 with the right password and the right code, IMAP,
    POP, the MTA's port and EAS (when installed) with an application password. Each way is seen open on the same
    account before the lock; a way closed before it (9071 kept to the console) proves nothing and says so."""
    name, password, secret, session = lock_account("7", admin=True)
    app = app_password(session)
    soap_ways = [(way(True), {"admin": True}), (way(True, 9071), {"admin": True, "port": 9071}), (way(False), {})]
    apps = app_ways("P7")
    closed = []
    for label, kw in soap_ways:
        res, code, why = auth(name, password, **kw)
        if code or not needs_second_factor(res):
            closed.append((label, fault(code, why) if code else "no second factor asked"))
    for label, login_with in apps:
        why = login_with(name, app)
        if why:
            closed.append((label, why))
    blind = [c for c in closed if c[0] != "9071"]
    state = locked(name, secret, True, password=password)
    said, opened = [], []
    for label, kw in soap_ways:
        if label in dict(closed):
            continue
        res, code, why = auth(name, password, **kw)
        if not code and needs_second_factor(res):
            res, code, why = auth(name, code=fresh_totp(secret), token=first(res, "authToken"), **kw)
        if code:
            said.append("%s %s" % (label, code))
        else:
            opened.append(label)
    for label, login_with in apps:
        if label in dict(closed):
            continue
        why = login_with(name, app)
        if why:
            said.append("%s refused" % label)
        else:
            opened.append(label)
    note("8 P7 locked account, refused everywhere", not blind and not opened,
         "%s; %s%s%s" % (state, ", ".join(said), "; OPEN: " + ", ".join(opened) if opened else "",
                         "; closed before the lock: " + ", ".join("%s (%s)" % c for c in closed) if closed else ""))


def p8(ldap):
    """P8: zmprov ma (through mailboxd), or zmprov -l ma then zmprov fc account: active, the three attributes empty;
    then one wrong code on 7071, on the provisional token of before the lock, leaves the account active."""
    how = "zmprov -l ma and fc account" if ldap else "zmprov ma"
    name, password, secret, _ = lock_account("8" + ("l" if ldap else "m"), admin=True)
    token = provisional(name, password, True)
    before = locked(name, secret, True, token=token)
    unlock(name, ldap)
    state = Lock(name)
    note("8 P8 %s, status and counters" % how, state.clear(), "locked: %s; after: %s" % (before, state))
    code = auth(name, code=wrong_totp(secret), token=token, admin=True)[1] or "SESSION"
    after = Lock(name)
    note("8 P8 %s, then a wrong code on the earlier token (7071)" % how, after.status == "active" and after.codes == 1,
         "%s: %s" % (code, after))


def p9_unlocked(ldap):
    """P9, its two variants: the lock lifted by zmprov ma, or zmprov -l ma and fc account, then (iv) on 443."""
    how = "zmprov -l ma and fc account" if ldap else "zmprov ma"
    name, password, secret, _ = lock_account("9" + ("l" if ldap else "m"))
    token = provisional(name, password)
    before = locked(name, secret, token=token)
    unlock(name, ldap)
    code = auth(name, code=wrong_totp(secret), token=token)[1] or "SESSION"
    after = Lock(name)
    note("8 P9 %s, then the earlier token and a wrong code (443)" % how, after.status == "active" and after.codes == 1,
         "locked: %s; %s: %s" % (before, code, after))


def p9_start():
    """P9: an administrator locked by codes on 443, its lockout lasting SHORT seconds; the rest waits (p9_end)."""
    name, password, secret, _ = lock_account("9w", admin=True, zimbraPasswordLockoutDuration="%ds" % SHORT)
    token = provisional(name, password)
    return {"name": name, "password": password, "secret": secret, "token": token,
            "locked": locked(name, secret, token=token), "at": time.time()}


def p9_end(s):
    """P9 (i) to (iv), once the lockout has run out."""
    name, password, secret, token = s["name"], s["password"], s["secret"], s["token"]
    time.sleep(max(0, s["at"] + SHORT + 5 - time.time()))
    res, code, why = auth(name, code=fresh_totp(secret), token=token)
    state = Lock(name)
    note("8 P9 (i) lockout expired, status lockout: the earlier token and the right code (443)",
         code == "account.AUTH_FAILED" and state.status == "lockout" and state.codes == s["locked"].codes,
         "%s; %s" % (code or "SESSION", state))
    res, code, why = auth(name, password, admin=True)
    state = Lock(name)
    note("8 P9 (ii) lockout expired, status lockout: the right password (7071)",
         bool(code) and state.status == "lockout",
         "%s; %s" % (code or "accepted", state))
    # The status and both counts are read after the password, then after the code: the password alone empties them.
    res, code, why = auth(name, password)
    after_password, session = Lock(name), None
    if not code and needs_second_factor(res):
        res, code, why = auth(name, code=fresh_totp(secret), token=first(res, "authToken"))
        session = None if code else first(res, "authToken")
    state = Lock(name)
    note("8 P9 (iii) login through the webmail (443)", bool(session) and after_password.clear() and state.clear(),
         "after the password: %s; %s: %s" % (after_password, "session" if session else fault(code, why)
                                             if code else "no second factor asked", state))
    code = auth(name, code=wrong_totp(secret), token=token)[1] or "SESSION"
    state = Lock(name)
    note("8 P9 (iv) the earlier token and a wrong code (443)", state.status == "active" and state.codes == 1,
         "%s: %s" % (code, state))


def p10_start():
    """P10: CODES-1 wrong codes on an account whose failures last SHORT seconds; the last one waits (p10_end)."""
    name, password, secret, _ = lock_account("10", zimbraPasswordLockoutFailureLifetime="%ds" % SHORT)
    token = provisional(name, password)
    wrong_codes(name, secret, CODES - 1, token=token)
    return {"name": name, "secret": secret, "token": token, "before": Lock(name), "at": time.time()}


def p10_end(s):
    time.sleep(max(0, s["at"] + SHORT + 5 - time.time()))
    code = auth(s["name"], code=wrong_totp(s["secret"]), token=s["token"])[1] or "SESSION"
    state = Lock(s["name"])
    note("8 P10 wrong codes older than the lifetime (443)", state.status == "active" and code == TFA_FAILED,
         "%d wrong: %s; %d s later, one wrong (%s): %s" % (CODES - 1, s["before"], time.time() - s["at"], code,
                                                          state))


def p11():
    """P11: with zimbraTwoFactorAuthLockoutMaxFailures at 0, wrong codes lock nothing."""
    name, password, secret, _ = lock_account("11", zimbraTwoFactorAuthLockoutMaxFailures="0")
    faults = wrong_codes(name, secret, CODES + 1, token=provisional(name, password))
    state = Lock(name)
    note("8 P11 code threshold at 0 (443)", state.status == "active" and "SESSION" not in faults,
         "%d wrong codes: %s" % (len(faults), state))


def p12():
    """P12: an account without the second factor, PASSWORDS wrong passwords to lock it: the right password empties
    their count, PASSWORDS wrong ones lock it."""
    name, password, _, _ = lock_account("12", enroll=False, zimbraPasswordLockoutMaxFailures=str(PASSWORDS))
    wrong_passwords(name, PASSWORDS - 1)
    first_group = Lock(name)
    res, code, why = auth(name, password)
    right = Lock(name)
    wrong_passwords(name, PASSWORDS)
    state = Lock(name)
    note("8 P12 account without a second factor (443)", first_group.passwords == PASSWORDS - 1 and not code
         and not needs_second_factor(res) and right.clear() and state.status == "lockout",
         "%d wrong: %s; the right one (%s): %s; %d wrong: %s" % (PASSWORDS - 1, first_group, code or "session", right,
                                                                PASSWORDS, state))


def p14(admin):
    """P14 (1), (2a) and (2b): both counters on one account, each under its own threshold."""
    name, password, secret, _ = lock_account("14" + way(admin)[0], admin,
                                             zimbraPasswordLockoutMaxFailures=str(PASSWORDS))
    token = provisional(name, password, admin)
    below.extend((way(admin), f) for f in wrong_codes(name, secret, CODES - 1, admin, token=token))
    codes_only = Lock(name)
    wrong_passwords(name, PASSWORDS - 1, admin)
    both = Lock(name)
    note("8 P14 %s (1) and (2a), %d wrong codes then %d wrong passwords" % (way(admin), CODES - 1, PASSWORDS - 1),
         codes_only.passwords == 0 and codes_only.codes == CODES - 1 and both.status == "active"
         and both.codes == CODES - 1 and both.passwords == PASSWORDS - 1,
         "after the codes: %s; after the passwords: %s" % (codes_only, both))
    token = provisional(name, password, admin)
    right = Lock(name)
    code = auth(name, code=wrong_totp(secret), token=token, admin=admin)[1] or "SESSION"
    state = Lock(name)
    note("8 P14 %s (2b), the right password, then a wrong code" % way(admin),
         right.passwords == 0 and right.codes == CODES - 1 and state.status == "lockout",
         "after the password: %s; after the code (%s): %s" % (right, code, state))


def p14_passwords(admin):
    """P14: PASSWORDS wrong passwords alone lock the account, its code count untouched."""
    name, _, _, _ = lock_account("14p" + way(admin)[0], admin, zimbraPasswordLockoutMaxFailures=str(PASSWORDS))
    faults = wrong_passwords(name, PASSWORDS, admin)
    state = Lock(name)
    note("8 P14 %s, passwords alone" % way(admin), "SESSION" not in faults and state.status == "lockout"
         and state.codes == 0, "%d wrong passwords: %s" % (PASSWORDS, state))


def guarded(label, run, *args):
    """One case; a case the harness could not set up, or that broke, says HARNESS."""
    try:
        return run(*args)
    except Broken as e:
        harness("8 " + label, str(e))
    except Exception as e:  # a broken case proves nothing, and the others still run
        harness("8 " + label, "%s: %s" % (type(e).__name__, scrub(str(e))))


def step8():
    print("\n== 8. Lockout: wrong codes and wrong passwords, code threshold at %d" % CODES)
    ensure_package_mode()
    below.clear()
    # P9 and P10 wait SHORT seconds: they start first, and end after the other cases.
    p9 = guarded("P9 (i) to (iv)", p9_start)
    p10 = guarded("P10", p10_start)
    for admin in (False, True):
        for how in ("avant", "jeton", "requete"):
            guarded("P1 %s, %s" % (way(admin), how), p1, admin, how)
    guarded("P3", p3)
    for admin in (True, False):
        guarded("P4 %s" % way(admin), p4, admin)
    guarded("P5", p5)
    guarded("P6", p6)
    guarded("P7", p7)
    for ldap in (False, True):
        guarded("P8 %s" % ("zmprov -l ma" if ldap else "zmprov ma"), p8, ldap)
        guarded("P9 %s" % ("zmprov -l ma" if ldap else "zmprov ma"), p9_unlocked, ldap)
    guarded("P11", p11)
    guarded("P12", p12)
    for admin in (False, True):
        guarded("P14 %s" % way(admin), p14, admin)
        guarded("P14 %s, passwords alone" % way(admin), p14_passwords, admin)
    if p9:
        guarded("P9 (i) to (iv)", p9_end, p9)
    if p10:
        guarded("P10", p10_end, p10)
    others = ["%s %s" % pair for pair in below if pair[1] != TFA_FAILED]
    note("8 P2 under the threshold, each wrong code returns " + TFA_FAILED, bool(below) and not others,
         "%d wrong codes (443: %d, 7071: %d)%s" % (len(below), sum(w == "443" for w, _ in below),
                                                  sum(w == "7071" for w, _ in below),
                                                  "; others: " + ", ".join(others) if others else ""))


def before_upgrade(path):
    """An account enrolled before an upgrade, kept with its class of service; its secrets go to path (0600)."""
    global COS_ID
    print("\n== Before the upgrade: an enrolled account, kept")
    if os.path.exists(path):
        raise SystemExit("%s already exists: an enrollment awaits --apres-maj" % path)
    create_cos()
    name, password = account("maj")
    try:
        secret, scratch, session = enable_app(name, password)
    except RuntimeError as e:
        note("before: enrollment", False, str(e))
        return
    res, code, why = soap("CreateAppSpecificPasswordRequest", {"appName": "essai-maj"}, session)
    app_password = first(res, "pw") if res else None
    note("before: enrollment", bool(secret and scratch and app_password),
         "secret, %d scratch codes, application password %s" % (
             len(scratch), "created" if app_password else "refused: " + fault(code, why)))
    token, why = login_2fa(name, password, lambda: fresh_totp(secret))
    note("before: login with TOTP", bool(token) and whoami(token) == name, why or "full token, GetInfo returns the account")
    imap_app = imap_login(name, app_password) if app_password else "no application password"
    note("before: application password on IMAP", imap_app is None, imap_app or "IMAPS login accepted")
    if not all(results):
        return  # nothing to compare after: cleanup deletes the account and the class of service
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump({"compte": name, "mot_de_passe": password, "secret": secret, "secours": scratch,
                   "application": app_password, "cos": COS}, f)
    print("account %s kept, secrets in %s" % (name, path))
    # They must outlive this run: cleanup leaves them.
    accounts.clear()
    COS_ID = None


def after_upgrade(path):
    """The account of --avant-maj, after the upgrade: same secret, scratch code, application password."""
    global COS, COS_ID
    print("\n== After the upgrade: the account enrolled before")
    with open(path) as f:
        s = json.load(f)
    name, password, secret = s["compte"], s["mot_de_passe"], s["secret"]
    accounts[name] = password
    COS, COS_ID = s["cos"], "kept"
    enabled = attrs(name, "zimbraTwoFactorAuthEnabled").get("zimbraTwoFactorAuthEnabled") == ["TRUE"]
    note("after: zimbraTwoFactorAuthEnabled", enabled, "TRUE" if enabled else "LOST")
    res, code, why = login(name, password)
    alone = code is None and not needs_second_factor(res)
    note("after: the password alone is not enough", code is None and needs_second_factor(res),
         "second factor asked" if not alone else "FULL TOKEN for the password alone: extension missing?")
    token, why = login_2fa(name, password, lambda: fresh_totp(secret))
    note("after: login with the earlier secret", bool(token) and whoami(token) == name, why or "TOTP accepted, GetInfo returns the account")
    scratch = s["secours"][0]
    token, why = login_2fa(name, password, lambda: scratch)
    note("after: earlier scratch code", bool(token), why or "accepted")
    token, why = login_2fa(name, password, lambda: wrong_totp(secret))
    note("after: wrong code", token is None and (why or "").startswith("second factor"), why or "ACCEPTED")
    imap_app = imap_login(name, s["application"])
    note("after: earlier application password on IMAP", imap_app is None, imap_app or "IMAPS login accepted")
    imap_main = imap_login(name, password)
    note("after: main password refused on IMAP", imap_main is not None and imap_main.startswith("refused"),
         imap_main or "ACCEPTED despite two-factor authentication")
    if all(results):
        os.remove(path)
    else:
        print("FAIL: account %s, class of service %s and %s kept for investigation" % (name, COS, path))
        accounts.clear()
        COS_ID = None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--vm-jetable", action="store_true", help="required: the VM is throwaway")
    ap.add_argument("--paquet", help="fluid-ng-2fa_<version>_all.deb (points 1 and 7)")
    ap.add_argument("--temoin", help="jar without the fix: point 5 runs with it first")
    ap.add_argument("--points", default="1,2,3,5,6,7")
    ap.add_argument("--avant-maj", metavar="STATE", help="enrolls an account kept for an upgrade; STATE receives its secrets")
    ap.add_argument("--apres-maj", metavar="STATE", help="checks that account after the upgrade, then deletes it")
    args = ap.parse_args()
    if not args.vm_jetable:
        raise SystemExit("run on a throwaway VM only, with --vm-jetable")
    if args.avant_maj or args.apres_maj:
        if args.avant_maj and args.apres_maj:
            raise SystemExit("--avant-maj or --apres-maj, not both")
        init()
        print("server %s, domain %s, run %s; TOTP %s, %d digits, %d s" % (H, DOMAIN, RUN, HASH().name.upper(), DIGITS, STEP))
        try:
            if args.avant_maj:
                before_upgrade(args.avant_maj)
            else:
                after_upgrade(args.apres_maj)
        finally:
            cleanup()
        print("\nfluid-ng-2fa and upgrade: %d OK, %d FAIL" % (results.count(True), results.count(False)))
        return 0 if results and all(results) else 1
    points = set(args.points.split(","))
    if points & {"1", "7"} and not args.paquet:
        raise SystemExit("--paquet missing (points 1 and 7)")
    init()
    print("server %s, domain %s, run %s; TOTP %s, %d digits, %d s; points %s%s" % (
        H, DOMAIN, RUN, HASH().name.upper(), DIGITS, STEP, ",".join(sorted(points)),
        "; control %s" % os.path.basename(args.temoin) if args.temoin else ""))
    try:
        if "1" in points:
            step1(args.paquet)
        if "2" in points:
            step2()
        if points & {"3", "5", "6", "8"}:
            create_cos()
        if "3" in points:
            step3()
        if "5" in points:
            mailbox, _ = account("boite")
            step5(args.temoin, mailbox)
        if "6" in points:
            step6()
        if "7" in points:
            step7(args.paquet)
        if "8" in points:
            step8()
    finally:
        cleanup()
    print("\nfluid-ng-2fa on a real Zimbra: %d OK, %d FAIL%s" % (results.count(True), results.count(False),
                                                             ", %d HARNESS" % len(harnessed) if harnessed else ""))
    return 0 if results and all(results) and not harnessed else 1


if __name__ == "__main__":
    sys.exit(main())
