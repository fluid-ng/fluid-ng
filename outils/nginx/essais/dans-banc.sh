#!/bin/bash
# nginx 1.30 bench, inside a throwaway jammy container, as root, without network (started by banc.sh).
# Our zimbra-nginx, unpacked from its package, in front of fake backends (faux-backend.py): a mailboxd, the route
# lookup handler, an IMAP server, a POP3 server, a memcached, a Document Server and the webmail on its Unix socket.
# Hand-written configuration, with the directives of Zimbra's modules as the templates use them: zm_lookup, memcache,
# upstream zmauth, mail with zm_auth_http and the login throttle; then the nginx snippets of fluid-ng-office and
# fluid-ng-front as their tools render them.
#   /w/banc : this script, faux-backend.py, debs/, the nginx snippets of fluid-ng-office and fluid-ng-front,
#             nginx.conf.web.template of the zm-nginx-conf series (read only)
#   /w/out : results
# ATTENDU=correctif (default) or temoin (a package built without nginx_upstream_keepalive_async_init.patch).
# VERSION: the nginx version expected (1.30.6 by default; 1.24.0 for the reference run on the current package).
set -uo pipefail
B=/w/banc; O=/w/out; R=/run/banc
NGINX=/opt/zimbra/common/sbin/nginx
ATTENDU=${ATTENDU:-correctif}
VERSION=${VERSION:-1.30.6}
ok=0; ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; ok=$((ok+1)); else echo "ÉCART     $1"; ko=$((ko+1)); fi; }

for d in "$B"/debs/*.deb; do dpkg-deb -x "$d" / || { echo "dpkg-deb -x $d a échoué"; exit 1; }; done
for d in "$B"/debs/*.deb; do echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"; done | tee "$O/paquets.txt"
"$NGINX" -V > "$O/nginx-V.txt" 2>&1
check "notre nginx : $VERSION, PCRE2, les modules de Zimbra, ses bibliothèques trouvées" \
    'grep -qx "nginx version: nginx/$VERSION" "$O/nginx-V.txt" && grep -q -- "--with-pcre" "$O/nginx-V.txt" && grep -q "zmmodules/http/upstreamzmauth" "$O/nginx-V.txt" && grep -q "zmmodules/mail/throttle" "$O/nginx-V.txt" && ! ldd "$NGINX" | grep -q "not found" && ldd "$NGINX" | grep -q libpcre2-8'
install -d /opt/zimbra/log /opt/zimbra/data/tmp/nginx "$R" /run/fluid-ng-front

start_backends() {
    [ -n "${FAUX:-}" ] && kill "$FAUX" 2> /dev/null && wait "$FAUX" 2> /dev/null
    : > "$O/backend-$1.log"
    python3 -I "$B/faux-backend.py" 7070 7072 7143 7110 11211 "$O/backend-$1.log" 7084 /run/fluid-ng-front/front.sock &
    FAUX=$!
    for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:7070/ && break; sleep 0.2; done
    : > "$O/backend-$1.log"
}

# conf <name> <line in the upstream block, or ""> <mail_login_ip_max>
conf() {
    cat > "$R/$1.conf" << EOF
worker_processes 1;
pid $R/$1.pid;
error_log $O/error-$1.log info;
events { worker_connections 256; }
memcache {
    servers 127.0.0.1:11211;
    timeout 3000ms;
    reconnect 60000ms;
    ttl 3600000ms;
}
zm_lookup {
    zm_lookup_handlers http://127.0.0.1:7072/service/extension/nginx-lookup;
    zm_lookup_timeout 15000ms;
    zm_lookup_handler_retry_interval 60000ms;
    zm_lookup_caching off;
    zm_lookup_master_auth_username "zmnginx";
    zm_lookup_master_auth_password "banc";
    zm_lookup_allow_unqualified off;
    zm_prefix_url /;
}
http {
    access_log $O/access-$1.log;
    include $R/http-*.conf;
    upstream faux_mailboxd {
        server 127.0.0.1:7070;
        zmauth;
        $2
    }
    server {
        listen 8080;
        location / { proxy_pass http://faux_mailboxd; }
    }
}
mail {
    zm_auth_http;
    proxy_pass_error_message on;
    imap_capabilities "IMAP4rev1" "ID" "LITERAL+" "SASL-IR";
    imap_auth plain;
    imap_literalauth on;
    imap_id "NAME" "Zimbra";
    proxy_issue_imap_id on;
    pop3_capabilities "TOP" "USER" "UIDL";
    pop3_auth plain;
    proxy_issue_pop3_xoip on;
    mail_login_ip_max $3;
    mail_login_ip_ttl 60000ms;
    mail_login_ip_imap_max 0;
    mail_login_ip_imap_ttl 60000ms;
    mail_login_ip_rejectmsg "banc: trop de connexions";
    mail_login_user_max 0;
    mail_login_user_ttl 60000ms;
    mail_login_user_rejectmsg "banc: trop de connexions du compte";
    server {
        listen 8143;
        protocol imap;
        proxy on;
        starttls off;
        sasl_service_name "imap";
    }
    server {
        listen 8110;
        protocol pop3;
        proxy on;
        starttls off;
        sasl_service_name "pop";
    }
}
EOF
}

run_nginx() {
    "$NGINX" -t -c "$R/$1.conf" > "$O/nginx-t-$1.log" 2>&1 || return 1
    "$NGINX" -c "$R/$1.conf" || return 1
    for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:8080/ && return 0; sleep 0.2; done
    return 1
}
stop_nginx() { "$NGINX" -c "$R/$1.conf" -s stop; for _ in $(seq 50); do [ -e "$R/$1.pid" ] || break; sleep 0.2; done; }
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 20 "http://127.0.0.1:8080$1"; }
ports() { grep "^web GET $1 " "$2" | awk '{print $5}' | sort -u | wc -l; }

# --- 1. The nginx 1.30 default: no keepalive directive in the upstream block ------------------------------------------
start_backends defaut; conf defaut "" 0
check "défaut 1.30 : nginx -t accepte la configuration, sans avertissement" \
    'run_nginx defaut && ! grep -qi "warn\|deprecated" "$O/nginx-t-defaut.log"'
c1=$(code /service/home/user1@exemple.test/inbox)
if [ "$ATTENDU" = temoin ]; then
    check "témoin, sans le correctif : la requête routée par recherche finit en 500 (code $c1)" '[ "$c1" = 500 ]'
else
    check "défaut 1.30 : une requête routée par recherche (REST) passe, 200 (code $c1)" '[ "$c1" = 200 ]'
    check "… la recherche de route est faite par le gestionnaire, en http" \
        'grep -q "^lookup [^ ]* user1@exemple.test http" "$O/backend-defaut.log"'
fi
for i in 1 2 3; do code /public/avant-$i > /dev/null; done
for i in 1 2 3; do code /service/home/user1@exemple.test/k$i > /dev/null; done
cp "$O/backend-defaut.log" "$O/backend-defaut-1.log"
n=$(grep -c '^web GET /public/avant-' "$O/backend-defaut.log")
p=$(grep '^web GET /public/avant-' "$O/backend-defaut.log" | awk '{print $5}' | sort -u | wc -l)
check "défaut 1.30 : trois requêtes sans recherche, une seule connexion vers mailboxd ($n requêtes, $p ports)" \
    '[ "$n" = 3 ] && [ "$p" = 1 ]'
check "… en HTTP/1.1 et sans en-tête Connection" \
    '[ "$(grep "^web GET /public/avant-" "$O/backend-defaut.log" | awk "{print \$4\" \"\$6}" | sort -u)" = "HTTP/1.1 -" ]'
if [ "$ATTENDU" != temoin ]; then
    n=$(grep -c '^web GET /service/home/user1@exemple.test/k' "$O/backend-defaut.log")
    p=$(grep '^web GET /service/home/user1@exemple.test/k' "$O/backend-defaut.log" | awk '{print $5}' | sort -u | wc -l)
    check "défaut 1.30 : trois requêtes routées par recherche, sans le cache keepalive ($n requêtes, $p ports)" \
        '[ "$n" = 3 ] && [ "$p" = 3 ]'
fi
stop_nginx defaut

# --- 2. zm-nginx-conf 0011: keepalive 0 -----------------------------------------------------------------------------
start_backends ka0; conf ka0 "keepalive 0;" 0
check "keepalive 0 : nginx -t accepte la configuration, sans avertissement" \
    'run_nginx ka0 && ! grep -qi "warn\|deprecated" "$O/nginx-t-ka0.log"'
c1=$(code /service/home/user1@exemple.test/inbox)
check "keepalive 0 : la requête routée par recherche passe, 200 (code $c1)" '[ "$c1" = 200 ]'
for i in 1 2 3; do code /public/zero-$i > /dev/null; done
p=$(grep '^web GET /public/zero-' "$O/backend-ka0.log" | awk '{print $5}' | sort -u | wc -l)
check "keepalive 0 : trois requêtes sans recherche, trois connexions, comme en 1.24 ($p ports)" '[ "$p" = 3 ]'
stop_nginx ka0

# --- 2b. zm-nginx-conf 0011 and the login blocks: "/" without a session cookie ---------------------------------------
# ProxyConfGen writes the two login blocks once zimbraReverseProxyUpstreamLoginServers has a value, and "/" without a
# ZM_AUTH_TOKEN cookie then goes to them ($login_upstream). The HTTP block is taken from nginx.conf.web.template of
# the series as ProxyConfGen writes it; the témoin is the same block without its "keepalive 0;", as 0011 left it
# before it named the four blocks written only when asked.
login_block() {  # login_block <with|without>
    python3 -I - "$B/nginx.conf.web.template" "$1" << 'EOF'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
flag = "${web.login.upstream.disable}"
start = [i for i, l in enumerate(lines)
         if re.fullmatch(r"\s*\$\{web\.login\.upstream\.disable\}\s+upstream \$\{web\.login\.upstream\.name\}\s*", l)]
if len(start) != 1:
    sys.exit("bloc login HTTP : %d dans le gabarit" % len(start))
for l in lines[start[0]:]:
    if not l.lstrip().startswith(flag):
        sys.exit("ligne du bloc login sans sa variable : " + l)
    l = l.replace(flag, "", 1).replace("${web.login.upstream.name}", "zimbra_login")
    l = l.replace("${web.upstream.loginserver.:servers}", "server 127.0.0.1:7070;")
    if sys.argv[2] == "without" and re.fullmatch(r"\s*keepalive\s+0;\s*", l):
        continue
    if "${" in l:
        sys.exit("variable inconnue dans le bloc login : " + l)
    print(l)
    if l.strip() == "}":
        break
EOF
}
cat > "$R/http-login.conf" << EOF
include $R/login-bloc.conf;
server {
    listen 8082;
    set \$login_upstream http://zimbra_login;
    if (\$http_cookie ~ "ZM_AUTH_TOKEN=") {
        set \$login_upstream http://faux_mailboxd;
    }
    location / { proxy_pass \$login_upstream; }
}
EOF
for v in without with; do
    login_block $v > "$R/login-bloc.conf" || { echo "bloc login : $(cat "$R/login-bloc.conf")"; break; }
    cp "$R/login-bloc.conf" "$O/login-bloc-$v.conf"
    start_backends login-$v; conf login-$v "" 0
    run_nginx login-$v || echo "login-$v : nginx ne démarre pas"
    for i in 1 2 3; do curl -s -o /dev/null --max-time 20 "http://127.0.0.1:8082/login-$v-$i"; done
    stop_nginx login-$v
done
rm -f "$R/http-login.conf" "$R/login-bloc.conf"
n=$(grep -c '^web GET /login-without-' "$O/backend-login-without.log")
p=$(grep '^web GET /login-without-' "$O/backend-login-without.log" | awk '{print $5}' | sort -u | wc -l)
check "témoin, le bloc login sans son keepalive 0 : trois « / » sans cookie partagent une connexion vers mailboxd ($n requêtes, $p ports)" \
    '[ "$n" = 3 ] && [ "$p" = 1 ]'
n=$(grep -c '^web GET /login-with-' "$O/backend-login-with.log")
p=$(grep '^web GET /login-with-' "$O/backend-login-with.log" | awk '{print $5}' | sort -u | wc -l)
check "0011 : le bloc login du gabarit a keepalive 0 ; trois « / » sans cookie, trois connexions, comme en 1.24 ($n requêtes, $p ports)" \
    'grep -qx "\s*keepalive 0;" "$O/login-bloc-with.conf" && ! grep -q "warn\|deprecated" "$O/nginx-t-login-with.log" && [ "$n" = 3 ] && [ "$p" = 3 ]'

# --- 3. IMAP through the proxy (the http block does not matter here: no keepalive directive) ---------------------------
start_backends imap; conf imap "" 0
check "IMAP : nginx -t accepte la configuration" 'run_nginx imap'
python3 -I - "$O/imap.txt" << 'EOF'
import base64, socket, sys
out = open(sys.argv[1], "w", encoding="utf-8")
def session(steps, name):
    try:
        run(steps, name)
    except OSError as e:
        out.write("%s ! %s\n" % (name, e.__class__.__name__))
    out.flush()
def run(steps, name):
    s = socket.create_connection(("127.0.0.1", 8143), timeout=10)
    f = s.makefile("rb")
    def line():
        l = f.readline().decode(errors="replace").rstrip("\r\n")
        out.write("%s < %s\n" % (name, l))
        return l
    greeting = line()
    for send, want in steps:
        out.write("%s > %s\n" % (name, send.decode(errors="replace").replace("secret", "******").rstrip()))
        s.sendall(send)
        if want is None:
            continue
        while True:
            l = line()
            if l.startswith(want) or not l:
                break
    s.close()
session([(b"a CAPABILITY\r\n", "a "), (b"b LOGIN user1@exemple.test secret\r\n", "b "),
         (b"c SELECT INBOX\r\n", "c "), (b"d LOGOUT\r\n", "d ")], "login")
session([(b"a LOGIN {18}\r\n", "+"), (b"user1@exemple.test {6}\r\n", "+"), (b"secret\r\n", "a "),
         (b"b LOGOUT\r\n", "b ")], "litteral")
session([(b"a LOGIN {18+}\r\nuser1@exemple.test {6+}\r\nsecret\r\n", "a "), (b"b LOGOUT\r\n", "b ")],
        "litteral-plus")
session([(b"a LOGIN {18}\r\n", "+"), (b"user1@exemple.testX secret\r\n", "a ")], "apres-litteral")
plain = base64.b64encode(b"\0user1@exemple.test\0secret")
session([(b"a AUTHENTICATE PLAIN\r\n", "+"), (plain + b"\r\n", "a "), (b"b LOGOUT\r\n", "b ")], "plain")
session([(b"a AUTHENTICATE PLAIN " + plain + b"\r\n", "a "), (b"b LOGOUT\r\n", "b ")], "plain-ir")
session([(b"a AUTHENTICATE PLAIN\r\n", "+"), (b"*\r\n", "a ")], "plain-abandon")
EOF
I=$O/imap.txt
check "IMAP : l'accueil du proxy, puis LOGIN accepté de bout en bout" \
    'grep -q "^login < \* OK" "$I" && grep -q "^login < b OK" "$I"'
check "… la route est cherchée en imap, et le SELECT arrive au serveur IMAP" \
    'grep -q "^lookup [^ ]* user1@exemple.test imap" "$O/backend-imap.log" && grep -q "^imap SELECT" "$O/backend-imap.log"'
check "IMAP : LOGIN en littéraux synchronisants ({n}, avec continuation)" 'grep -q "^litteral < a OK" "$I"'
check "IMAP : LOGIN en littéraux non synchronisants ({n+})" 'grep -q "^litteral-plus < a OK" "$I"'
check "IMAP : un caractère collé après un littéral est refusé (1.29.6)" \
    'grep -q "^apres-litteral < a BAD" "$I" || grep -q "^apres-litteral < \* BAD" "$I"'
check "IMAP : AUTHENTICATE PLAIN, puis avec réponse initiale (SASL-IR)" \
    'grep -q "^plain < a OK" "$I" && grep -q "^plain-ir < a OK" "$I"'
check "IMAP : AUTHENTICATE abandonné par « * »" 'grep -q "^plain-abandon < a BAD" "$I"'

# --- 3b. POP3 through the proxy, same instance ------------------------------------------------------------------------
python3 -I - "$O/pop3.txt" << 'EOF'
import base64, socket, sys
out = open(sys.argv[1], "w", encoding="utf-8")
def session(steps, name):
    try:
        s = socket.create_connection(("127.0.0.1", 8110), timeout=10)
        f = s.makefile("rb")
        def line():
            l = f.readline().decode(errors="replace").rstrip("\r\n")
            out.write("%s < %s\n" % (name, l))
            return l
        line()
        for send, multi in steps:
            out.write("%s > %s\n" % (name, send.decode(errors="replace").replace("secret", "******").rstrip()))
            s.sendall(send)
            l = line()
            if multi and l.startswith("+OK"):
                while l and l != ".":
                    l = line()
        s.close()
    except OSError as e:
        out.write("%s ! %s\n" % (name, e.__class__.__name__))
    out.flush()
session([(b"CAPA\r\n", True), (b"USER user1@exemple.test\r\n", False), (b"PASS secret\r\n", False),
         (b"STAT\r\n", False), (b"QUIT\r\n", False)], "user")
plain = base64.b64encode(b"\0user1@exemple.test\0secret")
session([(b"AUTH PLAIN\r\n", False), (plain + b"\r\n", False), (b"QUIT\r\n", False)], "plain")
session([(b"AUTH PLAIN " + plain + b"\r\n", False), (b"QUIT\r\n", False)], "plain-ir")
EOF
P3=$O/pop3.txt
check "POP3 : l'accueil du proxy, CAPA, puis USER et PASS acceptés de bout en bout" \
    'grep -q "^user < +OK" "$P3" && grep -q "^user < SASL PLAIN" "$P3" && [ "$(grep -c "^user < +OK" "$P3")" -ge 5 ]'
check "… la route est cherchée en pop3, XOIP puis USER et PASS arrivent au serveur POP3, STAT aussi" \
    'grep -q "^lookup [^ ]* user1@exemple.test pop3" "$O/backend-imap.log" && grep -q "^pop3 XOIP" "$O/backend-imap.log" && grep -q "^pop3 PASS" "$O/backend-imap.log" && grep -q "^pop3 STAT" "$O/backend-imap.log"'
check "POP3 : AUTH PLAIN, puis avec réponse initiale" \
    'grep -q "^plain < + *$" "$P3" && [ "$(grep -c "^plain < +OK" "$P3")" -ge 2 ] && [ "$(grep -c "^plain-ir < +OK" "$P3")" -ge 2 ]'
stop_nginx imap

# --- 4. IMAP login throttle by IP --------------------------------------------------------------------------------------
start_backends limite; conf limite "" 2
check "limite : nginx -t accepte la configuration" 'run_nginx limite'
python3 -I - "$O/limite.txt" << 'EOF'
import socket, sys
out = open(sys.argv[1], "w", encoding="utf-8")
for i in range(1, 6):
    port, login = (8143, b"a LOGIN user1@exemple.test secret\r\n") if i < 5 else (8110, b"USER user1@exemple.test\r\n")
    first = l = ""
    try:
        s = socket.create_connection(("127.0.0.1", port), timeout=10)
        f = s.makefile("rb")
        first = f.readline().decode(errors="replace").rstrip("\r\n")
        s.sendall(login)
        l = f.readline().decode(errors="replace").rstrip("\r\n")
        s.sendall(b"b LOGOUT\r\n")
        s.close()
    except OSError as e:
        l = l or e.__class__.__name__
    out.write("%d < %s | %s\n" % (i, first, l))
EOF
cat "$O/limite.txt"
check "limite à 2 : les deux premières connexions se connectent" \
    'grep -q "^1 < \* OK.*| a OK" "$O/limite.txt" && grep -q "^2 < \* OK.*| a OK" "$O/limite.txt"'
check "… la troisième et la quatrième sont refusées dès l'accueil, par le message de la limite" \
    'grep -q "^3 < \* BYE banc: trop de connexions" "$O/limite.txt" && grep -q "^4 < \* BYE banc: trop de connexions" "$O/limite.txt"'
check "… le compteur par adresse est propre au protocole : POP3, ensuite, passe encore" \
    'grep -q "^5 < +OK" "$O/limite.txt" && [ "$(grep "^memcache add " "$O/backend-limite.log" | sort -u | wc -l)" -ge 2 ]'
check "… les compteurs passent par memcache" 'grep -q "^memcache \(add\|incr\)" "$O/backend-limite.log"'
stop_nginx limite

# --- 5. Module routes: the /ds/ snippet of fluid-ng-office and the /ng/ snippet of fluid-ng-front, as their tools render
# them, with the maps of the templates they rely on ----------------------------------------------------------------------
install -d "$R/nginx.d"
while IFS= read -r l; do
    [ "$l" = "@TLS@" ] && continue
    l=${l//@AMONT_HOTE@/http://127.0.0.1:7084}; l=${l//@AMONT@/http://127.0.0.1:7084/}; l=${l//@NOM@/mail.exemple.test}; printf '%s\n' "$l"
done < "$B/fluid-ng-office.https.conf.in" > "$R/nginx.d/fluid-ng-office.https.conf"
while IFS= read -r l; do printf '%s\n' "${l//@IMPORT_MAX@/64}"; done < "$B/fluid-ng-front.https.conf.in" \
    > "$R/nginx.d/fluid-ng-front.https.conf"
cat > "$R/http-modules.conf" << EOF
map \$http_upgrade \$proxy_connection {
    default upgrade;
    "" close;
}
map \$remote_addr \$fluidng_client_addr {
    default \$remote_addr;
}
server {
    listen 8081;
    include $R/nginx.d/*.https.conf;
}
EOF
start_backends modules; conf modules "" 0
check "modules : nginx -t accepte /ds/ et /ng/, sans avertissement" \
    'run_nginx modules && ! grep -qi "warn\|deprecated" "$O/nginx-t-modules.log"'
m() { curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$@"; }
check "/ds et /ng redirigent vers /ds/ et /ng/ (301)" \
    '[ "$(m http://127.0.0.1:8081/ds)" = 301 ] && [ "$(m http://127.0.0.1:8081/ng)" = 301 ]'
c=$(curl -s --max-time 20 http://127.0.0.1:8081/ds/healthcheck)
check "/ds/healthcheck arrive au relais du Document Server sans le préfixe /ds, avec X-Forwarded-Prefix /ds (« $c »)" \
    '[ "$c" = true ] && grep -q "^ds GET /healthcheck - /ds$" "$O/backend-modules.log"'
check "/ds/info/ et /ds/<version>/internal/ refusés par le proxy (403), sans atteindre le Document Server" \
    '[ "$(m http://127.0.0.1:8081/ds/info/)" = 403 ] && [ "$(m http://127.0.0.1:8081/ds/7.5.1-23/internal/x)" = 403 ] && ! grep -q "^ds GET /\(ds/\)\{0,1\}\(info\|7.5.1\|internal\)" "$O/backend-modules.log"'
python3 -I - "$O/websocket.txt" << 'EOF'
import socket, sys
out = open(sys.argv[1], "w", encoding="utf-8")
try:
    s = socket.create_connection(("127.0.0.1", 8081), timeout=10)
    s.sendall(b"GET /ds/doc/k1/c/websocket HTTP/1.1\r\nHost: mail.exemple.test\r\nUpgrade: websocket\r\n"
              b"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n")
    head = b""
    while b"\r\n\r\n" not in head:
        b = s.recv(1)
        if not b:
            break
        head += b
    out.write("statut %s\n" % head.split(b"\r\n")[0].decode(errors="replace"))
    s.sendall(b"ping-banc")
    out.write("echo %s\n" % s.recv(64).decode(errors="replace"))
except OSError as e:
    out.write("! %s\n" % e.__class__.__name__)
EOF
check "WebSocket par /ds/ : 101, puis l'écho du Document Server" \
    'grep -q "^statut HTTP/1.1 101" "$O/websocket.txt" && grep -q "^echo ping-banc$" "$O/websocket.txt"'
head -c 3145728 /dev/urandom > "$R/import.bin"
c=$(m http://127.0.0.1:8081/ng/)
c2=$(m -X POST --data-binary @"$R/import.bin" -H "Content-Type: application/octet-stream" http://127.0.0.1:8081/ng/import)
check "/ng/ par le socket du webmail (code $c), et un import de 3 Mo passé entier en flux (code $c2)" \
    '[ "$c" = 200 ] && [ "$c2" = 200 ] && grep -q "^front GET /ng/ 0 https$" "$O/backend-modules.log" && grep -q "^front POST /ng/import 3145728 https$" "$O/backend-modules.log"'
stop_nginx modules
rm -f "$R/http-modules.conf"

echo "$ok CONFORME, $ko ÉCART" | tee "$O/bilan.txt"
[ "$ko" = 0 ]
