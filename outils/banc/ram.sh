#!/bin/zsh
# Banc de RAM, lancé SUR LE SECOND MAC par outils/distant.sh : mesure SuperDown au repos, avec le document de
# test (14 Ko), avec le document long (140 Ko), le document « images » et le document « tableaux ». Écrit
# resultats/ram/mesures.txt et une capture par situation.
set -uo pipefail
# Jamais dans une machine virtuelle (décision Q53) : la RAM d'une VM ne se compare pas à celle du second Mac.
if [[ $(sysctl -n kern.hv_vmm_present 2>/dev/null) == 1 ]]; then
    echo "Banc ram refusé : cette machine est une VM ; la RAM se mesure seulement sur le second Mac."; exit 1
fi
ici=${0:A:h:h}
app=$ici/SuperDown.app
sortie=$ici/resultats/ram
rm -rf $sortie; mkdir -p $sortie
# Aucun Space rouvert au lancement : un autre banc (bibliotheque) en laisse un de 1 000 pages, qui fausserait la mesure.
id=$(defaults read $app/Contents/Info.plist CFBundleIdentifier)
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
defaults write $id welcomeDone -bool true
mesure() { # nom, document (facultatif)
    pkill -x SuperDown; sleep 1
    if [[ -n ${2:-} ]]; then open -a $app $2 --args -ApplePersistenceIgnoreState YES
    else open $app --args -ApplePersistenceIgnoreState YES; fi
    sleep 12
    local f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
    local pic=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint_peak:" | head -1 | sed 's/.*phys_footprint_peak: *//')
    echo "$1 : $f (pic $pic)" | tee -a $sortie/mesures.txt
    screencapture -x $sortie/$1.png
    pkill -x SuperDown; sleep 1
}
mesure repos
mesure document-test $ici/docs/document-test.md
mesure document-long $ici/docs/document-long.md
mesure document-images $ici/docs/images.md
# Document « tableaux » : 10 tableaux de 200 lignes × 6 colonnes (≈ 190 Ko, plus que le document long), décision
# 0.3.0, point 12 (150 Mo au plus).
mkdir -p $ici/travail
awk 'BEGIN { print "# Document de test : tableaux\n"
  for (t = 1; t <= 10; t++) {
    printf "## Tableau %d\n\n| Produit | Catégorie | Quantité | Prix | Remise | Commentaire |\n| --- | --- | ---: | ---: | :---: | --- |\n", t
    for (r = 1; r <= 200; r++) printf "| Article %d-%d | Famille %d | %d | %d,%02d € | %d %% | Une note **courte** pour la ligne %d |\n", t, r, r % 7, r * 3, r, r % 100, r % 30, r
    print "" } }' > $ici/travail/tableaux.md
mesure document-tableaux $ici/travail/tableaux.md
# Document « équations » : 20 équations dans le texte et 10 blocs d'équation.
cat > $ici/travail/equations.md << 'EOF'
# Document de test : équations

Une première relation $E = mc^2$ et la formule d'Euler $e^{i\pi} + 1 = 0$, avec $\alpha + \beta = \gamma$ et $x^2 + y^2 = r^2$.

$$
x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}
$$

On continue avec $\sin^2\theta + \cos^2\theta = 1$, la dérivée $\frac{df}{dx}$ et la limite $\lim_{n \to \infty} \frac{1}{n} = 0$, puis $\sqrt{a^2 + b^2}$.

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

Un paragraphe contenant $\sum_{k=1}^{n} k = \frac{n(n+1)}{2}$, le produit $\prod_{i=1}^{n} x_i$, le binôme $\binom{n}{k}$ et $\log_2(x)$.

$$
\frac{1}{n}\sum_{i=1}^{n} x_i \geq \sqrt[n]{\prod_{i=1}^{n} x_i}
$$

Encore quatre formules : $\vec{F} = m\vec{a}$, l'énergie $E_k = \frac{1}{2}mv^2$, la période $T = 2\pi\sqrt{\frac{L}{g}}$ et $\Delta x \cdot \Delta p \geq \frac{\hbar}{2}$.

$$
f(x) = \sum_{n=0}^{\infty} \frac{f^{(n)}(a)}{n!}(x - a)^n
$$

$$
\nabla \cdot \vec{E} = \frac{\rho}{\varepsilon_0}
$$

Et les quatre dernières dans le texte : $A = \pi r^2$, le volume $V = \frac{4}{3}\pi r^3$, la suite $u_{n+1} = q u_n$ et $\det(A - \lambda I) = 0$.

$$
\zeta(s) = \sum_{n=1}^{\infty} \frac{1}{n^s}
$$

$$
\hat{f}(\xi) = \int_{-\infty}^{\infty} f(x)\,e^{-2\pi i x \xi}\,dx
$$

$$
\sigma = \sqrt{\frac{1}{N}\sum_{i=1}^{N}(x_i - \mu)^2}
$$

$$
\frac{\partial u}{\partial t} = \alpha \frac{\partial^2 u}{\partial x^2}
$$

$$
\Gamma(z) = \int_0^\infty t^{z-1} e^{-t}\,dt
$$
EOF
mesure document-equations $ici/travail/equations.md

# Document « couverture » : une page avec couverture et icône.
sp_ram=$ici/travail/couverture-space
mkdir -p $sp_ram/couverture-doc
cp $ici/docs/cadre.png $sp_ram/couverture-doc/couverture.png
cat > $sp_ram/document-couverture.md << 'EOF'
---
title: Document avec couverture
icon: 🌅
cover: couverture-doc/couverture.png
---

# Document avec couverture

Une page avec couverture et icône pour mesurer la RAM.
EOF
u_ram=$(uuidgen)
json_ram="[{\"id\":\"$u_ram\",\"root\":{\"path\":\"$sp_ram\"},\"externals\":[],\"expanded\":[]}]"
defaults write $id SuperDownSpaces -data $(print -rn -- $json_ram | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $u_ram
mesure document-couverture $sp_ram/document-couverture.md
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null

# Document images défilé jusqu'au bout (décision 0.3.0, point 12 : 150 Mo au plus) : chaque photo est décodée
# réduite en devenant visible, le cache garde 50 Mo au plus.
pkill -x SuperDown; sleep 1
open -a $app $ici/docs/images.md --args -ApplePersistenceIgnoreState YES; sleep 4
$ici/pilote place $id 120 80 900 700; sleep 0.5; $ici/pilote clic 570 600; sleep 1
for i in $(seq 30); do $ici/pilote touche 121; sleep 0.4; done; sleep 4
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-images-defile : $f" | tee -a $sortie/mesures.txt
screencapture -x $sortie/document-images-defile.png
pic=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint_peak:" | head -1 | sed 's/.*phys_footprint_peak: *//')
echo "document-images pic de la séance : $pic" | tee -a $sortie/mesures.txt
pkill -x SuperDown; sleep 1

# Document tableaux défilé jusqu'au bout, puis une saisie dans la dernière colonne du premier tableau (la colonne
# s'élargit : ses 200 lignes sont remises en page).
pkill -x SuperDown; sleep 1
open -a $app $ici/travail/tableaux.md --args -ApplePersistenceIgnoreState YES; sleep 4
$ici/pilote place $id 120 80 900 700; sleep 0.5; $ici/pilote clic 570 600; sleep 1
$ici/pilote touche 121 150; sleep 3
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-tableaux-defile : $f" | tee -a $sortie/mesures.txt
screencapture -x $sortie/document-tableaux-defile.png
$ici/pilote touche 126 cmd; $ici/pilote touche 125 3; $ici/pilote touche 124 cmd
$ici/pilote taper ' et une suite bien plus longue pour élargir la colonne'; sleep 3
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-tableaux-saisie : $f" | tee -a $sortie/mesures.txt
screencapture -x $sortie/document-tableaux-saisie.png
pic=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint_peak:" | head -1 | sed 's/.*phys_footprint_peak: *//')
echo "document-tableaux pic de la séance : $pic" | tee -a $sortie/mesures.txt
pkill -x SuperDown; sleep 1

# Document long défilé jusqu'au bout (TextKit 2 met en page au fil du défilement), puis une saisie.
mkdir -p $ici/travail; cp $ici/docs/document-long.md $ici/travail/long.md
pkill -x SuperDown; sleep 1
open -a $app $ici/travail/long.md --args -ApplePersistenceIgnoreState YES; sleep 4
$ici/pilote place $id 120 80 900 700; sleep 0.5; $ici/pilote clic 570 600; sleep 1
$ici/pilote touche 121 150; sleep 3
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-long-defile : $f" | tee -a $sortie/mesures.txt
$ici/pilote touche 126 cmd; $ici/pilote taper 'Une saisie de quelques mots pour mesurer la mémoire après une modification.\n'; sleep 3
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-long-saisie : $f" | tee -a $sortie/mesures.txt
# Glisser ⋮⋮ le premier bloc vers le bas de la fenêtre et y rester (image fantôme + défilement automatique) : mesure
# pendant le glisser, puis après le dépôt (l'image est libérée).
$ici/pilote survol 260 185; sleep 0.5
$ici/pilote glisser 202 185 260 760 4 &
sleep 3
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-long-glisser : $f" | tee -a $sortie/mesures.txt
screencapture -x $sortie/document-long-glisser.png
wait; sleep 2
f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
echo "document-long-apres-glisser : $f" | tee -a $sortie/mesures.txt
pic=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint_peak:" | head -1 | sed 's/.*phys_footprint_peak: *//')
echo "document-long pic de la séance : $pic" | tee -a $sortie/mesures.txt
pkill -x SuperDown; sleep 1
# Visionneuses (0.4.0) : un Space avec une page, une photo de 12 Mpx et un PDF de 40 pages ; la RAM de l'app avant,
# pendant (PDF puis image ouverts par un clic dans la barre latérale) et après le retour à la page. Quick Look
# travaille dans ses propres processus (hors de l'empreinte de l'app) : leur mémoire résidente est notée à part.
sp=$ici/travail/visionneuses; rm -rf $sp; mkdir -p $sp
print -n -- 'Une page.' > $sp/Page.md
cp $ici/docs/images/photo-01.jpg $sp/photo.jpg; cp $ici/docs/document.pdf $sp/document.pdf
u=$(uuidgen)
pkill -x SuperDown; sleep 1
defaults delete $id SuperDownSpaces 2>/dev/null; defaults delete $id SuperDownOpenSpaces 2>/dev/null
defaults write $id SuperDownSpaces -data $(print -rn -- "[{\"id\":\"$u\",\"root\":{\"path\":\"$sp\"},\"externals\":[],\"expanded\":[],\"showOtherFiles\":true}]" | xxd -p | tr -d '\n')
defaults write $id SuperDownOpenSpaces -array $u
open $app --args -ApplePersistenceIgnoreState YES; sleep 5
$ici/pilote place $id 80 60 1100 720; sleep 0.5
ram() { # nom
    local f=$(footprint -p SuperDown --noCategories 2>/dev/null | grep -E "phys_footprint:" | head -1 | sed 's/.*phys_footprint: *//')
    local ql=$(ps -axo rss,comm | grep -iE "QuickLook|quicklook" | grep -v grep | awk '{s+=$1} END {printf "%d Mo", s/1024}')
    echo "visionneuses-$1 : $f (processus Quick Look : ${ql:-0 Mo})" | tee -a $sortie/mesures.txt
    screencapture -x $sortie/visionneuses-$1.png
}
$ici/pilote clic-nom $id AXTextField Page; sleep 2
ram avant
for tour in 1 2 3; do
    $ici/pilote clic-nom $id AXTextField document.pdf; sleep 4
    [[ $tour == 1 ]] && ram pdf
    $ici/pilote clic-nom $id AXTextField photo.jpg; sleep 4
    [[ $tour == 1 ]] && ram image
    $ici/pilote clic-nom $id AXTextField Page; sleep 3
done
ram apres
pkill -x SuperDown; sleep 1
grep -q " : $" $sortie/mesures.txt && { echo "✗ une mesure a échoué (app non lancée ?)"; exit 1 }
echo "✓ mesures faites"
