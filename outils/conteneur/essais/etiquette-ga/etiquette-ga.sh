#!/bin/bash
# Bench of the GA label series: zm-build 0019, zm-mailbox 0034, zm-zcs 0001, zm-web-client 0003. The five packages
# versioned by epoch must not carry the GA label any more; zimbra-core installs it in /opt/zimbra/.zcsng-version and
# BuildInfo and the web client take it from there. Offline, in the build image, as root:
#
#   container run --rm --arch amd64 --rosetta -u root --tmpfs /banc -v "$S:$S" zcsng-build:noble-amd64 \
#       bash etiquette-ga.sh <src> <debs>
#
# <src>  the bare repositories that preparer-sources.sh leaves in <workspace>/src: zm-build, zm-mailbox, zm-zcs and
#        zm-web-client, branch zcsng/10.1.21. Its tip is the series; the commit before it is the witness.
# <debs> a directory with the zimbra-common-core-jar and zimbra-common-core-libs packages of any GA: their
#        zimbracommon.jar (LC, ByteUtil), libraries and zimbrastore.jar (the BuildInfo of that GA, for the upgrade).
# [<keep>] optional: a directory where the outputs and logs of the ant steps are copied at the end.
#
# Each check prints "ok" or "ÉCHEC"; the last line counts them. Exit status 0 only if nothing failed.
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
fail() { echo "ÉCHEC  $*"; ko=$((ko + 1)); }
check() { local what=$1; shift; if "$@" > /dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
fin() { echo "$*" >&2; echo "== $ok ok, $ko ÉCHEC (arrêt)"; exit 2; }

for t in ant java javac jjs dpkg-deb unzip git setpriv; do command -v $t > /dev/null || fin "arrêt : $t absent de l'image"; done
[ -f /usr/share/java/ant-contrib.jar ] || fin "arrêt : /usr/share/java/ant-contrib.jar absent de l'image"
# The repositories belong to another user than root: git would refuse them ("dubious ownership").
printf '[safe]\n\tdirectory = *\n[user]\n\tname = banc\n\temail = banc@localhost\n' > "$B/gitconfig"
export GIT_CONFIG_GLOBAL=$B/gitconfig
H=$B/home; mkdir -p "$H/.zcs-deps" && cp /usr/share/java/ant-contrib.jar "$H/.zcs-deps/ant-contrib-1.0b1.jar"

# The two trees: essai = the series, temoin = the commit before our patch (the base for zm-zcs).
for v in temoin essai; do
    for r in zm-build zm-mailbox zm-zcs zm-web-client; do
        git clone -q "$SRC/$r.git" "$B/$v/$r" 2>/dev/null || fin "arrêt : clone de $SRC/$r.git"
        ref=zcsng/10.1.21; [ $v = temoin ] && ref=zcsng/10.1.21~1
        git -C "$B/$v/$r" checkout -q "origin/$ref" 2>/dev/null || git -C "$B/$v/$r" checkout -q "$ref" || fin "arrêt : $r $ref"
    done
    # As build.pl writes them before any ant build (GetBuildInfo): ant-global.xml reads its version from there.
    mkdir -p "$B/$v/zm-build/RE"
    echo 10 > "$B/$v/zm-build/RE/MAJOR"; echo 1 > "$B/$v/zm-build/RE/MINOR"; echo 21_GA > "$B/$v/zm-build/RE/MICRO"
done
for r in zm-build zm-mailbox zm-zcs zm-web-client; do
    echo "$r : $(git -C "$B/essai/$r" diff --stat HEAD~1 | tail -1)"
done

# The properties build.pl gives every ant build (Build in build.pl), for GA number $1.
props() {
    echo "-Dzimbra.buildinfo.version=10.1.21_GA_$1 -Dzimbra.buildinfo.buildnum=$1 -Dzimbra.buildinfo.platform=UBUNTU24_64"
    echo "-Dzimbra.buildinfo.type=FOSS -Dzimbra.buildinfo.release=20261111213443 -Dzimbra.buildinfo.date=20261111213443"
    echo "-Dzimbra.buildinfo.host=build.zcs-ng.invalid -Ddev.home=$H -Dis-production=1 -Ddebug=0"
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
        ant -q -f "$d/build.xml" generate-buildinfo $(props $n) > "$o/store.log" 2>&1 || fail "$v GA $n : generate-buildinfo (voir $o/store.log)"
        cp "$d/build/buildinfo/com/zimbra/cs/util/BuildInfoGenerated.java" "$d/build/classes/com/zimbra/cs/util/BuildInfoGenerated.class" "$o/" 2>/dev/null
        # zm-mailbox: a jar by build-common.xml's zimbra-jar, as native, client, common, soap and store do.
        d=$B/$v/zm-mailbox/banc-jar; rm -rf "$d"; mkdir -p "$d/build/classes"
        wrapper "$d/build.xml" ../build-common.xml ""
        ant -q -f "$d/build.xml" zimbra-jar -Dimplementation.title="Zimbra Native" $(props $n) > "$o/jar-mailbox.log" 2>&1 \
            || fail "$v GA $n : zimbra-jar de zm-mailbox (voir $o/jar-mailbox.log)"
        unzip -p "$d"/build/*.jar META-INF/MANIFEST.MF > "$o/MANIFEST-mailbox.MF" 2>/dev/null
        # zm-zcs: a jar by ant-global.xml's zimbra-jar, as zm-ajax, zm-admin-ajax, zm-taglib and zm-charset do. The
        # project must be a git repository next to zm-zcs (set-dev-version names the jar after its last commit).
        d=$B/$v/banc-zcs; rm -rf "$d"; mkdir -p "$d/build/classes"
        git -C "$d" init -q && git -C "$d" commit -q --allow-empty -m banc --date=@1794429283
        wrapper "$d/build.xml" ../zm-zcs/ant-global.xml ""
        ant -q -f "$d/build.xml" zimbra-jar -Dimplementation.title="Zimbra Charset" $(props $n) > "$o/jar-zcs.log" 2>&1 \
            || fail "$v GA $n : zimbra-jar d'ant-global.xml (voir $o/jar-zcs.log)"
        unzip -p "$d"/build/*.jar META-INF/MANIFEST.MF > "$o/MANIFEST-zcs.MF" 2>/dev/null
        # zm-web-client: the settings target, which writes @buildVersion@ into ZmSettings.js.
        d=$B/$v/zm-web-client; rm -rf "$d/build"
        wrapper "$d/banc.xml" build.xml '<target name="init"/>'
        ant -q -f "$d/banc.xml" settings $(props $n) > "$o/settings.log" 2>&1 || fail "$v GA $n : settings (voir $o/settings.log)"
        cp "$d/build/WebRoot/js/zimbraMail/share/model/ZmSettings.js" "$o/" 2>/dev/null \
            || cp "$(find "$d/build" -name ZmSettings.js | head -1)" "$o/" 2>/dev/null
    done
done

echo "-- 1. Témoin : l'étiquette est bien là sans la série"
check "BuildInfoGenerated.java : VERSION 10.1.21_GA_99" grep -q 'VERSION = "10.1.21_GA_99"' "$O/temoin-99/BuildInfoGenerated.java"
check "manifeste de zm-mailbox : Implementation-Version 10.1.21_GA_99" grep -qx $'Implementation-Version: 10.1.21_GA_99\r\\?' "$O/temoin-99/MANIFEST-mailbox.MF"
check "manifeste d'ant-global.xml : Implementation-Version 10.1.21_GA_99" grep -q 'Implementation-Version: 10.1.21_GA_99' "$O/temoin-99/MANIFEST-zcs.MF"
check "ZmSettings.js : CLIENT_VERSION 10.1.21_GA_99" grep -q 'defaultValue:"10.1.21_GA_99"' "$O/temoin-99/ZmSettings.js"
for f in BuildInfoGenerated.class MANIFEST-mailbox.MF MANIFEST-zcs.MF ZmSettings.js; do
    check "témoin, $f : GA 99 et GA 100 diffèrent" bash -c "! cmp -s '$O/temoin-99/$f' '$O/temoin-100/$f'"
done

echo "-- 2. Série : plus d'étiquette, mêmes octets de la GA 99 à la GA 100"
for f in BuildInfoGenerated.java BuildInfoGenerated.class MANIFEST-mailbox.MF MANIFEST-zcs.MF ZmSettings.js; do
    if [ -s "$O/essai-99/$f" ] && cmp -s "$O/essai-99/$f" "$O/essai-100/$f"; then pass "série, $f : identique entre GA 99 et GA 100"
    else fail "série, $f : diffère entre GA 99 et GA 100, ou absent"; fi
    # Outside comments: the doc comment of ZmSettings._getClientVersion gives an example of the server's version.
    check "série, $f : aucun « _GA_<n> » hors commentaires" bash -c "! grep -av '^ *\*' '$O/essai-99/$f' | grep -aq '_GA_[0-9]'"
done
G=$O/essai-99/BuildInfoGenerated.java
check "BuildInfoGenerated : VERSION = \"10.1.21\"" grep -q 'VERSION = "10.1.21";' "$G"
check "BuildInfoGenerated : BUILDNUM = \"\"" grep -q 'BUILDNUM = "";' "$G"
check "BuildInfoGenerated : MAJOR/MINOR/MICRO 10, 1, 21, RELCLASS GA" \
    bash -c "grep -q 'MAJORVERSION = \"10\"' '$G' && grep -q 'MINORVERSION = \"1\"' '$G' && grep -q 'MICROVERSION = \"21\"' '$G' && grep -q 'RELCLASS = \"GA\"' '$G'"
check "BuildInfoGenerated : RELEASE et HOST inchangés" \
    bash -c "grep -q 'RELEASE = \"20261111213443\"' '$G' && grep -q 'HOST = \"build.zcs-ng.invalid\"' '$G'"
for m in mailbox zcs; do
    check "manifeste $m : Implementation-Version = Specification-Version = 10.1.21" \
        bash -c "tr -d '\r' < '$O/essai-99/MANIFEST-$m.MF' | grep -qx 'Implementation-Version: 10.1.21' && tr -d '\r' < '$O/essai-99/MANIFEST-$m.MF' | grep -qx 'Specification-Version: 10.1.21'"
done
check "ZmSettings.js : CLIENT_VERSION et BUILD_VERSION valent 10.1.21" \
    bash -c "grep -q 'defaultValue:\"10.1.21\"' '$O/essai-99/ZmSettings.js' && grep -q 'ZmSettings.BUILD_VERSION = \"10.1.21\";' '$O/essai-99/ZmSettings.js'"
check "ZmSettings.js : plus aucun @buildVersion@" bash -c "! grep -q '@buildVersion@' '$O/essai-99/ZmSettings.js'"

echo "-- 3. zimbra-core : le fichier .zcsng-version (zm-build 0019)"
Z=$B/essai/zm-build/instructions/bundling-scripts/zimbra-core.sh
# The block of 0019, run as zimbra-core.sh runs it, without set -e: from the zcsngVersion line to the fi that
# follows « cannot write ».
awk '/^   zcsngVersion=/ { on = 1 } on { print } on && /cannot write/ { w = 1 } w && /^   fi$/ { exit }' "$Z" > "$B/bloc-0019.sh"
check "bloc de 0019 trouvé dans zimbra-core.sh (12 lignes)" test "$(wc -l < "$B/bloc-0019.sh")" -eq 12
core() {  # <releaseNo> <releaseCandidate> <buildNo> [sans-dossier]: the block in a fresh package tree, its status
    rm -rf "$B/pkg"; mkdir -p "$B/pkg/zm-build/corebuild"
    [ "${4:-}" = sans-dossier ] || mkdir -p "$B/pkg/zm-build/corebuild/opt/zimbra"
    (umask 077; releaseNo=$1 releaseCandidate=$2 buildNo=$3 repoDir=$B/pkg currentPackage=corebuild \
        bash -c "$(cat "$B/bloc-0019.sh")")
}
core 10.1.21 GA 100 > /dev/null 2>&1; rc=$?
F=$B/pkg/zm-build/corebuild/opt/zimbra/.zcsng-version
check "10.1.21 GA 100 : le bloc réussit" test $rc -eq 0
check "le fichier contient exactement « 10.1.21_GA_100\\n »" bash -c "[ \"\$(od -An -c '$F' | tr -s ' ')\" = ' 1 0 . 1 . 2 1 _ G A _ 1 0 0 \\n' ]"
check "le fichier est en 644 malgré un umask 077" test "$(stat -c %a "$F")" = 644
# The package as CreateDebianPackage builds it: dpkg-deb --root-owner-group, no conffiles.
P=$B/pkg/zm-build/corebuild; mkdir -p "$P/DEBIAN"
printf 'Package: zimbra-core\nVersion: 10.1.21.GA.100.UBUNTU24.64+zcsng1\nArchitecture: amd64\nMaintainer: banc\nDescription: banc\n' > "$P/DEBIAN/control"
dpkg-deb --root-owner-group -b "$P" "$B/core.deb" > /dev/null 2>&1
check "dans le .deb : -rw-r--r-- root/root ./opt/zimbra/.zcsng-version" \
    bash -c "dpkg-deb -c '$B/core.deb' | grep -E '^-rw-r--r-- root/root .* \./opt/zimbra/\.zcsng-version$'"
check "dans le .deb : pas de conffiles" bash -c "! dpkg-deb -I '$B/core.deb' conffiles"
for bad in "10.1.21 BETA 100" "10.1.21 GA ''" "10.1 GA 100" "10.1.21 GA 10a"; do
    eval "core $bad" > /dev/null 2>&1; rc=$?
    check "zimbra-core.sh s'arrête sur « $bad »" test $rc -ne 0
done
core 10.1.21 GA 100 sans-dossier > "$B/core.out" 2>&1; rc=$?
check "zimbra-core.sh s'arrête si le fichier ne peut être écrit" bash -c "[ $rc -ne 0 ] && grep -q 'cannot write' '$B/core.out'"

echo "-- 4. BuildInfo à l'exécution (vrai LC, vrai ByteUtil : les jars de $(basename "$DEBS"))"
J=$B/jars; mkdir -p "$J"
for p in zimbra-common-core-jar zimbra-common-core-libs; do
    deb=$(ls "$DEBS"/${p}_*.deb 2>/dev/null | head -1); [ -n "$deb" ] || fin "arrêt : $p absent de $DEBS"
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
check "BuildInfo.java de la série compile en Java 8 contre zimbracommon.jar" test -f "$B/cls/com/zimbra/cs/util/BuildInfo.class"
# The old BuildInfo of that GA, with only the driver of our own.
mkdir -p "$B/cls-ancien"
javac -nowarn -source 8 -target 8 -cp "$L/zimbrastore.jar" -d "$B/cls-ancien" "$B/drv/com/zimbra/cs/util/EssaiBuildInfo.java" > /dev/null 2>&1
chmod -R a+rX "$B"
mkdir -p /opt/zimbra; echo UBUNTU24_64 > /opt/zimbra/.platform
V=/opt/zimbra/.zcsng-version
run() {  # <classes dir> [user]: the driver in a new JVM, stdout+stderr in $B/run.out
    local cp="$1:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*"
    if [ -n "${2:-}" ]; then setpriv --reuid="$2" --regid="$2" --clear-groups java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo
    else java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo; fi > "$B/run.out" 2> "$B/run.err"
}
val() { sed -n "s/^$1=//p" "$B/run.out"; }
cas() {  # <name> <expected VERSION> <expected BUILDNUM> <stderr: vide|message>
    local err_ok=1
    case $4 in
        vide) [ -s "$B/run.err" ] || err_ok=0 ;;
        message) grep -q '^Ignoring ' "$B/run.err" && err_ok=0 ;;
    esac
    if [ "$(val VERSION)" = "$2" ] && [ "$(val BUILDNUM)" = "$3" ] && [ "$(val GetVersionInfo)" = "$2.FOSS" ] && [ $err_ok = 0 ]
    then pass "$1 : VERSION=$2 BUILDNUM=${3:-(vide)}, stderr $4"
    else fail "$1 : VERSION=$(val VERSION) BUILDNUM=$(val BUILDNUM) GetVersionInfo=$(val GetVersionInfo) ; stderr : $(head -c 200 "$B/run.err")"; fi
}
rm -f "$V"; run "$B/cls"; cas "série, sans fichier" 10.1.21 "" vide
printf '10.1.21_GA_100\n' > "$V"; run "$B/cls"; cas "série, fichier 10.1.21_GA_100" 10.1.21_GA_100 100 vide
check "FULL_VERSION commence par 10.1.21_GA_100 et finit par FOSS" bash -c "grep -qx 'FULL_VERSION=10.1.21_GA_100 20261111213443 [0-9-]* FOSS' '$B/run.out'"
f100=$(val FULL_VERSION)
printf '10.1.21_GA_101\n' > "$V"; run "$B/cls"
check "FULL_VERSION (bloc refresh) change de la GA 100 à la GA 101 : le client propose de recharger" test "$(val FULL_VERSION)" != "$f100"
printf '10.1.21_GA_100' > "$V"; run "$B/cls"; cas "série, sans fin de ligne" 10.1.21_GA_100 100 vide
d52=$(printf '%052d' 7); printf '10.1.21_GA_%s\n' "$d52" > "$V"; run "$B/cls"; cas "série, 64 octets tout juste" "10.1.21_GA_$d52" "$d52" vide
printf '10.1.21_GA_%s\n' "${d52}1" > "$V"; run "$B/cls"; cas "série, 65 octets" 10.1.21 "" message
for bad in '10.1.21_GA_100\n\n' '10.1.21_GA_100\r\n' ' 10.1.21_GA_100\n' '10.1.21_GA_\n' '10.1.22_GA_100\n' \
           '10.1.21_BETA_100\n' '10.1.21_GA_100 FOSS\n' '\n' ''; do
    printf "$bad" > "$V"; run "$B/cls"; cas "série, fichier « $bad »" 10.1.21 "" message
done
rm -f "$V"; mkdir "$V"; run "$B/cls"; cas "série, un répertoire à la place du fichier" 10.1.21 "" message; rmdir "$V"
printf '10.1.21_GA_100\n' > "$V"; chmod 000 "$V"; run "$B/cls" 65534; cas "série, fichier illisible (utilisateur nobody)" 10.1.21 "" message; chmod 644 "$V"
check "BuildInfo.main tourne (lignes Version et Full Version)" bash -c "java -cp '$B/cls:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*' com.zimbra.cs.util.BuildInfo 2>/dev/null | grep -q '^Version: 10.1.21_GA_100$'"

echo "-- 5. La fenêtre de mise à jour : ancien jar et nouveau fichier, nouveau jar et pas encore de fichier"
old=$(unzip -p "$L/zimbrastore.jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Implementation-Version: //p')
printf '10.1.21_GA_100\n' > "$V"; run "$B/cls-ancien"; cas "ancien zimbrastore.jar ($old), nouveau fichier" "$old" "${old##*_}" vide
rm -f "$V"; run "$B/cls"; cas "nouveau jar, fichier pas encore posé" 10.1.21 "" vide

echo "-- 6. Client web : CLIENT_VERSION repris de GetInfo (ZmSettings._getClientVersion, par jjs)"
W=$O/essai-99/ZmSettings.js
{
    echo 'var ZmSettings = function() {};'
    sed -n '/^ZmSettings.BUILD_VERSION = /p' "$W"
    sed -n '/^ZmSettings.prototype._getClientVersion = function/,/^};/p' "$W"
    cat <<'EOF'
var s = new ZmSettings(), n = 0, bad = 0;
function t(name, input, want) {
    var got = s._getClientVersion(input);
    n++; if (got !== want) { bad++; print("ÉCHEC  " + name + " : " + got + ", attendu " + want); }
    else print("ok     " + name + " -> " + got);
}
t("GetInfo d'une GA", "10.1.21_GA_100 20261111213443 20261111-2134 FOSS", "10.1.21_GA_100");
t("version seule", "10.1.21_GA_100", "10.1.21_GA_100");
t("serveur sans fichier (jar seul)", "10.1.21 20261111213443 20261111-2134 FOSS", null);
t("autre version que celle du client", "10.1.22_GA_5 20261111213443 20261111-2134 FOSS", null);
t("numéro absent", "10.1.21_GA_ 20261111213443", null);
t("numéro suivi d'autre chose", "10.1.21_GA_100x 20261111213443", null);
t("autre classe de version", "10.1.21_BETA_3 20261111213443", null);
t("version absente", undefined, null);
t("version qui n'est pas une chaîne", 10, null);
ZmSettings.BUILD_VERSION = "@buildVersion@";
t("construction de développement (@buildVersion@)", "10.1.21_GA_100 20261111213443", null);
print("JS " + (n - bad) + "/" + n);
EOF
} > "$B/client.js"
jjs "$B/client.js" > "$B/client.out" 2>&1
cat "$B/client.out" | sed -n '/^ok\|^ÉCHEC/p'
check "jjs : les 10 cas du client" grep -qx 'JS 10/10' "$B/client.out"
check "setUserSettings prend CLIENT_VERSION de info.version" grep -q 'ZmSetting.CLIENT_VERSION, *this._getClientVersion(info.version),' "$W"
check "setUserSettings passe avant new ZmRequestMgr (ZmZimbraMail)" bash -c "
    zm='$B/essai/zm-web-client/WebRoot/js/zimbraMail/core/ZmZimbraMail.js'
    a=\$(grep -n 'this._initializeSettings(params);' \"\$zm\" | head -1 | cut -d: -f1)
    b=\$(grep -n 'this._requestMgr = new ZmRequestMgr(this);' \"\$zm\" | head -1 | cut -d: -f1)
    [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ]"

echo "== $ok ok, $ko ÉCHEC"
[ $ko -eq 0 ]
