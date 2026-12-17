# fluid-ng-2fa

La double authentification de Fluid-NG sur Zimbra FOSS : l'extension mailboxd libre de Maldua (BTACTIC), construite
avec nos correctifs, qui tient la place de l'extension de la Network Edition quand un serveur passe en FOSS. Le
paquet, l'arbre et la commande portent le nom `fluid-ng-2fa`. Le README du paquet installé renvoie encore à cette page sous son ancien nom, `zcs-ng-2fa.md`.

Une extension mailboxd s'écrit en Java : le code doit tourner dans mailboxd, qui enregistre la fabrique de double
authentification (`TwoFactorAuth.setFactory`) et ses requêtes SOAP. C'est le seul cas où Java est admis. Nous ne
l'écrivons pas : nous construisons celle de Maldua, avec nos correctifs. La source du paquet est livrée avec lui, sous `usr/share/doc/fluid-ng-2fa/source/`.

## Source et licence

| Point | Valeur |
|---|---|
| Dépôt | `https://github.com/maldua-suite/zimbra-maldua-2fa` |
| Version | tag `v0.9.5` (objet `78154e39…`, non signé), commit `b4b882a8d4ce44ff8d4168d5f33954fbc66448c8` du 2025-05-14, arbre `7b5f7e9c…` |
| Source épinglée | `git archive` du commit, chemins `extension`, `README.md`, `VERSION` : SHA-256 `25b1ffcb…07b49b1` |
| Licence de l'extension | GPL-2 seule (« version 2 of the License »), dans l'en-tête de chaque fichier Java et dans le README ; copyright BTACTIC 2023 et Zimbra 2008-2014 |
| Zimlet d'administration, module QR | GPL-2 ou ultérieure ; `qrcode.js` sous MIT. Ni l'un ni l'autre ne sont livrés |

Le dépôt de Maldua n'a pas de fichier `LICENSE` : la licence se lit dans les en-têtes, vérifiés un par un. Le paquet
livre la source correspondante (le tar épinglé et nos correctifs, sous `/usr/share/doc/fluid-ng-2fa/source/`) : la
GPL-2 est respectée par le paquet lui-même, sans dépendre de la disponibilité de GitHub.

## Construction

Le jar se construit ainsi :

1. le tag de Maldua vise le commit épinglé, et l'archive de ce commit a l'empreinte épinglée ;
2. nos correctifs s'appliquent, chacun épinglé par son SHA-256 ;
3. les jars du classpath viennent de l'archive 10.1.21, chacun comparé à son empreinte ;
4. la compilation tourne dans une image `eclipse-temurin` (JDK 17) épinglée par digest, **sans réseau**, avec
   `-proc:none` (aucun processeur d'annotations du classpath ne s'exécute), `-implicit:none` et `--release 17`,
   fichiers et classpath triés ;
5. le jar est assemblé avec son manifeste en tête, ses entrées triées et non compressées, à la date du commit : il ne
   dépend que des classes ;
6. le `.deb` reçoit un rapport JSON et une SBOM CycloneDX.

Deux constructions donnent les mêmes octets. La source du paquet est livrée avec lui, sous
`usr/share/doc/fluid-ng-2fa/source/` : le tar de Maldua et nos correctifs.

**Le classpath.** Aucun jar n'est livré : sur le serveur, ce sont ceux de Zimbra 10.1.21. Leurs versions ne se
choisissent donc pas. Le jar se compile avec les seuls jars dont une classe est lue, et donne les mêmes classes avec
tous les jars de `/opt/zimbra/lib/jars`.

## Ce que fait le paquet

| Point | Choix |
|---|---|
| Paquet | `fluid-ng-2fa_<version>_all.deb` : un jar, donc `all`, pour Ubuntu 22.04 et 24.04 |
| Dépendance | `zimbra-store (>= 10.1.21~), zimbra-store (<< 10.1.22~)` : le jar est compilé contre la 10.1.21. Une base nouvelle fait apparaître un retrait à la simulation de `prepare-upgrade`, avant tout arrêt, au lieu d'un jar qui ne se charge plus. Et `zimbra-common-core-jar` à la version qui porte la politique de verrouillage des codes. |
| Jar | `/usr/lib/fluid-ng-2fa/zetatwofactorauth.jar`, root, 0644 |
| Visible de mailboxd | `/opt/zimbra/lib/ext/fluid-ng-2fa/zetatwofactorauth.jar`, un **lien** vers le jar, posé par `fluid-ng-2fa-config install` |
| Commande | `/usr/sbin/fluid-ng-2fa-config install\|status\|remove` |
| Configuration | `/etc/fluid-ng-2fa/fluid-ng-2fa.conf` : le port d'administration de la sonde, rien d'autre |
| État | `/var/lib/fluid-ng-2fa/ecartes/` (root, 0700) : les extensions écartées, gardées même à la purge |
| Accès | `zimbraFeatureTwoFactorAuthAvailable` sur le compte ou sa classe de service ; `zimbraFeatureTwoFactorAuthRequired` pour l'imposer |
| Verrouillage | `zimbraTwoFactorAuthLockoutMaxFailures` (10 par défaut) compte les codes faux, seulement avec `zimbraPasswordLockoutEnabled` à TRUE ; l'installeur pose les deux sur chaque administrateur |
| Non livrés | la zimlet d'administration, le module QR, `zetatotp` |

### Pourquoi un lien, et qui l'écrit

mailboxd charge chaque sous-répertoire de `/opt/zimbra/lib/ext` dans son propre chargeur de classes, et y lit
`Zimbra-Extension-Class` dans le manifeste des jars. Le chargeur suit les liens.

`zmfixperms -extended` rend à l'utilisateur `zimbra` tout `/opt/zimbra/lib`, donc tous les répertoires de `lib/ext` :
un jar posé là deviendrait remplaçable par `zimbra`. Le jar vit donc dans `/usr/lib/fluid-ng-2fa`, à root, hors de
portée de `zmfixperms` ; `lib/ext` n'en reçoit qu'un lien, et `chown -R` ne suit pas les liens.

Root n'écrit dans `lib/ext` que si toute la chaîne `/opt`, `/opt/zimbra`, `/opt/zimbra/lib`, `/opt/zimbra/lib/ext`
est à root, sans lien ni écriture pour le groupe et les autres. Sinon (après un `-extended`), c'est `zimbra` qui pose
ou retire le lien : il possède déjà ce répertoire. Root ne fait jamais `chmod` ni `chown` sous `/opt/zimbra`.

Le répertoire `lib/ext/fluid-ng-2fa` ne contient que le lien : tout fichier qui s'y trouverait entrerait dans le
chargeur de l'extension, et `install` le retire.

## Mise en service

Le `.deb` s'installe avec Zimbra arrêté, et une première installation n'active rien. L'installeur appelle ensuite,
après `zmsetup` :

```sh
/usr/sbin/fluid-ng-2fa-config install [--sans-redemarrage] [--ecarter-autre] [--port-admin N]
```

Puis, pour offrir la double authentification aux comptes d'une classe de service :

```sh
zmprov mc default zimbraFeatureTwoFactorAuthAvailable TRUE
```

`install` pose le lien, relance mailboxd sous `zimbra` (borné à 600 s) et attend que l'extension réponde (180 s). La
sonde envoie, sans identifiants, une requête d'administration que seule une extension de double authentification
enregistre (`GetClearTwoFactorAuthDataStatusRequest`) sur `https://127.0.0.1:7071/service/admin/soap` :
`AUTH_REQUIRED` veut dire chargée, `UNKNOWN_DOCUMENT` absente. Le cœur FOSS n'enregistre aucune des requêtes de double
authentification. La sonde tourne sous `nobody`, bornée, sans `.curlrc`.

La relance de mailboxd coupe le webmail et SOAP une à deux minutes. Avec `--sans-redemarrage`, ou mailboxd arrêté,
`install` pose le lien et s'arrête : l'extension vaudra au prochain démarrage.

**Rien ne change, rien n'est relancé.** Après chaque relance réussie, `install` range l'empreinte SHA-256 du jar chargé
dans `/var/lib/fluid-ng-2fa/chargee` (root, 0600). Un `install` suivant ne relance mailboxd que si quelque chose
change : le lien n'était pas en place, une autre extension a été écartée, le jar n'est plus celui chargé, ou la sonde
ne voit pas l'extension. Sinon, il dit « déjà actif : même jar, extension chargée, mailboxd non relancé ». C'est ce
qui permet à l'installeur de rejouer l'install de chaque module à chaque `configure` sans couper le webmail. `remove`,
un chargement raté et la purge oublient l'empreinte.

Une mise à jour du paquet relance un module actif dont le jar change ; la réinstallation du même jar ne relance rien.
Le lien fait foi : un module retiré ne revient pas.

| Code | `install` | `remove` | `status` |
|---|---|---|---|
| 0 | Fait | Fait | Lien en place, pas d'autre extension, chargée, `coeur` autre que `non` |
| 1 | Échec | Lien non retiré, ou relance ratée | État partiel, ou `coeur=non` (sauf extension absente : 3) |
| 2 | Usage, ou valeur refusée | Usage | |
| 3 | Prérequis absent | | Absente |
| 4 | Une autre extension de double authentification est présente | | |
| 5 | Relancé sans charger l'extension : état d'avant remis, mailboxd relancé de nouveau | | |

`status` dit aussi `coeur=oui` si le `zimbrastore.jar` installé a la méthode de verrouillage dont dépend le paquet,
`coeur=non` s'il ne l'a pas, `coeur=inconnue` s'il ne peut pas le lire (il faut `python3` avec sa bibliothèque
standard).

`install` refuse de côtoyer une autre extension (`lib/ext/twofactorauth/*`, ou un `zimbratwofactorauth*.jar` ou
`zetatwofactorauth*.jar` ailleurs) : les deux enregistreraient les mêmes requêtes et la même fabrique, et la dernière
chargée gagnerait. `--ecarter-autre` la déplace dans `/var/lib/fluid-ng-2fa/ecartes/<date>/`.

### `remove`

Sans extension, la fabrique du cœur FOSS (`TwoFactorAuthUnavailable`) répond que la double authentification n'est pas
requise : **les comptes entrent avec leur seul mot de passe**, y compris ceux où elle est imposée. Les enrôlements
restent dans LDAP et reviennent avec `install`. `remove` n'est donc pas une coupure de sûreté : c'est le contraire.
`remove`, `dpkg --remove` et le README le disent.

## Le protocole SOAP exposé

La connexion ne dépend pas de l'extension : c'est `Auth` du cœur FOSS. Après le mot de passe, un compte à double
authentification reçoit un jeton provisoire (usage `TWO_FACTOR_AUTH`) ; le second `AuthRequest` porte ce jeton et
`twoFactorCode`, et éventuellement `trustedDevice` et `deviceId`. Le webmail Fluid-NG le parle déjà.

Requêtes enregistrées, `urn:zimbraAccount` : `EnableTwoFactorAuth`, `DisableTwoFactorAuth`,
`CreateAppSpecificPassword`, `RevokeAppSpecificPassword`, `GetAppSpecificPasswords`, `GetScratchCodes`,
`GenerateScratchCodes`, `GetTrustedDevices`, `RevokeTrustedDevice`, `RevokeOtherTrustedDevices`,
`SendTwoFactorAuthCode`. `urn:zimbraAdmin` : `ClearTwoFactorAuthData`, `DisableTwoFactorAuth`,
`GetClearTwoFactorAuthDataStatus`, `SendTwoFactorAuthCode`. Les formes sont celles des classes JAXB de zm-soap.
`EnableTwoFactorAuth` demande toujours `method` ; `DisableTwoFactorAuth` aussi.

Le type de code, à la connexion, se déduit de sa **longueur** : 6 chiffres le code TOTP
(`zimbraTwoFactorCodeLength`), 7 le code par courriel (`zimbraTwoFactorAuthEmailCodeLength`), 8 un code de secours
(`zimbraTwoFactorScratchCodeLength`). Deux longueurs égales rendraient une méthode inutilisable : ne pas les
rapprocher.

Les mots de passe d'application suivent les règles de statut d'une connexion par mot de passe ordinaire, avec les
mêmes codes : `account.MAINTENANCE_MODE` pour `maintenance`, `account.AUTH_FAILED` pour un statut absent, `closed`,
`locked` ou `pending`. Pour `lockout`, la politique de verrouillage décide : un verrouillage en cours refuse ; un
verrouillage expiré est levé par la connexion réussie, qui remet le compte à `active` et vide les compteurs d'échecs.
Un code juste, comme un code de secours juste, vide le compteur des codes faux du compte.

## Les enrôlements d'une extension Network

Les deux extensions rangent tout dans des attributs LDAP du compte, définis par le cœur FOSS, et les lisent avec les
mêmes fonctions du cœur : les formats sont les mêmes, et les enrôlements sont repris tels quels.

| Donnée | Attribut |
|---|---|
| Secret TOTP | `zimbraTwoFactorAuthSecret` |
| Codes de secours | `zimbraTwoFactorAuthScratchCodes` |
| Mots de passe d'application | `zimbraAppSpecificPassword` (multiple) |
| Appareils de confiance | `zimbraTwoFactorAuthTrustedDevices` (multiple) ; jeton signé par `zimbraTwoFactorAuthTrustedDeviceTokenKey` (configuration globale) |
| Code par courriel | `zimbraTwoFactorCodeForEmail`, valable 2 minutes |
| État | `zimbraTwoFactorAuthEnabled`, `zimbraTwoFactorAuthMethodEnabled`, `zimbraPrefPrimaryTwoFactorAuthMethod` |

Les codes TOTP sont vérifiés par `TOTPAuthenticator` du cœur, avec les réglages de la configuration globale (`SHA1`,
6 chiffres, fenêtre de 30 s, décalage 1 par défaut) : un même secret donne les mêmes codes. Le secret TOTP et les codes
de secours sont rangés chiffrés mais de façon réversible : la clé se tire de l'identifiant du compte, sans secret du
serveur. Les sauvegardes de l'annuaire contiennent donc ces secrets : à traiter comme des secrets.

## Réglages recommandés

- `zimbraTwoFactorAuthMethodAllowed` : `app` (la valeur par défaut). La méthode `email` repose sur l'adresse de
  récupération du compte : à n'ouvrir qu'après réflexion.
- L'horloge du serveur doit être juste (`systemd-timesyncd` ou `chrony`) : le TOTP en dépend.

## Créer un administrateur délégué sous double authentification

Quand la double authentification est exigée des administrateurs, un administrateur délégué se crée **par mailboxd** :
par la console, ou par `zmprov` **sans `-l`**, qui passe en SOAP admin. `zmprov -l` écrit dans l'annuaire depuis sa
propre JVM, où l'extension n'est pas déployée. Une création qui porte `zimbraFeatureTwoFactorAuthAvailable TRUE` y est
donc refusée, et rien n'est créé :

```
ERROR: service.FAILURE (system failure: cannot make two-factor auth available because the extension is not deployed on this server)
```

Les commandes passent sur l'entrée standard de `zmprov`, pour que le mot de passe ne paraisse pas dans la liste des
processus :

```sh
su - zimbra -c zmprov <<'FIN'
ca <adresse> <mot de passe> zimbraIsDelegatedAdminAccount TRUE zimbraFeatureTwoFactorAuthAvailable TRUE zimbraFeatureTwoFactorAuthRequired TRUE zimbraTwoFactorAuthMethodAllowed app
FIN
```

En mode lot, une commande de `zmprov` se juge sur ses lignes `ERROR`. Un administrateur créé sans ces attributs les
reçoit au `configure` suivant de l'installeur, qui les pose lui aussi par mailboxd (voir [installeur.md](installeur.md)).

## Ce qui n'est pas livré

- **La zimlet d'administration** (onglet « 2FA (Maldua) » de la console Classic) : les mêmes réglages se font par
  `zmprov` sur la classe de service ou le compte.
- **Le module QR** : il réécrit sur place des fichiers de Zimbra, qu'une mise à jour de `zimbra-mbox-webclient-war`
  écrase. Le webmail Fluid-NG dessine son propre QR.
- **`zetatotp`** : un outil de diagnostic posé dans `/opt/zimbra/bin`.

## Maintenance

- **Veille** : les tags de l'amont sont comparés à celui que nous avons épinglé. Une nouvelle version se relit comme
  une contribution externe : diff complet de `extension/src`.
- **Classpath** : une nouvelle version de zm-mailbox change les empreintes des jars. On reconstruit contre elle.
- **Correctifs** : ils sont livrés dans le paquet, sous `usr/share/doc/fluid-ng-2fa/source/`.

## Procédure d'essai sur la VM FOSS GA.3

Tout se fait sur une VM jetable, avec des comptes d'essai à mots de passe tirés au hasard et passés à `zmprov` par
l'entrée standard.

Les comptes sont créés et supprimés par SOAP ; aucun mot de passe, jeton, secret ni code n'est écrit dans un rapport.

**0. Instantané** de la VM avant tout.

**1. Paquet** :

```sh
sha256sum fluid-ng-2fa_0.9.5.5-fluidng1_all.deb   # à comparer à l'empreinte livrée
dpkg -i fluid-ng-2fa_0.9.5.5-fluidng1_all.deb
fluid-ng-2fa-config status ; echo $?          # lien=non … : 3 ; rien relancé
```

**2. Mise en service** :

```sh
fluid-ng-2fa-config install ; echo $?         # 0 : « actif : extension chargée par mailboxd »
fluid-ng-2fa-config status                    # lien=oui autre=non mailboxd=oui chargee=oui coeur=oui
grep 'Initialized extension twofactorauth' /opt/zimbra/log/mailbox.log | tail -n 1
zmfixperms -extended ; fluid-ng-2fa-config status ; ls -l /usr/lib/fluid-ng-2fa   # toujours 0, jar à root
fluid-ng-2fa-config install ; echo $?         # chaîne à zimbra : lien posé par zimbra, 0
```

**3. Fonctionnel** : une classe de service d'essai avec `zimbraFeatureTwoFactorAuthAvailable` à TRUE, deux comptes
`a` et `b`. Pour `a`, par le webmail ou Classic : activation de l'application (secret, puis code), codes de secours,
connexion avec un code TOTP, avec un code de secours (consommé), refus d'un mauvais code, mot de passe d'application
en IMAP, appareil de confiance, `DisableTwoFactorAuth` avec `method`. Puis `Required` à TRUE sur un compte neuf :
activation forcée à la connexion.

**4. Reprise d'un enrôlement Network** : avec un compte enrôlé sous l'extension Network, relire ses attributs
`zimbraId`, `zimbraTwoFactorAuth*`, `zimbraAppSpecificPassword` et `zimbraTwoFactorAuthTrustedDeviceTokenKey` de la
configuration globale, recréer le compte sur la VM avec le même `zimbraId` et ces valeurs, puis se connecter avec un
code TOTP de l'application déjà enrôlée, un code de secours non utilisé et le mot de passe d'application. Ces valeurs
sont des secrets : ne jamais les écrire dans un rapport.

**5. Retrait** : `fluid-ng-2fa-config remove` ; `a` se connecte alors avec son seul mot de passe (c'est l'effet
décrit) ; `install` rétablit la demande du code, avec le même secret.

**6. Mise à jour et purge** : `dpkg -i` du même paquet ne relance pas mailboxd (même jar), celui d'une autre révision
le relance ; `fluid-ng-2fa-config install` rejoué dit « déjà actif » sans relancer ; `dpkg --purge` retire
`/etc/fluid-ng-2fa` et garde `/var/lib/fluid-ng-2fa/ecartes` s'il n'est pas vide.

**7. Verrouillage**, sur le paquet déjà en service (une quinzaine de minutes). Une vingtaine de comptes jetables, le seuil des codes à 3, celui des mots de passe à 0 ou 3, les durées à 60 s là où
un cas les demande : codes et mots de passe faux jusqu'aux seuils, sur 443 et 7071 ; un code juste entre des faux ;
les seuils à 0 ; un compte sans second facteur ; la fin du verrouillage et la durée de vie des échecs ; un compte
verrouillé refusé sur 7071, 9071, 443, IMAP, POP et le port du MTA ; les mots de passe d'application sur IMAP, POP, le
port du MTA, et ActiveSync quand `fluid-ng-eas` est installé. Chaque ligne lit le statut et les deux compteurs dans
l'annuaire.

Toujours lire `mailbox.log` après un essai.

## Ce qui est prouvé

- Construction reproductible, dans un conteneur sans réseau.
- Essai du paquet sur Ubuntu 22.04 et 24.04 : première installation inerte, refus et mise à l'écart de l'extension
  Network, lien et répertoire à root, relance sous `zimbra`, sonde sous `nobody`, `zmfixperms` et `-extended` sans
  effet sur le jar, chaîne à `zimbra` avec un répertoire piégé, extension non chargée, mailboxd bloqué (délai tenu),
  mise à jour avec et sans relance, retrait, purge, `install` rejoué sans relance.

Cet essai simule mailboxd et sa réponse à la sonde : le chargement réel du jar et la sonde contre un vrai port 7071
se jouent sur la VM, avec la procédure ci-dessus.
