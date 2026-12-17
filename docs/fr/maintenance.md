# Maintenance de Fluid-NG : correctifs de sécurité et montées de version

Document de conception, 2026-11-05. Il décrit comment Fluid-NG suit l'amont et publie ses
correctifs. Le déploiement sur un parc donné relève de son exploitant et n'est pas décrit ici.

## Décisions

| | Décision |
|---|---|
| Intégration continue | Le GitLab du projet, avec un runner dédié : une VM amd64 hors production (environ 8 vCPU, 16 Go de RAM, 200 Go de disque). Une construction Zimbra complète est lourde, elle ne doit pas partager une machine de service. |
| Signature | **Hors CI.** La clé GPG du dépôt apt reste sur une machine de signature, et chaque publication est signée par une action humaine. Un runner compromis ne peut ainsi rien publier de signé. |
| Priorité | La sécurité passe avant le reste, sur tout ce que le projet livre. Analyser vite. Si on ne peut pas corriger, bloquer par une contre-mesure provisoire. Corriger vite, livrer vite. |
| Délais des correctifs | Pas de délai garanti : selon la criticité, au mieux. Une faille sur une partie exposée (proxy, authentification, webmail) passe devant tout le reste. |
| Montées de version | On suit l'amont : versions 10.1.x, puis 10.2 et les suivantes. C'est un coût récurrent, accepté. |

## Ce qu'on maintient

| Flux | Source | Rythme | Difficulté |
|---|---|---|---|
| Cœur Zimbra FOSS (zm-mailbox, zm-web-client, zm-nginx-conf, zm-onlyoffice, zm-core-utils, zm-build…) | Dépôts GitHub de Zimbra | Environ une 10.1.x par mois | Les tags FOSS arrivent avec environ 40 jours de retard ; les correctifs apparaissent avant dans develop, sous forme de commits ZS-/ZBUG- (voir [foss-10.1.21.md](foss-10.1.21.md)). |
| Paquets tiers (environ 190 : OpenJDK, nginx, OpenLDAP, Postfix, MariaDB, OpenSSL…) | `repo.zimbra.com/apt/1010`, public | Celui de Zimbra | On les reprend tels quels. On ne reconstruit qu'en cas de CVE critique sur lequel Zimbra traîne. |
| Paquets de ce dépôt (`paquets/`, dont zimbra-onlyoffice) | Artefacts officiels des éditeurs, épinglés par SHA-256 (`amont.json`) | Celui de l'éditeur | Nous seuls en sommes responsables. |
| Webmail (projet front) | Modules Go, htmx | Continu | Pas de dépendance publiée depuis moins de 8 jours. |

## Le pipeline

### 1. Veille (tâche planifiée, chaque nuit)
Chaque nouveauté ouvre un ticket, un par sujet, avec sa source. La veille regarde :
- les nouveaux tags et les commits ZS-/ZBUG- des dépôts Zimbra que l'on construit ;
- le Security Center et les notes de version de Zimbra ;
- les index de `repo.zimbra.com`, pour les versions des paquets tiers, et parce qu'une nouvelle NE est le signal
  qu'il faut reconstituer une FOSS ;
- les sorties d'ONLYOFFICE Document Server ;
- les CVE (OSV) touchant un composant de nos SBOM ;
- ce qui se publie ailleurs : Carbonio, SOGo et les autres projets dont un module s'inspire, les avis de sécurité
  de ces projets, et Ubuntu pour les paquets tiers.

Pour front : `govulncheck`, et Renovate avec `minimumReleaseAge: "8 days"`. Renovate est lui-même installé dans une
version publiée depuis plus de 8 jours.

### 2. Construction
- Les recettes de `outils/conteneur/` (zm-build, Java 8, amd64), pour Ubuntu 22.04 et 24.04, et `construire.py`
  pour chaque paquet de `paquets/`.
- Images épinglées par digest et `SOURCE_DATE_EPOCH` : deux constructions du même commit doivent donner les mêmes
  octets.
- Chaque construction sort les paquets, leurs empreintes et une SBOM.
- Versions : pour les paquets de `paquets/`, celle de l'amont plus une révision Fluid-NG (`10.0.0.169-zcsng4`) ;
  pour ceux de zm-build et des recettes tierces, celle de l'amont suivie de `+zcsng<n>`
  ([fabrication.md](fabrication.md), « Versions »).

### 3. Essais
1. Essais unitaires, puis `verifier.py` de chaque paquet : contenu identique à l'amont, propriété, et aucun script
   qui rende l'arbre à l'utilisateur de service.
2. Essai du paquet en conteneur (`paquets/*/essai-conteneur.sh`) : dpkg, puis **les scripts que root lance après
   l'installation**, puis le service démarré sous son vrai utilisateur jusqu'à son healthcheck. Vérifier la seule
   propriété des fichiers ne suffit pas. zimbra-onlyoffice zcsng2 avait des fichiers correctement possédés, mais une
   configuration illisible par docservice. zcsng3 a été corrigé à l'installation, mais un script lancé ensuite en
   root rendait à nouveau des bibliothèques à zimbra.
3. Installation complète sur une VM jetable : `zmsetup` sans interaction, puis un essai de bout en bout (connexion
   SOAP, envoi et réception d'un message, proxy, healthcheck OnlyOffice, aperçu d'une pièce jointe).

### 4. Publication
Deux canaux apt, `testing` et `stable`. Le CI dépose des paquets non signés avec leurs empreintes ; la signature et
le passage en `stable` sont faits à la main, hors CI. Un paquet ne passe en `stable` qu'après avoir tourné sur un
serveur pilote, qui n'héberge pas d'utilisateurs extérieurs.

## Trois circuits

- **Urgence** : une faille exploitée ou facile à exploiter sur une partie exposée. Voir « Réagir à une faille ».
- **Correctif de sécurité** : on reporte le ou les commits sur la branche Fluid-NG de la version en cours, on ne
  reconstruit que les paquets touchés, et on monte la révision. Pour l'essai d'installation complète, la criticité
  décide. **Pour un paquet de l'archive, ce circuit ne sert pas encore : `apt-get upgrade` ne corrige pas un paquet
  de la GA.** L'installeur tient les paquets de la GA installée à leur version (`docs/installeur.md`, « Les paquets
  de la GA »), et un correctif livré par apt n'est plus candidat. Deux voies, à décider avant que ce circuit serve :
  - une commande de l'installeur qui lève le pin pour des paquets nommés ;
  - un composant par GA dans le dépôt, dont la source du serveur nomme sa GA.
  Un correctif d'un paquet tiers (une recette) n'est pas concerné : il passe par apt. Une mise à jour par
  l'installeur ne laisse aucun de nos paquets en retard sur le dépôt (règle du mainteneur, 2026-11-09 ;
  `docs/installeur.md`, « Nos paquets à jour »). La même montée, simulée, les `zimbra-*` Zimbra arrêté puis les
  `fluid-ng-*`, servira ce circuit entre deux GA ; elle n'a pas encore de commande à elle.
- **Montée de version** : passage complet, VM jetable obligatoire, et quelques jours sur le pilote avant `stable`.

## Réagir à une faille

La cible interne, sans garantie : sur une partie exposée, l'analyse le jour même, et la contre-mesure dans la foulée
si le correctif n'est pas prêt.

1. **Analyser.** Un module d'investigation, `outils/faille/`, part d'une CVE ou d'un avis et rend une fiche : sommes-nous
   touchés, quel composant et quelle version d'après les SBOM, quel chemin est exposé, l'exploit est-il public, quel
   commit corrige. Il réutilise `chercher_commits.py`, `commits_dans_binaires.py` et `comparer_classes.py`. Il cherche
   le correctif dans cet ordre : amont, notes de version et binaires NE (le comportement, jamais le code), projets
   voisins, paquet Ubuntu. Sans correctif publié, il part de la description de la faille et du code que nous
   construisons.
2. **Bloquer si on ne peut pas corriger.** Une contre-mesure provisoire se livre sans reconstruire Zimbra :
   - une règle dans `/etc/fluid-ng/nginx.d`, pour refuser ou limiter un chemin ;
   - un attribut Zimbra qui coupe la fonction, ou un service arrêté ;
   - le retrait d'un module par son `remove`, qui rend la route d'origine ;
   - une règle côté MTA quand la faille passe par le mail.

   Chaque contre-mesure a un test qui montre le blocage, un retour arrière, et une note de ce qu'elle coupe pour les
   utilisateurs. Elle part dans un petit paquet `fluid-ng-contre-mesures`, avec une date de revue.
3. **Corriger.** Le plus petit report possible, avec un essai qui rejoue l'attaque et reste dans la suite. On vérifie la
   licence avant de reprendre le code d'un autre projet. Si elle ne convient pas, on réécrit à partir du comportement.
4. **Livrer.** Seuls les paquets touchés sont reconstruits. Les essais 1 et 2 ne se sautent jamais. La VM jetable et le
   passage sur le pilote se réduisent selon la criticité, et ce choix se consigne. La signature reste humaine.
5. **Fermer.** On retire la contre-mesure, on publie la note, et on garde l'essai.

La règle des 8 jours sur les dépendances a une seule exception : un correctif de sécurité critique, sur décision
humaine consignée.

Ce circuit se répète à blanc, par exemple sur ZS-176 et ZS-177 : le chronomètre dit où il faut encore outiller.

## Chaque module, dès sa création

Un module (`fluid-ng-front`, `fluid-ng-eas`…) ne se conçoit pas sans sa maintenance. Dès le premier paquet :
- son CI : essais, `govulncheck` ou l'équivalent de son langage, SBOM, construction reproductible ;
- ses sources dans la veille : l'amont dont il s'inspire, et ses dépendances ;
- sa commande `install|status|remove`, rejouable, dont `remove` sert aussi de coupure d'urgence ;
- un `essai-conteneur.sh`, et une place dans l'essai de bout en bout de la VM jetable.

Rien de ce que root exécute ou écrit ne vit sous `/opt/zimbra` : `zmfixperms` rend `/opt/zimbra/conf` à zimbra, et son
mode `-extended` la plupart de l'arbre. Un module se range sous `/usr/lib`, `/usr/sbin` et `/etc/fluid-ng`, et son service
tourne sous son propre utilisateur.

## Reconstituer une FOSS avant son tag

C'est la méthode de la 10.1.21 (`outils/chercher_commits.py`, `commits_dans_binaires.py`, `comparer_classes.py`). On
retrouve dans les jars d'une version NE les empreintes (classes, chaînes, attributs) des commits publics de develop,
puis on reporte ces commits sur le tag précédent. On ne reprend aucun code Network : seulement la liste des commits
publics que la version contient.

**Dépendance** : il faut les jars NE de la version. Pour la 10.1.21, ils venaient de paquets tiers. **À vérifier** :
peut-on télécharger les paquets NE de `repo.zimbra.com` ? Sinon, on attend le tag FOSS, et on ne reporte en avance
que les correctifs de sécurité identifiés par leur ticket.

## Risques

- Zimbra ralentit encore, voire cesse de publier les sources FOSS. La veille doit le voir tôt : plusieurs mois sans
  commit public rouvrent la question.
- La reconstitution avant tag dépend des binaires NE (voir ci-dessus).
- Le coût des montées de version, accepté. Il faut l'outiller pour qu'il reste supportable.

## Mise en place, par étapes

1. Le premier essai d'installation de l'archive FOSS, sur une VM jetable : tout le reste en dépend.
2. Le runner CI, sur une VM dédiée.
3. Le CI de `paquets/zimbra-onlyoffice` (construction, `verifier.py`, `essai-conteneur.sh`) : le plus petit cas,
   pour éprouver le runner.
4. La veille automatisée, qui ouvre des tickets.
5. Le module d'investigation et le paquet de contre-mesures, puis une répétition à blanc du circuit d'urgence.
6. Le CI de la FOSS complète, pour Ubuntu 22.04 et 24.04.
7. L'essai d'installation de bout en bout, à chaque construction.
8. Les canaux apt `testing` et `stable`, avec la signature hors CI.
9. front et les autres modules : Renovate, `govulncheck`, et leurs essais dans le CI.

## Questions ouvertes

- D'autres parcs que le nôtre consommeront-ils Fluid-NG ? Si oui, il faut des canaux et une documentation
  d'exploitation pensés pour eux dès le départ.
- La source des jars NE (voir plus haut).
- La signature humaine en urgence : qui signe quand la personne habituelle n'est pas joignable ?
