#!/bin/bash
# Essay of zm-nginx-conf 0009 in a throwaway jammy container, as root (started by journal-ng.sh): our nginx, unpacked
# from the zimbra-nginx package, serves the web server blocks of the series (rendered by rendre.py, mail mode both) in
# front of a fake mailboxd. Each request is logged twice, by the log block of 0009 (apres.log) and by the log_format of
# 0008 (avant.log): the line of 0009 is that of 0008, the query of /ng and /ngadmin cut, nothing else.
#   /w/essai : this script, rendre.py, faux-mailboxd.py, gabarits/, journal-0009.conf, journal-0008.conf, debs/ (read
#              only)
#   /w/out : results
set -uo pipefail
E=/w/essai; O=/w/out; R=/run/essai
NGINX=/opt/zimbra/common/sbin/nginx
H=mail.exemple.test
ok=0; ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; ok=$((ok+1)); else echo "ÉCART     $1"; ko=$((ko+1)); fi; }

# --- Our nginx, from the packages, and no other in the image ---------------------------------------------------------
for d in "$E"/debs/*.deb; do dpkg-deb -x "$d" / || { echo "dpkg-deb -x $d a échoué"; exit 1; }; done
for d in "$E"/debs/*.deb; do echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"; done | tee "$O/paquets.txt"
"$NGINX" -V > "$O/nginx-V.txt" 2>&1
check "notre nginx (/opt/zimbra/common/sbin/nginx) : 1.30.6, avec PCRE, ses bibliothèques trouvées, aucun autre nginx" \
    'grep -qx "nginx version: nginx/1.30.6" "$O/nginx-V.txt" && grep -q -- "--with-pcre" "$O/nginx-V.txt" && ! ldd "$NGINX" | grep -q "not found" && ! command -v nginx > /dev/null'
# Paths built into the binary: the default error log is opened before the configuration is read.
install -d /opt/zimbra/log /opt/zimbra/data/tmp/nginx /etc/zcs-ng/nginx.d "$R"

# --- The server blocks, the two log blocks, the fake mailboxd ---------------------------------------------------------
openssl req -x509 -newkey rsa:2048 -nodes -subj "/CN=$H" -days 2 -keyout "$R/tls.key" -out "$R/tls.crt" > /dev/null 2>&1
python3 -I "$E/faux-mailboxd.py" 7070 "$O/mailboxd.log" & FAUX=$!
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:7070/ && break; sleep 0.2; done
D=$R/rendu
python3 -I "$E/rendre.py" "$E/gabarits" "$D" both 7070 > /dev/null || { echo "rendre.py a échoué"; exit 1; }
cp "$R/tls.key" "$R/tls.crt" "$D/"
# rendre.py writes an access_log of its own in the http context: the two log blocks take its place.
python3 -I - "$D/nginx.conf" << 'EOF'
import sys
path = sys.argv[1]
t = open(path, encoding="utf-8").read()
old = "    access_log %s/access.log;\n" % path.rsplit("/", 1)[0]
assert t.count(old) == 1, "access_log de rendre.py introuvable"
t = t.replace(old, "    include /w/essai/journal-0009.conf;\n    include /w/essai/journal-0008.conf;\n")
open(path, "w", encoding="utf-8").write(t)
EOF
check "nginx -t de notre binaire accepte les maps : captures nommées, et leur usage dans la valeur avec du texte" \
    '"$NGINX" -t -c "$D/nginx.conf" > "$O/nginx-t.log" 2>&1'
"$NGINX" -T -c "$D/nginx.conf" > "$O/nginx-T.txt" 2>&1
check "… la configuration chargée a les deux maps et les deux log_format" \
    'grep -q "map \$request_uri \$zcsng_log_request_uri" "$O/nginx-T.txt" && grep -q "map \$http_referer \$zcsng_log_referer" "$O/nginx-T.txt" && grep -q "log_format upstream " "$O/nginx-T.txt" && grep -q "log_format avant_0009 " "$O/nginx-T.txt"'
check "nginx démarre" \
    '"$NGINX" -c "$D/nginx.conf" && for _ in $(seq 50); do curl -s -o /dev/null --resolve "$H:80:127.0.0.1" "http://$H/" && break; sleep 0.2; done'

# --- The requests -----------------------------------------------------------------------------------------------------
# req <n> <method> <scheme> <path> <referer: AUCUN for none, VIDE for an empty header, else its value>
req() {
    local a=(-s -k -o /dev/null --path-as-is -X "$2" -A "essai-$1" --resolve "$H:80:127.0.0.1" --resolve "$H:443:127.0.0.1")
    case $5 in AUCUN) ;; VIDE) a+=(-H "Referer;") ;; *) a+=(-H "Referer: $5") ;; esac
    curl "${a[@]}" "$3://$H$4"
}
# n | method | scheme | path | referer | path logged by 0009 (= as by 0008) | referer logged by 0009 (= as by 0008) | what
IFS= read -r -d '' CASES << 'EOF'
1|GET|http|/ng/?q=secret-1|AUCUN|/ng/?-|=|/ng/?q=… : le chemin, puis « ?- »
2|GET|http|/ng?q=secret-2|AUCUN|/ng?-|=|/ng?q=…
3|GET|http|/ngadmin/?q=secret-3|AUCUN|/ngadmin/?-|=|/ngadmin/?q=…
4|GET|http|/ngadmin?q=secret-4|AUCUN|/ngadmin?-|=|/ngadmin?q=…
5|GET|http|/ng/recherche/resultats?q=secret-5&n=20|AUCUN|/ng/recherche/resultats?-|=|un chemin profond, deux paramètres
6|GET|http|/ng/a%3Fb?q=secret-6|AUCUN|/ng/a%3Fb?-|=|un « ? » encodé reste au chemin
7|GET|http|/ng/?|AUCUN|/ng/?-|=|/ng/? : une requête vide devient « ?- » aussi
8|GET|https|/ng/?q=secret-8|AUCUN|/ng/?-|=|en https (HTTP/2)
9|POST|http|/ng/envoi?q=secret-9|AUCUN|/ng/envoi?-|=|un POST
10|GET|http|/ngfoo?q=x|AUCUN|=|=|/ngfoo?q=x garde sa requête
11|GET|http|/ngadminfoo?q=x|AUCUN|=|=|/ngadminfoo?q=x garde sa requête
12|GET|http|/NG/?q=x|AUCUN|=|=|/NG/?q=x garde sa requête : la casse compte
13|GET|http|/service/home/?x=y|AUCUN|=|=|/service/home/?x=y inchangé
14|GET|http|/ng/courrier|AUCUN|=|=|/ng/courrier, sans « ? » : inchangé, sans « ?- »
15|GET|http|/ng|AUCUN|=|=|/ng, sans « ? » : inchangé
16|GET|http|/|https://mail.exemple.test/ng/recherche?q=secret-16|=|https://mail.exemple.test/ng/recherche?-|Referer en /ng/…?q=…
17|GET|http|/|https://mail.exemple.test/ng/#secret-17|=|https://mail.exemple.test/ng/?-|Referer en /ng/…#frag
18|GET|http|/|https://mail.exemple.test/ngadmin?q=secret-18|=|https://mail.exemple.test/ngadmin?-|Referer en /ngadmin?…
19|GET|http|/service/home/?x=y|http://mail.exemple.test/ng/?q=secret-19|=|http://mail.exemple.test/ng/?-|requête hors /ng gardée, son Referer en /ng coupé
20|GET|http|/|https://autre.exemple.test:8443/ng/?q=secret-20|=|https://autre.exemple.test:8443/ng/?-|Referer en /ng d'un autre hôte, avec port : coupé aussi
21|GET|http|/|https://ailleurs.exemple.test/recherche?q=x|=|=|Referer vers un autre hôte, hors /ng : inchangé
22|GET|http|/|https://mail.exemple.test/ngfoo?q=x|=|=|Referer en /ngfoo?… : inchangé
23|GET|http|/|https://mail.exemple.test/ng/courrier|=|=|Referer en /ng sans « ? » ni « # » : inchangé
24|GET|http|/|https://ailleurs.exemple.test/a"b?c|=|=|Referer avec un guillemet : même échappement
25|GET|http|/service/home/?x=y|AUCUN|=|=|sans Referer : « - » comme avant
26|GET|http|/|VIDE|=|-|en-tête Referer vide : « "" » avant, « "-" » après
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
check "autant de lignes dans les deux journaux" '[ "$(wc -l < "$O/avant.log")" = "$(wc -l < "$O/apres.log")" ] && [ -s "$O/apres.log" ]'
while IFS='|' read -r n m s p r pa ra what; do
    B=$(grep -F "\"essai-$n\"" "$O/avant.log"); A=$(grep -F "\"essai-$n\"" "$O/apres.log"); X=$B; found=1
    if [ "$pa" != = ]; then
        old="\"$m $s://$H$p HTTP/"; new="\"$m $s://$H$pa HTTP/"
        [[ $B == *"$old"* ]] || found=0; X=${X/"$old"/"$new"}
    fi
    if [ "$ra" != = ]; then
        case $r in VIDE) rb="" ;; *) rb=$r ;; esac
        old="\"$rb\" \"essai-$n\""; new="\"$ra\" \"essai-$n\""
        [[ $B == *"$old"* ]] || found=0; X=${X/"$old"/"$new"}
    fi
    if [ "$pa" = = ] && [ "$ra" = = ]; then
        check "$n. $what : la ligne, octet pour octet" '[ -n "$B" ] && [ "$A" = "$B" ]'
    else
        check "$n. $what" '[ -n "$B" ] && [ "$found" = 1 ] && [ "$A" = "$X" ]'
    fi
done <<< "$CASES"
check "27. ligne de requête illisible (400) : la ligne, octet pour octet" \
    'b=$(grep -F "\" 400 " "$O/avant.log"); [ -n "$b" ] && [ "$(grep -c "" <<< "$b")" = 1 ] && [ "$(grep -F "\" 400 " "$O/apres.log")" = "$b" ]'
check "aucun « secret » dans le journal de 0009 ; dans celui de 0008, une ligne par cas coupé" \
    '! grep -q secret "$O/apres.log" && [ "$(grep -c secret "$O/avant.log")" = 13 ]'
check "toute ligne de 0009 sans « ?- » est celle de 0008, octet pour octet, hors le Referer vide (26)" \
    'paste -d "\n" "$O/avant.log" "$O/apres.log" | while IFS= read -r b && IFS= read -r a; do [ "$a" = "$b" ] || [[ $a == *"?-"* ]] || [[ $a == *"\"essai-26\""* ]] || exit 1; done'

# --- The error log, which 0009 does not change ------------------------------------------------------------------------
kill "$FAUX"; wait "$FAUX" 2> /dev/null; sleep 0.5
req 30 GET http "/ng/?q=secret-30" AUCUN; sleep 0.5
check "28. mailboxd arrêté : l'error_log de nginx garde la ligne de requête entière (documenté)" \
    'grep -qF "request: \"GET /ng/?q=secret-30 HTTP/1.1\"" "$D/error.log"'
check "… l'access_log de 0009 la coupe : /ng/?-, 502" \
    'grep -F "\"essai-30\"" "$O/apres.log" | grep -qF "/ng/?- HTTP/1.1\" 502 "'
cp "$D/error.log" "$O/error.log"
"$NGINX" -c "$D/nginx.conf" -s stop 2> /dev/null
echo "$ok conformes, $ko écarts"
[ $ko = 0 ]
