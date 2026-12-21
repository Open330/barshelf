# BarShelf 0.7.49

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Next Meeting 0.3.1 writes its times the way macOS does: "4:11 – 5:11 AM" and "오전 4:11~5:11" instead of "04:11 AM–05:11 AM" and "오전 04:12–오전 05:12", and "16:11 – 17:11" when your Mac uses a 24-hour clock. A meeting that runs past midnight names both days ("Tue, Dec 8 at 11:00 PM – Wed, Dec 9 at 1:00 AM"). A location that is only the meeting's link is no longer printed under the meeting, where it broke in the middle; Join opens it. In a half-width card the countdown sits under the title, so a long one ("22시간 30분 후") no longer squeezes the title to "디자 / 인…", and "오전" stays on the same line as its time.
- Next Meeting 0.3.1 and Now Playing 0.2.2 label their System Settings button "Open Settings" ("설정 열기"), as Reminders does, so it is no longer cut in a half-width card. The card's text still names where in System Settings to look.
- Developer Inbox 0.3.1 keeps its sign-in heading, buttons and count tiles whole in a half-width card: the icon moves above the message ("GitHub sign- / in required" before), the tiles stack, and the sign-in button reads "Copy Command" ("명령 복사"). GitHub Actions 0.2.4 uses the same button title.
- Project Status 0.3.2 keeps "Last commit" on one line in a half-width card by moving the short commit hash next to the commit time.
- After you switch BarShelf to another language, cards saved from the last session redraw in the new language on their next refresh instead of keeping the old wording until the next day.
