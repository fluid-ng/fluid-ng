#!/usr/bin/env python3
"""Essai VM de zm-mailbox (SendMsg) : un compte virtuel externe n'envoie pas depuis la boîte d'un autre compte.

À lancer en root sur une GA d'essai (jamais publiée), sans correctif puis avec :

  python3 compte-virtuel-envoi.py --attendu avant|apres

Mise en place (comptes d'essai créés puis supprimés en fin d'essai, adresses de documentation) :
  - un compte interne X, qui partage un dossier avec une adresse externe (invité) ;
  - le compte virtuel externe V de cette adresse (zimbraIsExternalVirtualAccount, zimbraExternalUserMailAddress) ;
  - un compte interne R, destinataire.
V s'authentifie, puis envoie un message par SendMsgRequest dont l'en-tête SOAP désigne X comme compte demandé.
  avant : le message part de la boîte de X (R le reçoit) ;
  apres : refusé (service.PERM_DENIED), R ne reçoit rien.
Témoin dans les deux cas : X envoie normalement, sans en-tête de compte demandé, et R reçoit.
"""
import http.client
import json
import os
import re
import secrets
import ssl
import subprocess
import sys
import time

RUN = secrets.token_hex(3)
DOMAIN = "essai-virtuel-%s.test" % RUN
X = "x@%s" % DOMAIN
R = "r@%s" % DOMAIN
V = "ext-essai.example.test@%s" % DOMAIN
EXT = "ext-essai@example.test"
PW = secrets.token_hex(20)
SOAP = None
CA_FILE = "/tmp/virtuel-ca-%s.pem" % RUN


def zm(cmd, timeout=180):
    return subprocess.run(["runuser", "-u", "zimbra", "--"] + cmd, capture_output=True, text=True, timeout=timeout,
                          env=dict(os.environ, PATH="/opt/zimbra/bin:" + os.environ.get("PATH", "")))


def discover():
    global SOAP
    host = zm(["/opt/zimbra/bin/zmhostname"]).stdout.strip().splitlines()[-1]
    out = zm(["/opt/zimbra/bin/zmprov", "gs", host, "zimbraMailMode", "zimbraMailSSLPort", "zimbraMailPort"]).stdout
    a = dict(re.findall(r"^(zimbra\w+): (.*)$", out, re.M))
    if a.get("zimbraMailMode", "https") == "http":
        SOAP = "http://127.0.0.1:%s/service/soap" % a.get("zimbraMailPort", "8080")
    else:
        SOAP = "https://127.0.0.1:%s/service/soap" % a.get("zimbraMailSSLPort", "8443")
    pem = open("/opt/zimbra/conf/ca/ca.pem").read()
    fd = os.open(CA_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, pem.encode())
    os.close(fd)
    return host


def soap(name, body, token=None, account=None, ns="urn:zimbraAccount", timeout=60):
    host_port, rest = SOAP.split("://", 1)[1].split("/", 1)
    hostname, port = host_port.split(":")
    header = {"_jsns": "urn:zimbra"}
    if token:
        header["authToken"] = {"_content": token}
    if account:
        header["account"] = {"by": "name", "_content": account}
    env = {"Header": {"context": header}, "Body": {name + "Request": dict(body, _jsns=ns)}}
    ctx = ssl.create_default_context(cafile=CA_FILE)
    ctx.check_hostname = False
    conn = http.client.HTTPSConnection(hostname, int(port), context=ctx, timeout=timeout)
    try:
        conn.request("POST", "/" + rest, json.dumps(env).encode(), {"Content-Type": "application/json"})
        r = conn.getresponse()
        return r.status, json.loads(r.read() or b"{}").get("Body", {})
    finally:
        conn.close()


def fault_code(body):
    code = (((body.get("Fault") or {}).get("Detail") or {}).get("Error") or {}).get("Code")
    if isinstance(code, dict):
        code = code.get("_content", "")
    return str(code or "")


def fault_text(body):
    t = ((body.get("Fault") or {}).get("Reason") or {}).get("Text")
    if isinstance(t, dict):
        t = t.get("_content", "")
    return str(t or "")


def login(name):
    st, b = soap("Auth", {"account": {"by": "name", "_content": name}, "password": {"_content": PW}})
    tok = ((b.get("AuthResponse") or {}).get("authToken") or [{}])[0].get("_content") if st == 200 else None
    return tok, st, fault_code(b)


def send(token, subject, account=None):
    return soap("SendMsg", {"m": {"e": [{"t": "t", "a": R}, {"t": "f", "a": X}], "su": {"_content": subject},
                                  "mp": {"ct": "text/plain", "content": {"_content": "essai %s" % RUN}}}},
                token=token, account=account, ns="urn:zimbraMail")


def received(subject, wait=25):
    t0 = time.time()
    while time.time() - t0 < wait:
        out = zm(["/opt/zimbra/bin/zmmailbox", "-z", "-m", R, "search", "-t", "message", "subject:" + subject]).stdout
        if subject in out:
            return True
        time.sleep(3)
    return False


def main():
    if len(sys.argv) != 3 or sys.argv[1] != "--attendu" or sys.argv[2] not in ("avant", "apres"):
        sys.exit(__doc__)
    avant = sys.argv[2] == "avant"
    host = discover()
    zm(["/opt/zimbra/bin/zmprov", "cd", DOMAIN])
    for a in (X, R):
        zm(["/opt/zimbra/bin/zmprov", "ca", a, PW])
    zm(["/opt/zimbra/bin/zmprov", "ca", V, PW, "zimbraIsExternalVirtualAccount", "TRUE", "zimbraExternalUserMailAddress", EXT,
        "zimbraMailHost", host])
    ok = False
    try:
        t0 = time.time()
        for a in (X, R):
            while zm(["/opt/zimbra/bin/zmmailbox", "-z", "-m", a, "gaf"]).returncode != 0 and time.time() - t0 < 600:
                time.sleep(5)
        zm(["/opt/zimbra/bin/zmmailbox", "-z", "-m", X, "cf", "/partage"])
        r = zm(["/opt/zimbra/bin/zmmailbox", "-z", "-m", X, "mfg", "/partage", "guest", EXT, PW, "r"])
        print("partage avec l'invité :", "fait" if r.returncode == 0 else "ÉCHEC " + (r.stdout + r.stderr).strip()[:120])
        tx, st, fc = login(X)
        tv, st2, fc2 = login(V)
        print("connexion de X :", "ok" if tx else "échec %s %s" % (st, fc), "| du compte virtuel :", "ok" if tv else "échec %s %s" % (st2, fc2))
        if not (tx and tv):
            sys.exit(2)
        s1 = "temoin-%s" % RUN
        st, b = send(tx, s1)
        t_ok = st == 200 and received(s1)
        print("témoin (X envoie, sans compte demandé) :", "reçu par R" if t_ok else "NON reçu (%s %s)" % (st, fault_code(b)))
        s2 = "virtuel-%s" % RUN
        st, b = send(tv, s2, account=X)
        sent = st == 200 and "SendMsgResponse" in b
        got = received(s2, wait=25 if sent else 8)
        print("compte virtuel, compte demandé X : HTTP %s, %s ; R %s" % (
            st, "envoyé" if sent else "refusé (%s)" % (fault_code(b) or "?"), "a reçu le message" if got else "n'a rien reçu"))
        expect_sent = avant
        texte = "an external account cannot send mail from another account"
        print("texte du refus :", fault_text(b) or "(aucun)")
        good = t_ok and sent == expect_sent and got == expect_sent and (
            avant or (fault_code(b).endswith("PERM_DENIED") and texte in fault_text(b)))
        ok = bool(good)
        print("attendu %s : %s" % (sys.argv[2], "conforme" if ok else "ÉCART"))
    finally:
        for a in (V, X, R):
            zm(["/opt/zimbra/bin/zmprov", "da", a])
        zm(["/opt/zimbra/bin/zmprov", "dd", DOMAIN])
        try:
            os.unlink(CA_FILE)
        except OSError:
            pass
    sys.exit(0 if ok else 1)


main()
