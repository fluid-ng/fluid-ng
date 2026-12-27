# Fluid-NG

Fluid-NG is a distribution of Zimbra 10.1 FOSS entirely rebuilt by our team, third-party components included, with
modules around it, mostly written in Go: a modern webmail, two-factor authentication, ActiveSync, document editing.
It runs on one server, on Ubuntu 22.04 or 24.04, and is built from public sources.

*En français :* Fluid-NG est une distribution de Zimbra 10.1 FOSS entièrement reconstruite par notre équipe, composants
tiers compris, avec des modules autour, écrits pour la plupart en Go : webmail moderne, double authentification,
ActiveSync, édition de documents. Elle tient sur un seul serveur, sous Ubuntu 22.04 ou 24.04, et se construit depuis des
sources publiques. Le site : <https://fluid-ng.com>. La documentation détaillée est en anglais dans [docs/](docs/) ;
les traductions françaises sont dans [docs/fr/](docs/fr/).

## Install

For Ubuntu 22.04 or 24.04, amd64, a single server with at least 8 GB of memory:

1. Take the archive for your Ubuntu, and check its SHA-256 (the sums are also in the signed list
   <https://apt.eyona.com/SHA256SUMS>, with its signature <https://apt.eyona.com/SHA256SUMS.asc>):
   - Ubuntu 22.04: <https://apt.eyona.com/archives/fluid-ng-ga158-ubuntu22-amd64.tgz>,
     SHA-256 `f9926c366b1015c9d1e09d3053b2a7516b546cc794ecce1e8979ddde10ac11b9`;
   - Ubuntu 24.04: <https://apt.eyona.com/archives/fluid-ng-ga158-ubuntu24-amd64.tgz>,
     SHA-256 `a6bb57d5287ea4eb28da44652898261b4780c57a24258a553cdc0a4b3c25702a`.
2. Extract the archive under `/opt` and run the installer, `fluid-ng-installer`, from the folder it makes: it checks the machine (`check`), installs the archive without
   interaction and applies the settings the archive does not apply. The steps, the settings and the upgrade path are
   in [docs/installeur.md](docs/installeur.md).
3. The packages that are not in the archive (OpenSSL, nginx, OpenLDAP, Postfix, MariaDB, OpenJDK, the Fluid-NG
   modules) come from our apt repository, <https://apt.eyona.com>, which the installer sets up.

The repository's index is signed. Its key is [outils/depot/zcs-ng-apt.asc](outils/depot/zcs-ng-apt.asc):

- primary key `32FD EA8E 693E 0A52 3394  D860 7E78 6603 F8B6 6473`;
- signing subkey `DB99 4BDD FB9B 10D7 E85E  5864 1247 35B4 46AB C52D`.

The installer's `check` raises an alert when the key the archive delivers has another primary key than this one.

## Where to find what

- **[docs/installation.md](docs/installation.md)**: installing Fluid-NG, from a fresh Ubuntu to the first login, in
  four steps ([in French](docs/fr/installation.md)).
- **[CHANGELOG.md](CHANGELOG.md)**: what changes in each build (GA), newest first: features, fixes, versions of the
  third-party components and of the modules.
- **[docs/](docs/)**: the design and the detail: build, installer, maintenance, and one document per component.
- **[sources/](sources/)**: the patches we apply to Zimbra's sources, per component and version.
- **[paquets/](paquets/)**: the recipes of the packages built here.
- **Modules** (webmail, administration console, gateway, convert, spell, ActiveSync): [fluid-ng/modules](https://github.com/fluid-ng/modules).

Contributions and bug reports: [CONTRIBUTING.md](CONTRIBUTING.md). Security: [SECURITY.md](SECURITY.md).

## Principles

- **Rebuilt from public sources.** Zimbra's packages and the third-party components are rebuilt from their public
  sources, with the patches in [sources/](sources/). Two are taken as their vendor publishes them, pinned by SHA-256: the
  JDK (Amazon Corretto) and ONLYOFFICE Document Server.
- **Checked builds.** Upstream files are taken after checking the SHA-256 recorded in `amont.json` and in
  `outils/miroir/fichiers.json`; a script we adapt by hand is pinned by its checksum, and the build stops if upstream
  changes it.
- **Reproducible.** Two builds of a package give the same bytes. Our package recipes need no dpkg: Python 3.14 and its
  standard library are enough.
- **Deployment is not here.** This repository builds and installs; running a fleet is up to each operator.

## Authors

Copyright (C) 2026 Christophe BAILLON <cb@eyona.com> and <dev@fluid-ng.com>

Site: <https://fluid-ng.com>. Security: see [SECURITY.md](SECURITY.md). See also [AUTHORS](AUTHORS).

## Licence

What we wrote for Fluid-NG (installer, tools, tests, the packages of our modules, documentation) is under
**AGPL-3.0-or-later**: see [LICENSE](LICENSE). A modified version served over a network must offer its source to its
users (section 13).

The patches in `sources/` change Zimbra's code, published under the GNU General Public License, version 2 only: they
stay under **GPL-2.0-only**, like the code they change. Third-party packages keep the licence of their upstream.

## Source on request

**Source of our packages, on request for three years.** The complete corresponding source of every package in our apt repository, Zimbra's packages and Fluid-NG's modules alike, including what is not yet in our public repositories, is given, in machine-readable form, to anyone who asks, for at least three years after we last distribute the package concerned and for no more than the cost of providing it: write to security@fluid-ng.com. This offer is the same on the site, in the README of the project's repository and in `SOURCE-OFFER.txt` at the root of the apt repository.

`fluid-ng-office-ds` carries ONLYOFFICE Document Server under AGPL-3.0. Its Corresponding Source is available free of charge: the publisher's source at https://github.com/ONLYOFFICE/DocumentServer (release v10.0.0), and our recipe and adapted scripts at https://github.com/fluid-ng/modules (`office-ds/`).
