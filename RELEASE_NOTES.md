# BarShelf 0.7.53

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Widgets that need a value first (GitHub Actions, Project Status, Countdown, Quick Note) have a **Settings…** button on the card. So do Weather, Air Quality, Exchange and Stock when a location, currency or ticker is wrong. Before, the card only said to open the settings, and the button for them shows only while you point at the card.
- On macOS 27.3, when BarShelf may control only chosen apps, Automation settings say which macOS input source shortcut loses its keys to your script.
- Widgets can open their own settings with the new `openSettings` action.
