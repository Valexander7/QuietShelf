#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/cache}"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
case "${1:-}" in
  "") archs=("$(uname -m)") ;;
  --universal|--release) archs=(arm64 x86_64) ;;
  *) echo "Usage: ./build.sh [--universal | --release]" >&2; exit 2 ;;
esac
sdk="$(xcrun --sdk macosx --show-sdk-version)"
flags=(-swift-version 5 -module-cache-path "$CLANG_MODULE_CACHE_PATH")
if (( ${sdk%%.*} >= 26 )); then flags+=(-D HAS_GLASS); fi
app="build/QuietShelf.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$CLANG_MODULE_CACHE_PATH"
# Build each slice with the same deployment target, then sign the final executable.
slices=()
for arch in "${archs[@]}"; do
  slice="build/QuietShelf-$arch"
  xcrun swiftc "${flags[@]}" -target "$arch-apple-macosx14.0" -O \
    Installer/InstallPlan.swift Updates/*.swift Apps.swift BrowserTabs.swift Shelf.swift Drag.swift DockLayout.swift DockMode.swift Controller.swift Main.swift -o "$slice"
  slices+=("$slice")
done
if (( ${#slices[@]} == 1 )); then
  cp "${slices[0]}" "$app/Contents/MacOS/QuietShelf"
else
  xcrun lipo -create "${slices[@]}" -output "$app/Contents/MacOS/QuietShelf"
fi
xcrun swiftc "${flags[@]}" Tools/Icon.swift -o build/MakeIcon
build/MakeIcon build/QuietShelf.iconset
iconutil -c icns build/QuietShelf.iconset -o "$app/Contents/Resources/QuietShelf.icns"
cp Info.plist "$app/Contents/"
if [[ "${1:-}" == --release ]]; then
  # Only the release build may replace itself. Source builds stay local.
  publicKey="$(cat Updates/UpdatePublicKey.txt)"
  [[ "$publicKey" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo 'Invalid release public key' >&2; exit 1; }
  plutil -insert QuietShelfUpdatePublicKey -string "$publicKey" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements QuietShelf.entitlements --identifier org.quietshelf.launcher "$app"
codesign --verify --strict "$app"
printf '%s\n' "Built $PWD/$app"
