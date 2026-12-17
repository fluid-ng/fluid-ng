#!/usr/bin/env python3
"""Essai VM de zm-mailbox 0032 : l'admin SOAP rend certains attributs de serveur masqués (VALUE-BLOCKED).

À lancer sur une GA d'essai (jamais publiée). On le joue deux fois : sur la GA AVEC le correctif (l'attribut
arrive masqué, « VALUE-BLOCKED ») et sur la GA SANS (témoin). Un outil local qui lit LDAP garde la vraie
valeur. Rien ne sort de la machine : un admin global jetable lit, par l'admin SOAP local, un attribut de la
configuration globale et un d'un domaine jetable.

  python3 attributs-masques.py

Deux cas (deux attributs du Tier A, par deux appels admin SOAP) :
  1. GetAllConfig : zimbraDocumentEditingJwtSecret, posé puis remis à sa valeur d'avant ;
  2. GetDomain : zimbraChatJwtSecret, sur un domaine jetable.
Dans les deux, avec 0032 la valeur rendue est « VALUE-BLOCKED ».

Inventaire de l'admin SOAP (docs/fabrication.md, 'The R0 tests') : ADMIN est un administrateur jetable
qui se connecte au seul mot de passe, sur 7071. Avec fluid-ng-2fa, R0 ou non, un « fluid-ng-installer configure »
passé pendant qu'il existe lui impose le second facteur, et l'essai casse : ne pas le lancer pendant l'essai. Sous R0
(OPEN_CONSOLE), il met aussi « fluid-ng-installer status » en faute le temps de son passage.

Correction de la fiche GA 93 (2026-11-10), après son passage sur la GA.9 :
- la remise du secret global « absent » passait zm(["zmprov", "mcf", attr, ""]) : sudo -i recolle les arguments
  en une ligne pour le shell de connexion, l'argument vide y disparaît, et zmprov n'effaçait rien. Le cas 3 avait
  écrasé le secret par le masque : il restait « VALUE-BLOCKED ». La remise passe maintenant par zmprov en lot,
  où "" est un argument vide (StringUtil.parseLine), et la valeur d'avant y est entre guillemets ;
- la remise est relue par LDAP et dite (« secret global remis : absent » ou « … : valeur d'avant »). La ligne
  ÉCART ou CONFORME n'est écrite qu'après une remise vérifiée ; sinon une ligne ARRÊT, sans verdict, code 2 ;
- une lecture LDAP en échec avant l'essai arrête tout avant le moindre changement (elle aurait fait effacer le
  secret à la fin) ;
- zm() refuse un argument vide ou avec un blanc, que sudo -i ne transmettrait pas tel quel.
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
            raise ValueError("zm : argument vide ou avec un blanc, à passer par prov_batch : %r" % (cmd[:2],))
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
    return "longueur %d, =masque %s" % (len(s), s == MASK)


def main():
    if root(["true"]).returncode != 0:
        sys.exit("sudo sans mot de passe est nécessaire")
    discover()
    # Read the real previous value by LDAP (-l): a plain SOAP gcf would itself be masked on the
    # patched build, so we would capture the placeholder and fail to restore the real value later.
    old_conf = ldap_value(["gcf"], CONF_ATTR)
    if old_conf is None:
        print("ARRÊT     lecture LDAP de %s impossible : rien n'est changé" % CONF_ATTR, flush=True)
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
            verdict = "ÉCHEC  authentification admin impossible"
        else:
            _, b1 = soap("GetAllConfig", {}, token=tok)
            v1 = attr_value(b1.get("GetAllConfigResponse", {}), CONF_ATTR)
            _, b2 = soap("GetDomain", {"domain": {"by": "name", "_content": DOMAIN}}, token=tok)
            # GetDomainResponse encode le domaine en TABLEAU JSON (élément répétable), à la différence de
            # GetAllConfig où les <a> sont directement sous la réponse. Sans déballer domain[0], attr_value
            # reçoit une liste, pas un dict, et rend vide (le défaut relevé en GA 92 : cas 2 « longueur 0 »).
            dom = b2.get("GetDomainResponse", {}).get("domain", {})
            if isinstance(dom, list):
                dom = dom[0] if dom else {}
            v2 = attr_value(dom, DOM_ATTR)

            conf_masked = v1 == [MASK]
            dom_masked = v2 == [MASK]
            conf_clear = CONF_TOKEN in v1
            dom_clear = DOM_TOKEN in v2
            print("cas 1 GetAllConfig %s : %s" % (CONF_ATTR, "MASQUÉ" if conf_masked else ("EN CLAIR" if conf_clear else safe(v1))), flush=True)
            print("cas 2 GetDomain    %s : %s" % (DOM_ATTR, "MASQUÉ" if dom_masked else ("EN CLAIR" if dom_clear else safe(v2))), flush=True)

            # cas 3 : un client renvoie la valeur masquée par ModifyConfig. Le vrai secret (lu par LDAP,
            # qui ne masque pas) ne doit PAS être écrasé par « VALUE-BLOCKED ».
            modify_send("ModifyConfig", {"a": [{"n": CONF_ATTR, "_content": MASK}]}, tok)
            after = ldap_value(["gcf"], CONF_ATTR)
            roundtrip_ok = after == CONF_TOKEN
            clobbered = after == MASK
            print("cas 3 ModifyConfig renvoie %s puis relecture LDAP : %s"
                  % (MASK, "VALEUR GARDÉE" if roundtrip_ok else ("ÉCRASÉE par le masque" if clobbered else safe(after))), flush=True)

            ok = conf_masked and dom_masked and roundtrip_ok
            if ok:
                verdict = "CONFORME  secrets masqués en lecture, et le masque renvoyé n'écrase pas la vraie valeur"
            elif conf_clear or dom_clear:
                verdict = "ÉCART     un attribut attendu masqué n'était pas « VALUE-BLOCKED »"
            elif clobbered:
                verdict = "ÉCART     le masque renvoyé a écrasé la vraie valeur (pas de garde en écriture)"
            else:
                verdict = "ÉCART     valeur inattendue"
    finally:
        # Put the global attribute back as it was, through the batch (the value is never on a command line, and ""
        # is a real empty argument there), read it back by LDAP, then delete the throwaway admin and domain.
        prov_batch(["mcf %s %s" % (CONF_ATTR, batch_word(old_conf))])
        back = ldap_value(["gcf"], CONF_ATTR)
        restored = back == old_conf
        expected = "valeur d'avant" if old_conf else "absent"
        if restored:
            print("secret global remis : %s" % expected, flush=True)
        else:
            # Neither ÉCART nor CONFORME: the runner stops on it, whatever the essai showed.
            print("ARRÊT     secret global NON remis : attendu %s, relu %s"
                  % (expected, "illisible" if back is None else safe(back)), flush=True)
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
