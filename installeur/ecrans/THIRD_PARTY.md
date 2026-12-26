# Composants tiers du programme des écrans

Le programme des écrans (`fluid-ng-installer-screens`) est sous `AGPL-3.0-or-later`. Les modules ci-dessous
gardent leur licence ; toutes (MIT et BSD-3-Clause) permettent leur usage dans un programme sous AGPL-3.0, et
demandent de garder leur mention : leurs textes sont dans `LICENSES-TIERS.txt`, livré avec le binaire.

Le programme est un module Go à part (`go.mod`) : ses dépendances ne se mêlent pas à celles du webmail ni de la
console. Leur code est dans `vendor/` pour construire sans réseau (`GOFLAGS=-mod=vendor`) ; qui ajoute ou monte
une dépendance relance `go mod vendor` et met ce fichier à jour. Les empreintes sont dans `go.sum`.

Toutes les versions ont été publiées plus de 8 jours avant leur ajout (les plus récentes, bubbletea v2.4.1 et ultraviolet, le
2026-12-16, pour un ajout le 2026-12-26) : dates relevées au proxy des modules Go le
2026-12-26. `govulncheck` v1.10.0 ne trouve aucune faille
dans le binaire. Chaque module est à sa version la plus récente de plus de 8 jours ; celles qui l'ont dépassée depuis moins de 8 jours attendent
(go-colorful v1.5.0, x/ansi v0.12.2, go-runewidth v0.0.34, terminfo v1.3.2, bitset v1.30.2). Les quatre premiers modules sont les seuls que le code importe ; les autres sont leurs
dépendances.

| Module | Version | Publiée | Licence |
|---|---|---|---|
| charm.land/bubbles/v2 | v2.2.2 | 2026-11-20 | MIT |
| charm.land/bubbletea/v2 | v2.4.1 | 2026-12-16 | MIT |
| charm.land/huh/v2 | v2.0.3 | 2026-03-10 | MIT |
| charm.land/lipgloss/v2 | v2.1.1 | 2026-11-15 | MIT |
| github.com/atotto/clipboard | v0.1.4 | 2021-02-24 | BSD-3-Clause |
| github.com/bits-and-blooms/bitset | v1.30.0 | 2026-11-19 | BSD-3-Clause |
| github.com/catppuccin/go | v0.3.0 | 2025-01-02 | MIT |
| github.com/charmbracelet/colorprofile | v0.4.3 | 2026-03-09 | MIT |
| github.com/charmbracelet/ultraviolet | v0.0.0-20261216112014-4a8c41abade1 | 2026-12-16 | MIT |
| github.com/charmbracelet/x/ansi | v0.12.1 | 2026-12-15 | MIT |
| github.com/charmbracelet/x/exp/ordered | v0.1.0 | 2024-06-17 | MIT |
| github.com/charmbracelet/x/exp/strings | v0.1.0 | 2026-01-26 | MIT |
| github.com/charmbracelet/x/term | v0.2.2 | 2025-10-31 | MIT |
| github.com/charmbracelet/x/termios | v0.1.1 | 2025-01-31 | MIT |
| github.com/charmbracelet/x/windows | v0.2.2 | 2025-08-06 | MIT |
| github.com/clipperhouse/displaywidth | v0.11.0 | 2026-02-17 | MIT |
| github.com/clipperhouse/uax29/v2 | v2.7.0 | 2026-02-16 | MIT |
| github.com/dustin/go-humanize | v1.1.0 | 2026-09-17 | MIT |
| github.com/lucasb-eyer/go-colorful | v1.4.1 | 2026-08-02 | MIT |
| github.com/mattn/go-runewidth | v0.0.33 | 2026-12-11 | MIT |
| github.com/mitchellh/hashstructure/v2 | v2.0.2 | 2021-05-27 | MIT |
| github.com/muesli/cancelreader | v0.2.2 | 2022-06-22 | MIT |
| github.com/rivo/uniseg | v0.4.8-0.20261110175422-3a370411ca06 | 2026-11-10 | MIT |
| github.com/xo/terminfo | v1.3.1 | 2026-11-04 | MIT |
| golang.org/x/sync | v0.25.0 | 2026-10-15 | BSD-3-Clause |
| golang.org/x/sys | v0.51.0 | 2026-12-02 | BSD-3-Clause |

La bibliothèque standard de Go, compilée dans le binaire, est sous BSD-3-Clause.

## Ce que le programme n'importe pas

Ni `golang.org/x/net` (pas de HTML, pas de réseau), ni `golang.org/x/crypto`, ni `golang.org/x/text`. Le binaire ne
parle à aucun serveur : il lit et écrit des fichiers, et lance l'installeur.
