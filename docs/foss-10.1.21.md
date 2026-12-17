# Reconstructing FOSS 10.1.21

State as of 2026-11-04. Zimbra 10.1.21 was released on 2026-09-24 in the Network edition. The FOSS sources
are published late (an embargo of about 40 days according to the maintainers of
[maldua/zimbra-foss](https://github.com/maldua/zimbra-foss/issues/51)), and not all at the same time.

## How zm-build picks its sources

`build.pl --git-default-tag=10.1.21,10.1.20,…` takes, for each of the 54 repositories in
`instructions/FOSS_repo_list.pl`, the first tag in the list that exists. A repository that did not
change in a release has no tag for it: this is normal.

## Published 10.1.21 tags

zm-admin-ajax, zm-admin-console, zm-ajax, zm-build, zm-core-utils, zm-timezones, zm-web-client,
zm-zcs-lib.

These repositories have a `hotfix/10.1.21` (or `release/10.1.21`) branch, and their tag contains the
announced fixes: the XSS flaws in the Classic client (ZS-134, ZS-159, ZS-162, ZS-172), the translations,
and the `zmcleantika` of ZBUG-4593.

## zm-mailbox: no 10.1.21 tag

The latest tag is 10.1.20 (`c80d2bbf56`). No `hotfix/10.1.2x` or `release/10.1.2x` branch
is public, and the 10.1.20 tag is not an ancestor of `develop`: releases are built
on release branches, then the fixes are ported to `develop`.

**Method.** We take the `develop` commits that are absent from 10.1.20 (merges excluded, from 2026-04-01
to 2026-11-04), then look for their fingerprints in the 10.1.21 jars published in Debian packages
(`zimbracommon`, `zimbrastore`, `zimbraclient`, `zimbrasoap`, as well as `zimbra-attrs.xml`):
- new classes;
- string literals absent from 10.1.20;
- added LDAP attributes;
- failing that, names added to an existing class, searched for in the constant pool of that
  class (verdict marked `~`).

Test files are excluded. Tool: `outils/commits_dans_binaires.py`.

Checked by hand on one negative case. The Java fix for ZBUG-4593 (`079dde2910`,
a `try (…)`) left no trace in `FileUploadServlet.class` 10.1.21 (no
`addSuppressed`): 10.1.21 only shipped the `zmcleantika` task, as the release notes say.

### Develop commits found in the 10.1.21 binaries (27)

To be ported onto 10.1.20 to reconstruct zm-mailbox 10.1.21. The actual port (section "zm-mailbox
10.1.21 reconstructed") adds two and drops one.

| Date | Verdict | Commit | Fingerprints | Subject |
|---|---|---|---|---|
| 2023-03-23 | present~ | `abc287c525` | — | ZCS-13176: Mail recall zimlet message verfication header |
| 2025-01-08 | present | `6f2beb5c35` | 1/1 | ZCS-13464: IllegalArgumentException in mailbox.log for zmmboxsearch |
| 2025-08-13 | present | `d350315165` | 1/1 | ZCS-13464-1: log level debug for IllegalArgumentException |
| 2026-03-23 | present | `3927bc34b9` | 1/1 | ZBUG-5378: IMAP copy loop issue with iPhone mail app |
| 2026-05-12 | present~ | `d0b4e8dfc5` | — | ZBUG-4975: zimbraHideInGal - autocomplete for external GAL |
| 2026-06-08 | present~ | `1f4a397d89` | — | ZBUG-5179: zimbraHideAliasesInGal and alias search |
| 2026-06-24 | present~ | `cd897c379c` | — | ZBUG-5535: read receipt (MDN) In-Reply-To and References |
| 2026-06-26 | present | `9117325e52` | 1/1 | ZCS-19481: filter to fetch orphan accounts for usage counting |
| 2026-06-30 | present | `d7a5261fc9` | 22/22 | ZCS-19565: LDAP attributes for domain-level SAML |
| 2026-07-13 | partial | `d243410ba2` | 1/2 | ZCS-19556: mailRecallFeature not changeable at domain/globalConfig |
| 2026-07-15 | partial | `8949787dfa` | 31/34 | ZCS-19567: admin SOAP API to fetch and parse SAML IdP metadata |
| 2026-07-20 | present | `b0d4b6791e` | 1/1 | ZBUG-5577: existing filters not shown in the Web UI |
| 2026-07-24 | present | `e7e2696069` | 4/4 | ZCS-20105: zimbraSamlSpSigningKey, zimbraSamlSpSigningCertificate |
| 2026-07-31 | present | `031d940a53` | 23/23 | ZCS-20141: SAML test attributes and callbacks |
| 2026-07-31 | present | `8d6f7c8f14` | 3/3 | ZCS-20036: GenerateSamlTest admin SOAP API |
| 2026-08-06 | present | `2d6c41dac8` | 34/34 | ZCS-20238: mailRecall feature branch |
| 2026-08-07 | present | `82e42f5347` | 2/2 | ZBUG-5666: filters for orphan accounts in domain |
| 2026-08-07 | present | `bd3b01873a` | 2/2 | ZBUG-5364: InputStream leak in ImapPartSpecifier |
| 2026-08-07 | present~ | `8bf4442bc4` | — | **ZS-120: strengthen the password recovery code** (security) |
| 2026-08-17 | present | `ade8547af1` | 1/1 | ZCS-20392: SamlTestReset callback |
| 2026-08-17 | present (javap) | `0634dd0f3c` | — | ZBUG-5488: delete LDAP entry only on local server |
| 2026-08-18 | partial | `2987c60904` | 14/15 | ZCS-19946: domainInherited/domainAdminModifiable on zimbraCsrfAllowedRefererHosts |
| 2026-08-26 | partial~ | `051c9d7827` | — | ZCS-19353: full certificate chain in S/MIME signature |
| 2026-08-27 | present | `02491732e4` | 4/4 | ZBUG-4950: prevent self-forwarding |
| 2026-08-27 | present | `c555045384` | 1/1 | ZCS-11319: SAML extension path on WebClientLogOffUrlRegistry |
| 2026-09-16 | partial | `f9529dfaf6` | 3/4 | ZCS-20859: permission denied creating domain with zimbraFeatureMailRecallEnabled |
| 2026-10-30 | present~ | `41ec8f3909` | — | **ZS-153: AuthToken.Usage.AUTH on DAV endpoints, pre-MFA tokens** (security) |

"Fingerprints": strong fingerprints found out of the total. "—": only added names
were used.

The 10.1.21 LDAP attributes (per-domain SAML, message recall) are in this list. A
server upgraded to 10.1.21 already has these attributes in its schema: a FOSS zm-mailbox left at
10.1.20 would not have their definition.

### Already in 10.1.20

These security fixes have a copy on `develop` after the tag, but their code is already
in 10.1.20 (checked in the sources of the tag): ZBUG-5302 (LFI through the `fu` parameter), ZBUG-5421,
ZBUG-5527 (loginAs delegation), ZBUG-5539 (bypass through Sieve notify), ZBUG-5144, ZBUG-5307.

ZBUG-5488 had no fingerprint, since the name it uses already exists elsewhere in the class.
It was settled by disassembly. In `DeleteAccount.handle` 10.1.21, the call to
`Provisioning.deleteAccount` (byte 219) is preceded by `Provisioning.onLocalServer` and `ifeq`
(bytes 209 and 212):

```sh
container run --rm --volume <jars>:/w:ro docker.io/library/eclipse-temurin@sha256:bc033b57e11b773c3043babfd664e7a5ef110805548b921cbfc3e8c67a0725d6 \
    javap -c -p -cp /w/zimbrastore.jar com.zimbra.cs.service.admin.DeleteAccount
```

### Undetermined

- 76 commits without a usable fingerprint, mostly translations (PREAPPS-*) and settings.
  The server translations live in `zimbra-common-mbox-conf-msgs`, to be compared the same way.
- Announced in 10.1.21 but not found in the public repositories: ZBUG-5665, ZBUG-5147,
  ZBUG-5208, ZBUG-5506, ZBUG-3416.

## zm-mailbox 10.1.21 reconstructed

[`sources/zm-mailbox/10.1.21/`](../sources/zm-mailbox/10.1.21/): 28 patches (`git format-patch`)
to apply on the 10.1.20 tag.

```sh
git clone --depth 1 --branch 10.1.20 https://github.com/Zimbra/zm-mailbox.git
cd zm-mailbox && git am ../fluid-ng/sources/zm-mailbox/10.1.21/*.patch
git rev-parse HEAD^{tree}      # 9a908b8f37f17f1edccd842aaad91bc1fed67b27
```

**Differences from the list above**:
- added: `eb7784c3b7` (ZCS-20570, SamlTestCacheFlush callback; its fingerprints were in
  tests) and `38f5ce4c04` (**ZS-166**, "Normalized mime content type", class `MimeTypeNormalizer`);
  the latter is only published on the `ZCS-21506` branch, not on `develop`;
- removed: `3927bc34b9` (ZBUG-5378), already in 10.1.20 in its later form. Once the
  conflicts were resolved on our side, the commit was empty.

**Conflict resolution** (12 commits out of 28):
- `store/conf/attrs/zimbra-attrs.xml`: the file shipped by the 10.1.21 package
  (`zimbra-common-mbox-conf-attrs`, 1931 attributes), identical to `develop` except for one attribute
  (`zimbraSamlSigningAlgorithm`, added on 2026-10-23);
- `ZAttr*.java`, `ZAttrProvisioning.java`: regenerated from that file
  (`outils/conteneur/generer-zattr.sh`). The result is identical;
- `src/java-test/*`: the `develop` version.

**Build**: container `outils/conteneur/Containerfile` (pinned Ubuntu 22.04, **OpenJDK 8**
to compile, ant 1.10). Script: `outils/conteneur/construire-zm-mailbox.sh`
(`ant publish-local-all`, no tests). The build succeeded in 1 min 31 s cold, then in 26 s.

**Check against Synacor's 10.1.21 jars** (`outils/comparer_classes.py`: fields,
methods and signatures, pool strings, read from the `.class` files without a JVM):

| Jar | 10.1.21 classes | Ours | Different structure | Different strings |
|---|---|---|---|---|
| zimbracommon | 743 | 743 | 0 | 0 |
| zimbrasoap | 2165 | 2165 | 0 | 0 |
| zimbraclient | 271 | 271 | 0 | 0 |
| zimbrastore | 4480 | 4462 | 1 | 2 |

The zimbrastore differences are all specific to the Network edition or to the build:
- **18 classes absent from any public source**: `com.zimbra.cs.license.*` (license
  check: ExtensionLicenseChecker, ZimbraLicense, ZimbraNetworkExtension, LicensedExtension…),
  `com.zimbra.cs.service.NetworkDocumentHandler`, `com.zimbra.cs.store.file.FileBlobStorePlus`;
- `SaveDocument`: the Network version has `createPDF()` and three PDF constants, not found in the public
  history (`git log --all -S createPDF`: nothing);
- `GetDomainInfo`: the FOSS version has the "checking whether it is a FOSS build or a NETWORK
  build" test. Without a license file, it forces `zimbraModernWebClientDisabled` to TRUE ("Since it is
  a FOSS build, switching to Classic UI"). The Network version does not have it;
- `BuildInfoGenerated`: build information (the reference is `10.1.21_GA_4899`, dated 2026-09-16).

**Consequence**: a server that moves from these Network jars to our FOSS zimbrastore switches its
users to the Classic client. The Modern UI does not exist in FOSS 10.x.

## Full distribution (installation archive)

Zimbra does not publish FOSS 10.x binaries: the installation archive and the Zimbra packages are
built from sources. The ~190 third-party packages (OpenJDK, nginx, OpenLDAP, Postfix,
MariaDB…) remain public on `repo.zimbra.com/apt/1010`.

Recipe: `outils/conteneur/construire-zcs.sh` (zm-build at the 10.1.21 tag, FOSS `build.pl`
DAFFODIL GA, tags 10.1.21 → 10.1.0, zm-mailbox replaced by ours through `--git-overrides`).
amd64 container (`container build --platform linux/amd64`, then `container run --arch amd64
--rosetta`), because `zimbra-common-mbox-native-lib` contains a native library.

Pitfalls met:
- without `lsb_release`, `get_plat_tag.sh` returns `DEBIANUNKNOWN_64` → "Could not determine
  BUILD_ARCH";
- `wget`, `dpkg-dev` and `fakeroot` are required;
- when a repository has already been fetched, `build.pl` runs `git checkout <first tag>` without trying the
  following ones (failure on `ant-tar-patched`, which only has 10.1.0) → `ENV_GIT_UPDATE_INCLUDE=__aucun__`.

First result (2026-11-04, Ubuntu 22.04): `zcs-10.1.21_GA_1.UBUNTU22_64.20261104190730.tgz`
(236 MB), 27 packages. These are the 16 of the base (core, store, mta, proxy, ldap, logger, snmp,
spell, apache, dnscache, common-mbox-conf, -conf-rights, -db, -native-lib, mbox-conf,
mbox-service), the jar and war packages (common-core-jar, common-core-libs,
mbox-store-libs, mbox-war, mbox-webclient-war, mbox-admin-console-war), common-mbox-conf-attrs,
-conf-msgs, -docs, timezone-data, and imapd. The jars of `zimbra-common-core-jar` give the same
comparison as above. `libzimbra-native.so` is ELF x86-64.

Ubuntu 24.04 (2026-11-04): same recipe, image `outils/conteneur/Containerfile.noble` (only the
base changes). The result is `zcs-10.1.21_GA_1.UBUNTU24_64.20261104211348.tgz` (236 MB,
SHA-256 `ae5fc172…abfe9e11`): 68 sub-builds succeeded, none failed, and the same 27
packages as on 22.04, suffixed `UBUNTU24.64`.

Still to do: an installation test, and the OnlyOffice fixes below.

## OnlyOffice: 10.1.21 security fixes published on 2026-10-30, outside the tag

These are the two OnlyOffice flaws in the release notes (file write and RCE, server-side
JavaScript injection):
- ZS-176, ownership of the OnlyOffice directories: zm-onlyoffice `cd06c5875d`, zm-core-utils
  `c71311668e`, zm-build `f043281980`;
- ZS-177, direct access to the docbuilder endpoint refused: zm-nginx-conf `dcdfd49171`.

To be taken in addition to the tags. ZS-176 also affected the `zimbra-onlyoffice` package of this repository,
whose `postinst` gave the whole tree to zimbra: a compromised zimbra user could modify
scripts that root runs. This is fixed in `10.0.0.169-zcsng4`, with the same exceptions
as upstream: `App_Data/cache` and `bin/process_id.json`. These two paths are the only ones
OnlyOffice writes while running, as observed on a host in service. `local.json` becomes
root:zimbra 0640, `postinst` follows no symbolic link, and `verifier.py` now refuses a
`chown -R zimbra` of the tree. For ZS-177, `docbuilderEnable` was already `false`. The TLS relay,
through which both the proxy and mailboxd go, also refuses `/docbuilder` (403, case ignored, URI
decoded). zcsng2 had the same fix, but it made the upstream configuration unreadable for
docservice, as it is 0640: docservice stopped at startup with
"default.json cannot be read … EACCES". zcsng3 gives the zimbra group read-only access to
what upstream does not make world-readable. `essai-conteneur.sh` (dpkg, ownership, read
by zimbra, docservice startup up to the healthcheck) fails zcsng2. zcsng3, in turn, left
in `documentserver-generate-allfonts.sh`, `-flush-cache.sh` and `-pluginsmanager.sh` the
`chown zimbra` inherited from zcsplus (where they targeted `ds`). Run as root with `LD_LIBRARY_PATH`
on `server/FileConverter/bin`, the first one gave this directory to zimbra: zimbra could replace there
a library loaded by root on the next run. zcsng4 removes these `chown`s,
reserves the three scripts for root and makes their outputs world-readable. `verifier.py` now refuses
any `chown zimbra` in `bin/`, and the container test runs the font generation
before checking ownership.

## Third-party components

OpenJDK 17.0.19 (`zimbra-openjdk 17.0.19-1zimbra8.8b1`) and nginx (`zimbra-nginx
1.24.0-1zimbra8.8b8`) are published in the public repository `repo.zimbra.com/apt/1010`: nothing to
rebuild.

## Reproduce

```sh
# clones without trees, all branches and tags
sh outils/cloner.sh zm-mailbox           # then the other repositories
# fixes of a release, by identifier or security keyword
python3 -I outils/chercher_commits.py <clones> 10.1.21 <identifiants> 2026-03-01
# develop commits present in binaries
python3 -I outils/commits_dans_binaires.py <clone zm-mailbox> 10.1.20 origin/develop 2026-04-01 2026-11-04 \
    <arbre zm-mailbox au tag 10.1.20> <zimbra-attrs.xml> zimbracommon.jar zimbrastore.jar zimbraclient.jar zimbrasoap.jar
```
