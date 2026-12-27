# Inventory of vulnerabilities in third-party packages

State as of 2026-11-08. This is a study: nothing is upgraded or built. The labels mean:
- **Established**: returned by the tool, or read in the sources;
- **Assumed**: to be checked before acting.

It covers our Zimbra/packages series, 0001 to 0009 (HEAD `0568433b`). The versions are those of the recipes.
A recipe fix is not counted here: aspell 0.60.8 shows as vulnerable, although 0009 fixes it.

The tool is `outils/faille/inventaire.py`, and its table is `outils/faille/composants.json`. It is the first building
block of the investigation module planned in `docs/maintenance.md` ("Reacting to a vulnerability").

**Update of 2026-12-27 (GA 158).** ClamAV 1.4.7, SpamAssassin 4.0.3, MIME-tools 5.524, Archive-Zip 1.70,
Net-DNS 1.58, OpenSSL 3.5.10 and XML-Parser 2.61 replace the versions this study names (patches 0140 to 0146).

## Summary

- **174 recipes** in the SBOM: 48 components, 102 Perl modules, 24 aspell dictionaries. 43 are exposed on input
  (network, or the content of received mail), 2 on output, 101 locally.
- **The most urgent, because they are exposed and heavily affected**:
  - OpenSSL 3.5.1: 33 severe CVEs, fixed in the same branch (3.5.9);
  - nginx 1.24.0: 13 severe;
  - curl 7.49.1, from 2016: 63 severe, 24 of them critical;
  - libxml2 2.9.4, from 2016: 27 severe, read by ClamAV in attachments;
  - Unbound 1.17.1: 12 severe, one of them at 10.0.
- **End-of-life branches**, even with no known severe CVE:
  - Postfix 3.6, the most exposed component of all;
  - Jetty 9.4 in public (after 9.4.58);
  - libxml2 2.9;
  - Erlang/OTP 25 and RabbitMQ 3.10, the OnlyOffice stack;
  - MariaDB 10.1, Heimdal 1.5, net-snmp 5.8.
- **To remove rather than upgrade**: httpd 2.4.62 (42 severe), PHP 8.3.0 (29), apr and apr-util. They serve only the
  spell checker, which the `correcteur` branch of fluid-ng-front replaces with a Go service (`docs/correcteur.md`).
- **Blind spots**: the Perl modules (OSV has no CPAN ecosystem), twenty of which decompose received mail;
  OpenJDK, which the tool does not find (see the table); altermime and policyd, with no repository or CPE, assessed
  by hand ("Family 5").

## Exposed components with severe CVEs

"Severe" means a CVSS score of 7 or more. When the source is Bitnami (nginx, httpd, PHP, memcached,
RabbitMQ), the score is Bitnami's word: 9.0 for "critical", 7.0 for "high".

The proposed version is the closest one that fixes all severe CVEs, published more than 8 days before
2026-11-08 (date in parentheses).

| Component | Exposure | Severe CVEs (examples) | Fixing version | What the upgrade would break |
|---|---|---|---|---|
| **OpenSSL** 3.5.1 | TLS of nginx, Postfix, OpenLDAP, saslauthd, inbound and outbound | 33, including 3 critical: CVE-2026-63073 (9.8), CVE-2026-34182 (9.1), CVE-2026-75803 (9.1), CVE-2025-15467 (8.8) | 3.5.9 (2026-09-29), same LTS branch | Nothing on the ABI side: libssl.so.3 throughout 3.5. 23 recipes install it to build themselves (nginx, Postfix, OpenLDAP, Cyrus SASL, curl, ClamAV, Heimdal, Unbound, MariaDB, TLS Perl modules…): rebuild them to keep a consistent chain, with no code change. The FIPS provider (3.1.2) is separate. |
| **nginx** 1.24.0 | HTTP, IMAP and POP proxy, facing the Internet | 13, including 3 critical according to Bitnami: CVE-2026-15176, CVE-2026-42533, CVE-2026-42945; CVE-2023-44487 (HTTP/2 "rapid reset"). nginx.org lists 22 against 1.24.0; only 4 are reachable in our setup, and the 3 "critical" ones are not among them (see "Family 3") | 1.30.6 (2026-10-02), stable branch | The recipe applies 23 patches and adds the Zimbra modules (`zmmodules/http`, `zmmodules/mail`). The 4 reachable fixes were backported to 1.24.0 (patch 0026). Ported to 1.30.6 by patch 0066, which removes these backports: see `docs/nginx-1.30.md`. |
| **curl** 7.49.1 (2016) | outbound libcurl: freshclam (through the RUNPATH of ClamAV), the Zimbra authentication module of saslauthd, the `curl` binary in a few scripts | 63, including 24 critical, from 2016 to 2026: CVE-2016-8622 (9.8), CVE-2019-3822 (9.8), CVE-2022-32221 (9.8)… | 8.22.0 (2026-09-02), or 8.23.0 (2026-10-14) | libcurl.so.4 ABI unchanged since 7.16. The recipe needs review: `--with-openssl` has been mandatory since 7.77, and some options are gone. Rebuild Cyrus SASL, OpenDKIM and OpenLDAP, which install it to build themselves. |
| **libxml2** 2.9.4 (2016) | ClamAV (Office and XML documents in attachments), OpenDKIM, OpenLDAP, Cyrus SASL, PHP | 27, including 4 critical, from 2016 to 2026: CVE-2016-4658, CVE-2017-16931, CVE-2017-7376 (9.8); CVE-2024-56171, CVE-2025-24928 (7.8) | 2.15.4 (2026-09-01). The 2.9 branch stopped at 2.9.14 (2022), 2.14 at 2.14.6 (2025-09-08) | The soname libxml2.so.2 stays, but old APIs were removed between 2.10 and 2.15 (**assumed**): rebuild and test ClamAV, OpenDKIM, OpenLDAP and Cyrus SASL. PHP will leave with the spell checker. This is the heaviest of the libraries. |
| **Unbound** 1.17.1 | resolver of zimbra-dnscache for the MTA: it reads answers coming from the Internet | 12, including 4 critical: CVE-2026-42960 (10.0), CVE-2026-81642 and CVE-2026-82717 (9.8), CVE-2023-50387 (KeyTrap) | 1.26.1 (2026-09-16), or 1.26.2 (2026-10-21) | No dependents. The configuration comes from a zmconfigd template: reread it for the options removed between 1.17 and 1.26. |
| **Erlang/OTP** 25.0.3 and **RabbitMQ** 3.10.7 | OnlyOffice stack (`zmrabbitmqctl`); whether RabbitMQ listens is **to be checked** | Erlang: 10, including 3 critical. CVE-2025-32433 (10.0) affects only the Erlang SSH server, which RabbitMQ does not start. Remaining: CVE-2026-28808 (9.8) and CVE-2026-23941 (9.4). RabbitMQ: CVE-2026-67419 (high according to Bitnami) | OTP 27.3.4.15 (2026-07-24); RabbitMQ 4.3.5 (2026-08-17) | Both go up together: RabbitMQ 3.10 does not run on OTP 27, and 3.10 is no longer followed. RabbitMQ 4 changes queue storage (**assumed**). To be tested with Document Server (`essai-conteneur.sh` of `zimbra-onlyoffice`). |
| **Heimdal** 1.5.3 (2012) | Kerberos for SASL (GSSAPI), OpenLDAP and curl | 9, including 1 critical: CVE-2022-44640 (9.8), CVE-2022-42898 (8.8), CVE-2017-11103 (8.1) | 7.8.0 (2022-11-15) | Reached only if Kerberos is in use, which is rare in a Zimbra. The jump goes from 1.5 to 7: sonames to check (libkrb5.so.26 and libgssapi.so.3, **assumed** stable). Rebuild curl, Cyrus SASL, OpenDKIM and OpenLDAP. |
| **memcached** 1.6.21 and **libevent** 2.1.12 | proxy cache, port 11211, on the local network | memcached: 4, including CVE-2023-46853 (critical according to Bitnami, proxy mode). libevent: 6, including 2 critical (CVE-2026-63382, CVE-2026-63385), in `evhttp`, which memcached does not use (**assumed**) | memcached 1.6.42 (2026-05-18), latest 1.6.45 (2026-07-09); libevent 2.1.13 (2026-07-01) | Same branch and same ABI for both. No other dependents. |
| **ClamAV** 1.4.3 | scans received attachments | 6 (CVE-2026-20213 to CVE-2026-20217, CVE-2026-20243, at 7.5), plus 7 OSS-Fuzz defects with no score | 1.4.5 (2026-07-01), or 1.4.6 (2026-08-07) | Same LTS branch. No dependents. |
| **net-snmp** 5.8 | SNMP agent and snmptrapd, if `zimbra-snmp` is installed | 3: CVE-2025-68615 (9.8, snmptrapd), CVE-2020-15861 (7.8), CVE-2026-89147 (SMUX, denial of service, "through 5.9.5.2": **no published fix**) | 5.9.5.2 (2025-12-23) | The libnetsnmp soname changes between 5.8 and 5.9 (**assumed**), but none of our recipes depends on it. Turn SMUX off until a fix exists. |
| **Jetty** 9.4.57 | HTTP server of mailboxd | 3: CVE-2025-5115 (HTTP/2, 7.5), CVE-2026-2332 (7.4), CVE-2026-10050 (7.0) | 9.4.58 (2025-08-14) fixes only the first. The other two are fixed in 9.4.60 and 9.4.63, which are not on Maven Central: the public 9.4 stops there | 9.4.58 is safe to do. Beyond that, Jetty 12 (ee8, javax) is needed: it is a project of its own on mailboxd. |
| **amavisd** 2.13.0 | decomposes every received mail | CVE-2024-28054 (7.4, MIME boundary ambiguity) | 2.13.1 (2024-03-07); latest 2.15.0 (2026-09-02) | Perl, no dependents. 2.13.1 only fixes. |
| **aspell** 0.60.8 | spell checker | CVE-2019-25051 (7.8) | fixed by 0009 (Debian fix) | None. 0057 (2026-11-09) moves to 0.60.8.3, which contains this fix and fixes CVE-2026-75818, CVE-2026-75819, CVE-2026-75820 and CVE-2026-103658. |
| **httpd** 2.4.62, **PHP** 8.3.0, **apr** 1.5.2, **apr-util** 1.6.1 | spell checker: port 7780, open without authentication | httpd 42 (8 critical), PHP 29 (12 critical), apr CVE-2017-12613, apr-util 5 | httpd 2.4.69, PHP 8.3.36 | To be removed with the Go spell checker. Otherwise, upgrade within the same branch. Removed on 2026-11-09: `fluid-ng-spell` answers in their place, 0058 takes them out of `build-order`, and zm-build 0010 purges them on upgrade. |

**What the tool does not see**
- **OpenJDK 17.0.19** (2026-04-22), the machine of mailboxd. The NVD CPE does not find it, but the version
  missed the July and October 2026 quarterly updates. Proposed version: 17.0.21+9 (2026-10-22),
  in the same branch.
- **Postfix 3.6.14**. No known severe CVE, but the branch is no longer followed: the maintained versions are
  3.11.7, 3.10.14 and 3.9.15 (2026-09-07). It is the most exposed component: it must move to 3.10. There are
  `compatibility_level` changes and zmconfigd templates to reread.

## Exposed with no known severe CVE

| Component | State |
|---|---|
| OpenLDAP 2.5.17 | one medium CVE. Latest 2.5: 2.5.20 (2025-05-22). 2.6 moves on (2.6.16, 2026-10-21) |
| Cyrus SASL 2.1.28 | nothing known, and it is the latest published version (2022) |
| OpenDKIM 2.10.3 | CVE-2020-35766 targets only the test suite, not the milter. No version published since 2015 |
| postsrsd 1.11 | nothing known |
| SpamAssassin 4.0.1 | nothing known by CPE |
| Perl modules that read mail (MIME-tools 5.507, Archive-Zip 1.53, Convert-TNEF, Convert-UUlib, Compress-Raw-*, HTML-Parser, Mail-DKIM, Net-DNS…) | **not covered**. Example outside the tool: Archive-Zip before 1.61 is affected by CVE-2018-10860 (extraction outside the directory, **assumed**, to be checked in the amavisd context) |
| altermime (2010), cluebringer | neither repository nor CPE. altermime is no longer maintained, and it parses the MIME of outgoing mail |

## Local

| Component | Severe CVEs | Fixing version | Remark |
|---|---|---|---|
| MariaDB 10.1.25 | 8, including 2 critical according to Bitnami | the 10.1 branch ended in 2020; the fixes lead to 10.4.34, also ended | listens locally (7306). Leaving 10.1 requires a data migration, then rebuilding DBD-mysql and Postfix; see "Family 3" |
| FreeType 2.6.3 | 11, including 7 critical; CVE-2025-27363, exploited | 2.13.1 (2023-06-24) | used only for rrdtool graphics, with local fonts |
| libpng 1.6.23 | 7, including 1 critical | 1.6.56; latest 1.6.59 (2026-09-28) | rrdtool only; same ABI |
| rsync 3.4.1 | 21, including 1 critical | 3.5.0 (2026-08-13) for 20 of them. CVE-2026-119741 is fixed only in 3.5.2, published on 2026-11-03: to be taken from 2026-11-11 | copy client; most target the rsync daemon, which Zimbra does not start (**assumed**) |
| ZeroMQ 4.1.4 | CVE-2019-13132 (9.8, CURVE handshake) | 4.1.7 (2019-07-08) | used by amavis-mc; same branch |
| Berkeley DB 5.2.42 | 15 high (14 Oracle advisories from 2017, local escalation, and CVE-2020-2981) | 6.2.32 for the 2017 advisories, 18.1.40 for CVE-2020-2981 | used by Postfix tables; changing the major version changes the database format, to keep in mind |
| libmilter 8.15.2 | CVE-2021-3618 (ALPACA) | — | targets the sendmail MTA, not the library: does not concern us |

## Proposed order

1. **Same branch, big gain, low risk**: OpenSSL 3.5.9, ClamAV 1.4.6, memcached 1.6.42 with libevent 2.1.13,
   amavisd 2.13.1, Jetty 9.4.58, OpenJDK 17.0.21, Unbound 1.26.x, libpng 1.6.59, ZeroMQ 4.1.7, rsync 3.5.0 (then
   3.5.2 from 2026-11-11), net-snmp 5.9.5.2 if SNMP is used. Each upgrade is a recipe patch, like
   0009, which goes through the chain and then through the VM.
2. **Recipe to review**: curl 8.22 or 8.23, libxml2 2.15.4, Postfix 3.10.14, OpenLDAP 2.5.20.
3. **Port or project**:
   - nginx: ported to 1.30.6 (patches 0066 and 0067, `docs/nginx-1.30.md`), after the fixes were carried over to 1.24.0;
   - Erlang 27 and RabbitMQ 4, with OnlyOffice;
   - Heimdal 7.8;
   - MariaDB 11.4 LTS, or 10.11 as a fallback (see "Family 3");
   - Jetty 12.
4. **Removal**: httpd, PHP, apr, apr-util, with the Go spell checker. To be decided too: altermime.
5. **Blind spots**: the Perl modules, through CPANSec or a hand-kept CVE table, and the recipe patches that
   already fix a CVE, to be noted in `composants.json` so that the tool deducts them.

Family 1 is done: patches 0010 to 0019 of our series. OpenJDK comes there from Corretto 17.0.21.0.11 and not from
Temurin 17.0.21+9, which lacks the two out-of-cycle October 2026 fixes for eMudhra (CVE-2026-91403 and
CVE-2026-114820). amavisd and rsync were not in it. amavisd is moved to 2.15.0 by patch 0070, and rsync to 3.5.2 by
patch 0080 (GA 105, `fabrication.md`).

**Correction of 2026-11-09, on emSign Root CA - G1.** Family 1 proposed removing this root from our
cacerts, "as the JDK removed it". That was wrong: the JDK did not remove it from its store. The stores as listed
by keytool:

| JDK | Roots | emSign | `blocked.certs` |
|---|---|---|---|
| OpenJDK 17.0.19 | 148 | G1, G3, C1, C3 | 39 lines |
| Temurin 17.0.21+9, the upstream OpenJDK store | 118 | G1 | 39 lines |
| Corretto 17.0.21.0.11, ours | 153, an Amazon composition | C1, C3 | 87 lines |

The JDK's measure for eMudhra (JDK-8395690, CVE-2026-114820) is a block list, `lib/security/blocked.certs`:
sixteen intermediate certificates, issued by AAA Certificate Services (8), emSign Root TLS CA - G3 (6) and emSign Root
CS CA - G3 (2). It is part of the JDK and applies whatever the root store, ours included. Removing
roots is advised only for a JDK that lacks this fix.

Our cacerts is built from the NSS certdata (3.132), not from the JDK store. AAA Certificate Services,
emSign Root TLS CA - G3 and emSign Root CS CA - G3 are not in it: none of the sixteen intermediates leads back to a
root in our stores, cacerts, curl bundle or Mozilla-CA. emSign Root CA - G1 is in it, trusted for TLS
as at Mozilla.

Rule adopted: each store follows its authority, with no manual removal. cacerts follows the JDK, which removes nothing.
The curl bundle and Mozilla-CA follow the NSS certdata at the pinned date. So nothing is removed.

## Family 2: recipes to review

For each component: the target version (published more than 8 days ago), then what the upgrade breaks (configure
options, recipe patches, dependents, soname). Nothing is built: the first build will tell
the rest.

### curl: 7.49.1 → 8.23.0, doable without rewriting the recipe (patch 0020)

- **Target**: 8.23.0 (2026-10-14), the latest. OSV knows no CVE for it. 7.49.1 has 109, including 24
  critical and 39 high. **Established.**
- **Who uses it** (**established**, in the sources and in the NEEDED entries of the packages of the Zimbra `1010` repository):
  - the Zimbra authentication module of saslauthd (patch `sasl-auth-zimbra` of cyrus-sasl), which posts to
    mailboxd. It uses only old, stable options (`CURLOPT_URL`, `POSTFIELDS`, `CAINFO`,
    `SSL_VERIFYPEER`…), and its own authority file;
  - ClamAV: libfreshclam (freshclam, which downloads signatures), clamsubmit and clamonacc. ClamAV is built
    with the headers of Ubuntu's libcurl (`libcurl4-openssl-dev`). But its RUNPATH is `/opt/zimbra/common/lib`,
    where it finds **our** libcurl.so.4 at run time, with our authority bundle;
  - the `curl` binary, called by a few scripts (`zmcaldebug`, `zmlicensectl`, the installer) with options
    that still exist (`-s`, `-k`, `-X`, `-T`, `-w`, `--connect-timeout`).
- **ABI**: libcurl.so.4 (version-info 12:0:8), unchanged. Nothing to rebuild: neither cyrus-sasl, opendkim and
  openldap, which install `zimbra-curl-dev` to build themselves, nor ClamAV. But freshclam is to be tested with
  8.23.0.
- **configure**:

  | Option | 7.49.1 | 8.23.0 |
  |---|---|---|
  | `--with-ssl` | choice of OpenSSL | old name of `--with-openssl`, still accepted. The recipe moves to `--with-openssl` |
  | `--without-libidn` | turns libidn off | no longer exists: `--without-libidn2` |
  | libpsl | unknown | searched for, and configure **stops** if it is missing: `--without-libpsl` |
  | nghttp2, brotli, zstd | nghttp2 searched for | all three searched for |

  Our build images have none of these libraries (`-dev`): the 7.49.1 package did without them. The
  recipe turns them off by name, to keep the same features, whatever is on the build machine.
- **Recipe patches**: `mk-ca-bundle.pl` moved from `lib/` to `scripts/`. Curl now does by itself
  what our two patches did: it loads LWP only to download, and takes the certdata from
  `github.com/mozilla-firefox/firefox`. Both patches are dropped. A new one takes their place: the script discarded
  roots that had expired at build time, which made the bundle depend on the day. It now judges them
  at the date of the data. Called as in `debian/rules` on NSS 3.132: 118 roots, the same bundle twice.
- **Source**: the file of the project's GitHub release. Good signature by Daniel Stenberg
  (27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2, fingerprint given by daniel.haxx.se, his GitHub account and
  `docs/VERIFY.md`); the tag `curl-8_23_0` is signed with the same key.
- **Remaining risks** (**assumed**, the build will settle them):
  - `dh` reruns `autoreconf` (compat 10) with the autotools of jammy, on a `configure.ac` that asks for autoconf 2.59;
  - GSS-API goes through the `krb5-config` of Heimdal 1.5.3.

### libxml2: 2.9.4 → 2.15.4, doable, but the soname changes and PHP blocks it (patch 0021)

- **Target**: 2.15.4 (2026-09-01). Two severe 2026 flaws, CVE-2026-11979 and CVE-2026-86140, are fixed
  only in 2.15.4. The 2.13 and 2.14 branches, stopped in September 2025 (2.13.9 and 2.14.6), do not have them: no
  fallback on a branch that would keep the old soname. 2.9.4 has 57 CVEs, including 4 critical and 23
  high. OSV still ties two OSS-Fuzz defects with no recorded fix to 2.15.4: OSV-2021-777
  (XInclude) and OSV-2024-698 (HTML serialization of xmllint). Neither touches the calls of ClamAV or
  saslauthd. **Established.**
- **Soname**: libxml2.so.2 becomes libxml2.so.16 since 2.14 (2 + 14, `LIBXML_MINOR_COMPAT`), with no ELF symbol
  versions. The shlibs file moves to 16. Old binaries ask for libxml2.so.2 and would no longer
  start: the library and its dependents must be published **together**.
- **Who links it** (**established**): according to the Depends of the Zimbra `1010` repository and the NEEDED entries of the packages, these are
  libclamav (`zimbra-clamav-lib`), saslauthd (`zimbra-cyrus-sasl`) and libphp (`zimbra-php`). OpenLDAP and OpenDKIM
  install `zimbra-libxml2-dev` to build themselves, but do not link it.
  - **ClamAV**: its recipe named `OZCL/libxml2.so.2` for cmake. It now names `OZCL/libxml2.so`, from the `-dev`
    package. All the libxml2 functions that libclamav 1.4.6 calls exist in the 2.15.4 headers.
  - **saslauthd**: `xmlReadMemory`, `xmlNewDoc`, `xmlXPathEvalExpression`… are still there.
  - **PHP 8.3.0 does not build** with libxml2 2.13 or later (php-src GH-14563, fixed in 8.3.10). Either
    PHP goes up in the same batch (8.3.36, of 2026-10-21, also fixes its 29 severe CVEs), or it is removed with
    the spell checker it serves (`docs/correcteur.md` of fluid-ng-front). The removal remains to be decided. Meanwhile,
    patch 0022 moves PHP to 8.3.36. All the libxml2 functions and constants that its XML
    extensions call (libxml, dom, simplexml, xml, xmlreader, xmlwriter) exist in 2.15.4 (**established**, in the
    sources). Its configure line does not change.
- **What changes in the library**: since 2.13, no zlib unless requested, and reading compressed XML
  no longer happens on its own. 2.14 removed the FTP module and the xmllint interpreter from the library. 2.15 removed
  the HTTP client and LZMA, and the Python module is no longer built by default. Nothing we
  build uses them: ClamAV and saslauthd read in-memory buffers.
- **Recipe**:
  - GNOME now publishes only `.tar.xz` files, under the major.minor series (`download.gnome.org/sources/libxml2/2.15/`);
  - `xml2Conf.sh` is no longer installed and leaves the list of the `-dev` package. Without this, `dh_install` would fail;
  - the configure line does not change;
  - `dh` reruns `autoreconf`: 2.15.4 asks for automake 1.16.3 and autoconf 2.63, and jammy has 1.16.5 and 2.71.
- **Source**: GNOME does not sign its archives. The SHA-256 is that of the `.sha256sum` on download.gnome.org.
  The files shared with the `v2.15.4` tag are identical; those found only in the archive are generated.
  The tag is signed by Daniel Garcia Moreno (BB3FD16B22C34193BCFC66EA60B33F85ECD8D532), a key also carried by
  his GNOME GitLab and GitHub accounts.

### Postfix: 3.6.14 → 3.10.14, doable: two patches to rebase, nothing in zmconfigd disappears (patch 0023)

- **Target**: 3.10.14 (2026-09-07). Postfix maintains only the 3.8 to 3.11 branches (**established**, announcements of
  postfix.org). It still publishes 3.5 to 3.7 versions, such as 3.6.21 the same day, but out of maintenance. They
  lack the 2026 fixes "large SMTP inputs", "TLSA parsing" and SMTP smuggling, which must be
  applied separately. The July to September 2026 versions fix remote denials of service, memory
  corruptions and a policy bypass, found by Qualys and OpenAI Security. The line "Postfix
  3.6 unfollowed" above is therefore to be qualified: 3.6 gets releases, but incomplete ones.
- **Recipe patches**:
  - `stop-warning`, `lmdb-default` and `glibc-2.34` apply as they are;
  - `postfix-main-cf-zimbra` is rebased: the `main.cf` of 3.10 ends with `shlib_directory` and `meta_directory`.
    In the Zimbra block, `smtpd_use_tls = yes`, obsolete since 3.9, becomes its equivalent
    `smtpd_tls_security_level = may`;
  - `postfix-ldap` is rebased: only a space changed in `db_common.h`;
  - the series replayed on a fresh 3.10.14 gives the expected tree;
  - `pass-ip-address.patch` stays in the folder without being applied, as before.
- **Build**: nothing changes.
  - `make makefiles`, the CCARGS, `qshape.pl` and `non-interactive-package` still exist;
  - `-DHAS_PCRE` with no value means 1, the old PCRE, which 3.10 keeps next to PCRE2. Moving to PCRE2 (`libpcre3`
    is end of life) is to be done separately.
- **zmconfigd** (`conf/zmconfigd.cf` of zm-amavis): its 157 `POSTCONF` parameters all exist in 3.10. Two
  are per-service names (`policy_time_limit`, `smtp_transport_rate_delay`). Only one is deprecated since 3.9,
  `smtpd_tls_dh1024_param_file`: `postconf` warns, nothing breaks. Removing it from `zmconfigd.cf` is a small
  separate task. The Zimbra sources use none of the restrictions removed in 3.9 (`check_relay_domains`,
  `reject_maps_rbl`, `permit_naked_ip_address`). Values set by hand in the LDAP of a deployment remain to be
  checked (**assumed**).
- **Behaviors that change**:
  - no compatibility level beyond 3.6: `compatibility_level = 3.10` behaves like Zimbra's 3.6;
  - since 3.9, the SMTP server cuts off clients that violate pipelining (`smtpd_reject_unauth_pipelining = yes`);
  - header dates get a leading zero;
  - since 3.10, spawn(8) applies its time limit, and a `postfix reload` is needed after the upgrade;
  - `postfix` writes to stderr even outside a terminal, but `zmmtactl status` reads only the return code.
- **Dependents**: none, nobody links Postfix.
- **Source**: taken from ftp.porcupine.org, the site of Wietse Venema, and identical on ftp.netclusive.de, a mirror
  from the official list. Good `.gpg2` signature by key 622C7C012254C186677469C50C0B590E80CA15A7. This key
  is that of `wietse.pgp` on ftp.porcupine.org, of keyserver.ubuntu.com and of the Gentoo and Arch packages.

### OpenLDAP: 2.5.17 → 2.5.20, same soname; 2.6 LTS is a separate project (patch 0024)

- **Branch**: openldap.org files 2.5 under "Historic". 2.5.20 (2025-05-22) is its last release, next to
  2.6.16 LTS (2026-10-21) and 2.7.2. No notable CVE is known against 2.5.17. 2.5.18 to 2.5.20
  fix the index intersection of slapd-mdb, the initialization of accesslog, a syncrepl assertion, and the
  handling of OpenSSL errors in libldap. They also harden the argon2 parameters. LMDB goes from 0.9.32 to
  0.9.33.
- **Soname**: unchanged in 2.5.20 (`ol_api_current` 1, `ol_api_age` 1), so libldap-2.5.so.0 and liblber-2.5.so.0.
  liblmdb.so.0 is fixed by our patch. The three patches of the series apply as they are. **Nothing else to
  rebuild.**
- **Who links libldap and liblmdb** (**established**, NEEDED entries of the packages of the `1010` repository):
  - Postfix: all its daemons, plus liblmdb;
  - OpenDKIM;
  - perl-net-ldapapi;
  - the tools and slapd of OpenLDAP itself.

  The perl-net-ldapapi package of that repository still asks for `libldap-2.4.so.2`: it is built against 2.4 and cannot
  load. Our recipe builds it against 2.5.
- **shlibs**: the file named the 2.4 libraries (`libldap-2.4`, `libldap_r-2.4`). The packages that link
  libldap therefore did not depend on `zimbra-openldap-lib`. It now names `liblber-2.5` and `libldap-2.5`.
- **For 2.6 LTS**:
  - the soname becomes libldap.so.2 and liblber.so.2: postfix, opendkim and perl-net-ldapapi will need rebuilding;
  - the removed or deprecated backends (ndb, sql, perl) are already turned off by our configure;
  - logging (direct file) and the slapd configuration remain to be reread.
- **Source**: good signature by the key of the OpenLDAP project, 3CE269B5398BC8B785645E987F67D5FD1CE1CBCE. This key
  is that of `gpg-pubkey.txt` on openldap.org and of keyserver.ubuntu.com.

## Family 3: port

### MariaDB 10.1.25: the recipe (patch 0025)

**Recipe patch 0025** (Debian only, like the rest of the series): `debian/rules` compiles C++
with `-fno-lifetime-dse` and without LTO (`DEB_BUILD_MAINT_OPTIONS=optimize=-lto`), the mode in
which 10.1 was built and tested. The ABI does not change: nothing else to rebuild.

**To check after the build**:

- in `zimbra-mariadb-dbg`, the C++ `DW_AT_producer` entries carry `-fno-lifetime-dse` and no longer `-flto`;
- on a test VM, `CREATE DATABASE zcsng_essai; CREATE PROCEDURE zcsng_essai.p() BEGIN END; DROP DATABASE
  zcsng_essai;` succeeds;
- `mysql_upgrade` runs to the end and writes `/opt/zimbra/db/data/mysql_upgrade_info`, then answers "already upgraded".

### The old C recipes and LTO: nothing proven, no patch

The question is strict aliasing, which LTO extends from one compilation unit to
another. The known case is ZBUG-5376: the `sha2.c` by Aaron Gifford in `contrib/slapd-modules/passwd/sha2`
of OpenLDAP writes the length through a `uint64_t *` into a byte buffer that the transform rereads through
`uint32_t *`. GCC drops the write, and the hash is wrong. Zimbra fixed it with `-fno-strict-aliasing` on that
module only.

| Recipe | Flags (`DW_AT_producer` of the `1010` -dbg packages) | Who uses it in our setup | What the source says | Elsewhere |
|---|---|---|---|---|
| Berkeley DB 5.2.42 | `-O2 -flto`, strict aliasing | DB_File, hence the Bayes and TxRep databases of SpamAssassin (DBM store, unless `antispam_mysql_enabled`): on every scanned mail | 8 wide writes by cast: all of the right type (fields of log records, arguments of `mp_stat` and `mp_sync`, replacement `qsort` that glibc makes unnecessary) or reread as bytes (checksum of `db_open.c`). The SHA-1 of `hmac/` goes through `memcpy` and is not used by DB_File | Fedora compiles libdb with `-fno-strict-aliasing`, LTO active. Ubuntu has compiled db5.3 (5.3.28) with LTO and strict aliasing since 2021, without excluding it (`lto-disabled-list` 24 and 47) |
| Heimdal 1.5.3 | `-O2 -flto`, strict aliasing | GSSAPI of cyrus-sasl and curl: only if Kerberos is configured, which is rare | The `hcrypto` hashes (MD4, MD5, SHA-1, SHA-256, SHA-512) write their buffer only by `memcpy` and byte by byte, then reread it through `struct x32`. The Gifford sha2 case is not there. The "strict aliasing violation" notes by upstream in 2023 are `char **` to `const char *const *`, with no effect for GCC | Ubuntu compiles heimdal 7.x with LTO. Debian has no aliasing fix |
| libart 2.3.21 | `-O2 -flto`, strict aliasing | nobody in practice: rrdtool uses it only for drawing, and zmlogger and zmrrdfetch call only `RRDs::update`, `fetch` and `info`, never `graph` | no wide write by cast | Ubuntu compiles exactly 2.3.21 with LTO |
| rrdtool 1.2.30 | `-O2 -flto -fno-strict-aliasing`: its `configure` already adds it | zmlogger, zmrrdfetch | not applicable | |

**Conclusion**: no proven defect, so no patch. The only cheap margin of caution would be to imitate Fedora
and compile Berkeley DB with `-fno-strict-aliasing`, since it is on the mail path. This is a decision
of caution, without proof: to be settled.

**Tests on the VM**:

- **Berkeley DB**:
  - load with `db_load -T -t hash`, then `-t btree`, a text dump of a few tens of thousands of random
    keys;
  - run `db_verify` on the resulting files, then compare their `db_dump` with the input;
  - on a copy of the Bayes databases (`/opt/zimbra/data/amavisd/.spamassassin/bayes_*`), run `db_verify` and
    `sa-learn --dump magic`.
- **Heimdal**, rerun the upstream test (`lib/hx509/test_cms.in`) with the test certificates of
  `lib/hx509/data`:
  - `hxtool cms-create-sd --certificate=FILE:test.crt,test.key input sd.data`;
  - then `hxtool cms-verify-sd --missing-revoke --anchors=FILE:ca.crt sd.data output`;
  - also verify `sd.data` with `openssl cms -verify -inform DER`, to cross-check with another implementation.
- **rrdtool**: `zmlogger` must keep writing its RRDs, and `zmrrdfetch` keep rereading them.

### nginx 1.24.0: CVE triage (patch 0026)

**What the triage rests on**:

- the official list of nginx.org (`security_advisories.html`), more complete than Bitnami's;
- the `./configure` of the recipe;
- the templates of zm-nginx-conf 10.1.12 with our patches 0001 to 0006 (tree `b153b83d`, the build one);
- the defaults of `ProxyConfGen.java`.

**What the recipe compiles**: `http_ssl`, `http_v2`, `stub_status`, `mail` with SASL and SSL (IMAP, POP3 and SMTP),
and the default HTTP modules (including `rewrite`, `map`, `ssi`, `charset`, `grpc`). It compiles neither `dav`, nor `mp4`,
nor `slice`, nor `stream`, nor HTTP/3, nor `scgi`, nor `uwsgi`, nor asynchronous I/O.

**What the configuration writes**:

- `listen … ssl http2` on 443;
- `ssl_session_cache shared:SSL:10m`, without `ssl_session_ticket_key`;
- `ssl_verify_client off` by default;
- `proxy_pass` over https to mailboxd (`zimbraReverseProxySSLToUpstreamEnabled` true);
- in IMAP and POP, only the `plain` and `gssapi` mechanisms.

It has neither `alias`, nor `ssi`, nor `charset`, nor `resolver`, nor OCSP stapling, nor `grpc_pass`, **nor SMTP server**: 25,
465 and 587 go to Postfix, not to nginx. nginx serves 80 and 443, administration, 143, 993, 110 and 995.

| CVE | Flaw | Reachable in our setup? |
|---|---|---|
| CVE-2023-44487 | HTTP/2 "rapid reset" | **yes**: HTTP/2 on 443, and the per-iteration limit of 1.25.3 is missing (ZBUG-5593 limited the number of headers, not this) → 0026 |
| CVE-2026-97629 | forged TLS session tickets | **yes**: shared cache and automatic ticket keys, so rotation leaves the third key uninitialized; the effect is felt mostly with client certificates → 0026 |
| CVE-2026-1642 | plaintext injection before the TLS handshake with the upstream server | **yes, between servers**: a man in the middle between proxy and mailboxd is required → 0026 |
| CVE-2025-23419 | TLS 1.3 session resumption from one server name to another | **only** if `zimbraReverseProxyClientCertMode` is not `off` → 0026 |
| CVE-2026-15176 (9.0 at Bitnami) | `alias` with `rewrite` | no: no `alias` |
| CVE-2026-42533 (9.0) | `map` and regex | no: our regex `map`s (patches 0003 and 0004) have none of the triggers of the fix (named capture variable reused in the same value, `volatile`, subrequests) |
| CVE-2026-42945 (9.0) | `rewrite` escaping | no: it takes arguments in the replacement then captures in `set` or `if`. The only `?` (chat) is final and drops the arguments |
| CVE-2026-9256 | `rewrite` with nested captures | no: it takes a replacement with no variable with `redirect` or arguments; our redirects contain `$sslhost` or `$clearhost` |
| CVE-2026-97205 | AIO | no: no `aio`, no `--with-file-aio`, no threads |
| CVE-2026-56434 | SSI | no: `ssi` never enabled |
| CVE-2026-48142, CVE-2026-42934 | `charset` | no: no `charset` directive |
| CVE-2026-42055 | `grpc` and `proxy_v2` | no: no `grpc_pass`, and `proxy_v2` does not exist in 1.24 |
| CVE-2026-40701 | `resolver` and OCSP | no: no `resolver`, no `ssl_stapling`, no `ssl_ocsp` |
| CVE-2026-27651 | CRAM-MD5 and APOP | no: never enabled (`imap_auth`, `pop3_auth`) |
| CVE-2026-28753 | injection in `auth_http` and XCLIENT | no: the resolved host name comes only from the SMTP server, which is absent |
| CVE-2025-53859 | `smtp_auth none` | no: no SMTP server |
| CVE-2026-27654, 27784, 32647, CVE-2024-7347, CVE-2026-60005, CVE-2026-42946 | dav, mp4, slice, scgi and uwsgi | no: modules not compiled |

**The two paths**:

- **Backport**, done in patch 0026:
  - four quilt patches added after those of Zimbra, each one the upstream commit of nginx/nginx with its origin in a
    DEP-3 header;
  - only two are adapted: the HTTP/2 `.h` keeps the server push fields, and the `stream` part of the SNI
    fix is removed;
  - the 27 patches of the series apply with no fuzz (`-F 0`) to nginx-1.24.0 (signature of Konstantin Pavlov,
    13C82A63…D967, verified by nginx.org and keyserver.ubuntu.com);
  - it is safe and small, but 1.24 has not been maintained since 2024. Each future advisory will need its own
    backport, and the gap grows.
- **Rebase on 1.30.6**, stable branch (2026-10-02, signature of Sergey Kandaurov, D678…5C0A). It is not 1.28:
  it has not been maintained since the release of 1.30.0 (2026-04-14), and its last version, 1.28.3, has none
  of the fixes published since.
  - Of the 22 Zimbra code patches, 18 apply as they are.
  - 14 hunks out of 242 are rejected, about 200 lines to redo by hand: 7 in `nginx_src_http`
    (ZBUG-5593, `ngx_http_upstream`), 4 in `mail_handler`, 2 in `mail_parse`, 1 of 70 lines in `mail_proxy`.
  - Unknown until we build: the compilation of the Zimbra modules (`ngx_zm_lookup`, `ngx_memcache`,
    `upstream_fair`, zmauth, throttle, sso) against the 1.30 APIs.
  - Then come the tests of the mail proxy (connection, route lookup, rate limiting) and of the web. `listen … http2`
    will also have to become `http2 on`, the old form being deprecated.
  - Count one to two days of porting, then a test campaign. This is the project to open next.
  - **Done**: patches 0066 and 0067 of `packages`, 0010 and 0011 of zm-nginx-conf. The Zimbra modules compile on
    1.30.6; the port, its tests and what remains to do are in `docs/nginx-1.30.md`.

**Noted in passing**:

- **Our patches 0003 and 0004 of zm-nginx-conf**:
  - in the four OnlyOffice routes, `X-Forwarded-Host $the_host/zdocument/$2` mixes a positional capture with
    our regex `map`s;
  - a successful `map` regex replaces the captures of the request (`ngx_http_regex_exec`). As soon as a client
    sends `X-Forwarded-For`, or a trusted balancer sends `X-Forwarded-Host`, `$2` becomes empty.
    OnlyOffice then receives the host without the document server identifier;
  - no memory corruption: with a single group in our regexes, we always copy less than the computed
    length. The fix takes one word: `$rel_loc` instead of `$2`.
  - **Done**: patch 0007 of zm-nginx-conf (replayed tree `c9d40ccf`). The last route, where the `rewrite` gave
    "//id", is fixed at the same time.
- The nginx commit 9cd0353270 (1.30.6, no advisory) fixes a use after free in `ngx_event_pipe`, with
  HTTP/2 and a buffered `proxy_pass`: exactly our path. It applies as it is. **Taken** in patch
  0028: the 28 patches of the series apply with no fuzz.
- The mail proxy speaks TLS to mailboxd through Zimbra code (`mail.proxy.ssl`), which the HTTP fix for CVE-2026-1642
  does not cover. The same risk of injection before the handshake remains to be examined.
- `zimbra-nginx.patch` (543 kB) dates from nginx 1.2.0 and is applied nowhere: there are 23 active patches, not 24.
  The recipe compiles with `-O0 --with-debug`.

### MariaDB: leaving 10.1 (study, no patch)

**Zimbra has already tried**: `versions.def` went to 10.4.13 in 2020-09 (20b8cf1), then to 10.6.5 in 2022-02
(ZCS-11115, a5a77b8). 10.6.5 was reverted in 2022-05 with no written reason (eff3530), and 10.1.25 came back in
2026-09 (ZCS-13983, 4b8d0dc). The `1010` repository has only ever shipped 10.1.25. The 10.6.5 attempt touched only the
recipe: neither `zmmycnf` nor `zmmyinit`.

**Which LTS** (dates from `downloads.mariadb.org/rest-api`, all more than 8 days old):

| Branch | End of maintenance | Latest version | For Zimbra |
|---|---|---|---|
| 10.6 | **2026-07-06, ended** | 10.6.28 | excluded |
| 10.11 | 2028-02-16 | 10.11.19 (2026-08-22) | all `zmmycnf` options exist, none is deprecated |
| 11.4 | 2029-05-29 | 11.4.13 (2026-08-22) | all exist; `innodb_flush_method` and `innodb_file_per_table` are deprecated (warning, and they are already the defaults). `mysql_install_db` and `mysqld_safe` write "Deprecated program name" on stderr |
| 11.8 | 2028-06-04 | 11.8.9 (2026-08-22) | ends before 11.4 |

**Recommendation**: 11.4. 10.11 leaves only 15 months, less than a migration cycle, while the work on the
Zimbra side is the same except for two lines. The fallback is 10.11.19, if the test on a copy stumbles. I checked the options
in `sys_vars.cc`, `mysqld.cc` and `ha_innodb.cc` of both versions. Under 11.4, `character_set_collations` is empty
by default: no collation change for tables created as `utf8`.

**What breaks on the Zimbra side, for any version ≥ 10.4** (**established**, sources of 10.1.25, 10.11.19 and 11.4.13):

- **`zmmyinit`**: since 10.4, `mysql_install_db` creates `root@localhost` as `unix_socket`
  (`auth_root_authentication_method=socket`). Run by the `zimbra` user, the `mysql -u root --password=` of
  `zmmyinit` then fails, and the installation gives up after 25 tries. `--auth-root-authentication-method=normal`
  must be passed. Anonymous accounts no longer exist: the `DROP USER ''@…` fails, with no
  consequence.
- **`sql_mode`**: the default goes from `NO_ENGINE_SUBSTITUTION,NO_AUTO_CREATE_USER` (10.1) to
  `STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,…`. Zimbra sets no `sql_mode` on its JDBC connections: a
  value that is too long would be rejected instead of truncated. The old mode must be written into `zmmycnf` and into the
  upgrade, then strict mode tested separately. The `GRANT … IDENTIFIED BY` statements of `db.sql` pass under
  `NO_AUTO_CREATE_USER`.
- **`zmupgrade.pm`**: add a step to `%updateMysql`, next to `doMariaDB101Upgrade`. It writes `sql_mode` and
  neutralizes the removed options that an administrator may have added by hand: `innodb_file_format`,
  `innodb_large_prefix`, `innodb_buffer_pool_instances`, `innodb_thread_concurrency`, `innodb_log_files_in_group`, and
  the rest of the 10.6 list. An unknown option prevents `mariadbd` from starting. Those written by `zmmycnf`
  and the past steps of `zmupgrade.pm` all exist; the old ones (`table_cache`, `ignore-builtin-innodb`,
  `plugin-load`, `err-log`) are already removed by those steps. The optional antispam instance
  (`zmantispammycnf`, `antispam-mysql.server`) writes the same options: same conclusion.
- **Names**: `mysql`, `mysqladmin`, `mysql_install_db`, `mysql_upgrade`, `mysqld`, `mysqld_safe` remain links
  (`cmake/symlinks.cmake`). `mysql.server` (`--malloc-lib` tcmalloc, `--ledir`) passes as it is.
- **Schema** (`zm-db-conf`): InnoDB and one MyISAM table, `utf8`, which becomes `utf8mb3`, and dates as
  `INTEGER UNSIGNED`. Nothing that depends on `explicit_defaults_for_timestamp`, and no word that became reserved.
- **JDBC**: mariadb-java-client 2.4.3 speaks the same protocol. To try, nothing to rebuild.

**Data migration**:

- MariaDB writes that one must be able to "trivially upgrade from ANY earlier MariaDB version to the latest one"
  (Upgrading Between Major MariaDB Versions), provided the old server is shut down cleanly: the redo log format
  changes in 10.5 then in 10.8. No official page covers the 10.1 → 10.11 jump in particular: it remains to be
  tried on a copy of the VM.
- The new server starts on the old `mysql.user`: `sql_acl.cc` rereads it as long as `mysql.global_priv` is missing.
  `mariadb-upgrade`, run with the root password, then does the conversion. The order of `zmupgrade.pm` (start,
  `doMysqlUpgrade`, then the Zimbra schema) is suitable.
- Before changing the packages, in the `prepare-upgrade` step of the installer:
  - a slow shutdown (`innodb_fast_shutdown=0`), which also flushes the change buffer, removed in 11.0;
  - a copy of `/opt/zimbra/db/data`. It is the only way back: 11.4 does not give back files readable by
    10.1.

  The logical dump (`mysqldump`, reload) is safer, but it takes hours on a big server: to
  keep as a backup.

**Recipe to rewrite** (family 3 starts there):

- OpenSSL 3 supported: `WITH_SSL=system`, no more copy in `lib/mysql`.
- The client library becomes `libmariadb.so.3` (embedded Connector/C) instead of `libmysqlclient.so.18`: the
  **soname changes**. Keep `libmysqlclient.so` as a compatibility link and rewrite the shlibs.
- 10.11 and 11.4 download PCRE2 and libfmt from GitHub at build time if they are missing. `libpcre2-dev`
  and `libfmt-dev` are needed as dependencies, with `-DWITH_PCRE=system -DWITH_LIBFMT=system`, so that their absence
  fails the build instead of downloading.
- Turn off Galera (`WITH_WSREP=OFF`) and the useless engines (ColumnStore, RocksDB, S3, Mroonga, Spider, CONNECT,
  OQGraph, `AUTH_PAM`), like the 2022 attempt.

**Recipes to rebuild with the new MariaDB**, according to the NEEDED entries of the `1010` repository and `build-order`:

- mariadb (no. 66);
- postfix (no. 73): all its daemons link the client library (`-DHAS_MYSQL`). Review the rewrite of bd9905d and
  stop embedding the library;
- perl-dbd-mysql (no. 179): `mysql.so`.

perl-innotop (no. 183) is pure Perl, and the umbrella packages do not move (`>=` minimums).

## Family 4: Perl modules (CPANSA)

On 2026-11-08, the inventory did not look for Perl modules in any database: 101 `perl-*` recipes came out with
0 CVEs, which was read as healthy. The report now says "not evaluated", and the tool reads CPANSA (`--cpansa`), the database
of the CPAN Security Group:
- pinned version `release-20261101.010`, commit `6e2edc47`;
- `cpan-security-advisory.json`, sha256 `6cb58eebfbdee107dd63f85acb9190afa7998158f9d5d039c41caf624b39b147`;
- signature verified with key `75AAB42CBA0D7F37F0D6886DF83F8D5E878B6041` ("CPAN::Audit (brian d foy)"), whose
  fingerprint is published on keys.openpgp.org and in `GPG_README.md` of the repository.

With `--nvd`, we reach **138 recipes assessed out of 174**. The scores are those of the NVD. 24 modules have an advisory
that covers our version. For each one, we read the code of the modules and of their callers (amavisd 2.13.0,
SpamAssassin 4.0.1, Mail-DKIM 0.43, Mail-SPF 2.9.0, scripts of zm-core-utils, zm-mta, zm-amavis), to know whether
received mail leads there. The versions and their dates come from CPANSA, where versions published after
2026-11-01 do not appear.

### Mail path: two reachable modules

| Recipe | Version | Advisories (NVD) | Reachable from mail | Fixed in | ≥ 8 days |
|---|---|---|---|---|---|
| perl-mime-tools | 5.507 | 9, at most 7.5 | **yes**. amavis passes all received mail through `MIME::Parser` and decodes the headers with `MIME::Words::decode_mimewords`. This exposes to memory exhaustion (CVE-2026-116270, 116267) and processor exhaustion (116268), and to a duplicated `boundary` that goes unreported (116272), hence to a parsing discrepancy with the rest of the chain. CVE-2026-116273 is neutralized: amavis sets `max_parts` to `$MAXFILES` (1500 at Zimbra). 116271 does not apply: amavis has its own `filer`. | 5.521 (2026-10-27), 5.522 the same day | yes |
| perl-compress-raw-zlib | 2.103 | CVE-2026-3381, CVE-2026-4176 (9.8) | **yes**. The module is built with its own zlib 1.2.12 (`BUILD_ZLIB = True` in `config.in`, which the recipe does not change). amavis decompresses gzip attachments through `Compress::Zlib`, and Archive::Zip does the same for zip members. CVE-2022-37434 does not apply: `Zlib.xs` does not call `inflateGetHeader`. | 2.220 (2026-02-27); take 2.225 (2026-10-09), with IO-Compress and Compress-Raw-Bzip2 2.225, which go together | yes |
| perl-io-compress | 2.093 | 3, at most 7.5 | no. Neither amavis nor SpamAssassin loads `IO::Uncompress::Unzip`, and the glob of `File::GlobMapper` comes from the code, not from an input. | 2.220; 2.225 with Compress-Raw-Zlib | yes |
| perl-net-dns | 1.04 | 3, at most 9.8 | no, in practice. CVE-2026-64193 (9.8, `eval` on the text of an EDNS EXTENDED-ERROR) touches code absent from 1.04, with no trace of `EXTENDED_ERROR`: the CPANSA range, "up to 1.55", is too wide. CVE-2026-81928 touches only TSIG, which Zimbra does not use. For CVE-2026-64194 (recursion on compression pointers), in 1.04 a pointer must move backward (`$link < $offset`) and each offset is cached: the depth stays bounded by the size of the answer (UDP in SpamAssassin). | 1.57 (2026-09-01) | yes |
| perl-html-parser | 3.71 | CVE-2026-8829 (7.5) | no. The use after free read in `_decode_entities` requires the input string to be the very value of the `entity2char` table. This depends on the calling code, not on mail. SpamAssassin does, however, pass all received HTML through this module. | 3.84 (2026-05-19); 3.86 (2026-09-19) | yes |
| perl-archive-zip | 1.53 | CVE-2018-10860 (5.4) | no. amavis writes each member under a name it makes up (`Amavis::Unpackers::Part`), the name taken from the archive is only "declared", and it does not call `extractTree`. | 1.61; 1.68 (2020-03-12) | yes |
| perl-net-cidr-lite | 0.21 | 5, at most 7.5 (ACL bypass) | no. SpamAssassin (`NetSet.pm`) uses it only to read the "a-b" ranges of its configuration; `trusted_networks` is compared by NetAddr::IP. | 0.24 (2026-05-10) | yes |
| perl-crypt-openssl-rsa | 0.33 | CVE-2024-2467 (5.9) | no. Mail-DKIM signs and verifies, but decrypts nothing in PKCS#1 v1.5 (Marvin attack). | 0.35; 0.41 (2026-04-24) | yes |
| perl-uri | 1.69 | CVE-2026-19953 (6.5) | marginal. Mail-SPF (macros) and the LDAP configuration of SpamAssassin use it, but no security decision rests on an IDN name. | 5.36; 5.40 (2026-10-19) | yes |
| perl-xml-parser | 2.44 | 2, at most 9.8 | not from mail (the table nevertheless classed it `entree`). Only the Zimbra Perl SOAP client (`zm-core-utils/src/perl/soap`) and XML::Simple (zmcbpadmin, LDAP tools) load it, on answers from our own servers. | 2.48; 2.59 (2026-05-20) | yes |

Net-SSLeay 1.92 and IO-Socket-SSL 2.083 were searched: CPANSA has no advisory for these versions.

### Outbound clients

| Recipe | Version | Advisories (NVD) | Verdict | Fixed in | ≥ 8 days |
|---|---|---|---|---|---|
| perl-mozilla-ca | 20150826 | CVE-2026-113812 (9.1), CVE-2024-39689 (7.5) | It is the default store of LWP::Protocol::https 6.10 when the caller gives no CA. It serves the LWP of the Zimbra scripts (zmnotifyinstall, SOAP tools). sa-update takes curl or wget and falls back on LWP only in their absence; its rules are signed by GPG anyway. The store keeps "emSign ECC Root CA - G3": it follows Mozilla, with no manual removal (correction of 2026-11-09, above). | 20261020 (2026-10-20) | yes |

### Local: no input from outside

| Recipe | Version | Advisories (NVD) | Why not reachable | Fixed in |
|---|---|---|---|---|
| perl-storable | 2.51 | 3, at most 10.0 | SpamAssassin only decodes (`thaw`) what its own Pyzor and Razor2 subprocesses froze. amavis does not load it. | 3.41 (2026-06-06) |
| perl-dbi | 1.634 | 20, at most 9.8 | No driver in service calls `preparse` (CVE-2026-10879, 14739, 73193): DBD::SQLite and DBD::mysql have their own. DBD::DBM and DBI::SQL::Nano are not used. CVE-2026-9698 (error message over 200 bytes) requires an attacker to write the text of an error, whereas policyd (cluebringer, on SQLite) sends only parameterized queries. DBI serves policyd if enabled, the log tools (zmlogger…) and the MySQL Bayes of SpamAssassin if `antispam_mysql_enabled`. Twenty advisories, including overflows in the C code: the upgrade is justified anyway. | 1.656 (2026-10-18) |
| perl-dbd-sqlite | 1.48 | 2, at most 9.8 | Both advisories require SQL chosen by the attacker, and policyd sends only its own queries. The embedded SQLite is a 3.8.10 from 2015. | 1.78 (2026-01-02) |
| perl-socket | 2.020 | 2, at most 9.1 | `pack_ip_mreq_source` (multicast) is called nowhere. | 2.041; 2.043 (2026-08-18) |
| perl-crypt-saltedhash | 0.09 | 2, at most 9.1 | Salts drawn by `rand()` and comparison in variable time. zmldappasswd, zmldapinit and zmldapapplyldif use it to hash the passwords of the technical LDAP accounts. Nothing comes from outside, but these hashes with a predictable salt are stored in the directory. | 0.10; 0.12 (2026-05-23) |
| perl-http-daemon | 6.01 | 2, at most 9.1 | Neither Zimbra nor SpamAssassin loads it: it is a libwww dependency. | 6.17 (2026-05-19) |
| perl-config-inifiles | 2.86 | CVE-2026-11527 (8.6) | Only policyd (cluebringer: cbpolicyd, cbpadmin) uses it, to read its local configuration file. (The survey of 2026-11-08 said "no user found".) | 3.001000; 3.003000 (2026-08-06) |
| perl-convert-asn1 | 0.27 | CVE-2013-7488 (7.5) | Net::LDAP decodes only the answers of our directory. | 0.28; 0.34 (2023-08-07) |
| perl-date-manip | 6.90 | 2, at most 7.5 | zmcpustat and zmiostat read the output of local commands. No version fixes it. | none |
| perl-http-date | 6.02 | CVE-2026-14741 (7.5) | Only the LWP of local scripts uses it. | 6.08 (2026-07-09) |
| perl-libwww | 6.13 | 2, at most 6.5 | Leak of the Authorization header on a redirect, in scripts that talk to our servers. | 6.83 (2026-05-12) |
| perl-net-cidr | 0.18 | CVE-2021-4456 (6.5) | Touches only the output of `addr2cidr`. | 0.25; 0.27 (2025-08-13) |
| perl-data-uuid | 1.221 | CVE-2013-4184 (5.5) | Used only by zmdkimkeyutil (DKIM selector). | 1.227 (2024-03-18) |

All fixed versions are more than 8 days old. No patch is written: upgrades are decided family by
family. The most pressing is the mail path: MIME-tools 5.522, and Compress-Raw-Zlib, IO-Compress and
Compress-Raw-Bzip2 at 2.225. DBI, Net-DNS, HTML-Parser, Mozilla-CA, Crypt-SaltedHash and Storable are
maintenance.

Patches 0082 to 0103 (GA 106, `fabrication.md`) then upgrade, from this family: Archive-Zip, Net-CIDR-Lite,
Crypt-OpenSSL-RSA, URI and XML-Parser, from the mail path; DBD-SQLite, Socket, HTTP-Daemon, Config-IniFiles,
Convert-ASN1, HTTP-Date, libwww-perl, Net-CIDR and Data-UUID, from the local ones; and Date-Manip at 7.00, with the two fixes
published by the CPAN Security Group, since no version fixes it.

The 9 code recipes with no CPE are assessed by hand: see "Family 5". The other 27 are data:
aspell dictionaries, ClamAV databases, cacerts, SpamAssassin rules.

## Family 5: recipes with no CPE, by hand

Nine code recipes have neither a CPE nor a source in OSV, and the tool cannot assess them. For each one, on
2026-11-08, we read:
- upstream: the latest version and its changelog;
- the Debian security tracker (`security-tracker.debian.org`) and its fixes (`sources.debian.org`);
- a keyword search in the NVD;
- what Zimbra does with it: zm-core-utils and zm-build at tag 10.1.21, zm-mta and zm-amavis at their last
  label (10.1.10 and 10.1.0), and the reverse dependencies in the 1010 index.

**No known advisory touches what Zimbra runs.** No patch is written.

### On the mail path, when an option is enabled

| Recipe | Version | Known advisories | Exposure in Zimbra | Verdict |
|---|---|---|---|---|
| altermime | 0.3.20100505, the "0.3-dev" snapshot. The latest stable is 0.3.10, from 2008, and Debian keeps it (0.3.10-14) | CVE-2002-1721, which targets only 0.1.10 and 0.1.11. The Debian fixes touch only the build, hardening and spelling, like those of the recipe | amavis calls it to add domain disclaimers, on the mail that local senders send, and it then reads the whole MIME of the message. `zimbraDomainMandatoryMailSignatureEnabled` must be true (FALSE by default); the texts come from `zmaltermimeconfig` | No advisory. But it is C from 2010, with no upstream, reading MIME written by the sender: a run under a fuzzer would tell whether it holds on a malformed message |
| cluebringer (policyd v2) | 2.1.0.0, commit `cf484f1b` of the 2.1 branch. Upstream is archived: policyd.org calls it "Historical · read-only", with v2.0.14 as the last published version | None. CVE-2007-3791 targets policyd v1, in C (before 1.81), not v2, in Perl. Debian does not have it | Disabled by default (`RUNCBPOLICYD` at "no" in zmsetup). Once enabled, it receives from Postfix, on every transaction, what the SMTP client gives: sender, recipient, HELO, address. Postfix queries it through `check_policy_service` on localhost:10031. Its database is SQLite, with parameterized queries (see DBI, family 4). No web interface is shipped | No advisory, but no upstream, and exposed to the network as soon as it is enabled. Before recommending it, reread the enabled modules (CheckHelo, CheckSPF, Greylisting, Quotas) |

The git address of the cluebringer recipe (gitlab.devlabs.linuxassist.net) no longer serves the project. The chain
takes the source from the signed Zimbra source index.

### On the logs

| Recipe | Version | Known advisories | Exposure in Zimbra | Verdict |
|---|---|---|---|---|
| pflogsumm | 1.1.5, from 2012. Upstream restarted in 2025: 1.3.0, of 2026-09-15. Debian has 1.1.5-8 in bookworm and trixie, 1.3.0 in sid | None. The changelog from 1.1.6 to 1.3.0 names no security fix | zmdailyreport runs it (`do`) every evening, from the cron of the logger host, on `/var/log/zimbra.log`. This log contains fields given by SMTP clients (addresses, HELO, host names). pflogsumm makes only regular expressions and counts of them, and the report goes as text to the administrator | No advisory. Moving to 1.3.0 is maintenance: the counts are more accurate (canceled messages, better detailed rejections) |
| rrdtool | 1.2.30, from 2009. Upstream is at 1.11.0 (2026-08-07) | CVE-2013-2131 and CVE-2014-6262: format strings of `rrd_graph`, through the Python module. CVE-2026-43958 targets rrdcached, absent from 1.2. The other NVD results target Cacti, LibreNMS and collectd | zmlogger writes the zmstat statistics that it reads in the log (`RRDs::create`, `RRDs::update`), without checking their form. In multi-server, the other servers feed this log through syslog. zmrrdfetch reads these databases (`RRDs::info`, `RRDs::fetch`) for GetLoggerStats, an administration request, from a server on the loopback; its paths are made of integers from the database. Nobody calls `graph`. `rrdcgi` is shipped, but no web server serves it | No reachable advisory. But seventeen years behind, and the upgrade is a project: librrd changes soname, it pulls in cairo and pango instead of libart, and zmlogger and zmrrdfetch would have to be tested |
| libart | 2.3.21, from 2010, the latest: GNOME no longer publishes it | None (NVD, Debian `libart-lgpl`) | Only librrd links it, for `rrd_graph`, which nothing calls | Not applicable. It disappears with the rrdtool upgrade |

### What is not used

| Recipe | Version | Known advisories | Exposure in Zimbra | Verdict |
|---|---|---|---|---|
| amavis-logwatch | 1.51.03, the latest (logreporters, 2014-08-25) | None. The logwatch CVEs, such as CVE-2011-1018, target `logwatch.pl`, not these scripts | Installed by zimbra-core-components, but called by nothing: no Zimbra script names it | Not applicable. Removing it is a decision for the maintainer |
| postfix-logwatch | 1.40.03, the latest (2014-09-03) | None, for the same reason | Same | Same |
| prepflog | 0.4.1, the only label of johnfawcett/prepflog | None | Same | Same |
| maven | 3.3.9, from 2015 | CVE-2021-26291 (HTTP repositories, fixed in 3.8.1) | The recipe is not in `build-order`: the chain does not build it, and 1010 does not publish zimbra-maven. Nothing is installed | Not applicable: the recipe is dead |

**To follow**:
- altermime and cluebringer: code with no upstream, on the mail path as soon as their option is enabled;
- rrdtool: no reachable advisory, but very far behind;
- three packages that nothing calls (amavis-logwatch, postfix-logwatch, prepflog): their removal is to be decided.

## Method

`outils/faille/inventaire.py`, in standard Python with no dependency. It only reads:

```
python3 -I outils/faille/inventaire.py --paquets <our Zimbra/packages series> --cache <directory> \
    --sbom sbom.json --json inventaire.json --rapport inventaire.md --nvd
```

1. **Components.** A recipe of `thirdparty/` gives a component. Its version comes from `pvers`, expanded with
   `versions.def` and `perl-versions.def`. A variable with no recipe (`GPG_VERSION`, `IMGK_VERSION`,
   `CONSUL_VERSION`…) corresponds to nothing built, and is not counted. The packages that each recipe
   installs to build itself (`PKG_EXTRACT`) give its dependents.
2. **SBOM.** CycloneDX 1.5, with a purl per component:
   - `pkg:generic/<nom>@<version>?download_url=…` for upstream sources;
   - `pkg:cpan/…` for Perl modules;
   - `pkg:maven/…` for Jetty.

   Each component carries the recipe and the exposure as properties.
3. **OSV** (`querybatch`, then one record per identifier), in three ways, chosen component by component in
   `outils/faille/composants.json`:
   - **by commit**: the commit of the upstream tag that we build, found by `git ls-remote`. It is the path
     that OSV advises for C and C++;
   - **by package**: the Bitnami ecosystem, which tracks the upstream versions of nginx, Apache, PHP, MariaDB, memcached
     and RabbitMQ;
   - **Maven**, for the Jetty artifacts.
4. **NVD** (`--nvd`), in two ways:
   - for a component about which OSV knows nothing, a search by CPE;
   - for a CVE that OSV gives without a score: the records drawn from the CVE list carry only the score of their
     CNA, often CVSS 4 alone, or nothing.

   One request every 6.5 s, the public limit.
5. **Severity.** The CVSS 3.x base score is computed from the vector, or else it is the one the NVD gives, or
   failing that the word of the record (Bitnami, GitHub). Severe: 7 and above.
6. **Fixing version**, estimated:
   - by the ranges of the record when they are in versions (curl, Bitnami, Maven, NVD);
   - otherwise, by the first version published later that is not in the record's list of affected tags.

   For a component, it is the highest of these versions over its severe CVEs. The publication dates, for the
   8-day rule, were collected by hand (GitHub, project sites), on 2026-11-08.

Everything that is read is kept in `--cache`. `--hors-ligne` replays without network.

## What the inventory does not see

- **The Perl modules, without `--cpansa`.** OSV has no CPAN ecosystem, and the NVD names almost no module
  with a CPE. Without CPANSA, they come out "not evaluated" (see "Family 4"). The CPANSA ranges can be
  too wide: CVE-2026-64193 targets Net-DNS "up to 1.55", for code absent from 1.04.
- **What OSV links to no commit.** OSV returns zero for OpenLDAP, Cyrus SASL, Heimdal, Erlang, Postfix, apr
  and apr-util. This is not the absence of a flaw: apr 1.5.2 is affected by CVE-2017-12613. Hence the fallback by
  CPE.
- **What has neither a git repository nor a CPE**: altermime, cluebringer (policyd), libart, the log reports. They
  are assessed by hand (see "Family 5"): this is redone at each upgrade, the tool will not do it.
- **The fixes already in our recipes.** The inventory starts from the upstream version. A recipe patch that
  fixes a CVE (aspell in 0009) does not appear in it: it is to be noted by hand.
- **The Zimbra files.** Its jars (Java), scripts and templates are not third-party packages. They
  fall under another follow-up (`docs/maintenance.md`).
- **The estimates can be wrong.** A "fixing" version deduced from the tags assumes that the list of
  affected tags is complete, and some Bitnami or GitHub ranges target versions that are not
  public (Jetty 9.4 beyond 9.4.58). Each line of the main table was reread.

## Appendix: all components with a known CVE

Output of the tool, on 2026-11-08, once the Perl modules with no result were removed. "partly by tags": at
least one of the versions comes from the estimate by tags. "no version": CVEs for which no source gives
a fixed version.

| Recipe | Version | Exposure | Crit. | High | Med. | Low | ? | Severe CVEs (the highest) | Fixes the severe ones (estimated) | Build dependents | Source |
|---|---|---|---|---|---|---|---|---|---|---|---|
| erlang | 25.0.3 | entree | 3 | 7 | 12 | 2 | 0 | CVE-2025-32433 (10.0), CVE-2026-28808 (9.8), CVE-2026-23941 (9.4), CVE-2026-49759 (8.2), +6 | 27.3.4.15 | rabbitmq-server | OSV commit OTP-25.0.3 ; NVD by CPE |
| heimdal | 1.5.3 | entree | 1 | 8 | 1 | 0 | 0 | CVE-2022-44640 (9.8), CVE-2022-42898 (8.8), CVE-2017-11103 (8.1), CVE-2017-17439 (7.5), +5 | 7.7.1 (4 no version) | curl, cyrus-sasl, opendkim, openldap | OSV commit heimdal-1.5.3 ; NVD by CPE |
| libxml2 | 2.9.4 | entree | 4 | 23 | 19 | 8 | 3 | CVE-2016-4658 (9.8), CVE-2017-16931 (9.8), CVE-2017-7376 (9.8), CVE-2017-8872 (9.1), +23 | 2.15.4 | clamav, cyrus-sasl, opendkim, openldap, php | OSV commit v2.9.4 |
| net-snmp | 5.8 | entree | 1 | 2 | 8 | 0 | 0 | CVE-2025-68615 (9.8), CVE-2020-15861 (7.8), CVE-2026-89147 (7.5) | 5.9.5 (partly by tags) (1 no version) |  | OSV commit v5.8 |
| openssl | 3.5.1 | entree | 3 | 30 | 21 | 6 | 0 | CVE-2026-63073 (9.8), CVE-2026-34182 (9.1), CVE-2026-75803 (9.1), CVE-2025-15467 (8.8), +29 | 3.5.9 (partly by tags) | apr-util, clamav, curl, cyrus-sasl, erlang, heimdal … | OSV commit openssl-3.5.1 |
| libevent | 2.1.12 | entree | 2 | 4 | 2 | 0 | 0 | CVE-2026-63382 (9.2), CVE-2026-63385 (9.2), CVE-2026-63383 (8.7), CVE-2026-63384 (8.7), +2 | 2.1.13 | memcached | OSV commit release-2.1.12-stable |
| httpd | 2.4.62 | entree | 8 | 34 | 13 | 1 | 0 | CVE-2025-23048 (9.0), CVE-2026-28780 (9.0), CVE-2026-29167 (9.0), CVE-2026-42535 (9.0), +38 | 2.4.69 | php | OSV Bitnami/apache |
| memcached | 1.6.21 | entree | 1 | 3 | 0 | 0 | 0 | CVE-2023-46853 (9.0), CVE-2023-46852 (7.0), CVE-2026-47783 (7.0), CVE-2026-47784 (7.0) | 1.6.42 |  | OSV Bitnami/memcached |
| nginx | 1.24.0 | entree | 3 | 10 | 7 | 0 | 0 | CVE-2026-15176 (9.0), CVE-2026-42533 (9.0), CVE-2026-42945 (9.0), CVE-2023-44487 (7.0), +9 | 1.30.6 |  | OSV Bitnami/nginx |
| php | 8.3.0 | entree | 12 | 17 | 23 | 1 | 0 | CVE-2024-11235 (9.0), CVE-2024-11236 (9.0), CVE-2024-1874 (9.0), CVE-2024-4577 (9.0), +25 | 8.3.36 |  | OSV Bitnami/php |
| aspell | 0.60.8 | entree | 0 | 1 | 0 | 0 | 1 | CVE-2019-25051 (7.8) | 0.60.8.1 | aspell-af, aspell-am, aspell-ar, aspell-ca, aspell-da, aspell-de … | OSV commit rel-0.60.8 |
| opendkim | 2.10.3 | entree | 0 | 1 | 1 | 0 | 0 | CVE-2020-35766 (7.8) |  (1 no version) |  | OSV commit rel-opendkim-2-10-3 |
| clamav | 1.4.3 | entree | 0 | 6 | 0 | 0 | 7 | CVE-2026-20213 (7.5), CVE-2026-20214 (7.5), CVE-2026-20215 (7.5), CVE-2026-20216 (7.5), +2 | 1.4.5 |  | OSV commit clamav-1.4.3 |
| jetty-distribution | 9.4.57.v20241219 | entree | 0 | 3 | 1 | 2 | 0 | CVE-2025-5115 (7.5), CVE-2026-2332 (7.4), CVE-2026-10050 (7.0) | 9.4.63 |  | OSV Maven |
| amavisd | 2.13.0 | entree | 0 | 1 | 0 | 0 | 0 | CVE-2024-28054 (7.4) | 2.13.1 (partly by tags) |  | OSV commit v2.13.0 |
| rabbitmq-server | 3.10.7 | entree | 0 | 1 | 4 | 0 | 0 | CVE-2026-67419 (7.0) | 4.3.5 |  | OSV Bitnami/rabbitmq |
| openldap | 2.5.17 | entree | 0 | 0 | 1 | 0 | 0 |  |  | opendkim, perl-net-ldapapi, postfix | OSV commit OPENLDAP_REL_ENG_2_5_17 ; NVD by CPE |
| postfix | 3.6.14 | entree | 0 | 0 | 0 | 1 | 0 |  |  |  | OSV commit v3.6.14 ; NVD by CPE |
| unbound | 1.17.1 | sortie | 4 | 8 | 16 | 5 | 0 | CVE-2026-42960 (10.0), CVE-2026-81642 (9.8), CVE-2026-82717 (9.8), CVE-2026-50252 (9.3), +8 | 1.26.1 |  | OSV commit release-1.17.1 ; NVD by CPE |
| curl | 7.49.1 | sortie | 24 | 39 | 35 | 11 | 0 | CVE-2016-7167 (9.8), CVE-2016-8618 (9.8), CVE-2016-8619 (9.8), CVE-2016-8620 (9.8), +59 | 8.22.0 | cyrus-sasl, opendkim, openldap | OSV commit curl-7_49_1 |
| apr | 1.5.2 | local | 1 | 1 | 1 | 0 | 0 | CVE-2022-28331 (9.8), CVE-2017-12613 (7.1) | 1.7.0 (1 no version) | apr-util, httpd | OSV commit 1.5.2 ; NVD by CPE |
| freetype | 2.6.3 | local | 7 | 4 | 4 | 0 | 0 | CVE-2016-10328 (9.8), CVE-2017-7858 (9.8), CVE-2017-7864 (9.8), CVE-2017-8105 (9.8), +7 | 2.13.1 | rrdtool | OSV commit VER-2-6-3 |
| libpng | 1.6.23 | local | 1 | 6 | 5 | 0 | 0 | CVE-2017-12652 (9.8), CVE-2026-25646 (8.1), CVE-2016-10087 (7.5), CVE-2026-33416 (7.5), +3 | 1.6.56 | rrdtool | OSV commit v1.6.23 |
| zeromq | 4.1.4 | local | 1 | 0 | 0 | 0 | 0 | CVE-2019-13132 (9.8) | 4.1.7 | perl-zmq-libzmq3 | OSV commit v4.1.4 |
| apr-util | 1.6.1 | local | 2 | 3 | 0 | 0 | 0 | CVE-2026-32327 (9.1), CVE-2026-34191 (9.1), CVE-2025-49506 (7.5), CVE-2026-34501 (7.5), +1 | 1.6.4 (2 no version) | httpd | OSV commit 1.6.1 ; NVD by CPE |
| rsync | 3.4.1 | local | 1 | 20 | 18 | 1 | 0 | CVE-2026-53791 (9.1), CVE-2026-70456 (8.2), CVE-2026-70458 (8.2), CVE-2026-70461 (8.2), +17 | 3.5.2 |  | OSV commit v3.4.1 |
| mariadb | 10.1.25 | local | 2 | 6 | 30 | 2 | 0 | CVE-2020-15180 (9.0), CVE-2026-44172 (9.0), CVE-2020-28912 (7.0), CVE-2021-2144 (7.0), +4 | 10.4.34 | perl-dbd-mysql, postfix | OSV Bitnami/mariadb |
| libmilter | 8.15.2 | local | 0 | 1 | 1 | 0 | 0 | CVE-2021-3618 (7.4) | 8.17 | clamav, opendkim | not covered by OSV ; NVD by CPE |
| bdb | 5.2.42 | local | 0 | 15 | 0 | 1 | 0 | CVE-2017-3604 (7.0), CVE-2017-3605 (7.0), CVE-2017-3606 (7.0), CVE-2017-3607 (7.0), +11 | 18.1.40 | perl-berkeleydb, perl-db-file | not covered by OSV ; NVD by CPE |
