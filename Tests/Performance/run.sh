#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/module-cache
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp Sources/App/*.swift "$tmp/"
sed -i '' -e 's/shiyi.design-preview/shiyi.benchmark.\\(UUID().uuidString)/' -e 's/runPreviewCapture()/benchmark()/' "$tmp/Launcher.swift"
cp Tests/Performance/Benchmark.swift "$tmp/"
swiftc -O -whole-module-optimization -Xlinker -dead_strip -module-cache-path "$PWD/build/module-cache" "$tmp"/*.swift Sources/{Core,System,UI}/*.swift -framework Carbon -framework Vision -Xlinker -weak_framework -Xlinker VisionKit -o "$tmp/run"
for i in 1 2 3; do "$tmp/run" --render-preview; done
