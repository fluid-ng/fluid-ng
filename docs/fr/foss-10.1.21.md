# Reconstituer la FOSS 10.1.21

État au 2026-11-04. Zimbra 10.1.21 est sorti le 2026-09-24 en édition Network. Les sources FOSS
sont publiées avec retard (embargo d'environ 40 jours selon les mainteneurs de
[maldua/zimbra-foss](https://github.com/maldua/zimbra-foss/issues/51)), et pas toutes en même temps.

## Comment zm-build choisit ses sources

`build.pl --git-default-tag=10.1.21,10.1.20,…` prend, pour chacun des 54 dépôts de
`instructions/FOSS_repo_list.pl`, le premier tag de la liste qui existe. Un dépôt qui n'a pas
changé dans une version n'a pas de tag pour elle : c'est normal.

## Tags 10.1.21 publiés

zm-admin-ajax, zm-admin-console, zm-ajax, zm-build, zm-core-utils, zm-timezones, zm-web-client,
zm-zcs-lib.

Ces dépôts ont une branche `hotfix/10.1.21` (ou `release/10.1.21`), et leur tag contient les
correctifs annoncés : les XSS du client Classic (ZS-134, ZS-159, ZS-162, ZS-172), les traductions,
et le `zmcleantika` de ZBUG-4593.

## zm-mailbox : pas de tag 10.1.21

Le dernier tag est 10.1.20 (`c80d2bbf56`). Aucune branche `hotfix/10.1.2x` ni `release/10.1.2x`
n'est publique, et le tag 10.1.20 n'est pas un ancêtre de `develop` : les versions sont montées
sur des branches de release, puis les correctifs reportés sur `develop`.

**Méthode.** On prend les commits de `develop` absents de 10.1.20 (sans les fusions, du 2026-04-01
au 2026-11-04), puis on cherche leurs empreintes dans les jars 10.1.21 publiés en paquets Debian
(`zimbracommon`, `zimbrastore`, `zimbraclient`, `zimbrasoap`, ainsi que `zimbra-attrs.xml`) :
- classes nouvelles ;
- chaînes littérales absentes de 10.1.20 ;
- attributs LDAP ajoutés ;
- à défaut, noms ajoutés à une classe existante, cherchés dans le pool de constantes de cette
  classe (verdict noté `~`).

Les fichiers de test sont exclus. Outil : `outils/commits_dans_binaires.py`.

Vérification faite à la main sur un cas négatif. Le correctif Java de ZBUG-4593 (`079dde2910`,
un `try (…)`) n'a laissé aucune trace dans `FileUploadServlet.class` 10.1.21 (pas
d'`addSuppressed`) : la 10.1.21 n'a livré que la tâche `zmcleantika`, comme le disent les notes
de version.

### Commits de develop retrouvés dans les binaires 10.1.21 (27)

À reporter sur 10.1.20 pour reconstituer zm-mailbox 10.1.21. Le report effectif (§ « zm-mailbox
10.1.21 reconstitué ») en ajoute deux et en écarte un.

| Date | Verdict | Commit | Empreintes | Sujet |
|---|---|---|---|---|
| 2023-03-23 | présent~ | `abc287c525` | — | ZCS-13176: Mail recall zimlet message verfication header |
| 2025-01-08 | présent | `6f2beb5c35` | 1/1 | ZCS-13464: IllegalArgumentException in mailbox.log for zmmboxsearch |
| 2025-08-13 | présent | `d350315165` | 1/1 | ZCS-13464-1: log level debug for IllegalArgumentException |
| 2026-03-23 | présent | `3927bc34b9` | 1/1 | ZBUG-5378: IMAP copy loop issue with iPhone mail app |
| 2026-05-12 | présent~ | `d0b4e8dfc5` | — | ZBUG-4975: zimbraHideInGal - autocomplete for external GAL |
| 2026-06-08 | présent~ | `1f4a397d89` | — | ZBUG-5179: zimbraHideAliasesInGal and alias search |
| 2026-06-24 | présent~ | `cd897c379c` | — | ZBUG-5535: read receipt (MDN) In-Reply-To and References |
| 2026-06-26 | présent | `9117325e52` | 1/1 | ZCS-19481: filter to fetch orphan accounts for usage counting |
| 2026-06-30 | présent | `d7a5261fc9` | 22/22 | ZCS-19565: LDAP attributes for domain-level SAML |
| 2026-07-13 | partiel | `d243410ba2` | 1/2 | ZCS-19556: mailRecallFeature not changeable at domain/globalConfig |
| 2026-07-15 | partiel | `8949787dfa` | 31/34 | ZCS-19567: admin SOAP API to fetch and parse SAML IdP metadata |
| 2026-07-20 | présent | `b0d4b6791e` | 1/1 | ZBUG-5577: existing filters not shown in the Web UI |
| 2026-07-24 | présent | `e7e2696069` | 4/4 | ZCS-20105: zimbraSamlSpSigningKey, zimbraSamlSpSigningCertificate |
| 2026-07-31 | présent | `031d940a53` | 23/23 | ZCS-20141: SAML test attributes and callbacks |
| 2026-07-31 | présent | `8d6f7c8f14` | 3/3 | ZCS-20036: GenerateSamlTest admin SOAP API |
| 2026-08-06 | présent | `2d6c41dac8` | 34/34 | ZCS-20238: mailRecall feature branch |
| 2026-08-07 | présent | `82e42f5347` | 2/2 | ZBUG-5666: filters for orphan accounts in domain |
| 2026-08-07 | présent | `bd3b01873a` | 2/2 | ZBUG-5364: InputStream leak in ImapPartSpecifier |
| 2026-08-07 | présent~ | `8bf4442bc4` | — | **ZS-120: strengthen the password recovery code** (sécurité) |
| 2026-08-17 | présent | `ade8547af1` | 1/1 | ZCS-20392: SamlTestReset callback |
| 2026-08-17 | présent (javap) | `0634dd0f3c` | — | ZBUG-5488: delete LDAP entry only on local server |
| 2026-08-18 | partiel | `2987c60904` | 14/15 | ZCS-19946: domainInherited/domainAdminModifiable on zimbraCsrfAllowedRefererHosts |
| 2026-08-26 | partiel~ | `051c9d7827` | — | ZCS-19353: full certificate chain in S/MIME signature |
| 2026-08-27 | présent | `02491732e4` | 4/4 | ZBUG-4950: prevent self-forwarding |
| 2026-08-27 | présent | `c555045384` | 1/1 | ZCS-11319: SAML extension path on WebClientLogOffUrlRegistry |
| 2026-09-16 | partiel | `f9529dfaf6` | 3/4 | ZCS-20859: permission denied creating domain with zimbraFeatureMailRecallEnabled |
| 2026-10-30 | présent~ | `41ec8f3909` | — | **ZS-153: AuthToken.Usage.AUTH on DAV endpoints, pre-MFA tokens** (sécurité) |

« Empreintes » : empreintes fortes trouvées sur le total. « — » : seuls des noms ajoutés ont
servi.

Les attributs LDAP 10.1.21 (SAML par domaine, rappel de messages) sont dans cette liste. Un
serveur passé en 10.1.21 a déjà ces attributs dans son schéma : un zm-mailbox FOSS resté en
10.1.20 n'en aurait pas la définition.

### Déjà en 10.1.20

Ces correctifs de sécurité ont une copie sur `develop` postérieure au tag, mais leur code est déjà
dans 10.1.20 (vérifié dans les sources du tag) : ZBUG-5302 (LFI par le paramètre `fu`), ZBUG-5421,
ZBUG-5527 (délégation loginAs), ZBUG-5539 (contournement par Sieve notify), ZBUG-5144, ZBUG-5307.

ZBUG-5488 n'avait pas d'empreinte, puisque le nom utilisé existe déjà ailleurs dans la classe.
Il a été tranché au désassemblage. Dans `DeleteAccount.handle` 10.1.21, l'appel à
`Provisioning.deleteAccount` (octet 219) est précédé de `Provisioning.onLocalServer` et `ifeq`
(octets 209 et 212) :

```sh
container run --rm --volume <jars>:/w:ro docker.io/library/eclipse-temurin@sha256:bc033b57e11b773c3043babfd664e7a5ef110805548b921cbfc3e8c67a0725d6 \
    javap -c -p -cp /w/zimbrastore.jar com.zimbra.cs.service.admin.DeleteAccount
```

### Indéterminés

- 76 commits sans empreinte exploitable, surtout des traductions (PREAPPS-*) et des réglages.
  Les traductions serveur vivent dans `zimbra-common-mbox-conf-msgs`, à comparer de la même façon.
- Annoncés en 10.1.21 mais introuvables dans les dépôts publics : ZBUG-5665, ZBUG-5147,
  ZBUG-5208, ZBUG-5506, ZBUG-3416.

## zm-mailbox 10.1.21 reconstitué

[`sources/zm-mailbox/10.1.21/`](../../sources/zm-mailbox/10.1.21/) : 28 patchs (`git format-patch`)
à appliquer sur le tag 10.1.20.

```sh
git clone --depth 1 --branch 10.1.20 https://github.com/Zimbra/zm-mailbox.git
cd zm-mailbox && git am ../fluid-ng/sources/zm-mailbox/10.1.21/*.patch
git rev-parse HEAD^{tree}      # 9a908b8f37f17f1edccd842aaad91bc1fed67b27
```

**Écarts avec la liste ci-dessus** :
- en plus : `eb7784c3b7` (ZCS-20570, callback SamlTestCacheFlush ; ses empreintes étaient dans des
  tests) et `38f5ce4c04` (**ZS-166**, « Normalized mime content type », classe `MimeTypeNormalizer`) ;
  ce dernier n'est publié que sur la branche `ZCS-21506`, pas sur `develop` ;
- en moins : `3927bc34b9` (ZBUG-5378), déjà dans 10.1.20 sous sa forme suivante. Une fois les
  conflits résolus de notre côté, le commit était vide.

**Résolution des conflits** (12 commits sur 28) :
- `store/conf/attrs/zimbra-attrs.xml` : le fichier livré par le paquet 10.1.21
  (`zimbra-common-mbox-conf-attrs`, 1931 attributs), identique à `develop` à un attribut près
  (`zimbraSamlSigningAlgorithm`, ajouté le 2026-10-23) ;
- `ZAttr*.java`, `ZAttrProvisioning.java` : régénérés depuis ce fichier
  (`outils/conteneur/generer-zattr.sh`). Le résultat est identique ;
- `src/java-test/*` : version de `develop`.

**Construction** : conteneur `outils/conteneur/Containerfile` (Ubuntu 22.04 épinglée, **OpenJDK 8**
pour compiler, ant 1.10). Script : `outils/conteneur/construire-zm-mailbox.sh`
(`ant publish-local-all`, sans tests). Construction réussie en 1 min 31 s à froid, puis en 26 s.

**Vérification contre les jars 10.1.21 de Synacor** (`outils/comparer_classes.py` : champs,
méthodes et signatures, chaînes du pool, lus dans les `.class` sans JVM) :

| Jar | Classes 10.1.21 | Les nôtres | Structure différente | Chaînes différentes |
|---|---|---|---|---|
| zimbracommon | 743 | 743 | 0 | 0 |
| zimbrasoap | 2165 | 2165 | 0 | 0 |
| zimbraclient | 271 | 271 | 0 | 0 |
| zimbrastore | 4480 | 4462 | 1 | 2 |

Les écarts de zimbrastore sont tous propres à l'édition Network ou au build :
- **18 classes absentes de toute source publique** : `com.zimbra.cs.license.*` (contrôle de
  licence : ExtensionLicenseChecker, ZimbraLicense, ZimbraNetworkExtension, LicensedExtension…),
  `com.zimbra.cs.service.NetworkDocumentHandler`, `com.zimbra.cs.store.file.FileBlobStorePlus` ;
- `SaveDocument` : la version Network a `createPDF()` et trois constantes PDF, introuvables dans
  l'historique public (`git log --all -S createPDF` : rien) ;
- `GetDomainInfo` : la version FOSS a le test « checking whether it is a FOSS build or a NETWORK
  build ». Sans fichier de licence, il force `zimbraModernWebClientDisabled` à TRUE (« Since it is
  a FOSS build, switching to Classic UI »). La version Network ne l'a pas ;
- `BuildInfoGenerated` : informations de build (la référence est `10.1.21_GA_4899`, du 2026-09-16).

**Conséquence** : un serveur qui passe de ces jars Network à notre zimbrastore FOSS bascule ses
utilisateurs sur le client Classic. Le Modern UI n'existe pas en FOSS 10.x.

## Distribution complète (archive d'installation)

Zimbra ne publie pas de binaires FOSS 10.x : l'archive d'installation et les paquets Zimbra se
construisent depuis les sources. Les ~190 paquets tiers (OpenJDK, nginx, OpenLDAP, Postfix,
MariaDB…) restent publics sur `repo.zimbra.com/apt/1010`.

Recette : `outils/conteneur/construire-zcs.sh` (zm-build au tag 10.1.21, `build.pl` FOSS
DAFFODIL GA, tags 10.1.21 → 10.1.0, zm-mailbox remplacé par le nôtre via `--git-overrides`).
Conteneur amd64 (`container build --platform linux/amd64`, puis `container run --arch amd64
--rosetta`), car `zimbra-common-mbox-native-lib` contient une bibliothèque native.

Pièges rencontrés :
- sans `lsb_release`, `get_plat_tag.sh` renvoie `DEBIANUNKNOWN_64` → « Could not determine
  BUILD_ARCH » ;
- `wget`, `dpkg-dev` et `fakeroot` sont requis ;
- quand un dépôt est déjà récupéré, `build.pl` fait `git checkout <premier tag>` sans essayer les
  suivants (échec sur `ant-tar-patched`, qui n'a que 10.1.0) → `ENV_GIT_UPDATE_INCLUDE=__aucun__`.

Premier résultat (2026-11-04, Ubuntu 22.04) : `zcs-10.1.21_GA_1.UBUNTU22_64.20261104190730.tgz`
(236 Mo), 27 paquets. Il y a les 16 de la base (core, store, mta, proxy, ldap, logger, snmp,
spell, apache, dnscache, common-mbox-conf, -conf-rights, -db, -native-lib, mbox-conf,
mbox-service), les paquets de jars et de wars (common-core-jar, common-core-libs,
mbox-store-libs, mbox-war, mbox-webclient-war, mbox-admin-console-war), common-mbox-conf-attrs,
-conf-msgs, -docs, timezone-data, et imapd. Les jars de `zimbra-common-core-jar` donnent la même
comparaison que ci-dessus. `libzimbra-native.so` est en ELF x86-64.

Ubuntu 24.04 (2026-11-04) : même recette, image `outils/conteneur/Containerfile.noble` (seule la
base change). Le résultat est `zcs-10.1.21_GA_1.UBUNTU24_64.20261104211348.tgz` (236 Mo,
SHA-256 `ae5fc172…abfe9e11`) : 68 sous-constructions réussies, aucune en échec, et les mêmes 27
paquets qu'en 22.04, suffixés `UBUNTU24.64`.

Reste à faire : un essai d'installation, et les correctifs OnlyOffice ci-dessous.

## OnlyOffice : correctifs de sécurité 10.1.21 publiés le 2026-10-30, hors tag

Ce sont les deux failles OnlyOffice des notes de version (écriture de fichiers et RCE, injection
JavaScript côté serveur) :
- ZS-176, propriété des répertoires OnlyOffice : zm-onlyoffice `cd06c5875d`, zm-core-utils
  `c71311668e`, zm-build `f043281980` ;
- ZS-177, accès direct au endpoint docbuilder refusé : zm-nginx-conf `dcdfd49171`.

À reprendre en plus des tags. ZS-176 concernait aussi le paquet `zimbra-onlyoffice` de ce dépôt,
dont le `postinst` rendait tout l'arbre à zimbra : un utilisateur zimbra compromis pouvait modifier
des scripts que root exécute. C'est corrigé dans `10.0.0.169-zcsng4`, avec les mêmes exceptions
que l'amont : `App_Data/cache` et `bin/process_id.json`. Ces deux chemins sont les seuls
qu'OnlyOffice écrit en marche, relevé fait sur un hôte en service. `local.json` passe en
root:zimbra 0640, `postinst` ne suit aucun lien symbolique, et `verifier.py` refuse désormais un
`chown -R zimbra` de l'arbre. Pour ZS-177, `docbuilderEnable` était déjà à `false`. Le relais TLS,
par où passent le proxy comme mailboxd, refuse en plus `/docbuilder` (403, casse ignorée, URI
décodée). zcsng2 avait le même correctif, mais il rendait illisible pour
docservice la configuration amont, qui est en 0640 : docservice s'arrêtait au démarrage sur
« default.json cannot be read … EACCES ». zcsng3 donne le groupe zimbra, en lecture seule, à
ce que l'amont ne rend pas lisible par tous. `essai-conteneur.sh` (dpkg, propriété, lecture
par zimbra, démarrage de docservice jusqu'au healthcheck) prend zcsng2 en défaut. zcsng3, à son tour, laissait
dans `documentserver-generate-allfonts.sh`, `-flush-cache.sh` et `-pluginsmanager.sh` les
`chown zimbra` hérités de zcsplus (où ils visaient `ds`). Lancé en root avec `LD_LIBRARY_PATH`
sur `server/FileConverter/bin`, le premier rendait ce répertoire à zimbra : zimbra pouvait y
remplacer une bibliothèque chargée par root au passage suivant. zcsng4 retire ces `chown`,
réserve les trois scripts à root et rend leurs sorties lisibles par tous. `verifier.py` refuse
désormais tout `chown zimbra` dans `bin/`, et l'essai en conteneur lance la génération des
polices avant de contrôler la propriété.

## Composants tiers

OpenJDK 17.0.19 (`zimbra-openjdk 17.0.19-1zimbra8.8b1`) et nginx (`zimbra-nginx
1.24.0-1zimbra8.8b8`) sont publiés dans le dépôt public `repo.zimbra.com/apt/1010` : rien à
reconstruire.

## Reproduire

```sh
# clones sans arbres, toutes branches et tags
sh outils/cloner.sh zm-mailbox           # puis les autres dépôts
# correctifs d'une version, par identifiant ou mot-clé de sécurité
python3 -I outils/chercher_commits.py <clones> 10.1.21 <identifiants> 2026-03-01
# commits de develop présents dans des binaires
python3 -I outils/commits_dans_binaires.py <clone zm-mailbox> 10.1.20 origin/develop 2026-04-01 2026-11-04 \
    <arbre zm-mailbox au tag 10.1.20> <zimbra-attrs.xml> zimbracommon.jar zimbrastore.jar zimbraclient.jar zimbrasoap.jar
```
