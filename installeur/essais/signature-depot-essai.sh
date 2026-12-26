#!/bin/bash
# The signature of the repository, checked by the check before anything is installed (repo_signature_ok): a InRelease signed by the key the
# archive delivers (or APT_KEY) passes; one signed by another key is refused, with its sentence and the reason repo_unsigned; one that is not
# signed at all too; nothing is said when it cannot be judged (no key to read). Real gpg keys made for the essay in a throwaway home.
#   bash installeur/essais/signature-depot-essai.sh
# Needs gpg and gpgv. Any user, no network, nothing outside a temporary directory. Code 0 only without FAIL.
set -u
I=$(cd "$(dirname "$0")/.." && pwd)/fluid-ng-installer
[ -f "$I" ] || { echo "FAIL $I absent"; exit 1; }
command -v gpg > /dev/null && command -v gpgv > /dev/null || { echo "signature-depot-essai: gpg or gpgv absent, not tried"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; chmod 700 "$T"
n=0; bad=0
ok() { n=$((n + 1)); echo "ok    $1"; }
ko() { n=$((n + 1)); bad=$((bad + 1)); echo "FAIL  $1"; }
nd=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$I" | cut -d: -f1)
head -n $((nd - 1)) "$I" > "$T/fonctions.sh"
# shellcheck disable=SC1091
source "$T/fonctions.sh"
SAID=$T/said; say() { echo "$*" >> "$SAID"; }
ev_reason() { [ -n "$EV_REASON" ] || EV_REASON=$1; }
mkdir -p "$T/ga" "$T/gb"; chmod 700 "$T/ga" "$T/gb"
GNUPGHOME=$T/ga gpg --batch --quiet --passphrase '' --quick-gen-key "essai A <a@example.org>" default default never > /dev/null 2>&1
GNUPGHOME=$T/gb gpg --batch --quiet --passphrase '' --quick-gen-key "essai B <b@example.org>" default default never > /dev/null 2>&1
GNUPGHOME=$T/ga gpg --batch --armor --export > "$T/a.asc"
printf 'Origin: essai\nSuite: noble\n' > "$T/rel.txt"
GNUPGHOME=$T/ga gpg --batch --quiet --clearsign -o "$T/InRelease.a" "$T/rel.txt"
GNUPGHOME=$T/gb gpg --batch --quiet --clearsign -o "$T/InRelease.b" "$T/rel.txt"
APT_REPOSITORY=fluid-ng; APT_URI=https://apt.example.org; EV_REASON=
archive_key_cat() { cat "$T/a.asc"; }
APT_KEY=
: > "$SAID"; repo_signature_ok "$T/InRelease.a"; rc=$?
[ $rc = 0 ] && [ ! -s "$SAID" ] && ok "signed by the key of the archive: passes, nothing said" || ko "the right signature: rc=$rc said=$(cat "$SAID")"
: > "$SAID"; repo_signature_ok "$T/InRelease.b"; rc=$?
[ $rc = 1 ] && ok "signed by another key: refused" || ko "another key: rc=$rc"
grep -q "is not signed by the key this archive delivers (util/fluid-ng-apt.asc)" "$SAID" && ok "… the sentence names the key of the archive" || ko "sentence: $(cat "$SAID")"
[ "$EV_REASON" = repo_unsigned ] && ok "… the reason is repo_unsigned" || ko "reason '$EV_REASON'"
: > "$SAID"; EV_REASON=; printf 'Origin: essai\n' > "$T/InRelease.none"; repo_signature_ok "$T/InRelease.none"; rc=$?
[ $rc = 1 ] && ok "not signed at all: refused" || ko "unsigned: rc=$rc"
mkdir -p "$T/gab"; chmod 700 "$T/gab"
GNUPGHOME=$T/ga gpg --batch --quiet --export-secret-keys | GNUPGHOME=$T/gab gpg --batch --quiet --import 2> /dev/null
GNUPGHOME=$T/gb gpg --batch --quiet --export-secret-keys | GNUPGHOME=$T/gab gpg --batch --quiet --import 2> /dev/null
GNUPGHOME=$T/gab gpg --batch --quiet --clearsign -u "essai A" -u "essai B" -o "$T/InRelease.ab" "$T/rel.txt"
: > "$SAID"; EV_REASON=; APT_KEY=; repo_signature_ok "$T/InRelease.ab"; rc=$?
[ $rc = 0 ] && ok "a file signed twice, one signature known: passes (as for apt)" || ko "double signature: rc=$rc"
APT_KEY=$T/a.asc; : > "$SAID"; EV_REASON=; repo_signature_ok "$T/InRelease.a"; rc=$?
[ $rc = 0 ] && ok "with APT_KEY: the key of APT_KEY is the one" || ko "APT_KEY right: rc=$rc"
: > "$SAID"; repo_signature_ok "$T/InRelease.b"; rc=$?
[ $rc = 1 ] && grep -q "test key APT_KEY" "$SAID" && ok "… another key: refused, and the sentence says APT_KEY" || ko "APT_KEY wrong: rc=$rc $(cat "$SAID")"
APT_KEY=; archive_key_cat() { :; }; : > "$SAID"; repo_signature_ok "$T/InRelease.b"; rc=$?
[ $rc = 0 ] && [ ! -s "$SAID" ] && ok "no key to read: cannot be judged, nothing said" || ko "no key: rc=$rc"
APT_REPOSITORY=zimbra-mirror; archive_key_cat() { cat "$T/a.asc"; }; repo_signature_ok "$T/InRelease.b"; rc=$?
[ $rc = 0 ] && ok "another repository than ours (the mirror): not judged" || ko "mirror: rc=$rc"
echo "signature-depot-essai: $((n - bad)) ok, $bad FAIL"
[ "$bad" = 0 ]
