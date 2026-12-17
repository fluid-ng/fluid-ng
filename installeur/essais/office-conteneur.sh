#!/bin/bash
# Inside a throwaway jammy container, as root (started by installeur/essais/office.sh): fluid-ng-installer's OnlyOffice
# path. First the office machine (ROLE=office), then a fake mail server (OFFICE=local, then distant). The fakes
# (systemctl, the modules' -config, zmcontrol, zmprov) keep their state and their calls in /essai/monde; the packages
# are empty but dpkg installs them for real, from a file repository.
set -uo pipefail
I=/w/installeur/fluid-ng-installer
OUT=/w/out
M=/essai/monde
P=/essai/paquets
S=/root/fluid-ng-installer
JOURNAL_INST=/var/log/fluid-ng-installer.log
echec=0
exec > >(tee "$OUT/essai.log") 2>&1

# --- Tools: nftables, iproute2 and psmisc (fuser), from the jammy release pocket only; then apt has no source --------
rm -f /etc/apt/sources.list.d/*
# fr.archive.ubuntu.com, a mirror of every pocket: an outage of archive.ubuntu.com stops no test.
echo 'deb http://fr.archive.ubuntu.com/ubuntu jammy main' > /etc/apt/sources.list
{ apt-get -q update && DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends nftables iproute2 psmisc; } \
  > "$OUT/outils.log" 2>&1 || { echo "outils : échec, voir outils.log"; exit 1; }
nft list tables > /dev/null || { echo "nft : le noyau refuse (CAP_NET_ADMIN ?)"; exit 1; }
: > /etc/apt/sources.list
apt-get -q update > /dev/null 2>&1

# --- Identity of the host: hostname -f must give a full name, which resolves to an address of the container --------
H=$(hostname); FQDN=$H.essai.lan
IPADDR=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -n 1)
# The office machine as the mail server sees it (part 2): a name on the loopback, where a fake relay answers.
BUREAU=office.essai.lan
{ echo "127.0.0.1 localhost"; echo "$IPADDR $FQDN $H"; echo "127.0.0.2 $BUREAU"; grep -vwE "localhost|$H" /etc/hosts; } > /tmp/hosts
cat /tmp/hosts > /etc/hosts
[ "$(hostname -f)" = "$FQDN" ] || { echo "hostname -f : $(hostname -f), attendu $FQDN"; exit 1; }

mkdir -p /etc/systemd/system "$M" "$P" /essai/faux
chmod 777 "$M"
outil() { cat > "$1"; chmod 755 "$1"; }
# A value of the world, a line each; an empty value leaves the file empty.
monde() { if [ -n "$2" ]; then printf '%s\n' "$2"; fi > "$M/$1"; chmod 666 "$M/$1"; }
# The fakes' journal, emptied between tests; what it held is kept in journal.log, for the reader.
neuf() { [ ! -s "$M/journal" ] || cat "$M/journal" >> "$OUT/journal.log"; : > "$M/journal"; chmod 666 "$M/journal"; }
neuf

# No systemd in the container: the units' ExecStart and ExecStop lines are run as they are, ExecStop through eval for
# systemd's quotes (our nft units' ExecStop has some). The units the test sets have a state each, in
# /essai/monde/unites/<unit>: « <enablement> <active|inactive> <masked 0|1> »; a mask keeps the enablement underneath,
# as systemd's does. The units without a state (the firewall's) are enabled by a mark in /essai/monde/activees/<unit>,
# as by systemd's links: enable and reenable set it while their file is there, disable takes it away, is-enabled reads
# it; as in mise-a-jour-conteneur.sh.
U=$M/unites; mkdir -p "$U"
unite() { echo "$2" > "$U/$1"; }
outil /usr/local/bin/systemctl <<'EOF'
#!/bin/bash
U=/essai/monde/unites
A=/essai/monde/activees; mkdir -p "$A"
echo "systemctl $*" >> /essai/monde/journal
ligne() { sed -n "s/^$1=//p" "/etc/systemd/system/$2"; }
# What systemd loaded: the drop-ins as they were at the last daemon-reload.
CHARGE=/essai/monde/charge
lire() { read -r EN AC MA < "$U/$1"; }
ecrire() { echo "$EN $AC $MA" > "$U/$1"; }
cmd=$1; shift
quiet=0; now=0; units=()
for a in "$@"; do case $a in --quiet) quiet=1 ;; --now) now=1 ;; *) units+=("$a") ;; esac; done
case $cmd in
  daemon-reload)
    rm -rf "$CHARGE"; mkdir -p "$CHARGE"
    for d in /etc/systemd/system/*.d; do [ -d "$d" ] && cp -a "$d" "$CHARGE/"; done
    exit 0 ;;
  enable|reenable)
    for u in "${units[@]}"; do [ -e "$U/$u" ] || [ ! -e "/etc/systemd/system/$u" ] || touch "$A/$u"; done
    exit 0 ;;
  show)
    # show -p <property> --value <unit>, for the properties the installer reads
    prop="" u=""; prev=""
    for a in "$@"; do
      if [ "$prev" = -p ]; then prop=$a; elif [ "$a" != -p ] && [ "$a" != --value ]; then u=$a; fi
      prev=$a
    done
    case $prop in
      NeedDaemonReload)
        if diff -r -x '.*' "/etc/systemd/system/$u.d" "$CHARGE/$u.d" > /dev/null 2>&1 \
           || { [ ! -d "/etc/systemd/system/$u.d" ] && [ ! -d "$CHARGE/$u.d" ]; }; then echo no; else echo yes; fi ;;
      IPAddressDeny|IPAddressAllow)
        cat "$CHARGE/$u.d"/*.conf 2>/dev/null | sed -n "s/^$prop=//p" | paste -sd' ' ;;
      ActiveEnterTimestamp) cat "$U/$u.debut" 2>/dev/null || echo ;;
    esac
    exit 0 ;;
  is-active)
    rc=3
    for u in "${units[@]}"; do
      if [ -e "$U/$u" ]; then lire "$u"; else AC=inactive; fi
      [ $quiet = 1 ] || echo "$AC"
      [ "$AC" = active ] && rc=0
    done
    exit $rc ;;
  is-enabled)
    u=${units[0]}
    if [ ! -e "$U/$u" ] && [ -e "/etc/systemd/system/$u" ]; then
      if [ -e "$A/$u" ]; then [ $quiet = 1 ] || echo enabled; exit 0; fi
      [ $quiet = 1 ] || echo disabled; exit 1
    fi
    [ -e "$U/$u" ] || { echo "Failed to get unit file state for $u: No such file or directory" >&2; exit 1; }
    lire "$u"
    if [ "$MA" = 1 ]; then echo masked; exit 1; fi
    echo "$EN"; [ "$EN" = enabled ] ;;
  mask)
    for u in "${units[@]}"; do
      [ -e "$U/$u" ] || echo "absent inactive 0" > "$U/$u"
      lire "$u"; MA=1; [ $now = 1 ] && AC=inactive; ecrire "$u"
    done ;;
  restart|start)
    u=${units[0]}
    if [ -e "$U/$u" ]; then
      lire "$u"; [ "$MA" = 1 ] && { echo "Failed to start $u: Unit $u is masked." >&2; exit 1; }
      AC=active; ecrire "$u"; LC_ALL=C date -u '+%a %Y-%m-%d %H:%M:%S UTC' > "$U/$u.debut"
    else
      $(ligne ExecStart "$u")
    fi ;;
  stop) for u in "${units[@]}"; do [ -e "$U/$u" ] && { lire "$u"; AC=inactive; ecrire "$u"; }; done; exit 0 ;;
  disable) rm -f "$A/${units[0]}"; [ $now = 1 ] && [ -e "/etc/systemd/system/${units[0]}" ] && eval "$(ligne ExecStop "${units[0]}")"; exit 0 ;;
esac
EOF
# Maintainer scripts run with apt's PATH (DPkg::Path), without /usr/local/bin: the image has no systemctl of its own.
[ -e /usr/bin/systemctl ] || ln -s /usr/local/bin/systemctl /usr/bin/systemctl

# The fake zcs-ng-office-ds-config, the package's in part 1, put by hand in part 2. Each call in the journal, its
# arguments quoted (an empty one shows as ''), with its umask; what the real one checks first: the JWT secret, root's
# in 0600. install records the mode, the clients file it was given and whether the firewall's table was there; status
# gives the real one's lines, its code in /essai/monde/ds-status.
outil /essai/faux/zcs-ng-office-ds-config <<'EOF'
#!/bin/bash
M=/essai/monde
{ printf 'zcs-ng-office-ds-config'; printf ' %q' "$@"; printf ' (umask %s)\n' "$(umask)"; } >> $M/journal
case ${1:-} in
  install)
    shift; mode=local; jwt=""
    while [ $# -gt 0 ]; do
      case $1 in
        --jwt) jwt=$2; shift ;;
        --clients) cp "$2" $M/clients-vus; shift ;;
        --nom|--ca-courrier) shift ;;
        --distant) mode=distant ;;
      esac
      shift
    done
    [ "$(stat -c '%a %U' "$jwt" 2>/dev/null)" = "600 root" ] || { echo "secret JWT refusé" >&2; exit 2; }
    if nft list table inet fluid_ng > /dev/null 2>&1; then echo "ds-config : pare-feu en place" >> $M/journal
    else echo "ds-config : pare-feu absent" >> $M/journal; fi
    echo "$mode" > $M/ds-mode
    exit "$(cat $M/ds-install 2>/dev/null || echo 0)" ;;
  status)
    mode=$(cat $M/ds-mode 2>/dev/null || echo aucun)
    printf 'service=actif\nsante=ok\nmode=%s\n' "$mode"
    [ "$mode" != distant ] || printf 'relais=actif\ncertificat=/etc/zcs-ng-office-ds/relais.crt\nempreinte=AB:CD:EF:01\nfin_certificat=2027-11-11\n'
    printf 'version=%s\nmarqueur=essai\n' "$(dpkg-query -W -f='${Version}' zcs-ng-office-ds 2>/dev/null)"
    exit "$(cat $M/ds-status 2>/dev/null || echo 0)" ;;
esac
EOF

# --- Fake packages and the test's repository ----------------------------------------------------------------------
paquet() { # paquet <dir> <name> <version> [tree of files] [postinst]
  local d; d=$(mktemp -d); mkdir -p "$d/DEBIAN" "$1"
  [ -z "${4:-}" ] || cp -a "$4/." "$d/"
  { echo "Package: $2"; echo "Version: $3"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
    echo "Description: paquet factice de l'essai office"; } > "$d/DEBIAN/control"
  if [ -n "${5:-}" ]; then printf '%s\n' "$5" > "$d/DEBIAN/postinst"; chmod 755 "$d/DEBIAN/postinst"; fi
  dpkg-deb --root-owner-group -Zxz --build "$d" "$1/${2}_${3}_amd64.deb" > /dev/null; rm -rf "$d"
}
# Ubuntu's nginx, as the test sees it: its postinst says whether nginx.service was masked when it ran (the real one
# would start it, and its default site on 80).
NGINX_V=1.18.0-6ubuntu14.99
paquet "$P" nginx "$NGINX_V" "" '#!/bin/sh
echo "postinst nginx : nginx.service $(systemctl is-enabled nginx.service 2>/dev/null)" >> /essai/monde/journal'
mkdir -p /essai/arbre-ds/usr/sbin; cp /essai/faux/zcs-ng-office-ds-config /essai/arbre-ds/usr/sbin/
DS2=10.0.0.169-zcsng2; DS3=10.0.0.169-zcsng3
for v in $DS2 $DS3; do
  paquet "$P" zcs-ng-office-ds "$v" /essai/arbre-ds '#!/bin/sh
echo "postinst zcs-ng-office-ds $*" >> /essai/monde/journal'
done
DEPOT=/essai/depot
depot() { # depot <.deb>…: the test's repository, in files; the administrator's pin puts it at 1001 (APT_REPOSITORY=non)
  local f
  rm -rf "$DEPOT"; mkdir -p "$DEPOT"; chmod 755 /essai "$DEPOT"; cp "$@" "$DEPOT/"
  for f in "$DEPOT"/*.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
  done > "$DEPOT/Packages"
  printf 'Origin: essai\nLabel: essai\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum "$DEPOT/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT/Packages")" > "$DEPOT/Release"
  echo "deb [trusted=yes] file:$DEPOT ./" > /etc/apt/sources.list.d/essai-depot.list
  printf 'Package: zimbra-* zcs-ng-*\nPin: release o=essai\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot
  apt-get -q update > "$OUT/depot-update.log" 2>&1
}

# --- Checks -------------------------------------------------------------------------------------------------------
attendu() { # attendu <label> <code> <pattern> -- command…
  local label=$1 want=$2 pattern=$3 out rc; shift 4
  out=$("$@" 2>&1); rc=$?
  printf '%s\n' "== $label" "$out" >> "$OUT/sorties.log"
  if [ "$rc" = "$want" ] && grep -qE -- "$pattern" <<<"$out"; then echo "ok    $label"
  else echo "ÉCHEC $label (code $rc, attendu $want, motif « $pattern »)"; sed 's/^/        /' <<<"$out" | tail -n 15; echec=1; fi
}
vrai() { # vrai <label> -- command…
  local label=$1; shift 2
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "ÉCHEC $label"; echec=1; fi
}
# The arguments as the fakes write them in the journal.
args() { printf ' %q' "$@"; }
# A secret as the installer draws it: one line of 64 hexadecimal characters, root's, 0600.
tire() { [ "$(stat -c '%a %U %F' "$1")" = "600 root regular file" ] && [ "$(wc -l < "$1")" = 1 ] && grep -qxE '[0-9a-f]{64}' "$1"; }
empreinte() { sha256sum "$1" | cut -d' ' -f1; }
# Neither secret in the installer's log, in what it said, nor in the fakes' journal.
# grep says 1 for « not there » and 2 for an error (a file that is absent): only 1 is silence, so that a log that is not
# where the guard looks fails it instead of passing it.
muet() { local f v rc; for f in "$@"; do
  v=$(head -n 1 "$f"); [ -n "$v" ] || return 1
  grep -qF -- "$v" "$JOURNAL_INST" "$OUT/sorties.log" "$M/journal"; rc=$?
  [ "$rc" = 1 ] || return 1
done; }
# The witness of the guard: with the installer's log where nothing is, muet says no.
muet_temoin() { local JOURNAL_INST=/absent/journal-de-l-installeur; ! muet "$@"; }
ecoute443() { # a listener on 443, as a web server would have it
  python3 -I -c 'import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", 443)); s.listen()
time.sleep(600)' < /dev/null > /dev/null 2>&1 &
  ECOUTE=$!
  for i in $(seq 1 50); do [ -n "$(ss -Hltn 'sport = :443')" ] && break; sleep 0.1; done
}
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=autorite courrier" -keyout /essai/ca-courrier.key \
  -out /essai/ca-courrier.pem 2> /dev/null

# ==================================================================================================================
# 1. The office machine (ROLE=office)
# ==================================================================================================================
echo "--- machine office (ROLE=office)"
bureau() { # bureau <name> [lines…]: an answers file of the office machine, the lines added to the common ones;
  # FIREWALL=oui unless they give FIREWALL (it has no default)
  local f=/essai/$1.conf; shift
  { echo "ROLE=office"; echo "OFFICE_URL=https://$BUREAU/"; echo "OFFICE_CLIENTS=192.0.2.10 198.51.100.0/24 2001:db8::10"
    echo "OFFICE_CA_COURRIER=/essai/ca-courrier.pem"; echo "APT_REPOSITORY=non"
    printf '%s\n' "$@" | grep -q '^FIREWALL=' || echo "FIREWALL=oui"; printf '%s\n' "$@"; } > "$f"
}
bureau base
bureau zimbra "HOSTNAME=$FQDN"
bureau office-courrier "OFFICE=local"
printf 'ROLE=bureau\n' > /essai/role.conf
grep -v '^OFFICE_CLIENTS=' /essai/base.conf > /essai/sans-clients.conf
grep -v '^FIREWALL=' /essai/base.conf > /essai/pare-feu-absent.conf
bureau mauvais-client "OFFICE_CLIENTS=192.0.2.300"
bureau mauvais-v6 "OFFICE_CLIENTS=2001:db8::/129"
bureau port "OFFICE_URL=https://$BUREAU:8443/"
bureau miroir "APT_REPOSITORY=miroir-zimbra"
bureau ca-absente "OFFICE_CA_COURRIER=/essai/absente.pem"
bureau allow-plage "OFFICE_DS_ALLOW=203.0.113.0/24"
bureau allow-v6-plage "OFFICE_DS_ALLOW=2001:db8::/64"
bureau allow-faux "OFFICE_DS_ALLOW=203.0.113.300"
# The office machine's name servers: the stub of systemd-resolved, two outside (one twice), a link-local with its zone.
cp /etc/resolv.conf /essai/resolv.conf.avant
printf 'nameserver 127.0.0.53\nnameserver 192.0.2.53\nnameserver fe80::1%%eth0\nnameserver 2001:db8::53\nnameserver 192.0.2.53\n' > /etc/resolv.conf
DROPIN=/etc/systemd/system/zcs-ng-office-ds.service.d/fluid-ng-egress.conf
# The drop-in as the installer writes it, for the clients given and the name servers above.
dropin_attendu() {
  local a
  echo "# Written by fluid-ng-installer (ROLE=office). Do not edit: rerun the installer with your answers file."
  echo "# The Document Server (docservice and each x2t) reaches only the loopback (its relay, systemd-resolved), the"
  echo "# mail servers (OFFICE_CLIENTS, OFFICE_DS_ALLOW) and the name servers of resolv.conf, with or without the firewall."
  echo "[Service]"; echo "IPAddressDeny=any"; echo "IPAddressAllow=localhost"
  for a in "$@" 192.0.2.53 2001:db8::53; do echo "IPAddressAllow=$a"; done
}
attendu "ROLE=office : une clé de Zimbra refusée" 1 "HOSTNAME: meaningless on the office machine \(ROLE=office\)" -- "$I" check /essai/zimbra.conf
attendu "ROLE=office : OFFICE, clé du serveur de courrier, refusée" 1 "OFFICE: meaningless on the office machine" -- "$I" check /essai/office-courrier.conf
attendu "ROLE inconnu refusé" 1 "ROLE: all or office \(tout is read too\), not 'bureau'" -- "$I" check /essai/role.conf
# FIREWALL has no default: missing, refused, with its three values in the office machine's words.
attendu "ROLE=office : FIREWALL absent, refusé avec les trois valeurs" 1 \
  "^  FIREWALL=yes      the installer sets its nftables table: 443 open to OFFICE_CLIENTS only, 8000 closed to the network$" -- \
  bash -c "\"$I\" check /essai/pare-feu-absent.conf < /dev/null"
attendu "ROLE=office : OFFICE_CLIENTS obligatoire" 1 "OFFICE_CLIENTS: the addresses of the mail servers admitted, mandatory" -- "$I" check /essai/sans-clients.conf
attendu "ROLE=office : une adresse IPv4 fausse refusée" 1 "OFFICE_CLIENTS: 192\.0\.2\.300 is neither an address nor a range" -- "$I" check /essai/mauvais-client.conf
attendu "ROLE=office : une plage IPv6 /129 refusée" 1 "OFFICE_CLIENTS: 2001:db8::/129 is neither an address nor a range" -- "$I" check /essai/mauvais-v6.conf
attendu "ROLE=office : OFFICE_URL avec un port refusé (le relais écoute sur 443)" 1 "OFFICE_URL: https://<name of this machine>/, without a port" -- "$I" check /essai/port.conf
attendu "ROLE=office : le miroir de Zimbra refusé" 1 "APT_REPOSITORY: fluid-ng or no on the office machine" -- "$I" check /essai/miroir.conf
attendu "ROLE=office : OFFICE_DS_ALLOW, une plage IPv4 refusée" 1 "OFFICE_DS_ALLOW: 203\.0\.113\.0/24 is not a single address" -- "$I" check /essai/allow-plage.conf
attendu "ROLE=office : OFFICE_DS_ALLOW, une plage IPv6 refusée" 1 "OFFICE_DS_ALLOW: 2001:db8::/64 is not a single address" -- "$I" check /essai/allow-v6-plage.conf
attendu "ROLE=office : OFFICE_DS_ALLOW, une adresse fausse refusée" 1 "OFFICE_DS_ALLOW: 203\.0\.113\.300 is not a single address" -- "$I" check /essai/allow-faux.conf
vrai "… les refus de lecture n'ont rien écrit dans /root/fluid-ng-installer" -- test ! -e "$S"
attendu "check : aucune source apt ne porte zcs-ng-office-ds (APT_REPOSITORY=non)" 1 \
  "apt repository: no source of this machine carries zcs-ng-office-ds \(APT_REPOSITORY=no\)" -- "$I" check /essai/base.conf
depot "$P/nginx_${NGINX_V}_amd64.deb" "$P/zcs-ng-office-ds_${DS2}_amd64.deb"
attendu "check : le dépôt de l'administrateur porte le Document Server" 0 "checks: ok" -- "$I" check /essai/base.conf
vrai "… il dit le relais, ses clients, le secret à tirer et le dépôt laissé tel quel" -- bash -c "s=\$(sed -n '/^== check : le dépôt de l/,/^== /p' $OUT/sorties.log)
grep -qF 'relay: https://$BUREAU/, certificate generated for $BUREAU, open to 192.0.2.10 198.51.100.0/24 2001:db8::10' <<<\"\$s\" \
  && grep -qF 'JWT secret: install will generate it in $S/office-jwt' <<<\"\$s\" && grep -qF 'apt repository: left as it is (APT_REPOSITORY=no)' <<<\"\$s\""
vrai "… et ce que le Document Server joindra : boucle, clients, nameservers hors boucle et sans zone, une fois chacun" -- bash -c \
  "sed -n '/^== check : le dépôt de l/,/^== /p' $OUT/sorties.log | grep -qxF 'Document Server: will reach only the loopback, 192.0.2.10 198.51.100.0/24 2001:db8::10, nameservers 192.0.2.53 2001:db8::53'"
ecoute443
attendu "check : 443 déjà pris par un autre" 1 "port 443 already taken: the relay listens on it" -- "$I" check /essai/base.conf
unite zcs-ng-office-ds-relais.service "enabled active 0"
attendu "check : 443 pris par le relais lui-même, accepté" 0 "checks: ok" -- "$I" check /essai/base.conf
kill "$ECOUTE"; wait "$ECOUTE" 2> /dev/null; rm -f "$U/zcs-ng-office-ds-relais.service"
unite nginx.service "enabled active 0"
attendu "check : nginx.service en marche refusé" 1 "nginx\.service is running: .*systemctl disable --now nginx" -- "$I" check /essai/base.conf
rm -f "$U/nginx.service"
mkdir -p /opt/zimbra/bin /opt/zimbra/conf; printf '#!/bin/sh\n' > /opt/zimbra/bin/zmcontrol; chmod 755 /opt/zimbra/bin/zmcontrol
echo '<localconfig/>' > /opt/zimbra/conf/localconfig.xml
attendu "check : Zimbra installé ici, refusé" 1 "Zimbra is installed here: the office machine \(ROLE=office\) has none" -- "$I" check /essai/base.conf
rm -rf /opt/zimbra
install -d -m 700 "$S"; openssl rand -hex 32 > "$S/office-jwt"; chmod 644 "$S/office-jwt"
attendu "check : un secret JWT lisible de tous refusé" 1 "JWT secret $S/office-jwt: expected for root alone \(0600\)" -- "$I" check /essai/base.conf
echo court > "$S/office-jwt"; chmod 600 "$S/office-jwt"
attendu "check : un secret JWT trop court refusé" 1 "JWT secret $S/office-jwt: a line of 32 to 1024 characters" -- "$I" check /essai/base.conf
rm -rf "$S"
attendu "check : OFFICE_CA_COURRIER absent refusé" 1 "OFFICE_CA_COURRIER: /essai/absente\.pem missing or not PEM" -- "$I" check /essai/ca-absente.conf

neuf
attendu "install (APT_REPOSITORY=non) : nginx, le Document Server, le relais" 0 "module zcs-ng-office-ds: installed, relay for $BUREAU" -- \
  "$I" install /essai/base.conf
vrai "… nginx.service masqué avant nginx, dont le postinst le trouve masqué" -- bash -c \
  "grep -n 'systemctl mask nginx.service\|postinst nginx' $M/journal | head -n 2 | paste -sd' ' | grep -q '^[0-9]*:systemctl mask nginx.service [0-9]*:postinst nginx : nginx.service masked$'"
vrai "… nginx et zcs-ng-office-ds installés depuis le dépôt" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${Version}' nginx)\" = $NGINX_V ] && [ \"\$(dpkg-query -W -f='\${Version}' zcs-ng-office-ds)\" = $DS2 ]"
vrai "… le secret JWT tiré : une ligne de 64 caractères hexadécimaux, à root, 0600" -- tire "$S/office-jwt"
vrai "… la liste des serveurs de courrier admis, une adresse par ligne, 0600" -- bash -c \
  "[ \"\$(stat -c %a $S/office-clients)\" = 600 ] && [ \"\$(grep -v '^#' $S/office-clients | paste -sd' ')\" = '192.0.2.10 198.51.100.0/24 2001:db8::10' ] && cmp -s $S/office-clients $M/clients-vus"
vrai "… zcs-ng-office-ds-config install : les arguments attendus, sous umask 022" -- grep -qxF \
  "zcs-ng-office-ds-config$(args install --jwt "$S/office-jwt" --distant --nom "$BUREAU" --clients "$S/office-clients" --ca-courrier /essai/ca-courrier.pem) (umask 0022)" "$M/journal"
vrai "… le pare-feu en place avant le relais" -- grep -qxF "ds-config : pare-feu en place" "$M/journal"
vrai "… ses règles : 443 aux seuls clients, en IPv4 et en IPv6, puis 443 et 8000 fermés" -- bash -c "f=/etc/fluid-ng/pare-feu.nft
grep -qxF '		ip saddr { 192.0.2.10, 198.51.100.0/24 } tcp dport 443 accept' \$f && grep -qxF '		ip6 saddr { 2001:db8::10 } tcp dport 443 accept' \$f \
  && grep -qxF '		tcp dport { 443, 8000 } counter drop' \$f && nft list table inet fluid_ng | grep -qE 'ip6 saddr (\{ )?2001:db8::10( \})? tcp dport 443 accept'"
vrai "… l'unité du pare-feu dit le relais" -- grep -qxF "Description=fluid-ng: OnlyOffice relay (443) reserved for the mail servers" /etc/systemd/system/fluid-ng-pare-feu.service
vrai "… les sorties du Document Server : le drop-in, à root en 0644" -- test "$(stat -c '%a %U' "$DROPIN")" = '644 root'
vrai "… son contenu, mot pour mot" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10)
vrai "… rien d'autre dans son répertoire (pas de fichier temporaire laissé)" -- test "$(ls -A "${DROPIN%/*}")" = fluid-ng-egress.conf
vrai "… daemon-reload après son écriture, avant zcs-ng-office-ds-config install ; pas de relance, le service n'était pas en marche" -- bash -c \
  "n=\$(grep -n 'systemctl daemon-reload' $M/journal | tail -n 1 | cut -d: -f1); i=\$(grep -n '^zcs-ng-office-ds-config install' $M/journal | cut -d: -f1)
   [ -n \"\$n\" ] && [ -n \"\$i\" ] && [ \"\$n\" -lt \"\$i\" ] && ! grep -q 'systemctl restart zcs-ng-office-ds.service' $M/journal"
vrai "… le status final dit ce que joint le Document Server" -- bash -c \
  "sed -n '/^== install (APT_REPOSITORY=non)/,/^== /p' $OUT/sorties.log | grep -qxF 'Document Server: reaches only the loopback, 192.0.2.10 198.51.100.0/24 2001:db8::10, nameservers 192.0.2.53 2001:db8::53'"
vrai "… le status final : le certificat du relais et son empreinte, à copier sur les serveurs de courrier" -- bash -c \
  "sed -n '/^== install (APT_REPOSITORY=non)/,/^== /p' $OUT/sorties.log | grep -qF \"relay: certificate /etc/zcs-ng-office-ds/relais.crt, SHA-256 fingerprint AB:CD:EF:01, valid until 2027-11-11\""
JWT1=$(empreinte "$S/office-jwt")
neuf
attendu "install rejoué : rien d'autre que le Document Server reposé" 0 "package zcs-ng-office-ds: already installed \($DS2\)" -- "$I" install /essai/base.conf
vrai "… ni nginx.service masqué de nouveau, ni secret tiré, ni pare-feu rechargé" -- bash -c \
  "! grep -q 'systemctl mask' $M/journal && s=\$(sed -n '/^== install rejoué/,/^== /p' $OUT/sorties.log) && ! grep -q 'generated in\|nginx.service masked' <<<\"\$s\" && grep -qF 'firewall: already up to date' <<<\"\$s\""
vrai "… le même secret JWT" -- test "$(empreinte "$S/office-jwt")" = "$JWT1"
vrai "… le drop-in gardé : ni réécrit, ni daemon-reload" -- bash -c \
  "! grep -q 'systemctl daemon-reload' $M/journal && ! sed -n '/^== install rejoué/,/^== /p' $OUT/sorties.log | grep -q '(/etc/systemd/system/zcs-ng-office-ds.service.d/fluid-ng-egress.conf)'"

bureau plus-un "OFFICE_CLIENTS=192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5"
unite zcs-ng-office-ds.service "enabled active 0"; echo 'Thu 2026-01-01 00:00:00 UTC' > "$U/zcs-ng-office-ds.service.debut"
neuf
attendu "configure : un serveur de courrier de plus" 0 "relay: mail servers admitted: 192\.0\.2\.10 198\.51\.100\.0/24 2001:db8::10 203\.0\.113\.5" -- \
  "$I" configure /essai/plus-un.conf
vrai "… le drop-in réécrit avec le nouveau client" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5)
vrai "… le Document Server en marche relancé après daemon-reload, avant zcs-ng-office-ds-config install" -- bash -c \
  "n=\$(grep -n 'systemctl daemon-reload' $M/journal | tail -n 1 | cut -d: -f1); r=\$(grep -n 'systemctl restart zcs-ng-office-ds.service' $M/journal | cut -d: -f1)
   i=\$(grep -n '^zcs-ng-office-ds-config install' $M/journal | cut -d: -f1)
   [ -n \"\$r\" ] && [ \"\$n\" -lt \"\$r\" ] && [ \"\$r\" -lt \"\$i\" ] && sed -n '/^== configure : un serveur/,/^== /p' $OUT/sorties.log | grep -qF 'Document Server: restarted for its new outbound-connection limits'"
vrai "… la liste réécrite, le pare-feu aussi, le secret gardé, apt pas touché" -- bash -c \
  "grep -qx 203.0.113.5 $S/office-clients && grep -qF '203.0.113.5' /etc/fluid-ng/pare-feu.nft && [ \"\$(sha256sum < $S/office-jwt | cut -d' ' -f1)\" = $JWT1 ] && ! grep -q 'apt-get\|apt repository' <(sed -n '/^== configure : un serveur/,/^== /p' $OUT/sorties.log)"
attendu "status : en marche" 0 "firewall: in place, 443 open to OFFICE_CLIENTS only" -- "$I" status /essai/plus-un.conf
vrai "… ce que joint le Document Server" -- bash -c \
  "sed -n '/^== status : en marche/,/^== /p' $OUT/sorties.log | grep -qxF 'Document Server: reaches only the loopback, 192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5, nameservers 192.0.2.53 2001:db8::53'"
echo 'IPAddressAllow=0.0.0.0/0' >> "$DROPIN"; systemctl daemon-reload
attendu "status : le drop-in retouché à la main" 1 "Document Server: $DROPIN differs from the answers; '.* configure .*' rewrites it" -- "$I" status /essai/plus-un.conf
attendu "configure : le drop-in récrit" 0 "Document Server: reaches only the loopback" -- "$I" configure /essai/plus-un.conf
vrai "… mot pour mot, la ligne ajoutée partie" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5)
rm -rf /essai/monde/charge
attendu "status : le drop-in que systemd n'a pas lu" 1 "Document Server: systemd has not read $DROPIN" -- "$I" status /essai/plus-un.conf
systemctl daemon-reload; echo 'Thu 2026-01-01 00:00:00 UTC' > "$U/zcs-ng-office-ds.service.debut"
attendu "status : le Document Server démarré avant son drop-in" 1 "Document Server: started before its outbound-connection limits .* systemctl restart zcs-ng-office-ds.service" -- "$I" status /essai/plus-un.conf
systemctl restart zcs-ng-office-ds.service
attendu "status : relancé, de nouveau en marche" 0 "Document Server: reaches only the loopback" -- "$I" status /essai/plus-un.conf
rm -f "$DROPIN"; systemctl daemon-reload
attendu "status : le drop-in absent" 1 "Document Server: outbound connections unrestricted, $DROPIN absent" -- "$I" status /essai/plus-un.conf
neuf
attendu "configure : le drop-in reposé, le Document Server relancé" 0 "Document Server: restarted for its new outbound-connection limits" -- "$I" configure /essai/plus-un.conf
bureau ds-allow "OFFICE_CLIENTS=192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5" "OFFICE_DS_ALLOW=203.0.113.80 2001:db8::80/128"
attendu "configure, OFFICE_DS_ALLOW : deux adresses de plus pour le Document Server" 0 \
  "Document Server: reaches only the loopback, 192\.0\.2\.10 198\.51\.100\.0/24 2001:db8::10 203\.0\.113\.5 203\.0\.113\.80 2001:db8::80/128, nameservers" \
  -- "$I" configure /essai/ds-allow.conf
vrai "… dans le drop-in, après les clients" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10 203.0.113.5 203.0.113.80 2001:db8::80/128)
vrai "… ni le pare-feu ni la liste du relais n'en savent rien" -- bash -c "! grep -q 203.0.113.80 /etc/fluid-ng/pare-feu.nft $S/office-clients"
attendu "configure : OFFICE_DS_ALLOW retiré" 0 "Document Server: reaches only the loopback, 192\.0\.2\.10 198\.51\.100\.0/24 2001:db8::10 203\.0\.113\.5, nameservers" \
  -- "$I" configure /essai/plus-un.conf
vrai "… la ligne du Document Server" -- bash -c \
  "sed -n '/^== status : en marche/,/^== /p' $OUT/sorties.log | grep -qxF 'Document Server: service=actif sante=ok mode=distant relais=actif version=$DS2 marqueur=essai'"
monde ds-status 3
attendu "status : le Document Server en défaut" 1 "module zcs-ng-office-ds: faulty \(code 3\)" -- "$I" status /essai/plus-un.conf
monde ds-status 0; monde ds-mode local
attendu "status : posé en local sur la machine office" 1 "Document Server: mode local, remote expected on the office machine" -- "$I" status /essai/plus-un.conf
monde ds-mode distant; nft delete table inet fluid_ng
attendu "status : le pare-feu absent" 1 "firewall: missing" -- "$I" status /essai/plus-un.conf
attendu "configure : le pare-feu remis" 0 "firewall: 443 open to OFFICE_CLIENTS only" -- "$I" configure /essai/plus-un.conf
bureau sans-pare-feu "FIREWALL=non"
attendu "configure, FIREWALL=non : le pare-feu retiré" 0 "firewall: removed \(FIREWALL=no\)" -- "$I" configure /essai/sans-pare-feu.conf
vrai "… les sorties du Document Server tiennent sans pare-feu : le drop-in gardé, aux clients de ces réponses" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10)
vrai "… plus de table, d'unité, de règles ni de drop-in de nftables.service ; status le dit sans faute" -- bash -c \
  "! nft list table inet fluid_ng > /dev/null 2>&1 && [ ! -e /etc/systemd/system/fluid-ng-pare-feu.service ] && [ ! -e /etc/fluid-ng/pare-feu.nft ] \
   && [ ! -e /etc/systemd/system/nftables.service.d/fluid-ng-pare-feu.conf ] \
   && sed -n '/^== configure, FIREWALL=non/,/^== /p' $OUT/sorties.log | grep -qF \"firewall: none (FIREWALL=no); the relay admits only OFFICE_CLIENTS, by its own list\""
attendu "configure : le pare-feu reposé" 0 "firewall: 443 open to OFFICE_CLIENTS only" -- "$I" configure /essai/plus-un.conf
# FIREWALL=externe: a firewall upstream declared. The table goes as with non, on a line of its own; configure and status
# say what the firewall upstream must do, without checking it, and status is not at fault for the missing table.
bureau pare-feu-externe "FIREWALL=externe"
EXTERNE_BUREAU="firewall: external (declared): upstream, open 443 to OFFICE_CLIENTS (192.0.2.10 198.51.100.0/24 2001:db8::10) only and close 8000 to the network"
attendu "configure, FIREWALL=externe : le pare-feu retiré, sur une ligne à lui" 0 "^firewall: removed \(FIREWALL=external\)$" -- \
  "$I" configure /essai/pare-feu-externe.conf
vrai "… plus de table, d'unité ni de règles" -- bash -c \
  "! nft list table inet fluid_ng > /dev/null 2>&1 && [ ! -e /etc/systemd/system/fluid-ng-pare-feu.service ] && [ ! -e /etc/fluid-ng/pare-feu.nft ]"
vrai "… le drop-in gardé, aux clients de ces réponses" -- cmp -s "$DROPIN" <(dropin_attendu 192.0.2.10 198.51.100.0/24 2001:db8::10)
vrai "… ce que doit faire le pare-feu en amont, dit par configure puis par son status" -- \
  test "$(sed -n '/^== configure, FIREWALL=externe/,/^== /p' "$OUT/sorties.log" | grep -cxF -- "$EXTERNE_BUREAU")" = 2
attendu "status, FIREWALL=externe : la ligne déclarée, sans faute pour la table absente" 0 "^firewall: external \(declared\): upstream" -- \
  "$I" status /essai/pare-feu-externe.conf
vrai "… ni « absent » ni lecture de la table" -- bash -c \
  "s=\$(sed -n '/^== status, FIREWALL=externe/,/^== /p' $OUT/sorties.log) && [ -n \"\$s\" ] && ! grep -q 'firewall: missing\|firewall: in place' <<<\"\$s\""
attendu "configure, FIREWALL=externe rejoué : rien à retirer" 0 "^firewall: external \(declared\): upstream" -- "$I" configure /essai/pare-feu-externe.conf
vrai "… sans ligne de retrait" -- bash -c "! sed -n '/^== configure, FIREWALL=externe rejoué/,/^== /p' $OUT/sorties.log | grep -q 'pare-feu : retiré'"
attendu "configure : le pare-feu reposé après externe" 0 "firewall: 443 open to OFFICE_CLIENTS only" -- "$I" configure /essai/plus-un.conf

depot "$P/nginx_${NGINX_V}_amd64.deb" "$P/zcs-ng-office-ds_${DS3}_amd64.deb"
neuf
attendu "upgrade : le Document Server monté" 0 "repository packages: 1 module\(s\) upgraded \(zcs-ng-office-ds\)" -- "$I" upgrade /essai/plus-un.conf
vrai "… à la version du dépôt, son postinst lancé en mise à jour, puis le status" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${Version}' zcs-ng-office-ds)\" = $DS3 ] && grep -qxF 'postinst zcs-ng-office-ds configure $DS2' $M/journal \
   && sed -n '/^== upgrade : le Document Server/,/^== /p' $OUT/sorties.log | grep -q 'Document Server: service=actif .* version=$DS3'"
attendu "upgrade rejoué : plus rien en retard" 0 "repository packages: none behind" -- "$I" upgrade /essai/plus-un.conf
attendu "prepare-upgrade refusé sur la machine office" 1 "prepare-upgrade: not applicable on the office machine" -- "$I" prepare-upgrade /essai/plus-un.conf
attendu "reopen refusé sur la machine office" 1 "reopen: not applicable on the office machine" -- "$I" reopen /essai/plus-un.conf
vrai "le secret JWT n'est jamais sorti de son fichier" -- muet "$S/office-jwt"
vrai "… et la garde échoue quand le journal de l'installeur n'est pas là où elle le cherche" -- muet_temoin "$S/office-jwt"

# APT_REPOSITORY=zcs-ng: our source, our key and our pin. A repository served over http with an unsigned index: check
# reaches it, install writes the three files, then apt refuses the index and install stops there.
mkdir -p /essai/faux-depot/dists/jammy; echo "pas signé" > /essai/faux-depot/dists/jammy/InRelease
python3 -I -m http.server --bind 127.0.0.1 --directory /essai/faux-depot 8099 > /dev/null 2>&1 &
HTTP=$!
for i in $(seq 1 50); do curl -fs -o /dev/null http://127.0.0.1:8099/dists/jammy/InRelease && break; sleep 0.1; done
bureau notre-depot "APT_REPOSITORY=zcs-ng" "APT_URI=http://127.0.0.1:8099/"
attendu "check, APT_REPOSITORY=fluid-ng : l'index joint" 0 "apt repository: fluid-ng, http://127\.0\.0\.1:8099$" -- "$I" check /essai/notre-depot.conf
# The source, the pin and the key under their names of before, as an office machine set up before has them.
KO=/etc/apt/keyrings/zcs-ng-apt.asc; SRCO=/etc/apt/sources.list.d/zcs-ng.sources; PINO=/etc/apt/preferences.d/zcs-ng
mkdir -p /etc/apt/keyrings; echo avant > $KO
printf 'Types: deb\nURIs: http://127.0.0.1:8099\nSuites: jammy\nComponents: main\nSigned-By: %s\n' $KO > $SRCO
printf 'Package: zimbra-* zcs-ng-*\nPin: origin 127.0.0.1\nPin-Priority: 1001\n' > $PINO
attendu "install, APT_REPOSITORY=zcs-ng (l'ancien nom) : index non signé, arrêt" 1 "apt repository: apt does not use http://127\.0\.0\.1:8099 \(jammy/main\)" -- \
  "$I" install /essai/notre-depot.conf
K=/etc/apt/keyrings/fluid-ng-apt.asc; SRC=/etc/apt/sources.list.d/fluid-ng.sources; PIN=/etc/apt/preferences.d/fluid-ng
vrai "… la source, le pin et la clé d'avant retirés dans le même passage, dits" -- bash -c \
  "[ ! -e $KO ] && [ ! -e $SRCO ] && [ ! -e $PINO ] && sed -n '/^== install, APT_REPOSITORY=zcs-ng/,/^== /p' $OUT/sorties.log | grep -qF 'apt repository: $SRCO removed'"
vrai "… notre clé écrite telle que l'installeur la porte, à root en 0644" -- bash -c \
  "sed -n '/^office_apt_key() {/,/^}/p' $I | sed -n '/^-----BEGIN PGP/,/^-----END PGP/p' | cmp -s - $K && [ \"\$(stat -c '%a %U' $K $SRC $PIN | sort -u)\" = '644 root' ]"
vrai "… la source : notre adresse, la série, signée par notre clé" -- bash -c \
  "grep -qxF 'URIs: http://127.0.0.1:8099' $SRC && grep -qxF 'Suites: jammy' $SRC && grep -qxF 'Components: main' $SRC && grep -qxF 'Signed-By: $K' $SRC"
vrai "… le pin : zimbra-*, zcs-ng-* et fluid-ng-* de notre origine en 1001 (les paquets renommés sont de notre origine : tenus comme les autres)" -- bash -c \
  "grep -qxF 'Package: zimbra-* zcs-ng-* fluid-ng-*' $PIN && grep -qxF 'Pin: origin 127.0.0.1' $PIN && grep -qxF 'Pin-Priority: 1001' $PIN"
vrai "… le refus d'apt dit sur notre adresse" -- bash -c \
  "sed -n '/^== install, APT_REPOSITORY=zcs-ng/,/^== /p' $OUT/sorties.log | grep -q '^apt repository: \(W\|E\|Err\):.*127.0.0.1:8099'"
kill "$HTTP"; wait "$HTTP" 2> /dev/null
rm -f "$K" "$SRC" "$PIN"; apt-get -q update > /dev/null 2>&1

# Part 1 cleared: no package, no state, no firewall, no unit, no repository.
dpkg --purge zcs-ng-office-ds nginx > /dev/null 2>&1
cat /essai/resolv.conf.avant > /etc/resolv.conf
rm -rf "${DROPIN%/*}" /essai/monde/charge
rm -rf "$S" /etc/fluid-ng /etc/systemd/system/fluid-ng-pare-feu.service /etc/systemd/system/nftables.service.d "$U"/*/etc/apt/sources.list.d/essai-depot.list \
  /etc/apt/preferences.d/essai-depot "$M/ds-mode" "$M/ds-status" "$M/clients-vus"
nft delete table inet fluid_ng 2> /dev/null
apt-get -q update > /dev/null 2>&1

# ==================================================================================================================
# 2. The mail server (OFFICE=local, then distant)
# ==================================================================================================================
echo "--- serveur de courrier (OFFICE=)"
useradd -r -m -d /opt/zimbra -s /bin/bash zimbra
mkdir -p /opt/zimbra/bin /opt/zimbra/libexec /opt/zimbra/conf/ca /opt/zimbra/common/sbin
echo 'export PATH=/opt/zimbra/bin:$PATH' > /opt/zimbra/.bash_profile
echo '<localconfig/>' > /opt/zimbra/conf/localconfig.xml
outil /opt/zimbra/bin/zmcontrol <<'EOF'
#!/bin/bash
case ${1:-} in
  status) printf 'Host %s\n\tldap      Running\n\tmailbox   Running\n' "$(hostname -f)" ;;
  -v) echo "Release 10.1.21.GA.10.UBUNTU22.64 UBUNTU22_64 FOSS edition." ;;
esac
EOF
printf '#!/bin/bash\necho "zmmailboxdctl $*" >> /essai/monde/journal\n' | outil /opt/zimbra/bin/zmmailboxdctl
printf '#!/bin/bash\necho "zmproxyctl $*" >> /essai/monde/journal\n' | outil /opt/zimbra/bin/zmproxyctl
printf '#!/bin/bash\nexit 0\n' | outil /opt/zimbra/libexec/zmproxyconfgen
printf '#!/bin/bash\nexit 0\n' | outil /opt/zimbra/common/sbin/nginx
outil /opt/zimbra/bin/zmprov <<'EOF'
#!/bin/bash
# Attributes in /essai/monde/attr.s.<server>, attr.d.<domain>, attr.cf.
M=/essai/monde
[ "${1:-}" = -l ] && shift
cmd=$1; shift
fichier() { case $1 in s) echo "$M/attr.s.$2" ;; d) echo "$M/attr.d.$2" ;; cf) echo "$M/attr.cf" ;; esac; }
modifier() {
  local f=$1 vus=" " a v; shift; touch "$f"
  while [ $# -ge 2 ]; do
    a=$1; v=$2; shift 2
    case $vus in *" $a "*) ;; *) grep -v "^$a: " "$f" > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"; vus="$vus$a " ;; esac
    [ -n "$v" ] && echo "$a: $v" >> "$f"
  done
}
case $cmd in
  gs|gd) t=$1; shift; f=$(fichier "${cmd#g}" "$t"); touch "$f"; for a in "$@"; do grep "^$a: " "$f"; done ;;
  gcf)   [ -e "$M/gcf-fail" ] && exit 1; f=$(fichier cf); touch "$f"; for a in "$@"; do grep "^$a: " "$f"; done ;;
  ms|md) t=$1; shift
    # zimbraReverseProxyResponseHeaders is allowed on the domain and the global configuration only, not on
    # a server: real Zimbra answers an object class violation. Reproduce it, so configure must use mcf.
    if [ "$cmd" = ms ]; then
      for a in "$@"; do
        [ "$a" = zimbraReverseProxyResponseHeaders ] || continue
        echo "ERROR: service.FAILURE (object class violation: attribute 'zimbraReverseProxyResponseHeaders' not allowed on a server)" >&2
        exit 1
      done
    fi
    modifier "$(fichier "${cmd#m}" "$t")" "$@" ;;
  mcf)   modifier "$(fichier cf)" "$@" ;;
  fc)    echo "zmprov fc $*" >> "$M/journal" ;;
  # The servers of the directory: this host alone, a single server.
  gas)   hostname -f ;;
esac
exit 0
EOF
chown -R zimbra:zimbra /opt/zimbra
# Under Rosetta, binfmt_misc replaces argv[0]: « su - » starts no login shell and never reads .bash_profile.
ln -sf /opt/zimbra/bin/* /usr/local/bin/
monde "attr.s.$FQDN" ""; monde attr.cf ""; monde "attr.d.essai.lan" ""

# The proxy, seen from outside: 302 on 80, 200 on 443.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$FQDN" -addext "subjectAltName=DNS:$FQDN" \
  -keyout /essai/web.key -out /opt/zimbra/conf/ca/ca.pem 2> /dev/null
# The relay of the office machine, as the mail server sees it: its own certificate, /healthcheck on 9443.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$BUREAU" -addext "subjectAltName=DNS:$BUREAU" \
  -keyout /essai/relais.key -out /essai/relais.pem 2> /dev/null
cat > /essai/web.py <<'EOF'
import http.server, socketserver, ssl, sys, threading
class Web(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        port = self.server.server_port
        if port == 80:
            self.send_response(302)
            self.send_header("Location", "https://" + sys.argv[1] + "/")
        elif port == 9443:
            self.send_response(200 if self.path == "/healthcheck" else 404)
        else:
            self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()
class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
def tls(address, cert, key):
    s = Server(address, Web)
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.load_cert_chain(cert, key)
    s.socket = c.wrap_socket(s.socket, server_side=True)
    return s
plain = Server(("0.0.0.0", 80), Web)
threading.Thread(target=plain.serve_forever, daemon=True).start()
relay = tls(("127.0.0.2", 9443), sys.argv[4], sys.argv[5])
threading.Thread(target=relay.serve_forever, daemon=True).start()
tls(("0.0.0.0", 443), sys.argv[2], sys.argv[3]).serve_forever()
EOF
python3 -I /essai/web.py "$FQDN" /opt/zimbra/conf/ca/ca.pem /essai/web.key /essai/relais.pem /essai/relais.key > "$OUT/web.log" 2>&1 &
for i in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' --cacert /essai/relais.pem "https://$BUREAU:9443/healthcheck")" = 200 ] \
    && [ "$(curl -s -o /dev/null -w '%{http_code}' --cacert /opt/zimbra/conf/ca/ca.pem "https://$FQDN/")" = 200 ] && break
  sleep 0.5
done

# The modules: their packages installed (empty), their -config fakes. Each call in the journal, arguments quoted, with
# the umask; status gives /essai/monde/<module>.etat, its code in /essai/monde/<module>.status. zcs-ng-office's install
# also says whether the two secrets it was given differ.
for m in zcs-ng-convert zcs-ng-front zcs-ng-office zcs-ng-office-ds; do paquet "$P/courrier" "$m" 1.0-zcsng1; done
dpkg -i "$P"/courrier/*.deb > "$OUT/dpkg-courrier.log" 2>&1 || { echo "modules factices : échec"; exit 1; }
for m in zcs-ng-convert zcs-ng-front zcs-ng-office; do
  outil "/usr/sbin/$m-config" <<EOF
#!/bin/bash
M=/essai/monde
{ printf '%s' "$m-config"; printf ' %q' "\$@"; printf ' (umask %s)\n' "\$(umask)"; } >> \$M/journal
case \${1:-} in
  install)
    if [ "$m" = zcs-ng-office ]; then
      j=""; s=""
      while [ \$# -gt 0 ]; do case \$1 in --jwt) j=\$2; shift ;; --scellement) s=\$2; shift ;; esac; shift; done
      if cmp -s "\$j" "\$s"; then echo "secrets : identiques" >> \$M/journal; else echo "secrets : différents" >> \$M/journal; fi
    fi
    exit "\$(cat \$M/$m.install 2>/dev/null || echo 0)" ;;
  status) cat \$M/$m.etat 2>/dev/null; exit "\$(cat \$M/$m.status 2>/dev/null || echo 0)" ;;
esac
EOF
done
cp /essai/faux/zcs-ng-office-ds-config /usr/sbin/
monde zcs-ng-convert.etat "$(printf 'ext=loaded\nfront=active')"
monde zcs-ng-front.etat "preview=document_server"
ETAT_LOCAL=$(printf 'mode=local\nroute=ok\nfront=ok\nsante=ok\nversion=0.1.0\nmarqueur=essai')
monde zcs-ng-office.etat "$ETAT_LOCAL"

courrier() { # courrier <name> [lines…]: an answers file of the mail server, the lines added to the common ones
  local f=/essai/$1.conf; shift
  { echo "HOSTNAME=$FQDN"; echo "DOMAIN=essai.lan"; echo "MIN_RAM_MB=100"; echo "FIREWALL=oui"; echo "HSTS=non"
    echo "APT_REPOSITORY=non"; echo "SPELL=non"; printf '%s\n' "$@"; } > "$f"
}
TOUS="MODULES=zcs-ng-office zcs-ng-front zcs-ng-office-ds zcs-ng-convert"
DISTANTS="MODULES=zcs-ng-convert zcs-ng-front zcs-ng-office"
courrier sans-office "MODULES=zcs-ng-convert zcs-ng-front"
courrier clients "$TOUS" "OFFICE=local" "OFFICE_CLIENTS=192.0.2.10"
courrier ds-allow "$TOUS" "OFFICE=local" "OFFICE_DS_ALLOW=192.0.2.10"
courrier url-local "$TOUS" "OFFICE=local" "OFFICE_URL=https://$BUREAU/"
courrier ca-sans-office "MODULES=zcs-ng-convert zcs-ng-front" "OFFICE_CA=/essai/relais.pem"
courrier bureau "$TOUS" "OFFICE=bureau"
courrier url-http "$DISTANTS" "OFFICE=distant" "OFFICE_URL=http://$BUREAU/"
courrier url-port-0 "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:0/"
courrier url-port-65536 "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:65536/"
courrier url-port-vide "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:/"
courrier ca-relative "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU/" "OFFICE_CA=relais.pem"
courrier role "ROLE=bureau"
courrier local-sans-ds "MODULES=zcs-ng-convert zcs-ng-front zcs-ng-office" "OFFICE=local"
courrier sans-mode "$TOUS"
courrier distant-avec-ds "$TOUS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU/"
courrier local-sans-convert "MODULES=zcs-ng-front zcs-ng-office zcs-ng-office-ds" "OFFICE=local"
courrier local-convert-non "$TOUS" "OFFICE=local" "CONVERT=non"
courrier local-sans-front "MODULES=zcs-ng-convert zcs-ng-office zcs-ng-office-ds" "OFFICE=local"
courrier local "$TOUS" "OFFICE=local"
# The memory of the container, between MIN_RAM_MB and what the conversion and the Document Server may add.
MEM=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)
courrier local-memoire "$TOUS" "OFFICE=local" "MIN_RAM_MB=$((MEM - 5000))"
courrier distant "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:9443"
courrier distant-ca-vide "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:9443/" "OFFICE_CA="
courrier distant-ca-ailleurs "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:9443/" "OFFICE_CA=/essai/relais-ailleurs.pem"
# The port's bounds: 65535 taken; a leading zero dropped.
courrier distant-65535 "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:65535/"
courrier distant-zero "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://$BUREAU:09443/"
# A name that leads nowhere from here: neither in /etc/hosts nor in the DNS (.invalid, RFC 2606).
courrier distant-sans-nom "$DISTANTS" "OFFICE=distant" "OFFICE_URL=https://absent.essai.invalid/"

attendu "témoin : check du serveur de courrier factice, sans OnlyOffice" 0 "checks: ok" -- "$I" check /essai/sans-office.conf
attendu "OFFICE_CLIENTS refusé sur le serveur de courrier" 1 "OFFICE_CLIENTS: key of the office machine \(ROLE=office\), meaningless on the mail server" -- "$I" check /essai/clients.conf
attendu "OFFICE_DS_ALLOW refusé sur le serveur de courrier" 1 "OFFICE_DS_ALLOW: key of the office machine \(ROLE=office\), meaningless on the mail server" -- "$I" check /essai/ds-allow.conf
attendu "OFFICE_URL refusé avec OFFICE=local" 1 "OFFICE_URL: goes with OFFICE=remote, not with OFFICE=local" -- "$I" check /essai/url-local.conf
attendu "OFFICE_CA refusé sans OFFICE" 1 "OFFICE_CA: goes with OFFICE=remote, not with OFFICE=\(empty\)" -- "$I" check /essai/ca-sans-office.conf
attendu "OFFICE inconnu refusé" 1 "OFFICE: empty, local or remote \(distant is read too\), not 'bureau'" -- "$I" check /essai/bureau.conf
attendu "OFFICE_URL en http refusé" 1 "OFFICE_URL: https://<office machine>/, not 'http://$BUREAU/'" -- "$I" check /essai/url-http.conf
attendu "OFFICE_URL, port 0 refusé" 1 "OFFICE_URL: the port goes from 1 to 65535, not '0'" -- "$I" check /essai/url-port-0.conf
attendu "OFFICE_URL, port 65536 refusé" 1 "OFFICE_URL: the port goes from 1 to 65535, not '65536'" -- "$I" check /essai/url-port-65536.conf
attendu "OFFICE_URL, port vide refusé" 1 "OFFICE_URL: https://<office machine>/, not 'https://$BUREAU:/'" -- "$I" check /essai/url-port-vide.conf
attendu "OFFICE_CA relatif refusé" 1 "OFFICE_CA: an absolute path, not 'relais\.pem'" -- "$I" check /essai/ca-relative.conf
attendu "ROLE inconnu refusé sur le serveur de courrier" 1 "ROLE: all or office \(tout is read too\), not 'bureau'" -- "$I" check /essai/role.conf
attendu "concordance : OFFICE=local sans zcs-ng-office-ds" 1 "OFFICE=local requires zcs-ng-office and zcs-ng-office-ds in MODULES" -- "$I" check /essai/local-sans-ds.conf
attendu "concordance : les modules d'OnlyOffice sans OFFICE" 1 "MODULES names zcs-ng-office or zcs-ng-office-ds, without OFFICE" -- "$I" check /essai/sans-mode.conf
attendu "concordance : OFFICE=distant avec zcs-ng-office-ds" 1 "OFFICE=remote requires zcs-ng-office in MODULES, without zcs-ng-office-ds" -- "$I" check /essai/distant-avec-ds.conf
attendu "concordance : OFFICE sans zcs-ng-convert" 1 "OFFICE=local requires zcs-ng-convert in MODULES, and CONVERT=yes" -- "$I" check /essai/local-sans-convert.conf
attendu "concordance : OFFICE avec CONVERT=non" 1 "OFFICE=local requires zcs-ng-convert in MODULES, and CONVERT=yes" -- "$I" check /essai/local-convert-non.conf
attendu "concordance : OFFICE sans le webmail" 1 "OFFICE=local requires the webmail \(zcs-ng-front\) in MODULES" -- "$I" check /essai/local-sans-front.conf
neuf
attendu "configure : la concordance refusée avant tout changement" 1 "OFFICE=local requires zcs-ng-office and zcs-ng-office-ds in MODULES\. Nothing has been changed" -- \
  "$I" configure /essai/local-sans-ds.conf
vrai "… ni secret tiré, ni module appelé, ni réglage" -- bash -c "[ ! -e $S/office-jwt ] && [ ! -e $S/office-scellement ] && [ ! -s $M/journal ] && [ ! -s $M/attr.s.$FQDN ]"

echo "--- OFFICE=local"
attendu "check, OFFICE=local" 0 "OnlyOffice: configure will generate the JWT secret \($S/office-jwt\)" -- "$I" check /essai/local.conf
vrai "… il dit où va le Document Server, sans alerte de mémoire" -- bash -c \
  "s=\$(sed -n '/^== check, OFFICE=local\$/,/^== /p' $OUT/sorties.log); grep -qF 'OnlyOffice: the Document Server on this server (OFFICE=local), editing under https://$FQDN/ds/' <<<\"\$s\" && ! grep -q 'ALERT memory' <<<\"\$s\" && grep -q 'checks: ok' <<<\"\$s\""
attendu "check, OFFICE=local : alerte de mémoire sous les plafonds de la conversion et du Document Server" 0 \
  "ALERT memory: $MEM MB; zcs-ng-convert can take 2048 and the Document Server 3072 more" -- "$I" check /essai/local-memoire.conf
neuf
attendu "configure, OFFICE=local" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/local.conf
vrai "… le secret JWT et la clé de scellement tirés, chacun 64 caractères hexadécimaux, 0600, différents" -- bash -c \
  "$(declare -f tire); tire $S/office-jwt && tire $S/office-scellement && ! cmp -s $S/office-jwt $S/office-scellement && grep -qxF 'secrets : différents' $M/journal"
vrai "… l'ordre : conversion, webmail, Document Server, zcs-ng-office" -- bash -c \
  "[ \"\$(sed -n 's/-config install.*//p' $M/journal | paste -sd' ')\" = 'zcs-ng-convert zcs-ng-front zcs-ng-office-ds zcs-ng-office' ]"
vrai "… zcs-ng-office-ds-config install --jwt, sous umask 022" -- grep -qxF "zcs-ng-office-ds-config$(args install --jwt "$S/office-jwt") (umask 0022)" "$M/journal"
vrai "… zcs-ng-office-config install : mode, secrets par leur chemin, la boucle locale sur 443, le nom" -- grep -qxF \
  "zcs-ng-office-config$(args install --mode local --jwt "$S/office-jwt" --scellement "$S/office-scellement" --dial 127.0.0.1:443 --nom "$FQDN") (umask 0022)" "$M/journal"
vrai "… le status final : les lignes d'OnlyOffice, le Document Server, et ses deux modules hors de la boucle commune" -- bash -c \
  "s=\$(sed -n '/^== configure, OFFICE=local\$/,/^== /p' $OUT/sorties.log)
grep -qxF 'OnlyOffice: mode=local route=ok front=ok sante=ok version=0.1.0' <<<\"\$s\" && grep -qxF 'Document Server: service=actif sante=ok mode=local version=1.0-zcsng1' <<<\"\$s\" \
  && grep -qxF 'module zcs-ng-office: running' <<<\"\$s\" && grep -qxF 'module zcs-ng-convert: running' <<<\"\$s\" && ! grep -q 'module zcs-ng-office-ds: running' <<<\"\$s\""
J=$(empreinte "$S/office-jwt"); SC=$(empreinte "$S/office-scellement")
attendu "configure rejoué, OFFICE=local" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/local.conf
vrai "… les mêmes secrets, rien de tiré" -- bash -c \
  "[ \"\$(sha256sum < $S/office-jwt | cut -d' ' -f1)\" = $J ] && [ \"\$(sha256sum < $S/office-scellement | cut -d' ' -f1)\" = $SC ] && ! grep -q 'generated in' <(sed -n '/^== configure rejoué, OFFICE=local/,/^== /p' $OUT/sorties.log)"
attendu "status, OFFICE=local : en marche" 0 "module zcs-ng-office: running" -- "$I" status /essai/local.conf
monde ds-status 3
attendu "status, OFFICE=local : le Document Server en défaut fait échouer status" 1 "module zcs-ng-office-ds: faulty \(code 3\)" -- "$I" status /essai/local.conf
monde ds-status 0; monde zcs-ng-office.status 1
monde zcs-ng-office.etat "$(printf '%s\nerreur=route absente\nALERTE : la route /ds/ manque\nALERT : la route /ds/ manque encore' "$ETAT_LOCAL")"
attendu "status, OFFICE=local : zcs-ng-office en défaut fait échouer status" 1 "module zcs-ng-office: faulty \(code 1\)" -- "$I" status /essai/local.conf
vrai "… ses lignes ALERT et erreur redites" -- bash -c \
  "s=\$(sed -n '/^== status, OFFICE=local : zcs-ng-office en/,/^== /p' $OUT/sorties.log); grep -qxF 'ALERT OnlyOffice: la route /ds/ manque' <<<\"\$s\" && grep -qxF 'ALERT OnlyOffice: la route /ds/ manque encore' <<<\"\$s\" && grep -qxF 'OnlyOffice: error: route absente' <<<\"\$s\""
monde zcs-ng-office.status 0; monde zcs-ng-office.etat "$ETAT_LOCAL"
# A module's config missing (its package removed by hand; no route of zcsplus here): never run, where bash answered 127
# before; the missing file named, and a fault in local. The other module still run.
mv /usr/sbin/zcs-ng-office-config /usr/sbin/zcs-ng-office-config.garde
attendu "status, OFFICE=local : zcs-ng-office-config absent fait échouer status" 1 \
  "module zcs-ng-office: faulty \(/usr/sbin/zcs-ng-office-config is missing\)" -- "$I" status /essai/local.conf
vrai "… jamais lancé, sans code 127 ; le Document Server lancé, lui" -- bash -c \
  "s=\$(sed -n '/^== status, OFFICE=local : zcs-ng-office-config absent/,/^== /p' $OUT/sorties.log); ! grep -qE 'code 127|-config: No such file' <<<\"\$s\" && ! grep -q '^OnlyOffice: mode=' <<<\"\$s\" && grep -qxF 'Document Server: service=actif sante=ok mode=local version=1.0-zcsng1' <<<\"\$s\""
mv /usr/sbin/zcs-ng-office-config.garde /usr/sbin/zcs-ng-office-config
mv /usr/sbin/zcs-ng-office-ds-config /usr/sbin/zcs-ng-office-ds-config.garde
attendu "status, OFFICE=local : zcs-ng-office-ds-config absent fait échouer status" 1 \
  "module zcs-ng-office-ds: faulty \(/usr/sbin/zcs-ng-office-ds-config is missing\)" -- "$I" status /essai/local.conf
vrai "… jamais lancé, sans code 127 ; zcs-ng-office lancé, lui" -- bash -c \
  "s=\$(sed -n '/^== status, OFFICE=local : zcs-ng-office-ds-config absent/,/^== /p' $OUT/sorties.log); ! grep -qE 'code 127|-config: No such file' <<<\"\$s\" && ! grep -q '^Document Server: ' <<<\"\$s\" && grep -qxF 'module zcs-ng-office: running' <<<\"\$s\""
mv /usr/sbin/zcs-ng-office-ds-config.garde /usr/sbin/zcs-ng-office-ds-config
# The proxy on 8443 and the server in IPv6: the webmail reaches /ds/ there.
monde "attr.s.$FQDN" "$(cat "$M/attr.s.$FQDN"; printf 'zimbraMailSSLProxyPort: 8443\nzimbraIPMode: ipv6')"
neuf
attendu "configure, OFFICE=local : proxy sur 8443, IPv6" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/local.conf
vrai "… --dial [::1]:8443 et le nom avec son port" -- grep -qxF \
  "zcs-ng-office-config$(args install --mode local --jwt "$S/office-jwt" --scellement "$S/office-scellement" --dial '[::1]:8443' --nom "$FQDN:8443") (umask 0022)" "$M/journal"
monde "attr.s.$FQDN" "$(grep -v '^zimbraMailSSLProxyPort: \|^zimbraIPMode: ' "$M/attr.s.$FQDN")"
cp -p "$S/office-jwt" /essai/jwt.sauf; cat "$S/office-scellement" > "$S/office-jwt"
neuf
attendu "configure : une clé de scellement égale au secret JWT refusée avant tout changement" 1 \
  "the sealing key \($S/office-scellement\) must differ from the JWT secret \($S/office-jwt\)\. Nothing has been changed" -- "$I" configure /essai/local.conf
vrai "… aucun module appelé" -- bash -c "! grep -q -- '-config install' $M/journal"
cp -p /essai/jwt.sauf "$S/office-jwt"; chmod 644 "$S/office-jwt"
attendu "check, OFFICE=local : un secret JWT lisible de tous refusé" 1 "OnlyOffice: JWT secret $S/office-jwt: expected for root alone \(0600\)" -- "$I" check /essai/local.conf
attendu "configure, OFFICE=local : de même, avant tout changement" 1 "OnlyOffice: JWT secret $S/office-jwt: expected for root alone \(0600\)\. Nothing has been changed" -- \
  "$I" configure /essai/local.conf
chmod 600 "$S/office-jwt"; printf 'a%.0s' $(seq 1 40) > "$S/office-scellement"; printf '\nb\n' >> "$S/office-scellement"
attendu "check : une clé de scellement de deux lignes refusée" 1 "OnlyOffice: sealing key $S/office-scellement: a single line expected" -- "$I" check /essai/local.conf
vrai "les secrets ne sont jamais sortis de leurs fichiers" -- muet "$S/office-jwt"

echo "--- OFFICE=distant"
rm -f "$S/office-jwt" "$S/office-scellement"
monde zcs-ng-office.etat "$(printf 'mode=distant\nroute=ok\nfront=ok\nsante=ok\nversion=0.1.0\nempreinte=AB:CD:EF:01\nmarqueur=essai')"
attendu "check, OFFICE=distant : le secret JWT de la machine office manque" 1 \
  "OnlyOffice: JWT secret missing \($S/office-jwt\): copy it from the office machine, to the same path, as root, 0600" -- "$I" check /essai/distant.conf
neuf
attendu "configure, OFFICE=distant : de même, avant tout changement" 1 "OnlyOffice: JWT secret $S/office-jwt: absent; copy it from the office machine.*Nothing has been changed" -- \
  "$I" configure /essai/distant.conf
vrai "… ni clé de scellement tirée, ni module appelé" -- bash -c "[ ! -e $S/office-scellement ] && ! grep -q -- '-config install' $M/journal"
# The secret, as the administrator copies it from the office machine.
openssl rand -hex 32 > "$S/office-jwt"; chmod 600 "$S/office-jwt"; J=$(empreinte "$S/office-jwt")
attendu "check, OFFICE=distant : le certificat du relais manque (OFFICE_CA par défaut)" 1 \
  "OnlyOffice: OFFICE_CA \($S/office-ca\.pem\) missing or not PEM: copy the relay's certificate into it" -- "$I" check /essai/distant.conf
attendu "configure, OFFICE=distant : de même, avant tout changement" 1 "OnlyOffice: OFFICE_CA \($S/office-ca\.pem\) missing or not PEM.*Nothing has been changed" -- \
  "$I" configure /essai/distant.conf
# Copied by hand, as a copy most often leaves it: root's, 0644. configure puts it back to 0600 (essais/serveur.py, I3).
cp /essai/relais.pem "$S/office-ca.pem"; chmod 644 "$S/office-ca.pem"
# The rest in order, the name of OFFICE_URL leads to no address: the route would have nowhere to go.
attendu "check, OFFICE=distant : le nom d'OFFICE_URL ne mène à aucune adresse" 1 \
  "OnlyOffice: absent\.essai\.invalid \(OFFICE_URL\) leads to no address from this server \(/etc/hosts or DNS\): configure will refuse it" -- \
  "$I" check /essai/distant-sans-nom.conf
neuf; A=$(empreinte "$M/attr.s.$FQDN")
attendu "configure, OFFICE=distant : de même, avant tout changement, le nom nommé" 1 \
  "OnlyOffice: absent\.essai\.invalid \(OFFICE_URL\) leads to no address from this server \(/etc/hosts or DNS\)\. Nothing has been changed" -- \
  "$I" configure /essai/distant-sans-nom.conf
vrai "… ni clé de scellement tirée, ni module appelé, ni réglage de Zimbra" -- bash -c \
  "[ ! -e $S/office-scellement ] && [ ! -s $M/journal ] && [ \"\$(sha256sum < $M/attr.s.$FQDN | cut -d' ' -f1)\" = $A ]"
attendu "check, OFFICE=distant : la machine office répond, son certificat épinglé" 0 "OnlyOffice: the office machine answers \(https://$BUREAU:9443/\)" -- \
  "$I" check /essai/distant.conf
vrai "… check dit OFFICE_CA en 644, qu'il laisse tel quel, et que configure le remettra en 0600" -- bash -c \
  "sed -n '/^== check, OFFICE=distant : la machine office répond/,/^== /p' $OUT/sorties.log | grep -qxF 'OnlyOffice: OFFICE_CA ($S/office-ca.pem) is root:root mode 644: configure will put it back to root, 0600' \
   && [ \"\$(stat -c '%u:%g %a' $S/office-ca.pem)\" = '0:0 644' ]"
attendu "check, OFFICE_URL en :09443 : le port récrit 9443, la machine office répond" 0 \
  "OnlyOffice: the office machine answers \(https://$BUREAU:9443/\)" -- "$I" check /essai/distant-zero.conf
attendu "check, OFFICE_URL en :65535 : le port admis, la sonde sans réponse n'est qu'une alerte" 0 \
  "ALERT OnlyOffice: https://$BUREAU:65535/healthcheck returns 000" -- "$I" check /essai/distant-65535.conf
neuf
attendu "configure, OFFICE=distant" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/distant.conf
vrai "… la clé de scellement tirée, le secret JWT copié gardé tel quel" -- bash -c \
  "$(declare -f tire); tire $S/office-scellement && [ \"\$(sha256sum < $S/office-jwt | cut -d' ' -f1)\" = $J ] && grep -qxF 'secrets : différents' $M/journal"
vrai "… zcs-ng-office-config install : --url normalisée, --ca par défaut ; aucun appel du Document Server" -- bash -c \
  "grep -qxF 'zcs-ng-office-config$(args install --mode distant --jwt "$S/office-jwt" --scellement "$S/office-scellement" --dial 127.0.0.1:443 --nom "$FQDN" --url "https://$BUREAU:9443/" --ca "$S/office-ca.pem") (umask 0022)' $M/journal \
   && ! grep -q '^zcs-ng-office-ds-config' $M/journal"
vrai "… le status final dit l'empreinte épinglée" -- bash -c \
  "sed -n '/^== configure, OFFICE=distant\$/,/^== /p' $OUT/sorties.log | grep -qF 'OnlyOffice: relay certificate pinned ($S/office-ca.pem), SHA-256 fingerprint AB:CD:EF:01: the one'"
vrai "… OFFICE_CA, copié en 644, remis à root en 0600, et dit" -- bash -c \
  "[ \"\$(stat -c '%u:%g %a' $S/office-ca.pem)\" = '0:0 600' ] \
   && sed -n '/^== configure, OFFICE=distant\$/,/^== /p' $OUT/sorties.log | grep -qxF 'OnlyOffice: OFFICE_CA ($S/office-ca.pem) put back to root, 0600, like the rest of $S (it was root:root mode 644)'"
neuf
attendu "configure rejoué, OFFICE=distant" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/distant.conf
vrai "… OFFICE_CA déjà à root en 0600 : rien changé, rien dit" -- bash -c \
  "[ \"\$(stat -c '%u:%g %a' $S/office-ca.pem)\" = '0:0 600' ] \
   && ! sed -n '/^== configure rejoué, OFFICE=distant/,/^== /p' $OUT/sorties.log | grep -qF 'OFFICE_CA ($S/office-ca.pem) remis'"
# OFFICE_CA given elsewhere is the administrator's: in 0644, left as it is, by check and by configure.
cp /essai/relais.pem /essai/relais-ailleurs.pem; chmod 644 /essai/relais-ailleurs.pem
neuf
attendu "configure, OFFICE_CA ailleurs que par défaut" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/distant-ca-ailleurs.conf
vrai "… laissé tel quel, en 644, sans rien dire de son mode" -- bash -c \
  "[ \"\$(stat -c '%u:%g %a' /essai/relais-ailleurs.pem)\" = '0:0 644' ] \
   && ! sed -n '/^== configure, OFFICE_CA ailleurs/,/^== /p' $OUT/sorties.log | grep -qE 'OFFICE_CA \(/essai/relais-ailleurs\.pem\) (remis|est )' \
   && grep -qxF \"zcs-ng-office-config$(args install --mode distant --jwt "$S/office-jwt" --scellement "$S/office-scellement" --dial 127.0.0.1:443 --nom "$FQDN" --url "https://$BUREAU:9443/" --ca /essai/relais-ailleurs.pem) (umask 0022)\" $M/journal"
# OFFICE_CA at its default path, but a link: neither the link nor its target changed. A target not root's in 0600
# is an alert, in check and in configure (essais/serveur.py, I3, follows the link); in 0600, nothing said.
mv "$S/office-ca.pem" "$S/office-ca.pem.fichier"
cp /essai/relais.pem /essai/relais-cible.pem; chmod 644 /essai/relais-cible.pem
ln -s /essai/relais-cible.pem "$S/office-ca.pem"
attendu "check, OFFICE_CA par défaut, un lien vers un fichier en 644" 0 \
  "ALERT OnlyOffice: OFFICE_CA \($S/office-ca\.pem\) is a link to a file root:root mode 644: the installer does not change a link's mode" -- \
  "$I" check /essai/distant.conf
neuf
attendu "configure, OFFICE_CA par défaut, un lien vers un fichier en 644" 0 \
  "ALERT OnlyOffice: OFFICE_CA \($S/office-ca\.pem\) is a link to a file root:root mode 644: the installer does not change a link's mode" -- \
  "$I" configure /essai/distant.conf
vrai "… le lien et sa cible laissés tels quels, rien de « remis »" -- bash -c \
  "[ -L $S/office-ca.pem ] && [ \"\$(readlink $S/office-ca.pem)\" = /essai/relais-cible.pem ] \
   && [ \"\$(stat -c '%u:%g %a' /essai/relais-cible.pem)\" = '0:0 644' ] \
   && ! sed -n '/^== configure, OFFICE_CA par défaut, un lien vers un fichier en 644/,/^== /p' $OUT/sorties.log | grep -qF 'OFFICE_CA ($S/office-ca.pem) remis'"
chmod 600 /essai/relais-cible.pem
attendu "check, OFFICE_CA par défaut, un lien vers un fichier à root en 0600" 0 "OnlyOffice: the office machine answers \(https://$BUREAU:9443/\)" -- \
  "$I" check /essai/distant.conf
vrai "… rien dit d'OFFICE_CA" -- bash -c \
  "! sed -n '/^== check, OFFICE_CA par défaut, un lien vers un fichier à root/,/^== /p' $OUT/sorties.log | grep -qF 'OFFICE_CA ($S/office-ca.pem)'"
rm "$S/office-ca.pem"; mv "$S/office-ca.pem.fichier" "$S/office-ca.pem"
monde zcs-ng-office.status 1
attendu "status, OFFICE=distant : zcs-ng-office en défaut n'est qu'une alerte" 0 "ALERT OnlyOffice: zcs-ng-office faulty \(code 1\): office machine unreachable" -- \
  "$I" status /essai/distant.conf
monde zcs-ng-office.status 0
mv /usr/sbin/zcs-ng-office-config /usr/sbin/zcs-ng-office-config.garde
attendu "status, OFFICE=distant : zcs-ng-office-config absent n'est qu'une alerte" 0 \
  "ALERT OnlyOffice: zcs-ng-office absent \(/usr/sbin/zcs-ng-office-config is missing\): no editing; the mail does not depend on it" -- \
  "$I" status /essai/distant.conf
vrai "… jamais lancé, sans code 127" -- bash -c \
  "s=\$(sed -n '/^== status, OFFICE=distant : zcs-ng-office-config absent/,/^== /p' $OUT/sorties.log); ! grep -qE 'code 127|-config: No such file' <<<\"\$s\" && ! grep -q '^OnlyOffice: mode=' <<<\"\$s\""
mv /usr/sbin/zcs-ng-office-config.garde /usr/sbin/zcs-ng-office-config
attendu "check, OFFICE_CA vide : les autorités du système, que le certificat du relais ne passe pas" 0 \
  "ALERT OnlyOffice: https://$BUREAU:9443/healthcheck returns 000" -- "$I" check /essai/distant-ca-vide.conf
vrai "… et il dit OFFICE_CA vide" -- bash -c \
  "sed -n '/^== check, OFFICE_CA vide/,/^== /p' $OUT/sorties.log | grep -qF 'OnlyOffice: OFFICE_CA empty, nginx will trust the system'"
neuf
attendu "configure, OFFICE_CA vide" 0 "module zcs-ng-office: installed" -- "$I" configure /essai/distant-ca-vide.conf
vrai "… --ca ''" -- grep -qxF \
  "zcs-ng-office-config$(args install --mode distant --jwt "$S/office-jwt" --scellement "$S/office-scellement" --dial 127.0.0.1:443 --nom "$FQDN" --url "https://$BUREAU:9443/" --ca '') (umask 0022)" "$M/journal"
vrai "les secrets ne sont jamais sortis de leurs fichiers" -- muet "$S/office-jwt" "$S/office-scellement"

# ==================================================================================================================
# 3. HSTS : l'en-tête Strict-Transport-Security va sur la configuration globale, jamais sur le serveur
# ==================================================================================================================
# Sur la beta, au premier certificat reconnu, configure échouait : set_attr posait l'en-tête sur le serveur, interdit
# (violation de classe d'objet). Le faux zmprov ci-dessus le refuse maintenant sur le serveur, comme le vrai. Un
# en-tête déjà posé globalement par l'administrateur (multivalué) doit survivre.
echo "--- HSTS (configuration globale)"
neuf
echo "zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff" >> "$M/attr.cf"
courrier hsts "HSTS=oui"
attendu "configure, HSTS=oui : l'en-tête HSTS est posé, l'autre en-tête gardé" 0 \
  "setting: zimbraReverseProxyResponseHeaders = X-Content-Type-Options: nosniff Strict-Transport-Security: max-age=31536000" \
  -- "$I" configure /essai/hsts.conf
vrai "… sur la configuration globale (gcf) : HSTS et l'autre en-tête, une seule valeur chacun" -- bash -c \
  "grep -qxF 'zimbraReverseProxyResponseHeaders: Strict-Transport-Security: max-age=31536000' $M/attr.cf \
   && grep -qxF 'zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff' $M/attr.cf \
   && [ \"\$(grep -c 'Strict-Transport-Security' $M/attr.cf)\" = 1 ]"
vrai "… jamais sur le serveur (la violation de classe d'objet est évitée)" -- bash -c \
  "! grep -q zimbraReverseProxyResponseHeaders $M/attr.s.$FQDN"
attendu "configure rejoué, HSTS=oui : l'en-tête déjà à jour, rien reposé" 0 \
  "setting: zimbraReverseProxyResponseHeaders already up to date" -- "$I" configure /essai/hsts.conf

# 3b. HSTS=oui, un HSTS d'une autre valeur déjà posé (max-age=600) : ramené à la valeur canonique, sans doublon.
neuf
printf 'zimbraReverseProxyResponseHeaders: Strict-Transport-Security: max-age=600\n' > "$M/attr.cf"
attendu "configure, HSTS=oui : un HSTS à une autre valeur est ramené à la valeur canonique" 0 \
  "setting: zimbraReverseProxyResponseHeaders = Strict-Transport-Security: max-age=31536000" \
  -- "$I" configure /essai/hsts.conf
vrai "… une seule ligne HSTS, à max-age=31536000, le max-age=600 remplacé" -- bash -c \
  "grep -qxF 'zimbraReverseProxyResponseHeaders: Strict-Transport-Security: max-age=31536000' $M/attr.cf \
   && ! grep -q 'max-age=600' $M/attr.cf \
   && [ \"\$(grep -c 'Strict-Transport-Security' $M/attr.cf)\" = 1 ]"

# 3c. HSTS=non, un en-tête déjà posé : configure n'y touche pas (il ne possède que la ligne HSTS, qu'il ne pose pas ici).
neuf
printf 'zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff\n' > "$M/attr.cf"
courrier hsts-non
attendu "configure, HSTS=non : pas de HSTS posé, l'en-tête de l'administrateur laissé intact" 0 \
  "setting: no HSTS" -- "$I" configure /essai/hsts-non.conf
vrai "… l'autre en-tête est toujours là, aucun Strict-Transport-Security ajouté" -- bash -c \
  "grep -qxF 'zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff' $M/attr.cf \
   && ! grep -q 'Strict-Transport-Security' $M/attr.cf \
   && [ \"\$(grep -c '^zimbraReverseProxyResponseHeaders:' $M/attr.cf)\" = 1 ]"

# 3d. Lecture gcf en échec : configure échoue net au lieu de prendre la panne pour « aucun en-tête » et d'effacer les
# autres (sur 388db24, sans le durcissement, il continuait et les effaçait). L'attribut n'est pas réécrit.
neuf
printf 'zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff\n' > "$M/attr.cf"
touch "$M/gcf-fail"
attendu "configure, HSTS=oui, lecture gcf en échec : configure échoue au lieu de continuer" 1 \
  "reading the proxy's headers .* failed" -- "$I" configure /essai/hsts.conf
rm -f "$M/gcf-fail"
vrai "… l'attribut n'a pas été touché (l'autre en-tête intact, aucun HSTS ajouté)" -- bash -c \
  "grep -qxF 'zimbraReverseProxyResponseHeaders: X-Content-Type-Options: nosniff' $M/attr.cf \
   && ! grep -q 'Strict-Transport-Security' $M/attr.cf"

neuf
[ "$echec" = 0 ] && echo "RÉSULTAT : conforme" || echo "RÉSULTAT : en échec"
exit "$echec"
