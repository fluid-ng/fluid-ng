#!/bin/bash
# Test of zm-build 0042 (the renaming), on a git tree of the series: the proxy provides fluid-ng-nginx-d,
# fluidngConfigureApt exists (zcsngConfigureApt kept, as a wrapper) and reads FLUIDNG_APT* first and ZCSNG_APT* after, zimbra-core
# carries .fluidng-version beside .zcsng-version. The function is run, in a subshell, up to the checks that write nothing.
#   outils/zm-build/essais/fluidng-archive.sh <zm-build tree> [revision, default HEAD]
# Red on the series without 0042 (HEAD~1), green with it. Reads the tree with git, writes nothing outside a temporary directory.
set -u
Z=$(cd "${1:?zm-build tree}" && pwd); REV=${2:-HEAD}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "FAIL  $1"; fi; }
U=rpmconf/Install/Util/utilfunc.sh
git -C "$Z" show "$REV:$U" > "$T/u.sh" 2> /dev/null
git -C "$Z" show "$REV:rpmconf/Spec/zimbra-proxy.deb" > "$T/proxy" 2> /dev/null
git -C "$Z" show "$REV:instructions/bundling-scripts/zimbra-core.sh" > "$T/core" 2> /dev/null
t "zimbra-proxy: Provides: fluid-ng-nginx-d, without a version number" 'grep -qx "Provides: fluid-ng-nginx-d" "$T/proxy"'
t "zimbra-core writes .fluidng-version and keeps .zcsng-version" 'grep -q "opt/zimbra/.fluidng-version" "$T/core" && grep -q "opt/zimbra/.zcsng-version" "$T/core"'
t "fluidngConfigureApt defined, zcsngConfigureApt kept" 'grep -q "^fluidngConfigureApt() {" "$T/u.sh" && grep -q "^zcsngConfigureApt() { fluidngConfigureApt" "$T/u.sh"'
t "the pin names both generations" 'grep -qx "Package: zimbra-\* fluid-ng-\* zcs-ng-\*" "$T/u.sh"'
# the function alone, run with its checks that write nothing
awk '/^fluidngConfigureApt\(\) \{/{f=1} f{print} f&&/^}/{exit}' "$T/u.sh" > "$T/f.sh"
run() { ( PLATFORM=$1; MYDIR=$T/vide; shift; for kv in "$@"; do export "$kv"; done; . "$T/f.sh" 2> /dev/null; fluidngConfigureApt 2>&1 ); }
mkdir -p "$T/vide/util"
t "an unknown mode: refused, named with FLUIDNG_APT" '[[ "$(run UBUNTU22_64 FLUIDNG_APT=autre)" == *"FLUIDNG_APT is fluid-ng or miroir-zimbra, not '"'"'autre'"'"'"* ]]'
t "ZCSNG_APT=zcs-ng read as fluid-ng (the key is missing: stop before any write)" '[[ "$(run UBUNTU22_64 ZCSNG_APT=zcs-ng)" == *"is missing"* ]]'
t "FLUIDNG_APT=fluid-ng accepted the same way" '[[ "$(run UBUNTU22_64 FLUIDNG_APT=fluid-ng)" == *"is missing"* ]]'
t "an invalid address refused, FLUIDNG_APT_URI read first" '[[ "$(run UBUNTU22_64 FLUIDNG_APT=fluid-ng FLUIDNG_APT_URI=ftp://x ZCSNG_APT_URI=https://bon.example)" == *"not an http(s) address: '"'"'ftp://x'"'"'"* ]]'
echo "fluidng-archive: $((nb - ko)) ok, $ko FAIL"
[ "$ko" = 0 ]
