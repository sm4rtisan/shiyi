#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p "$PWD/build/module-cache"
swiftc -D HISTORY_TESTS -target "$(uname -m)-apple-macosx12.0" -module-cache-path "$PWD/build/module-cache" \
    Sources/Core/*.swift \
    Sources/System/*.swift \
    Sources/UI/{ImageCanvas,ImageViewer,ImageText,ImagePin,PinContextMenu,Appearance,Icons}.swift \
    Tests/main.swift \
    -o "$PWD/build/test-clipboard" \
    -framework Carbon -framework Vision -Xlinker -weak_framework -Xlinker VisionKit
"$PWD/build/test-clipboard" "$@"
