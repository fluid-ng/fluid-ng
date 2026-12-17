#!/bin/bash
# Bench of the GA label series: zm-build 0019 and 0042, zm-mailbox 0034 and 0088, zm-zcs 0001, zm-web-client 0003. The
# five packages versioned by epoch must not carry the GA label any more; zimbra-core installs it in
# /opt/zimbra/.fluidng-version, and under its former name in .zcsng-version; BuildInfo takes it from there, the first
# name first (lecture-version.sh plays the two names), and the web client from GetInfo. Offline, in the build image,
# as root:
#
#   container run --rm --arch amd64 --rosetta -u root --tmpfs /banc -v "$S:$S" fluid-ng-build:noble-amd64 \
#       bash etiquette-ga.sh <src> <debs>
#
# <src>  the bare repositories that preparer-sources.sh leaves in <workspace>/src: zm-build, zm-mailbox, zm-zcs and
#        zm-web-client, branch fluid-ng/10.1.21. Its tip is the series. The control of each repository is the commit
#        before its label patch, found on the branch by the patch's subject: the series goes on after it.
# <debs> a directory with the zimbra-common-core-jar and zimbra-common-core-libs packages of any GA: their
#        zimbracommon.jar (LC, ByteUtil), libraries and zimbrastore.jar (the BuildInfo of that GA, for the upgrade).
# [<keep>] optional: a directory where the outputs and logs of the ant steps are copied at the end.
#
# Each check prints "ok" or "FAIL"; the last line counts them. Exit status 0 only if nothing failed.
# The ant steps run the real targets of the repositories (generate-buildinfo, zimbra-jar, settings), with ivy left
# out: the only dependency they need, ant-contrib, comes from the image.
set -u
SRC=$(cd "$1" && pwd); DEBS=$(cd "$2" && pwd)
B=/banc/etiquette-ga; rm -rf "$B"; mkdir -p "$B"
KEEP=${3:-}
if [ -n "$KEEP" ]; then
    mkdir -p "$KEEP" && KEEP=$(cd "$KEEP" && pwd)
    trap 'cp -R "$B/sorties" "$KEEP/" 2>/dev/null; cp "$B"/*.log "$B"/*.out "$B"/*.err "$KEEP/" 2>/dev/null' EXIT
fi
ok=0; ko=0
pass() { echo "ok     $*"; ok=$((ok + 1)); }
fail() { echo "FAIL $*"; ko=$((ko + 1)); }
check() { local what=$1; shift; if "$@" > /dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
fin() { echo "$*" >&2; echo "== $ok ok, $ko FAIL (stopped)"; exit 2; }

for t in ant java javac jjs dpkg-deb unzip git setpriv; do command -v $t > /dev/null || fin "stop: $t missing from the image"; done
[ -f /usr/share/java/ant-contrib.jar ] || fin "stop: /usr/share/java/ant-contrib.jar missing from the image"
# The repositories belong to another user than root: git would refuse them ("dubious ownership").
printf '[safe]\n\tdirectory = *\n[user]\n\tname = banc\n\temail = banc@localhost\n' > "$B/gitconfig"
export GIT_CONFIG_GLOBAL=$B/gitconfig
H=$B/home; mkdir -p "$H/.zcs-deps" && cp /usr/share/java/ant-contrib.jar "$H/.zcs-deps/ant-contrib-1.0b1.jar"

# The subject of the label patch of each repository, as git am leaves it.
declare -A LABEL=(
    [zm-build]="bundling: install the GA number in /opt/zimbra/.zcsng-version"
    [zm-mailbox]="BuildInfo: take the GA number from .zcsng-version, not from the jar"
    [zm-zcs]="ant-global: Implementation-Version without the GA number"
    [zm-web-client]="CLIENT_VERSION: take the GA number from the server, not from the build"
)
# The two trees: essai = the tip of the series, temoin = the commit before the label patch (the base for zm-zcs).
for v in temoin essai; do
    for r in zm-build zm-mailbox zm-zcs zm-web-client; do
        git clone -q "$SRC/$r.git" "$B/$v/$r" 2>/dev/null || fin "stop: clone of $SRC/$r.git"
        tip=origin/fluid-ng/10.1.21
        git -C "$B/$v/$r" rev-parse -q --verify "$tip" > /dev/null || tip=fluid-ng/10.1.21
        ref=$tip
        if [ $v = temoin ]; then
            c=$(git -C "$B/$v/$r" log --format='%H%x09%s' "$tip" | awk -F'\t' -v s="${LABEL[$r]}" '$2 == s { print $1 }')
            [ "$(printf '%s' "$c" | grep -c .)" = 1 ] || fin "stop: $r: not one commit \"${LABEL[$r]}\" on $tip"
            ref=$c~1
        fi
        git -C "$B/$v/$r" checkout -q "$ref" || fin "stop: $r $ref"
    done
    # As build.pl writes them before any ant build (GetBuildInfo): ant-global.xml reads its version from there.
    mkdir -p "$B/$v/zm-build/RE"
    echo 10 > "$B/$v/zm-build/RE/MAJOR"; echo 1 > "$B/$v/zm-build/RE/MINOR"; echo 21_GA > "$B/$v/zm-build/RE/MICRO"
done
for r in zm-build zm-mailbox zm-zcs zm-web-client; do
    c=$(git -C "$B/temoin/$r" rev-parse HEAD)
    echo "$r: control $(git -C "$B/temoin/$r" log -1 --format='%h %s'); series $(git -C "$B/essai/$r" log -1 --format='%h')," \
        "$(git -C "$B/essai/$r" rev-list --count "$c..HEAD") commits after the control"
done

# The properties build.pl gives every ant build (Build in build.pl), for GA number $1.
props() {
    echo "-Dzimbra.buildinfo.version=10.1.21_GA_$1 -Dzimbra.buildinfo.buildnum=$1 -Dzimbra.buildinfo.platform=UBUNTU24_64"
    echo "-Dzimbra.buildinfo.type=FOSS -Dzimbra.buildinfo.release=20261111213443 -Dzimbra.buildinfo.date=20261111213443"
    echo "-Dzimbra.buildinfo.host=build.fluid-ng.invalid -Ddev.home=$H -Dis-production=1 -Ddebug=0"
}
# A project that imports a build file of the repository and replaces only the targets that call ivy, and jar, which
# build-common.xml's publish-local names and which each project defines for itself.
wrapper() {  # <file> <import> <extra targets>
    cat > "$1" <<EOF
<project name="banc" default="generate-buildinfo">
    <import file="$2"/>
    <target name="init-ivy"/>
    <target name="jar"/>
    <target name="resolve">
        <path id="class.path"><pathelement location="/usr/share/java/ant-contrib.jar"/></path>
    </target>
    $3
</project>
EOF
}
O=$B/sorties; mkdir -p "$O"
for v in temoin essai; do
    for n in 99 100; do
        o=$O/$v-$n; mkdir -p "$o"
        # zm-mailbox: BuildInfoGenerated (store/build.xml, generate-buildinfo).
        d=$B/$v/zm-mailbox/banc-store; rm -rf "$d"; mkdir -p "$d"
        wrapper "$d/build.xml" ../store/build.xml ""
        ant -q -f "$d/build.xml" generate-buildinfo $(props $n) > "$o/store.log" 2>&1 || fail "$v GA $n: generate-buildinfo (see $o/store.log)"
        cp "$d/build/buildinfo/com/zimbra/cs/util/BuildInfoGenerated.java" "$d/build/classes/com/zimbra/cs/util/BuildInfoGenerated.class" "$o/" 2>/dev/null
        # zm-mailbox: a jar by build-common.xml's zimbra-jar, as native, client, common, soap and store do.
        d=$B/$v/zm-mailbox/banc-jar; rm -rf "$d"; mkdir -p "$d/build/classes"
        wrapper "$d/build.xml" ../build-common.xml ""
        ant -q -f "$d/build.xml" zimbra-jar -Dimplementation.title="Zimbra Native" $(props $n) > "$o/jar-mailbox.log" 2>&1 \
            || fail "$v GA $n: zimbra-jar of zm-mailbox (see $o/jar-mailbox.log)"
        unzip -p "$d"/build/*.jar META-INF/MANIFEST.MF > "$o/MANIFEST-mailbox.MF" 2>/dev/null
        # zm-zcs: a jar by ant-global.xml's zimbra-jar, as zm-ajax, zm-admin-ajax, zm-taglib and zm-charset do. The
        # project must be a git repository next to zm-zcs (set-dev-version names the jar after its last commit).
        d=$B/$v/banc-zcs; rm -rf "$d"; mkdir -p "$d/build/classes"
        git -C "$d" init -q && git -C "$d" commit -q --allow-empty -m banc --date=@1794429283
        wrapper "$d/build.xml" ../zm-zcs/ant-global.xml ""
        ant -q -f "$d/build.xml" zimbra-jar -Dimplementation.title="Zimbra Charset" $(props $n) > "$o/jar-zcs.log" 2>&1 \
            || fail "$v GA $n: zimbra-jar of ant-global.xml (see $o/jar-zcs.log)"
        unzip -p "$d"/build/*.jar META-INF/MANIFEST.MF > "$o/MANIFEST-zcs.MF" 2>/dev/null
        # zm-web-client: the settings target, which writes @buildVersion@ into ZmSettings.js.
        d=$B/$v/zm-web-client; rm -rf "$d/build"
        wrapper "$d/banc.xml" build.xml '<target name="init"/>'
        ant -q -f "$d/banc.xml" settings $(props $n) > "$o/settings.log" 2>&1 || fail "$v GA $n: settings (see $o/settings.log)"
        cp "$d/build/WebRoot/js/zimbraMail/share/model/ZmSettings.js" "$o/" 2>/dev/null \
            || cp "$(find "$d/build" -name ZmSettings.js | head -1)" "$o/" 2>/dev/null
    done
done

echo "-- 1. Control: the label is there without the series"
check "BuildInfoGenerated.java: VERSION 10.1.21_GA_99" grep -q 'VERSION = "10.1.21_GA_99"' "$O/temoin-99/BuildInfoGenerated.java"
check "zm-mailbox manifest: Implementation-Version 10.1.21_GA_99" grep -qx $'Implementation-Version: 10.1.21_GA_99\r\\?' "$O/temoin-99/MANIFEST-mailbox.MF"
check "ant-global.xml manifest: Implementation-Version 10.1.21_GA_99" grep -q 'Implementation-Version: 10.1.21_GA_99' "$O/temoin-99/MANIFEST-zcs.MF"
check "ZmSettings.js: CLIENT_VERSION 10.1.21_GA_99" grep -q 'defaultValue:"10.1.21_GA_99"' "$O/temoin-99/ZmSettings.js"
for f in BuildInfoGenerated.class MANIFEST-mailbox.MF MANIFEST-zcs.MF ZmSettings.js; do
    check "control, $f: GA 99 and GA 100 differ" bash -c "! cmp -s '$O/temoin-99/$f' '$O/temoin-100/$f'"
done

echo "-- 2. Series: no more label, same bytes from GA 99 to GA 100"
for f in BuildInfoGenerated.java BuildInfoGenerated.class MANIFEST-mailbox.MF MANIFEST-zcs.MF ZmSettings.js; do
    if [ -s "$O/essai-99/$f" ] && cmp -s "$O/essai-99/$f" "$O/essai-100/$f"; then pass "series, $f: identical between GA 99 and GA 100"
    else fail "series, $f: differs between GA 99 and GA 100, or missing"; fi
    # Outside comments: the doc comment of ZmSettings._getClientVersion gives an example of the server's version.
    check "series, $f: no \"_GA_<n>\" outside comments" bash -c "! grep -av '^ *\*' '$O/essai-99/$f' | grep -aq '_GA_[0-9]'"
done
G=$O/essai-99/BuildInfoGenerated.java
check "BuildInfoGenerated: VERSION = \"10.1.21\"" grep -q 'VERSION = "10.1.21";' "$G"
check "BuildInfoGenerated: BUILDNUM = \"\"" grep -q 'BUILDNUM = "";' "$G"
check "BuildInfoGenerated: MAJOR/MINOR/MICRO 10, 1, 21, RELCLASS GA" \
    bash -c "grep -q 'MAJORVERSION = \"10\"' '$G' && grep -q 'MINORVERSION = \"1\"' '$G' && grep -q 'MICROVERSION = \"21\"' '$G' && grep -q 'RELCLASS = \"GA\"' '$G'"
check "BuildInfoGenerated: RELEASE and HOST unchanged" \
    bash -c "grep -q 'RELEASE = \"20261111213443\"' '$G' && grep -q 'HOST = \"build.fluid-ng.invalid\"' '$G'"
for m in mailbox zcs; do
    check "$m manifest: Implementation-Version = Specification-Version = 10.1.21" \
        bash -c "tr -d '\r' < '$O/essai-99/MANIFEST-$m.MF' | grep -qx 'Implementation-Version: 10.1.21' && tr -d '\r' < '$O/essai-99/MANIFEST-$m.MF' | grep -qx 'Specification-Version: 10.1.21'"
done
check "ZmSettings.js: CLIENT_VERSION and BUILD_VERSION are 10.1.21" \
    bash -c "grep -q 'defaultValue:\"10.1.21\"' '$O/essai-99/ZmSettings.js' && grep -q 'ZmSettings.BUILD_VERSION = \"10.1.21\";' '$O/essai-99/ZmSettings.js'"
check "ZmSettings.js: no more @buildVersion@" bash -c "! grep -q '@buildVersion@' '$O/essai-99/ZmSettings.js'"

echo "-- 3. zimbra-core: the .fluidng-version and .zcsng-version files (zm-build 0019, 0042)"
Z=$B/essai/zm-build/instructions/bundling-scripts/zimbra-core.sh
# The block of 0019 and 0042, run as zimbra-core.sh runs it, without set -e: from the zcsngVersion line to the fi that
# follows "cannot write opt/zimbra/.fluidng-version".
awk '/^   zcsngVersion=/ { on = 1 } on { print } on && /cannot write opt\/zimbra\/\.fluidng-version/ { w = 1 }
     w && /^   fi$/ { exit }' "$Z" > "$B/bloc-core.sh"
check "0019 and 0042 block found in zimbra-core.sh (20 lines)" test "$(wc -l < "$B/bloc-core.sh")" -eq 20
core() {  # <releaseNo> <releaseCandidate> <buildNo> [sans-dossier|dossier-fluidng]: the block in a fresh package tree
    rm -rf "$B/pkg"; mkdir -p "$B/pkg/zm-build/corebuild"
    [ "${4:-}" = sans-dossier ] || mkdir -p "$B/pkg/zm-build/corebuild/opt/zimbra"
    # A directory in place of the new file: printf cannot write it.
    if [ "${4:-}" = dossier-fluidng ]; then mkdir "$B/pkg/zm-build/corebuild/opt/zimbra/.fluidng-version"; fi
    (umask 077; releaseNo=$1 releaseCandidate=$2 buildNo=$3 repoDir=$B/pkg currentPackage=corebuild \
        bash -c "$(cat "$B/bloc-core.sh")")
}
core 10.1.21 GA 100 > /dev/null 2>&1; rc=$?
check "10.1.21 GA 100: the block succeeds" test $rc -eq 0
for f in .fluidng-version .zcsng-version; do
    F=$B/pkg/zm-build/corebuild/opt/zimbra/$f
    check "$f holds exactly \"10.1.21_GA_100\\n\"" \
        bash -c "[ \"\$(od -An -c '$F' | tr -s ' ')\" = ' 1 0 . 1 . 2 1 _ G A _ 1 0 0 \\n' ]"
    check "$f is 644 despite a umask 077" test "$(stat -c %a "$F")" = 644
done
# The package as CreateDebianPackage builds it: dpkg-deb --root-owner-group, no conffiles.
P=$B/pkg/zm-build/corebuild; mkdir -p "$P/DEBIAN"
printf 'Package: zimbra-core\nVersion: 10.1.21.GA.100.UBUNTU24.64+zcsng1\nArchitecture: amd64\nMaintainer: banc\nDescription: bench\n' > "$P/DEBIAN/control"
dpkg-deb --root-owner-group -b "$P" "$B/core.deb" > /dev/null 2>&1
for f in fluidng-version zcsng-version; do
    check "in the .deb: -rw-r--r-- root/root ./opt/zimbra/.$f" \
        bash -c "dpkg-deb -c '$B/core.deb' | grep -E '^-rw-r--r-- root/root .* \./opt/zimbra/\.$f$'"
done
check "in the .deb: no conffiles" bash -c "! dpkg-deb -I '$B/core.deb' conffiles"
for bad in "10.1.21 BETA 100" "10.1.21 GA ''" "10.1 GA 100" "10.1.21 GA 10a"; do
    eval "core $bad" > /dev/null 2>&1; rc=$?
    check "zimbra-core.sh stops on \"$bad\"" test $rc -ne 0
done
core 10.1.21 GA 100 sans-dossier > "$B/core.out" 2>&1; rc=$?
check "zimbra-core.sh stops if the file cannot be written" bash -c "[ $rc -ne 0 ] && grep -q 'cannot write' '$B/core.out'"
core 10.1.21 GA 100 dossier-fluidng > "$B/core.out" 2>&1; rc=$?
check "zimbra-core.sh stops if .fluidng-version cannot be written" \
    bash -c "[ $rc -ne 0 ] && grep -q 'cannot write opt/zimbra/.fluidng-version' '$B/core.out'"

echo "-- 4. BuildInfo at run time (real LC, real ByteUtil: the jars of $(basename "$DEBS"))"
J=$B/jars; mkdir -p "$J"
for p in zimbra-common-core-jar zimbra-common-core-libs; do
    deb=$(ls "$DEBS"/${p}_*.deb 2>/dev/null | head -1); [ -n "$deb" ] || fin "stop: $p missing from $DEBS"
    dpkg-deb -x "$deb" "$J/x"
done
L=$J/x/opt/zimbra/lib/jars
mkdir -p "$B/cls" "$B/drv/com/zimbra/cs/util"
cat > "$B/drv/com/zimbra/cs/util/EssaiBuildInfo.java" <<'EOF'
package com.zimbra.cs.util;

public class EssaiBuildInfo {
    public static void main(String[] args) {
        System.out.println("VERSION=" + BuildInfo.VERSION);
        System.out.println("BUILDNUM=" + BuildInfo.BUILDNUM);
        System.out.println("FULL_VERSION=" + BuildInfo.FULL_VERSION);
        // As admin GetVersionInfo builds its version attribute.
        System.out.println("GetVersionInfo=" + BuildInfo.VERSION + "." + BuildInfo.TYPE);
    }
}
EOF
javac -nowarn -source 8 -target 8 -encoding UTF-8 -cp "$L/zimbrastore.jar:$L/zimbracommon.jar" -d "$B/cls" \
    "$B/essai/zm-mailbox/store/src/java/com/zimbra/cs/util/BuildInfo.java" "$O/essai-99/BuildInfoGenerated.java" \
    "$B/drv/com/zimbra/cs/util/EssaiBuildInfo.java" > "$B/javac.log" 2>&1
check "the series BuildInfo.java compiles in Java 8 against zimbracommon.jar" test -f "$B/cls/com/zimbra/cs/util/BuildInfo.class"
# The old BuildInfo of that GA, with only the driver of our own.
mkdir -p "$B/cls-ancien"
javac -nowarn -source 8 -target 8 -cp "$L/zimbrastore.jar" -d "$B/cls-ancien" "$B/drv/com/zimbra/cs/util/EssaiBuildInfo.java" > /dev/null 2>&1
chmod -R a+rX "$B"
mkdir -p /opt/zimbra; echo UBUNTU24_64 > /opt/zimbra/.platform
# The name BuildInfo reads first; the former one, A, is absent unless a case says otherwise.
V=/opt/zimbra/.fluidng-version; A=/opt/zimbra/.zcsng-version
run() {  # <classes dir> [user]: the driver in a new JVM, stdout+stderr in $B/run.out
    local cp="$1:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*"
    if [ -n "${2:-}" ]; then setpriv --reuid="$2" --regid="$2" --clear-groups java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo
    else java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo; fi > "$B/run.out" 2> "$B/run.err"
}
val() { sed -n "s/^$1=//p" "$B/run.out"; }
cas() {  # <name> <expected VERSION> <expected BUILDNUM> <stderr: vide (empty)|message>
    local err_ok=1
    case $4 in
        vide) [ -s "$B/run.err" ] || err_ok=0 ;;
        message) grep -q '^Ignoring ' "$B/run.err" && err_ok=0 ;;
    esac
    if [ "$(val VERSION)" = "$2" ] && [ "$(val BUILDNUM)" = "$3" ] && [ "$(val GetVersionInfo)" = "$2.FOSS" ] && [ $err_ok = 0 ]
    then pass "$1: VERSION=$2 BUILDNUM=${3:-(empty)}, stderr $4"
    else fail "$1: VERSION=$(val VERSION) BUILDNUM=$(val BUILDNUM) GetVersionInfo=$(val GetVersionInfo); stderr: $(head -c 200 "$B/run.err")"; fi
}
rm -f "$V" "$A"; run "$B/cls"; cas "series, no file" 10.1.21 "" vide
printf '10.1.21_GA_99\n' > "$A"; run "$B/cls"; cas "series, .zcsng-version alone (the fallback)" 10.1.21_GA_99 99 vide
rm -f "$A"
printf '10.1.21_GA_100\n' > "$V"; run "$B/cls"; cas "series, file 10.1.21_GA_100" 10.1.21_GA_100 100 vide
check "FULL_VERSION starts with 10.1.21_GA_100 and ends with FOSS" bash -c "grep -qx 'FULL_VERSION=10.1.21_GA_100 20261111213443 [0-9-]* FOSS' '$B/run.out'"
f100=$(val FULL_VERSION)
printf '10.1.21_GA_101\n' > "$V"; run "$B/cls"
check "FULL_VERSION (refresh block) changes from GA 100 to GA 101: the client offers to reload" test "$(val FULL_VERSION)" != "$f100"
printf '10.1.21_GA_100' > "$V"; run "$B/cls"; cas "series, no end of line" 10.1.21_GA_100 100 vide
d52=$(printf '%052d' 7); printf '10.1.21_GA_%s\n' "$d52" > "$V"; run "$B/cls"; cas "series, exactly 64 bytes" "10.1.21_GA_$d52" "$d52" vide
printf '10.1.21_GA_%s\n' "${d52}1" > "$V"; run "$B/cls"; cas "series, 65 bytes" 10.1.21 "" message
for bad in '10.1.21_GA_100\n\n' '10.1.21_GA_100\r\n' ' 10.1.21_GA_100\n' '10.1.21_GA_\n' '10.1.22_GA_100\n' \
           '10.1.21_BETA_100\n' '10.1.21_GA_100 FOSS\n' '\n' ''; do
    printf "$bad" > "$V"; run "$B/cls"; cas "series, file '$bad'" 10.1.21 "" message
done
rm -f "$V"; mkdir "$V"; run "$B/cls"; cas "series, a directory in place of the file" 10.1.21 "" message; rmdir "$V"
printf '10.1.21_GA_100\n' > "$V"; chmod 000 "$V"; run "$B/cls" 65534; cas "series, unreadable file (user nobody)" 10.1.21 "" message; chmod 644 "$V"
check "BuildInfo.main runs (Version and Full Version lines)" bash -c "java -cp '$B/cls:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*' com.zimbra.cs.util.BuildInfo 2>/dev/null | grep -q '^Version: 10.1.21_GA_100$'"

echo "-- 5. The upgrade window: old jar and new file, new jar and no file yet"
old=$(unzip -p "$L/zimbrastore.jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Implementation-Version: //p')
printf '10.1.21_GA_100\n' > "$V"; run "$B/cls-ancien"; cas "old zimbrastore.jar ($old), new file" "$old" "${old##*_}" vide
rm -f "$V" "$A"; run "$B/cls"; cas "new jar, files not yet in place" 10.1.21 "" vide

echo "-- 6. Web client: CLIENT_VERSION taken from GetInfo (ZmSettings._getClientVersion, by jjs)"
W=$O/essai-99/ZmSettings.js
{
    echo 'var ZmSettings = function() {};'
    sed -n '/^ZmSettings.BUILD_VERSION = /p' "$W"
    sed -n '/^ZmSettings.prototype._getClientVersion = function/,/^};/p' "$W"
    cat <<'EOF'
var s = new ZmSettings(), n = 0, bad = 0;
function t(name, input, want) {
    var got = s._getClientVersion(input);
    n++; if (got !== want) { bad++; print("FAIL " + name + " : " + got + ", expected " + want); }
    else print("ok     " + name + " -> " + got);
}
t("GetInfo of a GA", "10.1.21_GA_100 20261111213443 20261111-2134 FOSS", "10.1.21_GA_100");
t("version alone", "10.1.21_GA_100", "10.1.21_GA_100");
t("server without file (jar alone)", "10.1.21 20261111213443 20261111-2134 FOSS", null);
t("another version than the client's", "10.1.22_GA_5 20261111213443 20261111-2134 FOSS", null);
t("number missing", "10.1.21_GA_ 20261111213443", null);
t("number followed by something else", "10.1.21_GA_100x 20261111213443", null);
t("another version class", "10.1.21_BETA_3 20261111213443", null);
t("version missing", undefined, null);
t("version that is not a string", 10, null);
ZmSettings.BUILD_VERSION = "@buildVersion@";
t("development build (@buildVersion@)", "10.1.21_GA_100 20261111213443", null);
print("JS " + (n - bad) + "/" + n);
EOF
} > "$B/client.js"
jjs "$B/client.js" > "$B/client.out" 2>&1
cat "$B/client.out" | sed -n '/^ok\|^FAIL/p'
check "jjs: the 10 client cases" grep -qx 'JS 10/10' "$B/client.out"
check "setUserSettings takes CLIENT_VERSION from info.version" grep -q 'ZmSetting.CLIENT_VERSION, *this._getClientVersion(info.version),' "$W"
check "setUserSettings runs before new ZmRequestMgr (ZmZimbraMail)" bash -c "
    zm='$B/essai/zm-web-client/WebRoot/js/zimbraMail/core/ZmZimbraMail.js'
    a=\$(grep -n 'this._initializeSettings(params);' \"\$zm\" | head -1 | cut -d: -f1)
    b=\$(grep -n 'this._requestMgr = new ZmRequestMgr(this);' \"\$zm\" | head -1 | cut -d: -f1)
    [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ]"

echo "== $ok ok, $ko FAIL"
[ $ko -eq 0 ]
