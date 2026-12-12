#!/usr/bin/env bash
# Télécharge XcodeGen (version et empreinte figées) dans outils/xcodegen/,
# ignoré par git. Sans Homebrew. Usage : outils/recuperer-xcodegen.sh
set -euo pipefail
cd "$(dirname "$0")"
version="2.46.0"
empreinte="4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806"
if [ -x xcodegen/bin/xcodegen ] && [ "$(xcodegen/bin/xcodegen --version)" = "Version: $version" ]; then
  echo "XcodeGen $version déjà là."; exit 0
fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/xcodegen.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$empreinte  $tmp/xcodegen.zip" | shasum -a 256 -c --quiet
unzip -q "$tmp/xcodegen.zip" -d "$tmp"
rm -rf xcodegen && mv "$tmp/xcodegen" xcodegen
xcodegen/bin/xcodegen --version
