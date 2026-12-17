#!/bin/bash
# Bench of zm-build 0017 (sources/zm-build/10.1.21): the bundle packages sort their md5sums lines, and zimbra-core and
# zimbra-store sort the part of Depends they build with find over zm-packages/. Without it, both lists followed the
# order in which the file system listed each directory, so two build machines wrote the same lines in another order.
#
#  1. zm-build is prepared as preparer-sources.sh does: base-commit, our series by git am, the tree checked against
#     `arbre`. "avant" is the series up to the patch before 0017, "apres" the whole series;
#  2. for each of the eight bundles that write md5sums (core, dnscache, imapd, ldap, mta, proxy, snmp, store), the real
#     CreateDebianPackage of the script runs, before and after, on two copies of one staging tree and of one
#     zm-packages/. The copies are on a tmpfs, the entries of every directory created in opposite orders: a tmpfs lists
#     a directory in an order set by creation (the newest first), as two ext4 file systems with other hash seeds list
#     it in other orders. Only the last line of each script copy (main "$@") is replaced by CreateDebianPackage;
#  3. checks: the two copies are listed in two orders; before, md5sums (except zimbra-core's, already sorted) and the
#     control of zimbra-core and zimbra-store differ between the orders (otherwise the bench proves nothing); after,
#     md5sums, control and the whole .deb are identical between the orders; after holds the same md5sums lines as
#     before, sorted byte by byte, and the same Depends entries, those of the template first and in the same order;
#     the other control fields, the maintainer scripts and data.tar are those of before.
#
#   <run> --rm --tmpfs /banc -v <fluid-ng>:<fluid-ng>:ro -v <repos>:<repos>:ro -v <out>:<out> <build image> \
#     bash <fluid-ng>/outils/conteneur/essais/tri-bundles.sh <repos> <out>
#
# <repos>: a directory with zm-build (a git repository, bare or not, zm-build or zm-build.git) holding its base-commit.
# <out>: outputs (the .deb, md5sums and control of each case). BANC_TMPFS: the tmpfs (default /banc). One line per
# check, « ok … » or « ÉCHEC … », then « tri-bundles : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
REPOS=${1:?dépôts}; OUT=${2:?sortie}
HERE=$(cd "$(dirname "$0")" && pwd); FLUIDNG=$(cd "$HERE/../../.." && pwd)
T=${BANC_TMPFS:-/banc}
D=$FLUIDNG/sources/zm-build/10.1.21
BUNDLES="core dnscache imapd ldap mta proxy snmp store"
SDE=1794421126
ok=0; ko=0
pass() { echo "ok $1"; ok=$((ok + 1)); }
fail() { echo "ÉCHEC $1"; ko=$((ko + 1)); }
end() { echo "tri-bundles : $ok ok, $ko ÉCHEC"; [ "$ko" = 0 ]; exit $?; }
stop() { fail "$1"; end; }

[ "$(stat -f -c %T "$T" 2> /dev/null)" = tmpfs ] || stop "$T n'est pas un tmpfs (--tmpfs $T, ou BANC_TMPFS)"
for c in git dpkg-deb md5sum sha256sum find sort cmp tar; do command -v "$c" > /dev/null || stop "$c absent"; done
[ ! -e "$OUT" ] || stop "$OUT existe déjà"
mkdir -p "$OUT" || stop "$OUT : écriture impossible"
W=$(mktemp -d "$T/tri-bundles.XXXXXX") || stop "$T : écriture impossible"
echo "dpkg-deb : $(dpkg-deb --version | head -1) ; locale : LANG=${LANG:-} LC_ALL=${LC_ALL:-}"

# Copies the tree $1 to $2 (which must not exist), creating the entries of every directory in name order, byte by
# byte ($3 = croissant), or in the reverse order ($3 = decroissant).
copy_ordered() {
    local n rev=
    [ "$3" = decroissant ] && rev=-r
    mkdir "$2" || return 1
    while IFS= read -r -d '' n; do
        if [ -d "$1/$n" ]; then copy_ordered "$1/$n" "$2/$n" "$3" || return 1
        else cp "$1/$n" "$2/$n" || return 1
        fi
    done < <(find "$1" -mindepth 1 -maxdepth 1 -printf '%P\0' | LC_ALL=C sort -z $rev)
}

# 1. zm-build, as preparer-sources.sh prepares it; "avant" stops before 0017.
src=$REPOS/zm-build; [ -e "$src" ] || src=$REPOS/zm-build.git
G=$W/git
git clone -q --no-checkout "$src" "$G" 2> /dev/null || stop "zm-build : clone de $src en échec"
base=$(cat "$D/base-commit"); want=$(cat "$D/arbre")
p17=$(ls "$D"/0017-*.patch 2> /dev/null)
[ "$(echo "$p17" | grep -c .)" = 1 ] || stop "zm-build : un seul patch 0017 attendu dans $D"
git -C "$G" -c advice.detachedHead=false checkout -q "$base" 2> /dev/null || stop "zm-build : base-commit $base absent de $src"
git -C "$G" switch -q -C "zcsng/10.1.21" || stop "zm-build : branche zcsng/10.1.21 impossible"
am() { git -C "$G" -c user.name=zcs-ng -c user.email=zcs-ng@localhost am -q --whitespace=nowarn --committer-date-is-author-date "$@"; }
before=(); after=()
for p in "$D"/*.patch; do
    if [[ "$(basename "$p")" < "$(basename "$p17")" ]]; then before+=("$p"); else after+=("$p"); fi
done
am "${before[@]}" || stop "zm-build : git am de la série avant 0017 en échec"
AVANT=$(git -C "$G" rev-parse HEAD)
am "${after[@]}" || stop "zm-build : git am de 0017 et de la suite en échec"
got=$(git -C "$G" rev-parse "HEAD^{tree}")
[ "$got" = "$want" ] && pass "1 zm-build : base ${base:0:12} + ${#before[@]} patchs (avant) + ${#after[@]} (après), arbre $want" \
    || stop "zm-build : arbre $got, attendu $want"
for b in $BUNDLES; do
    s=instructions/bundling-scripts/zimbra-$b.sh
    [ "$(git -C "$G" show "HEAD:$s" | tail -n 1)" = 'main "$@"' ] || stop "$s : la dernière ligne n'est pas main \"\$@\""
done

# 2. One staging tree per bundle and one zm-packages/, built once, then copied in two orders.
# Files of every bundle: several directories, names that differ by case and punctuation, two pairs of files with the
# same content (the same md5, so the C order of the paths decides), and the paths each script leaves out of md5sums.
S0=$W/source
mk() { mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1"; }
for b in $BUNDLES; do
    r=$S0/$b
    for d in bin conf lib/jars libexec common/conf data/a data/b; do
        for f in f00 f01 f02 F03 f-04 f_05 f.06 zz; do mk "$r/opt/zimbra/$d/$f" "$b $d $f"; done
    done
    mk "$r/opt/zimbra/data/a/same" "same content"; mk "$r/opt/zimbra/data/b/Same" "same content"
    mk "$r/opt/zimbra/conf/twin-1" "twin"; mk "$r/opt/zimbra/conf/twin.2" "twin"
    mkdir -p "$r/etc/sudoers.d"; mk "$r/etc/sudoers.d/02_zimbra-$b" "$b sudoers"
done
mk "$S0/mta/opt/zimbra/postfix-3.9.0/conf/master.cf" "left out"
mk "$S0/snmp/opt/zimbra/.hg/store" "left out"
for f in jetty_base/webapps/zimbra/WEB-INF/web.xml jetty_base/webapps/zimbra/WEB-INF/jetty-env.xml \
         jetty_base/etc/jetty.xml jetty_base/etc/krb5.ini jetty_base/work/x/y jetty_base/modules/setuid.mod; do
    mk "$S0/store/opt/zimbra/$f" "left out"
done
V=10.1.21.1794157200-1.u24+zcsng1_amd64
for p in common-core-jar common-core-libs common-mbox-conf common-mbox-conf-attrs common-mbox-conf-msgs; do
    mk "$S0/zm-packages/bundle/u24/zimbra-${p}_$V.deb" ""
done
for p in common-mbox-conf-rights common-mbox-db common-mbox-docs common-mbox-native-lib timezone-data; do
    mk "$S0/zm-packages/zimbra-foss/u24/zimbra-${p}_$V.deb" ""
done
for p in mbox-admin-console-war mbox-conf mbox-service mbox-store-libs mbox-war mbox-webclient-war; do
    mk "$S0/zm-packages/bundle/u24/zimbra-${p}_$V.deb" ""
done

for v in avant apres; do
    case $v in avant) rev=$AVANT ;; apres) rev=HEAD ;; esac
    for o in croissant decroissant; do
        R=$W/$v-$o
        mkdir -p "$R/zm-build" "$R/logs" "$R/zm-dnscache/conf/dns" || stop "$R : écriture impossible"
        git -C "$G" archive "$rev" | tar -x -C "$R/zm-build" || stop "$v : git archive en échec"
        mkdir -p "$R/zm-build/amd64"
        mk "$R/zm-dnscache/conf/dns/zimbra-unbound" "unbound hook"
        copy_ordered "$S0/zm-packages" "$R/zm-packages" "$o" || stop "copie de zm-packages $v $o en échec"
        for b in $BUNDLES; do
            s=$R/zm-build/instructions/bundling-scripts/zimbra-$b.sh
            { head -n -1 "$s"; echo CreateDebianPackage; } > "$s.banc" && mv "$s.banc" "$s" || stop "$s : réécriture en échec"
            copy_ordered "$S0/$b" "$R/zm-build/${b}build" "$o" || stop "copie de $b $v $o en échec"
            ( cd "$R/zm-build" && env releaseNo=10.1.21 releaseCandidate=GA buildNo=97 os=UBUNTU24_64 PKG_OS_TAG=u24 \
                buildType=FOSS repoDir="$R" arch=amd64 buildTimeStamp=20261111181846 buildLogFile="$R/logs/build.log" \
                ZCSNG_PKG_SUFFIX=+zcsng1 SOURCE_DATE_EPOCH=$SDE bash "$s" ) > "$OUT/$v-$o-$b.log" 2>&1 \
                || stop "$b $v $o : CreateDebianPackage en échec ($OUT/$v-$o-$b.log)"
            deb=$(ls "$R/zm-build/amd64"/zimbra-${b}_*.deb 2> /dev/null)
            [ "$(echo "$deb" | grep -c .)" = 1 ] || stop "$b $v $o : pas un seul .deb"
            mkdir -p "$OUT/$v-$o-$b"
            cp "$deb" "$OUT/$v-$o-$b.deb"
            dpkg-deb -e "$deb" "$OUT/$v-$o-$b" || stop "$b $v $o : dpkg-deb -e en échec"
            dpkg-deb --fsys-tarfile "$deb" | sha256sum | cut -d' ' -f1 > "$OUT/$v-$o-$b.data"
        done
    done
done
pass "2 les 8 bundles construits, avant et après, dans les deux ordres"

# 3. The checks.
depends() { sed -n 's/^Depends: //p' "$1"; }
items() { depends "$1" | tr ',' '\n' | sed -e 's/^ *//' -e 's/ *$//'; }
for b in $BUNDLES; do
    A1=$OUT/avant-croissant-$b; A2=$OUT/avant-decroissant-$b; P1=$OUT/apres-croissant-$b; P2=$OUT/apres-decroissant-$b
    l1=$(cd "$W/avant-croissant/zm-build/${b}build" && find . -type f -not -path './DEBIAN/*' | md5sum)
    l2=$(cd "$W/avant-decroissant/zm-build/${b}build" && find . -type f -not -path './DEBIAN/*' | md5sum)
    [ "$l1" != "$l2" ] && pass "3 $b : find liste les deux copies dans deux ordres" || fail "3 $b : find liste les deux copies dans le même ordre"

    # Before: the bench must see the order.
    if [ "$b" = core ]; then
        cmp -s "$A1/md5sums" "$A2/md5sums" && pass "4 $b avant : md5sums identique dans les deux ordres (déjà trié)" \
            || fail "4 $b avant : md5sums diffère, alors que zimbra-core le triait déjà"
    else
        cmp -s "$A1/md5sums" "$A2/md5sums" && fail "4 $b avant : md5sums identique dans les deux ordres, le banc ne voit pas l'ordre" \
            || pass "4 $b avant : md5sums diffère d'un ordre à l'autre"
    fi
    case $b in core) gen=zimbra-common- ;; store) gen=zimbra-mbox- ;; *) gen= ;; esac
    first2() { items "$1" | grep "^$gen" | head -n 2 | paste -sd' ' -; }
    if [ -n "$gen" ]; then
        cmp -s "$A1/control" "$A2/control" && fail "5 $b avant : control identique dans les deux ordres, le banc ne voit pas l'ordre" \
            || pass "5 $b avant : Depends diffère d'un ordre à l'autre ($(first2 "$A1/control")… / $(first2 "$A2/control")…)"
    fi

    # After: identical between the orders.
    cmp -s "$P1/md5sums" "$P2/md5sums" && cmp -s "$P1/control" "$P2/control" && cmp -s "$P1.deb" "$P2.deb" \
        && pass "6 $b après : md5sums, control et .deb identiques dans les deux ordres ($(sha256sum < "$P1.deb" | cut -c1-12))" \
        || fail "6 $b après : diffère d'un ordre à l'autre"

    # After: same lines, sorted; same Depends entries, those of the template first; nothing else changed.
    LC_ALL=C sort -c "$P1/md5sums" 2> /dev/null && cmp -s <(LC_ALL=C sort "$A1/md5sums") "$P1/md5sums" \
        && pass "7 $b : md5sums après = les $(wc -l < "$P1/md5sums") lignes d'avant, triées octet par octet" \
        || fail "7 $b : md5sums après n'est pas le tri des lignes d'avant"
    cmp -s <(grep -v '^Depends: ' "$A1/control") <(grep -v '^Depends: ' "$P1/control") \
        && cmp -s <(items "$A1/control" | LC_ALL=C sort) <(items "$P1/control" | LC_ALL=C sort) \
        || { fail "8 $b : control après n'a pas les champs et les entrées de Depends d'avant"; continue; }
    if [ -n "$gen" ]; then
        fixed_a=$(items "$A1/control" | grep -v "^$gen"); fixed_p=$(items "$P1/control" | grep -v "^$gen")
        nfix=$(echo "$fixed_p" | grep -c .)
        head_p=$(items "$P1/control" | head -n "$nfix")
        gen_p=$(items "$P1/control" | tail -n +"$((nfix + 1))")
        [ "$fixed_a" = "$fixed_p" ] && [ "$head_p" = "$fixed_p" ] && [ "$gen_p" = "$(echo "$gen_p" | LC_ALL=C sort)" ] \
            && ! echo "$gen_p" | grep -qv "^$gen" \
            && pass "8 $b : Depends après = les mêmes entrées, les $nfix du gabarit d'abord, puis les $(echo "$gen_p" | grep -c .) $gen* triées ; autres champs inchangés" \
            || fail "8 $b : Depends après : gabarit déplacé ou entrées calculées non triées"
    else
        cmp -s "$A1/control" "$P1/control" && pass "8 $b : control inchangé" || fail "8 $b : control changé"
    fi
    same=1
    for f in "$A1"/*; do
        n=$(basename "$f"); case $n in md5sums|control) continue ;; esac
        cmp -s "$f" "$P1/$n" || same=0
    done
    [ "$(ls "$A1")" = "$(ls "$P1")" ] || same=0
    cmp -s "$A1.data" "$P1.data" || same=0
    [ "$same" = 1 ] && pass "9 $b : scripts du mainteneur et data.tar inchangés ($(ls "$P1" | tr '\n' ' '))" \
        || fail "9 $b : autre chose que md5sums et control a changé"
done
end
