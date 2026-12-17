#!/bin/bash
# Tests of the whole-chain rule of assembler.py (--chaine, --recettes), of its revision rule, and of
# controler.py, on this machine: no container, no dpkg (faux-deb.py), gpg with throwaway keys.
#   outils/depot/essais/controler.sh <travail>
# PYTHON: the interpreter (python3 by default). GNUPG_SOCKETS: a short directory for the gpg-agent sockets.
set -uo pipefail
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# *//'; exit 2; }
E=$(cd "$(dirname "$0")" && pwd); Z=$(cd "$E/../../.." && pwd)
W=$(mkdir -p "$1" && cd "$1" && pwd)
PY=${PYTHON:-python3}
A=$Z/outils/depot/assembler.py; D=$Z/outils/depot/depot.py; C=$Z/outils/depot/controler.py; F=$E/faux-deb.py
N=$(cat "$Z/sources/revision-zcsng")
T=$(mktemp -d "$W/essai.XXXX"); K=$T/cles; mkdir -p "$K"
S=${GNUPG_SOCKETS:-$(mktemp -d /tmp/fluidng-gpg.XXXX)}
echec=0
alter() { # alter <file> <offset>: the byte at <offset> replaced by another value, never by the one it holds
  local b s0; b=$(dd if="$1" bs=1 skip="$2" count=1 2>/dev/null | od -An -tu1 | tr -d ' '); s0=$(sha256sum < "$1")
  printf "\\$(printf '%03o' $(( (b + 1) % 256 )))" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null
  [ "$(sha256sum < "$1")" != "$s0" ] || { echo "FAIL  $1 not altered at byte $2"; echec=1; }
}
attendu() { # attendu <label> <code> <pattern> -- command…
  local label=$1 want=$2 pattern=$3; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"; else
    echo "FAIL $label (code $rc, expected $want, pattern '$pattern')"; sed 's/^/        /' <<<"$out" | tail -14; echec=1; fi
  echo "$out" >> "$T/sorties.log"
}
home() { # home <name>: a GnuPG home with redirected sockets (a socket path has a length limit)
  local g=$T/gnupg-$1 r; r=$(basename "$T")-$1; mkdir -p "$g" "$S/$r"; chmod 700 "$g" "$S/$r"
  for s in S.gpg-agent S.gpg-agent.extra S.gpg-agent.browser S.gpg-agent.ssh S.keyboxd S.scdaemon S.dirmngr; do
    printf '%%Assuan%%\nsocket=%s/%s/%s\n' "$S" "$r" "$s" > "$g/$s"
  done
  echo "$g"
}
G=(--batch --passphrase '' --pinentry-mode loopback)
CG=$(home complete); SIG=$(home signe); AM=$(home amont); AU=$(home autre)
gpg --homedir "$CG" "${G[@]}" --quick-gen-key 'fluid-ng test throwaway <essai@localhost>' ed25519 cert 7d 2>/dev/null
P=$(gpg --homedir "$CG" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
gpg --homedir "$CG" "${G[@]}" --quick-add-key "$P" ed25519 sign 7d 2>/dev/null
SUB=$(gpg --homedir "$CG" --with-colons --list-keys 2>/dev/null | awk -F: '/^sub/{s=1} s&&/^fpr/{print $10; exit}')
gpg --homedir "$CG" --armor --export "$P" > "$K/pub.asc" 2>/dev/null
gpg --homedir "$CG" "${G[@]}" --export-secret-subkeys "$SUB!" 2>/dev/null | gpg --homedir "$SIG" "${G[@]}" --import 2>/dev/null
for h in "$AM" "$AU"; do
  gpg --homedir "$h" "${G[@]}" --quick-gen-key "throwaway upstream <amont@localhost>" ed25519 sign 7d 2>/dev/null
done
gpg --homedir "$AM" --armor --export > "$K/amont.asc" 2>/dev/null

# --- Fake recipes, a git repository like recettes20/packages, and a fake pass of the chain, jammy: three recipes,
# gamma after a platform section as in the real build-order (the first such header ended the list until f3f5d1e);
# beta failed, then was built again (--seulement). Each line says what its build read (chaine.recipe_state).
R=$T/recettes; mkdir -p "$R/packages" "$R/zimbra-package-stub/bin"
printf '# fake order\nthirdparty/alpha\n\nthirdparty/beta\n RHEL6 only:\n  thirdparty/rhel\nthirdparty/gamma\n' > "$R/packages/build-order"
printf 'PKG_ROOT = ../..\n' > "$R/packages/package.def"
printf 'ALPHA_VERSION = 1.0\nBETA_VERSION = 2.0\nGAMMA_VERSION = 3.0\n' > "$R/packages/versions.def"
for x in alpha:ALPHA beta:BETA gamma:GAMMA rhel:RHEL; do
  mkdir -p "$R/packages/thirdparty/${x%%:*}"
  printf 'include ../../package.def\ninclude ../../versions.def\nzname = zimbra-%s\npvers = $(%s_VERSION)\nimprimer-local:\n\t@true\n' \
    "${x%%:*}" "${x#*:}" > "$R/packages/thirdparty/${x%%:*}/Makefile"
done
printf '#!/bin/sh\necho UBUNTU22_64\n' > "$R/zimbra-package-stub/bin/get_plat_tag.sh"
gitc() { git -C "$1" -c user.name=essai -c user.email=essai@localhost "${@:2}"; }
git -C "$R/packages" init -q && gitc "$R/packages" add -A && gitc "$R/packages" commit -q -m recettes
OLD_TREE=$(git -C "$R/packages" rev-parse 'HEAD^{tree}')
export MK="Makefile ../../package.def ../../versions.def /w/outils/imprimer.mk"   # MAKEFILE_LIST, as the info step gives it
V=1zimbra8.7b1.22.04+zcsng$N
ligne() { # ligne <passe> <recette> <code> <.deb>...: a line of chaine.jsonl, with what the build read from $RECETTES
  local p=$1 r=$2 code=$3; shift 3
  "$PY" -I -c 'import json, os, sys
sys.path.insert(0, sys.argv[1]); import chaine
recettes, r, suite, code, debs = sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6:]
name = r.split("/")[1]
line = {"recette": r, "suite": suite, "code": code, "zname": "zimbra-" + name,
        "pvers": {"alpha": "1.0", "beta": "2.0", "gamma": "3.0"}.get(name, "1.0")}
line.update(chaine.recipe_state(recettes, r, os.environ["MK"]))
line.update({"paquets": [{"deb": d} for d in debs]} if debs else {"fin_journal": ["échec"]})
print(json.dumps(line))' "$Z/outils/paquets" "${RECETTES:-$R}" "$r" "${SUITE:-jammy}" "$code" "$@" >> "$p/chaine.jsonl"
}
info() { # info <recettes> <info.jsonl>: what chaine.py --info-seulement writes, the recipes as they are now
  "$PY" -I -c 'import json, os, re, sys
sys.path.insert(0, sys.argv[1]); import chaine
rec, out = sys.argv[2], sys.argv[3]
defs = dict(re.findall(r"^(\w+) = (\S+)$", open(os.path.join(rec, "packages", "versions.def")).read(), re.M))
with open(out, "w") as f:
    for r in chaine.order(rec):
        name = r.split("/")[1]
        line = {"recette": r, "suite": "jammy", "code": 0, "zname": "zimbra-" + name,
                "pvers": defs.get(name.upper() + "_VERSION", "")}
        line.update(chaine.recipe_state(rec, r, os.environ["MK"]))
        f.write(json.dumps(line) + "\n")' "$Z/outils/paquets" "$1" "$2"
}
deb() { # deb <passe> <recette> <paquet> <version> [faux-deb options]: the .deb in sorties/<recette>/
  local p=$1 r=$2 name=$3 ver=$4; shift 4
  mkdir -p "$p/sorties/${r//\//_}"
  "$PY" -I "$F" "$p/sorties/${r//\//_}/${name}_${ver}_amd64.deb" "$name" "$ver" "$@"
}
P1=$T/passe; mkdir -p "$P1"
deb "$P1" thirdparty/alpha zimbra-alpha "1.0-$V"; deb "$P1" thirdparty/alpha zimbra-alpha-dbg "1.0-$V" symboles
ligne "$P1" thirdparty/alpha 0 "zimbra-alpha_1.0-${V}_amd64.deb" "zimbra-alpha-dbg_1.0-${V}_amd64.deb"
ligne "$P1" thirdparty/beta 2
deb "$P1" thirdparty/beta zimbra-beta "2.0-$V"
ligne "$P1" thirdparty/beta 0 "zimbra-beta_2.0-${V}_amd64.deb"
deb "$P1" thirdparty/gamma zimbra-gamma "3.0-$V" --depends "zimbra-alpha (>= 1.0)"
ligne "$P1" thirdparty/gamma 0 "zimbra-gamma_3.0-${V}_amd64.deb"
info "$R" "$T/info.jsonl"; I=(--info "$T/info.jsonl")
M=$T/modules; mkdir -p "$M"
"$PY" -I "$F" "$M/fluid-ng-essai_1.0-zcsng3_all.deb" fluid-ng-essai 1.0-zcsng3 --architecture all --depends "zimbra-gamma"
"$PY" -I "$F" "$M/fluid-ng-exclu_1.0-zcsng1_amd64.deb" fluid-ng-exclu 1.0-zcsng1
variante() { rm -rf "$T/v"; cp -R "$P1" "$T/v"; }

attendu "assembler.py: EXCLUDED empty, fluid-ng-2fa is no longer set aside by rule" 0 "^EXCLUDED \{\}$" -- \
  "$PY" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import assembler; print("EXCLUDED", assembler.EXCLUDED)' "$Z/outils/depot"
attendu "whole pass: 4 kept, -dbg and fluid-ng-exclu (--exclure) excluded" 0 "jammy: 4 package\(s\) ready .* 0 refused, 2 excluded, 0 unmet" -- \
  "$PY" -I "$A" "$T/jammy" jammy --chaine "$P1" --recettes "$R" "${I[@]}" --paquet "$M" --exiger-dependances --exclure fluid-ng-exclu
attendu "assemblage.json: the pass, 3 recipes, rebuilt beta taken" 0 "^3 thirdparty/alpha,thirdparty/beta,thirdparty/gamma zimbra-beta_2.0" -- \
  "$PY" -I -c 'import json, sys
r = json.load(open(sys.argv[1]))
c = [e for e in r["entrees"] if e["type"] == "chaine"][0]
assert r["revision_zcsng"] == int(sys.argv[2]) and len(c["build_order_sha256"]) == 64
print(c["nombre_de_recettes"], ",".join(sorted(c["par_recette"])), c["par_recette"]["thirdparty/beta"][0])' "$T/jammy/assemblage.json" "$N"
cp -R "$R" "$T/r2"; printf 'thirdparty/alpha\nthirdparty/beta\n RHEL6 only:\n  thirdparty/rhel\nthirdparty/gamma\nthirdparty/delta\n' > "$T/r2/packages/build-order"
gitc "$T/r2/packages" commit -q -am delta; info "$T/r2" "$T/r2.info"
attendu "recipe after the RHEL6 section, never built: refusal, nothing written" 1 "RECIPE +thirdparty/delta: never built" -- \
  "$PY" -I "$A" "$T/jamais" jammy --chaine "$P1" --recettes "$T/r2" --info "$T/r2.info"
[ ! -e "$T/jamais" ] && echo "ok    output absent after the refusal" || { echo "FAIL output present after the refusal"; echec=1; }
mkdir -p "$T/r3/packages"; printf 'thirdparty/alpha\n  thirdparty/beta\nthirdparty/gamma\n' > "$T/r3/packages/build-order"
attendu "build-order: indented line outside a section, refused by chaine.order" 1 "build-order refused by chaine.order: .*indented line outside a section" -- \
  "$PY" -I "$A" "$T/indente" jammy --chaine "$P1" --recettes "$T/r3" "${I[@]}"
[ ! -e "$T/indente" ] && echo "ok    output absent after the refusal" || { echo "FAIL output present after the refusal"; echec=1; }
sans() { # sans <recette> <sortie> <passe> <recettes>: assembler.py with NO_PACKAGE["jammy"] = {<recette>: …}
  "$PY" -I -c 'import sys
sys.path.insert(0, sys.argv[1]); import assembler
assembler.NO_PACKAGE["jammy"] = {sys.argv[2]: "test: builds nothing for jammy"}
sys.argv = ["assembler.py", sys.argv[3], "jammy", "--chaine", sys.argv[4], "--recettes", sys.argv[5], "--info", sys.argv[6]]
sys.exit(assembler.main())' "$Z/outils/depot" "$@" "$T/info.jsonl"
}
variante; rm "$T/v/sorties/thirdparty_gamma/"*.deb; ligne "$T/v" thirdparty/gamma 0
attendu "NO_PACKAGE: recipe listed, without a package: accepted" 0 "jammy: 2 package\(s\) ready" -- sans thirdparty/gamma "$T/sans" "$T/v" "$R"
attendu "NO_PACKAGE: kept in assemblage.json" 0 "^\[\] test: builds nothing for jammy" -- "$PY" -I -c 'import json, sys
c = [e for e in json.load(open(sys.argv[1]))["entrees"] if e["type"] == "chaine"][0]
print(c["par_recette"]["thirdparty/gamma"], c["sans_paquet"]["thirdparty/gamma"])' "$T/sans/assemblage.json"
attendu "NO_PACKAGE: recipe listed that has packages: refusal" 1 "thirdparty/gamma: listed with no package for jammy \(NO_PACKAGE\), but has 1" -- \
  sans thirdparty/gamma "$T/sans-faux" "$P1" "$R"
attendu "NO_PACKAGE: recipe listed outside build-order: refusal" 1 "thirdparty/omega: in NO_PACKAGE for jammy, missing from build-order" -- \
  sans thirdparty/omega "$T/sans-hors" "$P1" "$R"
variante; ligne "$T/v" thirdparty/gamma 2
attendu "last build failed: refusal" 1 "RECIPE +thirdparty/gamma: last build failed \(code 2\)" -- \
  "$PY" -I "$A" "$T/echec" jammy --chaine "$T/v" --recettes "$R" "${I[@]}" --tolerer-refus
variante; deb "$T/v" thirdparty/alpha zimbra-alpha-doc "1.0-$V"
attendu "sorties/ other than chaine.jsonl: refusal" 1 "thirdparty_alpha: 3 .deb on disk, 2 in chaine.jsonl" -- \
  "$PY" -I "$A" "$T/sorties" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
variante; deb "$T/v" thirdparty/zeta zimbra-zeta "1.0-$V"; ligne "$T/v" thirdparty/zeta 0 "zimbra-zeta_1.0-${V}_amd64.deb"
attendu "recipe outside build-order: refusal" 1 "thirdparty/zeta: in chaine.jsonl, missing from build-order" -- \
  "$PY" -I "$A" "$T/hors" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
variante; SUITE=noble ligne "$T/v" thirdparty/beta 0 "zimbra-beta_2.0-${V}_amd64.deb"
attendu "line of another series: refusal" 1 "built for noble, not for jammy" -- \
  "$PY" -I "$A" "$T/serie" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
# RETIRED: a pass built before a recipe left build-order keeps its line and its sorties/. thirdparty/httpd is of the
# real list (recipes 0058).
variante; deb "$T/v" thirdparty/httpd zimbra-httpd "2.4.62-$V"; ligne "$T/v" thirdparty/httpd 0 "zimbra-httpd_2.4.62-${V}_amd64.deb"
attendu "RETIRED: recipe removed from build-order, still in the pass: set aside, and said" 0 \
  "RETIRED +thirdparty/httpd: 1 package\(s\) of its last build left out \(recipes 0058" -- \
  "$PY" -I "$A" "$T/retiree" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
attendu "RETIRED: none of its packages in the assembly, noted in assemblage.json" 0 "^thirdparty/httpd 0 zimbra-httpd_2.4.62-" -- \
  "$PY" -I -c 'import json, os, sys
d = sys.argv[1]
kept = [f for _, _, fs in os.walk(d) for f in fs if f.endswith(".deb")]
assert kept and not [f for f in kept if "httpd" in f], kept
c = [e for e in json.load(open(os.path.join(d, "assemblage.json")))["entrees"] if e["type"] == "chaine"][0]
assert "thirdparty/httpd" not in c["par_recette"]
for r, w in c["retirees"].items():
    print(r, w["code"], " ".join(w["paquets_laisses"]), w["raison"])' "$T/retiree"
retire() { # retire <recette> <sortie>: assembler.py with RETIRED = {<recette>: …}
  "$PY" -I -c 'import sys
sys.path.insert(0, sys.argv[1]); import assembler
assembler.RETIRED = {sys.argv[2]: "test"}
sys.argv = ["assembler.py", sys.argv[3], "jammy", "--chaine", sys.argv[4], "--recettes", sys.argv[5], "--info", sys.argv[6]]
sys.exit(assembler.main())' "$Z/outils/depot" "$1" "$2" "$P1" "$R" "$T/info.jsonl"
}
attendu "RETIRED: recipe that build-order still names: refusal" 1 \
  "RECIPE +thirdparty/gamma: in RETIRED, but build-order still names it" -- retire thirdparty/gamma "$T/retiree-faux"
[ ! -e "$T/retiree-faux" ] && echo "ok    output absent after the refusal" || { echo "FAIL output present after the refusal"; echec=1; }
variante; rm "$T/v/sorties/thirdparty_gamma/"*.deb; deb "$T/v" thirdparty/gamma zimbra-gamma "3.0-1zimbra8.7b1.22.04+zcsng$((N + 1))"
ligne "$T/v" thirdparty/gamma 0 "zimbra-gamma_3.0-1zimbra8.7b1.22.04+zcsng$((N + 1))_amd64.deb"
attendu "chain package without the build's +zcsng$N: refused" 1 "REFUSED .*zimbra-gamma.*without the \+zcsng$N of this build" -- \
  "$PY" -I "$A" "$T/revision" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
mkdir -p "$T/m2"; "$PY" -I "$F" "$T/m2/fluid-ng-plus_1.0+zcsng1_all.deb" fluid-ng-plus 1.0+zcsng1 --architecture all
attendu "paquets/ package without -zcsng<m>: refused" 1 "REFUSED .*fluid-ng-plus.*without revision -zcsng<m>" -- \
  "$PY" -I "$A" "$T/module" jammy --paquet "$T/m2"
attendu "--chaine without --recettes: usage refusal" 2 "go together" -- "$PY" -I "$A" "$T/usage" jammy --chaine "$P1"
attendu "--chaine without --info: usage refusal" 2 "go together" -- "$PY" -I "$A" "$T/usage" jammy --chaine "$P1" --recettes "$R"

# --- Each kept line against the final tree (info.jsonl).
rf() { rm -rf "$T/rf" "$T/a"; cp -R "$R" "$T/rf"; }   # recipes that change after the pass, then their info
fin() { gitc "$T/rf/packages" commit -q -am "$1"; info "$T/rf" "$T/rf.info"; }
contre() { rm -rf "$T/a"; "$PY" -I "$A" "$T/a" jammy --chaine "${PASSE:-$P1}" --recettes "$T/rf" --info "$T/rf.info" "$@"; }
rf; printf '\n# changed after the pass\n' >> "$T/rf/packages/thirdparty/gamma/Makefile"; fin gamma
attendu "recipe changed after its build: refusal" 1 "thirdparty/gamma: recipe changed since its build" -- contre
rf; printf 'PKG_ROOT = ../..\nX = 2\n' > "$T/rf/packages/package.def"; fin package.def
attendu "package.def changed: refusal" 1 "thirdparty/alpha: packages/package.def changed since its build" -- contre
rf; printf 'ALPHA_VERSION = 1.0\nBETA_VERSION = 2.0\nGAMMA_VERSION = 3.0\nAUTRE = 9\n' > "$T/rf/packages/versions.def"; fin autre
attendu "versions.def changed, zname and pvers identical: accepted, reported" 0 "versions.def +thirdparty/gamma: changed since its build, zname and pvers identical" -- contre
rf; printf 'ALPHA_VERSION = 1.1\nBETA_VERSION = 2.0\nGAMMA_VERSION = 3.0\n' > "$T/rf/packages/versions.def"; fin alpha
attendu "pvers changed in the final tree: refusal" 1 "thirdparty/alpha: pvers '1.0' at build time, '1.1' in the final tree" -- contre
rf; info "$T/rf" "$T/rf.info"; printf '\n' >> "$T/rf/packages/thirdparty/beta/Makefile"; gitc "$T/rf/packages" commit -q -am beta
attendu "info.jsonl of another tree: refusal" 1 "describes tree .*run chaine.py --info-seulement again" -- contre
rf; info "$T/rf" "$T/rf.info"; printf '\n# not committed\n' >> "$T/rf/packages/thirdparty/gamma/Makefile"
variante; RECETTES=$T/rf ligne "$T/v" thirdparty/gamma 0 "zimbra-gamma_3.0-${V}_amd64.deb"
attendu "built from a recipe not committed: refusal" 1 "thirdparty/gamma: built from a modified recipe, not committed" -- \
  "$PY" -I "$A" "$T/sale" jammy --chaine "$T/v" --recettes "$R" "${I[@]}"
info "$T/rf" "$T/rf.info"
attendu "today's recipes not committed: refusal" 1 "thirdparty/gamma: modified, not committed, in today's recipes" -- contre
# Lines written before chaine.py recorded the tree: --sans-arbre <raison> and the old trees.
rm -rf "$T/v0"; cp -R "$P1" "$T/v0"; "$PY" -I -c 'import json, sys
lines = [json.loads(l) for l in open(sys.argv[1])]
with open(sys.argv[1], "w") as f:
    for l in lines:
        for k in ("arbre_recettes", "arbre", "propre", "partages", "hors_recettes"):
            l.pop(k, None)
        f.write(json.dumps(l) + "\n")' "$T/v0/chaine.jsonl"
rf; printf 'ALPHA_VERSION = 1.0\nBETA_VERSION = 2.0\nGAMMA_VERSION = 3.0\nAUTRE = 9\n' > "$T/rf/packages/versions.def"; fin autre
PASSE=$T/v0
attendu "lines without a tree, without --sans-arbre: refusal" 1 "thirdparty/alpha: line without tree .*--sans-arbre <reason>" -- contre
attendu "--sans-arbre without --arbre-ancien: refusal" 1 "needs at least one --arbre-ancien" -- contre --sans-arbre "first publication"
attendu "--arbre-ancien unknown: refusal" 1 "--arbre-ancien 0123456789abcdef0123456789abcdef01234567: not a tree" -- \
  contre --sans-arbre "first publication" --arbre-ancien 0123456789abcdef0123456789abcdef01234567
attendu "--sans-arbre and --arbre-ancien: accepted, listed" 0 "NO TREE +3 recipe\(s\) accepted without tree: first publication" -- \
  contre --sans-arbre "first publication" --arbre-ancien "$OLD_TREE"
attendu "assemblage.json: the reason, the recipes, the git diff --stat of the old tree" 0 "^first publication thirdparty/alpha,thirdparty/beta,thirdparty/gamma .*versions.def +\| 1 \+" -- \
  "$PY" -I -c 'import json, sys
c = [e for e in json.load(open(sys.argv[1]))["entrees"] if e["type"] == "chaine"][0]["arbres"]
sa = c["sans_arbre"]
print(sa["raison"], ",".join(sa["recettes"]), " ".join(sa["git_diff_stat"][sys.argv[2]].split()))' "$T/a/assemblage.json" "$OLD_TREE"
unset PASSE
attendu "--sans-arbre when every line has its tree: refusal" 1 "the option is not needed" -- \
  contre --sans-arbre "first publication" --arbre-ancien "$OLD_TREE"
attendu "--arbre-ancien without --sans-arbre: usage refusal" 2 "goes with --sans-arbre" -- contre --arbre-ancien "$OLD_TREE"

# --- Published with the throwaway subkey; a fake upstream mirror, signed by the "upstream" key.
attendu "jammy publication" 0 "4 package\(s\) added" -- \
  "$PY" -I "$D" publier "$T/depot" jammy "$T/jammy" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --primaire "$P"
amont() { # amont <dir> <gnupg home> <package=version>...: <dir>/1010/dists/jammy, and 87 without jammy
  local dir=$1 h=$2; shift 2
  local top=$dir/1010/dists/jammy; mkdir -p "$top/main/binary-amd64" "$top/main/source" "$dir/87/dists/focal"
  "$PY" -I -c 'import gzip, hashlib, sys
top = sys.argv[1]
text = "".join("Package: %s\nVersion: %s\nArchitecture: amd64\nFilename: pool/x.deb\nSize: 1\nSHA256: %s\n\n"
               % (pv.split("=")[0], pv.split("=")[1], "0" * 64) for pv in sys.argv[2:])
data, src = gzip.compress(text.encode(), 9, mtime=0), gzip.compress(b"", 9, mtime=0)
open(top + "/main/binary-amd64/Packages.gz", "wb").write(data)
open(top + "/main/source/Sources.gz", "wb").write(src)
open(top + "/Release", "w").write("Origin: Zimbra\nSuite: jammy\nComponents: main\nSHA256:\n %s %d main/binary-amd64/Packages.gz\n"
                                  " %s %d main/source/Sources.gz\n" % (hashlib.sha256(data).hexdigest(), len(data),
                                                                       hashlib.sha256(src).hexdigest(), len(src)))' "$top" "$@"
  gpg --homedir "$h" "${G[@]}" --clearsign --output "$top/InRelease" "$top/Release" 2>/dev/null
}
amont "$T/amont" "$AM" "zimbra-alpha=1.0-1zimbra8.7b1.22.04" "zimbra-beta=2.0-1zimbra8.7b1.22.04" "zimbra-autre=5.0"
CTL=("$PY" -I "$C" "$T/depot" --cle-publique "$K/pub.asc" --cle-amont "$K/amont.asc")
attendu "controler: everything passes" 0 "6 check\(s\), 0 failed : the repository can be served" -- "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont"
attendu "controler: C5 reads upstream (1010, 87 without jammy)" 0 "3 upstream packages read \(1010\), 2 of ours carry an upstream name" -- \
  "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont"
attendu "controler: C6 says fluid-ng-exclu offered and set aside (--exclure)" 0 "offered and set aside at assembly : jammy fluid-ng-exclu 1\.0-zcsng1" -- \
  "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont"
AMF=$(gpg --homedir "$AM" --with-colons --list-keys 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
attendu "apt.py --index-seuls: the signed indexes of upstream, no pool file" 0 "pass .*: 0 new files" -- \
  "$PY" -I "$Z/outils/miroir/apt.py" "$T/amont-copie" --base "file://$T/amont/" --depots 1010 --suites jammy --index-seuls \
  --cle "$K/amont.asc" --empreinte "$AMF"
[ -f "$T/amont-copie/1010/dists/jammy/InRelease" ] && [ ! -e "$T/amont-copie/1010/pool" ] \
  && echo "ok    copy: InRelease and indexes, no pool" || { echo "FAIL copy of upstream"; echec=1; }
attendu "controler on the copy of apt.py --index-seuls: everything passes" 0 "6 check\(s\), 0 failed" -- \
  "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont-copie"
attendu "apt.py --index-seuls, upstream signed by another key: refusal" 1 "FAIL InRelease" -- \
  "$PY" -I "$Z/outils/miroir/apt.py" "$T/amont-copie-autre" --base "file://$T/amont/" --depots 1010 --suites jammy --index-seuls \
  --cle "$K/pub.asc" --empreinte "$P"
attendu "C2: Valid-Until expected, absent" 1 "jammy : no Valid-Until, 7 days expected" -- \
  "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont" --valide-jours 7
"$PY" -I "$D" publier "$T/depot-vu" jammy "$T/jammy" --gnupghome "$SIG" --cle "$SUB" --cle-publique "$K/pub.asc" --primaire "$P" --valide-jours 7 > /dev/null
attendu "C2: Valid-Until of 7 days, expected" 0 "OK +C2 +Valid-Until by the rule \(7 days\)" -- \
  "$PY" -I "$C" "$T/depot-vu" --cle-publique "$K/pub.asc" --cle-amont "$K/amont.asc" --assemblage "$T/jammy" --amont "$T/amont" --valide-jours 7
attendu "C2: Valid-Until present, the rule wants none" 1 "jammy : Valid-Until .*, while the rule is to set none" -- \
  "$PY" -I "$C" "$T/depot-vu" --cle-publique "$K/pub.asc" --cle-amont "$K/amont.asc" --assemblage "$T/jammy" --amont "$T/amont"
amont "$T/amont-meme" "$AM" "zimbra-alpha=1.0-$V"
attendu "C5: upstream name and version published" 1 "zimbra-alpha 1\.0-${V//[.+]/.}, name and version of upstream \(1010\)" -- \
  "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont-meme"
mkdir -p "$T/amont-vide/1010/dists/focal"
attendu "C5: no upstream index for the suite" 1 "no upstream index read" -- "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont-vide"
amont "$T/amont-autre" "$AU" "zimbra-autre=5.0"
attendu "C5: upstream signed by another key" 1 "signature refused" -- "${CTL[@]}" --assemblage "$T/jammy" --amont "$T/amont-autre"
"$PY" -I "$A" "$T/moins" jammy --chaine "$P1" --recettes "$R" "${I[@]}" > /dev/null
attendu "C3: index other than the assembly" 1 "fluid-ng-essai 1.0-zcsng3 all published, absent from the assembly" -- \
  "${CTL[@]}" --assemblage "$T/moins" --amont "$T/amont"
"$PY" -I "$A" "$T/sans-chaine" jammy --pool "$P1/sorties" --paquet "$M" > /dev/null
attendu "C3: assembly without --chaine" 1 "assembly without --chaine, not a whole publication" -- \
  "${CTL[@]}" --assemblage "$T/sans-chaine" --amont "$T/amont"
mkdir -p "$T/autre-rev"; "$PY" -I -c 'import json, sys
r = json.load(open(sys.argv[1])); r["revision_zcsng"] += 1; json.dump(r, open(sys.argv[2], "w"))' \
  "$T/jammy/assemblage.json" "$T/autre-rev/assemblage.json"
attendu "C4: assembled with another revision" 1 "jammy : assembled with \+zcsng$((N + 1)), sources/revision-zcsng says $N" -- \
  "${CTL[@]}" --assemblage "$T/autre-rev" --amont "$T/amont"
cp -RP "$T/depot" "$T/depot-exclu"; mkdir -p "$T/depot-exclu/pool/jammy/f/fluid-ng-exclu"
cp "$M/fluid-ng-exclu_1.0-zcsng1_amd64.deb" "$T/depot-exclu/pool/jammy/f/fluid-ng-exclu/"
attendu "C6: fluid-ng-exclu, set aside by --exclure, put in the pool" 1 "pool/jammy/f/fluid-ng-exclu/fluid-ng-exclu_1.0-zcsng1_amd64.deb in the pool" -- \
  "$PY" -I "$C" "$T/depot-exclu" --cle-publique "$K/pub.asc" --cle-amont "$K/amont.asc" --assemblage "$T/jammy" --amont "$T/amont"
cp -RP "$T/depot" "$T/depot-altere"; alter "$(ls "$T/depot-altere/pool/jammy/z/zimbra-beta/"*.deb)" 100
attendu "C1: one byte changed in the pool" 1 "FAIL +C1 " -- \
  "$PY" -I "$C" "$T/depot-altere" --cle-publique "$K/pub.asc" --cle-amont "$K/amont.asc" --assemblage "$T/jammy" --amont "$T/amont"
[ "$echec" = 0 ] && echo "RESULT: pass ($T, $("$PY" --version))" || echo "RESULT: fail ($T)"
exit "$echec"
