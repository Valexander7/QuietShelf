#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/cache}"
target="$(uname -m)-apple-macosx14.0"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
flags=(-swift-version 5 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH")
if (( ${sdk%%.*} >= 26 )); then flags+=(-D HAS_GLASS); fi
mkdir -p build "$CLANG_MODULE_CACHE_PATH"
xcrun swiftc "${flags[@]}" Apps.swift Tests/AppsTest.swift -o build/AppsTest
build/AppsTest
xcrun swiftc "${flags[@]}" Apps.swift BrowserTabs.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Tests/InterfaceTest.swift -o build/InterfaceTest
build/InterfaceTest
xcrun swiftc "${flags[@]}" Apps.swift BrowserTabs.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Tests/DragTest.swift -o build/DragTest
build/DragTest
xcrun swiftc "${flags[@]}" Apps.swift BrowserTabs.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Tests/BrowserMenuTest.swift -o build/BrowserMenuTest
build/BrowserMenuTest
xcrun swiftc "${flags[@]}" Apps.swift BrowserTabs.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Tests/HoverTest.swift -o build/HoverTest
build/HoverTest
build/QuietShelf.app/Contents/MacOS/QuietShelf --check
