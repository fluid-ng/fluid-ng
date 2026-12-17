#!/bin/bash
# Essays of the apt repository's mode and address (D.1, step S1 of the renaming): apt_in_place, apt_settings and
# apt_mode_for_archive of fluid-ng-installer, the functions read from the script itself (all before its dispatch). What is checked:
#  - without APT_REPOSITORY, a server that has no repository gets fluid-ng and its default address;
#  - a server that has one keeps it: fluid-ng (the source's Components main, under either file name, the new one first) or
#    miroir-zimbra (the mirror's three suites, the address read without the suite), even without APT_REPOSITORY in the answers;
#  - miroir-zimbra has no default address: without APT_URI the answers are refused, with a clear message; with it, accepted;
#  - zcs-ng is fluid-ng's old name: read as such, said once; any other value is refused; « non » leaves no address;
#  - the archive of the GA 133 and before knows zcs-ng and miroir-zimbra: apt_mode_for_archive gives it its word.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/depot-apt-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/depot-apt-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « depot-apt-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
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
APT_SOURCES_DIR=$T/sources; mkdir -p "$APT_SOURCES_DIR"
# absent from the base installer: the red run then fails check by check
declare -F apt_settings > /dev/null || { apt_settings() { echo "base : pas de apt_settings"; return 9; }; apt_in_place() { return 1; }; apt_mode_for_archive() { echo base; }; }
: "${APT_DEFAULT_URI:=base}"
src() { # src <file> <Components> <URIs...>
    printf 'Types: deb\nURIs: %s\nSuites: jammy\nComponents: %s\nSigned-By: /x\n' "${*:3}" "$2" > "$APT_SOURCES_DIR/$1"
}
run() { # run <APT_REPOSITORY|-> <APT_URI|->: prints « MODE URI » after apt_settings, in a subshell; the exit code too
    ( [ "$1" = - ] && unset APT_REPOSITORY || APT_REPOSITORY=$1
      [ "$2" = - ] && unset APT_URI || APT_URI=$2
      apt_settings && echo "RESULT $APT_REPOSITORY ${APT_URI:-}" ) 2>&1
}
MIROIR="https://miroir.test/apt-zimbra"

echo "== 1. un serveur sans dépôt"
rm -f "$APT_SOURCES_DIR"/*
out=$(run - -)
vrai "sans APT_REPOSITORY : fluid-ng et l'adresse par défaut" grep -qx "RESULT fluid-ng $APT_DEFAULT_URI" <<<"$out"

echo "== 2. un serveur qui a déjà un dépôt le garde"
src zcs-ng.sources main "http://127.0.0.1:8122/"
out=$(run - -)
vrai "source zcs-ng.sources en main : fluid-ng, son adresse" grep -qx "RESULT fluid-ng http://127.0.0.1:8122" <<<"$out"
src zcs-ng.sources "" "$MIROIR/87 $MIROIR/1000 $MIROIR/1010"
sed -i.b 's/^Components:.*/Components: zimbra/' "$APT_SOURCES_DIR/zcs-ng.sources"; rm -f "$APT_SOURCES_DIR/zcs-ng.sources.b"
out=$(run - -)
vrai "source du miroir (trois suites) : zimbra-mirror et son adresse sans la suite, sans APT_REPOSITORY" grep -qx "RESULT zimbra-mirror $MIROIR" <<<"$out"
src fluid-ng.sources main "https://apt.test"
out=$(run - -)
vrai "le nom neuf de la source prime sur l'ancien" grep -qx "RESULT fluid-ng https://apt.test" <<<"$out"
rm -f "$APT_SOURCES_DIR"/*

echo "== 3. miroir-zimbra sans adresse par défaut"
out=$(run miroir-zimbra -); rc=$?
vrai "miroir-zimbra sans APT_URI : refusé, message clair" bash -c "grep -q 'APT_URI: is required\|APT_URI is required' <<<\"\$1\" && ! grep -q '^RESULT' <<<\"\$1\"" _ "$out"
out=$(run miroir-zimbra "$MIROIR/")
vrai "miroir-zimbra avec APT_URI : accepté (la barre finale ôtée), lu comme zimbra-mirror" grep -qx "RESULT zimbra-mirror $MIROIR" <<<"$out"

echo "== 4. l'ancien nom du mode, et le reste"
out=$(run zcs-ng -)
vrai "zcs-ng : lu comme fluid-ng" grep -qx "RESULT fluid-ng $APT_DEFAULT_URI" <<<"$out"
vrai "… et dit une fois comme ancien nom" bash -c "[ \"\$(grep -c 'old name' <<<\"\$1\")\" = 1 ]" _ "$out"
out=$(run non "$MIROIR")
vrai "non : aucune adresse, lu comme no" grep -qx "RESULT no " <<<"$out"
out=$(run autre -)
vrai "une autre valeur : refusée" grep -q 'APT_REPOSITORY: fluid-ng, zimbra-mirror or no' <<<"$out"
out=$(run fluid-ng "ftp://x")
vrai "une adresse qui n'est pas http(s) : refusée" grep -q "is not an http(s) address" <<<"$out"

echo "== 5. le mot de l'archive"
vrai "fluid-ng est dit zcs-ng à l'archive de la GA 133" bash -c "APT_REPOSITORY=fluid-ng; source $T/fonctions.sh 2>/dev/null; [ \"\$(apt_mode_for_archive)\" = zcs-ng ]"
vrai "zimbra-mirror est dit miroir-zimbra à l'archive" bash -c "APT_REPOSITORY=zimbra-mirror; source $T/fonctions.sh 2>/dev/null; [ \"\$(apt_mode_for_archive)\" = miroir-zimbra ]"

echo "depot-apt-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
