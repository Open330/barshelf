import Foundation

/// Whether BarShelf was opened from where it was downloaded instead of from
/// Applications. macOS runs such a copy from a temporary, read-only folder
/// ("app translocation"), which the updater cannot replace and which a login
/// item cannot find again; a copy left in Downloads goes when that folder is
/// tidied.
enum AppLocation {
    static var shouldMoveToApplications: Bool {
        shouldMove(
            appURL: Bundle.main.bundleURL,
            downloads: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        )
    }

    static func shouldMove(appURL: URL, downloads: URL?) -> Bool {
        guard appURL.pathExtension == "app" else { return false }
        let path = appURL.standardizedFileURL.path
        if path.contains("/AppTranslocation/") { return true }
        guard let downloads else { return false }
        return path.hasPrefix(downloads.standardizedFileURL.path + "/")
    }

    /// Whether this copy runs from an Applications folder and the one that ran
    /// before it ran from where it was downloaded: moved with the button, or by
    /// hand in Finder.
    static func movedToApplications(from previous: String?, appURL: URL, home: URL) -> Bool {
        guard let previous, isInApplications(appURL: appURL, home: home) else { return false }
        return shouldMove(
            appURL: URL(fileURLWithPath: previous), downloads: home.appendingPathComponent("Downloads")
        )
    }

    /// The Mac's Applications folder or the user's own.
    static func isInApplications(appURL: URL, home: URL) -> Bool {
        guard appURL.pathExtension == "app" else { return false }
        let folder = appURL.standardizedFileURL.deletingLastPathComponent().path
        return folder == "/Applications"
            || folder == home.appendingPathComponent("Applications").standardizedFileURL.path
    }

    /// Beside the button that does it.
    static var moveOffer: String {
        String(localized: "BarShelf isn’t in your Applications folder, so updates and Open at login may not work. BarShelf can copy itself there and reopen. You can delete the downloaded one afterwards.")
    }

    /// How to do it by hand.
    static var moveAdvice: String {
        String(localized: "BarShelf isn’t in your Applications folder, so updates and Open at login may not work. Quit BarShelf, drag it to Applications in Finder, then open it from there.")
    }
}
