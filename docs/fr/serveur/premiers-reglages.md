# Premiers réglages

Le serveur est installé. Voici, dans l'ordre, ce qui reste à faire avant de donner des adresses.

## 1. Entrer dans la console

Ouvrez `https://mail.example.org:9071/ngadmin/`, avec le nom de votre serveur.

- Adresse : `admin@example.org`, avec votre domaine.
- Mot de passe : l'installeur l'a tiré au hasard. Pour le lire, en `root` sur le serveur :

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```

La première fois, le navigateur avertit que le certificat n'est pas reconnu : le serveur l'a signé lui-même. Vérifiez que l'adresse est la vôtre, puis acceptez l'exception. L'étape 2 règle cela.

La page ne s'ouvre pas ? Voir [En cas de problème](depannage.md#la-console-ne-souvre-pas).

## 2. Obtenir un certificat

[Obtenir le certificat](certificat.md) : dix minutes, gratuit, puis il se renouvelle seul.

## 3. Changer le mot de passe de l'administrateur

Dans la console : « Domaines », votre domaine, le compte `admin`, puis « Changer le mot de passe ». Prenez-le long. La console vous ramène alors à sa page de connexion : entrez avec le nouveau. Dix mots de passe faux verrouillent le compte pendant une heure.

Le fichier de l'étape 1 garde l'ancien mot de passe : il n'ouvre plus rien.

## 4. Que votre courrier soit bien reçu

Sans signature DKIM ni nom inverse, vos messages finissent souvent dans les indésirables, et rien ne vous le dit. Cinq étapes, à faire avant d'écrire à l'extérieur : [Que votre courrier soit bien reçu](courrier.md).

## 5. Créer un compte

Dans la console : « Domaines », votre domaine, « Nouveau compte », puis « Créer le compte ». Le détail est dans [Les comptes](https://fluid-ng.com/guides/console/comptes.html).

La personne ouvre ensuite le webmail : `https://mail.example.org/ng/`. À sa première connexion, il lui demande de choisir son propre mot de passe : la case qui le demande est cochée d'avance.

Les téléphones (ActiveSync) sont fermés au départ. Pour les ouvrir à ce compte : sur sa page, « Synchronisation des téléphones », « ouvert ».

## 6. Essayer

La boîte de l'administrateur contient déjà des dizaines de messages « Service … stopped » et « Service … started » : ils viennent de l'installation.

1. Depuis le webmail, écrivez à une adresse extérieure, puis répondez depuis cette adresse.
2. Regardez que le message envoyé n'est pas dans les indésirables.
3. Dans la console, « Services » : tout doit être en marche.

## Si vous le voulez : la double authentification

Elle est installée, mais éteinte, et rien ne l'exige. Pour la proposer, réglez-la dans la console, sur un compte ou sur une classe de service. Chacun l'active ensuite dans son webmail : [La double authentification](https://fluid-ng.com/guides/2fa.html).

## Avant de recevoir du vrai courrier

Mettez en place une sauvegarde de la machine entière, et essayez de la restaurer une fois. L'installeur ne sauvegarde pas vos boîtes.
