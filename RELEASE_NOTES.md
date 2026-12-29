# BarShelf 0.7.56

> Unreleased. Requires macOS 14+ on Apple Silicon.

## Changes

- New widget in the Gallery: **Mac Alerts**. It notifies you when free disk space runs low, the CPU stays busy for a few minutes or the CPU gets hot. Set each limit, or turn an alert off, in the widget's settings. The CPU load alert is off until you turn it on.
- Install an xbar or SwiftBar plugin from GitHub: paste the address of the script's page into **Install Widget from URL…** or give it to `barshelf install`. The plugin runs only after you allow it.
- Settings that an xbar or SwiftBar plugin declares now appear in the widget's settings. Those whose name says they hold a password or token are kept in the Keychain, and a plugin that has one is not offered as a desktop widget. For a plugin you already have, install its file again to get its settings; installing it from GitHub adds a separate widget.
- Installing a changed version of a plugin asks for your permission again. The first time you reinstall a plugin added before 0.7.56, it asks even if the plugin is the same.
- If a plugin file on your Mac has letters other than plain A–Z in its name (Korean or é, for example), installing it again adds a new widget. The old one stays until you remove it.
- Desktop widgets that refresh every 30 minutes or less often are no longer marked as old between refreshes when their reading has not changed.
- After you unlock Bitwarden with your password, the list no longer waits for the sync. Before, it could stay empty for up to two minutes on a bad network.
- The menu bar icon shows its dot when your keyboard shortcuts stop working by themselves, for example because macOS took the permission away. Point at the icon to see why, then open **Automation** in Settings to turn them on again, or choose **Leave It Off** to clear the dot.
