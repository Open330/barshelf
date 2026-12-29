# Install BarShelf and set up your first shelf

Check whether your Mac is supported, open BarShelf for the first time, and put one useful widget where you can reach it.

## 1. Download the Mac app

You need an Apple Silicon Mac with macOS 14 or later. In the Apple menu, open **About This Mac** and check the chip and macOS version.

- Open the [latest official release](https://github.com/Open330/barshelf/releases/latest). If GitHub shows a list of assets, choose the one named `BarShelf-<version>-arm64.zip`.
- To verify the ZIP, follow the checksum steps below before opening it. Unzip it, move **BarShelf.app** to **Applications**, and open it. If you already use Homebrew, you can install the app with the command below.
- The separate CLI archive is for terminal work such as creating or packaging widgets. [Set up the BarShelf CLI](/guides/cli/). [Build a widget with a public JSON service](/guides/build-a-widget/).

```sh
brew install --cask open330/tap/barshelf
```

### Verify a ZIP download {#verify-download}

Save the app ZIP and `SHA256SUMS` from the same release in the same folder. The [home installation section](/#install) links both files for the published build. Run the following commands if you saved the files in Downloads.

```sh
cd ~/Downloads
shasum -a 256 -c --ignore-missing SHA256SUMS
```

Look for your app ZIP’s filename followed by **OK**. If it shows **FAILED** or the filename is absent, download the ZIP and checksum file again from the same official release. If macOS still blocks the verified app, send the alert text and your macOS version to [BarShelf support](https://github.com/Open330/barshelf/issues).

## 2. Open the shelf and add a widget

1. In the welcome window, choose the starter widgets you want to use. **Add and Allow** puts your next meeting, the weather and new downloads at the top; turn off the ones you do not want first. You can set up a shortcut and launch at login later.
2. Click the BarShelf icon in the menu bar. If the icon is out of view, reopen **BarShelf** from **Applications** to show the shelf.
3. Try [Today](/widgets/today/) to see the date, or [Quick Shelf](/widgets/quick-shelf/) for shortcuts to places you use frequently. If the card is missing, choose **⋯ → Add Widget…** and search the Gallery for its name.
4. For a widget with an access request, read the purpose and choose **Allow** or **Deny**. Widgets that come with BarShelf ask in the install window; others ask on their card. A web link that opens BarShelf brings you to a confirmation screen in the app.

## 3. Make it easy to return to

Open **⋯ → Edit Shelf** or press **⌘E** while the shelf is open. Drag the card you check most near the top, then press **Esc** or choose **Done**. Close and reopen the shelf to check that the card is where you put it. Use **⌘F** inside BarShelf to find a widget by name.

If a card is empty, check **Retry** or **Details** on its status message and see [permissions and troubleshooting](/guides/permissions-and-troubleshooting/). For a practical next step, [set up a focus session](/guides/focus-session/) or [put project files within reach](/guides/work-with-files/).
