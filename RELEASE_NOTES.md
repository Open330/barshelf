# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- One-time codes you copy from OTP Codes are marked as secrets, as Bitwarden's already were, so clipboard managers that respect the mark do not keep them. Clipboard Shelf respects the mark too: until now it recorded codes and passwords copied from BarShelf, 1Password and others in its history.
- A one-time code that has expired, such as the last ones shown when the popup reopens, is faded, and pressing it gets a new code instead of copying one that will be refused.
- Return in a list's search field presses the only match when all it offers is one thing to copy or open: type an account's name in OTP Codes and press Return to copy its code.
- An auto-hidden BarShelf Dock no longer slides out while you work on a display beside or below it, stays out while a folder's grid is open, and notices a full-screen app on the display it follows the pointer to.
