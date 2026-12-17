#!/usr/bin/env python3
"""Render the web server templates of zm-nginx-conf for stock nginx, as ProxyConfGen would on one server.

Usage: rendre.py <conf/nginx of a zm-nginx-conf tree> <output directory> <mail mode> <upstream port>

Renders the default and per-domain server blocks of ports 80 and 443 and their mail mode includes, with the values
of one server (IPv4 only, one virtual host, vhost.exemple.test), and those of the client certificate port (3443).
These are rendered with their /certauth locations commented out, as when certificate authentication is off: they
need zm_sso, Zimbra's own module, and are exact locations that take nothing else. Every upstream goes to 127.0.0.1:<upstream port>,
where the essay puts a fake mailboxd. The OnlyOffice, Docs and Chat includes are left empty: they need upstreams
that ProxyConfGen writes, and the essay checks apart that none of them has an /ngadmin location. The http context is
written here, not taken from nginx.conf.web.template, which holds Zimbra's own nginx directives. An unknown
${variable} stops the rendering: a template that grew a variable must be looked at, not guessed.
"""
import os
import re
import sys

SRC, OUT, MODE, PORT = sys.argv[1], os.path.abspath(sys.argv[2]), sys.argv[3], sys.argv[4]
UPSTREAM = "http://faux_mailboxd"
VALUES = {
    "core.cprefix": "nginx.conf",
    "core.includes": OUT,
    "core.ipboth.enabled": "#",
    "core.ipv4only.enabled": "",
    "core.ipv6only.enabled": "#",
    "listen.:addresses": "",
    "ssl.clientcertdepth.default": "10",
    "ssl.clientcertmode.default": "off",
    "ssl.clientcertmode": "off",
    "ssl.crt.default": OUT + "/tls.crt",
    "ssl.crt": OUT + "/tls.crt",
    "ssl.key.default": OUT + "/tls.key",
    "ssl.key": OUT + "/tls.key",
    "ssl.session.cachesize": "shared:SSL:1m",
    "ssl.session.timeout": "10m",
    "vhn": "vhost.exemple.test",
    "vip": "",
    "web.add.headers.default": "",
    "web.admin.port": "9071",
    "web.add.headers.vhost": "",
    "web.ews.upstream.disable": "#",
    "web.http.port": "80",
    "web.http.uport": "8080",
    "web.https.port": "443",
    "web.login.upstream.disable": "#",
    "web.login.upstream.url": "/mail",
    "web.mailmode": MODE,
    "web.server_name.default": "mail.exemple.test",
    "web.sso.certauth.default.enabled": "#",
    "web.sso.certauth.enabled": "#",
    "web.sso.certauth.port": "3443",
    "web.ssl.ciphers": "ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-AES256-GCM-SHA384",
    "web.ssl.dhparam.enabled": "#",
    "web.ssl.dhparam.file": "",
    "web.ssl.ecdh.curve": "prime256v1",
    "web.ssl.preferserverciphers": "on",
    "web.ssl.protocols": "TLSv1.2 TLSv1.3",
    "web.strict.servername": "#",
    "web.upstream.ews.target": UPSTREAM,
    "web.upstream.login.target": UPSTREAM,
    "web.upstream.noop.timeout": "60s",
    "web.upstream.polling.timeout": "60s",
    "web.upstream.target": UPSTREAM,
    "web.upstream.waitset.timeout": "60s",
    "web.upstream.webclient.target": UPSTREAM,
    "web.upstream.zx": UPSTREAM,
    "web.xmpp.bosh.hostname": "localhost",
    "web.xmpp.bosh.port": "7070",
    "web.xmpp.bosh.timeout": "60s",
    "web.xmpp.bosh.upstream.disable": "#",
    "web.xmpp.local.bind.url": "/http-bind",
    "web.xmpp.remote.bind.url": "/http-bind",
    "web.xmpp.upstream.proto": "http",
}
SERVERS = ["nginx.conf.web.http.default", "nginx.conf.web.https.default", "nginx.conf.web.http", "nginx.conf.web.https",
           "nginx.conf.web.sso", "nginx.conf.web.sso.default"]
MODES = ["nginx.conf.web.http.mode-" + MODE, "nginx.conf.web.https.mode-" + MODE]
EMPTY = ["nginx.conf.onlyoffice.common", "nginx.conf.docs.common", "nginx.conf.chat.common"]
VAR = re.compile(r"\$\{([^}]+)\}")


def render(name):
    text = open(os.path.join(SRC, name + ".template"), encoding="utf-8").read()
    # One server, one virtual host: the explode line of the per-domain templates goes.
    text = "".join(line for line in text.splitlines(True) if not line.startswith("!{explode"))
    unknown = sorted({v for v in VAR.findall(text) if v not in VALUES})
    if unknown:
        sys.exit("%s : variables inconnues %s" % (name, ", ".join(unknown)))
    with open(os.path.join(OUT, name), "w", encoding="utf-8") as f:
        f.write(VAR.sub(lambda m: VALUES[m.group(1)], text))


os.makedirs(OUT, exist_ok=True)
for name in SERVERS + MODES:
    render(name)
for name in EMPTY:
    open(os.path.join(OUT, name), "w", encoding="utf-8").close()
with open(os.path.join(OUT, "nginx.conf"), "w", encoding="utf-8") as f:
    f.write("""worker_processes 1;
error_log %(o)s/error.log;
pid %(o)s/nginx.pid;
events { worker_connections 64; }
http {
    access_log %(o)s/access.log;
    server_tokens off;
    # As nginx.conf.web.template, short: the peer address, no trusted load balancer.
    map $remote_addr $zcsng_client_addr { default $remote_addr; }
    upstream faux_mailboxd { server 127.0.0.1:%(p)s; }
%(inc)s}
""" % {"o": OUT, "p": PORT, "inc": "".join("    include %s/%s;\n" % (OUT, n) for n in SERVERS)})
print("rendu : %s, mode %s" % (OUT, MODE))
