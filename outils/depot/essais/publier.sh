#!/bin/bash
# Publication tests of outils/depot/depot.py, on this machine (gpg; Python 3.14+, or dpkg-deb), with throwaway keys:
#   complete/  primary key (certify) + signing subkey, as created
#   signe/     the secret signing subkey only, as on the signing machine
#   autre/     an unrelated key
#   quatre/    a key made in 2020, with an encryption subkey and a signing subkey long expired, for the checks of
#              the public key and the subkey given
# GnuPG homes live in the work directory; their agent sockets are redirected to a short directory, GNUPG_SOCKETS
# (a socket path has a length limit). Packages from paquets.sh, in <work>/debs.
#   publier.sh <work>     writes <work>/essai.XXXX/{cles,depot}, its path in <work>/dernier-essai.txt
set -uo pipefail
# These essays build in a throwaway work dir: the 25 Go guard of the launchers is not theirs to apply.
export GARDE_PLACE_MIN_GB=${GARDE_PLACE_MIN_GB:-1}
L=$(cd "$1" && pwd); D=$L/debs; DEPOT=$(cd "$(dirname "$0")/.." && pwd)/depot.py
S=${GNUPG_SOCKETS:-$(mktemp -d /tmp/fluidng-gpg.XXXX)}
RUN=$(mktemp -d "$L/essai.XXXX"); echo "$RUN" > "$L/dernier-essai.txt"
K=$RUN/cles; R=$RUN/depot
mkdir -p "$K"
echec=0
attendu() { # attendu <label> <expected code> <pattern expected in the output> -- command...
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "FAIL  $label (code $rc, expected $want, pattern \"$pattern\")"; sed 's/^/        /' <<<"$out" | tail -8; echo 1 > "$RUN/.echec"; fi
  echo "$out" >> "$RUN/essai-depot-hote.log"
}
alter() { # alter <file> <offset>: the byte at <offset> replaced by another value, never by the one it holds
  local b s0; b=$(dd if="$1" bs=1 skip="$2" count=1 2>/dev/null | od -An -tu1 | tr -d ' '); s0=$(sha256sum < "$1")
  printf "\\$(printf '%03o' $(( (b + 1) % 256 )))" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null
  [ "$(sha256sum < "$1")" != "$s0" ] || { echo "FAIL  $1 not altered at byte $2"; echo 1 > "$RUN/.echec"; }
}
home() { # home <name>: a GnuPG home with redirected sockets
  local g=$RUN/gnupg-$1 r; r=$(basename "$RUN")-$1; mkdir -p "$g" "$S/$r"; chmod 700 "$g" "$S/$r"
  for s in S.gpg-agent S.gpg-agent.extra S.gpg-agent.browser S.gpg-agent.ssh S.keyboxd S.scdaemon S.dirmngr; do
    printf '%%Assuan%%\nsocket=%s/%s/%s\n' "$S" "$r" "$s" > "$g/$s"
  done
  echo "$g"
}
G=(--batch --passphrase '' --pinentry-mode loopback)
C=$(home complete); SIG=$(home signe); A=$(home autre)
gpg --homedir "$C" "${G[@]}" --quick-gen-key 'fluid-ng throwaway test <essai@localhost>' ed25519 cert 7d 2>/dev/null
P=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$C" "${G[@]}" --quick-add-key "$P" ed25519 sign 7d 2>/dev/null
SUB=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^sub/{s=1} s&&/^fpr/{print $10; exit}')
gpg --homedir "$C" --armor --export "$P" > "$K/pub.asc" 2>/dev/null
gpg --homedir "$C" "${G[@]}" --export-secret-subkeys "$SUB!" 2>/dev/null | gpg --homedir "$SIG" "${G[@]}" --import 2>/dev/null
gpg --homedir "$A" "${G[@]}" --quick-gen-key 'other key <autre@localhost>' ed25519 cert 7d 2>/dev/null
PA=$(gpg --homedir "$A" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$A" "${G[@]}" --quick-add-key "$PA" ed25519 sign 7d 2>/dev/null
PAS=$(gpg --homedir "$A" --with-colons --list-keys 2>/dev/null | awk -F: '/^sub/{s=1} s&&/^fpr/{print $10; exit}')
gpg --homedir "$A" --armor --export "$PA" > "$K/autre.asc" 2>/dev/null
Q=$(home quatre)
gpg --homedir "$Q" "${G[@]}" --faked-system-time 20200101T000000 --quick-gen-key 'quatre <quatre@localhost>' ed25519 cert never 2>/dev/null
PQ=$(gpg --homedir "$Q" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$Q" "${G[@]}" --faked-system-time 20200102T000000 --quick-add-key "$PQ" ed25519 sign 1d 2>/dev/null
gpg --homedir "$Q" "${G[@]}" --quick-add-key "$PQ" cv25519 encr 7d 2>/dev/null
subkey_of() { # subkey_of <home> <capability>: the fingerprint of the first subkey with it
  gpg --homedir "$1" --with-colons --fixed-list-mode --list-keys 2>/dev/null \
    | awk -F: -v c="$2" '/^sub/{s = ($12 ~ c)} s && /^fpr/{print $10; exit}'
}
QS=$(subkey_of "$Q" s); QE=$(subkey_of "$Q" e)
gpg --homedir "$Q" --armor --export "$PQ" > "$K/quatre.asc" 2>/dev/null
cat "$K/pub.asc" "$K/autre.asc" > "$K/deux.asc"
echo "primary $P, subkey $SUB; in signe/: $(gpg --homedir "$SIG" --with-colons --list-secret-keys 2>/dev/null | awk -F: '/^(sec|ssb)/{printf "%s ", $1}')"
: > "$RUN/essai-depot-hote.log"

pub() { python3 -I "$DEPOT" publier "$R" "$@" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --primaire "$P"; }
lien() { readlink "$R/dists/$1" 2>/dev/null || echo none; }

attendu "rules: name, revision, epoch, other release, architecture refused" 1 "5 package\(s\) refused" -- pub jammy "$D/jammy/mauvais"
[ ! -e "$R/dists" ] && echo "ok    nothing is published after a refusal" || { echo "FAIL  dists created after a refusal"; echo 1 > "$RUN/.echec"; }
attendu "first publication of jammy" 0 "2 package\(s\) added" -- pub jammy "$D/jammy/bon"
j1=$(lien jammy)
attendu "republish the same bytes: nothing new" 0 "nothing new" -- pub jammy "$D/jammy/bon"
attendu "same version, other bytes: refused" 1 "already published with other bytes" -- pub jammy "$D/jammy/autre"
[ "$(lien jammy)" = "$j1" ] && echo "ok    dists/jammy unchanged after the refusal" || { echo "FAIL  dists/jammy changed"; echo 1 > "$RUN/.echec"; }
sleep 1
attendu "second revision (+zcsng2)" 0 "1 package\(s\) added, 3 in the index" -- pub jammy "$D/jammy/v2"
attendu "noble" 0 "2 package\(s\) added" -- pub noble "$D/noble/bon"
sleep 1
attendu "noble, second revision" 0 "3 in the index" -- pub noble "$D/noble/v2"
attendu "jammy package in noble: refused" 1 "built for Ubuntu 22.04" -- pub noble "$D/jammy/v2"
attendu "sign with the primary key (certify only): refused" 1 "is not a subkey of $P" -- \
  python3 -I "$DEPOT" publier "$R" jammy "$D/jammy/autre" --gnupghome "$C" --cle "$P" --cle-publique "$K/pub.asc" --primaire "$P"
attendu "existing repository read back with another public key: refused" 1 "signature refused" -- \
  python3 -I "$DEPOT" publier "$R" jammy "$D/jammy/v2" --gnupghome "$SIG" --cle "$PAS" --cle-publique "$K/autre.asc" --primaire "$PA" --essai

# The public key and the subkey given, checked before anything is read or written: one primary key, the one expected
# (ours by default), and a signing subkey of it, neither expired nor revoked.
NR=$RUN/depot-refuse
attendu "public key of a primary other than ours (default): refused" 1 "expected only 32FDEA8E693E0A523394D8607E786603F8B66473" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc"
attendu "same refusal in a dry run" 1 "expected only 32FDEA8E" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --essai
attendu "two primary keys in the file: refused" 1 "primary key\(s\) $P, $PA, expected only" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/deux.asc" --primaire "$P"
attendu "subkey of another key: refused" 1 "$SUB is not a subkey of $PQ" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/quatre.asc" --primaire "$PQ"
attendu "encryption subkey: refused" 1 "$QE is not a signing subkey" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$Q" --cle "$QE" --cle-publique "$K/quatre.asc" --primaire "$PQ"
attendu "expired signing subkey: refused" 1 "subkey $QS expired" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$Q" --cle "$QS" --cle-publique "$K/quatre.asc" --primaire "$PQ"
[ ! -e "$NR" ] && echo "ok    nothing is written after these refusals" || { echo "FAIL  $NR created after a key refusal"; echo 1 > "$RUN/.echec"; }
attendu "verified signature: a subkey other than the one named is refused" 1 "not by the subkey 0{40}" -- \
  python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import depot
k = depot.Keyring(sys.argv[2])
try:
    k.verify(sys.argv[3], signer="0" * 40)
except depot.Refus as e:
    sys.exit("REFUSED: %s" % e)
finally:
    k.close()' "$(dirname "$DEPOT")" "$K/pub.asc" "$R/dists/jammy/InRelease"

# fluid-ng-archive-keyring, published twice: the key as created, then republished with its subkey extended,
# as before the subkey's expiry. apt.sh installs the first from a snapshot, then gets the second by apt.
# dpkg-deb builds it, the only writer of its bytes (paquets/fluid-ng-archive-keyring/construire.py).
TR=$(cd "$(dirname "$0")/../../../paquets/fluid-ng-archive-keyring" && pwd)
attendu "keyring v1 built" 0 '"essai": true' -- python3 -I "$TR/construire.py" "$RUN/trousseau-v1" --cle "$K/pub.asc" --version 2026.11.08
attendu "keyring v1 checked" 0 "conforme" -- python3 -I "$TR/verifier.py" "$RUN/trousseau-v1/fluid-ng-archive-keyring_2026.11.08-fluidng1_all.deb" --empreinte "$P" --sous-cle "$SUB"
attendu "verifier.py refuses a keyring of a key other than the one of cle.json" 1 "primary keys" -- \
  python3 -I "$TR/verifier.py" "$RUN/trousseau-v1/fluid-ng-archive-keyring_2026.11.08-fluidng1_all.deb"
attendu "keyring v1 published (jammy)" 0 "1 package\(s\) added" -- pub jammy "$RUN/trousseau-v1"
attendu "keyring v1 published (noble)" 0 "1 package\(s\) added" -- pub noble "$RUN/trousseau-v1"
basename "$(dirname "$(dirname "$(readlink "$R/dists/noble")")")" > "$RUN/instantane-trousseau-v1.txt"
gpg --homedir "$C" "${G[@]}" --quick-set-expire "$P" 14d "$SUB" 2>/dev/null
gpg --homedir "$C" --armor --export "$P" > "$K/pub2.asc" 2>/dev/null
cmp -s "$K/pub.asc" "$K/pub2.asc" && { echo "FAIL  republished key identical"; echo 1 > "$RUN/.echec"; } || echo "ok    republished key: subkey extended from 7 to 14 days"
sleep 1
attendu "keyring v2 built" 0 '"essai": true' -- python3 -I "$TR/construire.py" "$RUN/trousseau-v2" --cle "$K/pub2.asc" --version 2026.11.09
attendu "keyring v2 checked" 0 "conforme" -- python3 -I "$TR/verifier.py" "$RUN/trousseau-v2/fluid-ng-archive-keyring_2026.11.09-fluidng1_all.deb" --empreinte "$P" --sous-cle "$SUB"
attendu "keyring v2 published (jammy)" 0 "1 package\(s\) added" -- pub jammy "$RUN/trousseau-v2"
attendu "keyring v2 published (noble)" 0 "1 package\(s\) added" -- pub noble "$RUN/trousseau-v2"
attendu "verifier: repository intact" 0 " 0 problem" -- python3 -I "$DEPOT" verifier "$R" --cle-publique "$K/pub.asc"

# Origin and Label zcs-ng stay as long as the repository keeps its address: apt refuses a Release whose Origin or Label
# changed at the same address until the administrator accepts it (apt-secure(8), "INFORMATION CHANGES"), so every
# server would stop updating. They change with a new address only (event adresse-apt-neuve, essais/nom-liste.txt).
for s in jammy noble; do
  ol=$(grep -E '^(Origin|Label): ' "$R/dists/$s/InRelease" | tr '\n' ' ')
  [ "$ol" = "Origin: zcs-ng Label: zcs-ng " ] && echo "ok    $s: Origin and Label zcs-ng, unchanged at this address" \
    || { echo "FAIL  $s: '$ol': Origin and Label change only with the address of the repository (adresse-apt-neuve)"; echo 1 > "$RUN/.echec"; }
done
# The same repository with Origin and Label fluid-ng, signed again by the subkey: apt.sh serves it at the address of
# the first, and apt refuses it (step 9b), the proof of the rule above.
RO=$RUN/depot-origine; cp -R "$R" "$RO"
attendu "repository copy with Origin and Label fluid-ng, signed again" 0 "^2 Release signed again$" -- \
  python3 -I -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import depot
ro, home, sub, pub = sys.argv[2:6]
k = depot.Keyring(pub)
try:
    for s in ("jammy", "noble"):
        p = os.path.realpath(os.path.join(ro, "dists", s, "Release"))
        t = open(p).read()
        n = t.replace("Origin: zcs-ng\n", "Origin: fluid-ng\n", 1).replace("Label: zcs-ng\n", "Label: fluid-ng\n", 1)
        assert n.count("fluid-ng\n") >= 2 and p.startswith(os.path.realpath(ro) + "/"), p
        os.remove(p); open(p, "w").write(n)
        depot.sign(home, sub, p, k)
finally:
    k.close()
print("2 Release signed again")' "$(dirname "$DEPOT")" "$RO" "$SIG" "$SUB" "$K/pub.asc"

# A tampered copy: one byte of a package, then SHA256SUMS.
T=$(mktemp -d "$RUN/altere.XXXX"); cp -R "$R" "$T/depot"
f=$(find "$T/depot/pool/jammy" -name 'zimbra-essai_1.0-1.u22+zcsng2_amd64.deb')
alter "$f" 200
attendu "verifier: one byte changed in the pool" 1 "does not match the index" -- python3 -I "$DEPOT" verifier "$T/depot" --cle-publique "$K/pub.asc"
alter "$T/depot/SHA256SUMS" 3
attendu "verifier: SHA256SUMS changed" 1 "SHA256SUMS : signature refused" -- python3 -I "$DEPOT" verifier "$T/depot" --cle-publique "$K/pub.asc"

# A test repository, signed by a second signing subkey of the same primary key, as the test subkey 4BEBF761 of ours:
# the key the archives carry (pub.asc) does not trust it, the test key (pub-essai.asc, both subkeys) does. apt.sh
# serves it (step 14). Made last: the new subkey would change the keys exported above.
gpg --homedir "$C" "${G[@]}" --quick-add-key "$P" ed25519 sign 7d 2>/dev/null
SUB2=$(gpg --homedir "$C" --with-colons --fixed-list-mode --list-keys 2>/dev/null | awk -F: '/^sub/{n++} n == 2 && /^fpr/{print $10; exit}')
gpg --homedir "$C" --armor --export "$P" > "$K/pub-essai.asc" 2>/dev/null
SIG2=$(home signe-essai)
gpg --homedir "$C" "${G[@]}" --export-secret-subkeys "$SUB2!" 2>/dev/null | gpg --homedir "$SIG2" "${G[@]}" --import 2>/dev/null
RE=$RUN/depot-essai
pube() { python3 -I "$DEPOT" publier "$RE" "$@" --gnupghome "$SIG2" --cle "$SUB2" --cle-publique "$K/pub-essai.asc" --primaire "$P"; }
attendu "test repository, second subkey, with the shipped public key: refused" 1 "$SUB2 is not a subkey of $P" -- \
  python3 -I "$DEPOT" publier "$RE" jammy "$D/jammy/bon" --gnupghome "$SIG2" --cle "$SUB2" --cle-publique "$K/pub.asc" --primaire "$P"
attendu "test repository jammy, signed by the second subkey" 0 "2 package\(s\) added" -- pube jammy "$D/jammy/bon"
sleep 1
attendu "test repository noble" 0 "2 package\(s\) added" -- pube noble "$D/noble/bon"
attendu "test repository read back with the test key" 0 " 0 problem" -- python3 -I "$DEPOT" verifier "$RE" --cle-publique "$K/pub-essai.asc"
attendu "test repository read back with the shipped key: refused" 1 "signature refused" -- python3 -I "$DEPOT" verifier "$RE" --cle-publique "$K/pub.asc"

echo "--- state"
echo "dists/jammy -> $(lien jammy)"; echo "dists/noble -> $(lien noble)"
ls "$R/instantanes"; wc -l < "$R/journal.jsonl" | sed 's/^/log: /'; wc -l < "$R/SHA256SUMS" | sed 's/^/SHA256SUMS: /'
echo "$j1" > "$RUN/premier-instantane-jammy.txt"
[ -e "$RUN/.echec" ] && echo "RESULT: FAIL" || echo "RESULT: PASS"
