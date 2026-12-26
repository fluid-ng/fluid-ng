#!/bin/bash
# Tests of the archive as a folder (GA 150a): the installer at the top of the extracted archive, MANIFEST.sha256 beside
# install.sh, packages/ and util/. The functions are read from the script itself (all before its dispatch), put in the
# folder under test so that INSTALLER_DIR is that folder. What is checked:
#  - without ARCHIVE in the answers, a folder with install.sh, packages/ and MANIFEST.sha256 is the archive: FOLDER_MODE set,
#    ARCHIVE_SHA256 is the sum of the manifest;
#  - ARCHIVE given, or no manifest, or no install.sh: the .tgz way, FOLDER_MODE empty;
#  - archive_problem says nothing for a whole folder, names a changed, a missing or an extra file (absent from the manifest), a link;
#  - run as root: a file or directory that is not root's, or writable by the group or the others, and a parent that is not root's or
#    that others can write without the sticky bit, are refused (red), and accepted once put right (green);
#  - the folder that reemballer.py makes, extracted as root like the page does, is accepted (no write bit for the group or the others);
#  - extract_archive extracts nothing from a folder, sets ARCHIVE_DIR, leaves an empty WORK, and never touches the folder;
#  - the key the folder delivers is read from its util/, and the GA of its name from FLUID_NG_ARCHIVE;
#  - APT_KEY is refused with a folder (it replaces a file the manifest checks).
# Any user (the checks of owners need root and the user _apt), no network, nothing written outside a temporary directory:
#   bash installeur/essais/dossier-essai.sh                  (the installer next to it)
#   INST=<another fluid-ng-installer> bash installeur/essais/dossier-essai.sh        (the red run, on the base)
# One line per check, « ok … » or « FAIL … », then « dossier-essai : N ok, M FAIL »; code 0 only without FAIL.
set -u
umask 022
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=${INST:-$R/installeur/fluid-ng-installer}
[ -f "$INST" ] || { echo "FAIL $INST missing"; exit 1; }
T=$(mktemp -d); chmod 755 "$T"
trap 'rm -rf "${T:?}"' EXIT
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "FAIL the dispatch of fluid-ng-installer is not found"; exit 1; }
nb=0; ko=0
ok() { nb=$((nb + 1)); echo "ok    $1"; }
ko() { nb=$((nb + 1)); ko=$((ko + 1)); echo "FAIL  $1"; }
ROOT=; [ "$(id -u)" = 0 ] && ROOT=1
# a folder: the functions as « fluid-ng-installer », install.sh, packages/, util/, the manifest, the name of the archive
F=$T/dossier
mkdir -p "$F/packages" "$F/util"
head -n $((n - 1)) "$INST" > "$F/fluid-ng-installer"
printf '#!/bin/sh\necho install\n' > "$F/install.sh"; chmod 755 "$F/install.sh"
echo "not a package" > "$F/packages/zimbra-core_1.deb"
echo "KEY" > "$F/util/zcs-ng-apt.asc"
echo "zcs-10.1.21_GA_2444.UBUNTU24_64.20261214213517.tgz" > "$F/FLUID_NG_ARCHIVE"
( cd "$F" && sha256sum install.sh packages/zimbra-core_1.deb util/zcs-ng-apt.asc FLUID_NG_ARCHIVE fluid-ng-installer > MANIFEST.sha256 )
run() { # run <code...>: the functions loaded from the folder's installer, then the code; its output
    ( cd "$T" && bash -c 'source "$1/fluid-ng-installer" >/dev/null 2>&1; shift; eval "$*"' _ "$F" "$@" 2>&1 )
}
P='ARCHIVE=; folder_mode_set; archive_problem'
m=$(sha256sum "$F/MANIFEST.sha256" | cut -d' ' -f1)
out=$(run 'ARCHIVE=; ARCHIVE_SHA256=; folder_mode_set; echo "mode=[$FOLDER_MODE] sum=$ARCHIVE_SHA256"')
[ "$out" = "mode=[1] sum=$m" ] && ok "without ARCHIVE the folder is the archive, the sum is the manifest's" || ko "folder not recognized: $out"
out=$(run 'ARCHIVE=/x.tgz; ARCHIVE_SHA256=abc; folder_mode_set; echo "mode=[$FOLDER_MODE] sum=$ARCHIVE_SHA256"')
[ "$out" = "mode=[] sum=abc" ] && ok "with ARCHIVE the .tgz way stays" || ko "ARCHIVE ignored: $out"
mv "$F/MANIFEST.sha256" "$F/M.x"
out=$(run 'ARCHIVE=; folder_mode_set; echo "mode=[$FOLDER_MODE]"'); mv "$F/M.x" "$F/MANIFEST.sha256"
[ "$out" = "mode=[]" ] && ok "without a manifest, no folder mode" || ko "folder mode without a manifest: $out"
out=$(run "$P"); [ -z "$out" ] && ok "a whole folder: nothing to say" || ko "whole folder refused: $out"
echo changed >> "$F/packages/zimbra-core_1.deb"
out=$(run "$P")
grep -q "packages/zimbra-core_1.deb" <<<"$out" && ok "RED: a changed file is named ($(cut -c1-60 <<<"$out")…)" || ko "changed file not said: $out"
echo "not a package" > "$F/packages/zimbra-core_1.deb"
rm "$F/util/zcs-ng-apt.asc"
out=$(run "$P")
grep -q "util/zcs-ng-apt.asc" <<<"$out" && ok "RED: a missing file is named" || ko "missing file not said: $out"
echo "KEY" > "$F/util/zcs-ng-apt.asc"
out=$(run "$P"); [ -z "$out" ] && ok "GREEN: the folder put back, nothing to say" || ko "folder put back refused: $out"
# a file that the manifest does not list: install.sh would install every packages/*.deb
echo "evil" > "$F/packages/evil_1.deb"
out=$(run "$P"); grep -q "not in MANIFEST.sha256: packages/evil_1.deb" <<<"$out" && ok "RED: a file absent from the manifest is refused" || ko "extra file accepted: $out"
rm "$F/packages/evil_1.deb"
ln -s install.sh "$F/lien"
out=$(run "$P"); grep -q "not a plain file or directory" <<<"$out" && ok "RED: a link in the folder is refused" || ko "link accepted: $out"
rm "$F/lien"
out=$(run "$P"); [ -z "$out" ] && ok "GREEN: no extra file, no link, nothing to say" || ko "refused after removal: $out"
out=$(run 'ARCHIVE=; folder_mode_set; archive_key_cat'); [ "$out" = KEY ] && ok "the key the folder delivers is read in its util/" || ko "key: $out"
out=$(run 'ARCHIVE=; folder_mode_set; ARCHIVE=; extract_archive test >/dev/null; echo "dir=$ARCHIVE_DIR work=$(ls -A "$WORK" | wc -l)"; ls "$ARCHIVE_DIR" | tr "\n" " "')
grep -q "^dir=$F work=0" <<<"$out" && grep -q "install.sh" <<<"$out" && ok "extract_archive extracts nothing: ARCHIVE_DIR is the folder, WORK is empty, the folder is intact" || ko "extract_archive: $out"
out=$(run 'ARCHIVE=; folder_mode_set; APT_KEY=/x.asc; ( extract_archive test ) 2>&1 | tail -n 2')
grep -qi "APT_KEY" <<<"$out" && ok "APT_KEY refused with a folder" || ko "APT_KEY accepted: $out"
out=$(run 'ARCHIVE=; folder_mode_set; newer=0; archive_newer_than_installer() { newer=$1; return 1; }; fu_archive_guard; echo "ga=$newer"')
[ "$out" = "ga=2444" ] && ok "the GA number is read in FLUID_NG_ARCHIVE" || ko "GA number: $out"
if [ -n "$ROOT" ]; then
    # owners and rights, as root: what root will run must be root's, and not writable by the others
    chown nobody "$F/install.sh"
    out=$(run "$P"); grep -q "does not belong to root or can be written" <<<"$out" && ok "RED: a file that is not root's is refused" || ko "foreign file accepted: $out"
    chown root "$F/install.sh"
    chmod g+w "$F/packages"
    out=$(run "$P"); grep -q "does not belong to root or can be written" <<<"$out" && ok "RED: a directory writable by the group is refused" || ko "group-writable directory accepted: $out"
    chmod g-w "$F/packages"
    out=$(run "$P"); [ -z "$out" ] && ok "GREEN: put right, nothing to say" || ko "put right but refused: $out"
    chmod 777 "$T"
    out=$(run "$P"); grep -q "can be written by others (mode 777, not sticky)" <<<"$out" && ok "RED: a parent that others can write is refused" || ko "writable parent accepted: $out"
    chmod 1777 "$T"
    out=$(run "$P"); [ -z "$out" ] && ok "GREEN: the same parent, sticky, is accepted (like /var/tmp)" || ko "sticky parent refused: $out"
    chmod 755 "$T"; chown nobody "$T"
    out=$(run "$P"); grep -q "does not belong to root (nobody)" <<<"$out" && ok "RED: a parent that is not root's is refused" || ko "foreign parent accepted: $out"
    chown root "$T"
    # a private directory above the folder: apt could not read the packages as _apt
    if id _apt > /dev/null 2>&1; then
        chmod 700 "$T"
        out=$(run "$P"); chmod 755 "$T"
        grep -q "not readable by _apt" <<<"$out" && ok "RED: a folder under a private directory is refused, with the command that moves it" || ko "private directory accepted: $out"
        out=$(run "$P"); [ -z "$out" ] && ok "GREEN: the directory open, nothing to say" || ko "open directory refused: $out"
    fi
else
    echo "skip  owners and rights: run as root (sudo), with the user _apt"
fi
# what reemballer.py makes, extracted as the page does (tar as root keeps the owners and the modes of the archive)
S=$T/src/zcs-10.1.21_GA_2444.UBUNTU24_64.20261214213517; mkdir -p "$S/packages" "$S/util" && chmod 775 "$S" "$S/packages"
printf '#!/bin/sh\n' > "$S/install.sh"; chmod 775 "$S/install.sh"; echo x > "$S/packages/zimbra-core_1.deb"; echo "Zimbra README" > "$S/README.txt"; chmod 664 "$S/packages/zimbra-core_1.deb"; echo K > "$S/util/zcs-ng-apt.asc"
tar czf "$T/src.tgz" -C "$T/src" zcs-10.1.21_GA_2444.UBUNTU24_64.20261214213517
mkdir -p "$T/inst/installeur" "$T/inst/outils/conteneur" "$T/inst/outils/mariadb" "$T/out" "$T/opt"
cp "$R/outils/conteneur/reemballer.py" "$T/inst/outils/conteneur/"; cp "$INST" "$T/inst/installeur/fluid-ng-installer"; cp "$INST.fr" "$T/inst/installeur/fluid-ng-installer.fr"; : > "$T/inst/installeur/fluid-ng.conf.example"
cp "$R/outils/mariadb/migration-11.4.sh" "$R/outils/mariadb/mdb-commun.sh" "$T/inst/outils/mariadb/"; cp "$R/LICENSE" "$T/inst/LICENSE"
if SOURCE_DATE_EPOCH=1797591600 python3 -I "$T/inst/outils/conteneur/reemballer.py" "$T/src.tgz" fluid-ng-ga150a-ubuntu24-amd64 "$T/out" "$T/inst" > /dev/null 2>&1; then
    tar xzf "$T/out/fluid-ng-ga150a-ubuntu24-amd64.tgz" -C "$T/opt"
    G=$T/opt/fluid-ng-ga150a-ubuntu24-amd64
    w=$(find "$G" -perm /022 | head -n 1)
    [ -z "$w" ] && ok "the folder that reemballer.py makes has no write bit for the group nor the others" || ko "write bit left: $w"
    ( cd "$G" && sha256sum --check --quiet MANIFEST.sha256 ) > /dev/null 2>&1 && ok "its manifest matches after extraction" || ko "manifest does not match after extraction"
    [ -r "$G/outils/mariadb/migration-11.4.sh" ] && [ -r "$G/outils/mariadb/mdb-commun.sh" ] && ok "the MariaDB migration is beside the installer, where full-upgrade looks for it" || ko "no migration in the folder"
    # the same archive given by ARCHIVE (the .tgz way): its folder is named fluid-ng-ga150a-..., not zcs-*, and install.sh is found
    out=$(run "ARCHIVE=$T/out/fluid-ng-ga150a-ubuntu24-amd64.tgz; FOLDER_MODE=; extract_archive test >/dev/null 2>&1; echo \"dir=\$(basename \"\${ARCHIVE_DIR:-none}\")\"; rm -rf \"\$WORK\"")
    [ "$out" = "dir=zimbra" ] && ok "ARCHIVE naming a .tgz of the new layout: Zimbra's folder (zimbra/) is found in it, whatever the archive's name" || ko "the .tgz of the GA 150a is not extracted as an archive: $out"
    # and the GA pin read from that .tgz (ga_list_from_archive): the list is taken from the folder named fluid-ng-ga150a-..., not zcs-*
    out=$(run "ARCHIVE=$T/out/fluid-ng-ga150a-ubuntu24-amd64.tgz; ARCHIVE_SHA256=x; FOLDER_MODE=; GA_LIST=$T/galist; archive_problem() { :; }; need_space() { :; }; dpkg-deb() { echo 10.1.21-1; }; pkg_version() { echo 10.1.21-1; }; ga_list_record() { echo \"dir=\$(basename \"\$1\")\" > \"\$GA_LIST\"; }; ga_list_from_archive > /dev/null 2>&1; cat \"\$GA_LIST\" 2>/dev/null || echo none")
    [ "$out" = "dir=zimbra" ] && ok "the GA pin from a .tgz of the new layout: the list is read in its zimbra/" || ko "the GA pin does not find the folder of the .tgz of the GA 150a: $out"
    # the layout (public archive of the GA 157): ours at the top, Zimbra's in zimbra/, one README of ours, a top install.sh that only refuses
    [ -x "$G/zimbra/install.sh" ] && [ -f "$G/zimbra/packages/zimbra-core_1.deb" ] && [ -f "$G/zimbra/util/zcs-ng-apt.asc" ] && ok "Zimbra's files are in zimbra/" || ko "zimbra/ lacks Zimbra's files"
    [ -f "$G/fluid-ng-installer" ] && [ -f "$G/fluid-ng-installer.fr" ] && [ -f "$G/fluid-ng.conf.example" ] && [ -f "$G/LICENSE" ] && [ -f "$G/README.txt" ] && [ ! -e "$G/FLUID-NG-README.txt" ] && [ ! -e "$G/packages" ] && [ ! -e "$G/util" ] \
        && ok "ours at the top (installer, .fr, example, README.txt, LICENSE), nothing of Zimbra's but zimbra/" || ko "top of the folder wrong: $(ls "$G" | tr '\n' ' ')"
    [ "$(cat "$G/zimbra/README.txt")" = "Zimbra README" ] && ! grep -q "Zimbra README" "$G/README.txt" && ok "Zimbra's README stays in zimbra/, the top README is ours" || ko "READMEs mixed"
    out=$(cd "$G" && ./install.sh 2>&1); rc=$?
    [ "$rc" = 1 ] && grep -q "fluid-ng-installer" <<<"$out" && ok "RED: install.sh run by hand at the top says to use the installer and stops with 1" || ko "top install.sh: rc=$rc $out"
    # the installer, as functions, in that folder: folder mode on the new layout, and the old one still
    head -n $((n - 1)) "$INST" > "$G/fluid-ng-installer.fn"; mv -f "$G/fluid-ng-installer.fn" "$G/fluid-ng-installer"
    ( cd "$G" && find . -type f ! -name MANIFEST.sha256 | sed 's|^\./||' | LC_ALL=C sort | xargs sha256sum > MANIFEST.sha256 )
    F0=$F; F=$G
    out=$(run 'ARCHIVE=; ARCHIVE_SHA256=; folder_mode_set; echo "mode=[$FOLDER_MODE] zdir=${ZDIR#$INSTALLER_DIR/}"')
    [ "$out" = "mode=[1] zdir=zimbra" ] && ok "GREEN: the folder of the new layout is the archive (install.sh and packages/ read in zimbra/)" || ko "new layout not recognized: $out"
    out=$(run 'ARCHIVE=; folder_mode_set; archive_problem'); [ -z "$out" ] && ok "a whole folder of the new layout: nothing to say" || ko "new layout refused: $out"
    out=$(run 'ARCHIVE=; folder_mode_set; archive_key_cat; echo "name=$ARCHIVE_KEY"' | tr '\n' ' ')
    [ "$out" = "K name=util/zcs-ng-apt.asc " ] && ok "the key is read in zimbra/util" || ko "key not read in zimbra/: $out"
    out=$(run 'ARCHIVE=; folder_mode_set; extract_archive t >/dev/null 2>&1; echo "dir=${ARCHIVE_DIR#$INSTALLER_DIR/} work=[$(ls -A "$WORK" | wc -l)]"; rm -rf "$WORK"')
    [ "$out" = "dir=zimbra work=[0]" ] && ok "extract_archive: ARCHIVE_DIR is zimbra/, nothing extracted" || ko "extract_archive on the new layout: $out"
    out=$(run 'ARCHIVE=; APT_KEY='"$T"'/k; echo TESTKEY > "$APT_KEY"; folder_mode_set; extract_archive t >/dev/null 2>&1; echo "k=$(cat "$ARCHIVE_DIR/util/zcs-ng-apt.asc") real=$(cat "$INSTALLER_DIR/zimbra/util/zcs-ng-apt.asc")"; rm -rf "$WORK"')
    [ "$out" = "k=TESTKEY real=K" ] && ok "APT_KEY with the new layout: the links' copy carries it, the folder is not touched" || ko "APT_KEY on the new layout: $out"
    F=$F0
else
    ko "reemballer.py failed on a small archive"
fi
# full-upgrade's migration script (fu_mig_fix): the dispatch names the repository's, or the folder's; the installer at the top
# of an extracted archive played by ARCHIVE=<.tgz> (the tests mode) finds it beside itself all the same
mkdir -p "$T/kit/outils/mariadb" "$T/depot/installeur" "$T/depot/outils/mariadb" "$T/vide"
: > "$T/kit/outils/mariadb/migration-11.4.sh"; : > "$T/depot/outils/mariadb/migration-11.4.sh"
out=$(run "FU_SELF=$T/kit/fluid-ng-installer; FU_MIG=$T/outils/mariadb/migration-11.4.sh; fu_mig_fix; echo \$FU_MIG")
[ "$out" = "$T/kit/outils/mariadb/migration-11.4.sh" ] && ok "tests mode (ARCHIVE=.tgz) in an extracted archive: the migration is found beside the installer" || ko "migration not found beside the installer in tests mode: $out"
out=$(run "FU_SELF=$T/depot/installeur/fluid-ng-installer; FU_MIG=$T/depot/outils/mariadb/migration-11.4.sh; fu_mig_fix; echo \$FU_MIG")
[ "$out" = "$T/depot/outils/mariadb/migration-11.4.sh" ] && ok "repository layout: the migration found by the dispatch stays" || ko "repository layout: $out"
out=$(run "FU_SELF=$T/vide/fluid-ng-installer; FU_MIG=$T/absent/migration-11.4.sh; fu_mig_fix; echo \$FU_MIG")
[ "$out" = "$T/absent/migration-11.4.sh" ] && ok "nowhere: the dispatch's path stays, for the message that names it" || ko "nowhere: $out"
out=$(sed -n '/^full_upgrade() {/,/^}/p;/^full_upgrade_unit() {/,/^}/p' "$INST" | grep -c '^    fu_mig_fix$')
[ "$out" = 2 ] && ok "full_upgrade and its unit call fu_mig_fix first" || ko "fu_mig_fix called $out time(s) in full_upgrade and its unit, not 2"
# every fu_* the installer calls is a function it defines (a line lost in an edit left « fu_tty: command not found » at a real
# terminal, and the tests, which set their own fu_tty, did not see it)
manq=
for f in $(grep -oE '\bfu_[a-z_]+\b' "$F/fluid-ng-installer" | sort -u); do
    [ "$(run "type -t $f")" = function ] || manq="$manq $f"
done
[ -z "$manq" ] && ok "every fu_* word of the installer is a function it defines" || ko "fu_* words that are not functions:$manq"
echo "dossier-essai : $((nb - ko)) ok, $ko FAIL"; [ "$ko" = 0 ]
