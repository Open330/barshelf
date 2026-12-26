# BarShelf 0.7.52

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- The panel for allowing BarShelf follows the permission for as long as it is open. Taking the permission away again used to leave it saying that BarShelf is allowed.
- Automation settings no longer keep saying that macOS does not allow BarShelf once it does. An extension that was only waiting for the permission starts when you come back to Settings; one that is turned off says so.
- On macOS 27.3 the panel says what to do when BarShelf is already in the list.
- On macOS 27.3, macOS stops BarShelf from switching the input source when it may control only chosen apps. Such a shortcut did not work, and Settings gave the wrong reason. It now says why and what to do: allow the whole Mac, or remove the shortcut from your script and give its keys to the macOS input source shortcut.
- The panel moves up when it grows, so its buttons no longer end up behind the Dock.
- When BarShelf cannot move or focus a window, the message no longer starts with "Error:" or names a line that is not in your script.
