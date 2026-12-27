import Foundation

/// Copies the running app into Applications for someone who opened it where it
/// was downloaded.
///
/// A copy, not a move: a quarantined app runs from a read-only "translocated"
/// path, and touching the original in Downloads would make macOS ask for access
/// to that folder. The downloaded one is left for the person to delete.
public enum AppRelocation {
    public enum Failure: Error, Equatable {
        /// Something with that name is in Applications. Never replaced here: it
        /// can be another version, or Homebrew's.
        case alreadyThere
        /// This user may not add apps to that folder.
        case notWritable
        /// The copy is not a build by the developer who signed the running app.
        case signatureRejected(String)
        case copyFailed(String)
    }

    /// The name it gets there. Not the running app's: unzipping a second
    /// download makes "BarShelf 2.app", which would sit beside an older
    /// BarShelf.app instead of finding it.
    static let appName = "BarShelf.app"

    /// - Parameter team: the running build's Developer ID team. The copy must
    ///   carry it, and then loses the quarantine mark: macOS cleared this same
    ///   build when it was opened. Without a team (a local build) the mark, if
    ///   any, stays, so macOS asks again.
    /// - Returns: the app in `folder`. On failure `folder` is as it was.
    public static func copy(app: URL, to folder: URL, team: String?) throws -> URL {
        let files = FileManager.default
        let destination = folder.appendingPathComponent(appName)
        guard !files.fileExists(atPath: destination.path) else { throw Failure.alreadyThere }
        guard files.isWritableFile(atPath: folder.path) else { throw Failure.notWritable }
        do {
            // On the same volume, so the finished copy appears in one step.
            let staging = try files.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true
            )
            defer { try? files.removeItem(at: staging) }
            let staged = staging.appendingPathComponent(appName)
            try files.copyItem(at: app, to: staged)
            if let team {
                let status = CodeSignature.verify(staged, signedBy: team)
                guard status == errSecSuccess else {
                    throw Failure.signatureRejected(CodeSignature.describe(status))
                }
                removeQuarantine(from: staged)
            }
            // Refuses when something took the name in the meantime.
            try files.moveItem(at: staged, to: destination)
            return destination
        } catch let failure as Failure {
            throw failure
        } catch {
            if files.fileExists(atPath: destination.path) { throw Failure.alreadyThere }
            throw Failure.copyFailed(error.localizedDescription)
        }
    }

    static func removeQuarantine(from bundle: URL) {
        let name = "com.apple.quarantine"
        removexattr(bundle.path, name, XATTR_NOFOLLOW)
        let contents = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil)
        while let item = contents?.nextObject() as? URL {
            removexattr(item.path, name, XATTR_NOFOLLOW)
        }
    }
}
