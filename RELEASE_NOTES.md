# BarShelf 0.7.47

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Cards keep their buttons whole. An error card's "Reminders" and "Try Again" no longer shrink to "Re…" and "Try…"; when a row is too narrow, the buttons stack instead. Text beside a button wraps between words, never in the middle of one.
- Sentences no longer end in "…". Explanations and error details in the bundled widgets (Bitwarden, Air Quality, Reminders, Kubernetes and others) wrap onto another line instead, and a number stays on the same line as its unit, in Korean too ("3시간 10분").
- Create uses the same searchable icon picker as the menu bar settings, and its live preview shows the card the way the popup will draw it. A new widget's number is drawn as a big reading that fits whatever card size you pick later.
- One "Chip color" control sets a widget's accent everywhere: in Settings ▸ Menu Bar, in the inspector and in Create.
- Quick Shelf: pick your favorite app from a list instead of typing its ID. The app, folder and website rows are named after what they open, in your language ("메모", "다운로드"), and you can still give each one a custom name.
- Bitwarden shows one row of actions without the empty gap above it. Kubernetes explains common kubectl failures in plain words: sign in to the cluster again, no access, context not found, no cluster set up.
- Air Quality shows PM2.5 as the main reading and PM10 beside it in smaller type.
- The Weather card names its data source "Open-Meteo", and the city prompt says "Open Settings…" wherever it fits. The Reminders card no longer mentions version numbers.
- At Extra Large text, the search field grows with the rest of the popup, and a card waiting for its first reading shows a placeholder.
- Lists keep values whole: a container's "Up 3 hours", a Homebrew version or a port's "this Mac only" no longer end in "…" while there is room. When a row is held to one line, the name beside the value gives way instead.
- A reminder whose title would be cut beside its due date puts the date under the title, like the rows around it.
- In a half-width card, a shortcut list puts the kind ("Favorite app") under a name that would be cut. A list's search field keeps room for its whole placeholder, and ends it in "…" when even that is too wide.
- Text with " · " parts that doesn't fit on one line breaks where a separator was, instead of leaving "·" at the end of a line ("µg/m³ · / Good").
- A card's big reading writes a letter unit with a space, "23 W" instead of "23W". The menu bar keeps "23W" to save room.
- In Korean, widgets show times like "5분 전" instead of "5m ago" (GitHub Actions, GitHub Status, Kubernetes, Tailscale, Internet Quality, Bitwarden, Hacker News, Recent Files).
- Widgets that come with BarShelf keep receiving updates after you reinstall one from the Gallery or the command line. Before, a reinstall at the same version could leave the widget on that version for good.
- Installing an older copy of a widget you already have now warns first and defaults to Cancel. Install prompts show the installed version next to the new one.
