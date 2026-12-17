#!/bin/bash
# Essay of fluid-ng-limites-config in a throwaway Ubuntu container, without Zimbra: the real script as root, the real
# user "zimbra", a real SQLite database with the tables of cbpolicyd that the module touches, and stand-ins for
# zmprov, zmmtactl, configrewrite, postconf and zmcbpolicydctl that keep a trace. The stand-in service is a real daemon
# that listens and answers "action=dunno", at the addresses the case allows.
#
# What this does NOT prove (TO VERIFY ON VM): the real names and outputs of the Zimbra tools, the real
# schema of cbpolicyd (the columns here are those of the 01-12 fiche, which ran on a VM), that a CONNECT probe moves no
# counter, and the first start on a server where LDAP does not have the service yet (seen on a server: the flag comes first).
#
# Usage, on the forge (never on the Mac; podman, image with sqlite3, perl, util-linux, bash):
#   podman run --rm --user 0:0 -v <paquets/fluid-ng-limites>:/essai:ro <image> /essai/essai-conteneur.sh
set -u
SRC=${1:-/essai/racine/usr/sbin/fluid-ng-limites-config}
fail=0
ok() { echo "ok : $*"; }
ko() { echo "ÉCHEC : $*"; fail=1; }
code() { # code <description> <expected> <command…>
  local d=$1 c=$2; shift 2
  "$@" >/tmp/out.log 2>&1; local r=$?
  if [ "$r" -eq "$c" ]; then ok "$d (code $r)"; else ko "$d: code $r, expected $c: $(tail -n 4 /tmp/out.log | tr '\n' ' ')"; fi
}
egal() { if [ "$2" = "$3" ]; then ok "$1 ($2)"; else ko "$1: got '$2', expected '$3'"; fi; }
CFG=/usr/sbin/fluid-ng-limites-config
E=/tmp/etat; mkdir -p $E; chmod 1777 $E; touch $E/zmprov.log; chmod 666 $E/zmprov.log
DB=/opt/zimbra/data/cbpolicyd/db/cbpolicyd.sqlitedb
q() { sqlite3 -batch -noheader "$DB" "$1"; }

# --- stand-ins
command -v sqlite3 >/dev/null || { echo "sqlite3 missing in the image"; exit 2; }
command -v perl >/dev/null || { echo "perl missing in the image"; exit 2; }
useradd -r -U -d /opt/zimbra -s /bin/bash zimbra 2>/dev/null
mkdir -p /opt/zimbra/bin /opt/zimbra/libexec /opt/zimbra/data/cbpolicyd/db
install -m 755 "$SRC" $CFG
cat > /opt/zimbra/bin/zmhostname <<'EOF'
#!/bin/bash
echo mta.essai
EOF
cat > /opt/zimbra/bin/zmprov <<'EOF'
#!/bin/bash
# zmprov -l gs HOST <attr> | zmprov -l ms HOST +zimbraServiceInstalled cbpolicyd +zimbraServiceEnabled cbpolicyd | -zimbraServiceEnabled cbpolicyd
E=/tmp/etat
echo "$*" >> $E/zmprov.log
[ ! -e $E/zmprov-refuse ] || [ "$2" != ms ] || exit 1
case "$2" in
  gs) case "$4" in
        zimbraServiceInstalled) echo "zimbraServiceInstalled: mta"; [ -e $E/installed ] && echo "zimbraServiceInstalled: cbpolicyd" ;;
        zimbraServiceEnabled)   echo "zimbraServiceEnabled: mta"; [ -e $E/enabled ] && echo "zimbraServiceEnabled: cbpolicyd" ;;
      esac ;;
  ms) shift 3; for a in "$@"; do case "$a" in
        +zimbraServiceInstalled) : ;; cbpolicyd) : ;;
        +zimbraServiceEnabled) touch $E/enabled ;;
        -zimbraServiceEnabled) rm -f $E/enabled ;;
        -zimbraServiceInstalled) rm -f $E/installed ;;
      esac; done
      [[ "$*" == *+zimbraServiceInstalled* ]] && touch $E/installed ;;
esac
exit 0
EOF
cat > /opt/zimbra/libexec/configrewrite <<'EOF'
#!/bin/bash
# What zmconfigd does: the lists carry the call when the service is enabled. Without R1 (file r1-absent) it never
# forgets a service it saw: the lines stay after the removal.
E=/tmp/etat
echo "configrewrite $*" >> $E/zmprov.log
if [ -e $E/enabled ]; then touch $E/branche; elif [ ! -e $E/r1-absent ]; then rm -f $E/branche; fi
# The cbpolicyd section writes cbpolicyd.conf only when LDAP has it enabled, and does not start the service (seen on a server).
if [[ " $* " == *" cbpolicyd "* ]] && [ -e $E/enabled ]; then touch $E/conf; fi
exit 0
EOF
cat > /opt/zimbra/bin/zmmtactl <<'EOF'
#!/bin/bash
echo "zmmtactl $*" >> /tmp/etat/zmprov.log
[ ! -e /tmp/etat/reload-refuse ] || exit 1
exit 0
EOF
cat > /usr/local/bin/postconf <<'EOF'
#!/bin/bash
# postconf -h name... : one value per line. The three lists carry the call when "branche" is there; R3 drops the recipient list.
E=/tmp/etat
for n in "$@"; do case "$n" in
  -h) ;;
  smtpd_sender_restrictions)   if [ -e $E/branche ]; then echo "permit_mynetworks, check_policy_service inet:$(cat $E/cible 2>/dev/null || echo localhost):10031, reject"; else echo "permit_mynetworks, reject"; fi ;;
  smtpd_recipient_restrictions) if [ -e $E/branche ] && [ ! -e $E/r3 ]; then echo "check_policy_service inet:localhost:10031, reject"; else echo "reject_unauth_destination"; fi ;;
  smtpd_end_of_data_restrictions) if [ -e $E/branche ] && [ ! -e $E/sans-classe ]; then echo "check_sasl_access static:fluidng_policy_sasl, check_policy_service inet:localhost:10031"; elif [ -e $E/branche ]; then echo "check_policy_service inet:localhost:10031"; else echo ""; fi ;;
  fluidng_policy_sasl) if [ -e $E/branche ] && [ ! -e $E/sans-classe ] && [ ! -e $E/sans-definition ]; then echo "check_policy_service inet:localhost:10031, permit"; fi ;;
  inet_protocols) if [ -e $E/ipv4 ]; then echo ipv4; else echo all; fi ;;
  smtpd_restriction_classes) if [ -e $E/classes ]; then cat $E/classes; elif [ -e $E/branche ] && [ ! -e $E/sans-classe ] && [ ! -e $E/sans-nom ]; then echo fluidng_policy_sasl; else echo ""; fi ;;
  smtpd_delay_reject) if [ -e $E/delay-no ]; then echo no; else echo yes; fi ;;
  mynetworks) echo "127.0.0.0/8 [::1]/128 10.0.0.0/24" ;;
esac; done
exit 0
EOF
cat > /usr/local/lib/service-essai.pl <<'EOF'
use strict; use IO::Socket::IP; use POSIX ();
# A listener per address, each answers "action=dunno" to every request (a request ends with an empty line).
my @addr = @ARGV; my @l;
for my $a (@addr) { my $s = IO::Socket::IP->new(LocalHost => $a, LocalPort => 10031, Listen => 20, ReuseAddr => 1, V6Only => 1) or next; push @l, $s; }
exit 3 unless @l;
$SIG{CHLD} = 'IGNORE';
while (1) {
  my $rin = ''; vec($rin, fileno($_), 1) = 1 for @l;
  select(my $rout = $rin, undef, undef, undef) or next;
  for my $s (@l) { next unless vec($rout, fileno($s), 1); my $c = $s->accept or next;
    next if fork; close $_ for @l;
    while (my $line = <$c>) { if ($line =~ /^\r?\n$/) { print $c "action=dunno\n\n"; $c->flush; } }
    exit 0; }
}
EOF
cat > /opt/zimbra/bin/zmcbpolicydctl <<'EOF'
#!/bin/bash
E=/tmp/etat
echo "zmcbpolicydctl $*" >> $E/zmprov.log
case "$1" in
  start) [ ! -e $E/demarrage-muet ] || exit 0
         # A server that never had the service: no configuration file until the section is written with the flag on.
         if [ -e $E/serveur-neuf ] && [ ! -e $E/conf ]; then echo "Starting policyd...failed."; exit 1; fi
         [ -s $E/service.pid ] && [ -d "/proc/$(cat $E/service.pid)" ] && exit 0
         addrs="127.0.0.1"; [ -e $E/ecoute-v4-seul ] || addrs="127.0.0.1 ::1"
         setsid nohup perl /usr/local/lib/service-essai.pl $addrs >/dev/null 2>&1 </dev/null &
         echo $! > $E/service.pid; sleep 1; exit 0 ;;
  stop)  [ -e $E/service.pid ] && kill "$(cat $E/service.pid)" 2>/dev/null; rm -f $E/service.pid; sleep 1; exit 0 ;;
  status) if [ -s $E/service.pid ] && [ -d "/proc/$(cat $E/service.pid)" ]; then echo "policyd is running."; exit 0; else echo "policyd is not running."; exit 1; fi ;;
esac
EOF
chmod 755 /opt/zimbra/bin/* /opt/zimbra/libexec/configrewrite /usr/local/bin/postconf
# The tables the module touches (columns of the 01-12 fiche)
cat > /usr/local/lib/schema.sql <<'EOF'
CREATE TABLE policies (ID INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Priority INT, Description TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE policy_members (ID INTEGER PRIMARY KEY AUTOINCREMENT, PolicyID INT, Source TEXT, Destination TEXT, Comment TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE policy_groups (ID INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Comment TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE policy_group_members (ID INTEGER PRIMARY KEY AUTOINCREMENT, PolicyGroupID INT, Member TEXT, Comment TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE quotas (ID INTEGER PRIMARY KEY AUTOINCREMENT, PolicyID INT, Name TEXT, Track TEXT, Period INT, Verdict TEXT, Data TEXT, LastQuota SMALLINT NOT NULL DEFAULT 0, Comment TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE quotas_limits (ID INTEGER PRIMARY KEY AUTOINCREMENT, QuotasID INT, Type TEXT, CounterLimit INT, Comment TEXT, Disabled SMALLINT NOT NULL DEFAULT 0);
CREATE TABLE quotas_tracking (ID INTEGER PRIMARY KEY AUTOINCREMENT, QuotasLimitsID INT, TrackKey TEXT, LastUpdate INT, Counter REAL);
EOF
sqlite3 "$DB" < /usr/local/lib/schema.sql
chown -R zimbra:zimbra /opt/zimbra/data
touch $E/installed
reset() { /opt/zimbra/bin/zmcbpolicydctl stop; sqlite3 "$DB" "DELETE FROM quotas_limits; DELETE FROM quotas; DELETE FROM policy_members; DELETE FROM policies; DELETE FROM policy_group_members; DELETE FROM policy_groups;"; rm -f $E/enabled $E/conf $E/serveur-neuf $E/branche $E/r1-absent $E/r3 $E/demarrage-muet $E/ecoute-v4-seul $E/reload-refuse $E/zmprov-refuse $E/delay-no $E/ipv4 $E/cible; }
n() { q "SELECT $1"; }

# --- usage
code "no argument" 2 $CFG
code "unknown verb" 2 $CFG start
code "install: bad --defauts" 2 $CFG install --defauts toujours
code "remove with an argument" 2 $CFG remove x
code "status with an argument" 2 $CFG status x

# --- prerequisites: nothing changes
touch $E/delay-no; code "smtpd_delay_reject=no" 3 $CFG install; rm -f $E/delay-no
echo "local_only" > $E/classes; code "classes of the administrator: refused" 6 $CFG install; rm -f $E/classes
egal "classes of the administrator: no row written" "$(n 'count(*) FROM policies')" 0
egal "classes of the administrator: no flag set" "$([ -e $E/enabled ] && echo yes || echo no)" no
touch $E/sans-classe; code "install: the class of the policy service is not in Postfix's configuration (zmpostconf refused)" 4 $CFG install; rm -f $E/sans-classe
touch $E/sans-definition; code "install: the definition of the class is missing" 4 $CFG install; rm -f $E/sans-definition
touch $E/sans-nom; code "install: the name of the class is missing from smtpd_restriction_classes" 4 $CFG install; rm -f $E/sans-nom
egal "class missing: LDAP flag put back" "$([ -e $E/enabled ] && echo yes || echo no)" no
egal "class missing: no row written" "$(n 'count(*) FROM policies')" 0
: > $E/zmprov.log   # the order test below reads the calls of the first successful install only
egal "no row written when a prerequisite fails" "$(n 'count(*) FROM policies')" 0
egal "no flag set" "$([ -e $E/enabled ] && echo yes || echo no)" no

# --- status of an inactive module
code "status inactive" 3 $CFG status

# --- install on a fresh database, defaults active, with R3 (two lines)
touch $E/r3
sqlite3 $DB "INSERT INTO policy_groups (Name) VALUES ('internal_ips'); INSERT INTO policy_group_members (PolicyGroupID, Member) SELECT ID, '' FROM policy_groups WHERE Name='internal_ips';"
code "install --defauts actives (a group member without a value is there)" 0 $CFG install --defauts actives
egal "no group member without a value after install" "$(n "count(*) FROM policy_group_members WHERE trim(Member)=''")" 0
egal "LDAP flag" "$([ -e $E/enabled ] && echo yes || echo no)" yes
egal "service running" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is running."
egal "Postfix lists with the call (R3: 2)" "$(/usr/local/bin/postconf -h smtpd_sender_restrictions smtpd_recipient_restrictions smtpd_end_of_data_restrictions | grep -c 10031)" 2
egal "3 policies, enabled" "$(n 'count(*) FROM policies WHERE Disabled=0')" 3
egal "5 quotas" "$(n 'count(*) FROM quotas')" 5
egal "5 limits" "$(n 'count(*) FROM quotas_limits')" 5
egal "hourly limit per account = 300" "$(n "CounterLimit FROM quotas_limits l JOIN quotas q ON q.ID=l.QuotasID WHERE q.Name='fluid-ng-compte-smtp-heure'")" 300
egal "daily limit per account = 1000" "$(n "CounterLimit FROM quotas_limits l JOIN quotas q ON q.ID=l.QuotasID WHERE q.Name='fluid-ng-compte-boites-jour'")" 1000
egal "daily limit per domain = 10000" "$(n "CounterLimit FROM quotas_limits l JOIN quotas q ON q.ID=l.QuotasID WHERE q.Name='fluid-ng-domaine-jour'")" 10000
egal "the 3 networks of mynetworks, IPv6 without brackets" "$(n "group_concat(Member,' ') FROM policy_group_members ORDER BY ID")" "127.0.0.0/8 ::1/128 10.0.0.0/24"
egal "text sent to the client" "$(n "Data FROM quotas WHERE Name='fluid-ng-compte-smtp-jour'")" "Account sending limit reached"
egal "the database stays the zimbra's" "$(stat -c %U $DB)" zimbra
code "status active" 0 $CFG status
grep -q "^class    : fluidng_policy_sasl is defined" /tmp/out.log && ok "status: the class is defined" || ko "status does not say the class is defined"
touch $E/sans-classe; code "status: the lists call the service and the class is missing" 1 $CFG status; rm -f $E/sans-classe
grep -q "CLASS" /tmp/out.log && ok "status says CLASS" || ko "status does not say CLASS"
grep -q "^groups   : 0 member" /tmp/out.log && ok "status: no member without a value" || ko "status does not count the members without a value"
sqlite3 $DB "INSERT INTO policy_group_members (PolicyGroupID, Member) SELECT ID, '' FROM policy_groups LIMIT 1;"
code "status: a group member without a value" 1 $CFG status
grep -q "GROUPS" /tmp/out.log && ok "status says GROUPS" || ko "status does not say GROUPS"
sqlite3 $DB "DELETE FROM policy_group_members WHERE trim(Member)='';"
# the stand-in saw the order: service started BEFORE the LDAP flag
egal "order: flag, then the section rewrite (starts the service), then lists rewrite, then reload" "$(grep -n -E 'zmcbpolicydctl start|zimbraServiceEnabled|configrewrite|zmmtactl reload' $E/zmprov.log | grep -v ' gs ' | sed -E 's/^[0-9]+://; s/ -l ms .*/ ms/' | awk '!s[$0]++' | tr '\n' '|')" "-l ms mta.essai +zimbraServiceInstalled cbpolicyd +zimbraServiceEnabled cbpolicyd|configrewrite cbpolicyd|zmcbpolicydctl start|configrewrite cbpolicyd mta|zmmtactl reload|"

# --- replay: nothing added
code "install again" 0 $CFG install --defauts actives
egal "still 3 policies" "$(n 'count(*) FROM policies')" 3
egal "still 5 quotas, 5 limits" "$(n 'count(*) FROM quotas')/$(n 'count(*) FROM quotas_limits')" "5/5"
egal "still 3 networks" "$(n 'count(*) FROM policy_group_members')" 3

# --- remove: Postfix first, then the service; the base stays
code "remove" 0 $CFG remove
egal "no Postfix line" "$(/usr/local/bin/postconf -h smtpd_sender_restrictions smtpd_recipient_restrictions smtpd_end_of_data_restrictions | grep -c 10031)" 0
egal "service stopped" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is not running."
egal "policies kept" "$(n 'count(*) FROM policies')" 3
code "status after remove" 3 $CFG status
code "remove again (idempotent)" 0 $CFG remove

# --- switch on again: takes everything back as it was
code "install again after remove" 0 $CFG install
egal "same rows" "$(n 'count(*) FROM policies')/$(n 'count(*) FROM quotas')" "3/5"

# --- remove without R1: the lines stay, cbpolicyd is NOT stopped, code 1
reset; touch $E/r3; $CFG install >/dev/null 2>&1; touch $E/r1-absent
code "remove without R1" 1 $CFG remove
egal "service still running (the mail passes, the limit holds)" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is running."
rm -f $E/r1-absent

# --- silent service: Postfix calls it, nobody answers
/opt/zimbra/bin/zmcbpolicydctl stop
code "status: silent service" 1 $CFG status
grep -q "SILENT" /tmp/out.log && ok "status says SILENT" || ko "status does not say SILENT"
reset

# --- the service listens at 127.0.0.1 only, the name localhost also goes to ::1
if getent ahosts localhost | grep -q ':'; then
  touch $E/ecoute-v4-seul
  code "install: service silent at ::1" 5 $CFG install --defauts actives
  egal "LDAP flag not set" "$([ -e $E/enabled ] && echo yes || echo no)" no
  egal "Postfix not wired" "$(/usr/local/bin/postconf -h smtpd_sender_restrictions | grep -c 10031)" 0
  egal "service stopped again" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is not running."
  egal "defaults taken back (nothing of ours was there)" "$(n 'count(*) FROM policies')/$(n 'count(*) FROM policy_groups')" "0/0"
else
  echo "SAUTÉ : localhost does not resolve to ::1 in this container (the IPv6 case is not played)"
fi
reset

# --- the service never starts
touch $E/demarrage-muet
code "install: service that does not start" 5 $CFG install
egal "LDAP flag not set" "$([ -e $E/enabled ] && echo yes || echo no)" no
reset

# --- Postfix reload refused
rm -f $E/installed; touch $E/reload-refuse
code "install: reload refused" 4 $CFG install
egal "+zimbraServiceInstalled taken back (it was not there before)" "$([ -e $E/installed ] && echo yes || echo no)" no
touch $E/installed
egal "flag put back" "$([ -e $E/enabled ] && echo yes || echo no)" no
egal "service stopped again" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is not running."
egal "defaults taken back" "$(n 'count(*) FROM policies')" 0
reset

# --- the service answers at the fallback name but not at the real target (n2): rollback, code 5 (the section rewrite already carries the real target)
touch $E/r3; echo 127.0.0.2 > $E/cible
code "install: no answer at the real target" 5 $CFG install
egal "lists written back (Postfix never read them)" "$([ -e $E/branche ] && echo wired || echo clean)" clean
egal "flag taken back" "$([ -e $E/enabled ] && echo yes || echo no)" no
egal "service stopped again" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is not running."
reset

# --- a host without IPv6 where localhost also gives ::1 (n2): inet_protocols = ipv4, the ::1 address is not tried
touch $E/ecoute-v4-seul $E/ipv4 $E/r3
code "install: inet_protocols=ipv4, service on 127.0.0.1 only" 0 $CFG install
reset

# --- LDAP refuses the flag
touch $E/zmprov-refuse
code "install: LDAP refuses" 4 $CFG install
egal "service stopped again" "$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "policyd is not running."
reset

# --- a server where cbpolicyd already ran with its own policy: proposed, not enabled; foreign rows untouched
sqlite3 "$DB" "INSERT INTO policies (Name, Priority) VALUES ('quota-du-parc', 70); INSERT INTO quotas (PolicyID, Name, Track, Period, Verdict, Data) VALUES (last_insert_rowid(), 'parc-300h', 'SASLUsername', 3600, 'DEFER', 'x'); INSERT INTO quotas_limits (QuotasID, Type, CounterLimit) VALUES (last_insert_rowid(), 'MessageCount', 300);"
touch $E/enabled; touch $E/branche; touch $E/r3   # already wired, as zmconfigd had done
/opt/zimbra/bin/zmcbpolicydctl start
code "install, proposed defaults (default)" 0 $CFG install
egal "ours: 3 written, 0 enabled" "$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%'")/$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%' AND Disabled=0")" "3/0"
egal "the parc's policy untouched and enabled" "$(n "Disabled FROM policies WHERE Name='quota-du-parc'")/$(n "CounterLimit FROM quotas_limits WHERE QuotasID=(SELECT ID FROM quotas WHERE Name='parc-300h')")" "0/300"
code "the console's gesture: install --defauts actives" 0 $CFG install --defauts actives
egal "ours enabled now" "$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%' AND Disabled=0")" 3
egal "still no duplicate" "$(n 'count(*) FROM policies')" 4
reset

# --- a new server: no database yet (c1)
rm -f $DB
touch $E/delay-no
code "no database and a prerequisite fails (delay): no database created" 3 $CFG install
egal "no database made" "$([ -e $DB ] && echo yes || echo no)" no
rm -f $E/delay-no
code "no database, no initialiser: refused (3)" 3 $CFG install
cat > /opt/zimbra/libexec/zmcbpolicydinit <<'EOF'
#!/bin/bash
echo "zmcbpolicydinit" >> /tmp/etat/zmprov.log
sqlite3 /opt/zimbra/data/cbpolicyd/db/cbpolicyd.sqlitedb < /usr/local/lib/schema.sql
EOF
chmod 755 /opt/zimbra/libexec/zmcbpolicydinit
touch $E/r3
code "no database, Zimbra's initialiser: created then installed" 0 $CFG install --defauts actives
egal "the tables are there and the defaults written" "$(n 'count(*) FROM policies')" 3
reset

# --- a policy of ours that was not there before goes at the rollback (a later version adds one)
touch $E/r3; $CFG install >/dev/null 2>&1; $CFG remove >/dev/null 2>&1
sqlite3 "$DB" "DELETE FROM policies WHERE Name='fluid-ng-comptes-boites'; DELETE FROM quotas_limits WHERE QuotasID IN (SELECT ID FROM quotas WHERE Name LIKE 'fluid-ng-compte-boites%'); DELETE FROM quotas WHERE Name LIKE 'fluid-ng-compte-boites%';"
/opt/zimbra/bin/zmcbpolicydctl start; touch $E/reload-refuse
code "refused reload with 2 of our 3 policies there" 4 $CFG install --defauts actives
egal "the policy that was not there is not left" "$(n "count(*) FROM policies WHERE Name='fluid-ng-comptes-boites'")" 0
egal "the two others stay" "$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%'")" 2
reset

# --- rollback puts the Disabled flags back (n1): proposed, then a refused reload with "actives"
touch $E/r3; $CFG install >/dev/null 2>&1; /opt/zimbra/bin/zmcbpolicydctl start
$CFG remove >/dev/null 2>&1; /opt/zimbra/bin/zmcbpolicydctl start
touch $E/reload-refuse
code "install actives, reload refused" 4 $CFG install --defauts actives
egal "ours still disabled as before" "$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%' AND Disabled=0")" 0
egal "and still written" "$(n "count(*) FROM policies WHERE Name LIKE 'fluid-ng-%'")" 3
reset

# --- a server that never had the service (seen on a server): no configuration file until the flag is set, the control script alone fails
touch $E/serveur-neuf
code "fresh server: the control script alone does not start the service" 1 /opt/zimbra/bin/zmcbpolicydctl start
code "fresh server: install --defauts actives" 0 $CFG install --defauts actives
egal "fresh server: configuration written and service answering" "$([ -e $E/conf ] && echo conf)/$(/opt/zimbra/bin/zmcbpolicydctl status | head -n1)" "conf/policyd is running."
reset
: > $E/zmprov.log
touch $E/serveur-neuf $E/demarrage-muet
code "fresh server, service that never answers" 5 $CFG install --defauts actives
egal "fresh server, no answer: LDAP flag put back" "$([ -e $E/enabled ] && echo yes || echo no)" no
egal "fresh server, no answer: no row written" "$(n 'count(*) FROM policies')" 0
egal "fresh server, no answer: the end of the calls is the rewrite of the lists and the reload" "$(grep -E 'configrewrite|zmmtactl reload' $E/zmprov.log | tail -n2 | tr '\n' '|')" "configrewrite cbpolicyd mta|zmmtactl reload|"
reset

# --- replay (n6): the flag is set, Postfix wired and the service running: the section is not rewritten a second time, the lists are
touch $E/enabled $E/branche $E/r3 $E/conf; /opt/zimbra/bin/zmcbpolicydctl start; : > $E/zmprov.log
code "replay: install on a server already wired" 0 $CFG install
egal "replay: no rewrite of the cbpolicyd section alone, one rewrite of the lists" "$(grep -c '^configrewrite cbpolicyd$' $E/zmprov.log)/$(grep -c '^configrewrite cbpolicyd mta$' $E/zmprov.log)" "0/1"
reset

[ "$fail" -eq 0 ] && echo "TOUT VERT" || echo "ÉCHECS ci-dessus"
exit $fail
