#!/usr/bin/env python3
"""Fouille une app compilée avant sa publication (Q225) : aucun motif privé de outils/motifs-prives.local, aucun
chemin de dossier personnel (/Users/<compte>/, sauf /Users/Shared), dans aucun fichier de l'app (binaires compris).

    python3 outils/fouiller-app.py <app> <motifs> [--permis <texte>]… [--tiers <chemin relatif> <sha256>]…

--permis : un texte public accepté tel quel (sans tenir compte de la casse), retiré avant la fouille : le compte
GitHub du dépôt public, l'identifiant de l'app dans une version pont. --tiers : un fichier tiers dont le contenu n'est
pas fouillé tant que son empreinte est celle vérifiée (Q217). Code 1 et la liste « fichier : motif » si quelque chose
est trouvé (sans le texte autour)."""
import hashlib
import pathlib
import re
import sys


def main(argv: list[str]) -> int:
    app, motifs, reste = pathlib.Path(argv[0]), pathlib.Path(argv[1]), argv[2:]
    permis: list[bytes] = []
    tiers: dict[str, str] = {}
    i = 0
    while i < len(reste):
        if reste[i] == "--permis":
            permis.append(reste[i + 1].lower().encode())
            i += 2
        elif reste[i] == "--tiers":
            tiers[reste[i + 1]] = reste[i + 2]
            i += 3
        else:
            sys.exit(f"argument inconnu : {reste[i]}")
    lignes = [l.strip() for l in motifs.read_text().splitlines()]
    regles = [re.compile(l.encode(), re.IGNORECASE) for l in lignes if l and not l.startswith("#")]
    if not regles:
        sys.exit(f"{motifs} ne contient aucun motif.")
    regles.append(re.compile(rb"/Users/(?!Shared/)[A-Za-z0-9._-]+/", re.IGNORECASE))
    trouve = set()
    for f in sorted(p for p in app.rglob("*") if p.is_file() and not p.is_symlink()):
        relatif = str(f.relative_to(app))
        donnees = f.read_bytes()
        attendue = next((e for c, e in tiers.items() if relatif.endswith(c)), None)
        if attendue and hashlib.sha256(donnees).hexdigest() == attendue:
            donnees = b""
        texte = donnees.lower() + b"\n" + relatif.lower().encode()
        for p in permis:
            texte = texte.replace(p, b"")
        for r in regles:
            for m in r.finditer(texte):
                trouve.add(f"{relatif} : {m.group().decode(errors='replace')}")
    for t in sorted(trouve):
        print(t)
    return 1 if trouve else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
