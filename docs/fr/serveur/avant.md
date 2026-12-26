# Avant d'installer

Ce qu'il faut avoir sous la main avant de lancer l'installeur : une machine, un nom, et quelques ports ouverts. L'installation elle-même prend environ 40 minutes.

## La machine

- Un serveur **neuf** sous **Ubuntu 24.04**, 64 bits (amd64), qui ne sert à rien d'autre.
- **8 Go de mémoire** au moins.
- De la place pour les boîtes : 20 Go libres suffisent pour essayer.
- Un accès `root`, et une adresse IP fixe.

Fluid-NG s'installe sur un seul serveur. Une installation de Zimbra répartie sur plusieurs serveurs n'est pas prise en charge.

## Le nom et le DNS

Choisissez le nom complet du serveur, par exemple `mail.example.org`, et le domaine des adresses, par exemple `example.org`. Puis créez ces enregistrements chez l'hébergeur de votre DNS :

| Type | Nom | Valeur |
|---|---|---|
| A | `mail.example.org` | l'adresse IPv4 du serveur |
| AAAA | `mail.example.org` | son adresse IPv6, s'il en a une qui marche |
| MX | `example.org` | `10 mail.example.org` |
| TXT | `example.org` | `v=spf1 mx ~all` |
| TXT | `_dmarc.example.org` | `v=DMARC1; p=none` |

A et AAAA servent à joindre le serveur, MX à recevoir le courrier du domaine. Le premier TXT dit que ce serveur envoie pour le domaine (SPF) ; le second, que le domaine suit la règle DMARC, sans rien faire refuser pour l'instant.

Demandez aussi à l'hébergeur de la machine que l'adresse IP mène au nom `mail.example.org` (enregistrement PTR, ou « reverse DNS »). Sans lui, beaucoup de serveurs refusent votre courrier.

Si le domaine reçoit déjà du courrier ailleurs, ne changez pas encore le MX : faites-le quand le nouveau serveur est prêt.

Depuis votre ordinateur, vérifiez que le nom mène bien au serveur :

```sh
nslookup mail.example.org
```

### Le serveur est derrière une box ou un NAT

Le nom mène alors à l'adresse publique, et le serveur en porte une autre, privée. C'est normal : l'installeur le dit et continue. Redirigez les ports ci-dessous de l'adresse publique vers le serveur ; sans cela, ni le courrier ni le webmail ne l'atteignent.

## Les ports à ouvrir depuis Internet

L'installeur ferme lui-même les ports internes de Zimbra. Mais il ne peut rien contre un pare-feu placé **devant** le serveur, chez votre hébergeur ou dans votre réseau : ouvrez-y ces ports.

| Port | Pour quoi | Nécessaire ? |
|---|---|---|
| 25 | recevoir le courrier | oui |
| 80 | obtenir et renouveler le certificat Let's Encrypt | oui, et il doit le rester |
| 443 | le webmail, les téléphones, l'agenda et les contacts | oui |
| 465 et 587 | envoyer depuis un logiciel de messagerie | oui, si vos utilisateurs en ont un |
| 993 | lire depuis un logiciel de messagerie (IMAP) | oui, si vos utilisateurs en ont un |
| 9071 | la console d'administration | oui, au moins depuis votre poste |

Vers l'extérieur, le serveur doit joindre Internet sur les ports 25, 53, 80 et 443. Certains hébergeurs bloquent le port 25 en sortie tant qu'on ne le demande pas : sans lui, aucun message ne part.

## Ensuite

[Installer Fluid-NG](../installation.md).
