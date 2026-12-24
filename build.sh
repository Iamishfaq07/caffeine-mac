#!/bin/bash
# Builds Caffeine.app next to this script.
#
#   bash build.sh                 # build for this Mac
#   UNIVERSAL=1 bash build.sh     # build for both Apple silicon and Intel
#
# Set SIGN_IDENTITY to a "Developer ID Application" certificate to build an app that Apple can notarize.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Installing Xcode Command Line Tools..."
  xcode-select --install || true
  echo "Run 'bash build.sh' again when the install finishes."
  exit 1
fi

APP="Caffeine.app"
BIN="$APP/Contents/MacOS/Caffeine"
MIN_MACOS="12.0"

rm -rf "$APP" .build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build

compile() {
  swiftc -O -parse-as-library \
    -target "$1-apple-macos${MIN_MACOS}" \
    Sources/*.swift \
    -o "$2"
}

if [ "${UNIVERSAL:-0}" = "1" ]; then
  echo "Building universal binary (arm64 + x86_64)..."
  compile arm64 .build/Caffeine-arm64
  compile x86_64 .build/Caffeine-x86_64
  lipo -create .build/Caffeine-arm64 .build/Caffeine-x86_64 -output "$BIN"
else
  ARCH="$(uname -m)"
  echo "Building for $ARCH..."
  compile "$ARCH" "$BIN"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi

echo ""
echo "Built $APP"
echo "Install:  cp -R $APP /Applications/ && open /Applications/$APP"
