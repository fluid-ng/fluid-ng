#!/bin/bash
# Essay of the installer's reading of our packages under both generations of names (D.1, the review of the GA 134): the
# functions read from fluid-ng-installer itself, with fakes of dpkg-query and apt-cache that honour the globs they are given.
# What is checked: a module under the renaming's name (fluid-ng-<module>) is seen like one under the name of before.
#  - repo_versions: a fluid-ng-* behind our repository is said (the route of the repository would not name it otherwise);
#  - repo_up_modules: it is brought up, with the zcs-ng-* of a server that has not moved, and the zimbra-* are not;
#  - selected_for_removal: a fluid-ng-* dpkg has selected for removal is seen.
#   bash installeur/essais/repo-modules-essai.sh                 (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/repo-modules-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « repo-modules-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
# fn <name>: the function's text, from its first line to the closing brace at the margin (or its one line)
fn() { awk -v n="$1" '$0 ~ "^" n "\\(\\) \\{" { p = 1 } p { print } p && (/^\}$/ || /\}[[:space:]]*$/ && $0 ~ "^" n "\\(\\) \\{.*\\}[[:space:]]*$") { exit }' "$INST"; }
for f in repo_versions repo_behind policy_unheld names_of first_names repo_up_modules selected_for_removal; do
    fn $f > "$T/$f.sh"
    grep -q "^$f()" "$T/$f.sh" || { echo "ÉCHEC $f introuvable dans $INST"; exit 1; }
done
nb=0; ko=0
t() { nb=$((nb + 1)); if "${@:2}"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
# The fakes. INSTALLED: « <status> <package> » a line; the globs are those of the call.
cat > "$T/faux.sh" <<'EOF'
INSTALLED=("ii zimbra-core" "ii zimbra-mta" "ii zcs-ng-spell" "ii fluid-ng-front" "ii fluid-ng-admin" "pi fluid-ng-eas" "ii autre-chose")
dpkg-query() {
    local pats=() a l pat pkg
    for a in "$@"; do case $a in -*) ;; *) pats+=("$a") ;; esac; done
    for l in "${INSTALLED[@]}"; do
        pkg=${l#* }
        for pat in "${pats[@]}"; do
            # shellcheck disable=SC2053
            if [[ $pkg == $pat ]]; then echo "$l"; break; fi
        done
    done
}
# dpkg --compare-versions <a> <gt|lt> <b>, for plain versions (the essay runs where dpkg is not)
dpkg() {
    local hi
    [ "$1" = --compare-versions ] || return 1
    hi=$(printf '%s\n%s\n' "$2" "$4" | sort -V | tail -n 1)
    case $3 in
        gt) [ "$2" != "$4" ] && [ "$hi" = "$2" ] ;;
        lt) [ "$2" != "$4" ] && [ "$hi" = "$4" ] ;;
        *) return 1 ;;
    esac
}
# apt-cache policy: the packages named, each with a candidate above its installed version at 1001, but fluid-ng-admin
apt-cache() {
    local p
    shift
    for p in "$@"; do
        echo "$p:"
        echo "  Installed: 1.0"
        if [ "$p" = fluid-ng-admin ]; then echo "  Candidate: 1.0"; else echo "  Candidate: 2.0"; fi
        echo "  Version table:"
        echo " *** 1.0 100"
        echo "        100 /var/lib/dpkg/status"
        if [ "$p" != fluid-ng-admin ]; then echo "     2.0 1001"; echo "        1001 http://depot jammy/main amd64 Packages"; fi
    done
}
EOF
# 1. repo_versions
out=$( ABOVE_PIN=$T/aucun; GA_LIST=$T/aucune-liste; . "$T/faux.sh"; . "$T/repo_versions.sh"; . "$T/policy_unheld.sh"; . "$T/repo_behind.sh"; repo_behind '^ii' 2> /dev/null )
t "repo_versions : un fluid-ng-* en retard sur le dépôt est dit" grep -q '^fluid-ng-front 1.0 2.0$' <<<"$out"
t "… un zcs-ng-* aussi, un zimbra-* aussi" bash -c "grep -q '^zcs-ng-spell 1.0 2.0\$' <<<\"\$1\" && grep -q '^zimbra-core 1.0 2.0\$' <<<\"\$1\"" _ "$out"
t "… un fluid-ng-* à jour n'est pas dit, ni un paquet qui n'est pas à nous" bash -c "! grep -q 'fluid-ng-admin' <<<\"\$1\" && ! grep -q autre-chose <<<\"\$1\"" _ "$out"
# 2. repo_up_modules
out=$( ABOVE_PIN=$T/aucun; GA_LIST=$T/aucune-liste; REPO_STATES='^ii'; D=$T/d; mkdir -p "$D"
       . "$T/faux.sh"; . "$T/repo_versions.sh"; . "$T/policy_unheld.sh"; . "$T/repo_behind.sh"; . "$T/names_of.sh"; . "$T/first_names.sh"; . "$T/repo_up_modules.sh"
       say() { echo "DIT $*"; }; fail() { echo "FAIL $*"; exit 3; }; wait_apt() { :; }
       repo_up_simulation() { echo "SIMULATION $2"; }
       repo_apt() { echo "APT $2"; }
       repo_up_modules "$D"; echo "N=$REPO_UP_N" )
t "repo_up_modules : les modules des deux noms sont montés, ensemble" grep -q '^APT .*fluid-ng-front' <<<"$out"
t "… avec le zcs-ng-* d'un serveur qui n'a pas bougé" grep -q '^APT .*zcs-ng-spell' <<<"$out"
t "… sans les zimbra-*, qui ont leur propre étape" bash -c "! grep -q '^APT .*zimbra-' <<<\"\$1\"" _ "$out"
t "… deux modules dits montés" bash -c "grep -Eq '^N= *2\$' <<<\"\$1\" && grep -Eq 'DIT repository packages: +2 module\\(s\\) upgraded' <<<\"\$1\"" _ "$out"
# 3. selected_for_removal
out=$( . "$T/faux.sh"; . "$T/selected_for_removal.sh"; selected_for_removal )
t "selected_for_removal : un fluid-ng-* sélectionné pour être retiré est vu" grep -qx 'fluid-ng-eas' <<<"$out"
echo "repo-modules-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
