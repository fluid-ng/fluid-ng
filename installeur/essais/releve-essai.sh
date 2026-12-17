#!/bin/bash
# Essays of the systemd units in failure, read before and after an upgrade: survey_failed and failed_check of
# fluid-ng-installer (the line of upgrade's checks), and the units part of compare_readings in
# outils/mariadb/mdb-commun.sh (the MariaDB migration), on stub lists. The installer's functions are read from the
# script itself (all before its dispatch); mdb-commun.sh is sourced; systemctl is a fake. Played by mise-a-jour.sh in
# a throwaway container, as root: survey_failed asks for /run/systemd/system, created here when absent.
#   bash installeur/essais/releve-essai.sh
# Needs bash, coreutils, awk. One line per check, « ok … » or « ÉCHEC … », then « releve-essai : N ok, M ÉCHEC »;
# code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer; MDB=$R/outils/mariadb/mdb-commun.sh
[ "$(id -u)" = 0 ] || { echo "ÉCHEC must be run as root, dans un conteneur jetable"; exit 1; }
for f in "$INST" "$MDB"; do [ -f "$f" ] || { echo "ÉCHEC $f absent"; exit 1; }; done
SD=/run/systemd/system; MADE=""
T=$(mktemp -d)
trap 'rm -rf "${T:?}"; [ -z "$MADE" ] || rmdir "$SD"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 4; fi; }
run() { # run <snippet>: the installer's functions loaded, the fake systemctl first in PATH; output in $T/out
  ( . "$T/fonctions.sh"; PATH=$T/bin:$PATH; set +e; eval "$1" ) > "$T/out" 2>&1
  RC=$?
}
is() { [ "$(cat "$T/out")" = "$1" ]; } # the whole output, exactly
lists() { # lists <name> <unit>...: $T/<name>, one unit a line, sorted as survey_failed sorts
  printf '%s\n' "${@:2}" | sed '/^$/d' | LC_ALL=C sort -u > "$T/$1"
}

# 1. failed_check <before> <after>: the line of upgrade's checks.
lists a1 b.socket; lists p1 b.socket c.service
run 'failed_check "$T/a1" "$T/p1"'
check "une unité de plus : ALERT qui la nomme, l'ancienne redite" \
  is "ALERT units failed since the upgrade: c.service (already failed before: b.socket); systemctl status <unit>"
lists a2 a.service b.socket; lists p2 b.socket
run 'failed_check "$T/a2" "$T/p2"'
check "une de moins, une restée : aucune de plus, l'ancienne redite" \
  is "failed units: none new (already failed before: b.socket)"
lists a3 a.service; lists p3 ""
run 'failed_check "$T/a3" "$T/p3"'
check "aucune après : aucune de plus" is "failed units: none new"
lists p4 c.service b.socket
run 'failed_check "$T/absent" "$T/p4"'
check "sans relevé d'avant, des unités après : ALERT qui les nomme" \
  is "ALERT failed units, no earlier list to compare with: b.socket c.service"
lists p5 ""
run 'failed_check "$T/absent" "$T/p5"'
check "sans relevé d'avant, aucune après : aucune" is "failed units: none"
run 'failed_check "$T/a1" "$T/absent"'
check "sans relevé d'après : non relevées" is "failed units: not collected (no systemd, or systemctl failed)"

# 2. survey_failed <file>: the names from systemctl, sorted and once each; nothing without systemd, nothing when
#    systemctl fails (no empty list, which would read « aucune »).
mkdir -p "$T/bin"
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/bash
[ ! -e "${SYSTEMCTL_ECHEC:-/nonexistent}" ] || exit 1
printf 'c.service loaded failed failed Essai C\nb.socket  loaded failed failed Essai B\nc.service loaded failed failed Essai C\n'
EOF
chmod 755 "$T/bin/systemctl"
if [ -d "$SD" ]; then
  echo "sauté sans systemd : $SD existe ici"
else
  run 'survey_failed "$T/s0"'
  check "sans systemd : rien d'écrit" eval '[ "$RC" = 0 ] && [ ! -e "$T/s0" ]'
  mkdir -p "$SD" && MADE=1
fi
run 'survey_failed "$T/s1"; cat "$T/s1"'
check "avec systemd : les noms, triés, une fois chacun" eval '[ "$RC" = 0 ] && [ "$(cat "$T/s1" | paste -sd" " -)" = "b.socket c.service" ]'
: > "$T/echec"
run 'echo ancien > "$T/s2"; export SYSTEMCTL_ECHEC=$T/echec; survey_failed "$T/s2"'
check "systemctl en échec : aucun fichier, pas une liste vide" eval '[ ! -e "$T/s2" ]'
run 'export SYSTEMCTL_ECHEC=$T/echec; survey_failed "$T/s3"; failed_check "$T/a1" "$T/s3"'
check "… et la ligne d'upgrade dit « non relevées », pas « aucune »" \
  is "failed units: not collected (no systemd, or systemctl failed)"
run 'survey_failed "$T/s4"; failed_check "$T/a1" "$T/s4"'
check "de survey_failed à failed_check : c.service nouvelle, b.socket ancienne" \
  is "ALERT units failed since the upgrade: c.service (already failed before: b.socket); systemctl status <unit>"

# 3. compare_readings of the MariaDB migration: the readings of before and after the same but for failed-*.txt.
W=$T/mdb; mkdir -p "$W"
for k in avant apres; do
  printf 'zimbra\n' > "$W/bases-$k.txt"
  printf 'zimbra.mailbox\t3\n' > "$W/tables-$k.txt"
  printf '1\t5\t10\n' > "$W/boites-$k.txt"
  printf 'zimbra.mailbox\t0123\n' > "$W/empreintes-$k.txt"
  printf 'root@localhost\nzimbra@localhost\n' > "$W/comptes-$k.txt"
  printf 'sql_mode\tNO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION\ncharacter_set_server\tutf8mb4\ncollation_server\tutf8mb4_general_ci\nexplicit_defaults_for_timestamp\t0\nlower_case_table_names\t0\ndefault_storage_engine\tInnoDB\n' > "$W/vars-$k.txt"
done
mdb() { # mdb <snippet>: mdb-commun.sh sourced, fail and alert as migration-11.4.sh defines them; output in $T/out
  ( ZIMBRA=$T/zimbra; W=$W; . "$MDB"; fail() { echo "ÉCHEC $*"; }; alert() { echo "ALERT $*"; }
    set +e; eval "$1" ) > "$T/out" 2>&1
  RC=$?
}
printf 'b.socket\n' > "$W/failed-avant.txt"; printf 'b.socket\nc.service\n' > "$W/failed-apres.txt"
mdb 'compare_readings avant apres'
check "migration, une unité de plus : ALERT, nommée ; rien d'autre en ALERT ni en ÉCHEC" \
  eval 'grep -qxF "ALERT 1 unité(s) systemd en échec après, et pas avant (systemctl status <unité>)" "$T/out" && grep -qx "   c.service" "$T/out" && [ "$(grep -c "^ALERT" "$T/out")" = 1 ] && ! grep -q "^ÉCHEC" "$T/out"'
printf 'b.socket\n' > "$W/failed-apres.txt"
mdb 'compare_readings avant apres'
check "migration, aucune de plus : la ligne le dit, aucune ALERT" \
  eval 'grep -qxF "unités en échec : aucune de plus qu'"'"'avant (1 avant)" "$T/out" && ! grep -q "^ALERT\|^ÉCHEC" "$T/out"'
rm -f "$W/failed-avant.txt" "$W/failed-apres.txt"
mdb 'compare_readings avant apres'
check "migration sans systemd (aucun relevé) : rien des unités" eval '! grep -q "unité" "$T/out" && ! grep -q "^ALERT\|^ÉCHEC" "$T/out"'

echo "releve-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
