# BarShelf 0.7.54

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- Opened from Downloads, BarShelf has a **Move to Applications** button in the welcome window and in General settings. It copies itself there and reopens, and setup goes on in the new one. Before, you had to quit, drag it in Finder and open it again. It never replaces a BarShelf that is already in Applications.
- Open at login follows BarShelf when you move it from Downloads to Applications, with the button or by hand. Before, with the downloaded one still there, two BarShelfs could open at the next login.
- On macOS 27, BarShelf notices when its icon is behind the « button in a full menu bar, and says so. Before, it took the icon for visible and showed no message.
- When the menu bar has no room for the BarShelf icon, the message has a button that opens System Settings ▸ Menu Bar (macOS 26 and later).
- The welcome window says what BarShelf does: "Everything you check, behind one menu bar icon". It never hid other apps' icons, and the old line could read that way. **Getting Started** opens the guide on the website, in English or Korean.
