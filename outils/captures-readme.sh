#!/usr/bin/env zsh
# Recopie les captures du README (faites sur le second Mac par `SANS_COMPILER=1 outils/distant.sh captures`) de
# build.noindex/banc/captures/ dans docs/images/, converties en sRGB (le profil de l'écran du second Mac porte le nom
# du moniteur, et le web attend du sRGB), sans leurs métadonnées : seuls restent l'image et son profil de couleur
# (blocs PNG IHDR, PLTE, tRNS, iCCP, sRGB, gAMA, cHRM, IDAT, IEND ; EXIF, XMP, résolution et textes retirés).
#   outils/captures-readme.sh            → toutes les captures
#   outils/captures-readme.sh blocks …   → seulement celles-là (noms sans .png)
set -euo pipefail
cd "${0:A:h}/.."
source=build.noindex/banc/captures
[[ -d $source ]] || { echo "$source manque : lancer d'abord SANS_COMPILER=1 outils/distant.sh captures"; exit 1 }
noms=(${@:-${(f)"$(cd $source && ls *.png | sed 's/\.png$//')"}})
mkdir -p docs/images
srgb=$(mktemp -d)
trap 'rm -rf $srgb' EXIT
for n in $noms; do
    sips --matchTo '/System/Library/ColorSync/Profiles/sRGB Profile.icc' $source/$n.png --out $srgb/$n.png >/dev/null
done
python3 -I - $srgb docs/images $noms <<'PY'
import struct, sys, zlib
source, cible, *noms = sys.argv[1:]
gardes = {b'IHDR', b'PLTE', b'tRNS', b'iCCP', b'sRGB', b'gAMA', b'cHRM', b'IDAT', b'IEND'}
for nom in noms:
    b = open(f'{source}/{nom}.png', 'rb').read()
    assert b[:8] == b'\x89PNG\r\n\x1a\n', nom
    out, i, retires = [b[:8]], 8, set()
    while i < len(b):
        n, t = struct.unpack('>I4s', b[i:i + 8])
        if t in gardes: out.append(b[i:i + 12 + n])
        else: retires.add(t.decode())
        i += 12 + n
    open(f'{cible}/{nom}.png', 'wb').write(b''.join(out))
    print(f'docs/images/{nom}.png' + (f' (retiré : {", ".join(sorted(retires))})' if retires else ''))
PY
