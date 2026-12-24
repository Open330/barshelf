# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- One-time codes you copy from OTP Codes are marked as secrets, as Bitwarden's already were, so clipboard managers that respect the mark do not keep them. Clipboard Shelf respects the mark too: until now it recorded codes and passwords copied from BarShelf, 1Password and others in its history.
- A one-time code that has expired, such as the last ones shown when the popup reopens, is faded, and pressing it gets a new code instead of copying one that will be refused.
- Return in a list's search field presses the only match when all it offers is one thing to copy or open: type an account's name in OTP Codes and press Return to copy its code.
- Developer Inbox no longer notifies again about a review request that dropped out of the first ten and came back, shows `10+` when a list is full, and skips the notifications request while notifications are hidden.
- Site Monitor no longer reports a site as down when its server refuses a partial request (416): it asks once more for the whole page.
- Project Status says "3 changes" rather than "3 changed", and notes that a new folder counts as one.
- Settings ▸ Menu Bar says when a widget has no chip because the cluster is full.
- A widget's gallery page says when it cannot be used as a macOS desktop widget, and why.
- Workflow widgets can skip a source with `when` and keep a bounded history with `array.recent`.
- Turning a widget on while the menu bar is full no longer pushes out one that is already there.
