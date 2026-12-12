#!/usr/bin/env bash
# Génère le projet Xcode (XcodeGen) et compile SuperDown. L'appli sort dans build.noindex/SuperDown.app,
# sans rien installer ni lancer. Usage : outils/compiler.sh [Debug|Release]   (Release par défaut)
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Release}"
[ -f Local.xcconfig ] || { echo "Local.xcconfig manque : copier Local.example.xcconfig (voir README.md)."; exit 1; }
outils/recuperer-xcodegen.sh >/dev/null
outils/xcodegen/bin/xcodegen generate --quiet
# Tout est en « .noindex » : Spotlight ignore la copie de développement ; seule /Applications/SuperDown.app apparaît.
derived=build.noindex/derived.noindex
# Aucun chemin de ce dossier (donc aucun nom de compte) dans l'app compilée : Swift (-file-prefix-map) et le C des
# paquets (-fmacro-prefix-map) y écrivent sinon le chemin des sources (messages d'erreur, #file, __FILE__), et la
# table de débogage celui des fichiers intermédiaires : elle est retirée (STRIP_STYLE=debugging, comme `strip -S` ;
# les noms des fonctions restent pour les rapports de plantage). Passés en ligne de commande, ces réglages valent
# aussi pour les paquets. outils/publier.sh refuse une app qui contient encore ce chemin.
xcodebuild -project SuperDown.xcodeproj -scheme SuperDown -configuration "$config" -derivedDataPath $derived \
  -quiet build OTHER_SWIFT_FLAGS="\$(inherited) -file-prefix-map $PWD=." \
  OTHER_CFLAGS="\$(inherited) -fmacro-prefix-map=$PWD=." \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging
rm -rf build.noindex/SuperDown.app
# Déplacée, pas copiée : Xcode inscrit sa copie auprès de macOS (Spotlight, « Open With ») quelques secondes après
# la compilation, et le Mac montrait deux SuperDown. Il la recrée à la compilation suivante.
mv "$derived/Build/Products/$config/SuperDown.app" build.noindex/SuperDown.app
codesign --verify --deep --strict build.noindex/SuperDown.app
echo "build.noindex/SuperDown.app ($config) : $(codesign -dvv build.noindex/SuperDown.app 2>&1 | grep -E "^Authority=" | head -1)"
