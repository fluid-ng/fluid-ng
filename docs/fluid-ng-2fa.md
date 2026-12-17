# fluid-ng-2fa

Fluid-NG two-factor authentication on Zimbra FOSS: Maldua's (BTACTIC) free mailboxd extension, built with our
patches, which takes the place of the Network Edition extension when a server moves to FOSS. The package, the tree
and the command are all named `fluid-ng-2fa`. The README of the installed package still points to this page under its old name, `zcs-ng-2fa.md`.

A mailboxd extension is written in Java: the code must run inside mailboxd, which registers the two-factor
authentication factory (`TwoFactorAuth.setFactory`) and its SOAP requests. This is the only case where Java is
allowed. We do not write it: we build Maldua's extension, with our patches. The package source ships with the
package, under `usr/share/doc/fluid-ng-2fa/source/`.

## Source and license

| Item | Value |
|---|---|
| Repository | `https://github.com/maldua-suite/zimbra-maldua-2fa` |
| Version | tag `v0.9.5` (object `78154e39…`, unsigned), commit `b4b882a8d4ce44ff8d4168d5f33954fbc66448c8` of 2025-05-14, tree `7b5f7e9c…` |
| Pinned source | `git archive` of the commit, paths `extension`, `README.md`, `VERSION`: SHA-256 `25b1ffcb…07b49b1` |
| Extension license | GPL-2 only ("version 2 of the License"), in the header of every Java file and in the README; copyright BTACTIC 2023 and Zimbra 2008-2014 |
| Admin zimlet, QR module | GPL-2 or later; `qrcode.js` under MIT. Neither is shipped |

Maldua's repository has no `LICENSE` file: the license is read from the headers, checked one by one. The package
ships the corresponding source (the pinned tarball and our patches, under `/usr/share/doc/fluid-ng-2fa/source/`):
the package itself complies with the GPL-2, without depending on GitHub being available.

## Build

The jar is built as follows:

1. Maldua's tag points to the pinned commit, and the archive of that commit has the pinned hash;
2. our patches are applied, each pinned by its SHA-256;
3. the classpath jars come from the 10.1.21 archive, each checked against its hash;
4. compilation runs in an `eclipse-temurin` image (JDK 17) pinned by digest, **with no network**, with
   `-proc:none` (no annotation processor from the classpath runs), `-implicit:none` and `--release 17`,
   files and classpath sorted;
5. the jar is assembled with its manifest first, its entries sorted and uncompressed, dated to the commit: it
   depends only on the classes;
6. the `.deb` gets a JSON report and a CycloneDX SBOM.

Two builds give the same bytes. The package source ships with the package, under
`usr/share/doc/fluid-ng-2fa/source/`: Maldua's tarball and our patches.

**The classpath.** No jar is shipped: on the server, they are those of Zimbra 10.1.21. Their versions are therefore
not ours to choose. The jar compiles with only the jars from which a class is read, and gives the same classes
with all the jars in `/opt/zimbra/lib/jars`.

## What the package does

| Item | Choice |
|---|---|
| Package | `fluid-ng-2fa_<version>_all.deb`: one jar, hence `all`, for Ubuntu 22.04 and 24.04 |
| Dependency | `zimbra-store (>= 10.1.21~), zimbra-store (<< 10.1.22~)`: the jar is compiled against 10.1.21. A newer base shows up as a removal in the `prepare-upgrade` simulation, before any shutdown, instead of a jar that no longer loads. And `zimbra-common-core-jar` at the version that carries the code lockout policy. |
| Jar | `/usr/lib/fluid-ng-2fa/zetatwofactorauth.jar`, root, 0644 |
| Visible to mailboxd | `/opt/zimbra/lib/ext/fluid-ng-2fa/zetatwofactorauth.jar`, a **link** to the jar, created by `fluid-ng-2fa-config install` |
| Command | `/usr/sbin/fluid-ng-2fa-config install\|status\|remove` |
| Configuration | `/etc/fluid-ng-2fa/fluid-ng-2fa.conf`: the probe's admin port, nothing else |
| State | `/var/lib/fluid-ng-2fa/ecartes/` (root, 0700): the extensions set aside, kept even on purge |
| Access | `zimbraFeatureTwoFactorAuthAvailable` on the account or its class of service; `zimbraFeatureTwoFactorAuthRequired` to enforce it |
| Lockout | `zimbraTwoFactorAuthLockoutMaxFailures` (10 by default) counts wrong codes, only with `zimbraPasswordLockoutEnabled` set to TRUE; the installer sets both on every administrator |
| Not shipped | the admin zimlet, the QR module, `zetatotp` |

### Why a link, and who writes it

mailboxd loads each subdirectory of `/opt/zimbra/lib/ext` into its own class loader, and reads
`Zimbra-Extension-Class` from the jars' manifest there. The loader follows links.

`zmfixperms -extended` gives the whole of `/opt/zimbra/lib` back to the `zimbra` user, hence all the `lib/ext`
directories: a jar placed there would become replaceable by `zimbra`. The jar therefore lives in
`/usr/lib/fluid-ng-2fa`, owned by root, out of reach of `zmfixperms`; `lib/ext` receives only a link, and
`chown -R` does not follow links.

Root writes into `lib/ext` only if the whole chain `/opt`, `/opt/zimbra`, `/opt/zimbra/lib`, `/opt/zimbra/lib/ext`
is owned by root, with no links and no group or other write permission. Otherwise (after an `-extended`), `zimbra`
creates or removes the link: it already owns that directory. Root never runs `chmod` or `chown` under
`/opt/zimbra`.

The `lib/ext/fluid-ng-2fa` directory contains only the link: any file found there would enter the extension's class
loader, and `install` removes it.

## Putting it into service

The `.deb` is installed with Zimbra stopped, and a first installation activates nothing. The installer then calls,
after `zmsetup`:

```sh
/usr/sbin/fluid-ng-2fa-config install [--sans-redemarrage] [--ecarter-autre] [--port-admin N]
```

Then, to offer two-factor authentication to the accounts of a class of service:

```sh
zmprov mc default zimbraFeatureTwoFactorAuthAvailable TRUE
```

`install` creates the link, restarts mailboxd as `zimbra` (bounded to 600 s) and waits for the extension to answer
(180 s). The probe sends, without credentials, an admin request that only a two-factor authentication extension
registers (`GetClearTwoFactorAuthDataStatusRequest`) to `https://127.0.0.1:7071/service/admin/soap`:
`AUTH_REQUIRED` means loaded, `UNKNOWN_DOCUMENT` means absent. The FOSS core registers none of the two-factor
authentication requests. The probe runs as `nobody`, bounded, without `.curlrc`.

The mailboxd restart cuts off the webmail and SOAP for one to two minutes. With `--sans-redemarrage`, or with
mailboxd stopped, `install` creates the link and stops: the extension takes effect at the next start.

**Nothing changes, nothing is restarted.** After each successful restart, `install` stores the SHA-256 hash of the
loaded jar in `/var/lib/fluid-ng-2fa/chargee` (root, 0600). A later `install` restarts mailboxd only if something
changes: the link was not in place, another extension was set aside, the jar is no longer the loaded one, or the
probe does not see the extension. Otherwise it says "déjà actif : même jar, extension chargée, mailboxd non
relancé" (already active: same jar, extension loaded, mailboxd not restarted). This is what lets the installer
replay each module's install at every `configure` without cutting off the webmail. `remove`, a failed load and the
purge forget the hash.

A package update restarts an active module whose jar changes; reinstalling the same jar restarts nothing.
The link is authoritative: a module that was removed does not come back.

| Code | `install` | `remove` | `status` |
|---|---|---|---|
| 0 | Done | Done | Link in place, no other extension, loaded, `coeur` other than `non` |
| 1 | Failed | Link not removed, or restart failed | Partial state, or `coeur=non` (except extension absent: 3) |
| 2 | Usage, or value refused | Usage | |
| 3 | Prerequisite missing | | Absent |
| 4 | Another two-factor authentication extension is present | | |
| 5 | Restarted without loading the extension: previous state restored, mailboxd restarted again | | |

`status` also says `coeur=oui` if the installed `zimbrastore.jar` has the lockout method the package depends on,
`coeur=non` if it does not, and `coeur=inconnue` if it cannot read it (it needs `python3` with its standard
library).

`install` refuses to coexist with another extension (`lib/ext/twofactorauth/*`, or a `zimbratwofactorauth*.jar` or
`zetatwofactorauth*.jar` elsewhere): both would register the same requests and the same factory, and the last one
loaded would win. `--ecarter-autre` moves it to `/var/lib/fluid-ng-2fa/ecartes/<date>/`.

### `remove`

Without an extension, the FOSS core factory (`TwoFactorAuthUnavailable`) answers that two-factor authentication is
not required: **accounts sign in with their password alone**, including those where it is enforced. Enrollments
stay in LDAP and come back with `install`. `remove` is therefore not a safety cutoff: it is the opposite.
`remove`, `dpkg --remove` and the README all say so.

## The exposed SOAP protocol

Sign-in does not depend on the extension: it is the FOSS core's `Auth`. After the password, an account with
two-factor authentication receives a temporary token (usage `TWO_FACTOR_AUTH`); the second `AuthRequest` carries
this token and `twoFactorCode`, and optionally `trustedDevice` and `deviceId`. The Fluid-NG webmail already speaks
it.

Registered requests, `urn:zimbraAccount`: `EnableTwoFactorAuth`, `DisableTwoFactorAuth`,
`CreateAppSpecificPassword`, `RevokeAppSpecificPassword`, `GetAppSpecificPasswords`, `GetScratchCodes`,
`GenerateScratchCodes`, `GetTrustedDevices`, `RevokeTrustedDevice`, `RevokeOtherTrustedDevices`,
`SendTwoFactorAuthCode`. `urn:zimbraAdmin`: `ClearTwoFactorAuthData`, `DisableTwoFactorAuth`,
`GetClearTwoFactorAuthDataStatus`, `SendTwoFactorAuthCode`. The shapes are those of the zm-soap JAXB classes.
`EnableTwoFactorAuth` always requires `method`; so does `DisableTwoFactorAuth`.

At sign-in, the type of code is deduced from its **length**: 6 digits is the TOTP code
(`zimbraTwoFactorCodeLength`), 7 is the email code (`zimbraTwoFactorAuthEmailCodeLength`), 8 is a scratch code
(`zimbraTwoFactorScratchCodeLength`). Two equal lengths would make one method unusable: do not set them equal.

App-specific passwords follow the status rules of an ordinary password sign-in, with the same codes:
`account.MAINTENANCE_MODE` for `maintenance`, `account.AUTH_FAILED` for a missing, `closed`, `locked` or `pending`
status. For `lockout`, the lockout policy decides: a lockout in progress refuses; an expired lockout is lifted by
the successful sign-in, which sets the account back to `active` and clears the failure counters. A correct code, like
a correct scratch code, clears the account's wrong-code counter.

## Enrollments from a Network extension

Both extensions store everything in LDAP attributes of the account, defined by the FOSS core, and read them with
the same core functions: the formats are the same, and enrollments are taken over as they are.

| Data | Attribute |
|---|---|
| TOTP secret | `zimbraTwoFactorAuthSecret` |
| Scratch codes | `zimbraTwoFactorAuthScratchCodes` |
| App-specific passwords | `zimbraAppSpecificPassword` (multi-valued) |
| Trusted devices | `zimbraTwoFactorAuthTrustedDevices` (multi-valued); token signed by `zimbraTwoFactorAuthTrustedDeviceTokenKey` (global configuration) |
| Email code | `zimbraTwoFactorCodeForEmail`, valid for 2 minutes |
| State | `zimbraTwoFactorAuthEnabled`, `zimbraTwoFactorAuthMethodEnabled`, `zimbraPrefPrimaryTwoFactorAuthMethod` |

TOTP codes are verified by the core's `TOTPAuthenticator`, with the global configuration settings (`SHA1`,
6 digits, 30 s window, offset 1 by default): the same secret gives the same codes. The TOTP secret and the scratch
codes are stored encrypted but reversibly: the key is derived from the account identifier, with no server secret.
Directory backups therefore contain these secrets: treat them as secrets.

## Recommended settings

- `zimbraTwoFactorAuthMethodAllowed`: `app` (the default value). The `email` method relies on the account's
  recovery address: open it only after careful thought.
- The server clock must be correct (`systemd-timesyncd` or `chrony`): TOTP depends on it.

## Creating a delegated administrator under two-factor authentication

When two-factor authentication is required of administrators, a delegated administrator is created **through
mailboxd**: with the console, or with `zmprov` **without `-l`**, which goes through admin SOAP. `zmprov -l` writes to
the directory from its own JVM, where the extension is not deployed. A creation that carries
`zimbraFeatureTwoFactorAuthAvailable TRUE` is therefore refused there, and nothing is created:

```
ERROR: service.FAILURE (system failure: cannot make two-factor auth available because the extension is not deployed on this server)
```

The commands go through `zmprov`'s standard input, so that the password does not appear in the process list:

```sh
su - zimbra -c zmprov <<'FIN'
ca <adresse> <mot de passe> zimbraIsDelegatedAdminAccount TRUE zimbraFeatureTwoFactorAuthAvailable TRUE zimbraFeatureTwoFactorAuthRequired TRUE zimbraTwoFactorAuthMethodAllowed app
FIN
```

In batch mode, a `zmprov` command is judged by its `ERROR` lines. An administrator created without these
attributes gets them at the installer's next `configure`, which also sets them through mailboxd (see
[installeur.md](installeur.md)).

## What is not shipped

- **The admin zimlet** ("2FA (Maldua)" tab of the Classic console): the same settings are made with `zmprov` on the
  class of service or the account.
- **The QR module**: it rewrites Zimbra files in place, which an update of `zimbra-mbox-webclient-war` overwrites.
  The Fluid-NG webmail draws its own QR code.
- **`zetatotp`**: a diagnostic tool installed in `/opt/zimbra/bin`.

## Maintenance

- **Watch**: upstream tags are compared with the one we pinned. A new version is reviewed like an external
  contribution: full diff of `extension/src`.
- **Classpath**: a new zm-mailbox version changes the jar hashes. We rebuild against it.
- **Patches**: they ship in the package, under `usr/share/doc/fluid-ng-2fa/source/`.

## Test procedure on the FOSS GA.3 VM

Everything runs on a disposable VM, with test accounts whose passwords are randomly generated and passed to `zmprov`
through standard input.

Accounts are created and deleted through SOAP; no password, token, secret or code is written to a report.

**0. Snapshot** of the VM before anything else.

**1. Package**:

```sh
sha256sum fluid-ng-2fa_0.9.5.5-fluidng1_all.deb   # compare with the shipped hash
dpkg -i fluid-ng-2fa_0.9.5.5-fluidng1_all.deb
fluid-ng-2fa-config status ; echo $?          # lien=non … : 3 ; nothing restarted
```

**2. Putting into service**:

```sh
fluid-ng-2fa-config install ; echo $?         # 0: "actif : extension chargée par mailboxd"
fluid-ng-2fa-config status                    # lien=oui autre=non mailboxd=oui chargee=oui coeur=oui
grep 'Initialized extension twofactorauth' /opt/zimbra/log/mailbox.log | tail -n 1
zmfixperms -extended ; fluid-ng-2fa-config status ; ls -l /usr/lib/fluid-ng-2fa   # still 0, jar owned by root
fluid-ng-2fa-config install ; echo $?         # chain owned by zimbra: link created by zimbra, 0
```

**3. Functional**: a test class of service with `zimbraFeatureTwoFactorAuthAvailable` set to TRUE, two accounts
`a` and `b`. For `a`, through the webmail or Classic: activation of the app (secret, then code), scratch codes,
sign-in with a TOTP code, with a scratch code (consumed), refusal of a wrong code, app-specific password
over IMAP, trusted device, `DisableTwoFactorAuth` with `method`. Then `Required` set to TRUE on a new account:
activation forced at sign-in.

**4. Taking over a Network enrollment**: with an account enrolled under the Network extension, read back its
attributes `zimbraId`, `zimbraTwoFactorAuth*`, `zimbraAppSpecificPassword` and the global configuration's
`zimbraTwoFactorAuthTrustedDeviceTokenKey`, recreate the account on the VM with the same `zimbraId` and these
values, then sign in with a TOTP code from the already enrolled app, an unused scratch code and the app-specific
password. These values are secrets: never write them to a report.

**5. Removal**: `fluid-ng-2fa-config remove`; `a` then signs in with its password alone (this is the described
effect); `install` restores the code prompt, with the same secret.

**6. Update and purge**: `dpkg -i` of the same package does not restart mailboxd (same jar), that of another
revision restarts it; `fluid-ng-2fa-config install` replayed says "déjà actif" without restarting; `dpkg --purge`
removes `/etc/fluid-ng-2fa` and keeps `/var/lib/fluid-ng-2fa/ecartes` if it is not empty.

**7. Lockout**, on the package already in service (about fifteen minutes). About twenty disposable accounts, the code
threshold at 3, the password threshold at 0 or 3, durations at 60 s where a case calls for them: wrong codes and
passwords up to the thresholds, on 443 and 7071; a correct code between wrong ones; thresholds at 0; an account
without a second factor; the end of the lockout and the lifetime of failures; a locked account refused on 7071,
9071, 443, IMAP, POP and the MTA port; app-specific passwords on IMAP, POP, the MTA port, and ActiveSync when
`fluid-ng-eas` is installed. Each line reads the status and the two counters in the directory.

Always read `mailbox.log` after a test.

## What is proven

- Reproducible build, in a container with no network.
- Package test on Ubuntu 22.04 and 24.04: inert first installation, refusal and setting aside of the Network
  extension, link and directory owned by root, restart as `zimbra`, probe as `nobody`, `zmfixperms` and `-extended`
  with no effect on the jar, chain owned by `zimbra` with a booby-trapped directory, extension not loaded, mailboxd
  blocked (timeout held), update with and without restart, removal, purge, `install` replayed without restart.

This test simulates mailboxd and its answer to the probe: the real loading of the jar and the probe against a real
port 7071 are played on the VM, with the procedure above.
