# Signaler une faille de sécurité (Fluid-NG)

*English version below.*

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

---

# Reporting a security flaw (Fluid-NG)

## How

Write to **security@fluid-ng.com**. One message is enough; in English or French.

Please do not publish anything before we have been able to fix it: no public ticket, no forum post, no exploit code.

Tell us, as far as you know:
- what is affected: the component and its version (for example “zimbra-nginx 1.30.8”, “fluid-ng-front 0.x”), and the Fluid-NG version;
- what an attacker gets, and what they need to start with (network access, an account, administrator rights);
- how to reproduce it, in a few lines. Without ready-to-use exploit code, if you can avoid it.

## What we do

- We read every report. We guarantee no deadline: we fix as well as we can, according to severity, and a flaw in an exposed part (proxy, authentication, webmail) goes ahead of any other work.
- We tell you where we stand, and when the fix is released.
- The changelog, published with the sources, will state the fixes. For a flaw in another vendor's component, we report it to that vendor first, then publish 15 days later.

## What is in scope

The code we write (Fluid-NG modules, installer, console), our builds and packages, and our patches to Zimbra's sources.

A flaw in another vendor's component (Zimbra itself, nginx, OpenSSL…): tell us as well. We report it privately to its vendor, with a fix when we have one, and leave time to fix it.

## Encryption

We do not advertise an encryption key for now. If you prefer not to send the details in the clear, write first to say so: we will agree on a way.

This file is also described by [/.well-known/security.txt](https://fluid-ng.com/.well-known/security.txt) (RFC 9116).
