# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- An app update no longer discards edits you made to a built-in widget when you also changed its version, or when BarShelf's record of installed widgets was lost. The update still installs, and your files are kept in the `replaced-widgets` folder next to `widgets`. This covers edits BarShelf first sees from this version on: copy a widget yourself first if you also changed its version under an earlier BarShelf.
- One-time codes you copy from OTP Codes are marked as secrets, as Bitwarden's already were, so clipboard managers that respect the mark do not keep them. Clipboard Shelf respects the mark too: until now it recorded codes and passwords copied from BarShelf, 1Password and others in its history.
- A one-time code that has expired, such as the last ones shown when the popup reopens, is faded, and pressing it gets a new code instead of copying one that will be refused.
- Return in a list's search field presses the only match when all it offers is one thing to copy or open: type an account's name in OTP Codes and press Return to copy its code.
- Developer Inbox no longer notifies again about a review request that dropped out of the first ten and came back, shows `10+` when a list is full, and skips the notifications request while notifications are hidden.
- Site Monitor no longer reports a site as down when its server refuses a partial request (416): it asks once more for the whole page. Its command changed for this, so it asks you to allow it again, and it does not check the site until you do.
- Project Status says "3 changes" rather than "3 changed", and notes that a new folder counts as one.
- Settings ▸ Menu Bar says when a widget has no chip because the cluster is full.
- A widget's gallery page says when it cannot be used as a macOS desktop widget, and why.
- Workflow widgets can skip a source with `when` and keep a bounded history with `array.recent`.
- An auto-hidden BarShelf Dock no longer slides out while you work on a display beside or below it, stays out while a folder's grid is open, and notices a full-screen app on the display it follows the pointer to.
- With the dock set to Instead of the Apple Dock, updating from inside BarShelf no longer leaves the Apple Dock showing beside it.
- `barshelf dock list` and `barshelf dock use` report a damaged Dock settings file and leave it in place. They used to move it away and show an empty profile, so BarShelf never warned about it.
- Turning a widget on while the menu bar is full no longer pushes out one that is already there.
- VoiceOver reads a widget's value in the Classic Dock, or why it couldn't refresh, instead of only its name.
- When Open at login can't be changed, BarShelf says where to change it and opens Login Items for you.
- A running Focus Timer or Break Reminder keeps counting and still notifies after you install, update or edit a widget. The timer used to stop silently until you opened its card again. Clipboard Shelf also keeps its unpinned history when another widget changes.
- Copying long text with an emoji near the 75th character no longer freezes Clipboard Shelf. Script widgets that cut an emoji in half when shortening text keep working too.
- A permission request says when a widget may connect to any server, and how many servers it asks for beyond the first four, with the full list under Details.
- A widget allowed to run a command such as `gh` runs the one installed on your Mac, never a file of the same name from a widget's folder. A widget that ships its own script declares it by path (`./gh`).
