#!/bin/bash
# Draws the app icon:  bash Tools/icon.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/AppIcon.iconset
sources=()
for file in Sources/*.swift; do [ "$file" = Sources/App.swift ] || sources+=("$file"); done
swiftc -parse-as-library -target "$(uname -m)-apple-macos12.0" "${sources[@]}" Tools/Icon.swift -o .build/icon
.build/icon .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o Resources/AppIcon.icns
cp .build/AppIcon.iconset/icon_512x512.png assets/icon.png
