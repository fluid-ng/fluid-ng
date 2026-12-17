#!/bin/bash
# Construction FOSS complète par zm-build. Usage : zmbuild.sh <essai> [options build.pl supplémentaires]
set -o pipefail
essai="$1"; shift
# Suffix of every Debian version of the build, from sources/revision-zcsng (construire-archives.sh). zm-build,
# zm-pkg-tool and the bundling scripts append it; a build without it would make packages that apt does not
# put in place of Zimbra's or zcsplus's of the same version.
[[ ${ZCSNG_PKG_SUFFIX:-} =~ ^\+zcsng[0-9]+$ ]] || { echo "ZCSNG_PKG_SUFFIX absent ou invalide : +zcsng<n> attendu" >&2; exit 2; }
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
    t=$(git -C "$r" log -1 --format=%ct "zcsng/10.1.21" 2>/dev/null) || continue
    [ -n "$t" ] && [ "$t" -gt "$sde" ] && { sde=$t; sde_repo=$r; }
  done
  if [ "$sde" -gt 0 ]; then
    export SOURCE_DATE_EPOCH="$sde"; echo "SOURCE_DATE_EPOCH=$sde (reproductibilité, mécanisme A)"
  else
    echo "AVERTISSEMENT reproductibilité : SOURCE_DATE_EPOCH non calculé (branches zcsng/10.1.21 introuvables sous /home/build/w/src) — la construction retombe sur l'horloge et N'EST PAS reproductible" >&2
  fi
fi
# Un SOURCE_DATE_EPOCH posé de l'extérieur n'est pas validé par le calcul ci-dessus et partirait tel quel
# dans date, les correctifs amont et les cibles ant. S'il est posé mais n'est pas un entier : arrêt net, une
# fois pour toutes, plutôt que de le laisser produire des octets faux ou une sortie non reproductible en
# silence. (Les correctifs A revalident en défense ; les cibles B ne s'activent que sur un entier.)
if [ -n "${SOURCE_DATE_EPOCH:-}" ] && ! printf '%s' "$SOURCE_DATE_EPOCH" | grep -qE '^[0-9]+$'; then
  echo "reproductibilité : SOURCE_DATE_EPOCH=« $SOURCE_DATE_EPOCH » n'est pas un entier — arrêt" >&2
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
    origin="date de commit la plus récente des sources préparées : $repo, branche zcsng/10.1.21, commit $(git -C "$sde_repo" log -1 --format='%h « %s »' zcsng/10.1.21)"
    todo="donner au patch de sources/$repo/10.1.21 qui fait ce commit une ligne Date: passée (son fichier arbre ne change pas : seul le contenu le fixe), vérifier l'horloge de la machine, ou attendre $(utc "$SOURCE_DATE_EPOCH")"
  else
    origin="posé de l'extérieur"
    todo="le poser à une heure passée, ou ne pas le poser pour qu'il soit calculé depuis les sources"
  fi
  echo "reproductibilité : SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH ($(utc "$SOURCE_DATE_EPOCH")) est dans le futur, l'horloge dit $(utc "$now")." >&2
  echo "  Origine : $origin." >&2
  echo "  dpkg ne ramène à SOURCE_DATE_EPOCH que les dates plus récentes que lui : les fichiers écrits pendant la construction garderaient l'heure de l'horloge, et deux constructions du même arbre différeraient." >&2
  echo "  À faire : $todo. Arrêt." >&2
  exit 2
fi
# Date lisible figée pour le « Generated at » des JSP précompilés (zm-web-client 0002, mécanisme B). Dérivée
# de SOURCE_DATE_EPOCH, donc déterministe. date GNU dans l'image de construction.
if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
  export SDE_DATE_UTC="$(date -u -d "@$SOURCE_DATE_EPOCH" '+%Y-%m-%d %H:%M:%S UTC')"
fi
cd /home/build/w/zm-build
# Dépôts déjà récupérés : ne pas les « mettre à jour ». build.pl y ferait « git checkout <premier tag> »
# sans essayer les suivants, et échouerait sur un dépôt sans tag 10.1.21 (ant-tar-patched).
export ENV_GIT_UPDATE_INCLUDE=${ENV_GIT_UPDATE_INCLUDE:-__aucun__}
# Every Zimbra repository comes from our mirror (static files: no shallow clone, hence full clones).
ZCSNG_GIT_ZIMBRA=${ZCSNG_GIT_ZIMBRA:-https://miroir.eyona.com/git/Zimbra}
# junixsocket is the only build repository NOT under Zimbra (remote gh-ks -> github.com/kohlschutter in
# FOSS_remote_list.pl). Without the override below build.pl clones it from GitHub at every build, GA
# included: against "tout chez nous", a moving tag and a source we do not control while building. We
# point gh-ks at our mirror too, and pin it by the tag's commit (the base-commit of the patched repos
# has no equivalent here since junixsocket is cloned by build.pl, not preparer-sources.sh). The tag
# junixsocket-parent-2.0.4 is from 2014-11-30 -- far past the 8-day supply-chain rule.
ZCSNG_GIT_KS=${ZCSNG_GIT_KS:-https://miroir.eyona.com/git/kohlschutter}
JUNIX_TAG=junixsocket-parent-2.0.4
JUNIX_COMMIT=9c9cd3927a4feaa870bfb6d1e2e84b5d1705fee2
junix_refs=$(git ls-remote "$ZCSNG_GIT_KS/junixsocket.git" "refs/tags/$JUNIX_TAG" "refs/tags/$JUNIX_TAG^{}" 2>/dev/null)
junix_got=$(printf '%s\n' "$junix_refs" | awk '/\^\{\}$/{print $1; f=1; exit} END{if(!f)print c} {c=$1}')
if [ "$junix_got" != "$JUNIX_COMMIT" ]; then
  echo "junixsocket : $ZCSNG_GIT_KS/junixsocket.git tag $JUNIX_TAG -> ${junix_got:-introuvable}, attendu $JUNIX_COMMIT. Le tag a bougé, ou le miroir n'a pas junixsocket (outils/miroir/git.py --isoles kohlschutter/junixsocket). Arrêt." >&2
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
# the GA label, which zimbra-core installs in /opt/zimbra/.zcsng-version for BuildInfo (zm-build 0019).
# zm-launcher is ours for zmmailboxdmgr, which leaves root before it starts mailboxd (CVE-2026-50056).
# Its only 10.1 tag is 10.1.0: sources/zm-launcher/10.1.21 starts from it.
# zm-oauth-social is ours for 0001 (CVE-2026-93631, the callback bound to the session that started it). Its
# last tag is 10.1.16, the one --git-default-tag gave until now, and the base of sources/zm-oauth-social/10.1.21.
# zm-zimlets is ours for 0001 (CVE-2026-137835, the sender's name in the Attach Mail zimlet). Its last 10.1 tag is
# 10.1.13, the one --git-default-tag gave until now, and the base of sources/zm-zimlets/10.1.21.
ENV_CACHE_CLEAR_FLAG=true ./build.pl --ant-options -DskipTests=true \
  --git-default-tag=10.1.21,10.1.20,10.1.19,10.1.18,10.1.17,10.1.16,10.1.15,10.1.14,10.1.13,10.1.12,10.1.11,10.1.10,10.1.9,10.1.8,10.1.7,10.1.6,10.1.5,10.1.4,10.1.3,10.1.2,10.1.1,10.1.0 \
  --build-release-no=10.1.21 --build-type=FOSS --build-release=DAFFODIL --build-release-candidate=GA \
  --build-no=${ZCSNG_BUILD_NO:-1} --build-thirdparty-server=files.zimbra.com --no-interactive \
  --build-hostname=build.zcs-ng.invalid \
  --git-overrides gh-zm.url-prefix="$ZCSNG_GIT_ZIMBRA" \
  --git-overrides gh-ks.url-prefix="$ZCSNG_GIT_KS" \
  --git-overrides zm-mailbox.remote=zcsng --git-overrides zcsng.url-prefix=/home/build/w/src \
  --git-overrides zm-mailbox.branch=zcsng/10.1.21 \
  --git-overrides zm-nginx-conf.remote=zcsng --git-overrides zm-nginx-conf.branch=zcsng/10.1.21 \
  --git-overrides zm-core-utils.remote=zcsng --git-overrides zm-core-utils.branch=zcsng/10.1.21 \
  --git-overrides zm-certificate-manager-store.remote=zcsng --git-overrides zm-certificate-manager-store.branch=zcsng/10.1.21 \
  --git-overrides zm-oauth-social.remote=zcsng --git-overrides zm-oauth-social.branch=zcsng/10.1.21 \
  --git-overrides zm-ldap-utilities.remote=zcsng --git-overrides zm-ldap-utilities.branch=zcsng/10.1.21 \
  --git-overrides zm-db-conf.remote=zcsng --git-overrides zm-db-conf.branch=zcsng/10.1.21 \
  --git-overrides zm-pkg-tool.remote=zcsng --git-overrides zm-pkg-tool.branch=zcsng/10.1.21 \
  --git-overrides zm-postfix.remote=zcsng --git-overrides zm-postfix.branch=zcsng/10.1.21 \
  --git-overrides zm-timezones.remote=zcsng --git-overrides zm-timezones.branch=zcsng/10.1.21 \
  --git-overrides zm-web-client.remote=zcsng --git-overrides zm-web-client.branch=zcsng/10.1.21 \
  --git-overrides zm-admin-console.remote=zcsng --git-overrides zm-admin-console.branch=zcsng/10.1.21 \
  --git-overrides zm-ajax.remote=zcsng --git-overrides zm-ajax.branch=zcsng/10.1.21 \
  --git-overrides zm-admin-ajax.remote=zcsng --git-overrides zm-admin-ajax.branch=zcsng/10.1.21 \
  --git-overrides zm-zcs.remote=zcsng --git-overrides zm-zcs.branch=zcsng/10.1.21 \
  --git-overrides zm-launcher.remote=zcsng --git-overrides zm-launcher.branch=zcsng/10.1.21 \
  --git-overrides zm-zimlets.remote=zcsng --git-overrides zm-zimlets.branch=zcsng/10.1.21 \
  "$@" > /home/build/w/$essai.log 2>&1
rc=$?
tail -25 /home/build/w/$essai.log
echo "FIN rc=$rc"
exit $rc
