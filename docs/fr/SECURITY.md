# Signaler une faille de sécurité (Fluid-NG)

*English version: [SECURITY.md](../../SECURITY.md).*

## Comment

Écrivez à **security@fluid-ng.com**. Un seul message suffit ; en français ou en anglais.

Ne publiez rien avant que nous ayons pu corriger : ni ticket public, ni message sur un forum, ni dépôt de code d'exploitation.

Dites-nous, autant que vous le savez :
- ce qui est touché : le composant et sa version (par exemple « zimbra-nginx 1.30.8 », « fluid-ng-front 0.x »), et la version de Fluid-NG ;
- ce qu'un attaquant obtient, et ce qu'il lui faut au départ (accès réseau, un compte, des droits d'administrateur) ;
- comment le reproduire, en quelques lignes. Sans code d'exploitation prêt à servir, si vous pouvez l'éviter.

## Ce que nous faisons

- Nous lisons chaque signalement. Nous ne garantissons pas de délai : nous corrigeons au mieux, selon la gravité, et une faille dans une partie exposée (proxy, authentification, webmail) passe devant tout autre travail.
- Nous vous disons où nous en sommes, et quand le correctif est publié.
- Le journal des livraisons, publié avec les sources, dira les correctifs. Pour une faille d'un autre éditeur, nous la lui signalons d'abord, puis nous publions 15 jours après.

## Ce qui entre ici

Le code que nous écrivons (modules de Fluid-NG, installeur, console), nos constructions et nos paquets, et nos correctifs des sources de Zimbra.

Une faille dans un composant d'un autre éditeur (Zimbra lui-même, nginx, OpenSSL…) : dites-le-nous aussi. Nous la signalons en privé à son éditeur, avec un correctif quand nous en avons un, et nous laissons le temps de corriger.

## Chiffrement

Nous n'annonçons pas de clé de chiffrement pour l'instant. Si vous préférez ne pas envoyer le détail en clair, écrivez d'abord pour le dire : nous conviendrons d'un moyen.

Ce fichier est aussi décrit par [/.well-known/security.txt](https://fluid-ng.com/.well-known/security.txt) (RFC 9116).
