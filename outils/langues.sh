#!/usr/bin/env bash
# Vérifie que chaque texte de l'interface a sa traduction française : L("…"), localized("…") et les articles de menu item("…")
# de l'app et des modules du paquet, chacun dans son fichier fr.lproj/Localizable.strings.
set -euo pipefail
cd "$(dirname "$0")/.."
manque=0; total=0
verifie() { # dossier des sources, fichier des traductions
  local cles
  cles=$( (grep -rhoE '(L|item|localized)\("([^"\\]|\\.)*"' "$1" || true) | sed -E 's/^(L|item|localized)\("//; s/"$//' | sort -u)
  plutil -lint -s "$2"
  while IFS= read -r cle; do
    # Vide, ou construite à la volée (« Heading \(n) ») : ses valeurs sont vérifiées ailleurs.
    [[ -z "$cle" || "$cle" == *'\('* ]] && continue
    total=$((total + 1))
    grep -qF "\"$cle\" =" "$2" || { echo "sans traduction ($1) : $cle"; manque=1; }
  done <<< "$cles"
}
verifie SuperDown SuperDown/Resources/fr.lproj/Localizable.strings
verifie SuperDownFinderSync SuperDownFinderSync/Resources/fr.lproj/Localizable.strings
for m in SuperDownEditor SuperDownSpace; do
  verifie Packages/SuperDownKit/Sources/$m Packages/SuperDownKit/Sources/$m/Resources/fr.lproj/Localizable.strings
done
[ $manque = 0 ] && echo "Traductions : $total textes, tous traduits."
exit $manque
