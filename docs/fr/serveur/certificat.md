# Obtenir le certificat

Après l'installation, le serveur a un certificat qu'il a signé lui-même, et les navigateurs avertissent. La console en obtient un vrai chez Let's Encrypt, gratuitement, et le renouvelle seule.

## 1. D'abord, le port 80

Let's Encrypt vérifie que le nom est à vous en appelant votre serveur sur le **port 80, depuis Internet**. C'est la première cause d'échec, et **la console ne peut pas la voir** : ses contrôles partent du serveur lui-même et peuvent dire « ok » alors qu'un pare-feu bloque devant.

Essayez vous-même, depuis un téléphone **en 4G ou 5G, sans Wi-Fi ni VPN** : ouvrez `http://mail.example.org`, avec votre nom.

- La page passe en `https` et le navigateur avertit : le port 80 est ouvert, continuez.
- La page ne répond pas : ouvrez le port 80 dans le pare-feu placé devant le serveur, puis recommencez.

Laissez-le ouvert ensuite : le renouvellement en a besoin.

## 2. Demander le certificat

Dans la console : « Certificats », puis « Let's Encrypt » sur votre serveur. La page « Domaines » y mène aussi, tant que le certificat est celui que le serveur a signé lui-même.

1. Attendez la fin de « Lecture des certificats… », une vingtaine de secondes, puis « Obtenir un certificat ».
2. Lisez les conditions de Let's Encrypt, puis cochez « J'ai lu ces conditions, et je les accepte pour ce serveur. » Elles ne sont demandées que la première fois.
3. Laissez « Options » fermé : il n'y a rien à y changer pour un premier certificat.
4. « Continuer ». La console redemande votre mot de passe si vous êtes entré depuis plus de cinq minutes, puis contrôle les noms. Cela ne change rien sur le serveur et prend jusqu'à une minute.

## 3. Lire le récapitulatif

La console donne chaque nom, « proposé » ou « écarté ».

- Le nom de votre serveur doit être « proposé », et ses sondes à « ok ».
- « publique : non » : le serveur ne s'est pas joint par son adresse publique. Refaites l'essai au téléphone de l'étape 1. S'il échoue, ouvrez le port 80 avant d'aller plus loin. S'il passe, continuez : derrière un NAT, un serveur ne peut pas toujours s'appeler lui-même.
- `autodiscover` et `autoconfig` sont écartés s'ils ne sont pas dans votre DNS : c'est normal, et cela n'empêche rien.

## 4. Obtenir

En bas du récapitulatif, laissez « Renouvellement automatique », puis « Obtenir ». Passé cinq minutes, la console redemande votre mot de passe.

## 5. Voir que c'est fait

En haut de la page, « Opération en cours » montre les étapes, pendant une minute au plus. Puis la carte « Certificat obtenu » donne les ports qui présentent déjà le nouveau certificat. Si rien ne bouge, rechargez la page.

## 6. Ce qui change, et quand

- **Tout de suite** : le webmail, la console, et les logiciels de messagerie, en lecture comme en envoi.
- **La nuit suivante, entre 3 h et 4 h** : le reste, par un redémarrage d'environ une minute. Pour ne pas attendre : « Redémarrer maintenant ». L'heure se change dans « Fenêtre, redémarrage, rechargement ».

Rouvrez le webmail : le navigateur n'avertit plus. Pour vérifier aussi l'envoi du courrier, en `root` sur le serveur, avec votre nom :

```sh
openssl s_client -connect mail.example.org:25 -starttls smtp </dev/null 2>/dev/null | openssl x509 -noout -issuer -enddate
```

La réponse doit nommer Let's Encrypt et donner une date de fin à venir.

## 7. Ouvrir les profils pour iPhone, iPad et Mac

Le webmail sait donner à chacun un profil qui règle son appareil Apple tout seul, mais seulement avec un certificat reconnu. Il ne le découvre pas de lui-même : une fois le certificat obtenu, tapez en `root` sur le serveur :

```sh
fluid-ng-front-config install
fluid-ng-front-config status
```

La seconde commande dit l'état : elle ne doit plus afficher `no profile`.

## Si cela échoue

- **« Let's Encrypt n'a pas pu joindre ce serveur sur le port 80 »** : reprenez l'étape 1, puis « Refaire les contrôles ». Le certificat en service n'a pas changé.
- **Le nom du serveur est « écarté »** : la raison est écrite dessous. Le plus souvent, le DNS ne mène pas au serveur, ou un enregistrement AAAA mène ailleurs.
- **« Certificat en place… »**, mais un service présente encore l'ancien : « Recharger le proxy et le MTA », sur la même carte. Ne recommencez pas la commande.
- **Plusieurs échecs de suite** : arrêtez-vous et cherchez la cause. Let's Encrypt limite le nombre d'essais. « Essayer d'abord » fait une répétition qui ne compte pas ; elle demande le « Compte d'essai ».

## Un certificat d'une autre autorité

Dans la console : « Certificats », puis « Certificat commercial » sur votre serveur. La console prépare la demande, puis pose le certificat que votre autorité vous rend.
