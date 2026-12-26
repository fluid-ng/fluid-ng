# Ouvrir l'ancienne console de Zimbra

La console de Fluid-NG (`/ngadmin/`, port 9071) remplace celle de Zimbra (`/zimbraAdmin/`, port 7071). L'ancienne est installée avec le serveur, mais **fermée au réseau**. Vous y êtes habitué, ou il vous manque un réglage ? Ouvrez-la aux adresses d'où vous travaillez.

Tout se tape en `root`, dans le dossier de l'archive.

## L'ouvrir

Mettez votre adresse à la place de `203.0.113.5` ; plusieurs adresses se séparent par des espaces. C'est l'adresse avec laquelle votre navigateur sort sur Internet : celle du VPN si vous en utilisez un, pas toujours celle de votre connexion ssh.

```sh
sed -i '/^ADMIN_NETWORKS=/d' /root/fluid-ng.conf
echo 'ADMIN_NETWORKS=203.0.113.5' >> /root/fluid-ng.conf
./fluid-ng-installer configure
```

`configure` dure environ cinq minutes. Le courrier et le webmail continuent de marcher ; la console de Fluid-NG, elle, ne répond qu'à ces adresses pendant environ trois minutes, puis à tout le monde de nouveau. Une ligne `ALERT console: 9071 was open to the whole network while …` est alors normale.

Ouvrez ensuite `https://mail.example.org:7071/zimbraAdmin/`, avec le nom de votre serveur. Le compte et le mot de passe sont ceux de la console de Fluid-NG. Si un pare-feu se trouve devant le serveur, il doit laisser passer le port 7071 depuis ces adresses.

**N'ouvrez pas le port 7071 à tout Internet** : gardez-le pour les adresses qui en ont besoin.

## La refermer

```sh
sed -i '/^ADMIN_NETWORKS=/d' /root/fluid-ng.conf
./fluid-ng-installer configure
```

La console de Fluid-NG se ferme elle aussi au réseau pendant quelques minutes, puis elle revient ; il faut s'y reconnecter.

## Ce qui y marche, ou pas

- Nous avons vérifié la connexion et l'état des services. Ses autres pages n'ont pas été essayées une à une.
- Si vous avez choisi d'exiger la double authentification des administrateurs, activez-la d'abord dans le webmail : l'ancienne console ne sait pas le faire.
- Les certificats Let's Encrypt et les modules de Fluid-NG se règlent dans la console de Fluid-NG, pas ici.

## Et le webmail classique ?

Il est toujours là. Sur la page de connexion du webmail, `https://mail.example.org/ng/`, choisissez « La version classique ».

Le détail technique est dans [la référence de l'installeur](../installeur.md#ouvrir-lancienne-console-de-zimbra).
