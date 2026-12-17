#!/bin/bash
# Bench of zm-ajax and zm-admin-ajax 0001 (sources/<repo>/10.1.21): the image merger sorts the images of each
# directory by name. Without it, the sprites, their offsets and the order of the CSS rules followed the order in which
# the file system listed each directory, so two build machines gave other bytes (and another cache-buster fingerprint)
# from the same tree.
#
# For the web client (zm-ajax + zm-web-client) and the admin console (zm-admin-ajax + zm-admin-console):
#  1. the four repositories are prepared as preparer-sources.sh does: base-commit, our series by git am, the tree
#     checked against `arbre`;
#  2. the merger is compiled at the base commit (before) and with our series (after), with the Java 8, the ant and the
#     commons-cli of the build image, and run by BancImages the way the images targets of build.xml run it;
#  3. the images of our web roots are copied twice to a tmpfs, the entries of every directory created in opposite
#     orders: a tmpfs lists a directory in an order set by creation (the newest first), as two ext4 file systems with
#     other hash seeds list it in other orders;
#  4. checks: before, the outputs differ between the two orders (otherwise the bench proves nothing); after, every
#     output is identical; the rendering of every selector (Rendu: the rule that wins, its layout, size and the pixels
#     it shows) is the same before and after, in both orders, and the same as in a build given as argument; a control
#     CSS where one rule wins in place of another is seen as different.
#
#   <run> --rm --tmpfs /banc -v <fluid-ng>:<fluid-ng>:ro -v <repos>:<repos>:ro -v <out>:<out> <build image> \
#     bash <fluid-ng>/outils/conteneur/essais/tri-images/tri-images.sh <repos> <gifencoder.jar> <out> [<webapps>]
#
# <repos>: a directory with zm-ajax, zm-admin-ajax, zm-web-client and zm-admin-console (git repositories, bare or not,
# <name> or <name>.git) holding the base-commit of each. <gifencoder.jar>: the jar the build's ivy takes from
# files.zimbra.com (repository/gifencoder/gifencoder.jar, checked by its SHA-256 below). <out>: outputs and logs.
# <webapps>, optional: the webapps directory of a build (opt/zimbra/jetty_base/webapps extracted from the
# zimbra-mbox-webclient-war and zimbra-mbox-admin-console-war packages), whose zimbra/ and zimbraAdmin/ are compared
# to the output after the patch. BANC_TMPFS: the tmpfs (default /banc). One line per check, « ok … » or « ÉCHEC … »,
# then « tri-images : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
REPOS=${1:?dépôts}; GIF=${2:?gifencoder.jar}; OUT=${3:?sortie}; WEBAPPS=${4:-}
HERE=$(cd "$(dirname "$0")" && pwd); FLUIDNG=$(cd "$HERE/../../../.." && pwd)
T=${BANC_TMPFS:-/banc}
GIF_SHA256=eb8318fa578fa0501e65bb0fc28140f44f630b0b5d136325d8e7e9af3d5e1c64
ANT=/usr/share/ant/lib/ant.jar:/usr/share/ant/lib/ant-launcher.jar
CLI=/usr/share/java/commons-cli.jar
ok=0; ko=0
pass() { echo "ok $1"; ok=$((ok + 1)); }
fail() { echo "ÉCHEC $1"; ko=$((ko + 1)); }
end() { echo "tri-images : $ok ok, $ko ÉCHEC"; [ "$ko" = 0 ]; exit $?; }
stop() { fail "$1"; end; }

[ "$(stat -f -c %T "$T" 2> /dev/null)" = tmpfs ] || stop "$T n'est pas un tmpfs (--tmpfs $T, ou BANC_TMPFS)"
for f in ${ANT//:/ } "$CLI"; do [ -f "$f" ] || stop "$f absent : pas l'image de construction ?"; done
for c in java javac git awk sha256sum; do command -v "$c" > /dev/null || stop "$c absent"; done
[ "$(sha256sum < "$GIF" | cut -d' ' -f1)" = "$GIF_SHA256" ] || stop "$GIF : pas le gifencoder.jar attendu (SHA-256)"
echo "java : $(java -version 2>&1 | head -1) ; $(unzip -p /usr/share/ant/lib/ant.jar org/apache/tools/ant/version.txt 2> /dev/null | grep -m1 VERSION)"
rm -rf "${T:?}"/* "$OUT"; mkdir -p "$OUT" "$T/git" "$T/src" || stop "$OUT ou $T : écriture impossible"
CP0=$ANT:$CLI:$GIF

# Copies the tree $1 to $2 (which must not exist), creating the entries of every directory in name order, byte by
# byte ($3 = croissant), or in the reverse order ($3 = decroissant).
copy_ordered() {
    local n rev=
    [ "$3" = decroissant ] && rev=-r
    mkdir "$2" || return 1
    while IFS= read -r -d '' n; do
        if [ -L "$1/$n" ]; then ln -s "$(readlink "$1/$n")" "$2/$n" || return 1
        elif [ -d "$1/$n" ]; then copy_ordered "$1/$n" "$2/$n" "$3" || return 1
        else cp "$1/$n" "$2/$n" || return 1
        fi
    done < <(find "$1" -mindepth 1 -maxdepth 1 -printf '%P\0' | LC_ALL=C sort -z $rev)
}

# 1. The four repositories, as preparer-sources.sh prepares them.
for repo in zm-ajax zm-admin-ajax zm-web-client zm-admin-console; do
    d=$FLUIDNG/sources/$repo/10.1.21
    src=$REPOS/$repo; [ -e "$src" ] || src=$REPOS/$repo.git
    git clone -q --no-checkout "$src" "$T/git/$repo" 2> /dev/null || stop "$repo : clone de $src en échec"
    base=$(cat "$d/base-commit"); want=$(cat "$d/arbre")
    git -C "$T/git/$repo" -c advice.detachedHead=false checkout -q "$base" 2> /dev/null || stop "$repo : base-commit $base absent de $src"
    git -C "$T/git/$repo" switch -q -C "zcsng/10.1.21" || stop "$repo : branche zcsng/10.1.21 impossible"
    git -C "$T/git/$repo" -c user.name=zcs-ng -c user.email=zcs-ng@localhost \
        am -q --whitespace=nowarn --committer-date-is-author-date "$d"/*.patch || stop "$repo : git am en échec"
    got=$(git -C "$T/git/$repo" rev-parse "HEAD^{tree}")
    [ "$got" = "$want" ] && pass "1 $repo : base ${base:0:12} + $(ls "$d"/*.patch | wc -l) patchs, arbre $want" \
        || stop "$repo : arbre $got, attendu $want"
done

# 2. The merger before and after, for each application; BancImages and Rendu.
for app in web admin; do
    case $app in web) ajax=zm-ajax ;; admin) ajax=zm-admin-ajax ;; esac
    for v in avant apres; do
        case $v in avant) rev=$(cat "$FLUIDNG/sources/$ajax/10.1.21/base-commit") ;; apres) rev=HEAD ;; esac
        s=$T/src/$app-$v; c=$T/classes-$app-$v
        mkdir -p "$s" "$c"
        git -C "$T/git/$ajax" archive "$rev" src/com/zimbra/kabuki/tools/img src/com/zimbra/kabuki/util | tar -x -C "$s"
        javac -nowarn -encoding UTF-8 -source 1.8 -target 1.8 -cp "$CP0" -d "$c" \
            $(find "$s" -name '*.java') "$HERE/BancImages.java" 2>&1 | grep -v -E '^(Note|warning: \[options\])'
        [ -f "$c/BancImages.class" ] || stop "compilation $ajax $v en échec"
    done
done
mkdir -p "$T/classes-rendu"
javac -nowarn -encoding UTF-8 -source 1.8 -target 1.8 -d "$T/classes-rendu" "$HERE/Rendu.java" 2>&1 \
    | grep -v -E '^(Note|warning: \[options\])'
[ -f "$T/classes-rendu/Rendu.class" ] || stop "compilation de Rendu en échec"
pass "2 compilés : l'assemblage avant et après, pour zm-ajax et zm-admin-ajax ; BancImages ; Rendu"

# 3 and 4. Two copies in opposite orders, the merger before and after on each, then the checks.
for app in web admin; do
    case $app in
        web) w=zm-web-client; subs="img skins"; webapp=zimbra ;;
        admin) w=zm-admin-console; subs="img"; webapp=zimbraAdmin ;;
    esac
    root=$T/src/$app-webroot; mkdir -p "$root"
    git -C "$T/git/$w" archive HEAD $(for x in $subs; do echo "WebRoot/$x"; done) | tar -x -C "$root" --strip-components=1
    for o in croissant decroissant; do
        mkdir -p "$T/$app-$o"
        for x in $subs; do copy_ordered "$root/$x" "$T/$app-$o/$x" "$o" || stop "copie $app $o en échec"; done
        for v in avant apres; do
            java -Djava.awt.headless=true -cp "$T/classes-$app-$v:$CP0" BancImages "$T/$app-$o" "$OUT/$v-$o-$app" \
                > "$OUT/$v-$o-$app.log" 2>&1 || stop "BancImages $app $v $o en échec ($OUT/$v-$o-$app.log)"
            (cd "$OUT/$v-$o-$app" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$OUT/$v-$o-$app.sha256"
        done
    done
    first=$(ls -U "$T/$app-croissant/img" | head -3 | tr '\n' ' '); last=$(ls -U "$T/$app-decroissant/img" | head -3 | tr '\n' ' ')
    [ "$first" != "$last" ] && pass "3 $app : les deux copies listent img/ dans deux ordres ($first/ $last)" \
        || fail "3 $app : les deux copies listent img/ dans le même ordre"
    for v in avant apres; do
        n=$(wc -l < "$OUT/$v-croissant-$app.sha256")
        diff "$OUT/$v-croissant-$app.sha256" "$OUT/$v-decroissant-$app.sha256" | grep '^<' | awk '{print $3}' > "$OUT/$v-$app.ecarts"
        d=$(wc -l < "$OUT/$v-$app.ecarts" | tr -d ' ')
        case $v in
            avant) [ "$d" -gt 0 ] && pass "4 $app avant : $d des $n fichiers produits diffèrent entre les deux ordres" \
                       || fail "4 $app avant : aucun écart entre les deux ordres, le banc ne reproduit pas le défaut" ;;
            apres) [ "$d" = 0 ] && [ "$n" -gt 0 ] && pass "4 $app après : $n fichiers produits, identiques dans les deux ordres" \
                       || { fail "4 $app après : $d des $n fichiers diffèrent encore"; sed 's/^/    /' "$OUT/apres-$app.ecarts" | head; } ;;
        esac
    done
    # Rendering: after (both orders) against before (both orders), every CSS; then against the build given.
    css=$(cd "$OUT/apres-croissant-$app" && find . -name 'images*.css' | sed 's|^\./||' | LC_ALL=C sort)
    same=0; bad=0
    for f in $css; do
        for a in croissant decroissant; do
            for b in croissant decroissant; do
                r=$(java -cp "$T/classes-rendu" Rendu "$f" "$OUT/apres-$a-$app:$T/$app-$a" "$OUT/avant-$b-$app:$T/$app-$b" 2>&1) \
                    && same=$((same + 1)) || { bad=$((bad + 1)); echo "$r" | sed 's/^/    /' | head -6; }
            done
        done
    done
    [ "$bad" = 0 ] && [ "$same" -gt 0 ] && pass "4 $app rendu : après = avant, $(echo $css | wc -w) CSS dans les 4 croisements d'ordres ($same comparaisons)" \
        || fail "4 $app rendu : $bad comparaisons différentes sur $((same + bad))"
    if [ -n "$WEBAPPS" ]; then
        g=$WEBAPPS/$webapp; same=0; bad=0; sel=
        for f in $css; do
            r=$(java -cp "$T/classes-rendu" Rendu "$f" "$OUT/apres-croissant-$app:$T/$app-croissant" "$g:$root" 2>&1) \
                && same=$((same + 1)) || { bad=$((bad + 1)); echo "$r" | sed 's/^/    /' | head -6; }
            [ "$f" = img/images.css ] && sel=$(echo "$r" | tail -1)
        done
        [ "$bad" = 0 ] && [ "$same" -gt 0 ] && pass "4 $app rendu : après = la construction donnée, $same CSS ($sel)" \
            || fail "4 $app rendu contre la construction donnée : $bad CSS différents sur $((same + bad))"
    fi
done

# Control: in the web CSS after the patch, the first rule of .ImgTagBlue (deprecated3.gif) moved after the second
# (zimbra.png), so that the other image wins. Rendu must see it.
c=$T/temoin/img; mkdir -p "$c"
awk '/^\.ImgTagBlue / && ++n == 1 { held = $0; next } { print } END { if (n != 2) exit 3; print held }' \
    "$OUT/apres-croissant-web/img/images.css" > "$c/images.css" || stop "témoin : deux règles .ImgTagBlue attendues"
r=$(java -cp "$T/classes-rendu" Rendu img/images.css "$T/temoin:$OUT/apres-croissant-web:$T/web-croissant" \
    "$OUT/apres-croissant-web:$T/web-croissant" 2>&1); e=$?
[ "$e" = 1 ] && echo "$r" | grep -q '^   \.ImgTagBlue : pixels différents' && echo "$r" | tail -1 | grep -q ', 1 différents$' \
    && pass "5 témoin : une règle qui en gagne une autre (.ImgTagBlue) est vue, et elle seule" \
    || { fail "5 témoin : Rendu ne voit pas la règle déplacée (code $e)"; echo "$r" | sed 's/^/    /' | head -4; }
end
