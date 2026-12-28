# BarShelf 0.7.55

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- The Focus Timer, Break Reminder and Clipboard Shelf widgets work without installing Deno. Script widgets from elsewhere still need it.
- Export your setup (widgets, layout, settings, Dock profiles and keyboard script) as one file and import it on another Mac. Passwords in the Keychain and permissions are not included.
- The next time you open the popup after adding a widget from the Gallery or a link, it starts on that widget's page and highlights its card. Before, it opened on the page you used last, and the new widget seemed to be missing.
- Closing the welcome window with its close button now opens the popup, as **Skip Setup** does. Before, it could leave nothing on screen.
