#!/bin/bash
# Packs Caffeine.app into Caffeine.dmg, then opens the image and checks it. Run build.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 -m venv .build/dmg
# The newest versions that run on the Python 3.9 in Apple's Command Line Tools
.build/dmg/bin/pip install -q dmgbuild==1.6.5 ds_store==1.3.1 mac_alias==2.2.2
rm -f Caffeine.dmg
.build/dmg/bin/dmgbuild -s Installer/settings.py Caffeine Caffeine.dmg
[ -z "${SIGN_IDENTITY:-}" ] || codesign --timestamp --sign "$SIGN_IDENTITY" Caffeine.dmg

mount="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" Caffeine.dmg
trap 'hdiutil detach -quiet "$mount" || hdiutil detach -force "$mount"' EXIT
codesign --verify --deep --strict "$mount/Caffeine.app"
[ "$(readlink "$mount/Applications")" = /Applications ]
.build/dmg/bin/python - "$mount/.DS_Store" <<'PY'
import sys
from ds_store import DSStore
with DSStore.open(sys.argv[1], "r") as store:
    window = {entry.code: entry.value for entry in store if entry.filename == "."}
assert window[b"icvp"]["backgroundType"] == 2, "no background picture"
assert b"pBBk" not in window, "macOS 26 would hide the background picture"
PY
echo "ok: Caffeine.dmg holds a valid app, a link to Applications and the background"
