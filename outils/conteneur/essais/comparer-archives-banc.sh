#!/bin/bash
# Bench of comparer-archives.py: small archives of the same shape as an install archive (a top directory,
# packages/*.deb with the 16 epoch packages, packages/Packages, a .changes, install.sh), built twice with different
# dates, then with one change at a time. Then a zimbra-core shaped like a real build's (md5sums, a jar, a war holding a
# jar, a zip by its bytes alone, a .nar with its history.xml), where only the times differ, then one change at a time.
#
#   bash outils/conteneur/essais/comparer-archives-banc.sh
#
# Needs bash, python3, dpkg-deb and tar: a container of the bench image does. One line per check, « ok … » or
# « ÉCHEC … », then « comparer-archives-banc : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
CMP=$(cd "$(dirname "$0")" && pwd)/comparer-archives.py
for c in python3 dpkg-deb tar; do command -v "$c" > /dev/null || { echo "ÉCHEC $c absent"; exit 1; }; done
B=$(mktemp -d) || exit 1
trap 'rm -rf "${B:?}"' EXIT
EPOCH="zimbra-common-core-jar zimbra-common-core-libs zimbra-common-mbox-conf zimbra-common-mbox-conf-attrs
zimbra-common-mbox-conf-msgs zimbra-common-mbox-conf-rights zimbra-common-mbox-db zimbra-common-mbox-docs
zimbra-common-mbox-native-lib zimbra-mbox-admin-console-war zimbra-mbox-conf zimbra-mbox-service
zimbra-mbox-store-libs zimbra-mbox-war zimbra-mbox-webclient-war zimbra-timezone-data"
TOP=zcs-10.1.21_GA_95.UBUNTU24_64.20261109140000

deb() { # deb <out dir> <package> <version> <date> [jar entry text] [file text]: a .deb, dated <date> (epoch)
    local d=$B/pkg-$2-$RANDOM
    mkdir -p "$d/DEBIAN" "$d/opt/zimbra/lib"
    printf 'Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: fluid-ng\nDescription: banc\n' "$2" "$3" > "$d/DEBIAN/control"
    printf '%s\n' "${6:-un fichier}" > "$d/opt/zimbra/lib/fichier.txt"
    python3 -I - "$d/opt/zimbra/lib/x.jar" "${5:-classe}" "$4" <<'EOF'
import sys, time, zipfile
t = time.gmtime(int(sys.argv[3]))[:6]
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr(zipfile.ZipInfo("META-INF/MANIFEST.MF", t), "Manifest-Version: 1.0\n")
    z.writestr(zipfile.ZipInfo("A.class", t), sys.argv[2])
EOF
    find "$d" -exec touch -h -d "@$4" {} +
    SOURCE_DATE_EPOCH=$4 dpkg-deb --root-owner-group -Zgzip --build "$d" "$1/${2}_${3}_amd64.deb" > /dev/null
    rm -rf "${d:?}"
}
packages_index() { # packages_index <packages dir>: its Packages, as dpkg-scanpackages gives it here
    local p
    for p in "$1"/*.deb; do
        printf 'Package: %s\nVersion: 1\nFilename: ./%s\nSize: %s\nSHA256: %s\n\n' "$(basename "$p" | cut -d_ -f1)" \
            "$(basename "$p")" "$(stat -c %s "$p")" "$(sha256sum "$p" | cut -d' ' -f1)"
    done > "$1/Packages"
}
changes() { # changes <file> <date>: a .changes whose .buildinfo lines follow <date>, as a build's do
    local bi deb=zimbra-mbox-war_10.1.21_amd64.deb ds
    bi=$(printf 'buildinfo %s' "$2" | sha256sum | cut -d' ' -f1); ds=$(printf 'deb' | sha256sum | cut -d' ' -f1)
    printf 'Format: 1.8\nDate: Thu, 01 Jan 2026 00:00:00 +0000\nSource: zimbra-mbox-war\nChecksums-Sha256:\n %s 1234 %s\n %s 6075 zimbra-mbox-war_10.1.21_amd64.buildinfo\nFiles:\n %s 1234 misc optional %s\n %s 6075 misc optional zimbra-mbox-war_10.1.21_amd64.buildinfo\n' \
        "$ds" "$deb" "$bi" "${ds:0:32}" "$deb" "${bi:0:32}" > "$1"
}
make_tree() { # make_tree <dir> <date>: the tree of an archive; the epoch packages come from $B/epoch
    local t=$1/$TOP
    mkdir -p "$t/packages" "$t/bin"
    cp "$B"/epoch/*.deb "$t/packages/"
    deb "$t/packages" zimbra-core 10.1.21.GA.95.UBUNTU24.64+zcsng1 "$2"
    echo '#!/bin/bash' > "$t/install.sh"; echo 'checkService' > "$t/bin/checkService.pl"
    packages_index "$t/packages"
    changes "$t/packages/zimbra-mbox-war_10.1.21_amd64.changes" "$2"
    find "$t" -exec touch -h -d "@$2" {} +
}
# A package like a real build's, all its zips dated <date>: opt/zimbra/lib/x.jar, y.war (holding inner.jar),
# donnees.bin (a zip under another name), junixsocket.nar (history.xml with lastModified), fichier.txt, and
# DEBIAN/md5sums. Options k=v change one thing: classe (A.class of x.jar), jar-plus, jar-ordre, jar-history (a
# history.xml in x.jar, with this lastModified), lm (the .nar's lastModified), platform (another attribute of it),
# fichier (fichier.txt), md5-faux (the md5sums hash of fichier.txt wrong), md5-plus (a path that is not there),
# md5-double (fichier.txt's line twice), md5-illisible (a line that is not « <md5>  <path> »), md5-tri=empreinte
# (the lines sorted by hash, as dh_md5sums does; the order of the paths goes to $BANC_ORDRE when set).
cat > "$B/deb2.py" <<'EOF'
import hashlib, io, os, sys, time, zipfile
root, date = sys.argv[1], int(sys.argv[2])
opts = dict(a.split("=", 1) if "=" in a else (a, "1") for a in sys.argv[3:])
t = time.gmtime(date)[:6]


def zbytes(members):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        for n, d in members:
            z.writestr(zipfile.ZipInfo(n, t), d)
    return buf.getvalue()


lib = os.path.join(root, "opt/zimbra/lib")
os.makedirs(lib)
jar = [("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\n"), ("A.class", opts.get("classe", "classe"))]
if "jar-plus" in opts:
    jar.append(("B.class", "b"))
if "jar-history" in opts:
    jar.append(("history.xml", '<history lastModified="%s"/>' % opts["jar-history"]))
if "jar-ordre" in opts:
    jar.reverse()
nar = [("lib/amd64-Linux-gpp/jni/history.xml", '<history><entry lastModified="%s" platform="%s"/></history>'
        % (opts.get("lm", "1a1cb61ac6f"), opts.get("platform", "amd64-Linux-gpp"))),
       ("lib/amd64-Linux-gpp/jni/libjunixsocket.so", b"\x7fELF banc")]
files = {"x.jar": zbytes(jar), "y.war": zbytes([("WEB-INF/lib/inner.jar", zbytes([("C.class", "c")])), ("index.html", "<p>")]),
         "donnees.bin": zbytes([("d.txt", "d")]), "junixsocket.nar": zbytes(nar),
         "fichier.txt": (opts.get("fichier", "un fichier") + "\n").encode()}
for n, d in files.items():
    open(os.path.join(lib, n), "wb").write(d if isinstance(d, bytes) else d.encode())
lines = []
for n in sorted(files):
    h = hashlib.md5(open(os.path.join(lib, n), "rb").read()).hexdigest()
    if n == "fichier.txt" and "md5-faux" in opts:
        h = "0" * 32
    lines.append((h, "opt/zimbra/lib/" + n))
if "md5-plus" in opts:
    lines.append(("1" * 32, "opt/zimbra/lib/absent.txt"))
if "md5-double" in opts:
    lines.append([l for l in lines if l[1].endswith("fichier.txt")][0])
if opts.get("md5-tri") == "empreinte":
    lines.sort()
    if os.environ.get("BANC_ORDRE"):
        open(os.environ["BANC_ORDRE"], "w").write(" ".join(p for _, p in lines) + "\n")
text = "".join("%s  %s\n" % l for l in lines)
if "md5-illisible" in opts:
    text += "pas une ligne de md5sums\n"
open(os.path.join(root, "DEBIAN", "md5sums"), "w").write(text)
EOF
deb2() { # deb2 <out dir> <package> <version> <date> [k=v]...: a .deb of deb2.py's tree
    local d=$B/pkg-$2-$RANDOM out=$1 pkg=$2 ver=$3 date=$4; shift 4
    mkdir -p "$d/DEBIAN"
    printf 'Package: %s\nVersion: %s\nArchitecture: amd64\nMaintainer: fluid-ng\nDescription: banc\n' "$pkg" "$ver" > "$d/DEBIAN/control"
    python3 -I "$B/deb2.py" "$d" "$date" "$@" || { echo "ÉCHEC deb2.py"; exit 1; }
    find "$d" -exec touch -h -d "@$date" {} +
    SOURCE_DATE_EPOCH=$date dpkg-deb --root-owner-group -Zgzip --build "$d" "$out/${pkg}_${ver}_amd64.deb" > /dev/null
    rm -rf "${d:?}"
}
tree_h() { # tree_h <dir> <date> [k=v]...: an archive's tree whose zimbra-core is made by deb2
    local dir=$1 date=$2; shift 2
    rm -rf "${dir:?}"; make_tree "$dir" "$date"
    rm "$dir/$TOP/packages"/zimbra-core_*.deb
    deb2 "$dir/$TOP/packages" zimbra-core 10.1.21.GA.95.UBUNTU24.64+zcsng1 "$date" "$@"
    packages_index "$dir/$TOP/packages"
    find "$dir/$TOP" -exec touch -h -d "@$date" {} +
}
archive() { # archive <tree dir> <archive>
    tar -C "$1" -czf "$2" "$TOP"
}
ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); fi; }
compare() { # compare <A> <B>: RC and $B/out
    rm -rf "${B:?}/travail"
    python3 -I "$CMP" "$1" "$2" "$B/travail" > "$B/out" 2>&1
    RC=$?
}
has() { grep -qF -- "$1" "$B/out"; }
last_has() { tail -n 1 "$B/out" | grep -qF -- "$1"; }

mkdir -p "$B/epoch"
for p in $EPOCH; do deb "$B/epoch" "$p" "1:10.1.21.1794232800-1+zcsng1" 1794232800; done

# 1. Two builds of the same content, at different dates: no gap.
make_tree "$B/a" 1794300000; archive "$B/a" "$B/a.tgz"
sleep 1
make_tree "$B/b" 1794400000; archive "$B/b" "$B/b.tgz"
compare "$B/a.tgz" "$B/b.tgz"
check "même contenu, dates différentes : code 0" [ "$RC" = 0 ]
check "même contenu : les 16 d'epoch au bit près" has "paquets d'epoch : 16/16 identiques au bit près"
check "même contenu : zimbra-core de même contenu, dates relevées" has "OK zimbra-core_10.1.21.GA.95.UBUNTU24.64+zcsng1_amd64.deb : même contenu ; écarts"
check "même contenu : Packages identique sans ses empreintes" has "(packages/Packages identique sans ses champs d'empreinte et de taille)"
check "même contenu : le .changes identique sans les lignes de son .buildinfo" has "fichiers .changes identiques sans les lignes de leur .buildinfo : 1 (zimbra-mbox-war_10.1.21_amd64.changes)"
check "même contenu : archives d'empreintes différentes, relevé seulement" last_has "archives d'empreintes différentes ; 0 ÉCART"

# 2. An epoch package whose bytes differ (another date): a gap.
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000
deb "$B/b/$TOP/packages" zimbra-mbox-war "1:10.1.21.1794232800-1+zcsng1" 1794399999
archive "$B/b" "$B/b-epoch.tgz"; compare "$B/a.tgz" "$B/b-epoch.tgz"
check "paquet d'epoch aux octets différents : code 1" eval '[ "$RC" = 1 ] && has "ÉCART zimbra-mbox-war_1:10.1.21.1794232800-1+zcsng1_amd64.deb : paquet d'"'"'epoch, octets différents"'

# 3. Another package with a file of another content, then a jar entry of another content: gaps.
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000
rm "$B/b/$TOP/packages"/zimbra-core_*.deb
deb "$B/b/$TOP/packages" zimbra-core 10.1.21.GA.95.UBUNTU24.64+zcsng1 1794400000 classe "autre texte"
archive "$B/b" "$B/b-fichier.tgz"; compare "$B/a.tgz" "$B/b-fichier.tgz"
check "fichier d'un autre contenu dans un .deb : CONTENT" eval '[ "$RC" = 1 ] && has "ÉCART zimbra-core_" && has "CONTENT"'
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000
rm "$B/b/$TOP/packages"/zimbra-core_*.deb
deb "$B/b/$TOP/packages" zimbra-core 10.1.21.GA.95.UBUNTU24.64+zcsng1 1794400000 "autre classe"
archive "$B/b" "$B/b-jar.tgz"; compare "$B/a.tgz" "$B/b-jar.tgz"
check "entrée de jar d'un autre contenu : ZIP_CONTENT" eval '[ "$RC" = 1 ] && has "ZIP_CONTENT" && has "x.jar!A.class"'

# 4. A file outside the packages of another content, then a file on one side only.
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000; echo 'exit 1' >> "$B/b/$TOP/install.sh"
archive "$B/b" "$B/b-install.tgz"; compare "$B/a.tgz" "$B/b-install.tgz"
check "install.sh d'un autre contenu : écart" eval '[ "$RC" = 1 ] && has "ÉCART install.sh : contenu différent"'
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000; echo x > "$B/b/$TOP/bin/en-plus"
archive "$B/b" "$B/b-seul.tgz"; compare "$B/a.tgz" "$B/b-seul.tgz"
check "fichier d'un seul côté : écart" eval '[ "$RC" = 1 ] && has "ÉCART bin/en-plus dans B seulement"'

# 5. Packages with another field than the hashes: a gap.
rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000
python3 -I - "$B/b/$TOP/packages/Packages" <<'EOF'
import sys
p = sys.argv[1]; t = open(p).read(); open(p, "w").write(t.replace("Version: 1\n", "Version: 2\n", 1))
EOF
archive "$B/b" "$B/b-packages.tgz"; compare "$B/a.tgz" "$B/b-packages.tgz"
check "Packages d'un autre champ : écart" eval '[ "$RC" = 1 ] && has "ÉCART packages/Packages : contenu différent"'

# 6. Another top directory (another BUILD_TS): a gap. A work dir already there: usage error.
rm -rf "${B:?}/c"; mkdir -p "$B/c"; cp -a "$B/a/$TOP" "$B/c/zcs-10.1.21_GA_95.UBUNTU24_64.20261110000000"
tar -C "$B/c" -czf "$B/c.tgz" zcs-10.1.21_GA_95.UBUNTU24_64.20261110000000
compare "$B/a.tgz" "$B/c.tgz"
check "autre répertoire de tête : écart" eval '[ "$RC" = 1 ] && has "ÉCART répertoire de tête"'
mkdir -p "$B/travail"; python3 -I "$CMP" "$B/a.tgz" "$B/b.tgz" "$B/travail" > "$B/out" 2>&1; RC=$?
check "répertoire de travail existant : code 2" [ "$RC" = 2 ]

# 7. A .changes with another line than its .buildinfo's: the date, then the .deb's checksum. Gaps.
for k in date deb; do
    rm -rf "${B:?}/b"; make_tree "$B/b" 1794400000
    python3 -I - "$B/b/$TOP/packages/zimbra-mbox-war_10.1.21_amd64.changes" "$k" <<'EOF'
import sys
p, k = sys.argv[1], sys.argv[2]
t = open(p).read()
if k == "date":
    t = t.replace("Date: Thu, 01 Jan 2026", "Date: Fri, 02 Jan 2026")
else:
    lines = t.split("\n")
    i = next(i for i, l in enumerate(lines) if l.endswith(" zimbra-mbox-war_10.1.21_amd64.deb"))
    lines[i] = " " + "0" * 64 + lines[i][65:]
    t = "\n".join(lines)
open(p, "w").write(t)
EOF
    archive "$B/b" "$B/b-changes-$k.tgz"; compare "$B/a.tgz" "$B/b-changes-$k.tgz"
    check ".changes, autre ligne ($k) que celles du .buildinfo : écart" \
        eval '[ "$RC" = 1 ] && has "ÉCART packages/zimbra-mbox-war_10.1.21_amd64.changes : contenu différent"'
done

# 8. Hours only: the same zimbra-core built at two dates, its zips' times and the .nar's lastModified changed, md5sums
#    on their lines. Accepted and counted apart; each other change then stays a gap.
tree_h "$B/ha" 1794300000; archive "$B/ha" "$B/ha.tgz"
tree_h "$B/hb" 1794400000 lm=1a1cb7b7732; archive "$B/hb" "$B/hb.tgz"
compare "$B/ha.tgz" "$B/hb.tgz"
check "heures seules : code 0, 0 ÉCART" eval '[ "$RC" = 0 ] && last_has "0 ÉCART"'
check "heures seules : zimbra-core accepté, ses quatre zips nommés (.jar, .war, .bin, .nar)" \
    has "OK zimbra-core_10.1.21.GA.95.UBUNTU24.64+zcsng1_amd64.deb : heures seules ; 4 fichier(s) dont seules les heures changent : ./opt/zimbra/lib/donnees.bin, ./opt/zimbra/lib/junixsocket.nar, ./opt/zimbra/lib/x.jar, ./opt/zimbra/lib/y.war"
check "heures seules : compté à part" has "1 aux heures seules, 0 en écart"
# md5sums sorted by hash, as zimbra-core's is: the changed hashes move their lines. Still hours only.
BANC_ORDRE=$B/ordre-a tree_h "$B/ha" 1794300000 md5-tri=empreinte; archive "$B/ha" "$B/ha.tgz"
BANC_ORDRE=$B/ordre-b tree_h "$B/hb" 1794400000 lm=1a1cb7b7732 md5-tri=empreinte; archive "$B/hb" "$B/hb.tgz"
check "md5sums trié par empreinte : des lignes changent de place entre les deux (condition du cas)" \
    eval '! cmp -s "$B/ordre-a" "$B/ordre-b"'
compare "$B/ha.tgz" "$B/hb.tgz"
check "md5sums trié par empreinte, lignes déplacées : heures seules, code 0" \
    eval '[ "$RC" = 0 ] && has "1 aux heures seules, 0 en écart" && last_has "0 ÉCART"'
hgap() { # hgap <label> <expected text> <options of A> -- <options of B>: hours plus one change, a gap
    local label=$1 want=$2 oa=() ob=(); shift 2
    while [ "$1" != -- ]; do oa+=("$1"); shift; done; shift; ob=("$@")
    tree_h "$B/ha" 1794300000 ${oa[@]+"${oa[@]}"}; archive "$B/ha" "$B/ha.tgz"
    tree_h "$B/hb" 1794400000 ${ob[@]+"${ob[@]}"}; archive "$B/hb" "$B/hb.tgz"
    compare "$B/ha.tgz" "$B/hb.tgz"
    check "heures et $label : écart" eval '[ "$RC" = 1 ] && has "ÉCART zimbra-core_" && has "$want"'
}
hgap "autre attribut du history.xml du .nar" "junixsocket.nar!lib/amd64-Linux-gpp/jni/history.xml : contenu différent" -- lm=1a1cb7b7732 platform=autre
hgap "lastModified d'un history.xml hors .nar" "x.jar!history.xml : contenu différent" jar-history=1a1 -- jar-history=1a2
hgap "un lastModified du .nar qui n'est pas une heure" "junixsocket.nar!lib/amd64-Linux-gpp/jni/history.xml : contenu différent" -- lm=pas-une-heure
hgap "un membre de jar d'un autre contenu" "x.jar!A.class : contenu différent" -- classe=autre
hgap "un membre de jar en plus" "x.jar : membres différents (B.class)" -- jar-plus
hgap "les membres d'un jar dans un autre ordre" "x.jar : membres différents (même ensemble, autre ordre)" -- jar-ordre
hgap "un fichier qui n'est pas un zip" "./opt/zimbra/lib/fichier.txt : contenu différent, pas un zip" -- fichier=autre
hgap "l'empreinte d'un fichier non accepté qui change dans md5sums" "./md5sums : l'empreinte de opt/zimbra/lib/fichier.txt change" -- md5-faux
hgap "md5sums trié par empreinte, l'empreinte d'un fichier non accepté qui change" "./md5sums : l'empreinte de opt/zimbra/lib/fichier.txt change" md5-tri=empreinte -- md5-tri=empreinte md5-faux
hgap "un chemin en plus dans md5sums" "./md5sums : autres chemins (opt/zimbra/lib/absent.txt)" -- md5-plus
hgap "un chemin en double dans md5sums" "./md5sums : un chemin en double" -- md5-double
hgap "une ligne illisible dans md5sums" "./md5sums : ligne illisible" -- md5-illisible

echo "comparer-archives-banc : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
