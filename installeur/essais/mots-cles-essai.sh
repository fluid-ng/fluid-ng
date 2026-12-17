#!/bin/bash
# Essays of the answers-file keywords of fluid-ng-installer: FIREWALL, HSTS, SPELL, CONVERT, OFFICE, APT_REPOSITORY
# and ROLE are kept in English inside (yes|no|external, auto, local|remote, fluid-ng|zimbra-mirror|no, all|office), and
# both languages are read: oui, non, externe, distant, miroir-zimbra, tout. For each one: the English form, the French form,
# a word that neither language knows (refused, the variable named), and the default where there is one.
# The functions are read from the script itself (all before its dispatch). Any user, no network, nothing written outside a
# temporary directory. On the build machine, not on the Mac:
#   bash installeur/essais/mots-cles-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/mots-cles-essai.sh        (the red run, on the base)
# One line per check, "ok ..." or "FAIL ...", then "mots-cles-essai: N ok, M FAIL"; code 0 only without FAIL.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of fluid-ng-installer is not found"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/functions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }

# read_answers KEY=value ... : load_answers on a file with these lines (and the two required ones), in a subshell; prints
# "VAR=value" for each variable of $WANT, or "REFUSED: <the message>" when the installer stops.
WANT="FIREWALL HSTS SPELL CONVERT OFFICE APT_REPOSITORY ROLE"
read_answers() {
    local f=$T/answers; { echo "HOSTNAME=mail.example.com"; echo "DOMAIN=example.com"; printf '%s\n' "$@"; } > "$f"
    (
        # shellcheck disable=SC1091
        source "$T/functions.sh"
        LOG=$T/installer.log; : > "$LOG"
        fail() { echo "REFUSED: $*"; exit 1; }
        say() { :; }
        load_answers "$f" < /dev/null
        for v in $WANT; do echo "$v=${!v-UNSET}"; done
    ) 2>&1 | sed -n '/^REFUSED/p; /^[A-Z_]*=/p'
}
expect() {  # label, wanted line ("VAR=value" or "REFUSED:<word>"), then the answers
    local label=$1 want=$2; shift 2
    local out; out=$(read_answers "$@")
    if [[ $want == REFUSED:* ]]; then
        if grep -q '^REFUSED' <<<"$out" && grep -q -- "${want#REFUSED:}" <<<"$out"; then ok "$label"; else nok "$label (got: $(head -n 1 <<<"$out"))"; fi
    else
        if grep -qx -- "$want" <<<"$out"; then ok "$label"; else nok "$label (wanted $want, got: $(tr '\n' ' ' <<<"$out" | cut -c1-160))"; fi
    fi
}
B="FIREWALL=yes"
echo "== FIREWALL"
expect "yes"      FIREWALL=yes      FIREWALL=yes
expect "oui"      FIREWALL=yes      FIREWALL=oui
expect "no"       FIREWALL=no       FIREWALL=no
expect "non"      FIREWALL=no       FIREWALL=non
expect "external" FIREWALL=external FIREWALL=external
expect "externe"  FIREWALL=external FIREWALL=externe
expect "refused: peut-etre" "REFUSED:FIREWALL" FIREWALL=peut-etre
expect "empty: refused" "REFUSED:FIREWALL" FIREWALL=
echo "== HSTS"
expect "default auto" HSTS=auto $B
expect "auto" HSTS=auto $B HSTS=auto
expect "yes" HSTS=yes $B HSTS=yes
expect "oui" HSTS=yes $B HSTS=oui
expect "no"  HSTS=no  $B HSTS=no
expect "non" HSTS=no  $B HSTS=non
expect "refused" "REFUSED:HSTS" $B HSTS=toujours
echo "== SPELL and CONVERT"
for k in SPELL CONVERT; do
    expect "$k default yes" $k=yes $B
    expect "$k yes" $k=yes $B $k=yes
    expect "$k oui" $k=yes $B $k=oui
    expect "$k no"  $k=no  $B $k=no
    expect "$k non" $k=no  $B $k=non
    expect "$k refused" "REFUSED:$k" $B $k=peut-etre
done
echo "== OFFICE"
expect "empty" OFFICE= $B
expect "local" OFFICE=local $B OFFICE=local
expect "remote" OFFICE=remote $B OFFICE=remote OFFICE_URL=https://office.example.com/
expect "distant" OFFICE=remote $B OFFICE=distant OFFICE_URL=https://office.example.com/
expect "refused" "REFUSED:OFFICE" $B OFFICE=ailleurs
echo "== APT_REPOSITORY"
expect "fluid-ng" APT_REPOSITORY=fluid-ng $B APT_REPOSITORY=fluid-ng
expect "zcs-ng, old name" APT_REPOSITORY=fluid-ng $B APT_REPOSITORY=zcs-ng
expect "zimbra-mirror" APT_REPOSITORY=zimbra-mirror $B APT_REPOSITORY=zimbra-mirror APT_URI=https://mirror.example.com
expect "miroir-zimbra" APT_REPOSITORY=zimbra-mirror $B APT_REPOSITORY=miroir-zimbra APT_URI=https://mirror.example.com
expect "zimbra-mirror without APT_URI: refused" "REFUSED:APT_URI" $B APT_REPOSITORY=zimbra-mirror
expect "no" APT_REPOSITORY=no $B APT_REPOSITORY=no
expect "non" APT_REPOSITORY=no $B APT_REPOSITORY=non
expect "refused" "REFUSED:APT_REPOSITORY" $B APT_REPOSITORY=ailleurs
echo "== ROLE"
expect "default all" ROLE=all $B
expect "all" ROLE=all $B ROLE=all
expect "tout" ROLE=all $B ROLE=tout
expect "refused" "REFUSED:ROLE" $B ROLE=partout
echo "== what the archive is told (apt_mode_for_archive)"
mode() { ( source "$T/functions.sh"; APT_REPOSITORY=$1; apt_mode_for_archive ); }
[ "$(mode fluid-ng)" = zcs-ng ] && ok "fluid-ng: zcs-ng, the archive's word" || nok "fluid-ng: $(mode fluid-ng)"
[ "$(mode zimbra-mirror)" = miroir-zimbra ] && ok "zimbra-mirror: miroir-zimbra, the archive's word" || nok "zimbra-mirror: $(mode zimbra-mirror)"
[ "$(mode no)" = no ] && ok "no: no" || nok "no: $(mode no)"
echo "== what the modules and the archive are told"
omode() { ( source "$T/functions.sh"; OFFICE=$1; office_module_mode ); }
[ "$(omode remote)" = distant ] && ok "OFFICE=remote: fluid-ng-office-config is told --mode distant, its word" || nok "remote: $(omode remote)"
[ "$(omode local)" = local ] && ok "OFFICE=local: local" || nok "local: $(omode local)"
aa() { ( source "$T/functions.sh"; APT_REPOSITORY=$1; APT_URI=https://mirror.example.com; write_apt_answers ); }
for pair in fluid-ng:zcs-ng zimbra-mirror:miroir-zimbra; do
    r=${pair%%:*}; w=${pair#*:}; out=$(aa "$r")
    grep -qx "ZCSNG_APT=\"$w\"" <<<"$out" && grep -qx "FLUIDNG_APT=\"$w\"" <<<"$out" \
        && ok "write_apt_answers, $r: ZCSNG_APT and FLUIDNG_APT are both $w" || nok "write_apt_answers, $r: $(tr '\n' ' ' <<<"$out")"
done
grep -q 'FLUIDNG_APT=$(apt_mode_for_archive) FLUIDNG_APT_URI=' "$T/functions.sh" \
    && ok "apt_repository gives zcsngConfigureApt FLUIDNG_APT from apt_mode_for_archive (read in the text)" || nok "apt_repository: FLUIDNG_APT is not apt_mode_for_archive"
echo "mots-cles-essai: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
