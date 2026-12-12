#!/usr/bin/env bash
# Vérifications hors écran des réglages de l'app, aussi lancées avant publication.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp outils/reglages-tests.swift "$tmp/main.swift"
swiftc SuperDown/App/SettingsSelection.swift "$tmp/main.swift" -o "$tmp/test"
"$tmp/test"
python3 outils/reglages-accessibilite.py
