#!/usr/bin/env zsh
# Crée (ou complète) la release Gitea d'une version de SuperDown, sur le dépôt privé (la release l'est aussi), avec
# ses notes et ses fichiers joints. Appelé par publier.sh ; sert aussi à rattraper une version :
#   outils/release-gitea.sh 0.2.7 build.noindex/distribution/SuperDown-0.2.7.zip build.noindex/distribution/SuperDown-0.2.7.dmg
# Les notes viennent de Distribution/site/changelog.json (les mêmes que sur le site de publication). L'étiquette v<version>
# doit déjà être sur Gitea (publier.sh la pousse avant). Rien n'est refait : une release qui existe est reprise, un
# fichier déjà joint avec la même taille est sauté ; même nom mais autre taille : arrêt, à régler à la main.
# Le jeton est celui de git (Trousseau, `git credential fill`) ; il passe à curl par l'entrée standard, jamais par
# ses arguments (visibles dans `ps`).
# La forge et le dépôt sont dans outils/publication.local, non versionné (modèle : outils/publication.example) :
#   gitea=<adresse de la forge, sans / final>  gitea_depot=<propriétaire/dépôt>  gitea_utilisateur=<compte du jeton>
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?usage : outils/release-gitea.sh <version> <fichier>…}
shift
[[ -f outils/publication.local ]] || { echo "outils/publication.local manque (modèle : outils/publication.example)."; exit 1 }
source outils/publication.local
: ${gitea:?gitea= manque dans outils/publication.local} ${gitea_depot:?gitea_depot= manque dans outils/publication.local}
: ${gitea_utilisateur:?gitea_utilisateur= manque dans outils/publication.local}
api=$gitea/api/v1/repos/$gitea_depot
hote_gitea=${${gitea#https://}%%/*}
etiquette=v$version

jeton=$(printf "protocol=https\nhost=%s\nusername=%s\n\n" "$hote_gitea" "$gitea_utilisateur" \
    | GIT_TERMINAL_PROMPT=0 git -c credential.interactive=never credential fill 2>/dev/null | sed -n 's/^password=//p')
[[ -n $jeton ]] || { echo "Pas de jeton pour $gitea_utilisateur@$hote_gitea dans le Trousseau (git credential)."; exit 1 }

# `appel <arguments de curl>` : la réponse sur la sortie standard ; échec (code 22) si Gitea répond 4xx ou 5xx.
appel() { printf 'Authorization: token %s\n' "$jeton" | curl -sS --fail-with-body --max-time 300 -H @- "$@" }

temporaire=$(mktemp -d)
trap 'rm -rf $temporaire' EXIT

if ! appel "$api/releases/tags/$etiquette" > $temporaire/release.json 2>/dev/null; then
    python3 - "$version" Distribution/site/changelog.json > $temporaire/demande.json <<'PY'
import json, sys
version, fichier = sys.argv[1:]
entree = next((e for e in json.load(open(fichier)) if e["version"] == version), None)
if entree is None:
    sys.exit(f"Pas de notes pour {version} dans {fichier}.")
corps = "\n".join(f"- {ligne}" for ligne in entree["notes"]) + f"\n\nPublished on {entree['date']}."
print(json.dumps({"tag_name": f"v{version}", "name": f"SuperDown {version}", "body": corps,
                  "draft": False, "prerelease": False}))
PY
    appel -X POST -H "Content-Type: application/json" -d @$temporaire/demande.json "$api/releases" > $temporaire/release.json
    echo "Release $etiquette créée."
fi
id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' $temporaire/release.json)

for fichier in "$@"; do
    nom=${fichier:t}
    taille=$(stat -f %z "$fichier")
    deja=$(python3 -c 'import json,sys; print(next((str(a["size"]) for a in json.load(open(sys.argv[1]))["assets"] if a["name"] == sys.argv[2]), ""))' \
        $temporaire/release.json "$nom")
    if [[ $deja == "$taille" ]]; then
        echo "$nom : déjà joint."
    elif [[ -n $deja ]]; then
        echo "$nom : déjà joint avec une autre taille ($deja au lieu de $taille octets) : à régler à la main."; exit 1
    else
        appel -X POST -F "attachment=@$fichier" "$api/releases/$id/assets?name=$nom" > /dev/null
        echo "$nom : joint ($taille octets)."
    fi
done
echo "Release : $gitea/$gitea_depot/releases/tag/$etiquette"
