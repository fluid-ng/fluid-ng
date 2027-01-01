#!/bin/bash
# Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essai de la course main.cf : le vrai kex_settings de l'installeur contre zmpostconf (écrit par zimbra).
# Usage (root, sur une VM d'essai jetable avec Zimbra ; jamais sur un serveur réel, il ôte et repose les deux clés) :
#   bash course-main-cf-essai.sh <fluid-ng-installer> <tours>
# Rouge sur l'installeur des GA 154, 157 et 158, sans le verrou (la perte A se compte en tours), vert avec lui : 0 et 0.
# Deux sens : (A) nos deux clés effacées par la copie de zmpostconf ; (B) une écriture de zimbra effacée par la nôtre.
set -u
INST=${1:-/usr/sbin/fluid-ng-installer}; N=${2:-30}
MC=/opt/zimbra/common/conf/main.cf
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "dispatch introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/f.sh"
# shellcheck disable=SC1091
source "$T/f.sh"
# le rechargement de Postfix est hors sujet ici, le reste de kex_settings est le vrai
_as=$(declare -f as_zimbra)
as_zimbra() { case $1 in "zmmtactl reload") return 0 ;; esac; eval "$1"; }
PC="$ZIMBRA/common/sbin/postconf -c $ZIMBRA/common/conf"
ZA=0; ZB=0; ok=0
MSL0=$($ZIMBRA/common/sbin/postconf -h message_size_limit 2>/dev/null)
for i in $(seq 1 "$N"); do
    # état de départ : les deux clés absentes (comme sur une installation neuve)
    $PC -X tls_eecdh_auto_curves tls_ffdhe_auto_groups >/dev/null 2>&1
    rm -f "$T/stop" "$T/ack"
    ( j=0; while [ ! -e "$T/stop" ]; do
        j=$((j + 1))
        if su zimbra -c "/opt/zimbra/bin/postconf -e message_size_limit=$((10240000 + j))" >/dev/null 2>&1; then echo "$j" > "$T/ack"; fi
      done ) &
    w=$!
    sleep 0.3
    kex_settings > "$T/out" 2>&1
    sleep 0.3
    : > "$T/stop"; wait "$w"
    a=$($PC -n tls_eecdh_auto_curves | wc -l); b=$($PC -n tls_ffdhe_auto_groups | wc -l)
    last=$(cat "$T/ack" 2>/dev/null || echo 0); got=$($PC -h message_size_limit 2>/dev/null)
    lostA=0; lostB=0
    { [ "$a" = 1 ] && [ "$b" = 1 ]; } || lostA=1
    [ "$got" = "$((10240000 + last))" ] || lostB=1
    ZA=$((ZA + lostA)); ZB=$((ZB + lostB))
    echo "tour $i : curves=$a ffdhe=$b ; dernier zimbra=$last lu=$got ; perdu A=$lostA B=$lostB"
done
su zimbra -c "/opt/zimbra/bin/postconf -e message_size_limit=$MSL0" >/dev/null 2>&1   # la clé de l'écrivain : remise comme avant
echo "RESULTAT : $N tours ; nos clés perdues (A) : $ZA ; écriture de zimbra perdue (B) : $ZB"
