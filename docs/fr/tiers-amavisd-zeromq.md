# Tiers : amavisd 2.15.0 et zeromq 4.3.5

Branche locale `tiers-amavisd-zeromq` de Fluid-NG, base **fabrication b4912eb**. Deux tiers en retard remis à jour
pour boucher les failles et ne livrer que des composants à jour. Rien de poussé ; inclusion : décision à prendre.
Patchs packages **0070-0072** (mariadb-114 : 0062-0065 ; nginx-130 : 0066-0069). Arbre packages
**19c568e3 → e0adf3fc** (reconstruction 0001-0061 + 0070-0072 vérifiée deux fois, dont une indépendante).
Fusionnée dans fabrication après l'essai sur VM, noble et jammy (amavis sain, GTUBE, EICAR, amavis-mc sur son
socket ZMQ, avant et après) : avec les patchs nginx 0066-0069, l'arbre packages passe de 35982c1a à **87664386**,
recalculé comme `preparer-sources.sh` applique les patchs.

## amavisd — 2.13.0 → 2.15.0 (patch 0070)

- Défaut **CVE-2024-28054** : conflit de frontières MIME (plusieurs `boundary`) → contrôle erroné des fichiers
  bannis/malwares. Corrigé en 2.13.1 (upstream : `MIME::Entity->ambiguous_content`), présent en 2.15.0.
- **MIME-tools 5.522** (perl-versions.def) ≥ **5.514** (apparition d'`ambiguous_content`) → le correctif est
  **effectif**, aucune borne de Depends ajoutée.
- `versions.def` AMAVISD_VERSION → 2.15.0. Les 7 patchs quilt Zimbra : 6 s'appliquent nets ; **`amavisd.patch`
  réancré** sur 2.15.0 (le seul hunk en échec était le commentaire du `warn "I know what I'm doing"`, ré-indenté
  de 2 à 4 espaces en 2.15.0). La pile des 7 s'applique nette sur 2.15.0 vierge.
- Consommateur : zimbra-amavisd (amavis-mc, collecteur ZMQ, voyage dans ce paquet). Itération inchangée (8.7b2),
  la version monte. GPL-2.0 inchangée.

## zeromq — 4.1.7 → 4.3.5 (patch 0071)

- Défaut **CVE-2020-15166** : DoS par client non authentifié (corrigé 4.3.3, 4.3.5 le couvre).
- `versions.def` ZMQ_VERSION → 4.3.5 ; Makefile `purl` : dépôt **zeromq4-1 → libzmq** (la 4.3 n'est plus dans le
  dépôt de branche 4.1) ; `debian/rules` : **`--with-relaxed` retiré** (n'existe pas dans le configure 4.3.5,
  c'était un drapeau non reconnu, no-op) et **`--with-libsodium=OZC` → `--with-libsodium`** (en 4.3.x ce drapeau est booléen, `default=no` : la forme `=OZC` laissait CURVE désactivé — donc ni `curve_keygen` ni `bin/`, la recette tombait à `dh_install` — et perdait libsodium ; `--with-libsodium` via pkg-config restaure CURVE + curve_keygen + libsodium, parité 4.1). soname **libzmq.so.5 inchangé**.
- **LICENCE : zeromq passe en MPL-2.0** à partir de la 4.3.5 (était LGPLv3 + exception de liaison statique).
  MPL-2.0 est un copyleft par fichier, non viral — compatible avec notre distribution. **À reporter sur la page
  des licences** (en attente d'une décision sur la publication).

## perl-zmq-libzmq3 — reconstruit (patch 0072)

Consommateur XS de libzmq (ZMQ::LibZMQ3). soname inchangé → ABI-compatible, mais reconstruit contre les en-têtes
4.3.5 pour des shlibs/Depends propres (règle « une GA monte tous nos paquets »). Version 1.19 inchangée →
**itération 8.7b2 → 8.7b3** ; Build-Depends `zimbra-zeromq-dev (>= 4.3.5-1zimbra8.7b2ZAPPEND)`.
`perl-zmq-constants` est du Perl pur → non reconstruit.

## Épinglage des sources (outils/miroir/fichiers.json)

- **amavis-v2.15.0.tar.bz2**, sha256 `8448a24b…6626`. Archive auto-générée par GitLab (non signée, pas de release
  stable amont — pas d'étiquette signée trouvée) → épinglée par sha256, provenance en clair ; on vendore le tar
  exact dans le miroir, donc l'instabilité au bit près de l'archive auto-générée ne touche pas la construction. **Seconde source** : l'étiquette v2.15.0 = commit **5cd43bdf** (API GitLab), dont un `git archive` recoupe l'arbre extrait à 0 différence ; taille du tar 906010 o.
- **zeromq-4.3.5.tar.gz**, sha256 `6653ef59…fb43`. Dist autotools de la release GitHub (2 530 237 o). **Recoupée**
  avec l'orig Ubuntu noble `zeromq3_4.3.5.orig.tar.gz` (sha256 `6c972d1e…`, 875 547 o, via la chaîne signée
  InRelease→Sources→.dsc) : l'orig Ubuntu est le **git-archive** (source seule, sans `configure`), donc d'octets
  différents — mais `diff -rq` montre **zéro fichier commun divergent** ; seuls diffèrent les fichiers autotools
  générés (présents côté release) et les fichiers de dépôt/CI (présents côté git-archive). La source est donc la
  même que l'orig vérifiable d'Ubuntu, plus les artefacts de `make dist`. L'épingle 6653ef59 est sûre.

## Construction

`passe-az.sh` (modèle passe-mdb-114-v2) : reconstruit recettes-az à e0adf3fc, `chaine.py --seulement
thirdparty/zeromq,thirdparty/perl-zmq-libzmq3,thirdparty/amavisd` par suite (build-order : zeromq avant
perl-zmq-libzmq3 avant amavisd), `df /srv/travail` avant/après, sorties = version + NEEDED libzmq.so.5 + Depends.
La passe se lance après la GA 94 et l'étape 3. Déploiement : décision à prendre.
