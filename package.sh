#!/bin/bash
# Build a per-user installer from source and test its actual disk image.
set -euo pipefail
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/cache}"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
mkdir -p build/release "$CLANG_MODULE_CACHE_PATH"
case "${1:-}" in
  "") ./build.sh --universal ;;
  --release) ./build.sh --release ;;
  *) echo "Usage: ./package.sh [--release]" >&2; exit 2 ;;
esac
./test.sh

work=$(mktemp -d "$PWD/build/package.XXXXXXXX")
image="$work/QuietShelf.dmg"
mount="$work/mount"
mounted=0
cleanup() {
  if (( mounted )); then hdiutil detach "$mount" -quiet || return 1; fi
  # Only the directory made by mktemp for this invocation.
  if [[ "$work" == "$PWD"/build/package.???????? ]]; then rm -rf "$work"; fi
}
trap cleanup EXIT
installer="$work/disk/Install QuietShelf.app"
contents="$installer/Contents"
launcher="$contents/MacOS/InstallQuietShelf"
payload="$contents/Helpers/QuietShelf.app"
mkdir -p "$contents"/{MacOS,Resources,Helpers} "$mount"
cp -X Installer/Info.plist "$contents/"
for key in CFBundleVersion CFBundleShortVersionString; do
  plutil -insert "$key" -string "$(plutil -extract "$key" raw Info.plist)" "$contents/Info.plist"
done
cp -X LICENSE "$contents/Resources/"
app=build/QuietShelf.app
cp -X "$app/Contents/Resources/QuietShelf.icns" "$contents/Resources/"

# Copy only the four files in a clean build. Never ship local previews or preferences.
for file in Info.plist MacOS/QuietShelf Resources/QuietShelf.icns _CodeSignature/CodeResources; do
  mkdir -p "$payload/Contents/$(dirname "$file")"
  cp -X "$app/Contents/$file" "$payload/Contents/$file"
done
codesign --verify --strict --all-architectures "$payload"
shared=(Installer/InstallPlan.swift Updates/Release.swift Updates/UpdateInstall.swift)
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -target "$arch-apple-macosx14.0" -O \
    -module-cache-path "$CLANG_MODULE_CACHE_PATH" "${shared[@]}" Installer/Installer.swift \
    -o "$work/installer-$arch"
done
xcrun lipo -create "$work/installer-arm64" "$work/installer-x86_64" -output "$launcher"
for exe in "$launcher" "$payload/Contents/MacOS/QuietShelf"; do
  arches=" $(xcrun lipo -archs "$exe") "
  [[ "$arches" == *" arm64 "* && "$arches" == *" x86_64 "* ]]
done
codesign --force --sign - --options runtime --identifier org.quietshelf.installer "$installer"
codesign --verify --deep --strict --all-architectures "$installer"
"$launcher" --check

if diskutil image create from --help 2>&1 | grep -q -- '--volumeName'; then
  diskutil image create from --format UDZO --volumeName QuietShelf "$work/disk" "$image"
else
  hdiutil create -quiet -volname QuietShelf -srcfolder "$work/disk" -fs HFS+ -format UDZO "$image"
fi
hdiutil verify -quiet "$image"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image"
mounted=1
mountedApp="$mount/Install QuietShelf.app"
codesign --verify --deep --strict --all-architectures "$mountedApp"
"$mountedApp/Contents/MacOS/InstallQuietShelf" --check
xcrun swiftc -swift-version 5 -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  "${shared[@]}" Tests/InstallerTest.swift -o build/InstallerTest
build/InstallerTest "$mountedApp/Contents/Helpers/QuietShelf.app"
hdiutil detach "$mount" -quiet
mounted=0
# Publish only a self-consistent set. The updater receives exactly the app
# tested inside the disk image, never the interactive installer.
out="$work/output"
mkdir -p "$out"
mv "$image" "$out/QuietShelf.dmg"
assets=(QuietShelf.dmg)
if [[ "${1:-}" == --release ]]; then
  version="$(plutil -extract CFBundleShortVersionString raw "$payload/Contents/Info.plist")"
  archive="QuietShelf-$version.zip"
  # Package only the sealed app files. Avoid adding AppleDouble metadata
  # from the build machine to each archive entry.
  (cd "$contents/Helpers" && /usr/bin/zip -X -q -r "$out/$archive" QuietShelf.app)
  ditto -x -k "$out/$archive" "$work/unpacked"
  diff -qr "$payload" "$work/unpacked/QuietShelf.app"
  codesign --verify --strict --all-architectures "$work/unpacked/QuietShelf.app"
  ./sign-update.sh sign "$payload" "$out"
  ./sign-update.sh verify "$work/unpacked/QuietShelf.app" "$out"
  assets+=("$archive" QuietShelf-update.json)
fi
(cd "$out" && shasum -a 256 "${assets[@]}" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
for asset in "${assets[@]}" SHA256SUMS.txt; do mv "$out/$asset" "build/release/$asset"; done
echo "Tested installer ready in build/release/"
