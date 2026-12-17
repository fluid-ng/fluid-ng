#!/bin/bash
# Compare le CONTENU SERVI de deux .deb d'un même paquet webapp (webclient-war ou admin-console-war),
# construits par deux chaînes différentes — pour PROUVER que le correctif d'empreinte de cache ne change
# rien d'autre que le cache-buster. On exclut :
#   - */WEB-INF/web.xml        (porte l'empreinte/cache-killer, régénéré à la configuration) ;
#   - */jetty_base/work/*      (JSP précompilées, horodatées, non reproductibles — le plancher) ;
#   - */etc/*.web.xml.in        (le gabarit, porte aussi l'empreinte/cache-killer).
# Attendu entre la GA.9 (tag 10.1.21 de zm-web-client, SANS le patch) et le 3e tour (AVEC) : aucun écart.
#
# Usage : diff-webapp.sh <référence.deb> <nouveau.deb>
# dpkg-deb est présent sur l'hôte de construction ; pas besoin de binutils.
set -u
A=${1:?usage: diff-webapp.sh <référence.deb> <nouveau.deb>}
B=${2:?usage: diff-webapp.sh <référence.deb> <nouveau.deb>}
command -v dpkg-deb >/dev/null || { echo "dpkg-deb absent" >&2; exit 2; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

extract() {  # $1 = sous-dossier, $2 = .deb
   mkdir -p "$T/$1"
   dpkg-deb --fsys-tarfile "$2" | tar -C "$T/$1" -xf -
}
elaguer() {  # $1 = sous-dossier : retire les fichiers exclus avant comparaison
   local d="$T/$1/opt/zimbra/jetty_base"
   rm -f  "$d"/webapps/*/WEB-INF/web.xml 2>/dev/null
   rm -rf "$d"/work 2>/dev/null
   rm -f  "$d"/etc/*.web.xml.in 2>/dev/null
}

extract ref "$A"; elaguer ref
extract neuf "$B"; elaguer neuf

if diff -r "$T/ref" "$T/neuf" > "$T/d" 2>&1; then
   echo "IDENTIQUE (hors web.xml, jetty_base/work et .in) — rien d'autre n'a changé. OK"
else
   echo "ÉCARTS (hors exclusions) :"
   sed "s|$T/||g" "$T/d" | head -80
   exit 1
fi
