#!/bin/sh
# Essai en conteneur (root) : prouve, au niveau de zmfixperms, le renversement du
# correctif « journaux » sur /var/log/zimbra.log et /var/log/zimbra-stats.log.
#
# Pourquoi cet essai. Sur la montée GA.9 -> GA 93, l'essai VM journaux-mode.sh a
# montré que zmfixperms (lancé à chaque mise à jour) tenait le dernier mot sur
# /var/log/zimbra.log et le reposait en syslog:adm 0644, écrasant zmsyslogsetup et
# logrotate déjà corrigés. Le correctif corrige CE bloc. Cet essai isole le bloc
# « if [ -d /var/log/ ]; then ... fi » tel qu'il est RÉELLEMENT dans le zmfixperms
# de chaque GA, l'exécute sur la branche Ubuntu (syslog_user=syslog, syslog_group=adm,
# zimbra_group=zimbra) contre des journaux préparés en syslog:adm 0644 — comme rsyslog
# les recrée après un effacement — puis compare avant (GA.9) et après (GA 93).
#
# C'est le banc unitaire rapide, complémentaire de l'essai VM journaux-mode.sh qui,
# lui, rejoue le zmfixperms complet de bout en bout sur une GA reconstruite.
#
# Usage :
#   zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>
# Les deux chemins pointent le fichier opt/zimbra/libexec/zmfixperms extrait du
# paquet zimbra-core de chaque GA (dpkg-deb -x <core>.deb DIR puis DIR/opt/zimbra/
# libexec/zmfixperms). À lancer en root dans un conteneur jetable : il écrit dans
# /var/log et crée les comptes syslog/zimbra au besoin.
set -u

AVANT="${1:?usage: zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>}"
APRES="${2:?usage: zmfixperms-journaux.sh <zmfixperms-GA.9> <zmfixperms-GA93>}"

fail() { echo "ARRÊT : $*" >&2; exit 2; }

[ -r "$AVANT" ] || fail "zmfixperms GA.9 illisible : $AVANT"
[ -r "$APRES" ] || fail "zmfixperms GA 93 illisible : $APRES"
[ "$(id -u)" = 0 ] || fail "à lancer en root (chown/chmod réels sur /var/log)"
[ -d /var/log ] || fail "/var/log absent"

# Comptes et groupes attendus sur une base Ubuntu : syslog (rédacteur rsyslog,
# groupe primaire adm) et zimbra. On ne crée que ce qui manque.
ensure_group() { getent group "$1" >/dev/null 2>&1 || groupadd "$1" || fail "groupadd $1"; }
ensure_user()  { id "$1" >/dev/null 2>&1 || useradd -M -N -s /usr/sbin/nologin -g "$2" "$1" || fail "useradd $1"; }
ensure_group adm
ensure_group zimbra
ensure_user syslog adm
ensure_user zimbra zimbra

# Le bloc /var/log, depuis « if [ -d /var/log/ ]; then » jusqu'au premier « fi » en
# colonne 0 (le fi du bloc ; les fi/done internes sont indentés).
extract_block() {
  awk '/^if \[ -d \/var\/log\/ \]; then/{f=1} f{print} f&&/^fi$/{exit}' "$1"
}

# rsyslog recrée les deux journaux en syslog:adm 0644 après un effacement.
prepare() {
  for zl in /var/log/zimbra.log /var/log/zimbra-stats.log; do
    rm -f "$zl"
    : > "$zl"
    chown syslog:adm "$zl"
    chmod 0644 "$zl"
  done
}

# Exécute le bloc réel du fichier donné, branche Ubuntu, dans un sous-shell isolé.
run_varlog_block() {
  _file="$1"
  _block=$(extract_block "$_file")
  [ -n "$_block" ] || fail "bloc /var/log introuvable dans $_file"
  (
    syslog_user=syslog; syslog_group=adm
    zimbra_user=zimbra; zimbra_group=zimbra
    printMsg() { :; }
    eval "$_block"
  )
}

state() { stat -c '%a %U:%G' "$1" 2>/dev/null; }

check_phase() {
  _label="$1"; _file="$2"; _elog="$3"; _estats="$4"
  prepare
  run_varlog_block "$_file"
  _slog=$(state /var/log/zimbra.log)
  _sstats=$(state /var/log/zimbra-stats.log)
  echo "-- $_label"
  echo "   zimbra.log       = $_slog (attendu $_elog)"
  echo "   zimbra-stats.log = $_sstats (attendu $_estats)"
  [ "$_slog" = "$_elog" ] && [ "$_sstats" = "$_estats" ]
}

echo "=== Essai zmfixperms journaux : renversement GA.9 -> GA 93 ==="
AV_OK=0; AP_OK=0

# AVANT (GA.9) : le bloc repose zimbra.log en syslog:adm 0644 et ne touche pas
# zimbra-stats.log, qui reste donc en syslog:adm 0644. Les deux world-readable.
if check_phase "AVANT (GA.9)" "$AVANT" "644 syslog:adm" "644 syslog:adm"; then
  echo "   => world-readable, ÉCART (défaut présent)"
  AV_OK=1
else
  echo "   => état AVANT inattendu"
fi

# APRES (GA 93) : les deux journaux en syslog:zimbra 0640, fermés au monde.
if check_phase "APRES (GA 93)" "$APRES" "640 syslog:zimbra" "640 syslog:zimbra"; then
  echo "   => 0640 syslog:zimbra sur les deux, CONFORME"
  AP_OK=1
else
  echo "   => état APRES inattendu"
fi

echo
if [ "$AV_OK" = 1 ] && [ "$AP_OK" = 1 ]; then
  echo "RENVERSEMENT PROUVÉ : ÉCART sur la GA.9, CONFORME sur la GA 93."
  exit 0
fi
echo "ÉCHEC : renversement non prouvé (AVANT=$AV_OK APRES=$AP_OK)."
exit 1
