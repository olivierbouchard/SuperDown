#!/usr/bin/env python3
"""Les formulaires passent par les composants qui nomment les contrôles pour VoiceOver."""
from pathlib import Path
import re
import sys

settings = Path('SuperDown/App/SettingsWindow.swift').read_text()
welcome = Path('SuperDown/App/WelcomeWindow.swift').read_text()
rows_path = Path('SuperDown/App/SettingRows.swift')
errors = []
for name, source in (('SettingsWindow.swift', settings), ('WelcomeWindow.swift', welcome)):
    if re.search(r'(?<!\w)(?:Picker|Toggle)\s*[({]', source):
        errors.append(name + ' utilise un Picker ou Toggle direct')
if 'SettingsPageTitle(title: selection.tab.title)' not in settings or 'window.titleVisibility = .hidden' not in settings \
        or 'window.title = L("SuperDown Settings")' not in settings:
    errors.append('Les réglages montrent le nom de la page, et la fenêtre garde son nom sans le dessiner')
if not re.search(r'isOn: \$model\.updateNotify\)\n\s*NotificationPermissionRow\(', settings):
    errors.append("L'onglet Updates montre l'état des notifications sous « Notify me when a new version is available »")
if not rows_path.exists():
    errors.append('Les composants communs manquent')
else:
    rows = rows_path.read_text()
    for component in ('SettingPicker', 'SettingToggle'):
        block = rows.split('struct ' + component, 1)
        body = block[1].split('\nstruct ', 1)[0] if len(block) == 2 else ''
        if '.accessibilityLabel(Text(title))' not in body or '.accessibilityHint(Text(detail ?? ""))' not in body:
            errors.append(component + ' doit exposer son nom et son aide')
groups = re.findall(r'SettingsTabGroup\((nil|L\("[^"]+"\)), \[([^]]+)\]\)', settings)
if groups != [('nil', '.general'), ('L("Documents")', '.editor, .spaces, .viewers'), ('L("SuperDown")', '.updates')]:
    errors.append('Les groupes doivent suivre General, Documents et SuperDown')
if errors:
    for error in errors: print('✗', error)
    sys.exit(1)
print('✓ Contrôles accessibles et groupes General, Documents, SuperDown')
