# Migration from MariaDB 10.1 to 11.4

GA.10 runs on `zimbra-mariadb` 10.1.25. v1 brings 11.4.13 (see [mariadb-11.4.md](mariadb-11.4.md)).
On a mailbox node, the database therefore changes major version. This is done in place, within the upgrade
window: `fluid-ng-installer upgrade` does not start until the first part of this document is done.

The scripts are in [`outils/mariadb/`](../outils/mariadb/):
- `migration-11.4.sh`, the command, run as root on the node;
- `mdb-commun.sh`, its functions.

**What is proven, and what remains to be proven.** The direct path holds with our packages. A 10.1.25 is
stopped slowly, then v1's 11.4.13 starts on its files, converts the redo log, and
`mariadb-upgrade` finishes without error, with the same rows and the same checksums. The container test of these scripts
("The test", below) replays it on test data, with `check`, `before`, `after`, `abandon` and `cleanup`,
the installer's check of the marker, and the `zmupgrade` functions that start 11.4 and run
`mariadb-upgrade`, taken as they are. **On a whole machine**, on 22.04: the copy of a zcsplus server
went twice from 10.1.25 to 11.4.13 up to `reopen` (2026-11-24, the commands one by one; 2026-11-25, by
`full-upgrade`), with all the packages, and the return to the snapshot taken before the upgrade was played there between the two.
On 2026-11-25, a server in service went through it with `full-upgrade` (durations: [installeur.md](installeur.md)). **Still to
prove**: 24.04. The duration is measured on a copy before any window ("Before the day").

## Scope

- **A mailbox node** (`zimbra-store`) at GA.10, with its 10.1.25 database, upgraded to v1. With several nodes,
  each has its own database: they are migrated node by node, in each one's window. A node without `zimbra-store` has no database,
  and this document does not concern it.
- **Out of scope**:
  - the antispam's MariaDB database (`antispam_mysql_enabled`): `check` and `before` stop if it is active;
  - the switch to `utf8mb4`;
  - intermediate steps (10.6 first) and the logical path (dump then reload into a new 11.4). No 10.6 package
    is delivered. If the direct path fails on the test copy, the window is not done, and this is reported.

## The principle: a single window

v1 installs in a single apt transaction `zimbra-mariadb` 11.4 and its `libmariadb.so.3` library, but also the
packages built against it (Postfix, DBD::mysql), which in turn depend on other v1 packages. A GA
keeps a single version of each package: MariaDB cannot be upgraded alone, and then GA.10 reopened on top of it. The
migration is cut in two parts, around `upgrade`:

- **`before`**, after `prepare-upgrade` and the snapshot. It starts 10.1 alone, takes the surveys and the dumps,
  writes into `my.cnf` the two 10.1 settings that 11.4 does not have by default, then stops 10.1 **slowly**.
  It then takes a verified cold copy of the data directory, and finally sets **the marker**. It installs
  nothing, and does not restart Zimbra. It refuses if a Zimbra daemon is still running (`prepare-upgrade` first); this
  check waits for a bounded window, so as not to take the few-second `java` of a job in the
  zimbra crontab (`zmstatuslog`) for a restart.
- **`upgrade`** requires the marker, then `install.sh` installs all of v1. `zmupgrade` starts 11.4 on the files of
  10.1, runs `mariadb-upgrade` as zimbra (zm-build 0006), then restarts Zimbra. Access stays closed.
- **`after`** checks the database on 11.4 and compares its surveys with those of `before`. If everything passes, it erases the
  marker. **`reopen`, the point of no return,** comes next.

| # | Command | Zimbra | If it fails, or to go back |
|---|---|---|---|
| 0 | `migration-11.4.sh check`, the days before | running | nothing to undo |
| 1 | `fluid-ng-installer prepare-upgrade <answers>` | stopped, access closed | `fluid-ng-installer reopen` |
| 2 | **snapshot of the machine** | stopped | — |
| 3 | `migration-11.4.sh before` | stopped; 10.1 starts alone, then stops slowly | `migration-11.4.sh abandon`, then `reopen` |
| 4 | `fluid-ng-installer upgrade <answers>` | v1 installed, 11.4 upgraded, Zimbra restarted, access closed | the snapshot |
| 5 | `migration-11.4.sh after` | stopped for the checks, then restarted; access closed | the snapshot |
| 6 | `fluid-ng-installer reopen <answers>`: **point of no return** | open | the snapshot, with losses ("Rollback") |
| 7 | `migration-11.4.sh cleanup`, a few days later | running | — |

`fluid-ng-installer full-upgrade` plays lines 1, 3, 4 and 5 in this order, in a single command, with the snapshot taken
before it, machine switched off ([installeur.md](installeur.md), "A single command: `full-upgrade`"). The table applies
when they are typed one by one, which is required if `MDB_WORK` is not the default.

**No restart of the machine between `before` and `upgrade`.** When the machine starts, Zimbra starts again, with
10.1: the files change, and the marker no longer holds. If this happens: `zmcontrol stop` as zimbra, then
`abandon`, `cleanup --force` and `before` again.

## Before the day

1. **The test copy.** The migration is played first on a clone of the node, up to and including `after`. The durations are measured there: the slow
   shutdown and the copy in `before`, then `install.sh` and `mariadb-upgrade` in `upgrade`. During
   `mariadb-upgrade`, `install.sh`'s 90-minute bound is suspended; its own is `MARIADB_UPGRADE_MAX_MIN`,
   720 minutes by default, and nothing is stopped at either of them (docs/installeur.md, "`install.sh` under watch"
   and "MariaDB from one major version to the next"). It is set to at least three times the duration measured on the
   clone. The duration depends mostly on the number of tables, hence on the number of mailbox groups. On the clone, the
   return by snapshot is also played.
2. **`check`** on the node, Zimbra running. It changes nothing, and reports:
   - the versions, and the state files of the data directory;
   - the space: **2 × the data directory + 1 GiB** is needed in the work directory, for the cold
     copy and the dumps. By default, it is `/var/tmp/migration-mariadb-11.4`; `MDB_WORK=<directory>` puts it
     elsewhere, on another disk for example;
   - the `my.cnf` options that `zmmycnf` does not write, in the sections the server reads (`[mysqld]`,
     `[server]`, `[mariadb]` and their versioned variants), and any `!include` line.
     `zmmycnf` writes only options that 11.4 accepts. Another option, added by hand, can prevent it
     from starting ("unknown variable"). Each one is to be checked against 11.4 before the window;
   - `sql_mode`, if an administrator has changed it;
   - a marker, a copy or a copy of `my.cnf` left over from a previous run.
3. **The snapshot** must cover the disk of the data directory and that of `/opt/zimbra`. The cold copy is
   taken **after** the snapshot. Going back to the snapshot therefore erases it, if it is on a disk the snapshot covers.

## Steps

```sh
# 0. The days before, Zimbra running:
outils/mariadb/migration-11.4.sh check
# 1. On the day, in tmux or screen:
installeur/fluid-ng-installer prepare-upgrade /root/fluid-ng.conf
#    It says: "MariaDB changes major version (10.1.25 -> 11.4.13-…): take the machine's snapshot now, then run the
#    first part of the migration […], without restarting"
# 2. The machine's snapshot.
# 3.
outils/mariadb/migration-11.4.sh before          # ends with "ok before : …"
# 4. Without restarting the machine:
installeur/fluid-ng-installer upgrade /root/fluid-ng.conf
# 5.
outils/mariadb/migration-11.4.sh after           # ends with "ok after : …"; read each ALERT
# The checks from ADMIN_NETWORKS, then the decision:
# 6.
installeur/fluid-ng-installer reopen /root/fluid-ng.conf
# 7. A few days later:
outils/mariadb/migration-11.4.sh cleanup
```

Each command, except `check` and `status`, writes its log in the work directory: `<command>.log`.
It also writes its one-line verdict in `<command>.fin`. `status` says at any time where the node stands:
the versions, the state files, the marker and the latest verdicts.

### `before`

It refuses, changing nothing, if any of these conditions is not met:
- `zimbra-mariadb` 10 is installed;
- Zimbra is stopped;
- `mysql_upgrade_info` is there, and `mariadb_upgrade_info` absent. `prepare-upgrade` writes `mysql_upgrade_info` if it is
  missing;
- there is no marker, no cold copy, no `my.cnf.pre-mariadb-11.4`, and no MariaDB server running;
- the antispam has no active database;
- there is enough space.

Then, in order:

1. **10.1 alone**, by `mysql.server start` as zimbra, the way Zimbra starts it. A crash recovery in
   the log stops everything: the previous shutdown was not clean.
2. **The surveys**, in the work directory. They are names and numbers, with no data at all:
   - the variables: `sql_mode`, character set, collation, `explicit_defaults_for_timestamp`,
     `lower_case_table_names`, default engine;
   - the databases and the tables;
   - the exact number of rows of each table;
   - the number of items per mailbox and per type;
   - the database accounts;
   - a **fingerprint of each table**. It is the number of rows, and the sum of a 60-bit digest of each
     row: all the columns in hexadecimal, the `TIMESTAMP`s read in UTC. It is computed by the server, and
     depends neither on its version, nor on the order of the rows, nor on the dump tool.
3. **The dumps**: each application database, then the `mysql` schema and the privileges of each account. The privileges
   contain password hashes: they are stored in `secret/`, mode 0700. They are used only as a
   last resort.
4. **`my.cnf`.** 11.4 has other defaults than 10.1:
   - its `sql_mode` adds `STRICT_TRANS_TABLES` and `ERROR_FOR_DIVISION_BY_ZERO`;
   - its `explicit_defaults_for_timestamp` goes from 0 to 1.

   `before` reads 10.1's `sql_mode` and writes it into the `[mysqld]` section, with
   `explicit_defaults_for_timestamp = 0`, through `zminiutil` as zimbra. On a `my.cnf` that came from `zmmycnf`, the value
   read is `NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION`, the one `zmmycnf` writes for new installations.
   Any other value means an administrator changed it: `before` keeps theirs, and reports it as an ALERT.
   The original is kept in `my.cnf.pre-mariadb-11.4`.
5. **The slow shutdown**: `SET GLOBAL innodb_fast_shutdown = 0`, read back, then `mysqladmin shutdown`. `before` then waits
   for the process to end, with no bound, with one line per minute. A slow shutdown merges the change buffer and purges the undo
   logs. 11.4 thus starts from files that need no
   recovery. `mysql.server stop` is not used here: it returns after `zimbra_mysql_shutdown_timeout`
   × 2 seconds (two minutes by default), whether the server has stopped or not. The shutdown log must
   have no `[ERROR]`, and end with "Shutdown completed; log sequence number" then "Shutdown complete".
6. **The cold copy**: `cp -a` of the data directory to `copie-10.1`, in the work directory. The
   copy's manifest (the sha256 of each file, sorted by path) must equal that of the directory. A symbolic
   link in the data directory stops `before` before the copy: `cp -a` would copy the link, not
   what it points to.
7. **The marker**, written last ("The marker", below).

### `upgrade`

This is the installer's command (docs/installeur.md, "Upgrading an installation"). For MariaDB:
- `prepare-upgrade` noted the version jump in `etat` (`MDB=<tables> -> <target>`);
- `upgrade` checks the marker **before any change**. Without a valid marker, it refuses, and the state stays
  `prepared`;
- `install.sh` installs the v1 packages, then `zmsetup` runs `zmupgrade`. The latter starts 11.4 and runs
  `mariadb-upgrade` as zimbra, with the root password in an options file readable by zimbra only
  (zm-build 0006). A failure stops the upgrade, and the way back is the snapshot.

### `after`

On 11.4, the clients are called by their MariaDB names (`mariadb`, `mariadb-dump`, `mariadb-check`,
`mariadb-admin`, `mariadb-upgrade`): the old names still work, but 11.4 reports them as deprecated at every call.

1. **The state of the tables**: `mariadb_upgrade_info` must exist, at the package's version. If it does not belong to
   zimbra, it is an ALERT: the next `mariadb-upgrade`, run as zimbra, could not rewrite it.
2. **MariaDB's log since the end of `before`**:
   - an "unknown variable" or "unknown option" line is a FAILURE;
   - so is a crash recovery;
   - the `[ERROR]`s of the first start are listed. Those in the next paragraph are expected.
3. **MariaDB alone**: `zmcontrol stop`, then `mysql.server start`. This start must happen without any `[ERROR]`.
4. **The checks**:
   - `mariadb-check --all-databases --check`, with no error or warning;
   - a second `mariadb-upgrade`, as zimbra, which must answer "already upgraded";
   - `mysql.user` is a view on `mysql.global_priv`;
   - Zimbra's account logs in with the password from `localconfig`.
5. **The surveys compared with those of `before`.**
   - **FAILURE** if: a database or a table is missing or extra; a database account has disappeared; `sql_mode` or
     `lower_case_table_names` have changed; `explicit_defaults_for_timestamp` is not 0.
   - **ALERT**, to be read: different row counts, items per mailbox or fingerprints; an extra account other than
     `mariadb.sys@localhost`; a character set, collation or default engine changed; a systemd unit that
     has failed and had not before (`failed-*.txt`, to be read with `systemctl status <unit>`,
     nothing without systemd).
     Zimbra ran between the two surveys, since `upgrade` restarts it: its own writes, the purge
     for example, change a few rows without the migration being at fault. Before reopening, compare the reported
     rows with the `*-avant.txt` and `*-apres.txt` files.
6. **Zimbra restarted** by `zmcontrol start`, and all its services running. Then, 30 seconds later, the
   SQL errors of `mailbox.log` since that start (ALERT).
7. Without a FAILURE, **the marker is erased**, and `after` ends with `ok after`. With a FAILURE, do not reopen: the
   way back is the snapshot. The marker stays, and `fluid-ng-installer reopen` refuses as long as it is there.

### What MariaDB's log shows, and is expected

At the first start of 11.4 on the 10.1 files, before `mariadb-upgrade`, the system tables are still
those of 10.1. The log says so:
- `[ERROR] Incorrect definition of table mysql.event` (two lines), then `Event Scheduler: … Disabling the Event
  Scheduler`;
- `[ERROR] … Unexpected length of mysql.innodb_table_stats.table_name`;
- `[Warning] … Fetch of persistent statistics requested for table mysql.gtid_slave_pos …`, on the same statistics
  table;
- `[Warning] InnoDB: Cannot change innodb_undo_tablespaces=3 because previous shutdown was not with
  innodb_fast_shutdown=0`. This message appears even after `before`'s slow shutdown, which 10.1's log proves
  ("Shutdown completed; log sequence number" with no `[ERROR]`): it says nothing about that shutdown. The undo
  logs stay in `ibdata1`, as in 10.1, with no effect on the data;
- `InnoDB: Upgrading redo log`: the conversion of the redo log.

`mariadb-upgrade` upgrades these tables. At the next start, the one in `after`, there is no `[ERROR]` left.
Its output (`mysql_upgrade.out`, in zimbra's temporary directory) also says "The user specified as a
definer ('mariadb.sys'@'localhost') does not exist". The `sys` views are checked before this
account is created. The account exists at the end, and `after` checks that it is there.

## The marker

`/opt/zimbra/db/mariadb-11.marque`, owned by root, mode 0644. It is a file, never a link, and it is outside the data
directory. `before` writes it last, through a temporary file in the same directory then `mv`: it is never read
half-written. It contains no secret:

```
MDB_FORMAT=1
MDB_TABLES=10.1.25-MariaDB
MDB_DATADIR=/opt/zimbra/db/data
MDB_COPIE=/var/tmp/migration-mariadb-11.4/copie-10.1
MDB_MANIFESTE=<sha256 of the cold copy's manifest>
MDB_ARRET_LENT=<end of the slow shutdown, in UTC>
```

It is valid if:
- it is a file owned by root, not a link, and its first line is exactly `MDB_FORMAT=1`;
- `MDB_DATADIR` is the data directory from `localconfig`;
- `MDB_TABLES` equals the state file of that directory;
- no `mysqld` or `mariadbd` is running;
- nothing in the data directory is newer than it;
- the `MDB_COPIE` copy exists;
- for `upgrade` only: it is newer than the closing of access by `prepare-upgrade`.

The `preinst` of `zimbra-mariadb` 11.4 reads the same marker, as a second lock, for an `apt-get` that would install 11.4
outside the installer: without a valid marker, it refuses.

The manifest is not recomputed at each check: it is written in the marker so it can be found again. `/opt/zimbra/db`
belongs to zimbra: zimbra can erase the marker, but cannot make one that is owned by root. `after` erases it once
its checks have passed, and `abandon` does too.

## Rollback

| When | Rollback | What is lost |
|---|---|---|
| **Before `upgrade`** | `migration-11.4.sh abandon` puts `my.cnf` back and erases the marker. It also stops 10.1, if `before` stopped on the way leaving it started. Then `fluid-ng-installer reopen`: GA.10 restarts on 10.1 | nothing |
| **During or after `upgrade`, before `reopen`** | **the snapshot** | nothing: access was closed, and incoming mail waits at the senders |
| **After `reopen`** | the snapshot, if 11.4 is unusable; otherwise, fix forward | everything written since the reopening (below) |

**The cold copy, a fallback for the database alone.** It serves if the snapshot is missing, or if the database upgrade is to
be replayed alone. These are the 10.1 files just after the slow shutdown. To put it back in place (with
`MDB_WORK`, its directory in place of `/var/tmp/migration-mariadb-11.4`):

```sh
su - zimbra -c 'zmcontrol stop'          # then check that no mysqld or mariadbd is running
mv /opt/zimbra/db/data /opt/zimbra/db/data.echec-$(date +%Y%m%d-%H%M)
cp -a /var/tmp/migration-mariadb-11.4/copie-10.1 /opt/zimbra/db/data
(cd /opt/zimbra/db/data && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum) \
  | cmp - /var/tmp/migration-mariadb-11.4/manifeste-copie.txt && echo "copy restored, manifest identical"
```

These are 10.1 files:
- the installed 11.4 can take them up as `upgrade` did: `mysql.server start`, then `mariadb-upgrade` as
  zimbra;
- a 10.1 reads them again only with the GA.10 packages, which only the snapshot puts back.

**After `reopen`**, going back to the snapshot loses:
- the mail received and the users' changes since the reopening;
- the consistency between the store and the database: the blobs of these items stay in the store, with no row in the database;
- the accuracy of the index: it knows items that no longer exist, and the affected mailboxes must be reindexed
  (`zmprov rim <account> start`);
- the clients' synchronisation state (EAS, IMAP): it goes back, and the clients must resynchronise;
- the consistency of the redolog, which contains operations beyond the database.

This is why `reopen` is the point of no return, and `after` comes before it.

## `cleanup`

A few days after `reopen`, once the node is judged healthy, `cleanup` erases:
- the work directory: the cold copy, the dumps, `secret/` and the surveys;
- `my.cnf.pre-mariadb-11.4`.

It requires that 11 be installed, that the marker be erased, and that `after` have ended with `ok`. After an
`abandon`, it is run with `cleanup --force`, and only if `my.cnf` has been put back.

## Secrets

No password is displayed or passed on the command line. `migration-11.4.sh` reads `mysql_root_password` and
`zimbra_mysql_password` from `localconfig`, then writes them to options files with mode 0600:
- in `secret/`, owned by root;
- for the second `mariadb-upgrade` run as zimbra, in `/opt/zimbra/data/tmp/migration-mariadb`, mode 0700, owned by
  zimbra.

These files are erased at the end of each command, even on failure. The logs keep no output line
that contains "passw".

## The test

```sh
ZM_CORE_UTILS=<zm-core-utils with our patches> ZM_BUILD=<zm-build with our patches> ZM_DB_CONF=<zm-db-conf> \
  outils/mariadb/essais/migration.sh <work> <10.1 packages> <11.4 packages>
```

In a disposable container, as root, without network, it installs the 10.1.25 packages, builds a node reduced to MariaDB
(`localconfig`, `mysql.server`, `zmcontrol`), and fills a test data directory: the zm-db-conf schema, eight mailboxes,
accented texts. Then it plays:
- `check`, and a `my.cnf` option that `zmmycnf` does not write;
- `before`, the installer's check of the marker (refusal without a marker, pass with one, refusal after a restart
  of 10.1), `abandon`, `cleanup` and `before` again;
- the 11.4 packages with their dependencies, then `startSql` and `doMysqlUpgrade` from `zmupgrade`;
- `after`, and the installer's check, which no longer asks for a marker;
- `cleanup`.

Each check comes out as `CONFORME` or `ÉCART`. Without `<11.4 packages>`, it stops before `upgrade`.

## Sources

- [mariadb-11.4.md](mariadb-11.4.md): the 11.4 package recipe, the `my.cnf` of new installations, zm-build
  0006.
- [installeur.md](installeur.md): "Upgrading an installation", "MariaDB and `mysql_upgrade`",
  "Closing during an upgrade", "Rollback", and "MariaDB from one major version to the next", for
  the refusal of `upgrade` without the marker.
- MariaDB 10.1.25 and 11.4.13, sources: `client/mysql_upgrade.c` (the state files), `sql/sys_vars.cc` (the
  defaults of `sql_mode` and `explicit_defaults_for_timestamp`).
- MariaDB, "Upgrading Between Major MariaDB Versions" (mariadb.com): the in-place upgrade, then
  `mariadb-upgrade`.
- zm-core-utils 10.1.21, with our patches: `mysql.server`, `zmmycnf`, `zminiutil`, `zmmysqlcnf` (the tools'
  options file).
- zm-db-conf 10.1.21: `db.sql` and `create_database.sql`, for the test's data directory.
- The container test: [`outils/mariadb/essais/`](../outils/mariadb/essais/).
