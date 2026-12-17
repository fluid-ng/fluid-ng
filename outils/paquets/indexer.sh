#!/bin/bash
# Inside the container: rebuild the Packages index of the chain's depot (/w/depot, writable here).
set -euo pipefail
cd /w/depot && dpkg-scanpackages --multiversion pool /dev/null > Packages.tmp 2>/dev/null && mv Packages.tmp Packages
grep -c '^Package:' Packages
