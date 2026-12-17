# Monter rrdtool : 1.2.30 vers 1.11.0

Étude du 2026-11-08, pour la décision du mainteneur. Rien n'est construit, aucun patch n'est écrit.

**Suite** : la voie 1 est retenue. Le patch de recette 0049 l'applique (lot 15, voir `fabrication.md`), et le P1 de
`essais/tiers.py` essaie les appels de Zimbra. L'essai de format a été joué dans un conteneur jammy, le 2026-11-09, et
donne 13 contrôles conformes :
- la 1.11.0 relit un fichier écrit par la 1.2.30, avec les mêmes résultats ;
- la 1.2.30 relit un fichier écrit par la 1.11.0 ;
- les deux écrivent le format `0003`.

rrdtool 1.2.30 date de 2009. Aucun avis connu ne l'atteint chez Zimbra, puisque personne n'appelle la partie
graphique (« Famille 5 » de l'inventaire des tiers). Mais il a dix-sept ans de retard, et il tire libart, que GNOME
ne publie plus.

**Sources** :
- l'archive de la 1.2.30 (`oss.oetiker.ch`, l'adresse de la recette) et les sources de la 1.11.0 au tag `v1.11.0` de
  `github.com/oetiker/rrdtool-1.x`, lues sans être construites ;
- la recette `thirdparty/rrdtool` de notre série ;
- zmlogger et zmrrdfetch (zm-core-utils 10.1.21), et `Zimbra/Mon/LoggerSchema.pm` (zm-build 10.1.21) ;
- les dépendances et les liens du dépôt 1010 (`dependances-tiers.md`) ;
- les Contents de jammy et de noble (instantané 20261101).

## En bref

- **La version** : 1.11.0, du 2026-08-07.
- **Le soname** : librrd.so.2 et librrd_th.so.2 font place à un seul librrd.so.8. Seuls les paquets de la recette le
  lient : aucune autre recette n'est à reconstruire.
- **Le graphique** : depuis la 1.3, rrdtool dessine avec cairo et pango, plus avec libart. Mais Zimbra n'appelle
  jamais `graph`. Construit sans (`--disable-rrd_graph`), rrdtool ne demande plus que glib. Dans tous les cas, libart,
  libpng et freetype n'ont plus de consommateur.
- **zmlogger et zmrrdfetch** : `create`, `update`, `info`, `fetch` et `error` gardent leurs arguments et leurs
  résultats, et `rra[N].pdp_per_row` existe toujours. Rien n'est à changer, ce que des essais devront confirmer.
- **Le format des RRD** : ce que crée zmlogger est au format `0003` dans les deux versions, et la 1.11.0 lit les
  anciens fichiers tels quels. Il n'y a pas de conversion à la mise à jour, et le retour arrière reste possible.
- **Le coût** : une recette changée (rrdtool), trois qui deviennent inutiles (libart, libpng, freetype), et aucune
  reconstruction ailleurs.

## La version

| Version | Date | Où |
|---|---|---|
| 1.2.30 | 2009 | la nôtre |
| 1.7.2 | 2019-05-27 | Debian bookworm et trixie. Ubuntu jammy et noble livrent `librrd.so.8.2.1`, de la même série |
| 1.8.0 | 2022-03-14 | |
| 1.9.0 | 2024-07-29 | Debian sid |
| 1.10.0 à 1.10.3 | 2026-05-19 au 2026-05-25 | |
| **1.11.0** | **2026-08-07** | la dernière |

On prend la 1.11.0 : c'est la dernière, elle a plus de huit jours, et les séries 1.10 et 1.11 corrigent surtout du
durcissement (gardes contre les débordements dans graph, xport, rrdcached et rrd_diff).
- Les notes de la 1.8 à la 1.11 n'annoncent aucune rupture dans ce que Zimbra appelle.
- La 1.9 ajoute le choix du verrou (`RRD_LOCKING`). Le défaut, `try`, est l'ancien comportement.
- L'archive n'est publiée que comme fichier attaché à la publication GitHub (`rrdtool-1.11.0.tar.gz`, 2 994 499
  octets), sans signature. Il faut épingler son SHA-256 dans `outils/miroir/fichiers.json`, comme les autres sources
  prises sur GitHub.

## Le soname

| | 1.2.30 | 1.11.0 |
|---|---|---|
| librrd | `-version-info 2:15:0`, soit `librrd.so.2` | `LIBVERS=11:0:3`, soit `librrd.so.8` (8.3.0) |
| librrd_th | `-version-info 2:13:0`, soit `librrd_th.so.2` | absent : librrd est sûr entre fils |

D'après le relevé du dépôt 1010, librrd n'a que deux consommateurs, tous deux de la même recette :
- les commandes de zimbra-rrdtool, qui dépend de zimbra-rrdtool-lib `(=)` ;
- `RRDs.so`, le module Perl, dans zimbra-rrdtool-lib même.

Le shlibs passe à `librrd 8`, sans la ligne `librrd_th`. Le paquet garde son nom, comme le veut la façon de Zimbra.
La mise à jour remplace les deux paquets ensemble, à cause du `(=)`.

## Le graphique : cairo et pango à la place de libart

**En 1.2.30**, le graphique passe par libart, libpng et freetype : ce sont nos recettes zimbra-libart, zimbra-libpng
et zimbra-freetype. D'après le relevé, zimbra-rrdtool-lib est leur seul consommateur, et aucune autre recette ne les
demande à la construction.

**En 1.11.0**, le configure ne cherche certaines bibliothèques qu'avec le graphique activé :

| Bibliothèque | Version minimale | Quand |
|---|---|---|
| pangocairo | 1.28.4 | graphique seulement |
| gobject | 2.58.1 | graphique seulement |
| libpng | 1.4.8 | graphique seulement |
| glib-2.0 | 2.28.7 | toujours |
| libxml2 | 2.7.8 | `rrd_restore` seulement |

**Zimbra n'appelle jamais `graph`.** zmlogger appelle `create` et `update`, zmrrdfetch `info` et `fetch`. `rrdcgi`
est livré, et rien ne le sert.

**Voie 1, sans le graphique (recommandée)** :
- `--disable-rrd_graph` (qui coupe aussi rrdcgi), `--disable-rrd_restore` et `--disable-rrdcached`, ainsi que les
  documents, les exemples et les liaisons autres que Perl ;
- il ne reste qu'une dépendance, la glib d'Ubuntu (`libglib2.0-0`, `libglib2.0-0t64` en noble) ;
- **à vérifier à la construction** :
  - `RRDs.xs` protège `graph` et `graphv` par `HAVE_RRD_GRAPH`, mais pas `xport` ni `restore` ;
  - or librrd ne fournit alors ni l'un ni l'autre : `rrd_xport.c` n'est compilé qu'avec le graphique, et
    `rrd_restore.c` qu'avec restore ;
  - `RRDs.so` devrait se charger, puisque Perl lie les symboles au premier appel, et seuls `RRDs::xport` et
    `RRDs::restore` échoueraient. Zimbra n'appelle ni l'un ni l'autre ;
  - sinon, un court patch de `RRDs.xs` les protège de la même façon. La construction et les essais le diront.

**Voie 2, avec le graphique** :
- il faut, d'Ubuntu, cairo, pango et glib en `-dev` pour construire ;
- il faut aussi libxml2, la nôtre ou celle d'Ubuntu, si l'on garde restore ;
- sur chaque serveur, cela installe libcairo2, libpango-1.0-0 et libpangocairo-1.0-0, avec leurs dépendances
  (fontconfig, harfbuzz, pixman, bibliothèques clientes X11), pour une fonction que personne n'appelle.

**Une voie 3, écartée** : prendre le rrdtool d'Ubuntu.
- librrd8 est en main, mais le module Perl (`librrds-perl`) n'est qu'en universe, hors du suivi de sécurité ordinaire
  d'Ubuntu.
- Il tire aussi les dépendances du graphique, et la version n'est plus la nôtre.

## Ce que zmlogger et zmrrdfetch appellent

| Appel | Qui | Ce qui est passé | 1.11.0 |
|---|---|---|---|
| `RRDs::create` | zmlogger | `--start now --step 30`, un `DS:<nom>:<type>:<battement>:U:U` par colonne, quatre `RRA:AVERAGE:0.9999:…` | même syntaxe. Les types viennent de la table `rrd_column_type` : GAUGE, ABSOLUTE et COUNTER, et rien d'autre dans `LoggerSchema.pm` (35, 13 et 6 colonnes). Les noms de DS sont coupés à 19 caractères, la limite des deux versions |
| `RRDs::update` | zmlogger | `N:v1:v2…`, `U` pour une valeur absente | idem |
| `RRDs::info` | zmrrdfetch | lit `rra[N].pdp_per_row` pour connaître les résolutions | la clé existe toujours (`rrd_info.c`) |
| `RRDs::fetch` | zmrrdfetch | `--start`, `--end`, `--resolution`, `AVERAGE`, et rend `($debut, $pas, $noms, $donnees)` | idem |
| `RRDs::error` | les deux | | idem |

Rien n'est à changer dans zmlogger ni dans zmrrdfetch, ce que les essais devront confirmer.

Dans la recette, `--with-perl-options` passe aujourd'hui `LIBS='-LOZCL -lm -lpng -lz -lfreetype'`. En 1.11.0, le
`Makefile.PL` construit dans l'arbre lie lui-même `RRDs.so` à `-lrrd`. On garde `INSTALL_BASE` et `LIB`, et on retire
la liste `LIBS`.

## Le format des RRD existants

- **1.2.30** écrit le format `0003` (`RRD_VERSION` de `rrd_format.h`).
- **1.11.0** écrit `0003` par défaut (`rrd_create.c`). Il ne passe à `0004` que pour MHWPREDICT ou une fenêtre de
  lissage, et à `0005` que pour DCOUNTER ou DDERIVE. zmlogger n'en emploie aucun : ses nouveaux fichiers restent en
  `0003`.
- **1.11.0 lit** tout format jusqu'au `0005` (`rrd_open.c`). Il refuse seulement un fichier fait sur une autre
  architecture (le « float cookie »), ce qui n'est pas notre cas : c'est la même machine, en amd64.

D'où :
- **pas de conversion à la mise à jour** : les fichiers `<logger_data_directory>/rrds/*.rrd` sont relus tels quels ;
- **le retour arrière reste possible** : la 1.2.30 relit les fichiers en `0003` que la 1.11.0 aura créés ;
- un `dump` suivi d'un `restore` ne servirait qu'à changer d'architecture, et la voie 1 retire justement `restore`.

**À essayer avant de livrer** :
- un fichier créé et rempli par la 1.2.30, lu par la 1.11.0 (`info`, `fetch`) : même résultat ;
- l'inverse aussi.

## Le coût en recettes

| Recette | Ce qui change |
|---|---|
| rrdtool | un patch, dans `thirdparty/rrdtool/` et `versions.def`, côté Debian seulement (voir ci-dessous) |
| libart, libpng, freetype | plus de consommateur. Les retirer de `build-order` touche un fichier partagé, et c'est une décision à part. Tant qu'elles y restent, elles se construisent pour rien |
| les autres | rien. librrd n'a pas de consommateur hors de sa recette, et zimbra-core-components ne dépend que de zimbra-rrdtool |

Le patch de rrdtool :
- `RRDTOOL_VERSION` à 1.11.0, et la source épinglée ;
- `pkgadd_deb` et `Build-Depends` : glib d'Ubuntu, au lieu de zimbra-libart-dev, zimbra-libpng-dev et
  zimbra-freetype-dev ;
- les options du configure, et `--with-perl-options` sans `LIBS` ;
- les `.install` sans librrd_th, et le shlibs à `librrd 8`.

**Les essais** :
- construire dans l'image de la chaîne, en jammy et en noble ;
- `liens.py` ne doit relever aucun lien non déclaré ;
- sur une copie des données d'un hôte logger : zmlogger crée et met à jour à partir d'un extrait de
  `zimbra-stats.log`, puis zmrrdfetch rend les mêmes CSV avec la 1.2.30 et avec la 1.11.0, sur les mêmes fichiers.

## À décider

1. **Monter ou non.** Aucun avis n'est atteignable : c'est de l'entretien, et la sortie de libart.
2. **Sans le graphique** (voie 1, recommandée), ou avec cairo et pango (voie 2).
3. **Retirer libart, libpng et freetype** de `build-order`.
