#!/bin/bash
# Essays of « zcs-ng-installer init »: the answers file of a first installation from three questions (and the networks of
# the consoles). The function init_answers is read from the script itself (all before its dispatch). What is checked:
#  - the three questions, answered, write HOSTNAME, DOMAIN and FIREWALL; the file is 0600, and no other key is written;
#  - an empty answer takes the default (the domain is the host name without its first label; the firewall, yes);
#  - ADMIN_NETWORKS is written only when given, and checked (an address or a range);
#  - a name that is not a full host name, a firewall word that is none, a bad network: refused, nothing written;
#  - an answers file that exists is never overwritten;
#  - what init writes, load_answers reads.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/init-essai.sh                      (the installer next to it)
#   INST=<another zcs-ng-installer> bash installeur/essais/init-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « init-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 022
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/zcs-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de zcs-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
ini() { # ini <file> <answers, one per line>: init_answers, its input from the lines; its output (stderr and stdout)
    local f=$1; shift
    printf '%s\n' "$@" | ( cd "$T" && INIT_ANY_USER=1 bash -c 'source "$1" >/dev/null 2>&1; LOG=/dev/null; hostname() { echo mail.defaut.example; }; init_answers "$2"' _ "$T/fonctions.sh" "$f" 2>&1 )
}
f=$T/a.conf
out=$(ini "$f" mail.example.org example.org external "10.0.0.0/24 192.0.2.7")
[ "$(grep -v '^#' "$f")" = "$(printf 'HOSTNAME=mail.example.org\nDOMAIN=example.org\nFIREWALL=external\nADMIN_NETWORKS=10.0.0.0/24 192.0.2.7')" ] \
    && ok "les réponses sont écrites : HOSTNAME, DOMAIN, FIREWALL, ADMIN_NETWORKS, rien d'autre" || ko "fichier : $(cat "$f" 2>&1 | grep -v '^#')"
[ "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")" = 600 ] && ok "le fichier est en 0600" || ko "droits du fichier"
f=$T/b.conf
out=$(ini "$f" "" "" "" "")
[ "$(grep -v '^#' "$f")" = "$(printf 'HOSTNAME=mail.defaut.example\nDOMAIN=defaut.example\nFIREWALL=yes')" ] \
    && ok "des réponses vides prennent les défauts : le nom du serveur, son domaine sans le premier mot, yes, pas de réseau" || ko "défauts : $(grep -v '^#' "$f" 2>&1)"
out=$(ini "$f" a b c d); grep -q "exists already" <<<"$out" && ok "un fichier qui existe n'est jamais écrasé" || ko "fichier écrasé : $out"
f=$T/c.conf; out=$(ini "$f" "localhost" "x.org" "yes" ""); grep -q "not a full host name" <<<"$out" && [ ! -e "$f" ] && ok "ROUGE : un nom sans point est refusé, rien n'est écrit" || ko "nom sans point accepté : $out"
f=$T/d.conf; out=$(ini "$f" "mail.example.org" "" "peut-être" ""); grep -q "yes, no or external" <<<"$out" && [ ! -e "$f" ] && ok "un mot de pare-feu inconnu est refusé" || ko "mot de pare-feu : $out"
f=$T/e.conf; out=$(ini "$f" "mail.example.org" "" "yes" "pas-un-reseau"); grep -q "neither an address nor a range" <<<"$out" && [ ! -e "$f" ] && ok "un réseau qui n'en est pas un est refusé" || ko "réseau : $out"
f=$T/f.conf; ini "$f" mail.example.org example.org yes "" >/dev/null
out=$( ( cd "$T" && bash -c 'source "$1" >/dev/null 2>&1; LOG=/dev/null; MODULE_PREFIX=fluid-ng; load_answers "$2" >/dev/null; echo "H=$HOSTNAME D=$DOMAIN FW=$FIREWALL A=$ADMIN"' _ "$T/fonctions.sh" "$f" 2>&1 ) )
[ "$out" = "H=mail.example.org D=example.org FW=yes A=admin@example.org" ] && ok "VERT : ce que init écrit, load_answers le lit" || ko "load_answers : $out"
echo "init-essai : $((nb - ko)) ok, $ko ÉCHEC"; [ "$ko" = 0 ]
