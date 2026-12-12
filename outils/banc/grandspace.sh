#!/bin/zsh
# Banc d'un très grand Space, SUR LE SECOND MAC : il imite un dossier de code où des agents écrivent sans arrêt
# (~/Documents/Code : 150 000 éléments, 2 400 pages, des notes typées, des `.git`, des dossiers de compilation).
# 50 dépôts de ~2 700 fichiers (≈ 135 000 fichiers) ; pendant 60 s, des notes, du code, des objets compilés et des
# fichiers de `.git` changent toutes les 50 ms. Mesure, sans type choisi puis avec un type choisi : le gel à
# l'ouverture (le plus long silence de l'app aux requêtes d'accessibilité dans ses 20 premières secondes), le temps CPU
# pendant les écritures puis 15 s après, le nombre de fils qui parcourent le Space et l'empreinte mémoire.
# Compare SuperDown.app et, s'il est là, SuperDown-avant.app. Écrit resultats/grandspace/mesures.txt.
set -uo pipefail
source ${0:A:h}/commun.zsh
sortie=$ici/resultats/grandspace
rm -rf $sortie; mkdir -p $sortie
sp=$ici/travail/grandspace
duree=${GRAND_DUREE:-60}

echo "Préparation du Space…"
rm -rf $sp; mkdir -p $sp
for r in {0..49}; do
    d=$sp/Depot$r
    mkdir -p $d/.git/objects $d/build/obj $d/node_modules/lib $d/Sources/App $d/docs/memoire
    print -r -- "# Dépôt $r" > $d/README.md
    print -r -- "# Notes du dépôt $r" > $d/NOTES.md
    for p in {0..45}; do
        if (( p % 4 == 0 )); then print -r -- $'---\nname: note'$p$'\nmetadata:\n  type: Type'$(( (r + p) % 6 ))$'\n---\n# Note '$p > $d/docs/memoire/note$p.md
        else print -r -- "# Page $p" > $d/docs/page$p.md; fi
    done
    for f in {0..299}; do print -r -- "let x$f = $f" > $d/Sources/App/f$f.swift; done
    for f in {0..999}; do print -r -- "o" > $d/build/obj/o$f.o; done
    for f in {0..1299}; do print -r -- "m" > $d/node_modules/lib/m$f.js; done
    for f in {0..199}; do print -r -- "g" > $d/.git/objects/g$f; done
done
echo "$(find $sp -type f | wc -l | tr -d ' ') fichiers (dont .git), $(find $sp -name '.*' -prune -o -type f -print | wc -l | tr -d ' ') visibles, $(find $sp -name '*.md' | wc -l | tr -d ' ') pages"

ecrivain() { # écrit sans arrêt pendant $duree secondes, comme des agents au travail
    local i=0 fin=$(( SECONDS + duree ))
    while (( SECONDS < fin )); do
        local d=$sp/Depot$(( i % 50 ))
        print -r -- "# Notes $i" > $d/NOTES.md
        print -r -- "let y = $i" > $d/Sources/App/f$(( i % 300 )).swift
        print -r -- "n$i" > $d/build/obj/n$(( i % 40 )).o
        rm -f $sp/Depot$(( (i + 25) % 50 ))/build/obj/n$(( i % 40 )).o
        print -r -- "g$i" > $d/.git/objects/n$(( i % 20 ))
        i=$(( i + 1 ))
        sleep 0.05
    done
}

secondes() { ps -o cputime= -p $1 | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }' }

fils_qui_parcourent() {
    sample $1 2 -file $sortie/sample.txt >/dev/null 2>&1
    awk '/^ +[0-9]+ Thread_/ { if (t && hit) n++; t = 1; hit = 0 } /PageTypeIndex.scan/ { hit = 1 } END { if (t && hit) n++; print n + 0 }' $sortie/sample.txt
}

gel() { # id de l'app : « délai/silence » en secondes, pendant 20 s depuis le lancement : le délai jusqu'à la
        # première réponse rapide (< 0,25 s) aux requêtes d'accessibilité (lancement + ouverture du Space), et le plus
        # long silence entre deux réponses rapides ensuite
    perl -MTime::HiRes=time -e '
        my ($pilote, $id) = @ARGV; my $debut = time; my ($dernier, $max, $premier) = (undef, 0, -1);
        while (time - $debut < 20) {
            my $t = time; my $r = `$pilote titre $id 2>/dev/null`; my $d = time - $t;
            if ($r ne "" && $d < 0.25) { $premier = $t - $debut if $premier < 0; if (defined $dernier) { my $g = $t - $dernier; $max = $g if $g > $max } $dernier = time }
            select(undef, undef, undef, 0.05);
        }
        printf "%.1f s avant la première réponse, plus long silence ensuite %.1f s", $premier, $max;' $pilote $1
}

mesure() { # nom de l'app, type choisi (vide : aucun)
    local app=$ici/$1.app
    local id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
    local version=$(defaults read $app/Contents/Info.plist CFBundleShortVersionString)
    local u=$(uuidgen) filtre=""
    [[ -n $2 ]] && filtre=",\"typeFilter\":\"$2\""
    local json="[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[\"node:$sp/Depot0\",\"node:$sp/Depot1\"]$filtre}]"
    pkill -x SuperDown; sleep 1
    defaults write $id welcomeDone -bool true
    defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
    defaults write $id SuperDownSpaces -data $(print -rn -- $json | xxd -p | tr -d '\n')
    defaults write $id SuperDownOpenSpaces -array $u
    open $app --args -ApplePersistenceIgnoreState YES
    local g=$(gel $id)
    local pid=$(pgrep -x SuperDown | head -1)
    [[ -n $pid ]] || { echo "$1 : l'app ne s'est pas ouverte" | tee -a $sortie/mesures.txt; return }
    sleep 5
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
    echo "$1 ($version), ${2:-aucun type choisi} : ouverture : $g ; CPU $cpu % pendant les écritures, $cpu2 % dans les 15 s après ; $fils fil(s) dans le parcours au milieu ; empreinte $f (pic $pic)" | tee -a $sortie/mesures.txt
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
