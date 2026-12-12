#!/bin/zsh
# Banc de la fenêtre de Space (en cartes), SUR LE SECOND MAC : le document de test (14 Ko) puis le document long
# (140 Ko), ouverts dans une fenêtre de Space de 1 100 × 760 (jusqu'au 2026-11-10, il comparait Standard et Cards) :
# - RAM (footprint) 12 s après l'ouverture, puis en fin de séance (défilement et frappe), avec le pic ;
# - fluidité : images composées pendant un défilement continu, délai touche → image pendant la frappe (sonde `images`).
# Deux tours. Résultats : resultats/ram-space/mesures.txt.
set -uo pipefail
if [[ $(sysctl -n kern.hv_vmm_present 2>/dev/null) == 1 ]]; then
    echo "Banc ram-space refusé : cette machine est une VM ; la RAM se mesure seulement sur le second Mac."; exit 1
fi
source ${0:A:h}/commun.zsh
images=$ici/images
sortie=$ici/resultats/ram-space
rm -rf $sortie; mkdir -p $sortie
res=$sortie/mesures.txt
tours=${TOURS:-2}
sauvegarde=$(mktemp /tmp/superdown-preferences.XXXXXX)
defaults export $id "$sauvegarde"
retablir() { pkill -x SuperDown || true; defaults import $id "$sauvegarde"; rm -f "$sauvegarde"; }
trap retablir EXIT
defaults write $id NSAutomaticSpellingCorrectionEnabled -bool false
defaults write $id NSAutomaticTextCompletionEnabled -bool false
defaults write $id appearance light
note() { print -r -- "$@" | tee -a $res; }
empreinte() { footprint -p SuperDown --noCategories 2>/dev/null | grep -E "$1:" | head -1 | sed "s/.*$1: *//"; }
secondes() { ps -o cputime= -p $1 2>/dev/null | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'; }

sp=$ici/travail/ram-space
lance() { # document
    pkill -x SuperDown || true; sleep 1
    # Un Space neuf par mesure : la page tapée la fois d'avant ne compte pas.
    rm -rf $sp; mkdir -p $sp/Notes
    cp $1 $sp/page.md
    print -rn -- 'Une autre page.' > $sp/Notes/Autre.md
    local u=$(uuidgen)
    local json="[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[\"node:$sp/Notes\"],\"lastPage\":\"$sp/page.md\"}]"
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    open $app --args -ApplePersistenceIgnoreState YES
    sleep 3
    $pilote place $id 100 60 1100 760; sleep 1
    local f=($($pilote fenetres SuperDown | awk '$4 == 1100' | head -1))
    w=$f[1]; wx=$f[2]; wy=$f[3]; wl=$f[4]; wh=$f[5]
    tx=$(( wx + 250 + (wl - 250) / 2 )); ty=$(( wy + wh / 2 ))
    sd=$(pgrep -x SuperDown | head -1)
}

note "Banc ram-space, $(date '+%Y-%m-%d %H:%M'), $(sw_vers -productVersion), SuperDown $(defaults read $app/Contents/Info.plist CFBundleShortVersionString)"
for tour in $(seq $tours); do
    for doc in document-test document-long; do
        for style in cartes; do
            lance $ici/docs/$doc.md
            sleep 9   # 12 s après le lancement, comme le banc ram
            ouverture="$(empreinte phys_footprint) (pic $(empreinte phys_footprint_peak))"
            $pilote clic $tx $(( wy + 160 )); sleep 0.5
            c0=$(secondes $sd)
            defile=$($images defile $w 8 $tx $ty)
            c1=$(secondes $sd)
            $pilote molette 0 100000 $tx $ty; sleep 0.5
            $pilote clic $tx $(( wy + 160 )); sleep 0.5
            frappe=$($images frappe $w 40)
            seance="$(empreinte phys_footprint) (pic $(empreinte phys_footprint_peak))"
            note "tour $tour · $doc · $style : ouverture $ouverture ; fin de séance $seance"
            note "    défilement : $defile cpu_superdown=$(awk -v a=$c0 -v b=$c1 'BEGIN { printf "%.0f", (b - a) / 8 * 100 }')%"
            note "    frappe : $frappe"
            [[ $tour == 1 && $doc == document-long ]] && capture fenetre-space
        done
    done
done
pkill -x SuperDown || true
echo "Terminé : $res"
