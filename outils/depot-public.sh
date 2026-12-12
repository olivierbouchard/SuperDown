#!/usr/bin/env zsh
# shellcheck shell=bash disable=SC2076,SC2154
# Fabrique le futur dépôt public de SuperDown (décisions Q151, Q167 et Q172) : une copie des fichiers suivis (`git
# archive HEAD`) dans un dossier HORS du dépôt (ou dans un dossier ignoré par git, comme build.noindex/), avec un
# historique neuf d'un seul commit. Ne pousse rien et n'ajoute aucun remote : la mise en public reste une décision à
# part.
#   outils/depot-public.sh <dossier-cible>        (le dossier ne doit pas exister, ou être vide)
# Avant le commit, la copie est fouillée (contenu texte et binaire, noms de fichiers et de dossiers) : si un motif
# privé y est trouvé, le script indique quel fichier ou dossier et quel motif (sans afficher le contenu autour), efface
# la copie et s'arrête (code 1). Les motifs (expressions régulières étendues, une par ligne, sans tenir compte de la
# casse ; `#` en tête pour un commentaire) sont dans outils/motifs-prives.local, non versionné et obligatoire (modèle :
# outils/motifs-prives.example). S'y ajoute toujours le dossier des comptes de macOS (chemins personnels, aussi sans
# « / » devant et sous la forme « :compte: » des alias du Finder, comme dans un .DS_Store), sauf les
# noms d'exemple des tests (Shared, test, exemple, marie, marie2, x) et « … ».
# Exemptions (Q217) : un fichier tiers listé plus bas (chemin et empreinte SHA-256) n'est pas fouillé dans son contenu
# tant qu'il est identique, octet pour octet, au fichier vérifié ; s'il change, il est fouillé comme les autres. Son
# nom reste toujours fouillé.
# Auteur du commit : DEPOT_PUBLIC_AUTEUR="Nom <courriel>" (obligatoire).
set -euo pipefail
cd "${0:A:h}/.."
cible=${1:?usage : outils/depot-public.sh <dossier-cible>}
motifs=outils/motifs-prives.local
auteur=${DEPOT_PUBLIC_AUTEUR:-}
[[ -n $auteur ]] || { echo "DEPOT_PUBLIC_AUTEUR est obligatoire : Nom <courriel>."; exit 1; }
[[ $auteur =~ '^(.+) <([^<>]+)>$' ]] || { echo "DEPOT_PUBLIC_AUTEUR doit être de la forme « Nom <courriel> »."; exit 1; }
nom_auteur=${match[1]}; courriel_auteur=${match[2]}

[[ -s $motifs ]] || { echo "$motifs manque ou est vide (modèle : outils/motifs-prives.example) : rien n'est fait."; exit 1; }
[[ -z $(git status --porcelain --untracked-files=no) ]] \
    || echo "Attention : des changements ne sont pas committés ; la copie part de HEAD ($(git rev-parse --short HEAD))."

# La cible : hors du dépôt, ou dans un dossier qu'il ignore (sinon le dépôt public se retrouverait suivi ici).
mkdir -p "$cible"
cible=${cible:A}
[[ -z $(ls -A "$cible") ]] || { echo "$cible n'est pas vide : rien n'est fait."; exit 1; }
depot=${PWD:A}
if [[ $cible == "$depot" || $cible == "$depot"/* ]] && ! git check-ignore -q "$cible"; then
    rmdir "$cible"; echo "$cible est dans le dépôt sans être ignoré par git : choisir un dossier hors du dépôt."; exit 1
fi

git archive --format=tar HEAD | tar -x -C "$cible"
rm -f "$cible/outils/recuperer-recherche.sh"
# Q232 : les notes de travail (NOTES.md et les notes de docs/) restent sur la forge privée ; les captures du README
# (docs/images/) partent. CLAUDE.md et README.md ne les citent plus. Un texte attendu absent arrête tout (Python lève
# une erreur) : mieux vaut refuser que publier une phrase qui renvoie vers un fichier absent.
rm -f "$cible/NOTES.md" "$cible"/docs/*.md(N)
python3 - "$cible/CLAUDE.md" "$cible/README.md" <<'PYNOTES' || { rm -rf "$cible"; echo "REFUS : copie effacée (Q232)."; exit 1; }
import pathlib, sys
claude, readme = map(pathlib.Path, sys.argv[1:3])
s = claude.read_text()
debut = s.index('## La recherche\n')
fin = s.index('## Organisation\n', debut)
s = s[:debut] + ('## Notes de travail\n\nLa recherche, l\'état du projet et le journal des décisions sont tenus par '
                 'le propriétaire dans son dépôt privé ; ils ne sont pas publiés ici.\n\n') + s[fin:]
for avant, apres in [
    ('**Au début de chaque conversation, lire `NOTES.md`, en commençant par « Où on en est ».**\n\n', ''),
    ('Toute décision va dans `NOTES.md` (tableau\n  « Décisions »).', 'Toute décision est notée par le\n  propriétaire.'),
    ('Mettre `NOTES.md` à jour après chaque\n  changement, sans redemander.', 'Les notes de travail sont tenues\n  hors de ce dépôt.'),
    ('y va aussi, en plus de `NOTES.md`.', 'y va aussi.'),
]:
    if avant not in s: raise SystemExit(f'CLAUDE.md : texte attendu absent : {avant[:50]!r}')
    s = s.replace(avant, apres)
if 'NOTES.md' in s: raise SystemExit('CLAUDE.md cite encore NOTES.md')
claude.write_text(s)
r = readme.read_text()
avant = '| `docs/`, `NOTES.md` | Design notes and the decision log (in French). |'
if avant not in r: raise SystemExit('README.md : ligne des notes absente')
r = r.replace(avant, '| `docs/images/` | The screenshots of this README. |')
r = r.replace('The code comments and project notes are in French', 'The code comments are in French')
if 'NOTES.md' in r: raise SystemExit('README.md cite encore NOTES.md')
readme.write_text(r)
PYNOTES
if [[ -e $cible/NOTES.md || -n $(find "$cible/docs" -name '*.md' 2>/dev/null) ]]; then
    rm -rf "$cible"; echo "REFUS : des notes de travail sont dans la copie (Q232)."; exit 1
fi
fichiers=$(cd "$cible" && find . -type f | wc -l | tr -d ' ')

# Fichiers tiers exemptés de la fouille du contenu, par empreinte exacte (Q217). mermaid.min.js 12.4.1 (paquet npm
# vérifié) : des noms de variables raccourcis y ressemblent à un motif privé.
exemptions=(
    Packages/SuperDownKit/Sources/SuperDownSpace/Resources/mermaid.min.js 9b5293fd4b93ee841010d1089147c585d2a29a7f9605070d2a0d8d3c32f90820
)
exemptes=()     # chemins effectivement exemptés (empreinte identique)
sauf_find=()    # arguments de find qui les écartent
sauf_git=()     # pathspecs de git grep qui les écartent
for chemin empreinte in "${exemptions[@]}"; do
    [[ -f $cible/$chemin ]] || continue
    if [[ $(shasum -a 256 "$cible/$chemin" | cut -d' ' -f1) == "$empreinte" ]]; then
        exemptes+=("$chemin"); sauf_find+=('!' -path "./$chemin"); sauf_git+=(":(exclude,literal)$chemin")
    else
        echo "Attention : $chemin a changé (empreinte différente) : il est fouillé comme les autres."
    fi
done

# Fouille : les motifs du fichier local, plus les chemins personnels (construits en morceaux : ce script, copié lui
# aussi, ne doit pas se trouver lui-même).
liste=$(mktemp)
trap 'rm -f $liste' EXIT
grep -v -E '^[[:space:]]*(#|$)' "$motifs" > "$liste" || true
print -r -- 'Float'"Notes" 'Swift'"ea" 'Pi'"xz" 'claude[.]ai/art'"ifact" | tr ' ' '\n' >> "$liste"
[[ -s $liste ]] || { rm -rf "$cible"; echo "$motifs ne contient aucun motif : rien n'est fait."; exit 1; }
comptes="/Users"
trouve=$( {
    (cd "$cible" && find . -type f "${sauf_find[@]}" -exec grep -H -n -a -o -i -E -f "$liste" {} + || true)
    (cd "$cible" && if find . -mindepth 1 | tr '/' '\n' | grep -q -i -E -f "$liste" || find . -mindepth 1 | grep -q -i -E -f "$liste"; then
        find . -mindepth 1 | sort | while IFS= read -r chemin; do
            type_nom="nom de fichier"
            [[ -d $chemin ]] && type_nom="nom de dossier"
            nom=${chemin##*/}
            if motif=$(print -r -- "$nom" | grep -o -i -E -f "$liste") \
                || motif=$(print -r -- "${chemin#./}" | grep -o -i -E -f "$liste" | grep '/'); then
                while IFS= read -r m; do
                    print -r -- "$chemin:$m ($type_nom)"
                done <<< "$motif"
            fi
        done
    fi)
    (cd "$cible" && find . -type f "${sauf_find[@]}" -exec grep -H -n -a -o -E "${comptes#/}[/:](…|[[:alnum:]._-]+)" {} + \
        | grep -v -E "${comptes#/}[/:](Shared|test|exemple|marie2?|x|…)$" || true)
} | cut -c1-200)
if [[ -n $trouve ]]; then
    print -r -- "$trouve"
    rm -rf "$cible"
    echo "REFUS : $(print -r -- "$trouve" | wc -l | tr -d ' ') ligne(s) privée(s) dans la copie ; copie effacée, aucun dépôt créé."
    exit 1
fi

git -C "$cible" init -q -b main
git -C "$cible" add -A
GIT_AUTHOR_NAME=$nom_auteur GIT_AUTHOR_EMAIL=$courriel_auteur GIT_COMMITTER_NAME=$nom_auteur GIT_COMMITTER_EMAIL=$courriel_auteur \
    git -C "$cible" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q --no-verify \
    -m "SuperDown $(sed -n 's/^SUPERDOWN_VERSION = //p' Config/Version.xcconfig)"
# Contre-épreuve sur le dépôt neuf lui-même, avec le même grep que la fouille (celui de git ne comprend pas `\b`).
if [[ -n $(cd "$cible" && git ls-files -z -- . "${sauf_git[@]}" | xargs -0 grep -l -a -i -E -f "$liste") ]] \
    || git -C "$cible" ls-files | tr '/' '\n' | grep -q -i -E -f "$liste"; then
    rm -rf "$cible"
    echo "REFUS : un motif privé est dans le commit."
    exit 1
fi
[[ -z $(git -C "$cible" remote) ]] || { echo "REFUS : le dépôt neuf a un remote."; exit 1; }
echo "Dépôt neuf : $cible"
echo "  $fichiers fichiers, $(git -C "$cible" rev-list --count HEAD) commit ($(git -C "$cible" log -1 --format='%h « %s », %an <%ae>'))"
echo "  $(wc -l < "$liste" | tr -d ' ') motifs privés cherchés + chemins personnels : rien trouvé. Aucun remote, rien poussé."
for chemin in "${exemptes[@]}"; do echo "  Contenu non fouillé (fichier tiers identique à l'empreinte vérifiée, Q217) : $chemin"; done
