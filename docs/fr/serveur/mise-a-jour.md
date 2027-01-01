# Mettre à jour

Pour passer à une nouvelle version (une « GA »), une seule commande : `full-upgrade`. Vous vérifiez ensuite, puis `reopen` rouvre l'accès. Prévoyez une heure, à un moment calme : les mises à jour complètes que nous avons mesurées ont pris de 23 à 33 minutes.

Pendant la mise à jour, personne ne se connecte. Le courrier qui arrive n'est pas perdu : les serveurs qui l'envoient le gardent et réessaient.

> **En GA 154 sous Ubuntu 22.04, et vous voulez passer à 24.04 ?** Ne posez ni la 158 ni la 159 d'abord : suivez [la page dédiée](ubuntu-2404.md), qui fait les deux. **Déjà en GA 158 sous 22.04 ? Ne montez pas Ubuntu maintenant** : ce sera possible à partir de la prochaine archive Zimbra reconstruite, annoncée sur cette page dédiée.

## 1. Télécharger la nouvelle version

En `root`. Dans la deuxième ligne, mettez le numéro de la nouvelle version, et `ubuntu22` si le serveur est sous Ubuntu 22.04.

```sh
cd /opt
A=fluid-ng-ga159-ubuntu24-amd64
wget https://apt.eyona.com/archives/$A.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/$A.tgz$" | sed "s#archives/##" | sha256sum -c
```

La dernière commande doit afficher `OK`. Sinon, n'allez pas plus loin.

```sh
tar xzf $A.tgz && cd $A
```

## 2. Contrôler le serveur

```sh
./fluid-ng-installer check
```

Il ne change rien. À la fin, il doit dire `checks: ok`.

**Il dit que le nom du serveur mène à `127.0.1.1` ?** C'est courant sur une machine louée chez un hébergeur : au redémarrage, elle réécrit son fichier des hôtes. Sous ce message, l'installeur affiche deux ou trois lignes à coller, faites pour votre serveur. Collez-les dans l'ordre. La dernière redémarre la messagerie : comptez deux à trois minutes de coupure. Puis relancez `check`.

## 3. Prendre un instantané de la machine

Dans votre hyperviseur ou chez votre hébergeur, prenez un instantané de la machine entière, mémoire comprise ou machine éteinte, et notez son nom. **C'est le seul retour en arrière complet.** L'installeur ne peut pas le prendre à votre place. Vérifiez ensuite l'heure avec `timedatectl` : un instantané peut mettre l'horloge en retard.

## 4. Mettre à jour

```sh
./fluid-ng-installer full-upgrade
```

1. Il contrôle le serveur, sans rien changer.
2. Il demande le nom de l'instantané, puis d'écrire `yes`.
3. Il ferme l'accès, met à jour, et affiche un bilan.

Si seuls le webmail, la console ou d'autres services à part changent, il le dit : il n'arrête alors pas la messagerie, ne demande pas d'instantané et ne ferme pas l'accès. Il n'y a rien à rouvrir : passez l'étape 5.

Votre connexion tombe ? La mise à jour continue. Reconnectez-vous, revenez dans le dossier de l'étape 1, puis :

```sh
./fluid-ng-installer full-upgrade --suivre
```

Il s'arrête en route ? Il dit pourquoi, et quoi taper. Le plus souvent, on corrige et on relance la même commande.

S'il répond `services route refused … configure … then … full-upgrade` : rien n'a changé. Tapez les deux commandes qu'il affiche, dans l'ordre ; `configure` redémarre au besoin quelques services, sans fermer l'accès.

## 5. Vérifier, puis rouvrir

L'accès est encore fermé. Lisez le bilan, puis :

```sh
./fluid-ng-installer status
```

Il doit dire `services: all running`. Deux lignes sont normales : `access: upgrade closure`, l'accès est encore fermé, et l'`ALERT` qui rappelle que la console (9071) est ouverte à tout le réseau. Toute autre ligne `ALERT` : lisez-la avant de rouvrir.

- Tout va bien : rouvrez.

  ```sh
  ./fluid-ng-installer reopen
  ```

- Quelque chose ne va pas : **ne rouvrez pas**, et revenez à l'instantané.

**Après `reopen`, on ne revient plus en arrière** sans perdre le courrier reçu depuis.

Pour essayer vous-même le webmail avant de rouvrir, ajoutez avant l'étape 4 l'adresse IP de votre poste dans `/root/fluid-ng.conf`, par exemple `ADMIN_NETWORKS=203.0.113.25`. L'accès reste alors ouvert à cette adresse après la mise à jour. Elle peut aussi joindre l'ancienne console de Zimbra.

## Revenir en arrière

- **Avant `reopen`** : revenez à l'instantané. Vous perdez ce qui s'est passé entre l'instantané et la fermeture de l'accès ; prenez-le donc juste avant l'étape 4.
- **Après `reopen`** : on corrige sans revenir.

## Entre deux versions

Les mises à jour d'Ubuntu se font comme sur tout serveur, avec `apt-get update` puis `apt-get upgrade`. Un correctif de Fluid-NG publié pour la même GA arrive par la même voie. Les paquets de Zimbra livrés dans l'archive, eux, restent à leur version jusqu'au prochain `full-upgrade` : [la référence](../installeur.md#les-paquets-de-la-ga-tenus-à-leur-version) dit lesquels, et pourquoi.

## Pour aller plus loin

- Ce qui change dans chaque version : [le journal des versions](../CHANGELOG.md).
- Passer d'Ubuntu 22.04 à 24.04 : [la page dédiée](ubuntu-2404.md).
- Chaque pas et chaque cas d'arrêt : [la référence de l'installeur](../installeur.md#mise-à-jour-dune-installation).
