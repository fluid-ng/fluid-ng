#!/bin/bash
# Bench of zm-mailbox 0088: BuildInfo takes the GA number from /opt/zimbra/.fluidng-version first, and from
# .zcsng-version, the same line under its name from before the renaming, only when the first gives none. Each file is
# judged by the rule of 0034 (etiquette-ga.sh, section 4): <jarVersion>_GA_<n> alone on its line, 64 bytes at most.
# Offline, as root, in a disposable container of an image with a JDK, dpkg-deb and setpriv (eclipse-temurin 17):
#
#   podman run --rm -u root -v "$D:$D" <image> bash lecture-version.sh <zm-mailbox> <debs>
#
# <zm-mailbox> a zm-mailbox tree with the series that preparer-sources.sh applies: at its tip, everything passes; at
#              the commit before 0088, the cases where .fluidng-version decides fail.
# <debs>       a directory with the zimbra-common-core-jar and zimbra-common-core-libs packages of any GA: their
#              zimbracommon.jar (LC, ByteUtil), libraries and zimbrastore.jar (Versions, which BuildInfo imports).
#
# BuildInfoGenerated is written here as store/build.xml writes it since 0034 (VERSION 10.1.21, BUILDNUM empty);
# etiquette-ga.sh builds it with the real ant target. Each check prints "ok" or "FAIL"; the last line counts them.
# Exit status 0 only if nothing failed.
set -u
M=$(cd "$1" && pwd); DEBS=$(cd "$2" && pwd)
ok=0; ko=0
pass() { echo "ok     $*"; ok=$((ok + 1)); }
fail() { echo "FAIL $*"; ko=$((ko + 1)); }
fin() { echo "$*" >&2; echo "== $ok ok, $ko FAIL (stopped)"; exit 2; }
for t in java javac dpkg-deb setpriv mktemp; do command -v $t > /dev/null || fin "stop: $t missing from the image"; done
# The bench writes in /opt/zimbra: never on a server.
[ -e /opt/zimbra ] && fin "stop: /opt/zimbra exists; run this bench in a disposable container"
B=$(mktemp -d) || fin "stop: mktemp"
for p in zimbra-common-core-jar zimbra-common-core-libs; do
    deb=$(ls "$DEBS"/${p}_*.deb 2>/dev/null | head -1); [ -n "$deb" ] || fin "stop: $p missing from $DEBS"
    dpkg-deb -x "$deb" "$B/x" || fin "stop: dpkg-deb -x $deb"
done
L=$B/x/opt/zimbra/lib/jars
for j in zimbracommon.jar zimbrastore.jar; do [ -f "$L/$j" ] || fin "stop: $j missing from the packages of $DEBS"; done
echo "zm-mailbox: $(git -C "$M" log -1 --format='%h %s' 2>/dev/null || echo "$M")"

S=$B/src/com/zimbra/cs/util; mkdir -p "$S" "$B/cls"
cat > "$S/BuildInfoGenerated.java" <<'EOF'
package com.zimbra.cs.util;

public class BuildInfoGenerated {
    public static final String MAJORVERSION = "10";
    public static final String MINORVERSION = "1";
    public static final String MICROVERSION = "21";
    public static final String RELCLASS = "GA";
    public static final String RELNUM = "";
    public static final String BUILDNUM = "";
    public static final String VERSION = "10.1.21";
    public static final String RELEASE = "20261111213443";
    public static final String DATE = "20261111-2134";
    public static final String HOST = "build.invalid";
}
EOF
cat > "$S/EssaiBuildInfo.java" <<'EOF'
package com.zimbra.cs.util;

public class EssaiBuildInfo {
    public static void main(String[] args) {
        System.out.println("VERSION=" + BuildInfo.VERSION);
        System.out.println("BUILDNUM=" + BuildInfo.BUILDNUM);
        // As admin GetVersionInfo builds its version attribute.
        System.out.println("GetVersionInfo=" + BuildInfo.VERSION + "." + BuildInfo.TYPE);
    }
}
EOF
javac -nowarn -source 8 -target 8 -encoding UTF-8 -cp "$L/zimbrastore.jar:$L/zimbracommon.jar" -d "$B/cls" \
    "$M/store/src/java/com/zimbra/cs/util/BuildInfo.java" "$S/BuildInfoGenerated.java" "$S/EssaiBuildInfo.java" \
    > "$B/javac.log" 2>&1
[ -f "$B/cls/com/zimbra/cs/util/BuildInfo.class" ] \
    || { cat "$B/javac.log" >&2; fin "stop: BuildInfo.java does not compile"; }
pass "BuildInfo.java compiles in Java 8 against the jars of" \
    "$(basename "$(ls "$DEBS"/zimbra-common-core-jar_*.deb | head -1)")"
chmod -R a+rX "$B"

mkdir -p /opt/zimbra; echo UBUNTU24_64 > /opt/zimbra/.platform
N=/opt/zimbra/.fluidng-version; A=/opt/zimbra/.zcsng-version
files() {  # <.fluidng-version> <.zcsng-version>: printf formats, or "-" for no file
    rm -rf "$N" "$A"
    [ "$1" = - ] || printf "$1" > "$N"
    [ "$2" = - ] || printf "$2" > "$A"
}
run() {  # [user]: the driver in a new JVM, as BuildInfo is read once per JVM; stdout and stderr in $B
    local cp="$B/cls:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*"
    if [ -n "${1:-}" ]
    then setpriv --reuid="$1" --regid="$1" --clear-groups java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo
    else java -cp "$cp" com.zimbra.cs.util.EssaiBuildInfo; fi > "$B/run.out" 2> "$B/run.err"
}
val() { sed -n "s/^$1=//p" "$B/run.out"; }
cas() {  # <name> <expected VERSION> <expected BUILDNUM> <files that stderr says it ignores, in order: "", N, A, "N A">
    local want="" got
    for f in $4; do [ $f = N ] && want="$want$N "; [ $f = A ] && want="$want$A "; done
    # Every line of stderr is an "Ignoring <file>: ..." line, and they name exactly the expected files.
    got=$(sed -n 's/^Ignoring \(\/opt\/zimbra\/[^:]*\): .*/\1/p' "$B/run.err" | tr '\n' ' ')
    if [ "$(val VERSION)" = "$2" ] && [ "$(val BUILDNUM)" = "$3" ] && [ "$(val GetVersionInfo)" = "$2.FOSS" ] \
        && [ "$got" = "$want" ] && [ "$(grep -vc '^Ignoring /opt/zimbra/' "$B/run.err")" = 0 ]
    then want=${want% }; pass "$1: VERSION=$2 BUILDNUM=${3:-(empty)}, ignored: ${want:-(none)}"
    else fail "$1: VERSION=$(val VERSION) BUILDNUM=$(val BUILDNUM) GetVersionInfo=$(val GetVersionInfo);" \
        "stderr: $(head -c 300 "$B/run.err")"; fi
}
# The nine forms that etiquette-ga.sh refuses, the empty file last.
bads=('10.1.21_GA_151\n\n' '10.1.21_GA_151\r\n' ' 10.1.21_GA_151\n' '10.1.21_GA_\n' '10.1.22_GA_151\n' \
      '10.1.21_BETA_151\n' '10.1.21_GA_151 FOSS\n' '\n' '')
d52=$(printf '%052d' 7)

echo "-- 1. .fluidng-version decides when it gives a version (all fail before 0088)"
files '10.1.21_GA_151\n' -; run; cas ".fluidng-version alone" 10.1.21_GA_151 151 ""
files '10.1.21_GA_151' -; run; cas ".fluidng-version alone, no end of line" 10.1.21_GA_151 151 ""
files "10.1.21_GA_$d52\n" -; run; cas ".fluidng-version alone, exactly 64 bytes" "10.1.21_GA_$d52" "$d52" ""
files '10.1.21_GA_151\n' '10.1.21_GA_150\n'; run; cas "both files: .fluidng-version first" 10.1.21_GA_151 151 ""
files '10.1.21_GA_151\n' 'garbage\n'; run; cas "good .fluidng-version, bad .zcsng-version: the second is not read" \
    10.1.21_GA_151 151 ""
files - -; mkdir "$A"; printf '10.1.21_GA_151\n' > "$N"; run
cas "good .fluidng-version, a directory in place of .zcsng-version" 10.1.21_GA_151 151 ""; rm -rf "$N" "$A"

echo "-- 2. .zcsng-version only when .fluidng-version gives no version"
files - -; run; cas "no file: the jar's values" 10.1.21 "" ""
files - '10.1.21_GA_150\n'; run; cas ".zcsng-version alone, as a zimbra-core from before 0042 installs it" \
    10.1.21_GA_150 150 ""
for bad in "${bads[@]}"; do
    files "$bad" '10.1.21_GA_150\n'; run; cas ".fluidng-version '$bad', good .zcsng-version" 10.1.21_GA_150 150 N
    files "$bad" -; run; cas ".fluidng-version '$bad' alone" 10.1.21 "" N
done
files "10.1.21_GA_${d52}1\n" '10.1.21_GA_150\n'; run; cas ".fluidng-version of 65 bytes, good .zcsng-version" \
    10.1.21_GA_150 150 N
rm -rf "$N" "$A"; mkdir "$N"; printf '10.1.21_GA_150\n' > "$A"; run
cas "a directory in place of .fluidng-version, good .zcsng-version" 10.1.21_GA_150 150 N; rm -rf "$N" "$A"
files '10.1.21_GA_151\n' '10.1.21_GA_150\n'; chmod 000 "$N"; run 65534
cas "unreadable .fluidng-version (user nobody), good .zcsng-version" 10.1.21_GA_150 150 N
files 'garbage\n' '10.1.22_GA_150\n'; run; cas "both files bad: the jar's values" 10.1.21 "" "N A"
files '10.1.21_GA_151\n' '10.1.21_GA_150\n'; chmod 000 "$N" "$A"; run 65534
cas "both files unreadable (user nobody): the jar's values" 10.1.21 "" "N A"

echo "-- 3. BuildInfo.main, as zmjava com.zimbra.cs.util.BuildInfo prints it"
files '10.1.21_GA_151\n' -
if java -cp "$B/cls:$L/zimbrastore.jar:$L/zimbracommon.jar:$L/*" com.zimbra.cs.util.BuildInfo 2> /dev/null \
    | grep -qx 'Version: 10.1.21_GA_151'
then pass "BuildInfo.main: Version: 10.1.21_GA_151 from .fluidng-version alone"
else fail "BuildInfo.main: no line Version: 10.1.21_GA_151 with .fluidng-version alone"; fi

echo "== $ok ok, $ko FAIL"
[ $ko -eq 0 ]
