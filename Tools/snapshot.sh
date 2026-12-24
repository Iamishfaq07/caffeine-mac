#!/bin/bash
# Renders the panel to PNG files:  bash Tools/snapshot.sh <folder>
set -euo pipefail
out="$(mkdir -p "$1" && cd "$1" && pwd)"
cd "$(dirname "$0")/.."
mkdir -p .build
sources=()
for file in Sources/*.swift; do [ "$file" = Sources/App.swift ] || sources+=("$file"); done
swiftc -parse-as-library -target "$(uname -m)-apple-macos12.0" "${sources[@]}" Tools/Snapshot.swift -o .build/snapshot
.build/snapshot "$out"
