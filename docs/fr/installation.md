# Installer Fluid-NG

D'un Ubuntu neuf à la première connexion. L'installation dure environ 40 minutes. Tout se fait en `root`, sur un seul serveur. Plus tard, pour passer à une nouvelle version : [Mettre à jour](serveur/mise-a-jour.md). Vous avez déjà un Zimbra 8.8 ? Installez d'abord ce serveur neuf, puis : [Migrer depuis Zimbra 8.8](serveur/migrer.md).

## 1. Ce qu'il faut

Le DNS et les ports à ouvrir devant le serveur sont dans [Avant d'installer](serveur/avant.md).

- Un serveur **Ubuntu 24.04**, amd64, **8 Go de mémoire** au moins. Ubuntu 22.04 marche aussi, mais pour une installation neuve, prenez 24.04 : vous n'aurez pas à [monter Ubuntu](serveur/ubuntu-2404.md) ensuite.
- Un Ubuntu **à jour**. Sinon, Ubuntu lance ses propres mises à jour juste après l'installation, et elles peuvent durer une demi-heure :

  ```sh
  apt update
  apt upgrade
  ```

  Si une fenêtre s'ouvre, gardez ce qui est proposé. Puis redémarrez, et reconnectez-vous :

  ```sh
  reboot
  ```
- Un **nom complet** pour lui, par exemple `mail.example.org`, qui mène à l'adresse du serveur. Réglez-le ainsi, avec votre nom :

  ```sh
  hostnamectl set-hostname mail.example.org
  ```

  Rien à écrire dans le fichier des hôtes : l'installeur s'en charge, même sur une image cloud, et montre le changement avant « Installer ».
- Un terminal d'au moins 80 colonnes sur 24 lignes.

Pour devenir `root` depuis un compte ordinaire : `sudo -i`.

## 2. Télécharger, vérifier, décompresser

Sous Ubuntu 22.04, écrivez `ubuntu22` à la place de `ubuntu24`. Restez dans `/opt`.

```sh
cd /opt && wget https://apt.eyona.com/archives/fluid-ng-ga159-ubuntu24-amd64.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga159-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
```

La deuxième commande doit afficher `OK`. Si elle affiche autre chose, n'allez pas plus loin. La somme vérifie que le téléchargement est intact, pas d'où il vient.

```sh
tar xzf fluid-ng-ga159-ubuntu24-amd64.tgz && cd fluid-ng-ga159-ubuntu24-amd64
```

## 3. Lancer l'installeur

```sh
./fluid-ng-installer
```

Les écrans suivent la langue du serveur, souvent l'anglais. Pour les avoir en français : `FLUIDNG_INSTALLER_LANG=fr ./fluid-ng-installer`.

Tout se passe sur cinq écrans. Les touches utiles sont rappelées en bas de chacun : flèches pour choisir, Espace pour cocher, Entrée pour continuer, Échap pour revenir.

| Écran | Ce qu'il demande |
|---|---|
| Contrôle | Il regarde la machine et ne change rien. Tout va bien : Entrée. Sinon, il dit quoi corriger ; puis la touche `r` vérifie à nouveau. |
| Nom | Le nom complet du serveur (`mail.example.org`), puis le domaine de messagerie (`example.org`). L'administrateur sera `admin@` suivi du domaine. |
| Modules | Tout est coché. Gardez au moins le webmail et la console d'administration ; décochez ce qui ne vous sert pas. |
| Résumé | Relisez, puis « Installer ». |
| Installation | Environ 40 minutes, sans question. La barre n'avance pas régulièrement : c'est normal. |

![L'écran des modules : les six sont cochés](images/installeur-modules.png)

![Le résumé : le serveur, le domaine, les modules, le changement dans le fichier des hôtes, puis « Installer »](images/installeur-resume.png)

L'installeur pose aussi le module de double authentification, sans l'activer : le choix vous revient, plus tard.

![L'installation en cours : l'étape, la barre et le temps écoulé](images/installeur-suivi.png)

La connexion est tombée, ou la fenêtre s'est fermée ? L'installation continue sans elle. Reconnectez-vous et relancez `./fluid-ng-installer` depuis le même dossier : vous la suivez de nouveau.

L'installation s'est arrêtée ? L'écran dit pourquoi et quoi faire ; relancée, elle reprend où elle en était. [En cas de problème](serveur/depannage.md#pendant-linstallation).

## 4. Se connecter

Le dernier écran donne les adresses et le compte.

![L'écran de fin : les adresses du webmail et de la console, le compte, le fichier du mot de passe](images/installeur-fin.png)

- Webmail : `https://mail.example.org/ng/` (votre nom).
- Administrateur : `admin@example.org` (votre domaine). Son mot de passe, généré, n'est jamais affiché ; pour le lire :

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```
- Le serveur démarre avec un certificat qu'il a signé lui-même : le navigateur avertit la première fois. Vérifiez que l'adresse est la vôtre, puis acceptez l'exception.
- Dix mots de passe faux verrouillent le compte d'un administrateur pendant une heure ; pour le déverrouiller tout de suite : `su - zimbra -c 'zmprov ma admin@example.org zimbraAccountStatus active'`.
- Console d'administration : `https://mail.example.org:9071/ngadmin/`, depuis n'importe quelle adresse, avec le mot de passe de l'administrateur. L'ancienne console de Zimbra (7071) est installée mais fermée au réseau : [l'ouvrir](serveur/ancienne-console.md).

## 5. Ensuite

[Premiers réglages](serveur/premiers-reglages.md) : le certificat, un premier compte. Puis [que votre courrier soit bien reçu](serveur/courrier.md) : la signature, le DNS, un envoi d'essai. Quelque chose ne répond pas ? [En cas de problème](serveur/depannage.md).

## Pour aller plus loin

- Sans écran, par un fichier de réponses : [Installer sans écran](serveur/sans-ecran.md).
- Tous les réglages, les mises à jour, le pare-feu, le dépôt apt, le fichier de réponses : [la référence de l'installeur](installeur.md).
- Les mêmes étapes, jouées par Ansible : [le README du rôle](../../installeur/ansible/README.md).
