import AppKit
import MenubucketCore

/// Lightweight, dependency-free update check and install against GitHub Releases.
///
/// No Sparkle: the project ships zero runtime dependencies. The check compares
/// the running `CFBundleShortVersionString` with the latest release tag; when a
/// newer one exists BarShelf can download and install it in place, but only
/// after the downloaded bundle proves it was signed by the same developer as
/// the running build (`MenubucketCore.UpdateInstaller`). Anything that cannot be
/// verified — an ad-hoc local build, a Homebrew-managed copy, a read-only
/// location — falls back to opening the release page, which is all this did
/// before.
/// What the last check found, for the Updates settings page and anything
/// that wants to show an update is waiting.
@MainActor
final class UpdateStatus: ObservableObject {
    static let shared = UpdateStatus()
    @Published var lastChecked: Date?
    /// A newer release than the running build, if the last check found one.
    @Published var available: String?
    @Published var isChecking = false
}

@MainActor
enum UpdateChecker {
    static var defaultRepository: String { ReleaseFeed.defaultRepository }
    static var repositoryEnvironmentKey: String { ReleaseFeed.repositoryEnvironmentKey }
    static var repositoryDefaultsKey: String { ReleaseFeed.repositoryDefaultsKey }
    static var homebrewUpgradeCommand: String { UpdateInstaller.homebrewUpgradeCommand }

    static var repository: String { ReleaseFeed.repository }
    static var isUsingOverriddenFeed: Bool { ReleaseFeed.isOverridden }
    static func isValidRepository(_ value: String) -> Bool {
        ReleaseFeed.isValidRepository(value)
    }
    static var latestReleaseAPI: URL { ReleaseFeed.apiURL() }
    static var releasesPage: URL { ReleaseFeed.pageURL() }
    static func appAssetName(version: String) -> String {
        ReleaseFeed.appAssetName(version: version)
    }
    static func compare(_ lhs: String, isNewerThan rhs: String) -> Bool {
        ReleaseFeed.isNewer(lhs, than: rhs)
    }

    /// The launch check (`explicit: false`) is quiet: when a release is
    /// out it marks the menu bar icon and turns the ⋯ menu's "Check for
    /// Updates…" into "Update to BarShelf X…" — nothing jumps in front of
    /// whatever the user was doing. Choosing that item, or Check for
    /// Updates, asks with the full dialog.
    static func check(explicit: Bool, prefs given: AppPrefs? = nil) {
        // nil is the app's own (see `WidgetRuntime.init`).
        let prefs: AppPrefs
        if let given { prefs = given } else { prefs = AppPrefs.shared }
        if !explicit, !prefs.preferences.checkForUpdatesAutomatically { return }
        let status = UpdateStatus.shared
        status.isChecking = true
        Task {
            defer { status.isChecking = false }
            do {
                let release = try await ReleaseFeed.latest()
                let latest = release.version
                status.lastChecked = Date()
                let newer = ReleaseFeed.isNewer(latest, than: currentVersion)
                let skipped = prefs.preferences.skippedUpdateVersion == latest
                status.available = newer && (explicit || !skipped) ? latest : nil
                HubWindowController.shared.runtime?.attention.set(
                    .updateAvailable, status.available != nil
                )
                guard explicit else { return }
                if newer {
                    present(
                        latest: latest,
                        name: release.name,
                        url: release.pageURL,
                        asset: release.asset(
                            named: ReleaseFeed.appAssetName(version: latest)
                        )?.url,
                        explicit: explicit
                    )
                } else {
                    upToDate(current: currentVersion)
                }
            } catch {
                if explicit { presentError(error) }
            }
        }
    }

    static var currentVersion: String {
        AppVersionInfo.current.version ?? "0.0.0"
    }

    // MARK: - Eligibility

    static var appURL: URL { Bundle.main.bundleURL }

    /// Why this copy cannot replace itself, or nil when it can.
    static func installBlocker() -> UpdateInstaller.Blocker? {
        UpdateInstaller.blocker(appURL: appURL, hostTeam: CodeSignature.hostDeveloperIDTeam())
    }

    /// Guards against a second install starting while one is running: two
    /// `replaceItemAt` calls on the same bundle would race, and the loser would
    /// report "your installed copy was left untouched" about a copy the winner
    /// had just replaced.
    private static var installInFlight = false

    // MARK: - Presentation

    private static func present(
        latest: String, name: String?, url: URL, asset: URL?, explicit: Bool
    ) {
        let blocker = installBlocker()
        let alert = NSAlert()
        alert.messageText = String(localized: "BarShelf \(latest) is available")

        var lines = [String(localized: "You're on \(currentVersion).")]
        if isUsingOverriddenFeed {
            lines.append(String(localized: "Update source overridden: \(repository)"))
        }
        if let name { lines.append(name) }
        switch blocker {
        case .homebrewManaged:
            lines.append(String(localized: "Update it the way you installed it:\n\(homebrewUpgradeCommand)"))
        case .notWritable where AppLocation.shouldMoveToApplications:
            lines.append(AppLocation.moveAdvice)
        case .some(let reason):
            lines.append(reason.localizedMessage)
            lines.append(String(localized: "Open the release page to download the build and verify its checksum."))
        case nil where asset == nil:
            lines.append(String(localized: "This release publishes no \(appAssetName(version: latest)).", comment: "The argument is the expected download file name."))
            lines.append(String(localized: "Open the release page to download it manually."))
        case nil:
            lines.append(String(
                localized: "BarShelf can install it and relaunch. The download is verified against this build's Developer ID before anything is replaced."
            ))
        }
        alert.informativeText = lines.joined(separator: "\n\n")

        if blocker == nil, let asset {
            alert.addButton(withTitle: String(localized: "Install and Relaunch"))
            alert.addButton(withTitle: String(localized: "Download…"))
            alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that postpones the action."))
            // The launch-time check is unsolicited: it appears seconds after
            // startup, over whatever the user was doing. Replacing and
            // relaunching the app must not be one stray Return away, so the
            // default moves to Later unless the user asked for this check.
            if !explicit {
                alert.buttons[0].keyEquivalent = ""
                alert.buttons[2].keyEquivalent = "\r"
            }
            let skip = addSkipButton(to: alert, explicit: explicit)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                install(asset: asset, version: latest, page: url)
            case .alertSecondButtonReturn: NSWorkspace.shared.open(url)
            case skip: skipVersion(latest)
            default: break
            }
            return
        }

        if blocker == .homebrewManaged {
            alert.addButton(withTitle: String(localized: "Copy brew Command"))
            alert.addButton(withTitle: String(localized: "Release Notes"))
            alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that postpones the action."))
            let skip = addSkipButton(to: alert, explicit: explicit)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(homebrewUpgradeCommand, forType: .string)
            case .alertSecondButtonReturn: NSWorkspace.shared.open(url)
            case skip: skipVersion(latest)
            default: break
            }
            return
        }

        alert.addButton(withTitle: String(localized: "Download"))
        alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that postpones the action."))
        let skip = addSkipButton(to: alert, explicit: explicit)
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(url)
        case skip: skipVersion(latest)
        default: break
        }
    }

    /// A way to stop the badge and menu item reminding about this release.
    /// Returns the response the button produces.
    private static func addSkipButton(to alert: NSAlert, explicit: Bool) -> NSApplication.ModalResponse {
        alert.addButton(withTitle: String(localized: "Skip This Version"))
        return NSApplication.ModalResponse(
            rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + alert.buttons.count - 1
        )
    }

    static func skipVersion(_ version: String, prefs given: AppPrefs? = nil) {
        let prefs: AppPrefs
        if let given { prefs = given } else { prefs = AppPrefs.shared }
        prefs.update { $0.skippedUpdateVersion = version }
        UpdateStatus.shared.available = nil
        HubWindowController.shared.runtime?.attention.set(.updateAvailable, false)
    }

    // MARK: - Install

    private static func install(asset: URL, version: String, page: URL) {
        guard !installInFlight else { return }
        guard let team = CodeSignature.hostDeveloperIDTeam() else {
            presentInstallFailure(UpdateInstaller.Failure.hostNotSigned, page: page)
            return
        }
        installInFlight = true

        // The same panel widget installs use: a determinate bar driven by
        // Content-Length, and a Cancel that actually stops the work.
        let progress = DownloadProgressPanel(
            title: String(localized: "Updating BarShelf"), message: String(localized: "Downloading BarShelf \(version)…")
        )
        let target = appURL
        let bundleID = Bundle.main.bundleIdentifier
        let running = currentVersion
        let commitPoint = UpdateCommitPoint()

        let work = Task {
            do {
                let archive = try await ReleaseFeed.download(asset) { received, expected in
                    // The download reports from its own thread; the panel
                    // is AppKit (the widget installer hops the same way).
                    DispatchQueue.main.async {
                        progress.update(received: received, expected: expected)
                    }
                }
                defer { try? FileManager.default.removeItem(at: archive) }
                try Task.checkCancellation()
                progress.setMessage(String(localized: "Verifying and installing…"))
                let installed = try await Task.detached(priority: .userInitiated) {
                    try UpdateInstaller.install(
                        archive: archive,
                        replacing: target,
                        expectedTeam: team,
                        expectedBundleID: bundleID,
                        upgradingFrom: running,
                        beforeReplacing: {
                            try commitPoint.commit()
                            DispatchQueue.main.async { progress.disableCancel() }
                        }
                    )
                }.value
                installInFlight = false
                // A build that reports a different version would have the check
                // offering the same "update" again on every launch.
                if let reported = installed.version, reported != version {
                    progress.close()
                    presentVersionSurprise(expected: version, installed: reported, app: target)
                    relaunch(installed, page: page, progress: nil)
                } else {
                    // The panel stays up through the restart: the wait below is
                    // seconds long and briefly shows two menu bar icons, which
                    // needs explaining while it happens.
                    progress.setMessage(String(localized: "Restarting BarShelf…"))
                    relaunch(installed, page: page, progress: progress)
                }
            } catch is CancellationError {
                installInFlight = false
                progress.close()
            } catch {
                installInFlight = false
                progress.close()
                // Someone who cancelled is not waiting for a reason.
                if !Task.isCancelled { presentInstallFailure(error, page: page) }
            }
        }
        progress.canCancel = { commitPoint.cancel() }
        progress.onCancel = { work.cancel() }
        progress.show()
    }

    private static func presentVersionSurprise(
        expected: String, installed: String, app: URL
    ) {
        let alert = NSAlert()
        alert.messageText = String(localized: "The update reports a different version")
        alert.informativeText = String(
            localized: "BarShelf \(expected) was announced, but the installed build reports \(installed). It is signed correctly and has been installed; the release asset may be mismatched."
        )
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    /// Starts the replacement, waits for it to prove it is running, and only
    /// then quits.
    ///
    /// The order matters. Quitting as soon as `openApplication` reports success
    /// is how an update once left a machine with no BarShelf for a day: the new
    /// process existed and held a pid, but the kernel never let it run, and by
    /// then the build that could have said so was gone. Waiting for the
    /// replacement's launch receipt costs a few seconds and two menu bar icons
    /// in the meantime; the alternative costs the app.
    private static func relaunch(
        _ installed: UpdateInstaller.Installed,
        page: URL,
        progress: DownloadProgressPanel?
    ) {
        let app = installed.app
        // The new copy reads the settings files as it starts, so what is
        // still being typed has to be in them before that.
        UnsavedEdits.save()
        let previous = LaunchReceiptStore.read()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
            if let error {
                DispatchQueue.main.async {
                    progress?.close()
                    presentRelaunchFailure(
                        installed, page: page, detail: error.localizedDescription
                    )
                }
                return
            }
            // Off the main thread: the wait polls, and the run loop has to keep
            // turning for the panel to draw.
            DispatchQueue.global(qos: .userInitiated).async {
                let receipt = LaunchReceiptStore.waitForRelaunch(replacing: previous)
                DispatchQueue.main.async {
                    progress?.close()
                    guard receipt != nil else {
                        presentRelaunchFailure(installed, page: page, detail: nil)
                        return
                    }
                    installed.confirm()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// The replacement is in place but is not running, and this build still
    /// is. Put the working one back on disk, say exactly what happened, and
    /// stay alive — quitting now would leave nothing.
    private static func presentRelaunchFailure(
        _ installed: UpdateInstaller.Installed, page: URL, detail: String?
    ) {
        let rolledBack = installed.rollBack()
        let alert = NSAlert()
        alert.messageText = String(localized: "BarShelf was updated but did not start")
        var text = detail.map { $0 + "\n\n" } ?? ""
        text += String(
            localized: "The new build was installed at \(installed.app.path) but did not come up within \(Int(LaunchReceiptStore.defaultTimeout)) seconds."
        )
        text += rolledBack
            ? "\n\n" + String(localized: "The version you were running has been put back, and this copy is still it — nothing was lost. Updating again will try the same thing, so it is worth reporting.")
            : "\n\n" + String(localized: "The previous version could not be restored. This copy keeps running for now, but do not quit it before reinstalling BarShelf from the release page.")
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Open Releases"))
        alert.addButton(withTitle: String(localized: "Show in Finder"))
        alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that postpones the action."))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(page)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting([installed.app])
        default: break
        }
    }

    private static func presentInstallFailure(_ error: Error, page: URL) {
        let alert = NSAlert()
        alert.messageText = String(localized: "The update was not installed")
        var text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if let suggestion = (error as? LocalizedError)?.recoverySuggestion {
            text += "\n\n" + suggestion
        }
        // Nothing was replaced — say so, so a failure does not read as a
        // half-finished install.
        text += "\n\n" + String(localized: "Your installed copy was left untouched.")
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Open Releases"))
        alert.addButton(withTitle: String(localized: "Later", comment: "Alert button that postpones the action."))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(page)
        }
    }

    // MARK: - Simple outcomes

    private static func upToDate(current: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "You're up to date")
        alert.informativeText = String(localized: "BarShelf \(current) is the latest version.")
            + (isUsingOverriddenFeed ? "\n\n" + String(localized: "Update source overridden: \(repository)") : "")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }

    private static func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Couldn't check for updates")
        // What happened and what to do; the raw message is for the log.
        let raw = ErrorText.message(for: error)
        NSLog("barshelf: update check failed: %@", raw)
        let explanation = ErrorExplainer.explain(raw, context: .update)
        alert.informativeText = "\(explanation.cause) \(explanation.fix)"
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Open Releases"))
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(releasesPage)
        }
    }
}

extension UpdateInstaller.Blocker {
    /// `message` in the user's language. Core keeps the English one for the
    /// `barshelf` command line.
    var localizedMessage: String {
        switch self {
        case .notSigned:
            return String(localized: "This is a locally built copy, so BarShelf cannot verify an update against it.")
        case .notWritable:
            return String(localized: "BarShelf cannot write to its own location.")
        case .homebrewManaged:
            return String(localized: "BarShelf was installed with Homebrew.")
        case .sandboxed:
            return String(localized: "This copy came from the App Store, which handles its own updates.")
        }
    }
}
