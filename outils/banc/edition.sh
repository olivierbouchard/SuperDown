#!/bin/zsh
# Banc d'édition, SUR LE SECOND MAC : SuperDown tapé au clavier comme un utilisateur ; on vérifie le fichier
# enregistré sur le disque (enregistrement automatique) et on garde des captures à regarder.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/edition
rm -rf $sortie; mkdir -p $sortie $ici/travail
f=$ici/travail/essai.md

: > $f
ouvre $f
$pilote taper '# Mon titre\nUn paragraphe avec du **gras** et 2*3*4 fin.\n- un\ndeux\n\n[] tâche\n'
$pilote taper '/h2'; sleep 0.5; capture menu-slash
$pilote touche 36; $pilote taper 'Section\n'
$pilote taper '1. premier\nsecond\n\n" citation'
sleep 2
capture document
attendu=$'# Mon titre\n\nUn paragraphe avec du **gras** et 2\\*3\\*4 fin.\n\n- un\n- deux\n\n- [ ] tâche\n\n## Section\n\n1. premier\n2. second\n\n> citation'
verifie "frappe et raccourcis enregistrés" "$(cat $f)" "$attendu"
verifie "texte lu par l'Accessibilité = fichier" "$($pilote texte $id)" "$attendu"

# Bloc repliable : « > » + titre + Entrée + contenu, enregistré en <details> / <summary>.
: > $f
ouvre $f
$pilote taper '> Repliable\nContenu'; sleep 2
verifie "bloc repliable enregistré en <details>" "$(cat $f)" $'<details>\n<summary>Repliable</summary>\n\nContenu\n\n</details>'

# Déplacement d'un bloc au clavier : ⌘⇧↓ puis ⌘⇧↑.
print -n $'Premier\n\nSecond' > $f
ouvre $f
$pilote touche 126 cmd; $pilote touche 125 cmd maj; sleep 2
verifie "⌘⇧↓ descend le bloc" "$(cat $f)" $'Second\n\nPremier'
$pilote touche 126 cmd maj; sleep 2
verifie "⌘⇧↑ remonte le bloc" "$(cat $f)" $'Premier\n\nSecond'

# Entrée à la fin d'une ligne barrée : le nouveau paragraphe commence après les ~~ de fermeture.
print -n '~~5. Sort des notes avec un toggle.~~' > $f
ouvre $f
$pilote touche 124 cmd; $pilote taper '\nSuite'; sleep 2
verifie "Entrée après une ligne barrée garde ~~ intact" "$(cat $f)" $'~~5. Sort des notes avec un toggle.~~\n\nSuite'

# Retour arrière au début d'un titre, puis ⌘Z.
: > $f
ouvre $f
$pilote taper '## Titre'
$pilote touche 123 8; $pilote touche 51; sleep 2
verifie "Retour arrière au début d'un titre" "$(cat $f)" "Titre"
$pilote touche 6 cmd; sleep 2
verifie "⌘Z le rétablit" "$(cat $f)" "## Titre"

# ⌘Z juste après un raccourci : les symboles restent en texte.
: > $f
ouvre $f
$pilote taper '- '
$pilote touche 6 cmd; sleep 2
verifie "⌘Z après « - » laisse le texte" "$(cat $f)" '\- '

# Flèches à travers un gras : le curseur ne s'arrête jamais dans les symboles.
print -n 'x**b**y' > $f
ouvre $f
$pilote touche 126 cmd; $pilote touche 124 2; $pilote taper 'Z'; sleep 2
verifie "deux flèches : après b" "$(cat $f)" 'x**bZ**y'

# ⌘B sur une sélection, ⌃⌘M (mode brut) et retour.
print -n 'un mot ici' > $f
ouvre $f
$pilote touche 126 cmd; $pilote touche 124 3; $pilote touche 124 maj 3; $pilote touche 11 cmd; sleep 2
verifie "⌘B sur « mot »" "$(cat $f)" 'un **mot** ici'
capture gras
$pilote touche 46 cmd ctrl; sleep 0.5; capture mode-brut
$pilote touche 46 cmd ctrl; sleep 0.5

# Document de test : ouvert puis fermé sans modification, identique à l'octet près.
cp $ici/docs/document-test.md $ici/travail/test.md
avant=$(shasum -a 256 < $ici/travail/test.md)
ouvre $ici/travail/test.md
$pilote touche 121 3; sleep 1; capture document-test
pkill -x SuperDown; sleep 1
verifie "document de test intact après ouverture" "$(shasum -a 256 < $ici/travail/test.md)" "$avant"

# Marque BOM et fins de ligne Windows : gardées, intactes à l'ouverture, et la modification ne change qu'elle.
g=$ici/travail/crlf.md
printf '\xef\xbb\xbf# Titre\r\n\r\nUn texte.' > $g
avant=$(shasum -a 256 < $g)
ouvre $g; pkill -x SuperDown; sleep 1
verifie "BOM et CRLF intacts après ouverture" "$(shasum -a 256 < $g)" "$avant"
ouvre $g
$pilote touche 125 cmd; $pilote taper '\nSuite'; sleep 2
verifie "BOM et CRLF gardés après une modification" "$(xxd -p $g | tr -d '\n')" "$(printf '\xef\xbb\xbf# Titre\r\n\r\nUn texte.\r\n\r\nSuite' | xxd -p | tr -d '\n')"

# Image collée (octets sans nom, comme une capture d'écran) : copiée dans le dossier de la page (essai/), lien ajouté.
rm -rf $ici/travail/essai; : > $f
sips -s format png --resampleWidth 400 $ici/docs/images/photo-01.jpg --out $ici/travail/colle.png >/dev/null
ouvre $f
$pilote copie-image $ici/travail/colle.png
$pilote touche 9 cmd; sleep 2
nom=$(ls $ici/travail/essai/ 2>/dev/null | head -1)
verifie "image collée nommée image-AAAAMMJJ-HHMMSS.png" "$(print -r -- "$nom" | grep -cE '^image-[0-9]{8}-[0-9]{6}\.png$')" "1"
verifie "lien de l'image collée enregistré" "$(cat $f)" "![](essai/$nom)"
verifie "octets de l'image gardés" "$(shasum < $ici/travail/essai/$nom 2>/dev/null)" "$(shasum < $ici/travail/colle.png)"
capture image-collee
# Retour arrière sur l'image (sélectionnée) : retirée de la page, fichier gardé ; ⌘Z la remet.
$pilote touche 51; sleep 2
verifie "Retour arrière retire l'image de la page" "$(cat $f)" ""
verifie "le fichier de l'image reste sur le disque" "$(ls $ici/travail/essai/ | wc -l | tr -d ' ')" "1"
$pilote touche 6 cmd; sleep 2
verifie "⌘Z remet l'image" "$(cat $f)" "![](essai/$nom)"
# Entrée sur l'image : un paragraphe dessous.
$pilote touche 36; $pilote taper 'Légende'; sleep 2
verifie "Entrée sur l'image écrit dessous" "$(cat $f)" "![](essai/$nom)"$'\n\nLégende'

# /image : le sélecteur de fichier (feuille) s'ouvre, l'image choisie est copiée dans essai/ et ajoutée comme un bloc.
# Chaque étape attend ce qu'elle doit voir, pas un délai fixe : la feuille (servie par un autre processus) met plus
# ou moins d'une seconde à se remplir, le champ de Go to Folder arrive rempli du dossier courant, et Insert reste
# grisé tant que l'image n'est pas choisie (cas rouge une fois en 0.7.3, sans trace).
rm -rf $ici/travail/essai; : > $f
ouvre $f
$pilote taper '/image'; sleep 0.5; capture menu-image
bouton() { $pilote ax $id AXButton 2>/dev/null | grep -qx "$1" }
champ_aller() { $pilote ax $id AXTextField 2>/dev/null | grep -m1 '^/' } # le champ de Go to Folder : un chemin
chemin_tape() { [[ $(champ_aller) == $ici/travail/colle.png ]] }
image_choisie() { ! champ_aller >/dev/null && [[ $($pilote actif $id AXButton Insert 2>/dev/null) == 1 ]] }
image_ajoutee() { [[ "$(cat $f)|$(ls $ici/travail/essai/ 2>/dev/null)" == "![](essai/colle.png)|colle.png" ]] }
$pilote touche 36
attends 10 bouton Insert || echo "  /image : feuille d'ouverture absente après 10 s"
capture selecteur-image
$pilote touche 5 cmd maj
attends 5 champ_aller >/dev/null || echo "  /image : champ de Go to Folder absent après 5 s"
$pilote touche 0 cmd; $pilote taper "$ici/travail/colle.png"
attends 5 chemin_tape || echo "  /image : chemin tapé = « $(champ_aller) »"
$pilote touche 36
attends 5 image_choisie || echo "  /image : image pas choisie après 5 s (Insert grisé)"
$pilote presse $id AXButton Insert
attends 10 image_ajoutee
verifie "/image : image choisie copiée et ajoutée" "$(cat $f)|$(ls $ici/travail/essai/ 2>/dev/null)" "![](essai/colle.png)|colle.png"

# Image collée dans un document jamais enregistré : la feuille d'enregistrement s'ouvre d'abord (avec un mot
# d'explication), puis l'image est rangée à côté du fichier choisi et collée.
rm -rf $ici/travail/sans-titre $ici/travail/sans-titre.md
pkill -x SuperDown; sleep 1
# Sans Space rouvert (le banc bibliotheque en laisse un) : ⌘N y créerait une page au lieu d'un document simple.
# Le lancement ouvre « Untitled », ⌘N ajoute l'onglet « Untitled 2 ». Comme pour /image, chaque étape attend ce
# qu'elle doit voir : sur le second Mac, la feuille n'était pas encore là 1,5 s après ⌘V (sur la VM, si).
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
titre_est() { [[ $($pilote titre $id 2>/dev/null) == "$1" ]] }
explication() { $pilote ax $id AXStaticText 2>/dev/null | grep -q 'Save this document first' }
dossier_tape() { [[ $(champ_aller) == $ici/travail/ ]] }
nom_tape() { [[ $($pilote valeur $id AXTextField '#1' 2>/dev/null) == sans-titre ]] }
enregistre() { ! explication && [[ -n $(ls $ici/travail/sans-titre/ 2>/dev/null) && -s $ici/travail/sans-titre.md ]] }
open -a $app --args -ApplePersistenceIgnoreState YES
attends 15 titre_est Untitled || echo "  feuille : pas de fenêtre « Untitled » après 15 s"
$pilote touche 45 cmd
attends 10 titre_est "Untitled 2" || echo "  feuille : ⌘N sans « Untitled 2 » après 10 s ($($pilote titre $id 2>&1))"
$pilote place $id 120 80 900 700; sleep 0.5
$pilote copie-image $ici/travail/colle.png
$pilote touche 9 cmd
attends 15 explication || echo "  feuille : pas de feuille d'enregistrement après 15 s"
capture feuille-enregistrement
verifie "la feuille d'enregistrement explique pourquoi" "$($pilote ax $id AXStaticText | grep -c 'Save this document first')" "1"
$pilote touche 5 cmd maj
attends 5 champ_aller >/dev/null || echo "  feuille : champ de Go to Folder absent après 5 s"
$pilote touche 0 cmd; $pilote taper "$ici/travail/"
attends 5 dossier_tape || echo "  feuille : dossier tapé = « $(champ_aller) »"
$pilote touche 36
attends 5 eval '! champ_aller >/dev/null' || echo "  feuille : Go to Folder pas refermé après 5 s"
$pilote ecris $id AXTextField '#1' 'sans-titre'
attends 5 nom_tape || echo "  feuille : nom tapé = « $($pilote valeur $id AXTextField '#1' 2>&1) »"
$pilote touche 36
attends 10 enregistre || echo "  feuille : document pas enregistré avec son image après 10 s"
nom=$(ls $ici/travail/sans-titre/ 2>/dev/null | head -1)
verifie "image rangée à côté du document enregistré" "$(print -r -- "$nom" | grep -cE '^image-[0-9]{8}-[0-9]{6}\.png$')" "1"
verifie "image collée après l'enregistrement" "$(cat $ici/travail/sans-titre.md 2>/dev/null)" "![](sans-titre/$nom)"
capture document-enregistre-image

# Issue #2 : clic sous l'image quand c'est le dernier bloc (le clic d'`ouvre` tombe sous l'image) : le curseur est sur une
# nouvelle ligne vide avec le texte d'aide, le fichier ne change pas ; la première frappe écrit la ligne dessous.
rm -rf $ici/travail/essai; mkdir -p $ici/travail/essai; cp $ici/travail/colle.png $ici/travail/essai/colle.png
for fin in '' $'\n'; do
    print -n "Texte\n\n![](essai/colle.png)$fin" > $f
    avant=$(shasum -a 256 < $f)
    touch -t 202601010000 $f; mtime=$(stat -f %m $f)
    ouvre $f
    sleep 3
    capture clic-sous-image
    verifie "clic sous l'image : fichier intact (fin ${fin:+avec retour}${fin:-sans retour})" "$(shasum -a 256 < $f) $(stat -f %m $f)" "$avant $mtime"
    $pilote taper 'Suite'; sleep 2.5
    verifie "première frappe sous l'image écrite dessous (fin ${fin:+avec retour}${fin:-sans retour})" "$(cat $f)" "Texte"$'\n\n'"![](essai/colle.png)"$'\n\n'"Suite"
done

# Document avec 20 photos et 5 tableaux : affiché, intact à l'octet près après ouverture.
rm -rf $ici/travail/images; cp -R $ici/docs/images $ici/travail/; cp $ici/docs/images.md $ici/travail/images.md
avant=$(shasum -a 256 < $ici/travail/images.md)
ouvre $ici/travail/images.md
sleep 2; capture document-images
$pilote touche 121 4; sleep 2; capture document-images-bas
pkill -x SuperDown; sleep 1
verifie "document images intact après ouverture" "$(shasum -a 256 < $ici/travail/images.md)" "$avant"
verifie "aucune image ajoutée ni modifiée" "$(ls $ici/travail/images | wc -l | tr -d ' ')" "20"

# Tableaux (décisions 0.3.0, points 5 à 7) : /table écrit un tableau aligné, Tab passe de cellule en cellule et
# ajoute une ligne depuis la dernière, une barre tapée est protégée, Entrée sort du tableau ; seule la cellule
# touchée change (une espace de chaque côté).
: > $f
ouvre $f
$pilote taper '/table'; sleep 0.5; capture menu-table
$pilote touche 36
$pilote taper 'Nom'; $pilote touche 48; $pilote taper 'Qté'; $pilote touche 48; $pilote taper 'Prix'; $pilote touche 48
$pilote taper 'Pommes'; $pilote touche 48; $pilote taper '3'; $pilote touche 48; $pilote taper '1,20 €'; $pilote touche 48
$pilote taper 'Poires | bio\nAprès'; sleep 2
capture tableau
verifie "/table, Tab, ligne ajoutée, | protégé, Entrée sort" "$(cat $f)" $'| Nom    | Qté    | Prix    |\n| --- | --- | --- |\n| Pommes    | 3    | 1,20 €    |\n| Poires \\| bio    |     |     |\n\nAprès'

# Clic droit dans une cellule › Insert Column Right, ⌘Z, puis le « + » du bas au survol.
print -n $'| a | b |\n|---|---|\n| c | d |' > $f
ouvre $f
$pilote clic-droit 232 197; sleep 1; capture menu-tableau
$pilote article $id "Insert Column Right"; sleep 2
verifie "clic droit › Insert Column Right" "$(cat $f)" $'| a |     | b |\n|---| --- |---|\n| c |     | d |'
$pilote touche 6 cmd; sleep 2
verifie "⌘Z retire la colonne" "$(cat $f)" $'| a | b |\n|---|---|\n| c | d |'
$pilote survol 260 205; sleep 0.5; capture survol-tableau
$pilote clic 300 254; sleep 2
verifie "« + » du bas ajoute une ligne" "$(cat $f)" $'| a | b |\n|---|---|\n| c | d |\n|   |   |'

# Tableaux venus d'ailleurs (sans barres de bord, sans espaces, \|, <br>, cellule vide) : intacts à l'ouverture.
g=$ici/travail/tableaux-ailleurs.md
printf '%s\n' '| a | b |' '| --- | :---: |' '| 1 | 2 |' '' 'a | b' '--|--' '1 | 2' '' '|a|b|' '|-|-|' '|1|2|' '' \
    '| a \| b | `c\|d` | x<br>y |' '|---|---|---:|' '|  | z | 3 |' > $g
avant=$(shasum -a 256 < $g)
ouvre $g; sleep 1; capture tableaux-ailleurs
pkill -x SuperDown; sleep 1
verifie "tableaux venus d'ailleurs intacts après ouverture" "$(shasum -a 256 < $g)" "$avant"

# Poignée ⋮⋮ et « + » dans la marge (décision 0.3.0, point 11)
print -n $'A\n\nB\n\nC' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5; capture poignee-survol
$pilote glisser 202 185 260 255; sleep 2
verifie "glisser ⋮⋮ déplace le bloc" "$(cat $f)" $'B\n\nC\n\nA'
$pilote touche 6 cmd; sleep 2
verifie "⌘Z remet le bloc" "$(cat $f)" $'A\n\nB\n\nC'

print -n $'A\n\nB' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote clic 182 185; sleep 0.8; capture plus-menu-slash
$pilote taper 'h2\n'
$pilote taper 'Titre'; sleep 2
verifie "« + » ouvre le menu « / » dessous" "$(cat $f)" $'A\n\n## Titre\n\nB'

print -n $'A\n\nB' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote clic 182 185; sleep 0.5
$pilote touche 53; sleep 2
verifie "Échap après « + » ne laisse rien" "$(cat $f)" $'A\n\nB'

print -n $'A\n\nB' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote clic 182 185; sleep 0.5
$pilote clic 260 185; sleep 2
verifie "clic ailleurs après « + » ne laisse rien" "$(cat $f)" $'A\n\nB'

print -n $'A\n\nB' > $f
ouvre $f
$pilote survol 260 212; sleep 0.5
$pilote clic 202 212; sleep 0.8; capture poignee-menu
$pilote touche 125; sleep 0.3; $pilote touche 125; sleep 0.3; $pilote touche 36; sleep 2
verifie "⋮⋮ › Duplicate" "$(cat $f)" $'A\n\nB\n\nB'

print -n $'A\n\n<details open>\n<summary>T</summary>\n\nC\n\n</details>' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote glisser 202 185 260 220; sleep 2
verifie "glisser dans un repliable ouvert" "$(cat $f)" $'<details open>\n<summary>T</summary>\n\nA\n\nC\n\n</details>'
capture poignee-repliable

# Citations : une citation glissée garde ses « > » ; un élément d'une liste citée s'y réordonne en gardant « > ».
print -rn -- $'- a\n\n> q\n> r' > $f
ouvre $f
$pilote survol 260 212; sleep 0.5; capture poignee-citation
$pilote glisser 202 212 260 178; sleep 2
verifie "glisser une citation garde ses >" "$(cat $f)" $'> q\n> r\n\n- a'

print -n $'> - a\n> - b\n\nC' > $f
ouvre $f
$pilote survol 300 185; sleep 0.5; capture poignee-liste-citee
$pilote glisser 220 185 300 218; sleep 2
verifie "réordonner une liste citée garde >" "$(cat $f)" $'> - b\n> - a\n\nC'

# Image fantôme pendant le glisser (Q16) : capture en plein glisser, puis dépôt.
print -n $'A\n\nB\n\nC' > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote glisser 202 185 260 255 3 &
sleep 1.5; capture fantome-glisser
wait; sleep 2
verifie "glisser avec image fantôme dépose le bloc" "$(cat $f)" $'B\n\nC\n\nA'

# Le milieu de la poignée ⋮⋮ affichée, lu par l'accessibilité. Dans un document assez long pour la barre de
# défilement classique, la marge varie d'un point (81 ou 82) et la poignée finit à x=202 ou 203 : un clic à 202,
# sur son bord, tombait parfois dans le texte (sélection au lieu du glisser).
milieu_poignee() { $pilote cadres $id AXButton | awk '/Block actions/ { print int($(NF-3) + $(NF-1) / 2), int($(NF-2) + $NF / 2) }' }

# Issue #6 : après un dépôt, une ligne vide cachée s'affichait comme une ligne vide (le fichier, lui, était juste).
# La hauteur de chaque bloc (sa poignée, survolée de 7 en 7 pt) doit être celle de la réouverture du fichier.
hauteurs_blocs() { for y in {185..345..7}; do $pilote survol 300 $y; sleep 0.3; milieu_poignee | cut -d' ' -f2; done | sort -nu | tr '\n' ' ' }
print -rn -- $'  ~~1\\. Un~~\n\n  2. Deux\n\n  ~~3\\. Trois~~\n\n  ~~4\\. Quatre~~\n\n  ~~5\\. Cinq~~' > $f
ouvre $f
$pilote survol 300 185; sleep 0.5
$pilote glisser $(milieu_poignee) 300 255; sleep 2
# Le paragraphe garde ses deux espaces de tête (décision du 2026-10-27).
verifie "glisser un paragraphe « numéroté » barré" "$(cat $f)" $'  2. Deux\n\n  ~~3\\. Trois~~\n\n  ~~1\\. Un~~\n\n  ~~4\\. Quatre~~\n\n  ~~5\\. Cinq~~'
capture glisser-numerotes
apres=$(hauteurs_blocs)
ouvre $f
verifie "après le dépôt, pas de ligne vide affichée" "$apres" "$(hauteurs_blocs)"

print -n $'1. Un\n2. Deux\n3. Trois' > $f
ouvre $f
$pilote survol 300 185; sleep 0.5
$pilote glisser $(milieu_poignee) 300 224; sleep 2
verifie "glisser un élément de liste numérotée" "$(cat $f)" $'1. Deux\n1. Un\n3. Trois'
capture glisser-liste-numerotee
apres=$(hauteurs_blocs)
ouvre $f
verifie "liste numérotée : pas de ligne vide affichée" "$apres" "$(hauteurs_blocs)"

# Bloc très haut : seulement son haut, fondu en bas (capture).
for i in {1..40}; do print "Ligne $i d'un long paragraphe"; done > $f; print "\nFin" >> $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote glisser $(milieu_poignee) 400 300 3 &
sleep 1.5; capture fantome-long
$pilote touche 53; wait; sleep 1
# Même bloc, glissé contre le bas de la fenêtre : le défilement montre la fin du bloc, atténuée elle aussi, et « Fin ».
$pilote survol 260 185; sleep 0.5
$pilote glisser $(milieu_poignee) 400 765 4 &
sleep 3.5; capture fantome-long-defile
$pilote touche 53; wait; sleep 1

# Échap pendant le glisser (Q16) : rien ne change, le relâchement ne dépose rien, ⌘Z n'a rien à défaire.
print -n $'A\n\nB\n\nC' > $f
ouvre $f
avant=$(shasum -a 256 < $f)
$pilote survol 260 185; sleep 0.5
$pilote glisser 202 185 260 255 3 &
sleep 1.5; $pilote touche 53; sleep 0.5; capture echap-glisser
wait; sleep 2
verifie "Échap pendant le glisser ne change rien" "$(shasum -a 256 < $f)" "$avant"
$pilote touche 6 cmd; sleep 2
verifie "⌘Z n'a rien à défaire après Échap" "$(shasum -a 256 < $f)" "$avant"

for i in {1..80}; do print "Ligne $i\n"; done > $f
ouvre $f
$pilote survol 260 185; sleep 0.5
$pilote glisser $(milieu_poignee) 260 760 3; sleep 2
verifie "défilement près du bord pendant le glisser" "$([[ "$(head -1 $f)" != "Ligne 1" ]] && echo oui)" "oui"

# Fichier modifié par un autre programme pendant qu'il est ouvert, sans modification en cours : rechargé.
print -n 'avant' > $f
ouvre $f
print -n 'après, écrit ailleurs' > $f
sleep 3
verifie "rechargé après une modification extérieure" "$($pilote texte $id)" 'après, écrit ailleurs'

# Équations (fin du jalon 3) : document intact à l'octet près, et /equation insère $$
h=$ici/travail/equations-ouvert.md
cat > $h << 'EOF'
# Document de test : équations

Une relation $E = mc^2$ et la formule d'Euler $e^{i\pi} + 1 = 0$.

$$
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
$$

Fin du document.
EOF
avant_eq=$(shasum -a 256 < $h)
ouvre $h; sleep 2; capture document-equations-edition
pkill -x SuperDown; sleep 1
verifie "document avec équations intact après ouverture" "$(shasum -a 256 < $h)" "$avant_eq"

: > $f
ouvre $f
$pilote taper '/equation'; sleep 0.5; capture menu-equation
$pilote touche 36; sleep 1; capture bloc-equation-insere
$pilote touche 53; sleep 1
verifie "/equation insère un bloc vide" "$(cat $f)" $'$$\n$$'

# En-tête YAML : fichier avec en-tête multi-champs ouvert puis enregistré intact
entete_multi=$ici/travail/entete-multi.md
cat > $entete_multi << 'EOF'
---
title: Note importante
author: Test
tags: [alpha, beta]
description: Un test complet
---

# Note importante

Contenu du document.
EOF
avant_multi=$(shasum -a 256 < $entete_multi)
ouvre $entete_multi; sleep 2; capture document-entete-multi
pkill -x SuperDown; sleep 1
verifie "document avec en-tête multi-champs intact après ouverture" "$(shasum -a 256 < $entete_multi)" "$avant_multi"

# Icône ajoutée : seule la ligne icon: en plus
sp_entete=$ici/travail/space-entete
mkdir -p $sp_entete
sans_icone=$sp_entete/Sans-icone.md
cat > $sans_icone << 'EOF'
---
title: Sans icone
tags: [x]
---

# Sans icone

Texte de la page.
EOF
u_entete=$(uuidgen)
json_entete="[{\"id\":\"$u_entete\",\"root\":{\"path\":\"$sp_entete\"},\"externals\":[],\"expanded\":[]}]"
pkill -x SuperDown; sleep 1
defaults write $id SuperDownSpaces -data $(print -rn -- $json_entete | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $u_entete
ouvre $sans_icone; sleep 2
$pilote presse $id AXButton "Add icon"; sleep 1
$pilote presse $id AXButton "🚀"; sleep 2; capture document-icone-ajoutee
pkill -x SuperDown; sleep 1
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
attendu_icone=$'---\ntitle: Sans icone\ntags: [x]\nicon: 🚀\n---\n\n# Sans icone\n\nTexte de la page.'
verifie "icône ajoutée : seule la ligne icon: en plus" "$(cat $sans_icone)" "$attendu_icone"

fin
