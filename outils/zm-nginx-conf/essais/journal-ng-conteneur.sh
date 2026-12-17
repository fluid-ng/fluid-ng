#!/bin/bash
# Test of zm-nginx-conf 0009 in a throwaway jammy container, as root (started by journal-ng.sh): our nginx, unpacked
# from the zimbra-nginx package, serves the web server blocks of the series (rendered by rendre.py, mail mode both) in
# front of a fake mailboxd. Each request is logged twice, by the log block of 0009 (apres.log) and by the log_format of
# 0008 (avant.log): the line of 0009 is that of 0008, the query of /ng and /ngadmin cut, nothing else.
#   /w/essai: this script, rendre.py, faux-mailboxd.py, gabarits/, journal-0009.conf, journal-0008.conf, debs/ (read
#             only)
#   /w/out: results
set -uo pipefail
E=/w/essai; O=/w/out; R=/run/essai
NGINX=/opt/zimbra/common/sbin/nginx
H=mail.exemple.test
ok=0; ko=0
check() { if eval "$2"; then echo "PASS      $1"; ok=$((ok+1)); else echo "DIFF      $1"; ko=$((ko+1)); fi; }

# --- Our nginx, from the packages, and no other in the image ---------------------------------------------------------
for d in "$E"/debs/*.deb; do dpkg-deb -x "$d" / || { echo "dpkg-deb -x $d failed"; exit 1; }; done
for d in "$E"/debs/*.deb; do echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"; done | tee "$O/paquets.txt"
"$NGINX" -V > "$O/nginx-V.txt" 2>&1
check "our nginx (/opt/zimbra/common/sbin/nginx): 1.30.6, with PCRE, its libraries found, no other nginx" \
    'grep -qx "nginx version: nginx/1.30.6" "$O/nginx-V.txt" && grep -q -- "--with-pcre" "$O/nginx-V.txt" && ! ldd "$NGINX" | grep -q "not found" && ! command -v nginx > /dev/null'
# Paths built into the binary: the default error log is opened before the configuration is read.
install -d /opt/zimbra/log /opt/zimbra/data/tmp/nginx /etc/zcs-ng/nginx.d "$R"

# --- The server blocks, the two log blocks, the fake mailboxd ---------------------------------------------------------
openssl req -x509 -newkey rsa:2048 -nodes -subj "/CN=$H" -days 2 -keyout "$R/tls.key" -out "$R/tls.crt" > /dev/null 2>&1
python3 -I "$E/faux-mailboxd.py" 7070 "$O/mailboxd.log" & FAUX=$!
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:7070/ && break; sleep 0.2; done
D=$R/rendu
python3 -I "$E/rendre.py" "$E/gabarits" "$D" both 7070 > /dev/null || { echo "rendre.py failed"; exit 1; }
cp "$R/tls.key" "$R/tls.crt" "$D/"
# rendre.py writes an access_log of its own in the http context: the two log blocks take its place.
python3 -I - "$D/nginx.conf" << 'EOF'
import sys
path = sys.argv[1]
t = open(path, encoding="utf-8").read()
old = "    access_log %s/access.log;\n" % path.rsplit("/", 1)[0]
assert t.count(old) == 1, "access_log of rendre.py not found"
t = t.replace(old, "    include /w/essai/journal-0009.conf;\n    include /w/essai/journal-0008.conf;\n")
open(path, "w", encoding="utf-8").write(t)
EOF
check "nginx -t of our binary accepts the maps: named captures, and their use in the value with text" \
    '"$NGINX" -t -c "$D/nginx.conf" > "$O/nginx-t.log" 2>&1'
"$NGINX" -T -c "$D/nginx.conf" > "$O/nginx-T.txt" 2>&1
check "… the loaded configuration has both maps and both log_format" \
    'grep -q "map \$request_uri \$zcsng_log_request_uri" "$O/nginx-T.txt" && grep -q "map \$http_referer \$zcsng_log_referer" "$O/nginx-T.txt" && grep -q "log_format upstream " "$O/nginx-T.txt" && grep -q "log_format avant_0009 " "$O/nginx-T.txt"'
check "nginx starts" \
    '"$NGINX" -c "$D/nginx.conf" && for _ in $(seq 50); do curl -s -o /dev/null --resolve "$H:80:127.0.0.1" "http://$H/" && break; sleep 0.2; done'

# --- The requests -----------------------------------------------------------------------------------------------------
# req <n> <method> <scheme> <path> <referer: NONE for none, EMPTY for an empty header, else its value>
req() {
    local a=(-s -k -o /dev/null --path-as-is -X "$2" -A "essai-$1" --resolve "$H:80:127.0.0.1" --resolve "$H:443:127.0.0.1")
    case $5 in NONE) ;; EMPTY) a+=(-H "Referer;") ;; *) a+=(-H "Referer: $5") ;; esac
    curl "${a[@]}" "$3://$H$4"
}
# n | method | scheme | path | referer | path logged by 0009 (= as by 0008) | referer logged by 0009 (= as by 0008) | what
IFS= read -r -d '' CASES << 'EOF'
1|GET|http|/ng/?q=secret-1|NONE|/ng/?-|=|/ng/?q=…: the path, then "?-"
2|GET|http|/ng?q=secret-2|NONE|/ng?-|=|/ng?q=…
3|GET|http|/ngadmin/?q=secret-3|NONE|/ngadmin/?-|=|/ngadmin/?q=…
4|GET|http|/ngadmin?q=secret-4|NONE|/ngadmin?-|=|/ngadmin?q=…
5|GET|http|/ng/recherche/resultats?q=secret-5&n=20|NONE|/ng/recherche/resultats?-|=|a deep path, two parameters
6|GET|http|/ng/a%3Fb?q=secret-6|NONE|/ng/a%3Fb?-|=|an encoded "?" stays in the path
7|GET|http|/ng/?|NONE|/ng/?-|=|/ng/?: an empty query becomes "?-" too
8|GET|https|/ng/?q=secret-8|NONE|/ng/?-|=|over https (HTTP/2)
9|POST|http|/ng/envoi?q=secret-9|NONE|/ng/envoi?-|=|a POST
10|GET|http|/ngfoo?q=x|NONE|=|=|/ngfoo?q=x keeps its query
11|GET|http|/ngadminfoo?q=x|NONE|=|=|/ngadminfoo?q=x keeps its query
12|GET|http|/NG/?q=x|NONE|=|=|/NG/?q=x keeps its query: case matters
13|GET|http|/service/home/?x=y|NONE|=|=|/service/home/?x=y unchanged
14|GET|http|/ng/courrier|NONE|=|=|/ng/courrier, without "?": unchanged, without "?-"
15|GET|http|/ng|NONE|=|=|/ng, without "?": unchanged
16|GET|http|/|https://mail.exemple.test/ng/recherche?q=secret-16|=|https://mail.exemple.test/ng/recherche?-|Referer on /ng/…?q=…
17|GET|http|/|https://mail.exemple.test/ng/#secret-17|=|https://mail.exemple.test/ng/?-|Referer on /ng/…#frag
18|GET|http|/|https://mail.exemple.test/ngadmin?q=secret-18|=|https://mail.exemple.test/ngadmin?-|Referer on /ngadmin?…
19|GET|http|/service/home/?x=y|http://mail.exemple.test/ng/?q=secret-19|=|http://mail.exemple.test/ng/?-|request outside /ng kept, its Referer on /ng cut
20|GET|http|/|https://autre.exemple.test:8443/ng/?q=secret-20|=|https://autre.exemple.test:8443/ng/?-|Referer on /ng of another host, with port: cut too
21|GET|http|/|https://ailleurs.exemple.test/recherche?q=x|=|=|Referer to another host, outside /ng: unchanged
22|GET|http|/|https://mail.exemple.test/ngfoo?q=x|=|=|Referer on /ngfoo?…: unchanged
23|GET|http|/|https://mail.exemple.test/ng/courrier|=|=|Referer on /ng without "?" or "#": unchanged
24|GET|http|/|https://ailleurs.exemple.test/a"b?c|=|=|Referer with a double quote: same escaping
25|GET|http|/service/home/?x=y|NONE|=|=|no Referer: "-" as before
26|GET|http|/|EMPTY|=|-|empty Referer header: "" before, "-" after
EOF
CASES=${CASES%$'\n'}
while IFS='|' read -r n m s p r _ _ _; do req "$n" "$m" "$s" "$p" "$r"; done <<< "$CASES"
# A request line nginx cannot read: 400, without a URI.
python3 -I - << 'EOF'
import socket
with socket.create_connection(("127.0.0.1", 80)) as c:
    c.sendall(b"N'IMPORTE QUOI\r\n\r\n")
    c.recv(4096)
EOF
sleep 1

# --- The lines --------------------------------------------------------------------------------------------------------
check "as many lines in both logs" '[ "$(wc -l < "$O/avant.log")" = "$(wc -l < "$O/apres.log")" ] && [ -s "$O/apres.log" ]'
while IFS='|' read -r n m s p r pa ra what; do
    B=$(grep -F "\"essai-$n\"" "$O/avant.log"); A=$(grep -F "\"essai-$n\"" "$O/apres.log"); X=$B; found=1
    if [ "$pa" != = ]; then
        old="\"$m $s://$H$p HTTP/"; new="\"$m $s://$H$pa HTTP/"
        [[ $B == *"$old"* ]] || found=0; X=${X/"$old"/"$new"}
    fi
    if [ "$ra" != = ]; then
        case $r in EMPTY) rb="" ;; *) rb=$r ;; esac
        old="\"$rb\" \"essai-$n\""; new="\"$ra\" \"essai-$n\""
        [[ $B == *"$old"* ]] || found=0; X=${X/"$old"/"$new"}
    fi
    if [ "$pa" = = ] && [ "$ra" = = ]; then
        check "$n. $what: the line, byte for byte" '[ -n "$B" ] && [ "$A" = "$B" ]'
    else
        check "$n. $what" '[ -n "$B" ] && [ "$found" = 1 ] && [ "$A" = "$X" ]'
    fi
done <<< "$CASES"
check "27. unreadable request line (400): the line, byte for byte" \
    'b=$(grep -F "\" 400 " "$O/avant.log"); [ -n "$b" ] && [ "$(grep -c "" <<< "$b")" = 1 ] && [ "$(grep -F "\" 400 " "$O/apres.log")" = "$b" ]'
check "no \"secret\" in the 0009 log; in the 0008 one, one line per cut case" \
    '! grep -q secret "$O/apres.log" && [ "$(grep -c secret "$O/avant.log")" = 13 ]'
check "every 0009 line without \"?-\" is the 0008 one, byte for byte, except the empty Referer (26)" \
    'paste -d "\n" "$O/avant.log" "$O/apres.log" | while IFS= read -r b && IFS= read -r a; do [ "$a" = "$b" ] || [[ $a == *"?-"* ]] || [[ $a == *"\"essai-26\""* ]] || exit 1; done'

# --- The error log, which 0009 does not change ------------------------------------------------------------------------
kill "$FAUX"; wait "$FAUX" 2> /dev/null; sleep 0.5
req 30 GET http "/ng/?q=secret-30" NONE; sleep 0.5
check "28. mailboxd stopped: nginx's error_log keeps the whole request line (documented)" \
    'grep -qF "request: \"GET /ng/?q=secret-30 HTTP/1.1\"" "$D/error.log"'
check "… the 0009 access_log cuts it: /ng/?-, 502" \
    'grep -F "\"essai-30\"" "$O/apres.log" | grep -qF "/ng/?- HTTP/1.1\" 502 "'
cp "$D/error.log" "$O/error.log"
"$NGINX" -c "$D/nginx.conf" -s stop 2> /dev/null
echo "$ok PASS, $ko DIFF"
[ $ko = 0 ]
