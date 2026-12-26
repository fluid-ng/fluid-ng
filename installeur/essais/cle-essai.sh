#!/bin/bash
# Tests of APT_KEY, the test key of fluid-ng-installer (tests only): the answer's checks, then the key put wherever
# one is written: in the extracted archive for install.sh (extract_archive, at installation and upgrade), for
# zcsngConfigureApt (apt_repository), on the office machine (office_apt). Then the upgrade of the trap: the new
# archive's install.sh would put back the key it carries; with APT_KEY, it finds the test key. Then, without APT_KEY,
# check names the key the archive delivers by its fingerprints, with an ALERT when it is not ours, or when it has a
# subkey more or less than the installer's. Last, check's apt lines that still name Zimbra or zcsplus. The installer's
# functions are read from the script itself (all before its dispatch); zcsngConfigureApt, apt-get and apt-cache are
# fakes that record what they are given. The real apt, with the real zcsngConfigureApt, is outils/depot/essais/apt.sh.
# In a throwaway container, as root (APT_KEY must be root's):
#   bash installeur/essais/cle-essai.sh
# Needs bash, python3, coreutils, tar. One line per check, « ok … » or « ÉCHEC … », then « cle-essai : N ok, M ÉCHEC »;
# code 0 only without ÉCHEC.
set -u
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}   # INST=<an older fluid-ng-installer>: the red run
PROD=$R/outils/depot/zcs-ng-apt.asc; ESSAI=$R/outils/depot/essais/fluid-ng-apt-essai.asc
OURS=32FDEA8E693E0A523394D8607E786603F8B66473
SUB_PROD=DB994BDDFB9B10D7E85E5864124735B446ABC52D; SUB_ESSAI=4BEBF761F9869708A4ADBD3913F5FC8F0FA49B92
[ "$(id -u)" = 0 ] || { echo "ÉCHEC must be run as root, in a throwaway container (APT_KEY must belong to root)"; exit 1; }
# The noble image of the pass has no python3, on purpose (meme-source): the keys are read with it, jammy plays this.
command -v python3 > /dev/null || { echo "SKIP python3 absent from this image: played on the other series"; exit 0; }
for c in tar stat; do command -v "$c" > /dev/null || { echo "ÉCHEC $c absent"; exit 1; }; done
T=$(mktemp -d); chmod 755 "$T"
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      /' "$T/out" | tail -n 4; fi; }
run() { # run <snippet>: the installer's functions loaded, state and log here; output in $T/out, code in RC
  ( . "$T/fonctions.sh"; STATE=$T/etat; LOG=$T/journal; ZIMBRA=$T/zimbra
    OFFICE_APT_KEY=$T/office/fluid-ng-apt.asc OFFICE_APT_SOURCE=$T/office/fluid-ng.sources OFFICE_APT_PIN=$T/office/fluid-ng
    OFFICE_APT_OLD="$T/office/zcs-ng.sources $T/office/zcs-ng $T/office/zcs-ng-apt.asc"
    set +e; eval "$1" ) > "$T/out" 2>&1
  RC=$?
}
has() { grep -qF -- "$1" "$T/out"; }
mail_conf() { # mail_conf <file> [KEY=value]...: a mail server's answers
  local f=$1; shift
  { printf 'HOSTNAME=mail.essai.test\nDOMAIN=essai.test\nIP=10.9.9.10\nFIREWALL=oui\nAPT_REPOSITORY=zcs-ng\nAPT_URI=http://127.0.0.1:8099\n'
    printf '%s\n' "$@"; } > "$f"
}

# The keys: ours as the archives carry it, the test key, and others made here.
K=$T/cles; mkdir -p "$K"
install -m 644 "$PROD" "$K/prod.asc"; install -m 644 "$ESSAI" "$K/essai.asc"
python3 -I - "$K" "$ESSAI" "$PROD" <<'EOF'
import base64, os, sys
k, essai, prod = sys.argv[1], sys.argv[2], sys.argv[3]
def armor(data):
    b = base64.b64encode(data).decode()
    return ("-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n" + "\n".join(b[i:i + 64] for i in range(0, len(b), 64))
            + "\n-----END PGP PUBLIC KEY BLOCK-----\n")
def dearmor(path):
    lines = open(path).read().splitlines()
    body = lines[lines.index("") + 1:lines.index("-----END PGP PUBLIC KEY BLOCK-----")]
    return base64.b64decode("".join(l for l in body if not l.startswith("=")))
# A primary key packet of another key (v4, ed25519): what a key generated elsewhere starts with.
body = b"\x04" + bytes.fromhex("6a8c0e00") + b"\x16\x09+\x06\x01\x04\x01\xdaG\x0f\x01" + b"\x01\x07\x40" + os.urandom(32)
other = bytes([0xC6, len(body)]) + body
open(os.path.join(k, "autre.asc"), "w").write(armor(other))
open(os.path.join(k, "deux.asc"), "w").write(armor(dearmor(essai) + other))
open(os.path.join(k, "binaire.gpg"), "wb").write(dearmor(essai))
# Our key without its subkey: the packets before the first public subkey (tag 14).
def packets(data):
    i, out = 0, []
    while i < len(data):
        c = data[i]
        if c & 0x40:
            tag, first = c & 0x3F, data[i + 1]
            if first < 192:
                n, h = first, 2
            elif first < 224:
                n, h = ((first - 192) << 8) + data[i + 2] + 192, 3
            else:
                n, h = int.from_bytes(data[i + 2:i + 6], "big"), 6
        else:
            tag, width = (c >> 2) & 0x0F, (1, 2, 4)[c & 3]
            n, h = int.from_bytes(data[i + 1:i + 1 + width], "big"), 1 + width
        out.append((tag, data[i:i + h + n]))
        i += h + n
    return out
ours = packets(dearmor(prod))
cut = [tag for tag, _ in ours].index(14)
open(os.path.join(k, "primaire-seule.asc"), "w").write(armor(b"".join(p for _, p in ours[:cut])))
EOF
cat "$K/essai.asc" "$K/autre.asc" > "$K/deux-blocs.asc"
chmod 644 "$K"/*
ln -s "$K/essai.asc" "$K/lien.asc"
install -m 644 "$ESSAI" "$K/pas-root.asc"; chown 65534:65534 "$K/pas-root.asc"
install -m 666 "$ESSAI" "$K/ouverte.asc"

# 1. The answer: refused unless root's, not a link, one ASCII block, one primary key, ours; and with our repository only.
refuse() { # refuse <label> <expected text> [KEY=value]...: check refused, with the text
  local label=$1 want=$2; shift 2
  mail_conf "$T/r.conf" "$@"; run 'load_answers "$T/r.conf"'
  check "$label : refus" eval '[ "$RC" = 1 ] && has "$want"'
}
refuse "une clé d'une autre clé principale" "has the primary key(s) '" "APT_KEY=$K/autre.asc"
refuse "deux clés principales dans un bloc" "'$OURS " "APT_KEY=$K/deux.asc"
refuse "deux blocs dans le fichier" "a single '-----BEGIN" "APT_KEY=$K/deux-blocs.asc"
refuse "un lien symbolique" "is a symbolic link, refused" "APT_KEY=$K/lien.asc"
refuse "un fichier qui n'est pas à root" "is not owned by root" "APT_KEY=$K/pas-root.asc"
refuse "un fichier modifiable par d'autres" "is writable by others than root" "APT_KEY=$K/ouverte.asc"
refuse "une clé binaire, pas en armure" "ASCII-armored" "APT_KEY=$K/binaire.gpg"
refuse "un chemin relatif" "an absolute path" "APT_KEY=cles/essai.asc"
refuse "un fichier absent" "is not a file" "APT_KEY=$K/absente.asc"
mail_conf "$T/r.conf" "APT_KEY=$K/essai.asc"; sed -i 's/^APT_REPOSITORY=zcs-ng$/APT_REPOSITORY=non/' "$T/r.conf"
run 'load_answers "$T/r.conf"'; check "APT_REPOSITORY=non : refus" eval '[ "$RC" = 1 ] && has "with APT_REPOSITORY=fluid-ng only"'
mail_conf "$T/r.conf" "APT_KEY=$K/essai.asc"; sed -i 's/^APT_REPOSITORY=zcs-ng$/APT_REPOSITORY=miroir-zimbra/' "$T/r.conf"
run 'load_answers "$T/r.conf"'; check "APT_REPOSITORY=miroir-zimbra : refus" eval '[ "$RC" = 1 ] && has "(the key of our repository), not"'
mail_conf "$T/m.conf" "APT_KEY=$K/essai.asc"
run 'load_answers "$T/m.conf"; echo "SOUS-CLES=$APT_KEY_SUBKEYS"; apt_key_say'
check "la clé d'essai : acceptée, ses deux sous-clés lues" eval '[ "$RC" = 0 ] && has "SOUS-CLES=$SUB_PROD $SUB_ESSAI"'
check "la ligne du compte rendu : clé d'essai, essais seulement, jamais en production" \
  has "apt repository: test key APT_KEY=$K/essai.asc (primary $OURS; subkeys $SUB_PROD $SUB_ESSAI) instead of the delivered key: tests only, never in production"
mail_conf "$T/p.conf" "APT_KEY=$K/prod.asc"
run 'load_answers "$T/p.conf"; echo "SOUS-CLES=$APT_KEY_SUBKEYS"'
check "notre clé telle que livrée, en APT_KEY : acceptée" eval '[ "$RC" = 0 ] && has "SOUS-CLES=$SUB_PROD"'
mail_conf "$T/s.conf"
run 'load_answers "$T/s.conf"; echo "APT_KEY=«$APT_KEY»"; apt_key_say'
check "sans APT_KEY : rien n'est dit" eval '[ "$RC" = 0 ] && has "APT_KEY=«»" && ! has "test key"'
printf 'ROLE=office\nOFFICE_URL=https://office.essai.test/\nOFFICE_CLIENTS=10.9.9.10\nFIREWALL=oui\nAPT_KEY=%s\n' "$K/essai.asc" > "$T/o.conf"
run 'load_answers "$T/o.conf"; echo "SOUS-CLES=$APT_KEY_SUBKEYS"'
check "ROLE=office : APT_KEY admise, contrôlée de même" eval '[ "$RC" = 0 ] && has "SOUS-CLES=$SUB_PROD $SUB_ESSAI"'
printf 'ROLE=office\nOFFICE_URL=https://office.essai.test/\nOFFICE_CLIENTS=10.9.9.10\nFIREWALL=oui\nAPT_KEY=%s\n' "$K/autre.asc" > "$T/o2.conf"
run 'load_answers "$T/o2.conf"'; check "ROLE=office : une autre clé principale, refus" eval '[ "$RC" = 1 ] && has "has the primary key(s)"'

# 2. Where the key is written. A fake zcsngConfigureApt: it copies the key it would write, $MYDIR/util/zcs-ng-apt.asc,
#    and the one under the new name when there is one, and says which MYDIR it had. An archive whose util/
#    carries our key as delivered, and its own utilfunc.sh.
fake_util() { # fake_util <util dir>
  mkdir -p "$1"; install -m 644 "$PROD" "$1/zcs-ng-apt.asc"
  cat > "$1/utilfunc.sh" <<EOF
zcsngConfigureApt() { cp "\$MYDIR/util/zcs-ng-apt.asc" "$T/posee.asc"; cp "\$MYDIR/util/fluid-ng-apt.asc" "$T/posee-neuf.asc" 2>/dev/null; echo "\$MYDIR" > "$T/mydir"; echo "zcs-ng apt: /etc/apt/keyrings/zcs-ng-apt.asc written"; }
EOF
}
mkdir -p "$T/src/zcs-10.1.21_GA_95.UBUNTU24_64.20261109140000"; A=$T/src/zcs-10.1.21_GA_95.UBUNTU24_64.20261109140000
fake_util "$A/util"; printf '#!/bin/bash\n. "$(dirname "$0")/util/utilfunc.sh"; MYDIR=$(cd "$(dirname "$0")" && pwd) zcsngConfigureApt\n' > "$A/install.sh"
chmod 755 "$A/install.sh"; tar -C "$T/src" -czf "$T/archive.tgz" "$(basename "$A")"; ASHA=$(sha256sum "$T/archive.tgz" | cut -d' ' -f1)
fake_util "$T/zimbra/libexec/installer/util"

run 'load_answers "$T/m.conf"; ARCHIVE=$T/archive.tgz; extract_archive installation; cmp "$ARCHIVE_DIR/util/zcs-ng-apt.asc" "$APT_KEY" && echo SUBSTITUEE; rm -rf "$WORK"'
check "extract_archive : util/zcs-ng-apt.asc de l'archive extraite remplacé par APT_KEY, dit" \
  eval '[ "$RC" = 0 ] && has SUBSTITUEE && has "installation: util/zcs-ng-apt.asc of the extracted archive replaced by APT_KEY, for install.sh"'
check "extract_archive : l'archive elle-même n'est pas touchée" eval '[ "$(sha256sum "$T/archive.tgz" | cut -d" " -f1)" = "$ASHA" ]'
run 'load_answers "$T/s.conf"; ARCHIVE=$T/archive.tgz; extract_archive installation; cmp "$ARCHIVE_DIR/util/zcs-ng-apt.asc" "$PROD" && echo LIVREE; rm -rf "$WORK"'
check "extract_archive sans APT_KEY : la clé de l'archive, telle quelle" eval '[ "$RC" = 0 ] && has LIVREE'
mkdir -p "$T/src2/zcs-sans"; printf '#!/bin/bash\n' > "$T/src2/zcs-sans/install.sh"; chmod 755 "$T/src2/zcs-sans/install.sh"
tar -C "$T/src2" -czf "$T/sans.tgz" zcs-sans
run 'load_answers "$T/m.conf"; ARCHIVE=$T/sans.tgz; extract_archive installation'
check "extract_archive : une archive sans util/zcs-ng-apt.asc, avec APT_KEY : refus" eval '[ "$RC" = 1 ] && has "nothing to replace"'
# An archive of the GA 152 on: our key under both names in util/, both replaced.
mkdir -p "$T/src3"; cp -a "$A" "$T/src3/"; install -m 644 "$PROD" "$T/src3/$(basename "$A")/util/fluid-ng-apt.asc"
tar -C "$T/src3" -czf "$T/archive-152.tgz" "$(basename "$A")"
run 'load_answers "$T/m.conf"; ARCHIVE=$T/archive-152.tgz; extract_archive installation
  cmp "$ARCHIVE_DIR/util/fluid-ng-apt.asc" "$APT_KEY" && cmp "$ARCHIVE_DIR/util/zcs-ng-apt.asc" "$APT_KEY" && echo SUBSTITUEES; rm -rf "$WORK"'
check "extract_archive : les deux noms de la clé dans util/, les deux remplacés par APT_KEY, dit" \
  eval '[ "$RC" = 0 ] && has SUBSTITUEES && has "installation: util/fluid-ng-apt.asc and util/zcs-ng-apt.asc of the extracted archive replaced by APT_KEY, for install.sh"'

# The archive as a folder (GA 150a, no ARCHIVE): MANIFEST.sha256 checks every file of the folder, the key included. APT_KEY must not
# touch the folder; install.sh runs from a copy of the tree made of links, with the key files replaced (the final rehearsal of GA 154 hit the refusal).
F=$T/dossier/fluid-ng-ga154-ubuntu22-amd64; mkdir -p "$F/packages"
fake_util "$F/util"; install -m 644 "$PROD" "$F/util/fluid-ng-apt.asc"
printf '#!/bin/bash\n. "$(dirname "$0")/util/utilfunc.sh"; MYDIR=$(cd "$(dirname "$0")" && pwd) zcsngConfigureApt\n' > "$F/install.sh"; chmod 755 "$F/install.sh"
printf 'un paquet\n' > "$F/packages/zimbra-essai_1.0_amd64.deb"; printf '2447\n' > "$F/.BUILD_NUM"
(cd "$F" && find . -type f ! -name MANIFEST.sha256 | sed 's|^\./||' | LC_ALL=C sort | xargs sha256sum > MANIFEST.sha256)
FSHA=$(cd "$F" && sha256sum util/fluid-ng-apt.asc util/zcs-ng-apt.asc | sha256sum | cut -d' ' -f1)
rm -f "$T/posee.asc" "$T/posee-neuf.asc" "$T/mydir"
run 'load_answers "$T/m.conf"; INSTALLER_DIR=$F; ZDIR=$F; FOLDER_MODE=1; extract_archive installation
  [ "$ARCHIVE_DIR" != "$INSTALLER_DIR" ] && echo AUTRE_DOSSIER
  cmp "$ARCHIVE_DIR/util/fluid-ng-apt.asc" "$APT_KEY" && cmp "$ARCHIVE_DIR/util/zcs-ng-apt.asc" "$APT_KEY" && echo CLES_SUBSTITUEES
  [ -e "$ARCHIVE_DIR/packages/zimbra-essai_1.0_amd64.deb" ] && [ -x "$ARCHIVE_DIR/install.sh" ] && [ -e "$ARCHIVE_DIR/.BUILD_NUM" ] && echo LIENS_OK
  "$ARCHIVE_DIR/install.sh"; cmp "$T/posee.asc" "$APT_KEY" && cmp "$T/posee-neuf.asc" "$APT_KEY" && echo INSTALLSH_VOIT_LA_CLE_DESSAI
  rm -rf "$WORK"; [ -e "$F/packages/zimbra-essai_1.0_amd64.deb" ] && echo DOSSIER_INTACT'
check "dossier + APT_KEY : accepté, install.sh part d'une copie de liens où les deux fichiers de clé sont ceux d'APT_KEY" \
  eval '[ "$RC" = 0 ] && has AUTRE_DOSSIER && has CLES_SUBSTITUEES && has LIENS_OK && has INSTALLSH_VOIT_LA_CLE_DESSAI'
check "dossier + APT_KEY : dit (le dossier, MANIFEST.sha256, APT_KEY, essais seulement) ; le dossier est resté intact après le retrait de WORK" \
  eval 'has "the archive is the folder $F, checked by MANIFEST.sha256; install.sh runs from links to it, with util/fluid-ng-apt.asc and util/zcs-ng-apt.asc replaced by APT_KEY" && has "tests only, never in production" && has DOSSIER_INTACT'
check "dossier + APT_KEY : la vérification du dossier par MANIFEST.sha256 passe toujours, aucun fichier du dossier n'a bougé" \
  eval '(cd "$F" && sha256sum --check --quiet MANIFEST.sha256) && [ "$(cd "$F" && sha256sum util/fluid-ng-apt.asc util/zcs-ng-apt.asc | sha256sum | cut -d" " -f1)" = "$FSHA" ]'
run 'load_answers "$T/s.conf"; INSTALLER_DIR=$F; ZDIR=$F; FOLDER_MODE=1; extract_archive installation; [ "$ARCHIVE_DIR" = "$INSTALLER_DIR" ] && echo LE_DOSSIER_MEME'
check "dossier sans APT_KEY : le dossier est l'archive, tel quel" eval '[ "$RC" = 0 ] && has LE_DOSSIER_MEME && has "the archive is the folder $F"'
F2=$T/dossier2/fluid-ng-ga154-ubuntu22-amd64; mkdir -p "$F2/packages" "$F2/util"; printf '#!/bin/bash\n' > "$F2/install.sh"; chmod 755 "$F2/install.sh"
run 'load_answers "$T/m.conf"; INSTALLER_DIR=$F2; ZDIR=$F2; FOLDER_MODE=1; extract_archive installation'
check "dossier sans fichier de clé dans util/, avec APT_KEY : refus, rien à remplacer" eval '[ "$RC" = 1 ] && has "nothing to replace"'

rm -f "$T/posee.asc" "$T/posee-neuf.asc" "$T/mydir"
run 'load_answers "$T/m.conf"; apt_repository'
check "apt_repository : zcsngConfigureApt pose APT_KEY, d'un répertoire à part, retiré ensuite" \
  eval '[ "$RC" = 0 ] && cmp -s "$T/posee.asc" "$K/essai.asc" && [ "$(cat "$T/mydir")" != "$T/zimbra/libexec/installer" ] && [ ! -e "$(cat "$T/mydir")" ]'
check "apt_repository : APT_KEY sous les deux noms, util/fluid-ng-apt.asc compris (la fonction de la GA 152 le lit)" \
  eval 'cmp -s "$T/posee-neuf.asc" "$K/essai.asc"'
rm -f "$T/posee.asc" "$T/mydir"
run 'load_answers "$T/s.conf"; apt_repository'
check "apt_repository sans APT_KEY : la clé de zimbra-core, de son répertoire" \
  eval '[ "$RC" = 0 ] && cmp -s "$T/posee.asc" "$PROD" && [ "$(cat "$T/mydir")" = "$T/zimbra/libexec/installer" ]'

# 3. The upgrade of the trap: prepare-upgrade (the new archive extracted, then its zcsngConfigureApt), upgrade (the
#    archive extracted again, then its install.sh). Without APT_KEY, the new archive's key comes back at each step.
upgrade_sequence() { # upgrade_sequence <conf>: « préparation : <sha of the key written> », « mise à jour : … »
  CONF=$1 run 'load_answers "$CONF"; ARCHIVE=$T/archive.tgz
    extract_archive préparation; apt_repository "$ARCHIVE_DIR"; echo "préparation : $(sha256sum < "$T/posee.asc" | cut -d" " -f1)"; rm -rf "$WORK"
    extract_archive "upgrade"; "$ARCHIVE_DIR/install.sh"; echo "mise à jour : $(sha256sum < "$T/posee.asc" | cut -d" " -f1)"; rm -rf "$WORK"'
}
HE=$(sha256sum < "$K/essai.asc" | cut -d' ' -f1); HP=$(sha256sum < "$PROD" | cut -d' ' -f1)
upgrade_sequence "$T/m.conf"
check "montée avec APT_KEY : la clé d'essai posée à la préparation, puis par install.sh de la nouvelle archive" \
  eval '[ "$RC" = 0 ] && has "préparation : $HE" && has "mise à jour : $HE"'
upgrade_sequence "$T/s.conf"
check "montée sans APT_KEY : la clé de la nouvelle archive revient (le piège)" eval '[ "$RC" = 0 ] && has "préparation : $HP" && has "mise à jour : $HP"'

# 4. The office machine: the key office_apt writes. Fake apt-get and apt-cache: the source is in use.
mkdir -p "$T/bin"; printf '#!/bin/sh\nexit 0\n' > "$T/bin/apt-get"
printf '#!/bin/sh\necho " 500 http://127.0.0.1:8099 %s/main amd64 Packages"\n' "$(. /etc/os-release && echo "$VERSION_CODENAME")" > "$T/bin/apt-cache"
chmod 755 "$T/bin"/*
printf 'ROLE=office\nOFFICE_URL=https://office.essai.test/\nOFFICE_CLIENTS=10.9.9.10\nFIREWALL=oui\nAPT_URI=http://127.0.0.1:8099\nAPT_KEY=%s\n' "$K/essai.asc" > "$T/o3.conf"
run 'PATH=$T/bin:$PATH; load_answers "$T/o3.conf"; office_apt'
check "office_apt avec APT_KEY : la clé d'essai écrite, dit" eval '[ "$RC" = 0 ] && cmp -s "$T/office/fluid-ng-apt.asc" "$K/essai.asc" && has "test key APT_KEY="'
rm -rf "$T/office"; sed -i '/^APT_KEY=/d' "$T/o3.conf"
# The source, the pin and the key of before in place, as an office machine set up before has them: gone in
# the same run, each said.
mkdir -p "$T/office"; for f in zcs-ng.sources zcs-ng zcs-ng-apt.asc; do echo avant > "$T/office/$f"; done
run 'PATH=$T/bin:$PATH; load_answers "$T/o3.conf"; office_apt'
check "office_apt sans APT_KEY : la clé embarquée, celle de outils/depot/zcs-ng-apt.asc" eval '[ "$RC" = 0 ] && cmp -s "$T/office/fluid-ng-apt.asc" "$PROD"'
check "office_apt : la source, le pin et la clé d'avant retirés, dits" eval '[ ! -e "$T/office/zcs-ng.sources" ] && [ ! -e "$T/office/zcs-ng" ] \
  && [ ! -e "$T/office/zcs-ng-apt.asc" ] && has "apt repository: $T/office/zcs-ng.sources removed" && has "apt repository: $T/office/zcs-ng-apt.asc removed"'

# 5. check, without APT_KEY: the key the archive delivers, named by its fingerprints (delivered_key_say), for the
#    administrator to compare with the published ones, and compared whole with the installer's (office_apt_key).
#    Archives whose util/zcs-ng-apt.asc is the test key, ours without its subkey, or Zimbra's. No case says
#    « tests only », apt_key_say's words for APT_KEY.
key_archive() { # key_archive <name> <key file>: $T/<name>.tgz, whose util/zcs-ng-apt.asc is that key
  local d=$T/src-$1/zcs-$1
  mkdir -p "$d/util"; install -m 644 "$2" "$d/util/zcs-ng-apt.asc"; tar -C "$T/src-$1" -czf "$T/$1.tgz" "zcs-$1"
}
key_archive essai "$K/essai.asc"; key_archive zimbra "$R/outils/miroir/zimbra-apt.asc"; key_archive moins "$K/primaire-seule.asc"
ES='! has "tests only"'
run 'load_answers "$T/s.conf"; ARCHIVE=$T/archive.tgz; delivered_key_say'
check "check sans APT_KEY : la clé livrée nommée, la nôtre, sans alerte" \
  eval '[ "$RC" = 0 ] && has "apt repository: key delivered by the archive (util/zcs-ng-apt.asc): primary $OURS; subkeys $SUB_PROD" && ! has ALERT && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=$T/essai.tgz; delivered_key_say'
check "check sans APT_KEY, une archive qui porte aussi la sous-clé d'essai : ALERT qui la nomme" \
  eval '[ "$RC" = 0 ] && has "primary $OURS; subkeys $SUB_PROD $SUB_ESSAI" && has "ALERT apt repository: subkey(s) delivered in addition to this installer'"'"'s: $SUB_ESSAI; apt would trust" && ! has "missing from" && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=$T/moins.tgz; delivered_key_say'
check "check sans APT_KEY, notre clé principale sans sa sous-clé : ALERT qui la nomme" \
  eval '[ "$RC" = 0 ] && has "primary $OURS; subkeys none" && has "ALERT apt repository: this installer'"'"'s subkey(s) missing from the delivered key: $SUB_PROD; apt would refuse" && ! has "in addition to" && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=$T/archive.tgz; office_apt_key() { echo illisible; }; delivered_key_say'
check "check sans APT_KEY, la clé de l'installeur illisible : ALERT, rien de comparé" \
  eval '[ "$RC" = 0 ] && has "ALERT apt repository: this installer'"'"'s key (office_apt_key) is unreadable" && ! has "subkey(s)" && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=$T/zimbra.tgz; delivered_key_say'
check "check sans APT_KEY, la clé de Zimbra dans l'archive : ALERT sur la principale, sous-clés non comparées" \
  eval '[ "$RC" = 0 ] && has "ALERT apt repository: the delivered primary key is not ours, $OURS" && ! has "subkey(s)" && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=$T/sans.tgz; delivered_key_say'
check "check sans APT_KEY, une archive sans util/fluid-ng-apt.asc ni util/zcs-ng-apt.asc : ALERT" \
  eval '[ "$RC" = 0 ] && has "ALERT apt repository: $T/sans.tgz has no readable util/fluid-ng-apt.asc nor util/zcs-ng-apt.asc" && '"$ES"
# An archive of the GA 152 on, our key under its new name alone: read, and named.
d=$T/src-neuf/zcs-neuf; mkdir -p "$d/util"; install -m 644 "$PROD" "$d/util/fluid-ng-apt.asc"; tar -C "$T/src-neuf" -czf "$T/neuf.tgz" zcs-neuf
run 'load_answers "$T/s.conf"; ARCHIVE=$T/neuf.tgz; delivered_key_say'
check "check sans APT_KEY, util/fluid-ng-apt.asc seule : lue, nommée, sans alerte" \
  eval '[ "$RC" = 0 ] && has "apt repository: key delivered by the archive (util/fluid-ng-apt.asc): primary $OURS; subkeys $SUB_PROD" && ! has ALERT && '"$ES"
run 'load_answers "$T/s.conf"; ARCHIVE=; delivered_key_say'
check "check sans APT_KEY ni archive, serveur neuf : rien" eval '[ "$RC" = 0 ] && ! has "delivered" && ! has ALERT && '"$ES"
mkdir -p "$T/installe/bin" "$T/installe/conf"; printf '#!/bin/sh\n' > "$T/installe/bin/zmcontrol"
chmod 755 "$T/installe/bin/zmcontrol"; : > "$T/installe/conf/localconfig.xml"
run 'load_answers "$T/s.conf"; ARCHIVE=; ZIMBRA=$T/installe; delivered_key_say'
check "check sans APT_KEY ni archive, serveur installé : dit, non lue" \
  eval 'has "apt repository: delivered key not read, archive missing (ARCHIVE not set)" && '"$ES"
run 'load_answers "$T/m.conf"; ARCHIVE=$T/zimbra.tgz; delivered_key_say'
check "check avec APT_KEY : rien ici, apt_key_say la nomme" eval '[ "$RC" = 0 ] && ! has "delivered" && ! has ALERT && '"$ES"
mail_conf "$T/z.conf"; sed -i 's/^APT_REPOSITORY=zcs-ng$/APT_REPOSITORY=miroir-zimbra/' "$T/z.conf"
run 'load_answers "$T/z.conf"; ARCHIVE=$T/zimbra.tgz; delivered_key_say'
check "check avec APT_REPOSITORY=miroir-zimbra : rien" eval '[ "$RC" = 0 ] && ! has "delivered" && ! has ALERT && '"$ES"

# 6. check: the apt lines that still name Zimbra or zcsplus by host (foreign_apt_sources), read from the container's
#    own apt files (it is thrown away). What zcsngConfigureApt removes whole, and on the route of zcsplus what
#    prepare-upgrade sets aside, is left out; comments, disabled deb822 entries and look-alike hosts too.
L=/etc/apt/sources.list.d
run 'foreign_apt_sources'
check "sources apt de l'image : rien" eval '[ "$RC" = 0 ] && [ ! -s "$T/out" ]'
cp -p /etc/apt/sources.list "$T/sources.list.image" 2>/dev/null || : > "$T/sources.list.image"
{ cat "$T/sources.list.image"
  printf '# deb https://repo.zimbra.com/apt/87 jammy zimbra\n'
  printf 'deb     [arch=amd64] https://repo.zimbra.com/apt/87 jammy zimbra\n'
  printf 'deb-src [arch=amd64] https://REPO.zimbra.com/apt/87 jammy zimbra\n'
  printf 'deb https://miroir.essai.test/repo.zimbra.com/ jammy zimbra\n'
  printf 'deb https://notzimbra.com.essai.test/apt jammy zimbra\n'; } > /etc/apt/sources.list
n=$(wc -l < "$T/sources.list.image")
printf 'deb [arch=amd64] https://repo.zimbra.com/apt/1010 jammy zimbra\n' > "$L/zimbra.list"
printf 'deb [arch=amd64] https://packages.zcsplus.com/1010/ubuntu jammy zcsplus\n' > "$L/zcsplus.list"
printf 'deb https://packages.zcsplus.com/1000/ubuntu jammy zcsplus\n' > "$L/autre.list"
printf 'deb https://packages.zcsplus.com/1000/ubuntu jammy zcsplus\n' > "$L/zimbra-onlyoffice.list"
printf 'Types: deb\nURIs: https://repo.zimbra.com/apt/1010\nSuites: jammy\nComponents: zimbra\nEnabled: no\n\n# URIs: https://repo.zimbra.com/x\nTypes: deb deb-src\nURIs: https://repo.zimbra.com/apt/onlyoffice\nSuites: jammy\nComponents: zimbra\n' > "$L/x.sources"
run 'foreign_apt_sources'
check "sources.list : les deux lignes deb et deb-src de repo.zimbra.com, avec leur numéro" \
  eval 'has "/etc/apt/sources.list:$((n + 2)): deb     [arch=amd64] https://repo.zimbra.com/apt/87" && has "/etc/apt/sources.list:$((n + 3)): deb-src"'
check "sources.list : ni le commentaire, ni un miroir qui porte le nom dans son chemin, ni un hôte qui lui ressemble" \
  eval '! has "sources.list:$((n + 1)):" && ! has "miroir.essai.test" && ! has "notzimbra"'
check "zimbra.list, que zcsngConfigureApt retire : laissé" eval '! has "$L/zimbra.list"'
check "zcsplus.list hors de la route de zcsplus : dit" has "$L/zcsplus.list:1: deb [arch=amd64] https://packages.zcsplus.com/1010"
check "un autre fichier qui nomme zcsplus : dit" has "$L/autre.list:1: deb https://packages.zcsplus.com/1000"
check "zimbra-onlyoffice.list sans zimbra.com, que zcsngConfigureApt laisse : dit" has "$L/zimbra-onlyoffice.list:1:"
check "deb822 : l'entrée « Enabled: no » et le commentaire laissés, l'autre entrée dite par sa ligne URIs" \
  eval 'has "$L/x.sources:9: URIs: https://repo.zimbra.com/apt/onlyoffice" && [ "$(grep -c "x.sources:" "$T/out")" = 1 ]'
check "en tout, six lignes" eval '[ "$(wc -l < "$T/out")" = 6 ]'
# The route of zcsplus: a zcsplus server installed (both read from dpkg and the installation, redefined here).
run 'installed() { return 0; }; zcsplus_route() { return 0; }; foreign_apt_sources'
check "sur la route de zcsplus : zcsplus.list laissé, autre.list toujours dit, cinq lignes en tout" \
  eval '[ "$RC" = 0 ] && ! has "$L/zcsplus.list" && has "$L/autre.list:1: deb https://packages.zcsplus.com/1000" && [ "$(wc -l < "$T/out")" = 5 ]'

echo "cle-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
