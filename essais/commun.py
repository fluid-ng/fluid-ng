"""Shared pieces of the fluid-ng test suites: registry, results, TLS, HTTP and SOAP.

Standard library only: the suites run on a freshly installed server and on any machine next to
it, with nothing to install. Nothing secret is ever printed: passwords are drawn here, travel by
stdin or in request bodies, and results only say what was seen.
"""

import argparse
import http.client
import json
import socket
import ssl
import sys
import time

PASS, FAIL, WARN, SKIP = "OK", "ÉCHEC", "ALERTE", "SAUTÉ"


class Skip(Exception):
    """The test does not apply here."""


class Fail(Exception):
    """The test proves a defect."""


class Warn(Exception):
    """Worth a look, without proving a defect."""


class Suite:
    """Tests registered in order, run in order, reported in text and in JSON."""

    def __init__(self, name):
        self.name, self.tests, self.results = name, [], []

    def test(self, ident, group, title, attack=None):
        def register(f):
            self.tests.append({"id": ident, "group": group, "title": title, "attack": attack, "run": f})
            return f
        return register

    def run(self, ctx, only=None):
        for t in self.tests:
            if only and t["group"] not in only and t["id"] not in only:
                continue
            start = time.monotonic()
            try:
                detail, status = t["run"](ctx) or "", PASS
            except Skip as e:
                detail, status = str(e), SKIP
            except Warn as e:
                detail, status = str(e), WARN
            except Fail as e:
                detail, status = str(e), FAIL
            except Exception as e:  # a test that breaks is a failure, never a silent pass
                detail, status = "erreur de l'essai : %s: %s" % (type(e).__name__, e), FAIL
            r = {"id": t["id"], "group": t["group"], "title": t["title"], "attack": t["attack"],
                 "status": status, "detail": detail, "seconds": round(time.monotonic() - start, 1)}
            self.results.append(r)
            print("%-7s %-5s %s%s" % (status, t["id"], t["title"], " — " + detail if detail else ""), flush=True)
        return self.results

    def report(self, path=None, extra=None):
        counts = {s: sum(1 for r in self.results if r["status"] == s) for s in (PASS, FAIL, WARN, SKIP)}
        print("\n%s : %s" % (self.name, ", ".join("%d %s" % (n, s) for s, n in counts.items())))
        if path:
            with open(path, "w", encoding="utf-8") as f:
                json.dump({"suite": self.name, "date": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "counts": counts,
                           "results": self.results, **(extra or {})}, f, ensure_ascii=False, indent=1)
        return 1 if counts[FAIL] else 0


def tls_context(ca_file=None, verify=True):
    """Checks certificates against the system's authorities and, if given, Zimbra's own CA."""
    ctx = ssl.create_default_context()
    if ca_file:
        ctx.load_verify_locations(cafile=ca_file)
    if not verify:
        ctx.check_hostname, ctx.verify_mode = False, ssl.CERT_NONE
    return ctx


class Connection(http.client.HTTPSConnection):
    """HTTPS to an address, under a name: the name goes into SNI, the Host header and the
    certificate check, whatever the local resolver says about it."""

    def __init__(self, name, address, port=443, context=None, timeout=30):
        super().__init__(name, port, context=context, timeout=timeout)
        self.address = address

    def connect(self):
        sock = socket.create_connection((self.address, self.port), self.timeout)
        self.sock = self._context.wrap_socket(sock, server_hostname=self.host)


class PlainConnection(http.client.HTTPConnection):
    def __init__(self, name, address, port=80, timeout=30):
        super().__init__(name, port, timeout=timeout)
        self.address = address

    def connect(self):
        self.sock = socket.create_connection((self.address, self.port), self.timeout)


def request(name, address, path, method="GET", headers=None, body=None, port=443, tls=None, timeout=30):
    """One request, no redirect followed. Returns (status, headers, body bytes)."""
    if tls is False:
        conn = PlainConnection(name, address, port, timeout)
    else:
        conn = Connection(name, address, port, tls, timeout)
    try:
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
            headers = {"Content-Type": "application/json", **(headers or {})}
        conn.request(method, path, body=body, headers=headers or {})
        res = conn.getresponse()
        return res.status, {k.lower(): v for k, v in res.getheaders()}, res.read(4 << 20)
    finally:
        conn.close()


def soap(name, address, tls, request_name, namespace, payload, token=None, headers=None):
    """A SOAP call in JSON through the proxy. Returns (body of the response, or None, fault text)."""
    envelope = {"Body": {request_name: {"_jsns": namespace, **payload}}}
    if token:
        envelope["Header"] = {"context": {"_jsns": "urn:zimbra", "authToken": token}}
    status, _, raw = request(name, address, "/service/soap", "POST", headers, envelope, tls=tls)
    try:
        doc = json.loads(raw)
    except ValueError:
        return None, "HTTP %d, réponse illisible" % status
    body = doc.get("Body", {})
    if "Fault" in body:
        return None, body["Fault"].get("Reason", {}).get("Text", "faute SOAP")
    return body.get(request_name.replace("Request", "Response")), None


def auth_token(name, address, tls, account, password, headers=None):
    response, fault = soap(name, address, tls, "AuthRequest", "urn:zimbraAccount",
                           {"account": {"by": "name", "_content": account}, "password": {"_content": password}},
                           headers=headers)
    if fault:
        return None, fault
    return response["authToken"][0]["_content"], None


def resolve(name):
    try:
        return socket.gethostbyname(name)
    except OSError:
        return None


# The state of the administration console as the installer's OPEN_CONSOLE says it, in the suites' words: closed to the
# world (non), /ngadmin alone open to it (ngadmin), the whole console open to it (tout).
CONSOLE_MODES = {"non": "non", "no": "non", "ngadmin": "ngadmin", "tout": "tout", "all": "tout"}


def console_mode(value):
    """--console-ouverte, for argparse: non, ngadmin or tout, and their English synonyms."""
    mode = CONSOLE_MODES.get(value.strip().lower())
    if not mode:
        raise argparse.ArgumentTypeError("non, ngadmin ou tout (ou no, ngadmin, all), pas %r" % value)
    return mode

def fatal(message):
    print("erreur : " + message, file=sys.stderr)
    sys.exit(2)
