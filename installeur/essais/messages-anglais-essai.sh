#!/bin/bash
# Essays of the messages of fluid-ng-installer, in English. What is checked:
#  - M1: no character outside ASCII on a line of code or of text said (a comment is free), except the lines that read
#    the output of another tool in its own language (the words are listed in KEPT below);
#  - M2: no French word of the list in a text said (say, fail, echo, info, printf, a string given to them), with the
#    guard (guard_text, a text embedded and checked by its own sha256) read like the rest;
#  - M3: each command of the dispatch, run without an answers file and with one that does not exist, says its refusal
#    in English: only ASCII and none of the French words, a code other than 0.
# Any user, no network, nothing written outside a temporary directory. On the build machine, not on the Mac:
#   bash installeur/essais/messages-anglais-essai.sh                 (the installer next to it)
# One line per check, "ok ..." or "FAIL ...", then "messages-anglais-essai: N ok, M FAIL"; code 0 only without FAIL.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
nok() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }

# The words of another tool's output that the installer reads as they are (its own language), and that stay.
KEPT='chargée|FU_LEAD=|arrêté|instantané|présente'
FRENCH=' (le|la|les|des|est|pas|sans|dans|pour|avec|une|aux|sur|que|qui|ou|et|ne|ce|cette|ses|son|leur|mais|donc|aucun|aucune|déjà|rien|fichier|répertoire|erreur|échoué|impossible|attendu|refusé) '

# Lines of code and of text, comments out: the whole line of a comment, and nothing else is stripped.
grep -vP '^\s*#' "$INST" > "$T/code.txt"

n=$(grep -cP '[^\x00-\x7F]' "$T/code.txt")
bad=$(grep -P '[^\x00-\x7F]' "$T/code.txt" | grep -vP "$KEPT" | head -n 5)
if [ -z "$bad" ]; then ok "M1 no character outside ASCII on a line of code or of text said ($n kept lines, all reading another tool)"
else nok "M1 non-ASCII outside the kept words: $(echo "$bad" | head -n 1 | cut -c1-120)"; fi

bad=$(grep -nP '(say|fail|echo|info|printf|msg=|why=|said=)[^#]*"[^"]*'"$FRENCH"'[^"]*"' "$T/code.txt" | grep -vP "$KEPT" | head -n 5)
if [ -z "$bad" ]; then ok "M2 no French word of the list in a text said"
else nok "M2 a French word in a text said: $(echo "$bad" | head -n 1 | cut -c1-120)"; fi

# The refusals of the commands: the installer alone, as an ordinary user, without an answers file.
for c in check install configure status prepare-release-upgrade prepare-upgrade upgrade reopen full-upgrade nothing; do
    for conf in "" "$T/absent.conf"; do
        out=$(cd "$T" && bash "$INST" $c $conf 2>&1 < /dev/null); rc=$?
        label="M3 $c ${conf:+with an answers file that does not exist}${conf:-without an answers file}"
        if [ $rc != 0 ] && ! grep -qP '[^\x00-\x7F]' <<<"$out" && ! grep -qP "$FRENCH" <<<"$out" && [ -n "$out" ]; then ok "$label: refused in English (code $rc)"
        else nok "$label: code $rc, said: $(echo "$out" | head -n 2 | cut -c1-120)"; fi
    done
done
echo "messages-anglais-essai: $((nb - ko)) ok, $ko FAIL"
[ $ko = 0 ]
