# Understand widget permissions and fix common problems

Use the app’s confirmation and widget status to decide what to allow and recover from installation, permissions, and data errors.

## Before you approve access

1. In the [web gallery](/widgets/), expand **Compatibility and permissions** to check tools, the widget version, the minimum BarShelf version if listed, and requested access. The app’s registry lists a summary. The web gallery reads the released manifest for bundled packages and the pinned OTP manifest for the web installer. Use the linked manifest for the detailed declarations and review the actual package at install confirmation.
2. When the widget first requests access, read what it needs. For example, [Downloads](/widgets/downloads-new/) reads a selected folder and stores when you last marked it as seen. [Weather](/widgets/weather/) retrieves conditions from Open-Meteo over the network.
3. Choose **Allow** when the request fits your intended use. Otherwise choose **Deny**. An allowed external command runs with your macOS user’s access, so review the source of third-party packages before approving them.

Review or change a decision in the BarShelf window under **Settings → Privacy**. **Revoke** stops an allowed widget until you approve it again. An update that adds or widens access asks again. An updated widget whose requests still fit inside the prior approval can keep that approval. macOS may also require separate system consent for specific actions, such as allowing automation for Calendar.

## Restore access after denying it {#restore-access}

1. Open the BarShelf window and choose **Settings → Privacy**. Find the widget under the denied entries and select **Allow**.
2. From the widget card, you can also choose **Review Permissions → Allow**. Reopen the shelf afterward to check the first reading. macOS controls its own notification or Automation settings separately.

## Back up your setup or move it to another Mac {#move-setup}

BarShelf 0.7.55 or later can save the whole setup to one file.

1. Open **Settings → Advanced** and choose **Export Setup…**. The file holds your widgets, pages, menu bar, Dock profiles and keyboard script.
2. On the other Mac, open **Settings → Advanced**, choose **Import Setup…** and pick the file. BarShelf reopens with it and keeps the setup it replaced as a backup.
3. Approve the widgets that ask. Permissions are not in the file. Turn on **Open at login** and the keyboard extension yourself if you want them there.

The file leaves out the Keychain and what widgets have saved, such as pinned clips. Anything typed into widget settings, the keyboard script or a widget’s own files is in it, tokens and passwords included, so share it with care. Hidden files, links and `node_modules` inside a widget’s folder are not in it. Dock items and folders that don’t exist on the other Mac need to be chosen again.

## Pick a fix based on what you see

- **The BarShelf icon is not in the menu bar.** Open **BarShelf** again from **Applications** to show its window. If the menu bar is full or the icon is behind the camera notch, hold **⌘** and drag other icons out. On macOS 26 or later, also open **System Settings → Menu Bar** and check that BarShelf is on in the list of apps. On macOS 27.3 the list opens from **Menu Bar Controls…** at the bottom; other versions may show it under **Allow in the Menu Bar**. If the icon doesn’t come back, quit BarShelf with **⌘Q** in its window and open it again.
- **Other apps’ icons are still in the menu bar.** BarShelf shows its own widgets behind one icon. It does not hide or move other apps’ icons.
- **The browser did not open BarShelf.** Open the app from Applications, then choose **⋯ → Add Widget…**. Find the widget by name or use **Install from URL…** with the source URL or archive. If you still need the app, [follow the initial setup](/guides/start-here/).
- **The card is waiting for permission.** Review its access request or open **Settings → Privacy** to see your past decision. Try a widget with fewer requirements if you prefer to leave the request denied.
- **A script reports a missing runtime or command.** Check the widget’s **Requires** list. Script widgets that don’t come with BarShelf need Deno, and some also need a separate CLI. After installing the dependency, use **Retry** or **⌘R**.
- **The widget opened but has no data.** Open **Details**, if available. Check the selected folder, city, or account first. If a folder moved, reselect it in widget settings. For a network widget, check the connection and refresh after service returns.

For more on sources and access, see the [v0.7.45 approval logic](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketCore/PermissionStore.swift) and [privacy documentation](https://github.com/Open330/barshelf/blob/v0.7.45/docs/PRIVACY.md).
