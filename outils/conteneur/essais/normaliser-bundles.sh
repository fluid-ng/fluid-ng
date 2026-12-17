#!/bin/bash
# Bench of zm-build 0018 (sources/zm-build/10.1.21): zimbra-core and zimbra-store normalize their jar, war, zip and
# nar files before md5sums, with File::StripNondeterminism at SOURCE_DATE_EPOCH, the way dh normalizes those of the
# packages it builds. Without it, the members of these archives kept the wall-clock time of the build, and the nar
# its cpptasks history with the same times, so two builds of one tree differed.
#
#  1. zm-build is prepared as preparer-sources.sh does: base-commit, our series by git am, the tree checked against
#     `arbre`. "avant" is the series up to the patch before 0018, "apres" the whole series;
#  2. the data of the zimbra-core and zimbra-store packages of a GA are the staging trees. SOURCE_DATE_EPOCH is the
#     one dh used for zimbra-common-core-libs of the same GA: the newest file time of its data (dpkg clamps to it).
#     A second copy of each tree has its archives shifted by D seconds, as a build made at another time: the DOS
#     time of every member, in its local and central headers, and the lastModified attributes of history.xml;
#  3. the real CreateDebianPackage of both scripts runs, before and after, on both copies. As in tri-bundles.sh,
#     only the last line of each script copy (main "$@") is replaced by CreateDebianPackage;
#  4. checks: before, the two copies give two .deb (otherwise the bench proves nothing); after, the same .deb.
#     After, against the GA: the files other than the archives unchanged; in every archive, the same members with
#     the same contents, except the Built-By and Bnd-LastModified lines of a jar manifest and the lastModified
#     attributes of history.xml, now SOURCE_DATE_EPOCH; every member at SOURCE_DATE_EPOCH, sorted, mode 644 or 755;
#     unzip -t passes; java reads every archive (central directory, jar manifest, every member with its CRC);
#     md5sums matches the normalized files; the jars also shipped by zimbra-common-core-libs, normalized there by
#     dh, are byte for byte the same. The script alone: nothing done when SOURCE_DATE_EPOCH is absent or not an
#     integer, nothing more on a second pass, a stop without the library; a broken archive stops both packages.
#
#   <run> --rm -v <fluid-ng>:<fluid-ng>:ro -v <repos>:<repos>:ro -v <debs>:<debs>:ro -v <out>:<out> <build image> \
#     bash <fluid-ng>/outils/conteneur/essais/normaliser-bundles.sh <repos> <debs> <out>
#
# <repos>: a directory with zm-build (a git repository, bare or not, zm-build or zm-build.git) holding its base-commit.
# <debs>: the zimbra-core, zimbra-store and zimbra-common-core-libs .deb of one GA, one of each. <out>: outputs (the
# .deb, the logs, the member lists). One line per check, « ok … » or « ÉCHEC … », then « normaliser-bundles : N ok,
# M ÉCHEC »; code 0 only without ÉCHEC.
set -u
REPOS=${1:?dépôts}; DEBS=${2:?paquets}; OUT=${3:?sortie}
HERE=$(cd "$(dirname "$0")" && pwd); FLUIDNG=$(cd "$HERE/../../.." && pwd)
D=$FLUIDNG/sources/zm-build/10.1.21
SHIFT=4723
ok=0; ko=0
pass() { echo "ok $1"; ok=$((ok + 1)); }
fail() { echo "ÉCHEC $1"; ko=$((ko + 1)); }
end() { echo "normaliser-bundles : $ok ok, $ko ÉCHEC"; [ "$ko" = 0 ]; exit $?; }
stop() { fail "$1"; end; }

for c in git dpkg-deb perl java javac unzip zipinfo md5sum sha256sum find sort cmp tar truncate; do
    command -v "$c" > /dev/null || stop "$c absent"
done
[ ! -e "$OUT" ] || stop "$OUT existe déjà"
mkdir -p "$OUT" || stop "$OUT : écriture impossible"
W=$(mktemp -d "${TMPDIR:-/tmp}/normaliser-bundles.XXXXXX") || stop "espace de travail impossible"
export TZ=UTC
echo "dpkg-deb : $(dpkg-deb --version | head -1) ; File::StripNondeterminism $(perl -MFile::StripNondeterminism -e 'print $File::StripNondeterminism::VERSION' 2> /dev/null || echo absent) ; $(java -version 2>&1 | head -1)"

# 1. zm-build, as preparer-sources.sh prepares it; "avant" stops before 0018.
src=$REPOS/zm-build; [ -e "$src" ] || src=$REPOS/zm-build.git
G=$W/git
git clone -q --no-checkout "$src" "$G" 2> /dev/null || stop "zm-build : clone de $src en échec"
base=$(cat "$D/base-commit"); want=$(cat "$D/arbre")
p18=$(ls "$D"/0018-*.patch 2> /dev/null)
[ "$(echo "$p18" | grep -c .)" = 1 ] || stop "zm-build : un seul patch 0018 attendu dans $D"
git -C "$G" -c advice.detachedHead=false checkout -q "$base" 2> /dev/null || stop "zm-build : base-commit $base absent de $src"
git -C "$G" switch -q -C "zcsng/10.1.21" || stop "zm-build : branche zcsng/10.1.21 impossible"
am() { git -C "$G" -c user.name=zcs-ng -c user.email=zcs-ng@localhost am -q --whitespace=nowarn --committer-date-is-author-date "$@"; }
before=(); after=()
for p in "$D"/*.patch; do
    if [[ "$(basename "$p")" < "$(basename "$p18")" ]]; then before+=("$p"); else after+=("$p"); fi
done
am "${before[@]}" || stop "zm-build : git am de la série avant 0018 en échec"
AVANT=$(git -C "$G" rev-parse HEAD)
am "${after[@]}" || stop "zm-build : git am de 0018 et de la suite en échec"
got=$(git -C "$G" rev-parse "HEAD^{tree}")
[ "$got" = "$want" ] && pass "1 zm-build : base ${base:0:12} + ${#before[@]} patchs (avant) + ${#after[@]} (après), arbre $want" \
    || stop "zm-build : arbre $got, attendu $want"
for b in core store; do
    s=instructions/bundling-scripts/zimbra-$b.sh
    [ "$(git -C "$G" show "HEAD:$s" | tail -n 1)" = 'main "$@"' ] || stop "$s : la dernière ligne n'est pas main \"\$@\""
done
HELPER=instructions/bundling-scripts/normalize-archives.pl
git -C "$G" cat-file -e "HEAD:$HELPER" 2> /dev/null && ! git -C "$G" cat-file -e "$AVANT:$HELPER" 2> /dev/null \
    || stop "$HELPER : attendu après 0018 seulement"
git -C "$G" show "HEAD:$HELPER" > "$W/normalize-archives.pl"

# 2. The GA: its packages, its SOURCE_DATE_EPOCH, its archives, and a copy shifted by $SHIFT seconds.
pick() {
    local m; m=$(ls "$DEBS"/"$2"_*.deb 2> /dev/null)
    [ "$(echo "$m" | grep -c .)" = 1 ] || stop "$DEBS : un seul $2_*.deb attendu"
    printf -v "$1" %s "$m"
}
pick DEB_core zimbra-core; pick DEB_store zimbra-store; pick DEB_ccl zimbra-common-core-libs
newest=$(dpkg-deb --fsys-tarfile "$DEB_ccl" | tar -tv --full-time | awk '{print $4 " " $5}' | sort | tail -n 1)
SDE=$(date -u -d "$newest UTC" +%s 2> /dev/null)
[[ $SDE =~ ^[0-9]+$ ]] || stop "SOURCE_DATE_EPOCH : heure la plus récente de zimbra-common-core-libs illisible (« $newest »)"
DOS=$(date -u -d "@$((SDE / 2 * 2))" +%Y%m%d.%H%M%S); HEX=$(printf %x $((SDE * 1000)))
for b in core store ccl; do
    v=DEB_$b; mkdir -p "$W/ga/$b" && dpkg-deb -x "${!v}" "$W/ga/$b" || stop "$b : dpkg-deb -x en échec"
done
for b in core store; do
    (cd "$W/ga/$b" && find . -type f \( -name '*.jar' -o -name '*.war' -o -name '*.zip' -o -name '*.nar' \) -printf '%P\n' \
        | LC_ALL=C sort) > "$W/$b.archives"
    [ -s "$W/$b.archives" ] || stop "$b : aucune archive"
done
NC=$(grep -c . "$W/core.archives"); NS=$(grep -c . "$W/store.archives")
# dh's own time, read in a jar it normalized: the newest file time must be the SOURCE_DATE_EPOCH it used.
ccl_jars=$(cd "$W/ga/ccl" && find . -type f -name '*.jar' -printf '%P\n' | LC_ALL=C sort)
j=$(echo "$ccl_jars" | grep -m1 '/commons-csv-[^/]*\.jar$' || echo "$ccl_jars" | head -n 1)
t=$(cd "$W/ga/ccl" && zipinfo -T -s "$j" 2> /dev/null | awk 'length($7) == 15 && $7 ~ /^[0-9]+\.[0-9]+$/ {print $7}' | sort -u)
[ "$t" = "$DOS" ] && pass "2 SOURCE_DATE_EPOCH=$SDE ($newest UTC), celui de dh dans zimbra-common-core-libs (membres de $(basename "$j") à $DOS) ; $NC archives dans core, $NS dans store" \
    || stop "SOURCE_DATE_EPOCH=$SDE : les membres des jar de zimbra-common-core-libs sont à « $t », pas à $DOS"

# Shifts the archives given after the delta: the DOS time and date of every member, in its central and local
# headers, in place; in a nar, first the lastModified attributes of history.xml (hexadecimal milliseconds).
cat > "$W/shift.pl" << 'EOF'
use strict;
use warnings;
use Time::Local qw(timegm);
use Archive::Zip qw(:ERROR_CODES);
my ( $delta, @files ) = @ARGV;
sub to_unix { my ( $t, $d ) = @_; timegm( ( $t & 31 ) * 2, ( $t >> 5 ) & 63, $t >> 11, $d & 31, ( ( $d >> 5 ) & 15 ) - 1, ( $d >> 9 ) + 1980 ) }
sub to_dos { my @g = gmtime(shift); ( ( $g[2] << 11 ) | ( $g[1] << 5 ) | ( $g[0] >> 1 ), ( ( $g[5] - 80 ) << 9 ) | ( ( $g[4] + 1 ) << 5 ) | $g[3] ) }
for my $f (@files) {
    if ( $f =~ /\.nar$/ ) {
        my $mode = ( stat($f) )[2] & oct(7777);    # overwrite() writes a temporary file, mode 600, in its place
        my $z = Archive::Zip->new();
        $z->read($f) == AZ_OK or die "$f: unreadable\n";
        for my $m ( $z->membersMatching('(^|/)history\.xml$') ) {
            ( my $c = $m->contents() ) =~ s/lastModified="([0-9A-Fa-f]+)"/sprintf('lastModified="%x"', hex($1) + $delta * 1000)/ge;
            $m->contents($c);
        }
        $z->overwrite() == AZ_OK or die "$f: not rewritten\n";
        chmod( $mode, $f ) or die "$f: $!\n";
    }
    open( my $fh, '+<:raw', $f ) or die "$f: $!\n";
    my $d = do { local $/; <$fh> };
    my $e = rindex( $d, "PK\x05\x06" );
    die "$f: no end of central directory\n" if ( $e < 0 );
    my ( $n, $size, $p ) = unpack( 'v V V', substr( $d, $e + 10, 10 ) );
    for ( 1 .. $n ) {
        substr( $d, $p, 4 ) eq "PK\x01\x02" or die "$f: no central header at $p\n";
        my ( $t, $dt ) = unpack( 'v v', substr( $d, $p + 12, 4 ) );
        my ( $nl, $xl, $cl ) = unpack( 'v v v', substr( $d, $p + 28, 6 ) );
        my $lh = unpack( 'V', substr( $d, $p + 42, 4 ) );
        substr( $d, $lh, 4 ) eq "PK\x03\x04" or die "$f: no local header at $lh\n";
        my $new = pack( 'v v', to_dos( to_unix( $t, $dt ) + $delta ) );
        substr( $d, $p + 12, 4 ) = $new;
        substr( $d, $lh + 10, 4 ) = $new;
        $p += 46 + $nl + $xl + $cl;
    }
    seek( $fh, 0, 0 ) or die "$f: $!\n";
    print $fh $d;
    close($fh) or die "$f: $!\n";
}
EOF

# Java reads every archive: the central directory, the manifest of a jar, then every member in local header order,
# CRC checked. One line per member: archive, name, sha256 of the content.
mkdir -p "$W/java"
cat > "$W/java/Lister.java" << 'EOF'
import java.io.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.jar.JarFile;
import java.util.zip.*;

public class Lister {
    public static void main(String[] args) throws Exception {
        BufferedReader list = new BufferedReader(new InputStreamReader(System.in, "UTF-8"));
        PrintStream out = new PrintStream(new FileOutputStream(args[0]), true, "UTF-8");
        byte[] buf = new byte[65536];
        for (String f; (f = list.readLine()) != null;) {
            Set<String> central = new HashSet<String>();
            ZipFile z = f.endsWith(".jar") || f.endsWith(".war") ? new JarFile(f) : new ZipFile(f);
            try {
                for (Enumeration<? extends ZipEntry> e = z.entries(); e.hasMoreElements();) central.add(e.nextElement().getName());
                if (z instanceof JarFile) ((JarFile) z).getManifest();
            } finally {
                z.close();
            }
            int n = 0;
            ZipInputStream in = new ZipInputStream(new BufferedInputStream(new FileInputStream(f)));
            try {
                for (ZipEntry e; (e = in.getNextEntry()) != null; n++) {
                    MessageDigest md = MessageDigest.getInstance("SHA-256");
                    for (int r; (r = in.read(buf)) > 0;) md.update(buf, 0, r);
                    if (!central.contains(e.getName())) throw new IOException(f + ": " + e.getName() + " not in the central directory");
                    StringBuilder h = new StringBuilder();
                    for (byte b : md.digest()) h.append(String.format("%02x", b));
                    out.println(f + "\t" + e.getName() + "\t" + h);
                }
            } finally {
                in.close();
            }
            if (n != central.size()) throw new IOException(f + ": " + n + " local entries, " + central.size() + " central");
        }
        out.close();
    }
}
EOF
javac -d "$W/java" "$W/java/Lister.java" 2> "$OUT/javac.log" || stop "javac en échec ($OUT/javac.log)"
lister() { (cd "$1" && java -cp "$W/java" Lister "$3" < "$2") 2>> "$OUT/java.log"; }

for b in core store; do
    cp -a "$W/ga/$b" "$W/shift-$b" || stop "copie de $b en échec"
    (cd "$W/shift-$b" && mapfile -t a < "$W/$b.archives" && perl "$W/shift.pl" "$SHIFT" "${a[@]}") 2> "$OUT/shift-$b.log" \
        || stop "$b : décalage des archives en échec ($OUT/shift-$b.log)"
    n=0
    while IFS= read -r a; do cmp -s "$W/ga/$b/$a" "$W/shift-$b/$a" || n=$((n + 1)); done < "$W/$b.archives"
    lister "$W/ga/$b" "$W/$b.archives" "$OUT/ga-$b.list" && lister "$W/shift-$b" "$W/$b.archives" "$OUT/shift-$b.list" \
        || stop "$b : java ne lit pas les archives de la GA ou de la copie décalée ($OUT/java.log)"
    nh=$(grep -c $'\t[^\t]*history\.xml\t' "$OUT/ga-$b.list")
    [ "$n" = "$(grep -c . "$W/$b.archives")" ] \
        && cmp -s <(grep -v $'\t[^\t]*history\.xml\t' "$OUT/ga-$b.list") <(grep -v $'\t[^\t]*history\.xml\t' "$OUT/shift-$b.list") \
        && pass "3 $b : copie décalée de $SHIFT s, ses $n archives toutes différentes de la GA, aux mêmes membres et contenus (hors $nh history.xml)" \
        || fail "3 $b : copie décalée : $n archives différentes sur $(grep -c . "$W/$b.archives"), ou des contenus changés"
done

# 3. The real CreateDebianPackage, before and after 0018, on the GA and on the shifted copy.
mk() { mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1"; }
V=10.1.21.1794157200-1.u24+zcsng1_amd64
# Runs CreateDebianPackage of zimbra-$2 of revision $3 on the tree $4, in the build directory $1; log in $5.
build() {
    local R=$1 b=$2 rev=$3 tree=$4 log=$5 s p
    mkdir -p "$R/zm-build/amd64" "$R/logs" || return 1
    [ -e "$R/zm-build/build.pl" ] || git -C "$G" archive "$rev" | tar -x -C "$R/zm-build" || return 1
    for p in common-core-jar common-core-libs mbox-conf mbox-store-libs mbox-war; do
        mk "$R/zm-packages/bundle/u24/zimbra-${p}_$V.deb" ""
    done
    s=$R/zm-build/instructions/bundling-scripts/zimbra-$b.sh
    if [ "$(tail -n 1 "$s")" != CreateDebianPackage ]; then
        { head -n -1 "$s"; echo CreateDebianPackage; } > "$s.banc" && mv "$s.banc" "$s" || return 1
    fi
    cp -a "$tree" "$R/zm-build/${b}build" || return 1
    ( cd "$R/zm-build" && env releaseNo=10.1.21 releaseCandidate=GA buildNo=97 os=UBUNTU24_64 PKG_OS_TAG=u24 \
        buildType=FOSS repoDir="$R" arch=amd64 buildTimeStamp=20261111181846 buildLogFile="$R/logs/build.log" \
        ZCSNG_PKG_SUFFIX=+zcsng1 SOURCE_DATE_EPOCH=$SDE bash "$s" ) > "$log" 2>&1
}
for v in avant apres; do
    case $v in avant) rev=$AVANT ;; apres) rev=HEAD ;; esac
    for c in ga shift; do
        for b in core store; do
            case $c in ga) tree=$W/ga/$b ;; shift) tree=$W/shift-$b ;; esac
            R=$W/$v-$c
            build "$R" "$b" "$rev" "$tree" "$OUT/$v-$c-$b.log" || stop "$b $v $c : CreateDebianPackage en échec ($OUT/$v-$c-$b.log)"
            deb=$(ls "$R/zm-build/amd64"/zimbra-${b}_*.deb 2> /dev/null)
            [ "$(echo "$deb" | grep -c .)" = 1 ] || stop "$b $v $c : pas un seul .deb"
            cp "$deb" "$OUT/$v-$c-$b.deb"
        done
    done
done
pass "4 core et store construits avant et après, sur la GA et sur la copie décalée"

# 4. The checks.
manifest_lines='^(Built-By|Bnd-LastModified):'
for b in core store; do
    A=$W/apres-ga/zm-build/${b}build; N=$(grep -c . "$W/$b.archives")
    cmp -s "$OUT/avant-ga-$b.deb" "$OUT/avant-shift-$b.deb" \
        && fail "5 $b avant : même .deb pour la GA et la copie décalée, le banc ne voit pas les heures" \
        || pass "5 $b avant : la GA et la copie décalée donnent deux .deb"
    cmp -s "$OUT/apres-ga-$b.deb" "$OUT/apres-shift-$b.deb" \
        && pass "6 $b après : même .deb pour la GA et la copie décalée ($(sha256sum < "$OUT/apres-ga-$b.deb" | cut -c1-12))" \
        || fail "6 $b après : la GA et la copie décalée donnent deux .deb"
    grep -qx "normalize-archives: $N of $N archives normalized .*" "$OUT/apres-ga-$b.log" \
        && ! grep -q 'left as it is' "$OUT/apres-ga-$b.log" && ! grep -q normalize-archives "$OUT/avant-ga-$b.log" \
        && pass "7 $b après : « $(grep 'archives normalized' "$OUT/apres-ga-$b.log") »" \
        || fail "7 $b après : le journal ne dit pas $N archives normalisées sur $N"

    # The files other than the archives, unchanged; the same paths.
    files() { (cd "$1" && find . -path ./DEBIAN -prune -o -type f -printf '%P\n' | LC_ALL=C sort); }
    if cmp -s <(files "$W/ga/$b") <(files "$A"); then
        n=0
        while IFS= read -r f; do
            grep -qxF "$f" "$W/$b.archives" && continue
            cmp -s "$W/ga/$b/$f" "$A/$f" || n=$((n + 1))
        done < <(files "$A")
        [ "$n" = 0 ] && pass "8 $b après : les $(files "$A" | grep -c .) fichiers aux mêmes chemins, ceux hors des $N archives inchangés" \
            || fail "8 $b après : $n fichiers hors des archives changés"
    else
        fail "8 $b après : les chemins diffèrent de ceux de la GA"
    fi

    # Members and contents: the same, except the manifest lines and the history.xml times.
    lister "$A" "$W/$b.archives" "$OUT/apres-$b.list" || { fail "9 $b après : java ne lit pas les archives ($OUT/java.log)"; continue; }
    pass "9 $b après : java lit les $N archives (répertoire central, manifeste des jar, chaque membre et son CRC)"
    awk -F'\t' 'NR == FNR { a[$1 "\t" $2] = $3; next } ($1 "\t" $2) in a && a[$1 "\t" $2] != $3 { print $1 "\t" $2 }' \
        "$OUT/ga-$b.list" "$OUT/apres-$b.list" > "$OUT/apres-$b.changes"
    bad=0; jars=; hist=0
    while IFS=$'\t' read -r a m; do
        case $m in
            META-INF/MANIFEST.MF)
                cmp -s <(unzip -p "$W/ga/$b/$a" "$m" | grep -Ev "$manifest_lines") <(unzip -p "$A/$a" "$m") \
                    && jars="$jars $(basename "$a")" || bad=$((bad + 1)) ;;
            history.xml|*/history.xml)
                after=$(unzip -p "$A/$a" "$m")
                [ "$(unzip -p "$W/ga/$b/$a" "$m" | sed -E "s/lastModified=\"[0-9A-Fa-f]+\"/lastModified=\"$HEX\"/g")" = "$after" ] \
                    && [ "$(echo "$after" | grep -o 'lastModified="[^"]*"' | sort -u)" = "lastModified=\"$HEX\"" ] \
                    && hist=$((hist + 1)) || bad=$((bad + 1)) ;;
            *) bad=$((bad + 1)) ;;
        esac
    done < "$OUT/apres-$b.changes"
    [ "$bad" = 0 ] && cmp -s <(cut -f1,2 "$OUT/ga-$b.list" | LC_ALL=C sort) <(cut -f1,2 "$OUT/apres-$b.list" | LC_ALL=C sort) \
        && pass "10 $b après : mêmes membres, mêmes contenus, sauf le manifeste de$( [ -n "$jars" ] && echo "$jars" || echo ' rien') (Built-By, Bnd-LastModified) et $hist history.xml (lastModified=\"$HEX\")" \
        || fail "10 $b après : $bad contenus changés autrement, ou des membres ajoutés ou retirés ($OUT/apres-$b.changes)"

    # Times, order and modes, read by zipinfo; unzip -t.
    bad=0; badt=0; other=0
    while IFS= read -r a; do
        e() { bad=$((bad + 1)); echo "$a : $1" >> "$OUT/apres-$b.ecarts"; }
        zipinfo -T -s "$A/$a" > "$W/zi" 2> /dev/null || { e zipinfo; continue; }
        awk 'length($7) == 15 && $7 ~ /^[0-9]+\.[0-9]+$/' "$W/zi" > "$W/zi.m"
        [ -z "$(awk -v t="$DOS" '$7 != t' "$W/zi.m")" ] || e heure
        [ -z "$(awk '$3 == "unx" && substr($1, 2) != "rw-r--r--" && substr($1, 2) != "rwxr-xr-x"' "$W/zi.m")" ] || e droits
        other=$((other + $(awk '$3 != "unx"' "$W/zi.m" | grep -c .)))
        zipinfo -1 "$A/$a" > "$W/names" 2> /dev/null || { e "zipinfo -1"; continue; }
        case $a in
            *.jar|*.war) { grep -x 'META-INF/' "$W/names"; grep -x 'META-INF/MANIFEST.MF' "$W/names"
                           grep -vx -e 'META-INF/' -e 'META-INF/MANIFEST.MF' "$W/names" | LC_ALL=C sort; } > "$W/expected" ;;
            *) LC_ALL=C sort "$W/names" > "$W/expected" ;;
        esac
        cmp -s "$W/names" "$W/expected" || e ordre
        unzip -tqq "$A/$a" > /dev/null 2>&1 || badt=$((badt + 1))
    done < "$W/$b.archives"
    [ "$bad" = 0 ] && pass "11 $b après : dans les $N archives, chaque membre à $DOS, triés par nom (manifeste en tête des jar), droits 644 ou 755 ($other membres hors Unix)" \
        || fail "11 $b après : $bad écarts d'heure, d'ordre ou de droits ($OUT/apres-$b.ecarts)"
    [ "$badt" = 0 ] && pass "12 $b après : unzip -t passe sur les $N archives" || fail "12 $b après : unzip -t échoue sur $badt archives"

    # md5sums of the package: the normalized files.
    X=$W/x-$b; mkdir -p "$X/DEBIAN"
    dpkg-deb -x "$OUT/apres-ga-$b.deb" "$X" && dpkg-deb -e "$OUT/apres-ga-$b.deb" "$X/DEBIAN" \
        && (cd "$X" && md5sum -c --quiet DEBIAN/md5sums) > "$OUT/apres-$b.md5" 2>&1 \
        && pass "13 $b après : md5sums du .deb ($(grep -c . "$X/DEBIAN/md5sums") lignes) conforme aux fichiers normalisés" \
        || fail "13 $b après : md5sums ne correspond pas aux fichiers du .deb ($OUT/apres-$b.md5)"

    # The jars that zimbra-common-core-libs also ships, normalized there by dh.
    same=; witness=1
    while IFS= read -r a; do
        c=$(echo "$ccl_jars" | grep -m1 "/$(basename "$a")\$") || continue
        if cmp -s "$A/$a" "$W/ga/ccl/$c"; then same="$same $(basename "$a")"; else same="$same ÉCART:$(basename "$a")"; fi
        cmp -s "$W/ga/$b/$a" "$W/ga/ccl/$c" && witness=0
    done < "$W/$b.archives"
    if [ -n "$same" ]; then
        case $same in *ÉCART:*) fail "14 $b après : jar de zimbra-common-core-libs :$same" ;;
            *) [ "$witness" = 1 ] && pass "14 $b après :$same identiques à ceux de zimbra-common-core-libs, normalisés par dh (différents dans la GA)" \
                || fail "14 $b : un jar était déjà identique dans la GA, le témoin ne prouve rien" ;;
        esac
    else
        echo "-- 14 $b : aucun jar en commun avec zimbra-common-core-libs"
    fi
done

# The script alone.
sums() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum); }
H=$W/seul; cp -a "$W/ga/core" "$H" || stop "copie de core en échec"
ref=$(sums "$H")
for sde in absent '' 1794429283x; do
    if [ "$sde" = absent ]; then msg=$(env -u SOURCE_DATE_EPOCH perl "$W/normalize-archives.pl" "$H" 2>&1); rc=$?
    else msg=$(SOURCE_DATE_EPOCH=$sde perl "$W/normalize-archives.pl" "$H" 2>&1); rc=$?; fi
    [ "$rc" = 0 ] && [ "$(sums "$H")" = "$ref" ] && [[ $msg == *"not an integer"* ]] \
        && pass "15 seul, SOURCE_DATE_EPOCH ${sde:-vide} : rien de changé (« $msg »)" \
        || fail "15 seul, SOURCE_DATE_EPOCH ${sde:-vide} : code $rc, ou l'arborescence a changé"
done
H2=$W/seul2; cp -a "$W/apres-ga/zm-build/corebuild" "$H2" || stop "copie de corebuild en échec"
ref=$(sums "$H2")
SOURCE_DATE_EPOCH=$SDE perl "$W/normalize-archives.pl" "$H2" > /dev/null 2>&1 && [ "$(sums "$H2")" = "$ref" ] \
    && pass "16 seul : un second passage ne change aucun octet" || fail "16 seul : un second passage change des octets"
mkdir -p "$W/nolib/File"; echo 'die "File::StripNondeterminism absent (banc)\n";' > "$W/nolib/File/StripNondeterminism.pm"
msg=$(PERL5LIB=$W/nolib SOURCE_DATE_EPOCH=$SDE perl "$W/normalize-archives.pl" "$H" 2>&1); rc=$?
[ "$rc" != 0 ] && [ "$(sums "$H")" = "$(sums "$W/ga/core")" ] \
    && pass "17 seul, sans la bibliothèque : arrêt, code $rc, rien de changé" || fail "17 seul, sans la bibliothèque : code $rc"

# A broken archive stops the package.
for b in core store; do
    T=$W/casse-tree-$b; cp -a "$W/ga/$b" "$T"
    a=$(grep -m1 -E '\.(jar|zip)$' "$W/$b.archives"); truncate -s 200 "$T/$a"
    build "$W/casse-$b" "$b" HEAD "$T" "$OUT/casse-$b.log"; rc=$?
    deb=$(ls "$W/casse-$b/zm-build/amd64"/zimbra-${b}_*.deb 2> /dev/null)
    [ "$rc" != 0 ] && [ -z "$deb" ] && pass "18 $b : une archive tronquée ($(basename "$a")) arrête le paquet (code $rc, aucun .deb)" \
        || fail "18 $b : archive tronquée, code $rc, .deb « $deb »"
done
end
