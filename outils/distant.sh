#!/bin/zsh
# Lance les bancs de SuperDown sur le SECOND MAC, pour ne pas occuper l'ordinateur du propriétaire.
#   outils/distant.sh          → tous les bancs (outils/banc/*.sh), sauf `defilement` (~3 min, avant une publication)
#                                 ni `parcours` et `grandspace` (~6 et ~12 min, quand le parcours des types ou la barre change)
#                                 ni `ram-space` (~4 min, RAM et fluidité de la fenêtre de Space)
#   outils/distant.sh ram      → celui-là
#   outils/distant.sh captures → les captures du README (jamais avec les autres ; voir outils/banc/captures.sh)
# L'hôte est choisi par l'outil commun `choisir-hote` du guide des apps Swift (décisions Q52 à Q54) : le second Mac
# s'il est libre, sinon la VM macOS du MacBook (jamais démarrée par le script). Le banc `ram` ne tourne jamais sur la VM.
# L'alias SSH du second Mac : SUPERDOWN_BANC_HOTE, ou la première ligne de outils/banc-hote.local (non versionné).
# Forcer un hôte : BANC_HOTE=vm, BANC_HOTE=mini (ou un alias SSH). Guide : GUIDE_APPS_SWIFT (défaut ~/Documents/Code/GuideAppsSwift).
# L'app est compilée et signée ICI (outils/compiler.sh), sans rien installer ni lancer sur cet ordinateur.
# Résultats rapatriés dans build.noindex/banc/<banc>/.
set -euo pipefail
cd "${0:A:h}/.."
tous=(${(f)"$(ls outils/banc/*.sh | xargs -n1 basename | sed 's/\.sh$//' | grep -vxE 'defilement|parcours|grandspace|ram-space|captures')"})
bancs=(${@:-$tous})
source outils/banc-hote.zsh
# Seul le banc `ram` demandé : la VM est refusée d'emblée. Avec d'autres bancs, `ram` est sauté sur la VM.
if [[ ${#bancs} == 1 && $bancs[1] == ram ]]; then choisir_hote --sans-vm; else choisir_hote; fi
sautes=()
if [[ $genre == vm && ${bancs[(Ie)ram]} -gt 0 ]]; then
    bancs=(${bancs:#ram}); sautes=(ram)
    echo "Banc ram refusé sur la VM (la RAM se mesure seulement sur le second Mac) : sauté."
fi
[[ ${SANS_COMPILER:-} == 1 ]] || outils/compiler.sh Release | tail -1
mkdir -p build.noindex/banc/docs
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/pilote outils/banc/pilote.swift
# Sonde de fluidité du banc `ram-space` (images composées par ScreenCaptureKit).
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/images outils/banc/images.swift
# Capture de la fenêtre et de ce qui s'ouvre par-dessus (menu « / ») en une image.
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/composer outils/banc/composer.swift
# Document de test « images » : 20 photos de 12 Mpx générées (rien de personnel) et 5 tableaux (décision 0.3.0, point 12).
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/photos outils/banc/photos.swift
build.noindex/banc/photos build.noindex/banc/docs/images 20
# Image de test de l'ajustement de l'aperçu (cadre rouge visible sur les quatre côtés si elle est ajustée).
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/cadre outils/banc/cadre.swift
build.noindex/banc/cadre build.noindex/banc/docs/cadre.png
# PDF de test des visionneuses : 40 pages.
swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/pdf outils/banc/pdf.swift
build.noindex/banc/pdf build.noindex/banc/docs/document.pdf 40
cp markdowneditor/recherches/ram/document-test.md build.noindex/banc/docs/
for i in $(seq 10); do cat markdowneditor/recherches/ram/document-test.md; done > build.noindex/banc/docs/document-long.md
ssh $hote "mkdir -p superdown-banc/banc"
rsync -a --delete build.noindex/SuperDown.app ${hote}:superdown-banc/
rsync -a --delete build.noindex/banc/docs ${hote}:superdown-banc/
rsync -a --delete outils/banc/ ${hote}:superdown-banc/banc/
rsync -a build.noindex/banc/pilote build.noindex/banc/images build.noindex/banc/composer ${hote}:superdown-banc/
echecs=()
for b in $bancs; do
    echo "== $b sur $hote (sous verrou partagé)"
    if ssh "$hote" "~/.local/bin/banc-verrou exec SuperDown \"banc $b\" -- caffeinate -dimsu zsh superdown-banc/banc/$b.sh" > build.noindex/banc/$b.log 2>&1; then tail -5 build.noindex/banc/$b.log
    else tail -15 build.noindex/banc/$b.log; echecs+=$b; fi
    rm -rf build.noindex/banc/$b
    rsync -a ${hote}:superdown-banc/resultats/$b build.noindex/banc/ 2>/dev/null || true
done
(( ${#sautes} )) && echo "SAUTÉ sur la VM : ${sautes[*]}"
(( ${#echecs} )) && { echo "ÉCHEC : ${echecs[*]} (sur $hote)"; exit 1 }
echo "OK : ${#bancs} banc(s) sur $hote ($genre)"
