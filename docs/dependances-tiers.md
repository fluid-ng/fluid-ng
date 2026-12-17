# Declared dependencies between third-party packages (shlibs, Depends)

Study of 2026-11-08, no patch. The question: when a Fluid-NG package loads a library from another one (through its
RUNPATH `/opt/zimbra/common/lib`), does apt know about it?

## Sources

- **Packages**: the 211 packages of Zimbra's 1010 repository on jammy, without the -dbg packages, the dictionaries,
  `clamav-db`, `openjdk` and `jetty`. We take the most recent version of each, checked against the signed index. We
  collect:
  - the control fields;
  - the `shlibs` and `symbols` files;
  - for each of the 477 ELF objects, its SONAME, its NEEDED entries and its RUNPATH.
- **noble**: the Depends come from the signed noble index of the same repository. The NEEDED entries are assumed to
  be the same as on jammy: the noble .deb files were not scanned.
- **Ubuntu**: which package ships each soname, according to the `Contents-amd64.gz` of jammy and noble (snapshot
  20261101T000000Z).
- **Recipes**: the `.shlibs` files of our series at tree `cbac7663` (0001-0034).
- **Tools**: `outils/dependances/`, which can be replayed in a container.
  - `scan.py` reads the .deb files and produces `scan.jsonl`.
  - `consommateurs.py scan.jsonl consommateurs.json` resolves the NEEDED entries through the RUNPATH.
  - `ubuntu.py jammy=… noble=…` reads the Contents files.
  - `classer.py <Packages jammy> <Packages noble>` classifies each link.

## In short

- **100 links** from a package to a library of another Zimbra package. **60** are declared in both suites, **40** are
  not.
- **31 of the 40 come down to a single file**: `zimbra-openssl-lib.shlibs` says `libssl 1.0.0` and `libcrypto 1.0.0`,
  while the package ships `libssl.so.3` and `libcrypto.so.3`. So dpkg-shlibdeps finds no rule of ours and falls back
  to Ubuntu's `libssl3` (`libssl3t64` on noble). The 22 packages (18 recipes) that link OpenSSL therefore depend on
  Ubuntu's libssl, and none depends on zimbra-openssl-lib, except the zimbra-openssl CLI, from the same source, which
  declares it `(=)`.
- **The breakage is proven**:
  - our builds ask for `OPENSSL_3.2.0` symbols (curl, postfix), even `OPENSSL_3.4.0` (clamav);
  - jammy's libssl3 (3.0.2-0ubuntu1.30) stops at `OPENSSL_3.0.3`, and zimbra-openssl-lib 3.0.9, still in the 1010
    index, does not have `OPENSSL_3.2.0`;
  - our zimbra-curl installs without complaint next to a zimbra-openssl-lib 3.0.9, then
    `curl: /opt/zimbra/common/lib/libssl.so.3: version 'OPENSSL_3.2.0' not found (required by …/libcurl.so.4)`.
- **The others**:
  - **OpenLDAP** (4 links): fixed by 0024, when the consumers are rebuilt. On noble, nothing is declared, and Ubuntu
    does not have `libldap-2.5.so.0`.
  - **zimbra-perl-berkeleydb** (1): no zimbra-bdb-lib, and Ubuntu has no `libdb-5.2.so`.
  - **curl for clamav** (2): noise.
  - **libbsd on noble** (2): noise.

## 1. The producers

These are the libraries that other packages link through NEEDED. Modules loaded with `dlopen` are not listed here,
since nobody links them: Apache modules, `apr-util-1/*`, SASL plugins, OpenLDAP overlays, aspell filters,
`libphp.so`.

| Recipe | Package | Sonames shipped | shlibs in the series | Verdict |
|---|---|---|---|---|
| openssl | zimbra-openssl-lib | libssl.so.3, libcrypto.so.3 | `libssl 1.0.0`, `libcrypto 1.0.0` | **wrong**: does not cover 3, hence Ubuntu's libssl3 everywhere |
| openldap | zimbra-openldap-lib | libldap-2.5.so.0, liblber-2.5.so.0 | `libldap-2.5 0`, `liblber-2.5 0` | right since 0024 (1010 said `-2.4 2`) |
| openldap | zimbra-lmdb-lib | liblmdb.so.0 | `liblmdb 0` | right. But zimbra-lmdb-dev ships a real copy of `liblmdb.so`, and dh_makeshlibs generated `liblmdb 0 zimbra-lmdb-dev` for it (noise) |
| clamav | zimbra-clamav-lib | libclamav.so.12, libclamunrar.so.12, libclamunrar_iface.so.12, libfreshclam.so.3, libclammspack.so.0 | `libclamav 7`, `libclamunrar 7`, `libclamunrar_iface 7` | **wrong**: 7 instead of 12, and two are missing. Only consumer, zimbra-clamav, which declares `(=)` |
| unbound | zimbra-unbound-lib | libunbound.so.8 | `libunbound 2` | **wrong**. Only consumer, zimbra-unbound, which declares `(=)` |
| libevent | zimbra-libevent-lib | 5 libraries | 4 lines | `libevent_openssl-2.1 7` is missing; no consumer |
| aspell | zimbra-aspell-lib | libaspell.so.15, libpspell.so.15 | `libaspell 15` | `libpspell 15` is missing; no consumer |
| net-snmp | zimbra-net-snmp-lib | libnetsnmp*.so.45 | `… 45` | right since 0019 (1010 said 30 for .so.35 files) |
| libxml2 | zimbra-libxml2-lib | libxml2.so.16 | `libxml2 16` | right since 0021 |
| libsodium | zimbra-libsodium-lib | libsodium.so.26 | `libsodium 26` | right in the base (the 1010 .deb said 17) |
| mariadb | zimbra-mariadb-lib | libmysqlclient.so.18 | `libmysqlclient 18` | right |
| postfix | zimbra-postfix | libmariadb.so.3 (1010) | `libmariadb 3 zimbra-postfix` | gone with 0034, which no longer ships a library |

Also right: apr, apr-util, bdb (`libdb 5.2`, for `libdb-5.2.so`), curl, cyrus-sasl, freetype, heimdal (13 lines),
libart, libbsd, libltdl, libpng, opendkim, rrdtool, tcmalloc and zeromq. No package has a `symbols` file. The
minimum version `(>= VERSION-ITERATION)` is the upstream version built, followed by the stock's generic iteration
(`1zimbra8.7b1`): `(>= 1.4.6-1zimbra8.7b1)` for a clamav `1.4.6-1zimbra8.8b4.22.04+zcsng1`. This is a little below
the package built, but at the same upstream version, and it is the upstream versions that provide the symbols.

## 2. The consumers

There are 40 undeclared links. The columns read as follows: "Ubuntu: X" means the Depends names the Ubuntu package
that carries the same soname, in place of ours; "nothing" means nothing covers it.

| Producer | Consumers | jammy today | noble today | With correct shlibs |
|---|---|---|---|---|
| zimbra-openssl-lib (31 links) | apr-util-lib, clamav-lib, curl-lib, cyrus-sasl-lib, erlang, httpd, libevent-lib, net-snmp, net-snmp-lib, nginx, opendkim, opendkim-lib, openldap-lib, openldap-server, perl-crypt-openssl-random, perl-crypt-openssl-rsa, perl-dbd-mysql, perl-net-ssleay, postfix, rsync, unbound, unbound-lib | Ubuntu: libssl3 (perl-dbd-mysql: nothing) | Ubuntu: libssl3t64 (httpd and perl-dbd-mysql: nothing) | `zimbra-openssl-lib (>= 3.5.9-…)` |
| zimbra-openldap-lib (4) | postfix, opendkim (libldap and liblber) | Ubuntu: libldap-2.5-0 | **nothing, and absent from Ubuntu** | `zimbra-openldap-lib (>= 2.5.20-…)`, through 0024 |
| zimbra-curl-lib (2) | clamav, clamav-lib | Ubuntu: libcurl4 | Ubuntu: libcurl4t64 | same: clamav is built against Ubuntu's `libcurl4-openssl-dev` (`pkgadd_deb`) and loads ours through its RUNPATH |
| zimbra-libbsd-lib (2) | opendkim, opendkim-lib | declared | nothing (Ubuntu: libbsd0) | declared |
| zimbra-bdb-lib (1) | perl-berkeleydb | **nothing, and absent from Ubuntu** | **same** | nothing, as long as the control file does not name it |

**The compiled Perl modules**: 26 of the 32 Perl packages that carry a `.so` are `Architecture: all`. On those,
dh_shlibdeps computes nothing, and only the hand-written control file counts.
- db-file, dbd-mysql, net-ldapapi, file-libmagic, net-libidn and xml-parser name it correctly.
- perl-berkeleydb forgets zimbra-bdb-lib.
- compress-raw-zlib names `zlib1g` since 0033.
- The `libssl.so.3` of perl-dbd-mysql came from the 1010's `mysql_config --libs` (`-lmysqlclient -lm -lssl
  -lcrypto`). Ours, after 0031, gives only `-lmysqlclient -lm`: this link disappears at the rebuild.

**The dependency of zimbra-mariadb-lib on zimbra-openssl-lib**: the 1010 package declared
`zimbra-openssl-lib (>= 1.0.2t)`. This is a coincidence: the stale shlibs `libssl 1.0.0` matched the
`lib/mysql/libssl.so.1.0.0` copies. With 0031, it goes away. zimbra-openssl-lib is still held by
`zimbra-core-components → zimbra-openssl (>= 3.5.1) → zimbra-openssl-lib (=)`, so `apt autoremove` will not remove
it.

## 3. The concrete risk

**What can break an install or an upgrade:**

1. **The minimum OpenSSL version.** This is proven above. A partial upgrade from our repository
   (`apt-get install zimbra-curl`, `zimbra-postfix`…) on a server that keeps an older zimbra-openssl-lib installs
   the new package without pulling the new openssl. The program no longer loads, and removing zimbra-openssl-lib
   saves nothing, since Ubuntu's libssl3 is too old as well. The full upgrade works only because
   zimbra-core-components requires `zimbra-openssl (>= 3.5.1)`, and that link is indirect and approximate.
2. **OpenLDAP on noble.** postfix and opendkim declare nothing for `libldap-2.5.so.0`, which Ubuntu 24.04 does not
   have (it has `libldap2`, at 2.6). Without zimbra-openldap-lib, they do not start (`cannot open shared object
   file`). In practice, the meta-packages pull it in. 0024 fixes the shlibs, but only rebuilding postfix and
   opendkim fixes their Depends.
3. **perl-berkeleydb without zimbra-bdb-lib.** `libdb-5.2.so` exists only in our packages. In practice,
   `zimbra-perl` also pulls `zimbra-perl-db-file`, which declares zimbra-bdb-lib: the gap is real, but covered.

**What is only noise:**
- the extra Ubuntu `libssl3`, `libcurl4` and `libldap-2.5-0`, which are always installed;
- the wrong shlibs of clamav and unbound, whose only consumers, from the same source, declare `(=)`;
- `libevent_openssl` and `libpspell` without a rule, since nobody links them;
- the shlibs of zimbra-lmdb-dev;
- the automatic shlibs of the OpenLDAP overlays;
- libbsd and httpd's libssl undeclared on noble, since `libbsd0` and `libssl3t64` are part of the base there.

## 4. Proposal

Each patch stays in `thirdparty/<recipe>/`: nothing shared. A corrected shlibs changes the consumers' Depends only
when they are rebuilt: everything will go into the next full pass.

| Order | Recipe | Patch | To rebuild |
|---|---|---|---|
| 1 | openssl | `zimbra-openssl-lib.shlibs`: `libssl 3` and `libcrypto 3` | openssl, then the 18 recipes of its 22 consumer packages: apr-util, clamav, curl, cyrus-sasl, erlang, httpd, libevent, net-snmp, nginx, opendkim, openldap, perl-crypt-openssl-random, perl-crypt-openssl-rsa, perl-dbd-mysql, perl-net-ssleay, postfix, rsync, unbound |
| 2 | perl-berkeleydb | `zimbra-bdb-lib` in the control file's Depends (an `all` package) | perl-berkeleydb |
| 3 | clamav | shlibs: `libclamav 12`, `libclamunrar 12`, `libclamunrar_iface 12`, `libfreshclam 3`, `libclammspack 0` | clamav |
| 4 | unbound | shlibs: `libunbound 8` | unbound |
| 5 | libevent, aspell | `libevent_openssl-2.1 7`; `libpspell 15` | libevent, aspell |
| 6 | openldap | `dh_makeshlibs` without the server overlays, and `liblmdb.so` of -dev as a link, not a copy | openldap |

Item 1 is the only urgent one: it is what makes a partial upgrade wrong. Items 3 to 6 change no other package's
Depends. Already done in the series: 0019 (net-snmp), 0021 (libxml2), 0024 (openldap) and 0034 (postfix).

**To decide separately, no patch here:**
- **The 26 compiled Perl packages in `Architecture: all`.** Switching to `any` would let dh_shlibdeps compute their
  Depends, but would change the file names (`_amd64`) and affect the assembler.
- **clamav against our curl.** Building it against `zimbra-curl-dev` would make it depend on zimbra-curl-lib, and
  not on libcurl4. This changes how it is built.
- **A check in the chain**, on every .deb built: any NEEDED that resolves through the RUNPATH to a zimbra-* package
  must be covered by the Depends. Written as a report: see section 6.

## 5. Written: 0035 to 0040

Items 1 to 6 of section 4 are approved. There is one patch per recipe, in `thirdparty/<recipe>/` only. libevent and
aspell share 0039, for the series numbering. Each producer is built for real:
- in the chain image (`Containerfile.tiers`), on jammy, without network, with the `+zcsng1` suffix;
- with the dependencies taken from the 1010 repository or from our builds.

| Patch | Recipe | What the built package says |
|---|---|---|
| 0035 | openssl | zimbra-openssl-lib: `libssl 3` and `libcrypto 3 zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)` |
| 0036 | perl-berkeleydb | `Depends: perl, perlapi-5.34.0, zimbra-perl-base, zimbra-bdb-lib` |
| 0037 | clamav | `libclamav 12`, `libclamunrar_iface 12`, `libclamunrar 12`, `libfreshclam 3`, `libclammspack 0`: the five sonames of 1.4.6 |
| 0038 | unbound | `libunbound 8`, for `libunbound.so.8.1.41` |
| 0039 | libevent, aspell | five lines for libevent, including `libevent_openssl-2.1 7`; `libaspell 15` and `libpspell 15` |
| 0040 | openldap | see below |

For openldap:
- zimbra-openldap-server no longer has shlibs (36 lines in the 1010 package);
- in zimbra-lmdb-lib, `liblmdb.so.0` is now a link to `liblmdb.so.0.0.0`, and in zimbra-lmdb-dev, `liblmdb.so` too;
- zimbra-lmdb-dev no longer has shlibs.

Test: slapd loads back_mdb, syncprov and accesslog; slapadd writes an LMDB database, slapcat reads it back, and
slaptest succeeds.

**The consumers.** Rebuilt after openssl, curl, clamav, libevent, unbound and openldap, they all declare
`zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)`, and no longer `libssl3`. zimbra-curl-lib declares `libc6 (>= 2.34),
zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1), zlib1g (>= 1:1.2.3.4), zimbra-base`. Ubuntu's `libcurl4` stays in clamav
and clamav-lib: that is the deferred point.

**The proof, replayed.** On a jammy that has the 1010's zimbra-openssl-lib 3.0.9, `apt-get install zimbra-curl` from
a test repository that contains zimbra-base, our zimbra-openssl-lib 3.5.9 and the curl under test:
- **curl from before 0035**, which declares `libssl3 (>= 3.0.0~~alpha1)`:
  - apt installs curl and keeps openssl-lib 3.0.9 ("0 upgraded, 2 newly installed");
  - then `curl --version` gives `version 'OPENSSL_3.2.0' not found`.
- **rebuilt curl**, which declares `zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)`:
  - apt upgrades zimbra-openssl-lib to 3.5.9 ("1 upgraded, 2 newly installed");
  - `curl --version` gives `libcurl/8.23.0 OpenSSL/3.5.9`;
  - a connection to a local `openssl s_server` succeeds over TLS 1.3 (`TLS_AES_256_GCM_SHA384`).

**Still to do**: the next full pass, which will rebuild the 18 recipes of section 4. Their Depends change only then.

## 6. The link check in the chain

Requested after the 0035-0040 batch. It is written as a report only: the recipe does not fail on it.

**The gap.** The assembler's `--exiger-dependances` (`unresolved()`) checks that a Depends on zimbra-* is satisfied
within the published set. It does not see the reverse: a real link that nothing declares. That is how OpenSSL's
shlibs got through.

**The rule.** For each ELF object of a built package, each NEEDED that the RUNPATH (or else the RPATH) resolves to a
file of another package must have that package in the Depends or Pre-Depends, by name.
- A dependency through a third package does not count. That is how zimbra-mariadb-lib held on to zimbra-openssl-lib,
  by coincidence.
- The rule reads the Depends whatever the architecture. So it catches the compiled Perl modules built as `all`, like
  perl-berkeleydb, without switching them to `any`.
- A NEEDED that no producer ships is left to Ubuntu, unless it is orphaned (see below).
- The -dbg and -dbgsym packages, and `usr/lib/debug`, are not checked.

**The code.** `outils/dependances/liens.py`, in the standard library, with `outils/depot/depot.py` for the control
file.
- It reads the .deb files itself, without unpacking them, and the ELF dynamic section (ELF32 and ELF64, little and
  big endian); it needs neither readelf nor a container.
- Like `depot.py`, it needs Python 3.14 for a zstd package, otherwise `dpkg-deb`.
- It returns a JSON object: `liens_non_declares` and `liens_exceptes`, with for each link the package, the soname,
  the producer, the number of objects that ask for it and one of them; `liens_orphelins` and
  `bornes_insuffisantes` (see below).
- `--cache` keeps, for each package read, its library paths and the symbol versions they define, by path, size and
  date. Each .deb is read only once across the whole chain.

**The version bound.** A declared link can be declared too low. curl needs `OPENSSL_3.2.0`, and
`zimbra-openssl-lib (>= 3.0.0)` would let a 3.0.9 through, which does not have it.
- `liens.py` reads the symbol versions that each object asks of each library (`.gnu.version_r`), and those that
  each known version of the producer defines (`.gnu.version_d`).
- It reports every producer version that the Depends accepts and that lacks a requested version, with what is
  missing.
- The known versions are those of the producers, and those of `--references`: old packages, like the pool of our
  1010 mirror. From `--references`, it reads only the packages that carry a producer's name.
- Versions are compared the way dpkg does. In an alternatives clause, only the one that names the producer counts.
- With no known older version, there is nothing to report: the full pass will see this bound only with
  `--references`. The chain's `amont/` directory is not enough: it holds only the upstream packages of the same
  version as ours, so nothing of the recipes we added, and no zimbra-openssl-lib.
- An accepted version that does not ship the library at all, at the path where the object finds it, is reported too,
  with `fichier_absent` (the path) and, in `manque`, all the requested symbol versions, possibly none. This is the
  case of a soname change: a Depends left at `(>= 2.5.17…)` accepts zimbra-openldap-lib 2.5.17, which does not have
  `libldap.so.2`. Every declared link is checked this way, even without a symbol version.

**Orphaned links.** A NEEDED that no producer ships, but that an older version of a producer (`--references`)
shipped in a directory of the object's RUNPATH, is an orphaned link. The library has left our packages, most often
because its producer changed soname (`libldap-2.5.so.0` → `libldap.so.2`) and the object was not rebuilt. The
loader then takes the system library of the same name (jammy has `libldap-2.5.so.0`), or nothing (noble).
- It is reported whether the package declares the producer or not: the 1010 consumers do not declare
  zimbra-openldap-lib.
- Each report gives the package, the soname, the producer that shipped it, its known versions that shipped it, the
  path, the number of objects and one of them.
- For this, `liens.py` reads in `--references` all the packages that carry a producer's name, and no longer only
  those of the declared links. Without references, an orphan is left to Ubuntu.
- A NEEDED of an object with neither RUNPATH nor RPATH, or that no old version shipped in its directories, is not
  orphaned.

**The references: `outils/dependances/references.py <suite> <output>`.**
- It reads the suite's InRelease and Packages through `outils/miroir/apt.py --index-seuls`, into `<output>/index/`.
  It rechecks them itself: gpgv against the pinned key (254F9170…), then the Packages against the InRelease.
- It takes the producers from the Packages, with no written list: all the zimbra-* packages of `Section: libs`, in
  all their versions. These are the 25 producers of section 1, plus zimbra-tcmalloc-lib, which ships a library that
  nobody links.
  - In the jammy 1010 index: 26 producers, 32 files, 41 MB.
  - On noble: 26 producers, 28 files, 26 MB. zimbra-openssl-lib 3.0.9 exists only on jammy.
- It downloads them from repo.zimbra.com, once, checking their size and SHA-256 against the Packages. A second pass
  resumes: a file already there, with the right hash, is kept, and a damaged copy is redone. Nothing is removed.
- It writes `references.json`: suite, repository, origin, SHA-256 and date of the InRelease, the rule, and for each
  file its package, version, hash, size, URL and what was done.
- The full pass uses it like this: `references.py jammy /srv/travail/tiers/references-jammy`, then
  `chaine.py … --references /srv/travail/tiers/references-jammy`.

**In chaine.py**, after each recipe is built, with `depot/pool` as the producers (the recipe's packages are already
there):
- the result goes into the `chaine.jsonl` line: `liens_non_declares`, always present; `liens_exceptes`, if there are
  any;
- `liens_orphelins`, if there are any;
- `bornes_insuffisantes`, if there are any, with the Depends clause, the accepted version and what it lacks;
- the display adds "N lien(s) non déclaré(s)", "N lien(s) orphelin(s)" and "N borne(s) insuffisante(s)";
- `--references <directory>...` gives the old versions of the producers;
- an error in the check goes into `liens_erreur` and stops nothing;
- the cache is `liens-cache.json`, in the working directory.

**The exceptions** are in `EXCEPTIONS` in `liens.py`, by package and producer, each with its reason, for both
suites. Only one for now: clamav and clamav-lib to zimbra-curl-lib. They are built against Ubuntu's libcurl and load
ours through their RUNPATH, as long as this point is undecided. The NEEDED entries of the noble packages have never
been scanned: the first noble pass will tell whether libbsd is another one.

**Tests**
- `python3 -I outils/dependances/essais/liens.py`: 49 checks pass, on fabricated ELF files and .deb files (gz, xz,
  zst). It covers:
  - the omission, the alternative, Pre-Depends;
  - `$ORIGIN`, RPATH, RUNPATH order;
  - the package itself, the exception and the cache;
  - reading symbol versions, in ELF64 and in big-endian ELF32;
  - version comparison;
  - the bound: sufficient or not, without a version, `=`, `<<`, in an alternative, without references;
  - the soname change (a zimbra-libw-lib 2.0 that ships only `libw.so.2`, with 1.0 as reference shipping
    `libw.so.1`): the orphan, declared or not; without references, outside the RUNPATH, without RUNPATH (nothing);
    the bound that accepts 1.0 without the file, with or without a version, with or without symbol versions;
    `(>= 2.0)` (nothing).
  With the previous `liens.py`, the five checks that must report something report nothing.
- **On the study corpus** (the 210 jammy packages of the 1010): the 38 links that section 2 reports on jammy, no
  more and no fewer, including the 2 of clamav as exceptions. 1.4 s without cache. With the orphaned links and the
  missing file, the result is the same, to the dot, and no orphan without references.
- **The OpenLDAP soname change, simulated on this corpus**: a fabricated zimbra-openldap-lib 2.6.16 (`libldap.so.2`,
  `liblber.so.2`, version `OPENLDAP_2.200`) among the producers, the 1010's (2.5.17) as reference, the other 209
  packages checked. Reported as orphans, for `libldap-2.5.so.0` and `liblber-2.5.so.0`: zimbra-postfix (32 objects),
  zimbra-opendkim (4), zimbra-perl-net-ldapapi (1), and zimbra-openldap-server and -client, not rebuilt in the
  simulation. A `LDAPapi.so` rebuilt against 2.6 and still declaring
  `zimbra-openldap-lib (>= 2.5.17-1zimbra10.0b1ZAPPEND)` reports 2.5.17, without `libldap.so.2` or `liblber.so.2`.
  Nothing when its bound is at 2.6.16. The previous `liens.py` reports none of this.
- **On our packages 0035 to 0040** (openssl, unbound, libevent, aspell, perl-berkeleydb, clamav, curl, openldap): no
  undeclared link, and the 2 clamav exceptions.
- **chaine.py for real**, on perl-berkeleydb, in the chain image:
  - without 0036, the recipe passes, and its line reports `libdb-5.2.so` toward zimbra-bdb-lib;
  - with 0036, `liens_non_declares` is empty.
- **The bound, on our packages.** zimbra-curl-lib (0035) declares `(>= 3.5.9-1zimbra8.7b1)`, with the 1010's
  zimbra-openssl-lib 3.0.9 as reference: nothing. The same copy, with `(>= 3.0.0)` or without a version: 3.0.9 is
  reported, lacking `OPENSSL_3.2.0`.
- **The bound, through chaine.py for real**, on unbound, which asks libcrypto for `OPENSSL_3.4.0`:
  - with a zimbra-openssl-lib 3.5.9 whose shlibs is reduced to `(>= 3.0.0)`, the recipe passes, and its line
    reports zimbra-unbound and zimbra-unbound-lib: 3.0.9 is accepted, and it lacks `OPENSSL_3.4.0`;
  - with the real shlibs of 0035, nothing.
- On the 1010 corpus and on our packages 0035 to 0040, the bound reports nothing: the 1010's links to OpenSSL are
  not declared at all, and ours are declared at the right version.
- **`outils/dependances/essais/references.sh <work>`**: 12 checks pass, on a fake repository signed by a throwaway
  key and read over `file://`. It covers:
  - the selection: Section libs, zimbra-* only, all versions;
  - the bytes and `references.json`;
  - resuming, the damaged copy, `--seulement`;
  - a file whose hash differs from the index: failure, nothing kept;
  - an InRelease signed by another key: refused.
- **On the real jammy 1010 index**, from the workstation, with `--seulement zimbra-openssl-lib`: the InRelease of
  2026-09-17 is verified, and 3.5.1 and 3.0.9 are downloaded (8.7 MB). 3.0.9 has the same bytes as the study's copy.
  A second pass says "2 already there". With this directory as `--references`, our zimbra-curl-lib reports nothing,
  and its copy at `(>= 3.0.0)` reports 3.0.9, lacking `OPENSSL_3.2.0`.

**After the full pass**, depending on what remains:
- **in assembler.py**, the same `liens.check()` on the kept set, next to `unresolved()`, with an option that makes
  it fatal for a release, like `--exiger-dependances`. It is the one that will be authoritative, since it sees the
  producers as they will be published. It runs on the host, like `liens.py`;
- **the version bound, made fatal** at the same place, with the pool of our 1010 mirror as `--references`.
