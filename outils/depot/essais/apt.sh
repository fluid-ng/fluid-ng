#!/bin/bash
# apt against the repository published by outils/depot/depot.py, served on 127.0.0.1 inside a container
# without network (python3 -m http.server, or serveur.pl where python3 is absent):
#   1-2  update and install, then one past snapshot;
#   3-9  refusals: other key, missing key, no Signed-By, altered InRelease, altered indexes, altered package,
#        unsigned repository;
#   9b   the repository republished with Origin and Label fluid-ng at the same address: refused by apt;
#   10   zcsngConfigureApt of the patched zm-build utilfunc.sh, on the container's own apt;
#   11   apt_repository of fluid-ng-installer, which runs that same function;
#   12   essais/apt.py on that apt, then on the new names of the source, the pin and the key, and on both at once;
#   13   fluid-ng-archive-keyring;
#   14   APT_KEY: a test repository signed by a second subkey; the installer's upgrade keeps the test key.
#   apt.sh <suite> <first snapshot of the suite> [<snapshot with fluid-ng-archive-keyring v1>]
# Mounts: /w/depot (repository), /w/cles (pub.asc, autre.asc), /w/scripts (this directory), /w/inst (installeur/),
# /w/util (Util/ of zm-build with patch 0005; without it, 10 to 14 are skipped), /w/depot-essai (the test repository
# of publier.sh, signed by the second subkey; without it, 14 is skipped), /w/depot-origine (the repository with
# Origin and Label fluid-ng, from publier.sh; without it, 9b is skipped).
set -uo pipefail
suite=$1; snap1=$2; snapkr=${3:-}  # snapkr: the snapshot that holds fluid-ng-archive-keyring v1
n=$([ "$suite" = jammy ] && echo 22 || echo 24)
platform=UBUNTU${n}_64
T=$(mktemp -d); chmod 755 "$T"; cd "$T"  # apt downloads as _apt
# sudo resolves the host name, and the container's hosts file does not know it.
sudo sh -c "echo 127.0.1.1 $(hostname) >> /etc/hosts" 2> /dev/null
echec=0
ok() { echo "ok    $*"; }
ko() { echo "FAIL $*"; echec=1; }

serve() { # serve <dir> <port>
  if command -v python3 > /dev/null; then
    python3 -m http.server "$2" --bind 127.0.0.1 --directory "$1" > "$T/http-$2.log" 2>&1 &
  else
    perl /w/scripts/serveur.pl "$1" "$2" > "$T/http-$2.log" 2>&1 &
  fi
  local i
  for i in $(seq 1 50); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$2/")" != 000 ] && return 0
    sleep 0.1
  done
  echo "server $2 silent"; exit 1
}
APT=()
conf() { # conf <name> <uri> <signed-by or empty>: a private apt configuration with this one source
  local d=$T/apt-$1
  mkdir -p "$d/parts" "$d/lists/partial" "$d/archives/partial"
  : > "$d/vide.list"
  { printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: main\nArchitectures: amd64\n' "$2" "$suite"
    [ -n "$3" ] && printf 'Signed-By: %s\n' "$3"; } > "$d/parts/zcs-ng.sources"
  APT=(-o Dir::Etc::SourceList="$d/vide.list" -o Dir::Etc::SourceParts="$d/parts" -o Dir::State::Lists="$d/lists"
       -o Dir::Cache::Archives="$d/archives" -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache=
       -o Dir::Etc::Preferences=/dev/null -o Dir::Etc::PreferencesParts="$d/parts" -o Debug::NoLocking=1)
}
update() { sudo apt-get "${APT[@]}" update > "$T/update.log" 2>&1; }
refused() { # refused <label> <pattern>: apt-get update must fail with this message
  if update; then
    if grep -qE "$2" "$T/update.log"; then ok "$1 : refusal ($(grep -m1 -oE "$2" "$T/update.log"))"
    else ko "$1 : apt-get update succeeded"; sed 's/^/        /' "$T/update.log" | tail -4; fi
  else
    grep -qE "$2" "$T/update.log" && ok "$1 : refusal ($(grep -m1 -oE "$2" "$T/update.log"))" \
      || { ko "$1 : refused, but without '$2'"; sed 's/^/        /' "$T/update.log" | tail -4; }
  fi
}
copy() { cp -a /w/depot "$T/$1"; echo "$T/$1"; }

echo "== $suite ($(. /etc/os-release && echo "$PRETTY_NAME"), apt $(apt-get --version | head -1 | cut -d' ' -f2)," \
     "server $(command -v python3 > /dev/null && echo python3 || echo serveur.pl))"
serve /w/depot 8765

# 1. The repository as published.
conf bon http://127.0.0.1:8765 /w/cles/pub.asc
if update && ! grep -qE '^(W|E):' "$T/update.log"; then ok "1 apt-get update, signature accepted"
else ko "1 apt-get update"; sed 's/^/        /' "$T/update.log" | tail -5; fi
cand=$(apt-cache "${APT[@]}" policy zimbra-essai 2>/dev/null | awk '/Candidate:/{print $2}')
[ "$cand" = "1.0-1.u$n+zcsng2" ] && ok "1 candidate $cand" || ko "1 candidate '$cand'"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y install zimbra-essai fluid-ng-essai-tout > "$T/install.log" 2>&1; then
  ok "1 installed: $(dpkg-query -W -f='${Package} ${Version}; ' zimbra-essai fluid-ng-essai-tout)"
else ko "1 apt-get install"; tail -5 "$T/install.log" | sed 's/^/        /'; fi

# 2. One past snapshot, served as a repository of its own.
conf instantane "http://127.0.0.1:8765/instantanes/$snap1" /w/cles/pub.asc
update || ko "2 apt-get update of the snapshot"
offre=$(apt-cache "${APT[@]}" madison zimbra-essai 2>/dev/null | awk -F'|' '/127.0.0.1/{gsub(/ /, "", $2); print $2}' | tr '\n' ' ')
[ "$offre" = "1.0-1.u$n+zcsng1 " ] && ok "2 snapshot $snap1: it offers only $offre" || ko "2 snapshot: offers '$offre'"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y --allow-downgrades install "zimbra-essai=1.0-1.u$n+zcsng1" > "$T/install.log" 2>&1; then
  ok "2 back to $(dpkg-query -W -f='${Version}' zimbra-essai) from the snapshot"
else ko "2 rollback"; tail -5 "$T/install.log" | sed 's/^/        /'; fi

# 3-5. Keys.
conf autre http://127.0.0.1:8765 /w/cles/autre.asc
refused "3 other key" "NO_PUBKEY [0-9A-F]+|not signed"
conf absente http://127.0.0.1:8765 /w/cles/absente.asc
refused "4 missing key" "not signed|NO_PUBKEY|[Cc]ould not|not exist|No such file"
conf sans http://127.0.0.1:8765 ""
refused "5 without Signed-By (system keys)" "NO_PUBKEY [0-9A-F]+|not signed"

# 6. InRelease altered: one word of the signed text.
R=$(copy altere-inrelease); serve "$R" 8766
sed -i 's/^Label: zcs-ng$/Label: zcs-nh/' "$R/dists/$suite/InRelease"
conf altere-inrelease http://127.0.0.1:8766 /w/cles/pub.asc
refused "6 InRelease altered" "BADSIG [0-9A-F]+|invalid|not signed"

# 7. Indexes altered, by-hash copies included (as a hostile mirror would).
R=$(copy altere-index); serve "$R" 8767
x=$R/dists/$suite/main/binary-amd64
sed -i 's/^Description: dummy package$/Description: dummy package (altered)/' "$x/Packages"
grep -q '^Description: dummy package (altered)$' "$x/Packages" || ko "7 the index was not altered (paquets.sh's Description changed?)"
gzip -9nc "$x/Packages" > "$x/Packages.gz"; xz -9c "$x/Packages" > "$x/Packages.xz"
for f in "$x"/by-hash/SHA256/*; do cp "$x/Packages.xz" "$f"; done
conf altere-index http://127.0.0.1:8767 /w/cles/pub.asc
refused "7 indexes altered" "Hash Sum mismatch|unexpected size|[Mm]ismatch"

# 8. A package altered in the pool: the index is fine, the download is refused.
R=$(copy altere-paquet); serve "$R" 8768
f=$(find "$R/pool/$suite" -name "zimbra-essai_1.0-1.u$n+zcsng2_amd64.deb")
# One byte changed, never rewritten with the value it already has (a fixed 'X' left 1 package in 256 intact).
b=$(dd if="$f" bs=1 skip=300 count=1 2> /dev/null | od -An -tu1 | tr -d ' ')
s0=$(sha256sum < "$f")
printf "\\$(printf '%03o' $(( (b + 1) % 256 )))" | dd of="$f" bs=1 seek=300 conv=notrunc 2> /dev/null
[ "$(sha256sum < "$f")" != "$s0" ] || ko "8 the package in the pool was not altered"
conf altere-paquet http://127.0.0.1:8768 /w/cles/pub.asc
update || ko "8 apt-get update"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y install "zimbra-essai=1.0-1.u$n+zcsng2" > "$T/install.log" 2>&1; then
  ko "8 altered package installed"
else
  grep -qE "Hash Sum mismatch|[Mm]ismatch" "$T/install.log" && ok "8 altered package: refusal ($(grep -m1 -oE 'Hash Sum mismatch|[Mm]ismatch' "$T/install.log"))" \
    || { ko "8 refusal without mention of the checksum"; tail -4 "$T/install.log" | sed 's/^/        /'; }
fi

# 9. No signature at all.
R=$(copy non-signe); serve "$R" 8769
rm -f "$R/dists/$suite/InRelease" "$R/dists/$suite/Release.gpg"
conf non-signe http://127.0.0.1:8769 /w/cles/pub.asc
refused "9 repository without a signature" "not signed|does not have a Release file|NO_PUBKEY"

# 9b. Origin and Label: the repository, read once, then served at the same address with Origin and Label fluid-ng
#     (signed by the same subkey). apt refuses the change until the administrator accepts it, so every server
#     would stop updating: Origin and Label change with the address only (publier.sh, adresse-apt-neuve).
if [ -d /w/depot-origine ]; then
  R=$(copy origine); serve "$R" 8771
  conf origine http://127.0.0.1:8771 /w/cles/pub.asc
  if update && ! grep -qE '^(W|E):' "$T/update.log"; then ok "9b Origin and Label zcs-ng: apt-get update"
  else ko "9b first apt-get update"; sed 's/^/        /' "$T/update.log" | tail -4; fi
  # replaced in place: serveur.pl resolves its directory once, at start
  rm -rf "${R:?}/dists" "${R:?}/instantanes"; cp -a /w/depot-origine/dists /w/depot-origine/instantanes "$R/"
  refused "9b Origin and Label fluid-ng at the same address" "changed its '(Origin|Label)' value"
  if sudo apt-get "${APT[@]}" update --allow-releaseinfo-change > "$T/update.log" 2>&1; then
    ok "9b accepted only by the administrator (--allow-releaseinfo-change)"
  else ko "9b --allow-releaseinfo-change"; sed 's/^/        /' "$T/update.log" | tail -4; fi
else
  echo "9b skipped: no repository with Origin fluid-ng (/w/depot-origine) mounted"
fi

if [ ! -f /w/util/utilfunc.sh ]; then
  echo "10 and 11 skipped: no Util/ of zm-build mounted"
  [ "$echec" = 0 ] && echo "RESULT $suite: pass" || echo "RESULT $suite: fail"
  exit "$echec"
fi

# 10. zcsngConfigureApt of the patched utilfunc.sh, on this container's own apt (no Ubuntu source: no network).
sudo rm -f /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list
sudo bash -c ': > /etc/apt/sources.list'
M=$T/inst; mkdir -p "$M/util"; cp /w/cles/pub.asc "$M/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$M/util/zimbra-apt.asc"
M2=$T/inst-autre; mkdir -p "$M2/util"; cp /w/cles/autre.asc "$M2/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$M2/util/zimbra-apt.asc"
printf 'deb     [arch=amd64] https://repo.zimbra.com/apt/87 %s zimbra\n' "$suite" | sudo tee /etc/apt/sources.list.d/zimbra.list > /dev/null
sudo cp /w/cles/autre.asc /etc/apt/trusted.gpg.d/zimbra.gpg
cfg() { # cfg <mydir> <mode> <uri>: output in $T/cfg.out, return code of the function
  sudo bash -c "PLATFORM=$platform MYDIR='$1' LOGFILE='$T/fluidng-apt.log' ZCSNG_APT='$2' ZCSNG_APT_URI='$3'; . /w/util/utilfunc.sh && zcsngConfigureApt" > "$T/cfg.out" 2>&1
}
if cfg "$M" zcs-ng http://127.0.0.1:8765; then
  ok "10 zcsngConfigureApt: $(sed 's|^zcs-ng apt: ||' "$T/cfg.out" | tr '\n' ';' | sed 's/;$//')"
else ko "10 zcsngConfigureApt"; sed 's/^/        /' "$T/cfg.out"; tail -3 "$T/fluidng-apt.log" | sed 's/^/        /'; fi
echo "      source written:"; sed 's/^/        /' /etc/apt/sources.list.d/zcs-ng.sources
echo "      pin:"; sed 's/^/        /' /etc/apt/preferences.d/zcs-ng
echo "      $(stat -c '%a %U:%G %n' /etc/apt/keyrings/zcs-ng-apt.asc /etc/apt/sources.list.d/zcs-ng.sources /etc/apt/preferences.d/zcs-ng | tr '\n' ' ')"
[ ! -e /etc/apt/sources.list.d/zimbra.list ] && [ ! -e /etc/apt/trusted.gpg.d/zimbra.gpg ] && ok "10 Zimbra source and key removed" || ko "10 Zimbra source or key still there"
sudo dpkg --purge zimbra-essai fluid-ng-essai-tout > /dev/null 2>&1
if sudo DEBIAN_FRONTEND=noninteractive apt-get -y install zimbra-essai > "$T/install.log" 2>&1; then
  ok "10 system apt installs $(dpkg-query -W -f='${Package} ${Version}' zimbra-essai)"
else ko "10 apt-get install through the system configuration"; tail -4 "$T/install.log" | sed 's/^/        /'; fi
prio=$(apt-cache policy zimbra-essai | awk '$0 ~ " 1.0-1.u'"$n"'[+]zcsng2 " {print $NF; exit}')
[ "$prio" = 1001 ] && ok "10 pin priority: $prio" || ko "10 pin priority '$prio'"
cfg "$M" zcs-ng http://127.0.0.1:8765 && [ ! -s "$T/cfg.out" ] && ok "10 second pass: nothing written" || { ko "10 second pass"; cat "$T/cfg.out"; }
if cfg "$M2" zcs-ng http://127.0.0.1:8765; then ko "10 other key accepted"
else grep -q "ERROR: apt does not use" "$T/cfg.out" && ok "10 other key: $(grep -m1 ERROR "$T/cfg.out")" || { ko "10 other key"; cat "$T/cfg.out"; }; fi
if cfg "$M" miroir-zimbra http://127.0.0.1:8799; then ko "10 unreachable mirror accepted"
else
  grep -q "URIs: http://127.0.0.1:8799/87 http://127.0.0.1:8799/1000 http://127.0.0.1:8799/1010" /etc/apt/sources.list.d/zcs-ng.sources \
    && [ ! -e /etc/apt/preferences.d/zcs-ng ] && ok "10 miroir-zimbra: source 87 1000 1010, pin removed, refusal for lack of a mirror" \
    || { ko "10 miroir-zimbra"; cat /etc/apt/sources.list.d/zcs-ng.sources; cat "$T/cfg.out"; }
fi
cfg "$M" zcs-ng "http://x y" && ko "10 invalid address accepted" || ok "10 $(grep -m1 ERROR "$T/cfg.out")"
cfg "$M" autre http://127.0.0.1:8765 && ko "10 unknown mode accepted" || ok "10 $(grep -m1 ERROR "$T/cfg.out")"
cfg "$M" zcs-ng http://127.0.0.1:8765 && ok "10 back to zcs-ng" || { ko "10 back to zcs-ng"; cat "$T/cfg.out"; }

# 11. apt_repository of fluid-ng-installer, from a zimbra-core layout.
Z=$T/zimbra; mkdir -p "$Z/libexec/installer/util"
cp /w/util/utilfunc.sh "$M/util/zcs-ng-apt.asc" "$M/util/zimbra-apt.asc" "$Z/libexec/installer/util/"
awk '/^(say|host_platform|apt_mode_for_archive)\(\)/; /^(fail|apt_key_say|apt_repository)\(\) \{/,/^\}/' /w/inst/fluid-ng-installer > "$T/fonctions.sh"
inst() { # inst <zimbra dir> <APT_REPOSITORY> <APT_URI>
  sudo bash -c "set -uo pipefail; MAILBOXD_OWED=; ON_FAIL=; STATE='$T/etat'; LOG='$T/installeur.log'; ZIMBRA='$1'; APT_REPOSITORY='$2'; APT_URI='$3'
    . '$T/fonctions.sh'; apt_repository" > "$T/inst.out" 2>&1
}
inst "$Z" fluid-ng http://127.0.0.1:8765 && grep -q "already up to date" "$T/inst.out" && ok "11 installer: $(cat "$T/inst.out")" || { ko "11 installer, already in place"; cat "$T/inst.out"; }
sudo rm -f /etc/apt/preferences.d/zcs-ng
inst "$Z" fluid-ng http://127.0.0.1:8765 && grep -q "preferences.d/zcs-ng written" "$T/inst.out" && ok "11 installer puts the pin back: $(tr '\n' ' ' < "$T/inst.out")" || { ko "11 installer, pin"; cat "$T/inst.out"; }
inst "$Z" no "" && grep -q "left as it is" "$T/inst.out" && ok "11 installer, APT_REPOSITORY=no: $(cat "$T/inst.out")" || { ko "11 no"; cat "$T/inst.out"; }
Z2=$T/zimbra-ancien; mkdir -p "$Z2/libexec/installer/util"; echo 'configurePackageServer() { :; }' > "$Z2/libexec/installer/util/utilfunc.sh"
inst "$Z2" fluid-ng http://127.0.0.1:8765 && grep -q ALERT "$T/inst.out" && ok "11 old zimbra-core: $(cat "$T/inst.out")" || { ko "11 old zimbra-core"; cat "$T/inst.out"; }
Z3=$T/zimbra-mauvaise-cle; mkdir -p "$Z3/libexec/installer/util"; cp /w/util/utilfunc.sh "$Z3/libexec/installer/util/"
cp /w/cles/autre.asc "$Z3/libexec/installer/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$Z3/libexec/installer/util/zimbra-apt.asc"
if inst "$Z3" fluid-ng http://127.0.0.1:8765; then ko "11 installer, wrong key accepted"
else grep -q "unusable" "$T/inst.out" && ok "11 installer, wrong key: $(grep -m1 'ERROR' "$T/inst.out")" || { ko "11 wrong key"; cat "$T/inst.out"; }; fi

# 12. essais/apt.py, the check after an installation, on the apt that zcsngConfigureApt set up here; then the
#     same apt spoiled three ways: a higher version of ours elsewhere, without then with the pin; Zimbra back.
if [ -f /w/essais/apt.py ] && command -v python3 > /dev/null; then
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 back to a clean state"; cat "$T/cfg.out"; }
  sudo DEBIAN_FRONTEND=noninteractive apt-get -y install zimbra-essai fluid-ng-essai-tout > "$T/install.log" 2>&1
  fp=$(python3 -I -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("verif", "/w/essais/apt.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.primary_keys(sys.argv[1])[0])' /w/cles/pub.asc)
  verif() { sudo python3 -I /w/essais/apt.py --empreinte "$fp" --accepter-http "$@" > "$T/verif.out" 2>&1; }
  echecs() { grep -oE '^FAIL +[0-9]' "$T/verif.out" | awk '{print $2}' | tr '\n' ' ' | sed 's/ $//'; }
  if verif; then ok "12 apt.py, conforming installation: $(tail -1 "$T/verif.out")"
  else ko "12 apt.py on a conforming installation"; sed 's/^/        /' "$T/verif.out"; fi
  # A repository like Zimbra's, with a higher version of zimbra-essai and without our suffix.
  Zr=$T/depot-zimbra; mkdir -p "$Zr/p/DEBIAN"
  printf 'Package: zimbra-essai\nVersion: 2.0-1.u%s\nArchitecture: amd64\nMaintainer: essai <essai@localhost>\nDescription: higher, elsewhere\n' "$n" \
    > "$Zr/p/DEBIAN/control"
  dpkg-deb --root-owner-group -b "$Zr/p" "$Zr/zimbra-essai_2.0-1.u${n}_amd64.deb" > /dev/null
  (cd "$Zr" && dpkg-scanpackages . /dev/null 2> /dev/null > Packages)
  echo "deb [trusted=yes] file:$Zr ./" | sudo tee /etc/apt/sources.list.d/autre-origine.list > /dev/null
  sudo apt-get update > /dev/null 2>&1
  verif && ok "12 higher version elsewhere, the pin keeps it away: $(tail -1 "$T/verif.out")" \
    || { ko "12 higher version elsewhere, with the pin"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/preferences.d/zcs-ng
  verif; got=$(echecs)
  [ "$got" = "4 7 8" ] && ok "12 without the pin: FAIL in 4, 7 and 8 ($(grep -m1 -E '^FAIL +8' "$T/verif.out" | cut -c1-140))" \
    || { ko "12 without the pin: FAIL expected in 4 7 8, got '$got'"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/sources.list.d/autre-origine.list
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 pin put back"; cat "$T/cfg.out"; }
  # Zimbra back: its key trusted for every source, one of its sources.
  sudo cp /w/util/zimbra-apt.asc /etc/apt/trusted.gpg.d/zimbra-copie.asc
  printf 'deb https://repo.zimbra.com/apt/87 %s zimbra\n' "$suite" | sudo tee /etc/apt/sources.list.d/zimbra.list > /dev/null
  verif --sans-update; got=$(echecs)
  [ "$got" = "3" ] && grep -q 'zimbra-copie.asc' "$T/verif.out" && grep -q 'zimbra.list' "$T/verif.out" \
    && ok "12 Zimbra back: FAIL in 3 ($(grep -m1 -E '^FAIL +3' "$T/verif.out" | cut -c1-150))" \
    || { ko "12 Zimbra back: FAIL expected in 3, got '$got'"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/trusted.gpg.d/zimbra-copie.asc /etc/apt/sources.list.d/zimbra.list
  # A module higher elsewhere, without the pin: point 8 speaks for the fluid-ng-* packages too.
  Fr=$T/depot-modules; mkdir -p "$Fr/p/DEBIAN"
  printf 'Package: fluid-ng-essai-tout\nVersion: 2.0-1\nArchitecture: all\nMaintainer: essai <essai@localhost>\nDescription: higher, elsewhere\n' \
    > "$Fr/p/DEBIAN/control"
  dpkg-deb --root-owner-group -b "$Fr/p" "$Fr/fluid-ng-essai-tout_2.0-1_all.deb" > /dev/null
  (cd "$Fr" && dpkg-scanpackages . /dev/null 2> /dev/null > Packages)
  echo "deb [trusted=yes] file:$Fr ./" | sudo tee /etc/apt/sources.list.d/autre-origine.list > /dev/null
  sudo rm -f /etc/apt/preferences.d/zcs-ng
  sudo apt-get update > /dev/null 2>&1
  verif --sans-update; got=$(echecs)
  [ "$got" = "4 7 8" ] && grep -qE '^FAIL +8 .*fluid-ng-essai-tout 1\.0-zcsng1 → 2\.0-1' "$T/verif.out" \
    && ok "12 a module higher elsewhere, without the pin: FAIL in 4, 7 and 8 ($(grep -m1 -E '^FAIL +8' "$T/verif.out" | cut -c1-140))" \
    || { ko "12 a module higher elsewhere: FAIL expected in 4 7 8, 8 naming fluid-ng-essai-tout, got '$got'"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/sources.list.d/autre-origine.list
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 pin put back after the module"; cat "$T/cfg.out"; }
  # The new names: fluid-ng.sources, preferences.d/fluid-ng and keyrings/fluid-ng-apt.asc, the old ones gone,
  # as fluidngConfigureApt leaves them once it writes the new names. Then the old ones back beside them: apt refuses
  # two Signed-By for one address, and apt.py names each pair.
  A=/etc/apt
  S=$A/sources.list.d/zcs-ng.sources; P=$A/preferences.d/zcs-ng; K=$A/keyrings/zcs-ng-apt.asc
  Sn=$A/sources.list.d/fluid-ng.sources; Pn=$A/preferences.d/fluid-ng; Kn=$A/keyrings/fluid-ng-apt.asc
  mkdir -p "$T/ancien"; sudo cp -p "$S" "$P" "$K" "$T/ancien/"
  sudo mv "$K" "$Kn"
  sudo sh -c "sed 's#$K#$Kn#' '$S' > '$Sn'"; sudo chmod 644 "$Sn"; sudo rm -f "$S"
  sudo mv "$P" "$Pn"
  sudo apt-get update > /dev/null 2>&1
  verif && ok "12 the source, the pin and the key under their new names: $(tail -1 "$T/verif.out")" \
    || { ko "12 the new names"; sed 's/^/        /' "$T/verif.out"; }
  for f in "$S" "$P" "$K"; do sudo cp -p "$T/ancien/$(basename "$f")" "$f"; done
  sudo apt-get update > "$T/update.out" 2>&1
  verif --sans-update; got=$(echecs)
  grep -q 'Conflicting values set for option Signed-By' "$T/update.out" \
    && grep -qE '^FAIL +1 source — .*fluid-ng.sources and .*zcs-ng.sources: two sources' "$T/verif.out" \
    && grep -qE '^FAIL +2 key — .*fluid-ng-apt.asc and .*zcs-ng-apt.asc' "$T/verif.out" \
    && grep -qE '^FAIL +4 pin — .*two pins' "$T/verif.out" \
    && ok "12 both names at once: apt refuses ($(grep -m1 -oE 'Conflicting values set for option Signed-By' "$T/update.out")), FAIL in $got" \
    || { ko "12 both names at once (FAIL in '$got')"; sed 's/^/        /' "$T/update.out" "$T/verif.out"; }
  sudo rm -f "$Sn" "$Pn" "$Kn"
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 back to the old names"; cat "$T/cfg.out"; }
else
  echo "12 skipped: no python3 in the image, or essais/apt.py not mounted"
fi

# 13. fluid-ng-archive-keyring: installed from the snapshot that holds v1, the source then pointed at its keyring;
#     the current repository brings v2 (the key republished, its subkey extended) and apt still accepts the source.
if [ -n "$snapkr" ]; then
  KR=/usr/share/keyrings/fluid-ng-archive-keyring.gpg
  source_kr() { # source_kr <uri>: our source, Signed-By on the package's keyring
    printf '# test\nTypes: deb\nURIs: %s\nSuites: %s\nComponents: main\nArchitectures: amd64\nSigned-By: %s\n' "$1" "$suite" "$KR" \
      | sudo tee /etc/apt/sources.list.d/zcs-ng.sources > /dev/null
  }
  sysupdate() { sudo apt-get update > "$T/update.log" 2>&1 && ! grep -qE '^(W|E|Err)' "$T/update.log"; }
  version_kr() { dpkg-query -W -f='${Version}' fluid-ng-archive-keyring 2> /dev/null; }
  cfg "$M" zcs-ng "http://127.0.0.1:8765/instantanes/$snapkr" || { ko "13 source on the snapshot"; cat "$T/cfg.out"; }
  if sudo DEBIAN_FRONTEND=noninteractive apt-get -y install fluid-ng-archive-keyring > "$T/install.log" 2>&1; then
    ok "13 keyring installed from the snapshot: $(version_kr), $(stat -c '%a %U:%G' "$KR")"
  else ko "13 keyring installation"; tail -4 "$T/install.log" | sed 's/^/        /'; fi
  v1=$(sha256sum < "$KR" | cut -c1-16)
  source_kr "http://127.0.0.1:8765/instantanes/$snapkr"
  sysupdate && ok "13 Signed-By on the package's keyring: apt-get update without a warning" \
    || { ko "13 Signed-By on the package's keyring"; tail -4 "$T/update.log" | sed 's/^/        /'; }
  source_kr "http://127.0.0.1:8765"
  if sysupdate && sudo DEBIAN_FRONTEND=noninteractive apt-get -y install --only-upgrade fluid-ng-archive-keyring > "$T/install.log" 2>&1; then
    v2=$(sha256sum < "$KR" | cut -c1-16)
    [ "$(version_kr)" = 2026.11.09-fluidng1 ] && [ "$v2" != "$v1" ] \
      && ok "13 republished key received by apt: $(version_kr), keyring $v1… → $v2…" \
      || ko "13 republished key: version $(version_kr), keyring $v1… → $v2…"
  else ko "13 keyring update"; tail -4 "$T/update.log" "$T/install.log" | sed 's/^/        /'; fi
  sysupdate && ok "13 apt-get update with the republished key" || { ko "13 update after the republished key"; tail -4 "$T/update.log"; }
  if [ -f /w/essais/apt.py ] && command -v python3 > /dev/null; then
    verif && ok "13 apt.py, Signed-By on the package's keyring: $(tail -1 "$T/verif.out")" \
      || { ko "13 apt.py with the package's keyring"; sed 's/^/        /' "$T/verif.out"; }
  fi
  sudo dpkg --purge fluid-ng-archive-keyring > /dev/null 2>&1
  if sysupdate; then ko "13 keyring removed: apt still accepts the source"
  else ok "13 keyring removed: apt refuses the source ($(grep -m1 -oE 'NO_PUBKEY [0-9A-F]+|not signed|[Cc]ould not' "$T/update.log"))"; fi
  cfg "$M" zcs-ng http://127.0.0.1:8765 > /dev/null 2>&1
fi

# 14. APT_KEY. A test repository signed by a second signing subkey of the same primary key (as 4BEBF761 of ours): the
#     key the archives carry refuses it, the test key accepts it. Then the upgrade of the trap, with the installer's
#     own extract_archive and apt_repository and the real zcsngConfigureApt: the new archive extracted, apt_repository
#     from it, then its install.sh's zcsngConfigureApt. Without APT_KEY the archive's key comes back and apt refuses
#     the source, at once; with it, the test key stays.
if [ -d /w/depot-essai/dists ] && [ -f /w/cles/pub-essai.asc ]; then
  serve /w/depot-essai 8770
  conf essai-livree http://127.0.0.1:8770 /w/cles/pub.asc
  refused "14 test repository with the delivered key" "NO_PUBKEY [0-9A-F]+|not signed"
  conf essai http://127.0.0.1:8770 /w/cles/pub-essai.asc
  if update && ! grep -qE '^(W|E):' "$T/update.log"; then ok "14 test repository with the test key: signature accepted"
  else ko "14 test repository with the test key"; tail -4 "$T/update.log" | sed 's/^/        /'; fi
  A=$T/archive/zcs-10.1.21_GA_95.$platform.20261109140000; mkdir -p "$A/util"
  cp /w/util/utilfunc.sh "$A/util/"; cp /w/cles/pub.asc "$A/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$A/util/zimbra-apt.asc"
  printf '#!/bin/bash\n' > "$A/install.sh"; chmod 755 "$A/install.sh"
  tar -C "$T/archive" -czf "$T/archive.tgz" "$(basename "$A")"
  sudo install -m 644 /w/cles/pub-essai.asc "$T/cle-essai.asc"
  awk '/^(say|host_platform|apt_mode_for_archive)\(\)/; /^(fail|apt_repository|extract_archive|apt_key_say)\(\) \{/,/^\}/' /w/inst/fluid-ng-installer > "$T/fonctions-cle.sh"
  cat > "$T/montee.sh" <<EOF
set -uo pipefail
MAILBOXD_OWED=; ON_FAIL=
FOLDER_MODE=  # set by the installer's folder_mode_set: empty, the archive is the .tgz given by ARCHIVE
STATE='$T/etat'; LOG='$T/installeur.log'; ARCHIVE='$T/archive.tgz'; APT_REPOSITORY=fluid-ng; APT_URI=http://127.0.0.1:8770
APT_KEY=\$1; APT_KEY_SUBKEYS=essai; APT_KEY_PRIMARY=essai
. '$T/fonctions-cle.sh'
extract_archive "upgrade"
apt_repository "\$ARCHIVE_DIR" || exit 1
out=\$(set +u +o pipefail; PLATFORM=$platform MYDIR="\$ARCHIVE_DIR" LOGFILE='$T/fluidng-apt.log' ZCSNG_APT=zcs-ng \\
  ZCSNG_APT_URI=http://127.0.0.1:8770; . "\$ARCHIVE_DIR/util/utilfunc.sh" && zcsngConfigureApt 2>&1); rc=\$?
echo "install.sh : code \$rc\${out:+, \$out}"; rm -rf "\$WORK"; exit \$rc
EOF
  K=/etc/apt/keyrings/zcs-ng-apt.asc
  if sudo bash "$T/montee.sh" "" > "$T/montee.out" 2>&1; then ko "14 upgrade without APT_KEY: apt accepts the source"; cat "$T/montee.out"
  else
    grep -q "unusable" "$T/montee.out" && cmp -s "$K" /w/cles/pub.asc \
      && ok "14 upgrade without APT_KEY: the archive's key comes back, apt refuses the test repository (the trap)" \
      || { ko "14 upgrade without APT_KEY"; sed 's/^/        /' "$T/montee.out"; }
  fi
  if sudo bash "$T/montee.sh" "$T/cle-essai.asc" > "$T/montee.out" 2>&1 && cmp -s "$K" /w/cles/pub-essai.asc \
      && grep -q "util/zcs-ng-apt.asc of the extracted archive replaced by APT_KEY" "$T/montee.out" \
      && grep -qx "install.sh : code 0" "$T/montee.out"; then
    ok "14 upgrade with APT_KEY: the test key put by apt_repository, kept by the new archive's install.sh"
  else ko "14 upgrade with APT_KEY"; sed 's/^/        /' "$T/montee.out"; tail -3 "$T/fluidng-apt.log" 2> /dev/null | sed 's/^/        /'; fi
  cand=$(apt-cache policy zimbra-essai 2> /dev/null | awk '/Candidate:/{print $2}')
  # The policy read whole first: under pipefail, "apt-cache policy | grep -q" fails whenever grep leaves at the
  # match before apt-cache has written the rest (SIGPIPE, 141), the source being there. On failure, what apt sees.
  pol=$(apt-cache policy 2>&1); prc=$?
  if [ "$prc" = 0 ] && grep -q " http://127.0.0.1:8770 $suite/main " <<< "$pol"; then
    ok "14 system apt on the test repository: zimbra-essai $cand"
  else
    ko "14 system apt does not use the test repository (apt-cache policy: code $prc)"
    echo "        apt-cache policy:"; sed 's/^/          /' <<< "$pol"
    echo "        source written:"; sed 's/^/          /' /etc/apt/sources.list.d/zcs-ng.sources 2>&1
    echo "        indexes of 127.0.0.1:8770:"
    # The index files are named after the address, port included (127.0.0.1:8770_dists_…): any name with 8770.
    ls -l /var/lib/apt/lists/ 2>&1 | awk '/8770/ { n++; print "          " $0 } END { if (!n) print "          none" }'
  fi
else
  echo "14 skipped: no test repository (/w/depot-essai) or test key mounted"
fi

[ "$echec" = 0 ] && echo "RESULT $suite: pass" || echo "RESULT $suite: fail"
exit "$echec"
