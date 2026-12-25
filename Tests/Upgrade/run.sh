#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
suite="shiyi.upgrade.tests.$(uuidgen)"
mkdir -p build/module-cache
git archive b2b6490 Sources/Core | tar -x -C "$tmp"
flags=(-module-cache-path "$PWD/build/module-cache" -framework Vision)
swiftc -D LEGACY "${flags[@]}" "$tmp"/Sources/Core/{ClipboardStore,SearchHighlight,SearchField}.swift Tests/Upgrade/main.swift -o "$tmp/old"
swiftc "${flags[@]}" Sources/Core/{ClipboardStore,SearchHighlight,SearchField,HistoryDatabase}.swift Tests/Upgrade/main.swift -o "$tmp/new"
"$tmp/old" "$suite" "$tmp" legacy
"$tmp/new" "$suite" "$tmp" upgrade
"$tmp/new" "$suite" "$tmp" restart
"$tmp/old" "$suite" "$tmp" downgrade
"$tmp/new" "$suite" "$tmp" return
"$tmp/new" "$suite" "$tmp" clear
"$tmp/new" "$suite" "$tmp" empty
