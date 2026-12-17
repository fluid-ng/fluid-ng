#!/bin/bash
# Construit zm-mailbox (sans tests) dans le conteneur zcsng-build.
#
# Le répertoire monté sur /home/build/w contient :
#   zm-mailbox/   un dépôt git (build.xml lit la révision : une copie sans .git échoue sur
#                 « bad revision found in ivy file ») ;
#   cache/        caches ivy, .zcs-deps et ant, gardés d'un essai à l'autre.
#
# Usage, depuis le poste :
#   container run --rm --cpus 6 --memory 8g --volume "$W:/home/build/w" zcsng-build:jammy \
#       /home/build/w/construire-zm-mailbox.sh <essai> [cible ant…]
set -o pipefail
essai="$1"; shift
C=/home/build/w/cache
mkdir -p $C/ivy2/cache $C/zcs-deps $C/ant/lib
ln -sfn $C/ivy2 ~/.ivy2; ln -sfn $C/zcs-deps ~/.zcs-deps; ln -sfn $C/ant ~/.ant
# Le dépôt monté appartient à un autre utilisateur que celui du conteneur.
git config --global --add safe.directory "*"
# La chaîne Synacor compile en Java 8 (manifestes « Created-By: 1.8.0_362 », -source 8) ;
# en Java 17, javax.activation et javax.annotation manquent.
export JAVA_HOME=$(ls -d /usr/lib/jvm/java-8-openjdk-* | head -n 1)
export PATH=$JAVA_HOME/bin:$PATH
java -version 2>&1 | head -n 1
cd /home/build/w/zm-mailbox
ant -Ddev.home=/home/build -DskipTests=true -Dzimbra.buildinfo.version=${ZVERSION:-10.1.21_GA_0001} \
    "${@:-publish-local-all}" > /home/build/w/$essai.log 2>&1
rc=$?
grep -E 'BUILD|\[javac\] [0-9]+ errors?|error:|unresolved|FAILED' /home/build/w/$essai.log | tail -40
echo "FIN rc=$rc"
