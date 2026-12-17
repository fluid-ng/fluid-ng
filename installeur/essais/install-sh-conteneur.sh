#!/bin/bash
# Inside a throwaway noble or jammy container, as root (started by installeur/essais/mise-a-jour.sh): install.sh
# watched by fluid-ng-installer (run_install_sh), and what is checked after it (install_sh_after). A fake install.sh writes a failure line in zmsetup's
# journal, then waits for ever on a child run by su, in a session of its own. Also: the bound, the other failure lines, a failure line
# with code 0, a journal of an earlier run, a signal, the passwords masked in the journal's last lines, mailbox in
# zmcontrol status, and zimbra's account on MariaDB with its password kept off the command line. The installer's own
# functions, loaded from it (everything above its command dispatch), with its bounds shortened. Also the APT_CONFIG
# install.sh runs under, without the Recommends, as the container's own apt-config reads it.
set -uo pipefail
I=/w/installeur/fluid-ng-installer
OUT=/w/out
echec=0
exec > >(tee "$OUT/essai.log") 2>&1

vrai() { # vrai <label> -- command…: in this shell, the installer's functions with it
  local label=$1; shift 2
  if "$@" > /dev/null 2>&1; then echo "ok    $label"; else echo "ÉCHEC $label"; echec=1; fi
}
SERIE=$(. /etc/os-release && echo "$VERSION_CODENAME")
PY=0; command -v python3 > /dev/null && PY=1
echo "série $SERIE, python3 $([ $PY = 1 ] && echo présent || echo absent)"

# --- A fake Zimbra: localconfig, zmlocalconfig, zmcontrol, the MariaDB client -----------------------------------
useradd -r -m -d /opt/zimbra -s /bin/bash zimbra
mkdir -p /opt/zimbra/bin /opt/zimbra/conf /opt/zimbra/common/bin /opt/zimbra/data/tmp /essai/archive
# A password with what the options file reader needs escaped (« " » and « \ »), and the LDAP root's.
SQLPW='sq"l\SECRET42'
LDAPPW=ldapROOT4242
cat > /opt/zimbra/conf/localconfig.xml <<EOF
<localconfig>
  <key name="mysql_socket"><value>/opt/zimbra/data/tmp/mysql/mysql.sock</value></key>
  <key name="zimbra_mysql_user"><value>zimbra</value></key>
  <key name="zimbra_mysql_password"><value>sq&quot;l\\SECRET42</value></key>
  <key name="ldap_root_password"><value>$LDAPPW</value></key>
  <key name="zimbra_server_hostname"><value>essai.lan</value></key>
</localconfig>
EOF
grep -qF 'sq&quot;l\SECRET42' /opt/zimbra/conf/localconfig.xml || { echo "localconfig mal écrit"; exit 1; }
# zmlocalconfig [-x] [-s] -m nokey <key>: the value, from localconfig.xml; the password only with -s.
cat > /usr/local/bin/zmlocalconfig <<'EOF'
#!/bin/bash
k=${!#}; s=0; for a; do [ "$a" = -s ] && s=1; done
case $k in *password*) [ $s = 1 ] || { echo '******'; exit 0; } ;; esac
python3 -I -c 'import sys, xml.etree.ElementTree as ET
for e in ET.parse("/opt/zimbra/conf/localconfig.xml").getroot().iter("key"):
    if e.get("name") == sys.argv[1]: print(e.findtext("value"))' "$k" 2>/dev/null \
  || sed -n "s|.*<key name=\"$k\"><value>\(.*\)</value></key>.*|\1|p" /opt/zimbra/conf/localconfig.xml | sed 's/&quot;/"/g'
EOF
# zmcontrol status: mailbox as /essai/mailbox says. Its other calls are noted.
cat > /usr/local/bin/zmcontrol <<'EOF'
#!/bin/bash
[ "${1:-}" = status ] || { echo "zmcontrol $*" >> /essai/zmcontrol.log; exit 0; }
printf 'Host essai.lan\n\tldap                    Running\n\tmailbox                 %s\n' "$(cat /essai/mailbox)"
EOF
# The MariaDB client: its arguments and its options file noted; /essai/sql says how the server answers.
cat > /opt/zimbra/common/bin/mysql <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > /essai/mysql-argv
case ${1:-} in --defaults-file=*) cat "${1#--defaults-file=}" > /essai/mysql-cnf ;; *) : > /essai/mysql-cnf ;; esac
case $(cat /essai/sql) in
  ok) echo 120 ;;
  vide) ;;
  *) echo "ERROR 2002 (HY000): Can't connect to local server through socket '/opt/zimbra/data/tmp/mysql/mysql.sock' (111)" >&2; exit 1 ;;
esac
EOF
chmod 755 /usr/local/bin/zmlocalconfig /usr/local/bin/zmcontrol /opt/zimbra/common/bin/mysql
chown -R zimbra:zimbra /opt/zimbra

# The fake install.sh: what zmsetup does, as /essai/mode says. Its journal is /tmp/zmsetup.<date>.log, as zmsetup's.
cat > /essai/archive/install.sh <<'EOF'
#!/bin/bash
J=/tmp/zmsetup.$(date +%Y%m%d-%H%M%S).log
d() { echo "$(date '+%a %b %e %H:%M:%S %Y') $*" >> "$J"; }
U=/opt/zimbra/data/tmp/mysql_upgrade.out
# A child run under su, in a session of its own: it never ends. « sleep 3601 » is its mark (under
# Rosetta, binfmt_misc replaces argv[0], and exec -a would not show).
hang() { su zimbra -s /bin/bash -c 'sleep 3601' & wait; }
# What apt, called from here, makes of the Recommends.
{ echo "APT_CONFIG=${APT_CONFIG:-aucun}"; apt-config shell v APT::Install-Recommends/b; } > /essai/apt-config
echo "install.sh $1"
case $(cat /essai/mode) in
  abandon)
    d "Initializing store sql database..."
    d "*** Running as zimbra user: /opt/zimbra/libexec/zmmyinit"
    echo "* Failed to connect to mysql...retrying" >> "$J"
    echo "* Failed to connect to mysql...giving up!" >> "$J"
    echo "Error: mysql with $(sed -n 's/^LDAPROOTPASS="\(.*\)"$/\1/p' "$1") and ldapROOT4242 refused" >> "$J"
    d "done."
    d "*** Running as zimbra user: /opt/zimbra/bin/zmprov createAccount -a galsync@essai.lan -n InternalGAL"
    hang ;;
  pendu) d "*** Running as zimbra user: /opt/zimbra/bin/zmprov createAccount"; hang ;;
  ldapinit) d "Initializing ldap..."; d "failed. (256)"; printf '\n\nConfiguration failed\n\n' >> "$J"; exit 1 ;;
  failconfig) d "Setting up syslog.conf..."; printf 'Configuration failed\n' >> "$J"; exit 0 ;;
  ok) d "Configuration complete"; exit 0 ;;
  code3) d "Setting up syslog.conf..."; exit 3 ;;
  sortie) echo "Initializing ldap...failed with exit code: 1."; exit 1 ;;
  # mariadb-upgrade, as zmupgrade runs it (zm-build 0006): « Running mysql_upgrade... », its output in
  # mysql_upgrade.out, then « done. » or « failed … » on a line of its own.
  mdb-long)
    d "Running mysql_upgrade..."
    for i in 1 2 3 4 5 6 7 8 9; do echo "mboxgroup$i.mail_item                              OK" >> "$U"; sleep 1; done
    d "done."; d "Configuration complete"; exit 0 ;;
  mdb-pendu) d "Running mysql_upgrade..."; echo "Phase 7/8: Running 'FLUSH PRIVILEGES'" >> "$U"; hang ;;
  mdb-ligne) d "Running mysql_upgrade..."; sleep 2; echo "Initializing ldap...failed with exit code: 1."; hang ;;
  mdb-echec) d "Running mysql_upgrade..."; sleep 1; d "failed (exit status 1), see $U"; d "UPGRADE FAILED - exiting"; hang ;;
  mdb-apres) d "Running mysql_upgrade..."; sleep 8; d "done."; hang ;;
esac
EOF
chmod 755 /essai/archive/install.sh

# --- The installer's functions, its bounds shortened ------------------------------------------------------------
source <(sed '/^cmd=\${1:-}; conf=\${2:-}$/,$d' "$I")
umask 022
mkdir -p "$STATE"
INSTALL_SH_POLL=1; INSTALL_SH_MAX=6; INSTALL_SH_AFTER_WAIT=3
ANS=/essai/reponses
printf 'HOSTNAME="essai.lan"\nLDAPROOTPASS="%s"\nZIMBRASQLPASS="%s"\n' "aaaabbbbccccdddd0001" "aaaabbbbccccdddd0002" > "$ANS"
lance() { # lance <mode>: run_install_sh in this shell; RC, F (failure), J (journal), DUREE
  local t0=$SECONDS
  echo "$1" > /essai/mode
  run_install_sh /essai/archive "$ANS" /essai/install.log; RC=$?
  F=$INSTALL_SH_FAILURE; J=$INSTALL_SH_JOURNAL; DUREE=$((SECONDS - t0))
  printf '== %s : code %s en %s s ; %s ; %s\n' "$1" "$RC" "$DUREE" "$F" "$J" >> "$OUT/sorties.log"
}
menage() { pkill -KILL -f '[s]leep 3601|/essai/archive/[i]nstall.sh' 2> /dev/null; sleep 0.2; rm -f /tmp/zmsetup.*.log; }
# The mark is seen: the checks that nothing is left are not empty.
( su zimbra -s /bin/bash -c 'sleep 3601' & ); sleep 1
vrai "témoin : un sleep 3601 lancé par su se voit" -- bash -c "pgrep -f '[s]leep 3601'"
menage; sleep 1
vrai "témoin : et il n'est plus là après le ménage" -- bash -c "! pgrep -f '[s]leep 3601'"

# 1. A failure line, then a hang.
menage; lance abandon
vrai "abandon de zmmyinit puis blocage : arrêt nommé, en quelques secondes, avant la borne" -- \
  bash -c "[ -n \"\$1\" ] && [ $DUREE -lt 6 ]" _ "$(grep -F "zmmyinit cannot reach MariaDB and gives up: * Failed to connect to mysql...giving up!; install.sh stopped, with what it was still running (" <<<"$F")"
vrai "… install.sh et son zmprov sous su (une autre session) arrêtés, plus rien" -- bash -c "! pgrep -f '[s]leep 3601|/essai/archive/[i]nstall.sh'"
vrai "… au moins install.sh, su et zmprov comptés" -- bash -c "n=\$(sed -n 's/.*(\([0-9]*\) processes).*/\1/p' <<<\"\$1\"); [ \"\$n\" -ge 3 ]" _ "$F"
vrai "… le journal nommé est celui de zmsetup de ce passage, pas la sortie" -- bash -c "[[ '$J' == /tmp/zmsetup.*.log ]]"
install_sh_tail "$ANS"
printf '%s\n' "$INSTALL_SH_TAIL" >> "$OUT/sorties.log"
if [ $PY = 1 ]; then
  vrai "… ses dernières lignes : la ligne d'abandon, et la commande où il est resté" -- bash -c \
    "grep -qF 'giving up!' <<<\"\$1\" && grep -qF 'zmprov createAccount' <<<\"\$1\"" _ "$INSTALL_SH_TAIL"
  vrai "… le mot de passe des réponses et celui de localconfig masqués" -- bash -c \
    "! grep -qE 'aaaabbbbccccdddd0001|$LDAPPW' <<<\"\$1\" && grep -qF 'Error: mysql with *** and *** refused' <<<\"\$1\"" _ "$INSTALL_SH_TAIL"
else
  vrai "… sans python3 : aucune ligne montrée, et la ligne le dit" -- bash -c "[ \"\$1\" = '    (lines not shown: python3 missing, to mask the passwords)' ]" _ "$INSTALL_SH_TAIL"
fi
out=$( (install_sh_failed /essai/install.log) 2>&1 ); rc=$?
printf '%s\n' "$out" >> "$OUT/sorties.log"
vrai "… install_sh_failed : code 1, la cause nommée et les deux journaux" -- bash -c \
  "[ $rc = 1 ] && grep -q \"^ERROR: install.sh: zmmyinit cannot reach MariaDB and gives up: .*; see $J and /essai/install.log\$\" <<<\"\$1\"" _ "$out"
vrai "… rien de secret dans le journal de l'installeur" -- bash -c "! grep -qE 'aaaabbbbccccdddd0001|$LDAPPW|SECRET42' '$LOG'"

# 2. A hang without any failure line: the bound.
menage; lance pendu
vrai "blocage sans ligne d'échec : la borne, nommée, puis arrêt" -- bash -c \
  "grep -q \"^not finished after 6 s (the limit); install.sh stopped, with what it was still running\" <<<\"\$1\" && [ $DUREE -ge 6 ] && [ $DUREE -lt 30 ]" _ "$F"
vrai "… plus rien" -- bash -c "! pgrep -f '[s]leep 3601|/essai/archive/[i]nstall.sh'"

# 3. The other lines.
menage; lance ldapinit
vrai "zmldapinit en échec (« failed. (256) » de zmsetup), avant failConfig : nommé, code 1 d'install.sh gardé" -- \
  bash -c "[ $RC = 1 ] && grep -q '^zmldapinit failed: .* 20[0-9][0-9] failed. (256)\$' <<<\"\$1\"" _ "$F"
menage; lance failconfig
vrai "failConfig et install.sh fini en 0 : l'échec compte quand même" -- \
  bash -c "[ $RC = 0 ] && [ \"\$1\" = 'zmsetup failed (failConfig): Configuration failed' ]" _ "$F"
menage; lance sortie
vrai "LDAP qui ne démarre pas, dans la sortie d'install.sh : nommé, la sortie pour journal" -- \
  bash -c "grep -q '^LDAP does not start: Initializing ldap...failed with exit code: 1.' <<<\"\$1\" && [ '$J' = /essai/install.log ]" _ "$F"
menage; lance code3
vrai "install.sh en 3, sans ligne d'échec : son code, pas d'échec nommé" -- bash -c "[ $RC = 3 ] && [ -z \"\$1\" ]" _ "$F"
menage; echo "* Failed to connect to mysql...giving up!" > /tmp/zmsetup.20200101-000000.log; touch -d '2020-01-01' /tmp/zmsetup.20200101-000000.log
lance ok
vrai "passage normal : code 0, rien de nommé, le journal d'un passage d'avant ignoré" -- \
  bash -c "[ $RC = 0 ] && [ -z \"\$1\" ] && [ '$J' != /tmp/zmsetup.20200101-000000.log ] && [ $DUREE -lt 4 ]" _ "$F"
vrai "install.sh sous APT_CONFIG : son apt-get pose sans les Recommends" -- \
  bash -c "[ \"\$(cat /essai/apt-config)\" = \"\$1\" ]" _ "APT_CONFIG=$STATE/apt-sans-recommends.conf
v='false'"
vrai "… et l'installeur ne le garde pas pour lui" -- test -z "${APT_CONFIG+x}"
# A file of apt.conf.d that says "1" is read after APT_CONFIG, and wins: install.sh runs as before, said by an ALERT.
echo 'APT::Install-Recommends "1";' > /etc/apt/apt.conf.d/99-essai-recommends
menage; lance ok
vrai "apt.conf.d qui dit 1 : install.sh comme avant, sans APT_CONFIG" -- \
  bash -c "[ \"\$(cat /essai/apt-config)\" = \"APT_CONFIG=aucun
v='true'\" ]"
vrai "… et l'ALERT le dit" -- grep -qF " ALERT Recommends: apt-config says v='true' under APT_CONFIG=$STATE/apt-sans-recommends.conf (a file in apt.conf.d takes precedence)" "$LOG"
rm -f /etc/apt/apt.conf.d/99-essai-recommends

# 4. A signal to the installer while install.sh hangs: install.sh stopped with it.
menage; echo pendu > /essai/mode
( INSTALL_SH_MAX=60; run_install_sh /essai/archive "$ANS" /essai/install.log; echo "$?|$INSTALL_SH_FAILURE" > /essai/signal ) &
s=$!; sleep 3; kill -TERM "$s"; wait "$s"
vrai "TERM reçu pendant install.sh : install.sh et son zmprov arrêtés, et l'échec le dit" -- bash -c \
  "grep -q '|interrupted (signal received by fluid-ng-installer); install.sh stopped' /essai/signal && ! pgrep -f '[s]leep 3601|/essai/archive/[i]nstall.sh'"

# 5. journal_tail: a password of the answers masked whatever its length, localconfig's from 6 characters on; and
# without anything to mask with.
if [ $PY = 1 ]; then
  printf 'LDAPPOSTPASS="Kq7z"\nLDAPAMAVISPASS=""\n' > /essai/reponses-courtes
  printf 'postfix : Kq7z refusé\nzimbra_ldap_userdn court : abcd\n' > /essai/journal-court
  sed -i 's|</localconfig>|  <key name="ldap_bes_searcher_password"><value>abcd</value></key>\n</localconfig>|' /opt/zimbra/conf/localconfig.xml
  q=$(journal_tail /essai/reponses-courtes /essai/journal-court)
  printf '== court\n%s\n' "$q" >> "$OUT/sorties.log"
  vrai "un mot de passe des réponses de 4 caractères : masqué ; un vide ne masque rien" -- \
    bash -c "grep -qx '    postfix : \*\*\* refusé' <<<\"\$1\"" _ "$q"
  vrai "… une valeur de localconfig de 4 caractères : laissée (6 au moins)" -- \
    bash -c "grep -qx '    zimbra_ldap_userdn court : abcd' <<<\"\$1\"" _ "$q"
  mv /opt/zimbra/conf/localconfig.xml /essai/lc.xml
  q=$(journal_tail '' /essai/install.log)
  vrai "rien à masquer (ni localconfig, ni réponses) : aucune ligne montrée" -- test "$q" = '    (lines not shown: no known password to mask them)'
  mv /essai/lc.xml /opt/zimbra/conf/localconfig.xml
fi

# 6. After install.sh: mailbox, then zimbra's account on MariaDB.
after() { out=$( (install_sh_after installation) 2>&1 ); rc=$?; printf '== après : %s\n%s\n' "$rc" "$out" >> "$OUT/sorties.log"; }
cat > /essai/cnf-attendu <<'EOF'
[client]
password="sq\"l\\SECRET42"
EOF
echo Running > /essai/mailbox; echo ok > /essai/sql; after
vrai "après : mailbox Running, db.version lue : code 0, la ligne le dit" -- bash -c \
  "[ $rc = 0 ] && grep -qx 'installation: after install.sh, mailbox Running, MariaDB answers the zimbra account (db.version 120)' <<<\"\$1\"" _ "$out"
vrai "… le mot de passe dans le fichier d'options, par un tube, échappé ; jamais dans les arguments" -- bash -c \
  "head -n 1 /essai/mysql-argv | grep -q '^--defaults-file=/dev/fd/[0-9]*\$' && ! grep -qF 'SECRET42' /essai/mysql-argv && cmp -s /essai/mysql-cnf /essai/cnf-attendu"
vrai "… le compte et le socket de localconfig, la base zimbra" -- bash -c \
  "grep -qx -- '-u' /essai/mysql-argv && grep -qx zimbra /essai/mysql-argv && grep -qx /opt/zimbra/data/tmp/mysql/mysql.sock /essai/mysql-argv"
echo Stopped > /essai/mailbox; after
vrai "après : mailbox Stopped : arrêt nommé, la ligne de zmcontrol citée" -- bash -c \
  "[ $rc = 1 ] && grep -qx 'ERROR: installation: after install.sh, mailbox is not Running in zmcontrol status after 3 s (mailbox Stopped)' <<<\"\$1\"" _ "$out"
echo Running > /essai/mailbox; echo panne > /essai/sql; after
vrai "après : MariaDB injoignable : arrêt nommé, l'erreur du client citée" -- bash -c \
  "[ $rc = 1 ] && grep -q \"^ERROR: installation: after install.sh, MariaDB does not answer the zimbra account: the client returns 1: ERROR 2002 (HY000): Can't connect\" <<<\"\$1\"" _ "$out"
echo vide > /essai/sql; after
vrai "après : connexion faite mais pas de db.version : arrêt, le schéma de zmmyinit manque" -- bash -c \
  "[ $rc = 1 ] && grep -q 'connected, but no db.version in zimbra.config: zmmyinit.s schema is missing\$' <<<\"\$1\"" _ "$out"
vrai "… rien de secret dans le journal de l'installeur" -- bash -c "! grep -qE 'SECRET42|$LDAPPW' '$LOG'"

# 7. A name or an address compared whole (grep -x) to a variable is compared as it is (-F): a dot or a plus in it is
# not a pattern. A pattern meant as one says so (-E, as NETWORK_PACKAGES). Read from the installer itself.
x=$(grep -nE 'grep -[a-zA-Z]*x[a-zA-Z]* +"\$' "$I" | grep -vE 'grep -[a-zA-Z]*[FE]' || true)
printf '== grep -x\n%s\n' "$x" >> "$OUT/sorties.log"
vrai "l'installeur ne compare aucune variable par grep -x sans -F" -- test -z "$x"

# 8. mariadb-upgrade under install.sh: install.sh's bound set aside while it runs, its own bound, nothing killed while
# it runs (a failure line, its bound, a signal), a line of life meanwhile. Seconds stand for minutes.
MARIADB_UPGRADE_LIFE=2
vivants() { pgrep -f '[s]leep 3601' > /dev/null && pgrep -f '/essai/archive/[i]nstall.sh' > /dev/null; }
menage; MARIADB_UPGRADE_MAX=30; : > /opt/zimbra/data/tmp/mysql_upgrade.out
lance mdb-long > /essai/dit 2>&1
cat /essai/dit >> "$OUT/sorties.log"
vrai "mariadb-upgrade plus long que la borne d'install.sh (6 s) : pas arrêté, install.sh fini en 0, rien de nommé" -- \
  bash -c "[ $RC = 0 ] && [ -z \"\$1\" ] && [ $DUREE -ge 9 ]" _ "$F"
vrai "… son début et sa fin dits, la borne de 6 s suspendue, la sienne nommée" -- bash -c \
  "grep -qxF \"install.sh: mariadb-upgrade starts; the limit of 6 s waits for it to end, its own is 30 s (MARIADB_UPGRADE_MAX_MIN); nothing is stopped while it runs\" /essai/dit && grep -qE '^install.sh: mariadb-upgrade finished after [0-9]+ s$' /essai/dit"
vrai "… une ligne de vie : la durée, la taille de son journal, sa dernière ligne" -- grep -qE \
  '^install.sh: mariadb-upgrade for [0-9]+ s \(its limit: 30 s\); /opt/zimbra/data/tmp/mysql_upgrade.out: [0-9]+ bytes, .mboxgroup[0-9].mail_item OK.$' /essai/dit
menage; MARIADB_UPGRADE_MAX=10
lance mdb-pendu >> "$OUT/sorties.log" 2>&1
vrai "mariadb-upgrade qui ne finit pas : à sa borne (10 s), et non à celle d'install.sh (6 s), l'installeur cesse d'attendre" -- bash -c \
  "[ $RC = 1 ] && [ $INSTALL_SH_LEFT = 1 ] && [ $DUREE -ge 10 ] && grep -qE \"^mariadb-upgrade not finished after 10 s \\(its limit, MARIADB_UPGRADE_MAX_MIN\\); nothing was stopped: mariadb-upgrade is still running, under install.sh \\(process [0-9]+\\), its log is /opt/zimbra/data/tmp/mysql_upgrade.out; the snapshot taken after prepare-upgrade remains the way back\\$\" <<<\"\$1\"" _ "$F"
vrai "… rien de tué : install.sh et ce qu'il lance tournent encore" -- vivants
menage; MARIADB_UPGRADE_MAX=30
lance mdb-ligne >> "$OUT/sorties.log" 2>&1
vrai "une ligne d'échec pendant mariadb-upgrade : nommée en quelques secondes, rien de tué" -- bash -c \
  "[ $INSTALL_SH_LEFT = 1 ] && [ $DUREE -lt 6 ] && grep -q \"^LDAP does not start: Initializing ldap...failed with exit code: 1.; nothing was stopped: mariadb-upgrade is still running\" <<<\"\$1\"" _ "$F"
vrai "… install.sh et ce qu'il lance tournent encore" -- vivants
menage; echo mdb-pendu > /essai/mode
( MARIADB_UPGRADE_MAX=60; run_install_sh /essai/archive "$ANS" /essai/install.log; echo "$?|$INSTALL_SH_LEFT|$INSTALL_SH_FAILURE" > /essai/signal ) >> "$OUT/sorties.log" 2>&1 &
s=$!; sleep 4; kill -TERM "$s"; wait "$s"
vrai "TERM reçu pendant mariadb-upgrade : rien de tué, et l'échec le dit" -- bash -c \
  "grep -q \"^1|1|interrupted (signal received by fluid-ng-installer); nothing was stopped: mariadb-upgrade is still running\" /essai/signal" 
vrai "… install.sh et ce qu'il lance tournent encore" -- vivants
menage
lance mdb-echec >> "$OUT/sorties.log" 2>&1
vrai "mariadb-upgrade en échec, puis « UPGRADE FAILED » : sa fin vue, install.sh arrêté comme d'habitude" -- bash -c \
  "[ $INSTALL_SH_LEFT = 0 ] && grep -q \"^zmupgrade failed: .* UPGRADE FAILED - exiting; install.sh stopped, with what it was still running\" <<<\"\$1\" && ! pgrep -f '[s]leep 3601|/essai/archive/[i]nstall.sh'" _ "$F"
menage
lance mdb-apres >> "$OUT/sorties.log" 2>&1
vrai "après mariadb-upgrade (8 s), install.sh bloqué : la borne de 6 s reprend, sans son temps" -- bash -c \
  "[ $INSTALL_SH_LEFT = 0 ] && [ $DUREE -ge 12 ] && grep -qE \"^not finished after 6 s \\(the limit, without the [0-9]+ s of mariadb-upgrade\\); install.sh stopped\" <<<\"\$1\" && ! pgrep -f '[s]leep 3601|/essai/archive/[i]nstall.sh'" _ "$F"
# upgrade's failure after install.sh left running: Zimbra is not stopped; otherwise it is. The state in a directory of
# its own: state_set makes its directory 0700.
menage; : > /essai/zmcontrol.log; chmod 666 /essai/zmcontrol.log
( UPG_STATE=/essai/maj/etat; UPG_PHASE=install; INSTALL_SH_LEFT=1; conf=/essai/reponses; upgrade_failed ) > /essai/uf 2>&1
cat /essai/uf >> "$OUT/sorties.log"
vrai "échec d'upgrade pendant mariadb-upgrade : état waiting-install, pas de zmcontrol stop, ce qui continue et la reprise dits" -- bash -c \
  "[ ! -s /essai/zmcontrol.log ] && grep -q \"^nothing is stopped: install.sh is still running (mariadb-upgrade, then the rest of the upgrade by zmsetup), unattended, behind the closure\\$\" /essai/uf && grep -q \"^access still closed. Rerun .* upgrade /essai/reponses: it waits for install.sh to end, then judges its run (failure lines, mailbox, MariaDB) and finishes the upgrade, without reopening.\" /essai/uf && grep -qx STATE=waiting-install /essai/maj/etat"
( UPG_STATE=/essai/maj/etat; UPG_PHASE=install; INSTALL_SH_LEFT=0; upgrade_failed ) > /essai/uf 2>&1
vrai "… et sans mariadb-upgrade en cours : zmcontrol stop, et failed-install, comme avant" -- bash -c \
  "grep -qx 'zmcontrol stop' /essai/zmcontrol.log && grep -qx STATE=failed-install /essai/maj/etat"
# After install.sh, with a jump noted: the server at 11.4 and mariadb_upgrade_info at its version, or a named stop.
mkdir -p /opt/zimbra/db/data; chown zimbra:zimbra /opt/zimbra/db /opt/zimbra/db/data
printf '#!/bin/bash\necho "mysql_upgrade  Ver 2.1 Distrib 11.4.13-MariaDB, for debian-linux-gnu (x86_64)"\n' > /opt/zimbra/common/bin/mysql_upgrade
chmod 755 /opt/zimbra/common/bin/mysql_upgrade
apres() { # apres: mariadb_after in a subshell, its output in /essai/ma, its code in RC
  ( UPG_STATE=/essai/maj/etat; CHECKS=(); state_set MDB="10.1.25 → 11.4.13-1zimbra8.8b1+zcsng1"; mariadb_after; printf '%s\n' "${CHECKS[@]}" ) > /essai/ma 2>&1; RC=$?
  cat /essai/ma >> "$OUT/sorties.log"
}
echo -n 11.4.13-MariaDB > /opt/zimbra/db/data/mariadb_upgrade_info; apres
vrai "après install.sh, MariaDB 11.4 et mariadb_upgrade_info à sa version : la ligne du résumé" -- bash -c \
  "[ $RC = 0 ] && grep -qxF 'MariaDB: 10.1.25 → 11.4.13-1zimbra8.8b1+zcsng1, tables at 11.4.13 (mariadb_upgrade_info), like the server' /essai/ma"
rm -f /opt/zimbra/db/data/mariadb_upgrade_info; apres
vrai "… mariadb_upgrade_info absent : arrêt nommé, son journal cité" -- bash -c \
  "[ $RC = 1 ] && grep -qF \"MariaDB after install.sh: mariadb_upgrade_info missing; mariadb-upgrade did not finish (see /opt/zimbra/data/tmp/mysql_upgrade.out)\" /essai/ma"
echo -n 10.1.25-MariaDB > /opt/zimbra/db/data/mysql_upgrade_info; apres
vrai "… les tables encore en 10.1 sous un serveur 11.4 : arrêt nommé" -- bash -c \
  "[ $RC = 1 ] && grep -qF \"MariaDB: server at 11.4.13-MariaDB, but /opt/zimbra/db/data/mysql_upgrade_info says '10.1.25-MariaDB'\" /essai/ma"
rm -f /opt/zimbra/db/data/mysql_upgrade_info /opt/zimbra/common/bin/mysql_upgrade

# 9. The mail queue at the end of configure and reopen: one postqueue -f, as zimbra, once something listens on 7025;
# never a failure. ss stands as a function of this shell (/essai/ecoute: 7025 listens), postqueue as a script that
# notes who runs it and with what (/essai/pq-casse: it fails).
ss() { [ -e /essai/ecoute ] && echo "LISTEN 0      50           *:7025      *:*"; return 0; }
MAIL_QUEUE_WAIT=2
file() { : > /essai/postqueue.log; out=$( (mail_queue_flush; echo "code $?") 2>&1 ); printf '== file\n%s\n' "$out" >> "$OUT/sorties.log"; }
rm -f /opt/zimbra/common/sbin/postqueue /essai/ecoute; mkdir -p /opt/zimbra/common/sbin
file
vrai "file : pas de postqueue (pas de MTA ici) : rien de fait ni de dit, code 0" -- test "$out" = "code 0"
cat > /opt/zimbra/common/sbin/postqueue <<'PQ'
#!/bin/bash
echo "$(id -un) $*" >> /essai/postqueue.log
[ ! -e /essai/pq-casse ]
PQ
chmod 755 /opt/zimbra/common/sbin/postqueue; : > /essai/postqueue.log; chmod 666 /essai/postqueue.log
touch /essai/ecoute; file
vrai "file : 7025 écoute : postqueue -f, en zimbra, sans autre argument, et la ligne le dit" -- bash -c \
  "[ \"\$1\" = \"mail queue: flushed (postqueue -f)
code 0\" ] && [ \"\$(cat /essai/postqueue.log)\" = 'zimbra -f' ]" _ "$out"
rm -f /essai/ecoute; t0=$SECONDS; file
vrai "file : rien sur 7025 à la borne (2 s) : une ALERT, pas d'échec, postqueue pas lancé" -- bash -c \
  "[ \"\$1\" = \"ALERT mail queue: nothing is listening on 7025 (mailboxd's LMTP) after 2 s; queue not flushed, it will restart by itself
code 0\" ] && [ ! -s /essai/postqueue.log ] && [ $((SECONDS - t0)) -ge 1 ]" _ "$out"
touch /essai/ecoute /essai/pq-casse; file
vrai "file : postqueue -f en échec : une ALERT, pas d'échec" -- bash -c \
  "[ \"\$1\" = \"ALERT mail queue: postqueue -f failed; the queue will restart by itself
code 0\" ]" _ "$out"
rm -f /essai/ecoute /essai/pq-casse /opt/zimbra/common/sbin/postqueue; unset -f ss
# configure ends with it, after the last restart of mailboxd, then drops the pins of the former names (pins_old_drop, 55ccae7);
# reopen calls it once access is open again.
vrai "configure finit par mail_queue_flush puis pins_old_drop, après convert_extension ; reopen appelle fu_forget_done puis mail_queue_flush après « accès : rouvert » (3a28b16)" -- bash -c \
  "sed -n '/^configure() {/,/^}/p' '$I' | grep -v '^ *#' | tail -n 4 | head -n 3 | tr -d ' ' | paste -sd'|' - | grep -qx '!convert_wanted||convert_extension||return|mail_queue_flush|pins_old_drop' \
   && sed -n '/^reopen() {/,/^}/p' '$I' | grep -A2 'access: reopened' | tail -n 2 | tr -d ' ' | paste -sd'|' - | grep -qx 'fu_forget_done|mail_queue_flush'"

menage
[ $echec = 0 ] && echo "install.sh surveillé ($SERIE) : tout est conforme" || echo "install.sh surveillé ($SERIE) : ÉCHEC"
exit $echec
