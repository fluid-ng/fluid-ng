# zcs-ng

Paquets Zimbra que nous reprenons à notre compte quand [zcsplus](https://packages.zcsplus.com/)
tarde à corriger une faille ou un défaut. Ce n'est pas un fork de zcsplus : leurs sources de
paquetage ne sont pas publiques. Chaque paquet est reconstruit à partir des artefacts officiels de
l'éditeur concerné, plus la glue Zimbra nécessaire.

## Où trouver quoi

- **[CHANGELOG.md](CHANGELOG.md)** — ce qui change à chaque version construite (GA), du plus récent au
  plus ancien : fonctions, corrections, versions des composants tiers et des modules, et où la version
  tourne.
- **[docs/](docs/)** — la conception et le détail : fabrication, installeur, maintenance, et un
  document par composant et par module (MariaDB, nginx, OpenLDAP, console, webmail, ActiveSync,
  correcteur, OnlyOffice…).

Les études et les décisions internes (analyses, essais, choix en cours) vivent dans un dépôt privé à
part, pas ici.

## Principes

- **Surcouche, pas remplaçant.** On ne prend que les paquets à reprendre ; tout le reste continue
  de venir du dépôt zcsplus. Un paquet zcs-ng porte le même nom que celui de zcsplus et doit être
  épinglé côté apt (`apt-mark hold`), faute de quoi une reconstruction zcsplus de même version
  amont passerait devant.
- **Artefacts de l'éditeur intacts.** Les fichiers amont sont repris octet pour octet, après
  vérification de l'empreinte SHA-256 consignée dans `amont.json`. Le rapport de construction
  donne l'empreinte des binaires livrés, qu'on compare à celle de l'amont.
- **Adaptations vérifiées.** Un script amont qu'on adapte à la main est épinglé par son empreinte.
  Si l'éditeur le modifie, la construction s'arrête au lieu de livrer une adaptation périmée.
- **Construction sans dpkg.** Python ≥ 3.14 suffit (bibliothèque standard seulement), sur le Mac
  comme en CI.
- **Le déploiement n'est pas ici.** zcs-ng construit les paquets ; leur installation, épinglage
  compris, relève de l'outillage de chaque parc.

## Paquets

| Paquet | Amont | Pourquoi | Documentation |
|---|---|---|---|
| `zimbra-onlyoffice` | ONLYOFFICE Document Server 10.0.0-169 | CVE-2026-110385 et CVE-2026-110652, corrigées en 10.0.0 ; zcsplus en est resté à 9.4.0 | [docs/zimbra-onlyoffice.md](docs/zimbra-onlyoffice.md) |
| `zcs-ng-admin` | zcs-ng-front (`cmd/admin`), à son commit | console d'administration refondue, administration déléguée de la FOSS, journal d'audit en ajout seul | [docs/zcs-ng-admin.md](docs/zcs-ng-admin.md) |
| `zcs-ng-spell` | zcs-ng-front (`cmd/zcs-ng-spell`), à son commit | correcteur de Classic sans httpd ni PHP : `aspell.php` remplacé, sur 127.0.0.1:7780 seulement | [docs/zcs-ng-spell.md](docs/zcs-ng-spell.md) |
| `zcs-ng-eas` | zcs-ng-front (`cmd/eas`), à son commit | Exchange ActiveSync pour notre FOSS, qui n'en a pas | [docs/zcs-ng-eas.md](docs/zcs-ng-eas.md) |
| `zcs-ng-front` | zcs-ng-front (`cmd/front`), à son commit | le webmail sous `/ng/`, derrière le nginx de Zimbra, par un socket Unix ; le service ne joint que Zimbra | [docs/zcs-ng-front.md](docs/zcs-ng-front.md) |
| `zcs-ng-gateway` | zcs-ng-front (`cmd/zcs-ng-gateway`), à son commit | la passerelle MCP sous `/mcp`, en lecture seule : un client MCP cherche et lit le courrier d'une seule boîte, avec le jeton d'une autorisation ; porte fermée tant que l'administrateur ne l'ouvre pas | [docs/installeur.md](docs/installeur.md), « zcs-ng-gateway, la passerelle MCP » |

## Version FOSS reconstruite

Objectif : une Zimbra 10.1 FOSS construite depuis les sources publiques, sans composant Network.
Premier jalon, reconstituer la 10.1.21, dont toutes les sources ne sont pas encore taguées :
[docs/foss-10.1.21.md](docs/foss-10.1.21.md) (ce qui est publié, ce qui manque, les commits à
reprendre et la méthode pour les retrouver).

## Construire

```sh
# paquet officiel, à vérifier contre amont.json
curl -L -o onlyoffice-documentserver_amd64.deb \
  https://github.com/ONLYOFFICE/DocumentServer/releases/download/v10.0.0/onlyoffice-documentserver_amd64.deb
python3 -I paquets/zimbra-onlyoffice/construire.py onlyoffice-documentserver_amd64.deb construction/
```

Le script refuse un paquet dont l'empreinte diffère d'`amont.json`. Il produit le `.deb` et un
rapport JSON (empreintes, fichiers repris et écartés) dans le répertoire de sortie.

## Licence

Ce qui est écrit pour zcs-ng (installeur, outils, essais, paquets de nos modules, documentation) est sous
**AGPL-3.0-or-later** : voir [LICENSE](LICENSE). Une version modifiée servie à distance doit offrir son code source à
ceux qui l'utilisent (article 13).

Les patchs de `sources/` modifient le code de Zimbra, publié sous la GNU General Public License, version 2 seulement :
ils restent sous **GPL-2.0-only**, comme le code qu'ils modifient. Les paquets tiers gardent la licence de leur amont.

## Source of the Zimbra packages, on request for three years

The complete corresponding source of the Zimbra packages in this repository, including two patches not yet published (`zm-mailbox` 0086
and 0087), is given, in machine-readable form, to anyone who asks, for at least three years from the date of these packages and for no
more than the cost of providing it: write to security@fluid-ng.com. The source of those two patches is also published in this repository
from 29 December 2026.
