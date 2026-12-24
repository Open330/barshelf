import CryptoKit
import Foundation

/// Keeps already-installed bundled widgets in step with the app.
///
/// `StarterWidgetSeeder` copies the bundled starters exactly once, which is
/// right for onboarding and wrong for maintenance: a widget's behaviour lives
/// in `widget.json` / `workflow.json`, so a fix to the System widget's number
/// formatting shipped inside BarShelf.app never reached anyone who already
/// had the widget — the only way to deliver it was to run `barshelf install`
/// on every machine by hand.
///
/// On launch this compares the version of each *installed* widget against the
/// bundled copy with the same manifest id and swaps in the newer one. It is
/// deliberately narrow:
///
/// - It never installs a widget the user does not already have, so widgets
///   deleted on purpose stay deleted.
/// - It matches on manifest id, not directory name, because seeded starters
///   live under their folder name (`today`) while installs live under their
///   id (`dev.barshelf.today`).
/// - It skips symlinks, which are how duplicated widget instances
///   (`dev.barshelf.system--ram`) are represented; replacing the real
///   directory keeps every alias pointing at the fresh copy.
/// - It skips a widget whose files changed since BarShelf last wrote them
///   (see `Ledger`), so a hand-edited widget is never silently overwritten.
/// - Files it cannot tell from an edit (no record, or one adopted from disk)
///   are copied to `replaced-widgets` before the update replaces them.
///
/// Widget settings live in `prefs.json`, keyed by widget id, so replacing the
/// directory wholesale preserves the user's configuration.
public enum BundledWidgetRefresher {
    /// Written next to the user widget directory, e.g.
    /// `~/Library/Application Support/barshelf/.bundled-widgets.json`.
    public static let ledgerFileName = ".bundled-widgets.json"

    /// Beside the widget directory, not in it, where a copy would load as a
    /// widget of its own.
    static let replacedDirectoryName = "replaced-widgets"

    public struct Refresh: Equatable {
        /// Manifest id of the refreshed widget.
        public var id: String
        /// Directory name it is installed under (id, or a seeded folder name).
        public var directoryName: String
        /// Version that was installed, when the old manifest declared one.
        public var from: String?
        /// Version now installed.
        public var to: String
        /// Where the replaced files were kept, when they may hold an edit.
        public var keptCopy: URL?

        public init(id: String, directoryName: String, from: String?, to: String, keptCopy: URL? = nil) {
            self.id = id
            self.directoryName = directoryName
            self.from = from
            self.to = to
            self.keptCopy = keptCopy
        }

        /// "dev.barshelf.system 0.3.0 → 0.3.1" — for the launch log.
        public var summary: String {
            let kept = keptCopy.map { " (previous files kept in \($0.path))" } ?? ""
            return "\(id) \(from ?? "?") → \(to)\(kept)"
        }
    }

    public struct Outcome: Equatable {
        /// Widgets updated this run.
        public var refreshed: [Refresh]
        /// Ids of widgets that had a newer bundled version available but were
        /// left alone because their files were modified locally.
        public var skippedLocallyModified: [String]

        public var didRefresh: Bool { !refreshed.isEmpty }

        public init(refreshed: [Refresh] = [], skippedLocallyModified: [String] = []) {
            self.refreshed = refreshed
            self.skippedLocallyModified = skippedLocallyModified
        }
    }

    /// Updates every installed widget that the app bundle ships a newer
    /// version of. No-ops in a development checkout (`./widgets/` present) and
    /// when the app has no bundled widget resources.
    ///
    /// Failures are best-effort: a widget that cannot be read or replaced is
    /// skipped and launch continues.
    @discardableResult
    public static func refreshIfNeeded(
        bundledWidgetsDirectory: URL?,
        userWidgetsDirectory: URL,
        developmentWidgetsDirectory: URL? = nil
    ) -> Outcome {
        let fm = FileManager.default

        if let dev = developmentWidgetsDirectory, fm.fileExists(atPath: dev.path) {
            return Outcome()
        }
        guard let bundledRoot = bundledWidgetsDirectory,
              fm.fileExists(atPath: bundledRoot.path)
        else { return Outcome() }

        // Scan, compare, replace and record under one lock, so an install
        // from the command line can neither change files between the scan and
        // the replace nor have its ledger record overwritten by this pass.
        return withLedgerLock(for: userWidgetsDirectory) {
            refreshHoldingLock(bundledRoot: bundledRoot, userWidgetsDirectory: userWidgetsDirectory)
        }
    }

    private static func refreshHoldingLock(bundledRoot: URL, userWidgetsDirectory: URL) -> Outcome {
        let installed = installedWidgets(in: userWidgetsDirectory)
        guard !installed.isEmpty else { return Outcome() }
        let bundled = bundledWidgets(in: bundledRoot)
        guard !bundled.isEmpty else { return Outcome() }

        let ledgerURL = ledgerURL(for: userWidgetsDirectory)
        var ledger = Ledger.read(from: ledgerURL)
        var outcome = Outcome()

        for entry in installed {
            guard let replacement = bundled[entry.id] else { continue }
            // A record describes the files BarShelf wrote for *that* version.
            // When the installed version differs, something else installed it
            // since — the gallery's Update, `barshelf install` — and those
            // files are the new baseline, not an edit. Keeping the old record
            // would flag the fresh install as modified and block every later
            // bundled update for good.
            var record = ledger.record(for: entry.id)
            if let stale = record, stale.version != entry.version {
                record = nil
            }
            guard isNewer(replacement.version, than: entry.version) else {
                // Already current. Record what is on disk when there is no
                // valid record, so a later hand-edit is detectable. Unless
                // they are the bundled files, they may already hold one.
                if record == nil, let version = entry.version {
                    let onDisk = digest(of: entry.directory)
                    ledger.set(
                        id: entry.id,
                        version: version,
                        digest: onDisk,
                        adopted: onDisk != digest(of: replacement.directory)
                    )
                }
                continue
            }

            // A recorded digest that no longer matches means the user edited
            // the widget in place. Leave it alone — the gallery's explicit
            // "Update" still overwrites it on request.
            if let record, record.digest != digest(of: entry.directory) {
                outcome.skippedLocallyModified.append(entry.id)
                continue
            }

            var keptCopy: URL?
            if record == nil || record?.adopted == true {
                // Without a copy the widget stays as it is.
                guard let copy = keepCopy(of: entry.directory, besides: userWidgetsDirectory) else { continue }
                keptCopy = copy
            }

            do {
                try HeadlessInstaller.installDirectory(
                    from: replacement.directory, to: entry.directory
                )
            } catch {
                // Nothing was replaced; don't gather a copy per launch.
                if let keptCopy { try? FileManager.default.removeItem(at: keptCopy) }
                continue
            }
            ledger.set(
                id: entry.id,
                version: replacement.version,
                digest: digest(of: entry.directory)
            )
            outcome.refreshed.append(Refresh(
                id: entry.id,
                directoryName: entry.directory.lastPathComponent,
                from: entry.version,
                to: replacement.version,
                keptCopy: keptCopy
            ))
        }

        if ledger.isDirty {
            ledger.write(to: ledgerURL)
        }
        return outcome
    }

    /// Copies `directory` to `replaced-widgets/<name>-<yyyyMMdd-HHmmss>` (with
    /// a counter if that exists). Returns the copy, or nil if it failed.
    private static func keepCopy(of directory: URL, besides userWidgetsDirectory: URL) -> URL? {
        let fm = FileManager.default
        let folder = userWidgetsDirectory
            .deletingLastPathComponent()
            .appendingPathComponent(replacedDirectoryName, isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "\(directory.lastPathComponent)-\(formatter.string(from: Date()))"
        var copy = folder.appendingPathComponent(base, isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: copy.path) {
            copy = folder.appendingPathComponent("\(base)-\(counter)", isDirectory: true)
            counter += 1
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: directory, to: copy)
            return copy
        } catch {
            NSLog("barshelf: could not keep a copy of \(directory.path), so it was not updated: \(error)")
            try? fm.removeItem(at: copy)
            return nil
        }
    }

    /// Takes the files BarShelf just installed (Gallery, links, the CLI) as
    /// the new baseline for `directory`'s widget.
    ///
    /// Without this, installing the same version again, or the same version
    /// with different files, left the old record in place: the fresh files no
    /// longer matched it, so every later launch took them for a hand edit and
    /// the widget never received another bundled update.
    ///
    /// An install replaces the whole directory, so this gives up no hand
    /// edit the install had not already overwritten. A package installed on
    /// purpose under a bundled id (a fork kept at the same version) is
    /// treated like any other install: a newer bundled version replaces it,
    /// as it already did for a fork at any other version.
    ///
    /// Only an existing ledger is updated. The refresher creates it on the
    /// first launch with a bundled widget installed, and until then it has no
    /// records to go stale.
    public static func recordInstall(of directory: URL, in userWidgetsDirectory: URL) {
        withLedgerLock(for: userWidgetsDirectory) {
            recordInstallHoldingLock(of: directory, in: userWidgetsDirectory)
        }
    }

    /// `recordInstall` for a caller that already holds `withLedgerLock`
    /// (the lock is not reentrant).
    static func recordInstallHoldingLock(of directory: URL, in userWidgetsDirectory: URL) {
        let url = ledgerURL(for: userWidgetsDirectory)
        guard FileManager.default.fileExists(atPath: url.path),
              let summary = ManifestSummary.read(fromWidgetDirectory: directory)
        else { return }
        var ledger = Ledger.read(from: url)
        if let version = summary.version {
            ledger.set(id: summary.id, version: version, digest: digest(of: directory))
        } else {
            // A versionless install counts as older than any bundled copy, so
            // it needs no baseline; a leftover record would only mislead.
            ledger.remove(id: summary.id)
        }
        if ledger.isDirty {
            ledger.write(to: url)
        }
    }

    /// Runs `body` holding an exclusive `flock` on `.bundled-widgets.lock`
    /// beside the ledger. The app's launch refresh and a `barshelf install`
    /// are separate processes that both read, change and write the ledger;
    /// without the lock one of them could drop the other's record, and a
    /// dropped install record is exactly what makes a widget look hand-edited.
    ///
    /// Waits at most `timeout` (holders keep it for one directory swap, a few
    /// milliseconds), then runs `body` unlocked: a stopped `barshelf install`
    /// must not hang the app's launch on the main thread. If the lock file
    /// cannot be opened, `body` also runs unlocked rather than failing.
    public static func withLedgerLock<T>(
        for userWidgetsDirectory: URL,
        timeout: TimeInterval = 2,
        _ body: () throws -> T
    ) rethrows -> T {
        let lockURL = lockURL(for: userWidgetsDirectory)
        try? FileManager.default.createDirectory(
            at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return try body() }
        defer { close(descriptor) }
        let deadline = Date().addingTimeInterval(timeout)
        var locked = false
        while true {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                locked = true
                break
            }
            guard errno == EWOULDBLOCK || errno == EINTR, Date() < deadline else { break }
            usleep(10_000)
        }
        defer { if locked { flock(descriptor, LOCK_UN) } }
        return try body()
    }

    /// Whether another holder has the ledger lock right now (tests). On
    /// Darwin two `open`s of one file conflict under `flock` even in the same
    /// process, which is what lets a test observe its own lock.
    static func ledgerLockIsHeld(for userWidgetsDirectory: URL) -> Bool {
        let descriptor = open(lockURL(for: userWidgetsDirectory).path, O_RDWR | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        return false
    }

    static func lockURL(for userWidgetsDirectory: URL) -> URL {
        userWidgetsDirectory
            .deletingLastPathComponent()
            .appendingPathComponent(".bundled-widgets.lock")
    }

    static func ledgerURL(for userWidgetsDirectory: URL) -> URL {
        userWidgetsDirectory
            .deletingLastPathComponent()
            .appendingPathComponent(ledgerFileName)
    }

    /// Whether the bundled version supersedes what is installed.
    ///
    /// A manifest without a `version` is treated as older than anything the
    /// bundle declares: the versionless installs in the wild are widgets that
    /// predate the field, and the app bundle is the authority for its own ids.
    static func isNewer(_ bundled: String, than installed: String?) -> Bool {
        guard let installed, !installed.isEmpty else { return true }
        return SemanticVersionOrder.isNewer(bundled, than: installed)
    }

    // MARK: - Scanning

    /// An installed widget: its manifest may legitimately omit `version`
    /// (older hand-written widgets do), in which case anything bundled that
    /// declares one counts as newer.
    struct WidgetOnDisk {
        var id: String
        var version: String?
        var directory: URL
    }

    /// A widget shipped inside the app bundle. Only versioned widgets are
    /// indexed — without a version there is nothing to compare against.
    struct BundledWidget {
        var id: String
        var version: String
        var directory: URL
    }

    /// Installed widgets, keyed by nothing — order follows the directory so
    /// the launch log is stable. Symlinked instance aliases and dotfiles are
    /// skipped; a directory without a readable `widget.json` is ignored.
    static func installedWidgets(in root: URL) -> [WidgetOnDisk] {
        children(of: root).compactMap { url in
            guard let summary = ManifestSummary.read(fromWidgetDirectory: url)
            else { return nil }
            return WidgetOnDisk(
                id: summary.id, version: summary.version, directory: url
            )
        }
    }

    /// Bundled widgets keyed by manifest id. A duplicate id keeps the first
    /// directory found, so the bundle is never ambiguous about what "newer"
    /// means.
    static func bundledWidgets(in root: URL) -> [String: BundledWidget] {
        var index: [String: BundledWidget] = [:]
        for url in children(of: root) {
            guard let summary = ManifestSummary.read(fromWidgetDirectory: url),
                  let version = summary.version,
                  index[summary.id] == nil
            else { continue }
            index[summary.id] = BundledWidget(
                id: summary.id, version: version, directory: url
            )
        }
        return index
    }

    /// Real (non-symlink) child directories, dotfiles excluded, sorted by name.
    private static func children(of root: URL) -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let url = root.appendingPathComponent(name, isDirectory: true)
            guard let values = try? url.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            ), values.isDirectory == true, values.isSymbolicLink != true
            else { return nil }
            return url
        }
    }

    // MARK: - Content digest

    /// SHA-256 over the directory's files: every relative path and its bytes,
    /// in sorted order. Used only to tell "as BarShelf wrote it" apart from
    /// "edited since", so it covers content and layout, not file metadata.
    static func digest(of directory: URL) -> String {
        let fm = FileManager.default
        var hasher = SHA256()
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return "" }

        var files: [(path: String, url: URL)] = []
        let prefix = directory.standardizedFileURL.path
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true else { continue }
            var relative = url.standardizedFileURL.path
            if relative.hasPrefix(prefix) {
                relative = String(relative.dropFirst(prefix.count))
            }
            files.append((relative, url))
        }

        for file in files.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data(file.path.utf8))
            if let contents = try? Data(contentsOf: file.url) {
                hasher.update(data: contents)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Ledger

    /// What BarShelf last wrote for each bundled widget. Its only job is to
    /// answer "have these files changed since we put them there?", so a
    /// missing or corrupt ledger simply means "no opinion" and the refresher
    /// falls back to comparing versions, keeping a copy of what it replaces.
    struct Ledger {
        struct Record: Codable, Equatable {
            var version: String
            var digest: String
            /// True when the files were found on disk rather than written by
            /// BarShelf, so they may hold an edit. Missing otherwise, and in
            /// older ledgers, which count as written: taking them for edits
            /// would leave everyone a copy of every widget.
            var adopted: Bool?
        }

        private struct Document: Codable {
            var version: Int
            var widgets: [String: Record]
        }

        private static let formatVersion = 1

        private var widgets: [String: Record] = [:]
        private(set) var isDirty = false

        static func read(from url: URL) -> Ledger {
            var ledger = Ledger()
            guard let data = try? Data(contentsOf: url),
                  let document = try? JSONDecoder().decode(Document.self, from: data),
                  document.version == formatVersion
            else { return ledger }
            ledger.widgets = document.widgets
            return ledger
        }

        func record(for id: String) -> Record? { widgets[id] }

        mutating func remove(id: String) {
            guard widgets.removeValue(forKey: id) != nil else { return }
            isDirty = true
        }

        mutating func set(id: String, version: String, digest: String, adopted: Bool = false) {
            let record = Record(version: version, digest: digest, adopted: adopted ? true : nil)
            guard widgets[id] != record else { return }
            widgets[id] = record
            isDirty = true
        }

        func write(to url: URL) {
            let document = Document(version: Self.formatVersion, widgets: widgets)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(document) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Manifest id/version probe

/// The two fields the refresher needs out of a `widget.json`.
///
/// Decoding the full `Manifest` would validate and reject perfectly
/// installable widgets (unsupported schema versions, missing entry points),
/// and `version` is not part of `Manifest` at all — it is read alongside it
/// wherever a version is displayed. This reads just the pair.
struct ManifestSummary: Decodable {
    var id: String
    var version: String?

    static func read(fromWidgetDirectory directory: URL) -> ManifestSummary? {
        let manifest = directory.appendingPathComponent(WidgetDiscovery.manifestFileName)
        guard let data = try? Data(contentsOf: manifest),
              let summary = try? JSONDecoder().decode(ManifestSummary.self, from: data),
              !summary.id.isEmpty
        else { return nil }
        return summary
    }
}
