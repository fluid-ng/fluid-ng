#!/bin/bash
# Essay of zm-mta 0003: cbpolicyd binds 127.0.0.1 (cbpolicyd.conf.in, host=), not the name « localhost »: with ::1
# in the resolution of localhost and IPv6 switched off, the name gives an address the host cannot bind and the service does not start.
#   outils/zm-mta/essais/cbpolicyd-ecoute.sh <zm-mta git tree> [revision, default HEAD]
# Red on the series without 0003 (HEAD~1). Reads the tree with git. The three states (::1 first with IPv6 on, ::1 with IPv6 off,
# 127.0.0.1 alone), the sending, the limit and the refusal are played on a VM.
set -u
M=$(cd "${1:?zm-mta tree}" && pwd); REV=${2:-HEAD}
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
c=$(git -C "$M" show "$REV:cbpolicyd.conf.in") || { echo "cbpolicyd.conf.in absent de $REV"; exit 2; }
t "cbpolicyd listens on 127.0.0.1" '[ "$(grep -c "^host=127\.0\.0\.1\$" <<<"$c")" = 1 ]'
t "no other host= line" '[ "$(grep -c "^host=" <<<"$c")" = 1 ]'
t "the port stays the one of zmconfigd" 'grep -q "^port=%%zimbraCBPolicydBindPort%%\$" <<<"$c"'
echo "cbpolicyd-ecoute : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
