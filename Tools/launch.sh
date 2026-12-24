#!/bin/bash
# Makes the launch video from the real panel:  bash Tools/launch.sh <video.mp4> [short]
# Needs Apple Intelligence. The sleep history and battery level in it are made up.
set -euo pipefail
movie="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
rm -rf .build/launch
mkdir -p .build/launch/frames .build/launch/build
sources=()
for file in Sources/*.swift; do [ "$file" = Sources/App.swift ] || sources+=("$file"); done
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" "${sources[@]}" Tools/Launch.swift -o .build/launch/launch

# Something real to wait for: Caffeine itself, built ten times over with `swift build`, two jobs at a time
targets=""
for n in 0 1 2 3 4 5 6 7 8 9; do
  mkdir ".build/launch/build/Part$n"
  cp "${sources[@]}" ".build/launch/build/Part$n"
  targets="$targets .target(name: \"Part$n\", path: \"Part$n\"),"
done
printf '// swift-tools-version:5.7\nimport PackageDescription\nlet package = Package(name: "Caffeine", platforms: [.macOS(.v12)], targets: [%s])\n' "$targets" > .build/launch/build/Package.swift
(cd .build/launch/build && exec swift build -c release -j 2 > ../build.txt 2>&1) &
build=$!
trap 'kill $build 2>/dev/null || true' EXIT
sleep 3
.build/launch/launch .build/launch/frames "$movie" ${2:-}
