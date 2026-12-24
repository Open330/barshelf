import AppKit
import Foundation
import MenubucketCore

/// Executes declarative `NodeAction`s coming from rendered buttons.
@MainActor
enum ActionRouter {
    /// `title` is the button's own label, for a failure to name what did not
    /// happen; `surface` is where the button was, so its toast shows there.
    static func perform(
        _ action: NodeAction, widgetID: String, runtime: WidgetRuntime?,
        title: String? = nil, surface: ToastSurface = .popup,
        pasteboard: NSPasteboard = .general
    ) {
        // Later toasts from this press (the vault's "Copied", a failure that
        // arrives after the command ran) belong to the same surface.
        Task { @MainActor in ToastCenter.shared.lastSurface = surface }
        Task { @MainActor in runtime?.countUsage(.action, widgetID: widgetID) }
        switch action.type {
        case "copyText":
            guard let value = action.value else { return }
            // An old one-time code (the popup reopened on its last codes, or
            // a refresh failed): a code that will be refused is not worth
            // copying, so get a new one.
            if action.isExpired(at: Date()) {
                Task { @MainActor in
                    ToastCenter.shared.show(String(localized: "Expired. Getting a new one…",
                                                   comment: "Pressed a one-time code that is no longer valid"),
                                            on: surface)
                    runtime?.requestRefresh(widgetID: widgetID, feedbackOn: surface)
                }
                return
            }
            // Sensitive values (OTP codes): marked so clipboard managers do
            // not keep them, and auto-cleared after N seconds, but only if
            // the pasteboard still holds our copy (changeCount check).
            if let clearAfter = action.clearAfterSec, clearAfter > 0 {
                let changeCount = SecretPasteboard.write(value, to: pasteboard)
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(clearAfter)) {
                    MainActor.assumeIsolated {
                        guard pasteboard.changeCount == changeCount else { return }
                        pasteboard.clearContents()
                        NSLog("barshelf: cleared clipboard for %@ after %ds", widgetID, clearAfter)
                    }
                }
            } else {
                pasteboard.clearContents()
                pasteboard.setString(value, forType: .string)
            }
            // Always confirm visually; sound is an explicit user preference.
            // Never log the copied value — it may be sensitive.
            Task { @MainActor in ToastCenter.shared.show(action.toast ?? String(localized: "Copied"), on: surface) }
            if (runtime?.appPrefs ?? AppPrefs.shared).preferences.copySoundEnabled {
                NSSound.beep()
            }
            NSLog("barshelf: copied text for \(widgetID)%@",
                  action.toast.map { " (\($0))" } ?? "")

        case "run":
            // Only commands matching the manifest permissions.exec allowlist
            // may run; the runtime blocks and logs mismatches.
            runtime?.performRun(action: action, widgetID: widgetID, title: title, surface: surface)

        case "openURL":
            guard let urlString = action.url ?? action.value,
                  let url = URL(string: urlString)
            else { return }
            NSWorkspace.shared.open(url)

        case "openFile":
            guard let path = action.path ?? action.value else { return }
            guard runtime?.filePathAllowed(path, widgetID: widgetID) == true else { return }
            let expanded = (path as NSString).expandingTildeInPath
            NSWorkspace.shared.open(URL(fileURLWithPath: expanded))

        case "revealFile":
            guard let path = action.path ?? action.value else { return }
            guard runtime?.filePathAllowed(path, widgetID: widgetID) == true else { return }
            let expanded = (path as NSString).expandingTildeInPath
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])

        case "openApp":
            // Launch (or foreground) an app by bundle id ("com.apple.iCal"),
            // display name ("Activity Monitor"), or a full .app path — so a
            // widget can behave like a native one: click → open its companion app.
            guard let value = action.value ?? action.url else { return }
            openApp(value)

        case "quitApp":
            // Needs permissions.quitApps, then the user's confirmation;
            // only ever a polite terminate() of a running app.
            runtime?.performQuitApp(action: action, widgetID: widgetID)

        case "refresh":
            runtime?.requestRefresh(widgetID: action.id ?? widgetID, feedbackOn: surface)

        case "vaultUnlock", "vaultLock", "vaultSignOut", "vaultCopy":
            // Needs permissions.vault; the host's provider does the work.
            Task { @MainActor in runtime?.performVaultAction(action, widgetID: widgetID) }

        case "event":
            // Script runtime: forwarded to the widget as `widget.action`.
            runtime?.sendScriptEvent(actionId: action.id, widgetID: widgetID)

        // Approve, Deny and Restart are host controls drawn natively by the
        // card (`CardStateViews`), never actions a widget's own tree can
        // trigger — a widget must not be able to approve itself.

        default:
            NSLog("barshelf: unknown action type '%@' from %@", action.type, widgetID)
        }
    }

    /// Resolves and launches an application from a bundle identifier, a display
    /// name, or a full `.app` path. Bundle identifiers are the most reliable for
    /// system apps (they survive localization and relocation).
    private static func openApp(_ identifier: String) {
        guard let url = applicationURL(for: identifier) else {
            NSLog("barshelf: openApp could not resolve '%@'", identifier)
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The app an `openApp` value names: a bundle ID, a path to a bundle
    /// (`~` expanded), or a bundle's file name ("Notes" or "Notes.app") in
    /// the standard application folders. Nil when none exists. Settings'
    /// app chooser shows the same app, so what it shows is what opens.
    nonisolated static func applicationURL(for identifier: String) -> URL? {
        let identifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else { return nil }
        // Looks like a bundle id: dotted, no slash, no space (e.g. com.apple.iCal).
        if identifier.contains("."), !identifier.contains("/"),
           !identifier.contains(" "),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            return url
        }

        // A full path to a bundle.
        if identifier.hasPrefix("/") || identifier.hasPrefix("~") {
            let path = (identifier as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }

        // A display name: search the standard application locations.
        let appName = identifier.hasSuffix(".app") ? identifier : "\(identifier).app"
        let searchDirs = [
            "/System/Applications",
            "/System/Applications/Utilities",
            "/Applications",
            "/Applications/Utilities",
        ]
        for dir in searchDirs {
            let candidate = "\(dir)/\(appName)"
            if FileManager.default.fileExists(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }
}
