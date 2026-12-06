# BarShelf 0.7.47

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Lists keep values whole: a container's "Up 3 hours", a Homebrew version or a port's "this Mac only" no longer end in "…" while there is room. When a row is held to one line, the name beside the value gives way instead.
- A reminder whose title would be cut beside its due date puts the date under the title, like the rows around it.
- In a half-width card, a shortcut list puts the kind ("Favorite app") under a name that would be cut. A list's search field keeps room for its whole placeholder, and ends it in "…" when even that is too wide.
- Text with " · " parts that doesn't fit on one line breaks where a separator was, instead of leaving "·" at the end of a line ("µg/m³ · / Good").
- A card's big reading writes a letter unit with a space, "23 W" instead of "23W". The menu bar keeps "23W" to save room.
- In Korean, widgets show times like "5분 전" instead of "5m ago" (GitHub Actions, GitHub Status, Kubernetes, Tailscale, Internet Quality, Bitwarden, Hacker News, Recent Files).
- Widgets that come with BarShelf keep receiving updates after you reinstall one from the Gallery or the command line. Before, a reinstall at the same version could leave the widget on that version for good.
- Installing an older copy of a widget you already have now warns first and defaults to Cancel. Install prompts show the installed version next to the new one.
