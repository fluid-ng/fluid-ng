# Migrating from zcsplus to Fluid-NG, in place

Decision of 2026-11-07: migrate from a zcsplus version to Fluid-NG without redoing everything. A zcsplus installation
moves to Fluid-NG like a GA upgrade, through the installer (`full-upgrade`, then `reopen`), without reinstalling and
without moving or converting the mailboxes. An upgrade route in the install script, dedicated to
going from zcsplus to Fluid-NG v1; it is described in § 6. The starting point is the "Migration from zcsplus" section of
the roadmap published on the website.

Both stay on 10.1.21: the migration does not change the Zimbra version. It does, however, make the server **leave the
Network Edition**, because a zcsplus installation contains part of it. For each Network function in use, a replacement
must be ready, or the agreement to do without it.

This document says what is **established** (read in the packages or the sources, on 2026-11-08) and what is **assumed**.
A first round was played on 2026-11-21 on an isolated copy of a production server, with the installer of GA 108 and the
steps specific to zcsplus done by hand; the route written since then in the installer (§ 6) is still to be tried.

## 1. What zcsplus installs

Sources of the survey:
- the `dpkg-query` inventory of two production zcsplus servers, taken on 2026-11-04: a server A on 22.04 (243 `zimbra-*`
  packages) and a server B on 24.04 (247);
- the index of the zcsplus repository `1010` of 2026-11-04: 93 names for 22.04, 90 for 24.04;
- the zcsplus packages opened on 2026-11-08, fingerprints checked against the index;
- the analysis of `zimbra-patch`, done separately, outside this repository.

The packages of a zcsplus server have three origins:

| Origin | A (22.04) | B (24.04) | Content |
|---|---|---|---|
| The base installation archive: Zimbra Network 10.1.0, builds `GA.4655` (22.04) and `GA.4876` (24.04) | 15 | 16 | `zimbra-core`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-spell`, `-store`, `-apache` (`-dnscache` on B), and in 10.1.0: `zimbra-common-mbox-conf`, `-conf-rights`, `-db`, `-native-lib`, `zimbra-mbox-conf`, `zimbra-mbox-service`. These packages come from no repository |
| The Zimbra repository (`1010`, `87`, `1000`) | 193 | 196 | the third-party packages: OpenSSL, OpenJDK, nginx, OpenLDAP, Postfix, MariaDB, Jetty… |
| The zcsplus repository (`1010`) | 34 | 34 | see the next table |

The zcsplus packages installed, with the same versions on A and on B unless stated:

| Package | Version | Nature |
|---|---|---|
| `zimbra-common-core-jar` | 10.1.21.1789534393-1 | jars of the 10.1.21 core, built by Synacor |
| `zimbra-common-core-libs` | 10.1.16.1767690030-1 | third-party jars |
| `zimbra-common-mbox-conf-attrs` | 10.1.21.1787920322-1 | attributes: `zimbra-attrs.xml` **identical** to ours |
| `zimbra-common-mbox-conf-msgs` | 10.1.21.1787920297-1 | messages |
| `zimbra-common-mbox-docs` | 10.1.16.1767683702-1 | documentation |
| `zimbra-mbox-war` | 10.1.14.1762779151-1 (A), 10.1.16.1767688871-1 (B) | `service` application |
| `zimbra-mbox-webclient-war` | 10.1.21.1789476131-1 | Classic webmail in the zcsplus colours (logos, "ZCSPlus (FOSS)" on the welcome screen) |
| `zimbra-mbox-admin-console-war` | 10.1.21.1787915255-1 | administration console, likewise |
| `zimbra-mbox-store-libs` | 10.1.21.1787927385-1 | third-party jars of the mailbox |
| `zimbra-timezone-data` | 4.0.0.1787913329-1 | time zones |
| `zimbra-patch` | 10.1.21.1789536217-2 | "Zimbra Network Patch": 10.1.21 scripts, Network jars and zimlets (analysed separately, outside this repository, because it contains Network code) |
| `zimbra-ldap-patch`, `zimbra-mta-patch` | 10.1.21.1789536217-1 | scripts, and for LDAP the 10.1.21 schema with `ldap_schema_upgrade.sh` |
| `zimbra-proxy-patch` | 10.1.21.1790049707-1 | nginx templates |
| `zimbra-onlyoffice-patch` | 10.1.21.1789536217-1, on B only | Document Server scripts |
| `zimbra-extension-mail-recall` | 1.0.0.1787122522-1 | **Network** extension (`com.zimbra.mailrecall.network`) |
| `zimbra-modern-ui`, `zimbra-modern-zimlets` | 4.50.0.1787912755-1 | Modern UI, proprietary. `Replaces: zimbra-store` |
| `zimbra-zco` | 1952.1788165072-1 | Outlook connector, Network |
| `zimbra-zimlet-*` | 16 on A, 15 on B | zimlets of the Modern UI: `additional-signature-setting`, `admin-mail-recall`, `calendar-subscription`, `classic-document-editor`, `classic-set-default-client`, `date`, `document-editor`, `email-templates`, `emptysubject`, `install-pwa`, `mail-recall`, `modern-welcometour`, `secure-mail`, `set-default-client`, `user-sessions-management`, and `slack` on A |

Installed on neither: `nalpdaemon` and `nalppgsql` (licence), `zcsplus-backuprestore`,
`zcsplus-ews`, `zcsplus-nextcloud`, `zimbra-lds-patch`.

**What the Network base contains on top of the FOSS.** In `zm-build`, `zimbra-store.sh` ships the `backup`,
`zimbrasync` (ActiveSync), `twofactorauth`, `zimbrahsm` and `zm-doc-server-ext` (document editing) extensions only in
its NETWORK block. `zimbra-patch` adds S/MIME (`zm-smime-store`), SAML (`samlextn`, `tricipherextn`) and
13 Network zimlets: two_factor_auth, convertd, xmbxsearch, hsm, archive, license, ucconfig, click2call_cisco,
click2call_mitel, voiceprefs, smime_cert_admin, securemail, delegatedadmin. The list of files of the 10.1.0 base
packages has not been taken, because their `.deb` files are in no repository: it is read on the copy of the VM
(`dpkg -L zimbra-store`).

## 2. What each package becomes

| What is installed | Becomes | How |
|---|---|---|
| 10.1.0 base packages (`zimbra-core`, `-store`…) | ours, same name | `install.sh` of our archive. dpkg removes the files of the old version that are absent from the new one, hence the Network extensions of `zimbra-store` |
| Zimbra's third-party packages | our third-party packages (`outils/paquets`) | `upgrade` raises those that are behind our repository; Zimbra's that are higher than ours are kept and held ([installeur.md](installeur.md), "Above our repository") |
| `zimbra-common-core-libs`, `-docs`, `zimbra-mbox-war` | ours | our versions are higher (GA.1 and GA.3) |
| `zimbra-common-core-jar`, `-conf-attrs`, `-conf-msgs` | ours | higher in GA.1, dated at build time; **lower** in GA.3, dated by the commit. On GA 108, only `-conf-attrs` and `-conf-msgs` still go down (round 1): the route accepts them by name, and `upgrade` sets them to the archive's version with `dpkg -i`, before `install.sh` |
| `zimbra-mbox-webclient-war`, `-admin-console-war`, `zimbra-mbox-store-libs`, `zimbra-timezone-data` | ours | **same version as zcsplus**: apt does not replace them without P1's suffix. The two WARs nevertheless differ from ours (250 and 44 files: the zcsplus branding, and the JSPs compiled at another date) |
| `zimbra-patch` | removed | its files laid over other packages (`zmsetup.pl`, `zmfixperms`, `zmcontrol`, `zmmailboxdctl`, `/etc/init.d/zimbra`, `jetty.xml.in`…) are rewritten by ours. Those it laid outside any package stay: the route sets aside those of `lib/ext-common`, the others are read by hand (§ 6) |
| `zimbra-ldap-patch`, `-mta-patch`, `-proxy-patch`, `-onlyoffice-patch` | removed | same mechanism. The nginx templates and the LDAP schema go back to those of our packages |
| `zimbra-extension-mail-recall` and the `mail-recall` zimlets | removed | Network function, no replacement |
| `zimbra-modern-ui`, `zimbra-modern-zimlets`, `zimbra-zimlet-*` | removed, zimlets removed from LDAP | Classic FOSS, then the front |
| `zimbra-zco` | removed | Outlook over IMAP and CalDAV, or over ActiveSync; the Outlook workstream of the roadmap |
| `zimbra-onlyoffice` | ours, removed | already in place on both servers (`zcsng4`, since 2026-11-05), held (`hi`) on the copy. No source carries it any more; document editing goes through `fluid-ng-office-ds`. Removed in the route's transaction, only in `+zcsng`: `prepare-upgrade` leaves the hold, `upgrade` lifts it just before the removal. The zcsplus one is one of its modules (next row). `onlyoffice` leaves the server's services; its relay leaves with it; its database stays (§ 6) |
| `zimbra-erlang`, `zimbra-rabbitmq-server` | removed with it | installed with the zcsplus `zimbra-onlyoffice`. Our repository no longer carries them since GA 105 (packages 0081): nothing of ours uses them. Each is removed only if no other installed package depends on it (`Depends`, `Pre-Depends`); otherwise it is kept as it is, without a source, reported with the package that depends on it, and named in "packages without source" |
| The zcsplus modules: the `zcsplus-*` packages, and its own `zimbra-onlyoffice` | removed after confirmation, or refused | only those whose removal scripts the installer has read, for their version. Any other stops the route, with what to do by hand (§ 6, "The zcsplus modules") |

What the Network functions become:

| Function | After the migration | State |
|---|---|---|
| Two-factor authentication | `fluid-ng-2fa` (Maldua) | package published with v1 (decision of the maintainer, 2026-11-12). Identical enrollment formats, established by reading, **survival not tried** |
| ActiveSync | `fluid-ng-eas` | tried under a real systemd on a FOSS VM, **never on a phone**. Devices resynchronise from scratch: their state was that of `zimbrasync`; access is still set by `zimbraFeatureMobileSyncEnabled` |
| Document editing in Classic (`zm-doc-server-ext`) | the front's office module | Classic loses the Edit button |
| HSM | secondary volumes still read, no more automatic moves | the volume concept is FOSS; to be checked on the copy with `zmvolume -l` |
| Network backup | VM snapshots | decided in the roadmap |
| S/MIME, SAML, message recall, delegated administration, archiving and legal search, convertd, click2call, ZCO | nothing | to be surveyed installation by installation (§ 5) |

## 3. Prerequisites on the Fluid-NG side

**P1. Versions that come out ahead.** GA.1 has four packages of a version equal to zcsplus's, on 22.04 as on 24.04.
The versions of the `zimbra-mbox-*` and `zimbra-common-*` packages derive from the date of their repository's commit:
same commit, same version, whoever builds. apt does not replace a package with another of the same version, and a pin
changes nothing about it. The rule to adopt in the build: **every package published by Fluid-NG carries `+zcsng<n>` at the
end of its Debian revision** (`10.1.21.1789476131-1.u22+zcsng1`, `1.5.2-1zimbra8.7b1.22.04+zcsng1`). A `+` suffix sorts
above the version without a suffix. The epoch (`1:`) is avoided, because it can no longer be removed. The
`10.1.21.GA.<n>.UBUNTU..` packages already sort above the `10.1.0.GA…` ones of the base.

Check on an archive and a server's inventory:

```sh
python3 -I outils/migration/versions.py zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz inventaire.txt
```

Expected: "no blocker" (the script's own wording). On GA.1 and server A's inventory, it returns the four "ÉGALE".

On GA.3 (2026-11-08; 24.04 archive `b4f53889…` against server B's inventory, 22.04 archive `3201d363…`
against server A's), it returns **7 blockers, the same on both series**:

| Case | Package | zcsplus | GA.3 |
|---|---|---|---|
| ÉGALE | `zimbra-mbox-admin-console-war` | `10.1.21.1787915255-1` | same version |
| ÉGALE | `zimbra-mbox-store-libs` | `10.1.21.1787927385-1` | same version |
| ÉGALE | `zimbra-mbox-webclient-war` | `10.1.21.1789476131-1` | same version |
| ÉGALE | `zimbra-timezone-data` | `4.0.0.1787913329-1` | same version |
| DESCEND | `zimbra-common-core-jar` | `10.1.21.1789534393-1` | `10.1.21.1788340199-1` |
| DESCEND | `zimbra-common-mbox-conf-attrs` | `10.1.21.1787920322-1` | `10.1.21.1786017500-1` |
| DESCEND | `zimbra-common-mbox-conf-msgs` | `10.1.21.1787920297-1` | `10.1.21.1787056674-1` |

(revisions followed by `.u22` or `.u24`.) The three "DESCEND" are new. GA.1 dated these packages at the time of its
build, whereas GA.3 dates them by the commit, since our series are applied with
`--committer-date-is-author-date`. Yet zcsplus built later commits. The suffix settles the "ÉGALE", but
not the "DESCEND": **the pin of P2 is therefore indispensable**, not just a safeguard. For the same
reason, an installation of our GA.1 does not move up to GA.3 by itself.

Rule written into the build on 2026-11-08 ([fabrication.md](fabrication.md), "Versions"): suffix set by
zm-build, `pkg-build.pl` and the third-party recipes, `n` in `sources/revision-zcsng`, test A8 of
`essais/archive.py`. It remains to validate it on a GA.4 build. `versions.py` is then expected to show the four
"ÉGALE" resolved and the three "DESCEND" still there: they pass only through the pin.

**P2. Our apt repository**, signed with our key (`outils/depot/zcs-ng-apt.asc`), with all the `zimbra-*` packages of
the target version, third-party ones included. To it is added a pin that makes our origin win over any other, even
towards a lower version. `fluid-ng-installer` writes it (function `apt_repository`):

```
# /etc/apt/preferences.d/fluid-ng
Package: zimbra-* fluid-ng-*
Pin: origin apt.eyona.com
Pin-Priority: 1001
```

A priority of 1000 or more lets apt go down in version. One is needed for the three "DESCEND" of
P1, and it is also the safeguard if a zcsplus repository came back into the sources. The installer sets the source and
the pin (`apt_repository`); on a zcsplus server, `prepare-upgrade` first sets aside zcsplus's source and key,
which an abandon puts back (§ 8).

**P3. The replacements tried**: `fluid-ng-2fa` on the FOSS VM (procedure in its document), `fluid-ng-eas` on a real
phone if the installation serves ActiveSync.

**P4. Adoption by `fluid-ng-installer`**: `upgrade` ends with `configure` (firewall, `zimbraMailTrustedIP`,
`zimbraVersionCheckInterval`, HSTS, modules), as for any GA upgrade.

**P5. `zimbra-attrs-schema`.** Our archive carries `1786017500` in it, zcsplus's `1787735198`. This number is
used only by `zmsetup`, which copies it into `zimbraLDAPSchemaVersion`; the schema itself is identical. `install.sh` runs
`zmsetup` during `upgrade`: the value goes down (round 1), with no effect on the schema. Our build should carry the
same number as the 10.1.21 it reconstructs.

## 4. What is kept, without conversion

| Data | Why nothing changes | Established or assumed |
|---|---|---|
| LDAP schema | `zimbra.schema`, `zimbra.ldif` and the global configuration and default COS LDIFs of `zimbra-ldap-patch` are identical to ours, except for the header line (`Version: 10.1.21_GA_4897; Type: NETWORK` against `10.1.21_GA_1; Type: FOSS`). `zimbra-attrs.xml` is identical | established |
| Accounts, COS, domains, global settings | no package touches the entries. `zmsetup`, in an upgrade, changes only settings (version, version reminder); the route changes the default client and `zimbraModernWebClientDisabled` (§ 6) | established in round 1: survey identical before and after (accounts, domains, aliases, lists, COS) |
| Two-factor authentication: secrets, backup codes, application passwords, trusted devices | same attributes, same formats in the Network extension and in Maldua | established by reading, survival not tried |
| MariaDB database | `zmupgrade.pm` has no migration after 117 (10.0.0), and no `upgrade10*` function. Our `versions-init.sql` carries `db.version` 118 and `index.version` 2. A Network 10.1.21 does not start on another database version | `db.version` 118 on the copy (round 1), to be read again on each server |
| Lucene index, blob store, volumes | format unchanged in 10.1, except for one point: zcsplus stores the documents' files outside the volume, under `/opt/zimbra/store-briefcase`, where our `zimbra-store` does not look for them; `upgrade` copies them into the volume, then erases `store-briefcase` (§ 6, "The zcsplus documents") | established for the documents on 2026-11-25, on the copy (`zmblobchk` before and after the route); the rest assumed, checked by the tests |
| `localconfig.xml`, certificates (`/opt/zimbra/ssl`, `conf/ca`), DKIM (in LDAP) | no package ships them | established for `localconfig` (written by `zmsetup`); to be confirmed with `dpkg -S` |
| Package files modified by hand | **rewritten** by our packages | to be surveyed before (`dpkg -V`, § 5), then carried over |
| FOSS zimlets | kept (deployed in LDAP and `zimlets-deployed`): their package carries them | assumed |
| Own zimlets, without a package | removed or kept according to `ORPHAN_ZIMLETS`, or the answer given to `prepare-upgrade` | written in the route, to be tried on the copy |
| zimbra's crontab | regenerated by no package; keeps the lines added by `zmpatchcrontab.sh` | to be compared before and after |

## 5. Survey, installation by installation (read-only)

Before deciding, on the server, as root. The outputs contain domain and account names: they stay
in the private runbook of the intervention, never in this repository.

```sh
dpkg-query -W -f='${Package} ${Version} ${db:Status-Abbrev}\n' 'zimbra-*' 'fluid-ng-*' 'nalp*' 'zcsplus-*' > inventaire.txt
dpkg -V $(dpkg-query -W -f='${Package}\n' 'zimbra-*')           # package files modified by hand
ls /etc/apt/sources.list.d/ ; apt-cache policy | grep -E 'zimbra|zcsplus'
su - zimbra -c 'zmzimletctl listZimlets'
su - zimbra -c 'zmprov -l sa "(zimbraTwoFactorAuthEnabled=TRUE)"' | wc -l
su - zimbra -c 'zmprov gac -v' | grep -iE 'TwoFactor|MobileSync|SMIME|clienttype|modern'
su - zimbra -c 'zmprov gcf zimbraSkinLogoURL zimbraLDAPSchemaVersion'
su - zimbra -c 'zmvolume -l' ; su - zimbra -c 'zmschedulebackup -q' 2>&1
su - zimbra -c 'mysql zimbra -e "select name, value from config where name in (\"db.version\",\"index.version\")"'
su - zimbra -c 'mysql zimbra -e "select count(*) from mobile_devices"'
crontab -u zimbra -l
ls /opt/zimbra/lib/ext /opt/zimbra/lib/ext-common
```

This survey says which Network functions are actually served (two-factor authentication, ActiveSync, S/MIME, HSM,
backup), and therefore what the decision has to cover.

## 6. Order of operations, by the installer

Always first on a copy of a real zcsplus VM, restored from its backup, never on production
(roadmap). On a production server, every command goes through the operating procedure: the maintainer's agreement,
runbook kept as the work goes.

`full-upgrade`, like the commands it chains, recognises a zcsplus server and follows its route. No separate command:
the route is only a series of extra steps in a GA upgrade, with the same closing, the same state,
the same resumption and the same rollback ([installeur.md](installeur.md), "Upgrading an installation"). With
`full-upgrade`, `ZCSPLUS_ADDONS` and `ORPHAN_ZIMLETS` are in the answers file before it is run: it does not ask
their questions. Steps 2 to 8 say what each command does, by either path.

1. **Survey** (§ 5) and the choices for this installation. In the answers file, `MODULES` gives the wanted
   modules: `fluid-ng-spell` so that Classic keeps a spell checker (otherwise `SPELL=no`), `fluid-ng-eas` according to D3
   (§ 9). `fluid-ng-2fa` is set up automatically as soon as an account is enrolled.
2. **`check`**: on a zcsplus server, a module of `MODULES` still absent is reported, not refused; `upgrade` sets it up.
   Each zcsplus module is reported on one line: removed by `upgrade` after confirmation, or refused, with the
   command ("The zcsplus modules", further down).
3. **`prepare-upgrade`**, Zimbra running, access still open:
   - it recognises zcsplus: Network packages installed, all in the route's list (the `zimbra-patch` and
     `zimbra-*-patch` fixes, the Modern UI and its `zimbra-zimlet-*` zimlets, `zimbra-zco`,
     `zimbra-extension-mail-recall`), or zcsplus modules alone (`zcsplus-*`), reported by name. It refuses
     any other Network package (`zimbra-network-*`, `nalp*`, or `zmbackupquery` present), an apt source other than
     `zcsplus*` that names zcsplus, and a held package (`hi`) that the upgrade would change, except our
     `zimbra-onlyoffice` in `+zcsng`: it reports it as held, and leaves the hold;
   - it adds to the removal the zcsplus modules it knows how to remove, and refuses the others ("The zcsplus
     modules", further down); then our `zimbra-onlyoffice` in `+zcsng`, then `zimbra-rabbitmq-server`
     and `zimbra-erlang`, each only if no other installed package depends on it; a kept package is reported, with
     the one that depends on it. These three packages do not, on their own, make a FOSS server a zcsplus server;
   - it accepts by name the two "DESCEND" of P1, `zimbra-common-mbox-conf-attrs` and `-msgs`;
   - it counts in the directory the accounts enrolled in two-factor authentication (`ldapsearch`, password on
     standard input). If there are any, two-factor authentication is expected: `upgrade` sets up `fluid-ng-2fa`, and
     `reopen` refuses as long as it is not loaded;
   - before any change, it keeps in the run's `systeme.tgz` the whole previous apt configuration
     (`sources.list`, `sources.list.d`, `preferences.d`, `keyrings`, `trusted.gpg.d`); a failing `tar` stops
     everything, nothing having been changed;
   - it sets aside zcsplus's apt source and key (`apt-zcsplus` directory of the run), sets ours and rereads
     the lists;
   - it simulates the removal: exactly the route's packages, nothing else, nothing installed. It reports those that have
     removal scripts, run with Zimbra stopped. Then it simulates the upgrade, where these removals are tolerated;
   - it checks that each module to set up has a candidate in our repository;
   - it reports, for each zcsplus documents directory, what `upgrade` will copy of it into the volume before erasing
     it, and refuses what the copy cannot settle ("The zcsplus documents", further down);
   - it reports as an ALERT the `zimbra-*` packages that no source carries, apart from what the route removes. They are kept
     as they are;
   - it refuses Zextras laid outside a package, and reports as an ALERT the `lib/ext` jars that no package owns,
     as well as a `zimbra-extension-*` that the route does not remove ("Zextras and jars without a package", further down);
   - before any change, right after the checks, it has the removal of the zcsplus modules confirmed, if there are
     any (`ZCSPLUS_ADDONS`, "The zcsplus modules"): a negative answer stops, nothing changed, and the zimlets
     are not asked about;
   - then it lists the deployed zimlets that no package carries,
     those of zcsplus marked "(from zcsplus)", and fixes what `upgrade` will do with them: `ORPHAN_ZIMLETS=remove` or
     `keep` (`retirer`, `garder`) decides in advance; empty, it asks at the terminal, no by default ("o", "oui",
     "y" or "yes" to remove; an unknown answer is asked again, three times at most), and refuses without a terminal.
     Without a zimlet that has no package, nothing is asked. The choice goes into the state (`ORPHAN_ZIMLETS_CHOICE`), with the list
     shown (`ORPHAN_ZIMLETS_LIST`), the only one it applies to. If it reads no zimlet from the directory,
     it reports it as an ALERT, and `upgrade` will remove no zimlet without a package, whatever `ORPHAN_ZIMLETS` says;
   - then, as always: closing, survey, backups, `zimbra.service` skipped at startup until
     `install.sh`, Zimbra stopped.

   No zcsplus package is removed at this stage, nor the hold lifted, nor the directory changed: the snapshot that follows
   still has all the zcsplus ones, but already the apt configuration of `prepare-upgrade`; the previous one is in
   `systeme.tgz`. A `prepare-upgrade` refused
   before the closing puts apt back as it was at once, like the abandon (§ 8).
4. **Snapshot**, cold, of the VM. This is the return point (§ 8). The machine that restarts from it keeps Zimbra stopped:
   `zimbra.service` is skipped there until `install.sh` ([installeur.md](installeur.md), "`zimbra.service` during the
   window").
5. **MariaDB, first part** of the migration from 10.1 to 11.4, as for any v1
   ([migration-mariadb-11.4.md](migration-mariadb-11.4.md)).
6. **`upgrade`**:
   1. With Zimbra stopped, the route's packages are removed in one apt transaction, simulated again just before
      (list, versions and files kept in the run's `zcsplus` directory). Before the simulation, the installed zcsplus
      modules are checked against those that `prepare-upgrade` had confirmed ("The zcsplus
      modules"): a discrepancy stops everything, nothing removed. Between the simulation and the removal: `onlyoffice` taken out of
      the server's `zimbraServiceInstalled` and `zimbraServiceEnabled`, slapd started alone
      for `zmprov`, then stopped, Zimbra checked as stopped (in an upgrade, `zmsetup` reads the server's services there, and
      the package that configures it goes away); the relay of `zimbra-onlyoffice` noted as gone with it; a
      zimbra `epmd` stopped (a `zmcontrol status` starts one per `rabbitmqctl`, even with Zimbra stopped, and it
      would survive the removal of Erlang), then no zimbra `epmd` or Erlang node (`beam.smp`) may remain, otherwise
      it is a failure, before any removal; the hold on `zimbra-onlyoffice` lifted, and put back if the removal fails.
      After the removal, the route's packages that dpkg keeps in "rc" (config-files) are purged, so that no
      package of the route remains known to dpkg when `install.sh` runs: `zimbra-onlyoffice`, through its `postrm`,
      stays there. The `zcsplus-*` are an exception: removed, not purged, they stay in "rc" ("The data", further
      down). The resumption redoes this purge. The two "DESCEND" are set to the archive's version with `dpkg -i`.
      The services are reread after `zmprov`, whatever its code: unreadable, or `onlyoffice` still there, it is a
      failure, before any removal. In the same slapd window, once the services are taken out, `zimbraDocumentServerHost`
      is emptied where it is set (global, server), without which `/service/home` would answer 400 to any read once
      `zimbra-onlyoffice` is gone: read back empty, otherwise it is a failure, before any removal; its previous value stays
      in the state (`REMOVED_ATTRS`), never put back, and `check`, `status` and `configure` report an ALERT if it is set again
      without `zimbra-onlyoffice`. Any failure of this step leaves `failed-removal`, `install.sh` not run. Rerunning
      `upgrade` replays it: the packages already gone are skipped, and nothing is put back in the directory. Otherwise,
      the snapshot. If the directory has already changed while `zimbra-onlyoffice` stays installed, the message says so, with
      these two ways forward. It also says so when the change comes from a previous run stopped on services reread
      empty: the services seen before `zmprov` are kept in the state (`SEEN_SERVICES`), and the resumption counts as
      taken out the one it finds absent since;
   2. our `zimbra-*` packages that are behind the repository are raised, then `install.sh` runs, and starts Zimbra. At once, behind
      the closing, the zcsplus documents' files are copied into the volume, overwriting nothing, then read back;
      what the volume holds identically is erased from `store-briefcase`, then the directory itself ("The
      zcsplus documents", further down);
   3. right after, `fluid-ng-2fa` is set up from the repository, then `fluid-ng-2fa-config install --ecarter-autre`:
      what remains of the Network extension is ruled out, mailboxd rerun, the extension probed. A failure stops mailboxd
      (`failed-2fa`).
      It cannot come before the first start. `fluid-ng-2fa` depends on the archive's `zimbra-store`, and
      `install.sh` starts mailboxd: without `STARTSERVERS=yes`, `zmsetup` would skip TLS, the JDK options, the
      zimlets and the restart. In between, a few minutes, mailboxd runs without a second factor. The closing
      then stays that of `prepare-upgrade`, "closed to everyone (port 25 included), except the loopback":
      `ADMIN_NETWORKS` comes in only at the very end of `upgrade` (`maintenance admin`), once two-factor
      authentication is checked and `status` has passed, so that in those minutes only the server itself can open
      a session with a password alone;
   4. a service installed and inactive before `install.sh`, active after, is made inactive again and stopped, according to the survey
      of `prepare-upgrade`. This holds for any upgrade;
   5. the GA pin, the upgrade of our packages, then the other modules to set up, from the repository; the purge of the
      obsolete packages;
   6. what zcsplus leaves behind, all written first in the run's `zcsplus` directory:
      - default client: `modern` becomes `advanced` on the classes of service and the accounts that carry it.
        The Modern UI is no longer there, and `login.jsp` would send every user to `/modern/` (404);
      - `zimbraModernWebClientDisabled=TRUE` globally, and on each domain that sets it to `FALSE`;
      - `zmzimletctl undeploy` of the zimlets left deployed whose package the route removed (16 in round 1). The
        zimlets without a package in `prepare-upgrade`'s list follow its choice: removed with `remove`, kept
        and reported with `keep`. Another one, found without a package after `install.sh`, is kept and reported as an ALERT, outside the
        choice made. Replayed, the cleaning rereads the directory and finds nothing to remove;
      - the zimlets read back: `zmprov fc zimlet` if a zimlet was removed, then `zmzimletctl -l listZimlets`. A
        `com_zextras_*` without a package, or a zimlet that the route removes, still deployed, is an ALERT. The zimlets
        that the classes of service name (`zimbraZimletAvailableZimlets`) without their being deployed are reported, by
        name and number of classes; the route does not change the classes;
      - the empty directories of `lib/ext` are removed; the files of `lib/ext-common` that no package owns
        (`bcmail-jdk15on-1.64.jar`, `saaj-impl-1.5.1.jar`) are set aside in the run;
      - once `zimbra-onlyoffice` is absent, whether the route removed it or the administrator before it (after the
        refusal of a module not read), its database and its directory are reported:
        - the `onlyoffice` database stays in Zimbra's MariaDB. Ours held only the state of the
          conversions, and `fluid-ng-office-ds` does not use it. The route removes no database; it says so, with the
          command to do it by hand, with Zimbra started:
          `su - zimbra -c "/opt/zimbra/bin/mysql -e 'DROP DATABASE onlyoffice'"`. After the zcsplus
          `zimbra-onlyoffice`, the line names it "(zcsplus's)"; after a removal done before the route, it says
          only that it is not installed. In both cases, it says nothing of what the database held. In
          MariaDB, a row of zimbra's privileges on `onlyoffice` stays in `mysql.db`, which a `DROP DATABASE` does not
          remove, and is not reported;
        - `/opt/zimbra/onlyoffice` stays, with no package owning any of its files: on the copy of § 10, the route
          run (2026-11-22), 875 files, 250 MiB, mostly `documentserver/fonts` (165 MiB) and
          `documentserver/sdkjs` (85 MiB). The line gives the number of files, and the two parts to treat
          as data: `documentserver/server/Common/config/local.json` (0640 root:zimbra), where the package
          writes the JWT secret and the database password, and `documentserver/App_Data/cache`, the Document Server's
          cache, which may hold the content of opened documents. The route removes none of it:
          the administrator decides what to do with it;
      - the removed zcsplus modules are reported again in the final checks, their data left on disk;
        the `zcsplus-*` left in "rc" too, with what `dpkg --purge` would do with them ("The zcsplus modules");
      - the `lib/ext` jars that no package owns, those that a removed module's scripts may have left, are
        reported again as an ALERT in the final checks: the v1 mailboxd has just loaded them. The route does not remove
        them ("Zextras and jars without a package");

      The entries go to `zmprov` by their `zimbraId`: no account or domain name is written or displayed;
   7. `configure`: settings, firewall, modules, and a single restart of mailboxd for all of it. Then, as at an
      installation, the second factor required of every administrator and the locking on its codes alone
      ([installeur.md](installeur.md), "Second factor for administrators"), with `fluid-ng-2fa` only: set up and
      loaded at step 3, it is in place before this restart. Without it (no account enrolled, and absent from
      `MODULES`), nothing is enforced, and `check`, `configure` and `status` report it as an ALERT, without refusal:
      "ALERT administrators: second factor not enforced, fluid-ng-2fa absent (without it, nobody can enrol one)". Before `upgrade`, when accounts are enrolled under the Network extension, `check` and `status` complete
      the ALERT: `upgrade` sets up `fluid-ng-2fa` right after `install.sh`, and `configure` then enforces it
      ([installeur.md](installeur.md), same section). An administrator without an enrolled second factor enrolls it at
      the next login, through the webmail;
      `OPEN_CONSOLE` stays at `no` until then ("Enroll, then open"). Then the check of two-factor authentication,
      the survey compared with the one from before, `status`.
7. **MariaDB, second part**, then **tests** (§ 7), from `ADMIN_NETWORKS`.
8. **`reopen`**, or return to the snapshot. The relay of `zimbra-onlyoffice`, stopped by `prepare-upgrade`, is
   gone with its package: `reopen` says so, without an ALERT, as long as no unit of that name has come back. Abandoning
   with `reopen` before `upgrade` first puts apt back as it was before `prepare-upgrade`, then restarts zcsplus as it is,
   with its own two-factor authentication and its OnlyOffice (§ 8).

What remains by hand: the survey and the decisions; the reading of the other orphans, outside `lib/ext-common`
(`libexec/zcsplus-letsencrypt`, what remains in `lib/patches/` and `zimlets-network/`), each read before being
removed:

```sh
find /opt/zimbra/lib /opt/zimbra/bin /opt/zimbra/libexec /opt/zimbra/common/lib/jylibs /opt/zimbra/jetty_base/webapps \
  \( -type f -o -type l \) | sort > /root/migration-fichiers
dpkg -L $(dpkg-query -W -f='${Package}\n' 'zimbra-*' 'fluid-ng-*') 2>/dev/null | sort -u > /root/migration-possedes
comm -23 /root/migration-fichiers /root/migration-possedes
```

To these are added the lines of `zmpatchcrontab.sh`, to be removed from the ZIMBRASTART…ZIMBRAEND block of zimbra's crontab.
`zimbraSkinLogoURL` goes back by itself to its FOSS value: the upgrade rewrites it (round 1).

### The zcsplus modules

zcsplus has its own modules, outside the FOSS: the `zcsplus-*` packages from its source (`zcsplus-backuprestore`,
`zcsplus-ews`, `zcsplus-nextcloud`, absent from the two servers of § 1), and its own `zimbra-onlyoffice`, which is
not our `+zcsng`. A single `zcsplus-*` is enough to make a FOSS server a zcsplus server: `prepare-upgrade` then says
by which package it recognised it. The zcsplus `zimbra-onlyoffice` counts only on a server already recognised;
elsewhere, it is refused like any `zimbra-*` that the installer does not know how to upgrade.

**Before the route.** A module that is in use (backups, storage) keeps data that
Fluid-NG will not read. Take it out first, with the module's own tools, while zcsplus is running. The route does not
read it, and does not erase it.

**What the route removes.** Only the modules read, each for its version and its removal scripts. This is the
installer's `ZCSPLUS_ADDONS_REVIEWED` list, one entry per package:
- the form is `package/version/sha256 of the prerm/sha256 of the postrm`, with "-" for an absent script;
- the fingerprint is that of the text given by `dpkg-query --control-show`;
- "/" separates, because a Debian version may carry ":", through its epoch;
- the `preinst` is read, not fingerprinted: it does not run at removal or at purge.

A reading rules out a module if a script needs Zimbra (the removal is done with Zimbra stopped), erases
data, or would run its purge branch at removal. For the zcsplus `zimbra-onlyoffice`, which the route purges, the
`postrm`'s purge branch is read too, with the same stopping cases. Each reading is recorded at the end of this
section. The list is empty for now: the route therefore refuses every zcsplus module, with the command.

**The confirmation.** `check` says one line per module: "removed by upgrade after confirmation (ZCSPLUS_ADDONS)",
or the refusal. `prepare-upgrade` says what `upgrade` will remove, and how: Zimbra stopped, `apt-get remove`, then
`dpkg --purge` for `zimbra-onlyoffice`, and what goes with it in the directory. Then, before the zimlets without a
package, it has it confirmed:
- `ZCSPLUS_ADDONS=remove` (or `retirer`) confirms it in advance;
- empty, it asks at the terminal, no by default, with the same answers as for the zimlets. Without a terminal, it
  refuses. "n" refuses too, nothing changed: the route keeps no zcsplus module, there is no `keep`.

The confirmed list goes into the state (`ZCSPLUS_ADDONS_LIST`). Just before the removal, `upgrade` checks each installed
module against it, and against the installer's list, which may have been replaced in the meantime. A module that has appeared,
changed (version or removal scripts), held, or that is no longer among those read stops everything, nothing removed
(`failed-removal`).

**The data.** A `zcsplus-*` is removed, not purged: `apt-get remove` removes only the package's files,
and its data stay on disk, like the files its scripts laid outside the package. It stays in "rc",
with no effect on Zimbra. The end of `upgrade` says so again.
`dpkg --purge` would make dpkg forget it, but would run a branch of its `postrm` that the route has not judged.

**The zcsplus `zimbra-onlyoffice`.** It is removed then purged, with Zimbra stopped: a package left in configuration
only ("rc") is purged before the upgrade ([installeur.md](installeur.md), "Steps"). As
for ours, `upgrade` empties `zimbraDocumentServerHost` where it is set, and takes the service out of the directory: the
question says so, and the confirmation covers it. Its `onlyoffice` database stays. What takes over document editing
depends on `OFFICE`, and the line says it, for our `+zcsng` too:
- `local`: `fluid-ng-office-ds` replaces it;
- `distant`: editing goes through `OFFICE_URL` (`fluid-ng-office`);
- empty: the server no longer has document editing.

**A refused module.** The line says why: scripts not read for this version, or different from those read. It gives
what to do by hand, with Zimbra running, after a snapshot, then rerun `prepare-upgrade`:
- a `zcsplus-*`: `apt-get remove`, not purge. `apt-get remove` removes only the package's files, and its
  scripts have not been read here;
- the zcsplus `zimbra-onlyoffice`, in this order:
  1. as zimbra, what the route would have done in the directory:
     `zmprov -l ms <serveur> -zimbraServiceInstalled onlyoffice -zimbraServiceEnabled onlyoffice`, then
     `zmprov -l mcf zimbraDocumentServerHost ''` and `zmprov -l ms <serveur> zimbraDocumentServerHost ''`, then
     `zmprov fc config` and `zmprov fc server`. Without this, `zmsetup` would reread the service, and `/service/home`
     would answer 400;
  2. as zimbra still, `zmonlyofficectl stop`: the Document Server stopped by its own control script, outside the
     directory already, before its files go away;
  3. as root, `apt-get remove zimbra-onlyoffice`, then `dpkg --purge zimbra-onlyoffice`. Its scripts have not been
     read here, and nothing is promised of its data.

A `zimbra-onlyoffice` left in "rc" outside the route, zcsplus's or not, is refused too, with
`dpkg --purge` ([installeur.md](installeur.md), "Steps").

**Zextras and jars without a package.** Zextras laid by its own installer, outside a package, is recognised by a jar
in `lib/ext/zextras`, or by a deployed `com_zextras_*` zimlet whose zip no package owns (under `zimlets` or
`zimlets-network`). apt has nothing to remove: `prepare-upgrade` refuses, on the route as on a simple upgrade.
The message says to remove it beforehand, with Zimbra running, after a snapshot, with the tool that laid it. This tool is not
read here, and nothing is promised of its data. Any other `lib/ext` jar that no package owns is an
ALERT, not a refusal: the v1 mailboxd would load it. The `fluid-ng-*` directories are excluded from it, since the link
laid by `fluid-ng-2fa-config` has no package. `prepare-upgrade` says so, and the final checks of `upgrade` say it
again: a removed module leaves what its scripts laid outside its package. A
`zm-ssdb-ephemeral-store-*.jar` of `com_zimbra_ssdb_ephemeral_store` is reported by `prepare-upgrade` on an
information line, without an ALERT: `zimbra-core` replaces it at the upgrade. Still there at the end of `upgrade`, it would be
an ALERT like the others. A `zimbra-extension-*` that neither the route nor the archive takes is reported as an ALERT
too: it stays installed, with its extension.

**The readings.** Each one goes in here in a separate commit, with the package, the version, what its `prerm` and its
`postrm` do (and its purge branch for `zimbra-onlyoffice`), and its verdict.

- **`zcsplus-zextras-suite` 3.20.0.1717405300-1.u22** (survey of a zcsplus server, 2026-11-23): **ruled out**, the refusal
  of `check` stays. Its `prerm` removes the `com_zextras_client` and `com_zextras_zextras` zimlets
  (`zmzimletctl -l undeploy`, then `zmprov fc zimlet`). It needs mailboxd running (`zmmailboxdctl status`). The
  package has no `postrm`. The route removes the modules with Zimbra stopped: this package could enter the list
  only if it removed it with Zimbra running, in a separate step, before the stop. Meanwhile, it is removed by hand,
  with Zimbra running, after a snapshot and before `prepare-upgrade`, as the refusal message says. The
  `com_zextras_*` zimlets that would remain in the directory without a package are refused by `prepare-upgrade` (above).

### The zcsplus documents

**What zcsplus does.** Its `zimbrastore.jar` (package `zimbra-common-core-jar`) stores the file of each revision of a
document (briefcase, and what OnlyOffice saves there) outside the volume: at the path the volume gives, with
`zimbra_store_directory` (`/opt/zimbra/store`) replaced by `/opt/zimbra/store-briefcase`. The name is written in the
code, not in a setting; the `postinst` of its `zimbra-store` creates the directory (zimbra, 0750). Its `zmblobchk` reads
both. The messages stay in the volume. A volume whose path starts with `zimbra_store_directory`
(`/opt/zimbra/store2`) would likewise have its documents in `/opt/zimbra/store-briefcase2`.

**After the route, without a copy.** Our `zimbra-store` looks only in the volume: an opened zcsplus document
answers 500, and `zmblobchk` counts each of its revisions as missing its file. On the copy (2026-11-25): no missing file before
the route, 28 after, the 28 files of `store-briefcase`.

**What the route does.** For each `/opt/zimbra/store-briefcase*` directory, the volume whose documents it holds
is `zimbra_store_directory` followed by the rest of its name: `store-briefcase2` for `/opt/zimbra/store2`. A
`store-briefcase.orig` left by hand relates likewise to `/opt/zimbra/store.orig`: absent, the route is
refused; move it out of the name beforehand (`/opt/zimbra/orig-store-briefcase`, for example).
- `prepare-upgrade` says the number of files, those to copy and their size, those already in the volume, identical,
  and the directories to create. It refuses, nothing changed, with what to do:
  - a file already in the volume but different, of another type, or a link;
  - `store-briefcase` as a link, a link inside it, or `store-briefcase` and the volume merged, or one inside the other;
  - an entry of `store-briefcase` that is not zimbra:zimbra, or a volume directory where the copy goes, the
    volume included, that is not: `rsync`, as root, carries the owner of each directory over to the one where it
    arrives;
  - a missing volume, an unreadable `zimbra_store_directory`, `rsync` missing when there is something to copy;
  - the space: the size to copy, summed by filesystem, with the packages' 4096 MB on the one
    of `/opt/zimbra`.

  `zimbra_store_directory` and the volume may be links to a directory. An entry of the name that is not
  a directory is reported, and left;
- `upgrade`, right after `install.sh` (and the second part of MariaDB), Zimbra started behind the closing, before the
  second factor: the space, read again, then the copy, by the command below, under `umask 027`, its output in
  `documents-zcsplus.log` of the run. Then everything is read back: each file in the volume, the same bytes; otherwise
  it is a failure (`failed-check`), nothing is erased, and rerunning `upgrade` resumes the copy, nothing being overwritten;
- then the erasure (§ 9): each file of `store-briefcase` that the volume holds at the same path, with the same
  bytes (`cmp`), is erased, never the volume's own file (the same inode); then the empty directories, then
  `store-briefcase` itself. One line per file in the log ("erased", "kept"). The final checks
  say the number of files, those copied by this run, those erased, and the directory gone. A kept file
  leaves `store-briefcase` in place, reported as an ALERT with the count. Rerunning `upgrade` resumes an interrupted
  erasure. The erasure cannot be undone: the rollback is the cold snapshot (§ 8).

Off the route, `prepare-upgrade` and `upgrade` only report a `store-briefcase*` that has stayed, with its number of
files, copying and erasing nothing: a file absent from the volume may then be that of a document erased since
the route, which a copy would bring back.

**By hand**, on a server that went through the route of an earlier GA (up to GA 111), as root. First
`su - zimbra -c 'zmblobchk start'` (with the size check, all mailboxes, Zimbra started), then the dry-run command
(`rsync -n …`), then:

```sh
rsync -a --no-perms --omit-dir-times --ignore-existing --itemize-changes /opt/zimbra/store-briefcase/ /opt/zimbra/store/
```

`--ignore-existing` touches no file already there. `--no-perms` and `--omit-dir-times` leave the mode and the date
of the volume's directories: a plain `rsync -a` would carry those of `store-briefcase` (0750, its date) onto
`/opt/zimbra/store` and its subdirectories. The owner, however, is carried: all of `store-briefcase` must be
zimbra:zimbra, and the volume's directories where it goes take its owner. The output has only `>f+++++++++` lines
(a new file), and `cd+++++++++` for a created directory. Then `zmblobchk start` again: no new missing file,
and those of `store-briefcase` gone. On the copy, after the route (2026-11-25): 28 `>f` lines, no other; no
mode or owner changed; only the 10 directories that received a file changed date; `zmblobchk` with no
missing file; the document read through REST, 200.

For `store-briefcase2`, or any `store-briefcase<suffix>`, the volume is `zimbra_store_directory<suffix>`
(`/opt/zimbra/store2`): both names change, here and further down.

Then the erasure, once `zmblobchk` shows no missing file and documents have been opened, by the same comparison as the route.
First what differs from the volume, or is missing from it, one file per line; nothing comes out when everything is there, identical:

```sh
cd /opt/zimbra/store-briefcase && find . -type f -exec bash -c 'for f; do cmp -s -- "$f" "/opt/zimbra/store/$f" || echo "$f"; done' _ {} +
```

If nothing came out, the erasure of what the volume holds identically, then of the empty directories, then of the
directory; `rmdir` says what would remain:

```sh
cd /opt/zimbra/store-briefcase && find . -type f -exec bash -c 'for f; do [ -f "/opt/zimbra/store/$f" ] && [ ! -L "/opt/zimbra/store/$f" ] && [ ! "$f" -ef "/opt/zimbra/store/$f" ] && cmp -s -- "$f" "/opt/zimbra/store/$f" && rm -- "$f"; done; true' _ {} + && find . -mindepth 1 -type d -empty -delete
cd / && rmdir /opt/zimbra/store-briefcase
```

## 7. Tests

On the copy first, then at each real migration before reopening.

- **Packages**: `versions.py` with no blocker before (the two "DESCEND" accepted separately), no zcsplus or Zimbra
  origin any more after (`apt-cache policy`); the other orphans (§ 6) read one by one; no Network extension or
  zimlet.
- **Traces**: no more `zcsplus` in `/opt/zimbra/conf`, in the WARs' messages, or in
  `zimbraSkinLogoURL`.
- **Fluid-NG suites**: `essais/serveur.py` (all groups), `essais/exterieur.py` from another machine, then
  `serveur.py --marqueurs`. Then `zmfixperms -extended`, and the `securite` group again. F12 logs in to the
  webmail like a browser, with an account of the default class of service: a class left on `modern`
  shows there (`/modern/`, 404). All the classes left on `modern` are counted, as an ALERT. AV1 to AV3 are
  skipped, each according to what it asks for, when the server's `zimbraServiceEnabled` lacks `amavis`, `antivirus` or
  `antispam`, even if the packages are installed: it is its configuration, not a defect of the migration
  ([fabrication.md](fabrication.md), "The tests").
- **Data**, counted by `prepare-upgrade` and by `upgrade` (the survey): number of accounts, aliases, lists
  and domains; number of LDAP entries; `db.version`. No discrepancy expected. By hand: quotas used per mailbox
  (`zmprov gqu`).
- **Two-factor authentication**: a test account enrolled **before** the migration logs in with its app, an unused
  backup code, an application password over IMAP, and from a trusted device.
- **Functions**: Classic webmail and front, administration console, authenticated IMAP, POP and SMTP, sending and
  receiving, shares, calendar, Document Server, ActiveSync with a test phone when `fluid-ng-eas` is
  set up.
- **Logs**: `mailbox.log`, `zmmailboxd.out`, `nginx.log` with no Network-class error or missing-zimlet error.
- **Documents**: `zmblobchk start` (with the size check, all mailboxes) before `prepare-upgrade` and after
  `upgrade`: no new missing file, and `store-briefcase` gone. Then a zcsplus document opened, and a zcsplus
  OnlyOffice document that went through the route, opened after ("The zcsplus documents").

## 8. Rollback

The cold snapshot taken after `prepare-upgrade` (§ 6, step 4) is **the only complete rollback**. No rollback
through apt is possible: the 10.1.0 base packages are in no repository, and zcsplus's must no longer be
in the sources.

- Before `upgrade`, no zcsplus package is removed: `reopen` abandons. It first puts apt back as it was before
  `prepare-upgrade`, from the run's `systeme.tgz`, of which only `etc/apt` is extracted, into a separate directory,
  never onto `/`. It removes what `prepare-upgrade` laid and `systeme.tgz` does not have
  (`sources.list.d/fluid-ng.sources`, `preferences.d/fluid-ng`, the key `keyrings/fluid-ng-apt.asc` or
  `zimbra-apt.asc`, the first three also under their `zcs-ng` names of before GA 152,
  `preferences.d/00-fluid-ng-above`), puts back each file from before that is absent or different (zcsplus's source and key,
  Zimbra's sources and key that `zcsngConfigureApt` had removed), rereads the lists
  (`apt-update-abandon.log`), then checks: each file from before in its place, none extra. One line says what
  is put back and removed; a discrepancy, an ALERT that says what to do by hand. Zimbra starts in all cases, and
  zcsplus restarts as it is. A `reopen` that then fails (services stopped) keeps the state: the next one replays
  the putting back without undoing anything; after a return to the snapshot,
  it is still `reopen` that does it, the snapshot having the apt of `prepare-upgrade`. Left in place, our source
  and our 1001 pin would make a manual `apt-get upgrade` take our packages.
- Up to `reopen`, going back to the snapshot loses nothing: Zimbra was stopped then closed to the outside, and the incoming
  mail waits at the senders. It stays stopped at the start that follows, `zimbra.service` being
  skipped there, and the abandon by `reopen` gives it back to the startup before `zmcontrol start`.
- After the reopening, going back to the snapshot loses everything that has arrived since. We then fix forward; we
  go back only for a fault that threatens the data, knowing the loss.
- The snapshot is kept until the end of the observation period decided by the maintainer.
- `fluid-ng-2fa-config remove` does not put the Network extension back; a jar ruled out by `--ecarter-autre` stays in
  `/var/lib/fluid-ng-2fa/ecartes/`.

## 9. Decisions of the maintainer

- **Modern UI**: settled on 2026-11-23: removal. It is proprietary and leaves with the migration. Users
  move to the front, the default webmail, or to the FOSS Classic client. We do not wait for the front to
  migrate.
- **Network functions without a replacement** (ZCO, S/MIME, SAML, message recall, delegated administration,
  archiving, automatic HSM): settled on 2026-11-23: removal. They are proprietary and leave with the
  migration. The survey of § 5 still says, installation by installation, which ones are served.
- **ActiveSync**: settled on 2026-11-23: replaced by `fluid-ng-eas`, set up with the migration. `MODULES`
  carries it.
- **`zimbra-onlyoffice` in `fluidng<n>`, `zimbra-erlang`, `zimbra-rabbitmq-server`**: settled on 2026-11-21:
  removal. The route removes them in its apt transaction, Erlang and RabbitMQ only if nothing else depends on them
  (§ 2, § 6); the `onlyoffice` database, zimbra's privileges row on it and `/opt/zimbra/onlyoffice` stay. The
  route removes none of it, and the administrator decides (§ 6, step 6).
- **Zimlets without a package outside the route** (a Classic zimlet on the copy, in the default class of
  service): settled on 2026-11-21: removal, with confirmation, or decided in advance by `ORPHAN_ZIMLETS` (§ 6,
  step 3).
- **zcsplus documents**: settled on 2026-11-25: on the route, `upgrade` erases `store-briefcase` after the copy,
  file by file, what the volume holds identically, then the directory. Off the route, nothing is erased
  (§ 6, "The zcsplus documents").
- **Prerequisite of batch 1**: the survival test of a Network enrollment. `fluid-ng-2fa` goes into v1 (the maintainer,
  2026-11-12). Done in rounds 2, 3 and 3b (§ 10).

## 10. Established, assumed, still to do

Established on 2026-11-08, by reading the packages, the sources and the inventories:
- the inventory of the three origins, and the versions of each installed zcsplus package;
- the four versions equal between zcsplus and our GA.1, and the reason for them;
- on GA.3, the same four equal versions, plus three versions lower than zcsplus's, which only the
  pin gets past;
- the LDAP schema and `zimbra-attrs.xml` identical;
- the scripts of `zimbra-patch`, `-ldap-patch`, `-mta-patch`, `-proxy-patch`, `-onlyoffice-patch` and of the zimlets;
  the `mail-recall` extension, Network;
- the Network extensions specific to the NETWORK block of `zimbra-store.sh`;
- the absence of any Zimbra upgrade step between 10.0 and 10.1.21.

Established in round 1 (2026-11-21, isolated copy of a production server, GA 108, zcsplus steps by hand):
- `db.version` 118, and a survey identical before and after;
- the removal in one apt transaction: 24 packages, nothing else;
- the two "DESCEND" that remain on GA 108;
- the orphans of `lib/ext-common`, the empty directories of `lib/ext`, the 16 zimlets left deployed without a package,
  the default client `modern` of the classes of service.

Established in rounds 2 to 4a (2026-11-21 and 2026-11-22, the same copy, the installer's route from a snapshot
from before the route; no step by hand in rounds 2, 3b and 4a):
- `onlyoffice` present in the server's `zimbraServiceInstalled` and `zimbraServiceEnabled`, and taken out by `zmprov -l`,
  slapd started alone (round 3). `zimbra-onlyoffice`, left in "rc" after the removal, is purged before `install.sh`
  (round 3b);
- the 17 `com_zimbra_*` zimlets of `/opt/zimbra/zimlets` belong to `zimbra-store` (`dpkg -S`, round 3): the
  list of zimlets without a package therefore names only those of zcsplus and those of the administrator;
- the survival of two-factor authentication enrollments: a test account enrolled under the Network extension before the
  move is read by `fluid-ng-2fa` after, for the secret, the backup codes and the application passwords
  (rounds 2, 3 and 3b);
- the machine's start in the window, from a cold snapshot: `zimbra.service` skipped by the installer's drop-in,
  Zimbra stopped, the closing held; then `upgrade` passes, and the unit active at the end (round 4a).

Found on 2026-11-25: the zcsplus documents' files outside the volume, under `/opt/zimbra/store-briefcase`, with no
file for our `zimbra-store` after the route (§ 4; § 6, "The zcsplus documents"). The copy by the manual
command is tried on the copy, after the route; that of `upgrade`, with the erasure, is still to be tried on the
copy.

Found, and left in place by the route: `/opt/zimbra/onlyoffice` (875 files, 250 MiB) and the `onlyoffice` database,
with zimbra's privileges row on it (§ 6, step 6).

Still assumed:
- the complete list of the other orphans: the rounds saw `lib/ext`, `lib/ext-common`, the zimlets and
  `/opt/zimbra/onlyoffice`, without looking further;
- dpkg that does remove all the Network files of the base packages (normal dpkg behaviour, but their file
  lists have not been read).

To do: a new round from the snapshot from before the route, with the fixes found in round 4 (local office,
round done with a setting made by hand that does not count as validation), then a production server with the maintainer's agreement. For
the zcsplus modules (§ 6, "The zcsplus modules"): their readings, one by one, then the route with one module
read. These steps are tried only in a container, with test packages, and the copy has no module.
