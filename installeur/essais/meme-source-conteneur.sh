#!/bin/bash
# Inside a throwaway noble or jammy container, as root (started by installeur/essais/mise-a-jour.sh): two binaries of
# one source in our repository, only one of them installed above it, as zimbra-openldap-lib and zimbra-lmdb (source
# openldap). Since apt 2.5.2 (noble has 2.8), installing or upgrading a binary takes the other installed binaries of
# its source to their candidate when that candidate comes from the same source version (APT::Get::Upgrade-By-Source-
# Package, on by default; apt-pkg/depcache.cc, MarkInstall_UpgradeOtherBinaries). Our repository's pin (1001) makes
# that candidate ours, lower: a request for a component that needs the library takes the kept package down, though no
# dependency asks for it (VM GA.9 -> GA.10, 2026-11-10). The pin of the kept packages, 00-fluid-ng-above, makes the
# installed version its candidate, and is what stops it. jammy's apt (2.4) does not do it: there, the same essays
# say so. The installer's own functions, loaded from it (everything above its command dispatch), on this apt.
set -uo pipefail
I=/w/installeur/fluid-ng-installer
OUT=/w/out
echec=0
exec > >(tee "$OUT/essai.log") 2>&1
export DEBIAN_FRONTEND=noninteractive

attendu() { # attendu <label> <code> <pattern> -- command…: as in mise-a-jour-conteneur.sh
  local label=$1 want=$2 pattern=$3 out rc; shift 4
  out=$("$@" 2>&1); rc=$?
  printf '%s\n' "== $label" "$out" >> "$OUT/sorties.log"
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"
  else echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -n 15; echec=1; fi
}
vrai() { # vrai <label> -- command…: in this shell, the installer's functions with it
  local label=$1; shift 2
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "ÉCHEC $label"; echec=1; fi
}
version() { dpkg-query -W -f='${db:Status-Abbrev}${Version}' "$1" 2>/dev/null | tr -s ' ' ' '; }
AP=/etc/apt/preferences.d/00-fluid-ng-above
tenu() { # tenu <package> <version>: held there by the pin, in 1002, its candidate
  grep -A1 -x "Package: $1" "$AP" | grep -qxF "Pin: version $2" && LC_ALL=C apt-cache policy "$1" > /tmp/pt \
    && grep -qxF " *** $2 1002" /tmp/pt && grep -qxF "  Candidate: $2" /tmp/pt
}

APT_VERSION=$(dpkg-query -W -f='${Version}' apt)
SERIE=$(. /etc/os-release && echo "$VERSION_CODENAME")
if dpkg --compare-versions "$APT_VERSION" ge 2.5.2; then PAR_SOURCE=1; else PAR_SOURCE=0; fi
if [ $PAR_SOURCE = 1 ]; then echo "série $SERIE, apt $APT_VERSION : monte ensemble les paquets d'une même source"
else echo "série $SERIE, apt $APT_VERSION : ne monte pas ensemble les paquets d'une même source"; fi

# --- The installer's functions and settings, without its command dispatch ----------------------------------------
# shellcheck disable=SC1090
source <(sed '/^cmd=\${1:-}; conf=\${2:-}$/,$d' "$I")
# The installer runs under umask 077; apt reads a file: repository as _apt.
umask 022
vrai "l'installeur chargé jusqu'à ses commandes : les fonctions des paquets au-dessus là" -- \
  declare -F above_split above_pin apt_simulation_repo repo_up_simulation repo_apt above_status

# --- Our repository, at 1001: the source zimbra-essai-openldap gives the library and zimbra-lmdb-essai; a component ----
# needs the library, as zimbra-ldap-components. Installed from it, then zimbra-lmdb-essai rebuilt by hand above it, at
# the same upstream version (as on the VM GA.10): zimbra-lmdb* is never aligned, it is kept.
R=/essai/depot; L=/essai/local; X=/essai/archive
O=1zimbra10.0b2+zcsng1; OR='1zimbra10\.0b2\+zcsng1'; H=2.5.20-9essai
# The source a revision up, still below H.
O2=2zimbra10.0b2+zcsng1; O2R='2zimbra10\.0b2\+zcsng1'
mkdir -p "$R" "$L" "$X/packages"
paquet() { # paquet <dir> <name> <version> <source> [Depends]
  local d; d=$(mktemp -d); mkdir -p "$d/DEBIAN"
  { echo "Package: $2"; echo "Source: $4"; echo "Version: $3"; echo "Architecture: amd64"
    echo "Maintainer: essai <essai@example.invalid>"; [ -z "${5:-}" ] || echo "Depends: $5"; echo "Description: paquet factice"; } > "$d/DEBIAN/control"
  dpkg-deb --root-owner-group -Zxz --build "$d" "$1/${2}_${3}_amd64.deb" > /dev/null; rm -rf "$d"
}
depot() { # depot <version of the source>: the two binaries of the source at that version, and the component
  local f
  rm -f "$R"/*.deb
  paquet "$R" zimbra-openldap-essai-lib "$1" zimbra-essai-openldap
  paquet "$R" zimbra-lmdb-essai "$1" zimbra-essai-openldap
  paquet "$R" zimbra-ldap-essai-components "1.0-$O" zimbra-ldap-essai-components "zimbra-openldap-essai-lib (>= 2.5.17)"
  for f in "$R"/*.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
  done > "$R/Packages"
  # The hash of Packages in Release: without it, the same Release twice, and apt keeps the index it has.
  printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum "$R/Packages" | cut -d' ' -f1)" "$(stat -c %s "$R/Packages")" > "$R/Release"
  apt-get -q update >> "$OUT/depot-update.log" 2>&1
}
rm -f /etc/apt/sources.list.d/* /etc/apt/preferences.d/*; : > /etc/apt/sources.list
echo "deb [trusted=yes] file:$R ./" > /etc/apt/sources.list.d/essai-depot.list
printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/zcs-ng
depot "2.5.20-$O"
apt-get install -y -q zimbra-ldap-essai-components > "$OUT/installation.log" 2>&1
paquet "$L" zimbra-lmdb-essai "$H" zimbra-essai-openldap
dpkg -i "$L/zimbra-lmdb-essai_${H}_amd64.deb" > "$OUT/dessus.log" 2>&1
pose() {
  [ "$(version zimbra-openldap-essai-lib)" = "ii 2.5.20-$O" ] && [ "$(version zimbra-ldap-essai-components)" = "ii 1.0-$O" ] \
    && [ "$(version zimbra-lmdb-essai)" = "ii $H" ]
}
vrai "posé : la bibliothèque et le composant du dépôt, zimbra-lmdb-essai au-dessus en $H" -- pose
# The archive of the GA, as far as install.sh's request goes: its zimbra-store needs the component, which it lacks.
paquet "$X/packages" zimbra-store 10.1.21.GA.10.UBUNTU24.64+zcsng1 zimbra-store "zimbra-ldap-essai-components"
ARCHIVE_DIR=$X; UPG_PACKAGES=zimbra-store

# --- Without the pin: what apt does --------------------------------------------------------------------------------
DEMANDE=(apt-get -s -q install zimbra-ldap-essai-components)
if [ $PAR_SOURCE = 1 ]; then
  attendu "témoin, sans le pin : la demande du composant descend zimbra-lmdb-essai, qu'aucune dépendance ne demande" 0 \
    "Upgrading zimbra-lmdb-essai:amd64 < $H \| 2\.5\.20-$OR @ii [a-zA-Z]+ > due to zimbra-openldap-essai-lib:amd64 .*The following packages will be DOWNGRADED: +zimbra-lmdb-essai " -- \
    bash -c "LC_ALL=C ${DEMANDE[*]} -o Debug::pkgDepCache::AutoInstall=1 2>&1 | paste -sd' '"
  attendu "témoin : la même demande, APT::Get::Upgrade-By-Source-Package à false, ne descend rien" 0 \
    "^0 upgraded, 0 newly installed, 0 to remove" -- \
    env LC_ALL=C "${DEMANDE[@]}" -o APT::Get::Upgrade-By-Source-Package=false
  attendu "témoin : apt-get install -y, comme install.sh, s'arrête sur la descente" 100 \
    "Packages were downgraded and -y was used without --allow-downgrades" -- \
    env LC_ALL=C apt-get install -y -q zimbra-ldap-essai-components
  attendu "simulation apt des composants de l'installeur, sans le pin : refus sur la descente (l'arrêt de la VM GA.10)" 1 \
    "apt simulation of the components: would downgrade zimbra-lmdb-essai \($H -> 2\.5\.20-$OR\); install\.sh would stop on it" -- \
    apt_simulation_repo /tmp/sim-sans-pin
else
  attendu "témoin, sans le pin : apt $APT_VERSION ne descend pas zimbra-lmdb-essai avec la bibliothèque" 0 \
    "^0 upgraded, 0 newly installed, 0 to remove" -- \
    env LC_ALL=C "${DEMANDE[@]}"
  attendu "simulation apt des composants de l'installeur, sans le pin : rien de descendu" 0 \
    "apt simulation of the components: 1 package\(s\) requested from the repository, 0 installed or updated, no downgrade and no removal" -- \
    apt_simulation_repo /tmp/sim-sans-pin
fi
vrai "… zimbra-lmdb-essai toujours en $H" -- [ "$(version zimbra-lmdb-essai)" = "ii $H" ]

# --- The pin of the kept packages, written by the installer's functions ---------------------------------------------
above_split
attendu "le pin des gardés : zimbra-lmdb-essai seul, à sa version installée" 0 \
  "^repository packages: 1 kept above our repository, held at their installed version \(/etc/apt/preferences\.d/00-fluid-ng-above\): zimbra-lmdb-essai$" -- \
  above_pin
seul_tenu() { tenu zimbra-lmdb-essai "$H" && ! grep -q zimbra-openldap-essai-lib "$AP"; }
vrai "… tenu en $H, en 1002, son candidat ; la bibliothèque, de la même source, hors du pin" -- seul_tenu
garde() { # garde <candidate>: zimbra-lmdb-essai kept above, counted without the pin; nothing to align
  above_split
  [ "$ABOVE_KEPT" = "zimbra-lmdb-essai $H $1 data on disk, never aligned"$'\n' ] && [ -z "$ABOVE_ALIGN" ]
}
vrai "… compté sans le pin : toujours gardé au-dessus, rien à aligner" -- garde "2.5.20-$O"
attendu "simulation apt des composants, avec le pin : rien de descendu" 0 \
  "apt simulation of the components: 1 package\(s\) requested from the repository, 0 installed or updated, no downgrade and no removal" -- \
  apt_simulation_repo /tmp/sim-pin
attendu "apt-get install -y du composant, comme install.sh : passe" 0 "zimbra-ldap-essai-components is already the newest version" -- \
  env LC_ALL=C apt-get install -y -q zimbra-ldap-essai-components
inchange() { [ "$(version zimbra-lmdb-essai)" = "ii $H" ] && [ "$(version zimbra-openldap-essai-lib)" = "ii 2.5.20-$O" ]; }
vrai "… zimbra-lmdb-essai toujours en $H, la bibliothèque en 2.5.20-$O" -- inchange

# --- The source goes up a revision in our repository: the library is behind, zimbra-lmdb-essai still above ----------
# (2.5.20-2… stays below 2.5.20-9essai). upgrade brings the library up (repo_up: install --only-upgrade); on noble,
# without the pin, apt would take zimbra-lmdb-essai to the source's new candidate, lower.
depot "2.5.20-$O2"
en_retard() { [ "$(repo_behind "$REPO_STATES")" = "zimbra-openldap-essai-lib 2.5.20-$O 2.5.20-$O2" ] && garde "2.5.20-$O2"; }
vrai "la source montée d'une révision : la bibliothèque en retard, zimbra-lmdb-essai toujours gardé" -- en_retard
above_split
attendu "… le pin redit, inchangé" 0 "already held at their installed version .*: zimbra-lmdb-essai$" -- above_pin dire
if [ $PAR_SOURCE = 1 ]; then
  sans_pin_montee() {
    local d; d=$(mktemp -d); cp /etc/apt/preferences.d/zcs-ng "$d/"
    LC_ALL=C apt-get -s -q -o Dir::Etc::PreferencesParts="$d" install --only-upgrade zimbra-openldap-essai-lib > /tmp/sans-pin-montee
    rm -rf "$d"; grep -qF "Inst zimbra-lmdb-essai [$H] (2.5.20-$O2 " /tmp/sans-pin-montee
  }
  vrai "témoin, sans le pin : monter la bibliothèque descendrait zimbra-lmdb-essai" -- sans_pin_montee
fi
montee_simulee() {
  repo_up_simulation /tmp/sim-montee zimbra-openldap-essai-lib && [ "$REPO_UP_INST" = 1 ] \
    && grep -q '^Inst zimbra-openldap-essai-lib ' /tmp/sim-montee && ! grep -q '^Inst zimbra-lmdb-essai' /tmp/sim-montee
}
vrai "simulation de la montée, avec le pin : la bibliothèque seule" -- montee_simulee
montee() {
  : > /tmp/montee.log
  repo_apt /tmp/montee.log zimbra-openldap-essai-lib && [ "$(version zimbra-openldap-essai-lib)" = "ii 2.5.20-$O2" ] \
    && [ "$(version zimbra-lmdb-essai)" = "ii $H" ]
}
vrai "la montée, comme upgrade : la bibliothèque en 2.5.20-$O2, zimbra-lmdb-essai resté en $H" -- montee
attendu "status : zimbra-lmdb-essai tenu par le pin, rien qu'apt-get upgrade descendrait" 0 \
  "^ALERT repository packages: 1 kept above our repository, held at their installed version by 00-fluid-ng-above: zimbra-lmdb-essai $H -> 2\.5\.20-$O2R; the repository recipe is what must go up$" -- \
  above_status
pin_effectif() { above_status > /tmp/status-pin; ! grep -q 'no effect according' /tmp/status-pin; }
vrai "… le pin jugé effectif par apt-cache policy" -- pin_effectif
sans_descente() { ! LC_ALL=C apt-get -s upgrade 2>/dev/null | grep -q '^Inst zimbra-lmdb-essai '; }
vrai "… et apt-get upgrade ne le touche pas" -- sans_descente

# --- zcsplus's modules: their removal scripts as this dpkg shows them (zcsplus_addon_scripts) ----------------------
# dpkg-query --control-list and --control-show, on noble's dpkg and on jammy's: one sha256 per script, of the text
# --control-show writes, which must be the script's file whole (a trailing blank line kept); « - » for a script
# absent. Two packages at a version with an epoch, which an entry cut by « / » keeps whole.
Z=/essai/zcsplus; ZV=2:1.0-1
mkdir -p "$Z/a/DEBIAN" "$Z/b/DEBIAN"
for x in a b; do
  printf 'Package: zcsplus-essai-%s\nVersion: %s\nArchitecture: amd64\nMaintainer: essai <essai@example.invalid>\nDescription: paquet factice\n' \
    "$x" "$ZV" > "$Z/$x/DEBIAN/control"
done
printf '#!/bin/sh\necho "prerm $1"\n' > "$Z/a/DEBIAN/prerm"
printf '#!/bin/sh\necho "postrm $1"\n' > "$Z/a/DEBIAN/postrm"
printf '#!/bin/sh\necho "postrm $1"\n\n' > "$Z/b/DEBIAN/postrm"
chmod 755 "$Z"/a/DEBIAN/prerm "$Z"/*/DEBIAN/postrm
for x in a b; do dpkg-deb --root-owner-group -Zxz --build "$Z/$x" "$Z/$x.deb" > /dev/null; done
dpkg -i "$Z/a.deb" "$Z/b.deb" > /tmp/zcsplus-essai.log 2>&1
h() { local s; s=$(sha256sum < "$1"); printf '%s' "${s%% *}"; }
PA=$(h "$Z/a/DEBIAN/prerm"); QA=$(h "$Z/a/DEBIAN/postrm"); QB=$(h "$Z/b/DEBIAN/postrm")
vrai "zcsplus_addon_scripts : prerm et postrm, le sha256 de leurs fichiers, par dpkg-query --control-show" -- \
  [ "$(zcsplus_addon_scripts zcsplus-essai-a)" = "$PA/$QA" ]
vrai "… un prerm absent : « - » ; la ligne vide de la fin du postrm comptée" -- [ "$(zcsplus_addon_scripts zcsplus-essai-b)" = "-/$QB" ]
inconnu() { local out; ! out=$(zcsplus_addon_scripts zcsplus-essai-absent) && [ -z "$out" ]; }
vrai "… un paquet inconnu de dpkg : en échec, rien d'écrit" -- inconnu
juge() { # juge <0|1> <package> <why, empty when 0>: zcsplus_addon_judged at ZV, its code, ADDON_ENTRY and ADDON_WHY
  local rc=0; zcsplus_addon_judged "$2" "$ZV" || rc=1
  [ "$rc" = "$1" ] && [ "$ADDON_WHY" = "$3" ] && { [ "$1" = 1 ] || [ "$ADDON_ENTRY" = "$2/$ZV/$PA/$QA" ]; }
}
ZCSPLUS_ADDONS_REVIEWED="zcsplus-essai-a/$ZV/$PA/$QA"
vrai "zcsplus_addon_judged : la version à époque, ses deux scripts lus : retenue, son entrée entière" -- juge 0 zcsplus-essai-a ""
vrai "… un autre paquet, à la même version : pas lu" -- \
  juge 1 zcsplus-essai-b "its removal scripts have not been read for this version (ZCSPLUS_ADDONS_REVIEWED)"
ZCSPLUS_ADDONS_REVIEWED="zcsplus-essai-b/$ZV/-/$QA"
vrai "… la même version lue, d'autres scripts : refusée" -- \
  juge 1 zcsplus-essai-b "its removal scripts (prerm, postrm) are not the ones read for this version (ZCSPLUS_ADDONS_REVIEWED)"
ZCSPLUS_ADDONS_REVIEWED=""
vrai "… la liste vide, celle de l'installeur livré : refusée" -- \
  juge 1 zcsplus-essai-a "its removal scripts have not been read for this version (ZCSPLUS_ADDONS_REVIEWED)"
dpkg -P zcsplus-essai-a zcsplus-essai-b > /dev/null 2>&1; rm -rf "$Z"
# What the question and upgrade_checks say of the modules (zcsplus_addons_said): the entries cut by « / », the epoch
# kept; zimbra-onlyoffice purged, with what goes in LDAP; then, by OFFICE, what replaces it (office_replacement).
ENTREES="zcsplus-essai-a/$ZV/x/y $ZCSPLUS_OFFICE/9.4.0.129/x/-"
DIT_DEBUT="zcsplus-essai-a $ZV, $ZCSPLUS_OFFICE 9.4.0.129; Zimbra stopped, apt-get remove, then dpkg --purge of $ZCSPLUS_OFFICE, its purge read; their data stay on disk; zimbraDocumentServerHost emptied where it is set (global, server); service onlyoffice removed from the directory (zimbraServiceInstalled, zimbraServiceEnabled)"
OFFICE=""; OFFICE_URL=""
vrai "zcsplus_addons_said : la version à époque entière ; $ZCSPLUS_OFFICE purgé, l'attribut et le service ; OFFICE vide" -- \
  [ "$(zcsplus_addons_said "$ENTREES")" = "$DIT_DEBUT; the server will no longer have document editing (OFFICE empty)" ]
OFFICE=local
vrai "… OFFICE=local : $OFFICE_DS_MODULE le remplace" -- [ "$(zcsplus_addons_said "$ENTREES")" = "$DIT_DEBUT; $OFFICE_DS_MODULE replaces it" ]
OFFICE=remote; OFFICE_URL=https://ds.essai.lan
vrai "… OFFICE=distant : l'édition passe par OFFICE_URL" -- \
  [ "$(zcsplus_addons_said "$ENTREES")" = "$DIT_DEBUT; editing goes through https://ds.essai.lan ($OFFICE_MODULE)" ]
vrai "… un zcsplus-* seul : retiré, pas purgé ; ni annuaire ni remplacement" -- \
  [ "$(zcsplus_addons_said "zcsplus-essai-a/$ZV/x/y")" = "zcsplus-essai-a $ZV; Zimbra stopped, apt-get remove; their data stay on disk" ]
OFFICE=""; OFFICE_URL=""
# The refusal of a package of RC_PURGE_FIRST left in « rc »: the rule, the same text for each.
vrai "rc_purge_refusal : zimbra-dnscache" -- [ "$(rc_purge_refusal zimbra-dnscache)" = \
  "zimbra-dnscache is in 'rc' (removed, not purged): the upgrade wants it purged before install.sh. After a snapshot: dpkg --purge zimbra-dnscache; the purge runs its postrm, which has not been read here: nothing is promised for its data. Then rerun prepare-upgrade" ]
vrai "… zimbra-archiving : le même texte" -- [ "$(rc_purge_refusal zimbra-archiving)" = \
  "zimbra-archiving is in 'rc' (removed, not purged): the upgrade wants it purged before install.sh. After a snapshot: dpkg --purge zimbra-archiving; the purge runs its postrm, which has not been read here: nothing is promised for its data. Then rerun prepare-upgrade" ]
# What upgrade says of ZCSPLUS_ADDONS (zcsplus_addons_upgrade_note), from the state that prepare-upgrade left.
note() { # note <ZCSPLUS of the state> <ZCSPLUS_ADDONS_LIST of the state>: with ZCSPLUS_ADDONS=remove
  ( NZ=$1 NL=$2 ZCSPLUS_ADDONS=remove LOG=/dev/null
    state_get() { case $1 in ZCSPLUS) printf '%s' "$NZ" ;; ZCSPLUS_ADDONS_LIST) printf '%s' "$NL" ;; esac; }
    zcsplus_addons_upgrade_note )
}
vrai "zcsplus_addons_upgrade_note : hors de la route, ZCSPLUS_ADDONS dit ignoré" -- \
  [ "$(note "" "")" = "ZCSPLUS_ADDONS=remove ignored, no zcsplus route" ]
vrai "… sur la route, sans module confirmé : ignoré, et pourquoi" -- \
  [ "$(note yes "")" = "ZCSPLUS_ADDONS=remove ignored: prepare-upgrade found no zcsplus module to remove" ]
vrai "… sur la route, des modules confirmés : rien à dire" -- [ -z "$(note yes "zcsplus-essai-a/$ZV/x/y")" ]
vrai "… ZCSPLUS_ADDONS vide : rien à dire" -- [ -z "$(ZCSPLUS_ADDONS="" zcsplus_addons_upgrade_note)" ]

# --- What mailboxd would load from lib/ext without a package (ext_jars_unowned, ext_jars_dirs), by this dpkg --------
# Two packages own a jar each, one of them Multi-Arch: same (dpkg-query -S then says « package:arch: path »), the
# other a link besides. Left out: a jar at the top of lib/ext or one level down in an extension, a file that is not a
# jar, our modules' directories. Kept: a link without a package, the jars of lib/ext/zextras.
EZ=/essai/ext-zimbra; EP=/essai/ext-paquets
for x in p m; do
  mkdir -p "$EP/$x/DEBIAN" "$EP/$x$EZ/lib/ext/essai-$x"
  printf 'Package: essai-ext-%s\nVersion: 1.0\nArchitecture: amd64\nMaintainer: essai <essai@example.invalid>\n' \
    "$x" > "$EP/$x/DEBIAN/control"
  echo 'Description: paquet factice' >> "$EP/$x/DEBIAN/control"
  : > "$EP/$x$EZ/lib/ext/essai-$x/$x.jar"
done
echo 'Multi-Arch: same' >> "$EP/m/DEBIAN/control"
ln -s p.jar "$EP/p$EZ/lib/ext/essai-p/lien.jar"
for x in p m; do dpkg-deb --root-owner-group -Zxz --build "$EP/$x" "$EP/$x.deb" > /dev/null; done
dpkg -i "$EP/p.deb" "$EP/m.deb" > /tmp/ext-essai.log 2>&1
mkdir -p "$EZ/lib/ext/autre/sous" "$EZ/lib/ext/zextras" "$EZ/lib/ext/zcs-ng-2fa"
: > "$EZ/lib/ext/autre/a.jar"; : > "$EZ/lib/ext/autre/b.jar"; : > "$EZ/lib/ext/autre/lisez-moi.txt"
: > "$EZ/lib/ext/autre/sous/c.jar"; : > "$EZ/lib/ext/haut.jar"; : > "$EZ/lib/ext/zextras/z.jar"
ln -s ../autre/a.jar "$EZ/lib/ext/zextras/lien.jar"
ln -s /nulle-part/zetatwofactorauth.jar "$EZ/lib/ext/zcs-ng-2fa/zetatwofactorauth.jar"
SANS=$(printf "$EZ/lib/ext/%s\n" autre/a.jar autre/b.jar zextras/lien.jar zextras/z.jar)
vrai "dpkg-query -S dit le paquet Multi-Arch: same avec son architecture (la forme que lit ext_jars_unowned)" -- \
  grep -q '^essai-ext-m:[a-z0-9]*: /' <(dpkg-query -S "$EZ/lib/ext/essai-m/m.jar")
vrai "ext_jars_unowned : les jars sans paquet, lien compris ; ni des paquets, ni hors du niveau, ni zcs-ng-*" -- \
  [ "$(ZIMBRA=$EZ ext_jars_unowned)" = "$SANS" ]
vrai "ext_jars_dirs : chaque répertoire, avec son nombre de jars" -- \
  [ "$(ZIMBRA=$EZ ext_jars_dirs "$SANS")" = "lib/ext/autre (2), lib/ext/zextras (2)" ]
rm -r "$EZ/lib/ext/autre" "$EZ/lib/ext/zextras"
vrai "ext_jars_unowned : rien quand chaque jar a son paquet" -- [ -z "$(ZIMBRA=$EZ ext_jars_unowned)" ]
vrai "… ni sans lib/ext" -- [ -z "$(ZIMBRA=/essai/ext-absent ext_jars_unowned)" ]
dpkg -P essai-ext-p essai-ext-m > /dev/null 2>&1; rm -rf "$EZ" "$EP"

if [ "$echec" = 0 ]; then echo "RÉSULTAT : conforme ($SERIE, apt $APT_VERSION)"; else echo "RÉSULTAT : en échec ($SERIE, apt $APT_VERSION)"; fi
exit "$echec"
