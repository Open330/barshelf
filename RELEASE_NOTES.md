# BarShelf 0.7.46

> Requires macOS 14+ on Apple Silicon.

## Changes

- Add the bundled System widget from first-run setup and see its CPU reading in the menu bar.
- First-run setup shows the BarShelf menu bar icon and where to find it. A recorded shortcut appears beside the icon.
- Gallery packs show which widgets are installed, which can be added, and which require a newer app. The install button shows how many widgets it will add.
- The app uses the gallery metadata for the widget versions it ships. BarShelf 0.7.45 can still add its compatible Weather, System, and Network widgets from the public gallery.
- Weather adds today's high and low and a three-day forecast. Reminders lists upcoming items. Network takes a fresh baseline so the first reading has data to compare.
- Large and extra-large cards handle long names and rows more clearly. A menu bar chip opens its own card and keeps its place as you edit the strip.
- Install widget packages from GitHub file-page links in the app and CLI.
- In first-run setup, change a widget's menu bar selection while its permission request is pending.
