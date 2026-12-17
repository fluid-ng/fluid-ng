# cluebringer (policyd v2) : relecture

Relecture du 2026-11-09, demandée après le lot 14. Rien n'est changé : ni la recette, ni l'installeur. La décision
reste à prendre.

**Sources lues** :
- la source que construit notre recette (patch 0042), policyd 2.1 au commit `cf484f1b` : `cbp/modules/`,
  `database/*.tsql` ;
- zm-build 10.1.21 (`zmsetup.pl`), zm-core-utils 10.1.21 (`zmcbpolicydctl`, `zmcbpolicydinit`) ;
- zm-mta 10.1.10 (`cbpolicyd.conf.in`, `zmconfigd/*.cf`), zm-ldap-utilities 10.1.0 (`conf/zmconfigd.cf`) ;
- les attributs `zimbraCBPolicyd*` de `zimbra-attrs.xml` (zm-mailbox 10.1.21) ;
- notre recette `thirdparty/cluebringer`, et notre installeur.

## En bref

- **Éteint par défaut**, chez Zimbra comme chez nous. Il s'allume par un service LDAP, pas par l'installation.
- **Allumé, un seul module est actif** : Quotas. Il ne porte des limites que sur la politique d'exemple « Test »,
  qui ne vise que les expéditeurs `@example.net` : en pratique, rien n'est limité.
- **Ce qu'il apporte** se fait en partie dans Postfix et dans SpamAssassin. Seuls les quotas par compte expéditeur,
  qui servent à freiner un compte volé, n'ont pas d'équivalent tout fait.
- **L'amont est archivé.** Tout correctif est à nous, sur environ 4 000 lignes de Perl pour les seuls modules, et sur
  ses dépendances.
- **Recommandation** : le garder éteint et ne pas le proposer, le garder pour les serveurs qui l'emploient déjà, et
  préparer un remplacement limité aux quotas d'envoi. Voir « Recommandation ».

## Est-il actif par défaut, et comment s'allume-t-il ?

- `zmsetup.pl` pose `RUNCBPOLICYD="no"` à toute nouvelle installation. En mise à jour, il reprend l'état du serveur
  (`isServiceEnabled("cbpolicyd")`).
- Notre installeur passe `RUNCBPOLICYD="no"` dans les réponses de `install.sh`. Une mise à jour garde ce que le
  serveur avait.
- Le paquet est pourtant installé partout où l'est le MTA : `zimbra-mta-components` dépend de `zimbra-cluebringer`.
  Le code est donc présent, mais il ne tourne pas.
- Pour l'allumer, il faut ajouter `cbpolicyd` à `zimbraServiceEnabled` sur le serveur MTA. Ensuite :
  - `zmcbpolicydctl start` crée la base au premier démarrage (`zmcbpolicydinit`). Elle est en SQLite, dans
    `/opt/zimbra/data/cbpolicyd/db/cbpolicyd.sqlitedb`, et prend les gabarits `database/*.tsql`, exemples compris.
    Tous les domaines de Zimbra sont ajoutés au groupe `internal_domains` ;
  - zmconfigd ajoute `check_policy_service inet:localhost:10031` à `smtpd_sender_restrictions`,
    `smtpd_recipient_restrictions` et `smtpd_end_of_data_restrictions` de Postfix (`zmconfigd.cf`, section
    `cbpolicyd`). Sans le service, ces trois listes n'interrogent rien.
- cbpolicyd n'écoute que sur `127.0.0.1:10031` (patch 0003 de zm-mta). Les fichiers de l'interface web (`webui/`, en PHP) étaient
  livrés dans `/opt/zimbra/common/share/webui`, mais aucun serveur ne les servait : ils ne sont plus livrés (patch 0128 des
  paquets).

## Quels modules tournent dans la configuration livrée ?

`cbpolicyd.conf.in` charge les huit modules : Core, AccessControl, Accounting, Amavis, CheckHelo, CheckSPF,
Greylisting et Quotas. Chacun ne s'active que si son attribut LDAP est vrai :

| Module | Attribut | Défaut |
|---|---|---|
| AccessControl | `zimbraCBPolicydAccessControlEnabled` | FALSE |
| Accounting | `zimbraCBPolicydAccountingEnabled` | FALSE |
| Amavis | `zimbraCBPolicydAmavisEnabled` | FALSE |
| CheckHelo | `zimbraCBPolicydCheckHeloEnabled` | FALSE |
| CheckSPF | `zimbraCBPolicydCheckSPFEnabled` | FALSE |
| Greylisting | `zimbraCBPolicydGreylistingEnabled` (et `…TrainingEnabled`) | FALSE |
| Quotas | `zimbraCBPolicydQuotasEnabled` | **TRUE** |

**Ce que fait Quotas avec la base livrée.** La base d'exemple définit cinq politiques :
- Default : tout le courrier ;
- Default Outbound, Default Inbound et Default Internal, selon les groupes `internal_ips` (`10.0.0.0/8`) et
  `internal_domains` (`@example.org`, `@example.com`, puis les domaines de Zimbra) ;
- Test : les expéditeurs `@example.net`.

Les seuls quotas définis portent sur Test : 10 messages et une taille cumulée de 8 000 par destinataire et par
heure, puis 12 messages par `/24` expéditeur et par heure, avec REJECT au-delà. Le domaine `example.net` est réservé
(RFC 2606). Allumé tel qu'il est livré, cbpolicyd n'applique donc aucune limite au vrai courrier. Il ne sert qu'une
fois ses politiques écrites, par `cbpadmin` ou dans la base.

**Une panne compte.** Allumé, cbpolicyd est sur le chemin de chaque transaction SMTP. Si Postfix ne le joint pas, il
répond par défaut par un refus temporaire (`smtpd_policy_service_default_action`, 451) : le courrier attend. Côté
base, `zimbraCBPolicydBypassMode` vaut `tempfail` par défaut.

## Que fait chaque module ?

Tous, sauf Amavis, agissent à l'étape RCPT. Quotas et Accounting agissent aussi en fin de message, pour les tailles.
Chacun suit la politique qui correspond à l'expéditeur, au destinataire et à l'adresse du client.

| Module | Rôle | Équivalent hors de cbpolicyd |
|---|---|---|
| AccessControl | un verdict fixe par politique (REJECT, DEFER, HOLD, DISCARD, OK…) | tables `check_client_access`, `check_sender_access`, `check_recipient_access` de Postfix |
| Accounting | compte les messages et les tailles par clé (expéditeur, destinataire, adresse) et par période, avec des limites facultatives | rien de tout fait |
| Amavis | des réglages d'amavis (scores, contournements) par politique, lus par amavis dans la base de policyd | sans objet chez Zimbra : amavis n'est pas configuré pour la lire |
| CheckHelo | liste noire et liste blanche de HELO (la base livre 127.0.0.1, localhost…), HELO conforme à la RFC, résolution DNS, et détection des HELO qui changent à chaque connexion | `smtpd_helo_restrictions` de Postfix (`reject_invalid_helo_hostname`, `reject_non_fqdn_helo_hostname`, `reject_unknown_helo_hostname`), postscreen |
| CheckSPF | vérifie SPF (Mail::SPF), puis refuse ou ajoute un en-tête selon la politique | les règles SPF de SpamAssassin, déjà passées par amavis ; ou policyd-spf |
| Greylisting | greylisting par triplet (adresse, expéditeur, destinataire), avec liste blanche et liste noire automatiques, et un mode d'apprentissage | les tests de postscreen après le 220 ; ou postgrey |
| Quotas | limite le nombre et la taille cumulée des messages par clé (expéditeur, compte SASL, destinataire, adresse ou réseau) et par période | partiel : `anvil` de Postfix limite par client (`smtpd_client_message_rate_limit`), pas par compte |

## Que coûte un amont archivé ?

- **Aucun correctif ne viendra.** policyd.org le dit « Historical · read-only ». Sa dernière version publiée est la
  2.0.14, et la branche 2.1 que livre Zimbra n'a jamais été publiée. L'adresse git de la recette ne sert plus le
  projet : la source est maintenant le paquet source de Zimbra (patch 0042).
- **Le code devient le nôtre.** Les modules font environ 4 000 lignes de Perl (Greylisting 1 041, Accounting 818,
  Quotas 769, CheckHelo 726…), plus le cœur et la boîte à outils awitpt. Une faille, un changement de Perl ou de
  module CPAN : c'est à nous de corriger, puis d'essayer.
- **Les dépendances restent à suivre**, et certaines n'ont pas d'autre consommateur :
  - Net-Server, Cache-FastMmap, Config-IniFiles ;
  - DBI et DBD-SQLite, dont la SQLite embarquée est une 3.8.10, de 2015 ;
  - Mail-SPF, Net-DNS, Net-CIDR, TimeDate.

  La famille 4 de l'inventaire en suit déjà une partie.
- **Le paquet est installé partout**, même éteint : le code est sur chaque MTA, avec l'interface web en PHP, qui n'est
  pas servie.
- **Aucun essai** ne couvre aujourd'hui cbpolicyd allumé, ni dans la chaîne, ni sur la VM.

## Recommandation

1. **Le garder éteint, et ne pas le proposer** à une nouvelle installation. C'est déjà le cas : rien à changer.
2. **Le garder dans les paquets** pour l'instant. Un serveur Zimbra qui l'emploie, avec ses politiques, doit
   continuer à fonctionner après la mise à jour vers Fluid-NG. Le retirer casserait sa chaîne Postfix, à cause des trois
   `check_policy_service`.
3. **Pour les besoins courants, renvoyer à Postfix et à SpamAssassin**, dans la documentation de l'exploitant :
   restrictions HELO, tables d'accès, `anvil` pour le débit par client, SPF par SpamAssassin, postscreen. Ce sont des
   fonctions maintenues, sans démon de plus.
4. **Remplacer seulement les quotas d'envoi par compte**, le seul besoin sans équivalent : freiner un compte volé qui
   envoie du spam. Un petit service de politique à nous, en Go comme le correcteur, ferait ce sous-ensemble. Ses
   limites viendraient de LDAP (par classe de service), et il répondrait sur le même protocole de politique de
   Postfix. Il ne ferait ni greylisting, ni SPF, ni HELO : Postfix et SpamAssassin les font. C'est un chantier à part,
   à décider.
5. **Fait (patch 0128 des paquets)** : `webui/` n'est pas livré dans le paquet.

Si l'on préfère ne rien remplacer, les points 1 à 3 suffisent. cbpolicyd reste alors un composant figé, à n'allumer
qu'en connaissance de cause.
