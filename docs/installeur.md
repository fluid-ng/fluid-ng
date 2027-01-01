# Fluid-NG installer

Zimbra no longer publishes a FOSS installer for 10.x. We build the archive from the sources
(`outils/conteneur/`), and `installeur/fluid-ng-installer` installs it without interaction on a single
server, then applies the settings that the archive does not apply.

## Requirements

- Ubuntu 22.04 or 24.04, amd64, at least 8 GB of memory: `check` requires 7,500 MB, a threshold that `MIN_RAM_MB`
  changes.
- `hostname -f` returns the full name of the server, and that name resolves (DNS or `/etc/hosts`) to an
  address held by the machine, outside the loopback. On a machine without Zimbra, the hosts file need not hold the
  line « address name » that `install.sh` wants: the installation writes it ("The hosts file"). On an installed
  server with the webmail in `MODULES`, the name must lead to no loopback address other than 127.0.0.1: the
  `127.0.1.1 <name>` line that Ubuntu writes in `/etc/hosts` is refused by `check`. The webmail calls Zimbra by that name,
  through the machine's proxy: it would arrive from 127.0.1.1, which is not among the proxy's trusted peers, and
  Zimbra would see that address for all of its users. Without the webmail, `check` reports it with an alert.
- A single server: an already installed Zimbra whose directory holds several servers is refused ("A single
  server", under "Upgrading an installation").
- The archive. Since the GA 150a it comes with the installer: `fluid-ng-ga159-ubuntu<22|24>-amd64.tgz`, extracted to a
  folder that holds the installer, `install.sh`, `packages/` and `util/` side by side (see "Usage"). Its checksum is the
  one of the file you download, in `https://apt.eyona.com/SHA256SUMS`. The older way still works: the archive
  `zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz`, named by `ARCHIVE`, with its SHA-256 in `ARCHIVE_SHA256`.
- Ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 and 7071 free.
- For the Classic spell checker, the `fluid-ng-spell` module. Its package is installed once Zimbra is in
  place, after `install`, since it depends on `zimbra-proxy` and `zimbra-store`. It is then named in `MODULES`,
  and `configure` is run. zimbra-spell is no longer in the archive (zm-build 0010): without `fluid-ng-spell`, Classic
  has no spell checker, and `check` says so. The installer installs no module package; the Ansible role installs
  `fluid-ng-spell` by default.
- For attachment indexing and preview without OnlyOffice, the `fluid-ng-convert` module, named in `MODULES` like
  the spell checker. It takes LibreOffice (writer, calc, impress, math), poppler-utils and poppler-data from Ubuntu's
  archive, which Ubuntu's security team keeps up to date: the server must reach it, or a mirror. `APT_REPOSITORY` does not
  touch Ubuntu's sources. Without it in `MODULES`, `check` says so, except with `CONVERT=no`. Its service is
  limited to 2 GB of memory: below `MIN_RAM_MB` plus 2,048 MB, `check` says so with an alert, without refusing. The Ansible
  role installs it by default.

## Before the installation: ports, screens, answers file

- **Ports**: ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 and 7071 must be free (a fresh server has them free).
- **Screens**: the installer uses `whiptail`. If it says it is missing: `apt-get install -y whiptail`, then run `./fluid-ng-installer` again.
- **Answers file**: if an earlier try left `/root/fluid-ng.conf`, the first screen asks "Resume" or "Start again".

## Usage

From the archive (the GA 150a and after): download it, check its checksum, extract it somewhere apt can read (under
`/opt`, not under `/root`: apt reads the packages as `_apt`; and not under `/var/tmp`, which anyone can write and which is cleaned after 30 days), and run the installer from the folder.

```sh
tar xzf fluid-ng-ga159-ubuntu24-amd64.tgz -C /opt && cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer init                                 # two questions, writes /root/fluid-ng.conf
./fluid-ng-installer check                                # changes nothing
./fluid-ng-installer install                              # about 40 minutes
./fluid-ng-installer status
```

There is no `ARCHIVE` and no `ARCHIVE_SHA256` to give: the folder is the archive. `MANIFEST.sha256`, written when the archive
was made, lists the SHA-256 of every file of the folder: `check`, `install`, `prepare-upgrade` and `upgrade` verify it, and
refuse a folder where a file differs or is missing, or where a file is not in the manifest (`install.sh` installs every `packages/*.deb`, listed or not). Run as root, the installer also refuses a folder that someone else could have made or can still change: every file and directory in it must belong to root and not be writable by the group or the others, and so must every directory above it unless it is sticky. Extract the archive as root, under `/opt`. Its own checksum stands for `ARCHIVE_SHA256` where the installer
compares the archive prepared with the archive upgraded. `FLUID_NG_ARCHIVE` names the Zimbra archive it was made from. To
upgrade to a newer GA, extract its archive and run the installer of that folder: it is the installer of that GA.

From a repository checkout (a `.tgz` named by `ARCHIVE`, as before):

```sh
cp installeur/fluid-ng.conf.example /root/fluid-ng.conf    # then fill it in, with ARCHIVE and ARCHIVE_SHA256
installeur/fluid-ng-installer check   /root/fluid-ng.conf   # changes nothing
installeur/fluid-ng-installer install /root/fluid-ng.conf   # about 40 minutes
installeur/fluid-ng-installer status  /root/fluid-ng.conf
```

A module (`fluid-ng-admin`, `fluid-ng-eas`, `fluid-ng-spell`, `fluid-ng-convert`, `fluid-ng-gateway`, `fluid-ng-front`) is installed after `install`: its package through
apt, without its Recommends (`apt-get install --no-install-recommends <module>`, "Recommends of the modules"), then its
name in `MODULES`, then `configure`. `check` refuses a module in `MODULES` whose package is not
installed. The Ansible role, for its part, installs that package at its `configure` step, after its `check`: it names those modules to
the installer (`FLUID_NG_MODULES_TO_INSTALL`), whose `check` reports them instead of refusing them, and still runs their
checks (those of the webmail). Before installing them, `configure` waits for Zimbra to answer, through the login page via the proxy,
for three minutes at most: the webmail installation checks that Zimbra answers it, and mailboxd may still be
starting.

In this document, "the console" is the `fluid-ng-admin` module, served on the proxy's administration port (9071).
Zimbra's own, on 7071, is called "Zimbra's administration console". The firewall opens both ports
together to `ADMIN_NETWORKS`; `OPEN_CONSOLE` opens 9071 alone to the whole network ("Console open to the network").

To move to the next GA, see "Upgrading an installation": `full-upgrade`, then `reopen`. The Ansible role
`fluid_ng` ([installeur/ansible/README.md](../installeur/ansible/README.md)) runs the same commands, with the upgrade in
three steps (`prepare-upgrade`, `upgrade`, `reopen`).

The answers file is read as data (`KEY=value`, known keys only): it
is never executed. Every command can be replayed. What is already in place is left as it is, and
`configure` is enough to change a setting afterwards.

The services' passwords are generated on the spot, and Zimbra's answers file that
contains them is erased after the installation: Zimbra keeps what it needs in its
`localconfig`. The administrator's password stays in `/root/fluid-ng-installer/admin-password`
(0600). Nothing secret goes to the screen or to `/var/log/fluid-ng-installer.log`.

## Screens

Run without an argument, in a terminal, the installer asks its questions on screens (whiptail) instead of in the
command line, and runs `check`, `install`, the module packages, `configure` and `status` itself. It is the same
installer: every screen ends in the answers file, and every command stays available.

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64 && ./fluid-ng-installer     # as root, in a terminal of 80 x 24 or more
```

The screens, in order:

1. **Answers file.** If `/root/fluid-ng.conf` exists, resume with its values or start again (the old file is kept
   as a copy; nothing is changed before the installation starts).
2. **Check of the machine.** Runs `check` on the answers file (its apt source, `IP`, `MIN_RAM_MB`... included, but not
   `MODULES`: their packages are not installed yet) and shows what it says. If the file is started again, the check
   judges the machine with the defaults only. A refusal can be retried after fixing it by hand.
3. **Name of the server and mail domain.** It warns when the name leads to no address, in the hosts file nor in the DNS.
4. **Modules.** The modules to install (`fluid-ng-front`, `-admin` and `-2fa` ticked), with their dependencies.
5. **Summary**, with what the installation writes in the hosts file when it has to ("The hosts file"), then **Installation** with a progress bar: `install`, the packages of the modules, `configure`,
   `status`. On a failure, the screen says the command to run again.

No question about the firewall nor the networks: the screens write `FIREWALL=yes` (Zimbra's internal ports closed to the
network) and `OPEN_CONSOLE=ngadmin` (the console of fluid-ng answers everyone), and leave Zimbra's old console (7071) closed
to the network ("Console open to the network", "Opening Zimbra's old console"). A value already in the file wins.

The answers file is written as a copy, read back by the installer's own reader, then moved into place in one step
(`/root/fluid-ng.conf.before-<date>` keeps the previous one). Only the keys of the screens change; comments, order
and every other line stay. If the installation is cut after Zimbra and before its modules, running the installer
again offers to continue with the modules of the file.

Without a terminal (a pipe, an Ansible task), the installer prints the usage: the commands above are unchanged. The
screens refuse, with a message that says what to do, when `whiptail` is missing, the terminal is smaller than 80 x 24 or
`TERM` is `dumb` or unknown, or the installer is not run from the folder of the archive (code 2), and when it is not run as root (code 1). The screens
speak English, or French when the locale is French (UTF-8); the French texts are the file
`fluid-ng-installer.fr`, read as data and checked against `MANIFEST.sha256` like the rest of the folder.

## Events

A program that follows the installer (the new screens) reads its events instead of reading its log. With
`FLUIDNG_INSTALLER_EVENTS=<file>` in the environment, every command adds one line of JSON per event to that file (JSON Lines, UTF-8,
created with mode 600, appended to, one write per line) and changes nothing else. The installer runs as root and appends to that file, so
it refuses (once, with a line in its log and its output, and no event is written) a file that is a symbolic link, is not a regular file of the user
running the installer, or has a mode over 600: give a path in a directory where only root writes (not `/tmp`), or let the installer create the file; without the variable, nothing is written and the output
is the same. A field or an event that a reader does not know is ignored; an identifier that is documented here is never removed.

| Field | Where | Meaning |
|---|---|---|
| `v` | all | `1` |
| `t` | all | the time, RFC 3339, UTC |
| `ev` | all | `step`, `note`, `done` or `fail` |
| `step`, `state` | `step` | the step and its state: `start`, `ok`, `skip` or `fail` (`hosts` and `zimbra` are `skip` when Zimbra is already there); `n` and `of` (rank and total) when known |
| `step`, `reason`, `reason_en`, `hint_en`, `detail`, `resume`, `log` | `fail` | the step it happened in; a stable code; its English sentence; the gesture to make; the last lines of the log; `true` when running the installer again takes up; the log file |
| `urls`, `admin`, `password_file`, `old_console_closed`, `log` | `done` | `{"webmail": …, "console": …}`; the administrator's address as the installer takes it (`ADMIN` of the answers file, or `admin@<domain>`); the file of the administrator's password (never its content); `true` when 7071 is closed to the network; the log |

**Steps**, in order (`fluid-ng-installer plan <answers file>` prints them as JSON with a weight in seconds): `check`, `hosts` (the write of the
hosts file, "The hosts file"), `zimbra` (install.sh), `modules` (the apt step, `fluid-ng-installer apt-modules <answers file> <packages…>`),
`configure`, `status`. `done` is written by `status` when nothing is at fault. `fluid-ng-installer hosts-plan <answers file>` says
before installing what will be written in the hosts file (nothing changes).

**Reasons** of a failure: `not_root`, `system_unsupported`, `hostname`, `dns`, `hosts_loopback`, `hosts_refused`, `hosts_loopback_first`,
`memory`, `archive`, `ports_busy`, `nft_missing`, `python3_missing`, `no_perl`, `no_syslog`, `opt_symlink`, `disk`, `zimbra_user`,
`installsh_failed` (a failure line of zmsetup), `installsh_stopped` (install.sh stopped by itself), `repo_unsigned` (the repository is not signed by the key of the archive), `package_missing`, `apt_busy`, `disk_full`, `repo_403`, `repo_429`, `repo_<code>` (any other 4xx, `repo_404` for one), `repo_5xx`,
`repo_unreachable`, `status_faults`; `error` for any other. The French texts belong to the program, by step and by reason; the
installer sends the identifiers and the English text.

## The screens program

`fluid-ng-installer`, with no argument, in a terminal, on a machine without Zimbra, starts the program `fluid-ng-installer-screens` of the
folder when there is one that can be trusted, and the whiptail screens otherwise. It runs
`fluid-ng-installer-screens --installer <this installer> --answers <the answers file>`. It is trusted when it is a regular file (no link)
of the user running the installer, not writable by group or others, executable, listed in `MANIFEST.sha256` with its sum, and when
`--selftest` returns 0 within ten seconds. When one of these fails, the reason goes to the installer's log and the whiptail screens
start. `FLUIDNG_INSTALLER_SCREENS=whiptail` keeps the whiptail screens. The program calls the installer's own commands (`check`,
`hosts-plan`, `plan`, `install`, `apt-modules`, `configure`, `status`) and reads their events ("Events"); it needs neither whiptail nor the
terminal checks of the whiptail screens, and on a machine that has Zimbra the whiptail screens stay the way to resume.

## The mail filter's system accounts

The filter has three system accounts: the one a message reported as spam goes to for training (`zimbraSpamIsSpamAccount`), the one for
a message reported as not spam (`zimbraSpamIsNotSpamAccount`), and the antivirus quarantine. The installer
names them in the mail domain in the answers it gives to Zimbra's setup (`spam.<random>@<domain>`, `ham.<random>@<domain>`,
`virus-quarantine.<random>@<domain>`). `configure` checks the three settings: one that names an account that exists is left alone; one that is
empty, or names an account that does not exist, gets a new account in the mail domain, made as a system account, hidden in the address book,
with no quota (thirty days of life for the quarantine), and is pointed at it; mailboxd's cache of the global configuration is then flushed.
The mail filter reads the settings at its next configuration pass. A new quarantine account makes Zimbra's configuration daemon
restart the antivirus, amavis and the MTA: `configure` waits for that restart, three minutes at most, before it ends.

## Settings applied

| Setting | Value | Why |
|---|---|---|
| `PROXYMODE` | `redirect` | port 80 redirects to 443, instead of being closed |
| `zimbraMailTrustedIP` (server) | the server's address, 127.0.0.1 | mailboxd trusts `X-Forwarded-For` only from the local proxy. Without this setting, the audit logs show the proxy's address, not the client's |
| `zimbraPublicServiceHostname`, `-Port 443`, `-Protocol https` (domain) | the server's name | Autodiscover and the links announce the proxy, not mailboxd on 8443 |
| trusted peers for `X-Forwarded-For` | this server, then `TRUSTED_PROXIES` | see below |
| firewall | `FIREWALL`: `yes`, `no` or `external`, with no default value; with `yes`, 7071 and 9071 open to `ADMIN_NETWORKS`, and 9071 to everyone with `OPEN_CONSOLE`; with `external` and the MCP gateway, only 7073 closed on the machine | see "Firewall" and "Console open to the network" |
| administrators' second factor | `ADMIN_SECOND_FACTOR`: `no` (default) or `yes` | `no`: required of no one and offered to no one; the accounts get Zimbra's account lockout instead ("Account lockout of the administrators"), and lose the wrong-password threshold of 0 that an earlier `configure` gave them; `yes`: required of every administrator ("Second factor for administrators") |
| `zimbraPrefCalendarFirstDayOfWeek` (class of service `default`) | `FIRST_DAY_OF_WEEK`, `1` (Monday) by default | at the first installation only: an upgrade, `configure` or a replayed `install` leave an existing class as the operator set it |
| `zimbraVersionCheckInterval` (global) | `0` | no version check: the server does not call zimbra.com |
| `zimbraReverseProxyResponseHeaders` (global configuration) | `Strict-Transport-Security: max-age=31536000`, the other headers already set kept | only if the certificate is recognised by the system (`HSTS=auto`): otherwise, the browser would then refuse any certificate exception. The attribute is allowed only on the domain or the global configuration, never on the server; the header applies to the whole proxy of the host, inherited by each domain without a value of its own |
| `zimbraReverseProxySSLECDHCurve` (global) | `auto` (before: `prime256v1`) | without FIPS mode, OpenSSL offers the hybrid X25519MLKEM768 exchange; the proxy is rewritten and reloaded. Under a marker: see "The TLS settings and their marker" |
| `zimbraReverseProxySSLCiphers` (global) | Zimbra's list, then `:!ARIA:!CAMELLIA` | ARIA and CAMELLIA excluded from the proxy. Under a marker |
| `zimbraMtaSmtpdTlsProtocols`, `zimbraMtaSmtpdTlsMandatoryProtocols`, `zimbraMtaSmtpTlsProtocols` (global) | `!SSLv2, !SSLv3, !TLSv1, !TLSv1.1` (before: `!SSLv2, !SSLv3`) | TLS 1.0 and 1.1 stay closed on Postfix. Under a marker, each with its own |
| `zimbraMtaSmtpdTlsExcludeCiphers` (global) | `ARIA, CAMELLIA` (before: empty; GA 131 and 132 set `aNULL, ARIA, CAMELLIA`) | neither ARIA nor CAMELLIA on Postfix. Anonymous suites (`aNULL`) are still offered on port 25: a server's MX hosts still propose them to its correspondents. Under two markers: see "The TLS settings and their marker" |
| `tls_eecdh_auto_curves`, `tls_ffdhe_auto_groups` (Postfix `main.cf`) | empty | Postfix takes OpenSSL's lists, with the hybrid exchange. No marker: see below |
| `zimbraReverseProxyAdminEnabled` (server) | `TRUE`, when `MODULES` names `fluid-ng-admin` | the console goes through the proxy's administration port (9071); see "Module routes" |
| modules | `MODULES` | `/usr/sbin/<module>-config install` for each; the console (`fluid-ng-admin`) first, whatever the order of `MODULES`: its package creates the `fluid-ng-admin` group. Two installations need it to open a socket to the console: `fluid-ng-eas-config install`, the socket of EAS's console, and `fluid-ng-front-config install`, the webmail's health socket (`fluid-ng-front-health.socket`). `configure` replays each module's installation at every pass: a console added later to `MODULES` has its two sockets at the next `configure`. `fluid-ng-convert` comes right after the console, before the webmail that calls it, then `fluid-ng-gateway`, whose socket the webmail takes at its installation (see "fluid-ng-gateway, the MCP gateway"); the others in the order of `MODULES`. The answers file is not rewritten |
| `zimbraFeatureTwoFactorAuthAvailable`, `zimbraFeatureTwoFactorAuthRequired`, `zimbraPasswordLockoutEnabled` ; `zimbraPasswordLockoutMaxFailures` ; `zimbraTwoFactorAuthLockoutMaxFailures` (each administration account) | `TRUE` ; `0` ; `10`, with `fluid-ng-2fa` | global, domain or delegated, system accounts excluded; at every pass, after the modules. See "Second factor for administrators" and "Locking on the second factor" |
| `zimbraWebClientLoginURL`, `zimbraWebClientLogoutURL` (global) | `/ng/` when `MODULES` names `fluid-ng-front`, set after the modules; emptied when it leaves | the webmail is the login page, and opens Classic for whoever chooses it. Only the web client reads them. A value set by the administrator, neither empty nor `/ng/`, is left, with an ALERT. mailboxd restarts once after them, the pass's single restart: Classic's login page takes them at its startup. See [fluid-ng-front.md](fluid-ng-front.md), "Login page" |
| `/etc/fluid-ng/nginx.d/fluid-ng-console.global.conf`, `fluid-ng-console.admin.conf` | when `MODULES` names `fluid-ng-admin`; removed otherwise | the rate of 9071 limited per client address, at the proxy. See "Console rate limit" |
| apt source, key, pin | `APT_REPOSITORY`, `APT_URI`; `APT_KEY` for tests | see "Apt repository" |

### The TLS settings and their marker

The six attributes of the table (`zimbraReverseProxySSLECDHCurve`, `zimbraReverseProxySSLCiphers`, the three Postfix
protocol lists, `zimbraMtaSmtpdTlsExcludeCiphers`) are set **once**, at `configure`, under one marker per
attribute: a key of zimbra's local configuration, `zcsng_kex_<name>_done`, which stays with that Zimbra.
- **Without a marker**, the attribute is set only if it still has the value Zimbra 10.1.21 had before (the "before" column of the
  table; for the proxy's list, Zimbra's list, read identical on two new machines). Any other value,
  whatever its origin, is kept, and a "kept as it is" line says so. The marker is set in every
  case: at the next pass, the attribute is no longer looked at.
- **Keeping your own value**: set it before the first `configure` of GA 131. A value equal to Zimbra's
  is taken for it, even if set by hand.
- **Setting it again**: remove the marker (`zmlocalconfig -u zcsng_kex_<name>_done`, as zimbra), then replay
  `configure`. The same path applies to a list changed after GA 131: the change needs a new marker, and
  the value before is the one GA 131 set.
- **Postfix's exclusions have two markers** (`mta_exclude` and `mta_exclude_2`, GA 134). A server that comes from GA 128
  receives `ARIA, CAMELLIA` in one go. A server already on GA 131 or 132 carries the first marker and the value
  `aNULL, ARIA, CAMELLIA`: the second marker replaces **only that value**. Any other value set by the
  administrator is kept, and "kept as it is" says so. There are therefore seven markers in all. Anonymous suites
  come back on port 25; 587 and IMAP do not change (proved on the copy: port 25 offers anonymous suites, ports 465, 587 and 993 none).
- An attribute that cannot be read is left, reported, and receives no marker: the next `configure` looks at it
  again.
- The proxy is rewritten and reloaded in the same `configure` (`zmproxyconfgen`, `nginx -t`, `zmproxyctl reload`) when
  the curve or its list of suites changes. If one of these commands fails, the markers stay set and a replayed
  `configure` does not redo the rewrite, as for HSTS and the administration port.
- The two `main.cf` keys have **no marker**: `configure` empties them again at every pass as long as `main.cf`
  gives them no value. To keep another one, give it a value (`postconf -e`); Postfix is reloaded when
  a key has been set.
- These settings are therefore **not** among those that "What is kept" says `configure` puts back: once marked, they are no
  longer looked at.

## Apt repository

The packages that are not in the archive (OpenSSL, nginx, OpenLDAP, Postfix, MariaDB, OpenJDK…)
come from an apt repository. `install.sh` sets up its source, with the key that the archive carries in `util/`
(function `zcsngConfigureApt`, zm-build patch 0005). There is no longer a key server, no
`repo.zimbra.com` or `files.zimbra.com`. `APT_REPOSITORY` chooses the repository:

| `APT_REPOSITORY` | Source | Key | Pin |
|---|---|---|---|
| `fluid-ng` | our repository, `APT_URI` (`https://apt.eyona.com` by default), component `main` | ours (`fluid-ng-apt.asc`) | priority 1001 on the repository's host |
| `zimbra-mirror` (not the default: our repository `fluid-ng` is) | Zimbra's FOSS repositories (`87`, `1000`, `1010`) served by a mirror, `APT_URI` (required, no default address; ours is `https://miroir.eyona.com/apt-zimbra`) | Zimbra's (`zimbra-apt.asc`), pinned | none, and any existing one is removed |
| `no` | nothing is touched, the administrator manages apt themselves | | |

The source is a deb822 file, `/etc/apt/sources.list.d/fluid-ng.sources`, and the key is copied
to `/etc/apt/keyrings/`. Apt trusts it only for that source (`Signed-By`). Zimbra's sources
(`zimbra.list`, `zimbra.sources`, `zimbra-onlyoffice.*`) are removed, as is
`/etc/apt/trusted.gpg.d/zimbra.gpg`, which apt trusted for all sources. The pin is explained
in [fabrication.md](fabrication.md), "Versions".

**The names of before GA 152, removed in the same run.** Up to GA 151, the source, the pin and the key were
`zcs-ng.sources`, `preferences.d/zcs-ng` and `keyrings/zcs-ng-apt.asc`. `zcsngConfigureApt` now writes the new ones and
removes the old ones in the same run, so that there are never two sources for our address: apt refuses two
sources of the same address with different `Signed-By` ("Conflicting values set for option Signed-By"),
and then reads none at all. A second run writes nothing. The archive carries the key under both names,
`util/fluid-ng-apt.asc` and `util/zcs-ng-apt.asc`, which the installers of GA 150 and 151 read; the function
and the installer read the new one first. A zimbra-core of before still writes the old names: before running its
function, the installer removes the new names, and says so ("apt repository: … removed, the function of
this zimbra-core writes the names of before").

**Other Zimbra or zcsplus sources, refused from `check` onwards.** The installer removes only those files, and,
on the zcsplus route, `sources.list.d/zcsplus*`, which `prepare-upgrade` sets aside. A line that names a host in
`zimbra.com` or `zcsplus.com` anywhere else would stay, next to our source:
- in `sources.list` or another `*.list`: the `deb` and `deb-src` lines;
- in a `*.sources`: an entry that is not disabled (`Enabled: no`).

`check` therefore refuses it, and `prepare-upgrade` with it, quoting the file, the line and its text. It must be
commented out or removed by hand beforehand. Comments do not count, nor does a mirror that carries that name in its
path.

**`APT_KEY`, the test key: for tests, never in production.** A test repository is signed by the test subkey
(`4BEB F761…`, [fabrication.md](fabrication.md), "Test subkey"), which the delivered key does not know: a
server installed with the archive's key refuses that repository. `APT_KEY=<file>` gives another copy of our key,
which carries that subkey (`outils/depot/essais/fluid-ng-apt-essai.asc`). It takes the place of the delivered key everywhere
one is written:

- in the extracted archive, `util/fluid-ng-apt.asc` and `util/zcs-ng-apt.asc`, each one present, which
  `install.sh` reads, at installation as at upgrade.
  The archive itself, verified by its checksum, is not touched;
- with the archive as a folder (no `ARCHIVE`), `MANIFEST.sha256` checks every file of the folder, the key included: the folder
  is not touched either. `install.sh` then runs from a copy of its tree made of links to the folder's files, but for the two
  key files, which are the test key's. The check of the folder stays whole; the copy is removed with the work directory, never
  the folder's files;
- for `zcsngConfigureApt`, which the installer runs at `configure` and before an upgrade;
- on the office machine, in place of the embedded key.

Without it, each upgrade would put back the new archive's key, and `apt-get update` would immediately refuse the
test repository. The file must belong to root, be neither a link nor writable by others, and be in ASCII armour. It must carry
only one primary key, ours (`32FD EA8E…`). A subkey that our primary key has not signed means nothing to
apt: the option can only add subkeys of our key, never put another key in its place. It goes
only with `APT_REPOSITORY=fluid-ng`. An installer of before GA 152 (150 or 151) replaces only
`util/zcs-ng-apt.asc`: with an archive of GA 152 on, whose function reads `util/fluid-ng-apt.asc` first, the
test key is not read, and apt refuses the test repository. `check`, `install` and `status` name it: "apt repository: test key APT_KEY=…".

**The delivered key, named by `check`.** Without `APT_KEY`, and with `APT_REPOSITORY=fluid-ng`, `check` reads in `ARCHIVE` the
key that the archive delivers, `util/fluid-ng-apt.asc` (`util/zcs-ng-apt.asc` in an archive of before GA 152),
the one `install.sh` will write for apt. It names it by its fingerprints:
"apt repository: key delivered by the archive (util/fluid-ng-apt.asc): primary …; subkeys …". The administrator
compares them with the published fingerprints before going further. `check` also compares it, in full, with the one the
installer carries (the copy in `outils/depot/zcs-ng-apt.asc`):
- a primary key other than ours (`32FD EA8E…`) gives an `ALERT`, as does an archive without that file;
- with ours, an extra subkey gives an `ALERT` that names it: apt would trust, for our source, what it
  signs. That is the case of the test subkey (`4BEB F761…`), reserved for test machines by `APT_KEY`;
- a missing subkey also gives an `ALERT` that names it: apt would refuse what it signs. After a key
  change, an installer older than the archive says so this way.

`check` does not refuse for all that. Without a readable `ARCHIVE`, on an already installed server, it says that the delivered key was not
read.

Tests: `installeur/essais/cle-essai.sh` (the refusals, the three places, the upgrade, the delivered key), and step 14 of
`outils/depot/essais/apt.sh` (a real apt, the real `zcsngConfigureApt`, a repository signed by a second subkey).

After an `apt-get update`, the source must be in service (`apt-cache policy`), and apt must have reported
nothing about it. When a signature fails, apt keeps the previous indexes and
contents itself with a warning. `check` requests the repository's index before the half hour of `install.sh`.
`configure` applies the same function, taken from the copy that `zimbra-core` installs
(`/opt/zimbra/libexec/installer/util/`). It rewrites nothing when everything is in place. With a
`zimbra-core` that does not carry it (GA.1 to GA.3), `configure` reports it and leaves apt as it is.

After the installation, `sudo python3 -I essais/apt.py` checks all this in 9 points: the source, the key,
nothing left of Zimbra, the pin, `apt-get update`, the source in service, the priorities of our packages,
`apt-get -s dist-upgrade`, and the GA's packages held at their version ([fabrication.md](fabrication.md),
"Checking an installation"). On the office machine (`ROLE=office`), which has no `zimbra-*` package, point 9
has no GA to hold and passes.

### GA packages: held at their version

Our repository also carries the archive's packages (`zimbra-core`, `zimbra-store`, the jars…), and pin 1001 makes
its version apt's candidate. When it has the next GA, an `apt upgrade` run by hand would install it outside
`install.sh`, without zmsetup. Zimbra's mirror, in `zimbra-mirror` mode, can also carry a package of the same name
higher than ours.

The installer therefore holds each package of the installed archive at its version:
- **The list**: `/root/fluid-ng-installer/ga-paquets` (0600), one package and its version per line. These are the archive's
  packages installed at the archive's version. `install` and `upgrade` take it from the archive, once
  `install.sh` is done. It is never deduced from dpkg.
- **The pin**: `/etc/apt/preferences.d/00-fluid-ng-ga` (0644), one paragraph per package, `Pin: version <installed>`,
  `Pin-Priority: 1002`. It comes ahead of the 1001 of our repository, and apt's candidate stays the installed version.
  Its name sorts before `fluid-ng`, our repository's pin (see "File order" below). `configure` writes it,
  and so do `install` and `upgrade`, once `zimbra-core` is verified. It writes it **before** the repository's pin
  (`apt_repository`): there is no moment when the repository is preferred without the GA being held. It rewrites nothing
  when everything is in place.
- **A list that no longer matches**: a package of the list installed at another version is held all the same, at its
  installed version, with an `ALERT` that names it. A pin on the installed version never moves anything, whereas
  holding nothing would let apt move it. Only `install` and `upgrade` change a GA package, and both
  rewrite the list as soon as `install.sh` has succeeded. If `install.sh` fails, the list is not rewritten:
  `install` rewrites it at the next attempt, and a failed `upgrade` sends back to the snapshot, which restores it with
  the rest. The list therefore goes stale only through a change made outside the installer: an `install.sh` run by
  hand, a `dpkg -i`, or an `apt-get install package=version`, which overrides the pin. To rebuild it:
  erase it, and run `configure` with `ARCHIVE` pointing at the installed GA's archive.
- **A GA module removed** (`dpkg -r`, `apt-get remove`): it stays in the list, leaves the pin, and `configure`
  and `status` report it without an alert ("removed since the GA, nothing to hold"). Put back from the archive, it is
  held again. A package of the list neither installed nor removed according to dpkg (put on `hold`, or half installed) gives
  an `ALERT`.
- **What does not change**:
  - dpkg keeps its packages as `ii`: no `hold`. zmsetup, `install.sh` and the installer read them as before;
  - a module (`fluid-ng-*`) whose dependency holds is installed as before;
  - `prepare-upgrade` keeps the pin. `install.sh` installs the archive's files, which apt (`apt-get install
    ./x.deb`) and dpkg accept despite it, and its purge goes through;
  - `reopen`, after an abandoned preparation, leaves it: the versions it holds are still installed.
- **A server set up before the list**: `configure` takes it from `ARCHIVE`, if it is there with its checksum
  (`ARCHIVE_SHA256`), and if it is the installed GA's archive: its `zimbra-core` is the server's. It keeps only
  the packages installed at the archive's version. Otherwise, it alerts and sets no pin: a wrong pin is
  worse than no pin. The `zimbra-core` criterion matters: two GAs can carry packages at the same version
  (those that `pkg-build.pl` dates by a commit that has not moved), and another GA's archive would give a list of
  those alone. That is the case of a server on GA.7, with no list, when `ARCHIVE` is already GA.8: alert, and the pin
  comes with the upgrade.
- **`status`** reports it, without making it a fault: the number of packages held, or an `ALERT` that names the packages
  that drifted and the command that rewrites the pin (`fluid-ng-installer configure <file>`). It reports it again as long as the
  list or the pin is missing. It also judges the effect, not the file alone: an `apt-cache policy` of the held packages,
  each of which must have its installed version as candidate, at 1002. Otherwise, an `ALERT` names the packages and the
  preferences files read before `00-fluid-ng-ga` that have an entry for them. `install`, `configure` and
  `upgrade` end with `status`, hence with this reading, the repository's index read again.
- This reading waits for apt to be free (`wait_apt`, once per pass: ten minutes at most at the end of `install`, `configure`
  and `upgrade`, thirty seconds for `status` typed on its own, which only reads): a working dpkg
  rewrites its state, and `apt-cache` then no longer gives the installed version of some packages (GA 107, on
  2026-11-19: 22 packages "candidate ?, priority ?", an unattended-upgrade catching up). What cannot be
  read is "not checked", never "no effect": apt still busy, `apt-cache policy` in error (with its
  code and its error output, bounded), or a package whose installed version it does not give. The `ALERT` says so, and
  the number of packages held is not announced.
- **What this blocks**: **`apt-get upgrade` does not fix a GA package.** A fix of a package of the
  archive, delivered by apt at the next revision, is no longer a candidate ([maintenance.md](maintenance.md), "Three
  paths"). How to let it through remains to be decided. The repository's packages outside the archive (the
  `*-components`, the `fluid-ng-*` modules) are not held, and apt updates them as before.
- **Outside the route**: a Zimbra server is updated by the GA's route only (`fluid-ng-installer full-upgrade`). An
  `apt-get install ./x.deb` or a `dpkg -i` of a package of the archive, run by hand, skips the pin and the installer's
  steps. Since the package `zimbra-common-mbox-conf` of GA 154, such an installation keeps the machine's
  `localconfig.xml` (a copy is set aside by the `preinst` and put back by the `postinst`); the other packages are not
  concerned by this guard, and the route stays the only supported way.
- **Rollback**: erase `/etc/apt/preferences.d/00-fluid-ng-ga`. The previous behaviour returns, and `status`
  reports it.

**File order.** apt_preferences(5), jammy (apt 2.4) as noble (apt 2.8): "The first specific-form
record matching an available package version determines the priority of the package version". The general
form (`Package: *`) counts only by default. The files of `preferences.d` are read "in alphanumeric ascending
order", and only those without an extension or with `.pref`. Our repository pin (`Package: zimbra-* fluid-ng-*`, written
by `zcsngConfigureApt`, zm-build patch 0005) is of the specific form, like the GA's. Both
match the installed version, which is also in our repository: the first one read classes it. Measured
in a container (2026-11-09), jammy and noble identical, on a package installed in GA.8 that the repository carries with
GA.9:

| Ahead of `00-fluid-ng-ga` | Installed version | Candidate |
|---|---|---|
| nothing (`fluid-ng` after it, the installer's order) | 1002 | GA.8, installed |
| the pin named `fluid-ng-ga`, so after `fluid-ng` | 1001 | GA.9 |
| a `0-fluid-ng`, copy of the repository's pin | 1001 | GA.9 |
| the repository's pin in `/etc/apt/preferences`, read before `preferences.d` | 1001 | GA.9 |
| a `0-fluid-ng.pref`; a `0-regex` with `Package: /^zimbra-c/` | 1001 | GA.9 |
| a `0-tout` with `Package: *` (general form) | 1002 | GA.8 |
| a `0-fluid-ng.list` (an extension that apt ignores) | 1002 | GA.8 |

The name `00-fluid-ng-ga` therefore holds by order, and that order ties two pieces of code: the installer and zm-build 0005, which
names the repository's pin `fluid-ng`. A name that would sort before `00-fluid-ng-ga`, ours or the operator's, would make
the pin fall: this is why `status` and `configure` judge its effect by `apt-cache policy`, and name the
file that comes ahead.

Measured in a container (jammy), a `hold` in place of the pin would have turned the packages into `hi`. The installer's
filters on `ii` would have missed them, `install.sh`'s purge (`apt-get -y purge`) would have failed, and
`dpkg -i` would have removed the `hold`.

Tests: `installeur/essais/mise-a-jour.sh` (further down, "Tests"), and `outils/depot/essais/apt-ga.sh` for
points 7, 8 and 9 of `essais/apt.py`, against a repository that carries the installed version and the next GA. Point 8 there
names a `zimbra-*` installed above our repository, which `apt-get dist-upgrade` would downgrade (9 conforming).
## Firewall

Without a firewall, a Zimbra installation answers from the network on its internal ports: test `E1`
of 2026-11-07, eleven reachable ports. The three most dangerous:
- LMTP (7025) delivers mail without antispam or antivirus;
- mailboxd directly (8443, 7143…) bypasses all the proxy's rules, countermeasures included;
- memcached (11211) is open for reading and writing, and the proxy reads its routes there.

The installer sets its own nftables table, `inet fluid_ng`, in `/etc/fluid-ng/pare-feu.nft`. The unit
`fluid-ng-pare-feu.service` loads it at boot, before the network, and after `nftables.service`: the
`nftables.conf` of Debian and Ubuntu begins with `flush ruleset`, and without this order it erased the table at
boot (test of 2026-11-21, with the unit `zcs-ng-pare-feu.service` of before the renaming). The unit is restarted and reloaded with `nftables.service`, which `systemctl restart` and `reload`
also empty. The installer rewrites it as soon as its text changes. The table is in
`policy accept`, and drops only Zimbra's internal ranges:
- **`systemctl start nftables`** also empties everything. `nftables.service` is inactive by default on Ubuntu, and the restart
  by `PartOf` covers only `stop` and `restart`: a `start` by hand left our table erased and our unit
  active, so the internal ports were open until the next `configure` (test of 2026-11-24). Since GA 111,
  each of our nft units has a drop-in of `nftables.service`,
  `/etc/systemd/system/nftables.service.d/<unit>.conf`, which after its `start` runs a
  `systemctl --no-block try-restart <unit>`: an active unit reloads its table, a stopped unit stays so. Between
  the `flush ruleset` and that reload, the window is short, but it exists: on a machine in service,
  `restart` rather than `start`. The drop-in is written and removed with its unit, and `rmdir` removes the directory if it is
  empty.
- **`systemctl stop nftables`** also stops our units (`PartOf`): the table goes with them, and the internal ports
  are open until a `start` of `nftables.service` or of the unit, or until the next `configure`. Our `ExecStop`
  adds the table before removing it: stopping a unit whose table has already been emptied is not an error.

The dropped ranges:

```
389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211 (tcp and udp), 23232-23233
```

It lets through the loopback, established connections and, from `ADMIN_NETWORKS`, Zimbra's administration console
(7071) and the console (9071); with `OPEN_CONSOLE`, 9071 from everywhere, 7071 always from
`ADMIN_NETWORKS` only ("Console open to the network"). The rest follows the host's rules: SSH, monitoring and backups
do not change, whatever their port. Ranges rather than a list: port 7074, which no documentation mentions,
was found listening only by the test.

**The `FIREWALL` line, with no default value.** The answers file carries it, on the mail server as on
the office machine. Without it, at the terminal, the installer shows the three values, then asks "Install a local firewall,
the installer's nftables table?": `yes` or `no`, three times at most. The answer is written at the end of the
file, under a comment that says so ("# Added by fluid-ng-installer on <date> UTC, answer typed at the terminal:"),
then repeated. `external` is not typed: it declares an upstream firewall, and is written in the file.
The question comes whatever the command, `check` and `status` included, which still change nothing else:
only the line is added to the answers file. Without a terminal (Ansible, cron, `full-upgrade`'s unit), or with captured output
(a pipe, a file: the question would be invisible there, and awaited), the file is refused, with one line for
each of the three values; an empty `FIREWALL=` line is refused likewise, at the terminal too. An answers file without
that line took `yes` until GA 111: it is refused until the wanted value is written in it.

**The three values of `FIREWALL`**:
- **`yes`**: the table above.
- **`no`**: no table. A table and a unit already set are removed ("firewall: removed (FIREWALL=no)").
  The internal ports stay reachable from the network, unless the host closes them itself. The console and the
  MCP gateway are refused, and the gateway is refused even when left out of `MODULES`, as long as its package is on the
  server ("fluid-ng-gateway, the MCP gateway").
  `status` says so every time, and so does the summary of `full-upgrade`. The list is the one that the table of
  `FIREWALL=yes` closes; what follows, what that table opens and to whom, is the end of the `external` line, taken from the same
  function: 7071 and 9071 to `ADMIN_NETWORKS` ("to nobody (ADMIN_NETWORKS empty)" without them), or 9071 to everyone with
  `OPEN_CONSOLE`, 7071 staying with `ADMIN_NETWORKS`. With `ADMIN_NETWORKS=192.0.2.0/24`:

  ```
  FIREWALL=no: Zimbra's internal ports (tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233; udp 11211) listen on the network; your firewall must close them; open 7071 and 9071 to 192.0.2.0/24 only.
  ```
- **`external`**: the administrator declares that a firewall upstream of the machine, shared or not, closes these ports.
  The installer does not set the table above, removes its own if it is there ("firewall: removed
  (FIREWALL=external)"), and says at every `configure`, then at every `status`, what the upstream firewall must do:

  ```
  firewall: external (declared): upstream, close to the network tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 and udp 11211; open 7071 and 9071 to <ADMIN_NETWORKS> only
  ```

  Without `ADMIN_NETWORKS`, the end becomes "open 7071 and 9071 to nobody (ADMIN_NETWORKS empty)"; with
  `OPEN_CONSOLE`, "open 9071 to everyone (OPEN_CONSOLE=…); open 7071 to <ADMIN_NETWORKS> only". That is the table
  above, in words. The console is accepted: the upstream firewall reserves 7071 and 9071 for it. The installer takes
  the administrator at their word: it checks nothing upstream and probes no port, and `status` says the line without
  ever counting it as a fault. If the upstream firewall does not do what it says, the internal ports are open to
  everything that crosses it. Without the MCP gateway, `external` sets no table.

**`external` with the MCP gateway** (`fluid-ng-gateway` in `MODULES`, or its package still installed): the installer
sets a table of its own all the same, `inet fluid_ng`, minimal, in the same file (`/etc/fluid-ng/pare-feu.nft`) and loaded by the
same unit. It accepts the loopback, drops 7073 from wherever it comes, and lets everything else through (`policy
accept`):

```
table inet fluid_ng {
	chain input {
		type filter hook input priority filter - 10; policy accept;
		iif "lo" accept
		tcp dport 7073 counter drop
	}
}
```

Why this port: 7073 (mailboxd's MTA authentication) must be filtered by the firewall; it is the port that
the gateway's installation (`fluid-ng-gateway-config install`) requires to be closed to the network. A shared upstream firewall
often does not filter between the machines of one network: another machine would reach it there. The table closes only 7073,
the port the gateway requires; the other internal ports, mailboxd directly included (8443, 7143…), remain
the upstream firewall's business, and `FIREWALL=yes` remains the choice that closes them all on the machine. The gateway's
installation sees only that table ("fluid-ng-gateway, the MCP gateway"). What `configure` and
`status` say:
- `configure` loads the table before the modules, the gateway included, and says so, then says the declared line again:

  ```
  firewall: 7073 closed to the network, for the MCP gateway; the rest left to the upstream firewall (FIREWALL=external)
  ```

  On later passes, "firewall: already up to date", as with `yes`, unless the loaded table differs from the written
  rules (an emptied chain, a rule erased or added by hand) or the unit is disabled. `configure`
  then reloads the table, enables the unit again and says the line above again, like a change ("The loaded table against
  the written rules", further down);
- `status` says the declared line again, compares the table with the written rules as with `yes`, then looks in it for a rule
  that drops 7073, the way the gateway's installation reads it; it also reads whether the unit is enabled, which
  that installation requires: "firewall: in place, 7073 closed to the network for the MCP gateway". Without the rule,
  it is a fault, with its line: "ALERT firewall: the table that closes 7073 for the MCP gateway is not in place (…): 7073 is OPEN to whatever the
  firewall upstream lets through, whereas it must be filtered by the firewall. '… configure …' sets it again". A disabled unit is one too, even with
  the table loaded, since it would not come back at boot: "ALERT firewall: the table that closes 7073 for the MCP gateway will not be reloaded at boot: its unit (fluid-ng-pare-feu.service) is not enabled: after
  the next boot, 7073 will be OPEN to whatever the firewall upstream lets through, whereas it must be
  filtered by the firewall. '… configure …' enables it again";
- the gateway left out of `MODULES` but still there, installed or removed without purge (`rc`), keeps the table:
  `configure` removes no module, and a package removed without purge keeps its authorizations, each with the password
  it sealed. `FIREWALL=no` is then refused ("fluid-ng-gateway, the MCP gateway"). Once the package is
  purged, `configure` removes the table, the unit and the file, on its own line:

  ```
  firewall: removed (FIREWALL=external, no more MCP gateway): 7073 is no longer closed on this server; the application passwords whose name starts with 'MCP' stay in the accounts, to revoke from the webmail (Connected applications)
  ```

  The gateway's purge removes its authorizations, not those passwords, which stay in the accounts.

**When to choose `external`**: machines behind a shared firewall that already filters each machine's inbound traffic, when
the operator wants a single policy, kept in one place. **Why `yes` remains the default**: a shared
firewall often filters between the outside and the machines, but not between the machines of one network. Another machine of that
network, compromised or misconfigured, then reaches LMTP, memcached or mailboxd directly; the installer's table, set
on the machine, closes that path too. The two add up: `FIREWALL=yes` behind an upstream firewall remains
possible. That is also why `external` still closes 7073 on the machine when the MCP gateway is there.

**The loaded table against the written rules.** As soon as the installer sets its table (`yes`, or `external` with the
MCP gateway), `status` checks three things, each a fault if it is missing:
- `/etc/fluid-ng/pare-feu.nft` is the file that the answers give, to the character: it is what a boot loads
  ("firewall: /etc/fluid-ng/pare-feu.nft does not have the rules the answers give (missing, or written for others): it is what a boot loads; '… configure …' rewrites it");
- the loaded table (`nft list table inet fluid_ng`) holds the same chains, the same chain header (hook,
  priority, policy) and the same rules, in the same order. The comparison is made on meaning, not on text:
  nft 1.0.2 lists a set of one network as that network, merges 7000-7999 and 8000-8999 into 7000-8999, and
  adds their numbers to the counters. Counters do not count (they filter nothing), nor does the order of the criteria
  in a rule whose criteria are all known (interface, connection state, addresses, ports). The line states
  the difference, in plain words: "firewall: the loaded table differs from the written rules (ten reads, the first: chain input
  empty: no rule drops the internal ports, on 5 lines); '… configure …' reloads it". The other differences
  read "the console rule is missing", "no rule drops the internal ports", "no rule drops
  7073", "extra rule: tcp dport 7071 accept", "different rule: '…' instead of '…'", "rule in another
  place: …". A rule added by hand to our table is therefore a fault, even if it only opens:
  a rule to keep goes in the host's rules, outside `inet fluid_ng`;
- the unit is enabled, failing which the table would not come back at the next boot ("firewall: its unit
  (fluid-ng-pare-feu.service) is not enabled: the table will not be reloaded at the next boot; '… configure …' enables it again"). With the MCP gateway, its
  own line says so, further up.

`configure` repairs what `status` reads: it rewrites the file if it changed, enables the unit again and says so ("firewall:
unit fluid-ng-pare-feu.service enabled again, the table will be reloaded at boot"), and reloads a table that differs from
the rules, saying why ("firewall: loaded table differs from the written rules (chain input empty: no
rule drops the internal ports), reloaded"), each time as a change. With nothing to repair, "firewall:
already up to date": `configure` does not reload at every pass, otherwise the Ansible role, which counts changes, would never
see one without a change. The comparison is made by python3 (`-I`, standard library), like the reading
of `APT_KEY`; `check` refuses without it when the installer sets its table. With `yes` and the MCP gateway, `status` reads
also the rule that drops 7073 the way the gateway's installation reads it (`nft -n`), and its unit, as
with `external`, with the same lines ("7073 is OPEN to the network").

**Loading, with no moment without a table.** When there is a change, `configure` loads the table by
`systemctl reload fluid-ng-pare-feu.service` if the unit is active:
- `ExecReload` is `nft -f`, and the rules file begins with `table`, then `delete table`: the table is replaced
  in one transaction;
- a `restart` would first play `ExecStop` (`nft delete table`), and the internal ports would be open to the network
  until `ExecStart`;
- an inactive, failed or new unit is started (`restart`), as before.

`status` reads the table again for ten seconds before concluding, as it waits for the proxy to listen. On 22.04 (nft
1.0.2, kernel 5.15), during an upgrade by the role, one reading saw the console rule missing although it
had been there since boot, and the upgrade stopped at `echec-controle`; the cause is not established. What
the first failed reading said, nft's error or the difference, is written in `status`'s line. A table conforming
only after several reads says so too ("matches on read N only"), without a failure. The office machine
(`ROLE=office`) has the same repair by `configure`; its `status` still looks there only for the 443 rule.

A multi-server installation will have to open these ports between its servers: not yet
supported.

## Module routes

The nginx templates of our `zm-nginx-conf` include the files of a directory outside
`/opt/zimbra`, delivered empty by `zimbra-proxy` and owned by root, in 0755:

| File | Context |
|---|---|
| `/etc/fluid-ng/nginx.d/*.https.conf` | `server` blocks of port 443, the default one and those of the virtual domains |
| `/etc/fluid-ng/nginx.d/*.http.conf` | `server` blocks of port 80 |
| `/etc/fluid-ng/nginx.d/*.admin.conf` | `server` blocks of the administration port (9071), the default one and those of the virtual domains (patch 0006) |
| `/etc/fluid-ng/nginx.d/*.global.conf` | `http` context: a module's `upstream`, `map` |
| `/etc/fluid-ng/nginx.d/*.trusted-proxies` | entries of the `map` of trusted load balancers |

`*.admin.conf` is separate from `*.https.conf`: a route for administrators (the `fluid-ng-admin` console,
`docs/fluid-ng-admin.md`) never reaches port 443, and a webmail route never reaches 9071, which the firewall
opens only to `ADMIN_NETWORKS`. These blocks exist only if the proxy's administration port is open
(`zimbraReverseProxyAdminEnabled`). On ports 80 and 443, the console's path (`/ngadmin/`, `/ngadmin`) stops
at the proxy, which answers 404 itself (patch 0008): neither the request nor the console's cookies reach mailboxd, and
a module route for that path on those ports makes `nginx -t` fail. The client certificate port (3443) already
answers 403 to everything but `/certauth`, leading nothing to mailboxd (test
`outils/zm-nginx-conf/essais/ngadmin-hors-proxy.sh`, F11 of `essais/serveur.py`, A5 of `essais/archive.py`).

**The administration port and the console.** `configure` sets `zimbraReverseProxyAdminEnabled` when `MODULES` names
`fluid-ng-admin`; `fluid-ng-admin-config` never sets it, it refuses and states the two ways. The reason: 9071 also leads
to Zimbra's administration console (`location /` to 7071), and only a firewall reserves it for `ADMIN_NETWORKS`:
the installer's (`FIREWALL=yes`), or an upstream firewall that the administrator declares (`FIREWALL=external`).
Hence:
- **`FIREWALL=no`** with the console in `MODULES`: `check`, `prepare-upgrade` and `configure` refuse, saying
  so, and set nothing. Opening 9071 without the firewall would expose Zimbra's administration to the whole network;
- **`FIREWALL=external`** with the console: accepted. The installer sets and checks nothing for 7071 and 9071 (the
  table it sets with the MCP gateway closes only 7073); the line "firewall: external (declared)" tells the upstream
  firewall to open 7071 and 9071 only to `ADMIN_NETWORKS`. If it does not, Zimbra's administration
  is open to everything that crosses it;
- **`ADMIN_NETWORKS` empty**, with the firewall: 9071 stays closed to the network, and the console can be reached only from the
  server. It is not a fault: `check`, `prepare-upgrade` and `configure` say so on one line;
- **the console without `fluid-ng-2fa`**, neither in `MODULES` nor installed: `check`, `prepare-upgrade` and `configure`
  refuse, saying so, and set nothing. The console demands a second factor, which only `fluid-ng-2fa` gives to a FOSS
  Zimbra: without it, it would open to nobody. A `fluid-ng-2fa` already installed by hand is enough;
- **the order** in `configure`: the firewall first, then the setting, then the proxy's regeneration
  (`zmproxyconfgen`, `nginx -t`, `zmproxyctl reload`), finally the modules' installation. The port never opens
  before the firewall is in place; with `FIREWALL=external`, the upstream firewall must be in place before the first
  `configure`;
- a `reload` is enough: nginx opens the listening sockets of its new configuration at `SIGHUP`, and 9071 needs
  no privilege. Seen on 2026-11-08 with jammy's nginx 1.18 (the added port listens after `nginx -s reload`); not
  tried on Zimbra's nginx, which `zmproxyctl` starts and reloads as zimbra;
- `check` and `prepare-upgrade` say from the start what `configure` will set, without refusing: otherwise, the difference is
  discovered after half an hour of `install.sh`. On the noble test machine (GA.4 to GA.5, `MODULES="fluid-ng-eas fluid-ng-admin"`),
  `configure` stopped on `fluid-ng-admin-config`'s refusal, nobody having set the setting;
- `status` checks that the proxy listens on the port (`zimbraAdminProxyPort`, 9071 by default), and that the firewall
  opens 7071 and 9071 to `ADMIN_NETWORKS`, 9071 to everyone with `OPEN_CONSOLE` (with `FIREWALL=yes`; with `external`, it
  says the declared line again). A `zimbraAdminProxyPort` other than 9071 gives an alert: the firewall opens only 9071.

ProxyConfGen (zm-mailbox 10.1.20) takes the port from `zimbraAdminProxyPort` and the upstream from `zimbraAdminPort` (7071). It
knows no list of permitted addresses: the firewall keeps it.

A module drops its route there, then runs `zmproxyctl reload` as zimbra: that reload
is enough, without regenerating the templates. A module's `location =` comes ahead of a Zimbra `location ^~`. A `location ^~` identical to Zimbra's
is a duplicate, and `nginx -t` refuses it.

Why root: `zmfixperms` makes zimbra the owner of `/opt/zimbra/conf`, whereas the modules' tools
write here as root. nginx's master process, for its part, runs as zimbra and opens the low
ports thanks to a capability.

**The webmail** (`fluid-ng-front`) sets `fluid-ng-front.https.conf`, which serves `= /ng` and `^~ /ng/` on port 443
([fluid-ng-front.md](fluid-ng-front.md)). With `fluid-ng-front` in `MODULES`, `check` refuses any other file of
`nginx.d` that serves `/ng/` or `= /ng`, comments apart. A webmail installed by hand leaves one, and `nginx -t`
would refuse the two routes: the package installation would then stop (code 4).

### fluid-ng-gateway, the MCP gateway

`fluid-ng-gateway` serves `/mcp` on port 443: an MCP client presents the token that an authorization gave it, and
searches and reads the mail of a single mailbox, writing and sending nothing. Its documentation is the package's,
`/usr/share/doc/fluid-ng-gateway/README.fluid-ng`. It comes from fluid-ng-front (`cmd/fluid-ng-gateway`), at the webmail's
commit. With `fluid-ng-gateway` in `MODULES`:
- **`FIREWALL=no`**: `check`, `prepare-upgrade` and `configure` refuse, saying so, and set nothing. Mailboxd's
  port 7073 must be filtered by the firewall. `fluid-ng-gateway-config install` checks it on its side: it refuses (code 3)
  as long as 7073 can be reached from the network. It holds 7073 for closed in only two cases: it listens only on the loopback,
  or the installer's `inet fluid_ng` table drops it, its unit enabled. An upstream firewall escapes it;
- **`FIREWALL=yes`**: the table of internal ports drops 7073 (7000-7999);
- **`FIREWALL=external`**: accepted. The installer sets a table of its own that drops only 7073, the loopback
  accepted, as long as the gateway is there, in `MODULES` or installed ("Firewall", "`external` with the MCP gateway");
  `configure` loads it before the modules. The rest is the upstream firewall's business;
- **in both cases**, as long as the gateway is there: `status` reads what its `install` requires, a rule that drops
  7073 in the loaded table and the `fluid-ng-pare-feu.service` unit enabled. If either is missing, it is a fault, on
  a line "ALERT firewall: the table that closes 7073 for the MCP gateway …". `configure` then reloads the
  table, enables the unit again, and says so like a change ("firewall: internal ports closed to the network…" or "firewall:
  7073 closed to the network, for the MCP gateway…"), even if the rules file has not changed;
- **left out of `MODULES`, but still there** (installed, or removed without purge, `rc`): `configure` does not remove it, the
  table stays, and `check` and `configure` refuse `FIREWALL=no`, which would remove the table from under its authorizations:

  ```
  the MCP gateway (fluid-ng-gateway) is still on this server, outside MODULES (installed, or removed without purge): its authorizations stay, mailboxd's port 7073 must be filtered by the firewall, and FIREWALL=no would remove the table that closes this port. Purge the gateway first (apt purge fluid-ng-gateway), or keep FIREWALL=yes or external
  ```

- **without `fluid-ng-2fa`**, neither in `MODULES` nor installed: the same refusals. The application passwords come from
  `fluid-ng-2fa`, the only module that gives them to a FOSS Zimbra; without it, no authorization can be given. A
  `fluid-ng-2fa` already installed by hand is enough, as for the console;
- **the order** in `configure`: the gateway after `fluid-ng-convert` and before the webmail, whatever the order of
  `MODULES`. Its `install` opens the webmail's socket (`/run/fluid-ng-gateway/front.sock`) only if the webmail's
  account exists, and its package creates it; the webmail's `install` takes that socket only if it is open at that moment
  (`FRONT_PASSERELLE=auto`). In the other order, the webmail's `status` would say `passerelle=a_rejouer`;
- **nothing opens to clients**: `install` sets the route and starts the service, but no authorization exists,
  and the door is closed to all domains and all accounts until `fluid-ng-gateway mcp open`. Authorizations
  are given as root, in an interactive session (`fluid-ng-gateway mcp grant`, which asks for the mailbox's password and
  second factor code, then shows the token once). The installer gives none, and does not open the door;
- `install` receives the name of Zimbra's certificate by default: that of its configuration, otherwise
  `zimbra_server_hostname`. `status` goes through the gateway's `status`, as for the other modules.

What the gateway listens on and reaches: two Unix sockets held by systemd, `/run/fluid-ng-gateway/mcp.sock` for
nginx (group zimbra) and `/run/fluid-ng-gateway/front.sock` for the webmail alone. It reaches only the loopback:
the proxy (443) and mailboxd's port 7073, on 127.0.0.1. It opens no network port.

## Account lockout of the administrators

With the second factor not required (the default), the password alone opens an administrator's account, so `configure`
puts a brake on wrong passwords: **it turns on Zimbra's account lockout on each administrator**
(`zimbraPasswordLockoutEnabled` set to `TRUE` on the account), and on administrators only: the users' accounts and the
class of service are not touched.

- **How many tries, how long.** Zimbra's own values, which `configure` does not change: `zimbraPasswordLockoutMaxFailures`
  is 10, so the tenth wrong password inside `zimbraPasswordLockoutFailureLifetime` (one hour) locks the account for
  `zimbraPasswordLockoutDuration` (one hour). On a fresh Zimbra the lockout is off (`zimbraPasswordLockoutEnabled` is
  FALSE by default): this is what `configure` turns on. Read the values on your server:
  `su - zimbra -c 'zmprov ga <administrator> zimbraPasswordLockoutEnabled zimbraPasswordLockoutMaxFailures zimbraPasswordLockoutDuration zimbraPasswordLockoutFailureLifetime'`.
- **The risk.** Whoever knows an administrator's name can lock that account on purpose with ten wrong passwords: the
  administrator is shut out for an hour, nothing more (no password is guessed that way). The lock holds for the console,
  the webmail and Zimbra's own administration console alike.
- **Which paths.** Zimbra applies the lockout inside its authentication, whatever the protocol: the webmail, the console, IMAP, POP and SMTP
  authentication, and Zimbra's own administration console count the same wrong passwords (played on a server: wrong passwords through the webmail and through IMAP add up to the same ten).
- **To unlock** at once: `su - zimbra -c 'zmprov ma <administrator> zimbraAccountStatus active'`. The console and IMAP answer right away; the
  webmail has a pause of its own after repeated wrong passwords (a few minutes, which it announces on the sign-in page), which this command does not lift.
- **Where the setting lives.** On the account, which wins over the class of service: an account that has none gets `TRUE`, even where the class of service says
  `FALSE`. To switch the lockout off, set `FALSE` on the account itself (below); a `FALSE` in the class of service alone does not.
- **To change the threshold**: `su - zimbra -c 'zmprov ma <administrator> zimbraPasswordLockoutMaxFailures <n>'`.
  **To switch the lockout off** on an account: `su - zimbra -c 'zmprov ma <administrator> zimbraPasswordLockoutEnabled FALSE'`.
  `configure` does not undo that choice: an account on which the operator has set `zimbraPasswordLockoutEnabled` (to
  either value) is left as it is, and `status` says it ("with the account lockout off, by choice of the operator").
  A threshold of 0 is the exception: set when the second factor was required, it is taken off when it is not.
- **Where it shows.** `status` counts the administrators with the lockout on, and raises an ALERT for those where nothing
  brakes a wrong password. The screens do not speak of it.

## Second factor for administrators

**Optional by default** (D147, #409: "setting, not required by default"). `ADMIN_SECOND_FACTOR=no` is the default of the
answers file: `configure` requires the second factor of no administrator and offers it to no one. `fluid-ng-2fa` goes in
with the other modules, without a question on the screens, and stays off: the second factor is available to no account and
required of none, and Zimbra behaves as without it. The screens, `check`, the summary and the closing text do not speak of
it, and `status` speaks of it only where it is required. The console is never refused for want of it: `fluid-ng-admin` is
installed with its own switch off (`ADMIN_SECOND_FACTOR=false` in its file). The gateway is refused only if the `fluid-ng-2fa`
module is missing from `MODULES` (each authorization seals an application password, which only that module provides on a FOSS
Zimbra, whatever the requirement); the screens always put the module in, so that refusal only meets an answers file that leaves it out.

**Turning it on, afterwards.** In the `fluid-ng-admin` console, on an account or on a class of service (the card of the
account, above the one of its class): "offered" (`zimbraFeatureTwoFactorAuthAvailable`), then, if wanted, "required"
(`zimbraFeatureTwoFactorAuthRequired`). The user then enrols in the webmail, Settings, Security: password, QR code, first
code, backup codes; if it is required, at the next login. Read in the code of the console and of the webmail (GA 156); the
trial of the installer plays it on a server.

**What `configure` still does** with the second factor optional: it turns on Zimbra's account lockout on each
administrator (see "Account lockout of the administrators", just below), and takes off each administrator the
wrong-password threshold of 0 that an earlier `configure` set at the time it required the second factor (see "Locking on
the second factor"): without the requirement, that threshold leaves the password without any brake. Nothing else is set
on the accounts. An administrator that still has the requirement from that earlier `configure` keeps it, with all its
attributes: `configure` lifts nothing. `status` says so, in numbers, with the command that lifts it from one account:
"administrators: N of M still have the second factor required, set by an earlier configure; configure does not lift it.
To lift it from one: zmprov ma <administrator> zimbraFeatureTwoFactorAuthRequired FALSE".

**Requiring it of every administrator: `ADMIN_SECOND_FACTOR=yes`** (or `oui`) in the answers file, for the operator who
wants it; the console open to the network (`OPEN_CONSOLE`) does not ask for it. Everything below applies then. `fluid-ng-2fa` must be in
`MODULES`, and the console and the gateway are refused without it; the console's own switch goes to true before its
install.

**What `configure` sets** (with `ADMIN_SECOND_FACTOR=yes`), at every pass, at installation as at every upgrade, console open to the network
or not, on each administration account: `zimbraFeatureTwoFactorAuthAvailable` and
`zimbraFeatureTwoFactorAuthRequired` to TRUE; lockout on the second factor alone ("Locking on the second
factor"). On the account itself, and not through a class of service, which can be reassigned. An administrator created
since the last pass receives them at the next; a setting changed by hand (a wrong-password threshold put back on the
account) is set again.

**Who is an administrator**: any account (`objectClass=zimbraAccount`) that carries one of the three flags,
`zimbraIsAdminAccount`, `zimbraIsDomainAdminAccount` or `zimbraIsDelegatedAdminAccount`: global, domain or
delegated. This is the upstream's filter for all administrators (`FILTER_ALL_ADMIN_ACCOUNTS` of zm-mailbox, read on
10.1.0), which does cover the three flags. Removed from it:
- system accounts and resources (`zimbraIsSystemAccount`, `zimbraIsSystemResource`), which the second factor
  exempts by itself (`AccountUtil.isTwoFactorAccount`). Among them `uid=zimbra,cn=admins,cn=zimbra`, the one
  with which `zmprov` without `-l` and `zmmailbox -z` authenticate in admin SOAP: the second factor does not touch them;
- everything under `cn=zimbra` (zimbra, zmnginx): Zimbra's own accounts, which no person uses.

**How.** The directory is read by `ldapsearch` as zimbra, the password on standard input (like the
upgrade survey). The accounts to set are named to `zmprov ma` by their `zimbraId`, never by their name,
in a single `zmprov` read on its input. That `zmprov` is without `-l`: it goes through mailboxd, in admin SOAP. mailboxd
checks `zimbraFeatureTwoFactorAuthAvailable` against the second factor's extension, which `zmprov -l` does not load: the
whole line would stay without effect there. mailboxd must therefore answer, and a module's installation may have just
restarted it: `configure` first waits for the login page through the proxy, three minutes at most, as before the
modules ("administrators: Zimbra answers after N s" when it had to wait). Without an answer: "ALERT
administrators: N account(s) to set (second factor required, lockout after 10 wrong codes), https://<server>/ returns 504 after 180 s, mailboxd does not answer: nothing
is set; '… configure …' takes it again", and the next `configure` takes it up. What `zmprov` writes, output and errors, is appended to
`/root/fluid-ng-installer/administrateurs.log` (0600): identifiers, attributes and error codes, never a
secret. The directory is read again afterwards: what is still missing is reported as an ALERT ("ALERT administrators: N account(s)
still without 'second factor required, lockout after 10 wrong codes', zmprov did not set them; …"), without stopping
`configure`. Then `zmprov fc account` empties mailboxd's account cache, so that the next login sees the
setting; if it fails, the setting applies when the cache expires. The setting goes through mailboxd, which therefore already holds it:
that flush adds nothing, but costs nothing either, and stays. `configure`'s line:
"administrators: N account(s) set: second factor required, lockout after 10 wrong codes", a change for
the Ansible role; nothing when there is nothing to set.

**Only with `fluid-ng-2fa`** (in `MODULES`, or installed): without it, no account can enroll a second
factor, and a required second factor would shut every administrator out. `configure` sets nothing. `check`,
`configure` and `status` say so as an ALERT, with no refusal or fault (choice of 2026-11-21: ALERT only):
"ALERT administrators: second factor not enforced, fluid-ng-2fa absent (without it, nobody can enrol one)".

On the zcsplus route ([migration-zcsplus.md](migration-zcsplus.md)), `fluid-ng-2fa` may be missing before `upgrade` and
come all the same. The Network extension enrolls until `upgrade`. When accounts are enrolled there, `upgrade` sets
`fluid-ng-2fa` from our repository right after `install.sh`, then `configure` enforces the second factor. `check` and
`status` keep the ALERT, completed with what `upgrade` will do: "ALERT administrators: second factor not enforced,
fluid-ng-2fa absent; zcsplus route, N enrolled account(s) under Network's extension: upgrade sets fluid-ng-2fa right
after install.sh, then enforces it by configure".
- Before the window, they read the route in the installed packages, by the same rule as `prepare-upgrade`, and the
  enrolled accounts in the directory.
- During the window, Zimbra stopped, they read the upgrade's state, which does not keep the number of accounts: the
  line says "fluid-ng-2fa expected from /root/fluid-ng-installer/maj/etat" in its place.
- On the route with no enrolled account, the ALERT says what would set it: "ALERT administrators: second factor not
  enforced, fluid-ng-2fa absent (without it, after upgrade, nobody can enrol one); zcsplus route: upgrade sets it only
  if MODULES names it at prepare-upgrade".
- If the directory cannot be read, off the route, or once the upgrade is done, the ALERT stays as it is.
`configure` keeps it as it is too: on the route, `upgrade` runs it once `fluid-ng-2fa` is set.

**What `status` says, in numbers, never in names**:
- "administrators: N account(s), each with: second factor required, lockout after 10 wrong codes", or an ALERT
  that counts those that lack an attribute or differ ("ALERT administrators: L of N without 'second factor required,
  lockout after 10 wrong codes' (…); '… configure …' sets it");
- the unenrolled: "administrators: U of N without an enrolled second factor: each enrols it from the webmail; until then,
  anyone with their password can enrol it in their place". Enrolled means `zimbraTwoFactorAuthEnabled` TRUE **and**
  a TOTP secret present. The presence is tested by the LDAP filter (`zimbraTwoFactorAuthSecret=*`), inside the directory:
  the value, encrypted but reversible (docs/fluid-ng-2fa.md), never leaves it. A secret without activation (an enrollment
  begun, not finished) counts as unenrolled, and so does an account enrolled by the email code alone;
- "ALERT administrators: S system account(s) with an administration flag, besides those of Zimbra and
  fluid-ng-exporter: exempt from the second factor, their password alone opens their rights". The exporter's account
  (`fluid-ng-exporter@`, delegated, a few read rights) is the only one expected: it is a system account by design, and
  nobody enters a code there.

None of these lines is a `status` fault: an administrator created between two `configure` runs does not have the
setting yet. With the console open to the network, the two ALERT lines become one ("Console open to the network"); the
unenrolled, never.

**Enrolling, then opening.** With the second factor required and no secret, the login answers `TWO_FACTOR_SETUP_REQUIRED`,
and both Zimbra's administration console and the `fluid-ng-admin` console stay closed to the account until it has
enrolled. Yet the enrollment (`EnableTwoFactorAuthRequest`, on the public 443) is then done with the password alone:
whoever holds the password of an unenrolled administrator can enroll their own phone in their place. At
installation, `ADMIN`'s password is known only to root (`/root/fluid-ng-installer/admin-password`): the
window is negligible, and `ADMIN` enrolls through the webmail before anything else. On a migrated fleet, whose
administrators have old passwords, it is not: each administrator enrolls before the console is opened to the network.

### Locking on the second factor

Lockout of Zimbra accounts is off by default (`zimbraPasswordLockoutEnabled` FALSE). `configure` turns it on
for each administrator, on wrong codes only:

| Attribute | Value | Role |
|---|---|---|
| `zimbraPasswordLockoutEnabled` | `TRUE` | the account lockout, for both counters |
| `zimbraPasswordLockoutMaxFailures` | `0` | the wrong-password counter switched off: a wrong password does not lock |
| `zimbraTwoFactorAuthLockoutMaxFailures` | `10` | ten wrong codes lock (the upstream's value, set on the account) |

Each counter plays only if its threshold exceeds 0, and the lockout applies as soon as one plays (`LdapLockoutPolicy`, read
on 10.1.20). The password is therefore needed to reach the code, and to lock: a stranger who tries
passwords does not close the door to the administrator; whoever guessed or stole the password runs into ten codes, on
every path (webmail, console, Zimbra's administration console), then the account goes to `lockout`. The duration
and the counting window stay the upstream's, not set by the installer (`zimbraPasswordLockoutDuration` and
`zimbraPasswordLockoutFailureLifetime`, one hour each).

**Unlocking.** The administration path refuses an account whose status is not `active`, even before the
password: a locked administrator no longer enters either console. As root on the server:

```
su - zimbra -c 'zmprov ma <account> zimbraAccountStatus active'
```

Once the duration has elapsed, a successful login through the webmail reactivates the account and empties its two counters. The administration
path does not reactivate it: the right password there returns `service.PERM_DENIED`, and the account stays in
`lockout`. The accepted price: whoever holds an administrator's password can lock them with ten wrong codes,
until the `zmprov ma` or, once the duration has elapsed, until a login through the webmail.

**Seen on a server** (GA 113, throwaway accounts, the code threshold lowered to three, the durations to 60 s where a case
requires them):

- three wrong codes, the right password before each, through the webmail as through 7071: `lockout`;
- four wrong passwords: still `active`, none counted;
- a right code empties the wrong-code counter; so does `zmprov ma … zimbraAccountStatus active`;
- once the duration has elapsed, the right password through 7071: `service.PERM_DENIED`, still `lockout`; a login through the
  webmail: `active`, both counters empty.

The exporter (`fluid-ng-exporter@`) is not concerned: a system account, outside the administrators counted, it keeps
lockout off, as its design provides (nobody enters a code there).

## Opening Zimbra's old console

Zimbra's own administration console (port 7071) is installed with the server and closed to the network by default (`ADMIN_NETWORKS`
empty): the console of fluid-ng replaces it ("Console open to the network"). The gestures, step by step (open it for an address, for
everyone, close it again, what to type, what the old console shows) are on the server page "Opening the old console"
([serveur/ancienne-console.md](serveur/ancienne-console.md)); the technical detail is here.

- `ADMIN_NETWORKS` of the answers file opens 7071 and, with `OPEN_CONSOLE=ngadmin`, the rest of 9071 (`/zimbraAdmin/`, answered 403 elsewhere by
  the proxy) to these addresses; `OPEN_CONSOLE` alone says who reaches `/ngadmin/`: the two are set apart. `0.0.0.0/0 ::/0` opens 7071 to everyone,
  with an ALERT.
- `configure` takes about three minutes. It rewrites the firewall table (a rule `ip saddr <addresses> tcp dport { 7071, 9071 } accept`) and
  reloads the proxy; no Zimbra service restarts, mail and the webmail keep working. While it runs, about two minutes, 9071 is held closed except
  from `ADMIN_NETWORKS`, since the console's bounds (which carry the addresses) are being rewritten: the line "ALERT console: 9071 was open … closed
  again" is expected, and 9071 answers everyone again at the end.
- Checked on a new installation (Ubuntu 24.04), from another address than the server's: closed, 7071 does not answer; opened for one address,
  7071 and `/zimbraAdmin/` answer 200 there and nowhere else, `/ngadmin/` answers everyone; opened to all, 200 from anywhere; closed again,
  7071 does not answer and `/zimbraAdmin/` on 9071 answers 403. The old console draws the services as running (17 of 17) and accepts the
  administrator's password. Not checked: its pages one by one; the installer does not set its logout address (`zimbraAdminConsoleLogoutURL`).

## Console open to the network

The console (`fluid-ng-admin`, 9071) can be opened to the whole network, the Internet included, for administrators with no
fixed address or VPN: key `OPEN_CONSOLE`. 7071, Zimbra's administration console directly, stays with
`ADMIN_NETWORKS` whatever the value, and the upgrade closing does not change (9071 closed to the rest of the
network until `reopen`).

**By default, on a new installation by the screens**, the console answers everyone: the screens write `OPEN_CONSOLE=ngadmin`
(and `FIREWALL=yes`) into the answers file without a question, when the console is among the modules, and keep a value that
is already there (`OPEN_CONSOLE=no` included, `FIREWALL`, `ADMIN_NETWORKS`). The password of the administrator and Zimbra's
lockout after ten wrong ones stand in front of it; the second factor is no condition (it is optional: "Second factor for
administrators"). Zimbra's old console (7071) stays closed to the network ("Opening Zimbra's old console"). An answers
file that says nothing about `OPEN_CONSOLE` still means `no`, as before: an upgrade, or the Ansible role, change nothing
by themselves.

| `OPEN_CONSOLE` | 9071 | 7071 |
|---|---|---|
| `no` (or `non`), the default | `ADMIN_NETWORKS` | `ADMIN_NETWORKS` |
| `ngadmin` | the whole network for `/ngadmin/`; the rest, Zimbra's administration console, to `ADMIN_NETWORKS` (403 elsewhere, by the proxy) | `ADMIN_NETWORKS` |
| `all` (or `tout`) | the whole network, Zimbra's administration console included (`location /` of 9071, to 7071) | `ADMIN_NETWORKS` |

The French word is read like the English one, which the installer keeps. Any other value stops the reading of the file:
"OPEN_CONSOLE: no, ngadmin or all (non, ngadmin, tout are read too), not '…'". The office machine refuses it, as it has no use for it.
With Ansible: `fluid_ng_open_console` ([installeur/ansible/README.md](../installeur/ansible/README.md)).

**Refusals.** `check`, `prepare-upgrade` and `configure` refuse, and set nothing, for a value other than `no`:
- without the console in `MODULES` ("OPEN_CONSOLE=… opens the console's port (fluid-ng-admin) to the network, and it is not in
  MODULES");
- with `FIREWALL=no`: only a firewall keeps 7071 and the internal ports closed when 9071 opens. `external` is
  allowed: the declared line tells the upstream firewall to open 9071 to everyone and 7071 to `ADMIN_NETWORKS` only
  ("Firewall"), and the installer checks nothing upstream.

**The table**, with `FIREWALL=yes`: a rule with no address, after those of `ADMIN_NETWORKS`, before the one that drops.
The table is `inet`: the rule applies to IPv4 and to IPv6.

```
		ip saddr { 192.0.2.0/24 } tcp dport { 7071, 9071 } accept
		tcp dport 9071 accept
		tcp dport { 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, … } counter drop
```

`configure` says so: "firewall: internal ports closed to the network, 9071 open to everyone (OPEN_CONSOLE=ngadmin), 7071 to
192.0.2.0/24 only". `status` compares the table with the written rules ("Firewall"): the missing rule reads "the
rule that opens 9071 to everyone is missing"; with `OPEN_CONSOLE` set back to `no`, the rule still loaded reads "extra rule:
tcp dport 9071 accept", until the next `configure`, which removes it.

**Opened at the end only, its protections verified.** `configure` opens 9071 to the whole network only at its end,
after the modules and the administrators' second factor, when three conditions hold:
- `fluid-ng-2fa` running (`fluid-ng-2fa-config status`);
- each administrator with "second factor required, lockout after 10 wrong codes", read in LDAP: an
  unreadable LDAP does not count as agreement;
- the console rate limit files as the installer writes them ("Console rate limit"): with `ngadmin`, it is
  they that carry the 403 of Zimbra's administration console.

Until then, the table keeps 9071 to `ADMIN_NETWORKS`: "firewall: internal ports closed to the network, console open to …;
9071 kept closed to the rest of the network until its protections are verified (OPEN_CONSOLE=…)". A `configure`
stopped midway, `nginx -t` refusing the rate limit files for example, therefore leaves 9071 closed to the rest of the network. At
the end, the three conditions met, `configure` sets the table again, 9071 open. If one is missing, 9071 stays closed, on
an ALERT line that says which one ("ALERT console: fluid-ng-2fa is not running (…): 9071 closed to the network, except from
ADMIN_NETWORKS (OPEN_CONSOLE=…); '… configure …' will open it, this settled"), and `status` is at fault: the
table is not the one in the answers, and the line of the missing condition says so too.

Already open, all conditions met at the start of `configure`, 9071 stays as it is, nothing is reloaded:
"firewall: already up to date". Open while a condition is missing (an administrator created since the last pass,
`fluid-ng-2fa` stopped, a rate limit file edited), `configure` closes it again at the start, and says so: "ALERT console:
9071 was open to the whole network while …: closed to the network again, except from ADMIN_NETWORKS; configure opens it again at
the end, its protections verified". If a condition drops during the pass, the end closes it likewise. Closing
touches only 9071, for the rest of the network: `ADMIN_NETWORKS` keeps it, so do established connections, and no other port
changes.

**`ngadmin`: Zimbra's administration console stays with `ADMIN_NETWORKS`.** The firewall opens 9071 to everyone; the
proxy, for its part, serves whoever comes from elsewhere only `/ngadmin/` (and `/ngadmin`, which redirects there) and the root, which leads there.
Any other path of 9071 (`/zimbraAdmin/`, `/service/admin/soap`, `/service/preauth`…) answers 403 outside
`ADMIN_NETWORKS` and the loopback. Two additions to the rate limit files ("Console rate limit"):

- in `fluid-ng-console.global.conf`, a `geo` on `$zcsng_client_addr` that is 1 for `127.0.0.0/8`, `::1` and each
  entry of `ADMIN_NETWORKS`, 0 otherwise; then a `map` of `"$zcsng_admin_net:$uri"` that is 0 for `1:` (any path
  from those networks), `0:/ngadmin` followed by `/` or by nothing, and `0:/` exactly; 1 for the rest;
- in `fluid-ng-console.admin.conf`, at `server` level: `if ($zcsng_classic_block) { return 403; }`.

No `allow`/`deny`: they read the peer, and a load balancer declared in `TRUSTED_PROXIES` would pass for the client.
`$uri` is the normalised path, the one the `location` blocks compare: a `..` segment or an escaped slash leads nowhere
other than where it is classed. An address that `geo` cannot read falls into the default, 0: outside.
With `ADMIN_NETWORKS` empty, Zimbra's administration console is served only to the server itself. With `all`, neither `geo`
nor 403: all of 9071 is open. `configure` says so on the rate limit line ("… ; Zimbra's administration console
reserved for ADMIN_NETWORKS, 403 elsewhere"), and `status` compares the files, those lines included.

**Assumed**: that the `geo` of Zimbra's nginx reads an IPv6 address given by a variable, and that the 403 does arrive
before any Zimbra `location` on 9071. `nginx -t` settles the syntax at every `configure`; a test from outside
(Classic in 403, `/ngadmin/` served) will settle the rest.

**The ALERT**, in `check`, `configure`, `status` and `upgrade`'s summary: a warning, neither a refusal nor a fault.

```
ALERT console: 9071 open to the whole network (OPEN_CONSOLE=ngadmin), for /ngadmin/ only, Zimbra's administration console reserved for ADMIN_NETWORKS; the administrators' password is the barrier, with Zimbra's lockout after ten wrong ones
```

With `all`, ", Zimbra's administration console included" follows the parenthesis. With the second factor required
(`ADMIN_SECOND_FACTOR=yes`), the end becomes "the administrators' second factor is the only barrier; 1 administrator(s) of 3
without an enrolled second factor: until then, anyone with their password can enrol it in their place": the administrators
are counted as in "Second factor for administrators", never named; all enrolled, "N administrator(s), each with an enrolled
second factor". Before the installation, `check` says that `ADMIN` will have no second factor, to be enrolled through the
webmail before anything else.

`check` and `configure` say what `configure` does. `status` and `upgrade`'s summary say what the loaded table holds
(`FIREWALL=yes`), always on an ALERT line, with no further fault:
- the 9071 rule loaded: the line above;
- 9071 held closed, a protection missing: "ALERT console: 9071 kept closed to the network, except from ADMIN_NETWORKS
  (OPEN_CONSOLE=…): fluid-ng-2fa is not running (…); '… configure …' will open it, this settled";
- 9071 closed although its protections are there, the rule removed by hand for example: "ALERT console: 9071 open
  to ADMIN_NETWORKS only (OPEN_CONSOLE=…): its protections are there, but the rule that opens it to the whole network
  is not loaded; '… configure …' sets it";
- the table `inet fluid_ng` missing: "ALERT console: table inet fluid_ng not loaded: …".

The fault, for its part, comes from the firewall lines (the table is not the one in the answers) and from the missing protection.
With `FIREWALL=external`, the upstream firewall opens 9071: `status` says the line above.

**The accepted risk.** The whole network reaches the console's login page, and with `all` that of Zimbra's administration
console. By default, the barrier is the administrator's password and Zimbra's lockout: ten wrong passwords lock the
account for an hour ("Account lockout of the administrators"), the rate of each address is bounded to 10 requests per second
("Console rate limit"). Still open to everyone: the locking of an administrator by whoever knows their name (ten wrong
passwords); a password that is weak or reused; with `all`, everything Zimbra serves on 9071 before authentication,
reachable from everywhere instead of `ADMIN_NETWORKS` alone (with `ngadmin`, `/ngadmin/` alone). To put a second barrier in
front of it, `ADMIN_SECOND_FACTOR=yes` ("Second factor for administrators"); `OPEN_CONSOLE=no` keeps the console to
`ADMIN_NETWORKS`; `ngadmin` is better than `all`.

**With the second factor, enrolling then opening** (`ADMIN_SECOND_FACTOR=yes`). The order, on a new installation as on a
migrated fleet:
1. `OPEN_CONSOLE=no`, the console and `fluid-ng-2fa` in `MODULES`, `ADMIN_SECOND_FACTOR=yes`, then `configure`: the second
   factor is required of each administrator;
2. each administrator enrolls it through the webmail (443); `ADMIN` with the password of
   `/root/fluid-ng-installer/admin-password`;
3. `status`: no more "without an enrolled second factor" line, no administrators or open console ALERT;
4. `OPEN_CONSOLE=ngadmin`, then `configure`.

The installer does not refuse to open before step 3: it says so, on the ALERT line, at every `check`, `configure`
and `status`.

**A `/0` in `ADMIN_NETWORKS`** (`0.0.0.0/0`, `::/0`) remains allowed, with its own ALERT in `check`, `configure`,
`status` and `upgrade`'s summary: it also opens 7071 to everyone, and, during an upgrade, all of Zimbra's ports,
25 included ("Closing during an upgrade"). `OPEN_CONSOLE` opens 9071 alone.

```
ALERT ADMIN_NETWORKS: 0.0.0.0/0 ::/0 lets the whole network in on 7071, Zimbra's administration console directly, and on 9071; and, during an upgrade, on every port of Zimbra, 25 included. To open the console alone, OPEN_CONSOLE (docs/installeur.md, 'Console open to the network')
```

**What `status` requires in addition, with the console open** (`OPEN_CONSOLE` other than `no`). The password, with the
lockout, is the barrier on 9071 (the second factor too, when it is required), and whatever bypasses or weakens it is a
`status` fault, on an ALERT line:
- with the second factor required, `fluid-ng-2fa` not running (`fluid-ng-2fa-config status` other than 0): without the extension, the password
  alone opens Zimbra's administration console ("ALERT console open: fluid-ng-2fa is not running …");
  the line says from where, as the firewall holds it at that moment: "to the whole network", or "from ADMIN_NETWORKS; 9071
  kept closed to the rest of the network" when the table `inet fluid_ng` is loaded without the rule that opens 9071; likewise for
  the preauthentication key below; with the console closed, the same failure remains the line "module fluid-ng-2fa: faulty",
  without a fault;
- a domain that carries a preauthentication key (`zimbraPreAuthKey`): `/service/preauth` with `admin=1` gives
  an administrator token without the password. Domains are counted by an LDAP filter on the key's presence
  (`zimbraPreAuthKey=*`, no attribute requested): its value is never read. With `OPEN_CONSOLE=all`, 9071 leads there
  from the whole network: the line says to remove the key (`zmprov md <domain> zimbraPreAuthKey ''`) or to close the
  console. With `ngadmin`, the proxy answers 403 there outside `ADMIN_NETWORKS`: the key remains a fault, since that reserve
  is then all that stops it, and the line says so, with that reason, then says to remove it;
- an administrator with nothing to brake a wrong password (the threshold of 0 of an earlier `configure`, no lockout), or,
  with the second factor required, without "second factor required, lockout after 10 wrong codes"; or an unknown system
  account with an administration flag ("Second factor for administrators"): in front of an open 9071, their password alone
  would be guessed endlessly. Unenrolled administrators are not a fault: the console ALERT counts them;
- the console rate limit files absent or changed ("Console rate limit").

## Console rate limit

With `fluid-ng-admin` in `MODULES`, `configure` limits the rate of 9071 per client address, at the proxy, whether the console
is open to the network or not. Two files of `/etc/fluid-ng/nginx.d`, root, 0644, which also carry, with
`OPEN_CONSOLE=ngadmin`, Zimbra's administration console reserved for `ADMIN_NETWORKS` ("Console open to the
network"):

| File | Where nginx reads it | Content |
|---|---|---|
| `fluid-ng-console.global.conf` | the `http` block (`*.global.conf`, patch 0002 of `zm-nginx-conf`) | `limit_req_zone $zcsng_client_addr zone=zcsng_admin:10m rate=10r/s;` and `limit_conn_zone $zcsng_client_addr zone=zcsng_admin_conn:10m;` |
| `fluid-ng-console.admin.conf` | the `server` blocks of the administration port (`*.admin.conf`, patch 0006) | `limit_req zone=zcsng_admin burst=300 nodelay;`, `limit_conn zcsng_admin_conn 100;`, and `limit_req_status`, `limit_conn_status` at 429 |

Per address: 10 requests per second, a burst of 300 served without waiting, 100 requests in flight; beyond that, 429. All of
9071 counts, `/ngadmin/` like Zimbra's administration console, which pulls dozens of files on opening:
the values let it load, and let several administrators through behind one address. The key is
`$zcsng_client_addr`, the address the proxy believes ("Client address and load balancers"): behind a
load balancer declared in `TRUSTED_PROXIES`, each client has its own, where `$remote_addr` would see only the
load balancer.

The rate limit stops floods, not guessing: 10 requests per second leave hundreds of thousands of attempts
per day. Guessing is handled by the lockout ("Locking on the second factor") and, on `/ngadmin/`, by the
console's login limiter ([fluid-ng-admin.md](fluid-ng-admin.md)).

**`configure`** writes the two files after `zmproxyconfgen`, then `nginx -t` reads them with the rest, and the proxy is
reloaded: "setting: console rate limit bounded per address (9071: 10 requests/s, burst of 300, 100 requests in
flight; beyond that, 429)". Replayed, it rewrites nothing and says nothing. If `nginx -t` refuses, it puts the two files back
as they were (or removes them, if they were not there), reloads nothing and stops: "nginx refuses the
configuration, nothing has been reloaded; console rate limit: … put back as before". Left in place, a refused file
would make the proxy's next restart fail. The copy of the earlier files, in a temporary directory, lives
only until `nginx -t`: removed as soon as it passes, even if `zmproxyctl reload` then fails, or put back in place by
any stop on error before then. With the console out of `MODULES`, it removes them: "setting: console rate limit removed,
the console is not in MODULES"; 9071 then stays closed to the network, except `ADMIN_NETWORKS`, since `OPEN_CONSOLE` requires
the console.

**`status`** compares the two files with what `configure` would write: "console: rate limit bounded per address (…)", or
"ALERT console: the rate limit of 9071 is not bounded as the installer writes it (… missing or changed); '…
configure …' sets them again". A fault with `OPEN_CONSOLE`, an ALERT alone otherwise. A file edited by hand is rewritten at the next
`configure`.

**Assumed**: the `limit_req` and `limit_conn` modules compiled into Zimbra's nginx. nginx compiles them by default,
and `nginx -V` names only those that are removed (`--without-http_limit_req_module`); `nginx -t` settles it at every
`configure`, on a server.

## Client address and load balancers

mailboxd reads the client address from `X-Forwarded-For` when the request comes from an address of
`zimbraMailTrustedIP`.

Our proxy sends a single address, `$zcsng_client_addr`: its peer, unless that peer is declared
in a `*.trusted-proxies` file. In that case, the last address of its
`X-Forwarded-For` counts. The proxy sends neither `X-Forwarded-Port` nor `-Proto`. Zimbra's nginx does not have the realip module: hence the `map` blocks. A module that also relays
the client's address uses `$zcsng_client_addr`.

Behind a load balancer, it must therefore be declared (`TRUSTED_PROXIES`, exact addresses).
Without that declaration, its address appears as the client's.

The server itself (127.0.0.1, ::1 and its address) is always declared, as mailboxd does
in `zimbraMailTrustedIP`. The Fluid-NG modules call Zimbra through the proxy, and pass on
the address of their own client. Without that declaration, the proxy replaced it with the server's:
test of 2026-11-07, `fluid-ng-eas` showed the server's address for `oip`, for a client that came
from elsewhere. Only a local process can present itself with these addresses.

## The hosts file

`install.sh` reads the hosts file itself, not the DNS (`checkRequired` of `util/utilfunc.sh`). It stops, code 1, with
« Installation can not proceeed. Please fix your /etc/hosts file », on a machine whose file has no line
« address name » for the server's name, and on a `127.0.0.1` line whose first name is not `localhost` (MySQL grants its
users to `localhost` only). A new Ubuntu image has `127.0.0.1 localhost` alone, or the line `127.0.1.1 <name>`: the name is
right in the DNS, `check` passed, and `install.sh` stopped half a minute later. That was the first installation on a bare image.

**What the installation does**, on a machine without Zimbra (a machine with Zimbra keeps its file; the upgrade never
writes it):

| State of the file | What `install` does |
|---|---|
| no line for the name | adds the line `<address> <name> <short name>` at the end |
| a `127.x` line holds the name (`127.0.1.1 <name> <short name>`, or the `127.0.0.1` line of Debian and Red Hat) | takes the name and the short name out of that line, whatever other names it holds; a line left with no name goes; adds the line above |
| the line is there, with the machine's address | nothing: the file is not touched, no copy is made |
| the first line that names the server holds another address | **refuses**, before any action, with the line to write |
| the `127.0.0.1` line begins with another name than `localhost` | **refuses**, before any action, with the line to write |

The address is the one the name leads to: the resolver's, or, when the hosts file leads to a loopback address, the DNS
alone (`getent -s dns`); it must be held by the machine. Without it, the refusal is said with the line to write by
hand (« `<the address> <name> <short name>` »). Nothing else of the file changes: comments and the other lines stay as
they were.

**Said before it is done.** `check` writes nothing and says what `install` will do: « hosts file: … the installation writes
it », with the lines taken out and put in. The screens show it on the summary, before « Install », for the name just
typed. `install` writes it into the log: the dated copy of the file, `/etc/hosts.fluid-ng-<date>-<time>`, the lines taken
out and put in, and the way back (`cat <copy> > /etc/hosts`). Played twice, it changes nothing the second time.

**cloud-init.** When cloud-init manages the file (`manage_etc_hosts` true or `template`: the last value wins among
`/etc/cloud/cloud.cfg`, its `cloud.cfg.d` and the configuration cloud-init merged for this instance, user data included), it
rewrites the file at every start out of its template `/etc/cloud/templates/hosts.debian.tmpl`, whose line
`127.0.1.1 {{fqdn}} {{hostname}}` would bring the name back to `127.x` and make the next upgrade refused by the installer's check.
A `manage_etc_hosts: false` in `cloud.cfg.d` does not stop it when the user data say true. The installation therefore
corrects the template: that line becomes `<address> <name> <short name>`, the rest stays, a dated copy is kept
(`<template>.fluid-ng-<date>`, to put it back: `cat <copy> > /etc/cloud/templates/hosts.debian.tmpl`), and it is said. `check`
and the summary of the screens say it before. Without a template, or when it cannot be written, an ALERT gives the line to put in
it. With `manage_etc_hosts: localhost`, cloud-init does not read the template: it adds `127.0.1.1 <name> <short name>` itself at
every start (or the names to the `127.0.1.1` line that is there), so nothing the installer writes stays; `check` and `install` say so in an ALERT
(set `false` where the value that wins is set, or `true`, then the template is corrected), and the template is left alone. cloud-init's configuration is not changed. The template is a configuration file of the `cloud-init` package: when an update of the
package brings a new one, dpkg asks which to keep (an unattended update then leaves `cloud-init` for you to update by hand; the apt of
the installer keeps ours, and the new one is taken by hand).

**Behind a NAT, or without a DNS.** The name should lead to the server's address in the DNS. When it leads to an address the machine does not
hold (a server behind a box or a host's NAT: the DNS says the public address, the machine carries the private one), or to none, and the
machine has a single IPv4 address, the installation takes that address, writes it in the hosts file, and says it in the check and in the
summary (« the DNS leads <name> to X, this server holds Y: normal behind a NAT »). Mail and web from outside then reach the server only
if X is forwarded to it (ports 25, 465, 587, 143, 993, 443, 9071), and, without a DNS, inbound mail waits until the name leads to the
server. With several addresses, the choice is the administrator's: `IP=<address>` in the answers file, or the line by hand
(`check` prints it).

**On a server that has Zimbra**, a start of cloud-init can bring the name back on a `127.x` address: the check of an upgrade then
refuses, changes nothing, and says the commands to paste. The corrected files are prepared in `/root/fluid-ng-installer`; each command
keeps the file of before beside it (`.before-fluid-ng-<time>`), one for the hosts file, and one for cloud-init's template when cloud-init
manages it. A last line restarts Zimbra (`su - zimbra -c 'zmcontrol restart'`): its daemons listen on the address the name led to when
they started. Then run the same command again.

**The other refusals of `install.sh`**, on a machine without Zimbra, that `check` now sees too (they were seen after
half a minute of work): `/usr/bin/perl` absent, neither `rsyslogd` nor `syslog-ng`, `/opt` or `/opt/zimbra` a symbolic
link, less than 100 MB free in `/tmp` or 5 GB under `/opt/zimbra` (or `/opt`), a user `zimbra` that exists with another home
or shell than `/opt/zimbra` and `bash`. The refusals of `install.sh` that only an installed Zimbra reaches (an upgrade) are
those of "Upgrading an installation".

**After a failure.** The screens and the log show the end of `install.sh`'s output, wrapped, with the passwords masked,
even when `install.sh` stopped by itself with no failure line of zmsetup. Run the installer again, without an argument: it
takes up where it stopped. Apt's timers and cron stay suspended until the run reaches its end (`configure` and its `status`), the answers drawn for the services
are gone, and the administrator's password, drawn once, is kept.

## `install.sh` under watch

`install` and `upgrade` run `install.sh` the same way: in the background, under watch. The installer does not wait
forever for an installation: it watches `install.sh` and stops it at a failure line or at the bound.

- **Failure lines.** Every ten seconds, the installer reads the output of `install.sh` and the zmsetup journals of this
  run (`/tmp/zmsetup.<date>.log`, newer than the start). It looks for these lines, from the first to the last:

  | Line | What it says |
  |---|---|
  | `Failed to connect to mysql...giving up!` | zmmyinit cannot reach MariaDB and gives up |
  | `failed. (<code>)` after `Initializing ldap...` | zmldapinit failed |
  | `Configuration failed` | zmsetup failed (`failConfig`) |
  | `UPGRADE FAILED - exiting` | zmupgrade failed |
  | `failed with exit code: <code>.` | LDAP does not start |

  A line found counts as a failure, even if `install.sh` then ends with 0.
- **Limit.** After 90 minutes, `install.sh` is stopped. It usually takes about 40 minutes, and the Ansible role cuts
  `install` at two hours: the installer's limit falls before it, with its message. The time of
  `mariadb-upgrade` does not count in it (next point).
- **`mariadb-upgrade`.** In an upgrade, `zmupgrade` runs it (zm-build 0006): "Running mysql_upgrade..." in the
  zmsetup journal, then "done.", "not needed, …" or "failed …" on a following line. From one major version of
  MariaDB to the next, it converts all the tables: on a large database, this is where the time goes. Stopping it
  halfway would leave a half-converted data directory, which is worse than waiting. While it runs:
  - the 90-minute limit is suspended; it resumes when `mariadb-upgrade` ends, without counting its time;
  - the failure lines are still read every ten seconds, but **nothing is stopped**, neither on a failure line, nor on
    an `INT` or a `TERM`;
  - a heartbeat line every five minutes: the duration, the size of its journal
    (`<zimbra_tmp_directory>/mysql_upgrade.out`) and its last line (table names and phases, no
    secret);
  - its own limit is `MARIADB_UPGRADE_MAX_MIN`, 720 minutes by default. At this limit either, nothing is killed:
    the installer stops waiting and fails, saying that `mariadb-upgrade` is still running, that it has not been stopped,
    where its journal is, and that the snapshot taken after `prepare-upgrade` remains the way back. The same goes for a failure
    line or an `INT` or a `TERM` received during `mariadb-upgrade`. `upgrade` then goes to `waiting-install`,
    without `zmcontrol stop`. `install.sh` does the rest of the upgrade after `mariadb-upgrade`, alone and unwatched,
    behind the closure: stopping zmsetup would leave a half-built Zimbra, which is worse;
  - **resuming**: rerunning `upgrade` on `waiting-install` waits for `install.sh` to end if it is still running (the same
    process, found by its number and its start time), `MARIADB_UPGRADE_MAX_MIN` at most, without stopping anything,
    with a heartbeat line. Then it judges it like a watched `install.sh`: a failure line in its output or in
    the zmsetup journals of this run gives `failed-install`, and the snapshot. Otherwise come the checks after
    `install.sh` ("Steps", step 5, with the MariaDB state file) and the rest of the upgrade. `upgrade`
    never reopens. The extracted archive, where `install.sh` runs from, is kept until the resumption. A wait
    abandoned again keeps `waiting-install`, and `reopen` refuses this state.

  The Ansible role counts both limits in its `upgrade` timeout: 90 minutes, plus `MARIADB_UPGRADE_MAX_MIN`,
  plus half an hour.
- **Stop.** On a failure line, at the limit, or on an `INT` or a `TERM` received by the installer, `install.sh` is
  stopped with everything it still runs, `su` included: `TERM`, then `KILL` fifteen seconds later. The
  services already started are not in this tree and stay as they are. During `mariadb-upgrade`, never.
- **Message.** The installer prints the last twelve lines of the zmsetup journal, then the named failure:
  `install.sh: <what the line says>: "<the line>"; install.sh stopped, with what it was still running (<n>
  processes); see <zmsetup journal> and <install.log>`. These lines are masked before they are printed. Every value of the
  passwords of the answers file becomes `***`, whatever its length. A value of the `localconfig` keys that name a
  password becomes `***` too, from six characters: those that Zimbra generates are longer. With nothing to mask, no line is shown.
- **After `install.sh`.** Once `install.sh` has finished without a failure line, two checks:
  - `mailbox` must be `Running` in `zmcontrol status` (mailboxd may still be starting: five minutes at most);
  - the MariaDB `zimbra` account must answer, with the zmmyinit schema: `db.version` read in
    `zimbra.config`. Its password, read from `localconfig`, goes to the client through an options file read from a
    pipe, never as an argument.

  A failure of either stops `install`, or `upgrade` in `failed-check`.

The test `installeur/essais/install-sh-conteneur.sh` plays all this in a container, on noble and on jammy, with a
fake `install.sh`: a failure line then a child under `su` that never ends, the limit, the other lines, a
`TERM`, and the MariaDB `zimbra` account. For `mariadb-upgrade`, seconds for minutes: longer than the
`install.sh` limit and not stopped, with its heartbeat lines; one that does not end, left running at its own limit;
a failure line and a `TERM` while it runs, without killing anything; a `mariadb-upgrade` failure, after which
the usual stop resumes; the 90-minute limit, after it, without its time; the failure of `upgrade` in
`waiting-install`, without `zmcontrol stop`, while it runs; and the MariaDB state file after `install.sh`.
`mise-a-jour-conteneur.sh` plays the resumption through the command itself: the wait abandoned at the
`mariadb-upgrade` limit (one minute), `reopen` and `configure` refused, `install.sh` finishing alone, then the resumption that
judges it, once on a failure line (`failed-install`), once while it is still running, until the upgrade
is done. `mise-a-jour.sh` runs it after the other tests. The failure-line case
also goes through `fluid-ng-installer install` from start to end, in `mise-a-jour-conteneur.sh`.

## The mail queue

`install.sh`, `configure` and the upgrade restart mailboxd, sometimes several times. As long as its LMTP (7025) is
cut, Postfix defers what goes to it, and holds the destination as dead until `queue_run_delay` and
`minimal_backoff_time` (300 s by default). The mails to the administrator of a new installation waited
up to five minutes this way. This is what the v1 test machine procedure saw, on 2026-11-11, on a test machine: two
test mails deferred while the LMTP was listening again.

At the end of `configure`, so also of `install` and of the upgrade, and at the end of `reopen`, the installer waits
for something to listen on 7025, two minutes at most. Then it runs a single `postqueue -f`, as zimbra, and says
"mail queue: flushed (postqueue -f)". It does not wait for the queue to empty: that of a real server may
rightly keep mail deferred elsewhere. If nothing listens at the limit, or if `postqueue -f` fails, it is an
ALERT, and nothing fails: the queue will restart by itself. Without `postqueue` (no MTA on this server), nothing is
done or said.

The test `installeur/essais/install-sh-conteneur.sh` plays these four cases with a fake `ss` and a fake `postqueue`.

## Tests

On 2026-11-07, on a blank Ubuntu 24.04 test machine (4 vCPU, 8 GB), with the archive
`zcs-10.1.21_GA_2.UBUNTU24_64`:

- `install`: 26 minutes. All services running, HTTPS 200, HTTP 302 to HTTPS. The four
  settings are applied, no sudo warning during the installation, no file that
  belongs to the build user;
- replay of `install`: nothing changes, and mailboxd keeps the same PID;
- `X-Forwarded-For` sent by a client: `oip` is the real address. From a declared load balancer, `X-Forwarded-For: 6.6.6.6, 1.2.3.4`
  gives the last address of the header as the client address. A range in `TRUSTED_PROXIES` is refused as soon as the file is read;
- `/zdocument/x/docbuilder` (ZS-177): 403, whatever the case and the encoding;
- `fluid-ng-eas` module through `MODULES`: `check` refuses as long as the package is missing. Once the package
  is installed, the route answers (401 without credentials), on the default domain as on a domain
  with a virtual name;
- `zmfixperms -extended` leaves `/etc/fluid-ng` to root;
- through `fluid-ng-eas` (zcsng3) as through SOAP, from another machine: the client address is that of the machine. Once the machine is declared a load balancer, it is
  the last address of its header.

The 22.04 archive is built with the same package checks, but its installation is not
tried yet.

Since 2026-11-07, these checks are versioned in `essais/` (see
[fabrication.md](fabrication.md)): `serveur.py` on the server, `exterieur.py` from another
machine. Before the firewall, `E1` showed eleven reachable internal ports. After it, only Zimbra's administration
console answers, from `ADMIN_NETWORKS`, and the replay of `configure` no longer changes anything.

Pitfalls met:
- `install.sh` inherits the umask of whoever runs it. With 077, Zimbra's script wrote the apt key and
  source with 0600, apt refused the repository (`NO_PUBKEY 5234D2B73B6996C7`), then "Unable to
  install packages via apt-get". The installer runs it with 022, and `zcsngConfigureApt` sets the permissions
  itself (0644);
- right after a machine starts, `apt-daily-upgrade` may hold the apt lock:
  the installer waits for it to be free (see "Apt during installation and upgrade").

## Former names

The project was called zcs-ng before it was called Fluid-NG. A server installed under the old name keeps working, and
the installer reads what it left. What the new names replace:

| Former name | Name now |
|---|---|
| `zcs-ng-installer` | `fluid-ng-installer` |
| `/root/zcs-ng.conf` (the answers file) | `/root/fluid-ng.conf`; an old file is still read when it is the only one, and the installer says so once |
| `/root/zcs-ng-installer` (the installer's state) | `/root/fluid-ng-installer`, moved once by the first command that changes something |
| `/etc/zcs-ng` | `/etc/fluid-ng` |
| `APT_REPOSITORY=zcs-ng` | `APT_REPOSITORY=fluid-ng`; the old value is read as the new one |
| the packages `zcs-ng-<module>` | `fluid-ng-<module>`; an empty package under the old name stays beside each module, and pulls the new one |
| the Ansible role `zcs_ng` | `fluid_ng` |
| the Ansible variables `zcs_ng_*` | `fluid_ng_*`; the role refuses any `zcs_ng_*` variable, with a message that says to rename it: there is no fallback |
| the playbook `installeur/ansible/zcs-ng.yml` | `fluid-ng.yml` |
| the inventory group `zcs_ng` (and its `group_vars/zcs_ng/`) | `fluid_ng` |

What the 150a does not change, and an administrator can see: the names of the Zimbra packages, with their `+zcsng` suffix, and of Zimbra's own archive; the apt source and its pin (`sources.list.d/zcs-ng.sources`, `preferences.d/zcs-ng`, origin `zcs-ng`); the key file (`zcs-ng-apt.asc`); the keyring package (`zcs-ng-archive-keyring`, renamed at the next GA).

## Coming from GA 150

A server already in GA 150, brought there by the previous installer, takes the installer of this page (steps 1 to 3). Then
`./fluid-ng-installer full-upgrade` says "nothing to update", since Zimbra is the same, but `status` stays red (the firewall, the
console limit) until `configure` has been run: run it with your answers file, `/root/fluid-ng.conf` (or the former
`/root/zcs-ng.conf`, which the installer still reads when it is alone):

```sh
./fluid-ng-installer configure
./fluid-ng-installer status
```

On the trial server it took 160 seconds, nothing was cut, the firewall stayed active throughout, and `status` was green
afterwards. With the same answers file as before, the service does not stop (`configure` restarts the mail service only when a setting changes). The rest of the upgrades: [the reference](installeur.md), "Upgrading an installation".

## Upgrading an installation

The move to the next GA is done by **`full-upgrade`**: a single command, from reading the server to the checks afterwards.
It leaves access closed; `reopen`, run separately after the tests, opens to everyone.

```sh
# 0. first the fluid-ng tree of the target GA on the server: the installer that runs is its own
# 1. ARCHIVE and ARCHIVE_SHA256 of the new GA, and the FIREWALL line, in the answers file
# 2. snapshot of the machine, running with its memory (or switched off: switch it on again, wait for Zimbra to answer)
# 3. at the terminal, as root:
installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf      # reads everything, asks for "yes", then goes to the summary
# 4. tests from ADMIN_NETWORKS, then decision: point of no return
installeur/fluid-ng-installer reopen /root/fluid-ng.conf            # opens to everyone
```

- **The `FIREWALL` line.** An answers file from a GA before 112 may not carry it; it no longer has a default
  value ("The `FIREWALL` line, with no default value"). At the terminal, `full-upgrade` asks for it; without a
  terminal, the file is refused. So it is set before the window.
- **The ALERT read.** If `full-upgrade` stops at step 1 on an ALERT that step 0 did not report, access is closed
  and Zimbra stopped. You read it, then `full-upgrade --lu` continues, or `reopen` abandons ("A single command:
  `full-upgrade`").
- **Universe.** Since GA 112, `fluid-ng-office-ds` asks for its fonts through `Depends`: the Ubuntu `universe` archive,
  or a mirror, must be reachable with this module (Carlito and Caladea on 22.04, all three on 24.04). Without it, apt
  refuses to install the module instead of doing without silently.

The commands that `full-upgrade` chains each exist on their own: "Appendix: `check`, `prepare-upgrade` and `upgrade`,
one by one", at the end of this chapter. Between the two, this chapter says what the upgrade does, by either
path. What it says of `install.sh`, `zmsetup.pl` and `zmupgrade.pm` is established by reading our
zm-build (GA.4).

### A single server

The installer and its upgrade, `full-upgrade` included, are written for a single server: a Zimbra whose directory
has only one server (`zmprov -l gas`). On a server of a multi-server installation, they would act
as if the machine carried all the roles. The closure of the upgrade would cut it off from the others: it closes
Zimbra's internal ports to everything that is neither the loopback nor `ADMIN_NETWORKS`, whatever `FIREWALL` is.
`FIREWALL=yes` would then close them to the network for good. `status` probes the login page on the machine itself,
`configure` sets up the proxy, the webmail and the modules, and nothing handles the order of the servers (the LDAP master first).

Hence the refusal, before any change, as soon as the directory has more than one server: by `check`, so by `install`,
`prepare-upgrade` and the first step of `full-upgrade`, and by `configure`. "multi-server installation (2 in
the directory: …): the installer takes a single server only, for installation as for upgrade (docs/installeur.md, 'A single server')". Only
lines shaped like a host name count: a line that a profile of the zimbra user would write is not a server. A
server entry left in the directory after a machine was removed counts too: the refusal gives the names. A name
that carries a "_", which a host name does not have, is not counted. An
unreadable list (slapd stopped, `zmprov` refused) is reported by `check` and by `configure`, which carry on;
`prepare-upgrade`, so `full-upgrade`, refuses it before closing anything. A multi-server installation is upgraded
outside this installer; supporting it is a separate piece of work.

### Three paths

| Move | How | Why |
|---|---|---|
| Fix within the same GA (a `+zcsng<n>` revision of a few packages) | apt, from our repository ([maintenance.md](maintenance.md), "Three paths") | no schema, no zmsetup: `install.sh` would bring nothing, and it would purge everything (see below) |
| Next GA (GA.3 to GA.4) | `fluid-ng-installer full-upgrade`, then `reopen` (in the appendix: `prepare-upgrade`, `upgrade`, `reopen`) | `install.sh` of the new archive, then `zmsetup` in upgrade mode, like upstream |
| Next GA that only changes our separate services (webmail, console, EAS, gateway, spell checker) | `fluid-ng-installer full-upgrade` alone: its step 0 takes the services route ("The services route", below) | no Zimbra stop, no closure, no snapshot: apt upgrades these packages, the webmail, the console, EAS, the gateway and the spell checker restart, their health is judged, and the previous packages come back if it does not return |
| Next GA that changes the major version of MariaDB (GA.10 to v1: 10.1 to 11.4) | the same: `full-upgrade` plays the `before` and `after` parts of [migration-mariadb-11.4.md](migration-mariadb-11.4.md); through the appendix, you play them by hand, between the snapshot and `upgrade`, then before `reopen` | `upgrade` refuses the jump without the `before` marker: a slow stop of 10.1 and its verified cold copy |
| zcsplus to Fluid-NG | the same, which recognise zcsplus and follow its route ([migration-zcsplus.md](migration-zcsplus.md), § 6) | Network to FOSS: its packages removed before `install.sh`, with our `zimbra-onlyoffice`, RabbitMQ and Erlang, `fluid-ng-2fa` right after, then what they leave behind (default client, zimlets, `lib/ext`); the choices |

`upgrade` refuses the other cases: same GA number, lower version, Network installation (`zmbackupquery`), or
Network packages outside the zcsplus route (`zimbra-network-*`, `zcsplus-*`, `nalp*`). `check` refuses before them a
multi-server installation ("A single server").

`full-upgrade` also refuses an archive of a GA newer than the installer that reads it, **right from the terminal**, before
choosing the route (the services route sees it too) and before the question of the snapshot name: the archive does not carry
the installer, it comes from the tree on the server, and a tree too old sent to a new archive used to stop late (step 1)
instead of changing nothing. The GA number is read from the name of `ARCHIVE` (`zcs-10.1.21_GA_<n>.…`, as the kits
name it); a name that does not say it passes, and `upgrade_checks` then reads the `zimbra-core` of the archive (same guard, at
step 1). The message says the GA of the archive and the latest one the installer knows: you then need to take the tree of the
installer of the target GA (that of its kit). The latest known number is a constant of
`archive_newer_than_installer`, raised at each GA with the number of the kit's archive (building the kit checks
that they agree (equal for the 24.04 kit; from the next rebuilt Zimbra archive on, the 22.04 one is one below); the constant is inside the function: the generation of `configure` does not move with it).

### A single command: `full-upgrade`

This is the way to upgrade. It is tried on stubs ("Tests", `full-upgrade-essai.sh`), then on test machines
running 22.04: GA 107 to 110 and to 111, and zcsplus to GA 111 on the copy of a server. On 2026-11-25, it
upgraded a production server (a single server), from zcsplus to GA 111, up to `reopen`: 1 min 0 s for step 2
(`before`), 22 min 10 s for step 3 (`upgrade`), 2 min 28 s for step 4 (`after`). These durations belong to that
server; yours depend on the size of the databases and on the network. The commands it chains remain, in the appendix,
and the Ansible role keeps its three stages.

```sh
sudo installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf   # everything, except reopening
sudo installeur/fluid-ng-installer reopen /root/fluid-ng.conf         # separately, after the tests: point of no return
```

**Two routes.** Outside a window, step 0 first chooses the route. When the GA only changes our separate
services, it is the services route ("The services route", below): it upgrades them without stopping Zimbra, without closure
or snapshot, and `reopen` has no reason to be run. Otherwise, it is the full route, described here; its first line says
why ("full route: the archive changes …"). To choose, step 0 may reread the apt lists
(`apt-get update`) and close the trace of an interrupted run of the services route; it changes nothing else.

Before running: the archive, the Fluid-NG tree of the target GA and the answers file are on the server, and
the snapshot is taken, running with its memory (or switched off). The command finds `outils/mariadb/migration-11.4.sh` next to itself, in the tree.
The snapshot is the way back of this route: going back to it loses everything the accounts did between it and the closure
(mail received and sent, calendar, settings, passwords). The messages of the commands say "the snapshot taken after
prepare-upgrade"; `full-upgrade` says, right after, that on this route it is the one that was named to it. With
`ROLE=office`, it refuses: `upgrade` is enough on this machine.

| step | what it runs | stops if |
|---|---|---|
| 0, readings, nothing is changed | `check`; `migration-11.4.sh check` if the installed zimbra-mariadb is 10; the tree is there; the fingerprint of the archive | a non-zero code |
| 0b, zcsplus route | on a zcsplus, `ZCSPLUS_ADDONS` and `ORPHAN_ZIMLETS` must be in the answers file: no question is asked | either is missing |
| 0c, confirmation | repeats the ALERTs of step 0, asks for the snapshot name, waits for "yes" at the terminal | anything other than "yes"; no terminal |
| 1 | `prepare-upgrade` | a non-zero code; an ALERT absent from step 0 |
| 2, if MariaDB changes major version | `migration-11.4.sh before` | a non-zero code, or a `before.fin` without "ok"; an ALERT absent from step 0 |
| 3 | `upgrade` | a non-zero code |
| 4, if MariaDB changes major version | `migration-11.4.sh after` | a non-zero code, or an `after.fin` without "ok" |
| 5 | the summary | — |

- **Each step is today's command**, with its refusals and its states. The MariaDB jump is only known after
  `prepare-upgrade`, which writes it in `etat` (MDB): steps 2 and 4 are decided on it. `full-upgrade` writes nothing
  in `etat`.
- **The ALERTs.** Before `install.sh`, the last point where `reopen` gives everything back, an ALERT of steps 1 or 2 that was not,
  word for word, at step 0 stops: it has never been read. After reading, `full-upgrade --lu <answers>` continues.
  After `install.sh`, none stops: what must stop is already an error there.
- **`MDB_WORK`**: `full-upgrade` reads the migration in its default directory, `/var/tmp/migration-mariadb-11.4`.
  With another one, it refuses: you take the appendix.

**Stopping and resuming: rerun the same command.** The stop repeats the last message of the stopped command, as
it is (its whole output is in `pas-<n>.log`), then the resumption to type.

| stop | what is read | the resumption |
|---|---|---|
| step 0, 0b or 0c | nothing closed | fix, rerun |
| step 1, before the closure | `etat` empty | the last message of `prepare-upgrade` says what it may have changed (apt source, pin, timers); fix, rerun |
| step 1, closure in place | `preparing` | access is closed; `reopen` abandons and reopens |
| step 2 | `prepared`, MDB, `migration-11.4.sh status` and `before.fin` | three cases, below |
| step 3, resumable | `waiting-install`, `failed-removal`, `failed-check`, `failed-packages`, `failed-configure`, `failed-2fa` | fix, rerun: resumes at step 3 |
| step 3, not resumable | `failed-install`, `in-progress` (hard stop) | go back to the named snapshot, nothing else |
| step 4 | `done` | do not reopen; the snapshot, or fix and rerun, which replays `after` |
| after step 4 | `done`, `after` finished | the rerun gives the summary again, without a question |
| restart of the machine | the one from before | nothing restarts by itself; the rerun says the state and the next step |
| after `reopen` | `etat` empty | new run, the snapshot asked for again; same GA: `prepare-upgrade` refuses, and the rerun says it again |

A defect of the installer itself: from `failed-check`, `failed-packages`, `failed-configure` or `failed-2fa`, `install.sh` has run and is
not run again, so a corrected archive is taken to finish, of the same Zimbra version, the same GA or a later one, for the same system.

At step 2, `before` refuses if it finds the marker, the cold copy, `my.cnf.pre-mariadb-11.4` or a running MariaDB.
On the rerun:
- `before.fin` starts with "ok" and the marker is valid: `before` is not replayed;
- none of the four is there: `before` stopped at its checks, it is replayed;
- any other case: nothing is done by itself. The command says, in order, `migration-11.4.sh abandon`, then
  `migration-11.4.sh cleanup --force`, which also erases the journals and the `.fin` files of the migration, then the rerun.

After step 4, `migration-11.4.sh cleanup` erases `after.fin`: a rerun made afterwards for the summary replays
`after`, which stops ("no readings from before"). The summary is then reread in the `sortie.log` of the run that
gave it.

The snapshot name, given at step 0c, is kept by a rerun as long as `etat` names the same run; otherwise it
is asked for again.

**The units of stopped runs.** A stopped run, the intended stop of step 1 included, leaves its unit
"failed" in systemd. With nothing more, the checks after the upgrade (serveur.py I4) would count it as a
unit that failed since the upgrade. So a rerun does `systemctl reset-failed` on the unit of each
previous run that wrote a non-zero code and that systemd keeps "failed": after its "yes", or without a question
when only the summary remains (step 5), so that a stop followed by a rerun of the summary alone does not count either. It
says so, and the files of these runs stay (`rc`, `arret`, `sortie.log`), like their journal. A unit without a
code (killed, refused at the lock) is not touched. If `reset-failed` is refused, it is an ALERT, repeated in the summary.

At a rerun at step 3, the "Then" line of step 0c says what `upgrade` will do according to the state: after
`waiting-install`, the wait for `install.sh` then its judgement; after `failed-removal`, the removal replayed then
`install.sh`; after the other four, a resumption where `install.sh` is not replayed.

**Running alone on the server.** Steps 0 to 0c run at the terminal. After "yes", the command reruns itself in a
transient systemd unit, `fluid-ng-full-upgrade-<YYYYMMDD-HHMMSS>`: `--service-type=exec`, `KillMode=process`
(`waiting-install` leaves `install.sh` running after its step), input closed, PATH, LANG and HOME fixed.
- The unit holds the installer lock from step 1 to step 4. The commands it runs pass
  (FLUIDNG_INSTALLER_VERROU=1); a `configure` alongside is refused.
- At step 3, `upgrade` also receives FLUIDNG_INSTALLER_ROUTE=full-upgrade, which it removes from the environment as soon as
  it has read it: its failure messages then name the rerun of `full-upgrade`, the only one to type on this route.
- It rereads the state before starting, and stops if it has changed since the terminal.
- The terminal only follows: Ctrl-C, an ssh disconnection or a closed terminal stop only the following.
  `full-upgrade --suivre <answers>` resumes it; without a unit running, it shows the output of the last run.
- A second `full-upgrade` while a first one runs is refused, and points to `--suivre`.
- The unit is not stopped: with `KillMode=process`, `systemctl stop` only kills its first shell. The run
  continues under the lock, and `--suivre` nevertheless says "no full-upgrade in progress".
- The output of each step goes to its file, which the unit follows until the end of the command, and not to a pipe:
  a daemon that the step starts (mailboxd, which `configure` restarts) would keep the pipe open, and the step would not
  finish.

**The output**, `/root/fluid-ng-installer/full-upgrade/<YYYYMMDD-HHMMSS>/` (0700), one directory per run. Its
first line names the previous run and the pass. It contains:
- `sortie.log` (0600): everything the terminal saw, then the output of the unit. Nothing goes to the systemd journal;
- `pas-<n>.log`: the output of each step (`pas-0-check.log` and `pas-0-migration.log` at step 0);
- `instantane`, `unite`, `depart`, `passage` (the directory of the `prepare-upgrade` pass), `durees`, `rc` (the code
  of the unit), `arret` (the stop that was said), and the ALERTs: `alertes-pas0`, `alertes-lues`, `alertes-nouvelles`.

**sudo.** A single one, at the start, at the terminal; then everything runs as root, and nothing asks for the password again. As sudo
empties the environment, the command fixes PATH, LANG and HOME. Outside root, it says so in one sentence. Through ssh, you need
`ssh -t`; without a terminal (Ansible, cron), step 0c refuses: this path takes the appendix.

**The summary (step 5)**, in this order:
1. the leading ALERTs: access OPEN, second factor not enforced, SQL error in mailbox.log;
2. the duration of each step;
3. the other ALERTs of the steps;
4. what `status` says, firewall line included ("The three values of `FIREWALL`");
5. the snapshot that counts;
6. the two paths, the output and the pass;
7. the `reopen` line to type, with the time of the closure.

**The ALERTs to expect in the summary, when MariaDB changes major version.** `after` compares its readings with those of
`before`, and Zimbra ran between the two: three ALERTs say the lines that differ, `tables`, `boites` and
`empreintes` ([migration-mariadb-11.4.md](migration-mariadb-11.4.md), "ALERT, to be read"). The copy and the server of
2026-11-25 had 3, 1 and 4; on the copy, they came from the mail queue, rerun and delivered locally in
a single mailbox. They stop nothing: you read them before `reopen`. At GA 111, a fourth, "units failed since
the upgrade", named the unit of the run stopped at step 1; since GA 112, the rerun forgets it, and what remains
under this ALERT is to be looked at.

### The system upgrade (Ubuntu 22.04 to 24.04)

The Fluid-NG GA is installed for one Ubuntu series (zimbra-core `…UBUNTU22.64…` or `…UBUNTU24.64…`). Changing series, with
`do-release-upgrade`, is an action of the system, not of the installer; the installer prepares it and follows it.

**Why hold our packages.** Tried on the copy of a production server moved to GA 134: with nothing held,
`do-release-upgrade` proposes to remove the Zimbra stack (zimbra-core, ldap, mta, proxy, store…) and the modules, with the
jammy libraries they declare (libssl3, libcurl4… which 24.04 renames to `…t64`). With all our packages held
(`apt-mark hold`), the calculation passes: none of ours is removed, the upgrade takes about ten minutes, and **Zimbra as it
is runs on 24.04** (all its services, the modules, no missing library on Zimbra's programs), until
the GA for 24.04 is installed.

1. **`fluid-ng-installer prepare-release-upgrade <answers>`**: checks that the server is on the series of its system (zimbra-core
   installed as UBUNTU22, system on 22.04), that the next series is supported (`SERIES_STEPS`, today 22 to 24) and
   that there are at least 3 GB free under `/` (the upgrade took about 2); holds all the installed zimbra-*, fluid-ng-* and zcs-ng-* (the old name)
   packages; keeps their list in the state (`montee-systeme`, key `TENUS`); says the next two actions. A package already held
   otherwise stays held, and it is said. Nothing else changes: neither Zimbra, nor the apt sources.
   It is run **from the folder of the new version for the next series** (download and extract it first), with the same
   answers file. It refuses, before anything changes, unless that folder's Zimbra archive is for the next series and
   carries a higher number than the installed one: without it nothing could be installed once Ubuntu is upgraded, with
   Zimbra stopped. The installers of GA 158 and earlier do not make this check.
2. **By hand**, with Zimbra stopped: `zmcontrol stop`, `systemctl stop zimbra`, then `do-release-upgrade` (keep the local
   configuration files; refuse the removal of obsolete packages), then the restart it asks for. The installer does not get
   involved. `do-release-upgrade` rewrites `sources.list` and disables the third-party sources, ours included: `prepare-upgrade` takes it back
   (`apt_repository`) before its simulations.
3. **`full-upgrade` with a kit for the system's series whose archive has a higher number than the installed one.** From the next
   rebuilt Zimbra archive on, the 24.04 one is numbered one above the 22.04 one, so the installed GA itself does; with the
   archive of 158 or an earlier one (a later GA that keeps it included), the two share a number and a GA with a new archive
   is needed. An archive of the same number stays refused: `install.sh` only upgrades in place
   if the build number changes, otherwise it purges zimbra-* and the modules. At the check, the holds of `prepare-release-upgrade` are said and accepted; `prepare-upgrade`
   lifts them after its checks and before its apt simulations (they would stop them), and only them: the hold of
   another on a package that the upgrade changes is refused, as on any upgrade; on another, it is said and
   left. This lifting is not undone if a later check refuses: the GA pin then still holds the packages of the
   installed GA at their version, and `prepare-upgrade` is rerun after the fix.

**If the upgrade is abandoned** after the first step (`do-release-upgrade` refused or never run), the holds stay: a following
`full-upgrade` would see them. You lift them with `apt-mark unhold $(sed -n 's/^TENUS=//p' <montee-systeme file of the state>)`,
or by rerunning `full-upgrade` of a GA with a new number, which does it itself.

Between 2 and 3, the server serves mail with the 22.04 stack on 24.04; access is only closed when 3 is started.

### The services route

When a GA only changes our separate services, `full-upgrade` upgrades them without stopping Zimbra: no window, no
closure, no snapshot. Only these packages go up. These services restart, together with those of the list whose install
follows them in the order of `configure` ("Replaying the installs", below). Their health is then judged; if it does not
come back, all the changed services return to their previous version. Step 0 decides it alone, by readings, and the command is
the same:

```sh
sudo installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf
```

**The services** (`SERVICES`, closed list of the installer): `fluid-ng-front` (the webmail), `fluid-ng-admin` (the
console), `fluid-ng-eas`, `fluid-ng-gateway` and `fluid-ng-spell` (the spell checker of Classic). What mailboxd loads
(`fluid-ng-2fa`, `fluid-ng-office`) is not in it, nor `fluid-ng-convert` or `fluid-ng-office-ds`: they stay on the full
route. A module enters the list only through a change of its own. The spell checker entered the list: it has no state to
copy (S1 stops nothing for it), its package replays its own install on an update, and no update of it needs Zimbra
stopped. It has no route in nginx (it listens on the loopback): **its test is its file of settings**,
`/etc/fluid-ng-spell/fluid-ng-spell.conf`, the one its postinst reads, so that a spell checker cut by `remove` makes the route refuse
(like the other services, condition 8): it is neither upgraded nor replayed.

**The empty transition package.** A server moved to the Fluid-NG names keeps, next to each service, the empty package
of the old name (`zcs-ng-front` next to `fluid-ng-front`), which depends exactly on the version of the new one
(`Pre-Depends`). The names in the list above are those from before the renaming; under the `fluid-ng` names, these are the
services `fluid-ng-front`, `-admin`, `-eas`, `-gateway` and `-spell`. The empty package of a service goes up with it and comes back with it in S4
(apt can neither upgrade nor downgrade one without the other): it enters the plan, for its versions and its previous .deb,
and the simulation does not count it as "extra". Its previous .deb is recognised as that of a service (condition 9). It has
no route, no state, no unit, no health: condition 8 does not judge it, nor do S3 and S4, and neither S1 nor S4 copy or
put back any state for it. An empty package that is behind without its
service in the plan stays "behind outside the services": full route.

**The choice, at step 0.** It only takes place outside a window (`etat` empty). An open window resumes the full route
where it was, as before. The first condition that is missing decides:

| | condition | otherwise |
|---|---|---|
| 1 | access is not closed | full route |
| 2 | no interrupted run of this route: no `services-en-cours` trace, or a trace that the closing (below) has just closed | refusal, with the manual return; full route if the archive changes something (condition 3), which says the trace |
| 3 | the archive changes nothing: ARCHIVE verified by ARCHIVE_SHA256, and each package of the archive that dpkg knows installed at the version of the archive, `zimbra-core` included. Its packages are extracted under `/var/tmp`, where twice its size is needed | it changes something: full route. Missing or of another fingerprint: full route, whose step 0 refuses at once, as before. No room under `/var/tmp`, or tar failing: refusal, which says the action; the full route would go as far as the name of a snapshot, then refuse "same GA" |
| 4 | `configure` would set up nothing new: `configure-gen` (below) gives the generation of this installer and the same answers | refusal: `configure`, then `full-upgrade` |
| 5 | `apt-get update` passes | refusal |
| 6 | of our packages behind our repository, all in SERVICES, and no package to align with the repository | none behind: "nothing to update", code 0; others behind: full route |
| 7 | the simulation `apt-get -s install --no-install-recommends --only-upgrade <these packages>` passes, and only upgrades them: no `Remv`, no extra package, no downgrade | simulation failing: refusal; anything other than these upgrades: full route |
| 8 | each changed service is in place and healthy: its route in `/etc/fluid-ng/nginx.d/` (for the spell checker, its file of settings), and `<module>-config status` at 0; likewise for each service whose route will replay the install ("Replaying the installs") | refusal: `status` says the fault, `install` repairs it |
| 9 | the previous package is there, and it is the right one: the .deb of the installed version, once in the apt cache, recognised (below) | refusal: take it again from the publication of the installed GA, into the apt cache |
| 10 | room, under `/root/fluid-ng-installer/full-upgrade/`, for the previous .debs and the previous state | refusal |

The line of step 0 says the route and its reason: "services route: only services change (…); Zimbra does not
stop", or "full route: …". A refusal says "ERROR: services route refused: <the reason>; <what to do>. Nothing has been changed", with
", apart from the closure of the trace, said above" added if a trace was closed. On the same archive, the full route
also refuses ("same GA"): the refusals therefore say the action that makes the services route possible. A GA that
keeps the archive and changes something other than services has no route through the installer, as before; its release note must
say so.

A service whose package is installed, but which is not in `MODULES`, has no route: condition 8 refuses,
and the closing of a trace judges it too. The action that the refusal gives, `install`, would put it back in service. If it must
stay off, remove its package; otherwise, put it back in `MODULES`, then `configure`.

**The previous .deb recognised** (condition 9), against what dpkg has installed:
- Package, Version and Architecture;
- each control member (md5sums, conffiles, preinst, postinst, prerm, postrm), byte for byte, against
  `/var/lib/dpkg/info/<package>.<member>`, and none on one side only;
- the content of the .deb against its md5sums;
- its conffiles against the sums that dpkg keeps (`dpkg-query -W -f='${Conffiles}'`);
- the list of its files against `/var/lib/dpkg/info/<package>.list`, both ways, directories aside.

apt-get keeps in its cache the packages it downloads; only `apt` erases them.

**The confirmation (step 0c)** gives "package: installed → new" for each service, then: "Zimbra is not stopped, access is not
closed, no snapshot is asked for; each changed service restarts on its own, then the install of <the replayed services> is replayed in the
order of configure, which restarts them; if their health does not return, all the changed services go back to their version from before".
With no service to replay, the sentence stays that of before: "each changed service restarts on its own; if its health does not return, all go
back to their version from before". When EAS or the gateway change, it adds what a return loses (below). It waits for "yes" at the terminal; no snapshot name is
asked for. Without a terminal, it refuses, like the full route.

**Steps S1 to S5** run in the same transient unit as the full route, under the same lock, `--suivre`
included. Before S1, the unit rereads: an open window, a trace that has appeared or versions changed since the terminal
stop it, without changing anything. Nothing is written in `etat`: once the route is finished, `install` and `configure` are not
blocked.

| step | what it does | if it fails |
|---|---|---|
| S1 | writes the trace `/root/fluid-ng-installer/services-en-cours` ("DIR=<run>"); copies the previous .debs into `paquets-avant/` and rechecks their sum against that of step 0; for EAS and the gateway, stops what is running of their service and their sockets (noted in `arretes`), so that no connection restarts the service, and copies their state (`/var/lib/fluid-ng-eas`, `/var/lib/fluid-ng-gateway`) into `etat-avant/` with `cp -a`, without reading or saying it | stop: units restarted, copies and trace erased, nothing upgraded, code 1 |
| S2 | a single `apt-get install --no-install-recommends --only-upgrade` of the changed services, without a question, with `NEEDRESTART_SUSPEND=1` (needrestart restarts nothing else), and up to 10 min of waiting for the dpkg lock (`DPkg::Lock::Timeout=600`), which an unattended-upgrades started in the meantime may hold; their postinst replays `<module>-config install`, in dpkg's order; then the units of `arretes` are restarted; then, each package at its new version, the install of the services is replayed in the order of `configure` ("Replaying the installs") | apt in error, a package not at its new version, or a replayed install failing: S4 |
| S3 | health: `<module>-config status` at 0 for each changed service and each replayed service, for up to 60 s. The code of apt is not enough: a postinst swallows the failure of its `install` | S4 |
| S4 | the return of **all** the changed services, healthy or not: for EAS and the gateway, all their units stopped and their state put back from `etat-avant/`; a single `apt-get install --allow-downgrades` of the previous .debs, with the same lock wait; the units of `arretes` restarted; the previous versions back, the install of the services replayed as in S2; versions and health judged again, for the changed and replayed services | leading ALERT "return failed" |
| S5 | the summary: for each service, the previous, target and installed versions; the durations; the return. Then the previous copies erased and the trace closed, except after a failed return | — |

The code of the unit is 0 if S3 passes, 1 otherwise: return done, return failed, or stop at S1. The GA pin only holds
the archive: nothing is to be redone in it.

**Replaying the installs.** Once the packages are installed, in S2 as in S4, the state of the modules must be the one that
`configure` gives, in its order. dpkg configures the packages of a single `apt-get` in its own order, and each
postinst replays the install of its module while the units stopped in S1 are still stopped. Now the install of the webmail
only takes the gateway's socket if it is open at that moment (`FRONT_PASSERELLE=auto`). Upgrading the webmail and
the gateway together therefore left the webmail without the gateway: its status said `passerelle=a_rejouer`, S3
failed, and S4, which redoes the same order, ended in a failed return (GA 118, rehearsal A). `configure` does not have this
flaw, since it installs the gateway before the webmail.

The route therefore replays `<module>-config install`, as `configure` plays it (umask 022, without arguments), for each service:
- of SERVICES;
- that `configure` installs (`MODULES`), in the order of `configure`: the console, the gateway, then the rest in
  the order of `MODULES` (the webmail first with OFFICE);
- starting from the first service of the plan in this order;
- with its route, like its postinst: a module cut by `remove` does not come back.

The services before it, in this order, read nothing that has changed. Each output goes to `services.log` of the run,
and a line says the replayed services. The replay costs one more restart, including for an unchanged service that
follows in the order: step 0c names it. The modules outside SERVICES are not replayed: the route changes none of them,
and a module whose install would read a service of the list enters the list through a change of its own. `fluid-ng-office`
writes its settings in `options.conf` of the webmail, which the install of the webmail rereads: replayed, it does not undo them.

**What a return loses.** The state of EAS and of the gateway (device sync state, authorisations given, opaque
key) goes back to that of S1: what they have written since is lost. Step 0c says it beforehand, for each module of the
plan that has a state. The summary says it afterwards, for each module whose state was copied in S1, whether its units
ran or not (a socket restarted after S2 may have written it). The key is never read, displayed or put in the summary,
only copied.

**An interrupted run** between S1 and S5 (unit killed, machine restarted) leaves the trace, which names its directory. It
is not in `etat`, and blocks neither `install` nor `configure`. The next `full-upgrade` closes it, under the lock,
before choosing the route. The directory that the trace names must be a run of `full-upgrade`
(`/root/fluid-ng-installer/full-upgrade/<YYYYMMDD-HHMMSS>`), since its copies are going to be erased; otherwise, refusal: read
it, then erase it by hand. Then:
1. if `dpkg --audit` says nothing and each package of the plan is at its previous version (the run was interrupted before
   S2, or in S4 once the previous .debs were installed, or a return was made by hand), the units stopped in S1 are
   restarted, then the install of the services is replayed in the order of `configure`, as in S2; a replayed install
   failing makes the services not healthy;
2. then the services are judged: `dpkg --audit` empty, each package of SERVICES installed as "ii", and its status at 0,
   awaited for up to 60 s as in S3. Healthy, the trace goes into the interrupted run (`coupe-vue`), its previous copies
   are erased, the line says so, and the choice goes on. Otherwise, condition 2 refuses, and gives the manual return on
   this run: the commands of S4, then `full-upgrade`, which closes the trace.

On the full route, step 0 says the trace by an ALERT: "this route reinstalls the modules at their GA version; the state from before that launch is not put back". It is written in
`pas-0-services.log`, so in `alertes-pas0`, and step 0c repeats it with the other ALERTs of step 0. The route does not refuse,
since it puts everything back. At its end, after step 4, it closes the trace if the services are healthy; otherwise an ALERT says so, in the summary.

**configure-gen** (`/root/fluid-ng-installer/configure-gen`, 0600) says what the last successful `configure` set up:
- `gen <n>`: the generation of `configure` in the installer that ran it;
- `reponse <KEY> <sha256>`: one line per key of the answers file, default values applied (`FIREWALL` may be
  written in the file by the installer: the sum of the file would be worthless), except ARCHIVE and ARCHIVE_SHA256, which
  condition 3 judges. Only sums are written, never a value; a refusal names the changed keys.

It is written after each successful `configure`: the `configure` and `install` commands, and `upgrade` after its own
`configure`, which covers the full route. If it cannot be written, it is an ALERT and not an error: the services route
will ask for a `configure`. A server whose last `configure` comes from an installer from before this file (GA 116 and
earlier) does not have it: the first services route there asks for a `configure`.

**The generation.** The `CONFIGURE_GENS` table of the installer has one "`<gen> <sum>`" line per generation; the
last is its own. The sum (`CONFIGURE_SUM`) covers what decides what `configure` sets up:
- all the text outside the functions, except the table;
- `configure`, and each function whose name appears as a word in the text of a function already taken, strings
  included, step by step. This is wide on purpose: one name too many only costs one more `configure`;
- empty lines and comment-only lines are removed, except in a heredoc, kept whole.

`configure-gen-essai.sh` ("Tests") recomputes it and fails if it is not that of the last line: changing
what the sum covers forces adding a line. **A new line of `CONFIGURE_GENS` means "configure
first"**: the release note of the GA that adds it says so, since the services route will ask for `configure` there, then
`full-upgrade`. `configure` does not stop Zimbra; it replays `<module>-config install` of each module. Generation 1
is that of GA 117.

**The output**, in the run directory (the same as for the full route):
- `services`: the plan of step 0, one line per service (package, installed version, target version, previous .deb, its
  sum);
- `services-apt-update.log`, `services.simulation`: the apt readings of step 0;
- `pas-0-services.log`: the ALERT of a trace, on the full route;
- `depart` ("services"), `unite`, `rc`, `sortie.log`, as for the full route;
- `arretes`: the units that S1 stopped, "module unit…" per line;
- `paquets-avant/` and `etat-avant/` (0700): the previous copies, erased in S5 except after a failed return;
- `services.log` (systemctl) and `services-apt.log` (apt of S2 and S4);
- `coupe-vue`: the trace of an interrupted run, closed later.

**After the summary**, what the release note of each GA that went through this route takes up:
- code 0: nothing to do;
- code 1 with "Return: done": the services are at their previous version and healthy. Do not rerun `full-upgrade`
  before knowing the cause: it would take the same version again, and do the return again;
- leading ALERT "return failed": Zimbra is running, the named module is faulty, and no snapshot exists for this
  case. `<module>-config status` says the fault. The trace and the previous copies stay: rerun, `full-upgrade` gives the
  manual return. `<module>-config remove` cuts this module without stopping Zimbra;
- refusal of condition 4: the `configure` it gives, then `full-upgrade`.

### What `install.sh` does in an upgrade

- **`-s`** (software only) installs the packages then stops before `zmsetup`. We do not use it: it is
  `zmsetup` that passes the version steps (`zmupgrade`), redeploys the zimlets and restarts.
- **Detection**: `checkExistingInstall` lists the installed packages. With an answers file, no
  question is asked: `UPGRADE` and `INSTALL_PACKAGES` come from the file (`getInstallPackages` is only called
  interactively), and the LDAP validation of `verifyUpgrade` is skipped.
- **Apt source**: `configurePackageServer`, so `zcsngConfigureApt` of the new archive.
- **Packages** (`installPackages`): download of those of the repository, then `saveExistingConfig` copies into
  `/opt/zimbra/.saveconfig` the `localconfig`, `config.save`, the keystore, `cacerts`, the keys and certificates of
  smtpd, slapd and of the authority. Then, `removeExistingInstall` stops Zimbra (`zmcontrol stop`), exports LDAP
  (`zmslapcat` to `data/ldap/ldap.bak`, and the accesslog), removes the `%zimbra` line from sudoers and the deployed
  webapps. What follows depends on the GA number:
  - **different numbers** (3 against 4; read in the version of `zimbra-core`, `10.1.21.GA.4.UBUNTU22.64+zcsng1`):
    upgrade in place, `dpkg -i --auto-deconfigure` of the packages of the archive, `apt-get install -y` of the others;
  - **same number**: `apt-get purge zimbra-*`, then reinstallation. Apt removes with them everything that depends on them:
    `fluid-ng-2fa` and the other modules. This is why `upgrade` refuses the same GA.
  - This number is that of the Zimbra archive. A Fluid-NG GA may keep the archive of the previous one (110 keeps
    that of 109): on a 110, the refusal says "GA 109", with the installed version of `zimbra-core`.
- **After the packages**: `restoreExistingConfig` and `restoreCerts`, then `zmsetup.pl -c <answers>`.
- **`zmsetup` in an upgrade**: `.install_history` tells it that it is not a new installation.
  - Its default values come from `localconfig` and LDAP (`setDefaultsFromLocalConfig`, `setLdapDefaults`), and
    the answers file only replaces the keys it carries. Hence a minimal file, see below.
  - `zmupgrade::upgrade("10.1.21_GA_3", "10.1.21_GA_4")` stops Zimbra, starts MariaDB and LDAP, runs
    `zmcertmgr createca` and `deployca -localonly`, then `mysql_upgrade` (see "MariaDB and `mysql_upgrade`"). It
    passes the schema steps (none after 10.0), then the attribute upgrade on the LDAP master.
  - `applyConfig` goes through each step again with the values in place. In FOSS, `removeNetworkComponents` removes the
    Network zimlets, including `com_zimbra_two_factor_auth`, and nothing in `lib/ext`.
  - The configuration is written in `/opt/zimbra/config.<pid>`, without the passwords.
  - With `STARTSERVERS="yes"` come TLS 1.3, the JDK 17 options, `zmcontrol start`, the deployment of the zimlets
    and a restart of mailboxd. Without this setting, all this is skipped: we leave it at `yes`.
  - After it, a service that was installed and inactive before `install.sh`, and active after, is put back to inactive (removed from
    `zimbraServiceEnabled`, stopped by the script that `zmcontrol` associates with it), according to the survey of the server taken by
    `prepare-upgrade`.
- **What nothing touches** in `install.sh`, `zmsetup` and `zmupgrade`: `/opt/zimbra/lib/ext/fluid-ng-2fa`,
  `/etc/fluid-ng`, the `inet fluid_ng` table, `/root/fluid-ng-installer`. The `fluid-ng-*` packages are not touched
  either, except in the case of the purge. `zmiptables -u` is only called if it exists: FOSS does not ship it.

### What is kept

| What | How |
|---|---|
| `localconfig`, certificates, keystore, `cacerts` | `.saveconfig`, put back by `install.sh` |
| Accounts, domains, settings (LDAP), MariaDB database, messages, index | no package writes them; `zmupgrade` has no step in 10.1 |
| Our settings (`zimbraMailTrustedIP`, `zimbraPublicService*`, `zimbraVersionCheckInterval`, HSTS, the login page of the webmail) | in LDAP; `configure`, replayed after `zmsetup`, puts them back if they moved. **Not the TLS settings** (marker: "The TLS settings and their marker"), whose two empty `main.cf` keys are put back at each `configure` |
| Module routes (`/etc/fluid-ng/nginx.d/*`) | files without a package, in a directory of `zimbra-proxy`: dpkg leaves them; `zmsetup` regenerates nginx, which includes them |
| nginx templates | **rewritten** by the new `zimbra-proxy`, as upstream does: a manual edit is lost |
| `fluid-ng-*` modules | packages unchanged; `configure` replays `<module>-config install` |
| Link of `fluid-ng-2fa` | unchanged; checked after the start (below) |
| Firewall | `/etc/fluid-ng/pare-feu.nft` and its unit, outside `/opt/zimbra` |
| Settings of the installer | `/root/fluid-ng-installer` and the answers file, unchanged |
| Apt source, key, pin | rewritten by `zcsngConfigureApt` of the new archive, identical if `APT_REPOSITORY` does not change; with `APT_KEY`, the test key instead of that of the archive |
| List and pin of the GA packages | kept by `prepare-upgrade`; `upgrade` takes the list again from the new archive, then `configure` rewrites the pin at the new versions |

### Steps

What `prepare-upgrade` and `upgrade` do, whether `full-upgrade` runs them or you type them (appendix), then `reopen`.
The state is in `/root/fluid-ng-installer/maj/etat`, and each pass has its directory,
`/root/fluid-ng-installer/maj/<YYYYMMDD-HHMMSS>/` (0700).

**Lock.** A lock, `/root/fluid-ng-installer/verrou`, prevents two simultaneous passes, except for `check` and
`status`.
- It is `flock -o` that holds it, then reruns the installer without the descriptor. What a pass runs (install.sh,
  `zmcontrol`, and through them slapd, mailboxd and the other daemons) therefore does not inherit it.
- Before, an `exec 9> verrou` let it through into the daemons. These kept the lock as long as they ran,
  and every following pass was refused (seen on the test machine at the second try).
- Terminal disconnections (`HUP`) are ignored as soon as the lock is taken, by `flock` too: it must not die
  while releasing the lock under a pass that continues.

**During the window**, from `prepare-upgrade` to `reopen`, `install` and `configure` refuse before touching anything:
- as long as `etat` carries a step, whichever it is (`prepared`, `in-progress`, `failed-*`, `done`). The message points
  to `upgrade` or to `reopen`;
- or when access is closed with no known state;
- because `configure` would set the apt source of the `zimbra-core` in place over that of the new archive, and
  its settings on a stopped Zimbra. `upgrade` replays `configure` itself;
- `check` and `status` remain allowed.

**`prepare-upgrade <answers>`**, with Zimbra running:

1. The checks of `check`, then:
   - apt and dpkg idle (otherwise refusal, see "Apt during installation and upgrade");
   - the fingerprint of the archive (`ARCHIVE_SHA256`);
   - the same Ubuntu series as the host;
   - FOSS 10.1 installed, whose GA of the archive is higher, with a different number;
   - all the services running;
   - the disk space;
   - no `zimbra-*` package installed outside the installer's list (otherwise, `INSTALL_PACKAGES` would forget it);
   - no package left with its configuration only ("rc", removed, not purged) among `zimbra-dnscache`, `-convertd`,
     `-archiving`, `-onlyoffice` and `-license-daemon` (`RC_PURGE_FIRST`): the upgrade wants them purged before
     `install.sh`. The refusal gives `dpkg --purge`, after a snapshot. The purge plays a `postrm` that has not been read
     here: nothing is promised about the package's data. The zcsplus route purges by itself those it removes;
   - Zextras must not be installed outside a package, by its own installer: a jar of `lib/ext/zextras`, or a
     deployed `com_zextras_*` zimlet whose zip no package owns (under `zimlets` or `zimlets-network`). apt
     would have nothing to remove. The refusal says to remove it beforehand, with Zimbra running, after a snapshot, with the tool that
     installed it; this tool is not read here, and nothing is promised about its data. This also holds on the zcsplus
     route;
   - the other jars that no package owns, one level under `lib/ext`, where mailboxd loads its extensions:
     an ALERT, not a refusal, so as not to stop a server on a leftover that nobody has seen. It names each
     directory, with its number of jars: the v1 mailboxd will load them. The `fluid-ng-*` directories are excluded,
     since the link `fluid-ng-2fa/zetatwofactorauth.jar`, set by `fluid-ng-2fa-config`, has no package. A
     `zm-ssdb-ephemeral-store-*.jar` of `com_zimbra_ssdb_ephemeral_store`, left by an older version, is
     said on an information line, without an ALERT: `zimbra-core` replaces it in the upgrade. This directory and this name
     only: any other jar without a package keeps the ALERT;
   - an installed `zimbra-extension-*` that neither the archive nor the zcsplus route takes: an ALERT too. It stays at
     its version, and the ALERT names its extension in `lib/ext` if it installs one;
   - MariaDB: the state file (`mariadb_upgrade_info`, otherwise `mysql_upgrade_info`), if it exists, carries the
     server version ("MariaDB and `mysql_upgrade`").
2. **Versions**: no package of the archive lower than the one that is installed.
3. **Two-factor authentication**: the state of `fluid-ng-2fa-config status` is read, and `upgrade` will require the same.
   `0` means expected; `3` (absent) with enrolled accounts (`zimbraTwoFactorAuthEnabled=TRUE`) gives an
   alert. Any other code is refused.
4. **Apt source and simulation**: the previous source, key and pin are copied. The apt timers are
   suspended and we wait for apt to be free. Then `zcsngConfigureApt` of the new archive sets them, and the apt
   lists are **always reread** (`apt-get update`), even when the source has not changed: stale
   lists would give false simulations. A failure stops `prepare-upgrade` and names it: the code of apt, an
   error, or a warning that leaves old lists in use (download or signature failing) or that
   concerns our address. The MariaDB that the upgrade brings then comes from these lists, and a change of major
   version is noted ("MariaDB from one major version to the next"). Two simulations follow, in the order
   of `install.sh`:
   - **the components**: `install.sh` (`Util/modules/packages.sh`) follows the `zimbra-*` dependencies of the packages
     it upgrades, through the files of the archive. Those that have no file there, the `*-components`,
     it first asks of the repository **by name**, with `apt-get install -y`. Named, a package goes to
     its candidate. With the pin of `APT_REPOSITORY=fluid-ng`, that is ours, even lower than the one that is installed.
     `apt-get -y` then stops on the downgrade, with Zimbra already stopped. `prepare-upgrade` makes the same request
     in `apt-get -s`, and refuses, naming the packages, if apt would downgrade one, remove one or not find
     one. The simulation is kept in `simulation-apt-composants`, in the pass directory. A package of the
     repository that depends on a package of the archive comes after the files, as `install.sh` does it;
   - **the packages of the archive** already installed, with `apt-get -s install`, with those that only the archive carries and
     on which they depend, as `install.sh` takes them. No `Remv` and no downgrade must appear, and a
     refusal names the packages. A module whose dependency would no longer hold would be removed: this is where it
     is seen, before anything has been stopped. A file of the archive at the very version of the installed one, with other
     bytes (a rebuild of the same sources), is not a downgrade: apt classes it among the
     `DOWNGRADED` when the installed one has taken the fingerprint of a repository that serves the old bytes, because it then
     orders two objects of the same version by their place in its list. `install.sh` installs the files of the archive
     with `dpkg -i`, which reinstalls a package at its version. The simulation names them ("including N reinstalled at the same version (different bytes, dpkg -i reinstalls them)")
     and passes; a real downgrade stays refused;
   - **our packages behind the repository**, which `upgrade` will upgrade ("Our packages up to date", below), outside the
     packages of the new archive, in the order of `upgrade`. Our `zimbra-*` on the installed GA, since they
     go up before `install.sh`: `apt-get -s install --only-upgrade`, refused on a downgrade or a removal, kept
     in `simulation-paquets`. Our modules (`fluid-ng-*`) with the simulation of `install.sh` above, since they
     go up after: the files of the new archive, which apt takes above the GA pin, then our `zimbra-*`
     behind and the modules. It is kept in `simulation-paquets-modules`, and refused on a removal or on a
     downgrade that the simulation of `install.sh` does not accept. A module that would ask for a package of the new
     archive that the server does not have, and that our repository does not offer, is refused here: it is installed separately, once the upgrade
     is done. Then our `zimbra-*` **above the repository**: those whose
     revision alone differs, `upgrade` will align them. The alignment is simulated likewise
     (`simulation-paquets-alignement`), and refused on a removal or on any other downgrade. The others are
     kept, each said by an ALERT, and held at their version by the pin of the kept packages, written before all the
     simulations ("Above our repository", below);
   - **the obsolete packages** that `upgrade` will purge, with their version, and those it will keep, with the reason
     ("Obsolete packages", below). The survey is kept in `paquets-obsoletes`.
5. `etat` goes to `preparing`, with the fingerprint of the archive, the two versions, the packages, the state of the
   two-factor authentication and the MariaDB jump if there is one (`MDB`). Then come the **closure** and the survey (readable, otherwise refusal), the **backups**,
   `mysql_upgrade_info` if it is missing, `zimbra.service` skipped at boot ("`zimbra.service` during the window",
   below), and `zmcontrol stop`. We then check that slapd, MariaDB, mailboxd, nginx, memcached, clamd and opendkim are
   really stopped.
6. `etat` goes to `prepared`. The message invites you to take the snapshot, then gives the command of `upgrade` and that
   which abandons (`reopen`). With a MariaDB jump, it says the order: the snapshot, the first part of the
   migration without restarting, then `upgrade`.

**`upgrade <answers>`**:

1. `etat` must be `prepared`, for the same archive, with the closure in place and no Zimbra daemon
   running. This last point is confirmed over a bounded window, not at a single glance: a job of the zimbra crontab
   (`zmstatuslog` every two minutes, and others) starts a `java` for a few seconds even with Zimbra stopped, which a single
   reading would take for a restart; a real restart, on the other hand, keeps its daemons running
   without interruption, and the refusal holds. A machine boot during the window does not restart Zimbra,
   `zimbra.service` being skipped there; a manual `zmcontrol start` or `/etc/init.d/zimbra start` restarts it, and
   `upgrade` refuses it. With a MariaDB jump
   noted by `prepare-upgrade`, the marker of the first part of the migration must be valid
   ("MariaDB from one major version to the next"). Otherwise, refusal, without changing anything. Once these checks have passed, from
   `prepared` only (`failed-removal` included), the drop-in of `zimbra.service` is put back, if it had been removed.
2. Terminal disconnections (`HUP`) are ignored, by `install.sh` too: a lost SSH session does not cut
   the upgrade in two. `tmux` or `screen` remain advised, to follow its end. `etat` goes to
   `in-progress`. The archive is verified again, then extracted.
3. We wait for apt to be free (`wait_apt`). Our `zimbra-*` behind the repository, outside the archive, go up
   first, and those that are above, at the same upstream version, are aligned on it. Zimbra has been stopped since
   `prepare-upgrade` ("Our packages up to date" and "Above our repository", below). Then the drop-in of
   `zimbra.service` is removed: from `install.sh` on, Zimbra comes back with the machine. Then `install.sh`, with
   a umask of 022, on a minimal answers file without any secret:
   ```
   HOSTNAME  UPGRADE="yes"  REMOVE="no"  STARTSERVERS="yes"  EXPANDMENU="no"  VERSIONUPDATECHECK="FALSE"
   INSTALL_PACKAGES="<the installed packages, in installation order>"
   USE_ZIMBRA_PACKAGE_SERVER, ZCSNG_APT, ZCSNG_APT_URI   (as at installation)
   ```
   `HOSTNAME` is that of the answers file, verified equal to `zimbra_server_hostname` by `prepare-upgrade`. A
   write that fails (the file, its mode, a line) stops the upgrade at this step, before `install.sh`.
   All the rest (HTTP mode, proxy, passwords, MTA networks) comes from the installation in place.
4. `install.sh` is watched ("`install.sh` under watch"): a zmsetup failure line or the 90-minute limit
   stop it, with a named message, except during `mariadb-upgrade`, which nothing stops. Whatever the result, the `zmsetup` journals left in `/tmp` go
   to 0600. If `install.sh` fails: `zmcontrol stop`, `etat` goes to `failed-install`, access
   stays closed, and the message points to the snapshot. A failure earlier, before `install.sh` (extraction of the archive,
   answers file, wait for apt, upgrade of our packages from the repository, guard, removal of the drop-in of `zimbra.service`),
   leads by caution to the same state and the same rollback; the message names the step and says that `install.sh` did not
   run. The guard, "guard: safe state before `install.sh`", runs as root right before it, with Zimbra stopped: it is
   the text of `guard_text`, written for this GA; its lines of code are never edited in the installer, and
   its comments say what it checks. It only prints owners, modes, types,
   paths, accounts and the key names of its refused list. If it passes, the old `/opt/zimbra/.saveconfig`
   is set aside without being read, under `.saveconfig.garde-<UTC date>`, to root in 700; `install.sh` makes it again. Otherwise,
   nothing has changed, and the upgrade stops at this step, with Zimbra still skipped at boot. Rerunning
   `install.sh` on a half-done upgrade is the ground of
   "Recovering from upgrade failure" of upstream: the installer does not attempt it. Left running during
   `mariadb-upgrade`, `install.sh` leads to `waiting-install`, and `upgrade` rerun resumes it ("`install.sh`
   under watch").
5. Checks: version of `zimbra-core`, `zmcontrol -v` ("Release 10.1.21.GA.4.UBUNTU22.64+zcsng1 UBUNTU22_64 FOSS
   edition.", with dots), and `CONFIG SESSION COMPLETE` after the last
   `CONFIG SESSION START` of `.install_history`. Then `mailbox` `Running` in `zmcontrol status`, and the MariaDB
   `zimbra` account answering ("`install.sh` under watch"). With a MariaDB jump noted by `prepare-upgrade`,
   the server and its state file (`mariadb_upgrade_info`) must be at the new version: otherwise,
   `mariadb-upgrade` has not finished, and `upgrade` stops, naming it.
6. **Our packages up to date**: the GA pin set, what remains of our packages behind the repository goes up, the
   `zimbra-*` with Zimbra stopped for the time of the upgrade, then the `fluid-ng-*` with Zimbra running. None of ours must
   remain behind, except a package held by the administrator ("Our packages up to date", below). None must
   remain above the repository at the same upstream version; those that are kept are repeated as an ALERT and counted in
   the summary ("Above our repository", below). A failure gives
   `failed-packages`. Then the **obsolete packages**, judged again, are purged one by one ("Obsolete packages",
   below); a refused purge is an ALERT, not a failure.
7. `configure`: apt source (taken this time from the installed `zimbra-core`), firewall, settings, routes, modules,
   each at its new version. It comes before the two-factor authentication, because it may restart mailboxd:
   the check is only valid after the last restart.
8. **Two-factor authentication** (below).
9. **Comparison** of the survey from before with the one from after: number of domains, accounts, aliases, lists and
   groups, classes of service, and `db.version`. A difference is a failure. The mail filter's system accounts that this
   upgrade's `configure` made (above) are left out of the count, by their names, noted in the state (`TRAIN_MADE`): any
   other difference, an account lost included, stays a failure. The total number of LDAP entries is
   recorded without being judged (a new zimlet adds some). An attribute of the server, of the global configuration or of the
   domain that has changed, outside version attributes, is reported (`attributs-*.ecart`).
   - The two surveys are compared sorted (`LC_ALL=C sort`): the values of a multi-valued LDAP attribute
     have no order. On the test machine, `zimbraServiceEnabled` and `zimbraServiceInstalled` came back in another
     order and counted for nothing.
   - A value added, removed or changed always counts: for example `zimbraPreviousEphemeralBackendURL`, which
     `zmupgrade` sets.
   - The **failed systemd units** (`systemctl --failed`) are recorded at both times (`releve-*.failed`). A
     unit failed after, and not before, is an ALERT of the checks: "ALERT units failed since the upgrade: …". Those that already were failed
     before are repeated in parentheses, without an alert. It is not a failure:
     the upgrade is done, and the unit is read with `systemctl status`. Without systemd (a container), nothing is
     recorded.
10. `status`, with the HTTP check repeated (below). The `lib/ext` jars that no package owns are repeated
   as an ALERT in the checks, as `prepare-upgrade` says them: a module removed by the zcsplus route may
   leave some, installed by its scripts outside its package, and mailboxd has just loaded them. `etat` goes to `done`.
   Access opens to `ADMIN_NETWORKS` only, for the time of the tests (`essais/apt.py`, `essais/serveur.py`,
   `essais/exterieur.py`); with a `/0`, to every address of its family, and the summary says so ("Closing during the
   upgrade", below). The message summarises the checks and gives the exact command of `reopen`.

After `failed-packages`, `failed-configure`, `failed-2fa` or `failed-check`, the cause fixed, `upgrade` resumes without
rerunning `install.sh`. It starts Zimbra behind the closure, then goes through steps 5 to 10 again. After `failed-removal`
(zcsplus route: the removal of its packages failed, before `install.sh`), it resumes as after `prepared`: the
removal replayed, then `install.sh`.

**`reopen <answers>`**: opening is a human decision, after reading the summary and the tests.
- after `done`: checks the services and the two-factor authentication, then removes the closure and puts back the apt
  timers;
- after `prepared` or `preparing` (abandon before `upgrade`): the drop-in of `zimbra.service` removed, then
  `zmcontrol start`, the same checks, then the closure is removed and the timers put back. On the zcsplus route, apt is first put back as before
  `prepare-upgrade` ("zcsplus to Fluid-NG");
- after `waiting-install`: refusal; the message says to rerun `upgrade`, which waits for `install.sh` and judges it;
- after `in-progress` or `failed-*`: refusal, see "Rollback". The message says what follows: after `failed-removal`,
  rerun `upgrade`, which replays the removal of the zcsplus packages, or the snapshot; after `failed-check`,
  `failed-packages`, `failed-configure` or `failed-2fa`, "After the fix, rerun <upgrade>: install.sh will not be replayed"; after
  `failed-install`, that `install.sh` failed, or the step before it failed, and that you must go back to
  the snapshot; after `in-progress`, that an upgrade was interrupted on the way, and the same. `upgrade_failed`
  says likewise at the moment of the failure.

`etat` then joins the pass directory. `status` indicates the closure as long as it is in place, and counts it
as a fault.

**HTTP check.** Right after a start of mailboxd, the proxy answers 502 or 504 for a while. On 2026-11-08, the
GA.4 noble installation ended on a 504, while a minute later the page answered 200. `status`
therefore asks again every 5 s, for 180 s at most. It says after how long the answer came,
and counts as a fault an HTTPS without 2xx or 3xx. Port 80 is judged according to `zimbraReverseProxyMailMode`
(the server's, or the global one): in `redirect`, the one our installation sets, a redirect is needed;
in `https`, the proxy does not open port 80, and `status` says it closed without waiting; in `http`, `both` or
`mixed`, a 2xx or 3xx is needed. An upgrade keeps the mode that the administrator chose: on 2026-11-21,
the copy of a zcsplus installation in `https` failed the check, which wanted a redirect. This holds for
`install`, `configure` and `upgrade`. A `zmcontrol status` that answers nothing also counts as a fault:
before, it passed for "all running".

**In the window, without web probes.** Before `install.sh`, Zimbra is stopped on purpose, and `etat` says so: `prepared`,
`failed-removal`, or `failed-install` at a step before `install.sh` (`FAILED_STEP`). In these states, and with at least one service
stopped, `status` probes neither HTTPS nor HTTP. It says so: "update window: Zimbra stopped, web probes
skipped". Before, it waited 180 s on each for a proxy that was stopped too: more than six minutes on a test machine, on
2026-11-22, after a machine start in the window.
- The return code does not change: 1, for the stopped services and for the closure.
- Zimbra started by hand in the window, all services running: the probes, as elsewhere.
- Outside these states, nothing changes, `preparing` included: `prepare-upgrade` failed there, most often before its
  `zmcontrol stop`.

### Our packages up to date

Rule of the maintainer (2026-11-09): **we only ship up-to-date packages**. An upgrade by the installer leaves none
of our packages behind our repository. On the GA.6 → GA.7 test machine, without it, 125 of ours had stayed behind
the repository (and 10 of Ubuntu's), including Zimbra's aspell 0.60.8: nothing asked for 0.60.8.3 of patch 0057 of our
recipes, and `install.sh` only asks the repository for the components that the packages of the archive name.

**Our packages**: the installed `zimbra-*` and `fluid-ng-*` whose candidate is higher and comes from our repository
(priority 1001, the pin of `zcsngConfigureApt`). Those of the GA stay out of the count: the GA pin holds them at
their version, and `install.sh` brings them. A package in "pi" or "ri" counts, `apt-get install` puts it back to install.
A held package (`apt-mark hold`, "hi") is a decision of the administrator: it is named ("held by the administrator") and
left.

**Ubuntu's packages** are not ours: Zimbra's installer does not upgrade them. Their fixes follow
Ubuntu's path (`unattended-upgrades`, or the administrator).

**How**:
- `prepare-upgrade` simulates the upgrade, outside the packages of the new archive, in the order of `upgrade`: our
  `zimbra-*` on the installed GA (`apt-get -s install --only-upgrade`), our modules with the files of the new
  archive, which the GA pin does not hold. It refuses before closing anything if apt would downgrade or remove a
  package;
- `upgrade` upgrades our `zimbra-*` outside the archive (components, libraries, Perl, aspell) **before `install.sh`**:
  Zimbra is already stopped by `prepare-upgrade`, and these are libraries it uses. It is one stop and one
  restart fewer than after `install.sh`, and `install.sh` finds the components it asks for already at our version;
- after `install.sh` and the GA pin, what remains behind goes up: the `zimbra-*` with Zimbra stopped then restarted
  (`zmcontrol stop`, apt, `zmcontrol start`), then the `fluid-ng-*` with Zimbra running, because the postinst of an
  active module reconfigures it. `configure`, which follows, replays the installation of each module at its new version;
- each upgrade is simulated first, refused on a downgrade or a removal, and done with `apt-get install
  --only-upgrade`, without a question (`--force-confdef --force-confold`). The journal is `paquets-depot.log`, in the
  pass directory;
- then a recount: it must fall to zero, held packages aside. Otherwise, `failed-packages`. A line says
  how many packages went up.

`status` says an ALERT, without making it a fault, when one of our packages is behind: the count and the first five
names. Without the list of the GA packages (a server installed before it), it does not count: those of the
archive would pass for behind, while apt is not their path.

The same upgrade (`repo_up` in the installer: simulation, `zimbra-*` then `fluid-ng-*`, recount) will serve
maintenance between two GAs, the security fixes of third parties ([maintenance.md](maintenance.md)). It does not
have a command of its own yet.

### Above our repository

A `zimbra-*` may be installed **higher** than our repository: taken from the Zimbra mirror before the switch to
ours, or built by Zimbra from a more recent revision of the same source. On the jammy GA.6 → GA.8 test machine
(2026-11-09), zimbra-aspell-ca was at 2.1.5.1-1zimbra8.8b1, our candidate at 2.1.5.1-1zimbra8.7b1+zcsng1. The
pin of our repository (1001) designates it all the same: `apt-get upgrade` would downgrade it without a word.

**Rule**:
- **same upstream version**, only the Debian revision differs (the part after the last "-", the epoch
  aside): `upgrade` aligns the package on our repository. It is the same source, built by Zimbra or by us;
- **higher upstream version**: kept, with an ALERT. Downgrading it could change an on-disk format or a
  soname: it is our recipe that must go up;
- **the packages that keep data on disk**, `zimbra-mariadb*`, `zimbra-openldap*`, `zimbra-lmdb*` and
  `zimbra-bdb*`, are never aligned, even at an equal upstream version: a build option may change the
  format of their files. Kept, with an ALERT. The list is closed: nothing else enters it without proof;
- the packages of the GA stay out of the count: the GA pin (1002) holds them at their installed version, which
  stays their candidate;
- the `fluid-ng-*` too: a module installed from a file above the repository is the administrator's choice.

**How**:
- `prepare-upgrade` simulates the alignment (`apt-get -s install --allow-downgrades package=version…`, kept in
  `simulation-paquets-alignement`). It refuses before closing anything if apt would remove a package, or downgrade
  another one than those being aligned: a downgrade that brings another is no longer a matter of revision. It
  names those it will align, and says each kept package with an ALERT, with its reason;
- `upgrade` aligns in the same window as the upgrade of the `zimbra-*`, before `install.sh`, with Zimbra stopped
  (`apt-get install --allow-downgrades`, without a question). Both simulations pass beforehand. A line names the
  aligned packages, with both versions;
- after `install.sh`, the recount of `repo_up` holds for them too: a package still above at the same upstream
  version gives `failed-packages`, and the kept packages are repeated. The line of the summary adds "N aligned with the repository" and
  "G kept above (ALERT above)";
- `configure` aligns nothing, but rewrites the pin of the kept packages;
- `status` says an ALERT that counts and names the packages above that `apt-get upgrade` would downgrade, with both
  versions, and another for those that the pin holds.

**The pin of the kept packages**: a kept package stays above our repository, whose pin (1001) designates it all the same.
Any `apt-get` that touches it therefore downgrades it: `apt-get upgrade` by hand, but also that of `install.sh`, if it
names it or if a package it asks for wants it lower.

**On noble, without any dependency.** Since apt 2.5.2 (noble has 2.8, jammy 2.4), installing or upgrading a
binary package sends the other installed binaries of the same source to their candidate, when that candidate comes from the
same version of the source: this is the option `APT::Get::Upgrade-By-Source-Package`, true by default
(`apt-pkg/depcache.cc`, `MarkInstall_UpgradeOtherBinaries`). A package already up to date that enters the transaction
is enough. apt does not look at whether this candidate is lower than the installed one, and our pin makes that of the repository the
candidate.

On the GA.9 → GA.10 test machine (noble, 2026-11-10), a `zimbra-lmdb` installed above the repository was thus downgraded by
the simulation of the components, and `prepare-upgrade` stopped on it. The packages that `install.sh` asks for were
all up to date, and no dependency wanted `zimbra-lmdb` lower. But `zimbra-openldap-lib` entered the
transaction, and `zimbra-lmdb`, of the same source (openldap), followed it (`Debug::pkgDepCache::AutoInstall`:
"Upgrading zimbra-lmdb … due to zimbra-openldap-lib").

On noble, the pin of the kept packages is therefore the only defence: the option applies to any `apt-get` that does not turn it off,
that of `install.sh` and that of the administrator included. The simulations of the installer leave it active, like
`install.sh`: they must see what it will see.

Hence:
- `/etc/apt/preferences.d/00-fluid-ng-above` (0644), one paragraph per kept package, `Pin: version <installed>`,
  `Pin-Priority: 1002`. apt keeps the installed version as candidate; a version requested by name
  (`package=version`, the alignment) always passes. The file is read before `00-fluid-ng-ga`, and the two never name
  the same package: those of the GA are outside the count;
- `prepare-upgrade` writes it before its simulations, and leaves it if a check refuses afterwards: it moves
  nothing, and also holds against an `apt-get` by hand. `upgrade` makes it again before the upgrade of the `zimbra-*`, `configure`
  after reading the index. A package that was aligned, given back to the repository by hand or overtaken by it leaves it; with no kept
  package, the file disappears;
- the packages above are counted by reading apt without this file (`apt-cache policy` with a copy of
  `preferences.d` that does not have it): otherwise the pin would hide what it holds, and what the repository has overtaken;
- when a dependency wants a package kept elsewhere than at its version (`=`, `<<`, a `Breaks` or a `Conflicts`),
  apt can no longer downgrade it. The simulation (components, archive, upgrade or alignment) fails, and the installer
  refuses before any closure, naming the dependency and the version held ("refusal, a package kept above our repository, which 00-fluid-ng-above holds at its version, is wanted elsewhere: …"). It is for the administrator
  to decide: make the recipe go up, or bring the package back to the repository's version;
- `status` names those that the pin holds, in a separate ALERT, since it is the recipe that must go up. It also reports
  a drifting pin, which holds at this version a package that is no longer kept, and which `configure` rewrites. It finally judges
  what apt does with the pin (`apt-cache policy`), as for the GA;
- **rollback**: erase the file. You go back to the earlier behaviour: `apt-get upgrade` would downgrade the
  kept packages.

The mechanism remains useful once our recipes are up to date: a server that comes from zcsplus or from the Zimbra mirror
arrives with Zimbra packages more recent than ours ([migration-zcsplus.md](migration-zcsplus.md)).
`essais/apt.py`, point 8, names those of ours that `apt-get dist-upgrade` would downgrade, and fails on them.

### Obsolete packages

A server installed with Zimbra 8.7 keeps packages that nothing carries any more: log tools and
libraries from 2016, with no possible upgrade, in `/opt/zimbra/common`. No archive and no source of
Fluid-NG has them any more, and a new installation does not install them. The upgrade purges them, on a **closed list**
(`OBSOLETE_PACKAGES` of the installer, never a pattern), judged in this order:
`zimbra-amavis-logwatch`, `zimbra-postfix-logwatch`, `zimbra-prepflog`, `zimbra-freetype-lib`, `zimbra-libart-lib`,
`zimbra-libpng-lib`. freetype goes before the libpng it asks for.

An installed package of the list is only purged under four conditions:
- **no apt source carries it**: `apt-cache policy` only knows `/var/lib/dpkg/status` for it. A package that a
  source carries is not dead: apt keeps it up to date;
- **no installed package depends on it** (`Depends`, `Pre-Depends`), those that will be purged before it aside;
- **its libraries**: no ELF file of `/opt/zimbra` asks for (`NEEDED`) the name (`SONAME`) of one of the
  libraries of the package. The ELF headers are read by the installer itself, as `readelf -d` shows them, without
  binutils, which a minimal Ubuntu does not have. The data directories (`data`, `store`, `index`, `redolog`, `backup`,
  `log`, `db/data`) are not walked. The files of the packages purged before it do not count; those of a
  kept package do;
- **its programs** (those of its `bin/` and `sbin/`): no script of `/opt/zimbra/bin`, `libexec` or `conf`, nor the
  zimbra crontab, names them.

**`prepare-upgrade`** says, before closing anything, what will be purged, with the version, and what will be kept, with the
reason: "obsolete packages: zimbra-libpng-lib 1.6.23-1zimbra8.7b1.22.04, purged by upgrade", "… kept,
/opt/zimbra/bin/x (libart_lgpl_2.so.2) requires it". **`upgrade`** judges again, after `install.sh` and the upgrade
of our packages, before `configure`, then purges one by one (`dpkg --purge`, journal `purge-obsoletes.log` of the pass).
A package kept by a condition, or whose purge dpkg refuses, is said by an ALERT, and the upgrade continues.
A purge refused by dpkg leaves the package selected for purge: its selection goes back to `install`. The summary
of the upgrade says "obsolete packages: N purged, M kept".

**`status`** says, more widely, each installed `zimbra-*` that no apt source carries, outside the packages of the
installed GA (its archive brought them): "ALERT packages without source: …". `prepare-upgrade` says it too,
before closing anything, outside the new archive, the obsolete packages and what the zcsplus route removes
("zcsplus to Fluid-NG"): a RabbitMQ or an Erlang that it keeps, because another package depends on it, stays
named there. The closed list only grows on
what is seen on a real server. Without the list of the GA packages, nothing is said: those of the archive would
be in it. `essais/apt.py`, point 7, likewise names all the packages outside our repository, without truncating the list.
### Recommends of the modules

GA 110 and 111 installed the modules with apt's `Recommends`, Ubuntu's default setting. The LibreOffice of
`fluid-ng-convert` pulled in a chain that a mail server has no use for: `libreoffice-common` recommends
`xdg-utils`, which recommends `libfile-mimeinfo-perl`; a dependency of the latter recommends a terminal, `tilix`, which
pulls in GTK 3; with them come mesa, `x11-utils` and a Perl web stack. On a copy of a jammy server moved to
GA 111: 135 packages held only by a `Recommends`, all installed by the modules' `apt-get`.

**Since GA 112, nothing installs them**:
- the installer's `apt-get install` commands pass `--no-install-recommends`, simulations included: the zcsplus route,
  the office packages, the upgrade and the alignment of our repository's packages;
- `install.sh`, which calls apt itself, runs under `APT_CONFIG`. This variable, for it and what it starts
  only, names `apt-sans-recommends.conf` in the installer's state (`APT::Install-Recommends "0";`). apt reads
  this file before `apt.conf.d`, which may say the opposite: `apt-config`, under the same environment, must say
  `false`. Otherwise, or if `APT_CONFIG` is already set, `install.sh` runs as before, and an ALERT says so;
- the Ansible role installs the modules with `install_recommends: false`.

What a module needs goes in its `Depends`, not in its `Recommends`: the three fonts of the Document Server
(`fonts-crosextra-carlito`, `fonts-crosextra-caladea`, `fonts-liberation2`, the metrics of Calibri, Cambria, Arial,
Times New Roman and Courier New) have been in those of `fluid-ng-office-ds` since 10.0.0.169-zcsng5, and stay installed on
the office machine.

**`upgrade` removes what is left**, after the obsolete packages, before `configure`. A package goes only under four
conditions:
- it is in the **closed list** of its series (`RECOMMENDS_GONE_JAMMY` in the installer: the 135 of the copy, minus
  the two that the conversion of `fluid-ng-convert` needs, `libreoffice-math` for a formula in a Writer document and
  `poppler-data` for the CJK text of a PDF, in its `Depends` since 0.1.4-zcsng3; 133). noble has no
  list yet: nothing is removed there;
- it is installed, and **only a `Recommends` holds it**: it is among the `Remv` lines of
  `apt-get -s -o APT::AutoRemove::RecommendsImportant=0 autoremove`. A package that another one requires through `Depends`
  is not there;
- **an apt transaction that installed a `fluid-ng-*` package installed it**, according to apt's history (`history.log` and its
  rotations). A package of the list installed earlier, by the administrator or by Ubuntu, stays, and this is said. With no
  readable history, or with no transaction of our modules, nothing goes, and an ALERT names what would have gone
  ("To silence it", below);
- **the simulation** `apt-get -s remove` of these packages removes nothing else and installs nothing. Otherwise, nothing goes,
  and an ALERT says why.

The removal is done by `apt-get remove` (not `purge`), with the run's log `recommends-retrait.log`. The list
removed, with versions, is in `recommends-retires`. The summary says "Recommends: N package(s) removed in
S s". An apt failure is reported by an ALERT, and the upgrade goes on. No global autoremove: it would
also remove 81 packages of the Ubuntu base that only a `Recommends` holds, among them snapd and unattended-upgrades.

**To silence it** (the "nothing removed" ALERT comes back at every upgrade): read the names it cites, then either
remove them, `apt-get -s remove` first, or keep them with `apt-mark manual` on these names, after which apt no longer
says they can be removed.

**Rollback**: `apt-get install` of the names in `recommends-retires`, then `apt-mark auto` on the same ones, without which apt
would take them for packages installed by hand. Or the snapshot.

### Empty packages of transition

The renaming left, beside each module, an empty package under its old name (`zcs-ng-<module>`, revision `zcsng1`,
no maintainer script): it carried the upgrade from the old names. Once the module (`fluid-ng-<module>`) is installed
beside it, it has no use left, and a console or an `apt list` shows each module twice. `upgrade` removes them
(`transition_remove`), after the Recommends and before `configure`. The two roads that never take `upgrade` call it too: the services route (after S3, the services healthy, and only then) and the Document Server's role (`office_role_upgrade`), so that the same rule holds on every machine. One goes only when all of it holds: it is
installed; its `fluid-ng-<module>` is installed; its revision is `zcsng1`; it has no `preinst`, `postinst`, `prerm`
or `postrm`, so its removal cannot stop a module or delete a system account, a setting or a datum; and `apt-get -s remove`
removes nothing else and installs nothing, or the pass says an ALERT and removes nothing. The `fluid-ng-<module>`
that apt installed as a dependency of the empty package is marked manual first, so that no later `autoremove`
takes the module; the names marked are in `transition-marques-manuel` of the run's directory. The list with the
versions is in `transition-retires`. A second pass finds none ("empty packages of transition: none left") and calls
no apt-get. The way back: `apt-get install` of the names of `transition-retires`, or the snapshot.

### Closing during an upgrade

Access is closed from `prepare-upgrade` to `reopen`. This is not a convenience: it is what makes the snapshot lossless,
and what covers two-factor authentication at boot.
- The nftables table `inet fluid_ng_maintenance` lives in `/etc/fluid-ng/maintenance.nft`, and
  `fluid-ng-maintenance.service` reloads it when the machine boots, after `nftables.service` like the
  firewall, and after a `systemctl start nftables` through its drop-in ("Firewall"): a reboot in the middle of an
  upgrade keeps it closed. `status` checks the loaded table, not
  only the file: a file without its table gives "ALERT access: … access is OPEN".
- It drops the Zimbra ports (25, 80, 110, 143, 443, 465, 587, 993, 995, 7071, 9071, and the internal ranges of
  "Firewall") and lets the loopback through. The installer's probes, which go through the server's address,
  also go through `lo`. SSH and the rest follow the host's rules.
- It applies with `FIREWALL=no` or `external` as with `FIREWALL=yes`: `nft` is therefore required to upgrade,
  whatever the value. `check` asks for it only with `yes`; with the other two, `prepare-upgrade` refuses
  right after `check`, before changing anything.
- **Port 25 is closed too.** Sending servers keep the mail in their queue and retry; a
  return to the snapshot therefore loses nothing. But the closing must stay short, in the order of an hour.
  - An MTA retries for days: 5 days by default in Postfix (`maximal_queue_lifetime`).
  - Many nevertheless warn the sender after a few hours (`delay_warning_time`, and the equivalent
    elsewhere).
  - The large providers space out their retries, and the mail then arrives late by as much.
  Beyond a few hours, everything stays queued at the others, senders receive delay notices,
  and a closing of several days ends in rejections.
- `ADMIN_NETWORKS` comes in only after the two-factor authentication check (step 9 of `upgrade`).
- **What gets through, said in one sentence**, read from the closing's rules. `prepare-upgrade` and `upgrade` say it
  when they set the closing, the summary of `upgrade` says it again, `etat` keeps it (`ACCESS`) for the Ansible role, and
  `status` says it after "access: upgrade closure since … (state '…'):". Three cases:
  - `closed to everyone (port 25 included), except the loopback`: from `prepare-upgrade` to the end of `upgrade`, and
    afterwards, if `ADMIN_NETWORKS` is empty;
  - `closed (port 25 included), except from ADMIN_NETWORKS (…)`: after `upgrade`, with `ADMIN_NETWORKS` restricted;
  - `open to everyone by ADMIN_NETWORKS (…), in IPv4 and in IPv6`: after `upgrade`, when `ADMIN_NETWORKS` holds a
    `/0` of each family (`0.0.0.0/0`, `::/0`). The closing then holds nobody back, port 25 included:
    users get back in as soon as `upgrade` ends, before the checks and `reopen`. With a `/0` of one family only,
    the sentence says so for it ("open to any IPv4 address by ADMIN_NETWORKS (…)") and says what stays closed
    in the other.

  The sentence describes the rules the installer wrote (`/etc/fluid-ng/maintenance.nft`), not the table loaded in
  nft. An `inet fluid_ng_maintenance` table changed by hand, or other nft rules set alongside, do not show in it.

### Apt during installation and upgrade

On 2026-11-08, on the noble test machine, `apt-daily-upgrade.timer` started by itself while an upgrade was being prepared.
dpkg worked for ten minutes (15 Ubuntu packages, none of Zimbra), holding the lock. An apt simulation made at that
moment would have judged a system in the middle of changing, and `install.sh`, which calls `apt-get` all the way through, would have
hit the lock halfway.

**Who holds apt** (`apt_busy`):
- the locks `/var/lib/dpkg/lock-frontend`, `/var/lib/dpkg/lock` and `/var/lib/apt/lists/lock`. Apt and dpkg
  take them with `fcntl`, which `flock` does not see. The probe opens each one for reading, without creating it, and asks the
  kernel who would prevent a write lock from being set on it (`F_GETLK`): it takes nothing. Up to GA 107, it
  took it for an instant, and an apt starting at that instant failed on "Could not get lock". `fuser`, when
  psmisc is there, names who holds them;
- `apt-daily.service` and `apt-daily-upgrade.service` while running: they hold no lock while they
  download or compute. `unattended-upgrades.service` is not one of them: it waits for the machine's shutdown, and it
  is active all the time;
- `unattended-upgrade` started by hand.

**`prepare-upgrade` refuses to start** if one of them is working, right after the checks of `check`, saying
which one, and without having changed anything. Just run it again when apt has finished.

**The apt timers are suspended** during the window (`apt-daily.timer` for the lists,
`apt-daily-upgrade.timer` for unattended-upgrades):
- by an installer drop-in, `/etc/systemd/system/<timer>.d/fluid-ng-installer.conf`, then
  `systemctl stop`. The drop-in carries `ConditionPathExists=!` on itself: as long as it is there, systemd skips the
  timer, at boot as at a `systemctl start`. A reboot therefore keeps it stopped, like the closing.
  It is no longer a mask (up to GA 107, `systemctl mask --now`): enabling and masking remain up to the
  administrator, and `reopen` reads again what they did during the window;
- what they were (`is-enabled`, `is-active`) is noted once, in `etat`: `APT_TIMERS=apt-daily.timer:enabled:active
  apt-daily-upgrade.timer:enabled:active`, with `APT_TIMERS_HOW=drop-in`. A resumed `upgrade`, a second run
  or a return to a snapshot taken during the window keep this first survey;
- `prepare-upgrade` suspends them before the apt source and the simulation (step 4), then waits for apt to be free. If it
  fails before `etat` goes to `preparing`, nothing is closed or stopped: they are put back at once. After that,
  they stay suspended, and a line says so;
- `upgrade` suspends them again when it starts, if a reboot or a hand had given them back. A failure leaves them
  suspended, with the line that says so and the commands to put them back by hand;
- `reopen` puts them back as they were, after `done` as after an abandon: it removes the drop-ins, and starts again
  those that were running. A timer that the administrator had masked or stopped before the survey stays so. A
  timer masked or disabled during the window as well: `reopen` reads `is-enabled` again before restarting,
  and says so ("left stopped"). The survey is then erased, before `etat` joins the run's directory. A
  survey without `APT_TIMERS_HOW` comes from an installer that masked: those that were not masked at the survey
  are then unmasked, as before;
- `status` reports the suspended timers, where the survey comes from, and what they were.

**`cron.service` during the window.** During the window, the installer suspends `cron.service`: the
system's cron jobs, zimbra's included, do not run while Zimbra is stopped or being
configured. zimbra's crontab is not the place to do it: `zmsetup` rewrites it during the installation. The
daemon is therefore suspended with the apt timers, on the same model:
- a drop-in `/etc/systemd/system/cron.service.d/fluid-ng-installer.conf` (`ConditionPathExists=!` on itself), then
  `systemctl stop cron.service`; a reboot does not start it again. `crontab -u zimbra`, which `zmsetup` runs, does not
  need the daemon;
- what it was is noted once, in the same survey as the timers: `CRON_UNIT=active` (or `inactive`,
  `absent`, `in-cron`). Only an active cron is stopped and put back;
- **no system cron job runs during the window**, not only zimbra's. The systemd timers
  other than apt's (logrotate, man-db, e2scrub…) are not touched;
- `prepare-upgrade` suspends it with the timers; **`upgrade` puts nothing back**: cron stays stopped from `prepare-upgrade`
  to `reopen`, reads before the reopening included. `reopen` puts it back, after `done` as after an abandon, at the same
  place as the timers: drop-in removed, cron started again if it was running and if the administrator did not mask
  or disable it during the window (it then stays stopped, and this is said). `install` puts it back at its end
  (`install_done`);
- a failure leaves the "to put back" line with the command: `rm -f /etc/systemd/system/cron.service.d/fluid-ng-installer.conf
  && systemctl daemon-reload && systemctl start cron.service`. `status` reports cron as suspended as long as the survey and the
  drop-in are there. A restoration that `reopen` does not obtain leaves `reopen`'s ALERT line, with this command;
- **when run by a cron job**, the installer is in the control group of `cron.service`. Its `KillMode` is
  `process` on jammy and on noble (read on a jammy test machine and in noble's `cron` package): a stop kills only the daemon,
  not the jobs it started, and the installer carries on. If the `KillMode` is not `process`, or could not be read,
  the installer run by cron leaves cron running (`CRON_UNIT=in-cron`) and an ALERT says so;
- none of this makes the installation fail: a refusal is an ALERT.

**The final summary reads LDAP once more.** The administrator accounts that the final summaries read all go through
`ldap_user_ids`: `admin_status`, which says "ALERT administrators: not counted, LDAP unreadable", and
`console_open_alert`. When `BILAN_FIN` is set, a read that fails is made again once, ten seconds later,
before saying `erreur`. `BILAN_FIN` is set for the final `status` of `upgrade` (`status mise-a-jour`), the `status`
of step 5 of `full-upgrade`, the `status` that follows `install`, and `console_release`. An ordinary `status` says what it
reads, right away. At worst, with LDAP silent: ten more seconds per read, four reads for `admin_status`.

**`zimbra.service` during the window.** When the machine boots, `zimbra.service`, the unit that systemd derives from
`/etc/init.d/zimbra`, runs `zmcontrol start`. A boot between `prepare-upgrade` and `install.sh`, or the return to
a cold snapshot taken after `prepare-upgrade`, would start the old Zimbra again behind the closing, and `upgrade`
would refuse ("Zimbra is running again since prepare-upgrade"). The unit is therefore skipped during this time, like the timers:
- `prepare-upgrade` sets, right before `zmcontrol stop`, the drop-in
  `/etc/systemd/system/zimbra.service.d/fluid-ng-installer.conf`, which carries `ConditionPathExists=!` on itself, then
  `daemon-reload`. As long as it is there, systemd skips the unit, at boot as at a `systemctl start zimbra`: neither
  starts Zimbra. `zmcontrol start` and `/etc/init.d/zimbra start` run by hand are not
  affected, and `upgrade` still refuses a Zimbra started by hand;
- what the unit was is noted once in `etat`: `ZIMBRA_UNIT=<ActiveState>`, usually `active`, or
  `absent` when systemd does not load it. When absent, nothing is set, neither by `prepare-upgrade` nor by `upgrade`, and
  a line says so;
- `status` and `check` say it during the upgrade: "zimbra.service: skipped at boot until install.sh
  (<drop-in>); until then, 'systemctl start zimbra' starts nothing, zmcontrol start and /etc/init.d/zimbra start
  do". With no upgrade under way, the same drop-in is an ALERT, and a fault for `status`: Zimbra would not
  start with the machine. The line gives `reopen`, or the two commands to run by hand;
- the drop-in is removed by `upgrade`, right before `install.sh`: it is a named step, whose failure gives
  `failed-install` and the return to the snapshot. It is also removed by `reopen` after `prepared` or `preparing`, before
  `zmcontrol start`, and by `reopen` without a state, if one is left. By hand:
  `rm -f /etc/systemd/system/zimbra.service.d/fluid-ng-installer.conf && systemctl daemon-reload`. `upgrade` sets it again
  only from `prepared` (`failed-removal` included): its resumptions after `install.sh` no longer touch it, and
  Zimbra must come back with the machine;
- a unit skipped at a boot stays inactive, even once Zimbra is started outside it, by `install.sh` or
  `zmcontrol start`, and the machine's shutdown would not run its `stop`. When the survey says `active`, the
  drop-in is gone and the unit is inactive, `upgrade`, with Zimbra checked running just before `done`, and
  `reopen`, after the services check, start it again with `systemctl start zimbra` (a `zmcontrol start` on a
  Zimbra that is running), and say so: "zimbra.service: made active again, as before the upgrade". A refusal is an
  ALERT, with the command, without failure: the service is running, only the unit's `stop` at the next shutdown of the machine
  is at stake.

The drop-in changes nothing in the MariaDB migration: its first part is still done without a reboot
("MariaDB from one major version to the next").

**At installation**, the timers are suspended from the extraction of the archive to the end of `configure`, after the
last step that calls apt, and the survey is in `/root/fluid-ng-installer/apt-minuteries`. `install` typed alone runs
`configure` itself and gives them back at its end. The screens run `install`, the modules' step (`apt-modules`) and
`configure`, then `status`: they stay suspended from the first to the end of the last, and a resumed modules' step
suspends them again. If `install.sh`, the modules' step or `configure` fails, they stay suspended, and the line says
what puts them back, or gives the commands to run by hand.

Here, the installer waits for apt instead of refusing: a new machine runs `apt-daily` right after its first boot, and
a timer that is late starts as soon as it is given back. **Ubuntu's automatic updates** (`apt-daily`,
`apt-daily-upgrade`, `unattended-upgrades`) are named, waited for as long as they run (two hours at most), said once a
minute, and the installer goes on by itself when they end: there is nothing to do. Any other holder of apt is waited
for ten minutes. `status` typed on its own waits thirty seconds for either, then says "not checked".

**`configure` also waits for apt to be free** (`wait_apt`), before setting the apt source: `zcsngConfigureApt` runs
`apt-get update`, which fails at once on a held lock. This is true of `configure` run alone, where the timers are
as the administrator left them, as of the one in `install` and `upgrade`. With `APT_REPOSITORY=no`, apt
is not touched, and nothing waits. `reopen` goes through neither apt nor dpkg after putting the timers back.

The Ansible role likewise waits for apt and dpkg to be free before installing a module package, with the same
criteria (`installeur/ansible/README.md`). A timer missed during the installation is caught up as soon as `install` puts it
back, just before the role installs the modules; dpkg, which Ansible's apt module calls for a `.deb`,
fails at once on the lock.

### Two-factor authentication

Without the extension, the FOSS core lets people in with the password alone, even the accounts where it is enforced. The
two-factor authentication module, `fluid-ng-2fa`, is published with v1 (decision of the maintainer, 2026-11-12) and is named
in `MODULES` like the others: `configure` replays its install at each run, without restarting mailboxd when nothing
changes (docs/fluid-ng-2fa.md). The extension must be in place before mailboxd starts.
- **From one GA to the next**, this is true by construction: the `lib/ext/fluid-ng-2fa` link survives, since nothing
  touches it (see above), and `zmsetup` starts mailboxd with it. The only risk is a jar that no longer
  loads against the new `zimbra-store`.
- **Check** after `install.sh`, if `prepare-upgrade` found it active: `fluid-ng-2fa-config status` must
  return `0` (the SOAP probe of 7071, on the loopback). Otherwise:
  1. `fluid-ng-2fa-config install`, which sets the link again, restarts mailboxd and probes again;
  2. still not `0`: `zmmailboxdctl stop`, `etat` goes to `failed-2fa`, and the closing stays in place.
  This is a closed failure: nobody gets in without a second factor, not even from `ADMIN_NETWORKS`.
- **Change of base version** (10.1.21 to 10.1.22): the Maldua jar will have to be rebuilt. `fluid-ng-2fa`
  declares the base it is built for, `Depends: zimbra-store (>= 10.1.21~), zimbra-store (<< 10.1.22~)`
  (since `0.9.5-zcsng2`). A new base then makes a `Remv` appear in the simulation of `prepare-upgrade`,
  before any stop, instead of a dpkg failure in the middle of the upgrade.
- **zcsplus to Fluid-NG**: the Network extension leaves with zcsplus's `zimbra-store`. `prepare-upgrade` counts the
  accounts enrolled in the directory: if there are any, two-factor authentication is expected. `upgrade` installs `fluid-ng-2fa`
  right after `install.sh` (`install --ecarter-autre`, which restarts mailboxd and probes), and `reopen` refuses as long as it
  is not loaded. It cannot come before the first start: it depends on the archive's `zimbra-store`, and
  `install.sh` starts mailboxd (`STARTSERVERS`, below). These few minutes pass behind the closing of
  `prepare-upgrade`, loopback only: `ADMIN_NETWORKS` comes in only at the end of `upgrade` (migration-zcsplus.md,
  § 6).

### Modules

The `fluid-ng-admin` console, `fluid-ng-eas` ActiveSync and the other `fluid-ng-*` packages go through a GA upgrade
without being reinstalled.
- **Packages**: they are not in the archive, and `install.sh` does not touch them (except the purge within the same GA, which is refused).
  Their dependencies (`zimbra-proxy`, `zimbra-store`, without a version) hold with the new GA. The apt simulation
  of `prepare-upgrade` checks it: a module that would no longer hold would appear there as a `Remv`, before any stop.
- **Routes**: in `/etc/fluid-ng/nginx.d`, they are files without a package, and dpkg leaves them. The new
  `zimbra-proxy` rewrites its templates, which include them: `zm-nginx-conf` 0002 for 80 and 443, 0006 for the administration
  port.
  - A GA built without 0006 leaves the console's route in place but unreachable on 9071.
  - `fluid-ng-admin-config install` detects it and exits with 3. `essais/archive.py` A5 sees it from the archive onwards.
- **Services**: systemd units and sockets open to the zimbra group. They run during the upgrade, outside
  Zimbra, then find mailboxd again after its restart. The closing covers the window where they reach nothing.
- **`configure`**, replayed by `upgrade`, runs `<module>-config install` again for each module of `MODULES`. The route
  is set again, nginx checked, the service restarted and probed. A failure gives `failed-configure`, with access staying closed.
  - A module installed outside `MODULES` is not checked again. `prepare-upgrade` reports it with an alert
    (`fluid-ng-2fa` has its own check, above).
- **`status`** says, for each module of `MODULES`, "module <module>: running" or "faulty", according to
  `<module>-config status`, without making it a fault. It runs it only if it is there. On the zcsplus route, the
  package comes with `upgrade`, after `install.sh`, and the line says so: "module <module>: package missing; zcsplus route,
  expected from /root/fluid-ng-installer/maj/etat: upgrade sets it from the repository after install.sh"
  during the upgrade, the words of `check` before. Elsewhere: "module <module>: faulty
  (/usr/sbin/<module>-config is missing)". The two OnlyOffice modules follow the same rule, with their own
  lines ("OnlyOffice: two packages…", `status`).
- **The spell checker.** An archive without zimbra-spell (zm-build 0010) makes `install.sh` purge Zimbra's spell checker:
  zimbra-spell, zimbra-apache, their components, httpd, PHP, apr and apr-util, and since GA.8 (zm-build
  0013) their libraries zimbra-apr-lib and zimbra-apr-util-lib, which held zimbra-apache-base.
  zimbra-spell-components 2.0.24, which keeps the dictionaries, stays: `fluid-ng-spell` depends on it, and since 0013
  `install.sh` no longer offers it for purge. Since 0013 as well, a package whose purge dpkg refuses stays
  selected at install, and `install.log` names what holds it. `configure`, which `install` and `upgrade` run,
  sets back to install any zimbra-\* or fluid-ng-\* package that is installed but marked for removal ("pi", "ri"), one line each: a
  server moved through GA.7 may keep some, and a tool that follows the selections (`dselect-upgrade`, aptitude) would
  remove them, with what depends on them. `status` reports an ALERT if any are left. `zmsetup` then forgets the spell
  service, and `fluid-ng-spell-config install`, replayed by `configure`, sets its own URL. Since GA.8, `zimbra-core`
  no longer has `zmspellctl` or `zmapachectl` (zm-core-utils 0007, zm-build 0012): `zmcontrol` skips a spell service
  left in LDAP. So that a server does not lose its spell checker without knowing it, `prepare-upgrade` refuses when
  zimbra-spell is installed, the archive no longer has it, and `fluid-ng-spell` is neither installed nor in `MODULES`. It
  says what to do: install `fluid-ng-spell` and add it to `MODULES`, or set `SPELL=no` to give it up.
  **Since GA 133**, `configure` removes the "spell" service from the server's entry (`zimbraServiceInstalled` and
  `zimbraServiceEnabled`), once and with a line, when `zmspellctl` no longer exists, `fluid-ng-spell` is active
  (its settings file is there) and `zimbraSpellCheckURL` is set: `zmcontrol start` no longer says "zmspellctl missing
  or not executable"; `zmcontrol stop` still writes it, with no effect on the service (its stop list is the archive's:
  to be fixed in the renaming GA). The module already did this removal at its installation, replayed by
  `configure`: here it is a safety net. Without the module, or with an empty address, the service is left and
  reported; if `zmprov` fails, an ALERT says so. `status` reports an ALERT as long as the service is there. Test:
  `installeur/essais/spell-essai.sh` (red on the base, green on GA 133, on fakes); on the copy, with the service
  put back in the entry, `status` reports the ALERT, the function removes it, then `status` falls silent.
- **The conversion** (`fluid-ng-convert`) has its package, on the contract of the other modules. Its service has two sockets:
  one for the zimbra group, for mailboxd; the other for the fluid-ng-front group, for the webmail, which
  `fluid-ng-convert-config install` opens only if that group exists. The webmail's package creates it, and all the module
  packages are installed before `configure`, which replays each installation: a webmail added later has its socket
  at the next `configure`. The webmail never joins the zimbra group. With the webmail in `MODULES`, `status`
  expects `front=actif` from `fluid-ng-convert-config status` and `apercu=oui` (or `document_server`) from
  `fluid-ng-front-config status`, and says so with an ALERT otherwise. `apercu=a_rejouer`: the conversion arrived after the
  webmail's installation, and `configure`, which replays the webmail after it, settles it. Its state, for the console,
  is in `/var/lib/fluid-ng-convert/etat.json`.
  Its extension for mailboxd, linked into `lib/ext` by `fluid-ng-convert-config install`, loads only when mailboxd
  starts. `configure` runs this installation without a restart (`FLUID_NG_CONVERT_NO_RESTART=1`), then, once
  all the modules are installed, restarts mailboxd only if the conversion's `status` says `ext=no`. A single restart,
  and none when the extension is already loaded: `upgrade` replays `configure`. When `configure` already restarts
  mailboxd in the run (its settings, the zcsplus route, Classic's login page), this single restart
  comes after all the modules and loads the extension with the rest: the conversion asks for no other one,
  and `configure` only waits for it to load. This restart is due as soon as the settings are in the directory:
  a failure before it, that of a module such as the conversion, triggers it all the same, after the ERROR line. Otherwise
  the next run would find the settings already in the directory, and nothing would restart mailboxd for them. If
  the extension still does not load, an ALERT, without failure. Any other state
  (`ext=inconnu`: the probe could not decide) restarts nothing, and is reported by an ALERT: a probe that could not
  read mailboxd's PID would otherwise make it restart at every `configure`.
- **The webmail** (`fluid-ng-front`) has its package, on the contract of the other modules; what the installer and the role
  must do with it is in [fluid-ng-front.md](fluid-ng-front.md), "Installer and role". A webmail installed by hand,
  outside the package, is checked again by no command: `essais/serveur.py` F9 does it.

What to check after `upgrade`, before `reopen`:
- `<module>-config status` returns 0 for each one;
- the routes in `/etc/fluid-ng/nginx.d` are those of before;
- `essais/serveur.py`:
  - F9 (webmail under `/ng/`);
  - F10 (ActiveSync asks for authentication);
  - F11 (the console on 9071, absent from 443);
  - F12 (web login: the Classic client opens, with no redirect to `/modern/`);
  - the `installation` and `securite` groups.

F9, F10 and F11 play only if a route in `/etc/fluid-ng/nginx.d` has the `location` of their module, and are skipped
otherwise: `location /ng/` or `^~ /ng/` for the webmail, `location /ngadmin/` or `^~ /ngadmin/` for the console, and
`/Microsoft-Server-ActiveSync` for ActiveSync, `=` included. A comment, a regular-expression `location`,
or a longer path that starts the same way (`/ngadmin/` for `/ng/`), is not one. When the webmail's route is
there but its service does not answer, F9 says so (502).

### MariaDB and `mysql_upgrade`

`zmupgrade` runs `mysql_upgrade` at each upgrade of a server that has `zimbra-store`. `mysql_upgrade` compares
`mysql_upgrade_info`, in the data directory, with the version it is built for. If equal, it does nothing
("already upgraded"). Otherwise, it upgrades the system tables, then writes its version in the file.
- `zmsetup` writes the file after `zmmyinit`: the first upgrade of an installation runs `mysql_upgrade` only when MariaDB changes.
- `zmupgrade` reads the return code of `mysql_upgrade`, then waits for MariaDB to answer, two minutes at most; a failure stops the upgrade.

What changes:
- **zm-build 0006**:
  - `zmsetup` writes `mysql_upgrade_info` after `zmmyinit`, with the version given by `mysql_upgrade --version`.
  - `zmupgrade` looks at the return code of `mysql_upgrade`, then waits for MariaDB to answer, two minutes at most.
    A failure stops the upgrade.
  - The MariaDB root password goes through an options file in 0600, readable by zimbra only.
  - `zmsetup` creates its log in 0600.
- **`prepare-upgrade`**, for installations made from an archive without 0006 (up to GA.4):
  - **file absent**: `prepare-upgrade` writes it at the version of the MariaDB in place, the one that created the tables.
    This is done after the closing and before the stop, noted `MYSQL_UPGRADE_INFO` in `etat`. If the upgrade
    brings another MariaDB, the file no longer matches, and `mysql_upgrade` runs, as it should.
  - **file present, at a version other than the server's**: refusal, before any change, because the last
    `mysql_upgrade` did not succeed. Read its `mysql_upgrade.out`, then choose:
    - if MariaDB has always run on these tables, write the server's version in the file, as zimbra
      (`printf %s <version> > <file>`);
    - otherwise, run `mysql_upgrade` by hand.
- **`upgrade` and `install`**: whatever the result of `install.sh`, the `zmsetup` logs left in
  `/tmp` go to 0600.
- **Two names for the state file.** MariaDB 10 calls it `mysql_upgrade_info`. The `mariadb-upgrade` of
  11.4.13 reads only `mariadb_upgrade_info`, and erases the old name at each run (`client/mysql_upgrade.c`); 10.6
  still has the old one. The installer's rule:
  - the file read by the installed `mysql_upgrade`, the one `prepare-upgrade` writes if it is missing, is
    `mariadb_upgrade_info` from 11 on, `mysql_upgrade_info` before;
  - the tables' version is read in `mariadb_upgrade_info` if it exists, otherwise in `mysql_upgrade_info`, otherwise
    it is the server's. With both there, `mariadb_upgrade_info` wins: only a MariaDB 11 writes it,
    erasing the other, so an old name next to it has been written since by a tool that 11 does not read;
  - a file already there is never rewritten. A MariaDB 11 recorded under the old name alone gets
    `mariadb_upgrade_info` at its version: without it, the next upgrade would run a full `mariadb-upgrade`.
- **`essais/serveur.py`, S5**: a `zmsetup` log readable by everyone is a failure.

**MariaDB and LDAP passwords through files and standard input.** The wrappers of `zimbra-core` and the tools of
zm-core-utils (tag 10.1.21), zm-db-conf and zm-build give a password to a client through an options file or through
standard input; the command lines carry none.

| Where | What it does |
|---|---|
| `/opt/zimbra/bin/mysql`, `mysqladmin`, `antispam-mysql`, `antispam-mysqladmin` | zm-core-utils 0002: `--defaults-extra-file=<(zmmysqlcnf "$password")`, an options file read from a pipe, never written; a password given by the caller wins |
| `zmstorectl`, `zmonlyofficectl` | zm-core-utils 0002: the wrapper supplies the password |
| `zmdbintegrityreport` (cron, every week) | zm-core-utils 0002: temporary options file 0600, deleted at the end, which includes `my.cnf` |
| `Migrate::runSql` (zm-db-conf), `Zimbra::DB::DB::runSql` (zm-build) | zm-db-conf 0001, zm-build 0007: the wrapper supplies the password |
| `zmmypasswd`, `zmantispamdbpasswd` | zm-core-utils 0003: SQL on standard input, root password in an options file; `SET PASSWORD = PASSWORD(…)`; the message says what is done |
| `zmresetmysqlpassword` | zm-core-utils 0003, 0010, 0017, 0018: `SET PASSWORD` on standard input through the local socket; all or nothing; each restarted service takes the new password |
| `zmmysqlstatus`, `zmexplainslow`, `zmexplainsql` | zm-core-utils 0003: options file 0600, deleted on exit, given to the wrapper |
| `zmsetup` | zm-build 0008, 0009: `zmprov ca` on `zmprov`'s standard input (`runZmprovOnStdin`); `zmlocalconfig -e -w` and `zmldappasswd -` take the value on standard input; the log says "(value masked)" |
| `zmlocalconfig -w` | zm-mailbox 0029: with `-e`, each key alone, its value from a line of standard input; refused, without writing: a `key=value` argument, a missing line, an extra line |
| `zmldappasswd -` and the LDAP setup tools | zm-core-utils 0005, 0013, zm-ldap-utilities 0001: the value on standard input |

The new passwords enter the SQL literals `'…'` through `zmsqlquote` (zmshutil), which escapes `\` then `'`: MariaDB reads
`\` escapes in strings (Zimbra's `my.cnf` sets no `sql_mode`).

Tests: `outils/zm-core-utils/essais/reset-socket.sh` (against the real MariaDB 11.4), in a disposable container.
`essais/archive.py` (A9 to A12) checks the markers of these files in the archive; `essais/serveur.py` (S5) checks the
log of `sqlMigration.log`.

**The function's name (zm-core-utils 0004).** The `zmshutil` function that writes the `[client]` section is called
`zmmysqlcnf` (`zmmycnf` is the script that writes the server's `my.cnf`). A9 requires the new name.

### MariaDB from one major version to the next

The upgrade that takes MariaDB from 10.1 to 11.4 is done in **a single window**. The data migration
follows [migration-mariadb-11.4.md](migration-mariadb-11.4.md), in two parts around `upgrade`:

1. **`prepare-upgrade`** sees the jump: the tables are in 10.x (the state file, otherwise the server's version), and
   the upgrade brings a `zimbra-mariadb` in 11.x (the archive's, otherwise apt's candidate after the source
   of the new archive). It does not refuse: it says so, notes it in `etat` (`MDB`), closes and stops Zimbra as
   usual, then gives the order that follows.
2. **The snapshot** of the machine, Zimbra stopped, as for any upgrade. Taken here, it keeps the GA as
   `prepare-upgrade` left it: it is the rollback.
3. **The first part of the migration**, by hand, **without rebooting** the machine afterwards: slow stop of
   10.x, cold copy of the data directory, then the **marker**. No package is installed.
4. **`upgrade`** requires the valid marker before any action: before the upgrade of our packages (which installs 11.4) and before
   `install.sh`. Without it, it refuses and the state stays `prepared`. Then `install.sh` starts 11.4 on the tables of
   10.x and runs `mariadb-upgrade` (zm-build 0006), under its own limit, without ever stopping it ("`install.sh` under watch").
5. **The second part of the migration**: its checks, then the erasure of the marker. As long as anything
   is at its path (a broken link included), `reopen` refuses the `done` state, without changing anything: one plays `after`, or
   returns to the snapshot taken after `prepare-upgrade`.

**The marker** is `/opt/zimbra/db/mariadb-11.marque`. It is written in one go (a temporary file, then `mv`),
as root, in 0644, with no secret, with `KEY=value` lines: first `MDB_FORMAT=1`, then `MDB_TABLES` (the
contents of the state file at the time of the marker), `MDB_DATADIR`, `MDB_COPIE` (the cold copy), `MDB_MANIFESTE` and
`MDB_ARRET_LENT`. The `preinst` of `zimbra-mariadb` reads the same marker, as a second lock, for an `apt-get` that
would install it outside the installer. It is valid if:
- it is root's, and is not a link. `/opt/zimbra/db` is zimbra's: zimbra can erase it, not make one
  that is root's;
- its first line is `MDB_FORMAT=1`. Another format is refused, and the line read is quoted;
- `MDB_DATADIR` is the data directory of `localconfig`, and `MDB_TABLES` equals its state file;
- no `mysqld` or `mariadbd` is running;
- nothing under `MDB_DATADIR`, the directory included, is newer than it. A 10.x restarted since, at the boot of
  the machine for example, makes it stale: the first part is replayed;
- `MDB_COPIE` is a directory;
- for the installer only: it is newer than the closing of `prepare-upgrade` (`CLOSED_AT` in `etat`),
  hence of this window.

After the upgrade, it is no longer valid by itself: `mariadb-upgrade` erases `mysql_upgrade_info`, and the
data directory changes.

**The duration.** On a large database, `mariadb-upgrade` takes the longest part of the window. Before the window, the
duration is measured on a copy, then `MARIADB_UPGRADE_MAX_MIN` is set to at least three times the measurement.

### Prior backups

**The machine's snapshot is the only complete rollback.** The installer cannot take it, since it
runs inside the machine. With `full-upgrade`, it is taken before the command, with the machine running and its memory included (or switched off), and the command asks for its name. With the
appendix, it is taken after `prepare-upgrade`, which stops for that: it then keeps what the accounts did
up to the closing.

`prepare-upgrade` also keeps, in the run's directory, what cannot be rebuilt and takes little
space. These copies serve a targeted repair and comparison, not a rollback:
- `zmslapcat` of the main database, of the configuration (`-c`) and of the accesslog, with Zimbra running. These exports
  carry the two-factor authentication secrets and the certificate authority's key: they are secrets
  (0600, under `/root`). The `zmprov -l gs` and `gacf` surveys too;
- `/opt/zimbra/conf` (the `localconfig` and its passwords), `/opt/zimbra/ssl`, `/opt/zimbra/conf/ca`;
- `/etc/fluid-ng`, the apt source, key and pin, zimbra's crontab, `.install_history`;
- the inventory of packages (`zimbra-*`, `fluid-ng-*`, with their versions) and `dpkg -V`;
- the survey compared at the end of `upgrade`: the counts, plus `zmprov -l gs`, `gcf` and `gd` of the domain, and the
  failed systemd units.

MariaDB, the messages and the indexes are not copied: too large, and covered by the snapshot. Nothing is erased
automatically. Each run says the space it takes.

### Rollback

- **After `prepare-upgrade`, before `upgrade`**: `reopen` gives `zimbra.service` back to the boot, restarts Zimbra and
  reopens. Only the apt source may have
  changed: it is the one `install.sh` would have set, and the copy from before is in `systeme.tgz`, in the
  run's directory.
- **During or after `upgrade`, before `reopen`**: one returns to the snapshot. No return through apt is possible:
  `zmupgrade` may have changed LDAP, `.install_history` says the new version, and the packages of the previous GA are
  not necessarily in a repository.
  - The snapshot of `full-upgrade`, taken before it: what the accounts did between it and the closing is lost,
    mail received included. The machine boots in service, on the old GA.
  - The snapshot taken after `prepare-upgrade` (appendix): nothing is lost, access was closed, and incoming mail
    waits at the senders. The machine that boots from it keeps Zimbra stopped, `zimbra.service` being
    skipped there, and `upgrade` is run again from there.
- **After `reopen`**: one fixes forward. Returning to the snapshot would lose everything that has arrived since.

### zcsplus to Fluid-NG

No separate command: `full-upgrade` and the commands it chains, then `reopen`, recognise a zcsplus server
(Network packages, all in the route's list, or a zcsplus module) and add its steps to the GA
upgrade, with the same closing, the same state and the same resumption. The detail, in order, is in § 6 of
[migration-zcsplus.md](migration-zcsplus.md):
- `prepare-upgrade` sets aside zcsplus's apt source, simulates the removal of its packages, plans the modules
  (absent `MODULES`, and `fluid-ng-2fa` if accounts are enrolled), and removes nothing: the snapshot keeps the
  zcsplus packages, with the apt of `prepare-upgrade`; the earlier one is in `systeme.tgz`. The removal includes
  our `zimbra-onlyoffice` in `+zcsng`, even held (`hi`), and `zimbra-rabbitmq-server` and `zimbra-erlang` as long as
  no other installed package depends on them. Another `zimbra-onlyoffice`, zcsplus's, follows the rule of the
  zcsplus modules (`ZCSPLUS_ADDONS`, below). It also lists the deployed
  zimlets that no package carries, and fixes what `upgrade` will do with them (`ORPHAN_ZIMLETS`, below);
- `upgrade`, Zimbra stopped: `onlyoffice` removed from the server's `zimbraServiceInstalled` and `zimbraServiceEnabled` (slapd
  started alone, then stopped; the services read again, readable and without it); a zimbra `epmd` stopped (Erlang's port
  daemon: a `zmcontrol status` starts one per `rabbitmqctl`, even with Zimbra stopped, and it would survive the
  removal of Erlang), then no zimbra `epmd` or Erlang node (`beam.smp`) must remain, otherwise it is a failure,
  before the hold is lifted and before any removal; the hold on `zimbra-onlyoffice` lifted, then the removal in one
  apt transaction. What dpkg then keeps in "rc" (config-files), among the route's packages, is purged
  (`dpkg --purge`), so that no package of the route remains known to dpkg when `install.sh` runs:
  `zimbra-onlyoffice` stays there through its `postrm`. The resumption after `failed-removal` redoes this purge, even when there is
  nothing left to remove. It then installs the two packages that zcsplus built on top of ours at the archive's
  version (`dpkg -i`). A failure up to there, this `dpkg -i` included, gives `failed-removal`, before `install.sh`:
  `upgrade` run again replays the removal, skipping the packages already gone; otherwise, the snapshot. The message says whether
  the directory has already changed while the package remains. Then it runs `install.sh`, installs `fluid-ng-2fa` right after,
  then the other modules. It then fixes what these packages leave behind (default client `modern`,
  modern interface, zimlets, `lib/ext` and `lib/ext-common`), before `configure`. The `onlyoffice` database stays in
  Zimbra's MariaDB: it says so, with the command to remove it by hand. It says nothing of zimbra's grants line on it, nor of
  `/opt/zimbra/onlyoffice`, with the configuration and the cache of zcsplus's Document Server.
  It removes nothing of them, and the administrator decides ([migration-zcsplus.md](migration-zcsplus.md), § 6, step 6);
- `reopen` requires `fluid-ng-2fa` loaded if two-factor authentication is expected. The `zimbra-onlyoffice` relay
  (`fluid-ng-onlyoffice-relais.service`), stopped by `prepare-upgrade`, left with the package: `reopen` says so,
  without an ALERT; a unit of that name that came back in the meantime is started, and reported as an ALERT if it does not start. If it
  abandons, before `upgrade`, it first puts apt back as before `prepare-upgrade`, from `systeme.tgz`, and
  checks it; a `prepare-upgrade` refused before the closing does so at once (migration-zcsplus.md, § 8). Nothing is
  then removed, neither the hold lifted, nor the directory changed.

`ORPHAN_ZIMLETS`, in the answers file, serves only this route:

| Value | What `upgrade` does with the zimlets without a package |
|---|---|
| `remove` (or `retirer`) | removes those that `prepare-upgrade` listed, and only those, `zmzimletctl undeploy`, with Zimbra started |
| `keep` (or `garder`) | keeps them, and says so again |
| empty (default) | `prepare-upgrade` shows the list and asks at the terminal, with no default: "o", "oui", "y" or "yes" to remove, empty, "n", "non" or "no" to keep, regardless of case. Any other answer makes it ask again, three times at most, then it refuses, before any change. Without a terminal (Ansible, cron), it also refuses before any change. With no zimlet without a package, nothing is asked |

Any other value is refused. The choice is kept in the state (`ORPHAN_ZIMLETS_CHOICE`): `upgrade` follows it without
asking anything, and a replayed run reads the directory again, finding nothing to remove. The list comes from the directory,
with Zimbra running; those of zcsplus are marked there "(from zcsplus)". Those of the route (`zimbra-zimlet-*`, or a zip
that a package of the route carried) are not: `upgrade` removes them in all cases. The choice applies only to the
list shown, kept in the state too (`ORPHAN_ZIMLETS_LIST`). Another zimlet that `upgrade` finds without a
package, which `install.sh` left without a package, is kept and reported as an ALERT ("without package since install.sh, outside the
choice made by prepare-upgrade"). If `prepare-upgrade` reads no zimlet in the directory, it reports it as an ALERT, without refusing, and
`upgrade` then removes no zimlet without a package, whatever `ORPHAN_ZIMLETS`: it reports them as an ALERT, for the
administrator to decide. Outside the route, `ORPHAN_ZIMLETS` is ignored, and `prepare-upgrade` says so. `upgrade` does not
read it: a value other than `prepare-upgrade`'s choice is reported there as ignored ("ORPHAN_ZIMLETS=keep ignored:
prepare-upgrade fixed remove; rerun prepare-upgrade to change it"). With the Ansible role, it is
`fluid_ng_orphan_zimlets`, to pass to `prepare-upgrade` (`-e fluid_ng_orphan_zimlets=keep`, or in the inventory), not
to `upgrade`: see [installeur/ansible/README.md](../installeur/ansible/README.md).

`ZCSPLUS_ADDONS`, in the answers file, also serves only this route. It confirms in advance the removal of zcsplus's
modules (the `zcsplus-*`, and its `zimbra-onlyoffice`) that the installer knows how to remove:
- only those in `ZCSPLUS_ADDONS_REVIEWED` are removed, each for the version and the removal scripts read. Any
  other zcsplus module is refused by `check` and `prepare-upgrade`, with what to do by hand;
- `remove` (or `retirer`): `prepare-upgrade` says what `upgrade` will remove, without asking anything;
- empty (default): `prepare-upgrade` asks at the terminal, with no default, as for `ORPHAN_ZIMLETS`. Without a
  terminal, it refuses. "n" also refuses, nothing changed: the route keeps no zcsplus module. There is therefore no
  `keep`. Any other value is refused.

The confirmed list goes into the state (`ZCSPLUS_ADDONS_LIST`). `upgrade` checks it before any removal: a module
that appeared, changed, is held or is no longer among those read stops it, nothing removed. Outside the route, or with no module to
remove, `ZCSPLUS_ADDONS` is ignored, and this is said. The Ansible role does not yet have a variable for it: without a
terminal, a `prepare-upgrade` that finds a zcsplus module refuses, nothing changed. The detail is in
[migration-zcsplus.md](migration-zcsplus.md), "The zcsplus modules".

**The zcsplus documents.** zcsplus keeps the documents' files outside the volume, under
`/opt/zimbra/store-briefcase`, where our `zimbra-store` does not look for them. On the route, `prepare-upgrade` says what
`upgrade` will copy of them and refuses what the copy cannot settle; `upgrade` copies them into the volume right after
`install.sh`, overwriting nothing, reads the copy again, then erases from the directory what the volume holds identically, and the
directory once empty; what remains is reported as an ALERT. Outside the route, the leftover directory is only reported.
The detail, and the commands for a server moved through the route of an earlier GA:
[migration-zcsplus.md](migration-zcsplus.md), "The zcsplus documents".

The survey, the choices and the reading of the orphans outside `lib/ext-common` remain by hand. A first
round, played on 2026-11-21 on a copy of a zcsplus server with these steps done by hand, gave the route; the
route itself remains to be tested on this copy.

### Appendix: `check`, `prepare-upgrade` and `upgrade`, one by one

The commands that `full-upgrade` chains, to type when it does not suit:
- without a terminal: the Ansible role, whose steps are these;
- for a snapshot taken between the closing and `install.sh`, which loses nothing of what the accounts did up to
  the closing ("Rollback");
- with an `MDB_WORK` other than the default;
- on the office machine (`ROLE=office`), where `upgrade` is enough.

```sh
# first the fluid-ng tree of the target GA on the server: the installer that is run is its own
# ARCHIVE, ARCHIVE_SHA256 and FIREWALL in the answers file, then, in tmux or screen:
installeur/fluid-ng-installer check /root/fluid-ng.conf             # changes nothing
installeur/fluid-ng-installer prepare-upgrade /root/fluid-ng.conf   # checks, closing, backups, stop
# snapshot of the machine, Zimbra stopped; if MariaDB changes major version, the first part of the
# migration afterwards, without rebooting ("MariaDB from one major version to the next")
installeur/fluid-ng-installer upgrade /root/fluid-ng.conf           # half an hour; access stays closed
# checks from ADMIN_NETWORKS, then decision
installeur/fluid-ng-installer reopen /root/fluid-ng.conf            # opens to everyone
```

`prepare-upgrade` stops before `upgrade` so that the snapshot can be taken between the two, with Zimbra stopped. An upgrade
started with them is finished with them.

### Tests

**In a container**, `installeur/essais/mise-a-jour.sh <travail>`: a disposable jammy, as root, without Zimbra.
- The fakes: `zmcontrol`, `zmprov`, `ldapsearch`, `mysql`, `zmslapcat`, `zmzimletctl`, `ldap`,
  `fluid-ng-2fa-config`, `systemctl` and `install.sh`. The GA.3 to GA.6 packages are empty, but dpkg installs them for real. A fake proxy answers 302
  on 80, and 504 then 200 on 443. The fake `systemctl` keeps the state of the apt timers and services (enabled
  or not, running or not, masked or not, the mask keeping the enablement underneath). Like systemd, it skips the
  `start` of a unit whose drop-in carries a `ConditionPathExists=!` on a file that is present, and answers
  `show -p LoadState,ActiveState` from that state. `zimbra.service` has its own there, without a unit file: a `start`
  reports it active, like `/etc/init.d/zimbra start` on a running Zimbra. A separate process
  holds the dpkg lock with `fcntl`, as apt does.
- nftables is real: the table is loaded by the container's kernel, from the `jammy` pocket alone (frozen
  since 2022).
- What is checked:
  - a single server: two servers in the directory (the fake `zmprov -l gas`) make `check`, `prepare-upgrade`
    (without state or closing) and `configure` refuse; an unreadable list is reported by `check`, without refusal; a single server
    reports nothing;
  - `FIREWALL` without a default value: absent, with no terminal, `configure` refuses, and `status` with its output captured, with
    one line for each of the three values, the file unchanged; at a terminal, `check` also asks, and "yes"
    writes the line; empty, refused even at a terminal; at a terminal (a pseudo-terminal), once the table is laid again,
    `configure` asks: an unknown answer then "yes" write the line under its comment, the missing end of line
    added, the question asked twice in all (the rerun under flock reads the line), and the table stays
    ; three unknown answers, `external` included: refusal, the file unchanged;
  - the refusals: same GA, lower GA, 24.04 archive on 22.04, fingerprint, 10.1.22 database that would remove
    `fluid-ng-2fa` (apt simulation), two-factor authentication in a partial state, `mysql_upgrade_info` of another
    version than the server, Zimbra restarted since `prepare`. None leaves a state or a closing;
  - the components, against a file repository pinned at 1001 like ours:
    - refusal of a component lower than the installed one ("would downgrade zimbra-store-components (2.0 → 1.0+zcsng1)"),
      of a component that removes another, of a component that neither the archive nor the repository has. Each before the
      closing, without state;
    - a component that goes up passes, simulated alone, and a repository package that depends on the archive comes along with the
      files;
    - an archive without a dependency outside itself asks nothing of the repository;
  - a file of the archive at the installed version, with other bytes, the repository serving the installed bytes:
    apt classes it among the `DOWNGRADED`, the simulation names it reinstalled at the same version and passes; at a lower
    version, the same file is refused before any simulation ("archive packages lower than the installed ones"),
    without state or closing;
  - `mysql_upgrade_info` absent, written by `prepare-upgrade`, then left as it is on the next pass. The fake
    `install.sh` fails as the test machine does without that file;
  - MariaDB from one major version to the next, `zimbra-mariadb` coming from a file repository pinned at 1001:
    - the same major version in the repository: nothing more, the apt lists read again;
    - 10.1 to 11.4: `prepare-upgrade` notes the jump and says the order; `upgrade` refuses, the state staying `prepared`
      and nothing being run, without a marker, then with a marker of another format, with zimbra being a link, other
      tables, from before the window, without its copy, with data changed since, or a running MariaDB; with
      the valid marker, it upgrades to 11.4 and runs `install.sh`;
    - the two names of the state file: after the migration (`mariadb_upgrade_info` alone, left as it is), both
      names (the new one wins, neither rewritten), an 11.4 noted under the old name alone (the new one written), an
      11.4 server on 10.1 tables and a 10.1 server on 11.4 tables (refusal, the file read cited);
  - `apt-get update` failing: `prepare-upgrade` stops and quotes the apt line, without state or closing;
  - the `zmsetup` logs, set to 0600;
  - the closing: port 25 included, the loopback alone, then `ADMIN_NETWORKS` (IPv4 and IPv6) after the
    check;
  - the sentence about access, the same in `prepare-upgrade`, `upgrade`, its summary, `etat` and `status`, in the three
    cases: closed to all, closed except a restricted `ADMIN_NETWORKS`, open to all by a `/0`. For the last one, the
    rules of the pass are reloaded with `0.0.0.0/0` and `::/0`, then with a `/0` of a single family;
  - the backups (LDAP exports at 0600), the survey read by `ldapsearch` with the password on standard
    input;
  - the answers file seen by `install.sh`: upgrade, packages in order, no secret;
  - the new dependency that only the archive carries, taken by the simulation;
  - the abandon by `reopen`;
  - the zcsplus route abandoned, on a small zcsplus (`zimbra-patch` installed, carried by a file-based `zcsplus.list`
    source, its key, a Zimbra source): a `prepare-upgrade` refused before the closing puts
    apt back as it was; after a `prepare-upgrade` that passed, what `zcsngConfigureApt` sets and removes is undone by
    hand, then `reopen` puts apt back, reports as an ALERT one more file than before, runs `zmcontrol start` in spite of it, and
    keeps the state when Zimbra does not start; a second `reopen` replays the restoration (our pin back, the zcsplus
    source removed again), says what it puts back and removes, and makes apt identical to before, modes included;
  - the zcsplus route to the end, from GA.10 to GA.11, on a small zcsplus: `zimbra-patch`, a
    `zimbra-zimlet-*` that carries its zip, our `zimbra-onlyoffice` in `zcsng4`, held, with its relay's unit and
    a `prerm` that stops it, `zimbra-rabbitmq-server` that depends on `zimbra-erlang`, `onlyoffice` in the server's
    services, the `onlyoffice` database, and four zimlets in the directory: that of the `zimbra-zimlet-*`, one carried by a
    package outside the route, two without a package, one of them from zcsplus:
    - first without `zimbra-patch`: a FOSS server that has those three packages is not taken for zcsplus, and
      `zimbra-onlyoffice` is refused there as before; `ORPHAN_ZIMLETS=keep` is reported ignored there;
    - `ORPHAN_ZIMLETS` of an unknown value: `check` refuses, quoting the values of both languages;
    - empty, with no terminal: `prepare-upgrade` reports the two zimlets without a package, the zcsplus one marked, and the planned
      removal (five packages, the hold reported without refusal), then refuses before any change (no state, no closing, no
      timers or drop-ins touched, apt identical, the package still held, the relay running);
    - empty, at a terminal (a pseudo-terminal): "y" gives `remove` in the state, with the list shown, an empty answer
      `keep`, an unknown answer makes the question asked again, and "yes" afterwards gives `remove`; each time,
      `reopen` abandons, apt becomes what it was again and `zimbra-onlyoffice` stays held. Three unknown answers:
      refusal after the third question, before any change. The pseudo-terminal has two deadlines, so that a
      test fails instead of hanging: 60 s without reading anything (a question that does not come, the command waiting for its
      read), and 900 s in all (a command that writes endlessly without ever asking the question). At either,
      it kills the command and its process group, shows what it read (the beginning and the end, 64 KiB of each, if
      there is more) and returns 124;
    - `keep`, with a package that depends on Erlang: the route keeps Erlang and says so, removes RabbitMQ, and Erlang stays
      in "packages without source";
    - no zimlet without a package and a package that depends on RabbitMQ: nothing is asked, even with no terminal; the
      route keeps RabbitMQ, and Erlang with it;
    - no zimlet read from the directory, with `retirer`: the ALERT says that `upgrade` will remove none without a package,
      without refusal, and the state has neither choice nor list;
    - `retirer`, taken for `remove` without a question, then eight `upgrade` runs stopped in the removal, each leaving
      `failed-removal`, which the next one takes up again from the start:
      - `ldap start` failing: `ldap stop` played, nothing removed, the hold intact, and `reopen` refuses the state;
      - the server's services unreadable before any change: the failure comes after `ldap stop`, nothing removed;
      - `zmprov -l ms` refused, then the services read again empty: the failure says so, with `zmprov`'s code kept in
        `services.log`, and nothing is removed;
      - `apt-get remove` refused by the `prerm` of `zimbra-onlyoffice`, once `onlyoffice` is taken out of the services: the
        package stays installed and held again, and the message says the directory has already changed, with what comes next;
      - an `epmd` and an Erlang node (`beam.smp`) of zimbra running (`sleep` under those names): `epmd` stopped,
        and reported; the node stops the route before the hold is lifted, named in the failure, nothing removed, dpkg as before,
        and the message says the directory has already changed;
      - `onlyoffice` put back in the services, `zmprov -l ms` that succeeds, then the services read again empty: the same
        failure as with `zmprov` refused, but the directory has changed; `SEEN_SERVICES` in the state, not `REMOVED_SERVICES`;
      - its resumption, `apt-get remove` refused again: `onlyoffice` found gone, reported absent from the directory since
        the previous pass and counted in `REMOVED_SERVICES`, and the failure message says the directory has already changed;
      - the next resumption, a zimbra `epmd` running again: `onlyoffice` already taken out of the services,
        `epmd` stopped, and reported, just before the hold is lifted again, the rest removed in one transaction (the `prerm`
        and the `postrm` of `zimbra-onlyoffice` played), the relay gone with it; then its purge, refused by its
        `postrm`: it stays in "rc", and the failure says so;
    - the resumption of the last one: `upgrade` finds the five packages already removed, and purges `zimbra-onlyoffice`, left
      in "rc", before `install.sh`. The fake `install.sh` notes a package of the route still known to dpkg when it
      runs; the test requires that there be none. After it, `zimbra-onlyoffice` is unknown to dpkg, and
      `onlyoffice` is absent from `zimbraServiceInstalled` as from `zimbraServiceEnabled`. It reports the database
      left behind, and removes the two zimlets without a package from the list and that of the route; a zimlet without a package deployed
      after `prepare-upgrade`, outside the list, stays, reported as an ALERT. `ORPHAN_ZIMLETS=keep`, given to that `upgrade`,
      is reported ignored, and the choice of `prepare-upgrade` followed. An account lost in the survey stops it; the resumption replays
      the cleanup without finding anything to remove. `reopen` reports the relay gone with its package, without ALERT or
      `systemctl start`; replayed with a unit of that name back, which refuses to start, it gives the ALERT;
  - the obsolete packages, on the GA.5 to GA.6 upgrade: the six of the list as dummy packages, with
    real ELF libraries (gcc). freetype requires libpng; an ELF placed in `/opt/zimbra/bin` requires libart;
    a `libexec` script names `postfix-logwatch`; a package depends on prepflog; a file-based apt source
    carries amavis-logwatch; libpng's `prerm` fails. `prepare-upgrade` reports freetype and libpng to be purged, and the
    four others kept, each with its reason, without purging anything. `upgrade` purges freetype after the upgrade and
    before the modules. dpkg refuses libpng: an ALERT, and the selection put back to `install`. The four kept are
    reported as an ALERT, with the summary "1 purged, 5 kept". `status` then names the `zimbra-*` without a source,
    without amavis-logwatch. zimbra's crontab is not tested: the container has no `crontab`;
  - the GA packages:
    - the list taken from the archive at `install.sh`, the pin written by the upgrade's `configure`, at 1002, and
      the packages left in `ii`;
    - against a file repository at 1001 that carries the installed version and the next GA: `apt upgrade` does not take
      the next GA, and would take it without the pin (control). A module that depends on `zimbra-proxy` installs,
      and apt still takes the files of an archive;
    - `status` without the pin, then the pin drifting: an alert that names the package and the command, and `configure`
      lays it again identically;
    - a server without the list: alert and no pin with an archive of another fingerprint, or of another GA, even
      when it carries a package at the installed version; with the right one, the same list and the same pin;
    - the order deliberately broken: a `0-fluid-ng` in front, then the repository pin in `/etc/apt/preferences`. `status` and
      `configure` report the pin without effect on the package that the repository carries, and name the file. A `Package: *`
      in front, or a `.list` file, do not undo it;
    - an `apt-cache` stand-in that answers only to the reading of the pin: in error (code 100), mute, then without the
      installed version of a single package. `status` says "not checked", with the code and the error output, or for that
      package alone, and never "no effect"; `status` run while dpkg holds its lock waits, then reports the pin
      held; the probe does not create a missing lock;
    - a package moved to the next GA outside `install.sh` (`apt-get install package=version`): drifting for
      `status`, then held at its installed version by `configure`, with the list alert; given back to the GA, the pin
      becomes what it was again;
    - a module removed (`dpkg -r`): reported without alert, taken out of the pin, then held again once put back; a package
      in `hold`: an alert;
    - `configure` writes the GA pin before the repository's;
    - the next upgrade rewrites them at the new versions, an abandoned preparation leaves them, and a first
      installation takes the list again from its archive;
  - the failures: `install.sh` (stop, no resumption), two-factor authentication (mailboxd stopped, total closing,
    then resumption without rerunning `install.sh`), account lost in the survey (refusal, refusal again without correction, then
    resumption);
  - the HTTPS check passed after 10 s;
  - `status` that counts the closing;
  - a mute `zmcontrol status`;
  - the attributes compared sorted: a multi-valued attribute returned in another order gives "unchanged",
    one more value, "1 set(s) changed";
  - a dummy module, `fluid-ng-essai`, that depends on `zimbra-proxy`: alert as long as it is outside `MODULES`,
    then its `install` is replayed by `configure` once it is in `MODULES`. The console is installed before it,
    whereas `MODULES` names it after;
  - a GA.7 without zimbra-spell or zimbra-apache, from GA.6 which has them:
    - `prepare-upgrade` refuses without `fluid-ng-spell` or `SPELL=no`, without state or closing;
    - it passes with `SPELL=no`, saying so, and with `fluid-ng-spell` in `MODULES`, saying nothing;
    - an unknown `SPELL` value is refused;
    - `check` reports the absence of `fluid-ng-spell` in `MODULES`, without refusing, and GA.6, which still has zimbra-spell,
      has no guard;
  - a fake `zmcontrol -v` that answers like the real one, with dots (the earlier fake wrote `_GA_`, and hid
    the defect seen on the test machine);
  - apt: refusal of `prepare-upgrade` when dpkg holds its lock (`fuser` names the process) and when
    `apt-daily-upgrade.service` is running, without state, without closing and without touching the timers. The timers
    suspended and noted by `prepare-upgrade`, put back right after the refusal of the simulation (10.1.22 database),
    left suspended after a failing `install.sh`, with the line that says so. They are put back exactly as
    before by the abandon and by `reopen`, after two passes of `upgrade`: `apt-daily` restarted, `apt-daily-upgrade`
    disabled or masked by the administrator, left as it is. A first installation whose `install.sh` fails
    leaves them suspended, and `status` says so; the next one waits for apt without refusing, saying who holds it (the
    dpkg lock, with PID and command, and `apt-daily.service`), then puts them back. `configure` run alone, the dpkg lock
    held: with `APT_REPOSITORY=fluid-ng`, it waits for apt before the apt source, saying who holds the lock;
    with `APT_REPOSITORY=no`, it does not wait;
  - `zimbra.service`: `prepare-upgrade` lays the drop-in before `zmcontrol stop`, notes `ZIMBRA_UNIT=active` and
    says so; `status` says so in the window, without ALERT; a simulated start leaves the unit inactive and Zimbra
    stopped; the abandon removes the drop-in before `zmcontrol start` (the order of the log), then puts the unit back to active.
    `upgrade` lays again from `prepared` a drop-in removed by hand, removes it just before `install.sh`, does not put
    the unit back after a failure (`failed-2fa`), then puts it back to active on the resumption, laying nothing again. The resumption
    of `failed-check` neither lays nor removes anything, and `reopen` after `done` says nothing of it. A drop-in without an
    upgrade: ALERT of `status` (in default) and of `check`, then removed by `reopen` without state. The unit absent from
    systemd: noted `absent`, nothing laid by `prepare-upgrade` or by `upgrade`, nothing started;
  - `status` in the window, the fake proxy at 504 throughout: in `prepared`, after the failure of the extraction
    (`failed-install`) and in `failed-removal`, the line "web probes skipped", no probe line, code 1, in under
    a minute; in `prepared`, Zimbra started by hand, the HTTPS and HTTP probes, without that line;
  - the reading of the firewall by `status`, against an `nft` stand-in placed before the real one in the `PATH`:
    - a reading in error, then the real one: conforming at the second, and nft's error reported;
    - two readings without the console rule: conforming at the third;
    - ten readings without the rule: in default, the table reported different from the written rules, not absent;
    - ten readings in error: firewall absent, with nft's error;
    - without the stand-in: conforming from the first reading, the nft 1.0.2 table (a network's set flattened, ranges
      merged, counters numbered) read equal to the written rules;
  - the loaded table against the written rules, with the real nft: `configure` with no difference says "already up to date"; the
    chain emptied, the internal ports rule removed by its number, `tcp dport 7071 accept` added at the head: `status`
    in default with the difference in plain words ("chain input empty: no rule drops the internal ports, over 5 lines",
    "no rule drops the internal ports", "extra rule: tcp dport 7071 accept"), then `configure` reloads
    saying why; the rules file touched up: `status` in default, `configure` rewrites it as it was;
    the unit disabled: `status` in default, the table reported in place, `configure` enables it again and says so;
  - the administrators' second factor, on a small directory (`/essai/annuaire.py`, read by the fake
    `ldapsearch` and the fake `zmprov ma`): a global administrator with nothing, a domain one enrolled with `Available`
    alone, a delegate enrolled with both and the locking, a delegate with a secret without activation, Zimbra's accounts
    under `cn=zimbra` (one without a system flag), the exporter, a user. `status` counts 4 administrators,
    3 to set, 2 not enrolled, without ALERT for the exporter or for Zimbra; `configure` sets the three by
    `zimbraId` (second factor required, locking on wrong codes alone), in one `zmprov`, then empties the accounts
    cache, and does not touch the others; replayed, nothing. The fake `zmprov` refuses, like the real one, an `ma` line that
    sets `zimbraFeatureTwoFactorAuthAvailable` to TRUE under `-l` (the error on stderr, nothing set, the batch ending with 0),
    and, without `-l`, any `ma` line as long as the proxy answers 504 (mailboxd not ready): the proxy at 504 twice,
    `configure` waits for mailboxd, then the four administrators each have the five attributes, set without `-l`.
    No secret asked of LDAP, no value said. An unknown system account with a flag: an ALERT; `zmprov`
    that refuses: an ALERT, without a setting line, its error in `administrateurs.log` (0600); a wrong-password threshold
    put back by hand: counted as to be set, put back to 0; without `fluid-ng-2fa`: nothing enforced, and
    the ALERT says so in `configure`, `check` and `status`, without refusal or fault;
  - the console open to the network (`OPEN_CONSOLE`), on the same directory reduced to one enrolled administrator and one
    not:
    - an unknown value refused; without the console in `MODULES`, `check` and `configure` refuse, nothing changed; with
      `FIREWALL=no`, `check` and `prepare-upgrade` refuse; without `fluid-ng-2fa`, `check` refuses;
    - `check` passes with the ALERT, which counts 1 administrator out of 2 without a second factor; `ADMIN_NETWORKS` empty, no
      "ADMIN_NETWORKS empty" line;
    - `nginx -t` that refuses the first `ngadmin`: `configure` stops, the rule without an address absent from the loaded
      table, that of `ADMIN_NETWORKS` in place, no open-console ALERT;
    - `configure` opens 9071 to all, the rule between those of `ADMIN_NETWORKS` and the one that drops the internal ports,
      7071 never without an address; in order: 9071 kept closed, the rate limit bounded, 9071 open, the ALERT, once;
      replayed, "already up to date"; `status` conforming; `all` read as `all`;
    - the 9071 rule removed from the table: `status` in default, its ALERT says 9071 open only to
      `ADMIN_NETWORKS`, `configure` keeps it closed then puts it back at the end; the internal ports one removed:
      `status` in default, `configure` puts it back; the whole table removed: the `status` ALERT says the table is not
      loaded, `configure` lays it again, 9071 kept closed then open;
    - `fluid-ng-2fa` stopped, then a preauthentication key on a domain: `status` in default, with the reason of
      `ngadmin` (the 403 outside `ADMIN_NETWORKS`), then that of `all` (9071 open to the whole network), the key never
      asked of LDAP or said; an administrator added without "second factor required": `status` in default, the ALERT
      counts 2 out of 3; `configure`, in order, closes 9071 again saying so, sets the administrator, reopens 9071, then
      `status` without fault;
    - `fluid-ng-2fa` stopped on the open console, then laid by the same `configure`: 9071 closed again at the start, and reported,
      kept closed, the module installed, then 9071 open, then the ALERT, in that order; the module still stopped:
      9071 stays closed, an ALERT says so, `status` in default, and its own as the one `configure` plays says 9071
      held closed, with the protection that is missing, never open to the whole network; the administrators unreadable in
      LDAP, `fluid-ng-2fa` running: 9071 stays closed, an ALERT says so, the rule without an address absent; put back
      running and readable, `configure` opens;
    - `FIREWALL=external`: the upstream line opens 9071 to all, 7071 to `ADMIN_NETWORKS`; the ALERT; the table removed;
    - back to `no`: "extra rule: tcp dport 9071 accept" and the file in default, `configure` removes the rule,
      no more ALERT console; an administrator without "second factor required", the console closed: an ALERT, not a
      fault;
    - `ADMIN_NETWORKS=0.0.0.0/0`: the `ADMIN_NETWORKS` ALERT by `check`, `configure` and `status`, nothing more once
      restricted;
  - the console rate limit (a fake `nginx`, which refuses as long as `nginx-refus` exists): the two files laid by the
    upgrade's `configure` that adds the console, their lines, root and 0644; `status` says so; replayed, nothing;
    touched up by hand: an ALERT without fault, the console closed, then `configure` lays it again and reloads the proxy;
    `nginx -t` that refuses: `configure` stops, the touched-up files put back as they were, or the new ones removed, the proxy
    not reloaded; a mailboxd setting laid before (`zimbraVersionCheckInterval` put back by hand): the restart
    due is done all the same, after the ERROR, and none on the next pass, nothing being due any more; `zmproxyctl reload` that fails: `configure` stops, the files kept as written; no
    copy left in `/tmp`, by either; the console outside `MODULES`: removed, then laid again when it
    comes back; the console open: touched up, `status` in default, `configure` closes 9071 again saying so, lays it again
    and reopens 9071, in that order;
  - Zimbra's administration console reserved with `OPEN_CONSOLE=ngadmin`: the two files compared in full
    (the `geo` with the loopback and `ADMIN_NETWORKS`, the paths `map`, the 403), the line of `configure` and of
    `status`; `ADMIN_NETWORKS` empty, the loopback alone; `all`, then `no`: neither `geo`, nor `map`, nor 403;
  - `FIREWALL=external`: `configure` removes the table, the unit and the rules, says so on its own line, then says what the
    upstream firewall must do, the whole line; replayed, it removes nothing more and says it again; `status` says it
    again, without reading a table or being in default; `FIREWALL=yes` lays the table again;
  - the webmail in `MODULES` (a dummy `fluid-ng-front`, whose `-config` notes its calls):
    - without its package: `check` refuses;
    - without its package, named by `FLUID_NG_MODULES_TO_INSTALL` (the role will lay it): `check` says so and passes; another
      name in the variable does not excuse it; a `/ng/` route laid by hand is refused all the same;
    - a `/ng/` route laid by hand in `nginx.d`: `check` refuses and names the file; the same in a comment
      passes;
    - the server's name also on 127.0.1.1 in `/etc/hosts`, `IP` given: `check` refuses with the webmail, and
      alerts without it;
    - Zimbra not answering within three minutes (the proxy at 504 throughout): `configure` stops before the
      modules, code 1, without installing any; replayed, it waits for Zimbra to answer (two 504s, then 200), and
      installs them;
    - `configure` installs the console first, then the webmail, by `fluid-ng-front-config install`, with no argument;
    - the login page: `zimbraWebClientLoginURL` and `zimbraWebClientLogoutURL` at `/ng/` in the global
      configuration, set after the webmail installation, then the single restart of mailboxd, without emptying its caches;
      the root then redirects to `/ng/` (the fake proxy serves the page that mailboxd read at its last start,
      as on a test machine); replayed, "already up to date", without restarting mailboxd; `status` reports the page;
    - a login page set by the administrator: `configure` leaves it with an ALERT, the logout stays at
      `/ng/`, and `status` says so;
    - the webmail taken out of `MODULES`: the logout emptied, the administrator's page left without alert, then the
      single restart of mailboxd, and the root redirects to the administrator's page; then `/ng/` left without the
      webmail: `status` says so, `configure` empties it;
  - the conversion (a dummy `fluid-ng-convert`, whose `-config` notes its calls and returns `front=` to `status`):
    - absent from `MODULES`: `check` says so, without refusing; with `CONVERT=no`, it says nothing of it; a `CONVERT`
      that is neither `yes` nor `no` is refused;
    - Network's convertd on disk (`lib/ext/convertd`): an ALERT in place of the line, with `CONVERT=yes`
      as with `CONVERT=no`, without refusal; nothing with the conversion in `MODULES`;
    - memory above `MIN_RAM_MB`, but by less than 2,048 MB more: an alert, `check` passes; beyond,
      nothing;
    - `configure`, with `MODULES=fluid-ng-front fluid-ng-convert fluid-ng-admin`: the console, then the conversion, then
      the webmail. The conversion installs without restarting mailboxd; the single restart, that of the login
      page, comes after the modules;
    - the extension not yet loaded: a single mailboxd restart, after the webmail, then "extension loaded";
      never loaded: an ALERT, and `configure` passes; in an unknown state: an ALERT, without a restart;
    - a restart for the settings in the same pass, the extension not loaded: the installation of the
      conversion before it, once only, and no restart for it;
    - the same installation failing: `configure` fails in the modules loop, the ERROR said, then the
      settings restart done all the same; the next pass, the installation repaired, passes without a restart
      for the settings;
    - `status` with the webmail: an ALERT when the conversion says `front=absent`, another when the webmail says
      `apercu=sans_convert`; with `apercu=a_rejouer`, the ALERT says to rerun `configure`; nothing with `front=actif`
      and `apercu=oui`;
  - the console (`fluid-ng-admin`, a dummy `fluid-ng-admin-config` that refuses like the real one, code 3, as long as the
    proxy configuration does not include the administration port):
    - refusal by `check`, `prepare-upgrade` and `configure` with `FIREWALL=no`, without state, without setting, without
      regeneration, the permanent firewall left in place; no refusal by `check` with `FIREWALL=external`;
    - refusal by the three without `fluid-ng-2fa`, neither in `MODULES` nor installed, without state, without setting, without regeneration;
      no refusal with `fluid-ng-2fa` in `MODULES`, nor with a `fluid-ng-2fa` installed by hand;
    - with `ADMIN_NETWORKS` empty, the `check` line, without refusal;
    - in GA.4 to GA.5, the difference reported by `prepare-upgrade`. Then `configure` sets
      `zimbraReverseProxyAdminEnabled`, regenerates and reloads the proxy before installing the console, and `status`
      sees 9071 listening. The firewall
      opens 7071 and 9071 to `ADMIN_NETWORKS`, in IPv4 and in IPv6, and closes them to the others;
    - then, with `FIREWALL=external`: `configure` installs the console without refusal, removes the table and says the declared
      line, and `status` still sees 9071 listening; `FIREWALL=yes` lays the table and the console rule again;
    - at the first installation, `check` announces the setting, and `configure` sets it: firewall first, then
      setting and regeneration, and 9071 opens only after;
  - the gateway (a dummy `fluid-ng-gateway`, whose `install` refuses, code 3, like the real one, as long as
    `firewall_closes_7073` does not read 7073 closed in the table, the unit enabled). That function is copied there from
    `paquets/fluid-ng-gateway/racine/usr/sbin/fluid-ng-gateway-config`, which is authoritative: before any test,
    `mise-a-jour.sh` compares the copy to the original, and the installer's `nft_drops_7073` awk program to that
    of the original, and stops at the slightest difference. The fake `systemctl` keeps the enablement of the stateless units (the
    firewall, the closing) by a marker, which `enable` and `reenable` lay, which `disable` removes, and which
    `is-enabled` reads:
    - refusal by `check` and `configure` with `FIREWALL=no` and without `fluid-ng-2fa`, without any module installed or firewall
      removed; the table of the internal ports (`FIREWALL=yes`) read by that function closes 7073; `configure`
      installs it after the conversion and before the webmail;
    - with `FIREWALL=yes`: its `status` sees 7073 closed. The chain emptied by hand (`nft flush chain`), then
      the unit disabled (`systemctl disable`, the table left loaded): each time, `status` in default with
      the ALERT that says 7073 OPEN to the network, then `configure` repairs, on the "internal ports closed" line, and its
      `status` sees 7073 closed again;
    - with `FIREWALL=external`: `check` passes, without a firewall refusal. `configure` replaces the table of the internal
      ports with that of 7073 alone, before the modules, says so on its line, and the gateway installs. The table
      holds only `iif "lo" accept` and `tcp dport 7073 counter drop`, in `policy accept`, and the gateway's function,
      taken from the installed `fluid-ng-gateway-config` as `cmd/gateway-vmtest/essai-vm.sh` does,
      succeeds on the output of `nft -n list table inet fluid_ng`. The declared line is said by `configure` then by
      its `status`, which sees 7073 closed; replayed, "already up to date";
    - the table removed by hand, then the chain emptied, then the unit disabled: each time, `status` in default,
      with the ALERT that says 7073 OPEN, then `configure` repairs and its `status` sees 7073 closed;
    - the gateway taken out of `MODULES`, still installed: the table kept, without a removal line, and read by
      `status`; `check` and `configure` refuse `FIREWALL=no`, the table and its unit left;
    - the gateway removed without purge (`dpkg -r`, a `postrm` leaves it in `rc`): the table kept and read by
      `status`, `FIREWALL=no` still refused; the gateway purged: `configure` removes table, unit and rules, on
      its own line, and `status` no longer reads a table; `FIREWALL=yes` then lays the table of the internal ports again;
  - our packages and the repository, against a file repository pinned at 1001:
    - behind: a library, a module that depends on it, a held package (`hold`) and an old package. `status`
      names the two behind, and the held package apart. `prepare-upgrade` refuses an upgrade that would remove the
      old package, closing nothing. `upgrade` upgrades the library before `install.sh`, Zimbra stopped, then
      refuses the module that would remove the old package (`failed-packages`). Once corrected, it resumes: Zimbra
      stopped for the library, restarted, then the module. The held package stays behind. A second module
      requires the `zimbra-core` of the new archive, which the repository also has and which the GA pin holds at the
      old one: `prepare-upgrade` passes, the modules simulation showing it on the archive's core, and
      `upgrade` upgrades it after the core. A library that would require that core is refused by `prepare-upgrade`,
      closing nothing;
    - above, from GA.7 to GA.8, installed at `1zimbra8.8b1` and our repository at `1zimbra8.7b1+zcsng1`:
      `status` names the four that are above, without the GA package held at 1002. `prepare-upgrade` refuses
      an alignment that would remove a package (a `Conflicts`), closing nothing. The pin of the kept ones is already there, written
      before the simulations, and the rest: the two kept at 1002, candidates at their installed version. It then refuses,
      naming the dependency, an alignment that would want a kept package lower (`<< 3.0`). The archive
      makes `install.sh` ask the repository for `zimbra-bdb-*` itself and a component that depends on it (as
      `zimbra-ldap-components` depends on `zimbra-lmdb`). A component that wants it at the repository's version (`=`), or that
      breaks it (`Conflicts`), is refused by the components simulation, which names it; without the pin, apt would have
      lowered it (a control shows it). `prepare-upgrade` then passes, names the two to align, and says the two
      kept (upstream version higher, `zimbra-bdb-*`), held by the pin. The `install.sh` request lowers nothing,
      whereas without the pin it would lower `zimbra-bdb-*` (the case of the GA.10 test machine). `upgrade` aligns before
      `install.sh`, Zimbra stopped (the postinst notes it), and leaves the two kept, still held: `apt-get
      upgrade` no longer lowers them. A GA.8 package in the same situation is neither touched nor named, and
      `apt-cache policy` gives it at 1002. `status` then names only the two kept, held by the pin. One of them,
      given back to the repository by hand, puts the pin in drift (`status`), and `configure` rewrites it around the other. When
      the repository passes the last one, it is behind, the pin in drift. `configure` makes it leave, and the file
      disappears;
  - the resumption messages: after `failed-install`, the snapshot; after `failed-2fa`, rerun `upgrade` without
    `install.sh`;
  - a step before `install.sh` failing, the archive extraction (a fake `tar`, first in the `PATH`, that
    refuses as long as `tar-refus` exists): `failed-install` with `FAILED_STEP`, Zimbra stopped as a precaution
    (`zmcontrol stop`), `install.sh` never run, access closed; the message names the step and says that `install.sh`
    did not run; `upgrade`, then `reopen`, refuse, restating the step;
  - the zmsetup answers file impossible to write (a directory in its place): `upgrade` stops, before
    any package and before `install.sh`, in `failed-install` with the step "zmsetup answers file"; Zimbra
    stopped as a precaution, access closed; `upgrade` refuses, restating the step;
  - the "safe state before `install.sh`" guard: its text in the installer (sum d50ac4cd…), and its lines of code,
    those of guard 8c8b7015 translated into English, only the texts said having changed (sum 84aa5bf2…, the comment lines set aside); three
    refusals (a link among the copied files; an apostrophe, then a `PATH` key outside the form of names,
    in the localconfig of the fake `zmlocalconfig -s`):
    `failed-install` at the guard's step, the old `.saveconfig` as it was, `install.sh` never
    run, `zimbra.service` still skipped, access closed, and the value never said; one pass, just before
    `zimbra.service` is given back to the boot: the old `.saveconfig` set aside at root in 700, its content kept.
    The fake Zimbra has `/opt/zimbra` at root:root in 755, like a server;
  - the lock: a single pass at a time. Fake daemons are started by `zmcontrol start`, `zmmailboxdctl`
    and `install.sh`, and keep the descriptors left to them. After `upgrade` and after `install`, the lock
    is free while they run, and the next pass passes. A control shows the old `exec 9>`: the daemon
    keeps the lock there. The check is done by `flock -n`, the symptom itself: in the container, root does not read
    the `/proc/<pid>/fd` links of zimbra's processes.
- Under Rosetta, `su -` does not open a login shell: `binfmt_misc` replaces argv[0]. The fakes are
  therefore also in the default `PATH`.

**Same source**, of the same `mise-a-jour.sh`, after the suite: `installeur/essais/meme-source-conteneur.sh`, without
network, in a disposable noble then in a disposable jammy ("On noble, without any dependency", above). The installer's
functions are loaded there as they are, everything that precedes its commands.
- The setup: two binaries of the same source in the repository (1001), a library and `zimbra-lmdb-essai`. The
  second is laid again above the repository, at the same upstream version, as on the GA.10 test machine. A component depends only
  on the library, and the archive's `zimbra-store` depends on the component.
- On noble, without the pin:
  - the component's request lowers `zimbra-lmdb-essai` ("Upgrading … due to" the library);
  - with `APT::Get::Upgrade-By-Source-Package=false`, it lowers nothing;
  - `apt-get install -y` stops on the downgrade;
  - the installer's components simulation refuses: that is the test machine's stop.
- With the pin, written by `above_pin`:
  - the simulation passes, `apt-get install -y` too, and `zimbra-lmdb-essai` does not move;
  - the source then goes up by one revision, still below it. The library's upgrade, simulated then done as
    by `upgrade`, leaves it in place, whereas without the pin it would lower it on noble (a control);
  - `status` says it is held, and `apt-get upgrade` does not touch it.
- On jammy (apt 2.4), the control lowers nothing, and the rest passes the same.

`essais/deux-facteurs.py --avant-maj` then `--apres-maj` (branch `fluid-ng-2fa`) follows an enrolled account
through the upgrade:
- before: app method, backup codes, application password;
- after: the same secret, a backup code from before, the application password over IMAP, and the password
  alone refused.

Its simulator also plays it with mailboxd back without the extension: 6 FAIL, and the account is kept.

**zm-build 0006**, `outils/zm-build/essais/mysql-upgrade.sh <zm-build tree with the series> <work directory>`. It takes as they
are, in the tree, `doMysqlUpgrade`, `isSqlRunning`, `runAsZimbra`, `markMysqlUpgraded` and the log opening.
It plays them in a disposable jammy against a real MariaDB, jammy's 10.6.7 (`jammy` pocket, `universe`), with
a root password that contains `"`, `#`, a space and `$`. What it checks:
- without `mysql_upgrade_info`: `mysql_upgrade` runs in full and returns 0;
- the password appears in none of the command lines collected during that time (more than 1,300, including
  those of `mysql_upgrade` and its `mysqlcheck`), nor in the log;
- same version: nothing to do. `markMysqlUpgraded` writes the version, and does not rewrite a file that is present;
- a wrong password, or a server killed by SIGSEGV under `mysql_upgrade`: returns 1;
- a code 0 with a mute server: returns 1 after two minutes. A server restarted during the wait: returns 0;
- the log is created at 0600, a 0644 log already there goes to 0600, and a symbolic link is refused.

Result of 2026-11-08: 20 pass.

**zm-build 0010**, `outils/zm-build/essais/service-spell.sh <arbre zm-build avec la série>`, in Perl only. It
takes as they are, in the tree then in the base tag as a control, `getInstalledPackages`, `isEnabled`,
`configSetEnabledServices`, `@packageList` and `%packageServiceMap`. It plays them against stand-ins: `dpkg -s` is
a list of packages, `zmprov gs` returns the server's services in LDAP, and `setLdapServerConfig` notes what it would
write. What it checks:
- an upgrade that purged zimbra-spell, `spell` still enabled in LDAP:
  - the server is no longer taken for a spell checker server, so no `aspell.php` URL;
  - `spell` leaves `zimbraServiceEnabled` and `zimbraServiceInstalled`, and the other services stay;
  - zmsetup says so;
- the base, the base tag on the same server: writes other than the tree's;
- zimbra-spell still installed, or `spell` already removed from LDAP: the same writes as the base tag.

Result of 2026-11-09: 13 pass, on the tree up to 0010 then up to 0012. On the test machine, what remains to be seen is
`zmcontrol status` without `spell` after zmsetup, on an upgrade from `ga5-maj`, where zimbra-spell is installed.

**zm-core-utils 0007 and zm-build 0012 (GA.8).** The old spell checker's control scripts leave
`zimbra-core`:
- **zm-core-utils 0007** removes `zmspellctl` and `zmapachectl`, and the two commands `start spell` and `stop spell` of
  `zmrcd`. `zmcontrol` stays as it is: it keeps `spell` in its lists, and skips a service whose script is missing;
- **zm-build 0012** no longer copies those two scripts into `zimbra-core`. `zmsetup` takes `zimbra-apache` out of its packages
  and out of the three places where it skipped it: 0010 took it out of the archive, and `install.sh` purges it.

`outils/zm-core-utils/essais/zmcontrol-spell.sh <arbre zm-core-utils avec la série>`, in Perl and bash only. It
takes as they are, in the tree then at the base tag as a control, `%startorder`, `%allservices` and `doStartup` of
`zmcontrol`. `getEnabledServices` returns `spell` and `mta`, and the paths of `/opt/zimbra` lead to a sandbox where
an `apachectl` stand-in notes its arguments. What it checks:
- the tree: neither `zmspellctl` nor `zmapachectl`, `zmrcd` without `zmspellctl` and with its other commands, `zmcontrol`
  that keeps `spell`;
- `zmcontrol start` on the tree: spell skipped ("missing or not executable"), mta started, code 0, `apachectl`
  never called;
- the control, at the base tag, with its own `zmspellctl` and `zmapachectl`: without `apachectl`, "Starting
  spell...Done." and code 0, without starting anything; with it, `zmspellctl` runs `apachectl -k start` on the httpd
  configuration.

Result of 2026-11-09: 11 pass.

`essais/archive.py` **A14** checks it from the archive onwards, in `zimbra-core`: neither `/opt/zimbra/bin/zmspellctl` nor
`/opt/zimbra/bin/zmapachectl`, `zmrcd` without `zmspellctl`, `zmsetup.pl` without `"zimbra-apache"`. Checked on
four fake archives, with a `zimbra-core` that carries only those four files:
- that of the base tags, and that of a GA.7 (zm-build up to 0010, zm-core-utils up to 0005): A14 fails, and
  names the four markers;
- ours conforms;
- without `zimbra-core`, A14 is skipped.

**zm-build 0013 (GA.8).** What the spell checker purge by `install.sh` guarantees, since 0013:
- zimbra-spell-components 2.0.24, which depends on neither zimbra-httpd nor zimbra-php, is not offered for purge;
- under Debian, a package whose purge dpkg refuses stays selected at install, and `install.log` names what holds it
  (its "X depends on Y" lines);
- zimbra-apr-util-lib and zimbra-apr-lib are purged, before zimbra-apache-base. Only httpd used them: no
  recipe or package of zm-build requires them.

`outils/zm-build/essais/selection-purge.sh <arbre zm-build avec la série>` takes as they are `isInstalled`,
`spellComponentsHoldApache`, the loop and the list, and plays them in a container, without network, with a real dpkg and
empty packages:
1. zimbra-spell-components 2.0.24 and `fluid-ng-spell`: kept, in "ii", "FOUND, kept", the rest purged;
2. upstream's 2.0.23, which holds httpd and PHP: everything is purged;
3. a package that another still depends on: kept, in "ii", "kept" and the dependent named;
4. Zimbra's apr libraries and zimbra-apache-base: the three purged.

Result of 2026-11-09: 20 pass. The control, the tree up to 0012, without 0013, returns 11 failures: the test sees
what 0013 changes.

**On the test machine**:
- first test on 2026-11-08, GA.3 to GA.4 on 22.04: failure in `install.sh`, on `mysql_upgrade` (above);
- second test, from `ga3-2fa`, with `mysql_upgrade_info` written by hand, which `prepare-upgrade` now does:
  `install.sh` passes. `upgrade` then stopped on two defects of the installer, fixed
  since:
  - the `zmcontrol -v` pattern expected `_GA_4`, whereas the real output carries `.GA.4.`;
  - the daemons started during `upgrade` had inherited the lock descriptor, and the resumptions were refused.
- the rest (two-factor authentication, `essais/apt.py`, `essais/serveur.py`, `deux-facteurs.py --apres-maj`,
  `reopen`) is under way.

**The empty packages of transition, on stubs**, `bash installeur/essais/transition-essai.sh`: any user, without network, 22 checks (the nine go, the guards, the simulation that refuses, apt-get that fails, the manual mark, the second pass). **On a test server**, `sudo bash installeur/essais/transition-vm.sh <installer>`: the real apt and dpkg, on a server where the nine empty packages sit beside the nine modules; it proves that the system accounts and groups, the units and their state, the settings (sums), the data (paths, owners, modes) and `dpkg --verify` of our packages are the same after the removal, that a second pass changes nothing, and that `autoremove` proposes nothing of ours.

**The Recommends, on stubs**, `bash installeur/essais/recommends-essai.sh`: any user, without
network. `apt-get`, `dpkg-query` and `apt-config` are fakes; apt's history is written by the test, with a
gzip rotation. What is checked:
- jammy's list (133, `tilix` in it, neither `libreoffice-math` nor `poppler-data`), none for noble;
- the removal of only the packages that pass the four conditions, with the list and the versions; a package laid
  before our modules, kept and reported; a package held by `Depends`, or outside the list, not touched;
- without history, or without a transaction that lays a `fluid-ng-*` (an upgrade does not count): nothing removed, and the ALERT;
- the guard: a Zimbra, a base package, a failing simulation, an installation; then apt's failures;
- `APT_CONFIG`: returned when `apt-config` says `false`; refused when `apt.conf.d` wins, or when it is already
  set.

`install-sh-conteneur.sh` also checks, with the container's `apt-config` (noble and jammy), that the apt run by
`install.sh` installs without the Recommends, and that a `apt.conf.d` file that says `1` wins, with the ALERT.

**The zcsplus documents, on stubs**, `bash installeur/essais/briefcase-essai.sh`: any user,
without network, nothing written outside a temporary directory, with the real `rsync`; the installer's functions are
read from the script itself. What is checked:
- on the route: the `prepare-upgrade` line and its counts; the copy into the volume, without rewriting a file already
  there, identical; the files and directories created at 640 and 750; the mode and date of the volume's directories
  unchanged, except those that receive an entry; the log; then `store-briefcase` erased, the volume with its
  bytes; a mute resumption; an `rsync` that copies nothing, seen on the re-read, nothing erased; a resumed erasure;
- the erasure: a file that is the volume's (hard link) kept, with the ALERT and the counts; alone, a different
  file or one absent from the volume kept;
- the refusals: a different volume file, a link in it or in the volume, `store-briefcase` as a link,
  `store-briefcase` and the volume merged or one inside the other, another owner or group on either
  side, a missing volume directory, unreadable `zimbra_store_directory`, `rsync` absent; the space, summed over
  two volumes, with the packages in `prepare-upgrade`, without them in `upgrade`, and the packages on the single file
  system of `/opt/zimbra` when a volume is elsewhere;
- a volume as a link, accepted; `store-briefcase2` copied into `store2`;
- off the route: said, never copied, erased or refused;
- seventeen mutants killed: without `--ignore-existing`, `--omit-dir-times` or `--no-perms`, `umask 022`, without the comparison
  of the files already there, without the re-read, the copy or the plan off the route; the erasure without the same-inode guard
  or without the comparison; the overlap not seen, whole or one inside the other; the space not summed, without the
  packages, or the packages on any file system; the volume as a link refused; the owner of the volume's directories
  not seen (skipped without a second group).

**full-upgrade, on stubs**, `bash installeur/essais/full-upgrade-essai.sh`: any user, without
network, nothing written outside a temporary directory. The installer's functions are read from the script itself,
its paths moved. The installer, `migration-11.4.sh`, `systemd-run`, `systemctl`, `nft` and `dpkg-query` are
fakes; `systemd-run` runs the unit's part in the background. What is checked, with the exact sentence expected:
- each line of the two tables of "A single command: `full-upgrade`", including the three cases of step 2 and the last
  message said again;
- nothing changed as long as 0c has not received "yes": the system compared before and after, only the step 0 reads
  run;
- the refusals of steps 0, 0b and 0c, the lock, `--lu`, `--suivre`, the state changed between the terminal and the unit, the exact
  `systemd-run` arguments, the order of the summary;
- the units of stopped runs, forgotten on rerun, after "yes" or at the summary alone without a question, and only
  those: not on a "no", nor for a code 0, a run without a code or a unit that is no longer "failed"; a
  refused `reset-failed` said again at the summary;
- the `FIREWALL=no` line, whose list is that of the `FIREWALL=yes` table, and which ends like the `external` line
  in its five cases (office machine; `OPEN_CONSOLE` with or without `ADMIN_NETWORKS`; `ADMIN_NETWORKS`
  filled or empty); the `external` line, word for word the one from before;
- that a step ends with its command, even when a child keeps its error output, and returns its code;
- that the snapshot's name is cut at 200 characters, without cutting an accented letter, even under `LC_ALL=C`;
- that the fakes follow the sentences of `migration-11.4.sh` and of the installer.

On 2026-11-24 on the build machine: 116 ok, no FAIL. Nine mutants of the installer (a new ALERT
ignored, `before` never replayed, `KillMode` removed, the step followed through a pipe, the name cut in bytes, the name cut
outside `C.UTF-8`, the earlier `FIREWALL=no` line, its end written apart, the office machine without it) each
make at least one check fail. The earlier `external` line passes the word-for-word checks.
On 2026-11-25, with the units of stopped runs: 161 ok, no FAIL. Six mutants of `fu_forget_stopped`
(its call removed, the code ignored, a code 0 taken for a stop, systemd's state ignored, the refusal absent from the summary,
the call skipped at the summary alone) each make at least one check fail.
On 2026-11-28, with the services route (its settings moved likewise, `SV_TRACE` and `CONFIGURE_GEN_FILE` included):
161 ok, no FAIL. The test's archive is a real tgz, which the services route reads: it does not find the installed
`zimbra-core` in it, and takes the full route. An unreadable archive would be a refusal.

**The services route, on stubs**, `bash installeur/essais/services-essai.sh`: any user, without
network, nothing written outside a temporary directory. The installer's functions are read from the script itself,
its paths moved. The packages are real .deb files made by `dpkg-deb`, with the dpkg information that goes with them
(control members, `.list`, conffiles); `apt-get`, `apt-cache`, `dpkg-query`, `dpkg --audit`, `systemctl`,
`systemd-run`, the `<module>-config` commands, `nft` and `zmcontrol` are fakes, `dpkg-deb` the real one. The fake `apt-get`
plays the postinst scripts: each package laid in "ii", in the order of the call, replays its module's install if its route
is there. The webmail's fake install notes whether it found closed the gateway socket intended for it; its
status then fails, once that socket is reopened (`passerelle=a_rejouer`, what the GA 118 rehearsal showed on a test machine). What
is checked, with the exact sentence expected:
- `configure-gen` written by `configure`, `install` and `upgrade`, never after a failure; an ALERT if it cannot be
  written; the very lines of the switch;
- the services route: no trace, no `etat`, no Zimbra stop; `NEEDRESTART_SUSPEND=1` at each apt; the plan;
  `--suivre`; three services at a time; the sockets of EAS and of the gateway; "no" at step 0c;
- the full route for each condition that leads to it: `fluid-ng-2fa` or `zimbra-core` behind, archive changed,
  package new or removed by the simulation, access closed, archive absent or of another fingerprint (which step 0 refuses
  at once, without a snapshot asked); "nothing to upgrade";
- each refusal: unreadable archive, not enough space to read it, `configure-gen` absent, another generation, an answer
  changed (named), ARCHIVE alone changed (no refusal), service in default, route absent, .deb absent or there
  twice, a .deb rebuilt under the same version by the check of the recognised .deb, `apt-get update` and simulation failing;
- the return: done (state put back, versions from before, health, code 1, copies erased), the EAS service stopped with its
  active sockets, the EAS units stopped before S1 (state copied, put back, said lost), apt failing in S2, the timeout
  on the dpkg lock, missed return (ALERT at the head, copies kept), refusal with the return by hand; S1
  failing; versions changed before S1;
- the interrupted run: unit killed, closing that reruns S1's units, `dpkg --audit` not empty, a package outside
  "ii", a cut after the versions change, a service slow to answer (waited for), a trace `DIR` outside the
  runs (refusal); the full route that says the trace, writes it in `alertes-pas0` and says it again at 0c,
  then closes it at its end, or keeps it with an ALERT at the summary;
- the replay of the installs: in S2, after the postinst scripts that found the gateway stopped, in the order of `configure`
  and in the only order expected; in S4 likewise; at the closing of a run cut in S4; the gateway alone (the
  webmail and EAS replayed, which 0c names); at the closing, a replayed install failing, which keeps the trace and
  the copies; the refusal of step 0 when a service to replay is in default; a service
  without its route, a service outside `MODULES` and a module outside SERVICES, never replayed; a service put in default
  by its replayed install, which S3 judges, and the missed return that follows; a replayed install failing, which leads to S4.

On 2026-11-28 on the build machine: 52 ok, no FAIL. Five mutants of the installer (S1's units rerun at the closing
removed, `NEEDRESTART_SUSPEND` removed, the earlier state not put back in S4, the cache .deb taken without a
check, `configure-gen` always judged equal) each make the checks that target them fail.
The same day, after the review: 59 ok, no FAIL. Seven more mutants each make the checks that target them
fail: the refusal for lack of space, the refusal of an unreadable archive, the trace ALERT outside `alertes-pas0`, the
health judged in one go at the closing, apt without a timeout on the dpkg lock, the loss on return not said, the trace
`DIR` taken without a check.
The same day again, with the replay of the installs, on the build machine: red on the GA 117 installer
(56 ok, 15 FAIL, including S6 and H1, which replay rehearsal A), then 71 ok, no FAIL. Ten replay mutants each
make the checks that target them fail: no replay in S2, in S4 or at the closing, no health of the replayed services at step 0, S3 that judges only
the plan, the replay without the route, from the start of the order, outside SERVICES, and
a replayed install failing ignored, in S2 or at the closing.

The spell checker (checks P1 to P7): alone and running, it goes up on the services route, with nothing stopped and
its install replayed; with the webmail, in the order of `configure`; cut (its file of settings gone) or ill, the route
refuses; a failing upgrade comes back; its empty transition package goes up with it. Red on the installer of GA 152 (the
route refuses "behind outside the services"), green after.

**The `configure` generation**, `bash installeur/essais/configure-gen-essai.sh`: any user, without
network, nothing written; `--somme` prints only `CONFIGURE_SUM`, for a new row of the table. What is checked,
on the installer's text:
- each function has its form: "`name() {`" on its line, ended on its line or by "`}`" alone;
- no call by variable (a command word that starts with an expansion) in the functions taken, outside a judged
  list, one line per variable with its reason (`TFA`, `c`: a package's `<module>-config`; `ON_FAIL`: the failure
  hook, which lays nothing); each entry of the list is seen, otherwise it is stale;
- no path of the installer's tree (`$0`, `BASH_SOURCE`, `FU_SELF`, `FU_MIG`) in the functions taken, outside
  the apostrophe and in the heredocs that expand, except in `self_cmd`, which prints only the command to type;
- `ANSWER_KEYS` is the list of the keys of `load_answers`;
- `CONFIGURE_GENS` has one row per generation, from 1 to n, and `CONFIGURE_SUM` is that of the last.

Then the same checks on thirteen mutants of the text, in memory: a call by variable (at the head of a line, after
`&&`, in `$( )`), `$0` and `FU_MIG` in `configure`, a new key, which must fail; `$0` in an awk program
between apostrophes, which must pass; a comment, a line of a function outside the closure and a line of the
table, which must not move the sum; a line of code in `configure`, a comment in a heredoc taken and
a line outside the functions, which must move it. On 2026-11-28: 21 ok, no FAIL, on the workstation and on the
build machine; the closure takes 262 functions out of 402.

## Design: fluid-ng-convert and OnlyOffice (fluid-ng-office)

fluid-ng-convert is coded: what the installer does with it is above (the modules, "The conversion"). OnlyOffice
is too, on the mail server side (`OFFICE=`) as on the office machine side (`ROLE=office`): the rest of this
section says what the installer does, and "Tests of the office path" what is checked of it. Decisions of
Decision of 2026-11-09: fluid-ng-convert, attachment preview and indexing without OnlyOffice, is mandatory in v1;
OnlyOffice, the editing, is an optional module, "planned in the installer", whose settings the console displays.
The Document Server must be able to go on a separate machine, and multi-server will come one day: nothing here
closes that door.

### fluid-ng-convert, installed by default: coded

What was designed here is done: `MODULES` and the role name it by default, `CONVERT=no` gives it up without an alert, the
order of `configure` places it after the console, its two sockets, the single mailboxd restart on `ext=no` (or
the single restart of `configure`, after the modules, when there is one), and what `status` expects with the
webmail.
- **A server that has Network's convertd** (its extension under `lib/ext/convertd`, as on zcsplus): its
  users have attachment preview and indexing, and the upgrade removes them from them. Without `fluid-ng-convert`
  in `MODULES`, `check` says so with an ALERT, even with `CONVERT=no`, which gives it up on a server that
  never had them. It is not a refusal.
- **The `Recommends` of `fluid-ng-office`** pulls `fluid-ng-convert` in with it. It never arrives without its install:
  `OFFICE` requires the conversion in `MODULES` and `CONVERT=yes` ("OnlyOffice", below), and `check` as
  `configure` refuse otherwise.

Still open:
- the space under `/usr` (LibreOffice, poppler-utils), to be measured on a test machine; the role will check it before apt;
- memory: the `check` alert is at `MIN_RAM_MB` plus 2,048 MB, the service's `MemoryMax`. The floor below
  which `check` would refuse is to be set from the measurement.

### fluid-ng-limites, the sending limits: switched on by the first configure after a fresh install

The module (`fluid-ng-limites-config install|remove|status`) is Zimbra's cbpolicyd, quotas only, switched on and off in one
gesture. The installer treats it differently from the others on three points:
- **After a fresh install**: `install` leaves a mark when the package is not there yet (it depends on `zimbra-mta`, so it
  cannot be). The first `configure` that follows, with the packages laid as in "Usage" (by hand, or by the Ansible role at its
  `configure` step), runs `install --defauts actives` if the package is installed, without naming the module in `MODULES`
  (the answers stay as written): the default limits hold from the first mail, and `status` lists the module. Any `configure`
  removes the mark, that of an upgrade too, which never switches the module on; the module installed or not. A server that
  cannot take it (no MTA here, say) is told with an ALERT and is not stopped.
- **An existing server** has no mark: nothing adds the module to `MODULES`, and the package, laid by the GA's apt line, is
  inactive. The console offers to switch it on.
- **A module that was never switched on, or was switched off, is left alone by `configure`.** It replays `install --defauts
  proposees` for a module that is on (or partly on, to repair it) and leaves one that `status` reports as inactive (exit 3):
  `status` then says "switched off", not "faulty". To switch it on, run its own command, `fluid-ng-limites-config install`.
  A package laid after the first `configure` of a fresh install is in that case: one command, no surprise.

Its name is not in `MODULE_NAMES`: that list holds the names from before the renaming and their empty packages of transition.

### OnlyOffice: two packages, the Document Server here or elsewhere

- **`fluid-ng-office-ds`**: the Document Server, official binaries unmodified. Since its 9.4, the Community edition runs
  in memory: no database, no RabbitMQ, no Redis. The tree belongs to root outside `/opt/zimbra`, the service runs under its
  own user, never zimbra: it opens documents that come from outside, and must see neither `localconfig`
  nor the mailboxes. It goes on the machine that carries the Document Server: the mail server in `local`, the office
  machine in `remote`. The name is ours: the office machine has no Zimbra, and Zimbra's installation scripts
  react to the name `zimbra-onlyoffice`.
- **`fluid-ng-office`**: always on the mail server. The `/ds/` route, the webmail's wiring (its
  address, its secrets), the probe and the state file.

**Answers file of the mail server**:

| Key | Values | Effect |
|---|---|---|
| `OFFICE` | empty (default), `local`, `remote` | empty: no OnlyOffice. `local`: the Document Server on this server. `remote`: on another machine ("The office machine"). `local` and `remote` require `fluid-ng-convert` in `MODULES` and `CONVERT=yes` (the preview goes through it first), and the webmail, `fluid-ng-front`, in which the editor opens |
| `OFFICE_URL` | `https://<name>[:port]/`, in `remote` | the office machine's relay, as seen from this server. The name must be in its certificate, and resolve from this server (`/etc/hosts` or DNS): `configure` refuses it otherwise, and the `/ds/` route goes to the address it has then (`docs/fluid-ng-office.md`, "The route does not depend on DNS"). The relay listens on 443; another port, from 1 to 65535, serves only behind a redirection. The port is rewritten without a leading zero (`:09443` becomes `:9443`), and `:443` is omitted. The final slash is added if it is missing |
| `OFFICE_CA` | path, in `remote` | the office machine's relay certificate, pinned (`proxy_ssl_verify`) by the mail server's nginx, the only one to read it. Key absent: `/root/fluid-ng-installer/office-ca.pem`, which must exist; `configure` puts it back to root, at 0600, like the rest of that directory (a certificate copied by hand often arrives there at 0644, and `essais/serveur.py` refuses it, I3). A link at that path is not followed: its target stays as it is, and `check` as `configure` alert if it is not root at 0600. A path given elsewhere stays as it is. Key empty (`OFFICE_CA=`): the system's authorities, for a relay with a recognised certificate |

`OFFICE_URL` and `OFFICE_CA` go only with `OFFICE=remote`: with `OFFICE` empty or `local`, the reading of the file
refuses them, like `OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` and `OFFICE_CA_COURRIER`, keys of the office machine.

**`MODULES` and `OFFICE`**, which `check` makes agree, and which `configure` refuses before any change if they do not
agree:
- empty: neither `fluid-ng-office` nor `fluid-ng-office-ds` in `MODULES`;
- `local`: both;
- `remote`: `fluid-ng-office` alone.

**The secrets** never go in the answers file, nor on a command line, on the model of
`admin-password`. The commands receive only paths.
- **the JWT secret**, shared between the Document Server and the webmail: 64 hexadecimal characters, drawn where the
  Document Server is installed. In `local`, by `configure`; in `remote`, by the office machine's `install`.
  It is in `/root/fluid-ng-installer/office-jwt` (0600 root). In `remote`, the administrator copies it to the same
  path on the mail server (scp, or the role with ansible-vault). The installer refuses a link, a file
  readable by anyone other than root, of more than one line, or that is not a line of 32 to 1,024 characters among
  `[A-Za-z0-9._~+/=-]`, the set of `fluid-ng-office-ds-config`. In `local`, `configure` draws it if it is missing; in
  `remote`, `check` and `configure` refuse as long as it is not copied;
- **the sealing key** is the webmail's own. It is drawn by `configure` on the mail server,
  in `/root/fluid-ng-installer/office-scellement` (0600), and does not leave it. It must differ from the JWT secret
  (`office.New` refuses otherwise): `configure` compares the two in the shell, never on a command line, and
  refuses before any change when they are equal;
- **their copies**: `fluid-ng-office-ds-config` copies the JWT secret into the Document Server's setting (0640
  root:fluid-ng-office-ds); `fluid-ng-office-config` copies both into the webmail's setting (0640
  root:fluid-ng-front);
- **changing a secret**: a new file, then `configure` on both sides, the office machine first. The
  Document Server is then restarted cleanly ("The office machine", `upgrade`, for what the stop does with open
  editing sessions).

**How the browser reaches the Document Server: Zimbra's proxy on 443**, under `/ds/`, a route of
`/etc/fluid-ng/nginx.d` laid by `fluid-ng-office`, rather than port 7084:
- no extra public port: 7084 is in the 7000-7999 range, which the firewall closes to the network on purpose;
- a single origin for the browser, webmail and editor: no CORS, no widened content policy;
- in `remote`, the office machine accepts only the mail server or servers: the browser never goes there.

The Document Server knows its prefix by `X-Forwarded-Prefix`, its host by `X-Forwarded-Host` and its scheme by
`X-Forwarded-Proto` (it takes the first value). The route sets them: `https`, the request's host (`$http_host`)
and `/ds`. The co-editing WebSockets go through Zimbra's proxy. The route refuses the Document Server's internal paths
(`info`, `internal`, `docbuilder`…) to any caller: they stay reachable only directly on
127.0.0.1:8000, which its own nginx configuration reserves to the loopback. If the path test fails, it will be necessary to
open 7084 to the clients by a firewall exception, in `local` only, and to open the office machine to users in
`remote`: to be decided then.

**How the webmail reaches the Document Server: its own nginx, over the loopback**, in both modes. Its
Document Server address is `https://<HOSTNAME>/ds`, the name the installer announces (`zimbraPublicServiceHostname`),
the one the browser loads. But the webmail does not resolve it: it connects to the address that the installer gives it
(`--dial`, below), `127.0.0.1:443`, with that name in SNI and in `Host`. Zimbra's nginx then chooses the
block as for a browser, and `/ds/` leads to the Document Server, directly in `local`, through the relay in `remote`.
Thus:
- the webmail never reaches the relay, and only the mail server's nginx pins `OFFICE_CA`; Zimbra's authority
  is enough for the webmail;
- neither a pinning NAT nor an internal DNS is involved: nothing to check in `check` for this path.

What the installer knows about this path:
- the firewall (the `inet fluid_ng` table, and the closing table during an upgrade) lets the loopback through before
  any other rule;
- the proxy listens on 443 on all addresses: `zimbraIPMode=ipv4`, which the installer sets, gives `listen 443`;
  in `both`, `[::]:443 ipv6only=off` covers 127.0.0.1. In `ipv6` alone (a server installed otherwise), the address
  is `[::1]:443`. The port is `zimbraMailSSLProxyPort` (443 by default): the installer reads them on the server;
- a domain with `zimbraVirtualIPAddress` has a block that listens only on that address: over the loopback, its name
  would fall on the default block and its certificate. The name taken is therefore `HOSTNAME`, served by a block listening
  on all addresses, like the browser's.

In `local`, the Document Server, for its part, reaches the webmail through the system resolver: it downloads the document and
calls the webmail back under `https://<HOSTNAME>/ng/`. `check` already allows it: `HOSTNAME` must resolve there to an
address that the server carries, outside the loopback ("Requirements"). The probe of `fluid-ng-office-config status` checks
it ("check, status, upgrade").

**The flows, in `remote`**:

| From | To | For |
|---|---|---|
| the browser | the mail server, 443, `/ds/` | the editor: `api.js`, WebSocket |
| the mail server, its nginx alone | the office machine, 443 (the relay) | `/ds/` relayed, including the calls of the webmail and of the probe, which go through that nginx: the version (`CommandService`), the result of an editing session (the download address, rebuilt on `https://<HOSTNAME>/ds`) |
| the office machine | the mail server, 443, under `/ng/` | the document to edit, then the webmail's callback (sealed access) |

On the office machine, the firewall opens 443 only to the addresses of `OFFICE_CLIENTS`, and the relay refuses the same internal
paths as `/ds/`. The Document Server (8000) stays on the loopback, and reaches nothing other than the
mail servers ("What the Document Server connects to", below). On the mail server, nothing more is
open: 443 already is, and the route reserves the Document Server's server API to the loopback
(`docs/fluid-ng-office.md`, "The server API, on the loopback only"). The office machine verifies the mail server's
certificate (`OFFICE_CA_COURRIER`).

### The office machine: `fluid-ng-installer` with `ROLE=office`

**Recommended: the same installer, with a role**, rather than the Ansible role alone.
- One more key, `ROLE`: `all` by default (today's single server), or `office`.
- The same tool serves both machines: the same reading of the answers file, the same commands (`check`,
  `install`, `configure`, `status`, `upgrade`), the same firewall (the `inet fluid_ng` table, unit), the same apt source and
  the same pin, the same log.
- The Ansible role takes `fluid_ng_role: office`, and calls the installer as it already does. The role alone would have
  duplicated the firewall, the apt source and the checks, with no path outside Ansible: the documentation and the tests
  start from the installer.
- **Multi-server**: `ROLE` is its door. Other roles will come (`mta`, `store`, `proxy`…), each with
  its own steps. Nothing in `office` assumes a single mail server: `OFFICE_CLIENTS` is a list.

**Its keys**:

| Key | Values | Effect |
|---|---|---|
| `ROLE` | `office` | this machine carries only the Document Server |
| `OFFICE_URL` | `https://<name>/`, without a port | its own name, as the mail servers reach it: the relay's certificate is drawn for it. The relay listens on 443 |
| `OFFICE_CLIENTS` | IPv4 or IPv6 addresses, optional `/prefix`, separated by spaces | the mail servers admitted: the firewall opens 443 to them, and the relay accepts only them. The Document Server can also reach them ("What the Document Server connects to"). Mandatory |
| `OFFICE_DS_ALLOW` | single addresses, IPv4 (or `/32`) or IPv6 (or `/128`), optional | what the Document Server can reach besides `OFFICE_CLIENTS`: the address a mail server's announced name leads to, when it is not the one it comes from (NAT, load balancer). A range is refused. Neither the firewall nor the relay take it into account |
| `OFFICE_CA_COURRIER` | path, optional | the authority of the mail servers' certificates, several in one PEM file if need be. The Document Server downloads the documents there and calls the webmail back there, verifying the certificate. Without a file, the system's authorities |
| `APT_REPOSITORY` | `fluid-ng` (default), `no` | `fluid-ng`: our repository, its key and its pin, as on a mail server (below). `no`: apt as the administrator has set it, which must carry `fluid-ng-office-ds` (`check` verifies it). `zimbra-mirror` is refused: Zimbra's mirror does not have the Document Server |
| `APT_URI`, `FIREWALL` | as elsewhere | `FIREWALL` mandatory, with no default value ("Firewall"); `yes`, `no` or `external` as on a mail server ("The office machine's firewall", below) |
| `APT_KEY` | path, optional | the test key, for tests only, as on a mail server ("Apt repository"): laid in place of the embedded key |

Zimbra's keys (`HOSTNAME`, `ARCHIVE`, `MODULES`…) and those of the mail server (`OFFICE`, `OFFICE_CA`) have no
meaning there: the reading of the file refuses them. Conversely, on the mail server, it refuses
`OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` and `OFFICE_CA_COURRIER`. `ROLE` takes only `all` or `office`.

**The office machine's apt source.** It has no zimbra-core to carry `zcsngConfigureApt`, nor the copy of
our key that the archive carries. The installer therefore writes the three files itself, at the same paths and in the same
form as `zcsngConfigureApt` on a mail server:
- the key, `/etc/apt/keyrings/fluid-ng-apt.asc`, embedded in the installer. `essais/office.sh` verifies that it is
  `outils/depot/zcs-ng-apt.asc` as it is: a new key goes in both;
- the source, `/etc/apt/sources.list.d/fluid-ng.sources`: `APT_URI`, the machine's series, `main`, amd64,
  `Signed-By` on that key;
- the pin, `/etc/apt/preferences.d/fluid-ng`: `zimbra-*` and `fluid-ng-*` from the origin of `APT_URI` at 1001.
Each file is rewritten only if it differs, at root, at 0644. The files of before GA 152 (`zcs-ng.sources`,
`preferences.d/zcs-ng`, `keyrings/zcs-ng-apt.asc`) are removed in the same run, the source before the new one
is written, and each removal is said. `apt-get update` follows when one changes, or when apt
does not yet use the source. An apt `W:`, `E:` or `Err:` line on our address stops `install`: a
refused signature is only a warning for `apt-get update`.

**What the Document Server connects to.** It downloads the documents from the mail servers and calls the
webmail back there; nothing else on the network concerns it. `configure` therefore bounds it by a drop-in of its unit,
`/etc/systemd/system/fluid-ng-office-ds.service.d/fluid-ng-egress.conf`: `IPAddressDeny=any`, then `IPAddressAllow=`
for the loopback (`localhost`: the relay, systemd's resolver), each entry of `OFFICE_CLIENTS` and
of `OFFICE_DS_ALLOW`, and the name servers of `/etc/resolv.conf` outside the loopback (a zoned address, `fe80::1%eth0`,
is left out: `IPAddressAllow` does not take it). systemd holds it in the service's cgroup, by BPF programs:
docservice and each x2t it starts, inbound as outbound, with or without the firewall (`FIREWALL=no` and `external` keep it).
The firewall, for its part, filters only inbound.
- What it costs: an image inserted by its address, anywhere other than on a mail server, does not load.
  The editor shows its download error. The kernel drops the connection without returning an error: with
  `fluid-ng-office-ds` 10.0.0.169-zcsng2, the user waits 2 min before the error. Since 10.0.0.169-zcsng3, the
  Document Server itself refuses any image requested by its address, at once and whatever the address
  (`docs/fluid-ng-office-ds.md`, "Outbound requests"): the drop-in is the second layer.
- The name servers are read again at each `configure`: a changed `resolv.conf` (DHCP, another resolver) requires a
  `configure`, without which names no longer resolve. `status` sees it: the drop-in is no longer the answers' one.
- `status` verifies that the drop-in is the answers' one, that systemd read it (`NeedDaemonReload`, `IPAddressDeny`),
  and that the service started after it (`ActiveEnterTimestamp`): a Document Server started before runs without it.

**What `ROLE=office` does**:
- **`check`**:
  - Ubuntu 22.04 or 24.04, amd64, and no Zimbra;
  - `hostname -f`, a full name;
  - memory: refusal below `OFFICE_MIN_RAM_MB` ("Memory and disk space");
  - space: refusal below `OFFICE_MIN_DISK_MB` ("Memory and disk space");
  - 443 free, unless it is already the relay's (`fluid-ng-office-ds-relais.service` active);
  - `nginx.service` stopped: an Ubuntu nginx already in service would hold 80 and 443, and `install` masks it;
  - `OFFICE_CA_COURRIER`, if given, readable and in PEM;
  - the JWT secret, if it is already there, conforming (above);
  - nft, with `FIREWALL=yes`;
  - `/sys/fs/cgroup` in cgroup v2, Ubuntu's default: without it, systemd cannot bound the Document Server's
    connections. `check` says what it will reach;
  - with `APT_REPOSITORY=fluid-ng`, our repository's index reached; with `no`, a source that carries
    `fluid-ng-office-ds`, unless it is already installed.
  `OFFICE_CLIENTS` (non-empty, each entry an address, prefix included), `OFFICE_DS_ALLOW` (single addresses) and
  `OFFICE_URL` (without a port) are verified as soon as the file is read.
- **`install`**, after `check`, in this order:
  - the apt source, the key and the pin (with `APT_REPOSITORY=fluid-ng`);
  - `systemctl mask nginx.service`, then Ubuntu's `nginx` package, in that order: the relay is Ubuntu's
    nginx, started by the package's unit (`fluid-ng-office-ds-relais.service`), and the mask prevents nginx's
    `postinst` from opening its default site on 80. `fluid-ng-office-ds` only suggests it: on the
    mail server, it would fight with Zimbra's proxy;
  - `fluid-ng-office-ds`. A package already installed is left: `upgrade` upgrades it;
  - then the steps of `configure`, and `status`.
  Neither archive nor `install.sh`.
- **`configure`**:
  - the JWT secret, drawn if missing;
  - `OFFICE_CLIENTS` written in `/root/fluid-ng-installer/office-clients` (0600), one address per line, rewritten
    only if it changes;
  - the firewall, **before** the relay: 443 is never open to all;
  - the Document Server's outbound connections, before it starts ("What the Document Server connects to"): the drop-in, rewritten
    only if it changes, then `systemctl daemon-reload`. A Document Server already running is then restarted, its
    clean stop handing the open editing sessions back to the webmail: systemd attaches the lists when the service starts;
  - `fluid-ng-office-ds-config install --jwt <office-jwt> --distant --nom <name from OFFICE_URL> --clients
    <office-clients> [--ca-courrier <OFFICE_CA_COURRIER>]`. `--clients` is read again at each pass: a changed list
    reloads the relay, without restarting the Document Server;
  - then `status`.
  `configure` touches neither apt nor the packages.
- **The office machine's firewall**: the same `inet fluid_ng` table, the same file and the same unit as on a
  mail server, other rules. The loopback and established connections pass; 443 is open to the
  addresses of `OFFICE_CLIENTS`, IPv4 and IPv6 apart; 443 and 8000 are closed to the rest. The Document Server listens
  only on the loopback, and 8000 is closed all the same. `FIREWALL=no` removes the table and the unit: only the relay filters
  then, by its own list, and `status` says so, then what a firewall must do, with the end of the line
  of `external`: "FIREWALL=no: no table here; your firewall must open 443 to OFFICE_CLIENTS
  (<addresses>) only and close 8000 to the network." `FIREWALL=external` removes them likewise ("firewall: removed (FIREWALL=external)"), and
  `configure` then `status` say at each pass what the upstream firewall must do, without verifying it:
  "firewall: external (declared): upstream, open 443 to OFFICE_CLIENTS (<addresses>) only and close 8000 to the
  network". The relay keeps its own list.
- **`status`**: that of `fluid-ng-office-ds-config`, with the path of the relay's certificate, its SHA-256 fingerprint and
  its end of validity. The administrator copies that certificate into `OFFICE_CA` on each mail server (at root,
  at 0600), and compares the fingerprint. It also says what the Document Server connects to. A defect of the Document Server, a mode other than
  `remote`, a firewall that opens 443 to no mail server, or outbound limits that do not hold (the
  drop-in absent or different from the answers, not read by systemd, or newer than the service's start) make
  `status` fail.
- **`upgrade`**: apt's index read again (with `fluid-ng`, the source, the key and the pin rewritten if need be), the upgrade of
  our packages (`repo_up`, written to serve outside a GA), then `status`. The `postinst` of `fluid-ng-office-ds`
  restarts the module in service. `repo_up` takes only our packages whose candidate is at priority 1001 or above:
  with `APT_REPOSITORY=no`, an administrator's preference at that level is needed on the source that carries
  `fluid-ng-office-ds`, otherwise `upgrade` upgrades nothing. No `prepare-upgrade` or `reopen`, refused: the
  Document Server has no GA. A co-editing session open during the upgrade is
  cut. The Document Server's clean stop sends the webmail, for each open document, an end-of-editing callback
  (state 2), which saves it: about thirty seconds with open editing sessions. A refused callback (HTTP 429 or 5xx)
  is retried three times (1, 2 then 4 s); after that, the editing is kept in the Document Server's storage. A
  reopening of the same document takes it up again, and closing it saves it: it comes back to the webmail by itself, unless
  the webmail refuses it.

**The relay's certificate**: `fluid-ng-office-ds-config install --distant --nom <name>` draws a self-signed one for
that name (DNS SAN, or IP if the name is an address). It keeps it from one installation to the next as long as the name does not
change. A certificate supplied by the administrator (internal PKI) will come later.

### The office packages: what the installer calls

**`fluid-ng-office-ds-config install|status|remove`**, on the Document Server's machine:
- `install --jwt FILE [--distant --nom NAME --clients FILE] [--ca-courrier FILE]`:
  - `--jwt`: one line of at least 32 characters;
  - `--clients`: one entry per line; empty lines and comments ignored. An invalid entry, or none:
    code 2, nothing changed;
  - `--ca-courrier`: in `local`, Zimbra's authority by default;
- `status`: `service=actif|inactif`, `sante=oui|non`, `mode=local|distant`, `relais=actif|inactif|absent`; in
  `distant`, `certificat=<path>` and `empreinte=<sha256>`; `marqueur=oui|non`. No state file: the console
  reads that of `fluid-ng-office`.

**`fluid-ng-office-config install|status|remove`**, on the mail server:
- `install --mode local|distant --jwt FILE --scellement FILE --dial ADDRESS:PORT [--url OFFICE_URL] [--ca
  OFFICE_CA]`:
  - in `local`, `/ds/` leads to 127.0.0.1:8000; in `remote`, to the relay of `OFFICE_URL`, at the address its name
    has at that `install`, the name in SNI and verified (`proxy_ssl_verify` on `OFFICE_CA`). Thus Zimbra's proxy
    reloads whatever becomes of that name, and an absent office machine makes only `/ds/` answer, with 502. A name
    without an address is refused before any change (code 3);
  - it writes the webmail's OnlyOffice settings: the address `https://<HOSTNAME>/ds` in both modes, and
    `--dial`, the address and port where the webmail connects to reach it: a literal IP address, never a
    name, since the point is to avoid DNS (`127.0.0.1:443`, or `[::1]:443`, above). The webmail receives it in
    `FRONT_OFFICE_DIAL` (its `-office-dial` option), admitted only with the other `FRONT_OFFICE*` settings. The
    result of an editing session, whose address the Document Server gives, is downloaded on `https://<HOSTNAME>/ds`: the
    webmail keeps from it only the path under `cache/files/` and its query. Thus it reaches only that address, whatever
    the Document Server writes. Then `fluid-ng-office-config` replays `fluid-ng-front-config install`: the webmail must
    be installed (code 3 otherwise);
  - a Document Server that is unreachable, or that refuses the secret, does not make it fail: in `remote`, the office
    machine may come later. It returns 0, says so, and `status` carries it;
- `status`: `installe=oui|non`, `mode`, `route=posee|absente`, `front=regle|absent`,
  `sante=joint|injoignable|secret_refuse`, `version` (empty if unknown), in `distant` `adresse_relais` (the address
  of the route), `marqueur=oui|non`. Code 0 if everything is laid and `sante=joint`, 1 otherwise or on an `ALERT` (in
  `distant`: the name no longer leads to the route's address), 3 out of service;
- `remove`: the webmail's settings emptied, the route and the copies of the secrets removed, `installe` at `false`.

**The exit codes**, those of `fluid-ng-eas`: 0 done or healthy, 1 failure or partial, 2 usage or value refused, 3
prerequisite absent or out of service, 4 nginx refuses (the previous configuration put back), 5 the Document Server does not
answer.

### Order in `configure`, on the mail server

Before any change, the agreement, in `remote` the name of `OFFICE_URL` that leads to an address (refused by naming it
otherwise), the JWT secret (in `remote`, copied and conforming), the sealing key if it is there, and
`OFFICE_CA` in PEM. Then Zimbra's settings as without OnlyOffice, the secrets that are missing (the JWT in
`local`, the sealing key), `OFFICE_CA` put back to root at 0600 when it is the default path and it is not
("OnlyOffice: OFFICE_CA (…) put back to root, 0600, … (it was …)"), and the modules: the console, fluid-ng-convert, the webmail, then:
- in `local`, `fluid-ng-office-ds-config install --jwt <office-jwt>`, so that the probe of `fluid-ng-office` already says
  "joint";
- `fluid-ng-office-config install --mode <OFFICE> --jwt <office-jwt> --scellement <office-scellement> --dial
  127.0.0.1:<port> --nom <HOSTNAME>`, with `--url <OFFICE_URL> --ca <OFFICE_CA>` in `remote` (`--ca ''` for
  `OFFICE_CA=`). The port is the server's `zimbraMailSSLProxyPort`, 443 by default; other than on 443, `--nom` carries it
  (`<HOSTNAME>:8443`). With `zimbraIPMode=ipv6`, `--dial [::1]:<port>`.

Then the other modules, in the order of `MODULES`. The webmail goes before fluid-ng-office, which writes its settings,
and after fluid-ng-convert, whose socket it takes at its installation. Each `-config install` runs under umask 022.

### Memory and disk space

Constants of the installer, not keys, like `CONVERT_RAM_MB` for fluid-ng-convert:
- **`OFFICE_RAM_MB=3072`**: the `MemoryMax` of the `fluid-ng-office-ds` service. It is a ceiling, not a reservation.
  Measured: 250 to 280 MB at rest, 680 MB at the peak of three conversions (about 300 MB per conversion, fonts
  included), 976 MB for three co-edited documents. The ceiling sets the number of documents that can be edited at the
  same time. The Document Server admits for editing only (heap − 256 MiB) / 37.5 MiB, rounded down;
  beyond that, they open read-only. That threshold cannot be set. Node takes as heap about half the
  ceiling, hence, measured:

  | `MemoryMax` | distinct documents in editing |
  |---|---|
  | 1 GiB | 7 |
  | 2 GiB | 21 |
  | 3 GiB | 35 |
  | 4 GiB | 48 |

  The co-editors of a same document do not count. For more, the administrator raises the ceiling:
  `systemctl edit fluid-ng-office-ds`, `MemoryMax=…`. When memory runs out, the kernel kills the conversion in progress
  (x2t), not the service: only that conversion fails;
- **`OFFICE_MIN_RAM_MB=4096`**: that ceiling, plus 1 GiB for the system and the relay.
  - with `ROLE=office`, `check` refuses below it, as it refuses below `MIN_RAM_MB` for Zimbra;
  - in `local`, `check` alerts below `MIN_RAM_MB` + `CONVERT_RAM_MB` + `OFFICE_RAM_MB`, without refusing: the system's margin
    is already in `MIN_RAM_MB`;
- **`OFFICE_MIN_DISK_MB=5120`**: the free space where the Document Server goes. The tree is 1.7 GiB; to it are added
  the fonts generated at installation, the session cache, and the package (about 720 MB) in apt's cache.
  `check` refuses below it, with `ROLE=office` as in `local`. Space is not a soft ceiling like
  memory: dpkg does not verify it before unpacking the tree, an upgrade asks for 4.7 GiB at its peak, and a
  full disk in the middle of unpacking leaves the package half-configured, next to Zimbra. It is counted on `/usr`,
  and on `/var/cache/apt` if it is on another file system.

### check, status, upgrade, on the mail server

- **`check`**:
  - with `OFFICE`: `CONVERT=yes`, and `MODULES` in agreement (above);
  - in `local`: memory (an alert) and space (a refusal), above;
  - in `remote`: `OFFICE_URL` in https and its name resolved (a refusal otherwise, which `configure` repeats), `OFFICE_CA`
    readable and in PEM (or empty), the JWT secret file conforming. `OFFICE_CA` at the default path, but not at root
    0600, is said, without refusal: `configure` will put it back there; a link at that path to a file that is not at root
    0600 is an alert. Then `<OFFICE_URL>healthcheck`, with `OFFICE_CA`: that probe is only an alert, the
    office machine may come later;
  - the JWT secret and the sealing key, if they are there, conforming.
- **`status`**, and the state file:
  - `fluid-ng-office-config status`: the route, the webmail set, the probe (`sante`) and the version. The version comes
    from `CommandService`, signed with the JWT secret: the same call proves that both sides have the same secret. The probe
    goes through `https://<HOSTNAME>/ds/`. In `local`, if the Document Server answers directly but not by that name, an
    ALERT says so: it would not reach the webmail;
  - in `local`, `fluid-ng-office-ds-config status` in addition.
  The installer repeats its `mode`, `route`, `front`, `sante`, `version` and `adresse_relais` lines, the
  `ALERT` and `erreur` lines, and the pinned certificate's fingerprint. In `local`, a defect makes `status` fail, as
  for any module of this server. In `remote`, it is an ALERT: the mail does not depend on it. It says "in
  default" when the office machine is not reached, "in alert" when it is but `fluid-ng-office` has an
  `ALERT` of its own.
  Of the two modules, one whose `/usr/sbin/<module>-config` is missing is not run:
  - on the zcsplus route, `upgrade` lays it after `install.sh`, and the line says so as for the other modules
    ("module <module>: package missing; zcsplus route…"), without fault;
  - elsewhere, in `local`, "module <module>: faulty (/usr/sbin/<module>-config is missing)" makes `status` fail;
  - in `remote`, it is the ALERT "OnlyOffice: fluid-ng-office absent (/usr/sbin/fluid-ng-office-config is missing): no editing".
- **Upgrade of the mail server**: `fluid-ng-office-ds` (in `local`) and `fluid-ng-office` are ours, in the
  repository. The upgrade takes them, and `configure` replays their installation. The office machine is upgraded by its
  own `upgrade`, in its own window, before or after: the webmail supports an absent Document Server
  (the editor says so, nothing is lost).
- The Document Server's version itself follows the package's rule: the official archive, its pinned SHA-256, and
  the 8-day rule.

### What the console reads

The console probes only the loopback. The modules write their state, and it reads it. In `remote`,
it is the mail server's probe that reaches the office machine, never the console.

- **One file per module**: `/var/lib/<module>/etat.json`, for `fluid-ng-office` and `fluid-ng-convert`. It belongs to
  the fluid-ng-admin group, at 0640, and to root or the module's user. It is written by renaming, so as never to
  be read half-written.
- **The directory is the package's marker**: the package creates `/var/lib/<module>/`, at root and the fluid-ng-admin group,
  at 0750 (or 2750, so that the file inherits the group), and its removal erases it. The console does not run dpkg: it looks at the directory. The
  fluid-ng-admin group comes from the console's package. If that one arrives after the module, `<module>-config install`, which
  `configure` replays after the console, gives the group back to the directory.
- **The cadence**: a timer of the module, every 60 s, and each `<module>-config status`. The console shows the
  age (`verifie_a`) and holds a state of more than three minutes to be stale. `sante_depuis` is the time of the last
  change of state: it carries over from one write to the next.
- **The common fields**: `format` (1), `module`, `verifie_a`, `installe`. Every time is in UTC, ISO 8601, to the
  second, with `Z`: `2026-11-09T21:04:05Z`. That holds for `verifie_a`, `sante_depuis` and `derniere_erreur.a`.
  `installe` says whether the module is in service: `true` after `<module>-config install`. `<module>-config remove`
  writes a last file, `installe` at `false`, then stops the timer.
- **For `fluid-ng-office`**, OnlyOffice's only file: `fluid-ng-office-ds` keeps none. Its probe runs as
  root on the mail server, because it signs with the JWT secret:
  - `mode`: `local` or `distant`;
  - `adresse`: `OFFICE_URL`, or `http://127.0.0.1:8000/` in `local`. Never a secret;
  - `adresse_publique`: the browser's, `https://<server>/ds/`;
  - `route`: `posee` or `absente`; `front`: `regle` or `absent`, like the lines of its `status`;
  - `version`: the string that the Document Server's `version` command returns, as it is (`10.0.0.169`), or empty
    if unknown;
  - `sante`: `joint`, `injoignable` or `secret_refuse`, with `sante_depuis`. The probe does `healthcheck`, then the signed
    `version` command: `secret_refuse` when the Document Server answers but refuses the token, `injoignable`
    in all other cases, a TLS refusal included, with the reason in `erreur`;
  - `empreinte`: in `distant`, the SHA-256 of the certificate pinned in `OFFICE_CA`, 64 lower-case hexadecimal
    characters, without colons. The administrator compares it with the one `status` gives on the office machine. Empty
    in `local`, or without `OFFICE_CA`;
  - `jwt_present`, `scellement_present`: true if the copy that the webmail reads (0640 root:fluid-ng-front) exists, is
    readable and has 32 characters or more. Never the value, nor a fingerprint. A sealing key equal to the JWT secret goes
    in `erreur`;
  - `erreur`: a short text, or empty.
  No field for the package's marker: it is the directory.
- **For `fluid-ng-convert`**, which the module sets: `en_marche`, `file_attente`, and `derniere_erreur` (`texte`, `a`) or
  `null`.
- **What the console says of it**:
  - no directory: "not installed";
  - the directory without a file: "never checked". The package is there, but the module has never been put into
    service, or not yet probed;
  - `installe` at `false`: "installed, out of service";
  - `installe` at `true`: the full state. It is "stale" beyond three minutes.

### Tests of the office path

`installeur/essais/office.sh <travail>`, on 2026-11-11, in a jammy container: 114 checks, all passing. On
2026-11-12, with the Document Server's outbound limits: 156 checks, all passing; the same test against the earlier
installer fails on the 24 new checks, and on them alone.
- On the workstation: the key that the installer embeds is `outils/depot/zcs-ng-apt.asc` as it is.
- `ROLE=office`, against dummy packages that dpkg installs for real from a file repository, and the real
  nftables:
  - the reading refusals: a Zimbra key or `OFFICE`, an unknown `ROLE`, `FIREWALL` absent (the three values
    said in the office machine's words), `OFFICE_CLIENTS` absent or wrong (a wrong IPv4
    address, an IPv6 range in /129), `OFFICE_URL` with a port, Zimbra's mirror, an IPv4 or
    IPv6 range or a wrong address in `OFFICE_DS_ALLOW`;
  - the `check` refusals: no source that carries the Document Server, 443 taken (accepted when it is the relay),
    `nginx.service` running, Zimbra present, a JWT secret readable by all or too short, `OFFICE_CA_COURRIER`
    absent;
  - `install` with `APT_REPOSITORY=no`: `nginx.service` masked before nginx's `postinst`, the secret drawn (64
    hexadecimal characters, 0600), the clients list, the arguments of `fluid-ng-office-ds-config`, the firewall in
    place before it and its rules; the Document Server's outbound-limits drop-in, word for word, `daemon-reload` before
    `fluid-ng-office-ds-config install`, without restarting the service that was not running, the name servers outside the
    loopback and without zone, once each. Replayed, nothing changes, the drop-in included;
  - `configure` with one more mail server: the drop-in rewritten, the running Document Server restarted before
    `fluid-ng-office-ds-config install`; `status` running, then its defects (the Document Server, the `local` mode, the
    firewall absent; the drop-in touched up, not read by systemd, newer than the service's start, absent),
    each put right by `configure` or a restart; `OFFICE_DS_ALLOW` added to the drop-in alone, then removed;
    `FIREWALL=no`, the drop-in kept; `FIREWALL=external`, the table removed on its own line, the declared line
    said by `configure` and by `status`, without fault, the drop-in kept; then `yes` again;
  - `upgrade`: `fluid-ng-office-ds` upgraded by `repo_up`, its `postinst` run as an upgrade; replayed, nothing more behind.
    `prepare-upgrade` and `reopen` refused;
  - `APT_REPOSITORY=fluid-ng`, against an unsigned index served over http: `check` reaches it, `install` writes the key, the
    source and the pin, then stops on apt's refusal.
- The mail server, on a fake Zimbra:
  - the reading and agreement refusals, `configure` included, which refuses before any change, including an
    `OFFICE_URL` port at 0, at 65536 or empty, and `OFFICE_DS_ALLOW`, a key of the office machine;
  - `local`: the memory alert; the two secrets drawn and different; the order of the modules and their arguments; the
    replay, which keeps the secrets; `status`, which fails on a defect of either module and repeats their
    `ALERT` and `erreur` lines; the proxy on 8443 in IPv6 (`--dial [::1]:8443`); a sealing key equal to the JWT
    secret, a secret readable by all, a two-line key, refused;
  - `distant`: the JWT secret or the relay's certificate missing, then an `OFFICE_URL` name without an address (named),
    refused before any change; the
    `healthcheck` probe of a fake relay, with `OFFICE_CA`, then with `:09443`, rewritten `:9443`, and `:65535`, admitted;
    `--url` normalised, and no call of the Document Server; a defect of `fluid-ng-office` that is only an alert;
    `OFFICE_CA=`, which gives `--ca ''`, and a probe without the authority, which is only an alert.
- No secret in the installer's log, in what it said, nor in the calls of the fakes.

The test found a defect, fixed: the firewall wrote into `/etc/fluid-ng` without creating it. On a mail
server, `zimbra-proxy` delivers it; the office machine has none. What remains is the test machine: the real packages, the relay reached
from the mail server, editing through `/ds/`, and `apt-get -s install fluid-ng-office-ds` on each series.

### Open questions

- **The packages**:
  - the test of the `/ds/` path through Zimbra's proxy: virtual path, WebSocket;
  - space, measured on a test machine (5,120 MB kept until then);
  - a relay certificate supplied by the administrator.
- **The installer**: the apt source and the pin of the office machine are settled ("The office machine's apt
  source"); their successful path, against our signed repository, remains to be seen on a test machine: the container test does not have the private
  key, and sees there only the refusal of an unsigned index.
- **The Ansible role**: `fluid_ng_role: office`, which will call the installer with `ROLE=office`, remains to be written.
- **The webmail**: the webmail's OnlyOffice settings file (the `FRONT_OFFICE*` lines that `fluid-ng-office-config`
  writes): the address `https://<HOSTNAME>/ds`, `FRONT_OFFICE_DIAL`, the webmail's address as seen from the Document Server,
  the paths of the two secrets.
- **To be decided**: opening 7084, only if the path through 443 fails.

## What is not there yet

- signature of the archive, in addition to the fingerprint;
- installation on several servers;
- OnlyOffice: coded and tried in a container ("Design: fluid-ng-convert and OnlyOffice"), not yet on a test machine; the
  Ansible role of the office machine remains to be written;
- the certificate: the installer keeps the one that Zimbra signs itself at installation. A recognised certificate is laid
  by `zmcertmgr`, then `configure` for HSTS;
- migration from zcsplus: the route is written ("zcsplus to Fluid-NG"), not yet tried.
