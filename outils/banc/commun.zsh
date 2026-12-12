# Aides des bancs (sur le second Mac). ici = dossier superdown-banc.
ici=${0:A:h:h}
app=$ici/SuperDown.app
id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
# L'assistant de premier lancement est déjà passé (le banc assistant le remet à zéro).
defaults write $id welcomeDone -bool true
pilote=$ici/pilote
ok=0; ko=0
verifie() { # nom, obtenu, attendu
    if [[ "$2" == "$3" ]]; then echo "✓ $1"; ok=$((ok+1))
    else echo "✗ $1"; echo "  attendu : $(print -r -- "$3" | sed 's/$/⏎/' | tr -d '\n')"; echo "  obtenu  : $(print -r -- "$2" | sed 's/$/⏎/' | tr -d '\n')"; ko=$((ko+1)); fi
}
attends() { # secondes, commande… : relance la commande (toutes les 0,2 s) jusqu'à ce qu'elle réussisse ; 1 si le délai passe
    local fin=$(( SECONDS + $1 )); shift
    until "$@"; do (( SECONDS < fin )) || return 1; sleep 0.2; done
}
ouvre() { # fichier : ouvre SuperDown sur ce fichier, fenêtre placée, focus dans le texte
    pkill -x SuperDown; sleep 1
    # La correction automatique de macOS changerait les mots tapés vite (« premier » → « première »).
    defaults write $id NSAutomaticSpellingCorrectionEnabled -bool false
    defaults write $id NSAutomaticTextCompletionEnabled -bool false
    open -a $app $1 --args -ApplePersistenceIgnoreState YES
    sleep 3
    $pilote place $id 120 80 900 700; sleep 0.5
    $pilote clic 570 700; sleep 1
}
capture() { # nom
    local w=$($pilote fenetres SuperDown | head -1 | cut -d' ' -f1)
    [[ -n $w ]] && screencapture -x -o -l $w $sortie/$1.png
}
# Copies de l'extension Finder inscrites auprès de macOS (une par copie de l'app), un chemin d'.appex par ligne.
# Plusieurs copies de même version : pluginkit en choisit une au hasard, et l'interrupteur de l'app du banc se trompe.
copies_extension() { pluginkit -m -v -A -D -i $id.FinderSync | awk -F'\t' '/\.appex/ {print $NF}' }
oublie_app() { # chemin d'une copie de l'app : la désinscrire (extension et LaunchServices) puis l'effacer
    [[ -d $1 ]] || return 0
    pluginkit -r $1/Contents/PlugIns/SuperDownFinderSync.appex 2>/dev/null
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u $1 2>/dev/null
    rm -rf $1
}
fin() { pkill -x SuperDown; echo "$ok réussi(s), $ko échec(s)"; (( ko == 0 )) }
