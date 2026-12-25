# BarShelf 0.7.52

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- The panel for allowing BarShelf follows the permission for as long as it is open. Taking the permission away again used to leave it saying that BarShelf is allowed.
- Automation settings no longer keep saying that macOS does not allow BarShelf once it does. An extension that was only waiting for the permission starts when you come back to Settings; one that was turned off by losing it says that it is off.
- On macOS 27.3 the panel says what to do when BarShelf is already in the list.
