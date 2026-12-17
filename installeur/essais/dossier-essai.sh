#!/bin/bash
# Essays of the archive as a folder (GA 150a): the installer at the top of the extracted archive, MANIFEST.sha256 beside
# install.sh, packages/ and util/. The functions are read from the script itself (all before its dispatch), put in the
# folder under test so that INSTALLER_DIR is that folder. What is checked:
#  - without ARCHIVE in the answers, a folder with install.sh, packages/ and MANIFEST.sha256 is the archive: FOLDER_MODE set,
#    ARCHIVE_SHA256 is the sum of the manifest;
#  - ARCHIVE given, or no manifest, or no install.sh: the .tgz way, FOLDER_MODE empty;
#  - archive_problem says nothing for a whole folder, names a changed or a missing file, and still checks a .tgz by its sum;
#  - extract_archive extracts nothing from a folder, sets ARCHIVE_DIR, leaves an empty WORK, and never touches the folder;
#  - the key the folder delivers is read from its util/, and the GA of its name from FLUID_NG_ARCHIVE;
#  - APT_KEY is refused with a folder (it replaces a file the manifest checks).
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/dossier-essai.sh                  (the installer next to it)
#   INST=<another zcs-ng-installer> bash installeur/essais/dossier-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « ÉCHEC … », then « dossier-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 022
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/zcs-ng-installer}
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
T=$(mktemp -d); chmod 755 "$T"
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de zcs-ng-installer est introuvable"; exit 1; }
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "ÉCHEC $1"; }
# a folder: the functions as « zcs-ng-installer », install.sh, packages/, util/, the manifest, the name of the archive
F=$T/dossier
mkdir -p "$F/packages" "$F/util"
head -n $((n - 1)) "$INST" > "$F/zcs-ng-installer"
printf '#!/bin/sh\necho install\n' > "$F/install.sh"; chmod 755 "$F/install.sh"
echo "not a package" > "$F/packages/zimbra-core_1.deb"
echo "KEY" > "$F/util/zcs-ng-apt.asc"
echo "zcs-10.1.21_GA_2444.UBUNTU24_64.20261214213517.tgz" > "$F/FLUID_NG_ARCHIVE"
( cd "$F" && sha256sum install.sh packages/zimbra-core_1.deb util/zcs-ng-apt.asc FLUID_NG_ARCHIVE > MANIFEST.sha256 )
run() { # run <code...>: the functions loaded from the folder's installer, then the code; its output
    ( cd "$T" && bash -c 'source "$1/zcs-ng-installer" >/dev/null 2>&1; shift; eval "$*"' _ "$F" "$@" 2>&1 )
}
m=$(sha256sum "$F/MANIFEST.sha256" | cut -d' ' -f1)
out=$(run 'ARCHIVE=; ARCHIVE_SHA256=; folder_mode_set; echo "mode=[$FOLDER_MODE] sum=$ARCHIVE_SHA256"')
[ "$out" = "mode=[1] sum=$m" ] && ok "sans ARCHIVE, le dossier est l'archive, la somme est celle du manifeste" || ko "dossier non reconnu : $out"
out=$(run 'ARCHIVE=/x.tgz; ARCHIVE_SHA256=abc; folder_mode_set; echo "mode=[$FOLDER_MODE] sum=$ARCHIVE_SHA256"')
[ "$out" = "mode=[] sum=abc" ] && ok "avec ARCHIVE, la voie du .tgz reste" || ko "ARCHIVE ignoré : $out"
mv "$F/MANIFEST.sha256" "$F/M.x"
out=$(run 'ARCHIVE=; folder_mode_set; echo "mode=[$FOLDER_MODE]"'); mv "$F/M.x" "$F/MANIFEST.sha256"
[ "$out" = "mode=[]" ] && ok "sans manifeste, pas de mode dossier" || ko "mode dossier sans manifeste : $out"
out=$(run 'ARCHIVE=; folder_mode_set; archive_problem'); [ -z "$out" ] && ok "dossier entier : rien à dire" || ko "dossier entier refusé : $out"
echo changed >> "$F/packages/zimbra-core_1.deb"
out=$(run 'ARCHIVE=; folder_mode_set; archive_problem')
grep -q "packages/zimbra-core_1.deb" <<<"$out" && ok "ROUGE : un fichier changé est nommé ($(cut -c1-60 <<<"$out")…)" || ko "fichier changé non dit : $out"
echo "not a package" > "$F/packages/zimbra-core_1.deb"
rm "$F/util/zcs-ng-apt.asc"
out=$(run 'ARCHIVE=; folder_mode_set; archive_problem')
grep -q "util/zcs-ng-apt.asc" <<<"$out" && ok "ROUGE : un fichier manquant est nommé" || ko "fichier manquant non dit : $out"
echo "KEY" > "$F/util/zcs-ng-apt.asc"
out=$(run 'ARCHIVE=; folder_mode_set; archive_problem'); [ -z "$out" ] && ok "VERT : le dossier remis, rien à dire" || ko "dossier remis refusé : $out"
out=$(run 'ARCHIVE=; folder_mode_set; archive_key_cat'); [ "$out" = KEY ] && ok "la clé livrée est lue dans util/ du dossier" || ko "clé : $out"
out=$(run 'ARCHIVE=; folder_mode_set; ARCHIVE=; extract_archive essai >/dev/null; echo "dir=$ARCHIVE_DIR work=$(ls -A "$WORK" | wc -l)"; ls "$ARCHIVE_DIR" | tr "\n" " "')
grep -q "^dir=$F work=0" <<<"$out" && grep -q "install.sh" <<<"$out" && ok "extract_archive n'extrait rien : ARCHIVE_DIR est le dossier, WORK est vide, le dossier est intact" || ko "extract_archive : $out"
out=$(run 'ARCHIVE=; folder_mode_set; APT_KEY=/x.asc; ( extract_archive essai ) 2>&1 | tail -n 2')
grep -qi "APT_KEY" <<<"$out" && ok "APT_KEY refusé avec un dossier" || ko "APT_KEY accepté : $out"
out=$(run 'ARCHIVE=; folder_mode_set; newer=0; archive_newer_than_installer() { newer=$1; return 1; }; fu_archive_guard; echo "ga=$newer"')
[ "$out" = "ga=2444" ] && ok "le numéro de GA est lu dans FLUID_NG_ARCHIVE" || ko "numéro de GA : $out"
# a private directory above the folder: apt could not read the packages as _apt (root only: runuser)
if [ "$(id -u)" = 0 ] && id _apt > /dev/null 2>&1; then
    chmod 700 "$T"
    out=$(run 'ARCHIVE=; folder_mode_set; archive_problem'); chmod 755 "$T"
    grep -q "not readable by _apt" <<<"$out" && ok "ROUGE : un dossier sous un répertoire privé est refusé" || ko "dossier privé accepté : $out"
    out=$(run 'ARCHIVE=; folder_mode_set; archive_problem'); [ -z "$out" ] && ok "VERT : le répertoire ouvert, rien à dire" || ko "répertoire ouvert refusé : $out"
else
    echo "saut  répertoire privé : à lancer en root, avec l'utilisateur _apt"
fi
# a .tgz is still checked by its sum
tar czf "$T/a.tgz" -C "$F" install.sh; s=$(sha256sum "$T/a.tgz" | cut -d' ' -f1)
out=$(run "ARCHIVE=$T/a.tgz; ARCHIVE_SHA256=$s; folder_mode_set; archive_problem; echo mode=[\$FOLDER_MODE]"); [ "$out" = "mode=[]" ] && ok "un .tgz de la bonne somme : rien à dire" || ko ".tgz : $out"
out=$(run "ARCHIVE=$T/a.tgz; ARCHIVE_SHA256=0000; folder_mode_set; archive_problem"); grep -q "checksum differs" <<<"$out" && ok "un .tgz de mauvaise somme est refusé" || ko ".tgz de mauvaise somme : $out"
echo "dossier-essai : $((nb - ko)) ok, $ko ÉCHEC"; [ "$ko" = 0 ]
