#!/usr/bin/env python3
"""Tests of a fluid-ng installation archive, before anything is installed.

    python3 essais/archive.py zcs-10.1.21_GA_3.UBUNTU24_64.<stamp>.tgz [--sha256 <checksum>] [--rapport archive.json]

Needs dpkg-deb (any Debian or Ubuntu). The archive is unpacked in a private temporary directory,
read, then removed; nothing in it is run.
"""

import argparse
import gzip
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from commun import Fail, Skip, Suite, fatal  # noqa: E402

suite = Suite("fluid-ng, archive tests")

# What our patches put into the proxy templates (sources/zm-nginx-conf/<version>/).
PROXY_EXPECTED = {
    "zcs-ng/nginx.d": "module routes (0002)",
    "zcs-ng/nginx.d/*.admin.conf": "module routes on the administration port (0006)",
    "$zcsng_trusted_peer": "trusted peers for X-Forwarded-* (0003, 0004)",
    "$is_args$args": "query string to Document Server (0005)",
    "$host$zcsng_log_request_uri ": "access log without the /ng and /ngadmin request (0009)",
    '"$zcsng_log_referer"': "access log without the request of a /ng or /ngadmin Referer (0009)",
}
PROXY_FORBIDDEN = {"$proxy_add_x_forwarded_for": "client's X-Forwarded-For passed on as is (0003)",
                   "$host$request_uri $server_protocol": "/ng and /ngadmin request in the access log (0009)"}
# The console path stops at the proxy in each server template of ports 80 and 443 (0008), in none of the
# administration port, where the console's route lives.
PROXY_NGADMIN_STOP = "location ^~ /ngadmin/ { return 404; }"
PROXY_NGADMIN_TEMPLATES = ["nginx.conf.web.http.default.template", "nginx.conf.web.http.template",
                           "nginx.conf.web.https.default.template", "nginx.conf.web.https.template"]
# The client certificate port answers 403 to all but /certauth (zm_sso), and proxies nothing to mailboxd.
PROXY_SSO_TEMPLATES = ["nginx.conf.web.sso.default.template", "nginx.conf.web.sso.template"]
# What our patches put into zimbra-core, file by file: (path, text that must be there, text that must not, patch).
# The MariaDB passwords, off every command line and every log that others read (docs/installeur.md, 'MariaDB and mysql_upgrade'). Only the forms our patches remove are refused: zmupgrade.pm keeps a dead 8.0 step, Migrate.pm a
# logger database that no longer exists.
CORE_PASSWORDS = [
    ("opt/zimbra/bin/mysql", '--defaults-extra-file=<(zmmysqlcnf "${zimbra_mysql_password}")', "--password=",
     "zm-core-utils 0002, 0004"),
    ("opt/zimbra/bin/mysqladmin", '--defaults-extra-file=<(zmmysqlcnf "${mysql_root_password}")', "--password=",
     "zm-core-utils 0002, 0004"),
    ("opt/zimbra/bin/mysql", 'if [[ "${1:-}" == --defaults-extra-file=* ]]; then', None, "zm-core-utils 0003"),
    ("opt/zimbra/bin/antispam-mysql", 'zmmysqlcnf "${antispam_mysql_password}"', "--password=",
     "zm-core-utils 0002, 0004"),
    ("opt/zimbra/bin/antispam-mysql", 'if [[ "${1:-}" == --defaults-extra-file=* ]]; then', None, "zm-core-utils 0003"),
    # The tools run by hand: root's password and the new ones off the command lines, nothing printed.
    ("opt/zimbra/bin/zmmypasswd", "mysql_as_root() {", '--password="${mysql_root_password}"', "zm-core-utils 0003"),
    ("opt/zimbra/bin/zmantispamdbpasswd", "antispam_mysql_as_root() {", '--password="${antispam_mysql_root_password}"',
     "zm-core-utils 0003"),
    ("opt/zimbra/bin/zmmysqlstatus", '--defaults-extra-file=" . passwordFile()', "--user=$user --password=$password",
     "zm-core-utils 0003"),
    ("opt/zimbra/libexec/zmexplainslow", '--defaults-extra-file=" . passwordFile()', "--user=$user --password=$password",
     "zm-core-utils 0003"),
    ("opt/zimbra/libexec/zmexplainsql", '--defaults-extra-file=" . passwordFile()', "--user=$user --password=$password",
     "zm-core-utils 0003"),
    # zmresetmysqlpassword (0010, MariaDB 11.4): the client reaches the server on the socket, never on -P
    # ${mysql_port}, where 11.4 opens a TCP connection and fails the self-signed cert check under
    # --skip-grant-tables; the SET PASSWORD statements go down that socket with the client's stderr discarded
    # (the 11.4 client echoes a failing statement, which carries the password); the accounts are read as two
    # columns (SELECT User, Host), not the old UPDATE over the mysql.user view (unupdatable since 10.4).
    ("opt/zimbra/libexec/zmresetmysqlpassword", 'db() { /opt/zimbra/bin/mysql --protocol=socket "$@"; }',
     "-P ${mysql_port}", "zm-core-utils 0010"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", "} | db -N -B -Dmysql 2>/dev/null | grep '^zcsng-reset '",
     "update user set password=PASSWORD", "zm-core-utils 0010, 0017"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", "SELECT User, Host FROM mysql.user", None, "zm-core-utils 0010"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", "SET PASSWORD FOR %s = PASSWORD('%s')",
     None, "zm-core-utils 0010, 0017"),
    # zmresetmysqlpassword (0017): all or nothing. The temporary server resolves names whatever my.cnf says,
    # every account is checked (SHOW GRANTS) before any SET PASSWORD, and localconfig follows only the last
    # account's marker.
    ("opt/zimbra/libexec/zmresetmysqlpassword", "--skip-grant-tables --disable-skip-name-resolve", None,
     "zm-core-utils 0017"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", "SHOW GRANTS FOR %s;", None, "zm-core-utils 0017"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", '!= "zcsng-reset set ${#accounts[@]}"', None, "zm-core-utils 0017"),
    # zmresetmysqlpassword (0018): every service restarted with the new password. Once localconfig is written,
    # it is read again before the server stops and the services restart.
    ("opt/zimbra/libexec/zmresetmysqlpassword",
     "-w mysql_root_password\n# The services started below must use the new password: localconfig is read again.\n"
     "zmsetvars -f\n/opt/zimbra/bin/mysql.server stop\n", None, "zm-core-utils 0018"),
    # The new passwords in the SQL literals, quoted: MariaDB reads backslash escapes there.
    ("opt/zimbra/bin/zmshutil", "zmsqlquote() {", None, "zm-core-utils 0003"),
    ("opt/zimbra/bin/zmmypasswd", "PASSWORD('${sqlpassword}')", "PASSWORD('${newpassword}')", "zm-core-utils 0003"),
    ("opt/zimbra/bin/zmantispamdbpasswd", "PASSWORD('${sqlpassword}')", "PASSWORD('${newpassword}')",
     "zm-core-utils 0003"),
    # zmresetmysqlpassword (0010): localconfig values on the standard input of zmlocalconfig (-w), not on its
    # command line, where ps shows them (like zmldappasswd, 0005).
    ("opt/zimbra/libexec/zmresetmysqlpassword", "zmlocalconfig -f -e -w zimbra_mysql_password",
     'zmlocalconfig -f -e "zimbra_mysql_password=', "zm-core-utils 0010"),
    ("opt/zimbra/libexec/zmresetmysqlpassword", "zmlocalconfig -f -e -w mysql_root_password",
     'zmlocalconfig -f -e "mysql_root_password=', "zm-core-utils 0010"),
    ("opt/zimbra/bin/antispam-mysqladmin", '--defaults-extra-file=<(zmmysqlcnf "${antispam_mysql_root_password}")',
     "--password=", "zm-core-utils 0002, 0004"),
    # Not zmmycnf, the name of the script that writes my.cnf (/opt/zimbra/libexec/zmmycnf).
    ("opt/zimbra/bin/zmshutil", "zmmysqlcnf() {", "zmmycnf() {", "zm-core-utils 0002, 0004"),
    ("opt/zimbra/bin/zmmypasswd", '--defaults-extra-file=<(zmmysqlcnf "$1") -u root', None, "zm-core-utils 0003, 0004"),
    ("opt/zimbra/bin/zmantispamdbpasswd", '--defaults-extra-file=<(zmmysqlcnf "$1") -u root', None,
     "zm-core-utils 0003, 0004"),
    ("opt/zimbra/bin/zmstorectl", None, "--password=", "zm-core-utils 0002"),
    ("opt/zimbra/bin/zmonlyofficectl", None, "--password=", "zm-core-utils 0002"),
    ("opt/zimbra/libexec/zmdbintegrityreport", "--defaults-file=${cnf}", "--password=${mysql_root_passwd}",
     "zm-core-utils 0002"),
    ("opt/zimbra/libexec/scripts/Migrate.pm", None, "--password=$DB_PASSWORD", "zm-db-conf 0001"),
    ("opt/zimbra/common/lib/perl5/Zimbra/DB/DB.pm", None, "--password=", "zm-build 0007"),
    ("opt/zimbra/libexec/zmupgrade.pm", "--defaults-file=$cnf -S $mysql_socket", "--password=$db_pass", "zm-build 0006"),
    ("opt/zimbra/libexec/zmsetup.pl", "O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW, 0600", 'open LOGFILE, ">$logfile"',
     "zm-build 0006"),
    # zmlocalconfig: MariaDB/antispam passwords on standard input (-w), not in argv (zm-core-utils 0012).
    ("opt/zimbra/bin/zmmypasswd", '-f -e -w "${password_key}"', '"${password_key}=${newpassword}"', "zm-core-utils 0012"),
    ("opt/zimbra/bin/zmantispamdbpasswd", '-f -e -w "${password_key}"', '"${password_key}=${newpassword}"', "zm-core-utils 0012"),
    ("opt/zimbra/libexec/zmmyinit", "zmlocalconfig -f -e -w zimbra_mysql_password", "_password=$sql_root_pw", "zm-core-utils 0012"),
    ("opt/zimbra/libexec/zmantispamdbinit", "zmlocalconfig -f -e -w antispam_mysql_password", "_password=$sql_root_pw", "zm-core-utils 0012"),
    # zmmypasswd / zmantispamdbpasswd (0012, MariaDB 11.4): the as-root client's stderr is discarded (the 11.4
    # client echoes a failing SET PASSWORD, which carries the password), and a failure is reported through
    # changed_or_fail without the statement, in place of the old bare "if [ $? = 0 ]".
    ("opt/zimbra/bin/zmmypasswd", "changed_or_fail() {", None, "zm-core-utils 0012"),
    ("opt/zimbra/bin/zmmypasswd", '/opt/zimbra/bin/mysql --defaults-extra-file=<(zmmysqlcnf "$1") -u root 2>/dev/null',
     None, "zm-core-utils 0012"),
    ("opt/zimbra/bin/zmantispamdbpasswd", "changed_or_fail() {", None, "zm-core-utils 0012"),
    ("opt/zimbra/bin/zmantispamdbpasswd",
     '/opt/zimbra/bin/antispam-mysql --defaults-extra-file=<(zmmysqlcnf "$1") -u root 2>/dev/null',
     None, "zm-core-utils 0012"),
    # zmmyinit (0014, MariaDB 11.4): the fresh-init SET PASSWORD block runs under --force with the client's stderr
    # discarded, so a missing host form (an expected --force error) cannot echo the root password.
    ("opt/zimbra/libexec/zmmyinit", "/opt/zimbra/bin/mysql -u root --password= --force 2>/dev/null",
     None, "zm-core-utils 0014"),
    # zmantispamdbinit (0015, MariaDB 11.4): the antispam root and user passwords off the command lines — SET
    # PASSWORD piped to antispam-mysql (not antispam-mysqladmin with the password as an argument), the user
    # password piped to zmantispamdbpasswd on standard input ("-"), not passed in argv.
    ("opt/zimbra/libexec/zmantispamdbinit", "| /opt/zimbra/bin/antispam-mysql -u root --password= 2>/dev/null",
     None, "zm-core-utils 0015"),
    ("opt/zimbra/libexec/zmantispamdbinit", "| /opt/zimbra/bin/zmantispamdbpasswd -",
     "zmantispamdbpasswd ${antispam_mysql_password}", "zm-core-utils 0015"),
]
# mysql_upgrade: its version file written after zmmyinit, its failure stopping the upgrade (zm-build 0006).
CORE_MYSQL_UPGRADE = [
    ("opt/zimbra/libexec/zmsetup.pl", "markMysqlUpgraded();", None, "zm-build 0006"),
    ("opt/zimbra/libexec/zmupgrade.pm", "if (doMysqlUpgrade()) { return 1; }", None, "zm-build 0006"),
]
# The accounts zmsetup creates: their passwords to zmprov on its standard input (zm-build 0008).
CORE_ZMPROV = [
    ("opt/zimbra/libexec/zmsetup.pl", "sub runZmprovOnStdin", "$ZMPROV ca ", "zm-build 0008"),
]
# Localconfig values and LDAP passwords on standard input, the log of zmsetup masked (zm-build 0009,
# zm-core-utils 0005), and zmlocalconfig's -w, in the class that zimbra-common-core-jar ships (zm-mailbox 0029).
CORE_LOCALCONFIG = [
    ("opt/zimbra/libexec/zmsetup.pl", "zmlocalconfig -f -e -w", 'runAsZimbra ("/opt/zimbra/bin/zmldappasswd',
     "zm-build 0009"),
    ("opt/zimbra/bin/zmldappasswd", "zmlocalconfig -f -e -w", "-e ${key}=\\'${val}\\'", "zm-core-utils 0005"),
    ("opt/zimbra/libexec/zmiptool", "-f -e -w ${key}", "${key}=\\'${val}\\'", "zm-core-utils 0013"),
    ("opt/zimbra/libexec/zmldapinit", "-f -e -w ${key}", "${key}=\\'${val}\\'", "zm-ldap-utilities 0001"),
    ("opt/zimbra/libexec/zmldappromote-replica-mmr", "-f -e -w ${key}", "${key}=\\'${val}\\'", "zm-ldap-utilities 0001"),
    ("opt/zimbra/libexec/zmldapmonitordb", "-f -e -w ${key}", "${key}=\\'${val}\\'", "zm-ldap-utilities 0001"),
    ("opt/zimbra/libexec/zmsetservername", "-f -e -w ${key}", "${key}=\\'${val}\\'", "zm-core-utils 0013"),
]
LOCALCONFIG_JAR = ("zimbra-common-core-jar_", "opt/zimbra/lib/jars/zimbrastore.jar",
                   "com/zimbra/cs/localconfig/LocalConfigCLI.class", b"each value is read from a line of standard input")
# Zimbra's spell checker, out of the archive since zm-build 0010: its control scripts out of zimbra-core, zmrcd
# without them, zmsetup without zimbra-apache (zm-core-utils 0007, zm-build 0012).
CORE_SPELL_GONE = [
    ("opt/zimbra/bin/zmspellctl", "zm-core-utils 0007, zm-build 0012"),
    ("opt/zimbra/bin/zmapachectl", "zm-core-utils 0007, zm-build 0012"),
]
CORE_SPELL = [
    ("opt/zimbra/libexec/zmrcd", None, "zmspellctl", "zm-core-utils 0007"),
    ("opt/zimbra/libexec/zmsetup.pl", None, '"zimbra-apache"', "zm-build 0012"),
]
# root neither follows nor runs what the zimbra user can write.
CORE_E_ROOT = [
    ("opt/zimbra/libexec/zmstat-fd", "createPidFile('zmstat-fd.pid');", 'system("sudo /opt/zimbra/libexec/zmstat-fd',
     "zm-core-utils 0028"),
    ("opt/zimbra/libexec/zimbra", "[ ! -L /opt/zimbra/redolog/redo.log ]",
     "chown -f zimbra:zimbra /opt/zimbra/redolog/redo.log", "zm-core-utils 0029"),
    ("opt/zimbra/libexec/zmfixperms", 'chown() { fix_paths chown "$@"; }', None, "zm-core-utils 0030"),
    ("opt/zimbra/libexec/zmfixperms", 'chmod() { fix_paths chmod "$@"; }', None, "zm-core-utils 0030"),
    # The change is made on the file held, its descriptor kept across exec; find only lists.
    ("opt/zimbra/libexec/zmfixperms", "fcntl($h, F_SETFD, 0)", "-exec chmod", "zm-core-utils 0030"),
    ("opt/zimbra/libexec/zmfixperms", "if root_only_links /opt/zimbra/jetty/common/lib; then", None,
     "zm-core-utils 0030"),
    # zmacl run by root starts again as zimbra; jetty_base back to root at every pass; the -extended sweep and the
    # jetty loop leave out root's trees; "left alone" on descriptor 3.
    ("opt/zimbra/bin/zmacl", 'exec /usr/sbin/runuser -u zimbra -- /opt/zimbra/bin/zmacl "$@"', None,
     "zm-core-utils 0031"),
    ("opt/zimbra/libexec/zmfixperms", "chown ${root_user}:${root_group} /opt/zimbra/jetty_base", None,
     "zm-core-utils 0031"),
    # 0031 lists root's trees in a no-op case arm; 0034 added config.* to it. The present string is the shared
    # prefix (both forms carry it); the absent string still refuses the a* chown. The exact 0034 arm is pinned by
    # the marker just below, which fails on an archive still at 0031.
    ("opt/zimbra/libexec/zmfixperms", "common|contrib|keyview|lib|libexec|jetty_base|jetty-*",
     "chown -R ${zimbra_user}:${zimbra_group} /opt/zimbra/a*", "zm-core-utils 0031"),
    ("opt/zimbra/libexec/zmfixperms", "common|contrib|keyview|lib|libexec|jetty_base|jetty-*|config.*) ;;", None,
     "zm-core-utils 0034"),
    ("opt/zimbra/libexec/zmfixperms", '[ "${i}" = /opt/zimbra/jetty/common ] && continue', None,
     "zm-core-utils 0031"),
    ("opt/zimbra/libexec/zmfixperms", "exec 3>&2", None, "zm-core-utils 0031"),
    # The trace logs that a mailboxd started as root created as root go to zimbra: the closed form, the conditions
    # (regular file, one link, root's), the call in the block of log/.
    ("opt/zimbra/libexec/zmfixperms",
     r"my @names = sort grep { /\Atrace_log\.[0-9]{4}_[0-9]{2}_[0-9]{2}\z/ } readdir($dh);", None,
     "zm-core-utils 0032"),
    ("opt/zimbra/libexec/zmfixperms", "} elsif (!S_ISREG($st[2]) || $st[3] != 1) {", None, "zm-core-utils 0032"),
    ("opt/zimbra/libexec/zmfixperms",
     "chmod 444 /opt/zimbra/log/.hotspot_compiler\n    fi\n"
     "    # zcs-ng: the trace logs a mailboxd started as root created as root.\n    give_trace_logs\n", None,
     "zm-core-utils 0032"),
    ("etc/sudoers.d/02_zimbra-core", None, "NOPASSWD", "zm-build 0034"),
    ("opt/zimbra/libexec/installer/util/zmlogrotate", "/var/log/zimbra.log {", None, "zm-build 0035"),
    ("opt/zimbra/libexec/zmsetup.pl", "system('chown', '-h', 'zimbra:zimbra', '/opt/zimbra/redolog/redo.log')",
     "qx(chown zimbra:zimbra /opt/zimbra/redolog/redo.log)", "zm-build 0036"),
    # zmmailboxdmgr is compiled: its syslog formats stay whole in the binary, read here as text.
    ("opt/zimbra/libexec/zmmailboxdmgr", "running as %s, with CAP_NET_BIND_SERVICE only",
     "can't change ownership of %s: user %s not found", "zm-launcher 0001"),
    ("opt/zimbra/libexec/zmmailboxdmgr", "JVM option: %s: not in the allowed list, left out", None,
     "zm-launcher 0001"),
    ("opt/zimbra/libexec/zmmailboxdmgr.unrestricted", "running as %s, with CAP_NET_BIND_SERVICE only",
     "can't change ownership of %s: user %s not found", "zm-launcher 0001"),
]
CORE_E_GONE = [("opt/zimbra/conf/zmlogrotate", "zm-build 0035")]
CORE_E_POSTINST = [("install -o root -g root -m 644 /opt/zimbra/libexec/installer/util/zmlogrotate",
                    "/opt/zimbra/conf/zmlogrotate", "zm-build 0035")]
# the HTML defangers and autodiscover, read in zimbrastore.jar. A marker is a byte string of a
# class file that the patch brings (present) or takes away (absent). 0041 takes away the 2-byte CONSTANT_Utf8 "<?"
# (tag 1, length 2) that wrote a processing instruction back; 0043 has no marker of its own, 0044 replaces its code.
STORE_BD_JAR = ("zimbra-common-core-jar_", "opt/zimbra/lib/jars/zimbrastore.jar")
STORE_BD = [
    ("com/zimbra/cs/html/XHtmlDocumentHandler.class", b"escapeText", None, "zm-mailbox 0040"),
    ("com/zimbra/cs/html/XHtmlDocumentHandler.class", None, b"\x01\x00\x02<?", "zm-mailbox 0041"),
    ("com/zimbra/cs/html/owasp/policies/StyleTagReceiver.class", b"dropUrls", None, "zm-mailbox 0042"),
    ("com/zimbra/cs/html/DefangFilter.class", b"com/zimbra/cs/html/FormAction", None, "zm-mailbox 0043 and 0044"),
    ("com/zimbra/cs/html/owasp/policies/ActionAttributePolicy.class", b"com/zimbra/cs/html/FormAction", None,
     "zm-mailbox 0043 and 0044"),
    ("com/zimbra/cs/html/FormAction.class", b"canonicalHost", None, "zm-mailbox 0044"),
    ("com/zimbra/cs/html/FormAction.class", b"getUserInfo", None, "zm-mailbox 0044"),
    ("com/zimbra/cs/html/FormAction.class", b"otherIPv4Form", None, "zm-mailbox 0044"),
    ("com/zimbra/cs/service/AutoDiscoverServlet.class", b"Request too large", b"getTagValue", "zm-mailbox 0045"),
    # the text of a style goes through sanitizeStyleValue once, whole; stripUnwantedFunctions, which 0066 adds, removes the functions.
    ("com/zimbra/cs/html/DefangFilter.class", b"stripUnwantedFunctions", None, "zm-mailbox 0066"),
    ("com/zimbra/cs/html/DefangFilter.class", b"flushStyleText", None, "zm-mailbox 0066"),
    # a received share notification is read by ShareXmlCheck before ToXML hands it on in <shr>.
    ("com/zimbra/cs/service/mail/ShareXmlCheck.class", b"isValid", None, "zm-mailbox 0067"),
    ("com/zimbra/cs/service/mail/ToXML.class", b"com/zimbra/cs/service/mail/ShareXmlCheck", None, "zm-mailbox 0067"),
]
# delivered calendar mail acts only within the limits of its From, read in zimbrastore.jar (same jar
# as the B and D markers). A REPLY or COUNTER changes only the attendee entry its From names (0060); without an
# authenticated user, an invitation, update or cancellation acts on a calendar item only when its From is the
# organizer (0061, 0062). A marker is a byte string a patch brings. 0060 adds ParsedMessage.getFromAddress (the From
# alone, when it holds a single address); 0061 adds Message.senderIsOrganizer and senderIsAccount; 0062 adds the
# log it writes when it refuses to add a new item.
STORE_C = [
    ("com/zimbra/cs/mime/ParsedMessage.class", b"getFromAddress", None, "zm-mailbox 0060"),
    ("com/zimbra/cs/mailbox/Message.class", b"senderIsOrganizer", None, "zm-mailbox 0061"),
    ("com/zimbra/cs/mailbox/Message.class", b"senderIsAccount", None, "zm-mailbox 0061"),
    ("com/zimbra/cs/mailbox/Message.class", b"Not adding a calendar item for Invite", None, "zm-mailbox 0062"),
]
# The five fixes that need an account (zm-mailbox 0080 to 0084), read in zimbrastore.jar like the other markers. A marker is
# a byte string a patch brings: 0080 (CVE-2026-115785) the check of control characters in the address of a data source and
# in an SMTP command argument; 0081 (CVE-2026-93636) the refusal of an attribute name that is not plain; 0082 (CVE-2026-115786)
# the debug line written when a shared file is removed and its size given back; 0083 (CVE-2026-137846) the refusal of a
# delegated draft from an account with no send right; 0084 (CVE-2026-137845) the request port read from the connector, so
# that getServerPort, the port of the Host header, is gone from SoapServlet.
STORE_C2 = [
    ("com/zimbra/cs/datasource/DataSourceManager.class", b"checkNoControlChars", None, "zm-mailbox 0080"),
    ("com/zimbra/cs/mailclient/smtp/SmtpConnection.class", b"Control character in SMTP command argument", None,
     "zm-mailbox 0080"),
    ("com/zimbra/cs/gal/GalExtraSearchFilter.class", b"Invalid search term attr", None, "zm-mailbox 0081"),
    ("com/zimbra/cs/mailbox/Mailbox.class", b"size given back to the mailbox", None, "zm-mailbox 0082"),
    ("com/zimbra/cs/service/mail/SaveDraft.class", b"you do not have permission to send from this account", None,
     "zm-mailbox 0083"),
    ("com/zimbra/soap/SoapServlet.class", b"getLocalPort", b"getServerPort", "zm-mailbox 0084"),
]
# the calendar and the contact images of Classic escape or check what a sender wrote. Each spot is read in the
# file as shipped, in the bundles that carry it (*_all.js), and in their gzip twins (.zgz, minified by YUI
# Compressor: other local names, other spacing). Each file must hold the spot, and every spot found must be escaped.
WEBCLIENT_A_DEB = "zimbra-mbox-webclient-war_"
WEBCLIENT_A_ROOT = "opt/zimbra/jetty_base/webapps/zimbra"
WEBCLIENT_A = [
    # (files, the spot, the spot once escaped, patch)
    (("js/zimbraMail/calendar/view/ZmCalItemView.js", "js/Calendar_all.js", "js/Calendar_all.js.zgz",
      "js/Tasks_all.js", "js/Tasks_all.js.zgz"),
     r"(\w+)\.location\s*=\s*AjxStringUtil\.htmlEncode\(\s*\1\.location\s*\)",
     r"(\w+)\.location\s*=\s*AjxStringUtil\.htmlEncode\(\s*\1\.location\s*\)\s*[;,]\s*"
     r"\1\.equipment\s*=\s*AjxStringUtil\.htmlEncode\(\s*\1\.equipment\s*\)",
     "zm-web-client 0004"),
    (("templates/calendar/Appointment.template.js", "js/CalendarCore_all.js", "js/CalendarCore_all.js.zgz"),
     r"""<div class='ZmSchedulerInputDisabled'>";\s*\w+\[\w+\+\+\]\s*=""",
     r"""<div class='ZmSchedulerInputDisabled'>";\s*\w+\[\w+\+\+\]\s*=\s*"""
     r"""AjxStringUtil\.htmlEncode\(\s*\w+\.organizer\s*\)""",
     "zm-web-client 0005"),
    (("js/zimbraMail/calendar/view/ZmFreeBusySchedulerView.js", "js/CalendarAppt_all.js", "js/CalendarAppt_all.js.zgz"),
     r"""'<div class="ZmSchedulerInputDisabled">'\s*\+""",
     r"""'<div class="ZmSchedulerInputDisabled">'\s*\+\s*AjxStringUtil\.htmlEncode\(\s*"""
     r"""ZmApptViewHelper\.getAttendeesText\(""",
     "zm-web-client 0005"),
    # 137841: the image of a shared contact. getImageUrl checks the Zimlet image and the part name (0022); the two
    # templates that write the URL into src= encode it. A spot is the code of the function, or the start of the src=.
    (("js/zimbraMail/abook/model/ZmContact.js", "js/ContactsCore_all.js", "js/ContactsCore_all.js.zgz"),
     r"ZmContact\.prototype\.getImageUrl\s*=\s*function",
     r"ZmContact\.prototype\.getImageUrl\s*=\s*function(?=[\s\S]{0,1500}?ZmContact\.ZIMLET_IMAGE_RE\.test\()"
     r"(?=[\s\S]{0,1500}?ZmContact\.IMAGE_PART_RE\.test\()",
     "zm-web-client 0022"),
    (("templates/abook/Contacts.template.js", "js/ContactsCore_all.js", "js/ContactsCore_all.js.zgz"),
     r"""contactGroupTableImage' width='48'><img src='";\s*\w+\[\w+\+\+\]\s*=""",
     r"""contactGroupTableImage' width='48'><img src='";\s*\w+\[\w+\+\+\]\s*=\s*"""
     r"""AjxStringUtil\.xmlAttrEncode\(\s*\w+\s*\)""",
     "zm-web-client 0022"),
    (("templates/abook/Contacts.template.js", "js/ContactsCore_all.js", "js/ContactsCore_all.js.zgz"),
     r"""headerRowImage'><img src='";\s*\w+\[\w+\+\+\]\s*=""",
     r"""headerRowImage'><img src='";\s*\w+\[\w+\+\+\]\s*=\s*AjxStringUtil\.xmlAttrEncode\(\s*\w+\s*\)""",
     "zm-web-client 0022"),
    # 137838, 137839 (client part of 93641), 137840: pages and tags the war ships as they are, which write a value of a
    # message or of a document; each goes through fn:escapeXml.
    (("h/printconversations",),
     r"""<div class="ZhPrintSubject">\$\{""",
     r"""<div class="ZhPrintSubject">\$\{fn:escapeXml\(convSearchResult\.hits\[0\]\.subject\)\}</div>""",
     "zm-web-client 0023"),
    (("WEB-INF/tags/shareInfo.tag",),
     r"""name="newFolder(?:View|LinkId|GrantorId)" value="\$\{""",
     r"""name="newFolder(?:View|LinkId|GrantorId)" value="\$\{fn:escapeXml\(share\.(?:link\.view|link\.id|grantor\.id)\)\}\"""",
     "zm-web-client 0024"),
    (("WEB-INF/tags/rest/restDocumentPreview.tag",),
     r"""key="labelBy"/>&nbsp;\$\{""",
     r"""key="labelBy"/>&nbsp;\$\{fn:escapeXml\(doc\.creator\)\}""",
     "zm-web-client 0025"),
]
# The Attach Mail zimlet: it ships in zimbra-store as a zip of its files as they are (not minified),
# which zmzimletctl deploys at install. Same reading as A17: the spot is there, and escaped everywhere it is.
STORE_ZIMLET_A = ("zimbra-store_", "opt/zimbra/zimlets/com_zimbra_attachmail.zip", "attachmail.js")
STORE_ZIMLET_A_SPOTS = [
    # (the spot, the spot once escaped, patch): the sender's name in the message list
    (r"""<span class='AttachMailFrom'> ";\s*\w+\[\w+\+\+\]\s*=""",
     r"""<span class='AttachMailFrom'> ";\s*\w+\[\w+\+\+\]\s*=\s*AjxStringUtil\.htmlEncode\(\s*\w+\s*\)""",
     "zm-zimlets 0001"),
]
# Trees root runs from: the whole of /opt/zimbra, the sudoers targets, Document Server's scripts.
ROOT_RUN_EXACT = {"/opt/zimbra", "${ZIMBRA}", "$ZIMBRA"}
ROOT_RUN_TREES = ("/opt/zimbra/onlyoffice", "/opt/zimbra/libexec", "/opt/zimbra/bin", "/opt/zimbra/common/sbin",
                  "/opt/zimbra/common/bin")
UPSTREAM_HOSTS = ("repo.zimbra.com", "files.zimbra.com", "keyserver.ubuntu.com", "www.zimbra.com/aus")
# Inside the packages, the hosts something is downloaded from. The update check (www.zimbra.com/aus) is
# an LDAP default there, cut by the installer (test S7). Documentation is not read.
PACKAGE_FETCH_HOSTS = ("repo.zimbra.com", "files.zimbra.com", "keyserver.ubuntu.com")
PACKAGE_SCAN_SKIP = ("opt/zimbra/docs/",)
PACKAGE_SCAN_MAX = 8 << 20
# Files that name an upstream host but never reach it on fluid-ng: why, and the file whose absence proves it.
UPSTREAM_EXCEPTIONS = {
    "opt/zimbra/bin/zmonlyofficeinstall": ("Network only: stops at once without zmbackupquery",
                                           "opt/zimbra/bin/zmbackupquery"),
}
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_KEY = os.path.join(HERE, "..", "outils", "depot", "zcs-ng-apt.asc")
OUR_KEYS = {"zcs-ng-apt.asc": REPO_KEY, "zimbra-apt.asc": os.path.join(HERE, "..", "outils", "miroir", "zimbra-apt.asc")}
# The key of our repository under its new name, which fluidngConfigureApt copies from util/ once it writes the new
# names (A2 of the GA 151); the old one stays beside it for the installer of before.
NEW_KEY = "fluid-ng-apt.asc"


class Context:
    def __init__(self, args):
        self.path, self.expected_sha = args.archive, args.sha256
        self.work = tempfile.mkdtemp(prefix="fluid-ng-archive.")
        with tarfile.open(self.path) as t:
            t.extractall(self.work, filter="data")
        tops = [d for d in os.listdir(self.work) if d.startswith("zcs-")]
        if len(tops) != 1:
            fatal("archive without a single zcs-* directory: %s" % tops)
        self.root = os.path.join(self.work, tops[0])
        self.debs = sorted(os.path.join(self.root, "packages", f) for f in os.listdir(os.path.join(self.root, "packages"))
                           if f.endswith(".deb"))
        self._contents = {}

    def contents(self, deb):
        """(mode, owner, path) of each entry of a package."""
        if deb not in self._contents:
            out = subprocess.run(["dpkg-deb", "-c", deb], capture_output=True, text=True, check=True).stdout
            self._contents[deb] = [(line.split()[0], line.split()[1], line.split(None, 5)[5]) for line in out.splitlines()]
        return self._contents[deb]

    def unpack(self, deb):
        """The files of a package."""
        target = os.path.join(self.work, "x-" + os.path.basename(deb))
        if not os.path.isdir(target):
            subprocess.run(["dpkg-deb", "-x", deb, target], check=True)
        return target

    def control(self, deb):
        """The maintainer scripts of a package, without its files."""
        target = os.path.join(self.work, "c-" + os.path.basename(deb))
        if not os.path.isdir(target):
            subprocess.run(["dpkg-deb", "-e", deb, target], check=True)
        return target

    def cleanup(self):
        shutil.rmtree(self.work, ignore_errors=True)


@suite.test("A1", "archive", "SHA-256 checksum")
def checksum(ctx):
    h = hashlib.sha256()
    with open(ctx.path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    if ctx.expected_sha and h.hexdigest() != ctx.expected_sha.lower():
        raise Fail("%s, expected %s" % (h.hexdigest(), ctx.expected_sha))
    return h.hexdigest() + ("" if ctx.expected_sha else " (nothing to compare: --sha256)")


@suite.test("A2", "archive", "Packages of a single build")
def one_build(ctx):
    """zm-build stamps the core packages with the build (10.1.21.GA.2...), the others with their own
    date (10.1.21.1788340199-1.u24): only two different build numbers would be a mix."""
    if not ctx.debs:
        raise Fail("no package")
    builds, stamped = set(), 0
    for deb in ctx.debs:
        v = subprocess.run(["dpkg-deb", "-f", deb, "Version"], capture_output=True, text=True).stdout.strip()
        m = re.search(r"\.GA\.(\d+)\.", v)
        if m:
            builds.add(m.group(1))
        else:
            stamped += 1
    if len(builds) > 1:
        raise Fail("mixed builds: GA." + ", GA.".join(sorted(builds)))
    return "%d packages: %d from build GA.%s, %d dated by their repository" % (
        len(ctx.debs), len(ctx.debs) - stamped, "".join(builds) or "?", stamped)


@suite.test("A3", "securite", "Every shipped file belongs to root, nothing is world-writable",
            "a file shipped owned by the build user, or world-writable, that root then runs")
def owners(ctx):
    bad, setuid = [], []
    for deb in ctx.debs:
        for mode, owner, path in ctx.contents(deb):
            name = os.path.basename(deb).split("_")[0]
            if owner != "root/root":
                bad.append("%s %s %s" % (name, owner, path))
            elif mode[0] != "l" and mode[8] == "w":
                bad.append("%s o+w %s" % (name, path))
            if "s" in mode[1:10].lower():
                setuid.append("%s %s %s" % (name, mode, path))
    if bad:
        raise Fail("%d entr(y/ies): %s" % (len(bad), "; ".join(bad[:5])))
    return "%d packages owned by root%s" % (len(ctx.debs), "" if not setuid else ", setuid: " + "; ".join(setuid))


@suite.test("A4", "securite", "Package scripts: no chown -R to zimbra on what root runs",
            "ZS-176: the install hands zimbra a tree that root runs")
def maintainer_scripts(ctx):
    """A chown -R zimbra on zimbra's own data is expected; on a tree root runs, it is ZS-176."""
    bad, data = [], 0
    for deb in ctx.debs:
        d = ctx.control(deb)
        for script in ("preinst", "postinst", "prerm", "postrm"):
            p = os.path.join(d, script)
            if not os.path.exists(p):
                continue
            for n, line in enumerate(open(p, encoding="utf-8", errors="replace"), 1):
                m = re.search(r"chown\s+-R\s+zimbra\S*\s+(\S+)", line)
                if not m or line.lstrip().startswith("#"):
                    continue
                target = m.group(1).strip("\"'").rstrip("/")
                if target in ROOT_RUN_EXACT or target.startswith(ROOT_RUN_TREES):
                    bad.append("%s/%s:%d %s" % (os.path.basename(deb).split("_")[0], script, n, line.strip()[:80]))
                else:
                    data += 1
    if bad:
        raise Fail("; ".join(bad))
    return "%d chown -R on zimbra's data, none on what root runs" % data


def proxy_package(ctx):
    for deb in ctx.debs:
        if os.path.basename(deb).startswith("zimbra-proxy_"):
            return deb
    raise Skip("no zimbra-proxy in the archive")


@suite.test("A5", "securite", "Proxy templates: our fixes are there",
            "ZS-177, forged X-Forwarded-*, module routes, console path on 80 and 443, /ng "
            "and /ngadmin request in the access log: an archive built without the patches")
def proxy_templates(ctx):
    root = ctx.unpack(proxy_package(ctx))
    texts = {}
    for base, _, files in os.walk(root):
        for f in files:
            if "template" in f or f.endswith(".conf"):
                texts[f] = texts.get(f, "") + open(os.path.join(base, f), encoding="utf-8", errors="replace").read()
    text = "".join(texts.values())
    missing = ["%s: %s" % (k, why) for k, why in PROXY_EXPECTED.items() if k not in text]
    left = ["%s: %s" % (k, why) for k, why in PROXY_FORBIDDEN.items() if k in text]
    if "docbuilder" not in text.lower():
        missing.append("/docbuilder refusal (0001, ZS-177)")
    stop = [f for f in PROXY_NGADMIN_TEMPLATES if PROXY_NGADMIN_STOP not in texts.get(f, "")]
    if stop:
        missing.append("/ngadmin/ stop at the proxy (0008) in " + ", ".join(stop))
    admin = sorted(f for f in texts if f.startswith("nginx.conf.web.admin") and "/ngadmin" in texts[f])
    if admin:
        left.append("/ngadmin in the administration port templates: " + ", ".join(admin))
    sso = [f for f in PROXY_SSO_TEMPLATES if "proxy_pass" in texts.get(f, "")]
    if sso:
        left.append("proxy_pass on the client certificate port, which would lead /ngadmin/ to mailboxd: " + ", ".join(sso))
    if missing or left:
        raise Fail("; ".join(["missing " + m for m in missing] + ["still there " + m for m in left]))
    return "the %d expected markers" % (len(PROXY_EXPECTED) + 2)


@suite.test("A6", "securite", "Routes directory owned by root", "zimbra adds an nginx route to a service of its own")
def routes_dir(ctx):
    for mode, owner, path in ctx.contents(proxy_package(ctx)):
        if path.rstrip("/") in ("./etc/zcs-ng/nginx.d", "etc/zcs-ng/nginx.d"):
            if owner != "root/root" or mode[5] == "w" or mode[8] == "w":
                raise Fail("%s %s" % (mode, owner))
            return "%s %s" % (mode, owner)
    raise Fail("routes directory missing from zimbra-proxy")


def package_files(deb):
    """(path, bytes) of each regular file of a package, read from its data stream without unpacking;
    then its maintainer scripts."""
    with subprocess.Popen(["dpkg-deb", "--fsys-tarfile", deb], stdout=subprocess.PIPE) as proc:
        with tarfile.open(fileobj=proc.stdout, mode="r|") as t:
            for m in t:
                if m.isfile() and m.size <= PACKAGE_SCAN_MAX:
                    yield m.name.lstrip("./"), t.extractfile(m).read()
                elif m.isfile() or m.issym():
                    yield m.name.lstrip("./"), b""
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["dpkg-deb", "-e", deb, d], check=True)
        for f in sorted(os.listdir(d)):
            yield "DEBIAN/" + f, open(os.path.join(d, f), "rb").read()


@suite.test("A7", "independance", "The install fetches only from us",
            "a pure fork that depends on upstream; apt key or source taken elsewhere")
def upstream(ctx):
    """docs/fabrication.md, 'Apt repository': install.sh writes our apt source, with the key the archive
    carries (zm-build patch 0005). Nothing of the archive, packages included, fetches from Zimbra."""
    hits = {}
    for base, _, files in os.walk(ctx.root):
        if os.sep + "packages" in base:
            continue
        for f in files:
            p = os.path.join(base, f)
            try:
                text = open(p, encoding="utf-8", errors="strict").read()
            except (UnicodeDecodeError, OSError):
                continue
            for h in UPSTREAM_HOSTS:
                if h in text:
                    hits.setdefault(h, set()).add(os.path.relpath(p, ctx.root))
    shipped, excepted = set(), set()
    for deb in ctx.debs:
        name = os.path.basename(deb).split("_")[0]
        for path, data in package_files(deb):
            shipped.add(path)
            if path.startswith(PACKAGE_SCAN_SKIP):
                continue
            for h in PACKAGE_FETCH_HOSTS:
                if h.encode() in data:
                    if path in UPSTREAM_EXCEPTIONS:
                        excepted.add(path)
                    else:
                        hits.setdefault(h, set()).add("%s:/%s" % (name, path))
    problems = ["%s in %s" % (h, ", ".join(sorted(ps)[:3])) for h, ps in sorted(hits.items())]
    for path in sorted(excepted):
        reason, needs_absent = UPSTREAM_EXCEPTIONS[path]
        if needs_absent in shipped:
            problems.append("%s: the exception no longer holds, /%s is shipped" % (path, needs_absent))
    util = os.path.join(ctx.root, "util", "utilfunc.sh")
    text = open(util, encoding="utf-8", errors="replace").read() if os.path.isfile(util) else ""
    # The keys install.sh gives apt: ours, and Zimbra's for the transitional mirror mode, as this tree has them; ours
    # under its new name too when utilfunc.sh copies it.
    keys = dict(OUR_KEYS, **({NEW_KEY: REPO_KEY} if NEW_KEY in text else {}))
    for key, ref in keys.items():
        p = os.path.join(ctx.root, "util", key)
        if not os.path.isfile(p):
            problems.append("util/%s missing" % key)
        elif os.path.isfile(ref) and open(p, "rb").read() != open(ref, "rb").read():
            problems.append("util/%s differs from %s" % (key, os.path.relpath(ref, os.path.dirname(HERE))))
    if ("zcsngConfigureApt()" not in text and "fluidngConfigureApt()" not in text) or "https://apt.eyona.com" not in text:
        problems.append("util/utilfunc.sh does not set our apt source (fluidngConfigureApt)")
    if problems:
        raise Fail("; ".join(problems))
    return "no Zimbra address; our apt key and source%s" % (
        "; exception checked: " + ", ".join(sorted(excepted)) if excepted else "")


@suite.test("A8", "archive", "Every version carries the same +zcsng<n> suffix",
            "a package with the same version as a Zimbra or zcsplus package: apt does not replace it")
def suffix(ctx):
    """docs/fabrication.md, 'Versions': the suffix makes our package sort after the same version built
    elsewhere. Every package of one build carries the same n (sources/revision-zcsng)."""
    if not ctx.debs:
        raise Fail("no package")
    found, missing = set(), []
    for deb in ctx.debs:
        v = subprocess.run(["dpkg-deb", "-f", deb, "Version"], capture_output=True, text=True).stdout.strip()
        # +zcsng<n> on the zimbra-* and the third parties until the next Zimbra upgrade; +fluidng<n> on what the renaming
        # builds anew. One family per suffix: n is one per family (sources/revision-zcsng, revision-fluidng).
        m = re.search(r"\+(zcsng|fluidng)([0-9]+)$", v)
        if m:
            found.add(m.group(1) + m.group(2))
        else:
            missing.append("%s %s" % (os.path.basename(deb).split("_")[0], v))
    if missing:
        raise Fail("%d package(s) without a suffix: %s" % (len(missing), "; ".join(missing[:5])))
    fams = [re.match(r"[a-z]+", f).group(0) for f in found]
    if len(fams) != len(set(fams)):
        raise Fail("mixed suffixes: +" + ", +".join(sorted(found)))
    return "%d packages in +%s" % (len(ctx.debs), ", +".join(sorted(found)))


def core_markers(ctx, markers):
    """Check (path, present, absent, patch) markers in the files of zimbra-core; returns the problems."""
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith("zimbra-core_")), None)
    if deb is None:
        raise Skip("no zimbra-core in the archive")
    root = ctx.unpack(deb)
    problems = []
    for path, present, absent, patch in markers:
        p = os.path.join(root, path)
        if not os.path.isfile(p):
            problems.append("/%s missing (%s)" % (path, patch))
            continue
        text = open(p, encoding="utf-8", errors="replace").read()
        if present and present not in text:
            problems.append("/%s without %r (%s)" % (path, present, patch))
        if absent and absent in text:
            problems.append("/%s still carries %r (%s)" % (path, absent, patch))
    return problems


@suite.test("A9", "securite", "zimbra-core: the MariaDB passwords off the command lines and the logs",
            "MariaDB password read in ps, in the zmsetup log or in sqlMigration.log; "
            "an archive built without the patches")
def core_passwords(ctx):
    problems = core_markers(ctx, CORE_PASSWORDS)
    if problems:
        raise Fail("; ".join(problems))
    return "%d files as expected (zm-core-utils 0002 to 0004, 0010, 0012, 0014, 0015, 0017 and 0018, zm-db-conf 0001, " \
        "zm-build 0006 and 0007)" % len({m[0] for m in CORE_PASSWORDS})


@suite.test("A10", "archive", "zimbra-core: mysql_upgrade marked after zmmyinit and checked on upgrade",
            "mysql_upgrade run in full at the first upgrade")
def core_mysql_upgrade(ctx):
    problems = core_markers(ctx, CORE_MYSQL_UPGRADE)
    if problems:
        raise Fail("; ".join(problems))
    return "markMysqlUpgraded and the return code of doMysqlUpgrade (zm-build 0006)"


@suite.test("A11", "securite", "zimbra-core: the passwords of the accounts zmsetup creates off the command lines",
            "admin password read in ps during the install; an archive built without the patch")
def core_zmprov(ctx):
    problems = core_markers(ctx, CORE_ZMPROV)
    if problems:
        raise Fail("; ".join(problems))
    return "zmprov ca on the standard input of zmprov (zm-build 0008)"


@suite.test("A12", "securite", "zimbra-core: localconfig values and LDAP passwords off the command lines, "
            "zmsetup log masked",
            "LDAP password read in ps or in the zmsetup log; an archive built without the patches")
def core_localconfig(ctx):
    problems = core_markers(ctx, CORE_LOCALCONFIG)
    prefix, path, member, mark = LOCALCONFIG_JAR
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(prefix)), None)
    if deb is None:
        problems.append("no %s in the archive (zm-mailbox 0029)" % prefix.rstrip("_"))
    else:
        jar = os.path.join(ctx.unpack(deb), path)
        try:
            with zipfile.ZipFile(jar) as z:
                if mark not in z.read(member):
                    problems.append("/%s: %s without the -w option (zm-mailbox 0029)" % (path, member))
        except (OSError, KeyError, zipfile.BadZipFile) as e:
            problems.append("/%s: %s (zm-mailbox 0029)" % (path, e))
    if problems:
        raise Fail("; ".join(problems))
    return "zmsetup.pl, zmldappasswd, the LDAP setup tools and the LocalConfigCLI of zimbrastore.jar " \
        "(zm-build 0009, zm-core-utils 0005 and 0013, zm-ldap-utilities 0001, zm-mailbox 0029)"


@suite.test("A14", "archive", "zimbra-core: neither zmspellctl nor zmapachectl, zmrcd without them, zmsetup without zimbra-apache",
            'a spell service still enabled in LDAP: zmcontrol says "Starting spell...Done." for a spell checker '
            "that is gone, or starts the httpd of a zimbra-httpd left on *:7780, the port of fluid-ng-spell")
def core_spell(ctx):
    problems = core_markers(ctx, CORE_SPELL)
    root = ctx.unpack(next(d for d in ctx.debs if os.path.basename(d).startswith("zimbra-core_")))
    for path, patch in CORE_SPELL_GONE:
        if os.path.lexists(os.path.join(root, path)):
            problems.append("/%s still shipped (%s)" % (path, patch))
    if problems:
        raise Fail("; ".join(problems))
    return "zmspellctl and zmapachectl gone, zmrcd and zmsetup.pl as expected (zm-core-utils 0007, zm-build 0012)"


@suite.test("A15", "securite", "zimbra-core: root neither follows nor runs anything zimbra can write",
            "an archive built without the patches of group E")
def core_e_root(ctx):
    problems = core_markers(ctx, CORE_E_ROOT)
    deb = next(d for d in ctx.debs if os.path.basename(d).startswith("zimbra-core_"))
    root = ctx.unpack(deb)
    for path, patch in CORE_E_GONE:
        if os.path.lexists(os.path.join(root, path)):
            problems.append("/%s still shipped (%s)" % (path, patch))
    postinst = os.path.join(ctx.control(deb), "postinst")
    text = open(postinst, encoding="utf-8", errors="replace").read() if os.path.isfile(postinst) else ""
    for present, absent, patch in CORE_E_POSTINST:
        if present not in text:
            problems.append("postinst without %r (%s)" % (present, patch))
        if absent in text:
            problems.append("postinst still carries %r (%s)" % (absent, patch))
    if problems:
        raise Fail("; ".join(problems))
    marks = CORE_E_ROOT + CORE_E_GONE + CORE_E_POSTINST
    return "%d markers as expected (%s)" % (len(marks), ", ".join(sorted({m[-1] for m in marks})))


@suite.test("A16", "securite", "zimbrastore.jar: the HTML of messages and autodiscover",
            "an archive built without the patches of groups B and D")
def store_bd(ctx):
    prefix, path = STORE_BD_JAR
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(prefix)), None)
    if deb is None:
        raise Fail("no %s in the archive" % prefix.rstrip("_"))
    problems = []
    try:
        with zipfile.ZipFile(os.path.join(ctx.unpack(deb), path)) as z:
            for member, present, absent, patch in STORE_BD:
                try:
                    data = z.read(member)
                except KeyError:
                    problems.append("%s missing (%s)" % (member, patch))
                    continue
                if present is not None and present not in data:
                    problems.append("%s without %r (%s)" % (member, present, patch))
                if absent is not None and absent in data:
                    problems.append("%s still carries %r (%s)" % (member, absent, patch))
    except (OSError, zipfile.BadZipFile) as e:
        raise Fail("/%s: %s" % (path, e))
    if problems:
        raise Fail("; ".join(problems))
    return "%d markers as expected (%s)" % (len(STORE_BD), ", ".join(sorted({m[-1] for m in STORE_BD})))


@suite.test("A17", "securite", "zimbra-mbox-webclient-war: the calendar escapes what the sender of an appointment "
            "wrote", "an archive built without the patches of group A")
def webclient_a(ctx):
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(WEBCLIENT_A_DEB)), None)
    if deb is None:
        raise Fail("no %s in the archive" % WEBCLIENT_A_DEB.rstrip("_"))
    top = ctx.unpack(deb)
    root = os.path.join(top, WEBCLIENT_A_ROOT)

    def text_of(path):
        with open(path, "rb") as f:
            data = f.read()
        if path.endswith(".zgz"):
            data = gzip.decompress(data)
        return data.decode("utf-8", "replace")

    problems, files, listed = [], 0, set()
    for names, spot, escaped, patch in WEBCLIENT_A:
        for name in names:
            listed.add(os.path.join(WEBCLIENT_A_ROOT, name))
            try:
                text = text_of(os.path.join(root, name))
            except (OSError, EOFError, zlib.error) as e:
                problems.append("/%s/%s: %s (%s)" % (WEBCLIENT_A_ROOT, name, e, patch))
                continue
            seen, ok = len(re.findall(spot, text)), len(re.findall(escaped, text))
            if seen == 0:
                problems.append("%s: spot not found (%s)" % (name, patch))
            elif ok != seen:
                problems.append("%s: %d spot(s) of %d not escaped (%s)" % (name, seen - ok, seen, patch))
            files += 1
    # The files above are the minimum. Every other .js and .zgz of the package is read the same way, so that another
    # bundle carrying the same code one day is not left out: each spot found there must be escaped too.
    others, holders = 0, []
    for d, _, names in os.walk(top):
        for fn in sorted(names):
            path = os.path.join(d, fn)
            rel = os.path.relpath(path, top)
            if not fn.endswith((".js", ".zgz")) or rel in listed or os.path.islink(path):
                continue
            try:
                text = text_of(path)
            except (OSError, EOFError, zlib.error) as e:
                problems.append("/%s: %s" % (rel, e))
                continue
            others += 1
            short = os.path.relpath(path, root) if rel.startswith(WEBCLIENT_A_ROOT + "/") else "/" + rel
            for _, spot, escaped, patch in WEBCLIENT_A:
                seen, ok = len(re.findall(spot, text)), len(re.findall(escaped, text))
                if seen:
                    holders.append("%s (%s)" % (short, patch))
                if seen and ok != seen:
                    problems.append("%s: %d spot(s) of %d not escaped (%s)" % (short, seen - ok, seen, patch))
    if problems:
        raise Fail("; ".join(problems))
    return "%d files as expected (%s); %d other .js and .zgz read, %s" % (
        files, ", ".join(sorted({m[-1] for m in WEBCLIENT_A})), others,
        "the spot, escaped, in: " + ", ".join(holders) if holders else "none carries the spot")


@suite.test("A18", "securite", "zimbra-store: the Attach Mail zimlet escapes the sender of the messages it "
            "lists", "an archive built without zm-zimlets 0001")
def store_zimlet_a(ctx):
    prefix, path, member = STORE_ZIMLET_A
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(prefix)), None)
    if deb is None:
        raise Fail("no %s in the archive" % prefix.rstrip("_"))
    try:
        with zipfile.ZipFile(os.path.join(ctx.unpack(deb), path)) as z:
            text = z.read(member).decode("utf-8", "replace")
    except (OSError, KeyError, zipfile.BadZipFile) as e:
        raise Fail("/%s: %s" % (path, e))
    problems = []
    for spot, escaped, patch in STORE_ZIMLET_A_SPOTS:
        seen, ok = len(re.findall(spot, text)), len(re.findall(escaped, text))
        if seen == 0:
            problems.append("%s: spot not found (%s)" % (member, patch))
        elif ok != seen:
            problems.append("%s: %d spot(s) of %d not escaped (%s)" % (member, seen - ok, seen, patch))
    if problems:
        raise Fail("; ".join(problems))
    return "%s of /%s as expected (%s)" % (member, path, ", ".join(sorted({m[-1] for m in STORE_ZIMLET_A_SPOTS})))


@suite.test("A19", "securite", "zimbrastore.jar: delivered calendar mail acts only within the limits of its "
            "From", "an archive built without patches 0060 to 0062")
def store_c(ctx):
    prefix, path = STORE_BD_JAR
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(prefix)), None)
    if deb is None:
        raise Fail("no %s in the archive" % prefix.rstrip("_"))
    problems = []
    try:
        with zipfile.ZipFile(os.path.join(ctx.unpack(deb), path)) as z:
            for member, present, absent, patch in STORE_C:
                try:
                    data = z.read(member)
                except KeyError:
                    problems.append("%s missing (%s)" % (member, patch))
                    continue
                if present is not None and present not in data:
                    problems.append("%s without %r (%s)" % (member, present, patch))
                if absent is not None and absent in data:
                    problems.append("%s still carries %r (%s)" % (member, absent, patch))
    except (OSError, zipfile.BadZipFile) as e:
        raise Fail("/%s: %s" % (path, e))
    if problems:
        raise Fail("; ".join(problems))
    return "%d markers as expected (%s)" % (len(STORE_C), ", ".join(sorted({m[-1] for m in STORE_C})))


@suite.test("A20", "securite", "zimbrastore.jar: the five fixes that need an account (SMTP and "
            "LDAP injection, quota, delegated draft, MTA authentication port)",
            "an archive built without patches 0080 to 0084")
def store_c2(ctx):
    prefix, path = STORE_BD_JAR
    deb = next((d for d in ctx.debs if os.path.basename(d).startswith(prefix)), None)
    if deb is None:
        raise Fail("no %s in the archive" % prefix.rstrip("_"))
    problems = []
    try:
        with zipfile.ZipFile(os.path.join(ctx.unpack(deb), path)) as z:
            for member, present, absent, patch in STORE_C2:
                try:
                    data = z.read(member)
                except KeyError:
                    problems.append("%s missing (%s)" % (member, patch))
                    continue
                if present is not None and present not in data:
                    problems.append("%s without %r (%s)" % (member, present, patch))
                if absent is not None and absent in data:
                    problems.append("%s still carries %r (%s)" % (member, absent, patch))
    except (OSError, zipfile.BadZipFile) as e:
        raise Fail("/%s: %s" % (path, e))
    if problems:
        raise Fail("; ".join(problems))
    return "%d markers as expected (%s)" % (len(STORE_C2), ", ".join(sorted({m[-1] for m in STORE_C2})))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("archive")
    ap.add_argument("--sha256", help="expected checksum")
    ap.add_argument("--rapport", help="JSON report")
    ap.add_argument("--groupes", help="groups or ids to run, comma-separated")
    args = ap.parse_args()
    if not shutil.which("dpkg-deb"):
        fatal("dpkg-deb missing: run on Debian or Ubuntu")
    ctx = Context(args)
    print("archive %s\n" % os.path.basename(args.archive))
    try:
        suite.run(ctx, set(args.groupes.split(",")) if args.groupes else None)
    finally:
        ctx.cleanup()
    return suite.report(args.rapport, {"archive": os.path.basename(args.archive)})


if __name__ == "__main__":
    sys.exit(main())
