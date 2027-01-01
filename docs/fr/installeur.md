# Installeur Fluid-NG

Zimbra ne publie plus d'installeur FOSS pour la 10.x. Nous construisons l'archive depuis les sources
(`outils/conteneur/`), et `installeur/fluid-ng-installer` l'installe sans interaction sur un serveur
seul, puis pose les réglages que l'archive ne pose pas.

## Ce qu'il faut

- Ubuntu 22.04 ou 24.04, amd64, au moins 8 Go de mémoire : `check` demande 7 500 Mo, seuil que `MIN_RAM_MB`
  change.
- `hostname -f` rend le nom complet du serveur, et ce nom se résout (DNS ou `/etc/hosts`) en une
  adresse portée par la machine, hors boucle locale. Sur une machine sans Zimbra, le fichier des hôtes n'a pas besoin de
  porter la ligne « adresse nom » que veut `install.sh` : l'installation l'écrit (« Le fichier des hôtes »). Sur un
  serveur installé, avec le webmail dans `MODULES`, il ne doit mener à aucune autre adresse de boucle que 127.0.0.1 : la
  ligne `127.0.1.1 <nom>` qu'Ubuntu écrit dans `/etc/hosts` est refusée par `check`. Le webmail appelle en effet Zimbra par ce nom, à travers le proxy de la machine : il arriverait de
  127.0.1.1, qui n'est pas parmi les pairs de confiance du proxy, et Zimbra verrait cette adresse pour tous ses
  utilisateurs. Sans le webmail, `check` le signale par une alerte.
- Un serveur seul : un Zimbra déjà installé dont l'annuaire compte plusieurs serveurs est refusé (« Un serveur
  seul », sous « Mise à jour d'une installation »).
- L'archive `zcs-10.1.21_GA_<n>.UBUNTU<22|24>_64.<date>.tgz` et son empreinte SHA-256.
- Les ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 et 7071 libres.
- Pour le correcteur orthographique de Classic, le module `fluid-ng-spell`. Son paquet s'installe une fois Zimbra en
  place, après `install`, puisqu'il dépend de `zimbra-proxy` et de `zimbra-store`. On le nomme ensuite dans `MODULES`,
  puis on lance `configure`. zimbra-spell n'est plus dans l'archive (zm-build 0010) : sans `fluid-ng-spell`, Classic
  n'a pas de correcteur, et `check` le dit. L'installeur ne pose aucun paquet de module ; le rôle Ansible pose
  `fluid-ng-spell` par défaut.
- Pour l'aperçu et l'index des pièces jointes sans OnlyOffice, le module `fluid-ng-convert`, nommé dans `MODULES` comme
  le correcteur. Il prend LibreOffice (writer, calc, impress, math), poppler-utils et poppler-data dans l'archive
  d'Ubuntu, que la sécurité d'Ubuntu tient à jour : le serveur doit la joindre, ou un miroir. `APT_REPOSITORY` ne
  touche pas aux sources d'Ubuntu. Sans lui dans `MODULES`, `check` le dit, sauf avec `CONVERT=non`. Son service est
  borné à 2 Go de mémoire : sous `MIN_RAM_MB` plus 2 048 Mo, `check` le dit par une alerte, sans refuser. Le rôle
  Ansible le pose par défaut.

## Avant l'installation : ports, écrans, fichier de réponses

- **Ports** : les ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 et 7071 doivent être libres (un serveur neuf les a libres).
- **Écrans** : l'installeur utilise `whiptail`. S'il dit qu'il manque : `apt-get install -y whiptail`, puis relancez `./fluid-ng-installer`.
- **Fichier de réponses** : si un essai précédent a laissé `/root/fluid-ng.conf`, le premier écran demande « Reprendre » ou « Recommencer ».

## Utilisation

Depuis l'archive (la GA 150a et après) : la télécharger, vérifier son empreinte, l'extraire là où apt peut la lire (sous
`/opt`, pas sous `/root` : apt lit les paquets sous le compte `_apt` ; ni sous `/var/tmp`, que tout le monde peut écrire et qui est nettoyé après 30 jours), puis lancer l'installeur depuis le dossier.

```sh
tar xzf fluid-ng-ga159-ubuntu24-amd64.tgz -C /opt && cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer init                                 # deux questions, écrit /root/fluid-ng.conf
./fluid-ng-installer check                                # ne change rien
./fluid-ng-installer install                              # environ 40 minutes
./fluid-ng-installer status
```

Il n'y a ni `ARCHIVE` ni `ARCHIVE_SHA256` à donner : le dossier est l'archive. `MANIFEST.sha256`, écrit à la fabrication de
l'archive, liste le SHA-256 de chaque fichier du dossier : `check`, `install`, `prepare-upgrade` et `upgrade` le vérifient, et
refusent un dossier où un fichier diffère ou manque, ou dont un fichier n'est pas dans le manifeste (`install.sh` installe tous les `packages/*.deb`, listés ou non). Lancé en root, l'installeur refuse aussi un dossier que quelqu'un d'autre aurait pu faire ou peut encore changer : chaque fichier et chaque dossier doit appartenir à root et n'être modifiable ni par le groupe ni par les autres, et de même chaque dossier au-dessus, sauf s'il a le bit collant. Extraire l'archive en root, sous `/opt`. Son empreinte tient lieu d'`ARCHIVE_SHA256` là où l'installeur
compare l'archive préparée à l'archive mise à jour. `FLUID_NG_ARCHIVE` nomme l'archive Zimbra dont elle est tirée. Pour
passer à une GA plus récente, extraire son archive et lancer l'installeur de ce dossier : c'est l'installeur de cette GA.

Depuis un dépôt cloné (un `.tgz` nommé par `ARCHIVE`, comme avant) :

```sh
cp installeur/fluid-ng.conf.example /root/fluid-ng.conf    # puis le remplir, avec ARCHIVE et ARCHIVE_SHA256
installeur/fluid-ng-installer check   /root/fluid-ng.conf   # ne change rien
installeur/fluid-ng-installer install /root/fluid-ng.conf   # environ 40 minutes
installeur/fluid-ng-installer status  /root/fluid-ng.conf
```

Un module (`fluid-ng-admin`, `fluid-ng-eas`, `fluid-ng-spell`, `fluid-ng-convert`, `fluid-ng-gateway`, `fluid-ng-front`) se pose après `install` : son paquet par
apt, sans ses Recommends (`apt-get install --no-install-recommends <module>`, « Les Recommends des modules »), puis son
nom dans `MODULES`, puis `configure`. `check` refuse un module de `MODULES` dont le paquet n'est pas
installé. Le rôle Ansible, lui, pose ce paquet à son étape `configure`, après son `check` : il nomme ces modules à
l'installeur (`FLUID_NG_MODULES_TO_INSTALL`), dont le `check` les dit au lieu de les refuser, et fait quand même leurs
contrôles (ceux du webmail). Avant de les installer, `configure` attend que Zimbra réponde, par la page de connexion à travers le proxy,
trois minutes au plus : l'installation du webmail vérifie que Zimbra lui répond, et mailboxd peut être encore en train
de démarrer.

Dans ce document, « la console » est le module `fluid-ng-admin`, servi sur le port d'administration du proxy (9071).
Celle de Zimbra, sur 7071, est appelée « la console d'administration de Zimbra ». Le pare-feu ouvre les deux ports
ensemble à `ADMIN_NETWORKS` ; `OPEN_CONSOLE` ouvre 9071 seul à tout le réseau (« Console ouverte au réseau »).

Pour passer à la GA suivante, voir « Mise à jour d'une installation » : `full-upgrade`, puis `reopen`. Le rôle Ansible
`fluid_ng` ([installeur/ansible/README.md](../../installeur/ansible/README.md)) lance les mêmes commandes, la mise à jour en
trois étapes (`prepare-upgrade`, `upgrade`, `reopen`).

Le fichier de réponses est lu comme des données (`CLÉ=valeur`, clés connues seulement) : il
n'est jamais exécuté. Chaque commande se rejoue. Ce qui est déjà en place est laissé tel quel, et
`configure` suffit pour changer un réglage après coup.

Les mots de passe des services sont tirés sur place, et le fichier de réponses de Zimbra qui les
contient est effacé après l'installation : Zimbra garde ce dont il a besoin dans son
`localconfig`. Le mot de passe de l'administrateur reste dans `/root/fluid-ng-installer/admin-password`
(0600). Rien de secret ne passe à l'écran ni dans `/var/log/fluid-ng-installer.log`.

## Écrans

Lancé sans argument, dans un terminal, l'installeur pose ses questions sur des écrans (whiptail) au lieu de la ligne de
commande, et lance lui-même `check`, `install`, les paquets des modules, `configure` et `status`. C'est le même
installeur : chaque écran aboutit au fichier de réponses, et toutes les commandes restent disponibles.

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64 && ./fluid-ng-installer     # en root, dans un terminal d'au moins 80 x 24
```

Les écrans, dans l'ordre :

1. **Fichier de réponses.** Si `/root/fluid-ng.conf` existe : reprendre avec ses valeurs, ou recommencer (l'ancien
   fichier est gardé en copie ; rien n'est changé avant le début de l'installation).
2. **Vérification de la machine.** Lance `check` sur le fichier de réponses (son dépôt apt, `IP`, `MIN_RAM_MB`...
   compris, mais pas `MODULES` : leurs paquets ne sont pas encore installés) et montre ce qu'il dit. Si le fichier est
   recommencé, le contrôle juge la machine avec les seuls défauts. Un refus peut être rejoué après correction à la main.
3. **Nom du serveur et domaine du courrier.** Avertit si le nom ne mène à aucune adresse, ni dans le fichier des hôtes ni dans le DNS.
4. **Modules.** Les modules à installer (`fluid-ng-front`, `-admin` et `-2fa` cochés), avec leurs dépendances.
5. **Résumé**, avec ce que l'installation écrit dans le fichier des hôtes quand il le faut (« Le fichier des hôtes »), puis **Installation** avec une barre de progression : `install`, les paquets des modules, `configure`,
   `status`. En cas d'échec, l'écran dit la commande à relancer.

Aucune question sur le pare-feu ni sur les réseaux : les écrans écrivent `FIREWALL=yes` (les ports internes de Zimbra fermés au
réseau) et `OPEN_CONSOLE=ngadmin` (la console de fluid-ng répond à tout le monde), et laissent l'ancienne console de Zimbra
(7071) fermée au réseau (« Console ouverte au réseau », « Ouvrir l'ancienne console de Zimbra »). Une valeur déjà dans le fichier
l'emporte.

Le fichier de réponses est écrit en copie, relu par le lecteur de l'installeur, puis mis en place d'un seul geste
(`/root/fluid-ng.conf.before-<date>` garde l'ancien). Seules les clés des écrans changent ; commentaires, ordre et
autres lignes restent. Si l'installation est coupée après Zimbra et avant ses modules, relancer l'installeur propose de
continuer avec les modules du fichier.

Sans terminal (un tube, une tâche Ansible), l'installeur affiche l'usage : les commandes ci-dessus ne changent pas. Les
écrans refusent, avec un message qui dit quoi faire, si `whiptail` manque, si le terminal est plus petit que 80 x 24 ou
si `TERM` est `dumb` ou inconnu, ou si l'installeur n'est pas lancé depuis le dossier de l'archive (code 2), et s'il
n'est pas lancé en root (code 1). Les écrans
parlent anglais, ou français si la locale est française (UTF-8) ; les textes français sont le fichier
`fluid-ng-installer.fr`, lu comme des données et contrôlé contre `MANIFEST.sha256` comme le reste du dossier.

## Événements

Un programme qui suit l'installeur (les écrans neufs) lit ses événements au lieu de lire son journal. Avec
`FLUIDNG_INSTALLER_EVENTS=<fichier>` dans l'environnement, chaque commande ajoute à ce fichier une ligne de JSON par événement (JSON Lines,
UTF-8, créé en mode 600, en ajout, une écriture par ligne) et ne change rien d'autre. L'installeur tourne en root et ajoute à ce fichier : il refuse
(une fois, par une ligne de son journal et de sa sortie, sans écrire aucun événement) un fichier qui est un lien symbolique, qui n'est pas un fichier
régulier de l'utilisateur qui lance l'installeur, ou dont le mode dépasse 600 : donner un chemin dans un dossier où seul root écrit (pas `/tmp`), ou
laisser l'installeur créer le fichier ; sans la variable, rien n'est écrit et la sortie est la
même. Un champ ou un événement qu'un lecteur ne connaît pas est ignoré ; un identifiant documenté ici n'est jamais retiré.

| Champ | Où | Sens |
|---|---|---|
| `v` | tous | `1` |
| `t` | tous | l'heure, RFC 3339, UTC |
| `ev` | tous | `step`, `note`, `done` ou `fail` |
| `step`, `state` | `step` | l'étape et son état : `start`, `ok`, `skip` ou `fail` (`hosts` et `zimbra` sont `skip` quand Zimbra est déjà là) ; `n` et `of` (rang et total) quand ils sont connus |
| `step`, `reason`, `reason_en`, `hint_en`, `detail`, `resume`, `log` | `fail` | l'étape où c'est arrivé ; un code stable ; sa phrase anglaise ; le geste à faire ; les dernières lignes du journal ; `true` quand relancer l'installeur reprend ; le journal |
| `urls`, `admin`, `password_file`, `old_console_closed`, `log` | `done` | `{"webmail": …, "console": …}` ; l'adresse de l'administrateur telle que l'installeur la prend (`ADMIN` du fichier de réponses, ou `admin@<domaine>`) ; le fichier du mot de passe de l'administrateur (jamais son contenu) ; `true` quand 7071 est fermé au réseau ; le journal |

**Les étapes**, dans l'ordre (`fluid-ng-installer plan <fichier de réponses>` les imprime en JSON avec un poids en secondes) : `check`, `hosts` (l'écriture du
fichier des hôtes, « Le fichier des hôtes »), `zimbra` (install.sh), `modules` (l'étape apt, `fluid-ng-installer apt-modules <fichier de réponses> <paquets…>`),
`configure`, `status`. `done` est écrit par `status` quand rien n'est en défaut. `fluid-ng-installer hosts-plan <fichier de réponses>` dit avant
d'installer ce qui sera écrit dans le fichier des hôtes (rien ne change).

**Les raisons** d'un échec : `not_root`, `system_unsupported`, `hostname`, `dns`, `hosts_loopback`, `hosts_refused`, `hosts_loopback_first`,
`memory`, `archive`, `ports_busy`, `nft_missing`, `python3_missing`, `no_perl`, `no_syslog`, `opt_symlink`, `disk`, `zimbra_user`,
`installsh_failed` (une ligne d'échec de zmsetup), `installsh_stopped` (install.sh s'est arrêté de lui-même), `repo_unsigned` (le dépôt n'est pas signé par la clé de l'archive), `package_missing`, `apt_busy`, `disk_full`, `repo_403`, `repo_429`, `repo_<code>` (toute autre 4xx, `repo_404` par exemple),
`repo_5xx`, `repo_unreachable`, `status_faults` ; `error` pour toute autre. Les textes français sont ceux du programme, par étape et par
raison ; l'installeur n'envoie que les identifiants et le texte anglais.

## Le programme d'écrans

`fluid-ng-installer`, sans argument, dans un terminal, sur une machine sans Zimbra, lance le programme `fluid-ng-installer-screens` du
dossier quand il y en a un de confiance, et les écrans whiptail sinon. Il lance
`fluid-ng-installer-screens --installer <cet installeur> --answers <le fichier de réponses>`. Il est de confiance quand c'est un fichier
régulier (pas un lien) de l'utilisateur qui lance l'installeur, non inscriptible par le groupe ni par les autres, exécutable, listé dans
`MANIFEST.sha256` avec sa somme, et quand `--selftest` rend 0 en dix secondes. Quand l'une de ces conditions manque, la raison va au journal
de l'installeur et les écrans whiptail démarrent. `FLUIDNG_INSTALLER_SCREENS=whiptail` garde les écrans whiptail. Le programme appelle les
commandes de l'installeur (`check`, `hosts-plan`, `plan`, `install`, `apt-modules`, `configure`, `status`) et lit leurs événements
(« Événements ») ; il n'a besoin ni de whiptail ni des contrôles de terminal des écrans whiptail, et sur une machine qui a Zimbra les
écrans whiptail restent la façon de reprendre.

## Les comptes système du filtre de courrier

Le filtre a trois comptes système : celui où va un message signalé comme spam, pour l'apprentissage (`zimbraSpamIsSpamAccount`), celui d'un
message signalé comme non spam (`zimbraSpamIsNotSpamAccount`), et la quarantaine de l'antivirus. L'installeur les
nomme dans le domaine de messagerie dans les réponses qu'il donne à l'installation de Zimbra (`spam.<hasard>@<domaine>`,
`ham.<hasard>@<domaine>`, `virus-quarantine.<hasard>@<domaine>`). `configure` contrôle les trois réglages : un qui nomme un compte qui existe est
laissé ; un qui est vide, ou qui nomme un compte qui n'existe pas, reçoit un compte neuf dans le domaine de messagerie, fait comme compte système,
caché dans le carnet d'adresses, sans quota (trente jours de vie pour la quarantaine), et y est pointé ; le cache de mailboxd pour la configuration
globale est alors vidé. Le filtre de courrier relit les réglages à son prochain passage de configuration. Un compte de
quarantaine neuf fait redémarrer l'antivirus, amavis et le MTA par le démon de configuration de Zimbra : `configure` attend ce
redémarrage, trois minutes au plus, avant de finir.

## Réglages posés

| Réglage | Valeur | Pourquoi |
|---|---|---|
| `PROXYMODE` | `redirect` | le port 80 redirige vers 443, au lieu d'être fermé |
| `zimbraMailTrustedIP` (serveur) | adresse du serveur, 127.0.0.1 | mailboxd ne croit `X-Forwarded-For` que du proxy local. Sans ce réglage, les journaux d'audit montrent l'adresse du proxy, pas celle du client |
| `zimbraPublicServiceHostname`, `-Port 443`, `-Protocol https` (domaine) | nom du serveur | Autodiscover et les liens annoncent le proxy, pas mailboxd sur 8443 |
| pairs de confiance pour `X-Forwarded-For` | ce serveur, puis `TRUSTED_PROXIES` | voir plus bas |
| pare-feu | `FIREWALL` : `oui`, `non` ou `externe`, sans valeur par défaut ; avec `oui`, 7071 et 9071 ouverts à `ADMIN_NETWORKS`, et 9071 à tous avec `OPEN_CONSOLE` ; avec `externe` et la passerelle MCP, 7073 seul fermé sur la machine | voir « Pare-feu » et « Console ouverte au réseau » |
| second facteur des administrateurs | `ADMIN_SECOND_FACTOR` : `no` (défaut) ou `yes` | `no` : exigé de personne et proposé à personne ; les comptes reçoivent à la place le verrou de compte de Zimbra (« Verrou de compte des administrateurs ») et perdent le seuil de mots de passe faux à 0 qu'un `configure` plus ancien leur avait posé ; `yes` : exigé de chaque administrateur (« Second facteur des administrateurs ») |
| `zimbraPrefCalendarFirstDayOfWeek` (classe de service `default`) | `FIRST_DAY_OF_WEEK`, `1` (lundi) par défaut | à la première installation seulement : une mise à jour, `configure` ou `install` rejoué laissent une classe existante comme l'exploitant l'a réglée |
| `zimbraVersionCheckInterval` (global) | `0` | pas de vérification de version : le serveur n'appelle pas zimbra.com |
| `zimbraReverseProxyResponseHeaders` (configuration globale) | `Strict-Transport-Security: max-age=31536000`, les autres en-têtes déjà posés gardés | seulement si le certificat est reconnu par le système (`HSTS=auto`) : sinon, le navigateur refuserait ensuite toute exception de certificat. L'attribut n'est permis que sur le domaine ou la configuration globale, jamais sur le serveur ; l'en-tête vaut pour tout le proxy de l'hôte, hérité par chaque domaine sans valeur propre |
| `zimbraReverseProxySSLECDHCurve` (global) | `auto` (avant : `prime256v1`) | sans le mode FIPS, OpenSSL offre l'échange hybride X25519MLKEM768 ; le proxy est réécrit et rechargé. Sous une marque : voir « Les réglages TLS et leur marque » |
| `zimbraReverseProxySSLCiphers` (global) | la liste de Zimbra, puis `:!ARIA:!CAMELLIA` | ARIA et CAMELLIA exclues du proxy. Sous une marque |
| `zimbraMtaSmtpdTlsProtocols`, `zimbraMtaSmtpdTlsMandatoryProtocols`, `zimbraMtaSmtpTlsProtocols` (global) | `!SSLv2, !SSLv3, !TLSv1, !TLSv1.1` (avant : `!SSLv2, !SSLv3`) | TLS 1.0 et 1.1 restent fermés sur Postfix. Sous une marque, chacun la sienne |
| `zimbraMtaSmtpdTlsExcludeCiphers` (global) | `ARIA, CAMELLIA` (avant : vide ; les GA 131 et 132 posaient `aNULL, ARIA, CAMELLIA`) | ni ARIA ni CAMELLIA sur Postfix. Les suites anonymes (`aNULL`) restent offertes sur le port 25 : les MX d'un serveur les proposent encore à ses correspondants. Sous deux marques : voir « Les réglages TLS et leur marque » |
| `tls_eecdh_auto_curves`, `tls_ffdhe_auto_groups` (`main.cf` de Postfix) | vides | Postfix prend les listes d'OpenSSL, avec l'échange hybride. Pas de marque : voir plus bas |
| `zimbraReverseProxyAdminEnabled` (serveur) | `TRUE`, quand `MODULES` nomme `fluid-ng-admin` | la console passe par le port d'administration du proxy (9071) ; voir « Routes des modules » |
| modules | `MODULES` | `/usr/sbin/<module>-config install` pour chacun ; la console (`fluid-ng-admin`) d'abord, quel que soit l'ordre de `MODULES` : son paquet crée le groupe `fluid-ng-admin`. Deux installations en ont besoin pour ouvrir un socket à la console : `fluid-ng-eas-config install`, le socket de la console d'EAS, et `fluid-ng-front-config install`, le socket de santé du webmail (`fluid-ng-front-health.socket`). `configure` rejoue l'installation de chaque module à chaque passage : une console ajoutée plus tard à `MODULES` a ses deux sockets au `configure` suivant. `fluid-ng-convert` vient juste après la console, avant le webmail qui l'appelle, puis `fluid-ng-gateway`, dont le webmail prend le socket à son installation (voir « fluid-ng-gateway, la passerelle MCP ») ; les autres dans l'ordre de `MODULES`. Le fichier de réponses n'est pas réécrit |
| `zimbraFeatureTwoFactorAuthAvailable`, `zimbraFeatureTwoFactorAuthRequired`, `zimbraPasswordLockoutEnabled` ; `zimbraPasswordLockoutMaxFailures` ; `zimbraTwoFactorAuthLockoutMaxFailures` (chaque compte d'administration) | `TRUE` ; `0` ; `10`, avec `fluid-ng-2fa` | global, de domaine ou délégué, hors comptes système ; à chaque passage, après les modules. Voir « Second facteur des administrateurs » et « Verrouillage sur le second facteur » |
| `zimbraWebClientLoginURL`, `zimbraWebClientLogoutURL` (global) | `/ng/` quand `MODULES` nomme `fluid-ng-front`, posés après les modules ; vidés quand il en sort | le webmail est la page de connexion, et ouvre Classic pour qui le choisit. Le client web seul les lit. Une valeur de l'administrateur, ni vide ni `/ng/`, est laissée, avec une ALERT. mailboxd redémarre une fois après eux, le redémarrage unique du passage : la page de connexion de Classic les prend à son démarrage. Voir [fluid-ng-front.md](fluid-ng-front.md), « Page de connexion » |
| `/etc/fluid-ng/nginx.d/fluid-ng-console.global.conf`, `fluid-ng-console.admin.conf` | quand `MODULES` nomme `fluid-ng-admin` ; retirés sinon | le débit de 9071 borné par adresse du client, au proxy. Voir « Débit de la console » |
| source apt, clé, pin | `APT_REPOSITORY`, `APT_URI` ; `APT_KEY` pour les essais | voir « Dépôt apt » |

### Les réglages TLS et leur marque

Les six attributs du tableau (`zimbraReverseProxySSLECDHCurve`, `zimbraReverseProxySSLCiphers`, les trois listes de
protocoles de Postfix, `zimbraMtaSmtpdTlsExcludeCiphers`) se posent **une fois**, à `configure`, sous une marque par
attribut : une clé de la configuration locale de zimbra, `zcsng_kex_<nom>_done`, qui reste avec ce Zimbra.
- **Sans marque**, l'attribut n'est posé que s'il a encore la valeur d'avant de Zimbra 10.1.21 (la colonne « avant » du
  tableau ; pour la liste du proxy, la liste de Zimbra, lue à l'identique sur deux machines neuves). Une autre valeur,
  de quelque origine qu'elle soit, est gardée, et une ligne « gardé tel quel » le dit. La marque se pose dans tous les
  cas : au passage suivant, l'attribut n'est plus regardé.
- **Garder sa propre valeur** : la poser avant le premier `configure` de la GA 131. Une valeur égale à celle de Zimbra
  est prise pour elle, même posée à la main.
- **Reposer le réglage** : ôter la marque (`zmlocalconfig -u zcsng_kex_<nom>_done`, en zimbra), puis rejouer
  `configure`. Le même chemin vaut pour une liste changée après la GA 131 : le changement demande une marque neuve, et
  la valeur d'avant est celle que posait la GA 131.
- **Les exclusions de Postfix ont deux marques** (`mta_exclude` et `mta_exclude_2`, GA 134). Un serveur qui vient de la GA 128
  reçoit `ARIA, CAMELLIA` d'un coup. Un serveur déjà en GA 131 ou 132 porte la première marque et la valeur
  `aNULL, ARIA, CAMELLIA` : la seconde marque ne remplace **que cette valeur**. Toute autre valeur posée par
  l'administrateur est gardée, et « gardé tel quel » le dit. Il y a donc sept marques en tout. Les suites anonymes
  reviennent sur le port 25 ; le 587 et l'IMAP ne changent pas (prouvé sur la copie : le port 25 offre des suites anonymes, les ports 465, 587 et 993 aucune).
- Un attribut qu'on ne peut pas lire est laissé, dit, et ne reçoit pas de marque : le `configure` suivant le regarde de
  nouveau.
- Le proxy est réécrit et rechargé dans le même `configure` (`zmproxyconfgen`, `nginx -t`, `zmproxyctl reload`) quand
  la courbe ou sa liste de suites change. Si l'une de ces commandes échoue, les marques restent posées et un
  `configure` rejoué ne refait pas la réécriture, comme pour le HSTS et le port d'administration.
- Les deux clés de `main.cf` n'ont **pas de marque** : `configure` les remet vides à chaque passage tant que `main.cf`
  ne leur donne pas de valeur. Pour en garder une autre, lui en donner une (`postconf -e`) ; Postfix est rechargé quand
  une clé a été posée.
- Ces réglages ne sont donc **pas** de ceux que « Ce qu'on garde » dit remis par `configure` : une fois marqués, ils ne
  sont plus regardés.

## Dépôt apt

Les paquets qui ne sont pas dans l'archive (OpenSSL, nginx, OpenLDAP, Postfix, MariaDB, OpenJDK…)
viennent d'un dépôt apt. `install.sh` en pose la source, avec la clé que l'archive porte dans `util/`
(fonction `zcsngConfigureApt`, patch 0005 de zm-build). Il n'y a plus de serveur de clés, plus de
`repo.zimbra.com` ni de `files.zimbra.com`. `APT_REPOSITORY` choisit le dépôt :

| `APT_REPOSITORY` | Source | Clé | Pin |
|---|---|---|---|
| `fluid-ng` | notre dépôt, `APT_URI` (`https://apt.eyona.com` par défaut), composant `main` | la nôtre (`fluid-ng-apt.asc`) | priorité 1001 sur l'hôte du dépôt |
| `miroir-zimbra` (pas le défaut : notre dépôt `fluid-ng` l'est) | les dépôts FOSS de Zimbra (`87`, `1000`, `1010`) servis par un miroir, `APT_URI` (obligatoire, sans adresse par défaut ; le nôtre est `https://miroir.eyona.com/apt-zimbra`) | celle de Zimbra (`zimbra-apt.asc`), épinglée | aucun, et celui qui existerait est retiré |
| `non` | rien n'est touché, l'administrateur gère apt lui-même | | |

La source est un fichier deb822, `/etc/apt/sources.list.d/fluid-ng.sources`, et la clé est copiée
dans `/etc/apt/keyrings/`. Apt ne la croit que pour cette source (`Signed-By`). Les sources de Zimbra
(`zimbra.list`, `zimbra.sources`, `zimbra-onlyoffice.*`) sont retirées, ainsi que
`/etc/apt/trusted.gpg.d/zimbra.gpg`, qu'apt croyait pour toutes les sources. Le pin est expliqué
dans [fabrication.md](fabrication.md), « Versions ».

**Les noms d'avant la GA 152, retirés dans le même passage.** Jusqu'à la GA 151, la source, le pin et la clé
étaient `zcs-ng.sources`, `preferences.d/zcs-ng` et `keyrings/zcs-ng-apt.asc`. `zcsngConfigureApt` écrit désormais les
nouveaux et retire les anciens dans le même passage, pour qu'il n'y ait jamais deux sources pour notre adresse :
apt refuse deux sources d'une même adresse aux `Signed-By` différents (« Conflicting values set for option
Signed-By »), et n'en lit alors plus aucune. Un second passage n'écrit rien. L'archive porte la clé sous les deux
noms, `util/fluid-ng-apt.asc` et `util/zcs-ng-apt.asc`, que lisent les installeurs des GA 150 et 151 ; la
fonction et l'installeur lisent d'abord le nouveau. Un zimbra-core d'avant écrit encore les anciens noms : avant de lancer sa
fonction, l'installeur retire les nouveaux, et le dit (« apt repository: … removed, the function of this
zimbra-core writes the names of before »).

**Les autres sources de Zimbra ou de zcsplus, refusées dès `check`.** L'installeur ne retire que ces fichiers-là, et,
sur la route de zcsplus, `sources.list.d/zcsplus*`, que `prepare-upgrade` met de côté. Une ligne qui nomme un hôte de
`zimbra.com` ou de `zcsplus.com` ailleurs resterait, à côté de notre source :
- dans `sources.list` ou un autre `*.list` : les lignes `deb` et `deb-src` ;
- dans un `*.sources` : une entrée qui n'est pas désactivée (`Enabled: no`).

`check` la refuse donc, et `prepare-upgrade` avec lui, en citant le fichier, la ligne et son texte. Elle est à
commenter ou à retirer à la main avant. Les commentaires ne comptent pas, ni un miroir qui porterait ce nom dans son
chemin.

**`APT_KEY`, la clé d'essai : pour les essais, jamais en production.** Un dépôt d'essai est signé par la sous-clé
d'essai (`4BEB F761…`, [fabrication.md](fabrication.md), « Sous-clé d'essai »), que la clé livrée ne connaît pas : un
serveur installé avec la clé de l'archive refuse ce dépôt. `APT_KEY=<fichier>` donne une autre copie de notre clé, qui
porte cette sous-clé (`outils/depot/essais/fluid-ng-apt-essai.asc`). Elle prend la place de la clé livrée partout où
l'une est écrite :

- dans l'archive extraite, `util/fluid-ng-apt.asc` et `util/zcs-ng-apt.asc`, chacune présente, que lit
  `install.sh`, à l'installation comme à la mise à jour.
  L'archive elle-même, vérifiée par son empreinte, n'est pas touchée ;
- avec l'archive en dossier (sans `ARCHIVE`), `MANIFEST.sha256` vérifie chaque fichier du dossier, la clé comprise : le dossier
  n'est pas touché non plus. `install.sh` part alors d'une copie de son arbre faite de liens vers les fichiers du dossier, sauf
  les deux fichiers de clé, qui sont ceux de la clé d'essai. La vérification du dossier reste entière ; la copie part avec le
  répertoire de travail, jamais les fichiers du dossier ;
- pour `zcsngConfigureApt`, que l'installeur lance à `configure` et avant une mise à jour ;
- sur la machine office, à la place de la clé embarquée.

Sans elle, chaque mise à jour remettrait la clé de la nouvelle archive, et `apt-get update` refuserait aussitôt le
dépôt d'essai. Le fichier doit être à root, ni lien ni modifiable par d'autres, et en armure ASCII. Il ne doit porter
qu'une clé principale, la nôtre (`32FD EA8E…`). Une sous-clé que notre clé principale n'a pas signée n'est rien pour
apt : l'option ne peut qu'ajouter des sous-clés de notre clé, jamais mettre une autre clé à sa place. Elle ne va
qu'avec `APT_REPOSITORY=fluid-ng`. Un installeur d'avant la GA 152 (150 ou 151) ne remplace que
`util/zcs-ng-apt.asc` : avec une archive de la GA 152 ou d'après, dont la fonction lit d'abord
`util/fluid-ng-apt.asc`, la clé d'essai n'est pas lue, et apt refuse le dépôt d'essai. `check`, `install` et
`status` la nomment : « dépôt apt : clé d'essai APT_KEY=… ».

**La clé livrée, nommée par `check`.** Sans `APT_KEY`, et avec `APT_REPOSITORY=fluid-ng`, `check` lit dans `ARCHIVE` la
clé que l'archive livre, `util/fluid-ng-apt.asc` (`util/zcs-ng-apt.asc` dans une archive d'avant la GA 152),
celle qu'`install.sh` écrira pour apt. Il la nomme par ses empreintes :
« dépôt apt : clé livrée par l'archive (util/fluid-ng-apt.asc) : principale … ; sous-clés … ». L'administrateur les
compare aux empreintes publiées avant d'aller plus loin. `check` la compare aussi, entière, à celle que porte
l'installeur (la copie de `outils/depot/zcs-ng-apt.asc`) :
- une clé principale autre que la nôtre (`32FD EA8E…`) donne une `ALERT`, comme une archive sans ce fichier ;
- avec la nôtre, une sous-clé en plus donne une `ALERT` qui la nomme : apt croirait, pour notre source, ce qu'elle
  signe. C'est le cas de la sous-clé d'essai (`4BEB F761…`), réservée aux machines d'essai par `APT_KEY` ;
- une sous-clé en moins donne aussi une `ALERT` qui la nomme : apt refuserait ce qu'elle signe. Après un changement
  de clé, un installeur plus ancien que l'archive le dit ainsi.

`check` ne refuse pas pour autant. Sans `ARCHIVE` lisible, sur un serveur déjà installé, il dit que la clé livrée n'a
pas été lue.

Essais : `installeur/essais/cle-essai.sh` (les refus, les trois endroits, la mise à jour, la clé livrée), et l'étape 14 de
`outils/depot/essais/apt.sh` (un vrai apt, le vrai `zcsngConfigureApt`, un dépôt signé par une seconde sous-clé).

Après un `apt-get update`, la source doit être en service (`apt-cache policy`), et apt ne doit avoir
rien signalé à son sujet. Quand une signature échoue, apt garde en effet les index précédents et se
contente d'un avertissement. `check` demande l'index du dépôt avant la demi-heure d'`install.sh`.
`configure` applique la même fonction, prise dans la copie qu'installe `zimbra-core`
(`/opt/zimbra/libexec/installer/util/`). Elle ne réécrit rien quand tout est en place. Avec un
`zimbra-core` qui ne la porte pas (GA.1 à GA.3), `configure` le signale et laisse apt tel quel.

Après l'installation, `sudo python3 -I essais/apt.py` vérifie tout cela en 9 points : la source, la clé,
plus rien de Zimbra, le pin, `apt-get update`, la source en service, les priorités de nos paquets,
`apt-get -s dist-upgrade`, et les paquets de la GA tenus à leur version ([fabrication.md](fabrication.md),
« Vérifier une installation »). Sur la machine office (`ROLE=office`), qui n'a aucun paquet `zimbra-*`, le point 9
n'a pas de GA à tenir et passe.

### Les paquets de la GA, tenus à leur version

Notre dépôt porte aussi les paquets de l'archive (`zimbra-core`, `zimbra-store`, les jars…), et le pin 1001 fait
de sa version la candidate d'apt. Quand il aura la GA suivante, un `apt upgrade` lancé à la main la poserait hors
d'`install.sh`, sans zmsetup. Le miroir de Zimbra, en `miroir-zimbra`, peut lui aussi porter un paquet de même nom
plus haut que le nôtre.

L'installeur tient donc chaque paquet de l'archive installée à sa version :
- **La liste** : `/root/fluid-ng-installer/ga-paquets` (0600), un paquet et sa version par ligne. Ce sont les paquets
  de l'archive installés à la version de l'archive. `install` et `upgrade` la prennent dans l'archive, une fois
  `install.sh` fini. Elle n'est jamais déduite de dpkg.
- **Le pin** : `/etc/apt/preferences.d/00-fluid-ng-ga` (0644), un paragraphe par paquet, `Pin: version <installée>`,
  `Pin-Priority: 1002`. Il passe devant le 1001 de notre dépôt, et le candidat d'apt reste la version installée.
  Son nom passe avant `fluid-ng`, le pin de notre dépôt (voir « L'ordre des fichiers » plus bas). `configure` l'écrit,
  donc aussi `install` et `upgrade`, une fois `zimbra-core` vérifié. Il l'écrit **avant** le pin du dépôt
  (`apt_repository`) : il n'y a pas d'instant où le dépôt est préféré sans que la GA soit tenue. Il ne réécrit rien
  quand tout est en place.
- **Une liste qui ne colle plus** : un paquet de la liste installé à une autre version est tenu quand même, à sa
  version installée, avec une `ALERT` qui le nomme. Un pin sur la version installée ne déplace jamais rien, alors
  que ne rien tenir laisserait apt le déplacer. Seuls `install` et `upgrade` changent un paquet de la GA, et tous
  deux réécrivent la liste dès qu'`install.sh` a réussi. Si `install.sh` échoue, la liste n'est pas réécrite :
  `install` la réécrit à la tentative suivante, et un `upgrade` en échec renvoie à l'instantané, qui la rend avec
  le reste. La liste ne se périme donc que par un changement fait hors de l'installeur : un `install.sh` lancé à
  la main, un `dpkg -i`, ou un `apt-get install paquet=version`, qui passe outre le pin. Pour la refaire :
  l'effacer, et lancer `configure` avec `ARCHIVE` pointé sur l'archive de la GA installée.
- **Un module de la GA retiré** (`dpkg -r`, `apt-get remove`) : il reste dans la liste, sort du pin, et `configure`
  et `status` le disent sans alerte (« retirés depuis la GA, rien à tenir »). Remis depuis l'archive, il est de
  nouveau tenu. Un paquet de la liste ni installé ni retiré selon dpkg (mis en `hold`, ou à moitié installé) donne
  une `ALERT`.
- **Ce qui ne change pas** :
  - dpkg garde ses paquets en `ii` : pas de `hold`. zmsetup, `install.sh` et l'installeur les lisent comme avant ;
  - un module (`fluid-ng-*`) dont la dépendance tient s'installe comme avant ;
  - `prepare-upgrade` garde le pin. `install.sh` installe les fichiers de l'archive, qu'apt (`apt-get install
    ./x.deb`) et dpkg prennent malgré lui, et sa purge passe ;
  - `reopen`, après une préparation abandonnée, le laisse : les versions qu'il tient sont toujours installées.
- **Un serveur posé avant la liste** : `configure` la prend dans `ARCHIVE`, si elle y est avec son empreinte
  (`ARCHIVE_SHA256`), et si c'est l'archive de la GA installée : son `zimbra-core` est celui du serveur. Il n'en
  garde que les paquets installés à la version de l'archive. Sinon, il alerte et ne pose aucun pin : un pin faux est
  pire que pas de pin. Le critère de `zimbra-core` compte : deux GA peuvent porter des paquets à la même version
  (ceux que `pkg-build.pl` date par un commit qui n'a pas bougé), et l'archive d'une autre GA donnerait une liste de
  ceux-là seuls. C'est le cas d'un serveur en GA.7, sans liste, quand `ARCHIVE` est déjà la GA.8 : alerte, et le pin
  vient avec la mise à jour.
- **`status`** le dit, sans en faire un défaut : le nombre de paquets tenus, ou une `ALERT` qui nomme les paquets
  en dérive et la commande qui réécrit le pin (`fluid-ng-installer configure <fichier>`). Il le redit tant que la
  liste ou le pin manque. Il juge aussi l'effet, et non le seul fichier : un `apt-cache policy` des paquets tenus,
  dont chacun doit avoir sa version installée pour candidat, en 1002. Sinon, une `ALERT` nomme les paquets et les
  fichiers de preferences lus avant `00-fluid-ng-ga` qui ont une entrée pour eux. `install`, `configure` et
  `upgrade` finissent par `status`, donc par cette lecture, l'index du dépôt relu.
- Cette lecture attend qu'apt soit libre (`wait_apt`, une seule fois par passage : dix minutes au plus à la fin d'`install`,
  `configure` et `upgrade`, trente secondes pour `status` lancé seul, qui ne fait que lire) : un dpkg au
  travail réécrit son état, et `apt-cache` ne donne plus alors la version installée de certains paquets (GA 107, le
  2026-11-19 : 22 paquets « candidat ?, priorité ? », un unattended-upgrade qui rattrapait son retard). Ce qui ne se
  lit pas est « non vérifié », jamais « sans effet » : apt toujours occupé, `apt-cache policy` en erreur (avec son
  code et sa sortie d'erreur, bornée), ou un paquet dont il ne donne pas la version installée. L'`ALERT` le dit, et
  le nombre de paquets tenus n'est pas annoncé.
- **Ce que cela bloque** : **`apt-get upgrade` ne corrige pas un paquet de la GA.** Un correctif d'un paquet de
  l'archive, livré par apt à la révision suivante, n'est plus candidat ([maintenance.md](maintenance.md), « Trois
  circuits »). Comment le laisser passer reste à décider. Les paquets du dépôt hors de l'archive (les
  `*-components`, les modules `fluid-ng-*`) ne sont pas tenus, et apt les met à jour comme avant.
- **Hors de la route** : un serveur Zimbra se met à jour par la route de la GA seule (`fluid-ng-installer full-upgrade`).
  Un `apt-get install ./x.deb` ou un `dpkg -i` d'un paquet de l'archive, lancé à la main, saute le pin et les étapes de
  l'installeur. Depuis le paquet `zimbra-common-mbox-conf` de la GA 154, une telle installation garde le
  `localconfig.xml` de la machine (une copie est mise de côté par le `preinst` et remise par le `postinst`) ; les autres
  paquets ne sont pas concernés par cette garde, et la route reste la seule voie prise en charge.
- **Retour arrière** : effacer `/etc/apt/preferences.d/00-fluid-ng-ga`. On revient au comportement d'avant, et `status`
  le signale.

**L'ordre des fichiers.** apt_preferences(5), jammy (apt 2.4) comme noble (apt 2.8) : « The first specific-form
record matching an available package version determines the priority of the package version ». La forme
générale (`Package: *`) ne compte qu'à défaut. Les fichiers de `preferences.d` sont lus « in alphanumeric ascending
order », et seulement ceux sans extension ou en `.pref`. Notre pin de dépôt (`Package: zimbra-* fluid-ng-*`, écrit
par `zcsngConfigureApt`, patch 0005 de zm-build) est de forme spécifique, comme celui de la GA. Les deux
correspondent à la version installée, qui est aussi dans notre dépôt : c'est le premier lu qui la classe. Mesuré
en conteneur (2026-11-09), jammy et noble à l'identique, sur un paquet installé en GA.8 que le dépôt porte avec la
GA.9 :

| Devant `00-fluid-ng-ga` | Version installée | Candidat |
|---|---|---|
| rien (`fluid-ng` après lui, l'ordre de l'installeur) | 1002 | la GA.8, installée |
| le pin nommé `fluid-ng-ga`, donc après `fluid-ng` | 1001 | la GA.9 |
| un `0-fluid-ng`, copie du pin du dépôt | 1001 | la GA.9 |
| le pin du dépôt dans `/etc/apt/preferences`, lu avant `preferences.d` | 1001 | la GA.9 |
| un `0-fluid-ng.pref` ; un `0-regex` avec `Package: /^zimbra-c/` | 1001 | la GA.9 |
| un `0-tout` avec `Package: *` (forme générale) | 1002 | la GA.8 |
| un `0-fluid-ng.list` (extension qu'apt ignore) | 1002 | la GA.8 |

Le nom `00-fluid-ng-ga` tient donc par l'ordre, et cet ordre lie deux codes : l'installeur et zm-build 0005, qui
nomme le pin du dépôt `fluid-ng`. Un nom qui trierait avant `00-fluid-ng-ga`, chez nous ou chez l'exploitant, ferait
tomber le pin : c'est pourquoi `status` et `configure` en jugent l'effet par `apt-cache policy`, et nomment le
fichier qui passe devant.

Mesuré en conteneur (jammy), un `hold` à la place du pin aurait passé les paquets en `hi`. Les filtres de
l'installeur sur `ii` les auraient manqués, la purge d'`install.sh` (`apt-get -y purge`) aurait échoué, et
`dpkg -i` aurait retiré le `hold`.

Essais : `installeur/essais/mise-a-jour.sh` (plus bas, « Essais »), et `outils/depot/essais/apt-ga.sh` pour les
points 7, 8 et 9 d'`essais/apt.py`, contre un dépôt qui porte la version installée et la GA suivante. Le point 8 y
nomme un `zimbra-*` installé au-dessus de notre dépôt, qu'`apt-get dist-upgrade` descendrait (9 conformes).

## Pare-feu

Sans pare-feu, une installation Zimbra répond depuis le réseau sur ses ports internes : essai `E1`
du 2026-11-07, onze ports joignables. Les trois plus dangereux :
- LMTP (7025) dépose du courrier sans antispam ni antivirus ;
- mailboxd en direct (8443, 7143…) contourne toutes les règles du proxy, contre-mesures comprises ;
- memcached (11211) est ouvert en lecture et en écriture, et le proxy y lit ses routes.

L'installeur pose une table nftables à lui, `inet fluid_ng`, dans `/etc/fluid-ng/pare-feu.nft`. L'unité
`fluid-ng-pare-feu.service` la charge au démarrage, avant le réseau, et après `nftables.service` : le
`nftables.conf` de Debian et d'Ubuntu commence par `flush ruleset`, et sans cet ordre il effaçait la table au
démarrage (essai du 2026-11-21, avec l'unité `zcs-ng-pare-feu.service` d'avant le renommage). L'unité est relancée et rechargée avec `nftables.service`, que vident aussi
`systemctl restart` et `reload`. L'installeur la réécrit dès que son texte change. La table est en
`policy accept`, et ne jette que les plages internes de Zimbra :
- **`systemctl start nftables`** vide aussi tout. `nftables.service` est inactif par défaut sur Ubuntu, et la relance
  par `PartOf` ne couvre que `stop` et `restart` : un `start` à la main laissait notre table effacée et notre unité
  active, donc les ports internes ouverts jusqu'au `configure` suivant (essai du 2026-11-24). Depuis la GA 111,
  chacune de nos unités nft a un drop-in de `nftables.service`,
  `/etc/systemd/system/nftables.service.d/<unité>.conf`, qui fait après son `start` un
  `systemctl --no-block try-restart <unité>` : une unité active recharge sa table, une unité arrêtée le reste. Entre
  le `flush ruleset` et ce rechargement, la fenêtre est courte, mais elle existe : sur une machine en service,
  `restart` plutôt que `start`. Le drop-in est écrit et ôté avec son unité, et `rmdir` ôte le répertoire s'il est
  vide.
- **`systemctl stop nftables`** arrête aussi nos unités (`PartOf`) : la table part avec elles, et les ports internes
  sont ouverts jusqu'à un `start` de `nftables.service` ou de l'unité, ou au prochain `configure`. Notre `ExecStop`
  ajoute la table avant de l'ôter : arrêter une unité dont la table a déjà été vidée n'est pas une erreur.

Les plages jetées :

```
389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211 (tcp et udp), 23232-23233
```

Elle laisse passer la boucle locale, les connexions établies et, depuis `ADMIN_NETWORKS`, la console d'administration
de Zimbra (7071) et la console (9071) ; avec `OPEN_CONSOLE`, 9071 depuis partout, 7071 toujours depuis
`ADMIN_NETWORKS` seulement (« Console ouverte au réseau »). Le reste suit les règles de l'hôte : SSH, supervision et sauvegardes ne
changent pas, quel que soit leur port. Des plages plutôt qu'une liste : le port 7074, qu'aucune documentation ne cite,
n'a été trouvé à l'écoute que par l'essai.

**La ligne `FIREWALL`, sans valeur par défaut.** Le fichier de réponses la porte, sur le serveur de courrier comme sur
la machine office. Sans elle, au terminal, l'installeur montre les trois valeurs, puis demande « Installer un pare-feu
local, la table nftables de l'installeur ? » : `oui` ou `non`, trois fois au plus. La réponse est écrite à la fin du
fichier, sous un commentaire qui le dit (« # Ajouté par fluid-ng-installer le <date> UTC, réponse tapée
au terminal : »), puis redite. `externe` ne se tape pas : il déclare un pare-feu en amont, et s'écrit dans le fichier.
La question vient quelle que soit la commande, `check` et `status` compris, qui ne changent toujours rien d'autre :
seule la ligne s'ajoute au fichier de réponses. Sans terminal (Ansible, cron, l'unité de `full-upgrade`), ou sortie
captée (un tube, un fichier : la question y serait invisible, et attendue), le fichier est refusé, avec une ligne pour
chacune des trois valeurs ; une ligne `FIREWALL=` vide l'est de même, au terminal aussi. Un fichier de réponses sans
cette ligne prenait `oui` jusqu'à la GA 111 : il est refusé tant qu'on n'y écrit pas la valeur voulue.

**Les trois valeurs de `FIREWALL`** :
- **`oui`** : la table ci-dessus.
- **`non`** : aucune table. Une table et une unité déjà posées sont retirées (« pare-feu : retiré (FIREWALL=non) »).
  Les ports internes restent joignables du réseau, à moins que l'hôte ne les ferme lui-même. La console et la
  passerelle MCP sont refusées, et la passerelle l'est encore sortie de `MODULES`, tant que son paquet est sur le
  serveur (« fluid-ng-gateway, la passerelle MCP »).
  `status` le redit à chaque fois, et le bilan de `full-upgrade` avec lui. La liste est celle que ferme la table de
  `FIREWALL=oui` ; la suite, ce que cette table ouvre et à qui, est la fin de la ligne d'`externe`, tirée de la même
  fonction : 7071 et 9071 à `ADMIN_NETWORKS` (« à personne (ADMIN_NETWORKS vide) » sans eux), ou 9071 à tous avec
  `OPEN_CONSOLE`, 7071 restant à `ADMIN_NETWORKS`. Avec `ADMIN_NETWORKS=192.0.2.0/24` :

  ```
  FIREWALL=non : les ports internes de Zimbra (tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 ; udp 11211) écoutent sur le réseau ; votre pare-feu doit les fermer ; n'ouvrir 7071 et 9071 qu'à 192.0.2.0/24.
  ```
- **`externe`** : l'administrateur déclare qu'un pare-feu en amont de la machine, mutualisé ou non, ferme ces ports.
  L'installeur ne pose pas la table ci-dessus, retire la sienne si elle est là (« pare-feu : retiré
  (FIREWALL=externe) »), et dit à chaque `configure`, puis à chaque `status`, ce que le pare-feu en amont doit faire :

  ```
  pare-feu : externe (déclaré) : en amont, fermer au réseau tcp 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, 10024-10032, 10663, 11211, 23232-23233 et udp 11211 ; n'ouvrir 7071 et 9071 qu'à <ADMIN_NETWORKS>
  ```

  Sans `ADMIN_NETWORKS`, la fin devient « n'ouvrir 7071 et 9071 à personne (ADMIN_NETWORKS vide) » ; avec
  `OPEN_CONSOLE`, « ouvrir 9071 à tous (OPEN_CONSOLE=…) ; n'ouvrir 7071 qu'à <ADMIN_NETWORKS> ». C'est la table
  ci-dessus, en mots. La console est acceptée : le pare-feu en amont lui réserve 7071 et 9071. L'installeur croit
  l'administrateur sur parole : il ne vérifie rien en amont et ne sonde aucun port, et `status` dit la ligne sans
  jamais la compter en défaut. Si le pare-feu en amont ne fait pas ce qu'elle dit, les ports internes sont ouverts à
  tout ce qui le traverse. Sans la passerelle MCP, `externe` ne pose aucune table.

**`externe` avec la passerelle MCP** (`fluid-ng-gateway` dans `MODULES`, ou son paquet encore installé) : l'installeur
pose quand même une table `inet fluid_ng`, minimale, dans le même fichier (`/etc/fluid-ng/pare-feu.nft`) et chargée par la
même unité. Elle accepte la boucle locale, jette 7073 d'où qu'il vienne, et laisse passer tout le reste (`policy
accept`) :

```
table inet fluid_ng {
	chain input {
		type filter hook input priority filter - 10; policy accept;
		iif "lo" accept
		tcp dport 7073 counter drop
	}
}
```

Pourquoi ce port : 7073 (l'authentification MTA de mailboxd) doit être filtré par le pare-feu ; c'est le port que
l'installation de la passerelle (`fluid-ng-gateway-config install`) exige fermé au réseau. Or un pare-feu en amont
mutualisé ne filtre souvent pas entre les VM d'un même réseau : une autre VM y arriverait. La table ne ferme que 7073,
le port qu'exige la passerelle ; les autres ports internes, mailboxd en direct compris (8443, 7143…), restent
l'affaire du pare-feu en amont, et `FIREWALL=oui` reste le choix qui les ferme tous sur la machine. L'installation de
la passerelle ne voit, elle, que cette table (« fluid-ng-gateway, la passerelle MCP »). Ce que disent `configure` et
`status` :
- `configure` charge la table avant les modules, la passerelle comprise, et le dit, puis redit la ligne déclarée :

  ```
  pare-feu : 7073 fermé au réseau, pour la passerelle MCP ; le reste au pare-feu en amont (FIREWALL=externe)
  ```

  Aux passages suivants, « pare-feu : déjà à jour », comme avec `oui`, sauf si la table chargée diffère des règles
  écrites (une chaîne vidée, une règle effacée ou ajoutée à la main) ou si l'unité est désactivée. `configure`
  recharge alors la table, réactive l'unité et redit la ligne ci-dessus, comme un changement (« La table chargée contre
  les règles écrites », plus bas) ;
- `status` redit la ligne déclarée, compare la table aux règles écrites comme avec `oui`, puis y cherche une règle
  qui jette 7073, de la façon dont la lit l'installation de la passerelle ; il lit aussi si l'unité est activée, ce
  qu'exige cette installation : « pare-feu : en place, 7073 fermé au réseau pour la passerelle MCP ». Sans la règle,
  c'est une faute, avec sa ligne : « ALERT pare-feu : la table qui ferme 7073 pour la passerelle MCP n'est pas en
  place (…) : 7073 est OUVERT à tout ce que laisse passer le pare-feu en amont, alors qu'il doit être filtré par le
  pare-feu. « … configure … » la repose ». L'unité désactivée en est une aussi, même
  la table chargée, puisqu'elle ne reviendrait pas au démarrage : « ALERT pare-feu : la table qui ferme 7073 pour la
  passerelle MCP ne sera pas rechargée au démarrage : son unité (fluid-ng-pare-feu.service) n'est pas activée : après
  le prochain démarrage, 7073 sera OUVERT à tout ce que laisse passer le pare-feu en amont, alors qu'il doit être
  filtré par le pare-feu. « … configure … » la réactive » ;
- la passerelle sortie de `MODULES` mais toujours là, installée ou retirée sans purge (`rc`), garde la table :
  `configure` ne retire aucun module, et un paquet retiré sans purge garde ses autorisations, chacune avec le mot de
  passe qu'elle a scellé. `FIREWALL=non` est alors refusé (« fluid-ng-gateway, la passerelle MCP »). Une fois le paquet
  purgé, `configure` retire la table, l'unité et le fichier, sur sa propre ligne :

  ```
  pare-feu : retiré (FIREWALL=externe, plus de passerelle MCP) : 7073 n'est plus fermé sur ce serveur ; les mots de passe d'application « MCP — … » restent dans les comptes, à révoquer depuis le webmail (Applications connectées)
  ```

  La purge de la passerelle retire ses autorisations, pas ces mots de passe, qui restent dans les comptes.

**Quand choisir `externe`** : des VM derrière un pare-feu mutualisé, qui filtre déjà l'entrée de chaque VM, quand
l'exploitant veut une seule politique, tenue à un seul endroit. **Pourquoi `oui` reste le défaut** : un pare-feu
mutualisé filtre souvent entre l'extérieur et les VM, mais pas entre les VM d'un même réseau. Une autre VM de ce
réseau, compromise ou mal réglée, joint alors LMTP, memcached ou mailboxd en direct ; la table de l'installeur, posée
sur la machine, ferme aussi ce chemin. Les deux se cumulent : `FIREWALL=oui` derrière un pare-feu en amont reste
possible. C'est aussi pourquoi `externe` ferme quand même 7073 sur la machine quand la passerelle MCP y est.

**La table chargée contre les règles écrites.** Dès que l'installeur pose sa table (`oui`, ou `externe` avec la
passerelle MCP), `status` vérifie trois choses, chacune une faute si elle manque :
- `/etc/fluid-ng/pare-feu.nft` est le fichier que donnent les réponses, au caractère près : c'est lui que charge un
  démarrage (« pare-feu : /etc/fluid-ng/pare-feu.nft n'a pas les règles que donnent les réponses (absent, ou écrit pour
  d'autres) : c'est lui qu'un démarrage charge ; « … configure … » le réécrit ») ;
- la table chargée (`nft list table inet fluid_ng`) tient les mêmes chaînes, le même en-tête de chaîne (crochet,
  priorité, politique) et les mêmes règles, dans le même ordre. La comparaison se fait sur le sens, pas sur le texte :
  nft 1.0.2 liste un ensemble d'un seul réseau comme ce réseau, fusionne 7000-7999 et 8000-8999 en 7000-8999, et
  ajoute aux compteurs leurs chiffres. Les compteurs ne comptent pas (ils ne filtrent rien), ni l'ordre des critères
  dans une règle dont tous les critères sont connus (interface, état de connexion, adresses, ports). La ligne dit
  l'écart, en clair : « pare-feu : la table chargée diffère des règles écrites (dix lectures, la première : chaîne input
  vide : aucune règle ne jette les ports internes, sur 5 lignes) ; « … configure … » la recharge ». Les autres écarts
  se disent « la règle de la console absente », « aucune règle ne jette les ports internes », « aucune règle ne jette
  7073 », « règle en trop : tcp dport 7071 accept », « règle différente : « … » au lieu de « … » », « règle à une
  autre place : … ». Une règle ajoutée à la main dans notre table est donc une faute, même si elle ne fait qu'ouvrir :
  une règle à garder va dans les règles de l'hôte, hors de `inet fluid_ng` ;
- l'unité est activée, faute de quoi la table ne reviendrait pas au prochain démarrage (« pare-feu : son unité
  (fluid-ng-pare-feu.service) n'est pas activée : … ; « … configure … » la réactive »). Avec la passerelle MCP, c'est sa
  propre ligne qui le dit, plus haut.

`configure` répare ce que `status` lit : il réécrit le fichier s'il a changé, réactive l'unité et le dit (« pare-feu :
unité fluid-ng-pare-feu.service réactivée, la table sera rechargée au démarrage »), et recharge une table qui diffère
des règles en disant pourquoi (« pare-feu : table chargée différente des règles écrites (chaîne input vide : aucune
règle ne jette les ports internes), rechargée »), chaque fois comme un changement. Sans rien à réparer, « pare-feu :
déjà à jour » : `configure` ne recharge pas à chaque passage, sans quoi le rôle Ansible, qui compte les changements, n'en
verrait jamais un sans changement. La comparaison est faite par python3 (`-I`, bibliothèque standard), comme la lecture
de `APT_KEY` ; `check` refuse sans lui quand l'installeur pose sa table. Avec `oui` et la passerelle MCP, `status` lit
aussi la règle qui jette 7073 de la façon dont la lit l'installation de la passerelle (`nft -n`), et son unité, comme
avec `externe`, avec les mêmes lignes (« 7073 est OUVERT au réseau »).

**Le chargement, sans instant sans table.** Quand il y a un changement, `configure` charge la table par
`systemctl reload fluid-ng-pare-feu.service` si l'unité est active :
- `ExecReload` est `nft -f`, et le fichier de règles commence par `table`, puis `delete table` : la table est remplacée
  en une transaction ;
- un `restart` jouerait d'abord `ExecStop` (`nft delete table`), et les ports internes seraient ouverts au réseau
  jusqu'à `ExecStart` ;
- une unité inactive, en échec ou neuve est démarrée (`restart`), comme avant.

`status` relit la table pendant dix secondes avant de conclure, comme il attend que le proxy écoute. En 22.04 (nft
1.0.2, noyau 5.15), pendant une mise à jour par le rôle, une lecture a vu la règle de la console absente alors qu'elle
était là depuis le démarrage, et la mise à jour s'est arrêtée en `failed-check` ; la cause n'est pas établie. Ce que
dit la première lecture ratée, l'erreur de nft ou l'écart, est écrit dans la ligne de `status`. Une table conforme
seulement après plusieurs lectures le dit aussi (« conforme à la lecture N seulement »), sans échec. La machine office
(`ROLE=office`) a la même réparation par `configure` ; son `status` y cherche toujours la seule règle de 443.

Une installation sur plusieurs serveurs devra ouvrir ces ports entre ses serveurs : pas encore pris
en charge.

## Routes des modules

Les gabarits nginx de notre `zm-nginx-conf` incluent les fichiers d'un répertoire hors de
`/opt/zimbra`, livré vide par `zimbra-proxy` et propriété de root, en 0755 :

| Fichier | Contexte |
|---|---|
| `/etc/fluid-ng/nginx.d/*.https.conf` | blocs `server` du port 443, celui par défaut et ceux des domaines virtuels |
| `/etc/fluid-ng/nginx.d/*.http.conf` | blocs `server` du port 80 |
| `/etc/fluid-ng/nginx.d/*.admin.conf` | blocs `server` du port d'administration (9071), celui par défaut et ceux des domaines virtuels (patch 0006) |
| `/etc/fluid-ng/nginx.d/*.global.conf` | contexte `http` : `upstream`, `map` d'un module |
| `/etc/fluid-ng/nginx.d/*.trusted-proxies` | entrées de la `map` des répartiteurs de confiance |

`*.admin.conf` est à part de `*.https.conf` : une route pour les administrateurs (la console `fluid-ng-admin`,
`docs/fluid-ng-admin.md`) n'arrive jamais sur le port 443, et une route du webmail jamais sur 9071, que le pare-feu
n'ouvre qu'à `ADMIN_NETWORKS`. Ces blocs n'existent que si le port d'administration du proxy est ouvert
(`zimbraReverseProxyAdminEnabled`). Sur les ports 80 et 443, le chemin de la console (`/ngadmin/`, `/ngadmin`) s'arrête
au proxy, qui répond 404 lui-même (patch 0008) : ni la requête ni les cookies de la console n'arrivent à mailboxd, et
une route de module pour ce chemin sur ces ports fait échouer `nginx -t`. Le port du certificat client (3443) répond
déjà 403 à tout sauf `/certauth`, sans rien mener à mailboxd (essai
`outils/zm-nginx-conf/essais/ngadmin-hors-proxy.sh`, F11 de `essais/serveur.py`, A5 d'`essais/archive.py`).

**Le port d'administration et la console.** `configure` pose `zimbraReverseProxyAdminEnabled` quand `MODULES` nomme
`fluid-ng-admin` ; `fluid-ng-admin-config` ne le pose jamais, il refuse et dit les deux voies. La raison : 9071 mène aussi
à la console d'administration de Zimbra (`location /` vers 7071), et seul un pare-feu le réserve à `ADMIN_NETWORKS` :
celui de l'installeur (`FIREWALL=oui`), ou un pare-feu en amont que l'administrateur déclare (`FIREWALL=externe`).
D'où :
- **`FIREWALL=non`** avec la console dans `MODULES` : `check`, `prepare-upgrade` et `configure` refusent, en le
  disant, et ne posent rien. Ouvrir 9071 sans le pare-feu exposerait l'administration de Zimbra à tout le réseau ;
- **`FIREWALL=externe`** avec la console : accepté. L'installeur ne pose ni ne vérifie rien pour 7071 et 9071 (la
  table qu'il pose avec la passerelle MCP ne ferme que 7073) ; la ligne « pare-feu : externe (déclaré) » dit au
  pare-feu en amont de n'ouvrir 7071 et 9071 qu'à `ADMIN_NETWORKS`. S'il ne le fait pas, l'administration de Zimbra
  est ouverte à tout ce qui le traverse ;
- **`ADMIN_NETWORKS` vide**, avec le pare-feu : 9071 reste fermé au réseau, et la console ne se joint que depuis le
  serveur. Ce n'est pas une faute : `check`, `prepare-upgrade` et `configure` le disent sur une ligne ;
- **la console sans `fluid-ng-2fa`**, ni dans `MODULES` ni installé : `check`, `prepare-upgrade` et `configure`
  refusent, en le disant, et ne posent rien. La console exige un second facteur, que seul `fluid-ng-2fa` donne à une
  Zimbra FOSS : sans lui, elle ne s'ouvrirait à personne. Un `fluid-ng-2fa` déjà installé à la main suffit ;
- **l'ordre** dans `configure` : le pare-feu d'abord, puis le réglage, puis la régénération du proxy
  (`zmproxyconfgen`, `nginx -t`, `zmproxyctl reload`), enfin l'installation des modules. Le port ne s'ouvre jamais
  avant que le pare-feu soit en place ; avec `FIREWALL=externe`, le pare-feu en amont doit l'être avant le premier
  `configure` ;
- un `reload` suffit : nginx ouvre les sockets d'écoute de sa nouvelle configuration au `SIGHUP`, et 9071 ne demande
  aucun privilège. Vu le 2026-11-08 avec le nginx 1.18 de jammy (le port ajouté écoute après `nginx -s reload`) ; pas
  essayé sur le nginx de Zimbra, que `zmproxyctl` démarre et recharge en tant que zimbra ;
- `check` et `prepare-upgrade` disent dès le départ ce que `configure` posera, sans refuser : sinon, l'écart se
  découvre après une demi-heure d'`install.sh`. Sur la VM noble (GA.4 vers GA.5, `MODULES="fluid-ng-eas fluid-ng-admin"`),
  `configure` s'arrêtait sur le refus de `fluid-ng-admin-config`, personne n'ayant posé le réglage ;
- `status` vérifie que le proxy écoute sur le port (`zimbraAdminProxyPort`, 9071 par défaut), et que le pare-feu
  ouvre 7071 et 9071 à `ADMIN_NETWORKS`, 9071 à tous avec `OPEN_CONSOLE` (avec `FIREWALL=oui` ; avec `externe`, il
  redit la ligne déclarée). Un `zimbraAdminProxyPort` autre que 9071 donne une alerte : le pare-feu n'ouvre que 9071.

ProxyConfGen (zm-mailbox 10.1.20) tire le port de `zimbraAdminProxyPort` et l'amont de `zimbraAdminPort` (7071). Il
ne connaît aucune liste d'adresses permises : c'est le pare-feu qui la tient.

Un module y dépose sa route, puis lance `zmproxyctl reload` en tant que zimbra : ce rechargement
suffit, sans régénération des gabarits. Un `location =` du module passe devant un `location ^~` de
Zimbra. Un `location ^~` identique à celui de Zimbra est un doublon, et `nginx -t` le refuse.

Pourquoi root : `zmfixperms` rend `/opt/zimbra/conf` à zimbra, alors que les outils des modules
écrivent ici en root. Le processus maître de nginx, lui, tourne sous zimbra et ouvre les ports
bas grâce à une capacité.

**Le webmail** (`fluid-ng-front`) pose `fluid-ng-front.https.conf`, qui sert `= /ng` et `^~ /ng/` sur le port 443
([fluid-ng-front.md](fluid-ng-front.md)). Avec `fluid-ng-front` dans `MODULES`, `check` refuse tout autre fichier de
`nginx.d` qui sert `/ng/` ou `= /ng`, commentaires mis à part. Un webmail posé à la main en laisse un, et `nginx -t`
refuserait les deux routes : l'installation du paquet s'arrêterait alors (code 4).

### fluid-ng-gateway, la passerelle MCP

`fluid-ng-gateway` sert `/mcp` sur le port 443 : un client MCP y présente le jeton qu'une autorisation lui a donné, et
cherche et lit le courrier d'une seule boîte, sans rien écrire ni envoyer. Sa documentation est celle du paquet,
`/usr/share/doc/fluid-ng-gateway/README.fluid-ng`. Elle vient de fluid-ng-front (`cmd/fluid-ng-gateway`), au commit du
webmail. Avec `fluid-ng-gateway` dans `MODULES` :
- **`FIREWALL=non`** : `check`, `prepare-upgrade` et `configure` refusent, en le disant, et ne posent rien. Le
  port 7073 de mailboxd doit être filtré par le pare-feu. `fluid-ng-gateway-config install` le vérifie de son côté : il refuse (code 3)
  tant que 7073 se joint du réseau. Il ne tient 7073 pour fermé que dans deux cas : il n'écoute que sur la boucle
  locale, ou la table `inet fluid_ng` de l'installeur le jette, son unité activée. Un pare-feu en amont lui échappe ;
- **`FIREWALL=oui`** : la table des ports internes jette 7073 (7000-7999) ;
- **`FIREWALL=externe`** : accepté. L'installeur pose une table à lui qui ne jette que 7073, la boucle locale
  acceptée, tant que la passerelle est là, dans `MODULES` ou installée (« Pare-feu », « `externe` avec la passerelle
  MCP ») ; `configure` la charge avant les modules. Le reste est l'affaire du pare-feu en amont ;
- **dans les deux cas**, tant que la passerelle est là : `status` lit ce qu'exige son `install`, une règle qui jette
  7073 dans la table chargée et l'unité `fluid-ng-pare-feu.service` activée. Il manque l'un ou l'autre : une faute, sur
  une ligne « ALERT pare-feu : la table qui ferme 7073 pour la passerelle MCP … ». `configure` recharge alors la
  table, réactive l'unité, et le dit comme un changement (« pare-feu : ports internes fermés au réseau… » ou « pare-feu
  : 7073 fermé au réseau, pour la passerelle MCP… »), même si le fichier de règles n'a pas changé ;
- **sortie de `MODULES`, mais encore là** (installée, ou retirée sans purge, `rc`) : `configure` ne la retire pas, la
  table reste, et `check` et `configure` refusent `FIREWALL=non`, qui retirerait la table sous ses autorisations :

  ```
  la passerelle MCP (fluid-ng-gateway) est encore sur ce serveur, hors de MODULES (installée, ou retirée sans purge) : ses autorisations restent, le port 7073 de mailboxd doit être filtré par le pare-feu, et FIREWALL=non retirerait la table qui ferme ce port. Purger d'abord la passerelle (apt purge fluid-ng-gateway), ou garder FIREWALL=oui ou externe
  ```

- **sans `fluid-ng-2fa`**, ni dans `MODULES` ni installé : les mêmes refus. Les mots de passe d'application viennent de
  `fluid-ng-2fa`, le seul module qui les donne à une Zimbra FOSS ; sans lui, aucune autorisation ne se donne. Un
  `fluid-ng-2fa` déjà installé à la main suffit, comme pour la console ;
- **l'ordre** dans `configure` : la passerelle après `fluid-ng-convert` et avant le webmail, quel que soit l'ordre de
  `MODULES`. Son `install` n'ouvre le socket du webmail (`/run/fluid-ng-gateway/front.sock`) que si le compte du
  webmail existe, et son paquet le crée ; le `install` du webmail ne prend ce socket que s'il est ouvert à ce moment
  (`FRONT_PASSERELLE=auto`). Dans l'autre ordre, le `status` du webmail dirait `passerelle=a_rejouer` ;
- **rien ne s'ouvre aux clients** : `install` pose la route et démarre le service, mais aucune autorisation n'existe,
  et la porte est fermée à tous les domaines et à tous les comptes jusqu'à `fluid-ng-gateway mcp open`. Les
  autorisations se donnent en root, dans une session interactive (`fluid-ng-gateway mcp grant`, qui demande le mot de
  passe et le code du second facteur de la boîte, puis montre le jeton une seule fois). L'installeur n'en donne
  aucune, et n'ouvre pas la porte ;
- `install` reçoit le nom du certificat de Zimbra par défaut : celui de sa configuration, sinon
  `zimbra_server_hostname`. `status` passe par le `status` de la passerelle, comme pour les autres modules.

Ce que la passerelle écoute et joint : deux sockets Unix tenus par systemd, `/run/fluid-ng-gateway/mcp.sock` pour
nginx (groupe zimbra) et `/run/fluid-ng-gateway/front.sock` pour le webmail seul. Elle ne joint que la boucle locale :
le proxy (443) et le port 7073 de mailboxd, sur 127.0.0.1. Elle n'ouvre aucun port réseau.

## Verrou de compte des administrateurs

Quand le second facteur n'est pas exigé (le défaut), le mot de passe seul ouvre le compte d'un administrateur : `configure`
met donc un frein aux mots de passe faux. **Il allume le verrou de compte de Zimbra sur chaque administrateur**
(`zimbraPasswordLockoutEnabled` à `TRUE` sur le compte), et sur les administrateurs seulement : les comptes des usagers et
la classe de service ne sont pas touchés.

- **Combien d'essais, combien de temps.** Les valeurs de Zimbra, que `configure` ne change pas :
  `zimbraPasswordLockoutMaxFailures` vaut 10, donc le dixième mot de passe faux dans `zimbraPasswordLockoutFailureLifetime`
  (une heure) verrouille le compte pour `zimbraPasswordLockoutDuration` (une heure). Sur un Zimbra neuf, le verrou est
  éteint (`zimbraPasswordLockoutEnabled` vaut FALSE par défaut) : c'est ce que `configure` allume. Les valeurs de votre
  serveur : `su - zimbra -c 'zmprov ga <administrateur> zimbraPasswordLockoutEnabled zimbraPasswordLockoutMaxFailures zimbraPasswordLockoutDuration zimbraPasswordLockoutFailureLifetime'`.
- **Le risque.** Qui connaît le nom d'un administrateur peut verrouiller ce compte exprès avec dix mots de passe faux :
  l'administrateur est dehors une heure, rien de plus (aucun mot de passe n'est deviné ainsi). Le verrou vaut pour la
  console, le webmail et la console d'administration de Zimbra.
- **Par quels chemins.** Zimbra applique le verrou dans son authentification, quel que soit le protocole : le webmail, la console, l'authentification IMAP, POP et SMTP,
  et la console d'administration de Zimbra comptent les mêmes mots de passe faux (joué sur un serveur : les mots de passe faux par le webmail et par IMAP s'additionnent vers les mêmes dix).
- **Pour déverrouiller** tout de suite : `su - zimbra -c 'zmprov ma <administrateur> zimbraAccountStatus active'`. La console et IMAP répondent aussitôt ; le webmail
  a sa propre pause après des mots de passe faux répétés (quelques minutes, qu'il annonce sur la page de connexion), que cette commande ne lève pas.
- **Où vit le réglage.** Sur le compte, qui l'emporte sur la classe de service : un compte qui n'en a pas reçoit `TRUE`, même là où la classe de service dit `FALSE`.
  Pour éteindre le verrou, posez `FALSE` sur le compte lui-même (ci-dessous) ; un `FALSE` dans la classe de service seule n'y suffit pas.
- **Pour changer le seuil** : `su - zimbra -c 'zmprov ma <administrateur> zimbraPasswordLockoutMaxFailures <n>'`.
  **Pour éteindre le verrou** sur un compte : `su - zimbra -c 'zmprov ma <administrateur> zimbraPasswordLockoutEnabled FALSE'`.
  `configure` ne défait pas ce choix : un compte où l'exploitant a posé `zimbraPasswordLockoutEnabled` (à l'une ou l'autre
  valeur) reste tel quel, et `status` le dit (« avec le verrou de compte éteint, par choix de l'exploitant »). Le seuil de 0
  fait exception : posé quand le second facteur était exigé, il est ôté quand il ne l'est pas.
- **Où ça se voit.** `status` compte les administrateurs dont le verrou est allumé, et lève une ALERT pour ceux dont rien
  ne freine un mot de passe faux. Les écrans n'en parlent pas.

## Second facteur des administrateurs

**Facultatif par défaut** (D147, #409 : « réglage, non exigé par défaut »). `ADMIN_SECOND_FACTOR=no` est la valeur par
défaut du fichier de réponses : `configure` n'exige le second facteur d'aucun administrateur et ne le propose à personne.
`fluid-ng-2fa` est posé avec les autres modules, sans question sur les écrans, et reste éteint : le second facteur n'est
disponible pour aucun compte et exigé d'aucun, et Zimbra se comporte comme sans lui. Les écrans, `check`, le résumé et le
texte de fin n'en parlent pas, et `status` n'en parle que là où il est exigé. La console n'est jamais refusée faute de lui :
`fluid-ng-admin` est posée avec son propre interrupteur éteint (`ADMIN_SECOND_FACTOR=false` dans son fichier). La passerelle n'est refusée
que si le module `fluid-ng-2fa` manque dans `MODULES` (chaque autorisation scelle un mot de passe d'application, que seul ce module fournit
sur un Zimbra libre, exigence ou non) ; les écrans posent toujours le module, donc ce refus ne rencontre qu'un fichier de réponses qui l'omet.

**L'activer, après.** Dans la console `fluid-ng-admin`, sur un compte ou sur une classe de service (la carte du compte,
au-dessus de celle de sa classe) : « proposé » (`zimbraFeatureTwoFactorAuthAvailable`), puis, si on le veut, « exigé »
(`zimbraFeatureTwoFactorAuthRequired`). L'usager s'inscrit ensuite dans le webmail, Réglages, Sécurité : mot de passe, code
QR, premier code, codes de secours ; s'il est exigé, à la connexion suivante. Lu dans le code de la console et du webmail
(GA 156) ; l'essai de l'installeur le joue sur un serveur.

**Ce que `configure` fait encore** quand le second facteur est facultatif : il allume le verrou de compte de Zimbra sur
chaque administrateur (voir « Verrou de compte des administrateurs », juste en dessous), et ôte de chaque administrateur
le seuil de mots de passe faux à 0 qu'un `configure` plus ancien avait posé quand il exigeait le second facteur (voir
« Verrouillage sur le second facteur ») : sans l'exigence, ce seuil laisse le mot de passe sans aucun frein. Rien d'autre
n'est posé sur les comptes. Un administrateur qui a encore l'exigence de ce `configure` plus ancien la garde, avec tous
ses attributs : `configure` ne lève rien. `status` le dit, en nombres, avec la commande qui la lève sur un compte :
« administrators : N sur M ont encore le second facteur exigé, posé par un configure plus ancien ; configure ne le lève
pas. Pour le lever sur un compte : zmprov ma <administrateur> zimbraFeatureTwoFactorAuthRequired FALSE ».

**L'exiger de chaque administrateur : `ADMIN_SECOND_FACTOR=yes`** (ou `oui`) dans le fichier de réponses, pour
l'exploitant qui le veut ; la console ouverte au réseau (`OPEN_CONSOLE`) ne le demande pas. Tout ce qui suit s'applique alors.
`fluid-ng-2fa` doit être dans `MODULES`, et la console et la passerelle sont refusées sans lui ; l'interrupteur de la
console passe à vrai avant son installation.

**Ce que pose `configure`** (avec `ADMIN_SECOND_FACTOR=yes`), à chaque passage, à l'installation comme à chaque mise à jour, console ouverte au réseau
ou non, sur chaque compte d'administration : `zimbraFeatureTwoFactorAuthAvailable` et
`zimbraFeatureTwoFactorAuthRequired` à TRUE ; le verrouillage sur le second facteur seul (« Verrouillage sur le second
facteur »). Sur le compte lui-même, et non par une classe de service, qu'on peut réaffecter. Un administrateur créé
depuis le dernier passage les reçoit au suivant ; un réglage changé à la main (un seuil de mots de passe faux remis au
compte) est reposé.

**Qui est administrateur** : tout compte (`objectClass=zimbraAccount`) qui porte l'un des trois drapeaux,
`zimbraIsAdminAccount`, `zimbraIsDomainAdminAccount` ou `zimbraIsDelegatedAdminAccount` : global, de domaine ou
délégué. C'est le filtre de l'amont pour tous les administrateurs (`FILTER_ALL_ADMIN_ACCOUNTS` de zm-mailbox, lu sur
la 10.1.0), qui couvre bien les trois drapeaux. En sont retirés :
- les comptes et ressources système (`zimbraIsSystemAccount`, `zimbraIsSystemResource`), que le second facteur
  exempte de lui-même (`AccountUtil.isTwoFactorAccount`). Parmi eux `uid=zimbra,cn=admins,cn=zimbra`, celui avec
  lequel `zmprov` sans `-l` et `zmmailbox -z` s'authentifient en SOAP admin : le second facteur ne les touche pas ;
- tout ce qui est sous `cn=zimbra` (zimbra, zmnginx) : les comptes de Zimbra lui-même, qu'aucune personne n'utilise.

**Comment.** L'annuaire est lu par `ldapsearch` en tant que zimbra, le mot de passe sur l'entrée standard (comme le
relevé des mises à jour). Les comptes à régler sont nommés à `zmprov ma` par leur `zimbraId`, jamais par leur nom,
en un seul `zmprov` lu sur son entrée. Ce `zmprov` est sans `-l` : il passe par mailboxd, en SOAP admin. mailboxd
contrôle `zimbraFeatureTwoFactorAuthAvailable` contre l'extension du second facteur, que `zmprov -l` ne charge pas : la
ligne entière y resterait sans effet. mailboxd doit donc répondre, et l'installation d'un module vient peut-être de le
relancer : `configure` attend d'abord la page de connexion par le proxy, trois minutes au plus, comme avant les
modules (« administrateurs : Zimbra répond au bout de N s » quand il a fallu attendre). Sans réponse : « ALERT
administrateurs : N compte(s) à régler (…), https://<serveur>/ rend 504 après 180 s, mailboxd ne répond pas : rien
n'est posé », et le `configure` suivant le reprend. Ce que `zmprov` écrit, sortie et erreurs, s'ajoute à
`/root/fluid-ng-installer/administrateurs.log` (0600) : des identifiants, des attributs et des codes d'erreur, jamais un
secret. L'annuaire est relu après : ce qui manque encore est dit en ALERT (« ALERT administrateurs : N compte(s)
toujours sans « second facteur exigé, verrouillage après 10 codes faux », zmprov ne les a pas réglés »), sans arrêter
`configure`. Puis `zmprov fc account` vide le cache des comptes de mailboxd, pour que la connexion suivante voie le
réglage ; s'il échoue, le réglage vaut quand le cache expire. Le réglage passe par mailboxd, qui le tient donc déjà :
ce vidage n'ajoute rien, mais ne coûte rien non plus, et reste. La ligne de `configure` :
« administrateurs : N compte(s) réglé(s) : second facteur exigé, verrouillage après 10 codes faux », un changement pour
le rôle Ansible ; rien quand il n'y a rien à régler.

**Seulement avec `fluid-ng-2fa`** (dans `MODULES`, ou installé) : sans lui, aucun compte ne peut enrôler de second
facteur, et un second facteur exigé fermerait la porte à tous les administrateurs. `configure` ne pose rien. `check`,
`configure` et `status` le disent en ALERT, sans refus ni faute (choix du 2026-11-21 : ALERT seulement) :
« ALERT administrateurs : second facteur non imposé, fluid-ng-2fa absent (sans lui, personne ne peut en enrôler un) ».

Sur la route de zcsplus ([migration-zcsplus.md](migration-zcsplus.md)), `fluid-ng-2fa` peut manquer avant `upgrade` et
venir quand même. L'extension Network enrôle jusqu'à `upgrade`. Quand des comptes y sont enrôlés, `upgrade` pose
`fluid-ng-2fa` depuis notre dépôt juste après `install.sh`, puis `configure` impose le second facteur. `check` et
`status` gardent l'ALERT, complétée par ce qu'`upgrade` fera : « ALERT administrateurs : second facteur non imposé,
fluid-ng-2fa absent ; route de zcsplus, N compte(s) enrôlé(s) sous l'extension Network : upgrade pose fluid-ng-2fa juste
après install.sh, puis l'impose par configure ».
- Avant la fenêtre, ils lisent la route dans les paquets installés, par la même règle que `prepare-upgrade`, et les
  comptes enrôlés dans l'annuaire.
- Pendant la fenêtre, Zimbra arrêté, ils lisent l'état de la mise à jour, qui ne garde pas le nombre de comptes : la
  ligne dit « fluid-ng-2fa attendu d'après /root/fluid-ng-installer/maj/etat » à sa place.
- Sur la route sans compte enrôlé, l'ALERT dit ce qui le poserait : « ALERT administrateurs : second facteur non
  imposé, fluid-ng-2fa absent (sans lui, après upgrade, personne ne peut en enrôler un) ; route de zcsplus : upgrade ne
  le pose que si MODULES le nomme à prepare-upgrade ».
- Si l'annuaire ne se lit pas, hors de la route, ou une fois la mise à jour faite, l'ALERT reste telle quelle.
`configure` la garde aussi telle quelle : sur la route, `upgrade` le lance une fois `fluid-ng-2fa` posé.

**Ce que dit `status`, en nombres, jamais en noms** :
- « administrateurs : N compte(s), à chacun : second facteur exigé, verrouillage après 10 codes faux », ou une ALERT
  qui compte ceux à qui un attribut manque ou diffère (« ALERT administrateurs : L sur N sans « second facteur exigé,
  verrouillage après 10 codes faux » (…) ; « … configure … » le pose ») ;
- les non enrôlés : « administrateurs : U sur N sans second facteur enrôlé : chacun l'enrôle par le webmail ; d'ici
  là, qui a son mot de passe peut l'enrôler à sa place ». Enrôlé veut dire `zimbraTwoFactorAuthEnabled` à TRUE **et**
  un secret TOTP présent. La présence se teste par le filtre LDAP (`zimbraTwoFactorAuthSecret=*`), dans l'annuaire :
  la valeur, chiffrée mais réversible (docs/fluid-ng-2fa.md), n'en sort jamais. Un secret sans activation (un enrôlement
  commencé, pas fini) compte comme non enrôlé, et un compte enrôlé par le seul code par courriel aussi ;
- « ALERT administrateurs : S compte(s) système avec un drapeau d'administration, hors de ceux de Zimbra et de
  fluid-ng-exporter : exemptés du second facteur, leur mot de passe seul ouvre leurs droits ». Le compte de l'exporteur
  (`fluid-ng-exporter@`, délégué, quelques droits de lecture) est le seul attendu : il est système par conception, et
  personne n'y saisit de code.

Aucune de ces lignes n'est une faute de `status` : un administrateur créé entre deux `configure` n'a pas encore le
réglage. La console ouverte au réseau, les deux ALERT en deviennent une (« Console ouverte au réseau ») ; les
non-enrôlés, jamais.

**Enrôler, puis ouvrir.** Avec le second facteur exigé et sans secret, la connexion répond `TWO_FACTOR_SETUP_REQUIRED`,
et la console d'administration de Zimbra comme la console `fluid-ng-admin` restent fermées au compte tant qu'il n'a pas
enrôlé. Or l'enrôlement (`EnableTwoFactorAuthRequest`, sur le 443 public) se fait alors avec le mot de passe seul :
qui détient le mot de passe d'un administrateur non enrôlé peut enrôler son propre téléphone à sa place. À
l'installation, le mot de passe d'`ADMIN` n'est connu que de root (`/root/fluid-ng-installer/admin-password`) : la
fenêtre est négligeable, et `ADMIN` s'enrôle par le webmail avant tout. Sur un parc migré, dont les administrateurs
ont des mots de passe anciens, elle ne l'est pas : chaque administrateur s'enrôle avant d'ouvrir la console au réseau.

### Verrouillage sur le second facteur

Le verrouillage des comptes de Zimbra est coupé par défaut (`zimbraPasswordLockoutEnabled` FALSE). `configure` l'allume
sur chaque administrateur, sur les codes faux seulement :

| Attribut | Valeur | Rôle |
|---|---|---|
| `zimbraPasswordLockoutEnabled` | `TRUE` | le verrouillage du compte, pour les deux compteurs |
| `zimbraPasswordLockoutMaxFailures` | `0` | le compteur des mots de passe faux coupé : un mot de passe faux ne verrouille pas |
| `zimbraTwoFactorAuthLockoutMaxFailures` | `10` | dix codes faux verrouillent (la valeur de l'amont, posée sur le compte) |

Chaque compteur ne joue que si son seuil dépasse 0, et le verrouillage vaut dès que l'un joue (`LdapLockoutPolicy`, lu
sur la 10.1.20). Il faut donc le mot de passe pour atteindre le code, et pour verrouiller : un inconnu qui essaie des
mots de passe ne ferme pas la porte à l'administrateur ; qui a deviné ou volé le mot de passe bute sur dix codes, sur
tous les chemins (webmail, console, console d'administration de Zimbra), puis le compte passe à `lockout`. La durée
et la fenêtre de comptage restent celles de l'amont, non posées par l'installeur (`zimbraPasswordLockoutDuration` et
`zimbraPasswordLockoutFailureLifetime`, une heure chacune).

**Déverrouiller.** Le chemin d'administration refuse un compte dont le statut n'est pas `active`, avant même le mot
de passe : un administrateur verrouillé n'entre plus dans aucune des deux consoles. En root sur le serveur :

```
su - zimbra -c 'zmprov ma <compte> zimbraAccountStatus active'
```

La durée écoulée, une connexion réussie par le webmail réactive le compte et vide ses deux compteurs. Le chemin
d'administration ne le réactive pas : le mot de passe juste y rend `service.PERM_DENIED`, et le compte reste en
`lockout`. Le prix accepté : qui détient le mot de passe d'un administrateur peut le verrouiller par dix codes faux,
jusqu'au `zmprov ma` ou, la durée écoulée, jusqu'à une connexion par le webmail.

**Vu sur un serveur** (GA 113, comptes jetables, le seuil des codes abaissé à trois, les durées à 60 s là où un cas
les demande) :

- trois codes faux, le mot de passe juste avant chacun, par le webmail comme par 7071 : `lockout` ;
- quatre mots de passe faux : toujours `active`, aucun compté ;
- un code juste vide le compteur des codes faux ; `zmprov ma … zimbraAccountStatus active` aussi ;
- la durée écoulée, le mot de passe juste par 7071 : `service.PERM_DENIED`, toujours `lockout` ; une connexion par le
  webmail : `active`, les deux compteurs vides.

L'exporteur (`fluid-ng-exporter@`) n'est pas concerné : compte système, hors des administrateurs comptés, il garde le
verrouillage coupé, comme le prévoit sa conception (personne n'y saisit de code).

## Ouvrir l'ancienne console de Zimbra

La console d'administration propre à Zimbra (port 7071) est installée avec le serveur et fermée au réseau par défaut (`ADMIN_NETWORKS`
vide) : la console de fluid-ng la remplace (« Console ouverte au réseau »). Les gestes, pas à pas (l'ouvrir pour une adresse, pour tous, la
refermer, ce qu'il faut taper, ce que montre l'ancienne console) sont sur la page du serveur « Ouvrir l'ancienne console »
([serveur/ancienne-console.md](serveur/ancienne-console.md)) ; le détail technique est ici.

- `ADMIN_NETWORKS` du fichier de réponses ouvre 7071 et, avec `OPEN_CONSOLE=ngadmin`, le reste de 9071 (`/zimbraAdmin/`, répondu 403 ailleurs par le
  proxy) à ces adresses ; `OPEN_CONSOLE` seul dit qui joint `/ngadmin/` : les deux se règlent à part. `0.0.0.0/0 ::/0` ouvre 7071 à tous, avec
  une ALERT.
- `configure` dure environ trois minutes. Il réécrit la table du pare-feu (une règle `ip saddr <adresses> tcp dport { 7071, 9071 } accept`) et recharge le
  proxy ; aucun service de Zimbra ne redémarre, le courrier et le webmail continuent. Pendant qu'il tourne, environ deux minutes, 9071 est tenu
  fermé sauf depuis `ADMIN_NETWORKS`, puisque les bornes de la console (qui portent les adresses) sont réécrites : la ligne « ALERT console: 9071 was open …
  closed again » est normale, et 9071 répond de nouveau à tout le monde à la fin.
- Vérifié sur une installation neuve (Ubuntu 24.04), depuis une autre adresse que celle du serveur : fermée, 7071 ne répond pas ; ouverte pour une
  adresse, 7071 et `/zimbraAdmin/` répondent 200 là et nulle part ailleurs, `/ngadmin/` répond à tout le monde ; ouverte à tous, 200 de partout ;
  refermée, 7071 ne répond pas et `/zimbraAdmin/` sur 9071 répond 403. L'ancienne console dessine les services en marche (17 sur 17) et accepte le
  mot de passe de l'administrateur. Pas vérifié : ses pages une à une ; l'installeur ne pose pas son adresse de déconnexion (`zimbraAdminConsoleLogoutURL`).

## Console ouverte au réseau

La console (`fluid-ng-admin`, 9071) peut s'ouvrir à tout le réseau, Internet compris, pour des administrateurs sans
adresse fixe ni VPN : clé `OPEN_CONSOLE`. 7071, la console d'administration de Zimbra en direct, reste à
`ADMIN_NETWORKS` quelle que soit la valeur, et la fermeture de mise à jour ne change pas (9071 fermé au reste du
réseau jusqu'à `reopen`).

**Par défaut, sur une installation neuve par les écrans**, la console répond à tout le monde : les écrans écrivent
`OPEN_CONSOLE=ngadmin` (et `FIREWALL=yes`) dans le fichier de réponses sans poser de question, quand la console est parmi les
modules, et gardent une valeur déjà écrite (`OPEN_CONSOLE=no` compris, `FIREWALL`, `ADMIN_NETWORKS`). Le mot de passe de
l'administrateur et le verrou de Zimbra après dix échecs se tiennent devant elle ; le second facteur n'est pas une condition
(il est facultatif : « Second facteur des administrateurs »). L'ancienne console de Zimbra (7071) reste fermée au réseau
(« Ouvrir l'ancienne console de Zimbra »). Un fichier de réponses qui ne dit rien d'`OPEN_CONSOLE` veut toujours dire
`no`, comme avant : une mise à jour, ou le rôle Ansible, ne changent rien d'eux-mêmes.

| `OPEN_CONSOLE` | 9071 | 7071 |
|---|---|---|
| `no` (ou `non`), par défaut | `ADMIN_NETWORKS` | `ADMIN_NETWORKS` |
| `ngadmin` | tout le réseau pour `/ngadmin/` ; le reste, la console d'administration de Zimbra, à `ADMIN_NETWORKS` (403 ailleurs, par le proxy) | `ADMIN_NETWORKS` |
| `all` (ou `tout`) | tout le réseau, la console d'administration de Zimbra comprise (`location /` de 9071, vers 7071) | `ADMIN_NETWORKS` |

Le mot français est lu comme l'anglais, que l'installeur garde. Toute autre valeur arrête la lecture du fichier :
« OPEN_CONSOLE : no, ngadmin ou all (ou non, ngadmin, tout), pas « … » ». La machine office la refuse, sans objet.
Par Ansible : `fluid_ng_open_console` ([installeur/ansible/README.md](../../installeur/ansible/README.md)).

**Refus.** `check`, `prepare-upgrade` et `configure` refusent, et ne posent rien, une valeur autre que `no` :
- sans la console dans `MODULES` (« OPEN_CONSOLE=… ouvre au réseau le port de la console (fluid-ng-admin), qui n'est
  pas dans MODULES ») ;
- avec `FIREWALL=non` : seul un pare-feu garde 7071 et les ports internes fermés quand 9071 s'ouvre. `externe` est
  admis : la ligne déclarée dit au pare-feu en amont d'ouvrir 9071 à tous et 7071 à `ADMIN_NETWORKS` seulement
  (« Pare-feu »), et l'installeur ne vérifie rien en amont.

**La table**, avec `FIREWALL=oui` : une règle sans adresse, après celles d'`ADMIN_NETWORKS`, avant celle qui jette.
La table est `inet` : la règle vaut en IPv4 et en IPv6.

```
		ip saddr { 192.0.2.0/24 } tcp dport { 7071, 9071 } accept
		tcp dport 9071 accept
		tcp dport { 389, 636, 3306, 3310, 7000-7999, 8000-8999, 9071, … } counter drop
```

`configure` le dit : « pare-feu : ports internes fermés au réseau, 9071 ouvert à tous (OPEN_CONSOLE=ngadmin), 7071 à
192.0.2.0/24 seulement ». `status` compare la table aux règles écrites (« Pare-feu ») : la règle manquante se dit « la
règle qui ouvre 9071 à tous absente » ; `OPEN_CONSOLE` remis à `no`, la règle encore chargée se dit « règle en trop :
tcp dport 9071 accept », jusqu'au `configure` suivant, qui la retire.

**Ouvert à la fin seulement, ses protections vérifiées.** `configure` n'ouvre 9071 à tout le réseau qu'à sa fin,
après les modules et le second facteur des administrateurs, quand trois conditions tiennent :
- `fluid-ng-2fa` en marche (`fluid-ng-2fa-config status`) ;
- chaque administrateur avec « second facteur exigé, verrouillage après 10 codes faux », lu dans LDAP : un LDAP
  illisible ne vaut pas un accord ;
- les fichiers du débit de la console tels que l'installeur les écrit (« Débit de la console ») : avec `ngadmin`, ce
  sont eux qui portent le 403 de la console d'administration de Zimbra.

Jusque-là, la table garde 9071 à `ADMIN_NETWORKS` : « pare-feu : ports internes fermés au réseau, console ouverte à … ;
9071 gardé fermé au reste du réseau tant que ses protections ne sont pas vérifiées (OPEN_CONSOLE=…) ». Un `configure`
arrêté en route, `nginx -t` qui refuse les fichiers du débit par exemple, laisse donc 9071 fermé au reste du réseau. À
la fin, les trois conditions réunies, `configure` repose la table, 9071 ouvert. Une qui manque : 9071 reste fermé, sur
une ligne ALERT qui dit laquelle (« ALERT console : fluid-ng-2fa n'est pas en marche (…) : 9071 fermé au réseau, sauf
depuis ADMIN_NETWORKS (OPEN_CONSOLE=…) ; « … configure … » l'ouvrira, ceci réglé »), et `status` est en défaut : la
table n'est pas celle des réponses, et la ligne de la condition manquante le dit aussi.

Déjà ouvert, toutes les conditions réunies au début de `configure`, 9071 reste tel quel, rien n'est rechargé :
« pare-feu : déjà à jour ». Ouvert alors qu'une condition manque (un administrateur créé depuis le dernier passage,
`fluid-ng-2fa` arrêté, un fichier du débit retouché), `configure` le referme dès le début, et le dit : « ALERT console :
9071 était ouvert à tout le réseau alors que … : refermé au réseau, sauf depuis ADMIN_NETWORKS ; configure le rouvre à
la fin, ses protections vérifiées ». Si une condition tombe pendant le passage, la fin le referme de même. Refermer ne
touche que 9071, pour le reste du réseau : `ADMIN_NETWORKS` le garde, les connexions établies aussi, et aucun autre port
ne change.

**`ngadmin` : la console d'administration de Zimbra reste à `ADMIN_NETWORKS`.** Le pare-feu ouvre 9071 à tous ; le
proxy, lui, ne sert à qui vient d'ailleurs que `/ngadmin/` (et `/ngadmin`, qui y renvoie) et la racine, qui y mène.
Tout autre chemin de 9071 (`/zimbraAdmin/`, `/service/admin/soap`, `/service/preauth`…) répond 403 hors
d'`ADMIN_NETWORKS` et de la boucle locale. Deux ajouts aux fichiers du débit (« Débit de la console ») :

- dans `fluid-ng-console.global.conf`, un `geo` sur `$zcsng_client_addr` qui vaut 1 pour `127.0.0.0/8`, `::1` et chaque
  entrée d'`ADMIN_NETWORKS`, 0 sinon ; puis un `map` de `"$zcsng_admin_net:$uri"` qui vaut 0 pour `1:` (tout chemin
  depuis ces réseaux), `0:/ngadmin` suivi de `/` ou de rien, et `0:/` exactement ; 1 pour le reste ;
- dans `fluid-ng-console.admin.conf`, au niveau `server` : `if ($zcsng_classic_block) { return 403; }`.

Pas d'`allow`/`deny` : ils lisent le pair, et un répartiteur déclaré dans `TRUSTED_PROXIES` passerait pour le client.
`$uri` est le chemin normalisé, celui que les `location` comparent : un segment `..` ou une barre échappée ne mène pas
ailleurs que là où il est classé. Une adresse que `geo` ne sait pas lire tombe dans le défaut, 0 : dehors.
`ADMIN_NETWORKS` vide, la console d'administration de Zimbra n'est servie qu'au serveur lui-même. Avec `all`, ni `geo`
ni 403 : tout 9071 est ouvert. `configure` le dit sur la ligne du débit (« … ; la console d'administration de Zimbra
réservée à ADMIN_NETWORKS, 403 ailleurs »), et `status` compare les fichiers, ces lignes comprises.

**Supposé** : que le `geo` du nginx de Zimbra lise une adresse IPv6 donnée par une variable, et que le 403 arrive bien
avant toute `location` de Zimbra sur 9071. `nginx -t` tranche la syntaxe à chaque `configure` ; un essai du dehors
(Classic en 403, `/ngadmin/` servi) tranchera le reste.

**L'ALERT**, dans `check`, `configure`, `status` et le bilan d'`upgrade` : un avertissement, ni refus ni faute.

```
ALERT console : 9071 ouvert à tout le réseau (OPEN_CONSOLE=ngadmin), pour /ngadmin/ seul, la console d'administration de Zimbra réservée à ADMIN_NETWORKS ; le mot de passe des administrateurs est la barrière, avec le verrou de Zimbra après dix échecs
```

Avec `all`, « , la console d'administration de Zimbra comprise » suit la parenthèse. Avec le second facteur exigé
(`ADMIN_SECOND_FACTOR=yes`), la fin devient « le second facteur des administrateurs est la seule barrière ; 1
administrateur(s) sur 3 sans second facteur enrôlé : d'ici là, qui a son mot de passe l'enrôle à sa place » : les
administrateurs sont comptés comme dans « Second facteur des administrateurs », jamais nommés ; tous enrôlés, « N
administrateur(s), chacun avec son second facteur enrôlé ». Avant l'installation, `check` dit qu'`ADMIN` n'aura pas de
second facteur, à enrôler par le webmail avant tout.

`check` et `configure` disent ce que fait `configure`. `status` et le bilan d'`upgrade` disent ce que tient la table
chargée (`FIREWALL=oui`), toujours sur une ligne ALERT, sans faute de plus :
- la règle de 9071 chargée : la ligne ci-dessus ;
- 9071 tenu fermé, une protection manquante : « ALERT console : 9071 tenu fermé au réseau, sauf depuis ADMIN_NETWORKS
  (OPEN_CONSOLE=…) : fluid-ng-2fa n'est pas en marche (…) ; « … configure … » l'ouvrira, ceci réglé » ;
- 9071 fermé alors que ses protections sont là, la règle retirée à la main par exemple : « ALERT console : 9071 ouvert
  seulement à ADMIN_NETWORKS (OPEN_CONSOLE=…) : ses protections sont là, mais la règle qui l'ouvre à tout le réseau
  n'est pas chargée ; « … configure … » la pose » ;
- la table `inet fluid_ng` absente : « ALERT console : table inet fluid_ng non chargée : … ».

La faute, elle, vient des lignes du pare-feu (la table n'est pas celle des réponses) et de la protection manquante.
Avec `FIREWALL=externe`, le pare-feu en amont ouvre 9071 : `status` dit la ligne ci-dessus.

**Le risque accepté.** Tout le réseau joint la page de connexion de la console, et avec `all` celle de la console
d'administration de Zimbra. Par défaut, la barrière est le mot de passe de l'administrateur et le verrou de Zimbra : dix
mots de passe faux verrouillent le compte une heure (« Verrou de compte des administrateurs »), le débit de chaque adresse
est borné à 10 requêtes par seconde (« Débit de la console »). Restent ouverts à tous : le verrouillage d'un administrateur
par qui connaît son nom (dix mots de passe faux) ; un mot de passe faible ou réutilisé ; avec `all`, tout ce que Zimbra sert
sur 9071 avant l'authentification, joignable de partout au lieu des seuls `ADMIN_NETWORKS` (avec `ngadmin`, `/ngadmin/`
seul). Pour mettre une seconde barrière devant, `ADMIN_SECOND_FACTOR=yes` (« Second facteur des administrateurs ») ;
`OPEN_CONSOLE=no` garde la console à `ADMIN_NETWORKS` ; `ngadmin` vaut mieux que `all`.

**Avec le second facteur, enrôler puis ouvrir** (`ADMIN_SECOND_FACTOR=yes`). L'ordre, sur une installation neuve comme sur
un parc migré :
1. `OPEN_CONSOLE=no`, la console et `fluid-ng-2fa` dans `MODULES`, `ADMIN_SECOND_FACTOR=yes`, puis `configure` : le second
   facteur est exigé de chaque administrateur ;
2. chaque administrateur l'enrôle par le webmail (443) ; `ADMIN` avec le mot de passe de
   `/root/fluid-ng-installer/admin-password` ;
3. `status` : plus de ligne « sans second facteur enrôlé », aucune ALERT administrateurs ni console ouverte ;
4. `OPEN_CONSOLE=ngadmin`, puis `configure`.

L'installeur ne refuse pas d'ouvrir avant l'étape 3 : il le dit, sur la ligne ALERT, à chaque `check`, `configure`
et `status`.

**Un `/0` dans `ADMIN_NETWORKS`** (`0.0.0.0/0`, `::/0`) reste admis, avec sa propre ALERT dans `check`, `configure`,
`status` et le bilan d'`upgrade` : il ouvre aussi 7071 à tous, et, pendant une mise à jour, tous les ports de Zimbra,
25 compris (« Fermeture pendant la mise à jour »). `OPEN_CONSOLE` ouvre 9071 seul.

```
ALERT ADMIN_NETWORKS : 0.0.0.0/0 ::/0 laisse entrer tout le réseau sur 7071, la console d'administration de Zimbra en direct, et sur 9071 ; et, pendant une mise à jour, sur tous les ports de Zimbra, 25 compris. Pour ouvrir la console seule, OPEN_CONSOLE (docs/installeur.md, « Console ouverte au réseau »)
```

**Ce que `status` exige de plus, la console ouverte** (`OPEN_CONSOLE` autre que `no`). Le mot de passe, avec le verrou,
est la barrière sur 9071 (le second facteur aussi, quand il est exigé), et ce qui la contourne ou l'affaiblit est une
faute de `status`, sur une ligne ALERT :
- avec le second facteur exigé, `fluid-ng-2fa` qui n'est pas en marche (`fluid-ng-2fa-config status` autre que 0) : sans l'extension, le mot de passe
  seul ouvre la console d'administration de Zimbra (« ALERT console ouverte : fluid-ng-2fa n'est pas en marche … ») ;
  la ligne dit d'où, comme le pare-feu le tient à l'instant : « à tout le réseau », ou « depuis ADMIN_NETWORKS ; 9071
  tenu fermé au reste du réseau » quand la table `inet fluid_ng` est chargée sans la règle qui ouvre 9071 ; de même pour
  la clé de préauthentification ci-dessous ; la console fermée, la même panne reste la ligne « module fluid-ng-2fa : en
  défaut », sans faute ;
- un domaine qui porte une clé de préauthentification (`zimbraPreAuthKey`) : `/service/preauth` avec `admin=1` donne
  un jeton d'administrateur sans le mot de passe. Les domaines sont comptés par un filtre LDAP sur la présence de la clé
  (`zimbraPreAuthKey=*`, aucun attribut demandé) : sa valeur n'est jamais lue. Avec `OPEN_CONSOLE=all`, 9071 y mène
  depuis tout le réseau : la ligne dit de retirer la clé (`zmprov md <domaine> zimbraPreAuthKey ''`) ou de fermer la
  console. Avec `ngadmin`, le proxy y répond 403 hors d'`ADMIN_NETWORKS` : la clé reste une faute, puisque cette réserve
  est alors tout ce qui l'arrête, et la ligne le dit, avec ce motif, puis dit de la retirer ;
- un administrateur sans rien qui freine un mot de passe faux (le seuil de 0 d'un `configure` plus ancien, pas de verrou),
  ou, avec le second facteur exigé, sans « second facteur exigé, verrouillage après 10 codes faux » ; ou un compte système
  inconnu avec un drapeau d'administration (« Second facteur des administrateurs ») : devant 9071 ouvert, son mot de passe
  serait deviné sans fin. Les administrateurs non enrôlés ne sont pas une faute : l'ALERT console les compte ;
- les fichiers du débit de la console absents ou changés (« Débit de la console »).

## Débit de la console

Avec `fluid-ng-admin` dans `MODULES`, `configure` borne le débit de 9071 par adresse du client, au proxy, que la console
soit ouverte au réseau ou non. Deux fichiers de `/etc/fluid-ng/nginx.d`, root, 0644, qui portent aussi, avec
`OPEN_CONSOLE=ngadmin`, la console d'administration de Zimbra réservée à `ADMIN_NETWORKS` (« Console ouverte au
réseau ») :

| Fichier | Où nginx le lit | Contenu |
|---|---|---|
| `fluid-ng-console.global.conf` | le bloc `http` (`*.global.conf`, patch 0002 de `zm-nginx-conf`) | `limit_req_zone $zcsng_client_addr zone=zcsng_admin:10m rate=10r/s;` et `limit_conn_zone $zcsng_client_addr zone=zcsng_admin_conn:10m;` |
| `fluid-ng-console.admin.conf` | les blocs `server` du port d'administration (`*.admin.conf`, patch 0006) | `limit_req zone=zcsng_admin burst=300 nodelay;`, `limit_conn zcsng_admin_conn 100;`, et `limit_req_status`, `limit_conn_status` à 429 |

Par adresse : 10 requêtes par seconde, une rafale de 300 servie sans attente, 100 requêtes en cours ; au-delà, 429. Tout
9071 compte, `/ngadmin/` comme la console d'administration de Zimbra, qui tire des dizaines de fichiers à l'ouverture :
les valeurs la laissent charger, et laissent passer plusieurs administrateurs derrière une même adresse. La clé est
`$zcsng_client_addr`, l'adresse que croit le proxy (« Adresse du client et répartiteurs de charge ») : derrière un
répartiteur déclaré dans `TRUSTED_PROXIES`, chaque client a la sienne, quand `$remote_addr` ne verrait que le
répartiteur.

Le débit arrête les inondations, pas la devinette : 10 requêtes par seconde laissent des centaines de milliers d'essais
par jour. La devinette, ce sont le verrouillage (« Verrouillage sur le second facteur ») et, sur `/ngadmin/`, le
limiteur des connexions de la console ([fluid-ng-admin.md](../fluid-ng-admin.md)).

**`configure`** écrit les deux fichiers après `zmproxyconfgen`, puis `nginx -t` les lit avec le reste, et le proxy est
rechargé : « réglage : débit de la console borné par adresse (9071 : 10 requêtes/s, rafale de 300, 100 requêtes en
cours ; au-delà, 429) ». Rejoué, il ne réécrit rien et ne dit rien. Si `nginx -t` refuse, il remet les deux fichiers
tels qu'ils étaient (ou les retire, s'ils n'y étaient pas), ne recharge rien et s'arrête : « nginx refuse la
configuration, rien n'a été rechargé ; débit de la console : … remis comme avant ». Laissé en place, un fichier refusé
ferait échouer le prochain redémarrage du proxy. La copie des fichiers d'avant, dans un répertoire temporaire, ne vit
que jusqu'à `nginx -t` : retirée dès qu'il passe, même si `zmproxyctl reload` échoue ensuite, ou remise en place par
tout arrêt sur erreur d'ici là. La console sortie de `MODULES`, il les retire : « réglage : débit de la console retiré,
la console hors de MODULES » ; 9071 reste alors fermé au réseau, sauf `ADMIN_NETWORKS`, puisque `OPEN_CONSOLE` demande
la console.

**`status`** compare les deux fichiers à ce que `configure` écrirait : « console : débit borné par adresse (…) », ou
« ALERT console : le débit de 9071 n'est pas borné comme l'écrit l'installeur (… absents ou changés) ; « … configure
… » les repose ». Une faute avec `OPEN_CONSOLE`, une ALERT seule sinon. Un fichier retouché à la main est réécrit au
`configure` suivant.

**Supposé** : les modules `limit_req` et `limit_conn` compilés dans le nginx de Zimbra. nginx les compile par défaut,
et `nginx -V` ne nomme que ceux qu'on retire (`--without-http_limit_req_module`) ; `nginx -t` le tranche à chaque
`configure`, sur un serveur.

## Adresse du client et répartiteurs de charge

mailboxd lit l'adresse du client dans `X-Forwarded-For` quand la requête vient d'une adresse de
`zimbraMailTrustedIP`.

Notre proxy envoie une seule adresse, `$zcsng_client_addr` : son pair, sauf si ce pair est déclaré
dans un fichier `*.trusted-proxies`. Dans ce cas, c'est la dernière adresse de son
`X-Forwarded-For` qui compte. Le proxy n'envoie ni `X-Forwarded-Port` ni `-Proto`. Le nginx de Zimbra n'a pas le module realip : d'où les `map`. Un module qui relaie lui
aussi l'adresse du client utilise `$zcsng_client_addr`.

Derrière un répartiteur de charge, il faut donc le déclarer (`TRUSTED_PROXIES`, adresses exactes).
Sans cette déclaration, c'est son adresse qui apparaît comme celle du client.

Le serveur lui-même (127.0.0.1, ::1 et son adresse) est toujours déclaré, comme mailboxd le fait
dans `zimbraMailTrustedIP`. Les modules Fluid-NG appellent Zimbra par le proxy, et transmettent
l'adresse de leur propre client. Sans cette déclaration, le proxy la remplaçait par celle du
serveur : essai du 2026-11-07, `fluid-ng-eas` montrait pour `oip` l'adresse du serveur, pour un client qui venait
d'ailleurs. Seul un processus local peut se présenter avec ces adresses.

## Le fichier des hôtes

`install.sh` lit lui-même le fichier des hôtes, pas le DNS (`checkRequired` de `util/utilfunc.sh`). Il s'arrête, code 1, par
« Installation can not proceeed. Please fix your /etc/hosts file », sur une machine dont le fichier n'a pas de ligne
« adresse nom » pour le nom du serveur, et sur une ligne `127.0.0.1` dont le premier nom n'est pas `localhost` (MySQL
n'accorde ses droits qu'à `localhost`). Une image neuve d'Ubuntu n'a que `127.0.0.1 localhost`, ou la ligne
`127.0.1.1 <nom>` : le nom est bon dans le DNS, `check` passait, et `install.sh` s'arrêtait une demi-minute plus tard. C'est
ce qui est arrivé à la première installation sur une image brute.

**Ce que fait l'installation**, sur une machine sans Zimbra (une machine avec Zimbra garde son fichier ; la mise à jour
ne l'écrit jamais) :

| État du fichier | Ce que fait `install` |
|---|---|
| pas de ligne pour le nom | ajoute à la fin la ligne `<adresse> <nom> <nom court>` |
| une ligne en `127.x` porte le nom (`127.0.1.1 <nom> <nom court>`, ou la ligne `127.0.0.1` de Debian et de Red Hat) | ôte de cette ligne le nom et le nom court, quels que soient les autres noms ; une ligne qui n'a plus de nom disparaît ; ajoute la ligne ci-dessus |
| la ligne est là, avec l'adresse de la machine | rien : le fichier n'est pas touché, aucune copie |
| la première ligne qui nomme le serveur porte une autre adresse | **refuse**, avant toute action, avec la ligne à écrire |
| la ligne `127.0.0.1` commence par un autre nom que `localhost` | **refuse**, avant toute action, avec la ligne à écrire |

L'adresse est celle où mène le nom : celle du résolveur, ou, quand le fichier mène à une adresse de boucle, celle du DNS
seul (`getent -s dns`) ; la machine doit la porter. Sans elle, le refus dit la ligne à écrire à la main
(« `<l'adresse> <nom> <nom court>` »). Rien d'autre ne change dans le fichier : les commentaires et les autres lignes restent
comme ils étaient.

**Dit avant d'être fait.** `check` n'écrit rien et dit ce que `install` fera : « hosts file : … the installation writes
it », avec les lignes ôtées et mises. Les écrans le montrent au résumé, avant « Installer », pour le nom qui vient d'être
tapé. `install` l'écrit au journal : la copie datée du fichier, `/etc/hosts.fluid-ng-<date>-<heure>`, les lignes ôtées et
mises, et le retour arrière (`cat <copie> > /etc/hosts`). Joué deux fois, il ne change rien la seconde.

**cloud-init.** Quand cloud-init gère le fichier (`manage_etc_hosts` vrai ou `template` : la dernière valeur l'emporte entre
`/etc/cloud/cloud.cfg`, son `cloud.cfg.d` et la configuration que cloud-init a fusionnée pour cette instance, données
utilisateur comprises), il le réécrit à chaque démarrage depuis son modèle `/etc/cloud/templates/hosts.debian.tmpl`, dont la ligne
`127.0.1.1 {{fqdn}} {{hostname}}` ramènerait le nom sur `127.x` et ferait refuser la prochaine mise à jour par la vérification de l'installeur.
Un `manage_etc_hosts: false` dans `cloud.cfg.d` n'y change rien quand les données utilisateur disent true. L'installation corrige donc
le modèle : cette ligne devient `<adresse> <nom> <nom court>`, le reste demeure, une copie datée est gardée
(`<modèle>.fluid-ng-<date>`, pour la remettre : `cat <copie> > /etc/cloud/templates/hosts.debian.tmpl`), et elle le dit. `check` et le
résumé des écrans le disent avant. Sans modèle, ou s'il ne s'écrit pas, une ALERT donne la ligne à y mettre. La configuration de
cloud-init n'est pas changée. Avec `manage_etc_hosts: localhost`, cloud-init ne lit pas le modèle : il ajoute lui-même `127.0.1.1 <nom> <nom court>`
à chaque démarrage (ou les noms à la ligne `127.0.1.1` qui s'y trouve), et rien de ce que l'installeur écrit ne tient ; `check` et `install` le disent par une
ALERT (mettre `false` là où la valeur qui l'emporte est posée, ou `true` : le modèle est alors corrigé), et le modèle n'est pas touché. La configuration de
cloud-init n'est pas changée. Le modèle est un fichier de configuration du paquet `cloud-init` : quand une mise à jour du paquet en apporte
un neuf, dpkg demande lequel garder (une mise à jour automatique laisse alors `cloud-init` à monter à la main ; l'apt de l'installeur garde le nôtre,
et le neuf se prend à la main).

**Derrière un NAT, ou sans DNS.** Le nom devrait mener à l'adresse du serveur dans le DNS. Quand il mène à une adresse que la machine ne
porte pas (un serveur derrière une box ou le NAT d'un hébergeur : le DNS dit l'adresse publique, la machine porte la privée), ou à aucune,
et que la machine n'a qu'une adresse IPv4, l'installation prend cette adresse, l'écrit dans le fichier des hôtes et le dit à la
vérification et au résumé (« le DNS mène <nom> à X, ce serveur porte Y : normal derrière un NAT »). Le courrier et le web de l'extérieur
n'atteignent alors le serveur que si X lui est redirigée (ports 25, 465, 587, 143, 993, 443, 9071) et, sans DNS, le courrier entrant attend
que le nom mène au serveur. Avec plusieurs adresses, le choix est celui de l'administrateur : `IP=<adresse>` dans le fichier de réponses, ou
la ligne à la main (`check` l'imprime).

**Sur un serveur qui a déjà Zimbra**, un démarrage de cloud-init peut ramener le nom sur une adresse `127.x` : le contrôle d'une mise à
jour refuse alors, ne change rien, et dit les commandes à coller. Les fichiers corrigés sont préparés dans
`/root/fluid-ng-installer` ; chaque commande garde l'ancien fichier à côté (`.before-fluid-ng-<heure>`), une pour le fichier des hôtes, et une
pour le modèle de cloud-init quand cloud-init gère le fichier. Une dernière ligne redémarre Zimbra (`su - zimbra -c 'zmcontrol restart'`) : ses services écoutent sur
l'adresse où menait le nom à leur démarrage. Relancez ensuite la même commande.

**Les autres refus d'`install.sh`**, sur une machine sans Zimbra, que `check` voit désormais (ils ne se voyaient qu'après une
demi-minute de travail) : `/usr/bin/perl` absent, ni `rsyslogd` ni `syslog-ng`, `/opt` ou `/opt/zimbra` lien symbolique,
moins de 100 Mo libres dans `/tmp` ou de 5 Go sous `/opt/zimbra` (ou `/opt`), un utilisateur `zimbra` qui existe avec
un autre répertoire ou un autre interpréteur que `/opt/zimbra` et `bash`. Les refus d'`install.sh` que seul un Zimbra
installé atteint (une mise à jour) sont ceux de « Mettre à jour une installation ».

**Après un échec.** Les écrans et le journal montrent la fin de la sortie d'`install.sh`, à la ligne, mots de passe
masqués, même quand `install.sh` s'est arrêté de lui-même sans ligne d'échec de zmsetup. Relancez l'installeur, sans argument :
il reprend où il s'est arrêté. Les minuteries d'apt et cron restent suspendus jusqu'à ce que le passage arrive à sa fin (`configure` et son `status`), les réponses tirées
pour les services sont effacées, et le mot de passe de l'administrateur, tiré une fois, est gardé.

## `install.sh` surveillé

`install` et `upgrade` lancent `install.sh` de la même façon : en arrière-plan, surveillé. L'installeur n'attend pas
sans fin une installation : il surveille `install.sh` et l'arrête à une ligne d'échec ou à la borne.

- **Lignes d'échec.** Toutes les dix secondes, l'installeur lit la sortie d'`install.sh` et les journaux de zmsetup
  de ce passage (`/tmp/zmsetup.<date>.log`, plus récents que le lancement). Il cherche ces lignes, de la première à
  la dernière :

  | Ligne | Ce qu'elle dit |
  |---|---|
  | `Failed to connect to mysql...giving up!` | zmmyinit ne joint pas MariaDB et abandonne |
  | `failed. (<code>)` après `Initializing ldap...` | zmldapinit en échec |
  | `Configuration failed` | zmsetup en échec (`failConfig`) |
  | `UPGRADE FAILED - exiting` | zmupgrade en échec |
  | `failed with exit code: <code>.` | LDAP ne démarre pas |

  Une ligne trouvée vaut échec, même si `install.sh` finit ensuite en 0.
- **Borne.** Après 90 minutes, `install.sh` est arrêté. Il prend d'ordinaire environ 40 minutes, et le rôle Ansible
  coupe `install` à deux heures : la borne de l'installeur tombe avant, avec son message. Le temps de
  `mariadb-upgrade` n'y compte pas (point suivant).
- **`mariadb-upgrade`.** En mise à jour, `zmupgrade` le lance (zm-build 0006) : « Running mysql_upgrade... » dans le
  journal de zmsetup, puis « done. », « not needed, … » ou « failed … » sur une ligne suivante. D'une version majeure
  de MariaDB à l'autre, il convertit toutes les tables : sur une grosse base, c'est là que le temps passe. L'arrêter
  au milieu laisserait un répertoire de données à moitié converti, ce qui est pire que d'attendre. Tant qu'il tourne :
  - la borne de 90 minutes est suspendue ; elle reprend à sa fin, sans compter son temps ;
  - les lignes d'échec restent lues toutes les dix secondes, mais **rien n'est arrêté**, ni sur une ligne d'échec, ni
    sur un `INT` ou un `TERM` ;
  - une ligne de vie toutes les cinq minutes : la durée, la taille de son journal
    (`<zimbra_tmp_directory>/mysql_upgrade.out`) et sa dernière ligne (des noms de tables et des phases, aucun
    secret) ;
  - sa borne à lui est `MARIADB_UPGRADE_MAX_MIN`, 720 minutes par défaut. À cette borne non plus, rien n'est tué :
    l'installeur cesse d'attendre et échoue, en disant que `mariadb-upgrade` tourne encore, qu'il n'a pas été arrêté,
    où est son journal, et que l'instantané pris après `prepare-upgrade` reste le retour. Il en va de même d'une ligne
    d'échec ou d'un `INT` ou d'un `TERM` reçus pendant `mariadb-upgrade`. `upgrade` passe alors en `waiting-install`,
    sans `zmcontrol stop`. `install.sh` fait la suite de la mise à jour après `mariadb-upgrade`, seul et sans
    surveillance, derrière la fermeture : arrêter zmsetup laisserait un Zimbra à moitié monté, ce qui est pire ;
  - **la reprise** : relancer `upgrade` sur `waiting-install` attend la fin d'`install.sh` s'il tourne encore (le même
    processus, retrouvé par son numéro et son heure de départ), `MARIADB_UPGRADE_MAX_MIN` au plus, sans rien arrêter,
    avec une ligne de vie. Puis il le juge comme un `install.sh` surveillé : une ligne d'échec dans sa sortie ou dans
    les journaux de zmsetup de ce passage donne `failed-install`, et l'instantané. Sinon viennent les contrôles d'après
    `install.sh` (« Déroulé », étape 5, avec le fichier d'état de MariaDB) et la suite de la mise à jour. `upgrade`
    ne rouvre jamais. L'archive extraite, d'où `install.sh` tourne, est gardée jusqu'à la reprise. Une attente
    abandonnée de nouveau garde `waiting-install`, et `reopen` refuse cet état.

  Le rôle Ansible compte les deux bornes dans son délai d'`upgrade` : 90 minutes, plus `MARIADB_UPGRADE_MAX_MIN`,
  plus une demi-heure.
- **Arrêt.** Sur une ligne d'échec, à la borne, ou sur un `INT` ou un `TERM` reçu par l'installeur, `install.sh` est
  arrêté avec tout ce qu'il lance encore, sous `su` compris : `TERM`, puis `KILL` quinze secondes plus tard. Les
  services déjà démarrés ne sont pas dans cet arbre et restent tels quels. Pendant `mariadb-upgrade`, jamais.
- **Message.** L'installeur affiche les douze dernières lignes du journal de zmsetup, puis l'échec nommé :
  `install.sh : <ce que dit la ligne> : « <la ligne> » ; install.sh arrêté, avec ce qu'il lançait encore (<n>
  processus) ; voir <journal de zmsetup> et <install.log>`. Avant d'être affichées, ces lignes sont masquées. Toute valeur des
  mots de passe du fichier de réponses devient `***`, quelle que soit sa longueur. Une valeur des clés de
  `localconfig` qui nomment un mot de passe le devient aussi, à partir de six caractères : celles que Zimbra tire
  sont plus longues. Sans rien pour masquer, aucune ligne n'est montrée.
- **Après `install.sh`.** Une fois `install.sh` fini sans ligne d'échec, deux contrôles :
  - `mailbox` doit être `Running` dans `zmcontrol status` (mailboxd peut encore démarrer : cinq minutes au plus) ;
  - le compte `zimbra` de MariaDB doit répondre, avec le schéma de zmmyinit : `db.version` lue dans
    `zimbra.config`. Son mot de passe, lu dans `localconfig`, passe au client par un fichier d'options lu dans un
    tube, jamais en argument.

  Un échec de l'un ou de l'autre arrête `install`, ou `upgrade` en `failed-check`.

L'essai `installeur/essais/install-sh-conteneur.sh` joue tout cela en conteneur, sur noble et sur jammy, avec un
faux `install.sh` : une ligne d'échec puis un enfant sous `su` qui ne finit jamais, la borne, les autres lignes, un
`TERM`, et le compte `zimbra` de MariaDB. Pour `mariadb-upgrade`, des secondes pour des minutes : plus long que la
borne d'`install.sh` et non arrêté, avec ses lignes de vie ; qui ne finit pas, laissé en marche à sa propre borne ;
une ligne d'échec et un `TERM` pendant qu'il tourne, sans rien tuer ; un échec de `mariadb-upgrade`, après lequel
l'arrêt habituel reprend ; la borne de 90 minutes, après lui, sans son temps ; l'échec d'`upgrade` en
`waiting-install`, sans `zmcontrol stop`, tant qu'il tourne ; et le fichier d'état de MariaDB après `install.sh`.
`mise-a-jour-conteneur.sh` joue la reprise par la commande même : l'attente abandonnée à la borne de
`mariadb-upgrade` (une minute), `reopen` et `configure` refusés, `install.sh` qui finit seul, puis la reprise qui
le juge, une fois sur une ligne d'échec (`failed-install`), une fois pendant qu'il tourne encore, jusqu'à la mise à
jour faite. `mise-a-jour.sh` le lance après les autres essais. Le cas de la ligne d'échec
passe aussi en entier par `fluid-ng-installer install`, dans `mise-a-jour-conteneur.sh`.

## La file du courrier

`install.sh`, `configure` et la mise à jour redémarrent mailboxd, parfois plusieurs fois. Tant que son LMTP (7025) est
coupé, Postfix diffère ce qui va vers lui, et tient la destination pour morte jusqu'à `queue_run_delay` et
`minimal_backoff_time` (300 s par défaut). Les courriers à l'administrateur d'une installation neuve attendaient
ainsi jusqu'à cinq minutes. C'est ce qu'a vu la fiche VM de la v1, le 2026-11-11, sur une VM d'essai : deux
courriers d'essai différés alors que le LMTP écoutait de nouveau.

À la fin de `configure`, donc aussi d'`install` et de la mise à jour, et à la fin de `reopen`, l'installeur attend
que quelque chose écoute sur 7025, deux minutes au plus. Puis il lance un seul `postqueue -f`, en zimbra, et dit
« file du courrier : relancée (postqueue -f) ». Il n'attend pas que la file se vide : celle d'un vrai serveur peut
garder à bon droit du courrier différé ailleurs. Si rien n'écoute à la borne, ou si `postqueue -f` échoue, c'est une
ALERT, et rien n'échoue : la file repartira d'elle-même. Sans `postqueue` (pas de MTA sur ce serveur), rien n'est
fait ni dit.

L'essai `installeur/essais/install-sh-conteneur.sh` joue ces quatre cas avec un `ss` et un `postqueue` factices.

## Essais

Le 2026-11-07, sur une VM Ubuntu 24.04 vierge (4 vCPU, 8 Go), avec l'archive
`zcs-10.1.21_GA_2.UBUNTU24_64` :

- `install` : 26 minutes. Tous les services en marche, HTTPS 200, HTTP 302 vers HTTPS. Les quatre
  réglages sont posés, aucun avertissement de sudo pendant l'installation, aucun fichier qui
  appartienne à l'utilisateur de construction ;
- rejeu de `install` : rien ne change, et mailboxd garde le même PID ;
- `X-Forwarded-For` envoyé par un client : `oip` est l'adresse réelle. Depuis un répartiteur déclaré, `X-Forwarded-For: 6.6.6.6, 1.2.3.4`
  donne la dernière adresse de l'en-tête comme adresse du client. Une plage dans `TRUSTED_PROXIES` est refusée dès la lecture du fichier ;
- `/zdocument/x/docbuilder` (ZS-177) : 403, quelles que soient la casse et l'encodage ;
- module `fluid-ng-eas` par `MODULES` : `check` refuse tant que le paquet manque. Une fois le paquet
  installé, la route répond (401 sans identifiants), sur le domaine par défaut comme sur un domaine
  à nom virtuel ;
- `zmfixperms -extended` laisse `/etc/fluid-ng` à root ;
- par `fluid-ng-eas` (zcsng3) comme par SOAP, depuis une autre machine : l'adresse du client est celle de cette machine. Une fois la machine déclarée répartiteur, c'est
  la dernière adresse de son en-tête.

L'archive 22.04 est construite avec les mêmes contrôles de paquets, mais son installation n'est
pas encore essayée.

Depuis le 2026-11-07, ces vérifications sont versionnées dans `essais/` (voir
[fabrication.md](fabrication.md)) : `serveur.py` sur le serveur, `exterieur.py` depuis une autre
machine. Avant le pare-feu, `E1` montrait onze ports internes joignables. Après, seule la console
d'administration de Zimbra répond, depuis `ADMIN_NETWORKS`, et le rejeu de `configure` ne change plus rien.

Pièges rencontrés :
- `install.sh` hérite de l'umask de celui qui le lance. En 077, celui de Zimbra écrivait la clé et
  la source apt en 0600, apt refusait le dépôt (`NO_PUBKEY 5234D2B73B6996C7`), puis « Unable to
  install packages via apt-get ». L'installeur le lance en 022, et `zcsngConfigureApt` fixe
  lui-même les droits (0644) ;
- juste après le démarrage d'une machine, `apt-daily-upgrade` peut tenir le verrou d'apt :
  l'installeur attend qu'il soit libre (voir « Apt pendant l'installation et la mise à jour »).

## Anciens noms

Le projet s'appelait zcs-ng avant de s'appeler Fluid-NG. Un serveur installé sous l'ancien nom continue de marcher, et
l'installeur lit ce qu'il a laissé. Ce que les noms neufs remplacent :

| Ancien nom | Nom aujourd'hui |
|---|---|
| `zcs-ng-installer` | `fluid-ng-installer` |
| `/root/zcs-ng.conf` (le fichier de réponses) | `/root/fluid-ng.conf` ; un ancien fichier est encore lu quand il est seul, et l'installeur le dit une fois |
| `/root/zcs-ng-installer` (l'état de l'installeur) | `/root/fluid-ng-installer`, déplacé une fois par la première commande qui change quelque chose |
| `/etc/zcs-ng` | `/etc/fluid-ng` |
| `APT_REPOSITORY=zcs-ng` | `APT_REPOSITORY=fluid-ng` ; l'ancienne valeur est lue comme la nouvelle |
| les paquets `zcs-ng-<module>` | `fluid-ng-<module>` ; un paquet vide à l'ancien nom reste à côté de chaque module, et tire le neuf |
| le rôle Ansible `zcs_ng` | `fluid_ng` |
| les variables Ansible `zcs_ng_*` | `fluid_ng_*` ; le rôle refuse toute variable `zcs_ng_*`, avec un message qui dit de la renommer : il n'y a pas de repli |
| le playbook `installeur/ansible/zcs-ng.yml` | `fluid-ng.yml` |
| le groupe d'inventaire `zcs_ng` (et son `group_vars/zcs_ng/`) | `fluid_ng` |

Ce que la 150a ne change pas, et qu'un administrateur voit : les noms des paquets de Zimbra, avec leur suffixe `+zcsng`, et de l'archive de Zimbra elle-même ; la source d'apt et son pin (`sources.list.d/zcs-ng.sources`, `preferences.d/zcs-ng`, origine `zcs-ng`) ; le fichier de clé (`zcs-ng-apt.asc`) ; le paquet du trousseau de clés (`zcs-ng-archive-keyring`, renommé à la GA suivante).

## Depuis la GA 150

Un serveur déjà en GA 150, monté par l'ancien installeur, prend l'installeur de cette page (étapes 1 à 3). Ensuite
`./fluid-ng-installer full-upgrade` dit « nothing to update », puisque Zimbra est le même, mais `status` reste rouge (le pare-feu, la limite de la
console) tant que `configure` n'a pas été lancé : lancez-le avec votre fichier de réponses, `/root/fluid-ng.conf` (ou
l'ancien `/root/zcs-ng.conf`, que l'installeur lit encore quand il est seul) :

```sh
./fluid-ng-installer configure
./fluid-ng-installer status
```

Sur le serveur d'essai, cela a pris 160 secondes, rien n'a été coupé, le pare-feu est resté actif pendant tout le passage,
et `status` était vert ensuite. Avec le même fichier de réponses qu'avant, le service ne s'arrête pas (`configure` ne redémarre le service de messagerie que si un réglage change). Le reste des mises à jour : [la référence](installeur.md),
« Mise à jour d'une installation ».

## Mise à jour d'une installation

On passe à la GA suivante par **`full-upgrade`** : une seule commande, de la lecture du serveur aux contrôles d'après.
Elle laisse l'accès fermé ; `reopen`, lancé à part après les essais, ouvre à tous.

```sh
# 0. d'abord l'arbre fluid-ng de la GA visée sur le serveur : l'installeur lancé est le sien
# 1. ARCHIVE et ARCHIVE_SHA256 de la nouvelle GA, et la ligne FIREWALL, dans le fichier de réponses
# 2. instantané de la machine, VM allumée avec sa mémoire (ou éteinte : la rallumer, attendre que Zimbra réponde)
# 3. au terminal, en root :
installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf      # lit tout, demande « oui », puis va au bilan
# 4. essais depuis ADMIN_NETWORKS, puis décision : point de non-retour
installeur/fluid-ng-installer reopen /root/fluid-ng.conf            # ouvre à tous
```

- **La ligne `FIREWALL`.** Un fichier de réponses d'une GA d'avant la 112 peut ne pas la porter ; elle n'a plus de
  valeur par défaut (« La ligne `FIREWALL`, sans valeur par défaut »). Au terminal, `full-upgrade` la demande ; sans
  terminal, le fichier est refusé. Elle se met donc avant la fenêtre.
- **L'ALERT lue.** Si `full-upgrade` s'arrête au pas 1 sur une ALERT que le pas 0 n'avait pas dite, l'accès est fermé
  et Zimbra arrêté. On la lit, puis `full-upgrade --lu` continue, ou `reopen` abandonne (« Une seule commande :
  `full-upgrade` »).
- **Universe.** Depuis la GA 112, `fluid-ng-office-ds` demande ses polices par `Depends` : l'archive `universe` d'Ubuntu,
  ou un miroir, doit être joignable avec ce module (Carlito et Caladea en 22.04, les trois en 24.04). Sans elle, apt
  refuse de poser le module au lieu de s'en passer en silence.

Les commandes que `full-upgrade` enchaîne existent chacune à part : « Annexe : `check`, `prepare-upgrade` et `upgrade`,
une par une », à la fin de ce chapitre. Entre les deux, ce chapitre dit ce que fait la mise à jour, par l'une ou par
l'autre voie. Ce qui y est dit d'`install.sh`, de `zmsetup.pl` et de `zmupgrade.pm` est établi à la lecture de notre
zm-build (GA.4).

### Un serveur seul

L'installeur et sa mise à jour, `full-upgrade` compris, sont écrits pour un serveur seul : un Zimbra dont l'annuaire
ne compte qu'un serveur (`zmprov -l gas`). Sur un serveur d'une installation à plusieurs serveurs, ils agiraient
comme si la machine portait tous les rôles. La fermeture de la mise à jour la couperait des autres : elle ferme les
ports internes de Zimbra à tout ce qui n'est ni la boucle locale ni `ADMIN_NETWORKS`, quel que soit `FIREWALL`.
`FIREWALL=oui` les fermerait ensuite au réseau pour de bon. `status` sonde la page de connexion sur la machine même,
`configure` pose le proxy, le webmail et les modules, et rien ne règle l'ordre des serveurs (le maître LDAP d'abord).

D'où le refus, avant tout changement, dès que l'annuaire compte plus d'un serveur : par `check`, donc par `install`,
`prepare-upgrade` et le premier pas de `full-upgrade`, et par `configure`. « installation à plusieurs serveurs (2 dans
l'annuaire : …) : l'installeur ne prend qu'un serveur seul, en installation comme en mise à jour ». Seules comptent
les lignes en forme de nom d'hôte : une ligne qu'écrirait un profil de l'utilisateur zimbra n'est pas un serveur. Une
entrée de serveur restée dans l'annuaire après le retrait d'une machine compte aussi : le refus donne les noms. Un nom
qui porte un « _ », ce qu'un nom d'hôte n'a pas, n'est pas compté. Une
liste illisible (slapd arrêté, `zmprov` refusé) est dite par `check` et par `configure`, qui continuent ;
`prepare-upgrade`, donc `full-upgrade`, la refuse avant de rien fermer. Une installation à plusieurs serveurs se met à
jour hors de cet installeur ; la prendre en charge est un chantier à part.

### Trois chemins

| Passage | Par quoi | Pourquoi |
|---|---|---|
| Correctif dans une même GA (une révision `+zcsng<n>` de quelques paquets) | apt, depuis notre dépôt ([maintenance.md](maintenance.md), « Trois circuits ») | ni schéma, ni zmsetup : `install.sh` n'apporterait rien, et il purgerait tout (voir plus bas) |
| GA suivante (GA.3 vers GA.4) | `fluid-ng-installer full-upgrade`, puis `reopen` (en annexe : `prepare-upgrade`, `upgrade`, `reopen`) | `install.sh` de la nouvelle archive, puis `zmsetup` en mise à jour, comme l'amont |
| GA suivante qui ne change que nos services séparés (webmail, console, EAS, passerelle, correcteur d'orthographe) | `fluid-ng-installer full-upgrade` seul : son pas 0 prend la route services (« La route services », plus bas) | ni arrêt de Zimbra, ni fermeture, ni instantané : apt monte ces paquets, le webmail, la console, EAS, la passerelle et le correcteur redémarrent, leur santé est jugée, et les paquets d'avant reviennent si elle ne revient pas |
| GA suivante qui change la version majeure de MariaDB (GA.10 vers v1 : 10.1 vers 11.4) | les mêmes : `full-upgrade` joue les parties `before` et `after` de [migration-mariadb-11.4.md](migration-mariadb-11.4.md) ; par l'annexe, on les joue à la main, entre l'instantané et `upgrade`, puis avant `reopen` | `upgrade` refuse le saut sans la marque de `before` : un arrêt lent de la 10.1 et sa copie froide vérifiée |
| zcsplus vers Fluid-NG | les mêmes, qui reconnaissent zcsplus et suivent sa route ([migration-zcsplus.md](migration-zcsplus.md), § 6) | Network vers FOSS : ses paquets retirés avant `install.sh`, avec notre `zimbra-onlyoffice`, RabbitMQ et Erlang, `fluid-ng-2fa` juste après, puis ce qu'ils laissent (client par défaut, zimlets, `lib/ext`) ; les choix |

`upgrade` refuse les autres cas : même numéro de GA, version plus basse, installation Network (`zmbackupquery`), ou
paquets Network hors de la route de zcsplus (`zimbra-network-*`, `zcsplus-*`, `nalp*`). `check` refuse avant eux une
installation à plusieurs serveurs (« Un serveur seul »).

`full-upgrade` refuse aussi une archive d'une GA plus neuve que l'installeur qui la lit, **dès le terminal**, avant le choix de
la route (la route services la voit aussi) et avant la question du nom de l'instantané : l'archive ne porte pas
l'installeur, il vient de l'arbre du serveur, et un arbre trop vieux envoyé à une archive neuve s'arrêtait tard (pas 1)
au lieu de ne rien changer. Le numéro de la GA est lu dans le nom de `ARCHIVE` (`zcs-10.1.21_GA_<n>.…`, comme les kits
le nomment) ; un nom qui ne le dit pas passe, et `upgrade_checks` lit alors le `zimbra-core` de l'archive (même garde, au
pas 1). Le message dit la GA de l'archive et la dernière que l'installeur connaît : il faut alors prendre l'arbre de
l'installeur de la GA visée (celui de son kit). Le plus récent numéro connu est une constante de
`archive_newer_than_installer`, relevée à chaque GA avec le numéro de l'archive du kit (la construction du kit vérifie
qu'ils s'accordent (égaux pour le kit 24.04 ; à partir de la prochaine archive Zimbra reconstruite, celui de 22.04 est un en dessous) ; la constante est dans la fonction : la génération de `configure` ne bouge pas avec elle).

### Une seule commande : `full-upgrade`

C'est la façon de mettre à jour. Elle est essayée sur bouchons (« Essais », `full-upgrade-essai.sh`), puis sur des VM
d'essai en 22.04 : GA 107 vers 110 et vers 111, et zcsplus vers GA 111 sur la copie d'un serveur. Le 2026-11-25, elle a
mis à jour un serveur en service (un serveur seul), de zcsplus à la GA 111, jusqu'à `reopen` : 1 min 0 s pour le pas 2
(`before`), 22 min 10 s pour le pas 3 (`upgrade`), 2 min 28 s pour le pas 4 (`after`). Ces durées sont celles de ce
serveur ; les vôtres dépendent de la taille des bases et du réseau. Les commandes qu'elle enchaîne restent, en annexe,
et le rôle Ansible garde ses trois étapes.

```sh
sudo installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf   # tout, sauf rouvrir
sudo installeur/fluid-ng-installer reopen /root/fluid-ng.conf         # à part, après les essais : point de non-retour
```

**Deux routes.** Hors d'une fenêtre, le pas 0 choisit d'abord la route. Quand la GA ne change que nos services
séparés, c'est la route services (« La route services », plus bas) : elle les monte sans arrêter Zimbra, sans fermeture
ni instantané, et `reopen` n'a pas lieu d'être. Sinon, c'est la route complète, décrite ici ; sa première ligne dit
pourquoi (« route complète : l'archive change … »). Pour choisir, le pas 0 peut relire les listes d'apt
(`apt-get update`) et clore la trace d'un lancement coupé de la route services ; il ne change rien d'autre.

Avant de lancer : l'archive, l'arbre Fluid-NG de la GA visée et le fichier de réponses sont sur le serveur, et
l'instantané est pris, VM allumée avec sa mémoire (ou éteinte). La commande trouve `outils/mariadb/migration-11.4.sh` à côté d'elle, dans l'arbre.
L'instantané est le retour de cette route : y revenir perd tout ce que les comptes ont fait entre lui et la fermeture
(courrier reçu et envoyé, agenda, réglages, mots de passe). Les messages des commandes disent « l'instantané pris après
prepare-upgrade » ; `full-upgrade` dit, juste après, que sur cette route c'est celui qu'on lui a nommé. Avec
`ROLE=office`, elle refuse : `upgrade` suffit sur cette machine.

| pas | ce qu'elle lance | s'arrête si |
|---|---|---|
| 0, lectures, rien n'est changé | `check` ; `migration-11.4.sh check` si le zimbra-mariadb installé est en 10 ; l'arbre est là ; l'empreinte de l'archive | un code non nul |
| 0b, route zcsplus | sur un zcsplus, `ZCSPLUS_ADDONS` et `ORPHAN_ZIMLETS` doivent être au fichier de réponses : aucune question n'est posée | l'une des deux manque |
| 0c, confirmation | redit les ALERT du pas 0, demande le nom de l'instantané, attend « oui » au terminal | autre chose que « oui » ; pas de terminal |
| 1 | `prepare-upgrade` | un code non nul ; une ALERT absente du pas 0 |
| 2, si MariaDB change de version majeure | `migration-11.4.sh before` | un code non nul, ou un `before.fin` sans « ok » ; une ALERT absente du pas 0 |
| 3 | `upgrade` | un code non nul |
| 4, si MariaDB change de version majeure | `migration-11.4.sh after` | un code non nul, ou un `after.fin` sans « ok » |
| 5 | le bilan | — |

- **Chaque pas est la commande d'aujourd'hui**, avec ses refus et ses états. Le saut de MariaDB n'est connu qu'après
  `prepare-upgrade`, qui l'écrit dans `etat` (MDB) : les pas 2 et 4 se décident sur lui. `full-upgrade` n'écrit rien
  dans `etat`.
- **Les ALERT.** Avant `install.sh`, dernier point où `reopen` rend tout, une ALERT des pas 1 ou 2 qui n'était pas,
  mot pour mot, au pas 0 arrête : elle n'a jamais été lue. Après lecture, `full-upgrade --lu <réponses>` continue.
  Après `install.sh`, aucune n'arrête : ce qui doit arrêter y est déjà une erreur.
- **`MDB_WORK`** : `full-upgrade` lit la migration dans son répertoire par défaut, `/var/tmp/migration-mariadb-11.4`.
  Avec un autre, elle refuse : on prend l'annexe.

**L'arrêt et la reprise : relancer la même commande.** L'arrêt redit le dernier message de la commande arrêtée, tel
quel (sa sortie entière est dans `pas-<n>.log`), puis la reprise à taper.

| arrêt | ce qui est lu | la reprise |
|---|---|---|
| pas 0, 0b ou 0c | rien de fermé | corriger, relancer |
| pas 1, avant la fermeture | `etat` vide | le dernier message de `prepare-upgrade` dit ce qu'il a pu changer (source apt, pin, minuteries) ; corriger, relancer |
| pas 1, fermeture posée | `preparing` | l'accès est fermé ; `reopen` abandonne et rouvre |
| pas 2 | `prepared`, MDB, `migration-11.4.sh status` et `before.fin` | trois cas, ci-dessous |
| pas 3, reprenable | `waiting-install`, `failed-removal`, `failed-check`, `failed-packages`, `failed-configure`, `failed-2fa` | corriger, relancer : reprise au pas 3 |
| pas 3, non reprenable | `failed-install`, `in-progress` (arrêt brutal) | revenir à l'instantané nommé, rien d'autre |
| pas 4 | `done` | ne pas rouvrir ; l'instantané, ou corriger et relancer, qui rejoue `after` |
| après le pas 4 | `done`, `after` fini | la relance redonne le bilan, sans question |
| redémarrage de la machine | celui d'avant | rien ne repart seul ; la relance dit l'état et le pas suivant |
| après `reopen` | `etat` vide | nouveau passage, l'instantané redemandé ; même GA : `prepare-upgrade` refuse, et la relance le redit |

Un défaut de l'installeur lui-même : depuis `failed-check`, `failed-packages`, `failed-configure` ou `failed-2fa`, `install.sh` a
tourné et n'est pas rejoué ; une archive corrigée est donc prise pour finir, de la même version de Zimbra, de la même GA ou d'une suivante,
pour le même système.

Au pas 2, `before` refuse s'il trouve la marque, la copie froide, `my.cnf.pre-mariadb-11.4` ou un MariaDB en marche.
À la relance :
- `before.fin` commence par « ok » et la marque vaut : `before` n'est pas rejoué ;
- aucun des quatre n'est là : `before` s'est arrêté à ses contrôles, il est rejoué ;
- tout autre cas : rien n'est fait seul. La commande dit, dans l'ordre, `migration-11.4.sh abandon`, puis
  `migration-11.4.sh cleanup --force`, qui efface aussi les journaux et les `.fin` de la migration, puis la relance.

Après le pas 4, `migration-11.4.sh cleanup` efface `after.fin` : une relance faite ensuite pour le bilan rejoue
`after`, qui s'arrête (« pas de relevés de before »). Le bilan se relit alors dans le `sortie.log` du lancement qui
l'a donné.

Le nom de l'instantané, donné au pas 0c, est gardé par une relance tant que `etat` nomme le même passage ; sinon, il
est redemandé.

**Les unités des lancements arrêtés.** Un lancement arrêté, l'arrêt voulu du pas 1 compris, laisse son unité
« failed » dans systemd. Sans rien de plus, les contrôles d'après la mise à jour (serveur.py I4) la compteraient comme
une unité en échec depuis la mise à jour. Une relance fait donc `systemctl reset-failed` sur l'unité de chaque
lancement précédent qui a écrit un code non nul et que systemd garde « failed » : après son « oui », ou sans question
quand il ne reste que le bilan (pas 5), pour qu'un arrêt suivi d'une relance du seul bilan ne compte pas non plus. Elle
le dit, et les fichiers de ces lancements restent (`rc`, `arret`, `sortie.log`), comme leur journal. Une unité sans
code (tuée, refusée au verrou) n'est pas touchée. Si `reset-failed` est refusé, c'est une ALERT, redite au bilan.

À une relance au pas 3, la ligne « Ensuite » du pas 0c dit ce que fera `upgrade` selon l'état : après
`waiting-install`, l'attente d'`install.sh` puis son jugement ; après `failed-removal`, le retrait rejoué puis
`install.sh` ; après les quatre autres, une reprise où `install.sh` n'est pas rejoué.

**Tourner seule sur le serveur.** Les pas 0 à 0c tournent au terminal. Après « oui », la commande se relance dans une
unité systemd transitoire, `fluid-ng-full-upgrade-<AAAAMMJJ-HHMMSS>` : `--service-type=exec`, `KillMode=process`
(`waiting-install` laisse `install.sh` tourner après son pas), entrée fermée, PATH, LANG et HOME fixés.
- L'unité tient le verrou de l'installeur du pas 1 au pas 4. Les commandes qu'elle lance passent
  (FLUIDNG_INSTALLER_VERROU=1) ; un `configure` à côté est refusé.
- Au pas 3, `upgrade` reçoit aussi FLUIDNG_INSTALLER_ROUTE=full-upgrade, qu'il retire de l'environnement dès sa
  lecture : ses messages d'échec nomment alors la relance de `full-upgrade`, la seule à taper sur cette route.
- Elle relit l'état avant de commencer, et s'arrête s'il a changé depuis le terminal.
- Le terminal ne fait plus que suivre : Ctrl-C, une coupure ssh ou un terminal fermé n'arrêtent que le suivi.
  `full-upgrade --suivre <réponses>` le reprend ; sans unité en cours, il affiche la sortie du dernier lancement.
- Un second `full-upgrade` pendant qu'un premier tourne est refusé, et renvoie à `--suivre`.
- On n'arrête pas l'unité : avec `KillMode=process`, `systemctl stop` ne tue que son premier shell. Le passage
  continue sous le verrou, et `--suivre` dit pourtant « aucun full-upgrade en cours ».
- La sortie de chaque pas va dans son fichier, que l'unité suit jusqu'à la fin de la commande, et non dans un tube :
  un démon que le pas démarre (mailboxd, que `configure` redémarre) garderait le tube ouvert, et le pas ne finirait
  pas.

**La sortie**, `/root/fluid-ng-installer/full-upgrade/<AAAAMMJJ-HHMMSS>/` (0700), un répertoire par lancement. Sa
première ligne nomme le lancement précédent et le passage. Il contient :
- `sortie.log` (0600) : tout ce que le terminal a vu, puis la sortie de l'unité. Rien ne va au journal de systemd ;
- `pas-<n>.log` : la sortie de chaque pas (`pas-0-check.log` et `pas-0-migration.log` au pas 0) ;
- `instantane`, `unite`, `depart`, `passage` (le répertoire du passage de `prepare-upgrade`), `durees`, `rc` (le code
  de l'unité), `arret` (l'arrêt dit), et les ALERT : `alertes-pas0`, `alertes-lues`, `alertes-nouvelles`.

**sudo.** Un seul, au début, au terminal ; ensuite tout tourne en root, et rien ne redemande le mot de passe. sudo
vidant l'environnement, la commande fixe PATH, LANG et HOME. Hors root, elle le dit en une phrase. Par ssh, il faut
`ssh -t` ; sans terminal (Ansible, cron), le pas 0c refuse : ce chemin prend l'annexe.

**Le bilan (pas 5)**, dans l'ordre :
1. les ALERT de tête : accès OUVERT, second facteur non imposé, erreur SQL dans mailbox.log ;
2. la durée de chaque pas ;
3. les autres ALERT des pas ;
4. ce que dit `status`, ligne du pare-feu comprise (« Les trois valeurs de `FIREWALL` ») ;
5. l'instantané qui compte ;
6. les deux chemins, la sortie et le passage ;
7. la ligne `reopen` à taper, avec l'heure de la fermeture.

**Les ALERT à attendre au bilan, quand MariaDB change de version majeure.** `after` compare ses relevés à ceux de
`before`, et Zimbra a tourné entre les deux : trois ALERT disent les lignes qui diffèrent, `tables`, `boites` et
`empreintes` ([migration-mariadb-11.4.md](migration-mariadb-11.4.md), « ALERT, à lire »). La copie et le serveur du
2026-11-25 en ont eu 3, 1 et 4 ; sur la copie, elles venaient de la file du courrier, relancée et livrée en local dans
une seule boîte. Elles n'arrêtent rien : on les lit avant `reopen`. À la GA 111, une quatrième, « unités en échec depuis
la mise à jour », nommait l'unité du lancement arrêté au pas 1 ; depuis la GA 112, la relance l'oublie, et ce qui reste
sous cette ALERT est à regarder.

### La montée du système (Ubuntu 22.04 vers 24.04)

La GA de Fluid-NG se pose pour une série d'Ubuntu (zimbra-core `…UBUNTU22.64…` ou `…UBUNTU24.64…`). Changer de série, par
`do-release-upgrade`, est un geste du système, pas de l'installeur ; l'installeur le prépare et le suit.

**Pourquoi tenir nos paquets.** Essayé sur la copie d'un serveur en service passée en GA 134 : sans rien tenir,
`do-release-upgrade` propose de retirer la pile Zimbra (zimbra-core, ldap, mta, proxy, store…) et les modules, avec les
bibliothèques jammy qu'ils déclarent (libssl3, libcurl4… que 24.04 renomme en `…t64`). Avec tous nos paquets tenus
(`apt-mark hold`), le calcul passe : aucun des nôtres n'est retiré, la montée dure une dizaine de minutes, et **Zimbra tel qu'il
est tourne sur 24.04** (tous ses services, les modules, aucune bibliothèque manquante sur les programmes de Zimbra), jusqu'à ce
que la GA pour 24.04 soit posée.

1. **`fluid-ng-installer prepare-release-upgrade <réponses>`** : vérifie que le serveur est sur la série de son système (zimbra-core
   posé en UBUNTU22, système en 22.04), que la série suivante est prise en charge (`SERIES_STEPS`, aujourd'hui 22 vers 24) et
   qu'il y a au moins 3 Go libres sous `/` (la montée en a pris environ 2) ; tient tous les zimbra-*, fluid-ng-* et zcs-ng-* (l'ancien nom)
   posés ; garde leur liste dans l'état (`montee-systeme`, clé `TENUS`) ; dit les deux gestes suivants. Un paquet déjà tenu par
   ailleurs reste tenu, et il est dit. Rien d'autre ne change : ni Zimbra, ni les sources d'apt.
   Elle se lance **depuis le dossier de la nouvelle version pour la série suivante** (téléchargé et extrait d'abord), avec
   le même fichier de réponses. Elle refuse, avant tout changement, si l'archive Zimbra de ce dossier n'est pas pour la
   série suivante avec un numéro plus haut que celle installée : sans cela rien ne pourrait être posé une fois Ubuntu
   monté, Zimbra arrêté. Les installeurs des GA 158 et antérieures ne font pas ce contrôle.
2. **À la main**, Zimbra arrêtée : `zmcontrol stop`, `systemctl stop zimbra`, puis `do-release-upgrade` (garder les fichiers de
   configuration locaux ; refuser le retrait des paquets obsolètes), puis le redémarrage qu'il demande. L'installeur ne s'en mêle
   pas. `do-release-upgrade` récrit `sources.list` et coupe les sources tierces, la nôtre comprise : `prepare-upgrade` la reprend
   (`apt_repository`) avant ses simulations.
3. **`full-upgrade` avec un kit pour la série du système dont l'archive a un numéro plus haut que celle installée.** À partir de
   la prochaine archive Zimbra reconstruite, celle de 24.04 est numérotée un au-dessus de celle de 22.04, donc la GA
   installée elle-même convient ; avec l'archive de la 158 ou une plus ancienne (une GA suivante qui la garde comprise), les
   deux ont le même numéro et il faut une GA à archive neuve. Une archive de même numéro reste
   refusée : `install.sh` ne fait la mise à jour sur place que si le numéro de build change, sinon il purge zimbra-* et les
   modules. Au contrôle, les tenues de `prepare-release-upgrade` sont dites et acceptées ; `prepare-upgrade`
   les lève après ses vérifications et avant ses simulations d'apt (elles les arrêteraient), et elles seules : la tenue d'un
   autre sur un paquet que la mise à jour change est refusée, comme sur toute mise à jour ; sur un autre, elle est dite et
   laissée. Ce levage n'est pas défait si une vérification suivante refuse : le pin de la GA tient alors encore les paquets de la
   GA installée à leur version, et `prepare-upgrade` se relance après la correction.

**Si la montée est abandonnée** après le premier pas (`do-release-upgrade` refusé ou jamais lancé), les tenues restent : un
`full-upgrade` suivant les verrait. On les lève avec `apt-mark unhold $(sed -n 's/^TENUS=//p' <fichier montee-systeme de l'état>)`,
ou en relançant `full-upgrade` d'une GA à numéro neuf, qui le fait lui-même.

Entre 2 et 3, le serveur sert le courrier avec la pile de 22.04 sur 24.04 ; l'accès n'est fermé qu'à la pose de 3.

### La route services

Quand une GA ne change que nos services séparés, `full-upgrade` les met à jour sans arrêter Zimbra : ni fenêtre, ni
fermeture, ni instantané. Seuls ces paquets montent. Ces services redémarrent, avec ceux de la liste dont l'install les
suit dans l'ordre de `configure` (« Le rejeu des installs », plus bas). Leur santé est ensuite jugée ; si elle ne
revient pas, tous les services changés reprennent leur version d'avant. Le pas 0 le décide seul, par des lectures, et la commande est
la même :

```sh
sudo installeur/fluid-ng-installer full-upgrade /root/fluid-ng.conf
```

**Les services** (`SERVICES`, liste fermée de l'installeur) : `fluid-ng-front` (le webmail), `fluid-ng-admin` (la
console), `fluid-ng-eas`, `fluid-ng-gateway` et `fluid-ng-spell` (le correcteur d'orthographe de Classic). Ce que charge
mailboxd (`fluid-ng-2fa`, `fluid-ng-office`) n'y est pas, ni `fluid-ng-convert` ou `fluid-ng-office-ds` : ils restent sur
la route complète. Un module n'entre dans la liste que par un lot à lui. Le correcteur y est entré avec le n° 385 : il n'a
pas d'état à copier (S1 n'arrête rien pour lui), son paquet rejoue lui-même son install à une mise à jour, et aucune
mise à jour de lui n'exige l'arrêt de Zimbra. Il n'a pas de route nginx (il écoute sur la boucle locale) : **son test est
son fichier de réglages**, `/etc/fluid-ng-spell/fluid-ng-spell.conf`, celui que lit son postinst, de sorte qu'un
correcteur coupé par `remove` fait refuser la route (comme les autres services, condition 8) : il n'est ni monté ni rejoué.

**Le paquet vide de transition.** Un serveur passé aux noms Fluid-NG garde, à côté de chaque service, le paquet vide
de l'ancien nom (`zcs-ng-front` à côté de `fluid-ng-front`), qui dépend exactement de la version du neuf
(`Pre-Depends`). Les noms de la liste ci-dessus sont ceux d'avant le renommage ; sous les noms `fluid-ng`, ce sont les
services `fluid-ng-front`, `-admin`, `-eas`, `-gateway` et `-spell`. Le vide d'un service monte avec lui et revient avec lui en S4
(apt ne peut pas monter ni descendre l'un sans l'autre) : il entre dans le plan, pour ses versions et son .deb d'avant,
et dans la simulation sans compter « en plus ». Son .deb d'avant est reconnu comme celui d'un service (condition 9). Il n'a
ni route, ni état, ni unité, ni santé : la condition 8 ne le juge pas, S3 et S4 non plus, et ni S1 ni S4 ne copient ni ne
remettent d'état pour lui. Un vide en retard sans son
service dans le plan reste « en retard hors des services » : route complète.

**Le choix, au pas 0.** Il n'a lieu que hors d'une fenêtre (`etat` vide). Une fenêtre ouverte reprend la route
complète là où elle en était, comme avant. La première condition qui manque décide :

| | condition | sinon |
|---|---|---|
| 1 | l'accès n'est pas fermé | route complète |
| 2 | pas de lancement coupé de cette route : pas de trace `services-en-cours`, ou une trace que la clôture (plus bas) vient de fermer | refus, avec le retour à la main ; route complète si l'archive change quelque chose (condition 3), qui dit la trace |
| 3 | l'archive ne change rien : ARCHIVE vérifiée par ARCHIVE_SHA256, et chaque paquet de l'archive que dpkg connaît installé à la version de l'archive, `zimbra-core` compris. Ses paquets sont extraits sous `/var/tmp`, où il faut deux fois sa taille | elle change quelque chose : route complète. Absente ou d'une autre empreinte : route complète, dont le pas 0 refuse aussitôt, comme avant. Pas la place sous `/var/tmp`, ou tar en échec : refus, qui dit le geste ; la route complète irait jusqu'au nom d'un instantané, puis refuserait « même GA » |
| 4 | `configure` ne poserait rien de neuf : `configure-gen` (plus bas) donne la génération de cet installeur et les mêmes réponses | refus : `configure`, puis `full-upgrade` |
| 5 | `apt-get update` passe | refus |
| 6 | de nos paquets en retard sur notre dépôt, tous dans SERVICES, et aucun paquet à aligner sur le dépôt | aucun en retard : « rien à mettre à jour », code 0 ; d'autres en retard : route complète |
| 7 | la simulation `apt-get -s install --no-install-recommends --only-upgrade <ces paquets>` passe, et ne fait que les monter : aucun `Remv`, aucun paquet en plus, aucune descente | simulation en échec : refus ; autre chose que ces montées : route complète |
| 8 | chaque service changé est en place et sain : sa route dans `/etc/fluid-ng/nginx.d/` (pour le correcteur, son fichier de réglages), et `<module>-config status` à 0 ; de même pour chaque service dont la route rejouera l'install (« Le rejeu des installs ») | refus : `status` dit le défaut, `install` le répare |
| 9 | le paquet d'avant est là, et c'est lui : le .deb de la version installée, une seule fois dans le cache d'apt, reconnu (plus bas) | refus : le reprendre de la publication de la GA installée, dans le cache d'apt |
| 10 | la place, sous `/root/fluid-ng-installer/full-upgrade/`, pour les .deb d'avant et l'état d'avant | refus |

La ligne du pas 0 dit la route et sa raison : « route services : seuls des services changent (…) ; Zimbra ne s'arrête
pas », ou « route complète : … ». Un refus dit « ERREUR : route services refusée : <la raison> ; <ce qu'il faut
faire>. Rien n'a été changé », avec la clôture d'une trace en plus si elle a eu lieu. Sur une même archive, la route
complète refuse aussi (« même GA ») : les refus disent donc le geste qui rend la route services possible. Une GA qui
garde l'archive et change autre chose que des services n'a pas de route par l'installeur, comme avant ; sa fiche doit
le dire.

Un service dont le paquet est installé, mais qui n'est pas dans `MODULES`, n'a pas de route : la condition 8 refuse,
et la clôture d'une trace le juge aussi. Le geste que donne le refus, `install`, le remettrait en service. S'il doit
rester coupé, retirer son paquet ; sinon, le remettre dans `MODULES`, puis `configure`.

**Le .deb d'avant reconnu** (condition 9), contre ce que dpkg a installé :
- Package, Version et Architecture ;
- chaque membre de contrôle (md5sums, conffiles, preinst, postinst, prerm, postrm), octet pour octet, contre
  `/var/lib/dpkg/info/<paquet>.<membre>`, et aucun d'un seul côté ;
- le contenu du .deb contre son md5sums ;
- ses conffiles contre les sommes que dpkg garde (`dpkg-query -W -f='${Conffiles}'`) ;
- la liste de ses fichiers contre `/var/lib/dpkg/info/<paquet>.list`, dans les deux sens, répertoires à part.

apt-get garde dans son cache les paquets qu'il télécharge ; seul `apt` les efface.

**La confirmation (pas 0c)** donne « paquet : installé → nouveau » pour chaque service, puis : « Zimbra n'est pas
arrêté, l'accès n'est pas fermé, aucun instantané n'est demandé ; chaque service changé redémarre seul, puis l'install
de <les services rejoués> est rejouée dans l'ordre de configure, ce qui les redémarre ; si leur santé ne revient pas,
tous les services changés reprennent leur version d'avant ». Sans service à rejouer, la phrase reste celle d'avant :
« chaque service changé redémarre seul ; si sa santé ne revient pas, tous reprennent leur version d'avant ». Quand EAS ou la passerelle changent, elle ajoute ce qu'un retour
perd (plus bas). Elle attend « oui » au terminal ; aucun nom d'instantané n'est demandé. Sans terminal, elle refuse,
comme la route complète.

**Les pas S1 à S5** tournent dans la même unité transitoire que la route complète, sous le même verrou, `--suivre`
compris. Avant S1, l'unité relit : une fenêtre ouverte, une trace apparue ou des versions changées depuis le terminal
l'arrêtent, sans rien changer. Rien n'est écrit dans `etat` : la route finie, `install` et `configure` ne sont pas
bloqués.

| pas | ce qu'il fait | s'il échoue |
|---|---|---|
| S1 | écrit la trace `/root/fluid-ng-installer/services-en-cours` (« DIR=<lancement> ») ; copie les .deb d'avant dans `paquets-avant/` et revérifie leur somme contre celle du pas 0 ; pour EAS et la passerelle, arrête ce qui tourne de leur service et de leurs sockets (noté dans `arretes`), pour qu'aucune connexion ne relance le service, et copie leur état (`/var/lib/fluid-ng-eas`, `/var/lib/fluid-ng-gateway`) dans `etat-avant/` par `cp -a`, sans le lire ni le dire | arrêt : unités relancées, copies et trace effacées, rien de monté, code 1 |
| S2 | un seul `apt-get install --no-install-recommends --only-upgrade` des services changés, sans question, avec `NEEDRESTART_SUSPEND=1` (needrestart ne relance rien d'autre), et jusqu'à 10 min d'attente du verrou de dpkg (`DPkg::Lock::Timeout=600`), qu'un unattended-upgrades parti entre-temps peut tenir ; leur postinst rejoue `<module>-config install`, dans l'ordre de dpkg ; puis les unités de `arretes` sont relancées ; puis, chaque paquet à sa nouvelle version, l'install des services est rejouée dans l'ordre de `configure` (« Le rejeu des installs ») | apt en erreur, un paquet pas à sa nouvelle version, ou un install rejoué en échec : S4 |
| S3 | la santé : `<module>-config status` à 0 pour chaque service changé et chaque service rejoué, jusqu'à 60 s. Le code d'apt ne suffit pas : un postinst avale l'échec de son `install` | S4 |
| S4 | le retour de **tous** les services changés, sains ou non : pour EAS et la passerelle, toutes leurs unités arrêtées et leur état remis depuis `etat-avant/` ; un seul `apt-get install --allow-downgrades` des .deb d'avant, avec la même attente du verrou ; les unités de `arretes` relancées ; les versions d'avant revenues, l'install des services rejouée comme en S2 ; versions et santé rejugées, pour les services changés et rejoués | ALERT de tête « retour manqué » |
| S5 | le bilan : pour chaque service, les versions d'avant, visée et installée ; les durées ; le retour. Puis les copies d'avant effacées et la trace close, sauf après un retour manqué | — |

Le code de l'unité vaut 0 si S3 passe, 1 sinon : retour fait, retour manqué, ou arrêt en S1. Le pin de la GA ne tient
que l'archive : rien n'y est à refaire.

**Le rejeu des installs.** Une fois les paquets posés, en S2 comme en S4, l'état des modules doit être celui que
donne `configure`, dans son ordre. dpkg configure les paquets d'un même `apt-get` dans son ordre à lui, et chaque
postinst rejoue l'install de son module pendant que les unités arrêtées en S1 le sont encore. Or l'install du webmail
ne prend la socket de la passerelle que si elle est ouverte à ce moment (`FRONT_PASSERELLE=auto`). Monter le webmail et
la passerelle ensemble laissait donc le webmail sans la passerelle : son status disait `passerelle=a_rejouer`, S3
échouait, et S4, qui refait le même ordre, finissait en retour manqué (GA 118, répétition A). `configure` n'a pas ce
défaut, puisqu'il installe la passerelle avant le webmail.

La route rejoue donc `<module>-config install`, comme `configure` le joue (umask 022, sans argument), pour chaque
service :
- de SERVICES ;
- que `configure` installe (`MODULES`), dans l'ordre de `configure` : la console, la passerelle, puis le reste dans
  l'ordre de `MODULES` (le webmail d'abord avec OFFICE) ;
- à partir du premier service du plan dans cet ordre ;
- avec sa route, comme son postinst : un module coupé par `remove` ne revient pas.

Les services d'avant, dans cet ordre, ne lisent rien qui ait changé. Chaque sortie va dans `services.log` du lancement,
et une ligne dit les services rejoués. Le rejeu coûte un redémarrage de plus, y compris pour un service non changé qui
suit dans l'ordre : le pas 0c le nomme. Les modules hors de SERVICES ne sont pas rejoués : la route n'en change aucun,
et un module dont l'install lirait un service de la liste entre dans la liste par un lot à lui. `fluid-ng-office`
écrit ses réglages dans `options.conf` du webmail, que l'install du webmail relit : rejouée, elle ne les défait pas.

**Ce qu'un retour perd.** L'état d'EAS et de la passerelle (état de synchro des appareils, autorisations données, clé
opaque) revient à celui de S1 : ce qu'ils ont écrit depuis est perdu. Le pas 0c le dit avant, pour chaque module du
plan qui a un état. Le bilan le dit après, pour chaque module dont l'état a été copié en S1, que ses unités aient
tourné ou non (une socket relancée après S2 a pu l'écrire). La clé n'est jamais lue, affichée ni mise au bilan,
seulement copiée.

**Un lancement coupé** entre S1 et S5 (unité tuée, machine redémarrée) laisse la trace, qui nomme son répertoire. Elle
n'est pas dans `etat`, et ne bloque ni `install` ni `configure`. Le `full-upgrade` suivant la clôt, sous le verrou,
avant de choisir la route. Le répertoire que nomme la trace doit être un lancement de `full-upgrade`
(`/root/fluid-ng-installer/full-upgrade/<AAAAMMJJ-HHMMSS>`), puisque ses copies vont être effacées ; sinon, refus : la
lire, puis l'effacer à la main. Ensuite :
1. si `dpkg --audit` ne dit rien et que chaque paquet du plan est à sa version d'avant (le lancement s'est coupé avant
   S2, ou dans S4 une fois les .deb d'avant posés, ou un retour à la main a eu lieu), les unités arrêtées en S1 sont
   relancées, puis l'install des services est rejouée dans l'ordre de `configure`, comme en S2 ; un install rejoué en
   échec rend les services pas sains ;
2. puis les services sont jugés : `dpkg --audit` vide, chaque paquet de SERVICES installé en « ii », et son status à 0,
   attendu jusqu'à 60 s comme en S3. Sains, la trace va dans le lancement coupé (`coupe-vue`), ses copies d'avant
   sont effacées, la ligne le dit, et le choix continue. Sinon, la condition 2 refuse, et donne le retour à la main sur
   ce lancement : les commandes de S4, puis `full-upgrade`, qui clôt la trace.

Sur la route complète, le pas 0 dit la trace par une ALERT : « cette route réinstalle les modules à leur version de
la GA ; l'état d'avant de ce lancement n'est pas remis ». Elle est écrite dans `pas-0-services.log`, donc dans
`alertes-pas0`, et le pas 0c la redit avec les autres ALERT du pas 0. La route ne refuse pas, puisqu'elle repose
tout. À sa fin, après le pas 4, elle clôt la trace si les services sont sains ; sinon une ALERT le dit, au bilan.

**configure-gen** (`/root/fluid-ng-installer/configure-gen`, 0600) dit ce que le dernier `configure` réussi a posé :
- `gen <n>` : la génération de `configure` dans l'installeur qui l'a lancé ;
- `reponse <CLÉ> <sha256>` : une ligne par clé du fichier de réponses, valeurs par défaut posées (`FIREWALL` peut être
  écrit dans le fichier par l'installeur : la somme du fichier ne vaudrait rien), sauf ARCHIVE et ARCHIVE_SHA256, que
  la condition 3 juge. Seules des sommes sont écrites, jamais une valeur ; un refus nomme les clés changées.

Il s'écrit après chaque `configure` réussi : les commandes `configure` et `install`, et `upgrade` après son propre
`configure`, ce qui couvre la route complète. S'il ne peut s'écrire, c'est une ALERT et non une erreur : la route
services demandera un `configure`. Un serveur dont le dernier `configure` vient d'un installeur d'avant ce fichier (la
GA 116 et avant) ne l'a pas : la première route services y demande un `configure`.

**La génération.** La table `CONFIGURE_GENS` de l'installeur a une ligne « `<gen> <somme>` » par génération ; la
dernière est la sienne. La somme (`CONFIGURE_SUM`) couvre ce qui décide ce que pose `configure` :
- tout le texte hors des fonctions, sauf la table ;
- `configure`, et chaque fonction dont le nom paraît comme mot dans le texte d'une fonction déjà prise, chaînes
  comprises, de proche en proche. C'est large exprès : un nom de trop ne coûte qu'un `configure` de plus ;
- les lignes vides et les lignes de seul commentaire sont ôtées, sauf dans un heredoc, gardé entier.

`configure-gen-essai.sh` (« Essais ») la recalcule et échoue si elle n'est pas celle de la dernière ligne : changer ce
que couvre la somme oblige à ajouter une ligne. **Une ligne neuve de `CONFIGURE_GENS` veut dire « configure
d'abord »** : la fiche de la GA qui l'ajoute le dit, puisque la route services y demandera `configure`, puis
`full-upgrade`. `configure` n'arrête pas Zimbra ; il rejoue `<module>-config install` de chaque module. La génération 1
est celle de la GA 117.

**La sortie**, dans le répertoire du lancement (le même que pour la route complète) :
- `services` : le plan du pas 0, une ligne par service (paquet, version installée, version visée, .deb d'avant, sa
  somme) ;
- `services-apt-update.log`, `services.simulation` : les lectures d'apt du pas 0 ;
- `pas-0-services.log` : l'ALERT d'une trace, sur la route complète ;
- `depart` (« services »), `unite`, `rc`, `sortie.log`, comme pour la route complète ;
- `arretes` : les unités qu'a arrêtées S1, « module unité… » par ligne ;
- `paquets-avant/` et `etat-avant/` (0700) : les copies d'avant, effacées en S5 sauf après un retour manqué ;
- `services.log` (systemctl) et `services-apt.log` (apt de S2 et S4) ;
- `coupe-vue` : la trace d'un lancement coupé, close plus tard.

**Après le bilan**, ce que la fiche de chaque GA passée par cette route reprend :
- code 0 : rien à faire ;
- code 1 avec « Retour : fait » : les services sont à leur version d'avant et sains. Ne pas relancer `full-upgrade`
  avant d'en connaître la cause : il reprendrait la même version, et referait le retour ;
- ALERT de tête « retour manqué » : Zimbra tourne, le module nommé est en défaut, et aucun instantané n'existe pour ce
  cas. `<module>-config status` dit le défaut. La trace et les copies d'avant restent : relancé, `full-upgrade` donne le
  retour à la main. `<module>-config remove` coupe ce module sans arrêter Zimbra ;
- refus de la condition 4 : le `configure` qu'il donne, puis `full-upgrade`.

### Ce que fait `install.sh` en mise à jour

- **`-s`** (logiciel seulement) installe les paquets puis s'arrête avant `zmsetup`. Nous ne l'utilisons pas : c'est
  `zmsetup` qui passe les étapes de version (`zmupgrade`), redéploie les zimlets et redémarre.
- **Détection** : `checkExistingInstall` relève les paquets installés. Avec un fichier de réponses, aucune
  question n'est posée : `UPGRADE` et `INSTALL_PACKAGES` viennent du fichier (`getInstallPackages` n'est appelé
  qu'en interactif), et la validation LDAP de `verifyUpgrade` est sautée.
- **Source apt** : `configurePackageServer`, donc `zcsngConfigureApt` de la nouvelle archive.
- **Paquets** (`installPackages`) : téléchargement de ceux du dépôt, puis `saveExistingConfig` copie dans
  `/opt/zimbra/.saveconfig` le `localconfig`, `config.save`, le keystore, `cacerts`, les clés et certificats de
  smtpd, slapd et de l'autorité. Ensuite, `removeExistingInstall` arrête Zimbra (`zmcontrol stop`), exporte LDAP
  (`zmslapcat` vers `data/ldap/ldap.bak`, et l'accesslog), retire la ligne `%zimbra` de sudoers et les webapps
  déployées. La suite dépend du numéro de GA :
  - **numéros différents** (3 contre 4 ; lus dans la version de `zimbra-core`, `10.1.21.GA.4.UBUNTU22.64+zcsng1`) :
    mise à jour sur place, `dpkg -i --auto-deconfigure` des paquets de l'archive, `apt-get install -y` des autres ;
  - **même numéro** : `apt-get purge zimbra-*`, puis réinstallation. Apt retire avec eux tout ce qui en dépend :
    `fluid-ng-2fa` et les autres modules. C'est pourquoi `upgrade` refuse une même GA.
  - Ce numéro est celui de l'archive Zimbra. Une GA de Fluid-NG peut garder l'archive de la précédente (la 110 garde
    celle de la 109) : sur une 110, le refus dit « GA 109 », avec la version de `zimbra-core` installée.
- **Après les paquets** : `restoreExistingConfig` et `restoreCerts`, puis `zmsetup.pl -c <réponses>`.
- **`zmsetup` en mise à jour** : `.install_history` lui dit qu'il ne s'agit pas d'une installation neuve.
  - Ses valeurs par défaut viennent du `localconfig` et de LDAP (`setDefaultsFromLocalConfig`, `setLdapDefaults`), et
    le fichier de réponses ne remplace que les clés qu'il porte. D'où un fichier minimal, voir plus bas.
  - `zmupgrade::upgrade("10.1.21_GA_3", "10.1.21_GA_4")` arrête Zimbra, démarre MariaDB et LDAP, lance
    `zmcertmgr createca` et `deployca -localonly`, puis `mysql_upgrade` (voir « MariaDB et `mysql_upgrade` »). Il
    passe les étapes de schéma (aucune après 10.0), puis la mise à niveau des attributs sur le maître LDAP.
  - `applyConfig` repasse chaque étape avec les valeurs en place. En FOSS, `removeNetworkComponents` retire les
    zimlets Network, dont `com_zimbra_two_factor_auth`, et rien dans `lib/ext`.
  - La configuration est écrite dans `/opt/zimbra/config.<pid>`, sans les mots de passe.
  - Avec `STARTSERVERS="yes"` viennent TLS 1.3, les options du JDK 17, `zmcontrol start`, le déploiement des zimlets
    et une relance de mailboxd. Sans ce réglage, tout cela est sauté : nous le laissons à `yes`.
  - Après lui, un service installé et inactif avant `install.sh`, actif après, est remis inactif (retiré de
    `zimbraServiceEnabled`, arrêté par le script que `zmcontrol` lui associe), d'après le relevé du serveur pris par
    `prepare-upgrade`.
- **Ce que rien ne touche** dans `install.sh`, `zmsetup` et `zmupgrade` : `/opt/zimbra/lib/ext/fluid-ng-2fa`,
  `/etc/fluid-ng`, la table `inet fluid_ng`, `/root/fluid-ng-installer`. Les paquets `fluid-ng-*` ne sont pas touchés non
  plus, hors le cas de la purge. `zmiptables -u` n'est appelé que s'il existe : la FOSS ne le livre pas.

### Ce qu'on garde

| Quoi | Comment |
|---|---|
| `localconfig`, certificats, keystore, `cacerts` | `.saveconfig`, remis par `install.sh` |
| Comptes, domaines, réglages (LDAP), base MariaDB, messages, index | aucun paquet ne les écrit ; `zmupgrade` n'a pas d'étape en 10.1 |
| Nos réglages (`zimbraMailTrustedIP`, `zimbraPublicService*`, `zimbraVersionCheckInterval`, HSTS, la page de connexion du webmail) | dans LDAP ; `configure`, rejoué après `zmsetup`, les remet s'ils ont bougé. **Pas les réglages TLS** (marque : « Les réglages TLS et leur marque »), dont les deux clés vides de `main.cf` sont remises à chaque `configure` |
| Routes des modules (`/etc/fluid-ng/nginx.d/*`) | fichiers sans paquet, dans un répertoire de `zimbra-proxy` : dpkg les laisse ; `zmsetup` régénère nginx, qui les inclut |
| Gabarits nginx | **réécrits** par le nouveau `zimbra-proxy`, comme chez l'amont : une retouche à la main se perd |
| Modules `fluid-ng-*` | paquets inchangés ; `configure` rejoue `<module>-config install` |
| Lien de `fluid-ng-2fa` | inchangé ; vérifié après le démarrage (plus bas) |
| Pare-feu | `/etc/fluid-ng/pare-feu.nft` et son unité, hors de `/opt/zimbra` |
| Réglages de l'installeur | `/root/fluid-ng-installer` et le fichier de réponses, inchangés |
| Source apt, clé, pin | réécrits par `zcsngConfigureApt` de la nouvelle archive, à l'identique si `APT_REPOSITORY` ne change pas ; avec `APT_KEY`, la clé d'essai à la place de celle de l'archive |
| Liste et pin des paquets de la GA | gardés par `prepare-upgrade` ; `upgrade` reprend la liste dans la nouvelle archive, puis `configure` réécrit le pin aux nouvelles versions |

### Déroulé

Ce que font `prepare-upgrade` et `upgrade`, que `full-upgrade` les lance ou qu'on les tape (annexe), puis `reopen`.
L'état est dans `/root/fluid-ng-installer/maj/etat`, et chaque passage a son répertoire,
`/root/fluid-ng-installer/maj/<AAAAMMJJ-HHMMSS>/` (0700).

**Verrou.** Un verrou, `/root/fluid-ng-installer/verrou`, empêche deux passages simultanés, sauf pour `check` et
`status`.
- C'est `flock -o` qui le tient, puis relance l'installeur sans le descripteur. Ce que lance un passage (install.sh,
  `zmcontrol`, et par eux slapd, mailboxd et les autres démons) n'en hérite donc pas.
- Avant, un `exec 9> verrou` le laissait passer dans les démons. Ceux-ci gardaient le verrou tant qu'ils tournaient,
  et tout passage suivant était refusé (vu sur la VM au second essai).
- Les coupures du terminal (`HUP`) sont ignorées dès la prise du verrou, par `flock` aussi : il ne doit pas mourir
  en lâchant le verrou sous un passage qui continue.

**Pendant la fenêtre**, de `prepare-upgrade` à `reopen`, `install` et `configure` refusent avant de rien toucher :
- tant que `etat` porte une étape, quelle qu'elle soit (`prepared`, `in-progress`, `failed-*`, `done`). Le message renvoie
  à `upgrade` ou à `reopen` ;
- ou quand l'accès est fermé sans état connu ;
- parce que `configure` poserait la source apt du `zimbra-core` en place par-dessus celle de la nouvelle archive, et
  ses réglages sur un Zimbra arrêté. `upgrade` rejoue `configure` lui-même ;
- `check` et `status` restent permis.

**`prepare-upgrade <réponses>`**, Zimbra en marche :

1. Les vérifications de `check`, puis :
   - apt et dpkg au repos (sinon refus, voir « Apt pendant l'installation et la mise à jour ») ;
   - l'empreinte de l'archive (`ARCHIVE_SHA256`) ;
   - la même série Ubuntu que l'hôte ;
   - FOSS 10.1 installé, dont la GA de l'archive est plus haute, avec un numéro différent ;
   - tous les services en marche ;
   - la place disque ;
   - aucun paquet `zimbra-*` installé hors de la liste de l'installeur (sinon, `INSTALL_PACKAGES` l'oublierait) ;
   - aucun paquet resté en configuration seule (« rc », retiré, pas purgé) parmi `zimbra-dnscache`, `-convertd`,
     `-archiving`, `-onlyoffice` et `-license-daemon` (`RC_PURGE_FIRST`) : la mise à jour les veut purgés avant
     `install.sh`. Le refus donne `dpkg --purge`, après un instantané. La purge joue un `postrm` qui n'a pas été lu
     ici : rien n'est promis des données du paquet. La route de zcsplus purge elle-même ceux qu'elle retire ;
   - Zextras ne doit pas être posé hors d'un paquet, par son propre installeur : un jar de `lib/ext/zextras`, ou un
     zimlet `com_zextras_*` déployé dont aucun paquet ne possède le zip (sous `zimlets` ou `zimlets-network`). apt
     n'aurait rien à retirer. Le refus dit de le retirer avant, Zimbra en marche, après un instantané, par l'outil qui
     l'a posé ; cet outil n'est pas lu ici, et rien n'est promis de ses données. Cela vaut aussi sur la route de
     zcsplus ;
   - les autres jars qu'aucun paquet ne possède, un niveau sous `lib/ext`, là où mailboxd charge ses extensions :
     une ALERT, pas un refus, pour ne pas arrêter un serveur sur un reste que personne n'a vu. Elle nomme chaque
     répertoire, avec son nombre de jars : mailboxd de la v1 les chargera. Les répertoires `fluid-ng-*` en sont exclus,
     puisque le lien `fluid-ng-2fa/zetatwofactorauth.jar`, posé par `fluid-ng-2fa-config`, n'a pas de paquet. Un
     `zm-ssdb-ephemeral-store-*.jar` de `com_zimbra_ssdb_ephemeral_store`, laissé par une version plus ancienne, est
     dit sur une ligne d'information, sans ALERT : `zimbra-core` le remplace à la mise à jour. Ce répertoire et ce nom
     seulement : tout autre jar sans paquet garde l'ALERT ;
   - un `zimbra-extension-*` installé que ni l'archive ni la route de zcsplus ne prend : une ALERT aussi. Il reste à
     sa version, et l'ALERT nomme son extension dans `lib/ext` s'il en pose une ;
   - MariaDB : le fichier d'état (`mariadb_upgrade_info`, sinon `mysql_upgrade_info`), s'il existe, porte la
     version du serveur (« MariaDB et `mysql_upgrade` »).
2. **Versions** : aucun paquet de l'archive plus bas que celui qui est installé.
3. **Double authentification** : l'état de `fluid-ng-2fa-config status` est relevé, et `upgrade` exigera le même.
   `0` veut dire attendue ; `3` (absente) avec des comptes enrôlés (`zimbraTwoFactorAuthEnabled=TRUE`) donne une
   alerte. Tout autre code est refusé.
4. **Source apt et simulation** : la source, la clé et le pin d'avant sont copiés. Les minuteries d'apt sont
   suspendues et l'on attend qu'apt soit libre. Puis `zcsngConfigureApt` de la nouvelle archive les pose, et les
   listes d'apt sont **toujours relues** (`apt-get update`), même quand la source n'a pas changé : des listes
   périmées donneraient des simulations fausses. Un échec arrête `prepare-upgrade` et le nomme : le code d'apt, une
   erreur, ou un avertissement qui laisse d'anciennes listes en usage (téléchargement ou signature en échec) ou qui
   porte sur notre adresse. La MariaDB qu'apporte la mise à jour vient ensuite de ces listes, et un changement de
   version majeure est noté (« MariaDB d'une version majeure à l'autre »). Deux simulations suivent, dans l'ordre
   d'`install.sh` :
   - **les composants** : `install.sh` (`Util/modules/packages.sh`) suit les dépendances `zimbra-*` des paquets
     qu'il met à jour, à travers les fichiers de l'archive. Celles qui n'y ont pas de fichier, les `*-components`,
     il les demande d'abord au dépôt **par leur nom**, par `apt-get install -y`. Nommé, un paquet passe à son
     candidat. Avec le pin de `APT_REPOSITORY=fluid-ng`, c'est le nôtre, même plus bas que celui qui est installé.
     `apt-get -y` s'arrête alors sur la descente, Zimbra déjà arrêté. `prepare-upgrade` fait la même demande en
     `apt-get -s`, et refuse, en nommant les paquets, si apt en descendrait un, en retirerait un ou n'en trouverait
     pas. La simulation est gardée dans `simulation-apt-composants`, dans le répertoire du passage. Un paquet du
     dépôt qui dépend d'un paquet de l'archive vient après les fichiers, comme `install.sh` le fait ;
   - **les paquets de l'archive** déjà installés, par `apt-get -s install`, avec ceux que seule l'archive porte et
     dont ils dépendent, comme `install.sh` les prend. Aucun `Remv` ni aucune descente ne doit apparaître, et un
     refus nomme les paquets. Un module dont la dépendance ne tiendrait plus serait retiré : c'est ici qu'on le
     voit, avant d'avoir rien arrêté. Un fichier de l'archive à la version même de l'installé, avec d'autres
     octets (une reconstruction des mêmes sources), n'est pas une descente : apt le classe parmi les
     `DOWNGRADED` quand l'installé a pris l'empreinte d'un dépôt qui sert les anciens octets, parce qu'il ordonne
     alors deux objets de la même version par leur place dans sa liste. `install.sh` met les fichiers de l'archive
     par `dpkg -i`, qui réinstalle un paquet à sa version. La simulation les nomme (« dont N réinstallé(s) à version
     égale (autres octets) ») et passe ; une vraie descente reste refusée ;
   - **nos paquets en retard sur le dépôt**, que `upgrade` montera (« Nos paquets à jour », plus bas), hors des
     paquets de la nouvelle archive, dans l'ordre d'`upgrade`. Nos `zimbra-*` sur la GA installée, puisqu'ils
     montent avant `install.sh` : `apt-get -s install --only-upgrade`, refusé sur une descente ou un retrait, gardé
     dans `simulation-paquets`. Nos modules (`fluid-ng-*`) avec la simulation d'`install.sh` ci-dessus, puisqu'ils
     montent après : les fichiers de la nouvelle archive, qu'apt prend au-dessus du pin de la GA, puis nos `zimbra-*`
     en retard et les modules. C'est gardé dans `simulation-paquets-modules`, et refusé sur un retrait ou sur une
     descente que la simulation d'`install.sh` n'accepte pas. Un module qui demanderait un paquet de la nouvelle
     archive que le serveur n'a pas, et que notre dépôt n'offre pas, est refusé ici : il s'installe à part, la mise
     à jour faite. Puis nos `zimbra-*` **au-dessus du dépôt** : ceux dont
     seule la révision diffère, `upgrade` les alignera. L'alignement est simulé de même
     (`simulation-paquets-alignement`), et refusé sur un retrait ou sur toute autre descente. Les autres sont
     gardés, chacun dit par une ALERT, et tenus à leur version par le pin des gardés, écrit avant toutes les
     simulations (« Au-dessus de notre dépôt », plus bas) ;
   - **les paquets obsolètes** que `upgrade` purgera, avec leur version, et ceux qu'il gardera, avec la raison
     (« Les paquets obsolètes », plus bas). Le relevé est gardé dans `paquets-obsoletes`.
5. `etat` passe à `preparing`, avec l'empreinte de l'archive, les deux versions, les paquets, l'état de la
   double authentification et le saut de MariaDB s'il y en a un (`MDB`). Puis viennent la **fermeture** et le relevé (lisible, sinon refus), les **sauvegardes**,
   `mysql_upgrade_info` s'il manque, `zimbra.service` sautée au démarrage (« `zimbra.service` pendant la fenêtre »,
   plus bas), et `zmcontrol stop`. On vérifie ensuite que slapd, MariaDB, mailboxd, nginx, memcached, clamd et opendkim sont
   bien arrêtés.
6. `etat` passe à `prepared`. Le message invite à prendre l'instantané, puis donne la commande d'`upgrade` et celle
   qui abandonne (`reopen`). Avec un saut de MariaDB, il dit l'ordre : l'instantané, la première partie de la
   migration sans redémarrer, puis `upgrade`.

**`upgrade <réponses>`** :

1. `etat` doit valoir `prepared`, pour la même archive, avec la fermeture en place et aucun démon de Zimbra en
   marche. Ce dernier point se confirme sur une fenêtre bornée, non d'un seul coup d'œil : un travail de la crontab de
   zimbra (`zmstatuslog` toutes les deux minutes, et d'autres) lance un `java` de quelques secondes même Zimbra
   arrêté, qu'une seule lecture prendrait pour un redémarrage ; un vrai redémarrage, lui, garde ses démons en marche
   sans interruption, et le refus tient. Un démarrage de la machine pendant la fenêtre ne relance pas Zimbra,
   `zimbra.service` y étant sautée ; un `zmcontrol start` ou un `/etc/init.d/zimbra start` à la main le relance, et
   `upgrade` le refuse. Avec un saut
   de MariaDB noté par `prepare-upgrade`, la marque de la première partie de la migration doit être valide
   (« MariaDB d'une version majeure à l'autre »). Sinon, refus, sans rien changer. Ces contrôles passés, depuis
   `prepared` seulement (`failed-removal` compris), le drop-in de `zimbra.service` est reposé, si on l'avait retiré.
2. Les déconnexions du terminal (`HUP`) sont ignorées, par `install.sh` aussi : une session SSH perdue ne coupe
   pas la mise à jour en deux. `tmux` ou `screen` restent conseillés, pour en suivre la fin. `etat` passe à
   `in-progress`. L'archive est vérifiée de nouveau, puis extraite.
3. On attend qu'apt soit libre (`wait_apt`). Nos `zimbra-*` en retard sur le dépôt, hors de l'archive, montent
   d'abord, et ceux qui sont au-dessus, à la même version amont, s'alignent sur lui. Zimbra est arrêté depuis
   `prepare-upgrade` (« Nos paquets à jour » et « Au-dessus de notre dépôt », plus bas). Puis le drop-in de
   `zimbra.service` est retiré : à partir d'`install.sh`, Zimbra revient avec la machine. Puis `install.sh`, avec
   un umask de 022, sur un fichier de réponses minimal sans aucun secret :
   ```
   HOSTNAME  UPGRADE="yes"  REMOVE="no"  STARTSERVERS="yes"  EXPANDMENU="no"  VERSIONUPDATECHECK="FALSE"
   INSTALL_PACKAGES="<les paquets installés, dans l'ordre de l'installation>"
   USE_ZIMBRA_PACKAGE_SERVER, ZCSNG_APT, ZCSNG_APT_URI   (comme à l'installation)
   ```
   `HOSTNAME` est celui du fichier de réponses, vérifié égal à `zimbra_server_hostname` par `prepare-upgrade`. Une
   écriture qui échoue (le fichier, son mode, une ligne) arrête la mise à jour à cette étape, avant `install.sh`.
   Tout le reste (mode HTTP, proxy, mots de passe, réseaux du MTA) vient de l'installation en place.
4. `install.sh` est surveillé (« `install.sh` surveillé ») : une ligne d'échec de zmsetup ou la borne de 90 minutes
   l'arrêtent, avec un message nommé, sauf pendant `mariadb-upgrade`, que rien n'arrête. Quel que soit le résultat, les journaux de `zmsetup` restés dans `/tmp` passent
   en 0600. Si `install.sh` échoue : `zmcontrol stop`, `etat` passe à `failed-install`, l'accès
   reste fermé, et le message renvoie à l'instantané. Un échec plus tôt, avant `install.sh` (extraction de l'archive,
   fichier de réponses, attente d'apt, montée de nos paquets du dépôt, garde, retrait du drop-in de `zimbra.service`),
   mène par prudence au même état et au même retour arrière ; le message nomme l'étape et dit qu'`install.sh` n'a pas
   tourné. La garde, « garde : état sûr avant `install.sh` », tourne sous root juste avant lui, Zimbra arrêté : c'est
   le texte de `guard_text`, écrit pour cette GA ; ses lignes de code ne sont jamais retouchées dans l'installeur, et
   ses commentaires disent ce qu'elle vérifie. Elle n'affiche que des propriétaires, des modes, des types, des
   chemins, des comptes et les noms de clés de sa liste refusée. Si elle passe, l'ancien `/opt/zimbra/.saveconfig`
   est mis de côté sans être lu, sous `.saveconfig.garde-<date UTC>`, à root en 700 ; `install.sh` le refait. Sinon,
   rien n'a changé, et la mise à jour s'arrête à cette étape, Zimbra toujours sauté au démarrage. Relancer
   `install.sh` sur une mise à jour à moitié faite, c'est le terrain de
   « Recovering from upgrade failure » de l'amont : l'installeur ne le tente pas. Laissé en marche pendant
   `mariadb-upgrade`, `install.sh` mène à `waiting-install`, et `upgrade` relancé le reprend (« `install.sh`
   surveillé »).
5. Contrôles : version de `zimbra-core`, `zmcontrol -v` (« Release 10.1.21.GA.4.UBUNTU22.64+zcsng1 UBUNTU22_64 FOSS
   edition. », avec des points), et `CONFIG SESSION COMPLETE` après le dernier
   `CONFIG SESSION START` de `.install_history`. Puis `mailbox` `Running` dans `zmcontrol status`, et le compte
   `zimbra` de MariaDB qui répond (« `install.sh` surveillé »). Avec un saut de MariaDB noté par `prepare-upgrade`,
   le serveur et son fichier d'état (`mariadb_upgrade_info`) doivent être à la nouvelle version : sinon,
   `mariadb-upgrade` n'a pas fini, et `upgrade` s'arrête en le nommant.
6. **Nos paquets à jour** : le pin de la GA posé, ce qui reste de nos paquets en retard sur le dépôt monte, les
   `zimbra-*` Zimbra arrêté le temps de les monter, puis les `fluid-ng-*` Zimbra en marche. Rien des nôtres ne doit
   rester en retard, sauf un paquet tenu par l'administrateur (« Nos paquets à jour », plus bas). Aucun ne doit
   rester au-dessus du dépôt à la même version amont ; ceux qui sont gardés sont redits en ALERT et comptés dans
   le résumé (« Au-dessus de notre dépôt », plus bas). Un échec donne
   `failed-packages`. Puis les **paquets obsolètes**, jugés de nouveau, sont purgés un à un (« Les paquets obsolètes »,
   plus bas) ; une purge refusée est une ALERT, pas un échec.
7. `configure` : source apt (prise cette fois dans le `zimbra-core` installé), pare-feu, réglages, routes, modules,
   chacun à sa nouvelle version. Il vient avant la double authentification, parce qu'il peut relancer mailboxd :
   c'est après la dernière relance que le contrôle vaut.
8. **Double authentification** (plus bas).
9. **Comparaison** du relevé d'avant avec celui d'après : nombre de domaines, de comptes, d'alias, de listes et de
   groupes, de classes de service, et `db.version`. Un écart est un échec. Les comptes système du filtre de courrier que le `configure` de
   cette montée a créés (plus haut) sont laissés hors du compte, par leurs noms, notés dans l'état (`TRAIN_MADE`) : tout
   autre écart, la perte d'un compte comprise, reste un échec. Le nombre total d'entrées LDAP est
   relevé sans être jugé (une zimlet neuve en ajoute). Un attribut du serveur, de la configuration globale ou du
   domaine qui a changé, hors attributs de version, est signalé (`attributs-*.ecart`).
   - Les deux relevés sont comparés triés (`LC_ALL=C sort`) : les valeurs d'un attribut LDAP à plusieurs valeurs
     n'ont pas d'ordre. Sur la VM, `zimbraServiceEnabled` et `zimbraServiceInstalled` revenaient dans un autre
     ordre et comptaient pour rien.
   - Une valeur ajoutée, retirée ou changée compte toujours : par exemple `zimbraPreviousEphemeralBackendURL`, que
     `zmupgrade` pose.
   - Les **unités systemd en échec** (`systemctl --failed`) sont relevées aux deux temps (`releve-*.failed`). Une
     unité en échec après, et pas avant, est une ALERT des contrôles : « ALERT unités en échec depuis la mise à
     jour : … ». Celles qui l'étaient déjà avant sont redites entre parenthèses, sans alerte. Ce n'est pas un échec :
     la mise à jour est faite, et l'unité se lit par `systemctl status`. Sans systemd (un conteneur), rien n'est
     relevé.
10. `status`, avec le contrôle HTTP répété (plus bas). Les jars de `lib/ext` qu'aucun paquet ne possède sont redits
   en ALERT dans les contrôles, comme `prepare-upgrade` les dit : un module retiré par la route de zcsplus peut en
   laisser, posés par ses scripts hors de son paquet, et mailboxd vient de les charger. `etat` passe à `done`.
   L'accès s'ouvre à `ADMIN_NETWORKS` seulement, le temps des essais (`essais/apt.py`, `essais/serveur.py`,
   `essais/exterieur.py`) ; avec un `/0`, à toute adresse de sa famille, et le résumé le dit (« Fermeture pendant la
   mise à jour », plus bas). Le message résume les contrôles et donne la commande exacte de `reopen`.

Après `failed-packages`, `failed-configure`, `failed-2fa` ou `failed-check`, la cause corrigée, `upgrade` reprend sans
relancer `install.sh`. Il démarre Zimbra derrière la fermeture, puis repasse les étapes 5 à 10. Après `failed-removal`
(route de zcsplus : le retrait de ses paquets a échoué, avant `install.sh`), il reprend comme après `prepared` : le
retrait rejoué, puis `install.sh`.

**`reopen <réponses>`** : l'ouverture est une décision humaine, après relecture du résumé et les essais.
- après `done` : vérifie les services et la double authentification, puis retire la fermeture et remet les
  minuteries d'apt ;
- après `prepared` ou `preparing` (abandon avant `upgrade`) : le drop-in de `zimbra.service` retiré, puis
  `zmcontrol start`, les mêmes vérifications, puis la fermeture est retirée et les minuteries remises. Sur la route de zcsplus, apt est d'abord remis comme avant
  `prepare-upgrade` (« zcsplus vers Fluid-NG ») ;
- après `waiting-install` : refus ; le message dit de relancer `upgrade`, qui attend `install.sh` et le juge ;
- après `in-progress` ou `failed-*` : refus, voir « Retour arrière ». Le message dit la suite : après `failed-removal`,
  relancer `upgrade`, qui rejoue le retrait des paquets de zcsplus, ou l'instantané ; après `failed-check`,
  `failed-packages`, `failed-configure` ou `failed-2fa`, « Après correction, relancez <upgrade> : install.sh ne sera pas rejoué » ; après
  `failed-install`, qu'`install.sh` a échoué, ou l'étape d'avant lui qui a échoué, et qu'il faut revenir à
  l'instantané ; après `in-progress`, qu'une mise à jour s'est interrompue en route, et la même chose. `upgrade_failed`
  dit de même au moment de l'échec.

`etat` rejoint alors le répertoire du passage. `status` indique la fermeture tant qu'elle est en place, et la
compte comme un défaut.

**Contrôle HTTP.** Juste après un démarrage de mailboxd, le proxy répond 502 ou 504 un moment. Le 2026-11-08, la
GA.4 noble a fini son installation sur un 504, alors qu'une minute plus tard la page répondait 200. `status`
redemande donc toutes les 5 s, pendant 180 s au plus. Il dit au bout de combien de temps la réponse est venue,
et compte comme un défaut un HTTPS sans 2xx ni 3xx. Le port 80 se juge selon `zimbraReverseProxyMailMode`
(celui du serveur, ou le global) : en `redirect`, celui que pose notre installation, il faut une redirection ;
en `https`, le proxy n'ouvre pas le port 80, et `status` le dit fermé sans attendre ; en `http`, `both` ou
`mixed`, il faut un 2xx ou un 3xx. Une mise à jour garde le mode que l'administrateur a choisi : le 2026-11-21,
la copie d'une installation zcsplus en `https` a échoué au contrôle, qui voulait une redirection. Cela vaut pour
`install`, `configure` et `upgrade`. Un `zmcontrol status` qui ne répond rien compte lui aussi comme un défaut :
avant, il passait pour « tous en marche ».

**Dans la fenêtre, sans sondes web.** Avant `install.sh`, Zimbra est arrêté exprès, et `etat` le dit : `prepared`,
`failed-removal`, ou `failed-install` à une étape d'avant `install.sh` (`FAILED_STEP`). Dans ces états, et un service
au moins arrêté, `status` ne sonde ni HTTPS ni HTTP. Il le dit : « fenêtre de mise à jour : Zimbra arrêté, sondes web
sautées ». Avant, il attendait 180 s sur chacun un proxy arrêté lui aussi : plus de six minutes sur une VM d'essai, le
2026-11-22, après un démarrage de la machine dans la fenêtre.
- Le code de retour ne change pas : 1, pour les services arrêtés et pour la fermeture.
- Zimbra démarré à la main dans la fenêtre, tous les services en marche : les sondes, comme ailleurs.
- Hors de ces états, rien ne change, `preparing` compris : `prepare-upgrade` y a échoué, le plus souvent avant son
  `zmcontrol stop`.

### Nos paquets à jour

Règle du mainteneur (2026-11-09) : **on ne livre que des paquets à jour**. Une mise à jour par l'installeur ne laisse aucun
de nos paquets en retard sur notre dépôt. Sur la VM GA.6 → GA.7, sans elle, 125 des nôtres étaient restés derrière
le dépôt (et 10 d'Ubuntu), dont l'aspell 0.60.8 de Zimbra : rien ne demandait la 0.60.8.3 du patch 0057 de nos
recettes, et `install.sh` ne demande au dépôt que les composants que nomment les paquets de l'archive.

**Nos paquets** : les `zimbra-*` et `fluid-ng-*` installés dont le candidat est plus haut et vient de notre dépôt
(priorité 1001, le pin de `zcsngConfigureApt`). Ceux de la GA restent hors du compte : le pin de la GA les tient à
leur version, et `install.sh` les apporte. Un paquet en « pi » ou « ri » compte, `apt-get install` le remet à install.
Un paquet tenu (`apt-mark hold`, « hi ») est une décision de l'administrateur : il est nommé (« tenus par
l'administrateur ») et laissé.

**Les paquets d'Ubuntu** ne sont pas les nôtres : l'installeur de Zimbra ne les monte pas. Leurs correctifs suivent
la voie d'Ubuntu (`unattended-upgrades`, ou l'administrateur).

**Comment** :
- `prepare-upgrade` simule la montée, hors des paquets de la nouvelle archive, dans l'ordre d'`upgrade` : nos
  `zimbra-*` sur la GA installée (`apt-get -s install --only-upgrade`), nos modules avec les fichiers de la nouvelle
  archive, que le pin de la GA ne tient pas. Il refuse avant de rien fermer si apt descendrait ou retirerait un
  paquet ;
- `upgrade` monte nos `zimbra-*` hors de l'archive (composants, bibliothèques, Perl, aspell) **avant `install.sh`** :
  Zimbra est déjà arrêté par `prepare-upgrade`, et ce sont des bibliothèques qu'il emploie. C'est un arrêt et une
  relance de moins qu'après `install.sh`, et `install.sh` trouve les composants qu'il demande déjà à notre version ;
- après `install.sh` et le pin de la GA, ce qui reste en retard monte : les `zimbra-*` Zimbra arrêté puis relancé
  (`zmcontrol stop`, apt, `zmcontrol start`), puis les `fluid-ng-*` Zimbra en marche, parce que le postinst d'un
  module actif le reconfigure. `configure`, qui suit, rejoue l'installation de chaque module à sa nouvelle version ;
- chaque montée est simulée d'abord, refusée sur une descente ou un retrait, et faite par `apt-get install
  --only-upgrade`, sans question (`--force-confdef --force-confold`). Le journal est `paquets-depot.log`, dans le
  répertoire du passage ;
- puis un recomptage : il doit tomber à zéro, les paquets tenus mis à part. Sinon, `failed-packages`. Une ligne dit
  combien de paquets ont monté.

`status` dit une ALERT, sans en faire un défaut, quand un de nos paquets est en retard : le compte et les cinq
premiers noms. Sans la liste des paquets de la GA (un serveur installé avant elle), il ne compte pas : ceux de
l'archive passeraient pour en retard, alors qu'apt n'est pas leur voie.

La même montée (`repo_up` dans l'installeur : simulation, `zimbra-*` puis `fluid-ng-*`, recomptage) servira la
maintenance entre deux GA, les correctifs de sécurité des tiers ([maintenance.md](../maintenance.md)). Elle n'a pas
encore de commande à elle.

### Au-dessus de notre dépôt

Un `zimbra-*` peut être installé **plus haut** que notre dépôt : pris au miroir de Zimbra avant le passage au
nôtre, ou construit par Zimbra d'une révision plus récente de la même source. Sur la VM jammy GA.6 → GA.8
(2026-11-09), zimbra-aspell-ca était en 2.1.5.1-1zimbra8.8b1, notre candidat en 2.1.5.1-1zimbra8.7b1+zcsng1. Le
pin de notre dépôt (1001) le désigne quand même : `apt-get upgrade` le descendrait sans un mot.

**Règle** :
- **même version amont**, seule la révision Debian diffère (la partie après le dernier « - », l'époque mise à
  part) : `upgrade` aligne le paquet sur notre dépôt. C'est la même source, construite par Zimbra ou par nous ;
- **version amont plus haute** : gardé, avec une ALERT. Le descendre pourrait changer un format sur disque ou un
  soname : c'est notre recette qui doit monter ;
- **les paquets qui gardent des données sur disque**, `zimbra-mariadb*`, `zimbra-openldap*`, `zimbra-lmdb*` et
  `zimbra-bdb*`, ne sont jamais alignés, même à version amont égale : une option de construction peut changer le
  format de leurs fichiers. Gardés, avec une ALERT. La liste est fermée : rien d'autre n'y entre sans preuve ;
- les paquets de la GA restent hors du compte : le pin de la GA (1002) les tient à leur version installée, qui
  reste leur candidat ;
- les `fluid-ng-*` aussi : un module installé d'un fichier au-dessus du dépôt est le choix de l'administrateur.

**Comment** :
- `prepare-upgrade` simule l'alignement (`apt-get -s install --allow-downgrades paquet=version…`, gardé dans
  `simulation-paquets-alignement`). Il refuse avant de rien fermer si apt retirerait un paquet, ou en descendrait
  un autre que ceux qu'on aligne : une descente qui en entraîne une autre n'est plus une affaire de révision. Il
  nomme ceux qu'il alignera, et dit chaque paquet gardé par une ALERT, avec sa raison ;
- `upgrade` aligne dans la même fenêtre que la montée des `zimbra-*`, avant `install.sh`, Zimbra arrêté
  (`apt-get install --allow-downgrades`, sans question). Les deux simulations passent avant. Une ligne nomme les
  paquets alignés, avec les deux versions ;
- après `install.sh`, le recomptage de `repo_up` vaut aussi pour eux : un paquet encore au-dessus à la même version
  amont donne `failed-packages`, et les paquets gardés sont redits. La ligne du résumé ajoute « N aligné(s) sur le
  dépôt » et « G gardé(s) au-dessus (ALERT plus haut) » ;
- `configure` n'aligne rien, mais réécrit le pin des gardés ;
- `status` dit une ALERT qui compte et nomme les paquets au-dessus qu'`apt-get upgrade` descendrait, avec les deux
  versions, et une autre pour ceux que le pin tient.

**Le pin des gardés** : un paquet gardé reste au-dessus de notre dépôt, dont le pin (1001) le désigne quand même.
Tout `apt-get` qui le touche le descend donc : `apt-get upgrade` à la main, mais aussi celui d'`install.sh`, s'il le
nomme ou si un paquet qu'il demande le veut plus bas.

**Sur noble, sans aucune dépendance.** Depuis apt 2.5.2 (noble a la 2.8, jammy la 2.4), installer ou monter un paquet
binaire fait aller à leur candidat les autres binaires installés de la même source, quand ce candidat vient de la
même version de la source : c'est l'option `APT::Get::Upgrade-By-Source-Package`, vraie par défaut
(`apt-pkg/depcache.cc`, `MarkInstall_UpgradeOtherBinaries`). Un paquet déjà à jour qui entre dans la transaction
suffit. apt ne regarde pas si ce candidat est plus bas que l'installé, et notre pin fait de celui du dépôt le
candidat.

Sur la VM GA.9 → GA.10 (noble, 2026-11-10), un `zimbra-lmdb` posé au-dessus du dépôt a ainsi été descendu par la
simulation des composants, et `prepare-upgrade` s'est arrêté dessus. Les paquets qu'`install.sh` demande étaient
tous à jour, et aucune dépendance ne voulait `zimbra-lmdb` plus bas. Mais `zimbra-openldap-lib` est entré dans la
transaction, et `zimbra-lmdb`, de la même source (openldap), l'a suivi (`Debug::pkgDepCache::AutoInstall` :
« Upgrading zimbra-lmdb … due to zimbra-openldap-lib »).

Sur noble, le pin des gardés est donc la seule défense : l'option joue pour tout `apt-get` qui ne la coupe pas,
celui d'`install.sh` et celui de l'administrateur compris. Les simulations de l'installeur la laissent active, comme
`install.sh` : elles doivent voir ce qu'il verra.

D'où :
- `/etc/apt/preferences.d/00-fluid-ng-above` (0644), un paragraphe par paquet gardé, `Pin: version <installée>`,
  `Pin-Priority: 1002`. apt garde la version installée pour candidat ; une version demandée par son nom
  (`paquet=version`, l'alignement) passe toujours. Le fichier est lu avant `00-fluid-ng-ga`, et les deux ne nomment
  jamais le même paquet : ceux de la GA sont hors du compte ;
- `prepare-upgrade` l'écrit avant ses simulations, et le laisse si une vérification refuse ensuite : il ne bouge
  rien, et tient aussi contre un `apt-get` à la main. `upgrade` le refait avant la montée des `zimbra-*`, `configure`
  après la lecture de l'index. Un paquet aligné, rendu au dépôt à la main ou dépassé par lui en sort ; sans paquet
  gardé, le fichier disparaît ;
- les paquets au-dessus se comptent en lisant apt sans ce fichier (`apt-cache policy` avec une copie de
  `preferences.d` qui ne l'a pas) : sinon le pin cacherait ce qu'il tient, et ce que le dépôt a dépassé ;
- quand une dépendance veut un paquet gardé ailleurs qu'à sa version (`=`, `<<`, un `Breaks` ou un `Conflicts`),
  apt ne peut plus le descendre. La simulation (composants, archive, montée ou alignement) échoue, et l'installeur
  refuse avant toute fermeture, en nommant la dépendance et la version tenue (« refus, un paquet gardé au-dessus de
  notre dépôt, que 00-fluid-ng-above tient à sa version, y est voulu ailleurs : … »). C'est à l'administrateur de
  trancher : faire monter la recette, ou ramener le paquet à la version du dépôt ;
- `status` nomme ceux que le pin tient, dans une ALERT à part, puisque c'est la recette qui doit monter. Il signale
  aussi un pin en dérive, qui tient un paquet qui n'est plus gardé à cette version, et que `configure` réécrit. Il juge
  enfin ce qu'apt fait du pin (`apt-cache policy`), comme pour la GA ;
- **retour arrière** : effacer le fichier. On revient au comportement d'avant : `apt-get upgrade` descendrait les
  gardés.

Le mécanisme reste utile une fois nos recettes à jour : un serveur qui vient de zcsplus ou du miroir de Zimbra
arrive avec des paquets de Zimbra plus récents que les nôtres ([migration-zcsplus.md](migration-zcsplus.md)).
`essais/apt.py`, point 8, nomme ceux des nôtres qu'`apt-get dist-upgrade` descendrait, et échoue sur eux.

### Les paquets obsolètes

Un serveur installé en Zimbra 8.7 garde des paquets que plus rien ne porte : des outils de journaux et des
bibliothèques de 2016, sans mise à jour possible, dans `/opt/zimbra/common`. Aucune archive ni aucune source de
Fluid-NG ne les a plus, et une installation neuve ne les pose pas. La mise à jour les purge, sur une **liste fermée**
(`OBSOLETE_PACKAGES` de l'installeur, jamais un motif), jugée dans cet ordre :
`zimbra-amavis-logwatch`, `zimbra-postfix-logwatch`, `zimbra-prepflog`, `zimbra-freetype-lib`, `zimbra-libart-lib`,
`zimbra-libpng-lib`. freetype passe avant la libpng qu'il demande.

Un paquet installé de la liste n'est purgé qu'à quatre conditions :
- **aucune source apt ne le porte** : `apt-cache policy` ne lui connaît que `/var/lib/dpkg/status`. Un paquet qu'une
  source porte n'est pas mort : apt le tient à jour ;
- **aucun paquet installé n'en dépend** (`Depends`, `Pre-Depends`), ceux qui seront purgés avant lui mis à part ;
- **ses bibliothèques** : aucun fichier ELF de `/opt/zimbra` ne demande (`NEEDED`) le nom (`SONAME`) d'une des
  bibliothèques du paquet. Les en-têtes ELF sont lus par l'installeur lui-même, comme `readelf -d` les montre, sans
  binutils, qu'un Ubuntu minimal n'a pas. Les répertoires de données (`data`, `store`, `index`, `redolog`, `backup`,
  `log`, `db/data`) ne sont pas parcourus. Les fichiers des paquets purgés avant lui ne comptent pas ; ceux d'un
  paquet gardé comptent ;
- **ses programmes** (ceux de ses `bin/` et `sbin/`) : aucun script de `/opt/zimbra/bin`, `libexec` ou `conf`, ni la
  crontab de zimbra, ne les nomme.

**`prepare-upgrade`** dit, avant de rien fermer, ce qui sera purgé, avec la version, et ce qui sera gardé, avec la
raison : « paquets obsolètes : zimbra-libpng-lib 1.6.23-1zimbra8.7b1.22.04, purgé par upgrade », « … gardé,
/opt/zimbra/bin/x (libart_lgpl_2.so.2) le demande ». **`upgrade`** juge de nouveau, après `install.sh` et la montée
de nos paquets, avant `configure`, puis purge un à un (`dpkg --purge`, journal `purge-obsoletes.log` du passage).
Un paquet gardé par une condition, ou dont dpkg refuse la purge, est dit par une ALERT, et la mise à jour continue.
Une purge refusée par dpkg laisse le paquet sélectionné pour la purge : sa sélection repasse à `install`. Le résumé
de la mise à jour dit « paquets obsolètes : N purgé(s), M gardé(s) ».

**`status`** dit, plus largement, chaque `zimbra-*` installé qu'aucune source apt ne porte, hors des paquets de la
GA installée (son archive les a apportés) : « ALERT paquets sans source : … ». `prepare-upgrade` le dit aussi,
avant de rien fermer, hors de la nouvelle archive, des paquets obsolètes et de ce que la route de zcsplus retire
(« zcsplus vers Fluid-NG ») : un RabbitMQ ou un Erlang qu'elle garde, parce qu'un autre paquet en dépend, y reste
nommé. La liste fermée ne grandit que sur
ce qu'on y voit sur un vrai serveur. Sans la liste des paquets de la GA, rien n'est dit : ceux de l'archive y
seraient. `essais/apt.py`, point 7, nomme de même tous les paquets hors de notre dépôt, sans en tronquer la liste.

### Les Recommends des modules

Les GA 110 et 111 posaient les modules avec les `Recommends` d'apt, le réglage par défaut d'Ubuntu. Le LibreOffice de
`fluid-ng-convert` en tirait une chaîne dont un serveur de courrier n'a que faire : `libreoffice-common` recommande
`xdg-utils`, qui recommande `libfile-mimeinfo-perl` ; une dépendance de celui-ci recommande un terminal, `tilix`, qui
tire GTK 3 ; avec eux viennent mesa, `x11-utils` et une pile Perl web. Sur une copie d'un serveur jammy passée en
GA 111 : 135 paquets que seul un `Recommends` tient, tous posés par l'`apt-get` des modules.

**Depuis la GA 112, rien ne les pose** :
- les `apt-get install` de l'installeur passent `--no-install-recommends`, avec leurs simulations : la route de
  zcsplus, les paquets office, la montée et l'alignement de nos paquets du dépôt ;
- `install.sh`, qui appelle apt lui-même, tourne sous `APT_CONFIG`. Cette variable, pour lui et ce qu'il lance
  seulement, nomme `apt-sans-recommends.conf` dans l'état de l'installeur (`APT::Install-Recommends "0";`). apt lit
  ce fichier avant `apt.conf.d`, qui peut dire le contraire : `apt-config`, sous le même environnement, doit dire
  `false`. Sinon, ou si `APT_CONFIG` est déjà posé, `install.sh` tourne comme avant, et une ALERT le dit ;
- le rôle Ansible pose les modules avec `install_recommends: false`.

Ce dont un module a besoin va dans ses `Depends`, pas dans ses `Recommends` : les trois polices du Document Server
(`fonts-crosextra-carlito`, `fonts-crosextra-caladea`, `fonts-liberation2`, les métriques de Calibri, Cambria, Arial,
Times New Roman et Courier New) sont dans ceux de `fluid-ng-office-ds` depuis 10.0.0.169-zcsng5, et restent posées sur
la machine office.

**`upgrade` retire ce qui reste**, après les paquets obsolètes, avant `configure`. Un paquet ne part qu'à quatre
conditions :
- il est dans la **liste fermée** de sa série (`RECOMMENDS_GONE_JAMMY` de l'installeur : les 135 de la copie, moins
  les deux que la conversion de `fluid-ng-convert` demande, `libreoffice-math` pour une formule d'un document Writer et
  `poppler-data` pour le texte CJK d'un PDF, dans ses `Depends` depuis 0.1.4-zcsng3 ; 133). noble n'a pas encore de
  liste : rien n'y est retiré ;
- il est installé, et **seul un `Recommends` le tient** : il est parmi les `Remv` de
  `apt-get -s -o APT::AutoRemove::RecommendsImportant=0 autoremove`. Un paquet qu'un autre demande par `Depends` n'y
  est pas ;
- **une transaction d'apt qui posait un `fluid-ng-*` l'a installé**, d'après l'historique d'apt (`history.log` et ses
  rotations). Un paquet de la liste posé avant, par l'administrateur ou par Ubuntu, reste, et c'est dit. Sans
  historique lisible, ou sans transaction de nos modules, rien ne part, et une ALERT nomme ce qui serait parti
  (« Pour la faire taire », plus bas) ;
- **la simulation** `apt-get -s remove` de ces paquets ne retire rien d'autre et n'installe rien. Sinon, rien ne part,
  et une ALERT dit pourquoi.

Le retrait se fait par `apt-get remove` (pas `purge`), avec le journal `recommends-retrait.log` du passage. La liste
retirée, avec les versions, est dans `recommends-retires`. Le résumé dit « Recommends : N paquet(s) retiré(s) en
S s ». Un échec d'apt est dit par une ALERT, et la mise à jour continue. Pas d'autoremove global : il retirerait
aussi 81 paquets de la base d'Ubuntu que seul un `Recommends` tient, dont snapd et unattended-upgrades.

**Pour la faire taire** (l'ALERT « rien retiré » revient à chaque mise à jour) : lire les noms qu'elle cite, puis soit
les retirer, `apt-get -s remove` d'abord, soit les garder par `apt-mark manual` de ces noms, après quoi apt ne les dit
plus retirables.

**Retour** : `apt-get install` des noms de `recommends-retires`, puis `apt-mark auto` des mêmes, sans quoi apt les
tiendrait pour posés à la main. Ou l'instantané.

### Les paquets vides de transition

Le renommage a laissé, à côté de chaque module, un paquet vide à son ancien nom (`zcs-ng-<module>`, révision `zcsng1`,
sans script de maintenance) : il a porté la montée depuis les anciens noms. Une fois le module (`fluid-ng-<module>`)
posé à côté, il ne sert plus, et une console ou un `apt list` montre chaque module deux fois. `upgrade` les retire
(`transition_remove`), après les Recommends et avant `configure`. Les deux routes qui ne prennent jamais `upgrade` l'appellent aussi : la route des services (après S3, services en bonne santé, et seulement alors) et le rôle du Document Server (`office_role_upgrade`), pour que la même règle vaille sur toutes les machines. Un paquet ne part que si tout tient : il est installé ;
son `fluid-ng-<module>` est installé ; sa révision est `zcsng1` ; il n'a ni `preinst`, ni `postinst`, ni `prerm`, ni
`postrm`, donc son retrait ne peut ni couper un module, ni supprimer un compte système, un réglage ou une donnée ; et
`apt-get -s remove` ne retire rien d'autre et n'installe rien, sinon la passe dit une ALERT et ne retire rien. Le
`fluid-ng-<module>` qu'apt avait posé comme dépendance du paquet vide est marqué manuel d'abord, pour qu'aucun
`autoremove` ultérieur ne prenne le module ; les noms marqués sont dans `transition-marques-manuel` du répertoire de
la passe. La liste avec les versions est dans `transition-retires`. Une seconde passe n'en trouve aucun (« empty
packages of transition: none left ») et n'appelle pas apt-get. Le retour : `apt-get install` des noms de
`transition-retires`, ou l'instantané.

### Fermeture pendant la mise à jour

L'accès est fermé de `prepare-upgrade` à `reopen`. Ce n'est pas un confort : c'est ce qui rend l'instantané sans
perte, et ce qui couvre la double authentification au démarrage.
- La table nftables `inet fluid_ng_maintenance` vit dans `/etc/fluid-ng/maintenance.nft`, et
  `fluid-ng-maintenance.service` la recharge au démarrage de la machine, après `nftables.service` comme le
  pare-feu, et après un `systemctl start nftables` par son drop-in (« Pare-feu ») : un redémarrage en pleine mise à
  jour la garde fermée. `status` contrôle la table chargée, pas
  seulement le fichier : un fichier sans sa table donne « ALERT accès : … l'accès est OUVERT ».
- Elle jette les ports de Zimbra (25, 80, 110, 143, 443, 465, 587, 993, 995, 7071, 9071, et les plages internes de
  « Pare-feu ») et laisse passer la boucle locale. Les sondes de l'installeur, qui passent par l'adresse du
  serveur, passent aussi par `lo`. SSH et le reste suivent les règles de l'hôte.
- Elle s'applique avec `FIREWALL=non` ou `externe` comme avec `FIREWALL=oui` : `nft` est donc exigé pour mettre à
  jour, quelle que soit la valeur. `check` ne le demande qu'avec `oui` ; avec les deux autres, `prepare-upgrade` le
  refuse juste après `check`, avant de rien changer.
- **Le port 25 est fermé aussi.** Les serveurs expéditeurs gardent le courrier dans leur file et réessaient ; un
  retour à l'instantané ne perd donc rien. Mais la fermeture doit rester courte, de l'ordre de l'heure.
  - Un MTA réessaie pendant des jours : 5 jours par défaut chez Postfix (`maximal_queue_lifetime`).
  - Beaucoup avertissent pourtant l'expéditeur au bout de quelques heures (`delay_warning_time`, et l'équivalent
    ailleurs).
  - Les grands hébergeurs espacent leurs essais, et le courrier arrive alors en retard d'autant.
  Au-delà de quelques heures, tout reste en file chez les autres, les expéditeurs reçoivent des avis de retard,
  et une fermeture de plusieurs jours finit en rejets.
- `ADMIN_NETWORKS` n'entre qu'après le contrôle de la double authentification (étape 9 d'`upgrade`).
- **Ce qui passe, dit en une phrase**, lue dans les règles de la fermeture. `prepare-upgrade` et `upgrade` la disent
  quand ils posent la fermeture, le résumé d'`upgrade` la redit, `etat` la garde (`ACCES`) pour le rôle Ansible, et
  `status` la dit après « fermeture de mise à jour depuis … (état « … ») : ». Trois cas :
  - `fermé à tous (port 25 compris), sauf la boucle locale` : de `prepare-upgrade` à la fin d'`upgrade`, et
    après, si `ADMIN_NETWORKS` est vide ;
  - `fermé (port 25 compris), sauf depuis ADMIN_NETWORKS (…)` : après `upgrade`, avec `ADMIN_NETWORKS` restreint ;
  - `ouvert à tous par ADMIN_NETWORKS (…), en IPv4 et en IPv6` : après `upgrade`, quand `ADMIN_NETWORKS` porte un
    `/0` de chaque famille (`0.0.0.0/0`, `::/0`). La fermeture ne retient alors plus personne, le port 25 compris :
    les utilisateurs repassent dès la fin d'`upgrade`, avant les essais et `reopen`. Avec un `/0` d'une seule famille,
    la phrase le dit pour elle (« ouvert à toute adresse IPv4 par ADMIN_NETWORKS (…) ») et dit ce qui reste fermé
    dans l'autre.

  La phrase décrit les règles que l'installeur a écrites (`/etc/fluid-ng/maintenance.nft`), pas la table chargée dans
  nft. Une table `inet fluid_ng_maintenance` changée à la main, ou d'autres règles nft posées à côté, ne s'y voient pas.

### Apt pendant l'installation et la mise à jour

Le 2026-11-08, sur la VM noble, `apt-daily-upgrade.timer` est parti seul pendant la préparation d'une mise à jour.
dpkg a travaillé dix minutes (15 paquets Ubuntu, aucun de Zimbra), verrou tenu. Une simulation apt faite à ce
moment-là aurait jugé un système en train de changer, et `install.sh`, qui appelle `apt-get` tout du long, se serait
heurté au verrou en plein milieu.

**Qui tient apt** (`apt_busy`) :
- les verrous `/var/lib/dpkg/lock-frontend`, `/var/lib/dpkg/lock` et `/var/lib/apt/lists/lock`. Apt et dpkg les
  prennent par `fcntl`, que `flock` ne voit pas. La sonde ouvre chacun en lecture, sans le créer, et demande au
  noyau qui empêcherait d'y poser un verrou d'écriture (`F_GETLK`) : elle ne prend rien. Jusqu'à la GA 107, elle le
  prenait un instant, et un apt qui démarrait à cet instant échouait sur « Could not get lock ». `fuser`, quand
  psmisc est là, nomme qui les tient ;
- `apt-daily.service` et `apt-daily-upgrade.service` en cours : ils ne tiennent aucun verrou pendant qu'ils
  téléchargent ou calculent. `unattended-upgrades.service` n'en est pas : il attend l'arrêt de la machine, et il
  est actif tout le temps ;
- `unattended-upgrade` lancé à la main.

**`prepare-upgrade` refuse de partir** si l'un d'eux travaille, juste après les vérifications de `check`, en disant
lequel, et sans rien avoir changé. Il suffit de le relancer quand apt a fini.

**Les minuteries d'apt sont suspendues** pendant la fenêtre (`apt-daily.timer` pour les listes,
`apt-daily-upgrade.timer` pour unattended-upgrades) :
- par un drop-in de l'installeur, `/etc/systemd/system/<minuterie>.d/fluid-ng-installer.conf`, puis
  `systemctl stop`. Le drop-in porte `ConditionPathExists=!` sur lui-même : tant qu'il est là, systemd saute la
  minuterie, au démarrage comme à un `systemctl start`. Un redémarrage la garde donc arrêtée, comme la fermeture.
  Ce n'est plus un masque (jusqu'à la GA 107, `systemctl mask --now`) : l'activation et un masque restent à
  l'administrateur, et `reopen` relit ce qu'il en a fait pendant la fenêtre ;
- ce qu'elles étaient (`is-enabled`, `is-active`) est noté une fois, dans `etat` : `APT_TIMERS=apt-daily.timer:enabled:active
  apt-daily-upgrade.timer:enabled:active`, avec `APT_TIMERS_HOW=drop-in`. Une reprise d'`upgrade`, un second passage
  ou un retour à un instantané pris pendant la fenêtre gardent ce premier relevé ;
- `prepare-upgrade` les suspend avant la source apt et la simulation (étape 4), puis attend qu'apt soit libre. S'il
  échoue avant que `etat` passe à `preparing`, rien n'est fermé ni arrêté : elles sont remises aussitôt. Après,
  elles restent suspendues, et une ligne le dit ;
- `upgrade` les suspend de nouveau en partant, si un redémarrage ou une main les avait rendues. Un échec les laisse
  suspendues, avec la ligne qui le dit et les commandes pour les remettre à la main ;
- `reopen` les remet comme elles étaient, après `done` comme après un abandon : il retire les drop-ins, et relance
  celles qui tournaient. Une minuterie que l'administrateur avait masquée ou arrêtée avant le relevé le reste. Une
  minuterie qu'il a masquée ou désactivée pendant la fenêtre aussi : `reopen` relit `is-enabled` avant de relancer,
  et le dit (« laissé arrêté »). Le relevé est alors effacé, avant que `etat` rejoigne le répertoire du passage. Un
  relevé sans `APT_TIMERS_HOW` vient d'un installeur qui masquait : celles qui n'étaient pas masquées au relevé sont
  alors démasquées, comme avant ;
- `status` dit les minuteries suspendues, d'où vient le relevé, et ce qu'elles étaient.

**`cron.service` pendant la fenêtre.** Pendant la fenêtre, l'installeur suspend `cron.service` : les
tâches cron du système, celles de zimbra comprises, ne tournent pas tant que Zimbra est arrêté ou en cours de
configuration. Le crontab de zimbra n'est pas l'endroit pour le faire : `zmsetup` le réécrit pendant l'installation. Le
démon est donc suspendu avec les minuteries d'apt, sur le même modèle :
- un drop-in `/etc/systemd/system/cron.service.d/fluid-ng-installer.conf` (`ConditionPathExists=!` sur lui-même), puis
  `systemctl stop cron.service` ; un redémarrage ne la relance pas. `crontab -u zimbra`, que `zmsetup` tape, n'a pas
  besoin du démon ;
- ce qu'elle était est noté une fois, dans le même relevé que les minuteries : `CRON_UNIT=active` (ou `inactive`,
  `absente`, `dans-cron`). Seule une cron active est arrêtée et remise ;
- **aucune tâche cron du système ne tourne pendant la fenêtre**, pas seulement celles de zimbra. Les minuteries de
  systemd autres que celles d'apt (logrotate, man-db, e2scrub…) ne sont pas touchées ;
- `prepare-upgrade` la suspend avec les minuteries ; **`upgrade` ne remet rien** : cron reste arrêtée de `prepare-upgrade`
  à `reopen`, lectures d'avant la réouverture comprises. `reopen` la remet, après `done` comme après un abandon, au même
  endroit que les minuteries : drop-in retiré, cron relancée si elle tournait et si l'administrateur ne l'a pas masquée
  ou désactivée pendant la fenêtre (elle reste alors arrêtée, et c'est dit). `install` la remet à sa fin
  (`install_done`) ;
- un échec laisse la ligne « à remettre » avec la commande : `rm -f /etc/systemd/system/cron.service.d/fluid-ng-installer.conf
  && systemctl daemon-reload && systemctl start cron.service`. `status` dit cron suspendue tant que le relevé et le
  drop-in sont là. Une remise que `reopen` n'obtient pas laisse la ligne d'ALERT de `reopen`, avec cette commande ;
- **lancé par une tâche cron**, l'installeur est dans le groupe de contrôle de `cron.service`. Son `KillMode` est
  `process` sur jammy et sur noble (lu sur une VM d'essai jammy et dans le paquet `cron` de noble) : un arrêt ne tue que le démon,
  non les tâches qu'il a lancées, et l'installeur continue. Si le `KillMode` n'est pas `process`, ou n'a pas pu être lu,
  l'installeur lancé par cron laisse cron en marche (`CRON_UNIT=dans-cron`) et une ALERT le dit ;
- rien de cela ne fait échouer l'installation : un refus est une ALERT.

**Le bilan de fin relit LDAP une fois.** Les comptes d'administrateurs que lisent les bilans de fin passent tous par
`ldap_user_ids` : `admin_status`, qui dit « ALERT administrateurs : non comptés, LDAP illisible », et
`console_open_alert`. Quand `BILAN_FIN` est posé, une lecture qui échoue est refaite une fois, dix secondes plus tard,
avant de dire « erreur ». `BILAN_FIN` est posé pour le `status` de fin d'`upgrade` (`status mise-a-jour`), le `status`
du pas 5 de `full-upgrade`, le `status` qui suit `install`, et `console_release`. Un `status` ordinaire dit ce qu'il
lit, tout de suite. Au pire, LDAP muet : dix secondes de plus par lecture, quatre lectures pour `admin_status`.

**`zimbra.service` pendant la fenêtre.** Au démarrage de la machine, `zimbra.service`, l'unité que systemd tire de
`/etc/init.d/zimbra`, lance `zmcontrol start`. Un démarrage entre `prepare-upgrade` et `install.sh`, ou le retour à
un instantané à froid pris après `prepare-upgrade`, relancerait l'ancien Zimbra derrière la fermeture, et `upgrade`
refuserait (« tourne de nouveau »). L'unité est donc sautée pendant ce temps, comme les minuteries :
- `prepare-upgrade` pose, juste avant `zmcontrol stop`, le drop-in
  `/etc/systemd/system/zimbra.service.d/fluid-ng-installer.conf`, qui porte `ConditionPathExists=!` sur lui-même, puis
  `daemon-reload`. Tant qu'il est là, systemd saute l'unité, au démarrage comme à un `systemctl start zimbra` : ni
  l'un ni l'autre ne démarre Zimbra. `zmcontrol start` et `/etc/init.d/zimbra start` lancés à la main ne sont pas
  touchés, et `upgrade` refuse toujours un Zimbra démarré à la main ;
- ce qu'était l'unité est noté une fois dans `etat` : `ZIMBRA_UNIT=<ActiveState>`, `active` d'ordinaire, ou
  `absente` quand systemd ne la charge pas. Absente, rien n'est posé, ni par `prepare-upgrade` ni par `upgrade`, et
  une ligne le dit ;
- `status` et `check` le disent pendant la mise à jour : « zimbra.service : sautée au démarrage jusqu'à install.sh
  (<drop-in>) ; d'ici là, « systemctl start zimbra » ne démarre rien, zmcontrol start et /etc/init.d/zimbra start
  oui ». Sans mise à jour en cours, le même drop-in est une ALERT, et un défaut pour `status` : Zimbra ne
  démarrerait pas avec la machine. La ligne donne `reopen`, ou les deux commandes à passer à la main ;
- le drop-in est retiré par `upgrade`, juste avant `install.sh` : c'est une étape nommée, dont l'échec donne
  `failed-install` et le retour à l'instantané. Il l'est aussi par `reopen` après `prepared` ou `preparing`, avant
  `zmcontrol start`, et par `reopen` sans état, s'il en reste un. À la main :
  `rm -f /etc/systemd/system/zimbra.service.d/fluid-ng-installer.conf && systemctl daemon-reload`. `upgrade` ne le
  repose que depuis `prepared` (`failed-removal` compris) : ses reprises d'après `install.sh` n'y touchent plus, et
  Zimbra doit revenir avec la machine ;
- une unité sautée à un démarrage reste inactive, même une fois Zimbra lancé hors d'elle, par `install.sh` ou
  `zmcontrol start`, et l'arrêt de la machine ne jouerait pas son `stop`. Quand le relevé dit `active`, que le
  drop-in est parti et que l'unité est inactive, `upgrade`, Zimbra contrôlé en marche juste avant `done`, et
  `reopen`, après le contrôle des services, la relancent par `systemctl start zimbra` (un `zmcontrol start` sur un
  Zimbra qui tourne), et le disent : « zimbra.service : remise active, comme avant la mise à jour ». Un refus est une
  ALERT, avec la commande, sans échec : le service tourne, seul le `stop` de l'unité au prochain arrêt de la machine
  est en jeu.

Le drop-in ne change rien à la migration de MariaDB : sa première partie se joue toujours sans redémarrer
(« MariaDB d'une version majeure à l'autre »).

**À l'installation**, les minuteries sont suspendues de l'extraction de l'archive à la fin de `configure`, après la
dernière étape qui appelle apt, et le relevé est dans `/root/fluid-ng-installer/apt-minuteries`. `install` tapé seul
lance `configure` lui-même et les remet à sa fin. Les écrans lancent `install`, l'étape des modules (`apt-modules`),
`configure` puis `status` en commandes séparées : elles restent suspendues de la première à la fin de la dernière, et
une reprise de l'étape des modules les suspend de nouveau. Si `install.sh`, l'étape des modules ou `configure` échoue,
elles restent suspendues, et la ligne dit ce qui les remet, ou les commandes à passer à la main.

Ici, l'installeur attend apt au lieu de refuser : une machine neuve fait tourner `apt-daily` juste après son premier
démarrage, et une minuterie en retard part dès qu'on la remet. **Les mises à jour automatiques d'Ubuntu**
(`apt-daily`, `apt-daily-upgrade`, `unattended-upgrades`) sont dites par leur nom, attendues tant qu'elles tournent
(deux heures au plus), rappelées une fois par minute, et l'installeur reprend seul à leur fin : il n'y a rien à faire.
Tout autre détenteur d'apt est attendu dix minutes. `status` lancé seul attend trente secondes dans les deux cas, puis dit « non vérifié ».

**`configure` attend aussi qu'apt soit libre** (`wait_apt`), avant de poser la source apt : `zcsngConfigureApt` lance
`apt-get update`, qui échoue aussitôt sur un verrou tenu. C'est vrai de `configure` lancé seul, où les minuteries sont
telles que l'administrateur les a laissées, comme de celui d'`install` et d'`upgrade`. Avec `APT_REPOSITORY=non`, apt
n'est pas touché, et rien n'attend. `reopen` ne passe ni par apt ni par dpkg après avoir remis les minuteries.

Le rôle Ansible attend de même qu'apt et dpkg soient libres avant d'installer un paquet de module, avec les mêmes
critères (`installeur/ansible/README.md`). Une minuterie manquée pendant l'installation se rattrape dès qu'`install` la
remet, juste avant que le rôle n'installe les modules ; dpkg, que le module apt d'Ansible appelle pour un `.deb`,
échoue aussitôt sur le verrou.

### Double authentification

Sans l'extension, le cœur FOSS laisse entrer au seul mot de passe, y compris les comptes où elle est imposée. Le
module de double authentification, `fluid-ng-2fa`, est publié avec la v1 (décision du mainteneur du 2026-11-12) et se nomme
dans `MODULES` comme les autres : `configure` rejoue son install à chaque passe, sans relancer mailboxd quand rien ne
change (docs/fluid-ng-2fa.md). L'extension doit être en place avant que mailboxd ne démarre.
- **D'une GA à la suivante**, c'est vrai par construction : le lien `lib/ext/fluid-ng-2fa` survit, puisque rien ne
  le touche (voir plus haut), et `zmsetup` démarre mailboxd avec lui. Le seul risque est un jar qui ne se charge
  plus contre le nouveau `zimbra-store`.
- **Contrôle** après `install.sh`, si `prepare-upgrade` l'a relevée active : `fluid-ng-2fa-config status` doit
  rendre `0` (la sonde SOAP de 7071, sur la boucle locale). Sinon :
  1. `fluid-ng-2fa-config install`, qui repose le lien, relance mailboxd et sonde de nouveau ;
  2. toujours pas `0` : `zmmailboxdctl stop`, `etat` passe à `failed-2fa`, et la fermeture reste en place.
  C'est un échec fermé : personne n'entre sans second facteur, pas même depuis `ADMIN_NETWORKS`.
- **Changement de version de base** (10.1.21 vers 10.1.22) : le jar de Maldua devra être reconstruit. `fluid-ng-2fa`
  déclare la base pour laquelle il est construit, `Depends: zimbra-store (>= 10.1.21~), zimbra-store (<< 10.1.22~)`
  (depuis la `0.9.5-zcsng2`). Une base nouvelle fait alors apparaître un `Remv` à la simulation de `prepare-upgrade`,
  avant tout arrêt, au lieu d'un échec de dpkg au milieu de la mise à jour.
- **zcsplus vers Fluid-NG** : l'extension Network part avec le `zimbra-store` de zcsplus. `prepare-upgrade` compte les
  comptes enrôlés dans l'annuaire : s'il y en a, la double authentification est attendue. `upgrade` pose `fluid-ng-2fa`
  juste après `install.sh` (`install --ecarter-autre`, qui relance mailboxd et sonde), et `reopen` refuse tant qu'il
  n'est pas chargé. Il ne peut pas venir avant le premier démarrage : il dépend du `zimbra-store` de l'archive, et
  `install.sh` démarre mailboxd (`STARTSERVERS`, plus bas). Ces quelques minutes passent derrière la fermeture de
  `prepare-upgrade`, boucle locale seule : `ADMIN_NETWORKS` n'entre qu'à la fin d'`upgrade` (migration-zcsplus.md,
  § 6).

### Modules

La console `fluid-ng-admin`, ActiveSync `fluid-ng-eas` et les autres paquets `fluid-ng-*` traversent une mise à jour de GA
sans être réinstallés.
- **Paquets** : ils ne sont pas dans l'archive, et `install.sh` n'y touche pas (sauf la purge d'une même GA, refusée).
  Leurs dépendances (`zimbra-proxy`, `zimbra-store`, sans version) tiennent avec la nouvelle GA. La simulation apt
  de `prepare-upgrade` le vérifie : un module qui ne tiendrait plus y apparaîtrait en `Remv`, avant tout arrêt.
- **Routes** : dans `/etc/fluid-ng/nginx.d`, ce sont des fichiers sans paquet, et dpkg les laisse. Le nouveau
  `zimbra-proxy` réécrit ses gabarits, qui les incluent : `zm-nginx-conf` 0002 pour 80 et 443, 0006 pour le port
  d'administration.
  - Une GA construite sans 0006 laisse la route de la console posée mais injoignable sur 9071.
  - `fluid-ng-admin-config install` le détecte et sort en 3. `essais/archive.py` A5 le voit dès l'archive.
- **Services** : unités systemd et sockets ouverts au groupe zimbra. Ils tournent pendant la mise à jour, hors de
  Zimbra, puis retrouvent mailboxd après son redémarrage. La fermeture couvre la fenêtre où ils ne joignent rien.
- **`configure`**, rejoué par `upgrade`, relance `<module>-config install` pour chaque module de `MODULES`. La route
  est reposée, nginx vérifié, le service redémarré et sondé. Un échec donne `failed-configure`, l'accès restant fermé.
  - Un module installé hors de `MODULES` n'est pas revérifié. `prepare-upgrade` le signale par une alerte
    (`fluid-ng-2fa` a son propre contrôle, plus haut).
- **`status`** dit, pour chaque module de `MODULES`, « module <module> : en marche » ou « en défaut », d'après
  `<module>-config status`, sans en faire une faute. Il ne le lance que s'il est là. Sur la route de zcsplus, le
  paquet vient avec `upgrade`, après `install.sh`, et la ligne le dit : « module <module> : paquet absent ; route de
  zcsplus, attendu d'après /root/fluid-ng-installer/maj/etat : upgrade le pose depuis le dépôt après install.sh »
  pendant la mise à jour, les mots de `check` avant. Ailleurs : « module <module> : en défaut
  (/usr/sbin/<module>-config manque) ». Les deux modules d'OnlyOffice suivent la même règle, avec leurs propres
  lignes (« OnlyOffice : deux paquets… », `status`).
- **Le correcteur.** Une archive sans zimbra-spell (zm-build 0010) fait purger par `install.sh` le correcteur de
  Zimbra : zimbra-spell, zimbra-apache, leurs composants, httpd, PHP, apr et apr-util, et depuis la GA.8 (zm-build
  0013) leurs bibliothèques zimbra-apr-lib et zimbra-apr-util-lib, qui tenaient zimbra-apache-base.
  zimbra-spell-components 2.0.24, qui garde les dictionnaires, reste : `fluid-ng-spell` en dépend, et depuis 0013
  `install.sh` ne le propose pas à la purge. Depuis 0013 aussi, un paquet dont dpkg refuse la purge reste
  sélectionné à install, et `install.log` nomme ce qui le tient. `configure`, que lancent `install` et `upgrade`,
  remet à install tout zimbra-\* ou fluid-ng-\* installé mais marqué à retirer (« pi », « ri »), une ligne chacun : un
  serveur passé en GA.7 peut en garder, et un outil qui suit les sélections (`dselect-upgrade`, aptitude) les
  retirerait, avec ce qui en dépend. `status` dit une ALERT s'il en reste. `zmsetup` oublie alors le service
  spell, et `fluid-ng-spell-config install`, rejoué par `configure`, pose sa propre URL. Depuis la GA.8, `zimbra-core`
  n'a plus `zmspellctl` ni `zmapachectl` (zm-core-utils 0007, zm-build 0012) : `zmcontrol` saute un service spell
  resté dans LDAP. Pour qu'un serveur ne perde pas son correcteur sans le savoir, `prepare-upgrade` refuse quand
  zimbra-spell est installé, que l'archive ne l'a plus et que `fluid-ng-spell` n'est ni installé ni dans `MODULES`. Il
  dit quoi faire : installer `fluid-ng-spell` et l'ajouter à `MODULES`, ou poser `SPELL=non` pour y renoncer.
  **Depuis la GA 133**, `configure` ôte le service « spell » de l'entrée du serveur (`zimbraServiceInstalled` et
  `zimbraServiceEnabled`), une fois et avec une ligne, quand `zmspellctl` n'existe plus, que `fluid-ng-spell` est actif
  (son fichier de réglage est là) et que `zimbraSpellCheckURL` est posée : `zmcontrol start` ne dit plus « zmspellctl missing
  or not executable » ; `zmcontrol stop` l'écrit encore, sans effet sur le service (sa liste d'arrêt est celle de l'archive :
  correction à faire dans la GA de renommage). Le module faisait déjà ce retrait à son installation, rejoué par
  `configure` : c'est ici un filet. Sans le module, ou avec l'adresse vide, le service est laissé et
  dit ; si `zmprov` échoue, une ALERT le dit. `status` dit une ALERT tant que le service y est. Essai :
  `installeur/essais/spell-essai.sh` (rouge sur la base, vert sur la GA 133, sur des faux) ; sur la copie, avec le service
  remis dans l'entrée, `status` dit l'ALERT, la fonction le retire, puis `status` se tait.
- **La conversion** (`fluid-ng-convert`) a son paquet, sur le contrat des autres modules. Son service a deux sockets :
  l'un au groupe zimbra, pour mailboxd ; l'autre au groupe fluid-ng-front, pour le webmail, que
  `fluid-ng-convert-config install` n'ouvre que si ce groupe existe. Le paquet du webmail le crée, et tous les paquets
  de modules sont posés avant `configure`, qui rejoue chaque installation : un webmail ajouté plus tard a son socket
  au `configure` suivant. Le webmail n'entre jamais dans le groupe zimbra. Avec le webmail dans `MODULES`, `status`
  attend `front=actif` de `fluid-ng-convert-config status` et `apercu=oui` (ou `document_server`) de
  `fluid-ng-front-config status`, et le dit par une ALERT sinon. `apercu=a_rejouer` : la conversion est arrivée après
  l'installation du webmail, et `configure`, qui rejoue le webmail après elle, le règle. Son état, pour la console,
  est dans `/var/lib/fluid-ng-convert/etat.json`.
  Son extension pour mailboxd, liée dans `lib/ext` par `fluid-ng-convert-config install`, ne se charge qu'au démarrage
  de mailboxd. `configure` lance cette installation sans relance (`FLUID_NG_CONVERT_SANS_RELANCE=1`), puis, une fois
  tous les modules posés, ne redémarre mailboxd que si le `status` de la conversion dit `ext=non`. Une seule relance,
  et aucune quand l'extension est déjà chargée : `upgrade` rejoue `configure`. Quand `configure` redémarre déjà
  mailboxd dans le passage (ses réglages, la route de zcsplus, la page de connexion de Classic), ce redémarrage unique
  vient après tous les modules et charge l'extension avec le reste : la conversion n'en demande aucun autre, et
  `configure` attend seulement qu'elle se charge. Ce redémarrage est dû dès que les réglages sont dans l'annuaire :
  un échec avant lui, celui d'un module comme la conversion, le fait quand même, après la ligne d'ERREUR. Sans quoi
  le passage suivant trouverait les réglages déjà dans l'annuaire, et rien ne redémarrerait mailboxd pour eux. Si
  l'extension ne se charge toujours pas, une ALERT, sans échec. Tout autre état
  (`ext=inconnu` : la sonde n'a pas pu trancher) ne relance rien, et est dit par une ALERT : une sonde qui ne lirait
  pas le PID de mailboxd le ferait sinon redémarrer à chaque `configure`.
- **Le webmail** (`fluid-ng-front`) a son paquet, sur le contrat des autres modules ; ce que l'installeur et le rôle
  doivent en faire est dans [fluid-ng-front.md](fluid-ng-front.md), « Installeur et rôle ». Un webmail posé à la main,
  hors du paquet, n'est revérifié par aucune commande : `essais/serveur.py` F9 le fait.

Ce qu'il faut vérifier après `upgrade`, avant `reopen` :
- `<module>-config status` rend 0 pour chacun ;
- les routes de `/etc/fluid-ng/nginx.d` sont celles d'avant ;
- `essais/serveur.py` :
  - F9 (webmail sous `/ng/`) ;
  - F10 (ActiveSync demande une authentification) ;
  - F11 (la console sur 9071, absente du 443) ;
  - F12 (connexion web : le client Classic s'ouvre, sans renvoi vers `/modern/`) ;
  - les groupes `installation` et `securite`.

F9, F10 et F11 ne jouent que si une route de `/etc/fluid-ng/nginx.d` a la `location` de leur module, et sont sautés
sinon : `location /ng/` ou `^~ /ng/` pour le webmail, `location /ngadmin/` ou `^~ /ngadmin/` pour la console, et
`/Microsoft-Server-ActiveSync` pour ActiveSync, `=` compris. Un commentaire, une `location` en expression régulière,
ou un chemin plus long qui commence de même (`/ngadmin/` pour `/ng/`), n'en est pas une. Quand la route du webmail est
là mais que son service ne répond pas, F9 le dit (502).

### MariaDB et `mysql_upgrade`

`zmupgrade` lance `mysql_upgrade` à chaque mise à jour d'un serveur qui a `zimbra-store`. `mysql_upgrade` compare
`mysql_upgrade_info`, dans le répertoire des données, à la version pour laquelle il est construit. Égaux, il ne fait
rien (« already upgraded »). Sinon, il met les tables système à niveau, puis il écrit sa version dans le fichier.
- `zmsetup` écrit le fichier après `zmmyinit` : la première mise à jour d'une installation ne lance `mysql_upgrade` que si MariaDB change.
- `zmupgrade` lit le code de retour de `mysql_upgrade`, puis attend que MariaDB réponde, deux minutes au plus ; un échec arrête la mise à jour.

Ce qui change :
- **zm-build 0006** :
  - `zmsetup` écrit `mysql_upgrade_info` après `zmmyinit`, avec la version que donne `mysql_upgrade --version`.
  - `zmupgrade` regarde le code de retour de `mysql_upgrade`, puis attend que MariaDB réponde, deux minutes au plus.
    Un échec arrête la mise à jour.
  - Le mot de passe root de MariaDB passe par un fichier d'options en 0600, lisible par zimbra seul.
  - `zmsetup` crée son journal en 0600.
- **`prepare-upgrade`**, pour les installations faites depuis une archive sans 0006 (jusqu'à la GA.4) :
  - **fichier absent** : `prepare-upgrade` l'écrit à la version de la MariaDB en place, celle qui a créé les tables.
    Cela se fait après la fermeture et avant l'arrêt, noté `MYSQL_UPGRADE_INFO` dans `etat`. Si la mise à jour
    apporte une autre MariaDB, le fichier ne correspond plus, et `mysql_upgrade` tourne, comme il le doit.
  - **fichier présent, à une autre version que le serveur** : refus, avant tout changement, parce que le dernier
    `mysql_upgrade` n'a pas abouti. Lire son `mysql_upgrade.out`, puis choisir :
    - si MariaDB a toujours tourné sur ces tables, écrire la version du serveur dans le fichier, en zimbra
      (`printf %s <version> > <fichier>`) ;
    - sinon, lancer `mysql_upgrade` à la main.
- **`upgrade` et `install`** : quel que soit le résultat d'`install.sh`, les journaux de `zmsetup` restés dans
  `/tmp` passent en 0600.
- **Deux noms pour le fichier d'état.** MariaDB 10 l'appelle `mysql_upgrade_info`. Le `mariadb-upgrade` de la
  11.4.13 ne lit que `mariadb_upgrade_info`, et efface l'ancien nom à chaque passage (`client/mysql_upgrade.c`) ; la
  10.6 a encore l'ancien. La règle de l'installeur :
  - le fichier que lit le `mysql_upgrade` installé, celui que `prepare-upgrade` écrit s'il manque, est
    `mariadb_upgrade_info` à partir de la 11, `mysql_upgrade_info` avant ;
  - la version des tables se lit dans `mariadb_upgrade_info` s'il existe, sinon dans `mysql_upgrade_info`, sinon
    c'est celle du serveur. Les deux là, `mariadb_upgrade_info` l'emporte : seule une MariaDB 11 l'écrit, en
    effaçant l'autre, si bien qu'un ancien nom à côté a été écrit depuis par un outil que la 11 ne lit pas ;
  - un fichier déjà là n'est jamais réécrit. Une MariaDB 11 notée sous l'ancien nom seul reçoit
    `mariadb_upgrade_info` à sa version : sans lui, la mise à jour suivante lancerait un `mariadb-upgrade` complet.
- **`essais/serveur.py`, S5** : un journal de `zmsetup` lisible par tous est un échec.

**Mots de passe de MariaDB et de LDAP par fichier et par entrée standard.** Les wrappers de `zimbra-core` et les outils de
zm-core-utils (tag 10.1.21), de zm-db-conf et de zm-build donnent un mot de passe à un client par un fichier d'options ou par
l'entrée standard ; les lignes de commande n'en portent aucun.

| Où | Ce que ça fait |
|---|---|
| `/opt/zimbra/bin/mysql`, `mysqladmin`, `antispam-mysql`, `antispam-mysqladmin` | zm-core-utils 0002 : `--defaults-extra-file=<(zmmysqlcnf "$password")`, un fichier d'options lu sur un tube, jamais écrit ; un mot de passe donné par l'appelant l'emporte |
| `zmstorectl`, `zmonlyofficectl` | zm-core-utils 0002 : le wrapper fournit le mot de passe |
| `zmdbintegrityreport` (cron, chaque semaine) | zm-core-utils 0002 : fichier d'options temporaire 0600, effacé à la fin, qui inclut `my.cnf` |
| `Migrate::runSql` (zm-db-conf), `Zimbra::DB::DB::runSql` (zm-build) | zm-db-conf 0001, zm-build 0007 : le wrapper fournit le mot de passe |
| `zmmypasswd`, `zmantispamdbpasswd` | zm-core-utils 0003 : SQL sur l'entrée standard, mot de passe root dans un fichier d'options ; `SET PASSWORD = PASSWORD(…)` ; le message dit ce qui est fait |
| `zmresetmysqlpassword` | zm-core-utils 0003, 0010, 0017, 0018 : `SET PASSWORD` sur l'entrée standard par le socket local ; tout ou rien ; chaque service redémarré prend le nouveau mot de passe |
| `zmmysqlstatus`, `zmexplainslow`, `zmexplainsql` | zm-core-utils 0003 : fichier d'options 0600, supprimé à la sortie, donné au wrapper |
| `zmsetup` | zm-build 0008, 0009 : `zmprov ca` sur l'entrée standard de `zmprov` (`runZmprovOnStdin`) ; `zmlocalconfig -e -w` et `zmldappasswd -` prennent la valeur sur l'entrée standard ; le journal dit « (valeur masquée) » |
| `zmlocalconfig -w` | zm-mailbox 0029 : avec `-e`, chaque clé seule, sa valeur lue sur une ligne de l'entrée standard ; refusés, sans rien écrire : un argument `clé=valeur`, une ligne manquante, une ligne en trop |
| `zmldappasswd -` et les outils d'installation LDAP | zm-core-utils 0005, 0013, zm-ldap-utilities 0001 : la valeur sur l'entrée standard |

Les nouveaux mots de passe entrent dans les littéraux SQL `'…'` par `zmsqlquote` (zmshutil), qui échappe `\` puis `'` : MariaDB lit les
échappements `\` dans les chaînes (le `my.cnf` de Zimbra ne pose pas de `sql_mode`).

Essais : `outils/zm-core-utils/essais/reset-socket.sh` (contre la vraie MariaDB 11.4), dans un conteneur jetable.
`essais/archive.py` (A9 à A12) vérifie les marques de ces fichiers dans l'archive ; `essais/serveur.py` (S5) vérifie le
journal `sqlMigration.log`.

**Le nom de la fonction (zm-core-utils 0004).** La fonction de `zmshutil` qui écrit la section `[client]` s'appelle
`zmmysqlcnf` (`zmmycnf` est le script qui écrit le `my.cnf` du serveur). A9 exige le nouveau nom.

### MariaDB d'une version majeure à l'autre

La mise à jour qui fait passer MariaDB de la 10.1 à la 11.4 se joue en **une seule fenêtre**. La migration des
données suit [migration-mariadb-11.4.md](migration-mariadb-11.4.md), en deux parties autour d'`upgrade` :

1. **`prepare-upgrade`** voit le saut : les tables sont en 10.x (le fichier d'état, sinon la version du serveur), et
   la mise à jour apporte un `zimbra-mariadb` en 11.x (celui de l'archive, sinon le candidat d'apt après la source
   de la nouvelle archive). Il ne refuse pas : il le dit, le note dans `etat` (`MDB`), ferme et arrête Zimbra comme
   d'habitude, puis donne l'ordre qui suit.
2. **L'instantané** de la machine, Zimbra arrêté, comme pour toute mise à jour. Pris ici, il garde la GA telle que
   `prepare-upgrade` l'a laissée : c'est le retour.
3. **La première partie de la migration**, à la main, **sans redémarrer** la machine ensuite : arrêt lent de la
   10.x, copie froide du répertoire des données, puis la **marque**. Aucun paquet n'est posé.
4. **`upgrade`** exige la marque valide avant tout geste : avant la montée de nos paquets (qui pose la 11.4) et avant
   `install.sh`. Sans elle, il refuse et l'état reste `prepared`. Puis `install.sh` démarre la 11.4 sur les tables de
   la 10.x et lance `mariadb-upgrade` (zm-build 0006), sous sa propre borne, sans jamais l'arrêter (« `install.sh`
   surveillé »).
5. **La seconde partie de la migration** : ses contrôles, puis l'effacement de la marque. Tant que quoi que ce soit
   est à son chemin (un lien cassé compris), `reopen` refuse l'état `done`, sans rien changer : on joue `after`, ou
   l'on revient à l'instantané pris après `prepare-upgrade`.

**La marque** est `/opt/zimbra/db/mariadb-11.marque`. Elle est écrite d'un bloc (un fichier temporaire, puis `mv`),
à root, en 0644, sans aucun secret, avec des lignes `CLÉ=valeur` : d'abord `MDB_FORMAT=1`, puis `MDB_TABLES` (le
contenu du fichier d'état au moment de la marque), `MDB_DATADIR`, `MDB_COPIE` (la copie froide), `MDB_MANIFESTE` et
`MDB_ARRET_LENT`. Le `preinst` de `zimbra-mariadb` lit la même marque, en second verrou, pour un `apt-get` qui la
poserait hors de l'installeur. Elle vaut si :
- elle est à root, et n'est pas un lien. `/opt/zimbra/db` est à zimbra : zimbra peut l'effacer, pas en fabriquer une
  à root ;
- sa première ligne est `MDB_FORMAT=1`. Un autre format est refusé, et la ligne lue est citée ;
- `MDB_DATADIR` est le répertoire des données de `localconfig`, et `MDB_TABLES` est égal à son fichier d'état ;
- aucun `mysqld` ni `mariadbd` ne tourne ;
- rien sous `MDB_DATADIR`, le répertoire compris, n'est plus récent qu'elle. Une 10.x relancée depuis, au démarrage de
  la machine par exemple, la rend caduque : on rejoue la première partie ;
- `MDB_COPIE` est un répertoire ;
- pour l'installeur seulement : elle est plus récente que la fermeture de `prepare-upgrade` (`FERME` dans `etat`),
  donc de cette fenêtre-ci.

Après la mise à jour, elle ne vaut plus d'elle-même : `mariadb-upgrade` efface `mysql_upgrade_info`, et le
répertoire des données change.

**La durée.** Sur une grosse base, `mariadb-upgrade` prend le plus long de la fenêtre. Avant la fenêtre, on mesure
la durée sur une copie, puis on règle `MARIADB_UPGRADE_MAX_MIN` à au moins trois fois la mesure.

### Sauvegardes préalables

**L'instantané de la VM est le seul retour arrière complet.** L'installeur ne peut pas le prendre, puisqu'il
tourne dans la VM. Avec `full-upgrade`, il se prend avant la commande, VM allumée avec sa mémoire (ou éteinte), et elle en demande le nom. Par
l'annexe, il se prend après `prepare-upgrade`, qui s'arrête pour cela : il garde alors ce que les comptes ont fait
jusqu'à la fermeture.

`prepare-upgrade` garde en plus, dans le répertoire du passage, ce qui ne se reconstruit pas et tient en peu de
place. Ces copies servent à une réparation ciblée et à la comparaison, pas à un retour arrière :
- `zmslapcat` de la base principale, de la configuration (`-c`) et de l'accesslog, Zimbra en marche. Ces exports
  portent les secrets de double authentification et la clé de l'autorité de certification : ce sont des secrets
  (0600, sous `/root`). Les relevés `zmprov -l gs` et `gacf` aussi ;
- `/opt/zimbra/conf` (le `localconfig` et ses mots de passe), `/opt/zimbra/ssl`, `/opt/zimbra/conf/ca` ;
- `/etc/fluid-ng`, la source, la clé et le pin apt, la crontab de zimbra, `.install_history` ;
- l'inventaire des paquets (`zimbra-*`, `fluid-ng-*`, avec leurs versions) et `dpkg -V` ;
- le relevé comparé à la fin d'`upgrade` : les nombres, plus `zmprov -l gs`, `gcf` et `gd` du domaine, et les
  unités systemd en échec.

MariaDB, les messages et les index ne sont pas copiés : trop gros, et couverts par l'instantané. Rien n'est effacé
automatiquement. Chaque passage dit la place prise.

### Retour arrière

- **Après `prepare-upgrade`, avant `upgrade`** : `reopen` rend `zimbra.service` au démarrage, redémarre Zimbra et
  rouvre. Seule la source apt a pu
  changer : c'est celle qu'`install.sh` aurait posée, et la copie d'avant est dans `systeme.tgz`, dans le
  répertoire du passage.
- **Pendant ou après `upgrade`, avant `reopen`** : on revient à l'instantané. Aucun retour par apt n'est possible :
  `zmupgrade` a pu changer LDAP, `.install_history` dit la nouvelle version, et les paquets de la GA précédente ne sont
  pas forcément dans un dépôt.
  - L'instantané de `full-upgrade`, pris avant elle : ce que les comptes ont fait entre lui et la fermeture est perdu,
    courrier reçu compris. La machine démarre en service, sur l'ancienne GA.
  - L'instantané pris après `prepare-upgrade` (annexe) : rien n'est perdu, l'accès était fermé, et le courrier entrant
    attend chez les expéditeurs. La machine qui démarre depuis lui garde Zimbra arrêté, `zimbra.service` y étant
    sautée, et `upgrade` se relance de là.
- **Après `reopen`** : on corrige en avant. Revenir à l'instantané perdrait tout ce qui est arrivé depuis.

### zcsplus vers Fluid-NG

Pas de commande à part : `full-upgrade` et les commandes qu'elle enchaîne, puis `reopen`, reconnaissent un serveur
zcsplus (des paquets Network, tous dans la liste de la route, ou un module de zcsplus) et ajoutent ses étapes à la mise
à jour de GA, avec la même fermeture, le même état et la même reprise. Le détail, dans l'ordre, est au § 6 de
[migration-zcsplus.md](migration-zcsplus.md) :
- `prepare-upgrade` met de côté la source apt de zcsplus, simule le retrait de ses paquets, planifie les modules
  (`MODULES` absents, et `fluid-ng-2fa` si des comptes sont enrôlés), et ne retire rien : l'instantané garde les
  paquets de zcsplus, avec l'apt de `prepare-upgrade` ; celui d'avant est dans `systeme.tgz`. Le retrait comprend
  notre `zimbra-onlyoffice` en `+zcsng`, même tenu (`hi`), et `zimbra-rabbitmq-server` et `zimbra-erlang` tant
  qu'aucun autre paquet installé n'en dépend. Un autre `zimbra-onlyoffice`, celui de zcsplus, suit la règle des
  modules de zcsplus (`ZCSPLUS_ADDONS`, plus bas). Il liste aussi les zimlets
  déployés qu'aucun paquet ne porte, et fixe ce qu'`upgrade` en fera (`ORPHAN_ZIMLETS`, plus bas) ;
- `upgrade`, Zimbra arrêté : `onlyoffice` ôté de `zimbraServiceInstalled` et `zimbraServiceEnabled` du serveur (slapd
  démarré seul, puis arrêté ; les services relus, lisibles et sans lui) ; un `epmd` de zimbra arrêté (le démon de
  ports d'Erlang : un `zmcontrol status` en lance un par `rabbitmqctl`, même Zimbra arrêté, et il survivrait au
  retrait d'Erlang), puis aucun `epmd` ni nœud Erlang (`beam.smp`) de zimbra ne doit rester, sinon c'est un échec,
  avant la tenue levée et avant tout retrait ; la tenue de `zimbra-onlyoffice` levée, puis le retrait en une
  transaction apt. Ce que dpkg garde ensuite en « rc » (config-files), parmi les paquets de la route, est purgé
  (`dpkg --purge`), pour qu'aucun paquet de la route ne reste connu de dpkg quand `install.sh` tourne :
  `zimbra-onlyoffice` y reste par son `postrm`. La reprise après `failed-removal` refait cette purge, même quand il n'y
  a plus rien à retirer. Il pose ensuite les deux paquets que zcsplus a construits au-dessus des nôtres à la version
  de l'archive (`dpkg -i`). Un échec jusque-là, ce `dpkg -i` compris, donne `failed-removal`, avant `install.sh` :
  `upgrade` relancé rejoue le retrait, les paquets déjà partis sautés ; sinon, l'instantané. Le message dit si
  l'annuaire a déjà changé alors que le paquet reste. Puis il lance `install.sh`, pose `fluid-ng-2fa` aussitôt après,
  puis les autres modules. Il corrige ensuite ce que ces paquets laissent derrière eux (client par défaut `modern`,
  interface moderne, zimlets, `lib/ext` et `lib/ext-common`), avant `configure`. La base `onlyoffice` reste dans la
  MariaDB de Zimbra : il le dit, avec la commande pour la retirer à la main. Il ne dit rien de la ligne de droits de
  zimbra sur elle, ni de `/opt/zimbra/onlyoffice`, avec la configuration et le cache du Document Server de zcsplus.
  Il n'en retire rien, et l'administrateur décide ([migration-zcsplus.md](migration-zcsplus.md), § 6, étape 6) ;
- `reopen` exige `fluid-ng-2fa` chargé si la double authentification est attendue. Le relais de `zimbra-onlyoffice`
  (`fluid-ng-onlyoffice-relais.service`), arrêté par `prepare-upgrade`, est parti avec le paquet : `reopen` le dit,
  sans ALERT ; une unité de ce nom revenue entre-temps est démarrée, et dite en ALERT si elle ne repart pas. S'il
  abandonne, avant `upgrade`, il remet d'abord apt comme avant `prepare-upgrade`, depuis `systeme.tgz`, et le
  vérifie ; un `prepare-upgrade` refusé avant la fermeture le fait aussitôt (migration-zcsplus.md, § 8). Rien n'est
  alors retiré, ni la tenue levée, ni l'annuaire changé.

`ORPHAN_ZIMLETS`, dans le fichier de réponses, ne sert qu'à cette route :

| Valeur | Ce qu'`upgrade` fait des zimlets sans paquet |
|---|---|
| `remove` (ou `retirer`) | retire ceux que `prepare-upgrade` a listés, et eux seuls, `zmzimletctl undeploy`, Zimbra démarré |
| `keep` (ou `garder`) | les garde, et les redit |
| vide (par défaut) | `prepare-upgrade` montre la liste et demande au terminal, non par défaut : « o », « oui », « y » ou « yes » pour retirer, vide, « n », « non » ou « no » pour garder, sans égard à la casse. Une autre réponse fait reposer la question, trois fois au plus, puis il refuse, avant tout changement. Sans terminal (Ansible, cron), il refuse aussi avant tout changement. Sans zimlet sans paquet, rien n'est demandé |

Toute autre valeur est refusée. Le choix est gardé dans l'état (`ORPHAN_ZIMLETS_CHOICE`) : `upgrade` le suit sans
rien demander, et un passage rejoué relit l'annuaire, sans rien retrouver à retirer. La liste vient de l'annuaire,
Zimbra en marche ; ceux de zcsplus y sont marqués « (de zcsplus) ». Ceux de la route (`zimbra-zimlet-*`, ou un zip
qu'un paquet de la route portait) n'en sont pas : `upgrade` les retire dans tous les cas. Le choix ne vaut que pour la
liste montrée, gardée dans l'état elle aussi (`ORPHAN_ZIMLETS_LIST`). Un autre zimlet qu'`upgrade` trouve sans
paquet, qu'`install.sh` a laissé sans paquet, est gardé et dit en ALERT (« sans paquet depuis install.sh, hors du
choix fait »). Si `prepare-upgrade` ne lit aucun zimlet dans l'annuaire, il le dit en ALERT, sans refuser, et
`upgrade` ne retire alors aucun zimlet sans paquet, quel que soit `ORPHAN_ZIMLETS` : il les dit en ALERT, à décider
par l'administrateur. Hors de la route, `ORPHAN_ZIMLETS` est ignoré, et `prepare-upgrade` le dit. `upgrade` ne
le lit pas : une valeur autre que le choix de `prepare-upgrade` y est dite ignorée (« ORPHAN_ZIMLETS=keep ignoré :
prepare-upgrade a fixé remove ; refaire prepare-upgrade pour changer »). Avec le rôle Ansible, c'est
`fluid_ng_orphan_zimlets`, à passer à `prepare-upgrade` (`-e fluid_ng_orphan_zimlets=keep`, ou dans l'inventaire), pas
à `upgrade` : voir [installeur/ansible/README.md](../../installeur/ansible/README.md).

`ZCSPLUS_ADDONS`, dans le fichier de réponses, ne sert aussi qu'à cette route. Il confirme d'avance le retrait des
modules de zcsplus (les `zcsplus-*`, et son `zimbra-onlyoffice`) que l'installeur sait retirer :
- seuls ceux de `ZCSPLUS_ADDONS_REVIEWED` sont retirés, chacun pour la version et les scripts de retrait lus. Tout
  autre module de zcsplus est refusé par `check` et `prepare-upgrade`, avec ce qu'il faut faire à la main ;
- `remove` (ou `retirer`) : `prepare-upgrade` dit ce qu'`upgrade` retirera, sans rien demander ;
- vide (par défaut) : `prepare-upgrade` le demande au terminal, non par défaut, comme pour `ORPHAN_ZIMLETS`. Sans
  terminal, il refuse. « n » refuse aussi, rien changé : la route ne garde aucun module de zcsplus. Il n'y a donc pas
  de `keep`. Toute autre valeur est refusée.

La liste confirmée va dans l'état (`ZCSPLUS_ADDONS_LIST`). `upgrade` la contrôle avant tout retrait : un module
apparu, changé, tenu ou qui n'est plus parmi ceux lus l'arrête, rien retiré. Hors de la route, ou sans module à
retirer, `ZCSPLUS_ADDONS` est ignoré, et c'est dit. Le rôle Ansible n'a pas encore de variable pour lui : sans
terminal, un `prepare-upgrade` qui trouve un module de zcsplus refuse, rien changé. Le détail est dans
[migration-zcsplus.md](migration-zcsplus.md), « Les modules de zcsplus ».

**Les documents de zcsplus.** zcsplus range les fichiers des documents hors du volume, sous
`/opt/zimbra/store-briefcase`, où notre `zimbra-store` ne les cherche pas. Sur la route, `prepare-upgrade` dit ce
qu'`upgrade` en copiera et refuse ce que la copie ne peut pas régler ; `upgrade` les copie dans le volume juste après
`install.sh`, sans rien écraser, relit la copie, puis efface du répertoire ce que le volume tient à l'identique, et le
répertoire une fois vide ; ce qui reste est dit en ALERT. Hors de la route, le répertoire resté est seulement dit.
Le détail, et les commandes pour un serveur passé par la route d'une GA antérieure :
[migration-zcsplus.md](migration-zcsplus.md), « Les documents de zcsplus ».

Le relevé, les choix et la lecture des orphelins hors de `lib/ext-common` restent à la main. Un premier
tour, joué le 2026-11-21 sur une copie d'un serveur zcsplus avec ces étapes faites à la main, a donné la route ; la
route elle-même reste à essayer sur cette copie.

### Annexe : `check`, `prepare-upgrade` et `upgrade`, une par une

Les commandes que `full-upgrade` enchaîne, à taper quand elle ne convient pas :
- sans terminal : le rôle Ansible, dont les étapes sont celles-là ;
- pour un instantané pris entre la fermeture et `install.sh`, qui ne perd rien de ce que les comptes ont fait jusqu'à
  la fermeture (« Retour arrière ») ;
- avec un `MDB_WORK` autre que celui par défaut ;
- sur la machine office (`ROLE=office`), où `upgrade` suffit.

```sh
# d'abord l'arbre fluid-ng de la GA visée sur le serveur : l'installeur lancé est le sien
# ARCHIVE, ARCHIVE_SHA256 et FIREWALL dans le fichier de réponses, puis, dans tmux ou screen :
installeur/fluid-ng-installer check /root/fluid-ng.conf             # ne change rien
installeur/fluid-ng-installer prepare-upgrade /root/fluid-ng.conf   # contrôles, fermeture, sauvegardes, arrêt
# instantané de la machine, Zimbra arrêté ; si MariaDB change de version majeure, la première partie de la
# migration ensuite, sans redémarrer (« MariaDB d'une version majeure à l'autre »)
installeur/fluid-ng-installer upgrade /root/fluid-ng.conf           # une demi-heure ; l'accès reste fermé
# essais depuis ADMIN_NETWORKS, puis décision
installeur/fluid-ng-installer reopen /root/fluid-ng.conf            # ouvre à tous
```

`prepare-upgrade` s'arrête avant `upgrade` pour que l'instantané se prenne entre les deux, Zimbra arrêté. Une mise à
jour commencée par elles se finit par elles.

### Essais

**En conteneur**, `installeur/essais/mise-a-jour.sh <travail>` : une jammy jetable, en root, sans Zimbra.
- Les factices : `zmcontrol`, `zmprov`, `ldapsearch`, `mysql`, `zmslapcat`, `zmzimletctl`, `ldap`,
  `fluid-ng-2fa-config`, `systemctl` et `install.sh`. Les paquets GA.3 à GA.6 sont vides, mais dpkg les installe pour de bon. Un proxy factice répond 302
  sur 80, et 504 puis 200 sur 443. Le faux `systemctl` tient l'état des minuteries et des services d'apt (activée
  ou non, en marche ou non, masquée ou non, le masque gardant l'activation dessous). Il saute, comme systemd, le
  `start` d'une unité dont un drop-in porte une `ConditionPathExists=!` sur un fichier présent, et répond à
  `show -p LoadState,ActiveState` d'après cet état. `zimbra.service` y a le sien, sans fichier d'unité : un `start`
  la dit active, comme `/etc/init.d/zimbra start` sur un Zimbra qui tourne. Un processus à part
  tient le verrou de dpkg par `fcntl`, comme apt.
- nftables est réel : la table est chargée par le noyau du conteneur, depuis la seule poche `jammy` (figée
  depuis 2022).
- Ce qui est vérifié :
  - un serveur seul : deux serveurs dans l'annuaire (le faux `zmprov -l gas`) font refuser `check`, `prepare-upgrade`
    (sans état ni fermeture) et `configure` ; une liste illisible est dite par `check`, sans refus ; un serveur seul
    ne fait rien dire ;
  - `FIREWALL` sans valeur par défaut : absente, sans terminal, `configure` refuse, et `status` la sortie captée, avec
    une ligne pour chacune des trois valeurs, le fichier inchangé ; au terminal, `check` demande aussi, et « oui »
    écrit la ligne ; vide, refusée même au terminal ; au terminal (un pseudo-terminal), une fois la table reposée,
    `configure` demande : une réponse inconnue puis « oui » écrivent la ligne sous son commentaire, la fin de ligne
    qui manquait ajoutée, la question posée deux fois en tout (la relance sous flock lit la ligne), et la table reste
    ; trois réponses inconnues, « externe » compris : refus, le fichier inchangé ;
  - les refus : même GA, GA plus basse, archive 24.04 sur 22.04, empreinte, base 10.1.22 qui retirerait
    `fluid-ng-2fa` (simulation apt), double authentification dans un état partiel, `mysql_upgrade_info` d'une autre
    version que le serveur, Zimbra relancé depuis `prepared`. Aucun ne laisse d'état ni de fermeture ;
  - les composants, contre un dépôt en fichiers épinglé à 1001 comme le nôtre :
    - refus d'un composant plus bas que l'installé (« descendrait zimbra-store-components (2.0 → 1.0+zcsng1) »),
      d'un composant qui en retire un autre, d'un composant que ni l'archive ni le dépôt n'ont. Chacun avant la
      fermeture, sans état ;
    - un composant qui monte passe, simulé seul, et un paquet du dépôt qui dépend de l'archive vient avec les
      fichiers ;
    - une archive sans dépendance hors d'elle ne demande rien au dépôt ;
  - un fichier de l'archive à la version installée, avec d'autres octets, le dépôt servant les octets installés :
    apt le classe parmi les `DOWNGRADED`, la simulation le nomme réinstallé à version égale et passe ; à une version
    plus basse, le même fichier est refusé avant toute simulation (« paquets de l'archive plus bas que ceux qui sont
    installés »), sans état ni fermeture ;
  - `mysql_upgrade_info` absent, écrit par `prepare-upgrade`, puis laissé tel quel au passage suivant. Le faux
    `install.sh` échoue comme la VM sans ce fichier ;
  - MariaDB d'une version majeure à l'autre, `zimbra-mariadb` venu d'un dépôt en fichiers épinglé à 1001 :
    - la même version majeure au dépôt : rien de plus, les listes d'apt relues ;
    - 10.1 vers 11.4 : `prepare-upgrade` note le saut et dit l'ordre ; `upgrade` refuse, l'état restant `prepared`
      et rien n'étant lancé, sans marque, puis avec une marque d'un autre format, à zimbra, qui est un lien, d'autres
      tables, d'avant la fenêtre, sans sa copie, avec des données changées depuis, ou une MariaDB en marche ; avec
      la marque valide, il monte la 11.4 et lance `install.sh` ;
    - les deux noms du fichier d'état : après la migration (`mariadb_upgrade_info` seul, laissé tel quel), les deux
      noms (le nouveau l'emporte, aucun réécrit), une 11.4 notée sous l'ancien nom seul (le nouveau écrit), un
      serveur 11.4 sur des tables 10.1 et un serveur 10.1 sur des tables 11.4 (refus, le fichier lu cité) ;
  - `apt-get update` en échec : `prepare-upgrade` s'arrête et cite la ligne d'apt, sans état ni fermeture ;
  - les journaux de `zmsetup`, mis en 0600 ;
  - la fermeture : le port 25 compris, la boucle locale seule, puis `ADMIN_NETWORKS` (IPv4 et IPv6) après le
    contrôle ;
  - la phrase de l'accès, la même dans `prepare-upgrade`, `upgrade`, son résumé, `etat` et `status`, dans les trois
    cas : fermé à tous, fermé sauf `ADMIN_NETWORKS` restreint, ouvert à tous par un `/0`. Pour ce dernier, les
    règles du passage sont rechargées avec `0.0.0.0/0` et `::/0`, puis avec un `/0` d'une seule famille ;
  - les sauvegardes (exports LDAP en 0600), le relevé lu par `ldapsearch` avec le mot de passe sur l'entrée
    standard ;
  - le fichier de réponses vu par `install.sh` : mise à jour, paquets dans l'ordre, aucun secret ;
  - la dépendance neuve que seule l'archive porte, prise par la simulation ;
  - l'abandon par `reopen` ;
  - la route de zcsplus abandonnée, sur un zcsplus en petit (`zimbra-patch` installé, porté par une source
    `zcsplus.list` en fichiers, sa clé, une source de Zimbra) : un `prepare-upgrade` refusé avant la fermeture remet
    apt à l'identique ; après un `prepare-upgrade` passé, ce que `zcsngConfigureApt` pose et retire est fait à la
    main, puis `reopen` remet apt, dit en ALERT un fichier en plus d'avant, lance `zmcontrol start` malgré elle, et
    garde l'état quand Zimbra ne démarre pas ; un second `reopen` rejoue la remise (notre pin revenu, la source de
    zcsplus de nouveau ôtée), dit ce qu'il remet et retire, et rend apt identique à avant, modes compris ;
  - la route de zcsplus jusqu'au bout, de la GA.10 à la GA.11, sur un zcsplus en petit : `zimbra-patch`, un
    `zimbra-zimlet-*` qui porte son zip, notre `zimbra-onlyoffice` en `zcsng4`, tenu, avec l'unité de son relais et
    un `prerm` qui l'arrête, `zimbra-rabbitmq-server` qui dépend de `zimbra-erlang`, `onlyoffice` dans les services
    du serveur, la base `onlyoffice`, et quatre zimlets dans l'annuaire : celui du `zimbra-zimlet-*`, un porté par un
    paquet hors de la route, deux sans paquet, dont un de zcsplus :
    - d'abord sans `zimbra-patch` : un serveur FOSS qui a ces trois paquets n'est pas pris pour zcsplus, et
      `zimbra-onlyoffice` y est refusé comme avant ; `ORPHAN_ZIMLETS=keep` y est dit ignoré ;
    - `ORPHAN_ZIMLETS` d'une valeur inconnue : `check` refuse, en citant les valeurs des deux langues ;
    - vide, sans terminal : `prepare-upgrade` dit les deux zimlets sans paquet, celui de zcsplus marqué, et le retrait
      prévu (cinq paquets, la tenue dite sans refus), puis refuse avant tout changement (ni état, ni fermeture, ni
      minuteries ni drop-ins touchés, apt identique, le paquet toujours tenu, le relais en marche) ;
    - vide, au terminal (un pseudo-terminal) : « o » donne `remove` dans l'état, avec la liste montrée, une réponse
      vide `keep`, une réponse inconnue fait reposer la question, et « oui » ensuite donne `remove` ; chaque fois,
      `reopen` abandonne, apt redevient celui d'avant et `zimbra-onlyoffice` reste tenu. Trois réponses inconnues :
      refus après la troisième question, avant tout changement. Le pseudo-terminal a deux échéances, pour qu'un
      essai échoue au lieu de pendre : 60 s sans rien lire (une question qui ne vient pas, la commande qui attend sa
      lecture), et 900 s en tout (une commande qui écrit sans fin sans jamais poser la question). À l'une ou l'autre,
      il tue la commande et son groupe de processus, montre ce qu'il a lu (le début et la fin, 64 Kio de chaque, s'il
      y en a plus) et rend 124 ;
    - `keep`, avec un paquet qui dépend d'Erlang : la route garde Erlang et le dit, retire RabbitMQ, et Erlang reste
      dans « paquets sans source » ;
    - aucun zimlet sans paquet et un paquet qui dépend de RabbitMQ : rien n'est demandé, même sans terminal ; la
      route garde RabbitMQ, et Erlang avec lui ;
    - aucun zimlet lu dans l'annuaire, avec `retirer` : l'ALERT dit qu'`upgrade` n'en retirera aucun sans paquet,
      sans refus, et l'état n'a ni choix ni liste ;
    - `retirer`, pris pour `remove` sans question, puis huit `upgrade` arrêtés dans le retrait, chacun laissant
      `failed-removal`, que le suivant reprend depuis le début :
      - `ldap start` qui échoue : `ldap stop` joué, rien de retiré, la tenue intacte, et `reopen` refuse l'état ;
      - les services du serveur illisibles avant tout changement : l'échec vient après `ldap stop`, rien de retiré ;
      - `zmprov -l ms` refusé, puis les services relus vides : l'échec le dit, avec le code de `zmprov` gardé dans
        `services.log`, et rien n'est retiré ;
      - `apt-get remove` refusé par le `prerm` de `zimbra-onlyoffice`, une fois `onlyoffice` ôté des services : le
        paquet reste installé et de nouveau tenu, et le message dit l'annuaire déjà changé, avec la suite ;
      - un `epmd` et un nœud Erlang (`beam.smp`) de zimbra en marche (`sleep` sous ces noms) : `epmd` arrêté, et
        dit ; le nœud arrête la route avant la tenue levée, nommé dans l'échec, rien de retiré, dpkg comme avant,
        et le message dit l'annuaire déjà changé ;
      - `onlyoffice` remis dans les services, `zmprov -l ms` qui réussit, puis les services relus vides : le même
        échec qu'avec `zmprov` refusé, mais l'annuaire a changé ; `SEEN_SERVICES` dans l'état, pas `REMOVED_SERVICES` ;
      - sa reprise, `apt-get remove` de nouveau refusé : `onlyoffice` trouvé parti, dit absent de l'annuaire depuis
        le passage précédent et compté dans `REMOVED_SERVICES`, et le message de l'échec dit l'annuaire déjà changé ;
      - la reprise suivante, un `epmd` de zimbra de nouveau en marche : `onlyoffice` déjà ôté des services,
        `epmd` arrêté, et dit, juste avant la tenue levée de nouveau, le reste retiré en une transaction (le `prerm`
        et le `postrm` de `zimbra-onlyoffice` joués), le relais parti avec lui ; puis sa purge, refusée par son
        `postrm` : il reste en « rc », et l'échec le dit ;
    - la reprise de ce dernier : `upgrade` trouve les cinq paquets déjà retirés, et purge `zimbra-onlyoffice`, resté
      en « rc », avant `install.sh`. Le faux `install.sh` note un paquet de la route encore connu de dpkg quand il
      tourne ; l'essai exige qu'il n'y en ait aucun. Après lui, `zimbra-onlyoffice` est inconnu de dpkg, et
      `onlyoffice` absent de `zimbraServiceInstalled` comme de `zimbraServiceEnabled`. Il dit la base
      laissée, et retire les deux zimlets sans paquet de la liste et celui de la route ; un zimlet sans paquet déployé
      après `prepare-upgrade`, hors de la liste, reste, dit en ALERT. `ORPHAN_ZIMLETS=keep`, donné à cet `upgrade`,
      est dit ignoré, et le choix de `prepare-upgrade` suivi. Un compte perdu au relevé l'arrête ; la reprise rejoue
      le nettoyage sans rien retrouver à retirer. `reopen` dit le relais parti avec son paquet, sans ALERT ni
      `systemctl start` ; rejoué avec une unité de ce nom revenue, qui refuse de démarrer, il donne l'ALERT ;
  - les paquets obsolètes, sur la mise à jour GA.5 vers GA.6 : les six de la liste en paquets factices, avec de
    vraies bibliothèques ELF (gcc). freetype demande libpng ; un ELF posé dans `/opt/zimbra/bin` demande libart ;
    un script de `libexec` nomme `postfix-logwatch` ; un paquet dépend de prepflog ; une source apt en fichiers
    porte amavis-logwatch ; le `prerm` de libpng échoue. `prepare-upgrade` dit freetype et libpng à purger, et les
    quatre autres gardés, chacun avec sa raison, sans rien purger. `upgrade` purge freetype après la montée et
    avant les modules. dpkg refuse libpng : une ALERT, et la sélection remise à `install`. Les quatre gardés sont
    dits en ALERT, avec le résumé « 1 purgé(s), 5 gardé(s) ». `status` nomme ensuite les `zimbra-*` sans source,
    sans amavis-logwatch. La crontab de zimbra n'est pas essayée : le conteneur n'a pas `crontab` ;
  - les paquets de la GA :
    - la liste prise dans l'archive à `install.sh`, le pin écrit par le `configure` de la mise à jour, en 1002, et
      les paquets restés en `ii` ;
    - contre un dépôt en fichiers à 1001 qui porte la version installée et la GA suivante : `apt upgrade` ne prend
      pas la GA suivante, et la prendrait sans le pin (témoin). Un module qui dépend de `zimbra-proxy` s'installe,
      et apt prend toujours les fichiers d'une archive ;
    - `status` sans le pin, puis le pin en dérive : une alerte qui nomme le paquet et la commande, et `configure`
      le repose à l'identique ;
    - un serveur sans la liste : alerte et aucun pin avec une archive d'une autre empreinte, ou d'une autre GA, même
      quand elle porte un paquet à la version installée ; avec la bonne, la même liste et le même pin ;
    - l'ordre cassé exprès : un `0-fluid-ng` devant, puis le pin du dépôt dans `/etc/apt/preferences`. `status` et
      `configure` disent le pin sans effet sur le paquet que le dépôt porte, et nomment le fichier. Un `Package: *`
      devant, ou un fichier en `.list`, ne le défont pas ;
    - une doublure d'`apt-cache` qui ne répond qu'à la lecture du pin : en erreur (code 100), muette, puis sans la
      version installée d'un seul paquet. `status` dit « non vérifié », avec le code et la sortie d'erreur, ou pour ce
      paquet seul, et jamais « sans effet » ; `status` lancé pendant que dpkg tient son verrou attend, puis dit le pin
      tenu ; la sonde ne crée pas un verrou absent ;
    - un paquet passé à la GA suivante hors d'`install.sh` (`apt-get install paquet=version`) : en dérive pour
      `status`, puis tenu à sa version installée par `configure`, avec l'alerte de la liste ; rendu à la GA, le pin
      redevient celui d'avant ;
    - un module retiré (`dpkg -r`) : dit sans alerte, sorti du pin, puis tenu de nouveau une fois remis ; un paquet
      en `hold` : une alerte ;
    - `configure` écrit le pin de la GA avant celui du dépôt ;
    - la mise à jour suivante les réécrit aux nouvelles versions, une préparation abandonnée les laisse, et une
      première installation reprend la liste dans son archive ;
  - les échecs : `install.sh` (arrêt, pas de reprise), double authentification (mailboxd arrêté, fermeture totale,
    puis reprise sans relancer `install.sh`), compte perdu au relevé (refus, encore refus sans correction, puis
    reprise) ;
  - le contrôle HTTPS passé au bout de 10 s ;
  - `status` qui compte la fermeture ;
  - un `zmcontrol status` muet ;
  - les attributs comparés triés : un attribut à plusieurs valeurs rendu dans un autre ordre donne « inchangés »,
    une valeur de plus, « 1 ensemble(s) changé(s) » ;
  - un module factice, `fluid-ng-essai`, qui dépend de `zimbra-proxy` : alerte tant qu'il est hors de `MODULES`,
    puis son `install` est rejoué par `configure` une fois dans `MODULES`. La console est installée avant lui, alors
    que `MODULES` la nomme après ;
  - une GA.7 sans zimbra-spell ni zimbra-apache, depuis la GA.6 qui les a :
    - `prepare-upgrade` refuse sans `fluid-ng-spell` ni `SPELL=non`, sans état ni fermeture ;
    - il passe avec `SPELL=non`, en le disant, et avec `fluid-ng-spell` dans `MODULES`, sans rien dire ;
    - une valeur de `SPELL` inconnue est refusée ;
    - `check` dit l'absence de `fluid-ng-spell` dans `MODULES`, sans refuser, et la GA.6, qui a encore zimbra-spell,
      n'a pas de garde ;
  - `zmcontrol -v` factice qui répond comme le vrai, avec des points (le faux d'avant écrivait `_GA_`, et cachait
    le défaut vu sur la VM) ;
  - apt : refus de `prepare-upgrade` quand dpkg tient son verrou (`fuser` nomme le processus) et quand
    `apt-daily-upgrade.service` tourne, sans état, sans fermeture et sans toucher aux minuteries. Les minuteries
    suspendues et notées par `prepare-upgrade`, remises aussitôt après le refus de la simulation (base 10.1.22),
    laissées suspendues après un `install.sh` en échec, avec la ligne qui le dit. Elles sont remises exactement comme
    avant par l'abandon et par `reopen`, après deux passages d'`upgrade` : `apt-daily` relancée, `apt-daily-upgrade`
    désactivée ou masquée par l'administrateur, laissée telle. Une première installation dont `install.sh` échoue
    les laisse suspendues, et `status` le dit ; la suivante attend apt sans refuser, en disant qui le tient (le
    verrou de dpkg, avec PID et commande, et `apt-daily.service`), puis les remet. `configure` lancé seul, le verrou
    de dpkg tenu : avec `APT_REPOSITORY=fluid-ng`, il attend apt avant la source apt, en disant qui tient le verrou ;
    avec `APT_REPOSITORY=non`, il n'attend pas ;
  - `zimbra.service` : `prepare-upgrade` pose le drop-in avant `zmcontrol stop`, note `ZIMBRA_UNIT=active` et le
    dit ; `status` le dit dans la fenêtre, sans ALERT ; un démarrage simulé laisse l'unité inactive et Zimbra
    arrêté ; l'abandon retire le drop-in avant `zmcontrol start` (l'ordre du journal), puis remet l'unité active.
    `upgrade` repose depuis `prepared` un drop-in retiré à la main, le retire juste avant `install.sh`, ne remet pas
    l'unité après un échec (`failed-2fa`), puis la remet active à la reprise, sans rien reposer. La reprise
    de `failed-check` ne pose ni ne retire rien, et `reopen` après `done` n'en dit rien. Un drop-in sans mise à
    jour : ALERT de `status` (en défaut) et de `check`, puis retiré par `reopen` sans état. L'unité absente de
    systemd : notée `absente`, rien posé par `prepare-upgrade` ni par `upgrade`, rien démarré ;
  - `status` dans la fenêtre, le faux proxy en 504 tout du long : en `prepared`, après l'échec de l'extraction
    (`failed-install`) et en `failed-removal`, la ligne « sondes web sautées », aucune ligne de sonde, code 1, en moins
    d'une minute ; en `prepared`, Zimbra démarré à la main, les sondes HTTPS et HTTP, sans cette ligne ;
  - la lecture du pare-feu par `status`, contre une doublure de `nft` placée avant le vrai dans le `PATH` :
    - une lecture en erreur, puis la vraie : conforme à la deuxième, et l'erreur de nft dite ;
    - deux lectures sans la règle de la console : conforme à la troisième ;
    - dix lectures sans la règle : en défaut, la table dite différente des règles écrites, pas absente ;
    - dix lectures en erreur : pare-feu absent, avec l'erreur de nft ;
    - sans la doublure : conforme dès la première lecture, la table de nft 1.0.2 (ensemble d'un réseau aplati, plages
      fusionnées, compteurs chiffrés) lue égale aux règles écrites ;
  - la table chargée contre les règles écrites, avec le vrai nft : `configure` sans écart dit « déjà à jour » ; la
    chaîne vidée, la règle des ports internes retirée par son numéro, `tcp dport 7071 accept` ajouté en tête : `status`
    en défaut avec l'écart en clair (« chaîne input vide : aucune règle ne jette les ports internes, sur 5 lignes »,
    « aucune règle ne jette les ports internes », « règle en trop : tcp dport 7071 accept »), puis `configure` recharge
    en disant pourquoi ; le fichier des règles retouché : `status` en défaut, `configure` le réécrit tel qu'il était ;
    l'unité désactivée : `status` en défaut, la table dite en place, `configure` la réactive et le dit ;
  - le second facteur des administrateurs, sur un petit annuaire (`/essai/annuaire.py`, que lisent le faux
    `ldapsearch` et le faux `zmprov ma`) : un administrateur global sans rien, un de domaine enrôlé avec `Available`
    seul, un délégué enrôlé avec les deux et le verrouillage, un délégué au secret sans activation, les comptes de
    Zimbra sous `cn=zimbra` (dont un sans drapeau système), l'exporteur, un usager. `status` compte 4 administrateurs,
    3 à régler, 2 non enrôlés, sans ALERT pour l'exporteur ni pour Zimbra ; `configure` règle les trois par
    `zimbraId` (second facteur exigé, verrouillage sur les codes faux seuls), en un `zmprov`, puis vide le cache des
    comptes, et ne touche pas aux autres ; rejoué, rien. Le faux `zmprov` refuse, comme le vrai, une ligne `ma` qui
    pose `zimbraFeatureTwoFactorAuthAvailable` à TRUE sous `-l` (l'erreur sur stderr, rien de posé, le lot fini par 0),
    et, sans `-l`, toute ligne `ma` tant que le proxy rend 504 (mailboxd pas prêt) : le proxy en 504 deux fois,
    `configure` attend mailboxd, puis les quatre administrateurs ont chacun les cinq attributs, posés sans `-l`.
    Aucun secret demandé à LDAP, aucune valeur dite. Un compte système inconnu avec un drapeau : une ALERT ; `zmprov`
    qui refuse : une ALERT, sans ligne de réglage, son erreur dans `administrateurs.log` (0600) ; un seuil de
    mots de passe faux remis à la main : compté à régler, remis à 0 ; sans `fluid-ng-2fa` : rien d'imposé, et
    l'ALERT le dit dans `configure`, `check` et `status`, sans refus ni faute ;
  - la console ouverte au réseau (`OPEN_CONSOLE`), sur le même annuaire réduit à un administrateur enrôlé et un
    autre pas :
    - une valeur inconnue refusée ; sans la console dans `MODULES`, `check` et `configure` refusent, rien changé ; avec
      `FIREWALL=non`, `check` et `prepare-upgrade` refusent ; sans `fluid-ng-2fa`, `check` refuse ;
    - `check` passe avec l'ALERT, qui compte 1 administrateur sur 2 sans second facteur ; `ADMIN_NETWORKS` vide, pas
      de ligne « ADMIN_NETWORKS vide » ;
    - `nginx -t` qui refuse le premier `ngadmin` : `configure` s'arrête, la règle sans adresse absente de la table
      chargée, celle d'`ADMIN_NETWORKS` en place, pas d'ALERT de console ouverte ;
    - `configure` ouvre 9071 à tous, la règle entre celles d'`ADMIN_NETWORKS` et celle qui jette les ports internes,
      7071 jamais sans adresse ; dans l'ordre : 9071 gardé fermé, le débit borné, 9071 ouvert, l'ALERT, une fois ;
      rejoué, « déjà à jour » ; `status` conforme ; `tout` lu `all` ;
    - la règle de 9071 retirée de la table : `status` en défaut, son ALERT dit 9071 ouvert seulement à
      `ADMIN_NETWORKS`, `configure` la garde fermée puis la remet à la fin ; celle des ports internes retirée :
      `status` en défaut, `configure` la remet ; la table entière retirée : l'ALERT de `status` dit la table non
      chargée, `configure` la repose, 9071 gardé fermé puis ouvert ;
    - `fluid-ng-2fa` arrêté, puis une clé de préauthentification sur un domaine : `status` en défaut, avec le motif de
      `ngadmin` (le 403 hors d'`ADMIN_NETWORKS`), puis celui de `all` (9071 ouvert à tout le réseau), la clé jamais
      demandée à LDAP ni dite ; un administrateur ajouté sans « second facteur exigé » : `status` en défaut, l'ALERT
      compte 2 sur 3 ; `configure`, dans l'ordre, referme 9071 en le disant, règle l'administrateur, rouvre 9071, puis
      `status` sans faute ;
    - `fluid-ng-2fa` arrêté sur la console ouverte, puis posé par le même `configure` : 9071 refermé au début, et dit,
      gardé fermé, le module installé, puis 9071 ouvert, puis l'ALERT, dans cet ordre ; le module toujours arrêté :
      9071 reste fermé, une ALERT le dit, `status` en défaut, et le sien comme celui que joue `configure` dit 9071
      tenu fermé, avec la protection qui manque, jamais ouvert à tout le réseau ; les administrateurs illisibles dans
      LDAP, `fluid-ng-2fa` en marche : 9071 reste fermé, une ALERT le dit, la règle sans adresse absente ; remis en
      marche et lisibles, `configure` ouvre ;
    - `FIREWALL=externe` : la ligne de l'amont ouvre 9071 à tous, 7071 à `ADMIN_NETWORKS` ; l'ALERT ; la table retirée ;
    - revenu à `no` : « règle en trop : tcp dport 9071 accept » et le fichier en défaut, `configure` retire la règle,
      plus d'ALERT console ; un administrateur sans « second facteur exigé », la console fermée : une ALERT, pas une
      faute ;
    - `ADMIN_NETWORKS=0.0.0.0/0` : l'ALERT `ADMIN_NETWORKS` par `check`, `configure` et `status`, plus rien une fois
      restreint ;
  - le débit de la console (`nginx` factice, qui refuse tant que `nginx-refus` existe) : les deux fichiers posés par le
    `configure` de la mise à jour qui ajoute la console, leurs lignes, root et 0644 ; `status` le dit ; rejoué, rien ;
    retouché à la main : une ALERT sans faute, la console fermée, puis `configure` le repose et recharge le proxy ;
    `nginx -t` qui refuse : `configure` s'arrête, les fichiers retouchés remis tels quels, ou les neufs retirés, le proxy
    pas rechargé ; un réglage de mailboxd posé avant (`zimbraVersionCheckInterval` remis à la main) : le redémarrage
    dû fait quand même, après l'ERREUR, et aucun au passage suivant, rien n'étant plus dû ; `zmproxyctl reload` qui échoue : `configure` s'arrête, les fichiers gardés tels qu'écrits ; aucune
    copie laissée dans `/tmp`, ni par l'un ni par l'autre ; la console hors de `MODULES` : retirés, puis reposés à son
    retour ; la console ouverte : retouché, `status` en défaut, `configure` referme 9071 en le disant, le repose et
    rouvre 9071, dans cet ordre ;
  - la console d'administration de Zimbra réservée avec `OPEN_CONSOLE=ngadmin` : les deux fichiers comparés en entier
    (le `geo` avec la boucle locale et `ADMIN_NETWORKS`, le `map` des chemins, le 403), la ligne de `configure` et de
    `status` ; `ADMIN_NETWORKS` vide, la boucle locale seule ; `all`, puis `no` : ni `geo`, ni `map`, ni 403 ;
  - `FIREWALL=externe` : `configure` retire la table, l'unité et les règles, le dit sur sa propre ligne, puis dit ce
    que doit faire le pare-feu en amont, la ligne entière ; rejoué, il ne retire plus rien et la redit ; `status` la
    redit, sans lire de table ni être en défaut ; `FIREWALL=oui` repose la table ;
  - le webmail dans `MODULES` (un `fluid-ng-front` factice, dont la `-config` note ses appels) :
    - sans son paquet : `check` refuse ;
    - sans son paquet, nommé par `FLUID_NG_MODULES_TO_INSTALL` (le rôle le posera) : `check` le dit et passe ; un autre
      nom dans la variable ne l'en dispense pas ; une route `/ng/` posée à la main est refusée quand même ;
    - une route `/ng/` posée à la main dans `nginx.d` : `check` refuse et nomme le fichier ; la même en commentaire
      passe ;
    - le nom du serveur aussi sur 127.0.1.1 dans `/etc/hosts`, `IP` donnée : `check` refuse avec le webmail, et
      alerte sans lui ;
    - Zimbra qui ne répond pas en trois minutes (le proxy en 504 tout du long) : `configure` s'arrête avant les
      modules, code 1, sans en installer aucun ; rejoué, il attend que Zimbra réponde (deux 504, puis 200), et les
      installe ;
    - `configure` installe la console d'abord, puis le webmail, par `fluid-ng-front-config install`, sans argument ;
    - la page de connexion : `zimbraWebClientLoginURL` et `zimbraWebClientLogoutURL` à `/ng/` dans la configuration
      globale, posés après l'installation du webmail, puis le seul redémarrage de mailboxd, sans vider ses caches ;
      la racine renvoie alors à `/ng/` (le proxy factice sert la page que mailboxd a lue à son dernier démarrage,
      comme sur une VM d'essai) ; rejoué, « déjà à jour », sans redémarrer mailboxd ; `status` dit la page ;
    - une page de connexion posée par l'administrateur : `configure` la laisse avec une ALERT, la déconnexion reste à
      `/ng/`, et `status` le dit ;
    - le webmail sorti de `MODULES` : la déconnexion vidée, la page de l'administrateur laissée sans alerte, puis le
      seul redémarrage de mailboxd, et la racine renvoie à la page de l'administrateur ; puis `/ng/` resté sans le
      webmail : `status` le dit, `configure` le vide ;
  - la conversion (`fluid-ng-convert` factice, dont la `-config` note ses appels et rend `front=` à `status`) :
    - absente de `MODULES` : `check` le dit, sans refuser ; avec `CONVERT=non`, il n'en dit rien ; un `CONVERT`
      qui n'est ni `oui` ni `non` est refusé ;
    - convertd de Network sur disque (`lib/ext/convertd`) : une ALERT à la place de la ligne, avec `CONVERT=oui`
      comme avec `CONVERT=non`, sans refus ; rien avec la conversion dans `MODULES` ;
    - la mémoire au-dessus de `MIN_RAM_MB`, mais à moins de 2 048 Mo de plus : une alerte, `check` passe ; au-delà,
      rien ;
    - `configure`, avec `MODULES=fluid-ng-front fluid-ng-convert fluid-ng-admin` : la console, puis la conversion, puis
      le webmail. La conversion s'installe sans relancer mailboxd ; le seul redémarrage, celui de la page de
      connexion, vient après les modules ;
    - l'extension pas encore chargée : une seule relance de mailboxd, après le webmail, puis « extension chargée » ;
      jamais chargée : une ALERT, et `configure` passe ; dans un état inconnu : une ALERT, sans relance ;
    - un redémarrage pour les réglages dans le même passage, l'extension pas chargée : l'installation de la
      conversion avant lui, une seule fois, et aucune relance pour elle ;
    - la même installation en échec : `configure` échoue dans la boucle des modules, l'ERREUR dite, puis le
      redémarrage des réglages fait quand même ; le passage suivant, l'installation réparée, passe sans redémarrage
      pour les réglages ;
    - `status` avec le webmail : une ALERT quand la conversion dit `front=absent`, une autre quand le webmail dit
      `apercu=sans_convert` ; avec `apercu=a_rejouer`, l'ALERT dit de rejouer `configure` ; rien avec `front=actif`
      et `apercu=oui` ;
  - la console (`fluid-ng-admin`, un `fluid-ng-admin-config` factice qui refuse comme le vrai, code 3, tant que la
    configuration du proxy n'inclut pas le port d'administration) :
    - refus de `check`, `prepare-upgrade` et `configure` avec `FIREWALL=non`, sans état, sans réglage, sans
      régénération, le pare-feu permanent laissé en place ; pas de refus de `check` avec `FIREWALL=externe` ;
    - refus des trois sans `fluid-ng-2fa`, ni dans `MODULES` ni installé, sans état, sans réglage, sans régénération ;
      pas de refus avec `fluid-ng-2fa` dans `MODULES`, ni avec un `fluid-ng-2fa` installé à la main ;
    - avec `ADMIN_NETWORKS` vide, la ligne de `check`, sans refus ;
    - en GA.4 vers GA.5, l'écart dit par `prepare-upgrade`. Puis `configure` pose `zimbraReverseProxyAdminEnabled`,
      régénère et recharge le proxy avant d'installer la console, et `status` voit 9071 en écoute. Le pare-feu
      ouvre 7071 et 9071 à `ADMIN_NETWORKS`, en IPv4 et en IPv6, et les ferme aux autres ;
    - ensuite, avec `FIREWALL=externe` : `configure` installe la console sans refus, retire la table et dit la ligne
      déclarée, et `status` voit encore 9071 en écoute ; `FIREWALL=oui` repose la table et la règle de la console ;
    - à la première installation, `check` annonce le réglage, et `configure` le pose : pare-feu d'abord, puis
      réglage et régénération, et 9071 ne s'ouvre qu'après ;
  - la passerelle (`fluid-ng-gateway` factice, dont l'`install` refuse, code 3, comme la vraie, tant que
    `firewall_closes_7073` ne lit pas 7073 fermé dans la table, l'unité activée). Cette fonction y est copiée de
    `paquets/fluid-ng-gateway/racine/usr/sbin/fluid-ng-gateway-config`, qui fait foi : avant tout essai,
    `mise-a-jour.sh` compare la copie à l'original, et le programme awk de `nft_drops_7073` de l'installeur à celui
    de l'original, et s'arrête au moindre écart. Le faux `systemctl` tient l'activation des unités sans état (le
    pare-feu, la fermeture) par une marque, que posent `enable` et `reenable`, qu'ôte `disable`, et que lit
    `is-enabled` :
    - refus de `check` et `configure` avec `FIREWALL=non` et sans `fluid-ng-2fa`, sans module installé ni pare-feu
      retiré ; la table des ports internes (`FIREWALL=oui`) lue par cette fonction ferme 7073 ; `configure`
      l'installe après la conversion et avant le webmail ;
    - avec `FIREWALL=oui` : son `status` voit 7073 fermé. La chaîne vidée à la main (`nft flush chain`), puis
      l'unité désactivée (`systemctl disable`, la table laissée chargée) : chaque fois, `status` en défaut avec
      l'ALERT qui dit 7073 OUVERT au réseau, puis `configure` répare, sur la ligne « ports internes fermés », et son
      `status` voit de nouveau 7073 fermé ;
    - avec `FIREWALL=externe` : `check` passe, sans refus de pare-feu. `configure` remplace la table des ports
      internes par celle de 7073 seul, avant les modules, le dit sur sa ligne, et la passerelle s'installe. La table
      ne tient que `iif "lo" accept` et `tcp dport 7073 counter drop`, en `policy accept`, et la fonction de la
      passerelle, prise dans la `fluid-ng-gateway-config` installée comme le fait `cmd/gateway-vmtest/essai-vm.sh`,
      réussit sur la sortie de `nft -n list table inet fluid_ng`. La ligne déclarée est dite par `configure` puis par
      son `status`, qui voit 7073 fermé ; rejoué, « déjà à jour » ;
    - la table retirée à la main, puis la chaîne vidée, puis l'unité désactivée : chaque fois, `status` en défaut,
      avec l'ALERT qui dit 7073 OUVERT, puis `configure` répare et son `status` voit 7073 fermé ;
    - la passerelle sortie de `MODULES`, toujours installée : la table gardée, sans ligne de retrait, et lue par
      `status` ; `check` et `configure` refusent `FIREWALL=non`, la table et son unité laissées ;
    - la passerelle retirée sans purge (`dpkg -r`, un `postrm` la laisse en `rc`) : la table gardée et lue par
      `status`, `FIREWALL=non` toujours refusé ; la passerelle purgée : `configure` retire table, unité et règles, sur
      sa propre ligne, et `status` ne lit plus de table ; `FIREWALL=oui` repose ensuite la table des ports internes ;
  - nos paquets et le dépôt, contre un dépôt en fichiers épinglé à 1001 :
    - en retard : une bibliothèque, un module qui en dépend, un paquet tenu (`hold`) et un vieux paquet. `status`
      nomme les deux en retard, et le paquet tenu à part. `prepare-upgrade` refuse une montée qui retirerait le
      vieux paquet, sans rien fermer. `upgrade` monte la bibliothèque avant `install.sh`, Zimbra arrêté, puis
      refuse le module qui retirerait le vieux paquet (`failed-packages`). Une fois corrigé, il reprend : Zimbra
      arrêté le temps de la bibliothèque, relancé, puis le module. Le paquet tenu reste en retard. Un second module
      demande le `zimbra-core` de la nouvelle archive, que le dépôt a aussi et que le pin de la GA tient à
      l'ancienne : `prepare-upgrade` passe, la simulation des modules le montrant sur le cœur de l'archive, et
      `upgrade` le monte après le cœur. Une bibliothèque qui demanderait ce cœur est refusée par `prepare-upgrade`,
      sans rien fermer ;
    - au-dessus, de la GA.7 à la GA.8, installés en `1zimbra8.8b1` et notre dépôt en `1zimbra8.7b1+zcsng1` :
      `status` nomme les quatre qui sont au-dessus, sans le paquet de la GA tenu en 1002. `prepare-upgrade` refuse
      un alignement qui retirerait un paquet (un `Conflicts`), sans rien fermer. Le pin des gardés est déjà là, écrit
      avant les simulations, et le reste : les deux gardés en 1002, candidats à leur version installée. Il refuse
      ensuite, en nommant la dépendance, un alignement qui voudrait plus bas un paquet gardé (`<< 3.0`). L'archive
      fait demander au dépôt, par `install.sh`, `zimbra-bdb-*` lui-même et un composant qui en dépend (comme
      `zimbra-ldap-components` dépend de `zimbra-lmdb`). Un composant qui le veut à la version du dépôt (`=`), ou qui
      le casse (`Conflicts`), est refusé par la simulation des composants, qui le nomme ; sans le pin, apt l'aurait
      descendu (un témoin le montre). `prepare-upgrade` passe ensuite, nomme les deux à aligner, et dit les deux
      gardés (version amont plus haute, `zimbra-bdb-*`), tenus par le pin. La demande d'`install.sh` ne descend rien,
      alors que sans le pin elle descendrait `zimbra-bdb-*` (le cas de la VM GA.10). `upgrade` aligne avant
      `install.sh`, Zimbra arrêté (le postinst le note), et laisse les deux gardés, toujours tenus : `apt-get
      upgrade` ne les descend plus. Un paquet de la GA.8 dans la même situation n'est ni touché ni nommé, et
      `apt-cache policy` le donne en 1002. `status` ne nomme plus que les deux gardés, tenus par le pin. L'un d'eux,
      rendu au dépôt à la main, met le pin en dérive (`status`), et `configure` le réécrit autour de l'autre. Quand
      le dépôt dépasse le dernier, il est en retard, le pin en dérive. `configure` le fait sortir, et le fichier
      disparaît ;
  - les messages de reprise : après `failed-install`, l'instantané ; après `failed-2fa`, relancer `upgrade` sans
    `install.sh` ;
  - une étape d'avant `install.sh` en échec, l'extraction de l'archive (un `tar` factice, premier dans le `PATH`, qui
    refuse tant que `tar-refus` existe) : `failed-install` avec `FAILED_STEP`, Zimbra arrêté par prudence
    (`zmcontrol stop`), `install.sh` jamais lancé, l'accès fermé ; le message nomme l'étape et dit qu'`install.sh`
    n'a pas tourné ; `upgrade`, puis `reopen`, refusent en redisant l'étape ;
  - le fichier de réponses de zmsetup impossible à écrire (un répertoire à sa place) : `upgrade` s'arrête, avant
    tout paquet et avant `install.sh`, en `failed-install` avec l'étape « fichier de réponses de zmsetup » ; Zimbra
    arrêté par prudence, l'accès fermé ; `upgrade` refuse en redisant l'étape ;
  - la garde « état sûr avant `install.sh` » : son texte dans l'installeur (somme d50ac4cd…), et ses lignes de code,
    celles de la garde 8c8b7015 traduite en anglais, les textes dits seuls changés (somme 84aa5bf2…, les lignes de commentaire mises à part) ; trois
    refus (un lien parmi les fichiers recopiés ; une apostrophe, puis une clé `PATH` hors de la forme des noms,
    dans le localconfig du faux `zmlocalconfig -s`) :
    `failed-install` à l'étape de la garde, l'ancien `.saveconfig` tel quel, `install.sh` jamais
    lancé, `zimbra.service` toujours sautée, l'accès fermé, et la valeur jamais dite ; un passage, juste avant que
    `zimbra.service` soit rendue au démarrage : l'ancien `.saveconfig` mis de côté à root en 700, son contenu gardé.
    Le faux Zimbra a `/opt/zimbra` à root:root en 755, comme un serveur ;
  - le verrou : un seul passage à la fois. Des démons factices sont lancés par `zmcontrol start`, `zmmailboxdctl`
    et `install.sh`, et gardent les descripteurs qu'on leur laisse. Après `upgrade` et après `install`, le verrou
    est libre pendant qu'ils tournent, et le passage suivant passe. Un témoin montre l'ancien `exec 9>` : le démon
    y garde le verrou. Le contrôle se fait par `flock -n`, le symptôme lui-même : dans le conteneur, root ne lit
    pas les liens `/proc/<pid>/fd` des processus de zimbra.
- Sous Rosetta, `su -` n'ouvre pas de shell de connexion : `binfmt_misc` remplace argv[0]. Les factices sont
  donc aussi dans le `PATH` par défaut.

**Même source**, du même `mise-a-jour.sh`, après la suite : `installeur/essais/meme-source-conteneur.sh`, sans
réseau, dans une noble puis dans une jammy jetables (« Sur noble, sans aucune dépendance », plus haut). Les fonctions
de l'installeur y sont chargées telles quelles, tout ce qui précède ses commandes.
- La mise en place : deux binaires d'une même source au dépôt (1001), une bibliothèque et `zimbra-lmdb-essai`. Le
  second est reposé au-dessus du dépôt, à la même version amont, comme sur la VM GA.10. Un composant ne dépend que
  de la bibliothèque, et `zimbra-store` de l'archive dépend du composant.
- Sur noble, sans le pin :
  - la demande du composant descend `zimbra-lmdb-essai` (« Upgrading … due to » la bibliothèque) ;
  - avec `APT::Get::Upgrade-By-Source-Package=false`, elle ne descend rien ;
  - `apt-get install -y` s'arrête sur la descente ;
  - la simulation des composants de l'installeur refuse : c'est l'arrêt de la VM.
- Avec le pin, écrit par `above_pin` :
  - la simulation passe, `apt-get install -y` aussi, et `zimbra-lmdb-essai` ne bouge pas ;
  - la source monte ensuite d'une révision, encore sous lui. La montée de la bibliothèque, simulée puis faite comme
    par `upgrade`, le laisse en place, alors que sans le pin elle le descendrait sur noble (un témoin) ;
  - `status` le dit tenu, et `apt-get upgrade` ne le touche pas.
- Sur jammy (apt 2.4), le témoin ne descend rien, et le reste passe de même.

`essais/deux-facteurs.py --avant-maj` puis `--apres-maj` (branche `fluid-ng-2fa`) suit un compte enrôlé à
travers la mise à jour :
- avant : méthode app, codes de secours, mot de passe d'application ;
- après : le même secret, un code de secours d'avant, le mot de passe d'application en IMAP, et le mot de passe
  seul refusé.

Son simulateur le joue aussi avec mailboxd revenu sans l'extension : 6 ÉCHEC, et le compte est gardé.

**zm-build 0006**, `outils/zm-build/essais/mysql-upgrade.sh <arbre zm-build avec la série> <travail>`. Il prend tels
quels, dans l'arbre, `doMysqlUpgrade`, `isSqlRunning`, `runAsZimbra`, `markMysqlUpgraded` et l'ouverture du journal.
Il les joue dans une jammy jetable contre une vraie MariaDB, la 10.6.7 de jammy (poche `jammy`, `universe`), avec
un mot de passe root qui contient `"`, `#`, une espace et `$`. Ce qu'il vérifie :
- sans `mysql_upgrade_info` : `mysql_upgrade` tourne en entier et rend 0 ;
- le mot de passe n'apparaît dans aucune des lignes de commande relevées pendant ce temps (plus de 1 300, dont
  celles de `mysql_upgrade` et de ses `mysqlcheck`), ni dans le journal ;
- même version : rien à faire. `markMysqlUpgraded` écrit la version, et ne réécrit pas un fichier présent ;
- un mauvais mot de passe, ou un serveur tué par SIGSEGV sous `mysql_upgrade` : rend 1 ;
- un code 0 avec un serveur muet : rend 1 au bout de deux minutes. Un serveur relancé pendant l'attente : rend 0 ;
- le journal est créé en 0600, un journal 0644 déjà là passe en 0600, et un lien symbolique est refusé.

Résultat du 2026-11-08 : 20 conformes.

**zm-build 0010**, `outils/zm-build/essais/service-spell.sh <arbre zm-build avec la série>`, en Perl seulement. Il
prend tels quels, dans l'arbre puis dans le tag de base pour témoin, `getInstalledPackages`, `isEnabled`,
`configSetEnabledServices`, `@packageList` et `%packageServiceMap`. Il les joue contre des doublures : `dpkg -s` est
une liste de paquets, `zmprov gs` rend les services du serveur dans LDAP, et `setLdapServerConfig` note ce qu'il
écrirait. Ce qu'il vérifie :
- une mise à jour qui a purgé zimbra-spell, `spell` encore activé dans LDAP :
  - le serveur n'est plus pris pour un serveur de correcteur, donc pas d'URL d'`aspell.php` ;
  - `spell` sort de `zimbraServiceEnabled` et de `zimbraServiceInstalled`, et les autres services restent ;
  - zmsetup le dit ;
- le témoin, le tag de base sur le même serveur : des écritures autres que celles de l'arbre ;
- zimbra-spell encore installé, ou `spell` déjà retiré de LDAP : mêmes écritures que le tag de base.

Résultat du 2026-11-09 : 13 conformes, sur l'arbre jusqu'à 0010 puis jusqu'à 0012. Sur la VM, reste à voir
`zmcontrol status` sans `spell` après zmsetup, sur une mise à jour depuis `ga5-maj`, où zimbra-spell est installé.

**zm-core-utils 0007 et zm-build 0012 (GA.8).** Les scripts de contrôle de l'ancien correcteur sortent de
`zimbra-core` :
- **zm-core-utils 0007** retire `zmspellctl` et `zmapachectl`, et les deux commandes `start spell` et `stop spell` de
  `zmrcd`. `zmcontrol` reste tel quel : il garde `spell` dans ses listes, et saute un service dont le script manque ;
- **zm-build 0012** ne copie plus ces deux scripts dans `zimbra-core`. `zmsetup` sort `zimbra-apache` de ses paquets
  et des trois endroits où il le sautait : 0010 l'a sorti de l'archive, et `install.sh` le purge.

`outils/zm-core-utils/essais/zmcontrol-spell.sh <arbre zm-core-utils avec la série>`, en Perl et bash seulement. Il
prend tels quels, dans l'arbre puis au tag de base pour témoin, `%startorder`, `%allservices` et `doStartup` de
`zmcontrol`. `getEnabledServices` rend `spell` et `mta`, et les chemins de `/opt/zimbra` mènent à un bac à sable où
une doublure d'`apachectl` note ses arguments. Ce qu'il vérifie :
- l'arbre : ni `zmspellctl` ni `zmapachectl`, `zmrcd` sans `zmspellctl` et avec ses autres commandes, `zmcontrol`
  qui garde `spell` ;
- `zmcontrol start` sur l'arbre : spell sauté (« missing or not executable »), mta démarré, code 0, `apachectl`
  jamais appelé ;
- le témoin, au tag de base, avec ses propres `zmspellctl` et `zmapachectl` : sans `apachectl`, « Starting
  spell...Done. » et code 0, sans rien lancer ; avec, `zmspellctl` lance `apachectl -k start` sur la configuration de
  httpd.

Résultat du 2026-11-09 : 11 conformes.

`essais/archive.py` **A14** le vérifie dès l'archive, dans `zimbra-core` : ni `/opt/zimbra/bin/zmspellctl` ni
`/opt/zimbra/bin/zmapachectl`, `zmrcd` sans `zmspellctl`, `zmsetup.pl` sans `"zimbra-apache"`. Contrôle fait sur
quatre archives factices, avec un `zimbra-core` qui ne porte que ces quatre fichiers :
- celle des tags de base, et celle d'une GA.7 (zm-build jusqu'à 0010, zm-core-utils jusqu'à 0005) : A14 échoue, et
  nomme les quatre marques ;
- la nôtre est conforme ;
- sans `zimbra-core`, A14 est sauté.

**zm-build 0013 (GA.8).** Ce que garantit, depuis 0013, la purge du correcteur par `install.sh` :
- zimbra-spell-components 2.0.24, qui ne dépend ni de zimbra-httpd ni de zimbra-php, n'est pas proposé à la purge ;
- sous Debian, un paquet dont dpkg refuse la purge reste sélectionné à install, et `install.log` nomme ce qui le
  tient (ses lignes « X depends on Y ») ;
- zimbra-apr-util-lib et zimbra-apr-lib sont purgées, avant zimbra-apache-base. Seul httpd s'en servait : aucune
  recette ni aucun paquet de zm-build ne les demande.

`outils/zm-build/essais/selection-purge.sh <arbre zm-build avec la série>` prend tels quels `isInstalled`,
`spellComponentsHoldApache`, la boucle et la liste, et les joue en conteneur, sans réseau, avec un vrai dpkg et des
paquets vides :
1. zimbra-spell-components 2.0.24 et `fluid-ng-spell` : gardé, en « ii », « FOUND, kept », le reste purgé ;
2. le 2.0.23 de l'amont, qui tient httpd et PHP : tout est purgé ;
3. un paquet dont un autre dépend encore : gardé, en « ii », « kept » et le dépendant nommé ;
4. les bibliothèques apr de Zimbra et zimbra-apache-base : les trois purgées.

Résultat du 2026-11-09 : 20 conformes. Le témoin, l'arbre jusqu'à 0012, sans 0013, rend 11 échecs : l'essai voit
ce que 0013 change.

**Sur la VM** :
- premier essai le 2026-11-08, GA.3 vers GA.4 en 22.04 : échec dans `install.sh`, sur `mysql_upgrade` (plus haut) ;
- second essai, depuis `ga3-2fa`, avec `mysql_upgrade_info` écrit à la main, ce que fait maintenant
  `prepare-upgrade` : `install.sh` passe. `upgrade` s'est arrêté ensuite sur deux défauts de l'installeur, corrigés
  depuis :
  - le motif de `zmcontrol -v` attendait `_GA_4`, alors que la sortie réelle porte `.GA.4.` ;
  - les démons lancés pendant `upgrade` avaient hérité du descripteur du verrou, et les reprises étaient refusées.
- la suite (double authentification, `essais/apt.py`, `essais/serveur.py`, `deux-facteurs.py --apres-maj`,
  `reopen`) est en cours.

**Les paquets vides de transition, sur bouchons**, `bash installeur/essais/transition-essai.sh` : n'importe quel utilisateur, sans réseau, 22 contrôles (les neuf partent, les gardes, la simulation qui refuse, apt-get qui échoue, la marque manuelle, la seconde passe). **Sur un serveur d'essai**, `sudo bash installeur/essais/transition-vm.sh <installeur>` : le vrai apt et le vrai dpkg, sur un serveur où les neuf paquets vides côtoient les neuf modules ; il prouve que les comptes et les groupes système, les unités et leur état, les réglages (sommes), les données (chemins, propriétaires, droits) et `dpkg --verify` de nos paquets sont les mêmes après le retrait, qu'une seconde passe ne change rien, et qu'`autoremove` ne propose plus rien de nous.

**Les Recommends, sur bouchons**, `bash installeur/essais/recommends-essai.sh` : n'importe quel utilisateur, sans
réseau. `apt-get`, `dpkg-query` et `apt-config` sont des factices ; l'historique d'apt est écrit par l'essai, avec une
rotation en gzip. Ce qui est vérifié :
- la liste de jammy (133, `tilix` dedans, ni `libreoffice-math` ni `poppler-data`), aucune pour noble ;
- le retrait des seuls paquets qui passent les quatre conditions, avec la liste et les versions ; un paquet posé
  avant nos modules, gardé et dit ; un paquet tenu par `Depends`, ou hors de la liste, pas touché ;
- sans historique, ou sans transaction qui pose un `fluid-ng-*` (une montée ne compte pas) : rien retiré, et l'ALERT ;
- la garde : un Zimbra, un paquet de la base, une simulation en échec, une installation ; puis les échecs d'apt ;
- `APT_CONFIG` : rendu quand `apt-config` dit `false` ; refusé quand `apt.conf.d` l'emporte, ou quand il est déjà
  posé.

`install-sh-conteneur.sh` vérifie en plus, avec l'`apt-config` du conteneur (noble et jammy), que l'apt lancé par
`install.sh` pose sans les Recommends, et qu'un fichier de `apt.conf.d` qui dit `1` l'emporte, avec l'ALERT.

**Les documents de zcsplus, sur bouchons**, `bash installeur/essais/briefcase-essai.sh` : n'importe quel utilisateur,
sans réseau, rien d'écrit hors d'un répertoire temporaire, avec le vrai `rsync` ; les fonctions de l'installeur sont
lues dans le script lui-même. Ce qui est vérifié :
- sur la route : la ligne de `prepare-upgrade` et ses comptes ; la copie dans le volume, sans récrire un fichier déjà
  là, identique ; les fichiers et répertoires créés en 640 et 750 ; le mode et la date des répertoires du volume
  inchangés, hors de ceux qui reçoivent une entrée ; le journal ; puis `store-briefcase` effacé, le volume avec ses
  octets ; une reprise muette ; un `rsync` qui ne copie rien, vu à la relecture, rien effacé ; un effacement repris ;
- l'effacement : un fichier qui est celui du volume (lien dur) gardé, avec l'ALERT et les comptes ; seul, un fichier
  différent ou absent du volume gardé ;
- les refus : un fichier du volume différent, un lien dedans ou dans le volume, `store-briefcase` en lien,
  `store-briefcase` et le volume confondus ou l'un dans l'autre, un propriétaire ou un groupe autres d'un côté ou de
  l'autre, un répertoire du volume absent, `zimbra_store_directory` illisible, `rsync` absent ; la place, sommée sur
  deux volumes, avec les paquets dans `prepare-upgrade`, sans eux dans `upgrade`, et les paquets sur le seul système
  de fichiers d'`/opt/zimbra` quand un volume est ailleurs ;
- un volume en lien, accepté ; `store-briefcase2` copié dans `store2` ;
- hors de la route : dit, jamais copié, effacé ni refusé ;
- dix-sept mutants tués : sans `--ignore-existing`, `--omit-dir-times` ou `--no-perms`, `umask 022`, sans la comparaison
  des fichiers déjà là, sans la relecture, la copie ou le plan hors de la route ; l'effacement sans la garde du même
  inode ou sans la comparaison ; le recouvrement non vu, en tout ou l'un dans l'autre ; la place non sommée, sans les
  paquets, ou les paquets sur tout système de fichiers ; le volume en lien refusé ; le propriétaire des répertoires du
  volume non vu (sauté sans second groupe).

**full-upgrade, sur bouchons**, `bash installeur/essais/full-upgrade-essai.sh` : n'importe quel utilisateur, sans
réseau, rien d'écrit hors d'un répertoire temporaire. Les fonctions de l'installeur sont lues dans le script lui-même,
ses chemins déplacés. L'installeur, `migration-11.4.sh`, `systemd-run`, `systemctl`, `nft` et `dpkg-query` sont des
factices ; `systemd-run` lance la partie de l'unité en fond. Ce qui est vérifié, avec la phrase exacte attendue :
- chaque ligne des deux tableaux de « Une seule commande : `full-upgrade` », dont les trois cas du pas 2 et le dernier
  message redit ;
- rien de changé tant que 0c n'a pas reçu « oui » : le système comparé avant et après, seules les lectures du pas 0
  lancées ;
- les refus des pas 0, 0b et 0c, le verrou, `--lu`, `--suivre`, l'état changé entre le terminal et l'unité, les
  arguments exacts de `systemd-run`, l'ordre du bilan ;
- les unités des lancements arrêtés, oubliées à la relance, après « oui » ou au bilan seul sans question, et elles
  seules : pas sur un « non », ni pour un code 0, un lancement sans code ou une unité qui n'est plus « failed » ; un
  `reset-failed` refusé redit au bilan ;
- la ligne de `FIREWALL=non`, dont la liste est celle de la table de `FIREWALL=oui`, et qui finit comme la ligne
  d'`externe` dans ses cinq cas (machine office ; `OPEN_CONSOLE` avec ou sans `ADMIN_NETWORKS` ; `ADMIN_NETWORKS`
  rempli ou vide) ; la ligne d'`externe`, mot pour mot celle d'avant ;
- qu'un pas finit avec sa commande, même quand un fils garde sa sortie d'erreur, et rend son code ;
- que le nom de l'instantané est coupé à 200 caractères, sans couper une lettre accentuée, même sous `LC_ALL=C` ;
- que les factices suivent les phrases de `migration-11.4.sh` et de l'installeur.

Le 2026-11-24 sur la machine de construction : 116 ok, aucun ÉCHEC. Neuf mutants de l'installeur (une ALERT nouvelle
ignorée, `before` jamais rejoué, `KillMode` retiré, le pas suivi par un tube, le nom coupé en octets, le nom coupé
hors de `C.UTF-8`, la ligne de `FIREWALL=non` d'avant, sa fin écrite à part, la machine office sans elle) font
chacun échouer au moins une vérification. La ligne d'`externe` d'avant passe les vérifications de mot à mot.
Le 2026-11-25, avec les unités des lancements arrêtés : 161 ok, aucun ÉCHEC. Six mutants de `fu_forget_stopped`
(son appel retiré, le code ignoré, un code 0 pris pour un arrêt, l'état de systemd ignoré, le refus absent du bilan,
l'appel sauté au bilan seul) font chacun échouer au moins une vérification.
Le 2026-11-28, avec la route services (ses réglages déplacés de même, `SV_TRACE` et `CONFIGURE_GEN_FILE` compris) :
161 ok, aucun ÉCHEC. L'archive de l'essai est un vrai tgz, que la route services lit : elle n'y trouve pas le
`zimbra-core` installé, et prend la route complète. Une archive illisible serait un refus.

**La route services, sur bouchons**, `bash installeur/essais/services-essai.sh` : n'importe quel utilisateur, sans
réseau, rien d'écrit hors d'un répertoire temporaire. Les fonctions de l'installeur sont lues dans le script lui-même,
ses chemins déplacés. Les paquets sont de vrais .deb faits par `dpkg-deb`, avec l'information de dpkg qui va avec
(membres de contrôle, `.list`, conffiles) ; `apt-get`, `apt-cache`, `dpkg-query`, `dpkg --audit`, `systemctl`,
`systemd-run`, les `<module>-config`, `nft` et `zmcontrol` sont des factices, `dpkg-deb` le vrai. Le faux `apt-get`
joue les postinst : chaque paquet posé en « ii », dans l'ordre de l'appel, rejoue l'install de son module si sa route
est là. Le faux install du webmail note s'il a trouvé fermée la socket de la passerelle qui lui est destinée ; son
status échoue alors, une fois cette socket rouverte (`passerelle=a_rejouer`, ce qu'a montré la répétition de la GA 118 sur une VM d'essai). Ce qui
est vérifié, avec la phrase exacte attendue :
- `configure-gen` écrit par `configure`, `install` et `upgrade`, jamais après un échec ; une ALERT s'il ne peut
  s'écrire ; les lignes mêmes de l'aiguillage ;
- la route services : ni trace, ni `etat`, ni arrêt de Zimbra ; `NEEDRESTART_SUSPEND=1` à chaque apt ; le plan ;
  `--suivre` ; trois services à la fois ; les sockets d'EAS et de la passerelle ; « non » au pas 0c ;
- la route complète pour chaque condition qui y mène : `fluid-ng-2fa` ou `zimbra-core` en retard, archive changée,
  paquet neuf ou retiré par la simulation, accès fermé, archive absente ou d'une autre empreinte (que le pas 0 refuse
  aussitôt, sans instantané demandé) ; « rien à mettre à jour » ;
- chaque refus : archive illisible, pas la place de la lire, `configure-gen` absent, autre génération, une réponse
  changée (nommée), ARCHIVE seule changée (pas de refus), service en défaut, route absente, .deb absent ou là deux
  fois, un .deb refait sous la même version par contrôle du .deb reconnu, `apt-get update` et simulation en échec ;
- le retour : fait (état remis, versions d'avant, santé, code 1, copies effacées), le service d'EAS arrêté avec ses
  sockets actives, les unités d'EAS arrêtées avant S1 (état copié, remis, dit perdu), apt en échec en S2, le délai
  sur le verrou de dpkg, retour manqué (ALERT de tête, copies gardées), refus avec le retour à la main ; S1 en
  échec ; versions changées avant S1 ;
- le lancement coupé : unité tuée, clôture qui relance les unités de S1, `dpkg --audit` non vide, un paquet hors de
  « ii », une coupure après le changement des versions, un service lent à répondre (attendu), un `DIR` de la trace
  hors des lancements (refus) ; la route complète qui dit la trace, l'écrit dans `alertes-pas0` et la redit au 0c,
  puis la clôt à sa fin, ou la garde avec une ALERT au bilan ;
- le rejeu des installs : en S2, après les postinst qui ont trouvé la passerelle arrêtée, dans l'ordre de `configure`
  et dans le seul ordre attendu ; en S4 de même ; à la clôture d'un lancement coupé dans S4 ; la passerelle seule (le
  webmail et EAS rejoués, que le 0c nomme) ; à la clôture, un install rejoué en échec, qui garde la trace et les
  copies ; le refus du pas 0 quand un service à rejouer est en défaut ; un service
  sans sa route, un service hors de `MODULES` et un module hors de SERVICES, jamais rejoués ; un service mis en défaut
  par son install rejouée, que S3 juge, et le retour manqué qui suit ; un install rejoué en échec, qui mène à S4.

Le 2026-11-28 sur la machine de construction : 52 ok, aucun ÉCHEC. Cinq mutants de l'installeur (la relance des unités
de S1 à la clôture retirée, `NEEDRESTART_SUSPEND` retiré, l'état d'avant non remis en S4, le .deb du cache pris sans
contrôle, `configure-gen` jugé toujours égal) font chacun échouer les vérifications qui les visent.
Le même jour, après la relecture : 59 ok, aucun ÉCHEC. Sept mutants de plus font chacun échouer les vérifications qui
les visent : le refus faute de place, le refus d'une archive illisible, l'ALERT de la trace hors de `alertes-pas0`, la
santé jugée d'un seul coup à la clôture, apt sans délai sur le verrou de dpkg, la perte au retour non dite, le `DIR`
de la trace pris sans contrôle.
Le même jour encore, avec le rejeu des installs, sur la machine de construction : rouge sur l'installeur de la GA 117
(56 ok, 15 ÉCHEC, dont S6 et H1, qui rejouent la répétition A), puis 71 ok, aucun ÉCHEC. Dix mutants du rejeu font
chacun échouer les vérifications qui les visent : pas de rejeu en S2, en S4 ou à la clôture, pas de santé des services
rejoués au pas 0, S3 qui ne juge que le plan, le rejeu sans la route, depuis le début de l'ordre, hors de SERVICES, et
un install rejoué en échec ignoré, en S2 ou à la clôture.

Le correcteur d'orthographe (n° 385, contrôles P1 à P7) : seul et en marche, il monte par la route services, sans rien
arrêter et son install rejoué ; avec le webmail, dans l'ordre de `configure` ; coupé (son fichier de réglages absent) ou
malade, la route refuse ; une montée en échec revient ; son paquet vide de transition monte avec lui. Rouge sur l'installeur
de la GA 152 (la route dit « behind outside the services »), vert ensuite.

**La génération de `configure`**, `bash installeur/essais/configure-gen-essai.sh` : n'importe quel utilisateur, sans
réseau, rien d'écrit ; `--somme` n'imprime que `CONFIGURE_SUM`, pour une ligne neuve de la table. Ce qui est vérifié,
sur le texte de l'installeur :
- chaque fonction a sa forme : « `nom() {` » sur sa ligne, finie sur sa ligne ou par « `}` » seul ;
- aucun appel par variable (un mot de commande qui commence par une expansion) dans les fonctions prises, hors d'une
  liste jugée, une ligne par variable avec sa raison (`TFA`, `c` : le `<module>-config` d'un paquet ; `ON_FAIL` : le
  crochet d'échec, qui ne pose rien) ; chaque entrée de la liste est vue, sinon elle est périmée ;
- aucun chemin de l'arbre de l'installeur (`$0`, `BASH_SOURCE`, `FU_SELF`, `FU_MIG`) dans les fonctions prises, hors
  de l'apostrophe et dans les heredocs qui s'étendent, sauf dans `self_cmd`, qui n'imprime que la commande à taper ;
- `ANSWER_KEYS` est la liste des clés de `load_answers` ;
- `CONFIGURE_GENS` a une ligne par génération, de 1 à n, et `CONFIGURE_SUM` est celle de la dernière.

Puis les mêmes vérifications sur treize mutants du texte, en mémoire : un appel par variable (en tête de ligne, après
`&&`, dans `$( )`), `$0` et `FU_MIG` dans `configure`, une clé neuve, qui doivent échouer ; `$0` dans un programme awk
entre apostrophes, qui doit passer ; un commentaire, une ligne d'une fonction hors de la fermeture et une ligne de la
table, qui ne doivent pas bouger la somme ; une ligne de code dans `configure`, un commentaire dans un heredoc pris et
une ligne hors des fonctions, qui doivent la bouger. Le 2026-11-28 : 21 ok, aucun ÉCHEC, sur le poste et sur la
machine de construction ; la fermeture prend 262 fonctions sur 402.

## Conception : fluid-ng-convert et OnlyOffice (fluid-ng-office)

fluid-ng-convert est codé : ce que l'installeur en fait est plus haut (les modules, « La conversion »). OnlyOffice
l'est aussi, côté serveur de courrier (`OFFICE=`) comme côté machine office (`ROLE=office`) : le reste de cette
section dit ce que l'installeur fait, et « Essais du chemin office » ce qui en est vérifié. Décisions de
Décision du 2026-11-09 : fluid-ng-convert, l'aperçu et l'index des pièces jointes sans OnlyOffice, est obligatoire en v1 ;
OnlyOffice, l'édition, est un module optionnel, « prévu dans l'installer », dont la console affiche les paramètres.
Le Document Server doit pouvoir aller sur une machine à part, et le multiserveur viendra un jour : rien ici ne
ferme cette porte.

### fluid-ng-convert, posé par défaut : codé

Ce qui a été conçu ici est fait : `MODULES` et le rôle le nomment par défaut, `CONVERT=non` y renonce sans alerte,
l'ordre de `configure` le place après la console, ses deux sockets, la relance unique de mailboxd sur `ext=non` (ou
le redémarrage unique de `configure`, après les modules, quand il y en a un), et ce que `status` attend avec le
webmail.
- **Un serveur qui a convertd de Network** (son extension sous `lib/ext/convertd`, comme sur zcsplus) : ses
  utilisateurs ont l'aperçu et l'index des pièces jointes, et la mise à jour les leur retire. Sans `fluid-ng-convert`
  dans `MODULES`, `check` le dit par une ALERT, même avec `CONVERT=non`, qui y renonce sur un serveur qui ne les a
  jamais eus. Ce n'est pas un refus.
- **Le `Recommends` de `fluid-ng-office`** tire `fluid-ng-convert` avec lui. Il n'arrive jamais sans son install :
  `OFFICE` exige la conversion dans `MODULES` et `CONVERT=oui` (« OnlyOffice », plus bas), et `check` comme
  `configure` refusent sinon.

Reste ouvert :
- la place sous `/usr` (LibreOffice, poppler-utils), à mesurer sur VM ; le rôle la vérifiera avant apt ;
- la mémoire : l'alerte de `check` est à `MIN_RAM_MB` plus 2 048 Mo, le `MemoryMax` du service. Le plancher sous
  lequel `check` refuserait est à fixer d'après la mesure.

### fluid-ng-limites, les limites d'envoi : allumé par le premier configure après une installation neuve

Le module (`fluid-ng-limites-config install|remove|status`) est cbpolicyd de Zimbra, quotas seulement, allumé et coupé en
un geste. L'installeur le traite autrement que les autres sur trois points :
- **Après une installation neuve** : `install` laisse une marque quand le paquet n'est pas encore là (il dépend de
  `zimbra-mta` : il ne peut pas l'être). Le premier `configure` qui suit, une fois les paquets posés comme dans « Usage » (à la
  main, ou par le rôle Ansible à son étape `configure`), lance `install --defauts actives` si son paquet est installé, sans
  nommer le module dans `MODULES` (les réponses restent telles qu'écrites) : les limites par défaut tiennent dès le premier
  courrier, et `status` liste le module. Tout `configure` retire la marque, celui d'une mise à jour aussi, qui n'allume jamais le
  module ; le module installé ou non. Un serveur qui ne peut pas le prendre (pas de MTA ici, par exemple) en est averti par une
  ALERT et n'est pas arrêté.
- **Un serveur existant** n'a pas de marque : rien n'ajoute le module à `MODULES`, et le paquet, posé par la ligne apt de la GA,
  est inactif. La console propose de l'allumer.
- **Un module jamais allumé, ou coupé, est laissé tel quel par `configure`.** Il rejoue `install --defauts proposees` pour un
  module allumé (ou à moitié, pour le réparer) et laisse celui que `status` dit inactif (code 3) : `status` dit alors
  « switched off », pas « faulty ». Pour l'allumer, sa propre commande, `fluid-ng-limites-config install`. Un paquet posé après
  le premier `configure` d'une installation neuve est dans ce cas : une commande, pas de surprise.

Son nom n'est pas dans `MODULE_NAMES` : cette liste porte les noms d'avant le renommage et leurs paquets de transition vides.

### OnlyOffice : deux paquets, le Document Server ici ou ailleurs

- **`fluid-ng-office-ds`** : le Document Server, binaires officiels non modifiés. Depuis sa 9.4, la Community tourne
  en mémoire : ni base, ni RabbitMQ, ni Redis. L'arbre est à root hors de `/opt/zimbra`, le service sous un
  utilisateur à lui, jamais zimbra : il ouvre des documents venus de l'extérieur, et ne doit voir ni `localconfig`
  ni les boîtes. Il va sur la machine qui porte le Document Server : le serveur de courrier en `local`, la machine
  office en `distant`. Le nom est à nous : la machine office n'a pas de Zimbra, et les scripts d'installation de
  Zimbra réagissent au nom `zimbra-onlyoffice`.
- **`fluid-ng-office`** : toujours sur le serveur de courrier. La route `/ds/`, le branchement du webmail (son
  adresse, ses secrets), la sonde et le fichier d'état.

**Fichier de réponses du serveur de courrier** :

| Clé | Valeurs | Effet |
|---|---|---|
| `OFFICE` | vide (défaut), `local`, `distant` | vide : pas d'OnlyOffice. `local` : le Document Server sur ce serveur. `distant` : sur une autre machine (« La machine office »). `local` et `distant` exigent `fluid-ng-convert` dans `MODULES` et `CONVERT=oui` (l'aperçu passe d'abord par lui), et le webmail, `fluid-ng-front`, dans lequel l'éditeur s'ouvre |
| `OFFICE_URL` | `https://<nom>[:port]/`, en `distant` | le relais de la machine office, vu de ce serveur. Le nom doit être dans son certificat, et se résoudre depuis ce serveur (`/etc/hosts` ou DNS) : `configure` le refuse sinon, et la route `/ds/` va à l'adresse qu'il a alors (`docs/fluid-ng-office.md`, « La route ne dépend pas du DNS »). Le relais écoute sur 443 ; un autre port, de 1 à 65535, ne sert que derrière une redirection. Le port est récrit sans zéro en tête (`:09443` devient `:9443`), et `:443` est omis. La barre finale est ajoutée si elle manque |
| `OFFICE_CA` | chemin, en `distant` | le certificat du relais de la machine office, épinglé (`proxy_ssl_verify`) par le nginx du serveur de courrier, seul à le lire. Clé absente : `/root/fluid-ng-installer/office-ca.pem`, qui doit exister ; `configure` le remet à root, en 0600, comme le reste de ce répertoire (un certificat copié à la main y arrive souvent en 0644, et `essais/serveur.py` le refuse, I3). Un lien à ce chemin n'est pas suivi : sa cible reste telle quelle, et `check` comme `configure` alertent si elle n'est pas à root en 0600. Un chemin donné ailleurs reste tel quel. Clé vide (`OFFICE_CA=`) : les autorités du système, pour un relais au certificat reconnu |

`OFFICE_URL` et `OFFICE_CA` ne vont qu'avec `OFFICE=distant` : avec `OFFICE` vide ou `local`, la lecture du fichier
les refuse, comme `OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` et `OFFICE_CA_COURRIER`, clés de la machine office.

**`MODULES` et `OFFICE`**, que `check` fait concorder, et que `configure` refuse avant tout changement s'ils ne
concordent pas :
- vide : ni `fluid-ng-office` ni `fluid-ng-office-ds` dans `MODULES` ;
- `local` : les deux ;
- `distant` : `fluid-ng-office` seul.

**Les secrets** ne vont jamais dans le fichier de réponses, ni sur une ligne de commande, sur le modèle
d'`admin-password`. Les commandes ne reçoivent que des chemins.
- **le secret JWT**, partagé entre le Document Server et le webmail : 64 caractères hexadécimaux, tirés là où le
  Document Server s'installe. En `local`, par `configure` ; en `distant`, par l'`install` de la machine office.
  Il est dans `/root/fluid-ng-installer/office-jwt` (0600 root). En `distant`, l'administrateur le copie au même
  chemin sur le serveur de courrier (scp, ou le rôle avec ansible-vault). L'installeur refuse un lien, un fichier
  lisible par d'autres que root, de plus d'une ligne, ou qui n'est pas une ligne de 32 à 1 024 caractères parmi
  `[A-Za-z0-9._~+/=-]`, le jeu de `fluid-ng-office-ds-config`. En `local`, `configure` le tire s'il manque ; en
  `distant`, `check` et `configure` refusent tant qu'il n'est pas copié ;
- **la clé de scellement** est propre au webmail. Elle est tirée par `configure` sur le serveur de courrier,
  dans `/root/fluid-ng-installer/office-scellement` (0600), et ne le quitte pas. Elle doit différer du secret JWT
  (`office.New` le refuse sinon) : `configure` compare les deux dans le shell, jamais sur une ligne de commande, et
  refuse avant tout changement quand elles sont égales ;
- **leurs copies** : `fluid-ng-office-ds-config` recopie le secret JWT dans le réglage du Document Server (0640
  root:fluid-ng-office-ds) ; `fluid-ng-office-config` recopie les deux dans le réglage du webmail (0640
  root:fluid-ng-front) ;
- **changer de secret** : un nouveau fichier, puis `configure` des deux côtés, la machine office d'abord. Le
  Document Server est alors relancé proprement (« La machine office », `upgrade`, pour ce que l'arrêt fait des
  éditions ouvertes).

**Par où le navigateur joint le Document Server : le proxy de Zimbra sur 443**, sous `/ds/`, une route de
`/etc/fluid-ng/nginx.d` posée par `fluid-ng-office`, plutôt que le port 7084 :
- aucun port public de plus : 7084 est dans la plage 7000-7999, que le pare-feu ferme au réseau exprès ;
- une seule origine pour le navigateur, webmail et éditeur : ni CORS, ni politique de contenu élargie ;
- en `distant`, la machine office n'accepte que le ou les serveurs de courrier : le navigateur n'y va jamais.

Le Document Server connaît son préfixe par `X-Forwarded-Prefix`, son hôte par `X-Forwarded-Host` et son schéma par
`X-Forwarded-Proto` (il en prend la première valeur). La route les fixe : `https`, l'hôte de la requête (`$http_host`)
et `/ds`. Les WebSocket de la co-édition passent par le proxy de Zimbra. La route refuse les chemins internes du
Document Server (`info`, `internal`, `docbuilder`…) à tout appelant : ils ne restent joignables qu'en direct sur
127.0.0.1:8000, que sa propre configuration nginx réserve à la boucle locale. Si l'essai du chemin échoue, il faudra
ouvrir 7084 aux clients par une exception du pare-feu, en `local` seulement, et ouvrir la machine office aux usagers en
`distant` : à décider alors.

**Par où le webmail joint le Document Server : son propre nginx, par la boucle locale**, dans les deux modes. Son
adresse du Document Server est `https://<HOSTNAME>/ds`, le nom que l'installeur annonce (`zimbraPublicServiceHostname`),
celui que le navigateur charge. Mais le webmail ne la résout pas : il se connecte à l'adresse que l'installeur lui
donne (`--dial`, plus bas), `127.0.0.1:443`, avec ce nom en SNI et en `Host`. Le nginx de Zimbra choisit alors le
bloc comme pour un navigateur, et `/ds/` mène au Document Server, en direct en `local`, par le relais en `distant`.
Ainsi :
- le webmail ne joint jamais le relais, et seul le nginx du serveur de courrier épingle `OFFICE_CA` ; l'autorité de
  Zimbra suffit au webmail ;
- ni NAT en épingle ni DNS interne en jeu : rien à vérifier dans `check` pour ce chemin.

Ce que l'installeur sait de ce chemin :
- le pare-feu (table `inet fluid_ng`, et celle de la fermeture pendant une mise à jour) laisse passer la boucle avant
  toute autre règle ;
- le proxy écoute 443 sur toutes les adresses : `zimbraIPMode=ipv4`, que l'installeur pose, donne `listen 443` ;
  en `both`, `[::]:443 ipv6only=off` couvre 127.0.0.1. En `ipv6` seul (un serveur installé autrement), l'adresse
  est `[::1]:443`. Le port est `zimbraMailSSLProxyPort` (443 par défaut) : l'installeur les lit sur le serveur ;
- un domaine à `zimbraVirtualIPAddress` a un bloc qui n'écoute que sur cette adresse : par la boucle, son nom
  tomberait sur le bloc par défaut et son certificat. Le nom pris est donc `HOSTNAME`, servi par un bloc à l'écoute
  sur toutes les adresses, comme celui du navigateur.

En `local`, le Document Server, lui, joint le webmail par le résolveur du système : il télécharge le document et
rappelle le webmail sous `https://<HOSTNAME>/ng/`. `check` le permet déjà : `HOSTNAME` doit s'y résoudre en une
adresse que le serveur porte, hors boucle locale (« Ce qu'il faut »). La sonde de `fluid-ng-office-config status` le
vérifie (« check, status, mise à jour »).

**Les flux, en `distant`** :

| De | Vers | Pour |
|---|---|---|
| le navigateur | le serveur de courrier, 443, `/ds/` | l'éditeur : `api.js`, WebSocket |
| le serveur de courrier, son nginx seul | la machine office, 443 (le relais) | `/ds/` relayé, dont les appels du webmail et de la sonde, qui passent par ce nginx : la version (`CommandService`), le résultat d'une édition (l'adresse de téléchargement, refaite sur `https://<HOSTNAME>/ds`) |
| la machine office | le serveur de courrier, 443, sous `/ng/` | le document à éditer, puis le rappel du webmail (accès scellé) |

Sur la machine office, le pare-feu n'ouvre 443 qu'aux adresses d'`OFFICE_CLIENTS`, et le relais refuse les mêmes
chemins internes que `/ds/`. Le Document Server (8000) reste sur la boucle locale, et ne joint rien d'autre que les
serveurs de courrier (« Ce que joint le Document Server », plus bas). Sur le serveur de courrier, rien de plus n'est
ouvert : 443 l'est déjà, et la route y réserve l'API serveur du Document Server à la boucle locale
(`docs/fluid-ng-office.md`, « L'API serveur, à la boucle locale seulement »). La machine office vérifie le certificat
du serveur de courrier (`OFFICE_CA_COURRIER`).

### La machine office : `fluid-ng-installer`, avec `ROLE=office`

**Recommandé : le même installeur, avec un rôle**, plutôt que le rôle Ansible seul.
- Une clé de plus, `ROLE` : `tout` par défaut (le serveur unique d'aujourd'hui), ou `office`.
- Le même outil sert les deux machines : la même lecture du fichier de réponses, les mêmes commandes (`check`,
  `install`, `configure`, `status`, `upgrade`), le même pare-feu (table `inet fluid_ng`, unité), la même source apt et
  le même pin, le même journal.
- Le rôle Ansible prend `fluid_ng_role: office`, et appelle l'installeur comme il le fait déjà. Le rôle seul aurait
  dupliqué le pare-feu, la source apt et les contrôles, sans chemin hors d'Ansible : la documentation et les essais
  partent de l'installeur.
- **Le multiserveur** : `ROLE` en est la porte. D'autres rôles viendront (`mta`, `store`, `proxy`…), chacun avec
  ses étapes. Rien dans `office` ne suppose un seul serveur de courrier : `OFFICE_CLIENTS` est une liste.

**Ses clés** :

| Clé | Valeurs | Effet |
|---|---|---|
| `ROLE` | `office` | cette machine ne porte que le Document Server |
| `OFFICE_URL` | `https://<nom>/`, sans port | son propre nom, tel que les serveurs de courrier le joignent : le certificat du relais est tiré pour lui. Le relais écoute sur 443 |
| `OFFICE_CLIENTS` | adresses IPv4 ou IPv6, `/préfixe` facultatif, séparées par des espaces | les serveurs de courrier admis : le pare-feu leur ouvre 443, et le relais n'accepte qu'elles. Le Document Server peut aussi les joindre (« Ce que joint le Document Server »). Obligatoire |
| `OFFICE_DS_ALLOW` | adresses seules, IPv4 (ou `/32`) ou IPv6 (ou `/128`), facultatif | ce que le Document Server peut joindre en plus d'`OFFICE_CLIENTS` : l'adresse où mène le nom annoncé d'un serveur de courrier, quand ce n'est pas celle d'où il vient (NAT, répartiteur). Une plage est refusée. Ni le pare-feu ni le relais n'en tiennent compte |
| `OFFICE_CA_COURRIER` | chemin, facultatif | l'autorité des certificats des serveurs de courrier, plusieurs dans un même fichier PEM s'il le faut. Le Document Server y télécharge les documents et y rappelle le webmail, en vérifiant le certificat. Sans fichier, les autorités du système |
| `APT_REPOSITORY` | `fluid-ng` (défaut), `non` | `fluid-ng` : notre dépôt, sa clé et son pin, comme sur un serveur de courrier (plus bas). `non` : apt tel que l'administrateur l'a réglé, qui doit porter `fluid-ng-office-ds` (`check` le vérifie). `miroir-zimbra` est refusé : le miroir de Zimbra n'a pas le Document Server |
| `APT_URI`, `FIREWALL` | comme ailleurs | `FIREWALL` obligatoire, sans valeur par défaut (« Pare-feu ») ; `oui`, `non` ou `externe` comme sur un serveur de courrier (« Le pare-feu de la machine office », plus bas) |
| `APT_KEY` | chemin, facultatif | la clé d'essai, pour les essais seulement, comme sur un serveur de courrier (« Dépôt apt ») : posée à la place de la clé embarquée |

Les clés de Zimbra (`HOSTNAME`, `ARCHIVE`, `MODULES`…) et celles du serveur de courrier (`OFFICE`, `OFFICE_CA`) n'y
ont pas de sens : la lecture du fichier les refuse. À l'inverse, sur le serveur de courrier, elle refuse
`OFFICE_CLIENTS`, `OFFICE_DS_ALLOW` et `OFFICE_CA_COURRIER`. `ROLE` ne prend que `tout` ou `office`.

**La source apt de la machine office.** Elle n'a pas de zimbra-core pour porter `zcsngConfigureApt`, ni la copie de
notre clé que porte l'archive. L'installeur écrit donc lui-même les trois fichiers, aux mêmes chemins et dans la même
forme que `zcsngConfigureApt` sur un serveur de courrier :
- la clé, `/etc/apt/keyrings/fluid-ng-apt.asc`, embarquée dans l'installeur. `essais/office.sh` vérifie qu'elle est
  `outils/depot/zcs-ng-apt.asc` telle quelle : une nouvelle clé va dans les deux ;
- la source, `/etc/apt/sources.list.d/fluid-ng.sources` : `APT_URI`, la série de la machine, `main`, amd64,
  `Signed-By` sur cette clé ;
- le pin, `/etc/apt/preferences.d/fluid-ng` : `zimbra-*` et `fluid-ng-*` de l'origine d'`APT_URI` en 1001.
Chaque fichier n'est réécrit que s'il diffère, à root, en 0644. Les fichiers d'avant la GA 152 (`zcs-ng.sources`,
`preferences.d/zcs-ng`, `keyrings/zcs-ng-apt.asc`) sont retirés dans le même passage, la source avant l'écriture
de la nouvelle, et chaque retrait est dit. `apt-get update` suit quand l'un change, ou qu'apt
n'utilise pas encore la source. Une ligne `W:`, `E:` ou `Err:` d'apt sur notre adresse arrête `install` : une
signature refusée n'est qu'un avertissement pour `apt-get update`.

**Ce que joint le Document Server.** Il télécharge les documents sur les serveurs de courrier et y rappelle le
webmail ; rien d'autre sur le réseau ne le concerne. `configure` le borne donc par un drop-in de son unité,
`/etc/systemd/system/fluid-ng-office-ds.service.d/fluid-ng-egress.conf` : `IPAddressDeny=any`, puis `IPAddressAllow=`
pour la boucle locale (`localhost` : le relais, le résolveur de systemd), chaque entrée d'`OFFICE_CLIENTS` et
d'`OFFICE_DS_ALLOW`, et les serveurs de noms de `/etc/resolv.conf` hors boucle (une adresse à zone, `fe80::1%eth0`,
est laissée : `IPAddressAllow` ne la prend pas). systemd le tient dans le cgroup du service, par des programmes BPF :
docservice et chaque x2t qu'il lance, en entrée comme en sortie, avec ou sans le pare-feu (`FIREWALL=non` et `externe` le gardent).
Le pare-feu, lui, ne filtre que l'entrée.
- Ce que ça coûte : une image insérée par son adresse, ailleurs que sur un serveur de courrier, ne se charge pas.
  L'éditeur affiche son erreur de téléchargement. Le noyau jette la connexion sans rendre d'erreur : avec
  `fluid-ng-office-ds` 10.0.0.169-zcsng2, l'utilisateur attend 2 min avant l'erreur. Depuis 10.0.0.169-zcsng3, le
  Document Server refuse lui-même toute image demandée par son adresse, aussitôt et quelle que soit l'adresse
  (`docs/fluid-ng-office-ds.md`, « Les requêtes sortantes ») : le drop-in en est la seconde couche.
- Les serveurs de noms sont relus à chaque `configure` : un `resolv.conf` changé (DHCP, autre résolveur) demande un
  `configure`, sans quoi les noms ne se résolvent plus. `status` le voit : le drop-in n'est plus celui des réponses.
- `status` vérifie que le drop-in est celui des réponses, que systemd l'a lu (`NeedDaemonReload`, `IPAddressDeny`),
  et que le service a démarré après lui (`ActiveEnterTimestamp`) : un Document Server lancé avant tourne sans.

**Ce que fait `ROLE=office`** :
- **`check`** :
  - Ubuntu 22.04 ou 24.04, amd64, et pas de Zimbra ;
  - `hostname -f`, un nom complet ;
  - la mémoire : refus sous `OFFICE_MIN_RAM_MB` (« Mémoire et place ») ;
  - la place : refus sous `OFFICE_MIN_DISK_MB` (« Mémoire et place ») ;
  - 443 libre, sauf s'il est déjà au relais (`fluid-ng-office-ds-relais.service` actif) ;
  - `nginx.service` arrêté : un nginx d'Ubuntu déjà en service tiendrait 80 et 443, et `install` le masque ;
  - `OFFICE_CA_COURRIER`, s'il est donné, lisible et en PEM ;
  - le secret JWT, s'il est déjà là, conforme (plus haut) ;
  - nft, avec `FIREWALL=oui` ;
  - `/sys/fs/cgroup` en cgroup v2, celui d'Ubuntu par défaut : sans lui, systemd ne peut pas borner les connexions
    du Document Server. `check` dit ce qu'il joindra ;
  - avec `APT_REPOSITORY=fluid-ng`, l'index de notre dépôt joint ; avec `non`, une source qui porte
    `fluid-ng-office-ds`, à moins qu'il ne soit déjà installé.
  `OFFICE_CLIENTS` (non vide, chaque entrée une adresse, préfixe compris), `OFFICE_DS_ALLOW` (des adresses seules) et
  `OFFICE_URL` (sans port) sont vérifiés dès la lecture du fichier.
- **`install`**, après `check`, dans cet ordre :
  - la source apt, la clé et le pin (avec `APT_REPOSITORY=fluid-ng`) ;
  - `systemctl mask nginx.service`, puis le paquet `nginx` d'Ubuntu, dans cet ordre : le relais est le nginx
    d'Ubuntu, lancé par l'unité du paquet (`fluid-ng-office-ds-relais.service`), et le masque empêche le
    `postinst` de nginx d'ouvrir son site par défaut sur 80. `fluid-ng-office-ds` ne fait que le suggérer : sur le
    serveur de courrier, il se battrait avec le proxy de Zimbra ;
  - `fluid-ng-office-ds`. Un paquet déjà installé est laissé : `upgrade` le monte ;
  - puis les étapes de `configure`, et `status`.
  Ni archive ni `install.sh`.
- **`configure`** :
  - le secret JWT, tiré s'il manque ;
  - `OFFICE_CLIENTS` écrit dans `/root/fluid-ng-installer/office-clients` (0600), une adresse par ligne, réécrit
    seulement s'il change ;
  - le pare-feu, **avant** le relais : 443 n'est jamais ouvert à tous ;
  - les sorties du Document Server, avant qu'il démarre (« Ce que joint le Document Server ») : le drop-in, réécrit
    seulement s'il change, puis `systemctl daemon-reload`. Un Document Server déjà en marche est alors relancé, son
    arrêt propre rendant les éditions ouvertes au webmail : systemd attache les listes au démarrage du service ;
  - `fluid-ng-office-ds-config install --jwt <office-jwt> --distant --nom <nom d'OFFICE_URL> --clients
    <office-clients> [--ca-courrier <OFFICE_CA_COURRIER>]`. `--clients` est relu à chaque passage : une liste changée
    recharge le relais, sans relancer le Document Server ;
  - puis `status`.
  `configure` ne touche ni à apt ni aux paquets.
- **Le pare-feu de la machine office** : la même table `inet fluid_ng`, le même fichier et la même unité que sur un
  serveur de courrier, d'autres règles. La boucle locale et les connexions établies passent ; 443 est ouvert aux
  adresses d'`OFFICE_CLIENTS`, IPv4 et IPv6 à part ; 443 et 8000 sont fermés au reste. Le Document Server n'écoute
  que sur la boucle, et 8000 est fermé quand même. `FIREWALL=non` retire la table et l'unité : seul le relais filtre
  alors, par sa propre liste, et `status` le dit, puis ce que doit faire un pare-feu, avec la fin de la ligne
  d'`externe` : « FIREWALL=non : aucune table ici ; votre pare-feu doit n'ouvrir 443 qu'à OFFICE_CLIENTS
  (<adresses>) et fermer 8000 au réseau. » `FIREWALL=externe` les retire de même (« pare-feu : retiré (FIREWALL=externe) »), et
  `configure` puis `status` disent à chaque passage ce que doit faire le pare-feu en amont, sans le vérifier :
  « pare-feu : externe (déclaré) : en amont, n'ouvrir 443 qu'à OFFICE_CLIENTS (<adresses>) et fermer 8000 au
  réseau ». Le relais garde sa propre liste.
- **`status`** : celui de `fluid-ng-office-ds-config`, avec le chemin du certificat du relais, son empreinte SHA-256 et
  sa fin de validité. L'administrateur copie ce certificat dans `OFFICE_CA` sur chaque serveur de courrier (à root,
  en 0600), et compare l'empreinte. Il dit aussi ce que joint le Document Server. Un défaut du Document Server, un mode autre que
  `distant`, un pare-feu qui n'ouvre 443 à aucun serveur de courrier, ou des sorties qui ne tiennent pas (le
  drop-in absent ou différent des réponses, pas lu par systemd, ou plus récent que le démarrage du service) font
  échouer `status`.
- **`upgrade`** : l'index d'apt relu (avec `fluid-ng`, la source, la clé et le pin réécrits s'il le faut), la montée de
  nos paquets (`repo_up`, écrite pour servir hors d'une GA), puis `status`. Le `postinst` de `fluid-ng-office-ds`
  relance le module en service. `repo_up` ne prend que nos paquets dont le candidat est en priorité 1001 ou plus :
  avec `APT_REPOSITORY=non`, il faut une préférence de l'administrateur à ce niveau sur la source qui porte
  `fluid-ng-office-ds`, sans quoi `upgrade` ne monte rien. Pas de `prepare-upgrade` ni de `reopen`, refusés : le
  Document Server n'a pas de GA. Une co-édition ouverte pendant la montée est
  coupée. L'arrêt propre du Document Server envoie au webmail, pour chaque document ouvert, un rappel de fin d'édition
  (état 2), qui l'enregistre : une trentaine de secondes avec des éditions ouvertes. Un rappel refusé (HTTP 429 ou 5xx)
  est repris trois fois (1, 2 puis 4 s) ; ensuite, l'édition est gardée dans le stockage du Document Server. Une
  réouverture du même document la reprend, et sa fermeture l'enregistre : elle revient d'elle-même au webmail, sauf si
  le webmail la refuse.

**Le certificat du relais** : `fluid-ng-office-ds-config install --distant --nom <nom>` en tire un, autosigné, pour
ce nom (SAN DNS, ou IP si le nom est une adresse). Il le garde d'une installation à l'autre tant que le nom ne
change pas. Un certificat fourni par l'administrateur (PKI interne) viendra plus tard.

### Les paquets office : ce que l'installeur appelle

**`fluid-ng-office-ds-config install|status|remove`**, sur la machine du Document Server :
- `install --jwt FICHIER [--distant --nom NOM --clients FICHIER] [--ca-courrier FICHIER]` :
  - `--jwt` : une ligne d'au moins 32 caractères ;
  - `--clients` : une entrée par ligne ; lignes vides et commentaires ignorés. Une entrée invalide, ou aucune :
    code 2, rien de changé ;
  - `--ca-courrier` : en `local`, l'autorité de Zimbra par défaut ;
- `status` : `service=actif|inactif`, `sante=oui|non`, `mode=local|distant`, `relais=actif|inactif|absent` ; en
  `distant`, `certificat=<chemin>` et `empreinte=<sha256>` ; `marqueur=oui|non`. Pas de fichier d'état : la console
  lit celui de `fluid-ng-office`.

**`fluid-ng-office-config install|status|remove`**, sur le serveur de courrier :
- `install --mode local|distant --jwt FICHIER --scellement FICHIER --dial ADRESSE:PORT [--url OFFICE_URL] [--ca
  OFFICE_CA]` :
  - en `local`, `/ds/` mène à 127.0.0.1:8000 ; en `distant`, au relais d'`OFFICE_URL`, à l'adresse que son nom a
    à cet `install`, le nom en SNI et vérifié (`proxy_ssl_verify` sur `OFFICE_CA`). Ainsi le proxy de Zimbra
    recharge quoi que devienne ce nom, et une machine office absente ne fait répondre que `/ds/`, en 502. Un nom
    sans adresse est refusé avant tout changement (code 3) ;
  - il écrit les réglages OnlyOffice du webmail : l'adresse `https://<HOSTNAME>/ds` dans les deux modes, et
    `--dial`, l'adresse et le port où le webmail se connecte pour la joindre : une adresse IP littérale, jamais un
    nom, puisqu'il s'agit d'éviter le DNS (`127.0.0.1:443`, ou `[::1]:443`, plus haut). Le webmail la reçoit dans
    `FRONT_OFFICE_DIAL` (son option `-office-dial`), admis seulement avec les autres réglages `FRONT_OFFICE*`. Le
    résultat d'une édition, dont le Document Server donne l'adresse, est téléchargé sur `https://<HOSTNAME>/ds` : le
    webmail n'en garde que le chemin sous `cache/files/` et sa requête. Ainsi il ne joint que cette adresse, quoi
    que le Document Server écrive. Puis `fluid-ng-office-config` rejoue `fluid-ng-front-config install` : le webmail doit
    être installé (code 3 sinon) ;
  - un Document Server injoignable, ou qui refuse le secret, ne le fait pas échouer : en `distant`, la machine
    office peut venir après. Il rend 0, le dit, et `status` le porte ;
- `status` : `installe=oui|non`, `mode`, `route=posee|absente`, `front=regle|absent`,
  `sante=joint|injoignable|secret_refuse`, `version` (vide si inconnue), en `distant` `adresse_relais` (l'adresse
  de la route), `marqueur=oui|non`. Code 0 si tout est posé et `sante=joint`, 1 sinon ou sur une `ALERT` (en
  `distant` : le nom ne mène plus à l'adresse de la route), 3 hors service ;
- `remove` : les réglages du webmail vidés, la route et les copies des secrets retirées, `installe` à `false`.

**Les codes de sortie**, ceux de `fluid-ng-eas` : 0 fait ou sain, 1 échec ou partiel, 2 usage ou valeur refusée, 3
prérequis absent ou hors service, 4 nginx refuse (la configuration d'avant remise), 5 le Document Server ne répond
pas.

### Ordre dans `configure`, sur le serveur de courrier

Avant tout changement, la concordance, en `distant` le nom d'`OFFICE_URL` qui mène à une adresse (refusé en le
nommant sinon), le secret JWT (en `distant`, copié et conforme), la clé de scellement si elle est là, et
`OFFICE_CA` en PEM. Puis les réglages de Zimbra comme sans OnlyOffice, les secrets qui manquent (le JWT en
`local`, la clé de scellement), `OFFICE_CA` remis à root en 0600 quand c'est le chemin par défaut et qu'il ne l'est
pas (« OnlyOffice : OFFICE_CA (…) remis à root, en 0600, … (il était …) »), et les modules : la console, fluid-ng-convert, le webmail, puis :
- en `local`, `fluid-ng-office-ds-config install --jwt <office-jwt>`, pour que la sonde de `fluid-ng-office` dise déjà
  « joint » ;
- `fluid-ng-office-config install --mode <OFFICE> --jwt <office-jwt> --scellement <office-scellement> --dial
  127.0.0.1:<port> --nom <HOSTNAME>`, avec `--url <OFFICE_URL> --ca <OFFICE_CA>` en `distant` (`--ca ''` pour
  `OFFICE_CA=`). Le port est `zimbraMailSSLProxyPort` du serveur, 443 par défaut ; ailleurs qu'en 443, `--nom` le
  porte (`<HOSTNAME>:8443`). En `zimbraIPMode=ipv6`, `--dial [::1]:<port>`.

Puis les autres modules, dans l'ordre de `MODULES`. Le webmail passe avant fluid-ng-office, qui écrit ses réglages,
et après fluid-ng-convert, dont il prend le socket à son installation. Chaque `-config install` tourne en umask 022.

### Mémoire et place

Des constantes de l'installeur, pas des clés, comme `CONVERT_RAM_MB` pour fluid-ng-convert :
- **`OFFICE_RAM_MB=3072`** : le `MemoryMax` du service `fluid-ng-office-ds`. C'est un plafond, pas une réservation.
  Mesuré : 250 à 280 Mo au repos, 680 Mo au plus fort de trois conversions (environ 300 Mo par conversion, polices
  comprises), 976 Mo pour trois documents co-édités. Le plafond fixe le nombre de documents qu'on peut éditer en
  même temps. Le Document Server n'en admet en édition que (tas − 256 Mio) / 37,5 Mio, arrondi en dessous ;
  au-delà, ils s'ouvrent en lecture seule. Ce seuil ne se règle pas. Node prend pour tas à peu près la moitié du
  plafond, d'où, mesuré :

  | `MemoryMax` | documents distincts en édition |
  |---|---|
  | 1 Gio | 7 |
  | 2 Gio | 21 |
  | 3 Gio | 35 |
  | 4 Gio | 48 |

  Les co-éditeurs d'un même document ne comptent pas. Pour plus, l'administrateur monte le plafond :
  `systemctl edit fluid-ng-office-ds`, `MemoryMax=…`. Quand la mémoire manque, le noyau tue la conversion en cours
  (x2t), pas le service : seule cette conversion échoue ;
- **`OFFICE_MIN_RAM_MB=4096`** : ce plafond, plus 1 Gio pour le système et le relais.
  - en `ROLE=office`, `check` refuse en dessous, comme il refuse sous `MIN_RAM_MB` pour Zimbra ;
  - en `local`, `check` alerte sous `MIN_RAM_MB` + `CONVERT_RAM_MB` + `OFFICE_RAM_MB`, sans refuser : la marge du
    système est déjà dans `MIN_RAM_MB` ;
- **`OFFICE_MIN_DISK_MB=5120`** : la place libre là où va le Document Server. L'arbre fait 1,7 Gio ; s'y ajoutent
  les polices générées à l'installation, le cache des sessions, et le paquet (environ 720 Mo) dans le cache d'apt.
  `check` refuse en dessous, en `ROLE=office` comme en `local`. La place n'est pas un plafond souple comme la
  mémoire : dpkg ne la vérifie pas avant de déballer l'arbre, une mise à jour en demande 4,7 Gio au plus fort, et un
  disque plein en plein déballage laisse le paquet à moitié configuré, à côté de Zimbra. Elle se compte sur `/usr`,
  et sur `/var/cache/apt` s'il est sur un autre système de fichiers.

### check, status, mise à jour, sur le serveur de courrier

- **`check`** :
  - avec `OFFICE` : `CONVERT=oui`, et `MODULES` qui concorde (plus haut) ;
  - en `local` : la mémoire (une alerte) et la place (un refus), plus haut ;
  - en `distant` : `OFFICE_URL` en https et son nom résolu (un refus sinon, que `configure` répète), `OFFICE_CA`
    lisible et en PEM (ou vide), le fichier du secret JWT conforme. `OFFICE_CA` au chemin par défaut, mais pas à root
    en 0600, est dit, sans refus : `configure` l'y remettra ; un lien à ce chemin vers un fichier qui n'est pas à root
    en 0600 est une alerte. Puis `<OFFICE_URL>healthcheck`, avec `OFFICE_CA` : cette sonde n'est qu'une alerte, la
    machine office peut venir après ;
  - le secret JWT et la clé de scellement, s'ils sont là, conformes.
- **`status`**, et le fichier d'état :
  - `fluid-ng-office-config status` : la route, le webmail réglé, la sonde (`sante`) et la version. La version vient
    de `CommandService`, signée du secret JWT : le même appel prouve que les deux côtés ont le même secret. La sonde
    passe par `https://<HOSTNAME>/ds/`. En `local`, si le Document Server répond en direct mais pas par ce nom, une
    ALERT le dit : il ne joindrait pas le webmail ;
  - en `local`, `fluid-ng-office-ds-config status` en plus.
  L'installeur en redit les lignes `mode`, `route`, `front`, `sante`, `version` et `adresse_relais`, les lignes
  `ALERT` et `erreur`, et l'empreinte du certificat épinglé. En `local`, un défaut fait échouer `status`, comme
  pour tout module de ce serveur. En `distant`, c'est une ALERT : le courrier n'en dépend pas. Elle dit « en
  défaut » quand la machine office n'est pas jointe, « en alerte » quand elle l'est mais que `fluid-ng-office` a une
  `ALERT` à lui.
  Un des deux modules dont `/usr/sbin/<module>-config` manque n'est pas lancé :
  - sur la route de zcsplus, `upgrade` le pose après `install.sh`, et la ligne le dit comme pour les autres modules
    (« module <module> : paquet absent ; route de zcsplus… »), sans faute ;
  - ailleurs, en `local`, « module <module> : en défaut (/usr/sbin/<module>-config manque) » fait échouer `status` ;
  - en `distant`, c'est l'ALERT « fluid-ng-office absent (/usr/sbin/fluid-ng-office-config manque) : pas d'édition ».
- **Mise à jour du serveur de courrier** : `fluid-ng-office-ds` (en `local`) et `fluid-ng-office` sont à nous, dans le
  dépôt. La montée les prend, et `configure` rejoue leur installation. La machine office se met à jour par son
  propre `upgrade`, dans sa propre fenêtre, avant ou après : le webmail supporte un Document Server absent
  (l'éditeur le dit, rien n'est perdu).
- La version du Document Server elle-même suit la règle du paquet : l'archive officielle, son SHA-256 épinglé, et
  la règle des 8 jours.

### Ce que la console lit

La console ne sonde que la boucle locale. Les modules écrivent leur état, et elle le lit. En `distant`,
c'est la sonde du serveur de courrier qui joint la machine office, jamais la console.

- **Un fichier par module** : `/var/lib/<module>/etat.json`, pour `fluid-ng-office` et `fluid-ng-convert`. Il est au
  groupe fluid-ng-admin, en 0640, et à root ou à l'utilisateur du module. Il est écrit par renommage, pour ne jamais
  être lu à moitié.
- **Le répertoire est la marque du paquet** : le paquet crée `/var/lib/<module>/`, à root et au groupe fluid-ng-admin,
  en 0750 (ou 2750, pour que le fichier hérite du groupe), et son retrait l'efface. La console ne lance pas dpkg : elle regarde le répertoire. Le groupe
  fluid-ng-admin vient du paquet de la console. Si celui-ci arrive après le module, `<module>-config install`, que
  `configure` rejoue après la console, rend le groupe au répertoire.
- **La cadence** : une minuterie du module, toutes les 60 s, et chaque `<module>-config status`. La console affiche
  l'âge (`verifie_a`) et tient pour périmé un état de plus de trois minutes. `sante_depuis` est l'heure du dernier
  changement d'état : elle passe d'une écriture à la suivante.
- **Les champs communs** : `format` (1), `module`, `verifie_a`, `installe`. Toute heure est en UTC, ISO 8601, à la
  seconde, avec `Z` : `2026-11-09T21:04:05Z`. Cela vaut pour `verifie_a`, `sante_depuis` et `derniere_erreur.a`.
  `installe` dit si le module est en service : `true` après `<module>-config install`. `<module>-config remove`
  écrit un dernier fichier, `installe` à `false`, puis arrête la minuterie.
- **Pour `fluid-ng-office`**, le seul fichier d'OnlyOffice : `fluid-ng-office-ds` n'en tient pas. Sa sonde tourne en
  root sur le serveur de courrier, parce qu'elle signe avec le secret JWT :
  - `mode` : `local` ou `distant` ;
  - `adresse` : `OFFICE_URL`, ou `http://127.0.0.1:8000/` en `local`. Jamais de secret ;
  - `adresse_publique` : celle du navigateur, `https://<serveur>/ds/` ;
  - `route` : `posee` ou `absente` ; `front` : `regle` ou `absent`, comme les lignes de son `status` ;
  - `version` : la chaîne que rend la commande `version` du Document Server, telle quelle (`10.0.0.169`), ou vide
    si inconnue ;
  - `sante` : `joint`, `injoignable` ou `secret_refuse`, avec `sante_depuis`. La sonde fait `healthcheck`, puis la
    commande `version` signée : `secret_refuse` quand le Document Server répond mais refuse le jeton, `injoignable`
    dans tous les autres cas, un refus TLS compris, avec la raison dans `erreur` ;
  - `empreinte` : en `distant`, le SHA-256 du certificat épinglé dans `OFFICE_CA`, 64 caractères hexadécimaux en
    minuscules, sans deux-points. L'administrateur la compare à celle que donne `status` sur la machine office. Vide
    en `local`, ou sans `OFFICE_CA` ;
  - `jwt_present`, `scellement_present` : vrais si la copie que lit le webmail (0640 root:fluid-ng-front) existe, est
    lisible et a 32 caractères ou plus. Jamais la valeur, ni une empreinte. Un scellement égal au secret JWT va
    dans `erreur` ;
  - `erreur` : un texte court, ou vide.
  Pas de champ pour la marque du paquet : c'est le répertoire.
- **Pour `fluid-ng-convert`**, que le module fixe : `en_marche`, `file_attente`, et `derniere_erreur` (`texte`, `a`) ou
  `null`.
- **Ce que la console en dit** :
  - pas de répertoire : « non installé » ;
  - le répertoire sans fichier : « jamais vérifié ». Le paquet est là, mais le module n'a jamais été mis en
    service, ou pas encore sondé ;
  - `installe` à `false` : « installé, hors service » ;
  - `installe` à `true` : l'état complet. Il est « périmé » au-delà de trois minutes.

### Essais du chemin office

`installeur/essais/office.sh <travail>`, le 2026-11-11, en conteneur jammy : 114 contrôles, tous conformes. Le
2026-11-12, avec les sorties du Document Server : 156 contrôles, tous conformes ; le même essai contre l'installeur
d'avant échoue sur les 24 contrôles nouveaux, et sur eux seuls.
- Sur le poste : la clé que l'installeur embarque est `outils/depot/zcs-ng-apt.asc` telle quelle.
- `ROLE=office`, contre des paquets factices que dpkg installe pour de vrai depuis un dépôt en fichiers, et le vrai
  nftables :
  - les refus de lecture : une clé de Zimbra ou `OFFICE`, un `ROLE` inconnu, `FIREWALL` absent (les trois valeurs
    dites en mots de la machine office), `OFFICE_CLIENTS` absent ou faux (une
    adresse IPv4 fausse, une plage IPv6 en /129), `OFFICE_URL` avec un port, le miroir de Zimbra, une plage IPv4 ou
    IPv6 ou une adresse fausse dans `OFFICE_DS_ALLOW` ;
  - les refus de `check` : aucune source qui porte le Document Server, 443 pris (accepté quand c'est le relais),
    `nginx.service` en marche, Zimbra présent, un secret JWT lisible de tous ou trop court, `OFFICE_CA_COURRIER`
    absent ;
  - `install` avec `APT_REPOSITORY=non` : `nginx.service` masqué avant le `postinst` de nginx, le secret tiré (64
    caractères hexadécimaux, 0600), la liste des clients, les arguments de `fluid-ng-office-ds-config`, le pare-feu en
    place avant lui et ses règles ; le drop-in des sorties du Document Server, mot pour mot, `daemon-reload` avant
    `fluid-ng-office-ds-config install`, sans relance du service qui n'était pas en marche, les serveurs de noms hors
    boucle et sans zone, une fois chacun. Rejoué, rien ne change, le drop-in compris ;
  - `configure` avec un serveur de courrier de plus : le drop-in réécrit, le Document Server en marche relancé avant
    `fluid-ng-office-ds-config install` ; `status` en marche, puis ses défauts (le Document Server, le mode `local`, le
    pare-feu absent ; le drop-in retouché, pas lu par systemd, plus récent que le démarrage du service, absent),
    chacun remis par `configure` ou une relance ; `OFFICE_DS_ALLOW` ajouté au drop-in seul, puis retiré ;
    `FIREWALL=non`, le drop-in gardé ; `FIREWALL=externe`, la table retirée sur sa propre ligne, la ligne déclarée
    dite par `configure` et par `status`, sans faute, le drop-in gardé ; puis de nouveau `oui` ;
  - `upgrade` : `fluid-ng-office-ds` monté par `repo_up`, son `postinst` lancé en mise à jour ; rejoué, plus rien en
    retard. `prepare-upgrade` et `reopen` refusés ;
  - `APT_REPOSITORY=fluid-ng`, contre un index non signé servi en http : `check` le joint, `install` écrit la clé, la
    source et le pin, puis s'arrête sur le refus d'apt.
- Le serveur de courrier, sur un Zimbra factice :
  - les refus de lecture et de concordance, `configure` compris, qui refuse avant tout changement, dont un port
    d'`OFFICE_URL` à 0, à 65536 ou vide, et `OFFICE_DS_ALLOW`, clé de la machine office ;
  - `local` : l'alerte de mémoire ; les deux secrets tirés et différents ; l'ordre des modules et leurs arguments ; le
    rejeu, qui garde les secrets ; `status`, qui échoue sur un défaut de l'un ou l'autre module et redit leurs lignes
    `ALERT` et `erreur` ; le proxy sur 8443 en IPv6 (`--dial [::1]:8443`) ; une clé de scellement égale au secret
    JWT, un secret lisible de tous, une clé de deux lignes, refusés ;
  - `distant` : le secret JWT ou le certificat du relais manquant, puis un nom d'`OFFICE_URL` sans adresse (nommé),
    refusés avant tout changement ; la sonde
    `healthcheck` d'un relais factice, avec `OFFICE_CA`, puis avec `:09443`, récrit `:9443`, et `:65535`, admis ;
    `--url` normalisée, et aucun appel du Document Server ; un défaut de `fluid-ng-office` qui n'est qu'une alerte ;
    `OFFICE_CA=`, qui donne `--ca ''`, et une sonde sans l'autorité, qui n'est qu'une alerte.
- Aucun secret dans le journal de l'installeur, dans ce qu'il a dit, ni dans les appels des faux.

L'essai a trouvé un défaut, corrigé : le pare-feu écrivait dans `/etc/fluid-ng` sans le créer. Sur un serveur de
courrier, `zimbra-proxy` le livre ; la machine office n'en a pas. Reste la VM : les vrais paquets, le relais joint
depuis le serveur de courrier, l'édition par `/ds/`, et `apt-get -s install fluid-ng-office-ds` sur chaque série.

### Questions ouvertes

- **Les paquets** :
  - l'essai du chemin `/ds/` par le proxy de Zimbra : chemin virtuel, WebSocket ;
  - la place, mesurée sur VM (5 120 Mo retenus d'ici là) ;
  - un certificat du relais fourni par l'administrateur.
- **L'installeur** : la source apt et le pin de la machine office sont tranchés (« La source apt de la machine
  office ») ; leur chemin réussi, contre notre dépôt signé, reste à voir sur VM : l'essai en conteneur n'a pas la clé
  privée, et n'y voit que le refus d'un index non signé.
- **Le rôle Ansible** : `fluid_ng_role: office`, qui appellera l'installeur avec `ROLE=office`, reste à écrire.
- **Le webmail** : le fichier de réglages OnlyOffice du webmail (les lignes `FRONT_OFFICE*` que `fluid-ng-office-config`
  écrit) : l'adresse `https://<HOSTNAME>/ds`, `FRONT_OFFICE_DIAL`, l'adresse du webmail vue du Document Server,
  les chemins des deux secrets.
- **À décider** : ouvrir 7084, seulement si le chemin par 443 échoue.

## Ce qui n'y est pas encore

- signature de l'archive, en plus de l'empreinte ;
- installation sur plusieurs serveurs ;
- OnlyOffice : codé et essayé en conteneur (« Conception : fluid-ng-convert et OnlyOffice »), pas encore sur VM ; le
  rôle Ansible de la machine office reste à écrire ;
- le certificat : l'installeur garde celui que Zimbra signe lui-même à l'installation. Un certificat reconnu se pose
  par `zmcertmgr`, puis `configure` pour HSTS ;
- migration depuis zcsplus : la route est écrite (« zcsplus vers Fluid-NG »), pas encore essayée.
