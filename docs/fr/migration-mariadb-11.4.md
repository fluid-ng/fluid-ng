# Migration de MariaDB 10.1 vers 11.4

La GA.10 tourne sur `zimbra-mariadb` 10.1.25. La v1 apporte la 11.4.13 (voir [mariadb-11.4.md](../mariadb-11.4.md)).
Sur un nœud de boîtes, la base change donc de version majeure. Cela se fait en place, dans la fenêtre de la mise à
jour : `fluid-ng-installer upgrade` ne s'y lance pas tant que la première partie de ce document n'est pas faite.

Les scripts sont dans [`outils/mariadb/`](../../outils/mariadb/) :
- `migration-11.4.sh`, la commande, en root sur le nœud ;
- `mdb-commun.sh`, ses fonctions.

**Ce qui est prouvé, et ce qui reste à prouver.** Le chemin direct tient avec nos paquets. Une 10.1.25 est
arrêtée lentement, puis la 11.4.13 de la v1 démarre sur ses fichiers, convertit le journal de reprise, et
`mariadb-upgrade` finit sans erreur, avec les mêmes lignes et les mêmes sommes. L'essai en conteneur de ces scripts
(« L'essai », plus bas) le rejoue sur des données d'essai, avec `check`, `before`, `after`, `abandon` et `cleanup`,
le contrôle de la marque par l'installeur, et les fonctions de `zmupgrade` qui démarrent la 11.4 et lancent
`mariadb-upgrade`, prises telles quelles. **Sur une machine entière**, en 22.04 : la copie d'un serveur zcsplus est
passée deux fois de la 10.1.25 à la 11.4.13 jusqu'à `reopen` (2026-11-24, les commandes une par une ; 2026-11-25, par
`full-upgrade`), avec tous les paquets, et le retour à l'instantané d'avant la mise à jour y a été joué entre les deux.
Le 2026-11-25, un serveur en service y est passé par `full-upgrade` (durées : [installeur.md](installeur.md)). **Reste à
prouver** : la 24.04. La durée, elle, se mesure sur une copie avant toute fenêtre (« Avant le jour J »).

## Le périmètre

- **Un nœud de boîtes** (`zimbra-store`) en GA.10, avec sa base 10.1.25, mis à jour vers la v1. Sur plusieurs nœuds,
  chacun a sa base : on migre nœud par nœud, dans la fenêtre de chacun. Un nœud sans `zimbra-store` n'a pas de base,
  et ce document ne le concerne pas.
- **Hors champ** :
  - la base MariaDB de l'antispam (`antispam_mysql_enabled`) : `check` et `before` s'arrêtent si elle est active ;
  - le passage en `utf8mb4` ;
  - les paliers (10.6 d'abord) et le chemin logique (dump puis recharge dans une 11.4 neuve). Aucun paquet 10.6
    n'est livré. Si le chemin direct échoue sur la copie d'essai, on ne fait pas la fenêtre, et on le signale.

## Le principe : une seule fenêtre

La v1 pose en une seule transaction apt `zimbra-mariadb` 11.4 et sa bibliothèque `libmariadb.so.3`, mais aussi les
paquets construits contre elle (Postfix, DBD::mysql), qui dépendent à leur tour d'autres paquets de la v1. Une GA
garde une seule version de chaque paquet : on ne peut donc pas monter MariaDB seule, puis rouvrir la GA.10 dessus. La
migration se coupe en deux parties, autour d'`upgrade` :

- **`before`**, après `prepare-upgrade` et l'instantané. Il démarre la 10.1 seule, fait les relevés et les dumps,
  écrit dans `my.cnf` les deux réglages de la 10.1 que la 11.4 n'a pas par défaut, puis arrête la 10.1 **lentement**.
  Il prend ensuite une copie froide vérifiée du répertoire des données, et pose enfin **la marque**. Il n'installe
  rien, et ne redémarre pas Zimbra. Il refuse si un démon de Zimbra tourne encore (`prepare-upgrade` d'abord) ; ce
  contrôle attend sur une fenêtre bornée, pour ne pas prendre le `java` de quelques secondes d'un travail de la
  crontab de zimbra (`zmstatuslog`) pour un redémarrage.
- **`upgrade`** exige la marque, puis `install.sh` pose toute la v1. `zmupgrade` démarre la 11.4 sur les fichiers de
  la 10.1, lance `mariadb-upgrade` en zimbra (zm-build 0006), puis redémarre Zimbra. L'accès reste fermé.
- **`after`** vérifie la base sur la 11.4 et compare ses relevés à ceux de `before`. Si tout passe, il efface la
  marque. Vient ensuite **`reopen`, le point sans retour.**

| # | Commande | Zimbra | Si cela échoue, ou pour revenir |
|---|---|---|---|
| 0 | `migration-11.4.sh check`, les jours d'avant | en marche | rien à défaire |
| 1 | `fluid-ng-installer prepare-upgrade <réponses>` | arrêté, accès fermé | `fluid-ng-installer reopen` |
| 2 | **instantané de la machine** | arrêté | — |
| 3 | `migration-11.4.sh before` | arrêté ; la 10.1 démarre seule, puis s'arrête lentement | `migration-11.4.sh abandon`, puis `reopen` |
| 4 | `fluid-ng-installer upgrade <réponses>` | v1 posée, 11.4 mise à niveau, Zimbra redémarré, accès fermé | l'instantané |
| 5 | `migration-11.4.sh after` | arrêté le temps des vérifications, puis redémarré ; accès fermé | l'instantané |
| 6 | `fluid-ng-installer reopen <réponses>` : **point sans retour** | ouvert | l'instantané, avec des pertes (« Retour arrière ») |
| 7 | `migration-11.4.sh cleanup`, quelques jours après | en marche | — |

`fluid-ng-installer full-upgrade` joue les lignes 1, 3, 4 et 5 dans cet ordre, en une commande, avec l'instantané pris
avant elle, machine éteinte ([installeur.md](installeur.md), « Une seule commande : `full-upgrade` »). Le tableau vaut
quand on les tape une par une, ce qu'il faut si `MDB_WORK` n'est pas celui par défaut.

**Pas de redémarrage de la machine entre `before` et `upgrade`.** Au démarrage de la machine, Zimbra repart, avec la
10.1 : les fichiers changent, et la marque ne vaut plus. Si cela arrive : `zmcontrol stop` en zimbra, puis
`abandon`, `cleanup --force` et `before` de nouveau.

## Avant le jour J

1. **La copie d'essai.** La migration se joue d'abord sur un clone du nœud, jusqu'à `after` compris. On y relève les
   durées : l'arrêt lent et la copie dans `before`, puis `install.sh` et `mariadb-upgrade` dans `upgrade`. Pendant
   `mariadb-upgrade`, la borne de 90 minutes d'`install.sh` est suspendue ; la sienne est `MARIADB_UPGRADE_MAX_MIN`,
   720 minutes par défaut, et rien n'est arrêté à aucune des deux (docs/installeur.md, « `install.sh` surveillé »
   et « MariaDB d'une version majeure à l'autre »). On la règle à au moins trois fois la durée mesurée sur le
   clone. La durée dépend surtout du nombre de tables, donc du nombre de groupes de boîtes. Sur le clone, on joue
   aussi le retour par l'instantané.
2. **`check`** sur le nœud, Zimbra en marche. Il ne change rien, et dit :
   - les versions, et les fichiers d'état du répertoire des données ;
   - la place : il faut **2 × le répertoire des données + 1 Gio** dans le répertoire de travail, pour la copie
     froide et les dumps. Par défaut, c'est `/var/tmp/migration-mariadb-11.4` ; `MDB_WORK=<répertoire>` le met
     ailleurs, sur un autre disque par exemple ;
   - les options de `my.cnf` que `zmmycnf` n'écrit pas, dans les sections que lit le serveur (`[mysqld]`,
     `[server]`, `[mariadb]` et leurs variantes à numéro de version), et toute ligne `!include`.
     `zmmycnf` n'écrit que des options que la 11.4 accepte. Une autre option, ajoutée à la main, peut l'empêcher
     de démarrer (« unknown variable »). Chacune est à vérifier contre la 11.4 avant la fenêtre ;
   - `sql_mode`, si un administrateur l'a changé ;
   - une marque, une copie ou une copie de `my.cnf` restées d'un passage précédent.
3. **L'instantané** doit couvrir le disque du répertoire des données et celui de `/opt/zimbra`. La copie froide est
   prise **après** l'instantané. Revenir à l'instantané l'efface donc, si elle est sur un disque qu'il couvre.

## Le déroulé

```sh
# 0. Les jours d'avant, Zimbra en marche :
outils/mariadb/migration-11.4.sh check
# 1. Le jour J, dans tmux ou screen :
installeur/fluid-ng-installer prepare-upgrade /root/fluid-ng.conf
#    Il dit : « MariaDB change de version majeure (10.1.25 → 11.4.13-…) : prenez maintenant l'instantané de la
#    machine, puis jouez la première partie de la migration […], sans redémarrer »
# 2. L'instantané de la machine.
# 3.
outils/mariadb/migration-11.4.sh before          # finit par « ok before : … lancez maintenant … upgrade … »
# 4. Sans redémarrer la machine :
installeur/fluid-ng-installer upgrade /root/fluid-ng.conf
# 5.
outils/mariadb/migration-11.4.sh after           # finit par « ok after : … » ; lire chaque ALERTE
# Les essais depuis ADMIN_NETWORKS, puis la décision :
# 6.
installeur/fluid-ng-installer reopen /root/fluid-ng.conf
# 7. Quelques jours plus tard :
outils/mariadb/migration-11.4.sh cleanup
```

Chaque commande, sauf `check` et `status`, écrit son journal dans le répertoire de travail : `<commande>.log`.
Elle écrit aussi son verdict en une ligne, dans `<commande>.fin`. `status` dit à tout moment où en est le nœud :
les versions, les fichiers d'état, la marque et les derniers verdicts.

### `before`

Il refuse, sans rien changer, si l'une de ces conditions n'est pas remplie :
- `zimbra-mariadb` 10 est installé ;
- Zimbra est arrêté ;
- `mysql_upgrade_info` est là, et `mariadb_upgrade_info` absent. `prepare-upgrade` écrit `mysql_upgrade_info` s'il
  manque ;
- il n'y a ni marque, ni copie froide, ni `my.cnf.pre-mariadb-11.4`, ni serveur MariaDB en marche ;
- l'antispam n'a pas de base active ;
- la place suffit.

Puis, dans l'ordre :

1. **La 10.1 seule**, par `mysql.server start` en zimbra, comme Zimbra la démarre. Une reprise après incident dans
   le journal arrête tout : l'arrêt d'avant n'était pas propre.
2. **Les relevés**, dans le répertoire de travail. Ce sont des noms et des nombres, sans aucune donnée :
   - les variables : `sql_mode`, jeu de caractères, collation, `explicit_defaults_for_timestamp`,
     `lower_case_table_names`, moteur par défaut ;
   - les bases et les tables ;
   - le nombre exact de lignes de chaque table ;
   - le nombre d'éléments par boîte et par type ;
   - les comptes de la base ;
   - une **empreinte de chaque table**. C'est le nombre de lignes, et la somme d'un condensé de 60 bits de chaque
     ligne : toutes les colonnes en hexadécimal, les `TIMESTAMP` lus en UTC. Elle est calculée par le serveur, et ne
     dépend ni de sa version, ni de l'ordre des lignes, ni de l'outil de dump.
3. **Les dumps** : chaque base applicative, puis le schéma `mysql` et les droits de chaque compte. Les droits
   contiennent les empreintes des mots de passe : ils sont rangés dans `secret/`, en 0700. Ils ne servent qu'en
   dernier recours.
4. **`my.cnf`.** La 11.4 a d'autres défauts que la 10.1 :
   - son `sql_mode` ajoute `STRICT_TRANS_TABLES` et `ERROR_FOR_DIVISION_BY_ZERO` ;
   - son `explicit_defaults_for_timestamp` passe de 0 à 1.

   `before` lit le `sql_mode` de la 10.1 et l'écrit dans la section `[mysqld]`, avec
   `explicit_defaults_for_timestamp = 0`, par `zminiutil` en zimbra. Sur un `my.cnf` venu de `zmmycnf`, la valeur
   lue est `NO_AUTO_CREATE_USER,NO_ENGINE_SUBSTITUTION`, celle que `zmmycnf` écrit pour les installations neuves.
   Une autre valeur veut dire qu'un administrateur l'a changée : `before` garde la sienne, et le dit en ALERTE.
   L'original est gardé dans `my.cnf.pre-mariadb-11.4`.
5. **L'arrêt lent** : `SET GLOBAL innodb_fast_shutdown = 0`, relu, puis `mysqladmin shutdown`. `before` attend
   ensuite la fin du processus, sans borne, avec une ligne par minute. Un arrêt lent fusionne le tampon des
   changements et purge les journaux d'annulation. La 11.4 repart ainsi de fichiers qui ne demandent pas de
   reprise. `mysql.server stop` n'est pas utilisé ici : il rend la main au bout de `zimbra_mysql_shutdown_timeout`
   × 2 secondes (deux minutes par défaut), que le serveur se soit arrêté ou non. Le journal de l'arrêt ne doit
   avoir aucun `[ERROR]`, et finir par « Shutdown completed; log sequence number » puis « Shutdown complete ».
6. **La copie froide** : `cp -a` du répertoire des données vers `copie-10.1`, dans le répertoire de travail. Le
   manifeste de la copie (le sha256 de chaque fichier, trié par chemin) doit égaler celui du répertoire. Un lien
   symbolique dans le répertoire des données arrête `before` avant la copie : `cp -a` copierait le lien, et non ce
   qu'il désigne.
7. **La marque**, écrite en dernier (« La marque », plus bas).

### `upgrade`

C'est la commande de l'installeur (docs/installeur.md, « Mise à jour d'une installation »). Pour MariaDB :
- `prepare-upgrade` a noté le saut de version dans `etat` (`MDB=<tables> → <cible>`) ;
- `upgrade` vérifie la marque **avant tout changement**. Sans marque valide, il refuse, et l'état reste
  `prepare` ;
- `install.sh` pose les paquets de la v1, puis `zmsetup` lance `zmupgrade`. Celui-ci démarre la 11.4 et lance
  `mariadb-upgrade` en zimbra, avec le mot de passe root dans un fichier d'options lisible par zimbra seul
  (zm-build 0006). Un échec arrête la mise à jour, et le retour est l'instantané.

### `after`

Sur la 11.4, les clients sont appelés sous leur nom MariaDB (`mariadb`, `mariadb-dump`, `mariadb-check`,
`mariadb-admin`, `mariadb-upgrade`) : les anciens noms marchent encore, mais la 11.4 les dit dépréciés à chaque appel.

1. **L'état des tables** : `mariadb_upgrade_info` doit exister, à la version du paquet. S'il n'appartient pas à
   zimbra, c'est une ALERTE : le prochain `mariadb-upgrade`, lancé en zimbra, ne pourrait pas le réécrire.
2. **Le journal de MariaDB depuis la fin de `before`** :
   - une ligne « unknown variable » ou « unknown option » est un ÉCHEC ;
   - une reprise après incident aussi ;
   - les `[ERROR]` du premier démarrage sont listés. Ceux du paragraphe suivant sont attendus.
3. **MariaDB seule** : `zmcontrol stop`, puis `mysql.server start`. Ce démarrage doit se faire sans aucun `[ERROR]`.
4. **Les vérifications** :
   - `mariadb-check --all-databases --check`, sans erreur ni avertissement ;
   - un second `mariadb-upgrade`, en zimbra, qui doit répondre « already upgraded » ;
   - `mysql.user` est une vue sur `mysql.global_priv` ;
   - le compte de Zimbra entre avec le mot de passe du `localconfig`.
5. **Les relevés comparés à ceux de `before`.**
   - **ÉCHEC** si : une base ou une table manque ou est en trop ; un compte de la base a disparu ; `sql_mode` ou
     `lower_case_table_names` ont changé ; `explicit_defaults_for_timestamp` n'est pas 0.
   - **ALERTE**, à lire : des nombres de lignes, des éléments par boîte ou des empreintes différents ; un compte en
     plus autre que `mariadb.sys@localhost` ; un jeu de caractères, une collation ou un moteur par défaut changés ;
     une unité systemd en échec qui ne l'était pas avant (`failed-*.txt`, à lire avec `systemctl status <unité>`,
     rien sans systemd).
     Zimbra a tourné entre les deux relevés, puisqu'`upgrade` le redémarre : ses propres écritures, la purge par
     exemple, changent quelques lignes sans que la migration y soit pour rien. Avant de rouvrir, comparer les
     lignes signalées aux fichiers `*-avant.txt` et `*-apres.txt`.
6. **Zimbra redémarré** par `zmcontrol start`, et tous ses services en marche. Puis, 30 secondes plus tard, les
   erreurs SQL de `mailbox.log` depuis ce démarrage (ALERTE).
7. Sans ÉCHEC, **la marque est effacée**, et `after` finit par `ok after`. Avec un ÉCHEC, on ne rouvre pas : le
   retour est l'instantané. La marque reste, et `fluid-ng-installer reopen` refuse tant qu'elle est là.

### Ce que le journal de MariaDB montre, et qui est attendu

Au premier démarrage de la 11.4 sur les fichiers de la 10.1, avant `mariadb-upgrade`, les tables système sont encore
celles de la 10.1. Le journal le dit :
- `[ERROR] Incorrect definition of table mysql.event` (deux lignes), puis `Event Scheduler: … Disabling the Event
  Scheduler` ;
- `[ERROR] … Unexpected length of mysql.innodb_table_stats.table_name` ;
- `[Warning] … Fetch of persistent statistics requested for table mysql.gtid_slave_pos …`, sur la même table de
  statistiques ;
- `[Warning] InnoDB: Cannot change innodb_undo_tablespaces=3 because previous shutdown was not with
  innodb_fast_shutdown=0`. Ce message vient même après l'arrêt lent de `before`, que le journal de la 10.1 prouve
  (« Shutdown completed; log sequence number » sans `[ERROR]`) : il ne dit rien de cet arrêt. Les journaux
  d'annulation restent dans `ibdata1`, comme en 10.1, sans effet sur les données ;
- `InnoDB: Upgrading redo log` : la conversion du journal de reprise.

`mariadb-upgrade` met ces tables à niveau. Au démarrage suivant, celui d'`after`, il n'y a plus aucun `[ERROR]`.
Sa sortie (`mysql_upgrade.out`, dans le répertoire temporaire de zimbra) dit aussi « The user specified as a
definer ('mariadb.sys'@'localhost') does not exist ». Les vues de `sys` sont vérifiées avant la création de ce
compte. Le compte existe à la fin, et `after` vérifie qu'il est là.

## La marque

`/opt/zimbra/db/mariadb-11.marque`, à root, en 0644. C'est un fichier, jamais un lien, et il est hors du répertoire
des données. `before` l'écrit en dernier, par un fichier temporaire du même répertoire puis `mv` : on ne la lit
jamais à moitié écrite. Elle ne contient aucun secret :

```
MDB_FORMAT=1
MDB_TABLES=10.1.25-MariaDB
MDB_DATADIR=/opt/zimbra/db/data
MDB_COPIE=/var/tmp/migration-mariadb-11.4/copie-10.1
MDB_MANIFESTE=<sha256 du manifeste de la copie froide>
MDB_ARRET_LENT=<fin de l'arrêt lent, en UTC>
```

Elle est valide si :
- c'est un fichier à root, pas un lien, et sa première ligne est exactement `MDB_FORMAT=1` ;
- `MDB_DATADIR` est le répertoire des données du `localconfig` ;
- `MDB_TABLES` égale le fichier d'état de ce répertoire ;
- aucun `mysqld` ni `mariadbd` ne tourne ;
- rien dans le répertoire des données n'est plus récent qu'elle ;
- la copie `MDB_COPIE` existe ;
- pour `upgrade` seul : elle est plus récente que la fermeture de l'accès par `prepare-upgrade`.

Le `preinst` de `zimbra-mariadb` 11.4 lit la même marque, en second verrou, pour un `apt-get` qui poserait la 11.4
hors de l'installeur : sans marque valide, il refuse.

Le manifeste n'est pas recalculé à chaque contrôle : il est écrit dans la marque pour la retrouver. `/opt/zimbra/db`
appartient à zimbra : zimbra peut effacer la marque, mais pas en faire une qui soit à root. `after` l'efface une fois
ses contrôles passés, et `abandon` aussi.

## Retour arrière

| Quand | Retour | Ce qui est perdu |
|---|---|---|
| **Avant `upgrade`** | `migration-11.4.sh abandon` remet `my.cnf` et efface la marque. Il arrête aussi la 10.1, si `before` s'est arrêté en route en la laissant démarrée. Ensuite `fluid-ng-installer reopen` : la GA.10 repart sur la 10.1 | rien |
| **Pendant ou après `upgrade`, avant `reopen`** | **l'instantané** | rien : l'accès était fermé, et le courrier entrant attend chez les expéditeurs |
| **Après `reopen`** | l'instantané, si la 11.4 est inutilisable ; sinon, on corrige en avant | tout ce qui a été écrit depuis la réouverture (plus bas) |

**La copie froide, repli pour la base seule.** Elle sert si l'instantané manque, ou si l'on veut rejouer la mise à
niveau de la base seule. Ce sont les fichiers de la 10.1 juste après l'arrêt lent. Pour la remettre en place (avec
`MDB_WORK`, son répertoire à la place de `/var/tmp/migration-mariadb-11.4`) :

```sh
su - zimbra -c 'zmcontrol stop'          # puis vérifier qu'aucun mysqld ni mariadbd ne tourne
mv /opt/zimbra/db/data /opt/zimbra/db/data.echec-$(date +%Y%m%d-%H%M)
cp -a /var/tmp/migration-mariadb-11.4/copie-10.1 /opt/zimbra/db/data
(cd /opt/zimbra/db/data && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum) \
  | cmp - /var/tmp/migration-mariadb-11.4/manifeste-copie.txt && echo "copie remise, manifeste identique"
```

Ce sont des fichiers de la 10.1 :
- la 11.4 installée peut les reprendre comme `upgrade` l'a fait : `mysql.server start`, puis `mariadb-upgrade` en
  zimbra ;
- une 10.1 ne les relit qu'avec les paquets de la GA.10, que seul l'instantané remet.

**Après `reopen`**, revenir à l'instantané perd :
- les mails reçus et les changements des utilisateurs depuis la réouverture ;
- la cohérence entre le store et la base : les blobs de ces éléments restent dans le store, sans ligne en base ;
- la justesse de l'index : il connaît des éléments qui n'existent plus, et les boîtes touchées sont à réindexer
  (`zmprov rim <compte> start`) ;
- l'état de synchronisation des clients (EAS, IMAP) : il recule, et les clients doivent se resynchroniser ;
- la cohérence du redolog, qui contient des opérations au-delà de la base.

C'est pourquoi `reopen` est le point sans retour, et `after` vient avant lui.

## `cleanup`

Quelques jours après `reopen`, une fois le nœud jugé sain, `cleanup` efface :
- le répertoire de travail : la copie froide, les dumps, `secret/` et les relevés ;
- `my.cnf.pre-mariadb-11.4`.

Il exige que la 11 soit installée, que la marque soit effacée, et que `after` ait fini par `ok`. Après un
`abandon`, on le lance avec `cleanup --force`, et seulement si `my.cnf` a été remis.

## Les secrets

Aucun mot de passe n'est affiché ni passé en ligne de commande. `migration-11.4.sh` lit `mysql_root_password` et
`zimbra_mysql_password` dans le `localconfig`, puis les écrit dans des fichiers d'options en 0600 :
- dans `secret/`, à root ;
- pour le second `mariadb-upgrade` lancé en zimbra, dans `/opt/zimbra/data/tmp/migration-mariadb`, en 0700 à
  zimbra.

Ces fichiers sont effacés à la fin de chaque commande, même en cas d'échec. Les journaux ne reprennent aucune ligne
de sortie qui contienne « passw ».

## L'essai

```sh
ZM_CORE_UTILS=<zm-core-utils avec nos patchs> ZM_BUILD=<zm-build avec nos patchs> ZM_DB_CONF=<zm-db-conf> \
  outils/mariadb/essais/migration.sh <travail> <paquets 10.1> <paquets 11.4>
```

Dans un conteneur jetable, en root, sans réseau, il pose les paquets 10.1.25, fait un nœud réduit à MariaDB
(`localconfig`, `mysql.server`, `zmcontrol`), et remplit un répertoire de données d'essai : le schéma de
zm-db-conf, huit boîtes, des textes accentués. Puis il joue :
- `check`, et une option de `my.cnf` que `zmmycnf` n'écrit pas ;
- `before`, le contrôle de la marque par l'installeur (refus sans marque, passage avec, refus après un redémarrage
  de la 10.1), `abandon`, `cleanup` et `before` de nouveau ;
- les paquets 11.4 avec leurs dépendances, puis `startSql` et `doMysqlUpgrade` de `zmupgrade` ;
- `after`, et le contrôle de l'installeur, qui ne demande plus de marque ;
- `cleanup`.

Chaque contrôle sort en `CONFORME` ou en `ÉCART`. Sans `<paquets 11.4>`, il s'arrête avant `upgrade`.

## Sources

- [mariadb-11.4.md](../mariadb-11.4.md) : la recette du paquet 11.4, le `my.cnf` des installations neuves, zm-build
  0006.
- [installeur.md](installeur.md) : « Mise à jour d'une installation », « MariaDB et `mysql_upgrade` »,
  « Fermeture pendant la mise à jour », « Retour arrière », et « MariaDB d'une version majeure à l'autre », pour
  le refus d'`upgrade` sans la marque.
- MariaDB 10.1.25 et 11.4.13, sources : `client/mysql_upgrade.c` (les fichiers d'état), `sql/sys_vars.cc` (les
  défauts de `sql_mode` et d'`explicit_defaults_for_timestamp`).
- MariaDB, « Upgrading Between Major MariaDB Versions » (mariadb.com) : la mise à jour en place, puis
  `mariadb-upgrade`.
- zm-core-utils 10.1.21, avec nos patchs : `mysql.server`, `zmmycnf`, `zminiutil`, `zmmysqlcnf` (le fichier
  d'options des outils).
- zm-db-conf 10.1.21 : `db.sql` et `create_database.sql`, pour le répertoire de données de l'essai.
- L'essai en conteneur : [`outils/mariadb/essais/`](../../outils/mariadb/essais/).
