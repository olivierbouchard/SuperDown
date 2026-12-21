#!/bin/zsh
# Banc de la relance, SUR LE SECOND MAC (resultats/relance/) : « Relaunch Now » des réglages, la même relance que celle
# d'une mise à jour (SuperDownSpace/Relauncher.swift). L'app doit vraiment changer de processus, même avec une feuille
# ouverte ; ne jamais perdre un texte pas enregistré ; et ne rien rouvrir plus tard si la personne a annulé.
# Au passage, les réglages en clair, en anglais puis en français (nom de la page au-dessus du panneau).
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/relance
rm -rf $sortie; mkdir -p $sortie $ici/travail
cles=(AppleLanguages appearance SuperDownSpaces SuperDownOpenSpaces SuperDownRecentSpaces launchSpace)
oublie() { local k; for k in $cles; do defaults delete $id $k 2>/dev/null; done }
oublie
defaults write $id appearance light
pid() { pgrep -x SuperDown | tr '\n' ' ' | sed 's/ $//' }
change() { local p=$(pid); [[ -n $p && $p != *' '* && $p != $1 ]] }  # un seul processus, et un autre que $1
arretee() { [[ -z $(pid) ]] }
# Les scripts de relance qui attendent la mort d'une app (aucun ne doit rester).
fantomes() { pgrep -f 'while kill -0' | wc -l | tr -d ' ' }
bouton() { $pilote ax $id AXButton 2>/dev/null | grep -E "$1" | head -1 }
question() { [[ -n $(bouton '^(Save|Save…)$') ]] }
reglages() { # capture la fenêtre des réglages
    local w=$($pilote fenetres SuperDown | awk '$4 == 820 {print $1}' | head -1)
    [[ -n $w ]] && screencapture -x -o -l $w $sortie/$1.png
}
langue() { # article du menu Language, puis « Relaunch Now » (« Relancer maintenant »)
    $pilote touche 43 cmd; sleep 1.5
    $pilote onglet $id "${3:-General}"; sleep 0.5
    $pilote presse $id AXPopUpButton '#1'; sleep 0.7; $pilote presse $id AXMenuItem "$1"; sleep 0.7
    $pilote presse $id AXButton "${2:-Relaunch Now}"
}

echo "== Relance simple, en anglais puis en français"
print -n -- 'Une page.' > $ici/travail/relance.md
ouvre $ici/travail/relance.md
avant=$(pid)
langue Français
attends 12 change $avant
verifie "Relaunch Now : un seul SuperDown, dans un nouveau processus" "$(change $avant && echo oui)" "oui"
sleep 2; $pilote touche 43 cmd; sleep 1.5
$pilote onglet $id Général; sleep 0.7; reglages 1-general-fr
verifie "réglages en français : nom de la fenêtre" "$($pilote titre $id)" "Réglages de SuperDown"
$pilote onglet $id "Mises à jour"; sleep 0.7; reglages 2-mises-a-jour-fr
avant=$(pid)
langue English "Relancer maintenant" Général
attends 12 change $avant
verifie "retour à l'anglais : nouveau processus" "$(change $avant && echo oui)" "oui"
sleep 2; $pilote touche 43 cmd; sleep 1.5
$pilote onglet $id General; sleep 0.7; reglages 3-general-en
$pilote onglet $id Updates; sleep 0.7; reglages 4-updates-en
verifie "aucun script de relance en attente" "$(fantomes)" "0"

echo "== Feuille sans conséquence ouverte (recherche d'un Space) : fermée, l'app se relance"
sa=$ici/travail/space-relance; rm -rf $sa; mkdir -p $sa; print -n -- 'A' > $sa/Accueil.md
ua=$(uuidgen); pkill -x SuperDown; sleep 1
defaults write $id SuperDownSpaces -data $(print -rn -- "[{\"id\":\"$ua\",\"root\":{\"path\":\"$sa\"},\"externals\":[],\"expanded\":[],\"lastPage\":\"$sa/Accueil.md\"}]" | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $ua
open $app --args -ApplePersistenceIgnoreState YES; sleep 4
$pilote touche 3 cmd maj; sleep 1; capture 5-recherche-ouverte
avant=$(pid)
langue "Same as macOS"
attends 12 change $avant
verifie "feuille de recherche ouverte : nouveau processus" "$(change $avant && echo oui)" "oui"

echo "== Question d'enregistrement ouverte : rien n'est forcé ni perdu"
pkill -x SuperDown; sleep 1; oublie; defaults write $id appearance light
f=$ici/travail/relance.txt; print -n -- 'avant' > $f
ouvre $f
$pilote taper 'TRAVAIL '; sleep 1; $pilote touche 13 cmd; attends 5 question
avant=$(pid); capture 6-question
verifie "⌘W sur un texte modifié : la question est posée" "$(question && echo oui)" "oui"
langue English
sleep 9
verifie "9 s plus tard : même processus, fichier intact, aucun script en attente" "$(pid)/$(cat $f)/$(fantomes)" "$avant/avant/0"
$pilote touche 13 cmd; sleep 1   # ferme les réglages : la question revient devant
screencapture -x $sortie/7-question-toujours-la.png
verifie "la question attend toujours" "$(question && echo oui)" "oui"
$pilote presse $id AXButton Cancel; attends 8 question; sleep 1
verifie "après la réponse, la relance reprend : macOS redemande avant de quitter" "$(question && echo oui)" "oui"
$pilote presse $id AXButton Cancel; sleep 7
verifie "annulée : même processus, fichier intact, aucun script en attente" "$(pid)/$(cat $f)/$(fantomes)" "$avant/avant/0"
$pilote touche 12 cmd; attends 5 question
$pilote presse $id AXButton "$(bouton '^Don.t Save$')"
attends 8 arretee; sleep 5
verifie "⌘Q plus tard : l'app quitte et ne se rouvre pas (pas de relance fantôme)" "$(arretee && echo oui)/$(fantomes)" "oui/0"

echo "== Question posée par la relance, réponse Save : enregistré, puis relancé"
defaults delete $id AppleLanguages 2>/dev/null
ouvre $f
$pilote taper 'TRAVAIL '; sleep 1
avant=$(pid)
langue English
attends 6 question; sleep 6; capture 8-question-de-la-relance
verifie "la relance attend la réponse, plus de 5 s" "$(pid)/$(question && echo oui)" "$avant/oui"
$pilote presse $id AXButton Save
attends 12 change $avant
verifie "Save : texte enregistré, nouveau processus" "$(grep -c TRAVAIL $f)/$(change $avant && echo oui)" "1/oui"
verifie "aucun script de relance en attente à la fin" "$(fantomes)" "0"
pkill -x SuperDown; sleep 1
oublie
fin
