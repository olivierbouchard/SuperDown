#!/usr/bin/env zsh
# Met à jour le dépôt public de SuperDown sur GitHub pour une version (décision Q223) : la copie publique fouillée
# (outils/depot-public.sh) devient UN nouveau commit « SuperDown <version> » par-dessus le précédent, avec l'étiquette
# v<version>, puis la release GitHub avec ses notes et ses fichiers joints, dont latest.json, le manifeste que lisent
# les apps pour leurs mises à jour (Q225). Appelé par publier.sh ; sert aussi à rattraper une version :
#   outils/release-github.sh 0.8.53 build.noindex/distribution/SuperDown-0.8.53.{zip,dmg} build.noindex/distribution/latest.json
# La version doit être celle de Config/Version.xcconfig à HEAD (la copie part de HEAD). Si la fouille trouve un motif
# privé, rien n'est poussé. Rien n'est refait : une étiquette déjà sur GitHub au bon commit est reprise (ailleurs :
# arrêt), une release qui existe est complétée, un fichier déjà joint n'est pas renvoyé.
# Refus avant tout envoi si latest.json est joint sans annoncer cette release (version, adresse, empreinte SHA-256 du
# zip joint). Avant de marquer la release la plus récente, chaque fichier joint est relu sur GitHub et comparé à celui
# d'ici (taille et SHA-256) : un envoi coupé ou un fichier joint plus tôt avec un autre contenu, et elle reste en
# brouillon (leçon d'une autre app, Q241).
# Le dépôt et l'auteur des commits sont dans outils/publication.local, non versionné (modèle : outils/publication.example) :
#   github_depot=<propriétaire/dépôt>  github_auteur="<Nom> <courriel>"
# Le compte est celui de `gh` (gh auth login) ; git passe par lui pour pousser.
# Pour les essais : GITHUB_DISTANT=<chemin d'un dépôt git> remplace l'adresse de GitHub et saute la release ; avec
# RELEASE_GH_ESSAI=1 en plus, la release est faite par le `gh` du PATH (le faux de outils/essais-publication/,
# essayé par outils/tester-publication.sh).
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?usage : outils/release-github.sh <version> <fichier>…}
shift
[[ -f outils/publication.local ]] || { echo "outils/publication.local manque (modèle : outils/publication.example)."; exit 1 }
source outils/publication.local
: ${github_depot:?github_depot= manque dans outils/publication.local}
: ${github_auteur:?github_auteur= manque dans outils/publication.local}
distant=${GITHUB_DISTANT:-https://github.com/$github_depot.git}
etiquette=v$version
[[ $(git show HEAD:Config/Version.xcconfig | sed -n 's/^SUPERDOWN_VERSION = //p') == "$version" ]] \
    || { echo "HEAD n'est pas la version $version (Config/Version.xcconfig) : rien n'est fait."; exit 1 }
for fichier in "$@"; do [[ -f $fichier ]] || { echo "$fichier manque."; exit 1 }; done
# Le manifeste joint doit annoncer cette release, avec l'empreinte du zip joint : c'est lui que liront toutes les apps
# installées (une empreinte fausse, et aucune ne pourrait installer cette version).
manifeste= archive=
for fichier in "$@"; do
    [[ ${fichier:t} == latest.json ]] && manifeste=$fichier
    [[ ${fichier:t} == SuperDown-$version.zip ]] && archive=$fichier
done
if [[ -n $manifeste ]]; then
    [[ -n $archive ]] || { echo "SuperDown-$version.zip n'est pas joint, alors que latest.json l'annonce : rien n'est fait."; exit 1 }
    python3 - "$manifeste" "$version" "https://github.com/$github_depot/releases/download/$etiquette/SuperDown-$version.zip" \
        "$archive" <<'PY' || { echo "$manifeste n'annonce pas la release $etiquette (ci-dessus) : rien n'est fait."; exit 1 }
import hashlib, json, pathlib, sys
m, version, url, archive = json.load(open(sys.argv[1])), sys.argv[2], sys.argv[3], sys.argv[4]
empreinte = hashlib.sha256(pathlib.Path(archive).read_bytes()).hexdigest()
erreurs = [f"{cle} : {m.get(cle)!r}, attendu {val!r}"
           for cle, val in (("version", version), ("url", url), ("sha256", empreinte)) if m.get(cle) != val]
for e in erreurs:
    print("  latest.json, " + e)
sys.exit(1 if erreurs else 0)
PY
fi

temporaire=$(mktemp -d)
trap 'rm -rf $temporaire' EXIT
# git passe par gh pour s'identifier sur GitHub (aucun jeton écrit nulle part).
git_distant() { git -C $temporaire/copie -c credential.helper= -c credential.helper='!gh auth git-credential' "$@" }

echo "== Copie publique"
DEPOT_PUBLIC_AUTEUR=$github_auteur ./outils/depot-public.sh $temporaire/copie | sed 's/^/  /'
[[ -d $temporaire/copie/.git ]] || { echo "Copie publique refusée : rien n'est poussé."; exit 1 }

echo "== Commit $etiquette sur $github_depot"
git_distant fetch -q "$distant" main
precedent=$(git -C $temporaire/copie rev-parse FETCH_HEAD)
arbre=$(git -C $temporaire/copie rev-parse 'HEAD^{tree}')
existante=$(git_distant ls-remote --tags "$distant" "refs/tags/$etiquette" | cut -f 1)
if [[ -n $existante ]]; then
    git_distant fetch -q "$distant" "refs/tags/$etiquette"
    [[ $(git -C $temporaire/copie rev-parse 'FETCH_HEAD^{tree}') == "$arbre" ]] \
        || { echo "L'étiquette $etiquette est déjà sur GitHub avec d'autres fichiers : à régler à la main."; exit 1 }
    commit=$existante
    echo "  Étiquette $etiquette déjà poussée (${commit:0:7})."
elif [[ $(git -C $temporaire/copie rev-parse "$precedent^{tree}") == "$arbre" ]]; then
    echo "Les fichiers publics n'ont pas changé depuis ${precedent:0:7} : pas de commit pour $version, rien n'est poussé."
    exit 1
else
    nom=${github_auteur% <*}; courriel=${${github_auteur##*<}%>}
    commit=$(GIT_AUTHOR_NAME=$nom GIT_AUTHOR_EMAIL=$courriel GIT_COMMITTER_NAME=$nom GIT_COMMITTER_EMAIL=$courriel \
        git -C $temporaire/copie -c commit.gpgsign=false commit-tree "$arbre" -p "$precedent" -m "SuperDown $version")
    git_distant push -q "$distant" "${commit}:refs/heads/main"
    git -C $temporaire/copie tag "$etiquette" "$commit"
    git_distant push -q "$distant" "refs/tags/$etiquette"
    echo "  ${commit:0:7} « SuperDown $version » par-dessus ${precedent:0:7}, étiquette $etiquette."
fi

[[ -n ${GITHUB_DISTANT:-} && -z ${RELEASE_GH_ESSAI:-} ]] && { echo "Essai (GITHUB_DISTANT) : pas de release."; exit 0 }

echo "== Release $etiquette"
if ! gh release view "$etiquette" -R "$github_depot" > /dev/null 2>&1; then
    python3 - "$version" Distribution/site/changelog.json > $temporaire/notes.md <<'PY'
import json, sys
version, fichier = sys.argv[1:]
entree = next((e for e in json.load(open(fichier)) if e["version"] == version), None)
if entree is None:
    sys.exit(f"Pas de notes pour {version} dans {fichier}.")
print("\n".join(f"- {ligne}" for ligne in entree["notes"]))
print("""
## Installing

Requires macOS 26 or later on a Mac with Apple silicon. Open the DMG and drag SuperDown to Applications.

SuperDown is signed by its author but not notarized by Apple, so macOS blocks it the first time. Open
System Settings › Privacy & Security and click **Open Anyway**, or run this in the Terminal:

```
xattr -dr com.apple.quarantine /Applications/SuperDown.app
```

Later versions install themselves (SuperDown › Check for Updates…).""")
PY
    # En brouillon d'abord : les apps lisent latest.json de la dernière release publiée ; celle-ci ne le devient
    # qu'une fois tous ses fichiers joints.
    gh release create "$etiquette" -R "$github_depot" --verify-tag --draft --title "SuperDown $version" \
        --notes-file $temporaire/notes.md > /dev/null
    echo "  Release créée (brouillon)."
fi
deja=$(gh release view "$etiquette" -R "$github_depot" --json assets --jq '.assets[].name')
for fichier in "$@"; do
    if print -r -- "$deja" | grep -qxF -- "${fichier:t}"; then
        echo "  ${fichier:t} : déjà joint."
    else
        gh release upload "$etiquette" -R "$github_depot" "$fichier" > /dev/null
        echo "  ${fichier:t} : joint."
    fi
done
# Avant de la marquer la plus récente : chaque fichier joint est relu sur GitHub et comparé au fichier d'ici (taille
# et SHA-256), jamais reconnu sur son seul nom.
taille_empreinte() { print -r -- "$(stat -f %z "$1") $(shasum -a 256 "$1" | cut -d ' ' -f 1)" }
for fichier in "$@"; do
    relu=$temporaire/relus/${fichier:t}
    rm -f $relu
    gh release download "$etiquette" -R "$github_depot" -p "${fichier:t}" -D $temporaire/relus > /dev/null 2>&1 || true
    if [[ ! -f $relu || $(taille_empreinte $relu) != $(taille_empreinte $fichier) ]]; then
        echo "  ${fichier:t} : le fichier joint sur GitHub n'est pas celui d'ici (taille ou SHA-256). La release n'est"
        echo "  pas marquée la plus récente : retirer ce fichier (gh release delete-asset), puis relancer."
        exit 1
    fi
done
echo "  Fichiers joints relus : tailles et SHA-256 identiques."
if [[ $(gh release view "$etiquette" -R "$github_depot" --json isDraft --jq .isDraft) == true ]]; then
    gh release edit "$etiquette" -R "$github_depot" --draft=false --latest > /dev/null
    echo "  Release publiée, marquée la plus récente."
fi
echo "Release : https://github.com/$github_depot/releases/tag/$etiquette"
