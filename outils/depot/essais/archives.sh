#!/bin/bash
# Essay of « depot.py relister » and of the archives/ folder (throwaway keys, no network, no container):
#   outils/depot/essais/archives.sh <travail>
# Red before: a file put into archives/ is not listed, `verifier` says so. Green after: `relister` signs it into SHA256SUMS.
set -uo pipefail
E=$(cd "$(dirname "$0")" && pwd); DEPOT=$E/../depot.py
W=$(mkdir -p "$1" && cd "$1" && pwd); RUN=$(mktemp -d "$W/archives.XXXX"); S=$(mktemp -d /tmp/fluid-ng-gpg.XXXX)
mal=0
ok() { echo "ok    $1"; }
ko() { echo "ÉCHEC $1"; mal=1; }
G=(--batch --passphrase '' --pinentry-mode loopback)
home() { local g=$RUN/gnupg-$1; mkdir -p "$g" "$S/$1"; chmod 700 "$g" "$S/$1"
  for s in S.gpg-agent S.gpg-agent.extra S.gpg-agent.browser S.gpg-agent.ssh S.keyboxd S.scdaemon S.dirmngr; do
    printf '%%Assuan%%\nsocket=%s/%s/%s\n' "$S" "$1" "$s" > "$g/$s"; done; echo "$g"; }
C=$(home c); SIG=$(home s)
gpg --homedir "$C" "${G[@]}" --quick-gen-key 'essai jetable <essai@localhost>' ed25519 cert 7d 2>/dev/null
P=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$C" "${G[@]}" --quick-add-key "$P" ed25519 sign 7d 2>/dev/null
SUB=$(gpg --homedir "$C" --with-colons --list-keys 2>/dev/null | awk -F: '/^sub/{s=1} s&&/^fpr/{print $10; exit}')
gpg --homedir "$C" --armor --export "$P" > "$RUN/pub.asc" 2>/dev/null
gpg --homedir "$C" "${G[@]}" --export-secret-subkeys "$SUB!" 2>/dev/null | gpg --homedir "$SIG" "${G[@]}" --import 2>/dev/null
mkdir -p "$RUN/debs" && python3 -I "$E/faux-deb.py" "$RUN/debs/fluid-ng-essai_1.0-1-zcsng1_amd64.deb" fluid-ng-essai 1.0-1-zcsng1 >/dev/null
R=$RUN/depot
D() { python3 -I "$DEPOT" "$@"; }
K=(--cle-publique "$RUN/pub.asc" --primaire "$P")
D publier "$R" jammy "$RUN/debs" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" >/dev/null 2>&1 && ok "publier jammy" || ko "publier jammy"
D verifier "$R" --cle-publique "$RUN/pub.asc" 2>&1 | tail -1 | grep -q "0 problem" && ok "verifier avant : 0 problème" || ko "verifier avant"
mkdir -p "$R/archives"; head -c 4096 /dev/urandom > "$R/archives/zcs-essai.tgz"
out=$(D verifier "$R" --cle-publique "$RUN/pub.asc" 2>&1); echo "$out" | grep -q "archives/zcs-essai.tgz" && ok "ROUGE : le fichier posé mais non listé est dit" || ko "rouge : non dit ($out)"
grep -q "archives/" "$R/SHA256SUMS" && ko "SHA256SUMS liste déjà archives/" || ok "SHA256SUMS ne le liste pas encore"
D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1 | grep -q "^relisted" && ok "relister" || ko "relister"
grep -q "^$(sha256sum "$R/archives/zcs-essai.tgz" | cut -d' ' -f1)  archives/zcs-essai.tgz$" "$R/SHA256SUMS" && ok "VERT : SHA256SUMS porte la somme de l'archive" || ko "vert : somme absente"
D verifier "$R" --cle-publique "$RUN/pub.asc" 2>&1 | tail -1 | grep -q "0 problem" && ok "verifier après : 0 problème" || ko "verifier après"
gpg --homedir "$C" --verify "$R/SHA256SUMS.asc" "$R/SHA256SUMS" >/dev/null 2>&1 && ok "signature de la liste bonne" || ko "signature"
D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" >/dev/null 2>&1 && ok "relister de nouveau : rien ne change de mal" || ko "relister deux fois"
touch "$R/archives/.cache"; out=$(D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1); grep -q "^REFUSED: archives/" <<<"$out" && ok "nom en « . » refusé" || ko "nom en . accepté"; rm "$R/archives/.cache"
ln -s zcs-essai.tgz "$R/archives/lien.tgz"; out=$(D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1); grep -q "^REFUSED: archives/" <<<"$out" && ok "lien refusé" || ko "lien accepté"; rm "$R/archives/lien.tgz"
cp "$R/archives/zcs-essai.tgz" "$RUN/ancienne.tgz"; head -c 4096 /dev/urandom > "$R/archives/zcs-essai.tgz"
out=$(D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1); grep -q "^REFUSED: archives/zcs-essai.tgz: the file's sum" <<<"$out" && ok "ROUGE : une archive listée reposée sous le même nom est refusée par relister" || ko "archive changée acceptée par relister"
out=$(D publier "$R" noble "$RUN/debs" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1); grep -q "^REFUSED: archives/zcs-essai.tgz: the file's sum" <<<"$out" && ok "publier refuse aussi" || ko "archive changée acceptée par publier"
cp "$RUN/ancienne.tgz" "$R/archives/zcs-essai.tgz"; D relister "$R" --gnupghome "$SIG" --cle "$SUB" "${K[@]}" 2>&1 | grep -q "^relisted" && ok "VERT : l'archive d'origine remise, relister passe" || ko "relister après remise"
D verifier "$R" --cle-publique "$RUN/pub.asc" 2>&1 | tail -1 | grep -q "0 problem" && ok "verifier à la fin : 0 problème" || ko "verifier à la fin"
echo "travail : $RUN"; exit $mal
