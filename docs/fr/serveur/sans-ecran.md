# Installer sans écran

Pour un script, un outil comme Ansible, ou pour choisir chaque réglage : l'installeur lit un fichier de réponses et ne pose aucune question. Avec les mêmes modules, le résultat est le même qu'avec les écrans.

Préparez d'abord la machine ([Avant d'installer](avant.md)), puis téléchargez, vérifiez et décompressez l'archive ([Installer Fluid-NG](../installation.md)). Tout se tape en `root`, dans le dossier de l'archive.

## 1. Écrire le fichier de réponses

Trois lignes suffisent, avec votre nom et votre domaine :

```sh
cat > /root/fluid-ng.conf <<'END'
HOSTNAME=mail.example.org
DOMAIN=example.org
FIREWALL=yes
END
```

`FIREWALL=yes` ferme les ports internes de Zimbra au réseau. L'administrateur sera `admin@example.org`.

## 2. Contrôler, puis installer Zimbra

```sh
./fluid-ng-installer check
./fluid-ng-installer install
```

La première commande ne change rien et dit ce qui manque. La seconde est la plus longue : comptez environ 40 minutes pour toute l'installation. Si elle s'arrête, corrigez et relancez-la.

## 3. Ajouter les modules

Le webmail, la console et la double authentification (posée, mais éteinte) :

```sh
apt-get update
export NEEDRESTART_SUSPEND=1 DEBIAN_FRONTEND=noninteractive
apt-get install -y --no-install-recommends fluid-ng-2fa fluid-ng-admin fluid-ng-front
```

La ligne `export` évite les questions d'Ubuntu, qui arrêteraient un script.

Nommez-les dans le fichier de réponses, et ouvrez la console :

```sh
cat >> /root/fluid-ng.conf <<'END'
MODULES=fluid-ng-2fa fluid-ng-admin fluid-ng-front
OPEN_CONSOLE=ngadmin
END
```

Les écrans proposent quatre autres modules. Pour en avoir un, ajoutez son nom dans la commande `apt-get install` **et** sur la ligne `MODULES` :

| Module | Ce qu'il apporte |
|---|---|
| `fluid-ng-eas` | les téléphones (ActiveSync) |
| `fluid-ng-convert` | l'aperçu des pièces jointes et la recherche dedans |
| `fluid-ng-spell` | le correcteur orthographique du webmail classique |
| `fluid-ng-gateway` | la connexion d'outils d'IA (MCP), en lecture seule ; fermée tant que vous ne l'ouvrez pas |

Puis appliquez, et vérifiez :

```sh
./fluid-ng-installer configure
./fluid-ng-installer status
```

La suite est la même qu'avec les écrans : [Premiers réglages](premiers-reglages.md).

## Restreindre les accès

Avec le fichier ci-dessus, comme avec les écrans, la console répond à tout le monde, derrière le mot de passe de l'administrateur. Pour la réserver à certaines adresses, mettez ces deux lignes dans `/root/fluid-ng.conf`, la première à la place de `OPEN_CONSOLE=ngadmin` :

| Ligne | Effet |
|---|---|
| `OPEN_CONSOLE=no` | la console ne répond qu'aux adresses d'`ADMIN_NETWORKS` |
| `ADMIN_NETWORKS=203.0.113.0/24 198.51.100.7` | ces adresses, séparées par des espaces ; elles joignent aussi [l'ancienne console de Zimbra](ancienne-console.md) |

Mettez-y l'adresse que voit Internet, celle du VPN si vous en utilisez un. Puis :

```sh
./fluid-ng-installer configure
```

Une erreur ne vous enferme pas dehors : ssh n'est pas touché. Corrigez le fichier et relancez.

## Changer un réglage plus tard

Modifiez `/root/fluid-ng.conf`, puis relancez `configure`. Il se rejoue sans dégât : ce qui est déjà en place reste tel quel. Il peut redémarrer la messagerie, si un réglage le demande.

## Pour aller plus loin

- Tous les réglages : [la référence de l'installeur](../installeur.md) et [le fichier d'exemple](../../../installeur/fluid-ng.conf.example).
- Avec Ansible : [le rôle fourni](../../../installeur/ansible/README.md).
- Construire les paquets soi-même : [la fabrication](../fabrication.md).
