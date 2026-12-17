# Product SBOM, for CVE watching

At each GA, `outils/faille/sbom-produit.py` describes everything the forge ships, component by component, each with its
exposure class. The result goes to the vulnerability-watch tool, the single tool for
detecting flaws: it matches components against flaw sources, triages, and keeps one sheet per CVE and per
component. The fix stays on the forge, in CI, with the three gates of [maintenance.md](maintenance.md). This SBOM
is batch L0 of the watch study: it closes its blind spots, the jars, the Go modules, OnlyOffice and the images.

## What it contains

| Family | Where it comes from |
|---|---|
| `tiers` | the recipes of our Zimbra/packages series, read the way `inventaire.py` reads them, with their class in `composants.json`. Only recipes with a package in the GA (by its `zname`) are included |
| `zimbra` | Zimbra itself, a single component, at the version of `zimbra-core`, with its CPE |
| `jar` | each `.jar` of each package, and those that a `.jar` or a `.war` contains (one level) |
| `go` | the modules of each Go binary, read from the binary, and the Go version (`pkg:golang/stdlib`) |
| `amont`, `js` | what the SBOM of one of our packages declares in addition: the upstream project of `fluid-ng-2fa`, htmx in the console |
| `onlyoffice` | Document Server, as the SBOM of `fluid-ng-office-ds` names it |
| `image` | the container images that the build and the tests name by their digest (`image@sha256:…`) |
| `paquet` | each `.deb` of the GA, with its SHA-256: no flaw source knows them, they carry what they ship |

**Identifying a jar**, in this order:
1. its `META-INF/maven/*/pom.properties`; a jar that carries several embeds the others, and each is a component;
2. otherwise, the Zimbra `ivy.xml` files (`--ivy`): the build copies a jar as `<name>-<rev>.jar`, and the `ivy.xml`
   gives its organization;
3. otherwise, the `jars` table of `composants.json`, maintained by hand and reviewed;
4. otherwise, if it is Zimbra's (`jars_zimbra`), it is counted with Zimbra;
5. otherwise, it enters as `pkg:generic/<name>@<version>`, is counted as "unidentified" and is never hidden.

A jar that the SBOM of its package names by its checksum is that package's own: the jar of `fluid-ng-2fa`, the extension of
`fluid-ng-convert`.

**The Go modules** are read from the binary, then compared with what the package SBOM declares (`<deb>.sbom.json`
next to the package, or the package's components in the `sbom.json` of `outils/depot/assembler.py`). An empty SBOM while
the binary carries modules is reported, like any difference; the binary is authoritative, and a module that is only declared
does not enter.

**The `source.json` of each module**, in the GA tree (`--arbre`), must give the version of the shipped package:
otherwise the tree is not the GA's, and everything stops. Each third party named by its `veille.tiers` must be in the
SBOM: one that the package SBOM omits, like the htmx the webmail embeds, is taken from `source.json` (its purl
in `tiers_modules` of `composants.json`) and recorded in `controle.json`; one that `tiers_modules` does not know
stops everything.

**The classes** are those of `composants.json`: `entree`, `sortie`, `local`, `construction`, `donnees`. A jar or
a Go module takes the class of the package that ships it. The packages that no recipe names have their class in the
`paquets` section (our modules, the packages of the Zimbra archive, the meta-packages, and the empty transition packages that keep a
module's former name while it is renamed). A transition package enters the SBOM as a package; it is listed apart in
`controle.json` (`paquets_de_transition`) and is never read as a module. If it carries a jar, a war or a Go binary, everything
stops. A family that the table does not define stops everything as well. What a package SBOM
declares as excluded (`scope: excluded`, for the build only) takes `construction`. An unknown package, or a
component without a class, stops everything, and nothing is written.

## What it does not contain, and its limits

- **Installed Ubuntu packages** (system base, runtime dependencies) are not in this SBOM:
  the per-host inventory of veille-cve covers them, through dpkg. This is stated at the top of the SBOM (`fluid-ng:exclus`) and in
  `produit.json` (`exclus`).
- **OnlyOffice Document Server is an opaque component**: its internal dependencies are not inventoried, and
  we follow it through the vendor's advisories. This is stated in `produit.json` (`limites`). If veille-cve needs it, we
  will unpack its package.
- **The jars patched by Zimbra** keep the version the build gives them (`1.5.8z4`, `2.9.1-patch-01`,
  `2.4.2-zimbra`). A flaw database that does not know this suffix may answer "undetermined"; that is the correct status,
  since Zimbra's fix may or may not cover the flaw.
- **The images** are named, not analyzed: veille-cve does not read their content.

## The files

`--sortie` receives, reproducibly (the date is `--date`, the serial number is derived from the content):

- `composants.cdx.json`: CycloneDX 1.6. The class is the `veille-cve:exposition` property of each component, the
  veille-cve convention; our properties are prefixed `fluid-ng:` (family, packages, series, identification), and
  our packages are `pkg:deb/fluid-ng/<name>@<version>?arch=…&distro=…`;
- `produit.json`: the veille-cve inventory of type `produit` (schema 1), with exactly the same purls.
  `version` is the GA number, `collecte` its date. The optional fields (`cpe`, `famille`, `paquets`,
  `series`, `sha256`) are used for matching, in particular the CPE of `pkg:generic` entries;
- `SHA256SUMS` of both;
- `controle.json`: the counts by class and by family, the unidentified jars, the check of the package
  SBOMs, and the recipes of `composants.json` missing from the SBOM, each with its reason (`hors_ga`), or
  "AUCUNE : à expliquer".

## The names, and those of the GAs up to 151

The product is `fluid-ng` (`--produit`), our properties are prefixed `fluid-ng:`, our packages are
`pkg:deb/fluid-ng/…`. The SBOMs of the GAs up to 151 included carry the former names: the product `zcs-ng`
(published in `<directory>/zcs-ng/<version>/`, its sheets `CVE-…|zcs-ng/<purl>`), the properties `zcsng:*`, the
packages `pkg:deb/zcs-ng/…`. So do the two other SBOMs of the forge: the `sbom.json` of the repository
(`outils/depot/assembler.py`: `zcs-ng-depot-<suite>`, `zcs-ng:origine`, `pkg:deb/zcs-ng/…`) and the third-party
inventory (`outils/faille/inventaire.py`: `zcs-ng-tiers`, `zcsng:recette`, `zcsng:exposition`). From the next
GA on, they say `fluid-ng-depot-<suite>`, `fluid-ng:origine`, `fluid-ng-tiers`, `fluid-ng:recette` and
`fluid-ng:exposition`.

A reader of these SBOMs reads both: `zcs-ng` and `fluid-ng` are one product, whose versions follow one
another, and `pkg:deb/zcs-ng/<p>@<v>` and `pkg:deb/fluid-ng/<p>@<v>` name the same package. Otherwise the first
SBOM under the new names would neither close nor carry on the sheets opened under the old product. On
2026-12-21 no reader depended on the old names: veille-cve (main at `2a9aadc`) read neither `pkg:deb/zcs-ng`
nor the `zcsng:` properties.

The tool writes the new names only, and does not remake the SBOM of a GA up to 151: `--produit zcs-ng` would
mix the old product with the new properties and purls. The SBOMs of those GAs stay as they were published.

## Publication

At each GA, after assembly and its checks (step 7 of the first publication, in
[fabrication.md](fabrication.md)), and at each change of `composants.json`: the tool is replayed on the same
inputs, and the same version is republished. `--publier <directory>` writes into
`<directory>/<product>/<version>/`, which veille-cve reads, through a temporary directory renamed at the end. For
veille-cve, the highest version is authoritative, and `produit.json` is authoritative over the CycloneDX: a purl difference between
the two raises the "inconsistent SBOM" alert on its side.

## With the fix CI

In both directions, according to §12 of the veille-cve specification:

- **veille-cve to CI**: one event per sheet, at each transition or worsening, by file or by
  signed webhook (`X-Veille-Signature`). The sheet is `CVE-…|fluid-ng/<purl>`: the purl, because the same name comes back
  from one family to another. `cible.version_produit` gives the GA;
- **CI to veille-cve**: its state, attached to the sheet: `EN_CONTRE_MESURE`, `EN_CORRECTION`, `EN_ESSAI`
  (verdict `ok` or `ko`), `PRET_A_SIGNER` (the third gate: the human signature), `LIVREE` (with the
  `version_produit` that carries the fix). This is the state machine of §3.1 of the study.

The CI never closes a sheet: only the SBOM of the next GA closes it, when the component is there at the
fixed version, or no longer appears.

## Running

```sh
python3 -I outils/faille/sbom-produit.py --version <n> --date <GA date> --recettes <its recipes> \
    --serie jammy=<jammy assembly> --serie noble=<noble assembly> \
    --ivy <directory of ivy.xml> --sortie <directory> [--publier <veille-cve's products directory>]
```

Offline, read-only, standard library. Packages in zstd go through `dpkg-deb`, through the
`compression.zstd` of Python 3.14, or through `zstd`.

## Tests

`outils/faille/essais/sbom-produit.py <empty directory>` runs the tool on dummy packages: a recipe, a
package of the Zimbra archive carrying jars of each kind (`pom.properties` including an embedded one, `ivy.xml`, table, a
Zimbra jar, an unknown jar, a `.war`), a module with a Go binary and its own SBOM, an image named by
digest, two faulty trees, a module rebuilt from an upstream `.deb`, and the names of the contract. 29 points, passing under
Python 3.12.3 (zstd through the `zstd` command) on 2026-12-21; the first 21 also passed under
Python 3.15, on 2026-11-19. Against the tool as it was before the last four, S7 and S18 to S21 fail; against the tool of the GA 150a, from before the family of transition packages, S22 to S24 fail (21 pass, 3 fail); against the
tool of the GA 151, from before the names of the next GA, S4, S13, S16 and S29 fail (25 pass, 4 fail); each of the
mutants found in
review (the series of the `source.json` check, the label of the shaded jar, the header bound, the framing of the
modinfo, the version that must be Go's, the length of the modinfo, the error of a varint running out of the binary) makes
at least one fail:

| Point | What must be true |
|---|---|
| S1, S2 | the tool writes its four files; CycloneDX 1.6 and `produit.json` carry the same purls, the class in `veille-cve:exposition` |
| S3 | the shipped recipe, with its class, its CPE, its package and both series |
| S4, S5 | each jar by the right route (including a shaded jar that none of its `pom.properties` names, which takes the first and says so), with the class of the package that ships it |
| S6 | the Zimbra jar counted with Zimbra, the unknown jar counted "unidentified" |
| S7, S8 | the Go modules read from the binary; the difference with the package SBOM reported, and the module declared alone not taken |
| S19 | the real buildinfo section, after three false magics (out of bounds; on the boundary but badly framed; well framed but of a version that is not Go's); a binary that ends before its flags, inside a modinfo or inside a varint yields none |
| S9 | what the package SBOM declares in addition: htmx as `js`, OnlyOffice opaque in `limites`, the image excluded as `construction` |
| S10, S11 | Zimbra at the version of `zimbra-core` with its CPE; the image of the tree as `construction` |
| S12 | the `composants.json` recipes that are missing: from the series, or not shipped, with their reason |
| S13, S14 | the exclusions stated at the top; `SHA256SUMS` correct |
| S15 | two passes, same bytes |
| S16 | `--publier` twice: `produits/fluid-ng/106/` and its three files, no leftovers |
| S17 | an unknown package stops everything, and nothing is written |
| S18 | a `source.json` third party that the package SBOM omits is taken from `source.json`, and reported for the only series where it is missing |
| S20, S21 | a `source.json` of a different version than the package, or a third party that `tiers_modules` does not know, stops everything |
| S22 | a transition package is in the SBOM as a package, in its class, listed apart in `controle.json`, neither unknown nor read as a module |
| S23 | a transition package that carries a jar stops everything, and nothing is written |
| S24 | a family that the table does not define stops everything, and nothing is written |
| S25 | a transition package that carries a Go binary stops everything, and nothing is written |
| S26 | a module rebuilt from the upstream `.deb` that another package's SBOM declares is linked to that component, in both series, and said in `controle.json` |
| S27, S28 | an upstream checksum that no package SBOM declares, or an `amont.json` of another version than the shipped package, stops everything, and nothing is written |
| S29 | the names of the contract: the product `fluid-ng` and its bom-ref, every property in `veille-cve:` or `fluid-ng:`, our packages in `pkg:deb/fluid-ng/`, and `fluid-ng-tiers` for the SBOM of `inventaire.py` |

**Test bench, on a local rehearsal of the GA 106 publication (2026-11-16)**, which is not the GA: its
assembly only carries part of it (125 packages per series), and five of our modules there are dummy packages. It
serves to measure the tool on real packages, with the GA tree (`57ba542`): 565 components, including 229 distinct
jars. Per series, 348 jar files: 214 by their `pom.properties` (including 5, shaded, assigned to the first of several; they
embed 43 others), 97 by the Zimbra `ivy.xml` files, 8 by the table, 25 from Zimbra, and 4 unidentified
(`ant-tar-patched.jar`, `json.jar`, and `sizeof-agent.jar` in two packages). The Go modules of the webmail and of EAS
match their SBOM; the webmail's htmx, which its SBOM omits, comes from its `source.json`. Two passes, same
bytes.
