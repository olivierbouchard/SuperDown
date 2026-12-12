#!/usr/bin/env zsh
# Fabrique les paquets à donner, avec l'app (signée « SuperDown Dev ») et Distribution/INSTALL.txt :
# - build.noindex/distribution/SuperDown-<version>.zip, pour les mises à jour automatiques ;
# - build.noindex/distribution/SuperDown-<version>.dmg, pour une première installation (outils/dmg.sh, modèle Carnet).
# INSTALL.txt reçoit l'adresse de téléchargement, la page des releases GitHub (github_depot= de
# outils/publication.local, non versionné, Q225), à la place de @TELECHARGEMENT@ ; sans elle, les lignes « Download »
# sont retirées.
set -euo pipefail
cd "${0:A:h}/.."
./outils/compiler.sh Release | tail -1
app=build.noindex/SuperDown.app
[[ "$(codesign -dvv $app 2>&1)" == *"Authority=SuperDown Dev"* ]] \
    || { echo "$app n'est pas signée « SuperDown Dev » : pas de mise à jour automatique possible."; exit 1 }
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $app/Contents/Info.plist)
dossier=build.noindex/distribution
rm -rf $dossier && mkdir -p $dossier/SuperDown
ditto $app $dossier/SuperDown/SuperDown.app
github_depot=
[[ -f outils/publication.local ]] && source outils/publication.local
if [[ -n $github_depot ]]; then
    sed "s|@TELECHARGEMENT@|https://github.com/$github_depot/releases/latest|g" Distribution/INSTALL.txt > $dossier/SuperDown/INSTALL.txt
else
    grep -v "@TELECHARGEMENT@" Distribution/INSTALL.txt > $dossier/SuperDown/INSTALL.txt
fi
[[ -d $dossier/SuperDown/SuperDown.app/Contents/PlugIns/SuperDownFinderSync.appex ]] \
    || { echo "Extension Finder Sync absente : distribution arrêtée."; exit 1 }
[[ -d $dossier/SuperDown/SuperDown.app/Contents/PlugIns/SuperDownQuickLook.appex ]] \
    || { echo "Extension Quick Look absente : distribution arrêtée."; exit 1 }
[[ -d $dossier/SuperDown/SuperDown.app/Contents/PlugIns/SuperDownThumbnail.appex ]] \
    || { echo "Extension des miniatures absente : distribution arrêtée."; exit 1 }
codesign --verify --deep --strict $dossier/SuperDown/SuperDown.app
ditto -c -k --norsrc --noextattr --noacl --keepParent $dossier/SuperDown $dossier/SuperDown-$version.zip
rm -rf $dossier/SuperDown
./outils/dmg.sh | tail -1
echo "Paquets : $dossier/SuperDown-$version.zip ($(du -h $dossier/SuperDown-$version.zip | cut -f1))," \
     "$dossier/SuperDown-$version.dmg ($(du -h $dossier/SuperDown-$version.dmg | cut -f1))"
