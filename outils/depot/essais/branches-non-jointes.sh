#!/bin/bash
# Essay of outils/depot/branches-non-jointes.py on a throwaway repository: red while a branch found CONFORME is neither in the
# line nor set aside in writing, green once it is joined, taken or set aside. Any user, nothing written outside a temporary directory.
#   bash outils/depot/essais/branches-non-jointes.sh
set -u
R=$(cd "$(dirname "$0")/../../.." && pwd)
TOOL="$R/outils/depot/branches-non-jointes.py"
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
cd "$T" && git init -q -b ligne . && git config user.name t && git config user.email t@localhost
echo a > a; git add a; git commit -qm base
git switch -q -c lot-a; echo b > b; git add b; git commit -qm "correctif du lot A"
git switch -q ligne
echo "lot-a | joined" > reg
fails=0
attendu() { # attendu <label> <code> -- registre
  local label=$1 want=$2 out rc; out=$(python3 -I "$TOOL" ligne "$T/reg" 2>&1); rc=$?
  if [ "$rc" = "$want" ]; then echo "ok    $label"; else echo "ÉCHEC $label (code $rc, attendu $want)"; echo "$out" | sed 's/^/        /'; fails=$((fails+1)); fi
}
attendu "joined, but the commit is not in the line: refused" 1
echo "lot-a | set aside | x" > reg;                          attendu "set aside with a reason too short: refused" 1
echo "lot-a | set aside | GA 154" > reg; attendu "set aside in writing: passes" 0
echo "lot-a | taken | $(git rev-parse HEAD)" > reg;          attendu "taken by a commit of the line: passes" 0
echo "lot-a | taken | $(git rev-parse lot-a)" > reg;         attendu "taken by a commit that is not in the line: refused" 1
echo "absente | joined" > reg;                                attendu "unknown branch: refused" 1
echo "lot-a | enjoy" > reg;                                   attendu "unknown state: refused" 1
git cherry-pick lot-a >/dev/null 2>&1                          # same patch, other commit: the line has it
echo "lot-a | joined" > reg;                                  attendu "joined after a cherry-pick: passes" 0
echo "lot-a | joined" > reg; git switch -q lot-a; echo c > c; git add c; git commit -qm "second correctif"; git switch -q ligne
attendu "a second commit of the branch is missing: refused" 1
out=$(python3 -I "$TOOL" ligne "$T/reg" --remote 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok    --remote without a name: said, no exception"; else echo "ÉCHEC --remote without a name (code $rc)"; fails=$((fails+1)); fi
echo "fin: $fails ÉCHEC"; [ "$fails" = 0 ]
