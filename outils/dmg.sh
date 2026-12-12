#!/usr/bin/env zsh
# Fabrique build.noindex/distribution/SuperDown-<version>.dmg à partir de build.noindex/SuperDown.app, sur le modèle du DMG de
# Une autre app : fenêtre Finder mise en page, fond clair avec les trois étapes peintes (glisser dans
# Applications, copier la commande xattr, la coller dans le Terminal), flèche entre l'app et Applications,
# et command.txt pour copier la commande (le texte d'un fond n'est pas sélectionnable).
#   outils/dmg.sh                → avec la mise en page gardée dans Distribution/dmg/DS_Store
#   outils/dmg.sh --mise-en-page → la refait sans le Finder (Distribution/dmg/mise-en-page.py, rien à l'écran) et la garde
# Différence avec Une autre app : la mise en page (le .DS_Store du volume) est posée une fois et gardée dans le
# dépôt, au lieu de piloter le Finder à chaque fabrication. Elle ne vaut que pour le volume « SuperDown » et
# l'image .background/fond.tiff : ne changer ni l'un ni l'autre sans la refaire.
set -euo pipefail
cd "${0:A:h}/.."

app=build.noindex/SuperDown.app
modele=Distribution/dmg
volume=SuperDown
[[ -d $app ]] || { echo "$app manquant : lancer d'abord outils/compiler.sh"; exit 1 }
codesign --verify --deep --strict $app
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $app/Contents/Info.plist)
mkdir -p build.noindex/distribution
sortie=build.noindex/distribution/SuperDown-$version.dmg

if [[ ! -f $modele/fond.tiff ]]; then
    (cd $modele && swift fond.swift && tiffutil -cathidpicheck fond.png fond@2x.png -out fond.tiff)
fi

scene=$(mktemp -d)
# Image de travail hors du dossier personnel : le Finder garde son chemin dans la mise en page (.DS_Store).
ecriture=/tmp/superdown-mise-en-page.dmg
trap 'rm -rf "$scene" $ecriture' EXIT
ditto $app $scene/SuperDown.app
ln -s /Applications $scene/Applications
mkdir $scene/.background
cp $modele/fond.tiff $scene/.background/fond.tiff
print 'xattr -dr com.apple.quarantine /Applications/SuperDown.app' > $scene/command.txt

if [[ ${1:-} == --mise-en-page ]]; then
    # Sans le Finder (recette du guide des apps Swift, Q220) : l'image est montée cachée (-nobrowse, rien à l'écran)
    # et le .DS_Store est écrit par Distribution/dmg/mise-en-page.py ; marche aussi par SSH.
    # Un volume homonyme déjà monté ferait désigner le mauvais disque par l'alias du fond.
    for v in /Volumes/$volume(N) /Volumes/"$volume "*(N); do hdiutil detach "$v" -force >/dev/null 2>&1 || true; done
    hdiutil create -quiet -srcfolder $scene -volname $volume -fs HFS+ -format UDRW -ov $ecriture
    monte=$(hdiutil attach $ecriture -readwrite -noverify -noautoopen -nobrowse | awk -F'\t' '/Apple_HFS/{print $NF}')
    [[ $monte == /Volumes/$volume ]] || { echo "montage échoué ou mauvais point de montage : $monte"; exit 1 }
    uv run --quiet --with ds-store==1.3.3 --with mac-alias==2.2.3 python3 $modele/mise-en-page.py $monte $modele/DS_Store \
        || { hdiutil detach $monte >/dev/null; exit 1 }
    hdiutil detach $monte >/dev/null
    # Aucun chemin de compte, sous aucune forme (« /Users/x », « Users/x » d'un signet, « Users:x: » d'un alias).
    if grep -aq -E -e "Users[/:]" -e "mise-en-page" $modele/DS_Store; then
        echo "La mise en page contient un chemin personnel : refusée."; rm -f $modele/DS_Store; exit 1
    fi
    echo "Mise en page gardée : $modele/DS_Store"
fi

[[ -f $modele/DS_Store ]] || { echo "Pas de mise en page : lancer outils/dmg.sh --mise-en-page"; exit 1 }
cp $modele/DS_Store $scene/.DS_Store
# Construit depuis le dossier de préparation, jamais en convertissant l'image montée en écriture : elle
# contiendrait .fseventsd et .Trashes, visibles avec ⌘⇧. (piège vécu sur une autre app).
hdiutil create -quiet -srcfolder $scene -volname $volume -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov $sortie
hdiutil verify -quiet $sortie
echo "DMG : $sortie ($(du -h $sortie | cut -f 1))"
