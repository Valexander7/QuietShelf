#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/cache}"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
target="$(uname -m)-apple-macosx14.0"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
flags=(-swift-version 5 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH")
if (( ${sdk%%.*} >= 26 )); then flags+=(-D HAS_GLASS); fi
app="build/QuietShelf.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$CLANG_MODULE_CACHE_PATH"
xcrun swiftc "${flags[@]}" -O Apps.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Main.swift -o "$app/Contents/MacOS/QuietShelf"
xcrun swiftc "${flags[@]}" Tools/Icon.swift -o build/MakeIcon
build/MakeIcon build/QuietShelf.iconset
iconutil -c icns build/QuietShelf.iconset -o "$app/Contents/Resources/QuietShelf.icns"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --identifier org.quietshelf.launcher "$app"
codesign --verify --strict "$app"
printf '%s\n' "Built $PWD/$app"
