#!/bin/bash
# apt against the repository published by outils/depot/depot.py, served on 127.0.0.1 inside a container
# without network (python3 -m http.server, or serveur.pl where python3 is absent):
#   1-2  update and install, then one past snapshot;
#   3-9  refusals: other key, missing key, no Signed-By, altered InRelease, altered indexes, altered package,
#        unsigned repository;
#   10   zcsngConfigureApt of the patched zm-build utilfunc.sh, on the container's own apt;
#   11   apt_repository of fluid-ng-installer, which runs that same function;
#   12   essais/apt.py on that apt;  13  zcs-ng-archive-keyring;
#   14   APT_KEY: a test repository signed by a second subkey; the installer's upgrade keeps the test key.
#   apt.sh <suite> <first snapshot of the suite> [<snapshot with zcs-ng-archive-keyring v1>]
# Mounts: /w/depot (repository), /w/cles (pub.asc, autre.asc), /w/scripts (this directory), /w/inst (installeur/),
# /w/util (Util/ of zm-build with patch 0005; without it, 10 to 14 are skipped), /w/depot-essai (the test repository
# of publier.sh, signed by the second subkey; without it, 14 is skipped).
set -uo pipefail
suite=$1; snap1=$2; snapkr=${3:-}  # snapkr: the snapshot that holds zcs-ng-archive-keyring v1
n=$([ "$suite" = jammy ] && echo 22 || echo 24)
platform=UBUNTU${n}_64
T=$(mktemp -d); chmod 755 "$T"; cd "$T"  # apt downloads as _apt
# sudo resolves the host name, and the container's hosts file does not know it.
sudo sh -c "echo 127.0.1.1 $(hostname) >> /etc/hosts" 2> /dev/null
echec=0
ok() { echo "ok    $*"; }
ko() { echo "ÉCHEC $*"; echec=1; }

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
  echo "serveur $2 muet"; exit 1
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
    if grep -qE "$2" "$T/update.log"; then ok "$1 : refus ($(grep -m1 -oE "$2" "$T/update.log"))"
    else ko "$1 : apt-get update a réussi"; sed 's/^/        /' "$T/update.log" | tail -4; fi
  else
    grep -qE "$2" "$T/update.log" && ok "$1 : refus ($(grep -m1 -oE "$2" "$T/update.log"))" \
      || { ko "$1 : refusé, mais sans « $2 »"; sed 's/^/        /' "$T/update.log" | tail -4; }
  fi
}
copy() { cp -a /w/depot "$T/$1"; echo "$T/$1"; }

echo "== $suite ($(. /etc/os-release && echo "$PRETTY_NAME"), apt $(apt-get --version | head -1 | cut -d' ' -f2)," \
     "serveur $(command -v python3 > /dev/null && echo python3 || echo serveur.pl))"
serve /w/depot 8765

# 1. The repository as published.
conf bon http://127.0.0.1:8765 /w/cles/pub.asc
if update && ! grep -qE '^(W|E):' "$T/update.log"; then ok "1 apt-get update, signature acceptée"
else ko "1 apt-get update"; sed 's/^/        /' "$T/update.log" | tail -5; fi
cand=$(apt-cache "${APT[@]}" policy zimbra-essai 2>/dev/null | awk '/Candidate:/{print $2}')
[ "$cand" = "1.0-1.u$n+zcsng2" ] && ok "1 candidat $cand" || ko "1 candidat « $cand »"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y install zimbra-essai fluid-ng-essai-tout > "$T/install.log" 2>&1; then
  ok "1 installé : $(dpkg-query -W -f='${Package} ${Version}; ' zimbra-essai fluid-ng-essai-tout)"
else ko "1 apt-get install"; tail -5 "$T/install.log" | sed 's/^/        /'; fi

# 2. One past snapshot, served as a repository of its own.
conf instantane "http://127.0.0.1:8765/instantanes/$snap1" /w/cles/pub.asc
update || ko "2 apt-get update de l'instantané"
offre=$(apt-cache "${APT[@]}" madison zimbra-essai 2>/dev/null | awk -F'|' '/127.0.0.1/{gsub(/ /, "", $2); print $2}' | tr '\n' ' ')
[ "$offre" = "1.0-1.u$n+zcsng1 " ] && ok "2 instantané $snap1 : il n'offre que $offre" || ko "2 instantané : offre « $offre »"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y --allow-downgrades install "zimbra-essai=1.0-1.u$n+zcsng1" > "$T/install.log" 2>&1; then
  ok "2 retour à $(dpkg-query -W -f='${Version}' zimbra-essai) depuis l'instantané"
else ko "2 retour arrière"; tail -5 "$T/install.log" | sed 's/^/        /'; fi

# 3-5. Keys.
conf autre http://127.0.0.1:8765 /w/cles/autre.asc
refused "3 autre clé" "NO_PUBKEY [0-9A-F]+|not signed"
conf absente http://127.0.0.1:8765 /w/cles/absente.asc
refused "4 clé absente" "not signed|NO_PUBKEY|[Cc]ould not|not exist|No such file"
conf sans http://127.0.0.1:8765 ""
refused "5 sans Signed-By (clés du système)" "NO_PUBKEY [0-9A-F]+|not signed"

# 6. InRelease altered: one word of the signed text.
R=$(copy altere-inrelease); serve "$R" 8766
sed -i 's/^Label: zcs-ng$/Label: zcs-nh/' "$R/dists/$suite/InRelease"
conf altere-inrelease http://127.0.0.1:8766 /w/cles/pub.asc
refused "6 InRelease modifié" "BADSIG [0-9A-F]+|invalid|not signed"

# 7. Indexes altered, by-hash copies included (as a hostile mirror would).
R=$(copy altere-index); serve "$R" 8767
x=$R/dists/$suite/main/binary-amd64
sed -i 's/^Description: paquet factice$/Description: paquet factice modifié/' "$x/Packages"
gzip -9nc "$x/Packages" > "$x/Packages.gz"; xz -9c "$x/Packages" > "$x/Packages.xz"
for f in "$x"/by-hash/SHA256/*; do cp "$x/Packages.xz" "$f"; done
conf altere-index http://127.0.0.1:8767 /w/cles/pub.asc
refused "7 index modifiés" "Hash Sum mismatch|unexpected size|[Mm]ismatch"

# 8. A package altered in the pool: the index is fine, the download is refused.
R=$(copy altere-paquet); serve "$R" 8768
f=$(find "$R/pool/$suite" -name "zimbra-essai_1.0-1.u$n+zcsng2_amd64.deb")
printf 'X' | dd of="$f" bs=1 seek=300 conv=notrunc 2> /dev/null
conf altere-paquet http://127.0.0.1:8768 /w/cles/pub.asc
update || ko "8 apt-get update"
if sudo DEBIAN_FRONTEND=noninteractive apt-get "${APT[@]}" -y install "zimbra-essai=1.0-1.u$n+zcsng2" > "$T/install.log" 2>&1; then
  ko "8 paquet modifié installé"
else
  grep -qE "Hash Sum mismatch|[Mm]ismatch" "$T/install.log" && ok "8 paquet modifié : refus ($(grep -m1 -oE 'Hash Sum mismatch|[Mm]ismatch' "$T/install.log"))" \
    || { ko "8 refus sans mention de l'empreinte"; tail -4 "$T/install.log" | sed 's/^/        /'; }
fi

# 9. No signature at all.
R=$(copy non-signe); serve "$R" 8769
rm -f "$R/dists/$suite/InRelease" "$R/dists/$suite/Release.gpg"
conf non-signe http://127.0.0.1:8769 /w/cles/pub.asc
refused "9 dépôt sans signature" "not signed|does not have a Release file|NO_PUBKEY"

if [ ! -f /w/util/utilfunc.sh ]; then
  echo "10 et 11 sautés : pas de Util/ de zm-build monté"
  [ "$echec" = 0 ] && echo "RÉSULTAT $suite : conforme" || echo "RÉSULTAT $suite : en échec"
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
  ok "10 zcsngConfigureApt : $(sed 's|^zcs-ng apt: ||' "$T/cfg.out" | tr '\n' ';' | sed 's/;$//')"
else ko "10 zcsngConfigureApt"; sed 's/^/        /' "$T/cfg.out"; tail -3 "$T/fluidng-apt.log" | sed 's/^/        /'; fi
echo "      source écrite :"; sed 's/^/        /' /etc/apt/sources.list.d/zcs-ng.sources
echo "      pin :"; sed 's/^/        /' /etc/apt/preferences.d/zcs-ng
echo "      $(stat -c '%a %U:%G %n' /etc/apt/keyrings/zcs-ng-apt.asc /etc/apt/sources.list.d/zcs-ng.sources /etc/apt/preferences.d/zcs-ng | tr '\n' ' ')"
[ ! -e /etc/apt/sources.list.d/zimbra.list ] && [ ! -e /etc/apt/trusted.gpg.d/zimbra.gpg ] && ok "10 source et clé de Zimbra retirées" || ko "10 source ou clé de Zimbra encore là"
sudo dpkg --purge zimbra-essai fluid-ng-essai-tout > /dev/null 2>&1
if sudo DEBIAN_FRONTEND=noninteractive apt-get -y install zimbra-essai > "$T/install.log" 2>&1; then
  ok "10 apt du système installe $(dpkg-query -W -f='${Package} ${Version}' zimbra-essai)"
else ko "10 apt-get install par la configuration du système"; tail -4 "$T/install.log" | sed 's/^/        /'; fi
prio=$(apt-cache policy zimbra-essai | awk '$0 ~ " 1.0-1.u'"$n"'[+]zcsng2 " {print $NF; exit}')
[ "$prio" = 1001 ] && ok "10 priorité du pin : $prio" || ko "10 priorité du pin « $prio »"
cfg "$M" zcs-ng http://127.0.0.1:8765 && [ ! -s "$T/cfg.out" ] && ok "10 second passage : rien d'écrit" || { ko "10 second passage"; cat "$T/cfg.out"; }
if cfg "$M2" zcs-ng http://127.0.0.1:8765; then ko "10 autre clé acceptée"
else grep -q "ERROR: apt does not use" "$T/cfg.out" && ok "10 autre clé : $(grep -m1 ERROR "$T/cfg.out")" || { ko "10 autre clé"; cat "$T/cfg.out"; }; fi
if cfg "$M" miroir-zimbra http://127.0.0.1:8799; then ko "10 miroir injoignable accepté"
else
  grep -q "URIs: http://127.0.0.1:8799/87 http://127.0.0.1:8799/1000 http://127.0.0.1:8799/1010" /etc/apt/sources.list.d/zcs-ng.sources \
    && [ ! -e /etc/apt/preferences.d/zcs-ng ] && ok "10 miroir-zimbra : source 87 1000 1010, pin retiré, refus faute de miroir" \
    || { ko "10 miroir-zimbra"; cat /etc/apt/sources.list.d/zcs-ng.sources; cat "$T/cfg.out"; }
fi
cfg "$M" zcs-ng "http://x y" && ko "10 adresse invalide acceptée" || ok "10 $(grep -m1 ERROR "$T/cfg.out")"
cfg "$M" autre http://127.0.0.1:8765 && ko "10 mode inconnu accepté" || ok "10 $(grep -m1 ERROR "$T/cfg.out")"
cfg "$M" zcs-ng http://127.0.0.1:8765 && ok "10 retour à zcs-ng" || { ko "10 retour à zcs-ng"; cat "$T/cfg.out"; }

# 11. apt_repository of fluid-ng-installer, from a zimbra-core layout.
Z=$T/zimbra; mkdir -p "$Z/libexec/installer/util"
cp /w/util/utilfunc.sh "$M/util/zcs-ng-apt.asc" "$M/util/zimbra-apt.asc" "$Z/libexec/installer/util/"
awk '/^(say|host_platform|apt_mode_for_archive)\(\)/; /^(fail|apt_key_say|apt_repository)\(\) \{/,/^\}/' /w/inst/fluid-ng-installer > "$T/fonctions.sh"
inst() { # inst <zimbra dir> <APT_REPOSITORY> <APT_URI>
  sudo bash -c "set -uo pipefail; MAILBOXD_OWED=; ON_FAIL=; STATE='$T/etat'; LOG='$T/installeur.log'; ZIMBRA='$1'; APT_REPOSITORY='$2'; APT_URI='$3'
    . '$T/fonctions.sh'; apt_repository" > "$T/inst.out" 2>&1
}
inst "$Z" fluid-ng http://127.0.0.1:8765 && grep -q "already up to date" "$T/inst.out" && ok "11 installeur : $(cat "$T/inst.out")" || { ko "11 installeur, déjà en place"; cat "$T/inst.out"; }
sudo rm -f /etc/apt/preferences.d/zcs-ng
inst "$Z" fluid-ng http://127.0.0.1:8765 && grep -q "preferences.d/zcs-ng written" "$T/inst.out" && ok "11 installeur remet le pin : $(tr '\n' ' ' < "$T/inst.out")" || { ko "11 installeur, pin"; cat "$T/inst.out"; }
inst "$Z" no "" && grep -q "left as it is" "$T/inst.out" && ok "11 installeur, APT_REPOSITORY=non : $(cat "$T/inst.out")" || { ko "11 non"; cat "$T/inst.out"; }
Z2=$T/zimbra-ancien; mkdir -p "$Z2/libexec/installer/util"; echo 'configurePackageServer() { :; }' > "$Z2/libexec/installer/util/utilfunc.sh"
inst "$Z2" fluid-ng http://127.0.0.1:8765 && grep -q ALERT "$T/inst.out" && ok "11 zimbra-core ancien : $(cat "$T/inst.out")" || { ko "11 zimbra-core ancien"; cat "$T/inst.out"; }
Z3=$T/zimbra-mauvaise-cle; mkdir -p "$Z3/libexec/installer/util"; cp /w/util/utilfunc.sh "$Z3/libexec/installer/util/"
cp /w/cles/autre.asc "$Z3/libexec/installer/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$Z3/libexec/installer/util/zimbra-apt.asc"
if inst "$Z3" fluid-ng http://127.0.0.1:8765; then ko "11 installeur, mauvaise clé acceptée"
else grep -q "unusable" "$T/inst.out" && ok "11 installeur, mauvaise clé : $(grep -m1 'ERROR' "$T/inst.out")" || { ko "11 mauvaise clé"; cat "$T/inst.out"; }; fi

# 12. essais/apt.py, the check after an installation, on the apt that zcsngConfigureApt set up here; then the
#     same apt spoiled three ways: a higher version of ours elsewhere, without then with the pin; Zimbra back.
if [ -f /w/essais/apt.py ] && command -v python3 > /dev/null; then
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 remise en état"; cat "$T/cfg.out"; }
  sudo DEBIAN_FRONTEND=noninteractive apt-get -y install zimbra-essai fluid-ng-essai-tout > "$T/install.log" 2>&1
  fp=$(python3 -I -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("verif", "/w/essais/apt.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.primary_keys(sys.argv[1])[0])' /w/cles/pub.asc)
  verif() { sudo python3 -I /w/essais/apt.py --empreinte "$fp" --accepter-http "$@" > "$T/verif.out" 2>&1; }
  echecs() { grep -oE '^ÉCHEC +[0-9]' "$T/verif.out" | awk '{print $2}' | tr '\n' ' ' | sed 's/ $//'; }
  if verif; then ok "12 apt.py, installation conforme : $(tail -1 "$T/verif.out")"
  else ko "12 apt.py sur une installation conforme"; sed 's/^/        /' "$T/verif.out"; fi
  # A repository like Zimbra's, with a higher version of zimbra-essai and without our suffix.
  Zr=$T/depot-zimbra; mkdir -p "$Zr/p/DEBIAN"
  printf 'Package: zimbra-essai\nVersion: 2.0-1.u%s\nArchitecture: amd64\nMaintainer: essai <essai@localhost>\nDescription: plus haut, ailleurs\n' "$n" \
    > "$Zr/p/DEBIAN/control"
  dpkg-deb --root-owner-group -b "$Zr/p" "$Zr/zimbra-essai_2.0-1.u${n}_amd64.deb" > /dev/null
  (cd "$Zr" && dpkg-scanpackages . /dev/null 2> /dev/null > Packages)
  echo "deb [trusted=yes] file:$Zr ./" | sudo tee /etc/apt/sources.list.d/autre-origine.list > /dev/null
  sudo apt-get update > /dev/null 2>&1
  verif && ok "12 version plus haute ailleurs, le pin la tient à l'écart : $(tail -1 "$T/verif.out")" \
    || { ko "12 version plus haute ailleurs, avec le pin"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/preferences.d/zcs-ng
  verif; got=$(echecs)
  [ "$got" = "4 7 8" ] && ok "12 sans le pin : ÉCHEC en 4, 7 et 8 ($(grep -m1 -E '^ÉCHEC +8' "$T/verif.out" | cut -c1-140))" \
    || { ko "12 sans le pin : ÉCHEC attendus en 4 7 8, obtenus « $got »"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/sources.list.d/autre-origine.list
  cfg "$M" zcs-ng http://127.0.0.1:8765 || { ko "12 pin remis"; cat "$T/cfg.out"; }
  # Zimbra back: its key trusted for every source, one of its sources.
  sudo cp /w/util/zimbra-apt.asc /etc/apt/trusted.gpg.d/zimbra-copie.asc
  printf 'deb https://repo.zimbra.com/apt/87 %s zimbra\n' "$suite" | sudo tee /etc/apt/sources.list.d/zimbra.list > /dev/null
  verif --sans-update; got=$(echecs)
  [ "$got" = "3" ] && grep -q 'zimbra-copie.asc' "$T/verif.out" && grep -q 'zimbra.list' "$T/verif.out" \
    && ok "12 Zimbra revenu : ÉCHEC en 3 ($(grep -m1 -E '^ÉCHEC +3' "$T/verif.out" | cut -c1-150))" \
    || { ko "12 Zimbra revenu : ÉCHEC attendu en 3, obtenus « $got »"; sed 's/^/        /' "$T/verif.out"; }
  sudo rm -f /etc/apt/trusted.gpg.d/zimbra-copie.asc /etc/apt/sources.list.d/zimbra.list
else
  echo "12 sauté : pas de python3 dans l'image, ou essais/apt.py non monté"
fi

# 13. zcs-ng-archive-keyring: installed from the snapshot that holds v1, the source then pointed at its keyring;
#     the current repository brings v2 (the key republished, its subkey extended) and apt still accepts the source.
if [ -n "$snapkr" ]; then
  KR=/usr/share/keyrings/zcs-ng-archive-keyring.gpg
  source_kr() { # source_kr <uri>: our source, Signed-By on the package's keyring
    printf '# essai\nTypes: deb\nURIs: %s\nSuites: %s\nComponents: main\nArchitectures: amd64\nSigned-By: %s\n' "$1" "$suite" "$KR" \
      | sudo tee /etc/apt/sources.list.d/zcs-ng.sources > /dev/null
  }
  sysupdate() { sudo apt-get update > "$T/update.log" 2>&1 && ! grep -qE '^(W|E|Err)' "$T/update.log"; }
  version_kr() { dpkg-query -W -f='${Version}' zcs-ng-archive-keyring 2> /dev/null; }
  cfg "$M" zcs-ng "http://127.0.0.1:8765/instantanes/$snapkr" || { ko "13 source sur l'instantané"; cat "$T/cfg.out"; }
  if sudo DEBIAN_FRONTEND=noninteractive apt-get -y install zcs-ng-archive-keyring > "$T/install.log" 2>&1; then
    ok "13 trousseau installé depuis l'instantané : $(version_kr), $(stat -c '%a %U:%G' "$KR")"
  else ko "13 installation du trousseau"; tail -4 "$T/install.log" | sed 's/^/        /'; fi
  v1=$(sha256sum < "$KR" | cut -c1-16)
  source_kr "http://127.0.0.1:8765/instantanes/$snapkr"
  sysupdate && ok "13 Signed-By sur le trousseau du paquet : apt-get update sans avertissement" \
    || { ko "13 Signed-By sur le trousseau du paquet"; tail -4 "$T/update.log" | sed 's/^/        /'; }
  source_kr "http://127.0.0.1:8765"
  if sysupdate && sudo DEBIAN_FRONTEND=noninteractive apt-get -y install --only-upgrade zcs-ng-archive-keyring > "$T/install.log" 2>&1; then
    v2=$(sha256sum < "$KR" | cut -c1-16)
    [ "$(version_kr)" = 2026.11.09-zcsng1 ] && [ "$v2" != "$v1" ] \
      && ok "13 clé republiée reçue par apt : $(version_kr), trousseau $v1… → $v2…" \
      || ko "13 clé republiée : version $(version_kr), trousseau $v1… → $v2…"
  else ko "13 mise à jour du trousseau"; tail -4 "$T/update.log" "$T/install.log" | sed 's/^/        /'; fi
  sysupdate && ok "13 apt-get update avec la clé republiée" || { ko "13 update après la clé republiée"; tail -4 "$T/update.log"; }
  if [ -f /w/essais/apt.py ] && command -v python3 > /dev/null; then
    verif && ok "13 apt.py, Signed-By sur le trousseau du paquet : $(tail -1 "$T/verif.out")" \
      || { ko "13 apt.py avec le trousseau du paquet"; sed 's/^/        /' "$T/verif.out"; }
  fi
  sudo dpkg --purge zcs-ng-archive-keyring > /dev/null 2>&1
  if sysupdate; then ko "13 trousseau retiré : apt accepte encore la source"
  else ok "13 trousseau retiré : apt refuse la source ($(grep -m1 -oE 'NO_PUBKEY [0-9A-F]+|not signed|[Cc]ould not' "$T/update.log"))"; fi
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
  refused "14 dépôt d'essai avec la clé livrée" "NO_PUBKEY [0-9A-F]+|not signed"
  conf essai http://127.0.0.1:8770 /w/cles/pub-essai.asc
  if update && ! grep -qE '^(W|E):' "$T/update.log"; then ok "14 dépôt d'essai avec la clé d'essai : signature acceptée"
  else ko "14 dépôt d'essai avec la clé d'essai"; tail -4 "$T/update.log" | sed 's/^/        /'; fi
  A=$T/archive/zcs-10.1.21_GA_95.$platform.20261109140000; mkdir -p "$A/util"
  cp /w/util/utilfunc.sh "$A/util/"; cp /w/cles/pub.asc "$A/util/zcs-ng-apt.asc"; cp /w/cles/autre.asc "$A/util/zimbra-apt.asc"
  printf '#!/bin/bash\n' > "$A/install.sh"; chmod 755 "$A/install.sh"
  tar -C "$T/archive" -czf "$T/archive.tgz" "$(basename "$A")"
  sudo install -m 644 /w/cles/pub-essai.asc "$T/cle-essai.asc"
  awk '/^(say|host_platform|apt_mode_for_archive)\(\)/; /^(fail|apt_repository|extract_archive|apt_key_say)\(\) \{/,/^\}/' /w/inst/fluid-ng-installer > "$T/fonctions-cle.sh"
  cat > "$T/montee.sh" <<EOF
set -uo pipefail
MAILBOXD_OWED=; ON_FAIL=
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
  if sudo bash "$T/montee.sh" "" > "$T/montee.out" 2>&1; then ko "14 montée sans APT_KEY : apt accepte la source"; cat "$T/montee.out"
  else
    grep -q "unusable" "$T/montee.out" && cmp -s "$K" /w/cles/pub.asc \
      && ok "14 montée sans APT_KEY : la clé de l'archive revient, apt refuse le dépôt d'essai (le piège)" \
      || { ko "14 montée sans APT_KEY"; sed 's/^/        /' "$T/montee.out"; }
  fi
  if sudo bash "$T/montee.sh" "$T/cle-essai.asc" > "$T/montee.out" 2>&1 && cmp -s "$K" /w/cles/pub-essai.asc \
      && grep -q "util/zcs-ng-apt.asc de l'archive extraite remplacée par APT_KEY" "$T/montee.out" \
      && grep -qx "install.sh : code 0" "$T/montee.out"; then
    ok "14 montée avec APT_KEY : la clé d'essai posée par apt_repository, gardée par install.sh de la nouvelle archive"
  else ko "14 montée avec APT_KEY"; sed 's/^/        /' "$T/montee.out"; tail -3 "$T/fluidng-apt.log" 2> /dev/null | sed 's/^/        /'; fi
  cand=$(apt-cache policy zimbra-essai 2> /dev/null | awk '/Candidate:/{print $2}')
  # The policy read whole first: under pipefail, « apt-cache policy | grep -q » fails whenever grep leaves at the
  # match before apt-cache has written the rest (SIGPIPE, 141), the source being there. On failure, what apt sees.
  pol=$(apt-cache policy 2>&1); prc=$?
  if [ "$prc" = 0 ] && grep -q " http://127.0.0.1:8770 $suite/main " <<< "$pol"; then
    ok "14 apt du système sur le dépôt d'essai : zimbra-essai $cand"
  else
    ko "14 apt du système n'utilise pas le dépôt d'essai (apt-cache policy : code $prc)"
    echo "        apt-cache policy :"; sed 's/^/          /' <<< "$pol"
    echo "        source écrite :"; sed 's/^/          /' /etc/apt/sources.list.d/zcs-ng.sources 2>&1
    echo "        index de 127.0.0.1:8770 :"
    # The index files are named after the address, port included (127.0.0.1:8770_dists_…): any name with 8770.
    ls -l /var/lib/apt/lists/ 2>&1 | awk '/8770/ { n++; print "          " $0 } END { if (!n) print "          aucun" }'
  fi
else
  echo "14 sauté : pas de dépôt d'essai (/w/depot-essai) ou de clé d'essai monté"
fi

[ "$echec" = 0 ] && echo "RÉSULTAT $suite : conforme" || echo "RÉSULTAT $suite : en échec"
exit "$echec"
