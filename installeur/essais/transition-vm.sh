#!/bin/bash
# The removal of the empty packages of transition on a test server, with the real apt and dpkg (docs/installeur.md, "Empty
# packages of transition"): transition_remove of fluid-ng-installer, run as root, on a server where the nine zcs-ng-<module>
# are installed beside the nine fluid-ng-<module>. It proves three things: the system accounts stay, the settings and
# the data stay, a second pass changes nothing. Prints only counts, names of our packages and « ok » or « ÉCHEC »: no
# account name of the server, no address, no content (the sums and the lists stay in the run's directory).
#   sudo bash transition-vm.sh <installer> [<run directory>]     the directory must not exist; default /root/essai/transition
# Reads of the state, in <run>/{avant,passe1,passe2}: accounts and groups of ours (name, ids, home, shell), packages and
# marks, units, the sums of the settings, the paths with owner and mode of the data (neither size nor date: a running
# module writes), dpkg --verify of our packages, apt-get -s autoremove. Any ÉCHEC: code 1.
set -u
umask 077
INST=${1:?installer}; RUN=${2:-/root/essai/transition}
[ "$(id -u)" = 0 ] || { echo "ÉCHEC root attendu"; exit 1; }
[ ! -e "$RUN" ] || { echo "ÉCHEC $RUN existe déjà"; exit 1; }
mkdir -p "$RUN"
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$RUN/fonctions.sh"
ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); fi; }

releve() { # releve <tag>: the readings, in $RUN/<tag>/
  local t=$RUN/$1 d
  mkdir -p "$t"
  getent passwd | awk -F: '$1 ~ /^(fluid-ng|zcs-ng)-/ { print $1, $3, $4, $6, $7 }' | LC_ALL=C sort > "$t/comptes"
  getent group | awk -F: '$1 ~ /^(fluid-ng|zcs-ng)-/ { print $1, $3, $4 }' | LC_ALL=C sort > "$t/groupes"
  dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' 'fluid-ng-*' 'zcs-ng-*' 2> /dev/null | LC_ALL=C sort > "$t/paquets"
  { apt-mark showmanual; } 2> /dev/null | grep -E '^(fluid|zcs)-ng-' | LC_ALL=C sort > "$t/manuels"
  { apt-mark showauto; } 2> /dev/null | grep -E '^(fluid|zcs)-ng-' | LC_ALL=C sort > "$t/auto"
  systemctl list-units --all --plain --no-legend --no-pager 'fluid-ng-*' 'zcs-ng-*' 2> /dev/null | awk '{ print $1, $3, $4 }' | LC_ALL=C sort > "$t/unites"
  systemctl list-unit-files --plain --no-legend --no-pager 'fluid-ng-*' 'zcs-ng-*' 2> /dev/null | awk '{ print $1, $2 }' | LC_ALL=C sort > "$t/fichiers-unites"
  # No restart: the main process of each unit of ours and of Zimbra's mailboxd (their PIDs), and the listeners (address and port).
  { for d in $(systemctl list-units --all --plain --no-legend --no-pager 'fluid-ng-*' 'zcs-ng-*' 2> /dev/null | awk '{ print $1 }'); do
      echo "$d $(systemctl show -p MainPID --value "$d" 2> /dev/null)"; done
    echo "mailboxd $(pgrep -f 'mailboxd' | LC_ALL=C sort | paste -sd, -)"; } | LC_ALL=C sort > "$t/pids"
  ss -ltnH 2> /dev/null | awk '{ print $4 }' | LC_ALL=C sort > "$t/ecouteurs"
  : > "$t/reglages"; : > "$t/donnees"
  for d in /etc/fluid-ng /etc/fluid-ng-* /etc/zcs-ng /etc/zcs-ng-* /etc/systemd/system/fluid-ng-*; do
    [ -e "$d" ] && find "$d" -xdev -type f -exec sha256sum {} + 2> /dev/null >> "$t/reglages"
    [ -e "$d" ] && find "$d" -xdev -type l -printf '%p -> %l\n' >> "$t/reglages"
  done
  for d in /var/lib/fluid-ng /var/lib/fluid-ng-* /var/lib/zcs-ng /var/lib/zcs-ng-* /usr/lib/fluid-ng /usr/lib/fluid-ng-* /opt/fluid-ng*; do
    [ -e "$d" ] && find "$d" -xdev -printf '%p %y %m %U:%G\n' 2> /dev/null >> "$t/donnees"
  done
  LC_ALL=C sort -o "$t/reglages" "$t/reglages"; LC_ALL=C sort -o "$t/donnees" "$t/donnees"
  dpkg --verify $(dpkg-query -W -f='${Package}\n' 'fluid-ng-*' 2> /dev/null) 2>&1 | LC_ALL=C sort > "$t/verifie"
  apt-get -s autoremove 2> /dev/null | sed -n 's/^Remv \([^ ]*\).*/\1/p' | LC_ALL=C sort > "$t/autoremove"
}
passe() { # passe <tag>: transition_remove, its words and its bilan in $RUN/<tag>-dit
  ( . "$RUN/fonctions.sh"; LOG=$RUN/installeur.log; STATE=$RUN/etat; mkdir -p "$STATE"
    CHECKS=(); set +e; transition_remove "$RUN/$1"; echo "=="; [ ${#CHECKS[@]} = 0 ] || printf '%s\n' "${CHECKS[@]}" ) > "$RUN/$1-dit" 2>&1
}
meme() { cmp -s "$RUN/$1/$3" "$RUN/$2/$3"; }   # meme <A> <B> <file>

releve avant
mkdir -p "$RUN/passe1"
( . "$RUN/fonctions.sh"; set +e; transition_candidates | paste -sd' ' - ) > "$RUN/candidats" 2>&1
echo "avant : $(grep -c '^ii  zcs-ng-' "$RUN/avant/paquets") paquet(s) vide(s) zcs-ng-* installé(s), $(grep -c '^ii  fluid-ng-' "$RUN/avant/paquets") fluid-ng-*, $(wc -l < "$RUN/avant/comptes" | tr -d ' ') compte(s) de nos modules"
check "les neuf paquets vides sont candidats" test "$(wc -w < "$RUN/candidats" | tr -d ' ')" = 9
# The two empty packages that apt installed as dependencies (automatic) are the only ones autoremove would already take.
check "avant : autoremove ne propose ni fluid-ng, ni zimbra" bash -c "! grep -qE '^(fluid-ng|zimbra)' '$RUN/avant/autoremove'"

passe passe1
echo "passe 1 : $(sed -n '/^==$/,$p' "$RUN/passe1-dit" | tail -n +2)"
releve passe1
check "passe 1 : aucune ALERT" bash -c "! grep -q ALERT '$RUN/passe1-dit'"
check "passe 1 : plus aucun zcs-ng-* installé ni à moitié (dpkg -l)" bash -c "! grep -q ' zcs-ng-' '$RUN/passe1/paquets'"
check "passe 1 : les neuf fluid-ng-* sont toujours installés, aux mêmes versions" bash -c "diff <(grep ' fluid-ng-' '$RUN/avant/paquets') <(grep ' fluid-ng-' '$RUN/passe1/paquets') > /dev/null && [ \$(grep -c '^ii  fluid-ng-' '$RUN/passe1/paquets') -ge 9 ]"
check "passe 1 : exactement les neuf paquets vides retirés, rien d'autre" bash -c "[ \"\$(diff '$RUN/avant/paquets' '$RUN/passe1/paquets' | grep -c '^[<>]')\" = 9 ] && ! { diff '$RUN/avant/paquets' '$RUN/passe1/paquets' | grep '^[<>]' | grep -v '^< ii  zcs-ng-' | grep -q .; }"
for f in comptes groupes unites fichiers-unites reglages donnees verifie manuels pids ecouteurs; do
  case $f in
    pids) w="aucun redémarrage : les PID des unités de nos modules et de mailboxd" ;;
    ecouteurs) w="les écouteurs" ;;
    comptes) w="les comptes système de nos modules" ;;
    groupes) w="les groupes" ;;
    unites) w="les unités, avec leur état actif" ;;
    fichiers-unites) w="les fichiers d'unités" ;;
    reglages) w="les réglages (sommes de /etc)" ;;
    donnees) w="les données (chemins, propriétaires, droits)" ;;
    verifie) w="dpkg --verify de nos paquets" ;;
    manuels) w="les marques manuelles des fluid-ng-*" ;;
  esac
  if [ $f = manuels ]; then
    check "passe 1 : $w : les fluid-ng-* tous manuels" bash -c "[ -z \"\$(grep '^fluid-ng-' '$RUN/passe1/auto')\" ]"
  else
    check "passe 1 : $w, inchangés" meme avant passe1 $f
  fi
done
check "passe 1 : autoremove ne propose plus rien de nous ni de zimbra" bash -c "! grep -qE '^(fluid-ng|zcs-ng|zimbra)' '$RUN/passe1/autoremove'"

passe passe2
releve passe2
check "passe 2 : rien à retirer, dit" grep -q 'empty packages of transition: none left' "$RUN/passe2-dit"
for f in comptes groupes paquets manuels auto unites fichiers-unites reglages donnees verifie autoremove pids ecouteurs; do
  check "passe 2 : $f identiques à la passe 1" meme passe1 passe2 $f
done
check "passe 2 : aucun apt-get lancé (pas de journal de retrait)" test ! -e "$RUN/passe2/transition-retrait.log"
echo "transition-vm : $ok ok, $ko ÉCHEC (relevés : $RUN)"
[ $ko = 0 ]
