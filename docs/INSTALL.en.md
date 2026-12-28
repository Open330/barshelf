# Install BarShelf

한국어: [INSTALL.md](INSTALL.md) (also covers how the updater checks a download, and building a release)

BarShelf needs an Apple Silicon Mac with macOS 14 or later. The script
widgets it comes with (Focus Timer, Break Reminder, Clipboard Shelf) need
nothing else from 0.7.55; before that, and for script widgets from elsewhere,
install [Deno](https://deno.land) (`brew install deno`).

## The app

### Download it

1. Open the [latest release](https://github.com/Open330/barshelf/releases/latest)
   and download `BarShelf-<version>-arm64.zip`.
2. Unzip it and move **BarShelf.app** to **Applications**.
3. Open BarShelf from **Applications**. Releases are signed with a Developer ID
   and notarized by Apple, so it opens with a normal double-click.
4. Follow the welcome window, then click the BarShelf icon in the menu bar.

To check the download first, save `SHA256SUMS` from the same release next to
the ZIP and run:

```bash
cd ~/Downloads
shasum -a 256 -c --ignore-missing SHA256SUMS
```

### Or use Homebrew

```bash
brew install --cask open330/tap/barshelf
```

If Homebrew refuses to load it "from untrusted tap", run the `brew trust`
command it suggests, then install again.

Then open **BarShelf** from **Applications**; Homebrew does not open it for you.

Next: [set up your first shelf](https://barshelf.jiun.dev/guides/start-here/).

## Updates

BarShelf checks GitHub for a new version when it starts and marks its menu bar
icon when there is one. Choose **⋯ ▸ Check for Updates…** to check yourself.

- Downloaded from GitHub: **Install and Relaunch** replaces the app in place,
  only when the download is signed by the same Developer ID.
- Installed with Homebrew: run `brew upgrade --cask barshelf`, then quit and
  reopen BarShelf.

## The `barshelf` command (optional)

Only needed to create, check and package widgets from Terminal.

```bash
brew install open330/tap/barshelf-cli
```

Or download `barshelf-cli-<version>-arm64.tar.gz` from the same release, unpack
it, and move `barshelf` and `bsf` to a folder you own that is on your `PATH`,
such as `~/.local/bin`.

To update, run `brew upgrade barshelf-cli` if Homebrew installed it, or
`barshelf upgrade` if you downloaded it. `barshelf upgrade` also updates a
downloaded copy of the app.

## Build from source

Needs Xcode and Swift 5.9 or later.

```bash
git clone https://github.com/Open330/barshelf.git
cd barshelf
bash scripts/build_app.sh
open dist/BarShelf.app
```

## If something goes wrong

### I can't find the BarShelf icon

Open **BarShelf** again from **Applications**: its window appears even when the
icon doesn't. Then check:

- **The menu bar is full, or the icon is behind the camera notch.** Hold ⌘ and
  drag icons you don't need out of the menu bar, or quit the apps that put them
  there.
- **On macOS 26 or later, BarShelf may be turned off.** Open **System Settings ▸
  Menu Bar** and turn BarShelf on in the list of apps. On macOS 27.3 the list
  opens from **Menu Bar Controls…** at the bottom; other versions may show it under
  **Allow in the Menu Bar**. If the icon doesn't come back, quit BarShelf (⌘Q in
  its window) and open it again.

### Other apps' icons are still in the menu bar

That is expected. BarShelf shows its own widgets behind one icon; it doesn't
hide or move icons that belong to other apps. If a widget replaces an app you
kept for its icon, quit that app or turn its icon off in its own settings.

### Something else

| What you see | What to do |
|---|---|
| "Unidentified developer" warning | Download the app again from the official release and check it against `SHA256SUMS`. If it stays, [open an issue](https://github.com/Open330/barshelf/issues) with your macOS version and the output of `spctl -a -vv -t exec /Applications/BarShelf.app`. |
| An "Install Deno" card | Update BarShelf to 0.7.55 or later. For a script widget from elsewhere, run `brew install deno`, then refresh the widget. |
| A widget is waiting or empty | See [permissions and troubleshooting](https://barshelf.jiun.dev/guides/permissions-and-troubleshooting/). |
