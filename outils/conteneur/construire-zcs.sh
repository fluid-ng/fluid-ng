#!/bin/bash
# Full FOSS build by zm-build. Usage: zmbuild.sh <run> [extra build.pl options]
set -o pipefail
essai="$1"; shift
# Suffix of every Debian version of the build, from sources/revision-zcsng (construire-archives.sh). zm-build,
# zm-pkg-tool and the bundling scripts append it; a build without it would make packages that apt does not
# put in place of Zimbra's or zcsplus's of the same version.
[[ ${ZCSNG_PKG_SUFFIX:-} =~ ^\+zcsng[0-9]+$ ]] || { echo "ZCSNG_PKG_SUFFIX missing or invalid: +zcsng<n> expected" >&2; exit 2; }
export ZCSNG_PKG_SUFFIX
C=/home/build/w/cache
mkdir -p $C/ivy2/cache $C/zcs-deps $C/ant/lib $C/m2
ln -sfn $C/ivy2 ~/.ivy2; ln -sfn $C/zcs-deps ~/.zcs-deps; ln -sfn $C/ant ~/.ant; ln -sfn $C/m2 ~/.m2
git config --global --add safe.directory "*"
git config --global user.name zcs-ng; git config --global user.email zcs-ng@localhost
export JAVA_HOME=$(ls -d /usr/lib/jvm/java-8-openjdk-* | head -n 1); export PATH=$JAVA_HOME/bin:$PATH
# zcs-ng (reproducibility, mechanism A): a fixed build date from the SOURCE, not the wall clock, so two
# builds of the same tree give the same bytes. We take the newest committer date among the prepared source
# branches — deterministic, since preparer-sources.sh applies the patches with --committer-date-is-author-date.
# dpkg-buildpackage clamps tar member mtimes to SOURCE_DATE_EPOCH, and our zm-pkg-tool patch dates the Debian
# changelog from it. jar/war internal entry timestamps ARE normalized by strip-nondeterminism: dh runs it
# during dpkg-buildpackage, and our cache-buster (zm-web-client / zm-admin-console 0001) runs the same
# normalizer (the File::StripNondeterminism library dh uses, not the separate strip-nondeterminism binary,
# which is not installed) first, before hashing, so the fingerprint covers the packaged bytes. Precompiled
# JSP (Jasper embeds the JSP/tag/tld mtimes and the zm-taglib jar entry times as _jspx_dependants, plus a
# "Generated at" comment) is pinned to SOURCE_DATE_EPOCH by zm-web-client 0002 (mechanism B); SDE_DATE_UTC
# below is the fixed date that patch writes in place of "Generated at".
if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
  sde=0; sde_repo=
  for r in /home/build/w/src/*.git; do
    t=$(git -C "$r" log -1 --format=%ct "fluid-ng/10.1.21" 2>/dev/null) || continue
    [ -n "$t" ] && [ "$t" -gt "$sde" ] && { sde=$t; sde_repo=$r; }
  done
  if [ "$sde" -gt 0 ]; then
    export SOURCE_DATE_EPOCH="$sde"; echo "SOURCE_DATE_EPOCH=$sde (reproducibility, mechanism A)"
  else
    echo "WARNING reproducibility: SOURCE_DATE_EPOCH not computed (fluid-ng/10.1.21 branches not found under /home/build/w/src) -- the build falls back on the clock and is NOT reproducible" >&2
  fi
fi
# A SOURCE_DATE_EPOCH set from outside is not validated by the computation above and would go as is
# into date, the upstream patches and the ant targets. If it is set but not an integer: stop at once, for
# good, rather than let it produce wrong bytes or a non reproducible output in silence. (The A patches
# revalidate as a defense; the B targets only activate on an integer.)
if [ -n "${SOURCE_DATE_EPOCH:-}" ] && ! printf '%s' "$SOURCE_DATE_EPOCH" | grep -qE '^[0-9]+$'; then
  echo "reproducibility: SOURCE_DATE_EPOCH='$SOURCE_DATE_EPOCH' is not an integer -- stopping" >&2
  exit 2
fi
# zcs-ng (reproducibility): SOURCE_DATE_EPOCH must not be in the future. dpkg only clamps the tar mtimes that are
# NEWER than it: with a date still to come, every file the build writes keeps its wall clock mtime, and two builds
# of the same tree differ. Computed above, it is the newest committer date of the prepared branches, that is the
# Date: line of a patch (git am --committer-date-is-author-date), which can be written by hand ahead of the clock.
# Refused, naming the repository and the commit that carry it.
now=$(date +%s)
if [ -n "${SOURCE_DATE_EPOCH:-}" ] && [ "$SOURCE_DATE_EPOCH" -gt "$now" ]; then
  utc() { date -u -d "@$1" '+%Y-%m-%d %H:%M:%S UTC'; }
  if [ -n "${sde_repo:-}" ]; then
    repo=$(basename "$sde_repo" .git)
    origin="newest commit date of the prepared sources: $repo, branch fluid-ng/10.1.21, commit $(git -C "$sde_repo" log -1 --format='%h "%s"' fluid-ng/10.1.21)"
    todo="give the patch of sources/$repo/10.1.21 that makes this commit a past Date: line (its tree file does not change: only the content sets it), check the machine clock, or wait until $(utc "$SOURCE_DATE_EPOCH")"
  else
    origin="set from outside"
    todo="set it to a past time, or leave it unset so that it is computed from the sources"
  fi
  echo "reproducibility: SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH ($(utc "$SOURCE_DATE_EPOCH")) is in the future, the clock says $(utc "$now")." >&2
  echo "  Origin: $origin." >&2
  echo "  dpkg only clamps to SOURCE_DATE_EPOCH the dates newer than it: files written during the build would keep the clock time, and two builds of the same tree would differ." >&2
  echo "  To do: $todo. Stopping." >&2
  exit 2
fi
# Fixed readable date for the "Generated at" of the precompiled JSP (zm-web-client 0002, mechanism B). Derived
# from SOURCE_DATE_EPOCH, hence deterministic. GNU date in the build image.
if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
  export SDE_DATE_UTC="$(date -u -d "@$SOURCE_DATE_EPOCH" '+%Y-%m-%d %H:%M:%S UTC')"
fi
cd /home/build/w/zm-build
# Repositories already fetched: do not "update" them. build.pl would run "git checkout <first tag>" there
# without trying the next ones, and would fail on a repository without a 10.1.21 tag (ant-tar-patched).
export ENV_GIT_UPDATE_INCLUDE=${ENV_GIT_UPDATE_INCLUDE:-__aucun__}
# FLUIDNG_GIT_ZIMBRA, FLUIDNG_GIT_KS and FLUIDNG_BUILD_NO were named ZCSNG_GIT_ZIMBRA, ZCSNG_GIT_KS and ZCSNG_BUILD_NO
# before the renaming: the former name is read when the new one is not set, with a notice, until the next complete
# build (construire-archives.sh gives the new names).
for ancien in ZCSNG_GIT_ZIMBRA ZCSNG_GIT_KS ZCSNG_BUILD_NO; do
  neuf=FLUIDNG_${ancien#*_}
  if [ -z "${!neuf:-}" ] && [ -n "${!ancien:-}" ]; then
    printf -v "$neuf" '%s' "${!ancien}"
    echo "$ancien: former name, read as $neuf" >&2
  fi
done
# zm-web-client 0027 reads the archive number in ZCSNG_BUILD_NO, the name the patches of the series keep (as
# ZCSNG_PKG_SUFFIX): given from FLUIDNG_BUILD_NO, the number build.pl is given below (a missing one stops the build of
# zimbra-mbox-webclient-war, seen on the first build of archive 2447).
export ZCSNG_BUILD_NO=${FLUIDNG_BUILD_NO:-1}
# Every Zimbra repository comes from our mirror (static files: no shallow clone, hence full clones).
FLUIDNG_GIT_ZIMBRA=${FLUIDNG_GIT_ZIMBRA:-https://miroir.eyona.com/git/Zimbra}
# junixsocket is the only build repository NOT under Zimbra (remote gh-ks -> github.com/kohlschutter in
# FOSS_remote_list.pl). Without the override below build.pl clones it from GitHub at every build, GA
# included: against "everything in-house", a moving tag and a source we do not control while building. We
# point gh-ks at our mirror too, and pin it by the tag's commit (the base-commit of the patched repos
# has no equivalent here since junixsocket is cloned by build.pl, not preparer-sources.sh). The tag
# junixsocket-parent-2.0.4 is from 2014-11-30 -- far past the 8-day supply-chain rule.
FLUIDNG_GIT_KS=${FLUIDNG_GIT_KS:-https://miroir.eyona.com/git/kohlschutter}
JUNIX_TAG=junixsocket-parent-2.0.4
JUNIX_COMMIT=9c9cd3927a4feaa870bfb6d1e2e84b5d1705fee2
junix_refs=$(git ls-remote "$FLUIDNG_GIT_KS/junixsocket.git" "refs/tags/$JUNIX_TAG" "refs/tags/$JUNIX_TAG^{}" 2>/dev/null)
junix_got=$(printf '%s\n' "$junix_refs" | awk '/\^\{\}$/{print $1; f=1; exit} END{if(!f)print c} {c=$1}')
if [ "$junix_got" != "$JUNIX_COMMIT" ]; then
  echo "junixsocket : $FLUIDNG_GIT_KS/junixsocket.git tag $JUNIX_TAG -> ${junix_got:-not found}, expected $JUNIX_COMMIT. The tag moved, or the mirror does not have junixsocket (outils/miroir/git.py --isoles kohlschutter/junixsocket). Stopping." >&2
  exit 2
fi
export ENV_GIT_FULL_CLONE=1
# zcs-ng (reproducibility): by default build.pl takes the name of the build machine (Net::Domain::hostfqdn) and
# writes it into zimbrastore.jar (BuildInfoGenerated) and into five files of zimbra-ldap (zimbra.ldif,
# zimbra.schema and three LDIF of default entries), so two machines built different bytes from the same tree.
# --build-hostname gives a fixed name instead, in the reserved .invalid domain (RFC 2606), which resolves nowhere.
# zm-ajax and zm-admin-ajax are ours (sources/<repo>/10.1.21) for their image merger: the sprites, their offsets
# and the order of the CSS rules came from the order in which the file system listed each directory.
# zm-zcs is ours for ant-global.xml: like zm-mailbox, it writes <major>.<minor>.<micro> in the jar manifests, not
# the GA label, which zimbra-core installs in /opt/zimbra/.fluidng-version for BuildInfo; .zcsng-version, its name
# from before the renaming, is read as a fallback (zm-build 0019 and 0042, zm-mailbox 0034 and 0088).
# zm-launcher is ours for zmmailboxdmgr, which leaves root before it starts mailboxd (CVE-2026-50056).
# Its only 10.1 tag is 10.1.0: sources/zm-launcher/10.1.21 starts from it.
# zm-oauth-social is ours for 0001 (CVE-2026-93631, the callback bound to the session that started it). Its
# last tag is 10.1.16, the one --git-default-tag gave until now, and the base of sources/zm-oauth-social/10.1.21.
# zm-zimlets is ours for 0001 (CVE-2026-137835, the sender's name in the Attach Mail zimlet). Its last 10.1 tag is
# 10.1.13, the one --git-default-tag gave until now, and the base of sources/zm-zimlets/10.1.21.
# zm-jython is ours for 0001 (R1: zmconfigd forgets a service taken out of LDAP). Its last 10.1 tag is 10.1.10, the
# one --git-default-tag gave until now, and the base of sources/zm-jython/10.1.21.
# zm-mta is ours for 0001 (R3: the recipient list does not call the policy service). Its last 10.1
# tag is 10.1.10, the one --git-default-tag gave until now, and the base of sources/zm-mta/10.1.21.
ENV_CACHE_CLEAR_FLAG=true ./build.pl --ant-options -DskipTests=true \
  --git-default-tag=10.1.21,10.1.20,10.1.19,10.1.18,10.1.17,10.1.16,10.1.15,10.1.14,10.1.13,10.1.12,10.1.11,10.1.10,10.1.9,10.1.8,10.1.7,10.1.6,10.1.5,10.1.4,10.1.3,10.1.2,10.1.1,10.1.0 \
  --build-release-no=10.1.21 --build-type=FOSS --build-release=DAFFODIL --build-release-candidate=GA \
  --build-no=${FLUIDNG_BUILD_NO:-1} --build-thirdparty-server=files.zimbra.com --no-interactive \
  --build-hostname=build.fluid-ng.invalid \
  --git-overrides gh-zm.url-prefix="$FLUIDNG_GIT_ZIMBRA" \
  --git-overrides gh-ks.url-prefix="$FLUIDNG_GIT_KS" \
  --git-overrides zm-mailbox.remote=fluid-ng --git-overrides fluid-ng.url-prefix=/home/build/w/src \
  --git-overrides zm-mailbox.branch=fluid-ng/10.1.21 \
  --git-overrides zm-nginx-conf.remote=fluid-ng --git-overrides zm-nginx-conf.branch=fluid-ng/10.1.21 \
  --git-overrides zm-core-utils.remote=fluid-ng --git-overrides zm-core-utils.branch=fluid-ng/10.1.21 \
  --git-overrides zm-certificate-manager-store.remote=fluid-ng --git-overrides zm-certificate-manager-store.branch=fluid-ng/10.1.21 \
  --git-overrides zm-oauth-social.remote=fluid-ng --git-overrides zm-oauth-social.branch=fluid-ng/10.1.21 \
  --git-overrides zm-ldap-utilities.remote=fluid-ng --git-overrides zm-ldap-utilities.branch=fluid-ng/10.1.21 \
  --git-overrides zm-db-conf.remote=fluid-ng --git-overrides zm-db-conf.branch=fluid-ng/10.1.21 \
  --git-overrides zm-pkg-tool.remote=fluid-ng --git-overrides zm-pkg-tool.branch=fluid-ng/10.1.21 \
  --git-overrides zm-postfix.remote=fluid-ng --git-overrides zm-postfix.branch=fluid-ng/10.1.21 \
  --git-overrides zm-timezones.remote=fluid-ng --git-overrides zm-timezones.branch=fluid-ng/10.1.21 \
  --git-overrides zm-web-client.remote=fluid-ng --git-overrides zm-web-client.branch=fluid-ng/10.1.21 \
  --git-overrides zm-admin-console.remote=fluid-ng --git-overrides zm-admin-console.branch=fluid-ng/10.1.21 \
  --git-overrides zm-ajax.remote=fluid-ng --git-overrides zm-ajax.branch=fluid-ng/10.1.21 \
  --git-overrides zm-admin-ajax.remote=fluid-ng --git-overrides zm-admin-ajax.branch=fluid-ng/10.1.21 \
  --git-overrides zm-zcs.remote=fluid-ng --git-overrides zm-zcs.branch=fluid-ng/10.1.21 \
  --git-overrides zm-launcher.remote=fluid-ng --git-overrides zm-launcher.branch=fluid-ng/10.1.21 \
  --git-overrides zm-zimlets.remote=fluid-ng --git-overrides zm-zimlets.branch=fluid-ng/10.1.21 \
  --git-overrides zm-jython.remote=fluid-ng --git-overrides zm-jython.branch=fluid-ng/10.1.21 \
  --git-overrides zm-mta.remote=fluid-ng --git-overrides zm-mta.branch=fluid-ng/10.1.21 \
  --git-overrides zm-zcs-lib.remote=fluid-ng --git-overrides zm-zcs-lib.branch=fluid-ng/10.1.21 \
  "$@" > /home/build/w/$essai.log 2>&1
rc=$?
tail -25 /home/build/w/$essai.log
echo "FIN rc=$rc"
exit $rc
