#!/bin/bash
# The route services of fluid-ng-installer full-upgrade (docs/installeur.md, 'The services route'), on fakes: the choice
# of step 0, line by line of its conditions; the refusals, one a check of the .deb of apt's cache among them; S1 to S5
# and the return; a launch cut in its unit, and the closure of its trace by the next one, or by the end of the route
# complète; configure-gen, written by configure, install and upgrade, never after a failure.
# The installer's functions are read from the script itself (all before its dispatch), with its paths moved into a
# work directory. Real: dpkg-deb, which builds and reads small .deb files, and dpkg --compare-versions. The fakes:
# dpkg-query and dpkg --audit (from a table of the world), apt-cache policy, apt-get (update, simulation, install of
# the repository's versions or of .deb files), systemctl, systemd-run (the unit's part run in the background, as the
# unit would), each module's « <module>-config status » and « install », each package's postinst (its module's install
# replayed when its route is there, as dpkg configures the packages of one apt-get, in that apt-get's order), the
# installer (check, status), migration-11.4.sh, zmcontrol. The webmail's install takes the gateway's socket only if it
# is open then (FRONT_PASSERELLE=auto): found closed, its status fails (gateway=replay) once the socket is open
# again.
# Any user, no network, nothing written outside a temporary directory:
#   bash installeur/essais/services-essai.sh
# Needs bash 4.3 or later, coreutils, util-linux (flock), dpkg (dpkg-deb, dpkg --compare-versions), GNU tar, awk, sed,
# grep. One line per check, « ok … » or « ÉCHEC … », then « services-essai : N ok, M ÉCHEC »; code 0 only without ÉCHEC.
set -u
umask 077
R=$(cd "$(dirname "$0")/../.." && pwd)
INST=$R/installeur/fluid-ng-installer
[ -f "$INST" ] || { echo "ÉCHEC $INST absent"; exit 1; }
for c in flock dpkg-deb dpkg tar; do command -v $c > /dev/null || { echo "ÉCHEC $c absent"; exit 1; }; done
REAL_DPKG=$(command -v dpkg); REAL_DF=$(command -v df)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export ESSAI_T=$T
n=$(grep -n '^cmd=\${1:-}; conf=\${2:-}$' "$INST" | cut -d: -f1)
[ -n "$n" ] || { echo "ÉCHEC le dispatch de fluid-ng-installer est introuvable"; exit 1; }
head -n $((n - 1)) "$INST" > "$T/fonctions.sh"
W=$T/w; B=$T/bin; S=$T/etat-installeur; D=$T/debs
FAUX=$B/faux-installeur; MIG=$B/fausse-migration; CONF=$T/zcs-ng.conf
FUC="$FAUX full-upgrade $CONF"
mkdir -p "$B" "$T/sbin" "$T/zimbra/bin" "$T/zimbra/conf" "$D"
: > "$T/zimbra/conf/localconfig.xml"; : > "$CONF"
CORE=10.1.21.GA.113.UBUNTU22.64+zcsng1

# The installer's paths and answers, after its functions; the clock of the launches' directories, one a call.
cat > "$T/reglages.sh" <<EOF
STATE=$S; UPG=$S/maj; UPG_STATE=$S/maj/etat; LOG=$T/installeur.log; INSTALL_TIMERS=$S/apt-minuteries
FU_BASE=$S/full-upgrade; FU_MDB_WORK=$W/mdb; MDB_MARK=$W/marque; MAINT_RULES=$W/maintenance.nft; ZIMBRA=$T/zimbra
FU_SELF=$FAUX; FU_CONF=$CONF; FU_MIG=$MIG; conf=$CONF; FU_OPT=\${FU_OPT_ESSAI:-}
NGINX_D=$T/nginx.d; SV_SBIN=$T/sbin; SV_LIB=$T/lib; SV_TMP=$T/tmp; APT_ARCHIVES=$T/archives; DPKG_INFO=$T/info
MIGRER_BIN=$B/migrer-fake; SV_NAMES=$T/noms.tsv; SV_MIGRER_STATE=$T/migrer-etat
SV_HEALTH_WAIT=2; SV_NAP=1; APT_LOCKS=""; GA_LIST=$S/ga-paquets; ABOVE_PIN=$T/au-dessus.pin
SV_TRACE=$S/services-en-cours; CONFIGURE_GEN_FILE=$S/configure-gen
HOSTNAME=mail.example.test; DOMAIN=example.test; ADMIN=admin@example.test; IP=192.0.2.5; TIMEZONE=Europe/Paris
ROLE=""; FIREWALL=oui; MODULES="\${MODULES_ESSAI:-zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway zcs-ng-2fa}"; OPEN_CONSOLE=""
ADMIN_NETWORKS=""; HSTS=\${HSTS_ESSAI:-}
APT_REPOSITORY=oui; APT_URI=http://depot.example.test/zcs-ng
ARCHIVE=\${ARCHIVE_ESSAI:-$T/archive.tgz}; ARCHIVE_SHA256=\${ARCHIVE_SHA256_ESSAI:-\$(cat $T/archive.sum)}
PATH=$B:\$PATH
fu_stamp() { local n; n=\$(( \$(cat $T/horloge 2>/dev/null || echo 0) + 1 )); echo \$n > $T/horloge; printf '20261128-%06d\n' \$n; }
if [ -n "\${TTY_ESSAI:-}" ]; then fu_tty() { true; }; fi
[ -z "\${PREFIXE_ESSAI:-}" ] || { MODULE_PREFIX=\$PREFIXE_ESSAI; module_names_refresh; }
SPELL_SVC_FILE=$T/spell.conf
ANSWERS_SUMS=\$(answers_sums)
EOF

# The world's dpkg: « package <TAB> status <TAB> version <TAB> arch » a line, in W/dpkg.
cat > "$B/fdb" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
case $1 in
    set) { awk -F'\t' -v p="$2" '$1 != p' "$W/dpkg"; printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "${5:-amd64}"; } > "$W/dpkg.n"
         mv "$W/dpkg.n" "$W/dpkg" ;;
    version) awk -F'\t' -v p="$2" '$1 == p { print $3 }' "$W/dpkg" ;;
esac
EOF
# dpkg-query -W -f=<format> <patterns>: the fields of W/dpkg; ${Conffiles} from W/conffiles/<package>.
cat > "$B/dpkg-query" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
fmt='${Package}\t${Version}\n'; pats=()
for a; do case $a in -W|--show) ;; -f=*|--showformat=*) fmt=${a#*=} ;; -*) ;; *) pats+=("$a") ;; esac; done
rc=0
for g in "${pats[@]}"; do
    hit=""
    while IFS=$'\t' read -r p st v ar; do
        # shellcheck disable=SC2053
        [[ $p == $g ]] || continue
        hit=1; o=$fmt
        o=${o//'${db:Status-Abbrev}'/$st}; o=${o//'${Version}'/$v}; o=${o//'${Package}'/$p}; o=${o//'${Architecture}'/$ar}
        o=${o//'${Conffiles}'/$(cat "$W/conffiles/$p" 2>/dev/null)}
        printf '%b' "$o"
    done < "$W/dpkg"
    [ -n "$hit" ] || { echo "dpkg-query: no packages found matching $g" >&2; rc=1; }
done
exit $rc
EOF
cat > "$B/dpkg" <<EOF
#!/bin/bash
case \$1 in
    --audit) cat "\$ESSAI_T/w/audit" 2>/dev/null; exit 0 ;;
    --compare-versions) exec $REAL_DPKG "\$@" ;;
esac
echo "dpkg \$*" >> "\$ESSAI_T/w/dpkg-appels"
EOF
# df: W/scen/df-plein makes every file system full.
cat > "$B/df" <<EOF
#!/bin/bash
[ -e "\$ESSAI_T/w/scen/df-plein" ] || exec $REAL_DF "\$@"
echo "Filesystem 1048576-blocks Used Available Capacity Mounted on"; echo "/dev/essai 1000 1000 0 100% /"
EOF
# apt-cache policy <names>: installed from W/dpkg, the candidate of our repository (1001) from W/repo.
cat > "$B/apt-cache" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
[ "$1" = policy ] || exit 1
shift
for p; do
    case $p in -*) continue ;; esac
    i=$(fdb version "$p"); [ -n "$i" ] || continue
    c=$(awk -v p="$p" '$1 == p { print $2 }' "$W/repo"); [ -n "$c" ] || c=$i
    echo "$p:"; echo "  Installed: $i"; echo "  Candidate: $c"; echo "  Version table:"
    if [ "$c" != "$i" ]; then
        echo "     $c 1001"; echo "        1001 http://depot.example.test/zcs-ng v1/main amd64 Packages"
        echo " *** $i 100"; echo "        100 /var/lib/dpkg/status"
    else
        echo " *** $i 1001"; echo "        1001 http://depot.example.test/zcs-ng v1/main amd64 Packages"
        echo "        100 /var/lib/dpkg/status"
    fi
done
EOF
# apt-get: each call in W/apt-appels, NEEDRESTART_SUSPEND first. update: W/scen/apt-update says « echec ». -s: an Inst
# line a package behind, then W/scen/apt-sim-plus; W/scen/apt-sim says « echec ». install of names (S2): each to its
# W/repo version, a file « nouveau » in its state directory; W/scen/apt-s2: echec, demi (the first left « iF »),
# coupe-avant and coupe-apres (the unit killed, before or after the versions change). install of .deb files (S4): each
# to its version; W/scen/apt-s4 says « echec », or « coupe » (the unit killed once the versions are back). Each package
# laid in « ii » then runs its postinst, in the order of the call (postinst).
cat > "$B/apt-get" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
echo "NEEDRESTART_SUSPEND=${NEEDRESTART_SUSPEND:-} $*" >> "$W/apt-appels"
# The postinst of an update: the module's install, when its route is there (zcs-ng-front's and zcs-ng-gateway's own
# postinst test), whatever it answers.
postinst() {
    local p
    for p; do
        # The spell checker has no route in nginx: its file of settings is the test.
        [ "$(awk -F'\t' -v p="$p" '$1 == p { print $2 }' "$W/dpkg")" = "ii " ] \
            && { [ -e "$ESSAI_T/nginx.d/$p.443.conf" ] || { [[ $p == *-spell ]] && [ -e "$ESSAI_T/spell.conf" ]; }; } \
            && [ -x "$ESSAI_T/sbin/$p-config" ] || continue
        ESSAI_POSTINST=1 "$ESSAI_T/sbin/$p-config" install || true
    done
}
sim=""; upd=""; inst=""; debs=""; pk=()
for a; do
    case $a in
        -s) sim=1 ;; update) upd=1 ;; install) inst=1 ;; --allow-downgrades) debs=1 ;; -*|*::*) ;;
        *) [ -z "$inst" ] || pk+=("$a") ;;
    esac
done
s2=$(cat "$W/scen/apt-s2" 2>/dev/null)
if [ -n "$upd" ]; then
    [ "$(cat "$W/scen/apt-update" 2>/dev/null)" != echec ] || { echo "E: Failed to fetch http://depot.example.test/zcs-ng"; exit 100; }
    echo "Hit:1 http://depot.example.test/zcs-ng v1 InRelease"; exit 0
fi
if [ -n "$sim" ]; then
    [ "$(cat "$W/scen/apt-sim" 2>/dev/null)" != echec ] || { echo "E: Unable to correct problems, you have held broken packages."; exit 100; }
    for p in "${pk[@]}"; do
        i=$(fdb version "$p"); c=$(awk -v p="$p" '$1 == p { print $2 }' "$W/repo")
        [ -z "$c" ] || [ "$c" = "$i" ] || echo "Inst $p [$i] ($c depot.example.test:v1/main [amd64])"
        # The empty package of transition has a Pre-Depends exact on the service: apt raises it with the service.
        [ ! -e "$W/vides" ] || while read -r v f; do
            [ "$f" = "$p" ] || continue
            vi=$(fdb version "$v"); vc=$(awk -v p="$v" '$1 == p { print $2 }' "$W/repo")
            [ -z "$vc" ] || [ "$vc" = "$vi" ] || echo "Inst $v [$vi] ($vc depot.example.test:v1/main [amd64])"
        done < "$W/vides"
    done | awk '!vu[$0]++'
    cat "$W/scen/apt-sim-plus" 2>/dev/null
    exit 0
fi
if [ -n "$debs" ]; then
    [ "$(cat "$W/scen/apt-s4" 2>/dev/null)" != echec ] || { echo "E: Sub-process /usr/bin/dpkg returned an error code (1)"; exit 100; }
    names=()
    for f in "${pk[@]}"; do names+=("$(dpkg-deb -f "$f" Package)"); done
    # A service put back below the version its empty package of transition requires (Pre-Depends exact): dpkg refuses.
    if [ -e "$W/vides" ]; then
        while read -r v f; do
            [[ " ${names[*]} " == *" $f "* ]] && [[ " ${names[*]} " != *" $v "* ]] \
                && { echo "dpkg: dependency problems prevent configuration of $v: $v Pre-Depends on $f"; exit 100; }
        done < "$W/vides"
    fi
    for f in "${pk[@]}"; do fdb set "$(dpkg-deb -f "$f" Package)" "ii " "$(dpkg-deb -f "$f" Version)"; done
    postinst "${names[@]}"
    [ "$(cat "$W/scen/apt-s4" 2>/dev/null)" != coupe ] || { kill -9 "$(cat "$W/unite.pid")"; exit 1; }
    exit 0
fi
[ "$s2" != echec ] || { echo "E: Sub-process /usr/bin/dpkg returned an error code (1)"; exit 100; }
[ "$s2" != coupe-avant ] || { kill -9 "$(cat "$W/unite.pid")"; exit 1; }
first=1
for p in "${pk[@]}"; do
    c=$(awk -v p="$p" '$1 == p { print $2 }' "$W/repo")
    if [ "$s2" = demi ] && [ -n "$first" ]; then fdb set "$p" "iF " "$c"; else fdb set "$p" "ii " "$c"; fi
    first=""
    [ ! -d "$ESSAI_T/lib/$p" ] || echo nouveau > "$ESSAI_T/lib/$p/nouveau"
    [ ! -e "$W/vides" ] || while read -r v f; do
        [ "$f" != "$p" ] || { vc=$(awk -v p="$v" '$1 == p { print $2 }' "$W/repo"); [ -z "$vc" ] || fdb set "$v" "ii " "$vc"; }
    done < "$W/vides"
done
postinst "${pk[@]}"
[ "$s2" != coupe-apres ] || { kill -9 "$(cat "$W/unite.pid")"; exit 1; }
[ "$s2" != demi ] || { kill -9 "$(cat "$W/unite.pid")"; exit 1; }
exit 0
EOF
# systemctl: is-active from W/actifs; stop and start change it, each call in W/systemctl-appels (W/scen/stop says
# « refus »); show -p ActiveState: active while the fake unit's process lives.
cat > "$B/systemctl" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
case $1 in
    show) p=$(cat "$W/unite.pid" 2>/dev/null)
          if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo active; else echo inactive; fi ;;
    is-active) [ "$2" != --quiet ] || shift; grep -qxF "$2" "$W/actifs"; exit ;;
    stop) shift; echo "stop $*" >> "$W/systemctl-appels"
          [ "$(cat "$W/scen/stop" 2>/dev/null)" != refus ] || exit 1
          for u; do grep -vxF "$u" "$W/actifs" > "$W/actifs.n"; mv "$W/actifs.n" "$W/actifs"; done ;;
    start) shift; echo "start $*" >> "$W/systemctl-appels"
           for u; do grep -qxF "$u" "$W/actifs" || echo "$u" >> "$W/actifs"; done ;;
    *) echo "$*" >> "$W/systemctl-appels" ;;
esac
exit 0
EOF
# systemd-run: the unit's part in the background, its output appended to sortie.log, after W/scen/avant-unite (a
# script) if there is one.
cat > "$B/systemd-run" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
printf '%s\n' "$@" > "$W/systemd-run.args"
d=""; for a; do case $a in --setenv=FLUIDNG_FULL_UPGRADE_DIR=*) d=${a#--setenv=FLUIDNG_FULL_UPGRADE_DIR=} ;; esac; done
[ ! -s "$W/scen/avant-unite" ] || bash "$W/scen/avant-unite"
FLUIDNG_FULL_UPGRADE_DIR=$d bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; full_upgrade_unit' \
    "$ESSAI_T/bin/faux-installeur" "$ESSAI_T" >> "$d/sortie.log" 2>&1 < /dev/null &
echo $! > "$W/unite.pid"
EOF
# <module>-config status: 1 when W/malade/<module> is there, or W/casse has « <module> <installed version> », or, for
# EAS and the gateway, when its socket is not active (unless W/sans-socket/<module> is there); W/lent/<module> holds a
# count of calls that answer 1 first. For the webmail, 1 too when its last install found the gateway's socket for it
# (zcs-ng-gateway-front.socket) closed, and that socket is active now (W/a-rejouer, gateway=replay). Any other
# call is logged in W/config-appels, « postinst » first when a postinst made it; for install,
# W/scen/install-casse-<module> makes the module ill (W/malade), W/scen/install-echec-<module> makes it answer 1.
cat > "$T/sbin/module-config" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w; m=${0##*/}; m=${m%-config}
if [ "$1" != status ]; then
    echo "${ESSAI_POSTINST:+postinst }$m-config $*" >> "$W/config-appels"
    if [ "$m/$1" = zcs-ng-front/install ]; then
        if grep -qxF zcs-ng-gateway-front.socket "$W/actifs"; then rm -f "$W/a-rejouer"; else : > "$W/a-rejouer"; fi
    fi
    # The gateway 0.3.0 starts its admin socket at its install; the 0.2.2 has none.
    if [ "$m/$1" = fluid-ng-gateway/install ] && [ "$(fdb version "$m")" = 0.3.0-fluidng1 ]; then
        grep -qxF fluid-ng-gateway-admin.socket "$W/actifs" || echo fluid-ng-gateway-admin.socket >> "$W/actifs"
    fi
    [ "$1" != install ] || [ ! -e "$W/scen/install-casse-$m" ] || : > "$W/malade/$m"
    [ "$1" != install ] || [ ! -e "$W/scen/install-echec-$m" ] || exit 1
    exit 0
fi
[ ! -e "$W/malade/$m" ] || exit 1
[ "$m" != zcs-ng-front ] || [ ! -e "$W/a-rejouer" ] || ! grep -qxF zcs-ng-gateway-front.socket "$W/actifs" || exit 1
if [ -s "$W/lent/$m" ]; then n=$(cat "$W/lent/$m"); [ "$n" -le 0 ] || { echo $((n - 1)) > "$W/lent/$m"; exit 1; }; fi
! grep -qxF "$m $(fdb version "$m")" "$W/casse" 2>/dev/null || exit 1
[ -e "$W/sans-socket/$m" ] || case $m in zcs-ng-eas|zcs-ng-gateway|fluid-ng-gateway) grep -qxF "$m.socket" "$W/actifs" || exit 1 ;; esac
exit 0
EOF
chmod 700 "$T/sbin/module-config"
for m in zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway zcs-ng-spell fluid-ng-front fluid-ng-admin fluid-ng-gateway fluid-ng-spell; do ln -s module-config "$T/sbin/$m-config"; done
cat > "$FAUX" <<'EOF'
#!/bin/bash
echo "$1" >> "$ESSAI_T/w/appels"
case $1 in check) [ "$(cat "$ESSAI_T/w/scen/check" 2>/dev/null)" = ok ] && exit 0; echo "faux check : arrêt voulu"; exit 1 ;; status) echo "services : tous en marche"; exit 0 ;; esac
exit 99
EOF
printf '#!/bin/bash\necho "migration $1" >> "$ESSAI_T/w/appels"\necho "marque : aucune"\n' > "$MIG"
printf '#!/bin/bash\necho "zmcontrol $*" >> "$ESSAI_T/w/zimbra-appels"\n' > "$T/zimbra/bin/zmcontrol"
printf '#!/bin/bash\nexit 1\n' > "$B/nft"
printf '#!/bin/bash\nexit 1\n' > "$B/pgrep"
chmod 700 "$B"/* "$T/zimbra/bin/zmcontrol"

# mkdeb <package> <version> [variant]: a small .deb, built once: a file, a conffile, md5sums, a postinst. Variants,
# one a check of the .deb of the cache: arch (Architecture: all), postinst (another one), prerm (one more member),
# contenu (a file other than md5sums says), conffile (another conffile), fichier (one file more).
mkdeb() {
    local p=$1 v=$2 k=${3:-std} o d a=amd64 suf="" u
    # $T/avec-anciens/<package>: the .deb carries an old unit name of the table (a package from before the renaming).
    [ ! -e "$T/avec-anciens/$p" ] || suf=+an
    o=$D/$k$suf/${p}_${v}_amd64.deb
    if [ ! -e "$o" ]; then
        d=$(mktemp -d "$T/s.XXXXXX")
        (   umask 022
            mkdir -p "$d/DEBIAN" "$d/etc/$p" "$d/usr/share/$p" "$D/$k$suf"; chmod 755 "$d" "$d/DEBIAN"
            echo "version $v" > "$d/usr/share/$p/version"; echo "conf $p" > "$d/etc/$p/$p.conf"
            (cd "$d" && md5sum "usr/share/$p/version") > "$d/DEBIAN/md5sums"
            [ "$k" != contenu ] || echo "autre $v" > "$d/usr/share/$p/version"
            [ "$k" != conffile ] || echo "autre conf" > "$d/etc/$p/$p.conf"
            [ "$k" != fichier ] || echo x > "$d/usr/share/$p/en-plus"
            if [ -n "$suf" ]; then
                case $p in fluid-ng-front) u=fluid-ng-front-sante.socket ;; fluid-ng-admin) u=fluid-ng-admin-acme-defi.socket ;; *) u=$p-ancien.socket ;; esac
                mkdir -p "$d/usr/lib/systemd/system"; echo "[Socket]" > "$d/usr/lib/systemd/system/$u"
            fi
            echo "/etc/$p/$p.conf" > "$d/DEBIAN/conffiles"
            printf '#!/bin/sh\nexit 0\n' > "$d/DEBIAN/postinst"
            [ "$k" != postinst ] || printf '#!/bin/sh\necho autre\nexit 0\n' > "$d/DEBIAN/postinst"
            [ "$k" != prerm ] || printf '#!/bin/sh\nexit 0\n' > "$d/DEBIAN/prerm"
            chmod 755 "$d"/DEBIAN/p*
            [ "$k" != arch ] || a=all
            printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: essai <essai@example.test>\nDescription: essai\n' \
                "$p" "$v" "$a" > "$d/DEBIAN/control"
            dpkg-deb --root-owner-group -Zgzip -b "$d" "$o" > /dev/null ) || echo "ÉCHEC dpkg-deb -b $p $v $k" >&2
        rm -rf "$d"
    fi
    echo "$o"
}
# lay <package> <deb>: what dpkg keeps of an installed package, from its .deb: the control members, the list of its
# files (« /. » and the directories without their « / »), the sums of its conffiles.
lay() {
    local p=$1 deb=$2 x m f
    x=$(mktemp -d "$T/x.XXXXXX")
    dpkg-deb -e "$deb" "$x/c"; dpkg-deb -x "$deb" "$x/f"
    for m in md5sums conffiles preinst postinst prerm postrm; do
        rm -f "$T/info/$p.$m"; [ ! -e "$x/c/$m" ] || cp "$x/c/$m" "$T/info/$p.$m"
    done
    dpkg-deb --fsys-tarfile "$deb" | tar -t | sed 's#^\./#/#; s#/$##; s#^$#/.#' > "$T/info/$p.list"
    : > "$W/conffiles/$p"
    if [ -e "$x/c/conffiles" ]; then
        while IFS= read -r f; do echo " $f $(md5sum < "$x/f$f" | cut -d' ' -f1)"; done < "$x/c/conffiles" > "$W/conffiles/$p"
    fi
    rm -rf "$x"
}
# installe <package> <version>: installed, its .deb in apt's cache.
installe() { local deb; deb=$(mkdeb "$1" "$2"); fdb set "$1" "ii " "$2"; cp "$deb" "$T/archives/"; lay "$1" "$deb"; }
depot() { { awk -v p="$1" '$1 != p' "$W/repo"; echo "$1 $2"; } > "$W/repo.n"; mv "$W/repo.n" "$W/repo"; }
# archive <file> <package>=<version>...: an archive of the GA, its packages under */packages/; its sum in archive.sum.
archive() {
    local f=$1 a d; shift
    d=$(mktemp -d "$T/a.XXXXXX"); mkdir -p "$d/zcs-10.1.21/packages"
    for a; do cp "$(mkdeb "${a%%=*}" "${a#*=}")" "$d/zcs-10.1.21/packages/"; done
    tar czf "$f" -C "$d" zcs-10.1.21; rm -rf "$d"
    sha256sum "$f" | cut -d' ' -f1 > "$T/archive.sum"
}
fdb() { "$B/fdb" "$@"; }
installer() { env "$@" bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; set +e; '"${CMD:?}" "$FAUX" "$T"; }
cfg_write() { CMD=configure_gen_write installer "$@" > /dev/null 2>&1; }
# A new world: GA 115 at the archive of GA 113, the four services and zcs-ng-2fa installed, their .deb in the cache, EAS
# and the gateway with their state and their units active; our repository a webmail ahead; configure-gen written.
monde() {
    rm -rf "$W" "$S" "$T/lib" "$T/archives" "$T/info" "$T/nginx.d" "$T/tmp" "$T/horloge"
    mkdir -p "$W/scen" "$W/malade" "$W/lent" "$W/sans-socket" "$W/conffiles" "$S" "$T/lib" "$T/archives" "$T/info" "$T/nginx.d" "$T/tmp"
    : > "$S/verrou"; : > "$W/dpkg"; : > "$W/repo"; : > "$W/appels"
    installe zimbra-core "$CORE"; installe zcs-ng-front 0.4.3-zcsng1; installe zcs-ng-admin 0.7.3-zcsng1
    installe zcs-ng-eas 0.1.0-zcsng14; installe zcs-ng-gateway 0.1.0-zcsng3; installe zcs-ng-2fa 0.9.5-zcsng5
    local p; for p in zimbra-core zcs-ng-admin zcs-ng-eas zcs-ng-gateway zcs-ng-2fa; do depot "$p" "$(fdb version "$p")"; done
    depot zcs-ng-front 0.4.4-zcsng1
    for p in zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway; do : > "$T/nginx.d/$p.443.conf"; done
    mkdir -p "$T/lib/zcs-ng-eas" "$T/lib/zcs-ng-gateway"; echo a > "$T/lib/zcs-ng-eas/etat"; echo b > "$T/lib/zcs-ng-gateway/grants"
    printf '%s\n' zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service \
        zcs-ng-gateway.socket zcs-ng-gateway-front.socket zcs-ng-gateway.service > "$W/actifs"
    [ -e "$T/archive.tgz" ] || archive "$T/archive.tgz" "zimbra-core=$CORE"
    sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
    cfg_write
}
trois() { depot zcs-ng-eas 0.1.0-zcsng15; depot zcs-ng-gateway 0.1.0-zcsng4; }

ok=0; ko=0
check() { if "${@:2}"; then echo "ok $1"; ok=$((ok + 1)); else echo "ÉCHEC $1"; ko=$((ko + 1)); sed 's/^/      | /' "$T/out" | tail -n 16; fi; }
has() { grep -qxF -- "$1" "$T/out" || { echo "      absente : $1"; return 1; }; }
part() { grep -qF -- "$1" "$T/out" || { echo "      absente (partie) : $1"; return 1; }; }
lacks() { ! grep -qF -- "$1" "$T/out" || { echo "      présente : $1"; return 1; }; }
rcis() { [ "$RC" = "$1" ] || { echo "      code $RC, attendu $1"; return 1; }; }
ver() { [ "$(fdb version "$1")" = "$2" ] || { echo "      $1 en $(fdb version "$1"), attendu $2"; return 1; }; }
nounit() { [ ! -e "$W/systemd-run.args" ] || { echo "      systemd-run appelé"; return 1; }; }
nozimbra() { [ ! -e "$W/zimbra-appels" ] && ! grep -qxE 'check|status|prepare-upgrade|upgrade|reopen' "$W/appels"; }
last() { compgen -G "$S/full-upgrade/*" | LC_ALL=C sort | tail -n 1; }
# fu <answers> [VAR=value...]: full-upgrade at the terminal as the dispatch calls it, a terminal said there; the
# answers on its standard input; output in $T/out, code in RC. It returns once the fake unit has ended.
fu() {
    local a=$1; shift
    printf '%b' "$a" > "$T/reponses"
    rm -f "$W/systemd-run.args" "$W/unite.pid"
    env TTY_ESSAI=1 "$@" bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; set +e; full_upgrade' "$FAUX" "$T" \
        < "$T/reponses" > "$T/out" 2>&1
    RC=$?
}
# The world as files and sums, the launches' directories and the fakes' logs aside: what a refusal must leave.
world() {
    (cd "$T" && find etat-installeur w lib archives info nginx.d \( -path etat-installeur/full-upgrade -o -path w/appels \
        -o -path w/apt-appels -o -path w/systemctl-appels -o -path w/scen -o -path w/unite.pid -o -path w/systemd-run.args \
        -o -path w/config-appels -o -path w/dpkg-appels \) -prune -o -print 2>/dev/null | LC_ALL=C sort \
        | while IFS= read -r f; do if [ -f "$f" ]; then echo "$f $(sha256sum < "$f" | cut -c1-16)"; else echo "$f"; fi; done)
}
same_world() { world > "$T/monde.apres"; cmp -s "$T/monde.avant" "$T/monde.apres" || { diff "$T/monde.avant" "$T/monde.apres" | head -n 6 | sed 's/^/      /'; return 1; }; }
refused() { # refused <why, part of the line>: code 1, the line, nothing changed, no unit
    rcis 1 && part "ERROR: services route refused: $1" && part "Nothing has been changed" && nounit && same_world
}
complete() { # complete <why>: the route complète, its step 0 run (the fake check stops it)
    has "full route: $1" && grep -qxF check "$W/appels" && nounit
}

# --- configure-gen ---------------------------------------------------------------------------------------------------
monde
t() {
    local f=$S/configure-gen
    [ "$(head -n 1 "$f")" = "gen $(CMD=configure_gen installer)" ] && [ "$(grep -c '^reponse [A-Z_]* [0-9a-f]\{64\}$' "$f")" = 29 ] \
        && [ "$(wc -l < "$f")" = 30 ] && [ "$(stat -c %a "$f")" = 600 ] && ! grep -qF mail.example.test "$f" \
        && ! grep -qE '^reponse ARCHIVE(_SHA256)? ' "$f" && [ ! -e "$f.n" ]
}
cp "$S/configure-gen" "$T/out"
check "G1 configure-gen : « gen <n> », une somme par réponse sauf ARCHIVE et ARCHIVE_SHA256, aucune valeur, 0600" t
CMD="CONFIGURE_GEN_FILE=$T/absent/configure-gen; configure_gen_write" installer > "$T/out" 2>&1; RC=$?
t() { rcis 0 && has "ALERT configure-gen: $T/absent/configure-gen not written; the services route of full-upgrade will ask for a configure"; }
check "G2 configure-gen non écrit : une ALERT, code 0" t
# The dispatch's own lines for install and configure, played on stub functions.
for c in install configure; do
    line=$(grep -E "^    $c\) .*configure_gen_write" "$INST" | sed -E "s/^    $c\) +//; s/ ;;\$//")
    [ "$(grep -c . <<<"$line")" = 1 ] || echo "$c : pas une ligne seule dans l'aiguillage" >> "$T/g3"
    for r in 0 1; do
        out=$(no_upgrade_window() { true; }; check() { true; }; install_zimbra() { true; }; install_done() { true; }
              status() { true; }; limites_mark() { true; }; limites_begin() { true; }; limites_consume() { true; }
              configure_ev() { configure; }; status_ev() { true; }; configure_window() { true; }; configure_done() { true; }
              window_left() { return 1; }
              configure() { return $r; }; configure_gen_write() { echo ecrit; }; eval "$line")
        if [ "$r" = 0 ]; then want=ecrit; else want=""; fi
        [ "$out" = "$want" ] || echo "$c, configure rend $r : « $out »" >> "$T/g3"
    done
    echo "$c : $line" >> "$T/g3-lignes"
done
cp "$T/g3-lignes" "$T/out"; [ ! -e "$T/g3" ] || cat "$T/g3" >> "$T/out"
check "G3 l'aiguillage : install et configure écrivent configure-gen après configure, jamais après son échec" [ ! -e "$T/g3" ]
awk '/^upgrade\(\) *\{/ { f = 1 } f && /^}/ { exit } f' "$INST" > "$T/out"
t() { [ "$(grep -cxF '    configure && limites_consume && configure_gen_write' "$T/out")" = 1 ] \
    && [ "$(grep -v '^configure_gen_write()' "$INST" | grep -cE '(^|[ &;])configure_gen_write( |$)')" = 3 ]; }
check "G4 upgrade écrit configure-gen après son configure ; trois appels en tout" t

# --- step 0: the route services, then S1 to S5 ---------------------------------------------------------------------
monde; world > "$T/monde.avant"
fu "oui\n"
d=$(last)
t() {
    rcis 0 && has "services route: only services change (zcs-ng-front); Zimbra does not stop" \
        && has "  zcs-ng-front: 0.4.3-zcsng1 -> 0.4.4-zcsng1" \
        && has "Zimbra is not stopped, access is not closed, no snapshot is asked for; each changed service restarts on its own, then the install of zcs-ng-front, zcs-ng-eas is replayed in configure's order, which restarts them; if their health does not return, all the changed services go back to their version from before." \
        && lacks "On a return, what" && has "S3: services healthy at their new version" \
        && has "Return: none, there is no need for one" && has "copies from before erased, trace closed" && ver zcs-ng-front 0.4.4-zcsng1
}
check "S1 services seuls : route services, 0c, S1 à S5, code 0, le webmail monté" t
t() { [ ! -e "$S/services-en-cours" ] && [ ! -e "$d/etat-avant" ] && [ ! -e "$d/paquets-avant" ] && [ "$(cat "$d/rc")" = 0 ] \
    && [ "$(cat "$d/depart")" = services ] && [ ! -e "$S/maj/etat" ] && [ ! -e "$W/maintenance.nft" ] && nozimbra; }
check "S2 ni trace ni copies laissées ; aucun etat, aucune fermeture, ni Zimbra ni l'installeur appelés" t
t() { grep -qxF "NEEDRESTART_SUSPEND=1 -q -y -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold install --no-install-recommends --only-upgrade zcs-ng-front" "$W/apt-appels" \
    && ! grep -q stop "$W/systemctl-appels" 2>/dev/null; }
cp "$W/apt-appels" "$T/out"
check "S3 apt-get : needrestart suspendu, délai sur le verrou de dpkg, --only-upgrade du seul webmail ; aucune unité arrêtée (il n'a pas d'état)" t
cp "$d/services" "$T/out"
t() { [ "$(wc -l < "$d/services")" = 1 ] && read -r p i c deb sum < "$d/services" && [ "$p $i $c" = "zcs-ng-front 0.4.3-zcsng1 0.4.4-zcsng1" ] \
    && [ "$deb" = "$T/archives/zcs-ng-front_0.4.3-zcsng1_amd64.deb" ] && [ "$sum" = "$(sha256sum < "$deb" | cut -d' ' -f1)" ]; }
check "S4 le plan du pas 0 : paquet, versions, le .deb d'avant du cache et sa somme" t
FU_OPT_ESSAI=--suivre fu ""
t() { rcis 0 && has "no full-upgrade in progress; the last one, $d/sortie.log:" && part "== S5: report" && part "== S1: trace, packages from before, state from before"; }
check "S5 --suivre relit le dernier lancement de la route services" t

monde; trois
fu "oui\n"
d=$(last)
t() {
    rcis 0 && has "services route: only services change (zcs-ng-front zcs-ng-eas zcs-ng-gateway); Zimbra does not stop" \
        && has "On a return, what zcs-ng-eas, zcs-ng-gateway have written since the start of the upgrade is lost (device sync state, authorisations given)." \
        && has "S1: zcs-ng-eas: zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service stopped, state copied ($T/lib/zcs-ng-eas); its content is neither read nor said" \
        && ver zcs-ng-eas 0.1.0-zcsng15 && ver zcs-ng-gateway 0.1.0-zcsng4 && ver zcs-ng-front 0.4.4-zcsng1 \
        && [ "$(grep -c . "$W/actifs")" = 6 ] && [ -e "$T/lib/zcs-ng-eas/nouveau" ] && [ ! -e "$d/etat-avant" ]
}
check "S6 trois services : EAS et la passerelle arrêtés avec leurs sockets, état copié, relancés ; code 0" t
cp "$W/systemctl-appels" "$T/out"
t() { has "stop zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service" && has "stop zcs-ng-gateway.socket zcs-ng-gateway-front.socket zcs-ng-gateway.service" \
    && has "start zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service"; }
check "S7 les sockets s'arrêtent avec leur service, et repartent après S2" t

monde; world > "$T/monde.avant"
fu "non\n"
t() { rcis 1 && has "ERROR: answer other than 'yes'. Nothing has been changed" && nounit && same_world; }
check "S8 0c sans « oui » : rien n'est changé" t

# --- the links between modules: their installs replayed in configure's order ------------------------------------------
# configure: zcs-ng-admin, zcs-ng-gateway, then MODULES (zcs-ng-front zcs-ng-eas zcs-ng-2fa); the replay starts at the
# first module of the plan, and takes the modules of SERVICES alone.
lines() { printf '%s\n' "$@"; }
monde; trois
fu "oui\n"
cp "$W/config-appels" "$T/c"; cat "$T/c" >> "$T/out"
t() {
    rcis 0 && has "S2: install replayed in configure's order: zcs-ng-gateway zcs-ng-front zcs-ng-eas" \
        && has "S3: services healthy at their new version" && [ ! -e "$W/a-rejouer" ] \
        && [ "$(cat "$T/c")" = "$(lines "postinst zcs-ng-front-config install" "postinst zcs-ng-eas-config install" \
            "postinst zcs-ng-gateway-config install" "zcs-ng-gateway-config install" "zcs-ng-front-config install" "zcs-ng-eas-config install")" ]
}
check "L1 S2 : le postinst du webmail sans la socket de la passerelle, que S1 a arrêtée ; la passerelle revenue, les installs rejoués dans l'ordre de configure : sains, code 0" t
monde; trois; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"
fu "oui\n"
tail -n 6 "$W/config-appels" > "$T/c"; cat "$T/c" >> "$T/out"
t() {
    rcis 1 && has "S4: install replayed in configure's order: zcs-ng-gateway zcs-ng-front zcs-ng-eas" \
        && has "S4: return done, services healthy at their version from before" && ver zcs-ng-front 0.4.3-zcsng1 && [ ! -e "$W/a-rejouer" ] \
        && [ "$(cat "$T/c")" = "$(lines "postinst zcs-ng-eas-config install" "postinst zcs-ng-front-config install" \
            "postinst zcs-ng-gateway-config install" "zcs-ng-gateway-config install" "zcs-ng-front-config install" "zcs-ng-eas-config install")" ]
}
check "L2 S4 : les .deb d'avant, leurs postinst sans la socket de la passerelle, puis les installs rejoués dans l'ordre de configure : retour fait" t
monde; trois; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"; echo coupe > "$W/scen/apt-s4"
fu "oui\n"
d=$(last); rm -f "$W/scen/apt-s4"
t() { [ -e "$S/services-en-cours" ] && ver zcs-ng-front 0.4.3-zcsng1 && ver zcs-ng-gateway 0.1.0-zcsng3 \
    && ! grep -qxF zcs-ng-gateway-front.socket "$W/actifs" && [ -e "$W/a-rejouer" ]; }
check "L3 unité tuée dans S4, les .deb d'avant posés : la trace reste, la passerelle arrêtée" t
fu "non\n"
t() { rcis 1 && has "closing the trace: install replayed in configure's order: zcs-ng-gateway zcs-ng-front zcs-ng-eas" \
    && has "interrupted services launch ($d): services healthy; trace closed ($d/coupe-vue), copies from before erased" \
    && [ ! -e "$S/services-en-cours" ] && grep -qxF zcs-ng-gateway-front.socket "$W/actifs" && [ ! -e "$W/a-rejouer" ]; }
check "L3b relancé : unités relancées, installs rejoués dans l'ordre de configure, services sains, trace close" t
monde; trois; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"; echo coupe > "$W/scen/apt-s4"
fu "oui\n"
d=$(last); rm -f "$W/scen/apt-s4"; : > "$W/scen/install-echec-zcs-ng-front"
fu "non\n"
t() { rcis 1 && has "closing the trace: install replay failed: zcs-ng-front, see $d/services.log" \
    && part "ERROR: services route refused: interrupted services launch ($d), services not healthy: install replay failed: zcs-ng-front, see $d/services.log; manual return, on $d:" \
    && [ -e "$S/services-en-cours" ] && [ -d "$d/etat-avant" ] && [ -d "$d/paquets-avant" ] && [ ! -e "$d/coupe-vue" ] && nounit; }
check "L3c la même coupe, un install rejoué en échec à la clôture, le webmail sain : la trace et les copies restent, la phrase le dit" t
monde; depot zcs-ng-front 0.4.3-zcsng1; depot zcs-ng-gateway 0.1.0-zcsng4
fu "oui\n"
t() { rcis 0 && has "services route: only services change (zcs-ng-gateway); Zimbra does not stop" \
    && part "each changed service restarts on its own, then the install of zcs-ng-gateway, zcs-ng-front, zcs-ng-eas is replayed in configure's order" \
    && has "S2: install replayed in configure's order: zcs-ng-gateway zcs-ng-front zcs-ng-eas" && ver zcs-ng-front 0.4.3-zcsng1; }
check "L4 la passerelle seule : le webmail et EAS, qui la suivent dans l'ordre de configure, rejoués aussi ; le 0c les nomme" t
monde; depot zcs-ng-front 0.4.3-zcsng1; depot zcs-ng-gateway 0.1.0-zcsng4; : > "$W/malade/zcs-ng-front"; world > "$T/monde.avant"
fu "oui\n"
check "L5 la passerelle seule, le webmail en défaut : refus, la route rejouerait son install" refused "zcs-ng-front is not in place and healthy (its route in $T/nginx.d, '$T/sbin/zcs-ng-front-config status'); '$T/sbin/zcs-ng-front-config status' says the fault, '$T/sbin/zcs-ng-front-config install' repairs it; then '$FUC'"
monde; rm -f "$T/nginx.d/zcs-ng-eas.443.conf"
fu "oui\n"
t() { rcis 0 && has "S2: install replayed in configure's order: zcs-ng-front" && [ "$(grep -c . "$W/config-appels")" = 2 ]; }
check "L6 un service sans sa route (retiré par remove) n'est pas rejoué" t
export MODULES_ESSAI="zcs-ng-front zcs-ng-admin zcs-ng-gateway zcs-ng-2fa"
monde
fu "oui\n"
t() { rcis 0 && has "S2: install replayed in configure's order: zcs-ng-front" && [ "$(grep -c . "$W/config-appels")" = 2 ]; }
check "L7 un service installé hors de MODULES (EAS) n'est pas rejoué : configure ne l'installe pas" t
unset MODULES_ESSAI
monde; depot zcs-ng-front 0.4.3-zcsng1; depot zcs-ng-gateway 0.1.0-zcsng4; : > "$W/scen/install-casse-zcs-ng-front"
fu "oui\n"
t() { rcis 1 && part "S2 or S3: failing after 2 s: zcs-ng-front" && ver zcs-ng-gateway 0.1.0-zcsng3 \
    && part "ALERT return failed: zcs-ng-front. Zimbra is running" && [ -e "$S/services-en-cours" ]; }
check "L8 la passerelle seule, le webmail mis en défaut par son install rejouée : S3 le juge ; la passerelle revient, le webmail reste en défaut : retour manqué" t
monde; : > "$W/scen/install-echec-zcs-ng-front"
fu "oui\n"
t() { rcis 1 && has "S2: install replay failed: zcs-ng-front, see $(last)/services.log" \
    && part "S2 or S3: install replay failed: zcs-ng-front, see $(last)/services.log" && ver zcs-ng-front 0.4.3-zcsng1 \
    && part "ALERT return failed: install replay failed: zcs-ng-front"; }
check "L9 un install rejoué en échec : S4 ; rejoué en échec encore, le retour est dit manqué" t
monde; : > "$T/nginx.d/zcs-ng-2fa.443.conf"
fu "oui\n"
t() { rcis 0 && has "S2: install replayed in configure's order: zcs-ng-front zcs-ng-eas" && ! grep -q 2fa "$W/config-appels"; }
check "L10 un module hors de SERVICES (zcs-ng-2fa), sa route là, n'est pas rejoué" t

# --- step 0: the route complète, nothing to do ------------------------------------------------------------------------
monde; depot zcs-ng-2fa 0.9.5-zcsng6
fu "oui\n"
check "C1 zcs-ng-2fa en retard : route complète" complete "behind outside the services: zcs-ng-2fa"
monde; depot zimbra-core 10.1.21.GA.113.UBUNTU22.64+zcsng2
fu "oui\n"
check "C2 un zimbra-* en retard : route complète" complete "behind outside the services: zimbra-core"
monde; archive "$T/autre.tgz" "zimbra-core=10.1.21.GA.117.UBUNTU22.64+zcsng1"
fu "oui\n" ARCHIVE_ESSAI="$T/autre.tgz"
check "C3 archive changée : route complète" complete "the archive changes zimbra-core (installed $CORE, archive: 10.1.21.GA.117.UBUNTU22.64+zcsng1)"
monde; archive "$T/autre.tgz" "zimbra-core=10.1.21.GA.117.UBUNTU22.64+zcsng1"; fdb set zimbra-core "hi " "$CORE"
fu "oui\n" ARCHIVE_ESSAI="$T/autre.tgz"
check "C3b archive changée, zimbra-core tenu (« hi ») : la route complète dit les versions, pas « hi »" complete "the archive changes zimbra-core (installed $CORE, archive: 10.1.21.GA.117.UBUNTU22.64+zcsng1)"
rm -f "$T/autre.tgz"; sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
monde; echo "Inst libessai1 (1.0-1 Ubuntu:24.04/noble [amd64])" > "$W/scen/apt-sim-plus"
fu "oui\n"
check "C4 un paquet neuf tiré par apt : route complète" complete "apt would do more than upgrade the services (extra: libessai1), see $(last)/services.simulation"
monde; echo "Remv zcs-ng-admin [0.7.3-zcsng1]" > "$W/scen/apt-sim-plus"
fu "oui\n"
check "C5 apt retirerait un paquet : route complète" complete "apt would do more than upgrade the services (removed: zcs-ng-admin), see $(last)/services.simulation"
monde; : > "$W/maintenance.nft"
fu "oui\n"
t() { has "full route: access is closed" && part "access is closed for an upgrade with no known state" && nounit; }
check "C6 accès fermé : route complète, que son pas 0 refuse" t
monde; echo "pas une archive" > "$T/illisible.tgz"; sha256sum "$T/illisible.tgz" | cut -d' ' -f1 > "$T/archive.sum"; world > "$T/monde.avant"
fu "oui\n" ARCHIVE_ESSAI="$T/illisible.tgz"
check "C7 archive illisible : refus, sans instantané demandé" refused "the archive cannot be read, the route cannot be chosen: archive unreadable: $T/illisible.tgz; see why tar does not extract it under $T/tmp, then '$FUC'"
sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
monde; : > "$W/scen/df-plein"; world > "$T/monde.avant"
fu "oui\n"
t() { refused "the archive cannot be read, the route cannot be chosen: space: twice the archive is needed under $T/tmp to read its packages; free some space under $T/tmp, then '$FUC'" && lacks "snapshot"; }
check "C7b pas la place de lire l'archive : refus, sans instantané demandé" t
monde; echo ok > "$W/scen/check"
fu "oui\n" ARCHIVE_ESSAI="$T/absente.tgz"
t() { complete "archive missing: $T/absente.tgz" && rcis 1 && has "ERROR: archive missing: $T/absente.tgz. Nothing has been changed" && lacks "snapshot"; }
check "C7c archive absente : route complète, que son pas 0 refuse aussitôt, sans instantané demandé" t
monde; echo 0000 > "$T/archive.sum"; echo ok > "$W/scen/check"
fu "oui\n"
t() { complete "archive: checksum differs from ARCHIVE_SHA256" && rcis 1 \
    && has "ERROR: archive: checksum differs from ARCHIVE_SHA256. Nothing has been changed" && lacks "snapshot"; }
check "C7d archive d'une autre empreinte : route complète, que son pas 0 refuse aussitôt, sans instantané demandé" t
sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
monde; depot zcs-ng-front 0.4.3-zcsng1; world > "$T/monde.avant"
fu "oui\n"
t() { rcis 0 && has "nothing to update: the archive is the installed one, and none of our packages is behind" \
    && [ ! -e "$(last)/depart" ] && nounit && same_world; }
check "C8 rien en retard : rien à mettre à jour, code 0" t

# --- step 0: the refusals ---------------------------------------------------------------------------------------------
monde; rm -f "$S/configure-gen"; world > "$T/monde.avant"
fu "oui\n"
check "R1 configure-gen absent : refus, qui donne le configure" refused "configure has not run since the installer records it ($S/configure-gen missing); '$FAUX configure $CONF', then '$FUC'"
monde; sed -i 's/^gen .*/gen 0/' "$S/configure-gen"; world > "$T/monde.avant"
fu "oui\n"
check "R2 autre génération : refus" refused "this GA's configure lays down something new (generation 0 at the last configure, $(CMD=configure_gen installer) in the installer)"
monde; cfg_write HSTS_ESSAI=non; world > "$T/monde.avant"
fu "oui\n" HSTS_ESSAI=oui
check "R3 une réponse changée : refus, qui nomme la clé" refused "answer or default value changed since the last configure: HSTS"
monde; cp "$T/archive.tgz" "$T/archive-117.tgz"
fu "non\n" ARCHIVE_ESSAI="$T/archive-117.tgz"
t() { has "services route: only services change (zcs-ng-front); Zimbra does not stop" && lacks "services route refused"; }
check "R4 ARCHIVE seule changée, même contenu : pas de refus de configure-gen" t
rm -f "$T/archive-117.tgz"
monde; : > "$W/malade/zcs-ng-front"; world > "$T/monde.avant"
fu "oui\n"
check "R5 webmail en défaut : refus" refused "zcs-ng-front is not in place and healthy (its route in $T/nginx.d, '$T/sbin/zcs-ng-front-config status'); '$T/sbin/zcs-ng-front-config status' says the fault, '$T/sbin/zcs-ng-front-config install' repairs it; then '$FUC'"
monde; rm -f "$T/nginx.d/zcs-ng-front.443.conf"; world > "$T/monde.avant"
fu "oui\n"
check "R6 route du webmail absente : refus" refused "zcs-ng-front is not in place and healthy"
monde; rm -f "$T/archives/zcs-ng-front_"*; world > "$T/monde.avant"
fu "oui\n"
check "R7 .deb d'avant absent du cache : refus" refused "the .deb of zcs-ng-front 0.4.3-zcsng1 is missing in $T/archives; fetch it again from the publication of the installed GA into $T/archives, then '$FUC'"
monde; cp "$T/archives/zcs-ng-front_0.4.3-zcsng1_amd64.deb" "$T/archives/zcs-ng-front_0.4.3-zcsng1+copie_amd64.deb"; world > "$T/monde.avant"
fu "oui\n"
check "R8 .deb d'avant deux fois : refus" refused "the .deb of zcs-ng-front 0.4.3-zcsng1 is there 2 times in $T/archives"
k=1
for c in "arch|Package, Version or Architecture" "postinst|control member postinst" "prerm|control member prerm on one side only" \
    "contenu|content against md5sums" "conffile|conffiles" "fichier|list of files"; do
    monde; cp "$(mkdeb zcs-ng-front 0.4.3-zcsng1 "${c%%|*}")" "$T/archives/"; world > "$T/monde.avant"
    fu "oui\n"
    check "R9.$k .deb du cache refait sous la même version (${c%%|*}) : refus" refused "the .deb of zcs-ng-front 0.4.3-zcsng1 in $T/archives differs from the installed one (${c#*|})"
    k=$((k + 1))
done
monde; echo echec > "$W/scen/apt-update"; world > "$T/monde.avant"
fu "oui\n"
check "R10 apt-get update en échec : refus" refused "apt lists: apt-get update failed, see $(last)/services-apt-update.log"
monde; echo echec > "$W/scen/apt-sim"; world > "$T/monde.avant"
fu "oui\n"
check "R11 simulation apt en échec : refus" refused "apt simulation failed, see $(last)/services.simulation"

# --- S2, S3, S4: the return -----------------------------------------------------------------------------------------
monde; trois; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"
fu "oui\n"
d=$(last)
t() {
    rcis 1 && part "S2 or S3: failing after 2 s: zcs-ng-front" && has "S4: return done, services healthy at their version from before" \
        && has "Return: done, all the changed services are at their version from before and healthy; what zcs-ng-eas, zcs-ng-gateway have written since S1 is lost. Do not rerun full-upgrade before knowing the cause: it would take the same version again, and do the return again" \
        && ver zcs-ng-front 0.4.3-zcsng1 && ver zcs-ng-eas 0.1.0-zcsng14 && ver zcs-ng-gateway 0.1.0-zcsng3 \
        && [ ! -e "$T/lib/zcs-ng-eas/nouveau" ] && [ "$(cat "$T/lib/zcs-ng-eas/etat")" = a ] && [ "$(grep -c . "$W/actifs")" = 6 ] \
        && [ ! -e "$d/etat-avant" ] && [ ! -e "$d/paquets-avant" ] && [ ! -e "$S/services-en-cours" ] && [ "$(cat "$d/rc")" = 1 ] && nozimbra
}
check "H1 santé KO : retour de tous, état remis, santé OK, code 1, copies et trace effacées" t
t() { grep -qE "^NEEDRESTART_SUSPEND=1 -q -y -o DPkg::Lock::Timeout=600 .* install --no-install-recommends --allow-downgrades $d/paquets-avant/" "$W/apt-appels"; }
cp "$W/apt-appels" "$T/out"
check "H2 le retour passe par apt-get, needrestart suspendu, délai sur le verrou de dpkg, les .deb d'avant" t
monde; trois; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"; grep -vxF zcs-ng-eas.service "$W/actifs" > "$W/actifs.n"; mv "$W/actifs.n" "$W/actifs"
fu "oui\n"
t() { rcis 1 && has "S4: state of zcs-ng-eas put back ($T/lib/zcs-ng-eas)" && [ ! -e "$T/lib/zcs-ng-eas/nouveau" ] \
    && grep -qxF zcs-ng-eas.socket "$W/actifs" && ! grep -qxF zcs-ng-eas.service "$W/actifs" && has "S4: return done, services healthy at their version from before"; }
check "H2b service d'EAS arrêté, ses sockets actives : retour, état remis, seules les sockets relancées" t
monde; depot zcs-ng-eas 0.1.0-zcsng15; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"; : > "$W/sans-socket/zcs-ng-eas"
echo 'grep -v "^zcs-ng-eas" "$ESSAI_T/w/actifs" > "$ESSAI_T/w/actifs.n"; mv "$ESSAI_T/w/actifs.n" "$ESSAI_T/w/actifs"' > "$W/scen/avant-unite"
fu "oui\n"
d=$(last)
t() { rcis 1 && has "On a return, what zcs-ng-eas has written since the start of the upgrade is lost (device sync state, authorisations given)." \
    && [ ! -s "$d/arretes" ] && has "S4: state of zcs-ng-eas put back ($T/lib/zcs-ng-eas)" && [ ! -e "$T/lib/zcs-ng-eas/nouveau" ] \
    && has "Return: done, all the changed services are at their version from before and healthy; what zcs-ng-eas has written since S1 is lost. Do not rerun full-upgrade before knowing the cause: it would take the same version again, and do the return again"; }
check "H2c unités d'EAS arrêtées avant S1 : son état copié puis remis, et le bilan le dit perdu (n16)" t
monde; echo echec > "$W/scen/apt-s2"
fu "oui\n"
t() { rcis 1 && part "S2 or S3: apt-get returned an error, see $(last)/services-apt.log" && has "S4: return done, services healthy at their version from before"; }
check "H3 apt-get en échec en S2 : retour" t
monde; echo "zcs-ng-front 0.4.4-zcsng1" > "$W/casse"; echo 'echo "zcs-ng-front 0.4.3-zcsng1" >> "$ESSAI_T/w/casse"' > "$W/scen/avant-unite"
fu "oui\n"
d=$(last)
t() { rcis 1 && part "ALERT return failed: zcs-ng-front. Zimbra is running, and no snapshot exists for this case" \
    && [ -e "$S/services-en-cours" ] && [ -d "$d/paquets-avant" ] && [ -d "$d/etat-avant" ] && lacks "copies from before erased"; }
check "H4 retour KO : ALERT retour manqué, trace et copies gardées" t
world > "$T/monde.avant"
fu "oui\n"
t() { refused "interrupted services launch ($d), services not healthy: zcs-ng-front failing ($T/sbin/zcs-ng-front-config status); manual return, on $d: apt-get install --allow-downgrades --no-install-recommends $d/paquets-avant/*.deb; then $FUC, which closes the trace"; }
check "H5 relancé après un retour manqué : refus, avec le retour à la main" t
monde; echo refus > "$W/scen/stop"; trois
fu "oui\n"
t() { rcis 1 && part "ERROR: S1: systemctl stop zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service refused; nothing has been upgraded" \
    && [ ! -e "$S/services-en-cours" ] && [ ! -e "$(last)/paquets-avant" ] && ver zcs-ng-front 0.4.3-zcsng1 \
    && grep -qxF "start zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service" "$W/systemctl-appels"; }
check "H6 S1 en échec : unités relancées, copies et trace effacées, rien de monté" t
monde; echo 'fdb set zcs-ng-front "ii " 0.4.3-zcsng2' > "$W/scen/avant-unite"
fu "oui\n"
t() { rcis 1 && part "Services route stopped before S1: versions changed since the reading at the terminal: zcs-ng-front (0.4.3-zcsng2)" && [ ! -e "$S/services-en-cours" ]; }
check "H7 versions changées entre le terminal et l'unité : arrêt avant S1" t

# --- a launch cut in its unit, and its trace ---------------------------------------------------------------------------
monde; trois; echo coupe-avant > "$W/scen/apt-s2"
fu "oui\n"
d=$(last)
t() { [ -e "$S/services-en-cours" ] && [ "$(kv_t)" = "$d" ] && [ ! -e "$d/rc" ] && ! grep -qxF zcs-ng-eas.socket "$W/actifs" && ver zcs-ng-front 0.4.3-zcsng1; }
kv_t() { sed -n 's/^DIR=//p' "$S/services-en-cours"; }
check "K1 unité tuée en S2 : la trace reste, EAS arrêté" t
rm -f "$W/scen/apt-s2"; cp -r "$W" "$T/w-coupe"; cp -r "$S" "$T/s-coupe"; cp -r "$T/lib" "$T/lib-coupe"
fu "non\n"
t() { rcis 1 && has "interrupted services launch ($d): services healthy; trace closed ($d/coupe-vue), copies from before erased" \
    && has "ERROR: answer other than 'yes'. Nothing has been changed, apart from the closure of the trace, said above" \
    && [ ! -e "$S/services-en-cours" ] && [ -e "$d/coupe-vue" ] && [ ! -e "$d/etat-avant" ] && [ ! -e "$d/paquets-avant" ] \
    && grep -qxF zcs-ng-eas.socket "$W/actifs" && grep -qxF zcs-ng-gateway.socket "$W/actifs"; }
check "K2 relancé : versions d'avant, unités relancées d'abord (n11), services sains, trace close" t
recoupe() { rm -rf "$W" "$S" "$T/lib"; cp -r "$T/w-coupe" "$W"; cp -r "$T/s-coupe" "$S"; cp -r "$T/lib-coupe" "$T/lib"; }
recoupe; echo "The following packages are only half configured: zcs-ng-front" > "$W/audit"; world > "$T/monde.avant"
fu "oui\n"
check "K3 dpkg --audit non vide : la trace reste, refus" refused "interrupted services launch ($d), services not healthy: dpkg --audit: The following packages are only half configured: zcs-ng-front"
recoupe; fdb set zcs-ng-front "iF " 0.4.3-zcsng1; world > "$T/monde.avant"
fu "oui\n"
check "K4 un service hors de « ii » : refus" refused "interrupted services launch ($d), services not healthy: zcs-ng-front in state 'iF' for dpkg"
recoupe; fdb set zcs-ng-front "hi " 0.4.3-zcsng1; world > "$T/monde.avant"
fu "oui\n"
t() { ! grep -qF "in state 'hi'" "$T/out" && [ ! -e "$S/services-en-cours" ] && [ -e "$d/coupe-vue" ]; }
check "K4b un service tenu (« hi ») compte comme installé à la clôture de la trace" t
monde; trois; echo coupe-apres > "$W/scen/apt-s2"
fu "oui\n"
d=$(last); rm -f "$W/scen/apt-s2"; world > "$T/monde.avant"
fu "oui\n"
t() { refused "interrupted services launch ($d), services not healthy: zcs-ng-eas failing ($T/sbin/zcs-ng-eas-config status); zcs-ng-gateway failing ($T/sbin/zcs-ng-gateway-config status); manual return, on $d: systemctl stop zcs-ng-eas.socket zcs-ng-eas-admin.socket zcs-ng-eas.service; $T/lib/zcs-ng-eas replaced by $d/etat-avant/zcs-ng-eas (cp -a);" \
    && ! grep -qxF zcs-ng-eas.socket "$W/actifs"; }
check "K5 coupé après le changement des versions : unités pas relancées, refus avec le retour à la main" t
recoupe; archive "$T/autre.tgz" "zimbra-core=10.1.21.GA.117.UBUNTU22.64+zcsng1"; : > "$W/malade/zcs-ng-admin"
fu "oui\n" ARCHIVE_ESSAI="$T/autre.tgz"
t() { complete "the archive changes zimbra-core (installed $CORE, archive: 10.1.21.GA.117.UBUNTU22.64+zcsng1)" \
    && has "ALERT interrupted services launch ($d): this route reinstalls the modules at their GA version; the state from before that launch is not put back; it closes the trace at its end if the services are healthy" \
    && [ -e "$S/services-en-cours" ]; }
check "K6 trace pas saine et archive changée : route complète, qui dit la trace" t
recoupe; archive "$T/autre.tgz" "zimbra-core=10.1.21.GA.117.UBUNTU22.64+zcsng1"; : > "$W/malade/zcs-ng-admin"; echo ok > "$W/scen/check"
fu "essai\nnon\n" ARCHIVE_ESSAI="$T/autre.tgz"
t() { al="ALERT interrupted services launch ($d): this route reinstalls the modules at their GA version; the state from before that launch is not put back; it closes the trace at its end if the services are healthy"
    rcis 1 && has "ALERT of step 0, to read before continuing:" && has "  $al" && lacks "No ALERT at step 0." \
    && grep -qxF "$al" "$(last)/alertes-pas0" && has "ERROR: answer other than 'yes'. Nothing has been changed" && nounit; }
check "K6b la même, son pas 0 fini : l'ALERT de la trace est dans alertes-pas0, et le 0c la redit (n13)" t
rm -f "$T/autre.tgz"; sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
# The end of the route complète (from step 5, the report alone), with the trace of a launch cut before.
unit5() {
    local u=$S/full-upgrade/20261128-999999
    mkdir -p "$u" "$S/maj"; echo 5 > "$u/depart"; echo fluid-ng-full-upgrade-essai > "$u/unite"
    printf '%s\n' ETAT=fait FERME=hier "DIR=$S/maj/p1" > "$S/maj/etat"
    FLUIDNG_FULL_UPGRADE_DIR=$u bash -c '. "$1/fonctions.sh"; . "$1/reglages.sh"; full_upgrade_unit' "$FAUX" "$T" > "$T/out" 2>&1
    RC=$?; U5=$u
}
recoupe; unit5
t() { has "interrupted services launch ($d): services healthy; trace closed ($d/coupe-vue), copies from before erased" \
    && part "== step 5: report" && [ ! -e "$S/services-en-cours" ] && grep -qxF status "$W/appels"; }
check "K7 fin de la route complète : la trace close, services sains" t
recoupe; : > "$W/malade/zcs-ng-admin"; unit5
t() { part "ALERT interrupted services launch ($d), services not healthy: zcs-ng-admin failing" && [ -e "$S/services-en-cours" ] \
    && grep -qF "ALERT interrupted services launch ($d), services not healthy: zcs-ng-admin failing" "$U5/pas-relance.log"; }
check "K8 fin de la route complète, services pas sains : ALERT, dans pas-relance.log aussi ; la trace reste" t
recoupe; echo 1 > "$W/lent/zcs-ng-admin"
fu "non\n"
t() { has "interrupted services launch ($d): services healthy; trace closed ($d/coupe-vue), copies from before erased" \
    && [ "$(cat "$W/lent/zcs-ng-admin")" = 0 ] && [ ! -e "$S/services-en-cours" ]; }
check "K9 clôture : un service qui répond après un premier status en échec est attendu, comme en S3 (n14)" t
recoupe; mkdir -p "$T/ailleurs"; mv "$d" "$T/ailleurs/"; e=$T/ailleurs/${d##*/}; printf 'DIR=%s\n' "$e" > "$S/services-en-cours"
world > "$T/monde.avant"
fu "oui\n"
t() { refused "trace $S/services-en-cours: 'DIR=$e' is not a launch of full-upgrade under $S/full-upgrade; read it, then erase it by hand" \
    && [ -d "$e/etat-avant" ] && [ -d "$e/paquets-avant" ]; }
check "K10 DIR de la trace hors des lancements : refus, ses copies laissées (n17)" t
rm -rf "$T/ailleurs"

# --- the empty packages of transition (GA 140: the services are fluid-ng-*, with zcs-ng-* beside them, empty) -----------
# A server of the renaming: fluid-ng-front and -admin installed, each with its empty zcs-ng-X (Pre-Depends exact on it),
# the repository one version ahead of all four. The empty package goes up with its service: no « hors des services », no
# « en plus », no health of its own, and the return puts it back too.
export PREFIXE_ESSAI=fluid-ng MODULES_ESSAI="fluid-ng-front fluid-ng-admin"
monde_fluide() {
    rm -rf "$W" "$S" "$T/lib" "$T/archives" "$T/info" "$T/nginx.d" "$T/tmp" "$T/horloge"
    mkdir -p "$W/scen" "$W/malade" "$W/lent" "$W/sans-socket" "$W/conffiles" "$S" "$T/lib" "$T/archives" "$T/info" "$T/nginx.d" "$T/tmp"
    : > "$S/verrou"; : > "$W/dpkg"; : > "$W/repo"; : > "$W/appels"; : > "$W/actifs"
    installe zimbra-core "$CORE"; installe fluid-ng-front 0.5.0-fluidng1; installe fluid-ng-admin 0.9.0-fluidng1
    installe zcs-ng-front 0.5.0-zcsng1; installe zcs-ng-admin 0.9.0-zcsng1
    local p; for p in zimbra-core fluid-ng-front fluid-ng-admin zcs-ng-front zcs-ng-admin; do depot "$p" "$(fdb version "$p")"; done
    depot fluid-ng-front 0.6.0-fluidng1; depot fluid-ng-admin 0.10.0-fluidng1
    depot zcs-ng-front 0.6.0-zcsng1; depot zcs-ng-admin 0.10.0-zcsng1
    printf '%s\n' "zcs-ng-front fluid-ng-front" "zcs-ng-admin fluid-ng-admin" > "$W/vides"
    for p in fluid-ng-front fluid-ng-admin; do : > "$T/nginx.d/$p.443.conf"; done
    [ -e "$T/archive.tgz" ] || archive "$T/archive.tgz" "zimbra-core=$CORE"
    sha256sum "$T/archive.tgz" | cut -d' ' -f1 > "$T/archive.sum"
    cfg_write
}
monde_fluide; world > "$T/monde.avant"
fu "oui\n"
d=$(last)
t() {
    rcis 0 && part "services route: only services change (" && lacks "full route:" \
        && has "  fluid-ng-front: 0.5.0-fluidng1 -> 0.6.0-fluidng1" && has "  fluid-ng-admin: 0.9.0-fluidng1 -> 0.10.0-fluidng1" \
        && has "  zcs-ng-front: 0.5.0-zcsng1 -> 0.6.0-zcsng1" && has "  zcs-ng-admin: 0.9.0-zcsng1 -> 0.10.0-zcsng1" \
        && has "S3: services healthy at their new version" && has "Return: none, there is no need for one" \
        && ver fluid-ng-front 0.6.0-fluidng1 && ver fluid-ng-admin 0.10.0-fluidng1 \
        && ver zcs-ng-front 0.6.0-zcsng1 && ver zcs-ng-admin 0.10.0-zcsng1
}
check "V1 services avec leurs paquets vides : route services, les quatre montés, aucun « hors des services » ni « en plus »" t
t() { [ "$(wc -l < "$d/services")" = 4 ] && [ ! -e "$S/services-en-cours" ] && nozimbra \
    && grep -q -- "--only-upgrade .*zcs-ng-front" "$W/apt-appels" && grep -q -- "--only-upgrade .*fluid-ng-front" "$W/apt-appels"; }
cp "$d/services" "$T/out"
check "V2 le plan porte les vides (leurs versions) ; une seule opération apt-get les monte" t
t() { ! grep -q '^zcs-ng-.*-config' "$W/config-appels" 2>/dev/null; }
cp "$W/config-appels" "$T/out" 2>/dev/null || : > "$T/out"
check "V3 le vide n'a ni install rejoué ni santé : aucun zcs-ng-<module>-config appelé" t
monde_fluide; echo "fluid-ng-admin 0.10.0-fluidng1" > "$W/casse"
fu "oui\n"
t() { rcis 1 && part "S2 or S3: failing after" && has "S4: return done, services healthy at their version from before" \
    && ver fluid-ng-front 0.5.0-fluidng1 && ver fluid-ng-admin 0.9.0-fluidng1 \
    && ver zcs-ng-front 0.5.0-zcsng1 && ver zcs-ng-admin 0.9.0-zcsng1; }
check "V4 santé en défaut : le retour remet aussi les paquets vides à leur version d'avant" t
monde_fluide; depot fluid-ng-front 0.5.0-fluidng1; echo ok > "$W/scen/check"
fu "non\n"
t() { has "full route: behind outside the services: zcs-ng-front" && nounit; }
check "V5 un vide en retard sans son service dans le plan n'est pas masqué : route complète" t
# The migrator: a script of ours that the services' Pre-Depends ask for (admin 0.17.0, front 0.13.0 want fluid-ng-migrer >= 0.1.3),
# in SERVICES_SCRIPT. It goes up with the services on the services route: no « hors des services », no route or health of its own,
# and the return puts it back too.
monde_migrateur() {
    monde_fluide
    installe fluid-ng-migrer 0.1.2-fluidng1; depot fluid-ng-migrer 0.1.2-fluidng1; depot fluid-ng-migrer 0.1.3-fluidng1
}
monde_migrateur
fu "oui\n"
t() {
    rcis 0 && part "services route: only services change (" && lacks "full route:" && lacks "behind outside the services" \
        && has "  fluid-ng-migrer: 0.1.2-fluidng1 -> 0.1.3-fluidng1" && has "S3: services healthy at their new version" \
        && ver fluid-ng-migrer 0.1.3-fluidng1 && ver fluid-ng-front 0.6.0-fluidng1 && ver fluid-ng-admin 0.10.0-fluidng1
}
check "M1 le migrateur monte avec les services : route services, plan et versions, aucun « hors des services »" t
t() { ! grep -q 'fluid-ng-migrer' "$W/config-appels" 2>/dev/null && ! grep -q 'fluid-ng-migrer' "$W/systemctl-appels" 2>/dev/null; }
cp "$W/config-appels" "$T/out" 2>/dev/null || : > "$T/out"
check "M2 le migrateur n'a ni install rejoué, ni santé, ni unité à arrêter" t
monde_migrateur; echo "fluid-ng-admin 0.10.0-fluidng1" > "$W/casse"
fu "oui\n"
t() { rcis 1 && part "S2 or S3: failing after" && has "S4: return done, services healthy at their version from before" \
    && ver fluid-ng-migrer 0.1.2-fluidng1 && ver fluid-ng-front 0.5.0-fluidng1 && ver fluid-ng-admin 0.9.0-fluidng1; }
check "M3 santé en défaut : le retour remet aussi le migrateur à sa version d'avant" t
# A package of ours outside both lists is still refused: the exception is the migrator's, nothing more.
monde_migrateur; installe fluid-ng-office 0.1.0-fluidng1; depot fluid-ng-office 0.1.0-fluidng1; depot fluid-ng-office 0.2.0-fluidng1
fu "non\n"
t() { has "full route: behind outside the services: fluid-ng-office" && nounit; }
check "M4 un autre paquet de la ligne en retard reste « hors des services » : route complète" t
# The gateway of a migrated server: fluid-ng-gateway with its state and its three sockets, and beside it the empty
# zcs-ng-gateway, whose old directory is the link the migrator left to the new one. The route stops, copies and puts back
# the state of the service, and does nothing for the empty package.
GW="fluid-ng-front fluid-ng-admin fluid-ng-gateway"
monde_passerelle() {
    monde_fluide
    installe fluid-ng-gateway 0.2.2-fluidng1; installe zcs-ng-gateway 0.2.2-zcsng1
    local p; for p in fluid-ng-gateway zcs-ng-gateway; do depot "$p" "$(fdb version "$p")"; done
    depot fluid-ng-gateway 0.3.0-fluidng1; depot zcs-ng-gateway 0.3.0-zcsng1
    echo "zcs-ng-gateway fluid-ng-gateway" >> "$W/vides"
    : > "$T/nginx.d/fluid-ng-gateway.443.conf"
    mkdir -p "$T/lib/fluid-ng-gateway"; echo b > "$T/lib/fluid-ng-gateway/grants"; ln -s fluid-ng-gateway "$T/lib/zcs-ng-gateway"
    # The 0.2.2 has no admin socket: three units run.
    printf '%s\n' fluid-ng-gateway.socket fluid-ng-gateway-front.socket fluid-ng-gateway.service > "$W/actifs"
    cfg_write MODULES_ESSAI="$GW"
}
monde_passerelle
fu "oui\n" MODULES_ESSAI="$GW"
t() {
    rcis 0 && part "S1: fluid-ng-gateway: fluid-ng-gateway.socket fluid-ng-gateway-front.socket fluid-ng-gateway.service stopped, state copied" \
        && lacks "S1: zcs-ng-gateway" && part "On a return, what fluid-ng-gateway has written" && lacks "zcs-ng-gateway has" \
        && has "S3: services healthy at their new version" && ver fluid-ng-gateway 0.3.0-fluidng1 && ver zcs-ng-gateway 0.3.0-zcsng1 \
        && grep -qxF "stop fluid-ng-gateway.socket fluid-ng-gateway-front.socket fluid-ng-gateway.service" "$W/systemctl-appels" \
        && ! grep -q "zcs-ng-gateway" "$W/systemctl-appels" && grep -qxF fluid-ng-gateway-admin.socket "$W/actifs"
}
check "W1 la passerelle sous les noms fluid-ng : S1 arrête les trois unités de la 0.2.2 et copie son état ; rien pour le vide ; la 0.3.0 lance son socket d'administration à son install" t
monde_passerelle; echo "fluid-ng-gateway 0.3.0-fluidng1" > "$W/casse"
fu "oui\n" MODULES_ESSAI="$GW"
t() {
    rcis 1 && part "S4: state of fluid-ng-gateway put back" && lacks "state of zcs-ng-gateway" \
        && part "S4: return done, services healthy at their version from before" && ver fluid-ng-gateway 0.2.2-fluidng1 && ver zcs-ng-gateway 0.2.2-zcsng1 \
        && [ "$(cat "$T/lib/fluid-ng-gateway/grants")" = b ] && [ ! -e "$T/lib/fluid-ng-gateway/nouveau" ] \
        && [ -L "$T/lib/zcs-ng-gateway" ] && [ "$(readlink "$T/lib/zcs-ng-gateway")" = fluid-ng-gateway ] \
        && grep -qxF "stop fluid-ng-gateway.socket fluid-ng-gateway-front.socket fluid-ng-gateway-admin.socket fluid-ng-gateway.service" "$W/systemctl-appels" \
        && ! grep -qxF fluid-ng-gateway-admin.socket "$W/actifs" && ! grep -q "^start .*admin.socket" "$W/systemctl-appels" \
        && grep -qxF fluid-ng-gateway.service "$W/actifs"
}
check "W2 retour : S4 arrête les quatre unités, le socket d'administration ne tourne plus et ne repart pas ; l'état remis, les trois unités de la 0.2.2 relancées, le lien de l'ancien nom intact" t
unset PREFIXE_ESSAI MODULES_ESSAI

# --- the spell checker: in the closed list, with no route in nginx, its file of settings its « route » ----------
# No state, no unit stopped, no route in nginx: it is in place when its file of settings is there (the test of its own
# postinst, which replays its install on an update), and healthy when its status says so. SP: the world's modules.
SP="zcs-ng-front zcs-ng-admin zcs-ng-eas zcs-ng-gateway zcs-ng-2fa zcs-ng-spell"
monde_correcteur() {
    monde
    installe zcs-ng-spell 0.1.0-zcsng1; depot zcs-ng-spell 0.1.0-zcsng1; depot zcs-ng-front 0.4.3-zcsng1
    echo "conf" > "$T/spell.conf"
    cfg_write MODULES_ESSAI="$SP"
}
export MODULES_ESSAI="$SP"
monde_correcteur; depot zcs-ng-spell 0.1.1-zcsng1; world > "$T/monde.avant"
fu "oui\n"
d=$(last)
t() {
    rcis 0 && has "services route: only services change (zcs-ng-spell); Zimbra does not stop" && lacks "full route:" \
        && has "  zcs-ng-spell: 0.1.0-zcsng1 -> 0.1.1-zcsng1" && has "S2: install replayed in configure's order: zcs-ng-spell" \
        && has "S3: services healthy at their new version" && ver zcs-ng-spell 0.1.1-zcsng1 && ver zcs-ng-front 0.4.3-zcsng1 \
        && [ "$(wc -l < "$d/services")" = 1 ] && [ ! -e "$d/etat-avant/zcs-ng-spell" ] && [ ! -e "$S/services-en-cours" ] \
        && ! grep -q stop "$W/systemctl-appels" 2>/dev/null && nozimbra && [ "$(cat "$d/rc")" = 0 ]
}
check "P1 le correcteur seul en retard, en marche : route services, son paquet monte, rien arrêté, Zimbra non plus, install rejoué" t
t() { [ "$(cat "$T/lib/zcs-ng-eas/etat")" = a ] && [ ! -e "$T/lib/zcs-ng-eas/nouveau" ] && ! grep -q 'zcs-ng-eas-config\|zcs-ng-front-config' "$W/config-appels"; }
cp "$W/config-appels" "$T/out"
check "P2 le correcteur ne fait rien rejouer de plus : ni le webmail ni EAS (avant lui dans l'ordre, rien de changé)" t
monde_correcteur; depot zcs-ng-spell 0.1.1-zcsng1; depot zcs-ng-front 0.4.4-zcsng1
fu "oui\n"
d=$(last)
t() {
    rcis 0 && part "services route: only services change (" && part "zcs-ng-spell" && part "zcs-ng-front" \
        && has "S2: install replayed in configure's order: zcs-ng-front zcs-ng-eas zcs-ng-spell" \
        && ver zcs-ng-spell 0.1.1-zcsng1 && ver zcs-ng-front 0.4.4-zcsng1 && [ "$(wc -l < "$d/services")" = 2 ] && nozimbra
}
check "P3 le correcteur avec le webmail : un plan de deux, les installs rejoués dans l'ordre de configure, le correcteur après le webmail" t
monde_correcteur; depot zcs-ng-spell 0.1.1-zcsng1; rm -f "$T/spell.conf"; world > "$T/monde.avant"
fu "oui\n"
check "P4 le correcteur en retard mais coupé (fichier de réglages absent) : refus, comme un autre service" refused "zcs-ng-spell is not in place and healthy (its file of settings $T/spell.conf, '$T/sbin/zcs-ng-spell-config status'); '$T/sbin/zcs-ng-spell-config status' says the fault, '$T/sbin/zcs-ng-spell-config install' repairs it; then '$FUC'"
monde_correcteur; depot zcs-ng-spell 0.1.1-zcsng1; : > "$W/malade/zcs-ng-spell"; world > "$T/monde.avant"
fu "oui\n"
check "P5 le correcteur en retard, en défaut (status non nul) : refus" refused "zcs-ng-spell is not in place and healthy"
monde_correcteur; depot zcs-ng-spell 0.1.1-zcsng1; echo "zcs-ng-spell 0.1.1-zcsng1" > "$W/casse"
fu "oui\n"
t() { rcis 1 && part "S2 or S3: failing after" && has "S4: return done, services healthy at their version from before" && ver zcs-ng-spell 0.1.0-zcsng1; }
check "P6 le correcteur monté en défaut : le retour le remet à sa version d'avant, sain" t
unset MODULES_ESSAI
# Its empty package of transition (zcs-ng-spell beside fluid-ng-spell) goes up with it, as the others'.
SPF="fluid-ng-front fluid-ng-admin fluid-ng-spell"
export PREFIXE_ESSAI=fluid-ng MODULES_ESSAI="$SPF"
monde_fluide
depot fluid-ng-front 0.5.0-fluidng1; depot fluid-ng-admin 0.9.0-fluidng1; depot zcs-ng-front 0.5.0-zcsng1; depot zcs-ng-admin 0.9.0-zcsng1
installe fluid-ng-spell 0.1.0-fluidng1; installe zcs-ng-spell 0.1.0-zcsng1
depot fluid-ng-spell 0.2.0-fluidng1; depot zcs-ng-spell 0.2.0-zcsng1
echo "zcs-ng-spell fluid-ng-spell" >> "$W/vides"; echo "conf" > "$T/spell.conf"
cfg_write MODULES_ESSAI="$SPF" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
d=$(last)
t() {
    rcis 0 && part "services route: only services change (" && lacks "full route:" \
        && has "  fluid-ng-spell: 0.1.0-fluidng1 -> 0.2.0-fluidng1" && has "  zcs-ng-spell: 0.1.0-zcsng1 -> 0.2.0-zcsng1" \
        && has "S2: install replayed in configure's order: fluid-ng-spell" \
        && ver fluid-ng-spell 0.2.0-fluidng1 && ver zcs-ng-spell 0.2.0-zcsng1 && [ "$(wc -l < "$d/services")" = 2 ] \
        && ! grep -q '^zcs-ng-spell-config' "$W/config-appels" && nozimbra
}
check "P7 sous les noms fluid-ng : le vide zcs-ng-spell monte avec fluid-ng-spell, sans install ni santé à lui" t
unset PREFIXE_ESSAI MODULES_ESSAI

# --- S4 and the internal names: the renaming undone before the packages go back (route 154 -> 156 with the webmail failing) ----
# The migrator's « interne-retour » is a fake that records, with the version of the package at its call (the new one while the
# packages have not gone back), and that fails on W/scen/migrer-echec. The table gives the old units of a package; the step acts
# only when the .deb from before carries one of them ($T/avec-anciens/<package> makes the fake .deb carry it).
cat > "$B/migrer-fake" <<'EOF'
#!/bin/bash
W=$ESSAI_T/w
[ "$1" = interne-retour ] || exit 2
v=$(awk -F'\t' -v p="$2" '$1 == p { print $3 }' "$W/dpkg")
echo "interne-retour $2 $v" >> "$W/migrer-appels"
[ ! -e "$W/scen/migrer-echec" ] || exit 1
exit 0
EOF
chmod +x "$B/migrer-fake"
printf 'unité\tfluid-ng-front-sante.socket\tfluid-ng-front-health.socket\nunité\tfluid-ng-admin-acme-defi.socket\tfluid-ng-admin-acme-challenge.socket\nsocket\t/run/fluid-ng-front/sante.sock\t/run/fluid-ng-front/health.sock\n' > "$T/noms.tsv"
renomme() { mkdir -p "$T/migrer-etat"; for p; do echo "etat avant" > "$T/migrer-etat/$p.interne"; done; : > "$W/migrer-appels"; }
anciens() { rm -rf "${T:?}/avec-anciens"; [ "${1:-}" = non ] || { mkdir -p "$T/avec-anciens"; : > "$T/avec-anciens/fluid-ng-front"; : > "$T/avec-anciens/fluid-ng-admin"; }; }
sans_memoire() { rm -rf "${T:?}/migrer-etat"; }
export PREFIXE_ESSAI=fluid-ng MODULES_ESSAI="fluid-ng-front fluid-ng-admin"
sans_memoire; anciens; monde_fluide; renomme fluid-ng-front fluid-ng-admin
echo "fluid-ng-front 0.6.0-fluidng1" > "$W/casse"
cfg_write MODULES_ESSAI="fluid-ng-front fluid-ng-admin" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
t() {
    rcis 1 && part "S2 or S3: failing after" && has "S4: return done, services healthy at their version from before" \
        && grep -qxF "interne-retour fluid-ng-front 0.6.0-fluidng1" "$W/migrer-appels" && grep -qxF "interne-retour fluid-ng-admin 0.10.0-fluidng1" "$W/migrer-appels" \
        && part "S4: internal names of fluid-ng-front put back" && part "S4: old socket units closed before the replay: fluid-ng-front-sante.socket fluid-ng-admin-acme-defi.socket" \
        && grep -qxF "stop fluid-ng-front-sante.socket" "$W/systemctl-appels" && grep -qxF "stop fluid-ng-admin-acme-defi.socket" "$W/systemctl-appels" \
        && ver fluid-ng-front 0.5.0-fluidng1 && ver fluid-ng-admin 0.9.0-fluidng1
}
check "X1 retour après un échec du webmail : interne-retour de l'admin et du webmail AVANT que les paquets redescendent, puis les anciens sockets fermés" t
sans_memoire; anciens; monde_fluide; renomme fluid-ng-front fluid-ng-admin
echo "fluid-ng-front 0.6.0-fluidng1" > "$W/casse"; : > "$W/scen/migrer-echec"
cfg_write MODULES_ESSAI="fluid-ng-front fluid-ng-admin" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
t() {
    rcis 1 && part "ALERT S4: the way back of the internal names of fluid-ng-front failed" && has "S4: return done, services healthy at their version from before" \
        && ver fluid-ng-front 0.5.0-fluidng1 && ver fluid-ng-admin 0.9.0-fluidng1
}
check "X2 interne-retour en échec : dit en ALERT, le retour va jusqu'au bout et les paquets redescendent" t
sans_memoire; anciens non; monde_fluide; : > "$W/migrer-appels"
echo "fluid-ng-front 0.6.0-fluidng1" > "$W/casse"
cfg_write MODULES_ESSAI="fluid-ng-front fluid-ng-admin" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
t() {
    rcis 1 && has "S4: return done, services healthy at their version from before" && [ ! -s "$W/migrer-appels" ] \
        && ! grep -qxF "stop fluid-ng-front-sante.socket" "$W/systemctl-appels" && lacks "old socket units closed"
}
check "X3 un serveur sans renommage (pas de mémoire du migrateur) : aucun appel du migrateur, aucun ancien socket touché" t
sans_memoire; anciens non; monde_fluide; renomme fluid-ng-front fluid-ng-admin
echo "fluid-ng-front 0.6.0-fluidng1" > "$W/casse"
cfg_write MODULES_ESSAI="fluid-ng-front fluid-ng-admin" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
t() {
    rcis 1 && has "S4: return done, services healthy at their version from before" && [ ! -s "$W/migrer-appels" ] \
        && ! grep -qxF "stop fluid-ng-front-sante.socket" "$W/systemctl-appels" && ! grep -qxF "stop fluid-ng-admin-acme-defi.socket" "$W/systemctl-appels" \
        && lacks "S4: internal names of" && lacks "old socket units closed" && ver fluid-ng-front 0.5.0-fluidng1
}
check "X5 mémoire du migrateur présente (un serveur passé par la 155) mais le .deb d'avant déjà aux noms neufs : aucun appel, aucun socket fermé, S4 comme avant" t
rm -f "$B/migrer-fake"
sans_memoire; anciens; monde_fluide; renomme fluid-ng-front fluid-ng-admin
echo "fluid-ng-front 0.6.0-fluidng1" > "$W/casse"
cfg_write MODULES_ESSAI="fluid-ng-front fluid-ng-admin" PREFIXE_ESSAI=fluid-ng
fu "oui\n"
t() { rcis 1 && has "S4: return done, services healthy at their version from before" && lacks "S4: internal names of" && ver fluid-ng-front 0.5.0-fluidng1; }
check "X4 migrateur absent (route depuis une GA sans lui) : S4 passe comme avant" t
# The return by hand (sv_manual_return): « interne-retour » before the apt-get, under the same condition.
printf '#!/bin/bash\nexit 0\n' > "$B/migrer-fake"; chmod +x "$B/migrer-fake"
sans_memoire; anciens; monde_fluide; renomme fluid-ng-front
LD=$T/lancement; mkdir -p "$LD/paquets-avant"; cp "$(mkdeb fluid-ng-front 0.5.0-fluidng1)" "$LD/paquets-avant/"
echo "fluid-ng-front 0.5.0-fluidng1 0.6.0-fluidng1 /x/fluid-ng-front_0.5.0-fluidng1_amd64.deb aaaa" > "$LD/services"
CMD="sv_manual_return $LD" installer > "$T/out" 2>&1; RC=$?
t() { part "$B/migrer-fake interne-retour fluid-ng-front $T/noms.tsv; apt-get install --allow-downgrades" && part "; systemctl daemon-reload; systemctl stop fluid-ng-front-sante.socket;" ; }
check "X6 retour à la main : le pas interne-retour est dit avant l'apt-get quand le .deb d'avant porte un ancien nom et que la mémoire est là" t
anciens non; rm -rf "${LD:?}/paquets-avant"; mkdir -p "$LD/paquets-avant"; cp "$(mkdeb fluid-ng-front 0.5.0-fluidng1)" "$LD/paquets-avant/"
CMD="sv_manual_return $LD" installer > "$T/out" 2>&1; RC=$?
t() { part "apt-get install --allow-downgrades" && lacks "interne-retour" && lacks "daemon-reload"; }
check "X7 retour à la main : rien d'interne-retour quand le .deb d'avant est aux noms neufs" t
sans_memoire; anciens non
unset PREFIXE_ESSAI MODULES_ESSAI

echo "services-essai : $ok ok, $ko ÉCHEC"
[ "$ko" = 0 ]
