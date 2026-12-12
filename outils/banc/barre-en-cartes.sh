#!/bin/zsh
# Banc de la barre en cartes, SUR LE SECOND MAC. Depuis le 2026-11-10, toutes les fenêtres de Space sont en cartes (le
# style Standard et le réglage Sidebar Style sont retirés) :
# - au lancement, les anciennes clés (sidebarStyle, réglages de la maquette, largeur de l'ancienne barre) sont effacées ;
# - par apparence (clair, sombre) : la fenêtre (avec et sans page typée), plus de View › Show Sidebar, la roue dentée et
#   son menu, l'en-tête du Space (chevron à gauche, vrai clic qui replie puis déplie), la largeur de la carte (vrai
#   glisser, relue après relance), la recherche en cours (fond des résultats = celui de la carte), Settings sans le
#   réglage Sidebar Style.
# Captures dans resultats/barre-en-cartes/.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/barre-en-cartes
pkill -x TaskMail || true
pkill -x LowBrowser || true
rm -rf $sortie; mkdir -p $sortie $ici/travail/barre-en-cartes/Projets $ici/travail/barre-en-cartes/Notes
sauvegarde=$(mktemp /tmp/superdown-preferences.XXXXXX)
defaults export $id "$sauvegarde"
retablir() { pkill -x SuperDown || true; defaults import $id "$sauvegarde"; rm -f "$sauvegarde"; }
trap retablir EXIT
sp=$ici/travail/barre-en-cartes
print -rn -- '# Bienvenue

Un espace pour organiser les projets et les idées.

## En cours

- Préparer la prochaine réunion
- Relire les notes du projet
- Partager les idées avec l’équipe

La barre latérale permet de retrouver les documents du Space.' > $sp/Accueil.md
print -rn -- 'Prochaines étapes.' > $sp/Projets/Étapes.md
print -rn -- 'Une idée à conserver.' > $sp/Notes/Idées.md
u=$(uuidgen)
json="[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[\"node:$sp/Projets\",\"node:$sp/Notes\"],\"lastPage\":\"$sp/Accueil.md\"}]"
espace() { $pilote fenetres SuperDown | awk '$4 == 1280 {print $1}' | head -1; }
capture() { local w=$(espace); [[ -n $w ]] && screencapture -x -o -l $w "$sortie/$1.png"; }
reglages() { local w=$($pilote fenetres SuperDown | awk '$4 == 620 {print $1}' | head -1); [[ -n $w ]] && screencapture -x -o -l $w "$sortie/$1.png"; }
barre_visible() { $pilote ax $id AXTextField | grep -Fxq -- Notes; }
en_cartes() { $pilote ax $id AXButton | grep -Fxq -- 'Space Settings' && echo cartes || echo standard; }
sombre() { [[ $1 == [0-3]* ]] && echo sombre || echo "clair ($1)"; }
lance() { # apparence : relance SuperDown sur le Space du banc, fenêtre de 1 280 × 720
    pkill -x SuperDown || true; sleep 1
    defaults write $id appearance $1
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    open $app --args -ApplePersistenceIgnoreState YES
    sleep 5
    local pid=$(pgrep -x SuperDown | head -1)
    [[ $(ps -p "$pid" -o comm=) == "$app/Contents/MacOS/SuperDown" ]] || { print -u2 -- "Mauvaise app lancée"; exit 1; }
    $pilote place $id 80 60 1280 720
    sleep 2
}

# 1. Anciennes clés : effacées au premier lancement ; la fenêtre est en cartes même si l'ancien choix était Standard.
print -rn -- 'Plan du projet.' > $sp/Projets/Plan.md
defaults write $id sidebarStyle standard
defaults write $id SuperDownEssaiBarreFlottante -bool false
defaults write $id SuperDownEssaiRepli -string A
defaults write $id "NSSplitView Subview Frames SuperDownSpaceSplit" -array "0, 0, 240, 720, NO, NO"
lance light
verifie "en cartes malgré l'ancien choix Standard" "$(en_cartes)" "cartes"
pkill -x SuperDown; sleep 1
# Le code de retour, pas le message : macOS 27 dit « Could not find key », les versions d'avant « does not exist ».
absente() { defaults read $id $1 >/dev/null 2>&1 && echo présente || echo absente; }
for cle in sidebarStyle SuperDownEssaiBarreFlottante SuperDownEssaiRepli "NSSplitView Subview Frames SuperDownSpaceSplit"; do
    verifie "clé effacée au lancement : $cle" "$(absente $cle)" "absente"
done

for apparence in light dark; do
  for typage in avec sans; do
    if [[ $typage == avec ]]; then print -rn -- $'---\ntype: Projet\n---\nPlan du projet.' > $sp/Projets/Plan.md
    else print -rn -- 'Plan du projet.' > $sp/Projets/Plan.md; fi
    defaults delete $id cardsSidebarWidth 2>/dev/null
    lance $apparence
    barre_visible || { print -u2 -- "La carte latérale n'est pas ouverte au lancement : $apparence $typage"; exit 1; }
    verifie "$apparence $typage : en cartes" "$(en_cartes)" "cartes"
    if $pilote ax $id AXButton | grep -Fq 'Show Sidebar'; then print -u2 -- "Un bouton de barre latérale reste dans la barre du haut : $apparence"; exit 1; fi
    if [[ $typage == sans ]]; then capture ${apparence}-cards-sans-type; continue; fi
    capture ${apparence}-cards
    # Plus d'article View › Show Sidebar (aucune fenêtre n'a de barre à replier).
    verifie "$apparence : pas d'article View › Show Sidebar" "$($pilote menu-actif $id View 'Show Sidebar' 2>&1 | grep -c introuvable)" "1"
    $pilote ouvre-menu $id View; sleep 1
    screencapture -x -o -R 270,0,230,260 "$sortie/${apparence}-menu-view.png"
    $pilote touche 53; sleep 1
    $pilote clic-nom $id AXButton 'Space Settings'; sleep 1
    fen=($($pilote fenetres SuperDown | awk '$4 == 1280' | head -1))
    screencapture -x -o -R ${fen[2]},${fen[3]},400,${fen[5]} "$sortie/${apparence}-cards-menu.png"
    $pilote touche 53; sleep 1
    # L'en-tête du Space (souris dessus : ··· +), recadré sur le haut de la carte latérale ; son chevron est à gauche.
    # Un texte non modifiable (AXStaticText) ; le sous-titre de la fenêtre porte le même nom, plus haut, dans la barre de titre.
    entete=($($pilote cadres $id AXStaticText | awk '$2 == "barre-en-cartes" && $4 > 60 + 70 {print $3, $4, $5, $6; exit}'))
    verifie "$apparence : en-tête du Space trouvé" "${#entete}" "4"
    if (( ${#entete} == 4 )); then
        $pilote survol $(( entete[1] + 40 )) $(( entete[2] + entete[4] / 2 )); sleep 1
        screencapture -x -o -R ${fen[2]},${fen[3]},260,220 "$sortie/${apparence}-cards-entete.png"
        # Vrai clic sur le chevron de l'en-tête : dans la colonne des chevrons des dossiers (lue par l'Accessibilité), à la
        # hauteur de l'en-tête. L'arbre d'Accessibilité de l'app ne liste pas ce bouton-là (seulement ceux des dossiers) :
        # c'est le repli de la section qui prouve qu'il est là et qu'il marche.
        col=($($pilote cadres $id AXDisclosureTriangle | head -1 | awk '{print $(NF-3), $(NF-1)}'))
        verifie "$apparence : colonne des chevrons à gauche du titre" "$(( ${#col} == 2 && col[1] + col[2] <= entete[1] + 2 ))" "1"
        if (( ${#col} == 2 )); then
            cx=$(( col[1] + col[2] / 2 )); cy=$(( entete[2] + entete[4] / 2 ))
            $pilote clic $cx $cy; sleep 1
            verifie "$apparence : clic sur le chevron de l'en-tête, section repliée" "$(barre_visible && echo visible || echo repliée)" "repliée"
            screencapture -x -o -R ${fen[2]},${fen[3]},260,220 "$sortie/${apparence}-cards-entete-replie.png"
            $pilote clic $cx $cy; sleep 1
            verifie "$apparence : nouveau clic, section dépliée" "$(barre_visible && echo visible || echo repliée)" "visible"
        fi
        $pilote survol 1000 400; sleep 0.5
    fi
    # Largeur de la carte latérale : un vrai glisser de l'espace entre les cartes (+80 pt), puis relance.
    # La liste lue par l'Accessibilité déborde de 1 pt de chaque côté de la carte : on compare des écarts.
    largeur_barre() { $pilote cadres $id AXOutline | head -1 | awk '{print $(NF-1)}'; }
    verifie "$apparence : aucune largeur retenue au départ (224 pt d'office)" "$(defaults read $id cardsSidebarWidth 2>/dev/null)" ""
    avant=$(largeur_barre)
    capture ${apparence}-cards-largeur-224
    fen=($($pilote fenetres SuperDown | awk '$4 == 1280' | head -1))
    gx=$(( fen[2] + 10 + 224 + 5 )); gy=$(( fen[3] + 400 ))
    $pilote survol $gx $gy; sleep 0.5
    $pilote glisser $gx $gy $(( gx + 80 )) $gy; sleep 1
    verifie "$apparence : glisser de 80 pt" "$(largeur_barre)" "$(( avant + 80 ))"
    verifie "$apparence : largeur retenue" "$(defaults read $id cardsSidebarWidth)" "304"
    lance $apparence
    verifie "$apparence : largeur relue après relance" "$(largeur_barre)" "$(( avant + 80 ))"
    capture ${apparence}-cards-largeur-304
    defaults delete $id cardsSidebarWidth; lance $apparence
    # La recherche avec du texte : ⇧⌥⌘F, puis on tape. Le fond sous les résultats est celui de la carte (Q59).
    $pilote touche 3 cmd maj opt; sleep 1; $pilote taper 'plan'; sleep 2
    capture ${apparence}-cards-recherche
    fond=$($pilote pixel $sortie/${apparence}-cards-recherche.png 0.09 0.75)
    carte=$($pilote pixel $sortie/${apparence}-cards.png 0.09 0.75)
    echo "  fond sous les résultats : $fond (carte sans recherche : $carte)"
    if [[ $apparence == dark ]]; then verifie "sombre : résultats sur fond sombre" "$(sombre $fond)" "sombre"; fi
    verifie "$apparence : résultats sur le fond de la carte" "$fond" "$carte"
    $pilote touche 53; sleep 1
    # Settings › General : plus de réglage Sidebar Style.
    $pilote touche 43 cmd; sleep 2
    verifie "$apparence : plus de réglage Sidebar Style" "$($pilote ax $id AXPopUpButton | grep -c 'Sidebar Style')" "0"
    verifie "$apparence : ni de texte Sidebar Style" "$($pilote ax $id AXStaticText | grep -c 'Sidebar Style')" "0"
    reglages ${apparence}-settings
    $pilote touche 13 cmd; sleep 1
  done
done
echo "Résultat : $ok bon(s), $ko raté(s). Captures : $sortie"
(( ko == 0 ))
