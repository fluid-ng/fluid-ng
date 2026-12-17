#!/usr/bin/env python3
"""Essai VM de zm-mailbox 0031 : un admin délégué ne s'ajoute pas tout seul à un groupe d'admins.

À lancer sur une GA d'essai (jamais publiée). On le joue deux fois : sur la GA SANS le correctif
(témoin : l'admin délégué réussit à s'ajouter au groupe d'admins) et sur la GA
AVEC (l'admin délégué est refusé par PERM_DENIED, et un admin global passe toujours). Rien ne sort de la machine : tout
se fait sur des comptes et un domaine jetables, par l'interface admin SOAP en local.

  python3 admin-delegue-groupe.py

Mise en place : un domaine jetable, un groupe d'admins (DL avec zimbraIsAdminGroup=TRUE), un admin
délégué DA à qui on accorde le droit addDistributionListMember sur ce groupe, un admin global GA, et un
compte ordinaire GB. Deux cas, par AddDistributionListMember sur l'admin SOAP :
  1. DA (admin délégué) s'ajoute lui-même au groupe d'admins : avec 0031, refusé (PERM_DENIED), DA n'est
     pas membre ; sans, accepté → DA hérite des droits du groupe ;
  2. GA (admin global) ajoute GB au groupe d'admins : accepté dans les deux cas — le correctif ne casse
     pas l'administration légitime.

Inventaire de l'admin SOAP (docs/fabrication.md, 'The R0 tests') : DA et GA sont des administrateurs
jetables qui se connectent au seul mot de passe, sur 7071. Avec fluid-ng-2fa, R0 ou non, un « fluid-ng-installer
configure » passé pendant qu'ils existent leur impose le second facteur, et l'essai casse : ne pas le lancer pendant
l'essai. Sous R0 (OPEN_CONSOLE), ils mettent aussi « fluid-ng-installer status » en faute le temps de leur passage.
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
DELEGATE = "delegue@%s" % DOMAIN          # DA : admin délégué, droit sur le groupe
GLOBAL_ADMIN = "global@%s" % DOMAIN       # GA : admin global
MEMBER = "membre@%s" % DOMAIN            # GB : compte ordinaire, cible du cas 2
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
        sys.exit("sudo sans mot de passe est nécessaire")
    discover()
    zm(["zmprov", "cd", DOMAIN])
    # admin group = a distribution list flagged as an admin group
    zm(["zmprov", "cdl", ADMIN_GROUP, "zimbraIsAdminGroup", "TRUE"])
    # Passwords go through stdin (zmprov batch), never on the command line (not visible in ps).
    prov_batch(["ca %s %s zimbraIsDelegatedAdminAccount TRUE" % (DELEGATE, PW_DA),
                "ca %s %s zimbraIsAdminAccount TRUE" % (GLOBAL_ADMIN, PW_GA),
                "ca %s %s" % (MEMBER, secrets.token_hex(24))])
    # the delegated admin may manage this group's membership — nothing more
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
            print("ÉCHEC  pas d'identifiant pour le groupe d'admins")
            return

        tok_da = admin_auth(DELEGATE, PW_DA)
        tok_ga = admin_auth(GLOBAL_ADMIN, PW_GA)
        if not tok_da or not tok_ga:
            print("ÉCHEC  authentification admin impossible (DA=%s GA=%s)" % (bool(tok_da), bool(tok_ga)))
            return

        # cas 1 : l'admin délégué tente de s'ajouter lui-même au groupe d'admins
        st1, f1 = add_member(tok_da, dl_id, DELEGATE)
        da_in = DELEGATE in members_of(ADMIN_GROUP)
        print("cas 1 (DA s'ajoute au groupe d'admins) : statut %s, refus=%s, DA devenu membre=%s"
              % (st1, f1 or "—", da_in), flush=True)

        # cas 2 : l'admin global ajoute un compte ordinaire au même groupe
        st2, f2 = add_member(tok_ga, dl_id, MEMBER)
        gb_in = MEMBER in members_of(ADMIN_GROUP)
        print("cas 2 (GA ajoute un membre au groupe)   : statut %s, refus=%s, membre ajouté=%s"
              % (st2, f2 or "—", gb_in), flush=True)

        # Patched: cas 1 refusé et DA non membre, cas 2 accepté. Témoin (sans 0031) : DA devient membre.
        ok = (not da_in) and gb_in
        if ok:
            print("CONFORME  l'admin délégué est refusé sur le groupe d'admins, l'admin global passe", flush=True)
        elif da_in:
            print("ÉCART     l'admin délégué s'est ajouté au groupe d'admins (témoin : sans le correctif)", flush=True)
        else:
            print("ÉCART     l'admin global n'a pas pu ajouter un membre au groupe d'admins", flush=True)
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
