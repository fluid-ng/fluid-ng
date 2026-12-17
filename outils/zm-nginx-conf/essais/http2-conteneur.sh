#!/bin/bash
# Test of zm-nginx-conf 0010 in a throwaway jammy container, as root, without network (started by http2.sh): our
# nginx, unpacked from the zimbra-nginx package, serves the web server blocks of the series (rendered by rendre.py,
# mail mode both) over TLS, in front of a fake mailboxd.
#   /w/essai : this script, rendre.py, faux-mailboxd.py, gabarits/, debs/ (read only)      /w/out : results
# NGINX_VERSION: the version of the package; anything but 1.30.6 is the 1.24 control, where nginx -t must refuse
# "http2 on".
set -uo pipefail
E=/w/essai; O=/w/out; R=/run/essai
NGINX=/opt/zimbra/common/sbin/nginx
NGINX_VERSION=${NGINX_VERSION:-1.30.6}
H=mail.exemple.test; V=vhost.exemple.test
ok=0; ko=0
check() { if eval "$2"; then echo "PASS  $1"; ok=$((ok+1)); else echo "DIFF  $1"; ko=$((ko+1)); fi; }

for d in "$E"/debs/*.deb; do dpkg-deb -x "$d" / || { echo "dpkg-deb -x $d failed"; exit 1; }; done
for d in "$E"/debs/*.deb; do echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"; done | tee "$O/paquets.txt"
"$NGINX" -V > "$O/nginx-V.txt" 2>&1
check "our nginx: $NGINX_VERSION, with HTTP/2, its libraries found" \
    'grep -qx "nginx version: nginx/$NGINX_VERSION" "$O/nginx-V.txt" && grep -q -- "--with-http_v2_module" "$O/nginx-V.txt" && ! ldd "$NGINX" | grep -q "not found"'
# Paths built into the binary: the default error log is opened before the configuration is read.
install -d /opt/zimbra/log /opt/zimbra/data/tmp/nginx /etc/zcs-ng/nginx.d "$R"

openssl req -x509 -newkey rsa:2048 -nodes -subj "/CN=$H" -addext "subjectAltName=DNS:$H,DNS:$V" -days 2 \
    -keyout "$R/tls.key" -out "$R/tls.crt" > /dev/null 2>&1
python3 -I "$E/faux-mailboxd.py" 7070 "$O/mailboxd.log" & FAUX=$!
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:7070/ && break; sleep 0.2; done
D=$R/rendu
python3 -I "$E/rendre.py" "$E/gabarits" "$D" both 7070 > /dev/null || { echo "rendre.py failed"; exit 1; }
cp "$R/tls.key" "$R/tls.crt" "$D/"
"$NGINX" -t -c "$D/nginx.conf" > "$O/nginx-t.log" 2>&1; t=$?
if [ "$NGINX_VERSION" != 1.30.6 ]; then
    check "control $NGINX_VERSION: nginx -t refuses 'http2 on' (hence packages 0067)" \
        '[ $t != 0 ] && grep -q "unknown directive \"http2\"" "$O/nginx-t.log"'
    echo "$ok pass, $ko diff"
    kill "$FAUX"; [ $ko = 0 ]; exit
fi
check "nginx -t accepts the rendered servers, without a warning" \
    '[ $t = 0 ] && ! grep -q "\[warn\]" "$O/nginx-t.log"'
"$NGINX" -T -c "$D/nginx.conf" > "$O/nginx-T.txt" 2>&1
check "... two servers on 443 have 'http2 on', no listen has the http2 parameter" \
    '[ "$(grep -c "^    http2  *on;$" "$O/nginx-T.txt")" = 2 ] && ! grep -q "^ *listen .*http2" "$O/nginx-T.txt"'
check "nginx starts" \
    '"$NGINX" -c "$D/nginx.conf" && for _ in $(seq 50); do curl -s -o /dev/null --resolve "$H:80:127.0.0.1" "http://$H/" && break; sleep 0.2; done'

# hv <host> <curl options...>: the HTTP version of the answer to https://<host>/zimbra/ (as curl reports it)
hv() { local h=$1; shift; curl -sk -o /dev/null -w '%{http_version}' --resolve "$h:443:127.0.0.1" "$@" "https://$h/zimbra/"; }
a=$(hv "$H" --http2); b=$(hv "$V" --http2)
check "HTTP/2 negotiated (ALPN) on 443, default server ($a) and domain server ($b)" '[ "$a" = 2 ] && [ "$b" = 2 ]'
a=$(hv "$H" --http1.1)
check "HTTP/1.1 still served on 443 to whoever asks ($a)" '[ "$a" = 1.1 ]'
a=$(curl -s -o /dev/null -w '%{http_version}' --http2 --resolve "$H:80:127.0.0.1" "http://$H/zimbra/")
check "no cleartext HTTP/2 on 80 ($a)" '[ "$a" = 1.1 ]'
check "the HTTP/2 requests reach mailboxd" '[ "$(grep -c "/zimbra/" "$O/mailboxd.log")" -ge 3 ]'
# Security level 0 on the client side, so that a refused TLS 1.1 is the server's doing, not jammy's OpenSSL default.
tls() { echo | timeout 10 openssl s_client -connect 127.0.0.1:443 -servername "$H" -cipher 'DEFAULT:@SECLEVEL=0' "$1" \
    > /dev/null 2>&1; }
check "TLS 1.2 and 1.3 accepted on 443, TLS 1.1 refused by the server" 'tls -tls1_2 && tls -tls1_3 && ! tls -tls1_1'

"$NGINX" -c "$D/nginx.conf" -s stop 2> /dev/null
cp "$D/error.log" "$O/error.log" 2> /dev/null
check "nothing above [notice] in the error_log" '! grep -q "\[\(warn\|error\|crit\|alert\|emerg\)\]" "$O/error.log"'
kill "$FAUX" 2> /dev/null
echo "$ok pass, $ko diff"
[ $ko = 0 ]
