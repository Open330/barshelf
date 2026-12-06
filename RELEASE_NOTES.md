# BarShelf 0.7.48

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes


- In Korean, text breaks only between words again, in widgets and in BarShelf's own windows ("만료되었습 / 니다" before). Running in Korean, macOS broke Hangul between any two syllables.
- The rows of one list take one shape: when one row's value has to go under its name, every row's does, so a half-width Quick Shelf or Reminders list no longer mixes one-line, stacked and cut rows. Quick Shelf 0.2.4.
- A row whose small button is hidden keeps the height of the rows that show one: System's list of apps no longer jumps when an app becomes quittable.
- Bitwarden puts a long server address under "Server" instead of cutting it. Bitwarden 0.5.5.
