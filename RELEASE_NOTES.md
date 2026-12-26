# BarShelf 0.7.53

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Every card that tells you to change its widget's settings now has a **Settings…** button. That is the first card of GitHub Actions, Project Status, Countdown and Quick Note, and the cards of eleven other widgets when a value does not work: a place, ticker, coin, currency, time zone, address, folder or Kubernetes context, or when a repository cannot be read. Before, the card only said to open the settings, and the button for them shows only while you point at the card.
- On macOS 27.3, when BarShelf may control only chosen apps, Automation settings say which macOS input source shortcut loses its keys to your script.
- Widgets can open their own settings with the new `openSettings` action.
