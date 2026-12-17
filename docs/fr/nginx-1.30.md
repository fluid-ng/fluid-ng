# nginx 1.30.6 : portage et plan d'essais

Depuis la GA 107, la recette est à **1.30.7** (patchs `packages 0107` et `0108`, `zm-build 0021`). Les patchs
`packages 0112` et `0113` et `zm-build 0022` la passent à **1.30.8**. Les patchs `packages 0126` et `0127` et `zm-build 0043` la passent à **1.30.9**. `docs/fabrication.md` dit ce qui change. Ce qui
suit décrit le portage vers la 1.30.6.

Version du 2026-11-11. Branche locale `nginx-130`, partie de `fabrication` (b4912eb). Rien n'est poussé.

## En bref

- **La recette** `thirdparty/nginx` passe de 1.24.0 à **1.30.6**, la version stable. Elle est publiée le 2026-10-02,
  signée par Sergey Kandaurov (D6786CE303D9A9022998DC6CC8464D549AF75C0A) et épinglée dans `outils/miroir/fichiers.json`.
  Le patch `packages 0066` porte la montée.
- **Les 22 patchs de Zimbra** sont rebasés par fusion à trois voies : 16 s'appliquent tels quels, 6 sont régénérés.
  Avec un patch à nous, la série compte 23 patchs. Elle s'applique sans flou (`dpkg-source`) sur la 1.30.6.
- **Le patch 0026 tombe**, comme le correctif de l'event pipe : la 1.30.6 contient ses quatre rétroportages
  (CVE-2023-44487, CVE-2025-23419, CVE-2026-1642, CVE-2026-97629).
- **Un point bloquant, corrigé** : depuis la 1.29.7, le keepalive des `upstream` est actif par défaut. Sans
  correction, toute requête web qui passe par la recherche de route de zmauth (celles d'un utilisateur connecté)
  finissait en 500. Le correctif tient en un patch de la recette, et le patch `zm-nginx-conf 0011` est proposé en
  plus.
- **zm-nginx-conf 0010** : `http2 on;` au lieu du paramètre `http2` de `listen`. **packages 0067** et **zm-build
  0015** : `zimbra-proxy-components` et `zimbra-proxy` exigent `zimbra-nginx` 1.30.6, que demande cette configuration.
- **Construite sur le poste** en jammy et en noble, en conteneur sans réseau : code 0, aucun avertissement nouveau,
  les modules de Zimbra compilent. **Essais en conteneur**, sur les deux séries : le nouveau banc, 34 sur 34 (proxy
  web avec recherche de route, blocs de la page de connexion, IMAP, POP3, limitation, routes `/ds/` et `/ng/`) ;
  HTTP/2 de 0010, 14 sur 14. En jammy, le journal de 0009, 36 sur 36. Un témoin sans le correctif reproduit le 500.
- **Sur la VM noble**, la première version de 0011 oubliait les quatre blocs `upstream` que les gabarits n'écrivent
  que sur demande : P8 a trouvé des connexions gardées vers mailboxd. 0011 les couvre désormais, et
  `outils/zm-nginx-conf/essais/keepalive.py` vérifie les gabarits. Le retour arrière demande d'arrêter le proxy avant
  de reposer la 1.24 (« Sur la VM »).

## Ce que la 1.30 change pour nous

| Depuis | Changement | Chez nous |
|---|---|---|
| 1.25.1 | directive `http2` par serveur ; le paramètre `http2` de `listen` est déprécié | `zm-nginx-conf 0010` |
| 1.25.1 | la directive `ssl` (`ssl on;`) n'existe plus | aucun gabarit ne l'emploie |
| 1.25.1 | plus de push HTTP/2 | non employé |
| 1.27.3 | TLSv1 et TLSv1.1 coupés par défaut | les gabarits fixent `ssl_protocols` et `proxy_ssl_protocols` (`zimbraReverseProxySSLProtocols`) : sans effet |
| 1.29.2 | rappel ClientHello pour le SNI, qui remplace le correctif de CVE-2025-23419 | le rétroportage tombe |
| 1.29.7 | keepalive des `upstream` actif par défaut (32 connexions, `local`) | voir « Le keepalive et zmauth » |
| 1.29.7 | `proxy_http_version` vaut 1.1 par défaut, sans en-tête `Connection` | HTTP/1.1 vers mailboxd ; à voir sur la VM |
| 1.29.8 | directive `max_headers` (défaut 1000, HTTP/1, /2 et /3) | remplace la partie ZBUG-5593 (CVE-2026-49975) du patch de Zimbra, même directive, même défaut |
| 1.29.6 | analyse plus stricte des littéraux IMAP | reprise dans l'analyseur IMAP de Zimbra |
| 1.29.7 | CVE-2026-27651 (CRAM-MD5 et APOP avec reprise de l'authentification), CVE-2026-28753 (XCLIENT, auth_http) | dans la 1.30.6 |
| — | PCRE2 préféré | `Build-Depends: libpcre2-dev` ; notre 1.24 liait déjà `libpcre2-8.so.0` |

Le proxy de Zimbra ne sert que IMAP et POP, en clair et en TLS (143, 993, 110, 995). Aucun gabarit n'ouvre de
serveur SMTP : le SMTP va droit à Postfix. Le module SMTP de nginx est compilé (`--with-mail`) mais rien ne
l'emploie.

## Les patchs de la recette

Régénérés par la fusion :
- `nginx_auto_options.patch` et `nginx_src_event.patch` : décalages seulement.
- `nginx_src_http.patch` :
  - le paramètre `version=` de zmauth suit les paramètres `drain`, `route`, `resolve` et `service` de la 1.30 ;
  - `NGX_HTTP_UPSTREAM_VERSION` passe à 0x0080, car 0x0040 est devenu `NGX_HTTP_UPSTREAM_MODIFY` ;
  - la partie ZBUG-5593 tombe, la 1.30 ayant `max_headers`.
- `nginx_src_mail_ngx_mail_handler.patch` : AUTH PLAIN et LOGIN décodent dans des variables locales, comme le fait
  la 1.30. Les bornes de longueur de Zimbra, l'abandon par `*` et l'utilisateur délégué sont gardés.
- `nginx_src_mail_ngx_mail_parse.patch` : les états des littéraux IMAP suivent le correctif de la 1.29.6. Après un
  littéral ne viennent qu'une espace, CRLF ou LF.
- `nginx_src_mail_ngx_mail_proxy_module.patch` : la boucle de Zimbra sur les réponses non étiquetées, après LOGIN et
  AUTHENTICATE, reste telle quelle. Le traitement du CAPABILITY non étiqueté de la 1.30 (mode SmarterMail), qu'elle
  couvre, n'est pas ajouté une seconde fois.

Retirés : `nginx_README.patch` (la 1.30 livre `README.md`), les quatre rétroportages du 0026 et le correctif de
l'event pipe (0028).

Ajouté : `nginx_upstream_keepalive_async_init.patch`, ci-dessous.

## Le keepalive et zmauth

Depuis la 1.29.7, le module keepalive enveloppe l'initialisation des pairs de **chaque** bloc `upstream` explicite,
sauf `keepalive 0;`. Douze blocs des gabarits mènent à mailboxd, avec zmauth, zmauth_zx ou zmauth_admin, sans
`keepalive`. Huit sont toujours écrits. Quatre ne le sont que sur demande, dans `nginx.conf.web.template` : les deux
d'EWS (`${web.ews.upstream.disable}`) et les deux de la page de connexion (`${web.login.upstream.disable}`), que
ProxyConfGen écrit dès que `zimbraReverseProxyUpstreamLoginServers` a une valeur. « / » sans cookie de session
(`ZM_AUTH_TOKEN`) va alors à ces derniers, par `$login_upstream`.

Quand une requête porte un jeton ou un nom (`zmauth_check_uri`), zmauth lance la recherche de route
(`ngx_zm_lookup`) depuis cette initialisation et rend `NGX_AGAIN`. Le module upstream de Zimbra attend alors la
réponse pour se connecter. Le module keepalive de la 1.30 changeait ce `NGX_AGAIN` en `NGX_ERROR` : réponse 500,
alors que la recherche était déjà lancée. Cela touche toute requête d'un utilisateur connecté.

Les deux réponses :
- **dans la recette** : `nginx_upstream_keepalive_async_init.patch` laisse passer `NGX_AGAIN`, et la requête se
  poursuit sans le cache keepalive, comme en 1.24. Cela vaut aussi pour une configuration écrite à la main ;
- **dans la configuration** : `zm-nginx-conf 0011` met `keepalive 0;` dans les douze blocs. Dans les quatre blocs
  écrits sur demande, la ligne porte la même variable en tête que le reste du bloc. Vers mailboxd, le proxy ouvre
  alors une connexion par requête, comme en 1.24. Sans 0011, seules les requêtes routées sans recherche
  (avant la connexion) garderaient leurs connexions. Or Jetty ferme les connexions inactives à son propre rythme, et
  un POST envoyé sur une connexion qu'il vient de fermer n'est pas rejoué (`proxy_next_upstream` par défaut) :
  l'utilisateur recevrait un 502. Le keepalive vers mailboxd pourra venir plus tard, mesuré, avec un
  `keepalive_timeout` sous celui de Jetty.

La première version de 0011 ne couvrait que les huit blocs toujours écrits. Sur la VM noble, où
`zimbraReverseProxyUpstreamLoginServers` a une valeur, P8 a trouvé trois connexions de nginx vers mailboxd encore
ouvertes 3 s après la rafale. Vingt « / » sans cookie en laissent une ouverte à 3 s, aucune à 73 s : ce sont celles
de la page de connexion. Le banc rejoue ce cas avec le bloc pris dans le gabarit.

`outils/zm-nginx-conf/essais/keepalive.py <arbre>/conf/nginx` vérifie que chaque bloc vers mailboxd des gabarits
porte `keepalive 0;`, sous la variable de son bloc : 12 blocs, aucun sans, sur la série ; 12 sans, sur la série
arrêtée à 0010 ; 4 en échec, sur la première version de 0011. Il reconnaît un bloc vers mailboxd à zmauth,
zmauth_zx ou zmauth_admin. Un bloc sans zmauth le fait échouer, sauf s'il est dans sa liste des blocs connus, avec la
raison pour laquelle il garde le défaut de la 1.30. La liste ne compte aujourd'hui que `docs-${server_id}` (Zimbra
Docs, port 9980) : un nouveau bloc doit être classé. Il ne voit pas les blocs que ProxyConfGen écrit en entier par une
variable : `${web.upstream.chat}`, ceux d'OnlyOffice (`${web.upstream.onlyoffice.docservice}` et
`${web.upstream.onlyoffice.spellchecker}`), et tout autre bloc écrit ainsi. Son propre essai,
`keepalive-essai.py <arbre>/conf/nginx`, donne 5 sur 5 : la série passe ; un bloc inconnu sans zmauth, un bloc de la
page de connexion sans `keepalive 0;` ou avec une ligne sans sa variable échouent ; le bloc connu retiré est signalé.

Les autres blocs `upstream` gardent le défaut de la 1.30 : OnlyOffice, Docs, Chat, et ceux des modules dans
`/etc/fluid-ng/nginx.d/*.global.conf`. Ces serveurs (Go, Document Server) tiennent le keepalive HTTP/1.1. Les
`proxy_pass` vers une adresse, sans bloc `upstream`, n'ont pas de keepalive.

## Le couplage des versions

`http2 on;` est refusé par nginx 1.24. `packages 0067` fait exiger `zimbra-nginx (>= 1.30.6-1zimbra8.8b8…)` par
`zimbra-proxy-components`. Mais `zimbra-proxy` (zm-build), qui porte les gabarits, dépend de
`zimbra-proxy-components` sans version : une mise à jour partielle pourrait encore poser les nouveaux gabarits sur
l'ancien nginx. `zm-build 0015` fait donc exiger `zimbra-nginx (>= 1.30.6)` à `zimbra-proxy` lui-même. L'installeur
monte de toute façon tous nos paquets ensemble : c'est une ceinture de plus.

## Construction sur le poste

La recette se construit par `outils/paquets/construire-tiers.sh`, en conteneur sans réseau (`--network none`), sur
le poste, sous Rosetta. Elle prend 3 minutes.

- **L'image** : `Containerfile.tiers` sur la base jammy épinglée (`ubuntu@sha256:0a988793…`) et l'instantané Ubuntu du
  20261101T000000Z, réduite à ce que demande la recette (`debhelper dpkg-dev gzip m4 perl libpcre2-dev libpcre3-dev
  libz-dev zlib1g-dev rsync sed zip`, plus `python3`). L'image de la chaîne a déjà `libpcre2-dev` et `libz-dev` :
  rien à changer pour la chaîne de la GA. `fluid-ng-build:jammy-amd64` ne convient pas, il lui manque les deux.
- **Les dépendances `zimbra-*`** : d'abord les paquets de Zimbra, `zimbra-cyrus-sasl-dev` 2.1.28 et
  `zimbra-openssl-dev` 3.5.1, par un dépôt d'essai local.
- **Le résultat**, en jammy : code 0, `zimbra-nginx_1.30.6-1zimbra8.8b8.22.04+zcsng1_amd64.deb` (6d584a18…), et son
  `-dbg`. Le binaire est lié à `libpcre2-8.so.0`, et à `libssl.so.3` et `libcrypto.so.3` par
  `/opt/zimbra/common/lib`. Mais ce `zimbra-openssl-lib` 3.5.1 n'a pas de `shlibs` : le `Depends` du paquet nomme
  `libssl3` d'Ubuntu, pas `zimbra-openssl-lib` (`docs/dependances-tiers.md`).
- **Contre notre OpenSSL 3.5.9**, qui a son `shlibs` (packages 0035), comme la chaîne construit : le paquet jammy
  refait dépend de `zimbra-openssl-lib (>= 3.5.9-1zimbra8.7b1)` et plus de `libssl3`. La passe de construction
  vérifie ce `Depends`.
- **En noble**, sur la base noble épinglée (`ubuntu@sha256:68ee2200…`) et le même instantané : code 0,
  `zimbra-nginx_1.30.6-1zimbra8.8b8.24.04+zcsng1_amd64.deb` (c643bbf2…), et son `-dbg`.
- **Les avertissements** : les cinq de la construction de la 1.24, aux mêmes endroits, dont `--with-ipv6`, déprécié.
  Aucun nouveau : les modules de Zimbra compilent sur les API de la 1.30.

## Plan d'essais

### Sur le poste, sans VM

Trois essais en conteneur sans réseau, sur le paquet construit et les bibliothèques `zimbra-*-lib` de la GA. En jammy,
sur `fluid-ng-build:jammy-amd64`. En noble, sur l'image de la recette, plus `curl` de l'instantané (`IMAGE=`) : le banc
et HTTP/2 y donnent les mêmes nombres. Avant sa section de la page de connexion, le banc donnait aussi 32 sur 32 au
paquet jammy refait contre notre `zimbra-openssl-lib` 3.5.9.

| Essai | Ce qu'il montre | 1.30.6 | Paquet 1.24 de la GA |
|---|---|---|---|
| `outils/nginx/essais/banc.sh` (nouveau) | notre nginx devant de faux services, configuration écrite comme les gabarits : voir ci-dessous | 34 sur 34 | 26 sur 34 : les huit écarts attendus, ci-dessous |
| `outils/zm-nginx-conf/essais/http2.sh` (nouveau) | 0010 : les serveurs web de la série rendus par `rendre.py`, servis en TLS | 14 sur 14 | `nginx -t` refuse `http2 on` : le couplage de 0067 |
| `outils/zm-nginx-conf/essais/journal-ng.sh` (0009) | le journal d'accès, octet pour octet, sur l'arbre arrêté à 0009 | 36 sur 36 | (son essai d'origine) |

Le banc vérifie :
- **le binaire** : 1.30.6, PCRE2, les modules de Zimbra, ses bibliothèques trouvées ;
- **le web, au défaut de la 1.30** : une requête routée par recherche (REST) passe en 200, la recherche faite par le
  gestionnaire ; sans recherche, trois requêtes partagent une connexion vers mailboxd, en HTTP/1.1, sans en-tête
  `Connection` ; avec recherche, une connexion par requête ;
- **le web, avec `keepalive 0`** (0011) : la requête routée passe, une connexion par requête, comme en 1.24 ;
- **la page de connexion** (0011) : le bloc `upstream` HTTP de la page de connexion, pris dans
  `nginx.conf.web.template` de la série (`ZMNC=`, un arbre zm-nginx-conf avec la série) et rendu comme ProxyConfGen
  quand `zimbraReverseProxyUpstreamLoginServers` a une valeur ; trois « / » sans cookie, une connexion chacun. Le même
  bloc sans sa ligne `keepalive 0;`, en témoin, leur fait partager une connexion : ce que P8 a vu sur la VM ;
- **IMAP** : LOGIN de bout en bout, route cherchée en `imap`, littéraux `{n}` et `{n+}`, caractère collé après un
  littéral refusé (1.29.6), AUTHENTICATE PLAIN avec et sans réponse initiale, abandon par `*` ;
- **POP3** : CAPA, USER et PASS, XOIP vers le serveur, AUTH PLAIN avec et sans réponse initiale ;
- **la limitation par adresse** : au-delà de la limite, `* BYE` et le message dès l'accueil ; un compteur par
  protocole, dans memcache ;
- **les routes des modules**, avec les extraits de `fluid-ng-office` et `fluid-ng-front` tels que leurs outils les
  écrivent : `/ds` et `/ng` redirigés ; `/ds/healthcheck` passé au relais avec `X-Forwarded-Prefix` ; `/ds/info/` et
  `/ds/<version>/internal/` refusés par le proxy ; WebSocket par `/ds/` (101 puis écho) ; `/ng/` par le socket du
  webmail, et un import de 3 Mo passé en flux.

Un **témoin**, construit sans `nginx_upstream_keepalive_async_init.patch` (`banc.sh … temoin`), montre le défaut et
ses deux remèdes : au défaut de la 1.30, la requête routée par recherche finit en 500 ; avec `keepalive 0`, elle passe
en 200. Le reste du banc est conforme (32 sur 32).

Sur le paquet 1.24 de la GA (`VERSION=1.24.0`), le même banc donne huit écarts, tous attendus : pas de connexion
gardée ni de HTTP/1.1 vers mailboxd (deux), `keepalive 0` refusé par la 1.24, qui ne le connaît pas (trois), le bloc
de la page de connexion sans connexion gardée, puis refusé avec sa ligne `keepalive 0;` (deux), caractère collé après
un littéral accepté (un). Le reste est conforme, ce qui valide le banc lui-même.

`fluid-ng-convert` n'a pas de route dans nginx : le webmail l'appelle par un socket Unix. Ses aperçus passent par `/ng/`.
Le relais du Document Server (`fluid-ng-office-ds`) tourne sur le nginx d'Ubuntu, pas sur le nôtre.

Ce que le poste ne montre pas, et que la VM montrera : le vrai mailboxd (Jetty) et sa façon de fermer les connexions ;
la vraie recherche de route (`NginxLookupExtension`) et memcached ; ProxyConfGen et la configuration complète, avec les
blocs `upstream` de `nginx.conf.web.template` ; TLS sur les ports mail ; les certificats de Zimbra.

### Sur la VM

Une fiche sur le modèle des fiches GA, après la construction des deux séries par la chaîne. Noble d'abord, puis
jammy, une VM à la fois, depuis un instantané où la GA tourne avec le proxy. Elle pose trois paquets : `zimbra-nginx`
(0066), `zimbra-proxy-components` (0067) et `zimbra-proxy`, qui porte les gabarits (0010 et 0011).

- **p1, avant** : les fichiers vérifiés par empreinte, la configuration rendue du proxy gardée, puis la sonde et
  `serveur.py` sur la 1.24. Ils servent de référence.
- **p2, la 1.30** : les trois paquets posés par `dpkg -i`, le proxy redémarré, la configuration rendue comparée à celle
  d'avant (seuls `http2 on`, le `listen` et `keepalive 0` changent), puis la sonde et `serveur.py` à nouveau, comparés
  essai par essai à la référence.
- **p3, le retour arrière** : le proxy arrêté par la 1.30, les trois paquets de la GA reposés, le proxy démarré
  (`zmproxyctl start` rend la configuration avec les gabarits de la GA), un nouveau maître sur la 1.24, la
  configuration rendue identique à celle d'avant, la sonde à nouveau ; aucun compte d'essai restant, la limitation à
  ses valeurs d'avant.

**Mise en garde** : on ne redescend pas `zimbra-nginx` sans arrêter le proxy avant, car la 1.24 refuse le
`keepalive 0` de la configuration en place, et `zmproxyctl stop` échoue alors (`restart` rend pourtant 0).

La sonde est `essais/proxy.py` (P1 à P11). Elle se joue en root sur le serveur, comme `essais/serveur.py`, que la
fiche joue aussi avant et après : ses essais F1 à F12 et S11, S14 et S16 passent tous par le proxy. Elle crée un compte
jetable (mot de passe tiré au hasard, passé à zmprov par l'entrée standard, jamais imprimé) et le supprime à la fin.
- P1 : la version de nginx et des trois paquets ; `nginx -t` sous zimbra, sans avertissement ;
- P2 : les ports d'écoute : 80, 443, 110, 143, 993 et 995 à nginx ; 25, 465 et 587 jamais à nginx ;
- P3 : TLS 1.2 et 1.3 acceptés, 1.1 refusé, sur 443, 993 et 995, la chaîne vérifiée par l'autorité de Zimbra ; HTTP/2
  choisi par ALPN sur 443 ;
- P4 : une requête HTTP/2 de bout en bout (curl), la page de connexion ;
- P5 : `AuthRequest` par le proxy, sans recherche de route, puis `GetInfoRequest` et un REST avec le jeton en cookie :
  recherche de route, le cas du 500 ;
- P6 : un message de 5 Mo déposé par `AddMsgRequest` (7 Mo de JSON vers mailboxd), sa pièce relue par REST, à la
  même empreinte ;
- P7 : un message avec une pièce de 1 Mo, remis à Postfix sur 25, relu par IMAP (993 avec AUTHENTICATE PLAIN ; 143 avec
  STARTTLS et LOGIN en littéral) et par POP3 (995 ; 110 avec STLS), à la même empreinte ;
- P8 : une rafale de 60 requêtes, la moitié avec recherche de route : toutes servies, et aucune connexion de nginx
  vers mailboxd encore ouverte 3 s après (0011) ;
- P9 : `/ds/healthcheck` servi, `/ds/info` et `/ds/internal` refusés, si l'office est posé ; sinon « sauté ». `/ng/`
  est F9 de `serveur.py` ;
- P10, avec `--limitation` seulement : `zimbraReverseProxyIPLoginImapLimit` à 3 sur 60 s, le réglage propre à IMAP
  (la limite commune reste à 0, POP3 n'est pas touché). Le proxy redémarré, trois connexions IMAP passent, les
  suivantes sont refusées avec le message de Zimbra, POP3 passe toujours ; puis le réglage rendu, le proxy redémarré,
  IMAP passe à nouveau. Le module ne compte rien tant que la limite est à 0 : les connexions d'avant ne pèsent pas ;
- P11 : les journaux pendant l'essai : aucune réponse 5xx à nos requêtes dans `nginx.access.log`, et les lignes de
  `nginx.log` comptées par niveau, avec la sorte des messages `[warn]` et au-dessus, sans client ni requête.

## Décisions

1. **zm-nginx-conf 0011** est gardé pour la v1 : une connexion par requête vers mailboxd, comme en 1.24.
2. **Le couplage** : `zm-build 0015` fait exiger `zimbra-nginx (>= 1.30.6)` à `zimbra-proxy` (« Le couplage des
   versions »).
3. **L'arbre de `packages`** de cette branche est calculé sans les 0062-0065 de `mariadb-114`. Il sera recalculé à la
   fusion, en rejouant toute la série.
4. **La fiche VM** part d'un instantané de la ligne GA.10, et la limitation y est essayée en vrai (`LIMITATION=1`) :
   les deux réglages sont rendus à la fin de P10.
