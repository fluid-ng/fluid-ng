#!/usr/bin/env python3
"""VM test of zm-mailbox 0031: a delegated admin does not add itself to an admin group.

Run it on a test GA (never published). It is played twice: on the GA WITHOUT the fix (control: the delegated
admin manages to add itself to the admin group) and on the GA WITH it (the delegated admin is refused with
PERM_DENIED, and a global admin still gets through). Nothing leaves the machine: everything is done on throwaway
accounts and a throwaway domain, through the local admin SOAP interface.

  python3 admin-delegue-groupe.py

Setup: a throwaway domain, an admin group (a DL with zimbraIsAdminGroup=TRUE), a delegated admin DA who is
granted the addDistributionListMember right on that group, a global admin GA, and an ordinary account GB. Two
cases, through AddDistributionListMember on the admin SOAP:
  1. DA (delegated admin) adds itself to the admin group: with 0031, refused (PERM_DENIED), DA is not a
     member; without, accepted -> DA inherits the group's rights;
  2. GA (global admin) adds GB to the admin group: accepted in both cases - the fix does not break legitimate
     administration.

Inventory of the admin SOAP (docs/fabrication.md, 'The R0 tests'): DA and GA are throwaway administrators who
log in with the password alone, on 7071. With fluid-ng-2fa, R0 or not, a "fluid-ng-installer configure" run while they
exist imposes the second factor on them, and the test breaks: do not run it during the test. Under R0
(OPEN_CONSOLE), they also put "fluid-ng-installer status" at fault for the time they exist.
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
DOMAIN = "essai-adg-%s.test" % RUN
ADMIN_GROUP = "groupe-admins@%s" % DOMAIN
DELEGATE = "delegue@%s" % DOMAIN          # DA: delegated admin, right on the group
GLOBAL_ADMIN = "global@%s" % DOMAIN       # GA: global admin
MEMBER = "membre@%s" % DOMAIN            # GB: ordinary account, target of case 2
PW_DA = secrets.token_hex(24)
PW_GA = secrets.token_hex(24)
ADMIN_SOAP = None
CA_FILE = "/tmp/adg-ca-%s.pem" % RUN


def zm(cmd, timeout=120):
    return subprocess.run(["sudo", "-u", "zimbra", "-i"] + cmd, capture_output=True, text=True, timeout=timeout)


def root(cmd, timeout=60):
    return subprocess.run(["sudo", "-n"] + cmd, capture_output=True, text=True, timeout=timeout)


def prov_batch(lines):
    """zmprov in batch on standard input, so a password is a word of the batch, never of the command
    line (not visible in ps)."""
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
    os.write(fd, pem.encode())
    os.close(fd)


def soap(name, body, token=None, timeout=40):
    """One admin SOAP call (urn:zimbraAdmin) to the local admin port."""
    host_port, rest = ADMIN_SOAP.split("://", 1)[1].split("/", 1)
    hostname, port = host_port.split(":")
    header = {"_jsns": "urn:zimbra"}
    if token:
        header["authToken"] = {"_content": token}
    env = {"Header": {"context": header}, "Body": {name + "Request": dict(body, _jsns="urn:zimbraAdmin")}}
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
    fault = body.get("Fault", {})
    code = ((fault.get("Detail") or {}).get("Error") or {}).get("Code")
    if isinstance(code, dict):
        code = code.get("_content", "")
    reason = (fault.get("Reason") or {}).get("Text")
    if isinstance(reason, dict):
        reason = reason.get("_content", "")
    return str(code or reason or "")


def admin_auth(user, password):
    st, b = soap("Auth", {"name": {"_content": user}, "password": {"_content": password}})
    tok = (b.get("AuthResponse") or {}).get("authToken")
    if isinstance(tok, list):
        tok = tok[0] if tok else {}
    return (tok or {}).get("_content")


def members_of(dl):
    """Current member list of the group, read with provisioning (ground truth, bypasses the ACL)."""
    out = zm(["zmprov", "gdlm", dl]).stdout
    return {l.strip() for l in out.splitlines() if "@" in l}


def add_member(token, dl_id, member):
    st, b = soap("AddDistributionListMember",
                 {"id": dl_id, "dlm": [{"_content": member}]}, token=token)
    return st, fault_code(b)


def main():
    if root(["true"]).returncode != 0:
        sys.exit("passwordless sudo is required")
    discover()
    zm(["zmprov", "cd", DOMAIN])
    # admin group = a distribution list flagged as an admin group
    zm(["zmprov", "cdl", ADMIN_GROUP, "zimbraIsAdminGroup", "TRUE"])
    # Passwords go through stdin (zmprov batch), never on the command line (not visible in ps).
    prov_batch(["ca %s %s zimbraIsDelegatedAdminAccount TRUE" % (DELEGATE, PW_DA),
                "ca %s %s zimbraIsAdminAccount TRUE" % (GLOBAL_ADMIN, PW_GA),
                "ca %s %s" % (MEMBER, secrets.token_hex(24))])
    # the delegated admin may manage this group's membership - nothing more
    zm(["zmprov", "grr", "dl", ADMIN_GROUP, "usr", DELEGATE, "addDistributionListMember"])
    dl_id = next((l.split(":", 1)[1].strip()
                  for l in zm(["zmprov", "gdl", ADMIN_GROUP, "zimbraId"]).stdout.splitlines()
                  if l.strip().startswith("zimbraId:")), None)

    ok = False
    try:
        t0 = time.time()
        while not dl_id and time.time() - t0 < 120:
            time.sleep(3)
            dl_id = next((l.split(":", 1)[1].strip()
                          for l in zm(["zmprov", "gdl", ADMIN_GROUP, "zimbraId"]).stdout.splitlines()
                          if l.strip().startswith("zimbraId:")), None)
        if not dl_id:
            print("FAIL  no id for the admin group")
            return

        tok_da = admin_auth(DELEGATE, PW_DA)
        tok_ga = admin_auth(GLOBAL_ADMIN, PW_GA)
        if not tok_da or not tok_ga:
            print("FAIL  admin authentication impossible (DA=%s GA=%s)" % (bool(tok_da), bool(tok_ga)))
            return

        # case 1: the delegated admin tries to add itself to the admin group
        st1, f1 = add_member(tok_da, dl_id, DELEGATE)
        da_in = DELEGATE in members_of(ADMIN_GROUP)
        print("case 1 (DA adds itself to the admin group) : status %s, refusal=%s, DA became a member=%s"
              % (st1, f1 or "—", da_in), flush=True)

        # case 2: the global admin adds an ordinary account to the same group
        st2, f2 = add_member(tok_ga, dl_id, MEMBER)
        gb_in = MEMBER in members_of(ADMIN_GROUP)
        print("case 2 (GA adds a member to the group)     : status %s, refusal=%s, member added=%s"
              % (st2, f2 or "—", gb_in), flush=True)

        # Patched: case 1 refused and DA not a member, case 2 accepted. Control (without 0031): DA becomes a member.
        ok = (not da_in) and gb_in
        if ok:
            print("PASS  the delegated admin is refused on the admin group, the global admin gets through", flush=True)
        elif da_in:
            print("DIFF  the delegated admin added itself to the admin group (control: without the fix)", flush=True)
        else:
            print("DIFF  the global admin could not add a member to the admin group", flush=True)
    finally:
        zm(["zmprov", "da", DELEGATE])
        zm(["zmprov", "da", GLOBAL_ADMIN])
        zm(["zmprov", "da", MEMBER])
        zm(["zmprov", "ddl", ADMIN_GROUP])
        zm(["zmprov", "dd", DOMAIN])
        try:
            os.unlink(CA_FILE)
        except OSError:
            pass
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
