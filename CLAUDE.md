# SuperDown

Éditeur markdown natif pour Mac, en Swift (AppKit + TextKit 2, SwiftUI pour les réglages), fluide et agréable
comme Notion : les symboles markdown ne sont jamais visibles, un menu « / » choisit la mise en forme, et chaque
document est un simple fichier `.md`. macOS 26 minimum. Priorité : consommer le moins de RAM possible.

## Notes de travail

La recherche, l'état du projet et le journal des décisions sont tenus par le propriétaire dans son dépôt privé ; ils ne sont pas publiés ici.

## Organisation

- `project.yml` : projet Xcode généré par XcodeGen (`SuperDown.xcodeproj` n'est pas versionné).
- `Packages/SuperDownKit/` : paquet Swift testé par `swift test` (dans ce dossier), en trois modules :
  `SuperDownCore` (sans interface : analyse du markdown, masquage, curseur, règles de saisie, échappement, menu
  « / »), `SuperDownEditor` (l'éditeur TextKit 2) et `SuperDownSpace` (Spaces, barre latérale).
- `SuperDown/` : l'app Mac (AppKit, NSDocument, TextKit 2 ; SwiftUI pour les réglages).
- `outils/` : scripts (compiler, vérifier, certificat, bancs sur le second Mac, mesure de RAM).

## Règles

- **Le propriétaire du projet décide ; Claude écrit le code et le teste.** Claude ne prend aucune décision seul,
  même technique : il pose la question avec une recommandation. Toute décision est notée par le
  propriétaire.
- **Le dépôt peut devenir public** : aucune information personnelle (noms, serveurs, chemins personnels,
  identifiants). L'identifiant réel, le certificat et l'adresse des mises à jour sont dans `Local.xcconfig` (non
  versionné, modèle `Local.example.xcconfig`) ; le serveur et les adresses des scripts de publication dans
  `outils/publication.local` (modèle `outils/publication.example`) ; l'alias du second Mac dans
  `outils/banc-hote.local` (non versionné). `outils/depot-public.sh` fabrique la copie publique et refuse s'il y
  trouve un motif de `outils/motifs-prives.local`.
- **Notes en français**, simples, en expliquant le vocabulaire technique. Les notes de travail sont tenues
  hors de ce dépôt.
- **Commit (message en français) et push après chaque changement.**
- **Tests d'abord** : un test qui échoue, le code, le test vert, une mutation qui le fait rougir. Rapporter ce
  qui est testé et ce qui ne l'est pas.
- **Rien ne s'ouvre sur l'écran du propriétaire sans le prévenir.** Les bancs qui ouvrent l'app, tapent ou
  mesurent la RAM tournent sur le second Mac (`outils/distant.sh`).
- **Le fichier n'est jamais réécrit sans raison** : ouvert puis enregistré sans modification, il reste identique
  octet pour octet ; une modification ne change que le passage concerné.
- **Licences** : on reprend les idées des logiciels étudiés, jamais leur code (sauf licence compatible notée).
- **Guide commun des apps Swift du propriétaire** (skill `/app-swift`) : tout piège ou décision d'uniformité
  appris ici y va aussi.
