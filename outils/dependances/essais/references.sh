#!/bin/bash
# Essays of outils/dependances/references.py, on this machine: a fake upstream repository signed by a throwaway
# key (as in outils/depot/essais/controler.sh), read through file://, packages made by faux-deb.py.
#   outils/dependances/essais/references.sh <travail>
# PYTHON: the interpreter (python3 by default). GNUPG_SOCKETS: a short directory for the gpg-agent sockets.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
PY=${PYTHON:-python3}
R=$Z/outils/dependances/references.py; F=$Z/outils/depot/essais/faux-deb.py
T=$(mktemp -d "$W/essai.XXXX"); K=$T/cles; mkdir -p "$K"
S=${GNUPG_SOCKETS:-$(mktemp -d /tmp/fluidng-gpg.XXXX)}
echec=0
attendu() { # attendu <libellé> <code> <motif> -- commande…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -14; echec=1; fi
}
vrai() { # vrai <libellé> <commande…>: ok when the command succeeds
  local label=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "ÉCHEC $label"; echec=1; fi
}
home() { # home <name>: a GnuPG home with redirected sockets (a socket path has a length limit)
  local g=$T/gnupg-$1 r; r=$(basename "$T")-$1; mkdir -p "$g" "$S/$r"; chmod 700 "$g" "$S/$r"
  for s in S.gpg-agent S.gpg-agent.extra S.gpg-agent.browser S.gpg-agent.ssh S.keyboxd S.scdaemon S.dirmngr; do
    printf '%%Assuan%%\nsocket=%s/%s/%s\n' "$S" "$r" "$s" > "$g/$s"
  done
  echo "$g"
}
G=(--batch --passphrase '' --pinentry-mode loopback)
AM=$(home amont); AU=$(home autre)
for h in "$AM" "$AU"; do
  gpg --homedir "$h" "${G[@]}" --quick-gen-key "amont jetable <amont@localhost>" ed25519 sign 7d 2>/dev/null
done
gpg --homedir "$AM" --armor --export > "$K/amont.asc" 2>/dev/null
AMF=$(gpg --homedir "$AM" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')

# depot <dir> <gnupg home> [faux]: <dir>/1010/dists/jammy and its pool. Five packages: two versions of
# zimbra-alpha-lib and one of zimbra-gamma-lib in Section libs, zimbra-beta in Section utils, autre-lib (not ours)
# in Section libs. "faux": the index gives zimbra-alpha-lib 2.0 another SHA-256 than its file's.
depot() {
  local dir=$1 h=$2 mode=${3:-}
  local top=$dir/1010/dists/jammy pool=$dir/1010/pool/zimbra
  mkdir -p "$top/main/binary-amd64" "$top/main/source" "$pool"
  "$PY" -I "$F" "$pool/zimbra-alpha-lib_1.0-1zimbra8.7b1.22.04_amd64.deb" zimbra-alpha-lib 1.0-1zimbra8.7b1.22.04 a1
  "$PY" -I "$F" "$pool/zimbra-alpha-lib_2.0-1zimbra8.7b1.22.04_amd64.deb" zimbra-alpha-lib 2.0-1zimbra8.7b1.22.04 a2
  "$PY" -I "$F" "$pool/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb" zimbra-gamma-lib 3.1-1zimbra8.7b1.22.04 g
  "$PY" -I "$F" "$pool/zimbra-beta_1.0-1zimbra8.7b1.22.04_amd64.deb" zimbra-beta 1.0-1zimbra8.7b1.22.04 b
  "$PY" -I "$F" "$pool/autre-lib_1.0_amd64.deb" autre-lib 1.0 x
  "$PY" -I -c 'import gzip, hashlib, os, sys
top, pool, mode = sys.argv[1:4]
section = {"zimbra-beta": "utils"}
text = ""
for name in sorted(os.listdir(pool)):
    data = open(os.path.join(pool, name), "rb").read()
    package, version = name.split("_")[:2]
    sha = hashlib.sha256(data).hexdigest()
    if mode == "faux" and name.startswith("zimbra-alpha-lib_2.0"):
        sha = "0" * 64
    text += ("Package: %s\nVersion: %s\nArchitecture: amd64\nSection: %s\nFilename: pool/zimbra/%s\nSize: %d\nSHA256: %s\n\n"
             % (package, version, section.get(package, "libs"), name, len(data), sha))
data, src = gzip.compress(text.encode(), 9, mtime=0), gzip.compress(b"", 9, mtime=0)
open(top + "/main/binary-amd64/Packages.gz", "wb").write(data)
open(top + "/main/source/Sources.gz", "wb").write(src)
open(top + "/Release", "w").write("Origin: essai\nCodename: jammy\nDate: Sun, 08 Nov 2026 12:00:00 UTC\nComponents: main\nSHA256:\n"
                                  " %s %d main/binary-amd64/Packages.gz\n %s %d main/source/Sources.gz\n"
                                  % (hashlib.sha256(data).hexdigest(), len(data), hashlib.sha256(src).hexdigest(), len(src)))' \
    "$top" "$pool" "$mode"
  gpg --homedir "$h" "${G[@]}" --clearsign --output "$top/InRelease" "$top/Release" 2>/dev/null
}
depot "$T/amont" "$AM"
REF=("$PY" -I "$R" jammy --base "file://$T/amont/" --cle "$K/amont.asc" --empreinte "$AMF")

attendu "les zimbra-* de Section libs, toutes versions : 2 producteurs, 3 fichiers" 0 \
  "1010 jammy : 2 producteur\(s\) en 3 fichier\(s\), .* ; 3 téléchargé" -- "${REF[@]}" "$T/refs"
vrai "les trois fichiers, et eux seuls" test "$(cd "$T/refs" && ls *.deb | tr '\n' ' ')" = \
  "zimbra-alpha-lib_1.0-1zimbra8.7b1.22.04_amd64.deb zimbra-alpha-lib_2.0-1zimbra8.7b1.22.04_amd64.deb zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb "
vrai "les octets du pool" cmp "$T/refs/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb" \
  "$T/amont/1010/pool/zimbra/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb"
vrai "references.json : suite, InRelease, règle, empreintes" "$PY" -I -c 'import hashlib, json, os, sys
d = json.load(open(sys.argv[1] + "/references.json"))
assert d["suite"] == "jammy" and d["depot"] == "1010" and d["inrelease"]["date"].startswith("Sun, 08 Nov 2026")
assert d["inrelease"]["sha256"] == hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest()
assert "Section libs" in d["regle"] and len(d["fichiers"]) == 3
for f in d["fichiers"]:
    assert hashlib.sha256(open(os.path.join(sys.argv[1], f["fichier"]), "rb").read()).hexdigest() == f["sha256"]
    assert f["etat"] == "téléchargé" and f["url"].startswith("file://")' "$T/refs" "$T/amont/1010/dists/jammy/InRelease"

rm "$T/amont/1010/pool/zimbra/zimbra-alpha-lib_1.0-1zimbra8.7b1.22.04_amd64.deb"
attendu "reprise : rien de retéléchargé (le fichier du pool a disparu)" 0 "3 déjà là" -- "${REF[@]}" "$T/refs"
"$PY" -I "$F" "$T/amont/1010/pool/zimbra/zimbra-alpha-lib_1.0-1zimbra8.7b1.22.04_amd64.deb" zimbra-alpha-lib \
  1.0-1zimbra8.7b1.22.04 a1
printf 'abîmé' >> "$T/refs/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb"
attendu "reprise : une copie abîmée est refaite" 0 "2 déjà là, 1 refait" -- "${REF[@]}" "$T/refs"
vrai "la copie refaite a les octets du pool" cmp "$T/refs/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb" \
  "$T/amont/1010/pool/zimbra/zimbra-gamma-lib_3.1-1zimbra8.7b1.22.04_amd64.deb"
attendu "--seulement : un producteur" 0 "1 producteur\(s\) en 1 fichier\(s\), .* ; 1 téléchargé" -- \
  "${REF[@]}" "$T/refs-gamma" --seulement zimbra-gamma-lib

depot "$T/faux" "$AM" faux
attendu "un fichier dont l'empreinte diffère de l'index : échec, et rien de gardé" 1 \
  "zimbra-alpha-lib_2.0-1zimbra8.7b1.22.04_amd64.deb : ÉCHEC" -- \
  "$PY" -I "$R" jammy "$T/refs-faux" --base "file://$T/faux/" --cle "$K/amont.asc" --empreinte "$AMF"
vrai "ni le fichier ni son .part" test ! -e "$T/refs-faux/zimbra-alpha-lib_2.0-1zimbra8.7b1.22.04_amd64.deb" -a \
  ! -e "$T/refs-faux/zimbra-alpha-lib_2.0-1zimbra8.7b1.22.04_amd64.deb.part"
depot "$T/autre" "$AU"
attendu "un InRelease signé par une autre clé : refus" 1 "apt.py --index-seuls : échec" -- \
  "$PY" -I "$R" jammy "$T/refs-autre" --base "file://$T/autre/" --cle "$K/amont.asc" --empreinte "$AMF"
vrai "refus : aucun paquet" test -z "$(ls "$T/refs-autre"/*.deb 2>/dev/null)"

[ -z "${GNUPG_SOCKETS:-}" ] && rm -rf "$S"
[ $echec = 0 ] && echo "tout est conforme" || echo "des points en échec"
exit $echec
