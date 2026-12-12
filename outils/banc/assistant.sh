#!/bin/zsh
# Banc de l'assistant de premier lancement, SUR LE SECOND MAC : préférences remises à zéro, l'app lancée comme la
# première fois, pilotée par l'Accessibilité (resultats/assistant/). « Documents » est un dossier de travail
# (-SuperDownDocumentsFolder) : rien n'est créé dans le vrai dossier Documents du second Mac.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/assistant
rm -rf $sortie; mkdir -p $sortie
docs=$ici/travail/documents
tout() { print -n '|'; $pilote ax $id '*' | tr '\n' '|' }
remise() { # comme une installation neuve
    pkill -x SuperDown; sleep 1
    rm -rf $docs; mkdir -p $docs
    for k in welcomeDone welcomeStep SuperDownSpaces SuperDownOpenSpaces font fullWidth; do defaults delete $id $k 2>/dev/null; done
}
lance() {
    open $app --args -ApplePersistenceIgnoreState YES -SuperDownDocumentsFolder $docs; sleep 4
}
assistant() { # capture la fenêtre de l'assistant (580 points de large)
    local w=$($pilote fenetres SuperDown | awk '$4 == 580 {print $1}' | head -1)
    [[ -n $w ]] && screencapture -x -o -l $w $sortie/$1.png
}

remise; lance
verifie "premier lancement : l'assistant seul, sans document vide" \
    "$($pilote titre $id)/$($pilote fenetres SuperDown | wc -l | tr -d ' ')" "Welcome to SuperDown/1"
verifie "taille 580 × 472" "$($pilote fenetres SuperDown | awk '{print $4, $5}' | head -1)" "580 472"
verifie "étape 1 sur 3, avec la langue" "$(t=$(tout); [[ $t == *'|Step 1 of 3|'* && $t == *'|Language|'* ]] && echo oui)" "oui"
assistant 1-bienvenue
$pilote presse $id AXButton Continue; sleep 1
verifie "Continue : étape 2, nouveau dossier proposé d'office" \
    "$(t=$(tout); [[ $t == *'|Step 2 of 3|'* ]] && echo oui)/$($pilote valeur $id AXRadioButton '#1')" "oui/1"
assistant 2-premier-space

# Relance en cours de route : l'assistant reprend à son étape.
pkill -x SuperDown; sleep 1; lance
verifie "relance : reprise à l'étape 2" "$(t=$(tout); [[ $t == *'|Step 2 of 3|'* ]] && echo oui)" "oui"
$pilote presse $id AXButton Continue; sleep 1
verifie "étape 3 sur 3" "$(t=$(tout); [[ $t == *'|Step 3 of 3|'* ]] && echo oui)" "oui"
$pilote presse $id AXRadioButton Serif; sleep 1
verifie "police Serif choisie" "$(defaults read $id font 2>/dev/null)" "serif"
assistant 3-allure
$pilote presse $id AXButton Done; sleep 3
f="$docs/SuperDown/Getting Started.md"
verifie "Done : dossier SuperDown et page Getting Started créés" "$(head -c 21 $f 2>/dev/null)" "Welcome to SuperDown."
verifie "Done : la fenêtre du Space, ouverte sur la page" \
    "$($pilote fenetres SuperDown | wc -l | tr -d ' ')/$(t=$(tout); [[ $t == *'|Getting Started|'* ]] && echo oui)" "1/oui"
verifie "assistant marqué fait" "$(defaults read $id welcomeDone)" "1"
capture 4-space-de-depart
avant=$(md5 -q $f)
pkill -x SuperDown; sleep 1; lance
verifie "lancement suivant : pas d'assistant, le Space rouvert" \
    "$($pilote fenetres SuperDown | awk '$4 == 580' | wc -l | tr -d ' ')/$(t=$(tout); [[ $t == *'|Getting Started|'* ]] && echo oui)" "0/oui"
verifie "page de départ intacte (jamais réécrite)" "$(md5 -q $f)" "$avant"

# SuperDown › Welcome to SuperDown… le rouvre ; avec des Spaces, les garder est proposé d'office.
$pilote menu $id SuperDown "Welcome to SuperDown…" >/dev/null; sleep 1.5
verifie "rouvert par le menu, à l'étape 1" "$(t=$(tout); [[ $t == *'|Step 1 of 3|'* ]] && echo oui)" "oui"
$pilote presse $id AXButton Continue; sleep 1
verifie "Spaces déjà là : « Keep my current Spaces » d'office" "$($pilote ax $id AXRadioButton | head -1)/$($pilote valeur $id AXRadioButton '#1')" "Keep my current Spaces/1"
assistant 5-rouvert
$pilote presse $id AXButton "Skip Setup"; sleep 1

# Skip Setup au premier lancement : rien de créé, un document vide comme un lancement ordinaire.
remise; lance
$pilote presse $id AXButton "Skip Setup"; sleep 2
verifie "Skip Setup : assistant fait, rien de créé" "$(defaults read $id welcomeDone)/$(ls $docs | wc -l | tr -d ' ')" "1/0"
verifie "Skip Setup : un document vide ouvert" "$($pilote titre $id)" "Untitled"
for k in welcomeDone welcomeStep SuperDownSpaces SuperDownOpenSpaces font fullWidth; do defaults delete $id $k 2>/dev/null; done
defaults write $id welcomeDone -bool true
fin
