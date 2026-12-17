# Les deux CVE de Jetty 9.4.58 sur mailboxd

Jetty est le serveur HTTP de mailboxd. Nous le construisons en **9.4.58.v20250814**, la dernière
version publique de la branche 9.4 (patch `0018` de `sources/packages`). Trois CVE « graves » visent
cette branche ; la première, CVE-2025-5115 (HTTP/2, « MadeYouReset »), est corrigée par 9.4.58. Restent
les deux que traite cette étude :

- **CVE-2026-2332** (7,4) — contrebande de requête HTTP/1.1 par une extension de *chunk* entre guillemets ;
- **CVE-2026-10050** (v4 : 8,7) — contournement de l'authentification Digest par encodage ISO-8859-1.

Les correctifs de ces deux failles ne sont **pas publics** pour la branche 9.4 : 9.4.60 et 9.4.63 sont
des versions commerciales de fin de vie (Webtide / HeroDevs NES), absentes de Maven Central et du dépôt
git public `jetty/jetty.project` (les étiquettes `jetty-9.4.60` et `jetty-9.4.63` n'existent pas ; la tête
de la branche `jetty-9.4.x` est antérieure aux deux CVE). Les seules corrections publiques sont sur Jetty
12 (et, elles aussi « voir Webtide pour la disponibilité », sur 10.0.x et 11.0.x, de fin de vie également).
L'hypothèse de départ — reprendre les commits publics de 9.4.60 / 9.4.63 — ne tient donc pas : il n'y a
rien de public à reprendre sur 9.4.

## Recommandation

1. **CVE-2026-10050 ne nous touche pas.** Rien à corriger ; on le consigne. Surtout, **ne pas rétroporter**
   son correctif : c'est une réécriture de l'authentification Digest (~2500 lignes, client *et* serveur),
   disproportionnée et sans objet ici.
2. **CVE-2026-2332 : sans prise chez nous** (vérifié sur la beta — `ss -ltnp`, pare-feu, config nginx).
   Derrière le proxy, nginx réécrit le corps et proxifie mailboxd en HTTP/1.0 (donc sans *chunked*) ; le
   seul connecteur joignable sans proxy est le 7071 d'administration, où — faute de frontal — il n'y a rien
   à faire passer en contrebande. **Aucun correctif à livrer pour la GA 105** ; le rétroport (option a, une
   réécriture de ~350 lignes du parseur) n'est pas nécessaire. Reste un point d'hygiène de déploiement, pas
   de Jetty : resserrer `ADMIN_NETWORKS` en production (la beta l'ouvre à tous, choix du mainteneur).
3. **Jetty 12 (option b) est la vraie sortie pour rester à jour**, mais c'est un chantier à part (modèle
   de configuration réécrit, servlets/filtres/continuations/websocket de Zimbra à reprendre sous `ee8`) :
   à planifier, pas pour la GA 105. Il corrige les deux CVE — et les suivantes — d'un coup.

Aucune de ces décisions ne demande d'arbitrage extérieur : les options se défendent seules.

## Les deux failles

### CVE-2026-2332 — contrebande par extension de *chunk* (CWE-444)

Jetty, en HTTP/1.1, lit mal une **extension de *chunk* entre guillemets** : un `CRLF` à l'intérieur d'une
chaîne entre guillemets devrait être une erreur d'analyse, Jetty le prend pour une fin de ligne et arrête
là l'en-tête du *chunk* (RFC 9112 §7.1.1, RFC 9110 §5.6.4). Un frontal et Jetty peuvent alors être en
désaccord sur la frontière des messages : contrebande de requête, et contournement des contrôles du
frontal. C'est une variante de la recherche « Funky Chunks ». Score 7,4, mais complexité d'attaque
**élevée** (`AC:H`, `CVSS:3.1/AV:N/AC:H/PR:N/UI:N/S:U/C:H/I:H/A:N`). Avis GHSA-355h-qmc2-wpwf.

- **Correctif public** : Jetty 12.0.33 (PR #14496, rétroportée en #14570, commit `ff9eb742`). Ce n'est pas
  un petit correctif : ~350 lignes de production dans `HttpParser.java` (nouvelle machine à états
  `ChunkSizeState`, `addAndCheckHeadersSize()`, longueur de *chunk* en `long` avec garde de débordement,
  `reset()` revu). Sur 9.4 : seulement en 9.4.60 commercial.

### CVE-2026-10050 — Digest et l'encodage ISO-8859-1

La faille est dans le **client HTTP de Jetty** : `org.eclipse.jetty.client.DigestAuthentication.apply()`
encode le mot de passe en **ISO-8859-1**, ce qui remplace tout caractère au-dessus de U+00FF par `?`. Deux
mots de passe qui ne diffèrent que par des caractères hors Latin-1 produisent alors le même hash ; un
attaquant **qui connaît l'identifiant** de la victime peut contourner l'authentification Digest en
remplaçant les caractères hors Latin-1 par des `?` — à condition que la victime ait un mot de passe
contenant au moins un tel caractère. Score **v4 (CNA) 8,7** (`CVSS:4.0/AV:N/AC:L/AT:N/PR:N/UI:N/VC:H/...`) ;
`docs/inventaire-tiers.md` le note 7,0 en v3.1 (le CNA ne publie qu'un vecteur v4). CWE-173, CWE-303. Avis
GHSA-2fvj-hgj9-j2gr. De toute façon sans objet chez nous (voir plus bas), le score ne change pas la conclusion.

- **Correctif public** : Jetty 12.0.36 / 12.1.10 (issue #15136, « Refresh Digest authentication
  implementation », commits `4bcdbc7d` / `d0bb829c` : ~2500 à 3200 lignes touchées, côté client *et*
  `jetty-security` serveur). Sur 9.4 : seulement en 9.4.63 commercial.

## Ce que mailboxd expose, tel que nous le configurons

### CVE-2026-10050 : sans objet (ni le serveur ni le client Digest de Jetty ne servent)

Lecture de la source `zm-mailbox` (étiquette 10.1.20) :

- **Pas d'authentification Digest côté serveur.** Aucun descripteur de webapp ne déclare
  `<auth-method>DIGEST</auth-method>` ni `<login-config>` ; aucun `DigestAuthenticator`. Le seul
  descripteur complet, `store/conf/web.xml.production`, n'a que des `<security-constraint>` de transport
  (forcer HTTPS), sans `<auth-constraint>`. L'authentification de Zimbra est la sienne : filtre SPNEGO
  (`com.zimbra.cs.servlet.SpnegoFilter`), formulaire, `AuthRequest` SOAP. Le seul authentificateur Jetty
  sous-classé est **Basic**, pas Digest : `ZimbraAuthenticator extends BasicAuthenticator`.
- **Pas de client HTTP Jetty.** Aucune source Java n'importe `org.eclipse.jetty.client` ; aucun usage de
  `DigestAuthentication` ni `AuthenticationStore`. La sortie HTTP passe par **Apache HttpClient 4.x**
  (`org.apache.http`, via `ZimbraHttpConnectionManager` et `HttpClientUtil`). Le code exact où vit la
  faille n'est donc jamais appelé.
- **`jetty-client` n'est même pas une dépendance déclarée** de `zm-mailbox` (les jars Jetty déclarés sont
  `jetty-rewrite`, `jetty-util`, `jetty-continuation`, `jetty-security`, `jetty-http`, `jetty-io`,
  `jetty-server`, `jetty-servlet`, `jetty-servlets`). Un jar jamais appelé n'est pas une exposition.

Conclusion : CVE-2026-10050 n'est atteignable chez nous ni côté serveur ni côté client.

### CVE-2026-2332 : le proxy réécrit le corps ; le reste tient par le pare-feu

Les connecteurs HTTP/1.1 de mailboxd, relevés sur la beta (`ss -ltnp`, lecture seule) — et non les valeurs
du `jetty.xml` d'exemple de `zm-jetty-conf` (7070/7443), que la production remplace par `zimbraMailPort`=8080
et `zimbraMailSSLPort`=8443 :

- `ssl` **8443** (0.0.0.0) = `zimbraMailSSLPort` — **la cible du `proxy_pass` de nginx** ;
- `http` **8080** (127.0.0.1 seulement) = `zimbraMailPort`, en clair, sur la boucle locale ;
- `admin` **7071** (0.0.0.0) = `zimbraAdminPort` ;
- `ext` **7072**, `mtaAdmin` **7073**, `docServer` **7074** (0.0.0.0) — `docServer` = `zimbraDocumentEditingCallbackPort`, le rappel OnlyOffice ;
- rien sur 7070, 7443 ni 9443 (le connecteur client-cert est éteint) ; **pas de HTTP/2** (confirmé en VM, et
  en source chaque `SslConnectionFactory` enchaîne sur `http/1.1`).

nginx écoute en **443** (web) et **9071** (console d'administration), pas sur ces ports. Aucun **mode de
conformité** n'est fixé (`HttpCompliance` absent) ; de toute façon ce bouton ne changerait pas l'analyse des
extensions de *chunk* — la faille est dans le parseur. Pas de parade côté Jetty, donc : elle est réseau.

**Pare-feu** (nft de l'installeur) : `iif lo accept`, puis un `accept` des `ADMIN_NETWORKS` sur {7071, 9071},
puis `tcp dport { …, 7000-8999, 9071, … } drop`. La plage 7000-8999 jette donc 8443, 7072, 7073 et 7074 ;
8080 est de toute façon sur la boucle. **Seul 7071 reste joignable directement**, depuis `ADMIN_NETWORKS`,
sans passer par nginx — la console d'administration parle alors à Jetty sans mandataire. (Sur la beta,
`ADMIN_NETWORKS=0.0.0.0/0`, choix du mainteneur : 7071 y est ouvert à tous ; sondé de l'extérieur, 443, 7071 et
9071 répondent, tout le reste est fermé.) Ces écoutes sur 0.0.0.0 ne tiennent que par ce pare-feu — même
constat que pour le 7073 dans le chantier EAS zcsng9 (point 8 de son essai : 7073 lié à 0.0.0.0, couvert par
le `drop` de la plage 7000-8999).

Reste à peser CVE-2026-2332 sur les deux cas : derrière le mandataire, et en accès direct au 7071.

**Derrière le mandataire** (443 → 8443, et 9071 → 7071) : la contrebande exige qu'un frontal transmette les
octets bruts du corps *chunké* et lise la frontière des messages autrement que Jetty. nginx fait l'inverse.
Sur les deux chemins, `proxy_request_buffering` reste au défaut `on` (aucun `proxy_request_buffering off`
dans les gabarits de zm-nginx-conf) : nginx décode le corps *chunké* du client avec son propre analyseur et
le réémet vers mailboxd. Mieux : `proxy_http_version` n'est pas forcé sur ces emplacements, donc le défaut
**1.0** s'applique vers l'amont — or HTTP/1.0 n'a pas de *transfer-encoding chunked* : le corps qui atteint
Jetty est en `Content-Length`, **jamais *chunké***. Les extensions de *chunk* du client ne survivent donc
pas. De plus, nos blocs `upstream` vers mailboxd sont en `keepalive 0` (zm-nginx-conf, cf.
`docs/nginx-1.30.md`) : aucune connexion amont partagée d'un client à l'autre, donc rien à empoisonner sur
une connexion réutilisée. Le chemin admin (9071 → 7071) se comporte exactement comme le chemin web (vérifié :
mêmes `location … proxy_pass` en contexte `http{}`, `proxy_request_buffering` au défaut `on`, aucun bloc
`stream{}`). Vecteur retiré.

**En accès direct au 7071** (sans nginx) : il n'y a plus de frontal. CVE-2026-2332 est une « interprétation
divergente des requêtes HTTP » (CWE-444) — elle ne vaut que pour désynchroniser deux analyseurs en chaîne.
Sans mandataire devant, l'attaquant parle directement à Jetty : faire passer une requête en contrebande dans
une autre ne lui donne rien qu'il ne puisse déjà envoyer en clair. Le correctif `ff9eb742` corrige justement
l'analyse de la frontière des *chunks* ; la CVE est cotée `A:N` (aucune atteinte à la disponibilité), ce
n'est donc pas non plus un déni de service. **En accès direct, il n'y a rien à faire passer en contrebande.**
(Atteindre 7071 n'est pas être authentifié : 2332 ne contourne pas l'auth de Jetty, mais les contrôles d'un
frontal — absent ici. La console reste gardée par l'authentification d'administration et, en production, par
un `ADMIN_NETWORKS` resserré.)

Conclusion : sur les deux chemins, CVE-2026-2332 n'a pas de prise chez nous.

## Les options

### (a) Rétroporter le correctif sur 9.4.58

- **CVE-2026-2332** : adapter le correctif public de Jetty 12 (`ff9eb742`) vers le `HttpParser` de 9.4.58.
  Même module (`jetty-http`), donc faisable, mais **pas un *cherry-pick*** : la machine à états du parseur
  diffère entre 9.4 et 12, c'est un portage manuel de ~350 lignes dans un code critique, avec sa batterie
  d'essais à reprendre. Un bug de portage casserait **toutes** les requêtes. Coût moyen, risque moyen.
  S'ajouterait à notre série comme un patch de recette, à la suite du 0018.
- **CVE-2026-10050** : le correctif public (~2500–3200 lignes, réécriture de l'auth Digest) est
  disproportionné, et **sans objet** (faille non atteignable). À ne pas faire.
- **Licence** : Jetty est **EPL-2.0 OR Apache-2.0**. Reprendre et adapter un commit public dans notre
  construction de 9.4.58 est permis ; on note l'origine du commit dans l'en-tête du patch.
- **Règle des 8 jours** : sans objet ici — on ne monte pas vers une version publiée (il n'y en a pas de
  publique au-delà de 9.4.58) ; on rétroporte un commit dans une source qu'on construit déjà.

### (b) Jetty 12 (`ee8`, `javax`)

La vraie mise à jour. `ee8` garde `javax.servlet`, donc les servlets et filtres de Zimbra peuvent tourner,
mais le chantier est lourd. Il porte surtout sur `zm-jetty-conf` — un seul fichier câblé à la main,
`jetty.xml.production` (1042 lignes, DTD `configure_9_3.dtd`), qui monte 9 connecteurs, deux
`HttpConfiguration`, deux `SslContextFactory`, un `RewriteHandler` d'environ 35 règles, un `GzipHandler`,
un `NCSARequestLog` et le `SpnegoLoginService` :

- **Modèle de configuration réécrit** : Jetty 12 = `jetty-core` + modules d'environnement `ee8`, nouvel
  enchaînement des `Handler` (`Handler.Wrapper`/`Handler.Sequence`), mécanique de démarrage changée
  (`-Djava.endorsed.dirs` et `-DSTART=.../start.config` de `jettyrc` n'existent plus).
- **Classes et modules disparus** : les **continuations** (`org.eclipse.jetty.continuation`, demandées par
  `jettyrc` et importées par `zm-mailbox`) sont **supprimées** dès Jetty 10 → à porter en servlets
  asynchrones ; `NCSARequestLog` → `CustomRequestLog` ; `MsieSslRule` retiré ; `GzipHandler` repackagé ;
  les modules websocket et jsp/jstl changent de nom et d'API.
- **Code Zimbra à recompiler** : les classes maison compilées contre les API 9.4 —
  `com.zimbra.common.jetty.PortRule` (règle de réécriture qui réserve `/service/certauth` au port
  client-cert) et `JettyMonitor` — plus la revalidation des ~35 règles de réécriture.
- **Reconstruction** : `zm-mailbox` compile contre les jars 9.4 (`jetty-servlet`, `jetty-servlets`…) ;
  il faudrait recompiler contre `ee8` et vérifier chaque point d'intégration (SPNEGO, `BasicAuthenticator`,
  `EwsAuthenticator`). Pas de `DoSFilter` ni de `ProxyServlet` en service — autant de moins à porter.

Coût élevé, risque élevé (régressions d'authentification, de réécriture, de websocket), mais gain durable :
les deux CVE et les suivantes disparaissent, et on rejoint une branche entretenue. Migration « mécanique
mais non triviale » — le gros du travail manuel est la recompilation de `PortRule`/`JettyMonitor` et la
revalidation des règles.

### (c) Parade, en attendant

- **CVE-2026-2332** : c'est l'état déjà en place, pas un travail à faire. (i) Le pare-feu confine déjà les
  connecteurs sur 0.0.0.0 (8443, 7072, 7073, 7074 jetés par la plage 7000-8999) — vérifié sur la beta.
  (ii) nginx réécrit le corps et proxifie mailboxd en HTTP/1.0 sur les deux chemins (web et admin) : déjà le
  cas, à garder. Il n'y a **pas** de levier côté Jetty 9.4 (aucun bouton ne change l'analyse des extensions
  de *chunk*). Le seul reste est de **resserrer `ADMIN_NETWORKS`** en production pour que le 7071 ne soit pas
  ouvert à tous comme sur la beta — hygiène de déploiement, sans effet sur 2332 lui-même (l'accès direct
  n'ouvre rien à la contrebande). Coût faible, pas de correctif de code.
- **CVE-2026-10050** : sans objet (pas d'auth Digest). Si l'on activait un jour une auth Digest Jetty, ne
  pas le faire tant qu'on est sur 9.4.

## Vérifié sur la beta, et ce qui reste

**Fait** (relevé de la beta, lecture seule) : `ss -ltnp` et le pare-feu confirment les connecteurs ci-dessus,
et que la plage 7000-8999 du `nft` jette 8443, 7072, 7073 et 7074 ; sondé de l'extérieur, seuls 443, 7071 et
9071 répondent. La configuration de nginx confirme que les deux chemins (web et admin) réécrivent le corps et
proxifient en HTTP/1.0. L'exposition de CVE-2026-2332 est donc constatée, pas supposée.

**Reste** :
- **Hygiène de déploiement** : resserrer `ADMIN_NETWORKS` en production (la beta = `0.0.0.0/0`, choix du mainteneur)
  pour que le 7071 d'administration ne soit pas ouvert à tous. Sans effet sur 2332, mais c'est la bonne porte.
- **Seulement si l'on retenait l'option (a)** : chiffrer le portage en comparant le `HttpParser` de 9.4.58 à
  celui de Jetty 12 (`ff9eb742`). Pas nécessaire au vu de ce qui précède.
