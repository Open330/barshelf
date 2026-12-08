# BarShelf 0.7.48

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Next Meeting works again and no longer needs Deno. It used to ask the Calendar app over Apple Events, which could take 30 seconds and run past its 15-second limit; BarShelf now reads your next event itself through macOS in milliseconds. macOS asks once for Calendar access the first time you open the card, so the widget asks for your approval again after the update.
- Project Status no longer needs Deno. BarShelf reads the Git project itself with the same three `git` commands you already approved, so the widget keeps its approval. A project folder can now also be written with `~`.
- Reminders opens in an instant. BarShelf now reads your reminders itself through macOS instead of asking the Reminders app, so a refresh takes milliseconds instead of 10–20 seconds, and the Reminders app no longer launches in the background. macOS asks once for Reminders access the first time you open the card, so the widget asks for your approval again after the update.
- A menu bar item's card no longer leads with a big "—" when the widget has no reading (Kubernetes while kubectl fails); the card opens on the widget's own message instead.
- Bitwarden 0.5.5: a locked vault's card says "Locked" once, in its title, without a big "Locked" above it. VoiceOver reads the note under Unlock once.
- Air Quality 0.2.5: PM2.5 and PM10 each show their grade under the value, and both captions line up. VoiceOver names each reading before its number.
- Sensors 0.6.1: readings in the card are whole numbers, as in the menu bar, so "44 W" up top matches its row.
- World Clock 0.2.4: on a Korean Mac the bundled cities read "서울", "샌프란시스코", "뉴욕" and "런던". Names you typed stay as typed.
- The Weather city prompt keeps its choices on one row in a half-width card at Large text, instead of growing the card.
