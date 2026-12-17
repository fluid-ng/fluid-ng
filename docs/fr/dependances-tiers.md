# Dépendances déclarées entre les paquets tiers (shlibs, Depends)

Étude du 2026-11-08, sans patch. La question : quand un paquet de Fluid-NG charge une bibliothèque d'un autre (par
son RUNPATH `/opt/zimbra/common/lib`), apt le sait-il ?

## Sources

- **Paquets** : les 211 paquets du dépôt 1010 de Zimbra en jammy, sans les -dbg, les dictionnaires, `clamav-db`,
  `openjdk` et `jetty`. On prend la version la plus récente de chacun, vérifiée par l'index signé. On relève :
  - les champs de contrôle ;
  - les fichiers `shlibs` et `symbols` ;
  - pour chacun des 477 objets ELF, son SONAME, ses NEEDED et son RUNPATH.
- **noble** : les Depends viennent de l'index noble signé du même dépôt. Les NEEDED sont supposés les mêmes qu'en
  jammy : les .deb noble n'ont pas été relevés.
- **Ubuntu** : quel paquet livre chaque soname, d'après les `Contents-amd64.gz` de jammy et de noble (instantané
  20261101T000000Z).
- **Recettes** : les `.shlibs` de notre série à l'arbre `cbac7663` (0001-0034).
- **Outils** : `outils/dependances/`, qui se rejouent dans un conteneur.
  - `scan.py` lit les .deb et produit `scan.jsonl`.
  - `consommateurs.py scan.jsonl consommateurs.json` résout les NEEDED par le RUNPATH.
  - `ubuntu.py jammy=… noble=…` lit les Contents.
  - `classer.py <Packages jammy> <Packages noble>` classe chaque lien.

## En bref

- **100 liens** d'un paquet vers une bibliothèque d'un autre paquet Zimbra. **60** sont déclarés dans les deux suites,
  **40** ne le sont pas.
- **31 des 40 tiennent à un seul fichier** : le `zimbra-openssl-lib.shlibs` dit `libssl 1.0.0` et `libcrypto 1.0.0`,
  alors que le paquet livre `libssl.so.3` et `libcrypto.so.3`. dpkg-shlibdeps ne trouve donc pas de règle chez
  nous et retombe sur le `libssl3` d'Ubuntu (`libssl3t64` en noble). Les 22 paquets (18 recettes) qui lient OpenSSL
  dépendent ainsi du libssl d'Ubuntu, et aucun de zimbra-openssl-lib, hormis la CLI zimbra-openssl, de même source,
  qui la déclare `(=)`.
- **La casse est prouvée** :
  - nos constructions demandent des symboles `OPENSSL_3.2.0` (curl, postfix), voire `OPENSSL_3.4.0` (clamav) ;
  - le libssl3 de jammy (3.0.2-0ubuntu1.30) s'arrête à `OPENSSL_3.0.3`, et la zimbra-openssl-lib 3.0.9, encore dans
    l'index 1010, n'a pas `OPENSSL_3.2.0` ;
  - notre zimbra-curl s'installe sans broncher à côté d'une zimbra-openssl-lib 3.0.9, puis
    `curl: /opt/zimbra/common/lib/libssl.so.3: version 'OPENSSL_3.2.0' not found (required by …/libcurl.so.4)`.
- **Les autres** :
  - **OpenLDAP** (4 liens) : corrigé par le 0024, à la reconstruction des consommateurs. En noble, rien n'est
    déclaré, et Ubuntu n'a pas `libldap-2.5.so.0`.
  - **zimbra-perl-berkeleydb** (1) : pas de zimbra-bdb-lib, et Ubuntu n'a pas de `libdb-5.2.so`.
  - **curl pour clamav** (2) : du bruit.
  - **libbsd en noble** (2) : du bruit.

## 1. Les producteurs

Ce sont les bibliothèques que d'autres paquets lient par NEEDED. Les modules chargés par `dlopen` ne figurent pas
ici, puisque personne ne les lie : modules d'Apache, `apr-util-1/*`, greffons SASL, overlays d'OpenLDAP, filtres
d'aspell, `libphp.so`.

| Recette | Paquet | Sonames livrés | shlibs de la série | Verdict |
|---|---|---|---|---|
| openssl | zimbra-openssl-lib | libssl.so.3, libcrypto.so.3 | `libssl 1.0.0`, `libcrypto 1.0.0` | **faux** : ne couvre pas la 3, d'où le libssl3 d'Ubuntu partout |
| openldap | zimbra-openldap-lib | libldap-2.5.so.0, liblber-2.5.so.0 | `libldap-2.5 0`, `liblber-2.5 0` | juste depuis le 0024 (le 1010 disait `-2.4 2`) |
| openldap | zimbra-lmdb-lib | liblmdb.so.0 | `liblmdb 0` | juste. Mais zimbra-lmdb-dev livre une vraie copie de `liblmdb.so`, et dh_makeshlibs lui a fabriqué `liblmdb 0 zimbra-lmdb-dev` (bruit) |
| clamav | zimbra-clamav-lib | libclamav.so.12, libclamunrar.so.12, libclamunrar_iface.so.12, libfreshclam.so.3, libclammspack.so.0 | `libclamav 7`, `libclamunrar 7`, `libclamunrar_iface 7` | **faux** : 7 au lieu de 12, et deux manquent. Seul consommateur, zimbra-clamav, qui déclare `(=)` |
| unbound | zimbra-unbound-lib | libunbound.so.8 | `libunbound 2` | **faux**. Seul consommateur, zimbra-unbound, qui déclare `(=)` |
| libevent | zimbra-libevent-lib | 5 bibliothèques | 4 lignes | `libevent_openssl-2.1 7` manque ; aucun consommateur |
| aspell | zimbra-aspell-lib | libaspell.so.15, libpspell.so.15 | `libaspell 15` | `libpspell 15` manque ; aucun consommateur |
| net-snmp | zimbra-net-snmp-lib | libnetsnmp*.so.45 | `… 45` | juste depuis le 0019 (le 1010 disait 30 pour des .so.35) |
| libxml2 | zimbra-libxml2-lib | libxml2.so.16 | `libxml2 16` | juste depuis le 0021 |
| libsodium | zimbra-libsodium-lib | libsodium.so.26 | `libsodium 26` | juste dans la base (le .deb 1010 disait 17) |
| mariadb | zimbra-mariadb-lib | libmysqlclient.so.18 | `libmysqlclient 18` | juste |
| postfix | zimbra-postfix | libmariadb.so.3 (1010) | `libmariadb 3 zimbra-postfix` | disparu avec le 0034, qui ne livre plus de bibliothèque |

Sont justes aussi : apr, apr-util, bdb (`libdb 5.2`, pour `libdb-5.2.so`), curl, cyrus-sasl, freetype, heimdal
(13 lignes), libart, libbsd, libltdl, libpng, opendkim, rrdtool, tcmalloc et zeromq. Aucun paquet n'a de fichier
`symbols`. La version minimale `(>= VERSION-ITERATION)` vaut la version amont construite, suivie de l'itération
générique de la souche (`1zimbra8.7b1`) : `(>= 1.4.6-1zimbra8.7b1)` pour un clamav `1.4.6-1zimbra8.8b4.22.04+zcsng1`.
C'est un peu en dessous du paquet construit, mais à la même version amont, et ce sont les versions amont qui
apportent les symboles.

## 2. Les consommateurs

Il y a 40 liens non déclarés. On lit ainsi les colonnes : « Ubuntu : X » veut dire que le Depends nomme le paquet
d'Ubuntu qui porte le même soname, à la place du nôtre ; « rien » veut dire que rien ne le couvre.

| Producteur | Consommateurs | jammy aujourd'hui | noble aujourd'hui | Avec des shlibs justes |
|---|---|---|---|---|
| zimbra-openssl-lib (31 liens) | apr-util-lib, clamav-lib, curl-lib, cyrus-sasl-lib, erlang, httpd, libevent-lib, net-snmp, net-snmp-lib, nginx, opendkim, opendkim-lib, openldap-lib, openldap-server, perl-crypt-openssl-random, perl-crypt-openssl-rsa, perl-dbd-mysql, perl-net-ssleay, postfix, rsync, unbound, unbound-lib | Ubuntu : libssl3 (perl-dbd-mysql : rien) | Ubuntu : libssl3t64 (httpd et perl-dbd-mysql : rien) | `zimbra-openssl-lib (>= 3.5.9-…)` |
| zimbra-openldap-lib (4) | postfix, opendkim (libldap et liblber) | Ubuntu : libldap-2.5-0 | **rien, et absent d'Ubuntu** | `zimbra-openldap-lib (>= 2.5.20-…)`, par le 0024 |
| zimbra-curl-lib (2) | clamav, clamav-lib | Ubuntu : libcurl4 | Ubuntu : libcurl4t64 | idem : clamav se construit contre le `libcurl4-openssl-dev` d'Ubuntu (`pkgadd_deb`) et charge le nôtre par son RUNPATH |
| zimbra-libbsd-lib (2) | opendkim, opendkim-lib | déclaré | rien (Ubuntu : libbsd0) | déclaré |
| zimbra-bdb-lib (1) | perl-berkeleydb | **rien, et absent d'Ubuntu** | **idem** | rien, tant que le control ne le nomme pas |

**Les modules Perl compilés** : 26 des 32 paquets Perl qui portent un `.so` sont en `Architecture: all`. Sur
ceux-là, dh_shlibdeps ne calcule rien, et seul le control écrit à la main compte.
- db-file, dbd-mysql, net-ldapapi, file-libmagic, net-libidn et xml-parser le nomment correctement.
- perl-berkeleydb oublie zimbra-bdb-lib.
- compress-raw-zlib nomme `zlib1g` depuis le 0033.
- Le `libssl.so.3` de perl-dbd-mysql venait de `mysql_config --libs` du 1010 (`-lmysqlclient -lm -lssl -lcrypto`).
  Le nôtre, après le 0031, ne donne plus que `-lmysqlclient -lm` : ce lien disparaît à la reconstruction.

**La dépendance de zimbra-mariadb-lib à zimbra-openssl-lib** : le paquet 1010 déclarait
`zimbra-openssl-lib (>= 1.0.2t)`. C'est une coïncidence : le shlibs périmé `libssl 1.0.0` correspondait aux copies
`lib/mysql/libssl.so.1.0.0`. Avec le 0031, elle disparaît. zimbra-openssl-lib reste retenu par
`zimbra-core-components → zimbra-openssl (>= 3.5.1) → zimbra-openssl-lib (=)`, si bien qu'`apt autoremove` ne
l'emportera pas.

## 3. Le risque concret

**Ce qui peut casser une installation ou une mise à jour :**

1. **La version minimale d'OpenSSL.** C'est prouvé ci-dessus. Une mise à jour partielle depuis notre dépôt
   (`apt-get install zimbra-curl`, `zimbra-postfix`…) sur un serveur qui garde une zimbra-openssl-lib plus ancienne
   installe le nouveau paquet sans tirer la nouvelle openssl. Le programme ne charge plus, et retirer
   zimbra-openssl-lib ne sauve rien, puisque le libssl3 d'Ubuntu est trop vieux lui aussi. La mise à jour complète
   ne passe que parce que zimbra-core-components exige `zimbra-openssl (>= 3.5.1)`, et ce lien est indirect et
   approximatif.
2. **OpenLDAP en noble.** postfix et opendkim ne déclarent rien pour `libldap-2.5.so.0`, qu'Ubuntu 24.04 n'a pas (il a
   `libldap2`, en 2.6). Sans zimbra-openldap-lib, ils ne démarrent pas (`cannot open shared object file`). En pratique,
   les méta-paquets la tirent. Le 0024 corrige le shlibs, mais seule la reconstruction de postfix et d'opendkim
   corrige leurs Depends.
3. **perl-berkeleydb sans zimbra-bdb-lib.** `libdb-5.2.so` n'existe que chez nous. En pratique, `zimbra-perl` tire
   aussi `zimbra-perl-db-file`, qui déclare zimbra-bdb-lib : le trou est réel, mais couvert.

**Ce qui n'est que du bruit :**
- les `libssl3`, `libcurl4` et `libldap-2.5-0` d'Ubuntu en trop, qui sont toujours installés ;
- les shlibs faux de clamav et d'unbound, dont les seuls consommateurs, de même source, déclarent `(=)` ;
- `libevent_openssl` et `libpspell` sans règle, puisque personne ne les lie ;
- le shlibs de zimbra-lmdb-dev ;
- les shlibs automatiques des overlays d'OpenLDAP ;
- libbsd et le libssl de httpd non déclarés en noble, puisque `libbsd0` et `libssl3t64` y sont de base.

## 4. Proposition

Chaque patch reste dans `thirdparty/<recette>/` : rien de partagé. Un shlibs corrigé ne change les Depends des
consommateurs qu'à leur reconstruction : tout ira dans la prochaine passe complète.

| Ordre | Recette | Patch | À reconstruire |
|---|---|---|---|
| 1 | openssl | `zimbra-openssl-lib.shlibs` : `libssl 3` et `libcrypto 3` | openssl, puis les 18 recettes de ses 22 paquets consommateurs : apr-util, clamav, curl, cyrus-sasl, erlang, httpd, libevent, net-snmp, nginx, opendkim, openldap, perl-crypt-openssl-random, perl-crypt-openssl-rsa, perl-dbd-mysql, perl-net-ssleay, postfix, rsync, unbound |
| 2 | perl-berkeleydb | `zimbra-bdb-lib` dans le Depends du control (paquet `all`) | perl-berkeleydb |
| 3 | clamav | shlibs : `libclamav 12`, `libclamunrar 12`, `libclamunrar_iface 12`, `libfreshclam 3`, `libclammspack 0` | clamav |
| 4 | unbound | shlibs : `libunbound 8` | unbound |
| 5 | libevent, aspell | `libevent_openssl-2.1 7` ; `libpspell 15` | libevent, aspell |
| 6 | openldap | `dh_makeshlibs` sans les overlays du serveur, et `liblmdb.so` de -dev en lien et non en copie | openldap |

Le 1 est le seul urgent : c'est lui qui rend fausse une mise à jour partielle. Les 3 à 6 ne changent aucun Depends
d'un autre paquet. Déjà fait dans la série : 0019 (net-snmp), 0021 (libxml2), 0024 (openldap) et 0034 (postfix).

**À décider à part, sans patch ici :**
- **Les 26 paquets Perl compilés en `Architecture: all`.** Passer en `any` laisserait dh_shlibdeps calculer leurs
  Depends, mais changerait le nom des fichiers (`_amd64`) et toucherait l'assembleur.
- **clamav contre notre curl.** Le construire contre `zimbra-curl-dev` le ferait dépendre de zimbra-curl-lib, et non
  de libcurl4. Cela change sa construction.
- **Un contrôle dans la chaîne**, sur chaque .deb construit : tout NEEDED qui se résout par le RUNPATH vers un paquet
  zimbra-* doit être couvert par le Depends. Écrit en relevé : voir la section 6.

## 5. Écrit : 0035 à 0040

Les points 1 à 6 de la section 4 sont validés. Il y a un patch par recette, dans `thirdparty/<recette>/`
seulement. libevent et aspell partagent le 0039, pour la numérotation de la série. Chaque producteur est construit pour
de vrai :
- dans l'image de la chaîne (`Containerfile.tiers`), en jammy, sans réseau, avec le suffixe `+zcsng1` ;
- avec les dépendances prises dans le dépôt 1010 ou dans nos constructions.

| Patch | Recette | Ce que dit le paquet construit |
|---|---|---|
| 0035 | openssl | zimbra-openssl-lib : `libssl 3` et `libcrypto 3 zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)` |
| 0036 | perl-berkeleydb | `Depends: perl, perlapi-5.34.0, zimbra-perl-base, zimbra-bdb-lib` |
| 0037 | clamav | `libclamav 12`, `libclamunrar_iface 12`, `libclamunrar 12`, `libfreshclam 3`, `libclammspack 0` : les cinq sonames de la 1.4.6 |
| 0038 | unbound | `libunbound 8`, pour `libunbound.so.8.1.41` |
| 0039 | libevent, aspell | cinq lignes pour libevent, dont `libevent_openssl-2.1 7` ; `libaspell 15` et `libpspell 15` |
| 0040 | openldap | voir ci-dessous |

Pour openldap :
- zimbra-openldap-server n'a plus de shlibs (36 lignes dans le paquet 1010) ;
- dans zimbra-lmdb-lib, `liblmdb.so.0` est maintenant un lien vers `liblmdb.so.0.0.0`, et dans zimbra-lmdb-dev,
  `liblmdb.so` aussi ;
- zimbra-lmdb-dev n'a plus de shlibs.

Essai : slapd charge back_mdb, syncprov et accesslog ; slapadd écrit une base LMDB, slapcat la relit, et slaptest
réussit.

**Les consommateurs.** Reconstruits après openssl, curl, clamav, libevent, unbound et openldap déclarent tous
`zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)`, et plus `libssl3`. zimbra-curl-lib déclare `libc6 (>= 2.34),
zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1), zlib1g (>= 1:1.2.3.4), zimbra-base`. Le `libcurl4` d'Ubuntu reste dans
clamav et clamav-lib : c'est le point différé.

**La preuve, rejouée.** Sur un jammy qui a zimbra-openssl-lib 3.0.9 du 1010, `apt-get install zimbra-curl` depuis
un dépôt d'essai, qui contient zimbra-base, notre zimbra-openssl-lib 3.5.9 et le curl à essayer :
- **curl d'avant le 0035**, qui déclare `libssl3 (>= 3.0.0~~alpha1)` :
  - apt installe curl et garde l'openssl-lib 3.0.9 (« 0 upgraded, 2 newly installed ») ;
  - puis `curl --version` donne `version 'OPENSSL_3.2.0' not found`.
- **curl reconstruit**, qui déclare `zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)` :
  - apt met zimbra-openssl-lib à jour en 3.5.9 (« 1 upgraded, 2 newly installed ») ;
  - `curl --version` donne `libcurl/8.23.0 OpenSSL/3.5.9` ;
  - une connexion à un `openssl s_server` local passe en TLS 1.3 (`TLS_AES_256_GCM_SHA384`).

**Reste à faire** : la prochaine passe complète, qui reconstruira les 18 recettes de la section 4. Leurs Depends ne
changent qu'à ce moment-là.

## 6. Le contrôle des liens dans la chaîne

Demandé après le lot 0035-0040. Il est écrit en relevé seulement : la recette n'échoue pas sur lui.

**Le trou.** `--exiger-dependances` de l'assembleur (`unresolved()`) vérifie qu'un Depends vers zimbra-* est
satisfait dans l'ensemble publié. Il ne voit pas l'inverse : un lien réel que rien ne déclare. C'est par là qu'est
passé le shlibs d'OpenSSL.

**La règle.** Pour chaque objet ELF d'un paquet construit, chaque NEEDED que le RUNPATH (à défaut le RPATH) résout
vers un fichier d'un autre paquet doit avoir ce paquet dans le Depends ou le Pre-Depends, par son nom.
- Une dépendance par un tiers ne compte pas. C'est ainsi que zimbra-mariadb-lib a tenu à zimbra-openssl-lib, par
  coïncidence.
- La règle lit le Depends quelle que soit l'architecture. Elle attrape donc les Perl compilés en `all`, comme
  perl-berkeleydb, sans les passer en `any`.
- Un NEEDED qu'aucun producteur ne livre est laissé à Ubuntu, sauf s'il est orphelin (voir plus bas).
- Les paquets -dbg et -dbgsym, et `usr/lib/debug`, ne sont pas contrôlés.

**Le code.** `outils/dependances/liens.py`, en bibliothèque standard, avec `outils/depot/depot.py` pour le control.
- Il lit les .deb lui-même, sans les dépaqueter, et la section dynamique ELF (ELF32 et ELF64, petit et
  grand-boutiste) ; il ne lui faut ni readelf ni conteneur.
- Comme `depot.py`, il lui faut Python 3.14 pour un paquet en zstd, sinon `dpkg-deb`.
- Il rend un objet JSON : `liens_non_declares` et `liens_exceptes`, avec pour chaque lien le paquet, le soname, le
  producteur, le nombre d'objets qui le demandent et l'un d'eux ; `liens_orphelins` et `bornes_insuffisantes` (voir
  plus bas).
- `--cache` garde, pour chaque paquet lu, ses chemins de bibliothèques et les versions de symboles qu'elles
  définissent, par chemin, taille et date. Chaque .deb n'est lu qu'une fois sur toute la chaîne.

**La borne de version.** Un lien déclaré peut l'être trop bas. curl a besoin d'`OPENSSL_3.2.0`, et
`zimbra-openssl-lib (>= 3.0.0)` laisserait passer une 3.0.9, qui ne l'a pas.
- `liens.py` lit les versions de symboles que chaque objet demande à chaque bibliothèque (`.gnu.version_r`), et
  celles que définit chaque version connue du producteur (`.gnu.version_d`).
- Il relève toute version du producteur que le Depends accepte et à laquelle il manque une version demandée, avec ce
  qui manque.
- Les versions connues sont celles des producteurs, et celles de `--references` : d'anciens paquets, comme le pool de
  notre miroir du 1010. Il ne lit, dans `--references`, que les paquets qui portent le nom d'un producteur.
- Les versions sont comparées comme le fait dpkg. Dans une clause à alternatives, seule compte celle qui nomme le
  producteur.
- Sans version plus ancienne connue, il n'y a rien à relever : la passe complète ne verra cette borne qu'avec
  `--references`. Le répertoire `amont/` de la chaîne ne suffit pas : il n'a que les paquets de l'amont de même
  version que les nôtres, donc rien des recettes que nous avons montées, et aucune zimbra-openssl-lib.
- Une version acceptée qui ne livre pas du tout la bibliothèque, au chemin où l'objet la trouve, est relevée aussi,
  avec `fichier_absent` (le chemin) et, dans `manque`, toutes les versions de symboles demandées, éventuellement
  aucune. C'est le cas d'un changement de soname : un Depends resté à `(>= 2.5.17…)` accepte la zimbra-openldap-lib
  2.5.17, qui n'a pas `libldap.so.2`. Tout lien déclaré est contrôlé ainsi, même sans version de symbole.

**Les liens orphelins.** Un NEEDED qu'aucun producteur ne livre, mais qu'une version plus ancienne d'un producteur
(`--references`) livrait dans un répertoire du RUNPATH de l'objet, est un lien orphelin. La bibliothèque est sortie
de nos paquets, le plus souvent parce que son producteur a changé de soname (`libldap-2.5.so.0` → `libldap.so.2`)
et que l'objet n'a pas été reconstruit. Le chargeur prend alors la bibliothèque du système de même nom (jammy a
`libldap-2.5.so.0`), ou rien (noble).
- Il est relevé que le paquet déclare le producteur ou non : les consommateurs du 1010 ne déclarent pas
  zimbra-openldap-lib.
- Chaque relevé donne le paquet, le soname, le producteur qui le livrait, ses versions connues qui le livraient, le
  chemin, le nombre d'objets et l'un d'eux.
- Pour cela, `liens.py` lit dans `--references` tous les paquets qui portent le nom d'un producteur, et plus
  seulement ceux des liens déclarés. Sans références, un orphelin reste laissé à Ubuntu.
- Un NEEDED d'un objet sans RUNPATH ni RPATH, ou qu'aucune ancienne version ne livrait dans ses répertoires, n'est
  pas orphelin.

**Les références : `outils/dependances/references.py <suite> <sortie>`.**
- Il lit l'InRelease et le Packages de la suite par `outils/miroir/apt.py --index-seuls`, dans `<sortie>/index/`. Il
  les revérifie lui-même : gpgv contre la clé épinglée (254F9170…), puis le Packages contre l'InRelease.
- Il prend les producteurs d'après le Packages, sans liste écrite : tous les paquets zimbra-* de `Section: libs`, en
  toutes leurs versions. Ce sont les 25 producteurs de la section 1, plus zimbra-tcmalloc-lib, qui livre une
  bibliothèque que personne ne lie.
  - Dans l'index jammy du 1010 : 26 producteurs, 32 fichiers, 41 Mo.
  - En noble : 26 producteurs, 28 fichiers, 26 Mo. La zimbra-openssl-lib 3.0.9 n'existe qu'en jammy.
- Il les télécharge depuis repo.zimbra.com, une fois, en vérifiant leur taille et leur SHA-256 contre le Packages.
  Une seconde passe reprend : un fichier déjà là, à la bonne empreinte, est gardé (« already there »), et une
  copie abîmée est refaite (« redone »). Rien n'est retiré.
- Il écrit `references.json` : suite, dépôt, origine, SHA-256 et date de l'InRelease, la règle, et pour chaque
  fichier son paquet, sa version, son empreinte, sa taille, son URL et ce qui a été fait.
- La passe complète s'en sert ainsi : `references.py jammy /srv/travail/tiers/references-jammy`, puis
  `chaine.py … --references /srv/travail/tiers/references-jammy`.

**Dans chaine.py**, après chaque recette construite, avec `depot/pool` comme producteurs (les paquets de la recette
y sont déjà) :
- le résultat va dans la ligne de `chaine.jsonl` : `liens_non_declares`, toujours présent ; `liens_exceptes`, s'il y
  en a ;
- `liens_orphelins`, s'il y en a ;
- `bornes_insuffisantes`, s'il y en a, avec la clause du Depends, la version acceptée et ce qui lui manque ;
- l'affichage ajoute « N undeclared link(s) », « N orphan link(s) » et « N insufficient bound(s) » ;
- `--references <répertoire>...` donne les anciennes versions des producteurs ;
- une erreur du contrôle va dans `liens_erreur` et n'arrête rien ;
- le cache est `liens-cache.json`, dans le répertoire de travail.

**Les exceptions** sont dans `EXCEPTIONS` de `liens.py`, par paquet et producteur, chacune avec sa raison, pour les
deux suites. Une seule pour l'instant : clamav et clamav-lib vers zimbra-curl-lib. Ils sont construits contre le
libcurl d'Ubuntu et chargent le nôtre par leur RUNPATH, tant que ce point n'est pas décidé. Les NEEDED des paquets
noble n'ont jamais été relevés : le premier passage en noble dira si libbsd en est une autre.

**Essais**
- `python3 -I outils/dependances/essais/liens.py` : 49 points conformes, sur des ELF et des .deb fabriqués (gz, xz,
  zst). Il couvre :
  - l'oubli, l'alternative, Pre-Depends ;
  - `$ORIGIN`, RPATH, l'ordre du RUNPATH ;
  - le paquet lui-même, l'exception et le cache ;
  - la lecture des versions de symboles, en ELF64 et en ELF32 grand-boutiste ;
  - la comparaison des versions ;
  - la borne : suffisante ou non, sans version, `=`, `<<`, en alternative, sans références ;
  - le changement de soname (une zimbra-libw-lib 2.0 qui ne livre que `libw.so.2`, la 1.0 en référence avec
    `libw.so.1`) : l'orphelin, déclaré ou non ; sans références, hors du RUNPATH, sans RUNPATH (rien) ; la borne qui
    accepte la 1.0 sans le fichier, avec ou sans version, avec ou sans versions de symboles ; `(>= 2.0)` (rien).
  Avec le `liens.py` d'avant, les cinq points qui doivent relever quelque chose ne relèvent rien.
- **Sur le corpus de l'étude** (les 210 paquets jammy du 1010) : les 38 liens que la section 2 relève en jammy, ni
  plus ni moins, dont les 2 de clamav en exception. 1,4 s sans cache. Avec les liens orphelins et le fichier absent,
  le résultat est le même, au point près, et aucun orphelin sans références.
- **Le changement de soname d'OpenLDAP, simulé sur ce corpus** : une zimbra-openldap-lib 2.6.16 fabriquée
  (`libldap.so.2`, `liblber.so.2`, version `OPENLDAP_2.200`) parmi les producteurs, celle du 1010 (2.5.17) en
  référence, les 209 autres paquets contrôlés. Sont relevés orphelins, pour `libldap-2.5.so.0` et `liblber-2.5.so.0` : zimbra-postfix
  (32 objets), zimbra-opendkim (4), zimbra-perl-net-ldapapi (1), et zimbra-openldap-server et -client, non
  reconstruits dans la simulation. Un `LDAPapi.so` refait contre la 2.6 et déclarant encore
  `zimbra-openldap-lib (>= 2.5.17-1zimbra10.0b1ZAPPEND)` relève la 2.5.17, sans `libldap.so.2` ni `liblber.so.2`.
  Rien quand sa borne est à 2.6.16. Le `liens.py` d'avant ne relève rien de tout cela.
- **Sur nos paquets 0035 à 0040** (openssl, unbound, libevent, aspell, perl-berkeleydb, clamav, curl, openldap) :
  aucun lien non déclaré, et les 2 exceptions de clamav.
- **chaine.py pour de vrai**, sur perl-berkeleydb, dans l'image de la chaîne :
  - sans le 0036, la recette passe, et sa ligne relève `libdb-5.2.so` vers zimbra-bdb-lib ;
  - avec le 0036, `liens_non_declares` est vide.
- **La borne, sur nos paquets.** zimbra-curl-lib (0035) déclare `(>= 3.5.9-1zimbra8.7b1)`, avec la
  zimbra-openssl-lib 3.0.9 du 1010 en référence : rien. La même copie, avec `(>= 3.0.0)` ou sans version : la 3.0.9
  est relevée, à qui il manque `OPENSSL_3.2.0`.
- **La borne, par chaine.py pour de vrai**, sur unbound, qui demande `OPENSSL_3.4.0` à libcrypto :
  - avec une zimbra-openssl-lib 3.5.9 dont le shlibs est ramené à `(>= 3.0.0)`, la recette passe, et sa ligne relève
    zimbra-unbound et zimbra-unbound-lib : la 3.0.9 est acceptée, et il lui manque `OPENSSL_3.4.0` ;
  - avec le vrai shlibs du 0035, rien.
- Sur le corpus du 1010 et sur nos paquets 0035 à 0040, la borne ne relève rien : les liens du 1010 vers OpenSSL ne
  sont pas déclarés du tout, et les nôtres le sont à la bonne version.
- **`outils/dependances/essais/references.sh <travail>`** : 12 points conformes, sur un faux dépôt signé par une clé
  jetable et lu en `file://`. Il couvre :
  - le tri : Section libs, zimbra-* seulement, toutes les versions ;
  - les octets et `references.json` ;
  - la reprise, la copie abîmée, `--seulement` ;
  - un fichier dont l'empreinte diffère de l'index : échec, rien de gardé ;
  - un InRelease signé par une autre clé : refus.
- **Sur le vrai index 1010 jammy**, depuis le poste, avec `--seulement zimbra-openssl-lib` : l'InRelease du
  2026-09-17 est vérifié, et les 3.5.1 et 3.0.9 sont téléchargées (8,7 Mo). La 3.0.9 a les mêmes octets que la copie
  de l'étude. Une seconde passe dit « 2 already there ». Avec ce répertoire en `--references`, notre zimbra-curl-lib ne
  relève rien, et sa copie à `(>= 3.0.0)` relève la 3.0.9, à qui il manque `OPENSSL_3.2.0`.

**Après la passe complète**, selon ce qui reste :
- **dans assembler.py**, le même `liens.check()` sur l'ensemble gardé, à côté d'`unresolved()`, avec une option qui
  le rend fatal pour une publication, comme `--exiger-dependances`. C'est lui qui fera foi, puisqu'il voit les
  producteurs tels qu'ils seront publiés. Il tourne sur l'hôte, comme `liens.py` ;
- **la borne de version, rendue fatale** au même endroit, avec le pool de notre miroir du 1010 en `--references`.
