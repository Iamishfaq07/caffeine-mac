#!/bin/bash
# Asks this Mac's on-device model the questions Caffeine asks and shows how well it does:  bash Tools/try-intelligence.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
sources=()
for file in Sources/*.swift; do [ "$file" = Sources/App.swift ] || sources+=("$file"); done
swiftc -parse-as-library -target "$(uname -m)-apple-macos12.0" "${sources[@]}" Tools/TryIntelligence.swift -o .build/try-intelligence
.build/try-intelligence
