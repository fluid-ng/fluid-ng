# Journal des versions de Fluid-NG

Ce qui change à chaque version construite de Fluid-NG (anciennement zcs-ng), notre distribution de
Zimbra 10.1.21 FOSS reconstruite entièrement chez nous, du plus récent au plus ancien. Chaque version porte un
numéro `10.1.21_GA_<n>`, qu'on appelle ici « GA <n> » ; il est visible dans « À propos » de la console et dans
`/opt/zimbra/.fluidng-version`. On note ce qui se voit à l'usage : fonctions, corrections, versions des
composants tiers (MariaDB, OpenLDAP, nginx…) et des modules, et où la version tourne.

Certains correctifs reprennent des **correctifs de sécurité de l'amont** ; leur détail sera publié plus
tard. Rien ici ne décrit une faille.

## GA 159 — 2027-01-01

- **ActiveSync : un rendez-vous changé depuis un téléphone garde son fichier joint.** (`fluid-ng-eas` 0.2.6)
- **ActiveSync : l'heure ou le rythme d'une série dont une date a été modifiée ne se change pas depuis un téléphone**, pour que les dates modifiées et leurs fichiers restent : le téléphone reprend la version du serveur. À faire au webmail ou sur l'ordinateur. Une série dont une date a été retirée ne change pas non plus de jour depuis un téléphone : la date reviendrait.
- **Console : la page d'un domaine dit si son courrier est bien reçu, et crée la clé DKIM.** Elle vérifie la signature DKIM, SPF, DMARC et le nom inverse de l'adresse du serveur, chacun avec le geste à faire et l'enregistrement à publier. Un domaine sans clé DKIM peut en recevoir une là ; le bouton demande aussi le droit de modifier le domaine.
- **Console : le journal de l'agent des certificats tient une opération par ligne** (heure, action, résultat, demandeur, une phrase quand quelque chose a échoué), les étapes se dépliant dans la ligne.
- **Webmail : un lien `tel:` écrit par l'expéditeur s'appelle**, sous une forme stricte (des chiffres, un `+` en tête, `- . ( )`) ; un lien qui affiche un numéro et en compose un autre est signalé. Les autres liens d'appel restent du texte.
- **Webmail : un brouillon fermé après un enregistrement automatique garde ses pièces jointes**, et quitter la page demande d'abord confirmation tant qu'un fichier n'est pas enregistré.
- **Webmail : pendant une coupure du serveur de messagerie**, une page dit de réessayer dans un instant (503 avec `Retry-After`), un brouillon qui n'a pas pu être écrit est retenté tout seul, et une adresse suspendue lit le temps à attendre.
- **Webmail : une réunion annulée se voit comme telle dans l'agenda** et ne reçoit plus de réponse ; elle propose d'être retirée.
- **Webmail : un geste sur une règle de tri vise la règle montrée**, même quand deux règles ont le même nom.
- **Webmail : accessibilité et petits écrans** : un lien « Aller au contenu », des bordures et des contrastes plus marqués, des cibles de 24 pixels, les pastilles de la liste et la barre d'onglets du téléphone sur les écrans étroits.
- **L'allemand, l'espagnol et l'italien** ont maintenant tous les textes que le français a (webmail, console, passerelle, commandes). Ils restent cachés : des premiers jets qu'aucune personne dont c'est la langue n'a relus.
- **Passerelle MCP : un certificat posé après l'installation est suivi** (public, ou de nouveau celui de Zimbra), sans relancer `configure`.
- **Limite connue, iPhone en ActiveSync** : le profil allume aussi Contacts et Rappels, que notre module ActiveSync ne synchronise pas encore. Dans le compte Exchange de l'iPhone, éteignez Contacts et Rappels : un contact ou un rappel rangé dans ce compte n'arrive pas au serveur.
- **Installeur**
  - Le port 25 propose les groupes d'échange de clés d'OpenSSL (X25519, prime256v1) : l'installeur écrit `main.cf` sous le verrou que Zimbra prend pour lui, `configure` réécrit l'une des deux
    lignes (`tls_eecdh_auto_curves`, `tls_ffdhe_auto_groups`) quand elle manque, sur un serveur déjà installé aussi, et `configure` et `status` essaient les deux groupes sur le port 25 et disent un refus en alerte.
    Sans `tls_ffdhe_auto_groups`, le port 25 ne propose que les groupes FFDHE, en TLS 1.3 : un expéditeur sans groupe FFDHE, ou limité à TLS 1.2, ne peut pas chiffrer, et envoie alors en clair
    ou attend, selon son réglage. Pour vérifier un serveur installé avant la GA 159 : `grep -cE '^tls_(eecdh_auto_curves|ffdhe_auto_groups) *=' /opt/zimbra/common/conf/main.cf`
    rend 2 ; s'il rend moins, lancer le `configure` de la GA 159, qui réécrit la ligne.
  - `configure` attend le redémarrage du filtre de courrier (trois minutes au plus) avant de lire l'état ; `status` seul attend apt trente secondes, puis dit « non vérifié ».
  - Une montée arrêtée peut recevoir une archive corrigée de la même GA de Zimbra ou d'une plus récente, pour le même système ; une reprise refuse une autre version de Zimbra.
  - `prepare-release-upgrade` se lance depuis le dossier de la nouvelle version et refuse, avant de rien retenir, une archive qui ne porte pas la série suivante avec un numéro de Zimbra plus grand.
  - Une ligne du fichier hosts que cloud-init déferait au prochain démarrage est dite avant.

## GA 158 — 2026-12-29

- **Les composants tiers qui lisent le courrier reçu passent à leurs versions de sécurité.**
  - ClamAV 1.4.7 : CVE-2026-76411, CVE-2026-76414 à CVE-2026-76417, CVE-2026-76421, CVE-2026-76422, CVE-2026-76430, CVE-2026-76515 et CVE-2026-76516, toutes atteignables par un message analysé.
  - SpamAssassin 4.0.3 et ses règles, avec les correctifs de sécurité de la 4.0.2 et de la 4.0.3 ; le greffon neuf de la 4.0.3 (ARC) reste éteint.
  - MIME-tools 5.524 (déni de service dans la lecture des paramètres MIME), Archive-Zip 1.70 (une archive forgée pouvait écrire hors du dossier d'extraction), Net::DNS 1.58 (CVE-2026-101340).
  - OpenSSL 3.5.10 (l'amont classe « Low » la plus grave de ses corrections) et XML-Parser 2.61.
- **Les changements d'une liste de distribution par quiconque n'est pas administrateur global sont contrôlés selon ses droits**, et un nom d'attribut que Zimbra ne connaît pas est refusé (`PERM_DENIED`). Correctif dans `zm-mailbox` (série de sources, patchs 0086 et 0087) ; rien à changer.
- **L'installeur crée les comptes d'apprentissage du spam et du non-spam et la quarantaine antivirus dans le domaine de messagerie.** Il les nomme dans le domaine de messagerie dans les réponses qu'il donne à l'installation de Zimbra, et `configure` crée ceux qui manquent à un serveur (un réglage vide, ou qui nomme un compte qui n'existe pas, en reçoit un neuf, et le cache de mailboxd est vidé), sans toucher à ceux qui existent.
- **L'installeur lance le programme d'écrans neuf quand le dossier en a un de confiance** (`fluid-ng-installer-screens`, listé dans `MANIFEST.sha256`, son `--selftest` rendant 0), et les écrans whiptail sinon.
- **Un nom qui mène à une adresse que la machine ne porte pas, ou nulle part, n'arrête plus une première installation.** Derrière un NAT, ou sans DNS, une machine qui n'a qu'une adresse IPv4 la prend pour le fichier des hôtes et le dit à la vérification et au résumé ; le DNS est aussi lu au-delà du stub de systemd-resolved, qui répondait depuis le fichier des hôtes (une image cloud avec `127.0.1.1` pour son nom était refusée alors que le DNS était juste).
- **`init` pose deux questions.** Il ne demande plus le pare-feu ni les réseaux des consoles (`FIREWALL=yes` est écrit ; les réseaux restent une ligne du fichier de réponses).
- **L'installeur dit à un programme ce qu'il fait.** Avec `FLUIDNG_INSTALLER_EVENTS=<fichier>`, chaque commande ajoute des événements JSON Lines (étapes, échec avec un code de raison stable, fin avec les adresses) ; `plan`, `hosts-plan` et `apt-modules` donnent le plan, le changement du fichier des hôtes et l'étape apt à un écran. Sans la variable, rien ne change.
- **Une première installation sur une image brute d'Ubuntu ne s'arrête plus dans `install.sh` sur le fichier des hôtes.** `install.sh` lit lui-même le fichier des hôtes et veut une
  ligne « adresse nom » pour le nom du serveur ; une image neuve n'a que `127.0.0.1 localhost`, ou la ligne `127.0.1.1 <nom>`, et la vérification passait (le nom est bon dans le DNS).
  Désormais, sur une machine sans Zimbra, l'installation écrit elle-même cette ligne, ôte le nom d'une ligne en `127.x` (les autres noms de la ligne restent), garde une copie
  datée du fichier, et le dit : la vérification le dit, et le résumé des écrans le montre avant « Installer ». Quand le nom ne mène à aucune adresse que la machine porte, ou que la
  ligne `127.0.0.1` commence par un autre nom que `localhost`, elle refuse avant toute action, avec la ligne à écrire. cloud-init, qui réécrit le fichier à chaque démarrage quand il
  le gère (depuis son modèle, quoi que dise cloud.cfg.d quand les données utilisateur disent true), voit son modèle corrigé aussi, avec une copie datée. La vérification voit aussi, avant l'installation, les autres refus d'`install.sh` sur une machine sans Zimbra (`perl`, `rsyslog`, liens symboliques,
  place, utilisateur `zimbra`).
- **Les écrans mettent leurs textes à la ligne selon la largeur du terminal.** L'écran de progression coupait ses deux lignes (l'étape et la consigne « Ne fermez pas cette fenêtre… ») ;
  il montre maintenant l'étape en mots simples et la consigne, à la ligne, avec la hauteur calculée, et rien du journal. L'écran d'échec, la vérification et le résumé sont mis à la
  ligne de même, et l'écran d'échec montre la fin de la sortie d'`install.sh` même quand il s'est arrêté de lui-même, sans ligne d'échec de zmsetup.
- **Le second facteur des administrateurs est facultatif, comme décidé.** `configure` l'exigeait de chaque administrateur, et les écrans de l'installeur
  mettaient le module de double authentification en avant et conseillaient de l'inscrire tout de suite, contre la décision « réglage, non exigé par
  défaut ». Désormais les écrans, le résumé et le texte de fin n'en parlent pas ; `fluid-ng-2fa` est posé avec les autres modules et reste éteint (proposé à
  aucun compte, exigé d'aucun), et Zimbra se comporte comme sans lui. `configure` ne pose rien sur les comptes, mais il ôte des administrateurs le seuil de
  mots de passe faux à 0 qu'il avait posé avec l'exigence, et qui laissait le mot de passe sans frein, et il allume le verrou de compte de Zimbra sur chaque administrateur (dix mots de passe faux verrouillent le compte
  une heure ; la commande qui le déverrouille et celle qui change le seuil sont dans la référence de l'installeur, « Verrou de compte des administrateurs »).
  Une exigence posée par un `configure` plus ancien reste :
  `status` le dit, avec la commande qui la lève. **Pour l'exploitant qui veut l'exiger** : `ADMIN_SECOND_FACTOR=yes` dans le fichier de réponses
  (`fluid-ng.conf.example`, la variable Ansible `fluid_ng_admin_second_factor`). **Pour l'activer plus tard** : dans la console, sur un compte ou une classe de
  service ; l'usager s'inscrit ensuite dans le webmail.
- **L'en-tête X-Mailer des messages que Zimbra envoie est « Fluid-NG », rien d'autre.** Zimbra écrivait « X-Mailer: Zimbra <version exacte> (<client>) » :
  la version exacte du serveur et le nom du client partaient chez chaque destinataire. L'en-tête vaut maintenant exactement `X-Mailer: Fluid-NG`, sans version ni nom de
  client, quel que soit le client (webmail du front, client classique, SOAP) ; un message soumis en SMTP garde l'en-tête que son client a écrit. Le réglage
  `zimbraSmtpSendAddMailer` garde son sens : `FALSE` n'écrit aucun en-tête. Correctif de `zm-mailbox` (série de sources, patch 0089) ; aucun réglage à changer.
- **L'adresse de l'usager ne part plus chez les destinataires.** Zimbra écrivait dans chaque message envoyé « X-Originating-IP: [<adresse de la connexion>] ».
  À la mise à jour (ou à la première installation), l'installeur passe le réglage global `zimbraSmtpSendAddOriginatingIP` à `FALSE`, **une seule fois** : il ne
  le fait que si la valeur est encore celle de Zimbra (`TRUE`), pose une marque, et ne le regarde plus ensuite. L'adresse reste dans les journaux du serveur.
  Ce réglage est global seulement (pas de choix par domaine). **Pour l'administrateur qui veut l'ancien comportement** : case « Ajouter X adresse IP d'origine aux
  messages » des paramètres globaux de la console d'administration de Zimbra, ou `zmprov mcf zimbraSmtpSendAddOriginatingIP TRUE` ; ce choix est gardé
  aux mises à jour suivantes.
- **Réglages de la configuration du filtre de courrier vérifiés à l'écriture.** `zimbraMtaMyNetworks` (des réseaux IPv4 ou IPv6 avec leur préfixe, séparés par des
  blancs) et `zimbraSpamSubjectTag` (un texte simple) sont vérifiés quand l'administrateur les écrit : une valeur qui n'a pas la forme attendue est refusée à
  l'écriture. Une valeur déjà posée n'est pas relue ; on peut toujours effacer un réglage.
- **Un compte virtuel externe n'envoie que depuis sa propre boîte** ; une demande d'envoi depuis une autre boîte est refusée (`PERM_DENIED`), rien n'est
  envoyé ni enregistré. L'envoi ordinaire n'est pas touché.
- **Le client classique isole le cadre invisible dont il se sert pour lire le HTML d'un message** (ouverture, réponse, citation, transfert) : ce cadre n'exécute ni script ni module ; la lecture du message se fait comme avant.
- **Les quatre veilles de `zmauditswatch` signalent par leur courrier d'alerte et leurs seuils**, sans commande.
- **Une mise à jour de paquet faite à la main laisse la configuration du serveur en place.** Le paquet `zimbra-common-mbox-conf` livre le squelette de
  Zimbra (69 octets) sous le nom `localconfig.xml.production`, non sous `localconfig.xml` : un `apt-get install ./x.deb` ou un `dpkg -i` du paquet sur un serveur
  en marche garde la vraie configuration. Son `preinst` met le fichier de
  la machine de côté et son `postinst` le remet (propriétaire, mode et lien gardés), ou le crée depuis le squelette à la première installation. Un fichier
  existant n'est jamais remplacé. La route de la GA (`fluid-ng-installer full-upgrade`) reste la seule voie prise en charge. Correctif dans `zm-mailbox` (série de
  sources, patch 0092).
- **La bibliothèque qui nettoie le HTML des messages passe de la version 20190610.7z de Zimbra à la version 20261110.1 de son amont** (Maven Central). Le paquet
  `zimbra-mbox-store-libs` l'installe sous son nom de version et déclare `Breaks: zimbra-common-core-jar` plus ancien que celui de la même livraison : apt ne peut
  pas installer la bibliothèque en gardant un `zimbrastore.jar` plus ancien, qui ne saurait pas afficher les messages HTML avec elle. Correctif dans `zm-mailbox`
  (série de sources, patchs 0093 à 0095), dans une série de sources neuve `zm-zcs-lib` (0001, 0002) et dans `zm-pkg-tool` (0003, un paquet peut déclarer `Breaks`).
- **Réglage de configuration locale `zimbra_strict_unclosed_comment_tag` à `false`** : le texte brut d'une balise qui ne peut pas être écrit sans risque est omis
  pour toute balise, et le reste du message est gardé ; la liste `zimbra_skip_tags_with_unclosed_cdata` n'est plus lue. Le réglage par défaut (`true`) est inchangé.
- **Limites d'envoi : le module `fluid-ng-limites`** (cbpolicyd de Zimbra, quotas par compte et par domaine) s'allume ou se coupe en une commande
  (`fluid-ng-limites-config`). Une installation neuve l'allume au premier `configure` ; une mise à jour ne l'allume jamais. Derrière : un refus de limite
  d'envoi a son propre code d'erreur et son message dans les clients (`zm-mailbox` 0096, `zm-ajax` 0003), la liste des destinataires n'appelle plus le service de
  politique (`zm-mta` 0001), un service muet ne diffère que les sessions authentifiées (`zm-mta` 0002, `zm-ldap-utilities` 0012), cbpolicyd n'écoute que sur
  127.0.0.1 (`zm-mta` 0003), `zmpostconf` accepte les classes du service de politique (`zm-core-utils` 0039), et `zmconfigd` oublie un service retiré de LDAP
  (`zm-jython` 0001). Le paquet de cbpolicyd ne livre plus son interface web en PHP, et ses composants Perl sont à jour (Net::Server 2.014, Cache::FastMmap 1.67,
  TimeDate 2.36, Mail::SPF 3.20261105).
- **Avant une mise à jour, l'installeur lit `smtpd_restriction_classes`.** Quand cbpolicyd est allumé et que le paramètre porte des classes de l'administrateur,
  l'installeur refuse l'archive dont `zmconfigd.cf` réécrit ce paramètre en entier (ces classes s'y perdraient), et signale les autres archives par une ALERT.
  La génération de `configure` change (génération 6). À partir de la GA 153, la mise à jour prend la route complète (l'archive change), dont le `configure` propre écrit la génération 6 : rien à lancer d'abord. Une GA ultérieure des services seuls ne demanderait un `configure` d'abord qu'à un serveur qui n'a pas passé celle-ci.
- **La version du paquet du client web se termine par le numéro de l'archive** (`zm-web-client` 0027) : une archive refaite ne donne jamais le même nom et la même version avec d'autres octets.
- **fluid-ng-front 0.12.0 (webmail)** : l'autoconfiguration de Thunderbird peut être servie (`autoconfig.<domaine>`) ; une fiche de contact se glisse sur un carnet et les boutons des formulaires de fiche restent à l'écran ; le webmail lit les points d'accroche des plugins du cœur ; le rendu de la lecture est rangé dans un paquet à part.
- **fluid-ng-admin 0.16.0 (console)** : le certificat de Let's Encrypt peut porter `autoconfig.<domaine>` ; un compte hors des droits d'un administrateur délégué répond comme un compte absent.
- **fluid-ng-gateway 0.6.1** : le rendu de la lecture est rangé dans un paquet à part (sans changement visible).
- **Le réglage qui garde l'adresse de l'usager hors des messages prend effet tout de suite.** L'installeur écrivait `zimbraSmtpSendAddOriginatingIP` à `FALSE` dans l'annuaire, mais le service de courrier gardait la valeur lue et continuait d'écrire `X-Originating-IP` tant que son cache de configuration n'était pas vidé (vu sur un serveur mis à jour par la GA 153 : l'annuaire disait `FALSE`, le service `TRUE`, 53 minutes plus tard). L'installeur vide maintenant ce cache après le réglage (`zmprov fc config`) et lit la valeur comme le service la lit ; il ne pose sa marque que si cette valeur est `FALSE`, et dit la sortie sinon. **Un serveur déjà mis à jour par la GA 153 et qui y reste** : lancer une fois `zmprov fc config` en `zimbra` (la mise à jour vers la GA 154 redémarre le service de courrier, qui relit alors l'annuaire).
- **La clé d'essai `APT_KEY` peut servir avec l'archive en dossier** (pas d'`ARCHIVE` dans les réponses), ce qui est la pose du kit. L'installeur la refusait, car `MANIFEST.sha256` vérifie le fichier de clé du dossier ; il laisse maintenant le dossier tel quel, vérifié en entier, et lance `install.sh` depuis une copie de l'arbre faite de liens, où les fichiers de clé sont ceux de la clé d'essai. Pour les essais seulement ; la ligne « test key APT_KEY=… » est toujours dite.
- **L'agent Let's Encrypt et le socket de santé du webmail ont des noms anglais** (`fluid-ng-admin` 0.17.0, `fluid-ng-front` 0.13.0, `fluid-ng-migrer` 0.1.4).
  Les unités et sockets `fluid-ng-admin-acme-defi.socket`, `-gestes` et `-relance` (et les deux modèles) deviennent `-challenge`, `-actions` et `-renewal`, le
  socket du défi HTTP-01 devient `challenge.sock`, et `fluid-ng-front-sante.socket` devient `fluid-ng-front-health.socket`. À la mise à jour, le migrateur
  reprend ce que l'administrateur avait : les unités qui tournaient tournent sous leur nom neuf (le socket neuf écoute, la route du proxy est réécrite et le
  proxy rechargé, et seulement alors l'ancien socket s'arrête), les unités activées le restent, les surcharges de l'administrateur suivent les noms neufs. Le
  magasin des opérations de l'agent garde son dossier. Un serveur qui saute la GA d'avant est repris de la même façon. Rien à faire, sauf qu'un script ou une sonde
  qui nomme les anciennes unités doit passer aux noms neufs.
  Quand la mise à jour ne peut pas finir le déplacement (l'installation de la configuration échoue, ou les anciennes unités ne s'arrêtent pas), le message du paquet le dit et donne les commandes à lancer
  ensuite, dans cet ordre : `fluid-ng-admin-config install` (ou `fluid-ng-front-config install`) si elle a échoué, puis `/usr/lib/fluid-ng/fluid-ng-migrer interne-fin <paquet> /usr/lib/fluid-ng/noms-internes.tsv`, avec le chemin entier (`fluid-ng-admin` 0.17.2, `fluid-ng-front` 0.13.2).
  **Revenir à la GA d'avant** (ce n'est pas une route prise en charge, dit ici pour l'administrateur qui en a besoin) : l'agent de la GA d'avant refuse le fichier d'état
  de celle-ci (`unknown field "window"`, une erreur 500 sur sa page) dès que l'agent de cette GA a écrit son état : sa première écriture après la mise à jour (une
  émission, un changement de mode, un retrait, ou sa propre vérification, environ toutes les douze heures). Remettre `etat.json.v2`, la copie gardée à côté du fichier
  d'état, à la place d'`etat.json` ; ce que l'agent a écrit après la mise à jour est perdu dans ce retour. Si la mise à jour échoue et que l'installeur revient seul à une GA d'avant le renommage (un paquet d'avant porte encore les anciens noms d'unités ; depuis une GA qui a déjà les noms neufs, rien n'est défait), il défait d'abord le renommage (le migrateur de cette GA
  est encore là : les unités neuves sont arrêtées, les anciens liens et les surcharges systemd (dossiers `.d`) de l'administrateur reprennent les anciens noms), puis remet les paquets et ferme les anciens
  sockets avant le rejeu. Si ce premier pas échoue, l'installeur le dit (`ALERT S4`) et continue : les surcharges restent alors sous les noms neufs, et les unités de la GA d'avant ne les appliquent plus.
  La mémoire du migrateur, `/var/lib/fluid-ng/migrer/fluid-ng-admin.interne` et `/var/lib/fluid-ng/migrer/fluid-ng-front.interne`, garde chaque déplacement fait, une ligne
  `d ANCIEN NEUF`. Pour chacune, lancer `mv -T NEUF ANCIEN`, puis `systemctl daemon-reload` et redémarrer les unités que porte ce dossier `.d` ; un fichier sans ligne
  `d` n'a rien à faire.
- **Deux corrections du webmail et de l'agent Let's Encrypt** (`fluid-ng-front` 0.13.2, `fluid-ng-admin` 0.17.2). Le titre de toutes les pages d'erreur du webmail
  était cassé (`{… %!s(bool=false)} — Fluid-NG`) : c'est de nouveau le refus. Et l'agent recharge le serveur de courrier (postfix) par `zmpostfix`, la seule voie
  que la règle sudo du compte `zimbra` permet depuis la GA 150 : il appelait `postfix` directement, ce que la règle refuse. Le rechargement d'avant est gardé quand `zmpostfix` est absent. Rien à faire si postfix a redémarré depuis la dernière émission de l'agent ;
  si l'agent a émis un certificat depuis la GA 150, lancer `postfix reload` une fois sous `zimbra` (il passe lui-même par `zmpostfix`), ou lire le certificat servi sur le port 25.
- **`fluid-ng-gateway` 0.7.0 et `fluid-ng-spell` 0.3.0** sont refaits du code de `fluid-ng/modules` de cette GA. Ils partagent le catalogue des textes du webmail :
  spell ne change que par ses textes ; la passerelle prend aussi la liste des expéditeurs de confiance du webmail (comparée par domaine, en A-labels), les comptes d'un import iCalendar et
  des interfaces pour les sources du cœur, et une petite retouche de son client de Zimbra : sans changement visible pour l'usager de la passerelle. `fluid-ng-eas` reste à **0.2.5** (binaire identique). `fluid-ng-convert` reste à **0.3.1** : sa nouvelle construction ne changerait que des textes,
  et la route des services ne le porte pas (il demande la route complète) ; il vient avec la prochaine GA de la route complète.
- **Composants tiers, à la version des paquets de Zimbra du 17 décembre** : `zimbra-core-components` **10.1.8 → 10.1.10** (il demande OpenJDK 17.0.21.1 ou plus
  et `zimbra-openjdk-cacerts` 1.0.14 ou plus), `zimbra-ldap-components` **10.1.5 → 10.1.7**, `zimbra-openjdk-cacerts` **1.0.13 → 1.0.14**,
  `zimbra-proxy-components` **1.0.17 → 1.0.18** (nginx reste à 1.30.9) et `zimbra-spell-components` **2.0.24 → 2.0.25**. Série de sources `packages` (patchs 0134 à 0138).
  Un paquet tiers qui change fait une archive neuve : cette GA se met à jour par la route complète.
- **Le webmail prend une liste d'adresses collée d'un coup, et l'administration joint Zimbra sous un certificat à plusieurs noms** (`fluid-ng-front` **0.13.3**, `fluid-ng-admin` **0.17.3**, `fluid-ng-gateway` 0.7.1, `fluid-ng-spell` 0.3.1). Coller deux adresses ou plus dans À, Cc ou Cci donne un destinataire chacune (le champ coupe sur la virgule, le point-virgule et le retour à la ligne, hors guillemets et chevrons, et lit « Nom <adresse> » avec son nom) ; une liste copiée d'Outlook (« Dupont, Jean <j@example.com>; Martin, Paul <p@example.com> ») ne coupe que sur le point-virgule, les virgules étant celles des noms ; ce qui n'est pas une adresse reste dans le champ et est dit quand d'autres adresses en sont sorties. Avec un certificat à plusieurs noms (ou un joker), la console, la passerelle et l'agent des certificats envoient maintenant le nom du serveur dans l'en-tête `Host` de leurs requêtes vers Zimbra, avec le port, comme le nom envoyé à l'établissement TLS : le serveur web de Zimbra refuse un `Host` qui est l'adresse quand les deux diffèrent, et ces clients ne pouvaient plus le joindre. La console dit en clair qu'elle refuse un compte d'administrateur dont elle ne peut pas lire l'attribut `zimbraIsSystemAccount`, et le droit à demander, là où le refus parlait à tort d'un second facteur exigé. Rien à faire.
- **La console et la passerelle MCP se parlent par des ordres signés** (`fluid-ng-admin` **0.18.0**, `fluid-ng-gateway` **0.8.0**, `fluid-ng-front` 0.13.4 et `fluid-ng-spell` 0.3.2 refaits). La console signe chaque ordre qu'elle envoie à la passerelle (ouverture et fermeture de l'accès MCP d'un compte, domaine fermé, compte déplacé vers un autre domaine) avec une paire de clés qu'elle fait à chaque démarrage, et écrit sa clé publique dans `/run/fluid-ng-admin-keys` (un répertoire à elle, fait par son unité) ; la socket d'administration de la passerelle n'accepte que cet ordre signé, et la console n'envoie rien d'autre : plus de jeton partagé. Les journaux d'audit des deux côtés portent le même identifiant d'ordre. `fluid-ng-gateway-config install` écrit `order_keys` et `order_keys_owner` dans la configuration de la passerelle, aussi à la mise à jour d'une configuration d'avant (une passerelle sans clé répond `503 no_key` jusqu'au démarrage de la console). Les deux paquets montent ensemble : la console neuve *Breaks* la passerelle d'avant, si bien qu'apt refuse de mettre à jour la console sans la passerelle (avec `--no-remove`, que l'installeur passe toujours, ou quand la passerelle est retenue), et la monte avec elle depuis le dépôt. Installer le `.deb` de la console seul avec `-y` retire la passerelle : passer par le dépôt. La passerelle ne casse pas la console : une passerelle neuve à côté d'une console ancienne démarre, et refuse les ordres de l'ancienne console tant que la console n'est pas mise à jour. Fermer un domaine ne se refuse plus, et la console le dit. Rien à faire.

## GA 152 — fabrication `18a5341`, 2026-12-21

Une GA sur une **archive Zimbra neuve : la 2445** (les GA 149, 150 et 151 étaient sur la 2444). Zimbra reste en 10.1.21.

- **Archive 2445.** `/opt/zimbra/.fluidng-version` est lu en premier (`.zcsng-version`, la même ligne, reste à côté), et « À propos » montre
  `10.1.21_GA_2445` ; les noms de construction disent `fluid-ng` (hôte de construction `build.fluid-ng.invalid`, images `fluid-ng-build-<série>`) ;
  l'installeur écrit `sources.list.d/fluid-ng.sources`, `preferences.d/fluid-ng` et `keyrings/fluid-ng-apt.asc` et retire ceux de `zcs-ng` ; l'archive porte la clé
  sous les deux noms (`util/fluid-ng-apt.asc`, `util/zcs-ng-apt.asc`). Les 24 paquets de l'archive portent la révision **`+zcsng2`** : onze d'entre eux
  (`zimbra-common-core-libs`, les trois `zimbra-common-mbox-conf-*` (`-attrs`, `-msgs`, `-rights`), `-mbox-docs`, `-mbox-native-lib`, `zimbra-mbox-admin-console-war`, `zimbra-mbox-conf`,
  `-mbox-store-libs`, `zimbra-mbox-webclient-war` et `zimbra-timezone-data`) ont changé de contenu (dix par leurs seules marques de construction, le client web
  par son texte) sous une version amont inchangée, et la révision d'une construction monte dans ce cas : la route complète de l'installeur remet les 24 en place.
  Les paquets de tiers qu'on ne refait pas gardent leur `+zcsng1` : même version, mêmes octets (l'assembleur laisse un paquet garder son ancienne révision
  seulement si ces mêmes octets sont déjà publiés).
- **Services.** `fluid-ng-front` **0.10.1 → 0.11.0** (webmail), `fluid-ng-admin` **0.14.1 → 0.15.0** (console), `fluid-ng-gateway` **0.5.2 → 0.6.0**
  (passerelle), révision `fluidng1`, Go 1.27.5, construits depuis le code de `fluid-ng/modules` ; `fluid-ng-eas` reste en **0.2.5** (son binaire est le même) ;
  chacun garde son paquet vide de transition `zcs-ng-<module>` à la version neuve. `fluid-ng-spell` **0.2.4 → 0.2.5** entre dans la route des services de `full-upgrade`.
- **Modules.** `fluid-ng-convert` **0.3.0 → 0.3.1** (la classe de l'extension est `com.fluid_ng.convert` ; l'ancienne classe reste et l'étend, et la valeur LDAP
  `zimbraMimeHandlerClass` ne change pas : la bascule vient deux GA plus tard), `fluid-ng-2fa` **0.9.5.5 → 0.9.5.6**, `fluid-ng-migrer` **0.1.1 → 0.1.2**,
  `fluid-ng-office` **0.2.0 → 0.2.1**, `fluid-ng-office-ds` **10.0.0.169.1 → 10.0.0.169.2**, `zimbra-onlyoffice` en révision `zcsng6`, et le trousseau
  `fluid-ng-archive-keyring` (le nom neuf du paquet de la clé du dépôt ; il est publié dans le dépôt pour les sources qui le nomment par `Signed-By`, et l'installeur
  ne l'installe pas : une installation ou une montée garde la clé dans `/etc/apt/keyrings/fluid-ng-apt.asc`, prise de l'archive).
- **Installeur.** Lancé sans argument dans un terminal, `fluid-ng-installer` pose ses questions sur des écrans (whiptail) : le fichier de réponses, le contrôle de la
  machine, le nom du serveur et le domaine de messagerie, les modules, le pare-feu, un récapitulatif, puis l'installation avec sa progression ; chaque écran finit dans
  le fichier de réponses et chaque commande reste disponible. Sans terminal, il affiche son usage, comme avant.
- **Webmail 0.11.0 et console 0.15.0.** Un 401 porte son défi (`WWW-Authenticate`) ; une lecture refusée pour sa taille ou son type ne parle plus d'un contenu qu'elle n'a
  pas ; une partie HTML sans charset se lit en UTF-8 quand ses octets le sont ; les liens avec une espace gardent leur adresse ; « Envoyer à nouveau » remplace
  « Modifier comme nouveau » ; les fichiers se renomment et se dupliquent ; les raccourcis à une touche s'éteignent (Réglages › Général) ; un administrateur de domaine
  délégué ouvre, règle et ferme la porte MCP des domaines que le serveur lui laisse gérer ; les profils Apple peuvent porter CalDAV et CardDAV (`dav=`).

## GA 151 — fabrication `50f2522`, 2026-12-21

Une GA des services et de l'installeur : l'archive Zimbra reste la **2444**, celle des GA 149 et 150.

- **Services.** `fluid-ng-front` **0.10.0 → 0.10.1** (webmail), `fluid-ng-admin` **0.14.0 → 0.14.1** (console), `fluid-ng-eas` **0.2.4 → 0.2.5** (ActiveSync)
  et `fluid-ng-gateway` **0.5.1 → 0.5.2** (passerelle), révision `fluidng1`, Go 1.27.5, construits depuis le code de `fluid-ng/modules` à l'étiquette `ga151` ;
  chacun garde son paquet vide de transition `zcs-ng-<module>`, à `Pre-Depends` exact, à la version neuve. La passerelle nomme sa
  commande `fluid-ng-gateway` dans son binaire et envoie les deux noms d'en-tête du nouveau schéma (`Fluid-Ng-…` et l'ancien `Zcs-Ng-Token-Expires`, de même valeur) ;
  les noms d'onglet du webmail suivent le nouveau nom ; le binaire ActiveSync est le même qu'avant, son paquet porte les textes traduits.
- **Installeur.** Les marques qui évitent de refaire un réglage TLS s'appellent désormais `fluidng_kex_<nom>_done` ; un serveur monté avant a `zcsng_kex_<nom>_done` : elles sont lues,
  déplacées sous le nom neuf, puis ôtées. Les fichiers nginx de la console nomment leurs zones `fluidng_admin`, `fluidng_admin_conn`, `fluidng_admin_net` et `fluidng_classic_block`,
  avec `$fluidng_client_addr` quand le proxy le définit. Un `ARCHIVE` qui nomme une `.tgz` trouve `install.sh` quel que soit le nom de son dossier. Quand
  `full-upgrade` n'a rien à mettre à jour (même archive), il dit maintenant si des fichiers écrits par l'installeur d'avant le renommage sont encore sous leurs anciens noms ou
  portent son en-tête, et donne la commande (`configure`) qui les réécrit ; `status` reste rouge d'ici là.
- **Textes.** L'installeur, ses essais, les outils et la documentation sont en anglais ; la version française de la documentation est gardée sous `docs/fr/`.
- **Reportés à la prochaine GA d'une archive neuve.** `fluid-ng-convert` (nouvelle classe d'extension `com.fluid_ng.convert`), `fluid-ng-spell`, `fluid-ng-2fa`, `fluid-ng-migrer`, `fluid-ng-office`,
  `fluid-ng-office-ds`, `zimbra-onlyoffice` (révision `zcsng5`) et le trousseau `zcs-ng-archive-keyring` restent ceux de la GA 150, octet pour octet : sous la même
  archive Zimbra, la route des services ne met à jour que les quatre services ci-dessus. Les correctifs des sources de Zimbra qui renomment `sources.list.d/zcs-ng.sources`,
  `preferences.d/zcs-ng` et `keyrings/zcs-ng-apt.asc`, le fichier de version `/opt/zimbra/.zcsng-version` et les noms de construction (images, télécommande, nom d'hôte) attendent
  aussi cette archive ; d'ici là, les anciens noms restent lus. Viennent avec elle : `zimbra-onlyoffice` en révision `zcsng6`, le trousseau sous son nom neuf `fluid-ng-archive-keyring`, et les octets neufs des six autres.

## GA 150a — 2026-12-20

L'installeur vient avec l'archive : l'archive Zimbra **2444** des GA 149 et 150, réemballée avec l'installeur `fluid-ng-installer`, son exemple de
réponses et ses essais au-dessus du dossier ; un manifeste (`MANIFEST.sha256`) permet à l'installeur de vérifier chaque fichier, et d'en refuser tout autre. Aucun paquet ne change.
Les archives sont `fluid-ng-ga150a-ubuntu22-amd64.tgz` et `fluid-ng-ga150a-ubuntu24-amd64.tgz`, listées avec leurs sommes dans le `SHA256SUMS` signé de notre dépôt.
`fluid-ng-installer init` pose trois questions et écrit le fichier de réponses (`/root/fluid-ng.conf`). La documentation du projet est en anglais, avec sa version
française sous `docs/fr/`, et tout porte le nom Fluid-NG.

## GA 150 — fabrication `57946e4`, 2026-12-17

Une GA des modules : l'archive Zimbra reste la **2444**, celle de la GA 149.

- **Modules.** `fluid-ng-front` **0.9.0 → 0.10.0** (webmail), `fluid-ng-admin` **0.13.0 → 0.14.0** (console) et `fluid-ng-gateway` **0.5.0 → 0.5.1**
  (passerelle), révision `fluidng1`, Go 1.27.5 ; chacun garde son paquet vide de transition `zcs-ng-<module>`, à `Pre-Depends` exact, à la version
  neuve. `fluid-ng-convert` (0.3.0), `fluid-ng-spell` (0.2.4) et `fluid-ng-eas` (0.2.4) restent à ceux de la GA 149, octet pour octet : sous la même
  archive Zimbra, la route des services ne monte que le webmail, la console, ActiveSync et la passerelle ; la conversion et le correcteur, dont le seul
  changement est un catalogue de textes embarqué, montent à la GA suivante. La passerelle change de version sans changer de comportement : son
  binaire embarque les textes et les clients du serveur de courrier qu'elle partage avec le webmail et la console. Les trois modules sont construits
  depuis leur commit public `068e33a3` (tête `0905b241` du front), et le webmail affiche ce commit dans « Code source ».
- **Les paquets vides de transition sont retirés à la mise à jour.** Les neuf paquets `zcs-ng-<module>` qui ne font que renvoyer à leur paquet `fluid-ng-*`
  (front, admin, gateway, convert, spell, eas, 2fa, office, office-ds) sont retirés par l'installeur à chaque mise à jour, sur les trois routes (complète,
  des services, serveur de documents), à une condition : le paquet `fluid-ng-*` correspondant est installé et le vide n'a aucun script de maintenance.
  L'installeur simule le retrait d'abord et s'arrête en alerte si apt voulait retirer ou installer autre chose ; il marque les paquets `fluid-ng-*`
  comme installés à la demande avant le retrait. Les comptes, les réglages et les données ne bougent pas ; une seconde passe ne change rien.
- **La console recommande le second facteur sans l'exiger.** Le paquet `fluid-ng-admin` ne dépend plus de `fluid-ng-2fa` : il le recommande (`Recommends`)
  et s'installe sans lui ; sans le paquet, la console démarre avec `ADMIN_SECOND_FACTOR=false`, le défaut ; avec `true` et sans le paquet, elle refuse
  de démarrer et le dit.
- **Console.** Les textes sur le second facteur suivent l'option et le compte : la page de connexion ne dit plus que la double authentification est
  exigée quand l'option est éteinte, et treize textes fixes disent « votre mot de passe, et un code si votre compte a un second facteur ». La page des
  modules ne liste plus les anciens noms vides.
- **Webmail.** Un brouillon programmé se lit avec sa date et se retient (« Annuler la programmation ») ; les pièces d'un message joint à un autre
  s'importent (.ics, .vcf) et s'ouvrent en aperçu ; sur un téléphone, le chevron d'un dossier ne recouvre plus son icône ; la page de la double
  authentification prévient que les anciens appareils cesseront de marcher, et l'adresse suspendue après trop d'échecs de connexion est dite au lieu
  d'être comptée ; en anglais, « day » et « Emailed contacts ».

## GA 149 — fabrication `479f67f`, 2026-12-17

Une GA qui change l'archive Zimbra : la **2444** (la GA 148 était sur la 2443) ; l'installeur la connaît. Posée depuis la GA 148 ou 147 comme depuis la GA
146, c'est la **route complète** (une fenêtre d'accès fermé, un instantané, Zimbra arrêté le temps de la mise à jour). Posée depuis la GA 146, elle
porte aussi tout ce que les GA 147 et 148 apportent (sections suivantes).

- **Zimbra : l'archive 2444.** Les mêmes correctifs que la 2443 ; ce qui change, ce sont des textes (les en-têtes de nos correctifs, des
  commentaires, des messages d'aide), donc un numéro neuf. Le nginx de Zimbra, 1.30.9, est reconstruit de la recette de cette GA : mêmes fichiers,
  mêmes dépendances que celui de la GA 148.
- **Modules.** `fluid-ng-front` **0.8.0 → 0.9.0** (webmail), `fluid-ng-admin` **0.12.0 → 0.13.0** (console), `fluid-ng-gateway` **0.4.0 → 0.5.0**
  (passerelle), `fluid-ng-convert` **0.2.3 → 0.3.0** (conversion), `fluid-ng-spell` **0.2.3 → 0.2.4** (correcteur) et `fluid-ng-eas` **0.2.3 → 0.2.4**
  (ActiveSync), révision `fluidng1` partout, Go 1.27.5 ; chacun a son paquet vide de transition `zcs-ng-<module>`, à `Pre-Depends` exact. Le
  chemin du module Go devient celui du dépôt public (`github.com/fluid-ng/modules/front`), et il entre dans le binaire : c'est pourquoi le
  correcteur et ActiveSync changent de version sans changer de comportement. Les modules sont
  construits depuis leur commit public (`5a7ec672` pour le webmail, la console, la passerelle, la conversion et le correcteur ; `cab3654d` pour
  ActiveSync), et le webmail affiche ce commit dans « Code source ».
- **La console n'exige plus d'elle-même le second facteur des administrateurs : c'est un réglage de l'exploitant.** Dans
  `/etc/fluid-ng-admin/fluid-ng-admin.conf`, `ADMIN_SECOND_FACTOR=false` (posé à l'installation et à la mise à jour) ou `true` ; la console démarre
  avec `-require-second-factor=${ADMIN_SECOND_FACTOR}`. Pour l'exiger, poser `true` et relancer le service. Une exigence déjà portée par un
  compte chez Zimbra reste en vigueur dans tous les cas.
- **Webmail.** La recherche trouve aussi les mots qui commencent par ce qu'on tape ; la croix du champ de recherche efface la recherche ; le choix de
  la priorité d'un message se dit dans la langue de la page ; une phrase sur le code de double authentification des applications connectées ne
  s'affiche plus que s'il sera vraiment demandé. Le webmail embarque une première connexion au cœur de Fluid-NG, inactive tant qu'on ne la demande pas
  (l'option `-core`, que le paquet ne pose jamais).
- **Journaux.** Six lignes de la page des applications connectées passent de WARN à ERROR : celles qui disent qu'une application connectée n'a pas pu être
  retirée du compte.
- **La conversion** est construite depuis la même ligne que les autres modules ; son comportement ne change pas.

## GA 148 — fabrication `6d4f14f`, 2026-12-15

Une GA qui change l'archive Zimbra : la **2443** (la GA 147 était sur la 2442) ; l'installeur la connaît. Posée depuis la GA 147 comme depuis la GA
146, c'est la **route complète** (une fenêtre d'accès fermé, un instantané, Zimbra arrêté le temps de la mise à jour), et non plus la route des
services. Posée depuis la GA 146, elle porte aussi tout ce que la GA 147 apporte (section suivante).

- **Zimbra : deux correctifs de zm-mailbox** (archive 2443, jammy et noble).
- **Modules.** `fluid-ng-front` **0.7.1 → 0.8.0** (webmail), sur le commit `3e7b07d8` du front ; `fluid-ng-admin` **0.11.1 → 0.12.0** (console) et
  `fluid-ng-gateway` **0.3.5 → 0.4.0**, sur le commit `07b7b442` ; `fluid-ng-2fa` **0.9.5.3 → 0.9.5.4** (la documentation du paquet seule : les
  classes du jar sont les mêmes), révision `fluidng1` partout ; chacun a son paquet vide de transition `zcs-ng-<module>`, à `Pre-Depends` exact. Le
  correcteur d'orthographe, ActiveSync et la conversion restent en 0.2.3, avec leurs octets d'avant ; les autres modules gardent les leurs. Go
  1.27.5 et les bibliothèques de la GA 143, inchangés.
- **Au survol d'un lien d'un courriel HTML, le webmail affiche l'adresse réelle** dans une barre au bas de la page, celle du lien le plus
  intérieur ; un lien sans adresse rend la barre au lien qui l'entoure.
- **Le webmail et la passerelle marquent les liens qui mènent à un nom aux caractères trompeurs** (écritures mêlées, lettres d'un autre alphabet qui
  passent pour latines, punycode qui ne se décode pas), et les liens courriel dont le texte montre une adresse et qui écrivent à une autre. La
  passerelle ajoute la marque `link_deceptive` à la liste des marques de `mail_read` ; `link_mismatch` garde son sens.
- **La console gère les listes de distribution d'un domaine** (liste, page d'une liste, création, réglages, membres, alias, propriétaires,
  renommage, suppression) et dit qui peut leur écrire ; elle retient et libère un message d'une file, cherche un compte dans tout l'annuaire, et
  renomme et supprime une classe de service. Le journal d'audit gagne des noms : `list.*` (douze), `queue.hold`, `queue.release`.
- **Le paquet des langues** gagne les textes de ces pages, du webmail pour les liens trompeurs, et `fr.json` a leurs clés. La console 0.12.0, le
  webmail 0.8.0 et la passerelle 0.4.0 l'embarquent ; le correcteur d'orthographe l'embarque aussi, sans les afficher : il reste en 0.2.3 et il
  passera en 0.2.4 à la publication suivante.
- **Ce que la GA 145 a appris à la pose.** Le contrôle de la passerelle (`tls_ok`) a refusé l'installation de la passerelle 0.3.4 parce que
  nginx avait été rechargé deux fois à six secondes d'écart pendant ce contrôle : chaque installation de module recharge le proxy
  (`zmproxyctl reload`), et la 0.3.4 n'essayait qu'une fois. La passerelle 0.3.4.1 (GA 146) en est le remède : six essais à dix secondes d'écart.

## GA 147 — fabrication `1a27ab4`, 2026-12-13

Une GA des modules : l'archive Zimbra reste la 2442 et l'installeur est celui de la GA 146 (même somme, même « génération » de `configure`) : posée
depuis la GA 146, elle n'a pas de `configure` ni de pas `apt`, la route des services suffit, sans fenêtre fermée. Elle livre le front en anglais (#324) et ce que le journal d'audit et le
journal du service écrivent en conséquence.

- **Modules.** `fluid-ng-front` **0.7.0 → 0.7.1** (webmail), `fluid-ng-admin` **0.11.0 → 0.11.1** (console) et `fluid-ng-gateway`
  **0.3.4.1 → 0.3.5**, révision `fluidng1`, sur le commit `a306a21a` du front ; chacun a son paquet vide de transition `zcs-ng-<module>`, à
  `Pre-Depends` exact. Le correcteur d'orthographe, ActiveSync et la conversion restent en 0.2.3, avec leurs octets d'avant ; les autres modules
  gardent les leurs. Go 1.27.5 et les bibliothèques de la GA 143, inchangés.
- **La console suit la langue du compte, puis celle du navigateur, puis l'anglais, jusque dans les pages des certificats, des administrateurs
  délégués, des lots, des appareils, des sessions et des modules** ; la page française dit la même chose qu'avant. Le webmail (0.7.1) embarque
  le paquet des langues, qui a les textes neufs de la console, sans changer de comportement.
- **Ce que les journaux écrivent change, et une règle de supervision ou un filtre de journald posé sur l'ancien texte est à reprendre :**
  - le journal de la passerelle dit « mcp: the store cannot be read » quand un fichier du magasin est corrompu (et non plus « mcp: a grant cannot
    be read ») ; les autres erreurs de lecture gardent « mcp: the grants cannot be read » ;
  - la ligne d'audit `account.devices.view` dit « N device(s) » dans toutes les langues ;
  - les noms d'audit que la console 0.11.0 avait laissés en français passent à l'anglais : `connexion` devient `sign_in`, `deconnexion`
    `sign_out`, `agent.demarrage` et `agent.arret` `agent.start` et `agent.stop`, et les `certificat.*` `certificate.*` (`certificat.etat`
    `certificate.state`, `certificat.acme.obtenir` `certificate.acme.obtain`…) ; les anciennes lignes gardent leur nom et `audit verifier` les
    lit toujours ; la GA 146 les disait inchangés ;
  - le détail des refus de `confirmation` est en anglais (« too many attempts », « no second factor », « password refused », « password expired »,
    « code refused », « other account: … ») et les codes de refus de l'audit `existe` et `introuvable` deviennent `exists` et `not_found` ;
  - la valeur du champ `FLUIDNG_AUDIT_LIGNE_OMISE` de journald (console et passerelle) devient `line too long for a datagram`, et celle de
    `FLUIDNG_ACME_LIGNE_OMISE` (agent Let's Encrypt) passe de `too long for a datagram` à la même valeur ;
  - les messages du journal du processus de la console commencent par `audit journal:` et non plus `journal d'audit :` ; le refus d'une seconde
    console dit `audit journal held by another console` ;
  - l'agent de certificats nomme ses vues du DNS `public` et `internal only` (et non plus `publique` et `interne seulement`), et le détail de sa
    ligne de démarrage (`zimbra …, port …; directories … and …`) est en anglais.
  La table des noms d'audit est dans la documentation de la console, `docs/admin/console.md`.
- **L'essai du paquet de la console lit les deux textes** du refus d'une seconde console et les deux noms de l'agent de certificats : il restait sur
  les anciens.

## GA 146 — fabrication `4b2299a`, 2026-12-13

Une GA des modules et de l'installeur : l'archive Zimbra reste la 2442 (route des services, sans fenêtre fermée). Elle porte les modules de la
GA 145, qui n'a pas été posée, corrige l'installation de la passerelle et livre l'installeur en anglais.

- **À la pose : le nouvel installeur, la passerelle par `apt`, `configure`, puis `full-upgrade`.** `zcs-ng-installer` change (somme SHA-256
  `ad95235c…` ; celle des GA 143 et 145 était `5d50bc49…`) : le mainteneur prend le nouvel installeur, avec son exemple de configuration, avant de poser la
  GA. Ses messages et les valeurs de ses états sont en anglais, et il pose une ligne de plus dans l'unité du pare-feu : la « génération » de
  `configure` passe de 2 à 3, et la route des services refuse (« configure first ») tant que `configure` n'a pas été rejoué avec lui. Or
  `configure` réinstalle chaque module avec la version déjà posée, donc la passerelle 0.3.3, qui ne réessaie pas l'erreur de `curl` (code 16) vue à
  la pose de la GA 145 : on installe donc d'abord les deux paquets de la passerelle 0.3.4.1 par `apt` (quelques secondes), puis `configure`
  rejoue le script qui réessaie. À l'essai sur la copie du serveur : `configure` dure trois minutes, sans question, Zimbra ne s'arrête pas ni ne
  se recharge ; chaque module de Fluid-NG est coupé puis relancé une fois (le webmail deux) ; il ne change que deux fichiers, un commentaire du
  fichier de pin des paquets de la GA et la ligne de description de l'unité du pare-feu, dont les règles ne changent pas. `full-upgrade` suit :
  une minute, route des services, un seul « yes ».
- **L'installeur parle anglais, la documentation aussi (#27).** Tous les messages de `zcs-ng-installer` sont en anglais, sans caractère hors
  ASCII ; les mots-clés des réponses et l'état d'une mise à jour sont en anglais, et l'installeur lit encore les anciens, dans les deux
  langues ; le rôle Ansible parle anglais comme lui. L'exemple de configuration `fluid-ng.conf.example` est en anglais. La documentation en
  anglais est la référence ; le français est dans `docs/fr/`. Les essais de l'installeur disent leurs attendus en anglais (B8 à B11) et un
  essai contrôle que chaque titre de la documentation cité par l'installeur existe. Les chemins et les noms que la documentation citait sont
  ceux que l'installeur écrit.
- **Modules.** `fluid-ng-front` **0.6.3 → 0.7.0** (webmail), `fluid-ng-admin` **0.10.3 → 0.11.0** (console),
  `fluid-ng-gateway` **0.3.3 → 0.3.4.1**,
  révision `fluidng1` ; front et admin gardent les octets de la GA 145. Le correcteur, ActiveSync et la conversion restent en 0.2.3, les
  autres modules gardent leurs octets. Go 1.27.5 et les bibliothèques de la GA 143, inchangés. Le webmail et la console en anglais par défaut
  (#324) et le reste du détail de ces deux modules sont dans la GA 145 ci-dessous.
- **L'installation de la passerelle réessaie sur tout échec de connexion (fluid-ng-gateway 0.3.4 → 0.3.4.1, #358).** À la pose de la GA 145
  sur un serveur en production, le choix de l'autorité (`fluid-ng-gateway-config install`) a été refusé deux fois, à l'installation de la 0.3.4
  puis au retour à la 0.3.3, chaque fois quatre secondes après « restarting the Let's Encrypt agent » : une erreur de la couche HTTP/2 de
  curl (code 16), que seules les connexions refusées, coupées ou sans réponse faisaient réessayer. À froid, avant comme après, la vérification
  passe ; la cause n'est pas établie. La mise à jour est revenue d'elle-même aux versions d'avant. Tout échec de curl est maintenant retenté,
  six fois à dix secondes d'intervalle, sauf la réponse sur le certificat (codes 51 et 60), qui reste refusée tout de suite ; le refus nomme
  le port et le code. `status` ne réessaie pas. Le binaire ne change que par son numéro de version : la passerelle a un paquet vide de
  transition, qui ne change jamais de révision seule.

## GA 145 — fabrication `abcb2b8`, 2026-12-12

Une GA des modules seuls : l'archive Zimbra reste la 2442 (route des services, sans fenêtre fermée). Le webmail et la console parlent la langue de
l'usager, l'anglais par défaut.

- **Modules.** `fluid-ng-front` **0.6.3 → 0.7.0** (webmail), `fluid-ng-admin` **0.10.3 → 0.11.0** (console), `fluid-ng-gateway` **0.3.3 → 0.3.4**,
  révision `fluidng1`. Le correcteur, ActiveSync et la conversion restent en 0.2.3, les autres modules gardent leurs octets. Go 1.27.5 et les bibliothèques de la GA 143, inchangés.
- **Le webmail et la console en anglais par défaut (#324).** La langue est celle du compte (`zimbraPrefLocale`), puis celle du navigateur, puis
  l'anglais ; le français reste, mot pour mot, pour qui le choisit. Sont traduits les pages, les scripts, les messages du serveur, les dates,
  les tailles (séparateur décimal) et les accords. Le détail est dans le journal des livraisons du front (0.7.0, 0.11.0).
- **À reprendre à la mise à jour : le journal d'audit de la console change les noms de ses actions** (`compte.creer` devient `account.create`,
  `droit.accorder` `right.grant`, `console.demarrage` `console.start`…). Un filtre de journald (`FLUIDNG_AUDIT_ACTION=…`) ou une règle de
  supervision posés sur un ancien nom sont à reprendre ; les anciennes lignes gardent leur nom et se vérifient toujours. Les messages des
  journaux de service (`journalctl -u zcs-ng-front`, `-u zcs-ng-admin`) sont en anglais.
- **Réglages › Général : la carte Langue du webmail (#324).** Elle écrit `zimbraPrefLocale`, le même réglage que la version classique ; une
  langue que le webmail n'a pas reste en place tant que le compte n'en choisit pas une autre.
- **Une longue liste ne garde plus que ce qui est près de l'écran (#371).** Un dossier de milliers de conversations ne fait plus grossir
  l'onglet : les pages éloignées de la liste sont remplacées par un blanc de la même hauteur et relues au retour.

## GA 143 — fabrication `2c67b71`, 2026-12-11

La GA 142 n'a pas été livrée seule : ses modules et ceux qui ont suivi forment cette version.

- **Archive Zimbra 2442 : route complète.** `fluid-ng-2fa` 0.9.5.3 est un jar que mailboxd charge : la mise à jour demande un numéro d'archive
  neuf et la route complète (fenêtre, instantané, Zimbra arrêté), pas la route des services. L'installeur connaît les archives jusqu'à la 2442.
  Les archives 22.04 et 24.04 sont construites sur deux machines et comparées : les paquets des deux constructions sont identiques.
- **Tiers.** `zimbra-nginx` **1.30.8 → 1.30.9** (version de l'amont : archive signée, empreinte épinglée), et `zimbra-proxy-components`
  **1.0.17-1zimbra8.8b2 → 1.0.17-1zimbra8.8b3**, qui exige `zimbra-nginx` 1.30.9. Le banc d'essais de nginx passe sur la 1.30.9 :
  34 contrôles sur 34. Les autres tiers sont ceux de la GA 141.
- **Modules.** `fluid-ng-front` 0.6.3 (webmail), `fluid-ng-gateway` 0.3.3, `fluid-ng-admin` 0.10.3 (console), `fluid-ng-spell` 0.2.3,
  `fluid-ng-eas` 0.2.3, `fluid-ng-convert` 0.2.3, `fluid-ng-2fa` 0.9.5.3, `fluid-ng-migrer` 0.1.1, tous en révision `fluidng1`, avec les
  paquets vides de transition qui suivent. Les autres modules (office, office-ds, onlyoffice) gardent leurs octets.
- **Go 1.27.5, x/net 0.64.0 et x/crypto 0.60.0.** Les six modules en Go sont reconstruits avec Go 1.27.5 et passent à `x/net` 0.64.0. Le
  webmail, la passerelle, la console et le correcteur passent en plus à `x/crypto` 0.60.0 ; ActiveSync et la conversion n'utilisent pas cette
  bibliothèque. Le contrôle des vulnérabilités (`govulncheck`) ne trouve rien dans le code appelé. ActiveSync et la
  conversion passent de 0.2.2 à 0.2.3 : un module qui a un paquet vide de transition ne change jamais de révision seule, le vide pose un
  `Pre-Depends` exact sur sa version.
- **Migrateur (fluid-ng-migrer 0.1.1, #367).** Un lien de l'ancien nom vers un nom neuf disparu compte comme fait, à l'aller comme au retour.

- **MCP sans double authentification : l'extension donne un jeton à la passerelle par un secret propre au MCP (fluid-ng-2fa, #353).** Un mot de
  passe d'application n'existe que pour un compte dont la double authentification est active : le MCP l'exigeait donc. L'extension ajoute
  `CreateMcpSecretRequest`, `ListMcpSecretsRequest` et `RevokeMcpSecretRequest` (pour le compte de la session, avec ou sans double
  authentification : quand le compte en a une, la session a déjà passé le second facteur), et `McpAuthRequest`, sans session, qui rend un jeton
  de cinq minutes (contre 48 heures pour une connexion ordinaire). Ce secret est plus étroit qu'un mot de passe d'application : aucune
  authentification d'IMAP, de POP, de SMTP, d'ActiveSync ni du web ne le connaît ; `McpAuthRequest` n'est servie que sur le port
  d'authentification du MTA (7073) et que depuis la boucle locale (celle de la socket, non un en-tête), et ses refus sont les mêmes, sauf
  quand le compte est en maintenance, verrouillé, en attente, sur une boîte d'un autre serveur, ou que LDAP ou la base ne lisent pas : elle répond alors « indisponible »
  (`service.FAILURE`), que le secret soit bon ou non, et la passerelle ne révoque rien. Seuls un compte fermé ou absent, un mauvais secret,
  un mot de passe changé ou à changer, et une double authentification activée après le secret, refusent pour de bon. Le jeton de
  `McpAuthRequest` est une session complète pendant ses cinq minutes, mais, fait par `McpAuthRequest`, il ne fait ni secret, ni mot de passe d'application, ni code de
  secours, et ne coupe pas la double authentification. Le secret fait 192 bits, n'est montré qu'une fois, et seule son empreinte est gardée ; un mot de passe
  changé (par l'usager ou par l'administrateur) le retire, et la date que Zimbra pose sur le mot de passe le tue même si le retrait manquait.
- **Limites de ce stockage.** Les secrets sont dans les métadonnées de la boîte, sur le serveur qui la tient : pas de schéma LDAP à changer, pas
  de dépendance à la classe de service. Donc un compte dont la boîte est sur un autre serveur n'a pas de MCP par cette voie ; une boîte
  restaurée par l'export REST (tgz) perd ses secrets, et un compte supprimé les perd : les accès MCP sont à refaire. Les accès MCP déjà faits
  avec un mot de passe d'application marchent jusqu'à leur fin.
  Autres limites : un mot de passe changé hors de Zimbra (authentification externe) ne retire pas les secrets, et l'administrateur ferme alors
  la porte MCP du domaine ou du compte ; après un redémarrage de mailboxd, un jeton déjà rendu n'est plus reconnu comme celui de
  `McpAuthRequest` pendant au plus cinq minutes ; activer la double authentification retire les secrets, et les accès MCP sont à refaire.
- **L'installation de la passerelle réessaie quand le proxy redémarre (fluid-ng-gateway 0.3.3, #358).** À la pose de la GA 141, le choix
  de l'autorité (`fluid-ng-gateway-config install`) a été refusé quatre secondes après le redémarrage de l'agent Let's Encrypt, et la mise à jour
  est revenue d'elle-même à l'état d'avant ; la cause, sans doute passagère, n'est pas établie. Une connexion refusée, coupée ou sans réponse
  est maintenant retentée, six fois à dix secondes d'intervalle, et chaque nouvel essai dit le port et le code de curl. Un certificat qui ne
  se vérifie pas n'est pas retenté : le refus reste immédiat. Le refus nomme le port et le code de curl de l'échec des autorités du système, et
  ceux de la copie du `ca.pem` de Zimbra (« not tried » quand il n'a pas de certificat). Seul le choix de l'autorité réessaie, pas le contrôle
  de `status`.
- **Passerelle 0.3.3, webmail 0.6.3, console 0.10.3 (#353).** Les trois modules passent sur le même commit du front, le sceau de #353 : sans
  double authentification, la passerelle demande à l'extension un secret propre au MCP (`CreateMcpSecretRequest`) puis, à chaque appel,
  `McpAuthRequest`. Ces requêtes n'existent que depuis fluid-ng-2fa 0.9.5.3 : le paquet de la passerelle déclare donc `Breaks: fluid-ng-2fa
  (<< 0.9.5.3)`. Il n'impose pas d'installer fluid-ng-2fa, mais interdit de garder un jar plus ancien avec la passerelle. Les accès déjà faits
  gardent leur mot de passe d'application.

## GA 141 — fabrication `59f1dc0`, 2026-12-10

- **MCP : une durée au-delà du plafond du domaine est dite, et le formulaire s'y borne (#347 ; passerelle 0.3.1, webmail 0.6.1, console 0.10.1).**
  L'administrateur fixe pour son domaine la durée la plus longue d'un accès MCP. Au-delà, la passerelle refuse la création ou le
  renouvellement, et le webmail disait « La création a peut-être abouti en partie », à tort : rien n'est créé. Il dit maintenant que
  la durée dépasse la plus longue permise pour le domaine. La liste de la passerelle donne le plafond (`max_days`) : le formulaire
  de connexion d'une application et celui du renouvellement disent « N au plus » et refusent plus (365 jours si la passerelle n'en
  dit aucun). Le texte que lit le modèle change aussi, la passerelle liant le code du webmail : un message en texte brut se lit en
  blocs, une réponse écrite sous la citation ou entre ses lignes reste en place, et la ligne « a écrit : » est reconnue avec les
  espaces insécables de la typographie française (#343, #344, #345). Les trois modules vont ensemble, sur le même commit du front.
- **Passerelle MCP : sous un certificat public, l'installation ne garde plus le `ca.pem` de Zimbra (#348).** Sur un serveur
  dont le proxy sert le certificat d'une autorité publique (Let's Encrypt), l'installation gardait la copie du `ca.pem`
  de Zimbra : son contrôle passait par `curl --cacert`, et le curl d'Ubuntu garde en plus son répertoire d'autorités,
  alors que le service ne lit que le fichier. Le service échouait en TLS (« certificate signed by unknown authority »),
  la carte « Applications connectées » du webmail disait « indisponible » et les lectures du MCP ne passaient pas. Le
  contrôle ne lit plus que le fichier donné, et l'installation essaie d'abord les autorités du système, puis le `ca.pem`.
  Le port d'administration de mailboxd (7071), que le client de la console lit avec les autorités du système et le
  fichier ensemble, se vérifie par l'un ou l'autre.
- **`fluid-ng-gateway-config status` vérifie le TLS vers Zimbra** : la ligne `tls_zimbra=yes|no` couvre les ports que le
  service appelle (443, 7073, et 7071 quand la console est là), avec le `ca_file` et le `server_name` de sa configuration.
  Un service qui ne vérifie pas le certificat n'est plus dit sain (code 1).
- **Limite connue.** Un serveur dont le proxy sert un certificat public alors que le port 7073 de mailboxd garde celui de
  Zimbra ne se vérifie par aucune des deux autorités prise seule, et le service n'en lit qu'une sur ces deux ports :
  l'installation refuse et le dit, plutôt que d'installer un service qui échouerait en silence. Joindre le `ca.pem` aux
  autorités du système dans le client de la passerelle, comme le font le webmail et la console, est un autre lot.


## GA 140 — fabrication `2c50c5b`, 2026-12-10

- **MCP : la porte s'ouvre par domaine (passerelle 0.3.0, webmail 0.6.0, console 0.10.0)**. Les trois vont ensemble : sans le
  webmail 0.6.0, la passerelle 0.3.0 reste fermée à tous.
  - *Pour l'administrateur* : un domaine est fermé au MCP tant qu'il n'a pas été ouvert, par la page « MCP » de la console (ou par
    la ligne de commande de la passerelle, `mcp open --domain`). L'ouverture dit si les accès peuvent atteindre les dossiers
    partagés et la durée la plus longue d'un accès (30, 60, 90 jours ou un an, jamais sans échéance). Un domaine déjà ouvert avant
    la mise à jour garde un an et les dossiers partagés fermés. Les comptes ouverts un par un, de l'ancien réglage, tombent : on
    ouvre leur domaine. Un compte se ferme aussi seul. La console ne crée jamais de jeton.
  - *Pour l'usager* : après la mise à jour, le MCP est fermé pour tout le monde. Chaque usager l'active dans son webmail (carte
    « Applications connectées »), puis recrée ses accès : les jetons du premier format ne servent plus. Fermer un domaine ou un compte
    retire tous les accès ; rouvrir n'en rend aucun.
- **Socket d'administration de la passerelle** : le paquet `fluid-ng-gateway` pose une unité de plus, `fluid-ng-gateway-admin.socket`
  (`/run/fluid-ng-gateway/admin.sock`, propriétaire `fluid-ng-gateway`, groupe `fluid-ng-admin`, mode 0660), par laquelle la
  console ouvre et ferme la porte, liste et révoque les accès. `fluid-ng-gateway-config` ne l'active que si le groupe
  `fluid-ng-admin` existe (la console est installée) et que le port 7071 de Zimbra répond en TLS sous le nom du serveur ; il écrit alors
  `admin_soap` (`https://127.0.0.1:7071`) dans `gateway.json`. Sans cela, le socket reste éteint, la console ne gère pas la porte, et la
  ligne de commande de la passerelle reste le moyen de la régler. `fluid-ng-gateway-config status` dit en plus `console=yes`,
  `console=no` ou `console=absent`. Une restauration, un retrait ou un changement de réglage remet le socket d'accord avec ces
  conditions ; arrêter le socket ne coupe aucun accès.
- **Console** : l'unité de `fluid-ng-admin` passe `-gateway-admin unix:/run/fluid-ng-gateway/admin.sock`. Le paquet de la console qui
  porte la page MCP (0.10.0) ne lie plus la passerelle, et sa liste de dépendances est celle de la 0.9.1.
- **Installeur : la route services monte le paquet vide avec son service.** Un serveur passé aux noms Fluid-NG garde, à côté de
  chaque service, le paquet vide de l'ancien nom (`zcs-ng-front` à côté de `fluid-ng-front`), qui dépend exactement de la version du neuf. Avant, ce paquet « en retard »
  faisait choisir la route complète pour une mise à jour qui ne change que nos services. Il monte maintenant avec son service et
  revient avec lui, sans unité ni état à lui. La passerelle sous les noms `fluid-ng` a aussi ses unités et son état dans cette route
  (arrêt, copie, retour), y compris le socket d'administration de la 0.3.0.
- **Mise à jour depuis la GA 139** : par la route services, sans arrêter Zimbra ni ouvrir de fenêtre. L'archive est celle de la GA 139
  (`zcs-10.1.21_GA_2441`, inchangée) : la GA ne change que des paquets de modules et l'installeur, et un numéro d'archive neuf aurait
  imposé la route complète. Le webmail, la console, EAS et la passerelle redémarrent chacun à son tour. Après un retour aux paquets d'avant,
  quand leur santé n'est pas revenue, le lien d'activation du socket d'administration de la passerelle reste, sans effet.
- **Modules** : webmail 0.6.0, passerelle 0.3.0, console 0.10.0 ; spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2, office 0.2.0,
  office-ds 10.0.0.169.1 gardent leur version et leurs paquets.

## GA 139 — fabrication `5f9c5ec`, 2026-12-09

- **Webmail 0.5.4** : une signature avec un logo part avec son logo. Un message neuf, une réponse ou un transfert dont la signature a
  une image s'ouvre en HTML, même si le compte rédige en texte (une image ne part qu'en HTML, et un texte brut n'en garde rien) ; au
  passage du texte au HTML, la signature choisie revient entière, image comprise ; au passage au texte, la ligne vide au-dessus de la
  signature reste. Une ligne prévient quand on repasse en texte avec une signature qui a une image, et le formulaire de signature
  dit que l'image ne part qu'en HTML.
- **Passerelle 0.2.2** : reconstruite avec le code du webmail qu'elle lie ; son comportement ne change pas.
- **Archives et installeur** : les archives sont reconstruites (`zcs-10.1.21_GA_2441`, jammy et noble) depuis les mêmes sources que
  la GA 138 : le numéro est neuf, parce que l'installeur refuse une archive du même numéro que l'installée, et cette GA ne change que
  des paquets de modules et l'installeur. Les huit paquets qui portent le numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`,
  `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de `GA.2440` à `GA.2441`. L'installeur connaît les archives jusqu'à l'archive GA.2441 (la garde « archive plus neuve que l'installeur »). Pour le
  reste, ses textes et ses essais : les messages de la machine office disent `fluid-ng` (« dépôt apt : fluid-ng »), la comparaison de
  `spell_service_drop` est faite sur des noms fixes (`grep -qxF`), et les essais de l'installeur suivent ses changements des GA 137 et
  138 (fin de `configure`, `reopen`, pin de l'office, paquet tenu).
- **Rôle Ansible** : (a) jusqu'à la GA 138, le rôle refusait `zcs_ng_apt_repository: fluid-ng` (`argument_specs` ne prenait que `zcs-ng`,
  `miroir-zimbra` et `non`) ; il l'accepte maintenant, et lit toujours `zcs-ng` comme l'ancien nom ; (b) quand l'ancien répertoire d'état
  est seul (une première installation ratée sous un installeur plus ancien), le rôle y écrit le mot de passe de l'administrateur et
  l'installeur le déplace avec le reste ; avant, le mot de passe allait dans un répertoire neuf et l'ancien restait de côté. Sa
  documentation et ses exemples disent `APT_REPOSITORY=fluid-ng`.
- **Une précision sur la GA 138** : elle contient les GA 137 et 138, et la GA 137 n'a pas à être installée avant. La ligne
  « Mise à jour depuis la GA 137 » de son entrée se lit « depuis la GA 136 ».
- **Modules** : webmail 0.5.4, passerelle 0.2.2 ; console 0.9.1, spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2 (cinq correctifs),
  office 0.2.0, office-ds 10.0.0.169.1 gardent leur version et leurs paquets.
- **Mise à jour depuis la GA 138** : par l'installeur de cette GA et son kit (`zcs-ng-installer`, archive 2441) ; la fiche dit le
  geste et la durée.

## GA 138 — fabrication `47a4e4d`, 2026-12-09

- **Deux gestes perdus au renommage sont rétablis.**
  - **Passerelle, blocs d'en-têtes coupés** (#262) : présent jusqu'à la GA 133 (passerelle 0.1.3) ; perdu à la GA 134 (0.2.0),
    dont l'épingle ne portait pas le correctif ; rétabli dans cette GA (passerelle 0.2.1).
  - **Webmail, joindre plusieurs mails en un geste** (#257) : présent aux GA 130 à 133 (webmail 0.4.7) ; perdu à la GA 134
    (0.5.0), livré sans le geste jusqu'à la GA 137 ; rétabli dans cette GA (webmail 0.5.3).
  - Les épingles des modules de chaque GA, de la 113 à la 137, ont été relues contre les têtes de celle-ci : aucun autre
    commit livré n'est resté de côté.
- **Messages, états et options en anglais** (#324) : les messages, les états et les descriptions des paquets de modules, les options
  des unités et des scripts (`gateway-config`, `front-config`, `admin-config`, comme `eas-config`) et l'état d'aperçu du webmail
  se lisent en anglais ; l'installeur lit les états sous leurs noms neufs.
- **Archives et installeur** : les archives sont reconstruites (`zcs-10.1.21_GA_2440`, jammy et noble) depuis les mêmes sources
  que la GA 137 : le numéro est neuf, parce que l'installeur refuse une archive du même numéro que l'installée, et cette GA ne
  change que des paquets de modules. Les huit paquets qui portent le numéro de l'archive
  (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de `GA.2439` à `GA.2440`.
  L'installeur ne change que le numéro des archives qu'il connaît (2440).
- **Installeur** :
  - la montée depuis une machine de la route zcsplus ne refuse plus `zimbra-onlyoffice` : sa version, `10.0.0.169-zcsng<n>`, porte
    le suffixe de nos constructions après un tiret (et non un plus), et l'installeur ne le lisait pas comme un paquet à nous ;
  - le rôle Ansible lit l'état d'une mise à jour sous `/root/fluid-ng-installer`, puis sous l'ancien nom ;
  - les essais de l'installeur (conteneur, pare-feu, office, clé, suffixes) suivent les noms neufs ; la garde « le secret n'est
    jamais au journal » de l'essai de l'office échoue maintenant quand `grep` est en erreur.
- **Dépendances** (#159) : `govulncheck` v1.10.0 dans les `ci.sh` de la passerelle, d'EAS et de convert.
- **Double authentification** (2fa 0.9.5.2) : un correctif de plus, cinq au total ; son détail sera publié plus
  tard. La version monte (0.9.5.1 → 0.9.5.2) et le paquet vide `zcs-ng-2fa` la suit (0.9.5.2-zcsng1).
- **Modules** : webmail 0.5.3, passerelle 0.2.1, console 0.9.1, spell 0.2.2, EAS 0.2.2, convert 0.2.2, 2fa 0.9.5.2 ; office 0.2.0,
  office-ds 10.0.0.169.1 gardent leur version et leurs paquets.
- **Mise à jour depuis la GA 137** : par l'installeur de cette GA et son kit (`zcs-ng-installer`, archive 2440) ; la fiche dit le
  geste et la durée.

## GA 137 — fabrication `4414a5f`, 2026-12-09

- **Archives et installeur** : les archives sont reconstruites (`zcs-10.1.21_GA_2439`, jammy et noble) depuis les mêmes sources
  que la GA 136 : le numéro est neuf, parce que l'installeur refuse une archive du même numéro que l'installée, et cette GA ne
  change que des paquets de modules. Les huit paquets qui portent le numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`,
  `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de `GA.2438` à `GA.2439`. L'installeur ne change que le numéro
  des archives qu'il connaît (2439).
- **Webmail 0.5.2** : dans la liste, la ligne qui suit une suppression garde sa sélection. Après Suppr, le navigateur ne
  retenait pas le marquage posé par le serveur : une liste demandée alors que la conversation supprimée était encore
  ouverte revenait sans ligne marquée, et la sélection disparaissait jusqu'à la flèche suivante. Le marquage est retenu
  dès que la liste est remplacée, et le focus du clavier revient à la ligne marquée.
- **Dépendances** (#159) : les bibliothèques Go de convert et d'EAS montent (`golang.org/x/net` 0.63.0, `golang.org/x/text`
  0.44.0) ; convert et EAS passent en 0.2.1, construits deux fois à l'identique. Le correcteur (spell, 0.2.1) garde dans son
  journal le stderr entier d'une vérification ratée.
- **Modules** : webmail 0.5.2, EAS 0.2.1, spell 0.2.1, convert 0.2.1 ; console 0.9.0, 2fa 0.9.5.1, passerelle 0.2.0, office 0.2.0,
  office-ds 10.0.0.169.1 gardent leur version et leurs paquets.
- **Mise à jour depuis la GA 136** : par l'installeur de cette GA et son kit (`zcs-ng-installer`, archive 2439) ; la fiche dit le
  geste et la durée.

## GA 136 — fabrication `d10a5f0`, 2026-12-08

- **Archives** : reconstruites (`zcs-10.1.21_GA_2438`, jammy et noble) depuis les sources de la GA 135 (`430bed0`) : le contenu
  est le même, le numéro est neuf, parce que la série du système change et que l'installeur refuse une archive du même numéro.
  Les huit paquets qui portent le numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`,
  `-snmp`, `-store`) passent de `GA.2437` à `GA.2438`.
- **Ubuntu 24.04** : la GA pose la série 24.04 (kit noble, archive 2438), pour un serveur qui a passé `prepare-release-upgrade`
  et `do-release-upgrade` (« La montée du système » dans `docs/installeur.md`) ; la répétition sur la copie d'un serveur en
  service, depuis la GA 135 en 22.04, et sa durée sont dites dans la fiche. Un serveur resté en 22.04 prend le kit jammy de la même GA.
- **Installeur** :
  - un paquet tenu (`apt-mark hold`, comme `prepare-release-upgrade` les pose) est compté comme installé partout où l'installeur
    lit l'état des paquets, y compris après la levée des tenues (migration des modules, vérification « même archive »,
    clôture de la trace d'un lancement coupé) ; le pas 0 de la route complète écrit de nouveau les deux versions d'un paquet
    tenu au lieu de son état ;
  - une archive d'une GA plus neuve que l'installeur qui la lit est refusée au terminal de `full-upgrade`, avant le choix de la
    route et avant toute question (le numéro est lu dans le nom de l'archive), sinon au pas 1, avant toute fermeture, avec le
    geste à faire (prendre l'arbre de l'installeur de la GA visée) ;
  - `reopen` oublie l'unité de `full-upgrade` restée « failed » alors que son lancement a fini bien (un second départ de
    l'unité sous apt), et l'unité est lancée avec `needrestart` suspendu ;
  - le message du retour dit que l'instantané se prend VM allumée avec sa mémoire, ou VM éteinte ;
  - les dossiers temporaires de nginx (`client`, `proxy`, `fastcgi`, sous `data/tmp/nginx`) sont rendus à `zimbra:zimbra` par
    `configure`, à la pose comme à la montée : un `nginx -t` tapé en root les remet à `nobody`, et tout envoi plus gros que
    le tampon de nginx (brouillons et envois du webmail à corps gros, pièces jointes) tombait alors en erreur 500 ; les essais
    du serveur lisent leur propriétaire, et `nginx -t` se tape sous `su - zimbra -c` ;
  - la génération de `configure` passe à 2 : un serveur dont le dernier `configure` est d'une GA antérieure à la 136 se voit
    refuser la route des services seuls tant qu'il n'a pas rejoué `configure` : la route complète de `full-upgrade` le rejoue ;
    ailleurs, le refus de la route des services seuls dit le geste (`configure`, puis `full-upgrade`).
- **Dépendances** (#159) : la montée des bibliothèques Go de convert, d'EAS et du correcteur, et de govulncheck, n'est pas dans
  cette GA : leurs paquets partent à la GA 137, construits deux fois à l'identique ; les modules gardent leurs versions et
  leurs paquets de la GA 135.
- **Modules** : inchangés (webmail 0.5.1, console 0.9.0, 2fa 0.9.5.1, EAS 0.2.0, passerelle 0.2.0, spell 0.2.0, convert 0.2.0,
  office 0.2.0, office-ds 10.0.0.169.1).
- **Mise à jour depuis la GA 135** : par la route complète (`zcs-ng-installer full-upgrade`, un instantané de la machine pris
  avant, accès fermé) ; avec la montée du système, la fenêtre et les gestes sont ceux de la fiche. La durée est celle de la
  répétition, dite dans la fiche.

## GA 135 — fabrication `7ec9300`, 2026-12-07

- **Archives** : reconstruites (`zcs-10.1.21_GA_2437`, jammy et noble) depuis `41d986b`. Les huit paquets qui portent le
  numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de
  `GA.2436` à `GA.2437`, avec les paquets dont le code change (serveur, client web, authentification sociale).
- **Correctifs de sécurité de l'amont** : dans le serveur de courrier, le client web et l'authentification sociale. Leur
  détail sera publié plus tard.
  - Les sources de données externes (CalDAV, SMTP d'une source) ne joignent que les réseaux qu'on leur permet (la clé
    `zimbra_data_source_target_whitelist` de la configuration locale autorise un réseau). Un outil de lecture seule,
    `sources-donnees-reseaux.sh`, liste celles qu'il faut traiter avant la montée.
- **Webmail 0.5.1** : la couleur se choisit dans les réglages du webmail, huit pastilles rondes, bleu par défaut ; l'éditeur
  de Fichiers suit la couleur du compte. Les autres modules gardent leur version et leurs paquets de la GA 134 (console 0.9.0,
  2fa 0.9.5.1, EAS 0.2.0, passerelle 0.2.0, spell 0.2.0, convert 0.2.0, office 0.2.0, office-ds 10.0.0.169.1).
- **Installeur : la montée du système (Ubuntu 22.04 vers 24.04)**. `do-release-upgrade` retire la pile Zimbra et les modules
  si on le lance seul ; la commande neuve `prepare-release-upgrade` tient nos paquets (`apt-mark hold`), vérifie la place
  (3 Go libres) et dit les deux gestes qui suivent : `do-release-upgrade` à la main, Zimbra arrêtée, puis
  `full-upgrade` avec le kit d'une GA pour la nouvelle série, qui lève ces tenues. La même GA d'une autre série reste
  refusée (`install.sh` purgerait zimbra-* et les modules) : la GA suivante pose la série. La procédure est dans
  `docs/installeur.md` (« La montée du système »). Essayé sur la copie d'un serveur en service : Zimbra tel qu'il est tourne
  sur 24.04 entre les deux pas.
- **Mise à jour depuis la GA 134, par la route complète** : comme les GA précédentes (`zcs-ng-installer full-upgrade`, un
  instantané de la machine pris avant, accès fermé). La durée de la fenêtre est celle de la répétition, dite dans la fiche.

## GA 134 — fabrication `da8916a`, 2026-12-07

- **Le produit s'appelle Fluid-NG** : les modules deviennent `fluid-ng-<module>` (front, admin, 2fa, eas, gateway, spell, convert,
  office, office-ds) et le paquet du migrateur `fluid-ng-migrer` est neuf. Chaque ancien nom `zcs-ng-<module>` reste comme un
  paquet vide de transition, qui demande exactement le module neuf : l'ancien paquet reste installé, vide, jusqu'à son
  échéance (au moins deux GA de transition après celle-ci). Versions : webmail 0.5.0, console 0.9.0, 2fa 0.9.5.1, EAS 0.2.0, passerelle 0.2.0, spell 0.2.0, convert 0.2.0,
  office 0.2.0, office-ds 10.0.0.169.1, zimbra-onlyoffice 10.0.0.169-zcsng5 (son relais est renommé).
- **Archives** : reconstruites (`zcs-10.1.21_GA_2436`, jammy et noble) depuis `3d72525`. Les répertoires, unités et
  commandes passent de `zcs-ng-…` à `fluid-ng-…` (dont `/etc/fluid-ng/nginx.d`, lu avec l'ancien répertoire pendant la
  transition) ; les paquets `zimbra-*` et les tiers gardent le suffixe `+zcsng<n>` jusqu'à la prochaine montée de Zimbra
  (l'ordre de dpkg reste bon). Le dépôt apt garde son adresse.
- **Montée depuis une GA d'avant le renommage** : l'installeur installe d'abord `fluid-ng-migrer` seul ; `global` tourne
  dans une fenêtre fermée, avant apt, mailbox arrêté ; les modules montent dans une seule fenêtre où mailboxd est arrêté,
  puis `apres <paquet>` rejoue pour chaque module installé. Sans migrateur offert, le saut direct est refusé. `retour` défait.
- **Suites TLS de Postfix (#284)** : le **port 25 reprend les suites anonymes**, que des serveurs de messagerie offrent encore : la
  valeur « aNULL, ARIA, CAMELLIA » posée par les GA 131 et 132 devient « ARIA, CAMELLIA » (une autre valeur posée par
  l'administrateur est gardée). Les ports 465 et 587 les refusent toujours, avec ARIA et CAMELLIA, par leur service même ;
  l'IMAP ne change pas. Relevé sur la copie : le port 25 offre 8 suites anonymes, les ports 465, 587 et 993 aucune.
- **Corrections prises au passage** : `zmcontrol` ne cherche plus le programme de `spell` (un service sans son programme de
  contrôle est passé).
- **Ce qui garde un ancien nom, et jusqu'à quand** : `/opt/zimbra/.zcsng-version`, `zcsng-reset`, le suffixe `+zcsng<n>` de
  `zimbra-*` et les marques `zcsng_kex_*_done` : jusqu'à la montée de Zimbra (10.1.22 ou suivante) ; les paquets vides
  `zcs-ng-<module>` : au moins deux GA après la 134.

## GA 133 — fabrication `6fbbdf3`, 2026-12-06

- **Archive inchangée** : l'archive de la GA 132 (`zcs-10.1.21_GA_2435`, jammy et noble) est reprise telle quelle, aucun paquet ne
  change. Seul l'installeur (et ses essais) change : la mise à jour se fait par l'installeur de la GA 133 puis `configure`,
  sans arrêt de Zimbra et sans reconstruction.
- **Aucun module ne change** : pas d'étiquette de module pour cette GA (les étiquettes `ga13x/<module>` s'arrêtent à la
  GA 132). Le dépôt de la GA 133 est publié sur la forge et sert de base aux lots suivants ; il ne change aucune valeur du
  serveur en service ; il n'est pas servi tant que l'administrateur ne le demande pas.
- **Service « spell » de Zimbra** : `configure` l'ôte de l'entrée du serveur (`zimbraServiceInstalled`,
  `zimbraServiceEnabled`) quand `zcs-ng-spell` est actif et que `zmspellctl` n'existe plus : `zmcontrol start` ne dit plus
  « zmspellctl missing or not executable ». `status` dit une ALERTE tant que le service y est. Le module `zcs-ng-spell`
  faisait déjà ce retrait à son installation, que `configure` rejoue : un serveur comme celui en service est propre, et ce
  retrait n'est qu'un filet. `zmcontrol stop` écrit encore ce message, sans effet sur le service : sa liste d'arrêt est celle
  de l'archive, à corriger dans une GA suivante.
- **Formes** : la ligne de la mise à jour de la GA 132 est recoupée, et la documentation du webmail pour téléphones cite l'essai
  d'ActiveSync avec un iPhone et un Android.

## GA 132 — fabrication `67b2399`, 2026-12-06

- **Les GA 129, 130 et 131 n'ont pas été servies seules** : leurs changements, décrits plus bas, entrent dans la GA 132, qui
  monte le serveur de la GA 128 à la GA 132 d'un seul saut.
- **Archives** : reconstruites (`zcs-10.1.21_GA_2435`, jammy et noble) depuis `44d9cd3`. Les huit paquets qui portent le
  numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de
  `GA.2434` à `GA.2435`. Six autres changent avec les correctifs ci-dessous (`zimbra-common-core-jar`,
  `zimbra-common-mbox-conf`, `zimbra-common-mbox-db`, `zimbra-mbox-service`, `zimbra-mbox-war`,
  `zimbra-mbox-webclient-war`) ; les dix autres gardent leur version.
- **Mise à jour depuis la GA 128 ou la GA 131, par la route complète**, d'un seul saut de la 128 à la 132 (les GA 129
  à 131 ne sont pas à poser avant), comme la GA 131 : `install.sh` tourne, Zimbra s'arrête et l'accès est fermé ;
  `zcs-ng-installer full-upgrade` demande le nom d'un instantané de la machine pris avant, machine éteinte, qui est le
  retour arrière. Le courrier entrant est retardé, pas perdu. La durée de la fenêtre est celle de la répétition, dite
  dans la fiche de mise à jour.
- **Correctifs de sécurité de l'amont** : onze, sept dans le serveur (`zimbra-common-core-jar`, `zimbra-mbox-service`…) et
  quatre dans le client web (impression, aperçu, partage et image de contact). Leur détail sera publié plus tard.
  - Le nettoyage des feuilles de style des messages lit le texte d'un style en entier, en une seule fois : le réglage
    `defang_style_unwanted_func` de la configuration locale n'a aucun effet.
  - Le client web refuse une image de contact qui n'est ni une adresse http(s), ni une image en ligne, ni un chemin
    commençant par `/` : un chemin relatif sans `/` ne donne plus d'image.
  - Une notification de partage reçue qui n'a pas la forme que le serveur écrit n'est plus transmise au client.
- **Installeur, tiers, console, modules** : ceux de la GA 131, octet pour octet.

## GA 131 — fabrication `10df1e8`, 2026-12-05

- **Archives** : reconstruites (`zcs-10.1.21_GA_2434`, jammy et noble) depuis `10df1e8`. Les huit paquets qui portent le
  numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de
  `GA.2433` à `GA.2434`. Les seize autres gardent leur version : seules leurs marques de construction changent, et
  `install.sh` les réinstalle tout de même. Le code de Zimbra est celui de la GA 128.
- **Mise à jour depuis la GA 130, par la route complète** : `install.sh` tourne, Zimbra s'arrête et l'accès est fermé ;
  `zcs-ng-installer full-upgrade` demande le nom d'un instantané de la machine pris avant, machine éteinte, qui est
  le retour arrière. Le courrier entrant est retardé, pas perdu. La durée de la fenêtre est celle de la répétition, dite
  dans la fiche de mise à jour.
- **Installeur** (`zcs-ng-installer`) :
  - la fenêtre suspend `cron.service` (et les minuteries d'apt, comme avant) : aucune tâche périodique ne démarre
    pendant la mise à jour, et elle est remise ensuite ; le bilan de fin le dit ;
  - le bilan de fin relit LDAP une fois avant de dire que les administrateurs ne sont pas comptés ;
  - `configure` pose, une seule fois, six réglages TLS : la courbe du proxy sur `auto`, ARIA et CAMELLIA exclues du
    proxy et de Postfix, TLS 1.0 et 1.1 fermés sur Postfix, pas de suite anonyme sur Postfix, et les deux listes
    d'échange de clés de Postfix laissées à OpenSSL. Chaque réglage a sa marque dans la configuration locale de zimbra :
    une valeur changée à la main avant le premier passage est gardée, et la marque ôtée refait le réglage
    (`docs/installeur.md`, « Les réglages TLS et leur marque »).
- **Tiers** : `zimbra-openssl` (avec `-lib` et `-dev`) **3.5.9-1zimbra8.8b1 → 3.5.9-1zimbra8.8b2**. Le fournisseur FIPS
  n'est plus chargé par `openssl.cnf` : OpenSSL offre l'échange hybride X25519MLKEM768, que négocient les clients qui le
  proposent. Les autres tiers sont ceux de la GA 128.
- **Console** : `zcs-ng-admin` **0.8.8-zcsng1 → 0.8.9-zcsng1**. La page « Services » ne compte plus un relevé ancien ni
  un hôte absent de l'annuaire. Le changement est dans la console seule ; l'agent Let's Encrypt et ses gestes sont
  les mêmes binaires.
- **Modules** : les autres sont ceux de la GA 130, octet pour octet.

## GA 130 — fabrication `0ba35bc`, 2026-12-04

- **Archives** : celles de la GA 128 (`zcs-10.1.21_GA_2433`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 130 ne change qu'un module, le webmail, sans arrêt de Zimbra.
- **Mise à jour, en un geste, depuis la GA 129** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-front`. La console, la passerelle MCP et
  ActiveSync sont déjà à jour : la ligne ne les nomme pas. Si elle est coupée au collage, `--no-remove` refuse tout
  retrait et `--only-upgrade` n'installe aucun paquet absent. La mise à jour relance le webmail (son module est actif) ;
  rien d'autre ne redémarre.
- **Webmail** : `zcs-ng-front` **0.4.6-zcsng1 → 0.4.7-zcsng1**.
  - Rédaction : plusieurs mails se joignent en un geste. La palette « Joindre un mail ou un contact » ne se ferme plus
    après un mail choisi : il y reste marqué « joint », et l'on en choisit un autre, jusqu'à cent par message, avant de
    fermer avec Échap. La marque se refait après une recherche et à la réouverture de la palette. Un mail déjà joint,
    choisi de nouveau, n'est pas joint deux fois. Un fichier ou un contact choisi ferme la palette, comme avant.
  - Le changement est dans le JavaScript et le CSS de la page : rien ne change côté serveur, aucune dépendance.
- **Modules** : les autres sont ceux de la GA 129, octet pour octet. **Tiers** : ceux de la GA 128.

## GA 129 — fabrication `1eb25e4`, 2026-12-04

- **Archives** : celles de la GA 128 (`zcs-10.1.21_GA_2433`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 129 ne change que deux modules, la console et la passerelle MCP, sans arrêt de Zimbra.
- **Mise à jour, en un geste, depuis la GA 128** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-gateway`. Le webmail et
  ActiveSync sont déjà à jour : la ligne ne les nomme pas. Si elle est coupée au collage, `--no-remove` refuse tout
  retrait et `--only-upgrade` n'installe aucun paquet absent. La mise à jour relance la passerelle (son module est
  actif) et recharge le proxy de Zimbra, sans relancer son maître ; les accès MCP accordés restent.
- **Console** : `zcs-ng-admin` **0.8.7-zcsng1 → 0.8.8-zcsng1**.
  - Le journal d'audit porte, avant et après une modification de compte, de domaine, de serveur ou de la
    configuration globale, les valeurs propres de l'objet, `null` quand la valeur est héritée. « Après » vient d'une
    seconde lecture faite une fois le changement passé ; un changement dont la seconde lecture ne répond pas reste à
    `ok`, sans « après ».
  - Les contrôles des certificats composent LDAP à toutes les adresses de la machine à la fois, sous la borne du
    port : une adresse muette ne cache plus une bonne adresse. Un arrêt de l'agent pendant les contrôles du
    renouvellement automatique se dit « l'agent s'arrête ».
- **Passerelle MCP** : `zcs-ng-gateway` **0.1.2-zcsng1 → 0.1.3-zcsng1**.
  - Un bloc d'en-têtes dont la lecture finit après la phase est indiqué indisponible (`headers_unavailable`), comme un
    bloc que la phase coupe.
  - Un fichier JSON de la passerelle (droits, `door.json`, configuration) doit finir avec son objet.
  - Dépendances : `golang.org/x/net` **0.62.0 → 0.63.0** et `golang.org/x/text` **0.43.0 → 0.44.0**.
- **Modules** : les autres sont ceux de la GA 128, octet pour octet. **Tiers** : ceux de la GA 128.

## GA 128 — fabrication `0c7276b`, 2026-12-04

- **Archives** : reconstruites (`zcs-10.1.21_GA_2433`, jammy et noble) depuis `0c7276b`. Les huit paquets qui portent
  le numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de
  `GA.2432` à `GA.2433` ; le cœur `zimbra-common-core-jar` et quatre paquets de la messagerie, de **10.1.21.1796328300**
  à **10.1.21.1796387839** ; `zimbra-mbox-webclient-war` de **10.1.21.1794429283** à **10.1.21.1796377783**. Les dix
  autres gardent leur version : seules leurs marques de construction changent, et `install.sh` les réinstalle tout
  de même.
- **Mise à jour depuis la GA 125, par la route complète** : la GA 128 contient les GA 126 et 127, qui n'ont pas à être
  installées avant. `install.sh` tourne, Zimbra s'arrête et l'accès est fermé ; `zcs-ng-installer full-upgrade`
  demande le nom d'un instantané de la machine pris avant, machine éteinte. Sur la copie d'un serveur en service, en
  GA 125, l'accès est resté fermé 18 min 43 s, essais du serveur compris ; avec l'instantané, compter une fenêtre de
  45 minutes. Le courrier entrant est retardé, pas perdu. Le retour arrière est l'instantané.
- **Corrections** : des correctifs de sécurité de l'amont, dans `zm-mailbox`, `zm-web-client`, `zm-ajax` et
  `zm-zimlets`, qui devient un composant construit chez nous.
  - Celui de `zm-ajax` agit sur un serveur dont `zimbraServiceEnabled` porte les quatre applications (`service`,
    `zimbra`, `zimbraAdmin`, `zimlet`). Un serveur qui a `zimbra` sans les quatre, par exemple un serveur de boîtes
    dont la console d'administration a été retirée, est traité comme séparé : la correction n'y fait rien.
- **Tiers** : ceux de la GA 127. Depuis la GA 125, cela fait `zimbra-nginx` **1.30.7 → 1.30.8**,
  `zimbra-proxy-components` **1.0.16-1zimbra8.8b3 → 1.0.17-1zimbra8.8b2** et `zimbra-postfix`
  **3.10.14-1zimbra8.7b10 → 3.10.14-1zimbra8.7b11**.
- **Modules** : ceux de la GA 127, octet pour octet.
- **Outils** : le MANIFESTE du dépôt nomme les outils de `0c7276b`, la fabrication. L'installeur n'a pas changé depuis
  la GA 126. Les essais de l'archive (`essais/archive.py`) relisent aussi chaque `.js` et `.zgz` livré.

## GA 127 — fabrication `9bc8d85`, 2026-12-04

- **Archives** : reconstruites (`zcs-10.1.21_GA_2432`, jammy et noble) depuis `0e0bc88`, dont les sources sont celles
  de `9bc8d85`. Les huit paquets qui portent le numéro de l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`,
  `-mta`, `-proxy`, `-snmp`, `-store`) passent de `GA.2431` à `GA.2432`. Les seize autres gardent leur version : seules
  leurs marques de construction changent, et `install.sh` les réinstalle tout de même.
- **Mise à jour depuis la GA 126, par la route complète**, comme pour la GA 126 : `install.sh` tourne, Zimbra s'arrête
  et l'accès est fermé ; `zcs-ng-installer full-upgrade` demande le nom d'un instantané de la machine pris avant,
  machine éteinte. Sur la copie d'un serveur en service, l'accès est resté fermé 19 min 43 s, essais du serveur
  compris ; avec l'instantané, compter une fenêtre de 45 minutes. Le courrier entrant est retardé, pas perdu. Le retour
  arrière est l'instantané.
- **Corrections** : des correctifs de sécurité de l'amont, dans `zm-build`, `zm-core-utils`, `zm-ldap-utilities`,
  `zm-oauth-social` et la recette de `zimbra-postfix`.
- **Tiers** : `zimbra-postfix` **3.10.14-1zimbra8.7b10 → 3.10.14-1zimbra8.7b11** ; Postfix reste en 3.10.14, seule la
  recette change.
- **Modules** : ceux de la GA 126, octet pour octet, sauf la double authentification (`zcs-ng-2fa`),
  **0.9.5-zcsng5 → 0.9.5-zcsng6**.
- **Outils** : le MANIFESTE du dépôt nomme les outils de `9bc8d85`, la fabrication. L'installeur n'a pas changé depuis
  la GA 126. La recette de `zcs-ng-2fa` 0.9.5-zcsng6 est sur la branche `zcs-ng-2fa-0005` (`b817912`), pas encore
  dans la fabrication.

## GA 126 — fabrication `b8b5546`, 2026-12-04

- **Archives** : reconstruites (`zcs-10.1.21_GA_2431`, jammy et noble). Les huit paquets qui portent le numéro de
  l'archive (`zimbra-core`, `-imapd`, `-ldap`, `-logger`, `-mta`, `-proxy`, `-snmp`, `-store`) passent de `GA.113` à
  `GA.2431` ; le cœur `zimbra-common-core-jar` et quatre paquets de la messagerie, de **10.1.21.1795663800** à
  **10.1.21.1796328300**. Dix autres paquets gardent leur version : seules leurs marques de construction changent.
  `install.sh` les réinstalle tout de même (corrigé à la GA 127 : on avait écrit qu'apt ne les réinstallait pas ;
  la comparaison avec ceux de la GA 125, refaite jars et wars compris, ne trouve rien d'autre que ces marques).
- **Mise à jour depuis la GA 125, par la route complète** : `install.sh` tourne, Zimbra s'arrête et l'accès est fermé.
  `zcs-ng-installer full-upgrade` demande le nom d'un instantané de la machine pris avant, machine éteinte. Sur la
  copie d'un serveur en service, l'accès est resté fermé 18 min 31 s, essais du serveur compris ; avec l'instantané,
  compter une fenêtre de 45 minutes. Le courrier entrant est retardé, pas perdu. Le retour arrière est l'instantané.
- **Installeur** : juste avant `install.sh`, une garde vérifie que l'état du serveur est sûr. Sinon, rien n'a changé :
  la mise à jour s'arrête à cette étape, avant `install.sh`, l'accès toujours fermé (`docs/installeur.md`).
- **Retirés** : `zimbra-dnscache` et `zimbra-unbound` ne sont plus livrés, avec leurs paquets de base, de composants
  et de bibliothèques (six paquets) ; `zm-gql` non plus, et spqr, geantyref et graphql-java sortent de `service.war`.
  Un fichier de réponses ne ramène plus un paquet retiré.
- **Corrections** :
  - des correctifs de sécurité de l'amont, dans `zm-core-utils`, `zm-build` et `zm-launcher` ;
  - `zm-oauth-social` est construit depuis sa source ;
  - `zmresetmysqlpassword` change le mot de passe de MariaDB tout ou rien, et relance chaque service avec le nouveau ;
  - le flux d'un fichier envoyé au serveur est refermé (ZBUG-4593).
- **Tiers** : `zimbra-nginx` **1.30.7 → 1.30.8** ; `zimbra-proxy-components`
  **1.0.17-1zimbra8.8b1 → 1.0.17-1zimbra8.8b2** ; `zimbra-timezone-data` **4.0.0.1794232800 → 4.0.0.1796323139**,
  les fuseaux de tzdata 2026f.
- **Modules** : ceux de la GA 125, octet pour octet (console 0.8.7-zcsng1, webmail 0.4.6-zcsng1, ActiveSync
  0.1.0-zcsng17, passerelle MCP 0.1.2-zcsng1).
- **Outils** : le MANIFESTE du dépôt nomme les outils de `3a6dc7d`, et l'étiquette `ga126` est sur `b8b5546`. Entre
  les deux, seuls changent l'installeur, son essai et `docs/installeur.md` ; le dépôt ne sert aucun outil. La mise à
  jour se fait avec l'installeur de `b8b5546`.

## GA 125 — fabrication `9738d56`, 2026-12-03

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 125 ne change que la console, sans arrêt de Zimbra.
- **Mise à jour, en un geste, depuis la GA 124** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. ActiveSync et le webmail
  sont déjà à jour : la ligne ne les nomme pas. Si elle est coupée au collage, `--no-remove` refuse tout retrait et
  `--only-upgrade` n'installe aucun paquet absent.
- **Un serveur resté en `https`, sans port 80, voit `zcs-ng-admin-config status` passer de 0 à 1** à la mise à
  jour : la ligne `route_acme=sans-port-80` le signale (ci-dessous). Ce n'est pas une panne de la mise à jour. Le
  mode `redirect` du proxy écoute sur le port 80, et `status` y reste à 0.
- **Console** : `zcs-ng-admin` **0.8.6-zcsng1 → 0.8.7-zcsng1**, les correctifs de la mise en production. Le
  webmail reste le 0.4.6-zcsng1 de la GA 122, la passerelle MCP la 0.1.2-zcsng1 de la GA 118, ActiveSync le
  0.1.0-zcsng17 de la GA 124 ; les autres modules restent ceux de la GA 124.
  - Les contrôles Let's Encrypt trouvent la réponse publique des noms sous com et net. Un nom absent du DNS est une
    réponse : « le nom n'existe pas dans le DNS ». Chaque vue, interne et publique, a son propre délai, et la vue
    publique s'arrête au bout de 30 s par nom.
  - Quitter la page arrête les contrôles à l'étape en cours, sans mettre en cause le DNS ni la route.
  - Pendant les contrôles, la page dit « Contrôles en cours… ». Une carte « En service aujourd'hui » montre chaque
    certificat et les services qui le servent.
  - Avec le proxy de Zimbra en mode `https`, rien n'écoute sur le port 80 et Let's Encrypt ne peut pas valider le
    serveur par HTTP-01. La page le dit et renvoie aux réglages TLS du serveur ; elle n'offre ni les contrôles ni
    « Commander de nouveau ». L'auto-signé et le certificat commercial restent offerts.
  - `zcs-ng-admin-config status` dit `route_acme=sans-port-80` quand les deux routes du défi sont là mais que rien
    n'écoute sur le port 80, lu dans `/proc/net/tcp` et `tcp6`. Il sort alors en 1, un état partiel.
  - Dépendances : aucune ne change.

## GA 124 — fabrication `3dc8190`, 2026-12-02

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 124 change la console et ActiveSync, sans arrêt de Zimbra. Elle suit la GA 123 avant toute mise
  en service : les deux se servent ensemble.
- **Avant la mise à jour, un instantané du serveur** : depuis la GA 122, la console passe l'état de son agent
  Let's Encrypt en version 2 (GA 123), que la 0.8.3 ne lit pas. Revenir à la GA 122 demande cet instantané.
- **Mise à jour, en un geste, depuis la GA 122 comme depuis la GA 123** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-eas`. Le webmail est
  déjà à jour : la ligne ne le nomme pas. Si la ligne est coupée au collage, `--no-remove` refuse tout retrait et
  `--only-upgrade` n'installe aucun paquet absent ; coupée juste après `zcs-ng-admin`, elle ne monte que la
  console : il suffit de la retaper entière.
- **Console** : `zcs-ng-admin` **0.8.4-zcsng1 → 0.8.6-zcsng1** (comprend la 0.8.5, qui n'a pas été publiée). Le
  webmail reste le 0.4.6-zcsng1 de la GA 122, la passerelle MCP la 0.1.2-zcsng1 de la GA 118 ; les autres modules
  restent ceux de la GA 123.
  - ActiveSync s'ouvre ou se ferme pour un compte et pour une classe de service.
  - L'agent Let's Encrypt refuse un fichier d'état qui porte autre chose après son objet.
  - Une commande des gestes que systemd ferme sans la lire, quand deux gestes se suivent de quelques millisecondes,
    repart au lieu de compter un échec du renouvellement automatique.
  - Après le redémarrage de nuit qui suit la pose d'un certificat, l'agent attend que les services répondent, 180 s
    au plus, avant de vérifier : jusqu'ici, il pouvait redémarrer l'annuaire et la messagerie chaque nuit. Un
    service qui répond avec un autre certificat que celui de l'agent est signalé en erreur, sans nouveau redémarrage.
  - Dépendances : aucune ne change de version. La console lie aussi `golang.org/x/net/html/charset` (x/net 0.63.0,
    déjà livré avec le webmail).
- **ActiveSync** : `zcs-ng-eas` **0.1.0-zcsng16 → 0.1.0-zcsng17**.
  - Un appareil qui se connecte par un alias est rangé sous le nom du compte.
  - ActiveSync se présente à Zimbra sous le nom du serveur : avec un certificat vérifié, la zcsng16 pouvait voir la
    connexion d'un téléphone refusée.
  - Un appareil qui demande un message en MIME le reçoit en chaîne. Un message qui n'est pas de l'UTF-8 valide, ou
    qui porte un octet nul, repasse en HTML, ou en texte s'il n'a pas de HTML.
  - Dépendances : aucune ne change.
- **Tiers** : `zimbra-proxy-components` **1.0.16-1zimbra8.8b3 → 1.0.17-1zimbra8.8b1**, la version que Zimbra a
  mise en ligne le 2026-12-02. Ce méta-paquet exige toujours notre `zimbra-nginx` 1.30.7. Le geste ne le nomme
  pas, et ce paquet ne change rien au serveur ; une mise à jour complète le prendra.

## GA 123 — fabrication `3ff88d2`, 2026-12-01

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 123 ne change que la console, sans arrêt de Zimbra.
- **Avant la mise à jour, un instantané du serveur** : la console 0.8.4 passe l'état de son agent Let's Encrypt en
  version 2, que la 0.8.3 ne lit pas. Revenir à la GA 122 demande cet instantané.
- **Mise à jour, en un geste, depuis la GA 120 comme depuis la GA 122** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-front`, la ligne de la
  GA 122. Depuis la GA 120, le webmail monte aussi ; depuis la GA 122, il est déjà à jour. Si la ligne est coupée au
  collage, `--no-remove` refuse tout retrait et `--only-upgrade` n'installe aucun paquet absent ; coupée juste après
  `zcs-ng-admin`, elle ne monte que la console : il suffit de la retaper entière.
- **Console** : `zcs-ng-admin` **0.8.3-zcsng1 → 0.8.4-zcsng1**. Le webmail reste le 0.4.6-zcsng1 de la GA 122, la
  passerelle MCP la 0.1.2-zcsng1 de la GA 118 ; les autres modules restent ceux de la GA 122.
  - Le renouvellement automatique des certificats Let's Encrypt. Il est coché d'office à la commande, et se change
    ensuite pour le renouvellement à la main, certificat par certificat. L'agent renouvelle de lui-même le dernier
    certificat qu'il a obtenu.
  - Un certificat obtenu avant la 0.8.4 passe en automatique à la mise à jour. Celle-ci ne lance aucune commande :
    une échéance déjà passée est tirée de nouveau, entre une heure et un jour après.
  - La console montre le mode du renouvellement au récapitulatif et sur la carte du certificat.
  - Dépendances : aucune ne change.

## GA 122 — fabrication `e2faa39`, 2026-12-01

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 122 ne change que le webmail, sans arrêt de Zimbra.
- **Mise à jour, en un geste, depuis la GA 120 comme depuis la GA 121** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin zcs-ng-front`. Depuis la
  GA 120, la console monte aussi, comme à la GA 121 ; depuis la GA 121, elle est déjà à jour. Si la ligne est coupée
  au collage, `--no-remove` refuse tout retrait et `--only-upgrade` n'installe aucun paquet absent ; coupée juste
  après `zcs-ng-admin`, elle ne monte que la console : il suffit de la retaper entière.
- **Webmail** : `zcs-ng-front` **0.4.5-zcsng1 → 0.4.6-zcsng1**. La console reste la 0.8.3-zcsng1 de la GA 121, la
  passerelle MCP la 0.1.2-zcsng1 de la GA 118 ; les autres modules restent ceux de la GA 121.
  - Un mail transféré en pièce jointe s'affiche sous le corps du message qui le porte, dans un bloc « Message
    joint » : ses en-têtes, son corps, ses pièces jointes et les messages qu'il porte à son tour. Le .eml reste
    parmi les pièces jointes, tel qu'il est venu.
  - Son corps HTML passe par le même filtre que celui du message lu. Ses images distantes ne s'affichent que sur
    « Afficher les images ».
  - La lecture s'arrête à trois niveaux et à huit messages joints par message ; au-delà, une ligne dit pourquoi.
  - Dépendances : x/net 0.63.0 et x/text 0.44.0.

## GA 121 — fabrication `a455e83`, 2026-12-01

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 121 ne change qu'un module, sans arrêt de Zimbra.
- **Mise à jour, en un geste** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. Si la ligne est coupée au
  collage, `--no-remove` refuse tout retrait et `--only-upgrade` n'installe aucun paquet absent. Si la console est
  active, la mise à jour la relance avec son agent, puis recharge le proxy, sans l'arrêter. Un déploiement de
  certificat en cours va d'abord au bout : jusqu'à 15 minutes.
- **Console d'administration** : `zcs-ng-admin` **0.8.2-zcsng1 → 0.8.3-zcsng1**. Les autres modules restent ceux de
  la GA 120.
  - Les cartes de sept pages passent l'une sous l'autre, en une colonne : les fiches d'un serveur, d'un compte,
    d'une classe de service et d'un administrateur, les réglages globaux, le résumé d'une file d'attente et les
    sessions d'un compte.
  - « Nouvel administrateur délégué » : un compte, existant ou créé dans le même geste, administre un ou plusieurs
    domaines, avec une seule confirmation. La console réutilise le rôle « Admin de domaine » du domaine, ou le crée.
    Depuis sa fiche, on lui ajoute ou retire un domaine, et on règle les classes de service qu'il peut donner et son
    plafond de quota ; ce qui reste hors de portée d'un administrateur de domaine y est dit.
  - « Accorder un droit » : plus de nom de droit à taper. « Autre droit » se choisit dans la liste des droits que le
    serveur connaît pour la cible, avec leur description, et l'on peut y chercher.
  - La page d'un domaine hors de la liste d'un administrateur délégué répond introuvable, même par son adresse.
  - Rien ne change pour les certificats ni pour l'agent Let's Encrypt : ses deux binaires sont ceux de la 0.8.2.

## GA 120 — fabrication `0c76fa6`, 2026-11-30

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 120 ne change qu'un module, sans arrêt de Zimbra.
- **Mise à jour, en un geste** : `sudo apt-get update`, puis
  `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zcs-ng-admin`. Si la ligne est coupée au
  collage, `--no-remove` refuse tout retrait et `--only-upgrade` n'installe aucun paquet absent. Si la console est
  active, la mise à jour la relance avec son agent, puis recharge le proxy, sans l'arrêter. Un déploiement de
  certificat en cours va d'abord au bout : jusqu'à 15 minutes.
- **Console d'administration** : `zcs-ng-admin` **0.8.0-zcsng1 → 0.8.2-zcsng1**. Les autres modules restent ceux de
  la GA 119.
  - L'agent Let's Encrypt : revenir à un certificat précédent garde celui qu'on quitte, et refuse le certificat déjà
    en service. Les ports sont relus pendant 15 s après chaque rechargement de nginx. Un arrêt de l'agent pendant une
    étape se dit comme tel (raison `arret`).
  - « Droits globaux » dit qu'un administrateur global a tous les droits par sa qualité, sans qu'aucun lui soit
    accordé un par un ; un administrateur global y voit aussi la liste des administrateurs globaux.
  - L'état des modules lit la santé du webmail sur son socket, et ce que le webmail dit de Zimbra, au lieu de « non
    vérifiable d'ici ».

## GA 119 — fabrication `91772af`, 2026-11-30

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 119 change un paquet tiers et un module, sans arrêt de Zimbra.
- **Mise à jour, en deux gestes et dans cet ordre.** Un paquet tiers passe par apt (`docs/maintenance.md`, « Trois
  circuits »), et l'installeur n'a pas de route pour une GA qui garde l'archive et change autre chose que nos services
  (`docs/installeur.md`, « La route services ») :
  1. `sudo apt-get update`, puis
     `sudo NEEDRESTART_SUSPEND=1 apt-get --no-remove --only-upgrade install zimbra-perl-mail-dkim`
     (corrigée le 2026-11-30 : `--no-remove` ajouté ; coupée, l'ancienne ligne retirait des paquets),
     puis amavis relancé, en zimbra : `sudo su - zimbra -c 'zmamavisdctl restart'`. `NEEDRESTART_SUSPEND=1` empêche
     needrestart de relancer des services à la fin d'apt, comme l'installeur le fait pour son propre apt : seul
     amavis est relancé, à la main ;
  2. `full-upgrade` : seul `zcs-ng-admin` est alors en retard, il prend la route services.

  Lancé avant le premier geste, `full-upgrade` prend la route complète, demande le nom de l'instantané et « oui »,
  puis refuse au pas 1 : même archive Zimbra, installée et proposée (« même GA »), et « rien n'a été changé ». On fait
  alors le premier geste, puis on relance `full-upgrade`.
- **Console d'administration** : `zcs-ng-admin` **0.7.5-zcsng2 → 0.8.0-zcsng1**. La page « Let's Encrypt » obtient et
  déploie les certificats Let's Encrypt du serveur (défi http-01), par un agent à part, `zcs-ng-admin-acme`, sans
  aucune capacité ; son journal est chaîné et en ajout seul, comme celui de la console.
- **DKIM** : `zimbra-perl-mail-dkim` **0.43 → 1.20261116** (patchs 0109 et 0110). Le courrier entrant signé par une
  clé RSA de 1024 bits se vérifie comme celui signé en 2048 bits ; les contrôles ARC de SpamAssassin s'allument
  (`docs/fabrication.md`). Les autres modules restent ceux de la GA 118.

## GA 118 — fabrication `2ab145f`, 2026-11-28

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 118 change l'installeur et deux modules.
- **Installeur** : la route services, une fois les paquets posés et à leur retour, rejoue l'install des services dans
  l'ordre de `configure`, à partir du premier service changé. Le webmail garde ainsi les applications connectées quand
  la passerelle MCP change avec lui (`docs/installeur.md`, « Le rejeu des installs »).
- **Webmail** : `zcs-ng-front` **0.4.4-zcsng1 → 0.4.5-zcsng1**.
- **Passerelle MCP** : `zcs-ng-gateway` **0.1.0-zcsng3 → 0.1.2-zcsng1**. Les autres modules restent ceux de la GA 117.

## GA 117 — fabrication `790d6b9`, 2026-11-28

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 117 change l'installeur et un module.
- **Installeur** : `full-upgrade` prend la route services quand une GA ne change que nos services séparés (webmail,
  console, ActiveSync, passerelle MCP) : il les monte sans arrêter Zimbra (`docs/installeur.md`, « La route
  services »).
- **Webmail** : `zcs-ng-front` **0.4.3-zcsng1 → 0.4.4-zcsng1**. Les autres modules restent ceux de la GA 116.

## GA 116 — fabrication `48d1507`, 2026-11-27

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 116 change deux modules.
- **Console d'administration** : `zcs-ng-admin` **0.7.3-zcsng1 → 0.7.5-zcsng2**.
- **ActiveSync** : `zcs-ng-eas` **0.1.0-zcsng14 → 0.1.0-zcsng16**. L'installeur et les autres modules restent ceux de
  la GA 115.

## GA 115 — fabrication `ed26964`, 2026-11-27

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 115 change un module.
- **Double authentification** : `zcs-ng-2fa` **0.9.5-zcsng4 → 0.9.5-zcsng5**. L'installeur et les autres modules
  restent ceux de la GA 114.

## GA 114 — fabrication `0de00e0`, 2026-11-27

- **Archives** : celles de la GA 113 (`zcs-10.1.21_GA_113`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 114 change l'installeur et trois modules.
- **Port 7073** : le port 7073 de mailboxd doit être filtré par le pare-feu. L'installeur, `zcs-ng-gateway` et
  `zcs-ng-eas` le disent : les refus et les ALERTE de l'installeur avec la passerelle MCP, le commentaire de la table
  écrite avec `FIREWALL=externe`, `zcs-ng.conf.exemple`, `docs/installeur.md`.
- **Passerelle MCP** : `zcs-ng-gateway` **0.1.0-zcsng2 → 0.1.0-zcsng3** ; son `README.zcs-ng` et le refus d'`install`
  tant que 7073 est joignable du réseau le disent. Même source Go ; le binaire ne change que par la version qu'il
  porte.
- **ActiveSync** : `zcs-ng-eas` **0.1.0-zcsng13 → 0.1.0-zcsng14** ; le commentaire d'`EAS_ZIMBRA_AUTH` dans
  `zcs-ng-eas-config`. Même binaire.
- **Webmail** : `zcs-ng-front` **0.4.1-zcsng2 → 0.4.3-zcsng1**. `zcs-ng-front-config remove` rend à Classic sa page de
  connexion et de déconnexion : il vide `zimbraWebClientLoginURL` et `zimbraWebClientLogoutURL` quand ils valent
  `/ng/`, laisse une autre valeur, puis fait relire sa configuration à mailboxd (`zmprov flushCache config`), sans le
  redémarrer. La page de Classic peut mener encore à `/ng/` jusqu'à une heure ; `zmmailboxdctl restart`, sous le
  compte zimbra, la rend tout de suite. Jusque-là, `remove` laissait ces deux réglages à `/ng/`. Ce saut comprend la
  0.4.2 : un drapeau sur chaque ligne de la liste, plein et rouge pour un mail suivi ; un corps HTML reçu sans son
  contenu se lit tel qu'envoyé ; ↓ et ↑ reprennent au dernier mail choisi ; la console se pose sur un webmail en
  marche.

## GA 113 — fabrication `83f9ec1`, 2026-11-26

- **Archives** : reconstruites (`zcs-10.1.21_GA_113`, jammy et noble) ; le cœur `zimbra-common-core-jar` passe de
  **10.1.21.1795014000** à **10.1.21.1795663800**.
- **Modules** : `zcs-ng-2fa` **0.9.5-zcsng3 → 0.9.5-zcsng4**, qui demande ce cœur. Les autres restent ceux de la
  GA 112.
- **Installeur** : `prepare-upgrade` simule désormais les modules avec les paquets de l'archive visée.

## GA 112 — fabrication `9107f7c`, 2026-11-26

- **Archives** : celles de la GA 109 (`zcs-10.1.21_GA_109`, jammy et noble), octet pour octet, comme les GA 110
  et 111 ; Zimbra n'est pas reconstruit. La GA 112 change l'installeur, ses essais et deux modules,
  `zcs-ng-convert` et `zcs-ng-office-ds`.
- **Mise à jour** : après un premier passage sur un serveur en service (zcsplus vers GA 111, le 2026-11-25),
  `full-upgrade` est la façon de mettre à jour ; `check`, `prepare-upgrade` et `upgrade` passent en annexe de
  `docs/installeur.md`. Une relance oublie les unités systemd des lancements arrêtés : les contrôles d'après la mise à
  jour ne les comptent plus en échec.
- **À faire avant la mise à jour : la ligne `FIREWALL`** du fichier de réponses, sans valeur par défaut. Au terminal,
  l'installeur demande `oui` ou `non` et écrit la réponse à la fin du fichier ; sans terminal (Ansible, cron), un
  fichier sans elle est refusé. Jusqu'à la GA 111, son absence valait `oui`.
- **Recommends des modules** : les modules se posent sans leurs `Recommends`. `upgrade` retire ce que les GA 110 et 111
  en ont laissé (terminal, GTK, mesa, pile Perl web…), 133 paquets en 22.04, et seulement ceux qu'une transaction d'apt
  de nos modules avait posés ; aucune liste en 24.04, où rien n'est retiré. Le retour est dans `docs/installeur.md`.
- **Conversion** : `zcs-ng-convert` **0.1.4-zcsng2 → 0.1.4-zcsng3** ; `libreoffice-math` et `poppler-data` deviennent
  des `Depends` (formules d'un document Writer, texte CJK d'un PDF).
- **OnlyOffice** : `zcs-ng-office-ds` **10.0.0.169-zcsng4 → 10.0.0.169-zcsng5** ; les trois polices deviennent des
  `Depends` : l'archive `universe` d'Ubuntu doit être joignable.
- **Route de zcsplus, documents** : zcsplus range les fichiers des documents hors du volume, sous
  `/opt/zimbra/store-briefcase`, où la 10.1 ne les cherche pas (un document ouvert répondait 500 après la route).
  `prepare-upgrade` les compte, `upgrade` les copie dans le volume juste après `install.sh`, sans rien écraser, les
  relit, puis efface du répertoire ce que le volume tient à l'identique, et le répertoire. Pour un serveur passé par la
  route de la GA 111, les commandes à la main sont dans `docs/migration-zcsplus.md`, « Les documents de zcsplus ».
- **Plusieurs serveurs** : une installation dont l'annuaire compte plus d'un serveur est refusée, avant tout changement.
  `prepare-upgrade` refuse aussi un annuaire qu'il ne peut pas lire.

## GA 111 — fabrication `fdc27c6`, 2026-11-25

- **Archives** : celles de la GA 109 (`zcs-10.1.21_GA_109`, jammy et noble), octet pour octet, comme la GA 110 ;
  Zimbra n'est pas reconstruit. Les modules sont ceux de la GA 110. La GA 111 change l'installeur et ses essais.
- **Installeur, `full-upgrade`** : une nouvelle commande fait la mise à jour en une fois. Elle enchaîne `check`,
  `prepare-upgrade`, la migration de MariaDB si sa version majeure change, `upgrade`, puis un bilan ; `reopen` reste
  à part, et les commandes séparées restent. Les premiers pas se font au terminal (lectures, nom de l'instantané,
  « oui ») ; la suite tourne dans une unité systemd que le terminal suit, et `--suivre` la reprend. À un arrêt, la
  commande redit son dernier message et la reprise à taper, et relancer la même commande reprend au bon pas. Une
  ALERTE nouvelle avant `install.sh` arrête ; `--lu` continue après lecture. `docs/installeur.md` la décrit.
- **Installeur, même GA** : le refus d'une mise à jour vers la GA déjà installée dit que ce numéro est celui de
  l'archive Zimbra, qu'une GA de zcs-ng peut garder celle de la précédente, et donne la version de `zimbra-core`
  installée ; les correctifs d'une GA passent par apt.
- **Installeur, `status` avec `FIREWALL=non`** : une ligne nouvelle dit les ports internes de Zimbra à fermer par
  votre pare-feu, ceux que ferme la table de `FIREWALL=oui`, puis finit comme celle de `FIREWALL=externe` : la
  console et l'administration (7071, 9071) ouvertes selon `OPEN_CONSOLE` et `ADMIN_NETWORKS`. Sur la machine office,
  sa propre ligne (443 et 8000) suit celle du relais. Le bilan de `full-upgrade` la reprend.
- **Installeur, `reopen` après une migration de MariaDB** : à l'état « fait », `reopen` refuse tant que la marque de
  la migration est là, et dit de jouer sa partie `after` ou de revenir à l'instantané pris après
  `prepare-upgrade`.
- **Installeur, pare-feu et fermeture** : un `systemctl start nftables` vide toutes les règles ; il relance
  maintenant aussitôt celles des unités nft de zcs-ng qui tournent, celle du pare-feu (`FIREWALL=oui`) comme celle
  de la fermeture pendant une mise à jour, par un drop-in de `nftables.service` posé et ôté avec elles. Arrêter une
  de ces unités après ce vidage n'est plus une erreur.
- **Essais du serveur** (`essais/serveur.py`) : I4 lit le dernier passage de mise à jour, aussi après `reopen`.

## GA 110 — fabrication `f30ca3e`, 2026-11-24

- **Archives** : celles de la GA 109 (`zcs-10.1.21_GA_109`, jammy et noble), octet pour octet ; Zimbra n'est pas
  reconstruit. La GA 110 change l'installeur, ses essais et le module `zcs-ng-eas`.
- **ActiveSync** : `zcs-ng-eas` **0.1.0-zcsng12 → 0.1.0-zcsng13**. Sans la console `zcs-ng-admin`, son écoute de la
  console n'échoue plus au départ du service, et le système ne reste plus « degraded ». La mise à jour efface l'échec
  laissé par la version précédente. Même binaire. Une console posée après coup, hors de l'installeur, demande
  `zcs-ng-eas-config install` pour que son interface ActiveSync s'allume.
- **Installeur, sources apt** : `check` (et donc `prepare-upgrade`) refuse une ligne de source qui nomme encore un
  hôte de `zimbra.com` ou de `zcsplus.com` hors des fichiers que l'installeur retire ou met de côté. Le refus cite le
  fichier, la ligne et son texte, à commenter ou retirer à la main.
- **Route de zcsplus, zimlets** : après le nettoyage, `zmprov fc zimlet` si un zimlet a été retiré, puis l'annuaire
  relu. Un `com_zextras_*` sans paquet, ou un zimlet que la route retire, encore déployé, est une ALERTE. Les zimlets
  que nomment les classes de service sans être déployés sont dits ; les classes restent telles quelles.
- **Route de zcsplus, `zimbra-onlyoffice`** : le refus d'un `zimbra-onlyoffice` de zcsplus non lu fait arrêter son
  Document Server (`zmonlyofficectl stop`) avant le retrait à la main. Une fois le paquet absent, que la route l'ait
  retiré ou l'administrateur avant elle, sa base `onlyoffice` et `/opt/zimbra/onlyoffice` sont dits, rien retiré.
- **Installeur, `check`** : sans `APT_KEY`, il nomme par ses empreintes la clé que livre l'archive
  (`util/zcs-ng-apt.asc`), pour qu'on la compare aux empreintes publiées avant d'aller plus loin, et la compare
  entière à celle que porte l'installeur. Une autre clé principale que la nôtre, une sous-clé en plus ou en moins, ou
  une archive sans ce fichier, est une ALERTE.
- **Installeur, mise à jour** : `upgrade` relève les unités systemd en échec avant et après. Une unité qui l'est
  après, et pas avant, est une ALERTE de ses contrôles. La migration MariaDB 11.4 fait de même dans son relevé. Si
  `systemctl` échoue, la ligne dit les unités non relevées.
- **Essais du serveur** (`essais/serveur.py`) : les comptes d'essai se créent par mailboxd, comme sous double
  authentification (`zmprov` sans `-l`). Un essai neuf, I4, n'admet aucune unité systemd en échec de plus qu'avant
  la dernière mise à jour. `docs/zcs-ng-2fa.md` dit comment créer un administrateur délégué sous double
  authentification.

## GA 109 — fabrication `710bcc1`, 2026-11-23

- **Migration de zcsplus vers zcs-ng** : `prepare-upgrade`, `upgrade` et `reopen` reconnaissent un serveur zcsplus et
  suivent sa route. C'est une mise à jour de GA ordinaire, avec la même fermeture, le même état, la même reprise et le
  même retour arrière. Zimbra arrêté, avant `install.sh`, la route retire les paquets Network et l'interface moderne,
  puis `zimbra-onlyoffice`, RabbitMQ et Erlang ; les paquets restés en « rc » sont purgés. Un abandon (`reopen` avant
  `upgrade`) remet apt comme avant `prepare-upgrade`. Les services reviennent à leur état d'avant `install.sh`. Le
  pas-à-pas est dans `docs/migration-zcsplus.md`.
- **Zimlets sans paquet** : `prepare-upgrade` les montre et demande, ou suit `ORPHAN_ZIMLETS` (`remove` ou `keep`) du
  fichier de réponses ; rien n'est retiré pendant la fenêtre. Zextras posé par son propre installeur est refusé : il
  se retire avant, par l'outil qui l'a posé. Les jars de `lib/ext` sans paquet sont dits. Le rôle Ansible passe
  `zcs_ng_orphan_zimlets` en `ORPHAN_ZIMLETS`.
- **Fenêtre de mise à jour** : de `prepare-upgrade` à `install.sh`, `zimbra.service` est sautée au démarrage de la
  machine ; un redémarrage ou le retour à un instantané à froid ne relance plus l'ancien Zimbra derrière la fermeture.
  Pendant la fenêtre, `status` ne sonde plus le web. `configure` redémarre mailboxd une seule fois, après les modules et
  la page de connexion.
- **Administrateurs** : avec `zcs-ng-2fa`, `configure` exige le second facteur de chaque compte d'administration
  (global, de domaine, délégué). Dix codes faux verrouillent le compte, un mot de passe faux non. `status` compte ceux
  à régler et ceux qui ne sont pas enrôlés. Sans `zcs-ng-2fa`, une ALERTE le dit dans `check`, `configure` et `status`.
- **Console d'administration** : avec `zcs-ng-admin`, son débit est borné par adresse au proxy (10 requêtes par seconde,
  rafale de 300, 429 au-delà). `OPEN_CONSOLE` (`no` par défaut, `ngadmin` ou `all`) ouvre 9071 au réseau, avec une
  ALERTE ; 7071 reste à `ADMIN_NETWORKS`. Avec `ngadmin`, la console d'administration de Zimbra reste à
  `ADMIN_NETWORKS`, et le reste du réseau ne voit que `/ngadmin/`. 9071 ne s'ouvre qu'à la fin de `configure`, une fois
  le second facteur et le débit vérifiés.
- **Pare-feu** : `FIREWALL=externe` déclare un pare-feu en amont. L'installeur ne pose alors aucune table, et dit ce que
  ce pare-feu doit fermer ; avec la passerelle MCP, il ferme quand même 7073 sur le serveur. Les unités du pare-feu et
  de la fermeture démarrent après `nftables.service` et se rechargent avec lui. `status` compare la table chargée aux
  règles écrites, et `configure` recharge une table qui en diffère.
- **`check` et `status`** : le port 80 se juge selon le mode du proxy (en `https`, il doit être fermé). L'extension
  convertd de Network sans `zcs-ng-convert` dans `MODULES` est dite par une ALERTE, avec la proposition de l'ajouter.
  Un module d'OnlyOffice absent n'est plus lancé.
- **Paquets** : construits des mêmes sources qu'à la GA 108 ; seul le texte d'un correctif de zm-build change. La GA
  109 porte surtout l'installeur.
- **Modules** : ceux de la GA 108 avec ses correctifs (section suivante), plus `zcs-ng-2fa` **0.9.5-zcsng2 →
  0.9.5-zcsng3** : le statut du compte s'applique aux mots de passe d'application. `zcs-ng-eas` reste en
  `0.1.0-zcsng12`.
- **Où elle tourne** : sur la forge, en essai, dont une copie d'un serveur zcsplus du parc.

## Correctifs de la GA 108 (paquets, sans nouvelle GA)

- **Passerelle MCP** `zcs-ng-gateway` **0.1.0-zcsng1 → 0.1.0-zcsng2** : correctifs de la passerelle MCP (gestion des
  sessions refusées, appel de zmprov). Le texte d'un mail donné à une application connectée est lu plus prudemment :
  un mail trop lourd à analyser est retenu et marqué, et la mise en page est mieux lue avant que le texte soit
  transmis. La documentation du paquet nomme la page Applications connectées du webmail et
  `zcs-ng-gateway mcp revoke --in-account` pour retirer les mots de passe d'application d'une boîte.
- **Webmail** `zcs-ng-front` **0.4.1-zcsng1 → 0.4.1-zcsng2** : reconstruit au même commit que la passerelle. Rien ne
  change à l'usage.

## GA 108 — fabrication `5d3ea8a`, 2026-11-20

- **Webmail** `zcs-ng-front` **0.4.1-zcsng1** (depuis 0.3.26) : Réglages › Sécurité montre les applications
  connectées, avec la passerelle MCP. Une application, c'est-à-dire un client MCP, reçoit un jeton qui ne sert qu'à
  chercher et lire les mails de la boîte. Le jeton se crée avec le mot de passe et le code de double authentification,
  pour 30 jours (90 au plus), sur un périmètre choisi. La carte montre chaque application, sa fin, son dernier usage et
  sa dernière adresse, et permet de la retirer. Elle ne se montre que si l'administrateur a ouvert l'accès MCP pour le
  compte ou son domaine, ou si le compte a déjà des autorisations. Le SBOM du paquet déclare aussi l'htmx que le
  webmail embarque.
- **Passerelle MCP** `zcs-ng-gateway` **0.1.0-zcsng1**, nouveau module (`MODULES=… zcs-ng-gateway`) : elle sert
  `https://<serveur>/mcp` à un client MCP qui présente son jeton, et ne lit que la boîte qui l'a autorisé. Elle
  demande `FIREWALL=oui` : le port 7073 de mailboxd doit être filtré par le pare-feu. Elle demande aussi `zcs-ng-2fa`,
  qui donne les mots de passe d'application. `check` et `configure` refusent sans l'un ou l'autre, avant de rien
  changer. Elle s'installe après la conversion et avant le webmail. À l'installation, rien n'est ouvert : il n'existe
  aucune autorisation, et la porte est fermée à tous les domaines et comptes jusqu'à `zcs-ng-gateway mcp open`.
- **Sans la passerelle**, le `status` du webmail dit sur la sortie d'erreur « zcs-ng-front :
  /run/zcs-ng-gateway/front.sock absent : pas d'applications connectées ». C'est attendu : le webmail reste en marche,
  et le code de sortie n'en dépend pas. La ligne disparaît une fois la passerelle installée.
- **Installeur, les minuteries d'apt** : pendant la fenêtre (une installation, ou une mise à jour de `prepare-upgrade`
  à `reopen`), `apt-daily.timer` et `apt-daily-upgrade.timer` ne sont plus masquées. Elles sont suspendues par un
  fichier de l'installeur, `/etc/systemd/system/<minuterie>.d/zcs-ng-installer.conf` : tant qu'il est là, ni un
  redémarrage ni un `systemctl start` ne les relancent. Leur activation reste celle de l'administrateur. À la fin,
  ces fichiers sont retirés et chaque minuterie revient comme elle était. Une minuterie que l'administrateur a masquée
  ou désactivée pendant la fenêtre reste arrêtée, et le journal le dit. La GA 107 relançait une minuterie désactivée
  pendant la fenêtre, et démasquait celle que l'administrateur avait masquée.
- **Installeur, le contrôle du pin de la GA** : il attend qu'apt soit libre, dix minutes au plus, avant de lire
  `apt-cache policy`. Ce qui ne se lit pas est dit « non vérifié », avec la sortie d'apt-cache, et non plus « sans
  effet ». La GA 107 pouvait donner une ALERTE « sans effet » fausse quand unattended-upgrades tournait en même temps.
  Le verrou de dpkg est sondé sans être pris : un apt qui démarrait pendant le contrôle n'échoue plus sur « Could not
  get lock ».
- **Où elle tourne** : sur la forge, en essai.

## GA 107 — fabrication `c725a72`, 2026-11-19

- **Java** : OpenJDK **17.0.21.1**, build Amazon Corretto **17.0.21.1.2** (depuis 17.0.21.0.11), avec les correctifs
  de sécurité de l'avis OpenJDK du 2026-11-17, dont CVE-2026-114938 (« Java4Shell », le décodeur base64 accéléré de
  Java, sur les processeurs dotés d'AVX-512 VBMI), et tzdata 2026f.
  **AVERTISSEMENT** : dépendance de moins de 8 jours, exception décidée par le mainteneur pour un correctif de sécurité critique
  (CVE-2026-114938).
- **Contre-mesure de CVE-2026-114938**, en défense en profondeur : mailboxd et les outils Java (`zmprov`,
  `zmmailbox`, le milter) démarrent avec `-XX:-UseBASE64Intrinsics`. L'option est ajoutée à `mailboxd_java_options`
  et `zimbra_zmjava_options` à l'installation comme à la mise à jour, sans rien changer d'autre à ces valeurs.
- **nginx 1.30.7** (depuis 1.30.6), la version de sécurité du 2026-11-18 : neuf CVE corrigées, dont deux en HTTP/2
  (CVE-2026-123007, CVE-2026-123633), que le proxy de zcs-ng active. `zimbra-proxy` et `zimbra-proxy-components`
  exigent désormais nginx 1.30.7.
  **AVERTISSEMENT** : dépendance de moins de 8 jours, exception décidée par le mainteneur pour un correctif de sécurité critique
  (CVE-2026-123007, CVE-2026-123633).
- **Webmail** `zcs-ng-front` **0.3.26-zcsng1** (depuis 0.3.24) : le front se nomme « zcs-ng front » auprès de
  Zimbra, sans numéro de version, et Réglages › Aide donne la version du webmail ; le volet de lecture lit les styles
  d'un mail comme un navigateur les lit : une déclaration qu'un navigateur écarte est écartée avant le nettoyage.
- **Console d'administration** `zcs-ng-admin` **0.7.3-zcsng1** (depuis 0.7.2) : la copie du journal d'audit vers
  journald se refait après un redémarrage de journald, ne retient plus la console quand journald ne lit pas, et dit
  une seule fois combien de lignes lui ont manqué. Le fichier d'audit reste la référence.
- **Modules Perl Data-UUID, DBD-SQLite et Socket** livrés pour amd64 (`zimbra-perl-data-uuid`,
  `zimbra-perl-dbd-sqlite`, `zimbra-perl-socket`), et non plus comme paquets indépendants de l'architecture : ils
  contiennent du code compilé. La mise à jour remplace les paquets de la GA 106.
- **Postfix** : le transport `smtp-amavis` ne pose plus `disable_dns_lookups`, un paramètre que Postfix 3.10 déclare
  obsolète et qui n'avait plus d'effet (`smtp_dns_support_level` décide) ; son avertissement disparaît de `postconf`.
  Un avertissement reste, connu : `smtpd_tls_dh1024_param_file`, gardé pour que les paramètres Diffie-Hellman du
  serveur restent ceux de `/opt/zimbra/conf/dhparam.pem`.
- **Où elle tourne** : sur la forge, en essai (installation neuve et mise à jour depuis la GA 106) ; sur la beta,
  version en service depuis le 2026-11-19.

## GA 106 — fabrication `57ba542`, 2026-11-16

- **Webmail** `zcs-ng-front` **0.3.24-zcsng1** (depuis 0.3.23) : à la connexion, au changement de mot de passe
  demandé et à l'activation de la double authentification, le webmail ne reprend un jeton d'étape qu'à l'étape
  pour laquelle le serveur l'a donné.
- **Modules Perl mis à jour** (entretien et correctifs de sécurité) : Archive-Zip 1.68, Config-IniFiles 3.003000,
  Convert-ASN1 0.34, Crypt-OpenSSL-RSA 0.41, Data-UUID 1.227, Date-Manip 7.00, DBD-SQLite 1.78, HTTP-Daemon 6.17,
  HTTP-Date 6.08, HTTP-Message 7.04, libwww-perl 6.83, Net-CIDR 0.27, Net-CIDR-Lite 0.24, Net-HTTP 6.24,
  Socket 2.043, URI 5.40, XML-Parser 2.59 ; et, nouveaux parce que ces versions les demandent,
  Clone 0.51, Crypt-OpenSSL-Bignum 0.09, File-ShareDir 1.118, MIME-Base32 1.303, Try-Tiny 0.32.
- **Messages d'erreur rendus** : la coupure d'urgence d'ActiveSync (`zcs-ng-eas-config remove`, `zcs-ng-eas`
  `0.1.0-zcsng12`) n'avale plus ses erreurs, et dit en clair qu'un service ou une écoute n'a pas pu être arrêté ;
  l'arrêt propre du Document Server (`zcs-ng-office-ds` `10.0.0.169-zcsng4`) écrit les siennes au journal, et n'y
  note plus de connexion refusée quand le service est déjà arrêté.
- **Postfix** construit avec la prise en charge des adresses et en-têtes internationalisés (SMTPUTF8), comme celui de
  Zimbra sur jammy et désormais aussi sur noble ; elle reste désactivée par défaut, comme chez Zimbra
  (`smtputf8_enable = no`).
- **Où elle tourne** : sur la forge, en essai (installation neuve et mise à jour depuis la GA 105) ; sur la beta,
  du 2026-11-17 au 2026-11-19.

## GA 105 — fabrication `4b527dd`, 2026-11-13

- **Webmail** `zcs-ng-front` **0.3.23-zcsng1** (depuis 0.3.18) : les dossiers de Courrier se replient un
  par un, et l'état suit le compte d'un appareil à l'autre ; une pièce jointe s'enregistre dans Fichiers
  même si son nom contient « : », « / » ou des guillemets, sous un nom corrigé et annoncé, et un nom déjà
  pris devient « nom (2) » ; dans Fichiers, un seul bouton « Nouveau » ouvre un menu des types de fichier
  (document, tableur, présentation, texte, Markdown), les types Office seulement avec Document Server (un
  document Office existant s'ouvre comme avant) ; une recherche de contacts dont les mots portent un
  antislash trouve ce qu'elle doit.
- **Fichiers** : un document Markdown (`.md`, `.markdown`, `.mkd`) rangé dans Fichiers est reconnu comme
  du Markdown (`text/markdown`).
- **OnlyOffice sur une machine à part** : le certificat du relais, copié à la main sur le serveur de courrier,
  est remis par l'installeur à root seul (0600), comme les autres fichiers de son répertoire.
- **Mise à jour** : pendant la fenêtre, l'installeur, son `status` et le rôle Ansible disent la même chose de
  l'accès. Il est fermé à tous, ou fermé sauf depuis `ADMIN_NETWORKS`. Il peut aussi être ouvert à tous, quand
  `ADMIN_NETWORKS` contient `0.0.0.0/0` ou `::/0`. `status` ne dit plus seulement « fermé » quand tout le monde
  passe.
- **rsync** 3.5.2 (depuis 3.4.1), correctifs de sécurité.
- **zimbra-erlang et zimbra-rabbitmq-server ne sont plus livrés** : rien ne les utilise, l'édition de documents passe
  par `zcs-ng-office-ds`.
- **Où elle tourne** : sur la forge, en essai (installation neuve et mise à jour depuis la GA 104) ; sur la beta,
  du 2026-11-14 au 2026-11-17.

## GA 104 — fabrication `e7791eb`, 2026-11-12

- **Double authentification** (`zcs-ng-2fa` `0.9.5-zcsng2`), activée dans la v1.
- **Édition et aperçu de documents OnlyOffice** dans le webmail. Le Document Server peut tourner sur le
  serveur de courrier ou sur une machine à part : un rôle Ansible pose ce choix (OFFICE local ou
  distant). Le Document Server ne va chercher que les adresses données par le jeton.
  - `zcs-ng-office` `0.1.0-zcsng4`, `zcs-ng-office-ds` `10.0.0.169-zcsng3`.
- **Webmail** `zcs-ng-front` **0.3.18-zcsng1** (depuis 0.3.14) : pixels de suivi retirés même quand les
  images sont affichées, image de signature jointe au message (avec sa taille maximale annoncée),
  mini-calendrier, entre autres.
- **Où elle tourne** : sur la forge, en essai (installation neuve et mise à jour depuis la GA 103) ; sur la beta,
  du 2026-11-13 au 2026-11-14.

## GA 103 — fabrication `e8356e2`, 2026-11-12

- **OpenLDAP** passe de 2.5.20 à **2.6.16**.
- **Journaux plus propres** : `zmlogger` accepte désormais un champ de statistiques vide, au lieu
  d'écrire une ligne d'erreur à chaque relevé incomplet.
- **Modules reconstruits avec Go 1.27.4.**
- **Modules** : console `zcs-ng-admin` `0.7.2-zcsng1` (union de confiance TLS, racine sur le port 9071),
  webmail `zcs-ng-front` `0.3.14-zcsng1`, ActiveSync `zcs-ng-eas` `0.1.0-zcsng11`, index et aperçu
  `zcs-ng-convert` `0.1.4-zcsng2`, correcteur `zcs-ng-spell` `0.1.0-zcsng5`.
- **Composants tiers** (inchangés depuis la GA 96, hormis OpenLDAP) : MariaDB 11.4.13 LTS, nginx 1.30.6,
  OpenLDAP 2.6.16, OpenJDK 17.0.21 (Amazon Corretto), OpenSSL 3.5.9, ONLYOFFICE Document Server 10.0.0.
- **Où elle tourne** : sur la beta, du 2026-11-12 au 2026-11-13.

## GA 99 — fabrication `5ca0d9c`, 2026-11-11

- **Correctifs de sécurité de l'amont** intégrés (le détail sera publié plus tard). C'est la seule
  différence avec la GA 96 : mêmes modules, mêmes composants tiers.
- **Où elle tourne** : sur la beta — première version de la beta à porter ces correctifs.

## GA 96 — fabrication `57395b8`, 2026-11-11 — sixième publication d'essai

Première distribution Zimbra 10.1.21 FOSS complète, reconstruite entièrement chez nous, sans composant
Network. Elle réunit tout le socle de la v1 à venir :

- **Installeur FOSS à nous** (Zimbra n'en publie plus) et **dépôt apt signé par notre clé** ; tous les
  paquets, tiers compris, reconstruits depuis les sources.
- **Base de données** : migration en place de MariaDB 10.1 vers **MariaDB 11.4.13 LTS**, en une fenêtre,
  pendant la mise à jour.
- **Composants tiers reconstruits** : nginx 1.30.6, OpenLDAP 2.5.20, Postfix 3.10.14,
  OpenJDK 17.0.21 (Amazon Corretto), OpenSSL 3.5.9, ClamAV 1.4.6, Unbound 1.26.2, curl 8.23.0,
  libxml2 2.15.4, Jetty 9.4.58, net-snmp 5.9.5.2, aspell 0.60.8.3, et une cinquantaine d'autres.
- **OnlyOffice** : ONLYOFFICE Document Server **10.0.0** (reprend les correctifs de sécurité publiés par
  ONLYOFFICE).
- **Modules** : console `zcs-ng-admin` `0.7.0-zcsng1` (refondue, administration déléguée, journal
  d'audit en ajout seul), webmail `zcs-ng-front` `0.3.13-zcsng1` (sous `/ng/`), correcteur
  `zcs-ng-spell` `0.1.0-zcsng4` (remplace le correcteur Classic, sans httpd ni PHP), ActiveSync
  `zcs-ng-eas` `0.1.0-zcsng10` (preuve de concept), index et aperçu `zcs-ng-convert` `0.1.2-zcsng1`,
  OnlyOffice `zcs-ng-office` `0.1.0-zcsng3` et `zcs-ng-office-ds` `10.0.0.169-zcsng2`.
- **Où elle tourne** : sur la forge (construction et essais).

## Versions d'essai antérieures (GA 93, GA.8 à GA.10)

Itérations d'essai internes qui ont mené à la v1 : montée des paquets tiers, premiers jets de
l'installeur, de la console et du webmail. Elles ne sont pas détaillées ici version par version et n'ont
pas été livrées en dehors des machines d'essai.
