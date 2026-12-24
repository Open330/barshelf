# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- One-time codes you copy from OTP Codes are marked as secrets, as Bitwarden's already were, so clipboard managers that respect the mark do not keep them. Clipboard Shelf respects the mark too: until now it recorded codes and passwords copied from BarShelf, 1Password and others in its history.
- A one-time code that has expired, such as the last ones shown when the popup reopens, is faded, and pressing it gets a new code instead of copying one that will be refused.
- Return in a list's search field presses the only match when all it offers is one thing to copy or open: type an account's name in OTP Codes and press Return to copy its code.
- `barshelf dock list` and `barshelf dock use` report a damaged Dock settings file and leave it in place. They used to move it away and show an empty profile, so BarShelf never warned about it.
