# zimbra-onlyoffice (Fluid-NG)

## Pourquoi ce paquet

Dans l'interface moderne de Zimbra, l'aperçu des pièces jointes (`view=html`) passe par OnlyOffice
Document Server (DS). Deux failles du DS, corrigées dans la version 10.0.0 publiée le 12/10/2026,
obligent à le mettre à jour ou à le couper :

- CVE-2026-110385 : Document Builder, exploitable avec un JWT valide ;
- CVE-2026-110652 : SSRF sans authentification sur `/downloadfile/:docid`. Le proxy Zimbra publie
  le DS sur Internet par `/zdocument/…`.

Au 02/11/2026, zcsplus ne fournit que la 9.4.0.129. Leur dépôt est figé depuis le 11/10.

## Ce que fait le paquet zcsplus 9.4.0.129

Constats de l'analyse du 02/11/2026 (paquets officiels 9.4.0 et 10.0.0, zcsplus 9.4.0.129 et
`zimbra-onlyoffice-patch` 10.1.21) :

- **Arbre** : c'est l'arbre officiel, avec `var/www/onlyoffice` déplacé vers
  `opt/zimbra/onlyoffice`. 22 225 fichiers sont identiques au md5.
- **Binaires** : `docservice` et `converter` sont recompilés. Dans `docservice`, on trouve une
  écoute HTTPS native (`services.CoAuthoring.ssl.cert/key`), alors que l'amont fait
  `http.createServer`. Le module Redis est retiré des deux binaires, sans effet puisque la
  configuration utilise `editorDataMemory`.
- **Configuration** : `default.json` est modifié en place : port 7084, MariaDB de Zimbra sur 7306,
  `request-filtering-agent.allowPrivateIPAddress` et `allowMetaIPAddress` à `true`, ce qui
  désactive l'anti-SSRF. `onlyofficeconfig.json` (NODE_ENV) reprend `production-linux.json` avec
  les chemins déplacés.
- **Glue** : `zmonlyofficeconfig` (en-tête GPL v2 de Synacor), `createdb.sql`, un `jq` statique
  embarqué, `process_id.json`, et quatre scripts `documentserver-*` adaptés.
- **Scripts de maintenance** : `preinst` lance `zmonlyofficectl stop`, puis `rm -r
  /opt/zimbra/onlyoffice`. `postinst` fait `chown -R zimbra`, vide le cache `pkg`, puis lance
  `zmonlyofficeconfig new` si mailboxd tourne.
- **Écartés** : systemd, l'exemple, la configuration nginx et logrotate, et le copyright AGPL.
- **Défauts** :
  - secret JWT de 8 caractères tirés par `$RANDOM` ;
  - `STATUS=$R` : les erreurs ne remontent pas ;
  - plugins téléchargés depuis Internet à l'installation ;
  - secret et mot de passe MySQL passés en argument de commande ;
  - contrôle de l'UID 101 (l'utilisateur `ds` de l'amont) laissé dans `pluginsmanager`.

`zmonlyofficectl` vient soit de `zimbra-core`, soit, quand il est installé, de `zimbra-onlyoffice-patch`.
Les deux versions ne diffèrent que par l'appel à `zmonlyofficeconfig update-certificate`, absent de celle de
`zimbra-core`. Son `stop` passe `innodb_max_dirty_pages_pct` à 0 sur le MariaDB de Zimbra sans le rétablir,
puis attend jusqu'à 10 minutes : les scripts Fluid-NG ne l'appellent que si `docservice` ou `converter` tournent.

`zimbra-onlyoffice-patch` est un paquet distinct, que Fluid-NG ne remplace pas :
- `zmonlyofficectl` lance `docservice` et `converter` avec `NODE_ENV=onlyofficeconfig` et
  `NODE_CONFIG_DIR=…/server/Common/config/`, et garde les PID dans `bin/process_id.json` ;
- il lit `bin/jq`, chemin codé en dur, et appelle `zmonlyofficeconfig update-certificate` à
  chaque démarrage ;
- `zmsetup.pl` appelle `zmonlyofficeconfig install` ;
- le paquet dépend de `zimbra-onlyoffice (>= 1.0.1789472096-1.u24)`.

## Ce que fait Fluid-NG

| Point | zcsplus 9.4.0.129 | Fluid-NG 10.0.0.169-zcsng5 |
|---|---|---|
| Binaires | recompilés | officiels, octet pour octet |
| HTTPS sur 7084 | écoute native de docservice (patch) | relais nginx de Zimbra → `127.0.0.1:8000` |
| Configuration | `default.json` modifié | `default.json` de l'éditeur + `onlyofficeconfig.json` généré + `local.json` (site) |
| Secret JWT | 8 caractères | 64 hexadécimaux ; un secret de moins de 32 caractères est remplacé |
| Anti-SSRF | désactivé | réglages de l'éditeur |
| Document Builder | actif | `docbuilderEnable: false`, et 403 dans le relais (ZS-177) |
| Propriété de l'arbre | zimbra (`chown -R`) | root ; zimbra seulement sur `App_Data/cache` et `bin/process_id.json`, `local.json` et la configuration amont (0640) en root:zimbra ; scripts `documentserver-*` réservés à root, sans `chown zimbra` (ZS-176, depuis zcsng4) |
| `jq` | binaire statique embarqué | paquet Ubuntu, `bin/jq` → `/usr/bin/jq` |
| Plugins | téléchargés à l'installation | aucun téléchargement |
| Copyright AGPL | retiré | conservé |

**Relais TLS.** Il est HTTP et non TCP (stunnel ne suffit pas). Le DS construit les URL qu'il
renvoie à partir de `X-Forwarded-Proto`, ou à défaut du protocole de la requête
(`Common/sources/utils.js`, `getBaseUrl`). Derrière un relais TCP, il annoncerait du `http://`
sur un port TLS. Le relais pose `X-Forwarded-Proto: https` et `X-Forwarded-Host` quand ils
manquent, et transmet les WebSocket. Il tourne en `zimbra` avec `/opt/zimbra/common/sbin/nginx`
(`zimbra-nginx` 1.24.0, livré avec le proxy Zimbra) et lit le certificat Zimbra
(`/opt/zimbra/ssl/zimbra/server/server.{crt,key}`, `zimbra:zimbra` 640). DS 10.0 sait s'attacher
à `127.0.0.1` (`services.CoAuthoring.server.host`), ce que ne faisait pas la 9.4.

**Anti-SSRF.** En 10.0, une URL présente dans le JWT signé par Zimbra est téléchargée directement,
sans filtre (`externalRequest.directIfIn.jwtToken: true`, `isAllowDirectRequest`). Les autres URL
passent par le filtre, qui refuse les adresses privées. Le relâchement de zcsplus ne devrait donc
plus servir : on garde les valeurs de l'éditeur. Si l'essai montre le contraire, on ajoute
`services.CoAuthoring.request-filtering-agent.allowIPAddressList` avec les adresses du serveur,
plutôt que d'autoriser tout le privé.

**Conservé de zcsplus** :
- `requestDefaults.rejectUnauthorized: false` : le DS télécharge chez Zimbra par un nom que le
  certificat ne couvre pas forcément ;
- la base `onlyoffice` recréée à chaque configuration ;
- `{{HASH_POSTFIX}}` non substitué dans `api.js`.

## Compatibilité

- Chemins identiques à zcsplus : `zmonlyofficectl` et `zmsetup.pl` restent inchangés.
- Version `10.0.0.169-zcsng5`, supérieure à `9.4.0.129.1779141600-1.u24`. Elle satisfait la
  dépendance de `zimbra-onlyoffice-patch`.
- Schéma MySQL identique entre 9.4 et 10.0.
- Toutes les clés que zcsplus écrivait existent en 10.0, sauf `ssl.*`, propres à leur patch.
- Une reconstruction zcsplus de même version amont (`10.0.0.169.<horodatage>-1.u24`) se classerait
  au-dessus de la nôtre dans l'ordre dpkg : `10.0.0.169` < `10.0.0.169.<horodatage>`. D'où le
  `apt-mark hold` au déploiement.

## Premier essai : points à vérifier

1. Aperçu `view=html` d'une pièce jointe docx, xlsx et pdf (formatter de mailboxd → 7084).
2. Ouverture dans l'éditeur par `/zdocument` (proxy) : WebSocket, et URL renvoyées en `https://`.
3. `token.purposeCheck: "validate"`, nouveau en 10.0 : accepté avec le JWT de Zimbra ?
4. Anti-SSRF de l'éditeur : aucun refus d'adresse privée dans `/opt/zimbra/log/onlyoffice.log`.
5. Remplacement du secret JWT de 8 caractères, puis `zmcontrol restart` : l'aperçu fonctionne.
6. Relais : `zmonlyofficeconfig update-certificate` recharge le certificat ; avec docservice arrêté,
   il répond 502 et n'expose rien.
7. Retour arrière : réinstaller la version zcsplus d'origine, `9.4.0.129.1779141600-1.u22` ou `-1.u24` selon
   la distribution (`apt-cache policy zimbra-onlyoffice`), avec `--allow-downgrades`. Mieux vaut en garder le
   .deb (`apt-get download`) avant d'installer celui de Fluid-NG.
   Notre `prerm` arrête et désactive le relais, ce qui libère 7084 pour le `docservice` zcsplus.
   Puis couper OnlyOffice si la 9.4 ne doit pas être remise en service.
