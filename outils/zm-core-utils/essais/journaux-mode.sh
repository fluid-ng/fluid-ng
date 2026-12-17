#!/bin/bash
# Essai témoin du correctif des modes de journaux (zm-core-utils 0008/0009).
# À lancer EN ROOT sur une VM / un conteneur Zimbra installé (rsyslog + logrotate + zmfixperms).
# GA de base = témoin (0644, un compte non-zimbra lit) ; cible = conforme (0640 groupe zimbra, il ne lit plus).
#
# Vérifie :
#   1. zimbra.log et zimbra-stats.log sont en 0640, groupe zimbra ;
#   2. un processus en zimbra lit encore zimbra.log (le logger : zmswatch/zmlogprocess tournent en zimbra) ;
#   3. un compte NON zimbra (ici nobody, comme un compte de service de module) ne peut PAS le lire ;
#   4. après « logrotate -f », le fichier tourné garde 0640 et le groupe zimbra ;
#   5. après un rm + un message, rsyslog le recrée en syslog:adm 0640 (défaut SÛR, documenté : pas
#      d'ouverture au monde), puis zmfixperms remet syslog:zimbra 0640.
# v2 (2026-11-10): after the rm of step 5, rsyslog is sent a HUP. It keeps writing to the open, now deleted, file
# and recreates /var/log/zimbra.log only when it reopens it; without the HUP the file stayed absent, zmfixperms had
# nothing to fix, and step 5 failed on every GA.
set -u
[ "$(id -u)" = 0 ] || { echo "à lancer en root" >&2; exit 2; }
ZL=/var/log/zimbra.log; ZS=/var/log/zimbra-stats.log
code=0
ok(){ echo "  OK   $*"; }
ko(){ echo "  ÉCHEC $*"; code=1; }
infos(){ stat -c '%a %U:%G' "$1" 2>/dev/null; }

echo "== 1. mode et groupe à chaud =="
for f in "$ZL" "$ZS"; do
  [ -f "$f" ] || { ko "$f absent"; continue; }
  read -r m og <<<"$(stat -c '%a %U:%G' "$f")"
  g=${og#*:}
  { [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "$f = $m $og" || ko "$f = $m $og (attendu 640 …:zimbra)"
done

echo "== 2. le logger (zimbra) lit =="
if su -s /bin/sh zimbra -c "head -c1 '$ZL' >/dev/null 2>&1"; then ok "zimbra lit $ZL"; else ko "zimbra ne lit pas $ZL"; fi

echo "== 3. un compte non-zimbra (nobody) ne lit pas =="
if su -s /bin/sh nobody -c "head -c1 '$ZL' >/dev/null 2>&1"; then ko "nobody LIT $ZL (world-read pas fermé)"; else ok "nobody ne lit pas $ZL"; fi

echo "== 4. rotation forcée : mode et groupe gardés =="
if logrotate -f /etc/logrotate.d/zimbra >/dev/null 2>&1; then
  sleep 1; read -r m og <<<"$(stat -c '%a %U:%G' "$ZL")"; g=${og#*:}
  { [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "après rotation $ZL = $m $og" || ko "après rotation $ZL = $m $og"
else ko "logrotate -f a échoué"; fi

echo "== 5. recréation par rsyslog, puis reprise par zmfixperms =="
rm -f "$ZL"
systemctl kill -s HUP rsyslog.service 2>/dev/null || kill -HUP "$(cat /run/rsyslogd.pid 2>/dev/null)" 2>/dev/null
sleep 1; logger -p local0.info "essai zcs-ng journaux-mode $$"; sleep 2
if [ -f "$ZL" ]; then
  echo "   rsyslog a recréé $ZL = $(infos "$ZL") (syslog:adm 0640 attendu — défaut sûr, pas de world-read)"
  read -r m _ <<<"$(stat -c '%a %U:%G' "$ZL")"
  [ "$m" = 640 ] && ok "pas de world-read dans le creux ($m)" || ko "mode $m dans le creux (attendu 640)"
else echo "   (rsyslog n'a pas recréé tout de suite ; on continue)"; fi
echo "   zmfixperms…"
/opt/zimbra/libexec/zmfixperms >/dev/null 2>&1
read -r m og <<<"$(stat -c '%a %U:%G' "$ZL")"; g=${og#*:}
{ [ "$m" = 640 ] && [ "$g" = zimbra ]; } && ok "zmfixperms a remis $ZL = $m $og" || ko "zmfixperms : $ZL = $m $og (attendu 640 …:zimbra)"

echo "== 6. nginx.log (secondaire) =="
if [ -f /opt/zimbra/log/nginx.log ]; then
  read -r m _ <<<"$(stat -c '%a %U:%G' /opt/zimbra/log/nginx.log)"
  [ "$m" = 640 ] && ok "nginx.log = $m" || ko "nginx.log = $m (attendu 640)"
else echo "  (pas de nginx.log sur cet hôte)"; fi

[ "$code" = 0 ] && echo "JOURNAUX : conforme" || echo "JOURNAUX : NON conforme"
exit $code
