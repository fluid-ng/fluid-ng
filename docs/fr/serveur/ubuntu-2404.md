# Passer d'Ubuntu 22.04 à 24.04

On monte d'abord Ubuntu, avec Fluid-NG en place, puis on pose la version de Fluid-NG faite pour 24.04. Prévoyez **une heure et demie** : le courrier entrant attend chez les expéditeurs.

**Vous installez un serveur neuf ? Prenez directement Ubuntu 24.04** : cette page n'est pas pour vous.

| Votre serveur, sous Ubuntu 22.04 | Quand monter |
|---|---|
| GA 154 ou plus ancienne | maintenant : Ubuntu 24.04, puis la GA 159 |
| GA 158 ou plus récente | pas encore : à partir de la prochaine archive Zimbra reconstruite, annoncée ici |

> **Déjà en GA 158 sous 22.04 ? N'essayez pas maintenant : restez sous 22.04.** Attendez la prochaine archive Zimbra reconstruite, annoncée ici. Une nouvelle GA ne suffit pas : elle peut garder la même archive. Une fois Ubuntu monté, l'installeur refuserait de poser cette archive par-dessus elle-même, et forcer ferait perdre le courrier.

Tout se tape en `root`.

## 1. Préparer

- Ouvrez **deux connexions ssh**, et gardez l'accès à la console de la machine (hyperviseur ou hébergeur) : pendant une dizaine de minutes, aucune nouvelle connexion ssh ne passera.
- Notez le nombre de services en marche, pour comparer à la fin :

  ```sh
  su - zimbra -c 'zmcontrol status' | grep -c Running
  ```

- Il faut 10 Go libres sous `/usr` et `/var`, et `screen`. Pour `/boot`, l'outil d'Ubuntu vérifie lui-même la place, et s'arrête s'il en manque :

  ```sh
  df -h /usr /var /boot
  command -v screen
  ```

- Écartez les dépôts tiers (supervision, sauvegarde…) : ils peuvent bloquer la montée. Leurs programmes restent installés. Regardez ce qu'il y a :

  ```sh
  ls /etc/apt/sources.list.d
  ```

  Laissez `fluid-ng.sources`, et `ubuntu.sources` s'il existe. Renommez chaque autre fichier, ici `autre.list` :

  ```sh
  cd /etc/apt/sources.list.d
  mv autre.list autre.list.disabled
  ```

- Simulez la mise à jour d'Ubuntu. La réponse doit être `0` ; sinon, arrêtez-vous.

  ```sh
  apt-get update
  apt-get -s --no-remove dist-upgrade | grep -cE '^Inst (zimbra|fluid-ng|zcs-ng)'
  ```

- Puis faites-la :

  ```sh
  apt-get --no-remove dist-upgrade
  ```

  Des fenêtres peuvent s'ouvrir : un noyau neuf, des services à redémarrer. Gardez ce qui est proposé, et validez par Ok. Les fichiers de configuration : `n`, garder le vôtre.

- Redémarrez, même si Ubuntu ne le demande pas : ce qu'un redémarrage dérange se voit ainsi avant de monter. Puis attendez que la messagerie réponde de nouveau :

  ```sh
  su - zimbra -c 'zmcontrol stop'
  systemctl stop zimbra
  systemctl reboot
  ```

- Téléchargez la GA 159 pour 24.04. La dernière commande doit afficher `OK` :

  ```sh
  cd /opt
  A=fluid-ng-ga159-ubuntu24-amd64
  wget https://apt.eyona.com/archives/$A.tgz
  wget -qO- https://apt.eyona.com/SHA256SUMS | grep "archives/$A.tgz$" | sed "s#archives/##" | sha256sum -c
  ```

- Lancez son contrôle, sans rien poser encore. Il marche aussi sous 22.04, et doit finir par `checks: ok`. S'il parle de `127.0.1.1`, collez les lignes qu'il affiche, dans l'ordre, puis relancez-le ([le détail](mise-a-jour.md#2-contrôler-le-serveur)). **Ne montez pas Ubuntu avant ce `checks: ok`.**

  ```sh
  tar xzf $A.tgz && cd $A
  ./fluid-ng-installer check
  ```

## 2. Geler les paquets de Fluid-NG

Sans cela, Ubuntu proposerait de les retirer. Lancez la préparation depuis le dossier de la **nouvelle** version, celui pour 24.04, extrait à l'étape 1. Elle prend une minute, sans rien afficher d'abord :

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer prepare-release-upgrade
```

Ne la lancez pas depuis le dossier de votre version actuelle : il ne vérifie pas si la montée est possible.

Elle annonce le nombre de paquets gelés (`held`). Si elle affiche `ERROR`, arrêtez-vous et lisez la ligne. `Stay on this Ubuntu` : la montée n'est pas encore possible pour votre serveur. Rien n'a changé, restez sous 22.04.

## 3. Arrêter la messagerie, prendre l'instantané

```sh
su - zimbra -c 'zmcontrol stop'
systemctl stop zimbra
```

Prenez maintenant un instantané de la machine, avec **tous ses disques**, et notez son nom. C'est le seul retour en arrière.

Un instantané peut mettre l'horloge en retard. Avant de continuer, vérifiez l'heure, et qu'on lit `System clock synchronized: yes` :

```sh
timedatectl
```

## 4. Monter Ubuntu

De 15 à 20 minutes. Restez devant : la montée s'arrête à chaque question. Lancez la montée dans `screen`, pour qu'une coupure ne l'arrête pas :

```sh
screen -S montee
```

Puis, dans `screen` :

```sh
do-release-upgrade
```

| Question | Réponse |
|---|---|
| `Continue [yN]`, après les notes de version | `y` |
| `Do you want to start the upgrade?` | `d` pour lire la liste, `q` pour en sortir. Aucun nom `zimbra` ni `fluid-ng` sous `Remove` : `y`. Sinon `n`, et arrêtez-vous |
| `limits.conf`, ou un autre fichier de configuration | `n`, garder le vôtre |
| `Reboot recommended` (resolvconf) | Entrée |
| `Remove obsolete packages?` | `d`, la même vérification, puis `y` |
| `Restart required` | `y` |

Les lignes `Hold prevents MarkGarbage of zimbra-…` sont normales : elles disent que nos paquets restent.

Connexion perdue ? Attendez 15 minutes, reconnectez-vous, puis `screen -x`.

La montée abandonne dès le début (« install all available updates », un dépôt qui ne répond pas) ? Rien n'est changé. Corrigez, puis relancez `do-release-upgrade`. Pour remettre à plus tard, relancez la messagerie : `systemctl start zimbra`.

## 5. Vérifier

```sh
lsb_release -rs
dpkg --audit
su - zimbra -c 'zmcontrol status' | grep -c Running
```

Il faut lire `24.04`, puis, sans rien entre les deux, le nombre noté à l'étape 1. Les services mettent quelques minutes à démarrer. Sinon, revenez à l'instantané.

Fluid-NG tourne déjà sur 24.04 et reçoit le courrier. Enchaînez sans attendre.

## 6. Poser Fluid-NG pour 24.04

L'archive est déjà téléchargée :

```sh
cd /opt/fluid-ng-ga159-ubuntu24-amd64
./fluid-ng-installer full-upgrade
```

Puis suivez [Mettre à jour](mise-a-jour.md#4-mettre-à-jour) à partir de l'étape 4, jusqu'à `reopen`. L'instantané est déjà pris : donnez le nom de celui de l'étape 3. L'installeur dégèle lui-même les paquets.

Il s'arrête en route ? N'effacez pas `/root/fluid-ng-installer` : il y note où reprendre.

Après `reopen`, remettez les dépôts écartés à l'étape 1, dans leur version pour 24.04.

## Revenir en arrière

**Jusqu'à `reopen` seulement.** Revenez à l'instantané, vérifiez l'heure avec `timedatectl`, puis relancez la messagerie :

```sh
systemctl start zimbra
```

| Vous revenez | Courrier perdu, reçu et envoyé |
|---|---|
| avant le redémarrage de l'étape 4 | aucun |
| avant `reopen` | celui des minutes entre ce redémarrage et la fermeture de l'accès, à l'étape 6 |
| après `reopen` | tout, depuis ce redémarrage : ne le faites pas |

Les paquets restent gelés ; la prochaine mise à jour les dégèle. Remettez aussi les dépôts écartés à l'étape 1.
