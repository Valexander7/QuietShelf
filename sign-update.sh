#!/bin/bash
# Maintainer tool. Normal app builds and tests never need Keychain access.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/cache
signer=build/SignUpdate
sources=(Updates/Release.swift Tools/ReleaseSigner.swift Tools/SignUpdate.swift)
for source in "${sources[@]}" "$0"; do
  if [[ ! -x "$signer" || "$source" -nt "$signer" ]]; then
    xcrun swiftc -swift-version 5 -module-cache-path "$PWD/build/cache" "${sources[@]}" -o "$signer"
    codesign --force --sign - --options runtime --identifier org.quietshelf.release-signer "$signer"
    break
  fi
done
codesign --verify --strict "$signer"
exec "$signer" "$@"
