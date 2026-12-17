#!/bin/bash
# Essay of zm-nginx-conf 0008 in a throwaway noble container, as root (started by ngadmin-hors-proxy.sh): the web
# server blocks of ports 80, 443 and 3443 (client certificate), rendered by rendre.py, under stock nginx, in front of a
# fake mailboxd. For each
# variant of the templates (tag: the base tag; 0007: the series without 0008; 0008: the series) and two mail modes
# (redirect, the installer's; both, where port 80 serves pages), whether a request to the console path, with a
# cookie of the console, reaches mailboxd.
#   /w/essai : this script, rendre.py, faux-mailboxd.py, the console route, gabarits-<variant>/ (read only)
#   /w/out : results
set -uo pipefail
E=/w/essai; O=/w/out; R=/run/essai
ok=0; ko=0
check() { if eval "$2"; then echo "CONFORME  $1"; ok=$((ok+1)); else echo "ÉCART     $1"; ko=$((ko+1)); fi; }

# --- nginx, from noble's release pocket only (2024): nothing published less than eight days ago ------------------------
# fr.archive.ubuntu.com, a mirror of every pocket: an outage of archive.ubuntu.com stops no test; ports (arm64)
# stays.
case $(dpkg --print-architecture) in
    amd64) mirror=http://fr.archive.ubuntu.com/ubuntu ;;
    *) mirror=http://ports.ubuntu.com/ubuntu-ports ;;
esac
rm -f /etc/apt/sources.list.d/*
echo "deb $mirror noble main universe" > /etc/apt/sources.list
# The package must not start its service: nginx is started below, on the rendered configuration.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d; chmod 755 /usr/sbin/policy-rc.d
apt-get -q update > "$O/apt.log" 2>&1
DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends nginx curl openssl python3 >> "$O/apt.log" 2>&1 \
    || { echo "apt-get install a échoué"; tail -n 5 "$O/apt.log"; exit 1; }
dpkg-query -W -f='${Package} ${Version}\n' nginx curl | tee "$O/versions.txt"
pkill nginx 2>/dev/null

# --- The routes directory, with the console's route as fluid-ng-admin-config install puts it ---------------------------
install -d "$R" /etc/zcs-ng/nginx.d
cp "$E/fluid-ng-admin.admin.conf" /etc/zcs-ng/nginx.d/
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=mail.exemple.test -days 2 \
    -keyout "$R/tls.key" -out "$R/tls.crt" > /dev/null 2>&1
LOG=$O/mailboxd.log; : > "$LOG"
python3 -I "$E/faux-mailboxd.py" 7070 "$LOG" &
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:7070/ && break; sleep 0.2; done

COOKIE='Cookie: ngadmin_session=temoin; ngadmin_csrf=temoin'
# probe <token> <http|https> <host> <path> [port]: the status, the body in $R/body, the Location in $R/location.
probe() {
    local port=${5:-443} at=""; [ "$2" = http ] && port=${5:-80}
    [ -n "${5:-}" ] && at=":$5"
    curl -sk -o "$R/body" -w '%{http_code} %{redirect_url}' --resolve "$3:$port:127.0.0.1" -H "$COOKIE" \
        "$2://$3$at$4?t=$1" > "$R/out"
    read -r code location < "$R/out"; echo "${location:-}" > "$R/location"; echo "$code"
}
reached() { grep -q "?t=$1 cookie-console\$" "$LOG"; }
by_proxy() { grep -q '<center>nginx</center>' "$R/body"; }
by_mailboxd() { grep -q '^faux-mailboxd 404$' "$R/body"; }
start() {
    D=$R/$1-$2
    python3 -I "$E/rendre.py" "$E/gabarits-$1" "$D" "$2" 7070 > /dev/null || return 1
    cp "$R/tls.key" "$R/tls.crt" "$D/"
    nginx -t -c "$D/nginx.conf" > "$O/nginx-t-$1-$2.log" 2>&1 || return 1
    nginx -c "$D/nginx.conf" || return 1
    for _ in $(seq 50); do curl -sk -o /dev/null --resolve mail.exemple.test:443:127.0.0.1 https://mail.exemple.test/ && return 0; sleep 0.2; done
    return 1
}
stop() {
    nginx -c "$D/nginx.conf" -s stop 2> /dev/null
    for _ in $(seq 50); do [ -e "$D/nginx.pid" ] || return 0; sleep 0.2; done
}

for v in tag 0007 0008; do
  for m in redirect both; do
    echo "--- gabarits $v, mode $m"
    check "nginx -t accepte la configuration rendue, nginx démarre" 'start $v $m'
    [ -e "$D/nginx.pid" ] || continue
    for h in mail.exemple.test vhost.exemple.test; do
        bloc=$([ $h = mail.exemple.test ] && echo "par défaut" || echo "du domaine virtuel")
        for p in /ngadmin/connexion /ngadmin; do
            t=$v-$m-https-$h-$p
            code=$(probe "$t" https $h "$p")
            if [ $v = 0008 ]; then
                check "443, bloc $bloc, $p : 404 du proxy, rien chez mailboxd" '[ "$code" = 404 ] && by_proxy && ! reached "$t"'
            else
                check "443, bloc $bloc, $p : témoin, la requête et le cookie de la console arrivent à mailboxd" \
                    '[ "$code" = 404 ] && by_mailboxd && reached "$t"'
            fi
        done
        t=$v-$m-http-$h
        code=$(probe "$t" http $h /ngadmin/connexion)
        if [ $m = redirect ]; then
            check "80, bloc $bloc, /ngadmin/connexion : renvoi vers https, rien chez mailboxd" \
                '[ "$code" = 302 ] && grep -q "^https://$h/ngadmin/connexion" "$R/location" && ! reached "$t"'
        elif [ $v = 0008 ]; then
            check "80, bloc $bloc, /ngadmin/connexion : 404 du proxy, rien chez mailboxd" '[ "$code" = 404 ] && by_proxy && ! reached "$t"'
        else
            check "80, bloc $bloc, /ngadmin/connexion : témoin, arrive à mailboxd" '[ "$code" = 404 ] && by_mailboxd && reached "$t"'
        fi
        # The client certificate port: everything but /certauth answers 403 at the proxy, 0008 or not.
        t=$v-$m-sso-$h
        code=$(probe "$t" https $h /ngadmin/connexion 3443)
        check "3443, bloc $bloc, /ngadmin/connexion : 403 du proxy, rien chez mailboxd" '[ "$code" = 403 ] && by_proxy && ! reached "$t"'
    done
    # Controls: the fake mailboxd answers behind this configuration, and the stop takes nothing beyond its path.
    for p in /service/home/ /ngadminx; do
        t=$v-$m-controle-$p
        code=$(probe "$t" https mail.exemple.test "$p")
        check "443, $p : contrôle, arrive à mailboxd" '[ "$code" = 404 ] && by_mailboxd && reached "$t"'
    done
    stop
  done
done

# --- A module route for the console path on port 443 --------------------------------------------------------------
echo "--- une route de module pour /ngadmin/ dans *.https.conf"
echo 'location ^~ /ngadmin/ { return 200 "module\n"; }' > /etc/zcs-ng/nginx.d/essai.https.conf
for v in 0007 0008; do
    D=$R/$v-module; python3 -I "$E/rendre.py" "$E/gabarits-$v" "$D" redirect 7070 > /dev/null; cp "$R/tls.key" "$R/tls.crt" "$D/"
    nginx -t -c "$D/nginx.conf" > "$O/nginx-t-$v-module.log" 2>&1; rc=$?
    if [ $v = 0008 ]; then
        check "gabarits 0008 : nginx -t refuse, « duplicate location »" '[ $rc != 0 ] && grep -q "duplicate location \"/ngadmin/\"" "$O/nginx-t-$v-module.log"'
    else
        check "gabarits 0007 : témoin, nginx -t l'accepte (la route servirait sur 443)" '[ $rc = 0 ]'
    fi
done
rm -f /etc/zcs-ng/nginx.d/essai.https.conf

echo "conteneur : $ok conformes, $ko écarts"
[ $ko = 0 ]
