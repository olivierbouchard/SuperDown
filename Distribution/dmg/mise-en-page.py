# Écrit la mise en page Finder du DMG de SuperDown (le .DS_Store du volume) sans piloter le Finder : appelé par
# `outils/dmg.sh --mise-en-page`, le volume « SuperDown » monté en écriture et caché (hdiutil -nobrowse).
#   uv run --with ds-store==1.3.3 --with mac-alias==2.2.3 python3 Distribution/dmg/mise-en-page.py /Volumes/SuperDown Distribution/dmg/DS_Store
# Recette du guide des apps Swift (chapitre 6, reprise de TaskMail, décision Q220). Mêmes réglages que la mise en
# page posée autrefois par le Finder (fenêtre 560 × 690, icônes 96 pt, positions ci-dessous, fond .background/fond.tiff) ; écarts : l'image de fond est désignée par un alias
# (bibliothèques de dmgbuild) au lieu d'un signet `pBBk`, et rien n'ouvre de fenêtre.
import sys
from ds_store import DSStore
from mac_alias import Alias

volume, sortie = sys.argv[1:]
fond = Alias.for_file(f"{volume}/.background/fond.tiff")

with DSStore.open(sortie, "w+") as d:
    d["."]["bwsp"] = {
        "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ContainerShowSidebar": False,
        "ShowSidebar": False, "WindowBounds": "{{200, 120}, {560, 690}}",
    }
    d["."]["icvp"] = {
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": fond.to_bytes(),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "arrangeBy": "none",
        "showIconPreview": True, "showItemInfo": False, "labelOnBottom": True, "textSize": 13.0, "iconSize": 96.0,
    }
    d["."]["vSrn"] = ("long", 1)
    for nom, position in {"SuperDown.app": (140, 140), "Applications": (420, 140),
                          "command.txt": (450, 342), ".background": (280, 515)}.items():
        d[nom]["Iloc"] = position
print(f"Mise en page écrite : {sortie}")
