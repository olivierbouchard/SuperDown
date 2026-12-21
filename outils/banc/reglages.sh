#!/bin/zsh
# Banc des réglages, SUR LE SECOND MAC : SuperDown › Settings… (⌘,) au format commun des apps du propriétaire
# (820 × 640, barre latérale fixe : General, Documents › Editor Spaces Viewers, SuperDown › Updates ; Q91, Q92),
# ses onglets lus par l'Accessibilité, une capture de chacun (resultats/reglages/). Depuis le gel de la 0.8.0 :
# Settings s'ouvre vite même sous charge, l'extension Finder s'active par l'interrupteur et « Open in SuperDown »
# apparaît au clic droit dans le Finder. L'extension et l'ouverture à la connexion sont remises comme avant le banc.
# Pas d'AppleScript : piloter le Finder par osascript fait apparaître une demande d'autorisation qui bloque le banc.
set -uo pipefail
source ${0:A:h}/commun.zsh
zmodload zsh/datetime
ext=$id.FinderSync
etat_ext() { # « + » activée, « - » désactivée : la copie de l'extension de l'app du banc
    pluginkit -m -v -i $ext | awk -v p="$app" 'index($0, p) {print substr($0, 1, 1)}' | head -1
}
# Une seule copie de l'extension doit être inscrite : celle de l'app du banc (ou aucune, juste après le rsync). Avec
# une autre copie de même version (SuperDown-avant.app des bancs parcours et grandspace…), pluginkit active l'autre
# et l'interrupteur de l'app du banc reste éteint.
autres=$(copies_extension | grep -v "^$app/")
verifie "une seule copie de l'extension Finder inscrite (sinon : oublie_app de commun.zsh sur les autres)" \
    "$(print -rn -- "$autres" | tr '\n' ' ')" ""
[[ -z $autres ]] || { fin; exit 1 }
ext_avant=$(etat_ext)
echo "Extension Finder avant le banc : ${ext_avant:-pas inscrite}"
sortie=$ici/resultats/reglages
rm -rf $sortie; mkdir -p $sortie $ici/travail
f=$ici/travail/reglages.md
print -n -- 'Une page.' > $f
ouvre $f
$pilote touche 43 cmd; sleep 2
verifie "⌘, ouvre les réglages" "$($pilote titre $id)" "SuperDown Settings"
verifie "taille 820 × 640 (+ barre de titre)" "$($pilote fenetres SuperDown | awk '$4 == 820 {print $4, $5 - 32}' | head -1)" "820 640"
verifie "onglets de la barre latérale, titres de groupe entre crochets" "$($pilote onglets $id | tr '\n' ' ')" \
    "General [Documents] Editor Spaces Viewers [SuperDown] Updates "
reglages() { # capture la fenêtre des réglages
    local w=$($pilote fenetres SuperDown | awk '$4 == 820 {print $1}' | head -1)
    [[ -n $w ]] && screencapture -x -o -l $w $sortie/$1.png
}
reglages 1-general
# Le nom de la page, dans la barre de titre, à droite de la barre latérale (200 points) ; rien au-dessus d'elle.
nom_de_page() { # rend les textes de la barre de titre des réglages
    local f=($($pilote fenetres SuperDown | awk '$4 == 820 {print $2, $3}' | head -1))
    $pilote cadres $id '*' | awk -v x=$f[1] -v y=$f[2] '$1 ~ /StaticText|Heading/ && $(NF-2) >= y && $(NF-2) < y + 32 {
        n = $2; for (i = 3; i <= NF - 4; i++) n = n " " $i; print n, ($(NF-3) >= x + 200 ? "à droite" : "à gauche") }' | sort -u | tr '\n' '|'
}
for onglet in General Editor Updates; do
    $pilote onglet $id $onglet; sleep 0.5
    verifie "nom de la page au-dessus du panneau : $onglet" "$(nom_de_page)" "$onglet à droite|"
done
$pilote onglet $id General; sleep 0.5
# La fenêtre se déplace encore par sa barre de titre, à gauche comme à droite (une vue SwiftUI dessous peut avaler le clic).
place_reglages() { $pilote fenetres SuperDown | awk '$4 == 820 {print $2, $3}' | head -1 }
for dx in 150 500; do
    p=($(place_reglages))
    $pilote glisser $((p[1] + dx)) $((p[2] + 16)) $((p[1] + dx + 40)) $((p[2] + 46)); sleep 0.7
    verifie "barre de titre des réglages (à $dx points du bord) : la fenêtre se déplace" \
        "$(q=($(place_reglages)); (( q[1] - p[1] > 20 && q[2] - p[2] > 10 )) && echo oui || echo "$p → $q")" "oui"
done
textes() { print -n '|'; $pilote ax $id AXStaticText | tr '\n' '|' }
verifie "General : langue" "$(textes | grep -o '|Language|' | head -1)" "|Language|"
$pilote onglet $id Editor; sleep 1; reglages 2-editor
verifie "Editor : taille du texte" "$(textes | grep -o '|Text Size|')" "|Text Size|"
verifie "General sans la taille du texte" "$($pilote onglet $id General; sleep 1; textes | grep -c '|Text Size|')" "0"
$pilote onglet $id Spaces; sleep 1; reglages 3-spaces
$pilote onglet $id Viewers; sleep 1; reglages 3b-viewers
verifie "Viewers : les six familles" "$($pilote ax $id AXCheckBox | tr '\n' '|')" "Images|PDF|Office Documents|Video and Audio|Text and Code|Mermaid Diagrams|"
verifie "Viewers : toutes cochées d'office" "$(for i in 1 2 3 4 5 6; do $pilote valeur $id AXCheckBox "#$i"; done | tr -d '\n')" "111111"
$pilote presse $id AXCheckBox '#2'; sleep 0.5
verifie "Viewers : décocher PDF le retient" "$(defaults read $id disabledViewers | tr -d ' \n()')" "pdf"
$pilote presse $id AXCheckBox '#2'; sleep 0.5
verifie "Viewers : recocher PDF" "$(defaults read $id disabledViewers | tr -d ' \n()')" ""
$pilote presse $id AXCheckBox '#1'; sleep 0.5
verifie "Viewers : décocher Images le retient" "$(defaults read $id disabledViewers | tr -d ' \n()')" "images"
$pilote presse $id AXCheckBox '#1'; sleep 0.5
verifie "Viewers : recocher Images" "$(defaults read $id disabledViewers | tr -d ' \n()')" ""
$pilote onglet $id Updates; sleep 1; reglages 4-updates
t=$(textes)
for nom in "Check for updates" "Notify me when a new version is available" "Last checked" Version \
           "$(defaults read $app/Contents/Info.plist CFBundleShortVersionString)"; do
    verifie "Updates : $nom" "$([[ $t == *"|$nom|"* ]] && echo oui)" "oui"
done
verifie "Updates : chaque jour d'office" "$($pilote valeur $id AXPopUpButton '#1')" "Every day"
# L'état des notifications donné par macOS, et le bouton qui va avec. Jamais « Allow Notifications… » : la question de macOS
# resterait à l'écran de cet ordinateur.
boutons() { $pilote ax $id AXButton | grep -xE 'Allow Notifications…|Open System Settings|Send Test Notification' | tr '\n' '|' }
case $t in
    *"|Notifications are not allowed yet.|"*) attendu="Allow Notifications…|" ;;
    *"|Notifications are turned off for SuperDown in System Settings.|"*) attendu="Open System Settings|" ;;
    *"|Notifications are allowed.|"*) attendu="Send Test Notification|" ;;
    *"|Notifications are allowed, but macOS does not show them on screen.|"*) attendu="Send Test Notification|Open System Settings|" ;;
    *) attendu="un des quatre états" ;;
esac
verifie "Updates : état des notifications et son bouton" "$(boutons)" "$attendu"
if [[ $attendu == Send* ]]; then
    $pilote presse $id AXButton "Send Test Notification"; sleep 2
    screencapture -x $sortie/4b-notification-essai.png
    verifie "Updates : essai envoyé sans erreur, état inchangé" "$(boutons)" "$attendu"
elif [[ $attendu == Open* ]] && ! pgrep -x "System Settings" >/dev/null; then
    $pilote presse $id AXButton "Open System Settings"; sleep 4
    screencapture -x $sortie/4b-reglages-systeme.png
    verifie "Updates : System Settings s'ouvre" "$(pgrep -x 'System Settings' >/dev/null && echo oui)" "oui"
    pkill -x "System Settings"; sleep 1
    open -a $app; sleep 1
fi

# General : Appearance. Le fond de la page (fenêtre du document, 900 points de large) suit le réglage, lu au
# lancement ou changé dans les réglages ; en clair, le blanc à peine cassé #F8F8F7.
page() { # capture la page et rend la couleur de son fond, en bas à droite
    local w=$($pilote fenetres SuperDown | awk '$4 == 900 {print $1}' | head -1)
    screencapture -x -o -l $w $sortie/$1.png; $pilote pixel $sortie/$1.png 0.9 0.9
}
proche() { # couleur obtenue, attendue : écart de 4 au plus par canal (conversion des couleurs de la capture)
    local i; for i in 1 3 5; do (( ${$(( 16#${1[i,i+1]} - 16#${2[i,i+1]} ))#-} <= 4 )) || { echo $1; return }; done; echo $2
}
sombre() { [[ $1 == [0-3]* ]] && echo sombre || echo "clair ($1)" }
defaults write $id appearance light; ouvre $f
verifie "Appearance Light au lancement : fond #F8F8F7" "$(proche $(page 5-clair) F8F8F7)" "F8F8F7"
defaults write $id appearance dark; ouvre $f
verifie "Appearance Dark au lancement : fond sombre" "$(sombre $(page 6-sombre))" "sombre"
$pilote touche 43 cmd; sleep 2
t=$(textes)
for nom in Appearance "App Icon" "Open SuperDown when you log in" "Show Other Files" "Show Hidden Files" "Show “Open in SuperDown” in Finder"; do
    verifie "General : $nom" "$([[ $t == *"|$nom|"* ]] && echo oui)" "oui"
done
boutons() { print -n '|'; $pilote ax $id AXButton | tr '\n' '|'; }
verifie "General : bouton Make SuperDown the Default présent" "$([[ $(boutons) == *'|Make SuperDown the Default for .md Files|'* || $t == *'|SuperDown is the default app for .md files|'* ]] && echo oui)" "oui"
$pilote presse $id AXPopUpButton '#2'; sleep 1; $pilote presse $id AXMenuItem Light; sleep 1
verifie "Appearance Light dans les réglages : fond #F8F8F7 tout de suite" "$(proche $(page 7-clair-en-direct) F8F8F7)" "F8F8F7"
verifie "réglage enregistré" "$(defaults read $id appearance)" "light"
$pilote presse $id AXPopUpButton '#3'; sleep 1; $pilote presse $id AXMenuItem Dark; sleep 1
verifie "App Icon Dark enregistré" "$(defaults read $id appIconStyle)" "dark"
reglages 8-general-rempli
# Interrupteurs lus hors du fil principal (Q27) : grisés tant que macOS n'a pas répondu, puis utilisables.
login="#1"  # l'interrupteur n'a pas de nom pour l'Accessibilité
pret() { [[ $($pilote actif $id AXCheckBox $1) == 1 ]] }
vaut() { [[ $($pilote valeur $id AXCheckBox $1)$($pilote actif $id AXCheckBox $1) == ${2}1 ]] }
attends 10 pret $login
login_avant=$($pilote valeur $id AXCheckBox $login)
verifie "ouverture à la connexion : état lu" "$([[ $login_avant == [01] ]] && echo oui)" "oui"
inverse=$(( 1 - ${login_avant:-0} ))
$pilote presse $id AXCheckBox $login; attends 10 vaut $login $inverse
verifie "ouverture à la connexion changée ($login_avant → $inverse)" "$($pilote valeur $id AXCheckBox $login)" "$inverse"
$pilote presse $id AXCheckBox $login; attends 10 vaut $login $login_avant
verifie "ouverture à la connexion remise ($login_avant)" "$($pilote valeur $id AXCheckBox $login)" "$login_avant"
verifie "Show Other Files désactivé d'office" "$($pilote valeur $id AXCheckBox '#2')" "0"
verifie "Show Hidden Files désactivé d'office" "$($pilote valeur $id AXCheckBox '#3')" "0"
defaults delete $id appearance; defaults delete $id appIconStyle

# Editor : largeur, police, correcteur, ponctuation typographique.
$pilote onglet $id Editor; sleep 1
t=$(textes)
for nom in Width Font "Text Size" "Load Remote Images" "Check spelling while typing" "Smart quotes and dashes" \
           "Save automatically on network volumes" "Save code and plain text automatically"; do
    verifie "Editor : $nom" "$([[ $t == *"|$nom|"* ]] && echo oui)" "oui"
done
verifie "correcteur activé d'office" "$($pilote valeur $id AXCheckBox '#1')" "1"
verifie "ponctuation typographique désactivée d'office" "$($pilote valeur $id AXCheckBox '#2')" "0"
verifie "images distantes : In Spaces d'office (Q115)" "$($pilote valeur $id AXPopUpButton '#4')" "In Spaces"
verifie "enregistrement automatique sur le réseau désactivé d'office" "$($pilote valeur $id AXCheckBox '#3')" "0"
verifie "enregistrement automatique du code désactivé d'office" "$($pilote valeur $id AXCheckBox '#4')" "0"
$pilote presse $id AXPopUpButton '#2'; sleep 1; $pilote presse $id AXMenuItem Serif; sleep 1
verifie "police Serif enregistrée" "$(defaults read $id font)" "serif"
reglages 9-editor-rempli
$pilote touche 13 cmd; sleep 1   # ⌘W ferme les réglages

# View › Full Width : coché ou non, il change le réglage global (et la page, à regarder sur les captures).
verifie "Full Width décoché d'office" "$($pilote coche $id View 'Full Width')" ""
$pilote menu $id View "Full Width" >/dev/null; sleep 1
verifie "View › Full Width l'active" "$(defaults read $id fullWidth)/$($pilote coche $id View 'Full Width')" "1/✓"
capture 10-pleine-largeur-serif
$pilote menu $id View "Full Width" >/dev/null; sleep 1
verifie "View › Full Width le désactive" "$(defaults read $id fullWidth)" "0"

# Frappe : guillemets droits d'office ; typographiques une fois le réglage activé, et « " » + espace en début de
# bloc donne toujours une citation.
ouvre $f
$pilote taper '\n"oui" -- non'; sleep 1.5
verifie "guillemets droits d'office" "$(cat $f)" $'Une page.\n\n"oui" -- non'
$pilote touche 43 cmd; sleep 2; $pilote onglet $id Editor; sleep 1
$pilote presse $id AXCheckBox '#2'; sleep 1; $pilote touche 13 cmd; sleep 1
$pilote taper '\n"oui" -- non\n" cite'; sleep 1.5
verifie "guillemets typographiques une fois activés ; citation" "$(cat $f)" $'Une page.\n\n"oui" -- non\n\n“oui” — non\n\n> cite'
capture 11-ponctuation
defaults delete $id font; defaults delete $id fullWidth; defaults delete $id smartPunctuation

# Spaces : deux Spaces déclarés dans les préférences ; A était ouvert, sur une page d'un sous-dossier.
sa=$ici/travail/space-a; sb=$ici/travail/space-b
rm -rf $sa $sb; mkdir -p $sa/Projet $sb
print -n -- 'A' > $sa/Accueil.md; print -n -- 'p' > $sa/Projet.md; print -n -- 't' > $sa/Projet/Tâche.md
cp $ici/../docs/document.pdf $sa/document.pdf 2>/dev/null || print -n -- 'pdf' > $sa/document.pdf
print -n -- 'B' > $sb/Bienvenue.md
ua=$(uuidgen); ub=$(uuidgen)
lance() { # relance l'app sur les Spaces déclarés
    pkill -x SuperDown; sleep 1
    open $app --args -ApplePersistenceIgnoreState YES; sleep 4
}
pkill -x SuperDown; sleep 1
json="[{\"id\":\"$ua\",\"root\":{\"path\":\"$sa\"},\"externals\":[],\"expanded\":[],\"lastPage\":\"$sa/Projet/Tâche.md\"},{\"id\":\"$ub\",\"root\":{\"path\":\"$sb\"},\"externals\":[],\"expanded\":[]}]"
defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $ua
defaults write $id launchSpace $ub
tout() { print -n '|'; $pilote ax $id '*' | tr '\n' '|' }
lance
t=$(tout)
verifie "When SuperDown opens = toujours B : seule la fenêtre de B" \
    "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$([[ $t == *'|Bienvenue|'* && $t != *'|Accueil|'* ]] && echo B)" "1/B"
defaults delete $id launchSpace
defaults write $id SuperDownOpenSpaces -array $ua   # B, ouvert à l'instant, serait rouvert lui aussi
lance
t=$(tout)
verifie "d'office : les derniers Spaces rouverts (A seul)" \
    "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$([[ $t == *'|Accueil|'* && $t != *'|Bienvenue|'* ]] && echo A)" "1/A"
$pilote place $id 80 60 1100 720; sleep 0.5
$pilote touche 43 cmd; sleep 2; $pilote onglet $id Spaces; sleep 1
t=$(textes)
for nom in space-a space-b "Main Folder" "Other Folders" "When SuperDown opens" "New pages (⌘N) go"; do
    verifie "Spaces : $nom" "$([[ $t == *"|$nom|"* ]] && echo oui)" "oui"
done
reglages 12-spaces
$pilote ecris $id AXTextField '#1' 'Mon Space'; $pilote touche 36; sleep 1
verifie "renommer depuis les réglages (space.json)" "$(grep -c '"Mon Space"' $sa/.superdown/space.json 2>/dev/null)" "1"
verifie "la barre latérale suit" "$($pilote touche 13 cmd; sleep 1; t=$(tout); [[ $t == *'|Mon Space|'* ]] && echo oui)" "oui"
$pilote touche 43 cmd; sleep 2; $pilote onglet $id Spaces; sleep 1
$pilote presse $id AXPopUpButton '#2'; sleep 1; $pilote presse $id AXMenuItem "At the top of the Space"; sleep 1
verifie "New pages go : en haut du Space (enregistré)" "$(defaults read $id newPagePlacement)" "top"
reglages 13-spaces-rempli
$pilote touche 13 cmd; sleep 1
$pilote clic 700 400; sleep 0.5; $pilote touche 45 cmd; sleep 1.5
verifie "⌘N depuis Projet/Tâche : la page va en haut du Space" \
    "$([[ -f $sa/Untitled.md && ! -f $sa/Projet/Untitled.md ]] && echo oui)" "oui"
capture 14-nouvelle-page-en-haut

# General › Show Other Files : cocher la case fait apparaître document.pdf dans la barre latérale d'un Space jamais réglé.
noms_barre() { $pilote ax $id AXTextField | grep -cx -- "$1"; }
verifie "Space jamais réglé : document.pdf absent d'office" "$(noms_barre document.pdf)" "0"
$pilote touche 43 cmd; sleep 2; $pilote onglet $id General; sleep 1
$pilote presse $id AXCheckBox '#2'; sleep 1
verifie "cocher Show Other Files dans les réglages enregistre" "$(defaults read $id showOtherFiles 2>/dev/null || echo 0)" "1"
$pilote touche 13 cmd; sleep 1
verifie "document.pdf apparaît tout de suite dans la barre latérale" "$(noms_barre document.pdf)" "1"
$pilote touche 43 cmd; sleep 2; $pilote onglet $id General; sleep 1
$pilote presse $id AXCheckBox '#2'; sleep 1
$pilote touche 13 cmd; sleep 1
verifie "décocher Show Other Files le retire" "$(noms_barre document.pdf)" "0"

defaults delete $id newPagePlacement; defaults delete $id SuperDownSpaces; defaults delete $id SuperDownOpenSpaces; defaults delete $id showOtherFiles 2>/dev/null || true

# Gel de la 0.8.0 : Settings s'ouvre en moins de 2 s même quand tous les cœurs sont occupés.
reglages_ouverts() { $pilote fenetres SuperDown | awk '$4 == 820' | grep -q . }
ouvre_reglages() { # ⌘, puis secondes jusqu'à la fenêtre des réglages (« 60+ » au-delà de 60)
    local debut=$EPOCHREALTIME fin=$(( SECONDS + 60 ))
    $pilote touche 43 cmd
    until reglages_ouverts; do (( SECONDS < fin )) || { echo 60+; return }; sleep 0.1; done
    printf '%.1f\n' $(( EPOCHREALTIME - debut ))
}
ouvre $f
for i in $(seq 14); do taskpolicy -c utility zsh -c 'while :; do :; done' & done
sleep 2
t=$(ouvre_reglages)
pkill -f 'while :; do :; done'; sleep 1
verifie "Settings ouverts en moins de 2 s sous charge ($t s)" "$([[ $t != 60+ ]] && (( t < 2 )) && echo oui)" "oui"
finder="#4"
attends 15 pret $finder
reglages 15-general-sous-charge

# Extension Finder : l'interrupteur l'active (pluginkit « + »), le clic droit sur un .md la montre, puis l'interrupteur
# l'éteint (« - ») ; à la fin, l'état d'avant le banc.
verifie "interrupteur Finder conforme à pluginkit" "$($pilote valeur $id AXCheckBox $finder)" "$([[ $ext_avant == + ]] && echo 1 || echo 0)"
if [[ $($pilote valeur $id AXCheckBox $finder) == 0 ]]; then
    $pilote presse $id AXCheckBox $finder; attends 15 vaut $finder 1
fi
verifie "interrupteur Finder allumé et utilisable" "$($pilote valeur $id AXCheckBox $finder)$($pilote actif $id AXCheckBox $finder)" "11"
verifie "pluginkit : extension activée" "$(etat_ext)" "+"
reglages 16-finder-allume
$pilote touche 13 cmd; sleep 1
mkdir -p $ici/travail/finder; cp $f $ici/travail/finder/Essai.md
open -R $ici/travail/finder/Essai.md; sleep 3   # fenêtre du Finder, fichier sélectionné
read -r _ _ x y l h <<< "$($pilote cadres com.apple.finder AXTextField | grep -m1 'Essai.md')"
if [[ -n ${h:-} ]]; then
    cx=$(( x + l / 2 )); cy=$(( y + h / 2 ))
    $pilote clic $cx $cy; sleep 1; $pilote clic-droit $cx $cy; sleep 2
    screencapture -x -R $(( cx - 10 )),$(( cy - 10 )),420,560 $sortie/17-clic-droit-finder.png
    verifie "clic droit dans le Finder : « Open in SuperDown »" "$($pilote articles com.apple.finder | grep -cx 'Open in SuperDown')" "1"
    $pilote touche 53; sleep 0.5
    [[ $($pilote titre com.apple.finder) == finder ]] && $pilote touche 13 cmd; sleep 0.5   # ferme la fenêtre ouverte par le banc
else
    verifie "clic droit dans le Finder : Essai.md trouvé" "" "oui"
fi
open -a $app; sleep 1
$pilote touche 43 cmd; sleep 1; attends 15 pret $finder
$pilote presse $id AXCheckBox $finder; attends 15 vaut $finder 0
verifie "interrupteur Finder éteint" "$($pilote valeur $id AXCheckBox $finder)$($pilote actif $id AXCheckBox $finder)" "01"
verifie "pluginkit : extension désactivée" "$(etat_ext)" "-"
if [[ $ext_avant == + ]]; then
    $pilote presse $id AXCheckBox $finder; attends 15 vaut $finder 1
    verifie "extension Finder remise comme avant le banc (activée)" "$(etat_ext)" "+"
fi
$pilote touche 13 cmd; sleep 1

# Q34 : une autre copie de SuperDown (comme une vieille copie dans Downloads, ici de version plus haute pour que
# pluginkit l'élise à coup sûr) fournit le menu du Finder. L'interrupteur suit ce que montre le Finder (la copie élue),
# une ligne nomme l'autre copie, et l'interrupteur change bien le menu du Finder sans ouvrir System Settings.
copie=$ici/SuperDown-copie.app
appex_copie=$copie/Contents/PlugIns/SuperDownFinderSync.appex
pkill -x SuperDown; sleep 1
oublie_app $copie; cp -R $app $copie
for pl in $copie/Contents/Info.plist $appex_copie/Contents/Info.plist; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion 999999" -c "Set :CFBundleShortVersionString 99.0" $pl
done
# Signature locale en gardant les droits : sans le bac à sable (app-sandbox), PlugInKit refuse l'extension.
for b in $appex_copie $copie; do codesign --force --sign - --preserve-metadata=entitlements,identifier,flags $b 2>/dev/null; done
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R $copie
pluginkit -a $appex_copie; sleep 2
elue=$(pluginkit -m -v -i $ext | awk -F'\t' '/\.appex/ {print $NF}')
verifie "deux copies : pluginkit élit l'autre copie (version plus haute)" "$elue" "$appex_copie"
if [[ $elue == $appex_copie ]]; then
    pluginkit -e use -i $ext; sleep 1
    pkill -x "System Settings" 2>/dev/null
    ouvre $f
    $pilote touche 43 cmd; sleep 1; attends 15 pret $finder
    verifie "deux copies : interrupteur allumé comme le menu du Finder" "$($pilote valeur $id AXCheckBox $finder)" "1"
    verifie "deux copies : la ligne nomme l'autre copie" "$(textes | grep -o 'Another copy of SuperDown at [^|]*')" \
        "Another copy of SuperDown at ~/superdown-banc/SuperDown-copie.app provides the Finder menu."
    reglages 18-deux-copies
    $pilote presse $id AXCheckBox $finder; attends 15 vaut $finder 0
    verifie "deux copies : éteindre éteint le menu du Finder (copie élue « - »)" \
        "$($pilote valeur $id AXCheckBox $finder)$(pluginkit -m -i $ext | cut -c1-1)" "0-"
    $pilote presse $id AXCheckBox $finder; attends 15 vaut $finder 1
    verifie "deux copies : rallumer le rallume (« + »)" \
        "$($pilote valeur $id AXCheckBox $finder)$(pluginkit -m -i $ext | cut -c1-1)" "1+"
    verifie "deux copies : System Settings ne s'est pas ouvert" "$(pgrep -x 'System Settings' >/dev/null && echo ouvert)" ""
    $pilote touche 13 cmd; sleep 1
fi
pkill -x SuperDown; sleep 1
oublie_app $copie
pluginkit -e $([[ $ext_avant == + ]] && echo use || echo ignore) -i $ext
verifie "copie d'essai désinscrite : seule l'app du banc reste" "$(copies_extension | grep -cv "^$app/")" "0"
fin
