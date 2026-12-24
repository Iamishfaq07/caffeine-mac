#!/bin/bash
# Packs Caffeine.app into Caffeine.dmg, then opens the image and checks it. Run build.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 -m venv .build/dmg
.build/dmg/bin/pip install -q dmgbuild==1.6.7 ds_store==1.3.4 mac_alias==2.2.4
rm -f Caffeine.dmg
.build/dmg/bin/dmgbuild -s Installer/settings.py Caffeine Caffeine.dmg

mount="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" Caffeine.dmg
trap 'hdiutil detach -quiet "$mount" || hdiutil detach -force "$mount"' EXIT
codesign --verify --deep --strict "$mount/Caffeine.app"
[ "$(readlink "$mount/Applications")" = /Applications ]
[ -s "$mount/.DS_Store" ]
echo "ok: Caffeine.dmg holds a valid app and a link to Applications"
