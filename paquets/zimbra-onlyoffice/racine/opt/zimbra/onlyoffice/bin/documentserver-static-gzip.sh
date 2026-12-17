#!/bin/bash
# fluid-ng: usr/bin/documentserver-static-gzip from ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 in amont.json), adapted as zcsplus did: /opt/zimbra paths, no system nginx.
# Manual tool: neither zcsplus nor fluid-ng calls it at installation.

DIR="/opt/zimbra/onlyoffice/documentserver"

cd ${DIR}
# Make gziped scripts
find ./sdkjs ./web-apps ./sdkjs-plugins ./dictionaries -type f \( -name *.js -o -name *.json -o -name *.htm -o -name *.html -o -name *.css -o -name *.bin -o -name *.wasm -o -name *.dic -o -name *.aff -o -name *.svg \) -exec gzip -kf9 {} \;

# Make gziped fonts
find ./fonts -type f ! -name "*.*" -exec gzip -kf9 {} \;
