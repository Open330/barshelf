## What it counts

Downloads counts items currently in the selected folder whose last-modified time is strictly later than your last check. An older file edited after that check can count as new. A newly copied file with a preserved modification time at or before the check can be left out. Deleted files drop out of the current listing. The widget keeps no deletion history or deletion count.

- The card shows the folder name and the number of items it found. It uses up to the 500 most recently modified entries and displays **500+** when it reaches that limit. It lists the selected folder directly and skips dot-prefixed names.
- The list shows up to five of the most recently modified items with thumbnails. Items that meet the time rule get a **New** badge. The count covers the whole set of up to 500 entries, so it can exceed the number of badges you see. If you add Downloads to the menu bar, it shows the new count there.
- Click an item to open it, drag it to Finder or another app, or use the magnifying glass to reveal it in Finder.

## When the check time changes

The first successful folder read establishes the check time. After that, the folder watcher and reopening the popup can update the card while preserving the check time. Changing the folder setting also preserves it. The widget stores one check time for the widget.

**Review the list before using the card’s Refresh.** Both **Mark as Seen** and a manual **Refresh** advance the check time when the folder can be read. On the next reading, items modified at or before the new check time are no longer counted as new.

## Settings and permissions

| Setting | Default | Effect |
| --- | --- | --- |
| Folder | `~/Downloads` | Selects the folder to watch for changes. |

The widget requires BarShelf 0.7.32 or later. Its permissions cover reading `~/Downloads` and saving the last check time in widget storage. Selecting another folder with the **Folder** picker also grants this widget read access to that folder. The card updates from folder changes without periodic polling.

For the folder list and count, BarShelf reads metadata such as names, paths and modification times. For the visible thumbnails, BarShelf can pass an allowed path to macOS Quick Look, which may read the file to generate a preview.

## If the folder or a file is missing

- If the card says **Folder not found**, select the folder again in widget settings, especially if you moved or renamed it. If access is pending or was denied, review the widget’s decision in **BarShelf Settings → Privacy**. [Permissions and troubleshooting](/guides/permissions-and-troubleshooting/)
- If a file is missing, check its folder and modification time in Finder. Use Finder or [Recent Files](/widgets/recent-files-grid/) to find files outside the five shown on the card, or to recover your place if you refreshed before reviewing them.
- If the browser does not open BarShelf, use **⋯ → Add Widget…** in the app and search for Downloads, or use **Install from URL…** with the package URL. To install a downloaded package in Terminal, first set up the separate BarShelf CLI, then run `barshelf install ./downloads-new.mbw` from the folder containing the package. [BarShelf CLI setup](/guides/build-a-widget/)

For a worked example of finding yesterday’s files and checking today’s changes, follow the [file workflow guide](/guides/work-with-files/).
