#!/bin/bash
# Inside a throwaway jammy container, as root (started by installeur/essais/mise-a-jour.sh): fluid-ng-installer's
# upgrade against a fake Zimbra. The fakes (zmcontrol, zmprov, ldapsearch, zmzimletctl, ldap, zcs-ng-2fa-config,
# install.sh, systemctl) keep their state in /essai/monde; the GA packages are empty but dpkg installs them for real.
set -uo pipefail
I=/w/installeur/fluid-ng-installer
OUT=/w/out
M=/essai/monde
P=/essai/paquets
A=/essai/archives
ST=/root/fluid-ng-installer/maj
# nftables.service's drop-ins, one for each of our nft units, and the text of the firewall's.
NFTD=/etc/systemd/system/nftables.service.d
NFTD_FW="$(printf '[Service]\nExecStartPost=-/usr/bin/systemctl --no-block try-restart fluid-ng-pare-feu.service')"
PKGS="zimbra-core zimbra-ldap zimbra-logger zimbra-mta zimbra-snmp zimbra-store zimbra-apache zimbra-spell zimbra-memcached zimbra-proxy"
# What the installer gives install.sh to upgrade: zimbra-apache and zimbra-spell are no longer in its list (zm-build
# 0010), and the GA.7 archive no longer has them.
SANS_CORRECTEUR="zimbra-core zimbra-ldap zimbra-logger zimbra-mta zimbra-snmp zimbra-store zimbra-memcached zimbra-proxy"
GA3=10.1.21.GA.3.UBUNTU22.64
echec=0
exec > >(tee "$OUT/essai.log") 2>&1

# --- Tools: nftables, iproute2 and psmisc (fuser), from the jammy release pocket only; then apt has no source --------
rm -f /etc/apt/sources.list.d/*
# fr.archive.ubuntu.com, a mirror of every pocket: an outage of archive.ubuntu.com stops no test.
echo 'deb http://fr.archive.ubuntu.com/ubuntu jammy main' > /etc/apt/sources.list
{ apt-get -q update && DEBIAN_FRONTEND=noninteractive apt-get -q install -y --no-install-recommends nftables iproute2 psmisc; } \
  > "$OUT/outils.log" 2>&1 || { echo "outils : échec, voir outils.log"; exit 1; }
nft list tables > /dev/null || { echo "nft : le noyau refuse (CAP_NET_ADMIN ?)"; exit 1; }
# Then apt has no Ubuntu source: prepare-upgrade runs apt-get update, which reads only the tests' repositories in files.
: > /etc/apt/sources.list
apt-get -q update > /dev/null 2>&1

# --- Identity of the host: hostname -f must give HOSTNAME, which resolves to an address of the container --------
H=$(hostname); FQDN=$H.essai.lan
IPADDR=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -n 1)
{ echo "127.0.0.1 localhost"; echo "$IPADDR $FQDN $H"; grep -vwE "localhost|$H" /etc/hosts; } > /tmp/hosts
cat /tmp/hosts > /etc/hosts
[ "$(hostname -f)" = "$FQDN" ] || { echo "hostname -f : $(hostname -f), attendu $FQDN"; exit 1; }

# --- The fake Zimbra --------------------------------------------------------------------------------------------
useradd -r -m -d /opt/zimbra -s /bin/bash zimbra
mkdir -p /etc/systemd/system /opt/zimbra/bin /opt/zimbra/libexec /opt/zimbra/conf/ca /opt/zimbra/ssl /opt/zimbra/data/ldap/mdb/db \
         /opt/zimbra/common/bin /opt/zimbra/common/sbin /opt/zimbra/db/data "$M" "$P" "$A"
echo 'export PATH=/opt/zimbra/bin:/opt/zimbra/common/bin:$PATH' > /opt/zimbra/.bash_profile
echo '<localconfig/>' > /opt/zimbra/conf/localconfig.xml
echo 'certificat' > /opt/zimbra/ssl/essai.crt
head -c 100000 /dev/zero > /opt/zimbra/data/ldap/mdb/db/data.mdb
chown -R zimbra:zimbra /opt/zimbra
# As on a server (zmfixperms): /opt/zimbra itself is root's, without write for group or others; zimbra's below it.
chown root:root /opt/zimbra; chmod 755 /opt/zimbra

outil() { cat > "$1"; chmod 755 "$1"; }
# A fake daemon: what zmcontrol start, zmmailboxdctl and install.sh leave running, as slapd and mailboxd do. It keeps
# every descriptor of the run that started it.
cp /bin/sleep /essai/demon
printf '#!/bin/bash\nsetsid /essai/demon 3600 < /dev/null > /dev/null 2>&1 &\n' | outil /essai/demarrer
# Classic's login page as mailboxd serves it: zimbraWebClientLoginURL as it was when mailboxd last started (zmcontrol
# start, zmmailboxdctl start or restart, install.sh), kept in /essai/monde/page-servie; the proxy answers / with 302
# there, 200 when it is empty (web.py). As on a test VM: the root went to 302 for /ng/ once mailboxd had restarted.
printf '#!/bin/bash\nsed -n "s/^zimbraWebClientLoginURL: //p" /essai/monde/attr.cf > /essai/monde/page-servie 2> /dev/null\n' \
  | outil /essai/page-servie
outil /opt/zimbra/bin/zmcontrol <<'EOF'
#!/bin/bash
M=/essai/monde
echo "zmcontrol $*" >> $M/journal
case ${1:-} in
  status) case $(cat $M/services) in
            marche) printf 'Host %s\n\tldap      Running\n\tmailbox   Running\n' "$(hostname -f)" ;;
            muet) exit 0 ;;
            *) printf 'Host %s\n\tldap      Stopped\n\tmailbox   Stopped\n' "$(hostname -f)"; exit 1 ;;
          esac ;;
  stop)   echo arret > $M/services ;;
  start)  [ -e $M/demarrage-refuse ] && exit 1
          echo marche > $M/services; /essai/page-servie; /essai/demarrer ;;
  -v)     v=$(dpkg-query -W -f='${Version}' zimbra-core)
          [[ $v =~ ^([0-9.]+)\.GA\.([0-9]+)\.UBUNTU([0-9]+)\.64 ]]
          # As the real one says it (VM, GA.4 jammy): the version of zimbra-core as it is, with dots.
          echo "Release $v UBUNTU${BASH_REMATCH[3]}_64 FOSS edition." ;;
esac
EOF
printf '#!/bin/bash\necho "zmmailboxdctl $*" >> /essai/monde/journal\ncase $1 in start|restart) /essai/page-servie; /essai/demarrer ;; esac\n' \
  | outil /opt/zimbra/bin/zmmailboxdctl
# The proxy's configuration, as zmproxyconfgen writes it: the administration port (9071) only with
# zimbraReverseProxyAdminEnabled TRUE on the server. A start, restart or reload then opens it, as nginx does.
outil /opt/zimbra/libexec/zmproxyconfgen <<'EOF'
#!/bin/bash
M=/essai/monde
echo "zmproxyconfgen" >> $M/journal
{ echo "# nginx.conf.web, factice"
  grep -qx 'zimbraReverseProxyAdminEnabled: TRUE' "$M/attr.s.$(cat $M/hostname)" 2>/dev/null \
    && echo "    include /opt/zimbra/conf/nginx/includes/nginx.conf.web.admin.default;"; } > $M/nginx.conf.web
EOF
outil /opt/zimbra/bin/zmproxyctl <<'EOF'
#!/bin/bash
M=/essai/monde
echo "zmproxyctl $*" >> $M/journal
# reload refused while /essai/monde/zmproxyctl-refus exists.
[ "$1" != reload ] || [ ! -e $M/zmproxyctl-refus ] || exit 1
case $1 in start|restart) /essai/demarrer ;; esac
# Only the listener goes to the background, its descriptors redirected: a backgrounded list would keep the run's
# output open for as long as it lives.
case $1 in
  start|restart|reload)
    if grep -q 'nginx.conf.web.admin.default;' $M/nginx.conf.web 2>/dev/null && [ -z "$(ss -Hltn 'sport = :9071')" ]; then
      echo "zmproxyctl : 9071 ouvert" >> $M/journal
      setsid python3 -I -c 'import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", 9071)); s.listen()
time.sleep(3600)  # admin-9071' < /dev/null > /dev/null 2>&1 &
    fi ;;
esac
exit 0
EOF
# nginx -t: refuses while /essai/monde/nginx-refus exists, as nginx refuses a directive it was built without.
outil /opt/zimbra/common/sbin/nginx <<'EOF'
#!/bin/bash
[ ! -e /essai/monde/nginx-refus ] || { echo 'nginx: [emerg] unknown directive "limit_req_zone" in /etc/zcs-ng/nginx.d/zcs-ng-console.global.conf:2' >&2; exit 1; }
exit 0
EOF
outil /opt/zimbra/bin/zmlocalconfig <<'EOF'
#!/bin/bash
case ${!#} in
  zimbra_server_hostname) cat /essai/monde/hostname ;;
  zimbra_ldap_password) echo secret ;;
  ldap_url) echo "ldap://$(cat /essai/monde/hostname):389" ;;
  zimbra_ldap_userdn) echo "uid=zimbra,cn=admins,cn=zimbra" ;;
  mysql_data_directory) echo /opt/zimbra/db/data ;;
  mysql_socket) echo /opt/zimbra/data/tmp/mysql/mysql.sock ;;
  zimbra_mysql_user) echo zimbra ;;
  zimbra_mysql_password) echo sqlessai ;;
  # « zmlocalconfig -s » alone: every key, « key = value », as install.sh saves the localconfig; then the lines an
  # test adds (/essai/monde/localconfig-ajout).
  -s) for k in zimbra_server_hostname zimbra_ldap_password ldap_url zimbra_ldap_userdn mysql_data_directory \
        mysql_socket zimbra_mysql_user zimbra_mysql_password; do echo "$k = $("$0" -s -m nokey "$k")"; done
      [ ! -e /essai/monde/localconfig-ajout ] || cat /essai/monde/localconfig-ajout ;;
esac
EOF
# The MariaDB client, as fluid-ng-installer calls it after install.sh: zimbra's password in an options file read from a
# pipe, never among the arguments.
outil /opt/zimbra/common/bin/mysql <<'EOF'
#!/bin/bash
M=/essai/monde
for a; do [[ $a == *sqlessai* ]] && { echo "mysql : mot de passe en argument" >> $M/journal; exit 9; }; done
case ${1:-} in --defaults-file=/dev/fd/*) grep -qx 'password="sqlessai"' "${1#--defaults-file=}" || exit 1 ;; *) exit 1 ;; esac
cat $M/db.version
EOF
printf '#!/bin/bash\necho "mysql_upgrade  Ver 1.4 Distrib 10.1.25-MariaDB, for debian-linux-gnu (x86_64)"\n' | outil /opt/zimbra/common/bin/mysql_upgrade
# A small directory for the administrators and the domains (docs/installeur.md, 'Second factor for administrators'): records in /essai/monde/annuaire, separated by an empty line, « attribute: value » a line, « dn: »
# first. search <filter> [attribute…]: the records the filter matches (&, |, !, equality and presence, values without
# case), each with its dn and the attributes asked for (1.1: none). set <zimbraId> <attribute> <value>…: those
# attributes of that record replaced (an empty value removes one).
outil /essai/annuaire.py <<'EOF'
import sys
PATH = "/essai/monde/annuaire"


def load():
    try:
        text = open(PATH).read()
    except FileNotFoundError:
        return []
    return [[tuple(l.split(": ", 1)) for l in b.splitlines() if ": " in l] for b in text.split("\n\n") if b.strip()]


def parse(f, i):
    i += 1
    if f[i] in "&|":
        op, kids, i = f[i], [], i + 1
        while f[i] == "(":
            k, i = parse(f, i)
            kids.append(k)
        return (op, kids), i + 1
    if f[i] == "!":
        k, i = parse(f, i + 1)
        return ("!", k), i + 1
    j = f.index(")", i)
    a, v = f[i:j].split("=", 1)
    return ("=", a.lower(), v.lower()), j + 1


def match(n, r):
    if n[0] == "&":
        return all(match(k, r) for k in n[1])
    if n[0] == "|":
        return any(match(k, r) for k in n[1])
    if n[0] == "!":
        return not match(n[1], r)
    vals = [v.lower() for a, v in r if a.lower() == n[1]]
    return bool(vals) if n[2] == "*" else n[2] in vals


recs = load()
if sys.argv[1] == "search":
    node = parse(sys.argv[2], 0)[0]
    for r in recs:
        if match(node, r):
            print("\n".join("%s: %s" % (a, v) for a, v in r if a == "dn" or a in sys.argv[3:]) + "\n")
elif sys.argv[1] == "set":
    for r in recs:
        if ("zimbraId", sys.argv[2]) in r:
            pairs = sys.argv[3:]
            for a, v in zip(pairs[::2], pairs[1::2]):
                r[:] = [kv for kv in r if kv[0] != a] + ([(a, v)] if v else [])
            break
    else:
        sys.exit("zmprov : compte inconnu")
    open(PATH, "w").write("\n\n".join("\n".join("%s: %s" % kv for kv in r) for r in recs) + "\n")
EOF
outil /opt/zimbra/common/bin/ldapsearch <<'EOF'
#!/bin/bash
# The password must come on standard input (-y /dev/stdin), never on the command line. The administrators' filters
# and the domains' preauthentication go to /essai/annuaire.py; a secret asked for as an attribute is noted.
M=/essai/monde
pw=""; filtre=""; attrs=()
while [ $# -gt 0 ]; do
  case $1 in
    -y) [ "$2" = /dev/stdin ] && pw=$(cat); shift 2 ;;
    -w) echo "ldapsearch : mot de passe en argument" >> $M/journal; exit 9 ;;
    -H|-D|-b|-z|-o) shift 2 ;;
    -*) shift ;;
    *) if [ -z "$filtre" ]; then filtre=$1; else attrs+=("$1"); fi; shift ;;
  esac
done
[ "$pw" = secret ] || exit 49
for a in "${attrs[@]}"; do
  case $a in zimbraTwoFactorAuthSecret|zimbraPreAuthKey|userPassword) echo "ldapsearch : secret demandé ($a)" >> $M/journal ;; esac
done
# The administrators unreadable while /essai/monde/ldap-admins-illisible exists, as LDAP refusing the search; the
# accounts enrolled in a second factor, while /essai/monde/ldap-2fa-illisible exists.
case $filtre in
  *zimbraIsAdminAccount*) [ ! -e $M/ldap-admins-illisible ] || exit 1 ;;
  *zimbraTwoFactorAuthEnabled*) [ ! -e $M/ldap-2fa-illisible ] || exit 1 ;;
esac
case $filtre in
  *zimbraIsAdminAccount*|*zimbraPreAuthKey*) exec python3 -I /essai/annuaire.py search "$filtre" "${attrs[@]}" ;;
esac
c=${filtre#'(objectClass='}; c=${c%)}; [ "$c" = '*' ] && c=total
# The accounts of the survey, less those the upgrade made, named one by one (survey_filter): the same count file.
case $filtre in '(&(objectClass=zimbraAccount)(!(|(zimbraMailDeliveryAddress='*) c=zimbraAccount ;; esac
n=$(cat "$M/ldap.$c" 2>/dev/null || echo 3)
# The attributes of the first entry, while /essai/monde/<class>.ldif exists (zimbraCOS.ldif: the zimlets a class names).
for i in $(seq 1 "$n"); do
  printf 'dn: cn=%s-%s\n' "$c" "$i"; [ "$i" != 1 ] || [ ! -f "$M/$c.ldif" ] || cat "$M/$c.ldif"; printf '\n'
done
EOF
printf '#!/bin/bash\ncat /essai/monde/db.version\n' | outil /opt/zimbra/bin/mysql
outil /opt/zimbra/bin/zmprov <<'EOF'
#!/bin/bash
# Attributes in /essai/monde/attr.s.<server>, attr.d.<domain>, attr.c.<class of service>, attr.cf; « sa » lists
# /essai/monde/enroles.
M=/essai/monde
# zimbraDocumentServerHost, as the route of zcsplus reads and empties it (zcsplus_attrs). The VM showed it set on the
# server alone, the global empty, and nothing more: whether gs shows a value inherited from the global, and the line
# « # name » of gs given attributes, were not seen there. Both are suppositions here. By default, gs shows the
# server's own values only (as ProvUtil without -e), after its « # name » line, given attributes or not; while
# /essai/monde/gs-herite exists, gs shows the global's value of an attribute the server does not have. While
# /essai/monde/dsh-illisible exists, its read fails as its content says: gcf or gs (an ERROR line, code 1), gs-erreur
# (an ERROR line, code 0), gs-sans-nom (no « # name » line). /essai/monde/dsh-illisible-apres becomes dsh-illisible
# once ms or mcf has changed it. ms and mcf on it are noted; refused, nothing changed, while /essai/monde/dsh-refus
# exists; done, nothing changed, while /essai/monde/dsh-reste exists.
DSH=zimbraDocumentServerHost
# ms or mcf on DSH ($@: their arguments): 0 to change it, 1 refused (dsh-refus), 2 done without change (dsh-reste).
dsh_change() {
  [[ " $* " == *" $DSH "* ]] || return 0
  [ ! -e "$M/dsh-illisible-apres" ] || mv "$M/dsh-illisible-apres" "$M/dsh-illisible"
  [ ! -e "$M/dsh-refus" ] || { echo "ERROR: service.PERM_DENIED (essai)" >&2; return 1; }
  [ ! -e "$M/dsh-reste" ] || return 2
  return 0
}
# -l: by LDAP, without mailboxd; without it, by mailboxd (SOAP). Kept for each line of a batch.
L=""; [ "${1:-}" = -l ] && { L=-l; shift; }
# Without a command, one a line on standard input, as zmprov does in batch: a refused line does not stop the others,
# and the batch ends with 0.
if [ $# = 0 ]; then
  while read -r -a l; do for i in "${!l[@]}"; do [ "${l[$i]}" != '""' ] || l[$i]=; done; [ ${#l[@]} = 0 ] || "$0" $L "${l[@]}"; done
  exit 0
fi
cmd=$1; shift
fichier() { case $1 in s) echo "$M/attr.s.$2" ;; d) echo "$M/attr.d.$2" ;; c) echo "$M/attr.c.$2" ;; cf) echo "$M/attr.cf" ;; esac; }
modifier() {
  local f=$1 vus=" " a v; shift; touch "$f"
  while [ $# -ge 2 ]; do
    a=$1; v=$2; shift 2
    # As zmprov: -attr value takes that one value out, +attr value adds one.
    case $a in
      -*) grep -vxF "${a#-}: $v" "$f" > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"; continue ;;
      +*) echo "${a#+}: $v" >> "$f"; continue ;;
    esac
    case $vus in *" $a "*) ;; *) grep -v "^$a: " "$f" > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"; vus="$vus$a " ;; esac
    [ -n "$v" ] && echo "$a: $v" >> "$f"
  done
}
case $cmd in
  # The server's services read empty (gs … zimbraServiceEnabled) while /essai/monde/gs-vide exists.
  gs|gd|gc) t=$1; shift; f=$(fichier "${cmd#g}" "$t"); touch "$f"
         [ "$cmd" != gs ] || [ ! -e "$M/gs-vide" ] || [[ " $* " != *" zimbraServiceEnabled "* ]] || exit 0
         # A supposition, the VM did not show it: while /essai/monde/dsh-gs-global-seul exists, gs refuses an attribute
         # that zimbra-attrs.xml declares on the global configuration alone (the secret of the JWT).
         if [ "$cmd" = gs ] && [ -e "$M/dsh-gs-global-seul" ] && [[ " $* " == *" zimbraDocumentEditingJwtSecret "* ]]; then
           echo "ERROR: account.INVALID_ATTR_NAME (essai)" >&2; exit 1
         fi
         if [ "$cmd" = gs ] && [ -e "$M/dsh-illisible" ] && [[ " $* " == *" $DSH "* ]]; then
           case $(cat "$M/dsh-illisible") in
             gs) echo "ERROR: account.NO_SUCH_SERVER (essai)" >&2; exit 1 ;;
             gs-erreur) echo "ERROR: service.FAILURE (essai)" >&2; exit 0 ;;
             gs-sans-nom) for a in "$@"; do grep "^$a: " "$f"; done; exit 0 ;;
           esac
         fi
         if [ $# = 0 ]; then echo "# name $t"; cat "$f"
         elif [ "$cmd" = gs ]; then
           echo "# name $t"
           for a in "$@"; do grep "^$a: " "$f" || { [ ! -e "$M/gs-herite" ] || grep -s "^$a: " "$M/attr.cf"; }; done
         else for a in "$@"; do grep "^$a: " "$f"; done; fi ;;
  gcf)   f=$(fichier cf); touch "$f"
         if [ "$(cat "$M/dsh-illisible" 2>/dev/null)" = gcf ] && [[ " $* " == *" $DSH "* ]]; then
           echo "ERROR: service.FAILURE (essai)" >&2; exit 1
         fi
         for a in "$@"; do grep "^$a: " "$f"; done ;;
  gacf)  cat "$M/attr.cf" ;;
  # A change of one value (-attr or +attr) is noted, with its order among the other fakes. While
  # /essai/monde/ms-echec exists, ms changes nothing, fails, and the server's services are read empty from then on
  # (gs-vide). While /essai/monde/ms-vide-apres exists, ms changes the values, succeeds, and the same follows.
  ms|md|mc) t=$1; shift
         for a in "$@"; do case $a in [-+]zimbra*|"$DSH") echo "zmprov $cmd $t $*" >> "$M/journal"; break ;; esac; done
         if [ "$cmd" = ms ] && [ -e "$M/ms-echec" ]; then touch "$M/gs-vide"; exit 1; fi
         if [ "$cmd" = ms ]; then dsh_change "$@"; r=$?; [ $r != 1 ] || exit 1; [ $r != 2 ] || exit 0; fi
         modifier "$(fichier "${cmd#m}" "$t")" "$@"
         [ "$cmd" != ms ] || [ ! -e "$M/ms-vide-apres" ] || touch "$M/gs-vide" ;;
  mcf)   for a in "$@"; do [ "$a" != "$DSH" ] || { echo "zmprov mcf $*" >> "$M/journal"; break; }; done
         dsh_change "$@"; r=$?; [ $r != 1 ] || exit 1; [ $r != 2 ] || exit 0
         modifier "$(fichier cf)" "$@" ;;
  sa)    cat "$M/enroles" ;;
  # The servers: this host alone, or the lines of /essai/monde/serveurs while it exists; while
  # /essai/monde/gas-illisible exists, an ERROR line and 1.
  gas)   [ ! -e "$M/gas-illisible" ] || { echo "ERROR: service.FAILURE (essai)" >&2; exit 1; }
         if [ -e "$M/serveurs" ]; then cat "$M/serveurs"; else hostname -f; fi ;;
  # An account, by zimbraId, in /essai/monde/annuaire; noted, with -l when given; refused while /essai/monde/ma-refus
  # exists. zimbraFeatureTwoFactorAuthAvailable TRUE as the real one takes it: mailboxd checks it against the
  # extension of the second factor, which -l does not load. Under -l, the line is refused whole: nothing set, the
  # error on stderr, and a batch still ends with 0. By SOAP, refused while mailboxd does not answer, as long as the
  # proxy answers 504 (https-504 above 0).
  ma)    echo "zmprov ${L:+-l }ma $*" >> "$M/journal"
         [ ! -e "$M/ma-refus" ] || { echo "ERROR: service.PERM_DENIED (essai)" >&2; exit 1; }
         if [ -n "$L" ] && [[ " $* " == *" zimbraFeatureTwoFactorAuthAvailable TRUE "* ]]; then
           echo "ERROR: service.FAILURE (system failure: cannot make two-factor auth available because the extension is not deployed on this server)" >&2
           exit 1
         fi
         n=$(cat "$M/https-504" 2>/dev/null); [[ ${n:-0} =~ ^[0-9]+$ ]] || n=0
         if [ -z "$L" ] && [ "${n:-0}" -gt 0 ]; then
           echo "ERROR: zclient.IO_ERROR (invoke Connection refused, server: localhost)" >&2; exit 1
         fi
         python3 -I /essai/annuaire.py set "$@" || exit 1 ;;
  # flushCache, by SOAP to mailboxd: noted.
  fc)    echo "zmprov fc $*" >> "$M/journal" ;;
esac
exit 0
EOF
outil /opt/zimbra/libexec/zmslapcat <<'EOF'
#!/bin/bash
case $1 in -c) echo "dn: cn=config" > "$2/ldap-config.bak" ;; -a) exit 1 ;; *) echo "dn: uid=essai" > "$1/ldap.bak" ;; esac
EOF
# The zimlets deployed in LDAP, one a line in /essai/monde/zimlets, listed as the real one lists them; undeploy takes one
# out, noted, and fails on one that is not there.
outil /opt/zimbra/bin/zmzimletctl <<'EOF'
#!/bin/bash
M=/essai/monde
[ "${1:-}" = -l ] && shift
case ${1:-} in
  listZimlets)
    echo "Installed Zimlet files on this host:"; sed 's/^/\t/' "$M/zimlets" 2>/dev/null
    echo "Installed Zimlets in LDAP:"; sed 's/^/\t/' "$M/zimlets" 2>/dev/null
    echo "Available Zimlets in COS: default" ;;
  undeploy)
    echo "zmzimletctl undeploy $2" >> "$M/journal"
    grep -qxF "$2" "$M/zimlets" 2>/dev/null || exit 1
    grep -vxF "$2" "$M/zimlets" > "$M/zimlets.n"; cat "$M/zimlets.n" > "$M/zimlets"; rm -f "$M/zimlets.n" ;;
esac
EOF
# slapd alone (ldap start, ldap stop): noted, with its order among the other fakes; ldap start fails while
# /essai/monde/ldap-start-echec exists.
outil /opt/zimbra/bin/ldap <<'EOF'
#!/bin/bash
echo "ldap $*" >> /essai/monde/journal
[ "${1:-}" != start ] || [ ! -e /essai/monde/ldap-start-echec ] || exit 1
EOF
outil /usr/sbin/zcs-ng-2fa-config <<'EOF'
#!/bin/bash
M=/essai/monde
echo "zcs-ng-2fa-config $*" >> $M/journal
case $1 in
  status) exit "$(cat $M/2fa)" ;;
  install) if [ -e $M/2fa-reparable ]; then echo 0 > $M/2fa; exit 0; fi; exit 5 ;;
esac
EOF
# No systemd in the container: the units' ExecStart and ExecStop lines are run as they are. apt's timers and
# services have a state each, in /essai/monde/unites/<unit>: « <enablement> <active|inactive|failed> <masked 0|1> »; a
# mask keeps the enablement underneath, as systemd's does. A unit with both, a state and a file of its own (the
# OnlyOffice relay), has its lines run by start and stop as well, and a start whose ExecStart fails leaves it failed.
# The units without a state (the firewall's, the closure's) are enabled by a mark in /essai/monde/activees/<unit>, as
# by systemd's links: enable and reenable set it while their file is there, disable takes it away, is-enabled reads it.
# They are active by another mark, in /essai/monde/actives/<unit>, as RemainAfterExit keeps a oneshot: set by a start or
# a restart whose ExecStart succeeds, taken away by stop and by disable --now. As systemd: start leaves an active one as
# it is, restart plays its ExecStop first, reload plays its ExecReload on an active one only, without ExecStop. What
# they run is noted in /essai/monde/unites-journal, « <unit> <ExecStart|ExecStop|ExecReload> », the units' journal.
# A unit's file is read in /etc/systemd/system, else in /usr/lib/systemd/system, where a package puts it.
outil /usr/local/bin/systemctl <<'EOF'
#!/bin/bash
U=/essai/monde/unites
A=/essai/monde/activees; mkdir -p "$A"
P=/essai/monde/actives; mkdir -p "$P"
echo "systemctl $*" >> /essai/monde/journal
unit_file() {
  if [ ! -e "/etc/systemd/system/$1" ] && [ -e "/usr/lib/systemd/system/$1" ]; then echo "/usr/lib/systemd/system/$1"; else echo "/etc/systemd/system/$1"; fi
}
ligne() { sed -n "s/^$1=//p" "$(unit_file "$2")"; }
# executer <Exec line> <unit>: that line of the unit's file run, noted in the units' journal first.
executer() { echo "$2 $1" >> /essai/monde/unites-journal; eval "$(ligne "$1" "$2")"; }
lire() { read -r EN AC MA < "$U/$1"; }
ecrire() { echo "$EN $AC $MA" > "$U/$1"; }
cmd=$1; shift
quiet=0; now=0; units=()
for a in "$@"; do case $a in --quiet) quiet=1 ;; --now) now=1 ;; *) units+=("$a") ;; esac; done
case $cmd in
  daemon-reload) exit 0 ;;
  enable|reenable)
    for u in "${units[@]}"; do [ -e "$U/$u" ] || [ ! -e "/etc/systemd/system/$u" ] || touch "$A/$u"; done
    exit 0 ;;
  show)
    # show -p <property>[,<property>] [--value] <unit>: LoadState « loaded » for a unit with a state (« masked » when
    # masked), « not-found » without one; ActiveState from its state, « inactive » without one.
    props="" u="" value=0
    while [ $# -gt 0 ]; do
      case $1 in -p|--property) props="$props,$2"; shift ;; --property=*) props="$props,${1#*=}" ;; --value) value=1 ;; -*) ;; *) u=$1 ;; esac
      shift
    done
    if [ -e "$U/$u" ]; then lire "$u"; LS=loaded; [ "$MA" = 1 ] && LS=masked; else LS=not-found; AC=inactive; fi
    for p in ${props//,/ }; do
      case $p in LoadState) v=$LS ;; ActiveState) v=$AC ;; *) v="" ;; esac
      if [ $value = 1 ]; then echo "$v"; else echo "$p=$v"; fi
    done
    exit 0 ;;
  is-active)
    rc=3
    for u in "${units[@]}"; do
      if [ -e "$U/$u" ]; then lire "$u"; elif [ -e "$P/$u" ]; then AC=active; else AC=inactive; fi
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
  unmask) for u in "${units[@]}"; do [ -e "$U/$u" ] && { lire "$u"; MA=0; ecrire "$u"; }; done; exit 0 ;;
  reload)
    u=${units[0]}
    if [ -e "$U/$u" ]; then lire "$u"; elif [ -e "$P/$u" ]; then AC=active; else AC=inactive; fi
    [ "$AC" = active ] || { echo "Job for $u invalid." >&2; exit 1; }
    [ -n "$(ligne ExecReload "$u")" ] \
      || { echo "Failed to reload $u: Job type reload is not applicable for unit $u." >&2; exit 1; }
    executer ExecReload "$u" \
      || { echo "Job for $u failed because the control process exited with error code." >&2; exit 1; } ;;
  restart|start)
    u=${units[0]}
    if [ -e "$U/$u" ]; then
      lire "$u"; [ "$MA" = 1 ] && { echo "Failed to start $u: Unit $u is masked." >&2; exit 1; }
      # As systemd: a unit whose condition fails is skipped, and start succeeds all the same.
      for c in $(cat "/etc/systemd/system/$u.d/"*.conf 2>/dev/null | sed -n 's/^ConditionPathExists=!//p'); do
        [ -e "$c" ] && exit 0
      done
      # As systemd: start leaves a running unit as it is; restart stops it first.
      if [ -e "$(unit_file "$u")" ]; then
        if [ "$AC" = active ]; then [ "$cmd" = start ] && exit 0; eval "$(ligne ExecStop "$u")"; fi
        $(ligne ExecStart "$u") || { AC=failed; ecrire "$u"; echo "Job for $u failed because the control process exited with error code." >&2; exit 1; }
      fi
      AC=active; ecrire "$u"
    else
      if [ -e "$P/$u" ]; then [ "$cmd" = start ] && exit 0; executer ExecStop "$u"; fi
      rm -f "$P/$u"
      executer ExecStart "$u" || exit
      touch "$P/$u"
    fi ;;
  stop)
    for u in "${units[@]}"; do
      if [ ! -e "$U/$u" ]; then
        [ ! -e "$P/$u" ] || { executer ExecStop "$u"; rm -f "$P/$u"; }
        continue
      fi
      lire "$u"
      [ "$AC" = active ] && [ -e "$(unit_file "$u")" ] && eval "$(ligne ExecStop "$u")"
      AC=inactive; ecrire "$u"
    done
    exit 0 ;;
  disable)
    u=${units[0]}; rm -f "$A/$u"
    [ $now = 1 ] && [ -e "$(unit_file "$u")" ] && { rm -f "$P/$u"; executer ExecStop "$u"; }
    exit 0 ;;
esac
EOF
chown -R zimbra:zimbra /opt/zimbra; chown root:root /opt/zimbra
# Under Rosetta, binfmt_misc replaces argv[0]: « su - » starts no login shell and never reads .bash_profile.
# The fakes go into the default PATH as well (a real server reads zimbra's profile).
ln -s /opt/zimbra/bin/* /usr/local/bin/

# The proxy, seen from outside: 302 on 80; on 443, 504 as many times as /essai/monde/https-504 says, then 200, or for /
# 302 to Classic's login page as mailboxd serves it (/essai/monde/page-servie, when not empty).
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$FQDN" -addext "subjectAltName=DNS:$FQDN" \
  -keyout /essai/web.key -out /opt/zimbra/conf/ca/ca.pem 2> /dev/null
cat > /essai/web.py <<'EOF'
import http.server, os, socketserver, ssl, sys, threading
COUNT = "/essai/monde/https-504"
PAGE = "/essai/monde/page-servie"
class Web(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        if self.server.server_port == 80:
            self.send_response(302)
            self.send_header("Location", "https://" + sys.argv[1] + "/")
        else:
            code = 200
            try:
                n = int(open(COUNT).read())
                if n > 0:
                    code = 504
                    open(COUNT, "w").write(str(n - 1))
            except (OSError, ValueError):
                pass
            page = ""
            if code == 200 and self.path == "/":
                try:
                    page = open(PAGE).read().strip()
                except OSError:
                    pass
            if page:
                self.send_response(302)
                self.send_header("Location", page if "://" in page else "https://" + sys.argv[1] + page)
            else:
                self.send_response(code)
        self.send_header("Content-Length", "0")
        self.end_headers()
class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
plain = Server(("0.0.0.0", 80), Web)
threading.Thread(target=plain.serve_forever, daemon=True).start()
tls = Server(("0.0.0.0", 443), Web)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[2], sys.argv[3])
tls.socket = context.wrap_socket(tls.socket, server_side=True)
tls.serve_forever()
EOF
python3 -I /essai/web.py "$FQDN" /opt/zimbra/conf/ca/ca.pem /essai/web.key > "$OUT/web.log" 2>&1 &
WEB_PID=$!
for i in $(seq 1 20); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' --cacert /opt/zimbra/conf/ca/ca.pem --resolve "$FQDN:443:$IPADDR" "https://$FQDN/")" = 200 ] && break
  sleep 0.5
done

# The fake install.sh: what the real one does, as far as fluid-ng-installer sees it.
outil /essai/install.sh <<'EOF'
#!/bin/bash
set -u
M=/essai/monde
f=$1
echo "install.sh $f" >> "$M/journal"
# zmsetup's log, as it stays after a failure.
zmsetup_failed() { echo "Error while running a mysql command for zimbra: essai" > "/tmp/zmsetup.$(date +%Y%m%d-%H%M%S).log"; exit 1; }
# A first installation (the test sets Zimbra's zmcontrol aside, and the proxy down): its answers carry the
# passwords the installer drew, and are not kept. Zimbra comes back, and its proxy with it.
if grep -qx 'UPGRADE="no"' "$f"; then
  grep -q '^LDAPROOTPASS="[0-9a-f]\{36\}"$' "$f" || { echo "réponses d'installation sans mots de passe tirés"; exit 3; }
  # install.sh's own refusals (util/utilfunc.sh, checkRequired), as the real one prints them, with no journal of zmsetup:
  # the hosts file must hold a line for the name, and its 127.0.0.1 line must begin with localhost.
  if [ -e "$M/hosts-exige" ]; then
    lo=$(awk '{ sub(/#.*/, ""); if ($1 == "127.0.0.1" && NF >= 2) { print $2; exit } }' /etc/hosts)
    hl=$(sed -e 's/#.*//' /etc/hosts | awk -v h="$(hostname -f)" '{ for (i = 2; i <= NF; i++) { if ($i == h) { print $0; } } }')
    if { [ -n "$lo" ] && [ "$lo" != localhost ]; } || [ -z "$hl" ]; then
      printf '\n  ERROR: Installation can not proceeed.  Please fix your /etc/hosts file\n  to contain:\n\n  <ip> <FQDN> <HN>\n\n  Where <IP> is the ip address of the host, \n  <FQDN> is the FULLY QUALIFIED host name, and\n'
      exit 1
    fi
  fi
  [ -e "$M/install-refus" ] && { printf '\n  ERROR: Zimbra installation requires something else (essai)\n  line two of the refusal\n\n'; exit 1; }
  [ -e "$M/install-echoue" ] && { echo "échec voulu"; zmsetup_failed; }
  # A failure line in zmsetup's journal, then install.sh does not end (a child under su that never ends). The journal
  # shows a password the installer drew.
  if [ -e "$M/install-abandon" ]; then
    j=/tmp/zmsetup.$(date +%Y%m%d-%H%M%S).log
    { echo "* Failed to connect to mysql...giving up!"; echo "Error: $(sed -n 's/^LDAPROOTPASS="\(.*\)"$/\1/p' "$f") refused"
      echo "$(date '+%a %b %e %H:%M:%S %Y') *** Running as zimbra user: /opt/zimbra/bin/zmprov createAccount"; } > "$j"
    su zimbra -s /bin/bash -c 'sleep 3602' & wait
  fi
  mv /essai/zmcontrol.de-cote /opt/zimbra/bin/zmcontrol || exit 2
  echo "zimbraPrefCalendarFirstDayOfWeek: 0" > "$M/attr.c.default"; chmod 666 "$M/attr.c.default"
  echo marche > "$M/services"; /essai/page-servie; /essai/demarrer
  setsid python3 -I /essai/web.py "$(hostname -f)" /opt/zimbra/conf/ca/ca.pem /essai/web.key < /dev/null > /dev/null 2>&1 &
  for i in $(seq 1 20); do
    case $(curl -s -o /dev/null -w '%{http_code}' --cacert /opt/zimbra/conf/ca/ca.pem "https://$(hostname -f)/") in
      200|302) exit 0 ;;
    esac
    sleep 0.5
  done
  echo "le proxy factice ne répond pas"; exit 5
fi
cat "$f" > "$M/reponses-vues"
grep -q PASS "$f" && { echo "un mot de passe dans les réponses"; exit 4; }
. "$f"
[ "${UPGRADE:-}" = yes ] && [ "${STARTSERVERS:-}" = yes ] || { echo "UPGRADE=${UPGRADE:-} STARTSERVERS=${STARTSERVERS:-}"; exit 3; }
[ -e "$M/install-echoue" ] && { echo "échec voulu"; zmsetup_failed; }
# A mysql_upgrade in full: the fake stops the server (zmupgrade's doMysqlUpgrade).
[[ "$(cat /opt/zimbra/db/data/mysql_upgrade_info 2>/dev/null)" == 10.1.25-MariaDB* ]] \
  || { echo "mysql_upgrade en entier : le serveur s'arrête"; zmsetup_failed; }
# A mariadb-upgrade of $M/mdb-duree seconds, as zmupgrade runs it (zm-build 0006), in zmsetup's journal; with
# $M/mdb-echec, it fails, and zmupgrade with it.
if [ -e "$M/mdb-duree" ]; then
  J=/tmp/zmsetup.$(date +%Y%m%d-%H%M%S).log; jd() { echo "$(date '+%a %b %e %H:%M:%S %Y') $*" >> "$J"; }
  jd "Running mysql_upgrade..."; sleep "$(cat "$M/mdb-duree")"
  if [ -e "$M/mdb-echec" ]; then jd "failed (exit status 1), see /opt/zimbra/data/tmp/mysql_upgrade.out"; jd "UPGRADE FAILED - exiting"; exit 1; fi
  jd "done."
fi
cd "$(dirname "$0")"
echo arret > "$M/services"
dpkg -i --auto-deconfigure packages/*.deb || exit 2
v=$(dpkg-query -W -f='${Version}' zimbra-core); d=$(date +%s)
printf '%s: INSTALL SESSION START\n%s: UPGRADED zimbra-core_%s_amd64.deb\n%s: INSTALL SESSION COMPLETE\n%s: CONFIG SESSION START\n%s: CONFIG SESSION COMPLETE\n' \
  "$d" "$d" "$v" "$d" "$d" "$d" >> /opt/zimbra/.install_history
f=$M/attr.s.$HOSTNAME; grep -v '^zimbraServerVersion: ' "$f" > "$f.n"; echo "zimbraServerVersion: $v" >> "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"
# The route leaves no zimbra-* package of its own known to dpkg when install.sh runs (RC_PURGE_FIRST).
# zimbra-onlyoffice, which its postrm keeps in « rc », still known in any state but « n » (not installed): noted in
# the journal, for the test to require none.
k=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' zimbra-onlyoffice 2> /dev/null | awk '$1 !~ /^.n/ { print $2 }')
[ -z "$k" ] || echo "dpkg connaît encore, quand install.sh tourne : $k" >> "$M/journal"
# A multi-valued attribute given back in another order (as zimbraServiceEnabled was on the VM), or with one value more.
if [ -e "$M/ordre" ]; then
  { grep -v '^zimbraServiceEnabled: ' "$f"; grep '^zimbraServiceEnabled: ' "$f" | tac; } > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"
fi
[ -e "$M/valeur-en-plus" ] && echo "zimbraServiceEnabled: neuf" >> "$f"
[ -e "$M/apres-2fa" ] && cat "$M/apres-2fa" > "$M/2fa"
[ -e "$M/perte-compte" ] && echo 2 > "$M/ldap.zimbraAccount"
echo marche > "$M/services"; /essai/page-servie; /essai/demarrer
EOF

monde() { printf '%s\n' "$2" > "$M/$1"; chmod 666 "$M/$1"; }
monde services marche; monde 2fa 0; monde db.version 118; monde hostname "$FQDN"
monde enroles "a@essai.lan"; monde journal ""; monde page-servie ""
# apt's timers before any run: apt-daily on, apt-daily-upgrade disabled by the administrator.
U=$M/unites; mkdir -p "$U"
unite() { echo "$2" > "$U/$1"; }
unites() { cat "$U/apt-daily.timer" "$U/apt-daily-upgrade.timer" | paste -sd'|'; }
# The installer's drop-ins, which suspend apt's timers: « 2 » while they are suspended, « 0 » once given back.
DROPINS="/etc/systemd/system/apt-daily.timer.d/fluid-ng-installer.conf /etc/systemd/system/apt-daily-upgrade.timer.d/fluid-ng-installer.conf"
dropins() { local d n=0; for d in $DROPINS; do [ -e "$d" ] && n=$((n + 1)); done; [ "$n" = "$1" ]; }
# What the installer gives by hand to set them back: the drop-ins removed, then the ones that ran started.
A_LA_MAIN="rm -f $DROPINS && systemctl daemon-reload"
AVANT="enabled active 0|disabled inactive 0"
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"
# zimbra.service, generated from /etc/init.d/zimbra: active, Zimbra started with the machine. No file of its own: a
# start marks it active, as /etc/init.d/zimbra start would on a running Zimbra. The installer's drop-in on it skips it
# at boot during an upgrade (zimbra_unit_suspend).
unite zimbra.service "enabled active 0"
ZDROPIN=/etc/systemd/system/zimbra.service.d/fluid-ng-installer.conf
zunite() { cat "$U/zimbra.service"; }
# A boot under the drop-in: the unit comes up inactive, and systemd's start of it is skipped.
demarrage() { unite zimbra.service "enabled inactive 0"; systemctl start zimbra.service; }
# The default class of service of the installed server: its week set to start on Wednesday by its administrator.
monde attr.c.default "zimbraPrefCalendarFirstDayOfWeek: 3"
monde "attr.s.$FQDN" "$(printf 'zimbraServerVersion: %s\nzimbraServiceEnabled: ldap\nzimbraServiceEnabled: mailbox\nzimbraServiceEnabled: proxy' "$GA3")"; monde attr.cf "zimbraComponentAvailable: essai"
chmod 777 "$M"
printf '1700000000: INSTALL SESSION START\n1700000000: INSTALLED zimbra-core_%s_amd64.deb\n1700000000: INSTALL SESSION COMPLETE\n1700000000: CONFIG SESSION START\n1700000000: CONFIG SESSION COMPLETE\n' \
  "$GA3" > /opt/zimbra/.install_history

# --- Fake packages and archives ---------------------------------------------------------------------------------
paquet() { # paquet <dir> <name> <version> [Depends] [postrm's body] [tree: its files, and its maintainer scripts in DEBIAN/]
  local d; d=$(mktemp -d); [ -z "${6:-}" ] || cp -a "$6/." "$d/"; mkdir -p "$d/DEBIAN" "$1"
  { echo "Package: $2"; echo "Version: $3"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
    [ -n "${4:-}" ] && echo "Depends: $4"; echo "Description: paquet factice de l'essai de mise à jour"; } > "$d/DEBIAN/control"
  # A postrm: dpkg -r then leaves the package in rc (config-files), for its purge; without postrm nor conffiles, it
  # purges it at once.
  if [ -n "${5:-}" ]; then printf '#!/bin/sh\n%s\n' "$5" > "$d/DEBIAN/postrm"; chmod 755 "$d/DEBIAN/postrm"; fi
  dpkg-deb --root-owner-group -Zxz --build "$d" "$1/${2}_${3}_amd64.deb" > /dev/null; rm -rf "$d"
}
serie() { # serie <dir> <version> [new dependency of zimbra-store]
  local p dep
  for p in $PKGS; do
    dep=""; [ "$p" = zimbra-core ] || dep="zimbra-core (= $2)"
    # As zm-build's rpmconf/Spec: zimbra-spell and zimbra-apache depend on zimbra-core without a version, so an
    # archive without them (GA.7) leaves them to install.sh's purge, not to apt.
    case $p in zimbra-spell|zimbra-apache) dep="zimbra-core" ;; esac
    [ "$p" = zimbra-store ] && [ -n "${3:-}" ] && dep="$dep, $3"
    paquet "$1" "$p" "$2" "$dep"
  done
  [ -n "${3:-}" ] && paquet "$1" "$3" "$2"
}
archive() { # archive <name> <version> <platform>
  local z=$A/src/zcs-$1
  serie "$z/packages" "$2" zimbra-nouveau
  echo "$3" > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
  tar -C "$A/src" -czf "$A/$1.tgz" "zcs-$1"; rm -rf "$z"
}
# An archive whose zimbra-store also depends on packages of the repository (zm-build's *-components).
archive_depot() { # archive_depot <name> <dependencies>
  local z=$A/src/zcs-$1 v=10.1.21.GA.4.UBUNTU22.64+zcsng1
  serie "$z/packages" "$v" zimbra-nouveau
  paquet "$z/packages" zimbra-store "$v" "zimbra-core (= $v), zimbra-nouveau, $2"
  echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
  tar -C "$A/src" -czf "$A/$1.tgz" "zcs-$1"; rm -rf "$z"
}
# Our repository, in files, pinned at 1001 as zcsngConfigureApt pins ours: one package per argument,
# « name|version|Conflicts|Depends ». Written without dpkg-dev: the Packages index by hand.
DEPOT=/essai/depot
depot() {
  local spec n v c dep d f
  rm -rf "$DEPOT"; mkdir -p "$DEPOT"; chmod 755 /essai "$DEPOT"
  for spec in "$@"; do
    IFS='|' read -r n v c dep <<<"$spec"
    d=$(mktemp -d); mkdir -p "$d/DEBIAN"
    { echo "Package: $n"; echo "Version: $v"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
      [ -n "$c" ] && echo "Conflicts: $c"; [ -n "$dep" ] && echo "Depends: $dep"; echo "Description: paquet factice du dépôt"; } > "$d/DEBIAN/control"
    dpkg-deb --root-owner-group -Zxz --build "$d" "$DEPOT/${n}_${v}_amd64.deb" > /dev/null; rm -rf "$d"
  done
  for f in "$DEPOT"/*.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
  done > "$DEPOT/Packages"
  printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum "$DEPOT/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT/Packages")" > "$DEPOT/Release"
  echo "deb [trusted=yes] file:$DEPOT ./" > /etc/apt/sources.list.d/essai-depot.list
  printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot
  apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
    -o APT::List-Cleanup=0 > "$OUT/depot-update.log" 2>&1
}
reponses() { # reponses <name> [ADMIN_NETWORKS]
  cat > "/essai/$1.conf" <<EOF
HOSTNAME=$FQDN
DOMAIN=essai.lan
ARCHIVE=$A/$1.tgz
ARCHIVE_SHA256=$(sha256sum "$A/$1.tgz" | cut -d' ' -f1)
MIN_RAM_MB=100
ADMIN_NETWORKS=${2-192.0.2.0/24 2001:db8::/32}
FIREWALL=oui
HSTS=non
APT_REPOSITORY=non
ADMIN_SECOND_FACTOR=oui
EOF
}
serie "$P/ga3" "$GA3"
paquet "$P/ga3" zcs-ng-2fa 0.9.5-zcsng1 "zimbra-store (>= 10.1.21~), zimbra-store (<< 10.1.22~)"
# A module as the console and ActiveSync are: a zcs-ng-* package that depends on zimbra-proxy, and its -config.
paquet "$P/ga3" zcs-ng-essai 1.0-zcsng1 "zimbra-proxy"
printf '#!/bin/bash\necho "zcs-ng-essai-config $*" >> /essai/monde/journal\n' | outil /usr/sbin/zcs-ng-essai-config
# The console (zcs-ng-admin): its install refuses, as the real one does (portail_admin), while the proxy's
# configuration does not include the administration port.
paquet "$P/admin" zcs-ng-admin 0.6.3-zcsng1 "zimbra-proxy"
outil /usr/sbin/zcs-ng-admin-config <<'EOF'
#!/bin/bash
M=/essai/monde
echo "zcs-ng-admin-config $*" >> $M/journal
case $1 in
  install) grep -q 'nginx.conf.web.admin.default;' $M/nginx.conf.web 2>/dev/null && exit 0
           echo "zcs-ng-admin : le port d'administration du proxy est fermé (zimbraReverseProxyAdminEnabled) : la console passe par lui" >&2
           exit 3 ;;
  status) exit 0 ;;
esac
EOF
dpkg -i "$P"/ga3/*.deb > "$OUT/dpkg-ga3.log" 2>&1 || { echo "installation GA.3 factice : échec"; exit 1; }
archive ga4    10.1.21.GA.4.UBUNTU22.64+zcsng1 UBUNTU22_64
archive ga5    10.1.21.GA.5.UBUNTU22.64+zcsng1 UBUNTU22_64
archive ga6    10.1.21.GA.6.UBUNTU22.64+zcsng1 UBUNTU22_64
archive meme   10.1.21.GA.3.UBUNTU22.64+zcsng1 UBUNTU22_64
archive bas    10.1.21.GA.2.UBUNTU22.64+zcsng1 UBUNTU22_64
archive noble  10.1.21.GA.4.UBUNTU24.64+zcsng1 UBUNTU24_64
archive base22 10.1.22.GA.5.UBUNTU22.64+zcsng1 UBUNTU22_64
PKGS="$SANS_CORRECTEUR" archive ga7 10.1.21.GA.7.UBUNTU22.64+zcsng1 UBUNTU22_64
archive_depot composants "zimbra-store-components (>= 1.0), zimbra-extra"
archive_depot sans-composant "zimbra-absent-components"
archive_depot composant-rev "zimbra-rev-components"
for a in ga4 ga5 meme bas noble base22 composants sans-composant composant-rev; do reponses $a; done
reponses ga6 ""
echo 'MODULES=zcs-ng-essai zcs-ng-admin' >> /essai/ga5.conf
# A first installation with the console, the console open to one network.
sed 's|^ADMIN_NETWORKS=.*|ADMIN_NETWORKS=192.0.2.0/24|' /essai/ga6.conf > /essai/neuve.conf
echo 'MODULES=zcs-ng-admin' >> /essai/neuve.conf
# The console with FIREWALL=non (refused), with FIREWALL=externe (accepted), and with ADMIN_NETWORKS empty (said).
sed 's|^FIREWALL=.*|FIREWALL=non|' /essai/ga5.conf > /essai/sans-pare-feu.conf
sed 's|^FIREWALL=.*|FIREWALL=externe|' /essai/ga5.conf > /essai/console-externe.conf
sed 's|^ADMIN_NETWORKS=.*|ADMIN_NETWORKS=|' /essai/ga5.conf > /essai/console-locale.conf
sed 's|^MODULES=.*|MODULES=zcs-ng-essai zcs-ng-admin zcs-ng-2fa|' /essai/ga5.conf > /essai/console-2fa.conf
sed 's/^ARCHIVE_SHA256=.*/ARCHIVE_SHA256=0000/' /essai/ga4.conf > /essai/empreinte.conf
# FIRST_DAY_OF_WEEK: Sunday for a first installation, and two values refused.
{ cat /essai/neuve.conf; echo 'FIRST_DAY_OF_WEEK=0'; } > /essai/dimanche.conf
{ cat /essai/ga4.conf; echo 'FIRST_DAY_OF_WEEK=7'; } > /essai/jour-7.conf
{ cat /essai/ga4.conf; echo 'FIRST_DAY_OF_WEEK=lundi'; } > /essai/jour-lundi.conf

# --- Tests -----------------------------------------------------------------------------------------------------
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
etat() { sed -n 's/^STATE=//p' "$ST/etat" 2>/dev/null; }
# A lock nobody holds. Not a look at /proc/<pid>/fd: root reads no fd link of zimbra's processes in the container
# (no CAP_SYS_PTRACE). This is the symptom itself: a daemon started by a run kept its descriptor, and the lock.
libre() { flock -n "$1" true; }
VERROU=/root/fluid-ng-installer/verrou
table() { nft list table inet fluid_ng_maintenance 2>/dev/null; }
passage() { sed -n 's/^DIR=//p' "$ST/etat"; }
# The pin of the packages kept above our repository ('Above our repository' of docs/installeur.md).
AP=/etc/apt/preferences.d/00-fluid-ng-above
# apt-get -s as apt would run it without that pin.
sans_pin() {
  local d f; d=$(mktemp -d)
  for f in /etc/apt/preferences.d/*; do [ "$f" = "$AP" ] || cp "$f" "$d/"; done
  LC_ALL=C apt-get -s -q -o Dir::Etc::PreferencesParts="$d" "$@"; rm -rf "$d"
}
tenu() { # tenu <package> <version>: held there by the pin, in 1002, its candidate
  grep -A1 -x "Package: $1" "$AP" | grep -qxF "Pin: version $2" && LC_ALL=C apt-cache policy "$1" > /tmp/pt \
    && grep -qxF " *** $2 1002" /tmp/pt && grep -qxF "  Candidate: $2" /tmp/pt
}
nb() { grep -c -- "$1" "$M/journal"; }
# What a return to the snapshot gives back in the tests: no state, no closure, Zimbra running.
instantane() {
  rm -f "$ST/etat" /etc/fluid-ng/maintenance.nft /etc/systemd/system/fluid-ng-maintenance.service "$M/install-echoue" \
    "$NFTD/fluid-ng-maintenance.conf" "$M/actives/fluid-ng-maintenance.service"
  nft delete table inet fluid_ng_maintenance 2> /dev/null; monde services marche
  unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"
  rm -rf "${ZDROPIN%/*}"; unite zimbra.service "enabled active 0"
}
# The dpkg lock, held as apt holds it (fcntl), by a process of its own.
verrou_dpkg() {
  rm -f /tmp/verrou-pris
  python3 -I -c 'import fcntl, sys, time
f = open("/var/lib/dpkg/lock-frontend", "a")
fcntl.lockf(f, fcntl.LOCK_EX)
open(sys.argv[1], "w").close()
time.sleep(600)' /tmp/verrou-pris &
  DPKG_PID=$!
  for i in $(seq 1 50); do [ -e /tmp/verrou-pris ] && break; sleep 0.1; done
}
# That lock let go as soon as the installer's log says once more that it waits for apt; two minutes at most.
verrou_lache_a_l_attente() {
  local n; n=$(grep -c 'apt is busy' /var/log/fluid-ng-installer.log 2> /dev/null); n=${n:-0}
  ( for i in $(seq 1 600); do
      [ "$(grep -c 'apt is busy' /var/log/fluid-ng-installer.log 2> /dev/null)" -gt "$n" ] 2> /dev/null && break
      sleep 0.2
    done; kill "$DPKG_PID" ) &
}
section() { sed -n "/^== $1/,/^== /p" "$OUT/sorties.log"; }
sans() { # sans <section> <text>: the section is there, and does not say it
  local s; s=$(section "$1"); [ -n "$s" ] && ! grep -qF -- "$2" <<<"$s"
}
# trace <label> -- command…: its output in sorties.log under the label, whatever its code (status' and check's depend
# on the rest of this world).
trace() { local label=$1; shift 2; printf '%s\n' "== $label" "$("$@" 2>&1)" >> "$OUT/sorties.log"; }
# dit <section> <line>: the section says that line, whole.
# Read whole before grep, like sans(): a section over a buffer long, cut short by grep -q, would be a SIGPIPE under
# pipefail.
dit() { local s; s=$(section "$1") && grep -qxF -- "$2" <<<"$s"; }
# avant <section> <ERE>…: each said in the section, in that order (the first line that matches each). The « == »
# lines (the section's own label, and the next one's) are left out: a pattern found in a label would match there.
avant() {
  local s p n prev=0; s=$(section "$1" | sed '/^== /d'); shift
  [ -n "$s" ] || return 1
  for p; do
    n=$(grep -nE -m 1 -- "$p" <<<"$s" | cut -d: -f1)
    [ -n "$n" ] && [ "$n" -gt "$prev" ] || return 1
    prev=$n
  done
}
# sans_avant_status <section> <text>: the section is there, and its lines before those of the status that configure
# runs last (from « services: ») do not say it.
sans_avant_status() {
  local s; s=$(section "$1" | sed '/^services: /,$d'); [ -n "$s" ] && ! grep -qF -- "$2" <<<"$s"
}
# sans_sonde <section>: the section is there, says the window's line, and no line of a web probe (http_check's, or
# http_port_check's in mode https), whatever the host's name.
FENETRE_SAUTEE="update window: Zimbra stopped, web probes skipped"
sans_sonde() {
  local s; s=$(section "$1")
  [ -n "$s" ] && grep -qxF -- "$FENETRE_SAUTEE" <<<"$s" && ! grep -qE '^https?://[^ ]+/: ' <<<"$s"
}

# An administrator at a terminal: the command, after « -- », in a pseudo-terminal; the answers before it typed one
# after each question that ends in « [y/N] », or in PTY_INVITE, in their order. What the terminal shows is printed,
# without its carriage returns, and the command's code returned. Two deadlines, so that a test fails instead of
# hanging; on either, the command is killed, with its process group, what it showed printed, and 124 returned, as
# timeout:
#   - nothing read for 60 s: a question that never comes, and the command waits on its read;
#   - still there after 900 s, whatever it writes: a command that writes without end and never asks.
# Of a long output, only its first and last 64 KiB are kept and shown.
cat > /essai/pty.py <<'EOF'
import os, select, signal, sys, time
QUIET_MAX, TOTAL_MAX, KEEP = 60, 900, 65536
PROMPT = os.environ.get("PTY_INVITE", "[y/N] ").encode()
sep = sys.argv.index("--")
answers, cmd = sys.argv[1:sep], sys.argv[sep + 1:]
pid, fd = os.forkpty()
if pid == 0:
    os.execvp(cmd[0], cmd)
head, tail, edge, total, prompts, sent, status = b"", b"", b"", 0, 0, 0, None
start = last = time.monotonic()

def shown():
    cut = total - len(head) - len(tail)
    if cut:
        text = head.decode("utf-8", "replace") + "\n[... %d octets non montrés ...]\n" % cut + tail.decode("utf-8", "replace")
    else:
        text = (head + tail).decode("utf-8", "replace")
    return text.replace("\r", "")

def give_up(why):
    # forkpty made the command a session leader: its process group is its pid.
    for kill in (os.killpg, os.kill):
        try:
            kill(pid, signal.SIGKILL)
            break
        except OSError:
            pass
    os.waitpid(pid, 0)
    sys.stdout.write(shown())
    sys.stdout.write("\npty.py : %s, la commande est tuée\n" % why)
    sys.exit(124)

while True:
    if status is None and time.monotonic() - start > TOTAL_MAX:
        give_up("toujours là après %d s" % TOTAL_MAX)
    ready, _, _ = select.select([fd], [], [], 0.5)
    if ready:
        try:
            data = os.read(fd, 4096)
        except OSError:
            data = b""
        if not data:
            break
        last = time.monotonic()
        total += len(data)
        # A question cut between two reads still counts once: edge holds the end of what came before.
        prompts += (edge + data).count(PROMPT)
        edge = (edge + data)[-(len(PROMPT) - 1):]
        if len(head) < KEEP:
            n = KEEP - len(head)
            head, data = head + data[:n], data[n:]
        tail = (tail + data)[-KEEP:]
        if sent < len(answers) and prompts > sent:
            os.write(fd, answers[sent].encode() + b"\n")
            sent += 1
    elif status is not None:
        break
    elif time.monotonic() - last > QUIET_MAX:
        give_up("rien lu depuis %d s" % QUIET_MAX)
    if status is None:
        done, st = os.waitpid(pid, os.WNOHANG)
        if done:
            status = st
if status is None:
    status = os.waitpid(pid, 0)[1]
sys.stdout.write(shown())
sys.exit(os.waitstatus_to_exitcode(status))
EOF
attendu "check sur l'installation factice" 0 "checks: ok" -- "$I" check /essai/ga4.conf
attendu "FIRST_DAY_OF_WEEK=7 : refusé" 1 "FIRST_DAY_OF_WEEK: a digit, from 0 \\(Sunday\\) to 6 \\(Saturday\\), not '7'" -- "$I" check /essai/jour-7.conf
attendu "FIRST_DAY_OF_WEEK=lundi : refusé" 1 "FIRST_DAY_OF_WEEK: a digit, .* not 'lundi'" -- "$I" check /essai/jour-lundi.conf
vrai "… check sur un Zimbra installé ne parle pas de l'agenda : le réglage n'est posé qu'à l'installation" -- \
  sans "check sur l'installation factice" "calendar: the week"
vrai "… un serveur dans l'annuaire : check ne dit pas « plusieurs serveurs »" -- \
  sans "check sur l'installation factice" "multi-server"
vrai "… ni « serveurs de l'annuaire illisibles »" -- sans "check sur l'installation factice" "directory servers unreadable"
# Several servers in the directory: check refuses, and so prepare-upgrade (its check comes first) and configure,
# before anything changes. Only the lines shaped as a host name count: a line of a talkative profile is not a server.
# Unreadable: said by check, not refused; prepare-upgrade refuses it before it closes anything.
printf '%s\n' "$FQDN" autre.essai.lan > "$M/serveurs"
attendu "plusieurs serveurs dans l'annuaire : check refuse" 1 \
  "^multi-server installation \\(2 in the directory: $FQDN autre\\.essai\\.lan\\): the installer takes a single server only" -- \
  "$I" check /essai/ga4.conf
attendu "plusieurs serveurs : prepare-upgrade refuse, rien n'a été changé" 1 \
  "checks failed, nothing has been changed" -- "$I" prepare-upgrade /essai/ga4.conf
vrai "… ni état de mise à jour ni fermeture" -- bash -c "[ -z \"\$(sed -n 's/^STATE=//p' $ST/etat 2>/dev/null)\" ] && ! nft list table inet fluid_ng_maintenance"
attendu "plusieurs serveurs : configure refuse, rien n'a été changé" 1 \
  "ERROR: multi-server installation .*\\. Nothing has been changed$" -- "$I" configure /essai/ga4.conf
printf '%s\n' "Dernière connexion : mer. 25 nov. (essai)" "" "$FQDN" "*** bienvenue ***" > "$M/serveurs"
attendu "un serveur et des lignes de bruit : check ne refuse pas" 0 "checks: ok" -- "$I" check /essai/ga4.conf
vrai "… ni « plusieurs serveurs »" -- sans "un serveur et des lignes de bruit : check ne refuse pas" "multi-server"
vrai "… ni « illisibles »" -- sans "un serveur et des lignes de bruit : check ne refuse pas" "directory servers unreadable"
rm -f "$M/serveurs"; touch "$M/gas-illisible"
attendu "serveurs illisibles : check le dit, sans refus" 0 \
  "^directory servers unreadable \\(zmprov -l gas\\): single-server installation not checked$" -- \
  "$I" check /essai/ga4.conf
attendu "serveurs illisibles : prepare-upgrade refuse, avant toute fermeture" 1 \
  "^ERROR: the directory's servers are unreadable \\(zmprov -l gas\\): prepare-upgrade closes nothing .*Nothing has been changed$" -- \
  "$I" prepare-upgrade /essai/ga4.conf
vrai "… ni état de mise à jour ni fermeture, ici non plus" -- bash -c "[ -z \"\$(sed -n 's/^STATE=//p' $ST/etat 2>/dev/null)\" ] && ! nft list table inet fluid_ng_maintenance"
rm -f "$M/gas-illisible"
# FIREWALL has no default. Missing, without a terminal: refused, with a line for each of its three values, the file
# unchanged; the same with a terminal as input and a pipe as output, where the question would wait unseen (no answer
# is given: pty.py kills a command that waits, 124). At a terminal, check asks too: « oui » writes the line, and check
# goes on. Empty: refused, even at a terminal. configure's question comes after it lays the table again (« FIREWALL
# absent, au terminal »).
grep -v '^FIREWALL=' /essai/ga4.conf > /essai/fw-absent.conf; cp /essai/fw-absent.conf /essai/fw-absent.avant
FW_ABSENT="FIREWALL is missing from /essai/fw-absent\\.conf, with no default value: add one of these three lines, according to your firewall, then rerun:"
attendu "FIREWALL absent, sans terminal : configure refuse" 1 "^ERROR: $FW_ABSENT$" -- \
  bash -c "\"$I\" configure /essai/fw-absent.conf < /dev/null"
section "FIREWALL absent, sans terminal" > /tmp/zfa
vrai "… une ligne pour chacune des trois valeurs, le fichier inchangé" -- bash -c \
  "grep -q '^  FIREWALL=yes  ' /tmp/zfa && grep -q '^  FIREWALL=no  ' /tmp/zfa && grep -q '^  FIREWALL=external ' /tmp/zfa && cmp -s /essai/fw-absent.conf /essai/fw-absent.avant"
attendu "FIREWALL absent, entrée au terminal, sortie captée : status refuse" 1 "^ERROR: $FW_ABSENT$" -- \
  env PTY_INVITE="[yes/no] " python3 -I /essai/pty.py -- bash -c "set -o pipefail; \"$I\" status /essai/fw-absent.conf | cat"
section "FIREWALL absent, entrée au terminal" > /tmp/zfb
vrai "… sans question, les trois valeurs, le fichier inchangé" -- bash -c \
  "! grep -q '\\[yes/no\\]' /tmp/zfb && grep -q '^  FIREWALL=yes  ' /tmp/zfb && grep -q '^  FIREWALL=no  ' /tmp/zfb && grep -q '^  FIREWALL=external ' /tmp/zfb && cmp -s /essai/fw-absent.conf /essai/fw-absent.avant"
attendu "FIREWALL absent, au terminal : check demande aussi, « oui »" 0 "^FIREWALL=yes written at the end of /essai/fw-absent\\.conf$" -- \
  env PTY_INVITE="[yes/no] " python3 -I /essai/pty.py oui -- "$I" check /essai/fw-absent.conf
vrai "… une question, puis check jusqu'au bout ; le fichier : ses lignes d'avant, le commentaire, FIREWALL=oui" -- bash -c \
  "s=\$(sed -n '/^== FIREWALL absent, au terminal : check demande/,/^== /p' $OUT/sorties.log) && [ \$(grep -c '\\[yes/no\\]' <<<\"\$s\") = 1 ] && grep -q '^checks: ok' <<<\"\$s\" && cmp -s /essai/fw-absent.avant <(head -n \$(wc -l < /essai/fw-absent.avant) /essai/fw-absent.conf) && [ \"\$(tail -n 1 /essai/fw-absent.conf)\" = FIREWALL=yes ]"
sed 's/^FIREWALL=.*/FIREWALL=/' /essai/ga4.conf > /essai/fw-vide.conf
attendu "FIREWALL= vide : refusé, même au terminal" 1 \
  "^ERROR: FIREWALL is empty in /essai/fw-vide\\.conf: one of these three lines, according to your firewall:$" -- \
  env PTY_INVITE="[yes/no] " python3 -I /essai/pty.py -- "$I" configure /essai/fw-vide.conf
# Control: the detection sees a daemon that inherited a lock descriptor (5978ee1's « exec 9> verrou »).
bash -c 'exec 9> /tmp/verrou-temoin; flock -n 9; su zimbra -s /bin/bash -c "/opt/zimbra/bin/zmcontrol start"'
vrai "témoin : un démon lancé sous « exec 9> verrou » (5978ee1) garde le verrou" -- bash -c '! flock -n /tmp/verrou-temoin true'
vrai "zmcontrol -v factice : la forme réelle, avec des points" -- grep -qxF "Release $GA3 UBUNTU22_64 FOSS edition." <(/opt/zimbra/bin/zmcontrol -v)
# Before any configure, the permanent firewall is not there yet: status is at fault for that alone.
attendu "status avant configure : HTTPS 200, pare-feu absent" 1 "https://$FQDN/: 200$" -- "$I" status /essai/ga4.conf
vrai "status avant configure : HTTP 302" -- grep -qx "http://$FQDN/: 302" <(sed -n '/^== status avant configure/,/^== /p' "$OUT/sorties.log")
monde services muet
attendu "status : un zmcontrol status muet n'est pas « tous en marche »" 1 "without answer" -- "$I" status /essai/ga4.conf
monde services marche
verrou_dpkg
attendu "refus : dpkg tient son verrou" 1 "lock /var/lib/dpkg/lock-frontend held.*nothing has been changed" -- \
  "$I" prepare-upgrade /essai/ga4.conf
# The holder's command line as ps gives it: « python3 … » on amd64, « /usr/bin/python3 … » under Rosetta, whose
# binfmt_misc replaces argv[0] with the full path. Both are the same holder.
vrai "… et fuser nomme qui le tient" -- grep -Eq "held by $DPKG_PID (/usr/bin/)?python3 -I -c import fcntl, sys, time" <(section "refus : dpkg tient son verrou")
kill "$DPKG_PID"; wait "$DPKG_PID" 2> /dev/null
unite apt-daily-upgrade.service "static active 0"
attendu "refus : apt-daily-upgrade.service running (unattended-upgrades)" 1 "apt-daily-upgrade.service running.*nothing has been changed" -- \
  "$I" prepare-upgrade /essai/ga4.conf
rm -f "$U/apt-daily-upgrade.service"
vrai "refus d'apt : ni état, ni fermeture, minuteries d'apt intactes" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && ! grep -q 'systemctl mask\|systemctl stop apt-daily' $M/journal && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ]"
vrai "… et aucun drop-in de l'installeur" -- dropins 0
attendu "refus : même GA" 1 "same GA of the Zimbra archive, installed and offered: GA 3 \(zimbra-core 10\.1\.[0-9]+\.GA\.3\." -- "$I" prepare-upgrade /essai/meme.conf
attendu "refus : GA plus basse" 1 "the archive is not newer" -- "$I" prepare-upgrade /essai/bas.conf
attendu "refus : archive 24.04 sur 22.04" 1 "archive for UBUNTU24_64" -- "$I" prepare-upgrade /essai/noble.conf
attendu "refus : empreinte" 1 "checksum differs" -- "$I" prepare-upgrade /essai/empreinte.conf
attendu "refus : zcs-ng-2fa retiré par une base 10.1.22 (simulation apt)" 1 "would remove zcs-ng-2fa" -- \
  "$I" prepare-upgrade /essai/base22.conf
monde 2fa 1
attendu "refus : double authentification dans un état partiel" 1 "partial state" -- "$I" prepare-upgrade /essai/ga4.conf
monde 2fa 0
INFO=/opt/zimbra/db/data/mysql_upgrade_info
su zimbra -s /bin/bash -c "printf %s 10.1.14-MariaDB > $INFO"
attendu "refus : mysql_upgrade_info d'une autre version que le serveur" 1 "says '10.1.14-MariaDB': the last mysql_upgrade did not complete" -- \
  "$I" prepare-upgrade /essai/ga4.conf
rm -f "$INFO"

# MariaDB from one major version to another (docs/installeur.md, 'MariaDB from one major version to the next').
# zimbra-mariadb comes from our repository (pinned at 1001); the archive has none, as ours. The same major: nothing
# more. Tables in 10.1, the repository at 11.4: prepare-upgrade notes the jump and gives the order; upgrade wants the
# mark of the migration's first part, valid, before anything. Then which state file counts, by its name.
D=/opt/zimbra/db/data; NEUF=$D/mariadb_upgrade_info; MARQUE=/opt/zimbra/db/mariadb-11.marque; COPIE=/var/tmp/mdb-essai/copie-10.1
V10=10.1.25-1zimbra8.7b4+zcsng1; V11=11.4.13-1zimbra8.8b1+zcsng1; V11RE='11\.4\.13-1zimbra8\.8b1\+zcsng1'
# A state file as mysql_upgrade leaves it, long ago.
etat_mdb() { su zimbra -s /bin/bash -c "printf %s '$2' > $1"; touch -d '2026-01-01' "$1"; }
# The installed mysql_upgrade, as it reports itself; from 11, a warning on stderr first.
mysql_upgrade_en() {
  { echo '#!/bin/bash'
    [ "${1%%.*}" -lt 11 ] || echo "echo \"\$0: Deprecated program name. It will be removed in a future release, use '/opt/zimbra/common/bin/mariadb-upgrade' instead\" >&2"
    echo "echo \"mysql_upgrade  Ver 2.1 Distrib $1, for debian-linux-gnu (x86_64)\""; } | outil /opt/zimbra/common/bin/mysql_upgrade
}
# The mark, as the migration's first part writes it (a temporary file, then mv), these lines changed (sed).
marque() {
  mkdir -p "$COPIE"
  { echo MDB_FORMAT=1; echo MDB_TABLES=10.1.25-MariaDB; echo "MDB_DATADIR=$D"; echo "MDB_COPIE=$COPIE"
    echo "MDB_MANIFESTE=$(printf '0%.0s' $(seq 64))"; echo "MDB_ARRET_LENT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; } | sed -e "${1:-}" > "$MARQUE.n"
  mv "$MARQUE.n" "$MARQUE"
}
mdb_version() { dpkg-query -W -f='${Version}' zimbra-mariadb 2>/dev/null; }
depot "zimbra-mariadb|$V10||"
apt-get install -y -q zimbra-mariadb > "$OUT/mariadb.log" 2>&1 || echo "zimbra-mariadb factice : échec"
etat_mdb "$INFO" 10.1.25-MariaDB; touch -d '2026-01-01' "$D"
attendu "MariaDB égale (10.1 au dépôt) : prepare-upgrade passe" 0 "Take the machine's snapshot now, then" -- \
  "$I" prepare-upgrade /essai/ga4.conf
section "MariaDB égale" > /tmp/me
vrai "… même version majeure, listes d'apt relues, rien de noté, le fichier d'état laissé" -- bash -c \
  "grep -qxF 'MariaDB: tables at 10.1.25, zimbra-mariadb $V10: same major version' /tmp/me && grep -qxF \"apt lists: read again (apt-get update)\" /tmp/me && grep -qx 'MDB=' $ST/etat && grep -qxF 'MariaDB: 10.1.25-MariaDB, mysql_upgrade_info up to date' /tmp/me && [ ! -e $NEUF ]"
attendu "reopen après la MariaDB égale" 0 "reopened" -- "$I" reopen /essai/ga4.conf

depot "zimbra-mariadb|$V10||" "zimbra-mariadb|$V11||"
attendu "MariaDB 10.1 vers 11.4 : prepare-upgrade note le saut et donne l'ordre" 0 \
  "MariaDB changes major version \(10\.1\.25 -> $V11RE\): take the machine's snapshot now, then run the first part of the migration \(docs/installeur\.md, 'MariaDB from one major version to the next'\), without restarting, then:" -- \
  "$I" prepare-upgrade /essai/ga4.conf
section "MariaDB 10.1 vers 11.4" > /tmp/ms
vrai "… les tables et la cible nommées, le saut dans l'état, zimbra-mariadb pas encore monté" -- bash -c \
  "grep -qF 'MariaDB: the tables are at 10.1.25 (mysql_upgrade_info), and the upgrade brings zimbra-mariadb $V11: another major version.' /tmp/ms && grep -qxF 'MDB=10.1.25 -> $V11' $ST/etat && [ '$(mdb_version)' = '$V10' ]"
n_j=$(wc -l < "$M/journal")
refus_marque() { # refus_marque <label> <pattern>: upgrade refuses, before anything
  attendu "$1" 1 "$2.*without the valid marker of the first part of the migration .*; nothing is run, the state stays 'prepared'" -- \
    bash -c "set -o pipefail; \"$I\" upgrade /essai/ga4.conf | paste -sd' '"
}
refus_marque "upgrade sans marque : refus" "no migration marker \($MARQUE, owned by root, not a link\)"
vrai "… rien de lancé (ni install.sh, ni apt), l'état prepare, zimbra-mariadb toujours en 10.1" -- bash -c \
  "! tail -n +$((n_j + 1)) $M/journal | grep -q 'install.sh ' && [ '$(etat)' = prepared ] && [ '$(mdb_version)' = '$V10' ]"
marque 's/^MDB_FORMAT=1$/MDB_FORMAT=2/'
refus_marque "upgrade, marque d'un autre format : refus" "migration marker of a format unknown here \('MDB_FORMAT=2', expected MDB_FORMAT=1\)"
marque; chown zimbra "$MARQUE"
refus_marque "upgrade, marque à zimbra : refus" "no migration marker"
marque; mv "$MARQUE" /var/tmp/marque-ailleurs; ln -s /var/tmp/marque-ailleurs "$MARQUE"
refus_marque "upgrade, marque qui est un lien : refus" "no migration marker"
rm -f "$MARQUE" /var/tmp/marque-ailleurs
marque 's/^MDB_TABLES=.*/MDB_TABLES=10.1.14-MariaDB/'
refus_marque "upgrade, marque d'autres tables : refus" "the marker saw the tables at '10\.1\.14-MariaDB', $D/mysql_upgrade_info says '10\.1\.25-MariaDB'"
marque; sleep 1; touch "$D/ibdata1"
refus_marque "upgrade, données changées depuis la marque : refus" "the data directory has changed since the marker \($D"
rm -f "$D/ibdata1"; touch -d '2026-01-01' "$D"
marque "s|^MDB_COPIE=.*|MDB_COPIE=/var/tmp/nulle-part|"
refus_marque "upgrade, copie froide absente : refus" "the marker's cold copy is missing \('/var/tmp/nulle-part'\)"
marque; f=$(sed -n 's/^CLOSED_AT=//p' "$ST/etat"); touch -d "@$(( $(date -d "$f" +%s) - 60 ))" "$MARQUE"
refus_marque "upgrade, marque d'avant la fenêtre : refus" "the marker predates this window \(closed on $f\)"
marque; cp /bin/sleep /essai/mysqld; /essai/mysqld 120 & MDB_PID=$!; sleep 1
refus_marque "upgrade, une MariaDB en marche : refus" "MariaDB is running: the marker is valid only for a stopped database"
kill "$MDB_PID"; wait "$MDB_PID" 2> /dev/null
vrai "… après tous ces refus : l'état prepare, rien de lancé, zimbra-mariadb toujours en 10.1" -- bash -c \
  "[ '$(etat)' = prepared ] && ! tail -n +$((n_j + 1)) $M/journal | grep -q 'install.sh ' && [ '$(mdb_version)' = '$V10' ]"
# The zmsetup journal the failed install.sh leaves goes after the check: a later test counts the journals in /tmp.
ls /tmp/zmsetup.*.log > /tmp/zm-avant 2> /dev/null
marque; touch "$M/install-echoue"
attendu "upgrade, marque valide : passe, zimbra-mariadb monté, install.sh lancé (ici en échec voulu)" 1 "install.sh returned 1" -- \
  "$I" upgrade /essai/ga4.conf
section "upgrade, marque valide" > /tmp/mv
vrai "… la marque dite valide avant tout, la 11.4 montée avant install.sh, la borne de mariadb-upgrade dite" -- bash -c \
  "a=\$(grep -n 'MariaDB: migration marker valid (tables at 10.1.25-MariaDB, cold copy $COPIE)' /tmp/mv | cut -d: -f1); b=\$(grep -n 'repository packages: 1 zimbra-\* upgraded (zimbra-mariadb)' /tmp/mv | cut -d: -f1); c=\$(grep -n \"not counting mariadb-upgrade, which is never stopped and for which we wait 720 minutes at most\" /tmp/mv | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ -n \"\$c\" ] && [ \"\$a\" -lt \"\$b\" ] && [ \"\$b\" -lt \"\$c\" ] && [ '$(mdb_version)' = '$V11' ]"
# k7: the jump noted and the mark still there (after did not end « ok »), the state said « done »: reopen refuses,
# nothing changed. The state is written whole, not edited in place (it holds UTF-8).
{ grep -v '^STATE=' "$ST/etat"; echo STATE=done; } > /tmp/etat-k7; cat /tmp/etat-k7 > "$ST/etat"
attendu "reopen à « done », la marque encore là : refus" 1 \
  "state 'done': MariaDB changed major version \(10\.1\.25 -> $V11RE\) and the migration marker is still there \($MARQUE\): migration-11\.4\.sh after did not finish 'ok'" -- \
  "$I" reopen /essai/ga4.conf
vrai "… l'état gardé tel quel, la marque là" -- bash -c "cmp -s $ST/etat /tmp/etat-k7 && [ -f $MARQUE ]"
rm -f /tmp/etat-k7
rm -f "$M/install-echoue" "$MARQUE"; instantane
for j in /tmp/zmsetup.*.log; do [ -e "$j" ] && ! grep -qxF "$j" /tmp/zm-avant && rm -f "$j"; done
apt-get install -y -q --allow-downgrades "zimbra-mariadb=$V10" >> "$OUT/mariadb.log" 2>&1

# Which state file counts. After the migration: MariaDB 11.4, mariadb_upgrade_info, the old name gone.
apt-get install -y -q "zimbra-mariadb=$V11" >> "$OUT/mariadb.log" 2>&1
mysql_upgrade_en 11.4.13-MariaDB; rm -f "$INFO"; etat_mdb "$NEUF" 11.4.13-MariaDB
attendu "après la migration (11.4, mariadb_upgrade_info) : prepare-upgrade passe, sans saut" 0 "Take the machine's snapshot now, then" -- \
  "$I" prepare-upgrade /essai/ga4.conf
section "après la migration" > /tmp/ma
vrai "… même version majeure, mariadb_upgrade_info à jour et pas réécrit, l'ancien nom pas recréé" -- bash -c \
  "grep -qxF 'MariaDB: tables at 11.4.13, zimbra-mariadb $V11: same major version' /tmp/ma && grep -qxF 'MariaDB: 11.4.13-MariaDB, mariadb_upgrade_info up to date' /tmp/ma && grep -qx 'MDB=' $ST/etat && [ \"\$(cat $NEUF)\" = 11.4.13-MariaDB ] && [ \$(stat -c %Y $NEUF) = \$(date -d 2026-01-01 +%s) ] && [ ! -e $INFO ]"
attendu "reopen après la migration" 0 "reopened" -- "$I" reopen /essai/ga4.conf
etat_mdb "$INFO" 10.1.25-MariaDB
attendu "les deux noms (l'ancien à 10.1) : mariadb_upgrade_info l'emporte, prepare-upgrade passe" 0 "Take the machine's snapshot now, then" -- \
  "$I" prepare-upgrade /essai/ga4.conf
section "les deux noms" > /tmp/m2
vrai "… ni l'un ni l'autre réécrit" -- bash -c \
  "grep -qxF 'MariaDB: 11.4.13-MariaDB, mariadb_upgrade_info up to date' /tmp/m2 && [ \"\$(cat $INFO)\" = 10.1.25-MariaDB ] && [ \$(stat -c %Y $INFO) = \$(date -d 2026-01-01 +%s) ] && [ \$(stat -c %Y $NEUF) = \$(date -d 2026-01-01 +%s) ]"
attendu "reopen après les deux noms" 0 "reopened" -- "$I" reopen /essai/ga4.conf
rm -f "$NEUF"; etat_mdb "$INFO" 11.4.13-MariaDB
attendu "une 11.4 notée sous l'ancien nom seul (zm-build 0006) : prepare-upgrade passe" 0 "Take the machine's snapshot now, then" -- \
  "$I" prepare-upgrade /essai/ga4.conf
section "une 11.4 notée sous l'ancien nom seul" > /tmp/m3
vrai "… mariadb_upgrade_info écrit à la version du serveur, par zimbra ; l'ancien nom laissé" -- bash -c \
  "grep -qF 'MariaDB: 11.4.13-MariaDB, mariadb_upgrade_info missing, written' /tmp/m3 && [ \"\$(cat $NEUF)\" = 11.4.13-MariaDB ] && [ \$(stat -c %U $NEUF) = zimbra ] && [ \"\$(cat $INFO)\" = 11.4.13-MariaDB ]"
attendu "reopen après l'ancien nom seul" 0 "reopened" -- "$I" reopen /essai/ga4.conf
rm -f "$NEUF"; etat_mdb "$INFO" 10.1.25-MariaDB
attendu "serveur en 11.4, tables en 10.1 (paquet posé sans migration) : refus" 1 \
  "MariaDB: server at 11\.4\.13-MariaDB, but $D/mysql_upgrade_info says '10\.1\.25-MariaDB': the last mysql_upgrade did not complete" -- \
  "$I" prepare-upgrade /essai/ga4.conf
apt-get install -y -q --allow-downgrades "zimbra-mariadb=$V10" >> "$OUT/mariadb.log" 2>&1
printf '#!/bin/bash\necho "mysql_upgrade  Ver 1.4 Distrib 10.1.25-MariaDB, for debian-linux-gnu (x86_64)"\n' | outil /opt/zimbra/common/bin/mysql_upgrade
etat_mdb "$NEUF" 11.4.13-MariaDB
attendu "serveur en 10.1 sur des tables d'une 11.4 (mariadb_upgrade_info) : refus, ce fichier cité" 1 \
  "MariaDB: server at 10\.1\.25-MariaDB, but $D/mariadb_upgrade_info says '11\.4\.13-MariaDB'" -- \
  "$I" prepare-upgrade /essai/ga4.conf
vrai "… ces refus : ni état, ni fermeture" -- bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"

# apt-get update, which prepare-upgrade always runs before its simulations: a source that fails stops it, named.
rm -f "$NEUF" "$INFO"
echo "deb [trusted=yes] file:/essai/nulle-part ./" > /etc/apt/sources.list.d/essai-casse.list
attendu "apt-get update en échec : prepare-upgrade s'arrête, la ligne d'apt citée" 1 \
  "apt lists: apt-get update returns 100: (E|Err):.*nulle-part" -- "$I" prepare-upgrade /essai/ga4.conf
vrai "… ni état, ni fermeture, minuteries d'apt comme avant" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ]"
rm -f /etc/apt/sources.list.d/essai-casse.list
dpkg --purge zimbra-mariadb > /dev/null 2>&1
rm -rf "$DEPOT" /etc/apt/sources.list.d/essai-depot.list /etc/apt/preferences.d/essai-depot /var/tmp/mdb-essai /essai/mysqld

# What install.sh asks the repository for by name, before the archive's files: a component installed at 2.0, an old
# package it may conflict with, then our repository at 1001 with the component at a lower upstream version, then
# removing, then higher. Lower, the component is kept above the repository and held at 2.0 by the pin of the kept
# packages: install.sh's apt-get -y, which stopped on its descent, no longer takes it down.
paquet "$P/composants" zimbra-store-components 2.0; paquet "$P/composants" zimbra-vieux 1.0
dpkg -i "$P"/composants/*.deb > "$OUT/dpkg-composants.log" 2>&1
EXTRA="zimbra-extra|1.0+zcsng1||zimbra-core"
depot "zimbra-store-components|1.0+zcsng1||" "$EXTRA"
attendu "un composant au-dessus du dépôt, qu'install.sh nommerait : gardé, tenu par le pin, rien de descendu" 0 \
  "ALERT repository packages: zimbra-store-components installed at 2\.0, above our 1\.0\+zcsng1, kept \(higher upstream version\); held at its version by 00-fluid-ng-above" -- \
  "$I" prepare-upgrade /essai/composants.conf
section 'un composant au-dessus du dépôt' > /tmp/sc
vrai "… le pin posé avant la simulation des composants, qui ne descend rien ; tenu en 2.0, 1002" -- bash -c \
  "$(declare -f tenu); AP=$AP; a=\$(grep -n 'kept above our repository, held at their installed version ($AP): zimbra-store-components\$' /tmp/sc | cut -d: -f1); b=\$(grep -n 'apt simulation of the components: 1 package(s) requested from the repository, 0 installed or updated, no downgrade and no removal' /tmp/sc | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ] && tenu zimbra-store-components 2.0"
vrai "… témoin : sans le pin, la demande d'install.sh le descendait (le refus d'avant)" -- bash -c \
  "$(declare -f sans_pin); AP=$AP; sans_pin install zimbra-store-components | grep -q '^Inst zimbra-store-components \[2.0\] (1.0+zcsng1 '"
attendu "reopen : abandon, le composant gardé" 0 "reopened" -- "$I" reopen /essai/composants.conf
rm -f "$INFO"
depot "zimbra-store-components|3.0+zcsng1|zimbra-vieux|" "$EXTRA"
attendu "refus : un composant du dépôt qui retire un paquet installé" 1 "apt simulation of the components: would remove zimbra-vieux " -- \
  "$I" prepare-upgrade /essai/composants.conf
section 'refus : un composant du dépôt qui retire' > /tmp/sv
vrai "… avant toute fermeture : la simulation des composants vient d'abord ; le composant, que le dépôt passe, sort du pin, qui part" -- bash -c \
  "grep -q '^apt simulation of the components: would remove zimbra-vieux ' /tmp/sv && ! grep -q '^apt simulation: ' /tmp/sv && grep -qF 'repository packages: none kept above our repository any more, $AP removed' /tmp/sv && [ ! -e $AP ] && [ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"
attendu "refus : un composant que ni l'archive ni le dépôt n'ont" 1 \
  "apt simulation of the components failed: not found in the repository: zimbra-absent-components" -- \
  "$I" prepare-upgrade /essai/sans-composant.conf
vrai "refus des composants : ni état, ni fermeture, Zimbra en marche, minuteries d'apt comme avant" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ]"
depot "zimbra-store-components|3.0+zcsng1||" "$EXTRA"
attendu "prepare-upgrade : le composant monte, sans descente ni retrait" 0 \
  "apt simulation of the components: 1 package\(s\) requested from the repository, 1 installed or updated, no downgrade and no removal" -- \
  "$I" prepare-upgrade /essai/composants.conf
d=$(passage)
vrai "… la demande d'install.sh simulée seule : le composant, et pas zimbra-extra, qui dépend d'un paquet de l'archive" -- bash -c \
  "grep -q '^Inst zimbra-store-components \[2.0\] (3.0+zcsng1' $d/simulation-apt-composants && ! grep -q zimbra-extra $d/simulation-apt-composants"
vrai "… zimbra-extra vient avec les fichiers de l'archive, comme install.sh l'installe après eux" -- grep -q '^Inst zimbra-extra ' "$d/simulation-apt"
attendu "reopen : abandon après les composants" 0 "reopened" -- "$I" reopen /essai/composants.conf
rm -f "$INFO"
# A component above the repository at the same upstream version (the revision alone differs), that install.sh names:
# upgrade aligns it before install.sh, so its descent in the components' simulation is that alignment, accepted and
# named. Held by the administrator (hold), nothing aligns it: the same descent stays one, refused.
paquet "$P/composant-rev" zimbra-rev-components 1.0-1zimbra8.8b1
dpkg -i "$P"/composant-rev/*.deb > "$OUT/dpkg-composant-rev.log" 2>&1
depot "zimbra-rev-components|1.0-1zimbra8.7b1+zcsng1||" "$EXTRA"
apt-mark hold zimbra-rev-components > /dev/null
attendu "refus : un composant au-dessus du dépôt, tenu par l'administrateur (hold), qu'install.sh descendrait" 1 \
  "apt simulation of the components: would downgrade zimbra-rev-components \(1\.0-1zimbra8\.8b1 -> 1\.0-1zimbra8\.7b1\+zcsng1\); install.sh would stop on it" -- \
  "$I" prepare-upgrade /essai/composant-rev.conf
vrai "… ni état, ni fermeture" -- bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"
apt-mark unhold zimbra-rev-components > /dev/null
attendu "un composant au-dessus du dépôt, seule la révision diffère : sa descente est l'alignement d'upgrade, acceptée et nommée" 0 \
  "apt simulation of the components: 1 downgrade\(s\) that are the alignment upgrade does before install\.sh, accepted: zimbra-rev-components \(1\.0-1zimbra8\.8b1 -> 1\.0-1zimbra8\.7b1\+zcsng1\)" -- \
  "$I" prepare-upgrade /essai/composant-rev.conf
section 'un composant au-dessus du dépôt, seule' > /tmp/sr
vrai "… « aucune autre descente », l'alignement annoncé, et pas de pin pour lui" -- bash -c \
  "grep -qF 'apt simulation of the components: 1 package(s) requested from the repository, 1 installed or updated, no other downgrade and no removal' /tmp/sr && grep -q 'repository packages: 1 above the repository, upgrade will align them (only the revision changes): zimbra-rev-components ' /tmp/sr && [ ! -e $AP ]"
attendu "reopen : abandon après le composant à aligner" 0 "reopened" -- "$I" reopen /essai/composant-rev.conf
rm -f "$INFO"
dpkg --purge zimbra-rev-components > /dev/null 2>&1
rm -f "$INFO" /etc/apt/sources.list.d/essai-depot.list /etc/apt/preferences.d/essai-depot
dpkg --purge zimbra-vieux zimbra-store-components > /dev/null 2>&1
vrai "après les refus : ni état ni fermeture" -- bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"
vrai "après les refus : services en marche" -- grep -qx marche "$M/services"
vrai "base 10.1.22, refusée à la simulation : minuteries d'apt suspendues, puis remises aussitôt comme avant" -- bash -c \
  "grep -q 'apt timers: put back as before' <(sed -n '/^== refus : zcs-ng-2fa retiré/,/^== /p' $OUT/sorties.log) && grep -q 'systemctl stop apt-daily-upgrade.timer' $M/journal && ! grep -q 'systemctl mask' $M/journal"
vrai "… les drop-ins retirés" -- dropins 0
vrai "après les refus : minuteries d'apt comme avant (apt-daily active, apt-daily-upgrade désactivée)" -- test "$(unites)" = "$AVANT"
# A rebuilt GA keeps at their number the packages whose sources did not change, with other bytes. When our repository
# serves the installed bytes, the installed version takes their hash and size, the archive's file (another size)
# cannot merge with it, and apt lists « Inst p [v] (v local-deb) » under DOWNGRADED. install.sh puts the archive's files
# in with dpkg -i, which reinstalls a package at its version: named, not refused. A file of the archive below the
# installed version is refused before any simulation, by the check of the archive's packages below the installed ones.
# zimbra-spell depends on zimbra-core without a version, as zm-build's: it can stay
# at the GA.3 in an archive whose zimbra-core is the GA.4's.
G3RE='10\.1\.21\.GA\.3\.UBUNTU22\.64'
DEPOT_R=/essai/depot-reinstall
rm -rf "$DEPOT_R"; mkdir -p "$DEPOT_R"; chmod 755 /essai "$DEPOT_R"; cp "$P/ga3/zimbra-spell_${GA3}_amd64.deb" "$DEPOT_R/"
for f in "$DEPOT_R"/*.deb; do
  dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
  echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
done > "$DEPOT_R/Packages"
printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
  "$(sha256sum "$DEPOT_R/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT_R/Packages")" > "$DEPOT_R/Release"
echo "deb [trusted=yes] file:$DEPOT_R ./" > /etc/apt/sources.list.d/essai-depot-reinstall.list
printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot-reinstall
apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
  -o APT::List-Cleanup=0 > "$OUT/depot-reinstall-update.log" 2>&1
archive_spell() { # archive_spell <name> <zimbra-spell's version>: the GA.4's series, zimbra-spell rebuilt at that version
  local z=$A/src/zcs-$1 r
  serie "$z/packages" 10.1.21.GA.4.UBUNTU22.64+zcsng1 zimbra-nouveau
  rm -f "$z/packages"/zimbra-spell_*.deb
  r=$(mktemp -d); dpkg-deb -R "$P/ga3/zimbra-spell_${GA3}_amd64.deb" "$r"
  sed -i -e "s/^Version: .*/Version: $2/" -e 's/^Description: .*/Description: rebuilt from the same sources, other bytes/' "$r/DEBIAN/control"
  # A size that is surely not the installed file's: apt merges two objects of one version whose fields and sizes
  # agree, and xz pads to four bytes, so a Description of another length alone left them equal now and then. Bytes
  # that do not compress, in the Description, which apt does not compare.
  printf ' %s\n' "$(head -c 240 /dev/urandom | base64 -w 0)" >> "$r/DEBIAN/control"
  dpkg-deb --root-owner-group -Zxz --build "$r" "$z/packages/zimbra-spell_${2}_amd64.deb" > /dev/null; rm -rf "$r"
  echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
  tar -C "$A/src" -czf "$A/$1.tgz" "zcs-$1"; rm -rf "$z"; reponses "$1"
}
archive_spell spell-bas 10.1.21.GA.2.UBUNTU22.64
attendu "refus : un fichier de l'archive plus bas que l'installé, avant toute simulation" 1 \
  "archive packages lower than the installed ones: zimbra-spell \\($G3RE, archive 10\\.1\\.21\\.GA\\.2\\.UBUNTU22\\.64\\)" -- \
  "$I" prepare-upgrade /essai/spell-bas.conf
vrai "… ni état ni fermeture" -- bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"
archive_spell spell-meme "$GA3"
attendu "prepare-upgrade : un fichier de l'archive à la version installée, d'autres octets, le dépôt aux octets installés : réinstallé, nommé" 0 \
  "apt simulation: [0-9]+ package\\(s\\) installed or updated, including 1 reinstalled at the same version \\(different bytes, dpkg -i reinstalls them\\): zimbra-spell \\($G3RE\\); no removal" -- \
  "$I" prepare-upgrade /essai/spell-meme.conf
d=$(passage)
vrai "… témoin : apt l'a classé parmi les DOWNGRADED, en « Inst zimbra-spell [v] (v local-deb » " -- bash -c \
  "sed -n '/^The following packages will be DOWNGRADED/,/^[^ ]/p' $d/simulation-apt | grep -qw zimbra-spell && grep -qF 'Inst zimbra-spell [$GA3] ($GA3 local-deb' $d/simulation-apt"
# The regression, frozen: before the fix, apt_simulation refused on apt_downgrades, which names this very line a
# descent (the installer's own functions, on the captured simulation).
vrai "… régression figée : apt_downgrades, sur cette simulation, y lit « zimbra-spell (v -> v) », que l'installeur d'avant refusait" -- bash -c \
  "source <(sed -n '/^apt_inst() {/,/^}/p;/^apt_downgrades() {/,/^}/p' $I) && [ \"\$(apt_downgrades \"\$(cat $d/simulation-apt)\")\" = 'zimbra-spell ($GA3 -> $GA3)' ]"
attendu "reopen : abandon après la réinstallation" 0 "reopened" -- "$I" reopen /essai/spell-meme.conf
rm -f "$INFO" /etc/apt/sources.list.d/essai-depot-reinstall.list /etc/apt/preferences.d/essai-depot-reinstall "$A/spell-bas.tgz" "$A/spell-meme.tgz" \
  /essai/spell-bas.conf /essai/spell-meme.conf
vrai "après la réinstallation : ni état ni fermeture, services en marche" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services"

# What mailboxd would load from lib/ext without a package. Zextras laid by its own installer is refused before
# anything changes: a jar of lib/ext/zextras, then a com_zextras_* zimlet whose zip no package owns (another one,
# whose zip a package owns, is not named). With the first, the ALERT on another jar without a package, none on the
# link that zcs-ng-2fa-config lays in its directory, and the ALERT on a zimbra-extension-* that the archive does not
# take. The other jar and the link stay for prepare-upgrade below, which passes with its ALERT.
EXT=/opt/zimbra/lib/ext; TX=/essai/arbres-ext
mkdir -p "$TX/ext/opt/zimbra/lib/ext/zimbra-extension-essai" "$TX/zimlet/opt/zimbra/zimlets"
: > "$TX/ext/opt/zimbra/lib/ext/zimbra-extension-essai/essai.jar"
echo "zip factice" > "$TX/zimlet/opt/zimbra/zimlets/com_zextras_paquet.zip"
paquet "$P/ext" zimbra-extension-essai 1.0 "" "" "$TX/ext"
paquet "$P/ext" essai-zimlet-zextras 1.0 "" "" "$TX/zimlet"
dpkg -i "$P/ext/zimbra-extension-essai_1.0_amd64.deb" "$P/ext/essai-zimlet-zextras_1.0_amd64.deb" \
  > "$OUT/dpkg-ext.log" 2>&1
mkdir -p "$EXT/zextras" "$EXT/autre" "$EXT/zcs-ng-2fa"
: > "$EXT/zextras/zextras.jar"; : > "$EXT/autre/autre.jar"
ln -s /opt/zimbra/lib/zetatwofactorauth.jar "$EXT/zcs-ng-2fa/zetatwofactorauth.jar"
ZX_FIN="apt has nothing to remove. Remove it first, with Zimbra running, after a snapshot, with the tool that installed it (Zextras's uninstaller), then rerun prepare-upgrade; that tool has not been read here: nothing is promised for its data"
L_ZJ="extensions : un jar de Zextras sans paquet"
attendu "$L_ZJ, prepare-upgrade refuse" 1 "upgrade checks failed, nothing has been changed" -- \
  "$I" prepare-upgrade /essai/ga4.conf
vrai "… le refus, avec ce qu'il faut faire, sans rien promettre de ses données" -- dit "$L_ZJ" \
  "Zextras installed outside a package (lib/ext/zextras: 1 jar(s) that no package owns): $ZX_FIN"
vrai "… l'ALERT sur l'autre jar sans paquet, sans celui de zextras ni le lien de zcs-ng-2fa" -- dit "$L_ZJ" \
  "ALERT lib/ext: jar(s) that no package owns, in lib/ext/autre (1): mailboxd of v1 will load them"
vrai "… l'ALERT sur zimbra-extension-essai, son extension nommée" -- dit "$L_ZJ" \
  "ALERT zimbra-extension-essai stays installed: the upgrade does not change it, and v1's mailboxd will load its extension (lib/ext/zimbra-extension-essai)"
vrai "… ni état ni fermeture, ni son drop-in de nftables.service" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1 && [ ! -e $NFTD/fluid-ng-maintenance.conf ]"
rm -r "$EXT/zextras"
monde zimlets "$(printf 'com_zextras_essai\ncom_zextras_paquet\ncom_zimbra_email')"
L_ZZ="extensions : un zimlet de Zextras sans paquet"
attendu "$L_ZZ, prepare-upgrade refuse" 1 "upgrade checks failed, nothing has been changed" -- \
  "$I" prepare-upgrade /essai/ga4.conf
vrai "… le refus nomme ce zimlet seul, pas celui dont un paquet porte le zip" -- dit "$L_ZZ" \
  "Zextras installed outside a package (deployed zimlet(s) whose zip no package owns: com_zextras_essai): $ZX_FIN"
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
rm -f "$M/zimlets"; dpkg -P zimbra-extension-essai essai-zimlet-zextras >> "$OUT/dpkg-ext.log" 2>&1

# A zm-ssdb-ephemeral-store jar without a package in com_zimbra_ssdb_ephemeral_store (left by an older Zimbra, as on a
# test VM): zimbra-core replaces it at the upgrade, said as such, no ALERT. Another jar of that directory keeps it.
SSDB="$EXT/com_zimbra_ssdb_ephemeral_store"; mkdir -p "$SSDB"
: > "$SSDB/zm-ssdb-ephemeral-store-10.1.13.1753109065.jar"; : > "$SSDB/autre-ssdb.jar"
attendu "prepare-upgrade GA.3 vers GA.4" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
vrai "un module installé hors de MODULES : alerte, et ni zcs-ng-2fa ni un module de MODULES n'en ont" -- bash -c \
  "sed -n '/^== prepare-upgrade GA.3 vers GA.4/,/^== /p' $OUT/sorties.log > /tmp/prep && grep -q 'ALERT module zcs-ng-essai installed outside MODULES' /tmp/prep && [ \$(grep -c 'ALERT module' /tmp/prep) = 1 ]"
vrai "le jar sans paquet : une ALERT, pas un refus ; l'autre jar du répertoire de ssdb aussi" -- \
  dit "prepare-upgrade GA.3 vers GA.4" \
  "ALERT lib/ext: jar(s) that no package owns, in lib/ext/autre (1), lib/ext/com_zimbra_ssdb_ephemeral_store (1): mailboxd of v1 will load them"
vrai "… le jar zm-ssdb-ephemeral-store : dit remplacé par zimbra-core, sans ALERT" -- dit "prepare-upgrade GA.3 vers GA.4" \
  "lib/ext/com_zimbra_ssdb_ephemeral_store: 1 zm-ssdb-ephemeral-store-* jar(s) without a package, replaced by zimbra-core at the upgrade"
vrai "… et compté à part : une seule ALERT lib/ext" -- bash -c "[ \$(grep -c '^ALERT lib/ext' /tmp/prep) = 1 ]"
vrai "… rien du lien de zcs-ng-2fa, ni des extensions qu'un paquet porte" -- bash -c \
  "! grep -qF 'lib/ext/zcs-ng-2fa' /tmp/prep && ! grep -q '^ALERT zimbra-extension-' /tmp/prep"
rm -r "$EXT/autre" "$EXT/zcs-ng-2fa" "$SSDB"
d=$(passage)
vrai "état prepare, Zimbra arrêté" -- bash -c "[ '$(etat)' = prepared ] && grep -qx arret $M/services"
vrai "prepare : minuteries d'apt arrêtées, non masquées, ce qu'elles étaient noté dans etat" -- bash -c \
  "grep -qx 'APT_TIMERS=apt-daily.timer:enabled:active apt-daily-upgrade.timer:disabled:inactive' $ST/etat && grep -qx 'APT_TIMERS_HOW=drop-in' $ST/etat && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = 'enabled inactive 0|disabled inactive 0' ]"
vrai "… par les drop-ins de l'installeur, posés avant un daemon-reload, lui avant l'arrêt" -- bash -c \
  "dropins() { local d n=0; for d in $DROPINS; do grep -qxF \"ConditionPathExists=!\$d\" \"\$d\" && n=\$((n + 1)); done; [ \$n = 2 ]; }; dropins && s=\$(grep -n -x 'systemctl stop apt-daily-upgrade.timer' $M/journal | tail -n 1 | cut -d: -f1) && [ \"\$s\" -gt 2 ] && [ \"\$(sed -n \"\$((s - 2)),\$((s - 1))p\" $M/journal | paste -sd'|' -)\" = 'systemctl daemon-reload|systemctl stop apt-daily.timer' ]"
vrai "… un start de la minuterie ne la relance pas : sa condition échoue" -- bash -c \
  "systemctl start apt-daily.timer && [ \"\$(cat $U/apt-daily.timer)\" = 'enabled inactive 0' ]"
# zimbra.service skipped at boot until install.sh (zimbra_unit_suspend): its drop-in, what it was in etat, the line.
ZSAUTEE="zimbra.service: skipped at boot until install.sh (before: active); until then, 'systemctl start zimbra' starts nothing, zmcontrol start and /etc/init.d/zimbra start do"
vrai "prepare : zimbra.service sautée au démarrage par le drop-in de l'installeur, ce qu'elle était noté dans etat" -- bash -c \
  "grep -qxF 'ConditionPathExists=!$ZDROPIN' $ZDROPIN && grep -qx 'ZIMBRA_UNIT=active' $ST/etat"
vrai "… prepare-upgrade le dit, avant l'arrêt de Zimbra" -- avant "prepare-upgrade GA.3 vers GA.4" \
  "^zimbra\.service: skipped at boot until install\.sh \(before: active\); " "^stop: zmcontrol stop$"
vrai "… dans ces mots" -- dit "prepare-upgrade GA.3 vers GA.4" "$ZSAUTEE"
demarrage
vrai "… un démarrage de la machine dans la fenêtre : l'unité sautée, inactive, Zimbra toujours arrêté" -- bash -c \
  "[ \"\$(cat $U/zimbra.service)\" = 'enabled inactive 0' ] && grep -qx arret $M/services"
nft list table inet fluid_ng_maintenance > "$OUT/fermeture.nft" 2>&1
# nft shows adjacent ranges merged (7000-7999 and 8000-8999 as 7000-8999).
vrai "fermeture : 25 compris, personne d'autre que lo" -- bash -c "grep -q 'tcp dport { 25, 80, 110, 143,' $OUT/fermeture.nft && grep -q ' 7000-' $OUT/fermeture.nft && grep -q 'iif \"lo\" accept' $OUT/fermeture.nft && ! grep -q saddr $OUT/fermeture.nft"
vrai "sauvegardes : LDAP (0600), conf, apt d'avant, paquets" -- bash -c "[ -s $d/ldap/ldap.bak ] && [ -s $d/ldap/ldap-config.bak ] && [ \$(stat -c %a $d/ldap/ldap.bak) = 600 ] && tar -tzf $d/zimbra-conf.tgz | grep -q ssl/essai.crt && [ -s $d/systeme.tgz ] && grep -q '^zcs-ng-2fa 0.9.5-zcsng1' $d/paquets"
vrai "relevé d'avant lu (LDAP par stdin, db.version)" -- bash -c "grep -qx ldap.zimbraAccount=3 $d/releve-avant && grep -qx db.version=118 $d/releve-avant && ! grep -q 'mot de passe en argument' $M/journal"
vrai "simulation apt : la dépendance neuve de l'archive est prise" -- grep -q '^Inst zimbra-nouveau' "$d/simulation-apt"
vrai "simulation apt des composants : une archive sans dépendance hors d'elle ne demande rien au dépôt" -- grep -q \
  "apt simulation of the components: no package requested from the repository" <(section "prepare-upgrade GA.3 vers GA.4")
vrai "MariaDB : mysql_upgrade_info absent, écrit à la version du serveur, par zimbra, noté dans l'état" -- bash -c \
  "[ \"\$(cat $INFO)\" = 10.1.25-MariaDB ] && [ \$(stat -c %U $INFO) = zimbra ] && grep -qx MYSQL_UPGRADE_INFO=10.1.25-MariaDB $ST/etat && grep -q 'mysql_upgrade_info missing, written' $OUT/sorties.log"
attendu "prepare-upgrade une seconde fois : refus" 1 "in state 'prepared'" -- "$I" prepare-upgrade /essai/ga4.conf
# From prepare-upgrade to reopen, install and configure refuse before anything (upgrade runs configure itself).
n_j=$(wc -l < "$M/journal")
attendu "configure pendant la fenêtre (prepare) : refus" 1 "an upgrade is in state 'prepared' .*: upgrade or reopen .*Nothing has been changed" -- \
  "$I" configure /essai/ga4.conf
attendu "install pendant la fenêtre (prepare) : refus" 1 "in state 'prepared' .*Nothing has been changed" -- "$I" install /essai/ga4.conf
vrai "… rien n'a été lancé (ni zmprov, ni systemctl, ni apt), l'état reste prepare, la fermeture en place" -- bash -c \
  "[ \$(wc -l < $M/journal) = $n_j ] && [ '$(etat)' = prepared ] && nft list table inet fluid_ng_maintenance > /dev/null"
vrai "… la fermeture relancée par un start de nftables.service : son drop-in" -- grep -qxF \
  'ExecStartPost=-/usr/bin/systemctl --no-block try-restart fluid-ng-maintenance.service' "$NFTD/fluid-ng-maintenance.conf"
# In the window, Zimbra stopped on purpose: no web probe. The fake proxy stays up whatever Zimbra does; it answers 504
# here, all along, so that a probe would show, by its line and by its three minutes.
monde https-504 1000
t0=$SECONDS
attendu "status pendant la fermeture : en défaut" 1 "upgrade closure" -- "$I" status /essai/ga4.conf
t_f=$((SECONDS - t0))
monde https-504 0
vrai "… sans sonde web, ni HTTPS ni HTTP, et il le dit" -- sans_sonde "status pendant la fermeture"
vrai "… en moins d'une minute (une sonde attendrait 180 s)" -- test "$t_f" -lt 60
echo "      (status dans la fenêtre : $t_f s)"
# Zimbra started by hand in the window (zmcontrol start, as check and status say it can be): every service running,
# the probes as anywhere else.
monde services marche
attendu "status dans la fenêtre, Zimbra démarré à la main : les sondes web" 1 "^https://$FQDN/: 200$" -- \
  "$I" status /essai/ga4.conf
vrai "… HTTP aussi" -- dit "status dans la fenêtre, Zimbra démarré à la main" "http://$FQDN/: 302"
vrai "… et pas la ligne de la fenêtre" -- sans "status dans la fenêtre, Zimbra démarré à la main" "$FENETRE_SAUTEE"
monde services arret
vrai "… et il dit les minuteries d'apt suspendues" -- grep -q "apt timers: suspended (before: apt-daily.timer:enabled:active" <(section "status pendant la fermeture")
vrai "… et zimbra.service sautée au démarrage jusqu'à install.sh, sans ALERT" -- dit "status pendant la fermeture" \
  "zimbra.service: skipped at boot until install.sh ($ZDROPIN); until then, 'systemctl start zimbra' starts nothing, zmcontrol start and /etc/init.d/zimbra start do"
# The access in one phrase (maintenance_scope): said by prepare-upgrade, kept in etat for the role, said by status.
vrai "… et l'accès fermé à tous, dans les mots de prepare-upgrade, notés dans etat" -- bash -c \
  "grep -qx 'access: closed to everyone (port 25 included), except the loopback' <(sed -n '/^== prepare-upgrade GA.3 vers GA.4/,/^== /p' $OUT/sorties.log) && grep -qx 'ACCESS=closed to everyone (port 25 included), except the loopback' $ST/etat"
vrai "… status : « fermeture de mise à jour depuis … (état « prepared ») : fermé à tous »" -- grep -qE \
  "^access: upgrade closure since [0-9-]+ [0-9:]+ \(state 'prepared'\): closed to everyone \(port 25 included\), except the loopback$" <(section "status pendant la fermeture")
n_z=$(wc -l < "$M/journal")
attendu "reopen après prepare : abandon" 0 "reopened" -- "$I" reopen /essai/ga4.conf
vrai "abandon : Zimbra en marche, plus de fermeture ni d'état" -- bash -c "grep -qx marche $M/services && ! nft list table inet fluid_ng_maintenance && [ ! -e $ST/etat ] && [ -e $d/etat ]"
vrai "abandon : minuteries d'apt comme avant (apt-daily relancée, apt-daily-upgrade laissée arrêtée), relevé effacé" -- bash -c \
  "[ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ] && ! grep -q '^APT_TIMERS=' $d/etat && ! grep -q 'systemctl start apt-daily-upgrade.timer' $M/journal"
vrai "… APT_TIMERS_HOW effacé avec le relevé" -- bash -c "! grep -q '^APT_TIMERS_HOW=' $d/etat"
vrai "… les drop-ins retirés" -- dropins 0
# Lifted before zmcontrol start; the boot under the drop-in left the unit inactive: started again, Zimbra running.
vrai "abandon : zimbra.service rendue au démarrage avant zmcontrol start, puis remise active" -- bash -c \
  "[ ! -e $ZDROPIN ] && [ ! -d ${ZDROPIN%/*} ] && [ \"\$(cat $U/zimbra.service)\" = 'enabled active 0' ] && r=\$(tail -n +$((n_z + 1)) $M/journal | grep -n -m1 -x 'systemctl daemon-reload' | cut -d: -f1) && z=\$(tail -n +$((n_z + 1)) $M/journal | grep -n -m1 -x 'zmcontrol start' | cut -d: -f1) && [ -n \"\$r\" ] && [ -n \"\$z\" ] && [ \"\$r\" -lt \"\$z\" ]"
vrai "… et reopen le dit" -- avant "reopen après prepare : abandon" "^zimbra\.service: restored at boot$" \
  "^zimbra\.service: made active again, as before the upgrade$"

# The route of zcsplus given up (docs/migration-zcsplus.md, § 8): apt as it was before prepare-upgrade, from
# systeme.tgz, and Zimbra started whatever the result. A zcsplus server in small: zimbra-patch installed, carried by
# zcsplus's source (a repository in files), with its key, and a source of Zimbra's. With APT_REPOSITORY=non and a fake
# archive without zcsngConfigureApt, what that function writes (our source, its key, our pin at 1001) and removes
# (Zimbra's source) is done by hand after prepare-upgrade, at its paths.
ZP=/essai/depot-zcsplus
paquet "$ZP" zimbra-patch 10.1.21-1zcsplus1
paquet "$P/zcsplus" essai-sur-patch 1.0 "zimbra-patch"
f=$ZP/zimbra-patch_10.1.21-1zcsplus1_amd64.deb
{ dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"; echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo; } \
  > "$ZP/Packages"
printf 'Origin: zcsplus\nLabel: zcsplus\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
  "$(sha256sum "$ZP/Packages" | cut -d' ' -f1)" "$(stat -c %s "$ZP/Packages")" > "$ZP/Release"
chmod 755 /essai "$ZP"
echo "deb [trusted=yes] file:$ZP ./" > /etc/apt/sources.list.d/zcsplus.list
install -d -m 755 /etc/apt/keyrings; echo "clé de zcsplus, factice" > /etc/apt/keyrings/zcsplus-essai.asc
chmod 600 /etc/apt/keyrings/zcsplus-essai.asc
echo "# deb https://repo.zimbra.com/apt/1010 jammy zimbra" > /etc/apt/sources.list.d/zimbra.list
apt-get -q update > "$OUT/zcsplus-update.log" 2>&1
dpkg -i "$f" > "$OUT/dpkg-zcsplus.log" 2>&1
# apt's configuration as zcsplus_apt_back compares it: every file and link, its mode, its target, its content.
apt_empreinte() {
  find /etc/apt/sources.list /etc/apt/sources.list.d /etc/apt/preferences.d /etc/apt/keyrings /etc/apt/trusted.gpg.d \
    \( -type f -o -type l \) 2> /dev/null | LC_ALL=C sort | while IFS= read -r f; do
      echo "$f $(stat -c %a "$f") $(readlink "$f") $(sha256sum < "$f" | cut -d' ' -f1)"
    done
}
apt_empreinte > /tmp/apt-zcsplus-avant
vrai "zcsplus factice : zimbra-patch installé, porté par la source de zcsplus" -- bash -c \
  "dpkg-query -W -f='\${db:Status-Abbrev}' zimbra-patch | grep -q '^ii' && LC_ALL=C apt-cache policy zimbra-patch | grep -q 'file:$ZP'"
# prepare-upgrade failing before its window (the removal would take another package with it): apt back at once.
dpkg -i "$P/zcsplus/essai-sur-patch_1.0_amd64.deb" > /dev/null 2>&1
attendu "zcsplus : prepare-upgrade refusé avant la fenêtre" 1 "the removal would also take away essai-sur-patch" -- \
  "$I" prepare-upgrade /essai/ga4.conf
vrai "… apt remis comme avant prepare-upgrade, et il le dit" -- grep -qE \
  "^zcsplus: apt as before prepare-upgrade \(systeme\.tgz\); put back: .*sources\.list\.d/zcsplus\.list.*; zcsplus source: zcsplus\.list$" \
  <(section "zcsplus : prepare-upgrade refusé")
vrai "… à l'identique : sources, clés et pins, modes compris" -- diff /tmp/apt-zcsplus-avant <(apt_empreinte)
vrai "… ni état ni fermeture, minuteries d'apt comme avant, drop-ins retirés" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ] && for x in $DROPINS; do [ ! -e \"\$x\" ] || exit 1; done"
dpkg -r essai-sur-patch > /dev/null 2>&1
attendu "zcsplus : prepare-upgrade, route dédiée" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
dz=$(passage)
section "zcsplus : prepare-upgrade, route dédiée" > /tmp/zp
vrai "… route dédiée, et la fin dit que reopen remet apt comme avant" -- bash -c \
  "grep -q '^zcsplus: dedicated route' /tmp/zp && grep -q 'reopen, to abandon, puts apt back as it was\$' /tmp/zp"
vrai "… source et clé de zcsplus mises de côté ; systeme.tgz a toute la configuration apt d'avant" -- bash -c \
  "[ -e $dz/apt-zcsplus/zcsplus.list ] && [ -e $dz/apt-zcsplus/zcsplus-essai.asc ] && [ ! -e /etc/apt/sources.list.d/zcsplus.list ] && tar -tzf $dz/systeme.tgz > /tmp/zt && grep -qx etc/apt/sources.list /tmp/zt && grep -qx etc/apt/sources.list.d/zcsplus.list /tmp/zt && grep -qx etc/apt/sources.list.d/zimbra.list /tmp/zt && grep -qx etc/apt/keyrings/zcsplus-essai.asc /tmp/zt && grep -q '^etc/apt/preferences.d/' /tmp/zt && grep -q '^etc/apt/trusted.gpg.d/' /tmp/zt"
printf 'Types: deb\nURIs: https://depot.zcs-ng.invalid/apt\nSuites: jammy\nComponents: main\nSigned-By: /etc/apt/keyrings/zcs-ng-apt.asc\n' \
  > /etc/apt/sources.list.d/zcs-ng.sources
echo "clé de zcs-ng, factice" > /etc/apt/keyrings/zcs-ng-apt.asc
printf 'Package: *\nPin: origin depot.zcs-ng.invalid\nPin-Priority: 1001\n' > /etc/apt/preferences.d/zcs-ng
rm -f /etc/apt/sources.list.d/zimbra.list
# A file that nobody knows, and a Zimbra that does not start: the ALERT, and Zimbra started all the same.
echo "# inconnu" > /etc/apt/sources.list.d/autre-essai.list
touch "$M/demarrage-refuse"
n_j=$(wc -l < "$M/journal")
attendu "zcsplus : reopen, un fichier apt en plus, Zimbra qui ne démarre pas" 1 "services stopped" -- "$I" reopen /essai/ga4.conf
section "zcsplus : reopen, un fichier apt en plus" > /tmp/zr
vrai "… il dit l'abandon, puis l'ALERT : le fichier en plus, et quoi faire à la main" -- bash -c \
  "grep -qx 'abandoning the upgrade: apt put back as before prepare-upgrade, then starting Zimbra' /tmp/zr && grep -qF 'ALERT zcsplus: apt not put back quite as before prepare-upgrade: more than before: /etc/apt/sources.list.d/autre-essai.list; by hand: tar -C <empty directory> -xzf $dz/systeme.tgz etc/apt, ' /tmp/zr"
vrai "… zmcontrol start lancé malgré l'alerte ; l'état reste prepare, l'accès fermé" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'zmcontrol start' && [ '$(etat)' = prepared ] && nft list table inet fluid_ng_maintenance > /dev/null"
vrai "… le reste remis : sources de zcsplus et de Zimbra revenues, la nôtre, sa clé et notre pin retirés" -- bash -c \
  "[ -e /etc/apt/sources.list.d/zcsplus.list ] && [ -e /etc/apt/sources.list.d/zimbra.list ] && [ -e /etc/apt/keyrings/zcsplus-essai.asc ] && [ ! -e /etc/apt/sources.list.d/zcs-ng.sources ] && [ ! -e /etc/apt/keyrings/zcs-ng-apt.asc ] && [ ! -e /etc/apt/preferences.d/zcs-ng ]"
# reopen again, from what is there: our pin come back, zcsplus's source gone again; nothing else to do.
rm -f /etc/apt/sources.list.d/autre-essai.list "$M/demarrage-refuse"
printf 'Package: *\nPin: origin depot.zcs-ng.invalid\nPin-Priority: 1001\n' > /etc/apt/preferences.d/zcs-ng
mv /etc/apt/sources.list.d/zcsplus.list /tmp/zcsplus.list.de-cote
attendu "zcsplus : reopen rejoué" 0 "reopened" -- "$I" reopen /essai/ga4.conf
vrai "… une ligne : ce qui est remis, ce qui est retiré, la source de zcsplus" -- grep -qxF \
  "zcsplus: apt as before prepare-upgrade (systeme.tgz); put back: sources.list.d/zcsplus.list; removed: preferences.d/zcs-ng; zcsplus source: zcsplus.list" \
  <(section "zcsplus : reopen rejoué")
vrai "… apt à l'identique d'avant prepare-upgrade" -- diff /tmp/apt-zcsplus-avant <(apt_empreinte)
vrai "… zimbra-patch de nouveau porté par la source de zcsplus" -- bash -c "LC_ALL=C apt-cache policy zimbra-patch | grep -q 'file:$ZP'"
vrai "… Zimbra en marche, ni état ni fermeture, minuteries d'apt comme avant" -- bash -c \
  "grep -qx marche $M/services && [ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ]"
vrai "… les drop-ins retirés" -- dropins 0
# A descent of zcsplus (ZCSPLUS_DESCEND) that our repository carries too, at the archive's version: zcsplus built
# zimbra-common-mbox-conf-attrs above ours (docs/migration-zcsplus.md, P1), and the archive's file, the same bytes as our
# repository's, is one version for apt, with two sources: « Inst p [installed] (candidate zcs-ng:…, local-deb [amd64]) ».
# apt_inst reads local-deb among them, first or second, and prepare-upgrade accepts the descent by name.
CA=zimbra-common-mbox-conf-attrs; CA_X=10.1.21.1786017500-1; CA_Y=10.1.21.1787920322-1
CA_XRE='10\.1\.21\.1786017500-1'; CA_YRE='10\.1\.21\.1787920322-1'
# First the installer's function alone, on lines of that shape: one source, two with local-deb second or first, two
# without it, and a simulation where only another package's line has local-deb.
source <(sed -n '/^apt_inst() {/,/^}/p' "$I")
vrai "apt_inst : une source, local-deb" -- \
  test "$(apt_inst "Inst $CA [$CA_Y] ($CA_X local-deb [amd64])" "$CA")" = "$CA_Y $CA_X local-deb"
vrai "apt_inst : deux sources, local-deb en second" -- \
  test "$(apt_inst "Inst $CA [$CA_Y] ($CA_X zcs-ng:jammy, local-deb [amd64])" "$CA")" = "$CA_Y $CA_X local-deb"
vrai "apt_inst : deux sources, local-deb en premier" -- \
  test "$(apt_inst "Inst $CA [$CA_Y] ($CA_X local-deb, zcs-ng:jammy [amd64])" "$CA")" = "$CA_Y $CA_X local-deb"
vrai "apt_inst : deux sources sans local-deb, la première lue" -- \
  test "$(apt_inst "Inst $CA [$CA_Y] ($CA_X zcs-ng:jammy, Ubuntu:22.04/jammy [amd64])" "$CA")" = "$CA_Y $CA_X zcs-ng:jammy"
vrai "apt_inst : le local-deb de la ligne d'un autre paquet n'est pas lu" -- test "$(apt_inst "$(printf \
  'Inst zimbra-core [%s] (10.1.21.GA.4.UBUNTU22.64+zcsng1 local-deb [amd64])\nInst %s [%s] (%s zcs-ng:jammy [amd64])' \
  "$GA3" "$CA" "$CA_Y" "$CA_X")" "$CA")" = "$CA_Y $CA_X zcs-ng:jammy"
# Then the state itself: zcsplus's build installed; a GA.4 archive with the file at our version, and our repository
# (a repository in files, pinned at 1001 as ours) with that very file.
paquet "$P/descente" "$CA" "$CA_Y"
dpkg -i "$P/descente/${CA}_${CA_Y}_amd64.deb" > "$OUT/dpkg-descente.log" 2>&1
DEPOT_D=/essai/depot-descente
rm -rf "$DEPOT_D"; mkdir -p "$DEPOT_D"; chmod 755 /essai "$DEPOT_D"
z=$A/src/zcs-descente
serie "$z/packages" 10.1.21.GA.4.UBUNTU22.64+zcsng1 zimbra-nouveau
paquet "$z/packages" "$CA" "$CA_X"
cp "$z/packages/${CA}_${CA_X}_amd64.deb" "$DEPOT_D/"
echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
tar -C "$A/src" -czf "$A/descente.tgz" zcs-descente; rm -rf "$z"; reponses descente
f=$DEPOT_D/${CA}_${CA_X}_amd64.deb
{ dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"; echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo; } \
  > "$DEPOT_D/Packages"
printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
  "$(sha256sum "$DEPOT_D/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT_D/Packages")" > "$DEPOT_D/Release"
echo "deb [trusted=yes] file:$DEPOT_D ./" > /etc/apt/sources.list.d/essai-depot-descente.list
printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot-descente
apt-get -q update > "$OUT/depot-descente-update.log" 2>&1
vrai "zcsplus factice : $CA installé en $CA_Y, au-dessus de notre $CA_X, que le dépôt porte en 1001" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${Version}' $CA)\" = $CA_Y ] && LC_ALL=C apt-cache policy $CA | grep -qxF '     $CA_X 1001'"
attendu "zcsplus : prepare-upgrade, une descente de zcsplus que notre dépôt porte aussi à la version de l'archive : acceptée nommément" 0 \
  "^apt simulation: zcsplus downgrade\(s\) accepted by name, which upgrade does before install\.sh: $CA \($CA_YRE -> $CA_XRE\)$" -- \
  "$I" prepare-upgrade /essai/descente.conf
dzd=$(passage)
section "zcsplus : prepare-upgrade, une descente" > /tmp/zd
vrai "… témoin : apt la classe parmi les DOWNGRADED, en « Inst $CA [$CA_Y] ($CA_X … » avec deux sources, dont local-deb" -- bash -c \
  "sed -n '/^The following packages will be DOWNGRADED/,/^[^ ]/p' $dzd/simulation-apt | grep -qw $CA && l=\$(grep -F 'Inst $CA [$CA_Y] ($CA_X ' $dzd/simulation-apt) && [[ \$l == *local-deb* && \$l == *', '* ]]"
vrai "… la descente dite par les vérifications, et prepare-upgrade jusqu'à l'instantané, l'état prepare" -- bash -c \
  "grep -qF 'zcsplus: $CA goes down ($CA_Y, archive $CA_X), accepted by name' /tmp/zd && grep -q \"Take the machine's snapshot now\" /tmp/zd && grep -qx 'STATE=prepared' $ST/etat"
attendu "zcsplus : reopen après la descente acceptée : abandon" 0 "reopened" -- "$I" reopen /essai/descente.conf
vrai "… $CA toujours en $CA_Y" -- test "$(dpkg-query -W -f='${Version}' "$CA")" = "$CA_Y"
dpkg -P "$CA" > /dev/null 2>&1
rm -rf "$DEPOT_D" "$P/descente" "$A/descente.tgz" /essai/descente.conf /etc/apt/sources.list.d/essai-depot-descente.list \
  /etc/apt/preferences.d/essai-depot-descente
dpkg -P zimbra-patch > /dev/null 2>&1
rm -rf "$ZP" "$P/zcsplus" /tmp/zcsplus.list.de-cote /etc/apt/sources.list.d/zcsplus.list /etc/apt/sources.list.d/zimbra.list \
  /etc/apt/keyrings/zcsplus-essai.asc
apt-get -q update >> "$OUT/zcsplus-update.log" 2>&1

# What the administrator changes during the window stays his (GA 107: reopen started again a timer disabled meanwhile,
# and unmasked one masked meanwhile, its mask taken for ours). Both timers running at prepare-upgrade; then apt-daily
# disabled and apt-daily-upgrade masked. reopen reads them again, starts neither, and says so.
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "enabled active 0"
attendu "prepare-upgrade, pour une fenêtre où l'administrateur change les minuteries" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/ga4.conf
unite apt-daily.timer "disabled inactive 0"; unite apt-daily-upgrade.timer "enabled inactive 1"
attendu "reopen : les minuteries changées pendant la fenêtre laissées arrêtées, et il le dit" 0 \
  "^apt timers: put back as before \(apt-daily\.timer:enabled:active apt-daily-upgrade\.timer:enabled:active\), except what the administrator changed during the window, left stopped: apt-daily\.timer \(disabled during the window, before: enabled\), apt-daily-upgrade\.timer \(masked during the window\)\$" -- \
  "$I" reopen /essai/ga4.conf
vrai "… ni relancées, ni réactivées, ni démasquées" -- test "$(unites)" = "disabled inactive 0|enabled inactive 1"
vrai "… les drop-ins retirés" -- dropins 0
# A record written by an installer of before the drop-in (GA 107 and older): no APT_TIMERS_HOW, the timers masked.
# reopen unmasks those that were not masked at the record, as that installer would have.
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"
attendu "prepare-upgrade, pour un relevé d'un installeur qui masquait" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
grep -v '^APT_TIMERS_HOW=' "$ST/etat" > /tmp/etat.sans-how; cat /tmp/etat.sans-how > "$ST/etat"
# shellcheck disable=SC2086
rm -f $DROPINS
unite apt-daily.timer "enabled inactive 1"; unite apt-daily-upgrade.timer "disabled inactive 1"
attendu "reopen d'un relevé sans APT_TIMERS_HOW : démasquées, apt-daily relancée" 0 \
  "^apt timers: put back as before \(apt-daily\.timer:enabled:active apt-daily-upgrade\.timer:disabled:inactive\)\$" -- \
  "$I" reopen /essai/ga4.conf
vrai "… comme avant le relevé" -- test "$(unites)" = "$AVANT"
# The mixed case, 107 -> 108: the GA 107's prepare-upgrade masked the timers and wrote no APT_TIMERS_HOW; the GA 108's
# upgrade then suspended them again on that record (« depuis le passage précédent »), its drop-ins over the masks.
# reopen removes the drop-ins and reloads, then unmasks, then starts apt-daily: with a drop-in still there, the start
# would be skipped (its condition fails) and apt-daily would stay stopped.
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "disabled inactive 0"
attendu "prepare-upgrade, pour le cas mixte (relevé de la 107, drop-ins de la 108)" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
grep -v '^APT_TIMERS_HOW=' "$ST/etat" > /tmp/etat.sans-how; cat /tmp/etat.sans-how > "$ST/etat"
unite apt-daily.timer "enabled inactive 1"; unite apt-daily-upgrade.timer "disabled inactive 1"
vrai "… avant reopen : relevé sans APT_TIMERS_HOW, minuteries masquées, les deux drop-ins en place" -- bash -c \
  "! grep -q '^APT_TIMERS_HOW=' $ST/etat && grep -q '^APT_TIMERS=' $ST/etat && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = 'enabled inactive 1|disabled inactive 1' ] && for d in $DROPINS; do [ -e \"\$d\" ] || exit 1; done"
n_j=$(wc -l < "$M/journal")
attendu "reopen du cas mixte : drop-ins retirés, démasquées, apt-daily relancée" 0 \
  "^apt timers: put back as before \(apt-daily\.timer:enabled:active apt-daily-upgrade\.timer:disabled:inactive\)\$" -- \
  "$I" reopen /essai/ga4.conf
vrai "… comme avant le relevé, les drop-ins retirés" -- bash -c "[ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$AVANT' ] && for d in $DROPINS; do [ ! -e \"\$d\" ] || exit 1; done"
vrai "… dans l'ordre : daemon-reload, puis unmask et start d'apt-daily, puis unmask d'apt-daily-upgrade" -- bash -c \
  "[ \"\$(tail -n +$((n_j + 1)) $M/journal | grep -E '^systemctl (daemon-reload|unmask|start|restart)( |\$)' | tail -n 4 | paste -sd'|' -)\" = 'systemctl daemon-reload|systemctl unmask apt-daily.timer|systemctl start apt-daily.timer|systemctl unmask apt-daily-upgrade.timer' ]"

attendu "prepare-upgrade de nouveau" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
mv "$ST/etat" /essai/etat.de-cote
attendu "configure, fermeture sans état connu : refus" 1 "access is closed for an upgrade with no known state.*Nothing has been changed" -- \
  "$I" configure /essai/ga4.conf
mv /essai/etat.de-cote "$ST/etat"
vrai "… et mysql_upgrade_info, déjà là, n'est pas réécrit" -- grep -q 'MariaDB: 10.1.25-MariaDB, mysql_upgrade_info up to date' \
  <(sed -n '/^== prepare-upgrade de nouveau/,/^== /p' "$OUT/sorties.log")
# A Zimbra truly restarted since prepare: a java under zimbra that stays up. The refusal does not depend on the
# window's length (a running daemon set never clears), so the test cuts it short; production keeps the 60 s window.
cp /bin/sleep /essai/java; chmod 755 /essai/java; su zimbra -s /bin/bash -c '/essai/java 120 &'; sleep 1
attendu "upgrade refuse un Zimbra relancé depuis prepare" 1 "is running again" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$I" upgrade /essai/ga4.conf
vrai "… et l'état reste prepare" -- bash -c "[ '$(etat)' = prepared ]"
pkill -x -u zimbra java; sleep 1
# A passing job of zimbra's crontab (zmstatuslog runs zmcontrol status, a few seconds of java) must not be taken for
# a restart: a java that lives a short while then goes, with upgrade started while it is still there. The guard waits
# it out and lets upgrade reach the next check (the archive's checksum, failed here on purpose by a corrupted
# archive), instead of refusing. The single-glance code said « tourne de nouveau » on this run.
cp "$A/ga4.tgz" /essai/ga4.tgz.intact; echo corruption >> "$A/ga4.tgz"
cp /bin/sleep /essai/java; chmod 755 /essai/java; su zimbra -s /bin/bash -c '/essai/java 4 &'
attendu "upgrade tolère un java passager de la crontab et atteint le contrôle d'empreinte" 1 "checksum differs from ARCHIVE_SHA256" -- \
  env PREPARE_DOWN_TRIES=30 PREPARE_DOWN_NAP=1 "$I" upgrade /essai/ga4.conf
vrai "… le java passager n'a pas été pris pour un redémarrage" -- \
  sans "upgrade tolère un java passager de la crontab et atteint le contrôle d'empreinte" "is running again"
vrai "… et l'état reste prepare" -- bash -c "[ '$(etat)' = prepared ]"
pkill -x -u zimbra java 2> /dev/null; sleep 1; mv /essai/ga4.tgz.intact "$A/ga4.tgz"
touch "$M/install-echoue"
attendu "upgrade : install.sh en échec" 1 "install.sh returned 1" -- "$I" upgrade /essai/ga4.conf
vrai "échec d'install.sh : état failed-install, zmcontrol stop, accès fermé" -- \
  bash -c "[ '$(etat)' = failed-install ] && tail -n 3 $M/journal | grep -q 'zmcontrol stop' && nft list table inet fluid_ng_maintenance | grep -q 'dport { 25'"
vrai "échec d'install.sh : le message renvoie à l'instantané, sans reprise par upgrade" -- grep -q \
  "install.sh failed: go back to the snapshot taken after prepare-upgrade (upgrade does not rerun install.sh)" <(section "upgrade : install.sh en échec")
vrai "échec d'install.sh : le journal de zmsetup remis en 0600" -- bash -c \
  "[ \"\$(stat -c %a /tmp/zmsetup.*.log)\" = 600 ] && grep -q 'zmsetup logs: 1 set back to 0600' $OUT/sorties.log"
vrai "échec d'install.sh : minuteries d'apt toujours suspendues, et la ligne le dit" -- bash -c \
  "grep -qF \"apt timers: still suspended, reopen will put them back once the upgrade is done or abandoned (by hand: $A_LA_MAIN && systemctl start apt-daily.timer)\" <(sed -n '/^== upgrade : install.sh en échec/,/^== /p' $OUT/sorties.log) && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = 'enabled inactive 0|disabled inactive 0' ]"
vrai "… les drop-ins toujours là" -- dropins 2
attendu "reopen refuse après failed-install" 1 "install.sh failed\. Go back to the snapshot taken after prepare-upgrade" -- "$I" reopen /essai/ga4.conf
attendu "upgrade ne relance pas install.sh après failed-install" 1 "state 'failed-install': install.sh failed, and upgrade does not rerun it. Go back to the snapshot" -- \
  "$I" upgrade /essai/ga4.conf
attendu "configure après failed-install : refus" 1 "an upgrade is in state 'failed-install' .*: upgrade or reopen" -- "$I" configure /essai/ga4.conf

# A step before install.sh failing (FAILED_STEP): the archive's extraction, the cheapest, refused by a stand-in of tar,
# first in PATH, while /essai/monde/tar-refus exists. The same state, failed-install, with the step; Zimbra stopped by
# prudence; the message names the step and says install.sh has not run; upgrade, then reopen, refuse and say it again.
instantane
attendu "prepare-upgrade, avant une étape d'avant install.sh en échec" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
outil /usr/local/sbin/tar <<'SH'
#!/bin/bash
[ ! -e /essai/monde/tar-refus ] || { echo "tar: essai, extraction refusée" >&2; exit 2; }
exec /usr/bin/tar "$@"
SH
touch "$M/tar-refus"; n_i=$(nb 'install.sh '); n_j=$(wc -l < "$M/journal")
attendu "upgrade : l'extraction de l'archive échoue, avant install.sh" 1 "^ERROR: cannot extract the archive$" -- \
  "$I" upgrade /essai/ga4.conf
rm -f "$M/tar-refus" /usr/local/sbin/tar
vrai "… état failed-install, l'étape dans FAILED_STEP" -- bash -c \
  "[ '$(etat)' = failed-install ] && grep -qx \"FAILED_STEP=extracting the archive\" $ST/etat"
vrai "… le message nomme l'étape et dit qu'install.sh n'a pas tourné" -- dit "upgrade : l'extraction de l'archive échoue" \
  "access still closed. The upgrade failed before install.sh, which did not run, at step: extracting the archive. State 'failed-install': go back to the snapshot taken after prepare-upgrade (upgrade does not resume from this state)"
vrai "… Zimbra arrêté par prudence (zmcontrol stop), install.sh jamais lancé, l'accès fermé" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'zmcontrol stop' && [ \$(grep -c 'install.sh ' $M/journal) = $n_i ] && nft list table inet fluid_ng_maintenance | grep -q 'dport { 25'"
vrai "… et le dit" -- dit "upgrade : l'extraction de l'archive échoue" \
  "stopping Zimbra, as a precaution: the upgrade failed before install.sh"
attendu "upgrade après l'échec de l'extraction : refus, l'étape redite" 1 \
  "^ERROR: state 'failed-install': the upgrade failed before install.sh, which did not run, at step: extracting the archive; upgrade does not resume from this state\. Go back to the snapshot taken after prepare-upgrade$" -- \
  "$I" upgrade /essai/ga4.conf
attendu "reopen après l'échec de l'extraction : refus, l'étape redite" 1 \
  "^ERROR: state 'failed-install': the upgrade failed before install.sh, which did not run, at step: extracting the archive\. Go back to the snapshot taken after prepare-upgrade$" -- \
  "$I" reopen /essai/ga4.conf
vrai "… ni l'un ni l'autre n'a lancé install.sh, l'état gardé" -- bash -c \
  "[ \$(grep -c 'install.sh ' $M/journal) = $n_i ] && [ '$(etat)' = failed-install ]"
# failed-install at a step before install.sh: Zimbra stopped since prepare-upgrade, the window still.
attendu "status après l'échec de l'extraction : en défaut" 1 "upgrade closure" -- "$I" status /essai/ga4.conf
vrai "… sans sonde web, et il le dit" -- sans_sonde "status après l'échec de l'extraction"

# The answers file of zmsetup that cannot be written: a directory in its place (root writes through a mode 0500). The
# same state and the same way back, with the step; nothing of the system changed: no package, no install.sh.
instantane
attendu "prepare-upgrade, avant un fichier de réponses de zmsetup impossible à écrire" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/ga4.conf
mkdir "$(passage)/zmconfig-maj"; n_i=$(nb 'install.sh '); n_j=$(wc -l < "$M/journal")
attendu "upgrade : le fichier de réponses de zmsetup ne s'écrit pas, avant install.sh" 1 \
  "^ERROR: zmsetup answers file: cannot write \(.*/zmconfig-maj: .+\)$" -- "$I" upgrade /essai/ga4.conf
rmdir "$(passage)/zmconfig-maj"
vrai "… état failed-install, l'étape dans FAILED_STEP" -- bash -c \
  "[ '$(etat)' = failed-install ] && grep -qx 'FAILED_STEP=zmsetup answers file' $ST/etat"
vrai "… le message nomme l'étape et dit qu'install.sh n'a pas tourné" -- \
  dit "upgrade : le fichier de réponses de zmsetup ne s'écrit pas" \
  "access still closed. The upgrade failed before install.sh, which did not run, at step: zmsetup answers file. State 'failed-install': go back to the snapshot taken after prepare-upgrade (upgrade does not resume from this state)"
vrai "… Zimbra arrêté par prudence, ni paquet ni install.sh, l'accès fermé" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'zmcontrol stop' && ! tail -n +$((n_j + 1)) $M/journal | grep -q '^postinst \|^prerm \|^install.sh ' && [ \$(grep -c 'install.sh ' $M/journal) = $n_i ] && nft list table inet fluid_ng_maintenance | grep -q 'dport { 25'"
attendu "upgrade après le fichier de réponses en échec : refus, l'étape redite" 1 \
  "^ERROR: state 'failed-install': the upgrade failed before install.sh, which did not run, at step: zmsetup answers file; upgrade does not resume from this state\. Go back to the snapshot taken after prepare-upgrade$" -- \
  "$I" upgrade /essai/ga4.conf

# Guard: safe state before install.sh. The guard written for this GA, embedded with its code lines byte for byte and
# its comments saying what it checks, runs right before install.sh, in the upgrade only. Refused: the same state, failed-install, at its step; install.sh not run, the old
# .saveconfig untouched, zimbra.service still skipped at boot. Passed: the old .saveconfig set aside, given to root.
GARDE="guard: safe state before install.sh"
# The embedded text, and its code lines (every line but those whose first non-blank character is « # »): the latter
# are those of the guard as written in English, 124 lines (the French one was 8c8b7015).
GARDE_SHA256=8dca8f7ceac5996b264fd02930a8b81f3a5ca4c28fe4aa31891412ddaaa6a96f
GARDE_CODE_SHA256=84aa5bf2a6d807e8a8b6e8b84a16cb3a92788c16dd9a8dd7da48e48b515bbf7e
garde_texte() { sed -n "/^    cat <<'FLUID_NG_GUARD_EOF'\$/,/^FLUID_NG_GUARD_EOF\$/p" "$I" | sed '1d;$d'; }
garde_somme() {
  [ "$(garde_texte | sha256sum | cut -d' ' -f1)" = "$GARDE_SHA256" ] \
    && [ "$(garde_texte | grep -v '^[[:space:]]*#' | sha256sum | cut -d' ' -f1)" = "$GARDE_CODE_SHA256" ]
}
vrai "$GARDE : le texte embarqué (sha256 ${GARDE_SHA256:0:16}), ses lignes de code celles de la garde, octet pour octet (${GARDE_CODE_SHA256:0:16})" -- garde_somme
# An old .saveconfig as install.sh and zmfixperms leave it: zimbra's, 750, with a file in it.
SC=/opt/zimbra/.saveconfig
saveconfig_zimbra() {
  rm -rf "$SC" "$SC".garde-*; mkdir "$SC"; echo ancien > "$SC/zmconfig.log"
  chown -R zimbra:zimbra "$SC"; chmod 750 "$SC"; SC_AVANT="$(stat -c '%i %U:%G %a' "$SC")"
}
# Refused: the old .saveconfig as it was (same inode, owner, mode), nothing set aside, install.sh not run, the step
# recorded, zimbra.service still skipped at boot, access closed.
garde_refus_sans_effet() {
  [ "$(stat -c '%i %U:%G %a' "$SC")" = "$SC_AVANT" ] && [ -f "$SC/zmconfig.log" ] && ! compgen -G "$SC.garde-*" \
    && [ "$(grep -c 'install.sh ' "$M/journal")" = "$n_i" ] && [ "$(etat)" = failed-install ] \
    && grep -qxF "FAILED_STEP=$GARDE" "$ST/etat" && [ -e "$ZDROPIN" ] && t=$(table) && grep -q 'dport { 25' <<< "$t"
}

instantane
attendu "prepare-upgrade, avant la garde : un lien parmi les fichiers recopiés" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/ga4.conf
saveconfig_zimbra; ln -s /essai/monde/hostname /opt/zimbra/conf/nginx.crt
n_i=$(nb 'install.sh '); n_j=$(wc -l < "$M/journal")
attendu "upgrade : garde, nginx.crt en lien" 1 "^ERROR: $GARDE: refused \(code 1\); install\.sh is not run$" -- \
  "$I" upgrade /essai/ga4.conf
rm -f /opt/zimbra/conf/nginx.crt
vrai "… la garde dit le lien, puis le refus" -- avant "upgrade : garde, nginx.crt en lien" "^$GARDE$" \
  "^  REFUSED  conf/nginx\.crt is a link$" "^  guard: upgrade REFUSED, nothing has been changed$" "^ERROR: $GARDE: refused"
vrai "… rien de changé : .saveconfig tel quel, install.sh pas lancé, failed-install à l'étape de la garde, zimbra.service sautée, accès fermé" -- \
  garde_refus_sans_effet
vrai "… Zimbra arrêté par prudence, et le message nomme l'étape" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'zmcontrol stop' && grep -qF \"The upgrade failed before install.sh, which did not run, at step: $GARDE. \" <(sed -n '/^== upgrade : garde, nginx.crt en lien/,/^== /p' $OUT/sorties.log)"
attendu "upgrade après le refus de la garde : refus, l'étape redite" 1 \
  "^ERROR: state 'failed-install': the upgrade failed before install\.sh, which did not run, at step: $GARDE; upgrade does not resume from this state" -- \
  "$I" upgrade /essai/ga4.conf

instantane
attendu "prepare-upgrade, avant la garde : une apostrophe dans le localconfig" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/ga4.conf
saveconfig_zimbra; monde localconfig-ajout "essai_garde = va'leur-secrete-de-garde"
n_i=$(nb 'install.sh ')
attendu "upgrade : garde, apostrophe dans le localconfig" 1 "^ERROR: $GARDE: refused \(code 1\); install\.sh is not run$" -- \
  "$I" upgrade /essai/ga4.conf
rm -f "$M/localconfig-ajout"
vrai "… la garde compte l'apostrophe parmi 9 clés" -- dit "upgrade : garde, apostrophe dans le localconfig" \
  "  REFUSED  localconfig: 9 keys; names outside the form ^[a-z][A-Za-z0-9]*_[A-Za-z0-9_]*$ and ALLOW: 0; names of the refused list: 0; values with an apostrophe: 1; lines without '=' (value on several lines): 0"
vrai "… sans jamais dire la valeur, ni à l'écran ni au journal de l'installeur" -- bash -c \
  "! grep -qF 'secrete-de-garde' $OUT/sorties.log && ! grep -qF 'secrete-de-garde' /var/log/fluid-ng-installer.log"
vrai "… rien de changé : .saveconfig tel quel, install.sh pas lancé, failed-install à l'étape de la garde, zimbra.service sautée, accès fermé" -- \
  garde_refus_sans_effet

instantane
attendu "prepare-upgrade, avant la garde : une clé PATH dans le localconfig" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/ga4.conf
# A key PATH, its value the PATH in place: refused by its name, outside NAME_RE.
saveconfig_zimbra; monde localconfig-ajout "PATH = $PATH"
n_i=$(nb 'install.sh ')
attendu "upgrade : garde, clé PATH dans le localconfig" 1 "^ERROR: $GARDE: refused \(code 1\); install\.sh is not run$" -- \
  "$I" upgrade /essai/ga4.conf
rm -f "$M/localconfig-ajout"
vrai "… la garde refuse le localconfig, puis la montée" -- avant "upgrade : garde, clé PATH dans le localconfig" "^$GARDE$" \
  "^  REFUSED  localconfig: " "^  guard: upgrade REFUSED, nothing has been changed$" "^ERROR: $GARDE: refused"
vrai "… la garde compte PATH hors de la forme des noms, parmi 9 clés" -- dit "upgrade : garde, clé PATH dans le localconfig" \
  "  REFUSED  localconfig: 9 keys; names outside the form ^[a-z][A-Za-z0-9]*_[A-Za-z0-9_]*$ and ALLOW: 1; names of the refused list: 0; values with an apostrophe: 0; lines without '=' (value on several lines): 0"
vrai "… rien de changé : .saveconfig tel quel, install.sh pas lancé, failed-install à l'étape de la garde, zimbra.service sautée, accès fermé" -- \
  garde_refus_sans_effet

instantane
attendu "prepare-upgrade après retour à l'instantané" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga4.conf
# A boot in the window, then the drop-in removed by hand: upgrade, from « prepared », lays it again, then lifts it
# right before install.sh; the unit, left inactive by the boot, stays so until Zimbra is checked running at the end.
demarrage; rm -rf "${ZDROPIN%/*}"
monde apres-2fa 3
saveconfig_zimbra
n0=$(nb 'install.sh ')
attendu "upgrade : zcs-ng-2fa ne se charge plus, échec fermé" 1 "does not load" -- "$I" upgrade /essai/ga4.conf
vrai "… zimbra.service : drop-in reposé depuis « prepared », puis rendue au démarrage juste avant install.sh" -- \
  avant "upgrade : zcs-ng-2fa ne se charge plus" "^zimbra\.service: skipped at boot until install\.sh \(before: active\); " \
  "^zimbra\.service: restored at boot$" "^upgrade: install\.sh, non-interactive"
vrai "… $GARDE : passée après les étapes d'avant install.sh, juste avant lui" -- \
  avant "upgrade : zcs-ng-2fa ne se charge plus" "^zimbra\.service: skipped at boot until install\.sh " "^$GARDE$" \
  "^  OK     /opt/zimbra root:root, mode 755$" "^  OK     conf/nginx\.crt absent$" \
  "^  OK     localconfig: 8 keys; names outside the form \^\[a-z\]\[A-Za-z0-9\]\*_\[A-Za-z0-9_\]\*[$] and ALLOW: 0; names of the refused list: 0; values with an apostrophe: 0; " \
  "^  OK     \.saveconfig set aside without being read: \.saveconfig\.garde-[0-9]{8}T[0-9]{6}Z, root:root 700$" \
  "^  guard: install\.sh may run$" "^zimbra\.service: restored at boot$" "^upgrade: install\.sh, non-interactive"
vrai "… l'ancien .saveconfig mis de côté, à root en 700, son contenu gardé" -- bash -c \
  "d=\$(compgen -G '$SC.garde-*') && [ \$(wc -l <<< \"\$d\") = 1 ] && [ \"\$(stat -c '%U:%G %a' \"\$d\")\" = 'root:root 700' ] && [ -f \"\$d/zmconfig.log\" ]"
rm -rf "$SC".garde-*
vrai "… le relevé d'avant gardé, plus de drop-in, l'unité toujours inactive (un échec ne la remet pas)" -- bash -c \
  "[ \$(grep -c '^ZIMBRA_UNIT=' $ST/etat) = 1 ] && grep -qx 'ZIMBRA_UNIT=active' $ST/etat && [ ! -e $ZDROPIN ] && [ \"\$(cat $U/zimbra.service)\" = 'enabled inactive 0' ]"
vrai "échec de la double authentification : mailboxd arrêté, personne n'entre" -- \
  bash -c "[ '$(etat)' = failed-2fa ] && grep -q 'zmmailboxdctl stop' $M/journal && nft list table inet fluid_ng_maintenance | grep -q 'dport { 25' && ! nft list table inet fluid_ng_maintenance | grep -q saddr"
vrai "échec de la double authentification : le message dit de relancer upgrade, sans install.sh" -- grep -qF \
  "access still closed. After the fix, rerun /w/installeur/fluid-ng-installer upgrade /essai/ga4.conf: install.sh will not be replayed" \
  <(section "upgrade : zcs-ng-2fa ne se charge plus")
attendu "reopen refuse après failed-2fa" 1 "did not complete. After the fix, rerun /w/installeur/fluid-ng-installer upgrade /essai/ga4.conf: install.sh will not be replayed" -- \
  "$I" reopen /essai/ga4.conf
rm -f "$M/apres-2fa"; touch "$M/2fa-reparable"
attendu "upgrade reprend après correction, sans relancer install.sh" 0 "loaded at the second try" -- "$I" upgrade /essai/ga4.conf
# Resumed from failed-2fa, after install.sh: nothing laid again; Zimbra checked running, the unit active again.
vrai "… zimbra.service : rien reposé après install.sh, puis remise active, Zimbra en marche" -- bash -c \
  "! grep -q '^zimbra\.service: skipped at boot until' <(sed -n '/^== upgrade reprend après correction/,/^== /p' $OUT/sorties.log) && grep -qx \"zimbra.service: made active again, as before the upgrade\" <(sed -n '/^== upgrade reprend après correction/,/^== /p' $OUT/sorties.log) && [ ! -e $ZDROPIN ] && [ \"\$(cat $U/zimbra.service)\" = 'enabled active 0' ]"
vrai "après upgrade : des démons tournent ($(pgrep -c -x demon)), aucun ne tient le verrou" -- \
  bash -c "[ \$(pgrep -c -x demon) -gt 1 ] && flock -n $VERROU true"
vrai "install.sh lancé une seule fois" -- bash -c "[ \$(grep -c 'install.sh ' $M/journal) = $((n0 + 1)) ]"
vrai "réponses d'install.sh : mise à jour, paquets dans l'ordre, sans secret" -- bash -c \
  "grep -qx 'UPGRADE=\"yes\"' $M/reponses-vues && grep -qx 'INSTALL_PACKAGES=\"$SANS_CORRECTEUR\"' $M/reponses-vues && grep -qx 'HOSTNAME=\"$FQDN\"' $M/reponses-vues && ! grep -qi pass $M/reponses-vues"
vrai "paquets : GA.4, dépendance neuve, zcs-ng-2fa gardé" -- bash -c \
  "dpkg-query -W -f='\${Version}' zimbra-core | grep -q GA.4 && dpkg -s zimbra-nouveau && dpkg -s zcs-ng-2fa | grep -q 'install ok installed'"
vrai "fait : ADMIN_NETWORKS entre, les autres non" -- bash -c \
  "[ '$(etat)' = done ] && nft list table inet fluid_ng_maintenance | grep -q 'ip saddr 192.0.2.0/24 accept' && nft list table inet fluid_ng_maintenance | grep -q 'ip6 saddr 2001:db8::/32 accept' && nft list table inet fluid_ng_maintenance | grep -q 'dport { 25'"
vrai "configure rejoué : pare-feu permanent et réglages" -- bash -c \
  "nft list table inet fluid_ng > /dev/null && grep -q '^zimbraMailTrustedIP: $IPADDR' $M/attr.s.$FQDN && grep -qx 'zimbraVersionCheckInterval: 0' $M/attr.cf"
vrai "… l'unité du pare-feu, neuve, démarrée (restart) : son premier passage est un ExecStart, puis active" -- bash -c \
  "[ \"\$(grep -m 1 '^fluid-ng-pare-feu\.service ' $M/unites-journal)\" = 'fluid-ng-pare-feu.service ExecStart' ] && grep -qx 'systemctl restart fluid-ng-pare-feu.service' $M/journal && systemctl is-active --quiet fluid-ng-pare-feu.service"
vrai "fait : l'accès dit fermé, sauf depuis ADMIN_NETWORKS, par upgrade et son résumé, et noté dans etat" -- bash -c \
  "sed -n '/^== upgrade reprend après correction/,/^== /p' $OUT/sorties.log > /tmp/acces && grep -qx 'access: closed (port 25 included), except from ADMIN_NETWORKS (192.0.2.0/24, 2001:db8::/32)' /tmp/acces && grep -qx '  - access: closed (port 25 included), except from ADMIN_NETWORKS (192.0.2.0/24, 2001:db8::/32)' /tmp/acces && grep -qx 'ACCESS=closed (port 25 included), except from ADMIN_NETWORKS (192.0.2.0/24, 2001:db8::/32)' $ST/etat"
attendu "status une fois fait : la fermeture compte" 1 "upgrade closure" -- "$I" status /essai/ga4.conf
vrai "… elle dit l'accès fermé, sauf depuis ADMIN_NETWORKS" -- grep -qE \
  "^access: upgrade closure since [0-9-]+ [0-9:]+ \(state 'done'\): closed \(port 25 included\), except from ADMIN_NETWORKS \(192\.0\.2\.0/24, 2001:db8::/32\)$" <(section "status une fois fait")
# A /0 in ADMIN_NETWORKS lets every address of its family in. The passage's rules with such sets, as maintenance
# writes them, loaded by nft: status says the access open, to all or to all of one family. The rules put back after.
REGLES=/etc/fluid-ng/maintenance.nft
cp "$REGLES" "$OUT/maintenance.nft.passage"
regles() { # regles <ip saddr set> [<ip6 saddr set>]: the passage's rules with these sets (no ip6 line without one), loaded
  local r6=""; [ -z "${2:-}" ] || r6="ip6 saddr { $2 } accept"
  sed -e "s|ip saddr { .* } accept|ip saddr { $1 } accept|" -e "s|ip6 saddr { .* } accept|$r6|" \
    "$OUT/maintenance.nft.passage" | grep -v '^[[:space:]]*$' > "$REGLES" && nft -f "$REGLES"
}
regles 0.0.0.0/0 ::/0
attendu "status, ADMIN_NETWORKS en 0.0.0.0/0 et ::/0 : ouvert à tous" 1 \
  "^access: upgrade closure since .* \(state 'done'\): open to everyone by ADMIN_NETWORKS \(0\.0\.0\.0/0, ::/0\), in IPv4 and in IPv6$" -- "$I" status /essai/ga4.conf
vrai "… nft les a pris : 0.0.0.0/0 et ::/0 dans la table" -- bash -c \
  "nft list table inet fluid_ng_maintenance | grep -q 'ip saddr 0.0.0.0/0 accept' && nft list table inet fluid_ng_maintenance | grep -q 'ip6 saddr ::/0 accept'"
regles 0.0.0.0/0
attendu "status, ADMIN_NETWORKS en 0.0.0.0/0 seul : ouvert à toute adresse IPv4, IPv6 fermé" 1 \
  "^access: upgrade closure since .*: open to any IPv4 address by ADMIN_NETWORKS \(0\.0\.0\.0/0\); in IPv6, closed to everyone \(port 25 included\)$" -- "$I" status /essai/ga4.conf
regles 0.0.0.0/0 2001:db8::/32
attendu "status, 0.0.0.0/0 et une plage IPv6" 1 \
  "^access: upgrade closure since .*: open to any IPv4 address by ADMIN_NETWORKS \(0\.0\.0\.0/0, 2001:db8::/32\); in IPv6, closed, except from 2001:db8::/32$" -- "$I" status /essai/ga4.conf
regles 192.0.2.0/24 ::/0
attendu "status, ::/0 et une plage IPv4 : ouvert à toute adresse IPv6" 1 \
  "^access: upgrade closure since .*: open to any IPv6 address by ADMIN_NETWORKS \(192\.0\.2\.0/24, ::/0\); in IPv4, closed, except from 192\.0\.2\.0/24$" -- "$I" status /essai/ga4.conf
cp "$OUT/maintenance.nft.passage" "$REGLES" && nft -f "$REGLES"
attendu "status, les règles du passage remises" 1 \
  "^access: upgrade closure since .*: closed \(port 25 included\), except from ADMIN_NETWORKS \(192\.0\.2\.0/24, 2001:db8::/32\)$" -- "$I" status /essai/ga4.conf
attendu "configure une fois fait, avant reopen : refus" 1 "an upgrade is in state 'done' .*: upgrade or reopen" -- "$I" configure /essai/ga4.conf
attendu "reopen une fois fait" 0 "reopened" -- "$I" reopen /essai/ga4.conf
vrai "… zimbra.service déjà active : reopen n'en dit rien" -- sans "reopen une fois fait" "zimbra.service"
vrai "reopen une fois fait : minuteries d'apt comme avant prepare, après deux passages d'upgrade qui les ont suspendues" -- \
  test "$(unites)" = "$AVANT"
attendu "status après reopen" 0 "firewall: in place" -- "$I" status /essai/ga4.conf
vrai "… et la table conforme dès la première lecture" -- sans "status après reopen" "matches on read"
# A drop-in of zimbra.service left without an upgrade (a run cut short, a copy of a machine): status counts it, check
# says it, reopen without a state lifts it.
install -d -m 755 "${ZDROPIN%/*}"; printf '[Unit]\nConditionPathExists=!%s\n' "$ZDROPIN" > "$ZDROPIN"
ZALERT="ALERT zimbra.service: skipped at boot with no upgrade under way ($ZDROPIN): Zimbra will not start with the machine; '$I reopen /essai/ga4.conf' restores it, or by hand: rm -f $ZDROPIN && systemctl daemon-reload"
attendu "status, un drop-in de zimbra.service sans mise à jour : en défaut" 1 "^ALERT zimbra\.service: skipped at boot with no upgrade under way" -- \
  "$I" status /essai/ga4.conf
vrai "… dans ces mots, avec ce qui la rend" -- dit "status, un drop-in de zimbra.service sans mise à jour" "$ZALERT"
trace "check, le même drop-in" -- "$I" check /essai/ga4.conf
vrai "check, le même drop-in : dit dans les mêmes mots" -- dit "check, le même drop-in" "$ZALERT"
attendu "reopen sans état : le drop-in de zimbra.service retiré" 0 "nothing to reopen" -- "$I" reopen /essai/ga4.conf
vrai "… il le dit, et le fichier est parti" -- bash -c \
  "[ ! -e $ZDROPIN ] && [ ! -d ${ZDROPIN%/*} ] && grep -qx 'zimbra.service: restored at boot' <(sed -n '/^== reopen sans état : le drop-in/,/^== /p' $OUT/sorties.log)"
attendu "status ensuite : plus d'ALERT pour zimbra.service" 0 "firewall: in place" -- "$I" status /essai/ga4.conf

# --- The packages of the installed GA, kept at their version (docs/installeur.md, 'GA packages') --------
GA_LIST=/root/fluid-ng-installer/ga-paquets
GA_PIN=/etc/apt/preferences.d/00-fluid-ng-ga
G4=10.1.21.GA.4.UBUNTU22.64+zcsng1
G4RE='10\.1\.21\.GA\.4\.UBUNTU22\.64\+zcsng1'
# A repository in files, pinned at 1001 as zcsngConfigureApt pins ours, one package per argument
# « name|version|Depends »; the Packages index written by hand (no dpkg-dev here).
DEPOT_GA=/essai/depot-ga
depot_ga() {
  local spec n v dep d f
  rm -rf "$DEPOT_GA"; mkdir -p "$DEPOT_GA"; chmod 755 /essai "$DEPOT_GA"
  for spec in "$@"; do
    IFS='|' read -r n v dep <<<"$spec"
    d=$(mktemp -d); mkdir -p "$d/DEBIAN"
    { echo "Package: $n"; echo "Version: $v"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
      [ -n "$dep" ] && echo "Depends: $dep"; echo "Description: paquet factice du dépôt"; } > "$d/DEBIAN/control"
    dpkg-deb --root-owner-group -Zxz --build "$d" "$DEPOT_GA/${n}_${v}_amd64.deb" > /dev/null; rm -rf "$d"
  done
  for f in "$DEPOT_GA"/*.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
  done > "$DEPOT_GA/Packages"
  printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum "$DEPOT_GA/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT_GA/Packages")" > "$DEPOT_GA/Release"
  echo "deb [trusted=yes] file:$DEPOT_GA ./" > /etc/apt/sources.list.d/essai-depot-ga.list
  printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot-ga
  apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
    -o APT::List-Cleanup=0 > "$OUT/depot-ga-update.log" 2>&1
}
vrai "GA pin: la liste prise dans l'archive GA.4 à install.sh, à la version installée, en 0600" -- bash -c \
  "grep -qx 'zimbra-core $G4' $GA_LIST && grep -qx 'zimbra-nouveau $G4' $GA_LIST && [ \$(stat -c %a $GA_LIST) = 600 ] && [ \$(wc -l < $GA_LIST) = 11 ]"
vrai "GA pin: un paragraphe par paquet de la liste, en 1002, fichier de root en 0644" -- bash -c \
  "[ \$(grep -c '^Pin-Priority: 1002$' $GA_PIN) = 11 ] && [ \$(grep -cx 'Pin: version $G4' $GA_PIN) = 11 ] && grep -qx 'Package: zimbra-core' $GA_PIN && [ \"\$(stat -c '%a %U' $GA_PIN)\" = '644 root' ]"
vrai "… posé par le configure de la mise à jour" -- grep -qF 'GA pin: 11 package(s) held at their version (/etc/apt/preferences.d/00-fluid-ng-ga)' \
  <(section 'upgrade : zcs-ng-2fa ne se charge plus')
vrai "… et dit par status" -- grep -qx 'GA pin: 11 package(s) held at their version' <(section 'status après reopen')
vrai "dpkg : les paquets restent en « ii », pas de hold" -- bash -c "dpkg-query -W -f='\${db:Status-Abbrev}\n' zimbra-core zimbra-proxy | grep -cx 'ii ' | grep -qx 2"
depot_ga "zimbra-nouveau|$G4|" "zimbra-nouveau|10.1.21.GA.9.UBUNTU22.64+zcsng1|" "zcs-ng-neuf|1.0-zcsng1|zimbra-proxy"
vrai "GA pin: apt upgrade ne prend pas la GA suivante du dépôt" -- bash -c "LC_ALL=C apt-get -s upgrade > /tmp/maj-ga && ! grep -q '^Inst zimbra-' /tmp/maj-ga"
vrai "… apt-cache policy tient zimbra-nouveau à sa version installée, en 1002, devant le dépôt en 1001" -- bash -c \
  "LC_ALL=C apt-cache policy zimbra-nouveau > /tmp/pol && grep -qx '  Candidate: $G4' /tmp/pol && grep -qx ' \\*\\*\\* $G4 1002' /tmp/pol && grep -q '^     10.1.21.GA.9.UBUNTU22.64+zcsng1 1001$' /tmp/pol"
vrai "… un module qui dépend de zimbra-proxy s'installe, sans le toucher" -- bash -c \
  "LC_ALL=C apt-get -s install zcs-ng-neuf > /tmp/neuf && grep -q '^Inst zcs-ng-neuf ' /tmp/neuf && ! grep -q '^Inst zimbra-' /tmp/neuf"
vrai "… et apt prend toujours les fichiers d'une archive, comme install.sh" -- bash -c \
  "mkdir -p /tmp/ga5f && tar -C /tmp/ga5f -xzf $A/ga5.tgz && LC_ALL=C apt-get -s install /tmp/ga5f/zcs-ga5/packages/*.deb | grep -q '^Inst zimbra-core \\[$G4\\] (10.1.21.GA.5'"
mv "$GA_PIN" /tmp/pin.de-cote
vrai "témoin : sans le pin, apt upgrade prendrait la GA suivante du dépôt" -- bash -c "LC_ALL=C apt-get -s upgrade | grep -q '^Inst zimbra-nouveau \\[$G4\\] (10.1.21.GA.9'"
attendu "status sans le pin : une alerte, avec la commande, sans en faire un défaut" 0 \
  "ALERT GA pin: /etc/apt/preferences.d/00-fluid-ng-ga missing; '/w/installeur/fluid-ng-installer configure /essai/ga4.conf' sets it" -- "$I" status /essai/ga4.conf
attendu "configure : le pin reposé" 0 "GA pin: 11 package\\(s\\) held at their version \\(/etc/apt/preferences.d/00-fluid-ng-ga\\)" -- "$I" configure /essai/ga4.conf
vrai "… le même qu'avant" -- cmp -s "$GA_PIN" /tmp/pin.de-cote
attendu "configure rejoué : le pin déjà à jour" 0 "GA pin: 11 package\\(s\\) held at their version, already up to date" -- "$I" configure /essai/ga4.conf
awk '{ if (prev == "Package: zimbra-proxy" && $1 == "Pin:") print "Pin: version 10.1.21.GA.3.UBUNTU22.64"; else print; prev = $0 }' \
  "$GA_PIN" > /tmp/pin.derive && cat /tmp/pin.derive > "$GA_PIN"
attendu "status, le pin en dérive : il nomme le paquet et la commande" 0 \
  "ALERT GA pin: drifting: zimbra-proxy \\(installed $G4RE, held 10.1.21.GA.3.UBUNTU22.64\\); '/w/installeur/fluid-ng-installer configure /essai/ga4.conf' rewrites it" -- \
  "$I" status /essai/ga4.conf
attendu "configure : le pin réécrit" 0 "GA pin: 11 package\\(s\\) held at their version \\(" -- "$I" configure /essai/ga4.conf
vrai "… comme avant la dérive" -- cmp -s "$GA_PIN" /tmp/pin.de-cote
# A server set up before the list: configure does not guess it from dpkg. Without the archive of the installed GA,
# with its checksum, in ARCHIVE: an alert, and no pin.
mv "$GA_LIST" /tmp/liste.de-cote; rm -f "$GA_PIN"
attendu "status sans la liste : une alerte, avec la commande" 0 \
  "ALERT GA pin: the list of the installed GA's packages is missing, no pin; '/w/installeur/fluid-ng-installer configure /essai/ga4.conf' takes it from ARCHIVE" -- \
  "$I" status /essai/ga4.conf
vrai "… et sans la liste, nos paquets en retard ne sont pas comptés : zimbra-nouveau, de l'archive, n'y passe pas" -- bash -c \
  "grep -q 'repository packages: not counted, without the GA.s package list' <(sed -n '/^== status sans la liste : une alerte/,/^== /p' $OUT/sorties.log) && ! sed -n '/^== status sans la liste : une alerte/,/^== /p' $OUT/sorties.log | grep -q 'ALERT repository packages'"
attendu "configure sans la liste, ARCHIVE d'une autre empreinte : alerte, aucun pin" 0 \
  "ALERT GA pin: the list of the installed GA's packages is missing, and ARCHIVE \\($A/ga4.tgz\\) is missing or has another checksum than ARCHIVE_SHA256: no pin set" -- \
  "$I" configure /essai/empreinte.conf
vrai "… ni liste ni pin" -- bash -c "[ ! -e $GA_LIST ] && [ ! -e $GA_PIN ]"
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga5.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga5.tgz" | cut -d' ' -f1)|" \
  /essai/ga4.conf > /essai/autre-ga.conf
G5RE='10\.1\.21\.GA\.5\.UBUNTU22\.64\+zcsng1'
attendu "configure sans la liste, ARCHIVE d'une autre GA : alerte, aucun pin" 0 \
  "ALERT GA pin: the list of the installed GA's packages is missing, and $A/ga5.tgz carries zimbra-core $G5RE, the server $G4RE: it is not the installed GA's archive, no pin set" -- \
  "$I" configure /essai/autre-ga.conf
vrai "… ni liste ni pin" -- bash -c "[ ! -e $GA_LIST ] && [ ! -e $GA_PIN ]"
# Another GA that shares a package at the installed version (as packages dated by an unchanged commit do): without
# the check of zimbra-core, the list would hold that package alone.
rm -rf /tmp/ga5p && mkdir -p /tmp/ga5p/a /tmp/ga5p/b && tar -C /tmp/ga5p/a -xzf "$A/ga5.tgz" && tar -C /tmp/ga5p/b -xzf "$A/ga4.tgz" \
  && rm -f /tmp/ga5p/a/zcs-ga5/packages/zimbra-nouveau_*.deb && cp /tmp/ga5p/b/zcs-ga4/packages/zimbra-nouveau_*.deb /tmp/ga5p/a/zcs-ga5/packages/ \
  && tar -C /tmp/ga5p/a -czf "$A/ga5p.tgz" zcs-ga5 && rm -rf /tmp/ga5p
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga5p.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga5p.tgz" | cut -d' ' -f1)|" \
  /essai/ga4.conf > /essai/ga5p.conf
vrai "… l'archive ga5p porte bien zimbra-nouveau à la version installée, et zimbra-core en GA.5" -- bash -c \
  "tar -tzf $A/ga5p.tgz | grep -qF 'packages/zimbra-nouveau_${G4}_amd64.deb' && tar -tzf $A/ga5p.tgz | grep -qF 'packages/zimbra-core_10.1.21.GA.5.UBUNTU22.64+zcsng1_amd64.deb'"
attendu "configure sans la liste, ARCHIVE d'une autre GA qui porte zimbra-nouveau à la version installée : alerte, aucun pin" 0 \
  "ALERT GA pin: the list of the installed GA's packages is missing, and $A/ga5p.tgz carries zimbra-core $G5RE, the server $G4RE: it is not the installed GA's archive, no pin set" -- \
  "$I" configure /essai/ga5p.conf
vrai "… ni liste ni pin" -- bash -c "[ ! -e $GA_LIST ] && [ ! -e $GA_PIN ]"
rm -f "$A/ga5p.tgz" /essai/ga5p.conf
attendu "configure sans la liste, avec l'archive de la GA installée : la liste en est prise, le pin posé" 0 \
  "GA pin: list of packages taken from $A/ga4.tgz" -- "$I" configure /essai/ga4.conf
vrai "… la même liste et le même pin qu'à la mise à jour" -- bash -c "cmp -s /tmp/liste.de-cote $GA_LIST && cmp -s /tmp/pin.de-cote $GA_PIN"
# The pin judged by its effect: a file apt reads before ours, with an entry for a package of the GA, takes it over
# (apt_preferences(5): the first specific entry that matches a version decides). Here our repository's pin, copied
# to 0-zcs-ng, which sorts before 00-fluid-ng-ga; then /etc/apt/preferences, read before preferences.d.
G9=10.1.21.GA.9.UBUNTU22.64+zcsng1
G9RE='10\.1\.21\.GA\.9\.UBUNTU22\.64\+zcsng1'
SANS_EFFET="ALERT GA pin: no effect according to apt-cache policy: zimbra-nouveau \\(candidate $G9RE, priority 1001 for the installed version\\); read before 00-fluid-ng-ga, with an entry for them"
cp /etc/apt/preferences.d/essai-depot-ga /etc/apt/preferences.d/0-zcs-ng
attendu "status, un 0-zcs-ng devant 00-fluid-ng-ga : sans effet sur zimbra-nouveau, le fichier nommé" 0 \
  "$SANS_EFFET: /etc/apt/preferences.d/0-zcs-ng\$" -- "$I" status /essai/ga4.conf
vrai "… sans « tenus à leur version », et les autres paquets, hors du dépôt, non nommés" -- bash -c \
  "! grep -q 'package(s) held at their version' <(sed -n '/^== status, un 0-zcs-ng/,/^== /p' $OUT/sorties.log) && [ \$(grep -c 'candidate ' <(sed -n '/^== status, un 0-zcs-ng/,/^== /p' $OUT/sorties.log)) = 1 ] && ! grep -q 'zimbra-core (candidate' $OUT/sorties.log"
attendu "configure, le même 0-zcs-ng : la même alerte, par le status qui le suit" 0 \
  "$SANS_EFFET: /etc/apt/preferences.d/0-zcs-ng\$" -- "$I" configure /essai/ga4.conf
vrai "… une seule fois" -- bash -c \
  "[ \$(grep -c 'no effect according to apt-cache policy' <(sed -n '/^== configure, le même 0-zcs-ng/,/^== /p' $OUT/sorties.log)) = 1 ]"
vrai "… et le pin lui-même inchangé : c'est l'ordre qui le défait" -- cmp -s /tmp/pin.de-cote "$GA_PIN"
mv /etc/apt/preferences.d/0-zcs-ng /etc/apt/preferences
attendu "status, le pin du dépôt dans /etc/apt/preferences : sans effet, le fichier nommé" 0 \
  "$SANS_EFFET: /etc/apt/preferences\$" -- "$I" status /essai/ga4.conf
rm -f /etc/apt/preferences
printf 'Package: *\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/0-tout
printf 'Package: zimbra-nouveau\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/0-ignore.list
attendu "status, devant lui « Package: * » (forme générale) et un 0-ignore.list (qu'apt ne lit pas) : le pin tient" 0 \
  "^GA pin: 11 package\\(s\\) held at their version\$" -- "$I" status /essai/ga4.conf
rm -f /etc/apt/preferences.d/0-tout /etc/apt/preferences.d/0-ignore.list
# What apt-cache cannot say is « non vérifié », never « sans effet » (GA 107, 2026-11-19: 22 packages « candidat ?,
# priorité ? » while an unattended-upgrade rewrote dpkg's status). A stand-in of apt-cache, first in PATH, answers the
# pin's own reading (policy and the GA's list, in its order) as /tmp/aptc-mode says: an error, nothing at all, or the
# real answer without the installed version of zimbra-nouveau. Every other call goes to the real apt-cache.
outil /usr/local/sbin/apt-cache <<'SH'
#!/bin/bash
if [ -s /tmp/aptc-mode ] && [ "$*" = "policy $(cut -d' ' -f1 /root/fluid-ng-installer/ga-paquets | paste -sd' ')" ]; then
  case $(cat /tmp/aptc-mode) in
    erreur) echo "E: essai, cache illisible" >&2; exit 100 ;;
    muet) exit 0 ;;
    partiel) /usr/bin/apt-cache "$@" | awk '/^[^ ]/ { p = $1 } !(p == "zimbra-nouveau:" && $1 == "***")'; exit 0 ;;
  esac
fi
exec /usr/bin/apt-cache "$@"
SH
echo erreur > /tmp/aptc-mode
attendu "status, apt-cache policy en erreur : non vérifié, avec son code et sa sortie d'erreur" 0 \
  "^ALERT GA pin: not checked, apt-cache policy returns code 100: E: essai, cache illisible\$" -- "$I" status /essai/ga4.conf
vrai "… ni « sans effet » ni « tenus à leur version »" -- sans "status, apt-cache policy en erreur" "no effect according to apt-cache policy"
vrai "… (le second)" -- sans "status, apt-cache policy en erreur" "held at their installed version"
echo muet > /tmp/aptc-mode
attendu "status, apt-cache policy muet : not checked for les 11, pas « sans effet »" 0 \
  "^ALERT GA pin: not checked for zimbra-[a-z]+(, zimbra-[a-z]+){10}: apt-cache policy does not give their installed version\$" -- \
  "$I" status /essai/ga4.conf
vrai "… ni « sans effet » ni « tenus à leur version »" -- bash -c \
  "s=\$(sed -n '/^== status, apt-cache policy muet/,/^== /{/^== /!p;}' $OUT/sorties.log); [ -n \"\$s\" ] && ! grep -q 'no effect according to apt-cache policy' <<<\"\$s\" && ! grep -q 'held at their installed version' <<<\"\$s\""
echo partiel > /tmp/aptc-mode
attendu "status, la version installée de zimbra-nouveau manque à apt-cache : not checked for lui seul" 0 \
  "^ALERT GA pin: not checked for zimbra-nouveau: apt-cache policy does not give their installed version\$" -- \
  "$I" status /essai/ga4.conf
vrai "… les dix autres jugés tenus : ni « sans effet » ni « candidat »" -- bash -c \
  "s=\$(sed -n '/^== status, la version installée de zimbra-nouveau manque/,/^== /p' $OUT/sorties.log); ! grep -q 'sans effet' <<<\"\$s\" && ! grep -q 'candidate ' <<<\"\$s\""
rm -f /usr/local/sbin/apt-cache /tmp/aptc-mode
# dpkg at work when status reads the pin: it waits for apt (five seconds between two looks), then reads. The lock is
# held as apt holds it, and given back after seven seconds.
verrou_dpkg
( sleep 7; kill "$DPKG_PID" ) &
attendu "status pendant que dpkg tient son verrou : il attend, puis le pin tient" 0 \
  "apt is busy, waiting for it to finish: lock /var/lib/dpkg/lock-frontend held" -- "$I" status /essai/ga4.conf
wait "$DPKG_PID" 2> /dev/null
vrai "… puis « 11 package(s) held at their version », sans « non vérifié »" -- bash -c \
  "s=\$(sed -n '/^== status pendant que dpkg tient son verrou/,/^== /p' $OUT/sorties.log); grep -qx 'GA pin: 11 package(s) held at their version' <<<\"\$s\" && ! grep -q 'not checked' <<<\"\$s\""
vrai "… la sonde n'a créé aucun verrou absent (ouvert en lecture, sans création)" -- bash -c \
  "rm -f /var/lib/apt/lists/lock; \"$I\" status /essai/ga4.conf > /dev/null 2>&1; [ ! -e /var/lib/apt/lists/lock ]"
# A package of the GA changed out of install and upgrade: the list no longer matches dpkg. configure holds it at its
# installed version all the same, with an alert, rather than leaving apt free to move it.
apt-get -q install -y "zimbra-nouveau=$G9" > "$OUT/hors-install.log" 2>&1
vrai "hors d'install.sh : zimbra-nouveau passé en GA.9, version donnée à apt-get" -- bash -c "dpkg-query -W -f='\${Version}' zimbra-nouveau | grep -qxF '$G9'"
attendu "status : en dérive, la commande nommée" 0 \
  "ALERT GA pin: drifting: zimbra-nouveau \\(installed $G9RE, held $G4RE\\); '/w/installeur/fluid-ng-installer configure /essai/ga4.conf' rewrites it" -- \
  "$I" status /essai/ga4.conf
attendu "configure : tenu quand même à sa version installée, une alerte qui dit que la liste ne colle plus" 0 \
  "ALERT GA pin: the list no longer matches dpkg, held anyway at their installed version: zimbra-nouveau \\(installed $G9RE, the GA: $G4RE\\)\\. install and upgrade redo the list" -- \
  "$I" configure /essai/ga4.conf
vrai "… le pin le tient en GA.9, en 1002, et les dix autres comme avant" -- bash -c \
  "grep -A1 -x 'Package: zimbra-nouveau' $GA_PIN | grep -qxF 'Pin: version $G9' && [ \$(grep -cxF 'Pin: version $G4' $GA_PIN) = 10 ] && LC_ALL=C apt-cache policy zimbra-nouveau | grep -qxF ' *** $G9 1002'"
attendu "status : l'alerte de la liste, plus de dérive, le pin effectif" 0 \
  "ALERT GA pin: the list no longer matches dpkg, held at their installed version: zimbra-nouveau \\(installed $G9RE, the GA: $G4RE\\)" -- \
  "$I" status /essai/ga4.conf
vrai "… ni « en dérive » ni « sans effet »" -- bash -c \
  "! grep -qE 'has drifted|no effect according to apt-cache policy' <(sed -n '/^== status : l.alerte de la liste/,/^== /p' $OUT/sorties.log)"
apt-get -q install -y --allow-downgrades "zimbra-nouveau=$G4" >> "$OUT/hors-install.log" 2>&1
attendu "zimbra-nouveau rendu à la GA : configure réécrit le pin comme avant" 0 \
  "GA pin: 11 package\\(s\\) held at their version \\(" -- "$I" configure /essai/ga4.conf
vrai "… le même qu'à la mise à jour" -- cmp -s /tmp/pin.de-cote "$GA_PIN"
# A module of the GA removed on purpose: said, not an alert. A package held by apt-mark (« hi ») is not one (see below).
dpkg -r zimbra-snmp > "$OUT/retrait.log" 2>&1
attendu "zimbra-snmp retiré : status le dit sans alerte, et tient les dix autres" 0 \
  "GA pin: 10 package\\(s\\) held at their version.*GA pin: removed since the GA, nothing to hold: zimbra-snmp" -- \
  bash -c "\"$I\" status /essai/ga4.conf | paste -sd' '"
vrai "… aucune ALERT de pin" -- bash -c "! \"$I\" status /essai/ga4.conf | grep -q 'ALERT pin de la GA'"
attendu "configure : zimbra-snmp sorti du pin, les dix autres tenus" 0 \
  "GA pin: removed since the GA, nothing to hold: zimbra-snmp.*GA pin: 10 package\\(s\\) held at their version \\(" -- \
  bash -c "\"$I\" configure /essai/ga4.conf | paste -sd' '"
vrai "… plus de paragraphe pour zimbra-snmp, la liste gardée" -- bash -c \
  "! grep -qx 'Package: zimbra-snmp' $GA_PIN && grep -qxF 'zimbra-snmp $G4' $GA_LIST"
# A package held by apt-mark (« hi ») is an installed package (7ec9300: « un paquet tenu est un paquet installé »: a
# server in the middle of its release upgrade has them all held by prepare-release-upgrade, and the installer took
# them for absent). So it is not « neither installed nor removed »: there is no alert, and the pin of the GA keeps it
# at its installed version, as every other package of the list: that is not a hole, the hold of the administrator and
# the pin say the same thing. What a hold changes for an upgrade is said by held_check (« tenu... apt-mark unhold »).
apt-mark hold zimbra-logger > /dev/null
attendu "zimbra-logger en hold : status le compte parmi les tenus du pin (10, avec lui)" 0 \
  "GA pin: 10 package\\(s\\) held at their version" -- bash -c "\"$I\" status /essai/ga4.conf | paste -sd' '"
vrai "… et sans ALERT de pin" -- bash -c "! \"$I\" status /essai/ga4.conf | grep -q 'ALERT pin de la GA'"
attendu "… et configure le tient dans le pin avec les autres" 0 "GA pin: 10 package\\(s\\) held at their version" -- \
  bash -c "\"$I\" configure /essai/ga4.conf | paste -sd' '"
vrai "… le paragraphe de zimbra-logger est dans le pin" -- grep -qx 'Package: zimbra-logger' "$GA_PIN"
apt-mark unhold zimbra-logger > /dev/null
mkdir -p /tmp/ga4f && tar -C /tmp/ga4f -xzf "$A/ga4.tgz" && dpkg -i /tmp/ga4f/zcs-ga4/packages/zimbra-snmp_*.deb >> "$OUT/retrait.log" 2>&1
attendu "zimbra-snmp remis depuis l'archive : configure le tient de nouveau" 0 \
  "GA pin: 11 package\\(s\\) held at their version \\(" -- "$I" configure /essai/ga4.conf
vrai "… le même pin qu'à la mise à jour" -- cmp -s /tmp/pin.de-cote "$GA_PIN"
# configure sets the GA's pin before our repository's (no moment where the repository is preferred and the GA not held).
vrai "configure : le pin de la GA avant le dépôt apt" -- bash -c \
  "s=\$(sed -n '/^== zimbra-snmp remis/,/^== /p' $OUT/sorties.log); a=\$(grep -n 'GA pin: ' <<<\"\$s\" | head -1 | cut -d: -f1); b=\$(grep -n 'apt repository: ' <<<\"\$s\" | head -1 | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ]"
rm -rf /tmp/ga4f /tmp/ga5f "$DEPOT_GA" /etc/apt/sources.list.d/essai-depot-ga.list /etc/apt/preferences.d/essai-depot-ga

# A purge that dpkg refused leaves a package installed but selected for removal: status says it, configure sets it back
# to install (VM GA.6 -> GA.7, 2026-11-09: zimbra-spell-components and zimbra-apache-base in « pi »).
echo "zimbra-snmp purge" | dpkg --set-selections
echo "zimbra-proxy deinstall" | dpkg --set-selections
attendu "zimbra-snmp en pi, zimbra-proxy en ri : status le dit" 0 \
  "ALERT dpkg selection: installed but marked for removal: zimbra-proxy zimbra-snmp; '.* configure .*' puts them back to install" -- \
  "$I" status /essai/ga4.conf
attendu "configure les remet à install, une ligne chacun" 0 \
  "dpkg selection: zimbra-proxy put back to install .*dpkg selection: zimbra-snmp put back to install" -- \
  bash -c "\"$I\" configure /essai/ga4.conf | paste -sd' '"
vrai "… tous deux en ii" -- bash -c "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' zimbra-snmp zimbra-proxy | tr -d ' ')\" = iiii ]"
vrai "… status sans l'alerte, configure sans la ligne" -- bash -c \
  "! \"$I\" status /essai/ga4.conf | grep -q 'ALERT dpkg selection' && ! \"$I\" configure /essai/ga4.conf | grep -q 'dpkg selection'"

# status reads the firewall again for ten seconds (22.04, upgrade by the role, 2026-11-09: one reading saw the console's
# rule missing). A stand-in of nft, first in PATH, misses « list table inet fluid_ng » as many times as /tmp/nft-rate
# says, by an error or by a table without its saddr lines, then gives way to the real nft.
outil /usr/local/sbin/nft <<'SH'
#!/bin/bash
if [ "$*" = "list table inet fluid_ng" ] && [ -s /tmp/nft-rate ]; then
  read -r mode n < /tmp/nft-rate
  if [ "$n" -gt 0 ]; then
    echo "$mode $((n - 1))" > /tmp/nft-rate
    case $mode in
      erreur) echo "Error: essai, lecture ratée" >&2; exit 1 ;;
      sans-regle) /usr/sbin/nft "$@" | grep -v saddr; exit 0 ;;
    esac
  fi
fi
exec /usr/sbin/nft "$@"
SH
echo "erreur 1" > /tmp/nft-rate
attendu "status, nft rate une lecture : conforme à la deuxième, et le dit avec l'erreur de nft" 0 \
  "firewall: matches on read 2 only \(the first: nft, code 1: Error: essai, lecture ratée\)" -- "$I" status /essai/ga4.conf
echo "sans-regle 2" > /tmp/nft-rate
attendu "status, deux lectures sans la règle de la console : conforme à la troisième" 0 \
  "firewall: matches on read 3 only \(the first: the console rule is missing, on [0-9]+ lines\)" -- "$I" status /essai/ga4.conf
echo "sans-regle 10" > /tmp/nft-rate
attendu "status, dix lectures sans la règle de la console : en défaut, et le dit" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: the console rule is missing, on [0-9]+ lines\); '.* configure .*' reloads it$" -- \
  "$I" status /essai/ga4.conf
vrai "… la table, elle, n'est pas dite absente" -- sans "status, dix lectures sans la règle" "firewall: missing"
echo "erreur 10" > /tmp/nft-rate
attendu "status, nft rate dix lectures : pare-feu absent, avec l'erreur de nft" 1 \
  "firewall: missing \(ten reads, the first: nft, code 1: Error: essai, lecture ratée\)" -- "$I" status /essai/ga4.conf
rm -f /usr/local/sbin/nft /tmp/nft-rate
attendu "status, la doublure retirée" 0 "firewall: in place" -- "$I" status /essai/ga4.conf
vrai "… la table de nft 1.0.2, ensemble d'un réseau aplati et plages fusionnées, lue égale aux règles écrites" -- bash -c \
  "s=\$(sed -n '/^== status, la doublure retirée/,/^== /p' $OUT/sorties.log) && ! grep -q 'differs\|matches on read' <<<\"\$s\""

# The table loaded against the rules written (docs/installeur.md, 'Firewall'), read as nft means them, without the
# MCP gateway: a chain flushed, the rule that drops the internal ports deleted, a rule added at the head, the rules
# file edited, the unit disabled. status is at fault and says what differs; configure reloads, says why, and status
# is clean again. A configure that finds nothing to repair says « déjà à jour ».
attendu "pare-feu : configure sans écart, rien à recharger" 0 "^firewall: already up to date$" -- "$I" configure /essai/ga4.conf
vrai "… sans ligne d'écart" -- sans "pare-feu : configure sans écart" "differs from the written rules"
nft flush chain inet fluid_ng input
attendu "pare-feu : status, la chaîne vidée à la main, en défaut" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: chain input empty: no rule drops the internal ports, on 5 lines\); '.* configure .*' reloads it$" -- \
  "$I" status /essai/ga4.conf
n_u=$(wc -l < "$M/unites-journal"); n_j=$(wc -l < "$M/journal")
attendu "pare-feu : configure recharge la chaîne vidée, et le dit" 0 \
  "^firewall: loaded table differs from the written rules \(chain input empty: no rule drops the internal ports\), reloaded$" -- \
  "$I" configure /essai/ga4.conf
vrai "… puis la ligne du chargement" -- dit "pare-feu : configure recharge la chaîne vidée" \
  "firewall: internal ports closed to the network, console open to 192.0.2.0/24 2001:db8::/32"
# The unit active: reloaded, its ExecReload (nft -f, the table replaced in one transaction), never its ExecStop
# (delete table), which a restart plays first.
vrai "… par un reload de l'unité active : ExecReload seul, ni ExecStop ni ExecStart, pas de restart" -- bash -c \
  "tail -n +$((n_u + 1)) $M/unites-journal > /tmp/uj && [ \"\$(grep '^fluid-ng-pare-feu\.service ' /tmp/uj)\" = 'fluid-ng-pare-feu.service ExecReload' ] && tail -n +$((n_j + 1)) $M/journal > /tmp/j && grep -qx 'systemctl reload fluid-ng-pare-feu.service' /tmp/j && ! grep -q '^systemctl restart fluid-ng-pare-feu' /tmp/j"
vrai "… la table toujours listée, l'unité toujours active" -- bash -c \
  "nft list table inet fluid_ng > /dev/null && systemctl is-active --quiet fluid-ng-pare-feu.service"
attendu "pare-feu : status après la réparation" 0 "^firewall: in place$" -- "$I" status /essai/ga4.conf
t=$(nft -a list chain inet fluid_ng input)
h=$(sed -n 's/^.*tcp dport { 389, .* drop # handle \([0-9][0-9]*\)$/\1/p' <<<"$t")
vrai "pare-feu : la règle des ports internes retirée par son numéro" -- nft delete rule inet fluid_ng input handle "${h:-0}"
attendu "pare-feu : status, la règle des ports internes retirée, en défaut" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: no rule drops the internal ports, on [0-9]+ lines\)" -- \
  "$I" status /essai/ga4.conf
attendu "pare-feu : configure la remet" 0 \
  "^firewall: loaded table differs from the written rules \(no rule drops the internal ports\), reloaded$" -- \
  "$I" configure /essai/ga4.conf
nft insert rule inet fluid_ng input tcp dport 7071 accept
attendu "pare-feu : status, 7071 ouvert à tous en tête de chaîne, en défaut" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: extra rule: tcp dport 7071 accept, on [0-9]+ lines\)" -- \
  "$I" status /essai/ga4.conf
attendu "pare-feu : configure retire la règle en trop" 0 \
  "^firewall: loaded table differs from the written rules \(extra rule: tcp dport 7071 accept\), reloaded$" -- \
  "$I" configure /essai/ga4.conf
vrai "… plus de 7071 ouvert à tous" -- bash -c "t=\$(nft list table inet fluid_ng) && ! grep -q '^[[:space:]]*tcp dport 7071 accept' <<<\"\$t\""
cp /etc/fluid-ng/pare-feu.nft "$OUT/pare-feu.nft.avant"
echo "# essai" >> /etc/fluid-ng/pare-feu.nft
attendu "pare-feu : status, le fichier des règles modifié à la main, en défaut" 1 \
  "^firewall: /etc/fluid-ng/pare-feu\.nft does not have the rules the answers give \(missing, or written for others\): it is what a boot loads; '.* configure .*' rewrites it$" -- \
  "$I" status /essai/ga4.conf
attendu "pare-feu : configure réécrit le fichier" 0 "^firewall: internal ports closed to the network" -- "$I" configure /essai/ga4.conf
vrai "… tel qu'il était" -- cmp -s /etc/fluid-ng/pare-feu.nft "$OUT/pare-feu.nft.avant"
systemctl disable fluid-ng-pare-feu.service > /dev/null 2>&1
attendu "pare-feu : status, l'unité désactivée à la main, en défaut" 1 \
  "^firewall: its unit \(fluid-ng-pare-feu\.service\) is not enabled: the table will not be reloaded at the next boot; '.* configure .*' enables it again$" -- \
  "$I" status /essai/ga4.conf
vrai "… la table, toujours chargée, n'est pas en cause" -- dit "pare-feu : status, l'unité désactivée" "firewall: in place"
attendu "pare-feu : configure réactive l'unité, et le dit" 0 \
  "^firewall: unit fluid-ng-pare-feu\.service enabled again, the table will be reloaded at boot$" -- "$I" configure /essai/ga4.conf
vrai "… l'unité activée" -- systemctl is-enabled --quiet fluid-ng-pare-feu.service
attendu "pare-feu : status, tout remis" 0 "^firewall: in place$" -- "$I" status /essai/ga4.conf
# The unit stopped by hand: its ExecStop deletes the table. configure finds the table missing and starts the unit
# (restart of an inactive one), as a new one: a reload there would be refused.
systemctl stop fluid-ng-pare-feu.service > /dev/null 2>&1
vrai "pare-feu : l'unité arrêtée à la main, sa table retirée" -- bash -c \
  "! systemctl is-active --quiet fluid-ng-pare-feu.service && ! nft list table inet fluid_ng > /dev/null 2>&1"
n_u=$(wc -l < "$M/unites-journal"); n_j=$(wc -l < "$M/journal")
attendu "pare-feu : configure démarre l'unité arrêtée" 0 "^firewall: internal ports closed to the network" -- \
  "$I" configure /essai/ga4.conf
vrai "… par un restart de l'unité inactive : ExecStart seul, pas de reload" -- bash -c \
  "tail -n +$((n_u + 1)) $M/unites-journal > /tmp/uj && [ \"\$(grep '^fluid-ng-pare-feu\.service ' /tmp/uj)\" = 'fluid-ng-pare-feu.service ExecStart' ] && tail -n +$((n_j + 1)) $M/journal > /tmp/j && grep -qx 'systemctl restart fluid-ng-pare-feu.service' /tmp/j && ! grep -q '^systemctl reload fluid-ng-pare-feu' /tmp/j"
vrai "… la table listée, l'unité active" -- bash -c \
  "nft list table inet fluid_ng > /dev/null && systemctl is-active --quiet fluid-ng-pare-feu.service"
attendu "pare-feu : status, l'unité redémarrée" 0 "^firewall: in place$" -- "$I" status /essai/ga4.conf

# The second factor of the administrators (docs/installeur.md, 'Second factor for administrators'): a directory of
# a global administrator without anything, a domain administrator enrolled with Available alone, a delegated one
# enrolled with both, a delegated one with a secret but not enabled (half an enrolment), Zimbra's own under cn=zimbra
# (zimbra and zmnginx, system resources, and one more without a system flag), the exporter (system, delegated) and a
# user. Four administrators, three to set, two not enrolled; the secrets' values never leave the directory. POL: what
# configure sets on each (ADMIN_ATTRS), lockout on the second factor alone included; POL_RE, the same for a regex.
id_() { printf '00000000-0000-4000-8000-%012d' "$1"; }
POL="zimbraFeatureTwoFactorAuthAvailable TRUE zimbraFeatureTwoFactorAuthRequired TRUE zimbraPasswordLockoutEnabled TRUE zimbraPasswordLockoutMaxFailures 0 zimbraTwoFactorAuthLockoutMaxFailures 10"
POL_SAID="second factor required, lockout after 10 wrong codes"
cat > "$M/annuaire" <<EOF
dn: uid=admin,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 1)
zimbraIsAdminAccount: TRUE

dn: uid=domaine,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 2)
zimbraIsDomainAdminAccount: TRUE
zimbraFeatureTwoFactorAuthAvailable: TRUE
zimbraTwoFactorAuthEnabled: TRUE
zimbraTwoFactorAuthSecret: SECRET-ESSAI-2

dn: uid=delegue,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 3)
zimbraIsDelegatedAdminAccount: TRUE
zimbraFeatureTwoFactorAuthAvailable: TRUE
zimbraFeatureTwoFactorAuthRequired: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 0
zimbraTwoFactorAuthLockoutMaxFailures: 10
zimbraTwoFactorAuthEnabled: TRUE
zimbraTwoFactorAuthSecret: SECRET-ESSAI-3

dn: uid=moitie,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 4)
zimbraIsDelegatedAdminAccount: TRUE
zimbraTwoFactorAuthSecret: SECRET-ESSAI-4

dn: uid=zimbra,cn=admins,cn=zimbra
objectClass: zimbraAccount
zimbraId: $(id_ 5)
zimbraIsAdminAccount: TRUE
zimbraIsSystemResource: TRUE

dn: uid=zmnginx,cn=appaccts,cn=zimbra
objectClass: zimbraAccount
zimbraId: $(id_ 6)
zimbraIsAdminAccount: TRUE
zimbraIsSystemResource: TRUE

dn: uid=autre,cn=admins,cn=zimbra
objectClass: zimbraAccount
zimbraId: $(id_ 7)
zimbraIsAdminAccount: TRUE

dn: uid=zcs-ng-exporter,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
uid: zcs-ng-exporter
zimbraId: $(id_ 8)
zimbraIsDelegatedAdminAccount: TRUE
zimbraIsSystemAccount: TRUE

# the exporter under its new name: exempt too, as the old one (D.1 S5)
dn: uid=fluid-ng-exporter,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
uid: fluid-ng-exporter
zimbraId: $(id_ 28)
zimbraIsDelegatedAdminAccount: TRUE
zimbraIsSystemAccount: TRUE

dn: uid=usager,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 9)
EOF
chmod 666 "$M/annuaire"
cp "$M/annuaire" "$OUT/annuaire.avant"
attendu "administrators: status avant configure, en nombres" 0 \
  "^ALERT administrators: 3 of 4 without '$POL_SAID' \($POL\); '.* configure .*' sets it$" -- \
  "$I" status /essai/ga4.conf
vrai "… deux non enrôlés, dont celui au secret sans activation" -- dit "administrators: status avant configure" \
  "administrators: 2 of 4 without an enrolled second factor: each enrols it from the webmail; until then, anyone with their password can enrol it in their place"
vrai "… le compte de l'exporteur et ceux de Zimbra ne sont pas en cause" -- sans "administrators: status avant configure" "system account(s)"
n_a=$(wc -l < "$M/journal")
# mailboxd still starting: the proxy answers 504 twice, and the fake zmprov refuses its SOAP meanwhile. No module in
# ga4.conf, so no wait before the modules: admin_policy's own.
monde https-504 2
attendu "administrators: configure pose le second facteur exigé et le verrouillage sur les trois" 0 \
  "^administrators: 3 account\(s\) set: $POL_SAID$" -- "$I" configure /essai/ga4.conf
vrai "… mailboxd attendu d'abord : la page de connexion a répondu après deux 504" -- \
  grep -q "^administrators: Zimbra answers after [0-9]* s$" <(section "administrators: configure pose")
vrai "… les quatre administrateurs avec chacun des cinq attributs de ADMIN_ATTRS, posés par mailboxd (sans -l)" -- bash -c \
  "for i in 1 2 3 4; do r=\$(sed -n \"/^zimbraId: \$(printf '00000000-0000-4000-8000-%012d' \$i)\$/,/^\$/p\" $M/annuaire); set -- $POL; while [ \$# -ge 2 ]; do grep -qx \"\$1: \$2\" <<<\"\$r\" || exit 1; shift 2; done; done; ! tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov -l ma '"
vrai "… par zimbraId, un zmprov ma par compte à régler, le cache des comptes vidé après" -- bash -c \
  "tail -n +$((n_a + 1)) $M/journal > /tmp/ja && [ \"\$(grep '^zmprov ma ' /tmp/ja | paste -sd'|' -)\" = 'zmprov ma $(id_ 1) $POL|zmprov ma $(id_ 2) $POL|zmprov ma $(id_ 4) $POL' ] && m=\$(grep -n '^zmprov ma ' /tmp/ja | tail -n 1 | cut -d: -f1) && f=\$(grep -n '^zmprov fc account$' /tmp/ja | cut -d: -f1) && [ -n \"\$f\" ] && [ \"\$m\" -lt \"\$f\" ]"
vrai "… le verrouillage sur le second facteur seul, sur les quatre" -- bash -c \
  "[ \$(grep -c '^zimbraPasswordLockoutEnabled: TRUE\$' $M/annuaire) = 4 ] && [ \$(grep -c '^zimbraPasswordLockoutMaxFailures: 0\$' $M/annuaire) = 4 ] && [ \$(grep -c '^zimbraTwoFactorAuthLockoutMaxFailures: 10\$' $M/annuaire) = 4 ]"
vrai "… ni l'exporteur, ni les comptes de Zimbra, ni l'usager" -- bash -c \
  "[ \$(grep -c '^zimbraFeatureTwoFactorAuthRequired: TRUE' $M/annuaire) = 4 ] && for i in 5 6 7 8 9; do sed -n \"/^zimbraId: \$(printf '00000000-0000-4000-8000-%012d' \$i)\$/,/^\$/p\" $M/annuaire | grep -q 'zimbraFeatureTwoFactorAuth\|Lockout' && exit 1; done; exit 0"
vrai "… son status : le second facteur exigé et le verrouillage, à chacun" -- dit "administrators: configure pose" \
  "administrators: 4 account(s), each with: $POL_SAID"
n_a=$(wc -l < "$M/journal")
attendu "administrators: configure rejoué, rien à régler" 0 "^administrators: 4 account\(s\), each with: $POL_SAID$" -- \
  "$I" configure /essai/ga4.conf
vrai "… sans ligne de réglage, sans zmprov ma ni cache vidé" -- bash -c \
  "! sed -n '/^== administrators: configure rejoué/,/^== /p' $OUT/sorties.log | grep -q 'réglé' && ! tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma \|^zmprov fc account'"
vrai "administrators: aucun secret demandé à LDAP, aucune valeur dite" -- bash -c \
  "! grep -q 'secret demandé' $M/journal && ! grep -q 'SECRET-ESSAI' $OUT/sorties.log"
cat >> "$M/annuaire" <<EOF

dn: uid=robot,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 10)
zimbraIsDelegatedAdminAccount: TRUE
zimbraIsSystemAccount: TRUE
EOF
attendu "administrators: un compte système inconnu avec un drapeau d'administration, une ALERT" 0 \
  "^ALERT administrators: 1 system account\(s\) with an administration flag, besides those of Zimbra and fluid-ng-exporter: exempt from the second factor, their password alone opens their rights$" -- \
  "$I" status /essai/ga4.conf
cat >> "$M/annuaire" <<EOF

dn: uid=nouveau,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 11)
zimbraIsAdminAccount: TRUE
EOF
touch "$M/ma-refus"
n_a=$(wc -l < "$M/journal")
attendu "administrators: zmprov refuse, une ALERT, configure passe" 0 \
  "^ALERT administrators: 1 account\(s\) still without '$POL_SAID', zmprov did not set them; '.* configure .*' takes it again$" -- \
  "$I" configure /essai/ga4.conf
vrai "… sans ligne de réglage ni cache vidé" -- bash -c \
  "! sed -n '/^== administrators: zmprov refuse/,/^== /p' $OUT/sorties.log | grep -q 'réglé(s)' && tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma ' && ! tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov fc account'"
vrai "… l'erreur de zmprov gardée dans administrateurs.log (0600), aucun secret" -- bash -c \
  "f=/root/fluid-ng-installer/administrateurs.log; grep -qx 'ERROR: service.PERM_DENIED (essai)' \$f && [ \$(stat -c %a \$f) = 600 ] && ! grep -q 'SECRET-ESSAI' \$f"
rm -f "$M/ma-refus"
attendu "administrators: zmprov de nouveau, le nouveau réglé" 0 "^administrators: 1 account\(s\) set: $POL_SAID$" -- \
  "$I" configure /essai/ga4.conf
# Lockout on failed passwords set by hand on an administrator (a threshold above 0): a lack, set back to 0 by configure.
vrai "administrators: un seuil de mots de passe faux posé à la main" -- \
  python3 -I /essai/annuaire.py set "$(id_ 3)" zimbraPasswordLockoutMaxFailures 5
attendu "… status le compte parmi ceux à régler" 0 "^ALERT administrators: 1 of 5 without '$POL_SAID'" -- \
  "$I" status /essai/ga4.conf
attendu "… configure le remet à 0" 0 "^administrators: 1 account\(s\) set: $POL_SAID$" -- \
  "$I" configure /essai/ga4.conf
vrai "… sur ce compte" -- bash -c \
  "sed -n '/^zimbraId: $(id_ 3)\$/,/^\$/p' $M/annuaire | grep -qx 'zimbraPasswordLockoutMaxFailures: 0'"
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
cat >> "$M/annuaire" <<EOF

dn: uid=sans2fa,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 12)
zimbraIsAdminAccount: TRUE
EOF
n_a=$(wc -l < "$M/journal")
# Without zcs-ng-2fa: an ALERT, never a refusal, in each of the three (decided 2026-11-21: an ALERT only).
SANS_2FA="ALERT administrators: second factor not enforced, zcs-ng-2fa absent (without it, nobody can enrol one)"
attendu "administrators: sans zcs-ng-2fa, configure n'impose rien, et le dit en ALERT" 0 "^ALERT administrators: second factor not enforced" -- \
  "$I" configure /essai/ga4.conf
vrai "… la ligne entière" -- dit "administrators: sans zcs-ng-2fa, configure" "$SANS_2FA"
vrai "… aucun zmprov ma" -- bash -c "! tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma '"
attendu "administrators: sans zcs-ng-2fa, check le dit en ALERT, sans refus" 0 "checks: ok" -- "$I" check /essai/ga4.conf
vrai "… la ligne entière" -- dit "administrators: sans zcs-ng-2fa, check" "$SANS_2FA"
attendu "administrators: sans zcs-ng-2fa, status le dit en ALERT, sans faute" 0 "^ALERT administrators: second factor not enforced" -- \
  "$I" status /essai/ga4.conf
vrai "… la ligne entière" -- dit "administrators: sans zcs-ng-2fa, status" "$SANS_2FA"
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
# --- The second factor optional (ADMIN_SECOND_FACTOR=non, the default of the installer; the answers of these tests say oui
# above, to keep what they were written for). Five administrators: one with no lockout setting of its own, one with the
# policy of an earlier configure (required, threshold 0), one with only the threshold 0 (no requirement: no brake on the
# password), one with a threshold set by hand, one with the lockout switched off by the operator. configure requires
# nothing, offers nothing (no Available), turns Zimbra's account lockout on where the account has no value of its own,
# takes the threshold 0 off the third, and leaves the others as they are. status says the lockout in numbers, what is left
# of an earlier requirement with the command that lifts it, and the ALERT of a missing brake.
sed 's|^ADMIN_SECOND_FACTOR=.*|ADMIN_SECOND_FACTOR=non|' /essai/ga4.conf > /essai/sf-non.conf
cat > "$M/annuaire" <<EOF
dn: uid=nu,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 21)
zimbraIsAdminAccount: TRUE

dn: uid=ancien,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 22)
zimbraIsAdminAccount: TRUE
zimbraFeatureTwoFactorAuthAvailable: TRUE
zimbraFeatureTwoFactorAuthRequired: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 0
zimbraTwoFactorAuthLockoutMaxFailures: 10

dn: uid=sansfrein,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 23)
zimbraIsAdminAccount: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 0

dn: uid=main,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 24)
zimbraIsAdminAccount: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 5

dn: uid=coupe,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 25)
zimbraIsAdminAccount: TRUE
zimbraPasswordLockoutEnabled: FALSE
EOF
chmod 666 "$M/annuaire"
attendu "optional: status avant, l'ALERT du seuil 0 sans exigence (dite, sans faute)" 0 \
  "^ALERT administrators: 1 of 5 with a password threshold of 0 and no second factor required: nothing brakes a wrong password; '.* configure .*' takes it off$" -- \
  "$I" status /essai/sf-non.conf
vrai "optional: … le verrou en nombres : trois le portent, un est coupé par choix, un n'a pas de réglage" -- bash -c \
  "s=\$(\"$I\" status /essai/sf-non.conf 2>&1); grep -q \"^administrators: 3 of 5 with Zimbra's account lockout on\" <<<\"\$s\" && grep -q '^administrators: 1 of 5 without a lockout setting of their own' <<<\"\$s\" && grep -q '^administrators: 1 of 5 with the account lockout off, by choice of the operator' <<<\"\$s\""
vrai "optional: … l'exigence d'un ancien configure, avec la commande qui la lève" -- bash -c \
  "\"$I\" status /essai/sf-non.conf 2>&1 | grep -q '^administrators: 1 of 5 still have the second factor required, set by an earlier configure; configure does not lift it. To lift it from one: zmprov ma <administrator> zimbraFeatureTwoFactorAuthRequired FALSE'"
vrai "optional: … pas un mot « optional » ni « not enforced »" -- bash -c \
  "s=\$(\"$I\" status /essai/sf-non.conf 2>&1); ! grep -qi 'optional\\|not enforced' <<<\"\$s\""
n_a=$(wc -l < "$M/journal")
attendu "optional: configure allume le verrou de Zimbra et ôte le seuil 0" 0 \
  "^administrators: the password threshold of 0, set when the second factor was required, taken off 1 account\(s\): Zimbra's threshold applies$" -- \
  "$I" configure /essai/sf-non.conf
vrai "optional: … le verrou allumé sur le seul compte qui n'avait pas de réglage" -- bash -c \
  "r() { sed -n \"/^zimbraId: \$(printf '00000000-0000-4000-8000-%012d' \$1)\$/,/^\$/p\" $M/annuaire; }; r 21 | grep -qx 'zimbraPasswordLockoutEnabled: TRUE' && r 25 | grep -qx 'zimbraPasswordLockoutEnabled: FALSE'"
vrai "optional: … Required n'est posé sur aucun compte de plus : un seul reste, l'ancien" -- bash -c \
  "[ \$(grep -c '^zimbraFeatureTwoFactorAuthRequired: TRUE' $M/annuaire) = 1 ]"
vrai "optional: … le seuil 0 ôté du compte sans exigence, gardé sur l'ancien, le seuil 5 posé à la main intact" -- bash -c \
  "r() { sed -n \"/^zimbraId: \$(printf '00000000-0000-4000-8000-%012d' \$1)\$/,/^\$/p\" $M/annuaire; }; ! r 23 | grep -q '^zimbraPasswordLockoutMaxFailures' && r 22 | grep -qx 'zimbraPasswordLockoutMaxFailures: 0' && r 24 | grep -qx 'zimbraPasswordLockoutMaxFailures: 5'"
vrai "optional: … Available n'est posé nulle part : les deux seuls comptes qui l'avaient le gardent" -- bash -c \
  "[ \$(grep -c '^zimbraFeatureTwoFactorAuthAvailable: TRUE' $M/annuaire) = 1 ] && ! tail -n +$((n_a + 1)) $M/journal | grep '^zmprov ma ' | grep -q 'FeatureTwoFactorAuthAvailable\\|FeatureTwoFactorAuthRequired\\|TwoFactorAuthLockout'"
vrai "optional: … deux comptes réglés seulement, par zimbraId : le verrou du premier, le seuil du troisième" -- bash -c \
  "[ \"\$(tail -n +$((n_a + 1)) $M/journal | grep '^zmprov ma ' | wc -l)\" = 2 ] && tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma $(id_ 21) zimbraPasswordLockoutEnabled TRUE\$' && tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma $(id_ 23) zimbraPasswordLockoutMaxFailures'"
n_a=$(wc -l < "$M/journal")
attendu "optional: status après, plus d'ALERT, l'exigence d'avant dite" 0 "^administrators: 1 of 5 still have the second factor required" -- "$I" status /essai/sf-non.conf
vrai "optional: … le verrou : quatre l'ont, un coupé par choix, plus aucun sans réglage" -- bash -c \
  "s=\$(\"$I\" status /essai/sf-non.conf 2>&1); grep -q \"^administrators: 4 of 5 with Zimbra's account lockout on\" <<<\"\$s\" && ! grep -q 'without a lockout setting' <<<\"\$s\""
vrai "optional: … rejouer ne pose rien" -- bash -c \
  "( \"$I\" configure /essai/sf-non.conf > /dev/null 2>&1 ); ! tail -n +$((n_a + 1)) $M/journal | grep -q '^zmprov ma '"
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
attendu "optional: sans zcs-ng-2fa, check ne dit rien du second facteur" 0 "checks: ok" -- "$I" check /essai/sf-non.conf
vrai "optional: … aucune ALERT « second factor not enforced »" -- bash -c "! \"$I\" check /essai/sf-non.conf 2>&1 | grep -q 'second factor not enforced'"
vrai "optional: … ni status : pas un mot du module absent" -- bash -c \
  "s=\$(\"$I\" status /essai/sf-non.conf 2>&1); ! grep -q 'second factor not enforced\\|zcs-ng-2fa' <<<\"\$s\""
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
rm -f "$M/annuaire"
attendu "administrators: annuaire vide, rien à régler" 0 "^administrators: 0 account\(s\), each with: $POL_SAID$" -- \
  "$I" status /essai/ga4.conf

# FIREWALL=externe (docs/installeur.md, 'Firewall'): a firewall upstream declared. The table, its unit and its rules go
# as with non, on a line of their own; configure then says what the firewall upstream must do, at each pass. status says
# it again, reads no table, and is not at fault for its absence. FIREWALL=oui puts the table back.
sed 's|^FIREWALL=.*|FIREWALL=externe|' /essai/ga4.conf > /essai/externe.conf
EXTERNE="firewall: external (declared): upstream, close to the network tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 and udp 11211; open 7071 and 9071 to 192.0.2.0/24 2001:db8::/32 only"
attendu "configure, FIREWALL=externe : la table retirée, sur une ligne à elle" 0 "^firewall: removed \(FIREWALL=external\)$" -- \
  "$I" configure /essai/externe.conf
vrai "… plus de table, d'unité, de règles ni de drop-in de nftables.service" -- bash -c \
  "! nft list table inet fluid_ng > /dev/null 2>&1 && [ ! -e /etc/systemd/system/fluid-ng-pare-feu.service ] && [ ! -e /etc/fluid-ng/pare-feu.nft ] && [ ! -e $NFTD/fluid-ng-pare-feu.conf ]"
vrai "… ce que doit faire le pare-feu en amont, la ligne entière, dite par configure puis par son status" -- \
  test "$(section "configure, FIREWALL=externe : la table retirée" | grep -cxF -- "$EXTERNE")" = 2
vrai "… pas la ligne de FIREWALL=non" -- sans "configure, FIREWALL=externe : la table retirée" "removed (FIREWALL=no)"
attendu "configure, FIREWALL=externe rejoué : rien à retirer, la ligne redite" 0 "^firewall: external \(declared\): upstream" -- \
  "$I" configure /essai/externe.conf
vrai "… sans ligne de retrait" -- sans "configure, FIREWALL=externe rejoué" "firewall: removed"
attendu "status, FIREWALL=externe : la ligne déclarée, sans faute pour la table absente" 0 "^firewall: external \(declared\): upstream" -- \
  "$I" status /essai/externe.conf
vrai "… la table n'est pas lue : ni « absent », ni « en place »" -- bash -c \
  "s=\$(sed -n '/^== status, FIREWALL=externe/,/^== /p' $OUT/sorties.log) && [ -n \"\$s\" ] && ! grep -q 'firewall: missing\|firewall: in place' <<<\"\$s\""
# The table and its unit gone (FIREWALL=externe above), status with FIREWALL=oui: the table said absent, the unit said
# not enabled in the installer's words, and systemd's raw line on a unit it does not know not passed through (the fake
# systemctl prints it, as systemd does).
trace "status, FIREWALL=oui, ni table ni unité" -- "$I" status /essai/ga4.conf
vrai "… la table dite absente, l'unité dite pas activée" -- bash -c \
  "s=\$(sed -n '/^== status, FIREWALL=oui, ni table ni unité/,/^== /p' $OUT/sorties.log) && grep -q '^firewall: missing' <<<\"\$s\" && grep -q 'its unit (fluid-ng-pare-feu\.service) is not enabled' <<<\"\$s\""
vrai "… sans la ligne brute de systemd" -- sans "status, FIREWALL=oui, ni table ni unité" "Failed to get unit file state"
attendu "configure, FIREWALL=oui de nouveau : la table reposée" 0 \
  "^firewall: internal ports closed to the network, console open to 192\.0\.2\.0/24 2001:db8::/32$" -- "$I" configure /essai/ga4.conf
vrai "… chargée, avec son ExecStop qui tient une table absente et son drop-in de nftables.service" -- bash -c \
  "nft list table inet fluid_ng > /dev/null && grep -qxF \"ExecStop=/usr/sbin/nft 'add table inet fluid_ng; delete table inet fluid_ng'\" /etc/systemd/system/fluid-ng-pare-feu.service && [ \"\$(cat $NFTD/fluid-ng-pare-feu.conf)\" = \"\$1\" ]" _ "$NFTD_FW"

# FIREWALL missing, at a terminal: configure asks, oui or non. An answer it does not know, then « oui »: the
# answer written at the end of the file under a comment, after the newline the file lacked, its lines before it
# unchanged; asked twice in all, since the run under flock reads the line; configure goes on with it. Three answers it
# does not know, « externe » among them: refused, the file unchanged.
grep -v '^FIREWALL=' /essai/ga4.conf | head -c -1 > /essai/fw-question.conf; cp /essai/fw-question.conf /essai/fw-question.avant
attendu "FIREWALL absent, au terminal : configure demande, une réponse inconnue puis « oui »" 0 \
  "^FIREWALL=yes written at the end of /essai/fw-question\\.conf$" -- \
  env PTY_INVITE="[yes/no] " python3 -I /essai/pty.py peut-etre oui -- "$I" configure /essai/fw-question.conf
section "FIREWALL absent, au terminal : configure demande" > /tmp/zfq
vrai "… les trois valeurs, la réponse inconnue dite, deux questions en tout" -- bash -c \
  "grep -q '^  FIREWALL=external ' /tmp/zfq && grep -qxF 'FIREWALL: answer '\''peut-etre'\'' not understood: yes or no' /tmp/zfq && [ \$(grep -c '\[yes/no\]' /tmp/zfq) = 2 ]"
vrai "… le fichier : ses lignes d'avant, la fin de ligne qui manquait, le commentaire, puis FIREWALL=oui" -- \
  python3 -I -c 'import re, sys; a, b = (open(p, encoding="utf-8").read() for p in sys.argv[1:]); sys.exit(re.fullmatch(re.escape(a) + r"\n# Added by fluid-ng-installer on \d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC, answer typed at the terminal:\nFIREWALL=yes\n", b) is None)' \
  /essai/fw-question.avant /essai/fw-question.conf
vrai "… configure va jusqu'au bout avec : la table, posée juste avant, déjà à jour et pas retirée" -- \
  dit "FIREWALL absent, au terminal : configure demande" "firewall: already up to date"
grep -v '^FIREWALL=' /essai/ga4.conf > /essai/fw-trois.conf; cp /essai/fw-trois.conf /essai/fw-trois.avant
attendu "FIREWALL absent, au terminal : trois réponses inconnues, refus" 1 \
  "^ERROR: FIREWALL: answer 'externe' not understood, and it was the third: write FIREWALL=yes, no or external in /essai/fw-trois\\.conf, then rerun\\. Nothing has been changed$" -- \
  env PTY_INVITE="[yes/no] " python3 -I /essai/pty.py o "" externe -- "$I" configure /essai/fw-trois.conf
section "FIREWALL absent, au terminal : trois" > /tmp/zf3
vrai "… trois questions, le fichier inchangé" -- bash -c \
  "[ \$(grep -c '\[yes/no\]' /tmp/zf3) = 3 ] && cmp -s /essai/fw-trois.conf /essai/fw-trois.avant"

# apt-daily-upgrade masked by the administrator: it must stay so.
unite apt-daily-upgrade.timer "enabled inactive 1"
# The console joins MODULES, its package installed, the proxy's administration port closed (as on the VM, GA.4 to GA.5).
dpkg -i "$P"/admin/*.deb > "$OUT/dpkg-admin.log" 2>&1 || echo "paquet zcs-ng-admin factice : échec"
attendu "console avec FIREWALL=non : check refuse" 1 "the console \(zcs-ng-admin\) requires FIREWALL=yes, or FIREWALL=external if an upstream firewall reserves 7071 and 9071 for ADMIN_NETWORKS: its administration port \(9071\) also leads to Zimbra's administration console" -- \
  "$I" check /essai/sans-pare-feu.conf
attendu "console avec FIREWALL=externe : check ne refuse pas pour elle" 1 "^0$" -- \
  bash -c "\"$I\" check /essai/console-externe.conf 2>&1 | grep -c 'requires FIREWALL'"
attendu "console avec FIREWALL=non : prepare-upgrade refuse" 1 "requires FIREWALL=yes.*" -- "$I" prepare-upgrade /essai/sans-pare-feu.conf
n_pf=$(nb 'systemctl'); n_gen=$(nb 'zmproxyconfgen')
attendu "console avec FIREWALL=non : configure refuse, rien n'a été changé" 1 "requires FIREWALL=yes.*Nothing has been changed" -- \
  "$I" configure /essai/sans-pare-feu.conf
vrai "… ni état, ni réglage, ni proxy régénéré, et le pare-feu permanent est toujours là" -- bash -c \
  "[ ! -e $ST/etat ] && ! grep -q '^zimbraReverseProxyAdminEnabled: ' $M/attr.s.$FQDN && [ \$(grep -c systemctl $M/journal) = $n_pf ] && [ \$(grep -c zmproxyconfgen $M/journal) = $n_gen ] && nft list table inet fluid_ng > /dev/null"
touch "$M/gas-illisible"
attendu "serveurs illisibles : configure le dit, et va jusqu'au refus de la console" 1 "requires FIREWALL=yes.*Nothing has been changed" -- \
  "$I" configure /essai/sans-pare-feu.conf
vrai "… les serveurs illisibles dits d'abord" -- avant "serveurs illisibles : configure le dit" \
  "^directory servers unreadable \\(zmprov -l gas\\)" "requires FIREWALL=yes"
rm -f "$M/gas-illisible"
# The console without zcs-ng-2fa, neither in MODULES nor installed: it would open to no one, a refusal before anything.
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
attendu "console sans zcs-ng-2fa (ni dans MODULES, ni installé) : check refuse" 1 \
  "the console \(zcs-ng-admin\) with the administrators' second factor required \(ADMIN_SECOND_FACTOR=yes\) requires zcs-ng-2fa in MODULES: the second factor, which only zcs-ng-2fa provides on a FOSS Zimbra; without it, the console would open to nobody. Leave ADMIN_SECOND_FACTOR at no to install the console without it" -- \
  "$I" check /essai/ga5.conf
attendu "console sans zcs-ng-2fa : prepare-upgrade refuse" 1 "requires zcs-ng-2fa in MODULES" -- "$I" prepare-upgrade /essai/ga5.conf
n_pf=$(nb 'systemctl'); n_gen=$(nb 'zmproxyconfgen')
attendu "console sans zcs-ng-2fa : configure refuse, rien n'a été changé" 1 "requires zcs-ng-2fa in MODULES.*Nothing has been changed" -- \
  "$I" configure /essai/ga5.conf
vrai "… ni état, ni réglage, ni proxy régénéré" -- bash -c \
  "[ ! -e $ST/etat ] && ! grep -q '^zimbraReverseProxyAdminEnabled: ' $M/attr.s.$FQDN && [ \$(grep -c systemctl $M/journal) = $n_pf ] && [ \$(grep -c zmproxyconfgen $M/journal) = $n_gen ]"
sed 's|^ADMIN_SECOND_FACTOR=.*|ADMIN_SECOND_FACTOR=non|' /essai/ga5.conf > /essai/ga5-sf-non.conf
attendu "console sans zcs-ng-2fa, le second facteur facultatif : check ne refuse pas pour lui" 1 "^0$" -- \
  bash -c "\"$I\" check /essai/ga5-sf-non.conf 2>&1 | grep -c 'requires zcs-ng-2fa'"
attendu "console avec zcs-ng-2fa dans MODULES : check ne refuse pas pour elle" 1 "^0$" -- \
  bash -c "\"$I\" check /essai/console-2fa.conf 2>&1 | grep -c 'requires zcs-ng-2fa'"
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
attendu "console avec zcs-ng-2fa installé à la main, hors de MODULES : check ne refuse pas pour elle" 1 "^0$" -- \
  bash -c "\"$I\" check /essai/ga5.conf 2>&1 | grep -c 'requires zcs-ng-2fa'"
attendu "console avec ADMIN_NETWORKS vide : check le dit, sans refus" 0 "console: ADMIN_NETWORKS empty, the firewall closes 9071 to the network: the console will be reachable only from this server" -- \
  "$I" check /essai/console-locale.conf
attendu "GA.4 vers GA.5 : prepare-upgrade" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga5.conf
vrai "… la console sans son port d'administration est signalée dès check, sans refus, avec ce qui sera posé" -- grep -q \
  "console: the proxy's administration port is closed (zimbraReverseProxyAdminEnabled FALSE); configure will set it to TRUE" \
  <(section "GA.4 vers GA.5 : prepare-upgrade")
vrai "… une minuterie masquée par l'administrateur est notée masquée" -- \
  grep -qx 'APT_TIMERS=apt-daily.timer:enabled:active apt-daily-upgrade.timer:masked:inactive' "$ST/etat"
touch "$M/valeur-en-plus"
touch "$M/perte-compte"
attendu "upgrade : un compte en moins, refus" 1 "the survey after is not the one before" -- "$I" upgrade /essai/ga5.conf
vrai "… zimbra.service rendue au démarrage avant install.sh" -- bash -c \
  "[ ! -e $ZDROPIN ] && grep -qx 'zimbra.service: restored at boot' <(sed -n '/^== upgrade : un compte en moins/,/^== /p' $OUT/sorties.log)"
vrai "configure : zimbraReverseProxyAdminEnabled TRUE posé, le proxy régénéré et rechargé avant l'installation de la console" -- bash -c \
  "grep -q 'setting: zimbraReverseProxyAdminEnabled = TRUE' <(sed -n '/^== upgrade : un compte en moins/,/^== /p' $OUT/sorties.log) && grep -qx 'zimbraReverseProxyAdminEnabled: TRUE' $M/attr.s.$FQDN && g=\$(grep -n '^zmproxyconfgen' $M/journal | tail -n 1 | cut -d: -f1) && r=\$(grep -n '^zmproxyctl reload' $M/journal | tail -n 1 | cut -d: -f1) && a=\$(grep -n '^zcs-ng-admin-config install' $M/journal | tail -n 1 | cut -d: -f1) && [ \"\$g\" -lt \"\$r\" ] && [ \"\$r\" -lt \"\$a\" ]"
vrai "écart de relevé : état failed-check, fermeture totale" -- bash -c \
  "[ '$(etat)' = failed-check ] && ! nft list table inet fluid_ng_maintenance | grep -q saddr && grep -q 'zimbraAccount=2' $(passage)/releve.ecart"
attendu "reprise sans correction : refus encore" 1 "the survey after" -- "$I" upgrade /essai/ga5.conf
rm -f "$M/perte-compte"; monde ldap.zimbraAccount 3
attendu "reprise après correction" 0 "Upgrade done" -- "$I" upgrade /essai/ga5.conf
vrai "… reprise d'failed-check, après install.sh : le drop-in de zimbra.service ni reposé ni levé" -- bash -c \
  "[ ! -e $ZDROPIN ] && ! grep -q '^zimbra\.service: \(skipped at boot until\|restored\)' <(sed -n '/^== reprise après correction/,/^== /p' $OUT/sorties.log)"
vrai "status : le proxy écoute sur 9071, le pare-feu l'ouvre à ADMIN_NETWORKS (IPv4 et IPv6) et le ferme aux autres" -- bash -c \
  "grep -q 'console: the proxy listens on 9071' <(sed -n '/^== reprise après correction/,/^== /p' $OUT/sorties.log) && nft list table inet fluid_ng > /tmp/pf && grep -q 'ip saddr 192.0.2.0/24 tcp dport { 7071, 9071 } accept' /tmp/pf && grep -q 'ip6 saddr 2001:db8::/32 tcp dport { 7071, 9071 } accept' /tmp/pf && grep -Eq 'tcp dport \{ 389, 636, 3306, 3310, 7000-8999, 9071, .*drop' /tmp/pf"
vrai "une valeur de plus dans un attribut à plusieurs valeurs : un ensemble changé" -- bash -c \
  "sed -n '/^== reprise après correction/,/^== /p' $OUT/sorties.log | grep -q 'attributes: 1 set(s) changed'"
rm -f "$M/valeur-en-plus"
vrai "MODULES=zcs-ng-essai : pas d'alerte, et configure rejoue son install après la mise à jour" -- bash -c \
  "! sed -n '/^== GA.4 vers GA.5 : prepare-upgrade/,/^== /p' $OUT/sorties.log | grep -q 'ALERT module' && grep -q 'zcs-ng-essai-config install' $M/journal"
vrai "configure : la console installée avant zcs-ng-essai, que MODULES nomme avant elle" -- bash -c \
  "a=\$(grep -n '^zcs-ng-admin-config install' $M/journal | tail -n 1 | cut -d: -f1); e=\$(grep -n '^zcs-ng-essai-config install' $M/journal | tail -n 1 | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$e\" ] && [ \"\$a\" -lt \"\$e\" ] && grep -qx 'MODULES=zcs-ng-essai zcs-ng-admin' /essai/ga5.conf"
attendu "reopen" 0 "reopened" -- "$I" reopen /essai/ga5.conf
vrai "GA pin: réécrit par upgrade aux versions de la GA.5, la liste avec lui" -- bash -c \
  "[ \$(grep -cx 'Pin: version 10.1.21.GA.5.UBUNTU22.64+zcsng1' $GA_PIN) = 11 ] && ! grep -q 'GA.4' $GA_PIN && grep -qx 'zimbra-core 10.1.21.GA.5.UBUNTU22.64+zcsng1' $GA_LIST"
vrai "reopen : apt-daily relancée, apt-daily-upgrade toujours masquée comme l'administrateur l'avait laissée" -- \
  test "$(unites)" = "enabled active 0|enabled inactive 1"
# The console with FIREWALL=externe, on the server the upgrade left (console installed, 9071 open): configure accepts it
# and installs it again, the table removed; its status sees 9071 and says the declared line. FIREWALL=oui puts the table
# back, with the console's rule.
n_c=$(wc -l < "$M/journal")
attendu "console avec FIREWALL=externe : configure l'accepte, la table retirée" 0 "^firewall: removed \(FIREWALL=external\)$" -- \
  "$I" configure /essai/console-externe.conf
vrai "… la console installée de nouveau, plus de table" -- bash -c \
  "tail -n +$((n_c + 1)) $M/journal | grep -q '^zcs-ng-admin-config install' && ! nft list table inet fluid_ng > /dev/null 2>&1"
vrai "… son status : 9071 en écoute, la ligne déclarée, sans refus" -- bash -c \
  "s=\$(sed -n '/^== console avec FIREWALL=externe : configure/,/^== /p' $OUT/sorties.log) && grep -q 'console: the proxy listens on 9071' <<<\"\$s\" && grep -q \"^firewall: external (declared): upstream, .*; open 7071 and 9071 to 192.0.2.0/24 2001:db8::/32 only\$\" <<<\"\$s\" && ! grep -q 'requires FIREWALL' <<<\"\$s\""
attendu "console : FIREWALL=oui de nouveau, la table reposée" 0 "^firewall: internal ports closed to the network, console open to" -- \
  "$I" configure /essai/ga5.conf
vrai "… avec la règle de la console" -- bash -c \
  "nft list table inet fluid_ng | grep -q 'ip saddr 192.0.2.0/24 tcp dport { 7071, 9071 } accept'"

# The console open to the whole network (docs/installeur.md, 'Console open to the network'), on the server the upgrade
# left (console installed, zcs-ng-2fa installed by hand): OPEN_CONSOLE read in English or French, refused without the
# console, without zcs-ng-2fa, with FIREWALL=non. Then 9071 open to all by a rule without address, before the one that
# drops, 7071 left to ADMIN_NETWORKS; an ALERT that counts the administrators not enrolled, in check, configure and
# status; status at fault for the rule missing, for zcs-ng-2fa stopped, for a preauthentication key, for an
# administrator without the second factor required. 9071 opened to all at the end of configure alone, once its
# protections hold (zcs-ng-2fa running, every administrator with the second factor required, read from LDAP, the
# console's bounds as written): held to ADMIN_NETWORKS before, so that a configure stopped half way (nginx -t refusing)
# leaves it closed; open while one is missing, closed at the start, opened again at the end once it is there.
# FIREWALL=externe says it upstream. A /0 in ADMIN_NETWORKS: its own ALERT.
{ cat /essai/ga5.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte.conf
{ cat /essai/ga5.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=tout'; } > /essai/ouverte-tout.conf
{ cat /essai/ga5.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=oui'; } > /essai/ouverte-oui.conf
{ cat /essai/ga4.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte-sans-console.conf
{ cat /essai/sans-pare-feu.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=all'; } > /essai/ouverte-sans-pare-feu.conf
{ cat /essai/console-externe.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte-externe.conf
{ cat /essai/console-2fa.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte-2fa.conf
{ cat /essai/console-locale.conf; echo 'ADMIN_SECOND_FACTOR=yes'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte-locale.conf
sed 's|^ADMIN_NETWORKS=.*|ADMIN_NETWORKS=0.0.0.0/0 2001:db8::/32|' /essai/ga5.conf > /essai/tous.conf
OUVERTE="ALERT console: 9071 open to the whole network (OPEN_CONSOLE=ngadmin), for /ngadmin/ only, Zimbra's administration console reserved for ADMIN_NETWORKS; the administrators' second factor is the only barrier;"
monde 2fa 0
cat > "$M/annuaire" <<EOF
dn: uid=admin,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 21)
zimbraIsAdminAccount: TRUE
zimbraFeatureTwoFactorAuthAvailable: TRUE
zimbraFeatureTwoFactorAuthRequired: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 0
zimbraTwoFactorAuthLockoutMaxFailures: 10
zimbraTwoFactorAuthEnabled: TRUE
zimbraTwoFactorAuthSecret: SECRET-ESSAI-21

dn: uid=domaine,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 22)
zimbraIsDomainAdminAccount: TRUE
zimbraFeatureTwoFactorAuthAvailable: TRUE
zimbraFeatureTwoFactorAuthRequired: TRUE
zimbraPasswordLockoutEnabled: TRUE
zimbraPasswordLockoutMaxFailures: 0
zimbraTwoFactorAuthLockoutMaxFailures: 10
EOF
chmod 666 "$M/annuaire"; cp "$M/annuaire" "$OUT/annuaire.ouverte"
attendu "console ouverte : une valeur inconnue, refusée à la lecture" 1 \
  "^ERROR: OPEN_CONSOLE: no, ngadmin or all \(non, ngadmin, tout are read too\), not 'oui'$" -- "$I" check /essai/ouverte-oui.conf
attendu "console ouverte sans la console dans MODULES : check refuse" 1 \
  "^OPEN_CONSOLE=ngadmin opens the console's port \(zcs-ng-admin\) to the network, and it is not in MODULES$" -- \
  "$I" check /essai/ouverte-sans-console.conf
n_pf=$(nb 'systemctl'); cp /etc/fluid-ng/pare-feu.nft "$OUT/pare-feu.nft.ouverte"
attendu "console ouverte sans la console : configure refuse, rien n'a été changé" 1 \
  "and it is not in MODULES\. Nothing has been changed$" -- "$I" configure /essai/ouverte-sans-console.conf
vrai "… ni systemctl, ni règles réécrites" -- bash -c \
  "[ \$(grep -c systemctl $M/journal) = $n_pf ] && cmp -s /etc/fluid-ng/pare-feu.nft $OUT/pare-feu.nft.ouverte"
attendu "console ouverte avec FIREWALL=non : check refuse" 1 \
  "^OPEN_CONSOLE=all requires FIREWALL=yes, or external: only a firewall keeps 7071 and Zimbra's internal ports closed to the network when 9071 opens to everyone$" -- \
  "$I" check /essai/ouverte-sans-pare-feu.conf
attendu "console ouverte avec FIREWALL=non : prepare-upgrade refuse" 1 "^OPEN_CONSOLE=all requires FIREWALL=yes" -- \
  "$I" prepare-upgrade /essai/ouverte-sans-pare-feu.conf
vrai "… sans état de mise à jour" -- test ! -e "$ST/etat"
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
attendu "console ouverte, le second facteur exigé (ADMIN_SECOND_FACTOR=yes), sans zcs-ng-2fa : check refuse" 1 \
  "the administrators' second factor required \(ADMIN_SECOND_FACTOR=yes\) requires zcs-ng-2fa in MODULES" -- \
  "$I" check /essai/ouverte.conf
# OPEN_CONSOLE no longer requires the second factor: the password and Zimbra's lockout stand in front of 9071.
{ grep -v '^ADMIN_SECOND_FACTOR=' /essai/ga5.conf; echo 'ADMIN_SECOND_FACTOR=no'; echo 'OPEN_CONSOLE=ngadmin'; } > /essai/ouverte-mdp.conf
attendu "console ouverte, sans le second facteur et sans zcs-ng-2fa : check l'admet, l'ALERT dit le mot de passe et le verrou" 0 \
  "^ALERT console: 9071 open to the whole network \(OPEN_CONSOLE=ngadmin\), for /ngadmin/ only, Zimbra's administration console reserved for ADMIN_NETWORKS; the administrators' password is the barrier, with Zimbra's lockout after ten wrong ones$" -- \
  "$I" check /essai/ouverte-mdp.conf
vrai "… sans refus du second facteur" -- sans "console ouverte, sans le second facteur et sans zcs-ng-2fa" "requires zcs-ng-2fa"
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
attendu "console ouverte : check l'admet, avec l'ALERT qui compte les non enrôlés" 0 \
  "^ALERT console: 9071 open to the whole network \(OPEN_CONSOLE=ngadmin\), for /ngadmin/ only, Zimbra's administration console reserved for ADMIN_NETWORKS; the administrators' second factor is the only barrier; 1 administrator\(s\) of 2 without an enrolled second factor: until then, anyone with their password can enrol it in their place$" -- \
  "$I" check /essai/ouverte.conf
vrai "… sans l'ALERT d'un /0" -- sans "console ouverte : check l'admet" "ALERT ADMIN_NETWORKS"
attendu "console ouverte, ADMIN_NETWORKS vide : check ne dit pas la console joignable du seul serveur" 0 "^ALERT console: 9071 open" -- \
  "$I" check /essai/ouverte-locale.conf
vrai "… sans la ligne d'ADMIN_NETWORKS vide" -- sans "console ouverte, ADMIN_NETWORKS vide" "ADMIN_NETWORKS empty, the firewall closes 9071"
HELD="^firewall: internal ports closed to the network, console open to 192\.0\.2\.0/24 2001:db8::/32; 9071 kept closed to the rest of the network until its protections are verified \(OPEN_CONSOLE=ngadmin\)$"
OPENED="^firewall: internal ports closed to the network, 9071 open to everyone \(OPEN_CONSOLE=ngadmin\), 7071 to 192\.0\.2\.0/24 2001:db8::/32 only$"
# The chain loaded without the rule that opens 9071 to all; with the one of ADMIN_NETWORKS.
sans_9071() {
  local t; t=$(nft list chain inet fluid_ng input) && ! grep -q '^[[:space:]]*tcp dport 9071 accept$' <<<"$t" \
    && grep -q 'ip saddr 192.0.2.0/24 tcp dport { 7071, 9071 } accept' <<<"$t"
}
touch "$M/nginx-refus"
attendu "console ouverte : nginx -t refuse le premier ngadmin, configure s'arrête" 1 \
  "nginx refuses the configuration, nothing has been reloaded; console rate limit: .* put back as before" -- \
  "$I" configure /essai/ouverte.conf
rm -f "$M/nginx-refus"
vrai "… 9071 gardé fermé au début : pas de règle sans adresse dans la table chargée, ADMIN_NETWORKS garde la sienne" -- sans_9071
vrai "… ni ALERT de console ouverte" -- sans "console ouverte : nginx -t refuse le premier" "ALERT console: 9071 open"
attendu "console ouverte : configure ouvre 9071 à tous, 7071 toujours à ADMIN_NETWORKS" 0 \
  "^firewall: internal ports closed to the network, 9071 open to everyone \(OPEN_CONSOLE=ngadmin\), 7071 to 192\.0\.2\.0/24 2001:db8::/32 only$" -- \
  "$I" configure /essai/ouverte.conf
vrai "… la règle sans adresse après celles d'ADMIN_NETWORKS, avant celle qui jette ; aucune pour 7071 sans adresse" -- bash -c \
  "t=\$(nft list chain inet fluid_ng input) && a=\$(grep -n '^[[:space:]]*tcp dport 9071 accept\$' <<<\"\$t\" | cut -d: -f1) && s=\$(grep -n 'ip6 saddr 2001:db8::/32 tcp dport { 7071, 9071 } accept' <<<\"\$t\" | cut -d: -f1) && d=\$(grep -n 'tcp dport { 389, .* drop' <<<\"\$t\" | cut -d: -f1) && grep -q 'ip saddr 192.0.2.0/24 tcp dport { 7071, 9071 } accept' <<<\"\$t\" && [ -n \"\$a\" ] && [ -n \"\$s\" ] && [ -n \"\$d\" ] && [ \"\$s\" -lt \"\$a\" ] && [ \"\$a\" -lt \"\$d\" ] && ! grep -Eq '^[[:space:]]*tcp dport (\\{ )?7071' <<<\"\$t\""
# The table the cases before loaded (without OPEN_CONSOLE, then the configure nginx refused) is already the held one:
# the firewall step has nothing to change and says so; sans_9071 above checked that 9071 was held at the start.
vrai "… dans l'ordre : le pare-feu déjà à la forme gardée, le débit borné, puis 9071 ouvert, puis l'ALERT" -- \
  avant "console ouverte : configure ouvre" "^firewall: already up to date$" "^setting: console rate limit bounded per address" "$OPENED" \
  "^ALERT console: 9071 open to the whole network"
vrai "… l'ALERT une fois avant le status que configure joue en dernier" -- \
  test "$(section "console ouverte : configure ouvre" | sed '/^services: /,$d' | grep -c '^ALERT console: 9071 open to the whole network')" = 1
attendu "console ouverte : configure rejoué, déjà à jour" 0 "^firewall: already up to date$" -- "$I" configure /essai/ouverte.conf
attendu "console ouverte : status sans faute, l'ALERT redite" 0 \
  "^ALERT console: 9071 open to the whole network \(OPEN_CONSOLE=ngadmin\), for /ngadmin/ only, .* 1 administrator\(s\) of 2 without an enrolled second factor" -- \
  "$I" status /essai/ouverte.conf
vrai "… la table en place, telle qu'écrite" -- dit "console ouverte : status sans faute" "firewall: in place"
attendu "console ouverte : tout, lu all" 0 \
  "^ALERT console: 9071 open to the whole network \(OPEN_CONSOLE=all\), Zimbra's administration console included; " -- \
  "$I" check /essai/ouverte-tout.conf
t=$(nft -a list chain inet fluid_ng input)
h=$(sed -n 's/^[[:space:]]*tcp dport 9071 accept # handle \([0-9][0-9]*\)$/\1/p' <<<"$t")
vrai "console ouverte : la règle de 9071 retirée par son numéro" -- nft delete rule inet fluid_ng input handle "${h:-0}"
attendu "console ouverte : status, la règle de 9071 absente, en défaut" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: the rule that opens 9071 to everyone is missing, on [0-9]+ lines\)" -- \
  "$I" status /essai/ouverte.conf
# status says 9071 as the loaded table has it: here, every protection there and the rule gone.
vrai "… l'ALERT dit 9071 ouvert seulement à ADMIN_NETWORKS, ses protections là" -- \
  avant "console ouverte : status, la règle de 9071 absente" \
  "^ALERT console: 9071 open to ADMIN_NETWORKS only \(OPEN_CONSOLE=ngadmin\): its protections are there, but the rule that opens it to the whole network is not loaded; '.* configure .*' sets it$"
vrai "… sans dire 9071 ouvert à tout le réseau" -- \
  sans "console ouverte : status, la règle de 9071 absente" "ALERT console: 9071 open to the whole network"
attendu "console ouverte : configure la remet, à la fin" 0 "$OPENED" -- "$I" configure /essai/ouverte.conf
vrai "… la règle absente au début : 9071 gardé fermé d'abord, puis ouvert" -- \
  avant "console ouverte : configure la remet, à la fin" "$HELD" "$OPENED"
t=$(nft -a list chain inet fluid_ng input)
h=$(sed -n 's/^.*tcp dport { 389, .* drop # handle \([0-9][0-9]*\)$/\1/p' <<<"$t")
vrai "console ouverte : la règle des ports internes retirée par son numéro" -- nft delete rule inet fluid_ng input handle "${h:-0}"
attendu "console ouverte : status, la règle des ports internes absente, en défaut" 1 \
  "^firewall: the loaded table differs from the written rules \(ten reads, the first: no rule drops the internal ports, on [0-9]+ lines\)" -- \
  "$I" status /essai/ouverte.conf
attendu "console ouverte : configure la remet aussi" 0 \
  "^firewall: loaded table differs from the written rules \(no rule drops the internal ports\), reloaded$" -- \
  "$I" configure /essai/ouverte.conf
vrai "console ouverte : la table du pare-feu retirée" -- nft delete table inet fluid_ng
attendu "console ouverte : status, la table absente, l'ALERT le dit" 1 \
  "^ALERT console: table inet fluid_ng not loaded: the opening of 9071 to the whole network \(OPEN_CONSOLE=ngadmin\) is not in it; '.* configure .*' sets it, its protections verified$" -- \
  "$I" status /essai/ouverte.conf
vrai "… sans dire 9071 ouvert à tout le réseau" -- \
  sans "console ouverte : status, la table absente" "ALERT console: 9071 open to the whole network"
attendu "console ouverte : configure repose la table, 9071 gardé fermé puis ouvert" 0 "$OPENED" -- \
  "$I" configure /essai/ouverte.conf
vrai "… dans cet ordre" -- avant "console ouverte : configure repose la table" "$HELD" "$OPENED"
monde 2fa 1
attendu "console ouverte : status, zcs-ng-2fa pas en marche, en défaut" 1 \
  "^ALERT console open: zcs-ng-2fa is not running \(/usr/sbin/zcs-ng-2fa-config status\): without the extension, the password alone opens Zimbra's administration console, to the whole network$" -- \
  "$I" status /essai/ouverte.conf
monde 2fa 0
cat >> "$M/annuaire" <<EOF

dn: dc=essai,dc=lan
objectClass: zimbraDomain
zimbraPreAuthKey: CLE-ESSAI-PREAUTH
EOF
# ngadmin: still a fault, its reason the reserve of 9071 (/service/preauth answered 403 outside ADMIN_NETWORKS); all:
# 9071 leads there from the whole network.
attendu "console ouverte : status, un domaine avec une clé de préauthentification, en défaut" 1 \
  "^ALERT console open: 1 domain\(s\) with a preauthentication key \(zimbraPreAuthKey\): it gives an administrator token without the password\. Outside ADMIN_NETWORKS, 9071 answers /service/preauth with a 403 \(OPEN_CONSOLE=ngadmin\): it passes only from ADMIN_NETWORKS, as long as this reserve holds\. Remove it \(zmprov md <domain> zimbraPreAuthKey ''\)$" -- \
  "$I" status /essai/ouverte.conf
vrai "… sans dire 9071 ouvert à tout le réseau pour elle" -- sans "console ouverte : status, un domaine avec une clé" "through 9071 open to the whole network"
attendu "console ouverte : status sous all, la même clé, en défaut" 1 \
  "^ALERT console open: 1 domain\(s\) with a preauthentication key \(zimbraPreAuthKey\): it gives an administrator token without the password, through 9071 open to the whole network\. Remove it \(zmprov md <domain> zimbraPreAuthKey ''\) or close the console \(OPEN_CONSOLE=no\)$" -- \
  "$I" status /essai/ouverte-tout.conf
vrai "… la clé ni demandée à LDAP ni dite" -- bash -c "! grep -q 'secret demandé' $M/journal && ! grep -q 'CLE-ESSAI-PREAUTH' $OUT/sorties.log"
cat "$OUT/annuaire.ouverte" > "$M/annuaire"
cat >> "$M/annuaire" <<EOF

dn: uid=nouveau-r0,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 23)
zimbraIsAdminAccount: TRUE
EOF
attendu "console ouverte : status, un administrateur sans « second facteur exigé », en défaut" 1 \
  "^ALERT administrators: 1 of 3 without '$POL_SAID'" -- "$I" status /essai/ouverte.conf
vrai "… l'ALERT console compte deux non enrôlés sur trois" -- dit "console ouverte : status, un administrateur sans" \
  "$OUVERTE 2 administrator(s) of 3 without an enrolled second factor: until then, anyone with their password can enrol it in their place"
attendu "console ouverte : configure pose le second facteur exigé" 0 "^administrators: 1 account\(s\) set: $POL_SAID$" -- \
  "$I" configure /essai/ouverte.conf
vrai "… 9071 refermé au début, l'administrateur sans lui, puis rouvert à la fin" -- \
  avant "console ouverte : configure pose le second facteur" \
  "^ALERT console: 9071 was open to the whole network while 1 administrator\(s\) without '$POL_SAID': closed to the network again, except from ADMIN_NETWORKS; configure opens it again at the end, its protections verified$" \
  "$HELD" "^administrators: 1 account\(s\) set" "$OPENED" "^ALERT console: 9071 open to the whole network"
attendu "console ouverte : status sans faute, le second facteur exigé posé" 0 "^administrators: 3 account\(s\), each with: $POL_SAID$" -- \
  "$I" status /essai/ouverte.conf
# 9071 held while zcs-ng-2fa does not run: opened by the same configure once its install makes it run (2fa-reparable);
# still not running, held, an ALERT, and status at fault.
monde 2fa 1; touch "$M/2fa-reparable"
attendu "console ouverte, zcs-ng-2fa arrêté puis installé : 9071 gardé fermé, puis ouvert" 0 "$HELD" -- \
  "$I" configure /essai/ouverte-2fa.conf
vrai "… 9071, ouvert avant, refermé au début, et dit" -- dit "console ouverte, zcs-ng-2fa arrêté puis installé" \
  "ALERT console: 9071 was open to the whole network while zcs-ng-2fa is not running (/usr/sbin/zcs-ng-2fa-config status): closed to the network again, except from ADMIN_NETWORKS; configure opens it again at the end, its protections verified"
vrai "… dans l'ordre : refermé, gardé, zcs-ng-2fa installé, ouvert, l'ALERT" -- \
  avant "console ouverte, zcs-ng-2fa arrêté puis installé" "^ALERT console: 9071 was open" "$HELD" \
  "^module zcs-ng-2fa: installed$" "^firewall: internal ports closed to the network, 9071 open to everyone \(OPEN_CONSOLE=ngadmin\)" \
  "^ALERT console: 9071 open"
vrai "… la règle de 9071 chargée" -- bash -c "t=\$(nft list chain inet fluid_ng input) && grep -q '^[[:space:]]*tcp dport 9071 accept\$' <<<\"\$t\""
monde 2fa 1
# configure runs status last: at fault here, and its code with it.
attendu "console ouverte, zcs-ng-2fa toujours arrêté : 9071 reste fermé, une ALERT, le status de configure en défaut" 1 \
  "^ALERT console: zcs-ng-2fa is not running \(/usr/sbin/zcs-ng-2fa-config status\): 9071 closed to the network, except from ADMIN_NETWORKS \(OPEN_CONSOLE=ngadmin\); '.* configure .*' will open it, this settled$" -- \
  "$I" configure /essai/ouverte.conf
vrai "… la règle de 9071 retirée" -- bash -c \
  "t=\$(nft list chain inet fluid_ng input) && ! grep -q '^[[:space:]]*tcp dport 9071 accept\$' <<<\"\$t\""
vrai "… et pas d'ALERT de console ouverte avant son status" -- \
  sans_avant_status "console ouverte, zcs-ng-2fa toujours arrêté" "ALERT console: 9071 open"
# The status that configure runs last, then status alone: 9071 held, said with what is missing, never open to all.
HELD_2FA="^ALERT console: 9071 kept closed to the network, except from ADMIN_NETWORKS \(OPEN_CONSOLE=ngadmin\): zcs-ng-2fa is not running \(/usr/sbin/zcs-ng-2fa-config status\); '.* configure .*' will open it, this settled$"
vrai "… son status dit 9071 tenu fermé, et pourquoi" -- bash -c \
  "s=\$(sed -n '/^== console ouverte, zcs-ng-2fa toujours arrêté/,/^== /p' $OUT/sorties.log | sed -n '/^services: /,\$p') && grep -qE -- \"\$1\" <<<\"\$s\" && ! grep -q '^ALERT console: 9071 open' <<<\"\$s\"" _ "$HELD_2FA"
# The fault of zcs-ng-2fa, said where 9071 leads as the table has it: from ADMIN_NETWORKS, never the whole network.
DFA_HELD="^ALERT console open: zcs-ng-2fa is not running \(/usr/sbin/zcs-ng-2fa-config status\): without the extension, the password alone opens Zimbra's administration console, from ADMIN_NETWORKS; 9071 kept closed to the rest of the network$"
vrai "… son status dit le mot de passe seul depuis ADMIN_NETWORKS, pas à tout le réseau" -- bash -c \
  "s=\$(sed -n '/^== console ouverte, zcs-ng-2fa toujours arrêté/,/^== /p' $OUT/sorties.log | sed -n '/^services: /,\$p') && grep -qE -- \"\$1\" <<<\"\$s\" && ! grep -q '^ALERT console open: .*to the whole network' <<<\"\$s\"" _ "$DFA_HELD"
attendu "… status is failing : la table n'est pas celle des réponses" 1 \
  "^firewall: /etc/fluid-ng/pare-feu\.nft does not have the rules the answers give" -- "$I" status /essai/ouverte.conf
vrai "… status dit 9071 tenu fermé, avec la protection qui manque" -- \
  avant "… status is failing : la table n'est pas celle des réponses" "$HELD_2FA"
vrai "… sans dire 9071 ouvert à tout le réseau" -- \
  sans "… status is failing : la table n'est pas celle des réponses" "ALERT console: 9071 open to the whole network"
vrai "… le mot de passe seul depuis ADMIN_NETWORKS" -- \
  avant "… status is failing : la table n'est pas celle des réponses" "$DFA_HELD"
vrai "… jamais à tout le réseau" -- \
  sans "… status is failing : la table n'est pas celle des réponses" "console, to the whole network"
monde 2fa 0; touch "$M/ldap-admins-illisible"
attendu "console ouverte, administrateurs illisibles : 9071 reste fermé, une ALERT, le status de configure en défaut" 1 \
  "^ALERT console: administrators not read, LDAP unreadable: 9071 closed to the network, except from ADMIN_NETWORKS \(OPEN_CONSOLE=ngadmin\); '.* configure .*' will open it, this settled$" -- \
  "$I" configure /essai/ouverte.conf
rm -f "$M/ldap-admins-illisible"
vrai "… la règle sans adresse absente de la table chargée" -- sans_9071
vrai "… ni ALERT de console ouverte avant son status" -- \
  sans_avant_status "console ouverte, administrateurs illisibles" "ALERT console: 9071 open"
attendu "console ouverte, zcs-ng-2fa en marche de nouveau : configure ouvre 9071" 0 \
  "^firewall: internal ports closed to the network, 9071 open to everyone \(OPEN_CONSOLE=ngadmin\)" -- "$I" configure /essai/ouverte.conf
attendu "console ouverte, FIREWALL=externe : 9071 à ouvrir à tous en amont, 7071 à ADMIN_NETWORKS" 0 \
  "^firewall: external \(declared\): upstream, close to the network tcp .* and udp 11211; open 9071 to everyone \(OPEN_CONSOLE=ngadmin\); open 7071 to 192\.0\.2\.0/24 2001:db8::/32 only$" -- \
  "$I" configure /essai/ouverte-externe.conf
vrai "… avec l'ALERT" -- grep -q '^ALERT console: 9071 open to the whole network' <(section "console ouverte, FIREWALL=externe")
vrai "… la table retirée" -- bash -c "! nft list table inet fluid_ng > /dev/null 2>&1"
attendu "console refermée : status, la règle de 9071 en trop, en défaut" 1 "extra rule: tcp dport 9071 accept" -- \
  bash -c "\"$I\" configure /essai/ouverte.conf > /dev/null && \"$I\" status /essai/ga5.conf"
vrai "… le fichier des règles aussi" -- grep -q "pare-feu.nft does not have the rules the answers give" <(section "console refermée : status")
attendu "console refermée : configure retire la règle" 0 \
  "^firewall: internal ports closed to the network, console open to 192\.0\.2\.0/24 2001:db8::/32$" -- "$I" configure /essai/ga5.conf
vrai "… plus de 9071 ouvert à tous" -- bash -c \
  "t=\$(nft list chain inet fluid_ng input) && ! grep -q '^[[:space:]]*tcp dport 9071 accept\$' <<<\"\$t\""
vrai "… ni d'ALERT console" -- sans "console refermée : configure" "ALERT console"
cat >> "$M/annuaire" <<EOF

dn: uid=ferme,ou=people,dc=essai,dc=lan
objectClass: zimbraAccount
zimbraId: $(id_ 24)
zimbraIsAdminAccount: TRUE
EOF
attendu "console fermée : un administrateur sans « second facteur exigé », une ALERT, sans faute" 0 \
  "^ALERT administrators: 1 of 4 without '$POL_SAID'" -- "$I" status /essai/ga5.conf
vrai "… ni ALERT console" -- sans "console fermée : un administrateur" "ALERT console"
attendu "ADMIN_NETWORKS avec un /0 : check l'admet, avec son ALERT" 0 \
  "^ALERT ADMIN_NETWORKS: 0\.0\.0\.0/0 lets the whole network in on 7071, Zimbra's administration console directly, and on 9071; and, during an upgrade, on every port of Zimbra, 25 included\. To open the console alone, OPEN_CONSOLE \(docs/installeur\.md, 'Console open to the network'\)$" -- \
  "$I" check /essai/tous.conf
attendu "ADMIN_NETWORKS avec un /0 : configure aussi" 0 "^ALERT ADMIN_NETWORKS: 0\.0\.0\.0/0 lets the whole network in" -- "$I" configure /essai/tous.conf
attendu "ADMIN_NETWORKS avec un /0 : status aussi, sans faute" 0 "^ALERT ADMIN_NETWORKS: 0\.0\.0\.0/0 lets the whole network in" -- "$I" status /essai/tous.conf
attendu "ADMIN_NETWORKS restreint de nouveau : la table reposée" 0 \
  "^firewall: internal ports closed to the network, console open to 192\.0\.2\.0/24 2001:db8::/32$" -- "$I" configure /essai/ga5.conf
vrai "… sans l'ALERT" -- sans "ADMIN_NETWORKS restreint de nouveau" "ALERT ADMIN_NETWORKS"
rm -f "$M/annuaire"

# The console's bounds at the proxy (docs/installeur.md, 'Console rate limit'): two files of nginx.d, written with the
# console, removed without it; nginx -t refusing them puts back what was there. A fault of status with OPEN_CONSOLE only.
LG=/etc/zcs-ng/nginx.d/zcs-ng-console.global.conf; LA=/etc/zcs-ng/nginx.d/zcs-ng-console.admin.conf
BORNE="9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429"
vrai "console rate limit: posé par le configure de la mise à jour qui a ajouté la console" -- \
  dit "upgrade : un compte en moins" "setting: console rate limit bounded per address ($BORNE)"
vrai "… les zones, sur l'adresse du client, dans le bloc http ; root, 0644" -- bash -c \
  "grep -qx 'limit_req_zone \$zcsng_client_addr zone=fluidng_admin:10m rate=10r/s;' $LG && grep -qx 'limit_conn_zone \$zcsng_client_addr zone=fluidng_admin_conn:10m;' $LG && [ \"\$(stat -c %a:%U:%G $LG $LA | sort -u)\" = 644:root:root ]"
vrai "… les bornes, dans les blocs du port d'administration" -- bash -c \
  "grep -qx 'limit_req zone=fluidng_admin burst=300 nodelay;' $LA && grep -qx 'limit_req_status 429;' $LA && grep -qx 'limit_conn fluidng_admin_conn 100;' $LA && grep -qx 'limit_conn_status 429;' $LA"
attendu "console rate limit: status le dit" 0 \
  "^console: rate limit bounded per address \(9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429\)$" -- \
  "$I" status /essai/ga5.conf
attendu "console rate limit: configure rejoué, rien d'écrit" 0 "" -- "$I" configure /essai/ga5.conf
vrai "… et ne le dit pas" -- sans "console rate limit: configure rejoué" "setting: console rate limit"
echo 'limit_conn fluidng_admin_conn 1000;' >> "$LA"
attendu "débit de la console retouché à la main : une ALERT, sans faute, la console fermée" 0 \
  "^ALERT console: the rate limit of 9071 is not bounded as the installer writes it \(/etc/zcs-ng/nginx\.d/zcs-ng-console\.global\.conf, /etc/zcs-ng/nginx\.d/zcs-ng-console\.admin\.conf missing or changed\); '.* configure .*' sets them again$" -- \
  "$I" status /essai/ga5.conf
n_r=$(nb '^zmproxyctl reload')
attendu "débit de la console retouché : configure le repose" 0 "^setting: console rate limit bounded per address \(9071: " -- \
  "$I" configure /essai/ga5.conf
vrai "… le proxy rechargé, le fichier tel qu'écrit" -- bash -c \
  "[ \$(grep -c '^zmproxyctl reload' $M/journal) -gt $n_r ] && ! grep -q 1000 $LA"
# nginx -t refusing (a directive it was built without): configure stops, our files as they were, nothing reloaded.
# zimbraVersionCheckInterval put back by hand: set again before nginx -t, so the restart for it is owed, and done
# after the ERREUR all the same (fail, MAILBOXD_OWED): the next pass would find it up to date.
REG_DU="^setting: mailboxd restart despite the error \(one to two minutes\): its settings are already in the directory, where the next run would find them up to date$"
echo '# retouché' >> "$LA"; cp "$LG" /tmp/lg-avant; cp "$LA" /tmp/la-avant
grep -v '^zimbraVersionCheckInterval: ' "$M/attr.cf" > /tmp/acf; { cat /tmp/acf; echo 'zimbraVersionCheckInterval: 1d'; } > "$M/attr.cf"
touch "$M/nginx-refus"
n_r=$(nb '^zmproxyctl reload'); n_m=$(nb '^zmmailboxdctl restart')
attendu "console rate limit: nginx -t refuse, configure s'arrête, les fichiers put back as before" 1 \
  "nginx refuses the configuration, nothing has been reloaded; console rate limit: /etc/zcs-ng/nginx\.d/zcs-ng-console\.global\.conf and /etc/zcs-ng/nginx\.d/zcs-ng-console\.admin\.conf put back as before" -- \
  "$I" configure /essai/ga5.conf
vrai "… tels qu'ils étaient, le proxy pas rechargé" -- bash -c \
  "cmp -s /tmp/lg-avant $LG && cmp -s /tmp/la-avant $LA && [ \$(grep -c '^zmproxyctl reload' $M/journal) = $n_r ]"
vrai "… zimbraVersionCheckInterval posé avant : l'ERREUR, puis le redémarrage dû de mailboxd" -- \
  avant "console rate limit: nginx -t refuse, configure s'arrête" "^setting: zimbraVersionCheckInterval = 0$" \
  "^ERROR: nginx refuses the configuration" "$REG_DU"
vrai "… un seul redémarrage au journal" -- bash -c "[ \$(grep -c '^zmmailboxdctl restart' $M/journal) = $((n_m + 1)) ]"
rm -f "$LG" "$LA"
n_m=$(nb '^zmmailboxdctl restart')
attendu "console rate limit: nginx -t refuse les fichiers neufs, configure les retire" 1 "put back as before" -- \
  "$I" configure /essai/ga5.conf
vrai "… absents de nouveau" -- bash -c "[ ! -e $LG ] && [ ! -e $LA ]"
vrai "… rien de dû, réglages à jour : mailboxd pas redémarré" -- bash -c \
  "[ \$(grep -c '^zmmailboxdctl restart' $M/journal) = $n_m ]"
rm -f "$M/nginx-refus"
# The copy of the files as they were (mktemp -d) never left behind (n4): neither by nginx -t refusing, nor by
# zmproxyctl reload failing once nginx -t has passed, which keeps the files as written.
COPIE="${TMPDIR:-/tmp}/tmp.*/zcs-ng-console.*.conf"
vrai "… aucune copie des fichiers laissée dans /tmp" -- bash -c "! ls $COPIE > /dev/null 2>&1"
attendu "console rate limit: nginx les accepte, configure les écrit" 0 "^setting: console rate limit bounded per address" -- \
  "$I" configure /essai/ga5.conf
rm -f "$LG" "$LA"; touch "$M/zmproxyctl-refus"
attendu "console rate limit: zmproxyctl reload refuse, configure s'arrête" 1 "^ERROR: zmproxyctl reload$" -- \
  "$I" configure /essai/ga5.conf
rm -f "$M/zmproxyctl-refus"
vrai "… les fichiers écrits, nginx -t les ayant admis ; aucune copie laissée dans /tmp" -- bash -c \
  "[ -e $LG ] && [ -e $LA ] && ! ls $COPIE > /dev/null 2>&1"
sed 's|^MODULES=.*|MODULES=zcs-ng-essai|' /essai/ga5.conf > /essai/sans-console.conf
attendu "console rate limit: la console hors de MODULES, configure retire les fichiers" 0 \
  "^setting: console rate limit removed, the console is not in MODULES$" -- "$I" configure /essai/sans-console.conf
vrai "… absents" -- bash -c "[ ! -e $LG ] && [ ! -e $LA ]"
attendu "console rate limit: la console de retour, configure les repose" 0 "^setting: console rate limit bounded per address" -- \
  "$I" configure /essai/ga5.conf
attendu "débit de la console, console ouverte : configure" 0 "^firewall: internal ports closed to the network, 9071 open to everyone" -- \
  "$I" configure /essai/ouverte.conf
echo 'limit_conn fluidng_admin_conn 1000;' >> "$LA"
attendu "débit de la console retouché, console ouverte : status is failing" 1 "^ALERT console: the rate limit of 9071 is not bounded" -- \
  "$I" status /essai/ouverte.conf
attendu "débit de la console, console ouverte : configure le repose" 0 "^setting: console rate limit bounded per address" -- \
  "$I" configure /essai/ouverte.conf
vrai "… 9071 refermé au début, le débit reposé, puis rouvert à la fin" -- \
  avant "débit de la console, console ouverte : configure le repose" \
  "^ALERT console: 9071 was open to the whole network while the rate limit of 9071 is not bounded as the installer writes it: closed to the network again" \
  "$HELD" "^setting: console rate limit bounded per address" "$OPENED"
attendu "débit de la console, console ouverte : status sans faute" 0 "^console: rate limit bounded per address" -- \
  "$I" status /essai/ouverte.conf
attendu "console rate limit: console refermée" 0 \
  "^firewall: internal ports closed to the network, console open to 192\.0\.2\.0/24 2001:db8::/32$" -- "$I" configure /essai/ga5.conf
# Zimbra's administration console kept to ADMIN_NETWORKS with OPEN_CONSOLE=ngadmin (docs/installeur.md, 'Console open to the network'): a geo and a map in the bounds' http file, a 403 in their file of the administration port; none with
# all, none with no. Both files compared whole.
RESERVEE="Zimbra's administration console reserved for ADMIN_NETWORKS, 403 elsewhere"
cat > /tmp/lg-ngadmin <<'EOF'
# Written by fluid-ng-installer: the console's port (9071) bounded per client address. Do not edit: rerun the installer.
limit_req_zone $zcsng_client_addr zone=fluidng_admin:10m rate=10r/s;
limit_conn_zone $zcsng_client_addr zone=fluidng_admin_conn:10m;
# OPEN_CONSOLE=ngadmin: Zimbra's administration console to ADMIN_NETWORKS and the loopback only.
geo $zcsng_client_addr $fluidng_admin_net {
    default 0;
    127.0.0.0/8 1;
    ::1 1;
    192.0.2.0/24 1;
    2001:db8::/32 1;
}
map "$fluidng_admin_net:$uri" $fluidng_classic_block {
    default 1;
    "~^1:" 0;
    "~^0:/ngadmin(/|$)" 0;
    "0:/" 0;
}
EOF
cat > /tmp/la-ngadmin <<'EOF'
# Written by fluid-ng-installer: the bounds of fluid-ng-console.global.conf, in the administration port's server blocks. Do not edit: rerun the installer.
limit_req zone=fluidng_admin burst=300 nodelay;
limit_req_status 429;
limit_conn fluidng_admin_conn 100;
limit_conn_status 429;
# OPEN_CONSOLE=ngadmin: outside ADMIN_NETWORKS, /ngadmin/ and the root alone.
if ($fluidng_classic_block) {
    return 403;
}
EOF
attendu "Classic réservé, ngadmin : configure le pose avec le débit" 0 \
  "^setting: console rate limit bounded per address \(9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429; $RESERVEE\)$" -- \
  "$I" configure /essai/ouverte.conf
vrai "… le fichier http : les zones, la géo (boucle locale, ADMIN_NETWORKS) et la carte des chemins" -- cmp -s /tmp/lg-ngadmin "$LG"
vrai "… le fichier du port d'administration : les bornes, puis le 403" -- cmp -s /tmp/la-ngadmin "$LA"
attendu "Classic réservé : status le dit, sans faute" 0 "^console: rate limit bounded per address \(.*; $RESERVEE\)$" -- \
  "$I" status /essai/ouverte.conf
attendu "Classic réservé, ADMIN_NETWORKS vide : la boucle locale seule" 0 \
  "^setting: console rate limit bounded per address \(.*; $RESERVEE\)$" -- "$I" configure /essai/ouverte-locale.conf
vrai "… dans la géo" -- bash -c \
  "[ \"\$(sed -n '/^geo /,/^}/p' $LG | paste -sd'|' -)\" = 'geo \$zcsng_client_addr \$fluidng_admin_net {|    default 0;|    127.0.0.0/8 1;|    ::1 1;|}' ]"
attendu "Classic ouvert, all : configure retire la géo, la carte et le 403" 0 \
  "^setting: console rate limit bounded per address \(9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429\)$" -- \
  "$I" configure /essai/ouverte-tout.conf
vrai "… ni géo, ni carte, ni 403" -- bash -c "! grep -q 'geo\|map\|return 403' $LG $LA"
attendu "Classic réservé de nouveau : ngadmin" 0 "; $RESERVEE\)$" -- "$I" configure /essai/ouverte.conf
attendu "Classic : console refermée, la géo, la carte et le 403 retirés" 0 \
  "^setting: console rate limit bounded per address \(9071: 10 requests/s, burst of 300, 100 requests in flight; beyond that, 429\)$" -- \
  "$I" configure /essai/ga5.conf
vrai "… ni géo, ni carte, ni 403" -- bash -c "! grep -q 'geo\|map\|return 403' $LG $LA"

# --- Zimbra 8.7's leftovers (OBSOLETE_PACKAGES): judged by prepare-upgrade, purged by upgrade ---------------------
# The six of the closed list, as fake packages with real ELF libraries (gcc): freetype needs libpng, both to purge, in
# that order; libpng's prerm fails, so dpkg refuses its purge; an ELF left in /opt/zimbra/bin needs libart (kept); a
# script of libexec names postfix-logwatch (kept); a package depends on prepflog (kept); a source of apt carries
# amavis-logwatch (kept).
command -v gcc > /dev/null || { echo "gcc absent de l'image : l'essai des paquets obsolètes en a besoin"; exit 1; }
V87=1zimbra8.7b1.22.04
L87=opt/zimbra/common/lib
VX=/tmp/vieux
vieux() { # vieux <name> <version> [Depends]: the package from $VX/<name>/
  mkdir -p "$VX/$1/DEBIAN"
  { echo "Package: $1"; echo "Version: $2"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
    [ -n "${3:-}" ] && echo "Depends: $3"; echo "Description: paquet factice de Zimbra 8.7"; } > "$VX/$1/DEBIAN/control"
  dpkg-deb --root-owner-group -Zxz --build "$VX/$1" "$VX/${1}_${2}_amd64.deb" > /dev/null
}
rm -rf "$VX"; mkdir -p "$VX/src" "$VX/zimbra-libpng-lib/$L87" "$VX/zimbra-freetype-lib/$L87" "$VX/zimbra-libart-lib/$L87"
echo 'int png_f(void) { return 1; }' > "$VX/src/png.c"
echo 'extern int png_f(void); int ft_f(void) { return png_f(); }' > "$VX/src/ft.c"
echo 'int art_f(void) { return 2; }' > "$VX/src/art.c"
echo 'extern int art_f(void); int main(void) { return art_f(); }' > "$VX/src/art-main.c"
gcc -shared -fPIC -Wl,-soname,libpng16.so.16 -o "$VX/zimbra-libpng-lib/$L87/libpng16.so.16.23.0" "$VX/src/png.c"
ln -s libpng16.so.16.23.0 "$VX/zimbra-libpng-lib/$L87/libpng16.so.16"
gcc -shared -fPIC -Wl,-soname,libfreetype.so.6 -o "$VX/zimbra-freetype-lib/$L87/libfreetype.so.6.12.3" "$VX/src/ft.c" \
  -L"$VX/zimbra-libpng-lib/$L87" -l:libpng16.so.16
gcc -shared -fPIC -Wl,-soname,libart_lgpl_2.so.2 -o "$VX/zimbra-libart-lib/$L87/libart_lgpl_2.so.2.3.21" "$VX/src/art.c"
for t in amavis-logwatch postfix-logwatch prepflog; do
  mkdir -p "$VX/zimbra-$t/opt/zimbra/common/bin"
  printf '#!/usr/bin/perl\nexit 0;\n' > "$VX/zimbra-$t/opt/zimbra/common/bin/$t"; chmod 755 "$VX/zimbra-$t/opt/zimbra/common/bin/$t"
done
mkdir -p "$VX/zimbra-libpng-lib/DEBIAN"; printf '#!/bin/sh\nexit 1\n' > "$VX/zimbra-libpng-lib/DEBIAN/prerm"
chmod 755 "$VX/zimbra-libpng-lib/DEBIAN/prerm"
vieux zimbra-amavis-logwatch "1.51.03-$V87"; vieux zimbra-postfix-logwatch "1.40.03-$V87"; vieux zimbra-prepflog "0.4.1-$V87"
vieux zimbra-freetype-lib "2.6.3-$V87" zimbra-libpng-lib; vieux zimbra-libart-lib "2.3.21-$V87"; vieux zimbra-libpng-lib "1.6.23-$V87"
paquet "$VX" zimbra-essai-dependant 1.0 zimbra-prepflog
dpkg -i "$VX"/*.deb > "$OUT/dpkg-vieux.log" 2>&1 || echo "paquets de Zimbra 8.7 factices : échec, voir dpkg-vieux.log"
gcc -o /opt/zimbra/bin/essai-art "$VX/src/art-main.c" -L"/$L87" -l:libart_lgpl_2.so.2.3.21
printf '#!/bin/bash\nexec /opt/zimbra/common/bin/postfix-logwatch "$@"\n' > /opt/zimbra/libexec/zmessai-logwatch
chmod 755 /opt/zimbra/libexec/zmessai-logwatch
# A source of apt for amavis-logwatch: the same version, in a repository of files.
mkdir -p /essai/depot-vieux; chmod 755 /essai /essai/depot-vieux; cp "$VX/zimbra-amavis-logwatch_1.51.03-${V87}_amd64.deb" /essai/depot-vieux/
f=/essai/depot-vieux/zimbra-amavis-logwatch_1.51.03-${V87}_amd64.deb
{ dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"; echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo; } \
  > /essai/depot-vieux/Packages
printf 'Origin: essai-vieux\nLabel: essai-vieux\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
  "$(sha256sum /essai/depot-vieux/Packages | cut -d' ' -f1)" "$(stat -c %s /essai/depot-vieux/Packages)" > /essai/depot-vieux/Release
echo "deb [trusted=yes] file:/essai/depot-vieux ./" > /etc/apt/sources.list.d/essai-vieux.list
apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
  -o APT::List-Cleanup=0 > "$OUT/depot-vieux-update.log" 2>&1
vrai "paquets de Zimbra 8.7 factices : les sept posés, libfreetype demande libpng16.so.16, essai-art libart_lgpl_2.so.2" -- bash -c \
  "[ \$(dpkg-query -W -f='\${db:Status-Abbrev}\n' zimbra-amavis-logwatch zimbra-postfix-logwatch zimbra-prepflog zimbra-freetype-lib zimbra-libart-lib zimbra-libpng-lib zimbra-essai-dependant | grep -c '^ii') = 7 ] && readelf -d /$L87/libfreetype.so.6.12.3 | grep -q 'NEEDED.*libpng16.so.16' && readelf -d /opt/zimbra/bin/essai-art | grep -q 'NEEDED.*libart_lgpl_2.so.2'"
# zimbra.service unknown to systemd (no /etc/init.d/zimbra, a unit not loaded): nothing to skip, noted « absente »;
# upgrade lays nothing either, and starts nothing.
rm -f "$U/zimbra.service"
attendu "GA.5 vers GA.6, sans ADMIN_NETWORKS : prepare-upgrade" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga6.conf
vrai "… zimbra.service absente de systemd : notée absente, aucun drop-in, et il le dit" -- bash -c \
  "grep -qx 'ZIMBRA_UNIT=absent' $ST/etat && [ ! -e $ZDROPIN ] && grep -qx 'zimbra.service: not in systemd, nothing to suspend' <(sed -n '/^== GA.5 vers GA.6, sans ADMIN_NETWORKS : prepare-upgrade/,/^== /p' $OUT/sorties.log)"
section "GA.5 vers GA.6, sans ADMIN_NETWORKS" > /tmp/obs
vrai "paquets obsolètes : freetype puis libpng à purger" -- bash -c \
  "grep -qx 'obsolete packages: zimbra-freetype-lib 2.6.3-$V87, purged by upgrade' /tmp/obs && grep -qx 'obsolete packages: zimbra-libpng-lib 1.6.23-$V87, purged by upgrade' /tmp/obs"
vrai "… libart gardé : un ELF de /opt/zimbra le demande" -- grep -qx \
  "obsolete packages: zimbra-libart-lib 2.3.21-$V87: kept, /opt/zimbra/bin/essai-art (libart_lgpl_2.so.2) requires it" /tmp/obs
vrai "… postfix-logwatch gardé : un script de libexec le nomme" -- grep -qx \
  "obsolete packages: zimbra-postfix-logwatch 1.40.03-$V87: kept, /opt/zimbra/libexec/zmessai-logwatch names postfix-logwatch" /tmp/obs
vrai "… prepflog gardé : un paquet installé en dépend" -- grep -qx \
  "obsolete packages: zimbra-prepflog 0.4.1-$V87: kept, zimbra-essai-dependant depends on it" /tmp/obs
vrai "… amavis-logwatch gardé : une source apt le porte" -- grep -qx \
  "obsolete packages: zimbra-amavis-logwatch 1.51.03-$V87: kept, an apt source carries it (file:/essai/depot-vieux)" /tmp/obs
vrai "… rien de purgé par prepare-upgrade" -- bash -c \
  "[ \$(dpkg-query -W -f='\${db:Status-Abbrev}\n' zimbra-freetype-lib zimbra-libpng-lib | grep -c '^ii') = 2 ]"
touch "$M/ordre"
monde https-504 2
n_g=$(wc -l < "$M/journal")
attendu "upgrade d'une traite, HTTPS en 504 au premier contrôle" 0 "fluid-ng-2fa loaded by mailboxd" -- "$I" upgrade /essai/ga6.conf
vrai "… zimbra.service absente : upgrade ne pose rien, ne lève rien, ne démarre rien" -- bash -c \
  "s=\$(sed -n '/^== upgrade d.une traite, HTTPS en 504/,/^== /p' $OUT/sorties.log) && grep -qx 'zimbra.service: not in systemd, nothing to suspend' <<<\"\$s\" && ! grep -q '^zimbra\.service: \(skipped\|restored\|made active\)' <<<\"\$s\" && [ ! -e $ZDROPIN ] && [ ! -e $U/zimbra.service ] && ! tail -n +$((n_g + 1)) $M/journal | grep -q 'zimbra\.service'"
section "upgrade d.une traite" > /tmp/obsu
vrai "paquets obsolètes : freetype purgé, après la montée et avant configure (ses réglages, le résumé)" -- bash -c \
  "grep -qx 'obsolete packages: zimbra-freetype-lib 2.6.3-$V87 purged' /tmp/obsu && a=\$(grep -n 'obsolete packages: zimbra-freetype-lib' /tmp/obsu | cut -d: -f1) && c=\$(grep -n '^setting: ' /tmp/obsu | head -n 1 | cut -d: -f1) && [ \"\$a\" -lt \"\$c\" ] && grep -A1 -- '- repository packages: ' /tmp/obsu | grep -q -- '- obsolete packages: ' && grep -A1 -- '- Recommends: ' /tmp/obsu | grep -q -- '- empty packages of transition: ' && grep -A1 -- '- empty packages of transition: ' /tmp/obsu | grep -q -- '- configure: ' && ! dpkg-query -W -f='\${db:Status-Abbrev}' zimbra-freetype-lib 2>/dev/null | grep -q '^.i'"
vrai "… libpng : dpkg refuse la purge (prerm en échec), une ALERT, la sélection remise à install" -- bash -c \
  "grep -q 'ALERT obsolete packages: zimbra-libpng-lib 1.6.23-$V87 kept, dpkg refused the purge' /tmp/obsu && dpkg-query -W -f='\${db:Status-Abbrev}' zimbra-libpng-lib | grep -q '^ii'"
vrai "… les gardés dits en ALERT, et le résumé : 1 purgé, 5 gardés" -- bash -c \
  "[ \$(grep -c '^ALERT obsolete packages: zimbra-.*: kept, ' /tmp/obsu) = 4 ] && grep -q 'obsolete packages: 1 purged, 5 kept (ALERT above)' /tmp/obsu"
vrai "… la purge et le refus au journal du passage" -- bash -c \
  "f=\$(ls -t /root/fluid-ng-installer/maj/*/purge-obsoletes.log | head -n 1) && grep -q '^== .* dpkg --purge zimbra-freetype-lib' \$f && grep -q '^== .* dpkg --purge zimbra-libpng-lib' \$f"
vrai "Recommends : jugés par upgrade juste après les paquets obsolètes, avant configure, et dits au résumé" -- bash -c \
  "a=\$(grep -n '^  - obsolete packages: ' /tmp/obsu | cut -d: -f1) && b=\$(grep -n '^  - Recommends: ' /tmp/obsu | cut -d: -f1) && [ -n \"\$a\" ] && [ \"\$b\" = \$((a + 1)) ]"
vrai "le résumé : HTTPS au bout de 10 s, reopen, attributs inchangés hors version" -- bash -c \
  "sed -n '/^== upgrade d.une traite/,/^== /p' $OUT/sorties.log > /tmp/resume && grep -q 'HTTPS 200 after 1[0-9] s (3 tries)' /tmp/resume && grep -q 'fluid-ng-installer reopen /essai/ga6.conf' /tmp/resume && grep -q 'unchanged' /tmp/resume"
vrai "seul l'ordre des valeurs a changé (neuf passé en tête) : attributs inchangés" -- bash -c \
  "[ \"\$(grep -m1 '^zimbraServiceEnabled: ' $M/attr.s.$FQDN)\" = 'zimbraServiceEnabled: neuf' ] && grep -q 'attributes of the server, of the global configuration and of the domain: unchanged' /tmp/resume"
rm -f "$M/ordre"
vrai "sans ADMIN_NETWORKS, fermé à tous" -- bash -c "[ '$(etat)' = done ] && ! nft list table inet fluid_ng_maintenance | grep -q saddr"
vrai "… et le résumé le dit" -- grep -qx "  - access: closed to everyone (port 25 included), except the loopback (ADMIN_NETWORKS empty)" /tmp/obsu
attendu "reopen" 0 "reopened" -- "$I" reopen /essai/ga6.conf
unite zimbra.service "enabled active 0"
attendu "status : les zimbra-* qu'aucune source ne porte, hors de la GA" 0 \
  "^ALERT packages without source: [0-9]+ zimbra-\* installed that no apt source carries, outside the GA: " -- \
  bash -c "'$I' status /essai/ga6.conf; exit 0"
section "status : les zimbra-" | grep '^ALERT packages without source' > /tmp/obss
vrai "… les cinq gardés y sont, chacun nommé" -- bash -c \
  "for p in zimbra-essai-dependant zimbra-libart-lib zimbra-libpng-lib zimbra-postfix-logwatch zimbra-prepflog; do grep -qw \$p /tmp/obss || exit 1; done"
vrai "… amavis-logwatch, qu'une source porte, n'y est pas" -- bash -c "! grep -q amavis /tmp/obss"
# The leftovers removed: what follows runs on the server as it was.
rm -f /var/lib/dpkg/info/zimbra-libpng-lib.prerm /opt/zimbra/bin/essai-art /opt/zimbra/libexec/zmessai-logwatch
dpkg --purge zimbra-essai-dependant zimbra-prepflog zimbra-postfix-logwatch zimbra-amavis-logwatch zimbra-libart-lib \
  zimbra-libpng-lib > "$OUT/dpkg-vieux-purge.log" 2>&1
rm -rf "$VX" /essai/depot-vieux /etc/apt/sources.list.d/essai-vieux.list
apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
  -o APT::List-Cleanup=0 >> "$OUT/depot-vieux-update.log" 2>&1
n0=$(pgrep -c -x demon)
attendu "install sur l'installation en place : configure et status" 0 "Zimbra already there, step skipped" -- "$I" install /essai/ga6.conf
vrai "après install : aucun processus ne tient le verrou" -- libre "$VERROU"
attendu "un passage après l'autre, les démons toujours là" 0 "firewall: in place" -- "$I" configure /essai/ga6.conf

# configure alone, dpkg's lock held: with an apt source to set (apt-get update in zcsngConfigureApt), it waits first
# and says who holds the lock; with APT_REPOSITORY=non, the source is not touched and nothing waits for it. Either way
# the pin's reading at the end (pin_effect, apt-cache policy) waits for apt: the lock is let go once it says so, and the
# pin is read, not « non vérifié ». The fake zimbra-core has no zcsngConfigureApt, so the source is left with an alert
# once apt is free.
sed 's/^APT_REPOSITORY=non$/APT_REPOSITORY=zcs-ng/' /essai/ga6.conf > /essai/ga6-depot.conf
verrou_dpkg
verrou_lache_a_l_attente
attendu "configure seul, verrou de dpkg tenu, APT_REPOSITORY=non : pas d'attente pour la source apt" 0 "firewall: in place" -- \
  "$I" configure /essai/ga6.conf
wait "$DPKG_PID" 2> /dev/null
vrai "… il n'attend apt qu'une fois, après la ligne de la source apt, et lit le pin" -- bash -c \
  "sed -n '/^== configure seul, verrou de dpkg tenu, APT_REPOSITORY=non/,/^== /{/^== /!p;}' $OUT/sorties.log > /tmp/attente-non && s=\$(grep -n 'apt repository: left as it is (APT_REPOSITORY=no)' /tmp/attente-non | head -n 1 | cut -d: -f1) && a=\$(grep -n \"apt is busy, waiting for it to finish: lock /var/lib/dpkg/lock-frontend held by $DPKG_PID \" /tmp/attente-non | head -n 1 | cut -d: -f1) && [ -n \"\$s\" ] && [ -n \"\$a\" ] && [ \"\$s\" -lt \"\$a\" ] && [ \"\$(grep -c 'apt is busy' /tmp/attente-non)\" = 1 ] && ! grep -q 'not checked' /tmp/attente-non && tail -n 1 /tmp/attente-non | grep -qxE 'GA pin: [0-9]+ package\\(s\\) held at their version'"
verrou_dpkg
( sleep 8; kill "$DPKG_PID" ) &
attendu "configure seul, verrou de dpkg tenu, APT_REPOSITORY=zcs-ng : il attend avant la source apt" 0 \
  "apt repository: ALERT, the installed zimbra-core does not carry zcsngConfigureApt" -- "$I" configure /essai/ga6-depot.conf
wait "$DPKG_PID" 2> /dev/null
vrai "… en disant qui tient le verrou de dpkg, avant la ligne de la source apt" -- bash -c \
  "sed -n '/^== configure seul, verrou de dpkg tenu, APT_REPOSITORY=zcs-ng/,/^== /p' $OUT/sorties.log > /tmp/attente-conf && a=\$(grep -n \"apt is busy, waiting for it to finish: lock /var/lib/dpkg/lock-frontend held by $DPKG_PID \" /tmp/attente-conf | head -n 1 | cut -d: -f1) && d=\$(grep -n 'apt repository: ALERT' /tmp/attente-conf | head -n 1 | cut -d: -f1) && [ -n \"\$a\" ] && [ \"\$a\" -lt \"\$d\" ]"

vrai "classe de service default après les mises à jour, configure et install rejoué : le mercredi de l'administrateur, intact" -- bash -c \
  "grep -qx 'zimbraPrefCalendarFirstDayOfWeek: 3' $M/attr.c.default && ! grep -q 'zimbraPrefCalendarFirstDayOfWeek' $OUT/sorties.log"

# --- The spell checker: a GA.7 archive without zimbra-spell (zm-build 0010), zimbra-spell installed ------------------
reponses ga7 ""
{ cat /essai/ga7.conf; echo 'SPELL=peut-etre'; } > /essai/ga7-spell-faux.conf
{ cat /essai/ga7.conf; echo 'SPELL=non'; } > /essai/ga7-sans-correcteur.conf
{ cat /essai/ga7.conf; echo 'MODULES=zcs-ng-spell'; } > /essai/ga7-correcteur.conf
attendu "SPELL=peut-etre : refusé" 1 "SPELL: yes or no \(oui or non are read too\), not 'peut-etre'" -- "$I" check /essai/ga7-spell-faux.conf
attendu "check sans zcs-ng-spell dans MODULES : il le dit, sans refus" 0 "spell checker: zcs-ng-spell is not in MODULES, Classic will have no spell checker" -- \
  "$I" check /essai/ga7.conf
attendu "GA.7 sans zimbra-spell, ni zcs-ng-spell ni SPELL=non : prepare-upgrade refuse" 1 \
  "spell checker: zimbra-spell is installed, but the archive no longer has it.*Install zcs-ng-spell and add it to MODULES, or set SPELL=no" -- \
  "$I" prepare-upgrade /essai/ga7.conf
vrai "… ni état, ni fermeture, Zimbra en marche" -- bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services"
cp -p "$GA_PIN" /tmp/pin.ga6
attendu "GA.7 avec SPELL=non : prepare-upgrade passe, et le dit" 0 "spell checker: zimbra-spell will be purged without zcs-ng-spell \(SPELL=no\)" -- \
  "$I" prepare-upgrade /essai/ga7-sans-correcteur.conf
attendu "reopen après SPELL=non" 0 "reopened" -- "$I" reopen /essai/ga7-sans-correcteur.conf
vrai "GA pin: prepare-upgrade puis reopen le laissent tel quel, à la GA installée" -- bash -c \
  "cmp -s /tmp/pin.ga6 $GA_PIN && [ \$(grep -cx 'Pin: version 10.1.21.GA.6.UBUNTU22.64+zcsng1' $GA_PIN) = 11 ]"
paquet "$P/spell" zcs-ng-spell 0.1.0-zcsng2
printf '#!/bin/bash\necho "zcs-ng-spell-config $*" >> /essai/monde/journal\n' | outil /usr/sbin/zcs-ng-spell-config
dpkg -i "$P"/spell/*.deb > "$OUT/dpkg-spell.log" 2>&1 || echo "paquet zcs-ng-spell factice : échec"
attendu "GA.7 avec zcs-ng-spell dans MODULES : prepare-upgrade passe" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/ga7-correcteur.conf
vrai "… sans rien dire du correcteur" -- sans "GA.7 avec zcs-ng-spell dans MODULES" "spell checker:"
attendu "reopen après zcs-ng-spell" 0 "reopened" -- "$I" reopen /essai/ga7-correcteur.conf
attendu "GA.6, qui a encore zimbra-spell : pas de garde" 0 "checks: ok" -- "$I" check /essai/ga6.conf
dpkg --purge zcs-ng-spell > /dev/null 2>&1; rm -f /usr/sbin/zcs-ng-spell-config

# --- The webmail in MODULES (zcs-ng-front, docs/fluid-ng-front.md « Installeur et rôle ») ------------------------------
# Its package missing, then a route under /ng/ left by a webmail set up by hand, then the server's name also on
# 127.0.1.1 in /etc/hosts; then configure, the console first and the webmail's install without argument.
# IP given: without it, the resolver may sort the loopback address first, and check refuses it as before (« hors
# boucle locale »). With it, only the new check sees that the name also leads to 127.0.1.1.
{ cat /essai/ga6.conf; echo "IP=$IPADDR"; echo 'MODULES=zcs-ng-front zcs-ng-admin'; } > /essai/ga6-front.conf
{ cat /essai/ga6.conf; echo "IP=$IPADDR"; } > /essai/ga6-ip.conf
attendu "webmail dans MODULES, sans son paquet : check refuse" 1 "module zcs-ng-front: package missing" -- \
  "$I" check /essai/ga6-front.conf
# The Ansible role installs a module's package in its configure step, after its check, and names it to the check.
attendu "webmail sans son paquet, que le rôle posera (ZCS_NG_MODULES_A_POSER) : check le dit, sans refuser" 0 \
  "module zcs-ng-front: package missing, which the Ansible role sets before configure" -- \
  env ZCS_NG_MODULES_A_POSER="zcs-ng-convert zcs-ng-front" "$I" check /essai/ga6-front.conf
attendu "… un autre module nommé : check refuse toujours" 1 "module zcs-ng-front: package missing \\(install it first" -- \
  env ZCS_NG_MODULES_A_POSER=zcs-ng-front-x "$I" check /essai/ga6-front.conf
printf '# webmail posé à la main\nlocation ^~ /ng/ {\n    proxy_pass http://127.0.0.1:7092;\n}\n' > /etc/zcs-ng/nginx.d/vieux-webmail.https.conf
attendu "… les contrôles du webmail faits quand même : une route /ng/ posée à la main, refusée" 1 \
  "webmail: /etc/zcs-ng/nginx.d/vieux-webmail.https.conf already serves /ng/" -- \
  env ZCS_NG_MODULES_A_POSER=zcs-ng-front "$I" check /essai/ga6-front.conf
rm -f /etc/zcs-ng/nginx.d/vieux-webmail.https.conf
paquet "$P/front" zcs-ng-front 0.1.0-zcsng1 "zimbra-proxy"
printf '#!/bin/bash\necho "zcs-ng-front-config $*" >> /essai/monde/journal\n' | outil /usr/sbin/zcs-ng-front-config
dpkg -i "$P"/front/*.deb > "$OUT/dpkg-front.log" 2>&1 || echo "paquet zcs-ng-front factice : échec"
printf '# webmail posé à la main\nlocation ^~ /ng/ {\n    proxy_pass http://127.0.0.1:7092;\n}\n' > /etc/zcs-ng/nginx.d/vieux-webmail.https.conf
attendu "webmail: une route /ng/ posée à la main, check refuse et la nomme" 1 \
  "webmail: /etc/zcs-ng/nginx.d/vieux-webmail.https.conf already serves /ng/" -- "$I" check /essai/ga6-front.conf
printf '# webmail posé à la main, retiré\n# location ^~ /ng/ {\n#     proxy_pass http://127.0.0.1:7092;\n# }\n' > /etc/zcs-ng/nginx.d/vieux-webmail.https.conf
attendu "webmail: la même route en commentaire, check passe" 0 "checks: ok" -- "$I" check /essai/ga6-front.conf
rm -f /etc/zcs-ng/nginx.d/vieux-webmail.https.conf
cp /etc/hosts /tmp/hosts.avant-front; echo "127.0.1.1 $FQDN" >> /etc/hosts
attendu "webmail, le nom du serveur aussi sur 127.0.1.1 : check refuse" 1 \
  "$FQDN also leads to 127.0.1.1 .*the webmail, which calls Zimbra by this name, would arrive from that address" -- \
  "$I" check /essai/ga6-front.conf
attendu "sans webmail, le nom du serveur aussi sur 127.0.1.1 : une alerte, check passe" 0 \
  "ALERT $FQDN also leads to 127.0.1.1 " -- "$I" check /essai/ga6-ip.conf
cat /tmp/hosts.avant-front > /etc/hosts
attendu "webmail: check passe, le fichier des hôtes remis" 0 "checks: ok" -- "$I" check /essai/ga6-front.conf
vrai "… sans alerte sur la boucle locale" -- sans "webmail: check passe, le fichier des hôtes remis" "also leads to"
# configure waits for Zimbra before the modules, three minutes at most: the proxy answers 504 all along, then twice only.
monde https-504 1000
n_0=$(wc -l < "$M/journal")
attendu "webmail: Zimbra ne répond pas en trois minutes, configure n'installe aucun module" 1 \
  "modules: https://$FQDN/ returns 504 after [0-9]+ s, Zimbra does not answer: no module installed" -- "$I" configure /essai/ga6-front.conf
vrai "… aucun install de module lancé" -- bash -c "! tail -n +$((n_0 + 1)) $M/journal | grep -q -- '-config install'"
monde https-504 2
n_j=$(wc -l < "$M/journal")
attendu "webmail: configure l'installe" 0 "module zcs-ng-front: installed" -- "$I" configure /essai/ga6-front.conf
vrai "… configure rejoué : il a attendu Zimbra, qui a répondu après deux 504" -- \
  grep -q "^modules: Zimbra answers after [0-9]* s$" <(section "webmail: configure l'installe")
vrai "… après la console, que MODULES nomme après lui, et sans argument" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal > /tmp/jf && a=\$(grep -n '^zcs-ng-admin-config install' /tmp/jf | head -n 1 | cut -d: -f1) && f=\$(grep -n '^zcs-ng-front-config ' /tmp/jf | head -n 1 | cut -d: -f1) && [ -n \"\$a\" ] && [ -n \"\$f\" ] && [ \"\$a\" -lt \"\$f\" ] && grep -qx 'zcs-ng-front-config install' /tmp/jf"
# The webmail as Classic's login page (docs/fluid-ng-front.md, 'Login page'): zimbraWebClientLoginURL and
# zimbraWebClientLogoutURL at /ng/ in the global configuration, after the webmail's install. Classic's page takes
# them when mailboxd starts (page-servie, as on a test VM): when they change, configure's one restart of mailboxd
# comes after them, and the root then sends to /ng/.
# racine_est <code and Location>: what the proxy answers for / (not followed).
racine_est() { [ "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --cacert /opt/zimbra/conf/ca/ca.pem \
                    --resolve "$FQDN:443:$IPADDR" "https://$FQDN/")" = "$1" ]; }
vrai "… zimbraWebClientLoginURL et LogoutURL à /ng/ dans la configuration globale" -- bash -c \
  "grep -qx 'zimbraWebClientLoginURL: /ng/' $M/attr.cf && grep -qx 'zimbraWebClientLogoutURL: /ng/' $M/attr.cf"
vrai "… posés après l'install du webmail, puis le seul redémarrage de mailboxd, sans vider ses caches" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal > /tmp/jf && f=\$(grep -n '^zcs-ng-front-config install' /tmp/jf | cut -d: -f1) && r=\$(grep -n '^zmmailboxdctl restart' /tmp/jf | cut -d: -f1) && [ -n \"\$f\" ] && [ \"\$(grep -c '^zmmailboxdctl restart' /tmp/jf)\" = 1 ] && [ \"\$f\" -lt \"\$r\" ] && ! grep -q '^zmprov fc' /tmp/jf"
vrai "… et le disent, le redémarrage après" -- avant "webmail: configure l'installe" \
  "^webmail: Classic's login page will be /ng/ at the next mailboxd restart$" \
  "^setting: mailboxd restart \(one to two minutes\)$"
vrai "… la racine de Classic renvoie au webmail" -- racine_est "302 https://$FQDN/ng/"
n_j=$(wc -l < "$M/journal")
attendu "webmail: configure rejoué, la page de connexion déjà en place" 0 "setting: zimbraWebClientLoginURL already up to date" -- \
  "$I" configure /essai/ga6-front.conf
vrai "… sans redémarrer mailboxd une seconde fois" -- bash -c "! tail -n +$((n_j + 1)) $M/journal | grep -q '^zmmailboxdctl'"
attendu "webmail: status dit la page de connexion" 0 "^webmail: Classic's login and logout page: /ng/$" -- \
  bash -c "'$I' status /essai/ga6-front.conf; exit 0"
# A login page of the administrator's own: left as it is, with an ALERT, the other attribute still the webmail's.
su - zimbra -c 'zmprov -l mcf zimbraWebClientLoginURL https://sso.essai.lan/connexion' > /dev/null
attendu "webmail: une page de connexion posée par l'administrateur, laissée avec une alerte" 0 \
  "ALERT webmail: zimbraWebClientLoginURL is 'https://sso.essai.lan/connexion', set outside the installer: left as it is" -- \
  "$I" configure /essai/ga6-front.conf
vrai "… elle reste, la déconnexion reste à /ng/" -- bash -c \
  "grep -qx 'zimbraWebClientLoginURL: https://sso.essai.lan/connexion' $M/attr.cf && grep -qx 'zimbraWebClientLogoutURL: /ng/' $M/attr.cf"
attendu "webmail: status le dit aussi" 0 \
  "^ALERT webmail: zimbraWebClientLoginURL is 'https://sso.essai.lan/connexion', set outside the installer, which leaves it$" -- \
  bash -c "'$I' status /essai/ga6-front.conf; exit 0"
# The webmail out of MODULES: what is still /ng/ is emptied, the administrator's page left, without an ALERT; mailboxd
# restarted after it, as for any change of these attributes.
{ cat /essai/ga6.conf; echo "IP=$IPADDR"; echo 'MODULES=zcs-ng-admin'; } > /essai/ga6-sans-front.conf
n_j=$(wc -l < "$M/journal")
attendu "webmail sorti de MODULES : la déconnexion rendue à Classic" 0 "setting: zimbraWebClientLogoutURL = \\(empty\\)" -- \
  "$I" configure /essai/ga6-sans-front.conf
vrai "… la page de l'administrateur laissée, sans alerte" -- bash -c \
  "grep -qx 'zimbraWebClientLoginURL: https://sso.essai.lan/connexion' $M/attr.cf && ! grep -q '^zimbraWebClientLogoutURL:' $M/attr.cf && ! grep -q 'ALERT webmail: zimbraWebClientLoginURL' <(sed -n '/^== webmail sorti de MODULES/,/^== /p' $OUT/sorties.log)"
vrai "… puis le seul redémarrage de mailboxd" -- bash -c \
  "[ \"\$(tail -n +$((n_j + 1)) $M/journal | grep -c '^zmmailboxdctl restart')\" = 1 ]"
vrai "… qui sert la page de l'administrateur" -- racine_est "302 https://sso.essai.lan/connexion"
su - zimbra -c 'zmprov -l mcf zimbraWebClientLoginURL /ng/' > /dev/null
attendu "sans le webmail, /ng/ resté : status le dit" 0 \
  "^ALERT webmail: zimbraWebClientLoginURL is /ng/ without zcs-ng-front in MODULES; '.* configure .*' empties it$" -- \
  bash -c "'$I' status /essai/ga6-sans-front.conf; exit 0"
attendu "… configure le vide" 0 "setting: zimbraWebClientLoginURL = \\(empty\\)" -- "$I" configure /essai/ga6-sans-front.conf
vrai "… et la configuration globale n'a plus aucune des deux" -- bash -c "! grep -q '^zimbraWebClient' $M/attr.cf"
dpkg --purge zcs-ng-front > /dev/null 2>&1; rm -f /usr/sbin/zcs-ng-front-config

# --- zcs-ng-convert in MODULES (docs/installeur.md, 'Modules') ----------------------------------------------------
# Absent from MODULES: said, unless CONVERT=non, and a wrong CONVERT refused; the memory alert, not a refusal; configure
# installs the console, then the conversion, then the webmail that MODULES names first; with the webmail there, status
# wants the conversion's socket for it open, and the webmail saying preview=yes (replay: configure replays it).
MEM=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo)
{ cat /essai/ga6.conf; echo 'CONVERT=non'; } > /essai/ga6-sans-convert.conf
{ cat /essai/ga6.conf; echo 'CONVERT=peut-etre'; } > /essai/ga6-convert-mot.conf
for c in juste:1000 large:3000; do
  { grep -v '^MIN_RAM_MB=' /essai/ga6.conf; echo "IP=$IPADDR"; echo "MIN_RAM_MB=$((MEM - ${c#*:}))"
    echo 'MODULES=zcs-ng-front zcs-ng-convert zcs-ng-admin'; } > "/essai/ga6-convert-${c%%:*}.conf"
done
attendu "conversion: absente de MODULES, check le dit sans refuser" 0 \
  "conversion: zcs-ng-convert is not in MODULES, no attachment indexing or preview" -- "$I" check /essai/ga6.conf
attendu "conversion: CONVERT=non, check passe" 0 "checks: ok" -- "$I" check /essai/ga6-sans-convert.conf
vrai "… sans en rien dire" -- sans "conversion: CONVERT=non, check passe" "no attachment indexing or preview"
attendu "CONVERT=peut-etre : refusé" 1 "CONVERT: yes or no \(oui or non are read too\), not 'peut-etre'" -- "$I" check /essai/ga6-convert-mot.conf
# Network's convertd on disk (its extension, as on zcsplus): an ALERT in place of the line, even with CONVERT=non;
# nothing with zcs-ng-convert in MODULES.
CONVERTD="ALERT conversion: Network's convertd is on this server (/opt/zimbra/lib/ext/convertd): its users have attachment indexing and preview, which the upgrade removes without zcs-ng-convert in MODULES; adding it there gives them back"
mkdir -p /opt/zimbra/lib/ext/convertd && : > /opt/zimbra/lib/ext/convertd/convertd.jar
attendu "conversion: convertd sur disque, absente de MODULES : l'ALERT, sans refus" 0 "checks: ok" -- \
  "$I" check /essai/ga6.conf
vrai "… l'ALERT dite" -- dit "conversion: convertd sur disque, absente de MODULES" "$CONVERTD"
vrai "… à la place de la ligne ordinaire" -- sans "conversion: convertd sur disque, absente de MODULES" "(CONVERT=no to give them up"
attendu "conversion: convertd sur disque, CONVERT=non : l'ALERT quand même" 0 "checks: ok" -- \
  "$I" check /essai/ga6-sans-convert.conf
vrai "… dite" -- dit "conversion: convertd sur disque, CONVERT=non" "$CONVERTD"
trace "conversion: convertd sur disque, dans MODULES" -- "$I" check /essai/ga6-convert-large.conf
vrai "… rien de convertd" -- sans "conversion: convertd sur disque, dans MODULES" "Network's convertd"
rm -r /opt/zimbra/lib/ext/convertd
paquet "$P/convert" zcs-ng-convert 0.1.0-zcsng1 "zimbra-proxy"
paquet "$P/front-convert" zcs-ng-front 0.1.0-zcsng1 "zimbra-proxy"
# Its status says ext= from convert-ext: chargee (loaded), non (no), inconnu (unknown), ancien-non and ancien-chargee (the
# French words of before), or relance (loaded once mailboxd restarted after its
# last install). Its install fails while convert-install-echec exists: once with « une » (then taken away), at each
# call with « toujours »; the journal notes it on a line of its own.
outil /usr/sbin/zcs-ng-convert-config <<'EOF'
#!/bin/bash
J=/essai/monde/journal
echo "zcs-ng-convert-config $* sans-relance=${ZCS_NG_CONVERT_SANS_RELANCE:-}" >> $J
if [ "$1" = install ] && [ -e /essai/monde/convert-install-echec ]; then
  [ "$(cat /essai/monde/convert-install-echec)" = toujours ] || rm -f /essai/monde/convert-install-echec
  echo "échec de zcs-ng-convert-config install (essai)" >> $J; exit 1
fi
[ "$1" = status ] || exit 0
echo "front=$(cat /essai/monde/convert-front 2>/dev/null || echo absent)"
case $(cat /essai/monde/convert-ext 2>/dev/null || echo chargee) in
  chargee) echo "ext=loaded" ;;
  non) echo "ext=no" ;;
  inconnu) echo "ext=unknown" ;;
  ancien-non) echo "ext=non" ;;
  ancien-chargee) echo "ext=chargée" ;;
  relance) i=$(grep -n '^zcs-ng-convert-config install' $J | tail -n 1 | cut -d: -f1)
           r=$(grep -n '^zmmailboxdctl restart' $J | tail -n 1 | cut -d: -f1)
           [ -n "$r" ] && [ "$r" -gt "${i:-0}" ] && echo "ext=loaded" || echo "ext=no" ;;
esac
EOF
outil /usr/sbin/zcs-ng-front-config <<'EOF'
#!/bin/bash
echo "zcs-ng-front-config $*" >> /essai/monde/journal
[ "$1" != status ] || echo "preview=$(cat /essai/monde/front-apercu 2>/dev/null || echo yes)"
EOF
dpkg -i "$P"/convert/*.deb "$P"/front-convert/*.deb > "$OUT/dpkg-convert.log" 2>&1 \
  || echo "paquets zcs-ng-convert et zcs-ng-front factices : échec"
attendu "conversion: la mémoire juste, une alerte, check passe" 0 \
  "ALERT memory: $MEM MB; the zcs-ng-convert service can take 2048 more" -- "$I" check /essai/ga6-convert-juste.conf
vrai "… et checks: ok" -- grep -q "checks: ok" <(section "conversion: la mémoire juste")
attendu "conversion: la mémoire large, check passe" 0 "checks: ok" -- "$I" check /essai/ga6-convert-large.conf
vrai "… sans alerte de mémoire" -- sans "conversion: la mémoire large, check passe" "ALERT memory"
vrai "… ni rien sur la conversion" -- sans "conversion: la mémoire large, check passe" "no attachment indexing or preview"
monde convert-front absent
n_c=$(wc -l < "$M/journal")
attendu "conversion: configure l'installe" 0 "module zcs-ng-convert: installed" -- "$I" configure /essai/ga6-convert-large.conf
# Classic's login page goes to /ng/ in the same pass (the webmail back in MODULES): configure's one restart of mailboxd
# comes after the modules, the conversion's install among them, which restarts nothing itself.
vrai "… sans relancer mailboxd lui-même ; le seul redémarrage, celui de la page de connexion, après les modules" -- bash -c \
  "tail -n +$((n_c + 1)) $M/journal > /tmp/jc && grep -qx 'zcs-ng-convert-config install sans-relance=1' /tmp/jc && [ \$(grep -c '^zmmailboxdctl restart' /tmp/jc) = 1 ] && c=\$(grep -n '^zcs-ng-convert-config install' /tmp/jc | head -n 1 | cut -d: -f1) && f=\$(grep -n '^zcs-ng-front-config install' /tmp/jc | head -n 1 | cut -d: -f1) && r=\$(grep -n '^zmmailboxdctl restart' /tmp/jc | cut -d: -f1) && [ \"\$c\" -lt \"\$r\" ] && [ \"\$f\" -lt \"\$r\" ]"
vrai "… après la console, avant le webmail que MODULES nomme d'abord" -- bash -c \
  "tail -n +$((n_c + 1)) $M/journal > /tmp/jc && a=\$(grep -n '^zcs-ng-admin-config install' /tmp/jc | head -n 1 | cut -d: -f1) && c=\$(grep -n '^zcs-ng-convert-config install' /tmp/jc | head -n 1 | cut -d: -f1) && f=\$(grep -n '^zcs-ng-front-config install' /tmp/jc | head -n 1 | cut -d: -f1) && [ -n \"\$a\" ] && [ -n \"\$c\" ] && [ -n \"\$f\" ] && [ \"\$a\" -lt \"\$c\" ] && [ \"\$c\" -lt \"\$f\" ]"
monde convert-ext relance
n_c=$(wc -l < "$M/journal")
attendu "conversion: l'extension pas encore chargée, configure relance mailboxd une fois, après les modules" 0 \
  "conversion: extension loaded by mailboxd" -- "$I" configure /essai/ga6-convert-large.conf
vrai "… une seule relance, après l'install du webmail" -- bash -c \
  "tail -n +$((n_c + 1)) $M/journal > /tmp/jc && [ \$(grep -c '^zmmailboxdctl restart' /tmp/jc) = 1 ] && f=\$(grep -n '^zcs-ng-front-config install' /tmp/jc | cut -d: -f1) && r=\$(grep -n '^zmmailboxdctl restart' /tmp/jc | cut -d: -f1) && [ \"\$f\" -lt \"\$r\" ]"
# A restart for the settings in the same pass (zimbraVersionCheckInterval put back by hand), the extension not loaded
# (the journal ends on an install after the last restart, as after an install by hand without one): zcs-ng-convert's
# install, in the modules' loop, comes before configure's one restart, which loads its extension; none after it.
grep -v '^zimbraVersionCheckInterval: ' "$M/attr.cf" > /tmp/acf; { cat /tmp/acf; echo 'zimbraVersionCheckInterval: 1d'; } > "$M/attr.cf"
echo "zcs-ng-convert-config install (essai : posé sans relance)" >> "$M/journal"
n_c=$(wc -l < "$M/journal")
attendu "conversion: un redémarrage pour les réglages, l'extension pas chargée : son install avant lui" 0 \
  "^setting: mailboxd restart \\(one to two minutes\\)$" -- "$I" configure /essai/ga6-convert-large.conf
vrai "… une seule install de la conversion, avant la seule relance de mailboxd" -- bash -c \
  "tail -n +$((n_c + 1)) $M/journal > /tmp/jc && [ \$(grep -c '^zmmailboxdctl restart' /tmp/jc) = 1 ] && [ \$(grep -c '^zcs-ng-convert-config install' /tmp/jc) = 1 ] && c=\$(grep -n '^zcs-ng-convert-config install sans-relance=1' /tmp/jc | cut -d: -f1) && r=\$(grep -n '^zmmailboxdctl restart' /tmp/jc | cut -d: -f1) && [ \"\$c\" -lt \"\$r\" ]"
vrai "… le redémarrage des réglages, sans celui de la conversion" -- bash -c \
  "s=\$(sed -n '/^== conversion: un redémarrage pour les réglages/,/^== /p' $OUT/sorties.log) && grep -qxF 'setting: mailboxd restart (one to two minutes)' <<<\"\$s\" && ! grep -qF 'conversion: mailboxd restart' <<<\"\$s\""
# The same, zcs-ng-convert's install failing (e4799dc): configure fails in the modules' loop, the failure said, and the
# restart owed for the settings, already in LDAP, done all the same after the ERREUR: the next pass would find them up
# to date. That next pass, the install mended, has no restart for the settings left to do, convert_extension's alone.
CONV_REG=$REG_DU
# conv_journal <installs> <restarts> <failures>: since n_c, the installs of the conversion, the restarts of mailboxd and
# the failed installs counted; the first failure before the first restart.
conv_journal() {
  tail -n +$((n_c + 1)) "$M/journal" > /tmp/jc
  [ "$(grep -c '^zcs-ng-convert-config install' /tmp/jc)" = "$1" ] \
    && [ "$(grep -c '^zmmailboxdctl restart' /tmp/jc)" = "$2" ] \
    && [ "$(grep -c '^échec de zcs-ng-convert-config install' /tmp/jc)" = "$3" ] || return 1
  local e r
  e=$(grep -n '^échec de zcs-ng-convert-config install' /tmp/jc | sed -n 1p | cut -d: -f1)
  r=$(grep -n '^zmmailboxdctl restart' /tmp/jc | sed -n 1p | cut -d: -f1)
  [ -n "$e" ] && [ -n "$r" ] && [ "$e" -lt "$r" ]
}
grep -v '^zimbraVersionCheckInterval: ' "$M/attr.cf" > /tmp/acf; { cat /tmp/acf; echo 'zimbraVersionCheckInterval: 1d'; } > "$M/attr.cf"
echo "zcs-ng-convert-config install (essai : posé sans relance)" >> "$M/journal"
monde convert-install-echec toujours
n_c=$(wc -l < "$M/journal")
CONV_CH="conversion: extension loaded by mailboxd"
attendu "conversion: l'install en échec, configure échoue, le redémarrage des réglages fait" 1 \
  "ERROR: module zcs-ng-convert: install failed$" -- "$I" configure /essai/ga6-convert-large.conf
vrai "… l'ERREUR dite, puis le redémarrage des réglages" -- \
  avant "conversion: l'install en échec, configure échoue" "^ERROR: module zcs-ng-convert: install failed$" "$CONV_REG"
vrai "… au journal : l'install en échec, son second essai, puis le seul redémarrage" -- conv_journal 2 1 2
rm -f "$M/convert-install-echec"
attendu "conversion: le passage suivant, l'install réparée, configure passe" 0 "$CONV_CH" -- \
  "$I" configure /essai/ga6-convert-large.conf
vrai "… sans redémarrage pour les réglages : celui du passage en échec les a pris" -- \
  sans "conversion: le passage suivant, l'install réparée" "setting: mailboxd restart"
monde convert-install-echec une
attendu "conversion: un échec passager, le second essai passe, configure passe" 0 \
  "module zcs-ng-convert: install failed \(code [0-9]+\); waiting for the proxy, then one more try" -- \
  "$I" configure /essai/ga6-convert-large.conf
monde convert-ext non
attendu "conversion: l'extension jamais chargée, une ALERT, configure passe" 0 \
  "ALERT conversion: zcs-ng-convert's extension did not load after the mailboxd restart" -- \
  "$I" configure /essai/ga6-convert-large.conf
monde convert-ext ancien-non
n_c=$(wc -l < "$M/journal")
attendu "conversion: l'extension pas chargée aux anciens mots (ext=non), configure relance mailboxd" 0 \
  "ALERT conversion: zcs-ng-convert's extension did not load after the mailboxd restart" -- \
  "$I" configure /essai/ga6-convert-large.conf
vrai "… mailboxd relancé une fois" -- bash -c "[ \$(tail -n +$((n_c + 1)) $M/journal | grep -c '^zmmailboxdctl restart') = 1 ]"
monde convert-ext inconnu
n_c=$(wc -l < "$M/journal")
attendu "conversion: l'extension dans un état inconnu, une ALERT, aucune relance" 0 \
  "ALERT conversion: zcs-ng-convert's extension is in the state 'unknown', mailboxd is not restarted for it" -- \
  "$I" configure /essai/ga6-convert-large.conf
vrai "… mailboxd pas relancé" -- bash -c "! tail -n +$((n_c + 1)) $M/journal | grep -q '^zmmailboxdctl restart'"
monde convert-ext chargee
n_c=$(wc -l < "$M/journal")
attendu "conversion: l'extension chargée (ext=loaded), configure passe" 0 "module zcs-ng-convert: running" -- \
  "$I" configure /essai/ga6-convert-large.conf
vrai "… sans ALERT sur l'extension ni relance" -- bash -c "! tail -n +$((n_c + 1)) $M/journal | grep -q '^zmmailboxdctl restart' && ! sed -n '/^== conversion: l.extension chargée .ext=loaded/,/^== /p' $OUT/sorties.log | grep -q 'ALERT conversion: l.extension'"
monde convert-ext ancien-chargee
n_c=$(wc -l < "$M/journal")
attendu "conversion: l'extension dite chargée aux anciens mots, configure passe" 0 "module zcs-ng-convert: running" -- \
  "$I" configure /essai/ga6-convert-large.conf
vrai "… sans ALERT sur l'extension ni relance" -- bash -c "! tail -n +$((n_c + 1)) $M/journal | grep -q '^zmmailboxdctl restart' && ! sed -n '/^== conversion: l.extension dite chargée aux anciens mots/,/^== /p' $OUT/sorties.log | grep -q 'ALERT conversion: l.extension'"
monde convert-ext chargee
monde front-apercu no_convert
attendu "conversion: status, le socket du webmail fermé, une ALERT" 0 \
  "ALERT conversion: the webmail's socket is not open \(front=absent\)" -- "$I" status /essai/ga6-convert-large.conf
vrai "… et le webmail sans aperçu, une autre" -- grep -q "ALERT conversion: the webmail does not preview attachments (preview=no_convert)" \
  <(section "conversion: status, le socket du webmail fermé")
monde convert-front actif
monde front-apercu replay
attendu "conversion: status, le webmail installé avant la conversion, une ALERT qui dit de rejouer configure" 0 \
  "ALERT conversion: the webmail was installed before zcs-ng-convert .*\(preview=replay\); '.* configure .*' replays it after it" -- \
  "$I" status /essai/ga6-convert-large.conf
vrai "… et rien sur le socket, ouvert" -- sans "conversion: status, le webmail installé avant la conversion" "webmail's socket"
monde front-apercu yes
attendu "conversion: status, le socket ouvert et l'aperçu en place" 0 "module zcs-ng-convert: running" -- \
  "$I" status /essai/ga6-convert-large.conf
vrai "… sans ALERT de conversion" -- sans "conversion: status, le socket ouvert et l'aperçu en place" "ALERT conversion"
dpkg --purge zcs-ng-convert zcs-ng-front > /dev/null 2>&1; rm -f /usr/sbin/zcs-ng-convert-config /usr/sbin/zcs-ng-front-config

# --- zcs-ng-gateway in MODULES (docs/installeur.md, 'fluid-ng-gateway, the MCP gateway') ------------------------
# Refused before anything with FIREWALL=non, and without zcs-ng-2fa (neither in MODULES nor installed), by check and
# by configure; configure installs it after the conversion and before the webmail, whatever the order of MODULES.
# Without the console: its own refusals would come first. With FIREWALL=externe, accepted: see below.
{ grep -v '^MIN_RAM_MB=' /essai/ga6.conf; echo "IP=$IPADDR"; echo "MIN_RAM_MB=$((MEM - 3000))"
  echo 'MODULES=zcs-ng-front zcs-ng-gateway zcs-ng-convert'; } > /essai/ga6-gateway.conf
sed 's|^FIREWALL=.*|FIREWALL=non|' /essai/ga6-gateway.conf > /essai/ga6-gateway-sans-pare-feu.conf
sed 's|^FIREWALL=.*|FIREWALL=externe|' /essai/ga6-gateway.conf > /essai/ga6-gateway-externe.conf
sed 's|^MODULES=.*|MODULES=zcs-ng-front zcs-ng-gateway zcs-ng-convert zcs-ng-2fa|' /essai/ga6-gateway.conf > /essai/ga6-gateway-2fa.conf
# The gateway out of MODULES, with FIREWALL=externe, non, then oui.
sed 's|^MODULES=.*|MODULES=zcs-ng-front zcs-ng-convert|' /essai/ga6-gateway-externe.conf > /essai/ga6-sans-gateway-externe.conf
sed 's|^MODULES=.*|MODULES=zcs-ng-front zcs-ng-convert|' /essai/ga6-gateway-sans-pare-feu.conf > /essai/ga6-sans-gateway-non.conf
sed 's|^MODULES=.*|MODULES=zcs-ng-front zcs-ng-convert|' /essai/ga6-gateway.conf > /essai/ga6-sans-gateway.conf
# With a postrm, as the real package has one: dpkg -r leaves it in rc.
paquet "$P/gateway" zcs-ng-gateway 0.1.0-zcsng1 "zimbra-proxy" "exit 0"
for m in zcs-ng-convert zcs-ng-front; do
  printf '#!/bin/bash\necho "%s-config $*" >> /essai/monde/journal\n' "$m" | outil "/usr/sbin/$m-config"
done
# The gateway's install refuses (code 3) as the real one does while 7073 is not closed to the network. Nothing listens
# on 7073 here, so only this installer's table can close it, read by firewall_closes_7073, copied whole from the
# package of this repository, which is the reference (paquets/fluid-ng-gateway/racine/usr/sbin/fluid-ng-gateway-config):
# mise-a-jour.sh compares the two before it runs this test. Its systemctl is the fake above, which knows whether the
# firewall's unit is enabled.
outil /usr/sbin/zcs-ng-gateway-config <<'EOF'
#!/bin/bash
echo "zcs-ng-gateway-config $*" >> /essai/monde/journal
FIREWALL_UNIT=fluid-ng-pare-feu.service
FIREWALL_UNIT_FORMER=zcs-ng-pare-feu.service
MTA_AUTH_PORT=7073
firewall_closes_7073() {
  local out
  command -v nft >/dev/null || return 1
  systemctl is-enabled --quiet "$FIREWALL_UNIT" || systemctl is-enabled --quiet "$FIREWALL_UNIT_FORMER" || return 1
  # The installer's table, under its new name, or under the former one until the installer renames it.
  out=$(nft -n list table inet fluid_ng 2>/dev/null || nft -n list table inet zcs_ng 2>/dev/null) || return 1
  awk -v port="$MTA_AUTH_PORT" '
    $1 == "tcp" && $2 == "dport" && $NF == "drop" && $0 !~ /saddr|daddr|iif|oif/ {
      s = $0
      sub(/^[^d]*dport[ \t]*/, "", s)
      sub(/[ \t]*(counter[ \t].*)?drop$/, "", s)
      gsub(/[{} \t]/, "", s)
      n = split(s, items, ",")
      for (i = 1; i <= n; i++) {
        if (items[i] ~ /^[0-9]+-[0-9]+$/) {
          split(items[i], r, "-")
          if (port + 0 >= r[1] + 0 && port + 0 <= r[2] + 0) found = 1
        } else if (items[i] ~ /^[0-9]+$/ && items[i] + 0 == port + 0) {
          found = 1
        }
      }
    }
    END { exit found ? 0 : 1 }' <<<"$out"
}
if [ "${1:-}" = install ] && ! firewall_closes_7073; then
  echo "zcs-ng-gateway (factice) : le port 7073 de mailboxd n'écoute pas, et le pare-feu de zcs-ng ne le ferme pas. Rien n'est installé." >&2
  exit 3
fi
exit 0
EOF
# The gateway's own reading of our table, on its listing now: firewall_closes_7073 taken from the zcs-ng-gateway-config
# installed, as cmd/gateway-vmtest/essai-vm.sh of zcs-ng-front takes it (the real one when the real package is there,
# the copy of the fake above otherwise), with the fake systemctl.
lecture_passerelle() (
  FW=$(sed -n '/^firewall_closes_7073() {$/,/^}$/p' /usr/sbin/zcs-ng-gateway-config)
  [ -n "$FW" ] || exit 2
  MTA_AUTH_PORT=7073; FIREWALL_UNIT=fluid-ng-pare-feu.service; FIREWALL_UNIT_FORMER=zcs-ng-pare-feu.service
  eval "$FW"
  firewall_closes_7073
)
# The rules of our table, one per line, without the chain's header and the counters' figures.
regles() { nft list table inet fluid_ng | sed -n 's/^\t\t//p' | grep -v '^type ' | sed 's/ counter packets [0-9]* bytes [0-9]*/ counter/'; }
# The table of FIREWALL=externe with the gateway: the loopback and 7073 alone, everything else let through.
# The listing is read whole before grep: nft writes it in many write() calls, and grep -q, quitting at its match, would
# leave nft a SIGPIPE that pipefail (this script's shell) turns into a failure of the test.
table_externe() {
  local t
  [ "$(regles | paste -sd'|' -)" = 'iif "lo" accept|tcp dport 7073 counter drop' ] \
    && t=$(nft list table inet fluid_ng) && grep -q 'policy accept;' <<<"$t"
}
unite_activee() { systemctl is-enabled --quiet fluid-ng-pare-feu.service; }
table_et_unite() { table_externe && unite_activee; }
EN_PLACE="firewall: in place, 7073 closed to the network for the MCP gateway"
ALERT_TABLE="^ALERT firewall: the table that closes 7073 for the MCP gateway is not in place"
ALERT_UNITE="^ALERT firewall: the table that closes 7073 for the MCP gateway will not be reloaded at boot: its unit \(fluid-ng-pare-feu\.service\) is not enabled: after the next boot, 7073 will be OPEN"
BOITE="whereas it must be filtered by the firewall\."
dpkg -i "$P"/gateway/*.deb "$P"/convert/*.deb "$P"/front-convert/*.deb > "$OUT/dpkg-gateway.log" 2>&1 \
  || echo "paquets zcs-ng-gateway, zcs-ng-convert et zcs-ng-front factices : échec"
attendu "passerelle avec FIREWALL=non : check refuse" 1 \
  "the MCP gateway \(zcs-ng-gateway\) requires FIREWALL=yes or FIREWALL=external: mailboxd's port 7073 must be filtered by the firewall" -- \
  "$I" check /essai/ga6-gateway-sans-pare-feu.conf
n_g=$(wc -l < "$M/journal")
attendu "passerelle avec FIREWALL=non : configure refuse, rien n'a été changé" 1 "requires FIREWALL=yes or FIREWALL=external.*Nothing has been changed" -- \
  "$I" configure /essai/ga6-gateway-sans-pare-feu.conf
vrai "… aucun module installé, et le pare-feu permanent est toujours là" -- bash -c \
  "! tail -n +$((n_g + 1)) $M/journal | grep -q -- '-config install' && nft list table inet fluid_ng > /dev/null"
vrai "passerelle : sa propre lecture tient 7073 pour fermé par la table des ports internes (FIREWALL=oui)" -- lecture_passerelle
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
attendu "passerelle sans zcs-ng-2fa (ni dans MODULES, ni installé) : check refuse" 1 \
  "the MCP gateway \(zcs-ng-gateway\) requires zcs-ng-2fa in MODULES: each authorization seals an application password, which only zcs-ng-2fa provides on a FOSS Zimbra" -- \
  "$I" check /essai/ga6-gateway.conf
n_g=$(wc -l < "$M/journal")
attendu "passerelle sans zcs-ng-2fa : configure refuse, rien n'a été changé" 1 "requires zcs-ng-2fa in MODULES.*Nothing has been changed" -- \
  "$I" configure /essai/ga6-gateway.conf
vrai "… aucun module installé" -- bash -c "! tail -n +$((n_g + 1)) $M/journal | grep -q -- '-config install'"
attendu "passerelle avec zcs-ng-2fa dans MODULES : check ne refuse pas pour elle" 1 "^0$" -- \
  bash -c "\"$I\" check /essai/ga6-gateway-2fa.conf 2>&1 | grep -c 'requires zcs-ng-2fa'"
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
attendu "passerelle avec zcs-ng-2fa installé à la main, hors de MODULES : check passe" 0 "checks: ok" -- \
  "$I" check /essai/ga6-gateway.conf
n_g=$(wc -l < "$M/journal")
attendu "passerelle : configure l'installe" 0 "module zcs-ng-gateway: installed" -- "$I" configure /essai/ga6-gateway.conf
vrai "… après la conversion, avant le webmail que MODULES nomme d'abord" -- bash -c \
  "tail -n +$((n_g + 1)) $M/journal > /tmp/jg && c=\$(grep -n '^zcs-ng-convert-config install' /tmp/jg | head -n 1 | cut -d: -f1) && g=\$(grep -n '^zcs-ng-gateway-config install' /tmp/jg | head -n 1 | cut -d: -f1) && f=\$(grep -n '^zcs-ng-front-config install' /tmp/jg | head -n 1 | cut -d: -f1) && [ -n \"\$c\" ] && [ -n \"\$g\" ] && [ -n \"\$f\" ] && [ \"\$c\" -lt \"\$g\" ] && [ \"\$g\" -lt \"\$f\" ] && [ \$(grep -c '^zcs-ng-gateway-config install' /tmp/jg) = 1 ]"
vrai "… sans argument : le nom du certificat est celui que la passerelle lit elle-même" -- \
  grep -qx 'zcs-ng-gateway-config install' /tmp/jg
# FIREWALL=oui with the gateway: status reads 7073 in the table of the internal ports, as the gateway's install does,
# and the unit's enablement; a chain flushed by hand (the table left there) and a unit disabled are faults, and
# configure repairs both, as changes.
vrai "… son status lit aussi 7073 dans la table des ports internes" -- dit "passerelle : configure l'installe" "$EN_PLACE"
nft flush chain inet fluid_ng input
attendu "passerelle avec FIREWALL=oui : status, la chaîne vidée à la main, en faute" 1 \
  "$ALERT_TABLE \(ten reads, the first: the table with no rule that drops 7073, on [0-9]+ lines\): 7073 is OPEN to the network, $BOITE '.* configure .*' sets it again$" -- \
  "$I" status /essai/ga6-gateway.conf
attendu "passerelle avec FIREWALL=oui : configure repose la chaîne vidée" 0 "^firewall: internal ports closed to the network" -- \
  "$I" configure /essai/ga6-gateway.conf
vrai "… et son status voit de nouveau 7073 fermé" -- dit "passerelle avec FIREWALL=oui : configure repose la chaîne vidée" "$EN_PLACE"
systemctl disable fluid-ng-pare-feu.service > /dev/null 2>&1
attendu "passerelle avec FIREWALL=oui : status, l'unité désactivée à la main, en faute" 1 \
  "$ALERT_UNITE to the network, $BOITE '.* configure .*' enables it again$" -- \
  "$I" status /essai/ga6-gateway.conf
vrai "… la table, toujours chargée, n'est pas en cause" -- sans "passerelle avec FIREWALL=oui : status, l'unité désactivée" "is not in place"
attendu "passerelle avec FIREWALL=oui : configure réactive l'unité" 0 "^firewall: internal ports closed to the network" -- \
  "$I" configure /essai/ga6-gateway.conf
vrai "… l'unité activée" -- unite_activee
vrai "… et son status voit 7073 fermé" -- dit "passerelle avec FIREWALL=oui : configure réactive l'unité" "$EN_PLACE"
# FIREWALL=externe (docs/installeur.md, 'Firewall' and 'fluid-ng-gateway, the MCP gateway'): accepted. configure
# replaces the table of the internal ports by one that holds the loopback and 7073 alone, before the modules, and the
# gateway's install takes 7073 for closed. status reads that table and its unit, and is at fault without them;
# configure puts them back. The gateway out of MODULES but still there, installed or removed without purge (rc), keeps
# the table, and FIREWALL=non is refused; purged, configure removes the table, on a line of its own. FIREWALL=oui then
# puts the table of the internal ports back.
attendu "passerelle avec FIREWALL=externe : check passe" 0 "checks: ok" -- "$I" check /essai/ga6-gateway-externe.conf
vrai "… sans refus de pare-feu" -- sans "passerelle avec FIREWALL=externe : check passe" "requires FIREWALL"
n_g=$(wc -l < "$M/journal")
attendu "passerelle avec FIREWALL=externe : configure ne ferme ici que 7073, et l'installe" 0 \
  "^firewall: 7073 closed to the network, for the MCP gateway; the rest left to the upstream firewall \(FIREWALL=external\)$" -- \
  "$I" configure /essai/ga6-gateway-externe.conf
vrai "… la table chargée avant l'installation de la passerelle, qui l'accepte" -- bash -c \
  "tail -n +$((n_g + 1)) $M/journal > /tmp/jg && p=\$(grep -nE '^systemctl (restart|reload) fluid-ng-pare-feu.service' /tmp/jg | head -n 1 | cut -d: -f1) && g=\$(grep -n '^zcs-ng-gateway-config install' /tmp/jg | head -n 1 | cut -d: -f1) && [ -n \"\$p\" ] && [ -n \"\$g\" ] && [ \"\$p\" -lt \"\$g\" ] && grep -q '^module zcs-ng-gateway: installed$' <(sed -n '/^== passerelle avec FIREWALL=externe : configure ne ferme/,/^== /p' $OUT/sorties.log)"
vrai "… la table ne tient que la boucle locale et 7073, policy accept" -- table_externe
vrai "… la lecture de la passerelle, sur la sortie de nft -n list, tient 7073 pour fermé" -- lecture_passerelle
vrai "… la ligne déclarée, dite par configure puis par son status, et status voit la table" -- bash -c \
  "s=\$(sed -n '/^== passerelle avec FIREWALL=externe : configure ne ferme/,/^== /p' $OUT/sorties.log) && [ \$(grep -c '^firewall: external (declared): upstream, close to the network tcp ' <<<\"\$s\") = 2 ] && grep -qx '$EN_PLACE' <<<\"\$s\""
attendu "passerelle avec FIREWALL=externe, rejoué : rien à recharger" 0 "^firewall: already up to date$" -- "$I" configure /essai/ga6-gateway-externe.conf
nft delete table inet fluid_ng
attendu "passerelle avec FIREWALL=externe : status, la table retirée à la main, en faute" 1 \
  "$ALERT_TABLE \(ten reads, the first: nft, code [0-9]+: .*\): 7073 is OPEN to whatever the firewall upstream lets through, $BOITE '.* configure .*' sets it again$" -- \
  "$I" status /essai/ga6-gateway-externe.conf
attendu "passerelle avec FIREWALL=externe : configure repose la table retirée" 0 "^firewall: 7073 closed to the network, for the MCP gateway" -- \
  "$I" configure /essai/ga6-gateway-externe.conf
nft flush chain inet fluid_ng input
attendu "passerelle avec FIREWALL=externe : status, la chaîne vidée à la main, en faute" 1 \
  "$ALERT_TABLE \(ten reads, the first: the table with no rule that drops 7073, on [0-9]+ lines\): 7073 is OPEN to whatever the firewall upstream lets through, $BOITE '.* configure .*' sets it again$" -- \
  "$I" status /essai/ga6-gateway-externe.conf
attendu "passerelle avec FIREWALL=externe : configure repose la chaîne vidée" 0 "^firewall: 7073 closed to the network, for the MCP gateway" -- \
  "$I" configure /essai/ga6-gateway-externe.conf
vrai "… la table de nouveau entière" -- table_externe
vrai "… et son status voit 7073 fermé" -- dit "passerelle avec FIREWALL=externe : configure repose la chaîne vidée" "$EN_PLACE"
systemctl disable fluid-ng-pare-feu.service > /dev/null 2>&1
attendu "passerelle avec FIREWALL=externe : status, l'unité désactivée à la main, en faute" 1 \
  "$ALERT_UNITE to whatever the firewall upstream lets through, $BOITE '.* configure .*' enables it again$" -- \
  "$I" status /essai/ga6-gateway-externe.conf
vrai "… la table, toujours chargée, n'est pas en cause" -- sans "passerelle avec FIREWALL=externe : status, l'unité désactivée" "is not in place"
attendu "passerelle avec FIREWALL=externe : configure réactive l'unité" 0 "^firewall: 7073 closed to the network, for the MCP gateway" -- \
  "$I" configure /essai/ga6-gateway-externe.conf
vrai "… l'unité activée" -- unite_activee
vrai "… et son status voit 7073 fermé" -- dit "passerelle avec FIREWALL=externe : configure réactive l'unité" "$EN_PLACE"
attendu "passerelle hors de MODULES mais installée, FIREWALL=externe : configure garde la table" 0 "^firewall: already up to date$" -- \
  "$I" configure /essai/ga6-sans-gateway-externe.conf
vrai "… sans la retirer, et son status la lit" -- bash -c \
  "s=\$(sed -n '/^== passerelle hors de MODULES mais installée, FIREWALL=externe/,/^== /p' $OUT/sorties.log) && ! grep -q 'firewall: removed' <<<\"\$s\" && grep -qx '$EN_PLACE' <<<\"\$s\" && nft list table inet fluid_ng > /dev/null"
# FIREWALL=non while the gateway is still there, out of MODULES: refused, by check and by configure, the table kept.
attendu "passerelle hors de MODULES mais installée, FIREWALL=non : check refuse" 1 \
  "the MCP gateway \(zcs-ng-gateway\) is still on this server, outside MODULES \(installed, or removed without purge\): .* Purge the gateway first \(apt purge zcs-ng-gateway\), or keep FIREWALL=yes or external$" -- \
  "$I" check /essai/ga6-sans-gateway-non.conf
attendu "passerelle hors de MODULES mais installée, FIREWALL=non : configure refuse, rien n'a été changé" 1 \
  "is still on this server, outside MODULES .*Nothing has been changed" -- "$I" configure /essai/ga6-sans-gateway-non.conf
vrai "… la table toujours là, son unité activée" -- table_et_unite
# Removed without purge, as « apt remove » leaves the real package (rc): its grants stay, and so does the table.
dpkg -r zcs-ng-gateway > /dev/null 2>&1; rm -f /usr/sbin/zcs-ng-gateway-config
vrai "passerelle retirée sans purge : dpkg la tient en rc" -- bash -c "dpkg -l zcs-ng-gateway | grep -q '^rc  *zcs-ng-gateway '"
attendu "passerelle retirée sans purge, FIREWALL=externe : configure garde la table" 0 "^firewall: already up to date$" -- \
  "$I" configure /essai/ga6-sans-gateway-externe.conf
vrai "… sans la retirer" -- sans "passerelle retirée sans purge, FIREWALL=externe" "firewall: removed"
vrai "… et son status la lit" -- dit "passerelle retirée sans purge, FIREWALL=externe" "$EN_PLACE"
attendu "passerelle retirée sans purge, FIREWALL=non : check refuse" 1 \
  "the MCP gateway \(zcs-ng-gateway\) is still on this server, outside MODULES \(installed, or removed without purge\)" -- \
  "$I" check /essai/ga6-sans-gateway-non.conf
dpkg --purge zcs-ng-gateway > /dev/null 2>&1
attendu "passerelle purgée, FIREWALL=externe : configure retire la table, sur sa propre ligne" 0 \
  "^firewall: removed \(FIREWALL=external, no more MCP gateway\): 7073 is no longer closed on this server; the application passwords whose name starts with 'MCP' stay in the accounts, to revoke from the webmail \(Connected applications\)$" -- \
  "$I" configure /essai/ga6-sans-gateway-externe.conf
vrai "… plus de table, d'unité ni de règles ; la ligne déclarée seule, sans lecture de table par status" -- bash -c \
  "! nft list table inet fluid_ng > /dev/null 2>&1 && [ ! -e /etc/systemd/system/fluid-ng-pare-feu.service ] && [ ! -e /etc/fluid-ng/pare-feu.nft ] && [ ! -e $NFTD/fluid-ng-pare-feu.conf ] && s=\$(sed -n '/^== passerelle purgée, FIREWALL=externe/,/^== /p' $OUT/sorties.log) && [ \$(grep -c '^firewall: external (declared): upstream' <<<\"\$s\") = 2 ] && ! grep -q 'firewall: in place\|ALERT firewall\|firewall: missing' <<<\"\$s\""
attendu "passerelle partie : FIREWALL=oui de nouveau, la table des ports internes reposée" 0 "^firewall: internal ports closed to the network" -- \
  "$I" configure /essai/ga6-sans-gateway.conf
dpkg --purge zcs-ng-convert zcs-ng-front > /dev/null 2>&1
rm -f /usr/sbin/zcs-ng-convert-config /usr/sbin/zcs-ng-front-config

# A first installation, with the console: Zimbra absent (its zmcontrol set aside), the proxy down and without its
# administration port, apt-daily and dpkg at work for a few seconds.
unite apt-daily.timer "enabled active 0"; unite apt-daily-upgrade.timer "enabled active 0"
mv /opt/zimbra/bin/zmcontrol /essai/zmcontrol.de-cote
kill "$WEB_PID"; wait "$WEB_PID" 2> /dev/null
pkill -f 'admin-9071'; rm -f "$M/nginx.conf.web"
f=$M/attr.s.$FQDN; grep -v '^zimbraReverseProxyAdminEnabled: ' "$f" > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"
printf '#!/bin/sh\n' | outil /usr/sbin/rsyslogd
# install.sh stops by itself, with its own refusal and no failure line of zmsetup (a cause the installer does not know): its last lines are said (wrapped on the
# screens), the cause is named, and what the installation set up (apt's timers) is said to be still suspended.
echo "IP=$IPADDR" >> /essai/neuve.conf
monde hosts-exige 1
touch "$M/install-refus"
attendu "première installation : install.sh refuse de lui-même (code 1, sans journal de zmsetup)" 1 \
  "ERROR: install.sh: stopped by itself with code 1; what it said last: " -- \
  "$I" install /essai/neuve.conf
section "première installation : install.sh refuse de lui-même" > /tmp/refus
vrai "… ses dernières lignes dites, mots de passe masqués" -- bash -c \
  "grep -qF 'last lines of /root/fluid-ng-installer/install.log (passwords masked):' /tmp/refus && grep -qF 'ERROR: Zimbra installation requires something else (essai)' /tmp/refus && grep -qF 'line two of the refusal' /tmp/refus"
vrai "… les minuteries d'apt dites toujours suspendues, les réponses effacées" -- bash -c \
  "grep -qF 'still suspended, an installation that succeeds (install) puts them back' /tmp/refus && [ ! -e /root/fluid-ng-installer/zmconfig ]"
rm -f "$M/install-refus"
# The hosts file as a fresh Ubuntu image has it, « 127.0.0.1 localhost » only: the name is right (given by IP= here, the DNS
# of a real machine), install.sh refuses the file; the installation writes the line itself, said, with a dated copy.
cp /etc/hosts /tmp/hosts.neuve-avant
# A real machine's DNS gives hostname -f its answer without a line of the hosts file; the container has no DNS: hostname -f answers.
HOSTNAME_REEL=$(command -v hostname)
printf '#!/bin/sh\nif [ "$1" = -f ]; then echo %s; else exec %s "$@"; fi\n' "$FQDN" "$HOSTNAME_REEL" > /usr/local/sbin/hostname; chmod 755 /usr/local/sbin/hostname
grep -vwF -e "$FQDN" /tmp/hosts.neuve-avant > /tmp/hosts.neuve-sans; cat /tmp/hosts.neuve-sans > /etc/hosts
vrai "avant : le fichier des hôtes n'a plus de ligne pour le nom" -- bash -c "! grep -qwF '$FQDN' /etc/hosts"
attendu "check : le fichier des hôtes sans la ligne du nom, la ligne qui sera écrite est dite, rien n'est écrit" 0 \
  "put in: $IPADDR $FQDN $H" -- "$I" check /essai/neuve.conf
vrai "… le fichier n'a pas bougé" -- cmp -s /tmp/hosts.neuve-sans /etc/hosts
touch "$M/install-abandon"
t0=$SECONDS
attendu "première installation : zmmyinit abandonne, install.sh reste pendu" 1 \
  "ERROR: install.sh: zmmyinit cannot reach MariaDB and gives up: \* Failed to connect to mysql\.\.\.giving up!; install.sh stopped, with what it was still running \([0-9]+ processes\); see /tmp/zmsetup\.[0-9-]+\.log and /root/fluid-ng-installer/install\.log$" -- \
  "$I" install /essai/neuve.conf
vrai "… en moins d'une minute, sans attendre la borne" -- test $((SECONDS - t0)) -lt 60
vrai "… plus rien de ce qu'install.sh lançait" -- bash -c "! pgrep -f '[s]leep 3602'"
section "première installation : zmmyinit abandonne" > /tmp/abandon
J_ABANDON=$(grep -o '/tmp/zmsetup\.[0-9-]*\.log' /tmp/abandon | head -n 1)
vrai "… les dernières lignes du journal de zmsetup, le mot de passe tiré masqué" -- bash -c \
  "grep -qF 'Error: *** refused' /tmp/abandon && grep -qF 'zmprov createAccount' /tmp/abandon && ! grep -qE '[0-9a-f]{36}' /tmp/abandon && ! grep -qE '[0-9a-f]{36}' /var/log/fluid-ng-installer.log"
vrai "… ce journal remis en 0600, les réponses effacées, minuteries d'apt toujours suspendues" -- bash -c \
  "[ -n '$J_ABANDON' ] && [ \"\$(stat -c %a '$J_ABANDON')\" = 600 ] && [ ! -e /root/fluid-ng-installer/zmconfig ] && grep -qF 'still suspended, an installation that succeeds (install) puts them back' /tmp/abandon"
vrai "… le fichier des hôtes a reçu la ligne du nom, dite avec sa copie datée, que install.sh a lue (hosts-exige)" -- bash -c \
  "grep -qx '$IPADDR $FQDN $H' /etc/hosts && ls /etc/hosts.fluid-ng-* > /dev/null && cmp -s \$(ls /etc/hosts.fluid-ng-* | head -n 1) /tmp/hosts.neuve-sans && grep -qE 'hosts file: /etc/hosts rewritten for install.sh, the copy of before is /etc/hosts.fluid-ng-[0-9]{8}-[0-9]{6}' /tmp/abandon"
rm -f "$M/install-abandon" "$J_ABANDON" /usr/local/sbin/hostname
touch "$M/install-echoue"
attendu "première installation : install.sh en échec" 1 "still suspended, an installation that succeeds \(install\) puts them back \(by hand: rm -f /etc/systemd/system/apt-daily\.timer\.d/fluid-ng-installer\.conf /etc/systemd/system/apt-daily-upgrade\.timer\.d/fluid-ng-installer\.conf && systemctl daemon-reload && systemctl start apt-daily.timer apt-daily-upgrade.timer\)" -- \
  "$I" install /essai/neuve.conf
vrai "… check a dit d'emblée le premier jour de la semaine, lundi par défaut" -- grep -qF \
  "calendar: the week will start on Monday (FIRST_DAY_OF_WEEK=1, class of service default)" <(section "première installation : install.sh en échec")
attendu "check d'une première installation avec FIRST_DAY_OF_WEEK=0" 0 "calendar: the week will start on Sunday \\(FIRST_DAY_OF_WEEK=0" -- \
  "$I" check /essai/dimanche.conf
vrai "… check a dit d'emblée que configure ouvrira le port d'administration de la console" -- grep -q \
  "console: configure will open the proxy's administration port (zimbraReverseProxyAdminEnabled TRUE)" <(section "première installation : install.sh en échec")
vrai "… minuteries d'apt suspendues, ce qu'elles étaient noté à part" -- bash -c \
  "grep -qx 'APT_TIMERS=apt-daily.timer:enabled:active apt-daily-upgrade.timer:enabled:active' /root/fluid-ng-installer/apt-minuteries && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = 'enabled inactive 0|enabled inactive 0' ]"
vrai "… par les drop-ins" -- dropins 2
attendu "status après l'échec : il dit les minuteries suspendues" 1 "apt timers: suspended .*apt-minuteries" -- "$I" status /essai/neuve.conf
rm -f "$M/install-echoue"
unite apt-daily.service "static active 0"
( sleep 10; unite apt-daily.service "static inactive 0" ) &
verrou_dpkg
( sleep 10; kill "$DPKG_PID" ) &
n_j=$(wc -l < "$M/journal")
attendu "première installation, la cause corrigée : apt attendu, puis install, configure, status" 0 "apt timers: put back as before" -- \
  "$I" install /essai/neuve.conf
vrai "première installation : la liste prise dans l'archive" -- grep -qx 'zimbra-core 10.1.21.GA.6.UBUNTU22.64+zcsng1' "$GA_LIST"
vrai "… et le pin dit par configure" -- grep -qF 'GA pin: 11 package(s) held at their version' <(section 'première installation, la cause corrigée')
vrai "… dans configure, le pare-feu d'abord, puis le réglage et la régénération du proxy, et 9071 ne s'ouvre qu'après" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal > /tmp/j && p=\$(grep -nE '^systemctl (restart|reload) fluid-ng-pare-feu.service' /tmp/j | head -n 1 | cut -d: -f1) && g=\$(grep -n '^zmproxyconfgen' /tmp/j | head -n 1 | cut -d: -f1) && o=\$(grep -n '^zmproxyctl : 9071 ouvert' /tmp/j | head -n 1 | cut -d: -f1) && [ \"\$p\" -lt \"\$g\" ] && [ \"\$g\" -lt \"\$o\" ]"
wait "$DPKG_PID" 2> /dev/null
vrai "… elle a attendu apt sans refuser, en disant qui le tient : le verrou de dpkg (PID, commande) et apt-daily.service" -- bash -c \
  "sed -n '/^== première installation, la cause corrigée/,/^== /p' $OUT/sorties.log > /tmp/attente && grep -Eq \"apt is busy, waiting for it to finish: lock /var/lib/dpkg/lock-frontend held by $DPKG_PID (/usr/bin/)?python3 -I -c import fcntl, sys, time\" /tmp/attente && grep -q \"apt is busy, waiting for it to finish: .* ; apt-daily.service running\" /tmp/attente"
vrai "… zimbraReverseProxyAdminEnabled TRUE posé par configure, la console installée, le proxy écoute sur 9071" -- bash -c \
  "grep -qx 'zimbraReverseProxyAdminEnabled: TRUE' $M/attr.s.$FQDN && grep -q 'setting: zimbraReverseProxyAdminEnabled = TRUE' /tmp/attente && grep -q 'module zcs-ng-admin: installed' /tmp/attente && grep -q 'console: the proxy listens on 9071' /tmp/attente"
vrai "… la classe de service default commence la semaine le lundi, et la ligne le dit" -- bash -c \
  "grep -qx 'zimbraPrefCalendarFirstDayOfWeek: 1' $M/attr.c.default && grep -qF 'setting: zimbraPrefCalendarFirstDayOfWeek = 1 (Monday, service class default)' /tmp/attente"
vrai "… minuteries d'apt comme avant, relevé effacé" -- bash -c \
  "[ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = 'enabled active 0|enabled active 0' ] && [ ! -e /root/fluid-ng-installer/apt-minuteries ]"

# The administrator changes the class afterwards: install run again leaves it so.
monde attr.c.default "zimbraPrefCalendarFirstDayOfWeek: 4"
attendu "install rejoué après la première installation" 0 "Zimbra already there, step skipped" -- "$I" install /essai/neuve.conf
vrai "… la classe de service default garde le jeudi de l'administrateur" -- grep -qx 'zimbraPrefCalendarFirstDayOfWeek: 4' "$M/attr.c.default"
vrai "… et install rejoué ne la nomme pas" -- sans "install rejoué après la première" "zimbraPrefCalendarFirstDayOfWeek"

flock "$ST/../verrou" sleep 5 &
verrou=$!
sleep 1
attendu "un seul passage à la fois" 1 "another run" -- "$I" configure /essai/ga6.conf
# Only this job: a bare wait would also wait for the tee of the log, which never ends.
wait "$verrou"

# --- Our packages behind the repository: an upgrade leaves none behind (decided 2026-11-09) ----------------------
# Installed: a library and a tool of ours at 1.0, an old package, and one held by the administrator. Our repository,
# pinned at 1001, has them higher. zimbra-essai-lib's postinst notes in the journal whether Zimbra was stopped.
DEPOT_M=/essai/depot-montee
depot_montee() { # depot_montee « name|version|Depends|Conflicts »…
  local spec n v dep c d f
  rm -rf "$DEPOT_M"; mkdir -p "$DEPOT_M"; chmod 755 /essai "$DEPOT_M"
  for spec in "$@"; do
    IFS='|' read -r n v dep c <<<"$spec"
    d=$(mktemp -d); mkdir -p "$d/DEBIAN"
    { echo "Package: $n"; echo "Version: $v"; echo "Architecture: amd64"; echo "Maintainer: essai <essai@example.invalid>"
      [ -n "$dep" ] && echo "Depends: $dep"; [ -n "$c" ] && echo "Conflicts: $c"; echo "Description: paquet factice du dépôt"; } > "$d/DEBIAN/control"
    if [ "$n" = zimbra-essai-lib ] || [ "$n" = zimbra-essai-rev ]; then
      printf '#!/bin/sh\necho "postinst %s %s, Zimbra : $(cat /essai/monde/services)" >> /essai/monde/journal\n' "$n" "$v" > "$d/DEBIAN/postinst"
      chmod 755 "$d/DEBIAN/postinst"
    fi
    dpkg-deb --root-owner-group -Zxz --build "$d" "$DEPOT_M/${n}_${v}_amd64.deb" > /dev/null; rm -rf "$d"
  done
  for f in "$DEPOT_M"/*.deb; do
    dpkg-deb -f "$f"; echo "Filename: ./$(basename "$f")"; echo "Size: $(stat -c %s "$f")"
    echo "SHA256: $(sha256sum "$f" | cut -d' ' -f1)"; echo
  done > "$DEPOT_M/Packages"
  printf 'Origin: zcs-ng\nLabel: zcs-ng\nSuite: essai\nCodename: essai\nSHA256:\n %s %s Packages\n' \
    "$(sha256sum "$DEPOT_M/Packages" | cut -d' ' -f1)" "$(stat -c %s "$DEPOT_M/Packages")" > "$DEPOT_M/Release"
  echo "deb [trusted=yes] file:$DEPOT_M ./" > /etc/apt/sources.list.d/essai-depot-montee.list
  printf 'Package: zimbra-* zcs-ng-*\nPin: release o=zcs-ng\nPin-Priority: 1001\n' > /etc/apt/preferences.d/essai-depot-montee
  apt-get -q update -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts=/etc/apt/sources.list.d \
    -o APT::List-Cleanup=0 > "$OUT/depot-montee-update.log" 2>&1
}
version() { dpkg-query -W -f='${db:Status-Abbrev}${Version}' "$1" 2>/dev/null | tr -s ' ' ' '; }
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga7.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga7.tgz" | cut -d' ' -f1)|" \
  /essai/neuve.conf > /essai/montee.conf
echo 'SPELL=non' >> /essai/montee.conf
paquet "$P/montee" zimbra-essai-lib 1.0; paquet "$P/montee" zcs-ng-outil 1.0 "zimbra-essai-lib"
paquet "$P/montee" zimbra-essai-tenu 1.0; paquet "$P/montee" zimbra-essai-vieux 1.0; paquet "$P/montee" zcs-ng-coeur 1.0
dpkg -i "$P"/montee/*.deb > "$OUT/dpkg-montee.log" 2>&1 || echo "paquets factices de la montée : échec"
apt-mark hold zimbra-essai-tenu > /dev/null
SANS_CONFLIT=("zimbra-essai-lib|1.1||" "zcs-ng-outil|1.1|zimbra-essai-lib (>= 1.1)|" "zimbra-essai-tenu|1.1||")
# A module whose new version wants the new archive's core, which our repository has too, the GA's pin holding it at
# the installed GA's version: what a test VM showed from the GA 112 to the 113. upgrade brings the module up after
# install.sh; prepare-upgrade simulates it there.
G6=10.1.21.GA.6.UBUNTU22.64+zcsng1; G7=10.1.21.GA.7.UBUNTU22.64+zcsng1
COEUR=("zcs-ng-coeur|1.1|zimbra-core (>= $G7)|" "zimbra-core|$G7||")
depot_montee "${SANS_CONFLIT[@]}"
attendu "status : nos paquets en retard sur le dépôt, une alerte qui les nomme, le hold dit à part" 0 \
  "ALERT repository packages: 2 behind the repository: zcs-ng-outil zimbra-essai-lib .*repository packages: held by the administrator \(hold\), left behind: zimbra-essai-tenu" -- \
  bash -c "\"$I\" status /essai/montee.conf | paste -sd' '"
depot_montee "zimbra-essai-lib|1.1||" "zcs-ng-outil|1.1|zimbra-essai-lib (>= 1.1)|zimbra-essai-vieux" "zimbra-essai-tenu|1.1||"
attendu "prepare-upgrade : une montée qui retirerait un paquet installé, refus" 1 \
  "repository packages: the upgrade would remove zimbra-essai-vieux .*the package changes planned for upgrade would be refused; nothing has been closed" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/montee.conf | paste -sd' '"
vrai "… ni état, ni fermeture, Zimbra en marche, rien de monté" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services && [ '$(version zimbra-essai-lib)' = 'ii 1.0' ]"
# A zimbra-* of the repository that wants the new archive's core: upgrade would bring it up before install.sh, on the
# installed GA, Zimbra stopped, and stop there. prepare-upgrade refuses it, before closing anything.
depot_montee "zimbra-essai-lib|1.1|zimbra-core (>= $G7)|" "zcs-ng-outil|1.1|zimbra-essai-lib (>= 1.1)|" \
  "zimbra-essai-tenu|1.1||" "${COEUR[@]}"
attendu "prepare-upgrade : un zimbra-* du dépôt qui veut le cœur de la nouvelle archive, refus" 1 \
  "repository packages: apt simulation failed, see [^ ]*/simulation-paquets .*the package changes planned for upgrade would be refused; nothing has been closed" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/montee.conf | paste -sd' '"
vrai "… ni état, ni fermeture, Zimbra en marche, rien de monté" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services && [ '$(version zimbra-essai-lib)' = 'ii 1.0' ]"
depot_montee "${SANS_CONFLIT[@]}" "${COEUR[@]}"
vrai "le cœur de la GA.7 au dépôt, tenu en GA.6 par le pin de la GA" -- bash -c \
  "LC_ALL=C apt-cache policy zimbra-core > /tmp/pc; grep -qF ' *** $G6 1002' /tmp/pc && grep -qF '     $G7 1001' /tmp/pc"
attendu "prepare-upgrade GA.6 vers GA.7 : la montée simulée passe" 0 \
  "repository packages: 3 behind, upgrade will upgrade them \(simulation: before install\.sh, 1 installed or updated ; after install\.sh, with the archive's packages, 2 module\(s\) upgraded ; no downgrade and no removal\)" -- \
  "$I" prepare-upgrade /essai/montee.conf
vrai "… les modules simulés avec le cœur de l'archive : zcs-ng-coeur 1.1 sur zimbra-core GA.7" -- bash -c \
  "f=\$(sed -n 's/^DIR=//p' $ST/etat)/simulation-paquets-modules; grep -qF 'Inst zcs-ng-coeur [1.0] (1.1 ' \$f && grep -qF 'Inst zimbra-core [$G6] ($G7 ' \$f"
# Once the window is open, the repository changes: the tool now conflicts with the old package. The library still
# goes up before install.sh, Zimbra stopped since prepare-upgrade; the tool, after install.sh, is refused.
depot_montee "zimbra-essai-lib|1.1||" "zcs-ng-outil|1.1|zimbra-essai-lib (>= 1.1)|zimbra-essai-vieux" "zimbra-essai-tenu|1.1||" \
  "${COEUR[@]}"
n_j=$(wc -l < "$M/journal")
attendu "upgrade : la bibliothèque montée avant install.sh, Zimbra arrêté ; le module refusé après, échec" 1 \
  "repository packages: the upgrade would remove zimbra-essai-vieux" -- "$I" upgrade /essai/montee.conf
vrai "… zimbra-essai-lib en 1.1, monté Zimbra arrêté, sans arrêt ni démarrage de plus" -- bash -c \
  "[ '$(version zimbra-essai-lib)' = 'ii 1.1' ] && tail -n +$((n_j + 1)) $M/journal > /tmp/jm && grep -qx 'postinst zimbra-essai-lib 1.1, Zimbra : arret' /tmp/jm && ! grep -q '^zmcontrol stop' /tmp/jm"
section 'upgrade : la bibliothèque montée avant' > /tmp/sec-montee
vrai "… la ligne de la montée avant celle d'install.sh" -- bash -c \
  "a=\$(grep -n 'repository packages: 1 zimbra-\\* upgraded (zimbra-essai-lib)' /tmp/sec-montee | cut -d: -f1); b=\$(grep -n 'upgrade: install.sh' /tmp/sec-montee | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ]"
vrai "… état failed-packages, zcs-ng-outil et zcs-ng-coeur restés en 1.0" -- bash -c \
  "[ '$(etat)' = failed-packages ] && [ '$(version zcs-ng-outil)' = 'ii 1.0' ] && [ '$(version zcs-ng-coeur)' = 'ii 1.0' ]"
# Corrected, and a newer library meanwhile: the resumed upgrade stops Zimbra for it, starts it again, then the tool.
depot_montee "zimbra-essai-lib|1.2||" "zcs-ng-outil|1.1|zimbra-essai-lib (>= 1.1)|" "zimbra-essai-tenu|1.1||" "${COEUR[@]}"
n_j=$(wc -l < "$M/journal")
attendu "upgrade reprend : la bibliothèque, Zimbra arrêté puis relancé, puis le module" 0 "Upgrade done" -- \
  "$I" upgrade /essai/montee.conf
vrai "… zmcontrol stop, la bibliothèque montée Zimbra arrêté, puis zmcontrol start qui réussit" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal > /tmp/jm && s=\$(grep -n '^zmcontrol stop' /tmp/jm | tail -n 1 | cut -d: -f1) && p=\$(grep -n '^postinst zimbra-essai-lib 1.2, Zimbra : arret$' /tmp/jm | cut -d: -f1) && r=\$(grep -n '^zmcontrol start' /tmp/jm | tail -n 1 | cut -d: -f1) && [ \"\$s\" -lt \"\$p\" ] && [ \"\$p\" -lt \"\$r\" ] && grep -qx marche $M/services"
section 'upgrade reprend : la bibliothèque' > /tmp/sec-reprise
vrai "… les lignes de l'installeur : arrêt, 1 zimbra-*, démarrage, 2 modules, aucun en retard ; le hold nommé" -- bash -c \
  "grep -q 'repository packages: stopping Zimbra while 1 zimbra-\\* package(s) are upgraded' /tmp/sec-reprise && grep -q 'repository packages: 1 zimbra-\\* upgraded (zimbra-essai-lib)' /tmp/sec-reprise && grep -q 'repository packages: starting Zimbra' /tmp/sec-reprise && grep -q 'repository packages: 2 module(s) upgraded (zcs-ng-coeur zcs-ng-outil)' /tmp/sec-reprise && grep -q 'repository packages: 3 upgraded, none behind' /tmp/sec-reprise && grep -q 'held by the administrator (hold), left behind: zimbra-essai-tenu' /tmp/sec-reprise"
vrai "… en ii : zimbra-essai-lib 1.2, zcs-ng-outil 1.1 ; zimbra-essai-tenu tenu en 1.0" -- bash -c \
  "[ '$(version zimbra-essai-lib)' = 'ii 1.2' ] && [ '$(version zcs-ng-outil)' = 'ii 1.1' ] && [ '$(version zimbra-essai-tenu)' = 'hi 1.0' ]"
vrai "… zcs-ng-coeur en 1.1, monté après le zimbra-core de l'archive (dpkg.log)" -- bash -c \
  "[ '$(version zcs-ng-coeur)' = 'ii 1.1' ] && a=\$(grep -nF ' upgrade zimbra-core:amd64 $G6 $G7' /var/log/dpkg.log | tail -n 1 | cut -d: -f1) && b=\$(grep -nF ' upgrade zcs-ng-coeur:amd64 1.0 1.1' /var/log/dpkg.log | tail -n 1 | cut -d: -f1) && [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ]"
vrai "… status : plus aucun des nôtres en retard, le hold dit" -- bash -c \
  "\"$I\" status /essai/montee.conf > /tmp/sm; ! grep -q 'ALERT repository packages' /tmp/sm && grep -q 'left behind: zimbra-essai-tenu' /tmp/sm"
attendu "reopen après la montée" 0 "reopened" -- "$I" reopen /essai/montee.conf
apt-mark unhold zimbra-essai-tenu > /dev/null
dpkg --purge zcs-ng-outil zcs-ng-coeur zimbra-essai-lib zimbra-essai-tenu zimbra-essai-vieux > /dev/null 2>&1
rm -rf "$DEPOT_M" /etc/apt/sources.list.d/essai-depot-montee.list /etc/apt/preferences.d/essai-depot-montee

# --- Our zimbra-* above our repository: upgrade aligns those whose revision alone differs (docs/installeur.md) -------
# Installed as from Zimbra's mirror (1zimbra8.8b1); our repository, pinned at 1001, a revision below
# (1zimbra8.7b1+zcsng1): apt-get upgrade would take them down. Five cases: the revision alone differs (aligned before
# install.sh, Zimbra stopped); a higher upstream version (kept, ALERT); a package that keeps data on disk (never
# aligned); an alignment that would remove a package, or take down one more (prepare-upgrade refuses); a package of
# the GA, held at 1002, above the repository the same way (it does not move, and is not named).
# The kept ones are held at their version by 00-fluid-ng-above, which prepare-upgrade writes before its
# simulations. The archive's zimbra-store makes install.sh ask the repository for zimbra-bdb-essai by name, and for a
# component that depends on it, as zimbra-ldap-components on zimbra-lmdb: without the pin, apt would take it down
# (a witness says so). A component that wants it lower (« = », Breaks) is refused by name, before anything closes.
R=1zimbra8.8b1; O=1zimbra8.7b1+zcsng1; RR='1zimbra8\.8b1'; OR='1zimbra8\.7b1\+zcsng1'
z=$A/src/zcs-ga8
PKGS="$SANS_CORRECTEUR" serie "$z/packages" 10.1.21.GA.8.UBUNTU22.64+zcsng1 zimbra-nouveau
paquet "$z/packages" zimbra-essai-ga "2.0-$R"
paquet "$z/packages" zimbra-store 10.1.21.GA.8.UBUNTU22.64+zcsng1 \
  "zimbra-core (= 10.1.21.GA.8.UBUNTU22.64+zcsng1), zimbra-nouveau, zimbra-essai-components, zimbra-bdb-essai"
echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
tar -C "$A/src" -czf "$A/ga8.tgz" zcs-ga8; rm -rf "$z"
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga8.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga8.tgz" | cut -d' ' -f1)|" \
  /essai/neuve.conf > /essai/dessus.conf
echo 'SPELL=non' >> /essai/dessus.conf
paquet "$P/dessus" zimbra-essai-rev "2.0-$R"; paquet "$P/dessus" zimbra-essai-amont "3.0-$R"
paquet "$P/dessus" zimbra-bdb-essai "5.2-$R"; paquet "$P/dessus" zimbra-essai-retrait "1.0-$R"
paquet "$P/dessus" zimbra-essai-garde 1.0
# The component, at the repository's version, and the same fields as there.
paquet "$P/dessus" zimbra-essai-components "1.0-$O" "zimbra-bdb-essai (>= 5.0)"
dpkg -i "$P"/dessus/*.deb > "$OUT/dpkg-dessus.log" 2>&1 || echo "paquets factices au-dessus du dépôt : échec"
COMP="zimbra-essai-components|1.0-$O|zimbra-bdb-essai (>= 5.0)|"
BASE0=("zimbra-essai-amont|2.0-$O||" "zimbra-essai-ga|2.0-$O||" "zimbra-nouveau|10.1.21.GA.6.UBUNTU22.64+zcsng1||")
BASE=("${BASE0[@]}" "zimbra-bdb-essai|5.2-$O||" "$COMP")
DESSUS=("${BASE[@]}" "zimbra-essai-rev|2.0-$O||" "zimbra-essai-retrait|1.0-$O||")
depot_montee "${DESSUS[@]}"
vrai "témoin : zimbra-nouveau, de la GA.7, tenu en 1002 au-dessus de notre GA.6" -- bash -c \
  "LC_ALL=C apt-cache policy zimbra-nouveau > /tmp/pn; grep -q ' \*\*\* 10.1.21.GA.7.UBUNTU22.64+zcsng1 1002' /tmp/pn && grep -q '^     10.1.21.GA.6.UBUNTU22.64+zcsng1 1001' /tmp/pn"
attendu "status : quatre zimbra-* au-dessus du dépôt, une alerte qui les nomme" 0 \
  "ALERT repository packages: 4 above our repository, which apt-get upgrade would downgrade: .*zimbra-essai-rev 2\.0-$RR -> 2\.0-$OR.*; upgrade aligns those whose revision alone differs" -- \
  "$I" status /essai/dessus.conf
section 'status : quatre zimbra-' | grep 'above our repository' > /tmp/sd
vrai "… les quatre nommés ; zimbra-nouveau, de la GA, ni nommé ni compté" -- bash -c \
  "grep -q 'zimbra-essai-amont 3.0-$R -> 2.0-$O' /tmp/sd && grep -q 'zimbra-bdb-essai 5.2-$R -> 5.2-$O' /tmp/sd && grep -q 'zimbra-essai-retrait 1.0-$R -> 1.0-$O' /tmp/sd && ! grep -q zimbra-nouveau /tmp/sd"
depot_montee "${BASE[@]}" "zimbra-essai-rev|2.0-$O||" "zimbra-essai-retrait|1.0-$O||zimbra-essai-garde"
attendu "prepare-upgrade : un alignement qui retirerait un paquet installé, refus" 1 \
  "repository packages: the alignment would remove zimbra-essai-garde .*the package changes planned for upgrade would be refused; nothing has been closed" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/dessus.conf | paste -sd' '"
vrai "… ni état, ni fermeture, Zimbra en marche, rien d'aligné ni de retiré" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services && [ '$(version zimbra-essai-rev)' = 'ii 2.0-$R' ] && [ '$(version zimbra-essai-garde)' = 'ii 1.0' ]"
vrai "… le pin des gardés posé avant les simulations, et laissé : les deux à leur version, en 1002, fichier de root en 0644" -- bash -c \
  "grep -qF 'repository packages: 2 kept above our repository, held at their installed version ($AP): zimbra-bdb-essai zimbra-essai-amont' $OUT/sorties.log && [ \$(grep -c '^Pin-Priority: 1002\$' $AP) = 2 ] && [ \"\$(stat -c '%a %U' $AP)\" = '644 root' ]"
vrai "… apt-cache policy : zimbra-essai-amont et zimbra-bdb-essai candidats à leur version installée, en 1002" -- bash -c \
  "$(declare -f tenu); AP=$AP; tenu zimbra-essai-amont 3.0-$R && tenu zimbra-bdb-essai 5.2-$R"
depot_montee "${BASE[@]}" "zimbra-essai-rev|2.0-$O|zimbra-essai-amont (<< 3.0)|" "zimbra-essai-retrait|1.0-$O||"
attendu "prepare-upgrade : un alignement qui voudrait plus bas un paquet gardé, refus qui nomme la dépendance" 1 \
  "repository packages: the alignment: refusal, a package kept above our repository, which 00-fluid-ng-above holds at its version, is wanted elsewhere: zimbra-essai-rev Depends: zimbra-essai-amont \(< 3\.0\), held at 3\.0-$RR\. Nothing is downgraded behind your back: .*the package changes planned for upgrade would be refused; nothing has been closed" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/dessus.conf | paste -sd' '"
vrai "… ni état, ni fermeture, zimbra-essai-amont toujours en 3.0" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && [ '$(version zimbra-essai-amont)' = 'ii 3.0-$R' ]"
# A component of the repository that wants the kept package lower: « = », then a Breaks. Refused by the components'
# simulation, which names it; nothing closed, nothing moved.
depot_montee "${BASE0[@]}" "zimbra-bdb-essai|5.2-$O||" "zimbra-essai-components|1.1-$O|zimbra-bdb-essai (= 5.2-$O)|" \
  "zimbra-essai-rev|2.0-$O||" "zimbra-essai-retrait|1.0-$O||"
attendu "prepare-upgrade : un composant qui veut zimbra-bdb-essai à la version du dépôt (=), refus qui le nomme" 1 \
  "apt simulation of the components: refusal, a package kept above our repository, which 00-fluid-ng-above holds at its version, is wanted elsewhere: zimbra-essai-components Depends: zimbra-bdb-essai \(= 5\.2-$OR\), held at 5\.2-$RR\. .*apt simulation failed; only the apt source and the pin of the packages kept above the repository may have changed" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/dessus.conf | paste -sd' '"
vrai "… témoin : sans le pin, apt l'aurait descendu avec le composant" -- bash -c \
  "$(declare -f sans_pin); AP=$AP; sans_pin install zimbra-essai-components | grep -q '^Inst zimbra-bdb-essai \[5.2-$R\] (5.2-$O '"
depot_montee "${BASE0[@]}" "zimbra-bdb-essai|5.2-$O||" "zimbra-essai-components|1.1-$O||zimbra-bdb-essai (>> 5.2-$O)" \
  "zimbra-essai-rev|2.0-$O||" "zimbra-essai-retrait|1.0-$O||"
attendu "prepare-upgrade : un composant qui casse zimbra-bdb-essai au-dessus du dépôt (Breaks par Conflicts), refus qui le nomme" 1 \
  "apt simulation of the components: refusal, a package kept above our repository, which 00-fluid-ng-above holds at its version, is wanted elsewhere: zimbra-essai-components Conflicts: zimbra-bdb-essai \(> 5\.2-$OR\), held at 5\.2-$RR\. Nothing is downgraded behind your back" -- \
  bash -c "set -o pipefail; \"$I\" prepare-upgrade /essai/dessus.conf | paste -sd' '"
vrai "… ni état, ni fermeture, zimbra-bdb-essai toujours en 5.2-$R, le composant en 1.0" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && [ '$(version zimbra-bdb-essai)' = 'ii 5.2-$R' ] && [ '$(version zimbra-essai-components)' = 'ii 1.0-$O' ]"
depot_montee "${DESSUS[@]}"
attendu "prepare-upgrade GA.7 vers GA.8 : l'alignement simulé passe" 0 \
  "repository packages: 2 above the repository, upgrade will align them \(only the revision changes\): .*\(simulation: 2 installed or updated, no other downgrade and no removal\)" -- \
  "$I" prepare-upgrade /essai/dessus.conf
section 'prepare-upgrade GA.7 vers GA.8 : l' > /tmp/sp
vrai "… les deux gardés, chacun par une ALERT, sa raison et le pin ; rien de la GA" -- bash -c \
  "grep -qF 'ALERT repository packages: zimbra-essai-amont installed at 3.0-$R, above our 2.0-$O, kept (higher upstream version); held at its version by 00-fluid-ng-above, the repository recipe is what must go up' /tmp/sp && grep -qF 'ALERT repository packages: zimbra-bdb-essai installed at 5.2-$R, above our 5.2-$O, kept (data on disk, never aligned); held at its version by 00-fluid-ng-above' /tmp/sp && ! grep 'repository packages' /tmp/sp | grep -q 'zimbra-essai-ga\|zimbra-nouveau'"
vrai "… le pin déjà là, redit ; la demande d'install.sh simulée : le composant et zimbra-bdb-essai, déjà à jour, rien de descendu" -- bash -c \
  "grep -qF 'repository packages: 2 kept above our repository, already held at their installed version ($AP): zimbra-bdb-essai zimbra-essai-amont' /tmp/sp && grep -qF 'apt simulation of the components: 2 package(s) requested from the repository, 0 installed or updated, no downgrade and no removal' /tmp/sp"
vrai "… témoin : sans le pin, la même demande descendrait zimbra-bdb-essai (le cas de la VM GA.10)" -- bash -c \
  "$(declare -f sans_pin); AP=$AP; sans_pin install zimbra-essai-components zimbra-bdb-essai > /tmp/tsp; grep -q '^The following packages will be DOWNGRADED' /tmp/tsp && grep -q '^Inst zimbra-bdb-essai \[5.2-$R\] (5.2-$O ' /tmp/tsp"
n_j=$(wc -l < "$M/journal")
attendu "upgrade GA.7 vers GA.8 : deux alignés avant install.sh, deux gardés" 0 "Upgrade done" -- \
  "$I" upgrade /essai/dessus.conf
section 'upgrade GA.7 vers GA.8 : deux' > /tmp/su
vrai "… zimbra-essai-rev aligné Zimbra arrêté, avant install.sh" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal > /tmp/jd && p=\$(grep -n '^postinst zimbra-essai-rev 2.0-$O, Zimbra : arret\$' /tmp/jd | cut -d: -f1) && i=\$(grep -n '^install.sh ' /tmp/jd | head -n 1 | cut -d: -f1) && [ -n \"\$p\" ] && [ -n \"\$i\" ] && [ \"\$p\" -lt \"\$i\" ]"
vrai "… la ligne de l'alignement avant celle d'install.sh, les deux nommés ; la note du résumé" -- bash -c \
  "a=\$(grep -n 'repository packages: 2 aligned with the repository, only the revision changes: ' /tmp/su | cut -d: -f1); b=\$(grep -n 'upgrade: install.sh' /tmp/su | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ \"\$a\" -lt \"\$b\" ] && grep -qF 'zimbra-essai-rev 2.0-$R -> 2.0-$O' /tmp/su && grep -qF 'zimbra-essai-retrait 1.0-$R -> 1.0-$O' /tmp/su && grep -qF 'repository packages: 0 upgraded, none behind, 2 aligned with the repository, 2 kept above (ALERT above)' /tmp/su"
vrai "… en ii : zimbra-essai-rev et zimbra-essai-retrait alignés ; zimbra-essai-amont et zimbra-bdb-essai gardés ; zimbra-essai-garde là" -- bash -c \
  "[ '$(version zimbra-essai-rev)' = 'ii 2.0-$O' ] && [ '$(version zimbra-essai-retrait)' = 'ii 1.0-$O' ] && [ '$(version zimbra-essai-amont)' = 'ii 3.0-$R' ] && [ '$(version zimbra-bdb-essai)' = 'ii 5.2-$R' ] && [ '$(version zimbra-essai-garde)' = 'ii 1.0' ]"
vrai "… zimbra-essai-ga, de la GA.8 (tenu en 1002), resté en 2.0-$R, ni nommé ni compté ; zimbra-nouveau non plus" -- bash -c \
  "[ '$(version zimbra-essai-ga)' = 'ii 2.0-$R' ] && ! grep 'repository packages' /tmp/su | grep -q 'zimbra-essai-ga\|zimbra-nouveau'"
vrai "témoin : apt-cache policy le donne en 1002, candidat à sa version installée, notre révision en 1001" -- bash -c \
  "LC_ALL=C apt-cache policy zimbra-essai-ga > /tmp/pg; grep -q ' \*\*\* 2.0-$R 1002' /tmp/pg && grep -qF '     2.0-$O 1001' /tmp/pg && grep -q 'Candidate: 2.0-$R' /tmp/pg"
vrai "… les deux gardés toujours tenus par le pin, et apt-get upgrade ne les descend plus" -- bash -c \
  "$(declare -f tenu); AP=$AP; tenu zimbra-essai-amont 3.0-$R && tenu zimbra-bdb-essai 5.2-$R && ! LC_ALL=C apt-get -s upgrade 2>/dev/null | grep -q '^Inst zimbra-\(essai-amont\|bdb-essai\) '"
attendu "reopen après l'alignement" 0 "reopened" -- "$I" reopen /essai/dessus.conf
# After reopen: before it, status counts the closure as a fault.
attendu "status après l'alignement : les deux gardés, toujours au-dessus, tenus par le pin" 0 \
  "ALERT repository packages: 2 kept above our repository, held at their installed version by 00-fluid-ng-above: .*; the repository recipe is what must go up" -- \
  "$I" status /essai/dessus.conf
section "status après l'alignement" | grep 'above our repository' > /tmp/sa
vrai "… zimbra-essai-amont et zimbra-bdb-essai seuls, et plus rien qu'apt-get upgrade descendrait" -- bash -c \
  "grep -q zimbra-essai-amont /tmp/sa && grep -q zimbra-bdb-essai /tmp/sa && ! grep -q 'zimbra-essai-rev\|zimbra-essai-retrait\|zimbra-essai-ga\|zimbra-nouveau' /tmp/sa && ! grep -q \"which apt-get upgrade would downgrade\" /tmp/sa"
# zimbra-essai-amont put back at the repository's version by hand, the pin left as it was: status says it out of
# step; configure writes it again, around zimbra-bdb-essai alone. Then the repository goes above zimbra-bdb-essai:
# no longer kept, it leaves the pin, which goes, and apt has the repository's version for candidate again.
apt-get install -y -q --allow-downgrades "zimbra-essai-amont=2.0-$O" > "$OUT/amont-rendu.log" 2>&1
attendu "status : zimbra-essai-amont rendu au dépôt à la main, le pin en dérive" 0 \
  "ALERT repository packages: 00-fluid-ng-above has drifted, it holds at this version what is no longer kept above the repository: zimbra-essai-amont \(held at 3\.0-$RR, installed at 2\.0-$OR\); '.* configure /essai/dessus\.conf' rewrites it" -- \
  "$I" status /essai/dessus.conf
attendu "configure : le pin réécrit, zimbra-bdb-essai seul" 0 \
  "repository packages: 1 kept above our repository, held at their installed version \(/etc/apt/preferences\.d/00-fluid-ng-above\): zimbra-bdb-essai$" -- \
  "$I" configure /essai/dessus.conf
vrai "… zimbra-bdb-essai seul tenu ; zimbra-essai-amont candidat à la version du dépôt" -- bash -c \
  "$(declare -f tenu); AP=$AP; tenu zimbra-bdb-essai 5.2-$R && ! grep -q zimbra-essai-amont $AP && LC_ALL=C apt-cache policy zimbra-essai-amont | grep -qxF '  Candidate: 2.0-$O'"
depot_montee "${BASE0[@]}" "zimbra-bdb-essai|5.3-$O||" "$COMP" "zimbra-essai-rev|2.0-$O||" "zimbra-essai-retrait|1.0-$O||"
attendu "status : le dépôt passe zimbra-bdb-essai, en retard, que le pin tient encore" 0 \
  "ALERT repository packages: 1 behind the repository: zimbra-bdb-essai .*ALERT repository packages: 00-fluid-ng-above has drifted, it holds at this version what is no longer kept above the repository: zimbra-bdb-essai \(held at 5\.2-$RR, installed at 5\.2-$RR\)" -- \
  bash -c "\"$I\" status /essai/dessus.conf | paste -sd' '"
attendu "configure : plus aucun gardé, le pin retiré" 0 \
  "repository packages: none kept above our repository any more, /etc/apt/preferences\.d/00-fluid-ng-above removed" -- \
  "$I" configure /essai/dessus.conf
vrai "… plus de fichier, et la version du dépôt candidate de nouveau" -- bash -c \
  "[ ! -e $AP ] && LC_ALL=C apt-cache policy zimbra-bdb-essai | grep -qxF '  Candidate: 5.3-$O'"
dpkg --purge zimbra-essai-rev zimbra-essai-amont zimbra-bdb-essai zimbra-essai-retrait zimbra-essai-garde zimbra-essai-ga \
  zimbra-essai-components > /dev/null 2>&1
rm -rf "$DEPOT_M" /etc/apt/sources.list.d/essai-depot-montee.list /etc/apt/preferences.d/essai-depot-montee "$AP"

# --- install.sh left running during mariadb-upgrade, then upgrade's resumption (docs/installeur.md, 'install.sh under watch') ---------------------------------------------------------------------------------------------------
# A GA.9 archive, and a mariadb-upgrade longer than its bound (MARIADB_UPGRADE_MAX_MIN=1; the installer looks every
# 10 s): the installer stops waiting, kills nothing, and leaves « waiting-install »; install.sh ends by itself. Then
# upgrade again: it waits for install.sh if it still runs, judges the run, and finishes the upgrade; it never reopens.
# First a mariadb-upgrade that fails: the resumption finds the failure line.
z=$A/src/zcs-ga9
PKGS="$SANS_CORRECTEUR" serie "$z/packages" 10.1.21.GA.9.UBUNTU22.64+zcsng1 zimbra-nouveau
echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
tar -C "$A/src" -czf "$A/ga9.tgz" zcs-ga9; rm -rf "$z"
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga9.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga9.tgz" | cut -d' ' -f1)|" \
  /essai/neuve.conf > /essai/attente.conf
{ echo 'SPELL=non'; echo 'MARIADB_UPGRADE_MAX_MIN=1'; } >> /essai/attente.conf
sh_pid() { sed -n 's/^INSTALL_SH_PID=//p' "$ST/etat"; }
sh_work() { sed -n 's/^INSTALL_SH_WORK=//p' "$ST/etat"; }
monde mdb-duree 95; monde mdb-echec 1
attendu "prepare-upgrade GA.8 vers GA.9 (mariadb-upgrade qui échouera)" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/attente.conf
n_j=$(wc -l < "$M/journal")
attendu "upgrade : mariadb-upgrade au-delà de sa borne (1 minute) : l'installeur cesse d'attendre, rien n'est tué" 1 \
  "mariadb-upgrade not finished after 1 minutes \(its limit, MARIADB_UPGRADE_MAX_MIN\); nothing was stopped: mariadb-upgrade is still running" -- \
  "$I" upgrade /essai/attente.conf
P1=$(sh_pid); W1=$(sh_work)
vrai "… waiting-install, install.sh en marche et noté, son archive extraite gardée, fermeture en place, pas de zmcontrol stop" -- bash -c \
  "[ '$(etat)' = waiting-install ] && [ -n '$P1' ] && kill -0 '$P1' && [ -d '$W1' ] && nft list table inet fluid_ng_maintenance > /dev/null && ! tail -n +$((n_j + 1)) $M/journal | grep -q 'zmcontrol stop'"
section "upgrade : mariadb-upgrade au-delà" > /tmp/ab
vrai "… le message dit ce qui continue, l'accès fermé, et la reprise par upgrade" -- bash -c \
  "grep -qF \"nothing is stopped: install.sh is still running (mariadb-upgrade, then the rest of the upgrade by zmsetup), unattended, behind the closure\" /tmp/ab && grep -qF \"access still closed. Rerun\" /tmp/ab"
attendu "reopen sur waiting-install : refus" 1 "state 'waiting-install': install.sh was left running during mariadb-upgrade\. Rerun" -- \
  "$I" reopen /essai/attente.conf
attendu "configure sur waiting-install : refus" 1 "an upgrade is in state 'waiting-install'" -- "$I" configure /essai/attente.conf
for i in $(seq 1 60); do kill -0 "$P1" 2> /dev/null || break; sleep 1; done
vrai "témoin : install.sh a fini seul, sur sa ligne d'échec" -- bash -c "! kill -0 '$P1' 2> /dev/null"
attendu "upgrade, reprise après un install.sh fini en échec : la ligne d'échec trouvée, failed-install" 1 \
  "install.sh: zmupgrade failed: .* UPGRADE FAILED - exiting" -- "$I" upgrade /essai/attente.conf
vrai "… il a dit install.sh fini, l'archive extraite retirée, l'état failed-install" -- bash -c \
  "grep -qxF 'resume: install.sh has finished' <(sed -n '/^== upgrade, reprise après un install.sh fini en échec/,/^== /p' $OUT/sorties.log) && [ ! -e '$W1' ] && [ '$(etat)' = failed-install ]"
rm -f "$M/mdb-echec"; instantane
monde mdb-duree 110
attendu "prepare-upgrade GA.8 vers GA.9, de nouveau (mariadb-upgrade long, qui aboutit)" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/attente.conf
attendu "upgrade : de nouveau, l'installeur cesse d'attendre à la borne de mariadb-upgrade" 1 \
  "mariadb-upgrade not finished after 1 minutes \(its limit, MARIADB_UPGRADE_MAX_MIN\); nothing was stopped" -- "$I" upgrade /essai/attente.conf
P2=$(sh_pid); W2=$(sh_work)
attendu "upgrade, reprise pendant qu'install.sh tourne encore : attend sa fin, le juge, finit la mise à jour" 0 "Upgrade done" -- \
  "$I" upgrade /essai/attente.conf
section "upgrade, reprise pendant" > /tmp/rp
vrai "… attendu puis fini, rien d'échec, GA.9, l'archive extraite retirée, l'état fait, l'accès toujours fermé" -- bash -c \
  "grep -qF 'resume: install.sh (process $P2) is still running; waiting for it to end' /tmp/rp && grep -q '^resume: install.sh finished, after ' /tmp/rp && grep -qF \"resume: no failure line in install.sh's output nor in zmsetup's logs of this run\" /tmp/rp && [ \"\$(dpkg-query -W -f='\${Version}' zimbra-core)\" = 10.1.21.GA.9.UBUNTU22.64+zcsng1 ] && [ ! -e '$W2' ] && [ '$(etat)' = done ] && nft list table inet fluid_ng_maintenance > /dev/null"
attendu "reopen après la reprise" 0 "reopened" -- "$I" reopen /essai/attente.conf
rm -f "$M/mdb-duree"

# --- Units of their own that run Zimbra's binaries (SIDE_UNITS): the OnlyOffice relay of a zcsplus server -----------
# zcs-ng-onlyoffice-relais runs Zimbra's nginx as zimbra, out of zmcontrol. prepare-upgrade stops it before zmcontrol
# stop and notes it in the state (UNITES); upgrade stops it again should it run once more (a reboot after
# prepare-upgrade); reopen starts it again, and says an ALERT when it does not start, access reopened all the same.
# A GA.10 archive for the one upgrade, which comes last: the abandons before it leave the GA.9.
z=$A/src/zcs-ga10
PKGS="$SANS_CORRECTEUR" serie "$z/packages" 10.1.21.GA.10.UBUNTU22.64+zcsng1 zimbra-nouveau
echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
tar -C "$A/src" -czf "$A/ga10.tgz" zcs-ga10; rm -rf "$z"
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga10.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga10.tgz" | cut -d' ' -f1)|" \
  -e '/^MARIADB_UPGRADE_MAX_MIN=/d' /essai/attente.conf > /essai/relais.conf
RELAIS=zcs-ng-onlyoffice-relais.service
RELAIS_RE='zcs-ng-onlyoffice-relais\.service'
# The relay's nginx under zimbra, waited for 2 s at most: its start returns before it runs.
nginx_zimbra() { local i; for i in $(seq 1 20); do pgrep -u zimbra -x nginx > /dev/null && return 0; sleep 0.1; done; return 1; }
# Without the unit: nothing said, nothing stopped nor started, no UNITES, no state made for it.
n_j=$(wc -l < "$M/journal")
attendu "relais absent : prepare-upgrade GA.9 vers GA.10" 0 "Take the machine's snapshot now" -- "$I" prepare-upgrade /essai/relais.conf
vrai "… rien de dit sur le relais" -- sans "relais absent : prepare-upgrade" "onlyoffice-relais"
vrai "… pas d'UNITES dans l'état, ni arrêt ni état de l'unité" -- bash -c \
  "! grep -q '^UNITS=' $ST/etat && ! tail -n +$((n_j + 1)) $M/journal | grep -q 'systemctl stop $RELAIS' && [ ! -e $U/$RELAIS ]"
n_j=$(wc -l < "$M/journal")
attendu "relais absent : reopen" 0 "reopened" -- "$I" reopen /essai/relais.conf
vrai "… rien de dit sur le relais" -- sans "relais absent : reopen" "onlyoffice-relais"
vrai "… rien de démarré" -- bash -c "! tail -n +$((n_j + 1)) $M/journal | grep -q '$RELAIS' && [ ! -e $U/$RELAIS ]"
# The relay in small: its unit, with a state and a file of its own (the fake systemctl runs its ExecStart and
# ExecStop), and Zimbra's nginx under zimbra, that the installer's zimbra_daemons sees. Its start fails while
# /essai/monde/relais-refuse exists.
mkdir -p /essai/relais; cp /bin/sleep /essai/relais/nginx
outil /essai/relais/demarrer <<'EOF'
#!/bin/bash
[ ! -e /essai/monde/relais-refuse ] || exit 1
su zimbra -s /bin/bash -c 'setsid /essai/relais/nginx 3600 < /dev/null > /dev/null 2>&1 &'
EOF
outil /essai/relais/arreter <<'EOF'
#!/bin/bash
pkill -u zimbra -x nginx
for i in $(seq 1 50); do pgrep -u zimbra -x nginx > /dev/null || exit 0; sleep 0.1; done
exit 1
EOF
printf '[Service]\nUser=zimbra\nExecStart=/essai/relais/demarrer\nExecStop=/essai/relais/arreter\n' > "/etc/systemd/system/$RELAIS"
unite "$RELAIS" "enabled inactive 0"
systemctl start "$RELAIS"; nginx_zimbra
vrai "relais factice : l'unité en marche, son nginx sous zimbra, que zimbra_daemons (de l'installeur) voit" -- bash -c \
  "source <(sed -n '/^zimbra_daemons() {/p' $I); systemctl is-active --quiet $RELAIS && zimbra_daemons | grep -qw nginx"
# (a) prepare-upgrade stops it before zmcontrol stop, and notes it.
n_j=$(wc -l < "$M/journal")
attendu "relais : prepare-upgrade l'arrête avant zmcontrol stop, et le note dans l'état" 0 \
  "^stop: $RELAIS_RE \(Zimbra's nginx, outside zmcontrol\); reopen starts it again$" -- "$I" prepare-upgrade /essai/relais.conf
section "relais : prepare-upgrade l'arrête" > /tmp/ra
vrai "… arrêté avant zmcontrol stop, prêt pour l'instantané ; UNITES dans l'état ; l'unité arrêtée, son nginx parti" -- bash -c \
  "s=\$(tail -n +$((n_j + 1)) $M/journal | grep -n -x 'systemctl stop $RELAIS' | head -n 1 | cut -d: -f1); z=\$(tail -n +$((n_j + 1)) $M/journal | grep -n -x 'zmcontrol stop' | head -n 1 | cut -d: -f1); [ -n \"\$s\" ] && [ -n \"\$z\" ] && [ \"\$s\" -lt \"\$z\" ] && grep -q \"Take the machine's snapshot now\" /tmp/ra && grep -qx 'UNITS=$RELAIS' $ST/etat && [ \"\$(cat $U/$RELAIS)\" = 'enabled inactive 0' ] && ! pgrep -u zimbra -x nginx"
# (b) reopen, to give up, starts it again once Zimbra runs.
attendu "relais : reopen (abandon) le redémarre" 0 "^start: $RELAIS_RE$" -- "$I" reopen /essai/relais.conf
section "relais : reopen (abandon)" > /tmp/rb
vrai "… après le démarrage de Zimbra, avant l'accès rouvert ; l'unité en marche, son nginx de nouveau là" -- bash -c \
  "a=\$(grep -n '^abandoning the upgrade: starting Zimbra\$' /tmp/rb | cut -d: -f1); b=\$(grep -n '^start: $RELAIS\$' /tmp/rb | cut -d: -f1); c=\$(grep -n '^access: reopened' /tmp/rb | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$b\" ] && [ -n \"\$c\" ] && [ \"\$a\" -lt \"\$b\" ] && [ \"\$b\" -lt \"\$c\" ] && [ \"\$(cat $U/$RELAIS)\" = 'enabled active 0' ] && pgrep -u zimbra -x nginx > /dev/null"
# (d) A relay that does not start again: an ALERT, and access reopened all the same.
attendu "relais : prepare-upgrade, pour un relais qui ne repartira pas" 0 "^stop: $RELAIS_RE " -- "$I" prepare-upgrade /essai/relais.conf
touch "$M/relais-refuse"
attendu "relais : reopen, le relais ne repart pas : ALERT, et l'accès rouvert quand même" 0 \
  "^ALERT start: $RELAIS_RE does not start again \(systemctl status $RELAIS_RE\)$" -- "$I" reopen /essai/relais.conf
section "relais : reopen, le relais ne repart pas" > /tmp/rd
vrai "… rouvert : ni état ni fermeture, Zimbra en marche ; l'unité en échec, pas de nginx" -- bash -c \
  "grep -q '^access: reopened' /tmp/rd && [ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && grep -qx marche $M/services && [ \"\$(cat $U/$RELAIS)\" = 'enabled failed 0' ] && ! pgrep -u zimbra -x nginx"
rm -f "$M/relais-refuse"
# (c) prepare-upgrade, a reboot that starts the enabled unit again, upgrade, reopen.
systemctl start "$RELAIS"; nginx_zimbra
attendu "relais : prepare-upgrade, pour la mise à jour" 0 "^stop: $RELAIS_RE " -- "$I" prepare-upgrade /essai/relais.conf
systemctl start "$RELAIS"; nginx_zimbra
vrai "… témoin : le relais de nouveau en marche avant upgrade, comme après un redémarrage de la machine" -- bash -c \
  "systemctl is-active --quiet $RELAIS && pgrep -u zimbra -x nginx > /dev/null && grep -qx 'STATE=prepared' $ST/etat"
n_j=$(wc -l < "$M/journal")
attendu "relais : upgrade l'arrête de nouveau avant de vérifier Zimbra arrêté, et la mise à jour se fait" 0 "Upgrade done" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$I" upgrade /essai/relais.conf
section "relais : upgrade l'arrête de nouveau" > /tmp/rc
vrai "… « arrêt : $RELAIS » dit, l'arrêt avant install.sh, pas « tourne de nouveau » ; UNITES une seule fois, l'état fait" -- bash -c \
  "s=\$(tail -n +$((n_j + 1)) $M/journal | grep -n -x 'systemctl stop $RELAIS' | head -n 1 | cut -d: -f1); i=\$(tail -n +$((n_j + 1)) $M/journal | grep -n '^install.sh ' | head -n 1 | cut -d: -f1); grep -q '^stop: $RELAIS ' /tmp/rc && ! grep -q 'runs again' /tmp/rc && [ -n \"\$s\" ] && [ -n \"\$i\" ] && [ \"\$s\" -lt \"\$i\" ] && grep -qx 'UNITS=$RELAIS' $ST/etat && grep -qx 'STATE=done' $ST/etat"
attendu "relais : reopen une fois fait le redémarre" 0 "^start: $RELAIS_RE$" -- "$I" reopen /essai/relais.conf
section "relais : reopen une fois fait" > /tmp/rf
vrai "… rouvert, la GA.10 en place, l'unité en marche, son nginx là" -- bash -c \
  "grep -q '^access: reopened' /tmp/rf && [ \"\$(dpkg-query -W -f='\${Version}' zimbra-core)\" = 10.1.21.GA.10.UBUNTU22.64+zcsng1 ] && [ \"\$(cat $U/$RELAIS)\" = 'enabled active 0' ] && pgrep -u zimbra -x nginx > /dev/null"
systemctl stop "$RELAIS"
# The relay's scripts and relais.conf stay for the route of zcsplus, below.
rm -f "/etc/systemd/system/$RELAIS" "${U:?}/$RELAIS"

# --- The route of zcsplus to its end, GA.10 to GA.11 (docs/migration-zcsplus.md, § 6) -------------------
# A zcsplus server in small: zimbra-patch; a zimbra-zimlet-* that carries its zip; our zimbra-onlyoffice in zcsng4, held,
# with the relay's unit under /usr/lib/systemd/system (the relay above) and a prerm that stops it; zimbra-rabbitmq-server,
# which it depends on, and zimbra-erlang, which RabbitMQ depends on; onlyoffice in the server's services; the onlyoffice
# database; four zimlets in LDAP: the zimbra-zimlet-*'s, one owned by a package outside the route, two without a
# package, one of them zcsplus's. Without zimbra-patch first: a FOSS server with the same three packages is no zcsplus.
z=$A/src/zcs-ga11
PKGS="$SANS_CORRECTEUR" serie "$z/packages" 10.1.21.GA.11.UBUNTU22.64+zcsng1 zimbra-nouveau
echo UBUNTU22_64 > "$z/.BUILD_PLATFORM"; mkdir -p "$z/util"; cp /essai/install.sh "$z/install.sh"
tar -C "$A/src" -czf "$A/ga11.tgz" zcs-ga11; rm -rf "$z"
sed -e "s|^ARCHIVE=.*|ARCHIVE=$A/ga11.tgz|" -e "s|^ARCHIVE_SHA256=.*|ARCHIVE_SHA256=$(sha256sum "$A/ga11.tgz" | cut -d' ' -f1)|" \
  /essai/relais.conf > /essai/route.conf
for v in peut-etre keep retirer; do { cat /essai/route.conf; echo "ORPHAN_ZIMLETS=$v"; } > "/essai/route-$v.conf"; done
# The same, with zcsplus's modules confirmed (ZCSPLUS_ADDONS); and of a value it does not know.
for v in keep retirer; do
  { cat "/essai/route-$v.conf"; echo "ZCSPLUS_ADDONS=remove"; } > "/essai/route-$v-modules.conf"
done
{ cat /essai/route.conf; echo "ZCSPLUS_ADDONS=garder"; } > /essai/route-modules-garder.conf
OO=zimbra-onlyoffice; OO_V=10.0.0.169-zcsng4; RP=$P/route; TREES=/essai/arbres
mkdir -p "$TREES/zimlet/opt/zimbra/zimlets" "$TREES/foss/opt/zimbra/zimlets" "$TREES/office/usr/lib/systemd/system" "$TREES/office/DEBIAN"
echo "zip factice" > "$TREES/zimlet/opt/zimbra/zimlets/zimbra-zimlet-essai.zip"
echo "zip factice" > "$TREES/foss/opt/zimbra/zimlets/com_zimbra_email.zip"
printf '[Service]\nUser=zimbra\nExecStart=/essai/relais/demarrer\nExecStop=/essai/relais/arreter\n' \
  > "$TREES/office/usr/lib/systemd/system/$RELAIS"
# The prerm fails while /essai/monde/prerm-echec exists: dpkg then leaves the package installed.
printf '#!/bin/sh\necho "prerm %s $1" >> /essai/monde/journal\n[ ! -e /essai/monde/prerm-echec ] || exit 1\nsystemctl stop %s || true\nsystemctl disable %s || true\n' \
  "$OO" "$RELAIS" "$RELAIS" > "$TREES/office/DEBIAN/prerm"
chmod 755 "$TREES/office/DEBIAN/prerm"
paquet "$RP" zimbra-patch 10.1.21-1zcsplus1
paquet "$RP" zimbra-zimlet-essai 1.0-1zcsplus1 "" "" "$TREES/zimlet"
paquet "$RP" essai-zimlets-foss 1.0 "" "" "$TREES/foss"
# Its postrm: a daemon-reload, as ours; with it, and no conffile, dpkg -r leaves the package in « rc ». Noted; the
# purge fails while /essai/monde/postrm-echec exists.
OO_POSTRM=$(printf 'echo "postrm %s $1" >> /essai/monde/journal\n[ "$1" != purge ] || [ ! -e /essai/monde/postrm-echec ] || exit 1\nsystemctl daemon-reload || true' "$OO")
paquet "$RP" "$OO" "$OO_V" zimbra-rabbitmq-server "$OO_POSTRM" "$TREES/office"
paquet "$RP" zimbra-rabbitmq-server 3.13.7-1zcsplus1 zimbra-erlang
paquet "$RP" zimbra-erlang 26.2.5-1zcsplus1
paquet "$RP" essai-sur-erlang 1.0 zimbra-erlang
paquet "$RP" essai-sur-rabbitmq 1.0 zimbra-rabbitmq-server
# --- zcsplus's modules (docs/migration-zcsplus.md, 'The zcsplus modules') -------------------------------------
# The installer delivered has read none (ZCSPLUS_ADDONS_REVIEWED empty). The tests read two fakes in a copy of it,
# $IR, whose list Python fills with their entries, nothing else changed:
#   - zcsplus-essai-module, at a version with an epoch: a file of its own, a prerm and a postrm that only note
#     themselves, and data that its postinst would leave outside the package. A supposition: what a real module of
#     zcsplus does at its removal is what the reads of its scripts will say;
#   - zcsplus's zimbra-onlyoffice: a version outside +zcsng, with the scripts of ours.
# The module again at the same version, its postrm changed by a comment; and another module, without scripts.
MOD=zcsplus-essai-module; MOD_V=1:2.0-1zcsplus1; MOD_DIR=/opt/zimbra/zcsplus-essai; MOD_DONNEES=$MOD_DIR/donnees
OO_Z=9.4.0.129; IR=/essai/fluid-ng-installer-lu
mkdir -p "$TREES/module/DEBIAN" "$TREES/module$MOD_DIR"
echo "fichier du module" > "$TREES/module$MOD_DIR/module.txt"
for s in prerm postrm; do
  printf '#!/bin/sh\necho "%s %s $1" >> /essai/monde/journal\n' "$s" "$MOD" > "$TREES/module/DEBIAN/$s"
done
chmod 755 "$TREES/module/DEBIAN/prerm" "$TREES/module/DEBIAN/postrm"
paquet "$RP" "$MOD" "$MOD_V" "" "" "$TREES/module"
cp -a "$TREES/module" "$TREES/module-autre"; echo "# une autre construction" >> "$TREES/module-autre/DEBIAN/postrm"
paquet "$RP/autre" "$MOD" "$MOD_V" "" "" "$TREES/module-autre"
paquet "$RP" zcsplus-essai-autre 1.0
paquet "$RP" "$OO" "$OO_Z" zimbra-rabbitmq-server "$OO_POSTRM" "$TREES/office"
# Their entries: package/version/sha256 of prerm/sha256 of postrm, from the files the packages were built from.
h256() { local s; s=$(sha256sum < "$1"); printf '%s' "${s%% *}"; }
printf '#!/bin/sh\n%s\n' "$OO_POSTRM" > /tmp/oo-postrm
MOD_E="$MOD/$MOD_V/$(h256 "$TREES/module/DEBIAN/prerm")/$(h256 "$TREES/module/DEBIAN/postrm")"
OO_E="$OO/$OO_Z/$(h256 "$TREES/office/DEBIAN/prerm")/$(h256 /tmp/oo-postrm)"
vrai "installeur livré : ZCSPLUS_ADDONS_REVIEWED vide, sur une seule ligne" -- bash -c \
  "[ \$(grep -c '^ZCSPLUS_ADDONS_REVIEWED=' $I) = 1 ] && grep -qx 'ZCSPLUS_ADDONS_REVIEWED=\"\"' $I"
python3 -I - "$I" "$IR" "$MOD_E $OO_E" <<'EOF'
import sys
src, dst, entries = sys.argv[1:4]
with open(src, encoding="utf-8") as f:
    text = f.read()
line = 'ZCSPLUS_ADDONS_REVIEWED=""\n'
if text.count(line) != 1:
    sys.exit("ZCSPLUS_ADDONS_REVIEWED : une seule ligne vide attendue")
with open(dst, "w", encoding="utf-8") as f:
    f.write(text.replace(line, 'ZCSPLUS_ADDONS_REVIEWED="%s"\n' % entries))
EOF
chmod 755 "$IR"
vrai "… sa copie lue n'en diffère que par cette ligne, qui porte les deux entrées" -- bash -c \
  "[ \$(diff $I $IR | grep -c '^[<>]') = 2 ] && grep -qxF 'ZCSPLUS_ADDONS_REVIEWED=\"$MOD_E $OO_E\"' $IR"
MOD_DIT="$MOD $MOD_V; Zimbra stopped, apt-get remove; their data stay on disk"
mod_refus() { # mod_refus <why>: the refusal of the module, with what to do by hand (c1)
  printf '%s' "zcsplus: $MOD $MOD_V: $1; the route does not remove it. With Zimbra running, after a snapshot, apt-get remove $MOD (not purge: apt-get remove only removes the package's files; its scripts have not been read here). Then rerun prepare-upgrade (docs/migration-zcsplus.md, 'The zcsplus modules')"
}
NON_LU="its removal scripts have not been read for this version (ZCSPLUS_ADDONS_REVIEWED)"
# P2: a FOSS server, GA.10, with the module alone. It makes a zcsplus server: the route to the simulation, the module
# alone to remove, nothing else refused; the other steps of the route find nothing. Not read: refused, by check
# already. Read, its postrm changed at the same version: refused (P1). Then reopen, and the module purged.
dpkg -i "$RP/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1; echo "données" > "$MOD_DONNEES"
monde zimlets "com_zimbra_email"; apt_empreinte > /tmp/apt-p2-avant
attendu "modules de zcsplus, P2 : serveur FOSS et un module non lu, check par l'installeur livré" 1 \
  "checks failed" -- "$I" check /essai/route-keep-modules.conf
vrai "… refusé par sa ligne : la commande, sans purge, rien promis de ses données (c1)" -- \
  dit "modules de zcsplus, P2 : serveur FOSS et un module non lu" "$(mod_refus "$NON_LU")"
dpkg -i "$RP/autre/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
attendu "modules de zcsplus, P1 : même version, un autre postrm, prepare-upgrade" 1 "checks failed" -- \
  bash -c "\"$IR\" prepare-upgrade /essai/route-keep-modules.conf < /dev/null"
vrai "… refusé : ses scripts ne sont pas ceux lus pour cette version" -- \
  dit "modules de zcsplus, P1 : même version" \
  "$(mod_refus "its removal scripts (prerm, postrm) are not the ones read for this version (ZCSPLUS_ADDONS_REVIEWED)")"
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
dpkg -i "$RP/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
attendu "modules de zcsplus, P2 : serveur FOSS et un module lu, prepare-upgrade" 0 "Take the machine's snapshot now" -- \
  bash -c "\"$IR\" prepare-upgrade /essai/route-keep-modules.conf < /dev/null"
section "modules de zcsplus, P2 : serveur FOSS et un module lu" > /tmp/zp2m
vrai "… serveur zcsplus, reconnu par le module seul, et dit" -- grep -qxF \
  "zcsplus: server recognised by $MOD, from the zcsplus source alone; none of its patches or of its Modern interface is installed" /tmp/zp2m
vrai "… le retrait confirmé par ZCSPLUS_ADDONS=remove" -- \
  grep -qxF "zcsplus: removal confirmed by ZCSPLUS_ADDONS=remove: $MOD_DIT" /tmp/zp2m
vrai "… sans question" -- bash -c "! grep -qF '[y/N]' /tmp/zp2m"
vrai "… un paquet à retirer : lui seul" -- grep -qxF \
  "zcsplus: dedicated route (docs/migration-zcsplus.md); upgrade will remove 1 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: $MOD" /tmp/zp2m
vrai "… le retrait simulé : lui seul, ses scripts joués Zimbra arrêté" -- grep -qxF \
  "zcsplus: removal simulated, 1 package(s) and nothing else; with removal scripts, run with Zimbra stopped: $MOD" /tmp/zp2m
vrai "… l'état : ZCSPLUS=yes, ZCSPLUS_PACKAGES réduit à lui, son entrée dans ZCSPLUS_ADDONS_LIST" -- bash -c \
  "grep -qx 'ZCSPLUS=yes' $ST/etat && grep -qxF 'ZCSPLUS_PACKAGES=$MOD' $ST/etat && grep -qxF 'ZCSPLUS_ADDONS_LIST=$MOD_E' $ST/etat"
attendu "modules de zcsplus, P2 : reopen" 0 "reopened" -- "$IR" reopen /essai/route-keep-modules.conf
vrai "… rien de retiré : le module, son fichier et ses données là" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $MOD)\" = 'ii ' ] && [ -e $MOD_DIR/module.txt ] && [ -e $MOD_DONNEES ]"
vrai "… apt comme avant" -- diff /tmp/apt-p2-avant <(apt_empreinte)
rm -f "$MOD_DONNEES" "$M/zimlets" /tmp/apt-p2-avant; dpkg -P "$MOD" > /dev/null 2>&1
dpkg -i "$RP"/zimbra-erlang_*.deb "$RP"/zimbra-rabbitmq-server_*.deb "$RP/${OO}_${OO_V}_amd64.deb" > "$OUT/dpkg-route.log" 2>&1
vrai "route de zcsplus, monde factice : $OO $OO_V, RabbitMQ et Erlang installés, l'unité du relais sous /usr/lib/systemd/system" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO zimbra-rabbitmq-server zimbra-erlang)\" = 'ii ii ii ' ] && [ -e /usr/lib/systemd/system/$RELAIS ]"
# zimbraDocumentServerHost (DSH) as the VM showed it after zcsplus: set on the server, the global empty; with it, the
# secret of the JWT on the global (« le faux suit la VM »). DSH_G, for the tests that set the global too, carries what
# the state's lists must survive: « : », « = », a space and a literal %20; DSH_G_ETAT is its entry in the state.
DSH=zimbraDocumentServerHost; DSH_S=ds-serveur.essai.lan; DSH_G='https://ds.essai.lan:8443/a b%20c=d'
DSH_G_ETAT='https://ds.essai.lan:8443/a%20b%2520c=d'; JWT=jwt-essai-0123456789
dsh_poser() { # dsh_poser <s|cf> <value>: DSH at that level set to it, taken out when empty
  local f=$M/attr.cf; [ "$1" = cf ] || f=$M/attr.s.$FQDN
  touch "$f"; grep -v "^$DSH: " "$f" > "$f.n"; cat "$f.n" > "$f"; rm -f "$f.n"
  [ -z "$2" ] || echo "$DSH: $2" >> "$f"
}
# What the two levels hold: dsh_vaut <server value> <global value>, empty for none.
dsh_vaut() { [ "$(sed -n "s/^$DSH: //p" "$M/attr.s.$FQDN")" = "$1" ] && [ "$(sed -n "s/^$DSH: //p" "$M/attr.cf")" = "$2" ]; }
# No ms or mcf of DSH in the journal after its line $1, and DSH still on the server only.
dsh_intact() {
  tail -n +$(($1 + 1)) "$M/journal" > /tmp/dsh-j
  ! grep -qE "^zmprov (ms [^ ]+|mcf) $DSH " /tmp/dsh-j && dsh_vaut "$DSH_S" ""
}
# The ALERT of check, status and configure, for the levels $1.
dsh_alerte() {
  printf '%s' "ALERT directory: $DSH set ($1) while $OO is not installed: /service/home answers 400 'unsupported format' to every read, Classic's attachments and the webmail's preview fail. To empty it, as zimbra: zmprov -l mcf $DSH '' ; zmprov -l ms $FQDN $DSH '' ; then zmprov fc config ; zmprov fc server"
}
# What a stop says of DSH emptied while $OO stays: dsh_note <level=value>…, in the order of REMOVED_ATTRS.
dsh_note() {
  local e a="" back=""
  for e; do
    a="${a:+$a ; }$DSH (${e%%=*}, previous value ${e#*=}; $OO still installed)"
    if [ "${e%%=*}" = global ]; then back="${back:+$back ; }zmprov -l mcf $DSH $(printf '%q' "${e#*=}")"
    else back="${back:+$back ; }zmprov -l ms $FQDN $DSH $(printf '%q' "${e#*=}")"; fi
  done
  printf '%s' "Also emptied, whereas the package remains: $a. As long as the package remains, the old system needs them; to put them back, with slapd started, as zimbra: $back. Never once the package is gone: /service/home would answer 400 to every read"
}
dsh_poser s "$DSH_S"; dsh_poser cf ""; echo "zimbraDocumentEditingJwtSecret: $JWT" >> "$M/attr.cf"
n_j=$(wc -l < "$M/journal")
attendu "serveur FOSS avec $OO, RabbitMQ et Erlang, sans paquet de la route : refusé comme avant" 1 \
  "$OO is installed: the installer cannot upgrade it" -- "$I" prepare-upgrade /essai/route-keep-modules.conf
vrai "… pas pris pour un serveur zcsplus : pas de route dédiée" -- sans "serveur FOSS avec $OO" "dedicated route"
section "serveur FOSS avec $OO" > /tmp/zfoss
vrai "… ORPHAN_ZIMLETS=keep dit ignoré, hors de la route" -- grep -qxF "ORPHAN_ZIMLETS=keep ignored, no zcsplus route" /tmp/zfoss
vrai "… ZCSPLUS_ADDONS=remove de même" -- grep -qxF "ZCSPLUS_ADDONS=remove ignored, no zcsplus route" /tmp/zfoss
vrai "… $OO hors de la route : $DSH laissé au serveur, ni ms ni mcf" -- dsh_intact "$n_j"
dpkg -i "$RP"/zimbra-patch_*.deb "$RP"/zimbra-zimlet-essai_*.deb "$RP"/essai-zimlets-foss_*.deb >> "$OUT/dpkg-route.log" 2>&1
apt-mark hold "$OO" > /dev/null
monde zimlets "$(printf 'com_acme_essai\ncom_zimbra_email\ncom_zimbra_nextcloud\nzimbra-zimlet-essai')"
printf 'zimbraServiceInstalled: onlyoffice\nzimbraServiceEnabled: onlyoffice\n' >> "$M/attr.s.$FQDN"
# The modern UI already disabled globally: the cleanup has nothing to change in LDAP (the fake ldapsearch gives no
# zimbraId), and the test looks at the zimlets.
grep -qx 'zimbraModernWebClientDisabled: TRUE' "$M/attr.cf" || echo 'zimbraModernWebClientDisabled: TRUE' >> "$M/attr.cf"
install -d -o zimbra -g zimbra /opt/zimbra/db/data/onlyoffice
unite "$RELAIS" "enabled inactive 0"; systemctl start "$RELAIS"; nginx_zimbra
vrai "route de zcsplus, monde factice : $OO tenu, le relais en marche, onlyoffice dans les services du serveur" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO)\" = 'hi ' ] && systemctl is-active --quiet $RELAIS && pgrep -u zimbra -x nginx > /dev/null && grep -qx 'zimbraServiceInstalled: onlyoffice' $M/attr.s.$FQDN && grep -qx 'zimbraServiceEnabled: onlyoffice' $M/attr.s.$FQDN"
apt_empreinte > /tmp/apt-route-avant; TIMERS_BEFORE=$(unites)
# After each abandon below: zimbra-onlyoffice still held, onlyoffice still in the server's services, the four zimlets
# still deployed, apt as before.
held_as_before() {
  [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$OO")" = 'hi ' ] && grep -qx 'zimbraServiceEnabled: onlyoffice' "$M/attr.s.$FQDN" \
    && grep -qx 'zimbraServiceInstalled: onlyoffice' "$M/attr.s.$FQDN" && [ "$(wc -l < "$M/zimlets")" = 4 ] && diff /tmp/apt-route-avant <(apt_empreinte)
}
# zcs-ng-2fa absent on the route, before the window (tfa_absent_line): the ALERT in check and status, whatever comes
# (decision Q2: an ALERT only). Accounts enrolled under Network's extension, which upgrade follows with zcs-ng-2fa
# right after install.sh: completed with that; none enrolled: with what would bring it; LDAP unreadable: as it is. Off
# the route, the tests of « administrators: sans zcs-ng-2fa » above. Without the console, which check refuses
# without zcs-ng-2fa in MODULES. The fake ldapsearch counts 3 for a filter without a file of its own; ENROLES is that
# file for the enrolled accounts.
sed 's|^MODULES=.*|MODULES=|' /essai/route-keep.conf > /essai/route-sans-console.conf
ENROLES="$M/ldap.(zimbraTwoFactorAuthEnabled=TRUE"
TFA_ROUTE_DIT="ALERT administrators: second factor not enforced, zcs-ng-2fa absent; zcsplus route, 3 enrolled account(s) under Network's extension: upgrade sets zcs-ng-2fa right after install.sh, then enforces it by configure"
SANS_2FA_ROUTE="ALERT administrators: second factor not enforced, zcs-ng-2fa absent (without it, after upgrade, nobody can enrol one); zcsplus route: upgrade sets it only if MODULES names it at prepare-upgrade"
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
attendu "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : check" 0 "checks: ok" -- \
  "$I" check /essai/route-sans-console.conf
vrai "… l'ALERT, complétée : upgrade pose zcs-ng-2fa juste après install.sh" -- \
  dit "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : check" "$TFA_ROUTE_DIT"
vrai "… sans « nobody can enrol one », faux avant upgrade" -- \
  sans "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : check" "nobody can enrol one"
trace "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : status" -- "$I" status /essai/route-sans-console.conf
vrai "… status : la même ligne" -- dit "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : status" "$TFA_ROUTE_DIT"
vrai "… $OO installé, $DSH posé au serveur : aucune ALERT annuaire au check" -- \
  sans "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : check" "ALERT directory"
vrai "… ni au status" -- sans "route de zcsplus, sans zcs-ng-2fa, 3 comptes enrôlés : status" "ALERT directory"
echo 0 > "$ENROLES"
attendu "route de zcsplus, sans zcs-ng-2fa, aucun compte enrôlé : check" 0 "checks: ok" -- \
  "$I" check /essai/route-sans-console.conf
vrai "… l'ALERT, avec ce qui le poserait" -- \
  dit "route de zcsplus, sans zcs-ng-2fa, aucun compte enrôlé : check" "$SANS_2FA_ROUTE"
trace "route de zcsplus, sans zcs-ng-2fa, aucun compte enrôlé : status" -- "$I" status /essai/route-sans-console.conf
vrai "… status : la même" -- dit "route de zcsplus, sans zcs-ng-2fa, aucun compte enrôlé : status" "$SANS_2FA_ROUTE"
rm -f "$ENROLES"; touch "$M/ldap-2fa-illisible"
attendu "route de zcsplus, sans zcs-ng-2fa, comptes enrôlés illisibles : check" 0 "checks: ok" -- \
  "$I" check /essai/route-sans-console.conf
vrai "… l'ALERT telle quelle" -- dit "route de zcsplus, sans zcs-ng-2fa, comptes enrôlés illisibles : check" "$SANS_2FA"
rm -f "$M/ldap-2fa-illisible"
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
SHOWN="com_acme_essai, com_zimbra_nextcloud (from zcsplus)"
# ORPHAN_ZIMLETS of an unknown value: refused, as soon as the answers are read.
attendu "route de zcsplus : ORPHAN_ZIMLETS d'une valeur inconnue, check refuse" 1 \
  "ORPHAN_ZIMLETS: remove \\(or retirer\\), keep \\(or garder\\), or empty, not 'peut-etre'" -- "$I" check /essai/route-peut-etre.conf
# Empty, without a terminal (Ansible, cron): refused before anything changes.
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus : ORPHAN_ZIMLETS vide, sans terminal, prepare-upgrade refuse avant tout changement" 1 \
  "ORPHAN_ZIMLETS is empty, and without a terminal nobody can answer: set ORPHAN_ZIMLETS=remove or keep in the answers file\. Nothing has been changed" -- \
  bash -c "\"$I\" prepare-upgrade /essai/route.conf < /dev/null"
section "route de zcsplus : ORPHAN_ZIMLETS vide, sans terminal" > /tmp/zv
vrai "… la liste : les deux sans paquet, celui de zcsplus marqué ; ni celui de la route, ni celui qu'un paquet porte" -- \
  grep -qF "zcsplus: 2 deployed zimlet(s) without a package: $SHOWN; ORPHAN_ZIMLETS is empty" /tmp/zv
vrai "… $OO $OO_V dans le retrait, et ce qui le remplace : rien, OFFICE vide" -- grep -qxF \
  "zcsplus: $OO $OO_V, our own build, removed with the route's packages: the server will no longer have document editing (OFFICE empty)" /tmp/zv
vrai "… avec RabbitMQ et Erlang : cinq paquets" -- grep -qF \
  "upgrade will remove 5 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $OO zimbra-rabbitmq-server zimbra-erlang" /tmp/zv
vrai "… $DSH annoncé : vidé avant le retrait de $OO, là où il est posé, sans lire l'annuaire" -- grep -qxF \
  "zcsplus: $DSH, where it is set (global, server), will be emptied before $OO is removed: otherwise /service/home would answer 400 to every read" /tmp/zv
vrai "… sa tenue dite, sans refus ; ni « ne sait pas le mettre à jour »" -- bash -c \
  "grep -qxF 'zcsplus: $OO is held (apt-mark hold); upgrade lifts the hold just before removing it, prepare-upgrade leaves it' /tmp/zv && ! grep -q 'apt-mark unhold $OO first\|cannot upgrade it' /tmp/zv"
vrai "… ni état, ni fermeture, ni minuteries d'apt touchées ; le relais toujours en marche" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance && ! tail -n +$((n_j + 1)) $M/journal | grep -q 'systemctl mask\|systemctl stop' && [ \"\$(cat $U/apt-daily.timer $U/apt-daily-upgrade.timer | paste -sd'|')\" = '$TIMERS_BEFORE' ] && systemctl is-active --quiet $RELAIS"
vrai "… ni drop-ins" -- dropins 0
vrai "… apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
# Empty, at a terminal: the question, no by default. « o » removes; then reopen gives up, and nothing was changed.
attendu "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, réponse « o »" 0 "Take the machine's snapshot now" -- \
  python3 -I /essai/pty.py o -- "$I" prepare-upgrade /essai/route.conf
section "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, réponse « o »" > /tmp/zo
vrai "… la liste, la question, la réponse : upgrade les retirera, ORPHAN_ZIMLETS_CHOICE=remove dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: 2 deployed zimlet(s) without a package: $SHOWN' /tmp/zo && grep -qxF 'Remove them all during upgrade (zmzimletctl undeploy, Zimbra started)? [y/N] o' /tmp/zo && grep -qxF \"zcsplus: answer 'o': upgrade will remove them (ORPHAN_ZIMLETS_CHOICE=remove)\" /tmp/zo && grep -qx 'ORPHAN_ZIMLETS_CHOICE=remove' $ST/etat"
vrai "… la liste montrée gardée dans l'état, et elle seule (ORPHAN_ZIMLETS_LIST)" -- \
  grep -qx 'ORPHAN_ZIMLETS_LIST=com_acme_essai com_zimbra_nextcloud' "$ST/etat"
vrai "… le retrait simulé : les cinq, et le prerm de $OO, joué Zimbra arrêté" -- \
  grep -qxF "zcsplus: removal simulated, 5 package(s) and nothing else; with removal scripts, run with Zimbra stopped: $OO" /tmp/zo
vrai "… le relais arrêté, noté dans UNITES ; rien retiré, slapd pas démarré seul" -- bash -c \
  "grep -qx 'UNITS=$RELAIS' $ST/etat && ! pgrep -u zimbra -x nginx && ! tail -n +$((n_j + 1)) $M/journal | grep -q '^zmzimletctl undeploy \|^ldap \|^prerm '"
attendu "route de zcsplus : reopen après « o » : abandon" 0 "reopened" -- "$I" reopen /essai/route.conf
vrai "… le relais de nouveau en marche" -- systemctl is-active --quiet "$RELAIS"
vrai "… apt identique, $OO toujours tenu, onlyoffice dans les services, les quatre zimlets" -- held_as_before
attendu "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, réponse vide" 0 "Take the machine's snapshot now" -- \
  python3 -I /essai/pty.py "" -- "$I" prepare-upgrade /essai/route.conf
section "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, réponse vide" > /tmp/zn
vrai "… non par défaut : ils restent, ORPHAN_ZIMLETS_CHOICE=keep dans l'état" -- bash -c \
  "grep -qxF \"zcsplus: answer '': they stay, and upgrade will say them again (ORPHAN_ZIMLETS_CHOICE=keep)\" /tmp/zn && grep -qx 'ORPHAN_ZIMLETS_CHOICE=keep' $ST/etat"
attendu "route de zcsplus : reopen après la réponse vide : abandon" 0 "reopened" -- "$I" reopen /essai/route.conf
vrai "… de nouveau : apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
# An answer it does not know: the question again; then « oui » removes, as « o ».
attendu "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, une réponse inconnue puis « oui »" 0 "Take the machine's snapshot now" -- \
  python3 -I /essai/pty.py peut-etre oui -- "$I" prepare-upgrade /essai/route.conf
section "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, une réponse inconnue" > /tmp/zi
vrai "… la réponse inconnue dite, la question reposée une fois" -- bash -c \
  "grep -qxF \"zcsplus: answer 'peut-etre' not understood: y, yes, o or oui to remove them; n, no, non or an empty answer to keep them\" /tmp/zi && [ \$(grep -c 'Remove them all during upgrade' /tmp/zi) = 2 ]"
vrai "… puis « oui » : upgrade les retirera, ORPHAN_ZIMLETS_CHOICE=remove dans l'état" -- bash -c \
  "grep -qxF \"zcsplus: answer 'oui': upgrade will remove them (ORPHAN_ZIMLETS_CHOICE=remove)\" /tmp/zi && grep -qx 'ORPHAN_ZIMLETS_CHOICE=remove' $ST/etat"
attendu "route de zcsplus : reopen après « oui » : abandon" 0 "reopened" -- "$I" reopen /essai/route.conf
vrai "… de nouveau : apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
# Three answers it does not know: refused after the third question, before anything changes.
attendu "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, trois réponses inconnues" 1 \
  "answer 'Plus tard' not understood, and it was the third: .*Nothing has been changed" -- \
  python3 -I /essai/pty.py peut-etre "?" "Plus tard" -- "$I" prepare-upgrade /essai/route.conf
section "route de zcsplus : ORPHAN_ZIMLETS vide, au terminal, trois" > /tmp/z3
vrai "… trois questions, pas une de plus" -- bash -c "[ \$(grep -c 'Remove them all during upgrade' /tmp/z3) = 3 ]"
vrai "… ni état, ni fermeture" -- bash -c \
  "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
vrai "… apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
# keep, and a package that depends on Erlang: Erlang kept and said, RabbitMQ removed; Erlang among the packages
# without a source.
dpkg -i "$RP/essai-sur-erlang_1.0_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
attendu "route de zcsplus : ORPHAN_ZIMLETS=keep, un paquet qui dépend d'Erlang" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/route-keep.conf
section "route de zcsplus : ORPHAN_ZIMLETS=keep" > /tmp/zk
vrai "… Erlang gardé, avec qui en dépend ; RabbitMQ retiré : quatre paquets" -- bash -c \
  "grep -qxF 'zcsplus: zimbra-erlang kept, essai-sur-erlang depends on it; with no source, it stays at its version' /tmp/zk && grep -qF 'upgrade will remove 4 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $OO zimbra-rabbitmq-server' /tmp/zk"
vrai "… le retrait simulé : ces quatre, rien d'autre" -- grep -qF "zcsplus: removal simulated, 4 package(s) and nothing else" /tmp/zk
vrai "… Erlang dans « paquets sans source », ni RabbitMQ ni $OO" -- bash -c \
  "l=\$(grep '^ALERT packages without source: ' /tmp/zk) && grep -qw zimbra-erlang <<<\"\$l\" && ! grep -qw zimbra-rabbitmq-server <<<\"\$l\" && ! grep -qw $OO <<<\"\$l\""
vrai "… les zimlets sans paquet gardés, sans question ; keep dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: 2 deployed zimlet(s) without a package: $SHOWN; they stay, and upgrade will say them again (ORPHAN_ZIMLETS=keep)' /tmp/zk && ! grep -qF '[y/N]' /tmp/zk && grep -qx 'ORPHAN_ZIMLETS_CHOICE=keep' $ST/etat"
# zcs-ng-2fa absent in the window, Zimbra stopped: read from the state, its last line for a key winning. Out of
# ZCSPLUS_MODULES: the ALERT, with what would bring it; in it, as prepare-upgrade writes it when accounts are enrolled:
# the ALERT, with what upgrade will do, without the number of accounts. The state as it was put back after.
mv /usr/sbin/zcs-ng-2fa-config /usr/sbin/zcs-ng-2fa-config.garde
cp "$ST/etat" /tmp/etat-route; echo "ZCSPLUS_MODULES=" >> "$ST/etat"
trace "route de zcsplus, fenêtre, zcs-ng-2fa hors de ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep.conf
vrai "… l'ALERT, avec ce qui le poserait" -- \
  dit "route de zcsplus, fenêtre, zcs-ng-2fa hors de ZCSPLUS_MODULES : status" "$SANS_2FA_ROUTE"
echo "ZCSPLUS_MODULES=zcs-ng-2fa" >> "$ST/etat"
trace "route de zcsplus, fenêtre, zcs-ng-2fa dans ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep.conf
vrai "… l'ALERT, complétée d'après l'état" -- dit "route de zcsplus, fenêtre, zcs-ng-2fa dans ZCSPLUS_MODULES : status" \
  "ALERT administrators: second factor not enforced, zcs-ng-2fa absent; zcsplus route, zcs-ng-2fa expected from $ST/etat: upgrade sets zcs-ng-2fa right after install.sh, then enforces it by configure"
cat /tmp/etat-route > "$ST/etat"; rm -f /tmp/etat-route
mv /usr/sbin/zcs-ng-2fa-config.garde /usr/sbin/zcs-ng-2fa-config
# A module of MODULES whose config is not there (module_status): never run, said, never a fault. In the window, in
# ZCSPLUS_MODULES: what upgrade will do, from the state; out of it: in fault, the missing file named. Its config there:
# run, as before. Without the state, on the zcsplus server: check's words.
{ cat /essai/route-keep.conf; echo 'MODULES=zcs-ng-admin zcs-ng-spell'; } > /essai/route-keep-spell.conf
cp "$ST/etat" /tmp/etat-route; echo "ZCSPLUS_MODULES=zcs-ng-spell" >> "$ST/etat"
trace "module absent, fenêtre, dans ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep-spell.conf
vrai "status, zcs-ng-spell-config absent, dans ZCSPLUS_MODULES : ce qu'upgrade fera, d'après l'état" -- \
  dit "module absent, fenêtre, dans ZCSPLUS_MODULES : status" \
  "module zcs-ng-spell: package missing; zcsplus route, expected from $ST/etat: upgrade sets it from the repository after install.sh"
vrai "… sans erreur de bash" -- sans "module absent, fenêtre, dans ZCSPLUS_MODULES : status" "No such file or directory"
echo "ZCSPLUS_MODULES=" >> "$ST/etat"
trace "module absent, fenêtre, hors de ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep-spell.conf
vrai "status, zcs-ng-spell-config absent, hors de ZCSPLUS_MODULES : en défaut, le fichier qui manque nommé" -- \
  dit "module absent, fenêtre, hors de ZCSPLUS_MODULES : status" "module zcs-ng-spell: faulty (/usr/sbin/zcs-ng-spell-config is missing)"
vrai "… sans erreur de bash" -- sans "module absent, fenêtre, hors de ZCSPLUS_MODULES : status" "No such file or directory"
# The two modules of OnlyOffice the same way (office_status), OFFICE=local: never run while their config is missing,
# where bash answered 127 before. In ZCSPLUS_MODULES, what upgrade will do, and no fault; out of it, in fault, the
# missing file named.
{ cat /essai/route-keep.conf; echo 'MODULES=zcs-ng-admin zcs-ng-office zcs-ng-office-ds'; echo 'OFFICE=local'; } \
  > /essai/route-keep-office.conf
echo "ZCSPLUS_MODULES=zcs-ng-office zcs-ng-office-ds" >> "$ST/etat"
trace "modules OnlyOffice absents, fenêtre, dans ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep-office.conf
vrai "status, OFFICE=local, zcs-ng-office absent, dans ZCSPLUS_MODULES : ce qu'upgrade fera, d'après l'état" -- \
  dit "modules OnlyOffice absents, fenêtre, dans ZCSPLUS_MODULES : status" \
  "module zcs-ng-office: package missing; zcsplus route, expected from $ST/etat: upgrade sets it from the repository after install.sh"
vrai "… zcs-ng-office-ds de même" -- dit "modules OnlyOffice absents, fenêtre, dans ZCSPLUS_MODULES : status" \
  "module zcs-ng-office-ds: package missing; zcsplus route, expected from $ST/etat: upgrade sets it from the repository after install.sh"
vrai "… ni code 127" -- sans "modules OnlyOffice absents, fenêtre, dans ZCSPLUS_MODULES : status" "code 127"
vrai "… ni erreur de bash" -- \
  sans "modules OnlyOffice absents, fenêtre, dans ZCSPLUS_MODULES : status" "No such file or directory"
echo "ZCSPLUS_MODULES=" >> "$ST/etat"
trace "modules OnlyOffice absents, fenêtre, hors de ZCSPLUS_MODULES : status" -- "$I" status /essai/route-keep-office.conf
vrai "status, OFFICE=local, zcs-ng-office absent, hors de ZCSPLUS_MODULES : en défaut, le fichier qui manque nommé" -- \
  dit "modules OnlyOffice absents, fenêtre, hors de ZCSPLUS_MODULES : status" \
  "module zcs-ng-office: faulty (/usr/sbin/zcs-ng-office-config is missing)"
vrai "… zcs-ng-office-ds de même" -- dit "modules OnlyOffice absents, fenêtre, hors de ZCSPLUS_MODULES : status" \
  "module zcs-ng-office-ds: faulty (/usr/sbin/zcs-ng-office-ds-config is missing)"
vrai "… ni code 127" -- sans "modules OnlyOffice absents, fenêtre, hors de ZCSPLUS_MODULES : status" "code 127"
printf '#!/bin/bash\necho "zcs-ng-spell-config $*" >> /essai/monde/journal\n' | outil /usr/sbin/zcs-ng-spell-config
n_s=$(wc -l < "$M/journal")
trace "module là, fenêtre : status" -- "$I" status /essai/route-keep-spell.conf
vrai "status, zcs-ng-spell-config là : en marche" -- dit "module là, fenêtre : status" "module zcs-ng-spell: running"
vrai "… lancé par status" -- bash -c "tail -n +$((n_s + 1)) $M/journal | grep -qx 'zcs-ng-spell-config status'"
rm -f /usr/sbin/zcs-ng-spell-config
cat /tmp/etat-route > "$ST/etat"; rm -f /tmp/etat-route
attendu "route de zcsplus : reopen après keep : abandon" 0 "reopened" -- "$I" reopen /essai/route-keep.conf
trace "module absent, serveur zcsplus sans état : status" -- "$I" status /essai/route-keep-spell.conf
vrai "status, zcs-ng-spell-config absent, serveur zcsplus sans état : les mots de check" -- \
  dit "module absent, serveur zcsplus sans état : status" \
  "module zcs-ng-spell: package missing; zcsplus server: upgrade sets it from the repository after install.sh"
vrai "… sans erreur de bash" -- sans "module absent, serveur zcsplus sans état : status" "No such file or directory"
dpkg -r essai-sur-erlang > /dev/null 2>&1
# No zimlet without a package, and a package that depends on RabbitMQ: nothing asked, even without a terminal; RabbitMQ
# kept, and Erlang with it.
dpkg -i "$RP/essai-sur-rabbitmq_1.0_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
monde zimlets "$(printf 'com_zimbra_email\nzimbra-zimlet-essai')"
attendu "route de zcsplus : aucun zimlet sans paquet, un paquet qui dépend de RabbitMQ, sans terminal" 0 "Take the machine's snapshot now" -- \
  bash -c "\"$I\" prepare-upgrade /essai/route.conf < /dev/null"
section "route de zcsplus : aucun zimlet sans paquet" > /tmp/za
vrai "… rien demandé : aucun zimlet sans paquet, hors de ceux de la route ; un choix vide dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: no deployed zimlet without a package, apart from those of the route' /tmp/za && ! grep -qF '[y/N]' /tmp/za && grep -qx 'ORPHAN_ZIMLETS_CHOICE=' $ST/etat"
vrai "… RabbitMQ gardé pour qui en dépend, Erlang pour RabbitMQ : trois paquets" -- bash -c \
  "grep -qxF 'zcsplus: zimbra-rabbitmq-server kept, essai-sur-rabbitmq depends on it; with no source, it stays at its version' /tmp/za && grep -qxF 'zcsplus: zimbra-erlang kept, zimbra-rabbitmq-server depends on it; with no source, it stays at its version' /tmp/za && grep -qF 'upgrade will remove 3 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $OO' /tmp/za"
attendu "route de zcsplus : reopen sans zimlet sans paquet : abandon" 0 "reopened" -- "$I" reopen /essai/route.conf
dpkg -r essai-sur-rabbitmq > /dev/null 2>&1
# No zimlet read in LDAP, with retirer: said in an ALERT, without a refusal; no choice and no list in the state, so
# that upgrade removes none without a package.
monde zimlets ""
attendu "route de zcsplus : aucun zimlet lu dans l'annuaire, ORPHAN_ZIMLETS=retirer" 0 "Take the machine's snapshot now" -- \
  bash -c "\"$I\" prepare-upgrade /essai/route-retirer.conf < /dev/null"
section "route de zcsplus : aucun zimlet lu" > /tmp/zl
vrai "… l'ALERT : upgrade n'en retirera aucun, malgré ORPHAN_ZIMLETS=remove" -- grep -qxF \
  "ALERT zcsplus: zmzimletctl returns no zimlet of the directory; the zimlets without a package are not surveyed, and upgrade will remove none, despite ORPHAN_ZIMLETS=remove: it will say those it finds, for the administrator to decide" /tmp/zl
vrai "… ni choix ni liste dans l'état" -- bash -c \
  "grep -qx 'ORPHAN_ZIMLETS_CHOICE=' $ST/etat && grep -qx 'ORPHAN_ZIMLETS_LIST=' $ST/etat"
attendu "route de zcsplus : reopen sans zimlet lu : abandon" 0 "reopened" -- "$I" reopen /essai/route-retirer.conf
monde zimlets "$(printf 'com_acme_essai\ncom_zimbra_email\ncom_zimbra_nextcloud\nzimbra-zimlet-essai')"
# zcsplus's zimbra-onlyoffice in place of ours, not held. Not read by the installer delivered: refused by check, with
# what the route would have done in LDAP before the removal and the purge (c2). Read by $IR: held, refused as any held
# package the route changes; at a terminal, « o »: the question and the line of the removal name DSH and the service
# (c3), and the route purges it. Then c2 followed by hand: the LDAP part as zimbra, then apt-get remove, the purge left
# out first: that « rc » is refused (P3); after dpkg --purge, prepare-upgrade passes, without the service or DSH.
# Ours put back after, held, as before.
apt-mark unhold "$OO" > /dev/null
dpkg -i "$RP/${OO}_${OO_Z}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
unite "$RELAIS" "enabled inactive 0"; systemctl start "$RELAIS"; nginx_zimbra
vrai "modules de zcsplus : $OO $OO_Z à la place du nôtre, non tenu" -- bash -c \
  "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}\${Version}' $OO)\" = 'ii $OO_Z' ]"
C2_LDAP="zmprov -l ms $FQDN -zimbraServiceInstalled onlyoffice -zimbraServiceEnabled onlyoffice ; zmprov -l mcf $DSH '' ; zmprov -l ms $FQDN $DSH ''"
attendu "modules de zcsplus, $OO de zcsplus non lu : check" 1 "checks failed" -- "$I" check /essai/route-retirer.conf
vrai "… refusé par sa ligne : l'annuaire d'abord, le service puis $DSH, l'arrêt du Document Server, puis le retrait et la purge (c2)" -- \
  dit "modules de zcsplus, $OO de zcsplus non lu : check" \
  "zcsplus: $OO $OO_Z: $NON_LU; the route does not remove it. With Zimbra running, after a snapshot, as zimbra: $C2_LDAP ; then zmprov fc config ; zmprov fc server ; then zmonlyofficectl stop. Then, as root: apt-get remove $OO, then dpkg --purge $OO (a package left with its configuration only, 'rc', is purged before the upgrade); its scripts have not been read here, and nothing is promised for its data. Then rerun prepare-upgrade (docs/migration-zcsplus.md, 'The zcsplus modules')"
apt-mark hold "$OO" > /dev/null
attendu "modules de zcsplus, $OO de zcsplus lu mais tenu : prepare-upgrade" 1 \
  "$OO is held \(apt-mark hold\), and the upgrade changes it: apt-mark unhold $OO first" -- \
  bash -c "\"$IR\" prepare-upgrade /essai/route-retirer-modules.conf < /dev/null"
vrai "… sans l'exception de notre construction" -- \
  sans "modules de zcsplus, $OO de zcsplus lu mais tenu" "upgrade lifts the hold just before removing it"
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
apt-mark unhold "$OO" > /dev/null
attendu "modules de zcsplus, $OO de zcsplus lu, au terminal, réponse « o »" 0 "Take the machine's snapshot now" -- \
  python3 -I /essai/pty.py o -- "$IR" prepare-upgrade /essai/route-retirer.conf
section "modules de zcsplus, $OO de zcsplus lu, au terminal" > /tmp/zmo
OO_DIT="$OO $OO_Z; Zimbra stopped, apt-get remove, then dpkg --purge of $OO, its purge read; their data stay on disk; $DSH emptied where it is set (global, server); service onlyoffice removed from the directory (zimbraServiceInstalled, zimbraServiceEnabled); the server will no longer have document editing (OFFICE empty)"
vrai "… la ligne « upgrade retirera aussi » nomme $DSH et le service onlyoffice (c3)" -- \
  grep -qxF "zcsplus: upgrade will also remove, after confirmation (ZCSPLUS_ADDONS): $OO_DIT" /tmp/zmo
vrai "… la question de même, puis la réponse" -- grep -qxF "Remove them during upgrade ($OO_DIT)? [y/N] o" /tmp/zmo
vrai "… … upgrade les retirera" -- grep -qxF "zcsplus: answer 'o': upgrade will remove them (ZCSPLUS_ADDONS_LIST)" /tmp/zmo
vrai "… $DSH annoncé pour le $OO de zcsplus aussi" -- grep -qxF \
  "zcsplus: $DSH, where it is set (global, server), will be emptied before $OO is removed: otherwise /service/home would answer 400 to every read" /tmp/zmo
vrai "… ni la ligne de notre construction, ni « ne sait pas le mettre à jour »" -- \
  bash -c "! grep -q 'our own build\|cannot upgrade it' /tmp/zmo"
vrai "… cinq paquets : $OO, RabbitMQ et Erlang avec lui" -- grep -qF \
  "upgrade will remove 5 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $OO zimbra-rabbitmq-server zimbra-erlang" /tmp/zmo
vrai "… le retrait simulé : les cinq, le prerm de $OO" -- grep -qxF \
  "zcsplus: removal simulated, 5 package(s) and nothing else; with removal scripts, run with Zimbra stopped: $OO" /tmp/zmo
vrai "… son entrée dans l'état (ZCSPLUS_ADDONS_LIST), et lui dans ZCSPLUS_PACKAGES" -- bash -c \
  "grep -qxF 'ZCSPLUS_ADDONS_LIST=$OO_E' $ST/etat && grep -qx 'ZCSPLUS_PACKAGES=.* $OO .*' $ST/etat"
attendu "modules de zcsplus, $OO de zcsplus lu : reopen" 0 "reopened" -- "$IR" reopen /essai/route-retirer.conf
su - zimbra -c "$C2_LDAP ; zmprov fc config ; zmprov fc server" > /dev/null 2>&1
# apt runs the maintainer scripts with its own PATH (DPkg::Path), without /usr/local/bin, so without the fake
# systemctl. Given here, as a server's systemctl is found: the prerm stops the relay, Zimbra running, as c2 says.
vrai "… témoin : le relais en marche avant le retrait à la main" -- bash -c \
  "systemctl is-active --quiet $RELAIS && pgrep -u zimbra -x nginx > /dev/null"
n_j=$(wc -l < "$M/journal")
DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  remove -y -q "$OO" >> "$OUT/dpkg-route.log" 2>&1
vrai "modules de zcsplus, c2 suivi sans la purge : onlyoffice hors des services du serveur, $OO en « rc »" -- bash -c \
  "! grep -qxE 'zimbraService(Installed|Enabled): onlyoffice' $M/attr.s.$FQDN && [[ \$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO) == rc* ]]"
vrai "… son prerm a arrêté le relais : plus de nginx sous zimbra" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'systemctl stop $RELAIS' \
   && ! systemctl is-active --quiet $RELAIS && ! pgrep -u zimbra -x nginx > /dev/null"
vrai "… $DSH vide aux deux niveaux" -- dsh_vaut "" ""
attendu "modules de zcsplus, $OO en « rc » hors de la route : prepare-upgrade" 1 "upgrade checks failed" -- \
  "$I" prepare-upgrade /essai/route-retirer.conf
vrai "… refusé (P3) : la purge à faire après un instantané, son postrm non lu, rien promis de ses données" -- \
  dit "modules de zcsplus, $OO en « rc » hors de la route" \
  "$OO is in 'rc' (removed, not purged): the upgrade wants it purged before install.sh. After a snapshot: dpkg --purge $OO; the purge runs its postrm, which has not been read here: nothing is promised for its data. Then rerun prepare-upgrade"
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
dpkg --purge "$OO" >> "$OUT/dpkg-route.log" 2>&1
attendu "modules de zcsplus, c2 suivi jusqu'à la purge : prepare-upgrade" 0 "Take the machine's snapshot now" -- \
  "$I" prepare-upgrade /essai/route-retirer.conf
vrai "… quatre paquets, sans $OO, RabbitMQ et Erlang que plus rien n'utilise" -- grep -qF \
  "upgrade will remove 4 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai zimbra-rabbitmq-server zimbra-erlang" \
  <(section "modules de zcsplus, c2 suivi jusqu'à la purge")
vrai "… sans ALERT annuaire : ni service, ni $DSH" -- \
  sans "modules de zcsplus, c2 suivi jusqu'à la purge" "ALERT directory"
attendu "modules de zcsplus, reopen après c2" 0 "reopened" -- "$I" reopen /essai/route-retirer.conf
dpkg -i "$RP/${OO}_${OO_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1; apt-mark hold "$OO" > /dev/null
printf 'zimbraServiceInstalled: onlyoffice\nzimbraServiceEnabled: onlyoffice\n' >> "$M/attr.s.$FQDN"; dsh_poser s "$DSH_S"
unite "$RELAIS" "enabled inactive 0"; systemctl start "$RELAIS"; nginx_zimbra
vrai "modules de zcsplus : le nôtre remis, à sa version, le relais en marche" -- bash -c \
  "systemctl is-active --quiet $RELAIS && [ \"\$(dpkg-query -W -f='\${Version}' $OO)\" = '$OO_V' ]"
vrai "… apt identique, $OO tenu, onlyoffice dans les services, les quatre zimlets" -- held_as_before
vrai "… $DSH de nouveau au serveur seul" -- dsh_vaut "$DSH_S" ""
# zcsplus-essai-module on the route, with ours: check says what upgrade will do with it (c4); its confirmation, refused
# without it, by « n », by three answers it does not know; then a « o », before the question of the zimlets (P6).
dpkg -i "$RP/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1; echo "données" > "$MOD_DONNEES"
attendu "modules de zcsplus, module lu sur la route : check" 0 "checks: ok" -- "$IR" check /essai/route-retirer.conf
vrai "… une ligne pour lui : retiré par upgrade après confirmation (c4)" -- \
  dit "modules de zcsplus, module lu sur la route" \
  "zcsplus: $MOD $MOD_V: removed by upgrade after confirmation (ZCSPLUS_ADDONS)"
attendu "modules de zcsplus : ZCSPLUS_ADDONS d'une valeur inconnue, check refuse" 1 \
  "ZCSPLUS_ADDONS: remove \\(or retirer\\), or empty, not 'garder'" -- "$IR" check /essai/route-modules-garder.conf
attendu "modules de zcsplus, ZCSPLUS_ADDONS vide, sans terminal" 1 \
  "ZCSPLUS_ADDONS is empty, and without a terminal nobody can confirm: set ZCSPLUS_ADDONS=remove \(to remove them\) in the answers file\. Nothing has been changed" -- \
  bash -c "\"$IR\" prepare-upgrade /essai/route-retirer.conf < /dev/null"
vrai "… le module nommé, avec ce qu'upgrade en ferait" -- grep -qF \
  "zcsplus: zcsplus module(s) to remove: $MOD_DIT; ZCSPLUS_ADDONS is empty" <(section "modules de zcsplus, ZCSPLUS_ADDONS vide")
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
attendu "modules de zcsplus, au terminal, réponse « n »" 1 \
  "answer 'n': the route keeps no zcsplus module, and without their removal the upgrade cannot be done\. Nothing has been changed" -- \
  python3 -I /essai/pty.py n -- "$IR" prepare-upgrade /essai/route-retirer.conf
vrai "… la question, avec ce qu'upgrade en ferait" -- grep -qxF "Remove them during upgrade ($MOD_DIT)? [y/N] n" \
  <(section "modules de zcsplus, au terminal, réponse « n »")
vrai "… ni état ni fermeture" -- \
  bash -c "[ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
attendu "modules de zcsplus, au terminal, trois réponses inconnues" 1 \
  "answer 'Plus tard' not understood, and it was the third: set ZCSPLUS_ADDONS=remove \(to remove them\) in the answers file, or answer y\. Nothing has been changed" -- \
  python3 -I /essai/pty.py peut-etre "?" "Plus tard" -- "$IR" prepare-upgrade /essai/route-retirer.conf
section "modules de zcsplus, au terminal, trois réponses inconnues" > /tmp/zm3
vrai "… trois questions, pas une de plus ; ni état ni fermeture" -- bash -c \
  "[ \$(grep -c 'Remove them during upgrade (' /tmp/zm3) = 3 ] && [ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance > /dev/null 2>&1"
vrai "… le module toujours là" -- bash -c "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $MOD)\" = 'ii ' ]"
vrai "… apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
attendu "modules de zcsplus, au terminal, une réponse inconnue puis « o », puis les zimlets" 0 "Take the machine's snapshot now" -- \
  python3 -I /essai/pty.py peut-etre o n -- "$IR" prepare-upgrade /essai/route.conf
L_MO="modules de zcsplus, au terminal, une réponse inconnue puis"
section "$L_MO" > /tmp/zmp
vrai "… la réponse inconnue dite, la question reposée une fois" -- grep -qxF \
  "zcsplus: answer 'peut-etre' not understood: y, yes, o or oui to remove them; n, no, non or an empty answer to stop" /tmp/zmp
vrai "… … deux fois la question, puis « o »" -- bash -c \
  "[ \$(grep -c 'Remove them during upgrade (' /tmp/zmp) = 2 ] && grep -qxF \"zcsplus: answer 'o': upgrade will remove them (ZCSPLUS_ADDONS_LIST)\" /tmp/zmp"
vrai "… les modules d'abord, les zimlets ensuite (P6)" -- avant "$L_MO" '^Remove them during upgrade \(' \
  "^zcsplus: answer 'o': upgrade will remove them \(ZCSPLUS_ADDONS_LIST\)\$" '^Remove them all during upgrade '
vrai "… l'état : son entrée dans ZCSPLUS_ADDONS_LIST, les zimlets gardés" -- bash -c \
  "grep -qxF 'ZCSPLUS_ADDONS_LIST=$MOD_E' $ST/etat && grep -qx 'ORPHAN_ZIMLETS_CHOICE=keep' $ST/etat"
vrai "… six paquets : le module avec ceux de la route, le nôtre, RabbitMQ et Erlang" -- grep -qF \
  "upgrade will remove 6 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $MOD $OO zimbra-rabbitmq-server zimbra-erlang" /tmp/zmp
vrai "… le retrait simulé : les six, les scripts du module et du nôtre" -- grep -qxF \
  "zcsplus: removal simulated, 6 package(s) and nothing else; with removal scripts, run with Zimbra stopped: $MOD $OO" /tmp/zmp
attendu "modules de zcsplus, reopen après les deux questions" 0 "reopened" -- "$IR" reopen /essai/route.conf
vrai "… le module toujours là" -- bash -c "[ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $MOD)\" = 'ii ' ]"
vrai "… apt identique, $OO toujours tenu, l'annuaire inchangé" -- held_as_before
# retirer (remove): the route to its end. A lost account at the survey stops upgrade after the cleanup; the resumption
# plays the cleanup again, with nothing left to remove. zcsplus-essai-module goes with it, confirmed by the file of
# answers (ZCSPLUS_ADDONS=remove): from here to the end of the route, the installer is its read copy, $IR.
attendu "route de zcsplus : ORPHAN_ZIMLETS=retirer, prepare-upgrade" 0 "Take the machine's snapshot now" -- \
  bash -c "\"$IR\" prepare-upgrade /essai/route-retirer-modules.conf < /dev/null"
section "route de zcsplus : ORPHAN_ZIMLETS=retirer" > /tmp/zp2
vrai "… le module confirmé par ZCSPLUS_ADDONS=remove, sans question ; son entrée dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: removal confirmed by ZCSPLUS_ADDONS=remove: $MOD_DIT' /tmp/zp2 && grep -qxF 'ZCSPLUS_ADDONS_LIST=$MOD_E' $ST/etat"
vrai "… six paquets à retirer, le module parmi eux" -- grep -qF \
  "upgrade will remove 6 Network or zcsplus package(s) in one apt transaction, with Zimbra stopped, before install.sh: zimbra-patch zimbra-zimlet-essai $MOD $OO zimbra-rabbitmq-server zimbra-erlang" /tmp/zp2
vrai "… retirer pris pour remove : upgrade les retirera tous, sans question ; remove dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: 2 deployed zimlet(s) without a package: $SHOWN; upgrade will remove them all (zmzimletctl undeploy, Zimbra started), ORPHAN_ZIMLETS=remove' /tmp/zp2 && ! grep -qF '[y/N]' /tmp/zp2 && grep -qx 'ORPHAN_ZIMLETS_CHOICE=remove' $ST/etat"
vrai "… la liste dans l'état ; ORPHAN_ZIMLETS pas dit ignoré sur la route" -- bash -c \
  "grep -qx 'ORPHAN_ZIMLETS_LIST=com_acme_essai com_zimbra_nextcloud' $ST/etat && ! grep -qF 'ignored, no zcsplus route' /tmp/zp2"
# The removal's failures, one after the other (UPG_PHASE retrait): slapd that does not start alone; the server's
# services unreadable; zmprov -l ms refused, and the services read back empty; apt-get remove refused by the prerm of
# $OO, once onlyoffice is out of LDAP. Each one leaves « failed-removal », that the next upgrade resumes from the
# start; the last resumption is the route to its end, below.
ROUTE_DIR=$(sed -n 's/^DIR=//p' "$ST/etat")
MS_ONLYOFFICE="zmprov ms $FQDN -zimbraServiceInstalled onlyoffice -zimbraServiceEnabled onlyoffice"
journal_line() { grep -n -E -- "$1" /tmp/zuj | head -n 1 | cut -d: -f1; }
# journal_order <regex>…: each one in the run's journal (/tmp/zuj), in that order.
journal_order() {
  local prev=0 n r
  for r in "$@"; do n=$(journal_line "$r"); [ -n "$n" ] && [ "$n" -gt "$prev" ] || return 1; prev=$n; done
}
# Nothing removed: the five and the module still installed, $OO still held, onlyoffice in the server's services, the
# four zimlets.
nothing_removed() {
  local p
  for p in zimbra-patch zimbra-zimlet-essai zimbra-rabbitmq-server zimbra-erlang "$MOD"; do
    [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" = 'ii ' ] || return 1
  done
  [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$OO")" = 'hi ' ] \
    && grep -qx 'zimbraServiceEnabled: onlyoffice' "$M/attr.s.$FQDN" && grep -qx 'zimbraServiceInstalled: onlyoffice' "$M/attr.s.$FQDN" \
    && [ "$(wc -l < "$M/zimlets")" = 4 ]
}
# What each failure of the removal leaves: failed-removal, access closed, install.sh not run, and the way on said.
retrait_failed() { # retrait_failed <section>
  [ "$(etat)" = failed-removal ] && nft list table inet fluid_ng_maintenance > /dev/null \
    && ! grep -q '^install\.sh ' /tmp/zuj \
    && grep -qF "access still closed, Zimbra stopped; install.sh did not run. After the fix, rerun " "$1" \
    && grep -qF "it replays the removal of the zcsplus packages, then install.sh" "$1"
}
resumed() { grep -qxF "resuming after 'failed-removal': the removal of the zcsplus packages is replayed, then install.sh" "$1"; }
# The control of zcsplus's modules by upgrade (zcsplus_addons_control), Zimbra stopped, before the simulation: the
# module held since prepare-upgrade; the installer delivered, which read none (n1); the module's postrm changed at the
# same version; another module of zcsplus come since. Each stops upgrade there, nothing removed: neither LDAP nor dpkg
# touched, « failed-removal ». The journal from here on is read again at the end of the route (n_mod).
n_mod=$(wc -l < "$M/journal")
MOD_RE="$MOD 1:2\.0-1zcsplus1"
mod_ctl() { # mod_ctl <label> <installer> <what is said of the module, an ERE>
  n_j=$(wc -l < "$M/journal")
  attendu "$1" 1 \
    "ERROR: zcsplus: zcsplus module\(s\) outside what prepare-upgrade had confirmed: $3; no package has been removed$" -- \
    env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$2" upgrade /essai/route-retirer.conf
  section "$1" > /tmp/zmc; tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
}
mod_ctl_ok() { # mod_ctl_ok <label>: before the simulation; nothing removed; failed-removal, the way on said
  local l=$1
  vrai "… avant la simulation : ni slapd seul, ni zmprov ms ou mcf, ni prerm" -- bash -c \
    "! grep -q '^ldap \|^zmprov ms \|^zmprov mcf \|^prerm ' /tmp/zuj && ! grep -q 'removal simulated' /tmp/zmc"
  vrai "… rien de retiré : les six, $OO tenu, onlyoffice dans les services, les quatre zimlets" -- nothing_removed
  vrai "… $DSH ni lu ni vidé : toujours au serveur seul" -- dsh_intact "$n_j"
  vrai "… failed-removal, la suite dite ($l)" -- retrait_failed /tmp/zmc
}
apt-mark hold "$MOD" > /dev/null
mod_ctl "modules de zcsplus, contrôle d'upgrade : le module tenu depuis prepare-upgrade" "$IR" \
  "$MOD_RE, held \(apt-mark hold\) since prepare-upgrade"
apt-mark unhold "$MOD" > /dev/null
mod_ctl_ok "module tenu"
mod_ctl "modules de zcsplus, contrôle d'upgrade : l'installeur livré, qui n'en a lu aucun" "$I" \
  "$MOD_RE, whose scripts are no longer among those read by this installer \(ZCSPLUS_ADDONS_REVIEWED\)"
mod_ctl_ok "installeur livré"
vrai "… repris depuis failed-removal" -- resumed /tmp/zmc
dpkg -i "$RP/autre/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
mod_ctl "modules de zcsplus, contrôle d'upgrade : un autre postrm à la même version" "$IR" \
  "$MOD_RE, changed since prepare-upgrade \(version or removal scripts\)"
dpkg -i "$RP/${MOD}_${MOD_V}_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
mod_ctl_ok "postrm changé"
dpkg -i "$RP/zcsplus-essai-autre_1.0_amd64.deb" >> "$OUT/dpkg-route.log" 2>&1
mod_ctl "modules de zcsplus, contrôle d'upgrade : un autre module venu depuis" "$IR" \
  "zcsplus-essai-autre 1\.0, appeared since prepare-upgrade, outside the confirmed list \(ZCSPLUS_ADDONS_LIST\)"
dpkg -P zcsplus-essai-autre > /dev/null 2>&1
mod_ctl_ok "autre module"
# b. ldap start fails: ldap stop played, nothing removed, the hold intact. reopen then refuses the state.
touch "$M/ldap-start-echec"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : slapd ne démarre pas seul" 1 \
  "ERROR: zcsplus: slapd does not start on its own \(see .*\); nothing has been removed$" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/ldap-start-echec"
section "route de zcsplus, retrait en échec : slapd" > /tmp/zfb
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… ldap stop joué après ldap start" -- journal_order '^ldap start$' '^ldap stop$'
vrai "… ni zmprov ms, ni prerm" -- bash -c "! grep -q '^zmprov ms .*zimbraService\|^prerm ' /tmp/zuj"
vrai "… rien de retiré : $OO toujours tenu, onlyoffice dans les services, les quatre zimlets" -- nothing_removed
vrai "… failed-removal, la suite dite : upgrade rejoue le retrait, puis install.sh" -- retrait_failed /tmp/zfb
vrai "… $DSH ni lu ni vidé : toujours au serveur, ni ms ni mcf" -- dsh_intact "$n_j"
vrai "… ORPHAN_ZIMLETS, celui de prepare-upgrade, pas dit ignoré" -- sans "route de zcsplus, retrait en échec : slapd" "ORPHAN_ZIMLETS=remove ignored"
attendu "route de zcsplus, retrait en échec : reopen refuse" 1 \
  "state 'failed-removal': the removal of the zcsplus packages failed, before install.sh" -- "$IR" reopen /essai/route-retirer.conf
vrai "… l'accès toujours fermé, l'état gardé" -- bash -c "nft list table inet fluid_ng_maintenance > /dev/null && [ '$(etat)' = failed-removal ]"
# failed-removal: install.sh has not run, Zimbra stopped since prepare-upgrade, the window still.
attendu "route de zcsplus, retrait en échec : status is failing" 1 "upgrade closure" -- \
  "$IR" status /essai/route-retirer.conf
vrai "… sans sonde web, et il le dit" -- sans_sonde "route de zcsplus, retrait en échec : status"
# c. The server's services unreadable before any change (gs read empty): failed after ldap stop, nothing removed.
touch "$M/gs-vide"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : services du serveur illisibles" 1 \
  "ERROR: zcsplus: the server's services are unreadable in the directory \(zmprov -l gs, see .*\); nothing has been removed$" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/gs-vide"
section "route de zcsplus, retrait en échec : services du serveur illisibles" > /tmp/zfc
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… repris depuis failed-removal" -- resumed /tmp/zfc
vrai "… jugé après ldap stop ; ni zmprov ms, ni prerm" -- bash -c \
  "grep -qx 'ldap stop' /tmp/zuj && ! grep -q '^zmprov ms .*zimbraService\|^prerm ' /tmp/zuj"
vrai "… rien de retiré : $OO toujours tenu, onlyoffice dans les services, les quatre zimlets" -- nothing_removed
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfc
vrai "… $DSH pas touché, les services illisibles : toujours au serveur, ni ms ni mcf" -- dsh_intact "$n_j"
# d. zmprov -l ms refused, the services read back empty (r1): failed, its code in services.log, nothing removed.
touch "$M/ms-echec"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : zmprov -l ms refusé, services relus vides" 1 \
  "ERROR: zcsplus: the server's services are unreadable in the directory after zmprov -l ms \(code 1, see .*\): nothing says whether onlyoffice is taken out; no package has been removed$" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/ms-echec" "$M/gs-vide"
section "route de zcsplus, retrait en échec : zmprov" > /tmp/zfd
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… zmprov ms tenté entre ldap start et ldap stop ; ni prerm" -- bash -c \
  "grep -qx 'ldap start' /tmp/zuj && grep -qxF '$MS_ONLYOFFICE' /tmp/zuj && ! grep -q '^prerm ' /tmp/zuj"
vrai "… dans cet ordre" -- journal_order '^ldap start$' "^$MS_ONLYOFFICE$" '^ldap stop$'
vrai "… le code de zmprov -l ms dans services.log" -- \
  grep -qxF "zmprov -l ms $FQDN -zimbraServiceInstalled onlyoffice -zimbraServiceEnabled onlyoffice: code 1" "$ROUTE_DIR/zcsplus/services.log"
vrai "… rien de retiré : $OO toujours tenu, onlyoffice dans les services, les quatre zimlets" -- nothing_removed
vrai "… ni REMOVED_SERVICES, ni la note de l'annuaire changé" -- bash -c \
  "! grep -q '^REMOVED_SERVICES=' $ST/etat && ! grep -qF 'has already changed' /tmp/zfd"
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfd
vrai "… $DSH pas touché, les services pas sortis : toujours au serveur, ni ms ni mcf" -- dsh_intact "$n_j"
vrai "… ni SEEN_ATTRS ni REMOVED_ATTRS" -- bash -c "! grep -q '^SEEN_ATTRS=\|^REMOVED_ATTRS=' $ST/etat"
# a. apt-get remove refused after the hold is lifted (the prerm of $OO fails): onlyoffice already out of LDAP, $OO
# still installed and held again, and the message says both, with the way on (r2).
touch "$M/prerm-echec"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : apt-get remove refusé par le prerm" 1 \
  "ERROR: zcsplus: apt-get remove failed, see .*; still installed: " -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/prerm-echec"
section "route de zcsplus, retrait en échec : apt-get remove" > /tmp/zfa
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… onlyoffice ôté des services entre ldap start et ldap stop, puis le prerm de $OO" -- \
  journal_order '^ldap start$' "^$MS_ONLYOFFICE$" '^ldap stop$' "^prerm $OO remove$"
vrai "… il le dit ; l'attribut ne porte plus onlyoffice ; REMOVED_SERVICES dans l'état" -- bash -c \
  "grep -qxF \"zcsplus: service(s) onlyoffice taken out of the server's zimbraServiceInstalled and zimbraServiceEnabled (slapd started alone, then stopped)\" /tmp/zfa && ! grep -q ': onlyoffice\$' $M/attr.s.$FQDN && grep -qx 'REMOVED_SERVICES=onlyoffice=$OO' $ST/etat"
h=$(grep -n -xF "zcsplus: $OO is no longer held (apt-mark unhold), right before its removal" /tmp/zfa | cut -d: -f1)
r=$(grep -n -F "ERROR: zcsplus: apt-get remove failed" /tmp/zfa | cut -d: -f1)
vrai "… la tenue levée, puis le retrait refusé" -- bash -c "[ -n '$h' ] && [ -n '$r' ] && [ '$h' -lt '$r' ]"
# $OO among those still installed, held again.
oo_left_held() {
  local l
  [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$OO")" = 'hi ' ] || return 1
  l=$(grep -F "ERROR: zcsplus: apt-get remove failed" /tmp/zfa) || return 1
  l=${l#*"still installed: "}; l=${l%%"; "*}
  [[ " $l " == *" $OO "* ]]
}
vrai "… $OO toujours installé, de nouveau tenu, et dit encore installé" -- oo_left_held
vrai "… le message dit l'annuaire déjà changé alors que $OO reste, et la suite : upgrade, ou l'instantané" -- grep -qF \
  "; the directory, though, has already changed: taken out of the server's services (zimbraServiceInstalled, zimbraServiceEnabled) whereas the package remains: onlyoffice ($OO still installed). Resume with " /tmp/zfa
vrai "… … qui refait le retrait sans rien remettre dans l'annuaire, ou revenir à l'instantané" -- grep -qF \
  "upgrade /essai/route-retirer.conf, which redoes the removal without putting anything back in the directory, or go back to the snapshot taken after prepare-upgrade" /tmp/zfa
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfa
# a, the fake as the VM: DSH on the server alone, emptied there in the window of slapd, after the services; g: the stop
# of the removal that follows names it, with its value before and the command that puts it back.
vrai "… $DSH vidé au serveur seul, le global déjà vide : un ms, aucun mcf ; vide aux deux niveaux" -- bash -c \
  "grep -qxF 'zmprov ms $FQDN $DSH ' /tmp/zuj && ! grep -q '^zmprov mcf $DSH ' /tmp/zuj && ! grep -q '^$DSH: ' $M/attr.s.$FQDN $M/attr.cf"
vrai "… après les services, avant ldap stop" -- journal_order '^ldap start$' "^$MS_ONLYOFFICE$" "^zmprov ms $FQDN $DSH \$" '^ldap stop$'
vrai "… dit vidé (serveur) ; SEEN_ATTRS et REMOVED_ATTRS au serveur, avec sa valeur" -- bash -c \
  "grep -qxF \"zcsplus: $DSH emptied (serveur): otherwise /service/home would answer 400 to every read once $OO is removed; previous value kept in the state (REMOVED_ATTRS)\" /tmp/zfa && grep -qxF 'SEEN_ATTRS=$DSH:serveur=$DSH_S' $ST/etat && grep -qxF 'REMOVED_ATTRS=$DSH:serveur=$DSH_S' $ST/etat"
vrai "… le message nomme $DSH, sa valeur d'avant et la commande qui la remet tant que $OO reste" -- \
  grep -qF "$(dsh_note "serveur=$DSH_S")" /tmp/zfa
vrai "… zimbraDocumentEditingJwtSecret nommé, laissé tel quel ; sa valeur ni dite, ni dans services.log, ni dans l'état" -- bash -c \
  "grep -qxF 'zcsplus: left as they are, no effect on /service/home: zimbraDocumentEditingJwtSecret (global)' /tmp/zfa && grep -qx 'zimbraDocumentEditingJwtSecret: $JWT' $M/attr.cf && ! grep -qF '$JWT' /tmp/zfa $ROUTE_DIR/zcsplus/services.log $ST/etat"
# g. Erlang left running as zimbra right before the removal: an epmd, as a zmcontrol status leaves one, and an Erlang
# node (beam.smp), both sleep under those names. epmd is stopped, and said; the node stops the route there, before the
# hold is lifted: nothing removed, the node named, and the message says LDAP changed (case a).
cp /bin/sleep /essai/epmd; cp /bin/sleep /essai/beam.smp; chmod 755 /essai/epmd /essai/beam.smp
su zimbra -s /bin/bash -c '/essai/epmd 600 & /essai/beam.smp 600 &'; sleep 1
DPKG_ROUTE="dpkg-query -W -f='\${Package} \${db:Status-Abbrev}\n' zimbra-patch zimbra-zimlet-essai $OO zimbra-rabbitmq-server zimbra-erlang"
eval "$DPKG_ROUTE" > /tmp/dpkg-route.avant 2> /dev/null
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : un nœud Erlang de zimbra en marche" 1 \
  "ERROR: zcsplus: Erlang still running as zimbra right before the removal: [0-9]+ beam\.smp; no package has been removed" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
section "route de zcsplus, retrait en échec : un nœud Erlang" > /tmp/zfg
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… repris depuis failed-removal" -- resumed /tmp/zfg
vrai "… epmd arrêté, et dit ; le nœud toujours là" -- bash -c \
  "grep -qxF \"zcsplus: zimbra's epmd stopped, right before the removal\" /tmp/zfg && ! pgrep -u zimbra -x epmd > /dev/null && pgrep -u zimbra -x beam.smp > /dev/null"
vrai "… rien de retiré : ni prerm, ni tenue levée, dpkg comme avant, $OO toujours tenu" -- bash -c \
  "! grep -q '^prerm ' /tmp/zuj && ! grep -qF \"is no longer held\" /tmp/zfg && diff -q /tmp/dpkg-route.avant <($DPKG_ROUTE 2> /dev/null) && [ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO)\" = 'hi ' ]"
vrai "… le message dit l'annuaire déjà changé alors que $OO reste" -- grep -qF \
  "no package has been removed; the directory, though, has already changed: taken out of the server's services (zimbraServiceInstalled, zimbraServiceEnabled) whereas the package remains: onlyoffice ($OO still installed)" /tmp/zfg
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfg
# h: DSH found empty on the server, seen set by the pass before (SEEN_ATTRS), $OO still there: counted as emptied, and
# the stop names it again.
vrai "… $DSH vide au serveur depuis le passage précédent, $OO toujours là : compté comme vidé ; ni ms ni mcf" -- bash -c \
  "grep -qxF 'zcsplus: $DSH empty (serveur) since an earlier pass, whereas $OO remains: counted as emptied (REMOVED_ATTRS)' /tmp/zfg && ! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj && grep -qxF 'REMOVED_ATTRS=$DSH:serveur=$DSH_S' $ST/etat"
vrai "… le message le nomme encore, avec sa valeur d'avant et la commande" -- grep -qF "$(dsh_note "serveur=$DSH_S")" /tmp/zfg
# DSH, one pass each, resumed from failed-removal and stopped by the Erlang node still running, after zcsplus_services
# (dsh_passe): each level set or not, in both modes of the fake for gs, its own values only or the global's inherited
# (gs-herite); then the stops of the part of the attributes. SEEN_ATTRS and REMOVED_ATTRS left out of the state first,
# as on a server where the route meets DSH for the first time, except with -garder. The output in /tmp/zd, the journal
# of the pass in /tmp/zuj. No label is the start of another: section() would take both.
ERLANG_RESTE="^ERROR: zcsplus: Erlang still running as zimbra right before the removal: [0-9]+ beam\.smp; no package has been removed; "
dsh_passe() { # dsh_passe [-garder] <label> <server value> <global value> <pattern> [mode[=content]…]
  local keep="" label s g pattern m
  [ "$1" != -garder ] || { keep=1; shift; }
  label=$1 s=$2 g=$3 pattern=$4; shift 4
  dsh_poser s "$s"; dsh_poser cf "$g"
  [ -n "$keep" ] || { grep -v '^SEEN_ATTRS=\|^REMOVED_ATTRS=' "$ST/etat" > /tmp/etat.dsh; cat /tmp/etat.dsh > "$ST/etat"; }
  for m; do printf '%s' "${m#*=}" > "$M/${m%%=*}"; done
  n_j=$(wc -l < "$M/journal")
  attendu "$label" 1 "$pattern" -- env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
  rm -f "$M/gs-herite" "$M"/dsh-*
  section "$label" > /tmp/zd; tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
}
etat_de() { sed -n "s/^$1=//p" "$ST/etat"; }
# After a pass that emptied DSH: the levels $1 (« global », « serveur », « global, serveur ») said, both levels empty,
# REMOVED_ATTRS and SEEN_ATTRS as $2; a mcf for the global only, a ms for the server only, the global first.
dsh_fait() {
  grep -qxF "zcsplus: $DSH emptied ($1): otherwise /service/home would answer 400 to every read once $OO is removed; previous value kept in the state (REMOVED_ATTRS)" /tmp/zd \
    && dsh_vaut "" "" && [ "$(etat_de REMOVED_ATTRS)" = "$2" ] && [ "$(etat_de SEEN_ATTRS)" = "$2" ] || return 1
  case $1 in
    global) grep -qxF "zmprov mcf $DSH " /tmp/zuj && ! grep -q "^zmprov ms [^ ]* $DSH " /tmp/zuj ;;
    serveur) grep -qxF "zmprov ms $FQDN $DSH " /tmp/zuj && ! grep -q "^zmprov mcf $DSH " /tmp/zuj ;;
    *) journal_order "^zmprov mcf $DSH \$" "^zmprov ms $FQDN $DSH \$" ;;
  esac
}
# A stop of the part of the attributes: nothing removed (no prerm, the hold kept), failed-removal, the way on said.
dsh_arret() {
  ! grep -q '^prerm ' /tmp/zuj && ! grep -qF "is no longer held" /tmp/zd \
    && [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$OO")" = 'hi ' ] && retrait_failed /tmp/zd
}
dsh_passe "route de zcsplus, $DSH au serveur seul, gs hérite du global" "$DSH_S" "" "$ERLANG_RESTE" gs-herite
vrai "… vidé au serveur seul : un ms, aucun mcf ; dit ; REMOVED_ATTRS au serveur" -- dsh_fait serveur "$DSH:serveur=$DSH_S"
dsh_passe "route de zcsplus, $DSH au global seul, gs sans héritage" "" "$DSH_G" "$ERLANG_RESTE"
vrai "… vidé au global seul : un mcf, aucun ms ; dit ; REMOVED_ATTRS au global, la valeur encodée" -- \
  dsh_fait global "$DSH:global=$DSH_G_ETAT"
dsh_passe "route de zcsplus, $DSH au global seul, gs hérite du global" "" "$DSH_G" "$ERLANG_RESTE" gs-herite
vrai "… gs le montrait au serveur : le global vidé d'abord, gs relu vide, aucun ms" -- dsh_fait global "$DSH:global=$DSH_G_ETAT"
vrai "… le message rend la valeur d'avant telle quelle, et la commande citée pour le shell" -- \
  grep -qF "$(dsh_note "global=$DSH_G")" /tmp/zd
dsh_passe "route de zcsplus, $DSH aux deux niveaux, gs hérite du global" "$DSH_S" "$DSH_G" "$ERLANG_RESTE" gs-herite
vrai "… vidé aux deux : le mcf, puis le ms ; dit ; REMOVED_ATTRS aux deux" -- \
  dsh_fait "global, serveur" "$DSH:global=$DSH_G_ETAT $DSH:serveur=$DSH_S"
# The family read at the server asks only for what zimbra-attrs.xml declares there: the callback port, set at the
# server alone, is named even when gs would refuse the secret of the JWT, declared on the global alone (a supposition,
# the mode dsh-gs-global-seul).
echo "zimbraDocumentEditingCallbackPort: 7085" >> "$M/attr.s.$FQDN"
dsh_passe "route de zcsplus, la famille lue au serveur sans le secret du JWT" "$DSH_S" "" "$ERLANG_RESTE" dsh-gs-global-seul=1
vrai "… le secret nommé au global, le port de rappel au serveur, sans valeur" -- \
  dit "route de zcsplus, la famille lue au serveur sans le secret du JWT" \
  "zcsplus: left as they are, no effect on /service/home: zimbraDocumentEditingJwtSecret (global) ; zimbraDocumentEditingCallbackPort (serveur)"
grep -v '^zimbraDocumentEditingCallbackPort: ' "$M/attr.s.$FQDN" > /tmp/attr.s; cat /tmp/attr.s > "$M/attr.s.$FQDN"
dsh_passe "route de zcsplus, $DSH à aucun niveau" "" "" "$ERLANG_RESTE"
vrai "… rien à vider, dit ; ni ms ni mcf ; ni SEEN_ATTRS ni REMOVED_ATTRS ; le message sans lui" -- bash -c \
  "grep -qxF 'zcsplus: $DSH empty (global, server), nothing to empty' /tmp/zd && ! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj && ! grep -q '^SEEN_ATTRS=\|^REMOVED_ATTRS=' $ST/etat && ! grep -qF 'Also emptied' /tmp/zd"
# f: the stops. A level that reads back set, or that cannot be read, stops the pass before any removal; what was
# already emptied is named, as the services taken out are (c1, c3).
dsh_passe "route de zcsplus, $DSH : vidage refusé au global" "$DSH_S" "$DSH_G" \
  "^ERROR: zcsplus: $DSH still set \(global\) after zmprov -l \(code 1\), see .*/services\.log; no package has been removed; the directory, though, has already changed: taken out of the server's services" dsh-refus
vrai "… un mcf tenté, le serveur pas touché ; SEEN_ATTRS au global, pas de REMOVED_ATTRS" -- bash -c \
  "grep -qxF 'zmprov mcf $DSH ' /tmp/zuj && ! grep -q '^zmprov ms [^ ]* $DSH ' /tmp/zuj && grep -qxF 'SEEN_ATTRS=$DSH:global=$DSH_G_ETAT' $ST/etat && ! grep -q '^REMOVED_ATTRS=' $ST/etat"
vrai "… les deux niveaux toujours posés" -- dsh_vaut "$DSH_S" "$DSH_G"
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
dsh_passe "route de zcsplus, $DSH : vidage sans effet au global" "$DSH_S" "$DSH_G" \
  "^ERROR: zcsplus: $DSH still set \(global\) after zmprov -l \(code 0\), see .*/services\.log; no package has been removed; the directory, though, has already changed" dsh-reste
vrai "… les deux niveaux toujours posés ; pas de REMOVED_ATTRS" -- bash -c \
  "grep -qxF '$DSH: $DSH_S' $M/attr.s.$FQDN && grep -qxF '$DSH: $DSH_G' $M/attr.cf && ! grep -q '^REMOVED_ATTRS=' $ST/etat"
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
dsh_passe "route de zcsplus, $DSH illisible au global" "$DSH_S" "$DSH_G" \
  "^ERROR: zcsplus: $DSH unreadable in the directory \(global, zmprov -l, see .*/services\.log\); no package has been removed; the directory, though, has already changed" dsh-illisible=gcf
vrai "… rien de lu pris pour vide : ni mcf ni ms, ni SEEN_ATTRS ni REMOVED_ATTRS ; la commande et son code dans services.log" -- bash -c \
  "! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj && ! grep -q '^SEEN_ATTRS=\|^REMOVED_ATTRS=' $ST/etat && grep -qxF 'zmprov -l gcf $DSH : code 1' $ROUTE_DIR/zcsplus/services.log"
vrai "… les deux niveaux toujours posés" -- dsh_vaut "$DSH_S" "$DSH_G"
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
dsh_passe "route de zcsplus, $DSH illisible au serveur, une ligne ERROR et le code 0, le global vidé" "$DSH_S" "$DSH_G" \
  "^ERROR: zcsplus: $DSH unreadable in the directory \(serveur, zmprov -l, see .*/services\.log\); no package has been removed; the directory, though, has already changed" dsh-illisible=gs-erreur
vrai "… le global vidé (un mcf), REMOVED_ATTRS au global ; aucun ms, le serveur toujours posé" -- bash -c \
  "grep -qxF 'zmprov mcf $DSH ' /tmp/zuj && ! grep -q '^zmprov ms [^ ]* $DSH ' /tmp/zuj && grep -qxF 'REMOVED_ATTRS=$DSH:global=$DSH_G_ETAT' $ST/etat && grep -qxF '$DSH: $DSH_S' $M/attr.s.$FQDN && ! grep -q '^$DSH: ' $M/attr.cf"
vrai "… le message nomme le global déjà vidé, sa valeur d'avant et la commande" -- grep -qF "$(dsh_note "global=$DSH_G")" /tmp/zd
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
dsh_passe "route de zcsplus, $DSH illisible au serveur, sans la ligne du nom" "$DSH_S" "" \
  "^ERROR: zcsplus: $DSH unreadable in the directory \(serveur, zmprov -l, see .*/services\.log\); no package has been removed" dsh-illisible=gs-sans-nom
vrai "… gs sans « # name » pas pris pour lu : aucun ms, le serveur toujours posé, ni SEEN_ATTRS ni REMOVED_ATTRS" -- bash -c \
  "! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj && grep -qxF '$DSH: $DSH_S' $M/attr.s.$FQDN && ! grep -q '^SEEN_ATTRS=\|^REMOVED_ATTRS=' $ST/etat"
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
dsh_passe "route de zcsplus, $DSH relu illisible au serveur après le ms" "$DSH_S" "" \
  "^ERROR: zcsplus: $DSH unreadable in the directory after zmprov -l \(code 0, serveur, see .*/services\.log\): nothing says whether it is emptied; no package has been removed" dsh-illisible-apres=gs
vrai "… le ms fait ; SEEN_ATTRS au serveur, pas de REMOVED_ATTRS" -- bash -c \
  "grep -qxF 'zmprov ms $FQDN $DSH ' /tmp/zuj && grep -qxF 'SEEN_ATTRS=$DSH:serveur=$DSH_S' $ST/etat && ! grep -q '^REMOVED_ATTRS=' $ST/etat"
vrai "… rien de retiré ; failed-removal, la suite dite" -- dsh_arret
# h again, from that stop: DSH empty on the server now, seen set by the pass before, never read back.
dsh_passe -garder "route de zcsplus, $DSH : reprise après le serveur relu illisible" "" "" "$ERLANG_RESTE"
vrai "… vide au serveur, vu posé avant (SEEN_ATTRS), $OO toujours là : compté comme vidé, REMOVED_ATTRS ; ni ms ni mcf" -- bash -c \
  "grep -qxF 'zcsplus: $DSH empty (serveur) since an earlier pass, whereas $OO remains: counted as emptied (REMOVED_ATTRS)' /tmp/zd && ! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj && grep -qxF 'REMOVED_ATTRS=$DSH:serveur=$DSH_S' $ST/etat"
vrai "… le message le nomme, avec sa valeur d'avant" -- grep -qF "$(dsh_note "serveur=$DSH_S")" /tmp/zd
# c, the fake's default mode; last, so that the route goes on with DSH emptied at both levels.
dsh_passe "route de zcsplus, $DSH aux deux niveaux, gs sans héritage" "$DSH_S" "$DSH_G" "$ERLANG_RESTE"
vrai "… vidé aux deux : le mcf, puis le ms ; dit ; REMOVED_ATTRS aux deux" -- \
  dsh_fait "global, serveur" "$DSH:global=$DSH_G_ETAT $DSH:serveur=$DSH_S"
vrai "… le message nomme les deux, avec leurs valeurs d'avant et leurs commandes" -- \
  grep -qF "$(dsh_note "global=$DSH_G" "serveur=$DSH_S")" /tmp/zd
pkill -u zimbra -x beam.smp; sleep 1; rm -f /essai/beam.smp
# e. zmprov -l ms done, then the services read back empty: the failure of d, but LDAP changed (n6). onlyoffice put back
# in the server's services and REMOVED_SERVICES left out of the state first, as on a server where this is the first
# failure. The resumption finds onlyoffice out while $OO stays: seen before zmprov (SEEN_SERVICES), counted as taken
# out (REMOVED_SERVICES), and the failure of apt-get remove that follows says LDAP changed.
printf 'zimbraServiceInstalled: onlyoffice\nzimbraServiceEnabled: onlyoffice\n' >> "$M/attr.s.$FQDN"
grep -v '^REMOVED_SERVICES=\|^SEEN_SERVICES=' "$ST/etat" > /tmp/etat.n6; cat /tmp/etat.n6 > "$ST/etat"
touch "$M/ms-vide-apres"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait en échec : services ôtés puis relus vides" 1 \
  "ERROR: zcsplus: the server's services are unreadable in the directory after zmprov -l ms \(code 0, see .*\): nothing says whether onlyoffice is taken out; no package has been removed$" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/ms-vide-apres" "$M/gs-vide"
section "route de zcsplus, retrait en échec : services ôtés puis relus vides" > /tmp/zfe
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… onlyoffice ôté de l'attribut ; SEEN_SERVICES dans l'état, pas REMOVED_SERVICES ; ni prerm" -- bash -c \
  "grep -qxF '$MS_ONLYOFFICE' /tmp/zuj && ! grep -q ': onlyoffice\$' $M/attr.s.$FQDN && grep -qx 'SEEN_SERVICES=onlyoffice=$OO' $ST/etat && ! grep -q '^REMOVED_SERVICES=' $ST/etat && ! grep -q '^prerm ' /tmp/zuj"
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfe
touch "$M/prerm-echec"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, reprise après des services relus vides : apt-get remove refusé" 1 \
  "ERROR: zcsplus: apt-get remove failed, see .*; the directory, though, has already changed: .*onlyoffice \($OO still installed\)" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/prerm-echec"
section "route de zcsplus, reprise après des services relus vides" > /tmp/zfe2
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… repris depuis failed-removal" -- resumed /tmp/zfe2
vrai "… onlyoffice dit absent de l'annuaire depuis le passage précédent, compté comme ôté" -- dit "route de zcsplus, reprise après des services relus vides" \
  "zcsplus: service(s) onlyoffice absent from the directory since an earlier pass, whereas the package remains: counted as taken out (REMOVED_SERVICES)"
vrai "… REMOVED_SERVICES dans l'état ; aucun zmprov ms ; le prerm de $OO joué, $OO de nouveau tenu" -- bash -c \
  "grep -qx 'REMOVED_SERVICES=onlyoffice=$OO' $ST/etat && ! grep -q '^zmprov ms .*zimbraService' /tmp/zuj && grep -qx 'prerm $OO remove' /tmp/zuj && [ \"\$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO)\" = 'hi ' ]"
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zfe2
# f. The removal done, the purge of $OO refused (its postrm fails on purge): it stays in « rc », and upgrade stops
# there, before install.sh. On the way: onlyoffice already out, the hold lifted again, the rest removed in one
# transaction (the prerm played), the relay gone with it.
touch "$M/postrm-echec"
# An epmd of zimbra's again: stopped right before the removal, which goes on.
su zimbra -s /bin/bash -c '/essai/epmd 600 &'; sleep 1
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus, retrait fait, purge de $OO refusée" 1 \
  "ERROR: zcsplus: dpkg --purge failed, see .*/retrait\.log; still in 'rc': $OO$" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-retirer.conf
rm -f "$M/postrm-echec"
section "route de zcsplus, retrait fait, purge" > /tmp/zff
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… repris depuis failed-removal" -- resumed /tmp/zff
vrai "… onlyoffice déjà ôté : rien à ôter, aucun zmprov ms" -- bash -c \
  "grep -qxF \"zcsplus: service(s) onlyoffice absent from the server's zimbraServiceInstalled and zimbraServiceEnabled, nothing to take out\" /tmp/zff && ! grep -q '^zmprov ms .*zimbraService' /tmp/zuj"
vrai "… slapd seul démarré puis arrêté, avant le retrait (le prerm et le postrm de $OO), puis sa purge tentée" -- \
  journal_order '^ldap start$' '^ldap stop$' "^prerm $OO remove$" "^postrm $OO remove$" "^postrm $OO purge$"
vrai "… le relais part avec $OO : dit, et noté pour reopen (REMOVED_UNITS)" -- bash -c \
  "grep -qxF 'zcsplus: $RELAIS goes with $OO; reopen will not restart it' /tmp/zff && grep -qx 'REMOVED_UNITS=$RELAIS=$OO' $ST/etat"
h=$(grep -n -xF "zcsplus: $OO is no longer held (apt-mark unhold), right before its removal" /tmp/zff | cut -d: -f1)
r=$(grep -n -E "^zcsplus: [0-9]+ package\(s\) removed in one apt transaction" /tmp/zff | cut -d: -f1)
vrai "… la tenue levée de nouveau juste avant, puis le reste retiré en une transaction ; aucun des cinq installé, l'unité du relais partie" -- bash -c \
  "[ -n '$h' ] && [ -n '$r' ] && [ '$h' -lt '$r' ] && ! dpkg-query -W -f='\${db:Status-Abbrev}\n' zimbra-patch zimbra-zimlet-essai $OO zimbra-rabbitmq-server zimbra-erlang 2> /dev/null | grep -q '^.i' && [ ! -e /usr/lib/systemd/system/$RELAIS ]"
e=$(grep -n -xF "zcsplus: zimbra's epmd stopped, right before the removal" /tmp/zff | cut -d: -f1)
vrai "… epmd arrêté et dit, juste avant la tenue levée" -- bash -c \
  "[ -n '$e' ] && [ -n '$h' ] && [ '$e' -lt '$h' ] && ! pgrep -u zimbra -x epmd > /dev/null"
rm -f /essai/epmd
vrai "… $OO resté connu de dpkg (config-files)" -- bash -c \
  "[[ \$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO) == ?c* ]]"
vrai "… le module retiré, pas purgé : en « rc », son fichier parti, ses données laissées" -- bash -c \
  "[[ \$(dpkg-query -W -f='\${db:Status-Abbrev}' $MOD) == rc* ]] && [ ! -e $MOD_DIR/module.txt ] && [ -e $MOD_DONNEES ]"
vrai "… de nouveau failed-removal, la suite dite" -- retrait_failed /tmp/zff
vrai "… $DSH vide aux deux niveaux depuis un passage précédent : compté comme vidé ; ni ms ni mcf" -- bash -c \
  "grep -qxF 'zcsplus: $DSH empty (global, serveur) since an earlier pass, whereas $OO remains: counted as emptied (REMOVED_ATTRS)' /tmp/zff && ! grep -qE '^zmprov (ms [^ ]+|mcf) $DSH ' /tmp/zuj"
# The route to its end, from failed-removal. A lost account at the survey stops upgrade after the cleanup; the
# resumption plays the cleanup again, with nothing left to remove. A zimlet without a package that prepare-upgrade did
# not list, as one install.sh would leave without a package: outside the choice, kept. ORPHAN_ZIMLETS=keep given to
# upgrade, the slip of a -e to the wrong step: said, and left aside; the choice of prepare-upgrade is followed.
echo com_acme_tardif >> "$M/zimlets"
touch "$M/perte-compte"
# A class of service that names a zimlet absent from LDAP, and one deployed; what a zimbra-onlyoffice leaves in
# /opt/zimbra/onlyoffice once removed, outside any package. The cleanup says both, and changes neither.
printf 'zimbraZimletAvailableZimlets: !com_zextras_client\nzimbraZimletAvailableZimlets: +com_zimbra_email\n' > "$M/zimbraCOS.ldif"
mkdir -p /opt/zimbra/onlyoffice/documentserver/App_Data/cache && : > /opt/zimbra/onlyoffice/documentserver/App_Data/cache/reste
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus : upgrade, un compte en moins au relevé, après failed-removal" 1 "the survey after is not the one before" -- \
  env PREPARE_DOWN_TRIES=3 PREPARE_DOWN_NAP=1 "$IR" upgrade /essai/route-keep.conf
section "route de zcsplus : upgrade, un compte en moins" > /tmp/zu
tail -n +$((n_j + 1)) "$M/journal" > /tmp/zuj
vrai "… repris depuis failed-removal" -- resumed /tmp/zu
vrai "… ORPHAN_ZIMLETS=keep donné à upgrade : dit ignoré, prepare-upgrade ayant fixé remove" -- grep -qxF \
  "ORPHAN_ZIMLETS=keep ignored: prepare-upgrade fixed remove; rerun prepare-upgrade to change it" /tmp/zu
vrai "… les six dits déjà retirés ; ni slapd seul, ni zmprov ms, ni prerm, ni nouvelle transaction apt" -- bash -c \
  "l=\$(grep '^zcsplus: already removed by an earlier pass: ' /tmp/zu) && for p in zimbra-patch zimbra-zimlet-essai $MOD $OO zimbra-rabbitmq-server zimbra-erlang; do grep -qw -- \"\$p\" <<<\"\$l\" || exit 1; done && ! grep -q '^ldap \|^prerm \|^zmprov ms .*zimbraService' /tmp/zuj && ! grep -qE '^zcsplus: [0-9]+ package\\(s\\) removed in one apt transaction' /tmp/zu"
vrai "… $OO, resté en « rc », purgé à la reprise (son postrm), avant install.sh" -- bash -c \
  "grep -qxF \"zcsplus: 1 package(s) purged, which were in 'rc' after the removal: $OO\" /tmp/zu"
vrai "… … dans cet ordre" -- journal_order "^postrm $OO purge$" '^install\.sh '
# Required: $OO unknown to dpkg when install.sh runs (the fake notes a package of the route still known to it) and
# after it, and onlyoffice in neither attribute of the server.
vrai "… quand install.sh tourne et après lui : $OO inconnu de dpkg, onlyoffice dans aucun des deux attributs du serveur" -- bash -c \
  "! grep -q '^dpkg connaît encore' $M/journal && [[ \$(dpkg-query -W -f='\${db:Status-Abbrev}' $OO 2> /dev/null) != ?[!n]* ]] && ! grep -qxE 'zimbraService(Installed|Enabled): onlyoffice' $M/attr.s.$FQDN"
vrai "… la base onlyoffice laissée, et dite avec la commande pour la retirer à la main" -- bash -c \
  "grep -qF \"zcsplus: the onlyoffice database, of the removed $OO, remains in Zimbra's MariaDB\" /tmp/zu && grep -qF \"DROP DATABASE onlyoffice\" /tmp/zu && [ -d /opt/zimbra/db/data/onlyoffice ]"
vrai "… le zimlet de la route retiré" -- grep -qxF "zcsplus: 1 zimlet(s) of the modern UI or of Network removed" /tmp/zu
vrai "… les deux sans paquet retirés, comme décidé par prepare-upgrade" -- grep -qxF \
  "zcsplus: 2 zimlet(s) without package removed, as decided by prepare-upgrade (ORPHAN_ZIMLETS_CHOICE=remove): com_acme_essai com_zimbra_nextcloud" /tmp/zu
vrai "… celui hors de la liste gardé, et dit en ALERT : hors du choix fait" -- grep -qxF \
  "ALERT zcsplus: zimlet(s) kept, without package since install.sh, outside the choice made by prepare-upgrade (ORPHAN_ZIMLETS_CHOICE=remove, which only applies to its list), for the administrator to decide: com_acme_tardif" /tmp/zu
vrai "… le cache des zimlets vidé une fois, après les retraits" -- bash -c \
  "[ \$(grep -cx 'zmprov fc zimlet' /tmp/zuj) = 1 ] && [ \$(grep -n '^zmzimletctl undeploy ' /tmp/zuj | tail -n 1 | cut -d: -f1) -lt \$(grep -nx 'zmprov fc zimlet' /tmp/zuj | cut -d: -f1) ]"
vrai "… l'annuaire relu : plus rien de ce que la route retire, sans ALERT" -- bash -c \
  "grep -qxF 'zcsplus: zimlets read again after the cleanup (zmzimletctl -l listZimlets): no com_zextras_*, and none of those the route removes' /tmp/zu && ! grep -qF 'still deployed after the cleanup' /tmp/zu"
vrai "… le zimlet qu'une classe nomme sans qu'il soit déployé : dit, la classe laissée" -- grep -qxF \
  "zcsplus: 1 zimlet(s) named by 1 class(es) of service (zimbraZimletAvailableZimlets) without being deployed: com_zextras_client; the route leaves the classes as they are" /tmp/zu
vrai "… /opt/zimbra/onlyoffice laissé sans paquet : dit, rien retiré" -- bash -c \
  "grep -qF \"zcsplus: /opt/zimbra/onlyoffice remains on disk, without package (1 file(s)); the route removes none of it.\" /tmp/zu && [ -e /opt/zimbra/onlyoffice/documentserver/App_Data/cache/reste ]"
vrai "… trois undeploy ; dans l'annuaire, restent celui qu'un paquet porte et celui hors de la liste ; état failed-check" -- bash -c \
  "[ \$(grep -c '^zmzimletctl undeploy ' /tmp/zuj) = 3 ] && ! grep -qx 'zmzimletctl undeploy com_acme_tardif' /tmp/zuj && [ \"\$(LC_ALL=C sort $M/zimlets | paste -sd' ' -)\" = 'com_acme_tardif com_zimbra_email' ] && [ '$(etat)' = failed-check ]"
rm -f "$M/perte-compte"; monde ldap.zimbraAccount 3
# The replay with the state as a route that removed zcsplus's zimbra-onlyoffice leaves it: its entry added to
# ZCSPLUS_ADDONS_LIST, which only the cleanup reads from here on. The line of the database then says whose it was; the
# run above said ours.
grep -v '^ZCSPLUS_ADDONS_LIST=' "$ST/etat" > /tmp/etat.oo; echo "ZCSPLUS_ADDONS_LIST=$MOD_E $OO_E" >> /tmp/etat.oo
cat /tmp/etat.oo > "$ST/etat"; rm -f /tmp/etat.oo
# What a module's scripts would leave outside its package once it is removed: a jar in an extension of its own, laid
# here by hand. The controls at the end of upgrade say it, mailboxd having loaded it.
mkdir -p /opt/zimbra/lib/ext/zcsplus-essai-module && : > /opt/zimbra/lib/ext/zcsplus-essai-module/module.jar
# A com_zextras_* zimlet in LDAP since the run above, without a package (prepare-upgrade would refuse it, upgrade does
# not read it again): the re-read after the cleanup says it in an ALERT. And a second zimlet absent from LDAP, named by
# the same class of service: the class is counted once.
echo com_zextras_tardif >> "$M/zimlets"
printf 'zimbraZimletAvailableZimlets: !com_zextras_client\nzimbraZimletAvailableZimlets: +com_zimbra_email\nzimbraZimletAvailableZimlets: com_zextras_drive\n' > "$M/zimbraCOS.ldif"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus : upgrade reprend, le nettoyage rejoué" 0 "Upgrade done" -- "$IR" upgrade /essai/route-retirer.conf
section "route de zcsplus : upgrade reprend" > /tmp/zq
vrai "… rien de nouveau à retirer : ni undeploy, ni slapd seul, ni retrait ; la GA.11 en place" -- bash -c \
  "! tail -n +$((n_j + 1)) $M/journal | grep -q '^zmzimletctl undeploy \|^ldap \|^prerm ' && ! grep -q 'without package removed' /tmp/zq && [ \"\$(dpkg-query -W -f='\${Version}' zimbra-core)\" = 10.1.21.GA.11.UBUNTU22.64+zcsng1 ]"
vrai "… il redit : aucun zimlet de la route à retirer" -- grep -qxF "zcsplus: 0 zimlet(s) of the modern UI or of Network removed" /tmp/zq
vrai "… et redit celui hors de la liste, toujours là" -- bash -c \
  "grep -qF 'outside the choice made by prepare-upgrade' /tmp/zq && grep -qx com_acme_tardif $M/zimlets"
vrai "… la base onlyoffice redite, celle du $OO de zcsplus, sans rien dire de ce qu'elle tient" -- bash -c \
  "grep -qF \"zcsplus: the onlyoffice database, of the removed $OO (zcsplus's), remains in Zimbra's MariaDB; the route removes no database. To remove it, with Zimbra started: \" /tmp/zq && ! grep -qF 'the state of the conversions' /tmp/zq"
vrai "… dans les contrôles ; toujours là" -- bash -c \
  "grep -qxF \"  - zcsplus: onlyoffice database left in Zimbra's MariaDB, to remove by hand if wanted (see above)\" /tmp/zq && [ -d /opt/zimbra/db/data/onlyoffice ]"
vrai "… les contrôles disent les modules retirés après confirmation, leurs données sur disque" -- grep -qxF \
  "  - zcsplus: zcsplus module(s) removed after confirmation (ZCSPLUS_ADDONS_LIST): $MOD $MOD_V, $OO $OO_Z; their data remain on disk" /tmp/zq
vrai "… et le module resté en « rc », sa purge laissée à l'administrateur" -- grep -qxF \
  "  - zcsplus: left in 'rc' (removed, not purged): $MOD; no effect on Zimbra. dpkg --purge $MOD would make dpkg forget them, but the purge runs a branch of their postrm that the route has not judged: nothing is promised about their data" /tmp/zq
vrai "… les contrôles disent le jar laissé hors de tout paquet, que mailboxd charge" -- grep -qxF \
  "  - ALERT lib/ext: jar(s) that no package owns, in lib/ext/zcsplus-essai-module (1): mailboxd of v1 loads them" /tmp/zq
rm -r /opt/zimbra/lib/ext/zcsplus-essai-module
vrai "… rejoué, ni cache vidé ; le com_zextras_* déployé depuis : l'annuaire relu le dit en ALERT, par son nom seul" -- bash -c \
  "! tail -n +$((n_j + 1)) $M/journal | grep -qx 'zmprov fc zimlet' && grep -qxF 'ALERT zcsplus: zimlet(s) still deployed after the cleanup, without package (zmzimletctl -l listZimlets): com_zextras_tardif' /tmp/zq && ! grep -qF 'zcsplus: zimlets read again after the cleanup' /tmp/zq"
vrai "… deux zimlets absents nommés par une seule classe : la classe comptée une fois, laissée" -- grep -qxF \
  "zcsplus: 2 zimlet(s) named by 1 class(es) of service (zimbraZimletAvailableZimlets) without being deployed: com_zextras_client com_zextras_drive; the route leaves the classes as they are" /tmp/zq
vrai "… le répertoire redit" -- grep -qxF \
  "  - zcsplus: /opt/zimbra/onlyoffice left on disk without package, to remove by hand if wanted (see above)" /tmp/zq
rm -f "$M/zimbraCOS.ldif"; rm -r /opt/zimbra/onlyoffice
grep -vx com_zextras_tardif "$M/zimlets" > /tmp/zimlets.n; cat /tmp/zimlets.n > "$M/zimlets"; rm -f /tmp/zimlets.n
vrai "… le module retiré une fois, jamais purgé par la route ; ses données toujours là" -- bash -c \
  "tail -n +$((n_mod + 1)) $M/journal > /tmp/zmj && [ \$(grep -cx 'prerm $MOD remove' /tmp/zmj) = 1 ] && grep -qx 'postrm $MOD remove' /tmp/zmj && ! grep -q '^postrm $MOD purge' /tmp/zmj && [ -e $MOD_DONNEES ]"
vrai "… les contrôles disent $DSH vidé aux deux niveaux avant le retrait, et le secret du JWT laissé, sans sa valeur" -- bash -c \
  "grep -qxF \"  - zcsplus: emptied before the removal: $DSH (global, serveur); previous value(s) kept in the state (REMOVED_ATTRS), not to be put back without $OO\" /tmp/zq && grep -qxF '  - zcsplus: left as they are, no effect on /service/home: zimbraDocumentEditingJwtSecret (global)' /tmp/zq && ! grep -qF '$JWT' /tmp/zq"
vrai "… aucune ALERT annuaire : $DSH vide aux deux niveaux" -- sans "route de zcsplus : upgrade reprend" "ALERT directory"
vrai "… … et vide en effet, au global comme au serveur" -- dsh_vaut "" ""
# reopen: the relay left with its package, said as such, nothing started. The state kept aside first, for the replay.
cp "$ST/etat" /tmp/etat-route-fait
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus : reopen une fois fait, le relais parti avec son paquet" 0 \
  "^start: $RELAIS_RE removed with $OO by the zcsplus route, nothing to start$" -- "$IR" reopen /essai/route-retirer.conf
vrai "… sans ALERT pour le relais" -- sans "route de zcsplus : reopen une fois fait" "ALERT start"
vrai "… reopen dit $DSH vidé par la route, la valeur d'avant dans l'état, à ne pas remettre sans $OO" -- \
  dit "route de zcsplus : reopen une fois fait" "directory: emptied by the zcsplus route: $DSH (global, serveur); previous value(s) kept in the state ($ROUTE_DIR/etat, REMOVED_ATTRS), not to be put back without $OO"
vrai "… il ne le remet pas : vide aux deux niveaux ; REMOVED_ATTRS dans l'état gardé" -- bash -c \
  "! grep -q '^$DSH: ' $M/attr.s.$FQDN $M/attr.cf && grep -qxF 'REMOVED_ATTRS=$DSH:global=$DSH_G_ETAT $DSH:serveur=$DSH_S' $ROUTE_DIR/etat"
vrai "… aucun systemctl start du relais ; rouvert, ni état ni fermeture" -- bash -c \
  "! tail -n +$((n_j + 1)) $M/journal | grep -qx 'systemctl start $RELAIS' && [ ! -e $ST/etat ] && ! nft list table inet fluid_ng_maintenance"
# Replayed on that state, as a reopen stopped before its end leaves it, with a unit of that name back (a file in
# /etc/systemd/system) that fails: started, and reported as any unit that does not start.
cp /tmp/etat-route-fait "$ST/etat"
printf '[Service]\nExecStart=/bin/false\nExecStop=/bin/true\n' > "/etc/systemd/system/$RELAIS"
n_j=$(wc -l < "$M/journal")
attendu "route de zcsplus : reopen rejoué, une unité de ce nom revenue qui ne démarre pas" 0 \
  "^ALERT start: $RELAIS_RE does not start again \(systemctl status $RELAIS_RE\)$" -- "$IR" reopen /essai/route-retirer.conf
vrai "… démarrée, en échec, et l'accès rouvert quand même" -- bash -c \
  "tail -n +$((n_j + 1)) $M/journal | grep -qx 'systemctl start $RELAIS' && [ \"\$(cat $U/$RELAIS)\" = 'enabled failed 0' ] && [ ! -e $ST/etat ]"
rm -f "/etc/systemd/system/$RELAIS" "${U:?}/$RELAIS" /tmp/etat-route-fait
# i: the route done, $OO gone. DSH set again (by hand, or a vidage undone) is an ALERT of check, status and configure,
# with the commands that empty it: never a refusal (the same code as without), and configure leaves it set. The levels
# it names (n1): « serveur » only for a value of the server's own, in both modes of the fake.
trace_code() { # trace_code <label> -- command…: as trace, and its code on standard output
  local label=$1 out rc; shift 2; out=$("$@" 2>&1); rc=$?; printf '%s\n' "== $label" "$out" >> "$OUT/sorties.log"; echo "$rc"
}
dsh_poser s ""; dsh_poser cf ""
c0=$(trace_code "route faite, $DSH vide : check" -- "$I" check /essai/route-retirer.conf)
s0=$(trace_code "route faite, $DSH vide : status" -- "$I" status /essai/route-retirer.conf)
k0=$(trace_code "route faite, $DSH vide : configure" -- "$I" configure /essai/route-retirer.conf)
vrai "route faite, $OO parti, $DSH vide : aucune ALERT annuaire au check" -- sans "route faite, $DSH vide : check" "ALERT directory"
vrai "… ni au status" -- sans "route faite, $DSH vide : status" "ALERT directory"
vrai "… ni au configure" -- sans "route faite, $DSH vide : configure" "ALERT directory"
dsh_poser s "$DSH_S"
c1=$(trace_code "route faite, $DSH posé au serveur : check" -- "$I" check /essai/route-retirer.conf)
vrai "route faite, $DSH posé au serveur : check dit l'ALERT (serveur), avec les commandes qui le vident" -- \
  dit "route faite, $DSH posé au serveur : check" "$(dsh_alerte serveur)"
vrai "… … pas un refus : le même code que sans ($c0)" -- [ "$c1" = "$c0" ]
s1=$(trace_code "route faite, $DSH posé au serveur : status" -- "$I" status /essai/route-retirer.conf)
vrai "… status : la même ALERT" -- dit "route faite, $DSH posé au serveur : status" "$(dsh_alerte serveur)"
vrai "… … pas un défaut : le même code que sans ($s0)" -- [ "$s1" = "$s0" ]
n_j=$(wc -l < "$M/journal")
k1=$(trace_code "route faite, $DSH posé au serveur : configure" -- "$I" configure /essai/route-retirer.conf)
vrai "… configure : la même ALERT" -- dit "route faite, $DSH posé au serveur : configure" "$(dsh_alerte serveur)"
vrai "… … le même code que sans ($k0)" -- [ "$k1" = "$k0" ]
vrai "… … il ne le vide pas : ni ms ni mcf, toujours au serveur" -- dsh_intact "$n_j"
dsh_poser s ""; dsh_poser cf "$DSH_G"
trace "route faite, $DSH posé au global : check" -- "$I" check /essai/route-retirer.conf
vrai "route faite, $DSH posé au global : check dit l'ALERT (global)" -- dit "route faite, $DSH posé au global : check" "$(dsh_alerte global)"
touch "$M/gs-herite"
trace "route faite, $DSH au global, gs hérite du global : check" -- "$I" check /essai/route-retirer.conf
vrai "route faite, $DSH au global, gs hérite : l'ALERT dit le global seul, gs montrant la même valeur" -- \
  dit "route faite, $DSH au global, gs hérite du global : check" "$(dsh_alerte global)"
dsh_poser s "$DSH_S"
trace "route faite, $DSH aux deux niveaux, gs hérite du global : status" -- "$I" status /essai/route-retirer.conf
vrai "route faite, $DSH aux deux niveaux, gs hérite : status dit l'ALERT (global, serveur)" -- \
  dit "route faite, $DSH aux deux niveaux, gs hérite du global : status" "$(dsh_alerte "global, serveur")"
rm -f "$M/gs-herite"
trace "route faite, $DSH aux deux niveaux, gs sans héritage : check" -- "$I" check /essai/route-retirer.conf
vrai "route faite, $DSH aux deux niveaux : check dit l'ALERT (global, serveur)" -- \
  dit "route faite, $DSH aux deux niveaux, gs sans héritage : check" "$(dsh_alerte "global, serveur")"
dsh_poser s ""; dsh_poser cf ""; grep -v '^zimbraDocumentEditingJwtSecret: ' "$M/attr.cf" > /tmp/cf.n; cat /tmp/cf.n > "$M/attr.cf"
dpkg -P essai-zimlets-foss zimbra-patch zimbra-zimlet-essai "$OO" zimbra-rabbitmq-server zimbra-erlang "$MOD" > /dev/null 2>&1
rm -rf "$MOD_DIR" "$IR" /tmp/oo-postrm /tmp/zmj
rm -rf "$RP" "$TREES" /essai/relais /essai/relais.conf /essai/route*.conf /essai/pty.py /opt/zimbra/db/data/onlyoffice "$M/zimlets"

[ "$echec" = 0 ] && echo "RÉSULTAT : conforme" || echo "RÉSULTAT : en échec"
exit "$echec"
