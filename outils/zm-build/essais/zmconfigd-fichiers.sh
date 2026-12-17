#!/bin/bash
# Essay of zm-build 0044: every file of zm-mta's zmconfigd directory that conf/zmconfigd.cf names (FILE zmconfigd/<name>)
# is copied into the zimbra-core package by zimbra-core.sh (each file has its own Copy line). A file that zmconfigd.cf names and the
# package does not carry stops zmconfigd at its start (« No such file or directory »).
#   outils/zm-build/essais/zmconfigd-fichiers.sh <zm-build git tree> <zm-mta git tree> <zm-ldap-utilities git tree> [revision of zm-build, default HEAD]
# Red on the series without 0044 (HEAD~1), green with it. Reads the trees with git, writes nothing.
set -u
B=$(cd "${1:?zm-build tree}" && pwd); M=$(cd "${2:?zm-mta tree}" && pwd); L=$(cd "${3:?zm-ldap-utilities tree}" && pwd); REV=${4:-HEAD}
nb=0; ko=0
t() { nb=$((nb + 1)); if eval "$2"; then echo "ok    $1"; else ko=$((ko + 1)); echo "ÉCHEC $1"; fi; }
sh=$(git -C "$B" show "$REV:instructions/bundling-scripts/zimbra-core.sh") || { echo "zimbra-core.sh absent de $REV"; exit 2; }
named=$(git -C "$L" show HEAD:conf/zmconfigd.cf | grep -oE 'FILE zmconfigd/[A-Za-z0-9_.-]+' | sed 's#^FILE zmconfigd/##' | sort -u)
[ -n "$named" ] || { echo "zmconfigd.cf names no file"; exit 2; }
files=$(git -C "$M" ls-tree --name-only HEAD zmconfigd/ | sed 's#^zmconfigd/##')
for f in $named; do t "zmconfigd.cf names $f: it is in zm-mta's zmconfigd directory" 'grep -qx "$f" <<<"$files"'; done
for f in $named; do
  t "zmconfigd/$f is copied into the package" 'grep -qE "Copy +\\\$\{repoDir\}/zm-mta/zmconfigd/$f +\\\$\{repoDir\}/zm-build/\\\$\{currentPackage\}/opt/zimbra/conf/zmconfigd/$f\$" <<<"$sh"'
done
t "the file of the policy service class is in the directory" 'grep -qx fluidng_policy_sasl.cf <<<"$files"'
echo "zmconfigd-fichiers : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
