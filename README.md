<h1 align="center">QuietShelf</h1>

<p align="center">
  <img src="docs/quit-from-dock.gif" width="440" alt="QuietShelf demo showing Music, Maps and Calculator quitting from the Dock while the cursor stays in Notes.">
</p>

<p align="center">
  <strong>Quit apps without switching to them.</strong><br>
  Hover over a running app in the Dock and click <strong>×</strong> to quit it.
</p>

<p align="center">
  <a href="https://github.com/Valexander7/QuietShelf/releases/latest/download/QuietShelf.dmg"><img src="docs/download.svg" width="254" height="48" alt="Download QuietShelf for Mac (.dmg)"></a><br>
  Free and open source · macOS 14+ · Apple silicon and Intel · <a href="https://github.com/Valexander7/QuietShelf/releases/latest">Release notes</a><br>
  <a href="#install-quietshelf">Install instructions</a> · <a href="#build-from-source">Build from source</a> · <a href="LICENSE">MIT license</a>
</p>

> **Mac security** · The installer and app are locally signed and haven’t been notarized by Apple. macOS may ask for approval or block the installer, the app or an updated copy. See [Apple’s guidance on downloaded apps](https://support.apple.com/en-us/102445) or [build from source](#build-from-source).

## Twelve apps open, five in sight

Pick the apps you reach for all day. QuietShelf keeps those icons together and tucks the other open apps into one blue folder.

<p align="center">
  <img src="docs/favorites.png" width="345" alt="Finder, Safari, Messages, Mail and Notes beside the blue Other Apps folder">
</p>

Hover over the blue folder for two seconds or click it to expand the other icons immediately. Pick one to switch apps. Move away and the row folds back up.

<p align="center">
  <img src="docs/expanded.png" width="783" alt="The same five favorites with seven more apps to the right of the folder. Music is magnified on hover.">
</p>

- **Jump straight to a browser tab.** Right-click Chrome or Brave and pick a tab by title. This works in the main row and inside the blue folder.
- **Make a favorite in one drag.** Drag an app left of the folder and drop it at the line. Drag it back onto the folder to unpin it. The app keeps running.
- **Quit from the Dock.** Hover over a running app and click the **×**. QuietShelf asks the app to quit normally, so it can offer to save your work. Pinned icons stay in place.
- **Find an icon by feel.** Hover to magnify nearby icons and see the app name. Keep the Dock at the bottom or move it to either side.
- **Stay up to date.** With version 1.5.4 or later, QuietShelf can download and install new releases while the shelf is idle.
- **Keep your desktop private.** No account, tracking or screen recording. Your app list, favorites and browser tabs stay on your Mac.

If you like [DockDoor Pro’s Stack Open Apps feature](https://pro.dockdoor.net/CHANGELOG#:~:text=Stack%20Open%20Apps%20into%20one%20dock%20icon), QuietShelf is a free alternative for grouping open apps. It’s an independent project focused on switching between apps. It doesn’t show individual window previews.

## Install QuietShelf

1. [Download QuietShelf.dmg](https://github.com/Valexander7/QuietShelf/releases/latest/download/QuietShelf.dmg) and open it.
2. Double-click **Install QuietShelf**, then choose **Install & Open** or **Update & Open**. The installer copies the app to your own Applications folder (`~/Applications`) and opens it. You can eject the disk image afterward.
3. Look for QuietShelf in your menu bar. Move the pointer to the middle of the bottom edge to reveal your favorites. If Apple’s Dock gets in the way, use the menu bar icon to change **Shelf Position** or choose **Keep Shelf Visible**.

The download includes Apple silicon and Intel builds targeting macOS 14 or later. Tested on Apple silicon with macOS 27.3.1. No developer tools are needed to use the installer.

**Coming from 1.5.1, 1.5.2 or 1.5.3?** Download the disk image once more and choose **Update & Open**. The installer recognizes the official releases in your own Applications folder. Your favorites and Dock setup stay in place. If you installed a custom build, [restore Apple’s Dock](#switch-back-to-apples-dock) and move the old copy aside before installing.

## Automatic updates

From 1.5.4, official installs check GitHub about once a day while QuietShelf is running. A verified new release downloads in the background. When you’re done using the shelf, QuietShelf briefly restarts. Your other apps stay open.

- **Check now** from the menu bar icon or by right-clicking the blue folder. Choose **Updates → Check for Updates…**.
- **Turn updates off** by unchecking **Updates → Update Automatically**. Manual checks still work.

QuietShelf verifies the signed release notice and the downloaded file before opening it. If the new version doesn’t launch, QuietShelf attempts to restore the previous copy. If macOS blocks that version, use **Check for Updates…** to retry. [Apple’s guidance](https://support.apple.com/en-us/102445) explains the alerts.

GitHub receives ordinary download requests, including your IP address. QuietShelf sends no app names, tab titles, favorites or account information. The updater works in the per-user Applications folder created by the installer.

## Set up your Dock

QuietShelf starts with a copy of your Dock favorites. Drag to rearrange them or right-click an icon for more options. Finder stays first. Drop outside the row to cancel a drag.

**Starting with 1.5.5, Install & Open turns off Apple Dock bouncing** for app launches and alerts. This keeps icons from peeking out of a hidden Dock. The Dock may briefly restart. Your Dock stays in place and your login settings stay the same. If QuietShelf is already your main Dock, the update applies this change once. Other existing installations keep their settings.

To use QuietShelf as your main Dock, right-click the blue folder or use the menu bar icon and choose **Use QuietShelf as My Dock**.

QuietShelf saves your Dock settings, requests launch at login, moves Apple’s Dock to the right, enables auto-hide and sets a one-day reveal delay. It restarts the Dock to apply those changes. Check the menu for login status. Apple’s Dock still runs and can appear in Mission Control. Choosing this mode also disables bouncing if QuietShelf hasn’t already set it up. The delay and alert bounce settings use undocumented preferences that may change with macOS updates.

## Hover and quit

Hover over **Other Apps** continuously for two seconds. Moving off the folder, starting a drag or opening a menu cancels the timer. Clicking still opens and closes the folder immediately.

The **×** appears on the upper-left corner of the hovered running app. Press and release on it to quit. Drag off the button to cancel. In an app’s shortcut menu, **X** also requests Quit. For a browser with open tabs, look under **Options**. QuietShelf never listens for X while you type in other apps. Finder, QuietShelf and closed apps have no Quit button.

## Switch browser tabs

Right-click or Control-click **Google Chrome** or **Brave** in the main row or the expanded folder. The current tab appears first with a checkmark. Up to eight titles appear directly. Hover over **More Tabs** for the rest or **Options** to manage favorites. Click a title to bring that tab forward. A regular click on the browser icon still opens the app.

On first use, macOS may ask if QuietShelf can control that browser. [Automation access](https://support.apple.com/guide/mac-help/allow-apps-to-automate-and-control-other-apps-mchl108e1718/mac) is optional and applies to the browser as a whole. QuietShelf asks the browser for regular windows only, uses titles and IDs for the menu, and switches to the tab you select. It skips private windows, never requests page contents or URLs and doesn’t save your tab list. If you decline, the other Dock controls still work.

## Switch back to Apple’s Dock

Choose **Restore Apple Dock and Quit** from the menu bar or by right-clicking the blue folder. QuietShelf restores saved settings, preserves later changes you made separately and removes the login item it added.

If QuietShelf stopped unexpectedly, reopen the installed app to restore your settings. **Option + Command + D** can bring Apple’s Dock back into view. Restore before moving QuietShelf to the Trash. If you never enabled replacement mode, choose **Restore Dock Bouncing and Quit** to return to your original bounce settings, or **Quit QuietShelf** if no settings were changed.

## How it works

The blue folder shows one icon per running app, including hidden apps. QuietShelf uses the regular macOS app list and skips background services and apps without a bundle identifier or bundle URL. It never reads your documents or captures your screen.

Your favorites are saved separately from Apple’s Dock. To start over, choose **Manage Favorites → Reload Favorites from Apple Dock**. QuietShelf reads the Dock’s icon sizes and running indicators, and respects Reduce Motion.

## Build from source

QuietShelf uses Swift and AppKit with no third-party packages. Install Apple’s Command Line Tools for Xcode if needed with `xcode-select --install`, then run the following commands in Terminal.

```sh
git clone https://github.com/Valexander7/QuietShelf.git
cd QuietShelf
./build.sh
open -R build/QuietShelf.app
```

Move the selected app into Applications and open it. Use `./build.sh --universal` to build both architectures. Source builds leave automatic updates out so an official release won’t replace your changes.

Run `./package.sh` from a logged-in Mac desktop to build a universal installer from source. It runs the tests, mounts the disk image out of sight, installs into a temporary directory and checks that the installed app works. The image and SHA-256 checksum are in `build/release/`.

For official releases, follow the [signed update publishing guide](docs/UPDATES.md). The release build produces the installer, update archive, signed notice and checksums together.

## Contributing

Found a problem? [Open an issue](https://github.com/Valexander7/QuietShelf/issues/new) with your macOS version, shelf position and steps to reproduce it. Crop out personal information from screenshots.

To test a change, run `./build.sh` and then `./test.sh` from a logged-in Mac desktop. Leave at least one regular app such as Terminal open besides Finder, Calculator and TextEdit. Tests use isolated settings and offscreen controls to check app lists, hover, dragging, all three edges, restoring preferences and the browser menu with sample tabs. The tests also time the folder hover and intercept Quit actions so they never quit your apps. An isolated, windowless test app also exercises a signed update, a failed restart, offline recovery and the update switch. The test suite never requests browser access or a release key. Local test previews in `build/` may show your app icons and are excluded from Git.

## License

[MIT](LICENSE). The build tool draws the QuietShelf icon. App icons in the examples belong to their respective owners and are loaded from macOS at runtime.

Built with AI assistance from OpenAI Codex.
