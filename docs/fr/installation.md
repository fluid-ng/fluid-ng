# Installer Fluid-NG

D'un Ubuntu neuf à la première connexion, en sept étapes. Chaque étape tient en une phrase et les quelques
commandes à taper. Tout se fait en `root`, sur un seul serveur. L'installation dure environ 30 minutes.

Cette page est le chemin court. Tout le détail (chaque réglage, les mises à jour, le pare-feu, apt) est dans
[la référence de l'installeur](installeur.md).

## Avant de commencer

- Un serveur sous **Ubuntu 24.04** (ou 22.04), amd64, avec **8 Go de mémoire** ou plus.
- Pour devenir `root` depuis un compte ordinaire, la première chose à faire : `sudo -i`. `wget` peut manquer sur un
  Ubuntu minimal : `apt-get install -y wget`.
- Un **nom complet** pour lui (par exemple `mail.example.org`), qui doit mener à l'adresse du serveur lui-même.
  Sur un Ubuntu neuf, réglez-le ainsi, avec votre nom et l'adresse de votre serveur (ici `203.0.113.10`) :

  ```sh
  hostnamectl set-hostname mail.example.org
  nano /etc/hosts
  ```

  Dans ce fichier, remplacez la ligne qui commence par `127.0.1.1` par l'adresse suivie du nom :
  `203.0.113.10 mail.example.org`. L'installeur refuse la ligne en `127.0.1.1`. Vérifiez avec `hostname -f`.
- Les ports 25, 80, 110, 143, 389, 443, 465, 587, 993, 995 et 7071 libres (un serveur neuf les a libres).

## 1. Télécharger l'archive

L'archive contient Zimbra 10.1, construit depuis ses sources, et l'installeur. Sous Ubuntu 22.04, écrivez
`ubuntu22` là où les commandes disent `ubuntu24`.

Le téléchargement se fait dans `/opt`, pas dans `/root` : l'outil de paquets de l'installeur ne sait pas lire le dossier de
l'archive sous `/root`, et la vérification échoue.

```sh
cd /opt
wget https://apt.eyona.com/archives/fluid-ng-ga150a-ubuntu24-amd64.tgz
```

## 2. La vérifier

La somme vient de la liste du même site ; la commande affiche `OK`, ou s'arrête sur une erreur.

```sh
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga150a-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
```

## 3. La décompresser, et entrer dans son dossier

```sh
tar xzf fluid-ng-ga150a-ubuntu24-amd64.tgz && cd fluid-ng-ga150a-ubuntu24-amd64
```

## 4. Répondre aux questions

L'installeur pose quatre questions courtes et écrit votre fichier de réglages, `/root/fluid-ng.conf` :

```sh
./fluid-ng-installer init
```

- **Le nom complet du serveur**, par exemple `mail.example.org` : celui que vous avez donné dans « Avant de commencer »
  est proposé, appuyez sur Entrée pour le garder.
- **Le domaine de messagerie**, par exemple `example.org` : l'administrateur est `admin@` suivi de ce domaine. La fin
  du nom ci-dessus est proposée.
- **Le pare-feu** : appuyez sur Entrée (`yes`), l'installeur ferme les ports internes de Zimbra au réseau.
- **Les réseaux qui peuvent joindre les consoles d'administration** : votre propre adresse, ou la plage de votre
  bureau (`203.0.113.0/24`). Laissé vide, les consoles ne répondent que sur le serveur lui-même.

`init` n'écrase jamais un fichier : pour répondre à nouveau, modifiez `/root/fluid-ng.conf` ou supprimez-le.

L'installeur ajoute lui-même le dépôt de paquets : rien à ajouter à la main. Pour écrire le fichier vous-même, pour un
script ou un outil comme Ansible, copiez `fluid-ng.conf.example` : [la référence](installeur.md) liste chaque ligne.

## 5. Vérifier le serveur, puis installer

La première commande ne change rien et dit ce qui manque ; la seconde installe Zimbra (25 à 30 minutes).

```sh
./fluid-ng-installer check
./fluid-ng-installer install
```

À ce stade, `check` peut dire que le correcteur orthographique et l'aperçu des pièces jointes ne sont pas installés :
c'est attendu, et l'étape 6 les ajoute si vous les voulez (`fluid-ng-spell` et `fluid-ng-convert`).

## 6. Ajouter les modules

Les modules sont la console, la double authentification et le webmail. Installez leurs paquets, nommez-les dans
le fichier de réglages, puis appliquez.

```sh
apt-get update && apt-get install --no-install-recommends fluid-ng-2fa fluid-ng-admin fluid-ng-front
echo "MODULES=fluid-ng-2fa fluid-ng-admin fluid-ng-front" >> /root/fluid-ng.conf
./fluid-ng-installer configure
./fluid-ng-installer status
```

L'installeur refuse la console sans le module de double authentification : gardez les trois ensemble.

## 7. Se connecter

Ouvrez le webmail sur `https://mail.example.org/ng/` (votre nom de serveur). L'administrateur est
`admin@example.org` (votre domaine) ; son mot de passe, généré, est dans un fichier qui n'est jamais affiché
ni écrit dans un journal :

```sh
cat /root/fluid-ng-installer/admin-password
```

Le serveur démarre avec un certificat qu'il a signé lui-même : votre navigateur avertira la première fois. Vérifiez que
l'adresse est bien la vôtre, puis acceptez l'exception. Un certificat d'une autorité pourra le remplacer plus tard.

**Mettez en place le second facteur tout de suite** pour cet administrateur, dans le webmail : tant qu'il ne l'est
pas, quiconque connaît le mot de passe pourrait le mettre en place à votre place ([la référence](installeur.md),
« Second facteur des administrateurs »).
Tant que c'est à faire, `status` dit que cet administrateur n'a pas de second facteur : c'est normal, et c'est la
seule chose à faire maintenant.

La console d'administration est sur `https://mail.example.org:9071/ngadmin/`. Par défaut, elle ne répond que depuis
le serveur lui-même, sauf si vous avez donné un réseau à l'étape 4 : pour en ajouter un plus tard, mettez
`ADMIN_NETWORKS=<votre réseau>` dans `/root/fluid-ng.conf` et relancez `./fluid-ng-installer configure`. La console demande le second facteur.

**Pour les autres comptes.** `configure` ouvre le second facteur sur le compte de l'administrateur. Si la section Sécurité du
webmail dit « Votre administrateur ne l'a pas ouverte pour ce compte. » pour l'administrateur, relancez `configure`. Pour
les autres comptes, ouvrez-le pour tous (il n'est pas exigé, seulement proposé) :
`su - zimbra -c "zmprov mc default zimbraFeatureTwoFactorAuthAvailable TRUE"`.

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

## Pour aller plus loin

- Tout ce que fait l'installeur, et chaque réglage : [la référence de l'installeur](installeur.md).
- Passer à une nouvelle version : la même référence, « Mise à jour d'une installation ».
- Les mêmes étapes, jouées par Ansible : [`installeur/ansible/README.md`](../../installeur/ansible/README.md).
