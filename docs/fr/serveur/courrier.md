# Après l'installation : que votre courrier soit bien reçu

Un message peut partir sans erreur et finir dans les indésirables. Les grands fournisseurs regardent quatre choses : la signature (DKIM), qui a le droit d'envoyer (SPF), la règle du domaine (DMARC) et le nom inverse de l'adresse. Rien de cela ne se fait tout seul à l'installation.

Remplacez partout `example.org` par votre domaine, `mail.example.org` par le nom du serveur et `203.0.113.10` par son adresse publique. Les commandes `nslookup` se tapent depuis votre ordinateur. Un changement de DNS met de quelques minutes à quelques heures à se voir.

## 1. Signer le courrier (DKIM)

En `root` sur le serveur, créez la clé du domaine :

```sh
su - zimbra -c '/opt/zimbra/libexec/zmdkimkeyutil -a -d example.org'
```

La commande affiche un enregistrement TXT. Recopiez-le chez l'hébergeur de votre DNS :

- le **nom**, qui finit par `._domainkey` ;
- la **valeur**, qui commence par `v=DKIM1`. Elle est coupée en plusieurs morceaux entre guillemets : collez-les bout à bout, sans les guillemets ni les parenthèses.

Le serveur signe dans les minutes qui suivent, sans redémarrage. Pour revoir l'enregistrement plus tard, sans créer une autre clé :

```sh
su - zimbra -c 'zmprov gd example.org DKIMPublicKey'
```

Vérifiez ce qui est publié ; à la place de `SELECTOR`, mettez ce qui précède `._domainkey` dans le nom :

```sh
nslookup -type=txt SELECTOR._domainkey.example.org
```

À lire : la même valeur, `v=DKIM1` au début. `NXDOMAIN`, ou « Non-existent domain » sous Windows : l'enregistrement n'est pas publié, ou pas encore. Chaque domaine de messagerie a sa propre clé.

## 2. Dire qui envoie pour le domaine (SPF)

```sh
nslookup -type=txt example.org
```

À lire : une ligne `v=spf1 mx ~all`, et **une seule** qui commence par `v=spf1`. Elle autorise le serveur désigné par le MX. Si un autre service envoie aussi pour votre domaine, une lettre d'information par exemple, ajoutez dans cette même ligne ce qu'il vous demande.

## 3. Publier la règle du domaine (DMARC)

```sh
nslookup -type=txt _dmarc.example.org
```

À lire : `v=DMARC1; p=none`. Commencez ainsi : rien n'est refusé. Quand tous vos envois passent depuis quelques semaines, `p=quarantine` demande de mettre en indésirables ce qui se fait passer pour vous.

## 4. Donner son nom à l'adresse (nom inverse)

```sh
nslookup 203.0.113.10
```

À lire : `mail.example.org`, le nom exact du serveur. Un autre nom, ou aucun ? Cela se règle chez l'hébergeur **du serveur**, qui possède l'adresse, et non dans votre DNS : cherchez « reverse DNS » ou « PTR » dans son interface, ou demandez-le-lui.

## 5. Envoyer un message d'essai

Depuis le webmail, écrivez à une adresse que vous avez chez un grand fournisseur. Là-bas, ouvrez le message et affichez son original : dans Gmail, le menu du message, « Afficher l'original ». Cherchez l'en-tête `Authentication-Results` :

| À lire | Sinon |
|---|---|
| `dkim=pass` | `none` : le message n'est pas signé, reprenez l'étape 1. `fail` : la valeur publiée n'est pas celle de la clé |
| `spf=pass` | l'étape 2, ou le serveur envoie par une autre adresse que celle du MX |
| `dmarc=pass` | l'étape 3 ; il lui faut `dkim` ou `spf` à `pass`, pour votre domaine |

Tous les serveurs n'écrivent pas cet en-tête, et la forme varie. À sa place, vous pouvez trouver `Received-SPF: pass`, et dans les lignes de l'antispam des mots comme `DMARC_PASS`, ou `RDNS_NONE` : pas de nom inverse. Si rien n'y parle de DKIM, essayez aussi chez un autre fournisseur.

Parmi les lignes `Received`, celle qui porte l'adresse de votre serveur dit aussi sous quel nom il a été vu : ce doit être `mail.example.org`. `unknown` à la place du nom, ou un autre nom entre les parenthèses : reprenez l'étape 4.

Tout est à `pass` et le message est quand même en indésirables ? Une adresse neuve n'a pas encore de réputation : marquez-le comme légitime, et commencez par de petits envois.
