# En cas de problème

Les problèmes vraiment rencontrés, chacun avec sa solution. Les commandes se tapent en `root` sur le serveur ; celles qui commencent par `./fluid-ng-installer`, dans le dossier de l'archive.

## Par où commencer

```sh
./fluid-ng-installer status
```

Il ne change rien. Lisez les lignes `ALERT` : elles disent ce qui ne va pas et, souvent, la commande qui le règle. Une seule est normale : celle qui rappelle que la console (9071) est ouverte à tout le réseau. Juste après l'installation, `GA pin: not checked, apt is busy` peut s'y ajouter : Ubuntu se met à jour. Relancez `status` quand il a fini.

Le journal de l'installeur est dans `/var/log/fluid-ng-installer.log`.

## Pendant l'installation

### La fenêtre s'est fermée, ou la connexion est tombée

L'installation continue sans la fenêtre. Reconnectez-vous et, dans le dossier de l'archive, relancez l'installeur pour la suivre :

```sh
./fluid-ng-installer
```

### L'installation s'est arrêtée

L'écran dit pourquoi et quoi faire ; la touche `l` montre le détail. Corrigez, puis appuyez sur `r`, ou relancez `./fluid-ng-installer` et choisissez « Les reprendre » : vos réponses sont gardées, et l'installation reprend où elle s'est arrêtée. **N'effacez pas** `/root/fluid-ng-installer` entre les deux : il contient les mots de passe et l'état de l'installation.

D'ici là, les tâches planifiées (`cron`) et les mises à jour automatiques d'Ubuntu restent suspendues : l'installeur les remet en route quand il va au bout.

### Le nom du serveur est refusé

Le plus souvent, une ligne du fichier des hôtes, `/etc/hosts`, donne au nom une adresse que la machine ne porte pas. L'écran montre cette adresse. Demandez les vraies :

```sh
hostname -I
```

Dans `/etc/hosts`, remplacez la ligne fautive par l'adresse du serveur, son nom complet et son nom court, par exemple `203.0.113.10 mail.example.org mail`. Puis appuyez sur `r`.

**Fluid-NG est déjà installé ?** Ne corrigez pas la ligne à la main : `./fluid-ng-installer check` affiche les lignes à coller, et la messagerie doit redémarrer ensuite ([Mettre à jour](mise-a-jour.md#2-contrôler-le-serveur)).

La machine a plusieurs adresses ? Mettez celle qui reçoit le courrier. Si le nom mène ailleurs dans le DNS, corrigez aussi le DNS ([Avant d'installer](avant.md#le-nom-et-le-dns)).

### La source des logiciels ne répond pas

Le serveur doit joindre notre dépôt de paquets :

```sh
wget -qO- https://apt.eyona.com/SHA256SUMS | head -n 1
```

- Une ligne s'affiche : le dépôt répond, relancez l'installeur.
- Rien ne s'affiche : regardez le DNS du serveur, puis le pare-feu en sortie (ports 80 et 443).

## La console ne s'ouvre pas

Demandez d'abord au serveur lui-même :

```sh
curl -sk -o /dev/null -w '%{http_code}\n' https://localhost:9071/ngadmin/
```

- **`303`** : la console marche. Un pare-feu placé devant le serveur bloque le port **9071** : ouvrez-le.
- **Autre chose** : lancez `./fluid-ng-installer status`.

Regardez aussi `OPEN_CONSOLE` dans `/root/fluid-ng.conf`. Avec `ngadmin`, la console répond à tout le monde. Avec `no`, elle ne répond qu'aux adresses d'`ADMIN_NETWORKS` : si votre navigateur passe par un VPN, son adresse n'est pas celle de votre connexion ssh. Après un changement :

```sh
./fluid-ng-installer configure
```

## Le compte administrateur est verrouillé

Dix mots de passe faux le verrouillent pendant une heure. Pour le rouvrir tout de suite, avec votre domaine :

```sh
su - zimbra -c 'zmprov ma admin@example.org zimbraAccountStatus active'
```

## Le certificat n'arrive pas

Presque toujours le port 80, fermé depuis Internet : [Obtenir le certificat](certificat.md#si-cela-échoue).

## La console montre tous les services arrêtés, mais le courrier marche

Deux causes possibles.

**Le service des tâches planifiées (`cron`) est arrêté** : l'état des services n'est plus relevé. Vérifiez :

```sh
systemctl is-active cron
```

Si la réponse n'est pas `active`, l'installeur le remet en route, ou donne dans une ligne `ALERT` la commande à taper :

```sh
./fluid-ng-installer configure
```

**Les journaux ont changé de format de date**, après une montée d'Ubuntu par exemple. Vérifiez :

```sh
tail -n 1 /var/log/zimbra-stats.log | cut -c1-25
```

La ligne doit commencer comme `Dec 26 02:10:00`. Si elle commence comme `2026-12-26T02:10:00`, remettez l'ancien format :

```sh
/opt/zimbra/libexec/zmsyslogsetup
```

Dans les deux cas, l'état des services revient en quelques minutes.

## Le courrier ne part pas

Regardez la file d'attente :

```sh
/opt/zimbra/common/sbin/postqueue -p
```

- **`Connection timed out` vers le port 25** : votre hébergeur bloque l'envoi. Demandez-lui d'ouvrir le port 25 en sortie.
- **Un refus du serveur d'en face** : lisez sa raison. Il manque souvent le nom inverse, le SPF ou la signature DKIM : [Que votre courrier soit bien reçu](courrier.md).

## Le courrier n'arrive pas

- Le MX du domaine mène-t-il au serveur ? Depuis votre ordinateur : `nslookup -type=mx example.org`.
- Le port 25 est-il ouvert depuis Internet ?
- Une mise à jour est-elle en cours ? L'accès reste fermé jusqu'à `reopen` ; `./fluid-ng-installer status` le dit.

## Un message « UNCHECKED contents » après un redémarrage

L'administrateur peut en recevoir un, le temps que l'antivirus charge ses signatures. Rien à faire, s'il n'en arrive plus ensuite.

## Demander de l'aide

Ouvrez un ticket sur [le dépôt du projet](https://github.com/fluid-ng/fluid-ng/issues), avec votre version d'Ubuntu, celle de Fluid-NG, et la sortie de `status`. Relisez-la avant : elle contient le nom de votre serveur et des adresses.

Pour une faille de sécurité, pas de ticket : écrivez à [security@fluid-ng.com](mailto:security@fluid-ng.com).
