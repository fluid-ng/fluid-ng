#!/bin/sh
# fluid-ng: usr/bin/documentserver-generate-allfonts from ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 in amont.json), adapted as zcsplus did: /opt/zimbra paths, root owner (ZS-176, since zcsng4),
# fonts generated again from scratch, no systemd restart (zmonlyofficectl manages the processes).

# ZS-176: run by root (zmonlyofficeconfig), it runs binaries from the tree with
# LD_LIBRARY_PATH on server/FileConverter/bin: what it produces stays root's, readable by all
# (umask 022). Giving it to zimbra, as zcsplus did for ds, would let zimbra
# replace a library that root loads on the next run.
[ "$(id -u)" -eq 0 ] || { echo "Root privileges required" >&2; exit 1; }
umask 022

ONLYOFFICE_DATA_CONTAINER=false
if [ "$1" != "" ]; then
    ONLYOFFICE_DATA_CONTAINER=$1
fi

if [ "$2" != "" ]; then
    ONLYOFFICE_K8S_CONTAINER=$2
fi

DIR="/opt/zimbra/onlyoffice/documentserver"
FILE_CONVERTER_DIR="$DIR/server/FileConverter/bin"

if [ -d "$DIR/fonts" ]; then
	rm -r "$DIR/fonts"
fi

# By deleting "fonts.log" file, we force regeneration of Fonts
if [ -f "$FILE_CONVERTER_DIR/fonts.log" ]; then
	rm "$FILE_CONVERTER_DIR/fonts.log"
fi

mkdir -m 0755 "$DIR/fonts"

export LD_LIBRARY_PATH="$FILE_CONVERTER_DIR"

# DS 9.5.0: registered as fontconfig source dir (09-documentserver-fonts.conf.m4, Bug 82565)
command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$DIR/../Data/custom-fonts" >/dev/null 2>&1

#Start generate AllFonts.js, font thumbnails and font_selection.bin
echo -n Generating AllFonts.js, please wait...


"$DIR/server/tools/allfontsgen"\
  --input="$DIR/core-fonts"\
  --input="$DIR/../Data/custom-fonts"\
  --allfonts-web="$DIR/sdkjs/common/AllFonts.js"\
  --allfonts="$DIR/server/FileConverter/bin/AllFonts.js"\
  --images="$DIR/sdkjs/common/Images"\
  --selection="$DIR/server/FileConverter/bin/font_selection.bin"\
  --output-web="$DIR/fonts"\
  --use-system="true"\
  --use-system-user-fonts="false"

echo Done

echo -n Generating presentation themes, please wait...
"$DIR/server/tools/allthemesgen"\
  --converter-dir="$DIR/server/FileConverter/bin"\
  --src="$DIR/sdkjs/slide/themes"\
  --output="$DIR/sdkjs/common/Images"

"$DIR/server/tools/allthemesgen"\
  --converter-dir="$DIR/server/FileConverter/bin"\
  --src="$DIR/sdkjs/slide/themes"\
  --output="$DIR/sdkjs/common/Images"\
  --postfix="ios"\
  --params="280,224"

"$DIR/server/tools/allthemesgen"\
  --converter-dir="$DIR/server/FileConverter/bin"\
  --src="$DIR/sdkjs/slide/themes"\
  --output="$DIR/sdkjs/common/Images"\
  --postfix="android"\
  --params="280,224"

echo Done

echo -n Generating js caches, please wait...
"$DIR/server/FileConverter/bin/x2t" -create-js-cache

echo Done

# Upstream gives sdkjs, server/FileConverter/bin and fonts to its ds user here: removed (ZS-176).
# What was just produced stays root's but must be readable by docservice (zimbra): the
# theme images come out in 0600 despite the umask. Read for all, no write added.
chmod -R a+rX "$DIR/sdkjs" "$DIR/server/FileConverter/bin" "$DIR/fonts"

#Remove gzipped files
rm -f \
  $DIR/fonts/*.gz \
  $DIR/sdkjs/common/AllFonts.js.gz \
  $DIR/sdkjs/common/Images/*.gz \
  $DIR/sdkjs/slide/themes/themes.js.gz
