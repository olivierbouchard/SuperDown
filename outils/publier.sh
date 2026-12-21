#!/usr/bin/env zsh
# Publie une nouvelle version de SuperDown. Les mises à jour automatiques et les téléchargements passent par les
# releases du dépôt public GitHub (Q225) :
#   outils/publier.sh 0.2.1 $'Fixed the thing.\nNew setting for the other thing.'
# Les notes sont **obligatoires** : en anglais, une ligne par changement, écrites pour les gens qui utilisent l'app.
# Elles vont dans Distribution/site/changelog.json, dans la release et dans le manifeste (la fenêtre « SuperDown x is
# available »).
# 1. vérifications (tests, traductions) ; 2. version dans Config/Version.xcconfig, changelog, commit « Version x » ;
# 3. l'app signée « SuperDown Dev », en zip et en DMG (outils/distribuer.sh), fouillée (outils/fouiller-app.py :
# aucun motif privé, aucun chemin personnel) ; 4. empreinte SHA-256 et latest.json ; 5. étiquette v<version>, push,
# release Gitea privée ; 6. dépôt public GitHub : un commit, l'étiquette et la release avec le zip, le DMG et
# latest.json (outils/release-github.sh, Q223).
# L'app lit le manifeste à https://github.com/<github_depot>/releases/latest/download/latest.json : ce doit être
# SUPERDOWN_UPDATE_URL de Local.xcconfig, sinon la publication s'arrête avant tout changement.
# Dans outils/publication.local, non versionné (modèle : outils/publication.example) : github_depot, github_auteur, et
# la forge Gitea. Pont (Q225) : si serveur=, racine= et adresse= y sont aussi, l'ancien serveur de publication reçoit
# encore cette version (zip, DMG et son propre manifeste), pour les apps installées qui le lisent encore.
# La sécurité n'est pas dans le serveur mais dans l'app : elle n'installe que ce qui est signé par le même
# certificat qu'elle (Packages/SuperDownKit/Sources/SuperDownCore/Updates.swift).
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?usage : outils/publier.sh <version> "<notes : une ligne par changement>"}
notes=${2:?les notes de version sont obligatoires : une ligne par changement, en anglais}
[[ -f outils/publication.local ]] || { echo "outils/publication.local manque (modèle : outils/publication.example)."; exit 1 }
source outils/publication.local
: ${github_depot:?github_depot= manque dans outils/publication.local}
: ${github_auteur:?github_auteur= manque dans outils/publication.local}
serveur=${serveur:-}
if [[ -n $serveur ]]; then
    : ${racine:?racine= manque dans outils/publication.local} ${adresse:?adresse= manque dans outils/publication.local}
    dossier_app=$racine/public/superdown
fi
# Avant tout changement : la configuration de l'app (Local.xcconfig) annonce-t-elle le manifeste de GitHub ?
manifeste_attendu="https://github.com/$github_depot/releases/latest/download/latest.json"
manifeste_config=$(sed -nE 's#^SUPERDOWN_UPDATE_URL *= *##p' Local.xcconfig 2>/dev/null | tail -1 | sed 's#\$()##g')
[[ $manifeste_config == "$manifeste_attendu" ]] || {
    echo "Local.xcconfig : SUPERDOWN_UPDATE_URL vaut « $manifeste_config », attendu « https:/\$()/${manifeste_attendu#https://} »."
    exit 1 }
# L'identifiant selon le rôle (Q241) : une version ordinaire porte io.github.<compte>.superdown, tiré du dépôt
# GitHub ; une version pont garde un autre identifiant et accepte celui-là comme suivant. Sinon une erreur de
# Local.xcconfig publierait la mauvaise app.
reglage() { sed -nE "s#^$1 *= *##p" Local.xcconfig 2>/dev/null | tail -1 | sed -E 's#[[:space:]]+$##' }
identifiant=$(reglage SUPERDOWN_BUNDLE_ID)
successeur=$(reglage SUPERDOWN_SUCCESSOR_BUNDLE_ID)
nouvel_identifiant="io.github.${(L)github_depot%%/*}.superdown"
if [[ -n $successeur ]]; then
    [[ $successeur == "$nouvel_identifiant" && $identifiant != "$nouvel_identifiant" ]] || {
        echo "Local.xcconfig : une version pont va d'un ancien identifiant à $nouvel_identifiant" \
             "(ici « $identifiant » vers « $successeur ») : rien n'est fait."; exit 1 }
else
    [[ $identifiant == "$nouvel_identifiant" ]] || {
        echo "Local.xcconfig : SUPERDOWN_BUNDLE_ID vaut « $identifiant », attendu $nouvel_identifiant" \
             "(ou SUPERDOWN_SUCCESSOR_BUNDLE_ID pour une version pont) : rien n'est fait."; exit 1 }
fi
gh auth status > /dev/null 2>&1 || { echo "gh n'est pas connecté à GitHub (gh auth login) : rien n'est fait."; exit 1 }
# Même comparaison que l'app (Updater.isNewer) : nombre par nombre, un nombre manquant compte pour 0 (« 0.9.0 » n'est
# pas plus récente que « 0.9 » : les apps ne la verraient pas).
actuelle=$(sed -n 's/^SUPERDOWN_VERSION = //p' Config/Version.xcconfig)
python3 -c 'import sys
a, b = ([int(x) for x in v.split(".")] for v in sys.argv[1:])
n = max(len(a), len(b))
sys.exit(0 if a + [0] * (n - len(a)) > b + [0] * (n - len(b)) else 1)' "$version" "$actuelle" \
    || { echo "La version $version n'est pas plus récente que $actuelle : rien n'est fait."; exit 1 }
[[ ${PUBLIER_A_BLANC:-} == 1 ]] && { echo "À blanc : GitHub $github_depot, manifeste $manifeste_attendu${serveur:+, pont vers l'ancien serveur} (rien n'est fait)."; exit 0 }

[[ -z $(git status --porcelain) ]] || { echo "Le dépôt a des changements non committés : committer d'abord."; exit 1 }

echo "== Vérifications"
resultats=$(cd Packages/SuperDownKit && swift test 2>&1 | grep -E "Test run with" || true)
print -r -- "$resultats"
[[ -n $resultats && $resultats != *failed* ]] || { echo "Des tests échouent."; exit 1 }
./outils/langues.sh
./outils/tester-reglages.sh

echo "== Version $version"
compilation=$(( $(git rev-list --count HEAD) + 1 ))
cat > Config/Version.xcconfig <<VERSION
// Version de SuperDown (réécrit par outils/publier.sh à chaque publication).
SUPERDOWN_VERSION = $version
SUPERDOWN_BUILD = $compilation
VERSION
python3 - "$version" "$notes" Distribution/site/changelog.json <<'PY'
import datetime, json, sys
version, notes, fichier = sys.argv[1:]
lignes = [l.strip().removeprefix("- ").removeprefix("• ").strip() for l in notes.splitlines() if l.strip()]
journal = [e for e in json.load(open(fichier)) if e["version"] != version]
journal.insert(0, {"version": version, "date": datetime.date.today().isoformat(), "notes": lignes})
with open(fichier, "w") as f:
    f.write("[\n" + ",\n".join("  " + json.dumps(e, ensure_ascii=False) for e in journal) + "\n]\n")
PY
notes=$(python3 -c 'import json,sys; l = json.load(open(sys.argv[1]))[0]["notes"]; print(l[0] if len(l) == 1 else "\n".join("• " + x for x in l))' Distribution/site/changelog.json)
git commit -q -m "Version $version" -m "$notes" Config/Version.xcconfig Distribution/site/changelog.json
./outils/distribuer.sh | tail -1
zip=build.noindex/distribution/SuperDown-$version.zip
dmg=build.noindex/distribution/SuperDown-$version.dmg
[[ $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build.noindex/SuperDown.app/Contents/Info.plist) == $version ]] \
    || { echo "L'app compilée n'est pas en version $version."; exit 1 }
[[ $(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" build.noindex/SuperDown.app/Contents/Info.plist) == "$identifiant" ]] \
    || { echo "L'app compilée n'a pas l'identifiant $identifiant de Local.xcconfig : publication arrêtée."; exit 1 }
[[ $(/usr/libexec/PlistBuddy -c "Print :SuperDownUpdateURL" build.noindex/SuperDown.app/Contents/Info.plist) == $manifeste_attendu ]] \
    || { echo "L'app compilée n'annonce pas $manifeste_attendu (clé SuperDownUpdateURL) : publication arrêtée."; exit 1 }
# Rien de privé dans l'app publiée : le compte GitHub du dépôt public est permis ; dans une version pont (Q225),
# l'identifiant actuel de l'app aussi (il disparaît à la version suivante).
infos=build.noindex/SuperDown.app/Contents/Info.plist
permis=(--permis "${github_depot%%/*}")
[[ -n $(/usr/libexec/PlistBuddy -c "Print :SuperDownSuccessorBundleID" $infos 2>/dev/null) ]] \
    && permis+=(--permis "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" $infos)")
tiers=($(grep -oE "mermaid\.min\.js [0-9a-f]{64}" outils/depot-public.sh))
python3 outils/fouiller-app.py build.noindex/SuperDown.app outils/motifs-prives.local "${permis[@]}" --tiers "${tiers[@]}" \
    || { echo "L'app compilée contient un motif privé (ci-dessus) : publication arrêtée."; exit 1 }
empreinte=$(shasum -a 256 $zip | cut -d " " -f 1)
systeme=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" build.noindex/SuperDown.app/Contents/Info.plist)
manifeste() {  # manifeste <adresse du zip> : le latest.json qui annonce cette version
    python3 - "$version" "$1" "$empreinte" "$systeme" "$notes" <<'PY'
import json, sys
version, url, sha, systeme, notes = sys.argv[1:]
print(json.dumps({"version": version, "url": url, "sha256": sha, "minimumSystemVersion": systeme, "notes": notes},
                 ensure_ascii=False, indent=2))
PY
}
manifeste "https://github.com/$github_depot/releases/download/v$version/SuperDown-$version.zip" > build.noindex/distribution/latest.json

if [[ -n $serveur ]]; then
    # Pont (Q225) : les apps installées qui lisent encore l'ancien serveur y trouvent cette version.
    mkdir -p build.noindex/distribution/serveur
    manifeste "$adresse/update/SuperDown-$version.zip" > build.noindex/distribution/serveur/latest.json
    echo "== Envoi sur le serveur"
    scp -q $zip $dmg build.noindex/distribution/serveur/latest.json Distribution/site/app.json Distribution/site/icone.png \
        Distribution/site/changelog.json ${serveur}:/tmp/
    ssh $serveur "set -e
        mkdir -p $dossier_app/update $dossier_app/download
        mv /tmp/SuperDown-$version.zip $dossier_app/update/
        mv /tmp/SuperDown-$version.dmg $dossier_app/download/
        mv /tmp/app.json /tmp/icone.png /tmp/changelog.json $dossier_app/
        mv /tmp/latest.json $dossier_app/update/latest.json
        chmod 755 $dossier_app $dossier_app/update $dossier_app/download
        chmod 644 $dossier_app/app.json $dossier_app/icone.png $dossier_app/changelog.json $dossier_app/update/* $dossier_app/download/*
        cd $dossier_app/update && ls SuperDown-*.zip | sort -V -r | tail -n +4 | xargs -r rm --
        cd $dossier_app/download && ls SuperDown-*.dmg | sort -V -r | tail -n +4 | xargs -r rm --
        python3 $racine/generer.py"
fi

git tag "v$version"
git push -q && git push -q --tags
./outils/release-gitea.sh "$version" $zip $dmg
./outils/release-github.sh "$version" $zip $dmg build.noindex/distribution/latest.json \
    || { echo "GitHub n'est pas à jour : les apps ne voient pas encore $version. Régler, puis :"
         echo "  outils/release-github.sh $version $zip $dmg build.noindex/distribution/latest.json"; exit 1 }
echo "== Publiée : SuperDown $version ($(du -h $zip | cut -f 1)), empreinte ${empreinte:0:12}…"
curl -sSfL --max-time 20 "$manifeste_attendu" | python3 -c 'import json,sys; print("En ligne :", json.load(sys.stdin)["version"])' \
    || echo "(le manifeste ne répond pas : $manifeste_attendu)"
[[ -z $serveur ]] || curl -sSfL --max-time 10 "$adresse/update/latest" \
    | python3 -c 'import json,sys; print("Ancien serveur :", json.load(sys.stdin)["version"])' || true
echo "Téléchargement : https://github.com/$github_depot/releases/latest"
