#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Sift
bin="$(swift build -c release --show-bin-path)"
app="Sift.app"
mkdir -p .build/Sift.iconset "$app/Contents/MacOS" "$app/Contents/Resources"
swift Tools/Icon.swift .build/Sift.iconset
iconutil --convert icns --output "$app/Contents/Resources/Sift.icns" .build/Sift.iconset
install -m 755 "$bin/Sift" "$app/Contents/MacOS/Sift"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/LICENSE-DATA.txt "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --strict --verbose=1 "$app"
echo "Built $PWD/$app"
