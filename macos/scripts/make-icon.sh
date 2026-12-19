#!/bin/bash
# Redraws macos/Resources/AppIcon.icns, and the README's docs/logo.png, from
# make-icon.swift. Only needed when the icon changes; both are committed.
set -euo pipefail
cd "$(dirname "$0")/.."
set_dir="$(mktemp -d)/AppIcon.iconset"
swift scripts/make-icon.swift "$set_dir"
mkdir -p Resources
iconutil -c icns "$set_dir" -o Resources/AppIcon.icns
cp "$set_dir/icon_128x128@2x.png" ../docs/logo.png
echo "✓ macos/Resources/AppIcon.icns, docs/logo.png"
