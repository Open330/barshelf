# BarShelf 0.7.53

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Every card that tells you to change its widget's settings now has a **Settings…** button: before anything is entered (GitHub Actions, Project Status, Countdown, Quick Note), and in these and other widgets when a value does not work, such as a place, ticker, coin, currency, time zone, address, date, folder, repository or Kubernetes context. Before, the card only said to open the settings, and the button for them shows only while you point at the card.
- On macOS 27.3, when BarShelf may control only chosen apps, Automation settings say which macOS input source shortcut loses its keys to your script.
- Advanced settings: with **Show Timing** on, a widget that works again still says when it last failed and why, until BarShelf quits. Before, only the number of failures stayed.
- A widget whose folder was moved or deleted now says which one and leads to its settings, instead of only "This widget couldn't refresh."
- When macOS is not in English, a failed widget install, settings save, request or **Fetch** while creating a widget now gets the same specific advice as in English.
- While creating a widget, a table with no columns yet now says how to add one, in your language.
- The error kept for a failed request names only the server, and the audit log leaves out what follows the `?` in an address a widget's `http` source fetches. Before, both held the whole address, so a key written into it was saved to disk.
- Widgets can open their own settings with the new `openSettings` action.
