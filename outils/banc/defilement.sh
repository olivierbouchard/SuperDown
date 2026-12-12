#!/bin/zsh
# Banc défilement, SUR LE SECOND MAC : une page « titre / mot / image / texte » dans une fenêtre dont la hauteur change
# par petits pas, avec les barres de défilement classiques (Always) puis en surimpression (WhenScrolling).
# Autour de la hauteur où la barre apparaît, elle rebondissait (colonne, image et contenu changeaient à chaque passe) :
# « -[NSTextView layout] failed to converge » dans la sortie d'erreur de l'app. Résultats : resultats/defilement/.
# Le réglage « Show scroll bars » du Mac est remis comme avant à la fin.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/defilement
rm -rf $sortie; mkdir -p $sortie $ici/travail/defilement
cp $ici/docs/cadre.png $ici/travail/defilement/cadre.png
f=$ici/travail/defilement/page.md
print -n -- '# Titre\n\nUn mot.\n\n![cadre](cadre.png)\n\nAjout de texte après l image.\n' > $f
reglage_avant=$(defaults read -g AppleShowScrollBars 2>/dev/null || true)
restaure() {
    pkill -x SuperDown
    if [[ -n $reglage_avant ]]; then defaults write -g AppleShowScrollBars $reglage_avant
    else defaults delete -g AppleShowScrollBars 2>/dev/null; fi
}
trap restaure EXIT

for style in Always WhenScrolling; do
    defaults write -g AppleShowScrollBars $style
    pkill -x SuperDown; sleep 1
    erreurs=$sortie/stderr-$style.log
    # Lancée directement (et non par « open ») pour garder sa sortie d'erreur.
    nohup $app/Contents/MacOS/SuperDown $f -ApplePersistenceIgnoreState YES >/dev/null 2>$erreurs &
    sleep 4
    $pilote place $id 120 80 760 640; sleep 1
    : > $sortie/pas-$style.txt
    # Hauteur de fenêtre croissante puis décroissante : la barre doit apparaître une seule fois par sens.
    for h in $(seq 520 3 760) $(seq 760 -3 520); do
        $pilote place $id 120 80 760 $h; sleep 0.5
        barre=$($pilote cadres $id AXScrollBar | head -1 | awk '{print $(NF-1)}')
        print -r -- "$h barre=${barre:-aucune}" >> $sortie/pas-$style.txt
    done
    sleep 1
    # Bascules de la barre pendant le balayage (apparition ou disparition) : au plus une par sens.
    bascules=$(awk '{ if (NR > 1 && $2 != prec) n++; prec = $2 } END { print n + 0 }' $sortie/pas-$style.txt)
    # Barres en surimpression : la barre ne prend pas de place et n'est pas lue (seule la sortie d'erreur compte).
    [[ $style == Always ]] && verifie "$style : la barre bascule 2 fois (une par sens)" "$bascules" "2"
    verifie "$style : aucun « failed to converge »" "$(grep -c 'failed to converge' $erreurs)" "0"
    # Captures à regarder : juste avant et juste après la bascule, dans le sens croissant.
    h_bascule=$(awk 'NR > 1 && $2 != prec { print $1; exit } { prec = $2 }' $sortie/pas-$style.txt)
    if [[ -n $h_bascule ]]; then
        for d in -9 -3 0 3 9; do
            h=$((h_bascule + d))
            $pilote place $id 120 80 760 $h; sleep 1
            capture $style-$h
        done
    fi
    pkill -x SuperDown; sleep 1
done
fin
