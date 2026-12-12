#!/bin/zsh
# Banc du parcours des types de pages, SUR LE SECOND MAC (0.8.0 : sur un grand Space où des fichiers changeaient sans
# arrêt, une dizaine de parcours tournaient ensemble, 889 % de CPU). Un Space de 20 000 fichiers (200 dossiers de
# 10 pages, dont une sur trois a un type, et 90 autres fichiers) ; pendant 60 s, une page, un fichier de code et des
# fichiers compilés changent toutes les 50 ms. Mesure le temps CPU de SuperDown pendant les écritures puis 15 s après,
# l'empreinte mémoire, et le nombre de fils qui parcourent le Space en même temps (`sample`), sans type choisi puis
# avec un type choisi. Compare SuperDown.app et, s'il est là, SuperDown-avant.app (une autre version copiée à côté).
# Écrit resultats/parcours/mesures.txt.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/parcours
rm -rf $sortie; mkdir -p $sortie
sp=$ici/travail/parcours
duree=${PARCOURS_DUREE:-60}

echo "Préparation du Space (20 000 fichiers)…"
rm -rf $sp; mkdir -p $sp
for d in {0..199}; do
    dir=$sp/Projet$d
    mkdir -p $dir/build $dir/src
    for p in {0..9}; do
        if (( p % 3 == 0 )); then print -r -- $'---\ntype: Type'$(( (d + p) % 7 ))$'\n---\n# Page '$p > $dir/Page$p.md
        else print -r -- "# Page $p du dossier $d" > $dir/Page$p.md; fi
    done
    for f in {0..59}; do print -r -- "let x$f = $f" > $dir/src/f$f.swift; done
    for f in {0..29}; do print -r -- "o$f" > $dir/build/o$f.o; done
done
echo "$(find $sp -type f | wc -l | tr -d ' ') fichiers, $(find $sp -name '*.md' | wc -l | tr -d ' ') pages"

ecrivain() { # écrit sans arrêt pendant $duree secondes
    local i=0 fin=$(( SECONDS + duree ))
    while (( SECONDS < fin )); do
        local d=$sp/Projet$(( i % 200 ))
        print -r -- "# Notes $i" > $d/Page1.md
        print -r -- "let y = $i" > $d/src/f$(( i % 60 )).swift
        print -r -- "n$i" > $d/build/n$(( i % 30 )).o
        rm -f $sp/Projet$(( (i + 100) % 200 ))/build/n$(( i % 30 )).o
        i=$(( i + 1 ))
        sleep 0.05
    done
}

secondes() { # temps CPU d'un processus, en secondes
    ps -o cputime= -p $1 | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'
}

fils_qui_parcourent() { # pid : nombre de fils qui sont dans PageTypeIndex.scan pendant 2 s d'échantillon
    sample $1 2 -file $sortie/sample.txt >/dev/null 2>&1
    awk '/^ +[0-9]+ Thread_/ { if (t && hit) n++; t = 1; hit = 0 } /PageTypeIndex.scan/ { hit = 1 } END { if (t && hit) n++; print n + 0 }' $sortie/sample.txt
}

mesure() { # nom de l'app, type choisi (vide : aucun)
    local app=$ici/$1.app
    local id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
    local version=$(defaults read $app/Contents/Info.plist CFBundleShortVersionString)
    local u=$(uuidgen) filtre=""
    [[ -n $2 ]] && filtre=",\"typeFilter\":\"$2\""
    local json="[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[]$filtre}]"
    pkill -x SuperDown; sleep 1
    defaults write $id welcomeDone -bool true
    defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    open $app --args -ApplePersistenceIgnoreState YES
    sleep 10
    local pid=$(pgrep -x SuperDown | head -1)
    [[ -n $pid ]] || { echo "$1 : l'app ne s'est pas ouverte" | tee -a $sortie/mesures.txt; return }
    local repos=$(secondes $pid)
    ecrivain &
    local w=$!
    sleep $(( duree / 2 ))
    local fils=$(fils_qui_parcourent $pid)
    cp $sortie/sample.txt $sortie/sample-$1-${2:-tous}.txt
    wait $w
    local pendant=$(secondes $pid)
    sleep 15
    local apres=$(secondes $pid)
    local f=$(footprint -p $pid --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
    local pic=$(footprint -p $pid --noCategories 2>/dev/null | grep -E "phys_footprint_peak:" | head -1 | sed 's/.*phys_footprint_peak: *//')
    local cpu=$(awk -v a=$repos -v b=$pendant -v d=$duree 'BEGIN { printf "%.0f", (b - a) / d * 100 }')
    local cpu2=$(awk -v a=$pendant -v b=$apres 'BEGIN { printf "%.0f", (b - a) / 15 * 100 }')
    echo "$1 ($version), ${2:-aucun type choisi} : CPU $cpu % pendant les écritures, $cpu2 % dans les 15 s après ; $fils fil(s) dans le parcours au milieu ; empreinte $f (pic $pic)" | tee -a $sortie/mesures.txt
    pkill -x SuperDown; sleep 1
}

for app in SuperDown-avant SuperDown; do
    [[ -d $ici/$app.app ]] || continue
    mesure $app ""
    mesure $app Type3
done
rm -rf $sp
# La copie « avant » a la même extension Finder que l'app du banc : laissée inscrite, elle fausse le banc reglages.
oublie_app $ici/SuperDown-avant.app
cat $sortie/mesures.txt
