#!/bin/zsh
# Banc de la bibliothèque et des Spaces, SUR LE SECOND MAC : un Space préparé sur le disque, ouvert dans la vraie
# app, piloté au clavier ; on vérifie les fichiers et on garde des captures (resultats/bibliotheque/).
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/bibliotheque
rm -rf $sortie $ici/travail/space $ici/travail/externe $ici/travail/mille; mkdir -p $sortie
sp=$ici/travail/space; ext=$ici/travail/externe
mkdir -p $sp/Projet $sp/Notes $ext
print -n -- 'Bienvenue dans le Space.' > $sp/Accueil.md
print -n -- '# Projet' > $sp/Projet.md
print -n -- 'Une tâche à faire avec le mot girafe.' > $sp/Projet/Tâche.md
print -n -- 'Une idée.' > $sp/Notes/Idée.md
print -n -- 'x' > $sp/image.png
print -n -- 'print("bonjour")\n' > $sp/script.py
cp $ici/docs/images/photo-01.jpg $sp/photo.jpg
cp $ici/docs/document.pdf $sp/document.pdf
cp $ici/docs/cadre.png $sp/cadre.png
print -n -- 'zzzz' > $sp/archive.zip
print -n -- 'secret' > $sp/.env
print -n -- 'Partagé.' > $ext/Partage.md

# Le Space est déclaré dans les préférences de l'app (chemins seuls, sans signet), puis l'app le rouvre.
espace() { # dossier principal, dossiers externes…
    local u=$(uuidgen); local externes=""
    for e in ${@:2}; do externes+="${externes:+,}{\"path\":\"$e\"}"; done
    local json="[{\"id\":\"$u\",\"root\":{\"path\":\"$1\"},\"externals\":[$externes],\"expanded\":[]}]"
    pkill -x SuperDown; sleep 1
    defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    defaults write $id NSAutomaticSpellingCorrectionEnabled -bool false
    open $app --args -ApplePersistenceIgnoreState YES; sleep 4
    $pilote place $id 80 60 1100 720; sleep 0.5
}

espace $sp $ext
capture 1-space-ouvert
verifie "fenêtre du Space ouverte" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')" "1"

# ⌘N : une page « Untitled », le curseur dans son titre ; le titre tapé renomme le fichier.
$pilote clic 700 400; sleep 0.5
$pilote touche 45 cmd; sleep 1
verifie "⌘N crée Untitled.md" "$([[ -f $sp/Untitled.md ]] && echo oui)" "oui"
$pilote taper 'Ma page\n'; sleep 1
verifie "le titre renomme le fichier" "$([[ -f $sp/Ma\ page.md && ! -f $sp/Untitled.md ]] && echo oui)" "oui"
$pilote taper 'Bonjour **tout** le monde'; sleep 2
verifie "le texte de la page est enregistré" "$(cat $sp/Ma\ page.md)" 'Bonjour **tout** le monde'
capture 2-nouvelle-page

# ⇧⌘F : chercher « tâche » puis Entrée ouvre la page.
$pilote touche 3 cmd maj; sleep 1; $pilote taper 'tâche'; sleep 1; capture 3-recherche
$pilote touche 36; sleep 1
verifie "⇧⌘F ouvre la page trouvée" "$($pilote texte $id)" 'Une tâche à faire avec le mot girafe.'
# Par le texte (Spotlight) : « girafe » n'est dans aucun titre.
$pilote clic 700 400; sleep 0.3
open -a $app $sp/Accueil.md; sleep 1
$pilote touche 3 cmd maj; sleep 1; $pilote taper 'girafe'; sleep 4; capture 4-recherche-texte
$pilote touche 36; sleep 1
verifie "⇧⌘F trouve une page par son texte (Spotlight)" "$($pilote texte $id)" 'Une tâche à faire avec le mot girafe.'

# Un .md du Space ouvert depuis le Finder s'ouvre dans la fenêtre du Space.
open -a $app $sp/Notes/Idée.md; sleep 2
verifie "fichier du Space ouvert dans sa fenêtre" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$($pilote texte $id)" "1/Une idée."
capture 5-depuis-le-finder

# Un .md hors Space s'ouvre en nouvel onglet dans la fenêtre du Space au premier plan.
hors=$ici/travail/externe-hors-space.md
print -n -- 'Texte hors space.' > $hors
open -a $app $hors; sleep 2
titre_actuel=$($pilote titre $id)
verifie "fichier hors Space en onglet dans la fenêtre au premier plan" "${titre_actuel%% – *}/$($pilote texte $id)" "externe-hors-space/Texte hors space."
capture 5b-hors-space-en-onglet
$pilote touche 13 cmd; sleep 1

# Pages restées intactes (jamais réécrites sans modification).
verifie "pages non modifiées intactes" "$(cat $sp/Accueil.md)|$(cat $sp/Projet.md)" 'Bienvenue dans le Space.|# Projet'

# Double-clic pour renommer un dossier : le vrai double-clic sur le nom démarre le renommage ;
# le double-clic sur l'espace vide de la ligne ne démarre pas le renommage.
$pilote double-clic-nom $id AXTextField Notes; sleep 1
$pilote taper 'Carnet\n'; sleep 1
verifie "double-clic sur le nom d'un dossier le renomme" "$([[ -d $sp/Carnet && ! -d $sp/Notes ]] && echo oui)" "oui"
cadre_carnet=($($pilote cadres $id AXTextField | grep ' Carnet ' | head -1))
if (( ${#cadre_carnet} >= 7 )); then
    cx=${cadre_carnet[3]}; cy=${cadre_carnet[4]}; cl=${cadre_carnet[5]}; ch=${cadre_carnet[6]}
    # Clics rapides dans l'espace vide à droite du texte (cx + cl + 60)
    $pilote clic $((cx + cl + 60)) $((cy + ch / 2)); usleep 40000; $pilote clic $((cx + cl + 60)) $((cy + ch / 2)); sleep 0.5
    $pilote taper 'Oups\n'; sleep 0.5
    verifie "double-clic dans l'espace vide ne démarre pas le renommage" "$([[ -d $sp/Carnet && ! -d $sp/Oups ]] && echo oui)" "oui"
fi
# Double-clic lent (0,4 s entre les deux appuis, plus que le délai fixe de 0,3 s mais moins que celui de macOS) : pas de renommage.
$pilote double-clic-nom $id AXTextField Carnet 400; sleep 1
$pilote taper 'Lent\n'; sleep 1
verifie "double-clic à 0,4 s ne renomme pas" "$([[ -d $sp/Carnet && ! -d $sp/Lent ]] && echo oui)" "oui"
# Double-clic à 0,1 s : renomme.
$pilote double-clic-nom $id AXTextField Carnet 100; sleep 1
$pilote taper 'Notes\n'; sleep 1
verifie "renommer à nouveau en Notes" "$([[ -d $sp/Notes && ! -d $sp/Carnet ]] && echo oui)" "oui"
# Un simple clic sur le nom d'une ligne déjà choisie ne renomme jamais : on choisit le dossier Notes au clavier (la
# barre latérale garde le focus), on attend, on clique une fois sur son nom, on attend ; si le champ passait en
# édition, la frappe suivante (validée par Entrée) renommerait le dossier. Sans édition, Entrée lance le
# renommage : Échap l'annule.
$pilote clic-nom $id AXTextField Notes 80; sleep 1
$pilote touche 126; sleep 0.5
$pilote touche 125; sleep 0.5
$pilote clic-nom $id AXTextField Notes 80; sleep 1
$pilote taper 'Oups\n'; sleep 0.5
$pilote touche 53; sleep 0.5
verifie "simple clic sur une ligne choisie ne renomme pas" "$([[ -d $sp/Notes && ! -d $sp/Oups ]] && echo oui)" "oui"

# View › Show Other Files / Show Hidden Files : retenus pour le Space, éteints par défaut.
$pilote clic 700 400; sleep 0.5
noms() { $pilote ax $id AXTextField | grep -cx -- "$1"; }
verifie "autres fichiers cachés par défaut mais script.py visible" "$(noms image.png)/$(noms .env)/$(noms script.py)" "0/0/1"
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
verifie "Show Other Files montre image.png (pas .env)" "$(noms image.png)/$(noms .env)" "1/0"
capture 6-autres-fichiers
$pilote menu $id View 'Show Hidden Files' >/dev/null; sleep 1.5
verifie "Show Hidden Files montre .env (avec les autres fichiers)" "$(noms image.png)/$(noms .env)" "1/1"
capture 7-fichiers-caches
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
verifie "Show Other Files éteint : image.png et .env disparaissent" "$(noms image.png)/$(noms .env)" "0/0"
$pilote menu $id View 'Show Hidden Files' >/dev/null; sleep 1
verifie "les fichiers du Space sont intacts" "$(cat $sp/image.png)|$(cat $sp/.env)" 'x|secret'

# Le menu View règle toujours un Space ; ce choix l'emporte sur Settings.
defaults write $id showOtherFiles -bool true; sleep 0.5
verifie "le choix propre au Space l'emporte sur Settings : image.png reste absent" "$(noms image.png)" "0"
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
verifie "le menu View règle toujours le Space : image.png réapparaît" "$(noms image.png)" "1"
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
verifie "le menu View rééteint pour ce Space" "$(noms image.png)" "0"
defaults delete $id showOtherFiles 2>/dev/null || true

# Visionneuses (0.4.0, décisions Q11 et Q12) : un clic sur un autre fichier l'affiche à la place de la page, par
# Quick Look, en lecture seule, avec Open With… ; sans visionneuse (type inconnu ou case décochée) : la page simple.
$pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
boutons() { $pilote ax $id AXButton | grep -cx -- "$1"; }
textes() { $pilote ax $id AXStaticText | grep -cx -- "$1"; }
titre() { local t=$($pilote titre $id); print -r -- ${t%% – *}; }
ligne() { $pilote clic-nom $id AXTextField "$1"; sleep 3; }
ligne image.png
verifie "clic sur image.png : le titre de la fenêtre est son nom" "$(titre)" "image.png"
verifie "aperçu : bouton Open With… (et pas Show in Finder)" "$(boutons 'Open With…')/$(boutons 'Show in Finder')" "1/0"
verifie "aperçu : la zone de texte de la page a disparu" "$($pilote ax $id AXTextArea | wc -l | tr -d ' ')" "0"
capture 8-apercu-image-x
ligne photo.jpg
verifie "clic sur photo.jpg : titre et Open With…" "$(titre)/$(boutons 'Open With…')" "photo.jpg/1"
sleep 2; capture 9-apercu-photo
# Ajustement : cadre.png (1600 × 1200, cadre rouge sur ses quatre côtés) doit tenir en entier dans l'aperçu.
ligne cadre.png
capture 9b-apercu-cadre
rouge() { local c=$($pilote pixel $sortie/9b-apercu-cadre.png $1 $2); [[ $((16#${c[1,2]})) -ge 176 && $((16#${c[3,4]})) -le 100 && $((16#${c[5,6]})) -le 100 ]] && echo rouge || echo "pas rouge ($c)"; }
# Les points sont sur les bords rouges du cadre, dans la carte de la page (à 10 pt du bord de la fenêtre, depuis la barre
# en cartes) : au bord droit, à mi-hauteur ; au bord bas, aux trois quarts de la largeur.
verifie "aperçu ajusté : le cadre est visible à droite et en bas" "$(rouge 0.9725 0.5)/$(rouge 0.7 0.977)" "rouge/rouge"
ligne document.pdf
verifie "clic sur document.pdf : titre et Open With…" "$(titre)/$(boutons 'Open With…')" "document.pdf/1"
sleep 2; capture 10-apercu-pdf
ligne archive.zip
verifie "archive.zip (sans visionneuse) : page simple, nom, taille, deux boutons" "$(textes archive.zip)/$(textes '4 bytes')/$(boutons 'Open With…')/$(boutons 'Show in Finder')" "2/1/1/1"
capture 11-page-simple
ligne Accueil
verifie "retour à une page : titre, texte, plus de bouton Open With…" "$(titre)/$($pilote texte $id)/$(boutons 'Open With…')" "Accueil/Bienvenue dans le Space./0"
capture 12-retour-page
ligne script.py
verifie "clic sur script.py : le titre de la fenêtre est script.py" "$(titre)" "script.py"
verifie "script.py ouvert dans l'éditeur : zones de texte présentes (titre + éditeur)" "$($pilote ax $id AXTextArea | wc -l | tr -d ' ')" "2"
verifie "script.py : pas de bouton Open With" "$(boutons 'Open With…')" "0"
$pilote clic 700 400; sleep 0.5
verifie "texte du script" "$($pilote texte $id)" 'print("bonjour")'
verifie "les fichiers vus sont intacts" "$(cat $sp/image.png)|$(cat $sp/archive.zip)|$(cat $sp/script.py)" 'x|zzzz|print("bonjour")'
# Famille décochée (Settings › Viewers › Images) : image.png montre la page simple.
pkill -x SuperDown; sleep 1; defaults write $id disabledViewers -array images
espace $sp $ext; $pilote menu $id View 'Show Other Files' >/dev/null; sleep 1.5
ligne image.png
verifie "Images décochées : image.png a la page simple" "$(textes image.png)/$(boutons 'Show in Finder')" "2/1"
capture 13-images-decochees
ligne document.pdf
verifie "Images décochées : document.pdf garde l'aperçu" "$(boutons 'Open With…')/$(boutons 'Show in Finder')" "1/0"
pkill -x SuperDown; sleep 1; defaults delete $id disabledViewers

# URL Scheme superdown://open?path=<dossier> : ouvre ou crée le Space
url_dossier=$ici/travail/espace-url
mkdir -p $url_dossier
print -n -- '# Note URL' > $url_dossier/Note.md
pkill -x SuperDown; sleep 1
open -a $app "superdown://open?path=$url_dossier" --args -ApplePersistenceIgnoreState YES; sleep 4
$pilote place $id 80 60 1100 720; sleep 0.5
verifie "superdown://open?path=... ouvre le Space du dossier" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')" "1"
verifie "titre du Space créé par URL" "$(titre)" "espace-url"
verifie "le Space créé par URL liste la page du dossier" "$(noms Note)" "1"
capture 14-ouvert-par-url
# L'extension Finder est enregistrée auprès de macOS (pluginkit) et éteinte par défaut (aucun « + » devant son nom).
verifie "extension Finder dans l'app : PlugIns/SuperDownFinderSync.appex" "$([[ -d $app/Contents/PlugIns/SuperDownFinderSync.appex ]] && echo oui)" "oui"
pluginkit -a $app/Contents/PlugIns/SuperDownFinderSync.appex; sleep 1
verifie "extension Finder enregistrée (pluginkit)" "$(pluginkit -m -i $id.FinderSync | grep -c $id.FinderSync)" "1"
verifie "extension Finder éteinte par défaut" "$(pluginkit -m -i $id.FinderSync | grep -c '^+')" "0"

# Issue #11 : deux Spaces ; la rangée d'icônes en bas de la barre latérale. Un clic sur l'autre icône change le Space
# dans la même fenêtre (sur sa dernière page) ; ⌃⌘1 revient au premier ; clic droit › Change Icon… choisit une icône.
sp2=$ici/travail/second
rm -rf $sp2 $sp/.superdown; mkdir -p $sp2
print -n -- 'Page du second Space.' > $sp2/Second.md
deux_espaces() { # apparence (light, dark)
    local u1=$(uuidgen) u2=$(uuidgen)
    local json="[{\"id\":\"$u1\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[]},{\"id\":\"$u2\",\"root\":{\"path\":\"$sp2\"},\"externals\":[],\"expanded\":[],\"lastPage\":\"$sp2/Second.md\"}]"
    pkill -x SuperDown; sleep 1
    defaults write $id appearance $1
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u1
    open $app --args -ApplePersistenceIgnoreState YES; sleep 4
    $pilote place $id 80 60 1100 720; sleep 0.5
}
icone() { $pilote ax $id AXButton | grep -cx -- "$1"; }
deux_espaces light
verifie "rangée du bas : une icône pour le second Space" "$(icone second)" "1"
capture 15-rangee-clair
$pilote clic-nom $id AXButton second; sleep 2
# « Second » deux fois : sa ligne dans la barre latérale et le titre de la page ouverte.
verifie "clic sur l'icône : même fenêtre, barre latérale du second Space" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$(noms Second)/$(noms Accueil)" "1/2/0"
verifie "clic sur l'icône : sa dernière page" "$(titre)/$($pilote texte $id)" "Second/Page du second Space."
capture 16-second-space
$pilote touche 18 cmd ctrl; sleep 2
verifie "⌃⌘1 revient au premier Space dans la même fenêtre" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$(noms Accueil)/$(noms Second)" "1/1/0"
bouton=($($pilote cadres $id AXButton | grep '^AXButton second ' | head -1))
if (( ${#bouton} >= 6 )); then
    $pilote clic-droit $((bouton[3] + bouton[5] / 2)) $((bouton[4] + bouton[6] / 2)); sleep 1
    $pilote touche 125; $pilote touche 36; sleep 1.5
    capture 17-selecteur-clair
    $pilote taper 'leaf'; sleep 0.5; capture 18-recherche-icone
    $pilote touche 36; sleep 1
fi
verifie "clic droit › Change Icon…, « leaf », Entrée : icône dans space.json" "$(grep -c '"icon" : "leaf"' $sp2/.superdown/space.json 2>/dev/null)" "1"
verifie "le premier Space n'a pas été réécrit" "$([[ -e $sp/.superdown ]] && echo oui || echo non)" "non"

# Issue #10 : clic droit sur « Projet » du premier Space › Pin to All Spaces ; la page est dans la section « Pinned »,
# en haut de la barre latérale, aussi dans le second Space ; un clic dessus ramène la fenêtre au premier Space, sur elle.
defaults delete $id SuperDownPinned 2>/dev/null
# Les lignes non modifiables (en-têtes, épinglés) sont des AXStaticText ; les pages renommables, des AXTextField.
epingles() { $pilote ax $id AXStaticText | grep -cx -- "$1"; }
deux_espaces light
verifie "rien d'épinglé : pas de section Pinned" "$(epingles Pinned)" "0"
ligne=($($pilote cadres $id AXTextField | grep '^AXTextField Projet ' | head -1))
if (( ${#ligne} >= 6 )); then
    $pilote clic-droit $((ligne[3] + ligne[5] / 2)) $((ligne[4] + ligne[6] / 2)); sleep 1
    # Menu d'une page : Add Subpage, Rename, Duplicate, Move To…, Add to Favorites, Pin to All Spaces (6e).
    for k in 1 2 3 4 5 6; do $pilote touche 125; done; $pilote touche 36; sleep 1
fi
verifie "clic droit › Pin to All Spaces : section Pinned, la page aussi dans son Space" "$(epingles Pinned)/$(epingles Projet)/$(noms Projet)" "1/1/1"
capture 21-pinned-premier-clair
$pilote clic-nom $id AXButton second; sleep 2
verifie "dans le second Space : Pinned et la page épinglée" "$(epingles Pinned)/$(epingles Projet)/$(titre)" "1/1/Second"
capture 22-pinned-second-clair
$pilote clic-nom $id AXStaticText Projet; sleep 2
verifie "clic sur l'épinglé : même fenêtre, premier Space, la page ouverte" "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$(noms Accueil)/$(titre)" "1/1/Projet"
verifie "épingler n'a rien écrit dans les Spaces" "$([[ -e $sp/.superdown ]] && echo oui || echo non)/$(grep -c Projet $sp2/.superdown/space.json)" "non/0"
deux_espaces dark
capture 19-rangee-sombre
$pilote clic-nom $id AXButton second; sleep 2
verifie "épinglé retenu au relancement (mode sombre)" "$(epingles Pinned)/$(epingles Projet)" "1/1"
capture 23-pinned-second-sombre
bouton=($($pilote cadres $id AXButton | grep '^AXButton second ' | head -1))
if (( ${#bouton} >= 6 )); then
    $pilote clic-droit $((bouton[3] + bouton[5] / 2)) $((bouton[4] + bouton[6] / 2)); sleep 1
    $pilote touche 125; $pilote touche 36; sleep 1.5
    capture 20-selecteur-sombre
    $pilote touche 53; sleep 0.5
fi
pkill -x SuperDown; sleep 1; defaults delete $id appearance 2>/dev/null || true; defaults delete $id SuperDownPinned 2>/dev/null || true

# Issues #13 et #14 : boutons « + » et « ⋯ » au survol, et dossier de la page ouverte refermé.
sp3=$ici/travail/survol
rm -rf $sp3; mkdir -p $sp3/Notes
for n in $(seq -w 1 60); do print -n -- "Page $n." > "$sp3/Liste $n.md"; done
print -n -- 'Texte alpha.' > $sp3/Notes/Alpha.md
print -n -- 'Texte beta.' > $sp3/Notes/Beta.md
espace $sp3
lignes() { $pilote cadres $id AXTextField | awk -v n="$1" '$2 == n && $3 < 330' | wc -l | tr -d ' '; }
plus() { $pilote ax $id AXButton | grep -cx -- "More"; }
verifie "souris hors de la liste : aucun bouton ⋯" "$(plus)" "0"
# Un point dans la liste, pris sur la ligne « Liste 03 » telle qu'elle est à l'écran (Accessibilité), pas une coordonnée
# fixe : le champ de recherche de la barre a déplacé les lignes de 26 pt (le point fixe (150, 160) tombait au-dessus).
l=(${(z)"$($pilote cadres $id AXTextField | grep '^AXTextField Liste 03 ' | head -1)"})
sx=$((l[4] + 20)); sy=$((l[5] + l[7] / 2))
verifie "ligne « Liste 03 » trouvée dans la liste" "$(( ${#l} == 7 && sy > 0 ))" "1"
$pilote survol $sx $sy; sleep 0.5
verifie "survol d'une ligne : un seul bouton ⋯" "$(plus)" "1"
capture survol-ligne
for dy in -400 300 -150; do
    $pilote molette 0 $dy $sx $sy; sleep 1
    verifie "après défilement ($dy) : un seul bouton ⋯" "$(plus)" "1"
done
capture survol-apres-defilement
$pilote survol 700 400; sleep 0.5
verifie "souris sortie de la liste : aucun bouton ⋯" "$(plus)" "0"
$pilote molette 0 -300 $sx $sy; sleep 1
$pilote survol 700 400; sleep 0.5
verifie "défilement puis sortie : aucun bouton ⋯" "$(plus)" "0"

# #14 : refermer le dossier de la page ouverte ne le rouvre pas ; ouvrir une autre page du dossier le rouvre.
$pilote molette 0 600 $sx $sy; sleep 1
open -a $app $sp3/Notes/Alpha.md; sleep 2
verifie "page de Notes ouverte : son dossier est déplié" "$(lignes Alpha)" "1"
$pilote clic-nom $id AXTextField Notes; sleep 1
verifie "dossier refermé par un clic" "$(lignes Alpha)" "0"
$pilote clic 700 400; sleep 0.5; $pilote taper 'x'; sleep 3
verifie "page enregistrée (modifiée) : le dossier reste fermé" "$(lignes Alpha)" "0"
sleep 2
verifie "2 s plus tard : toujours fermé, page toujours affichée" "$(lignes Alpha)/$($pilote texte $id | grep -c 'Texte alpha')" "0/1"
$pilote touche 3 cmd maj; sleep 1; $pilote taper 'Beta'; sleep 2; $pilote touche 36; sleep 1.5
verifie "ouvrir une autre page du dossier le rouvre" "$(lignes Beta)" "1"
capture dossier-rouvert

# RAM : un Space de 1 000 pages (10 dossiers de 100), au repos, puis tous les dossiers dépliés à l'écran.
m=$ici/travail/mille
for d in $(seq 1 10); do mkdir -p "$m/Dossier $d"; for p in $(seq 1 100); do print -n -- "Page $p du dossier $d." > "$m/Dossier $d/Page $p.md"; done; done
espace $m
sleep 6
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "RAM, Space de 1 000 pages : $f" | tee $sortie/ram.txt
capture 8-mille-pages
fin
