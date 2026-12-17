# Fluid-NG maintenance: security fixes and version upgrades

Design document, 2026-11-05. It describes how Fluid-NG follows upstream and publishes its
fixes. Deployment on a given fleet is the operator's concern and is not described here.

## Decisions

| | Decision |
|---|---|
| Continuous integration | The project's GitLab, with a dedicated runner: a non-production amd64 VM (about 8 vCPU, 16 GB of RAM, 200 GB of disk). A full Zimbra build is heavy and must not share a machine with a service. |
| Signing | **Outside CI.** The GPG key of the apt repository stays on a signing machine, and each publication is signed by a human action. A compromised runner therefore cannot publish anything signed. |
| Priority | Security comes before everything else, across everything the project ships. Analyze fast. If we cannot fix, block with a temporary countermeasure. Fix fast, ship fast. |
| Fix deadlines | No guaranteed deadline: best effort, depending on criticality. A flaw in an exposed part (proxy, authentication, webmail) goes ahead of everything else. |
| Version upgrades | We follow upstream: 10.1.x versions, then 10.2 and the following ones. This is a recurring cost, and it is accepted. |

## What we maintain

| Stream | Source | Pace | Difficulty |
|---|---|---|---|
| Zimbra FOSS core (zm-mailbox, zm-web-client, zm-nginx-conf, zm-onlyoffice, zm-core-utils, zm-build…) | Zimbra GitHub repositories | About one 10.1.x per month | FOSS tags arrive about 40 days late; fixes appear earlier in develop, as ZS-/ZBUG- commits (see [foss-10.1.21.md](foss-10.1.21.md)). |
| Third-party packages (about 190: OpenJDK, nginx, OpenLDAP, Postfix, MariaDB, OpenSSL…) | `repo.zimbra.com/apt/1010`, public | Zimbra's own | We take them as they are. We only rebuild for a critical CVE that Zimbra is slow to fix. |
| Packages of this repository (`paquets/`, including zimbra-onlyoffice) | Official vendor artifacts, pinned by SHA-256 (`amont.json`) | The vendor's | We alone are responsible for them. |
| Webmail (front project) | Go modules, htmx | Continuous | No dependency published less than 8 days ago. |

## The pipeline

### 1. Watch (scheduled task, every night)
Each new item opens a ticket, one per subject, with its source. The watch looks at:
- new tags and ZS-/ZBUG- commits of the Zimbra repositories we build;
- the Security Center and the Zimbra release notes;
- the `repo.zimbra.com` indexes, for third-party package versions, and because a new NE is the signal
  that a FOSS must be reconstructed;
- ONLYOFFICE Document Server releases;
- CVEs (OSV) affecting a component of our SBOMs;
- what is published elsewhere: Carbonio, SOGo and the other projects a module draws inspiration from, the security advisories
  of those projects, and Ubuntu for third-party packages.

For front: `govulncheck`, and Renovate with `minimumReleaseAge: "8 days"`. Renovate itself is installed in a
version published more than 8 days ago.

### 2. Build
- The recipes in `outils/conteneur/` (zm-build, Java 8, amd64), for Ubuntu 22.04 and 24.04, and `construire.py`
  for each package in `paquets/`.
- Images pinned by digest and `SOURCE_DATE_EPOCH`: two builds of the same commit must give the same
  bytes.
- Each build outputs the packages, their checksums and an SBOM.
- Versions: for the packages in `paquets/`, the upstream one plus a Fluid-NG revision (`10.0.0.169-zcsng4`);
  for those of zm-build and the third-party recipes, the upstream one followed by `+zcsng<n>`
  ([fabrication.md](fabrication.md), "Versions").

### 3. Tests
1. Unit tests, then the `verifier.py` of each package: content identical to upstream, ownership, and no script
   that gives the tree back to the service user.
2. Package test in a container (`paquets/*/essai-conteneur.sh`): dpkg, then **the scripts that root runs after
   installation**, then the service started under its real user up to its healthcheck. Checking file
   ownership alone is not enough. zimbra-onlyoffice zcsng2 had correctly owned files, but a
   configuration docservice could not read. zcsng3 was fixed at installation, but a script run afterwards as
   root again gave libraries back to zimbra.
3. Full installation on a disposable VM: non-interactive `zmsetup`, then an end-to-end test (SOAP login,
   sending and receiving a message, proxy, OnlyOffice healthcheck, attachment preview).

### 4. Publication
Two apt channels, `testing` and `stable`. CI drops unsigned packages with their checksums; signing and
the move to `stable` are done by hand, outside CI. A package only moves to `stable` after running on a
pilot server, which hosts no outside users.

## Three paths

- **Emergency**: a flaw that is exploited or easy to exploit in an exposed part. See "Responding to a flaw".
- **Security fix**: we port the commit or commits onto the Fluid-NG branch of the current version, rebuild
  only the affected packages, and bump the revision. For the full installation test, criticality
  decides. **For a package of the archive, this path does not work yet: `apt-get upgrade` does not fix a package
  of the GA.** The installer holds the packages of the installed GA at their version (`docs/installeur.md`, "GA packages: held at their version"), and a fix delivered through apt is no longer a candidate. Two options, to be decided before this path is used:
  - an installer command that lifts the pin for named packages;
  - one component per GA in the repository, where the server's source names its GA.
  A fix to a third-party package (a recipe) is not concerned: it goes through apt. An update through the
  installer leaves none of our packages behind the repository (maintainer's rule, 2026-11-09;
  `docs/installeur.md`, "Our packages up to date"). The same upgrade, simulated, with Zimbra's `zimbra-*` stopped and then the
  `fluid-ng-*`, will serve this path between two GAs; it does not have a command of its own yet.
- **Version upgrade**: full pass, disposable VM mandatory, and a few days on the pilot before `stable`.

## Responding to a flaw

The internal target, with no guarantee: for an exposed part, analysis the same day, and the countermeasure right after
if the fix is not ready.

1. **Analyze.** An investigation module, `outils/faille/`, starts from a CVE or an advisory and returns a sheet: are we
   affected, which component and which version according to the SBOMs, which path is exposed, is the exploit public, which
   commit fixes it. It reuses `chercher_commits.py`, `commits_dans_binaires.py` and `comparer_classes.py`. It looks for
   the fix in this order: upstream, release notes and NE binaries (the behavior, never the code), neighboring projects,
   Ubuntu package. With no published fix, it starts from the description of the flaw and the code we
   build.
2. **Block if we cannot fix.** A temporary countermeasure ships without rebuilding Zimbra:
   - a rule in `/etc/fluid-ng/nginx.d`, to refuse or limit a path;
   - a Zimbra attribute that turns off the function, or a stopped service;
   - removal of a module through its `remove`, which restores the original route;
   - a rule on the MTA side when the flaw goes through mail.

   Each countermeasure has a test that shows the blocking, a rollback, and a note on what it cuts off for
   users. It ships in a small package, `fluid-ng-contre-mesures`, with a review date.
3. **Fix.** The smallest possible port, with a test that replays the attack and stays in the suite. We check the
   license before taking code from another project. If it does not fit, we rewrite from the behavior.
4. **Ship.** Only the affected packages are rebuilt. Tests 1 and 2 are never skipped. The disposable VM and the
   pilot pass are reduced according to criticality, and that choice is recorded. Signing stays human.
5. **Close.** We remove the countermeasure, publish the note, and keep the test.

The 8-day rule on dependencies has a single exception: a critical security fix, on a recorded
human decision.

This path is rehearsed dry, for example on ZS-176 and ZS-177: the stopwatch says where tooling is still needed.

## Each module, from its creation

A module (`fluid-ng-front`, `fluid-ng-eas`…) is not designed without its maintenance. From the first package:
- its CI: tests, `govulncheck` or the equivalent for its language, SBOM, reproducible build;
- its sources in the watch: the upstream it draws inspiration from, and its dependencies;
- its `install|status|remove` command, rerunnable, where `remove` also serves as an emergency cutoff;
- an `essai-conteneur.sh`, and a place in the end-to-end test of the disposable VM.

Nothing that root runs or writes lives under `/opt/zimbra`: `zmfixperms` gives `/opt/zimbra/conf` back to zimbra, and its
`-extended` mode most of the tree. A module lives under `/usr/lib`, `/usr/sbin` and `/etc/fluid-ng`, and its service
runs under its own user.

## Reconstructing a FOSS before its tag

This is the 10.1.21 method (`outils/chercher_commits.py`, `commits_dans_binaires.py`, `comparer_classes.py`). In
the jars of an NE release we find the fingerprints (classes, strings, attributes) of the public develop commits,
then we port those commits onto the previous tag. We take no Network code: only the list of public commits
that the release contains.

**Dependency**: the NE jars of the release are needed. For 10.1.21, they came from third-party packages. **To check**:
can the NE packages of `repo.zimbra.com` be downloaded? If not, we wait for the FOSS tag, and only port ahead of time
the security fixes identified by their ticket.

## Risks

- Zimbra slows down further, or even stops publishing the FOSS sources. The watch must see it early: several months without
  a public commit reopen the question.
- Reconstruction before the tag depends on the NE binaries (see above).
- The cost of version upgrades, which is accepted. It needs tooling to stay bearable.

## Setup, step by step

1. The first installation test of the FOSS archive, on a disposable VM: everything else depends on it.
2. The CI runner, on a dedicated VM.
3. The CI of `paquets/zimbra-onlyoffice` (build, `verifier.py`, `essai-conteneur.sh`): the smallest case,
   to prove the runner.
4. The automated watch, which opens tickets.
5. The investigation module and the countermeasure package, then a dry rehearsal of the emergency path.
6. The CI of the full FOSS, for Ubuntu 22.04 and 24.04.
7. The end-to-end installation test, on each build.
8. The `testing` and `stable` apt channels, with signing outside CI.
9. front and the other modules: Renovate, `govulncheck`, and their tests in CI.

## Open questions

- Will fleets other than ours consume Fluid-NG? If so, we need channels and operating
  documentation designed for them from the start.
- The source of the NE jars (see above).
- Human signing in an emergency: who signs when the usual person cannot be reached?
