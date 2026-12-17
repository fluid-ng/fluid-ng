#!/bin/bash
# zcs-ng : usr/bin/documentserver-static-gzip d'ONLYOFFICE Document Server 10.0.0-169
# (SHA-256 dans amont.json), adapté comme zcsplus : chemins /opt/zimbra, sans nginx système.
# Outil manuel : ni zcsplus ni zcs-ng ne l'appellent à l'installation.

DIR="/opt/zimbra/onlyoffice/documentserver"

cd ${DIR}
# Make gziped scripts
find ./sdkjs ./web-apps ./sdkjs-plugins ./dictionaries -type f \( -name *.js -o -name *.json -o -name *.htm -o -name *.html -o -name *.css -o -name *.bin -o -name *.wasm -o -name *.dic -o -name *.aff -o -name *.svg \) -exec gzip -kf9 {} \;

# Make gziped fonts
find ./fonts -type f ! -name "*.*" -exec gzip -kf9 {} \;
