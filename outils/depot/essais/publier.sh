#!/bin/bash
# Publication essays of outils/depot/depot.py, on this machine (gpg; Python 3.14+, or dpkg-deb), with throwaway keys:
#   complete/  primary key (certify) + signing subkey, as created
#   signe/     the secret signing subkey only, as on the signing machine
#   autre/     an unrelated key
#   quatre/    a key made in 2020, with an encryption subkey and a signing subkey long expired, for the checks of
#              the public key and the subkey given
# GnuPG homes live in the work directory; their agent sockets are redirected to a short directory, GNUPG_SOCKETS
# (a socket path has a length limit). Packages from paquets.sh, in <travail>/debs.
#   publier.sh <travail>     writes <travail>/essai.XXXX/{cles,depot}, its path in <travail>/dernier-essai.txt
set -uo pipefail
L=$(cd "$1" && pwd); D=$L/debs; DEPOT=$(cd "$(dirname "$0")/.." && pwd)/depot.py
S=${GNUPG_SOCKETS:-$(mktemp -d /tmp/fluidng-gpg.XXXX)}
RUN=$(mktemp -d "$L/essai.XXXX"); echo "$RUN" > "$L/dernier-essai.txt"
K=$RUN/cles; R=$RUN/depot
mkdir -p "$K"
echec=0
attendu() { # attendu <libellé> <code attendu> <motif attendu dans la sortie> -- commande...
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -8; echo 1 > "$RUN/.echec"; fi
  echo "$out" >> "$RUN/essai-depot-hote.log"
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
gpg --homedir "$C" "${G[@]}" --quick-gen-key 'fluid-ng essai jetable <essai@localhost>' ed25519 cert 7d 2>/dev/null
P=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$C" "${G[@]}" --quick-add-key "$P" ed25519 sign 7d 2>/dev/null
SUB=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^sub/{s=1} s&&/^fpr/{print $10; exit}')
gpg --homedir "$C" --armor --export "$P" > "$K/pub.asc" 2>/dev/null
gpg --homedir "$C" "${G[@]}" --export-secret-subkeys "$SUB!" 2>/dev/null | gpg --homedir "$SIG" "${G[@]}" --import 2>/dev/null
gpg --homedir "$A" "${G[@]}" --quick-gen-key 'autre clé <autre@localhost>' ed25519 cert 7d 2>/dev/null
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
echo "principale $P, sous-clé $SUB ; dans signe/ : $(gpg --homedir "$SIG" --with-colons --list-secret-keys 2>/dev/null | awk -F: '/^(sec|ssb)/{printf "%s ", $1}')"
: > "$RUN/essai-depot-hote.log"

pub() { python3 -I "$DEPOT" publier "$R" "$@" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --primaire "$P"; }
lien() { readlink "$R/dists/$1" 2>/dev/null || echo aucun; }

attendu "règles : nom, révision, époque, autre série, architecture refusés" 1 "5 paquet\(s\) refusé" -- pub jammy "$D/jammy/mauvais"
[ ! -e "$R/dists" ] && echo "ok    rien n'est publié après un refus" || { echo "ÉCHEC dists créé après un refus"; echo 1 > "$RUN/.echec"; }
attendu "première publication jammy" 0 "2 paquet\(s\) ajouté" -- pub jammy "$D/jammy/bon"
j1=$(lien jammy)
attendu "republier les mêmes octets : rien de nouveau" 0 "rien de nouveau" -- pub jammy "$D/jammy/bon"
attendu "même version, autres octets : refus" 1 "déjà publié avec d'autres octets" -- pub jammy "$D/jammy/autre"
[ "$(lien jammy)" = "$j1" ] && echo "ok    dists/jammy inchangé après le refus" || { echo "ÉCHEC dists/jammy a changé"; echo 1 > "$RUN/.echec"; }
sleep 1
attendu "seconde révision (+zcsng2)" 0 "1 paquet\(s\) ajouté\(s\), 3 dans l'index" -- pub jammy "$D/jammy/v2"
attendu "noble" 0 "2 paquet\(s\) ajouté" -- pub noble "$D/noble/bon"
sleep 1
attendu "noble, seconde révision" 0 "3 dans l'index" -- pub noble "$D/noble/v2"
attendu "paquet jammy dans noble : refus" 1 "construit pour Ubuntu 22.04" -- pub noble "$D/jammy/v2"
attendu "signer avec la clé principale (certification seule) : refus" 1 "n'est pas une sous-clé de $P" -- \
  python3 -I "$DEPOT" publier "$R" jammy "$D/jammy/autre" --gnupghome "$C" --cle "$P" --cle-publique "$K/pub.asc" --primaire "$P"
attendu "dépôt existant relu avec une autre clé publique : refus" 1 "signature refusée" -- \
  python3 -I "$DEPOT" publier "$R" jammy "$D/jammy/v2" --gnupghome "$SIG" --cle "$PAS" --cle-publique "$K/autre.asc" --primaire "$PA" --essai

# The public key and the subkey given, checked before anything is read or written: one primary key, the one expected
# (ours by default), and a signing subkey of it, neither expired nor revoked.
NR=$RUN/depot-refuse
attendu "clé publique d'une autre primaire que la nôtre (défaut) : refus" 1 "attendu la seule 32FDEA8E693E0A523394D8607E786603F8B66473" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc"
attendu "même refus à blanc" 1 "attendu la seule 32FDEA8E" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --essai
attendu "deux clés principales dans le fichier : refus" 1 "clé\(s\) principale\(s\) $P, $PA, attendu la seule" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/deux.asc" --primaire "$P"
attendu "sous-clé d'une autre clé : refus" 1 "$SUB n'est pas une sous-clé de $PQ" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/quatre.asc" --primaire "$PQ"
attendu "sous-clé de chiffrement : refus" 1 "$QE n'est pas une sous-clé de signature" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$Q" --cle "$QE" --cle-publique "$K/quatre.asc" --primaire "$PQ"
attendu "sous-clé de signature expirée : refus" 1 "sous-clé $QS expirée" -- \
  python3 -I "$DEPOT" publier "$NR" jammy "$D/jammy/bon" --gnupghome "$Q" --cle "$QS" --cle-publique "$K/quatre.asc" --primaire "$PQ"
[ ! -e "$NR" ] && echo "ok    rien n'est écrit après ces refus" || { echo "ÉCHEC $NR créé après un refus de clé"; echo 1 > "$RUN/.echec"; }
attendu "signature vérifiée : une autre sous-clé que celle nommée est refusée" 1 "pas par la sous-clé 0{40}" -- \
  python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import depot
k = depot.Keyring(sys.argv[2])
try:
    k.verify(sys.argv[3], signer="0" * 40)
except depot.Refus as e:
    sys.exit("REFUS : %s" % e)
finally:
    k.close()' "$(dirname "$DEPOT")" "$K/pub.asc" "$R/dists/jammy/InRelease"

# zcs-ng-archive-keyring, published twice: the key as created, then republished with its subkey extended,
# as before the subkey's expiry. apt.sh installs the first from a snapshot, then gets the second by apt.
TR=$(cd "$(dirname "$0")/../../../paquets/zcs-ng-archive-keyring" && pwd)
attendu "trousseau v1 construit" 0 '"essai": true' -- python3 -I "$TR/construire.py" "$RUN/trousseau-v1" --cle "$K/pub.asc" --version 2026.11.08
attendu "trousseau v1 vérifié" 0 "conforme" -- python3 -I "$TR/verifier.py" "$RUN/trousseau-v1/zcs-ng-archive-keyring_2026.11.08-zcsng1_all.deb" --empreinte "$P" --sous-cle "$SUB"
attendu "verifier.py refuse un trousseau d'une autre clé que celle de cle.json" 1 "clés principales" -- \
  python3 -I "$TR/verifier.py" "$RUN/trousseau-v1/zcs-ng-archive-keyring_2026.11.08-zcsng1_all.deb"
attendu "trousseau v1 publié (jammy)" 0 "1 paquet\(s\) ajouté" -- pub jammy "$RUN/trousseau-v1"
attendu "trousseau v1 publié (noble)" 0 "1 paquet\(s\) ajouté" -- pub noble "$RUN/trousseau-v1"
basename "$(dirname "$(dirname "$(readlink "$R/dists/noble")")")" > "$RUN/instantane-trousseau-v1.txt"
gpg --homedir "$C" "${G[@]}" --quick-set-expire "$P" 14d "$SUB" 2>/dev/null
gpg --homedir "$C" --armor --export "$P" > "$K/pub2.asc" 2>/dev/null
cmp -s "$K/pub.asc" "$K/pub2.asc" && { echo "ÉCHEC clé republiée identique"; echo 1 > "$RUN/.echec"; } || echo "ok    clé republiée : sous-clé prolongée de 7 à 14 jours"
sleep 1
attendu "trousseau v2 construit" 0 '"essai": true' -- python3 -I "$TR/construire.py" "$RUN/trousseau-v2" --cle "$K/pub2.asc" --version 2026.11.09
attendu "trousseau v2 vérifié" 0 "conforme" -- python3 -I "$TR/verifier.py" "$RUN/trousseau-v2/zcs-ng-archive-keyring_2026.11.09-zcsng1_all.deb" --empreinte "$P" --sous-cle "$SUB"
attendu "trousseau v2 publié (jammy)" 0 "1 paquet\(s\) ajouté" -- pub jammy "$RUN/trousseau-v2"
attendu "trousseau v2 publié (noble)" 0 "1 paquet\(s\) ajouté" -- pub noble "$RUN/trousseau-v2"
attendu "verifier : dépôt intact" 0 " 0 problème" -- python3 -I "$DEPOT" verifier "$R" --cle-publique "$K/pub.asc"

# A tampered copy: one byte of a package, then SHA256SUMS.
T=$(mktemp -d "$RUN/altere.XXXX"); cp -R "$R" "$T/depot"
f=$(find "$T/depot/pool/jammy" -name 'zimbra-essai_1.0-1.u22+zcsng2_amd64.deb')
printf 'X' | dd of="$f" bs=1 seek=200 conv=notrunc 2>/dev/null
attendu "verifier : un octet changé dans le pool" 1 "ne correspond pas à l'index" -- python3 -I "$DEPOT" verifier "$T/depot" --cle-publique "$K/pub.asc"
printf '0' | dd of="$T/depot/SHA256SUMS" bs=1 seek=3 conv=notrunc 2>/dev/null
attendu "verifier : SHA256SUMS changé" 1 "SHA256SUMS : signature refusée" -- python3 -I "$DEPOT" verifier "$T/depot" --cle-publique "$K/pub.asc"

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
attendu "dépôt d'essai, seconde sous-clé, avec la clé publique livrée : refus" 1 "$SUB2 n'est pas une sous-clé de $P" -- \
  python3 -I "$DEPOT" publier "$RE" jammy "$D/jammy/bon" --gnupghome "$SIG2" --cle "$SUB2" --cle-publique "$K/pub.asc" --primaire "$P"
attendu "dépôt d'essai jammy, signé par la seconde sous-clé" 0 "2 paquet\(s\) ajouté" -- pube jammy "$D/jammy/bon"
sleep 1
attendu "dépôt d'essai noble" 0 "2 paquet\(s\) ajouté" -- pube noble "$D/noble/bon"
attendu "dépôt d'essai relu avec la clé d'essai" 0 " 0 problème" -- python3 -I "$DEPOT" verifier "$RE" --cle-publique "$K/pub-essai.asc"
attendu "dépôt d'essai relu avec la clé livrée : refus" 1 "signature refusée" -- python3 -I "$DEPOT" verifier "$RE" --cle-publique "$K/pub.asc"

echo "--- état"
echo "dists/jammy -> $(lien jammy)"; echo "dists/noble -> $(lien noble)"
ls "$R/instantanes"; wc -l < "$R/journal.jsonl" | sed 's/^/journal : /'; wc -l < "$R/SHA256SUMS" | sed 's/^/SHA256SUMS : /'
echo "$j1" > "$RUN/premier-instantane-jammy.txt"
[ -e "$RUN/.echec" ] && echo "RÉSULTAT : en échec" || echo "RÉSULTAT : conforme"
