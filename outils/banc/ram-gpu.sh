#!/bin/zsh
# Variante du banc `ram` avec le dessin des calques par la carte graphique (`NSViewCanUseGPUAcceleration` à true, que
# l'app enregistre à false, décision Q30) : mêmes mesures, écrites dans resultats/ram-gpu. Essai pour la décision Q46.
set -uo pipefail
ici=${0:A:h:h}
id=$(defaults read $ici/SuperDown.app/Contents/Info.plist CFBundleIdentifier)
defaults write $id NSViewCanUseGPUAcceleration -bool true
zsh $ici/banc/ram.sh; code=$?
defaults delete $id NSViewCanUseGPUAcceleration
rm -rf $ici/resultats/ram-gpu; mv $ici/resultats/ram $ici/resultats/ram-gpu
exit $code
