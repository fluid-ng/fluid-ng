#!/bin/bash
# bench for outils/sources-donnees-reseaux.sh (placed at /tmp/sdr.sh) on a test server, as root, with a mail domain of the server as argument: one real read (two planted sources), then five reads that fail, each through a fake su or python3 first in the PATH; expected: codes 0, 2, 2, 2, 2, 7
S=/tmp/sdr.sh
D=${1:?usage: $0 server-mail-domain}
fake() { mkdir -p /tmp/faux; rm -f /tmp/faux/*; }
echo "== planting"
cat > /tmp/plant2.zm <<PL
ca n4essai@$D PlantEssai-4b8e1d07
cds n4essai@$D caldav n4-caldav-local zimbraDataSourceEnabled TRUE zimbraDataSourceHost 127.0.0.1 zimbraDataSourcePort 80 zimbraDataSourceConnectionType cleartext zimbraDataSourceUsername u zimbraDataSourcePassword pw zimbraDataSourceFolderId 1
cds n4essai@$D imap n4-imap-smtp zimbraDataSourceEnabled TRUE zimbraDataSourceHost 192.0.2.10 zimbraDataSourcePort 993 zimbraDataSourceConnectionType ssl zimbraDataSourceUsername u zimbraDataSourcePassword pw zimbraDataSourceFolderId 1 zimbraDataSourceSmtpEnabled TRUE zimbraDataSourceSmtpHost 192.168.1.5 zimbraDataSourceSmtpPort 25 zimbraDataSourceSmtpConnectionType cleartext zimbraDataSourceSmtpAuthRequired FALSE
PL
chmod 644 /tmp/plant2.zm
su - zimbra -c 'zmprov -l -f /tmp/plant2.zm' > /dev/null 2>&1
echo "== real read"; bash $S; echo "code $?"
echo "== mutant 1: zmprov -f returns nothing, code 0"
fake; cat > /tmp/faux/su <<'FK'
#!/bin/bash
case "$*" in *"-f "*) exit 0;; esac
exec /usr/bin/su "$@"
FK
chmod +x /tmp/faux/su; PATH=/tmp/faux:$PATH bash $S; echo "code $?"
echo "== mutant 2: zmprov -f stops halfway (code 1)"
fake; cat > /tmp/faux/su <<'FK'
#!/bin/bash
case "$*" in *"-f "*) /usr/bin/su "$@" | head -n 6; exit 1;; esac
exec /usr/bin/su "$@"
FK
chmod +x /tmp/faux/su; PATH=/tmp/faux:$PATH bash $S; echo "code $?"
echo "== mutant 3: zmprov -f returns part of it, code 0"
fake; cat > /tmp/faux/su <<'FK'
#!/bin/bash
case "$*" in *"-f "*) /usr/bin/su "$@" | head -n 6; exit 0;; esac
exec /usr/bin/su "$@"
FK
chmod +x /tmp/faux/su; PATH=/tmp/faux:$PATH bash $S; echo "code $?"
echo "== mutant 4: blacklist read empty"
fake; cat > /tmp/faux/su <<'FK'
#!/bin/bash
case "$*" in *"zmlocalconfig -m nokey zimbra_data_source_target_blacklist"*) exit 0;; esac
exec /usr/bin/su "$@"
FK
chmod +x /tmp/faux/su; PATH=/tmp/faux:$PATH bash $S; echo "code $?"
echo "== mutant 5: python fails"
fake; printf '#!/bin/bash\nexit 7\n' > /tmp/faux/python3; chmod +x /tmp/faux/python3; PATH=/tmp/faux:$PATH bash $S; echo "code $?"
echo "== cleanup"; echo Y | su - zimbra -c "zmprov -l da n4essai@$D" > /dev/null 2>&1; rm -rf /tmp/faux /tmp/plant2.zm
bash $S | tail -1; echo "code $?"
