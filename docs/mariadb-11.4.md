# MariaDB 11.4: migration plan

Plan of 2026-11-09, requested with batch 15. Nothing is built or changed. It follows "MariaDB: leaving 10.1" in
`docs/inventaire-tiers.md`, whose findings it takes up without repeating them. What is marked **established** was
read in the source of 11.4.13 (`mariadb-11.4.13.tar.gz`, 221,118,336 bytes, sha256
`1bb254b106d0a7ca871cfa18fa6e18d4b80a7430f9ec9d1571ec4271a13def96`, the one given by
`downloads.mariadb.org/rest-api`), of 10.1.25 and of the Zimbra repositories at 10.1.21 with our patches.
**Assumed** means: to be confirmed by a test.

## In brief

- **Version**: 11.4.13, released 2026-08-22, maintained until 2029-05-29. There is no newer 11.4.
- **Three recipes**: mariadb is rewritten, postfix and perl-dbd-mysql are rebuilt. The build image takes
  `libfmt-dev`.
- **Two Zimbra repositories**, zm-core-utils and zm-build, plus our installer. The changes concern account
  creation, the SQL mode and the `mysql_upgrade` state file.
- **Data migrates in place**, at the first start of 11.4, through `mariadb-upgrade`. Rollback goes through the VM
  snapshot or a copy of `/opt/zimbra/db/data`: 10.1 does not read files written by 11.4.
- **Seven steps**, each with its test. The VM comes last. The project gets a separate release, after the one for
  batch 15.
- **Seven decisions** remain to be made, listed at the end.

## What 11.4 changes for us

Everything is **established** in the source.

| Item | 10.1.25 | 11.4.13 | Consequence |
|---|---|---|---|
| Client library | `libmysqlclient.so.18` | `libmariadb.so.3` (Connector/C 3.4.10), with the links `libmysqlclient.so` and `libmysqlclient_r.so` (`CONC_WITH_MYSQLCOMPAT`) | the soname changes: postfix and DBD-mysql are rebuilt, and the shlibs is rewritten |
| Symbol versions | the classic API in `libmysqlclient_18` | the same API in `libmysqlclient_18`, the rest in `libmariadb_3` | a binary linked against 10.1 would find its symbols in `libmariadb.so.3` (see "Decisions", point 2) |
| Aria | off (`-DPLUGIN_ARIA=NO`) | mandatory (`MANDATORY`): 25 system tables are in Aria, including `mysql.global_priv` | remove the option |
| Accounts | table `mysql.user` | view over `mysql.global_priv`, where `Password` is an expression | the `UPDATE user SET password=…` of `zmresetmysqlpassword` no longer works |
| root at creation | no password | `unix_socket`, unless `--auth-root-authentication-method=normal` | with `normal`, `mysql_install_db` creates `root` on `localhost`, on the host name, on `127.0.0.1` and on `::1`, with no password, as `zmmyinit` expects |
| State file | `mysql_upgrade_info` | `mariadb_upgrade_info`; `mariadb-upgrade` deletes the old name (`open_mysql_upgrade_file`) | patch 0006 of zm-build and the installer must read and write the new name |
| `mysql_upgrade --version` | `… Distrib 10.1.25-MariaDB, …` | same format (`Ver %s Distrib %s, for %s`) | nothing: the expression in 0006 and in the installer still fits |
| Program names | `mysql*` | `mariadb*`, with `mysql*` links (`symlinks.cmake`); `mysql_install_db` stays in `share/mysql/scripts` | nothing. Only the scripts (`mysql_install_db`, `mysqld_safe`…) write "Deprecated program name" to stderr, not the C clients |
| Parser | pre-generated | pre-generated (`sql/yy_mariadb.cc`, `yy_oracle.cc`) | no bison in the image |
| Downloads at build time | none | libfmt 12.2.0 and PCRE2 10.47 from GitHub (`ExternalProject_Add`), in `auto` mode, if they are missing | `-DWITH_LIBFMT=system -DWITH_PCRE=system`. The chain has no network, so their absence would fail anyway, but the option says so |
| Embedded engines | a few, switched off by the recipe | DuckDB (`storage/duckdb`, 16,256 files of the archive), RocksDB, ColumnStore, S3, Mroonga, Spider, CONNECT, OQGraph… | switch them off one by one |
| LTO | switched off by our patch 0025 | MariaDB's `debian/rules` enables it ("LTO is generally enabled", except ColumnStore) | build like MariaDB (point 5) |
| TLS | embedded yaSSL (patch 0031) | `WITH_SSL=system`, with `CMAKE_PREFIX_PATH` pointing to our OpenSSL (`cmake/ssl.cmake`) | no more OpenSSL copy in `lib/mysql` |
| `MARIADB_VERSION_ID` | absent from the client headers | defined (`mariadb_version.h`) | postfix's `mariadb-10.1-escape-string.patch` becomes irrelevant |

## The recipes

### mariadb (no. 66 in build-order): rewritten

- `versions.def` moves to 11.4.13, and the source is pinned in `outils/miroir/fichiers.json`. MariaDB signs the
  archive: the API signature is made with key `177F4010FE56CA3336300305F1656F24C74CD1D8`. We verify it with `gpgv`
  before pinning, as for CPAN.
- `patches/mariadb.patch`, which fixes `xbstream.c` of 10.1, goes away.
- `debian/rules`:
  - `cmake` takes:
    - `-DWITH_SSL=system -DCMAKE_PREFIX_PATH=OZC`, for zimbra-openssl;
    - `-DWITH_PCRE=system -DWITH_LIBFMT=system`, `-DWITH_WSREP=OFF`, `-DWITH_SYSTEMD=no`, `-DWITH_UNIT_TESTS=OFF` and
      `-DWITH_EMBEDDED_SERVER=OFF`;
    - the `-DPLUGIN_<name>=NO` entries for the engines above, and `AUTH_PAM`, `AUTH_GSSAPI`, the `PROVIDER_*`;
    - the `INSTALL_*` paths of 10.1, unchanged, since `zmmyinit`, `mysql.server` and `zmmycnf` assume them.
  - `-DPLUGIN_ARIA=NO` goes away, and `override_dh_auto_install` no longer recreates the `libmysqlclient_r` links.
- `debian/control`:
  - `zimbra-openssl-dev` is requested at the repository's version (3.5.9);
  - `libfmt-dev`, `libpcre2-dev`, `libncurses-dev` and `zlib1g-dev` are added.

  fmtlib is 8.1.1 in jammy and 9.1.0 in noble, in universe, both more than 8 days old. They have `fmt/args.h`,
  which the test in `cmake/libfmt.cmake` requires (**assumed** until configure).
- **Packages**:
  - the shlibs becomes `libmariadb 3 zimbra-mariadb-lib (>= VERSION-ITERATION)`;
  - zimbra-mariadb-lib ships `libmariadb.so.3*` and `lib/plugin`, the client plugins;
  - zimbra-mariadb-dev ships the headers, `mysql_config`, `mariadb_config` and the `libmysqlclient.so` links.
- The handling of binaries linked against 10.1 is settled by `Breaks` or by a compatibility link: that is point 2.

### postfix (no. 73): rebuilt

- The Makefile loses `postfix_mysqlclient_lib`, which rewrote `libmariadb.so.3` into `libmysqlclient.so*` (taken
  over from bd9905d).
- The series loses `mariadb-10.1-escape-string.patch`.
- All the daemons link the client library (`-DHAS_MYSQL`). Their `NEEDED` becomes `libmariadb.so.3`, and
  `dh_shlibdeps` derives the dependency on zimbra-mariadb-lib from it.

### perl-dbd-mysql (no. 179): rebuilt, and to be moved up to 4.055

- 4.050 builds against Connector/C 3: Debian 12 builds it that way (`4.050-5`, `default-libmysqlclient-dev`, which
  is MariaDB's).
- The 4.05x branch is still published for MariaDB:
  - 4.054 (2025-08-03) fixes the build with MariaDB (`mysql_real_escape_string_quote`);
  - 4.055 (2026-02-23) fixes a TLS version check with Connector/C.
- 5.x targets only MySQL 8 (Changes of 5.001: "Only support MySQL 8.x"). It is excluded.
- Recommendation: 4.055, verified like the other modules of the 4 family (`CHECKSUMS` signed by PAUSE, MetaCPAN).

### What does not move

- perl-innotop is pure Perl.
- The umbrella packages set only minimums: zimbra-core-components (`zimbra-mariadb-lib (>= 10.1.25…)`) and
  zimbra-mta-components (`zimbra-mariadb (>= 10.1.25…)`).
- The JDBC client (mariadb-java-client 2.4.3, in zm-mailbox) speaks the same protocol. To be tried on the VM.

## On the Zimbra side

### zm-core-utils

- `zmmyinit` and `zmantispamdbinit`: `mysql_install_db` receives `--auth-root-authentication-method=normal`. The
  `DROP USER ''@…` of `zmmyinit` fails harmlessly: 11.4 no longer creates anonymous accounts. It can be kept for
  10.1, or removed.
- `zmresetmysqlpassword`: under `--skip-grant-tables`, `FLUSH PRIVILEGES`, then `ALTER USER … IDENTIFIED BY` or
  `SET PASSWORD FOR`, in place of the two `UPDATE user` statements (**assumed**, from MariaDB's documentation; to
  be tried). The rest of our patch 0003, the password on standard input, does not change.
- `zmmycnf` and `zmantispammycnf` write `sql_mode = NO_ENGINE_SUBSTITUTION,NO_AUTO_CREATE_USER`, the default of
  10.1: see point 3.
- `mysql.server` and `antispam-mysql.server` do not change. `mysqld_safe` and `--ledir` lead to `mariadbd`.

### zm-build

- `zmupgrade.pm`: one step in `%updateMysql`, for servers coming from 10.1. It writes `sql_mode` into `my.cnf`, and
  neutralizes the removed options an administrator may have added (list in the inventory).
- Patch 0006:
  - `markMysqlUpgraded` writes the file that the installed `mysql_upgrade` reads, that is `mariadb_upgrade_info`
    from 11 on;
  - `doMysqlUpgrade` keeps its return-code check and its wait for the server.

### Our installer

- `mysql_info_file` takes `mariadb_upgrade_info` if it exists, otherwise `mysql_upgrade_info`. The `prepare-upgrade`
  check still compares the file's version with that of the installed server.
- `prepare-upgrade`, when the archive changes MariaDB's major version:
  - a slow shutdown (`SET GLOBAL innodb_fast_shutdown=0`) before `zmcontrol stop`;
  - depending on point 7, a copy of `db/data`, with the matching space check.
- `docs/installeur.md` ("MariaDB and `mysql_upgrade`") and the test `installeur/essais/mise-a-jour-conteneur.sh`
  are updated accordingly.

## Data migration

The inventory describes the transition: the old `mysql.user` read while `global_priv` is missing, then conversion
by `mariadb-upgrade`. One point is added: `mariadb-upgrade` checks all tables (`mysqlcheck --check-upgrade`),
including those of every `mboxgroup*` database. Its duration is to be measured on a copy of a loaded server.
No MariaDB page covers the jump from 10.1 to 11.4 in particular: test 5 below covers it before the VM.

## Steps and tests

1. **Image**: `libfmt-dev` in `DEPENDANCES` of `Containerfile.tiers`, a new image, and `releve.py` against it.
2. **mariadb recipe**, built in both suites. We check:
   - no undeclared link;
   - the `NEEDED` entries: `libmariadb.so.3`, zimbra-openssl's `libssl.so.3`, `libpcre2-8.so.0`, and no more
     `libmysqlclient.so.18`;
   - the `DW_AT_producer` entries;
   - no DuckDB, RocksDB or ColumnStore file in the packages.
3. **postfix and perl-dbd-mysql**, rebuilt. In a container:
   - `postconf -m` lists `mysql`;
   - `DBD::mysql` connects to a server started locally;
   - `ldd -r` is clean.
4. **Fresh installation, in a container**:
   - the `zmmyinit` sequence;
   - the zm-db-conf schema (`db.sql`, `create_database.sql`);
   - `CREATE PROCEDURE`, and `@@sql_mode`;
   - passwords through `zmmypasswd` and through the new `zmresetmysqlpassword`.
5. **Migration, in a container**:
   - a data directory made by our 10.1.25, with the Zimbra schema and rows, then a slow shutdown;
   - the 11.4 packages in its place, and `mariadb-upgrade` with the password in an options file, as in 0006.

   We check:
   - `mysql.global_priv` exists, and root and zimbra sign in with their old passwords;
   - row counts are the same, and `CHECK TABLE` is clean;
   - `mariadb_upgrade_info` is written, `mysql_upgrade_info` is gone, and a second run answers "already upgraded".

   Rollback is tried too: with the copy put back in place, 10.1 restarts.
6. **Patches** of zm-core-utils, zm-build and the installer, with their tests:
   - `mise-a-jour-conteneur.sh`;
   - `outils/zm-build/essais/mysql-upgrade-conteneur.sh`, adapted to the new file name.
7. **Test VM**. Update from the current GA, on 24.04 and 22.04, then:
   - mailboxd over JDBC: sign-in, send, search;
   - `zmdbintegrityreport`, `zmmysqlstatus` and `zmstat-mysql`.

Patch numbers are taken at the time of the work. Nothing in this project goes into batch 15.

## Decisions

1. **11.4.13**, or 10.11.19 as a fallback. The inventory recommends 11.4: 10.11 ends on 2028-02-16, and the work is
   the same give or take two lines.
2. **Binaries linked against 10.1 during the update.**
   - Recommended: `Breaks: zimbra-postfix (<< …), zimbra-perl-dbd-mysql (<< …)` on zimbra-mariadb-lib. apt then
     installs the three together, and there is nothing to maintain.
   - The other way: a `libmysqlclient.so.18` link to `libmariadb.so.3`. The symbol versions allow it (**assumed**;
     to be tried with the old postfix).
3. **The SQL mode.** Recommended: keep 10.1's mode. Zimbra sets no `sql_mode` on its connections, and strict mode
   would refuse what 10.1 truncated. Strict mode will be tried separately.
4. **DBD-mysql 4.055**, in this project.
5. **Compilation.**
   - LTO follows MariaDB's `debian/rules`, so it is enabled.
   - `-fno-lifetime-dse` is not carried over in 11.4: the recipe follows MariaDB's build.
6. **mariabackup** (`WITH_MARIABACKUP`, on by default). Nothing calls it in zm-core-utils, zm-db-conf or zm-build.
   Switching it off means one less tool to track; keeping it leaves the operator a hot backup.
7. **Rollback**: the VM snapshot, which `prepare-upgrade` already assumes, or in addition a copy of `db/data` made
   by the installer. The copy costs the size of the database, in space and in downtime.
