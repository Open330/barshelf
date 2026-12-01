# Understand widget permissions and fix common problems

Use the app’s confirmation and widget status to decide what to allow and recover from installation, permissions, and data errors.

## Before you approve access

1. In the [web gallery](/widgets/), expand **Compatibility and permissions** to check tools, the widget version, the minimum BarShelf version if listed, and requested access. For external widgets the card shows the public listing. Review the actual package in the app at install confirmation. The permission label opens the source manifest for bundled packages and for the pinned OTP setup.
2. When the widget first requests access, read what it needs. For example, [Downloads](/widgets/downloads-new/) reads a selected folder and stores when you last marked it as seen. [Weather](/widgets/weather/) retrieves conditions from Open-Meteo over the network.
3. Choose **Allow** when the request fits your intended use. Otherwise choose **Deny**. An allowed external command runs with your macOS user’s access, so review the source of third-party packages before approving them.

Review or change a decision in the BarShelf window under **Settings → Privacy**. **Revoke** stops an allowed widget until you approve it again. An update that adds or widens access asks again. An updated widget whose requests still fit inside the prior approval can keep that approval. macOS may also require separate system consent for specific actions, such as allowing automation for Calendar.

## Pick a fix based on what you see

- **The browser did not open BarShelf.** Open the app from Applications, then choose **⋯ → Add Widget…**. Find the widget by name or use **Install from URL…** with the source URL or archive. If you still need the app, [follow the initial setup](/guides/start-here/).
- **The card is waiting for permission.** Review its access request or open **Settings → Privacy** to see your past decision. Try a widget with fewer requirements if you prefer to leave the request denied.
- **A script reports a missing runtime or command.** Check the widget’s **Requires** list. TypeScript script widgets need Deno, and some also need a separate CLI. After installing the dependency, use **Retry** or **⌘R**.
- **The widget opened but has no data.** Open **Details**, if available. Check the selected folder, city, or account first. If a folder moved, reselect it in widget settings. For a network widget, check the connection and refresh after service returns.

For more on sources and access, see the [widget installation reference](https://github.com/Open330/barshelf/blob/main/docs/INSTALLING-WIDGETS.md) and [privacy documentation](https://github.com/Open330/barshelf/blob/main/docs/PRIVACY.md).
