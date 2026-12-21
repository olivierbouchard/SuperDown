#!/usr/bin/env zsh
# Essais des garde-fous de publication (Q241), sans réseau ni GitHub : chaque cas tourne dans un dossier jetable qui
# contient une copie de outils/release-github.sh et outils/publier.sh, un faux dépôt GitHub (dépôt git local, par
# GITHUB_DISTANT) et le faux `gh` de outils/essais-publication/.
#   outils/tester-publication.sh
# release-github.sh : latest.json qui n'annonce pas le zip joint (empreinte, version) ou zip absent → refus avant tout
# envoi ; fichier joint tronqué ou joint plus tôt avec un autre contenu → la release n'est pas marquée la plus récente ;
# cas ordinaire → marquée. publier.sh (à blanc) : identifiant selon le rôle (version
# ordinaire ou pont), et version plus récente, comparée comme dans l'app.
set -uo pipefail
source_depot=${0:A:h:h}
jetable=$(mktemp -d)
trap '[[ -n ${GARDER:-} ]] || rm -rf $jetable' EXIT
echecs=0 n=0
verifier() {  # verifier "<cas>" <condition…>
    local cas=$1; shift
    (( n++ ))
    if "$@"; then echo "  ok   $cas"; else echo "  ÉCHEC $cas"; (( echecs++ )); fi
}

# Un bac à sable : les deux scripts, un dépôt git à la version 9.9.9, un faux depot-public.sh, un faux GitHub.
bac() {
    local b=$jetable/$1
    rm -rf $b; mkdir -p $b/outils $b/Config $b/Distribution/site $b/fichiers $b/gh
    cp $source_depot/outils/release-github.sh $source_depot/outils/publier.sh $b/outils/
    cat > $b/outils/depot-public.sh <<'STUB'
#!/usr/bin/env zsh
set -e
mkdir -p $1 && cd $1 && git init -q && echo public > LISEZMOI && git add LISEZMOI
git -c user.name=essai -c user.email=essai@example.com commit -qm copie
STUB
    chmod +x $b/outils/depot-public.sh
    print -r -- 'github_depot=Essai/SuperDown
github_auteur="Essai <essai@example.com>"' > $b/outils/publication.local
    print -r -- 'SUPERDOWN_VERSION = 9.9.9' > $b/Config/Version.xcconfig
    print -r -- '[{"version": "9.9.9", "date": "2026-12-20", "notes": ["Essai."]}]' > $b/Distribution/site/changelog.json
    git -C $b init -q && git -C $b add -A && git -C $b -c user.name=e -c user.email=e@example.com commit -qm essai
    git init -q --bare $b/distant.git
    git -C $b -c user.name=e -c user.email=e@example.com commit -q --allow-empty -m ancien
    git -C $b push -q $b/distant.git HEAD:refs/heads/main
    head -c 50000 /dev/urandom > $b/fichiers/SuperDown-9.9.9.zip
    head -c 30000 /dev/urandom > $b/fichiers/SuperDown-9.9.9.dmg
    manifeste $b "$(shasum -a 256 $b/fichiers/SuperDown-9.9.9.zip | cut -d ' ' -f 1)" 9.9.9
}
manifeste() {  # manifeste <bac> <sha256> <version>
    print -r -- "{\"version\": \"$3\", \"url\": \"https://github.com/Essai/SuperDown/releases/download/v9.9.9/SuperDown-9.9.9.zip\", \"sha256\": \"$2\"}" \
        > $1/fichiers/latest.json
}
release() {  # release <bac> <fichiers…> : lance release-github.sh avec le faux GitHub et le faux gh
    local b=$jetable/$1; shift
    (cd $b && PATH=$source_depot/outils/essais-publication:$PATH FAUX_GH=$b/gh GITHUB_DISTANT=$b/distant.git \
        RELEASE_GH_ESSAI=1 ./outils/release-github.sh 9.9.9 "$@" > $b/sortie 2>&1)
}
tous() { print -r -- fichiers/SuperDown-9.9.9.zip fichiers/SuperDown-9.9.9.dmg fichiers/latest.json }
rien_envoye() { [[ ! -s $jetable/$1/gh/journal ]] && [[ -z $(git -C $jetable/$1/distant.git tag) ]] }
marquee() { [[ $(cat $jetable/$1/gh/derniere 2>/dev/null) == v9.9.9 ]] }

echo "== release-github.sh"
bac a; manifeste $jetable/a "$(printf '0%.0s' {1..64})" 9.9.9
release a $(tous); r=$?
verifier "empreinte fausse dans latest.json : refus" test $r -ne 0
verifier "empreinte fausse : rien envoyé (ni étiquette ni release)" rien_envoye a

bac b; manifeste $jetable/b "$(shasum -a 256 $jetable/b/fichiers/SuperDown-9.9.9.zip | cut -d ' ' -f 1)" 9.9.8
release b $(tous); r=$?
verifier "version fausse dans latest.json : refus sans rien envoyer" eval "(( r != 0 ))" '&&' rien_envoye b

bac c
release c fichiers/SuperDown-9.9.9.dmg fichiers/latest.json; r=$?
verifier "latest.json joint sans le zip : refus sans rien envoyer" eval "(( r != 0 ))" '&&' rien_envoye c
verifier "latest.json joint sans le zip : message clair" grep -q "SuperDown-9.9.9.zip n.est pas joint" $jetable/c/sortie

bac d
release d $(tous); r=$?
verifier "cas ordinaire : réussi" test $r -eq 0
verifier "cas ordinaire : release marquée la plus récente" marquee d
verifier "cas ordinaire : fichiers relus" grep -q "Fichiers joints relus" $jetable/d/sortie

bac e
FAUX_GH_ABIME=SuperDown-9.9.9.zip release e $(tous); r=$?
verifier "zip tronqué à l'envoi : refus" test $r -ne 0
verifier "zip tronqué : release pas marquée" eval '! marquee e'
verifier "zip tronqué : reste en brouillon" test -f $jetable/e/gh/v9.9.9/brouillon

bac f
mkdir -p $jetable/f/gh/v9.9.9/fichiers && touch $jetable/f/gh/v9.9.9/brouillon
head -c 50000 /dev/urandom > $jetable/f/gh/v9.9.9/fichiers/SuperDown-9.9.9.zip
release f $(tous); r=$?
verifier "zip joint plus tôt avec un autre contenu : refus, pas marquée" eval "(( r != 0 ))" '&&' '! marquee f'

echo "== publier.sh (à blanc) : identifiant selon le rôle"
a_blanc() {  # a_blanc <bac> <identifiant> <successeur> [<version>]
    local b=$jetable/$1
    print -r -- "SUPERDOWN_BUNDLE_ID = $2
SUPERDOWN_UPDATE_URL = https:/\$()/github.com/Essai/SuperDown/releases/latest/download/latest.json
SUPERDOWN_SUCCESSOR_BUNDLE_ID = $3" > $b/Local.xcconfig
    (cd $b && PATH=$source_depot/outils/essais-publication:$PATH FAUX_GH=$b/gh PUBLIER_A_BLANC=1 \
        ./outils/publier.sh "${4:-9.9.10}" "Essai." > $b/sortie 2>&1)
}
bac g
a_blanc g io.github.essai.superdown ""; verifier "ordinaire, bon identifiant : accepté" test $? -eq 0
a_blanc g com.example.superdown ""; verifier "ordinaire, autre identifiant : refusé" test $? -ne 0
a_blanc g com.example.superdown io.github.essai.superdown; verifier "pont vers le bon identifiant : accepté" test $? -eq 0
a_blanc g com.example.superdown com.example.autre; verifier "pont vers un autre identifiant : refusé" test $? -ne 0
a_blanc g io.github.essai.superdown io.github.essai.superdown; verifier "pont vers lui-même : refusé" test $? -ne 0

echo "== publier.sh (à blanc) : version plus récente, comparée comme dans l'app"
bac h   # version actuelle : 9.9.9
version() { a_blanc h io.github.essai.superdown "" $1 }
version 9.9.9; verifier "même version : refusée" test $? -ne 0
version 9.9.9.0; verifier "9.9.9.0 = 9.9.9 (complétée par un 0) : refusée" test $? -ne 0
verifier "version refusée : message clair" grep -q "pas plus récente que 9.9.9" $jetable/h/sortie
version 9.9.8; verifier "plus ancienne : refusée" test $? -ne 0
version 9.10; verifier "9.10 après 9.9.9 : acceptée" test $? -eq 0
version 10; verifier "10 après 9.9.9 : acceptée" test $? -eq 0
version 9.9.10-beta; verifier "pas un numéro : refusée" test $? -ne 0

echo "$(( n - echecs )) sur $n réussis."
(( echecs == 0 ))
