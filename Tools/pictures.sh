#!/bin/bash
# Makes the README pictures in assets/ from the real panel:  bash Tools/pictures.sh
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf .build/panels
bash Tools/snapshot.sh .build/panels
swiftc Tools/Pictures.swift -o .build/pictures
.build/pictures .build/panels assets
