# MariaDB 11.4 : plan de migration

Plan du 2026-11-09, demandé avec le lot 15. Rien n'est construit ni changé. Il fait suite à « MariaDB : sortir de la
10.1 » de `docs/inventaire-tiers.md`, dont il reprend le constat sans le répéter. Ce qui est marqué **établi** a été lu
dans le source de la 11.4.13 (`mariadb-11.4.13.tar.gz`, 221 118 336 octets, sha256
`1bb254b106d0a7ca871cfa18fa6e18d4b80a7430f9ec9d1571ec4271a13def96`, celui que donne `downloads.mariadb.org/rest-api`),
de la 10.1.25 et des dépôts Zimbra en 10.1.21 avec nos patchs. **Supposé** veut dire : à confirmer par un essai.

## En bref

- **Version** : 11.4.13, publiée le 2026-08-22, maintenue jusqu'au 2029-05-29. Il n'y a pas de 11.4 plus récente.
- **Trois recettes** : mariadb est réécrite, postfix et perl-dbd-mysql sont reconstruites. L'image de construction
  prend `libfmt-dev`.
- **Deux dépôts Zimbra**, zm-core-utils et zm-build, plus notre installeur. Les changements tiennent à la création des
  comptes, au mode SQL et au fichier d'état de `mysql_upgrade`.
- **Les données migrent en place**, au premier démarrage de la 11.4, par `mariadb-upgrade`. Le retour arrière passe par
  l'instantané de la VM ou une copie de `/opt/zimbra/db/data` : la 10.1 ne relit pas des fichiers écrits par la 11.4.
- **Sept étapes**, chacune avec son essai. La VM vient en dernier. Le chantier fait l'objet d'une publication à part,
  après celle du lot 15.
- **Sept décisions** restent à prendre, listées à la fin.

## Ce que la 11.4 change pour nous

Tout est **établi** dans le source.

| Point | 10.1.25 | 11.4.13 | Conséquence |
|---|---|---|---|
| Bibliothèque cliente | `libmysqlclient.so.18` | `libmariadb.so.3` (Connector/C 3.4.10), avec les liens `libmysqlclient.so` et `libmysqlclient_r.so` (`CONC_WITH_MYSQLCOMPAT`) | le soname change : postfix et DBD-mysql sont reconstruits, et le shlibs est réécrit |
| Versions des symboles | l'API classique en `libmysqlclient_18` | la même API en `libmysqlclient_18`, le reste en `libmariadb_3` | un binaire lié à la 10.1 trouverait ses symboles dans `libmariadb.so.3` (voir « Décisions », point 2) |
| Aria | coupé (`-DPLUGIN_ARIA=NO`) | obligatoire (`MANDATORY`) : 25 tables système sont en Aria, dont `mysql.global_priv` | retirer l'option |
| Comptes | table `mysql.user` | vue sur `mysql.global_priv`, où `Password` est une expression | l'`UPDATE user SET password=…` de `zmresetmysqlpassword` ne passe plus |
| root à la création | sans mot de passe | `unix_socket`, sauf `--auth-root-authentication-method=normal` | en `normal`, `mysql_install_db` crée `root` sur `localhost`, sur le nom de la machine, sur `127.0.0.1` et sur `::1`, sans mot de passe, comme `zmmyinit` l'attend |
| Fichier d'état | `mysql_upgrade_info` | `mariadb_upgrade_info` ; `mariadb-upgrade` efface l'ancien nom (`open_mysql_upgrade_file`) | le patch 0006 de zm-build et l'installeur doivent lire et écrire le nouveau nom |
| `mysql_upgrade --version` | `… Distrib 10.1.25-MariaDB, …` | même format (`Ver %s Distrib %s, for %s`) | rien : l'expression de 0006 et de l'installeur convient |
| Noms des programmes | `mysql*` | `mariadb*`, avec des liens `mysql*` (`symlinks.cmake`) ; `mysql_install_db` reste dans `share/mysql/scripts` | rien. Seuls les scripts (`mysql_install_db`, `mysqld_safe`…) écrivent « Deprecated program name » sur stderr, pas les clients en C |
| Parseur | pré-généré | pré-généré (`sql/yy_mariadb.cc`, `yy_oracle.cc`) | pas de bison dans l'image |
| Téléchargements à la construction | aucun | libfmt 12.2.0 et PCRE2 10.47 depuis GitHub (`ExternalProject_Add`), en mode `auto`, s'ils manquent | `-DWITH_LIBFMT=system -DWITH_PCRE=system`. La chaîne est sans réseau, donc l'absence échouerait de toute façon, mais l'option le dit |
| Moteurs embarqués | quelques-uns, coupés par la recette | DuckDB (`storage/duckdb`, 16 256 fichiers de l'archive), RocksDB, ColumnStore, S3, Mroonga, Spider, CONNECT, OQGraph… | les couper un par un |
| LTO | coupée par notre patch 0025 | le `debian/rules` de MariaDB l'active (« LTO is generally enabled », sauf ColumnStore) | construire comme MariaDB (point 5) |
| TLS | yaSSL embarqué (patch 0031) | `WITH_SSL=system`, avec `CMAKE_PREFIX_PATH` vers notre OpenSSL (`cmake/ssl.cmake`) | plus de copie d'OpenSSL dans `lib/mysql` |
| `MARIADB_VERSION_ID` | absent des en-têtes clients | défini (`mariadb_version.h`) | le patch `mariadb-10.1-escape-string.patch` de postfix devient sans objet |

## Les recettes

### mariadb (n° 66 de build-order) : réécrite

- `versions.def` passe à 11.4.13, et la source est épinglée dans `outils/miroir/fichiers.json`. MariaDB signe l'archive :
  la signature de l'API est faite par la clé `177F4010FE56CA3336300305F1656F24C74CD1D8`. On la vérifie par `gpgv` avant
  d'épingler, comme pour CPAN.
- `patches/mariadb.patch`, qui corrige `xbstream.c` de la 10.1, disparaît.
- `debian/rules` :
  - `cmake` prend :
    - `-DWITH_SSL=system -DCMAKE_PREFIX_PATH=OZC`, pour zimbra-openssl ;
    - `-DWITH_PCRE=system -DWITH_LIBFMT=system`, `-DWITH_WSREP=OFF`, `-DWITH_SYSTEMD=no`, `-DWITH_UNIT_TESTS=OFF` et
      `-DWITH_EMBEDDED_SERVER=OFF` ;
    - les `-DPLUGIN_<nom>=NO` des moteurs ci-dessus, et `AUTH_PAM`, `AUTH_GSSAPI`, les `PROVIDER_*` ;
    - les chemins `INSTALL_*` de la 10.1, inchangés, puisque `zmmyinit`, `mysql.server` et `zmmycnf` les supposent.
  - `-DPLUGIN_ARIA=NO` part, et `override_dh_auto_install` ne recrée plus les liens `libmysqlclient_r`.
- `debian/control` :
  - `zimbra-openssl-dev` est demandé dans la version du dépôt (3.5.9) ;
  - s'ajoutent `libfmt-dev`, `libpcre2-dev`, `libncurses-dev` et `zlib1g-dev`.

  fmtlib est en 8.1.1 dans jammy et en 9.1.0 dans noble, en universe, toutes deux à plus de 8 jours. Elles ont
  `fmt/args.h`, que le test de `cmake/libfmt.cmake` demande (**supposé** jusqu'au configure).
- **Paquets** :
  - le shlibs devient `libmariadb 3 zimbra-mariadb-lib (>= VERSION-ITERATION)` ;
  - zimbra-mariadb-lib livre `libmariadb.so.3*` et `lib/plugin`, les greffons clients ;
  - zimbra-mariadb-dev livre les en-têtes, `mysql_config`, `mariadb_config` et les liens `libmysqlclient.so`.
- Le passage des binaires liés à la 10.1 se règle par `Breaks` ou par un lien de compatibilité : c'est le point 2.

### postfix (n° 73) : reconstruite

- Le Makefile perd `postfix_mysqlclient_lib`, qui réécrivait `libmariadb.so.3` en `libmysqlclient.so*` (reprise de
  bd9905d).
- La série perd `mariadb-10.1-escape-string.patch`.
- Tous les démons lient la bibliothèque cliente (`-DHAS_MYSQL`). Leur `NEEDED` devient `libmariadb.so.3`, et
  `dh_shlibdeps` en tire la dépendance sur zimbra-mariadb-lib.

### perl-dbd-mysql (n° 179) : reconstruite, et à monter en 4.055

- La 4.050 se construit contre Connector/C 3 : Debian 12 la construit ainsi (`4.050-5`, `default-libmysqlclient-dev`,
  qui est celle de MariaDB).
- La branche 4.05x reste publiée pour MariaDB :
  - la 4.054 (2025-08-03) corrige la construction avec MariaDB (`mysql_real_escape_string_quote`) ;
  - la 4.055 (2026-02-23) corrige un contrôle de version TLS avec Connector/C.
- La 5.x ne vise que MySQL 8 (Changes de la 5.001 : « Only support MySQL 8.x »). Elle est exclue.
- Recommandation : la 4.055, vérifiée comme les autres modules de la famille 4 (`CHECKSUMS` signé par PAUSE, MetaCPAN).

### Ce qui ne bouge pas

- perl-innotop est du Perl pur.
- Les paquets d'ensemble ne posent que des minimums : zimbra-core-components (`zimbra-mariadb-lib (>= 10.1.25…)`) et
  zimbra-mta-components (`zimbra-mariadb (>= 10.1.25…)`).
- Le client JDBC (mariadb-java-client 2.4.3, dans zm-mailbox) parle le même protocole. À essayer sur la VM.

## Côté Zimbra

### zm-core-utils

- `zmmyinit` et `zmantispamdbinit` : `mysql_install_db` reçoit `--auth-root-authentication-method=normal`. Le
  `DROP USER ''@…` de `zmmyinit` échoue sans conséquence : la 11.4 ne crée plus de comptes anonymes. On peut le garder
  pour la 10.1, ou le retirer.
- `zmresetmysqlpassword` : sous `--skip-grant-tables`, `FLUSH PRIVILEGES`, puis `ALTER USER … IDENTIFIED BY` ou
  `SET PASSWORD FOR`, à la place des deux `UPDATE user` (**supposé**, d'après la documentation de MariaDB ; à
  essayer). Le reste de notre patch 0003, le mot de passe sur l'entrée standard, ne change pas.
- `zmmycnf` et `zmantispammycnf` écrivent `sql_mode = NO_ENGINE_SUBSTITUTION,NO_AUTO_CREATE_USER`, le défaut de la
  10.1 : voir le point 3.
- `mysql.server` et `antispam-mysql.server` ne changent pas. `mysqld_safe` et `--ledir` mènent à `mariadbd`.

### zm-build

- `zmupgrade.pm` : une étape de `%updateMysql`, pour les serveurs qui viennent de la 10.1. Elle écrit `sql_mode` dans
  `my.cnf`, et neutralise les options supprimées qu'un administrateur aurait ajoutées (liste dans l'inventaire).
- Patch 0006 :
  - `markMysqlUpgraded` écrit le fichier que lit le `mysql_upgrade` installé, c'est-à-dire `mariadb_upgrade_info` dès la
    11 ;
  - `doMysqlUpgrade` garde son contrôle du code retour et son attente du serveur.

### Notre installeur

- `mysql_info_file` prend `mariadb_upgrade_info` s'il existe, sinon `mysql_upgrade_info`. Le contrôle de
  `prepare-upgrade` compare toujours la version du fichier à celle du serveur installé.
- `prepare-upgrade`, quand l'archive change la version majeure de MariaDB :
  - un arrêt lent (`SET GLOBAL innodb_fast_shutdown=0`) avant `zmcontrol stop` ;
  - selon le point 7, une copie de `db/data`, avec le contrôle de place qui va avec.
- `docs/installeur.md` (« MariaDB et `mysql_upgrade` ») et l'essai `installeur/essais/mise-a-jour-conteneur.sh` sont mis
  à jour en conséquence.

## La migration des données

L'inventaire décrit le passage : l'ancien `mysql.user` relu tant que `global_priv` manque, puis la conversion par
`mariadb-upgrade`. S'y ajoute un point : `mariadb-upgrade` vérifie toutes les tables (`mysqlcheck --check-upgrade`),
y compris celles de chaque base `mboxgroup*`. Sa durée est à mesurer sur une copie de serveur chargé.
Aucune page de MariaDB ne traite le saut de la 10.1 à la 11.4 en particulier : l'essai 5 ci-dessous le couvre avant la
VM.

## Étapes et essais

1. **Image** : `libfmt-dev` dans `DEPENDANCES` de `Containerfile.tiers`, une image neuve, et `releve.py` contre elle.
2. **Recette mariadb**, construite dans les deux suites. On contrôle :
   - pas de lien non déclaré ;
   - les `NEEDED` : `libmariadb.so.3`, la `libssl.so.3` de zimbra-openssl, `libpcre2-8.so.0`, et plus de
     `libmysqlclient.so.18` ;
   - les `DW_AT_producer` ;
   - aucun fichier de DuckDB, RocksDB ou ColumnStore dans les paquets.
3. **postfix et perl-dbd-mysql**, reconstruites. Dans un conteneur :
   - `postconf -m` cite `mysql` ;
   - `DBD::mysql` se connecte à un serveur lancé sur place ;
   - `ldd -r` est propre.
4. **Installation neuve, en conteneur** :
   - la suite de `zmmyinit` ;
   - le schéma de zm-db-conf (`db.sql`, `create_database.sql`) ;
   - `CREATE PROCEDURE`, et `@@sql_mode` ;
   - les mots de passe par `zmmypasswd` et par le nouveau `zmresetmysqlpassword`.
5. **Migration, en conteneur** :
   - un répertoire de données fait par notre 10.1.25, avec le schéma de Zimbra et des lignes, puis un arrêt lent ;
   - les paquets 11.4 à la place, et `mariadb-upgrade` avec le mot de passe dans un fichier d'options, comme 0006.

   On contrôle :
   - `mysql.global_priv` existe, et root et zimbra entrent avec leurs anciens mots de passe ;
   - les comptes de lignes sont les mêmes, et `CHECK TABLE` est propre ;
   - `mariadb_upgrade_info` est écrit, `mysql_upgrade_info` a disparu, et un second passage répond « already upgraded ».

   Le retour arrière est essayé aussi : la copie remise en place, la 10.1 redémarre.
6. **Patchs** de zm-core-utils, de zm-build et de l'installeur, avec leurs essais :
   - `mise-a-jour-conteneur.sh` ;
   - `outils/zm-build/essais/mysql-upgrade-conteneur.sh`, adapté au nouveau nom de fichier.
7. **VM d'essai**. Mise à jour depuis la GA en cours, en 24.04 et en 22.04, puis :
   - mailboxd par JDBC : connexion, envoi, recherche ;
   - `zmdbintegrityreport`, `zmmysqlstatus` et `zmstat-mysql`.

Les numéros de patch se prennent au moment du travail. Rien de ce chantier n'entre dans le lot 15.

## Décisions

1. **11.4.13**, ou la 10.11.19 en repli. L'inventaire recommande la 11.4 : la 10.11 finit le 2028-02-16, et le travail
   est le même à deux lignes près.
2. **Les binaires liés à la 10.1 pendant la mise à jour.**
   - Recommandé : `Breaks: zimbra-postfix (<< …), zimbra-perl-dbd-mysql (<< …)` sur zimbra-mariadb-lib. apt installe
     alors les trois ensemble, et il n'y a rien à entretenir.
   - L'autre voie : un lien `libmysqlclient.so.18` vers `libmariadb.so.3`. Les versions de symboles le permettent
     (**supposé** ; à essayer avec l'ancien postfix).
3. **Le mode SQL.** Recommandé : garder le mode de la 10.1. Zimbra ne fixe aucun `sql_mode` sur ses connexions, et le
   mode strict refuserait ce que la 10.1 tronquait. Le mode strict s'essaiera à part.
4. **DBD-mysql 4.055**, dans ce chantier.
5. **La compilation.**
   - La LTO suit le `debian/rules` de MariaDB, donc activée.
   - `-fno-lifetime-dse` n'est pas repris en 11.4 : la recette suit la construction de MariaDB.
6. **mariabackup** (`WITH_MARIABACKUP`, actif par défaut). Rien ne l'appelle dans zm-core-utils, zm-db-conf ni
   zm-build. Le couper fait un outil de moins à suivre ; le garder laisse à l'exploitant une sauvegarde à chaud.
7. **Le retour arrière** : l'instantané de la VM, que `prepare-upgrade` suppose déjà, ou en plus une copie de `db/data`
   faite par l'installeur. La copie coûte la taille de la base, en place et en temps d'arrêt.
