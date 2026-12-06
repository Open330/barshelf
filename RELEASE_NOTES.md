# BarShelf 0.7.48

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- In Korean, text now breaks only between words, in widgets and in BarShelf's own windows ("만료되었습 / 니다" before). Running in Korean, macOS broke Hangul between any two syllables; other languages keep their own line breaking.
- The rows of one list take one shape: when one row would have to put its value under its name or cut its name, every row puts its value under its name, so a half-width Quick Shelf list no longer mixes one-line, stacked and cut rows ("Downloa…  Folder" before). A name that wraps whole beside its value, like a long reminder beside its date, keeps every row as it is. Quick Shelf 0.2.4.
- A row whose small button is hidden keeps the height of the rows that show one: System's list of apps no longer jumps when an app becomes quittable.
- Bitwarden puts a long server address under "Server" instead of cutting it. Bitwarden 0.5.6.
