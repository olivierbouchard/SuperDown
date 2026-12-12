#!/bin/zsh
# Captures du README, SUR LE SECOND MAC (`SANS_COMPILER=1 outils/distant.sh captures` après outils/compiler.sh) :
# un Space de démonstration « Notes » (pages fictives, en anglais), fenêtre de 1200 × 760 pt, apparence forcée par le
# réglage de l'app (jamais celle du système). Les images arrivent dans build.noindex/banc/captures/ ; les recopier
# dans docs/images/ après les avoir regardées, par outils/captures-readme.sh (qui retire leurs métadonnées).
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/captures
rm -rf $sortie; mkdir -p $sortie
composer=$ici/composer
sp=$ici/travail/Notes
rm -rf $sp; mkdir -p $sp

print -rn -- '# Welcome to SuperDown

Write in **bold**, *italic* or `inline code`, and add a [link](https://example.com). The symbols that make them stay out of sight, so the page reads like a finished document.

- [x] Open a folder as a Space
- [x] Pin your favourite pages
- [ ] Share a page with a teammate

| Page | Words | Status |
| --- | --- | --- |
| Welcome | 120 | Done |
| Roadmap | 340 | Draft |
| Reading list | 85 | Draft |

```swift
func greet(_ name: String) -> String {
    "Hello, \(name)!"
}
```

> Every page is a plain Markdown file, so nothing is ever locked in.' > $sp/Welcome.md

print -rn -- '# Project plan

> [!NOTE]
> The beta goes to a small group first, then to everyone.

> [!TIP]
> Type `/` on an empty line to pick any kind of block.

> [!WARNING]
> Freeze the interface text two weeks before the release.

## Milestones

1. Design review
2. Private beta
3. Public release

The numbers behind the plan:

<details open>
<summary>Budget</summary>

The yearly cost is $c = 12 \times m$, where $m$ is the monthly fee.

$$
\text{growth} = \frac{\text{users}_{\text{new}} - \text{users}_{\text{old}}}{\text{users}_{\text{old}}}
$$

</details>

The launch date depends on the beta feedback.[^1]

[^1]: Collected in the Meeting notes page.' > $sp/'Project plan.md'

print -rn -- 'flowchart LR
    A[Draft] --> B{Review}
    B -- Changes --> A
    B -- Approved --> C[Beta]
    C --> D[Release]
    D --> E((Users))' > $sp/'Release flow.mmd'

print -rn -- '# Roadmap

Ideas for the next version.

' > $sp/Roadmap.md
print -rn -- '# Meeting notes

## Monday

- The beta starts next week.
- Ask for feedback in the first days.' > $sp/'Meeting notes.md'
print -rn -- '# Reading list

- *The Design of Everyday Things*
- *Shape Up*
- *Working in Public*' > $sp/'Reading list.md'
print -rn -- '# Recipes

## Pancakes

1. Mix the flour, the eggs and the milk.
2. Rest for 20 minutes.
3. Cook on a hot pan.' > $sp/Recipes.md
print -rn -- '# Travel plans

- [ ] Book the train
- [ ] Pack the beta notes for the trip
- [x] Renew the passport' > $sp/'Travel plans.md'

lance() { # apparence (light, dark), page
    local u=$(uuidgen)
    local json="[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[],\"lastPage\":\"$sp/$2\"}]"
    pkill -x SuperDown; sleep 1
    defaults write $id appearance $1
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    defaults write $id NSAutomaticSpellingCorrectionEnabled -bool false
    defaults write $id NSAutomaticTextCompletionEnabled -bool false
    # Ni suggestions récentes dans le menu « / », ni curseur qui clignote dans l'image (éteint presque tout le temps).
    defaults delete $id SuperDownSlashRecent 2>/dev/null
    defaults write $id NSTextInsertionPointBlinkPeriodOn -float 1
    defaults write $id NSTextInsertionPointBlinkPeriodOff -float 100000
    open $app --args -ApplePersistenceIgnoreState YES; sleep 4
    $pilote place $id 80 60 1200 760; sleep 1
}
prends() { # nom [titre de fenêtre]
    $pilote survol 1700 1000; sleep 1.5 # le pointeur hors de la fenêtre : pas de poignée de bloc
    if $composer $id $sortie/$1.png ${2:+"$2"}; then echo "✓ $1"; ok=$((ok+1)); else echo "✗ $1"; ko=$((ko+1)); fi
}
page() { $pilote clic-nom $id AXTextField "$1"; sleep 2; }

# 1. La page d'accueil, en clair puis en sombre (les deux captures du haut du README).
lance light Welcome.md; prends superdown-light
lance dark Welcome.md; prends superdown-dark

# 2. Des blocs : encadrés, liste numérotée, bloc repliable, équations, note de bas de page.
lance light 'Project plan.md'; prends blocks

# 3. Le menu « / » sur une ligne vide, sous le texte de la page Roadmap.
lance light Roadmap.md
$pilote clic 680 700; sleep 0.5
$pilote touche 125 cmd; sleep 0.3
$pilote taper '/'; sleep 1.5
prends slash-menu
$pilote touche 53; sleep 0.5

# 4. Un diagramme Mermaid (fichier .mmd affiché dans la fenêtre), en sombre.
lance dark Welcome.md
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
page 'Release flow.mmd'; sleep 3
prends diagram

# 5. La recherche dans le Space.
lance light Welcome.md
$pilote clic 200 142; sleep 0.5
$pilote taper 'beta'; sleep 2
prends search

# 6. Les réglages.
$pilote touche 53; sleep 0.5
$pilote touche 43 cmd; sleep 2
prends settings "$($pilote titre $id)"

pkill -x SuperDown; sleep 1
defaults delete $id appearance 2>/dev/null; defaults delete $id SuperDownSpaces 2>/dev/null
defaults delete $id SuperDownOpenSpaces 2>/dev/null
defaults delete $id NSTextInsertionPointBlinkPeriodOn 2>/dev/null; defaults delete $id NSTextInsertionPointBlinkPeriodOff 2>/dev/null
echo "$ok réussi(s), $ko échec(s)"; (( ko == 0 ))
