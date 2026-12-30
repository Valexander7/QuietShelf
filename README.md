<p align="center">
  <img src="docs/icon.png" width="88" height="88" alt="">
</p>

<h1 align="center">QuietShelf</h1>

<p align="center">
  <strong>Keep your apps open. Keep your Dock short.</strong><br>
  A free, open-source Dock for Mac.
</p>

<p align="center">
  <a href="#try-quietshelf">Build it on your Mac</a> ·
  <a href="#switch-back-to-apples-dock">Switch back</a> ·
  <a href="LICENSE">MIT license</a>
</p>

## Twelve apps open, five in sight

Pick the apps you reach for all day. QuietShelf keeps those icons together and tucks the other open apps into one blue folder.

<p align="center">
  <img src="docs/favorites.png" width="345" alt="Finder, Safari, Messages, Mail and Notes beside the blue Other Apps folder">
</p>

Click the folder and the other icons slide into the same row. Click one to switch apps. Move away and the row folds back up.

<p align="center">
  <img src="docs/expanded.png" width="783" alt="The same five favorites with seven more apps to the right of the folder. Music is magnified on hover.">
</p>

- **Make a favorite in one drag.** Drag an app left of the folder and drop it at the line. Drag it back onto the folder to unpin it. The app keeps running.
- **Find an icon by feel.** Hover to magnify nearby icons and see the app name. Keep the Dock at the bottom or move it to either side.
- **Keep your desktop private.** QuietShelf runs locally. It needs no account, network connection, Accessibility permission or Screen Recording permission.

If you like [DockDoor Pro’s Stack Open Apps feature](https://pro.dockdoor.net/CHANGELOG#:~:text=Stack%20Open%20Apps%20into%20one%20dock%20icon), QuietShelf is a free alternative for grouping open apps. It’s an independent project focused on switching between apps. It doesn’t show individual window previews.

## Try QuietShelf

This is a **source release**. You’ll need a Mac, Apple’s Command Line Tools for Xcode and a few minutes to build it. QuietShelf uses Swift and AppKit with no third-party packages. It targets macOS 14 or later. Tested on Apple silicon with macOS 27.3.1.

If you need the command line tools, run `xcode-select --install` in Terminal and finish the installation first.

```sh
git clone https://github.com/Valexander7/QuietShelf.git
cd QuietShelf
./build.sh
open -R build/QuietShelf.app
```

1. Finder selects the app you just built. Move it to Applications and open it. The build is signed locally on your Mac.
2. Move your pointer to the middle of the bottom edge. If Apple’s Dock is in the way, use the QuietShelf menu bar icon to change **Shelf Position** or choose **Keep Shelf Visible**.
3. QuietShelf starts with a copy of your Dock favorites. Drag to rearrange them or right-click an icon for more options. Finder stays first. Drop outside the row to cancel a drag.

**Apple’s Dock settings stay as they are until you opt in.** To use QuietShelf as your main Dock, right-click the blue folder or use the menu bar icon and choose **Use QuietShelf as My Dock**.

QuietShelf saves your Dock settings, requests launch at login, moves Apple’s Dock to the right, enables auto-hide and sets a one-day reveal delay. It restarts the Dock to apply those changes. Check the menu for login status. Apple’s Dock still runs and can appear in Mission Control. The delay uses an undocumented preference that could change with macOS updates.

## Switch back to Apple’s Dock

Choose **Restore Apple Dock and Quit** from the menu bar or by right-clicking the blue folder. QuietShelf restores saved settings, preserves later changes you made separately and removes the login item it added.

If QuietShelf stopped unexpectedly, reopen the installed app to restore your settings. **Option + Command + D** can bring Apple’s Dock back into view. Restore before moving QuietShelf to the Trash. If you never enabled replacement mode, just quit QuietShelf.

## How it works

The blue folder shows one icon per running app, including hidden apps. QuietShelf uses the regular macOS app list and skips background services and apps without a bundle identifier or bundle URL. It never reads your documents or captures your screen.

Your favorites are saved separately from Apple’s Dock. To start over, choose **Manage Favorites → Reload Favorites from Apple Dock**. QuietShelf reads the Dock’s icon sizes and running indicators, and respects Reduce Motion.

## Contributing

Found a problem? [Open an issue](https://github.com/Valexander7/QuietShelf/issues/new) with your macOS version, shelf position and steps to reproduce it. Crop out personal information from screenshots.

To test a change, run `./build.sh` and then `./test.sh` from a logged-in Mac desktop. Leave at least one regular app such as Terminal open besides Finder, Calculator and TextEdit. Tests use isolated settings and offscreen controls to check app lists, hover, dragging, all three edges and restoring preferences. Local test previews in `build/` may show your app icons and are excluded from Git.

## License

[MIT](LICENSE). The build tool draws the QuietShelf icon. App icons in the examples belong to their respective owners and are loaded from macOS at runtime.

Built with AI assistance from OpenAI Codex.
