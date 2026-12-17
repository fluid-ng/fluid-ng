#!/bin/bash
# Régénère ZAttr*.java et ZAttrProvisioning.java depuis store/conf/attrs/zimbra-attrs.xml.
# Appelle generate-getter / generate-provisioning directement (sans la dépendance « compile » de
# generate-getters) : le générateur tourne sur les classes du dernier essai compilé, puisque le
# code courant ne compile qu'une fois les getters à jour.
set -o pipefail
C=/home/build/w/cache
ln -sfn $C/ivy2 ~/.ivy2; ln -sfn $C/zcs-deps ~/.zcs-deps; ln -sfn $C/ant ~/.ant
git config --global --add safe.directory "*"
export JAVA_HOME=$(ls -d /usr/lib/jvm/java-8-openjdk-* | head -n 1); export PATH=$JAVA_HOME/bin:$PATH
cd /home/build/w/zm-mailbox/store
A="-Ddev.home=/home/build -DskipTests=true -Dzimbra.buildinfo.version=10.1.21_GA_0001 -Dzimbra.buildinfo.all=10.1.21_GA_0001"
: > /home/build/w/generer.log
for paire in account:ZAttrAccount calendarResource:ZAttrCalendarResource cos:ZAttrCos domain:ZAttrDomain \
             server:ZAttrServer ucService:ZAttrUCService globalConfig:ZAttrConfig \
             distributionList:ZAttrDistributionList group:ZAttrDynamicGroup shareLocator:ZAttrShareLocator \
             alwaysOnCluster:ZAttrAlwaysOnCluster; do
  ant $A resolve generate-getter -Dgetter.class=${paire%%:*} -Dgetter.output=${paire#*:}.java >> /home/build/w/generer.log 2>&1 \
    || { echo "ÉCHEC ${paire#*:}"; tail -20 /home/build/w/generer.log; exit 1; }
  echo "ok ${paire#*:}"
done
ant $A resolve generate-provisioning >> /home/build/w/generer.log 2>&1 || { echo "ÉCHEC ZAttrProvisioning"; tail -20 /home/build/w/generer.log; exit 1; }
echo "ok ZAttrProvisioning"
