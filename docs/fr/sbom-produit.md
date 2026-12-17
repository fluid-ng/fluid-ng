# SBOM produit, pour la veille CVE

À chaque GA, `outils/faille/sbom-produit.py` décrit tout ce que la forge livre, composant par composant, chacun avec sa
classe d'exposition. Le résultat va à l'outil de veille des failles, l'outil unique de
détection des failles : il rapproche les composants des sources de failles, trie, et tient une fiche par CVE et par
composant. La correction reste à la forge, en CI, avec les trois portes de [maintenance.md](maintenance.md). Ce SBOM
est le lot L0 de l'étude de la veille : il ferme ses angles morts, les jars, les modules Go, OnlyOffice et les images.

## Ce qu'il contient

| Famille | D'où elle vient |
|---|---|
| `tiers` | les recettes de notre série de Zimbra/packages, lues comme les lit `inventaire.py`, avec leur classe dans `composants.json`. N'y entrent que les recettes dont un paquet est dans la GA (par son `zname`) |
| `zimbra` | Zimbra lui-même, un seul composant, à la version de `zimbra-core`, avec son CPE |
| `jar` | chaque `.jar` de chaque paquet, et ceux qu'un `.jar` ou un `.war` contient (un niveau) |
| `go` | les modules de chaque binaire Go, lus dans le binaire, et la version de Go (`pkg:golang/stdlib`) |
| `amont`, `js` | ce que le SBOM d'un de nos paquets déclare en plus : le projet amont de `fluid-ng-2fa`, htmx dans la console |
| `onlyoffice` | Document Server, tel que le SBOM de `fluid-ng-office-ds` le nomme |
| `image` | les images de conteneur que la construction et les essais nomment par leur empreinte (`image@sha256:…`) |
| `paquet` | chaque `.deb` de la GA, avec son SHA-256 : aucune source de failles ne les connaît, ils portent ce qu'ils livrent |

**L'identification d'un jar**, dans cet ordre :
1. son `META-INF/maven/*/pom.properties` ; un jar qui en porte plusieurs embarque les autres, et chacun est un composant ;
2. sinon, les `ivy.xml` de Zimbra (`--ivy`) : la construction copie un jar sous `<nom>-<rev>.jar`, et l'`ivy.xml`
   donne son organisation ;
3. sinon, la table `jars` de `composants.json`, tenue à la main et relue ;
4. sinon, s'il est de Zimbra (`jars_zimbra`), il est compté avec Zimbra ;
5. sinon, il entre comme `pkg:generic/<nom>@<version>`, est compté « non identifié » et n'est jamais tu.

Un jar que le SBOM de son paquet nomme par son empreinte est le sien : le jar de `fluid-ng-2fa`, l'extension de
`fluid-ng-convert`.

**Les modules Go** sont lus dans le binaire, puis comparés à ce que déclare le SBOM du paquet (`<deb>.sbom.json`
à côté du paquet, ou les composants du paquet dans le `sbom.json` d'`outils/depot/assembler.py`). Un SBOM vide alors
que le binaire porte des modules est signalé, comme tout écart ; le binaire fait foi, et un module seulement déclaré
n'entre pas.

**Le `source.json` de chaque module**, dans l'arbre de la GA (`--arbre`), doit donner la version du paquet livré :
sinon l'arbre n'est pas celui de la GA, et tout s'arrête. Chaque tiers que nomme sa `veille.tiers` doit être dans le
SBOM : celui que le SBOM du paquet tait, comme l'htmx que le webmail embarque, est pris de `source.json` (son purl
dans `tiers_modules` de `composants.json`) et dit dans `controle.json` ; celui que `tiers_modules` ne connaît pas
arrête tout.

**Les classes** sont celles de `composants.json` : `entree`, `sortie`, `local`, `construction`, `donnees`. Un jar ou
un module Go prend la classe du paquet qui le livre. Les paquets qu'aucune recette ne nomme ont leur classe dans la
section `paquets` (nos modules, les paquets de l'archive Zimbra, les méta-paquets, et les paquets vides de transition, qui gardent
l'ancien nom d'un module le temps du renommage). Un paquet de transition entre dans le SBOM comme paquet ; il est listé
à part dans `controle.json` (`paquets_de_transition`) et n'est jamais lu comme un module. S'il porte un jar, un war ou un
binaire Go, tout s'arrête. Une famille que la table ne définit pas arrête tout aussi. Ce que le SBOM d'un paquet
déclare comme exclu (`scope: excluded`, pour la seule construction) prend `construction`. Un paquet inconnu, ou un
composant sans classe, arrête tout, et rien n'est écrit.

## Ce qu'il ne contient pas, et ses limites

- **Les paquets Ubuntu installés** (base du système, dépendances d'exécution) ne sont pas dans ce SBOM :
  l'inventaire par hôte de veille-cve les couvre, par dpkg. C'est dit en tête du SBOM (`fluid-ng:exclus`) et dans
  `produit.json` (`exclus`).
- **OnlyOffice Document Server est un composant opaque** : ses dépendances internes ne sont pas inventoriées, et
  on le suit par les avis de l'éditeur. C'est dit dans `produit.json` (`limites`). Si veille-cve en a besoin, on
  déballera son paquet.
- **Les jars corrigés par Zimbra** gardent la version que leur donne la construction (`1.5.8z4`, `2.9.1-patch-01`,
  `2.4.2-zimbra`). Une base de failles qui ne connaît pas ce suffixe peut répondre « indéterminé » ; c'est le statut
  juste, puisque le correctif de Zimbra peut couvrir la faille, ou non.
- **Les images** sont nommées, pas analysées : veille-cve ne lit pas leur contenu.

## Les fichiers

`--sortie` reçoit, de façon reproductible (la date est `--date`, le numéro de série est tiré du contenu) :

- `composants.cdx.json` : CycloneDX 1.6. La classe est la propriété `veille-cve:exposition` de chaque composant, la
  convention de veille-cve ; nos propriétés sont préfixées `fluid-ng:` (famille, paquets, séries, identification),
  et nos paquets sont `pkg:deb/fluid-ng/<nom>@<version>?arch=…&distro=…` ;
- `produit.json` : l'inventaire de type `produit` de veille-cve (schéma 1), avec exactement les mêmes purl.
  `version` est le numéro de la GA, `collecte` sa date. Les champs facultatifs (`cpe`, `famille`, `paquets`,
  `series`, `sha256`) servent au rapprochement, en particulier le CPE des `pkg:generic` ;
- `SHA256SUMS` des deux ;
- `controle.json` : les comptes par classe et par famille, les jars non identifiés, le contrôle des SBOM des
  paquets, et les recettes de `composants.json` absentes du SBOM, chacune avec sa raison (`hors_ga`), ou
  « AUCUNE : à expliquer ».

## Les noms, et ceux des GA jusqu'à la 151

Le produit est `fluid-ng` (`--produit`), nos propriétés sont préfixées `fluid-ng:`, nos paquets sont
`pkg:deb/fluid-ng/…`. Les SBOM des GA jusqu'à la 151 comprise portent les anciens noms : le produit `zcs-ng`
(publié dans `<répertoire>/zcs-ng/<version>/`, ses fiches `CVE-…|zcs-ng/<purl>`), les propriétés `zcsng:*`, les
paquets `pkg:deb/zcs-ng/…`. Les deux autres SBOM de la forge aussi : le `sbom.json` du dépôt
(`outils/depot/assembler.py` : `zcs-ng-depot-<série>`, `zcs-ng:origine`, `pkg:deb/zcs-ng/…`) et l'inventaire des
tiers (`outils/faille/inventaire.py` : `zcs-ng-tiers`, `zcsng:recette`, `zcsng:exposition`). À partir de la GA
suivante, ils disent `fluid-ng-depot-<série>`, `fluid-ng:origine`, `fluid-ng-tiers`, `fluid-ng:recette` et
`fluid-ng:exposition`.

Un lecteur de ces SBOM lit les deux : `zcs-ng` et `fluid-ng` sont un seul produit, dont les versions se suivent,
et `pkg:deb/zcs-ng/<p>@<v>` et `pkg:deb/fluid-ng/<p>@<v>` nomment le même paquet. Sinon, le premier SBOM sous les
noms neufs ne clorait ni ne suivrait les fiches ouvertes sous l'ancien produit. Le 2026-12-21, aucun lecteur ne
dépendait des anciens noms : veille-cve (main à `2a9aadc`) ne lisait ni `pkg:deb/zcs-ng` ni les propriétés
`zcsng:`.

L'outil n'écrit que les noms neufs, et ne refait pas le SBOM d'une GA jusqu'à la 151 : `--produit zcs-ng` mêlerait
l'ancien produit aux propriétés et aux purl neufs. Les SBOM de ces GA restent tels qu'ils ont été publiés.

## La publication

À chaque GA, après l'assemblage et ses contrôles (étape 7 de la première publication, dans
[fabrication.md](fabrication.md)), et à chaque changement de `composants.json` : on rejoue l'outil sur les mêmes
entrées, et la même version est republiée. `--publier <répertoire>` écrit dans
`<répertoire>/<produit>/<version>/`, que veille-cve lit, par un répertoire temporaire renommé à la fin. Pour
veille-cve, la version la plus haute fait foi, et `produit.json` fait foi sur le CycloneDX : un écart de purl entre
les deux lève chez lui l'alerte « SBOM incohérent ».

## Avec la CI de correction

Dans les deux sens, selon le §12 de la spécification de veille-cve :

- **veille-cve vers la CI** : un événement par fiche, à chaque transition ou aggravation, par fichier ou par
  webhook signé (`X-Veille-Signature`). La fiche est `CVE-…|fluid-ng/<purl>` : le purl, parce qu'un même nom revient
  d'une famille à l'autre. `cible.version_produit` dit la GA ;
- **la CI vers veille-cve** : son état, rattaché à la fiche : `EN_CONTRE_MESURE`, `EN_CORRECTION`, `EN_ESSAI`
  (verdict `ok` ou `ko`), `PRET_A_SIGNER` (la troisième porte : la signature humaine), `LIVREE` (avec la
  `version_produit` qui porte le correctif). C'est la machine d'états du §3.1 de l'étude.

La CI ne clôt jamais une fiche : seul le SBOM de la GA suivante la clôt, quand le composant y est à la version
corrigée, ou n'y figure plus.

## Lancer

```sh
python3 -I outils/faille/sbom-produit.py --version <n> --date <date de la GA> --recettes <ses recettes> \
    --serie jammy=<assemblage jammy> --serie noble=<assemblage noble> \
    --ivy <dépôts de Zimbra de la construction> --sortie <répertoire> [--publier <répertoire de veille-cve>]
```

Hors ligne, en lecture seule, bibliothèque standard. Les paquets en zstd passent par `dpkg-deb`, par le
`compression.zstd` de Python 3.14, ou par `zstd`.

## Essais

`outils/faille/essais/sbom-produit.py <répertoire vide>` joue l'outil sur des paquets factices : une recette, un
paquet de l'archive Zimbra porteur de jars de chaque sorte (`pom.properties` dont un embarqué, `ivy.xml`, table, un
jar de Zimbra, un jar inconnu, un `.war`), un module avec un binaire Go et son propre SBOM, une image nommée par
empreinte, deux arbres fautifs, un module refait depuis un `.deb` amont, et les noms du contrat. 29 points, conformes
sous Python 3.12.3 (zstd par la commande `zstd`) le 2026-12-21 ; les 21
premiers l'étaient aussi sous Python 3.15, le 2026-11-19. Contre l'outil d'avant ces quatre derniers, S7 et S18 à S21 échouent ; contre l'outil de la GA 150a, d'avant la famille des paquets de transition, S22 à S24 échouent (21 passent, 3 échouent) ;
contre l'outil de la GA 151, d'avant les noms de la GA suivante, S4, S13, S16 et S29 échouent (25 passent,
4 échouent) ; chacun des mutants relevés en
relecture (la série du contrôle de `source.json`, le libellé du jar ombré, la borne de l'en-tête, l'encadrement du
modinfo, la version qui doit être de Go, la longueur du modinfo, l'erreur d'un varint qui sort du binaire) en fait
échouer au moins un :

| Point | Ce qui doit être vrai |
|---|---|
| S1, S2 | l'outil écrit ses quatre fichiers ; CycloneDX 1.6 et `produit.json` portent les mêmes purl, la classe dans `veille-cve:exposition` |
| S3 | la recette livrée, avec sa classe, son CPE, son paquet et les deux séries |
| S4, S5 | chaque jar par la bonne voie (dont un jar ombré qu'aucun de ses `pom.properties` ne nomme, qui prend le premier et le dit), avec la classe du paquet qui le livre |
| S6 | le jar de Zimbra compté avec Zimbra, le jar inconnu compté « non identifié » |
| S7, S8 | les modules Go lus dans le binaire ; l'écart avec le SBOM du paquet dit, et le module déclaré seul pas pris |
| S19 | la vraie section de buildinfo, après trois faux magiques (hors frontière ; sur la frontière mais mal encadré ; bien encadré mais d'une version qui n'est pas de Go) ; un binaire qui finit avant ses drapeaux, dans un modinfo ou dans un varint n'en donne aucune |
| S9 | ce que le SBOM du paquet déclare en plus : htmx en `js`, OnlyOffice opaque dans `limites`, l'image exclue en `construction` |
| S10, S11 | Zimbra à la version de `zimbra-core` avec son CPE ; l'image de l'arbre en `construction` |
| S12 | les recettes de `composants.json` absentes : de la série, ou non livrées, avec leur raison |
| S13, S14 | les exclus dits en tête ; `SHA256SUMS` juste |
| S15 | deux passes, mêmes octets |
| S16 | `--publier` deux fois : `produits/fluid-ng/106/` et ses trois fichiers, sans reste |
| S17 | un paquet inconnu arrête tout, et rien n'est écrit |
| S18 | un tiers de `source.json` que le SBOM du paquet tait est pris de `source.json`, et dit pour la seule série où il manque |
| S20, S21 | un `source.json` d'une autre version que le paquet, ou un tiers que `tiers_modules` ne connaît pas, arrête tout |
| S22 | un paquet de transition est dans le SBOM comme paquet, à sa classe, listé à part dans `controle.json`, ni inconnu ni lu comme un module |
| S23 | un paquet de transition qui porte un jar arrête tout, et rien n'est écrit |
| S24 | une famille que la table ne définit pas arrête tout, et rien n'est écrit |
| S25 | un paquet de transition qui porte un binaire Go arrête tout, et rien n'est écrit |
| S26 | un module refait depuis le `.deb` amont que déclare le SBOM d'un autre paquet est lié à ce composant, dans les deux séries, et c'est dit dans `controle.json` |
| S27, S28 | une empreinte amont qu'aucun SBOM de paquet ne déclare, ou un `amont.json` d'une autre version que le paquet livré, arrête tout, et rien n'est écrit |
| S29 | les noms du contrat : le produit `fluid-ng` et son bom-ref, chaque propriété en `veille-cve:` ou `fluid-ng:`, nos paquets en `pkg:deb/fluid-ng/`, et `fluid-ng-tiers` pour le SBOM d'`inventaire.py` |

**Banc, sur une répétition locale de la publication de la GA 106 (2026-11-16)**, qui n'est pas la GA : son
assemblage n'en porte qu'une partie (125 paquets par série), et cinq de nos modules y sont des paquets factices. Il
sert à mesurer l'outil sur de vrais paquets, avec l'arbre de la GA (`57ba542`) : 565 composants, dont 229 jars
distincts. Par série, 348 fichiers jar : 214 par leur `pom.properties` (dont 5, ombrés, au premier de plusieurs ; ils
en embarquent 43 autres), 97 par les `ivy.xml` de Zimbra, 8 par la table, 25 de Zimbra, et 4 non identifiés
(`ant-tar-patched.jar`, `json.jar`, et `sizeof-agent.jar` dans deux paquets). Les modules Go du webmail et d'EAS
sont conformes à leur SBOM ; l'htmx du webmail, que son SBOM tait, vient de son `source.json`. Deux passes, mêmes
octets.
