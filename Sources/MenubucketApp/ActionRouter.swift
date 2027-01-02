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
            // not keep them, and cleared after N seconds or when BarShelf
            // quits, but only if the pasteboard still holds our copy.
            if let clearAfter = action.clearAfterSec, clearAfter > 0 {
                CopiedSecret.shared.copy(value, to: pasteboard, clearAfter: clearAfter)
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
            let opened = NSWorkspace.shared.open(url)
            // A link into BarShelf itself opens nothing in front of the popup.
            if opened, url.scheme?.lowercased() == "barshelf" { return }
            finishOpening(opened, named: title ?? urlString, on: surface)

        case "openFile":
            guard let path = action.path ?? action.value else { return }
            let expanded = (path as NSString).expandingTildeInPath
            guard isOrdinaryFolder(expanded) || runtime?.filePathAllowed(path, widgetID: widgetID) == true else {
                return sayNotAllowed(FileManager.default.displayName(atPath: expanded), on: surface)
            }
            let name = FileManager.default.displayName(atPath: expanded)
            finishOpening(NSWorkspace.shared.open(URL(fileURLWithPath: expanded)), named: name, on: surface)

        case "revealFile":
            guard let path = action.path ?? action.value else { return }
            let expanded = (path as NSString).expandingTildeInPath
            let name = FileManager.default.displayName(atPath: expanded)
            guard runtime?.filePathAllowed(path, widgetID: widgetID) == true else {
                return sayNotAllowed(name, on: surface)
            }
            let exists = FileManager.default.fileExists(atPath: expanded)
            if exists { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)]) }
            finishOpening(exists, named: name, on: surface)

        case "openApp":
            // Launch (or foreground) an app by bundle id ("com.apple.iCal"),
            // display name ("Activity Monitor"), or a full .app path — so a
            // widget can behave like a native one: click → open its companion app.
            guard let value = action.value ?? action.url else { return }
            openApp(value, title: title, surface: surface)

        case "quitApp":
            // Needs permissions.quitApps, then the user's confirmation;
            // only ever a polite terminate() of a running app.
            runtime?.performQuitApp(action: action, widgetID: widgetID)

        case "refresh":
            runtime?.requestRefresh(widgetID: action.id ?? widgetID, feedbackOn: surface)

        case "openSettings":
            // Always the widget's own: it cannot open another one's.
            Task { @MainActor in HubWindowController.shared.showWidgetSettings(widgetID: widgetID) }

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
    private static func openApp(_ identifier: String, title: String?, surface: ToastSurface) {
        guard let url = applicationURL(for: identifier) else {
            NSLog("barshelf: openApp could not resolve '%@'", identifier)
            return finishOpening(false, named: title ?? identifier, on: surface)
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        finishOpening(true, named: title ?? identifier, on: surface)
    }

    /// A plain folder on this Mac. Opening one shows it in Finder and gives
    /// the widget nothing to read, so a press is enough: Quick Shelf opens
    /// the folder you chose without asking to read it. Not a package (an app
    /// or a document that is a folder inside), which opening would run.
    nonisolated static func isOrdinaryFolder(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .volumeIsLocalKey])
        else { return false }
        return values.isDirectory == true && values.isPackage != true && values.volumeIsLocal == true
    }

    /// What was asked for is opening in front, so a menu bar popup, which
    /// would float above it, goes. A failure keeps it and says so.
    private static func finishOpening(_ opened: Bool, named name: String, on surface: ToastSurface) {
        guard opened else {
            Task { @MainActor in
                ToastCenter.shared.show(String(localized: "Couldn't open \(name)",
                                               comment: "A widget's button or shortcut; an app, file or website"),
                                        on: surface)
            }
            return
        }
        if closesPopup(surface) { NotificationCenter.default.post(name: PopoverSurface.dismissAll, object: nil) }
    }

    /// The Dock panel and the BarShelf window stay where they are.
    nonisolated static func closesPopup(_ surface: ToastSurface) -> Bool {
        surface == .popup || surface == .menuBarCard
    }

    private static func sayNotAllowed(_ name: String, on surface: ToastSurface) {
        Task { @MainActor in
            ToastCenter.shared.show(String(localized: "This widget isn't allowed to open \(name)",
                                           comment: "A file or folder outside the widget's permissions"),
                                    on: surface)
        }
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
