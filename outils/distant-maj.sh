#!/bin/zsh
# Vraie mise à jour automatique, SUR LE SECOND MAC, depuis le serveur de publication (guide commun, chapitre 6) :
#   outils/distant-maj.sh installer [<app>] → copie build.noindex/SuperDown.app (la version publiée), ou <app> (par
#                                     exemple une version déjà publiée, décompressée), dans ~/superdown-maj du second Mac
#   outils/distant-maj.sh           → l'y lance : SuperDown › Check for Updates…, puis Install and Relaunch si une
#                                     version plus récente est en ligne ; rapporte la version avant / après
# À part des autres bancs : outils/distant.sh recopierait la dernière version compilée.
# Hôte choisi comme pour les bancs (outils/banc-hote.zsh : second Mac s'il est libre, sinon la VM ; BANC_HOTE pour
# forcer). L'essai se lance sur l'hôte de la dernière installation (build.noindex/banc/maj.hote), sauf BANC_HOTE.
set -euo pipefail
cd "${0:A:h}/.."
source outils/banc-hote.zsh
memo=build.noindex/banc/maj.hote
if [[ ${1:-} == installer ]]; then
    source_app=${2:-build.noindex/SuperDown.app}
    [[ -d $source_app && ${source_app:t} == SuperDown.app ]] || { echo "$source_app : pas une SuperDown.app."; exit 1 }
    choisir_hote
    mkdir -p build.noindex/banc && print -r -- "$hote $genre" > $memo
    swiftc -O -target arm64-apple-macosx26.0 -o build.noindex/banc/pilote outils/banc/pilote.swift
    ssh "$hote" "~/.local/bin/banc-verrou exec SuperDown \"installer maj\" -- zsh -c 'pkill -x SuperDown 2>/dev/null || true; rm -rf superdown-maj; mkdir -p superdown-maj'"
    rsync -a ${source_app%/} build.noindex/banc/pilote outils/banc/maj.zsh ${hote}:superdown-maj/
    ssh $hote "/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' superdown-maj/SuperDown.app/Contents/Info.plist"
    exit 0
fi
if [[ -z ${BANC_HOTE:-} && -s $memo ]]; then
    read -r hote genre < $memo
    echo "== Hôte de la dernière installation : $hote ($genre)"
    preparer_hote
else
    choisir_hote
fi
ssh "$hote" "test -d superdown-maj/SuperDown.app" || { echo "Rien d'installé sur $hote : lancer d'abord outils/distant-maj.sh installer."; exit 1; }
rsync -a outils/banc/maj.zsh ${hote}:superdown-maj/
echo "== Exécution de la mise à jour sur $hote (sous verrou partagé) =="
# Le code de sortie de l'essai est gardé, et les résultats sont rapatriés dans tous les cas (échec compris) : sans
# cela, `set -e` arrêtait le script avant le rsync dès que l'essai rendait autre chose que 0.
statut=0
ssh "$hote" "~/.local/bin/banc-verrou exec SuperDown \"maj\" -- caffeinate -dimsu zsh superdown-maj/maj.zsh" || statut=$?
mkdir -p build.noindex/banc/maj
rsync -a --delete ${hote}:superdown-maj/resultats/ build.noindex/banc/maj/ || {
    echo "Résultats non rapatriés de $hote:superdown-maj/resultats/"; (( statut != 0 )) || statut=1; }
# L'app essayée a la même extension Finder que celle des bancs : laissée inscrite, elle fausse le banc reglages.
# On la désinscrit et l'efface (un nouvel essai commence toujours par « installer »).
ssh "$hote" "pluginkit -r \$HOME/superdown-maj/SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex 2>/dev/null; \
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u \
    \$HOME/superdown-maj/SuperDown.app 2>/dev/null; rm -rf \$HOME/superdown-maj/SuperDown.app" || true
(( statut == 0 )) && echo "== Essai de mise à jour : réussite (résultats dans build.noindex/banc/maj)" \
    || echo "== Essai de mise à jour : ÉCHEC, code $statut (lire build.noindex/banc/maj/maj.txt)"
exit $statut
