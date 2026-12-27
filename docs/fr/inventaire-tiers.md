# Inventaire des failles des paquets tiers

État au 2026-11-08. C'est une étude : rien n'est monté ni construit. Les mentions veulent dire :
- **Établi** : rendu par l'outil, ou lu dans les sources ;
- **Supposé** : à vérifier avant d'agir.

Elle porte sur notre série de Zimbra/packages, 0001 à 0009 (HEAD `0568433b`). Les versions sont celles des recettes.
Un correctif de recette n'est pas compté ici : aspell 0.60.8 apparaît vulnérable, alors que le 0009 le corrige.

L'outil est `outils/faille/inventaire.py`, et sa table `outils/faille/composants.json`. C'est la première brique du
module d'investigation prévu par `docs/maintenance.md` (« Réagir à une faille »).

**Mise à jour du 2026-12-27 (GA 158).** ClamAV 1.4.7, SpamAssassin 4.0.3, MIME-tools 5.524, Archive-Zip 1.70,
Net-DNS 1.58, OpenSSL 3.5.10 et XML-Parser 2.61 remplacent les versions que cette étude nomme (patchs 0140 à 0146).

## Résumé

- **174 recettes** dans la SBOM : 48 composants, 102 modules Perl, 24 dictionnaires aspell. 43 sont exposées en
  entrée (réseau, ou contenu des mails reçus), 2 en sortie, 101 en local.
- **Les plus urgents, parce qu'exposés et lourdement touchés** :
  - OpenSSL 3.5.1 : 33 CVE graves, corrigées dans la même branche (3.5.9) ;
  - nginx 1.24.0 : 13 graves ;
  - curl 7.49.1, de 2016 : 63 graves, dont 24 critiques ;
  - libxml2 2.9.4, de 2016 : 27 graves, lues par ClamAV dans les pièces jointes ;
  - Unbound 1.17.1 : 12 graves, dont une à 10,0.
- **Des branches en fin de vie**, même sans CVE grave connue :
  - Postfix 3.6, le composant le plus exposé de tous ;
  - Jetty 9.4 en public (après 9.4.58) ;
  - libxml2 2.9 ;
  - Erlang/OTP 25 et RabbitMQ 3.10, la pile d'OnlyOffice ;
  - MariaDB 10.1, Heimdal 1.5, net-snmp 5.8.
- **À retirer plutôt qu'à monter** : httpd 2.4.62 (42 graves), PHP 8.3.0 (29), apr et apr-util. Ils ne servent qu'au
  correcteur, que la branche `correcteur` de fluid-ng-front remplace par un service Go (`docs/correcteur.md`).
- **Angles morts** : les modules Perl (OSV n'a pas d'écosystème CPAN), dont vingt décomposent le courrier reçu ;
  OpenJDK, que l'outil ne trouve pas (voir le tableau) ; altermime et policyd, sans dépôt ni CPE, évalués à
  la main (« Famille 5 »).

## Composants exposés à CVE grave

« Graves » veut dire un score CVSS de 7 et plus. Quand la source est Bitnami (nginx, httpd, PHP, memcached,
RabbitMQ), le score est le mot de Bitnami : 9,0 pour « critique », 7,0 pour « haute ».

La version proposée est la plus proche qui corrige toutes les CVE graves, publiée depuis plus de 8 jours au
2026-11-08 (date entre parenthèses).

| Composant | Exposition | CVE graves (exemples) | Version qui corrige | Ce que la montée casserait |
|---|---|---|---|---|
| **OpenSSL** 3.5.1 | TLS de nginx, Postfix, OpenLDAP, saslauthd, en entrée comme en sortie | 33, dont 3 critiques : CVE-2026-63073 (9,8), CVE-2026-34182 (9,1), CVE-2026-75803 (9,1), CVE-2025-15467 (8,8) | 3.5.9 (2026-09-29), même branche LTS | Rien côté ABI : libssl.so.3 dans toute la 3.5. 23 recettes l'installent pour se construire (nginx, Postfix, OpenLDAP, Cyrus SASL, curl, ClamAV, Heimdal, Unbound, MariaDB, modules Perl TLS…) : les reconstruire pour garder une chaîne cohérente, sans changer de code. Le fournisseur FIPS (3.1.2) est à part. |
| **nginx** 1.24.0 | proxy HTTP, IMAP et POP, face à Internet | 13, dont 3 critiques selon Bitnami : CVE-2026-15176, CVE-2026-42533, CVE-2026-42945 ; CVE-2023-44487 (HTTP/2 « rapid reset »). nginx.org en compte 22 contre 1.24.0 ; 4 seulement sont atteignables chez nous, et les 3 « critiques » n'en font pas partie (voir « Famille 3 ») | 1.30.6 (2026-10-02), branche stable | La recette applique 23 patchs et ajoute les modules de Zimbra (`zmmodules/http`, `zmmodules/mail`). Les 4 correctifs atteignables ont été rétroportés sur 1.24.0 (patch 0026). Portée en 1.30.6 par le patch 0066, qui retire ces rétroportages : voir `docs/nginx-1.30.md`. |
| **curl** 7.49.1 (2016) | libcurl en sortie : freshclam (par le RUNPATH de ClamAV), module d'authentification Zimbra de saslauthd, binaire `curl` de quelques scripts | 63, dont 24 critiques, de 2016 à 2026 : CVE-2016-8622 (9,8), CVE-2019-3822 (9,8), CVE-2022-32221 (9,8)… | 8.22.0 (2026-09-02), ou 8.23.0 (2026-10-14) | ABI de libcurl.so.4 inchangée depuis 7.16. La recette est à revoir : `--with-openssl` est obligatoire depuis 7.77, et des options ont disparu. Reconstruire Cyrus SASL, OpenDKIM et OpenLDAP, qui l'installent pour se construire. |
| **libxml2** 2.9.4 (2016) | ClamAV (documents Office et XML des pièces jointes), OpenDKIM, OpenLDAP, Cyrus SASL, PHP | 27, dont 4 critiques, de 2016 à 2026 : CVE-2016-4658, CVE-2017-16931, CVE-2017-7376 (9,8) ; CVE-2024-56171, CVE-2025-24928 (7,8) | 2.15.4 (2026-09-01). La branche 2.9 s'est arrêtée en 2.9.14 (2022), la 2.14 en 2.14.6 (2025-09-08) | Le soname libxml2.so.2 reste, mais des API anciennes ont été retirées entre 2.10 et 2.15 (**supposé**) : reconstruire et éprouver ClamAV, OpenDKIM, OpenLDAP et Cyrus SASL. PHP partira avec le correcteur. C'est la plus lourde des bibliothèques. |
| **Unbound** 1.17.1 | résolveur de zimbra-dnscache pour le MTA : il lit les réponses venues d'Internet | 12, dont 4 critiques : CVE-2026-42960 (10,0), CVE-2026-81642 et CVE-2026-82717 (9,8), CVE-2023-50387 (KeyTrap) | 1.26.1 (2026-09-16), ou 1.26.2 (2026-10-21) | Aucun dépendant. La configuration vient d'un gabarit de zmconfigd : y relire les options retirées entre 1.17 et 1.26. |
| **Erlang/OTP** 25.0.3 et **RabbitMQ** 3.10.7 | pile d'OnlyOffice (`zmrabbitmqctl`) ; l'écoute de RabbitMQ est **à vérifier** | Erlang : 10, dont 3 critiques. CVE-2025-32433 (10,0) ne touche que le serveur SSH d'Erlang, que RabbitMQ ne lance pas. Restent CVE-2026-28808 (9,8) et CVE-2026-23941 (9,4). RabbitMQ : CVE-2026-67419 (haute selon Bitnami) | OTP 27.3.4.15 (2026-07-24) ; RabbitMQ 4.3.5 (2026-08-17) | Les deux montent ensemble : RabbitMQ 3.10 ne tourne pas sur OTP 27, et la 3.10 n'est plus suivie. RabbitMQ 4 change le stockage des files (**supposé**). À éprouver avec Document Server (`essai-conteneur.sh` de `zimbra-onlyoffice`). |
| **Heimdal** 1.5.3 (2012) | Kerberos de SASL (GSSAPI), OpenLDAP et curl | 9, dont 1 critique : CVE-2022-44640 (9,8), CVE-2022-42898 (8,8), CVE-2017-11103 (8,1) | 7.8.0 (2022-11-15) | Atteint seulement si Kerberos sert, ce qui est rare dans un Zimbra. Le saut va de 1.5 à 7 : sonames à vérifier (libkrb5.so.26 et libgssapi.so.3, **supposés** stables). Reconstruire curl, Cyrus SASL, OpenDKIM et OpenLDAP. |
| **memcached** 1.6.21 et **libevent** 2.1.12 | cache du proxy, port 11211, en réseau local | memcached : 4, dont CVE-2023-46853 (critique selon Bitnami, mode proxy). libevent : 6, dont 2 critiques (CVE-2026-63382, CVE-2026-63385), dans `evhttp`, que memcached n'utilise pas (**supposé**) | memcached 1.6.42 (2026-05-18), dernière 1.6.45 (2026-07-09) ; libevent 2.1.13 (2026-07-01) | Même branche et même ABI pour les deux. Aucun autre dépendant. |
| **ClamAV** 1.4.3 | analyse les pièces jointes reçues | 6 (CVE-2026-20213 à CVE-2026-20217, CVE-2026-20243, à 7,5), plus 7 défauts OSS-Fuzz sans score | 1.4.5 (2026-07-01), ou 1.4.6 (2026-08-07) | Même branche LTS. Aucun dépendant. |
| **net-snmp** 5.8 | agent SNMP et snmptrapd, si `zimbra-snmp` est installé | 3 : CVE-2025-68615 (9,8, snmptrapd), CVE-2020-15861 (7,8), CVE-2026-89147 (SMUX, déni de service, « through 5.9.5.2 » : **sans correctif publié**) | 5.9.5.2 (2025-12-23) | Le soname de libnetsnmp change entre 5.8 et 5.9 (**supposé**), mais aucune de nos recettes n'en dépend. Couper SMUX en attendant un correctif. |
| **Jetty** 9.4.57 | serveur HTTP de mailboxd | 3 : CVE-2025-5115 (HTTP/2, 7,5), CVE-2026-2332 (7,4), CVE-2026-10050 (7,0) | 9.4.58 (2025-08-14) ne corrige que la première. Les deux autres le sont en 9.4.60 et 9.4.63, qui ne sont pas sur Maven Central : la 9.4 publique s'arrête là | 9.4.58 se fait sans risque. Au-delà, il faut Jetty 12 (ee8, javax) : c'est un chantier sur mailboxd. |
| **amavisd** 2.13.0 | décompose chaque mail reçu | CVE-2024-28054 (7,4, ambiguïté des frontières MIME) | 2.13.1 (2024-03-07) ; dernière 2.15.0 (2026-09-02) | Perl, aucun dépendant. 2.13.1 ne fait que corriger. |
| **aspell** 0.60.8 | correcteur | CVE-2019-25051 (7,8) | corrigé par le 0009 (correctif de Debian) | Aucun. Le 0057 (2026-11-09) passe en 0.60.8.3, qui contient ce correctif et corrige CVE-2026-75818, CVE-2026-75819, CVE-2026-75820 et CVE-2026-103658. |
| **httpd** 2.4.62, **PHP** 8.3.0, **apr** 1.5.2, **apr-util** 1.6.1 | correcteur : port 7780, ouvert sans authentification | httpd 42 (dont 8 critiques), PHP 29 (dont 12 critiques), apr CVE-2017-12613, apr-util 5 | httpd 2.4.69, PHP 8.3.36 | À retirer avec le correcteur en Go. Sinon, monter dans la même branche. Retirés le 2026-11-09 : `fluid-ng-spell` répond à leur place, le 0058 les sort de `build-order`, et zm-build 0010 les purge à la mise à jour. |

**Ce que l'outil ne voit pas**
- **OpenJDK 17.0.19** (2026-04-22), la machine de mailboxd. Le CPE de la NVD ne le trouve pas, mais la version a
  manqué les mises à jour trimestrielles de juillet et d'octobre 2026. Version proposée : 17.0.21+9 (2026-10-22),
  dans la même branche.
- **Postfix 3.6.14**. Aucune CVE grave connue, mais la branche n'est plus suivie : les versions maintenues sont
  3.11.7, 3.10.14 et 3.9.15 (2026-09-07). C'est le composant le plus exposé : il faut passer en 3.10. Il y a des
  changements de `compatibility_level` et des gabarits de zmconfigd à relire.

## Exposés sans CVE grave connue

| Composant | État |
|---|---|
| OpenLDAP 2.5.17 | une CVE moyenne. Dernière 2.5 : 2.5.20 (2025-05-22). La 2.6 avance (2.6.16, 2026-10-21) |
| Cyrus SASL 2.1.28 | rien de connu, et c'est la dernière version publiée (2022) |
| OpenDKIM 2.10.3 | CVE-2020-35766 ne vise que la suite d'essais, pas le milter. Aucune version publiée depuis 2015 |
| postsrsd 1.11 | rien de connu |
| SpamAssassin 4.0.1 | rien de connu par CPE |
| Modules Perl qui lisent le courrier (MIME-tools 5.507, Archive-Zip 1.53, Convert-TNEF, Convert-UUlib, Compress-Raw-*, HTML-Parser, Mail-DKIM, Net-DNS…) | **non couverts**. Exemple hors outil : Archive-Zip avant 1.61 est touché par CVE-2018-10860 (extraction hors du répertoire, **supposé**, à vérifier dans le contexte d'amavisd) |
| altermime (2010), cluebringer | ni dépôt ni CPE. altermime n'est plus maintenu, et il analyse le MIME des mails sortants |

## En local

| Composant | CVE graves | Version qui corrige | Remarque |
|---|---|---|---|
| MariaDB 10.1.25 | 8, dont 2 critiques selon Bitnami | la branche 10.1 est finie depuis 2020 ; les correctifs mènent en 10.4.34, finie aussi | écoute en local (7306). Sortir de la 10.1 demande une migration des données, puis de reconstruire DBD-mysql et Postfix ; voir « Famille 3 » |
| FreeType 2.6.3 | 11, dont 7 critiques ; CVE-2025-27363, exploitée | 2.13.1 (2023-06-24) | ne sert qu'aux graphiques de rrdtool, avec des polices locales |
| libpng 1.6.23 | 7, dont 1 critique | 1.6.56 ; dernière 1.6.59 (2026-09-28) | rrdtool seulement ; même ABI |
| rsync 3.4.1 | 21, dont 1 critique | 3.5.0 (2026-08-13) pour 20 d'entre elles. CVE-2026-119741 n'est corrigée qu'en 3.5.2, publiée le 2026-11-03 : à prendre à partir du 2026-11-11 | client de copie ; la plupart visent le démon rsync, que Zimbra ne lance pas (**supposé**) |
| ZeroMQ 4.1.4 | CVE-2019-13132 (9,8, poignée de main CURVE) | 4.1.7 (2019-07-08) | sert à amavis-mc ; même branche |
| Berkeley DB 5.2.42 | 15 hautes (14 avis Oracle de 2017, élévation locale, et CVE-2020-2981) | 6.2.32 pour les avis de 2017, 18.1.40 pour CVE-2020-2981 | sert aux tables de Postfix ; changer de version majeure change le format des bases, à garder en tête |
| libmilter 8.15.2 | CVE-2021-3618 (ALPACA) | — | vise le MTA sendmail, pas la bibliothèque : ne nous concerne pas |

## Ordre proposé

1. **Même branche, gros gain, peu de risque** : OpenSSL 3.5.9, ClamAV 1.4.6, memcached 1.6.42 avec libevent 2.1.13,
   amavisd 2.13.1, Jetty 9.4.58, OpenJDK 17.0.21, Unbound 1.26.x, libpng 1.6.59, ZeroMQ 4.1.7, rsync 3.5.0 (puis
   3.5.2 à partir du 2026-11-11), net-snmp 5.9.5.2 si le SNMP sert. Chaque montée est un patch de recette, comme
   le 0009, qui passe par la chaîne puis par la VM.
2. **Recette à revoir** : curl 8.22 ou 8.23, libxml2 2.15.4, Postfix 3.10.14, OpenLDAP 2.5.20.
3. **Portage ou chantier** :
   - nginx : porté en 1.30.6 (patchs 0066 et 0067, `docs/nginx-1.30.md`), après le report des correctifs sur 1.24.0 ;
   - Erlang 27 et RabbitMQ 4, avec OnlyOffice ;
   - Heimdal 7.8 ;
   - MariaDB 11.4 LTS, ou 10.11 en repli (voir « Famille 3 ») ;
   - Jetty 12.
4. **Retrait** : httpd, PHP, apr, apr-util, avec le correcteur en Go. À décider aussi : altermime.
5. **Angles morts** : les modules Perl, par CPANSec ou par une table de CVE tenue à la main, et les patchs de
   recette qui corrigent déjà une CVE, à noter dans `composants.json` pour que l'outil les déduise.

La famille 1 est faite : patchs 0010 à 0019 de notre série. OpenJDK y vient de Corretto 17.0.21.0.11 et non de
Temurin 17.0.21+9, qui n'a pas les deux correctifs hors cycle d'octobre 2026 sur eMudhra (CVE-2026-91403 et
CVE-2026-114820). amavisd et rsync n'y étaient pas. amavisd est monté en 2.15.0 par le patch 0070, et rsync en 3.5.2 par
le patch 0080 (GA 105, `fabrication.md`).

**Mise au point du 2026-11-09, sur emSign Root CA - G1.** La famille 1 proposait de retirer cette racine de notre
cacerts, « comme le JDK l'a retirée ». C'était faux : le JDK ne l'a pas retirée de son magasin. Les magasins listés
par keytool :

| JDK | Racines | emSign | `blocked.certs` |
|---|---|---|---|
| OpenJDK 17.0.19 | 148 | G1, G3, C1, C3 | 39 lignes |
| Temurin 17.0.21+9, le magasin de l'OpenJDK amont | 118 | G1 | 39 lignes |
| Corretto 17.0.21.0.11, le nôtre | 153, une composition d'Amazon | C1, C3 | 87 lignes |

La mesure du JDK pour eMudhra (JDK-8395690, CVE-2026-114820) est une liste de blocage, `lib/security/blocked.certs` :
seize certificats intermédiaires, émis par AAA Certificate Services (8), emSign Root TLS CA - G3 (6) et emSign Root
CS CA - G3 (2). Elle fait partie du JDK et s'applique quel que soit le magasin de racines, le nôtre compris. Retirer
des racines n'est conseillé que pour un JDK qui n'a pas ce correctif.

Notre cacerts est fait depuis le certdata de NSS (3.132), et non depuis le magasin du JDK. AAA Certificate Services,
emSign Root TLS CA - G3 et emSign Root CS CA - G3 n'y sont pas : aucun des seize intermédiaires ne remonte à une
racine de nos magasins, cacerts, bundle de curl ou Mozilla-CA. emSign Root CA - G1 y est, de confiance pour TLS
comme chez Mozilla.

Règle retenue : chaque magasin suit son autorité, sans retrait à la main. cacerts suit le JDK, qui ne retire rien.
Le bundle de curl et Mozilla-CA suivent le certdata de NSS à la date épinglée. Rien n'est donc retiré.

## Famille 2 : recettes à revoir

Pour chaque composant : la version cible (publiée depuis plus de 8 jours), puis ce que la montée casse (options
de configure, patchs de recette, dépendants, soname). Rien n'est construit : la première construction dira le
reste.

### curl : 7.49.1 → 8.23.0, faisable sans réécrire la recette (patch 0020)

- **Cible** : 8.23.0 (2026-10-14), la dernière. OSV ne lui connaît aucune CVE. La 7.49.1 en a 109, dont 24
  critiques et 39 hautes. **Établi.**
- **Qui s'en sert** (**établi**, dans les sources et dans les NEEDED des paquets du dépôt `1010` de Zimbra) :
  - le module d'authentification Zimbra de saslauthd (patch `sasl-auth-zimbra` de cyrus-sasl), qui poste vers
    mailboxd. Il n'emploie que des options anciennes et stables (`CURLOPT_URL`, `POSTFIELDS`, `CAINFO`,
    `SSL_VERIFYPEER`…), et son propre fichier d'autorités ;
  - ClamAV : libfreshclam (freshclam, qui télécharge les signatures), clamsubmit et clamonacc. ClamAV se compile
    avec les en-têtes du libcurl d'Ubuntu (`libcurl4-openssl-dev`). Mais son RUNPATH est `/opt/zimbra/common/lib`,
    où il trouve à l'exécution **notre** libcurl.so.4, avec notre bundle d'autorités ;
  - le binaire `curl`, appelé par quelques scripts (`zmcaldebug`, `zmlicensectl`, l'installeur) avec des options
    qui existent toujours (`-s`, `-k`, `-X`, `-T`, `-w`, `--connect-timeout`).
- **ABI** : libcurl.so.4 (version-info 12:0:8), inchangé. Rien à reconstruire : ni cyrus-sasl, opendkim et
  openldap, qui installent `zimbra-curl-dev` pour se construire, ni ClamAV. Mais freshclam est à éprouver avec la
  8.23.0.
- **configure** :

  | Option | 7.49.1 | 8.23.0 |
  |---|---|---|
  | `--with-ssl` | choix d'OpenSSL | ancien nom de `--with-openssl`, toujours accepté. La recette passe à `--with-openssl` |
  | `--without-libidn` | coupe libidn | n'existe plus : `--without-libidn2` |
  | libpsl | inconnu | cherché, et configure **s'arrête** s'il manque : `--without-libpsl` |
  | nghttp2, brotli, zstd | nghttp2 cherché | cherchés tous les trois |

  Nos images de construction n'ont aucune de ces bibliothèques (`-dev`) : le paquet 7.49.1 s'en passait. La
  recette les coupe nommément, pour garder les mêmes fonctions, quoi qu'il y ait sur la machine de construction.
- **Patchs de recette** : `mk-ca-bundle.pl` est passé de `lib/` à `scripts/`. Curl fait maintenant de lui-même
  ce que faisaient nos deux patchs : il ne charge LWP que pour télécharger, et prend le certdata de
  `github.com/mozilla-firefox/firefox`. Les deux patchs tombent. Un nouveau prend leur place : le script écarte les
  racines expirées à l'heure de la construction, ce qui faisait dépendre le bundle du jour. Il les juge maintenant à
  la date des données. Appelé comme dans `debian/rules` sur NSS 3.132 : 118 racines, deux fois le même bundle.
- **Source** : le fichier de la publication GitHub du projet. Bonne signature de Daniel Stenberg
  (27EDEAF22F3ABCEB50DB9A125CC908FDB71E12C2, empreinte donnée par daniel.haxx.se, son compte GitHub et
  `docs/VERIFY.md`) ; le tag `curl-8_23_0` est signé de la même clé.
- **Risques restants** (**supposés**, la construction tranchera) :
  - `dh` refait `autoreconf` (compat 10) avec les autotools de jammy, sur un `configure.ac` qui demande autoconf 2.59 ;
  - GSS-API passe par le `krb5-config` de Heimdal 1.5.3.

### libxml2 : 2.9.4 → 2.15.4, faisable, mais le soname change et PHP bloque (patch 0021)

- **Cible** : 2.15.4 (2026-09-01). Deux failles graves de 2026, CVE-2026-11979 et CVE-2026-86140, ne sont corrigées
  qu'en 2.15.4. Les branches 2.13 et 2.14, arrêtées en septembre 2025 (2.13.9 et 2.14.6), ne les ont pas : pas de
  repli possible sur une branche qui garderait l'ancien soname. La 2.9.4 compte 57 CVE, dont 4 critiques et 23
  hautes. OSV rattache encore deux défauts OSS-Fuzz sans correctif enregistré à la 2.15.4 : OSV-2021-777
  (XInclude) et OSV-2024-698 (sérialisation HTML de xmllint). Aucun ne touche les appels de ClamAV ni de
  saslauthd. **Établi.**
- **Soname** : libxml2.so.2 devient libxml2.so.16 depuis la 2.14 (2 + 14, `LIBXML_MINOR_COMPAT`), sans versions
  de symboles ELF. Le fichier shlibs passe à 16. Les anciens binaires demandent libxml2.so.2 et ne démarreraient
  plus : la bibliothèque et ses dépendants sont à publier **ensemble**.
- **Qui la lie** (**établi**) : d'après les Depends du dépôt `1010` de Zimbra et les NEEDED des paquets, ce sont
  libclamav (`zimbra-clamav-lib`), saslauthd (`zimbra-cyrus-sasl`) et libphp (`zimbra-php`). OpenLDAP et OpenDKIM
  installent `zimbra-libxml2-dev` pour se construire, mais ne la lient pas.
  - **ClamAV** : sa recette nommait `OZCL/libxml2.so.2` pour cmake. Elle nomme maintenant `OZCL/libxml2.so`, du
    paquet `-dev`. Toutes les fonctions libxml2 qu'appelle libclamav 1.4.6 existent dans les en-têtes 2.15.4.
  - **saslauthd** : `xmlReadMemory`, `xmlNewDoc`, `xmlXPathEvalExpression`… sont toujours là.
  - **PHP 8.3.0 ne se construit pas** avec libxml2 2.13 ou plus (php-src GH-14563, corrigé en 8.3.10). Il faut
    soit monter PHP dans le même lot (8.3.36, du 2026-10-21, corrige aussi ses 29 CVE graves), soit le retirer avec
    le correcteur qu'il sert (`docs/correcteur.md` de fluid-ng-front). Le retrait reste à décider. En
    attendant, le patch 0022 monte PHP en 8.3.36. Toutes les fonctions et constantes libxml2 qu'appellent ses
    extensions XML (libxml, dom, simplexml, xml, xmlreader, xmlwriter) existent en 2.15.4 (**établi**, dans les
    sources). Sa ligne configure ne change pas.
- **Ce qui change dans la bibliothèque** : depuis 2.13, plus de zlib sauf demande, et la lecture de XML compressé
  ne se fait plus d'elle-même. 2.14 a retiré le module FTP et l'interpréteur de xmllint de la bibliothèque. 2.15 a
  retiré le client HTTP et LZMA, et le module Python n'est plus construit par défaut. Rien de ce que nous
  construisons ne s'en sert : ClamAV et saslauthd lisent des tampons en mémoire.
- **Recette** :
  - GNOME ne publie plus que des `.tar.xz`, sous la série majeure.mineure (`download.gnome.org/sources/libxml2/2.15/`) ;
  - `xml2Conf.sh` n'est plus installé et sort de la liste du paquet `-dev`. Sans cela, `dh_install` échouerait ;
  - la ligne configure ne change pas ;
  - `dh` refait `autoreconf` : la 2.15.4 demande automake 1.16.3 et autoconf 2.63, et jammy a 1.16.5 et 2.71.
- **Source** : GNOME ne signe pas ses archives. Le SHA-256 est celui du `.sha256sum` de download.gnome.org.
  Les fichiers communs avec le tag `v2.15.4` sont identiques ; ceux qui ne sont que dans l'archive sont générés.
  Le tag est signé par Daniel Garcia Moreno (BB3FD16B22C34193BCFC66EA60B33F85ECD8D532), une clé que portent aussi
  ses comptes GNOME GitLab et GitHub.

### Postfix : 3.6.14 → 3.10.14, faisable : deux patchs à rebaser, rien de zmconfigd ne disparaît (patch 0023)

- **Cible** : 3.10.14 (2026-09-07). Postfix ne maintient que les branches 3.8 à 3.11 (**établi**, annonces de
  postfix.org). Il publie encore des versions 3.5 à 3.7, comme 3.6.21 le même jour, mais hors maintenance. Elles
  n'ont pas les correctifs de 2026 « large SMTP inputs », « TLSA parsing » et de contrebande SMTP, qu'il faut
  appliquer à part. Les versions de juillet à septembre 2026 corrigent des dénis de service à distance, des
  corruptions mémoire et un contournement de politique, trouvés par Qualys et OpenAI Security. La ligne « Postfix
  3.6 hors suivi » plus haut est donc à nuancer : la 3.6 reçoit des versions, mais incomplètes.
- **Patchs de recette** :
  - `stop-warning`, `lmdb-default` et `glibc-2.34` passent tels quels ;
  - `postfix-main-cf-zimbra` est rebasé : le `main.cf` de 3.10 finit par `shlib_directory` et `meta_directory`.
    Dans le bloc Zimbra, `smtpd_use_tls = yes`, obsolète depuis 3.9, devient son équivalent
    `smtpd_tls_security_level = may` ;
  - `postfix-ldap` est rebasé : seule une espace a changé dans `db_common.h` ;
  - la série rejouée sur une 3.10.14 neuve donne l'arbre attendu ;
  - `pass-ip-address.patch` reste dans le dossier sans être appliqué, comme avant.
- **Construction** : rien ne change.
  - `make makefiles`, les CCARGS, `qshape.pl` et `non-interactive-package` existent toujours ;
  - `-DHAS_PCRE` sans valeur vaut 1, l'ancienne PCRE, que 3.10 garde à côté de PCRE2. Passer à PCRE2 (`libpcre3`
    est en fin de vie) est à faire à part.
- **zmconfigd** (`conf/zmconfigd.cf` de zm-amavis) : ses 157 paramètres `POSTCONF` existent tous en 3.10. Deux
  sont des noms par service (`policy_time_limit`, `smtp_transport_rate_delay`). Un seul est déprécié depuis 3.9,
  `smtpd_tls_dh1024_param_file` : `postconf` avertit, rien ne casse. Le retirer de `zmconfigd.cf` est un petit
  chantier à part. Les sources de Zimbra n'emploient aucune des restrictions retirées en 3.9 (`check_relay_domains`,
  `reject_maps_rbl`, `permit_naked_ip_address`). Des valeurs posées à la main dans le LDAP d'un parc restent à
  vérifier (**supposé**).
- **Comportements qui changent** :
  - aucun niveau de compatibilité au-delà de 3.6 : `compatibility_level = 3.10` se comporte comme le 3.6 de Zimbra ;
  - depuis 3.9, le serveur SMTP coupe les clients qui violent le pipelining (`smtpd_reject_unauth_pipelining = yes`) ;
  - les dates des en-têtes prennent un zéro devant ;
  - depuis 3.10, spawn(8) applique sa limite de temps, et un `postfix reload` est nécessaire après la mise à jour ;
  - `postfix` écrit sur stderr même hors terminal, mais `zmmtactl status` ne lit que le code de retour.
- **Dépendants** : aucun, personne ne lie Postfix.
- **Source** : prise sur ftp.porcupine.org, le site de Wietse Venema, et identique sur ftp.netclusive.de, un miroir
  de la liste officielle. Signature `.gpg2` bonne de la clé 622C7C012254C186677469C50C0B590E80CA15A7. Cette clé
  est celle de `wietse.pgp` sur ftp.porcupine.org, de keyserver.ubuntu.com et des paquets de Gentoo et d'Arch.

### OpenLDAP : 2.5.17 → 2.5.20, même soname ; la 2.6 LTS est un chantier à part (patch 0024)

- **Branche** : openldap.org range la 2.5 dans « Historic ». La 2.5.20 (2025-05-22) est sa dernière version, à côté
  de la 2.6.16 LTS (2026-10-21) et de la 2.7.2. Aucune CVE notable n'est connue contre la 2.5.17. 2.5.18 à 2.5.20
  corrigent l'intersection d'index de slapd-mdb, l'initialisation d'accesslog, une assertion de syncrepl, et le
  traitement des erreurs OpenSSL de libldap. Elles durcissent aussi les paramètres d'argon2. LMDB passe de 0.9.32 à
  0.9.33.
- **Soname** : inchangé en 2.5.20 (`ol_api_current` 1, `ol_api_age` 1), donc libldap-2.5.so.0 et liblber-2.5.so.0.
  liblmdb.so.0 est fixé par notre patch. Les trois patchs de la série passent tels quels. **Rien d'autre à
  reconstruire.**
- **Qui lie libldap et liblmdb** (**établi**, NEEDED des paquets du dépôt `1010`) :
  - Postfix : tous ses démons, plus liblmdb ;
  - OpenDKIM ;
  - perl-net-ldapapi ;
  - les outils et slapd d'OpenLDAP lui-même.

  Le paquet perl-net-ldapapi de ce dépôt demande encore `libldap-2.4.so.2` : il est construit contre la 2.4 et ne
  peut pas se charger. Notre recette, elle, le construit contre la 2.5.
- **shlibs** : le fichier nommait les bibliothèques 2.4 (`libldap-2.4`, `libldap_r-2.4`). Les paquets qui lient
  libldap ne dépendaient donc pas de `zimbra-openldap-lib`. Il nomme maintenant `liblber-2.5` et `libldap-2.5`.
- **Pour la 2.6 LTS** :
  - le soname devient libldap.so.2 et liblber.so.2 : il faudra reconstruire postfix, opendkim et perl-net-ldapapi ;
  - les dorsaux retirés ou dépréciés (ndb, sql, perl) sont déjà coupés par notre configure ;
  - reste à relire la journalisation (fichier direct) et la configuration de slapd.
- **Source** : signature bonne de la clé du projet OpenLDAP, 3CE269B5398BC8B785645E987F67D5FD1CE1CBCE. Cette clé
  est celle de `gpg-pubkey.txt` sur openldap.org et de keyserver.ubuntu.com.

## Famille 3 : portage

### MariaDB 10.1.25 : la recette (patch 0025)

**Patch de recette 0025** (Debian seulement, comme le reste de la série) : `debian/rules` compile le C++
avec `-fno-lifetime-dse` et sans LTO (`DEB_BUILD_MAINT_OPTIONS=optimize=-lto`), mode dans
lequel la 10.1 a été construite et testée. L'ABI ne change pas : rien d'autre à reconstruire.

**À vérifier après construction** :

- dans `zimbra-mariadb-dbg`, les `DW_AT_producer` C++ portent `-fno-lifetime-dse` et plus `-flto` ;
- sur une VM d'essai, `CREATE DATABASE zcsng_essai; CREATE PROCEDURE zcsng_essai.p() BEGIN END; DROP DATABASE
  zcsng_essai;` passe ;
- `mysql_upgrade` va au bout et écrit `/opt/zimbra/db/data/mysql_upgrade_info`, puis répond « already upgraded ».

### Les vieilles recettes C et le LTO : rien de prouvé, pas de patch

La question est celle de l'aliasing strict, que le LTO étend d'une unité de compilation à
l'autre. Le cas connu est ZBUG-5376 : le `sha2.c` d'Aaron Gifford dans `contrib/slapd-modules/passwd/sha2`
d'OpenLDAP écrit la longueur par un `uint64_t *` dans un tampon d'octets que la transformation relit par des
`uint32_t *`. GCC supprime l'écriture, et le hachage est faux. Zimbra l'a corrigé par `-fno-strict-aliasing` sur ce
seul module.

| Recette | Drapeaux (`DW_AT_producer` des -dbg de `1010`) | Qui s'en sert chez nous | Ce que dit le source | Ailleurs |
|---|---|---|---|---|
| Berkeley DB 5.2.42 | `-O2 -flto`, aliasing strict | DB_File, donc les bases Bayes et TxRep de SpamAssassin (magasin DBM, sauf si `antispam_mysql_enabled`) : à chaque mail analysé | 8 écritures larges par transtypage : toutes du bon type (champs des enregistrements de journal, arguments de `mp_stat` et `mp_sync`, `qsort` de remplacement que glibc rend inutile) ou relues comme octets (somme de contrôle de `db_open.c`). Le SHA-1 de `hmac/` passe par `memcpy` et n'est pas utilisé par DB_File | Fedora compile libdb avec `-fno-strict-aliasing`, LTO actif. Ubuntu compile db5.3 (5.3.28) avec LTO et aliasing strict depuis 2021, sans l'exclure (`lto-disabled-list` 24 et 47) |
| Heimdal 1.5.3 | `-O2 -flto`, aliasing strict | GSSAPI de cyrus-sasl et de curl : seulement si Kerberos est configuré, ce qui est rare | Les hachages de `hcrypto` (MD4, MD5, SHA-1, SHA-256, SHA-512) n'écrivent leur tampon que par `memcpy` et octet par octet, puis le relisent par `struct x32`. Le cas du sha2 de Gifford n'y est pas. Les « strict aliasing violation » notés par l'amont en 2023 sont des `char **` en `const char *const *`, sans effet pour GCC | Ubuntu compile heimdal 7.x avec LTO. Debian n'a aucun correctif d'aliasing |
| libart 2.3.21 | `-O2 -flto`, aliasing strict | personne en pratique : rrdtool ne s'en sert que pour dessiner, et zmlogger et zmrrdfetch n'appellent que `RRDs::update`, `fetch` et `info`, jamais `graph` | aucune écriture large par transtypage | Ubuntu compile exactement la 2.3.21 avec LTO |
| rrdtool 1.2.30 | `-O2 -flto -fno-strict-aliasing` : son `configure` l'ajoute déjà | zmlogger, zmrrdfetch | sans objet | |

**Conclusion** : aucun défaut prouvé, donc pas de patch. La seule marge de prudence peu coûteuse serait d'imiter Fedora
et de compiler Berkeley DB avec `-fno-strict-aliasing`, puisqu'elle est sur le chemin du courrier. C'est une décision
de prudence, sans preuve : à trancher.

**Essais sur la VM** :

- **Berkeley DB** :
  - charger avec `db_load -T -t hash`, puis `-t btree`, un vidage texte de quelques dizaines de milliers de clés
    aléatoires ;
  - passer `db_verify` sur les fichiers obtenus, puis comparer leur `db_dump` à l'entrée ;
  - sur une copie des bases Bayes (`/opt/zimbra/data/amavisd/.spamassassin/bayes_*`), lancer `db_verify` et
    `sa-learn --dump magic`.
- **Heimdal**, reprendre l'essai de l'amont (`lib/hx509/test_cms.in`) avec les certificats de test de
  `lib/hx509/data` :
  - `hxtool cms-create-sd --certificate=FILE:test.crt,test.key entrée sd.data` ;
  - puis `hxtool cms-verify-sd --missing-revoke --anchors=FILE:ca.crt sd.data sortie` ;
  - vérifier aussi `sd.data` avec `openssl cms -verify -inform DER`, pour croiser avec une autre implémentation.
- **rrdtool** : `zmlogger` doit continuer à écrire ses RRD, et `zmrrdfetch` à les relire.

### nginx 1.24.0 : tri des CVE (patch 0026)

**Sur quoi repose le tri** :

- la liste officielle de nginx.org (`security_advisories.html`), plus complète que celle de Bitnami ;
- le `./configure` de la recette ;
- les gabarits de zm-nginx-conf 10.1.12 avec nos patchs 0001 à 0006 (arbre `b153b83d`, celui de fabrication) ;
- les valeurs par défaut de `ProxyConfGen.java`.

**Ce que compile la recette** : `http_ssl`, `http_v2`, `stub_status`, `mail` avec SASL et SSL (IMAP, POP3 et SMTP),
et les modules HTTP par défaut (dont `rewrite`, `map`, `ssi`, `charset`, `grpc`). Elle ne compile ni `dav`, ni `mp4`,
ni `slice`, ni `stream`, ni HTTP/3, ni `scgi`, ni `uwsgi`, ni les entrées-sorties asynchrones.

**Ce qu'écrit la configuration** :

- `listen … ssl http2` sur 443 ;
- `ssl_session_cache shared:SSL:10m`, sans `ssl_session_ticket_key` ;
- `ssl_verify_client off` par défaut ;
- `proxy_pass` en https vers mailboxd (`zimbraReverseProxySSLToUpstreamEnabled` vrai) ;
- en IMAP et POP, les seuls mécanismes `plain` et `gssapi`.

Elle n'a ni `alias`, ni `ssi`, ni `charset`, ni `resolver`, ni agrafage OCSP, ni `grpc_pass`, **ni serveur SMTP** : 25,
465 et 587 vont à Postfix, pas à nginx. nginx sert 80 et 443, l'administration, 143, 993, 110 et 995.

| CVE | Faille | Atteignable chez nous ? |
|---|---|---|
| CVE-2023-44487 | HTTP/2 « rapid reset » | **oui** : HTTP/2 sur 443, et la limite par itération de 1.25.3 manque (ZBUG-5593 a limité le nombre d'en-têtes, pas ceci) → 0026 |
| CVE-2026-97629 | tickets de session TLS forgés | **oui** : cache partagé et clés de ticket automatiques, donc la rotation laisse la troisième clé non initialisée ; l'effet se fait sentir surtout avec les certificats clients → 0026 |
| CVE-2026-1642 | injection en clair avant la poignée de main TLS avec le serveur amont | **oui, entre serveurs** : il faut un homme du milieu entre proxy et mailboxd → 0026 |
| CVE-2025-23419 | reprise de session TLS 1.3 d'un nom de serveur à l'autre | **seulement** si `zimbraReverseProxyClientCertMode` n'est pas `off` → 0026 |
| CVE-2026-15176 (9,0 chez Bitnami) | `alias` avec `rewrite` | non : aucun `alias` |
| CVE-2026-42533 (9,0) | `map` et regex | non : nos `map` à regex (patchs 0003 et 0004) n'ont aucun des déclencheurs du correctif (variable de capture nommée reprise dans la même valeur, `volatile`, sous-requêtes) |
| CVE-2026-42945 (9,0) | échappement de `rewrite` | non : il faut des arguments dans le remplacement puis des captures dans `set` ou `if`. Le seul `?` (chat) est final et supprime les arguments |
| CVE-2026-9256 | `rewrite` à captures imbriquées | non : il faut un remplacement sans variable avec `redirect` ou arguments ; nos redirections contiennent `$sslhost` ou `$clearhost` |
| CVE-2026-97205 | AIO | non : ni `aio`, ni `--with-file-aio`, ni threads |
| CVE-2026-56434 | SSI | non : `ssi` jamais activé |
| CVE-2026-48142, CVE-2026-42934 | `charset` | non : aucune directive `charset` |
| CVE-2026-42055 | `grpc` et `proxy_v2` | non : pas de `grpc_pass`, et `proxy_v2` n'existe pas en 1.24 |
| CVE-2026-40701 | `resolver` et OCSP | non : ni `resolver`, ni `ssl_stapling`, ni `ssl_ocsp` |
| CVE-2026-27651 | CRAM-MD5 et APOP | non : jamais activés (`imap_auth`, `pop3_auth`) |
| CVE-2026-28753 | injection dans `auth_http` et XCLIENT | non : le nom d'hôte résolu ne vient que du serveur SMTP, absent |
| CVE-2025-53859 | `smtp_auth none` | non : pas de serveur SMTP |
| CVE-2026-27654, 27784, 32647, CVE-2024-7347, CVE-2026-60005, CVE-2026-42946 | dav, mp4, slice, scgi et uwsgi | non : modules non compilés |

**Les deux voies** :

- **Rétroportage**, fait dans le patch 0026 :
  - quatre patchs quilt ajoutés après ceux de Zimbra, chacun le commit amont de nginx/nginx avec son origine dans un
    en-tête DEP-3 ;
  - deux seulement sont adaptés : le `.h` de HTTP/2 garde les champs de server push, et la partie `stream` du
    correctif SNI est retirée ;
  - les 27 patchs de la série s'appliquent sans flou (`-F 0`) à nginx-1.24.0 (signature de Konstantin Pavlov,
    13C82A63…D967, vérifiée par nginx.org et keyserver.ubuntu.com) ;
  - c'est sûr et petit, mais la 1.24 n'est plus maintenue depuis 2024. Chaque avis futur demandera son propre
    rétroportage, et l'écart grandit.
- **Rebase sur 1.30.6**, branche stable (2026-10-02, signature de Sergey Kandaurov, D678…5C0A). Ce n'est pas la 1.28 :
  elle n'est plus maintenue depuis la sortie de la 1.30.0 (2026-04-14), et sa dernière version, 1.28.3, n'a aucun
  des correctifs publiés depuis.
  - Sur les 22 patchs de code de Zimbra, 18 s'appliquent tels quels.
  - 14 morceaux sur 242 sont refusés, soit environ 200 lignes à reprendre à la main : 7 dans `nginx_src_http`
    (ZBUG-5593, `ngx_http_upstream`), 4 dans `mail_handler`, 2 dans `mail_parse`, 1 de 70 lignes dans `mail_proxy`.
  - Inconnu tant qu'on n'a pas construit : la compilation des modules de Zimbra (`ngx_zm_lookup`, `ngx_memcache`,
    `upstream_fair`, zmauth, throttle, sso) sur les API de la 1.30.
  - Ensuite viennent les essais du proxy mail (connexion, recherche des routes, limitation de débit) et du web. Il
    faudra aussi passer `listen … http2` à `http2 on`, l'ancienne forme étant dépréciée.
  - Compter de un à deux jours de portage, puis une campagne d'essais. C'est le chantier à ouvrir ensuite.
  - **Fait** : patchs 0066 et 0067 de `packages`, 0010 et 0011 de zm-nginx-conf. Les modules de Zimbra compilent sur
    la 1.30.6 ; le portage, ses essais et ce qui reste à faire sont dans `docs/nginx-1.30.md`.

**À noter en passant** :

- **Nos patchs 0003 et 0004 de zm-nginx-conf** :
  - dans les quatre routes OnlyOffice, `X-Forwarded-Host $the_host/zdocument/$2` mêle une capture positionnelle à
    nos `map` à regex ;
  - une regex de `map` qui réussit remplace les captures de la requête (`ngx_http_regex_exec`). Dès qu'un client
    envoie `X-Forwarded-For`, ou qu'un répartiteur de confiance envoie `X-Forwarded-Host`, `$2` devient vide.
    OnlyOffice reçoit alors l'hôte sans l'identifiant du serveur de documents ;
  - aucune corruption mémoire : avec un seul groupe dans nos regex, on copie toujours moins que la longueur
    calculée. La correction tient en un mot : `$rel_loc` au lieu de `$2`.
  - **Fait** : patch 0007 de zm-nginx-conf (arbre rejoué `c9d40ccf`). La dernière route, où le `rewrite` donnait
    « //id », est corrigée du même coup.
- Le commit nginx 9cd0353270 (1.30.6, sans avis) corrige une utilisation après libération dans `ngx_event_pipe`, avec
  HTTP/2 et un `proxy_pass` bufferisé : c'est exactement notre chemin. Il s'applique tel quel. **Pris** dans le patch
  0028 : les 28 patchs de la série s'appliquent sans flou.
- Le proxy mail parle TLS à mailboxd par du code Zimbra (`mail.proxy.ssl`), que le correctif HTTP de CVE-2026-1642
  ne couvre pas. Le même risque d'injection avant la poignée de main reste à examiner.
- `zimbra-nginx.patch` (543 ko) date de nginx 1.2.0 et n'est appliqué nulle part : il y a 23 patchs actifs, pas 24.
  La recette compile en `-O0 --with-debug`.

### MariaDB : sortir de la 10.1 (étude, pas de patch)

**Zimbra a déjà essayé** : `versions.def` est passé à 10.4.13 en 2020-09 (20b8cf1), puis à 10.6.5 en 2022-02
(ZCS-11115, a5a77b8). La 10.6.5 a été annulée en 2022-05 sans motif écrit (eff3530), et la 10.1.25 est revenue en
2026-09 (ZCS-13983, 4b8d0dc). Le dépôt `1010` n'a jamais livré que la 10.1.25. La tentative 10.6.5 ne touchait que la
recette : ni `zmmycnf` ni `zmmyinit`.

**Quelle LTS** (dates de `downloads.mariadb.org/rest-api`, toutes à plus de 8 jours) :

| Branche | Fin de maintenance | Dernière version | Pour Zimbra |
|---|---|---|---|
| 10.6 | **2026-07-06, finie** | 10.6.28 | exclue |
| 10.11 | 2028-02-16 | 10.11.19 (2026-08-22) | toutes les options de `zmmycnf` existent, aucune n'est dépréciée |
| 11.4 | 2029-05-29 | 11.4.13 (2026-08-22) | toutes existent ; `innodb_flush_method` et `innodb_file_per_table` sont dépréciées (avertissement, et ce sont déjà les valeurs par défaut). `mysql_install_db` et `mysqld_safe` écrivent « Deprecated program name » sur stderr |
| 11.8 | 2028-06-04 | 11.8.9 (2026-08-22) | finit avant la 11.4 |

**Recommandation** : 11.4. La 10.11 ne laisse que 15 mois, moins qu'un cycle de migration, alors que le travail côté
Zimbra est le même à deux lignes près. Le repli est la 10.11.19, si l'essai sur copie bute. J'ai vérifié les options
dans `sys_vars.cc`, `mysqld.cc` et `ha_innodb.cc` des deux versions. Sous 11.4, `character_set_collations` est vide
par défaut : pas de changement de collation pour les tables créées en `utf8`.

**Ce qui casse côté Zimbra, pour toute version ≥ 10.4** (**établi**, sources de 10.1.25, 10.11.19 et 11.4.13) :

- **`zmmyinit`** : depuis la 10.4, `mysql_install_db` crée `root@localhost` en `unix_socket`
  (`auth_root_authentication_method=socket`). Lancé par l'utilisateur `zimbra`, le `mysql -u root --password=` de
  `zmmyinit` échoue alors, et l'installation abandonne au bout de 25 essais. Il faut passer
  `--auth-root-authentication-method=normal`. Les comptes anonymes n'existent plus : le `DROP USER ''@…` échoue, sans
  conséquence.
- **`sql_mode`** : le défaut passe de `NO_ENGINE_SUBSTITUTION,NO_AUTO_CREATE_USER` (10.1) à
  `STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,…`. Zimbra ne fixe aucun `sql_mode` sur ses connexions JDBC : une
  valeur trop longue serait refusée au lieu d'être tronquée. Il faut écrire l'ancien mode dans `zmmycnf` et dans la
  mise à jour, puis tester le mode strict à part. Les `GRANT … IDENTIFIED BY` de `db.sql` passent sous
  `NO_AUTO_CREATE_USER`.
- **`zmupgrade.pm`** : ajouter une étape à `%updateMysql`, à côté de `doMariaDB101Upgrade`. Elle écrit `sql_mode` et
  neutralise les options supprimées qu'un administrateur aurait ajoutées à la main : `innodb_file_format`,
  `innodb_large_prefix`, `innodb_buffer_pool_instances`, `innodb_thread_concurrency`, `innodb_log_files_in_group`, et
  le reste de la liste de la 10.6. Une option inconnue empêche `mariadbd` de démarrer. Celles qu'écrivent `zmmycnf`
  et les étapes passées de `zmupgrade.pm` existent toutes ; les anciennes (`table_cache`, `ignore-builtin-innodb`,
  `plugin-load`, `err-log`) sont déjà retirées par ces étapes. L'instance antispam facultative
  (`zmantispammycnf`, `antispam-mysql.server`) écrit les mêmes options : même conclusion.
- **Noms** : `mysql`, `mysqladmin`, `mysql_install_db`, `mysql_upgrade`, `mysqld`, `mysqld_safe` restent des liens
  (`cmake/symlinks.cmake`). `mysql.server` (`--malloc-lib` tcmalloc, `--ledir`) passe tel quel.
- **Schéma** (`zm-db-conf`) : InnoDB et une table MyISAM, `utf8`, qui devient `utf8mb3`, et des dates en
  `INTEGER UNSIGNED`. Rien qui dépende de `explicit_defaults_for_timestamp`, et aucun mot devenu réservé.
- **JDBC** : mariadb-java-client 2.4.3 parle le même protocole. À essayer, rien à reconstruire.

**Migration des données** :

- MariaDB écrit qu'on doit pouvoir « trivially upgrade from ANY earlier MariaDB version to the latest one »
  (Upgrading Between Major MariaDB Versions), à condition d'arrêter proprement l'ancien serveur : le format du journal
  redo change en 10.5 puis en 10.8. Aucune page officielle ne traite le saut 10.1 → 10.11 en particulier : il reste à
  essayer sur une copie de la VM.
- Le nouveau serveur démarre sur l'ancien `mysql.user` : `sql_acl.cc` le relit tant que `mysql.global_priv` manque.
  `mariadb-upgrade`, lancé avec le mot de passe root, fait ensuite la conversion. L'ordre de `zmupgrade.pm` (démarrer,
  `doMysqlUpgrade`, puis le schéma Zimbra) convient.
- Avant de changer les paquets, dans l'étape `prepare-upgrade` de l'installeur :
  - un arrêt lent (`innodb_fast_shutdown=0`), qui vide aussi le change buffer, supprimé en 11.0 ;
  - une copie de `/opt/zimbra/db/data`. C'est le seul retour arrière : la 11.4 ne rend pas des fichiers lisibles par
    la 10.1.

  Le vidage logique (`mysqldump`, rechargement) est plus sûr, mais il demande des heures sur un gros serveur : à
  garder en secours.

**Recette à réécrire** (la famille 3 commence là) :

- OpenSSL 3 pris en charge : `WITH_SSL=system`, plus de copie dans `lib/mysql`.
- La bibliothèque cliente devient `libmariadb.so.3` (Connector/C embarqué) au lieu de `libmysqlclient.so.18` : le
  **soname change**. Garder `libmysqlclient.so` comme lien de compatibilité et réécrire le shlibs.
- 10.11 et 11.4 téléchargent PCRE2 et libfmt depuis GitHub au moment de la construction s'ils manquent. Il faut
  `libpcre2-dev` et `libfmt-dev` en dépendances, avec `-DWITH_PCRE=system -DWITH_LIBFMT=system`, pour que l'absence
  fasse échouer la construction au lieu de télécharger.
- Couper Galera (`WITH_WSREP=OFF`) et les moteurs inutiles (ColumnStore, RocksDB, S3, Mroonga, Spider, CONNECT,
  OQGraph, `AUTH_PAM`), comme la tentative de 2022.

**Recettes à reconstruire avec la nouvelle MariaDB**, d'après les NEEDED du dépôt `1010` et `build-order` :

- mariadb (n° 66) ;
- postfix (n° 73) : tous ses démons lient la bibliothèque cliente (`-DHAS_MYSQL`). Revoir la réécriture de bd9905d et
  ne plus embarquer la bibliothèque ;
- perl-dbd-mysql (n° 179) : `mysql.so`.

perl-innotop (n° 183) est du Perl pur, et les paquets d'ensemble ne bougent pas (minimums `>=`).

## Famille 4 : modules Perl (CPANSA)

Le 2026-11-08, l'inventaire ne cherchait les modules Perl dans aucune base : 101 recettes `perl-*` sortaient avec
0 CVE, qu'on lisait comme sain. Le rapport dit maintenant « not evaluated », et l'outil lit CPANSA (`--cpansa`), la base
du CPAN Security Group :
- version figée `release-20261101.010`, commit `6e2edc47` ;
- `cpan-security-advisory.json`, sha256 `6cb58eebfbdee107dd63f85acb9190afa7998158f9d5d039c41caf624b39b147` ;
- signature vérifiée par la clé `75AAB42CBA0D7F37F0D6886DF83F8D5E878B6041` (« CPAN::Audit (brian d foy) »), dont
  l'empreinte est publiée sur keys.openpgp.org et dans `GPG_README.md` du dépôt.

Avec `--nvd`, on passe à **138 recettes évaluées sur 174**. Les scores sont ceux de la NVD. 24 modules ont un avis
qui couvre notre version. Pour chacun, on a lu le code des modules et de ceux qui les appellent (amavisd 2.13.0,
SpamAssassin 4.0.1, Mail-DKIM 0.43, Mail-SPF 2.9.0, scripts de zm-core-utils, zm-mta, zm-amavis), pour savoir si
le courrier reçu y mène. Les versions et leurs dates viennent de CPANSA, où les versions publiées après le
2026-11-01 n'apparaissent pas.

### Chemin du courrier : deux modules atteignables

| Recette | Version | Avis (NVD) | Atteignable depuis le courrier | Corrigé dans | ≥ 8 jours |
|---|---|---|---|---|---|
| perl-mime-tools | 5.507 | 9, au plus 7,5 | **oui**. amavis passe tout courrier reçu dans `MIME::Parser` et décode les en-têtes par `MIME::Words::decode_mimewords`. Cela expose à l'épuisement de la mémoire (CVE-2026-116270, 116267) et du processeur (116268), et à un `boundary` dédoublé non signalé (116272), donc à un écart d'analyse avec le reste de la chaîne. CVE-2026-116273 est neutralisé : amavis fixe `max_parts` à `$MAXFILES` (1500 chez Zimbra). 116271 ne joue pas : amavis a son propre `filer`. | 5.521 (2026-10-27), 5.522 le même jour | oui |
| perl-compress-raw-zlib | 2.103 | CVE-2026-3381, CVE-2026-4176 (9,8) | **oui**. Le module est construit avec sa zlib 1.2.12 (`BUILD_ZLIB = True` dans `config.in`, que la recette ne change pas). amavis décompresse les pièces gzip par `Compress::Zlib`, et Archive::Zip fait de même pour les membres zip. CVE-2022-37434 ne joue pas : `Zlib.xs` n'appelle pas `inflateGetHeader`. | 2.220 (2026-02-27) ; prendre 2.225 (2026-10-09), avec IO-Compress et Compress-Raw-Bzip2 2.225, qui vont ensemble | oui |
| perl-io-compress | 2.093 | 3, au plus 7,5 | non. Ni amavis ni SpamAssassin ne chargent `IO::Uncompress::Unzip`, et le glob de `File::GlobMapper` vient du code, pas d'une entrée. | 2.220 ; 2.225 avec Compress-Raw-Zlib | oui |
| perl-net-dns | 1.04 | 3, au plus 9,8 | non, en pratique. CVE-2026-64193 (9,8, `eval` sur le texte d'un EDNS EXTENDED-ERROR) touche du code absent de la 1.04, sans aucune trace d'`EXTENDED_ERROR` : la plage de CPANSA, « jusqu'à 1.55 », est trop large. CVE-2026-81928 ne touche que TSIG, que Zimbra n'emploie pas. Pour CVE-2026-64194 (récursion sur les pointeurs de compression), en 1.04 un pointeur doit reculer (`$link < $offset`) et chaque décalage est mis en cache : la profondeur reste bornée par la taille de la réponse (UDP chez SpamAssassin). | 1.57 (2026-09-01) | oui |
| perl-html-parser | 3.71 | CVE-2026-8829 (7,5) | non. La lecture après libération de `_decode_entities` exige que la chaîne d'entrée soit la valeur même de la table `entity2char`. Cela dépend du code appelant, pas du courrier. SpamAssassin passe pourtant tout le HTML reçu dans ce module. | 3.84 (2026-05-19) ; 3.86 (2026-09-19) | oui |
| perl-archive-zip | 1.53 | CVE-2018-10860 (5,4) | non. amavis écrit chaque membre sous un nom qu'il fabrique (`Amavis::Unpackers::Part`), le nom pris dans l'archive n'est que « déclaré », et il n'appelle pas `extractTree`. | 1.61 ; 1.68 (2020-03-12) | oui |
| perl-net-cidr-lite | 0.21 | 5, au plus 7,5 (contournement d'ACL) | non. SpamAssassin (`NetSet.pm`) ne s'en sert que pour lire les plages « a-b » de sa configuration ; `trusted_networks` est comparé par NetAddr::IP. | 0.24 (2026-05-10) | oui |
| perl-crypt-openssl-rsa | 0.33 | CVE-2024-2467 (5,9) | non. Mail-DKIM signe et vérifie, mais ne déchiffre rien en PKCS#1 v1.5 (attaque de Marvin). | 0.35 ; 0.41 (2026-04-24) | oui |
| perl-uri | 1.69 | CVE-2026-19953 (6,5) | marginal. Mail-SPF (macros) et la configuration LDAP de SpamAssassin s'en servent, mais aucune décision de sécurité ne porte sur un nom IDN. | 5.36 ; 5.40 (2026-10-19) | oui |
| perl-xml-parser | 2.44 | 2, au plus 9,8 | non depuis le courrier (la table le classait pourtant `entree`). Seuls le client SOAP Perl de Zimbra (`zm-core-utils/src/perl/soap`) et XML::Simple (zmcbpadmin, outils LDAP) le chargent, sur des réponses de nos propres serveurs. | 2.48 ; 2.59 (2026-05-20) | oui |

Net-SSLeay 1.92 et IO-Socket-SSL 2.083 ont été cherchés : CPANSA n'a aucun avis pour ces versions.

### Clients vers l'extérieur

| Recette | Version | Avis (NVD) | Verdict | Corrigé dans | ≥ 8 jours |
|---|---|---|---|---|---|
| perl-mozilla-ca | 20150826 | CVE-2026-113812 (9,1), CVE-2024-39689 (7,5) | C'est le magasin par défaut de LWP::Protocol::https 6.10 quand l'appelant ne donne pas de CA. Il sert au LWP des scripts de Zimbra (zmnotifyinstall, outils SOAP). sa-update prend curl ou wget et ne retombe sur LWP qu'en leur absence ; ses règles sont de toute façon signées par GPG. Le magasin garde « emSign ECC Root CA - G3 » : il suit Mozilla, sans retrait à la main (mise au point du 2026-11-09, plus haut). | 20261020 (2026-10-20) | oui |

### Local : pas d'entrée venue de l'extérieur

| Recette | Version | Avis (NVD) | Pourquoi pas atteignable | Corrigé dans |
|---|---|---|---|---|
| perl-storable | 2.51 | 3, au plus 10,0 | SpamAssassin ne décode (`thaw`) que ce que ses propres sous-processus Pyzor et Razor2 ont gelé. amavis ne le charge pas. | 3.41 (2026-06-06) |
| perl-dbi | 1.634 | 20, au plus 9,8 | Aucun pilote en service n'appelle `preparse` (CVE-2026-10879, 14739, 73193) : DBD::SQLite et DBD::mysql ont le leur. DBD::DBM et DBI::SQL::Nano ne servent pas. CVE-2026-9698 (message d'erreur de plus de 200 octets) demande qu'un attaquant écrive le texte d'une erreur, or policyd (cluebringer, sur SQLite) n'envoie que des requêtes à paramètres. DBI sert à policyd s'il est activé, aux outils de journaux (zmlogger…) et au Bayes MySQL de SpamAssassin si `antispam_mysql_enabled`. Vingt avis, dont des débordements dans le code C : la montée se justifie quand même. | 1.656 (2026-10-18) |
| perl-dbd-sqlite | 1.48 | 2, au plus 9,8 | Les deux avis demandent du SQL choisi par l'attaquant, et policyd n'envoie que ses propres requêtes. La SQLite embarquée est une 3.8.10 de 2015. | 1.78 (2026-01-02) |
| perl-socket | 2.020 | 2, au plus 9,1 | `pack_ip_mreq_source` (multicast) n'est appelé nulle part. | 2.041 ; 2.043 (2026-08-18) |
| perl-crypt-saltedhash | 0.09 | 2, au plus 9,1 | Sels tirés par `rand()` et comparaison en temps variable. zmldappasswd, zmldapinit et zmldapapplyldif s'en servent pour hacher les mots de passe des comptes LDAP techniques. Rien ne vient de l'extérieur, mais ces empreintes à sel prévisible sont stockées dans l'annuaire. | 0.10 ; 0.12 (2026-05-23) |
| perl-http-daemon | 6.01 | 2, au plus 9,1 | Ni Zimbra ni SpamAssassin ne le chargent : c'est une dépendance de libwww. | 6.17 (2026-05-19) |
| perl-config-inifiles | 2.86 | CVE-2026-11527 (8,6) | Seul policyd (cluebringer : cbpolicyd, cbpadmin) s'en sert, pour lire son fichier de configuration local. (Le relevé du 2026-11-08 disait « aucun utilisateur trouvé ».) | 3.001000 ; 3.003000 (2026-08-06) |
| perl-convert-asn1 | 0.27 | CVE-2013-7488 (7,5) | Net::LDAP ne décode que les réponses de notre annuaire. | 0.28 ; 0.34 (2023-08-07) |
| perl-date-manip | 6.90 | 2, au plus 7,5 | zmcpustat et zmiostat lisent la sortie de commandes locales. Aucune version ne corrige. | aucune |
| perl-http-date | 6.02 | CVE-2026-14741 (7,5) | Seul le LWP des scripts locaux s'en sert. | 6.08 (2026-07-09) |
| perl-libwww | 6.13 | 2, au plus 6,5 | Fuite de l'en-tête Authorization sur une redirection, dans des scripts qui parlent à nos serveurs. | 6.83 (2026-05-12) |
| perl-net-cidr | 0.18 | CVE-2021-4456 (6,5) | Ne touche que la sortie d'`addr2cidr`. | 0.25 ; 0.27 (2025-08-13) |
| perl-data-uuid | 1.221 | CVE-2013-4184 (5,5) | Ne sert qu'à zmdkimkeyutil (sélecteur DKIM). | 1.227 (2024-03-18) |

Toutes les versions corrigées ont plus de 8 jours. Aucun patch n'est écrit : les montées se décident famille par
famille. Le plus pressé est le chemin du courrier : MIME-tools 5.522, et Compress-Raw-Zlib, IO-Compress et
Compress-Raw-Bzip2 en 2.225. DBI, Net-DNS, HTML-Parser, Mozilla-CA, Crypt-SaltedHash et Storable sont de
l'entretien.

Les patchs 0082 à 0103 (GA 106, `fabrication.md`) montent ensuite, de cette famille : Archive-Zip, Net-CIDR-Lite,
Crypt-OpenSSL-RSA, URI et XML-Parser, du chemin du courrier ; DBD-SQLite, Socket, HTTP-Daemon, Config-IniFiles,
Convert-ASN1, HTTP-Date, libwww-perl, Net-CIDR et Data-UUID, du local ; et Date-Manip en 7.00, avec les deux correctifs
que publie le CPAN Security Group, puisqu'aucune version ne corrige.

Les 9 recettes de code sans CPE sont évaluées à la main : voir « Famille 5 ». Les 27 autres sont des données :
dictionnaires aspell, bases ClamAV, cacerts, règles SpamAssassin.

## Famille 5 : les recettes sans CPE, à la main

Neuf recettes de code n'ont ni CPE ni source dans OSV, et l'outil ne peut pas les évaluer. Pour chacune, le
2026-11-08, on a lu :
- l'amont : la dernière version et son journal ;
- le traqueur de sécurité de Debian (`security-tracker.debian.org`) et ses correctifs (`sources.debian.org`) ;
- une recherche par mot-clé dans la NVD ;
- ce qu'en fait Zimbra : zm-core-utils et zm-build au tag 10.1.21, zm-mta et zm-amavis à leur dernière étiquette
  (10.1.10 et 10.1.0), et les dépendances inverses dans l'index 1010.

**Aucun avis connu ne touche ce que Zimbra exécute.** Aucun patch n'est écrit.

### Sur le chemin du courrier, quand une option est activée

| Recette | Version | Avis connus | Exposition dans Zimbra | Verdict |
|---|---|---|---|---|
| altermime | 0.3.20100505, l'instantané « 0.3-dev ». La dernière stable est la 0.3.10, de 2008, et Debian la garde (0.3.10-14) | CVE-2002-1721, qui ne vise que les 0.1.10 et 0.1.11. Les correctifs de Debian ne touchent que la construction, le durcissement et l'orthographe, comme ceux de la recette | amavis l'appelle pour poser les avertissements de domaine, sur le courrier que les expéditeurs locaux envoient, et il lit alors tout le MIME du message. Il faut que `zimbraDomainMandatoryMailSignatureEnabled` soit vrai (FALSE par défaut) ; les textes viennent de `zmaltermimeconfig` | Sans avis. Mais c'est du C de 2010, sans amont, qui lit du MIME écrit par l'expéditeur : un passage sous un fuzzer dirait s'il tient sur un message malformé |
| cluebringer (policyd v2) | 2.1.0.0, commit `cf484f1b` de la branche 2.1. L'amont est archivé : policyd.org le dit « Historical · read-only », avec la v2.0.14 pour dernière version publiée | Aucun. CVE-2007-3791 vise policyd v1, en C (avant 1.81), pas la v2, en Perl. Debian ne l'a pas | Désactivé par défaut (`RUNCBPOLICYD` à « no » dans zmsetup). Activé, il reçoit de Postfix, à chaque transaction, ce que donne le client SMTP : expéditeur, destinataire, HELO, adresse. Postfix l'interroge par `check_policy_service` sur localhost:10031. Sa base est en SQLite, avec des requêtes à paramètres (voir DBI, famille 4). Aucune interface web n'est livrée | Sans avis, mais sans amont, et exposé au réseau dès qu'on l'active. Avant de le recommander, relire les modules activés (CheckHelo, CheckSPF, Greylisting, Quotas) |

L'adresse git de la recette de cluebringer (gitlab.devlabs.linuxassist.net) ne sert plus le projet. La chaîne prend
la source dans l'index source signé de Zimbra.

### Sur les journaux

| Recette | Version | Avis connus | Exposition dans Zimbra | Verdict |
|---|---|---|---|---|
| pflogsumm | 1.1.5, de 2012. L'amont est reparti en 2025 : 1.3.0, du 2026-09-15. Debian a 1.1.5-8 en bookworm et trixie, 1.3.0 en sid | Aucun. Le journal de 1.1.6 à 1.3.0 ne nomme aucun correctif de sécurité | zmdailyreport l'exécute (`do`) chaque soir, par le cron de l'hôte logger, sur `/var/log/zimbra.log`. Ce journal contient des champs donnés par les clients SMTP (adresses, HELO, noms d'hôte). pflogsumm n'en fait que des expressions régulières et des comptes, et le rapport part en texte à l'administrateur | Sans avis. Passer en 1.3.0 est de l'entretien : les comptes sont plus justes (messages annulés, rejets mieux détaillés) |
| rrdtool | 1.2.30, de 2009. L'amont en est à la 1.11.0 (2026-08-07) | CVE-2013-2131 et CVE-2014-6262 : chaînes de format de `rrd_graph`, par le module Python. CVE-2026-43958 vise rrdcached, absent de la 1.2. Les autres résultats de la NVD visent Cacti, LibreNMS et collectd | zmlogger écrit les statistiques zmstat qu'il lit dans le journal (`RRDs::create`, `RRDs::update`), sans contrôler leur forme. En multi-serveur, les autres serveurs alimentent ce journal par syslog. zmrrdfetch lit ces bases (`RRDs::info`, `RRDs::fetch`) pour GetLoggerStats, une requête d'administration, par un serveur sur la boucle locale ; ses chemins sont faits d'entiers de la base. Personne n'appelle `graph`. `rrdcgi` est livré, mais aucun serveur web ne le sert | Sans avis atteignable. Mais dix-sept ans de retard, et la montée est un chantier : librrd change de soname, il tire cairo et pango à la place de libart, et il faudrait essayer zmlogger et zmrrdfetch |
| libart | 2.3.21, de 2010, la dernière : GNOME ne le publie plus | Aucun (NVD, Debian `libart-lgpl`) | Seul librrd le lie, pour `rrd_graph`, que rien n'appelle | Sans objet. Il disparaît avec la montée de rrdtool |

### Ce qui ne sert pas

| Recette | Version | Avis connus | Exposition dans Zimbra | Verdict |
|---|---|---|---|---|
| amavis-logwatch | 1.51.03, la dernière (logreporters, 2014-08-25) | Aucun. Les CVE de logwatch, comme CVE-2011-1018, visent `logwatch.pl`, pas ces scripts | Installé par zimbra-core-components, mais appelé par rien : aucun script de Zimbra ne le nomme | Sans objet. Le retirer est une décision du mainteneur |
| postfix-logwatch | 1.40.03, la dernière (2014-09-03) | Aucun, pour la même raison | Idem | Idem |
| prepflog | 0.4.1, la seule étiquette de johnfawcett/prepflog | Aucun | Idem | Idem |
| maven | 3.3.9, de 2015 | CVE-2021-26291 (dépôts en HTTP, corrigé en 3.8.1) | La recette n'est pas dans `build-order` : la chaîne ne la construit pas, et le 1010 ne publie pas de zimbra-maven. Rien n'est installé | Sans objet : la recette est morte |

**À suivre** :
- altermime et cluebringer : du code sans amont, sur le chemin du courrier dès que leur option est activée ;
- rrdtool : sans avis atteignable, mais très en retard ;
- trois paquets que rien n'appelle (amavis-logwatch, postfix-logwatch, prepflog) : leur retrait est à décider.

## Méthode

`outils/faille/inventaire.py`, en Python standard et sans dépendance. Il ne fait que lire :

```
python3 -I outils/faille/inventaire.py --paquets <notre série de Zimbra/packages> --cache <répertoire> \
    --sbom sbom.json --json inventaire.json --rapport inventaire.md --nvd
```

1. **Composants.** Une recette de `thirdparty/` donne un composant. Sa version vient de `pvers`, développée avec
   `versions.def` et `perl-versions.def`. Une variable sans recette (`GPG_VERSION`, `IMGK_VERSION`,
   `CONSUL_VERSION`…) ne correspond à rien de construit, et n'est pas comptée. Les paquets que chaque recette
   installe pour se construire (`PKG_EXTRACT`) donnent ses dépendants.
2. **SBOM.** CycloneDX 1.5, avec un purl par composant :
   - `pkg:generic/<nom>@<version>?download_url=…` pour les sources amont ;
   - `pkg:cpan/…` pour les modules Perl ;
   - `pkg:maven/…` pour Jetty.

   Chaque composant porte la recette et l'exposition en propriétés.
3. **OSV** (`querybatch`, puis une fiche par identifiant), de trois façons, choisies composant par composant dans
   `outils/faille/composants.json` :
   - **par commit** : le commit du tag amont que nous construisons, trouvé par `git ls-remote`. C'est la voie
     qu'OSV conseille pour le C et le C++ ;
   - **par paquet** : l'écosystème Bitnami, qui suit les versions amont de nginx, Apache, PHP, MariaDB, memcached
     et RabbitMQ ;
   - **Maven**, pour les artefacts de Jetty.
4. **NVD** (`--nvd`), de deux façons :
   - pour un composant dont OSV ne sait rien, recherche par CPE ;
   - pour une CVE qu'OSV donne sans score : les fiches tirées de la liste CVE ne portent que le score de leur
     CNA, souvent CVSS 4 seul, ou rien.

   Une requête toutes les 6,5 s, la limite publique.
5. **Gravité.** Le score de base CVSS 3.x est calculé depuis le vecteur, ou bien c'est celui que donne la NVD, ou
   à défaut le mot de la fiche (Bitnami, GitHub). Graves : 7 et plus.
6. **Version qui corrige**, estimée :
   - par les plages de la fiche quand elles sont en versions (curl, Bitnami, Maven, NVD) ;
   - sinon, par la première version publiée plus tard qui n'est pas dans la liste des tags touchés de la fiche.

   Pour un composant, c'est la plus haute de ces versions sur ses CVE graves. Les dates de publication, pour la
   règle des 8 jours, ont été relevées à la main (GitHub, sites des projets), le 2026-11-08.

Tout ce qui est lu est gardé dans `--cache`. `--hors-ligne` rejoue sans réseau.

## Ce que l'inventaire ne voit pas

- **Les modules Perl, sans `--cpansa`.** OSV n'a pas d'écosystème CPAN, et la NVD ne nomme presque aucun module
  par un CPE. Sans CPANSA, ils sortent « not evaluated » (voir « Famille 4 »). Les plages de CPANSA peuvent être
  trop larges : CVE-2026-64193 vise Net-DNS « jusqu'à 1.55 », pour du code absent de la 1.04.
- **Ce qu'OSV ne relie à aucun commit.** OSV rend zéro pour OpenLDAP, Cyrus SASL, Heimdal, Erlang, Postfix, apr
  et apr-util. Ce n'est pas l'absence de faille : apr 1.5.2 est touché par CVE-2017-12613. D'où le repli par
  CPE.
- **Ce qui n'a ni dépôt git ni CPE** : altermime, cluebringer (policyd), libart, les rapports de journaux. Ils
  sont évalués à la main (voir « Famille 5 ») : cela se refait à chaque montée, l'outil ne le fera pas.
- **Les correctifs déjà dans nos recettes.** L'inventaire part de la version amont. Un patch de recette qui
  corrige une CVE (aspell en 0009) n'y apparaît pas : c'est à noter à la main.
- **Les fichiers de Zimbra.** Ses jars (Java), ses scripts et ses gabarits ne sont pas des paquets tiers. Ils
  relèvent d'un autre suivi (`docs/maintenance.md`).
- **Les estimations peuvent se tromper.** Une version « qui corrige » déduite des tags suppose que la liste des
  tags touchés est complète, et certaines plages de Bitnami ou de GitHub visent des versions qui ne sont pas
  publiques (Jetty 9.4 au-delà de 9.4.58). Chaque ligne du tableau principal a été relue.

## Annexe : tous les composants qui ont une CVE connue

Sortie de l'outil, le 2026-11-08, une fois les modules Perl sans résultat retirés. « en partie par les tags » : au
moins une des versions vient de l'estimation par les tags. « sans version » : CVE dont aucune source ne donne de
version corrigée.

| Recette | Version | Exposition | Crit. | Haute | Moy. | Faible | ? | CVE graves (les plus hautes) | Corrige les graves (estimé) | Dépendants à la construction | Source |
|---|---|---|---|---|---|---|---|---|---|---|---|
| erlang | 25.0.3 | entree | 3 | 7 | 12 | 2 | 0 | CVE-2025-32433 (10.0), CVE-2026-28808 (9.8), CVE-2026-23941 (9.4), CVE-2026-49759 (8.2), +6 | 27.3.4.15 | rabbitmq-server | OSV commit OTP-25.0.3 ; NVD par CPE |
| heimdal | 1.5.3 | entree | 1 | 8 | 1 | 0 | 0 | CVE-2022-44640 (9.8), CVE-2022-42898 (8.8), CVE-2017-11103 (8.1), CVE-2017-17439 (7.5), +5 | 7.7.1 (4 sans version) | curl, cyrus-sasl, opendkim, openldap | OSV commit heimdal-1.5.3 ; NVD par CPE |
| libxml2 | 2.9.4 | entree | 4 | 23 | 19 | 8 | 3 | CVE-2016-4658 (9.8), CVE-2017-16931 (9.8), CVE-2017-7376 (9.8), CVE-2017-8872 (9.1), +23 | 2.15.4 | clamav, cyrus-sasl, opendkim, openldap, php | OSV commit v2.9.4 |
| net-snmp | 5.8 | entree | 1 | 2 | 8 | 0 | 0 | CVE-2025-68615 (9.8), CVE-2020-15861 (7.8), CVE-2026-89147 (7.5) | 5.9.5 (en partie par les tags) (1 sans version) |  | OSV commit v5.8 |
| openssl | 3.5.1 | entree | 3 | 30 | 21 | 6 | 0 | CVE-2026-63073 (9.8), CVE-2026-34182 (9.1), CVE-2026-75803 (9.1), CVE-2025-15467 (8.8), +29 | 3.5.9 (en partie par les tags) | apr-util, clamav, curl, cyrus-sasl, erlang, heimdal … | OSV commit openssl-3.5.1 |
| libevent | 2.1.12 | entree | 2 | 4 | 2 | 0 | 0 | CVE-2026-63382 (9.2), CVE-2026-63385 (9.2), CVE-2026-63383 (8.7), CVE-2026-63384 (8.7), +2 | 2.1.13 | memcached | OSV commit release-2.1.12-stable |
| httpd | 2.4.62 | entree | 8 | 34 | 13 | 1 | 0 | CVE-2025-23048 (9.0), CVE-2026-28780 (9.0), CVE-2026-29167 (9.0), CVE-2026-42535 (9.0), +38 | 2.4.69 | php | OSV Bitnami/apache |
| memcached | 1.6.21 | entree | 1 | 3 | 0 | 0 | 0 | CVE-2023-46853 (9.0), CVE-2023-46852 (7.0), CVE-2026-47783 (7.0), CVE-2026-47784 (7.0) | 1.6.42 |  | OSV Bitnami/memcached |
| nginx | 1.24.0 | entree | 3 | 10 | 7 | 0 | 0 | CVE-2026-15176 (9.0), CVE-2026-42533 (9.0), CVE-2026-42945 (9.0), CVE-2023-44487 (7.0), +9 | 1.30.6 |  | OSV Bitnami/nginx |
| php | 8.3.0 | entree | 12 | 17 | 23 | 1 | 0 | CVE-2024-11235 (9.0), CVE-2024-11236 (9.0), CVE-2024-1874 (9.0), CVE-2024-4577 (9.0), +25 | 8.3.36 |  | OSV Bitnami/php |
| aspell | 0.60.8 | entree | 0 | 1 | 0 | 0 | 1 | CVE-2019-25051 (7.8) | 0.60.8.1 | aspell-af, aspell-am, aspell-ar, aspell-ca, aspell-da, aspell-de … | OSV commit rel-0.60.8 |
| opendkim | 2.10.3 | entree | 0 | 1 | 1 | 0 | 0 | CVE-2020-35766 (7.8) |  (1 sans version) |  | OSV commit rel-opendkim-2-10-3 |
| clamav | 1.4.3 | entree | 0 | 6 | 0 | 0 | 7 | CVE-2026-20213 (7.5), CVE-2026-20214 (7.5), CVE-2026-20215 (7.5), CVE-2026-20216 (7.5), +2 | 1.4.5 |  | OSV commit clamav-1.4.3 |
| jetty-distribution | 9.4.57.v20241219 | entree | 0 | 3 | 1 | 2 | 0 | CVE-2025-5115 (7.5), CVE-2026-2332 (7.4), CVE-2026-10050 (7.0) | 9.4.63 |  | OSV Maven |
| amavisd | 2.13.0 | entree | 0 | 1 | 0 | 0 | 0 | CVE-2024-28054 (7.4) | 2.13.1 (en partie par les tags) |  | OSV commit v2.13.0 |
| rabbitmq-server | 3.10.7 | entree | 0 | 1 | 4 | 0 | 0 | CVE-2026-67419 (7.0) | 4.3.5 |  | OSV Bitnami/rabbitmq |
| openldap | 2.5.17 | entree | 0 | 0 | 1 | 0 | 0 |  |  | opendkim, perl-net-ldapapi, postfix | OSV commit OPENLDAP_REL_ENG_2_5_17 ; NVD par CPE |
| postfix | 3.6.14 | entree | 0 | 0 | 0 | 1 | 0 |  |  |  | OSV commit v3.6.14 ; NVD par CPE |
| unbound | 1.17.1 | sortie | 4 | 8 | 16 | 5 | 0 | CVE-2026-42960 (10.0), CVE-2026-81642 (9.8), CVE-2026-82717 (9.8), CVE-2026-50252 (9.3), +8 | 1.26.1 |  | OSV commit release-1.17.1 ; NVD par CPE |
| curl | 7.49.1 | sortie | 24 | 39 | 35 | 11 | 0 | CVE-2016-7167 (9.8), CVE-2016-8618 (9.8), CVE-2016-8619 (9.8), CVE-2016-8620 (9.8), +59 | 8.22.0 | cyrus-sasl, opendkim, openldap | OSV commit curl-7_49_1 |
| apr | 1.5.2 | local | 1 | 1 | 1 | 0 | 0 | CVE-2022-28331 (9.8), CVE-2017-12613 (7.1) | 1.7.0 (1 sans version) | apr-util, httpd | OSV commit 1.5.2 ; NVD par CPE |
| freetype | 2.6.3 | local | 7 | 4 | 4 | 0 | 0 | CVE-2016-10328 (9.8), CVE-2017-7858 (9.8), CVE-2017-7864 (9.8), CVE-2017-8105 (9.8), +7 | 2.13.1 | rrdtool | OSV commit VER-2-6-3 |
| libpng | 1.6.23 | local | 1 | 6 | 5 | 0 | 0 | CVE-2017-12652 (9.8), CVE-2026-25646 (8.1), CVE-2016-10087 (7.5), CVE-2026-33416 (7.5), +3 | 1.6.56 | rrdtool | OSV commit v1.6.23 |
| zeromq | 4.1.4 | local | 1 | 0 | 0 | 0 | 0 | CVE-2019-13132 (9.8) | 4.1.7 | perl-zmq-libzmq3 | OSV commit v4.1.4 |
| apr-util | 1.6.1 | local | 2 | 3 | 0 | 0 | 0 | CVE-2026-32327 (9.1), CVE-2026-34191 (9.1), CVE-2025-49506 (7.5), CVE-2026-34501 (7.5), +1 | 1.6.4 (2 sans version) | httpd | OSV commit 1.6.1 ; NVD par CPE |
| rsync | 3.4.1 | local | 1 | 20 | 18 | 1 | 0 | CVE-2026-53791 (9.1), CVE-2026-70456 (8.2), CVE-2026-70458 (8.2), CVE-2026-70461 (8.2), +17 | 3.5.2 |  | OSV commit v3.4.1 |
| mariadb | 10.1.25 | local | 2 | 6 | 30 | 2 | 0 | CVE-2020-15180 (9.0), CVE-2026-44172 (9.0), CVE-2020-28912 (7.0), CVE-2021-2144 (7.0), +4 | 10.4.34 | perl-dbd-mysql, postfix | OSV Bitnami/mariadb |
| libmilter | 8.15.2 | local | 0 | 1 | 1 | 0 | 0 | CVE-2021-3618 (7.4) | 8.17 | clamav, opendkim | non couvert par OSV ; NVD par CPE |
| bdb | 5.2.42 | local | 0 | 15 | 0 | 1 | 0 | CVE-2017-3604 (7.0), CVE-2017-3605 (7.0), CVE-2017-3606 (7.0), CVE-2017-3607 (7.0), +11 | 18.1.40 | perl-berkeleydb, perl-db-file | non couvert par OSV ; NVD par CPE |
