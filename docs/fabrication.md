# Building Fluid-NG

Design document, 2026-11-07. It describes how the distribution is built, tested and delivered, from the archive to the
test machine. Maintenance (watch, fixes, version upgrades) is in [maintenance.md](maintenance.md), installation in
[installeur.md](installeur.md).

## Principle: everything in house

Decision of the maintainer, 2026-11-07: everything is built and managed in house (repositories, build pipeline of every package), so that nothing depends on an upstream vendor.

Carbonio, the other Zimbra fork, works this way: its third-party packages are described in `zextras/carbonio-thirds`,
and built by its own tool (`yap`), for its own repository. We do the same:

- **Every input comes from us.** The sources, the Java cache, the third-party packages and the signing key are
  served by our mirrors. Zimbra's addresses appear only at the import step.
- **Upstream is an import.** We synchronise our mirrors as long as upstream publishes, and each synchronisation is
  reviewed like an external contribution. A build never fetches anything from Zimbra.
- **The source of truth is our branch.** The series under `sources/<repository>/<version>/` describe our difference from
  an upstream tag. The day we stop following, the `fluid-ng/<version>` branch of our mirrors carries on alone.
- **A build proves it.** The build container runs without a network, with our mirrors mounted read-only. If an input
  is missing, the build fails instead of fetching it elsewhere.

## What the build takes from Zimbra today

Surveyed on 2026-11-07 in our `zm-build` and in Zimbra's apt repository.

| Input | Where, today | Used for | To stop depending on it |
|---|---|---|---|
| Sources of the fifty or so `zm-*` repositories | `github.com/Zimbra` (`instructions/FOSS_remote_list.pl`) | the build | git mirrors of our own, `fluid-ng/<version>` branches |
| Bootstrap jars, then the Ivy cache | `files.zimbra.com/repository` (`build.pl` l. 320-325), Maven Central | the Java build | frozen cache of a successful build, served to the container without a network |
| Third-party packages: OpenSSL, OpenJDK, nginx, OpenLDAP, Postfix, MariaDB… | `repo.zimbra.com/apt/{87,1000,1010,onlyoffice-1010}` (`utilfunc.sh` l. 2105) | the installation | mirror of the `.deb` files and their sources, an apt repository of our own; zm-build patch 0005 ("Apt repository") |
| Key of the apt repository | `keyserver.ubuntu.com`, key `9BE6ED79` | `install.sh` | our key, delivered in the archive (patch 0005) |
| Document Server | ONLYOFFICE, pinned by SHA-256 (`paquets/zimbra-onlyoffice/amont.json`, `paquets/fluid-ng-office-ds/amont.json`) | `zimbra-onlyoffice`, `fluid-ng-office-ds` | mirror of the pinned artefacts |
| Update check | `www.zimbra.com/aus` (`zimbraVersionCheckURL`) | runtime | switched off by the installer (test S7) |
| Recipes of the third-party packages | `github.com/Zimbra/packages`, `zimbra-package-stub`, `nginx` (fork) | building them | git mirrors, then our branches |
| Sources of the third-party packages | from their authors: CPAN, GitHub, Apache, nginx.org… (171 Makefiles) | building them | tarballs pinned by SHA-256, served by our mirrors |
| OpenJDK 17.0.19 | `files.zimbra.com/downloads/openjdk/`, binary built at Zimbra | `zimbra-openjdk` | pinned mirror, then a JDK whose source is published (Temurin) |
| ClamAV database | `files.zimbra.com/downloads/clamav-database/` | `zimbra-clamav-db` | pinned mirror; `freshclam` updates it afterwards |
| Ivy resolver | Maven Central, Zimbra's Nexus, `files.zimbra.com/repository` (`zm-zcs/ivysettings.xml`) | the Java build | frozen cache; `files.zimbra.com` refuses listing, only the cache of a successful build is complete |

Survey of 2026-11-07 in `packages` (`dfd1fed9`): **no recipe checks the fingerprint of what it downloads**, several
use plain `http://`, and `openjdk-cacerts` takes `certdata.txt` from the tip of mozilla-central, which cannot be
replayed identically. Our recipes will pin every source. For `openjdk-cacerts`, our patch 0005 takes the `certdata.txt`
of a published NSS version (today 3.132, designated by its changeset). The copy that the recipe keeps in its directory
dates from 2021 and is not used: it would bring back authorities removed since then. Changing the store means
changing `NSS_CERTDATA_VERSION`, `NSS_CERTDATA_NODE` and `NSS_CERTDATA_DATE` in `versions.def` (patch 0008), and the
pin in `fichiers.json`, at each NSS version that touches the authorities. Patch 0006 keeps only the roots trusted for
TLS servers (`CKA_TRUST_SERVER_AUTH`), like Ubuntu's `ca-certificates`: Zimbra's recipe also took the roots reserved
for mail (S/MIME), that is 49 of the 169 roots of NSS 3.132, including old roots that are still widespread, such as
DigiCert Global Root CA. Java thus has the same trust as the rest of the system. An outgoing connection to a server
whose chain ends on a removed root fails in Java as it fails with curl.

Patch 0008 gives this same store to `zimbra-curl`. Its recipe ran `make ca-bundle`, which downloads the current
`certdata.txt` from Mozilla during the build, and fails without `LWP` or a network. The `ca-bundle.crt` now comes from
`mk-ca-bundle.pl -n` on the pinned source: 118 roots, as many as the Java cacerts, dated by the NSS changeset, so that
two builds give the same file. The same patch declares the three databases of `clamav-db` (`bytecode.cvd`, `daily.cvd`,
`main.cvd`), which the recipe copied without having declared them.

Patch 0009 applies to `zimbra-aspell` the Debian fix for CVE-2019-25051 (overflow in `objstack`), taken from
`debian/aspell` on salsa.debian.org (commit `ccf52d3d`, Debian 0.60.8-3; upstream `0718b375`, published in aspell
0.60.8.1), the way Debian does it: `patches/` then `debian/patches/series`.

Patches 0010 to 0019 are the first same-branch version upgrades drawn from the CVE inventory (`docs/inventaire-tiers.md`,
branch `inventaire-tiers`): OpenSSL 3.5.1 → 3.5.9, ClamAV 1.4.3 → 1.4.6, Unbound 1.17.1 → 1.26.2, libevent
2.1.12 → 2.1.13, memcached 1.6.21 → 1.6.45, libpng 1.6.23 → 1.6.59, ZeroMQ 4.1.4 → 4.1.7, OpenJDK 17.0.19 → 17.0.21
(0017), Jetty 9.4.57 → 9.4.58, net-snmp 5.8 → 5.9.5.2 (soname 35 → 45, only the package itself links to it). For the
JDK, files.zimbra.com has no 17.0.21: 0017 takes the portable build of Amazon Corretto 17.0.21.0.11, which adds to
17.0.21+9 the two out-of-cycle fixes of October 2026 (blocking of the compromised eMudhra intermediates, JDK-8395142
and JDK-8395690), which Temurin 17.0.21+9 does not have. Changing vendor means changing `JDK_VERSION`, `JDK_ARCHIVE`,
`JDK_ARCHIVE_ROOT` and `JDK_URL` in `versions.def`.

Patch 0020 opens the upgrades that require a review of the recipe: curl 7.49.1 (2016, 109 known CVEs) → 8.23.0.
libcurl keeps its soname (`libcurl.so.4`). The recipe explicitly disables the optional libraries that configure would
look for on the build machine (libidn2, libpsl, nghttp2, brotli, zstd), to keep the features of the 7.49.1 package.
Our two patches to `mk-ca-bundle.pl` are dropped (8.x does the same by itself), replaced by `mk-ca-bundle-date.patch`:
8.x discards the roots that are expired on the day of the build, the patch judges them at the date of the NSS data, so
that two builds give the same bundle. The study is in `docs/inventaire-tiers.md`, "Famille 2". Patch 0029 builds it
without GSS-API: curl can no longer use Heimdal since November 2025, and its configure stopped for lack of
`gssapi/gssapi_generic.h`. It is one feature fewer than the 7.49.1 package: no more Negotiate or Kerberos
authentication (HTTP, FTP, SOCKS5, SASL), which nothing in Zimbra asks of curl or libcurl.

Patches 0021 and 0022 go together: libxml2 2.9.4 → 2.15.4 (branches 2.13 and 2.14 are closed) changes soname
(`libxml2.so.2` → `libxml2.so.16`), and PHP 8.3.0 does not build with libxml2 ≥ 2.13 (php-src GH-14563), hence PHP
8.3.36. libxml2 and its dependants (clamav, cyrus-sasl, php) are published together. If httpd and PHP are removed in
favour of the Go spell checker, 0022 goes away.

Patch 0023 moves Postfix 3.6.14 → 3.10.14: only the 3.8 to 3.11 branches receive the 2026 fixes ("large SMTP
inputs", TLSA, SMTP smuggling). The 157 parameters that zmconfigd sets exist in 3.10; a `postfix reload` (restart by
`zmmtactl`) is required after the upgrade. Patch 0024 moves OpenLDAP 2.5.17 → 2.5.20, the last of the 2.5 branch,
soname unchanged; its shlibs file still named the 2.4 libraries, so that postfix, opendkim and perl-net-ldapapi did not
depend on zimbra-openldap-lib: this is fixed.

Patch 0025: the recipe builds MariaDB 10.1.25 with `-fno-lifetime-dse` and without LTO.

Patch 0026 backports into nginx 1.24.0 the upstream fixes for the four CVEs that Zimbra's configuration makes
reachable, out of 23 that affect this version (triage in `docs/inventaire-tiers.md`): CVE-2023-44487 (HTTP/2 rapid
reset), CVE-2026-97629 (uninitialised TLS ticket key), CVE-2026-1642 (injection before the TLS handshake to the
upstream), CVE-2025-23419 (TLS 1.3 resumption between names). Each patch takes the commit from github.com/nginx/nginx,
quoted in a DEP-3 header. The recipe then moves to nginx 1.30.6 (patches 0066 to 0069 of packages, 0010 and 0011 of
zm-nginx-conf, 0015 of zm-build): 0066 removes the four backports from the recipe, since 1.30.6 contains them, and
`docs/nginx-1.30.md` tells the rest.
Each source has been published for more than 8 days, verified by the upstream signature (or, lacking a signature, by
two channels: memcached against Fedora's dist-git, libpng and ZeroMQ against their signed tag) and pinned in
`fichiers.json`. The sonames do not change. `clamav-db` keeps its 1.4.3 databases (`CLAMAV_DB_VERSION`):
files.zimbra.com does not publish any for the later versions.

Patch 0030 gives ClamAV the Rust toolchain that it has required since 1.0. Zimbra's recipe installed it through rustup
(`install_rust_toolchain.sh`, in the `all` target), which the toolchain does not call, and its `control` did not name
it. The crates are in the archive (`.cargo/vendor`) and cargo builds offline (`--offline`, `CARGO_NET_OFFLINE`,
`CARGO_HOME` in `debian/`). In 1.4.6, `image` 0.25.9 and `zune-jpeg` 0.5.8 require rustc 1.85 and 1.87 (1.73 in
1.4.3), whereas Ubuntu's `rustc` and `cargo` are 1.75 in jammy as in noble: the recipe takes `rustc-1.89` and
`cargo-1.89`, published on 2026-04-09 in both suites, which the build image contains (`EN_COURS` of
`Containerfile.tiers`). `dh_clean` erases all `*.orig` files, including the 193 `Cargo.toml.orig` that cargo checks in
the crates: the recipe keeps them (`-XCargo.toml.orig`). rustc needs more than 1 GB of memory for the `rav1e` crate.

Patch 0031: the MariaDB recipe builds with `WITH_SSL=bundled`. `lib/mysql` carries no copy of OpenSSL 1.0.2. mysqld and
libmysqlclient link no libssl, export no SSL symbol, and look only in `lib`. Zimbra never asks MariaDB for TLS.

Patch 0032 moves MIME-tools 5.507 → 5.522 (2026-10-27): amavis passes all received mail through `MIME::Parser`, and
5.522 fixes nine CVEs that affect 5.507 (ambiguous parameter parsing, memory and processor exhaustion). The tests of
5.522 require Test::Deep (`libtest-deep-perl`, added to `EN_COURS` of `Containerfile.tiers`), and the Debian patch on
the MIME::QuotedPrint version, taken up by upstream, leaves the series. The study is in `docs/inventaire-tiers.md`,
"Famille 4".

Patch 0033 moves Compress-Raw-Zlib (2.103), Compress-Raw-Bzip2 and IO-Compress (2.093) together to 2.225: IO-Compress
2.225 requires the other two at the same version. Compress-Raw-Zlib is now built on the system zlib
(`BUILD_ZLIB = False`), patched by Ubuntu, as Debian does, and no longer on its own copy of zlib (1.2.12 in 2.103),
which amavis reached when decompressing gzip and zip attachments. The package depends on `zlib1g` by name.
Compress-Raw-Bzip2 keeps its bzip2 1.0.8, the same as Ubuntu's.

Patch 0034 repairs the build of Postfix 3.10 (0023), validated by reading only. The makedefs of 3.10 evaluates CCARGS
to probe the C23 `bool`, and the line breaks between apostrophes in the recipe turned them into arguments starting
with a space ("Please specify CC=... or CCARGS=... option to disable C23 bool"): CCARGS and AUXLIBS now go through make
variables, on one line. `dict_mysql` called `mysql_real_escape_string_quote()`, which MariaDB 10.1 does not have and
which its headers did not allow us to rule out (nor `MARIADB_VERSION_ID`): a patch goes back to
`mysql_real_escape_string()`, as in 3.6. Finally, the recipe copied libmysqlclient into `zimbra-postfix`, and dpkg
refused the package next to `zimbra-mariadb-lib`: it no longer delivers one, and depends on it.
In the recipe's `override_dh_auto_install`, `cd …/debian/tmp…/sbin` is alone on its line: the `rm -f` and
`ln -s sendmail mailq|newaliases` that follow run in the build directory, with no effect on the package. Nothing is
missing for all that: `conf/postfix-files` declares `mailq` and `newaliases` as links to `sendmail`, which
`postfix-install` creates, and the 3.10.14 package carries them like the 3.6.14 of the 1010 repository. Tried:
`newaliases` and `sendmail -bi` build the alias table, `mailq` goes through `postqueue`. No patch.

Patches 0035 to 0040 correct what our packages declare about the libraries they load (study:
`docs/dependances-tiers.md`).
- **0035** gives the shlibs of zimbra-openssl-lib the soname 3. Without it, dpkg-shlibdeps fell back to Ubuntu's
  libssl3, and a partial `apt-get install zimbra-curl` kept a zimbra-openssl-lib that was too old
  (`version 'OPENSSL_3.2.0' not found`).
- **0036** makes perl-berkeleydb depend on zimbra-bdb-lib.
- **0037 to 0039** restore the sonames of clamav, unbound, libevent and aspell.
- **0040** takes the slapd modules out of openldap's shlibs, and puts liblmdb back into links.

A corrected shlibs changes the Depends of a consumer only when it is rebuilt: the 18 recipes that link OpenSSL will
follow in the full pass.

Patch 0041 has HTML::Tagset (`libhtml-tagset-perl`) installed for the build of HTML-Parser on Ubuntu, as the recipe
does on RHEL: three tests load it (`t/linkextor-base.t`, `t/linkextor-rel.t`, `t/tokeparser.t`). It is removed after
the build, and the resulting package does not change.

Patch 0042 gives cluebringer (policyd) a pinned source. Its recipe cloned policyd and its awitpt submodule at every
build, on gitlab.devlabs.linuxassist.net: upstream is archived, and the address no longer serves the project. The
source is now Zimbra's source package for this version, taken from its signed 1010 repository. It is a native package,
with no `.orig`: the toolchain would not take it by itself, so it is pinned in `fichiers.json`. The 22.04 file serves
both suites; the 24.04 one differs from it only by `debian/changelog`.

Its tree is the one that the recipe assembled, compared blob by blob with the git trees:
- of policyd, at the `CLUEBRINGER_GIT` commit;
- of awitpt, the Perl library that policyd loads, at the head of its v0.0.x branch. This is the one that
  `update-git-modules` took, and not the commit that policyd records for the submodule.

Its `debian/` and `rpm/` are those of the recipe, which the build puts back. `make getsrc` takes the file from our
mirror of pinned files, never from the old address.

Patches 0043 and 0044 skip the tests that ask for what the build does not have, and only those:
- Mail-DKIM: DNS, in `t/policy.t` and `t/public_key.t`. These tests run if `DNS_TESTS` is set, the variable that
  `t/policy.t` already reads;
- TermReadKey: a terminal. The test counts seven skipped tests, as in 2.38.

`debian/rules` says why, in both recipes.

Patch 0045 takes the SpamAssassin rules published with 4.0.1 (`Mail-SpamAssassin-rules-4.0.1.r1916528.tgz`, on
archive.apache.org, signed by the key that `sa-update` uses). The recipe used to fetch the rules of the day through
`sa-update` at every build. It now puts them where `sa-update` put them, and verifies them with `spamassassin --lint`,
like it. `zimbra-spamassassin-rules` therefore carries the rules of the version, and a server updates them afterwards
through `sa-update` (`zmsaupdate`).

Patch 0046 removes the test `t/Issues/rt88915.t` from SOAP-Lite on Ubuntu, as the recipe already does for rpm
(`build_rpm`). This test loads Test::Warn, which no recipe provides: it died at compilation, and packaging with it.
The other 54 test files run, that is 871 tests, in both suites.

Patches 0047 to 0049 apply the recommendations of the studies (`inventaire-tiers.md`, `rrdtool.md`) that the maintainer
approved:
- **0047** takes amavis-logwatch, postfix-logwatch and prepflog out of `build-order` and out of the Depends of
  zimbra-core-components. Nothing called them. Their recipes stay.
- **0048** compiles Berkeley DB with `-fno-strict-aliasing`, like Fedora, as a precaution: it is on the mail path
  (DB_File, SpamAssassin's Bayes and TxRep databases), compiled with `-flto`. No defect is known.
- **0049** moves rrdtool to 1.11.0, without the graphing functions ("route 1" of `rrdtool.md`). Zimbra calls only
  `create`, `update`, `info` and `fetch`. librrd now requires only Ubuntu's glib, which the toolchain image installs
  (`libglib2.0-dev`). The soname goes from `librrd.so.2` to `librrd.so.8`, and `librrd_th` disappears. The source is
  published only on GitHub, without a signature: it is pinned in `fichiers.json`. libart, libpng and freetype, which
  only rrdtool's graphing required, leave `build-order`.

Patches 0050 to 0055 make step 2 of family 4 (`inventaire-tiers.md`). Each version is the latest published for at
least 8 days, and its source is verified against its author's `CHECKSUMS`, signed by PAUSE, and against MetaCPAN:
- **0050**: DBI 1.656 (2026-10-18), published by HMBRAND, as `.tgz`.
- **0051**: HTML-Parser 3.86 (2026-09-19), published by OALDERS. Two of its tests now load URI and HTTP::Headers,
  which 3.71 skipped. zimbra-perl-uri and zimbra-perl-http-message come later in `build-order`: the build therefore
  installs Ubuntu's `liburi-perl` and `libhttp-message-perl`, like HTML::Tagset (0041). The package does not change.
- **0052**: Net-DNS 1.57 (2026-09-01). Mail-SPF, Net-DNS-Resolver-Programmable and SpamAssassin, which come later in
  `build-order`, are rebuilt on it.
- **0053**: a new recipe, `perl-crypt-sysrandom` (Crypt-SysRandom 0.007, 2025-02-05), placed before
  `perl-crypt-saltedhash` in `build-order`, which grows to 187 recipes. It is pure Perl, and its dependencies are in
  Perl itself. 0.008 is less than 8 days old, and Ubuntu packages it only from 25.10.
- **0054**: Crypt-SaltedHash 0.12 (2026-05-23), published by RRWO, which requires Crypt::SysRandom. Its author marks the
  module as deprecated.
- **0055**: Mozilla-CA 20261020, published by LWP. It follows Mozilla's authority, with no manual removal (see
  `inventaire-tiers.md`, "Mise au point du 2026-11-09"). 20261105 is less than 8 days old.

Patch 0056 removes `libclamav_rust.a` from zimbra-clamav-lib. It is the static archive of the Rust part of ClamAV: the
build links it into `libclamav.so`, and nothing reads it at runtime. It had entered the package with Zimbra's upgrade
to 1.4.3. No other recipe is built with ClamAV's files, and no package contains it any more, in both suites.

Patches 0057 to 0060 remove httpd and PHP, which only Classic's spell checker used. It is now the module
`fluid-ng-spell` (`docs/fluid-ng-spell.md`):
- **0057** moves aspell to 0.60.8.3 (2026-10-28, signed by its maintainer, Kevin Atkinson). It fixes CVE-2026-75818,
  CVE-2026-75819, CVE-2026-75820 and CVE-2026-103658, as its ChangeLog says. The fix for CVE-2019-25051 that 0009 took
  from Debian has been in aspell since 0.60.8.1: 0057 removes it. libaspell and libpspell keep their soname, 15. The
  dictionaries do not have to be rebuilt: their compiled lists (`.rws`) are identical byte for byte, made by 0.60.8 or
  by 0.60.8.3. Test in jammy: 18 files for English, 4 for French and the one of aspell-zimbra. With the dictionaries
  made by 0.60.8, 0.60.8.3 finds the same mistakes and suggests the same words.
- **0058** makes zimbra-spell-components 2.0.24 the dictionaries' meta-package: it keeps the 23 `zimbra-aspell-*`,
  `zimbra-aspell-zimbra` and `zimbra-spell-base`, and loses `zimbra-httpd` and `zimbra-php`. `fluid-ng-spell` depends on
  it. apr, apr-util, httpd, php, apache-components and apache-base leave `build-order` (181 recipes). Their recipes
  stay. zimbra-spell and zimbra-apache, on the other hand, come from zm-build: its patch 0010 takes them out of the
  archive, and an upgrade purges them (`docs/installeur.md`, "Modules"). Its 0012, with zm-core-utils 0007, removes
  their control scripts, `zmspellctl` and `zmapachectl`, from `zimbra-core` (GA.8, `docs/fluid-ng-spell.md`). Its 0013
  also purges Zimbra's apr libraries, keeps zimbra-spell-components 2.0.24, and puts back at install a package whose
  purge dpkg refuses (GA.8, `docs/installeur.md`).
- **0059**: zimbra-spell-components 2.0.24 requires `zimbra-aspell-am`, `-sw`, `-zu`, `-af`, `-mg`, `-tn`, `-rw` and
  `-ny` at the version that their recipes build. These take the stub's default iteration
  (`VERSION-ITERATIONZAPPEND`), that is `1zimbra8.7b1`. The other dictionaries and `zimbra-aspell-zimbra` do not
  change. Checked on the packages of a pass on the workstation, in jammy and in noble, the 23 dictionaries, spell-base
  and spell-components: all the `zimbra-*` dependencies of spell-components are satisfied, which was not the case for
  the eight before 0059. The recipe tree is `10a0d43cdac539efd470c38bc3d6a5d87d94986e`.
- **0060**: zimbra-spell-components also requires `zimbra-aspell (>= 0.60.8.3-1zimbra8.7b1ZAPPEND)`, which brings
  `zimbra-aspell-lib` to the same version, and `zimbra-aspell-ca (>= 2.1.5.1-1zimbra8.7b1ZAPPEND)`. Without these
  bounds, a server that had Zimbra's aspell 0.60.8 and its `zimbra-aspell-ca` kept them: nothing asked for ours, and
  0.60.8.3 of 0057 did not arrive (GA.6 → GA.7 test machine, 2026-11-09). Its iteration moves to `1zimbra8.8b2`: at
  equal version, the package with the new dependencies would never replace the one that is installed. The recipe tree
  is `5caee58c53415d314c6a4c4837d75cba95be216b`.

Patch 0080 (GA 105) moves rsync from 3.4.1 to 3.5.2, published on 2026-11-03. It is a security update: versions 3.4.2
to 3.5.2 fix the advisories published against 3.4.1. Zimbra uses rsync as a client (`zmrcd`, between servers, over
ssh), never as a daemon.
- The source is pinned in `fichiers.json`, with its signature: the subkey of Zen Dodd, which `rsync.samba.org` gives
  for the releases since 3.5.1.
- The `configure` of 3.5 stops without libidn2. The recipe therefore passes `--disable-idn`, and so keeps what 3.4.1
  did, which had no IDN.
- No recipe is built with rsync. zimbra-core-components still requires it as `>= 3.4.1`, and the installer's upgrade
  upgrades the package like any package behind the repository.
- The protocol moves to 33 and negotiates with the earlier versions.
- Tested in the toolchain image, in jammy and in noble: the real build, the package fields, the dynamic links, then
  local transfers and transfers over a channel, against 3.5.2 and Ubuntu's rsync 3.2.7, all identical.
- The recipe tree is `150bbe7d532c46f4881f4cbbfef67d342181d8eb`.

Patch 0081 (GA 105) takes Erlang and RabbitMQ out of `build-order`. They served only Zimbra's `zimbra-onlyoffice`, an
optional package of `install.sh` taken from its `onlyoffice-1010` repository, which we do not deliver. Document editing
goes through `fluid-ng-office-ds`, which requires neither.
- No package of the recipes, of Zimbra's 1010 index or of the GA archive depends on them. Only
  `zimbra-rabbitmq-server` depends on `zimbra-erlang`.
- The toolchain no longer builds them, and the repository no longer carries them. Their recipes stay.
- A zcsplus server that has them loses them at migration, with our `zimbra-onlyoffice`, unless another package
  depends on them: see `migration-zcsplus.md`. Elsewhere, a server that has them keeps them.
- The recipe tree is `b539237d8feb41ff76efd4d4f615cd06331d6b0d`.

Patches 0082 to 0103 (GA 106) are the maintenance of the Perl modules: they upgrade the recipes that had CPANSA
advisories (`inventaire-tiers.md`, "Famille 4"). One patch per recipe, in dependency order. Each upgrade takes the
latest version published for at least 8 days, not only the first one that fixes.

| Patch | Recipe | Version |
|---|---|---|
| 0082 | perl-archive-zip | 1.53 → 1.68 |
| 0083 | perl-convert-asn1 | 0.27 → 0.34 |
| 0084 | perl-data-uuid | 1.221 → 1.227 |
| 0085 | perl-net-cidr | 0.18 → 0.27 |
| 0086 | perl-net-cidr-lite | 0.21 → 0.24 |
| 0087 | perl-socket | 2.020 → 2.043 |
| 0088 | perl-dbd-sqlite | 1.48 → 1.78 (embedded SQLite 3.51.1) |
| 0089 | perl-crypt-openssl-bignum | new, 0.09, required by RSA 0.41 |
| 0090 | perl-crypt-openssl-rsa | 0.33 → 0.41 |
| 0091 | perl-config-inifiles | 2.86 → 3.003000 |
| 0092 | perl-http-date | 6.02 → 6.08 |
| 0093 | perl-mime-base32 | new, 1.303, required by URI 5.40 |
| 0094 | perl-uri | 1.69 → 5.40 |
| 0095 | perl-clone | new, 0.51, required by HTTP-Message 7.04 |
| 0096 | perl-try-tiny | new, 0.32, required by libwww-perl 6.83 |
| 0097 | perl-http-message | 6.11 → 7.04, required by libwww-perl 6.83 |
| 0098 | perl-net-http | 6.09 → 6.24, required by libwww-perl 6.83 |
| 0099 | perl-http-daemon | 6.01 → 6.17 |
| 0100 | perl-libwww | 6.13 → 6.83 |
| 0101 | perl-file-sharedir | new, 1.118, required by XML-Parser 2.59 |
| 0102 | perl-xml-parser | 2.44 → 2.59 |
| 0103 | perl-date-manip | 6.90 → 7.00, with two CPANSA fixes |

- The 22 sources are pinned in `fichiers.json`, with their date and their licence. Their SHA-256 is that of their
  author's CHECKSUMS file on CPAN, signed by the PAUSE key, and that of MetaCPAN. For six of them, this CHECKSUMS is
  signed by an old PAUSE subkey, expired since, but valid on the day of the signature; the pin says so.
- Each new recipe is required by a corrective upgrade: no version that fixes does without it. Two recipes move up in
  `build-order` without changing version: perl-timedate before perl-http-date, perl-class-inspector before
  perl-file-sharedir.
- The toolchain image gains two build tools (separate commit on `Containerfile.tiers`): Module::Build::Tiny for
  HTTP-Daemon 6.17, File::ShareDir::Install for XML-Parser 2.59. The tools that serve only for tests stay out: URI,
  Clone, HTTP-Message, HTTP-Daemon and libwww-perl rule out 12 test files through a named list in their
  `debian/rules`, with the reason. Replayed outside the toolchain with these tools, six pass; the other six skip
  themselves: an optional module that is absent, the network, or a skip that the author imposes.
- Date-Manip: no version fixes the two advisories that CPANSA publishes against it, not even 7.00. The recipe
  therefore applies the two fixes that the CPAN Security Group publishes for them (`patches/`, in quilt), read in
  full; their provenance and their SHA-256 are in the message of patch 0103. A test of ours is added to the author's:
  a date that is too long is refused without waiting, a date in non-ASCII digits is refused. It fails without the
  fixes and passes with them. When a fixed version comes out, we will remove the fixes and keep the test.
- The major version jumps (URI 1.69 → 5.40, libwww-perl 6.13 → 6.83, Date-Manip 6.90 → 7.00) were read before being
  taken: no call from Zimbra, amavis or SpamAssassin is affected by what changes.
- The RPM specs follow, but the toolchain builds no RPM: this part is not tested.
- Tests, in noble and in jammy, in the rebuilt toolchain image:
  - real build of the 22 recipes, without a network, with their authors' tests;
  - `releve.py`: nothing missing; `dependances.py`: all the zimbra-* dependencies satisfied;
  - functional tests on the built packages, in a disposable container without a network, 217 checks per series:
    DKIM signing and verification by Mail::DKIM 0.43 (keys from 1024 to 4096 bits, signing key in PKCS#8), altered
    messages and wrong keys refused two hundred times each without a crash; Zimbra's Perl SOAP client (SOAP 1.1 and
    1.2, errors, timeout, a 2 MB chunked response, UTF-8) and SOAP::Lite against HTTP::Daemon 6.17; LWP over TLS;
    Config::IniFiles read as cbpolicyd reads it; DBD::SQLite; Archive::Zip, ZIP64 included; Date::Manip gives the
    same results as 6.90 for the calls of zmiostat, zmreplchk and zmcpustat.
- The recipe tree, at the end of this series, is `b0ec4ca790ca13a672b4fbed52e2ed80d1f727b4`.

Patch 0104 (GA 106) builds Postfix with ICU. Without ICU, the `makedefs` of Postfix silently adds `-DNO_EAI` and
`-DDEF_SMTPUTF8_ENABLE="no"`, and the build goes on. Our Postfix 3.10.14 was thus built without SMTPUTF8, in jammy as
in noble, because the toolchain image had the ICU library, not its headers. Zimbra's (3.6.14) is built with ICU in
jammy (it depends on libicu70), and without in noble.
- `libicu-dev` enters the `Build-Depends` of the recipe and the `DEPENDANCES` of `Containerfile.tiers`;
  `libicu-devel` enters the `BuildRequires` of the spec. The package then depends on libicu70 (jammy) or libicu74
  (noble), and its iteration moves from 8.7b9 to 8.7b10.
- The configuration does not change: Zimbra's `main.cf` (`postfix-main-cf-zimbra.patch`) keeps `smtputf8_enable = no`.
  What comes back is the possibility of enabling it.
- The recipe tree is `21d9241a564872fe5b468681a4a2341ab774fd7c`.

Patch 0105 (GA 107) moves perl-data-uuid, perl-dbd-sqlite and perl-socket to `Architecture: any`. All three carry a
compiled module (`UUID.so`, `SQLite.so`, `Socket.so`), but came out as `all`, as in Zimbra's recipes.
- Their iteration moves from 8.7b1 to 8.7b2, so that the amd64 package replaces the `all` package at upgrade.
- The versions and the files do not change. The `debian/rules` have only a `dh $@`, like perl-clone, already `any`.
- The recipe tree is `18de9c03aa28e5156fb6090bbf1334eb9362de5d`.

Patch 0106 (GA 107) moves the JDK to Amazon Corretto 17.0.21.1.2, OpenJDK 17.0.21.1+2: the OpenJDK advisory of
2026-11-17, including CVE-2026-114938. **WARNING**: dependency less than 8 days old, exception decided by the maintainer for a
critical security fix (CVE-2026-114938).
- Only `JDK_VERSION` changes in `versions.def`; `JDK_ARCHIVE`, `JDK_ARCHIVE_ROOT` and `JDK_URL` follow it, and only the
  `thirdparty/openjdk` recipe reads them. `zimbra-openjdk-cacerts` and `zimbra-maven` do not change.
- The archive is signed by the Corretto key `6DC3636DAE534049C8B94623A122542AB04F24E3`, that of 17.0.21.0.11; it has
  the same 551 files. `java.security` gains `sun.security.krb5.acceptor.checkTransitedPolicy = true`. Amazon's cacerts
  loses emSign C1 and C3, but the package does not deliver it: `zimbra-openjdk-cacerts` replaces it.
- The recipe tree is `1fa67c5e4eed260c6108bc98c49b34b6209df0fa`.

Patches 0107 and 0108 (GA 107) move nginx to 1.30.7, the stable security version of 2026-11-18: nine CVEs, including
CVE-2026-123007 and CVE-2026-123633 in HTTP/2. **WARNING**: dependency less than 8 days old, exception decided by the maintainer
for a critical security fix (CVE-2026-123007, CVE-2026-123633).
- 0107: only `NGINX_VERSION` changes in `versions.def`; the iteration stays `1zimbra8.8b8`, the version being new. The
  archive is signed by `D6786CE303D9A9022998DC6CC8464D549AF75C0A`, the key of 1.30.6. Two patches of Zimbra's series,
  `nginx_src_mail_ngx_mail_handler.patch` and `nginx_src_mail_ngx_mail_proxy_module.patch`, no longer applied: 1.30.7
  changes the mail proxy files. They are rebased by three-way merge and keep exactly the same added and removed lines;
  the whole series applies without fuzz.
- 0108: `zimbra-proxy-components` requires `zimbra-nginx (>= 1.30.7-1zimbra8.8b8…)` and moves to
  `1.0.16-1zimbra8.8b3`. zm-build 0021 makes `zimbra-proxy` require `zimbra-nginx (>= 1.30.7)`. The upgrade rewrites the
  proxy templates, which set `http2 on;`: it therefore cannot leave 1.30.6 behind them. zm-build tree
  `e3e14d15ec73028ae4ed0c61a08c857c3bc00a0a`.
- `zm-nginx-conf` does not change: 1.30.7 neither adds nor removes any directive.
- The recipe tree is `c7841eec5e549e1667f6dfec969250e695b6973f`.

Patches 0109 and 0110 (GA 119) move Mail-DKIM from 0.43 to 1.20261116, the security version of 2026-11-16. Its
verifier refuses a signature without `h=`, with an empty `h=`, whose `h=` does not cover From, or without `bh=`, as
RFC 6376 requires. `t/verifier-required-tags.t`, the author's, fails 12 times out of 16 with 0.43 and passes in full
with 1.20261116.
- 0109: `MAIL_DKIM` moves to 1.20261116 in `perl-versions.def`.
  - 1.20261116 loads Crypt::PK::Ed25519 (CryptX) at compilation, but CryptX is not in Zimbra's Perl.
    `lazy-load-ed25519.patch` loads it only at the first Ed25519 signature or key.
  - Without CryptX, Ed25519 ends as with 0.43: the signature is "invalid (unsupported algorithm
    ed25519-sha256)", the `k=ed25519` key is an "unsupported key type".
  - A test of ours, `t/zcs-ng-ed25519-absent.t`, hides CryptX and checks it: 17 checks, RSA included, with the same
    results on 0.43.
  - No new dependency: `control` does not change.
- 1.20261116 also brings Mail::DKIM::ARC::Verifier, absent from 0.43, and it loads without a new module.
  SpamAssassin's DKIM plugin loads it after the verifier, and its ARC checks, switched off until now, come on:
  - ARC_SIGNED, ARC_VALID and ARC_INVALID (`25_dkim.cf` of zimbra-spamassassin-rules, already defined) affect the
    messages that carry ARC headers;
  - the keys that these headers name are looked up in DNS, as for DKIM (`$sa_local_tests_only` is 0 in Zimbra's
    `amavisd.conf`);
  - their scores, as SpamAssassin reads them in the rules: 0.001 for ARC_SIGNED and ARC_VALID, 0.1 for ARC_INVALID, in
    the four sets.
- The author's tests that need a module that is absent or the network are skipped by a named list, in `debian/rules`
  and the same one in the spec, which is not built here. A name that disappears stops the build. The list:
  - the two ARC draft tests (YAML::XS);
  - three tests of the ARC signer (Mail::AuthenticationResults);
  - `policy.t` and `public_key.t` (Test::RequiresInternet, and DNS).
- In `signer.t` and `verifier.t`, the Ed25519 cases are skipped when Crypt::PK::Ed25519 does not load
  (`skip-ed25519-tests.patch`). Zimbra's three patches on `t/` are removed, since their files are skipped entirely:
  `public_key_0.43.patch`, `fix-policy-test-domain.patch` and `skip-dns-tests.patch`.
- 0110: `verify-with-public-decrypt.patch` verifies RSA signatures through `public_decrypt` of Crypt::OpenSSL::RSA,
  without padding, instead of `encrypt`. It is the same raw public operation, requested as a verification. A signature
  shorter than the modulus still fails, but on "bad RSA signature" instead of an OpenSSL text.
- The archive is pinned in `fichiers.json`, by the CHECKSUMS of MBRADSHAW signed by the PAUSE key and by MetaCPAN.
  Published on 2026-11-16, it was 14 days old at the pin: the 8-day rule holds.
- On an installed server, the `dkim` group of `essais/tiers.py` (S1 to S4, through `essais/dkim.pl`) verifies:
  - S1: amavisd loads Mail::DKIM (Amavis::DKIM and its `use Mail::DKIM::Verifier 0.31`), without Crypt::PK;
  - S2: SpamAssassin's DKIM plugin is loaded by the `.pre` files of `localrules` and its service is active; the state
    of ARC, loaded or absent, is shown without being judged;
  - S3: RSA signatures of 1024 and 2048 bits verify, and a modified body fails;
  - S4: a signature without `h=`, whose `h=` does not cover From, or without `bh=`, is invalid. This is the author's
    `t/verifier-required-tags.t` ported onto the modules of a server; the author's test, for its part, runs in full at
    every build.

  They were run on the unpacked packages of v19, under the OpenSSL configuration of an installed server, in jammy and
  in noble:
  - S3 and S4 fail with the packages of v19 as they are, and pass when only zimbra-perl-mail-dkim is replaced by the
    one of 0109-0110;
  - S2 passes in both cases, with ARC absent before and loaded after;
  - S1 cannot be judged there, for lack of `libidn.so.12` outside a server.
- The recipe tree is `d2185b0bc98c168c62c78f66d772840a39635a41`.

Patch 0111 follows `zimbra-proxy-components` 1.0.17-1zimbra8.8b1, which Zimbra put online on 2026-12-02. At Zimbra,
this version changes only the dependency of the meta-package, which moves to its `zimbra-nginx` 1.24.0-1zimbra8.8b9.
- 0111: `zimbra-proxy-components` moves to `1.0.17-1zimbra8.8b1`. Without it, the `--zimbra` barrier of the assembly
  refuses the package, which would be below Zimbra's version. It still requires `zimbra-nginx (>= 1.30.7-1zimbra8.8b8…)`:
  `control` does not change. The rpm spec, not built here, stays as it is, as for 0067 and 0108.
- Nothing is taken from upstream, apart from this version number.
- The recipe tree is `5392aa4e72976f11396f2dc103fc2e49892be0c9`.

Patches 0112 and 0113 move nginx to 1.30.8, the stable security version of 2026-11-23: CVE-2026-132779
(`ssl_early_data`). The announcement dates from 23-11 and the file from 19-11: the eight-day rule is kept.
- 0112: only `NGINX_VERSION` changes in `versions.def`; the iteration stays `1zimbra8.8b8`, the version being new. The
  archive is signed by `D6786CE303D9A9022998DC6CC8464D549AF75C0A`, the key of 1.30.6 and 1.30.7. The 25 patches of
  Zimbra's series apply as they are, without fuzz or offset (`patch --fuzz=0`): none is rebased. After the patches,
  1.30.8 differs from 1.30.7 only by `nginx.h`, `ngx_output_chain.c`, `ngx_http_write_filter_module.c` and `CHANGES`.
- 0113: `zimbra-proxy-components` requires `zimbra-nginx (>= 1.30.8-1zimbra8.8b8…)` and moves to
  `1.0.17-1zimbra8.8b2`. The rpm spec stays as it is, as for 0108 and 0111. zm-build 0022 makes `zimbra-proxy` require
  `zimbra-nginx (>= 1.30.8)`, like 0021 for 1.30.7. zm-build tree `803792e7ee57e5889db7a392e6268ebd23f4bbee`.
- `zm-nginx-conf` does not change: 1.30.8 neither adds nor removes any directive.
- The recipe tree is `67aa7a778310555c70201c7d6090ac6b8b68fc8a` (series replayed from the base, 109 patches).

Patches 0126 and 0127 move nginx to 1.30.9, the stable security version of 2026-12-09: six CVEs (CVE-2026-137663,
CVE-2026-141128, CVE-2026-141132, CVE-2026-141133, CVE-2026-141135, CVE-2026-141138). The eight-day rule is lifted by
the maintainer for CVEs of this kind (11-12).
- 0126: only `NGINX_VERSION` changes in `versions.def`; the iteration stays `1zimbra8.8b8`, the version being new. The
  archive is signed by `43387825DDB1BB97EC36BA5D007C8D7C15D87369` (Roman Arutyunyan), **another key than that of 1.30.6
  to 1.30.8** (Sergey Kandaurov): the same fingerprint comes from nginx.org, from keyserver.ubuntu.com and from
  keys.openpgp.org, and this key signed 1.29.5, 1.29.7 and 1.26.0. The 25 patches of
  Zimbra's series apply with `patch --fuzz=0`, with no failed hunk and no fuzz; ten have a line offset, two more than
  on 1.30.8 (`nginx_src_event.patch`, `nginx_src_http.patch`). None is rebased.
- 0127: `zimbra-proxy-components` requires `zimbra-nginx (>= 1.30.9-1zimbra8.8b8…)` and moves to
  `1.0.17-1zimbra8.8b3`. The rpm spec stays as it is. zm-build 0043 makes `zimbra-proxy` require
  `zimbra-nginx (>= 1.30.9)`. zm-build tree `d45a0832685558625e763a11194e3f4216b061c8`.
- `zm-nginx-conf` does not change: the nginx test setup verifies it, 34 checks out of 34 on 1.30.9 (as on 1.30.8).
- The recipe tree is `368fe38ecb85a3c9c3dfa48d09d93efaa24c6b39` (series replayed from the base, 114 patches).
- A third-party component that changes enforces a new archive (2442): the upgrade does not enter GA 142, which keeps
  archive 2441.

Patch 0128: `zimbra-cluebringer` does not ship `webui/`. The package ships the daemon, `cbpadmin`, the libraries, the
database schemas, the contrib scripts and the docs.
- The content of the package changes, so its iteration moves from `1zimbra8.7b2` to `1zimbra8.7b3` (changelog, `Release` of the
  spec): C8 (`meme_archive.py`) refuses the same name and version with other bytes. The name of Zimbra's source package in the
  Makefile (`...-1zimbra8.7b2.22.04.tar.xz`) is the pinned source: it does not move.
- Test: `outils/paquets/essais/cluebringer-sans-webui.sh` runs the install step of `debian/rules` on the pinned source, and
  checks the versions of the changelog and of the spec. Lot C plays the upgrade from the old package.
- The recipe tree is `4fbd89304207a26be082c89ce74a7de0ae1b4e91`.

Patch 0129 moves perl-net-server (the server engine of cbpolicyd and of amavisd) from 2.009 to 2.014 (2023-03-14). The
runtime prerequisites are core modules only (`File::Temp`, `IO::Socket`, `POSIX`, `Socket`, `Time::HiRes`). It is held at 2.014.
- The source is pinned in `fichiers.json` (CHECKSUMS of RHANDOM, signed by PAUSE, and MetaCPAN; the URL does not change).
- Test: `outils/paquets/essais/net-server-ecoute.sh` (version, pin, the test suite of 2.014, and a PreFork server started the
  way cbpolicyd does it, in a container without IPv6).
- The recipe tree is `a69256934f8ddae2c204cc9e1b360eb1f5cde9ee`.

Patch 0130 moves perl-cache-fastmmap (the cache shared by the processes of cbpolicyd) from 1.43 to 1.67 (2026-12-03). The
options that cbpolicyd uses (`raw_values`, `unlink_on_exit`, `init_file`, `expire_time`) are read by 1.67, and the share file keeps
its format.
- `t/2.t` and `t/23.t` load Test::Deep, which the chain image does not have: they are left out of `dh_auto_test` by a list named in
  `debian/rules` (as for URI, 0094); the other 25 test files run.
- The source is pinned in `fichiers.json` (CHECKSUMS of ROBM, signed by PAUSE, and MetaCPAN; the URL does not change).
- Test: `outils/paquets/essais/cache-fastmmap.sh` (version, pin, the package the chain built, three processes sharing a file with
  the options of cbpolicyd, and the whole test suite with Test::Deep from the Ubuntu archive, in a throwaway container).
- The recipe tree is `f45bdc41de9c58ec0b00b409cdbee5a08c5da5c8`.

Patch 0131 moves perl-timedate (Date::Parse, Date::Format, Time::Zone) from 2.30 to 2.36 (2026-12-08, published by ATOOMIC: the URL
moves to the maintainer's author directory). 2.36 carries the fix published as GHSA-978p-9q5g-2633. The runtime prerequisite is `Carp` (core).
Its dependents are zimbra-cluebringer, zimbra-perl-mailtools, zimbra-perl-swatchdog and the sample scripts of zm-core-utils.
- The recipe carries no patch any more: the two changes of Zimbra's patch of the test files (`t/date.t`, `t/getdate.t`) are in 2.36, so
  `patches/timedate.patch`, `debian/patches`, the `Patch0` of the spec and the lines of the Makefile that copied them go.
- A date with a two-digit year is read with the windowing of 2.36 (`1/2/70` is 1970); the dates of mail and of ISO 8601 give the same as
  with 2.30.
- The source is pinned in `fichiers.json` (CHECKSUMS of ATOOMIC, signed by PAUSE, and MetaCPAN).
- Test: `outils/paquets/essais/timedate.sh` (version, pin, no patch, the package the chain built, the dates of mail and of ISO 8601
  compared with 2.30, and a zone name that is the path of a FIFO).
- The recipe tree is `f41b6120580bf57158d3b33a13a93c6bb8565194`.

Patch 0132 moves perl-mail-spf (loaded by the CheckSPF module of cbpolicyd) from 2.9.0 to 3.20261105 (2026-11-05, published by
MBRADSHAW: the URL moves to the maintainer's author directory, and the tarball name has no `v`). SpamAssassin
(zimbra-perl-mail-spamassassin) depends on this package too.
- The source is built with `Makefile.PL`: the recipe installs no Module::Build (the line of `pkgadd` goes). The manual pages land where
  `INSTALLSITEMAN3DIR` puts them, so `debian/rules` and the spec move none; those of `spfd` and `spfquery`, which are not shipped, are not
  packaged. The runtime prerequisites are `Error`, `Net::DNS`, `NetAddr::IP` and `URI::Escape` (>= 1.13), with core modules. The package
  keeps `zimbra-perl-net-dns-resolver-programmable` among its dependencies, as before.
- The source is pinned in `fichiers.json` (CHECKSUMS of MBRADSHAW, signed by PAUSE, and MetaCPAN).
- Test: `outils/paquets/essais/mail-spf.sh` (version, pin, the package the chain built, real SPF evaluations with the modules of the chain,
  the CheckSPF module of cbpolicyd loaded with it, and the test suite of the tarball) and
  `outils/paquets/essais/mail-spf-spamassassin.sh` (SpamAssassin of the chain gives SPF_PASS and SPF_FAIL with it, as with 2.9.0).

Patch 0133 goes with 0129: the recipe of perl-net-server applied a patch made for the tests of 2.009 (`t/SSLEAY_test.t`,
`t/SSL_test.t`), which does not apply to 2.014 (the tests of 2.014 skip on their own). The patch file goes, the series of the
Debian package is empty and the spec has no `Patch0`/`%patch0` line. The tree of the recipes becomes
`9ea883ee7d86d5d7d69b57dd2b55a8a1fd96b700`. The package built from it is checked by `outils/paquets/essais/net-server-ecoute.sh`
(recipe without patch).
- The recipe tree is `cd93a9a6466b969cc7599482720dcbe120222ab2`.

Patch 0134 moves openjdk-cacerts 1.0.14 (`1.0.14-1zimbra8.7b1`, put online by Zimbra on 2026-12-17 08:35:30Z; ZS-191, root store). Only its changelog changes: the store stays the one of a released NSS that 0005 and 0006 lay down, not Zimbra's file; the control file is Zimbra's own, unchanged from 1.0.13.
- The recipe tree is `b9aab3d7610d5075b88eaf6689c014dc2ee59887`.
- Tried on 2026-12-25 on the forge, jammy and noble: `outils/paquets/chaine.py` builds it (`1 package(s)` each, `+zcsng4`), it is not below Zimbra's, and every `zimbra-*` dependency is satisfied by the archive of GA 156 and the rebuilt tiers (the `+zcsng<n>` suffix left out: the next pass rebuilds all with one).

Patch 0135 moves core-components 10.1.10 (`10.1.10-1zimbra10.0b1`, put online by Zimbra on 2026-12-17 08:35:29Z jammy, 08:35:30Z noble; ZCICD-231 JDK 17.0.21.1, and 10.1.9 ZS-191). Its Depends raise two floors: `zimbra-openjdk (>= 17.0.21.1)` and `zimbra-openjdk-cacerts (>= 1.0.14)`. `zimbra-prepflog` stays out of the Depends (0047, nothing calls it): Zimbra's only change on that line is the version it names. The archive's zimbra-openjdk (17.0.21.1.2) satisfies the floor.
- The recipe tree is `fb82ccb2842f12dbca8e7a6dc0b4c2a909cdecbb`.
- Tried on 2026-12-25 on the forge, jammy and noble: `outils/paquets/chaine.py` builds it (`1 package(s)` each, `+zcsng4`), it is not below Zimbra's, and every `zimbra-*` dependency is satisfied by the archive of GA 156 and the rebuilt tiers (the `+zcsng<n>` suffix left out: the next pass rebuilds all with one).

Patch 0136 moves ldap-components 10.1.7 (`10.1.7-1zimbra10.0b1`, put online by Zimbra on 2026-12-17 08:35:30Z; ZCICD-231, and 10.1.6 ZS-191). Its Depends change in one place: `zimbra-core-components (>= 10.1.10)`, which 0135 builds.
- The recipe tree is `59aed747b0c628b888d2b1c2ece0dd44417c5d3d`.
- Tried on 2026-12-25 on the forge, jammy and noble: `outils/paquets/chaine.py` builds it (`1 package(s)` each, `+zcsng4`), it is not below Zimbra's, and every `zimbra-*` dependency is satisfied by the archive of GA 156 and the rebuilt tiers (the `+zcsng<n>` suffix left out: the next pass rebuilds all with one).

Patch 0137 moves proxy-components 1.0.18 (`1.0.18-1zimbra8.8b1`, put online by Zimbra on 2026-12-17 08:35:41Z; PREAPPS-9828, http_sub_module for the Modern UI CSP nonce). Zimbra's change is its Depends, `zimbra-nginx (>= 1.24.0-1zimbra8.8b10)`, built with http_sub_module. zcs-ng's keeps requiring `zimbra-nginx (>= 1.30.9)` (debian/control does not change); the proxy configuration of zcs-ng does not use `sub_filter`, and its nginx is built without http_sub_module (checked on the binary of the published 1.30.9: no `sub_filter` in it). If a later template of Zimbra uses it, the nginx recipe will have to build the module.
- The recipe tree is `01a5574861af9ad0baaab0414e61e850c03cda48`.
- Tried on 2026-12-25 on the forge, jammy and noble: `outils/paquets/chaine.py` builds it (`1 package(s)` each, `+zcsng4`), it is not below Zimbra's, and every `zimbra-*` dependency is satisfied by the archive of GA 156 and the rebuilt tiers (the `+zcsng<n>` suffix left out: the next pass rebuilds all with one).

Patch 0138 moves spell-components 2.0.25 (`2.0.25-1zimbra8.8b1`, put online by Zimbra on 2026-12-17 08:35:41Z; ZCICD-233, PHP 8.3.37). Zimbra's change is the PHP floor, `zimbra-php (>= 8.3.37)`. zcs-ng has no zimbra-httpd nor zimbra-php any more (0058: zcs-ng-spell answers in place of aspell.php), so there is no floor to raise: the 24 dictionaries and zimbra-aspell stay as 0059 and 0060 set them. PHP 8.3.37 is not in the archive, and nothing of the archive needs it.
Patch 0139 takes the suffix `+zcsng<n>` out of the floors of the five components' Depends on other `zimbra-*` packages (it was `ZAPPEND`, which carries the suffix of the component's own build). A component built at the new revision asked cyrus-sasl, osl, nginx and the 24 dictionaries at that same revision, which they do not have: they keep the `+zcsng<m>` of their earlier build, and the assembler found 27 dependencies with no answer. A floor is "at least the version Zimbra names": every build satisfies it.
- The recipe tree is `d6169e50293cbd8bd29ea54e94418605bac66235` (`25529f5c91a706dbb5b3bad332e4bbadca5719e9` before 0139).
- Tried on 2026-12-25 on the forge, jammy and noble: `outils/paquets/chaine.py` builds it (`1 package(s)` each, `+zcsng4`), it is not below Zimbra's, and every `zimbra-*` dependency is satisfied by the archive of GA 156 and the rebuilt tiers (the `+zcsng<n>` suffix left out: the next pass rebuilds all with one).

zm-build 0023 removes Zimbra's GraphQL extension, which Fluid-NG does not use.
- zm-gql is no longer cloned, built or delivered (`FOSS_repo_list.pl`, `FOSS_staging_list.pl`, `zimbra-store.sh`):
  `zimbra-store` no longer carries `lib/ext/zm-gql`, and `/service/extension/graphql` has no extension behind it any
  more. At upgrade, dpkg removes the old `zmgql.jar` with the old `zimbra-store`, then the directory, now empty.
- Only the Network build still creates this directory: it puts zm-network-gql there.
- zm-build tree `c02b946a54e5388abc006ba41c4b1e73d5c56493`.

zm-mailbox 0039 takes out of `service.war` what only zm-gql used: spqr, geantyref and graphql-java 9.0, with
reactive-streams and antlr4-runtime 4.7.1, the dependencies of graphql-java.
- `store/build.xml` no longer puts them there. No `.java` of zm-mailbox imports graphql-java, geantyref,
  reactive-streams or antlr4.
- spqr remains a compile-time dependency of soap (`soap/ivy.xml`): 166 classes of soap carry its annotations
  (`@GraphQLQuery`, `@GraphQLType`…). At runtime, the JVM ignores an annotation whose class is missing, and nothing
  else names these classes.
- zm-mailbox tree `4c4f09fdf5e3ee79fef557320f335f8abb7d5330`.

zm-build 0024 and packages 0114 remove Zimbra's DNS cache: name resolution is the system's.
- zm-build 0024: `zimbra-dnscache` is no longer built, and zm-dnscache, which only it used, is no longer cloned. An
  upgrade purges zimbra-dnscache, dnscache-components, unbound, unbound-lib and dnscache-base, one by one, each after
  those that depend on it (`DEPRECATED_PACKAGES_IN_10`).
- `install.sh` no longer offers a package of this list, even when a repository still has it. Ours only adds and keeps
  the zimbra-dnscache of the earlier GAs: offered, it would be reinstalled right after the purge.
- zm-build 0025: an answers file (`install.sh <file>`, the one that `saveConfig` of zmsetup writes) itself gives
  `INSTALL_PACKAGES`, without going through this filter. `installPackages` therefore first removes from it any
  package of the list, with the same "Skipping" message. Otherwise zimbra-dnscache, zimbra-spell or zimbra-apache would
  be taken from our repository, purged, then reinstalled. Test: five cases on the function, and its place before the
  collection; before 0025, four failures. zm-build tree `1eb0fb493812e692d6c1159d9eac360dd2300231` (series replayed
  from the base, 24 patches).
- Before any change, `install.sh` stops if zimbra-dnscache is installed and the system resolves through Zimbra's
  unbound. This is the case when a local `nameserver` of `resolv.conf`, or of the systemd-resolved list, is served by
  a program of `/opt/zimbra`, or by nothing (Zimbra stopped). It says what to do, and never touches `resolv.conf`.
  Test: nine cases, in an Ubuntu 22.04 container; before 0024, the five that must stop pass.
- zmsetup leaves aside a dnscache service without its package, like spell. `zmdnscachectl`, `zmdnscachealign` and
  `zmunbound` stay in `zimbra-core`, inert.
- packages 0114: unbound, dnscache-base and dnscache-components leave `build-order`; their recipes stay. `RETIRED` in
  `assembler.py` carries them, and `outils/faille/composants.json` says why unbound is no longer in a GA. The recipe
  tree is `3a169bd6ad1ab9c80df1f92d268ee9d52c26da3a` (series replayed from the base, 110 patches).
- Our installer already refused a server where zimbra-dnscache is installed, and never installs it: nothing changes
  there.

Fixes for the local elevation from zimbra to root. Root no longer follows or runs what zimbra can
write. Test A15 of `essais/archive.py` carries one marker per patch.
- zm-core-utils 0028 (CVE-2026-93645): `zmstat-fd` runs under zimbra only, like the other zmstat, without `sudo`. Its
  pid is `zmstat-fd.pid`, which zmstatctl stops and rotates like the others. The count of mailboxd's descriptors reads
  the `/proc/<pid>/fd` of the JVM, started under zimbra (zm-launcher 0001). 0028 requires zm-launcher 0001 in the same
  GA: without it, this count is 0. Tree `f568eddeb2104f4d2ab87d9f29ad46391bb4bcca`.
- zm-core-utils 0029 (CVE-2026-137850): the init script, under root, gives `redo.log` to zimbra only if it is not a
  link, and through `chown -h`. Tree `3aedd243c29770878a64adedb601e391d0a11838`.
- zm-core-utils 0030 (CVE-2026-137851): in `zmfixperms`, every `chown`, `chgrp` and `chmod` goes through a small
  program for the system perl (core modules, empty environment). It finds each path component by component, each held
  open without following a link, and makes the change on the held file, through `/proc/self/fd/<n>`. A path is left
  alone, with a message, when a link met on the way, targets included, is in a directory that anyone other than root
  can write. `chown` and `chgrp` change a named link itself, `chmod` leaves it; `chown -R` walks the held directory
  without following a link, `chmod -R` is walked by the program. The 13 `find -exec` now only list
  (`-print0 | fix_found`). On an installed server, the only links that zmfixperms meets are `/opt/zimbra/jetty` and
  `/opt/zimbra/mailboxd`, set by root in `/opt/zimbra`: nothing changes there (test machine: 1 044 calls; owners and
  modes equal on 26 434 entries, no message). One case changes: a link set by the admin in `/opt/zimbra` (a directory
  moved to another disk), which zmfixperms names without `-R`, keeps the owner and the mode of its target; with `-R`,
  nothing changes. `conf/templates/` is skipped if it is a link, and `jetty/common/lib` follows the same rule, with a
  single message for the directory. One perl per call: the whole of zmfixperms goes from about 2 s to 7 s. Tree
  `297394362e0199b18f38f6b97ffa7e88e0739c25`.
- zm-core-utils 0031 (CVE-2026-137851): `zmacl`, run by root (zmfixperms calls it at its end), reruns itself under
  zimbra through `runuser`; a `webapps` that is a link is left alone with a message. In `zmfixperms`:
  `/opt/zimbra/jetty_base` goes back to root:root 755 at every pass, and if one of its entries is a link, the whole
  jetty block is left alone with a message; the sweep of `-extended` skips what zmfixperms then gives back to root or
  to postfix (common, contrib, keyview, lib, libexec, jetty_base, jetty-*, conf/crontabs, convertd/bin and lib,
  data/postfix); the loop that gives each jetty entry to zimbra skips `jetty/common`, whose zimbra part is given
  afterwards; the "left alone" messages go through descriptor 3, which a `2> /dev/null` does not hide. On an installed
  server, owners, modes and ACLs of webapps stay the same, with or without `-extended`, except jetty_base, given back
  to root:root 755 at every pass (test machine: 26 434 entries, 53 932 ACL lines; about 7 s, like 0030). Tree
  `f949bad7e13c2b1ce8644bf17a18d2d0df0f4aae`.
- zm-core-utils 0032 (CVE-2026-50056): `zmfixperms` makes zimbra the owner of the jetty trace logs,
  `log/trace_log.yyyy_mm_dd`, which a mailboxd started as root created as root, one per start day: jetty opens them
  while reading its configuration, before leaving root. Since zm-launcher 0001, mailboxd runs under zimbra from its
  start, and an upgrade made on the day of a start of the old one stopped it ("Cannot write log file"). zmfixperms runs
  at every upgrade between the stop and the start: install.sh stops Zimbra before installing the packages, the
  postinst of zimbra-core, which brings the new launcher, runs zmfixperms, and zmsetup starts afterwards. Only names of
  this form, directly in `/opt/zimbra/log`, opened without following a link (the directory too); the change goes
  through the descriptor, and only for a regular file with one link, owned by root. The rest is left alone with a
  message. The launcher itself gives back its files (pid, zmmailboxd.out, gc.log) at every start. Tree
  `4e776d40146eb741d3ddbde66c530aff744b7743`.
- zm-build 0034 (CVE-2026-93645): `sudoers.d/02_zimbra-core` loses the `zmstat-fd` rule and keeps only a comment, the
  package and its postinst still naming the file. Tree `1555eb81e9413f0111545ca4a5087703a0abb4bc`.
- zm-build 0035 (CVE-2026-137854): `zimbra-core` delivers `zmlogrotate` under `/opt/zimbra/libexec/installer/util`, owned
  by root, instead of `/opt/zimbra/conf`, owned by zimbra, and the postinst installs it from there through
  `install -o root -g root -m 644`. It is not a conffile: zmsyslogsetup modifies it in place, and dpkg would ask the
  question at every upgrade. Tree `f00dba41b8b815cfe704e3732b28b68b3c5ea0e0`.
- zm-build 0036 (CVE-2026-137850): at an upgrade, `zmsetup.pl`, under root, gives `redo.log` to zimbra only if it is
  not a link, through `chown -h` and without a shell, like 0029 in the init script. Tree
  `ea99db0d67a8ac9ca661ed320202788ef9ee8780`.
- zm-launcher 0001 (CVE-2026-50056), new series, base `10.1.0` (`1f1a700e`), the only 10.1 tag of the repository, the one
  that build.pl took; `construire-zcs.sh` takes our branch (`--git-overrides zm-launcher.remote=fluid-ng`,
  `zm-launcher.branch=fluid-ng/10.1.21`). `zmmailboxdmgr`, run by sudo, leaves root before starting mailboxd: the manager
  and the JVM run under zimbra, with the sole capability `CAP_NET_BIND_SERVICE` (ambient set), for the ports below
  1024. Under root, it does only three things beforehand: refuse a second manager; raise the open files limit to at
  least 65 536, which neither the manager nor the JVM could do afterwards; make zimbra the owner of a closed list of
  files of `log/` (pid files, `zmmailboxd.out`, `gc.log`) that an earlier launcher created as root, opened without
  following a link and changed through their descriptor only if they are regular, with a single link and owned by
  root. Jetty's setuid module stays. The options of `mailboxd_java_options` go through a whitelist, those that
  Zimbra and Fluid-NG set
  (default value, installer, upgrade, zmiptool, spnego, `zmmailboxdctl`, the countermeasure for CVE-2026-114938); an
  option outside the list is skipped, with `JVM option: <option>: not in the allowed list, left out` in syslog, and the
  blacklist still stops the start. An option added by hand by an admin (one more `-D`, a Java agent) therefore no
  longer passes. `zmmailboxdmgr.unrestricted`, which nothing calls and which sudo does not allow, keeps all the options
  and leaves root too. `stop`, `restart`, `status` and `threaddump` read a pid file without following a link, digits
  only, and signal only the process that runs this same launcher, held by a pidfd. It requires Linux 5.3
  (`pidfd_open`): Ubuntu 22.04 and 24.04 have it. Tree `84e94d3745a9de0b20f6316e3b31e506dc82d2f7`.

Fixes for the HTML of messages and for autodiscover. Test A16 of `essais/archive.py` carries one
marker per patch, read in `zimbrastore.jar`. Each patch has its test in zm-mailbox (`store/src/java-test`), red without
it and green with it; `testBugZCS10594` of `OwaspHtmlSanitizerTest`, from upstream, already fails without them, and in
the same way with them.
- zm-mailbox 0040 (CVE-2026-137836): the XHTML defanger (`XHtmlDefang`, for the xhtml, svg and xml attachments shown
  as HTML) rewrites the text it has read by escaping it (`&`, `<`, `>`): an entity or a CDATA section, decoded by the
  parser, does not become markup again. Test: `XHtmlDefangTest`. Tree `aa94cd8402c3c8925c5e86bcbf7072344b1ad107`.
- zm-mailbox 0041 (CVE-2026-137837): this defanger no longer copies any processing instruction (`<?…?>`); what remains
  is the XML declaration that it writes itself. Test: `XHtmlDefangTest`. Tree `060a75fa2ed55536ddf9019af23a448805432359`.
- zm-mailbox 0042 (CVE-2026-137842): in a `<style>` element, the OWASP sanitizer (the one of the default HTML) keeps
  no `url(…)`: each becomes `none`, and if one remains in a form that it does not read, the whole element is emptied.
  The other declarations stay; the `style` attribute already kept no address. This also holds when images are
  requested: Classic has no button that renders those of the CSS, which the browser loaded at once. Test:
  `OwaspHtmlSanitizerTest`. Tree `58c1799d08636016eb4bef42f83aa4d2064f3399`.
- zm-mailbox 0043 (CVE-2026-137855): when the action of a form targets the server's host, the whole value becomes
  `SAMEHOSTFORMPOST-BLOCKED`, whatever the case of the name (`DefangFilter` and `ActionAttributePolicy`). Tests:
  `DefangFilterTest`, `OwaspHtmlSanitizerTest`. Tree `f453a8558a5b935672d6263cf6ffa567befbdced`.
- zm-mailbox 0044 (CVE-2026-93630): the host of this action is compared as the browser reads it (`FormAction`, new):
  tabs and line breaks removed, leading and trailing blanks too, percent decoded, ideographic full stops read as dots,
  trailing dot removed, international name in ASCII, lower case, port apart. When the server knows the host of the
  request, an action is also blocked if it is not readable, of a scheme other than http and https, with a backslash
  (the browser reads it as `/`, java.net.URL does not) or with credentials, or if its host is an IPv4 address written
  otherwise than in dotted form (`http://3221225985/`). Only the host of the request is compared, not the other public
  names of the server. Tests: the same. Tree `c4d428ab3a9343162e29188c6494af6e34dcc6cc`.
- zm-mailbox 0045 (CVE-2026-137857): autodiscover refuses a body of more than 16 KiB (413) without reading it in full;
  it reads only the `Request` element that is a child of the root, and its fields among its own children. A request
  without `AcceptableResponseSchema` is still refused (400). The warnings no longer copy the body. Test:
  `AutoDiscoverServletTest`. Tree `af5b3e1f4ec0a785ad6ee90b9246d77755e0c3c6`.

Fixes for Classic's calendar. Test A17 of `essais/archive.py` reads each fixed place in the
`zimbra-mbox-webclient-war` package: the source file, the `*_all.js` aggregates that carry it, and their `.zgz` twins,
minified by YUI Compressor. It requires the place in each file, and escaped everywhere it appears. It also reads all
the other `.js` and `.zgz` of the package, and requires every place it finds there to be escaped: another aggregate that
one day carried the same code would not be forgotten.
Each patch had its test red without it and green with it: the real calendar code and the template compiled by the
build's compiler, run under Nashorn (the toolchain's JDK) with a neutral marker.
- zm-web-client 0004 (CVE-2026-137834): the read-only view of an appointment escapes its resources (`equipment`), which
  come from the invitation, as it already escaped the subject and the location. `AddEntry` stays as it is: the organiser
  and the attendees reach it as HTML (bubbles). Tree `18c886d79b978932631b4f7f4597fd58e31c26db`.
- zm-web-client 0005 (CVE-2026-93648): the scheduler escapes the organiser's name, in the `AttendeeName` template and
  when `_setAttendee` rewrites it, as the template already did elsewhere. In "propose a new time", it is the organiser
  of a received invitation. Tree `51021fc75c85552ad27e41aae0a492d99cf69855`.
- zm-zimlets 0001 (CVE-2026-137835): the message list of the Attach Mail zimlet escapes the name (or the address) of
  the sender, as it already escaped the subject and the fragment. The zimlet is delivered as it is, not minified, in
  `zimbra-store` (`/opt/zimbra/zimlets/com_zimbra_attachmail.zip`): test A18 reads it there. New series, base `10.1.13`
  (`0d9e9362`), the last 10.1 tag of the repository, the one that build.pl took; `construire-zcs.sh` takes our branch
  `zcsng/10.1.21` through `--git-overrides`. Tree `9f7dbbb603186443d2914533b9b4a18937aaf318`.

Fixes for the calendar delivered by mail: a calendar mail that is delivered acts only within the limits
of its From. A reply changes only the entry of the attendee it names; without an authenticated user, an invitation, an
update or a cancellation acts on an appointment only if this From is its organiser. Test A19 of `essais/archive.py`
reads one marker per patch in `zimbrastore.jar`. Each patch had its test, red on the delivered package and green with the
fix.
- zm-mailbox 0060 (CVE-2026-93628): a REPLY or a COUNTER that arrived by mail touches only the attendee whose address is
  that of its From; `ParsedMessage.getFromAddress` returns an address only if the From carries a single one. The Sender
  is not read: DMARC checks only the From. Tree `ee1149963ebc1b4f82c7963be6121a181b6c156f`.
- zm-mailbox 0061 (CVE-2026-93627): a mail delivered without an authenticated user updates or cancels an appointment
  only if its From is the organiser (`Message.senderIsOrganizer`), and the mailbox itself on an appointment that it
  organises (`senderIsAccount`). Tree `c0510bdfeb7e0f7c3ecd6c3b2abd43a11ea12289`.
- zm-mailbox 0062 (CVE-2026-93629): same rule for the addition of a new appointment; otherwise the invitation stays a
  message, without an appointment, and the reason is written to the log. Tree `0171c912a5c6666f1bb8f1d6d78702b20ba774c9`.

Fixes that require an account (zm-mailbox 0080 to 0084). Each had its test on a test machine, red on the
delivered package and green with the fix; test A20 of `essais/archive.py` reads one marker per patch in
`zimbrastore.jar`.
- zm-mailbox 0080 (CVE-2026-115785): the test of a data source refuses an address that carries a control character
  (`DataSourceManager.checkNoControlChars`), and `SmtpConnection` refuses them in a command argument.
  Tree `e710b3fe541f16929e5835ed507216c7751adf3e`.
- zm-mailbox 0081 (CVE-2026-93636): a GAL search term accepts only a simple attribute name (a letter, then letters,
  digits, hyphens or underscores), because the name entered the LDAP filter as it was. Tree `b311b961c7076e22075f9401adae806ef9bfa691`.
- zm-mailbox 0082 (CVE-2026-115786): the size of a file "shared with me" follows its creation, its revisions and its removal (the mailbox kept it). Tree `678f82ef5113c9df9f21d10a4f6a4ce12e6c1524`.
- zm-mailbox 0083 (CVE-2026-137846): a delegated draft checks the send right on the account of the sender address,
  then reads and sends in the caller's context (Sender header). Tree `016ad6ae50588940c216207111993194de904b1d`.
- zm-mailbox 0084 (CVE-2026-137845): the port of a SOAP request is that of the connector (`getLocalPort`), not that of the
  Host header, so that an application password no longer opens a web session. Tree `1ee9ffd2aa541d8667c073ef619a402f90de453b`
  (the c2-243 series without 0066 or 0067; the final tree, with both, is `e58ad37572612f7fe1948fa3cd77d0fbee02fcaf`).

Fixes that require an account, client and HTML side (zm-mailbox 0066 and 0067, zm-web-client 0022 to 0025).
Each had its test red then green (JUnit, Nashorn test setup or static test); the markers are read by A16
(`zimbrastore.jar`) and A17 (the web client package) of `essais/archive.py`. zm-mailbox tree after 0001 to 0067 then
0080 to 0084: `e58ad37572612f7fe1948fa3cd77d0fbee02fcaf` (the 58 patches, applied by `git am` on `c80d2bbf`).
- zm-mailbox 0066 (CVE-2026-93633): the text of a `<style>` is kept from one `characters()` call to the next and sanitized
  only once, in full, at the end of the element; `stripUnwantedFunctions` removes the functions in one linear read (same
  rule as the previous expression: rgb, media and and kept). The text is sanitized as a block, without slices or cuts at
  non-ASCII characters. `STYLE_UNWANTED_FUNC`, the `SecureRandom` import and `ASCII_DATA_VALUE` are no longer read: the
  `defangStyleUnwantedFunc` setting no longer has any effect. The expected result of `testBug100966`
  (`bug_100966_op.txt`) is that of the fix: the comments after the last non-ASCII character leave like the first. Tree
  `9f7fe7475504c6e4d61661260155a3e46e6d292a` (series of ga131 then 0066).
- zm-mailbox 0067 (CVE-2026-93641, server part): `ToXML` reads the share notification of a received message
  (`ShareXmlCheck`) before writing it in `<shr>`: the XML that the server writes, account identifiers as UUIDs (an
  address for a guest), link as a number, known view (`unknown` included), permissions as letters, valid addresses;
  otherwise it is omitted, with a line in the log.
- zm-web-client 0022 (CVE-2026-137841): `getImageUrl` accepts only a simple part name, a Zimlet image as http(s),
  data:image or a path starting with `/` (without space, quote, angle bracket or backslash, over the whole value) and a
  base64 thumbnail; the two templates that write it in `src=` encode it. A relative path without `/` no longer gives an
  image. Tree `59b25b614b2b42f41ae21f39f8ba231a5310237c`.
- zm-web-client 0023 (CVE-2026-137838): the subject, in the printing of a conversation (`fn:escapeXml`). Tree `818c9ca14419050fbaaee7ae32b3e96feabf7819`.
- zm-web-client 0024 (CVE-2026-137839, with the client part of 93641): the three hidden fields of `shareInfo.tag`
  (`fn:escapeXml`); the lines of the sharer's name and of the folder already were. Tree `c3207c1050cdfaa63cc914e515d20ade7ee8b1b1`.
- zm-web-client 0025 (CVE-2026-137840): the creator of a document, in the preview. zm-web-client tree `d2c316547fc2c3846355e9e19815645511b8e229`.

The series `sources/zm-postfix/10.1.21` (GA 107, new) removes `-o disable_dns_lookups=yes` from the `smtp-amavis`
transport, in `master.cf.in` and `master.cf`. Postfix 3.10 warns that this parameter will disappear. It already had no
effect: zmconfigd sets `smtp_dns_support_level` in `main.cf` (`zimbraMtaSmtpDnsSupportLevel`, `enabled` by default),
and a non-empty `smtp_dns_support_level` takes precedence over `disable_dns_lookups` (`src/smtp/smtp.c`). The behaviour
therefore stays exactly the same.
- Base `10.1.0` (`5cc85502`), the tag that build.pl takes for this repository; tree `80453612be6ba0f0e8ee20719368b1588351ab1e`.
- `construire-zcs.sh` takes the `fluid-ng/10.1.21` branch through `--git-overrides`, like the other patched repositories.

Countermeasure for CVE-2026-114938 (GA 107): a memory corruption in HotSpot's accelerated base64 decoder, which plays
only on a processor with AVX-512 VBMI. mailboxd and the Java tools start with `-XX:-UseBASE64Intrinsics`.
`-XX:UseAVX=2` is not taken: it would switch off much more than this decoder.
- zm-mailbox 0036: the default values of `mailboxd_java_options` and `zimbra_zmjava_options` (`LC.java`) end with the
  option. `zimbra_zmjava_options` serves `zmjava` and `zmjavaext`, hence `zmprov`, `zmmailbox` and the milter;
  `imapd_java_options` (empty, imapd apart) is not touched. Tree `2591bdf988e905d153dcda8eb54cf5b99cf19dda`.
- zm-build 0020: `addJDK17Options` (zmsetup.pl), which applyConfig passes at installation as at upgrade, adds the option
  to both keys when it is not already a word of the value; the rest of the value does not change. An existing
  installation, whose localconfig writes both keys in full, thus receives it. A value that sets
  `-XX:+UseBASE64Intrinsics` receives it after, and the last one counts; zmsetup's log says so. Tree
  `d1562a0c6b45fccc1b74ccaa92166dbced976ba8`.

Storable has no patch: the `perl-storable` recipe is in the "RHEL6 only" section of `build-order`. On Ubuntu, it is the
Storable of Ubuntu's Perl that is used (3.23 in jammy, 3.32 in noble), which Ubuntu follows.

**The removed packages stay on an upgraded server.** An upgrade does not uninstall amavis-logwatch, postfix-logwatch
and prepflog, nor zimbra-libart, zimbra-libpng and zimbra-freetype: nothing replaces them, and no Conflicts drives them
out. Nothing depends on them any more either. Installed by apt as dependencies, which should be the case under
`install.sh` (to be checked on the test machine), they are then offered by `apt autoremove`.

The key of Zimbra's apt repository is `254F9170B966D193D6BAD300D5CEF8BF9BE6ED79` (signing subkey `5234D2B73B6996C7`).
The `install.sh` of the GA archive asks a key server for it by its short identifier `9BE6ED79`, that is 32 bits: a
short identifier can be forged. Since patch 0005, our archive delivers our key, and Zimbra's for the `zimbra-mirror`
mode ("Apt repository").

Size of Zimbra's apt repository, all versions included, measured on 2026-11-07:

| Repository | 22.04 | 24.04 |
|---|---|---|
| `87` | 9 packages, 820 MB | 11 packages, 549 MB |
| `1000` | 1 package, 9 MB | none |
| `1010` | 365 packages, 1 394 MB | 307 packages, 948 MB |
| `onlyoffice-1010` | 4 packages, 2 100 MB | 3 packages, 1 575 MB |

That is about 7.4 GB. Zimbra also publishes the source packages of the third-party packages (`deb-src`: 223 for 22.04,
179 for 24.04 in `1010`). Mirroring them means being able to rebuild OpenSSL or nginx ourselves the day upstream lags
on a CVE, or disappears.

Ubuntu remains an accepted dependency: base images, system packages, security archive. We pin it by date and by
fingerprint, like any distribution that we rely on.

## The mirrors

On the build machine, in `/srv/zcs-ng/miroir/` for example, pending their final hosting. Three tools from
`outils/miroir/`, in Python with no dependencies, which share the same rule: **a synchronisation never erases or
replaces anything.** What upstream rewrites is kept apart and reported once.

| Tool | What it holds | What it refuses |
|---|---|---|
| `git.py` | the 188 public repositories of the `Zimbra` organisation, forks included, all branches and tags; with `--isoles`, the repositories outside the organisation that the build needs (`nviennot/nginx-tcp-keepalive`; `kohlschutter/junixsocket`, the only build repository outside Zimbra, remote `gh-ks`) | a rewritten branch or a moved tag: ours stays, upstream's goes under `refs/fluid-ng/rejete/<pass>/` (`refs/zcsng/rejete/<pass>/` before the renaming: those stay as published, and are read as well); an owner or a name that is not a simple name |
| `apt.py` | the `87`, `1000`, `1010`, `onlyoffice-1010` repositories, for `jammy` and `noble`, binaries and sources; with `--index-seuls`, the signed indexes without any file of the pool (what C5 of `controler.py` reads) | an `InRelease` that is not signed by the pinned fingerprint, or that carries text outside the signed block; an index or a file whose fingerprint does not match; a path that leaves `pool/` |
| `fichiers.py` | the isolated files of `fichiers.json`: bootstrap jars, OpenJDK, ClamAV database, Document Server, pinned sources of the recipes; a source taken from git is the tar archive of a commit, made from the git mirror (`--git`) | a file whose fingerprint changes; a missing commit |

Each pass appends what changed to `journal.jsonl`. The apt mirror keeps the signed indexes of each pass
(`<repository>/instantanes/<pass>/`), and is served as it is, apt always verifying Zimbra's signature there.

The mirrors are published read-only, every night for git:

| Address | Content |
|---|---|
| `https://miroir.eyona.com/git/Zimbra/<repository>.git` | the git repositories, over "smart" HTTP since 2026-11-08 (read-only: clone with an ordinary git; a file-by-file copy (`wget -r`) or a "dumb" clone gets the address banned for four hours); the isolated repositories under `git/<owner>/<repository>.git` |
| `https://miroir.eyona.com/apt-zimbra/<repository>/` | Zimbra's apt repository, signed by Zimbra: `deb [arch=amd64 signed-by=…] https://miroir.eyona.com/apt-zimbra/1010 noble zimbra` |
| `https://miroir.eyona.com/fichiers/` | the pinned isolated files, with `epingles.json` |
| `https://apt.eyona.com/` | our apt repository, when our packages are signed |

**Key of the apt repository**: `outils/depot/zcs-ng-apt.asc`, "zcs-ng (dépôt apt) <zcs-ng@eyona.com>", created on
2026-11-08.

| | Fingerprint | Use | Expires |
|---|---|---|---|
| Primary key | `32FD EA8E 693E 0A52 3394  D860 7E78 6603 F8B6 6473` | certify only, kept offline | 2029-11-06 |
| Subkey | `DB99 4BDD FB9B 10D7 E85E  5864 1247 35B4 46AB C52D` | sign the repository | 2028-11-06 |

The signing machine has only the subkey. A compromised subkey is revoked with the primary key, which issues a new one:
the servers keep the same primary fingerprint in their `signed-by`. Before each expiry, the primary key extends the
subkey, and the public key is republished.

**Test subkey.** A second signing subkey, `4BEB F761 F986 9708 A4AD  BD39 13F5 FC8F 0FA4 9B92` (expires 2027-11-11,
without a passphrase), signs the test repositories, and only those. By decision of the maintainer, it is not in
`outils/depot/zcs-ng-apt.asc`: a production server trusts only DB99…, and refuses anything that it signs. The public
key that carries it, with the primary key and DB99…, is `outils/depot/essais/fluid-ng-apt-essai.asc`. Only the test
machines receive it; it enters no archive.

**Cloning over HTTP/1.1.** Over HTTP/2, the "dumb" clone of a repository of a certain size freezes: observed on
2026-11-07, the `.pack` is never requested. Over HTTP/1.1, it goes through in a few seconds:

```sh
git config --global http.https://miroir.eyona.com/.version HTTP/1.1
```

The front end must also serve this name over HTTP/1.1 only, so that others have nothing to set.

**Building from a local mirror.** In "dumb" mode, each loose object is a request, and a `404` often precedes the pack.
Cloning many repositories at once can look like a robot to a site's protection: clone a few at a time, over the
"smart" HTTP protocol (a clone of `packages`, 25 MB, takes three requests, without a `404`). For a build, we therefore keep a local mirror (`outils/miroir/git.py` pulls it, or we
copy that of a machine that has it), which we give to `construire-archives.sh`:

```sh
FLUIDNG_MIROIR_GIT=/srv/travail/miroir-git bash outils/conteneur/construire-archives.sh <fluid-ng checkout> <work dir> <build no> noble jammy
```

The preparation of the sources then clones from `$FLUIDNG_MIROIR_GIT/Zimbra`. The directory is mounted read-only in the
container, where build.pl takes all the Zimbra repositories. `construire-zcs.sh` also redirects `gh-ks` (the only
repository outside Zimbra, `kohlschutter/junixsocket`) to `$FLUIDNG_MIROIR_GIT/kohlschutter`, and pins it to the commit of
the tag `junixsocket-parent-2.0.4` (`9c9cd39…`, 2014-11-30): the mirror must therefore contain
`kohlschutter/junixsocket.git` (`git.py --isoles kohlschutter/junixsocket`), otherwise the build stops. A build then no
longer needs the network for its git repositories — before this fix, junixsocket was cloned from GitHub at every build,
GA included.

**The two series in parallel.** A build takes most of the memory of a machine of 8 to 12 GB: there,
`construire-archives.sh` builds the distributions one after the other. With two distributions and a memory
(`MemTotal`) of at least `FLUIDNG_SERIES_SEUIL_GIO` GiB, the two containers run together. The threshold is 24 by
default, set on the measurement of the test below: the two containers together had a `memory.peak` of 10.0 GiB at
most, and the machine never went above 8.3 GiB used. The preparations and the images stay one after the other, before
the containers. `FLUIDNG_SERIES=parallele` or `sequentiel` forces the mode, which the output announces at the top
("series: …"). The two builds share nothing of what they write: each series has its own workspace (sources, caches,
`BUILDS`), its container `fluid-ng-build-<series>`, its log, its output `<series>.sortie`, copied in the requested order,
and its `<series>.fin`. A lock per series and per user refuses a second build of the same series (code 2), which
`--replace` would have killed without saying anything. INT, TERM and HUP stop the current step and the containers, by
name, then write the `.fin` files.

**An image that is already there.** By default, each series builds its image (`podman build -t fluid-ng-build-<series>`),
as before. `FLUIDNG_IMAGE_ATTENDUE_NOBLE` and `FLUIDNG_IMAGE_ATTENDUE_JAMMY` give the ID of an image (12 to 64 hexadecimal
digits, `sha256:` allowed): the series then builds no image. The one that carries the tag `fluid-ng-build-<series>` must
already have this ID, and its container runs on this ID, not on the tag. The check is made for all the series before
the first preparation: an image that is absent or of another ID stops everything, code 2, without building anything.
This is the case of an image copied from another machine by `podman save` and `podman load`: it keeps its ID, but not
the cache of its build. Rebuilt, it would come out of a new `apt-get`, hence another image, or none without a network.

**Former names.** Before the renaming, these settings were named `ZCSNG_MIROIR_GIT`, `ZCSNG_SERIES`,
`ZCSNG_SERIES_SEUIL_GIO` and `ZCSNG_IMAGE_ATTENDUE_<SERIES>`; inside the container, `ZCSNG_GIT_ZIMBRA`, `ZCSNG_GIT_KS`
and `ZCSNG_BUILD_NO`. Until the next complete build, the tools read a former name when the new one is not set, and
say so on the error output (`ZCSNG_SERIES: former name, read as FLUIDNG_SERIES`); when both are set, the new one wins.
`ZCSNG_PKG_SUFFIX` keeps its name: the Zimbra patches of `sources/` read it. So does `ZCSNG_BUILD_NO`, read by
`zm-web-client` 0027: `construire-zcs.sh` gives it from `FLUIDNG_BUILD_NO` (same default as `--build-no`), and it stays after the
reading of the former names ends (`garde-sde.sh`, 8d).

`outils/conteneur/essais/series-paralleles.sh` plays these cases with a fake podman. `essais/paralleles-repro.sh`
builds the same tree twice at the same number on the machine, in series then together. It does so on the images copied
from the control machine, whose two IDs it requires, records the memory and compares the archives of each series with
`essais/comparer-archives.py`:
- the 16 epoch packages bit-for-bit identical;
- the other `.deb` files without any difference in content, or in times only: each differing file is a zip (recognised
  by its bytes, `.nar` included), with the same members in the same order and the same contents, of which only the times
  change; in a `.nar`, the `history.xml` changes only by its `lastModified` attributes, times in hexadecimal digits.
  `md5sums` is read as a path → fingerprint table, whatever the order of its lines (it may be sorted by fingerprint):
  same paths on both sides, none duplicated, a fingerprint changed for these files only. These are clock times, which
  two sequential builds also give;
- the files outside the `.deb` files identical. `Packages` is compared without its fingerprint and size fields, a
  `.changes` without the lines of its `.buildinfo`.

The fingerprint of the `.tgz` archive is not a criterion: `tar` keeps the build dates and the directory order in it.

**From one machine to another.** On the same tree, two build machines still gave other bytes, for three causes:
- **the name of the machine.** By default, `build.pl` takes `Net::Domain::hostfqdn`. It writes it in `zimbrastore.jar`
  (`BuildInfoGenerated`) and in five files of `zimbra-ldap`: `zimbra.ldif`, `zimbra.schema`,
  `zimbra_defaultcos.ldif`, `zimbra_defaultexternalcos.ldif` and `zimbra_globalconfig.ldif`. `construire-zcs.sh` gives it
  `--build-hostname=build.fluid-ng.invalid`, a name from the reserved `.invalid` domain (RFC 2606), which resolves
  nowhere;
- **a `SOURCE_DATE_EPOCH` in the future.** It is the most recent commit date of the prepared sources, hence the
  `Date:` line of a patch (`git am --committer-date-is-author-date`). dpkg brings back to `SOURCE_DATE_EPOCH` only the
  dates more recent than it. With a hand-written `Date:` ahead of the clock, the files written during the build keep
  the clock time. `construire-zcs.sh` then refuses to build (code 2). It says the repository and the commit at fault,
  the two times in UTC and what to do. A `SOURCE_DATE_EPOCH` set from outside passes the same guard. The `Date:` of a
  patch must be a past time; changing it does not change its `tree`.

  **A zm-timezones fix taken from upstream takes the date of its import on our side**, not upstream's. The version of
  `zimbra-timezone-data` is `4.0.0.<date of the last zm-timezones commit>`. An upstream `Date:` older than our last
  patch therefore makes the package go down. On 2026-12-04, patch 0002 (tzdata2026f), dated 30-10, gave
  4.0.0.1793337383. Our 0001 of 09-11 had given 4.0.0.1794232800 at GA 113. `full-upgrade` refused the archive. Only
  the `Date:` changes: the author, the `cherry picked from` line and the content stay. `assembler.py --precedente` now
  refuses such a package at the upload ("Assembler ce qu'on publie"). Test: `essais/garde-sde.sh`, in a disposable
  container of the image (9 points). The same test on the earlier script fails on its 5 points of the guard and of the
  `build.pl` call;
- **the order of the sprites.** The assembly of the images of zm-ajax and zm-admin-ajax (`ImageMerger`) took the images
  of each directory in the order in which the file system lists them (`File.listFiles`). Hence other sprites, other
  positions and another order of the CSS rules, hence another cache-buster fingerprint. Both repositories now have
  their series (`sources/zm-ajax`, `sources/zm-admin-ajax`, the same patch): the images of each directory are sorted
  by name, byte by byte. The directories already arrived sorted, because ant's `DirectoryScanner` sorts what it
  returns. The rule that wins between two images of the same name therefore does not change.

  Test: `essais/tri-images/tri-images.sh`. It prepares the four repositories like `preparer-sources.sh`, then copies
  the images twice onto a tmpfs, with the entries of each directory created in reverse orders. It runs the assembly,
  before and after the patch, through the real `ImageMergerTask`, with the image's Java, ant and commons-cli.
  Measurements of 2026-11-11, same results on the noble and jammy images, with identical outputs:
  - before the patch, 59 of the 72 files of the web client and the 8 of the console differ between the two orders;
  - after, none;
  - the rendering of each selector (the winning rule, its layout, its size, the pixels shown) stays the same before and
    after, and the same as in GA.9, for the 20 CSS sheets (688 selectors for `img/images.css` of the web client, 534
    for the console);
  - a control case where one rule wins over another is seen.

  The published jar takes the author date of the last commit (`set-dev-version` of zm-zcs): `zm-ajax-10.1.21.<date>.jar`
  therefore follows the `Date:` of the patch.

**The bundles.** These are the packages of `FOSS_package_list.pl` (zimbra-core, zimbra-store…), whose version carries
the GA number. Their scripts (`instructions/bundling-scripts/zimbra-*.sh`) produce two lists in the order in which the
file system lists each directory:
- the lines of `md5sums`, by `find | xargs md5sum`, in dnscache, imapd, ldap, mta, proxy, snmp and store;
- the part of `Depends` that zimbra-core and zimbra-store compute by a `find` over `zm-packages/`: the
  `zimbra-common-*` for one, the `zimbra-mbox-*` for the other.

From one machine to another, the same lines therefore came out in another order. Patch 0017 of zm-build sorts both
lists by `LC_ALL=C sort`. The `md5sums` of zimbra-core was already sorted (`sort`); it now is in the C locale. The RPM
functions do not change.

The order of `Depends` carries no meaning:
- the entries are package names joined by commas, which mean "and", with no `|` alternative;
- the installer (`packages.sh`) walks these lists in order, depth first, each dependency before the package that
  depends on it. The order therefore fixes only that of packages that are independent of one another, in the arguments
  of `dpkg -i`;
- these packages share no file (surveyed on GA.9: outside directories, none of the 6 273 paths is in two of the 25
  packages);
- their `preinst` scripts are empty. Only three `postinst` scripts are not: that of `zimbra-common-core-libs`, in
  zimbra-core's list, and those of the two wars, in zimbra-store's list. The installer always starts with zimbra-core
  (`INSTALL_PACKAGES`), and the two wars have the same script. The order inside a list therefore changes nothing in
  what these scripts do.

This order already changed from one machine to another anyway.

Test: `essais/tri-bundles.sh`, in a disposable container of the image, with a tmpfs. It prepares zm-build like
`preparer-sources.sh`, before 0017 and with it. For each of the eight bundles that write an `md5sums`, it runs the real
`CreateDebianPackage` on two copies of the same tree and the same `zm-packages/`, with entries created in reverse
orders. Measurements of 2026-11-11, 52 points on jammy as on noble:
- before, `md5sums` (except that of zimbra-core) and the `Depends` of zimbra-core and zimbra-store change with the
  order;
- after, `md5sums`, `control` and the whole `.deb` are identical in both orders;
- after, we find the same lines and the same entries as before, the template's entries first and in their order; the
  maintainer scripts and `data.tar` do not change.

**The bundles' archives.** zimbra-core and zimbra-store deliver 38 zip archives (surveyed on GA.9): 7 in core, one of
them a `.nar`, and 31 in store, including the 17 zimlets. Their members carried the clock time of the build. The
`history.xml` of the `.nar`, the compilation history of cpptasks, carries the same times, in hexadecimal milliseconds.
The 16 epoch packages do not have this problem: `dh_strip_nondeterminism` normalises their archives. The bundles come
out of `dpkg-deb -b` alone.

Patch 0018 of zm-build adds `instructions/bundling-scripts/normalize-archives.pl`. `CreateDebianPackage` of zimbra-core
and of zimbra-store calls it on the package tree, before `md5sums`. It does nothing if `SOURCE_DATE_EPOCH` is not an
integer: a development build keeps upstream's behaviour. Otherwise:
- the `*.jar`, `*.war` and `*.zip` files go through `File::StripNondeterminism`, dh's library, with
  `SOURCE_DATE_EPOCH` as the time:
  - each member takes this time;
  - the members are sorted by name, `META-INF/MANIFEST.MF` first in a jar;
  - their Unix permissions become 644 or 755;
  - the extra time fields are normalised;
  - in a jar, the manifest loses its `Built-By` and `Bnd-LastModified` lines.

  A signed jar stays as it is, as at dh;
- the `.nar` goes through the zip normaliser of the same library. In its `history.xml`, each `lastModified` becomes
  `SOURCE_DATE_EPOCH` in milliseconds, in hexadecimal;
- without the library, or facing an unreadable archive, the package is not built.

The content of the members does not change, with two exceptions:
- **the manifest of four third-party jars**: `commons-csv-1.2`, `commons-pool2-2.4.2`, `jedis-2.9.0` and
  `openid4java-1.0.0`. The first three are also delivered by zimbra-common-core-libs, which dh normalises: both copies
  now have the same bytes;
- **`history.xml`**. Only the incremental compilation of cpptasks reads it. zm-build delivers the `.so` separately, and
  nothing reads the `.nar`.

Nothing changes for the deployed zimlets. `ZimletUtil` (zm-mailbox) writes each unpacked member through a
`FileOutputStream`, without taking over its time: the deployed files have the deployment time, as before.

Test: `essais/normaliser-bundles.sh`, in a disposable container of the image. It prepares zm-build like
`preparer-sources.sh`, before 0018 and with it. It takes three packages of a GA: zimbra-core, zimbra-store and
zimbra-common-core-libs. It also takes the `SOURCE_DATE_EPOCH` that dh used for the latter: the most recent time of its
files, since dpkg brings the more recent times back to it. A second copy of the core and store trees has its archives
shifted by 4 723 seconds, like a build made at another time: the DOS time of each member and the `lastModified` of
`history.xml`. The real `CreateDebianPackage` runs on both copies, before 0018 and with it.

Measurements of 2026-11-11 on the noble packages of GA.9, 31 points on jammy as on noble:
- before, the two copies give two different `.deb` files; after, the same `.deb`;
- after, compared with the GA:
  - the files outside the archives are unchanged;
  - each archive keeps its members and their contents, except the manifest lines and the times of `history.xml`
    described above;
  - each member is at `SOURCE_DATE_EPOCH`, sorted, in 644 or 755;
  - `unzip -t` passes;
  - java reads each archive: its central directory, a jar's manifest, each member and its CRC;
  - `md5sums` matches the normalised files;
- after, the three jars shared with zimbra-common-core-libs are identical to those that dh normalised there;
- the script alone changes nothing without an integer `SOURCE_DATE_EPOCH`, nor on a second pass. It stops without the
  library;
- a truncated archive stops the package, for core as for store.

Compared separately, the normalised archives are the same with jammy's library (1.13.0) and noble's (1.13.1).

**The proof between two machines**: `essais/machines-repro.sh`, in two steps.
- `construire`, on each of the two machines: the same tar at the same number, on the same copied images, whose two IDs
  it requires. Before building, it verifies that the git mirror gives each base of `sources/` at its `base-commit`,
  including `33df2daa` (zm-ajax) and `6e2d28a7` (zm-admin-ajax), and junixsocket at its tag. It then keeps the result:
  the two archives, the cache-buster lists, the names of the machine, the references of the mirror and what the build
  downloaded into its caches (ivy, `~/.zcs-deps`).
- `comparer`, on one of the two, with the result of the other. It requires the same commit, tar, number, images and
  `SOURCE_DATE_EPOCH`, and two different machine names. For each series:
  - `comparer-archives.py` without any difference;
  - the same cache-buster lists;
  - the packages on each side passed through `essais/machines-debs.py`. No name of either machine must remain, in any
    file, the members of the zips included on two levels. `build.fluid-ng.invalid` must be in the six places and nowhere
    else. The sorted assembly must be in the zm-ajax and zm-admin-ajax jars of the web client and of the console.

  The references of the mirror and the content of the caches are recorded without a criterion. In case of a
  difference, they say whether the two builds received the same inputs.

The two builds carry the same GA number. From one number to the next, is the next section.

**The GA label.** The packages that `pkg-build.pl` versions by the date of their commit keep their version from one GA
to the next when their sources do not change. Their bytes must therefore stay the same: the repository never replaces
a published package. Five of them nevertheless carried the label `10.1.21_GA_<n>`, and changed with the number alone:
`zimbra-common-core-jar`, `zimbra-common-core-libs`, `zimbra-mbox-store-libs`, `zimbra-mbox-admin-console-war` and
`zimbra-mbox-webclient-war`. It is removed from them:

| Where the label was | What there is now | Series |
|---|---|---|
| `Implementation-Version` of the manifests: jars of zm-mailbox (`build-common.xml`), and of zm-ajax, zm-admin-ajax, zm-taglib, zm-charset (`ant-global.xml`) | `10.1.21`, like `Specification-Version` | zm-mailbox 0034; zm-zcs 0001 (new series, base `10.1.0`, `construire-zcs.sh` takes our branch) |
| `BuildInfoGenerated` (zimbrastore.jar): `VERSION`, `BUILDNUM` | `10.1.21`, empty | zm-mailbox 0034 |
| `CLIENT_VERSION` of `ZmSettings.js`, hence of the aggregates `Startup1_2_all.js` and `NewWindow_2_all.js` | `10.1.21` | zm-web-client 0003 |

The number is in `/opt/zimbra/.fluidng-version`, a file of `zimbra-core`, whose version changes at every GA (zm-build
0019). It fits on one line, `10.1.21_GA_<n>`, as `root:root 0644`. It is not a conffile: each upgrade replaces it, the
purge removes it. `zimbra-core.sh` refuses to build if the value does not have this form, or if the file cannot be
written. `BuildInfo` reads it once, at class loading, next to `.platform`. `zimbra-core` also installs the same line
under the file's name from before the renaming, `.zcsng-version` (zm-build 0042): `BuildInfo` reads it only when
`.fluidng-version` gives no version (zm-mailbox 0088). A file gives none if it is missing, unreadable, or not
`<major>.<minor>.<micro>_GA_<n>` for the jar's version. When neither gives one, `BuildInfo` keeps the jar's values; it
never stops because of them.
Everything that reads `BuildInfo.VERSION` therefore says the same as before: `GetVersionInfo`, the IMAP, POP and LMTP
banners, the IMAP ID, `X-Mailer`, the startup log. The web client takes its `CLIENT_VERSION` from the version that
`GetInfo` returns, when it has this form and the same `<major>.<minor>.<micro>` as its own: "About" says
`10.1.21_GA_<n>`. Otherwise it keeps its own, `10.1.21`. The reload offered after an upgrade follows `FULL_VERSION`,
which changes with the number. `zmcontrol -v` and `zimbraServerVersion` read the version of the `zimbra-core` package
(dpkg, `.install_history`): they do not change.

During an upgrade, the file and the jars are not replaced at the same moment. Zimbra is then stopped, by
`prepare-upgrade` and by `install.sh` itself (`shutDownSystem`): no mailboxd serves `GetVersionInfo` between the two.
An old jar read with the new file keeps its label; a new jar without the file says `10.1.21`. The start at the end of
the upgrade rereads the file.

Test: `essais/etiquette-ga/etiquette-ga.sh <src> <debs> [<keep>]`, in a disposable container of the image (67
points, noble and jammy). It takes the four repositories that `preparer-sources.sh` leaves, and compares the series with
the commit before the label patch of each repository, found by the patch's subject (the series goes on after it):
- the real ant targets (`generate-buildinfo`, `zimbra-jar` of `build-common.xml` and of `ant-global.xml`, `settings` of
  the web client), at numbers 99 and 100, without ivy: the control case changes from one number to the other, the
  series does not;
- the block of `zimbra-core.sh` (0019 and 0042: both files), without `set -e` like the script, and the `.deb` that
  `dpkg-deb --root-owner-group` makes of it;
- `BuildInfo`, compiled against the jars of a GA, on 17 states of `.fluidng-version` (absent, good, without a line end,
  64 and 65 bytes, nine refused forms, directory, unreadable), `.zcsng-version` alone, and the two moments of the
  upgrade;
- `_getClientVersion`, through jjs.

Test of the two names: `essais/etiquette-ga/lecture-version.sh <zm-mailbox> <debs>`, in a disposable container of a
JDK 17 image (33 points). It compiles the `BuildInfo.java` of a zm-mailbox tree against the jars of a GA, and plays
`.fluidng-version` alone, both files, the nine refused forms, 64 and 65 bytes, a directory and an unreadable file, with
and without a good `.zcsng-version`. At the commit before 0088, 30 points fail; at the tip, none.

Remaining, after review: two builds of the same commit at numbers n and n+1 on one machine (the 16 packages versioned
by date at the same bytes, the `web.xml` files identical), the proof between two machines, and the test machine.

**Sources outside git, at build time.** Not everything arrives through git. `build.pl` and the ant builds still need
jars and third-party artefacts, taken elsewhere:

| Source | What it brings | State |
|---|---|---|
| `files.zimbra.com/repository/…` (jars) | six bootstrap jars that `build.pl` fetches with `wget` into `~/.zcs-deps` **if they are missing**: `ant-1.7.0-ziputil-patched`, `ant-contrib-1.0b1`, `jruby-complete-1.6.3`, `applet/plugin.jar`, `servlet-api-3.1`, `unboundid-ldapsdk-2.3.5-se` | already in `fichiers.json` (pinned fingerprints); but the build takes them from Zimbra as long as `~/.zcs-deps` is not pre-filled from the mirror |
| `files.zimbra.com` (ivy) | main ivy resolver (`--build-thirdparty-server`, `build-ivysettings.xml`): Zimbra's repository of third-party jars | cached in `~/.ivy2`; the complete ivy closure is not yet pulled into the mirror |
| `repo1.maven.org` (ivy) | Maven Central, fallback resolver for the standard libraries | same, `~/.ivy2` |
| `maven.repository.redhat.com/ga/` (ivy) | `xerces:xercesImpl:2.9.1-patch-01` (resolver `maven-redhat`) | same, `~/.ivy2` |
| `files.zimbra.com/downloads/…` | OpenJDK (replaced by Corretto, see inventaire-tiers), ClamAV database | in `fichiers.json` |

The `yarn.lock` of `tiny_mce/tinymce-4.9.11` is upstream's (its `Jenkinsfile`); our build runs neither `yarn` nor `npm`
(tinymce is supplied already built). What remains open, for "everything in house" and reproducibility: the build relies
on **warm** `~/.zcs-deps` and `~/.ivy2` caches, filled once from `files.zimbra.com` and Maven. Pre-filling them from our
mirror (and pulling the whole ivy closure) is a separate project.

The source packages of Zimbra's apt repository contain, for each third-party package, the author's tarball as the
recipe took it (`zimbra-<name>_<version>.orig.tar.gz`). Comparing it with the tarball that the author publishes means
verifying that the source was not altered on the way. Exception: when the recipe assembles its tree, the orig is that
tree. That of `zimbra-nginx` combines nginx, the TCP keepalive module and `zmmodules`; it is not nginx.org's tarball,
and we compare it file by file with what our recipe assembles.

## Building all the packages

The archive we build today takes its third-party packages (OpenSSL, nginx, OpenLDAP, Postfix, MariaDB,
OpenJDK…) from Zimbra's apt repository. To stop depending on it, we build them ourselves, with the recipes of
`packages`:

1. **Recipes**: our branch of `packages`, taken from the mirror. Each source is pinned there by its SHA-256.
2. **Sources**: served by our mirrors, placed in the recipe's `src` directory before `make`. The recipe therefore
   downloads nothing. The sources that our patches declare (`psrc_extra`) or change (`psrc_file` of nginx and of
   cluebringer), and those that Zimbra does not publish as a source package (OpenJDK, built as a binary only; perl-ldap
   0.65, from `perl-net-ldap`), are pinned in `outils/miroir/fichiers.json` and taken from there, not from Zimbra's
   source package (cluebringer's is that source package itself, native, with no `.orig`); a source that is already
   present must match its pin, otherwise the recipe is not built. A source taken from git is the uncompressed tar
   archive of a commit: the commit guarantees its content, and git's tar output does not depend on its version (same
   checksum with git 2.34, 2.43 and 2.54), which is not guaranteed for its compression (git 2.38 changed gzip).
3. **Build dependencies**: the Ubuntu packages come from a dated snapshot (`snapshot.ubuntu.com`), downloaded once.
   The `zimbra-*` packages that a recipe depends on come from what the chain has just built, in the order of
   `build-order`.

   The container has no network: the image must already contain what the recipes install. To survey it:
   `outils/paquets/releve.py --image <image> --recettes <directory>`. It reads `build-order` as the chain does
   (`chaine.order`). Then, in a container of the image, without network, it takes for each recipe:
   - what it installs (`$(PKG_EXTRACT)`), by a `make -n` on the image's platform, platform variables
     included;
   - what its `debian/control` files declare (`Build-Depends`, `-Indep`, `-Arch`).

   It reports, recipe by recipe, what the image lacks, and the names in `Containerfile.tiers` that no recipe
   asks for. Exit code 1 if anything is missing. Test: `outils/paquets/essais/releve.sh <work directory>` (9 points).

   The survey of 2026-11-08 (192 recipes, packages 24387621) added eight packages to `EN_COURS`, present in the
   snapshot of both suites:
   - Module::Build, Devel::CheckLib and Text::Soundex;
   - HTML::Tagset (patch 0041);
   - four modules that the tests of ZMQ::LibZMQ3 use.

   The one of 2026-11-09, on the recipes of batch 15 (187 recipes, images `zcsng-tiers:*-lot15b`), asks for three
   more, added by the patches: `libglib2.0-dev` (0049), `liburi-perl` and `libhttp-message-perl` (0051). Nothing is
   missing, in both suites.

   The Ant, Xerces and Java packages of `EN_COURS` are used by `thirdparty/maven`, which `build-order` does not
   list.

   **The `zimbra-*` dependencies between recipes**, before any pass (`chaine.py` does it, see below):
   `outils/paquets/dependances.py --image <image> --recettes <directory>`, same reading of `build-order`, same
   container without network:
   - for each recipe, `make` (`imprimer.mk`) gives `pvers`, `PKG_ITERATION`, `PKG_APPEND`, `PKG_OS_TAG`,
     `pname` and `pname_lc`. The version of each `debian/control` is that of its `debian/changelog`, with the stub
     tokens replaced as `replace-pkginfo` and `replace-perl-modinfo` replace them. Each binary package of the
     control is taken at that version, and `${binary:Version}` with it;
   - each `zimbra-*` `Depends` and `Pre-Depends` of the control files, tokens replaced in the same way, must be
     satisfied by a package of a recipe, at its version (`dpkg --compare-versions`). A name that no recipe builds is
     reported separately, with no effect;
   - exit code 1 for an unsatisfied dependency, or for a recipe from which no package is read.

   Without it, the first publication (2026-11-09) saw only at assembly time, after the pass, eight dictionaries
   requested at a version other than the one their recipes build (patch 0059). Measurements of 2026-11-09, images
   `zcsng-tiers:*-lot15b`, 181 recipes, 262 packages:
   - recipes up to 0059 (`10a0d43c`): 0 unsatisfied, no name outside the recipes, in jammy and in noble;
   - control, recipes up to 0058 (`2cd7cd01`): the eight from the assembly, and nothing else;
   - eight minutes on the workstation (Rosetta), mostly copying the recipes and one `make` per recipe.

   **`chaine.py` runs it itself** before building anything, in its `--image` image, over the whole `build-order`, even
   with `--depuis` or `--nombre`: an unsatisfied dependency, or an unreadable recipe, and nothing is built
   (exit code 1, the detail in `<work directory>/dependances.json`). Neither `--seulement`, which rebuilds a few recipes
   of a tree that has already been checked, nor `--info-seulement`, which builds nothing, runs it. Test:
   `outils/paquets/essais/dependances.sh <work directory>`, two dummy recipes in a real build container
   (16 points passed): the pass stopped before the first recipe, `--depuis` included, the unreadable recipe,
   `--seulement` and `--info-seulement` without the check, the corrected tree that goes on to the build.
4. **Build**: in a container without network, once for `jammy`, once for `noble`. Each line of
   `chaine.jsonl` also says what the build read from the recipes, as git names it (`recipe_state` of
   `chaine.py`):
   - the tree of `packages/<recipe>` at `HEAD`, and whether that directory was committed (`propre`);
   - the blob of the content of each other makefile that the recipe includes: `package.def`, `versions.def`, and the
     rest, as make lists it (`MAKEFILE_LIST`, displayed by the `info` step);
   - separately, whatever would be included from outside the recipes.

   It also reports the links that its packages load through their RUNPATH without declaring them in their Depends
   (`liens_non_declares`, `liens_exceptes`; `outils/dependances/liens.py`, [dependances-tiers.md](dependances-tiers.md),
   section 6). It also reports those that an older version of a producer alone supplied
   (`liens_orphelins`, a change of soname), and those whose Depends accepts a version of the producer that lacks the
   library or a requested symbol version (`bornes_insuffisantes`), among the versions of the repository
   and those of `--references`.
   It is a survey: the recipe does not fail on it.

   `chaine.py --info-seulement` builds nothing: it writes `info.jsonl`, the same thing for each recipe of
   the current tree, with `zname` and `pvers`. Test: `outils/paquets/essais/info-seulement.sh <work directory>`, in a
   real build container (9 points passed).
5. **Comparison**: each built package is compared with the Zimbra package of the same version (list of files,
   sizes, declared dependencies). A difference is explained before publication.
6. **Repository**: our packages in our apt repository, signed by our key. The archive and `fluid-ng-installer` point
   only to it from then on.

## Versions

Rule of 2026-11-08 (point P1 of [migration-zcsplus.md](migration-zcsplus.md)): **every package we build
carries the suffix `+zcsng<n>` at the end of its Debian version**, and **apt prefers our repository** through a pin. Both
are needed.

| Packages | Upstream version | Ours |
|---|---|---|
| assembled by zm-build (`zimbra-core`, `-store`, `-proxy`…: 11 scripts) | `10.1.21.GA.4.UBUNTU22.64` | `10.1.21.GA.4.UBUNTU22.64+zcsng1` |
| made by `pkg-build.pl` (jars, war, conf, `zimbra-timezone-data`…) | `10.1.21.1788340199-1.u22` | `10.1.21.1788340199-1.u22+zcsng1` |
| third-party, recipes of `packages` | `3.5.1-1zimbra8.8b1.22.04` | `3.5.1-1zimbra8.8b1.22.04+zcsng1` |
| third-party whose version ends in `PKG_OS_TAG` (jetty) | `9.4.57.v20241219-2.u22` | `9.4.57.v20241219-2.u22+zcsng1` |

The packages of `paquets/` (`zimbra-onlyoffice`, `fluid-ng-2fa`, `fluid-ng-admin`, `fluid-ng-spell`, `fluid-ng-eas`,
`fluid-ng-front`, `fluid-ng-gateway`, `fluid-ng-convert`, `fluid-ng-office-ds`, `fluid-ng-office`) stay outside this rule:
their revision is already ours (`10.0.0.169-zcsng4`, `0.9.5-zcsng5`, `0.8.9-zcsng1`, `0.1.0-zcsng5`,
`0.1.0-zcsng17`, `0.4.7-zcsng1`, `0.1.3-zcsng1`, `0.1.4-zcsng3`, `10.0.0.169-zcsng5`, `0.1.0-zcsng4`).

**One package, one more component.** The version of `zimbra-mbox-webclient-war` is the release and the time of
the last commit of the directory. That time does not move when the files of the package change from one archive to
the next, so the same version carried other bytes (check C8 of the [repository](#apt-repository)).
`sources/zm-web-client/10.1.21/0027` ends this version, and this one only, with the number of the archive
(`ZCSNG_BUILD_NO`, given by `construire-zcs.sh` from `FLUIDNG_BUILD_NO`): `10.1.21.1796644800.<n>-1.u22+zcsng1`. The build computes it, nobody writes it, and a missing or
non-numeric value stops the build. It rises with the archive number and never goes back to the version without it.
The commit carries the date of 0026 on purpose: `SOURCE_DATE_EPOCH` is the most recent date of the series, and a
0027 dated the day it was written would move it, so that every package of fixed version would change bytes (check C8).
Test: `outils/zm-web-client/essais/version-archive.sh`.

**The suffix.** Zimbra, zcsplus and we often build the same commit, hence the same version string for different
contents. apt then takes the two packages for a single version: it keeps the one that is installed, and
takes either one at the first dependency resolution. With `+`, ours sorts just above. No epoch: it can no longer be
removed, all later versions carry it, and an exact dependency written without it is no longer satisfied.

**The pin.** The suffix is useless when upstream is above. Now `pkg-build.pl` dates each package by the
commit of what it packages, and our series are applied with `--committer-date-is-author-date`. Synacor and zcsplus
build later commits, and their versions come out ahead. The same goes between our own
builds: GA.1 was dated by build time, GA.3 by commit, so GA.3 is lower.
`fluid-ng-installer` therefore writes `/etc/apt/preferences.d/fluid-ng` (function `apt_repository`; `zcs-ng`
before GA 152):

```
Package: zimbra-* fluid-ng-*
Pin: origin apt.eyona.com
Pin-Priority: 1001
```

A priority of 1000 or more allows apt to go back down to our version. On the other hand, a pin does not tell apart
two packages of the same version, hence the suffix. The name `fluid-ng` must sort after `00-fluid-ng-ga`, the pin of the packages
of the installed GA, at 1002: for a version, apt takes the first entry that matches, in the order of the
files ([installeur.md](installeur.md), "File order"). Renaming it, in zm-build 0005 as in
the installer, requires keeping that order; `status` would say so. It also replaces the `apt-mark hold` of `zimbra-onlyoffice`
([zimbra-onlyoffice.md](zimbra-onlyoffice.md)) as soon as the package comes from our repository. The apt source itself
is not yet written, since the repository does not exist: a comment in `apt_repository` says what it will be. Until
then, the pin designates an origin that apt does not know, and changes nothing.

Measurement of 2026-11-08: `outils/migration/versions.py` run on the GA.3 archives, against the inventory of the zcsplus
servers of the same series. 7 packages block on each series:

| Case | Packages | What settles them |
|---|---|---|
| ÉGALE | `zimbra-mbox-admin-console-war`, `zimbra-mbox-store-libs`, `zimbra-mbox-webclient-war`, `zimbra-timezone-data` | the suffix |
| DESCEND | `zimbra-common-core-jar` (1788340199 against 1789534393), `zimbra-common-mbox-conf-attrs`, `zimbra-common-mbox-conf-msgs` | the pin alone |

**`n`** is in `sources/revision-zcsng`, a single file for the whole build. It goes up when an already
published package changes content without its upstream version changing: a patch of ours on a recipe, a fix to
`pkg-build.pl`, a rebuild with a corrected dependency. It never goes back down, and does not restart at 1 with a
new upstream version. All the packages of a build carry the same `n`, which test A8 checks.
One exception, for the third-party packages of an earlier build that are not rebuilt (GA 152, `n` 1 → 2): `assembler.py` lets
a package keep its old `n` only if its name, version, architecture and SHA-256 are those of an entry already in the pool of a
`--publie` repository (Debian's rule: same version, same bytes; other bytes, a new version). It says so (« keeps its
+zcsng<n> ») and lists them in `assemblage.json` (`garde_son_n`). Everything else carries the `n` of the build. Test:
`outils/depot/essais/assembler-ancien-n.py`. In the GA 152, eleven packages of the archive changed content under an
unchanged upstream version, which is why `n` went up.
The archive's build number (`GA.<n>`, `FLUIDNG_BUILD_NO`) is independent of it.

**Where the suffix is set.** The tools read `sources/revision-zcsng` and pass `ZCSNG_PKG_SUFFIX=+zcsng<n>` to the
container. Each place that sets it refuses any other value.

| Place | What it does |
|---|---|
| `outils/conteneur/construire-archives.sh`, `construire-zcs.sh` | reads `n`, passes it to the container; `construire-zcs.sh` refuses to build without it |
| `sources/zm-pkg-tool/10.1.21/0001` (new series, base `10.1.0`, the last tag of the repository, the one build.pl used) | `pkg-build.pl` adds it to the Debian revision (`@@PKG_SUFFIX@@` in `changelog.in`) and to the versioned dependencies to which it adds the system label (`_SanitizePkgList`, `=` as well as `>=`): they designate a package of the same build; nothing for RPM. `construire-zcs.sh` takes our branch (`--git-overrides zm-pkg-tool.remote=fluid-ng`, `zm-pkg-tool.branch=fluid-ng/10.1.21`) |
| `sources/zm-build/10.1.21/0004` | `utils.sh` checks the value; the 11 `zimbra-*.sh` scripts add it to `@@VERSION@@` |
| `sources/packages/10.1.21/0007` | `package.def` adds it to `PKG_APPEND` and `PKG_OS_TAG`, after the stub is included; the value is read by the shell from the environment, never pasted into a command |
| `outils/paquets/construire-tiers.sh`, `dans-conteneur.sh` | reads `n`, passes it to the container; `dans-conteneur.sh` refuses to build without it |
| `outils/paquets/chaine.py`, `comparer.py` | remove the suffix to find and compare the Zimbra package of the same version |
| `essais/archive.py`, A8 | all the versions of the archive carry the same `+zcsng<n>` |

`pkg-build.pl`, `utils.sh` and `package.def` also accept the absence of a suffix, to remain usable outside
our chain. On the installation side, the scripts that read the installed versions (`determineVersionType` and
`suggestedVersion` of `utilfunc.sh`, `getInstallStatus` of `zmsetup.pl`, `zmupgrade.pm`) stop before the system
part of the version: the suffix changes nothing in how they read it.

**Tests of 2026-11-08, without a VM:**

- Rendering of the recipes by `make` (openssl, jetty, aspell): suffixed versions; exact dependencies go through
  `${binary:Version}` and follow.
- `pkg-build.pl` in the jammy build image, without network: an exact dependency becomes
  `(= 10.1.21.1788340199-1.u22+zcsng1)`, dpkg installs the two packages; the value `1;id` is refused.
- `package.def`: a value that tries to run a command is refused, and nothing is run.
- apt offline, on dummy packages with real versions: without a pin, ÉGALE is replaced, DESCEND stays
  the zcsplus one; with the pin, DESCEND goes back down to ours; a package of the same version without a suffix is
  never replaced. The file written by `apt_repository` (taken as it is from the script) is read by apt, as 0644
  root:root, and a second run changes nothing.
- `dpkg --compare-versions`: 15 cases passed (zcsplus, Zimbra, our GA.1, GA.3 and GA.4, `n` compared as a number,
  `>=` dependencies of the shlibs always satisfied).
- A8 fails on GA.3 (27 packages without a suffix), passes on a dummy archive that is fully suffixed, fails on
  two mixed suffixes.
- `comparer.py`: the suffix is not a difference; a real difference in `Depends` is always reported.
- The `zm-build`, `zm-pkg-tool` and `packages` series, replayed from their base, give the expected tree.

Still to validate on a GA.4 build and an installation: A8 passes, the installation works, and
`versions.py` shows the ÉGALE cases resolved and the DESCEND cases still blocking without the pin.

## Apt repository

Written on 2026-11-08. The goal is that the installation fetches only from us: test A7 of
`essais/archive.py`.

### Publishing

```sh
python3 outils/depot/depot.py publier <repository> jammy <directory of .deb> --gnupghome <GnuPG directory of the subkey>
python3 outils/depot/depot.py publier <repository> noble <directory of .deb> --gnupghome <…>
python3 outils/depot/depot.py verifier <repository>
```

`--essai` says what would be published, without writing anything. The tool uses only the standard library, `gpg` and
`gpgv`. It reads a package compressed with zstd through `compression.zstd` (Python 3.14 and later), otherwise through `dpkg-deb`.

```
pool/<suite>/<initial>/<package>/<package>_<version>_<arch>.deb   never replaced, never removed
instantanes/<pass>/dists/<suite>/      Release, InRelease, Release.gpg, main/binary-amd64/Packages{,.gz,.xz}, by-hash
instantanes/<pass>/dists/<other suite> -> the snapshot where it was last published
instantanes/<pass>/pool -> ../../pool
instantanes/.<pass>.tmp                a publication being written, renamed when it is complete
dists/<suite> -> ../instantanes/<pass>/dists/<suite>     the current state, switched with a single rename
SHA256SUMS, SHA256SUMS.asc              all the files of pool/ and instantanes/, signed before the switch
journal.jsonl                           what each publication added or skipped
```

The publication rules:

- **A publication only adds.** A package already published under the same name, version and
  architecture is skipped if it has the same bytes. If it has other bytes, it is refused, and nothing is
  published. New content requires a new version, so `n` goes up ("Versions").
- **Each package is checked before anything is written.** Its name must be `zimbra-*` or `fluid-ng-*`, which the pin
  covers. Its version must carry our revision (`+zcsng<n>` or `-fluidng<n>`), with no epoch. It must not
  carry the marker of the other series (`UBUNTU24`, `u24`, `24.04` in `jammy`, and
  the reverse), and its architecture must be `amd64` or `all`. The fields that only the index sets
  (`Filename`, `Size`, `SHA256`…) are removed from the `control`.
- **We build only on what a client would accept.** The current index is read again after its signature has been
  verified against the distributed public key.
- **Signature by the subkey alone** (`--local-user <subkey>!`, SHA-512), in `InRelease` and in
  `Release.gpg`. The result is verified by `gpgv` against the distributed public key, before any
  switch. The tool warns 90 days before the subkey expires.
- **The public key and the subkey are the ones we give** (`--cle-publique`, `--cle`), ours by
  default. Before any reading, the public key must have a single primary key, ours. The subkey must
  be one of its signing subkeys, neither expired nor revoked. After signing, `gpgv` must name that
  subkey. A test repository is thus published with the test subkey and `fluid-ng-apt-essai.asc`, and with nothing
  else.
- **Snapshots.** Each publication is a snapshot of the whole repository. A client is set on a
  past state by `URIs: https://apt.eyona.com/instantanes/<pass>`. The indexes of the previous
  publication remain served by hash (`Acquire-By-Hash`): a client that read the old
  `InRelease` just before the switch still finds its indexes.
- **An interrupted publication blocks the next one, without erasing anything.** A publication writes its snapshot
  in `instantanes/.<pass>.tmp`, then renames it. If interrupted before that, it leaves this remnant. An interrupted copy
  likewise leaves a `.tmp` in the pool. As long as such a remnant is in the served tree, `publier`
  refuses, `--essai` included, and writes nothing. Its message gives, for each remnant, the command that
  moves it into `<repository>.quarantaine/<timestamp>/`. This directory is next to the repository, outside what a mirror
  pulls. `depot.py` deletes nothing: the fate of the remnant, once moved, is a human decision. The account
  that publishes must be able to create `<repository>.quarantaine`, or find it already created (0700). `SHA256SUMS`
  never lists a path any element of which starts with ".".
- **`SHA256SUMS` changes as a block.** The list and its signature are written under names ending in `.tmp`, and the
  pair is verified by `gpgv`. Then the list is renamed, and the signature last. A reader never
  sees a partial signature. During the few microseconds between the two renames, it may see the
  new list with the old signature: reading again is enough.
- **The list before the switch.** `SHA256SUMS` is remade and signed as soon as the snapshot is renamed, before
  `dists/<suite>` names it. A mirror that pulls according to the list therefore never sees `dists/` name a
  snapshot that the list does not hold, neither during a publication nor after an interruption. An interruption before the switch
  leaves the previous index: the replayed publication is published again, and the pool keeps what it already has.
  An interruption after the switch loses only the journal lines. `verifier` reports any served file that the
  list does not hold.
- **The web server must follow symbolic links.** The repository is copied with `rsync -a`, which keeps them.
  What starts with "." (`.verrou`, `instantanes/.<pass>.tmp`) and what ends in
  `.tmp` is left out.
- **`Valid-Until`** (`--valide-jours`) is disabled by default. It protects a client against an old
  index being replayed, but it forces us to sign again before the deadline. See the open questions.

### Installing from our repository

Patch 0005 of `sources/zm-build/10.1.21` makes `install.sh` write our apt source
(`zcsngConfigureApt` in `util/utilfunc.sh`):

- The source is a deb822 file, with the key that the archive supplies in `util/`, as a copy of
  `outils/depot/zcs-ng-apt.asc`. A7 checks that they are identical.
- Apt trusts this key only for this source (`Signed-By`). There is no key server any more.
- With our repository, the pin is written.
- Zimbra's sources are removed, with `trusted.gpg.d/zimbra.gpg`, which apt trusted for all
  sources.

`ZCSNG_APT` chooses between our repository (`zcs-ng`, the default for `install.sh`) and Zimbra's FOSS repositories served
by our mirror (`miroir-zimbra`, with Zimbra's key pinned), until ours is online.
`ZCSNG_APT_URI` changes its address. `fluid-ng-installer` passes `APT_REPOSITORY` and `APT_URI`, by default
`zimbra-mirror` as long as our repository does not exist, and applies the same function in `configure`
([installeur.md](installeur.md), "Apt repository"). `zimbra-core` supplies the keys and the function in
`/opt/zimbra/libexec/installer/util/`.

### What the installation still took from Zimbra

Survey of 2026-11-08 on the GA.3 22.04 archive and the content of all its packages:

| Where | What | Became |
|---|---|---|
| `util/utilfunc.sh`, in the archive and in `zimbra-core` | apt source on `repo.zimbra.com`; key `9BE6ED79` requested from `keyserver.ubuntu.com`; RPM keys on `files.zimbra.com` | patch 0005: our source, the archive's key; the RPM branch is removed |
| `zimbra-core`: `bin/zmonlyofficeinstall` | apt source on `repo.zimbra.com` | never reached: it stops straight away without `zmbackupquery`, a Network tool that none of our packages supplies. An exception that A7 checks. Our `zimbra-onlyoffice` comes from `paquets/` |
| `bin/checkLicense.pl`, `verifyLicense…` in `utilfunc.sh` | `license.zimbra.com` | paths reserved to Network (`ZMTYPE_INSTALLABLE=NETWORK`), dead in FOSS; to be removed with the rest of the Network code |
| `zimbra-attrs.xml`, `zmupgrade.pm`, LDIF of `zimbra-ldap` | `www.zimbra.com/aus` | default value of `zimbraVersionCheckURL`; the check is switched off by the installer (test S7) |
| documentation of `zimbra-common-mbox-docs` | `repo.zimbra.com`, key server | text, no effect |

**`files.zimbra.com`**: the installation no longer asks for it at all. The build still does:

| Where | What | Proposal |
|---|---|---|
| `build.pl`, `TP_JARS` | six jars from `files.zimbra.com/repository/`, hard-coded addresses | they are pinned in `outils/miroir/fichiers.json` and served by `https://miroir.eyona.com/fichiers/files.zimbra.com/repository/…`. `build.pl` does not download a jar that is already in `~/.zcs-deps`: `construire-archives.sh` would put them there from the local mirror, without a patch |
| `construire-zcs.sh`: `--build-thirdparty-server=files.zimbra.com` | `zimbraThirdPartyServer`, Ivy resolver (`zm-zcs/ivysettings.xml`) | the frozen Ivy cache, already planned; then our file mirror, which keeps the paths of `files.zimbra.com`. To check: the exact form of the address that `ivysettings.xml` expects |
| recipes of `packages`: OpenJDK, ClamAV base | `files.zimbra.com/downloads/` | already taken from the mirror by the chain (`fichiers.json`) |

### Tests of 2026-11-08, without a VM

They ran with throwaway keys: a primary certification key, and a signing-only subkey in a second GnuPG
directory, as on the machine that signs. They can be replayed with
`outils/depot/essais/lancer.sh <work directory> [<Util/ of zm-build with patch 0005>]`, with
`MOTEUR=container` on macOS, or `podman` (path not yet tried).

- **Publication**, 15 tests, all passed:
  - five faulty packages refused (name, revision, epoch, other series, architecture), and nothing
    published;
  - republishing the same bytes publishes nothing; the same version and name with other bytes are
    refused, and `dists/` does not move;
  - a second revision, then noble;
  - a jammy package refused in noble;
  - the primary key (certification only) does not sign;
  - a repository read again with another public key is refused;
  - `verifier` sees a changed byte in the pool and an altered `SHA256SUMS`.

  Under Python 3.10, the zstd packages are read by `dpkg-deb`.
- **apt**, in jammy (apt 2.4) and noble (apt 2.8) containers, without network, the repository served on
  127.0.0.1 (`python3 -m http.server`; on noble, without python3, a small Perl server):
  - `update` and `install` pass;
  - a past snapshot offers only its own version, and allows a rollback;
  - are refused: another key (`NO_PUBKEY`), a missing key, a source without `Signed-By`
    (`NO_PUBKEY`), a modified `InRelease` (`BADSIG`), modified indexes, including in `by-hash`
    (`unexpected size`), a modified package in the pool (`Hash Sum mismatch`), an unsigned
    repository (`not signed`).
- **`zcsngConfigureApt` on the container's apt**:
  - it writes the key, the source and the pin, as 0644 root:root;
  - it removes Zimbra's source and key;
  - apt installs from our repository, with priority 1001;
  - a second run writes nothing;
  - a wrong key is refused, even when apt keeps its old indexes;
  - in `miroir-zimbra`, the source carries 87, 1000 and 1010 and the pin is removed;
  - an invalid address or mode is refused.
- **`apt_repository` of the installer**, on a `zimbra-core` tree: already up to date, pin
  put back, `no`, old `zimbra-core` reported, wrong key refused. The same tests pass
  on jammy and noble.
- **A7**: fails on GA.3 (Zimbra's addresses, neither key nor source of ours). It passes on GA.3
  once its archive and `zimbra-core` carry the files of patch 0005, with the verified exception of
  `zmonlyofficeinstall`. It fails again when `util/` carries another key.

Still to do with the real key, on the machine that signs: the first publication (below). Then
a build with patch 0005, installed in `miroir-zimbra`, then in `fluid-ng` once the repository is
online.

### Assembling what we publish

`outils/depot/assembler.py` gathers, for a series, the packages of a publication in a directory, which
`depot.py publier` takes as it is:

```sh
python3 -I outils/depot/assembler.py <output> <jammy|noble> --chaine <work directory of chaine.py> --recettes <recipes> \
    --info <info.jsonl> [--sans-arbre <reason> --arbre-ancien <tree>...] \
    --archive zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz --paquet <packages built separately> \
    [--pool <directory>] [--garder-dbg] [--exclure <name>] [--tolerer-refus] [--exiger-dependances]
```

The inputs:

- the pass of the third-party package chain: its work directory (`--chaine`) and the recipes that were given to it
  (`--recettes`). For each recipe of `build-order`, the tool takes the packages of its last
  build, in `sorties/<recipe>/`. `--pool` additionally takes a directory of packages of the chain, without this
  check;
- the `zimbra-*` packages built by zm-build, taken from `packages/` of the archive;
- the modules and the keyring (`paquets/*`).

Its rules:

- **The whole chain or nothing.** Each recipe of `build-order` must have its packages. The file is read by
  `chaine.order`, the chain's own reader, never a second one: only the indented lines under a platform header
  ("RHEL6 only:") are set aside. A `build-order` that `chaine.order` refuses (indented line outside a
  section, duplicate recipe) is refused here too. For each recipe:
  - the last line of `chaine.jsonl` is a success. It is that of a rebuild by `--seulement`, if there
    was one;
  - `sorties/<recipe>/` holds exactly the `.deb` files that this line lists.

  A recipe of `chaine.jsonl` absent from `build-order` shows that the recipes are not those of the pass.
  A line of another series is refused. In all these cases, nothing is written, even with `--tolerer-refus`.
  `assemblage.json` keeps the checksum of `build-order` and the packages of each recipe.

  Two exceptions, two explicit lists in `assembler.py`, each with its reason. The tool never guesses them:
  a recipe is entered there by a decision, taken in the code.
  - `NO_PACKAGE`, per series: the recipes that legitimately build no package for that series. A listed
    recipe must have succeeded without a package. If it builds one again, or if it is no longer in
    `build-order`, it is refused until the list is corrected. The list is empty today.
  - `RETIRED`: the recipes deliberately removed from `build-order`, for which a pass built earlier keeps the lines
    and the `sorties/`. These lines are set aside, nothing from them is published, and `assemblage.json` notes them
    (`retirees`: the reason, the code and the packages left out), like the `RETIRED` line of the output. A listed
    recipe that `build-order` still names is refused. The list holds the six recipes that series 0058 removes:
    `thirdparty/apr`, `apr-util`, `httpd`, `php`, `zimbra/apache-base` and `zimbra/apache-components`. Pass c47,
    made at tree 46e9ed73, built them. The three that 0114 removes are added: `thirdparty/unbound`,
    `zimbra/dnscache-base` and `zimbra/dnscache-components`.
- **Against the final tree.** A pass spreads over several states of the `packages` series. Each retained line
  is therefore compared with the final tree, which `--info` describes (`chaine.py --info-seulement` on the recipes as
  they are). `info.jsonl` must describe the tree where the recipes are.
  - Always: the same `zname` and `pvers`.
  - When the line says what its build read:
    - the same tree of `packages/<recipe>`, committed at build time as today;
    - the same blob for each shared makefile.
  - `versions.def` is read by all the recipes. A change of its blob alone is reported, and it is `zname` and
    `pvers` that decide. Otherwise, every new version of one recipe would make all the others rejected.
  - **Older lines**: a line written before `chaine.py` recorded the tree is accepted only with
    `--sans-arbre <reason>` and at least one `--arbre-ancien`. The tool lists these recipes. It writes in
    `assemblage.json` the reason, these recipes, and the `git diff --stat` from each old tree to the final tree:
    it is the check done by hand, recorded. `--sans-arbre` is refused when all the lines have their
    tree.
- **The build's revision.** What we build (`--chaine`, `--pool`, `--archive`) must end with the
  `+zcsng<n>` of `sources/revision-zcsng`. A package of `paquets/` (`--paquet`) carries its own revision,
  `-zcsng<m>` or `-fluidng<m>`. Otherwise it is refused.
- **The same checks as `depot.py publier`.** Name `zimbra-*` or `fluid-ng-*`, revision `+zcsng<n>` or
  `-fluidng<n>` without an epoch, `amd64` or `all`, no marker of the other series. What would be refused at
  publication is refused here, and listed. The exit code is then 1, except with `--tolerer-refus`.
- **One package per (name, version, architecture).** The same bytes coming from two origins are kept only
  once. Different bytes stop everything, and nothing is written.
- **Against what is already published** (`--publie <repository>`, repeatable). A package whose name, version and
  architecture are already in the repository's pool (`pool/<suite>/…`, never replaced) with other bytes stops everything,
  nothing is written. The `ALREADY PUBLISHED` line names the package and gives the two SHA-256 values: new content requires a
  new version. The same bytes are a republication: the package is kept, reported ("already published … same
  bytes") and listed in `assemblage.json` (`deja_publies_identiques`), and `depot.py publier` will skip it.
  `depot.py publier` already refuses this case, but only at publication. On 2026-11-09, a test GA built
  separately carried `pkg-build.pl` packages at the versions that the repository was publishing, with other bytes (timestamps,
  the GA's label in the content), and the VM saw them as downgrades.
- **Exclusions.** The `-dbg` and `-dbgsym` packages are set aside, except with `--garder-dbg`. Packages can be
  set aside by rule, whatever the inputs (`EXCLUDED` of `assembler.py`), and the output says so. The list is
  empty since `fluid-ng-2fa` joined v1 (the maintainer, 2026-11-12). Adding a package to it or removing one is a decision
  taken in the code, not on the command line. `--exclure <name>` sets aside one more, for one
  assembly.
- **Dependencies.** Every dependency on `zimbra-*` or `fluid-ng-*` (`Depends`, `Pre-Depends`, taking the
  `Provides` into account) must be satisfied within the set. Versions are compared as dpkg does it: 231 pairs
  tried against `dpkg --compare-versions`, with no difference. Those that are not satisfied are listed;
  `--exiger-dependances` makes them blocking, which is what we do for a real publication. The GA.4 archive alone
  leaves 10 (jammy) or 11 (noble) unanswered: the `zimbra-*-components`, `zimbra-memcached` and
  `zimbra-jetty-distribution`, which the chain supplies.
- **Output.** The `.deb` files under their canonical name: linked when possible, otherwise copied, then checked. With
  them, `assemblage.json` (inputs and their checksums, counts per origin, retained, duplicates, refused, excluded,
  dependencies) and `sbom.json` (CycloneDX: one component per package, with the components of its own SBOM when
  `<package>.sbom.json` is next to it).

Tests of 2026-11-08, on the GA.4 archives, dummy pools and the delivered modules (under Python 3.15 and
3.10). They can be replayed with `outils/depot/essais/assembler.sh <work directory> <22.04 archive> <24.04 archive>`, with a
dummy `zcs-ng-exclu`, set aside by `--exclure`, and the real keyring (13 points):

- jammy: the 27 packages of the archive, 2 from the first pool and 1 from the second, the keyring, that is 31 packages. The
  debug package and `zcs-ng-exclu` are excluded, with their reason, and `EXCLUDED` is empty. A package without a suffix and a
  package of the other series are refused. A duplicate with identical bytes is kept only once.
- noble: 28 packages.
- A byte conflict writes nothing. An archive of the other series is refused, like a non-empty output.
  `--garder-dbg` and `--exclure` do their job.
- The 31 jammy packages were published with a throwaway key. `verifier` finds no problem, and apt reads the
  31 packages and their dependencies.

These 13 points remain passed with the revision rule: all the packages of GA.4 carry `+zcsng1`.

`--publie`, test of 2026-11-09 (5 more points, 18 in all, on the same GA.4 archives): a pool that carries the
`zimbra-openssl` of `c/` (same name and same version as that of `a/`, other bytes) makes the assembly of `a/` be refused,
both checksums reported, nothing written; a pool that carries the bytes of `a/` lets it through, and `assemblage.json` notes it;
a directory without `pool/` is refused.
`--chaine` and the revision have their own tests, with those of `controler.py` (below).

`--precedente <archive>` takes the archive of the previous GA, of the same series. Each retained package whose name it
carries must not be lower than its own, according to `dpkg --compare-versions`. Otherwise, the assembly is refused, both
versions reported, and nothing is written: apt would not upgrade that package, and `full-upgrade` would refuse the whole archive.
`--precedente` and `--zimbra` compare through the same function, `dpkg_compare`: a dpkg code other than 0 (yes) or 1
(no), a version that it refuses for example, is a refusal of the assembly, never a "no" that would let it through.
A name that the previous GA carries and that the set no longer has is only named (a package deliberately removed, such as
`zimbra-dnscache`). `assemblage.json` notes the archive, its checksum and the counts (`ga_precedente`). Sending a
GA passes `--precedente`, as it passes `--zimbra`.

Tests of 2026-12-04, by `outils/depot/essais/precedente.sh <work directory>` (dummy archives from `faux-deb.py`, python3 and
dpkg, without a container, 9 points):
- the upstream date (`zimbra-timezone-data` 4.0.0.1793337383 against 4.0.0.1794232800) is refused, both
  versions reported, nothing is written;
- the import date passes, and `zimbra-dnscache` is named absent;
- assemblage.json notes it;
- the same archive on both sides passes;
- an archive of the other series is refused, and so is an archive with no package;
- without `--precedente`, nothing is compared;
- `dpkg_compare`: 0 gives yes, 1 gives no; a version that dpkg refuses (code 2) is a refusal, in `below_zimbra`
  too. This point fails on the earlier assembler.py ("passed without refusal").
On the earlier assembler.py, 7 of the first 8 points fail. On the real 2431 archives, before the fix, compared with
those of GA 113: a single refusal per series, `zimbra-timezone-data`. Of 25 names, 24 are compared, and
`zimbra-dnscache` is named absent.

### First publication (internal test repository)

On the build and signing machine, once the pass of the third-party packages is finished. The repository stays
internal: nothing is copied to `apt.eyona.com`, whose going online is still to be decided.

```sh
cd <up-to-date fluid-ng tree>
T=<work directory>; DEPOT=<test repository>; G=<GNUPGHOME of the signing subkey>

# 0b. The verifier of each module, on the FINAL .deb (the ones that go into --paquet), before assembling. Every module of the
#    GA that was rebuilt has its own paquets/<module>/verifier.py, independent of its builder; the GA 152 went to the
#    rehearsal with a convert whose manifest named a class the jar did not hold, because this one was never run on it.
#    Python 3.14 (the .deb are zstd). The modules that carry two .deb take the second as an argument (office-ds,
#    zimbra-onlyoffice: the upstream Document Server). Say in the GA's ticket which ones ran. Any other result than pass stops.
for m in 2fa admin archive-keyring convert eas front gateway migrer office spell; do
    python3.14 -I paquets/fluid-ng-$m/verifier.py <fluid-ng-$m_*.deb of the set> | tail -n 2
done
python3.14 -I paquets/fluid-ng-office-ds/verifier.py <fluid-ng-office-ds.deb> <onlyoffice-documentserver.deb> | tail -n 2
python3.14 -I paquets/zimbra-onlyoffice/verifier.py <zimbra-onlyoffice.deb> <onlyoffice-documentserver.deb> | tail -n 2

# 0c. The branches that a review found CONFORME and that are not in the line. The register
#    outils/depot/branches-conformes.txt names each such branch with its state: joined, taken (by which commit of the line) or set aside
#    in writing (which GA takes it, or the decision). « taken » proves only that the commit named is an ancestor of the line: the
#    author names the one that carries the branch's content. The branch gets its line in the register from its author, in the commit
#    of the ff or of the push, under the branch name that the review gives in its verdict (the assembly does it at the join if the
#    author did not). The tool refuses while a branch of the register has commits (`git log --cherry-pick --right-only <line>...<branch>`) that the line does not have, and
#    while a « set aside » has no reason. Fetch every remote first (the branches of the open-source repository come as `os/<branch>`).
#    Nothing is assembled before it passes. The test: outils/depot/essais/branches-non-jointes.sh.
python3 -I outils/depot/branches-non-jointes.py <line, e.g. origin/fluid-ng/ga153> outils/depot/branches-conformes.txt --remote os

# 0d. The versions against the previous GA's archive, each series: no package of the new archive below its namesake in the previous one,
#    as `dpkg --compare-versions` reads it. The `+zcsng<n>` suffix does not show a downgrade: the five packages that carry the date
#    of the last patch of zm-mailbox went down in the first build of archive 2446 (last patch dated 14-12, the one of the 2445 21-12),
#    under a higher +zcsng3. Run it on the build's archive, before the repacking; the assembler does the same on what it keeps
#    (`--precedente`, step 1). Code 1 refuses, with the two versions said. Test: outils/depot/essais/precedente.sh.
python3 -I outils/depot/versions-archive.py jammy <zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz> <the previous GA's archive, same suite>
python3 -I outils/depot/versions-archive.py noble <zcs-10.1.21_GA_<n>.UBUNTU24_64.<date>.tgz> <the previous GA's archive, same suite>

# 1. Assemble, one series after the other. Nothing must be refused or left without a dependency.
#    --publie: the repository where we will publish, if it already has a pool (otherwise, omit it).
python3 -I outils/depot/assembler.py "$T/jammy" jammy --chaine <jammy pass> --recettes <its recipes> \
    --archive <zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz> --paquet <paquets/* built> --exiger-dependances \
    --precedente <the previous GA's archive, same suite> --publie "$DEPOT"
python3 -I outils/depot/assembler.py "$T/noble" noble --chaine <noble pass> --recettes <its recipes> \
    --archive <zcs-10.1.21_GA_<n>.UBUNTU24_64.<date>.tgz> --paquet <paquets/* built> --exiger-dependances \
    --precedente <the previous GA's archive, same suite> --publie "$DEPOT"
#    Read both assemblage.json files again: per origin, excluded, refused, dependencies.

# 1b. Each third-party recipe that the line changes has its package in each assembly, at the version of the recipe (the pool is
#    taken whole, without asking the recipes: the first assembly of the rehearsal kit of GA 154 carried the pool of GA 153, and
#    five recipes changed by the patches 0128 to 0133 were the old packages, with nothing to say so). <n> is the last patch of the
#    previous GA (0127 for GA 154). info.jsonl: chaine.py --info-seulement on the recipes as they are, one per series. Code 1 refuses.
#    The recipes' tiers are built by the chain (a pass of chaine.py --seulement on these recipes, images and seeds as the earlier passes),
#    never taken from another chain. Test: outils/depot/essais/tiers-recettes.sh.
python3 -I outils/depot/tiers-recettes.py jammy "$T/jammy" <info-jammy.jsonl> --recettes <recipes' packages/> \
    --patchs sources/packages/10.1.21 --depuis <n>
python3 -I outils/depot/tiers-recettes.py noble "$T/noble" <info-noble.jsonl> --recettes <recipes' packages/> \
    --patchs sources/packages/10.1.21 --depuis <n>

# 2. Dry run: what would be published, without signing or writing.
python3 -I outils/depot/depot.py publier "$DEPOT" jammy "$T/jammy" --gnupghome "$G" --essai
python3 -I outils/depot/depot.py publier "$DEPOT" noble "$T/noble" --gnupghome "$G" --essai

# 3. If the subkey has a passphrase: give it once to the agent, in this terminal.
export GPG_TTY=$(tty)
echo essai | gpg --homedir "$G" --local-user 'DB994BDDFB9B10D7E85E5864124735B446ABC52D!' --sign > /dev/null

# 4. Publish. The subkey and the public key are the default ones (DB99… and outils/depot/zcs-ng-apt.asc).
python3 -I outils/depot/depot.py publier "$DEPOT" jammy "$T/jammy" --gnupghome "$G"
python3 -I outils/depot/depot.py publier "$DEPOT" noble "$T/noble" --gnupghome "$G"

# 5. Read everything again: signatures, indexes, pool, SHA256SUMS.
python3 -I outils/depot/depot.py verifier "$DEPOT"

# 6. Check before serving (below). We serve only if all six checks pass.
python3 -I outils/depot/controler.py "$DEPOT" --assemblage "$T/jammy" --assemblage "$T/noble" \
    --amont <Zimbra indexes, copied by outils/miroir/apt.py --index-seuls>

# 7. The product SBOM, for CVE monitoring (docs/sbom-produit.md): on both assemblies, which are the whole GA,
#    in the GA's tree (the source.json files of the modules must give the delivered versions).
python3 -I outils/faille/sbom-produit.py --version <GA number> --date <its date> --recettes <its recipes> \
    --serie jammy="$T/jammy" --serie noble="$T/noble" --ivy <Zimbra repositories of the build> \
    --sortie "$T/sbom" --publier <directory of the veille-cve products>
#    Read controle.json again: no further unidentified jar, no recipe absent without a reason.
```

**Checking before serving**: `outils/depot/controler.py` reads the published repository again, writing nothing.

| Check | What must be true |
|---|---|
| C1 | `depot.py verifier`: signatures, `Release` and its files, pool and indexes, `SHA256SUMS` |
| C2 | `Valid-Until` according to the rule: absent as long as `--valide-jours` is 0; otherwise present, in the future, and no more than N days after `Date` |
| C3 | the current index of each suite is its assembly, exactly (same packages, same SHA-256), and the assembly is complete: done with `--chaine`, nothing refused, all dependencies satisfied |
| C4 | what we build carries the `+zcsng<n>` of `sources/revision-zcsng`, a package of `paquets/` its `-zcsng<m>` or `-fluidng<m>` |
| C5 | no package published under a name and a version that upstream has. The indexes of Zimbra's repositories are read in a copy of their signed indexes (`<upstream>/<repository>/dists/<suite>/`, made by `outils/miroir/apt.py --index-seuls`, from our mirror or from `repo.zimbra.com`), after `gpgv` has verified their signature against the pinned key (`outils/miroir/zimbra-apt.asc`, fingerprint in `apt.py`). If no index is read for a suite, the check fails: it would prove nothing |
| C6 | nothing that an assembly set aside by rule (`EXCLUDED` of `assembler.py`, empty today, and its `--exclure` options), neither in an index nor in the pool; each assembly carries `EXCLUDED`. The output says whether such a package was offered, then set aside |
| C7 | with `--precedent <repository>` (the repository of the previous publication): under the same archive number (that of `zimbra-core`), no package of the repository (ours, the archive's, a third party's) outside the installer's `SERVICES` changes version or arrives; the transition empty package of a service goes up with it. The services route updates only `SERVICES`, and the full route refuses an unchanged archive (`same_ga_refusal`): a mailboxd jar or a separate module that changes needs a new archive number. Test: `outils/depot/essais/meme-archive.py` (red: fluid-ng-2fa 0.9.5.2 → 0.9.5.3 under archive 2441, the first form of GA 142) |
| C8 | with `--precedent` too: no package published under the same name, version and architecture as in the previous publication with other bytes (apt sees no update, and what the old one pins stays: the exact `Pre-Depends` of a transition empty package, for example). Test: `outils/depot/essais/meme-archive.py` (red: `fluid-ng-eas` 0.2.2-zcsng1 rebuilt for a `fluid-ng-eas` in fluidng2) |

The exit code is 0 only if all eight pass (six without `--precedent`).

Tests of 2026-11-08, on this workstation, without a container or dpkg (`outils/depot/essais/controler.sh <work directory>`). The dummy
packages are made by `faux-deb.py`, and the keys are throwaway: ours, and one that plays Zimbra's for a
signed fake mirror. The dummy recipes are a git repository. 51 points, passed under Python 3.15 and 3.11:
- **`--chaine`**:
  - a whole pass is taken. It includes `beta`, rebuilt after a failure, and `gamma`, which comes after a
    RHEL6 section as in the real `build-order`. The `-dbg` and `zcs-ng-exclu` (`--exclure`) are set aside, and
    `EXCLUDED` is empty;
  - are refused, without writing anything:
    - a recipe never built, placed after the section;
    - an indented line outside a section, which `chaine.order` refuses;
    - a last build that failed;
    - `sorties/` other than `chaine.jsonl`;
    - a recipe outside `build-order`;
    - a line of another series;
    - `--chaine` without `--recettes`;
  - `NO_PACKAGE`: a listed recipe with no package is accepted, and kept in `assemblage.json`. A listed
    recipe that has packages is refused, like a listed recipe absent from `build-order`;
  - `RETIRED`: a line of `thirdparty/httpd`, from the real list, in a pass whose `build-order` no longer names it,
    is set aside and reported. None of its packages is in the assembly, and `assemblage.json` notes it.
    A listed recipe that `build-order` still names is refused, without writing anything;
  - control: with the `chaine.order` from before f3f5d1e, which stopped at the first header, these tests fail from the
    first point;
- **against the final tree**:
  - refusal of a recipe changed after its build, of a changed `package.def`, of a changed `pvers`, of an
    `info.jsonl` of another tree, of a line built from a recipe that was not committed and of today's recipes
    that are not committed;
  - `versions.def` changed, with identical `zname` and `pvers`: accepted, and reported;
  - lines without a tree: refusal without `--sans-arbre`, without `--arbre-ancien`, or with an unknown tree. Accepted with
    both, and `assemblage.json` carries the reason, the recipes and the `git diff --stat`. `--sans-arbre` is superfluous
    when all the lines have their tree;
- **the revision**: a chain package in `+zcsng2` and a `paquets/` package without `-zcsng<m>` or `-fluidng<m>` are refused;
- **`apt.py --index-seuls`**: from the fake mirror (`file://`), it copies `InRelease` and the indexes, without a pool, and
  `controler.py` passes on that copy. An upstream signed by a key other than the expected one is refused. Run on
  `repo.zimbra.com` (repository `1010`) on 2026-11-08: 604 KB of indexes, signature verified, 365 packages read for jammy and
  307 for noble;
- **`controler.py`**:
  - on the publication, everything passes. C5 reads the upstream index (and passes on a repository that does not have the suite), and C6
    says that `zcs-ng-exclu` was offered then set aside. A `Valid-Until` of 7 days passes when it is expected;
  - each check fails on what it must see:
    - C1: a changed byte in the pool;
    - C2: a `Valid-Until` that is expected but absent, or present when the rule wants none;
    - C3: an index other than the assembly, or an assembly without `--chaine`;
    - C4: an assembly made with another revision;
    - C5: an upstream name and version published, no upstream index for the suite, or an upstream signed by
      another key;
    - C6: a `zcs-ng-exclu`, set aside by `--exclure`, placed in the pool.

**Serving the repository, for the duration of the test**: `python3 -m http.server`. It follows symbolic links (`dists/`,
`instantanes/<pass>/pool`) and answers several requests at once. It is bound to the internal address seen by the VM,
not to all addresses, and stopped after the test:

```sh
python3 -m http.server <port> --bind <internal address> --directory "$DEPOT"
```

Plain http is enough for an internal test: apt verifies the signature of `InRelease` and the checksums of each index
and each package, and a changed byte is refused (`outils/depot/essais/apt.sh`, steps 6 to 9). The public repository
will be served over https.

**The test machine**, installed in `zimbra-mirror`:

1. In its answers file, set `APT_REPOSITORY=fluid-ng` and `APT_URI=http://<internal address>:<port>`.
   Run `fluid-ng-installer check`, which reads the repository's `InRelease`, then `fluid-ng-installer configure`. The source
   and the pin (on the address) are written, and the `zimbra-mirror` source is replaced.
2. `apt-get -s dist-upgrade`, to be read again: we expect our third-party packages (`+zcsng1`) in place of Zimbra's,
   and nothing removed. If Zimbra's mirror carries an upstream version more recent than that of our chain, the
   pin makes apt go back down to ours. These lines are read one by one. `apt-get -y` then refuses to go back down
   without `--allow-downgrades`, to be given only knowingly.
3. `apt-get dist-upgrade`, then `zmcontrol restart`, then the tests of `essais/serveur.py`.
4. `sudo python3 -I essais/apt.py --accepter-http`: we expect 9 OK.

### Checking an installation

```sh
sudo python3 -I essais/apt.py [--mode fluid-ng|miroir-zimbra] [--sans-update]
```

On the installed server, with no dependency other than the standard library (Python 3.10 and later). The mode is read
from the source. The script writes one `OK` or `FAIL` line per point, and returns 0 only if everything passes:

1. `fluid-ng.sources` (`zcs-ng.sources` on a server set up before GA 152, never both): owned by root, 0644,
   a single stanza, the right series, over https, `Signed-By` on our keyring;
2. the keyring: the expected primary key, and that one alone, writable by root only;
3. nothing of Zimbra's left: none of its sources, and its key in no global keyring (`trusted.gpg`,
   `trusted.gpg.d`, read without gpg);
4. the pin: priority 1001 on the host of our repository; no pin in `miroir-zimbra`;
5. `apt-get update`: no warning on our source, no signature message;
6. apt uses our source (`o=zcs-ng`), and no `zimbra.com` address;
7. the `zimbra-*` and `fluid-ng-*` packages:
   - in `fluid-ng`, they are ours, at 1001, or at 1002 for those of the installed GA, present in our
     repository;
   - in `miroir-zimbra`, none of ours has a Zimbra mirror version as its candidate;
8. `apt-get -s dist-upgrade`: nothing of ours is replaced by a version from elsewhere, nothing is removed, and
   nothing of ours is downgraded. A `zimbra-*` installed above our repository, which the pin at 1001 would downgrade,
   is named (`docs/installeur.md`, "Above our repository");
9. the packages of the installed GA (the installer's list): each at its version, its candidate, at 1002
   (`docs/installeur.md`, "GA packages: held at their version"). Passes on a server that `fluid-ng-installer` did not set up.

In `outils/depot/essais/apt.sh` (step 12, jammy), the script passes its 9 points on the apt set up by
`zcsngConfigureApt`. That apt is then damaged in three ways:

| What is changed | What the script says |
|---|---|
| a higher version of one of ours, without a suffix, offered by another origin | nothing: the pin keeps it away |
| the same, with the pin removed | `FAIL` in 4, 7 and 8 |
| Zimbra's key placed in `trusted.gpg.d`, and a `repo.zimbra.com` source | `FAIL` in 3 |

The source, the pin and the key of before GA 152 are then laid beside the new ones: apt refuses both
sources ("Conflicting values set for option Signed-By"), and the script says `FAIL` (in 1, 2 and 4 at least). With the
new names removed, it passes on the old ones alone; `zcsngConfigureApt` then puts the new names back and
removes the old ones.

### The key on the servers: `zcs-ng-archive-keyring`

The copy of the key that `zcsngConfigureApt` writes (`/etc/apt/keyrings/fluid-ng-apt.asc`) changes only on a new
installation or on a `configure`. The signing subkey expires on 2028-11-06. Once it is extended, the public key
changes, and a server that has not received it will refuse the repository (`EXPKEYSIG`).

The package `zcs-ng-archive-keyring` (`paquets/zcs-ng-archive-keyring/`) carries the key in binary form in
`/usr/share/keyrings/zcs-ng-archive-keyring.gpg`, like `ubuntu-keyring`. A source points to it through `Signed-By`.
Unlike `ubuntu-keyring`, it puts **nothing** in `trusted.gpg.d`: the key is trusted only by the source
that designates it. A republished key becomes a new version of the package, published in the repository and signed by the
subkey that is still valid. The servers receive it with the other updates.

- **Build**: `construire.py <output>`. The key is `outils/depot/zcs-ng-apt.asc`, checked against
  `cle.json` (checksum of the file, primary key, signing subkey). The version is the key's publication date
  (`2026.11.08-zcsng1`). Two builds give the same bytes (`edab6f59…` today), without
  dpkg or gpg.
- **Verification**: `verifier.py <package>` checks the fields of `control`, the absence of a maintainer script,
  the files, their permissions and `md5sums`. It also requires a binary keyring with a single primary key, that
  of `cle.json`, with the signing subkey, and nothing under `/etc`.
- **Republishing the key**: extend the subkey with the primary key, republish `zcs-ng-apt.asc`, then update
  `cle.json` (checksum of the file, date, version). Then build, publish in both series, and
  sign with the subkey, which is still valid. Do it well before the deadline: a server that is switched off or not updated
  receives the key only at its next update.
- **Replacing the subkey** (rotation):
  1. add the new subkey;
  2. publish a keyring that carries the old one and the new one, signed by the old one;
  3. wait until the servers have received it;
  4. sign with the new one;
  5. revoke the old one and republish the keyring.

  A compromised subkey follows the same path, but the attacker can hold the servers back on the old keyring:
  each one must then be visited, using `fluid-ng-installer configure`.

Tests (`outils/depot/essais/`, jammy and noble):

- keyring v1, built with the throwaway key, is published;
- the subkey is extended, and keyring v2 published;
- a server installs v1 from the snapshot that carries it, points its source at `/usr/share/keyrings`, then receives
  v2 through apt (`--only-upgrade`);
- `apt-get update` stays without warnings, and `essais/apt.py` passes its 9 points;
- once the package is removed, apt refuses the source (`NO_PUBKEY`);
- `verifier.py` refuses a keyring of a key other than that of `cle.json`.

**Not yet wired in**, pending a decision: neither `install.sh` nor the installer installs the package, and
`zcsngConfigureApt` still writes `Signed-By` on the copy in `/etc/apt/keyrings`. The proposed wiring:

1. ship the package in the archive, next to the other `.deb` files;
2. make `zcsngConfigureApt` install the package before the source;
3. point `Signed-By` at `/usr/share/keyrings/zcs-ng-archive-keyring.gpg` when the package is there, at the copy
   otherwise.

`essais/apt.py` already accepts both paths.

## The chain

Each step has an input, an output and a test. Nothing moves on to the next step without its test.

| Step | Tool | Output | Test |
|---|---|---|---|
| 0. Import (monitoring) | `outils/miroir/` | up-to-date mirrors, log of what changed | signatures and checksums; human review of what comes in |
| 1. Sources | `outils/conteneur/preparer-sources.sh` | patched repositories, pushed to `src/<repository>.git` | tree verified against `sources/<repository>/<version>/arbre` |
| 2. Build | `outils/conteneur/construire-archives.sh` | 22.04 and 24.04 archives, checksums, SBOM | build without network; two builds of the same commit give the same bytes |
| 3. Archive | `essais/archive.py` (to be written) | report | content, owners, routes, no Zimbra address in the repository configuration |
| 4. Disposable VM | `outils/vm/` | VM installed by `fluid-ng-installer` | `essais/serveur.py`, `essais/exterieur.py`, then `serveur.py --marqueurs` |
| 5. Report | pipeline | JSON reports, summary, artefacts | a single `FAIL` stops the chain |
| 6. Publication | `outils/depot/depot.py`, by hand | `testing` channel | human signature, outside CI ([maintenance.md](maintenance.md)); `depot.py verifier` before copying to the public server |

The pipeline is a script that chains these steps on the build machine. GitLab's CI file will only call
it: the same command runs by hand, in CI, or urgently on a workstation.

Step 1 applies each series with `git am --keep-cr` (`preparer-sources.sh` and `essais/tri-images/tri-images.sh`): a patch of a
file with CRLF line endings (zm-ajax 0003, `ZMsg_fr.properties`) keeps its CRs, which `git am` otherwise strips and then no
longer applies. No other patch of `sources/` has a CR.

## The tests

The tests live in `essais/`, in Python, with no dependency other than the standard library. They run on
a freshly installed server, and on any neighbouring machine.

- **`serveur.py`** is run as root on the server. Its groups:
  - **installation**: services, version, secrets left by the installation;
  - **functional**: HTTPS, SOAP, web login, sending and receiving by SOAP and by SMTP, IMAPS, POP3S, Document
    Server, front, ActiveSync. The web login (F12) is done as in a browser: form, `login_csrf`,
    `ZM_TEST` cookie, `client=preferred`, redirects followed. It passes when the Classic client opens, with a
    `ZM_AUTH_TOKEN` cookie, without a marker of the modern interface or an error panel. A class of service left on
    `modern`, which the update removes, would otherwise lead to `/modern/`, which answers 404; F3, in SOAP, does not see it.
    Redirects are followed only over https, on the server's name. The test account is only in the default
    class: F12 therefore also reads all the classes, read-only (`zmprov -l gac -v`). It gives an ALERT when
    some are on `modern`, with their count and never their name, or when a class, or their list, cannot be
    read;
  - **amavis**: a clean mail, a GTUBE and an EICAR, processed by amavisd (AV1 to AV3). Each is skipped when the
    server's `zimbraServiceEnabled` does not have what it needs: `amavis` and `antivirus` or `antispam` for AV1,
    `amavis` and `antispam` for AV2, `amavis` and `antivirus` for AV3. The packages may be installed and their
    services left inactive: that is the server's configuration, not a defect;
  - **securite**: see the table below.

  It creates throwaway accounts in the default class of service, whose passwords are drawn at random,
  passed to zmprov through stdin and never printed, then it deletes them.
- **`tiers.py`** is run as root on the server, with the `versions.def` of the packages series from which the archive is
  made: `sudo python3 -I essais/tiers.py <versions.def>`. It checks the third-party packages that our patches change.
  It does not stop at their version, it uses them:
  - TLS handshake of our OpenSSL, curl and its bundle;
  - EICAR found by clamd, also in a RAR;
  - set and get on memcached, a DNS query to the cache;
  - amavis's ZeroMQ, a PNG drawn by RRDs;
  - Mail::DKIM loaded by amavisd and by the SpamAssassin plugin, RSA signatures of 1024 and 2048 bits,
    signatures without `h=`, without From in `h=` or without `bh=` (S1 to S4, `essais/dkim.pl`);
  - truststore of mailboxd and Jetty;
  - spell checker in French and German;
  - a mail delivered by Postfix, an authenticated search in OpenLDAP;
  - a stored procedure in MariaDB;
  - HTTP/2 and IMAPS through nginx.

  It also reads the NEEDED entries of all the ELF objects of `/opt/zimbra/common`. None must ask for a replaced soname
  (`libxml2.so.2`, net-snmp `.so.35`, OpenLDAP 2.4, OpenSSL 1.x), and all must be found. It keeps nothing:
  the files go into a temporary directory, and the memcached key, the MariaDB database and the test account are
  erased. Passwords go through a 0600 file or through the environment of a single command.
- **`exterieur.py`** is run from another machine. It checks the exposed ports, TLS, the certificates and the open relay. With
  `--console-ouverte`, run from a machine outside `ADMIN_NETWORKS`, E1 expects 9071 as R0 declares it and never 7071,
  and E8 checks under `ngadmin` that Classic answers 403 on 9071 and that `/ngadmin` is served.

**The R0 tests**, the administration console open to the network (S17 onwards in `serveur.py`), check the
protections that R0 relies on: two-factor authentication of the administrators, firewall, Classic reserved to
`ADMIN_NETWORKS` by nginx, bounded rate on 9071.
- **R0's state is read on the server**: the `inet fluid_ng` table loaded, which opens 9071 to the world or not, and the routes
  of `/etc/fluid-ng/nginx.d` (the `return 403` that reserves Classic, `limit_req`). When nothing says so, for lack of an
  installer table, `--console-ouverte non|ngadmin|tout` (or `no|ngadmin|all`) gives the choice of `OPEN_CONSOLE`.
- **Throwaway accounts**: delegated administrators with no rights at all, created by the test and deleted at the end, even on
  failure. Their passwords and their TOTP secrets are never printed. The results name neither the server, nor
  its address, nor the domain, nor an account: they count.
- **Inventory of the SOAP admin**: the installer (`zmprov fc`) and the `zmmailbox -z` of `serveur.py` and `proxy.py`
  go through the zimbra account, which the second factor exempts. Throwaway administrators do not all have the settings
  that `configure` writes (`ADMIN_ATTRS`): those of S18 to S21 and of S27, made this way
  on purpose:
  - with `fluid-ng-2fa`, R0 or not, a `configure` run while they exist writes these settings to them: S19, S21 and S27
    break;
  - under R0, they also make `status` fail for the duration of their run; outside R0, `status` reports it as an ALERT.
- **S17 and H2**: an administrator without `zimbraFeatureTwoFactorAuthAvailable` and `Required` at TRUE is a FAIL when
  the server shows that its installer sets them, an ALERT otherwise. What shows it: R0 open in the table,
  `--console-ouverte`, R0's rules in nginx, the H3 lock on administrators. An administrator not yet
  enrolled remains an ALERT, even under R0 (decision Q-C). Enrolled means, as for the installer
  (`TFA_ENROLLED`): a TOTP secret present and `zimbraTwoFactorAuthEnabled` at TRUE.
- **No attack tool**: the only deliberately wrong attempts are those of S21 (4 passwords and 3 codes) and of S27
  (7 codes), on their own accounts, through 7071 directly. Nothing else is changed on the server; S21 and S27
  unlock their own account through `zmprov ma`.
- **S22** counts the GETs of `/ngadmin/connexion`, not of `/`: the `return` of `/` comes before `limit_req`, which
  never counts it.
- **S25** is as strict as the installer's `status`. A domain preauth key is a FAIL under `tout`. Under
  `ngadmin`, it is an ALERT that states its reason: outside `ADMIN_NETWORKS`, 9071 returns `/service/preauth` as 403 (H5,
  which E8 checks from outside). It becomes a FAIL again if nginx's routes do not carry that reservation.

The commands that `serveur.py`, `tiers.py` and `apt.py` run do not see the terminal where the test runs (screen,
tmux, `ssh -t`). They have their own session and, with no input given, read `/dev/null`, as under cron:
- `zmprov` without a command, to which its commands are passed on standard input, enables line editing
  (`command_line_editing_enabled`, true by default). That takes the controlling terminal when there is one
  (`stty -icanon min 1 < /dev/tty`), and the test then waits at the keyboard. `su - zimbra -c` already opens a session
  of its own, without a terminal; `sudo -u zimbra -i` and a command run directly as root keep the terminal;
- a question, like the confirmation of `zmprov -l`, reads standard input: with no input, `/dev/null` answers it,
  and not the keyboard.

`essais/sans-terminal.sh <work directory>` checks this in a throwaway jammy, under `script`, which gives the test a terminal,
with a dummy `zmprov` that does the same (8 points). A control shows the wait caused by `sudo -i`; the earlier functions
waited in 4 cases out of 6.

Each security test names the attack that it replays:

| Test | Replays |
|---|---|
| S1 | zimbra replaces a binary that `sudoers` lets it run as root (CVE-2022-37393 class) |
| S2 | zimbra modifies a script that root runs through systemd, cron or logrotate (ZS-176 and its follow-ups) |
| S3 | ZS-176: escalation through the Document Server tree |
| S4 | ZS-177: Document Builder reached from outside, under several spellings |
| S5 | keys, passwords and `zmsetup` logs (`localconfig.xml`, private keys, `sqlMigration.log`) unreadable by other users |
| S6 | internal service (memcached, MariaDB, amavis, Document Server…) listening outside the loopback |
| S7 | call from the server to zimbra.com |
| S8 | address range in `zimbraMailTrustedIP` |
| S9 | nginx route added by zimbra |
| S11 | clear-text password before STARTTLS (IMAP, POP, SMTP) |
| S14 | rotation as root in a zimbra directory (logrotten) |
| S16 | reading of `nginx.access.log`: what users searched for in the webmail or the console |
| S17 | administration session with the password alone, by an administrator without two-factor authentication or by a system account |
| S18 | password alone of an enrolled administrator, on Classic through 9071 or 7071; provisional token taken for a session |
| S19 | `/ngadmin` session without a second factor, or for an administrator not yet enrolled |
| S20 | administration session through 443 |
| S21 | guessing an administrator's second factor; locking an administrator out with wrong passwords |
| S22 | flooding of 9071 open to the world |
| S23 | 7071 or an internal port opened to the world by a rule that is too broad; 9071 opened without R0 saying so |
| S24 | firewall rule added or removed by hand, table lost, unit disabled, without anything reporting it |
| S25 | domain preauthentication under R0: a session without a second factor |
| S26 | two-factor authentication extension missing or half installed, while the console or R0 depend on it |
| S27 | guessing an administrator's second factor: wrong codes counted up to the threshold, cleared by a correct code or by `zmprov ma` |
| S28 | execution of JSP pages on the server side by Zimlets: `zimbraZimletJspEnabled` at TRUE on the server (effective value, read by `zmprov gs`) |
| E1 | internal service reachable from the network; under `--console-ouverte`, 7071 reachable, or 9071 otherwise than declared |
| E2, E3 | old TLS accepted, invalid certificate |
| E4 | open relay |
| E7 | HTTP hardening headers |
| E8 | Classic reached on 9071 from the network, under R0 `ngadmin`, under several spellings of the path |

**Rule**: a flaw that is fixed or blocked leaves a test that replays the attack, and that test stays in the suite.
This is step 3 of "Reacting to a flaw" in [maintenance.md](maintenance.md). A provisional countermeasure has its
own as well, which shows the block.

## Changelog

The file [CHANGELOG.md](../CHANGELOG.md), at the root, lists the versions built (GA), from the most
recent to the oldest, for the maintainer and for whoever installs: features, fixes, versions of the third-party
components and of the modules, and where each version runs. It is written in plain language, without internal jargon, and does not
describe any flaw (the security fixes taken from upstream are named there only as such).

**Rule**: every merge into `fabrication` that changes what we deliver — a feature, a visible fix, a version of a
third-party component or of a module — adds its line under "Upcoming" in
`CHANGELOG.md`. When a GA is built, the "Upcoming" section is closed under that GA's number,
with its date and the `fabrication` commit, and a new empty "Upcoming" opens above it.

## Open questions

- Where the mirrors and the apt repository live once public: which server serves `git` and `apt` to the
  client installations? Meanwhile, they are on the build machine.
- The repository's signing key: who keeps it, where, and who signs in the absence of the usual person?
- The numbering on the day we no longer follow upstream. Until then, we keep upstream's plus the suffix
  `+zcsng<n>` ("Versions").
- **The public key on installed servers.** `zcsngConfigureApt` copies it from the archive, or from
  `zimbra-core`, when that runs: at installation, and at each `configure` of the installer. An update through
  apt does not renew it. Now the subkey expires on 2028-11-06. If it is extended without the servers
  receiving the republished public key, apt will refuse our repository (`EXPKEYSIG`). Proposed answer: the package
  `zcs-ng-archive-keyring`, built and tested ("Apt repository", "The key on the servers"). Wiring it
  into the installation awaits a decision.
- **`Valid-Until`.** Without it, a hostile mirror can serve an old signed index indefinitely, and
  hold a server on vulnerable versions. With it, we must sign again before the deadline (one week
  for Debian security), so we must keep the subkey within reach of regular work. To be decided together with the custody of the
  key.
- **`miroir-zimbra` and our packages of the same name.** The `zimbra-*` packages installed from the archive
  (`zimbra-common-*`, `zimbra-mbox-*`) are protected by no pin in this mode. If Zimbra's `1010` repository
  carries a higher version of one of them, `apt upgrade` would take it. That was already the case with `repo.zimbra.com` for
  GA.1 to GA.3. To check on a VM: `apt-cache policy zimbra-common-core-jar`.
