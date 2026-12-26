# Fabrication de Fluid-NG

Document de conception, 2026-11-07. Il décrit comment on construit, essaie et livre la distribution, de
l'archive à la VM d'essai. La maintenance (veille, correctifs, montées de version) est dans
[maintenance.md](../maintenance.md), l'installation dans [installeur.md](installeur.md).

## Principe : tout chez nous

Décision du mainteneur, le 2026-11-07 : tout se construit et se gère chez nous (dépôts, pipeline de construction de tous les paquets), pour ne dépendre d'aucun fournisseur amont.

Carbonio, l'autre fork de Zimbra, procède ainsi : ses paquets tiers sont décrits dans `zextras/carbonio-thirds`, et
construits par son propre outil (`yap`), pour son propre dépôt. Nous faisons de même :

- **Toute entrée vient de chez nous.** Les sources, le cache Java, les paquets tiers et la clé de signature sont
  servis par nos miroirs. Les adresses de Zimbra n'apparaissent qu'à l'étape d'importation.
- **L'amont est une importation.** On synchronise nos miroirs tant que l'amont publie, et chaque synchronisation se
  relit comme une contribution externe. Une construction ne va jamais chercher quoi que ce soit chez Zimbra.
- **La source de vérité est notre branche.** Les séries de `sources/<dépôt>/<version>/` décrivent notre écart à un
  tag de l'amont. Le jour où l'on ne suit plus, la branche `fluid-ng/<version>` de nos miroirs continue seule.
- **Une construction le prouve.** Le conteneur de construction tourne sans réseau, avec nos miroirs montés en
  lecture seule. Si une entrée manque, la construction échoue au lieu d'aller la chercher ailleurs.

## Ce que la fabrication prend aujourd'hui chez Zimbra

Relevé le 2026-11-07 dans notre `zm-build` et dans le dépôt apt de Zimbra.

| Entrée | Où, aujourd'hui | Sert à | Pour ne plus en dépendre |
|---|---|---|---|
| Sources de la cinquantaine de dépôts `zm-*` | `github.com/Zimbra` (`instructions/FOSS_remote_list.pl`) | la construction | miroirs git chez nous, branches `fluid-ng/<version>` |
| Jars d'amorçage, puis le cache Ivy | `files.zimbra.com/repository` (`build.pl` l. 320-325), Maven Central | la construction Java | cache figé d'une construction réussie, servi au conteneur sans réseau |
| Paquets tiers : OpenSSL, OpenJDK, nginx, OpenLDAP, Postfix, MariaDB… | `repo.zimbra.com/apt/{87,1000,1010,onlyoffice-1010}` (`utilfunc.sh` l. 2105) | l'installation | miroir des `.deb` et de leurs sources, dépôt apt à nous ; patch 0005 de zm-build (« Dépôt apt ») |
| Clé du dépôt apt | `keyserver.ubuntu.com`, clé `9BE6ED79` | `install.sh` | notre clé, livrée dans l'archive (patch 0005) |
| Document Server | ONLYOFFICE, épinglé par SHA-256 (`paquets/zimbra-onlyoffice/amont.json`, `paquets/fluid-ng-office-ds/amont.json`) | `zimbra-onlyoffice`, `fluid-ng-office-ds` | miroir des artefacts épinglés |
| Vérification des mises à jour | `www.zimbra.com/aus` (`zimbraVersionCheckURL`) | l'exécution | coupée par l'installeur (essai S7) |
| Recettes des paquets tiers | `github.com/Zimbra/packages`, `zimbra-package-stub`, `nginx` (fork) | leur construction | miroirs git, puis nos branches |
| Sources des paquets tiers | chez leurs auteurs : CPAN, GitHub, Apache, nginx.org… (171 Makefiles) | leur construction | tarballs épinglés par SHA-256, servis par nos miroirs |
| OpenJDK 17.0.19 | `files.zimbra.com/downloads/openjdk/`, binaire construit chez Zimbra | `zimbra-openjdk` | miroir épinglé, puis un JDK dont la source est publiée (Temurin) |
| Base ClamAV | `files.zimbra.com/downloads/clamav-database/` | `zimbra-clamav-db` | miroir épinglé ; `freshclam` la met à jour ensuite |
| Résolveur Ivy | Maven Central, Nexus de Zimbra, `files.zimbra.com/repository` (`zm-zcs/ivysettings.xml`) | la construction Java | cache figé ; `files.zimbra.com` refuse le listage, seul le cache d'une construction réussie est complet |

Relevé du 2026-11-07 dans `packages` (`dfd1fed9`) : **aucune recette ne vérifie l'empreinte de ce qu'elle
télécharge**, plusieurs passent en `http://` simple, et `openjdk-cacerts` prend `certdata.txt` sur la pointe de
mozilla-central, ce qui ne se rejoue pas à l'identique. Nos recettes épingleront chaque source. Pour
`openjdk-cacerts`, notre patch 0005 prend le `certdata.txt` d'une version publiée de NSS (aujourd'hui 3.132,
désignée par son changeset). La copie que la recette garde dans son répertoire date de 2021 et n'est pas reprise :
elle remettrait des autorités retirées depuis. Changer de magasin, c'est changer `NSS_CERTDATA_VERSION`,
`NSS_CERTDATA_NODE` et `NSS_CERTDATA_DATE` dans `versions.def` (patch 0008), et l'épingle dans `fichiers.json`, à
chaque version de NSS qui touche aux autorités. Le patch 0006 ne
garde que les racines de confiance pour les serveurs TLS (`CKA_TRUST_SERVER_AUTH`), comme le `ca-certificates`
d'Ubuntu : la recette de Zimbra prenait aussi les racines réservées au courrier (S/MIME), soit 49 des 169 racines
de NSS 3.132, dont de vieilles racines encore répandues comme DigiCert Global Root CA. Java a ainsi la même
confiance que le reste du système. Une connexion sortante vers un serveur dont la chaîne finit sur une racine
retirée échoue en Java comme elle échoue avec curl.

Le patch 0008 donne ce même magasin à `zimbra-curl`. Sa recette lançait `make ca-bundle`, qui télécharge le
`certdata.txt` du jour chez Mozilla pendant la construction, et échoue sans `LWP` ni réseau. Le
`ca-bundle.crt` sort maintenant de `mk-ca-bundle.pl -n` sur la source épinglée : 118 racines, autant que le cacerts
de Java, datées par le changeset de NSS, si bien que deux constructions donnent le même fichier. Le même patch
déclare les trois bases de `clamav-db` (`bytecode.cvd`, `daily.cvd`, `main.cvd`), que la recette copiait sans
les avoir déclarées.

Le patch 0009 applique à `zimbra-aspell` le correctif de Debian pour CVE-2019-25051 (dépassement dans
`objstack`), pris à `debian/aspell` sur salsa.debian.org (commit `ccf52d3d`, Debian 0.60.8-3 ; amont `0718b375`,
publié dans aspell 0.60.8.1), de la même façon que Debian : `patches/` puis `debian/patches/series`.

Les patchs 0010 à 0019 sont les premières montées de version de même branche tirées de l'inventaire des CVE
(`docs/inventaire-tiers.md`, branche `inventaire-tiers`) : OpenSSL 3.5.1 → 3.5.9, ClamAV 1.4.3 → 1.4.6, Unbound
1.17.1 → 1.26.2, libevent 2.1.12 → 2.1.13, memcached 1.6.21 → 1.6.45, libpng 1.6.23 → 1.6.59, ZeroMQ 4.1.4 → 4.1.7,
OpenJDK 17.0.19 → 17.0.21 (0017), Jetty 9.4.57 → 9.4.58, net-snmp 5.8 → 5.9.5.2 (soname 35 → 45, seul le paquet
lui-même le lie). Pour le JDK, files.zimbra.com n'a pas de 17.0.21 : le 0017 prend la construction portable
d'Amazon Corretto 17.0.21.0.11, qui ajoute à 17.0.21+9 les deux correctifs hors cycle d'octobre 2026 (blocage des
intermédiaires eMudhra compromis, JDK-8395142 et JDK-8395690), que Temurin 17.0.21+9 n'a pas. Changer d'éditeur,
c'est changer `JDK_VERSION`, `JDK_ARCHIVE`, `JDK_ARCHIVE_ROOT` et `JDK_URL` dans `versions.def`.

Le patch 0020 ouvre les montées qui demandent de revoir la recette : curl 7.49.1 (2016, 109 CVE connues) → 8.23.0.
libcurl garde son soname (`libcurl.so.4`). La recette coupe nommément les bibliothèques optionnelles que configure
irait chercher sur la machine de construction (libidn2, libpsl, nghttp2, brotli, zstd), pour garder les fonctions
du paquet 7.49.1. Nos deux patchs de `mk-ca-bundle.pl` tombent (la 8.x fait de même d'elle-même), remplacés par
`mk-ca-bundle-date.patch` : la 8.x écarte les racines expirées au jour de la construction, le patch les juge à la
date des données NSS, pour que deux constructions donnent le même bundle. L'étude est dans `docs/inventaire-tiers.md`,
« Famille 2 ». Le patch 0029 la construit sans GSS-API : curl ne sait plus utiliser Heimdal depuis novembre 2025,
et son configure s'arrêtait faute de `gssapi/gssapi_generic.h`. C'est une fonction en moins par rapport au paquet
7.49.1 : plus d'authentification Negotiate ni Kerberos (HTTP, FTP, SOCKS5, SASL), que rien dans Zimbra ne demande
à curl ni à libcurl.

Les patchs 0021 et 0022 vont ensemble : libxml2 2.9.4 → 2.15.4 (les branches 2.13 et 2.14 sont closes) change de
soname (`libxml2.so.2` → `libxml2.so.16`), et PHP 8.3.0 ne se construit pas avec libxml2 ≥ 2.13 (php-src GH-14563),
d'où PHP 8.3.36. libxml2 et ses dépendants (clamav, cyrus-sasl, php) se publient ensemble. Si httpd et PHP sont
retirés au profit du correcteur en Go, le 0022 tombe.

Le patch 0023 passe Postfix 3.6.14 → 3.10.14 : seules les branches 3.8 à 3.11 reçoivent les correctifs de 2026
(« large SMTP inputs », TLSA, contrebande SMTP). Les 157 paramètres que pose zmconfigd existent en 3.10 ; un
`postfix reload` (redémarrage par `zmmtactl`) est obligatoire après la mise à jour. Le patch 0024 passe OpenLDAP
2.5.17 → 2.5.20, dernière de la branche 2.5, soname inchangé ; son fichier shlibs nommait encore les
bibliothèques 2.4, si bien que postfix, opendkim et perl-net-ldapapi ne dépendaient pas de zimbra-openldap-lib :
c'est corrigé.

Le patch 0025 : la recette construit MariaDB 10.1.25 avec `-fno-lifetime-dse` et sans LTO.

Le patch 0026 rétroporte dans nginx 1.24.0 les correctifs amont des quatre CVE que la configuration de Zimbra
rend atteignables, sur 23 qui touchent cette version (tri dans `docs/inventaire-tiers.md`) : CVE-2023-44487
(HTTP/2 rapid reset), CVE-2026-97629 (clé de tickets TLS non initialisée), CVE-2026-1642 (injection avant la
poignée de main TLS vers l'amont), CVE-2025-23419 (reprise TLS 1.3 entre noms). Chaque patch reprend le commit de
github.com/nginx/nginx, cité en en-tête DEP-3. La recette passe ensuite à nginx 1.30.6 (patchs 0066 à 0069 de
packages, 0010 et 0011 de zm-nginx-conf, 0015 de zm-build) : le 0066 retire de la recette les quatre rétroportages,
que la 1.30.6 contient, et `docs/nginx-1.30.md` dit le reste.
Chaque source est publiée depuis plus de 8 jours, vérifiée par la signature de l'amont (ou, faute de signature,
par deux canaux : memcached contre le dist-git de Fedora, libpng et ZeroMQ contre leur tag signé) et épinglée dans
`fichiers.json`. Les sonames ne changent pas. `clamav-db` garde ses bases 1.4.3
(`CLAMAV_DB_VERSION`) : files.zimbra.com n'en publie pas pour les versions suivantes.

Le patch 0030 donne à ClamAV la chaîne Rust qu'il demande depuis la 1.0. La recette de Zimbra l'installait par
rustup (`install_rust_toolchain.sh`, dans la cible `all`), que la chaîne n'appelle pas, et son `control` ne la nommait
pas. Les crates sont dans l'archive (`.cargo/vendor`) et cargo construit hors ligne (`--offline`,
`CARGO_NET_OFFLINE`, `CARGO_HOME` dans `debian/`). En 1.4.6, `image` 0.25.9 et `zune-jpeg` 0.5.8 demandent rustc
1.85 et 1.87 (1.73 en 1.4.3), alors que `rustc` et `cargo` d'Ubuntu sont en 1.75 en jammy comme en noble : la
recette prend `rustc-1.89` et `cargo-1.89`, publiés le 2026-04-09 dans les deux suites, que l'image de construction
contient (`EN_COURS` de `Containerfile.tiers`). `dh_clean` efface tous les `*.orig`, dont les 193 `Cargo.toml.orig`
que cargo vérifie dans les crates : la recette les garde (`-XCargo.toml.orig`). rustc demande plus d'1 Go de mémoire
pour la crate `rav1e`.

Le patch 0031 : la recette de MariaDB construit avec `WITH_SSL=bundled`. `lib/mysql` ne porte aucune copie d'OpenSSL 1.0.2.
mysqld et libmysqlclient ne lient aucune libssl, n'exportent aucun symbole SSL, et ne cherchent que dans `lib`.
Zimbra ne demande jamais TLS à MariaDB.

Le patch 0032 passe MIME-tools 5.507 → 5.522 (2026-10-27) : amavis passe tout courrier reçu dans `MIME::Parser`,
et la 5.522 corrige neuf CVE qui touchent la 5.507 (analyse ambiguë des paramètres, épuisement de mémoire et de
processeur). Les essais de la 5.522 demandent Test::Deep (`libtest-deep-perl`, ajouté à `EN_COURS` de
`Containerfile.tiers`), et le patch Debian sur la version de MIME::QuotedPrint, repris par l'amont, sort de la
série. L'étude est dans `docs/inventaire-tiers.md`, « Famille 4 ».

Le patch 0033 passe ensemble Compress-Raw-Zlib (2.103), Compress-Raw-Bzip2 et IO-Compress (2.093) en 2.225 : la
2.225 d'IO-Compress demande les deux autres à la même version. Compress-Raw-Zlib se construit maintenant sur la zlib
du système (`BUILD_ZLIB = False`), corrigée par Ubuntu, comme Debian le fait, et non plus sur sa copie de zlib
(1.2.12 en 2.103), qu'amavis atteignait en décompressant les pièces gzip et zip. Le paquet dépend de `zlib1g` par
son nom. Compress-Raw-Bzip2 garde sa bzip2 1.0.8, la même que celle d'Ubuntu.

Le patch 0034 répare la construction de Postfix 3.10 (0023), validée à la lecture seule. Le makedefs de la 3.10
évalue CCARGS pour sonder le `bool` de C23, et les retours à la ligne entre apostrophes de la recette en faisaient des
arguments commençant par une espace (« Please specify CC=... or CCARGS=... option to disable C23 bool ») : CCARGS et
AUXLIBS passent par des variables make, sur une ligne. `dict_mysql` appelait `mysql_real_escape_string_quote()`, que
MariaDB 10.1 n'a pas et que ses en-têtes ne permettaient pas d'écarter (ni `MARIADB_VERSION_ID`) : un patch revient à
`mysql_real_escape_string()`, comme la 3.6. Enfin, la recette copiait la libmysqlclient dans `zimbra-postfix`, et
dpkg refusait le paquet à côté de `zimbra-mariadb-lib` : il n'en livre plus, et en dépend.
Dans `override_dh_auto_install` de la recette, `cd …/debian/tmp…/sbin` est seul sur sa ligne : les `rm -f` et
`ln -s sendmail mailq|newaliases` qui suivent s'exécutent dans le répertoire de construction, sans effet sur le
paquet. Rien n'y manque pour autant : `conf/postfix-files` déclare `mailq` et `newaliases` comme liens vers
`sendmail`, que `postfix-install` crée, et le paquet 3.10.14 les porte comme le 3.6.14 du dépôt 1010. Essayé :
`newaliases` et `sendmail -bi` construisent la table d'alias, `mailq` passe par `postqueue`. Pas de patch.

Les patchs 0035 à 0040 corrigent ce que nos paquets déclarent des bibliothèques qu'ils chargent (étude :
`docs/dependances-tiers.md`).
- **0035** donne au shlibs de zimbra-openssl-lib le soname 3. Sans lui, dpkg-shlibdeps retombait sur le libssl3
  d'Ubuntu, et un `apt-get install zimbra-curl` partiel gardait une zimbra-openssl-lib trop ancienne
  (`version 'OPENSSL_3.2.0' not found`).
- **0036** fait dépendre perl-berkeleydb de zimbra-bdb-lib.
- **0037 à 0039** remettent les sonames de clamav, d'unbound, de libevent et d'aspell.
- **0040** sort les modules de slapd du shlibs d'openldap, et remet liblmdb en liens.

Un shlibs corrigé ne change le Depends d'un consommateur qu'à sa reconstruction : les 18 recettes qui lient OpenSSL
suivront dans la passe complète.

Le patch 0041 fait installer HTML::Tagset (`libhtml-tagset-perl`) pour la construction de HTML-Parser sur Ubuntu,
comme la recette le fait sur RHEL : trois essais le chargent (`t/linkextor-base.t`, `t/linkextor-rel.t`,
`t/tokeparser.t`). Il est retiré après la construction, et le paquet produit ne change pas.

Le patch 0042 donne à cluebringer (policyd) une source épinglée. Sa recette clonait policyd et son sous-module
awitpt à chaque construction, sur gitlab.devlabs.linuxassist.net : l'amont est archivé, l'adresse ne sert plus le
projet. La source est maintenant le paquet source de Zimbra pour cette version, pris dans son dépôt 1010 signé.
C'est un paquet natif, sans `.orig` : la chaîne ne le prendrait pas d'elle-même, il est donc épinglé dans
`fichiers.json`. Le fichier de 22.04 sert aux deux suites, celui de 24.04 n'en diffère que par `debian/changelog`.

Son arbre est celui que montait la recette, comparé blob pour blob aux arbres git :
- de policyd, au commit `CLUEBRINGER_GIT` ;
- d'awitpt, la bibliothèque Perl que policyd charge, à la tête de sa branche v0.0.x. C'est celle que prenait
  `update-git-modules`, et non le commit que policyd note pour le sous-module.

Ses `debian/` et `rpm/` sont ceux de la recette, que la construction remet. `make getsrc` prend le fichier sur notre
miroir des fichiers épinglés, jamais à l'ancienne adresse.

Les patchs 0043 et 0044 sautent les essais qui demandent ce que la construction n'a pas, et seulement eux :
- Mail-DKIM : le DNS, dans `t/policy.t` et `t/public_key.t`. Ces essais tournent si `DNS_TESTS` est posé, la
  variable que lit déjà `t/policy.t` ;
- TermReadKey : un terminal. L'essai compte sept essais sautés, comme dans la 2.38.

`debian/rules` dit pourquoi, dans les deux recettes.

Le patch 0045 prend les règles de SpamAssassin publiées avec la 4.0.1 (`Mail-SpamAssassin-rules-4.0.1.r1916528.tgz`,
sur archive.apache.org, signées par la clé qu'emploie `sa-update`). La recette allait chercher les règles du jour
par `sa-update` à chaque construction. Elle les dépose maintenant où `sa-update` les mettait, et les vérifie par
`spamassassin --lint`, comme lui. `zimbra-spamassassin-rules` porte donc les règles de la version, et un serveur
les met à jour ensuite par `sa-update` (`zmsaupdate`).

Le patch 0046 retire de SOAP-Lite l'essai `t/Issues/rt88915.t` sur Ubuntu, comme la recette le fait déjà pour les
rpm (`build_rpm`). Cet essai charge Test::Warn, qu'aucune recette ne fournit : il mourait à la compilation, et
l'empaquetage avec lui. Les 54 autres fichiers d'essais tournent, soit 871 essais, dans les deux suites.

Les patchs 0047 à 0049 appliquent les recommandations des études (`inventaire-tiers.md`, `rrdtool.md`) que le mainteneur a
validées :
- **0047** sort amavis-logwatch, postfix-logwatch et prepflog de `build-order` et des Depends de
  zimbra-core-components. Rien ne les appelait. Leurs recettes restent.
- **0048** compile Berkeley DB avec `-fno-strict-aliasing`, comme Fedora, par prudence : elle est sur le chemin du
  courrier (DB_File, bases Bayes et TxRep de SpamAssassin), compilée avec `-flto`. Aucun défaut n'est connu.
- **0049** monte rrdtool en 1.11.0, sans les fonctions de graphique (« voie 1 » de `rrdtool.md`). Zimbra
  n'appelle que `create`, `update`, `info` et `fetch`. librrd ne demande plus que la glib d'Ubuntu, que l'image de
  la chaîne installe (`libglib2.0-dev`). Le soname passe de `librrd.so.2` à `librrd.so.8`, et `librrd_th` disparaît.
  La source n'est publiée que sur GitHub, sans signature : elle est épinglée dans `fichiers.json`. libart, libpng et
  freetype, que seul le graphique de rrdtool demandait, sortent de `build-order`.

Les patchs 0050 à 0055 font l'étape 2 de la famille 4 (`inventaire-tiers.md`). Chaque version est la dernière publiée
depuis au moins 8 jours, et sa source est vérifiée contre le `CHECKSUMS` de son auteur, signé par PAUSE, et contre
MetaCPAN :
- **0050** : DBI 1.656 (2026-10-18), publiée par HMBRAND, en `.tgz`.
- **0051** : HTML-Parser 3.86 (2026-09-19), publiée par OALDERS. Deux de ses essais chargent maintenant URI et
  HTTP::Headers, que la 3.71 sautait. zimbra-perl-uri et zimbra-perl-http-message viennent après dans `build-order` :
  la construction installe donc `liburi-perl` et `libhttp-message-perl` d'Ubuntu, comme HTML::Tagset (0041). Le paquet
  ne change pas.
- **0052** : Net-DNS 1.57 (2026-09-01). Mail-SPF, Net-DNS-Resolver-Programmable et SpamAssassin, qui viennent après dans
  `build-order`, sont reconstruits dessus.
- **0053** : une recette nouvelle, `perl-crypt-sysrandom` (Crypt-SysRandom 0.007, 2025-02-05), placée avant
  `perl-crypt-saltedhash` dans `build-order`, qui passe à 187 recettes. C'est du Perl pur, et ses dépendances sont
  dans la Perl elle-même. La 0.008 a moins de 8 jours, et Ubuntu ne l'empaquette qu'à partir de la 25.10.
- **0054** : Crypt-SaltedHash 0.12 (2026-05-23), publiée par RRWO, qui demande Crypt::SysRandom. Son auteur marque le
  module comme déprécié.
- **0055** : Mozilla-CA 20261020, publiée par LWP. Elle suit l'autorité de Mozilla, sans retrait à la main (voir
  `inventaire-tiers.md`, « Mise au point du 2026-11-09 »). La 20261105 a moins de 8 jours.

Le patch 0056 retire `libclamav_rust.a` de zimbra-clamav-lib. C'est l'archive statique de la partie Rust de ClamAV :
la construction la lie dans `libclamav.so`, et rien ne la lit à l'exécution. Elle était entrée dans le paquet avec
la montée de Zimbra en 1.4.3. Aucune autre recette ne se construit avec les fichiers de ClamAV, et aucun paquet ne la
contient plus, dans les deux suites.

Les patchs 0057 à 0060 retirent httpd et PHP, que seul le correcteur de Classic employait. Il est maintenant le
module `fluid-ng-spell` (`docs/fluid-ng-spell.md`) :
- **0057** monte aspell en 0.60.8.3 (2026-10-28, signée par son mainteneur, Kevin Atkinson). Elle corrige
  CVE-2026-75818, CVE-2026-75819, CVE-2026-75820 et CVE-2026-103658, comme le dit son ChangeLog. Le correctif de
  CVE-2019-25051 que le 0009 prenait chez Debian est dans aspell depuis la 0.60.8.1 : le 0057 le retire. libaspell et
  libpspell gardent leur soname, 15. Les dictionnaires n'ont pas à être reconstruits : leurs listes compilées
  (`.rws`) sont identiques octet pour octet, faites par la 0.60.8 ou par la 0.60.8.3. Essai en jammy : 18 fichiers
  pour l'anglais, 4 pour le français et celui d'aspell-zimbra. Avec les dictionnaires faits par la 0.60.8, la 0.60.8.3
  trouve les mêmes fautes et propose les mêmes mots.
- **0058** fait de zimbra-spell-components 2.0.24 le méta des dictionnaires : il garde les 23 `zimbra-aspell-*`,
  `zimbra-aspell-zimbra` et `zimbra-spell-base`, et perd `zimbra-httpd` et `zimbra-php`. `fluid-ng-spell` dépend de lui.
  apr, apr-util, httpd, php, apache-components et apache-base sortent de `build-order` (181 recettes). Leurs recettes
  restent. zimbra-spell et zimbra-apache, eux, viennent de zm-build : son patch 0010 les sort de l'archive, et une
  mise à jour les purge (`docs/installeur.md`, « Modules »). Son 0012, avec zm-core-utils 0007, retire de
  `zimbra-core` leurs scripts de contrôle, `zmspellctl` et `zmapachectl` (GA.8, `docs/fluid-ng-spell.md`). Son 0013
  purge aussi les bibliothèques apr de Zimbra, garde zimbra-spell-components 2.0.24, et remet à install un paquet
  dont dpkg refuse la purge (GA.8, `docs/installeur.md`).
- **0059** : zimbra-spell-components 2.0.24 demande `zimbra-aspell-am`, `-sw`, `-zu`, `-af`, `-mg`, `-tn`, `-rw` et
  `-ny` à la version que construisent leurs recettes. Celles-ci prennent l'itération par défaut du stub
  (`VERSION-ITERATIONZAPPEND`), soit `1zimbra8.7b1`. Les autres dictionnaires et `zimbra-aspell-zimbra` ne changent
  pas. Contrôlé sur les paquets d'une passe du poste, en jammy et en noble, les 23 dictionnaires, spell-base et
  spell-components : toutes les dépendances `zimbra-*` de spell-components sont satisfaites, ce qui n'était pas le
  cas des huit avant 0059. L'arbre des recettes est `10a0d43cdac539efd470c38bc3d6a5d87d94986e`.
- **0060** : zimbra-spell-components demande aussi `zimbra-aspell (>= 0.60.8.3-1zimbra8.7b1ZAPPEND)`, qui amène
  `zimbra-aspell-lib` à la même version, et `zimbra-aspell-ca (>= 2.1.5.1-1zimbra8.7b1ZAPPEND)`. Sans ces bornes,
  un serveur qui avait l'aspell 0.60.8 de Zimbra et son `zimbra-aspell-ca` les gardait : rien ne demandait les
  nôtres, et la 0.60.8.3 du 0057 n'arrivait pas (VM GA.6 → GA.7, 2026-11-09). Son itération passe à
  `1zimbra8.8b2` : à version égale, le paquet aux nouvelles dépendances ne remplacerait jamais celui qui est
  installé. L'arbre des recettes est `5caee58c53415d314c6a4c4837d75cba95be216b`.

Le patch 0080 (GA 105) monte rsync de 3.4.1 en 3.5.2, publiée le 2026-11-03. C'est une mise à jour de sécurité : les
versions 3.4.2 à 3.5.2 corrigent les avis publiés contre la 3.4.1. Zimbra se sert de rsync comme client (`zmrcd`,
entre serveurs, par ssh), jamais comme démon.
- La source est épinglée dans `fichiers.json`, avec sa signature : la sous-clé de Zen Dodd, que `rsync.samba.org` donne
  pour les publications depuis la 3.5.1.
- Le `configure` de la 3.5 s'arrête sans libidn2. La recette passe donc `--disable-idn`, et garde ainsi ce que faisait
  la 3.4.1, qui n'avait pas l'IDN.
- Aucune recette ne se construit avec rsync. zimbra-core-components le demande toujours en `>= 3.4.1`, et la mise à
  jour de l'installeur monte le paquet comme tout paquet en retard sur le dépôt.
- Le protocole passe à 33 et se négocie avec les versions d'avant.
- Essai dans l'image de la chaîne, en jammy et en noble : la construction réelle, les champs du paquet, les liens
  dynamiques, puis des transferts locaux et par un canal, face à la 3.5.2 et au rsync 3.2.7 d'Ubuntu, tous
  identiques.
- L'arbre des recettes est `150bbe7d532c46f4881f4cbbfef67d342181d8eb`.

Le patch 0081 (GA 105) sort Erlang et RabbitMQ de `build-order`. Ils ne servaient qu'au `zimbra-onlyoffice` de
Zimbra, un paquet optionnel d'`install.sh` pris dans son dépôt `onlyoffice-1010`, que nous ne livrons pas. L'édition de
documents passe par `fluid-ng-office-ds`, qui ne demande ni l'un ni l'autre.
- Aucun paquet des recettes, de l'index 1010 de Zimbra ni de l'archive GA ne dépend d'eux. Seul
  `zimbra-rabbitmq-server` dépend de `zimbra-erlang`.
- La chaîne ne les construit plus, et le dépôt ne les porte plus. Leurs recettes restent.
- Un serveur zcsplus qui les a les perd à la migration, avec notre `zimbra-onlyoffice`, sauf si un autre paquet en
  dépend : voir `migration-zcsplus.md`. Ailleurs, un serveur qui les a les garde.
- L'arbre des recettes est `b539237d8feb41ff76efd4d4f615cd06331d6b0d`.

Les patchs 0082 à 0103 (GA 106) sont l'entretien des modules Perl : ils montent les recettes qui avaient des avis
CPANSA (`inventaire-tiers.md`, « Famille 4 »). Un patch par recette, dans l'ordre des dépendances. Chaque montée prend
la dernière version publiée depuis au moins 8 jours, pas seulement la première qui corrige.

| Patch | Recette | Version |
|---|---|---|
| 0082 | perl-archive-zip | 1.53 → 1.68 |
| 0083 | perl-convert-asn1 | 0.27 → 0.34 |
| 0084 | perl-data-uuid | 1.221 → 1.227 |
| 0085 | perl-net-cidr | 0.18 → 0.27 |
| 0086 | perl-net-cidr-lite | 0.21 → 0.24 |
| 0087 | perl-socket | 2.020 → 2.043 |
| 0088 | perl-dbd-sqlite | 1.48 → 1.78 (SQLite embarquée 3.51.1) |
| 0089 | perl-crypt-openssl-bignum | nouvelle, 0.09, exigée par RSA 0.41 |
| 0090 | perl-crypt-openssl-rsa | 0.33 → 0.41 |
| 0091 | perl-config-inifiles | 2.86 → 3.003000 |
| 0092 | perl-http-date | 6.02 → 6.08 |
| 0093 | perl-mime-base32 | nouvelle, 1.303, exigée par URI 5.40 |
| 0094 | perl-uri | 1.69 → 5.40 |
| 0095 | perl-clone | nouvelle, 0.51, exigée par HTTP-Message 7.04 |
| 0096 | perl-try-tiny | nouvelle, 0.32, exigée par libwww-perl 6.83 |
| 0097 | perl-http-message | 6.11 → 7.04, exigée par libwww-perl 6.83 |
| 0098 | perl-net-http | 6.09 → 6.24, exigée par libwww-perl 6.83 |
| 0099 | perl-http-daemon | 6.01 → 6.17 |
| 0100 | perl-libwww | 6.13 → 6.83 |
| 0101 | perl-file-sharedir | nouvelle, 1.118, exigée par XML-Parser 2.59 |
| 0102 | perl-xml-parser | 2.44 → 2.59 |
| 0103 | perl-date-manip | 6.90 → 7.00, avec deux correctifs de CPANSA |

- Les 22 sources sont épinglées dans `fichiers.json`, avec leur date et leur licence. Leur SHA-256 est celui du fichier
  CHECKSUMS de leur auteur sur CPAN, signé par la clé PAUSE, et celui de MetaCPAN. Pour six d'entre elles, ce
  CHECKSUMS est signé par une ancienne sous-clé PAUSE, expirée depuis, mais valide le jour de la signature ;
  l'épingle le dit.
- Chaque recette neuve est exigée par une montée corrective : aucune version qui corrige ne s'en passe. Deux recettes
  remontent dans `build-order` sans changer de version : perl-timedate avant perl-http-date, perl-class-inspector
  avant perl-file-sharedir.
- L'image de la chaîne gagne deux outils de construction (commit à part sur `Containerfile.tiers`) :
  Module::Build::Tiny pour HTTP-Daemon 6.17, File::ShareDir::Install pour XML-Parser 2.59. Les outils qui ne servent
  qu'aux tests restent dehors : URI, Clone, HTTP-Message, HTTP-Daemon et libwww-perl écartent 12 fichiers de test par
  une liste nommée dans leur `debian/rules`, avec la raison. Rejoués hors de la chaîne avec ces outils, six passent ;
  les six autres se sautent d'eux-mêmes : un module facultatif absent, le réseau, ou un saut que l'auteur impose.
- Date-Manip : aucune version ne corrige les deux avis que CPANSA publie contre elle, pas même la 7.00. La recette
  applique donc les deux correctifs que le CPAN Security Group publie pour eux (`patches/`, en quilt), relus en
  entier ; leur provenance et leur SHA-256 sont dans le message du patch 0103. Un test à nous s'ajoute à ceux de
  l'auteur : une date trop longue refusée sans attendre, une date en chiffres non ASCII refusée. Il échoue sans les
  correctifs, passe avec. Quand une version corrigée sortira, on retirera les correctifs et on gardera le test.
- Les sauts de version majeure (URI 1.69 → 5.40, libwww-perl 6.13 → 6.83, Date-Manip 6.90 → 7.00) ont été lus avant
  d'être pris : aucun appel de Zimbra, d'amavis ni de SpamAssassin n'est touché par ce qui change.
- Les spec RPM suivent, mais la chaîne ne construit pas de RPM : cette partie n'est pas essayée.
- Essais, en noble et en jammy, dans l'image de la chaîne refaite :
  - construction réelle des 22 recettes, sans réseau, avec les tests de leurs auteurs ;
  - `releve.py` : aucun manque ; `dependances.py` : toutes les dépendances zimbra-* satisfaites ;
  - essais fonctionnels sur les paquets construits, dans un conteneur jetable sans réseau, 217 contrôles par série :
    signature et vérification DKIM par Mail::DKIM 0.43 (clés de 1024 à 4096 bits, clé de signature en PKCS#8),
    messages altérés et mauvaises clés refusés deux cents fois chacun sans plantage ; client SOAP Perl de Zimbra
    (SOAP 1.1 et 1.2, erreurs, délai, réponse découpée de 2 Mo, UTF-8) et SOAP::Lite face à HTTP::Daemon 6.17 ;
    LWP en TLS ; Config::IniFiles lu comme le lit cbpolicyd ; DBD::SQLite ; Archive::Zip, ZIP64 compris ;
    Date::Manip donne les mêmes résultats que la 6.90 pour les appels de zmiostat, zmreplchk et zmcpustat.
- L'arbre des recettes, à la fin de cette série, est `b0ec4ca790ca13a672b4fbed52e2ed80d1f727b4`.

Le patch 0104 (GA 106) construit Postfix avec ICU. Sans ICU, le `makedefs` de Postfix ajoute `-DNO_EAI` et
`-DDEF_SMTPUTF8_ENABLE="no"` sans rien dire, et la construction continue. Notre Postfix 3.10.14 était ainsi construit
sans SMTPUTF8, en jammy comme en noble, car l'image de la chaîne avait la bibliothèque d'ICU, pas ses en-têtes.
Celui de Zimbra (3.6.14) est construit avec ICU en jammy (il dépend de libicu70), sans en noble.
- `libicu-dev` entre dans les `Build-Depends` de la recette et dans `DEPENDANCES` de `Containerfile.tiers` ;
  `libicu-devel` dans les `BuildRequires` de la spec. Le paquet dépend alors de libicu70 (jammy) ou de libicu74
  (noble), et son itération passe de 8.7b9 à 8.7b10.
- La configuration ne change pas : le `main.cf` de Zimbra (`postfix-main-cf-zimbra.patch`) garde
  `smtputf8_enable = no`. Ce qui revient, c'est la possibilité de l'activer.
- L'arbre des recettes est `21d9241a564872fe5b468681a4a2341ab774fd7c`.

Le patch 0105 (GA 107) passe perl-data-uuid, perl-dbd-sqlite et perl-socket en `Architecture: any`. Les trois
portent un module compilé (`UUID.so`, `SQLite.so`, `Socket.so`), mais sortaient en `all`, comme dans les recettes de
Zimbra.
- Leur itération passe de 8.7b1 à 8.7b2, pour que le paquet amd64 remplace le paquet `all` à la mise à jour.
- Les versions et les fichiers ne changent pas. Les `debian/rules` n'ont qu'un `dh $@`, comme perl-clone, déjà en `any`.
- L'arbre des recettes est `18de9c03aa28e5156fb6090bbf1334eb9362de5d`.

Le patch 0106 (GA 107) passe le JDK à Amazon Corretto 17.0.21.1.2, OpenJDK 17.0.21.1+2 : l'avis OpenJDK du 2026-11-17,
dont CVE-2026-114938. **AVERTISSEMENT** : dépendance de moins de 8 jours, exception décidée par le mainteneur pour un correctif de
sécurité critique (CVE-2026-114938).
- Seul `JDK_VERSION` change dans `versions.def` ; `JDK_ARCHIVE`, `JDK_ARCHIVE_ROOT` et `JDK_URL` le suivent, et seule la
  recette `thirdparty/openjdk` les lit. `zimbra-openjdk-cacerts` et `zimbra-maven` ne changent pas.
- L'archive est signée par la clé Corretto `6DC3636DAE534049C8B94623A122542AB04F24E3`, celle de 17.0.21.0.11 ; elle a
  les mêmes 551 fichiers. `java.security` gagne `sun.security.krb5.acceptor.checkTransitedPolicy = true`. Le cacerts
  d'Amazon perd emSign C1 et C3, mais le paquet ne le livre pas : `zimbra-openjdk-cacerts` le remplace.
- L'arbre des recettes est `1fa67c5e4eed260c6108bc98c49b34b6209df0fa`.

Les patchs 0107 et 0108 (GA 107) passent nginx à 1.30.7, la version stable de sécurité du 2026-11-18 : neuf CVE, dont
CVE-2026-123007 et CVE-2026-123633 en HTTP/2. **AVERTISSEMENT** : dépendance de moins de 8 jours, exception décidée par
le mainteneur pour un correctif de sécurité critique (CVE-2026-123007, CVE-2026-123633).
- 0107 : seul `NGINX_VERSION` change dans `versions.def` ; l'itération reste `1zimbra8.8b8`, la version étant neuve.
  L'archive est signée par `D6786CE303D9A9022998DC6CC8464D549AF75C0A`, la clé de la 1.30.6. Deux patchs de la série
  de Zimbra, `nginx_src_mail_ngx_mail_handler.patch` et `nginx_src_mail_ngx_mail_proxy_module.patch`, ne
  s'appliquaient plus : la 1.30.7 change les fichiers du proxy mail. Ils sont rebasés par fusion à trois voies et
  gardent exactement les mêmes lignes ajoutées et retirées ; la série entière s'applique sans flou.
- 0108 : `zimbra-proxy-components` exige `zimbra-nginx (>= 1.30.7-1zimbra8.8b8…)` et passe à `1.0.16-1zimbra8.8b3`.
  zm-build 0021 fait exiger `zimbra-nginx (>= 1.30.7)` à `zimbra-proxy`. La mise à jour réécrit les gabarits du
  proxy, qui posent `http2 on;` : elle ne peut ainsi pas laisser la 1.30.6 derrière eux. Arbre de zm-build
  `e3e14d15ec73028ae4ed0c61a08c857c3bc00a0a`.
- `zm-nginx-conf` ne change pas : la 1.30.7 n'ajoute ni ne retire de directive.
- L'arbre des recettes est `c7841eec5e549e1667f6dfec969250e695b6973f`.

Les patchs 0109 et 0110 (GA 119) passent Mail-DKIM de 0.43 à 1.20261116, la version de sécurité du 2026-11-16. Son
vérifieur refuse une signature sans `h=`, à `h=` vide, dont `h=` ne couvre pas From, ou sans `bh=`, comme le veut la RFC
6376. `t/verifier-required-tags.t`, de l'auteur, échoue 12 fois sur 16 avec la 0.43 et passe en entier avec la
1.20261116.
- 0109 : `MAIL_DKIM` passe à 1.20261116 dans `perl-versions.def`.
  - La 1.20261116 charge Crypt::PK::Ed25519 (CryptX) dès la compilation, or CryptX n'est pas dans le Perl de Zimbra.
    `lazy-load-ed25519.patch` ne le charge qu'à la première signature ou clé Ed25519.
  - Sans CryptX, Ed25519 finit comme avec la 0.43 : la signature est « invalid (unsupported algorithm
    ed25519-sha256) », la clé `k=ed25519` est un « unsupported key type ».
  - Un test à nous, `t/zcs-ng-ed25519-absent.t`, cache CryptX et le vérifie : 17 contrôles, RSA compris, avec les mêmes
    résultats sur la 0.43.
  - Aucune dépendance neuve : `control` ne change pas.
- La 1.20261116 apporte aussi Mail::DKIM::ARC::Verifier, absent de la 0.43, et il se charge sans module neuf. Le
  greffon DKIM de SpamAssassin le charge après le vérifieur, et ses contrôles ARC, éteints jusqu'ici, s'allument :
  - ARC_SIGNED, ARC_VALID et ARC_INVALID (`25_dkim.cf` de zimbra-spamassassin-rules, déjà définies) touchent les
    messages qui portent des en-têtes ARC ;
  - les clés que nomment ces en-têtes sont cherchées dans le DNS, comme pour DKIM (`$sa_local_tests_only` vaut 0
    dans l'`amavisd.conf` de Zimbra) ;
  - leurs scores, tels que SpamAssassin les lit dans les règles : 0.001 pour ARC_SIGNED et ARC_VALID, 0.1 pour
    ARC_INVALID, dans les quatre jeux.
- Les tests de l'auteur qui demandent un module absent ou le réseau sont sautés par une liste nommée, dans
  `debian/rules` et la même dans la spec, qui n'est pas construite ici. Un nom qui disparaît arrête la construction.
  La liste :
  - les deux essais ARC draft (YAML::XS) ;
  - trois essais du signataire ARC (Mail::AuthenticationResults) ;
  - `policy.t` et `public_key.t` (Test::RequiresInternet, et le DNS).
- Dans `signer.t` et `verifier.t`, les cas Ed25519 se sautent quand Crypt::PK::Ed25519 ne se charge pas
  (`skip-ed25519-tests.patch`). Les trois patchs de Zimbra sur `t/` sont retirés, puisque leurs fichiers sont sautés en
  entier : `public_key_0.43.patch`, `fix-policy-test-domain.patch` et `skip-dns-tests.patch`.
- 0110 : `verify-with-public-decrypt.patch` vérifie les signatures RSA par `public_decrypt` de Crypt::OpenSSL::RSA,
  sans remplissage, au lieu d'`encrypt`. C'est la même opération publique brute, demandée comme une vérification. Une
  signature plus courte que le module échoue toujours, mais sur « bad RSA signature » au lieu d'un texte d'OpenSSL.
- L'archive est épinglée dans `fichiers.json`, par le CHECKSUMS de MBRADSHAW signé par la clé PAUSE et par MetaCPAN.
  Publiée le 2026-11-16, elle avait 14 jours à l'épingle : la règle des 8 jours tient.
- Sur un serveur installé, le groupe `dkim` de `essais/tiers.py` (S1 à S4, par `essais/dkim.pl`) vérifie :
  - S1 : amavisd charge Mail::DKIM (Amavis::DKIM et ses `use Mail::DKIM::Verifier 0.31`), sans Crypt::PK ;
  - S2 : le greffon DKIM de SpamAssassin est chargé par les `.pre` de `localrules` et son service est actif ; l'état
    d'ARC, chargé ou absent, est affiché sans être jugé ;
  - S3 : des signatures RSA de 1024 et 2048 bits se vérifient, et un corps modifié échoue ;
  - S4 : une signature sans `h=`, dont `h=` ne couvre pas From, ou sans `bh=`, est invalide. C'est
    `t/verifier-required-tags.t` de l'auteur porté sur les modules d'un serveur ; l'essai de l'auteur, lui, tourne en
    entier à chaque construction.

  On les a joués sur les paquets dépliés de la v19, sous la configuration OpenSSL d'un serveur installé, en jammy et
  en noble :
  - S3 et S4 échouent avec les paquets de la v19 tels quels, et passent quand seul zimbra-perl-mail-dkim est remplacé
    par celui de 0109-0110 ;
  - S2 passe dans les deux cas, avec ARC absent avant et chargé après ;
  - S1 ne s'y juge pas, faute de `libidn.so.12` hors d'un serveur.
- L'arbre des recettes est `d2185b0bc98c168c62c78f66d772840a39635a41`.

Le patch 0111 suit `zimbra-proxy-components` 1.0.17-1zimbra8.8b1, que Zimbra a mis en ligne le 2026-12-02. Chez
Zimbra, cette version ne change que la dépendance du méta-paquet, qui passe à son `zimbra-nginx` 1.24.0-1zimbra8.8b9.
- 0111 : `zimbra-proxy-components` passe à `1.0.17-1zimbra8.8b1`. Sans lui, la barrière `--zimbra` de l'assemblage
  refuse le paquet, qui serait sous la version de Zimbra. Il exige toujours `zimbra-nginx (>= 1.30.7-1zimbra8.8b8…)` :
  `control` ne change pas. La spec rpm, non construite ici, reste telle quelle, comme pour 0067 et 0108.
- Rien n'est repris de l'amont, hormis ce numéro de version.
- L'arbre des recettes est `5392aa4e72976f11396f2dc103fc2e49892be0c9`.

Les patchs 0112 et 0113 passent nginx à 1.30.8, la version stable de sécurité du 2026-11-23 : CVE-2026-132779
(`ssl_early_data`). L'annonce date du 23-11 et le fichier du 19-11 : la règle des huit jours est tenue.
- 0112 : seul `NGINX_VERSION` change dans `versions.def` ; l'itération reste `1zimbra8.8b8`, la version étant neuve.
  L'archive est signée par `D6786CE303D9A9022998DC6CC8464D549AF75C0A`, la clé des 1.30.6 et 1.30.7. Les 25 patchs de
  la série de Zimbra s'appliquent tels quels, sans flou ni décalage (`patch --fuzz=0`) : aucun n'est rebasé. Après
  les patchs, la 1.30.8 ne diffère de la 1.30.7 que par `nginx.h`, `ngx_output_chain.c`,
  `ngx_http_write_filter_module.c` et `CHANGES`.
- 0113 : `zimbra-proxy-components` exige `zimbra-nginx (>= 1.30.8-1zimbra8.8b8…)` et passe à `1.0.17-1zimbra8.8b2`.
  La spec rpm reste telle quelle, comme pour 0108 et 0111. zm-build 0022 fait exiger `zimbra-nginx (>= 1.30.8)` à
  `zimbra-proxy`, comme 0021 pour la 1.30.7. Arbre de zm-build `803792e7ee57e5889db7a392e6268ebd23f4bbee`.
- `zm-nginx-conf` ne change pas : la 1.30.8 n'ajoute ni ne retire de directive.
- L'arbre des recettes est `67aa7a778310555c70201c7d6090ac6b8b68fc8a` (série rejouée depuis la base, 109 patchs).

Les patchs 0126 et 0127 passent nginx à 1.30.9, la version stable de sécurité du 2026-12-09 : six CVE
(CVE-2026-137663, CVE-2026-141128, CVE-2026-141132, CVE-2026-141133, CVE-2026-141135, CVE-2026-141138). La règle des
huit jours est levée par le mainteneur pour les CVE de ce type (11-12).
- 0126 : seul `NGINX_VERSION` change dans `versions.def` ; l'itération reste `1zimbra8.8b8`, la version étant neuve.
  L'archive est signée par `43387825DDB1BB97EC36BA5D007C8D7C15D87369` (Roman Arutyunyan), **une autre clé que celle
  des 1.30.6 à 1.30.8** (Sergey Kandaurov) : la même empreinte vient de nginx.org, de keyserver.ubuntu.com et de
  keys.openpgp.org, et cette clé a signé les 1.29.5, 1.29.7 et 1.26.0. Les 25 patchs
  de la série de Zimbra s'appliquent avec `patch --fuzz=0`, sans hunk en échec ni flou ; dix ont un décalage de lignes,
  dont deux de plus que sur la 1.30.8 (`nginx_src_event.patch`, `nginx_src_http.patch`). Aucun n'est rebasé.
- 0127 : `zimbra-proxy-components` exige `zimbra-nginx (>= 1.30.9-1zimbra8.8b8…)` et passe à `1.0.17-1zimbra8.8b3`.
  La spec rpm reste telle quelle. zm-build 0043 fait exiger `zimbra-nginx (>= 1.30.9)` à `zimbra-proxy`. Arbre de
  zm-build `d45a0832685558625e763a11194e3f4216b061c8`.
- `zm-nginx-conf` ne change pas : le banc nginx le vérifie, 34 contrôles sur 34 sur la 1.30.9 (comme sur la 1.30.8).
- L'arbre des recettes est `368fe38ecb85a3c9c3dfa48d09d93efaa24c6b39` (série rejouée depuis la base, 114 patchs).
- Un tiers qui change impose une archive neuve (2442) : la montée n'entre pas dans la GA 142, qui garde l'archive 2441.

Le patch 0128 : `zimbra-cluebringer` ne livre pas `webui/`. Le paquet livre le démon, `cbpadmin`, les bibliothèques, les
schémas de base, les scripts contrib et la documentation.
- Le contenu du paquet change, donc son itération passe de `1zimbra8.7b2` à `1zimbra8.7b3` (changelog, `Release` de la spec) :
  C8 (`meme_archive.py`) refuse le même nom et la même version avec d'autres octets. Le nom du paquet source de Zimbra dans le
  Makefile (`...-1zimbra8.7b2.22.04.tar.xz`) est la source épinglée : il ne bouge pas.
- Essai : `outils/paquets/essais/cluebringer-sans-webui.sh` joue l'étape d'installation de `debian/rules` sur la source
  épinglée, et vérifie les versions du changelog et de la spec. Le lot C joue la montée depuis l'ancien paquet.
- L'arbre des recettes est `4fbd89304207a26be082c89ce74a7de0ae1b4e91`.

Le patch 0129 passe perl-net-server (le moteur serveur de cbpolicyd et d'amavisd) de la 2.009 à la 2.014 (2023-03-14). Les
prérequis à l'exécution sont des modules du noyau (`File::Temp`, `IO::Socket`, `POSIX`, `Socket`, `Time::HiRes`). Elle est tenue à la
2.014.
- La source est épinglée dans `fichiers.json` (CHECKSUMS de RHANDOM, signé par PAUSE, et MetaCPAN ; l'URL ne change pas).
- Essai : `outils/paquets/essais/net-server-ecoute.sh` (version, épingle, la suite d'essais de la 2.014, et un serveur PreFork
  lancé comme le fait cbpolicyd, dans un conteneur sans IPv6).
- L'arbre des recettes est `a69256934f8ddae2c204cc9e1b360eb1f5cde9ee`.

Le patch 0130 passe perl-cache-fastmmap (le cache partagé par les processus de cbpolicyd) de la 1.43 à la 1.67
(2026-12-03). Les options qu'emploie cbpolicyd (`raw_values`, `unlink_on_exit`, `init_file`, `expire_time`) sont lues par la 1.67,
et le fichier partagé garde son format.
- `t/2.t` et `t/23.t` chargent Test::Deep, que l'image de la chaîne n'a pas : ils sont laissés hors de `dh_auto_test` par une liste
  nommée dans `debian/rules` (comme pour URI, 0094) ; les 25 autres fichiers d'essais tournent.
- La source est épinglée dans `fichiers.json` (CHECKSUMS de ROBM, signé par PAUSE, et MetaCPAN ; l'URL ne change pas).
- Essai : `outils/paquets/essais/cache-fastmmap.sh` (version, épingle, le paquet que la chaîne a construit, trois processus qui
  se partagent un fichier avec les options de cbpolicyd, et toute la suite d'essais avec Test::Deep de l'archive Ubuntu, dans
  un conteneur jetable).
- L'arbre des recettes est `f45bdc41de9c58ec0b00b409cdbee5a08c5da5c8`.

Le patch 0131 passe perl-timedate (Date::Parse, Date::Format, Time::Zone) de la 2.30 à la 2.36 (2026-12-08, publiée par ATOOMIC :
l'URL passe au répertoire d'auteur du mainteneur). La 2.36 porte le correctif publié sous GHSA-978p-9q5g-2633. Le prérequis à l'exécution est
`Carp` (noyau). Ses dépendants sont zimbra-cluebringer, zimbra-perl-mailtools, zimbra-perl-swatchdog et les scripts d'exemple de zm-core-utils.
- La recette ne porte plus de patch : les deux changements du patch de Zimbra sur les fichiers d'essais (`t/date.t`, `t/getdate.t`) sont
  dans la 2.36, donc `patches/timedate.patch`, `debian/patches`, le `Patch0` de la spec et les lignes du Makefile qui les copiaient s'en vont.
- Une date à année sur deux chiffres se lit avec le fenêtrage de la 2.36 (`1/2/70` donne 1970) ; les dates des courriels et de l'ISO 8601
  donnent la même chose qu'avec la 2.30.
- La source est épinglée dans `fichiers.json` (CHECKSUMS de ATOOMIC, signé par PAUSE, et MetaCPAN).
- Essai : `outils/paquets/essais/timedate.sh` (version, épingle, pas de patch, le paquet que la chaîne a construit, les dates des courriels
  et de l'ISO 8601 comparées à la 2.30, et un nom de zone qui est le chemin d'un FIFO).
- L'arbre des recettes est `f41b6120580bf57158d3b33a13a93c6bb8565194`.

Le patch 0132 passe perl-mail-spf (chargé par le module CheckSPF de cbpolicyd) de la 2.9.0 à la 3.20261105 (2026-11-05, publiée par
MBRADSHAW : l'URL passe au répertoire d'auteur du mainteneur, et le nom de l'archive n'a pas de `v`). SpamAssassin
(zimbra-perl-mail-spamassassin) dépend aussi de ce paquet.
- La source se construit avec `Makefile.PL` : la recette n'installe pas Module::Build (la ligne de `pkgadd` s'en va). Les pages de manuel
  tombent où `INSTALLSITEMAN3DIR` les met, donc `debian/rules` et la spec n'en déplacent aucune ; celles de `spfd` et `spfquery`, qui ne sont
  pas livrés, ne sont pas empaquetées. Les prérequis à l'exécution sont `Error`, `Net::DNS`, `NetAddr::IP` et `URI::Escape` (>= 1.13), avec des
  modules du noyau. Le paquet garde `zimbra-perl-net-dns-resolver-programmable` dans ses dépendances, comme avant.
- La source est épinglée dans `fichiers.json` (CHECKSUMS de MBRADSHAW, signé par PAUSE, et MetaCPAN).
- Essai : `outils/paquets/essais/mail-spf.sh` (version, épingle, le paquet que la chaîne a construit, de vraies évaluations SPF avec les modules
  de la chaîne, le module CheckSPF de cbpolicyd chargé avec elle, et la suite d'essais de l'archive) et
  `outils/paquets/essais/mail-spf-spamassassin.sh` (le SpamAssassin de la chaîne donne SPF_PASS et SPF_FAIL avec elle, comme avec la 2.9.0).
- L'arbre des recettes est `cd93a9a6466b969cc7599482720dcbe120222ab2`.

Le patch 0133 accompagne le 0129 : la recette de perl-net-server appliquait un patch fait pour les essais de la 2.009
(`t/SSLEAY_test.t`, `t/SSL_test.t`), qui ne s'applique pas à la 2.014 (les essais de la 2.014 se passent seuls de ce cas). Le
fichier de patch s'en va, la série du paquet Debian est vide et la spec n'a plus de ligne `Patch0`/`%patch0`. L'arbre des recettes
devient `9ea883ee7d86d5d7d69b57dd2b55a8a1fd96b700`. Le paquet construit dessus est vérifié par
`outils/paquets/essais/net-server-ecoute.sh` (recette sans patch).

Le patch 0134 passe openjdk-cacerts 1.0.14 (`1.0.14-1zimbra8.7b1`, mise en ligne par Zimbra le 2026-12-17 08:35:30Z ; ZS-191, magasin d'autorités). Seul son changelog change : le magasin reste celui d'un NSS publié que posent 0005 et 0006, non le fichier de Zimbra ; le fichier de contrôle est celui de Zimbra, inchangé depuis la 1.0.13.
- L'arbre des recettes est `b9aab3d7610d5075b88eaf6689c014dc2ee59887`.
- Essayé le 2026-12-25 sur la forge, jammy et noble : `outils/paquets/chaine.py` le construit (`1 package(s)` chacune, `+zcsng4`), il n'est pas sous celui de Zimbra, et chaque dépendance `zimbra-*` est satisfaite par l'archive de la GA 156 et les tiers refaits (le suffixe `+zcsng<n>` mis de côté : la passe suivante refait tout avec un seul).

Le patch 0135 passe core-components 10.1.10 (`10.1.10-1zimbra10.0b1`, mise en ligne par Zimbra le 2026-12-17 08:35:29Z jammy, 08:35:30Z noble ; ZCICD-231 JDK 17.0.21.1, et la 10.1.9 ZS-191). Son Depends monte deux planchers : `zimbra-openjdk (>= 17.0.21.1)` et `zimbra-openjdk-cacerts (>= 1.0.14)`. `zimbra-prepflog` reste hors des Depends (0047, rien ne l'appelle) : le seul changement de Zimbra sur cette ligne est la version qu'il nomme. Le zimbra-openjdk de l'archive (17.0.21.1.2) satisfait le plancher.
- L'arbre des recettes est `fb82ccb2842f12dbca8e7a6dc0b4c2a909cdecbb`.
- Essayé le 2026-12-25 sur la forge, jammy et noble : `outils/paquets/chaine.py` le construit (`1 package(s)` chacune, `+zcsng4`), il n'est pas sous celui de Zimbra, et chaque dépendance `zimbra-*` est satisfaite par l'archive de la GA 156 et les tiers refaits (le suffixe `+zcsng<n>` mis de côté : la passe suivante refait tout avec un seul).

Le patch 0136 passe ldap-components 10.1.7 (`10.1.7-1zimbra10.0b1`, mise en ligne par Zimbra le 2026-12-17 08:35:30Z ; ZCICD-231, et la 10.1.6 ZS-191). Son Depends change en un point : `zimbra-core-components (>= 10.1.10)`, que construit le 0135.
- L'arbre des recettes est `59aed747b0c628b888d2b1c2ece0dd44417c5d3d`.
- Essayé le 2026-12-25 sur la forge, jammy et noble : `outils/paquets/chaine.py` le construit (`1 package(s)` chacune, `+zcsng4`), il n'est pas sous celui de Zimbra, et chaque dépendance `zimbra-*` est satisfaite par l'archive de la GA 156 et les tiers refaits (le suffixe `+zcsng<n>` mis de côté : la passe suivante refait tout avec un seul).

Le patch 0137 passe proxy-components 1.0.18 (`1.0.18-1zimbra8.8b1`, mise en ligne par Zimbra le 2026-12-17 08:35:41Z ; PREAPPS-9828, http_sub_module pour le nonce CSP de la Modern UI). Le changement de Zimbra est son Depends, `zimbra-nginx (>= 1.24.0-1zimbra8.8b10)`, construit avec http_sub_module. Celui de zcs-ng garde `zimbra-nginx (>= 1.30.9)` (debian/control ne change pas) ; la configuration du proxy de zcs-ng n'emploie pas `sub_filter`, et son nginx est construit sans http_sub_module (vérifié sur le binaire du 1.30.9 publié : aucun `sub_filter`). Si un gabarit ultérieur de Zimbra l'emploie, la recette de nginx devra construire le module.
- L'arbre des recettes est `01a5574861af9ad0baaab0414e61e850c03cda48`.
- Essayé le 2026-12-25 sur la forge, jammy et noble : `outils/paquets/chaine.py` le construit (`1 package(s)` chacune, `+zcsng4`), il n'est pas sous celui de Zimbra, et chaque dépendance `zimbra-*` est satisfaite par l'archive de la GA 156 et les tiers refaits (le suffixe `+zcsng<n>` mis de côté : la passe suivante refait tout avec un seul).

Le patch 0138 passe spell-components 2.0.25 (`2.0.25-1zimbra8.8b1`, mise en ligne par Zimbra le 2026-12-17 08:35:41Z ; ZCICD-233, PHP 8.3.37). Le changement de Zimbra est le plancher de PHP, `zimbra-php (>= 8.3.37)`. Fluid-NG n'a plus ni zimbra-httpd ni zimbra-php (0058 : zcs-ng-spell répond à la place d'aspell.php) : il n'y a pas de plancher à monter, les 24 dictionnaires et zimbra-aspell restent comme les posent 0059 et 0060. PHP 8.3.37 n'est pas dans l'archive, et rien de l'archive n'en a besoin.
Le patch 0139 ôte le suffixe `+zcsng<n>` des planchers des Depends des cinq composants vers d'autres paquets `zimbra-*` (c'était `ZAPPEND`, qui porte le suffixe de la construction du composant lui-même). Un composant construit à la révision neuve demandait cyrus-sasl, osl, nginx et les 24 dictionnaires à cette même révision, qu'ils n'ont pas : ils gardent le `+zcsng<m>` de leur construction d'avant, et l'assembleur trouvait 27 dépendances sans réponse. Un plancher dit « au moins la version que Zimbra nomme » : toute construction le satisfait.
- L'arbre des recettes est `d6169e50293cbd8bd29ea54e94418605bac66235` (`25529f5c91a706dbb5b3bad332e4bbadca5719e9` avant 0139).
- Essayé le 2026-12-25 sur la forge, jammy et noble : `outils/paquets/chaine.py` le construit (`1 package(s)` chacune, `+zcsng4`), il n'est pas sous celui de Zimbra, et chaque dépendance `zimbra-*` est satisfaite par l'archive de la GA 156 et les tiers refaits (le suffixe `+zcsng<n>` mis de côté : la passe suivante refait tout avec un seul).

zm-build 0023 retire l'extension GraphQL de Zimbra, que Fluid-NG n'emploie pas.
- zm-gql n'est plus cloné, construit ni livré (`FOSS_repo_list.pl`, `FOSS_staging_list.pl`, `zimbra-store.sh`) :
  `zimbra-store` ne porte plus `lib/ext/zm-gql`, et `/service/extension/graphql` n'a plus d'extension derrière lui.
  À la mise à jour, dpkg retire l'ancien `zmgql.jar` avec l'ancien `zimbra-store`, puis le répertoire, vide.
- Seule la construction Network crée encore ce répertoire : elle y pose zm-network-gql.
- Arbre de zm-build `c02b946a54e5388abc006ba41c4b1e73d5c56493`.

zm-mailbox 0039 sort de `service.war` ce que seul zm-gql employait : spqr, geantyref et graphql-java 9.0, avec
reactive-streams et antlr4-runtime 4.7.1, les dépendances de graphql-java.
- `store/build.xml` ne les pose plus. Aucun `.java` de zm-mailbox n'importe graphql-java, geantyref, reactive-streams
  ni antlr4.
- spqr reste une dépendance de compilation de soap (`soap/ivy.xml`) : 166 classes de soap portent ses annotations
  (`@GraphQLQuery`, `@GraphQLType`…). À l'exécution, la JVM ignore une annotation dont la classe manque, et rien
  d'autre ne nomme ces classes.
- Arbre de zm-mailbox `4c4f09fdf5e3ee79fef557320f335f8abb7d5330`.

zm-build 0024 et packages 0114 retirent le cache DNS de Zimbra : la résolution des noms est celle du système.
- zm-build 0024 : `zimbra-dnscache` n'est plus construit, et zm-dnscache, que lui seul employait, n'est plus cloné.
  Une mise à jour purge zimbra-dnscache, dnscache-components, unbound, unbound-lib et dnscache-base, un par un,
  chacun après ceux qui dépendent de lui (`DEPRECATED_PACKAGES_IN_10`).
- `install.sh` n'offre plus un paquet de cette liste, même quand un dépôt l'a encore. Le nôtre ne fait qu'ajouter et
  garde le zimbra-dnscache des GA d'avant : offert, il serait réinstallé juste après la purge.
- zm-build 0025 : un fichier de réponses (`install.sh <fichier>`, celui qu'écrit `saveConfig` de zmsetup) donne
  lui-même `INSTALL_PACKAGES`, sans passer par ce filtre. `installPackages` en retire donc d'abord tout paquet de la
  liste, avec le même message « Skipping ». Sinon zimbra-dnscache, zimbra-spell ou zimbra-apache seraient pris dans
  notre dépôt, purgés, puis réinstallés. Essai : cinq cas sur la fonction, et sa place avant la collecte ; avant 0025,
  quatre échecs. Arbre de zm-build `1eb0fb493812e692d6c1159d9eac360dd2300231` (série rejouée depuis la base, 24
  patchs).
- Avant tout changement, `install.sh` s'arrête si zimbra-dnscache est installé et que le système résout par l'unbound
  de Zimbra. C'est le cas quand un `nameserver` local de `resolv.conf`, ou de la liste de systemd-resolved, est
  servi par un programme de `/opt/zimbra`, ou par rien (Zimbra arrêté). Il dit quoi faire, et ne touche jamais
  `resolv.conf`. Essai : neuf cas, en conteneur Ubuntu 22.04 ; avant 0024, les cinq qui doivent s'arrêter passent.
- zmsetup laisse de côté un service dnscache sans son paquet, comme spell. `zmdnscachectl`, `zmdnscachealign` et
  `zmunbound` restent dans `zimbra-core`, inertes.
- packages 0114 : unbound, dnscache-base et dnscache-components sortent de `build-order` ; leurs recettes restent.
  `RETIRED` d'`assembler.py` les porte, et `outils/faille/composants.json` dit pourquoi unbound n'est plus dans une
  GA. L'arbre des recettes est `3a169bd6ad1ab9c80df1f92d268ee9d52c26da3a` (série rejouée depuis la base, 110
  patchs).
- Notre installeur refusait déjà un serveur où zimbra-dnscache est installé, et n'en pose jamais : rien n'y change.

Correctifs de l'élévation locale de zimbra vers root. Root ne suit plus ni ne lance ce que zimbra
peut écrire. L'essai A15 de `essais/archive.py` en porte une marque par patch.
- zm-core-utils 0028 (CVE-2026-93645) : `zmstat-fd` tourne sous zimbra seulement, comme les autres zmstat, sans
  `sudo`. Son pid est `zmstat-fd.pid`, que zmstatctl arrête et fait tourner comme les autres. Le compte des
  descripteurs de mailboxd lit le `/proc/<pid>/fd` du JVM, lancé sous zimbra (zm-launcher 0001). 0028 demande
  zm-launcher 0001 dans la même GA : sans lui, ce compte vaut 0. Arbre `f568eddeb2104f4d2ab87d9f29ad46391bb4bcca`.
- zm-core-utils 0029 (CVE-2026-137850) : le script d'init, sous root, ne donne `redo.log` à zimbra que s'il n'est pas
  un lien, et par `chown -h`. Arbre `3aedd243c29770878a64adedb601e391d0a11838`.
- zm-core-utils 0030 (CVE-2026-137851) : dans `zmfixperms`, tout `chown`, `chgrp` et `chmod` passe par un petit
  programme pour le perl du système (modules de base, environnement vide). Il trouve chaque chemin composant par
  composant, chacun tenu ouvert sans suivre de lien, et fait le changement sur le fichier tenu, par
  `/proc/self/fd/<n>`. Un chemin est laissé de côté, avec un message, quand un lien rencontré en route, cibles
  comprises, est dans un répertoire qu'un autre que root peut écrire. `chown` et `chgrp` changent un lien nommé
  lui-même, `chmod` le laisse ; `chown -R` parcourt le répertoire tenu sans suivre de lien, `chmod -R` est parcouru
  par le programme. Les 13 `find -exec` ne font plus que lister (`-print0 | fix_found`). Sur un serveur installé,
  les seuls liens que zmfixperms rencontre sont `/opt/zimbra/jetty` et `/opt/zimbra/mailboxd`, posés par root dans
  `/opt/zimbra` : rien n'y change (VM d'essai : 1 044 appels ; propriétaires et modes égaux sur 26 434 entrées,
  aucun message). Un cas change : un lien posé par l'admin dans `/opt/zimbra` (un répertoire déplacé vers un autre
  disque), que zmfixperms nomme sans `-R`, garde le propriétaire et le mode de sa cible ; avec `-R`, rien ne change.
  `conf/templates/` est sauté si c'est un lien, et `jetty/common/lib` suit la même règle, avec un seul message pour
  le répertoire. Un perl par appel : zmfixperms entier passe d'environ 2 s à 7 s. Arbre
  `297394362e0199b18f38f6b97ffa7e88e0739c25`.
- zm-core-utils 0031 (CVE-2026-137851) : `zmacl`, lancé par root (zmfixperms l'appelle à sa fin), se relance sous
  zimbra par `runuser` ; un `webapps` en lien est laissé de côté avec un message. Dans `zmfixperms` :
  `/opt/zimbra/jetty_base` revient à root:root 755 à chaque passage, et si une de ses entrées est un lien, tout le
  bloc jetty est laissé de côté avec un message ; le balayage de `-extended` saute ce que zmfixperms rend ensuite à
  root ou à postfix (common, contrib, keyview, lib, libexec, jetty_base, jetty-*, conf/crontabs, convertd/bin et
  lib, data/postfix) ; la boucle qui donne chaque entrée de jetty à zimbra saute `jetty/common`, dont la part de
  zimbra est donnée après ; les messages « left alone » passent par le descripteur 3, qu'un `2> /dev/null` ne cache
  pas. Sur un serveur installé, propriétaires, modes et ACL de webapps restent les mêmes, avec ou sans `-extended`,
  sauf jetty_base, rendu à root:root 755 à chaque passage (VM d'essai : 26 434 entrées, 53 932 lignes d'ACL ;
  environ 7 s, comme 0030). Arbre `f949bad7e13c2b1ce8644bf17a18d2d0df0f4aae`.
- zm-core-utils 0032 (CVE-2026-50056) : `zmfixperms` rend à zimbra les journaux de trace de jetty,
  `log/trace_log.yyyy_mm_dd`, qu'un mailboxd démarré en root créait à root, un par jour de démarrage : jetty les
  ouvre en lisant sa configuration, avant de quitter root. Depuis zm-launcher 0001, mailboxd tourne sous zimbra dès
  son départ, et une montée faite le jour d'un démarrage de l'ancien l'arrêtait (« Cannot write log file »).
  zmfixperms tourne à chaque montée entre l'arrêt et le démarrage : install.sh arrête Zimbra avant d'installer
  les paquets, le postinst de zimbra-core, qui apporte le nouveau lanceur, lance zmfixperms, et zmsetup démarre
  ensuite. Seuls les noms de cette forme, directement dans `/opt/zimbra/log`, ouverts sans suivre de lien (le
  répertoire aussi) ; le changement passe par le descripteur, et seulement pour un fichier régulier à un lien, à
  root. Le reste est laissé de côté avec un message. Le lanceur rend lui-même ses fichiers (pid, zmmailboxd.out,
  gc.log) à chaque démarrage. Arbre `4e776d40146eb741d3ddbde66c530aff744b7743`.
- zm-build 0034 (CVE-2026-93645) : `sudoers.d/02_zimbra-core` perd la règle de `zmstat-fd` et ne garde qu'un
  commentaire, le paquet et son postinst nommant toujours le fichier. Arbre `1555eb81e9413f0111545ca4a5087703a0abb4bc`.
- zm-build 0035 (CVE-2026-137854) : `zimbra-core` livre `zmlogrotate` sous `/opt/zimbra/libexec/installer/util`, à
  root, au lieu de `/opt/zimbra/conf`, à zimbra, et le postinst la pose de là par `install -o root -g root -m 644`.
  Ce n'est pas un conffile : zmsyslogsetup la modifie sur place, et dpkg poserait la question à chaque mise à jour.
  Arbre `f00dba41b8b815cfe704e3732b28b68b3c5ea0e0`.
- zm-build 0036 (CVE-2026-137850) : à une mise à jour, `zmsetup.pl`, sous root, ne donne `redo.log` à zimbra que
  s'il n'est pas un lien, par `chown -h` et sans shell, comme 0029 dans le script d'init. Arbre
  `ea99db0d67a8ac9ca661ed320202788ef9ee8780`.
- zm-launcher 0001 (CVE-2026-50056), série nouvelle, base `10.1.0` (`1f1a700e`), le seul tag 10.1 du dépôt, celui que
  build.pl prenait ; `construire-zcs.sh` prend notre branche (`--git-overrides zm-launcher.remote=fluid-ng`,
  `zm-launcher.branch=fluid-ng/10.1.21`). `zmmailboxdmgr`, lancé par sudo, quitte root avant de lancer mailboxd : le
  gestionnaire et le JVM tournent sous zimbra, avec la seule capacité `CAP_NET_BIND_SERVICE` (ensemble ambiant), pour
  les ports sous 1024. Sous root, il ne fait que trois choses avant : refuser un second gestionnaire ; monter la
  limite des fichiers ouverts à 65 536 au moins, ce que ni le gestionnaire ni le JVM ne pourraient faire ensuite ;
  rendre à zimbra une liste fermée de fichiers de `log/` (fichiers de pid, `zmmailboxd.out`, `gc.log`) qu'un lanceur
  d'avant a créés à root, ouverts sans suivre de lien et changés par leur descripteur seulement s'ils sont
  ordinaires, à un seul lien et à root. Le module setuid de Jetty reste. Les options de `mailboxd_java_options`
  passent par une liste blanche, celles que posent Zimbra et Fluid-NG (valeur par défaut, installeur, mise à jour,
  zmiptool, spnego, `zmmailboxdctl`, la contre-mesure de CVE-2026-114938) ; une option hors liste est sautée, avec
  `JVM option: <option>: not in the allowed list, left out` dans syslog, et la liste noire arrête toujours le
  démarrage. Une option ajoutée à la main par un admin (un `-D` de plus, un agent Java) ne passe donc plus.
  `zmmailboxdmgr.unrestricted`, que rien n'appelle et que sudo n'autorise pas, garde toutes les options et quitte
  root lui aussi. `stop`, `restart`, `status` et `threaddump` lisent un fichier de pid sans suivre de lien, des
  chiffres seulement, et ne signalent que le processus qui exécute ce même lanceur, tenu par un pidfd. Demande Linux
  5.3 (`pidfd_open`) : Ubuntu 22.04 et 24.04 l'ont. Arbre `84e94d3745a9de0b20f6316e3b31e506dc82d2f7`.

Correctifs du HTML des messages et d'autodiscover. L'essai A16 de `essais/archive.py` en porte
une marque par patch, lue dans `zimbrastore.jar`. Chaque patch a son essai dans zm-mailbox (`store/src/java-test`),
rouge sans lui et vert avec lui ; `testBugZCS10594` d'`OwaspHtmlSanitizerTest`, de l'amont, échoue déjà sans eux, et de
la même façon avec eux.
- zm-mailbox 0040 (CVE-2026-137836) : le défangeur XHTML (`XHtmlDefang`, pour les pièces jointes xhtml, svg et xml
  montrées en HTML) réécrit le texte qu'il a lu en l'échappant (`&`, `<`, `>`) : une entité ou une section CDATA,
  décodée par le parseur, ne redevient pas du balisage. Essai : `XHtmlDefangTest`. Arbre
  `aa94cd8402c3c8925c5e86bcbf7072344b1ad107`.
- zm-mailbox 0041 (CVE-2026-137837) : ce défangeur ne recopie plus aucune instruction de traitement (`<?…?>`) ; reste
  la déclaration XML qu'il écrit lui-même. Essai : `XHtmlDefangTest`. Arbre `060a75fa2ed55536ddf9019af23a448805432359`.
- zm-mailbox 0042 (CVE-2026-137842) : dans un élément `<style>`, le nettoyeur OWASP (celui du HTML par défaut) ne
  garde aucun `url(…)` : chacun devient `none`, et s'il en reste une forme qu'il ne lit pas, tout l'élément est vidé.
  Les autres déclarations restent ; l'attribut `style` ne gardait déjà aucune adresse. C'est vrai aussi quand on
  demande les images : Classic n'a pas de bouton qui rende celles du CSS, que le navigateur chargeait d'emblée.
  Essai : `OwaspHtmlSanitizerTest`. Arbre `58c1799d08636016eb4bef42f83aa4d2064f3399`.
- zm-mailbox 0043 (CVE-2026-137855) : quand l'action d'un formulaire vise l'hôte du serveur, toute la valeur devient
  `SAMEHOSTFORMPOST-BLOCKED`, quelle que soit la casse du nom (`DefangFilter` et `ActionAttributePolicy`). Essais :
  `DefangFilterTest`, `OwaspHtmlSanitizerTest`. Arbre `f453a8558a5b935672d6263cf6ffa567befbdced`.
- zm-mailbox 0044 (CVE-2026-93630) : l'hôte de cette action est comparé tel que le navigateur le lit (`FormAction`,
  nouveau) : tabulations et retours de ligne retirés, blancs de tête et de queue aussi, pour-cent décodé, points
  idéographiques lus comme des points, point final retiré, nom international en ASCII, minuscules, port à part. Quand
  le serveur connaît l'hôte de la requête, une action est bloquée aussi si elle n'est pas lisible, d'un autre schéma
  que http et https, avec une barre oblique inverse (le navigateur la lit comme `/`, java.net.URL non) ou des
  identifiants, ou si son hôte est une adresse IPv4 écrite autrement qu'en forme pointée (`http://3221225985/`).
  Seul l'hôte de la requête est comparé, pas les autres noms publics du serveur. Essais : les mêmes. Arbre
  `c4d428ab3a9343162e29188c6494af6e34dcc6cc`.
- zm-mailbox 0045 (CVE-2026-137857) : autodiscover refuse un corps de plus de 16 Kio (413) sans le lire en entier ; il
  ne lit que l'élément `Request` fils de la racine, et ses champs parmi ses propres enfants. Une requête sans
  `AcceptableResponseSchema` reste refusée (400). Les avertissements ne recopient plus le corps. Essai :
  `AutoDiscoverServletTest`. Arbre `af5b3e1f4ec0a785ad6ee90b9246d77755e0c3c6`.

Correctifs de l'agenda de Classic. L'essai A17 de `essais/archive.py` lit chaque endroit corrigé
dans le paquet `zimbra-mbox-webclient-war` : le fichier source, les agrégats `*_all.js` qui le portent, et leurs
jumeaux `.zgz`, minifiés par YUI Compressor. Il veut l'endroit dans chaque fichier, et échappé partout où il est.
Il lit aussi tous les autres `.js` et `.zgz` du paquet, et y veut échappé chaque endroit qu'il trouve : un autre
agrégat qui porterait un jour le même code ne serait pas oublié.
Chaque patch a eu son essai rouge sans lui et vert avec lui : le vrai code de l'agenda et le gabarit compilé par le
compilateur de la construction, joués sous Nashorn (le JDK de la chaîne) avec un marqueur neutre.
- zm-web-client 0004 (CVE-2026-137834) : la vue en lecture seule d'un rendez-vous échappe ses ressources
  (`equipment`), qui viennent de l'invitation, comme elle échappait déjà le sujet et le lieu. `AddEntry` reste tel
  quel : l'organisateur et les participants y arrivent en HTML (bulles). Arbre
  `18c886d79b978932631b4f7f4597fd58e31c26db`.
- zm-web-client 0005 (CVE-2026-93648) : le planificateur échappe le nom de l'organisateur, dans le gabarit
  `AttendeeName` et quand `_setAttendee` le récrit, comme le gabarit le faisait déjà ailleurs. Dans « proposer un
  autre horaire », c'est l'organisateur d'une invitation reçue. Arbre `51021fc75c85552ad27e41aae0a492d99cf69855`.
- zm-zimlets 0001 (CVE-2026-137835) : la liste de messages de la zimlet Attach Mail échappe le nom (ou l'adresse)
  de l'expéditeur, comme elle échappait déjà le sujet et le fragment. La zimlet est livrée telle quelle, non
  minifiée, dans `zimbra-store` (`/opt/zimbra/zimlets/com_zimbra_attachmail.zip`) : l'essai A18 l'y lit. Nouvelle
  série, base `10.1.13` (`0d9e9362`), le dernier tag 10.1 du dépôt, celui que build.pl prenait ;
  `construire-zcs.sh` prend notre branche `zcsng/10.1.21` par `--git-overrides`. Arbre
  `9f7dbbb603186443d2914533b9b4a18937aaf318`.

Correctifs de l'agenda livré par courrier : un courrier d'agenda livré n'agit que dans les limites
de son From. Une réponse ne change que l'entrée du participant qu'il nomme ; sans utilisateur authentifié, une
invitation, une mise à jour ou une annulation n'agit sur un rendez-vous que si ce From est son organisateur. L'essai
A19 d'`essais/archive.py` lit une marque par patch dans `zimbrastore.jar`. Chaque patch a eu son essai, rouge sur le
paquet livré et vert avec le correctif.
- zm-mailbox 0060 (CVE-2026-93628) : un REPLY ou un COUNTER arrivé par courrier ne touche que le participant dont
  l'adresse est celle de son From ; `ParsedMessage.getFromAddress` ne rend une adresse que si le From en porte une
  seule. Le Sender n'est pas lu : DMARC ne contrôle que le From. Arbre `ee1149963ebc1b4f82c7963be6121a181b6c156f`.
- zm-mailbox 0061 (CVE-2026-93627) : un courrier livré sans utilisateur authentifié ne met à jour ou n'annule un
  rendez-vous que si son From est l'organisateur (`Message.senderIsOrganizer`), et la boîte elle-même sur un
  rendez-vous qu'elle organise (`senderIsAccount`). Arbre `c0510bdfeb7e0f7c3ecd6c3b2abd43a11ea12289`.
- zm-mailbox 0062 (CVE-2026-93629) : même règle pour l'ajout d'un rendez-vous neuf ; sinon l'invitation reste un
  message, sans rendez-vous, et la raison est écrite au journal. Arbre `0171c912a5c6666f1bb8f1d6d78702b20ba774c9`.

Correctifs qui demandent un compte (zm-mailbox 0080 à 0084). Chacun a eu son essai sur une VM d'essai, rouge sur le
paquet livré et vert avec le correctif ; l'essai A20 d'`essais/archive.py` lit une marque par patch dans `zimbrastore.jar`.
- zm-mailbox 0080 (CVE-2026-115785) : le test d'une source de données refuse une adresse portant un caractère de contrôle
  (`DataSourceManager.checkNoControlChars`), et `SmtpConnection` en refuse dans l'argument d'une commande.
  Arbre `e710b3fe541f16929e5835ed507216c7751adf3e`.
- zm-mailbox 0081 (CVE-2026-93636) : un terme de recherche GAL n'accepte qu'un nom d'attribut simple (une lettre, puis
  lettres, chiffres, tirets ou soulignés), car le nom entrait tel quel dans le filtre LDAP. Arbre `b311b961c7076e22075f9401adae806ef9bfa691`.
- zm-mailbox 0082 (CVE-2026-115786) : la taille d'un fichier « partagé avec moi » suit sa création, ses révisions et son retrait (la boîte la gardait). Arbre `678f82ef5113c9df9f21d10a4f6a4ce12e6c1524`.
- zm-mailbox 0083 (CVE-2026-137846) : un brouillon délégué vérifie le droit d'envoi sur le compte de l'adresse d'expéditeur,
  puis lit et envoie dans le contexte de l'appelant (entête Sender). Arbre `016ad6ae50588940c216207111993194de904b1d`.
- zm-mailbox 0084 (CVE-2026-137845) : le port d'une requête SOAP est celui du connecteur (`getLocalPort`), non celui de l'entête
  Host, de sorte qu'un mot de passe d'application n'ouvre plus une session web. Arbre `1ee9ffd2aa541d8667c073ef619a402f90de453b`
  (la série de c2-243 sans 0066 ni 0067 ; l'arbre final, avec les deux, est `e58ad37572612f7fe1948fa3cd77d0fbee02fcaf`).

Correctifs qui demandent un compte, côté client et HTML (zm-mailbox 0066 et 0067, zm-web-client 0022 à 0025). Chacun a eu
son essai rouge puis vert (JUnit, banc Nashorn ou essai statique) ; les marques sont lues par A16 (`zimbrastore.jar`) et A17
(le paquet du client web) d'`essais/archive.py`. Arbre de zm-mailbox après 0001 à 0067 puis 0080 à 0084 :
`e58ad37572612f7fe1948fa3cd77d0fbee02fcaf` (les 58 patchs, appliqués par `git am` sur `c80d2bbf`).
- zm-mailbox 0066 (CVE-2026-93633) : le texte d'un `<style>` est gardé d'un appel de `characters()` à l'autre et nettoyé une seule fois,
  en entier, à la fin de l'élément ; `stripUnwantedFunctions` retire les fonctions en une lecture linéaire (même règle que
  l'expression d'avant : rgb, media et and gardés). Le texte est nettoyé d'un bloc, sans tranches ni coupure aux caractères non ASCII. `STYLE_UNWANTED_FUNC`, l'import
  `SecureRandom` et `ASCII_DATA_VALUE` ne sont plus lus : le réglage `defangStyleUnwantedFunc` n'a plus d'effet. L'attendu de
  `testBug100966` (`bug_100966_op.txt`) est celui du correctif : les commentaires après le dernier caractère non ASCII partent
  comme le premier. Arbre `9f7fe7475504c6e4d61661260155a3e46e6d292a` (série de ga131 puis 0066).
- zm-mailbox 0067 (CVE-2026-93641, part serveur) : `ToXML` lit la notification de partage d'un message reçu (`ShareXmlCheck`) avant de
  l'écrire dans `<shr>` : le XML que le serveur écrit, identifiants de compte en UUID (une adresse pour un invité), lien en nombre,
  vue connue (`unknown` comprise), permissions en lettres, adresses valides ; sinon elle est omise, avec une ligne au journal.
- zm-web-client 0022 (CVE-2026-137841) : `getImageUrl` n'accepte qu'un nom de part simple, une image de Zimlet en http(s), data:image ou
  chemin commençant par `/` (sans espace, guillemet, chevron ni barre inverse, sur toute la valeur) et une miniature en base64 ;
  les deux gabarits qui l'écrivent dans `src=` l'encodent. Un chemin relatif sans `/` ne donne plus d'image. Arbre `59b25b614b2b42f41ae21f39f8ba231a5310237c`.
- zm-web-client 0023 (CVE-2026-137838) : le sujet, dans l'impression d'une conversation (`fn:escapeXml`). Arbre `818c9ca14419050fbaaee7ae32b3e96feabf7819`.
- zm-web-client 0024 (CVE-2026-137839, avec la part client de 93641) : les trois champs cachés de `shareInfo.tag` (`fn:escapeXml`) ; les lignes
  du nom du partageur et du dossier l'étaient déjà. Arbre `c3207c1050cdfaa63cc914e515d20ade7ee8b1b1`.
- zm-web-client 0025 (CVE-2026-137840) : le créateur d'un document, dans l'aperçu. Arbre de zm-web-client `d2c316547fc2c3846355e9e19815645511b8e229`.

La série `sources/zm-postfix/10.1.21` (GA 107, nouvelle) retire `-o disable_dns_lookups=yes` du transport
`smtp-amavis`, dans `master.cf.in` et `master.cf`. Postfix 3.10 avertit que ce paramètre disparaîtra. Il était déjà sans
effet : zmconfigd pose `smtp_dns_support_level` dans `main.cf` (`zimbraMtaSmtpDnsSupportLevel`, `enabled` par
défaut), et un `smtp_dns_support_level` non vide l'emporte sur `disable_dns_lookups` (`src/smtp/smtp.c`). Le
comportement reste donc exactement le même.
- Base `10.1.0` (`5cc85502`), le tag que build.pl prend pour ce dépôt ; arbre `80453612be6ba0f0e8ee20719368b1588351ab1e`.
- `construire-zcs.sh` prend la branche `fluid-ng/10.1.21` par `--git-overrides`, comme les autres dépôts patchés.

Contre-mesure de CVE-2026-114938 (GA 107) : une corruption mémoire dans le décodeur base64 accéléré de HotSpot, qui ne
joue que sur un processeur doté d'AVX-512 VBMI. mailboxd et les outils Java démarrent avec `-XX:-UseBASE64Intrinsics`.
`-XX:UseAVX=2` n'est pas pris : il couperait bien plus que ce décodeur.
- zm-mailbox 0036 : les valeurs par défaut de `mailboxd_java_options` et de `zimbra_zmjava_options` (`LC.java`)
  finissent par l'option. `zimbra_zmjava_options` sert à `zmjava` et `zmjavaext`, donc à `zmprov`, `zmmailbox` et au
  milter ; `imapd_java_options` (vide, imapd à part) n'est pas touché. Arbre `2591bdf988e905d153dcda8eb54cf5b99cf19dda`.
- zm-build 0020 : `addJDK17Options` (zmsetup.pl), qu'applyConfig passe à l'installation comme à la mise à jour,
  ajoute l'option aux deux clés quand elle n'est pas déjà un mot de la valeur ; le reste de la valeur ne change pas.
  Une installation existante, dont localconfig écrit les deux clés en entier, la reçoit ainsi. Une valeur qui pose
  `-XX:+UseBASE64Intrinsics` la reçoit après, et c'est la dernière qui compte ; le journal de zmsetup le dit. Arbre
  `d1562a0c6b45fccc1b74ccaa92166dbced976ba8`.

Storable n'a pas de patch : la recette `perl-storable` est dans la section « RHEL6 only » de `build-order`. Sur
Ubuntu, c'est le Storable de la Perl d'Ubuntu qui sert (3.23 en jammy, 3.32 en noble), que suit Ubuntu.

**Les paquets retirés restent sur un serveur mis à jour.** Une mise à jour ne désinstalle ni amavis-logwatch,
postfix-logwatch et prepflog, ni zimbra-libart, zimbra-libpng et zimbra-freetype : rien ne les remplace, et aucun
Conflicts ne les chasse. Rien ne dépend plus d'eux non plus. Installés par apt comme dépendances, ce qui devrait être
le cas sous `install.sh` (à vérifier sur la VM), ils sont alors proposés par `apt autoremove`.

La clé du dépôt apt de Zimbra est `254F9170B966D193D6BAD300D5CEF8BF9BE6ED79` (sous-clé de signature
`5234D2B73B6996C7`). L'`install.sh` de l'archive GA la demande à un serveur de clés par son identifiant court
`9BE6ED79`, soit 32 bits : un identifiant court se forge. Depuis le patch 0005, notre archive livre notre clé,
et celle de Zimbra pour le mode `miroir-zimbra` (« Dépôt apt »).

Taille du dépôt apt de Zimbra, toutes versions comprises, mesurée le 2026-11-07 :

| Dépôt | 22.04 | 24.04 |
|---|---|---|
| `87` | 9 paquets, 820 Mo | 11 paquets, 549 Mo |
| `1000` | 1 paquet, 9 Mo | aucun |
| `1010` | 365 paquets, 1 394 Mo | 307 paquets, 948 Mo |
| `onlyoffice-1010` | 4 paquets, 2 100 Mo | 3 paquets, 1 575 Mo |

Soit environ 7,4 Go. Zimbra publie aussi les paquets sources des paquets tiers (`deb-src` : 223 pour 22.04,
179 pour 24.04 dans `1010`). Les mirer, c'est pouvoir reconstruire OpenSSL ou nginx nous-mêmes le jour où l'amont
traîne sur une CVE, ou disparaît.

Ubuntu reste une dépendance assumée : images de base, paquets système, archive de sécurité. On l'épingle par date et
par empreinte, comme toute distribution sur laquelle on s'appuie.

## Les miroirs

Sur la machine de construction, dans `/srv/zcs-ng/miroir/` par exemple, en attendant leur hébergement définitif. Trois outils de
`outils/miroir/`, en Python sans dépendance, qui ont la même règle : **une synchronisation n'efface et ne remplace
jamais rien.** Ce que l'amont réécrit est gardé à part et signalé une fois.

| Outil | Ce qu'il tient | Ce qu'il refuse |
|---|---|---|
| `git.py` | les 188 dépôts publics de l'organisation `Zimbra`, forks compris, toutes branches et tags ; avec `--isoles`, les dépôts hors de l'organisation dont la construction a besoin (`nviennot/nginx-tcp-keepalive` ; `kohlschutter/junixsocket`, le seul dépôt de build hors Zimbra, remote `gh-ks`) | une branche réécrite ou un tag déplacé : le nôtre reste, celui de l'amont va sous `refs/fluid-ng/rejete/<passe>/` (`refs/zcsng/rejete/<passe>/` avant le renommage : ceux-là restent tels que publiés, et sont lus aussi) ; un propriétaire ou un nom qui n'est pas un nom simple |
| `apt.py` | les dépôts `87`, `1000`, `1010`, `onlyoffice-1010`, pour `jammy` et `noble`, binaires et sources ; avec `--index-seuls`, les index signés sans aucun fichier du pool (ce que lit C5 de `controler.py`) | un `InRelease` qui n'est pas signé par l'empreinte épinglée, ou qui porte du texte hors du bloc signé ; un index ou un fichier dont l'empreinte ne correspond pas ; un chemin qui sort de `pool/` |
| `fichiers.py` | les fichiers isolés de `fichiers.json` : jars d'amorçage, OpenJDK, base ClamAV, Document Server, sources épinglées des recettes ; une source prise sur git est l'archive tar d'un commit, faite depuis le miroir git (`--git`) | un fichier dont l'empreinte change ; un commit absent |

Chaque passe ajoute ce qui a changé à `journal.jsonl`. Le miroir apt garde les index signés de chaque passe
(`<dépôt>/instantanes/<passe>/`), et se sert tel quel, apt y vérifiant toujours la signature de Zimbra.

Les miroirs sont publiés en lecture seule, chaque nuit pour git :

| Adresse | Contenu |
|---|---|
| `https://miroir.eyona.com/git/Zimbra/<dépôt>.git` | les dépôts git, en HTTP « smart » depuis le 2026-11-08 (lecture seule : clonez avec un git ordinaire, en HTTP « smart » ; une copie fichier par fichier (`wget -r`) ou un clone « dumb » fait bannir l'adresse quatre heures) ; les dépôts isolés sous `git/<propriétaire>/<dépôt>.git` |
| `https://miroir.eyona.com/apt-zimbra/<dépôt>/` | le dépôt apt de Zimbra, signé par Zimbra : `deb [arch=amd64 signed-by=…] https://miroir.eyona.com/apt-zimbra/1010 noble zimbra` |
| `https://miroir.eyona.com/fichiers/` | les fichiers isolés épinglés, avec `epingles.json` |
| `https://apt.eyona.com/` | notre dépôt apt, quand nos paquets seront signés |

**Clé du dépôt apt** : `outils/depot/zcs-ng-apt.asc`, « zcs-ng (dépôt apt) <zcs-ng@eyona.com> », créée le
2026-11-08.

| | Empreinte | Usage | Expire |
|---|---|---|---|
| Clé principale | `32FD EA8E 693E 0A52 3394  D860 7E78 6603 F8B6 6473` | certifier seulement, gardée hors ligne | 2029-11-06 |
| Sous-clé | `DB99 4BDD FB9B 10D7 E85E  5864 1247 35B4 46AB C52D` | signer le dépôt | 2028-11-06 |

La machine qui signe n'a que la sous-clé. Une sous-clé compromise se révoque avec la clé principale, qui en émet une
nouvelle : les serveurs gardent la même empreinte principale dans leur `signed-by`. Avant chaque expiration, la clé
principale prolonge la sous-clé, et la clé publique est republiée.

**Sous-clé d'essai.** Une seconde sous-clé de signature, `4BEB F761 F986 9708 A4AD  BD39 13F5 FC8F 0FA4 9B92`
(expire le 2027-11-11, sans phrase de passe), signe les dépôts d'essai, et eux seuls. Par décision du mainteneur, elle
n'est pas dans `outils/depot/zcs-ng-apt.asc` : un serveur de production ne croit que DB99…, et refuse tout ce
qu'elle signe. La clé publique qui la porte, avec la principale et DB99…, est
`outils/depot/essais/fluid-ng-apt-essai.asc`. Seules les machines d'essai la reçoivent ; elle n'entre dans aucune
archive.

**Cloner en HTTP/1.1.** En HTTP/2, le clonage « dumb » d'un dépôt d'une certaine taille se fige : constaté le
2026-11-07, le `.pack` n'est jamais demandé. En HTTP/1.1, il passe en quelques secondes :

```sh
git config --global http.https://miroir.eyona.com/.version HTTP/1.1
```

Le frontal doit aussi servir ce nom en HTTP/1.1 seulement, pour que les autres n'aient rien à régler.

**Construire depuis un miroir local.** En « dumb », chaque objet en vrac est une requête, et un `404` précède
souvent le paquet. Cloner beaucoup de dépôts d'un coup peut ressembler à un robot pour la protection d'un site : peu de clones à la
fois, en HTTP « smart » (un clone de `packages`, 25 Mo, se fait en trois requêtes, sans `404`). Pour une construction,
on garde donc un miroir
local (`outils/miroir/git.py` le tire, ou on copie celui d'une machine qui l'a), qu'on donne à
`construire-archives.sh` :

```sh
FLUIDNG_MIROIR_GIT=/srv/travail/miroir-git bash outils/conteneur/construire-archives.sh <arbre fluid-ng> <travail> <n°> noble jammy
```

La préparation des sources clone alors depuis `$FLUIDNG_MIROIR_GIT/Zimbra`. Le répertoire est monté en lecture seule
dans le conteneur, où build.pl prend tous les dépôts Zimbra. `construire-zcs.sh` redirige aussi `gh-ks` (le seul
dépôt hors Zimbra, `kohlschutter/junixsocket`) vers `$FLUIDNG_MIROIR_GIT/kohlschutter`, et l'épingle au commit du tag
`junixsocket-parent-2.0.4` (`9c9cd39…`, 2014-11-30) : le miroir doit donc contenir `kohlschutter/junixsocket.git`
(`git.py --isoles kohlschutter/junixsocket`), sans quoi la construction s'arrête. Une construction n'a alors plus
besoin du réseau pour ses dépôts git — avant ce correctif, junixsocket était cloné depuis GitHub à chaque build,
GA comprise.

**Les deux séries en parallèle.** Une construction prend l'essentiel de la mémoire d'une machine de 8 à 12 Go : là,
`construire-archives.sh` construit les distributions l'une après l'autre. Avec deux distributions et une mémoire
(`MemTotal`) d'au moins `FLUIDNG_SERIES_SEUIL_GIO` Gio, les deux conteneurs tournent ensemble. Le seuil vaut 24 par
défaut, fixé sur la mesure de l'essai ci-dessous : les deux conteneurs ensemble ont eu un `memory.peak` de 10,0 Gio au
plus, et la machine n'a jamais dépassé 8,3 Gio utilisés. Les préparations et les images restent
l'une après l'autre, avant les conteneurs. `FLUIDNG_SERIES=parallele` ou `sequentiel` force le mode, que la sortie
annonce en tête (« series: … »). Les deux constructions ne partagent rien de ce qu'elles écrivent : chaque série a
son espace de travail (sources, caches, `BUILDS`), son conteneur `fluid-ng-build-<série>`, son journal, sa sortie
`<série>.sortie`, recopiée dans l'ordre demandé, et son `<série>.fin`. Un verrou par série et par utilisateur refuse
une seconde construction de la même série (code 2), que `--replace` aurait tuée sans rien dire. INT, TERM et HUP
arrêtent l'étape en cours et les conteneurs, par leur nom, puis écrivent les `.fin`.

**Une image déjà là.** Par défaut, chaque série construit son image (`podman build -t fluid-ng-build-<série>`), comme
avant. `FLUIDNG_IMAGE_ATTENDUE_NOBLE` et `FLUIDNG_IMAGE_ATTENDUE_JAMMY` donnent l'ID d'une image (12 à 64 chiffres
hexadécimaux, `sha256:` admis) : la série ne construit alors aucune image. Celle qui porte le tag
`fluid-ng-build-<série>` doit déjà avoir cet ID, et son conteneur tourne sur cet ID, pas sur le tag. Le contrôle se fait
pour toutes les séries avant la première préparation : une image absente ou d'un autre ID arrête tout, code 2, sans
rien construire. C'est le cas d'une image copiée d'une autre machine par `podman save` et `podman load` : elle garde
son ID, mais pas le cache de sa construction. Reconstruite, elle sortirait d'un nouvel `apt-get`, donc une autre
image, ou aucune sans réseau.

**Les noms d'avant.** Avant le renommage, ces réglages s'appelaient `ZCSNG_MIROIR_GIT`, `ZCSNG_SERIES`,
`ZCSNG_SERIES_SEUIL_GIO` et `ZCSNG_IMAGE_ATTENDUE_<SÉRIE>` ; dans le conteneur, `ZCSNG_GIT_ZIMBRA`, `ZCSNG_GIT_KS` et
`ZCSNG_BUILD_NO`. Jusqu'à la prochaine construction complète, les outils lisent un nom d'avant quand le neuf manque, et
le disent sur la sortie d'erreur (`ZCSNG_SERIES: former name, read as FLUIDNG_SERIES`) ; quand les deux sont posés, le
neuf l'emporte. `ZCSNG_PKG_SUFFIX` garde son nom : les correctifs Zimbra de `sources/` le lisent. `ZCSNG_BUILD_NO` aussi, lu par
`zm-web-client` 0027 : `construire-zcs.sh` le donne depuis `FLUIDNG_BUILD_NO` (même défaut que `--build-no`), et il reste quand la
lecture des noms d'avant prendra fin (`garde-sde.sh`, 8d).

`outils/conteneur/essais/series-paralleles.sh` joue ces cas avec un faux podman. `essais/paralleles-repro.sh`
construit deux fois le même arbre au même numéro sur la machine, en série puis ensemble. Il le fait sur les images
copiées de la machine du témoin, dont il exige les deux ID, relève la mémoire et compare les archives de chaque série
par `essais/comparer-archives.py` :
- les 16 paquets d'epoch identiques au bit près ;
- les autres `.deb` sans écart de contenu, ou aux heures seules : chaque fichier différent est un zip (reconnu à ses
  octets, `.nar` compris), aux mêmes membres dans le même ordre et aux mêmes contenus, dont seules les heures changent ;
  dans un `.nar`, le `history.xml` ne change que par ses attributs `lastModified`, des heures en chiffres
  hexadécimaux. `md5sums` est lu comme une table chemin → empreinte, quel que soit l'ordre de ses lignes (il peut être
  trié par empreinte) : mêmes chemins des deux côtés, aucun en double, une empreinte changée pour ces fichiers
  seulement. Ce sont des heures d'horloge, que deux constructions séquentielles donnent aussi ;
- les fichiers hors `.deb` identiques. `Packages` est comparé sans ses champs d'empreinte et de taille, un `.changes`
  sans les lignes de son `.buildinfo`.

L'empreinte de l'archive `.tgz` n'est pas un critère : `tar` y garde les dates de la construction et l'ordre du
répertoire.

**D'une machine à l'autre.** Sur le même arbre, deux machines de construction donnaient encore d'autres octets, pour
trois causes :
- **le nom de la machine.** Par défaut, `build.pl` prend `Net::Domain::hostfqdn`. Il l'écrit dans `zimbrastore.jar`
  (`BuildInfoGenerated`) et dans cinq fichiers de `zimbra-ldap` : `zimbra.ldif`, `zimbra.schema`,
  `zimbra_defaultcos.ldif`, `zimbra_defaultexternalcos.ldif` et `zimbra_globalconfig.ldif`. `construire-zcs.sh` lui
  donne `--build-hostname=build.fluid-ng.invalid`, un nom du domaine réservé `.invalid` (RFC 2606), qui ne se résout
  nulle part ;
- **un `SOURCE_DATE_EPOCH` dans le futur.** C'est la date de commit la plus récente des sources préparées, donc la
  ligne `Date:` d'un patch (`git am --committer-date-is-author-date`). dpkg ne ramène à `SOURCE_DATE_EPOCH` que les
  dates plus récentes que lui. Avec une `Date:` écrite à la main en avance sur l'horloge, les fichiers écrits pendant
  la construction gardent l'heure de l'horloge. `construire-zcs.sh` refuse alors de construire (code 2). Il dit le
  dépôt et le commit en cause, les deux heures en UTC et quoi faire. Un `SOURCE_DATE_EPOCH` posé de l'extérieur
  passe la même garde. La `Date:` d'un patch doit être une heure passée ; la changer ne change pas son `arbre`.

  **Un correctif de zm-timezones repris de l'amont prend la date de son import chez nous**, pas celle de l'amont.
  La version de `zimbra-timezone-data` est `4.0.0.<date du dernier commit de zm-timezones>`. Une `Date:` d'amont plus
  ancienne que notre dernier patch fait donc descendre le paquet. Le 2026-12-04, le patch 0002 (tzdata2026f), daté
  du 30-10, donnait 4.0.0.1793337383. Notre 0001 du 09-11 avait donné 4.0.0.1794232800 à la GA 113. `full-upgrade`
  a refusé l'archive. Seule la `Date:` change : l'auteur, la ligne `cherry picked from` et le contenu restent.
  `assembler.py --precedente` refuse désormais un tel paquet à l'envoi (« Assembler ce qu'on publie »).
  Essai : `essais/garde-sde.sh`, dans un conteneur jetable de l'image (9 points). Le même essai sur le script
  d'avant échoue sur ses 5 points de la garde et de l'appel de `build.pl` ;
- **l'ordre des sprites.** L'assemblage des images de zm-ajax et de zm-admin-ajax (`ImageMerger`) prenait les images
  de chaque répertoire dans l'ordre où le système de fichiers les liste (`File.listFiles`). D'où d'autres sprites,
  d'autres positions et un autre ordre des règles CSS, donc une autre empreinte de cache-buster. Les deux dépôts ont
  désormais leur série (`sources/zm-ajax`, `sources/zm-admin-ajax`, un même patch) : les images de chaque
  répertoire sont triées par nom, octet par octet. Les répertoires arrivaient déjà triés, car le `DirectoryScanner`
  d'ant trie ce qu'il rend. La règle qui gagne entre deux images du même nom ne change donc pas.

  Essai : `essais/tri-images/tri-images.sh`. Il prépare les quatre dépôts comme `preparer-sources.sh`, puis copie
  deux fois les images sur un tmpfs, avec les entrées de chaque répertoire créées en ordres inverses. Il passe
  l'assemblage, avant et après le patch, par la vraie `ImageMergerTask`, avec le Java, l'ant et le commons-cli de
  l'image. Mesures du 2026-11-11, mêmes résultats sur les images noble et jammy, aux sorties identiques :
  - avant le patch, 59 des 72 fichiers du client web et les 8 de la console diffèrent entre les deux ordres ;
  - après, aucun ;
  - le rendu de chaque sélecteur (la règle qui gagne, sa disposition, sa taille, les pixels montrés) reste le même
    avant et après, et le même que dans la GA.9, pour les 20 feuilles CSS (688 sélecteurs pour `img/images.css` du
    client web, 534 pour la console) ;
  - un témoin où une règle en gagne une autre est vu.

  Le jar publié prend la date d'auteur du dernier commit (`set-dev-version` de zm-zcs) : `zm-ajax-10.1.21.<date>.jar`
  suit donc la `Date:` du patch.

**Les bundles.** Ce sont les paquets de `FOSS_package_list.pl` (zimbra-core, zimbra-store…), dont la version porte le
numéro de GA. Leurs scripts (`instructions/bundling-scripts/zimbra-*.sh`) produisent deux listes dans l'ordre où le
système de fichiers liste chaque répertoire :
- les lignes de `md5sums`, par `find | xargs md5sum`, dans dnscache, imapd, ldap, mta, proxy, snmp et store ;
- la partie de `Depends` que zimbra-core et zimbra-store calculent par un `find` sur `zm-packages/` : les
  `zimbra-common-*` pour l'un, les `zimbra-mbox-*` pour l'autre.

D'une machine à l'autre, les mêmes lignes sortaient donc dans un autre ordre. Le patch 0017 de zm-build trie les deux
listes par `LC_ALL=C sort`. Le `md5sums` de zimbra-core était déjà trié (`sort`) ; il l'est désormais en locale C. Les
fonctions RPM ne changent pas.

L'ordre de `Depends` ne porte aucun sens :
- les entrées sont des noms de paquets joints par des virgules, qui valent « et », sans alternative `|` ;
- l'installeur (`packages.sh`) parcourt ces listes dans l'ordre, en profondeur, chaque dépendance avant le paquet
  qui en dépend. L'ordre ne fixe donc que celui de paquets indépendants les uns des autres, dans les arguments de
  `dpkg -i` ;
- ces paquets ne partagent aucun fichier (relevé sur la GA.9 : hors répertoires, aucun des 6 273 chemins n'est dans
  deux des 25 paquets) ;
- leurs `preinst` sont vides. Trois `postinst` seulement ne le sont pas : celui de `zimbra-common-core-libs`, dans la
  liste de zimbra-core, et ceux des deux war, dans la liste de zimbra-store. L'installeur commence toujours par
  zimbra-core (`INSTALL_PACKAGES`), et les deux war ont le même script. L'ordre à l'intérieur d'une liste ne change
  donc rien à ce que font ces scripts.

Cet ordre changeait d'ailleurs déjà d'une machine à l'autre.

Essai : `essais/tri-bundles.sh`, dans un conteneur jetable de l'image, avec un tmpfs. Il prépare zm-build comme
`preparer-sources.sh`, avant 0017 et avec. Pour chacun des huit bundles qui écrivent un `md5sums`, il lance la vraie
`CreateDebianPackage` sur deux copies d'une même arborescence et d'un même `zm-packages/`, aux entrées créées en
ordres inverses. Mesures du 2026-11-11, 52 points sur jammy comme sur noble :
- avant, `md5sums` (sauf celui de zimbra-core) et le `Depends` de zimbra-core et de zimbra-store changent avec
  l'ordre ;
- après, `md5sums`, `control` et le `.deb` entier sont identiques dans les deux ordres ;
- après, on retrouve les mêmes lignes et les mêmes entrées qu'avant, les entrées du gabarit en tête et dans leur
  ordre ; les scripts du mainteneur et `data.tar` ne changent pas.

**Les archives des bundles.** zimbra-core et zimbra-store livrent 38 archives zip (relevé sur la GA.9) : 7 dans core,
dont un `.nar`, et 31 dans store, dont les 17 zimlets. Leurs membres portaient l'heure de l'horloge de la
construction. Le `history.xml` du `.nar`, l'historique de compilation de cpptasks, porte les mêmes heures, en
millisecondes hexadécimales. Les 16 paquets d'epoch n'ont pas ce problème : `dh_strip_nondeterminism` normalise leurs
archives. Les bundles, eux, sortent de `dpkg-deb -b` seul.

Le patch 0018 de zm-build ajoute `instructions/bundling-scripts/normalize-archives.pl`. `CreateDebianPackage` de
zimbra-core et de zimbra-store l'appelle sur l'arborescence du paquet, avant `md5sums`. Il ne fait rien si
`SOURCE_DATE_EPOCH` n'est pas un entier : une construction de développement garde le comportement de l'amont. Sinon :
- les `*.jar`, `*.war` et `*.zip` passent par `File::StripNondeterminism`, la bibliothèque de dh, avec
  `SOURCE_DATE_EPOCH` pour heure :
  - chaque membre prend cette heure ;
  - les membres sont triés par nom, `META-INF/MANIFEST.MF` en tête d'un jar ;
  - leurs droits Unix passent à 644 ou 755 ;
  - les champs d'heure supplémentaires sont normalisés ;
  - dans un jar, le manifeste perd ses lignes `Built-By` et `Bnd-LastModified`.

  Un jar signé reste tel quel, comme chez dh ;
- le `.nar` passe par le normaliseur zip de la même bibliothèque. Dans son `history.xml`, chaque `lastModified`
  devient `SOURCE_DATE_EPOCH` en millisecondes, en hexadécimal ;
- sans la bibliothèque, ou devant une archive illisible, le paquet n'est pas construit.

Le contenu des membres ne change pas, à deux exceptions près :
- **le manifeste de quatre jar tiers** : `commons-csv-1.2`, `commons-pool2-2.4.2`, `jedis-2.9.0` et
  `openid4java-1.0.0`. Les trois premiers sont aussi livrés par zimbra-common-core-libs, que dh normalise : les deux
  copies ont désormais les mêmes octets ;
- **`history.xml`**. Seule la compilation incrémentale de cpptasks le lit. zm-build livre le `.so` à part, et rien
  ne lit le `.nar`.

Rien ne change pour les zimlets déployées. `ZimletUtil` (zm-mailbox) écrit chaque membre déplié par un
`FileOutputStream`, sans reprendre son heure : les fichiers déployés ont l'heure du déploiement, comme avant.

Essai : `essais/normaliser-bundles.sh`, dans un conteneur jetable de l'image. Il prépare zm-build comme
`preparer-sources.sh`, avant 0018 et avec. Il prend trois paquets d'une GA : zimbra-core, zimbra-store et
zimbra-common-core-libs. Il prend aussi le `SOURCE_DATE_EPOCH` que dh a utilisé pour ce dernier : l'heure la plus
récente de ses fichiers, puisque dpkg y ramène les heures plus récentes. Une seconde copie des arborescences de core
et de store a ses archives décalées de 4 723 secondes, comme une construction faite à une autre heure : l'heure DOS de
chaque membre et les `lastModified` de `history.xml`. La vraie `CreateDebianPackage` tourne sur les deux copies,
avant 0018 et avec.

Mesures du 2026-11-11 sur les paquets noble de la GA.9, 31 points sur jammy comme sur noble :
- avant, les deux copies donnent deux `.deb` différents ; après, le même `.deb` ;
- après, comparé à la GA :
  - les fichiers hors des archives sont inchangés ;
  - chaque archive garde ses membres et leurs contenus, sauf les lignes de manifeste et les heures de `history.xml`
    décrites plus haut ;
  - chaque membre est à `SOURCE_DATE_EPOCH`, trié, en 644 ou 755 ;
  - `unzip -t` passe ;
  - java lit chaque archive : son répertoire central, le manifeste d'un jar, chaque membre et son CRC ;
  - `md5sums` correspond aux fichiers normalisés ;
- après, les trois jar communs avec zimbra-common-core-libs sont identiques à ceux que dh y a normalisés ;
- le script seul ne change rien sans `SOURCE_DATE_EPOCH` entier, ni à un second passage. Il s'arrête sans la
  bibliothèque ;
- une archive tronquée arrête le paquet, pour core comme pour store.

Comparées à part, les archives normalisées sont les mêmes avec la bibliothèque de jammy (1.13.0) et celle de noble
(1.13.1).

**La preuve entre deux machines** : `essais/machines-repro.sh`, en deux temps.
- `construire`, sur chacune des deux machines : le même tar au même numéro, sur les mêmes images copiées, dont il
  exige les deux ID. Avant de construire, il vérifie que le miroir git donne chaque base de `sources/` à son
  `base-commit`, dont `33df2daa` (zm-ajax) et `6e2d28a7` (zm-admin-ajax), et junixsocket à son tag. Il garde ensuite
  le résultat : les deux archives, les listes du cache-buster, les noms de la machine, les références du miroir et ce
  que la construction a téléchargé dans ses caches (ivy, `~/.zcs-deps`).
- `comparer`, sur l'une des deux, avec le résultat de l'autre. Il exige les mêmes commit, tar, numéro, images et
  `SOURCE_DATE_EPOCH`, et deux noms de machine différents. Pour chaque série :
  - `comparer-archives.py` sans écart ;
  - les mêmes listes du cache-buster ;
  - les paquets de chaque côté passés par `essais/machines-debs.py`. Aucun nom de l'une ou l'autre machine ne doit
    rester, dans aucun fichier, les membres des zip compris sur deux niveaux. `build.fluid-ng.invalid` doit être aux
    six endroits et nulle part ailleurs. L'assemblage trié doit être dans les jars de zm-ajax et de zm-admin-ajax du
    client web et de la console.

  Les références du miroir et le contenu des caches sont relevés sans critère. En cas d'écart, ils disent si les deux
  constructions ont reçu les mêmes entrées.

Les deux constructions portent le même numéro de GA. D'un numéro à l'autre, c'est la section suivante.

**L'étiquette de la GA.** Les paquets que `pkg-build.pl` versionne par la date de leur commit gardent leur version
d'une GA à l'autre quand leurs sources ne changent pas. Leurs octets doivent donc rester les mêmes : le dépôt ne
remplace jamais un paquet publié. Cinq d'entre eux portaient pourtant l'étiquette `10.1.21_GA_<n>`, et changeaient
avec le seul numéro : `zimbra-common-core-jar`, `zimbra-common-core-libs`, `zimbra-mbox-store-libs`,
`zimbra-mbox-admin-console-war` et `zimbra-mbox-webclient-war`. Elle en est retirée :

| Où était l'étiquette | Ce qu'il y a maintenant | Série |
|---|---|---|
| `Implementation-Version` des manifestes : jars de zm-mailbox (`build-common.xml`), et de zm-ajax, zm-admin-ajax, zm-taglib, zm-charset (`ant-global.xml`) | `10.1.21`, comme `Specification-Version` | zm-mailbox 0034 ; zm-zcs 0001 (nouvelle série, base `10.1.0`, `construire-zcs.sh` prend notre branche) |
| `BuildInfoGenerated` (zimbrastore.jar) : `VERSION`, `BUILDNUM` | `10.1.21`, vide | zm-mailbox 0034 |
| `CLIENT_VERSION` de `ZmSettings.js`, donc des agrégats `Startup1_2_all.js` et `NewWindow_2_all.js` | `10.1.21` | zm-web-client 0003 |

Le numéro est dans `/opt/zimbra/.fluidng-version`, un fichier de `zimbra-core`, dont la version change à chaque GA
(zm-build 0019). Il tient en une ligne, `10.1.21_GA_<n>`, en `root:root 0644`. Ce n'est pas un conffile : chaque
mise à jour le remplace, la purge le retire. `zimbra-core.sh` refuse de construire si la valeur n'a pas cette
forme, ou si le fichier ne peut être écrit. `BuildInfo` le lit une fois, au chargement de la classe, à côté de
`.platform`. `zimbra-core` pose aussi la même ligne sous le nom du fichier d'avant le renommage, `.zcsng-version`
(zm-build 0042) : `BuildInfo` ne le lit que si `.fluidng-version` ne donne pas de version (zm-mailbox 0088). Un
fichier n'en donne pas s'il manque, est illisible, ou n'est pas `<major>.<minor>.<micro>_GA_<n>` pour la version du
jar. Si aucun n'en donne, `BuildInfo` garde les valeurs du jar ; il ne s'arrête jamais pour eux. Tout ce qui lit
`BuildInfo.VERSION` dit donc la même chose qu'avant : `GetVersionInfo`, les
bannières IMAP, POP et LMTP, l'ID IMAP, `X-Mailer`, le journal de démarrage. Le client web prend son `CLIENT_VERSION`
dans la version que renvoie `GetInfo`, quand elle a cette forme et la même `<major>.<minor>.<micro>` que lui :
« À propos » dit `10.1.21_GA_<n>`. Sinon il garde la sienne, `10.1.21`. Le rechargement proposé après une mise à
jour suit `FULL_VERSION`, qui change avec le numéro. `zmcontrol -v` et `zimbraServerVersion` lisent la version du
paquet `zimbra-core` (dpkg, `.install_history`) : ils ne changent pas.

Pendant une mise à jour, le fichier et les jars ne sont pas remplacés au même moment. Zimbra est alors arrêté, par
`prepare-upgrade` et par `install.sh` lui-même (`shutDownSystem`) : aucun mailboxd ne sert `GetVersionInfo` entre
les deux. Un ancien jar lu avec le nouveau fichier garde son étiquette ; un nouveau jar sans le fichier dit
`10.1.21`. Le démarrage de fin de mise à jour relit le fichier.

Essai : `essais/etiquette-ga/etiquette-ga.sh <src> <debs> [<keep>]`, dans un conteneur jetable de l'image (67
points, noble et jammy). Il prend les quatre dépôts que laisse `preparer-sources.sh`, et compare la série au commit
d'avant le correctif d'étiquette de chaque dépôt, trouvé par son sujet (la série continue après lui) :
- les vraies cibles ant (`generate-buildinfo`, `zimbra-jar` de `build-common.xml` et d'`ant-global.xml`, `settings`
  du client web), aux numéros 99 et 100, sans ivy : le témoin change d'un numéro à l'autre, la série non ;
- le bloc de `zimbra-core.sh` (0019 et 0042 : les deux fichiers), sans `set -e` comme le script, et le `.deb` qu'en
  fait `dpkg-deb --root-owner-group` ;
- `BuildInfo`, compilé contre les jars d'une GA, sur 17 états de `.fluidng-version` (absent, bon, sans fin de ligne,
  64 et 65 octets, neuf formes refusées, répertoire, illisible), `.zcsng-version` seul, et les deux moments de la
  mise à jour ;
- `_getClientVersion`, par jjs.

Essai des deux noms : `essais/etiquette-ga/lecture-version.sh <zm-mailbox> <debs>`, dans un conteneur jetable d'une
image JDK 17 (33 points). Il compile le `BuildInfo.java` d'un arbre zm-mailbox contre les jars d'une GA, et joue
`.fluidng-version` seul, les deux fichiers, les neuf formes refusées, 64 et 65 octets, un répertoire et un fichier
illisible, avec et sans un bon `.zcsng-version`. Au commit d'avant 0088, 30 points échouent ; à la pointe, aucun.

Restent, après relecture : deux constructions du même commit aux numéros n et n+1 sur une machine (les 16 paquets
versionnés par date aux mêmes octets, les `web.xml` identiques), la preuve entre deux machines, et la VM.

**Sources hors git, à la construction.** Tout n'arrive pas par git. `build.pl` et les constructions ant ont encore
besoin de jars et d'artefacts tiers, pris ailleurs :

| Source | Ce qu'elle apporte | État |
|---|---|---|
| `files.zimbra.com/repository/…` (jars) | six jars d'amorçage que `build.pl` `wget` dans `~/.zcs-deps` **s'ils manquent** : `ant-1.7.0-ziputil-patched`, `ant-contrib-1.0b1`, `jruby-complete-1.6.3`, `applet/plugin.jar`, `servlet-api-3.1`, `unboundid-ldapsdk-2.3.5-se` | déjà dans `fichiers.json` (empreintes épinglées) ; mais le build les prend chez Zimbra tant que `~/.zcs-deps` n'est pas pré-rempli depuis le miroir |
| `files.zimbra.com` (ivy) | résolveur ivy principal (`--build-thirdparty-server`, `build-ivysettings.xml`) : le dépôt de jars tiers de Zimbra | mis en cache dans `~/.ivy2` ; la fermeture ivy complète n'est pas encore tirée au miroir |
| `repo1.maven.org` (ivy) | Maven Central, résolveur de secours pour les bibliothèques standard | idem `~/.ivy2` |
| `maven.repository.redhat.com/ga/` (ivy) | `xerces:xercesImpl:2.9.1-patch-01` (résolveur `maven-redhat`) | idem `~/.ivy2` |
| `files.zimbra.com/downloads/…` | OpenJDK (remplacé par Corretto, cf. inventaire-tiers), base ClamAV | dans `fichiers.json` |

Le `yarn.lock` de `tiny_mce/tinymce-4.9.11` est celui de l'amont (son `Jenkinsfile`) ; notre construction ne lance
ni `yarn` ni `npm` (tinymce est fourni construit). Reste ouvert, pour « tout chez nous » et la reproductibilité : la
construction s'appuie sur des caches `~/.zcs-deps` et `~/.ivy2` **tièdes**, remplis une fois depuis `files.zimbra.com`
et Maven. Les y pré-remplir depuis notre miroir (et tirer toute la fermeture ivy) est un chantier à part.

Les paquets sources du dépôt apt de Zimbra contiennent, pour chaque paquet tiers, le tarball de l'auteur tel que
la recette l'a pris (`zimbra-<nom>_<version>.orig.tar.gz`). Le comparer au tarball que publie l'auteur, c'est
vérifier que la source n'a pas été altérée en route. Exception : quand la recette assemble son arbre, l'orig est
cet arbre. Celui de `zimbra-nginx` réunit nginx, le module TCP keepalive et `zmmodules` ; il n'est pas le tarball
de nginx.org, et on le compare fichier par fichier à ce que notre recette assemble.

## Construire tous les paquets

L'archive qu'on construit aujourd'hui prend ses paquets tiers (OpenSSL, nginx, OpenLDAP, Postfix, MariaDB,
OpenJDK…) dans le dépôt apt de Zimbra. Pour ne plus en dépendre, on les construit nous-mêmes, avec les recettes de
`packages` :

1. **Recettes** : notre branche de `packages`, issue du miroir. Chaque source y est épinglée par son SHA-256.
2. **Sources** : servies par nos miroirs, déposées dans le répertoire `src` de la recette avant `make`. La recette
   ne télécharge donc rien. Celles que nos patchs déclarent (`psrc_extra`) ou changent (`psrc_file` de nginx et de
   cluebringer), et celles que Zimbra ne publie pas en paquet source (OpenJDK, construit en binaire seul ; perl-ldap
   0.65, de `perl-net-ldap`), sont épinglées dans `outils/miroir/fichiers.json` et prises là, pas dans le paquet
   source de Zimbra (celle de cluebringer est ce paquet source même, natif, sans `.orig`) ; une source déjà
   présente doit correspondre à son épingle, sinon la recette n'est pas construite. Une source prise sur git est
   l'archive tar, non compressée, d'un commit : le commit en garantit le contenu, et la sortie tar de git ne dépend
   pas de sa version (même empreinte avec git 2.34, 2.43 et 2.54), ce qui n'est pas garanti pour sa compression
   (git 2.38 a changé de gzip).
3. **Dépendances de construction** : les paquets Ubuntu viennent d'un instantané daté (`snapshot.ubuntu.com`),
   téléchargé une fois. Les paquets `zimbra-*` dont une recette dépend viennent de ce que la chaîne vient de
   construire, dans l'ordre de `build-order`.

   Le conteneur n'a pas de réseau : l'image doit déjà contenir ce que les recettes installent. Pour le relever :
   `outils/paquets/releve.py --image <image> --recettes <répertoire>`. Il lit `build-order` comme la chaîne
   (`chaine.order`). Puis, dans un conteneur de l'image, sans réseau, il prend pour chaque recette :
   - ce qu'elle installe (`$(PKG_EXTRACT)`), par un `make -n` sur la plateforme de l'image, variables par plateforme
     comprises ;
   - ce que déclarent ses `debian/control` (`Build-Depends`, `-Indep`, `-Arch`).

   Il dit, recette par recette, ce qui manque à l'image, et les noms de `Containerfile.tiers` qu'aucune recette ne
   demande. Code 1 s'il manque quelque chose. Essai : `outils/paquets/essais/releve.sh <travail>` (9 points).

   Le relevé du 2026-11-08 (192 recettes, packages 24387621) a ajouté huit paquets à `EN_COURS`, présents dans
   l'instantané des deux suites :
   - Module::Build, Devel::CheckLib et Text::Soundex ;
   - HTML::Tagset (patch 0041) ;
   - quatre modules qu'utilisent les essais de ZMQ::LibZMQ3.

   Celui du 2026-11-09, sur les recettes du lot 15 (187 recettes, images `zcsng-tiers:*-lot15b`), en demande trois de
   plus, ajoutés par les patchs : `libglib2.0-dev` (0049), `liburi-perl` et `libhttp-message-perl` (0051). Rien ne
   manque, dans les deux suites.

   Les paquets d'Ant, de Xerces et de Java de `EN_COURS` servent à `thirdparty/maven`, que `build-order` ne liste
   pas.

   **Les dépendances `zimbra-*` entre recettes**, avant toute passe (`chaine.py` le fait, voir plus bas) :
   `outils/paquets/dependances.py --image <image> --recettes <répertoire>`, même lecture de `build-order`, même
   conteneur sans réseau :
   - pour chaque recette, `make` (`imprimer.mk`) donne `pvers`, `PKG_ITERATION`, `PKG_APPEND`, `PKG_OS_TAG`,
     `pname` et `pname_lc`. La version de chaque `debian/control` est celle de son `debian/changelog`, les jetons du
     stub remplacés comme `replace-pkginfo` et `replace-perl-modinfo` les remplacent. Chaque paquet binaire du
     control est pris à cette version, et `${binary:Version}` avec elle ;
   - chaque `Depends` et `Pre-Depends` `zimbra-*` des control, jetons remplacés de même, doit être satisfait par un
     paquet d'une recette, à sa version (`dpkg --compare-versions`). Un nom qu'aucune recette ne construit est dit à
     part, sans effet ;
   - code 1 pour une dépendance non satisfaite, ou une recette dont aucun paquet n'est lu.

   Sans lui, la première publication (2026-11-09) n'a vu qu'à l'assemblage, après la passe, huit dictionnaires
   demandés à une autre version que celle que leurs recettes construisent (patch 0059). Mesures du 2026-11-09, images
   `zcsng-tiers:*-lot15b`, 181 recettes, 262 paquets :
   - recettes jusqu'à 0059 (`10a0d43c`) : 0 non satisfaite, aucun nom hors des recettes, en jammy et en noble ;
   - témoin, recettes jusqu'à 0058 (`2cd7cd01`) : les huit de l'assemblage, et rien d'autre ;
   - huit minutes sur le poste (Rosetta), surtout la copie des recettes et un `make` par recette.

   **`chaine.py` le passe lui-même** avant de rien construire, dans son image `--image`, sur tout `build-order`, même
   avec `--depuis` ou `--nombre` : une dépendance non satisfaite, ou une recette illisible, et rien n'est construit
   (code 1, le détail dans `<travail>/dependances.json`). Ni `--seulement`, qui reconstruit quelques recettes d'un
   arbre déjà contrôlé, ni `--info-seulement`, qui ne construit rien, ne le passent. Essai :
   `outils/paquets/essais/dependances.sh <travail>`, deux recettes factices dans un vrai conteneur de construction
   (16 points conformes) : la passe arrêtée avant la première recette, `--depuis` compris, la recette illisible,
   `--seulement` et `--info-seulement` sans contrôle, l'arbre corrigé qui passe à la construction.
4. **Construction** : dans un conteneur sans réseau, une fois pour `jammy`, une fois pour `noble`. Chaque ligne de
   `chaine.jsonl` dit aussi ce que la construction a lu des recettes, comme git le nomme (`recipe_state` de
   `chaine.py`) :
   - l'arbre de `packages/<recette>` à `HEAD`, et si ce répertoire était commité (`propre`) ;
   - le blob du contenu de chaque autre makefile que la recette inclut : `package.def`, `versions.def`, et le reste,
     tel que make le liste (`MAKEFILE_LIST`, affiché par l'étape `info`) ;
   - à part, ce qui serait inclus hors des recettes.

   Elle dit aussi les liens que ses paquets chargent par leur RUNPATH sans les déclarer dans leur Depends
   (`liens_non_declares`, `liens_exceptes` ; `outils/dependances/liens.py`, [dependances-tiers.md](../dependances-tiers.md),
   section 6). Elle dit encore ceux qu'une ancienne version d'un producteur était seule à livrer
   (`liens_orphelins`, un changement de soname), et ceux dont le Depends accepte une version du producteur à laquelle
   il manque la bibliothèque ou une version de symbole demandée (`bornes_insuffisantes`), parmi les versions du dépôt
   et celles de `--references`.
   C'est un relevé : la recette n'échoue pas dessus.

   `chaine.py --info-seulement` ne construit rien : il écrit `info.jsonl`, la même chose pour chaque recette de
   l'arbre courant, avec `zname` et `pvers`. Essai : `outils/paquets/essais/info-seulement.sh <travail>`, dans un
   vrai conteneur de construction (9 points conformes).
5. **Comparaison** : chaque paquet construit est comparé au paquet de Zimbra de même version (liste des fichiers,
   tailles, dépendances déclarées). Un écart s'explique avant publication.
6. **Dépôt** : nos paquets dans notre dépôt apt, signé par notre clé. L'archive et `fluid-ng-installer` n'y
   pointent plus que lui.

## Versions

Règle du 2026-11-08 (point P1 de [migration-zcsplus.md](migration-zcsplus.md)) : **tout paquet que nous construisons
porte le suffixe `+zcsng<n>` à la fin de sa version Debian**, et **apt préfère notre dépôt** par un pin. Il faut
les deux.

| Paquets | Version de l'amont | La nôtre |
|---|---|---|
| assemblés par zm-build (`zimbra-core`, `-store`, `-proxy`… : 11 scripts) | `10.1.21.GA.4.UBUNTU22.64` | `10.1.21.GA.4.UBUNTU22.64+zcsng1` |
| faits par `pkg-build.pl` (jars, war, conf, `zimbra-timezone-data`…) | `10.1.21.1788340199-1.u22` | `10.1.21.1788340199-1.u22+zcsng1` |
| tiers, recettes de `packages` | `3.5.1-1zimbra8.8b1.22.04` | `3.5.1-1zimbra8.8b1.22.04+zcsng1` |
| tiers dont la version finit sur `PKG_OS_TAG` (jetty) | `9.4.57.v20241219-2.u22` | `9.4.57.v20241219-2.u22+zcsng1` |

Les paquets de `paquets/` (`zimbra-onlyoffice`, `fluid-ng-2fa`, `fluid-ng-admin`, `fluid-ng-spell`, `fluid-ng-eas`,
`fluid-ng-front`, `fluid-ng-gateway`, `fluid-ng-convert`, `fluid-ng-office-ds`, `fluid-ng-office`) restent hors de cette règle :
leur révision est déjà la nôtre (`10.0.0.169-zcsng4`, `0.9.5-zcsng5`, `0.8.9-zcsng1`, `0.1.0-zcsng5`,
`0.1.0-zcsng17`, `0.4.7-zcsng1`, `0.1.3-zcsng1`, `0.1.4-zcsng3`, `10.0.0.169-zcsng5`, `0.1.0-zcsng4`).

**Un paquet, un composant de plus.** La version de `zimbra-mbox-webclient-war` est la version et l'heure du dernier
commit du répertoire. Cette heure ne bouge pas quand les fichiers du paquet changent d'une archive à l'autre : la même
version portait d'autres octets (contrôle C8 du dépôt). `sources/zm-web-client/10.1.21/0027` termine cette version, et
elle seule, par le numéro de l'archive (`ZCSNG_BUILD_NO`, donné par `construire-zcs.sh` depuis `FLUIDNG_BUILD_NO`) : `10.1.21.1796644800.<n>-1.u22+zcsng1`. Le build la calcule,
personne ne l'écrit, et une valeur absente ou non numérique arrête la construction. Elle monte avec le numéro de l'archive
et ne revient jamais à la version sans lui. Le commit porte exprès la date du 0026 : `SOURCE_DATE_EPOCH` est la date la plus récente des séries, et un 0027 daté du
jour l'écrirait plus haut, si bien que tous les paquets à version fixe changeraient d'octets (contrôle C8).
Essai : `outils/zm-web-client/essais/version-archive.sh`.

**Le suffixe.** Zimbra, zcsplus et nous construisons souvent le même commit, donc la même chaîne de version pour des
contenus différents. apt tient alors les deux paquets pour une seule version : il garde celui qui est installé, et
prend indifféremment l'un ou l'autre à la première résolution de dépendances. Avec `+`, le nôtre se classe juste
au-dessus. Pas d'époque : elle ne s'enlève plus, toutes les versions suivantes la portent, et une dépendance exacte
écrite sans elle n'est plus satisfaite.

**Le pin.** Le suffixe ne sert à rien quand l'amont est au-dessus. Or `pkg-build.pl` date chaque paquet par le
commit de ce qu'il emballe, et nos séries s'appliquent avec `--committer-date-is-author-date`. Synacor et zcsplus
construisent des commits postérieurs, et leurs versions passent devant. Il en va de même entre nos propres
constructions : la GA.1 datait par l'heure de construction, la GA.3 par le commit, donc la GA.3 est plus basse.
`fluid-ng-installer` écrit donc `/etc/apt/preferences.d/fluid-ng` (fonction `apt_repository` ; `zcs-ng`
avant la GA 152) :

```
Package: zimbra-* fluid-ng-*
Pin: origin apt.eyona.com
Pin-Priority: 1001
```

Une priorité de 1000 ou plus autorise apt à redescendre vers notre version. En revanche, un pin ne départage pas
deux paquets de même version, d'où le suffixe. Le nom `fluid-ng` doit trier après `00-fluid-ng-ga`, le pin des paquets
de la GA installée, à 1002 : pour une version, apt prend la première entrée qui correspond, dans l'ordre des
fichiers ([installeur.md](installeur.md), « L'ordre des fichiers »). Le renommer, dans zm-build 0005 comme dans
l'installeur, demande de garder cet ordre ; `status` le dirait. Il remplace aussi l'`apt-mark hold` de `zimbra-onlyoffice`
([zimbra-onlyoffice.md](../zimbra-onlyoffice.md)) dès que le paquet vient de notre dépôt. La source apt elle-même
n'est pas encore posée, puisque le dépôt n'existe pas : un commentaire dans `apt_repository` dit ce qu'elle sera. En
attendant, le pin désigne une origine qu'apt ne connaît pas, et ne change rien.

Mesure du 2026-11-08 : `outils/migration/versions.py` passé sur les archives GA.3, contre l'inventaire des serveurs
zcsplus de la même série. 7 paquets bloquent sur chaque série :

| Cas | Paquets | Ce qui les règle |
|---|---|---|
| ÉGALE | `zimbra-mbox-admin-console-war`, `zimbra-mbox-store-libs`, `zimbra-mbox-webclient-war`, `zimbra-timezone-data` | le suffixe |
| DESCEND | `zimbra-common-core-jar` (1788340199 contre 1789534393), `zimbra-common-mbox-conf-attrs`, `zimbra-common-mbox-conf-msgs` | le pin seul |

**`n`** est dans `sources/revision-zcsng`, un seul fichier pour toute la fabrication. Il monte quand un paquet déjà
publié change de contenu sans que sa version amont change : patch à nous sur une recette, correctif de
`pkg-build.pl`, reconstruction avec une dépendance corrigée. Il ne redescend jamais, et ne repart pas à 1 avec une
nouvelle version de l'amont. Tous les paquets d'une construction portent le même `n`, ce que vérifie l'essai A8.
Une exception, pour les paquets de tiers d'une construction d'avant qu'on ne refait pas (GA 152, `n` de 1 à 2) : `assembler.py` laisse
un paquet garder son ancien `n` seulement si son nom, sa version, son architecture et son SHA-256 sont ceux d'une entrée déjà dans le
pool d'un dépôt `--publie` (la règle de Debian : même version, mêmes octets ; octets neufs, version neuve). Il le dit
(« keeps its +zcsng<n> ») et les liste dans `assemblage.json` (`garde_son_n`). Tout le reste porte le `n` de la construction. Essai :
`outils/depot/essais/assembler-ancien-n.py`. À la GA 152, onze paquets de l'archive ont changé de contenu sous une version amont
inchangée, ce qui a fait monter `n`.
Le numéro de construction de l'archive (`GA.<n>`, `FLUIDNG_BUILD_NO`) en est indépendant.

**Où le suffixe est posé.** Les outils lisent `sources/revision-zcsng` et passent `ZCSNG_PKG_SUFFIX=+zcsng<n>` au
conteneur. Chaque endroit qui le pose refuse toute autre valeur.

| Endroit | Ce qu'il fait |
|---|---|
| `outils/conteneur/construire-archives.sh`, `construire-zcs.sh` | lit `n`, le passe au conteneur ; `construire-zcs.sh` refuse de construire sans lui |
| `sources/zm-pkg-tool/10.1.21/0001` (nouvelle série, base `10.1.0`, le dernier tag du dépôt, celui que prenait build.pl) | `pkg-build.pl` l'ajoute à la révision Debian (`@@PKG_SUFFIX@@` dans `changelog.in`) et aux dépendances versionnées auxquelles il ajoute l'étiquette du système (`_SanitizePkgList`, `=` comme `>=`) : elles désignent un paquet de la même construction ; rien pour RPM. `construire-zcs.sh` prend notre branche (`--git-overrides zm-pkg-tool.remote=fluid-ng`, `zm-pkg-tool.branch=fluid-ng/10.1.21`) |
| `sources/zm-build/10.1.21/0004` | `utils.sh` vérifie la valeur ; les 11 scripts `zimbra-*.sh` l'ajoutent à `@@VERSION@@` |
| `sources/packages/10.1.21/0007` | `package.def` l'ajoute à `PKG_APPEND` et `PKG_OS_TAG`, après l'inclusion du stub ; la valeur est lue par le shell dans l'environnement, jamais collée dans une commande |
| `outils/paquets/construire-tiers.sh`, `dans-conteneur.sh` | lit `n`, le passe au conteneur ; `dans-conteneur.sh` refuse de construire sans lui |
| `outils/paquets/chaine.py`, `comparer.py` | retirent le suffixe pour trouver et comparer le paquet de Zimbra de même version |
| `essais/archive.py`, A8 | toutes les versions de l'archive portent le même `+zcsng<n>` |

`pkg-build.pl`, `utils.sh` et `package.def` acceptent aussi l'absence de suffixe, pour rester utilisables hors de
notre chaîne. Côté installation, les scripts qui lisent les versions installées (`determineVersionType` et
`suggestedVersion` de `utilfunc.sh`, `getInstallStatus` de `zmsetup.pl`, `zmupgrade.pm`) s'arrêtent avant la partie
système de la version : le suffixe ne change rien à leur lecture.

**Essais du 2026-11-08, sans VM :**

- Rendu des recettes par `make` (openssl, jetty, aspell) : versions suffixées ; les dépendances exactes passent par
  `${binary:Version}` et suivent.
- `pkg-build.pl` dans l'image de construction jammy, sans réseau : une dépendance exacte devient
  `(= 10.1.21.1788340199-1.u22+zcsng1)`, dpkg installe les deux paquets ; la valeur `1;id` est refusée.
- `package.def` : une valeur qui tente d'exécuter une commande est refusée, et rien n'est exécuté.
- apt hors ligne, sur des paquets factices aux versions réelles : sans pin, ÉGALE est remplacé, DESCEND reste
  celui de zcsplus ; avec le pin, DESCEND redescend vers le nôtre ; un paquet de même version sans suffixe n'est
  jamais remplacé. Le fichier écrit par `apt_repository` (repris tel quel du script) est lu par apt, en 0644
  root:root, et un second passage ne change rien.
- `dpkg --compare-versions` : 15 cas conformes (zcsplus, Zimbra, nos GA.1, GA.3 et GA.4, `n` comparé en nombre,
  dépendances `>=` des shlibs toujours satisfaites).
- A8 échoue sur la GA.3 (27 paquets sans suffixe), passe sur une archive factice entièrement suffixée, échoue sur
  deux suffixes mêlés.
- `comparer.py` : le suffixe n'est pas une différence ; une vraie différence de `Depends` est toujours signalée.
- Les séries `zm-build`, `zm-pkg-tool` et `packages`, rejouées depuis leur base, donnent l'arbre attendu.

Reste à valider sur une construction GA.4 et une installation : A8 passe, l'installation se fait, et
`versions.py` montre les ÉGALE résolues et les DESCEND toujours bloquantes sans le pin.

## Dépôt apt

Écrit le 2026-11-08. Le but est que l'installation n'aille plus chercher que chez nous : essai A7 de
`essais/archive.py`.

### Publier

```sh
python3 outils/depot/depot.py publier <dépôt> jammy <répertoire de .deb> --gnupghome <répertoire GnuPG de la sous-clé>
python3 outils/depot/depot.py publier <dépôt> noble <répertoire de .deb> --gnupghome <…>
python3 outils/depot/depot.py verifier <dépôt>
```

`--essai` dit ce qui serait publié, sans rien écrire. L'outil n'utilise que la bibliothèque standard, `gpg` et
`gpgv`. Il lit un paquet compressé en zstd par `compression.zstd` (Python 3.14 et plus), sinon par `dpkg-deb`.

```
pool/<suite>/<initiale>/<paquet>/<paquet>_<version>_<arch>.deb   jamais remplacé, jamais retiré
instantanes/<passe>/dists/<suite>/      Release, InRelease, Release.gpg, main/binary-amd64/Packages{,.gz,.xz}, by-hash
instantanes/<passe>/dists/<autre suite> -> l'instantané où elle a été publiée en dernier
instantanes/<passe>/pool -> ../../pool
instantanes/.<passe>.tmp                une publication en cours d'écriture, renommée quand elle est entière
dists/<suite> -> ../instantanes/<passe>/dists/<suite>     l'état courant, basculé d'un seul rename
SHA256SUMS, SHA256SUMS.asc              tous les fichiers de pool/ et instantanes/, signés avant la bascule
journal.jsonl                           ce que chaque publication a ajouté ou ignoré
```

Les règles de publication :

- **Une publication ne fait qu'ajouter.** Un paquet déjà publié sous les mêmes nom, version et
  architecture est ignoré s'il a les mêmes octets. S'il en a d'autres, il est refusé, et rien n'est
  publié. Un nouveau contenu demande une nouvelle version, donc `n` monte (« Versions »).
- **Chaque paquet est contrôlé avant tout écrit.** Son nom doit être `zimbra-*` ou `fluid-ng-*`, ce que
  couvre le pin. Sa version doit porter notre révision (`+zcsng<n>` ou `-fluidng<n>`), sans époque. Il ne
  doit pas porter la marque de l'autre série (`UBUNTU24`, `u24`, `24.04` dans `jammy`, et
  inversement), et son architecture doit être `amd64` ou `all`. Les champs que seul l'index pose
  (`Filename`, `Size`, `SHA256`…) sont retirés du `control`.
- **On ne construit que sur ce qu'un client accepterait.** L'index courant est relu après vérification
  de sa signature contre la clé publique distribuée.
- **Signature par la sous-clé seule** (`--local-user <sous-clé>!`, SHA-512), en `InRelease` et en
  `Release.gpg`. Le résultat est vérifié par `gpgv` contre la clé publique distribuée, avant toute
  bascule. L'outil prévient à 90 jours de l'expiration de la sous-clé.
- **La clé publique et la sous-clé sont celles qu'on donne** (`--cle-publique`, `--cle`), les nôtres par
  défaut. Avant toute lecture, la clé publique doit avoir une seule clé principale, la nôtre. La sous-clé doit
  être l'une de ses sous-clés de signature, ni expirée ni révoquée. Après la signature, `gpgv` doit nommer cette
  sous-clé. Un dépôt d'essai se publie ainsi avec la sous-clé d'essai et `fluid-ng-apt-essai.asc`, et avec rien
  d'autre.
- **Instantanés.** Chaque publication est un instantané de tout le dépôt. Un client se règle sur un
  état passé par `URIs: https://apt.eyona.com/instantanes/<passe>`. Les index de la publication
  précédente restent servis par empreinte (`Acquire-By-Hash`) : un client qui a lu l'ancien
  `InRelease` juste avant la bascule trouve encore ses index.
- **Une publication coupée bloque la suivante, sans rien effacer.** Une publication écrit son instantané
  dans `instantanes/.<passe>.tmp`, puis le renomme. Coupée avant, elle laisse ce reste. Une copie coupée
  laisse de même un `.tmp` dans le pool. Tant qu'un tel reste est dans l'arborescence servie, `publier`
  refuse, y compris en `--essai`, et n'écrit rien. Son message donne, pour chaque reste, la commande qui le
  déplace dans `<dépôt>.quarantaine/<horodatage>/`. Ce dossier est à côté du dépôt, hors de ce qu'un miroir
  tire. `depot.py` ne supprime rien : le sort du reste, une fois déplacé, est une décision humaine. Le compte
  qui publie doit pouvoir créer `<dépôt>.quarantaine`, ou le trouver déjà créé (0700). `SHA256SUMS` ne liste
  jamais un chemin dont un élément commence par « . ».
- **`SHA256SUMS` change d'un bloc.** La liste et sa signature sont écrites sous des noms en `.tmp`, et la
  paire est vérifiée par `gpgv`. Puis la liste est renommée, et la signature en dernier. Un lecteur ne voit
  jamais une signature partielle. Pendant les quelques microsecondes entre les deux renommages, il peut voir la
  nouvelle liste avec l'ancienne signature : une relecture suffit.
- **La liste avant la bascule.** `SHA256SUMS` est refait et signé dès que l'instantané est renommé, avant que
  `dists/<suite>` le nomme. Un miroir qui tire d'après la liste ne voit donc jamais `dists/` nommer un
  instantané qu'elle ne tient pas, ni pendant une publication, ni après une coupure. Une coupure avant la bascule
  laisse l'index précédent : la publication rejouée est publiée de nouveau, et le pool garde ce qu'il a déjà.
  Une coupure après la bascule ne perd que les lignes du journal. `verifier` signale tout fichier servi que la
  liste ne tient pas.
- **Le serveur web doit suivre les liens symboliques.** On copie le dépôt avec `rsync -a`, qui les
  garde. On laisse de côté ce qui commence par « . » (`.verrou`, `instantanes/.<passe>.tmp`) et ce qui finit en
  `.tmp`.
- **`Valid-Until`** (`--valide-jours`) est désactivé par défaut. Il protège un client contre un vieil
  index rejoué, mais il oblige à re-signer avant l'échéance. Voir les questions ouvertes.

### Installer depuis notre dépôt

Le patch 0005 de `sources/zm-build/10.1.21` fait poser à `install.sh` notre source apt
(`zcsngConfigureApt` dans `util/utilfunc.sh`) :

- La source est un fichier deb822, avec la clé que l'archive livre dans `util/`, en copie de
  `outils/depot/zcs-ng-apt.asc`. A7 vérifie qu'elles sont identiques.
- Apt ne croit cette clé que pour cette source (`Signed-By`). Il n'y a plus de serveur de clés.
- Avec notre dépôt, le pin est posé.
- Les sources de Zimbra sont retirées, avec `trusted.gpg.d/zimbra.gpg`, qu'apt croyait pour toutes
  les sources.

`ZCSNG_APT` choisit entre notre dépôt (`zcs-ng`, par défaut pour `install.sh`) et les dépôts FOSS de Zimbra servis
par notre miroir (`miroir-zimbra`, avec la clé de Zimbra épinglée), en attendant que le nôtre soit en ligne.
`ZCSNG_APT_URI` en change l'adresse. `fluid-ng-installer` passe `APT_REPOSITORY` et `APT_URI`, par défaut
`miroir-zimbra` tant que notre dépôt n'existe pas, et applique la même fonction dans `configure`
([installeur.md](installeur.md), « Dépôt apt »). `zimbra-core` livre les clés et la fonction dans
`/opt/zimbra/libexec/installer/util/`.

### Ce que l'installation prenait encore chez Zimbra

Relevé du 2026-11-08 sur l'archive GA.3 22.04 et le contenu de tous ses paquets :

| Où | Quoi | Devenu |
|---|---|---|
| `util/utilfunc.sh`, dans l'archive et dans `zimbra-core` | source apt sur `repo.zimbra.com` ; clé `9BE6ED79` demandée à `keyserver.ubuntu.com` ; clés RPM sur `files.zimbra.com` | patch 0005 : notre source, la clé de l'archive ; la branche RPM est retirée |
| `zimbra-core` : `bin/zmonlyofficeinstall` | source apt sur `repo.zimbra.com` | jamais atteint : il s'arrête d'emblée sans `zmbackupquery`, outil Network qu'aucun de nos paquets ne livre. Exception que A7 vérifie. Notre `zimbra-onlyoffice` vient de `paquets/` |
| `bin/checkLicense.pl`, `verifyLicense…` dans `utilfunc.sh` | `license.zimbra.com` | chemins réservés au Network (`ZMTYPE_INSTALLABLE=NETWORK`), morts en FOSS ; à retirer avec le reste du code Network |
| `zimbra-attrs.xml`, `zmupgrade.pm`, LDIF de `zimbra-ldap` | `www.zimbra.com/aus` | valeur par défaut de `zimbraVersionCheckURL` ; la vérification est coupée par l'installeur (essai S7) |
| documentation de `zimbra-common-mbox-docs` | `repo.zimbra.com`, serveur de clés | texte, sans effet |

**`files.zimbra.com`** : l'installation ne le demande plus du tout. La construction le demande encore :

| Où | Quoi | Proposition |
|---|---|---|
| `build.pl`, `TP_JARS` | six jars de `files.zimbra.com/repository/`, adresses en dur | ils sont épinglés dans `outils/miroir/fichiers.json` et servis par `https://miroir.eyona.com/fichiers/files.zimbra.com/repository/…`. `build.pl` ne télécharge pas un jar déjà présent dans `~/.zcs-deps` : `construire-archives.sh` les y déposerait depuis le miroir local, sans patch |
| `construire-zcs.sh` : `--build-thirdparty-server=files.zimbra.com` | `zimbraThirdPartyServer`, résolveur Ivy (`zm-zcs/ivysettings.xml`) | le cache Ivy figé, déjà prévu ; puis notre miroir de fichiers, qui garde les chemins de `files.zimbra.com`. À vérifier : la forme exacte de l'adresse attendue par `ivysettings.xml` |
| recettes de `packages` : OpenJDK, base ClamAV | `files.zimbra.com/downloads/` | déjà prises dans le miroir par la chaîne (`fichiers.json`) |

### Essais du 2026-11-08, sans VM

Ils ont tourné avec des clés jetables : une clé principale de certification, et une sous-clé de
signature seule dans un second répertoire GnuPG, comme sur la machine qui signe. Ils se rejouent par
`outils/depot/essais/lancer.sh <travail> [<Util/ de zm-build avec le patch 0005>]`, avec
`MOTEUR=container` sur macOS, ou `podman` (chemin pas encore essayé).

- **Publication**, 15 essais, tous conformes :
  - cinq paquets fautifs refusés (nom, révision, époque, autre série, architecture), et rien de
    publié ;
  - republier les mêmes octets ne publie rien ; les mêmes version et nom avec d'autres octets sont
    refusés, et `dists/` ne bouge pas ;
  - une deuxième révision, puis noble ;
  - un paquet jammy refusé dans noble ;
  - la clé principale (certification seule) ne signe pas ;
  - un dépôt relu avec une autre clé publique est refusé ;
  - `verifier` voit un octet changé dans le pool et un `SHA256SUMS` altéré.

  Sous Python 3.10, les paquets en zstd sont lus par `dpkg-deb`.
- **apt**, dans des conteneurs jammy (apt 2.4) et noble (apt 2.8), sans réseau, le dépôt servi sur
  127.0.0.1 (`python3 -m http.server` ; sur noble, sans python3, un petit serveur en Perl) :
  - `update` et `install` passent ;
  - un instantané passé n'offre que sa version, et permet le retour arrière ;
  - sont refusés : une autre clé (`NO_PUBKEY`), une clé absente, une source sans `Signed-By`
    (`NO_PUBKEY`), un `InRelease` modifié (`BADSIG`), des index modifiés, y compris dans `by-hash`
    (`unexpected size`), un paquet modifié dans le pool (`Hash Sum mismatch`), un dépôt sans
    signature (`not signed`).
- **`zcsngConfigureApt` sur l'apt du conteneur** :
  - il écrit la clé, la source et le pin, en 0644 root:root ;
  - il retire la source et la clé de Zimbra ;
  - apt installe depuis notre dépôt, avec la priorité 1001 ;
  - un second passage n'écrit rien ;
  - une mauvaise clé est refusée, même quand apt garde ses anciens index ;
  - en `miroir-zimbra`, la source porte 87, 1000 et 1010 et le pin est retiré ;
  - une adresse ou un mode invalide est refusé.
- **`apt_repository` de l'installeur**, sur une arborescence de `zimbra-core` : déjà à jour, pin
  remis, `non`, `zimbra-core` ancien signalé, mauvaise clé refusée. Les mêmes essais sont conformes
  sur jammy et noble.
- **A7** : en échec sur la GA.3 (adresses de Zimbra, ni clé ni source à nous). Il passe sur la GA.3
  dont l'archive et `zimbra-core` portent les fichiers du patch 0005, avec l'exception vérifiée de
  `zmonlyofficeinstall`. Il échoue de nouveau quand `util/` porte une autre clé.

Reste à faire avec la vraie clé, sur la machine qui signe : la première publication (ci-dessous). Puis une
construction avec le patch 0005, installée en `miroir-zimbra`, puis en `fluid-ng` une fois le dépôt en
ligne.

### Assembler ce qu'on publie

`outils/depot/assembler.py` rassemble, pour une série, les paquets d'une publication dans un répertoire, que
`depot.py publier` prend tel quel :

```sh
python3 -I outils/depot/assembler.py <sortie> <jammy|noble> --chaine <travail de chaine.py> --recettes <recettes> \
    --info <info.jsonl> [--sans-arbre <raison> --arbre-ancien <arbre>...] \
    --archive zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz --paquet <paquets construits à part> \
    [--pool <répertoire>] [--garder-dbg] [--exclure <nom>] [--tolerer-refus] [--exiger-dependances]
```

Les entrées :

- la passe de la chaîne des paquets tiers : son répertoire de travail (`--chaine`) et les recettes qu'on lui a
  données (`--recettes`). Pour chaque recette de `build-order`, l'outil prend les paquets de sa dernière
  construction, dans `sorties/<recette>/`. `--pool` prend en plus un répertoire de paquets de la chaîne, sans ce
  contrôle ;
- les paquets `zimbra-*` construits par zm-build, pris dans `packages/` de l'archive ;
- les modules et le trousseau (`paquets/*`).

Ses règles :

- **Toute la chaîne ou rien.** Chaque recette de `build-order` doit avoir ses paquets. Le fichier est lu par
  `chaine.order`, la lecture de la chaîne elle-même, jamais une seconde : seules les lignes indentées sous un en-tête
  de plateforme (« RHEL6 only: ») sont écartées. Un `build-order` que `chaine.order` refuse (ligne indentée hors
  section, recette en double) l'est aussi ici. Pour chaque recette :
  - la dernière ligne de `chaine.jsonl` est un succès. C'est celle d'une reconstruction par `--seulement`, s'il y
    en a eu une ;
  - `sorties/<recette>/` porte exactement les `.deb` que cette ligne liste.

  Une recette de `chaine.jsonl` absente de `build-order` montre que les recettes ne sont pas celles de la passe.
  Une ligne d'une autre série est refusée. Dans tous ces cas, rien n'est écrit, même avec `--tolerer-refus`.
  `assemblage.json` garde l'empreinte de `build-order` et les paquets de chaque recette.

  Deux exceptions, deux listes explicites d'`assembler.py`, chacune avec sa raison. L'outil ne les devine jamais :
  on y inscrit une recette par une décision, prise dans le code.
  - `NO_PACKAGE`, par série : les recettes qui ne construisent légitimement aucun paquet pour cette série. Une
    recette listée doit avoir réussi sans paquet. Si elle en construit de nouveau, ou si elle n'est plus dans
    `build-order`, elle est refusée tant que la liste n'est pas corrigée. La liste est vide aujourd'hui.
  - `RETIRED` : les recettes retirées de `build-order` exprès, dont une passe construite avant garde les lignes et
    les `sorties/`. Ces lignes sont laissées de côté, rien d'elles n'est publié, et `assemblage.json` les note
    (`retirees` : la raison, le code et les paquets laissés), comme la ligne `RETIRED` de la sortie. Une recette
    listée que `build-order` nomme encore est refusée. La liste porte les six recettes que la série 0058 retire :
    `thirdparty/apr`, `apr-util`, `httpd`, `php`, `zimbra/apache-base` et `zimbra/apache-components`. La passe c47,
    faite à l'arbre 46e9ed73, les a construites. S'y ajoutent les trois que 0114 retire : `thirdparty/unbound`,
    `zimbra/dnscache-base` et `zimbra/dnscache-components`.
- **Contre l'arbre final.** Une passe s'étale sur plusieurs états de la série `packages`. Chaque ligne retenue est
  donc comparée à l'arbre final, que décrit `--info` (`chaine.py --info-seulement` sur les recettes telles
  qu'elles sont). `info.jsonl` doit décrire l'arbre où sont les recettes.
  - Toujours : les mêmes `zname` et `pvers`.
  - Quand la ligne dit ce que sa construction a lu :
    - le même arbre de `packages/<recette>`, commité à la construction comme aujourd'hui ;
    - le même blob pour chaque makefile partagé.
  - `versions.def` est lu par toutes les recettes. Un changement de son seul blob est signalé, et c'est `zname` et
    `pvers` qui décident. Sinon, toute nouvelle version d'une recette ferait rejeter toutes les autres.
  - **Lignes d'avant** : une ligne écrite avant que `chaine.py` ne note l'arbre n'est acceptée qu'avec
    `--sans-arbre <raison>` et un `--arbre-ancien` au moins. L'outil liste ces recettes. Il écrit dans
    `assemblage.json` la raison, ces recettes, et le `git diff --stat` de chaque arbre ancien vers l'arbre final :
    c'est la vérification faite à la main, consignée. `--sans-arbre` est refusé quand toutes les lignes ont leur
    arbre.
- **La révision de la construction.** Ce que nous construisons (`--chaine`, `--pool`, `--archive`) doit finir par le
  `+zcsng<n>` de `sources/revision-zcsng`. Un paquet de `paquets/` (`--paquet`) porte sa propre révision,
  `-zcsng<m>` ou `-fluidng<m>`. Sinon il est refusé.
- **Les mêmes contrôles que `depot.py publier`.** Nom `zimbra-*` ou `fluid-ng-*`, révision `+zcsng<n>` ou
  `-fluidng<n>` sans époque, `amd64` ou `all`, pas de marque de l'autre série. Ce qui serait refusé à la
  publication l'est ici, et listé. Le code de sortie est alors 1, sauf avec `--tolerer-refus`.
- **Un paquet par (nom, version, architecture).** Les mêmes octets venus de deux origines ne sont gardés qu'une
  fois. Des octets différents arrêtent tout, et rien n'est écrit.
- **Contre ce qui est déjà publié** (`--publie <dépôt>`, répétable). Un paquet dont le nom, la version et
  l'architecture sont déjà au pool du dépôt (`pool/<suite>/…`, jamais remplacé) avec d'autres octets arrête tout,
  rien n'est écrit. La ligne `ALREADY PUBLISHED` nomme le paquet et donne les deux SHA-256 : un nouveau contenu demande une
  nouvelle version. Les mêmes octets sont une republication : le paquet est gardé, dit (« déjà publié … mêmes
  octets ») et listé dans `assemblage.json` (`deja_publies_identiques`), et `depot.py publier` le sautera.
  `depot.py publier` refuse déjà ce cas, mais seulement à la publication. Le 2026-11-09, une GA d'essai construite à
  part portait des paquets de `pkg-build.pl` aux versions que le dépôt publiait, avec d'autres octets (horodatages,
  étiquette de la GA dans le contenu), et la VM les a vus comme des descentes.
- **Exclusions.** Les paquets `-dbg` et `-dbgsym` sont écartés, sauf avec `--garder-dbg`. Des paquets peuvent être
  écartés par règle, quelles que soient les entrées (`EXCLUDED` d'`assembler.py`), et la sortie le dit. La liste est
  vide depuis que `fluid-ng-2fa` entre dans la v1 (the maintainer, 2026-11-12). Y mettre ou en retirer un paquet est une décision
  qui se prend dans le code, pas sur la ligne de commande. `--exclure <nom>` en écarte un de plus, pour un
  assemblage.
- **Dépendances.** Toute dépendance sur `zimbra-*` ou `fluid-ng-*` (`Depends`, `Pre-Depends`, en tenant compte des
  `Provides`) doit être satisfaite dans l'ensemble. Les versions sont comparées comme le fait dpkg : 231 paires
  essayées contre `dpkg --compare-versions`, sans écart. Celles qui ne le sont pas sont listées ;
  `--exiger-dependances` les rend bloquantes, ce qu'on fait pour une vraie publication. L'archive GA.4 seule en
  laisse 10 (jammy) ou 11 (noble) sans réponse : les `zimbra-*-components`, `zimbra-memcached` et
  `zimbra-jetty-distribution`, que fournit la chaîne.
- **Sortie.** Les `.deb` sous leur nom canonique : liés quand c'est possible, sinon copiés, puis contrôlés. Avec
  eux, `assemblage.json` (entrées et leurs empreintes, comptes par origine, retenus, doublons, refusés, exclus,
  dépendances) et `sbom.json` (CycloneDX : un composant par paquet, avec les composants de sa propre SBOM quand
  `<paquet>.sbom.json` est à côté).

Essais du 2026-11-08, sur les archives GA.4, des pools factices et les modules livrés (sous Python 3.15 et
3.10). Ils se rejouent par `outils/depot/essais/assembler.sh <travail> <archive 22.04> <archive 24.04>`, avec un
`zcs-ng-exclu` factice, écarté par `--exclure`, et le vrai trousseau (13 points) :

- jammy : les 27 paquets de l'archive, 2 du premier pool et 1 du second, le trousseau, soit 31 paquets. Le
  paquet de débogage et `zcs-ng-exclu` sont exclus, avec leur raison, et `EXCLUDED` est vide. Sont refusés un paquet sans suffixe et un
  paquet de l'autre série. Un doublon d'octets identiques n'est gardé qu'une fois.
- noble : 28 paquets.
- Un conflit d'octets n'écrit rien. Une archive de l'autre série est refusée, comme une sortie non vide.
  `--garder-dbg` et `--exclure` jouent leur rôle.
- Les 31 paquets jammy ont été publiés avec une clé jetable. `verifier` ne trouve aucun problème, et apt lit les
  31 paquets et leurs dépendances.

Ces 13 points restent conformes avec la règle de la révision : tous les paquets de la GA.4 portent `+zcsng1`.

`--publie`, essai du 2026-11-09 (5 points de plus, 18 en tout, sur les mêmes archives GA.4) : un pool qui porte le
`zimbra-openssl` de `c/` (même nom et même version que celui de `a/`, autres octets) fait refuser l'assemblage de `a/`,
les deux empreintes dites, rien d'écrit ; un pool qui porte les octets de `a/` laisse passer, et `assemblage.json` le
note ; un répertoire sans `pool/` est refusé.
`--chaine` et la révision ont leurs propres essais, avec ceux de `controler.py` (ci-dessous).

`--precedente <archive>` prend l'archive de la GA précédente, de la même série. Chaque paquet retenu dont elle porte le
nom ne doit pas être plus bas que le sien, selon `dpkg --compare-versions`. Sinon, l'assemblage est refusé, les deux
versions dites, et rien n'est écrit : apt ne monterait pas ce paquet, et `full-upgrade` refuserait toute l'archive.
`--precedente` et `--zimbra` comparent par la même fonction, `dpkg_compare` : un code de dpkg autre que 0 (oui) ou 1
(non), une version qu'il refuse par exemple, est un refus de l'assemblage, jamais un « non » qui laisserait passer.
Un nom que porte la GA précédente et que l'ensemble n'a plus est seulement nommé (un paquet retiré exprès, comme
`zimbra-dnscache`). `assemblage.json` note l'archive, son empreinte et les comptes (`ga_precedente`). L'envoi d'une
GA passe `--precedente`, comme il passe `--zimbra`.

Essais du 2026-12-04, par `outils/depot/essais/precedente.sh <travail>` (archives factices de `faux-deb.py`, python3 et
dpkg, sans conteneur, 9 points) :
- la date de l'amont (`zimbra-timezone-data` 4.0.0.1793337383 contre 4.0.0.1794232800) est refusée, les deux
  versions dites, rien n'est écrit ;
- la date de l'import passe, et `zimbra-dnscache` est nommé absent ;
- assemblage.json le note ;
- la même archive des deux côtés passe ;
- une archive de l'autre série est refusée, une archive sans paquet aussi ;
- sans `--precedente`, rien n'est comparé ;
- `dpkg_compare` : 0 donne oui, 1 donne non ; une version que dpkg refuse (code 2) est un refus, dans `below_zimbra`
  aussi. Ce point échoue sur l'assembler.py d'avant (« passé sans refus »).
Sur l'assembler.py d'avant, 7 des 8 premiers points échouent. Sur les vraies archives 2431, avant le correctif, comparées à
celles de la GA 113 : un seul refus par série, `zimbra-timezone-data`. Sur 25 noms, 24 sont comparés, et
`zimbra-dnscache` est nommé absent.

### Première publication (dépôt d'essai interne)

Sur la machine de construction et de signature, une fois la passe des paquets tiers finie. Le dépôt reste
interne : rien n'est copié vers `apt.eyona.com`, dont la mise en ligne reste à décider.

```sh
cd <arbre fluid-ng à jour>
T=<répertoire de travail>; DEPOT=<dépôt d'essai>; G=<GNUPGHOME de la sous-clé de signature>

# 0b. Le vérificateur de chaque module, sur les .deb FINAUX (ceux qui vont dans --paquet), avant d'assembler. Chaque module de
#    la GA reconstruit a son paquets/<module>/verifier.py, indépendant de son constructeur ; la GA 152 est partie à la
#    répétition avec un convert dont le manifeste nommait une classe absente du jar, faute d'avoir lancé celui-ci.
#    Python 3.14 (les .deb sont en zstd). Les modules à deux .deb prennent le second en argument (office-ds,
#    zimbra-onlyoffice : le Document Server amont). Dire au ticket de la GA lesquels ont tourné. Tout autre résultat que pass arrête.
for m in 2fa admin archive-keyring convert eas front gateway migrer office spell; do
    python3.14 -I paquets/fluid-ng-$m/verifier.py <fluid-ng-$m_*.deb du jeu> | tail -n 2
done
python3.14 -I paquets/fluid-ng-office-ds/verifier.py <fluid-ng-office-ds.deb> <onlyoffice-documentserver.deb> | tail -n 2
python3.14 -I paquets/zimbra-onlyoffice/verifier.py <zimbra-onlyoffice.deb> <onlyoffice-documentserver.deb> | tail -n 2

# 0c. Les branches qu'une relecture a jugées CONFORMES et qui ne sont pas dans la ligne. Le registre
#    outils/depot/branches-conformes.txt nomme chaque branche de ce genre avec son état : jointe (joined),
#    reprise (taken, par quel commit de la ligne) ou écartée par écrit (set aside : quelle GA la prend, ou la décision). « taken » ne
#    prouve que ceci : le commit nommé est un ancêtre de la ligne ; l'auteur nomme celui qui porte le contenu de la branche. La ligne du
#    registre vient de l'auteur, dans le commit de son ff ou de sa poussée, sous le nom de branche que la relecture donne dans son
#    verdict (l'assemblage la pose à la jonction si l'auteur ne l'a pas fait). L'outil refuse tant qu'une branche du registre a des commits
#    (`git log --cherry-pick --right-only <ligne>...<branche>`) que la ligne n'a pas, et tant qu'une « set aside » n'a pas sa raison.
#    Récupérer d'abord tous les dépôts distants (les branches du dépôt open-source arrivent en `os/<branche>`). Rien ne s'assemble avant que cela passe. L'essai : outils/depot/essais/branches-non-jointes.sh.
python3 -I outils/depot/branches-non-jointes.py <ligne, par exemple origin/fluid-ng/ga153> outils/depot/branches-conformes.txt --remote os

# 0d. Les versions contre l'archive de la GA précédente, pour chaque série : aucun paquet de l'archive neuve sous son homonyme de la
#    précédente, comme `dpkg --compare-versions` le lit. Le suffixe `+zcsng<n>` ne montre pas une rétrogradation : les cinq paquets qui portent
#    la date du dernier patch de zm-mailbox descendaient à la première construction de l'archive 2446 (dernier patch daté du 14-12,
#    celui de la 2445 du 21-12), sous un +zcsng3 plus haut. À lancer sur l'archive de la construction, avant le réemballage ;
#    l'assembleur fait la même chose sur ce qu'il garde (`--precedente`, étape 1). Le code 1 refuse, avec les deux versions dites. L'essai : outils/depot/essais/precedente.sh.
python3 -I outils/depot/versions-archive.py jammy <zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz> <archive de la GA précédente, même série>
python3 -I outils/depot/versions-archive.py noble <zcs-10.1.21_GA_<n>.UBUNTU24_64.<date>.tgz> <archive de la GA précédente, même série>

# 1. Assembler, une série après l'autre. Rien ne doit être refusé ni laissé sans dépendance.
#    --publie : le dépôt où l'on publiera, s'il a déjà un pool (sinon, l'omettre).
python3 -I outils/depot/assembler.py "$T/jammy" jammy --chaine <passe jammy> --recettes <ses recettes> \
    --archive <zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz> --paquet <paquets/* construits> --exiger-dependances \
    --precedente <archive de la GA précédente, même série> --publie "$DEPOT"
python3 -I outils/depot/assembler.py "$T/noble" noble --chaine <passe noble> --recettes <ses recettes> \
    --archive <zcs-10.1.21_GA_<n>.UBUNTU24_64.<date>.tgz> --paquet <paquets/* construits> --exiger-dependances \
    --precedente <archive de la GA précédente, même série> --publie "$DEPOT"
#    Relire les deux assemblage.json : par origine, exclus, refusés, dépendances.

# 1b. Chaque recette de tiers que la ligne change a son paquet dans chaque assemblage, à la version de la recette (le pool est pris
#    en bloc, sans interroger les recettes : le premier assemblage du kit de répétition de la GA 154 portait le pool de la GA 153, et
#    cinq recettes changées par les patchs 0128 à 0133 étaient les anciens paquets, sans rien pour le dire). <n> est le dernier patch de
#    la GA précédente (0127 pour la GA 154). info.jsonl : chaine.py --info-seulement sur les recettes telles qu'elles sont, un par série.
#    Le code 1 refuse. Les tiers de ces recettes sont construits par la chaîne (une passe de chaine.py --seulement sur ces recettes, images
#    et graines comme les passes d'avant), jamais pris d'une autre chaîne. L'essai : outils/depot/essais/tiers-recettes.sh.
python3 -I outils/depot/tiers-recettes.py jammy "$T/jammy" <info-jammy.jsonl> --recettes <packages/ des recettes> \
    --patchs sources/packages/10.1.21 --depuis <n>
python3 -I outils/depot/tiers-recettes.py noble "$T/noble" <info-noble.jsonl> --recettes <packages/ des recettes> \
    --patchs sources/packages/10.1.21 --depuis <n>

# 2. À blanc : ce qui serait publié, sans signer ni écrire.
python3 -I outils/depot/depot.py publier "$DEPOT" jammy "$T/jammy" --gnupghome "$G" --essai
python3 -I outils/depot/depot.py publier "$DEPOT" noble "$T/noble" --gnupghome "$G" --essai

# 3. Si la sous-clé a une phrase de passe : la donner une fois à l'agent, dans ce terminal.
export GPG_TTY=$(tty)
echo essai | gpg --homedir "$G" --local-user 'DB994BDDFB9B10D7E85E5864124735B446ABC52D!' --sign > /dev/null

# 4. Publier. La sous-clé et la clé publique sont celles par défaut (DB99… et outils/depot/zcs-ng-apt.asc).
python3 -I outils/depot/depot.py publier "$DEPOT" jammy "$T/jammy" --gnupghome "$G"
python3 -I outils/depot/depot.py publier "$DEPOT" noble "$T/noble" --gnupghome "$G"

# 5. Tout relire : signatures, index, pool, SHA256SUMS.
python3 -I outils/depot/depot.py verifier "$DEPOT"

# 6. Contrôler avant de servir (ci-dessous). On ne sert que si les six contrôles passent.
python3 -I outils/depot/controler.py "$DEPOT" --assemblage "$T/jammy" --assemblage "$T/noble" \
    --amont <index de Zimbra, copiés par outils/miroir/apt.py --index-seuls>

# 7. Le SBOM produit, pour la veille CVE (docs/sbom-produit.md) : sur les deux assemblages, qui sont la GA entière,
#    dans l'arbre de la GA (les source.json des modules doivent donner les versions livrées).
python3 -I outils/faille/sbom-produit.py --version <numéro de la GA> --date <sa date> --recettes <ses recettes> \
    --serie jammy="$T/jammy" --serie noble="$T/noble" --ivy <dépôts de Zimbra de la construction> \
    --sortie "$T/sbom" --publier <répertoire des produits de veille-cve>
#    Relire controle.json : aucun jar non identifié de plus, aucune recette absente sans raison.
```

**Contrôler avant de servir** : `outils/depot/controler.py` relit le dépôt publié, sans rien écrire.

| Contrôle | Ce qui doit être vrai |
|---|---|
| C1 | `depot.py verifier` : signatures, `Release` et ses fichiers, pool et index, `SHA256SUMS` |
| C2 | `Valid-Until` selon la règle : absent tant que `--valide-jours` vaut 0 ; sinon présent, à venir, et pas au-delà de N jours après `Date` |
| C3 | l'index courant de chaque suite est son assemblage, exactement (mêmes paquets, mêmes SHA-256), et l'assemblage est entier : fait avec `--chaine`, rien de refusé, toutes les dépendances satisfaites |
| C4 | ce que nous construisons porte le `+zcsng<n>` de `sources/revision-zcsng`, un paquet de `paquets/` son `-zcsng<m>` ou `-fluidng<m>` |
| C5 | aucun paquet publié sous un nom et une version qu'a l'amont. Les index des dépôts de Zimbra sont lus dans une copie de leurs index signés (`<amont>/<dépôt>/dists/<suite>/`, faite par `outils/miroir/apt.py --index-seuls`, depuis notre miroir ou depuis `repo.zimbra.com`), après que `gpgv` a vérifié leur signature contre la clé épinglée (`outils/miroir/zimbra-apt.asc`, empreinte dans `apt.py`). Si aucun index n'est lu pour une suite, le contrôle échoue : il ne prouverait rien |
| C6 | rien de ce qu'un assemblage a écarté par règle (`EXCLUDED` d'`assembler.py`, vide aujourd'hui, et ses `--exclure`), ni dans un index ni dans le pool ; chaque assemblage porte `EXCLUDED`. La sortie dit si un tel paquet a été offert, puis écarté |
| C7 | avec `--precedent <dépôt>` (le dépôt de la publication d'avant) : sous le même numéro d'archive (celui de `zimbra-core`), aucun paquet du dépôt (le nôtre, celui de l'archive, un tiers) hors de `SERVICES` de l'installeur ne change de version ni n'arrive ; le vide de transition d'un service monte avec lui. La route services ne met à jour que `SERVICES`, et la route complète refuse une archive inchangée (`same_ga_refusal`) : un jar de mailboxd ou un module à part qui change veut un numéro d'archive neuf. Essai : `outils/depot/essais/meme-archive.py` (rouge : fluid-ng-2fa 0.9.5.2 → 0.9.5.3 sous l'archive 2441, la première forme de la GA 142) |
| C8 | avec `--precedent` aussi : aucun paquet publié sous les mêmes nom, version et architecture que dans la publication d'avant avec d'autres octets (apt ne voit aucune mise à jour, et ce que l'ancien épingle reste : le `Pre-Depends` exact d'un vide de transition, par exemple). Essai : `outils/depot/essais/meme-archive.py` (rouge : `fluid-ng-eas` 0.2.2-zcsng1 refait pour un `fluid-ng-eas` en fluidng2) |

Le code de sortie n'est 0 que si les huit passent (six sans `--precedent`).

Essais du 2026-11-08, sur ce poste, sans conteneur ni dpkg (`outils/depot/essais/controler.sh <travail>`). Les paquets
factices sont faits par `faux-deb.py`, et les clés sont jetables : la nôtre, et une qui joue celle de Zimbra pour un
faux miroir signé. Les recettes factices sont un dépôt git. 51 points, conformes sous Python 3.15 et 3.11 :
- **`--chaine`** :
  - une passe entière est prise. Elle compte `beta`, reconstruite après un échec, et `gamma`, qui vient après une
    section RHEL6 comme dans le vrai `build-order`. Le `-dbg` et `zcs-ng-exclu` (`--exclure`) sont écartés, et
    `EXCLUDED` est vide ;
  - sont refusés, sans rien écrire :
    - une recette jamais construite, placée après la section ;
    - une ligne indentée hors section, que `chaine.order` refuse ;
    - une dernière construction en échec ;
    - des `sorties/` autres que `chaine.jsonl` ;
    - une recette hors de `build-order` ;
    - une ligne d'une autre série ;
    - `--chaine` sans `--recettes` ;
  - `NO_PACKAGE` : une recette listée et sans paquet est acceptée, et gardée dans `assemblage.json`. Une recette
    listée qui a des paquets est refusée, comme une recette listée absente de `build-order` ;
  - `RETIRED` : une ligne de `thirdparty/httpd`, de la vraie liste, dans une passe dont `build-order` ne la nomme
    plus, est laissée de côté et dite. Aucun de ses paquets n'est dans l'assemblage, et `assemblage.json` la note.
    Une recette listée que `build-order` nomme encore est refusée, sans rien écrire ;
  - témoin : avec le `chaine.order` d'avant f3f5d1e, arrêté au premier en-tête, ces essais échouent dès le
    premier point ;
- **contre l'arbre final** :
  - refus d'une recette changée après sa construction, de `package.def` changé, d'un `pvers` changé, d'un
    `info.jsonl` d'un autre arbre, d'une ligne construite depuis une recette pas commitée et de recettes
    d'aujourd'hui pas commitées ;
  - `versions.def` changé, avec `zname` et `pvers` identiques : accepté, et signalé ;
  - lignes sans arbre : refus sans `--sans-arbre`, sans `--arbre-ancien`, ou avec un arbre inconnu. Accepté avec
    les deux, et `assemblage.json` porte la raison, les recettes et le `git diff --stat`. `--sans-arbre` est de trop
    quand toutes les lignes ont leur arbre ;
- **la révision** : sont refusés un paquet de la chaîne en `+zcsng2` et un paquet de `paquets/` sans `-zcsng<m>` ou `-fluidng<m>` ;
- **`apt.py --index-seuls`** : depuis le faux miroir (`file://`), il copie `InRelease` et les index, sans pool, et
  `controler.py` passe sur cette copie. Un amont signé par une autre clé que celle attendue est refusé. Passé sur
  `repo.zimbra.com` (dépôt `1010`) le 2026-11-08 : 604 Ko d'index, signature vérifiée, 365 paquets lus pour jammy et
  307 pour noble ;
- **`controler.py`** :
  - sur la publication, tout passe. C5 lit l'index de l'amont (et passe sur un dépôt qui n'a pas la suite), et C6
    dit que `zcs-ng-exclu` a été offert puis écarté. Un `Valid-Until` de 7 jours passe quand on l'attend ;
  - chaque contrôle échoue sur ce qu'il doit voir :
    - C1 : un octet changé dans le pool ;
    - C2 : un `Valid-Until` attendu mais absent, ou présent quand la règle n'en veut pas ;
    - C3 : un index autre que l'assemblage, ou un assemblage sans `--chaine` ;
    - C4 : un assemblage fait avec une autre révision ;
    - C5 : un nom et une version de l'amont publiés, aucun index de l'amont pour la suite, ou un amont signé par
      une autre clé ;
    - C6 : un `zcs-ng-exclu`, écarté par `--exclure`, déposé dans le pool.

**Servir le dépôt, le temps de l'essai** : `python3 -m http.server`. Il suit les liens symboliques (`dists/`,
`instantanes/<passe>/pool`) et répond à plusieurs requêtes à la fois. On le lie à l'adresse interne vue de la VM,
pas à toutes les adresses, et on l'arrête après l'essai :

```sh
python3 -m http.server <port> --bind <adresse interne> --directory "$DEPOT"
```

Le http suffit pour un essai interne : apt vérifie la signature d'`InRelease` et les empreintes de chaque index
et de chaque paquet, et un octet changé est refusé (`outils/depot/essais/apt.sh`, étapes 6 à 9). Le dépôt
public sera servi en https.

**La VM d'essai**, installée en `miroir-zimbra` :

1. Dans son fichier de réponses, mettre `APT_REPOSITORY=fluid-ng` et `APT_URI=http://<adresse interne>:<port>`.
   Lancer `fluid-ng-installer check`, qui lit l'`InRelease` du dépôt, puis `fluid-ng-installer configure`. La source
   et le pin (sur l'adresse) sont posés, et la source de `miroir-zimbra` est remplacée.
2. `apt-get -s dist-upgrade`, à relire : on attend nos paquets tiers (`+zcsng1`) à la place de ceux de Zimbra,
   et rien de retiré. Si le miroir de Zimbra porte une version amont plus récente que celle de notre chaîne, le
   pin fait redescendre vers la nôtre. Ces lignes se lisent une à une. `apt-get -y` refuse alors de redescendre
   sans `--allow-downgrades`, à ne donner qu'en connaissance de cause.
3. `apt-get dist-upgrade`, puis `zmcontrol restart`, puis les essais de `essais/serveur.py`.
4. `sudo python3 -I essais/apt.py --accepter-http` : on attend 9 OK.

### Vérifier une installation

```sh
sudo python3 -I essais/apt.py [--mode fluid-ng|miroir-zimbra] [--sans-update]
```

Sur le serveur installé, sans autre dépendance que la bibliothèque standard (Python 3.10 et plus). Le mode est lu
dans la source. Le script écrit une ligne `OK` ou `FAIL` par point, et ne rend 0 que si tout passe :

1. `fluid-ng.sources` (`zcs-ng.sources` sur un serveur posé avant la GA 152, jamais les deux) : à root,
   en 0644, un seul paragraphe, la bonne série, en https, `Signed-By` sur notre trousseau ;
2. le trousseau : la clé principale attendue, et elle seule, modifiable par root seul ;
3. plus rien de Zimbra : aucune de ses sources, et sa clé dans aucun trousseau global (`trusted.gpg`,
   `trusted.gpg.d`, lus sans gpg) ;
4. le pin : priorité 1001 sur l'hôte de notre dépôt ; aucun pin en `miroir-zimbra` ;
5. `apt-get update` : aucun avertissement sur notre source, aucun message de signature ;
6. apt utilise notre source (`o=zcs-ng`), et aucune adresse `zimbra.com` ;
7. les paquets `zimbra-*` et `fluid-ng-*` :
   - en `fluid-ng`, ce sont les nôtres, en 1001, ou en 1002 pour ceux de la GA installée, présents dans notre
     dépôt ;
   - en `miroir-zimbra`, aucun des nôtres n'a pour candidat une version du miroir de Zimbra ;
8. `apt-get -s dist-upgrade` : rien des nôtres n'est remplacé par une version d'ailleurs, rien n'est retiré, et
   rien des nôtres n'est descendu. Un `zimbra-*` installé au-dessus de notre dépôt, que le pin à 1001 descendrait,
   est nommé (`docs/installeur.md`, « Au-dessus de notre dépôt ») ;
9. les paquets de la GA installée (la liste de l'installeur) : chacun à sa version, son candidat, en 1002
   (`docs/installeur.md`, « Les paquets de la GA »). Passe sur un serveur que `fluid-ng-installer` n'a pas posé.

Dans `outils/depot/essais/apt.sh` (étape 12, jammy), le script passe ses 9 points sur l'apt posé par
`zcsngConfigureApt`. On abîme ensuite cet apt de trois façons :

| Ce qu'on change | Ce que dit le script |
|---|---|
| une version plus haute d'un des nôtres, sans suffixe, offerte par une autre origine | rien : le pin la tient à l'écart |
| la même chose, le pin retiré | `FAIL` en 4, 7 et 8 |
| la clé de Zimbra posée dans `trusted.gpg.d`, et une source `repo.zimbra.com` | `FAIL` en 3 |

On pose ensuite la source, le pin et la clé d'avant la GA 152 à côté des nouveaux : apt refuse les deux
sources (« Conflicting values set for option Signed-By »), et le script dit `FAIL` (en 1, 2 et 4 au moins). Les nouveaux
noms retirés, il passe sur les anciens seuls ; `zcsngConfigureApt` remet alors les nouveaux noms et retire les
anciens.

### La clé sur les serveurs : `zcs-ng-archive-keyring`

La copie de la clé que pose `zcsngConfigureApt` (`/etc/apt/keyrings/fluid-ng-apt.asc`) ne change qu'à une nouvelle
installation ou à un `configure`. La sous-clé de signature expire le 2028-11-06. Une fois prolongée, la clé publique
change, et un serveur qui ne l'a pas reçue refusera le dépôt (`EXPKEYSIG`).

Le paquet `zcs-ng-archive-keyring` (`paquets/zcs-ng-archive-keyring/`) porte la clé en binaire dans
`/usr/share/keyrings/zcs-ng-archive-keyring.gpg`, comme `ubuntu-keyring`. Une source y pointe par `Signed-By`.
Contrairement à `ubuntu-keyring`, il ne pose **rien** dans `trusted.gpg.d` : la clé n'est crue que par la source
qui la désigne. Une clé republiée devient une nouvelle version du paquet, publiée dans le dépôt et signée par la
sous-clé encore valable. Les serveurs la reçoivent avec les autres mises à jour.

- **Construction** : `construire.py <sortie>`. La clé est `outils/depot/zcs-ng-apt.asc`, contrôlée contre
  `cle.json` (empreinte du fichier, clé principale, sous-clé de signature). La version est la date de publication
  de la clé (`2026.11.08-zcsng1`). Deux constructions donnent les mêmes octets (`edab6f59…` aujourd'hui), sans
  dpkg ni gpg.
- **Vérification** : `verifier.py <paquet>` contrôle les champs de `control`, l'absence de script de mainteneur,
  les fichiers, leurs droits et `md5sums`. Il exige aussi un trousseau binaire à une seule clé principale, celle
  de `cle.json`, avec la sous-clé de signature, et rien sous `/etc`.
- **Republier la clé** : prolonger la sous-clé avec la clé principale, republier `zcs-ng-apt.asc`, puis mettre à
  jour `cle.json` (empreinte du fichier, date, version). Ensuite construire, publier dans les deux séries, et
  signer avec la sous-clé, toujours valable. Le faire bien avant l'échéance : un serveur éteint ou non mis à jour
  ne reçoit la clé qu'à sa prochaine mise à jour.
- **Remplacer la sous-clé** (rotation) :
  1. ajouter la nouvelle sous-clé ;
  2. publier un trousseau qui porte l'ancienne et la nouvelle, signé par l'ancienne ;
  3. attendre que les serveurs l'aient reçu ;
  4. signer avec la nouvelle ;
  5. révoquer l'ancienne et republier le trousseau.

  Une sous-clé compromise suit le même chemin, mais l'attaquant peut retenir les serveurs sur l'ancien trousseau :
  il faut alors passer sur chacun, par `fluid-ng-installer configure`.

Essais (`outils/depot/essais/`, jammy et noble) :

- le trousseau v1, construit avec la clé jetable, est publié ;
- la sous-clé est prolongée, et le trousseau v2 publié ;
- un serveur installe v1 depuis l'instantané qui le porte, pointe sa source sur `/usr/share/keyrings`, puis reçoit
  v2 par apt (`--only-upgrade`) ;
- `apt-get update` reste sans avertissement, et `essais/apt.py` passe ses 9 points ;
- le paquet retiré, apt refuse la source (`NO_PUBKEY`) ;
- `verifier.py` refuse un trousseau d'une autre clé que celle de `cle.json`.

**Pas encore branché**, dans l'attente d'une décision : ni `install.sh` ni l'installeur n'installent le paquet, et
`zcsngConfigureApt` écrit toujours `Signed-By` sur la copie de `/etc/apt/keyrings`. Le branchement proposé :

1. livrer le paquet dans l'archive, à côté des autres `.deb` ;
2. faire installer le paquet par `zcsngConfigureApt` avant la source ;
3. pointer `Signed-By` sur `/usr/share/keyrings/zcs-ng-archive-keyring.gpg` quand le paquet est là, sur la copie
   sinon.

`essais/apt.py` accepte déjà les deux chemins.

## La chaîne

Chaque étape a une entrée, une sortie et un essai. Rien ne passe à l'étape suivante sans son essai.

| Étape | Outil | Sortie | Essai |
|---|---|---|---|
| 0. Importation (veille) | `outils/miroir/` | miroirs à jour, journal de ce qui a changé | signatures et empreintes ; relecture humaine de ce qui entre |
| 1. Sources | `outils/conteneur/preparer-sources.sh` | dépôts patchés, poussés dans `src/<dépôt>.git` | arbre vérifié contre `sources/<dépôt>/<version>/arbre` |
| 2. Construction | `outils/conteneur/construire-archives.sh` | archives 22.04 et 24.04, empreintes, SBOM | construction sans réseau ; deux constructions du même commit donnent les mêmes octets |
| 3. Archive | `essais/archive.py` (à écrire) | rapport | contenu, propriétaires, routes, aucune adresse de Zimbra dans la configuration du dépôt |
| 4. VM jetable | `outils/vm/` | VM installée par `fluid-ng-installer` | `essais/serveur.py`, `essais/exterieur.py`, puis `serveur.py --marqueurs` |
| 5. Rapport | pipeline | rapports JSON, résumé, artefacts | un seul `FAIL` arrête la chaîne |
| 6. Publication | `outils/depot/depot.py`, à la main | canal `testing` | signature humaine, hors CI ([maintenance.md](../maintenance.md)) ; `depot.py verifier` avant copie vers le serveur public |

Le pipeline est un script qui enchaîne ces étapes sur la machine de construction. Le fichier de CI de GitLab ne fera que
l'appeler : la même commande tourne à la main, dans le CI, ou en urgence sur un poste.

L'étape 1 applique chaque série avec `git am --keep-cr` (`preparer-sources.sh` et `essais/tri-images/tri-images.sh`) : un patch
d'un fichier en fins de ligne CRLF (zm-ajax 0003, `ZMsg_fr.properties`) garde ses CR, que `git am` enlève sinon, et le patch
ne s'applique plus. Aucun autre patch de `sources/` n'a de CR.

## Les essais

Les essais vivent dans `essais/`, en Python, sans autre dépendance que la bibliothèque standard. Ils tournent sur
un serveur fraîchement installé, et sur n'importe quelle machine voisine.

- **`serveur.py`** se lance en root sur le serveur. Ses groupes :
  - **installation** : services, version, secrets laissés par l'installation ;
  - **fonctionnel** : HTTPS, SOAP, connexion web, envoi et réception par SOAP et par SMTP, IMAPS, POP3S, Document
    Server, front, ActiveSync. La connexion web (F12) se fait comme dans un navigateur : formulaire, `login_csrf`,
    cookie `ZM_TEST`, `client=preferred`, renvois suivis. Elle passe quand le client Classic s'ouvre, avec un cookie
    `ZM_AUTH_TOKEN`, sans marqueur de l'interface moderne ni panneau d'erreur. Une classe de service restée sur
    `modern`, que la mise à jour retire, mènerait sinon à `/modern/`, qui répond 404 ; F3, en SOAP, ne le voit pas.
    Les renvois ne sont suivis qu'en https, sur le nom du serveur. Le compte d'essai n'est que dans la classe par
    défaut : F12 lit donc aussi toutes les classes, en lecture seule (`zmprov -l gac -v`). Il donne une ALERT quand
    certaines sont sur `modern`, avec leur nombre et jamais leur nom, ou quand une classe, ou leur liste, ne se lit
    pas ;
  - **amavis** : un mail sain, un GTUBE et un EICAR, traités par amavisd (AV1 à AV3). Chacun est sauté quand le
    `zimbraServiceEnabled` du serveur n'a pas ce qu'il demande : `amavis` et `antivirus` ou `antispam` pour AV1,
    `amavis` et `antispam` pour AV2, `amavis` et `antivirus` pour AV3. Les paquets peuvent être installés et leurs
    services laissés inactifs : c'est la configuration du serveur, pas un défaut ;
  - **securite** : voir le tableau ci-dessous.

  Il crée des comptes jetables dans la classe de service par défaut, dont les mots de passe sont tirés au hasard,
  passés à zmprov par stdin et jamais imprimés, puis il les supprime.
- **`tiers.py`** se lance en root sur le serveur, avec le `versions.def` de la série packages dont l'archive est
  faite : `sudo python3 -I essais/tiers.py <versions.def>`. Il vérifie les paquets tiers que nos patchs changent.
  Il ne s'arrête pas à leur version, il s'en sert :
  - poignée de main TLS de notre OpenSSL, curl et son bundle ;
  - EICAR trouvé par clamd, aussi dans un RAR ;
  - set et get sur memcached, une requête DNS au cache ;
  - ZeroMQ d'amavis, un PNG dessiné par RRDs ;
  - Mail::DKIM chargé par amavisd et par le greffon de SpamAssassin, des signatures RSA de 1024 et 2048 bits, des
    signatures sans `h=`, sans From dans `h=` ou sans `bh=` (S1 à S4, `essais/dkim.pl`) ;
  - truststore de mailboxd et Jetty ;
  - correcteur en français et en allemand ;
  - un mail livré par Postfix, une recherche authentifiée dans OpenLDAP ;
  - une procédure stockée dans MariaDB ;
  - HTTP/2 et IMAPS par nginx.

  Il lit aussi les NEEDED de tous les objets ELF de `/opt/zimbra/common`. Aucun ne doit demander un soname remplacé
  (`libxml2.so.2`, net-snmp `.so.35`, OpenLDAP 2.4, OpenSSL 1.x), et tous doivent se trouver. Il ne garde rien :
  les fichiers vont dans un répertoire temporaire, et la clé memcached, la base MariaDB et le compte d'essai sont
  effacés. Les mots de passe passent par un fichier 0600 ou par l'environnement d'une seule commande.
- **`exterieur.py`** se lance depuis une autre machine. Il vérifie les ports exposés, TLS, les certificats et le relais ouvert. Avec
  `--console-ouverte`, lancé d'une machine hors d'`ADMIN_NETWORKS`, E1 attend 9071 comme R0 le
  déclare et jamais 7071, et E8 vérifie sous `ngadmin` que Classic répond 403 sur 9071 et que `/ngadmin` est servi.

**Les essais de R0**, la console d'administration ouverte au réseau (S17 et suivants de `serveur.py`), vérifient les
protections sur lesquelles R0 repose : double authentification des administrateurs, pare-feu, Classic réservé à
`ADMIN_NETWORKS` par nginx, débit borné sur 9071.
- **L'état de R0 se lit sur le serveur** : la table `inet fluid_ng` chargée, qui ouvre 9071 au monde ou non, et les routes
  de `/etc/fluid-ng/nginx.d` (le `return 403` qui réserve Classic, `limit_req`). Quand rien ne le dit, faute de table de
  l'installeur, `--console-ouverte non|ngadmin|tout` (ou `no|ngadmin|all`) donne le choix d'`OPEN_CONSOLE`.
- **Comptes jetables** : des administrateurs délégués sans aucun droit, créés par l'essai et supprimés à la fin, même en
  échec. Leurs mots de passe et leurs secrets TOTP ne sont jamais imprimés. Les résultats ne nomment ni le serveur, ni
  son adresse, ni le domaine, ni un compte : ils comptent.
- **Inventaire de l'admin SOAP** : l'installeur (`zmprov fc`) et le `zmmailbox -z` de `serveur.py` et `proxy.py`
  passent par le compte zimbra, que le second facteur exempte. Des administrateurs jetables n'ont pas tous les réglages
  que `configure` pose (`ADMIN_ATTRS`) : ceux de S18 à S21 et de S27, faits ainsi
  exprès :
  - avec `fluid-ng-2fa`, R0 ou non, un `configure` passé pendant qu'ils existent leur pose ces réglages : S19, S21 et S27
    cassent ;
  - sous R0, ils mettent aussi `status` en faute le temps de leur passage ; hors R0, `status` le dit en ALERT.
- **S17 et H2** : un administrateur sans `zimbraFeatureTwoFactorAuthAvailable` et `Required` à TRUE est un ÉCHEC quand
  le serveur montre que son installeur les pose, une ALERT sinon. Le montrent : R0 ouvert dans la table,
  `--console-ouverte`, les règles de R0 dans nginx, le verrouillage H3 sur des administrateurs. Un administrateur pas
  encore enrôlé reste une ALERT, même sous R0 (décision Q-C). Enrôlé veut dire, comme pour l'installeur
  (`TFA_ENROLLED`) : un secret TOTP présent et `zimbraTwoFactorAuthEnabled` à TRUE.
- **Aucun outil d'attaque** : les seuls essais faux volontaires sont ceux de S21 (4 mots de passe et 3 codes) et de S27
  (7 codes), sur leurs propres comptes, par 7071 en direct. Rien d'autre n'est changé sur le serveur ; S21 et S27
  déverrouillent leur propre compte par `zmprov ma`.
- **S22** compte les GET de `/ngadmin/connexion`, pas de `/` : le `return` de `/` passe avant `limit_req`, qui ne le
  compte jamais.
- **S25** est aussi strict que `status` de l'installeur. Une clé de préauth de domaine est un ÉCHEC sous `tout`. Sous
  `ngadmin`, c'est une ALERT qui dit son motif : hors d'`ADMIN_NETWORKS`, 9071 renvoie `/service/preauth` en 403 (H5,
  qu'E8 vérifie de l'extérieur). Elle redevient un FAIL si les routes de nginx ne portent pas cette réserve.

Les commandes que lancent `serveur.py`, `tiers.py` et `apt.py` ne voient pas le terminal où l'essai tourne (screen,
tmux, `ssh -t`). Elles ont leur propre session et, faute d'entrée donnée, lisent `/dev/null`, comme sous cron :
- `zmprov` sans commande, à qui l'on passe ses commandes sur l'entrée standard, active l'édition de ligne
  (`command_line_editing_enabled`, vrai par défaut). Celle-ci prend le terminal de contrôle quand il y en a un
  (`stty -icanon min 1 < /dev/tty`), et l'essai attend alors au clavier. `su - zimbra -c` ouvre déjà une session
  à lui, sans terminal ; `sudo -u zimbra -i` et une commande lancée en root directement gardent le terminal ;
- une question, comme la confirmation de `zmprov -l`, lit l'entrée standard : sans entrée, `/dev/null` y répond,
  et non le clavier.

`essais/sans-terminal.sh <travail>` le vérifie dans une jammy jetable, sous `script` qui donne un terminal à l'essai,
avec un `zmprov` factice qui fait de même (8 points). Un témoin montre l'attente par `sudo -i` ; les fonctions d'avant
attendaient dans 4 cas sur 6.

Chaque essai de sécurité nomme l'attaque qu'il rejoue :

| Essai | Rejoue |
|---|---|
| S1 | zimbra remplace un binaire que `sudoers` lui permet de lancer en root (classe de CVE-2022-37393) |
| S2 | zimbra modifie un script que root lance par systemd, cron ou logrotate (ZS-176 et sa suite) |
| S3 | ZS-176 : élévation par l'arbre de Document Server |
| S4 | ZS-177 : Document Builder joint depuis l'extérieur, sous plusieurs graphies |
| S5 | clés, mots de passe et journaux de `zmsetup` (`localconfig.xml`, clés privées, `sqlMigration.log`) illisibles pour les autres utilisateurs |
| S6 | service interne (memcached, MariaDB, amavis, Document Server…) à l'écoute hors de la boucle locale |
| S7 | appel du serveur vers zimbra.com |
| S8 | plage d'adresses dans `zimbraMailTrustedIP` |
| S9 | route nginx ajoutée par zimbra |
| S11 | mot de passe en clair avant STARTTLS (IMAP, POP, SMTP) |
| S14 | rotation en root dans un dossier de zimbra (logrotten) |
| S16 | lecture de `nginx.access.log` : ce que les utilisateurs ont cherché dans le webmail ou la console |
| S17 | session d'administration au seul mot de passe, par un administrateur sans double authentification ou par un compte système |
| S18 | mot de passe seul d'un administrateur enrôlé, sur Classic par 9071 ou 7071 ; jeton provisoire pris pour une session |
| S19 | session de `/ngadmin` sans second facteur, ou pour un administrateur pas encore enrôlé |
| S20 | session d'administration par le 443 |
| S21 | devinette du second facteur d'un administrateur ; verrouillage d'un administrateur par des mots de passe faux |
| S22 | inondation de 9071 ouvert au monde |
| S23 | 7071 ou un port interne ouvert au monde par une règle trop large ; 9071 ouvert sans que R0 le dise |
| S24 | règle du pare-feu ajoutée ou retirée à la main, table perdue, unité désactivée, sans que rien le signale |
| S25 | préauthentification de domaine sous R0 : une session sans second facteur |
| S26 | extension de double authentification absente ou à moitié installée, alors que la console ou R0 en dépendent |
| S27 | devinette du second facteur d'un administrateur : codes faux comptés jusqu'au seuil, effacés par un code juste ou par `zmprov ma` |
| S28 | exécution de pages JSP côté serveur par les Zimlets : `zimbraZimletJspEnabled` à TRUE sur le serveur (valeur effective, lue par `zmprov gs`) |
| E1 | service interne joignable depuis le réseau ; sous `--console-ouverte`, 7071 joignable, ou 9071 autrement que déclaré |
| E2, E3 | TLS ancien accepté, certificat invalide |
| E4 | relais ouvert |
| E7 | en-têtes de durcissement HTTP |
| E8 | Classic joint sur 9071 depuis le réseau, sous R0 `ngadmin`, sous plusieurs graphies du chemin |

**Règle** : une faille corrigée ou bloquée laisse un essai qui rejoue l'attaque, et cet essai reste dans la suite.
C'est l'étape 3 de « Réagir à une faille » dans [maintenance.md](../maintenance.md). Une contre-mesure provisoire a le
sien aussi, qui montre le blocage.

## Journal des livraisons

Le fichier [CHANGELOG.md](../../CHANGELOG.md), à la racine, liste les versions construites (GA), du plus
récent au plus ancien, pour le mainteneur et pour qui installe : fonctions, corrections, versions des composants
tiers et des modules, et où chaque version tourne. Il est écrit en clair, sans jargon interne, et ne
décrit aucune faille (les correctifs de sécurité repris de l'amont n'y sont nommés que comme tels).

**Règle** : chaque fusion dans `fabrication` qui change ce qu'on livre — une fonction, une correction
visible, une version de composant tiers ou de module — ajoute sa ligne sous « À venir » dans
`CHANGELOG.md`. À la construction d'une GA, la section « À venir » est close sous le numéro de cette GA,
avec sa date et le commit de `fabrication`, et une nouvelle « À venir » vide s'ouvre au-dessus.

## Questions ouvertes

- Où vivent les miroirs et le dépôt apt une fois publics : quel serveur sert `git` et `apt` aux installations
  clientes ? En attendant, ils sont sur la machine de construction.
- La clé de signature du dépôt : qui la garde, où, et qui signe en l'absence de la personne habituelle ?
- La numérotation le jour où l'on ne suit plus l'amont. Jusque-là, on garde celle de l'amont plus le suffixe
  `+zcsng<n>` (« Versions »).
- **La clé publique sur les serveurs installés.** `zcsngConfigureApt` la copie depuis l'archive, ou depuis
  `zimbra-core`, quand il tourne : à l'installation, et à chaque `configure` de l'installeur. Une mise à jour par
  apt ne la renouvelle pas. Or la sous-clé expire le 2028-11-06. Si elle est prolongée sans que les serveurs
  reçoivent la clé publique republiée, apt refusera notre dépôt (`EXPKEYSIG`). Réponse proposée : le paquet
  `zcs-ng-archive-keyring`, construit et essayé (« Dépôt apt », « La clé sur les serveurs »). Son branchement
  dans l'installation attend une décision.
- **`Valid-Until`.** Sans lui, un miroir hostile peut servir indéfiniment un ancien index signé, et
  retenir un serveur sur des versions vulnérables. Avec lui, il faut re-signer avant l'échéance (une semaine
  pour Debian security), donc garder la sous-clé à portée d'un travail régulier. À décider avec la garde de la
  clé.
- **`miroir-zimbra` et nos paquets de même nom.** Les paquets `zimbra-*` installés depuis l'archive
  (`zimbra-common-*`, `zimbra-mbox-*`) ne sont protégés par aucun pin dans ce mode. Si le dépôt `1010` de Zimbra
  en porte une version plus haute, `apt upgrade` la prendrait. C'était déjà le cas avec `repo.zimbra.com` pour
  les GA.1 à GA.3. À vérifier sur une VM : `apt-cache policy zimbra-common-core-jar`.
