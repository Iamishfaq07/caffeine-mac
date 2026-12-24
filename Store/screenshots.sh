#!/bin/bash
# Makes the App Store screenshots in Store/screenshots from the real panel.
set -euo pipefail
cd "$(dirname "$0")/.."
STORE=1 bash Tools/snapshot.sh .build/store-panels
mkdir -p Store/screenshots
swiftc Store/Screenshots.swift -o .build/store-screenshots
.build/store-screenshots .build/store-panels Store/screenshots
