#!/bin/bash
# Essays of the two generations of version suffixes in fluid-ng-installer (D.2): own_version reads +zcsng<n> and +fluidng<n>
# and, with a hyphen, -zcsng<n> and -fluidng<n> (zimbra-onlyoffice's 10.0.0.169-zcsng5), and nothing else; text read from the script itself (all before its dispatch).
#   bash installeur/essais/suffixe-essai.sh ; INST=<another fluid-ng-installer> for the red run on the base.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
head -n $((n - 1)) "$INST" > "$T/f.sh"
nb=0; ko=0
t() { nb=$((nb + 1)); if ( source "$T/f.sh" 2> /dev/null; own_version "$2" ) 2> /dev/null; then r=1; else r=0; fi
      if [ "$r" = "$1" ]; then echo "ok    $2 -> $1"; else ko=$((ko + 1)); echo "ÉCHEC $2 -> $1"; fi; }
t 1 "10.1.21.GA.4.UBUNTU22.64+zcsng1"
t 1 "10.1.21.GA.4.UBUNTU22.64+fluidng2"
t 1 "1.2.3-1+zcsng3"
t 1 "10.0.0.169-zcsng5"
t 1 "1.0-fluidng1"
t 0 "10.1.21.GA.4.UBUNTU22.64"
t 0 "9.4.0.129"
t 0 "10.0.0.169-1zimbra10"
t 0 "1:9.18.1-1ubuntu2"
t 0 ""
echo "suffixe-essai : $((nb - ko)) ok, $ko ÉCHEC"
[ "$ko" = 0 ]
