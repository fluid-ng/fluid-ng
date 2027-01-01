#!/bin/bash
# Tests of the TLS settings of the GA 131 (profile 1): kex_settings and kex_attr of fluid-ng-installer, on
# fakes (zmprov, zmlocalconfig, zmmtactl, postconf), the functions read from the script itself (all before its
# dispatch). The fakes keep their state in files of a temporary directory. What is checked:
#  - a configure on the defaults of Zimbra sets the six attributes, lays the seven marks (GA 133: the Postfix exclusions have a second mark), owes the proxy a rewrite,
#    empties the two keys of main.cf and reloads Postfix once;
#  - a second one changes nothing (no mcf, no rewrite, no reload);
#  - a value changed by hand before the first configure is kept, and marked; a mark already there is never looked at
#    again, whatever the value; a cipher list changed by hand is kept;
#  - an attribute that cannot be read is left, said, not marked; a key of main.cf the administrator set is left;
#  - no Postfix: nothing fails.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/kex-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/kex-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « kex-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
vrai() { local m=$1; shift; if "$@" > /dev/null 2>&1; then ok "$m"; else nok "$m"; fi; }

# shellcheck disable=SC1091
source "$T/fonctions.sh"
LOG=$T/installeur.log; : > "$LOG"
# absent from the base installer: the red run then fails check by check
: "${KEX_PROXY_CIPHERS_OLD:=base}" "${KEX_MTA_PROTOCOLS_OLD:=base}" "${KEX_MTA_PROTOCOLS_NEW:=base}" "${KEX_MTA_EXCLUDE_131:=aNULL, ARIA, CAMELLIA}"
ZIMBRA=$T/zimbra
MTA_LOCK=$T/verrou-zmpostconf; MTA_LOCK_WAIT=3
A=$T/attrs; M=$T/marques; J=$T/journal; MC=$ZIMBRA/common/conf/main.cf
mkdir -p "$A" "$M" "$ZIMBRA/common/sbin" "$ZIMBRA/common/conf"
# The fakes. as_zimbra runs its command string with them, as su - zimbra would with the real ones.
zmprov() { # zmprov -l gcf <attr> | zmprov -l mcf <attr> <value>
    echo "zmprov $*" >> "$J"
    [ -z "${ILLISIBLE:-}" ] || [ "$3" != "$ILLISIBLE" ] || return 1
    case $2 in
        gcf) [ ! -e "$A/$3" ] || printf '%s: %s\n' "$3" "$(cat "$A/$3")" ;;
        mcf) printf '%s' "$4" > "$A/$3" ;;
    esac
}
zmlocalconfig() { # zmlocalconfig -m nokey <key> | zmlocalconfig -e <key>=<value>
    echo "zmlocalconfig $*" >> "$J"
    case $1 in
        -m) [ ! -e "$M/$3" ] || cat "$M/$3" ;;
        -e) printf '%s' "${2#*=}" > "$M/${2%%=*}" ;;
        -u) rm -f "$M/$2" ;;
    esac
}
zmmtactl() { echo "zmmtactl $*" >> "$J"; }
as_zimbra() { eval "$1"; }
cat > "$ZIMBRA/common/sbin/postconf" <<'EOF'
#!/bin/bash
# fake postconf -c <dir> [-n <key>] [-e <key>=<value>]; main.cf: « key = value » lines
shift 2
f=$(dirname "$0")/../conf/main.cf
case $1 in
    -n) grep "^$2 =" "$f" ;;
    -e) echo "umask $(umask)" >> "$(dirname "$0")/../../../journal"; k=${2%%=*}; grep -v "^$k =" "$f" > "$f.n"; l="$k = ${2#*=}"; printf '%s\n' "${l% }" >> "$f.n"; mv "$f.n" "$f"; echo "postconf $*" >> "$(dirname "$0")/../../../journal" ;;
esac
EOF
chmod +x "$ZIMBRA/common/sbin/postconf"
: > "$MC"
set_defaults() {
    rm -f "$A"/* "$M"/*; : > "$J"; : > "$MC"
    printf '%s' prime256v1 > "$A/zimbraReverseProxySSLECDHCurve"
    printf '%s' "$KEX_PROXY_CIPHERS_OLD" > "$A/zimbraReverseProxySSLCiphers"
    for a in zimbraMtaSmtpdTlsProtocols zimbraMtaSmtpdTlsMandatoryProtocols zimbraMtaSmtpTlsProtocols; do printf '%s' "$KEX_MTA_PROTOCOLS_OLD" > "$A/$a"; done
}
val() { cat "$A/$1" 2> /dev/null; }
nmcf() { grep -c 'zmprov -l mcf' "$J"; }
regen_proxy=0

echo "== 1. un configure sur les valeurs de Zimbra"
set_defaults; regen_proxy=0
kex_settings > "$T/out" 2>&1
vrai "proxy : courbe auto" test "$(val zimbraReverseProxySSLECDHCurve)" = auto
vrai "proxy : liste de suites + :!ARIA:!CAMELLIA à la fin, le reste intact" test "$(val zimbraReverseProxySSLCiphers)" = "$KEX_PROXY_CIPHERS_OLD:!ARIA:!CAMELLIA"
vrai "Postfix : les trois listes de protocoles ferment TLSv1 et TLSv1.1" bash -c "for a in zimbraMtaSmtpdTlsProtocols zimbraMtaSmtpdTlsMandatoryProtocols zimbraMtaSmtpTlsProtocols; do [ \"\$(cat '$A'/\$a)\" = '!SSLv2, !SSLv3, !TLSv1, !TLSv1.1' ] || exit 1; done"
vrai "Postfix : exclusions ARIA, CAMELLIA (les suites anonymes ne sont plus exclues)" test "$(val zimbraMtaSmtpdTlsExcludeCiphers)" = "ARIA, CAMELLIA"
vrai "sept marques posées (la septième : mta_exclude_2)" test "$(ls "$M" | wc -l | tr -d ' ')" = 7
vrai "le proxy est à réécrire (regen_proxy)" test "$regen_proxy" = 1
vrai "main.cf : les deux clés posées vides" bash -c "grep -qx 'tls_eecdh_auto_curves =' '$MC' && grep -qx 'tls_ffdhe_auto_groups =' '$MC'"
vrai "Postfix rechargé une fois" test "$(grep -c '^zmmtactl reload' "$J")" = 1
vrai "postconf -e tourne sous umask 022 (l'installeur est sous 077)" bash -c "[ \"\$(grep -c '^umask 0022' '$J')\" = 2 ]"

echo "== 2. un second configure ne change rien"
: > "$J"; regen_proxy=0; cp "$MC" "$T/mc.avant"
kex_settings > "$T/out" 2>&1
vrai "aucun mcf" test "$(nmcf)" = 0
vrai "proxy non réécrit" test "$regen_proxy" = 0
vrai "main.cf inchangé, Postfix non rechargé" bash -c "cmp -s '$T/mc.avant' '$MC' && ! grep -q zmmtactl '$J'"

echo "== 3. une valeur changée à la main"
set_defaults; regen_proxy=0
printf '%s' secp384r1 > "$A/zimbraReverseProxySSLECDHCurve"
printf '%s' "$KEX_PROXY_CIPHERS_OLD:!RC2" > "$A/zimbraReverseProxySSLCiphers"
kex_settings > "$T/out" 2>&1
vrai "courbe changée à la main : gardée, marquée" bash -c "[ \"\$(cat '$A/zimbraReverseProxySSLECDHCurve')\" = secp384r1 ] && [ -e '$M/fluidng_kex_proxy_curve_done' ]"
vrai "liste de suites changée à la main : gardée, marquée" bash -c "[ \"\$(cat '$A/zimbraReverseProxySSLCiphers')\" = '$KEX_PROXY_CIPHERS_OLD:!RC2' ] && [ -e '$M/fluidng_kex_proxy_ciphers_done' ]"
vrai "… le proxy n'est pas à réécrire" test "$regen_proxy" = 0
vrai "… les listes de Postfix, elles, sont posées" test "$(val zimbraMtaSmtpdTlsProtocols)" = "$KEX_MTA_PROTOCOLS_NEW"
vrai "… et le dit, sans dire qui l'a changée" grep -q "kept as it is: its value is not the one Zimbra sets" "$T/out"

echo "== 4. la marque est là : jamais regardé de nouveau"
set_defaults; regen_proxy=0
: > "$J"; printf 1 > "$M/fluidng_kex_proxy_curve_done"
kex_settings > "$T/out" 2>&1
vrai "marque présente, valeur de Zimbra : non touchée" test "$(val zimbraReverseProxySSLECDHCurve)" = prime256v1
vrai "… pas même lue (aucun gcf de l'attribut)" bash -c "! grep -q 'gcf zimbraReverseProxySSLECDHCurve' '$J'"

echo "== 5. un attribut illisible"
set_defaults; regen_proxy=0
ILLISIBLE=zimbraMtaSmtpdTlsProtocols kex_settings > "$T/out" 2>&1
vrai "illisible : dit, laissé, non marqué" bash -c "grep -q 'ALERT TLS: zimbraMtaSmtpdTlsProtocols unreadable' '$T/out' && [ \"\$(cat '$A/zimbraMtaSmtpdTlsProtocols')\" = '$KEX_MTA_PROTOCOLS_OLD' ] && [ ! -e '$M/fluidng_kex_mta_protocols_done' ]"
vrai "… les autres sont posés" test "$(val zimbraMtaSmtpdTlsMandatoryProtocols)" = "$KEX_MTA_PROTOCOLS_NEW"

echo "== 6. une clé de main.cf posée par l'administrateur"
set_defaults; regen_proxy=0
printf 'tls_eecdh_auto_curves = X25519\n' > "$MC"
kex_settings > "$T/out" 2>&1
vrai "tls_eecdh_auto_curves de l'administrateur : gardée" grep -qx 'tls_eecdh_auto_curves = X25519' "$MC"
vrai "… l'autre clé est posée vide" grep -qx 'tls_ffdhe_auto_groups =' "$MC"

echo "== 7. une valeur déjà à jour, sans marque"
set_defaults; regen_proxy=0
printf '%s' auto > "$A/zimbraReverseProxySSLECDHCurve"
kex_settings > "$T/out" 2>&1
vrai "déjà à jour : marquée, proxy non réécrit pour elle" bash -c "[ -e '$M/fluidng_kex_proxy_curve_done' ] && grep -q 'zimbraReverseProxySSLECDHCurve already up to date' '$T/out'"

echo "== 8. sans Postfix"
set_defaults; regen_proxy=0
mv "$ZIMBRA/common/sbin/postconf" "$T/postconf.rangé"
kex_settings > "$T/out" 2>&1; rc=$?
mv "$T/postconf.rangé" "$ZIMBRA/common/sbin/postconf"
vrai "sans postconf : code 0, les attributs sont posés" bash -c "[ $rc = 0 ] && [ \"\$(cat '$A/zimbraReverseProxySSLECDHCurve')\" = auto ]"

echo "== 9. un serveur de la GA 131 ou 132 : l'ancienne valeur est remplacée"
set_defaults; regen_proxy=0
for m in proxy_curve proxy_ciphers mta_protocols mta_mandatory mta_client mta_exclude; do printf 1 > "$M/zcsng_kex_${m}_done"; done
printf '%s' "aNULL, ARIA, CAMELLIA" > "$A/zimbraMtaSmtpdTlsExcludeCiphers"
kex_settings > "$T/out" 2>&1
vrai "aNULL, ARIA, CAMELLIA devient ARIA, CAMELLIA" test "$(val zimbraMtaSmtpdTlsExcludeCiphers)" = "ARIA, CAMELLIA"
vrai "… la marque mta_exclude_2 est posée" test -e "$M/fluidng_kex_mta_exclude_2_done"
vrai "… les marques d'avant (zcsng_kex_*) sont lues puis déplacées : les neuves posées, les anciennes ôtées" bash -c "[ -e '$M/fluidng_kex_proxy_curve_done' ] && [ -e '$M/fluidng_kex_mta_exclude_done' ] && ! ls '$M' | grep -q '^zcsng_kex_'"
vrai "… le proxy n'est pas à réécrire" test "$regen_proxy" = 0
: > "$J"; kex_settings > "$T/out" 2>&1
vrai "… un second configure ne change rien" test "$(nmcf)" = 0

echo "== 10. un serveur de la GA 131 dont l'administrateur a posé sa valeur"
set_defaults; regen_proxy=0
for m in proxy_curve proxy_ciphers mta_protocols mta_mandatory mta_client mta_exclude; do printf 1 > "$M/fluidng_kex_${m}_done"; done
printf '%s' "aNULL, ARIA, CAMELLIA, RC4" > "$A/zimbraMtaSmtpdTlsExcludeCiphers"
kex_settings > "$T/out" 2>&1
vrai "valeur de l'administrateur : gardée, dite, marquée" bash -c "[ \"\$(cat '$A/zimbraMtaSmtpdTlsExcludeCiphers')\" = 'aNULL, ARIA, CAMELLIA, RC4' ] && grep -q 'zimbraMtaSmtpdTlsExcludeCiphers kept as it is' '$T/out' && [ -e '$M/fluidng_kex_mta_exclude_2_done' ]"

echo "== 11. un serveur de la GA 128 (exclusions vides) : posé une fois, directement à la valeur neuve"
set_defaults; regen_proxy=0
kex_settings > "$T/out" 2>&1
vrai "une seule écriture de zimbraMtaSmtpdTlsExcludeCiphers" test "$(grep -c 'mcf zimbraMtaSmtpdTlsExcludeCiphers' "$J")" = 1
vrai "… et la seconde marque dit « déjà à jour »" grep -q 'zimbraMtaSmtpdTlsExcludeCiphers already up to date' "$T/out"

echo "== 12. main.cf se change sous le verrou de zmpostconf"
set_defaults; regen_proxy=0; rm -f "$MTA_LOCK"
kex_settings > "$T/out" 2>&1
vrai "le fichier de verrou est posé, à lui seul en 600" bash -c "[ \"\$(stat -c %a '$MTA_LOCK')\" = 600 ]"
set_defaults; regen_proxy=0
flock -x "$MTA_LOCK" sleep 2 & lockpid=$!
sleep 0.3; t0=$SECONDS; MTA_LOCK_WAIT=10 kex_settings > "$T/out" 2>&1; dt=$((SECONDS - t0)); wait "$lockpid"
vrai "verrou tenu 2 s : l'écriture attend, puis se fait (les deux clés)" bash -c "[ $dt -ge 1 ] && grep -qx 'tls_eecdh_auto_curves =' '$MC' && grep -qx 'tls_ffdhe_auto_groups =' '$MC'"
set_defaults; regen_proxy=0
flock -x "$MTA_LOCK" sleep 4 & lockpid=$!
sleep 0.3; MTA_LOCK_WAIT=1 kex_settings > "$T/out" 2>&1; kill "$lockpid" 2>/dev/null; wait "$lockpid" 2>/dev/null
vrai "verrou tenu au-delà du délai : dit, rien d'écrit dans main.cf" bash -c "grep -q 'ALERT TLS: the lock of main.cf' '$T/out' && ! grep -q tls_ '$MC'"

vrai "le contrôle de fin de configure et celui de status ne font jamais échouer (alerte seulement)" bash -c "grep -q '^    kex_final_check || true\$' '$INST' && grep -q '^    kex_check || true ' '$INST'"
echo "kex-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
