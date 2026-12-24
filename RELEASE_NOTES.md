# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- An app update no longer discards edits you made to a built-in widget when you also changed its version, or when BarShelf's record of installed widgets was lost. The update still installs, and your files are kept in the `replaced-widgets` folder next to `widgets`. This covers edits BarShelf first sees from this version on: copy a widget yourself first if you also changed its version under an earlier BarShelf.
- One-time codes you copy from OTP Codes are marked as secrets, as Bitwarden's already were, so clipboard managers that respect the mark do not keep them. Clipboard Shelf respects the mark too: until now it recorded codes and passwords copied from BarShelf, 1Password and others in its history.
- A one-time code that has expired, such as the last ones shown when the popup reopens, is faded, and pressing it gets a new code instead of copying one that will be refused.
- Return in a list's search field presses the only match when all it offers is one thing to copy or open: type an account's name in OTP Codes and press Return to copy its code.
