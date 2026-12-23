# BarShelf 0.7.50

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Developer Inbox no longer notifies again about a review request that dropped out of the first ten and came back, shows `10+` when a list is full, and skips the notifications request while notifications are hidden.
- Site Monitor no longer reports a site as down when its server refuses a partial request (416): it asks once more for the whole page.
- Project Status says "3 changes" rather than "3 changed", and notes that a new folder counts as one.
- A widget's gallery page says when it cannot be used as a macOS desktop widget, and why.
- Workflow widgets can skip a source with `when` and keep a bounded history with `array.recent`.
