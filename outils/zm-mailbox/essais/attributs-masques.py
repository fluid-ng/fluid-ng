#!/usr/bin/env python3
"""VM test of zm-mailbox 0032: the admin SOAP returns some server attributes masked (VALUE-BLOCKED).

Run on a test GA (never published). It is played twice: on the GA WITH the fix (the attribute
arrives masked, "VALUE-BLOCKED") and on the GA WITHOUT it (control). A local tool that reads LDAP keeps the real
value. Nothing leaves the machine: a throwaway global admin reads, through the local admin SOAP, an attribute of the
global configuration and one of a throwaway domain.

  python3 attributs-masques.py

Two cases (two Tier A attributes, through two admin SOAP calls):
  1. GetAllConfig: zimbraDocumentEditingJwtSecret, set then put back to its previous value;
  2. GetDomain: zimbraChatJwtSecret, on a throwaway domain.
In both, with 0032 the value returned is "VALUE-BLOCKED".

Admin SOAP inventory (docs/fabrication.md, 'The R0 tests'): ADMIN is a throwaway administrator
who logs in with a password only, on 7071. With fluid-ng-2fa, R0 or not, a "fluid-ng-installer configure"
run while it exists forces the second factor on it, and the test breaks: do not run it during the test. Under R0
(OPEN_CONSOLE), it also puts "fluid-ng-installer status" at fault for as long as it runs.

Fix of the GA 93 sheet (2026-11-10), after its run on GA.9:
- putting the global secret back to "absent" went through zm(["zmprov", "mcf", attr, ""]): sudo -i joins the arguments
  into one line for the login shell, the empty argument vanishes there, and zmprov deleted nothing. Case 3 had
  overwritten the secret with the mask: it stayed "VALUE-BLOCKED". The restore now goes through zmprov in batch,
  where "" is an empty argument (StringUtil.parseLine), and the previous value is quoted there;
- the restore is read back by LDAP and stated ("global secret put back: absent" or "…: previous value"). The DIFF
  or PASS line is written only after a checked restore; otherwise a STOP line, no verdict, code 2;
- a failed LDAP read before the test stops everything before any change (it would have made the
  secret be deleted at the end);
- zm() refuses an empty argument or one with a blank, which sudo -i would not pass as is.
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
DOMAIN = "essai-secret-%s.test" % RUN
ADMIN = "adm@%s" % DOMAIN
PW_ADMIN = secrets.token_hex(24)
CONF_ATTR = "zimbraDocumentEditingJwtSecret"   # globalConfig, Tier A
DOM_ATTR = "zimbraChatJwtSecret"              # domain, Tier A
CONF_TOKEN = "jwt-" + secrets.token_hex(16)
DOM_TOKEN = "chat-" + secrets.token_hex(16)
MASK = "VALUE-BLOCKED"
ADMIN_SOAP = None
CA_FILE = "/tmp/secret-ca-%s.pem" % RUN


def zm(cmd, timeout=120):
    # sudo -i hands the command to the login shell as one line: an empty argument vanishes and a blank splits one.
    for a in cmd:
        if a == "" or any(c.isspace() for c in a):
            raise ValueError("zm: empty argument or one with a blank, to pass through prov_batch: %r" % (cmd[:2],))
    return subprocess.run(["sudo", "-u", "zimbra", "-i"] + cmd, capture_output=True, text=True, timeout=timeout)


def batch_word(v):
    """One word of a zmprov batch line, as StringUtil.parseLine reads it: double quotes, with backslash and
    double quote escaped; "" is the empty argument, which unsets an attribute."""
    return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'


def root(cmd, timeout=60):
    return subprocess.run(["sudo", "-n"] + cmd, capture_output=True, text=True, timeout=timeout)


def prov_batch(lines):
    """zmprov in batch on standard input, so a secret value is a word of the batch, never of the
    command line (not visible in ps)."""
    batch = "".join(l + "\n" for l in lines) + "exit\n"
    return subprocess.run(["sudo", "-u", "zimbra", "-i", "bash", "-c", "cat | zmprov -f /dev/stdin"],
                          input=batch, capture_output=True, text=True, timeout=120)


def discover():
    global ADMIN_SOAP
    host = [l.strip() for l in zm(["zmhostname"]).stdout.splitlines() if l.strip()][-1]
    out = zm(["zmprov", "gs", host, "zimbraAdminPort"]).stdout
    a = dict(re.findall(r"^(zimbra\w+): (.*)$", out, re.M))
    ADMIN_SOAP = "https://127.0.0.1:%s/service/admin/soap" % a.get("zimbraAdminPort", "7071")
    pem = root(["cat", "/opt/zimbra/conf/ca/ca.pem"]).stdout
    fd = os.open(CA_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, pem.encode()); os.close(fd)


def soap(name, body, token=None, timeout=40):
    host_port, rest = ADMIN_SOAP.split("://", 1)[1].split("/", 1)
    hostname, port = host_port.split(":")
    header = {"_jsns": "urn:zimbra"}
    if token:
        header["authToken"] = {"_content": token}
    env = {"Header": {"context": header}, "Body": {name + "Request": dict(body, _jsns="urn:zimbraAdmin")}}
    ctx = ssl.create_default_context(cafile=CA_FILE); ctx.check_hostname = False
    conn = http.client.HTTPSConnection(hostname, int(port), context=ctx, timeout=timeout)
    try:
        conn.request("POST", "/" + rest, json.dumps(env).encode(), {"Content-Type": "application/json"})
        r = conn.getresponse()
        return r.status, json.loads(r.read() or b"{}").get("Body", {})
    finally:
        conn.close()


def admin_auth(user, password):
    _, b = soap("Auth", {"name": {"_content": user}, "password": {"_content": password}})
    tok = (b.get("AuthResponse") or {}).get("authToken")
    if isinstance(tok, list):
        tok = tok[0] if tok else {}
    return (tok or {}).get("_content")


def attr_value(resp_obj, attr):
    """Pull attribute `attr` from a <a n=.. > list in a GetAllConfig/GetDomain response object."""
    out = []
    for a in resp_obj.get("a", []) if isinstance(resp_obj, dict) else []:
        if a.get("n", "").lower() == attr.lower():
            out.append(a.get("_content"))
    return out


def fault_code(body):
    fault = body.get("Fault", {})
    code = ((fault.get("Detail") or {}).get("Error") or {}).get("Code")
    if isinstance(code, dict):
        code = code.get("_content", "")
    reason = (fault.get("Reason") or {}).get("Text")
    if isinstance(reason, dict):
        reason = reason.get("_content", "")
    return str(code or reason or "")


def ldap_value(scope_args, attr):
    """Read the real stored value by LDAP (zmprov -l), bypassing the SOAP masking: "" when unset, None when
    zmprov fails."""
    r = zm(["zmprov", "-l"] + scope_args + [attr])
    if r.returncode != 0:
        return None
    m = re.search(r"^%s:\s*(.*)$" % re.escape(attr), r.stdout, re.M)
    return m.group(1).strip() if m else ""


def modify_send(name, body, token):
    """One admin Modify* call echoing the masked placeholder back, to test the write guard."""
    st, b = soap(name, body, token=token)
    return st, fault_code(b)


def safe(v):
    """Describe a value without printing it: no secret value must reach a log we send back, not even a
    test one. Only its length and whether it is the mask."""
    s = "".join(v) if isinstance(v, list) else (v or "")
    return "length %d, =mask %s" % (len(s), s == MASK)


def main():
    if root(["true"]).returncode != 0:
        sys.exit("passwordless sudo is required")
    discover()
    # Read the real previous value by LDAP (-l): a plain SOAP gcf would itself be masked on the
    # patched build, so we would capture the placeholder and fail to restore the real value later.
    old_conf = ldap_value(["gcf"], CONF_ATTR)
    if old_conf is None:
        print("STOP      LDAP read of %s impossible: nothing is changed" % CONF_ATTR, flush=True)
        sys.exit(2)

    ok = False
    verdict = None
    try:
        # Inside the try: whatever stops after this point, the finally puts the global secret back.
        zm(["zmprov", "cd", DOMAIN])
        prov_batch(["ca %s %s zimbraIsAdminAccount TRUE" % (ADMIN, PW_ADMIN),
                    "mcf %s %s" % (CONF_ATTR, CONF_TOKEN),
                    "md %s %s %s" % (DOMAIN, DOM_ATTR, DOM_TOKEN)])
        t0 = time.time()
        tok = None
        while not tok and time.time() - t0 < 120:
            tok = admin_auth(ADMIN, PW_ADMIN) or (time.sleep(4) or None)
        if not tok:
            verdict = "FAIL      admin authentication impossible"
        else:
            _, b1 = soap("GetAllConfig", {}, token=tok)
            v1 = attr_value(b1.get("GetAllConfigResponse", {}), CONF_ATTR)
            _, b2 = soap("GetDomain", {"domain": {"by": "name", "_content": DOMAIN}}, token=tok)
            # GetDomainResponse encodes the domain as a JSON ARRAY (repeatable element), unlike
            # GetAllConfig where the <a> are directly under the response. Without unwrapping domain[0], attr_value
            # gets a list, not a dict, and returns empty (the defect noted in GA 92: case 2 "length 0").
            dom = b2.get("GetDomainResponse", {}).get("domain", {})
            if isinstance(dom, list):
                dom = dom[0] if dom else {}
            v2 = attr_value(dom, DOM_ATTR)

            conf_masked = v1 == [MASK]
            dom_masked = v2 == [MASK]
            conf_clear = CONF_TOKEN in v1
            dom_clear = DOM_TOKEN in v2
            print("case 1 GetAllConfig %s: %s" % (CONF_ATTR, "MASKED" if conf_masked else ("IN CLEAR" if conf_clear else safe(v1))), flush=True)
            print("case 2 GetDomain    %s: %s" % (DOM_ATTR, "MASKED" if dom_masked else ("IN CLEAR" if dom_clear else safe(v2))), flush=True)

            # case 3: a client sends the masked value back through ModifyConfig. The real secret (read by LDAP,
            # which does not mask) must NOT be overwritten by "VALUE-BLOCKED".
            modify_send("ModifyConfig", {"a": [{"n": CONF_ATTR, "_content": MASK}]}, tok)
            after = ldap_value(["gcf"], CONF_ATTR)
            roundtrip_ok = after == CONF_TOKEN
            clobbered = after == MASK
            print("case 3 ModifyConfig sends back %s then LDAP read-back: %s"
                  % (MASK, "VALUE KEPT" if roundtrip_ok else ("OVERWRITTEN by the mask" if clobbered else safe(after))), flush=True)

            ok = conf_masked and dom_masked and roundtrip_ok
            if ok:
                verdict = "PASS      secrets masked on read, and the mask sent back does not overwrite the real value"
            elif conf_clear or dom_clear:
                verdict = "DIFF      an attribute expected masked was not \"VALUE-BLOCKED\""
            elif clobbered:
                verdict = "DIFF      the mask sent back overwrote the real value (no write guard)"
            else:
                verdict = "DIFF      unexpected value"
    finally:
        # Put the global attribute back as it was, through the batch (the value is never on a command line, and ""
        # is a real empty argument there), read it back by LDAP, then delete the throwaway admin and domain.
        prov_batch(["mcf %s %s" % (CONF_ATTR, batch_word(old_conf))])
        back = ldap_value(["gcf"], CONF_ATTR)
        restored = back == old_conf
        expected = "previous value" if old_conf else "absent"
        if restored:
            print("global secret put back: %s" % expected, flush=True)
        else:
            # Neither DIFF nor PASS: the runner stops on it, whatever the test showed.
            print("STOP      global secret NOT put back: expected %s, read back %s"
                  % (expected, "unreadable" if back is None else safe(back)), flush=True)
        zm(["zmprov", "da", ADMIN])
        zm(["zmprov", "dd", DOMAIN])
        try:
            os.unlink(CA_FILE)
        except OSError:
            pass
    if not restored:
        sys.exit(2)
    if verdict:
        print(verdict, flush=True)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
