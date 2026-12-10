# BarShelf 0.7.48

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Next Meeting works again and no longer needs Deno. It used to ask the Calendar app over Apple Events, which could take 30 seconds and run past its 15-second limit; BarShelf now reads your next event itself through macOS in milliseconds. macOS asks once for Calendar access the first time you open the card, so the widget asks for your approval again after the update.
- Developer Inbox no longer needs Deno, only the GitHub CLI. It now keeps the review requests it has seen in its own storage for the optional new-request alerts, so it asks for your approval again after the update. Notifications for issues and pull requests open their page on GitHub as before.
- Project Status no longer needs Deno. BarShelf reads the Git project itself with the same three `git` commands you already approved, so the widget keeps its approval. A project folder can now also be written with `~`.
- Reminders opens in an instant. BarShelf now reads your reminders itself through macOS instead of asking the Reminders app, so a refresh takes milliseconds instead of 10–20 seconds, and the Reminders app no longer launches in the background. macOS asks once for Reminders access the first time you open the card, so the widget asks for your approval again after the update.
- A menu bar item's card no longer leads with a big "—" when the widget has no reading (Kubernetes while kubectl fails); the card opens on the widget's own message instead.
- Bitwarden 0.5.6: a locked vault's card says "Locked" once, in its title, without a big "Locked" above it. VoiceOver reads the note under Unlock once. A long server address goes under "Server" instead of being cut.
- Air Quality 0.2.5: PM2.5 and PM10 each show their grade under the value, and both captions line up. VoiceOver names each reading before its number.
- Sensors 0.6.1: readings in the card are whole numbers, as in the menu bar, so "44 W" up top matches its row.
- World Clock 0.2.4: on a Korean Mac the bundled cities read "서울", "샌프란시스코", "뉴욕" and "런던". Names you typed stay as typed.
- The Weather city prompt keeps its choices on one row in a half-width card at Large text, instead of growing the card.
- In Korean, text now breaks only between words, in widgets and in BarShelf's own windows ("만료되었습 / 니다" before). Running in Korean, macOS broke Hangul between any two syllables; other languages keep their own line breaking.
- The rows of one list take one shape: when one row would have to put its value under its name or cut its name, every row puts its value under its name, so a half-width Quick Shelf list no longer mixes one-line, stacked and cut rows ("Downloa…  Folder" before). A name that wraps whole beside its value, like a long reminder beside its date, keeps every row as it is. Quick Shelf 0.2.4.
- A row whose small button is hidden keeps the height of the rows that show one: System's list of apps no longer jumps when an app becomes quittable.
- Reminders 0.4.1: when access is off, the card's button reads "Open Settings" and stays whole in a half-width card; it read "Open Reminder…" before.
- Project Status 0.3.1: a half-width card stacks its tiles and buttons, so the branch, the change count, the upstream and the buttons show in full. The branch and the change count each appear once, and `xcode-select --install` no longer breaks inside `--install`.
