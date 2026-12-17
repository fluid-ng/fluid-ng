#!/usr/bin/env python3
"""VM test of zm-mailbox 0030: an external data source does not reach an internal address.

Run it on a test GA (never published). It is played twice: on the GA WITHOUT the fix (control: both cases see
the connection) and on the GA WITH it (the first case is refused, the second gets through). Nothing leaves the
machine: the target is a port that the test itself listens on at 127.0.0.1.

  python3 source-donnees-reseau.py

Two cases, the same TCP listener on 127.0.0.1:<free port>, an IMAP TestDataSource to that port:
  1. empty whitelist (default): with 0030, refused ("host not allowed"), no connection; without, connection seen;
  2. whitelist filled (127.0.0.0/8) then reloaded: connection seen in both cases - the exception works.
"""
import http.client
import json
import os
import re
import secrets
import socket
import ssl
import subprocess
import sys
import threading
import time

RUN = secrets.token_hex(3)
DOMAIN = "essai-ssrf-%s.test" % RUN
ACCOUNT = "src@%s" % DOMAIN
PASSWORD = secrets.token_hex(24)
WHITELIST = "zimbra_data_source_target_whitelist"
SOAP = None
CA_FILE = "/tmp/ssrf-ca-%s.pem" % RUN


def zm(cmd, timeout=120):
    return subprocess.run(["sudo", "-u", "zimbra", "-i"] + cmd, capture_output=True, text=True, timeout=timeout)


def root(cmd, timeout=60):
    return subprocess.run(["sudo", "-n"] + cmd, capture_output=True, text=True, timeout=timeout)


def discover():
    global SOAP
    host = [l.strip() for l in zm(["zmhostname"]).stdout.splitlines() if l.strip()][-1]
    out = zm(["zmprov", "gs", host, "zimbraMailMode", "zimbraMailSSLPort", "zimbraMailPort"]).stdout
    a = dict(re.findall(r"^(zimbra\w+): (.*)$", out, re.M))
    if a.get("zimbraMailMode", "https") == "http":
        SOAP = "http://127.0.0.1:%s/service/soap" % a.get("zimbraMailPort", "8080")
    else:
        SOAP = "https://127.0.0.1:%s/service/soap" % a.get("zimbraMailSSLPort", "8443")
    pem = root(["cat", "/opt/zimbra/conf/ca/ca.pem"]).stdout
    fd = os.open(CA_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, pem.encode())
    os.close(fd)


def soap(name, body, token=None, ns="urn:zimbraAccount", timeout=40):
    host_port, rest = SOAP.split("://", 1)[1].split("/", 1)
    hostname, port = host_port.split(":")
    header = {"_jsns": "urn:zimbra"}
    if token:
        header["authToken"] = {"_content": token}
    env = {"Header": {"context": header}, "Body": {name + "Request": dict(body, _jsns=ns)}}
    if SOAP.startswith("https"):
        ctx = ssl.create_default_context(cafile=CA_FILE)
        ctx.check_hostname = False
        conn = http.client.HTTPSConnection(hostname, int(port), context=ctx, timeout=timeout)
    else:
        conn = http.client.HTTPConnection(hostname, int(port), timeout=timeout)
    try:
        conn.request("POST", "/" + rest, json.dumps(env).encode(), {"Content-Type": "application/json"})
        r = conn.getresponse()
        return r.status, json.loads(r.read() or b"{}").get("Body", {})
    finally:
        conn.close()


def fault_code(body):
    fault = body.get("Fault", {})
    code = ((fault.get("Detail") or {}).get("Error") or {}).get("Code")
    if isinstance(code, dict):
        code = code.get("_content", "")
    reason = (fault.get("Reason") or {}).get("Text")
    if isinstance(reason, dict):
        reason = reason.get("_content", "")
    return str(code or reason or "")


def set_whitelist(value):
    zm(["zmlocalconfig", "-e", "%s=%s" % (WHITELIST, value)])
    zm(["zmsoap", "-z", "-t", "admin", "ReloadLocalConfigRequest"])  # reload without a restart


def probe(token):
    """Fresh loopback listener, one TestDataSource IMAP to it. Returns (status, fault, connection seen).
    TestDataSource connects synchronously, so when it returns the connection has already happened or not."""
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", 0))
    s.listen(1)
    s.settimeout(15)
    port = s.getsockname()[1]
    seen = {"hit": False}

    def accept():
        try:
            c, _ = s.accept()
            seen["hit"] = True
            try:
                c.sendall(b"* OK ready\r\n")
            except OSError:
                pass
            c.close()
        except OSError:
            pass
    th = threading.Thread(target=accept, daemon=True)
    th.start()
    try:
        st, body = soap("TestDataSource", {"imap": {
            "connectionType": "cleartext", "host": "127.0.0.1", "port": port,
            "username": "essai", "password": "essai"}}, token=token, ns="urn:zimbraMail")
    finally:
        s.close()        # unblocks accept(); any sync connection already happened
        th.join(timeout=3)
    return st, fault_code(body), seen["hit"]


def main():
    if root(["true"]).returncode != 0:
        sys.exit("passwordless sudo is required")
    discover()
    zm(["zmprov", "cd", DOMAIN])
    zm(["zmprov", "ca", ACCOUNT, PASSWORD])
    ok = False
    try:
        t0 = time.time()
        while zm(["zmmailbox", "-z", "-m", ACCOUNT, "gaf"]).returncode != 0 and time.time() - t0 < 600:
            time.sleep(5)
        _, b = soap("Auth", {"account": {"by": "name", "_content": ACCOUNT}, "password": {"_content": PASSWORD}})
        tok = (b.get("AuthResponse") or {}).get("authToken")
        token = (tok[0] if isinstance(tok, list) else tok or {}).get("_content")
        if not token:
            print("FAIL  no token for the test account")
            return

        set_whitelist("")  # default: no exception
        st1, f1, seen1 = probe(token)
        print("case 1 (empty whitelist)   : status %s, refusal=%s, connection seen=%s" % (st1, f1 or "—", seen1), flush=True)

        set_whitelist("127.0.0.0/8")  # allow the loopback network
        st2, f2, seen2 = probe(token)
        print("case 2 (whitelist 127/8)   : status %s, refusal=%s, connection seen=%s" % (st2, f2 or "—", seen2), flush=True)
        set_whitelist("")

        # Patched: case 1 refused and not seen, case 2 seen. Control (no patch): both seen.
        ok = (not seen1) and seen2
        if ok:
            print("PASS  internal address refused by default, and accepted when the whitelist covers it", flush=True)
        elif seen1:
            print("DIFF  the server connected to the internal address without a whitelist (control: without the fix)", flush=True)
        else:
            print("DIFF  the whitelist does not let through the address it covers", flush=True)
    finally:
        zm(["zmprov", "da", ACCOUNT])
        zm(["zmprov", "dd", DOMAIN])
        try:
            os.unlink(CA_FILE)
        except OSError:
            pass
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
