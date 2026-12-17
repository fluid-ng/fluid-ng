# Rôle Ansible de zcs-ng-installer

Le rôle `zcs_ng` installe, règle et met à jour un serveur zcs-ng seul, par Ansible, en plus de l'installeur
lancé à la main ([docs/installeur.md](installeur.md)).

**L'installeur reste la seule logique.** Chaque étape du rôle est une commande de `zcs-ng-installer`, celui du même
commit : le rôle le copie sur le serveur, écrit son fichier de réponses, apporte l'archive et les paquets des
modules, puis le lance. Le rôle ne choisit aucune valeur à sa place : une variable vide laisse sa clé hors du
fichier de réponses, et l'installeur applique son propre défaut. Autour de chaque commande, le rôle ne fait que
deux choses : vérifier ce qu'on lui donne, et décider si une étape rejouée a encore quelque chose à faire.

## Ce qu'il faut

- Sur le contrôleur : ansible-core 2.12 ou plus récent, et aucune collection (seulement `ansible.builtin`).
  - Essayé avec la 2.16.3 de noble (poche *release*) et avec la 2.12.0-1ubuntu0.1 de jammy-updates. Celle de la poche
    *release* de jammy, la 2.12.0-1, ne s'installe pas.
  - Passé à ansible-lint 26.10.1 (profil `production`, sur ansible-core 2.21.5).
- Sur le serveur : Ubuntu 22.04 ou 24.04, Python 3, un accès root (`become`). Ce que l'installeur demande en plus,
  il le vérifie lui-même (`check`).
- Un inventaire hors du dépôt : copier `inventaire-exemple/`, puis le remplir. L'exemple n'a que des noms et des
  adresses réservés aux exemples (`exemple.test`, `192.0.2.0/24`, `2001:db8::/32`).

## Utilisation

Depuis ce répertoire, qui porte `ansible.cfg` :

```sh
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=check     # vérifie, ne change rien à Zimbra
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=install   # 25 à 30 minutes
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=status
```

**L'étape se donne par `-e`, à chaque fois.** `zcs_ng_step` n'a pas de défaut : sans elle, rien ne part. Elle n'a pas
sa place dans l'inventaire, où elle se rejouerait à chaque passage. Le playbook traite un serveur après l'autre
(`serial: 1`).

## Étapes

| `zcs_ng_step` | Commande | Ce que le rôle fait autour | Rejouée |
|---|---|---|---|
| `check` | `check` | installeur, fichier de réponses ; l'archive avant une installation | ne change rien à Zimbra |
| `install` | `install`, puis `configure` | voir « Première installation » | sur un serveur installé : `status` seulement |
| `configure` | `configure` | paquets des modules qui manquent, fichier de réponses | refait les réglages qui ont bougé, réinstalle les modules |
| `status` | `status` | rien n'est écrit ; dit si le fichier de réponses ou l'installeur du serveur diffèrent | ne change rien |
| `prepare-upgrade` | `prepare-upgrade` | archive de la GA suivante, fichier de réponses | déjà préparée pour la même archive : rien |
| `upgrade` | `upgrade` | exige `zcs_ng_snapshot_taken=true` | faite : rien |
| `reopen` | `reopen` | fichier de réponses | rien à rouvrir : rien |

La sortie de l'installeur s'affiche telle quelle après chaque commande, et son code décide de la suite. Le journal
reste celui de l'installeur, `/var/log/fluid-ng-installer.log`. L'installeur garantit qu'aucun secret ne passe par sa
sortie ([docs/installeur.md](installeur.md), « Utilisation »).

**Pendant une mise à jour**, de `prepare-upgrade` à `reopen`, `install` et `configure` refusent. `configure`
poserait la source apt du `zimbra-core` en place par-dessus celle de la nouvelle archive, et Zimbra est arrêté.

### Première installation

Comme à la main : un module s'installe après Zimbra, dont ses paquets dépendent, et `MODULES` ne nomme que des
paquets installés.

1. Le mot de passe de l'administrateur, s'il est donné (voir « Mots de passe »).
2. L'installeur, l'archive, puis le fichier de réponses, avec `MODULES` vide.
3. `zcs-ng-installer install`.
4. Les paquets de `zcs_ng_modules`, le fichier de réponses avec `MODULES`, puis `zcs-ng-installer configure`.

`check` sur un serveur vierge écrit aussi `MODULES` vide : il vérifie ce qu'`install` lancera.

Sur un serveur installé, `check` écrit `MODULES` en entier. Le paquet d'un module qu'on vient d'ajouter à
`zcs_ng_modules` n'est posé qu'à l'étape `configure` : le rôle le nomme à l'installeur (`FLUID_NG_MODULES_TO_INSTALL`),
dont le `check` le dit (« paquet absent, que le rôle Ansible pose avant configure ») au lieu de refuser, et fait
quand même les contrôles du module, ceux du webmail par exemple.

### Un serveur déjà installé

`install` y est une garde, et ne change rien. Il vérifie que :

- chaque module de `zcs_ng_modules` a son paquet ;
- le fichier de réponses du serveur est celui qu'écrirait l'inventaire ;
- `status` passe.

Sinon, le passage s'arrête et dit quelle étape s'applique. Un réglage changé dans l'inventaire, un module ajouté :
`configure`. `--check --diff` montre d'abord ce qu'il écrirait.

## Variables

Les clés sont celles de [fluid-ng.conf.example](../../installeur/fluid-ng.conf.example). Le fichier de réponses est
`/root/zcs-ng.conf` (`zcs_ng_answers_file`), en 0600.

| Variable | Clé | Remarque |
|---|---|---|
| `zcs_ng_hostname` | `HOSTNAME` | `inventory_hostname` par défaut ; `hostname -f` doit le rendre |
| `zcs_ng_domain` | `DOMAIN` | obligatoire |
| `zcs_ng_admin` | `ADMIN` | |
| `zcs_ng_ip`, `zcs_ng_timezone`, `zcs_ng_min_ram_mb` | `IP`, `TIMEZONE`, `MIN_RAM_MB` | |
| `zcs_ng_mariadb_upgrade_max_min` | `MARIADB_UPGRADE_MAX_MIN` | en minutes, 720 par défaut ; voir « MariaDB d'une version majeure à l'autre » dans [installeur.md](installeur.md) |
| `zcs_ng_orphan_zimlets` | `ORPHAN_ZIMLETS` | migration d'un serveur zcsplus seulement : vide (par défaut), `remove` (`retirer`) ou `keep` (`garder`), pour les zimlets déployés qu'aucun paquet ne porte : avec `remove`, `upgrade` retire ceux que `prepare-upgrade` a listés, et eux seuls. Lue par `prepare-upgrade`, qui garde le choix pour `upgrade` : à passer à `prepare-upgrade` (`-e` ou inventaire). Passée à `upgrade` avec une autre valeur, elle y est dite ignorée. Avec des zimlets sans paquet et sans terminal, ce qu'est toujours le rôle, `prepare-upgrade` refuse tant qu'elle est vide. Voir [migration-zcsplus.md](migration-zcsplus.md) |
| `zcs_ng_first_day_of_week` | `FIRST_DAY_OF_WEEK` | `"0"` à `"6"`, entre guillemets ; lu à la première installation seulement |
| `zcs_ng_archive`, `zcs_ng_archive_sha256` | `ARCHIVE`, `ARCHIVE_SHA256` | voir « L'archive » |
| `zcs_ng_trusted_proxies`, `zcs_ng_admin_networks`, `zcs_ng_modules` | `TRUSTED_PROXIES`, `ADMIN_NETWORKS`, `MODULES` | listes ; `zcs_ng_modules` vaut `[zcs-ng-spell, zcs-ng-convert]` par défaut, voir « Modules » |
| `zcs_ng_spell` | `SPELL` | `non` pour renoncer au correcteur ; voir « Modules » |
| `zcs_ng_convert` | `CONVERT` | `non` pour renoncer à l'aperçu et à l'index des pièces jointes sans que `check` le dise |
| `zcs_ng_office` | `OFFICE` | OnlyOffice : vide (aucun), `local` ou `distant` ; voir « OnlyOffice » |
| `zcs_ng_office_url` | `OFFICE_URL` | avec `distant` seulement : le relais de la machine office, `https://<nom>[:port]/` |
| `zcs_ng_office_ca` | `OFFICE_CA` | avec `distant` seulement : un chemin absolu ; vide, le défaut de l'installeur (`/root/fluid-ng-installer/office-ca.pem`) ; `systeme`, les autorités du système |
| `zcs_ng_firewall`, `zcs_ng_hsts` | `FIREWALL`, `HSTS` | les mots de l'installeur : `oui`, `non` ou `externe` pour `FIREWALL`, obligatoire et sans valeur par défaut (voir « Pare-feu » dans [installeur.md](installeur.md)), `auto`, `oui` ou `non` pour `HSTS` |
| `zcs_ng_open_console` | `OPEN_CONSOLE` | la console (9071) : `"no"` (`non`) par défaut, à `ADMIN_NETWORKS` seulement ; `ngadmin`, à tout le réseau pour `/ngadmin/` seul, la console d'administration de Zimbra gardée à `ADMIN_NETWORKS` par le proxy ; `all` (`tout`), à tout le réseau avec la console d'administration de Zimbra. 7071 reste à `ADMIN_NETWORKS`. `"no"` entre guillemets : sans eux, YAML lit un booléen, qu'`argument_specs` refuse. L'installeur refuse une autre valeur que `no` sans `zcs-ng-admin` et `zcs-ng-2fa` dans `zcs_ng_modules`, ou avec `zcs_ng_firewall: non` ; il l'accepte avec une ALERTE, qui compte les administrateurs sans second facteur enrôlé : les enrôler d'abord. Voir « Console ouverte au réseau » dans [installeur.md](installeur.md) |
| `zcs_ng_apt_repository`, `zcs_ng_apt_uri` | `APT_REPOSITORY`, `APT_URI` | `fluid-ng` (ou `zcs-ng`, son ancien nom), `miroir-zimbra`, `non` |
| `zcs_ng_apt_key` | `APT_KEY` | essais seulement, jamais en production : la clé d'essai, un fichier du contrôleur, copiée en `/root/zcs-ng-apt-essai.asc` (root, 0644) ; avec `zcs_ng_apt_repository: fluid-ng`. Voir `docs/installeur.md`, « Dépôt apt » |

En plus : `zcs_ng_step`, `zcs_ng_snapshot_taken`, `zcs_ng_admin_password`, `zcs_ng_archive_url`,
`zcs_ng_archive_local`, `zcs_ng_modules_source`, `zcs_ng_module_files`, `zcs_ng_installer_path`
(`/usr/local/sbin/zcs-ng-installer`) et `zcs_ng_poll_interval`. `roles/zcs_ng/meta/argument_specs.yml` les décrit
toutes, et Ansible les vérifie avant la première tâche.

**Le défaut de `zcs_ng_modules`, `[zcs-ng-spell, zcs-ng-convert]`, demande le dépôt zcs-ng.** C'est le seul qui porte
`zcs-ng-spell`, le `zimbra-spell-components` 2.0.24 dont il dépend, et `zcs-ng-convert`. Ce dernier prend aussi
LibreOffice et poppler-utils dans l'archive d'Ubuntu, que le serveur doit joindre. Sans le dépôt zcs-ng
(`zcs_ng_apt_repository: miroir-zimbra` ou `non`), la tâche « Chaque module nommé installé » échoue.
`zcs_ng_modules_source: files` n'y change rien : elle n'accepte que les paquets que `zcs_ng_modules` nomme, et
`zimbra-spell-components` n'en est pas. Pour installer sans correcteur ni conversion, le dire : `zcs_ng_modules: []`,
`zcs_ng_spell: non` et `zcs_ng_convert: non`. `check` ne le signale plus, et une mise à jour depuis une archive qui
avait zimbra-spell n'est plus refusée.

**Ce que le rôle refuse avant tout.** L'installeur lit son fichier ligne à ligne, et `#` y ouvre un commentaire. Une
valeur ne porte donc ni saut de ligne, ni `#`, ni guillemet, et un élément de liste ne porte pas d'espace. Une
empreinte compte 64 chiffres hexadécimaux en minuscules.

## Mots de passe

L'installeur tire sur place les mots de passe des services (LDAP, MariaDB). Ils ne quittent jamais le serveur, et
le rôle n'y touche pas.

Celui de l'administrateur peut venir de l'inventaire, `zcs_ng_admin_password`, prévu pour ansible-vault :

```sh
ansible-vault create <inventaire>/group_vars/zcs_ng/vault.yml   # vault_zcs_ng_admin_password: ...
```

```yaml
# <inventaire>/group_vars/zcs_ng/main.yml
zcs_ng_admin_password: "{{ vault_zcs_ng_admin_password }}"
```

- Le rôle l'écrit dans `/root/fluid-ng-installer/admin-password` (0600, répertoire en 0700) avant la première
  installation, et l'installeur le prend au lieu d'en tirer un. Une fois Zimbra installé, le rôle n'y touche plus :
  le changer dans l'inventaire ne change pas celui de Zimbra.
- Sans lui, l'installeur en tire un, qui reste sur le serveur dans ce même fichier. Le rôle ne le rapporte pas au
  contrôleur.
- Toute tâche qui le manipule est en `no_log` : il n'apparaît ni dans la sortie, ni avec `-vvv`, ni avec `--diff`.
  Il ne passe sur aucune ligne de commande du rôle.
- **Caractères** : 12 à 128, parmi les lettres, les chiffres et `._,:@%+=~^/!?*-`. Le fichier de réponses de
  Zimbra, où l'installeur le recopie, est lu par le shell d'`install.sh`, puis `zmsetup` le passe entre apostrophes
  à une commande : rien qu'un shell prendrait pour lui. Un mot de passe refusé n'est pas affiché.

## L'archive

`install`, `prepare-upgrade` et `upgrade` demandent l'archive et `zcs_ng_archive_sha256`, la ligne
d'`archives.sha256`. Elle vient d'une de trois façons :

- `zcs_ng_archive_url` : téléchargée sur le serveur (`get_url`), et gardée seulement si son empreinte est la bonne ;
  déjà là avec la bonne empreinte, elle n'est pas téléchargée de nouveau ;
- `zcs_ng_archive_local` : copiée depuis le contrôleur ;
- ni l'une ni l'autre : déjà posée sur le serveur, à `zcs_ng_archive`.

`zcs_ng_archive` vaut par défaut `/var/tmp/<nom du fichier>`. L'installeur vérifie de nouveau l'empreinte avant de
s'en servir. L'archive reste sur le serveur après l'installation : c'est à l'administrateur de la retirer.

### L'archive en dossier (GA 150a et après)

Avec `zcs_ng_archive_folder: true`, `zcs_ng_archive_url` (ou `_local`, ou `zcs_ng_archive`) nomme
`fluid-ng-ga150a-ubuntu<22|24>-amd64.tgz`, et `zcs_ng_archive_sha256` est la somme de ce fichier (elle contrôle le téléchargement).
Le rôle l'extrait sous `zcs_ng_archive_dir` (`/var/tmp` par défaut : un répertoire que `apt` peut lire, pas `/root`) et lance
l'installeur qui est en haut du dossier extrait. Le fichier de réponses ne porte alors ni `ARCHIVE` ni `ARCHIVE_SHA256` :
l'installeur prend son propre dossier et le vérifie contre `MANIFEST.sha256`. Le rôle ne pose pas d'installeur à lui
(`zcs_ng_installer_src` et `zcs_ng_installer_path` ne servent pas), et il reconnaît une montée préparée par la somme de ce
manifeste. Pour monter à une GA plus récente, donnez au rôle la nouvelle archive : il l'extrait à côté de l'ancien dossier et
lance le nouvel installeur.

## Modules

`zcs_ng_modules` nomme chaque module zcs-ng installé sur le serveur, et devient `MODULES`. Le webmail, `zcs-ng-front`,
en est un comme les autres : son paquet vient par la même voie, après Zimbra, et l'installeur pose sa route `/ng/`
après la console. L'avoir par défaut reste à décider. Avec lui, le nom du serveur ne doit pas mener aussi à 127.0.1.1
dans le fichier des hôtes du serveur : `check` le refuse ([docs/installeur.md](installeur.md), « Ce qu'il
faut »).

**Le correcteur.** zimbra-spell n'est plus dans l'archive : le correcteur de Classic est le module `zcs-ng-spell`
([docs/zcs-ng-spell.md](../zcs-ng-spell.md)). `zcs_ng_modules` vaut donc `[zcs-ng-spell]` par défaut, et un
serveur posé par le rôle a son correcteur, comme sous Zimbra. Un inventaire qui donne `zcs_ng_modules` le nomme
aussi, sinon Classic n'a plus de correcteur. Une mise à jour depuis une archive qui avait zimbra-spell refuse de le
perdre : sans `zcs-ng-spell` dans `MODULES`, il faut `zcs_ng_spell: non`. Avec `zcs_ng_modules_source: files`, le
`.deb` de `zcs-ng-spell` fait partie de `zcs_ng_module_files`, mais sa dépendance vient toujours du dépôt zcs-ng
(« Variables », plus haut).

- **Avant `configure` et `prepare-upgrade`**, le rôle vérifie qu'aucun module installé n'en manque : un module que
  `MODULES` ne nomme pas n'est pas revérifié après une mise à jour (l'alerte de `prepare-upgrade`). `zcs-ng-2fa` a
  son propre contrôle, et n'en est pas.
- **Les paquets** qui manquent sont installés avant `configure` :
  - `zcs_ng_modules_source: apt` (défaut) les prend dans le dépôt apt que l'installeur a posé
    (`APT_REPOSITORY=fluid-ng`), sans leurs Recommends (`install_recommends: false`, « Les Recommends des modules » de
    [installeur.md](installeur.md)). Il n'y installe que ceux qui manquent, sans mise à jour : les correctifs passent par
    apt, comme d'habitude ([maintenance.md](maintenance.md)).
  - `zcs_ng_modules_source: files` prend les `.deb` de `zcs_ng_module_files`, chacun avec son empreinte SHA-256,
    vérifiée sur le serveur avant `dpkg`. Un fichier plus récent que le paquet installé le met à jour.
  - **Avant d'installer**, le rôle attend qu'apt et dpkg soient libres, dix minutes au plus, avec les critères de
    l'installeur : personne ne tient les verrous de dpkg et des listes d'apt (`fuser` nomme qui les tient),
    `apt-daily` et `apt-daily-upgrade` ne tournent pas, ni un `unattended-upgrade` lancé à la main. L'installeur
    remet les minuteries d'apt à la fin d'`install`, juste avant les modules, et une minuterie manquée se rattrape
    aussitôt. Or dpkg, que le module apt appelle pour un `.deb`, échoue sur le verrou sans attendre, et le
    `lock_timeout` du module ne le couvre pas. La voie apt a en plus un `lock_timeout` de dix minutes.
- `configure` réinstalle chaque module de `MODULES` (`<module>-config install` : route, nginx, service) : un
  `configure` rejoué avec des modules compte donc toujours un changement.

## OnlyOffice

`zcs_ng_office` dit où tourne le Document Server, comme `OFFICE` pour l'installeur
([docs/installeur.md](installeur.md), « OnlyOffice : deux paquets, le Document Server ici ou ailleurs ») :

- vide (défaut) : pas d'OnlyOffice. `zcs_ng_modules` ne nomme alors ni `zcs-ng-office` ni `zcs-ng-office-ds` ;
- `local` : le Document Server sur ce serveur, `zcs-ng-office` et `zcs-ng-office-ds` dans `zcs_ng_modules` ;
- `distant` : le Document Server sur la machine office (`ROLE=office`), `zcs-ng-office` seul dans `zcs_ng_modules`,
  avec `zcs_ng_office_url` et, au besoin, `zcs_ng_office_ca`.

Dans les deux cas, `zcs_ng_modules` nomme aussi `zcs-ng-convert` et `zcs-ng-front`, et `zcs_ng_convert` n'est pas
`non` : l'aperçu passe d'abord par la conversion, et l'éditeur s'ouvre dans le webmail. Le rôle refuse avant tout ce
que l'installeur refuserait, avant de poser le moindre paquet : `zcs-ng-office-ds` viendrait sinon avec les autres.

```yaml
zcs_ng_office: distant
zcs_ng_office_url: https://office.exemple.test/
zcs_ng_modules: [zcs-ng-spell, zcs-ng-convert, zcs-ng-front, zcs-ng-office]
```

- **`OFFICE_CA`** : laissée vide, la clé n'est pas écrite, et l'installeur prend
  `/root/fluid-ng-installer/office-ca.pem`, qu'il remet à root, en 0600, au `configure`. `systeme` l'écrit vide : nginx croit alors les autorités du système pour le
  certificat du relais, quand celui-ci en vient (Let's Encrypt, par exemple).
- **Les secrets restent hors du rôle.** En `distant`, le secret JWT de la machine office (`office-jwt`) et le
  certificat de son relais sont copiés avant `configure`, au même chemin, à root, en 0600 : l'installeur de la machine office
  dit lesquels et où (`status`). `configure` refuse sans eux, et le `status` des deux machines donne la même empreinte
  du certificat.
- **Première installation** : `OFFICE`, `OFFICE_URL` et `OFFICE_CA` attendent avec `MODULES`, vide jusqu'aux
  paquets. `check` refuse un `OFFICE` dont les modules ne sont pas dans `MODULES` : les clés ne sont écrites que pour
  le `configure` qui suit `install`.
- **La machine office elle-même** (`ROLE=office`) n'est pas encore dans le rôle : voir « Ce qui n'y est pas ».

## Mise à jour d'une GA à la suivante

Trois passages, les commandes de l'annexe de [docs/installeur.md](installeur.md) (« Annexe : `check`,
`prepare-upgrade` et `upgrade`, une par une »). À la main, sur le serveur, on mettrait à jour par `full-upgrade`, qui
demande « oui » à un terminal : le rôle n'en a pas. L'instantané de la machine se prend entre le premier passage et le
deuxième, et le rôle ne le prend pas.

```sh
# l'archive de la nouvelle GA et son empreinte dans l'inventaire, puis :
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=prepare-upgrade
# instantané de la machine, Zimbra arrêté
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=upgrade -e zcs_ng_snapshot_taken=true
# essais depuis ADMIN_NETWORKS, puis décision
ansible-playbook -i <inventaire> zcs-ng.yml -e zcs_ng_step=reopen
```

- **`prepare-upgrade`** déjà fait pour la même archive (état `prepare`, même `ARCHIVE_SHA256`) n'est pas relancé.
  Dans tout autre état, l'installeur décide, et refuse s'il le faut.
- **`upgrade`** ne part pas sans `zcs_ng_snapshot_taken=true`, quand l'état le permet (`prepare`, ou une reprise
  après `echec-retrait`, `attente-install`, `echec-controle`, `echec-paquets`, `echec-configure` ou `echec-2fa`).
  Après `echec-retrait` (route de zcsplus : le retrait de ses paquets a échoué, avant `install.sh`), elle rejoue ce
  retrait, puis `install.sh`. Faite (état `fait`), elle n'est pas relancée. Dans tout autre état, l'installeur
  refuse, avec ses propres mots.
- **`reopen`** rouvre après `upgrade`, ou abandonne une mise à jour préparée.
- **`install.sh` tourne une demi-heure.** Le rôle lance chaque commande en tâche détachée (`async`) et la suit toutes
  les `zcs_ng_poll_interval` secondes. Une session SSH perdue n'interrompt pas l'installeur, qui ignore de toute façon
  les déconnexions pendant `upgrade`. Le délai d'`upgrade` est la borne d'`install.sh` (90 minutes), plus celle de
  `mariadb-upgrade` (`zcs_ng_mariadb_upgrade_max_min`, 720 minutes par défaut), plus une demi-heure.
- **MariaDB d'une version majeure à l'autre** : la première partie de la migration se joue à la main, entre
  `prepare-upgrade` (puis l'instantané) et `upgrade`. Sans sa marque, `upgrade` refuse et l'état reste `prepare` : on
  la joue, puis on relance le rôle avec `zcs_ng_step=upgrade`.
- **Le retour arrière** reste celui de l'installeur : `reopen` avant `upgrade`, l'instantané après.

## Mode `--check`

`--check` lance `check` et `status`, qui ne changent rien. Les autres commandes de l'installeur ne partent pas, et
les fichiers ne sont pas écrits : `--check --diff -e zcs_ng_step=configure` montre ce que `configure` écrirait dans
le fichier de réponses.

## Plusieurs serveurs, plus tard

Pour l'instant, chaque serveur de l'inventaire est un zcs-ng seul : l'installeur ne sait installer que celui-là
([docs/installeur.md](installeur.md), « Ce qui n'y est pas encore »). Le rôle ne ferme pas la porte à
l'assistant de déploiement sur plusieurs serveurs :

- toute valeur se prend par serveur (`host_vars`) ou par groupe (`group_vars`), sans rien de global ;
- le playbook va un serveur à la fois (`serial: 1`), et s'arrête au premier échec : c'est l'ordre qu'une mise à
  jour sur plusieurs serveurs demandera (le maître LDAP d'abord, puis les autres) ;
- le rôle n'a aucune logique de Zimbra à lui : quand l'installeur saura poser un serveur d'un rôle donné (LDAP, MTA,
  boîtes, proxy), le rôle lui passera les mêmes clés, et l'ordre des serveurs viendra du playbook.

## Essais

```sh
installeur/ansible/essais/role.sh <travail>
```

1. Les lignes de `zcs-ng-installer` que le rôle lit pour dire qu'un changement a eu lieu sont toujours les siennes
   (`zcs_ng__configure_change_lines`, `zcs_ng__reopen_change_lines` dans `roles/zcs_ng/vars/main.yml`).
2. Dans une noble jetable (ou une jammy, avec `SUITE=jammy`), en root, avec l'ansible-core de la version, le rôle
   joue chaque étape contre `essais/faux-installeur`. Celui-ci a la même interface que l'installeur (commandes, fichier de réponses,
   codes de sortie, fichiers d'état, lignes lues par le rôle), sans Zimbra. L'essai vérifie :
   - l'expression du rôle sur les lignes de l'installeur, comme `run.yml` la cherche : le pare-feu chargé est compté
     comme un changement, celui du serveur de courrier comme celui de la machine office, et son retrait aussi ; ses
     autres lignes (`déjà à jour`, celles de `status`) et une `ALERT` qui le nomme ne le sont pas ;
   - les refus avant tout (étape absente, `#` dans une valeur, mot de passe interdit, deux origines d'archive) ;
   - `MODULES` vide pour `check` et `install` sur un serveur vierge, puis nommé pour `configure` ;
   - le mot de passe donné, en 0600, que l'installeur prend ;
   - `install` rejoué : `status` seulement, `changed=0` ; refusé si l'inventaire a changé ;
   - un module installé hors de `zcs_ng_modules` ;
   - `check` sur un serveur installé, un module sans son paquet : nommé à l'installeur, dit, pas refusé, rien de
     posé ;
   - `--check` ;
   - les écarts que `status` signale ;
   - le verrou de dpkg tenu 12 secondes par un autre processus pendant `configure` : le rôle attend, et le paquet du
     module n'est posé qu'une fois le verrou rendu (`/var/log/dpkg.log`) ;
   - toute la mise à jour avec ses gardes : préparée deux fois, `configure` et `install` pendant la fenêtre, `upgrade`
     sans instantané, puis rejoué, `reopen` deux fois, `upgrade` sans `prepare-upgrade` ;
   - deux reprises : après `echec-paquets`, l'état posé à la main, et après `echec-retrait`, où le faux installeur
     s'arrête une fois (`retrait-echoue`). Chaque fois, l'instantané redemandé, puis `upgrade` jusqu'à « fait », puis
     `reopen` ;
   - OnlyOffice : les refus du rôle avant l'installeur (`OFFICE_URL` sans `distant`, une adresse en `http`, un
     `OFFICE_CA` relatif, les modules qui ne vont pas avec `zcs_ng_office`), rien d'appelé ni de posé ; `OFFICE` et
     `OFFICE_URL` retenus avec `MODULES` sur un serveur vierge ; puis les clés écrites, lues par les fonctions de
     l'installeur lui-même (`office_answers`, que le faux installeur prend dans `zcs-ng-installer`) : le chemin par
     défaut d'`OFFICE_CA` quand la clé manque, vide avec `systeme`, l'adresse remise en forme (`:09443` devient
     `:9443/`) ; `configure` qui pose `zcs-ng-office`, `status` sans écart, et l'écart quand l'inventaire n'a plus
     OnlyOffice ;
   - `zcs_ng_orphan_zimlets` : absente du fichier de réponses par défaut ; `retirer` écrite telle quelle, et lue
     `remove` par la lecture de l'installeur lui-même (que le faux installeur prend dans `zcs-ng-installer`) ; une
     valeur hors liste refusée par `argument_specs`, l'installeur pas appelé ;
   - `zcs_ng_open_console` : `OPEN_CONSOLE=no` écrit par défaut ; `tout` écrit tel quel, et lu `all` par la lecture
     de l'installeur lui-même (que le faux installeur prend dans `zcs-ng-installer`) ; une valeur hors liste refusée
     par `argument_specs`, l'installeur pas appelé ;
   - le mot de passe absent de toutes les sorties, `-vvv` et `--diff` compris.

`ansible-lint` se lance depuis ce répertoire (`.ansible-lint`, profil `production`). Il n'est pas dans le dépôt : un
environnement à part, aux versions publiées depuis au moins huit jours.

## Ce qui n'y est pas

- **La machine office** (`ROLE=office` de l'installeur, plus tard `zcs_ng_role: office`) : le rôle pose des serveurs
  de courrier, OnlyOffice compris (« OnlyOffice »), mais pas encore la machine office. Il n'écrit donc ni `ROLE`, ni
  `OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` ou `OFFICE_CA_COURRIER`. La machine office se pose avec l'installeur à la main.
  L'expression qui lit `configure` compte déjà son pare-feu.
- **Les secrets de la machine office** : le rôle ne copie ni `office-jwt` ni le certificat du relais d'une machine à
  l'autre (« OnlyOffice »).
- **Plusieurs serveurs** : voir plus haut.
- **Galaxy** : le rôle n'y est pas publié. Il va avec l'installeur du même commit, et `meta/main.yml` ne porte pas de
  `galaxy_info` (le dépôt n'a pas encore de licence).
