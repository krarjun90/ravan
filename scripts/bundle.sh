#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
products="$(swift build -c release --show-bin-path)"
app="build/Ravan.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$products/RavanApp" "$app/Contents/MacOS/Ravan"
cp "$products/ravan" "$app/Contents/Helpers/ravan"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Ravan.icns Resources/heads-*.png Resources/tray-*.png "$app/Contents/Resources/"
cp scripts/update.sh "$app/Contents/Resources/"
codesign --force --sign - --identifier local.arjun.ravan.cli "$app/Contents/Helpers/ravan"
codesign --force --sign - "$app"
echo "Built $app"
