# Migrer depuis Zimbra 8.8

`fluid-ng-transfer` déménage un serveur Zimbra 8.8 vers un serveur Fluid-NG neuf : les domaines, les comptes avec leurs mots de passe, les listes, puis le courrier. L'ancien reste en service pendant la copie ; la coupure ne dure que le temps de la dernière passe et de la bascule.

## 1. Ce qui est déménagé

| Déménagé | Pas déménagé |
|---|---|
| domaines, comptes, mots de passe, alias, listes | réglages globaux, zimlets |
| courrier, contacts, agendas, dossiers et étiquettes | certificats, DNS, pare-feu, relais |

> Si vous posez un certificat sur le serveur neuf, il doit aussi porter le nom de ce serveur, sinon ses services ne démarrent plus. Pour revenir à un certificat d'origine, en `zimbra` : `zmcertmgr createcrt -new -days 365 && zmcertmgr deploycrt self && zmcontrol restart`

- **Versions de départ** : Zimbra 8.8.7, 8.8.12 ou 8.8.15, correctifs compris. Une autre version est refusée, avec la raison.
- **Arrivée** : un serveur Fluid-NG [installé à neuf](../installation.md), GA 158 ou plus, sans rien d'utile dessus.
- **Durée** : elle dépend surtout de la taille des boîtes pour la première copie, faite en service, et de leur nombre pour la coupure. Sur nos essais à dix petites boîtes, les usagers sont coupés moins de quatre minutes ; comptez bien plus sur un vrai serveur.
- **Retour** : possible, avant comme après l'ouverture du nouveau serveur. Après l'ouverture, ce qui a été fait sur le neuf est perdu, et les logiciels de courrier en IMAP se resynchronisent.
- **Téléphones en ActiveSync** : pas encore essayés avec un vrai appareil.

> **Après la bascule, ne redémarrez pas l'ancien serveur** : il relancerait ses boîtes, donc ses envois différés et ses relèves externes, et le courrier partirait ou arriverait en double. S'il a redémarré, débranchez-le du réseau, ou arrêtez aussitôt ses boîtes : `su - zimbra -c 'zmmailboxdctl stop'`

## 2. Télécharger et vérifier

Sur le **nouveau** serveur, en `root`. Il porte déjà la clé qui signe nos paquets :

```sh
cd /root && V=1.0.0
wget https://apt.eyona.com/archives/fluid-ng-transfer-$V.tar.gz https://apt.eyona.com/archives/fluid-ng-transfer-$V.tar.gz.asc &&
gpg --dearmor < /etc/apt/keyrings/fluid-ng-apt.asc > /root/fluid-ng-apt.gpg &&
gpgv --keyring /root/fluid-ng-apt.gpg fluid-ng-transfer-$V.tar.gz.asc fluid-ng-transfer-$V.tar.gz &&
tar -xzf fluid-ng-transfer-$V.tar.gz && (cd fluid-ng-transfer-$V && sha256sum -c SHA256SUMS)
```

Il faut lire `Good signature`, puis `OK` sur chaque ligne. Sinon, arrêtez-vous.

## 3. Suivre le pas à pas

L'archive contient le pas à pas complet, `step-by-step.fr.md`, avec chaque commande, ce qu'on doit voir et comment revenir en arrière. Dans l'ordre :

> **Après la bascule, ne redémarrez pas l'ancien serveur** : il relancerait ses boîtes, donc ses envois différés et ses relèves externes, et le courrier partirait ou arriverait en double. S'il a redémarré, débranchez-le du réseau, ou arrêtez aussitôt ses boîtes : `su - zimbra -c 'zmmailboxdctl stop'`

1. un accès SSH de l'ancien vers le neuf, fait pour ce seul déménagement ;
2. le **contrôle préalable**, qui ne change rien au courrier : ce qui fait obstacle, et ce que ça prendrait ;
3. la préparation du neuf, puis la copie de l'annuaire, tous les comptes fermés ;
4. la copie du courrier, rejouée autant de fois qu'on veut ;
5. la bascule, ou le retour ;
6. le nettoyage.

Prenez un instantané des serveurs aux pas qui le demandent, et jouez d'abord tout le déménagement sur une copie.

## 4. Avec un agent

L'archive contient aussi une compétence pour un agent de code, dans `skills/fluid-ng-transfer`. L'agent lit le pas à pas, lance le contrôle, explique le rapport, et demande un oui avant chaque geste qui change un serveur ou coupe le service.
