# Fluid-NG release log

What changes in each built version of Fluid-NG (formerly zcs-ng), our distribution of Zimbra 10.1.21 FOSS
rebuilt entirely in-house, from newest to oldest. Each version has a number `10.1.21_GA_<n>`, called
"GA <n>" here; it is shown in "About" in the console and in `/opt/zimbra/.fluidng-version`. We note what you
can see in use: features, fixes, versions of the third-party components (MariaDB, OpenLDAP, nginx…) and of
the modules, and where the version runs.

Some fixes take over **upstream security fixes**; their details will be published later. Nothing here
describes a flaw.

## GA 159 — 2027-01-01

- **ActiveSync: an appointment changed from a phone keeps its attached file.** (`fluid-ng-eas` 0.2.6)
- **ActiveSync: the time or the repetition of a series that has a changed date is not changed from a phone**, so that the changed dates and their files stay: the phone takes back the server's version. Change it in the webmail or on a computer. Nor does a series with a removed date move to another day from a phone: the date would come back.
- **Console: a domain's page says whether its mail is well received, and creates the DKIM key.** It checks the DKIM signature, SPF, DMARC and the reverse name of the server's address, each with the thing to do and the record to publish. A domain without a DKIM key can get one there; the button also asks for the right to change the domain.
- **Console: the certificate agent's log has one row per operation** (time, action, result, who asked, one sentence when something failed), its steps unfolding in the row.
- **Webmail: a `tel:` link written by the sender can be called**, in a strict form (digits, a leading `+`, `- . ( )`); a link that shows one number and dials another is flagged. Other call links stay text.
- **Webmail: a draft closed after an automatic save keeps its attachments**, and leaving the page asks first while a file is not yet saved.
- **Webmail: during an outage of the mail server** a page says to try again in a moment (503 with `Retry-After`), a draft that could not be written is retried by itself, and a suspended address reads the time to wait.
- **Webmail: a cancelled meeting shows as such in the calendar** and no longer takes an answer; it offers to be removed.
- **Webmail: a sorting rule action reaches the rule the page showed**, also when two rules share a name.
- **Webmail: accessibility and small screens**: a « skip to content » link, stronger field borders and contrasts, targets of 24 pixels, the list's chips and the phone tab bar on narrow screens.
- **German, Spanish and Italian** now have every text French has (webmail, console, gateway, commands). They stay hidden: first drafts that nobody who speaks them has reviewed.
- **MCP gateway: a certificate installed later is followed** (a public one, or Zimbra's own again), without running `configure` again.
- **Known limit, iPhone with ActiveSync**: the profile also switches Contacts and Reminders on, and our ActiveSync module does not synchronise them yet. In the iPhone's Exchange account, switch Contacts and Reminders off: a contact or a reminder put in that account does not reach the server.
- **Installer**
  - Port 25 offers the key exchange groups of OpenSSL (X25519, prime256v1): the installer writes `main.cf` under the lock that Zimbra takes for it, `configure` writes back one of the two
    lines (`tls_eecdh_auto_curves`, `tls_ffdhe_auto_groups`) when it is missing, on a server already installed too, and `configure` and `status` try both groups on port 25 and say a refusal as an alert.
    Without `tls_ffdhe_auto_groups`, port 25 offers only the FFDHE groups, in TLS 1.3: a sender that has no FFDHE group, or speaks TLS 1.2 only, cannot start TLS, and then sends in clear or waits,
    by its own setting. To check a server installed before GA 159: `grep -cE '^tls_(eecdh_auto_curves|ffdhe_auto_groups) *=' /opt/zimbra/common/conf/main.cf`
    prints 2; when it prints less, run `configure` of GA 159, which writes the line back.
  - `configure` waits for the mail filter's restart (three minutes at most) before it reads the state; `status` alone waits thirty seconds for apt, then says « not checked ».
  - A stopped upgrade can take a corrected archive of the same or a later Zimbra GA, for the same system; a resumption refuses another Zimbra version.
  - `prepare-release-upgrade` is run from the new version's folder and refuses, before anything is held, an archive that does not carry the next series with a higher Zimbra number.
  - A line of the hosts file that cloud-init would undo at the next start is said before it happens.

## GA 158 — 2026-12-29

- **The third-party components that read incoming mail are brought up to their security releases.**
  - ClamAV 1.4.7: CVE-2026-76411, CVE-2026-76414 to CVE-2026-76417, CVE-2026-76421, CVE-2026-76422, CVE-2026-76430, CVE-2026-76515 and CVE-2026-76516, all reachable through a scanned message.
  - SpamAssassin 4.0.3 and its rules, with the security fixes of 4.0.2 and 4.0.3; the plugin new in 4.0.3 (ARC) stays off.
  - MIME-tools 5.524 (denial of service in MIME parameter parsing), Archive-Zip 1.70 (a crafted archive could write outside the extraction folder), Net::DNS 1.58 (CVE-2026-101340).
  - OpenSSL 3.5.10 (upstream rates the most severe of its fixes Low), and XML-Parser 2.61.
- **Changes to distribution lists by anyone but a global administrator are checked against their rights**, and an attribute name that Zimbra does not know is refused (`PERM_DENIED`). Fix in `zm-mailbox` (source series, patches 0086 and 0087); nothing to change.
- **The installer makes the spam and ham training accounts and the antivirus quarantine in the mail domain.** It names them in the mail domain in the answers it gives to Zimbra's setup, and `configure` makes the ones a server lacks (a setting that is empty, or names an account that does not exist, gets a new one, and mailboxd's cache is flushed), leaving those that exist.
- **The installer starts the new screens program when the folder has one that can be trusted** (`fluid-ng-installer-screens`, listed in `MANIFEST.sha256`, its `--selftest` returning 0), and the whiptail screens otherwise.
- **A name that leads to an address the machine does not hold, or nowhere, no longer stops a first installation.** Behind a NAT, or without a DNS, a machine with a single IPv4 address takes it for the hosts file and says so in the check and the summary; the DNS is also read past systemd-resolved's stub, which answered from the hosts file (a cloud image with `127.0.1.1` for its name was refused although the DNS was right).
- **`init` asks two questions.** It no longer asks about the firewall and the networks of the consoles (`FIREWALL=yes` is written; the networks stay a line of the answers file).
- **The installer tells a program what it does.** With `FLUIDNG_INSTALLER_EVENTS=<file>`, each command appends JSON Lines events (steps, failure with a stable reason code, end with the addresses); `plan`, `hosts-plan` and `apt-modules` give the plan, the hosts-file change and the apt step to a front end. Without the variable nothing changes.
- **A first installation on a bare Ubuntu image no longer stops in `install.sh` on the hosts file.** `install.sh` reads the hosts file itself and wants a line
  « address name » for the server's name; a new image has `127.0.0.1 localhost` only, or the line `127.0.1.1 <name>`, and the check passed (the name is right in the DNS).
  Now, on a machine without Zimbra, the installation writes that line itself, takes the name off a `127.x` line (the other names of the line stay), keeps a dated copy of
  the file, and says so: the check says it, and the summary of the screens shows it before « Install ». When the name leads to no address the machine holds, or the
  `127.0.0.1` line begins with another name than `localhost`, it refuses before any action, with the line to write. cloud-init, which rewrites the file at every start
  when it manages it (from its template, whatever cloud.cfg.d says when the user data say true), has its template corrected too, with a dated copy. The check also sees, before the install, the other refusals of `install.sh` on a machine without Zimbra (`perl`, `rsyslog`,
  symbolic links, space, the user `zimbra`).
- **The screens wrap their texts to the terminal's width.** The progress screen cut its two lines (the step and the note « Do not close this window… »); it now shows the
  step in plain words and the note, wrapped, with the height computed, and nothing of the log. The failure screen, the check and the summary are wrapped the same way, and the
  failure screen shows the end of `install.sh`'s output even when it stopped by itself, with no failure line of zmsetup.
- **The administrators' second factor is optional, as decided.** `configure` required it of every administrator, and the installer's screens put the
  two-factor module forward and advised to enrol it at once, against the decision "setting, not required by default". Now the screens, the summary and the
  closing text do not speak of it; `fluid-ng-2fa` goes in with the other modules and stays off (offered to no account, required of none), and Zimbra behaves as
  without it. `configure` sets nothing on the accounts, but it takes off the administrators the wrong-password threshold of 0 that it had set with the
  requirement, which left the password without a brake, and it turns on Zimbra's account lockout on each administrator (ten wrong passwords lock the account
  for an hour; the command that unlocks it and the one that changes the threshold are in the installer reference, "Account lockout of the administrators").
  A requirement set by an earlier `configure` stays: `status` says so, with the command that lifts it.
  **For the operator who wants it required**: `ADMIN_SECOND_FACTOR=yes` in the answers file (`fluid-ng.conf.example`, the Ansible variable
  `fluid_ng_admin_second_factor`). **To turn it on later**: in the console, on an account or a class of service; the user then enrols in the webmail.
- **The `X-Mailer` header of the messages Zimbra sends is "Fluid-NG", nothing else.** Zimbra wrote "X-Mailer: Zimbra <exact version> (<client>)": the exact
  version of the server and the name of the client went to every recipient. The header is now exactly `X-Mailer: Fluid-NG`, with no version and no client name,
  whatever the client (the front webmail, the classic client, SOAP); a message submitted over SMTP keeps the header its client wrote. The setting
  `zimbraSmtpSendAddMailer` keeps its meaning: `FALSE` writes no header. Fix in `zm-mailbox` (source series, patch 0089); no setting to change.
- **The address of the user no longer goes to the recipients.** Zimbra wrote "X-Originating-IP: [<address of the connection>]" into every message sent.
  At the update (or the first installation), the installer sets the global setting `zimbraSmtpSendAddOriginatingIP` to `FALSE`, **once**: it does so only
  if the value is still Zimbra's (`TRUE`), lays a mark, and does not look at it again. The address stays in the server logs. This setting is global only (no
  choice per domain). **For the administrator who wants the former behaviour**: the check box of the global settings of the administration console
  that adds the originating IP address to the messages, or `zmprov mcf zimbraSmtpSendAddOriginatingIP TRUE`; that choice is kept at the following updates.
- **Settings of the mail filter configuration are checked when written.** `zimbraMtaMyNetworks` (IPv4 or IPv6 networks with their prefix, separated by
  blanks) and `zimbraSpamSubjectTag` (a plain text) are checked when the administrator writes them: a value that does not have the expected form is refused at
  the write. A value already set is not read again; a setting can still be cleared.
- **An external virtual account sends only from its own mailbox**; a request to send from another mailbox is refused (`PERM_DENIED`), nothing is sent or
  saved. Ordinary sending is not touched.
- **The classic client isolates the invisible frame it uses to read the HTML of a message** (opening, reply, quote, forward): that frame runs no script and no
  plug-in; the message is read as before.
- **The four watches of `zmauditswatch` report through their alert mail and their thresholds**, without a command.
- **A package update by hand leaves the configuration of the server alone.** The package `zimbra-common-mbox-conf` delivers Zimbra's 69-byte
  skeleton as `localconfig.xml.production`, not as `localconfig.xml`: an `apt-get install ./x.deb` or a `dpkg -i` of the package over a running server
  keeps the real configuration. Its `preinst` sets the machine's file aside and its
  `postinst` puts it back (owner, mode and link kept), or creates it from the skeleton on a first installation. An existing file is never replaced. The
  route of the GA (`fluid-ng-installer full-upgrade`) stays the only supported way to update. Fix in `zm-mailbox` (source series, patch 0092).
- **The library that cleans the HTML of the messages moves from Zimbra's 20190610.7z build to the upstream release 20261110.1** (Maven Central). The package
  `zimbra-mbox-store-libs` installs it under its version name and declares `Breaks: zimbra-common-core-jar` older than the one of the same delivery, so that
  apt cannot install the library and keep an older `zimbrastore.jar`, which could not display HTML messages with it. Fix in `zm-mailbox` (source series,
  patches 0093 to 0095), in a new source series `zm-zcs-lib` (0001, 0002) and in `zm-pkg-tool` (0003, a package can declare `Breaks`).
- **Local configuration setting `zimbra_strict_unclosed_comment_tag` set to `false`**: the plain text of a tag that cannot be written safely is left out for
  every tag, and the rest of the message is kept; the list `zimbra_skip_tags_with_unclosed_cdata` is no longer read. The default (`true`) is unchanged.
- **Sending limits: the module `fluid-ng-limites`** (Zimbra's cbpolicyd, quotas per account and per domain) is switched on or off with one command
  (`fluid-ng-limites-config`). A fresh installation switches it on at the first `configure`; an update never switches it on. Behind it: a sending-limit refusal has
  its own error code and message in the clients (`zm-mailbox` 0096, `zm-ajax` 0003), the recipient list no longer calls the policy service (`zm-mta` 0001),
  a silent service defers only the authenticated sessions (`zm-mta` 0002, `zm-ldap-utilities` 0012), cbpolicyd listens on 127.0.0.1 only (`zm-mta` 0003),
  `zmpostconf` accepts the classes of the policy service (`zm-core-utils` 0039), and `zmconfigd` forgets a service taken out of LDAP (`zm-jython` 0001).
  The cbpolicyd package no longer ships its PHP web interface, and its Perl components are brought up to date (Net::Server 2.014, Cache::FastMmap 1.67,
  TimeDate 2.36, Mail::SPF 3.20261105).
- **Before an update, the installer reads `smtpd_restriction_classes`.** When cbpolicyd is on and the setting holds classes of the administrator, the installer
  refuses an archive whose `zmconfigd.cf` rewrites the whole setting (those classes would be lost), and signals the other archives with an ALERT. The
  generation of `configure` moves (generation 6). From GA 153, the update takes the full route (the archive changes), whose own `configure` records generation 6: nothing to run first. A later services-only GA would ask for `configure` first only on a server that has not run this one.
- **The version of the web client package ends with the number of the archive** (`zm-web-client` 0027), so that a rebuilt archive never gives the same name and version with other bytes.
- **fluid-ng-front 0.12.0 (webmail)**: Thunderbird's autoconfiguration can be served (`autoconfig.<domain>`); a contact card can be dropped onto an address book and the buttons of the card forms stay on the screen; the webmail reads the hook points of the core's plugins; the rendering of the reading is moved into a package of its own.
- **fluid-ng-admin 0.16.0 (console)**: the Let's Encrypt certificate can carry `autoconfig.<domain>`; an account outside the rights of a delegated administrator answers as an absent account.
- **fluid-ng-gateway 0.6.1**: the rendering of the reading is moved into a package of its own (no visible change).
- **The setting that keeps the address of the user out of the messages now takes effect at once.** The installer set `zimbraSmtpSendAddOriginatingIP` to `FALSE` in the directory, but the mail service kept the value it had read and went on writing `X-Originating-IP` until its cache of the configuration was flushed (seen on a server updated by GA 153: the directory said `FALSE`, the service `TRUE`, 53 minutes later). The installer now flushes that cache after the setting (`zmprov fc config`) and reads the value as the mail service reads it; it lays its mark only when that value is `FALSE`, and says the way out otherwise. **A server already updated by GA 153 and staying on it**: run `zmprov fc config` as `zimbra` once (the update to GA 154 restarts the mail service, which then reads the directory).
- **The test key `APT_KEY` can be used with the archive as a folder** (no `ARCHIVE` in the answers), which is how the kit is laid. The installer refused it, because `MANIFEST.sha256` checks the key file of the folder; it now leaves the folder as it is, checked whole, and runs `install.sh` from a copy of the tree made of links, in which the key files are the test key's. Tests only; the line « test key APT_KEY=… » is still said.
- **The Let's Encrypt agent and the webmail's health socket have English names** (`fluid-ng-admin` 0.17.0, `fluid-ng-front` 0.13.0, `fluid-ng-migrer` 0.1.4).
  The units and sockets `fluid-ng-admin-acme-defi.socket`, `-gestes` and `-relance` (and the two templates) become `-challenge`, `-actions` and `-renewal`, the
  socket of the HTTP-01 challenge `challenge.sock`, and `fluid-ng-front-sante.socket` becomes `fluid-ng-front-health.socket`. At the update, the migrator
  carries over what the administrator had: units that ran keep running under their new name (the new socket listens, the proxy route is rewritten and the
  proxy reloaded, and only then the old socket stops), the enabled units stay enabled, the administrator's drop-ins follow the new names. The store of the
  agent's operations keeps its directory. A server that skips the GA before this one is carried the same way. Nothing to do, except that a script or a probe
  that names the old units must move to the new names.
  When the update cannot finish the move (the configuration install fails, or the old units are not stopped), the message of the package says so and gives the commands to run
  afterwards, in this order: `fluid-ng-admin-config install` (or `fluid-ng-front-config install`) if it failed, then `/usr/lib/fluid-ng/fluid-ng-migrer interne-fin <package> /usr/lib/fluid-ng/noms-internes.tsv`, with the whole path (`fluid-ng-admin` 0.17.2, `fluid-ng-front` 0.13.2).
  **Going back to the previous GA** (not a supported route, said here for the administrator who needs it): the agent of the previous GA refuses the state file of this one
  (`unknown field "window"`, an error 500 on its page) as soon as this GA's agent has written its state: its first write after the update (an issuance, a change of
  mode, a withdrawal, or its own check, about every twelve hours). Put `etat.json.v2`, the copy kept beside the state file, back in the place of `etat.json`;
  what the agent wrote after the update is lost in that return. If the update fails and the installer goes back by itself to a GA from before the renaming (a package from before still carries the old unit names; from a GA that already has the new names, nothing is undone), it first undoes the renaming (the migrator of this GA
  is still there: the new units are stopped, the old links and the administrator's systemd drop-ins (`.d` directories) go back under the old names), then puts the packages back and closes the old
  socket units before the replay. If that first step fails, the installer says so (`ALERT S4`) and goes on: the drop-ins then stay under the new names, and the units of the previous GA no longer apply them.
  The migrator's memory, `/var/lib/fluid-ng/migrer/fluid-ng-admin.interne` and `/var/lib/fluid-ng/migrer/fluid-ng-front.interne`, keeps each move it made, a line
  `d OLD NEW`. For each such line, run `mv -T NEW OLD`, then `systemctl daemon-reload` and restart the units that `.d` directory is on; a file with no `d` line
  needs nothing.
- **Two corrections of the webmail and of the Let's Encrypt agent** (`fluid-ng-front` 0.13.2, `fluid-ng-admin` 0.17.2). The title of every error page of the webmail
  was broken (`{… %!s(bool=false)} — Fluid-NG`): it is the refusal again. And the agent reloads the mail server (postfix) through `zmpostfix`, the only way
  the sudo rule of the `zimbra` account has allowed since the GA 150: it called `postfix` directly, which the rule refuses. The previous reload is kept when `zmpostfix` is not there. Nothing to do if postfix has restarted since the agent's last issuance; if the
  agent has issued a certificate since the GA 150, run `postfix reload` once as `zimbra` (it goes through `zmpostfix` itself), or read the certificate served on port 25.
- **`fluid-ng-gateway` 0.7.0 and `fluid-ng-spell` 0.3.0** are rebuilt from the code of `fluid-ng/modules` of this GA. They share the text catalogue of the
  webmail: spell changes by its texts only; the gateway also takes the webmail's list of trusted senders (compared by domain, in A-labels), the accounts of an iCalendar import and
  interfaces for the sources of the core, and a small change of its Zimbra client: no visible change for the gateway's users. `fluid-ng-eas` stays at **0.2.5** (identical binary). `fluid-ng-convert` stays at **0.3.1**: its new build would change texts only, and
  it is not carried by the services route (it needs the full route); it comes with the next GA of the full route.
- **Third-party components, in line with the Zimbra packages of 17 December**: `zimbra-core-components` **10.1.8 → 10.1.10** (it asks for OpenJDK 17.0.21.1 or later
  and `zimbra-openjdk-cacerts` 1.0.14 or later), `zimbra-ldap-components` **10.1.5 → 10.1.7**, `zimbra-openjdk-cacerts` **1.0.13 → 1.0.14**,
  `zimbra-proxy-components` **1.0.17 → 1.0.18** (nginx stays at 1.30.9) and `zimbra-spell-components` **2.0.24 → 2.0.25**. Source series `packages` (patches 0134 to 0138).
  A third-party package that changes makes a new archive: this GA is updated by the full route.
- **The webmail takes a list of addresses pasted at once, and the administration reaches Zimbra under a certificate of several names** (`fluid-ng-front` **0.13.3**, `fluid-ng-admin` **0.17.3**, `fluid-ng-gateway` 0.7.1, `fluid-ng-spell` 0.3.1). Pasting two or more addresses into To, Cc or Bcc gives one recipient each (the field splits on the comma, the semicolon and the line break, outside quotes and angle brackets, and reads `Name <address>` with its name); a list copied from Outlook (`Dupont, Jean <j@example.com>; Martin, Paul <p@example.com>`) splits on the semicolon only, the commas being those of the names; what is not an address stays in the field and is said when other addresses came out of it. With a certificate of several names (or a wildcard), the console, the gateway and the certificate agent now send the server's name in the `Host` header of their requests to Zimbra, with the port, as the name sent in the TLS handshake: Zimbra's web server refuses a `Host` that is the address when the two differ, and those clients could no longer reach it. The console says in plain words that it refuses an administrator account whose attribute `zimbraIsSystemAccount` it cannot read, and the right to ask for, where the refusal wrongly spoke of a required second factor. Nothing to do.
- **The console and the MCP gateway talk by signed orders** (`fluid-ng-admin` **0.18.0**, `fluid-ng-gateway` **0.8.0**, rebuilt `fluid-ng-front` 0.13.4 and `fluid-ng-spell` 0.3.2). The console signs each order it sends to the gateway (opening and closing the MCP access of an account, a domain closed, an account moved to another domain) with a key pair it makes at each start, and writes its public key in `/run/fluid-ng-admin-keys` (a directory of its own, made by its unit); the gateway's administration socket accepts nothing but that signed order, and the console sends nothing else: no more shared token. The audit logs of both sides carry the same order identifier. `fluid-ng-gateway-config install` writes `order_keys` and `order_keys_owner` in the gateway's configuration, also at an update from a configuration of before (a gateway with no key answers `503 no_key` until the console has started). The two packages go up together: the new console *Breaks* the old gateway, so that apt refuses to update the console without the gateway (with `--no-remove`, which the installer always passes, or when the gateway is held), and goes up with it from the repository. Installing the `.deb` of the console alone with `-y` removes the gateway: go through the repository. The gateway does not break the console: a new gateway beside an old console starts, and refuses the orders of the old console until the console is updated. Closing a domain is no longer refused, and the console says so. Nothing to do.

## GA 152 — build `18a5341`, 2026-12-21

A GA on a **new Zimbra archive: 2445** (the GA 149, 150 and 151 were on 2444). Zimbra stays at 10.1.21.

- **Archive 2445.** `/opt/zimbra/.fluidng-version` is read first (`.zcsng-version`, the same line, stays beside it), and "About" shows
  `10.1.21_GA_2445`; the build names say `fluid-ng` (build host `build.fluid-ng.invalid`, images `fluid-ng-build-<series>`); the installer writes
  `sources.list.d/fluid-ng.sources`, `preferences.d/fluid-ng` and `keyrings/fluid-ng-apt.asc` and removes the `zcs-ng` ones; the archive carries the key
  under both names (`util/fluid-ng-apt.asc`, `util/zcs-ng-apt.asc`). The 24 packages of the archive carry the revision **`+zcsng2`**: eleven of them
  (`zimbra-common-core-libs`, the three `zimbra-common-mbox-conf-*` (`-attrs`, `-msgs`, `-rights`), `-mbox-docs`, `-mbox-native-lib`, `zimbra-mbox-admin-console-war`, `zimbra-mbox-conf`,
  `-mbox-store-libs`, `zimbra-mbox-webclient-war` and `zimbra-timezone-data`) changed their content (ten by their build marks only, the webmail client by its
  text) under an unchanged upstream version, and the revision of a build goes up in that case: the full route of the installer puts the 24 back in place.
  The third-party packages that are not rebuilt keep their `+zcsng1`: same version, same bytes (the assembler lets a package keep its old revision only if
  the very same bytes are already published).
- **Services.** `fluid-ng-front` **0.10.1 → 0.11.0** (webmail), `fluid-ng-admin` **0.14.1 → 0.15.0** (console), `fluid-ng-gateway` **0.5.2 → 0.6.0**
  (gateway), revision `fluidng1`, Go 1.27.5, built from the code of `fluid-ng/modules`; `fluid-ng-eas` stays at **0.2.5** (its binary is the same);
  each keeps its empty transition package `zcs-ng-<module>` at the new version. `fluid-ng-spell` **0.2.4 → 0.2.5** joins the services route of `full-upgrade`.
- **Modules.** `fluid-ng-convert` **0.3.0 → 0.3.1** (the extension's class is `com.fluid_ng.convert`; the former class stays and extends it, and the LDAP value
  `zimbraMimeHandlerClass` does not change: the switch comes two GAs later), `fluid-ng-2fa` **0.9.5.5 → 0.9.5.6**, `fluid-ng-migrer` **0.1.1 → 0.1.2**,
  `fluid-ng-office` **0.2.0 → 0.2.1**, `fluid-ng-office-ds` **10.0.0.169.1 → 10.0.0.169.2**, `zimbra-onlyoffice` in revision `zcsng6`, and the keyring
  `fluid-ng-archive-keyring` (the new name of the repository's key package; it is published in the repository for the sources that name it with `Signed-By`, and the
  installer does not install it: an installation or an upgrade keeps the key at `/etc/apt/keyrings/fluid-ng-apt.asc`, taken from the archive).
- **Installer.** Run without an argument in a terminal, `fluid-ng-installer` asks its questions on screens (whiptail): the answers file, the check of the
  machine, the name of the server and the mail domain, the modules, the firewall, a summary, then the installation with its progress; every screen ends in
  the answers file and every command stays available. Without a terminal it prints its usage, as before.
- **Webmail 0.11.0 and console 0.15.0.** A 401 carries its challenge (`WWW-Authenticate`); a read refused for its size or type no longer speaks of a content it
  does not have; an HTML part without a charset is read as UTF-8 when its bytes are; links with a space keep their address; "Send again" replaces "Edit as new";
  files can be renamed and duplicated; one-key shortcuts can be turned off (Settings › General); a delegated domain administrator opens, tunes and closes the MCP
  door of the domains the server lets them manage; the Apple profiles can carry CalDAV and CardDAV (`dav=`).

## GA 151 — build `50f2522`, 2026-12-21

A GA of the services and of the installer: the Zimbra archive stays at **2444**, the one from GA 149 and GA 150.

- **Services.** `fluid-ng-front` **0.10.0 → 0.10.1** (webmail), `fluid-ng-admin` **0.14.0 → 0.14.1** (console), `fluid-ng-eas` **0.2.4 → 0.2.5** (ActiveSync)
  and `fluid-ng-gateway` **0.5.1 → 0.5.2** (gateway), revision `fluidng1`, Go 1.27.5, built from the code of `fluid-ng/modules` at the tag `ga151`;
  each keeps its empty transition package `zcs-ng-<module>`, with an exact `Pre-Depends`, at the new version. The gateway names its
  command `fluid-ng-gateway` in its binary and sends the two header names of the new scheme (`Fluid-Ng-…` and the former `Zcs-Ng-Token-Expires`, with the same value);
  the webmail's tab names follow the new name; the ActiveSync binary is the same as before, its package carries the translated texts.
- **Installer.** The marks that keep a TLS setting from being redone are now `fluidng_kex_<name>_done`; a server set up before has `zcsng_kex_<name>_done`: they are read,
  moved under the new name, and removed. The console's nginx files name their zones `fluidng_admin`, `fluidng_admin_conn`, `fluidng_admin_net` and `fluidng_classic_block`,
  keyed on `$fluidng_client_addr` when the proxy defines it. An `ARCHIVE` that names a `.tgz` finds `install.sh` whatever the name of its folder. When
  `full-upgrade` has nothing to update (same archive), it now says if files written by the installer of before the renaming are still under their old names, or
  carry its header, and gives the command (`configure`) that writes them again; `status` stays red until then.
- **Texts.** The installer, its tests, the tools and the documentation are in English; the French version of the documentation is kept under `docs/fr/`.
- **Moved to the next GA of a new archive.** `fluid-ng-convert` (new extension class `com.fluid_ng.convert`), `fluid-ng-spell`, `fluid-ng-2fa`, `fluid-ng-migrer`, `fluid-ng-office`,
  `fluid-ng-office-ds`, `zimbra-onlyoffice` (revision `zcsng5`) and the keyring `zcs-ng-archive-keyring` stay at those of GA 150, byte for byte: under the same
  Zimbra archive, the services route only upgrades the four services above. The fixes of Zimbra's sources that rename `sources.list.d/zcs-ng.sources`,
  `preferences.d/zcs-ng` and `keyrings/zcs-ng-apt.asc`, the version file `/opt/zimbra/.zcsng-version` and the build names (images, remote, host name) wait for
  that archive too; until then the old names are still read. With that archive come: `zimbra-onlyoffice` in revision `zcsng6`, the keyring under its new name `fluid-ng-archive-keyring`, and the new bytes of the other six.

## GA 150a — 2026-12-20

The installer comes with the archive: the Zimbra archive **2444** of GA 149 and GA 150, repacked with the installer `fluid-ng-installer`, its example of
answers and its tests on top of the folder; a manifest (`MANIFEST.sha256`) lets the installer check every file, and refuse any other. No package changes.
The archives are `fluid-ng-ga150a-ubuntu22-amd64.tgz` and `fluid-ng-ga150a-ubuntu24-amd64.tgz`, listed with their sums in the signed `SHA256SUMS` of our repository.
`fluid-ng-installer init` asks three questions and writes the answers file (`/root/fluid-ng.conf`). The project's documentation is in English, with its French
version under `docs/fr/`, and everything carries the name Fluid-NG.

## GA 150 — build `57946e4`, 2026-12-17

A modules-only GA: the Zimbra archive stays at **2444**, the one from GA 149.

- **Modules.** `fluid-ng-front` **0.9.0 → 0.10.0** (webmail), `fluid-ng-admin` **0.13.0 → 0.14.0** (console) and `fluid-ng-gateway` **0.5.0 → 0.5.1**
  (gateway), revision `fluidng1`, Go 1.27.5; each keeps its empty transition package `zcs-ng-<module>`, with an exact `Pre-Depends`, at the new
  version. `fluid-ng-convert` (0.3.0), `fluid-ng-spell` (0.2.4) and `fluid-ng-eas` (0.2.4) stay at those of GA 149, byte for byte: under the same
  Zimbra archive, the services route only upgrades the webmail, the console, ActiveSync and the gateway; conversion and the spell checker, whose only
  change is an embedded text catalog, move up in the next GA. The gateway changes version without changing behavior: its
  binary embeds the texts and the mail server clients that it shares with the webmail and the console. The three modules are built
  from their public commit `068e33a3` (front head `0905b241`), and the webmail shows this commit in "Source code".
- **Empty transition packages are removed on update.** The nine `zcs-ng-<module>` packages that only point to their `fluid-ng-*` package
  (front, admin, gateway, convert, spell, eas, 2fa, office, office-ds) are removed by the installer at every update, on all three routes (full,
  services, document server), on one condition: the matching `fluid-ng-*` package is installed and the empty package has no maintainer script.
  The installer simulates the removal first and stops with a warning if apt wanted to remove or install anything else; it marks the `fluid-ng-*` packages
  as manually installed before the removal. Accounts, settings and data do not move; a second pass changes nothing.
- **The console recommends the second factor without requiring it.** The `fluid-ng-admin` package no longer depends on `fluid-ng-2fa`: it recommends it (`Recommends`)
  and installs without it; without the package, the console starts with `ADMIN_SECOND_FACTOR=false`, the default; with `true` and without the package, it refuses
  to start and says so.
- **Console.** The texts about the second factor follow the option and the account: the sign-in page no longer says that two-factor authentication is
  required when the option is off, and thirteen fixed texts say "your password, and a code if your account has a second factor". The modules
  page no longer lists the old empty names.
- **Webmail.** A scheduled draft is shown with its date and can be held back ("Cancel the scheduled sending"); attachments of a message attached to another one
  can be imported (.ics, .vcf) and opened in preview; on a phone, a folder's chevron no longer covers its icon; the two-factor
  authentication page warns that old devices will stop working, and an address suspended after too many sign-in failures is reported instead of
  being counted; in English, "day" and "Emailed contacts".

## GA 149 — build `479f67f`, 2026-12-17

A GA that changes the Zimbra archive: **2444** (GA 148 was on 2443); the installer knows it. Applied from GA 148 or 147 as from GA
146, it is the **full route** (a closed-access window, a snapshot, Zimbra stopped for the duration of the update). Applied from GA 146, it
also carries everything that GA 147 and 148 bring (following sections).

- **Zimbra: archive 2444.** The same fixes as 2443; what changes is texts (the headers of our patches, comments, help messages), hence a new
  number. Zimbra's nginx, 1.30.9, is rebuilt from this GA's recipe: same files,
  same dependencies as the one in GA 148.
- **Modules.** `fluid-ng-front` **0.8.0 → 0.9.0** (webmail), `fluid-ng-admin` **0.12.0 → 0.13.0** (console), `fluid-ng-gateway` **0.4.0 → 0.5.0**
  (gateway), `fluid-ng-convert` **0.2.3 → 0.3.0** (conversion), `fluid-ng-spell` **0.2.3 → 0.2.4** (spell checker) and `fluid-ng-eas` **0.2.3 → 0.2.4**
  (ActiveSync), revision `fluidng1` throughout, Go 1.27.5; each has its empty transition package `zcs-ng-<module>`, with an exact `Pre-Depends`. The
  Go module path becomes that of the public repository (`github.com/fluid-ng/modules/front`), and it goes into the binary: this is why the
  spell checker and ActiveSync change version without changing behavior. The modules are
  built from their public commit (`5a7ec672` for the webmail, the console, the gateway, conversion and the spell checker; `cab3654d` for
  ActiveSync), and the webmail shows this commit in "Source code".
- **The console no longer requires the administrators' second factor by itself: it is a setting for the operator.** In
  `/etc/fluid-ng-admin/fluid-ng-admin.conf`, `ADMIN_SECOND_FACTOR=false` (set at install and update) or `true`; the console starts
  with `-require-second-factor=${ADMIN_SECOND_FACTOR}`. To require it, set `true` and restart the service. A requirement already carried by an
  account at Zimbra stays in force in all cases.
- **Webmail.** Search also finds words that start with what you type; the cross in the search field clears the search; the choice of
  a message's priority is shown in the page's language; a sentence about the two-factor code for connected applications is
  only shown if it will really be asked for. The webmail embeds a first connection to the Fluid-NG core, inactive until requested
  (the `-core` option, which the package never sets).
- **Logs.** Six lines of the connected applications page go from WARN to ERROR: those that say a connected application could not be
  removed from the account.
- **Conversion** is built from the same line as the other modules; its behavior does not change.

## GA 148 — build `6d4f14f`, 2026-12-15

A GA that changes the Zimbra archive: **2443** (GA 147 was on 2442); the installer knows it. Applied from GA 147 as from GA
146, it is the **full route** (a closed-access window, a snapshot, Zimbra stopped for the duration of the update), and no longer the
services route. Applied from GA 146, it also carries everything that GA 147 brings (next section).

- **Zimbra: two zm-mailbox fixes** (archive 2443, jammy and noble).
- **Modules.** `fluid-ng-front` **0.7.1 → 0.8.0** (webmail), on commit `3e7b07d8` of the front; `fluid-ng-admin` **0.11.1 → 0.12.0** (console) and
  `fluid-ng-gateway` **0.3.5 → 0.4.0**, on commit `07b7b442`; `fluid-ng-2fa` **0.9.5.3 → 0.9.5.4** (the package documentation only: the
  jar classes are the same), revision `fluidng1` throughout; each has its empty transition package `zcs-ng-<module>`, with an exact `Pre-Depends`. The
  spell checker, ActiveSync and conversion stay at 0.2.3, with their previous bytes; the other modules keep theirs. Go
  1.27.5 and the libraries of GA 143, unchanged.
- **When you hover over a link in an HTML email, the webmail shows the real address** in a bar at the bottom of the page, that of the innermost
  link; a link without an address hands the bar back to the link around it.
- **The webmail and the gateway flag links that lead to a name with deceptive characters** (mixed scripts, letters from another alphabet that
  pass for Latin, punycode that does not decode), and mail links whose text shows one address and that write to another. The
  gateway adds the flag `link_deceptive` to the list of `mail_read` flags; `link_mismatch` keeps its meaning.
- **The console manages the distribution lists of a domain** (list, list page, creation, settings, members, aliases, owners,
  renaming, deletion) and says who can write to them; it holds and releases a message in a queue, searches for an account across the whole directory, and
  renames and deletes a class of service. The audit log gains names: `list.*` (twelve), `queue.hold`, `queue.release`.
- **The language pack** gains the texts of these pages, and of the webmail for deceptive links, and `fr.json` has their keys. Console 0.12.0, webmail
  0.8.0 and gateway 0.4.0 embed it; the spell checker embeds it too, without showing them: it stays at 0.2.3 and it
  will move to 0.2.4 at the next release.
- **What GA 145 taught us at install.** The gateway check (`tls_ok`) refused the install of gateway 0.3.4 because
  nginx had been reloaded twice, six seconds apart, during that check: each module install reloads the proxy
  (`zmproxyctl reload`), and 0.3.4 tried only once. Gateway 0.3.4.1 (GA 146) is the remedy: six tries ten seconds apart.

## GA 147 — build `1a27ab4`, 2026-12-13

A modules-only GA: the Zimbra archive stays at 2442 and the installer is that of GA 146 (same checksum, same `configure` "generation"): applied
from GA 146, it has no `configure` and no `apt` step, the services route is enough, with no closed window. It delivers the front in English (#324) and what the audit log and the
service log write as a result.

- **Modules.** `fluid-ng-front` **0.7.0 → 0.7.1** (webmail), `fluid-ng-admin` **0.11.0 → 0.11.1** (console) and `fluid-ng-gateway`
  **0.3.4.1 → 0.3.5**, revision `fluidng1`, on commit `a306a21a` of the front; each has its empty transition package `zcs-ng-<module>`, with an
  exact `Pre-Depends`. The spell checker, ActiveSync and conversion stay at 0.2.3, with their previous bytes; the other modules
  keep theirs. Go 1.27.5 and the libraries of GA 143, unchanged.
- **The console follows the account's language, then the browser's, then English, down to the pages for certificates, delegated
  administrators, batches, devices, sessions and modules**; the French page says the same as before. The webmail (0.7.1) embeds
  the language pack, which has the console's new texts, without changing behavior.
- **What the logs write changes, and a monitoring rule or a journald filter set on the old text needs to be redone:**
  - the gateway log says "mcp: the store cannot be read" when a store file is corrupted (and no longer "mcp: a grant cannot
    be read"); the other read errors keep "mcp: the grants cannot be read";
  - the audit line `account.devices.view` says "N device(s)" in all languages;
  - the audit names that console 0.11.0 had left in French go to English: `connexion` becomes `sign_in`, `deconnexion`
    `sign_out`, `agent.demarrage` and `agent.arret` `agent.start` and `agent.stop`, and the `certificat.*` `certificate.*` (`certificat.etat`
    `certificate.state`, `certificat.acme.obtenir` `certificate.acme.obtain`…); old lines keep their name and `audit verifier` still
    reads them; GA 146 said they were unchanged;
  - the detail of `confirmation` refusals is in English ("too many attempts", "no second factor", "password refused", "password expired",
    "code refused", "other account: …") and the audit refusal codes `existe` and `introuvable` become `exists` and `not_found`;
  - the value of the journald field `FLUIDNG_AUDIT_LIGNE_OMISE` (console and gateway) becomes `line too long for a datagram`, and that of
    `FLUIDNG_ACME_LIGNE_OMISE` (Let's Encrypt agent) goes from `too long for a datagram` to the same value;
  - the console's process log messages start with `audit journal:` and no longer `journal d'audit :`; the refusal of a second
    console says `audit journal held by another console`;
  - the certificate agent names its DNS views `public` and `internal only` (and no longer `publique` and `interne seulement`), and the detail of its
    startup line (`zimbra …, port …; directories … and …`) is in English.
  The table of audit names is in the console documentation, `docs/admin/console.md`.
- **The console package test reads both texts** of the second-console refusal and both names of the certificate agent: it was still on
  the old ones.

## GA 146 — build `4b2299a`, 2026-12-13

A modules and installer GA: the Zimbra archive stays at 2442 (services route, no closed window). It carries the modules of
GA 145, which was not applied, fixes the gateway install and delivers the installer in English.

- **At install: the new installer, the gateway through `apt`, `configure`, then `full-upgrade`.** `zcs-ng-installer` changes (SHA-256 checksum
  `ad95235c…`; that of GA 143 and 145 was `5d50bc49…`): the maintainer takes the new installer, with its configuration example, before applying the
  GA. Its messages and the values of its states are in English, and it adds one more line to the firewall unit: the `configure`
  "generation" goes from 2 to 3, and the services route refuses ("configure first") until `configure` has been replayed with it. Now
  `configure` reinstalls each module with the version already in place, so gateway 0.3.3, which does not retry the `curl` error (code 16) seen at
  the install of GA 145: so we first install the two packages of gateway 0.3.4.1 through `apt` (a few seconds), then `configure`
  replays the script that retries. Tested on the server copy: `configure` takes three minutes, without questions, Zimbra does not stop or
  reload; each Fluid-NG module is stopped and restarted once (the webmail twice); it changes only two files, a comment in the
  GA's package pin file and the description line of the firewall unit, whose rules do not change. `full-upgrade` follows:
  one minute, services route, a single "yes".
- **The installer speaks English, and so does the documentation (#27).** All `zcs-ng-installer` messages are in English, with no non-ASCII
  character; the answer keywords and the state of an update are in English, and the installer still reads the old ones, in both
  languages; the Ansible role speaks English like it. The configuration example `fluid-ng.conf.example` is in English. The documentation in
  English is the reference; the French is in `docs/fr/`. The installer tests state their expectations in English (B8 to B11) and a
  test checks that every documentation heading cited by the installer exists. The paths and names the documentation cited are
  those the installer writes.
- **Modules.** `fluid-ng-front` **0.6.3 → 0.7.0** (webmail), `fluid-ng-admin` **0.10.3 → 0.11.0** (console),
  `fluid-ng-gateway` **0.3.3 → 0.3.4.1**,
  revision `fluidng1`; front and admin keep the bytes of GA 145. The spell checker, ActiveSync and conversion stay at 0.2.3, the
  other modules keep their bytes. Go 1.27.5 and the libraries of GA 143, unchanged. The webmail and the console in English by default
  (#324) and the rest of the detail of these two modules are in GA 145 below.
- **The gateway install retries on any connection failure (fluid-ng-gateway 0.3.4 → 0.3.4.1, #358).** When GA 145 was applied
  on a production server, the choice of the authority (`fluid-ng-gateway-config install`) was refused twice, at the install of 0.3.4
  and then at the return to 0.3.3, each time four seconds after "restarting the Let's Encrypt agent": an error from curl's HTTP/2 layer
  (code 16), whereas only refused, cut or unanswered connections caused a retry. Run cold, before and after, the check
  passes; the cause is not established. The update went back by itself to the previous versions. Every curl failure is now retried,
  six times at ten-second intervals, except the answer about the certificate (codes 51 and 60), which is still refused right away; the refusal names
  the port and the code. `status` does not retry. The binary changes only by its version number: the gateway has an empty
  transition package, which never changes revision alone.

## GA 145 — build `abcb2b8`, 2026-12-12

A GA of modules only: the Zimbra archive stays at 2442 (services route, no closed window). The webmail and the console speak the user's
language, English by default.

- **Modules.** `fluid-ng-front` **0.6.3 → 0.7.0** (webmail), `fluid-ng-admin` **0.10.3 → 0.11.0** (console), `fluid-ng-gateway` **0.3.3 → 0.3.4**,
  revision `fluidng1`. The spell checker, ActiveSync and conversion stay at 0.2.3, the other modules keep their bytes. Go 1.27.5 and the libraries of GA 143, unchanged.
- **The webmail and the console in English by default (#324).** The language is the account's (`zimbraPrefLocale`), then the browser's, then
  English; French stays, word for word, for whoever chooses it. Pages, scripts, server messages, dates,
  sizes (decimal separator) and agreement are translated. The detail is in the front's release log (0.7.0, 0.11.0).
- **To redo at update: the console's audit log changes the names of its actions** (`compte.creer` becomes `account.create`,
  `droit.accorder` `right.grant`, `console.demarrage` `console.start`…). A journald filter (`FLUIDNG_AUDIT_ACTION=…`) or a
  monitoring rule set on an old name needs to be redone; old lines keep their name and are still verified. The messages of the
  service logs (`journalctl -u zcs-ng-front`, `-u zcs-ng-admin`) are in English.
- **Settings › General: the webmail's Language card (#324).** It writes `zimbraPrefLocale`, the same setting as the classic version; a
  language that the webmail does not have stays in place until the account chooses another one.
- **A long list keeps only what is near the screen (#371).** A folder of thousands of conversations no longer makes the tab
  grow: pages far from the list are replaced by a blank of the same height and read again on return.

## GA 143 — build `2c67b71`, 2026-12-11

GA 142 was not delivered alone: its modules and those that followed make up this version.

- **Zimbra archive 2442: full route.** `fluid-ng-2fa` 0.9.5.3 is a jar that mailboxd loads: the update requires a new archive number
  and the full route (window, snapshot, Zimbra stopped), not the services route. The installer knows archives up to 2442.
  The 22.04 and 24.04 archives are built on two machines and compared: the packages of both builds are identical.
- **Third-party components.** `zimbra-nginx` **1.30.8 → 1.30.9** (upstream version: signed archive, pinned fingerprint), and `zimbra-proxy-components`
  **1.0.17-1zimbra8.8b2 → 1.0.17-1zimbra8.8b3**, which requires `zimbra-nginx` 1.30.9. The nginx test bench passes on 1.30.9:
  34 checks out of 34. The other third-party components are those of GA 141.
- **Modules.** `fluid-ng-front` 0.6.3 (webmail), `fluid-ng-gateway` 0.3.3, `fluid-ng-admin` 0.10.3 (console), `fluid-ng-spell` 0.2.3,
  `fluid-ng-eas` 0.2.3, `fluid-ng-convert` 0.2.3, `fluid-ng-2fa` 0.9.5.3, `fluid-ng-migrer` 0.1.1, all in revision `fluidng1`, with the
  empty transition packages that go with them. The other modules (office, office-ds, onlyoffice) keep their bytes.
- **Go 1.27.5, x/net 0.64.0 and x/crypto 0.60.0.** The six Go modules are rebuilt with Go 1.27.5 and move to `x/net` 0.64.0. The
  webmail, the gateway, the console and the spell checker also move to `x/crypto` 0.60.0; ActiveSync and conversion do not use this
  library. The vulnerability check (`govulncheck`) finds nothing in the code that is called. ActiveSync and
  conversion go from 0.2.2 to 0.2.3: a module that has an empty transition package never changes revision alone, the empty package sets an
  exact `Pre-Depends` on its version.
- **Migrator (fluid-ng-migrer 0.1.1, #367).** A link from the old name to a new name that has disappeared counts as done, both ways.

- **MCP without two-factor authentication: the extension gives the gateway a token through a secret specific to MCP (fluid-ng-2fa, #353).** An
  application password exists only for an account whose two-factor authentication is active: MCP therefore required it. The extension adds
  `CreateMcpSecretRequest`, `ListMcpSecretsRequest` and `RevokeMcpSecretRequest` (for the session's account, with or without two-factor
  authentication: when the account has it, the session has already passed the second factor), and `McpAuthRequest`, without a session, which returns a token
  valid for five minutes (against 48 hours for an ordinary sign-in). This secret is narrower than an application password: no
  IMAP, POP, SMTP, ActiveSync or web authentication knows it; `McpAuthRequest` is served only on the MTA's authentication port (7073) and only from
  the loopback (the socket's, not a header), and its refusals are the same, except
  when the account is in maintenance, locked, pending, on a mailbox of another server, or when LDAP or the database cannot be read: it then answers "unavailable"
  (`service.FAILURE`), whether the secret is good or not, and the gateway revokes nothing. Only a closed or missing account, a wrong secret,
  a changed or to-be-changed password, and two-factor authentication enabled after the secret, refuse for good. The token from
  `McpAuthRequest` is a full session for its five minutes, but, made by `McpAuthRequest`, it makes no secret, no application password, no backup
  code, and does not turn off two-factor authentication. The secret is 192 bits, is shown only once, and only its fingerprint is kept; a changed
  password (by the user or by the administrator) removes it, and the date that Zimbra sets on the password kills it even if the removal was missed.
- **Limits of this storage.** The secrets are in the mailbox metadata, on the server that holds it: no LDAP schema to change, no
  dependency on the class of service. So an account whose mailbox is on another server has no MCP by this route; a mailbox
  restored by the REST export (tgz) loses its secrets, and a deleted account loses them: MCP accesses must be made again. MCP accesses already made
  with an application password work until their end.
  Other limits: a password changed outside Zimbra (external authentication) does not remove the secrets, and the administrator then closes
  the MCP door for the domain or the account; after a mailboxd restart, a token already returned is no longer recognized as the one from
  `McpAuthRequest` for at most five minutes; enabling two-factor authentication removes the secrets, and MCP accesses must be made again.
- **The gateway install retries when the proxy restarts (fluid-ng-gateway 0.3.3, #358).** When GA 141 was applied, the choice
  of the authority (`fluid-ng-gateway-config install`) was refused four seconds after the Let's Encrypt agent restarted, and the update
  went back by itself to the previous state; the cause, probably transient, is not established. A refused, cut or unanswered connection
  is now retried, six times at ten-second intervals, and each new try says the port and the curl code. A certificate that does not
  verify is not retried: the refusal stays immediate. The refusal names the port and the curl code of the failure of the system authorities, and
  those of the copy of Zimbra's `ca.pem` ("not tried" when it has no certificate). Only the choice of the authority retries, not the `status`
  check.
- **Gateway 0.3.3, webmail 0.6.3, console 0.10.3 (#353).** The three modules move to the same front commit, the seal of #353: without
  two-factor authentication, the gateway asks the extension for a secret specific to MCP (`CreateMcpSecretRequest`) then, at each call,
  `McpAuthRequest`. These requests exist only since fluid-ng-2fa 0.9.5.3: the gateway package therefore declares `Breaks: fluid-ng-2fa
  (<< 0.9.5.3)`. It does not require installing fluid-ng-2fa, but forbids keeping an older jar with the gateway. Accesses already made
  keep their application password.

## GA 141 — build `59f1dc0`, 2026-12-10

- **MCP: a duration above the domain's ceiling is reported, and the form is limited to it (#347; gateway 0.3.1, webmail 0.6.1, console 0.10.1).**
  The administrator sets, for the domain, the longest duration of an MCP access. Beyond it, the gateway refuses the creation or the
  renewal, and the webmail said "The creation may have partly gone through.", wrongly: nothing is created. It now says that
  the duration exceeds the longest allowed for the domain. The gateway's list gives the ceiling (`max_days`): the form
  for connecting an application and the renewal form say "N at most" and refuse more (365 days if the gateway gives none).
  The text the model reads also changes, since the gateway links the webmail's code: a plain-text message is read in
  blocks, a reply written below the quote or between its lines stays in place, and the "wrote:" line is recognized with the
  non-breaking spaces of French typography (#343, #344, #345). The three modules go together, on the same front commit.
- **MCP gateway: under a public certificate, the install no longer keeps Zimbra's `ca.pem` (#348).** On a server
  whose proxy serves the certificate of a public authority (Let's Encrypt), the install kept the copy of Zimbra's `ca.pem`:
  its check went through `curl --cacert`, and Ubuntu's curl also keeps its authorities directory,
  whereas the service reads only the file. The service failed in TLS ("certificate signed by unknown authority"),
  the webmail's "Connected applications" card said "unavailable" and MCP reads did not go through. The
  check now reads only the given file, and the install first tries the system authorities, then the `ca.pem`.
  The mailboxd administration port (7071), which the console client reads with the system authorities and the
  file together, is verified by one or the other.
- **`fluid-ng-gateway-config status` checks TLS to Zimbra**: the line `tls_zimbra=yes|no` covers the ports that the
  service calls (443, 7073, and 7071 when the console is there), with the `ca_file` and the `server_name` from its configuration.
  A service that does not verify the certificate is no longer reported healthy (code 1).
- **Known limit.** A server whose proxy serves a public certificate while mailboxd's port 7073 keeps Zimbra's
  verifies against neither authority taken alone, and the service reads only one of them on these two ports:
  the install refuses and says so, rather than installing a service that would fail silently. Adding the `ca.pem` to the
  system authorities in the gateway's client, as the webmail and the console do, is another batch.


## GA 140 — build `2c50c5b`, 2026-12-10

- **MCP: the door opens per domain (gateway 0.3.0, webmail 0.6.0, console 0.10.0)**. The three go together: without
  webmail 0.6.0, gateway 0.3.0 stays closed to everyone.
  - *For the administrator*: a domain is closed to MCP until it has been opened, through the console's "MCP" page (or through
    the gateway's command line, `mcp open --domain`). Opening says whether accesses can reach shared
    folders and the longest duration of an access (30, 60, 90 days or one year, never without an expiry). A domain already open before
    the update keeps one year and shared folders closed. Accounts opened one by one under the old setting lapse: open
    their domain. An account can also close itself. The console never creates a token.
  - *For the user*: after the update, MCP is closed for everyone. Each user turns it on in their webmail ("Connected applications"
    card), then recreates their accesses: tokens of the first format no longer work. Closing a domain or an account
    removes all accesses; reopening returns none.
- **Gateway administration socket**: the `fluid-ng-gateway` package adds one more unit, `fluid-ng-gateway-admin.socket`
  (`/run/fluid-ng-gateway/admin.sock`, owner `fluid-ng-gateway`, group `fluid-ng-admin`, mode 0660), through which the
  console opens and closes the door, lists and revokes accesses. `fluid-ng-gateway-config` enables it only if the group
  `fluid-ng-admin` exists (the console is installed) and Zimbra's port 7071 answers in TLS under the server name; it then writes
  `admin_soap` (`https://127.0.0.1:7071`) into `gateway.json`. Without this, the socket stays off, the console does not manage the door, and the
  gateway's command line remains the way to set it. `fluid-ng-gateway-config status` also says `console=yes`,
  `console=no` or `console=absent`. A restore, a removal or a setting change brings the socket back in line with these
  conditions; stopping the socket cuts no access.
- **Console**: the `fluid-ng-admin` unit passes `-gateway-admin unix:/run/fluid-ng-gateway/admin.sock`. The console package that
  carries the MCP page (0.10.0) no longer links the gateway, and its dependency list is that of 0.9.1.
- **Installer: the services route upgrades the empty package with its service.** A server moved to the Fluid-NG names keeps, next to
  each service, the empty package of the old name (`zcs-ng-front` next to `fluid-ng-front`), which depends exactly on the version of the new one. Before, this "late" package
  made the full route get chosen for an update that changes only our services. It now goes up with its service and
  comes back with it, with no unit or state of its own. The gateway under the `fluid-ng` names also has its units and its state in this route
  (stop, copy, return), including the administration socket of 0.3.0.
- **Update from GA 139**: through the services route, without stopping Zimbra or opening a window. The archive is that of GA 139
  (`zcs-10.1.21_GA_2441`, unchanged): the GA changes only module packages and the installer, and a new archive number would have
  required the full route. The webmail, the console, EAS and the gateway restart one after the other. After a return to the previous packages,
  when their health has not come back, the activation link of the gateway's administration socket stays, without effect.
- **Modules**: webmail 0.6.0, gateway 0.3.0, console 0.10.0; spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2, office 0.2.0,
  office-ds 10.0.0.169.1 keep their version and their packages.

## GA 139 — build `5f9c5ec`, 2026-12-09

- **Webmail 0.5.4**: a signature with a logo goes out with its logo. A new message, a reply or a forward whose signature has
  an image opens in HTML, even if the account composes in text (an image goes out only in HTML, and plain text keeps none of it); when
  switching from text to HTML, the chosen signature comes back whole, image included; when switching to text, the blank line above the
  signature stays. A line warns when you switch back to text with a signature that has an image, and the signature form
  says that the image goes out only in HTML.
- **Gateway 0.2.2**: rebuilt with the webmail code that it links; its behavior does not change.
- **Archives and installer**: the archives are rebuilt (`zcs-10.1.21_GA_2441`, jammy and noble) from the same sources as
  GA 138: the number is new, because the installer refuses an archive with the same number as the installed one, and this GA changes only
  module packages and the installer. The eight packages that carry the archive number (`zimbra-core`, `-imapd`, `-ldap`,
  `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from `GA.2440` to `GA.2441`. The installer knows archives up to archive GA.2441 (the "archive newer than the installer" guard). As for the
  rest, its texts and its tests: the office machine's messages say `fluid-ng` ("dépôt apt : fluid-ng"), the comparison of
  `spell_service_drop` is made on fixed names (`grep -qxF`), and the installer tests follow its changes in GA 137 and
  138 (end of `configure`, `reopen`, office pin, held package).
- **Ansible role**: (a) up to GA 138, the role refused `zcs_ng_apt_repository: fluid-ng` (`argument_specs` took only `zcs-ng`,
  `miroir-zimbra` and `non`); it now accepts it, and still reads `zcs-ng` as the old name; (b) when the old state directory
  is alone (a failed first install under an older installer), the role writes the administrator's password there and
  the installer moves it with the rest; before, the password went into a new directory and the old one was left aside. Its
  documentation and its examples say `APT_REPOSITORY=fluid-ng`.
- **A clarification about GA 138**: it contains GA 137 and 138, and GA 137 does not have to be installed first. The line
  "Update from GA 137" in its entry reads "from GA 136".
- **Modules**: webmail 0.5.4, gateway 0.2.2; console 0.9.1, spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2 (five fixes),
  office 0.2.0, office-ds 10.0.0.169.1 keep their version and their packages.
- **Update from GA 138**: with this GA's installer and its kit (`zcs-ng-installer`, archive 2441); the procedure sheet gives the
  steps and the duration.

## GA 138 — build `47a4e4d`, 2026-12-09

- **Two steps lost in the rename are restored.**
  - **Gateway, cut header blocks** (#262): present up to GA 133 (gateway 0.1.3); lost in GA 134 (0.2.0),
    whose pin did not carry the fix; restored in this GA (gateway 0.2.1).
  - **Webmail, attach several mails in one step** (#257): present in GA 130 to 133 (webmail 0.4.7); lost in GA 134
    (0.5.0), delivered without the step until GA 137; restored in this GA (webmail 0.5.3).
  - The module pins of each GA, from 113 to 137, were re-read against the heads of this one: no other delivered
    commit was left aside.
- **Messages, states and options in English** (#324): the messages, states and descriptions of the module packages, the options
  of the units and scripts (`gateway-config`, `front-config`, `admin-config`, like `eas-config`) and the webmail's preview state
  are read in English; the installer reads the states under their new names.
- **Archives and installer**: the archives are rebuilt (`zcs-10.1.21_GA_2440`, jammy and noble) from the same sources
  as GA 137: the number is new, because the installer refuses an archive with the same number as the installed one, and this GA
  changes only module packages. The eight packages that carry the archive number
  (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from `GA.2439` to `GA.2440`.
  The installer changes only the number of the archives it knows (2440).
- **Installer**:
  - the upgrade from a machine on the zcsplus route no longer refuses `zimbra-onlyoffice`: its version, `10.0.0.169-zcsng<n>`, carries
    the suffix of our builds after a hyphen (and not a plus), and the installer did not read it as one of our packages;
  - the Ansible role reads the state of an update under `/root/fluid-ng-installer`, then under the old name;
  - the installer tests (container, firewall, office, key, suffixes) follow the new names; the "the secret is never
    in the log" guard of the office test now fails when `grep` errors.
- **Dependencies** (#159): `govulncheck` v1.10.0 in the `ci.sh` of the gateway, EAS and convert.
- **Two-factor authentication** (2fa 0.9.5.2): one more fix, five in total; its detail will be published
  later. The version goes up (0.9.5.1 → 0.9.5.2) and the empty package `zcs-ng-2fa` follows it (0.9.5.2-zcsng1).
- **Modules**: webmail 0.5.3, gateway 0.2.1, console 0.9.1, spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2; office 0.2.0,
  office-ds 10.0.0.169.1 keep their version and their packages.
- **Update from GA 137**: with this GA's installer and its kit (`zcs-ng-installer`, archive 2440); the procedure sheet gives the
  steps and the duration.

## GA 137 — build `4414a5f`, 2026-12-09

- **Archives and installer**: the archives are rebuilt (`zcs-10.1.21_GA_2439`, jammy and noble) from the same sources
  as GA 136: the number is new, because the installer refuses an archive with the same number as the installed one, and this GA
  changes only module packages. The eight packages that carry the archive number (`zimbra-core`, `-imapd`, `-ldap`,
  `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from `GA.2438` to `GA.2439`. The installer changes only the number
  of the archives it knows (2439).
- **Webmail 0.5.2**: in the list, the row after a deletion keeps its selection. After Delete, the browser did not
  keep the mark set by the server: a list requested while the deleted conversation was still
  open came back with no marked row, and the selection vanished until the next arrow key. The mark is now kept
  as soon as the list is replaced, and keyboard focus returns to the marked row.
- **Dependencies** (#159): the Go libraries of convert and EAS go up (`golang.org/x/net` 0.63.0, `golang.org/x/text`
  0.44.0); convert and EAS move to 0.2.1, built twice identically. The spell checker (spell, 0.2.1) keeps in its
  log the whole stderr of a failed check.
- **Modules**: webmail 0.5.2, EAS 0.2.1, spell 0.2.1, convert 0.2.1; console 0.9.0, 2fa 0.9.5.1, gateway 0.2.0, office 0.2.0,
  office-ds 10.0.0.169.1 keep their version and their packages.
- **Update from GA 136**: with this GA's installer and its kit (`zcs-ng-installer`, archive 2439); the procedure sheet gives the
  steps and the duration.

## GA 136 — build `d10a5f0`, 2026-12-08

- **Archives**: rebuilt (`zcs-10.1.21_GA_2438`, jammy and noble) from the sources of GA 135 (`430bed0`): the content
  is the same, the number is new, because the system series changes and the installer refuses an archive with the same number.
  The eight packages that carry the archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`,
  `-snmp`, `-store`) go from `GA.2437` to `GA.2438`.
- **Ubuntu 24.04**: the GA installs the 24.04 series (noble kit, archive 2438), for a server that has gone through `prepare-release-upgrade`
  and `do-release-upgrade` ("The system upgrade" in `docs/installeur.md`); the rehearsal on the copy of a server in
  service, from GA 135 on 22.04, and its duration are given in the procedure sheet. A server that stayed on 22.04 takes the jammy kit of the same GA.
- **Installer**:
  - a held package (`apt-mark hold`, as `prepare-release-upgrade` sets them) is counted as installed everywhere the installer
    reads package state, including after the holds are lifted (module migration, "same archive" check,
    closing the trace of an interrupted run); step 0 of the full route again writes both versions of a held
    package instead of its state;
  - an archive of a GA newer than the installer that reads it is refused at the `full-upgrade` terminal, before the choice of
    route and before any question (the number is read from the archive name), otherwise at step 1, before any closing, with the
    step to take (take the installer tree of the target GA);
  - `reopen` forgets the `full-upgrade` unit left "failed" although its run ended well (a second start of the
    unit under apt), and the unit is started with `needrestart` suspended;
  - the return message says that the snapshot is taken with the VM running, memory included, or with the VM off;
  - nginx's temporary directories (`client`, `proxy`, `fastcgi`, under `data/tmp/nginx`) are given back to `zimbra:zimbra` by
    `configure`, at install and at upgrade: an `nginx -t` typed as root puts them back to `nobody`, and any upload larger than
    nginx's buffer (drafts and sends from the webmail with large bodies, attachments) then fell into a 500 error; the server
    tests read their owner, and `nginx -t` is typed under `su - zimbra -c`;
  - the `configure` generation goes to 2: a server whose last `configure` is from a GA before 136 is refused
    the services-only route until it has replayed `configure`: the full route of `full-upgrade` replays it;
    elsewhere, the refusal of the services-only route says the step (`configure`, then `full-upgrade`).
- **Dependencies** (#159): the upgrade of the Go libraries of convert, EAS and the spell checker, and of govulncheck, is not in
  this GA: their packages go out in GA 137, built twice identically; the modules keep their versions and
  their packages from GA 135.
- **Modules**: unchanged (webmail 0.5.1, console 0.9.0, 2fa 0.9.5.1, EAS 0.2.0, gateway 0.2.0, spell 0.2.0, convert 0.2.0,
  office 0.2.0, office-ds 10.0.0.169.1).
- **Update from GA 135**: through the full route (`zcs-ng-installer full-upgrade`, a snapshot of the machine taken
  before, access closed); with the system upgrade, the window and the steps are those of the procedure sheet. The duration is that of the
  rehearsal, given in the procedure sheet.

## GA 135 — build `7ec9300`, 2026-12-07

- **Archives**: rebuilt (`zcs-10.1.21_GA_2437`, jammy and noble) from `41d986b`. The eight packages that carry the
  archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from
  `GA.2436` to `GA.2437`, along with the packages whose code changes (server, web client, social authentication).
- **Upstream security fixes**: in the mail server, the web client and social authentication. Their
  detail will be published later.
  - External data sources (CalDAV, a source's SMTP) reach only the networks they are allowed (the key
    `zimbra_data_source_target_whitelist` in the local configuration allows a network). A read-only tool,
    `sources-donnees-reseaux.sh`, lists those to handle before the upgrade.
- **Webmail 0.5.1**: the color is chosen in the webmail settings, eight round swatches, blue by default; the Files editor
  follows the account's color. The other modules keep their version and their packages from GA 134 (console 0.9.0,
  2fa 0.9.5.1, EAS 0.2.0, gateway 0.2.0, spell 0.2.0, convert 0.2.0, office 0.2.0, office-ds 10.0.0.169.1).
- **Installer: the system upgrade (Ubuntu 22.04 to 24.04)**. `do-release-upgrade` removes the Zimbra stack and the modules
  if run alone; the new command `prepare-release-upgrade` holds our packages (`apt-mark hold`), checks space
  (3 GB free) and says the two steps that follow: `do-release-upgrade` by hand, Zimbra stopped, then
  `full-upgrade` with the kit of a GA for the new series, which lifts these holds. The same GA of another series is still
  refused (`install.sh` would purge zimbra-* and the modules): the next GA installs the series. The procedure is in
  `docs/installeur.md` ("The system upgrade"). Tried on the copy of a server in service: Zimbra as it is runs
  on 24.04 between the two steps.
- **Update from GA 134, through the full route**: like the previous GAs (`zcs-ng-installer full-upgrade`, a
  snapshot of the machine taken before, access closed). The length of the window is that of the rehearsal, given in the procedure sheet.

## GA 134 — build `da8916a`, 2026-12-07

- **The product is called Fluid-NG**: the modules become `fluid-ng-<module>` (front, admin, 2fa, eas, gateway, spell, convert,
  office, office-ds) and the migrator package `fluid-ng-migrer` is new. Each old name `zcs-ng-<module>` stays as an empty
  transition package, which requires exactly the new module: the old package stays installed, empty, until its
  deadline (at least two transition GAs after this one). Versions: webmail 0.5.0, console 0.9.0, 2fa 0.9.5.1, EAS 0.2.0, gateway 0.2.0, spell 0.2.0, convert 0.2.0,
  office 0.2.0, office-ds 10.0.0.169.1, zimbra-onlyoffice 10.0.0.169-zcsng5 (its relay is renamed).
- **Archives**: rebuilt (`zcs-10.1.21_GA_2436`, jammy and noble) from `3d72525`. Directories, units and
  commands go from `zcs-ng-…` to `fluid-ng-…` (including `/etc/fluid-ng/nginx.d`, read together with the old directory during the
  transition); the `zimbra-*` packages and third-party components keep the `+zcsng<n>` suffix until the next Zimbra upgrade
  (dpkg ordering stays right). The apt repository keeps its address.
- **Upgrade from a GA before the rename**: the installer first installs `fluid-ng-migrer` alone; `global` runs
  in a closed window, before apt, mailbox stopped; the modules go up in a single window where mailboxd is stopped,
  then `apres <paquet>` replays for each installed module. With no migrator offered, the direct jump is refused. `retour` undoes it.
- **Postfix TLS suites (#284)**: **port 25 takes the anonymous suites back**, which some mail servers still offer: the
  value "aNULL, ARIA, CAMELLIA" set by GA 131 and 132 becomes "ARIA, CAMELLIA" (another value set by the
  administrator is kept). Ports 465 and 587 still refuse them, along with ARIA and CAMELLIA, through their very service;
  IMAP does not change. Measured on the copy: port 25 offers 8 anonymous suites, ports 465, 587 and 993 none.
- **Fixes picked up along the way**: `zmcontrol` no longer looks for the `spell` program (a service without its control
  program was skipped).
- **What keeps an old name, and until when**: `/opt/zimbra/.zcsng-version`, `zcsng-reset`, the `+zcsng<n>` suffix of
  `zimbra-*` and the `zcsng_kex_*_done` marks: until the Zimbra upgrade (10.1.22 or later); the empty `zcs-ng-<module>`
  packages: at least two GAs after 134.

## GA 133 — build `6fbbdf3`, 2026-12-06

- **Archive unchanged**: the archive of GA 132 (`zcs-10.1.21_GA_2435`, jammy and noble) is taken as is, no package
  changes. Only the installer (and its tests) changes: the update is done with the installer of GA 133 then `configure`,
  with no Zimbra stop and no rebuild.
- **No module changes**: no module tag for this GA (the `ga13x/<module>` tags stop at
  GA 132). The GA 133 repository is published on the forge and serves as the base for the following batches; it changes no value of the
  server in service; it is not served until the administrator asks for it.
- **Zimbra "spell" service**: `configure` removes it from the server entry (`zimbraServiceInstalled`,
  `zimbraServiceEnabled`) when `zcs-ng-spell` is active and `zmspellctl` no longer exists: `zmcontrol start` no longer says
  "zmspellctl missing or not executable". `status` gives a WARNING while the service is still there. The `zcs-ng-spell` module
  already did this removal at its install, which `configure` replays: a server like the one in service is clean, and this
  removal is only a safety net. `zmcontrol stop` still writes this message, with no effect on the service: its stop list is that
  of the archive, to be fixed in a later GA.
- **Wording**: the update line of GA 132 is cross-checked, and the webmail documentation for phones cites the ActiveSync test
  with an iPhone and an Android.

## GA 132 — build `67b2399`, 2026-12-06

- **GA 129, 130 and 131 were not served alone**: their changes, described below, go into GA 132, which
  takes the server from GA 128 to GA 132 in a single jump.
- **Archives**: rebuilt (`zcs-10.1.21_GA_2435`, jammy and noble) from `44d9cd3`. The eight packages that carry the
  archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from
  `GA.2434` to `GA.2435`. Six others change with the fixes below (`zimbra-common-core-jar`,
  `zimbra-common-mbox-conf`, `zimbra-common-mbox-db`, `zimbra-mbox-service`, `zimbra-mbox-war`,
  `zimbra-mbox-webclient-war`); the other ten keep their version.
- **Update from GA 128 or GA 131, through the full route**, in a single jump from 128 to 132 (GA 129
  to 131 do not have to be applied first), like GA 131: `install.sh` runs, Zimbra stops and access is closed;
  `zcs-ng-installer full-upgrade` asks for the name of a snapshot of the machine taken before, machine off, which is the
  way back. Incoming mail is delayed, not lost. The length of the window is that of the rehearsal, given
  in the update sheet.
- **Upstream security fixes**: eleven, seven in the server (`zimbra-common-core-jar`, `zimbra-mbox-service`…) and
  four in the web client (print, preview, sharing and contact image). Their detail will be published later.
  - The cleaning of message style sheets reads the text of a style whole, all at once: the setting
    `defang_style_unwanted_func` in the local configuration has no effect.
  - The web client refuses a contact image that is neither an http(s) address, nor an inline image, nor a path
    starting with `/`: a relative path without `/` no longer gives an image.
  - A received sharing notification that does not have the form the server writes is no longer passed on to the client.
- **Installer, third-party components, console, modules**: those of GA 131, byte for byte.

## GA 131 — build `10df1e8`, 2026-12-05

- **Archives**: rebuilt (`zcs-10.1.21_GA_2434`, jammy and noble) from `10df1e8`. The eight packages that carry the
  archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from
  `GA.2433` to `GA.2434`. The sixteen others keep their version: only their build marks change, and
  `install.sh` reinstalls them all the same. The Zimbra code is that of GA 128.
- **Update from GA 130, through the full route**: `install.sh` runs, Zimbra stops and access is closed;
  `zcs-ng-installer full-upgrade` asks for the name of a snapshot of the machine taken before, machine off, which is
  the way back. Incoming mail is delayed, not lost. The length of the window is that of the rehearsal, given
  in the update sheet.
- **Installer** (`zcs-ng-installer`):
  - the window suspends `cron.service` (and the apt timers, as before): no periodic task starts
    during the update, and it is restored afterward; the final summary says so;
  - the final summary reads LDAP once more before saying that the administrators are not counted;
  - `configure` sets, once only, six TLS settings: the proxy curve on `auto`, ARIA and CAMELLIA excluded from the
    proxy and from Postfix, TLS 1.0 and 1.1 closed on Postfix, no anonymous suite on Postfix, and the two Postfix
    key exchange lists left to OpenSSL. Each setting has its mark in zimbra's local configuration:
    a value changed by hand before the first pass is kept, and removing the mark redoes the setting
    (`docs/installeur.md`, "TLS settings and their mark").
- **Third-party components**: `zimbra-openssl` (with `-lib` and `-dev`) **3.5.9-1zimbra8.8b1 → 3.5.9-1zimbra8.8b2**. The FIPS provider
  is no longer loaded by `openssl.cnf`: OpenSSL offers the hybrid X25519MLKEM768 exchange, which clients that
  propose it negotiate. The other third-party components are those of GA 128.
- **Console**: `zcs-ng-admin` **0.8.8-zcsng1 → 0.8.9-zcsng1**. The "Services" page no longer counts an old reading or
  a host missing from the directory. The change is in the console alone; the Let's Encrypt agent and its steps are
  the same binaries.
- **Modules**: the others are those of GA 130, byte for byte.

## GA 130 — build `0ba35bc`, 2026-12-04

- **Archives**: those of GA 128 (`zcs-10.1.21_GA_2433`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 130 changes only one module, the webmail, with no Zimbra stop.
- **Update, in one step, from GA 129**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-front`. The console, the MCP gateway and
  ActiveSync are already up to date: the line does not name them. If it is cut when pasted, `--no-remove` refuses any
  removal and `--only-upgrade` installs no missing package. The update restarts the webmail (its module is active);
  nothing else restarts.
- **Webmail**: `zcs-ng-front` **0.4.6-zcsng1 → 0.4.7-zcsng1**.
  - Composing: several mails can be attached in one step. The "Attach a mail or a contact" palette no longer closes
    after a mail is chosen: it stays marked "attached" there, and you choose another, up to a hundred per message, before
    closing with Esc. The mark is redone after a search and when the palette is reopened. A mail already attached,
    chosen again, is not attached twice. A file or a contact chosen closes the palette, as before.
  - The change is in the page's JavaScript and CSS: nothing changes on the server side, no dependency.
- **Modules**: the others are those of GA 129, byte for byte. **Third-party components**: those of GA 128.

## GA 129 — build `1eb25e4`, 2026-12-04

- **Archives**: those of GA 128 (`zcs-10.1.21_GA_2433`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 129 changes only two modules, the console and the MCP gateway, with no Zimbra stop.
- **Update, in one step, from GA 128**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-gateway`. The webmail and
  ActiveSync are already up to date: the line does not name them. If it is cut when pasted, `--no-remove` refuses any
  removal and `--only-upgrade` installs no missing package. The update restarts the gateway (its module is
  active) and reloads Zimbra's proxy, without restarting its master; MCP accesses already granted stay.
- **Console**: `zcs-ng-admin` **0.8.7-zcsng1 → 0.8.8-zcsng1**.
  - The audit log carries, before and after a change to an account, a domain, a server or the
    global configuration, the object's own values, `null` when the value is inherited. "After" comes from a
    second read made once the change has gone through; a change whose second read does not answer stays at
    `ok`, without an "after".
  - The certificate checks dial LDAP at all of the machine's addresses at once, under the port's
    bound: a silent address no longer hides a good address. A stop of the agent during the automatic renewal
    checks is reported as "the agent is stopping".
- **MCP gateway**: `zcs-ng-gateway` **0.1.2-zcsng1 → 0.1.3-zcsng1**.
  - A header block whose read ends after the phase is reported unavailable (`headers_unavailable`), like a
    block that the phase cuts.
  - A gateway JSON file (grants, `door.json`, configuration) must end with its object.
  - Dependencies: `golang.org/x/net` **0.62.0 → 0.63.0** and `golang.org/x/text` **0.43.0 → 0.44.0**.
- **Modules**: the others are those of GA 128, byte for byte. **Third-party components**: those of GA 128.

## GA 128 — build `0c7276b`, 2026-12-04

- **Archives**: rebuilt (`zcs-10.1.21_GA_2433`, jammy and noble) from `0c7276b`. The eight packages that carry
  the archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from
  `GA.2432` to `GA.2433`; the core `zimbra-common-core-jar` and four mail packages, from **10.1.21.1796328300**
  to **10.1.21.1796387839**; `zimbra-mbox-webclient-war` from **10.1.21.1794429283** to **10.1.21.1796377783**. The other
  ten keep their version: only their build marks change, and `install.sh` reinstalls them all
  the same.
- **Update from GA 125, through the full route**: GA 128 contains GA 126 and 127, which do not have to be
  installed first. `install.sh` runs, Zimbra stops and access is closed; `zcs-ng-installer full-upgrade`
  asks for the name of a snapshot of the machine taken before, machine off. On the copy of a server in service, on
  GA 125, access stayed closed 18 min 43 s, server tests included; with the snapshot, plan a window of
  45 minutes. Incoming mail is delayed, not lost. The way back is the snapshot.
- **Fixes**: upstream security fixes, in `zm-mailbox`, `zm-web-client`, `zm-ajax` and
  `zm-zimlets`, which becomes a component built in-house.
  - The `zm-ajax` one acts on a server whose `zimbraServiceEnabled` carries the four applications (`service`,
    `zimbra`, `zimbraAdmin`, `zimlet`). A server that has `zimbra` without all four, for example a mailbox server
    whose administration console was removed, is treated as separate: the fix does nothing there.
- **Third-party components**: those of GA 127. Since GA 125, that makes `zimbra-nginx` **1.30.7 → 1.30.8**,
  `zimbra-proxy-components` **1.0.16-1zimbra8.8b3 → 1.0.17-1zimbra8.8b2** and `zimbra-postfix`
  **3.10.14-1zimbra8.7b10 → 3.10.14-1zimbra8.7b11**.
- **Modules**: those of GA 127, byte for byte.
- **Tools**: the repository MANIFEST names the tools of `0c7276b`, the build. The installer has not changed since
  GA 126. The archive tests (`essais/archive.py`) also re-read every `.js` and `.zgz` delivered.

## GA 127 — build `9bc8d85`, 2026-12-04

- **Archives**: rebuilt (`zcs-10.1.21_GA_2432`, jammy and noble) from `0e0bc88`, whose sources are those
  of `9bc8d85`. The eight packages that carry the archive number (`zimbra-core`, `-imapd`, `-ldap`, `-logger`,
  `-mta`, `-proxy`, `-snmp`, `-store`) go from `GA.2431` to `GA.2432`. The sixteen others keep their version: only
  their build marks change, and `install.sh` reinstalls them all the same.
- **Update from GA 126, through the full route**, as for GA 126: `install.sh` runs, Zimbra stops
  and access is closed; `zcs-ng-installer full-upgrade` asks for the name of a snapshot of the machine taken before,
  machine off. On the copy of a server in service, access stayed closed 19 min 43 s, server tests
  included; with the snapshot, plan a window of 45 minutes. Incoming mail is delayed, not lost. The way
  back is the snapshot.
- **Fixes**: upstream security fixes, in `zm-build`, `zm-core-utils`, `zm-ldap-utilities`,
  `zm-oauth-social` and the `zimbra-postfix` recipe.
- **Third-party components**: `zimbra-postfix` **3.10.14-1zimbra8.7b10 → 3.10.14-1zimbra8.7b11**; Postfix stays at 3.10.14, only the
  recipe changes.
- **Modules**: those of GA 126, byte for byte, except two-factor authentication (`zcs-ng-2fa`),
  **0.9.5-zcsng5 → 0.9.5-zcsng6**.
- **Tools**: the repository MANIFEST names the tools of `9bc8d85`, the build. The installer has not changed since
  GA 126. The recipe of `zcs-ng-2fa` 0.9.5-zcsng6 is on the branch `zcs-ng-2fa-0005` (`b817912`), not yet
  in the build.

## GA 126 — build `b8b5546`, 2026-12-04

- **Archives**: rebuilt (`zcs-10.1.21_GA_2431`, jammy and noble). The eight packages that carry the archive number
  (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) go from `GA.113` to
  `GA.2431`; the core `zimbra-common-core-jar` and four mail packages, from **10.1.21.1795663800** to
  **10.1.21.1796328300**. Ten other packages keep their version: only their build marks change.
  `install.sh` reinstalls them all the same (corrected in GA 127: we had written that apt did not reinstall them;
  the comparison with those of GA 125, redone jars and wars included, finds nothing but these marks).
- **Update from GA 125, through the full route**: `install.sh` runs, Zimbra stops and access is closed.
  `zcs-ng-installer full-upgrade` asks for the name of a snapshot of the machine taken before, machine off. On the
  copy of a server in service, access stayed closed 18 min 31 s, server tests included; with the snapshot,
  plan a window of 45 minutes. Incoming mail is delayed, not lost. The way back is the snapshot.
- **Installer**: just before `install.sh`, a guard checks that the server's state is safe. Otherwise, nothing has changed:
  the update stops at this step, before `install.sh`, with access still closed (`docs/installeur.md`).
- **Removed**: `zimbra-dnscache` and `zimbra-unbound` are no longer delivered, with their base, component
  and library packages (six packages); `zm-gql` neither, and spqr, geantyref and graphql-java leave `service.war`.
  An answer file no longer brings back a removed package.
- **Fixes**:
  - upstream security fixes, in `zm-core-utils`, `zm-build` and `zm-launcher`;
  - `zm-oauth-social` is built from its source;
  - `zmresetmysqlpassword` changes the MariaDB password all or nothing, and restarts each service with the new one;
  - the stream of a file sent to the server is closed again (ZBUG-4593).
- **Third-party components**: `zimbra-nginx` **1.30.7 → 1.30.8**; `zimbra-proxy-components`
  **1.0.17-1zimbra8.8b1 → 1.0.17-1zimbra8.8b2**; `zimbra-timezone-data` **4.0.0.1794232800 → 4.0.0.1796323139**,
  the time zones of tzdata 2026f.
- **Modules**: those of GA 125, byte for byte (console 0.8.7-zcsng1, webmail 0.4.6-zcsng1, ActiveSync
  0.1.0-zcsng17, MCP gateway 0.1.2-zcsng1).
- **Tools**: the repository MANIFEST names the tools of `3a6dc7d`, and the tag `ga126` is on `b8b5546`. Between
  the two, only the installer, its test and `docs/installeur.md` change; the repository serves no tool. The
  update is done with the installer of `b8b5546`.

## GA 125 — build `9738d56`, 2026-12-03

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 125 changes only the console, with no Zimbra stop.
- **Update, in one step, from GA 124**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. ActiveSync and the webmail
  are already up to date: the line does not name them. If it is cut when pasted, `--no-remove` refuses any removal and
  `--only-upgrade` installs no missing package.
- **A server left on `https`, with no port 80, sees `zcs-ng-admin-config status` go from 0 to 1** at the
  update: the line `route_acme=sans-port-80` reports it (below). This is not a failure of the update. The proxy's
  `redirect` mode listens on port 80, and `status` stays at 0 there.
- **Console**: `zcs-ng-admin` **0.8.6-zcsng1 → 0.8.7-zcsng1**, the fixes from going into production. The
  webmail stays at the 0.4.6-zcsng1 of GA 122, the MCP gateway at the 0.1.2-zcsng1 of GA 118, ActiveSync at the
  0.1.0-zcsng17 of GA 124; the other modules stay those of GA 124.
  - The Let's Encrypt checks find the public answer for names under com and net. A name absent from DNS is an
    answer: "the name does not exist in DNS". Each view, internal and public, has its own timeout, and the public
    view stops after 30 s per name.
  - Leaving the page stops the checks at the current step, without blaming DNS or the route.
  - During the checks, the page says "Checks under way…". An "In service today" card shows each
    certificate and the services that serve it.
  - With Zimbra's proxy in `https` mode, nothing listens on port 80 and Let's Encrypt cannot validate the
    server by HTTP-01. The page says so and points to the server's TLS settings; it offers neither the checks nor
    "Order again". Self-signed and the commercial certificate are still offered.
  - `zcs-ng-admin-config status` says `route_acme=sans-port-80` when both challenge routes are there but nothing
    listens on port 80, read from `/proc/net/tcp` and `tcp6`. It then exits with 1, a partial state.
  - Dependencies: none changes.

## GA 124 — build `3dc8190`, 2026-12-02

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 124 changes the console and ActiveSync, with no Zimbra stop. It follows GA 123 before any
  deployment: the two are served together.
- **Before the update, a snapshot of the server**: since GA 122, the console moves the state of its
  Let's Encrypt agent to version 2 (GA 123), which 0.8.3 does not read. Going back to GA 122 requires this snapshot.
- **Update, in one step, from GA 122 as from GA 123**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-eas`. The webmail is
  already up to date: the line does not name it. If the line is cut when pasted, `--no-remove` refuses any removal and
  `--only-upgrade` installs no missing package; cut right after `zcs-ng-admin`, it upgrades only the
  console: just type it again in full.
- **Console**: `zcs-ng-admin` **0.8.4-zcsng1 → 0.8.6-zcsng1** (includes 0.8.5, which was not published). The
  webmail stays at the 0.4.6-zcsng1 of GA 122, the MCP gateway at the 0.1.2-zcsng1 of GA 118; the other modules
  stay those of GA 123.
  - ActiveSync opens or closes for an account and for a class of service.
  - The Let's Encrypt agent refuses a state file that carries anything else after its object.
  - A command from the steps that systemd closes without reading it, when two steps follow each other a few milliseconds apart,
    is started again instead of counting as a failure of the automatic renewal.
  - After the night restart that follows the installation of a certificate, the agent waits for the services to answer, 180 s
    at most, before checking: until now, it could restart the directory and the mail system every night. A
    service that answers with a certificate other than the agent's is reported as an error, with no new restart.
  - Dependencies: none changes version. The console also links `golang.org/x/net/html/charset` (x/net 0.63.0,
    already delivered with the webmail).
- **ActiveSync**: `zcs-ng-eas` **0.1.0-zcsng16 → 0.1.0-zcsng17**.
  - A device that connects through an alias is filed under the account's name.
  - ActiveSync presents itself to Zimbra under the server's name: with a verified certificate, zcsng16 could see a
    phone's connection refused.
  - A device that asks for a message in MIME gets it as a string. A message that is not valid UTF-8, or
    that carries a null byte, falls back to HTML, or to text if it has no HTML.
  - Dependencies: none changes.
- **Third-party components**: `zimbra-proxy-components` **1.0.16-1zimbra8.8b3 → 1.0.17-1zimbra8.8b1**, the version that Zimbra
  put online on 2026-12-02. This meta-package still requires our `zimbra-nginx` 1.30.7. The step does not name
  it, and this package changes nothing on the server; a full update will take it.

## GA 123 — build `3ff88d2`, 2026-12-01

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 123 changes only the console, with no Zimbra stop.
- **Before the update, a snapshot of the server**: console 0.8.4 moves the state of its Let's Encrypt agent to
  version 2, which 0.8.3 does not read. Going back to GA 122 requires this snapshot.
- **Update, in one step, from GA 120 as from GA 122**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-front`, the line from
  GA 122. From GA 120, the webmail also goes up; from GA 122, it is already up to date. If the line is cut when
  pasted, `--no-remove` refuses any removal and `--only-upgrade` installs no missing package; cut right after
  `zcs-ng-admin`, it upgrades only the console: just type it again in full.
- **Console**: `zcs-ng-admin` **0.8.3-zcsng1 → 0.8.4-zcsng1**. The webmail stays at the 0.4.6-zcsng1 of GA 122, the
  MCP gateway at the 0.1.2-zcsng1 of GA 118; the other modules stay those of GA 122.
  - Automatic renewal of Let's Encrypt certificates. It is checked by default at order time, and can then be changed
    to manual renewal, certificate by certificate. The agent renews by itself the last
    certificate it obtained.
  - A certificate obtained before 0.8.4 goes to automatic at the update. The update runs no command:
    a deadline already past is drawn again, between one hour and one day later.
  - The console shows the renewal mode in the summary and on the certificate card.
  - Dependencies: none changes.

## GA 122 — build `e2faa39`, 2026-12-01

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 122 changes only the webmail, with no Zimbra stop.
- **Update, in one step, from GA 120 as from GA 121**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-front`. From
  GA 120, the console also goes up, as in GA 121; from GA 121, it is already up to date. If the line is cut
  when pasted, `--no-remove` refuses any removal and `--only-upgrade` installs no missing package; cut right
  after `zcs-ng-admin`, it upgrades only the console: just type it again in full.
- **Webmail**: `zcs-ng-front` **0.4.5-zcsng1 → 0.4.6-zcsng1**. The console stays at the 0.8.3-zcsng1 of GA 121, the
  MCP gateway at the 0.1.2-zcsng1 of GA 118; the other modules stay those of GA 121.
  - A mail forwarded as an attachment is shown below the body of the message that carries it, in an "Attached
    message" block: its headers, its body, its attachments and the messages it carries in turn. The .eml stays
    among the attachments, as it came.
  - Its HTML body goes through the same filter as that of the message being read. Its remote images are shown only on
    "Show the images".
  - Reading stops at three levels and at eight attached messages per message; beyond that, a line says why.
  - Dependencies: x/net 0.63.0 and x/text 0.44.0.

## GA 121 — build `a455e83`, 2026-12-01

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 121 changes only one module, with no Zimbra stop.
- **Update, in one step**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. If the line is cut when
  pasted, `--no-remove` refuses any removal and `--only-upgrade` installs no missing package. If the console is
  active, the update restarts it with its agent, then reloads the proxy, without stopping it. A certificate
  deployment in progress goes to the end first: up to 15 minutes.
- **Administration console**: `zcs-ng-admin` **0.8.2-zcsng1 → 0.8.3-zcsng1**. The other modules stay those of
  GA 120.
  - The cards of seven pages stack one under the other, in a single column: the sheets for a server, an account,
    a class of service and an administrator, the global settings, the summary of a queue and the
    sessions of an account.
  - "New delegated administrator": an account, existing or created in the same step, administers one or more
    domains, with a single confirmation. The console reuses the domain's "Domain admin" role, or creates it.
    From its sheet, you add or remove a domain, and set the classes of service it can give and its
    quota ceiling; what stays out of a domain administrator's reach is said there.
  - "Grant a right": no more right name to type. "Another right, in the server's list below" is chosen from the list of rights that the
    server knows for the target, with their description, and you can search it.
  - The page of a domain outside a delegated administrator's list answers not found, even by its address.
  - Nothing changes for certificates or for the Let's Encrypt agent: its two binaries are those of 0.8.2.

## GA 120 — build `0c76fa6`, 2026-11-30

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 120 changes only one module, with no Zimbra stop.
- **Update, in one step**: `sudo apt-get update`, then
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. If the line is cut when
  pasted, `--no-remove` refuses any removal and `--only-upgrade` installs no missing package. If the console is
  active, the update restarts it with its agent, then reloads the proxy, without stopping it. A certificate
  deployment in progress goes to the end first: up to 15 minutes.
- **Administration console**: `zcs-ng-admin` **0.8.0-zcsng1 → 0.8.2-zcsng1**. The other modules stay those of
  GA 119.
  - The Let's Encrypt agent: going back to a previous certificate keeps the one being left, and refuses the certificate already
    in service. The ports are re-read for 15 s after each nginx reload. A stop of the agent during a
    step is reported as such (reason `arret`).
  - "Global rights" says that a global administrator has all rights by virtue of their role, without any being
    granted one by one; a global administrator also sees the list of global administrators there.
  - The modules state reads the webmail's health on its socket, and what the webmail says about Zimbra, instead of "cannot
    be checked from here".

## GA 119 — build `91772af`, 2026-11-30

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 119 changes one third-party package and one module, with no Zimbra stop.
- **Update, in two steps and in this order.** A third-party package goes through apt (`docs/maintenance.md`, "Three
  circuits"), and the installer has no route for a GA that keeps the archive and changes something other than our services
  (`docs/installeur.md`, "The services route"):
  1. `sudo apt-get update`, then
     `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zimbra-perl-mail-dkim`
     (corrected on 2026-11-30: `--no-remove` added; cut, the old line removed packages),
     then amavis restarted, as zimbra: `sudo su - zimbra -c 'zmamavisdctl restart'`. `NEEDRESTART_SUSPEND=1` keeps
     needrestart from restarting services at the end of apt, as the installer does for its own apt: only
     amavis is restarted, by hand;
  2. `full-upgrade`: only `zcs-ng-admin` is then behind, and it takes the services route.

  Run before the first step, `full-upgrade` takes the full route, asks for the snapshot name and "yes",
  then refuses at step 1: same Zimbra archive, installed and offered ("same GA"), and "nothing has been changed". You
  then do the first step, then run `full-upgrade` again.
- **Administration console**: `zcs-ng-admin` **0.7.5-zcsng2 → 0.8.0-zcsng1**. The "Let's Encrypt" page obtains and
  deploys the server's Let's Encrypt certificates (http-01 challenge), through a separate agent, `zcs-ng-admin-acme`, with no
  capability; its log is chained and append-only, like the console's.
- **DKIM**: `zimbra-perl-mail-dkim` **0.43 → 1.20261116** (patches 0109 and 0110). Incoming mail signed by a
  1024-bit RSA key is verified like mail signed with 2048 bits; SpamAssassin's ARC checks turn on
  (`docs/fabrication.md`). The other modules stay those of GA 118.

## GA 118 — build `2ab145f`, 2026-11-28

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 118 changes the installer and two modules.
- **Installer**: the services route, once the packages are in place and on their return, replays the install of the services in
  the order of `configure`, starting from the first changed service. The webmail thus keeps the connected applications when
  the MCP gateway changes with it (`docs/installeur.md`, "Replaying the installs").
- **Webmail**: `zcs-ng-front` **0.4.4-zcsng1 → 0.4.5-zcsng1**.
- **MCP gateway**: `zcs-ng-gateway` **0.1.0-zcsng3 → 0.1.2-zcsng1**. The other modules stay those of GA 117.

## GA 117 — build `790d6b9`, 2026-11-28

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 117 changes the installer and one module.
- **Installer**: `full-upgrade` takes the services route when a GA changes only our separate services (webmail,
  console, ActiveSync, MCP gateway): it upgrades them without stopping Zimbra (`docs/installeur.md`, "The
  services route").
- **Webmail**: `zcs-ng-front` **0.4.3-zcsng1 → 0.4.4-zcsng1**. The other modules stay those of GA 116.

## GA 116 — build `48d1507`, 2026-11-27

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 116 changes two modules.
- **Administration console**: `zcs-ng-admin` **0.7.3-zcsng1 → 0.7.5-zcsng2**.
- **ActiveSync**: `zcs-ng-eas` **0.1.0-zcsng14 → 0.1.0-zcsng16**. The installer and the other modules stay those of
  GA 115.

## GA 115 — build `ed26964`, 2026-11-27

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 115 changes one module.
- **Two-factor authentication**: `zcs-ng-2fa` **0.9.5-zcsng4 → 0.9.5-zcsng5**. The installer and the other modules
  stay those of GA 114.

## GA 114 — build `0de00e0`, 2026-11-27

- **Archives**: those of GA 113 (`zcs-10.1.21_GA_113`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 114 changes the installer and three modules.
- **Port 7073**: mailboxd's port 7073 must be filtered by the firewall. The installer, `zcs-ng-gateway` and
  `zcs-ng-eas` say so: the installer's refusals and WARNINGS with the MCP gateway, the comment of the table
  written with `FIREWALL=externe`, `zcs-ng.conf.exemple`, `docs/installeur.md`.
- **MCP gateway**: `zcs-ng-gateway` **0.1.0-zcsng2 → 0.1.0-zcsng3**; its `README.zcs-ng` and the refusal of `install`
  while 7073 is reachable from the network say so. Same Go source; the binary changes only by the version it
  carries.
- **ActiveSync**: `zcs-ng-eas` **0.1.0-zcsng13 → 0.1.0-zcsng14**; the comment of `EAS_ZIMBRA_AUTH` in
  `zcs-ng-eas-config`. Same binary.
- **Webmail**: `zcs-ng-front` **0.4.1-zcsng2 → 0.4.3-zcsng1**. `zcs-ng-front-config remove` gives Classic back its sign-in and
  sign-out page: it empties `zimbraWebClientLoginURL` and `zimbraWebClientLogoutURL` when they equal
  `/ng/`, leaves any other value, then makes mailboxd re-read its configuration (`zmprov flushCache config`), without
  restarting it. Classic's page can still lead to `/ng/` for up to an hour; `zmmailboxdctl restart`, under the
  zimbra account, fixes it right away. Until now, `remove` left these two settings at `/ng/`. This jump includes
  0.4.2: a flag on each row of the list, filled and red for a flagged mail; an HTML body received without its
  content is read as sent; ↓ and ↑ resume from the last mail chosen; the console sits on a running webmail.

## GA 113 — build `83f9ec1`, 2026-11-26

- **Archives**: rebuilt (`zcs-10.1.21_GA_113`, jammy and noble); the core `zimbra-common-core-jar` goes from
  **10.1.21.1795014000** to **10.1.21.1795663800**.
- **Modules**: `zcs-ng-2fa` **0.9.5-zcsng3 → 0.9.5-zcsng4**, which requires this core. The others stay those of
  GA 112.
- **Installer**: `prepare-upgrade` now simulates the modules with the packages of the target archive.

## GA 112 — build `9107f7c`, 2026-11-26

- **Archives**: those of GA 109 (`zcs-10.1.21_GA_109`, jammy and noble), byte for byte, as for GA 110
  and 111; Zimbra is not rebuilt. GA 112 changes the installer, its tests and two modules,
  `zcs-ng-convert` and `zcs-ng-office-ds`.
- **Update**: after a first pass on a server in service (zcsplus to GA 111, on 2026-11-25),
  `full-upgrade` is the way to update; `check`, `prepare-upgrade` and `upgrade` move to an appendix of
  `docs/installeur.md`. A re-run forgets the systemd units of stopped runs: the post-update checks no longer count
  them as failures.
- **To do before the update: the `FIREWALL` line** of the answer file, with no default value. At the terminal,
  the installer asks `oui` or `non` and writes the answer at the end of the file; without a terminal (Ansible, cron), a
  file without it is refused. Up to GA 111, its absence meant `oui`.
- **Module Recommends**: modules are installed without their `Recommends`. `upgrade` removes what GA 110 and 111
  left behind (terminal, GTK, mesa, the web Perl stack…), 133 packages on 22.04, and only those that an apt transaction
  of our modules had installed; no list on 24.04, where nothing is removed. The return is in `docs/installeur.md`.
- **Conversion**: `zcs-ng-convert` **0.1.4-zcsng2 → 0.1.4-zcsng3**; `libreoffice-math` and `poppler-data` become
  `Depends` (formulas of a Writer document, CJK text of a PDF).
- **OnlyOffice**: `zcs-ng-office-ds` **10.0.0.169-zcsng4 → 10.0.0.169-zcsng5**; the three fonts become
  `Depends`: Ubuntu's `universe` archive must be reachable.
- **zcsplus route, documents**: zcsplus stores the document files outside the volume, under
  `/opt/zimbra/store-briefcase`, where 10.1 does not look for them (an opened document answered 500 after the route).
  `prepare-upgrade` counts them, `upgrade` copies them into the volume right after `install.sh`, overwriting nothing, reads
  them back, then deletes from the directory what the volume holds identically, and the directory. For a server that went through the
  route of GA 111, the manual commands are in `docs/migration-zcsplus.md`, "The zcsplus documents".
- **Several servers**: an install whose directory has more than one server is refused, before any change.
  `prepare-upgrade` also refuses a directory it cannot read.

## GA 111 — build `fdc27c6`, 2026-11-25

- **Archives**: those of GA 109 (`zcs-10.1.21_GA_109`, jammy and noble), byte for byte, like GA 110;
  Zimbra is not rebuilt. The modules are those of GA 110. GA 111 changes the installer and its tests.
- **Installer, `full-upgrade`**: a new command does the update in one go. It chains `check`,
  `prepare-upgrade`, the MariaDB migration if its major version changes, `upgrade`, then a summary; `reopen` stays
  separate, and the separate commands remain. The first steps are done at the terminal (reads, snapshot name,
  "yes"); the rest runs in a systemd unit that the terminal follows, and `--suivre` picks it up again. At a stop, the
  command repeats its last message and the resume to type, and running the same command again resumes at the right step. A
  new WARNING before `install.sh` stops it; `--lu` continues after reading. `docs/installeur.md` describes it.
- **Installer, same GA**: the refusal of an update to the GA already installed says that this number is that of
  the Zimbra archive, that a zcs-ng GA can keep that of the previous one, and gives the installed `zimbra-core`
  version; a GA's fixes go through apt.
- **Installer, `status` with `FIREWALL=non`**: a new line says the internal Zimbra ports to close at
  your firewall, those that the `FIREWALL=oui` table closes, then ends like the one for `FIREWALL=externe`: the
  console and administration (7071, 9071) open according to `OPEN_CONSOLE` and `ADMIN_NETWORKS`. On the office machine,
  its own line (443 and 8000) follows that of the relay. The `full-upgrade` summary repeats it.
- **Installer, `reopen` after a MariaDB migration**: at the "done" state, `reopen` refuses while the migration's mark
  is there, and says to play its `after` part or to go back to the snapshot taken after
  `prepare-upgrade`.
- **Installer, firewall and closing**: a `systemctl start nftables` empties all rules; it now
  immediately restarts those of the zcs-ng nft units that are running, the firewall's (`FIREWALL=oui`) and that
  of the closing during an update, through a drop-in of `nftables.service` set and removed with them. Stopping one
  of these units after this flush is no longer an error.
- **Server tests** (`essais/serveur.py`): I4 reads the last update pass, also after `reopen`.

## GA 110 — build `f30ca3e`, 2026-11-24

- **Archives**: those of GA 109 (`zcs-10.1.21_GA_109`, jammy and noble), byte for byte; Zimbra is not
  rebuilt. GA 110 changes the installer, its tests and the `zcs-ng-eas` module.
- **ActiveSync**: `zcs-ng-eas` **0.1.0-zcsng12 → 0.1.0-zcsng13**. Without the `zcs-ng-admin` console, its listening for the
  console no longer fails at service start, and the system no longer stays "degraded". The update clears the failure
  left by the previous version. Same binary. A console installed afterward, outside the installer, requires
  `zcs-ng-eas-config install` for its ActiveSync interface to turn on.
- **Installer, apt sources**: `check` (and so `prepare-upgrade`) refuses a source line that still names a
  host of `zimbra.com` or `zcsplus.com` outside the files that the installer removes or sets aside. The refusal cites the
  file, the line and its text, to comment out or remove by hand.
- **zcsplus route, zimlets**: after the cleanup, `zmprov fc zimlet` if a zimlet was removed, then the directory
  re-read. A `com_zextras_*` without a package, or a zimlet that the route removes, still deployed, is a WARNING. Zimlets
  that the classes of service name without being deployed are reported; the classes stay as they are.
- **zcsplus route, `zimbra-onlyoffice`**: the refusal of an unread zcsplus `zimbra-onlyoffice` has its
  Document Server stopped (`zmonlyofficectl stop`) before the manual removal. Once the package is absent, whether the route
  removed it or the administrator before it, its `onlyoffice` database and `/opt/zimbra/onlyoffice` are reported, nothing removed.
- **Installer, `check`**: without `APT_KEY`, it names by its fingerprints the key that the archive delivers
  (`util/zcs-ng-apt.asc`), so that it can be compared with the published fingerprints before going further, and compares it
  whole with the one the installer carries. A primary key other than ours, a subkey more or less, or
  an archive without this file, is a WARNING.
- **Installer, update**: `upgrade` records the failed systemd units before and after. A unit that is failed
  after, and not before, is a WARNING of its checks. The MariaDB 11.4 migration does the same in its record. If
  `systemctl` fails, the line says the units not recorded.
- **Server tests** (`essais/serveur.py`): test accounts are created through mailboxd, as under two-factor
  authentication (`zmprov` without `-l`). A new test, I4, admits no failed systemd unit more than before
  the last update. `docs/zcs-ng-2fa.md` says how to create a delegated administrator under two-factor
  authentication.

## GA 109 — build `710bcc1`, 2026-11-23

- **Migration from zcsplus to zcs-ng**: `prepare-upgrade`, `upgrade` and `reopen` recognize a zcsplus server and
  follow its route. It is an ordinary GA update, with the same closing, the same state, the same resume and the
  same way back. With Zimbra stopped, before `install.sh`, the route removes the Network packages and the modern interface,
  then `zimbra-onlyoffice`, RabbitMQ and Erlang; packages left in "rc" are purged. An abandon (`reopen` before
  `upgrade`) puts apt back as before `prepare-upgrade`. Services return to their state from before `install.sh`. The
  step-by-step is in `docs/migration-zcsplus.md`.
- **Zimlets without a package**: `prepare-upgrade` shows them and asks, or follows `ORPHAN_ZIMLETS` (`remove` or `keep`) from the
  answer file; nothing is removed during the window. Zextras installed by its own installer is refused: it
  is removed first, by the tool that installed it. Jars in `lib/ext` without a package are reported. The Ansible role passes
  `zcs_ng_orphan_zimlets` as `ORPHAN_ZIMLETS`.
- **Update window**: from `prepare-upgrade` to `install.sh`, `zimbra.service` is skipped at machine
  start; a restart or a return to a cold snapshot no longer restarts the old Zimbra behind the closing.
  During the window, `status` no longer probes the web. `configure` restarts mailboxd only once, after the modules and
  the sign-in page.
- **Administrators**: with `zcs-ng-2fa`, `configure` requires the second factor of each administration account
  (global, domain, delegated). Ten wrong codes lock the account, a wrong password does not. `status` counts those
  to set and those not enrolled. Without `zcs-ng-2fa`, a WARNING says so in `check`, `configure` and `status`.
- **Administration console**: with `zcs-ng-admin`, its rate is limited per address at the proxy (10 requests per second,
  burst of 300, 429 beyond). `OPEN_CONSOLE` (`no` by default, `ngadmin` or `all`) opens 9071 to the network, with a
  WARNING; 7071 stays on `ADMIN_NETWORKS`. With `ngadmin`, Zimbra's administration console stays on
  `ADMIN_NETWORKS`, and the rest of the network sees only `/ngadmin/`. 9071 opens only at the end of `configure`, once
  the second factor and the rate are verified.
- **Firewall**: `FIREWALL=externe` declares an upstream firewall. The installer then sets no table, and says what
  this firewall must close; with the MCP gateway, it still closes 7073 on the server. The firewall and closing units
  start after `nftables.service` and reload with it. `status` compares the loaded table with the written
  rules, and `configure` reloads a table that differs from them.
- **`check` and `status`**: port 80 is judged according to the proxy's mode (in `https`, it must be closed). Network's convertd
  extension without `zcs-ng-convert` in `MODULES` is reported by a WARNING, with a proposal to add it.
  An absent OnlyOffice module is no longer started.
- **Packages**: built from the same sources as GA 108; only the text of a zm-build fix changes. GA
  109 mainly carries the installer.
- **Modules**: those of GA 108 with its fixes (next section), plus `zcs-ng-2fa` **0.9.5-zcsng2 →
  0.9.5-zcsng3**: the account status applies to application passwords. `zcs-ng-eas` stays at
  `0.1.0-zcsng12`.
- **Where it runs**: on the forge, in testing, including a copy of a zcsplus server from the fleet.

## GA 108 fixes (packages, no new GA)

- **MCP gateway** `zcs-ng-gateway` **0.1.0-zcsng1 → 0.1.0-zcsng2**: MCP gateway fixes (handling of refused
  sessions, zmprov call). The text of a mail given to a connected application is read more carefully:
  a mail too heavy to analyze is held back and flagged, and the layout is better read before the text is
  passed on. The package documentation names the webmail's Connected applications page and
  `zcs-ng-gateway mcp revoke --in-account` for removing the application passwords of a mailbox.
- **Webmail** `zcs-ng-front` **0.4.1-zcsng1 → 0.4.1-zcsng2**: rebuilt at the same commit as the gateway. Nothing
  changes in use.

## GA 108 — build `5d3ea8a`, 2026-11-20

- **Webmail** `zcs-ng-front` **0.4.1-zcsng1** (from 0.3.26): Settings › Security shows the connected
  applications, with the MCP gateway. An application, that is, an MCP client, receives a token that is only good for
  searching and reading the mailbox's mails. The token is created with the password and the two-factor authentication code,
  for 30 days (90 at most), on a chosen scope. The card shows each application, its end, its last use and
  its last address, and lets you remove it. It is shown only if the administrator has opened MCP access for the
  account or its domain, or if the account already has authorizations. The package SBOM also declares the htmx that the
  webmail embeds.
- **MCP gateway** `zcs-ng-gateway` **0.1.0-zcsng1**, new module (`MODULES=… zcs-ng-gateway`): it serves
  `https://<serveur>/mcp` to an MCP client that presents its token, and reads only the mailbox that authorized it. It
  requires `FIREWALL=oui`: mailboxd's port 7073 must be filtered by the firewall. It also requires `zcs-ng-2fa`,
  which provides the application passwords. `check` and `configure` refuse without either, before changing anything.
  It installs after conversion and before the webmail. At install, nothing is open: there is
  no authorization, and the door is closed to all domains and accounts until `zcs-ng-gateway mcp open`.
- **Without the gateway**, the webmail's `status` says on the error output "zcs-ng-front :
  /run/zcs-ng-gateway/front.sock absent : pas d'applications connectées". This is expected: the webmail stays up,
  and the exit code does not depend on it. The line disappears once the gateway is installed.
- **Installer, apt timers**: during the window (an install, or an update from `prepare-upgrade`
  to `reopen`), `apt-daily.timer` and `apt-daily-upgrade.timer` are no longer masked. They are suspended by a
  file from the installer, `/etc/systemd/system/<minuterie>.d/zcs-ng-installer.conf`: as long as it is there, neither a
  restart nor a `systemctl start` restarts them. Their activation stays the administrator's. At the end,
  these files are removed and each timer returns as it was. A timer that the administrator has masked
  or disabled during the window stays stopped, and the log says so. GA 107 restarted a timer disabled
  during the window, and unmasked the one the administrator had masked.
- **Installer, the GA pin check**: it waits for apt to be free, ten minutes at most, before reading
  `apt-cache policy`. What cannot be read is reported "not verified", with apt-cache's output, and no longer "without
  effect". GA 107 could give a false "without effect" WARNING when unattended-upgrades ran at the same time.
  The dpkg lock is probed without being taken: an apt that started during the check no longer fails on "Could not
  get lock".
- **Where it runs**: on the forge, in testing.

## GA 107 — build `c725a72`, 2026-11-19

- **Java**: OpenJDK **17.0.21.1**, Amazon Corretto build **17.0.21.1.2** (from 17.0.21.0.11), with the security fixes
  of the OpenJDK advisory of 2026-11-17, including CVE-2026-114938 ("Java4Shell", Java's accelerated base64 decoder,
  on processors with AVX-512 VBMI), and tzdata 2026f.
  **WARNING**: a dependency less than 8 days old, an exception decided by the maintainer for a critical security fix
  (CVE-2026-114938).
- **Countermeasure for CVE-2026-114938**, as defense in depth: mailboxd and the Java tools (`zmprov`,
  `zmmailbox`, the milter) start with `-XX:-UseBASE64Intrinsics`. The option is added to `mailboxd_java_options`
  and `zimbra_zmjava_options` at install as at update, changing nothing else in these values.
- **nginx 1.30.7** (from 1.30.6), the security release of 2026-11-18: nine CVEs fixed, including two in HTTP/2
  (CVE-2026-123007, CVE-2026-123633), which the zcs-ng proxy enables. `zimbra-proxy` and `zimbra-proxy-components`
  now require nginx 1.30.7.
  **WARNING**: a dependency less than 8 days old, an exception decided by the maintainer for a critical security fix
  (CVE-2026-123007, CVE-2026-123633).
- **Webmail** `zcs-ng-front` **0.3.26-zcsng1** (from 0.3.24): the front calls itself "zcs-ng front" to
  Zimbra, with no version number, and Settings › Help gives the webmail version; the reading pane reads a mail's styles
  as a browser reads them: a declaration that a browser discards is discarded before cleaning.
- **Administration console** `zcs-ng-admin` **0.7.3-zcsng1** (from 0.7.2): the copy of the audit log to
  journald is redone after a journald restart, no longer holds the console back when journald does not read, and says
  once how many lines it missed. The audit file stays the reference.
- **Perl modules Data-UUID, DBD-SQLite and Socket** delivered for amd64 (`zimbra-perl-data-uuid`,
  `zimbra-perl-dbd-sqlite`, `zimbra-perl-socket`), and no longer as architecture-independent packages: they
  contain compiled code. The update replaces the packages of GA 106.
- **Postfix**: the `smtp-amavis` transport no longer sets `disable_dns_lookups`, a parameter that Postfix 3.10 declares
  obsolete and that no longer had any effect (`smtp_dns_support_level` decides); its warning disappears from `postconf`.
  One warning remains, known: `smtpd_tls_dh1024_param_file`, kept so that the server's Diffie-Hellman parameters
  stay those of `/opt/zimbra/conf/dhparam.pem`.
- **Where it runs**: on the forge, in testing (fresh install and update from GA 106); on the beta,
  version in service since 2026-11-19.

## GA 106 — build `57ba542`, 2026-11-16

- **Webmail** `zcs-ng-front` **0.3.24-zcsng1** (from 0.3.23): at sign-in, at a requested password change
  and at the activation of two-factor authentication, the webmail takes a step token back only at the step
  for which the server gave it.
- **Updated Perl modules** (maintenance and security fixes): Archive-Zip 1.68, Config-IniFiles 3.003000,
  Convert-ASN1 0.34, Crypt-OpenSSL-RSA 0.41, Data-UUID 1.227, Date-Manip 7.00, DBD-SQLite 1.78, HTTP-Daemon 6.17,
  HTTP-Date 6.08, HTTP-Message 7.04, libwww-perl 6.83, Net-CIDR 0.27, Net-CIDR-Lite 0.24, Net-HTTP 6.24,
  Socket 2.043, URI 5.40, XML-Parser 2.59; and, new because these versions require them,
  Clone 0.51, Crypt-OpenSSL-Bignum 0.09, File-ShareDir 1.118, MIME-Base32 1.303, Try-Tiny 0.32.
- **Error messages given back**: the ActiveSync emergency cut-off (`zcs-ng-eas-config remove`, `zcs-ng-eas`
  `0.1.0-zcsng12`) no longer swallows its errors, and says plainly that a service or a listener could not be stopped;
  the clean stop of the Document Server (`zcs-ng-office-ds` `10.0.0.169-zcsng4`) writes its own to the log, and no longer
  notes a refused connection there when the service is already stopped.
- **Postfix** built with support for internationalized addresses and headers (SMTPUTF8), like Zimbra's
  on jammy and now also on noble; it stays disabled by default, as at Zimbra
  (`smtputf8_enable = no`).
- **Where it runs**: on the forge, in testing (fresh install and update from GA 105); on the beta,
  from 2026-11-17 to 2026-11-19.

## GA 105 — build `4b527dd`, 2026-11-13

- **Webmail** `zcs-ng-front` **0.3.23-zcsng1** (from 0.3.18): Mail folders collapse one
  by one, and the state follows the account from one device to another; an attachment is saved to Files
  even if its name contains ":", "/" or quotation marks, under a corrected and announced name, and a name already
  taken becomes "name (2)"; in Files, a single "New" button opens a menu of file types
  (document, spreadsheet, presentation, text, Markdown), the Office types only with Document Server (an existing
  Office document opens as before); a contact search whose words carry a
  backslash finds what it should.
- **Files**: a Markdown document (`.md`, `.markdown`, `.mkd`) stored in Files is recognized as
  Markdown (`text/markdown`).
- **OnlyOffice on a separate machine**: the relay's certificate, copied by hand to the mail server,
  is set by the installer to root only (0600), like the other files of its directory.
- **Update**: during the window, the installer, its `status` and the Ansible role say the same thing about
  access. It is closed to everyone, or closed except from `ADMIN_NETWORKS`. It can also be open to everyone, when
  `ADMIN_NETWORKS` contains `0.0.0.0/0` or `::/0`. `status` no longer says just "closed" when everyone
  gets through.
- **rsync** 3.5.2 (from 3.4.1), security fixes.
- **zimbra-erlang and zimbra-rabbitmq-server are no longer delivered**: nothing uses them, document editing goes through
  `zcs-ng-office-ds`.
- **Where it runs**: on the forge, in testing (fresh install and update from GA 104); on the beta,
  from 2026-11-14 to 2026-11-17.

## GA 104 — build `e7791eb`, 2026-11-12

- **Two-factor authentication** (`zcs-ng-2fa` `0.9.5-zcsng2`), enabled in v1.
- **OnlyOffice document editing and preview** in the webmail. The Document Server can run on the
  mail server or on a separate machine: an Ansible role sets this choice (OFFICE local or
  remote). The Document Server fetches only the addresses given by the token.
  - `zcs-ng-office` `0.1.0-zcsng4`, `zcs-ng-office-ds` `10.0.0.169-zcsng3`.
- **Webmail** `zcs-ng-front` **0.3.18-zcsng1** (from 0.3.14): tracking pixels removed even when images
  are shown, signature image attached to the message (with its maximum size announced),
  mini-calendar, among others.
- **Where it runs**: on the forge, in testing (fresh install and update from GA 103); on the beta,
  from 2026-11-13 to 2026-11-14.

## GA 103 — build `e8356e2`, 2026-11-12

- **OpenLDAP** goes from 2.5.20 to **2.6.16**.
- **Cleaner logs**: `zmlogger` now accepts an empty statistics field, instead of
  writing an error line at every incomplete reading.
- **Modules rebuilt with Go 1.27.4.**
- **Modules**: console `zcs-ng-admin` `0.7.2-zcsng1` (TLS trust union, root on port 9071),
  webmail `zcs-ng-front` `0.3.14-zcsng1`, ActiveSync `zcs-ng-eas` `0.1.0-zcsng11`, index and preview
  `zcs-ng-convert` `0.1.4-zcsng2`, spell checker `zcs-ng-spell` `0.1.0-zcsng5`.
- **Third-party components** (unchanged since GA 96, except OpenLDAP): MariaDB 11.4.13 LTS, nginx 1.30.6,
  OpenLDAP 2.6.16, OpenJDK 17.0.21 (Amazon Corretto), OpenSSL 3.5.9, ONLYOFFICE Document Server 10.0.0.
- **Where it runs**: on the beta, from 2026-11-12 to 2026-11-13.

## GA 99 — build `5ca0d9c`, 2026-11-11

- **Upstream security fixes** included (the detail will be published later). This is the only
  difference from GA 96: same modules, same third-party components.
- **Where it runs**: on the beta — the first beta version to carry these fixes.

## GA 96 — build `57395b8`, 2026-11-11 — sixth trial release

First complete Zimbra 10.1.21 FOSS distribution, rebuilt entirely in-house, with no Network
component. It brings together the whole foundation of the coming v1:

- **Our own FOSS installer** (Zimbra no longer publishes one) and **apt repository signed by our key**; all
  packages, third-party included, rebuilt from source.
- **Database**: in-place migration from MariaDB 10.1 to **MariaDB 11.4.13 LTS**, in a single window,
  during the update.
- **Rebuilt third-party components**: nginx 1.30.6, OpenLDAP 2.5.20, Postfix 3.10.14,
  OpenJDK 17.0.21 (Amazon Corretto), OpenSSL 3.5.9, ClamAV 1.4.6, Unbound 1.26.2, curl 8.23.0,
  libxml2 2.15.4, Jetty 9.4.58, net-snmp 5.9.5.2, aspell 0.60.8.3, and about fifty others.
- **OnlyOffice**: ONLYOFFICE Document Server **10.0.0** (takes over the security fixes published by
  ONLYOFFICE).
- **Modules**: console `zcs-ng-admin` `0.7.0-zcsng1` (reworked, delegated administration, append-only
  audit log), webmail `zcs-ng-front` `0.3.13-zcsng1` (under `/ng/`), spell checker
  `zcs-ng-spell` `0.1.0-zcsng4` (replaces the Classic checker, with no httpd or PHP), ActiveSync
  `zcs-ng-eas` `0.1.0-zcsng10` (proof of concept), index and preview `zcs-ng-convert` `0.1.2-zcsng1`,
  OnlyOffice `zcs-ng-office` `0.1.0-zcsng3` and `zcs-ng-office-ds` `10.0.0.169-zcsng2`.
- **Where it runs**: on the forge (build and tests).

## Earlier trial versions (GA 93, GA.8 to GA.10)

Internal trial iterations that led to v1: third-party package upgrades, first drafts of the
installer, the console and the webmail. They are not detailed here version by version and were not
delivered outside the test machines.
