#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Essai VM de l'en-tête X-Mailer, sur une VM d'essai de Zimbra avec le front derrière nginx, en sudoer : deux comptes neufs (un expéditeur, un
destinataire), un message envoyé par le webmail du front et un par le client classique (SOAP, comme le client web), puis la
liste des en-têtes du message reçu : X-Mailer et X-Originating-IP, avec leurs valeurs, et les noms des autres en-têtes.
Les comptes sont effacés à la fin. Aucun mot de passe n'est affiché.

Verdict : avec ATTENDU_MAILER=<valeur exacte ou absent> et ATTENDU_IP=<present|absent>, chaque voie dit OK ou ÉCHEC et le code de sortie
vaut 1 au moindre ÉCHEC (rouge sur une GA sans le correctif, vert avec). Sans ces variables, la sonde ne fait que lire.

Usage : [ATTENDU_MAILER=… ATTENDU_IP=…] FRONT_HOTE=<hôte> FRONT_DOMAINE=<domaine local d'essai> FRONT_CA=<CA de Zimbra> python3 -I x-mailer-vm.py <étiquette>
"""
import email, email.policy, http.cookiejar, os, re, secrets, ssl, subprocess, sys, time, urllib.parse, urllib.request

H = os.environ["FRONT_HOTE"]
DOMAIN = os.environ["FRONT_DOMAINE"]
CA = os.environ["FRONT_CA"]
ETIQUETTE = sys.argv[1]
RUN = secrets.token_hex(4)
CTX = ssl.create_default_context(cafile=CA)


def zm(cmd, stdin=None):
    return subprocess.run(["sudo", "-u", "zimbra", "-i", "env", "LC_ALL=C.UTF-8"] + cmd, input=stdin, capture_output=True, text=True)


def compte(lettre):
    nom = "sonde476-%s%s@%s" % (lettre, RUN, DOMAIN)
    mdp = secrets.token_urlsafe(18)
    r = subprocess.run(
        ["sudo", "-u", "zimbra", "-i", "env", "LC_ALL=C.UTF-8", "bash", "-c", "cat | zmprov -f /dev/stdin"],
        input="ca %s %s\nexit\n" % (nom, mdp), capture_output=True, text=True)
    if re.search(r"^ERROR: |Permission denied", r.stdout + r.stderr, re.M):
        raise SystemExit("compte non créé : " + (r.stdout + r.stderr).replace(mdp, "•••")[-300:])
    t0 = time.time()
    while zm(["zmmailbox", "-z", "-m", nom, "gaf"]).returncode != 0 and time.time() - t0 < 300:
        time.sleep(3)
    return nom, mdp


def requete(url, corps, entetes):
    req = urllib.request.Request(url, data=corps, headers=entetes)
    try:
        r = urllib.request.urlopen(req, context=CTX, timeout=120)
        return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def envoi_front(exp, mdp, dest, sujet):
    jar = http.cookiejar.CookieJar()
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *a, **k):
            return None
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), urllib.request.HTTPSHandler(context=CTX), NoRedirect)
    base = "https://%s/ng" % H
    csrf = lambda: next((c.value for c in jar if c.name == "front_csrf"), "")
    def post(u, d):
        try:
            r = op.open(urllib.request.Request(u, data=urllib.parse.urlencode(d).encode()), timeout=120)
            return r.status
        except urllib.error.HTTPError as e:
            return e.code
    op.open(base + "/connexion", timeout=60).read()
    st = post(base + "/connexion", {"compte": exp, "motdepasse": mdp, "csrf": csrf()})
    st2 = post(base + "/redaction/envoyer", {"csrf": csrf(), "a": "%s|" % dest, "objet": sujet, "format": "html", "corps": "<p>sonde</p>"})
    return st, st2


def envoi_classique(exp, mdp, dest, sujet):
    ua = '<userAgent name="ZimbraWebClient - sonde" version="10"/>'
    ent = {"Content-Type": "application/soap+xml"}
    enveloppe = lambda tete, corps: ('<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope"><soap:Header><context xmlns="urn:zimbra">'
                                     + tete + ua + '</context></soap:Header><soap:Body>' + corps + '</soap:Body></soap:Envelope>').encode()
    st, rep = requete("https://%s/service/soap" % H, enveloppe("", '<AuthRequest xmlns="urn:zimbraAccount"><account by="name">%s</account><password>%s</password></AuthRequest>' % (exp, mdp)), ent)
    m = re.search(r"<authToken>([^<]+)</authToken>", rep)
    if not m:
        return st, 0
    st2, _ = requete("https://%s/service/soap" % H, enveloppe("<authToken>%s</authToken>" % m.group(1),
                     '<SendMsgRequest xmlns="urn:zimbraMail"><m><e t="t" a="%s"/><su>%s</su><mp ct="text/plain"><content>sonde</content></mp></m></SendMsgRequest>' % (dest, sujet)), ent)
    return st, st2


def lire(dest, sujet):
    fin = time.time() + 90
    while time.time() < fin:
        out = zm(["zmmailbox", "-z", "-m", dest, "search", "-t", "message", 'subject:"%s"' % sujet]).stdout
        ids = re.findall(r"^\s*\d+\.\s+(\d+)\s", out, re.M)
        if ids:
            msg = email.message_from_string(zm(["zmmailbox", "-z", "-m", dest, "getRestURL", "/?id=%s" % ids[0]]).stdout, policy=email.policy.compat32)
            return msg
        time.sleep(3)
    return None


ECHECS = []


def verdict(voie, mailers, ips):
    am, ai = os.environ.get("ATTENDU_MAILER"), os.environ.get("ATTENDU_IP")
    if am is not None:
        bon = (mailers == []) if am == "absent" else (mailers == [am])
        print("  %s %s : X-Mailer attendu « %s », vu %s" % ("OK   " if bon else "ÉCHEC", voie, am, mailers or "absent"))
        if not bon:
            ECHECS.append(voie + " X-Mailer")
    if ai is not None:
        bon = (ips == []) if ai == "absent" else (ips != [])
        print("  %s %s : X-Originating-IP attendu %s, vu %s" % ("OK   " if bon else "ÉCHEC", voie, ai, "présent" if ips else "absent"))
        if not bon:
            ECHECS.append(voie + " X-Originating-IP")


def rapport(voie, msg):
    if msg is None:
        print("  %s : message non reçu" % voie)
        ECHECS.append(voie + " non reçu")
        return
    mailers = [" ".join(v.split()) for v in (msg.get_all("X-Mailer") or [])]
    ips = [" ".join(v.split()) for v in (msg.get_all("X-Originating-IP") or [])]
    print("  %s : X-Mailer %s ; X-Originating-IP %s" % (voie, mailers or "ABSENT", ips or "ABSENT"))
    verdict(voie, mailers, ips)
    print("    autres en-têtes : %s" % ", ".join(sorted({k for k in msg.keys() if k.lower() not in ("x-mailer", "x-originating-ip")})))


def main():
    print("== %s : zimbraSmtpSendAddMailer %s ; zimbraSmtpSendAddOriginatingIP %s" % (ETIQUETTE,
          zm(["zmprov", "-l", "gcf", "zimbraSmtpSendAddMailer"]).stdout.split(":")[-1].strip(),
          zm(["zmprov", "-l", "gcf", "zimbraSmtpSendAddOriginatingIP"]).stdout.split(":")[-1].strip()))
    exp, mdp = compte("s")
    dest, _ = compte("r")
    comptes = [exp, dest]
    try:
        for voie, envoi in (("front", envoi_front), ("classique", envoi_classique)):
            sujet = "sonde476-%s-%s" % (voie, RUN)
            st = envoi(exp, mdp, dest, sujet)
            print("  envoi par %s : codes %s" % (voie, st))
            rapport(voie, lire(dest, sujet))
    finally:
        for c in comptes:
            zm(["zmprov", "da", c])
        print("  comptes de la sonde effacés")
    sys.exit(1 if ECHECS else 0)


main()
