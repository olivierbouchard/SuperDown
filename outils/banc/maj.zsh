#!/bin/zsh
# Lancé SUR LE SECOND MAC par outils/distant-maj.sh : SuperDown (~/superdown-maj/SuperDown.app) cherche une mise à
# jour (releases GitHub ; ancien serveur pour les versions d'avant la 0.8.53), l'installe et se relance. Captures et rapport dans ~/superdown-maj/resultats.
# Code de sortie : 0 si l'essai a réussi, 1 si une vérification a échoué (chaque échec est écrit « ÉCHEC : … » dans
# maj.txt). Il vient de `echec` seul : le dernier `pgrep` du script (qui rend 1 quand l'app a bien quitté) ne compte pas.
set -uo pipefail
ici=${0:A:h}
app=$ici/SuperDown.app; pilote=$ici/pilote; r=$ici/resultats
rm -rf $r; mkdir -p $r
id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $app/Contents/Info.plist }
pids() { pgrep -x SuperDown | tr '\n' ' ' | sed 's/ $//' }
echec=()
rate() { echo "ÉCHEC : $1" | tee -a $r/maj.txt; echec+=("$1"); }
avant=$(version)
echo "avant : $avant ($id)" | tee $r/maj.txt
defaults write $id welcomeDone -bool true
# Une préférence témoin : si la mise à jour change d'identifiant (version pont, Q225), elle doit se retrouver dans le
# domaine du nouvel identifiant.
temoin=$RANDOM$RANDOM
defaults write $id SuperDownEssaiTemoin -string $temoin
ancien_id=$id
pkill -x SuperDown; sleep 1
open $app --args -ApplePersistenceIgnoreState YES; sleep 5
$pilote menu $id SuperDown "Check for Updates…" >/dev/null; sleep 6
message=$($pilote ax $id AXStaticText | grep -E "is available|up to date|Could not|not installed" | head -1)
echo "message : $message" | tee -a $r/maj.txt
screencapture -x $r/proposition.png
if [[ $message == *"is available"* ]]; then
    pid_avant=$(pids)
    $pilote presse $id AXButton "Install and Relaunch" || rate "« Install and Relaunch » introuvable ou sans effet"
    for i in $(seq 1 90); do [[ $(version) != $avant ]] && break; sleep 1; done
    [[ $(version) != $avant ]] || rate "version inchangée ($avant) 90 s après l'installation"
    # La nouvelle version peut avoir un autre identifiant (Q225) : c'est lui que le pilote doit viser désormais.
    id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
    # La nouvelle version efface le dossier de la mise à jour en finissant son lancement (Updater.cleanUp). Relancée
    # (seul lancement de l'essai qui rouvre les fenêtres), elle peut d'abord attendre la question de macOS « …it
    # unexpectedly quit while reopening windows… » si la relance précédente a été tuée (pkill) au lieu de quitter :
    # tant qu'elle reste posée, rien n'est effacé. Notée et refusée (Don't Reopen), puis on attend l'effacement (30 s).
    restants() { ls $TMPDIR | grep -c superdown-update- }
    question=non
    for i in $(seq 1 30); do
        bouton=$($pilote ax $id AXButton 2>/dev/null | grep -E "^Don.{1,3}t Reopen$" | head -1)
        if [[ -n $bouton ]]; then
            question=oui; screencapture -x $r/question-reouverture.png
            $pilote presse $id AXButton "$bouton"
        fi
        [[ $(pids) != $pid_avant ]] && pgrep -x SuperDown >/dev/null && (( $(restants) == 0 )) && break
        sleep 1
    done
    # « L'app tourne » ne suffit pas : l'ancienne version, restée ouverte depuis son paquet remplacé, tourne aussi.
    pid_apres=$(pids)
    echo "processus : $pid_avant → ${pid_apres:-aucun}" | tee -a $r/maj.txt
    [[ $pid_apres != $pid_avant ]] || rate "même processus après la mise à jour ($pid_avant) : l'ancienne version tourne encore"
    [[ $pid_apres != *' '* ]] || rate "plusieurs SuperDown ouverts après la mise à jour ($pid_apres)"
    sleep 2
    screencapture -x $r/apres.png
    echo "après : $(version) ; SuperDown $(pgrep -x SuperDown >/dev/null && echo relancée || echo arrêtée)" | tee -a $r/maj.txt
    echo "question de macOS « reopen windows » à la relance : $question" | tee -a $r/maj.txt
    if codesign --verify --strict $app; then echo "signature de la nouvelle app : valide" | tee -a $r/maj.txt
    else rate "signature de la nouvelle app invalide"; fi
    echo "dossiers temporaires restants : $(restants)" | tee -a $r/maj.txt
    if [[ $id != $ancien_id ]]; then
        repris=$(defaults read $id SuperDownEssaiTemoin 2>/dev/null)
        echo "nouvel identifiant : $id ; préférences reprises : $([[ $repris == $temoin ]] && echo oui || echo non)" | tee -a $r/maj.txt
        [[ $repris == $temoin ]] || rate "préférences non reprises sous le nouvel identifiant"
        defaults delete $id SuperDownEssaiTemoin 2>/dev/null
    fi
    pgrep -x SuperDown >/dev/null || rate "SuperDown arrêtée après la relance"
    [[ $question == non ]] || rate "question de macOS « reopen windows » posée à la relance"
    (( $(restants) == 0 )) || rate "dossiers temporaires superdown-update- non effacés"
else
    # « up to date » compte aussi comme un échec : l'essai exige une vraie mise à jour (décision Q23).
    rate "aucune mise à jour proposée (message : ${message:-aucun})"
    $pilote presse $id AXButton OK 2>/dev/null
fi
# Quitter par le menu, pas pkill : tuée, l'app relancée ferait poser la question ci-dessus à la relance suivante.
$pilote menu $id SuperDown "Quit SuperDown" >/dev/null 2>&1
defaults delete $ancien_id SuperDownEssaiTemoin 2>/dev/null
for i in $(seq 1 10); do pgrep -x SuperDown >/dev/null || break; sleep 1; done
if pgrep -x SuperDown >/dev/null; then
    rate "SuperDown n'a pas quitté par le menu : arrêtée par pkill"; pkill -x SuperDown
fi
if (( ${#echec} == 0 )); then echo "RÉSULTAT : réussite" | tee -a $r/maj.txt; exit 0; fi
echo "RÉSULTAT : échec (${#echec} vérification(s))" | tee -a $r/maj.txt; exit 1
