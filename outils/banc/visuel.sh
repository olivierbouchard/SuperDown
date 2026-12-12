#!/bin/zsh
# Banc visuel, SUR LE SECOND MAC : rejoue des gestes et garde des captures à regarder (resultats/visuel/).
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/visuel
rm -rf $sortie; mkdir -p $sortie $ici/travail
f=$ici/travail/visuel.md
print -n -- '- Premier élément\n- Deuxième élément\n\n```swift\nfunc total(_ prix: [Double]) -> Double {\n    prix.reduce(0, +)\n}\n```\n' > $f
ouvre $f
$pilote touche 126 cmd; $pilote touche 124 cmd
$pilote touche 36; sleep 0.5; capture 1-entree-dans-liste
$pilote touche 36; sleep 0.5; capture 2-sortie-de-liste
sleep 1.5
verifie "Entrée deux fois : sortie de liste" "$(cat $f)" $'- Premier élément\n\n\n- Deuxième élément\n\n```swift\nfunc total(_ prix: [Double]) -> Double {\n    prix.reduce(0, +)\n}\n```'

# Équations dans le texte et en bloc
bundle_maths=$app/Contents/Resources/SwiftMath_SwiftMath.bundle/Contents/Resources/mathFonts.bundle
verifie "Police Latin Modern présente dans l'app" "$([[ -f $bundle_maths/latinmodern-math.otf && -f $bundle_maths/latinmodern-math.plist ]] && echo oui || echo non)" "oui"
verifie "Polices de maths inutiles retirées" "$([[ ! -f $bundle_maths/Asana-Math.otf && ! -f $bundle_maths/math_table_to_plist.py ]] && echo oui || echo non)" "oui"
eq_file=$ici/travail/visuel-equations.md
cat > $eq_file << 'EOF'
# Équations mathématiques

Une formule dans le texte : $E = mc^2$ et Euler $e^{i\pi} + 1 = 0$.

$$
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
$$

Fin de la page.
EOF
ouvre $eq_file; sleep 1.5; capture 3-equations

# Page avec couverture et icône (en-tête YAML)
sp_visuel=$ici/travail/space-visuel
mkdir -p $sp_visuel/visuel-entete
cp $ici/docs/cadre.png $sp_visuel/visuel-entete/couverture.png
entete_file=$sp_visuel/Page-avec-couverture.md
cat > $entete_file << 'EOF'
---
title: Page avec couverture et icône
icon: 🏔️
cover: visuel-entete/couverture.png
---

# Page avec couverture et icône

Bienvenue sur une page SuperDown avec couverture et icône, comme sur Notion.
EOF
u_visuel=$(uuidgen)
json_visuel="[{\"id\":\"$u_visuel\",\"root\":{\"path\":\"$sp_visuel\"},\"externals\":[],\"expanded\":[]}]"
pkill -x SuperDown; sleep 1
defaults write $id SuperDownSpaces -data $(print -rn -- $json_visuel | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $u_visuel
ouvre $entete_file; sleep 2; capture 4-couverture-et-icone
vide_file=$sp_visuel/Page-vide.md
touch $vide_file
ouvre $vide_file; sleep 2; capture 5-curseur-et-texte-daide
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null

# Tableau plus large que la colonne (issue #9) : fenêtre étroite, il défile seul (trackpad, molette avec ⇧) ; le
# fichier n'est pas réécrit ; la frappe dans la dernière case, cachée à droite, la montre.
t_file=$ici/travail/tableau-large.md
cat > $t_file << 'EOF'
## Aperçu rapide

| # | Modification | Fichier | Type | Résistant aux MàJ ? |
| --- | --- | --- | --- | --- |
| 1 | Remplissage auto du code → date de création + type | `templates/mon_theme_5.0/html/com_boutique/fichemarchand/edition.php` | Override de template | 🟢 Oui (site/boutique/module tiers) |
| 2 | Correctif icônes Font Awesome (carrés) | `templates/mon_theme_5.0/index.php` | Fichier du template | 🟡 Oui sauf MàJ du template lui-même |
EOF
print -n $'\nFin.' >> $t_file
avant=$(shasum -a 256 < $t_file); mtime=$(stat -f %m $t_file)
ouvre $t_file
$pilote place $id 120 80 700 600; sleep 1
capture 6-tableau-large-avant
# Le tableau est sous le titre « Aperçu rapide » : le pointeur sur sa deuxième ligne.
$pilote molette -400 0 400 235; sleep 1; capture 7-tableau-large-defile
$pilote molette 0 -6 400 235 maj; sleep 1; capture 8-tableau-large-molette-maj
sleep 1.5
verifie "défilement du tableau : fichier intact, pas réécrit" "$(shasum -a 256 < $t_file) $(stat -f %m $t_file)" "$avant $mtime"
$pilote molette 2000 0 400 235; sleep 1; capture 9-tableau-large-revenu
# Clic sur la ligne 2 (« Correctif… »), puis fin de ligne : dernière case, cachée à droite.
$pilote clic 300 298; sleep 0.5; $pilote touche 124 cmd; sleep 0.5; $pilote taper ' X'; sleep 2.5
capture 10-tableau-large-frappe
verifie "frappe dans la dernière case cachée" "$(grep -c 'lui-même X |' $t_file)" "1"
fin
