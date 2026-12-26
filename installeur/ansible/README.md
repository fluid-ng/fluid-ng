# Ansible role for fluid-ng-installer

The `fluid_ng` role installs, configures, and updates a single fluid-ng server with Ansible, in addition to the installer
run by hand ([docs/installeur.md](../../docs/installeur.md)).

**The installer remains the only logic.** Each step of the role is a `fluid-ng-installer` command, the one from the same
commit: the role copies it to the server, writes its answers file, brings the archive and the module packages, then
runs it. The role never chooses a value on its behalf: an empty variable leaves its key out of the answers file, and
the installer applies its own default. Around each command, the role does only two things: check what it is given,
and decide whether a replayed step still has anything to do.

## Requirements

- On the controller: ansible-core 2.12 or newer, and no collection (only `ansible.builtin`).
  - Tried with 2.16.3 from noble (the *release* pocket) and with 2.12.0-1ubuntu0.1 from jammy-updates. The one in
    jammy's *release* pocket, 2.12.0-1, does not install.
  - Passed ansible-lint 26.10.1 (`production` profile, on ansible-core 2.21.5).
- On the server: Ubuntu 22.04 or 24.04, Python 3, root access (`become`). Anything else the installer needs, it checks
  itself (`check`).
- An inventory outside the repository: copy `inventaire-exemple/`, then fill it in. The example holds only names and
  addresses reserved for examples (`exemple.test`, `192.0.2.0/24`, `2001:db8::/32`).

## Usage

From this directory, which holds `ansible.cfg`:

```sh
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=check     # checks, changes nothing in Zimbra
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=install   # 25 to 30 minutes
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=status
```

**The step is given with `-e`, every time.** `fluid_ng_step` has no default: without it, nothing starts. It does not
belong in the inventory, where it would be replayed on every run. The playbook handles one server at a time
(`serial: 1`).

## Steps

| `fluid_ng_step` | Command | What the role does around it | Replayed |
|---|---|---|---|
| `check` | `check` | installer, answers file; the archive before an installation | changes nothing in Zimbra |
| `install` | `install`, then `configure` | see "First installation" | on an installed server: `status` only |
| `configure` | `configure` | missing module packages, answers file | redoes the settings that changed, reinstalls the modules |
| `status` | `status` | nothing is written; reports whether the server's answers file or installer differ | changes nothing |
| `prepare-upgrade` | `prepare-upgrade` | archive of the next GA, answers file | already prepared for the same archive: nothing |
| `upgrade` | `upgrade` | requires `fluid_ng_snapshot_taken=true` | already done: nothing |
| `reopen` | `reopen` | answers file | nothing to reopen: nothing |

The installer's output is shown as is after each command, and its exit code decides what follows. The log remains the
installer's, `/var/log/fluid-ng-installer.log`. The installer guarantees that no secret goes through its output
([docs/installeur.md](../../docs/installeur.md), "Usage").

**During an update**, from `prepare-upgrade` to `reopen`, `install` and `configure` refuse. `configure` would put the
`zimbra-core` apt source in place over the one from the new archive, and Zimbra is stopped.

### First installation

As by hand: a module is installed after Zimbra, on which its packages depend, and `MODULES` names only installed
packages.

1. The administrator password, if one is given (see "Passwords").
2. The installer, the archive, then the answers file, with `MODULES` empty.
3. `fluid-ng-installer install`.
4. The `fluid_ng_modules` packages, the answers file with `MODULES`, then `fluid-ng-installer configure`.

`check` on a blank server also writes `MODULES` empty: it checks what `install` will run.

On an installed server, `check` writes `MODULES` in full. The package of a module just added to `fluid_ng_modules` is
installed only at the `configure` step: the role names it to the installer (`FLUID_NG_MODULES_TO_INSTALL`), whose
`check` reports it ("package missing, which the Ansible role installs before configure") instead of refusing, and
still runs the module's checks, those of the webmail for example.

### An already installed server

`install` is a guard there, and changes nothing. It checks that:

- each module in `fluid_ng_modules` has its package;
- the server's answers file is the one the inventory would write;
- `status` passes.

Otherwise, the run stops and says which step applies. A setting changed in the inventory, a module added:
`configure`. `--check --diff` first shows what it would write.

## Variables

The keys are those of [fluid-ng.conf.example](../fluid-ng.conf.example). The answers file is
`/root/fluid-ng.conf` (`fluid_ng_answers_file`), mode 0600.

| Variable | Key | Note |
|---|---|---|
| `fluid_ng_hostname` | `HOSTNAME` | `inventory_hostname` by default; `hostname -f` must return it |
| `fluid_ng_domain` | `DOMAIN` | required |
| `fluid_ng_admin` | `ADMIN` | |
| `fluid_ng_ip`, `fluid_ng_timezone`, `fluid_ng_min_ram_mb` | `IP`, `TIMEZONE`, `MIN_RAM_MB` | |
| `fluid_ng_mariadb_upgrade_max_min` | `MARIADB_UPGRADE_MAX_MIN` | in minutes, 720 by default; see "MariaDB from one major version to the next" in [installeur.md](../../docs/installeur.md) |
| `fluid_ng_orphan_zimlets` | `ORPHAN_ZIMLETS` | migration of a zcsplus server only: empty (default), `remove` (`retirer`) or `keep` (`garder`), for deployed zimlets that no package carries: with `remove`, `upgrade` removes those that `prepare-upgrade` listed, and only those. Read by `prepare-upgrade`, which keeps the choice for `upgrade`: pass it to `prepare-upgrade` (`-e` or inventory). Passed to `upgrade` with a different value, it is reported as ignored there. With zimlets without a package and no terminal, which is always the case for the role, `prepare-upgrade` refuses while it is empty. See [migration-zcsplus.md](../../docs/migration-zcsplus.md) |
| `fluid_ng_first_day_of_week` | `FIRST_DAY_OF_WEEK` | `"0"` to `"6"`, quoted; read at the first installation only |
| `fluid_ng_archive`, `fluid_ng_archive_sha256` | `ARCHIVE`, `ARCHIVE_SHA256` | see "The archive" |
| `fluid_ng_trusted_proxies`, `fluid_ng_admin_networks`, `fluid_ng_modules` | `TRUSTED_PROXIES`, `ADMIN_NETWORKS`, `MODULES` | lists; `fluid_ng_modules` defaults to `[zcs-ng-spell, zcs-ng-convert]`, see "Modules" |
| `fluid_ng_spell` | `SPELL` | `non` to give up the spell checker; see "Modules" |
| `fluid_ng_convert` | `CONVERT` | `non` to give up attachment preview and indexing without `check` reporting it |
| `fluid_ng_office` | `OFFICE` | OnlyOffice: empty (none), `local` or `distant`; see "OnlyOffice" |
| `fluid_ng_office_url` | `OFFICE_URL` | with `distant` only: the office machine's relay, `https://<name>[:port]/` |
| `fluid_ng_office_ca` | `OFFICE_CA` | with `distant` only: an absolute path; empty, the installer's default (`/root/fluid-ng-installer/office-ca.pem`); `systeme`, the system authorities |
| `fluid_ng_firewall`, `fluid_ng_hsts` | `FIREWALL`, `HSTS` | the installer's words: `oui`, `non` or `externe` for `FIREWALL`, required and with no default (see "Firewall" in [installeur.md](../../docs/installeur.md)), `auto`, `oui` or `non` for `HSTS` |
| `fluid_ng_open_console` | `OPEN_CONSOLE` | the console (9071): `"no"` (`non`) by default, to `ADMIN_NETWORKS` only; `ngadmin`, to the whole network for `/ngadmin/` only, the Zimbra administration console kept to `ADMIN_NETWORKS` by the proxy; `all` (`tout`), to the whole network with the Zimbra administration console. 7071 stays on `ADMIN_NETWORKS`. `"no"` in quotes: without them, YAML reads a boolean, which `argument_specs` refuses. The installer refuses any value other than `no` without `zcs-ng-admin` in `fluid_ng_modules`, or with `fluid_ng_firewall: non`; it accepts it with an ALERT (the password and Zimbra's lockout stand in front of the console; with `fluid_ng_admin_second_factor: oui`, the second factor, and the ALERT then counts the administrators without an enrolled one: enroll them first). The screens write `ngadmin` on a new installation; the role keeps `"no"` unless you say otherwise. See "Console open to the network" in [installeur.md](../../docs/installeur.md) |
| `fluid_ng_apt_repository`, `fluid_ng_apt_uri` | `APT_REPOSITORY`, `APT_URI` | `fluid-ng` (or `zcs-ng`, its former name), `miroir-zimbra`, `non` |
| `fluid_ng_apt_key` | `APT_KEY` | tests only, never in production: the test key, a controller file, copied to `/root/fluid-ng-apt-essai.asc` (root, 0644); with `fluid_ng_apt_repository: fluid-ng`. See `docs/installeur.md`, "Apt repository" |

Also: `fluid_ng_step`, `fluid_ng_snapshot_taken`, `fluid_ng_admin_password`, `fluid_ng_archive_url`,
`fluid_ng_archive_local`, `fluid_ng_modules_source`, `fluid_ng_module_files`, `fluid_ng_installer_path`
(`/usr/local/sbin/fluid-ng-installer`) and `fluid_ng_poll_interval`. `roles/fluid_ng/meta/argument_specs.yml` describes
all of them, and Ansible checks them before the first task.

**The default of `fluid_ng_modules`, `[zcs-ng-spell, zcs-ng-convert]`, requires the fluid-ng repository.** It is the only
one that carries `zcs-ng-spell`, the `zimbra-spell-components` 2.0.24 it depends on, and `zcs-ng-convert`. The latter
also pulls LibreOffice and poppler-utils from the Ubuntu archive, which the server must be able to reach. Without the
fluid-ng repository (`fluid_ng_apt_repository: miroir-zimbra` or `non`), the task "Chaque module nommé installé" fails.
`fluid_ng_modules_source: files` changes nothing here: it accepts only the packages that `fluid_ng_modules` names, and
`zimbra-spell-components` is not one of them. To install without spell checking or conversion, say so:
`fluid_ng_modules: []`, `fluid_ng_spell: non` and `fluid_ng_convert: non`. `check` no longer reports it, and an update from
an archive that had zimbra-spell is no longer refused.

**What the role refuses first.** The installer reads its file line by line, and `#` opens a comment there. A value
therefore carries no line break, no `#`, no quote, and a list item carries no space. A checksum has 64 lowercase
hexadecimal digits.

## Passwords

The installer generates the service passwords (LDAP, MariaDB) on the spot. They never leave the server, and the role
does not touch them.

The administrator's can come from the inventory, `fluid_ng_admin_password`, meant for ansible-vault:

```sh
ansible-vault create <inventaire>/group_vars/fluid_ng/vault.yml   # vault_fluid_ng_admin_password: ...
```

```yaml
# <inventaire>/group_vars/fluid_ng/main.yml
fluid_ng_admin_password: "{{ vault_fluid_ng_admin_password }}"
```

- The role writes it to `/root/fluid-ng-installer/admin-password` (0600, directory 0700) before the first
  installation, and the installer takes it instead of generating one. Once Zimbra is installed, the role no longer
  touches it: changing it in the inventory does not change Zimbra's.
- Without it, the installer generates one, which stays on the server in that same file. The role does not report it
  back to the controller.
- Every task that handles it has `no_log`: it appears neither in the output, nor with `-vvv`, nor with `--diff`. It
  goes on no command line of the role.
- **Characters**: 12 to 128, among letters, digits, and `._,:@%+=~^/!?*-`. Zimbra's answers file, where the installer
  copies it, is read by the shell of `install.sh`, then `zmsetup` passes it between apostrophes to a command: nothing
  a shell would take for itself. A refused password is not displayed.

## The archive

`install`, `prepare-upgrade` and `upgrade` need the archive and `fluid_ng_archive_sha256`, the line from
`archives.sha256`. It comes one of three ways:

- `fluid_ng_archive_url`: downloaded on the server (`get_url`), and kept only if its checksum is the right one; already
  there with the right checksum, it is not downloaded again;
- `fluid_ng_archive_local`: copied from the controller;
- neither: already placed on the server, at `fluid_ng_archive`.

`fluid_ng_archive` defaults to `/var/tmp/<file name>`. The installer checks the checksum again before using it. The
archive stays on the server after the installation: it is up to the administrator to remove it.

### The archive as a folder (GA 150a and after)

With `fluid_ng_archive_folder: true`, `fluid_ng_archive_url` (or `_local`, or `fluid_ng_archive`) names
`fluid-ng-ga150a-ubuntu<22|24>-amd64.tgz`, and `fluid_ng_archive_sha256` is the checksum of that file (it checks the download).
The role extracts it under `fluid_ng_archive_dir` (`/opt` by default: a directory of root that `apt` can read and that others cannot write, not `/root`) and runs the
installer that is at the top of the extracted folder. The answers file then carries no `ARCHIVE` and no `ARCHIVE_SHA256`: the
installer takes its own folder, and verifies it against `MANIFEST.sha256`. The role puts no installer of its own
(`fluid_ng_installer_src` and `fluid_ng_installer_path` are not used), and it recognizes a prepared upgrade by the checksum of that
manifest. Before extracting, the role compares the sum of the `.tgz` with `fluid_ng_archive_sha256` (whichever of the three ways it came) and refuses a folder that is already there unless it is exactly the archive's and made by root: it never runs an installer it did not extract. To upgrade to a newer GA, give the role the new archive: it extracts it beside the old folder and runs the new installer.

## Modules

`fluid_ng_modules` names each fluid-ng module installed on the server, and becomes `MODULES`. The webmail, `zcs-ng-front`,
is one like the others: its package comes by the same route, after Zimbra, and the installer puts its `/ng/` route
after the console. Whether to have it by default is still to be decided. With it, the server name must not also lead
to 127.0.1.1 in the server's hosts file: `check` refuses it ([docs/installeur.md](../../docs/installeur.md), "Requirements").

**The spell checker.** zimbra-spell is no longer in the archive: Classic's spell checker is the `zcs-ng-spell` module
([docs/fluid-ng-spell.md](../../docs/fluid-ng-spell.md)). `fluid_ng_modules` therefore defaults to `[zcs-ng-spell]`, and a
server set up by the role has its spell checker, as under Zimbra. An inventory that sets `fluid_ng_modules` names it
too, otherwise Classic has no spell checker. An update from an archive that had zimbra-spell refuses to lose it:
without `zcs-ng-spell` in `MODULES`, `fluid_ng_spell: non` is required. With `fluid_ng_modules_source: files`, the
`.deb` of `zcs-ng-spell` is part of `fluid_ng_module_files`, but its dependency still comes from the fluid-ng repository
("Variables", above).

- **Before `configure` and `prepare-upgrade`**, the role checks that no installed module is missing from the list: a
  module that `MODULES` does not name is not rechecked after an update (the `prepare-upgrade` alert). `zcs-ng-2fa` has
  its own check, and is not one of them.
- **Missing packages** are installed before `configure`:
  - `fluid_ng_modules_source: apt` (default) takes them from the apt repository the installer set up
    (`APT_REPOSITORY=fluid-ng`), without their Recommends (`install_recommends: false`, "Recommends of the modules"
    in [installeur.md](../../docs/installeur.md)). It installs only the missing ones there, without updating: fixes
    go through apt, as usual ([maintenance.md](../../docs/maintenance.md)).
  - `fluid_ng_modules_source: files` takes the `.deb` files of `fluid_ng_module_files`, each with its SHA-256 checksum,
    checked on the server before `dpkg`. A file newer than the installed package updates it.
  - **Before installing**, the role waits for apt and dpkg to be free, ten minutes at most, with the installer's
    criteria: nobody holds the dpkg and apt list locks (`fuser` names who holds them), `apt-daily` and
    `apt-daily-upgrade` are not running, nor is an `unattended-upgrade` started by hand. The installer puts the apt
    timers back at the end of `install`, just before the modules, and a missed timer catches up at once. Now dpkg,
    which the apt module calls for a `.deb`, fails on the lock without waiting, and the module's `lock_timeout` does
    not cover it. The apt route also has a ten-minute `lock_timeout`.
- `configure` reinstalls each module of `MODULES` (`<module>-config install`: route, nginx, service): a `configure`
  replayed with modules therefore always counts a change.

## OnlyOffice

`fluid_ng_office` says where the Document Server runs, like `OFFICE` for the installer
([docs/installeur.md](../../docs/installeur.md), "OnlyOffice: two packages, the Document Server here or elsewhere"):

- empty (default): no OnlyOffice. `fluid_ng_modules` then names neither `zcs-ng-office` nor `zcs-ng-office-ds`;
- `local`: the Document Server on this server, `zcs-ng-office` and `zcs-ng-office-ds` in `fluid_ng_modules`;
- `distant`: the Document Server on the office machine (`ROLE=office`), `zcs-ng-office` alone in `fluid_ng_modules`,
  with `fluid_ng_office_url` and, if needed, `fluid_ng_office_ca`.

In both cases, `fluid_ng_modules` also names `zcs-ng-convert` and `zcs-ng-front`, and `fluid_ng_convert` is not `non`:
the preview goes through conversion first, and the editor opens in the webmail. The role refuses first whatever the
installer would refuse, before installing any package: `zcs-ng-office-ds` would otherwise come with the others.

```yaml
fluid_ng_office: distant
fluid_ng_office_url: https://office.exemple.test/
fluid_ng_modules: [zcs-ng-spell, zcs-ng-convert, zcs-ng-front, zcs-ng-office]
```

- **`OFFICE_CA`**: left empty, the key is not written, and the installer takes
  `/root/fluid-ng-installer/office-ca.pem`, which it resets to root, mode 0600, at `configure`. `systeme` writes it
  empty: nginx then trusts the system authorities for the relay's certificate, when it comes from one (Let's Encrypt,
  for example).
- **The secrets stay outside the role.** With `distant`, the office machine's JWT secret (`office-jwt`) and its
  relay's certificate are copied before `configure`, to the same path, owned by root, mode 0600: the office machine's
  installer says which ones and where (`status`). `configure` refuses without them, and the `status` of both machines
  gives the same certificate fingerprint.
- **First installation**: `OFFICE`, `OFFICE_URL` and `OFFICE_CA` wait with `MODULES`, empty until the packages are
  in. `check` refuses an `OFFICE` whose modules are not in `MODULES`: the keys are written only for the `configure`
  that follows `install`.
- **The office machine itself** (`ROLE=office`) is not yet in the role: see "What is not there".

## Updating from one GA to the next

Three passes, the commands from the appendix of [docs/installeur.md](../../docs/installeur.md) ("Appendix: `check`,
`prepare-upgrade` and `upgrade`, one by one"). By hand, on the server, one would update with `full-upgrade`, which asks
a terminal for "oui": the role has none. The machine snapshot is taken between the first pass and the second, and the
role does not take it.

```sh
# the new GA's archive and its checksum in the inventory, then:
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=prepare-upgrade
# machine snapshot, Zimbra stopped
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=upgrade -e fluid_ng_snapshot_taken=true
# tests from ADMIN_NETWORKS, then decision
ansible-playbook -i <inventaire> fluid-ng.yml -e fluid_ng_step=reopen
```

- **`prepare-upgrade`** already done for the same archive (state `prepare`, same `ARCHIVE_SHA256`) is not run again.
  In any other state, the installer decides, and refuses if need be.
- **`upgrade`** does not start without `fluid_ng_snapshot_taken=true`, when the state allows it (`prepare`, or a
  resume after `echec-retrait`, `attente-install`, `echec-controle`, `echec-paquets`, `echec-configure` or
  `echec-2fa`). After `echec-retrait` (zcsplus route: removing its packages failed, before `install.sh`), it replays
  that removal, then `install.sh`. Done (state `fait`), it is not run again. In any other state, the installer
  refuses, in its own words.
- **`reopen`** reopens after `upgrade`, or abandons a prepared update.
- **`install.sh` runs for half an hour.** The role runs each command as a detached task (`async`) and polls it every
  `fluid_ng_poll_interval` seconds. A lost SSH session does not interrupt the installer, which ignores disconnections
  during `upgrade` anyway. The `upgrade` timeout is the `install.sh` bound (90 minutes), plus that of
  `mariadb-upgrade` (`fluid_ng_mariadb_upgrade_max_min`, 720 minutes by default), plus half an hour.
- **MariaDB from one major version to the next**: the first part of the migration is done by hand, between
  `prepare-upgrade` (then the snapshot) and `upgrade`. Without its marker, `upgrade` refuses and the state stays
  `prepare`: do it, then run the role again with `fluid_ng_step=upgrade`.
- **The rollback** remains the installer's: `reopen` before `upgrade`, the snapshot after.

## `--check` mode

`--check` runs `check` and `status`, which change nothing. The installer's other commands do not start, and files are
not written: `--check --diff -e fluid_ng_step=configure` shows what `configure` would write to the answers file.

## Several servers, later

For now, each server in the inventory is a standalone fluid-ng: the installer can install only that
([docs/installeur.md](../../docs/installeur.md), "What is not there yet"). The role does not close the door on the
multi-server deployment assistant:

- every value is taken per server (`host_vars`) or per group (`group_vars`), with nothing global;
- the playbook goes one server at a time (`serial: 1`), and stops at the first failure: that is the order an update
  across several servers will need (the LDAP master first, then the others);
- the role has no Zimbra logic of its own: when the installer can set up a server of a given role (LDAP, MTA,
  mailboxes, proxy), the role will pass it the same keys, and the order of the servers will come from the playbook.

## Tests

```sh
installeur/ansible/essais/role.sh <travail>
```

1. The `fluid-ng-installer` lines that the role reads to say a change took place are still the installer's own
   (`fluid_ng__configure_change_lines`, `fluid_ng__reopen_change_lines` in `roles/fluid_ng/vars/main.yml`).
2. In a disposable noble (or a jammy, with `SUITE=jammy`), as root, with the release's ansible-core, the role plays
   each step against `essais/faux-installeur`. It has the same interface as the installer (commands, answers file,
   exit codes, state files, lines read by the role), without Zimbra. The test checks:
   - the role's expression on the installer's lines, as `run.yml` looks for it: the loaded firewall counts as a
     change, the mail server's like the office machine's, and its removal too; its other lines (`déjà à jour`, those
     of `status`) and an `ALERT` that names it do not;
   - the refusals first (missing step, `#` in a value, forbidden password, two archive origins);
   - `MODULES` empty for `check` and `install` on a blank server, then named for `configure`;
   - the given password, mode 0600, which the installer takes;
   - `install` replayed: `status` only, `changed=0`; refused if the inventory changed;
   - a module installed outside `fluid_ng_modules`;
   - `check` on an installed server, a module without its package: named to the installer, reported, not refused,
     nothing installed;
   - `--check`;
   - the differences that `status` reports;
   - the dpkg lock held for 12 seconds by another process during `configure`: the role waits, and the module's
     package is installed only once the lock is released (`/var/log/dpkg.log`);
   - the whole update with its guards: prepared twice, `configure` and `install` during the window, `upgrade` without
     a snapshot, then replayed, `reopen` twice, `upgrade` without `prepare-upgrade`;
   - two resumes: after `echec-paquets`, the state set by hand, and after `echec-retrait`, where the fake installer
     stops once (`retrait-echoue`). Each time, the snapshot asked for again, then `upgrade` until "fait", then
     `reopen`;
   - OnlyOffice: the role's refusals before the installer (`OFFICE_URL` without `distant`, an `http` address, a
     relative `OFFICE_CA`, modules that do not go with `fluid_ng_office`), nothing called or installed; `OFFICE` and
     `OFFICE_URL` held back with `MODULES` on a blank server; then the keys written, read by the installer's own
     functions (`office_answers`, which the fake installer takes from `fluid-ng-installer`): the default path of
     `OFFICE_CA` when the key is missing, empty with `systeme`, the address reformatted (`:09443` becomes `:9443/`);
     `configure` installing `zcs-ng-office`, `status` with no difference, and the difference when the inventory no
     longer has OnlyOffice;
   - `fluid_ng_orphan_zimlets`: absent from the answers file by default; `retirer` written as is, and read as `remove`
     by the installer's own reader (which the fake installer takes from `fluid-ng-installer`); an out-of-list value
     refused by `argument_specs`, the installer not called;
   - `fluid_ng_open_console`: `OPEN_CONSOLE=no` written by default; `tout` written as is, and read as `all` by the
     installer's own reader (which the fake installer takes from `fluid-ng-installer`); an out-of-list value refused
     by `argument_specs`, the installer not called;
   - the password absent from all outputs, `-vvv` and `--diff` included.

`ansible-lint` runs from this directory (`.ansible-lint`, `production` profile). It is not in the repository: a
separate environment, at versions published at least eight days ago.

## What is not there

- **The office machine** (`ROLE=office` of the installer, later `fluid_ng_role: office`): the role sets up mail
  servers, OnlyOffice included ("OnlyOffice"), but not yet the office machine. It therefore writes neither `ROLE`,
  nor `OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` or `OFFICE_CA_COURRIER`. The office machine is set up with the installer by
  hand. The expression that reads `configure` already counts its firewall.
- **The office machine's secrets**: the role copies neither `office-jwt` nor the relay's certificate from one machine
  to the other ("OnlyOffice").
- **Several servers**: see above.
- **Galaxy**: the role is not published there. It goes with the installer from the same commit, and `meta/main.yml`
  carries no `galaxy_info` (the repository has no license yet).
