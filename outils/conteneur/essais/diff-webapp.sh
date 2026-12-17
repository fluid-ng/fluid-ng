#!/bin/bash
# Compares the SERVED CONTENT of two .deb of the same webapp package (webclient-war or admin-console-war),
# built by two different chains -- to PROVE that the cache fingerprint fix changes nothing
# but the cache-buster. Excluded:
#   - */WEB-INF/web.xml        (carries the fingerprint/cache-killer, regenerated at configuration);
#   - */jetty_base/work/*      (precompiled JSP, timestamped, not reproducible -- the floor);
#   - */etc/*.web.xml.in        (the template, also carries the fingerprint/cache-killer).
# Expected between GA.9 (tag 10.1.21 of zm-web-client, WITHOUT the patch) and the 3rd round (WITH): no difference.
#
# Usage: diff-webapp.sh <reference.deb> <new.deb>
# dpkg-deb is present on the build host; no need for binutils.
set -u
A=${1:?usage: diff-webapp.sh <reference.deb> <new.deb>}
B=${2:?usage: diff-webapp.sh <reference.deb> <new.deb>}
command -v dpkg-deb >/dev/null || { echo "dpkg-deb missing" >&2; exit 2; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

extract() {  # $1 = subfolder, $2 = .deb
   mkdir -p "$T/$1"
   dpkg-deb --fsys-tarfile "$2" | tar -C "$T/$1" -xf -
}
elaguer() {  # $1 = subfolder: removes the excluded files before comparing
   local d="$T/$1/opt/zimbra/jetty_base"
   rm -f  "$d"/webapps/*/WEB-INF/web.xml 2>/dev/null
   rm -rf "$d"/work 2>/dev/null
   rm -f  "$d"/etc/*.web.xml.in 2>/dev/null
}

extract ref "$A"; elaguer ref
extract neuf "$B"; elaguer neuf

if diff -r "$T/ref" "$T/neuf" > "$T/d" 2>&1; then
   echo "IDENTICAL (except web.xml, jetty_base/work and .in) -- nothing else changed. OK"
else
   echo "DIFF (outside the exclusions):"
   sed "s|$T/||g" "$T/d" | head -80
   exit 1
fi
