# Installer Fluid-NG

D'un Ubuntu neuf à la première connexion. L'installation de Zimbra dure 25 à 30 minutes. Tout se fait en `root`, sur un seul serveur. Les réglages avancés, les mises à jour et Ansible sont dans [la référence de l'installeur](installeur.md).

## 1. Ce qu'il faut

- Un serveur **Ubuntu 24.04** (ou 22.04), amd64, **8 Go de mémoire** au moins.
- Un **nom complet** pour lui, par exemple `mail.example.org`, qui mène à l'adresse du serveur. Réglez-le ainsi, avec votre nom :

  ```sh
  hostnamectl set-hostname mail.example.org
  ```

  Puis ouvrez `nano /etc/hosts` et remplacez la ligne qui commence par `127.0.1.1` par l'adresse du serveur suivie du nom, par exemple `203.0.113.10 mail.example.org`. Vérifiez avec `hostname -f` : s'il donne déjà le bon nom, passez à la suite.
- Un terminal d'au moins 80 colonnes sur 24 lignes.

Pour devenir `root` depuis un compte ordinaire : `sudo -i`.

## 2. Télécharger, vérifier, décompresser

Sous Ubuntu 22.04, écrivez `ubuntu22` à la place de `ubuntu24`. Restez dans `/opt`.

```sh
cd /opt && wget https://apt.eyona.com/archives/fluid-ng-ga154-ubuntu24-amd64.tgz
wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/fluid-ng-ga154-ubuntu24-amd64.tgz$" | sed "s#archives/##" | sha256sum -c
tar xzf fluid-ng-ga154-ubuntu24-amd64.tgz && cd fluid-ng-ga154-ubuntu24-amd64
```

La deuxième commande doit afficher `OK`. Si elle affiche autre chose, n'allez pas plus loin. La somme vérifie que le téléchargement est intact, pas d'où il vient.

## 3. Lancer l'installeur

```sh
./fluid-ng-installer
```

Sans argument, il pose ses questions sur des écrans. Flèches pour choisir, Tab pour changer de bouton, Entrée pour valider, Espace pour cocher.

| Écran | Ce qu'il demande |
|---|---|
| Vérification de la machine | Il n'installe rien. Il affiche le résultat ; Entrée pour continuer. S'il refuse, ce qu'il dit est à corriger (le plus souvent le nom, étape 1), puis « Réessayer ». |
| Nom du serveur | Le nom complet (`mail.example.org`), puis le domaine de messagerie (`example.org`). L'administrateur sera `admin@` suivi du domaine. |
| Modules | Webmail, console d'administration et double authentification sont cochés. Gardez les trois ; la console exige la double authentification. |
| Pare-feu | Gardez « Oui ». Puis les réseaux qui peuvent joindre la console : votre adresse est proposée (sous `tmux` ou `screen`, tapez-la) ; vide, seul le serveur lui-même la joint. |
| Résumé | Relisez, puis « Installer ». |
| Installation et fin | Zimbra (25 à 30 minutes), puis les modules et un contrôle ; ne fermez pas la fenêtre. À la fin, l'écran donne les adresses. |

Si l'installation s'arrête, l'écran dit pourquoi ; relancez `./fluid-ng-installer`, elle reprend. Ports, `whiptail`, fichier de réponses : [la référence](installeur.md).

## 4. Se connecter

- Webmail : `https://mail.example.org/ng/` (votre nom).
- Administrateur : `admin@example.org` (votre domaine). Son mot de passe, généré, n'est jamais affiché ; pour le lire :

  ```sh
  cat /root/fluid-ng-installer/admin-password
  ```
- Le serveur démarre avec un certificat qu'il a signé lui-même : le navigateur avertit la première fois. Vérifiez que l'adresse est la vôtre, puis acceptez l'exception.
- **Le second facteur est demandé à la première connexion de l'administrateur.** Prévoyez une application de codes (TOTP) sur votre téléphone. Le webmail donne dix codes de secours : gardez-les. La console redemande ensuite le code.
- Console d'administration : `https://mail.example.org:9071/ngadmin/`. Elle ne répond que depuis les réseaux donnés à l'écran « Pare-feu » ; vide, seulement depuis le serveur.

Tout le reste (fichier de réponses, Ansible, mises à jour, pare-feu, dépôt apt) : [la référence](installeur.md).
