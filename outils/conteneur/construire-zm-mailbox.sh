#!/bin/bash
# Builds zm-mailbox (without tests) in the fluid-ng-build container.
#
# The directory mounted on /home/build/w holds:
#   zm-mailbox/   a git repository (build.xml reads the revision: a copy without .git fails with
#                 "bad revision found in ivy file");
#   cache/        ivy, .zcs-deps and ant caches, kept from one test to the next.
#
# Usage, from the workstation:
#   container run --rm --cpus 6 --memory 8g --volume "$W:/home/build/w" fluid-ng-build:jammy \
#       /home/build/w/construire-zm-mailbox.sh <test> [ant target…]
set -o pipefail
essai="$1"; shift
C=/home/build/w/cache
mkdir -p $C/ivy2/cache $C/zcs-deps $C/ant/lib
ln -sfn $C/ivy2 ~/.ivy2; ln -sfn $C/zcs-deps ~/.zcs-deps; ln -sfn $C/ant ~/.ant
# The mounted repository belongs to another user than the container's.
git config --global --add safe.directory "*"
# The Synacor toolchain compiles with Java 8 (manifests "Created-By: 1.8.0_362", -source 8);
# with Java 17, javax.activation and javax.annotation are missing.
export JAVA_HOME=$(ls -d /usr/lib/jvm/java-8-openjdk-* | head -n 1)
export PATH=$JAVA_HOME/bin:$PATH
java -version 2>&1 | head -n 1
cd /home/build/w/zm-mailbox
ant -Ddev.home=/home/build -DskipTests=true -Dzimbra.buildinfo.version=${ZVERSION:-10.1.21_GA_0001} \
    "${@:-publish-local-all}" > /home/build/w/$essai.log 2>&1
rc=$?
grep -E 'BUILD|\[javac\] [0-9]+ errors?|error:|unresolved|FAILED' /home/build/w/$essai.log | tail -40
echo "FIN rc=$rc"
