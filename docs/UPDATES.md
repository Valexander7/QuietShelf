# Publishing QuietShelf updates

The public disk image is the first install. Starting with 1.5.4, the app checks [the latest signed release notice](https://github.com/Valexander7/QuietShelf/releases/latest/download/QuietShelf-update.json) over HTTPS. Each stable release needs the notice, its matching ZIP and the regular installer. Uploading a disk image alone will leave the automatic updater unable to find that release.

## Build a stable release

1. Update the three-part version and increase the integer build number in `Info.plist`. The Git tag must be `v` followed by the exact version. Use a fresh tag for each release.
2. On the signing Mac, review the source and run `./package.sh --release` from a logged-in desktop. The tests launch isolated copies, simulate a failed start, and exercise a real automatic restart. They use a one-time key that never enters the login Keychain.
3. Check the fresh installer and the matching signed archive. The command below verifies the release notice and archive using only the public key. Both Mac architectures are included.

```sh
./sign-update.sh verify build/QuietShelf.app build/release
(cd build/release && shasum -a 256 -c SHA256SUMS.txt)
```

4. Commit the reviewed source and tag that exact commit. Create a draft GitHub release with the four matching files listed below. Confirm the file sizes and hashes before publishing it as **Latest**. Do not point the latest release at a prerelease or a disk image without a signed feed.

| File | Purpose |
| --- | --- |
| `QuietShelf.dmg` | Interactive first install and upgrades from 1.5.1 through 1.5.3 |
| `QuietShelf-<version>.zip` | The same app bundle as the installer, without installer UI |
| `QuietShelf-update.json` | Signed version, build, minimum macOS, bundle ID, archive size and SHA-256 |
| `SHA256SUMS.txt` | Download checksums for those three files |

5. Download the public notice through the **Latest** link and the ZIP from its versioned URL. Run the same verification against the downloaded directory. Check that the current app reports no update and a previous release identifies the new build. Keep prior versioned assets available.

For a one-time migration check, compile `Tests/UpgradeTest.swift` with `Installer/InstallPlan.swift`, `Updates/Release.swift` and `Updates/UpdateInstall.swift`. Pass the new app followed by extracted copies of the older official app bundles. The test only writes inside a disposable home.

## Trust and recovery

The pinned public key is in `Updates/UpdatePublicKey.txt`. The maintainer tool stores the private Ed25519 key in the Mac login Keychain. The app only contains the public key. Keep a secure backup of the signing Mac’s Keychain. Losing the key requires another manual upgrade to establish a new trust relationship.

For a new independent project, set your own bundle identity, Keychain item and repository URLs and remove the upstream migration list. Initialize its own public key once with `./sign-update.sh initialize`. The command refuses to overwrite an existing public key. Never put secret keys in the repository, a release, a command argument or a build log.

A release notice contains the exact signed payload and signature as Base64. QuietShelf uses Apple CryptoKit to verify the signature, derives the download URL from the signed version, and checks the bounded archive before extraction. A newer version and build, compatible macOS, matching bundle identity, embedded key and valid app code signature are required. A bad signature, interrupted download or missing file leaves the running app in place.

Updates are limited to the user’s own Applications folder. QuietShelf waits until the shelf is idle, exchanges the two copies atomically and asks macOS to launch the new copy in the background. The old process waits until the new one finishes launching. A failed launch triggers a swap back. The previous app is normally kept under `~/Library/Application Support/QuietShelf/Previous.backup`. If recovery is interrupted, look in the same folder for an update directory before making further changes.

The release signature is separate from Apple Developer ID and notarization. macOS can still ask for approval or prevent a launch. The updater never requests administrator access or changes Mac security settings.
