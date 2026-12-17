# Migration de zcsplus vers Fluid-NG, sur place

Décision du 2026-11-07 : migrer d'une version zcsplus à Fluid-NG sans tout refaire. Une installation zcsplus
passe à Fluid-NG comme une mise à jour de GA, par l'installeur (`full-upgrade`, puis `reopen`), sans
réinstaller, sans déplacer ni convertir les boîtes. Une route d'upgrade dans le script d'install,
dédiée pour passer de zcsplus à Fluid-NG v1 ; elle est décrite au § 6. Le point de départ est la section « Migration
depuis zcsplus » de la feuille de route publiée sur le site.

Les deux restent en 10.1.21 : la migration ne change pas de version de Zimbra. Elle fait en revanche **quitter la
Network Edition**, car une installation zcsplus en contient une part. Pour chaque fonction Network utilisée, il faut
un remplacement prêt, ou l'accord de s'en passer.

Ce document dit ce qui est **établi** (lu dans les paquets ou les sources, le 2026-11-08) et ce qui est **supposé**.
Un premier tour a été joué le 2026-11-21 sur une copie isolée d'un serveur du parc, avec l'installeur de la GA 108 et
les étapes propres à zcsplus faites à la main ; la route écrite depuis dans l'installeur (§ 6) reste à essayer.

## 1. Ce que zcsplus installe

Sources du relevé :
- l'inventaire `dpkg-query` de deux serveurs zcsplus du parc, relevé le 2026-11-04 : un serveur A en 22.04 (243 paquets
  `zimbra-*`) et un serveur B en 24.04 (247) ;
- l'index du dépôt zcsplus `1010` du 2026-11-04 : 93 noms pour 22.04, 90 pour 24.04 ;
- les paquets zcsplus ouverts le 2026-11-08, empreintes vérifiées contre l'index ;
- l'analyse de `zimbra-patch`, faite à part, hors de ce dépôt.

Les paquets d'un serveur zcsplus ont trois origines :

| Origine | A (22.04) | B (24.04) | Contenu |
|---|---|---|---|
| L'archive d'installation de base : Zimbra Network 10.1.0, builds `GA.4655` (22.04) et `GA.4876` (24.04) | 15 | 16 | `zimbra-core`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-spell`, `-store`, `-apache` (`-dnscache` sur B), et en 10.1.0 : `zimbra-common-mbox-conf`, `-conf-rights`, `-db`, `-native-lib`, `zimbra-mbox-conf`, `zimbra-mbox-service`. Ces paquets ne viennent d'aucun dépôt |
| Le dépôt de Zimbra (`1010`, `87`, `1000`) | 193 | 196 | les paquets tiers : OpenSSL, OpenJDK, nginx, OpenLDAP, Postfix, MariaDB, Jetty… |
| Le dépôt zcsplus (`1010`) | 34 | 34 | voir le tableau suivant |

Les paquets zcsplus installés, avec les mêmes versions sur A et sur B sauf mention :

| Paquet | Version | Nature |
|---|---|---|
| `zimbra-common-core-jar` | 10.1.21.1789534393-1 | jars du cœur 10.1.21, construits par Synacor |
| `zimbra-common-core-libs` | 10.1.16.1767690030-1 | jars tiers |
| `zimbra-common-mbox-conf-attrs` | 10.1.21.1787920322-1 | attributs : `zimbra-attrs.xml` **identique** au nôtre |
| `zimbra-common-mbox-conf-msgs` | 10.1.21.1787920297-1 | messages |
| `zimbra-common-mbox-docs` | 10.1.16.1767683702-1 | documentation |
| `zimbra-mbox-war` | 10.1.14.1762779151-1 (A), 10.1.16.1767688871-1 (B) | application `service` |
| `zimbra-mbox-webclient-war` | 10.1.21.1789476131-1 | webmail Classic aux couleurs de zcsplus (logos, « ZCSPlus (FOSS) » sur l'écran d'accueil) |
| `zimbra-mbox-admin-console-war` | 10.1.21.1787915255-1 | console d'administration, idem |
| `zimbra-mbox-store-libs` | 10.1.21.1787927385-1 | jars tiers de la boîte |
| `zimbra-timezone-data` | 4.0.0.1787913329-1 | fuseaux horaires |
| `zimbra-patch` | 10.1.21.1789536217-2 | « Zimbra Network Patch » : scripts 10.1.21, jars et zimlets Network (analysé à part, hors de ce dépôt, car il contient du code Network) |
| `zimbra-ldap-patch`, `zimbra-mta-patch` | 10.1.21.1789536217-1 | scripts, et pour LDAP le schéma 10.1.21 avec `ldap_schema_upgrade.sh` |
| `zimbra-proxy-patch` | 10.1.21.1790049707-1 | gabarits nginx |
| `zimbra-onlyoffice-patch` | 10.1.21.1789536217-1, sur B seulement | scripts de Document Server |
| `zimbra-extension-mail-recall` | 1.0.0.1787122522-1 | extension **Network** (`com.zimbra.mailrecall.network`) |
| `zimbra-modern-ui`, `zimbra-modern-zimlets` | 4.50.0.1787912755-1 | interface moderne, propriétaire. `Replaces: zimbra-store` |
| `zimbra-zco` | 1952.1788165072-1 | connecteur Outlook, Network |
| `zimbra-zimlet-*` | 16 sur A, 15 sur B | zimlets de l'interface moderne : `additional-signature-setting`, `admin-mail-recall`, `calendar-subscription`, `classic-document-editor`, `classic-set-default-client`, `date`, `document-editor`, `email-templates`, `emptysubject`, `install-pwa`, `mail-recall`, `modern-welcometour`, `secure-mail`, `set-default-client`, `user-sessions-management`, et `slack` sur A |

Ne sont installés sur aucun des deux : `nalpdaemon` et `nalppgsql` (licence), `zcsplus-backuprestore`,
`zcsplus-ews`, `zcsplus-nextcloud`, `zimbra-lds-patch`.

**Ce que la base Network contient en plus de la FOSS.** Dans `zm-build`, `zimbra-store.sh` ne livre que dans son bloc
NETWORK les extensions `backup`, `zimbrasync` (ActiveSync), `twofactorauth`, `zimbrahsm` et `zm-doc-server-ext`
(édition de documents). `zimbra-patch` y ajoute S/MIME (`zm-smime-store`), SAML (`samlextn`, `tricipherextn`) et
13 zimlets Network : two_factor_auth, convertd, xmbxsearch, hsm, archive, license, ucconfig, click2call_cisco,
click2call_mitel, voiceprefs, smime_cert_admin, securemail, delegatedadmin. La liste des fichiers des paquets de
base 10.1.0 n'a pas été relevée, car leurs `.deb` ne sont dans aucun dépôt : on la lit sur la copie de la VM
(`dpkg -L zimbra-store`).

## 2. Ce que devient chaque paquet

| Ce qui est installé | Devient | Comment |
|---|---|---|
| Paquets de base 10.1.0 (`zimbra-core`, `-store`…) | les nôtres, même nom | `install.sh` de notre archive. dpkg retire les fichiers de l'ancienne version absents de la nouvelle, donc les extensions Network de `zimbra-store` |
| Paquets tiers de Zimbra | nos paquets tiers (`outils/paquets`) | `upgrade` monte ceux qui sont en retard sur notre dépôt ; ceux de Zimbra plus hauts que les nôtres sont gardés et tenus ([installeur.md](installeur.md), « Au-dessus de notre dépôt ») |
| `zimbra-common-core-libs`, `-docs`, `zimbra-mbox-war` | les nôtres | nos versions sont supérieures (GA.1 et GA.3) |
| `zimbra-common-core-jar`, `-conf-attrs`, `-conf-msgs` | les nôtres | supérieures dans la GA.1, datée à la construction ; **inférieures** dans la GA.3, datée au commit. Sur la GA 108, seuls `-conf-attrs` et `-conf-msgs` descendent encore (tour 1) : la route les accepte nommément, et `upgrade` les pose à la version de l'archive par `dpkg -i`, avant `install.sh` |
| `zimbra-mbox-webclient-war`, `-admin-console-war`, `zimbra-mbox-store-libs`, `zimbra-timezone-data` | les nôtres | **même version que chez zcsplus** : apt ne les remplace pas sans le suffixe de P1. Les deux WAR diffèrent pourtant des nôtres (250 et 44 fichiers : la marque zcsplus, et les JSP compilés à une autre date) |
| `zimbra-patch` | retiré | ses fichiers posés sur d'autres paquets (`zmsetup.pl`, `zmfixperms`, `zmcontrol`, `zmmailboxdctl`, `/etc/init.d/zimbra`, `jetty.xml.in`…) sont réécrits par les nôtres. Ceux qu'il a posés hors de tout paquet restent : la route met de côté ceux de `lib/ext-common`, les autres se lisent à la main (§ 6) |
| `zimbra-ldap-patch`, `-mta-patch`, `-proxy-patch`, `-onlyoffice-patch` | retirés | même mécanique. Les gabarits nginx et le schéma LDAP reviennent à ceux de nos paquets |
| `zimbra-extension-mail-recall` et les zimlets `mail-recall` | retirés | fonction Network, sans remplacement |
| `zimbra-modern-ui`, `zimbra-modern-zimlets`, `zimbra-zimlet-*` | retirés, zimlets retirées de LDAP | Classic FOSS, puis le front |
| `zimbra-zco` | retiré | Outlook en IMAP et CalDAV, ou par ActiveSync ; chantier Outlook de la feuille de route |
| `zimbra-onlyoffice` | le nôtre, retiré | déjà en place sur les deux serveurs (`zcsng4`, depuis le 2026-11-05), tenu (`hi`) sur la copie. Aucune source ne le porte plus ; l'édition de documents passe par `fluid-ng-office-ds`. Retiré dans la transaction de la route, seulement en `+zcsng` : `prepare-upgrade` laisse la tenue, `upgrade` la lève juste avant le retrait. Celui de zcsplus est l'un de ses modules (ligne suivante). `onlyoffice` sort des services du serveur ; son relais part avec lui ; sa base reste (§ 6) |
| `zimbra-erlang`, `zimbra-rabbitmq-server` | retirés avec lui | posés avec le `zimbra-onlyoffice` de zcsplus. Notre dépôt ne les porte plus depuis la GA 105 (packages 0081) : rien des nôtres ne s'en sert. Chacun n'est retiré que si aucun autre paquet installé n'en dépend (`Depends`, `Pre-Depends`) ; sinon, gardé tel quel, sans source, dit avec le paquet qui en dépend, et nommé dans « paquets sans source » |
| Les modules de zcsplus : les `zcsplus-*`, et son propre `zimbra-onlyoffice` | retirés après confirmation, ou refusés | seulement ceux dont l'installeur a lu les scripts de retrait, pour leur version. Tout autre arrête la route, avec ce qu'il faut faire à la main (§ 6, « Les modules de zcsplus ») |

Ce que deviennent les fonctions Network :

| Fonction | Après la migration | État |
|---|---|---|
| Double authentification | `fluid-ng-2fa` (Maldua) | paquet publié avec la v1 (décision du mainteneur du 2026-11-12). Formats d'enrôlement identiques, établis à la lecture, **survie non essayée** |
| ActiveSync | `fluid-ng-eas` | essayé sous vrai systemd sur une VM FOSS, **jamais sur un téléphone**. Les appareils se resynchronisent de zéro : leur état était celui de `zimbrasync`, l'accès reste réglé par `zimbraFeatureMobileSyncEnabled` |
| Édition de documents dans Classic (`zm-doc-server-ext`) | le module office du front | Classic perd le bouton Modifier |
| HSM | volumes secondaires toujours lus, plus aucun déplacement automatique | la notion de volume est FOSS ; à vérifier sur la copie avec `zmvolume -l` |
| Sauvegarde Network | instantanés des VM | décidé dans la feuille de route |
| S/MIME, SAML, rappel de message, administration déléguée, archivage et recherche légale, convertd, click2call, ZCO | rien | à relever installation par installation (§ 5) |

## 3. Prérequis côté Fluid-NG

**P1. Des versions qui passent devant.** La GA.1 a quatre paquets de version égale à celle de zcsplus, sur 22.04 comme
sur 24.04. Les versions des paquets `zimbra-mbox-*` et `zimbra-common-*` dérivent de la date du commit de leur dépôt :
même commit, même version, quel que soit le constructeur. apt ne remplace pas un paquet par un autre de même version,
et un épinglage n'y change rien. La règle à prendre dans la fabrication : **chaque paquet publié par Fluid-NG porte
`+zcsng<n>` à la fin de sa révision Debian** (`10.1.21.1789476131-1.u22+zcsng1`, `1.5.2-1zimbra8.7b1.22.04+zcsng1`).
Un suffixe en `+` passe devant la version sans suffixe. On évite l'époque (`1:`), qui ne s'enlève plus. Les paquets
`10.1.21.GA.<n>.UBUNTU..` passent déjà devant les `10.1.0.GA…` de la base.

Vérification sur une archive et l'inventaire d'un serveur :

```sh
python3 -I outils/migration/versions.py zcs-10.1.21_GA_<n>.UBUNTU22_64.<date>.tgz inventaire.txt
```

Attendu : « no blocker ». Sur la GA.1 et l'inventaire du serveur A, il rend les quatre « ÉGALE ».

Sur la GA.3 (2026-11-08 ; archive 24.04 `b4f53889…` contre l'inventaire du serveur B, archive 22.04 `3201d363…`
contre celui du serveur A), il rend **7 blocages, les mêmes sur les deux séries** :

| Cas | Paquet | zcsplus | GA.3 |
|---|---|---|---|
| ÉGALE | `zimbra-mbox-admin-console-war` | `10.1.21.1787915255-1` | même version |
| ÉGALE | `zimbra-mbox-store-libs` | `10.1.21.1787927385-1` | même version |
| ÉGALE | `zimbra-mbox-webclient-war` | `10.1.21.1789476131-1` | même version |
| ÉGALE | `zimbra-timezone-data` | `4.0.0.1787913329-1` | même version |
| DESCEND | `zimbra-common-core-jar` | `10.1.21.1789534393-1` | `10.1.21.1788340199-1` |
| DESCEND | `zimbra-common-mbox-conf-attrs` | `10.1.21.1787920322-1` | `10.1.21.1786017500-1` |
| DESCEND | `zimbra-common-mbox-conf-msgs` | `10.1.21.1787920297-1` | `10.1.21.1787056674-1` |

(révisions suivies de `.u22` ou `.u24`.) Les trois « DESCEND » sont nouveaux. La GA.1 datait ces paquets à l'heure de
sa construction, alors que la GA.3 les date par le commit, puisque nos séries s'appliquent avec
`--committer-date-is-author-date`. Or zcsplus a construit des commits postérieurs. Le suffixe règle les « ÉGALE »,
mais pas les « DESCEND » : **l'épinglage de P2 est donc indispensable**, et pas seulement une protection. Pour la
même raison, une installation de notre GA.1 ne monte pas seule vers la GA.3.

Règle écrite dans la fabrication le 2026-11-08 ([fabrication.md](fabrication.md), « Versions ») : suffixe posé par
zm-build, `pkg-build.pl` et les recettes tierces, `n` dans `sources/revision-zcsng`, essai A8 de
`essais/archive.py`. Reste à la valider sur une construction GA.4. On attend alors de `versions.py` les quatre
« ÉGALE » résolues et les trois « DESCEND » toujours là : elles ne passent que par l'épinglage.

**P2. Notre dépôt apt**, signé de notre clé (`outils/depot/zcs-ng-apt.asc`), avec tous les paquets `zimbra-*` de la
version visée, tiers compris. S'y ajoute un épinglage qui fait passer notre origine avant toute autre, même vers une
version inférieure. `fluid-ng-installer` l'écrit (fonction `apt_repository`) :

```
# /etc/apt/preferences.d/fluid-ng
Package: zimbra-* fluid-ng-*
Pin: origin apt.eyona.com
Pin-Priority: 1001
```

Une priorité de 1000 ou plus permet à apt de descendre de version. Il en faut une pour les trois « DESCEND » de
P1, et c'est aussi la protection si un dépôt zcsplus revenait dans les sources. L'installeur pose la source et
l'épinglage (`apt_repository`) ; sur un serveur zcsplus, `prepare-upgrade` met d'abord de côté la source et la clé
de zcsplus, qu'un abandon remet (§ 8).

**P3. Les remplacements essayés** : `fluid-ng-2fa` sur la VM FOSS (procédure de son document), `fluid-ng-eas` sur un vrai
téléphone si l'installation sert ActiveSync.

**P4. L'adoption par `fluid-ng-installer`** : `upgrade` finit par `configure` (pare-feu, `zimbraMailTrustedIP`,
`zimbraVersionCheckInterval`, HSTS, modules), comme pour toute mise à jour de GA.

**P5. `zimbra-attrs-schema`.** Notre archive y porte `1786017500`, celle de zcsplus `1787735198`. Ce nombre ne sert
qu'à `zmsetup`, qui le recopie dans `zimbraLDAPSchemaVersion` ; le schéma lui-même est identique. `install.sh` lance
`zmsetup` pendant `upgrade` : la valeur descend (tour 1), sans effet sur le schéma. Notre construction devrait porter le
même nombre que la 10.1.21 qu'elle reconstitue.

## 4. Ce qui est gardé, sans conversion

| Donnée | Pourquoi rien ne change | Établi ou supposé |
|---|---|---|
| Schéma LDAP | `zimbra.schema`, `zimbra.ldif` et les LDIF de configuration globale et de COS par défaut de `zimbra-ldap-patch` sont identiques aux nôtres, à la ligne d'en-tête près (`Version: 10.1.21_GA_4897; Type: NETWORK` contre `10.1.21_GA_1; Type: FOSS`). `zimbra-attrs.xml` est identique | établi |
| Comptes, COS, domaines, réglages globaux | aucun paquet ne touche aux entrées. `zmsetup`, en mise à jour, ne change que des réglages (version, rappel de version) ; la route change le client par défaut et `zimbraModernWebClientDisabled` (§ 6) | établi au tour 1 : relevé identique avant et après (comptes, domaines, alias, listes, COS) |
| Double authentification : secrets, codes de secours, mots de passe d'application, appareils de confiance | mêmes attributs, mêmes formats dans l'extension Network et dans Maldua | établi à la lecture, survie non essayée |
| Base MariaDB | `zmupgrade.pm` n'a aucune migration après la 117 (10.0.0), ni de fonction `upgrade10*`. Notre `versions-init.sql` porte `db.version` 118 et `index.version` 2. Une 10.1.21 Network ne démarre pas sur une autre version de base | `db.version` 118 sur la copie (tour 1), à relire sur chaque serveur |
| Index Lucene, magasin de blobs, volumes | format inchangé dans la 10.1, sauf un point : zcsplus range les fichiers des documents hors du volume, sous `/opt/zimbra/store-briefcase`, où notre `zimbra-store` ne les cherche pas ; `upgrade` les copie dans le volume, puis efface `store-briefcase` (§ 6, « Les documents de zcsplus ») | établi pour les documents le 2026-11-25, sur la copie (`zmblobchk` avant et après la route) ; le reste supposé, vérifié par les essais |
| `localconfig.xml`, certificats (`/opt/zimbra/ssl`, `conf/ca`), DKIM (dans LDAP) | aucun paquet ne les livre | établi pour `localconfig` (écrit par `zmsetup`) ; à confirmer par `dpkg -S` |
| Fichiers de paquet modifiés à la main | **réécrits** par nos paquets | à relever avant (`dpkg -V`, § 5), puis à reporter |
| Zimlets FOSS | gardées (déployées dans LDAP et `zimlets-deployed`) : leur paquet les porte | supposé |
| Zimlets à soi, sans paquet | retirées ou gardées selon `ORPHAN_ZIMLETS`, ou la réponse donnée à `prepare-upgrade` | écrit dans la route, à essayer sur la copie |
| Crontab de zimbra | régénérée par aucun paquet ; garde les lignes ajoutées par `zmpatchcrontab.sh` | à comparer avant et après |

## 5. Relevé, installation par installation (lecture seule)

Avant de décider, sur le serveur, en root. Les sorties contiennent des noms de domaines et de comptes : elles restent
dans le runbook privé de l'intervention, jamais dans ce dépôt.

```sh
dpkg-query -W -f='${Package} ${Version} ${db:Status-Abbrev}\n' 'zimbra-*' 'fluid-ng-*' 'nalp*' 'zcsplus-*' > inventaire.txt
dpkg -V $(dpkg-query -W -f='${Package}\n' 'zimbra-*')           # fichiers de paquet modifiés à la main
ls /etc/apt/sources.list.d/ ; apt-cache policy | grep -E 'zimbra|zcsplus'
su - zimbra -c 'zmzimletctl listZimlets'
su - zimbra -c 'zmprov -l sa "(zimbraTwoFactorAuthEnabled=TRUE)"' | wc -l
su - zimbra -c 'zmprov gac -v' | grep -iE 'TwoFactor|MobileSync|SMIME|clienttype|modern'
su - zimbra -c 'zmprov gcf zimbraSkinLogoURL zimbraLDAPSchemaVersion'
su - zimbra -c 'zmvolume -l' ; su - zimbra -c 'zmschedulebackup -q' 2>&1
su - zimbra -c 'mysql zimbra -e "select name, value from config where name in (\"db.version\",\"index.version\")"'
su - zimbra -c 'mysql zimbra -e "select count(*) from mobile_devices"'
crontab -u zimbra -l
ls /opt/zimbra/lib/ext /opt/zimbra/lib/ext-common
```

Ce relevé dit quelles fonctions Network sont réellement servies (double authentification, ActiveSync, S/MIME, HSM,
sauvegarde), et donc ce que la décision doit couvrir.

## 6. Ordre des opérations, par l'installeur

Toujours d'abord sur une copie d'une VM zcsplus réelle, restaurée depuis sa sauvegarde, jamais sur la production
(feuille de route). Sur un serveur du parc, chaque commande passe par la procédure d'exploitation : accord du mainteneur,
runbook tenu au fil de l'eau.

`full-upgrade`, comme les commandes qu'elle enchaîne, reconnaît un serveur zcsplus et suit sa route. Pas de commande à
part : la route n'est qu'une suite d'étapes de plus dans une mise à jour de GA, avec la même fermeture, le même état,
la même reprise et le même retour arrière ([installeur.md](installeur.md), « Mise à jour d'une installation »). Avec
`full-upgrade`, `ZCSPLUS_ADDONS` et `ORPHAN_ZIMLETS` sont au fichier de réponses avant de la lancer : elle ne pose pas
leurs questions. Les étapes 2 à 8 disent ce que fait chaque commande, par l'une ou l'autre voie.

1. **Relevé** (§ 5) et les choix pour cette installation. Dans le fichier de réponses, `MODULES` donne les
   modules voulus : `fluid-ng-spell` pour que Classic garde un correcteur (sinon `SPELL=non`), `fluid-ng-eas` selon D3
   (§ 9). `fluid-ng-2fa` est posé d'office dès qu'un compte est enrôlé.
2. **`check`** : sur un serveur zcsplus, un module de `MODULES` encore absent est dit, pas refusé ; `upgrade` le pose.
   Chaque module de zcsplus est dit sur une ligne : retiré par `upgrade` après confirmation, ou refusé, avec la
   commande (« Les modules de zcsplus », plus bas).
3. **`prepare-upgrade`**, Zimbra en marche, accès encore ouvert :
   - il reconnaît zcsplus : des paquets Network installés, tous dans la liste de la route (les correctifs
     `zimbra-patch` et `zimbra-*-patch`, l'interface moderne et ses zimlets `zimbra-zimlet-*`, `zimbra-zco`,
     `zimbra-extension-mail-recall`), ou des modules de zcsplus seuls (`zcsplus-*`), dits par leur nom. Il refuse
     tout autre paquet Network (`zimbra-network-*`, `nalp*`, ou `zmbackupquery` présent), une source apt autre que
     `zcsplus*` qui nomme zcsplus, et un paquet tenu (`hi`) que la mise à jour changerait, sauf notre
     `zimbra-onlyoffice` en `+zcsng` : il le dit tenu, et laisse la tenue ;
   - il ajoute au retrait les modules de zcsplus qu'il sait retirer, et refuse les autres (« Les modules de
     zcsplus », plus bas) ; puis notre `zimbra-onlyoffice` en `+zcsng`, puis `zimbra-rabbitmq-server`
     et `zimbra-erlang`, chacun seulement si aucun autre paquet installé n'en dépend ; un paquet gardé est dit, avec
     celui qui en dépend. Ces trois paquets ne font pas, à eux seuls, d'un serveur FOSS un serveur zcsplus ;
   - il accepte nommément les deux « DESCEND » de P1, `zimbra-common-mbox-conf-attrs` et `-msgs` ;
   - il compte dans l'annuaire les comptes enrôlés en double authentification (`ldapsearch`, mot de passe sur
     l'entrée standard). S'il y en a, la double authentification est attendue : `upgrade` pose `fluid-ng-2fa`, et
     `reopen` refuse tant qu'il n'est pas chargé ;
   - avant tout changement, il garde dans `systeme.tgz` du passage toute la configuration apt d'avant
     (`sources.list`, `sources.list.d`, `preferences.d`, `keyrings`, `trusted.gpg.d`) ; un `tar` en échec arrête
     tout, rien n'étant changé ;
   - il met de côté la source et la clé apt de zcsplus (répertoire `apt-zcsplus` du passage), pose la nôtre et relit
     les listes ;
   - il simule le retrait : exactement les paquets de la route, rien d'autre, rien d'installé. Il dit ceux qui ont
     des scripts de retrait, joués Zimbra arrêté. Puis il simule la mise à jour, où ces retraits sont tolérés ;
   - il vérifie que chaque module à poser a un candidat dans notre dépôt ;
   - il dit, pour chaque répertoire des documents de zcsplus, ce qu'`upgrade` en copiera dans le volume avant de
     l'effacer, et refuse ce que la copie ne peut pas régler (« Les documents de zcsplus », plus bas) ;
   - il dit en ALERT les `zimbra-*` qu'aucune source ne porte, hors de ce que la route retire. Ils sont gardés
     tels quels ;
   - il refuse Zextras posé hors d'un paquet, et dit en ALERT les jars de `lib/ext` qu'aucun paquet ne possède,
     ainsi qu'un `zimbra-extension-*` que la route ne retire pas (« Zextras et les jars sans paquet », plus bas) ;
   - avant tout changement, juste après les vérifications, il fait confirmer le retrait des modules de zcsplus, s'il
     y en a (`ZCSPLUS_ADDONS`, « Les modules de zcsplus ») : une réponse négative arrête, rien changé, et les zimlets
     ne sont pas demandés ;
   - puis il liste les zimlets déployés qu'aucun paquet ne porte,
     ceux de zcsplus marqués « (de zcsplus) », et fixe ce qu'`upgrade` en fera : `ORPHAN_ZIMLETS=remove` ou
     `keep` (`retirer`, `garder`) le décide d'avance ; vide, il demande au terminal, non par défaut (« o », « oui »,
     « y » ou « yes » pour retirer ; une réponse inconnue est reposée, trois fois au plus), et refuse sans terminal.
     Sans zimlet sans paquet, rien n'est demandé. Le choix va dans l'état (`ORPHAN_ZIMLETS_CHOICE`), avec la liste
     montrée (`ORPHAN_ZIMLETS_LIST`), la seule à laquelle il s'applique. S'il ne lit aucun zimlet dans l'annuaire,
     il le dit en ALERT, et `upgrade` ne retirera aucun zimlet sans paquet, quel que soit `ORPHAN_ZIMLETS` ;
   - puis, comme toujours : fermeture, relevé, sauvegardes, `zimbra.service` sautée au démarrage jusqu'à
     `install.sh`, arrêt de Zimbra.

   Aucun paquet de zcsplus n'est retiré à ce stade, ni la tenue levée, ni l'annuaire changé : l'instantané qui suit
   a encore tous ceux de zcsplus, mais déjà la configuration apt de `prepare-upgrade` ; celle d'avant est dans
   `systeme.tgz`. Un `prepare-upgrade` refusé
   avant la fermeture remet aussitôt apt comme avant, comme l'abandon (§ 8).
4. **Instantané** à froid de la VM. C'est le point de retour (§ 8). La machine qui en redémarre garde Zimbra arrêté :
   `zimbra.service` y est sautée jusqu'à `install.sh` ([installeur.md](installeur.md), « `zimbra.service` pendant la
   fenêtre »).
5. **MariaDB, première partie** de la migration 10.1 vers 11.4, comme pour toute v1
   ([migration-mariadb-11.4.md](migration-mariadb-11.4.md)).
6. **`upgrade`** :
   1. Zimbra arrêté, les paquets de la route sont retirés en une transaction apt, simulée de nouveau juste avant
      (liste, versions et fichiers gardés dans le répertoire `zcsplus` du passage). Avant la simulation, les modules
      de zcsplus installés sont contrôlés contre ceux que `prepare-upgrade` a fait confirmer (« Les modules de
      zcsplus ») : un écart arrête tout, rien retiré. Entre la simulation et le retrait : `onlyoffice` ôté de
      `zimbraServiceInstalled` et `zimbraServiceEnabled` du serveur, slapd démarré seul
      pour `zmprov`, puis arrêté, Zimbra vérifié arrêté (en mise à jour, `zmsetup` lit là les services du serveur, et
      le paquet qui configure celui-ci s'en va) ; le relais de `zimbra-onlyoffice` noté comme parti avec lui ; un
      `epmd` de zimbra arrêté (un `zmcontrol status` en lance un par `rabbitmqctl`, même Zimbra arrêté, et il
      survivrait au retrait d'Erlang), puis aucun `epmd` ni nœud Erlang (`beam.smp`) de zimbra ne doit rester, sinon
      c'est un échec, avant tout retrait ; la tenue de `zimbra-onlyoffice` levée, et remise si le retrait échoue.
      Après le retrait, les paquets de la route que dpkg garde en « rc » (config-files) sont purgés, pour qu'aucun
      paquet de la route ne reste connu de dpkg quand `install.sh` tourne : `zimbra-onlyoffice`, par son `postrm`, y
      reste. Les `zcsplus-*` font exception : retirés, pas purgés, ils restent en « rc » (« Les données », plus
      bas). La reprise refait cette purge. Les deux « DESCEND » sont posés à la version de l'archive par `dpkg -i`.
      Les services sont relus après `zmprov`, quel que soit son code : illisibles, ou `onlyoffice` encore là, c'est un
      échec, avant tout retrait. Dans la même fenêtre de slapd, une fois les services ôtés, `zimbraDocumentServerHost`
      est vidé là où il est posé (global, serveur), sans quoi `/service/home` répondrait 400 à toute lecture une fois
      `zimbra-onlyoffice` parti : relu vide, sinon c'est un échec, avant tout retrait ; sa valeur d'avant reste dans
      l'état (`REMOVED_ATTRS`), jamais remise, et `check`, `status` et `configure` disent une ALERT s'il est reposé
      sans `zimbra-onlyoffice`. Tout échec de cette étape laisse `echec-retrait`, `install.sh` pas lancé. Relancer
      `upgrade` la rejoue : les paquets déjà partis sont sautés, et rien n'est remis dans l'annuaire. Sinon,
      l'instantané. Si l'annuaire a déjà changé alors que `zimbra-onlyoffice` reste installé, le message le dit, avec
      ces deux suites. Il le dit aussi quand le changement vient d'un passage précédent arrêté sur des services relus
      vides : les services vus avant `zmprov` sont gardés dans l'état (`SEEN_SERVICES`), et la reprise compte comme
      ôté celui qu'elle trouve absent depuis ;
   2. nos `zimbra-*` en retard sur le dépôt sont montés, puis `install.sh` tourne, et démarre Zimbra. Aussitôt, derrière
      la fermeture, les fichiers des documents de zcsplus sont copiés dans le volume, sans rien écraser, puis relus ;
      ce que le volume tient à l'identique est effacé de `store-briefcase`, puis le répertoire lui-même (« Les
      documents de zcsplus », plus bas) ;
   3. aussitôt après, `fluid-ng-2fa` est posé depuis le dépôt, puis `fluid-ng-2fa-config install --ecarter-autre` :
      ce qui reste de l'extension Network est écarté, mailboxd relancé, l'extension sondée. Un échec arrête mailboxd
      (`echec-2fa`).
      Il ne peut pas venir avant le premier démarrage. `fluid-ng-2fa` dépend du `zimbra-store` de l'archive, et
      `install.sh` démarre mailboxd : sans `STARTSERVERS=yes`, `zmsetup` sauterait TLS, les options du JDK, les
      zimlets et le redémarrage. Entre les deux, quelques minutes, mailboxd tourne sans second facteur. La fermeture
      reste alors celle de `prepare-upgrade`, « fermé à tous (port 25 compris), sauf la boucle locale » :
      `ADMIN_NETWORKS` n'y entre qu'à la toute fin d'`upgrade` (`maintenance admin`), une fois la double
      authentification contrôlée et `status` passé, si bien que dans ces minutes seul le serveur lui-même peut ouvrir
      une session au seul mot de passe ;
   4. un service installé et inactif avant `install.sh`, actif après, est remis inactif et arrêté, d'après le relevé
      de `prepare-upgrade`. Cela vaut pour toute mise à jour ;
   5. le pin de la GA, la montée de nos paquets, puis les autres modules à poser, depuis le dépôt ; la purge des
      paquets obsolètes ;
   6. ce que zcsplus laisse derrière lui, tout écrit d'abord dans le répertoire `zcsplus` du passage :
      - client par défaut : `modern` devient `advanced` sur les classes de service et les comptes qui le portent.
        L'interface moderne n'est plus là, et `login.jsp` enverrait chaque utilisateur vers `/modern/` (404) ;
      - `zimbraModernWebClientDisabled=TRUE` en global, et sur chaque domaine qui le met à `FALSE` ;
      - `zmzimletctl undeploy` des zimlets restés déployés dont la route a retiré le paquet (16 au tour 1). Les
        zimlets sans paquet de la liste de `prepare-upgrade` suivent son choix : retirés avec `remove`, gardés
        et dits avec `keep`. Un autre, trouvé sans paquet après `install.sh`, est gardé et dit en ALERT, hors du
        choix fait. Rejoué, le nettoyage relit l'annuaire et ne retrouve rien à retirer ;
      - les zimlets relus : `zmprov fc zimlet` si un zimlet a été retiré, puis `zmzimletctl -l listZimlets`. Un
        `com_zextras_*` sans paquet, ou un zimlet que la route retire, encore déployé, est une ALERT. Les zimlets
        que nomment les classes de service (`zimbraZimletAvailableZimlets`) sans être déployés sont dits, par leur
        nom et le nombre de classes ; la route ne change pas les classes ;
      - les répertoires vides de `lib/ext` sont retirés ; les fichiers de `lib/ext-common` qu'aucun paquet ne possède
        (`bcmail-jdk15on-1.64.jar`, `saaj-impl-1.5.1.jar`) sont mis de côté dans le passage ;
      - une fois `zimbra-onlyoffice` absent, que la route l'ait retiré ou l'administrateur avant elle (après le
        refus d'un module non lu), sa base et son répertoire sont dits :
        - la base `onlyoffice` reste dans la MariaDB de Zimbra. Celle du nôtre ne tenait que l'état des
          conversions, et `fluid-ng-office-ds` ne s'en sert pas. La route ne retire aucune base ; elle le dit, avec la
          commande pour le faire à la main, Zimbra démarré :
          `su - zimbra -c "/opt/zimbra/bin/mysql -e 'DROP DATABASE onlyoffice'"`. Après le `zimbra-onlyoffice` de
          zcsplus, la ligne le nomme « (celui de zcsplus) » ; après un retrait fait avant la route, elle dit
          seulement qu'il n'est pas installé. Dans ces deux cas, elle ne dit rien de ce que la base tenait. Dans
          MariaDB, une ligne de droits de zimbra sur `onlyoffice` reste dans `mysql.db`, qu'un `DROP DATABASE` ne
          retire pas, et n'est pas dite ;
        - `/opt/zimbra/onlyoffice` reste, sans paquet qui en possède un fichier : sur la copie du § 10, la route
          passée (2026-11-22), 875 fichiers, 250 Mio, surtout `documentserver/fonts` (165 Mio) et
          `documentserver/sdkjs` (85 Mio). La ligne donne le nombre de fichiers, et les deux parties à traiter
          comme des données : `documentserver/server/Common/config/local.json` (0640 root:zimbra), où le paquet
          écrit le secret JWT et le mot de passe de la base, et `documentserver/App_Data/cache`, le cache du
          Document Server, qui peut tenir le contenu de documents ouverts. La route n'en retire rien :
          l'administrateur décide de ce qu'il en fait ;
      - les modules de zcsplus retirés sont redits dans les contrôles de fin, leurs données restées sur disque ;
        les `zcsplus-*` restés en « rc » aussi, avec ce qu'en ferait `dpkg --purge` (« Les modules de zcsplus ») ;
      - les jars de `lib/ext` qu'aucun paquet ne possède, ceux que les scripts d'un module retiré ont pu laisser, sont
        redits en ALERT dans les contrôles de fin : mailboxd de la v1 vient de les charger. La route ne les retire
        pas (« Zextras et les jars sans paquet ») ;

      Les entrées vont à `zmprov` par leur `zimbraId` : aucun nom de compte ni de domaine n'est écrit ni affiché ;
   7. `configure` : réglages, pare-feu, modules, et un seul redémarrage de mailboxd pour tout cela. Puis, comme à une
      installation, le second facteur exigé de chaque administrateur et le verrouillage sur ses seuls codes
      ([installeur.md](installeur.md), « Second facteur des administrateurs »), avec `fluid-ng-2fa` seulement : posé et
      chargé à l'étape 3, il est en place avant ce redémarrage. Sans lui (aucun compte enrôlé, et absent de
      `MODULES`), rien n'est imposé, et `check`, `configure` et `status` le disent en ALERT, sans refus :
      « ALERT administrateurs : second facteur non imposé, fluid-ng-2fa absent (sans lui, personne ne peut en enrôler
      un) ». Avant `upgrade`, quand des comptes sont enrôlés sous l'extension Network, `check` et `status` complètent
      l'ALERT : `upgrade` pose `fluid-ng-2fa` juste après `install.sh`, et `configure` l'impose alors
      ([installeur.md](installeur.md), même section). Un administrateur sans second facteur enrôlé l'enrôle à sa
      prochaine connexion, par le webmail ;
      `OPEN_CONSOLE` reste à `no` d'ici là (« Enrôler, puis ouvrir »). Puis le contrôle de la double authentification,
      le relevé comparé à celui d'avant, `status`.
7. **MariaDB, seconde partie**, puis **essais** (§ 7), depuis `ADMIN_NETWORKS`.
8. **`reopen`**, ou retour à l'instantané. Le relais de `zimbra-onlyoffice`, arrêté par `prepare-upgrade`, est
   parti avec son paquet : `reopen` le dit, sans ALERT, tant qu'aucune unité de ce nom n'est revenue. Abandonner
   par `reopen` avant `upgrade` remet d'abord apt comme avant `prepare-upgrade`, puis redémarre zcsplus tel quel,
   avec sa propre double authentification et son OnlyOffice (§ 8).

Restent à la main : le relevé et les décisions ; la lecture des autres orphelins, hors de `lib/ext-common`
(`libexec/zcsplus-letsencrypt`, ce qui reste dans `lib/patches/` et `zimlets-network/`), chacun lu avant d'être
retiré :

```sh
find /opt/zimbra/lib /opt/zimbra/bin /opt/zimbra/libexec /opt/zimbra/common/lib/jylibs /opt/zimbra/jetty_base/webapps \
  \( -type f -o -type l \) | sort > /root/migration-fichiers
dpkg -L $(dpkg-query -W -f='${Package}\n' 'zimbra-*' 'fluid-ng-*') 2>/dev/null | sort -u > /root/migration-possedes
comm -23 /root/migration-fichiers /root/migration-possedes
```

S'y ajoutent les lignes de `zmpatchcrontab.sh`, à retirer du bloc ZIMBRASTART…ZIMBRAEND de la crontab de zimbra.
`zimbraSkinLogoURL` revient seul à sa valeur FOSS : la mise à jour le réécrit (tour 1).

### Les modules de zcsplus

zcsplus a ses propres modules, hors de la FOSS : les paquets `zcsplus-*` de sa source (`zcsplus-backuprestore`,
`zcsplus-ews`, `zcsplus-nextcloud`, absents des deux serveurs du § 1), et son propre `zimbra-onlyoffice`, qui n'est
pas notre `+zcsng`. Un `zcsplus-*` seul suffit à faire d'un serveur FOSS un serveur zcsplus : `prepare-upgrade` dit
alors par quel paquet il l'a reconnu. Le `zimbra-onlyoffice` de zcsplus ne compte que sur un serveur déjà reconnu ;
ailleurs, il est refusé comme tout `zimbra-*` que l'installeur ne sait pas mettre à jour.

**Avant la route.** Un module dont on se sert (sauvegardes, stockage) garde des données que
Fluid-NG ne lira pas. Les sortir d'abord, par les outils du module lui-même, tant que zcsplus tourne. La route ne les
lit pas, et ne les efface pas.

**Ce que la route retire.** Seulement les modules lus, chacun pour sa version et ses scripts de retrait. C'est la
liste `ZCSPLUS_ADDONS_REVIEWED` de l'installeur, une entrée par paquet :
- la forme est `paquet/version/sha256 du prerm/sha256 du postrm`, avec « - » pour un script absent ;
- l'empreinte est celle du texte que donne `dpkg-query --control-show` ;
- « / » sépare, parce qu'une version Debian peut porter « : », par son époque ;
- le `preinst` est lu, pas empreint : il ne joue ni au retrait ni à la purge.

Une lecture écarte un module dont un script a besoin de Zimbra (le retrait se fait Zimbra arrêté), efface des
données, ou jouerait sa branche purge au retrait. Pour le `zimbra-onlyoffice` de zcsplus, que la route purge, la
branche purge du `postrm` est lue aussi, avec les mêmes cas d'arrêt. Chaque lecture est consignée à la fin de cette
section. La liste est vide pour l'instant : la route refuse donc tout module de zcsplus, avec la commande.

**La confirmation.** `check` dit une ligne par module : « retiré par upgrade après confirmation (ZCSPLUS_ADDONS) »,
ou le refus. `prepare-upgrade` dit ce qu'`upgrade` retirera, et comment : Zimbra arrêté, `apt-get remove`, puis
`dpkg --purge` pour `zimbra-onlyoffice`, et ce qui part avec lui dans l'annuaire. Puis, avant les zimlets sans
paquet, il fait confirmer :
- `ZCSPLUS_ADDONS=remove` (ou `retirer`) le confirme d'avance ;
- vide, il demande au terminal, non par défaut, avec les mêmes réponses que pour les zimlets. Sans terminal, il
  refuse. « n » refuse aussi, rien changé : la route ne garde aucun module de zcsplus, il n'y a pas de `keep`.

La liste confirmée va dans l'état (`ZCSPLUS_ADDONS_LIST`). Juste avant le retrait, `upgrade` vérifie chaque module
installé contre elle, et contre la liste de l'installeur, qui a pu être remplacé entre-temps. Un module apparu,
changé (version ou scripts de retrait), tenu, ou qui n'est plus parmi ceux lus arrête tout, rien retiré
(`echec-retrait`).

**Les données.** Un `zcsplus-*` est retiré, pas purgé : `apt-get remove` ne retire que les fichiers du paquet, et
ses données restent sur disque, comme les fichiers que ses scripts ont posés hors du paquet. Il reste en « rc »,
sans effet sur Zimbra. La fin d'`upgrade` le redit.
`dpkg --purge` le ferait oublier de dpkg, mais jouerait une branche de son `postrm` que la route n'a pas jugée.

**Le `zimbra-onlyoffice` de zcsplus.** Il est retiré puis purgé, Zimbra arrêté : un paquet resté en configuration
seule (« rc ») se purge avant la mise à jour ([installeur.md](installeur.md), « Déroulé »). Comme
pour le nôtre, `upgrade` vide `zimbraDocumentServerHost` là où il est posé, et ôte le service de l'annuaire : la
question le dit, et la confirmation le couvre. Sa base `onlyoffice` reste. Ce qui prend l'édition de documents
dépend d'`OFFICE`, et la ligne le dit, pour notre `+zcsng` aussi :
- `local` : `fluid-ng-office-ds` le remplace ;
- `distant` : l'édition passe par `OFFICE_URL` (`fluid-ng-office`) ;
- vide : le serveur n'a plus d'édition de documents.

**Un module refusé.** La ligne dit pourquoi : scripts non lus pour cette version, ou autres que ceux lus. Elle donne
ce qu'il faut faire à la main, Zimbra en marche, après un instantané, puis relancer `prepare-upgrade` :
- un `zcsplus-*` : `apt-get remove`, pas purge. `apt-get remove` ne retire que les fichiers du paquet, et ses
  scripts n'ont pas été lus ici ;
- le `zimbra-onlyoffice` de zcsplus, dans l'ordre :
  1. en zimbra, ce que la route aurait fait dans l'annuaire :
     `zmprov -l ms <serveur> -zimbraServiceInstalled onlyoffice -zimbraServiceEnabled onlyoffice`, puis
     `zmprov -l mcf zimbraDocumentServerHost ''` et `zmprov -l ms <serveur> zimbraDocumentServerHost ''`, puis
     `zmprov fc config` et `zmprov fc server`. Sans cela, `zmsetup` relirait le service, et `/service/home`
     répondrait 400 ;
  2. en zimbra encore, `zmonlyofficectl stop` : le Document Server arrêté par son propre script de contrôle, hors de
     l'annuaire déjà, avant que ses fichiers ne partent ;
  3. en root, `apt-get remove zimbra-onlyoffice`, puis `dpkg --purge zimbra-onlyoffice`. Ses scripts n'ont pas été
     lus ici, et rien n'est promis de ses données.

Un `zimbra-onlyoffice` laissé en « rc » hors de la route, de zcsplus ou non, est refusé lui aussi, avec
`dpkg --purge` ([installeur.md](installeur.md), « Déroulé »).

**Zextras et les jars sans paquet.** Zextras posé par son propre installeur, hors d'un paquet, se reconnaît à un jar
de `lib/ext/zextras`, ou à un zimlet `com_zextras_*` déployé dont aucun paquet ne possède le zip (sous `zimlets` ou
`zimlets-network`). apt n'a rien à retirer : `prepare-upgrade` refuse, sur la route comme sur une mise à jour simple.
Le message dit de le retirer avant, Zimbra en marche, après un instantané, par l'outil qui l'a posé. Cet outil n'est
pas lu ici, et rien n'est promis de ses données. Tout autre jar de `lib/ext` qu'aucun paquet ne possède est une
ALERT, pas un refus : mailboxd de la v1 le chargerait. Les répertoires `fluid-ng-*` en sont exclus, puisque le lien
posé par `fluid-ng-2fa-config` n'a pas de paquet. `prepare-upgrade` le dit, et les contrôles de fin d'`upgrade` le
redisent : un module retiré laisse ce que ses scripts ont posé hors de son paquet. Un
`zm-ssdb-ephemeral-store-*.jar` de `com_zimbra_ssdb_ephemeral_store` est dit par `prepare-upgrade` sur une ligne
d'information, sans ALERT : `zimbra-core` le remplace à la mise à jour. Encore là à la fin d'`upgrade`, il serait
une ALERT comme les autres. Un `zimbra-extension-*` que ni la route ni l'archive ne prend est dit en ALERT lui
aussi : il reste installé, avec son extension.

**Les lectures.** Chacune entre ici dans un commit à part, avec le paquet, la version, ce que font son `prerm` et son
`postrm` (et sa branche purge pour `zimbra-onlyoffice`), et son verdict.

- **`zcsplus-zextras-suite` 3.20.0.1717405300-1.u22** (relevé d'un serveur zcsplus, 2026-11-23) : **écarté**, le refus
  de `check` reste. Son `prerm` retire les zimlets `com_zextras_client` et `com_zextras_zextras`
  (`zmzimletctl -l undeploy`, puis `zmprov fc zimlet`). Il demande mailboxd en marche (`zmmailboxdctl status`). Le
  paquet n'a pas de `postrm`. La route retire les modules Zimbra arrêté : ce paquet ne pourrait entrer dans la liste
  que si elle le retirait Zimbra en marche, à une étape à part, avant l'arrêt. En attendant, il se retire à la main,
  Zimbra en marche, après un instantané et avant `prepare-upgrade`, comme le dit le message de refus. Les zimlets
  `com_zextras_*` qui resteraient dans l'annuaire sans paquet sont refusées par `prepare-upgrade` (plus haut).

### Les documents de zcsplus

**Ce que fait zcsplus.** Son `zimbrastore.jar` (paquet `zimbra-common-core-jar`) range le fichier de chaque révision
d'un document (porte-documents, et ce qu'OnlyOffice y enregistre) hors du volume : au chemin que donne le volume, avec
`zimbra_store_directory` (`/opt/zimbra/store`) remplacé par `/opt/zimbra/store-briefcase`. Le nom est écrit dans le
code, pas dans un réglage ; le `postinst` de son `zimbra-store` crée le répertoire (zimbra, 0750). Son `zmblobchk` lit
les deux. Les messages restent dans le volume. Un volume dont le chemin commence par `zimbra_store_directory`
(`/opt/zimbra/store2`) aurait de même ses documents dans `/opt/zimbra/store-briefcase2`.

**Après la route, sans copie.** Notre `zimbra-store` ne cherche que dans le volume : un document de zcsplus ouvert
répond 500, et `zmblobchk` compte chacune de ses révisions sans fichier. Sur la copie (2026-11-25) : aucun manque avant
la route, 28 après, les 28 fichiers de `store-briefcase`.

**Ce que fait la route.** Pour chaque répertoire `/opt/zimbra/store-briefcase*`, celui du volume dont il tient les
documents est `zimbra_store_directory` suivi du reste de son nom : `store-briefcase2` pour `/opt/zimbra/store2`. Un
`store-briefcase.orig` laissé par une main se rapporte de même à `/opt/zimbra/store.orig` : absent, la route est
refusée ; le sortir du nom avant (`/opt/zimbra/orig-store-briefcase`, par exemple).
- `prepare-upgrade` dit le nombre de fichiers, ceux à copier et leur taille, ceux déjà dans le volume, identiques, et
  les répertoires à créer. Il refuse, rien changé, avec ce qu'il faut faire :
  - un fichier déjà dans le volume mais différent, d'un autre type, ou un lien ;
  - `store-briefcase` en lien, un lien dedans, ou `store-briefcase` et le volume confondus, ou l'un dans l'autre ;
  - une entrée de `store-briefcase` qui n'est pas à zimbra:zimbra, ou un répertoire du volume où la copie passe, le
    volume compris, qui ne l'est pas : `rsync`, en root, porte le propriétaire de chaque répertoire sur celui où il
    arrive ;
  - un volume absent, `zimbra_store_directory` illisible, `rsync` absent quand il y a à copier ;
  - la place : la taille à copier, sommée par système de fichiers, avec les 4096 Mo des paquets sur celui
    d'`/opt/zimbra`.

  `zimbra_store_directory` et le volume peuvent être des liens vers un répertoire. Une entrée du nom qui n'est pas un
  répertoire est dite, et laissée ;
- `upgrade`, juste après `install.sh` (et la seconde partie de MariaDB), Zimbra démarré derrière la fermeture, avant le
  second facteur : la place, relue, puis la copie, par la commande ci-dessous, sous `umask 027`, sa sortie dans
  `documents-zcsplus.log` du passage. Puis tout est relu : chaque fichier dans le volume, les mêmes octets ; sinon
  c'est un échec (`echec-controle`), rien n'est effacé, et relancer `upgrade` reprend la copie, rien n'étant écrasé ;
- puis l'effacement (§ 9) : chaque fichier de `store-briefcase` que le volume tient au même chemin, avec les mêmes
  octets (`cmp`), est effacé, jamais le fichier même du volume (le même inode) ; puis les répertoires vides, puis
  `store-briefcase` lui-même. Une ligne par fichier dans le journal (« effacé », « gardé »). Les contrôles de fin
  disent le nombre de fichiers, ceux copiés par ce passage, ceux effacés, et le répertoire parti. Un fichier gardé
  laisse `store-briefcase` en place, dit en ALERT avec le compte. Relancer `upgrade` reprend un effacement
  interrompu. L'effacement ne se défait pas : le retour arrière est l'instantané à froid (§ 8).

Hors de la route, `prepare-upgrade` et `upgrade` disent seulement un `store-briefcase*` resté, avec son nombre de
fichiers, sans rien copier ni effacer : un fichier absent du volume peut alors être celui d'un document effacé depuis
la route, qu'une copie ramènerait.

**À la main**, sur un serveur passé par la route d'une GA antérieure (jusqu'à la GA 111), en root. D'abord
`su - zimbra -c 'zmblobchk start'` (avec le contrôle de taille, toutes les boîtes, Zimbra démarré), puis la commande à
blanc (`rsync -n …`), puis :

```sh
rsync -a --no-perms --omit-dir-times --ignore-existing --itemize-changes /opt/zimbra/store-briefcase/ /opt/zimbra/store/
```

`--ignore-existing` ne touche à aucun fichier déjà là. `--no-perms` et `--omit-dir-times` laissent le mode et la date
des répertoires du volume : un `rsync -a` seul porterait ceux de `store-briefcase` (0750, sa date) sur
`/opt/zimbra/store` et ses sous-répertoires. Le propriétaire, lui, est porté : tout `store-briefcase` doit être à
zimbra:zimbra, et les répertoires du volume où il passe prennent le sien. La sortie n'a que des lignes `>f+++++++++`
(un fichier neuf), et `cd+++++++++` pour un répertoire créé. Puis `zmblobchk start` de nouveau : aucun manque nouveau,
et ceux de `store-briefcase` partis. Sur la copie, après la route (2026-11-25) : 28 lignes `>f`, aucune autre ; aucun
mode ni propriétaire changé ; seuls les 10 répertoires qui ont reçu un fichier ont changé de date ; `zmblobchk` sans
manque ; le document lu par REST, 200.

Pour `store-briefcase2`, ou tout `store-briefcase<suite>`, le volume est `zimbra_store_directory<suite>`
(`/opt/zimbra/store2`) : les deux noms changent, ici et plus bas.

Puis l'effacement, une fois `zmblobchk` sans manque et des documents ouverts, par la même comparaison que la route.
D'abord ce qui diffère du volume, ou y manque, un fichier par ligne ; rien ne sort quand tout y est, à l'identique :

```sh
cd /opt/zimbra/store-briefcase && find . -type f -exec bash -c 'for f; do cmp -s -- "$f" "/opt/zimbra/store/$f" || echo "$f"; done' _ {} +
```

Si rien n'est sorti, l'effacement de ce que le volume tient à l'identique, puis des répertoires vides, puis du
répertoire ; `rmdir` dit ce qui resterait :

```sh
cd /opt/zimbra/store-briefcase && find . -type f -exec bash -c 'for f; do [ -f "/opt/zimbra/store/$f" ] && [ ! -L "/opt/zimbra/store/$f" ] && [ ! "$f" -ef "/opt/zimbra/store/$f" ] && cmp -s -- "$f" "/opt/zimbra/store/$f" && rm -- "$f"; done; true' _ {} + && find . -mindepth 1 -type d -empty -delete
cd / && rmdir /opt/zimbra/store-briefcase
```

## 7. Essais

Sur la copie d'abord, puis à chaque migration réelle avant de rouvrir.

- **Paquets** : `versions.py` sans blocage avant (les deux « DESCEND » acceptés à part), plus aucune origine zcsplus
  ni Zimbra après (`apt-cache policy`) ; les autres orphelins (§ 6) lus un par un ; aucune extension ni zimlet
  Network.
- **Traces** : plus de `zcsplus` dans `/opt/zimbra/conf`, dans les messages des WAR, ni dans
  `zimbraSkinLogoURL`.
- **Suites de Fluid-NG** : `essais/serveur.py` (tous les groupes), `essais/exterieur.py` depuis une autre machine, puis
  `serveur.py --marqueurs`. Puis `zmfixperms -extended`, et le groupe `securite` de nouveau. F12 se connecte au
  webmail comme un navigateur, avec un compte de la classe de service par défaut : une classe restée sur `modern`
  s'y voit (`/modern/`, 404). Toutes les classes restées sur `modern` sont comptées, en ALERT. AV1 à AV3 sont
  sautés, chacun selon ce qu'il demande, quand le `zimbraServiceEnabled` du serveur n'a pas `amavis`, `antivirus` ou
  `antispam`, même si les paquets sont installés : c'est sa configuration, pas un défaut de la migration
  ([fabrication.md](fabrication.md), « Les essais »).
- **Données**, comptées par `prepare-upgrade` et par `upgrade` (le relevé) : nombre de comptes, d'alias, de listes
  et de domaines ; nombre d'entrées LDAP ; `db.version`. Aucun écart attendu. À la main : quotas utilisés par boîte
  (`zmprov gqu`).
- **Double authentification** : un compte d'essai enrôlé **avant** la migration se connecte avec son application, un
  code de secours non utilisé, un mot de passe d'application en IMAP, et depuis un appareil de confiance.
- **Fonctions** : webmail Classic et front, console d'administration, IMAP, POP et SMTP authentifiés, envoi et
  réception, partages, agenda, Document Server, ActiveSync avec un téléphone d'essai quand `fluid-ng-eas` est
  posé.
- **Journaux** : `mailbox.log`, `zmmailboxd.out`, `nginx.log` sans erreur de classe Network ni de zimlet absente.
- **Documents** : `zmblobchk start` (avec le contrôle de taille, toutes les boîtes) avant `prepare-upgrade` et après
  `upgrade` : aucun manque nouveau, et `store-briefcase` parti. Puis un document de zcsplus ouvert, et un document
  OnlyOffice de zcsplus passé par la route, ouvert après (« Les documents de zcsplus »).

## 8. Retour arrière

L'instantané à froid pris après `prepare-upgrade` (§ 6, étape 4) est **le seul retour arrière complet**. Aucun retour
par apt n'est possible : les paquets de base 10.1.0 ne sont dans aucun dépôt, et ceux de zcsplus ne doivent plus être
dans les sources.

- Avant `upgrade`, aucun paquet de zcsplus n'est retiré : `reopen` abandonne. Il remet d'abord apt comme avant
  `prepare-upgrade`, depuis `systeme.tgz` du passage, dont seul `etc/apt` est extrait, dans un répertoire à part,
  jamais sur `/`. Il retire ce que `prepare-upgrade` a posé et que `systeme.tgz` n'a pas
  (`sources.list.d/fluid-ng.sources`, `preferences.d/fluid-ng`, la clé `keyrings/fluid-ng-apt.asc` ou
  `zimbra-apt.asc`, les trois premiers aussi sous leurs noms `zcs-ng` d'avant la GA 152,
  `preferences.d/00-fluid-ng-above`), remet chaque fichier d'avant absent ou différent (la source et la clé de
  zcsplus, les sources et la clé de Zimbra que `zcsngConfigureApt` avait retirées), relit les listes
  (`apt-update-abandon.log`), puis vérifie : chaque fichier d'avant à sa place, aucun en plus. Une ligne dit ce qui
  est remis et retiré ; un écart, une ALERT qui dit quoi faire à la main. Zimbra démarre dans tous les cas, et
  zcsplus repart tel quel. Un `reopen` qui échoue ensuite (services arrêtés) garde l'état : le suivant rejoue la
  remise sans rien défaire ; après un retour à l'instantané,
  c'est encore `reopen` qui la fait, l'instantané ayant l'apt de `prepare-upgrade`. Laissés en place, notre source
  et notre pin à 1001 feraient prendre nos paquets à un `apt-get upgrade` à la main.
- Jusqu'à `reopen`, revenir à l'instantané ne perd rien : Zimbra était arrêté puis fermé à l'extérieur, et le
  courrier entrant attend chez les expéditeurs. Il reste arrêté au démarrage qui suit, `zimbra.service` y étant
  sautée, et l'abandon par `reopen` la rend au démarrage avant `zmcontrol start`.
- Après la réouverture, revenir à l'instantané perd tout ce qui est arrivé depuis. On corrige alors en avant ; on
  ne revient en arrière que sur une faute qui menace les données, en connaissant la perte.
- L'instantané se garde jusqu'à la fin de la période d'observation décidée par le mainteneur.
- `fluid-ng-2fa-config remove` ne remet pas l'extension Network ; un jar écarté par `--ecarter-autre` reste dans
  `/var/lib/fluid-ng-2fa/ecartes/`.

## 9. Décisions du mainteneur

- **Interface moderne** : tranché le 2026-11-23 : retrait. Elle est propriétaire et sort avec la migration. Les
  utilisateurs passent au front, le webmail par défaut, ou au client Classic FOSS. On n'attend pas le front pour
  migrer.
- **Fonctions Network sans remplacement** (ZCO, S/MIME, SAML, rappel de message, administration déléguée,
  archivage, HSM automatique) : tranché le 2026-11-23 : retrait. Elles sont propriétaires et sortent avec la
  migration. Le relevé du § 5 dit toujours, installation par installation, celles qui sont servies.
- **ActiveSync** : tranché le 2026-11-23 : remplacé par `fluid-ng-eas`, posé avec la migration. `MODULES` le
  porte.
- **`zimbra-onlyoffice` en `fluidng<n>`, `zimbra-erlang`, `zimbra-rabbitmq-server`** : tranché le 2026-11-21 :
  retrait. La route les retire dans sa transaction apt, Erlang et RabbitMQ seulement si rien d'autre n'en dépend
  (§ 2, § 6) ; la base `onlyoffice`, la ligne de droits de zimbra sur elle et `/opt/zimbra/onlyoffice` restent. La
  route n'en retire rien, et l'administrateur décide (§ 6, étape 6).
- **Zimlets sans paquet hors de la route** (un zimlet Classic sur la copie, dans la classe de service par
  défaut) : tranché le 2026-11-21 : retrait, avec confirmation, ou décidé d'avance par `ORPHAN_ZIMLETS` (§ 6,
  étape 3).
- **Documents de zcsplus** : tranché le 2026-11-25 : sur la route, `upgrade` efface `store-briefcase` après la copie,
  fichier par fichier, ce que le volume tient à l'identique, puis le répertoire. Hors de la route, rien n'est effacé
  (§ 6, « Les documents de zcsplus »).
- **Préalable du lot 1** : l'essai de survie d'un enrôlement Network. `fluid-ng-2fa` entre dans la v1 (the maintainer, 2026-11-12).
  Fait aux tours 2, 3 et 3b (§ 10).

## 10. Établi, supposé, reste à faire

Établi le 2026-11-08, par la lecture des paquets, des sources et des inventaires :
- l'inventaire des trois origines, et les versions de chaque paquet zcsplus installé ;
- les quatre versions égales entre zcsplus et notre GA.1, et leur raison ;
- sur la GA.3, les mêmes quatre versions égales, plus trois versions inférieures à celles de zcsplus, que seul
  l'épinglage fait passer ;
- le schéma LDAP et `zimbra-attrs.xml` identiques ;
- les scripts de `zimbra-patch`, `-ldap-patch`, `-mta-patch`, `-proxy-patch`, `-onlyoffice-patch` et des zimlets ;
  l'extension `mail-recall`, Network ;
- les extensions Network propres au bloc NETWORK de `zimbra-store.sh` ;
- l'absence d'étape de mise à jour de Zimbra entre 10.0 et 10.1.21.

Établi au tour 1 (2026-11-21, copie isolée d'un serveur du parc, GA 108, étapes de zcsplus à la main) :
- `db.version` 118, et un relevé identique avant et après ;
- le retrait en une transaction apt : 24 paquets, rien d'autre ;
- les deux « DESCEND » qui restent sur la GA 108 ;
- les orphelins de `lib/ext-common`, les répertoires vides de `lib/ext`, les 16 zimlets restés déployés sans paquet,
  le client par défaut `modern` des classes de service.

Établi aux tours 2 à 4a (2026-11-21 et 2026-11-22, la même copie, la route de l'installeur depuis un instantané
d'avant la route ; aucune étape à la main aux tours 2, 3b et 4a) :
- `onlyoffice` présent dans `zimbraServiceInstalled` et `zimbraServiceEnabled` du serveur, et ôté par `zmprov -l`,
  slapd démarré seul (tour 3). `zimbra-onlyoffice`, resté en « rc » après le retrait, est purgé avant `install.sh`
  (tour 3b) ;
- les 17 zimlets `com_zimbra_*` de `/opt/zimbra/zimlets` appartiennent à `zimbra-store` (`dpkg -S`, tour 3) : la
  liste des zimlets sans paquet ne nomme donc que ceux de zcsplus et ceux de l'administrateur ;
- la survie des enrôlements de double authentification : un compte d'essai enrôlé sous l'extension Network avant le
  passage se lit par `fluid-ng-2fa` après, pour le secret, les codes de secours et les mots de passe d'application
  (tours 2, 3 et 3b) ;
- le démarrage de la machine dans la fenêtre, depuis un instantané à froid : `zimbra.service` sautée par le drop-in
  de l'installeur, Zimbra arrêté, la fermeture tenue ; puis `upgrade` qui passe, et l'unité active à la fin (tour 4a).

Trouvé le 2026-11-25 : les fichiers des documents de zcsplus hors du volume, sous `/opt/zimbra/store-briefcase`, sans
fichier pour notre `zimbra-store` après la route (§ 4 ; § 6, « Les documents de zcsplus »). La copie par la commande
à la main est essayée sur la copie, après la route ; celle d'`upgrade`, avec l'effacement, reste à essayer sur la
copie.

Trouvé, et laissé en place par la route : `/opt/zimbra/onlyoffice` (875 fichiers, 250 Mio) et la base `onlyoffice`,
avec la ligne de droits de zimbra sur elle (§ 6, étape 6).

Supposé encore :
- la liste complète des autres orphelins : les tours ont vu `lib/ext`, `lib/ext-common`, les zimlets et
  `/opt/zimbra/onlyoffice`, sans chercher plus loin ;
- dpkg qui retire bien tous les fichiers Network des paquets de base (comportement normal de dpkg, mais leurs listes
  de fichiers n'ont pas été lues).

À faire : un tour neuf depuis l'instantané d'avant la route, avec les correctifs trouvés au tour 4 (office local,
tour fait avec un réglage à la main qui ne vaut pas validation), puis un serveur du parc avec l'accord du mainteneur. Pour
les modules de zcsplus (§ 6, « Les modules de zcsplus ») : leurs lectures, une à une, puis la route avec un module
lu. Ces étapes ne sont essayées qu'en conteneur, avec des paquets d'essai, et la copie n'a aucun module.
