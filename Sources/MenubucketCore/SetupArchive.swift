import Darwin
import Foundation

/// Everything a person set up in BarShelf as one file, to carry to another
/// Mac or to go back to: the widgets, where they sit, their settings, the
/// Dock profiles and the keyboard script.
///
/// Left out on purpose: Keychain secrets, permission decisions, and what the
/// widgets collected (`storage`, `cache`, usage counts). What changes the Mac
/// itself is not switched on by a file either: opening at login, the keyboard
/// extension and hiding the Apple Dock stay as they are where it is imported.
///
/// An import takes effect as the app starts, before any store reads its file
/// (`applyPending`); the setup it replaces is kept in `setup-backups`.
public struct SetupArchive: Codable, Equatable, Sendable {
    public static let fileExtension = "barshelfsetup"
    public static let currentFormat = 1
    /// Decoded size of all files together.
    static let maxBytes = 64 * 1024 * 1024
    static let maxFiles = 20_000

    static let appPreferences = "app-prefs.json"
    static let widgetPreferences = "prefs.json"
    static let dock = "dock.json"
    static let automation = "automation.json"
    static let settingsFiles = [appPreferences, widgetPreferences, dock, automation]
    /// Which bundled widgets are untouched, so app updates keep reaching them.
    static let ledger = ".bundled-widgets.json"
    static let pendingFile = "setup-import.pending"
    /// There only while an import is being swapped in.
    static let journalFile = "setup-import.journal"
    private static let stagingPrefix = ".setup-staging-"
    private static let backupsFolder = "setup-backups"
    static let backupArchive = "BarShelf Setup.\(fileExtension)"

    /// Stands for the home folder in settings, whose name differs per Mac.
    static let homeToken = "{{barshelf-home}}"

    public struct File: Codable, Equatable, Sendable {
        var path: String
        var data: Data
        var executable: Bool
    }

    public struct Widget: Codable, Equatable, Sendable {
        var folder: String
        var files: [File]
    }

    /// A copy of a widget: a link beside it, named `<id>--<label>`.
    struct Copy: Codable, Equatable, Sendable {
        var name: String
        /// The widget folder it shows.
        var folder: String
    }

    public private(set) var format: Int
    public private(set) var appVersion: String
    public private(set) var exportedAt: Date
    var settings: [String: Data]
    var widgets: [Widget]
    var copies: [Copy]

    public var widgetCount: Int { widgets.count + copies.count }

    /// Widget folders not carried whole.
    public struct Omissions: Equatable, Sendable {
        /// Links to a folder outside BarShelf.
        public var linked: [String] = []
        /// Missing hidden files, `node_modules` or links of their own.
        public var partial: [String] = []
    }

    public enum Failure: LocalizedError, Equatable {
        case notASetup
        case newerFormat
        case tooLarge
        case damaged(String)
        case stillRunning
        case interrupted

        public var errorDescription: String? {
            switch self {
            case .notASetup: return "not a BarShelf setup file"
            case .newerFormat: return "made by a newer version of BarShelf"
            case .tooLarge: return "larger than \(SetupArchive.maxBytes / 1_048_576) MB"
            case .damaged(let detail): return "damaged: \(detail)"
            case .stillRunning: return "the other copy of BarShelf did not quit"
            case .interrupted: return "stopped before it was done"
            }
        }
    }

    // MARK: - Export

    /// Reads the setup in `support`.
    public static func capture(
        from support: URL = BarShelfDirectories.applicationSupport,
        home: String = NSHomeDirectory(),
        appVersion: String,
        now: Date = Date()
    ) throws -> (archive: SetupArchive, omitted: Omissions) {
        let fm = FileManager.default
        var settings: [String: Data] = [:]
        for name in settingsFiles + [ledger] {
            let file = support.appendingPathComponent(name)
            guard fm.fileExists(atPath: file.path) else { continue }
            var object = try jsonObject(Data(contentsOf: file), name: name)
            // True of this Mac only.
            if name == dock { object["appleDockBackup"] = nil }
            settings[name] = try encode(replacingStrings(in: object) { path in
                path == home ? homeToken : path.hasPrefix(home + "/") ? homeToken + path.dropFirst(home.count) : path
            })
        }

        var widgets: [Widget] = [], omitted = Omissions()
        var budget = Budget()
        let root = support.appendingPathComponent("widgets", isDirectory: true)
        let links = try linkedFolders(in: root)
        for folder in try contents(of: root) {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true, values.isDirectory == true else { continue }
            var files: [File] = [], whole = true
            try collect(folder, prefix: "", into: &files, budget: &budget, whole: &whole)
            widgets.append(Widget(folder: folder.lastPathComponent, files: files))
            if !whole { omitted.partial.append(folder.lastPathComponent) }
        }
        omitted.linked = links.outside
        return (SetupArchive(format: currentFormat, appVersion: appVersion, exportedAt: now,
                             settings: settings, widgets: widgets, copies: links.copies), omitted)
    }

    /// Widgets in `support` that link outside it: an import takes them off
    /// the shelf, as no archive can hold them.
    public static func outsideWidgets(in support: URL = BarShelfDirectories.applicationSupport) -> [String] {
        (try? linkedFolders(in: support.appendingPathComponent("widgets", isDirectory: true)).outside) ?? []
    }

    /// Sorts the links in the widgets folder into copies of a widget there
    /// and the rest.
    private static func linkedFolders(in root: URL) throws -> (copies: [Copy], outside: [String]) {
        let entries = try contents(of: root).map { url in
            (url: url, isLink: try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
        }
        let folders = Set(entries.filter { !$0.isLink }.map(\.url.lastPathComponent))
        let parent = root.resolvingSymlinksInPath().path
        var copies: [Copy] = [], outside: [String] = []
        for entry in entries where entry.isLink {
            let name = entry.url.lastPathComponent
            let target = entry.url.resolvingSymlinksInPath()
            if target.deletingLastPathComponent().path == parent, folders.contains(target.lastPathComponent) {
                copies.append(Copy(name: name, folder: target.lastPathComponent))
            } else {
                outside.append(name)
            }
        }
        return (copies, outside)
    }

    private struct Budget {
        var bytes = 0, files = 0
        mutating func add(_ count: Int) throws {
            bytes += count
            files += 1
            guard bytes <= SetupArchive.maxBytes, files <= SetupArchive.maxFiles else { throw Failure.tooLarge }
        }
    }

    /// Sorted, without hidden entries (`.git`, `.env`, `.DS_Store`); empty
    /// when the folder is not there.
    private static func contents(of directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ).filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func collect(
        _ directory: URL, prefix: String, into files: inout [File], budget: inout Budget, whole: inout Bool
    ) throws {
        // The Finder's and Git's own files are no loss.
        let hidden = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix(".") && ![".DS_Store", ".git", ".gitignore"].contains($0) }
        if !hidden.isEmpty { whole = false }
        for url in try contents(of: directory) {
            let name = url.lastPathComponent
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            if values.isSymbolicLink == true || name == "node_modules" { whole = false; continue }
            if values.isDirectory == true {
                try collect(url, prefix: prefix + name + "/", into: &files, budget: &budget, whole: &whole)
            } else if values.isRegularFile == true {
                // Before reading, so a huge file is never loaded.
                try budget.add(values.fileSize ?? 0)
                files.append(File(path: prefix + name, data: try Data(contentsOf: url),
                                  executable: FileManager.default.isExecutableFile(atPath: url.path)))
            }
        }
    }

    /// The file's contents, for `decode`.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Settings can hold addresses and names, so the file is the owner's only.
    public func write(to url: URL) throws {
        try encoded().write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: - Reading

    public static func read(from url: URL) throws -> SetupArchive {
        // Base64 takes a third more, plus the names.
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxBytes * 2 else { throw Failure.tooLarge }
        return try decode(Data(contentsOf: url))
    }

    /// Checked whole, so nothing in a bad file is ever written.
    public static func decode(_ data: Data) throws -> SetupArchive {
        struct Header: Decodable { var format: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Failure.notASetup }
        guard header.format <= currentFormat else { throw Failure.newerFormat }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let archive = try? decoder.decode(SetupArchive.self, from: data) else { throw Failure.notASetup }
        try archive.validate()
        return archive
    }

    private func validate() throws {
        for (name, data) in settings {
            guard Self.settingsFiles.contains(name) || name == Self.ledger else { throw Failure.damaged(name) }
            _ = try Self.jsonObject(data, name: name)
        }
        var folders: Set<String> = []
        var budget = Budget()
        for widget in widgets {
            guard Self.isPlainName(widget.folder), folders.insert(widget.folder.lowercased()).inserted
            else { throw Failure.damaged(widget.folder) }
            var paths: Set<String> = []
            for file in widget.files {
                let parts = file.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard parts.allSatisfy(Self.isPlainName), paths.insert(file.path.lowercased()).inserted
                else { throw Failure.damaged("\(widget.folder)/\(file.path)") }
                try budget.add(file.data.count)
            }
        }
        let originals = Set(widgets.map(\.folder))
        for copy in copies {
            guard Self.isPlainName(copy.name), originals.contains(copy.folder),
                  folders.insert(copy.name.lowercased()).inserted
            else { throw Failure.damaged(copy.name) }
        }
    }

    /// One visible path component: never empty, `..`, or a path of its own.
    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0") && name.utf8.count <= 255
    }

    // MARK: - Import

    private struct Pending: Codable {
        /// The copy of the app that asked, still running and saving its files.
        var requestedBy: Int32
        var archive: Data
    }

    /// Leaves the archive for the next start of the app.
    public func stage(
        in support: URL = BarShelfDirectories.applicationSupport, requestedBy pid: Int32 = getpid()
    ) throws {
        let file = support.appendingPathComponent(Self.pendingFile)
        try JSONEncoder().encode(Pending(requestedBy: pid, archive: encoded())).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The replaced setup in `backup`, when it could be made into an archive.
    public static func archive(inBackup backup: URL) -> URL? {
        let file = backup.appendingPathComponent(backupArchive)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    public static func discardPending(in support: URL = BarShelfDirectories.applicationSupport) {
        try? FileManager.default.removeItem(at: support.appendingPathComponent(pendingFile))
    }

    public enum Outcome: Equatable {
        /// `backup` holds the setup from before.
        case applied(backup: URL)
        /// Everything is as it was.
        /// `failure` is nil for an error of the system's.
        case failed(Failure?, detail: String)
        /// Stopped part way and not undone yet; `backups` holds what is
        /// missing. The next start tries again.
        case unfinished(backups: URL)
    }

    /// Puts a staged archive in place; nil when there is none. Call before
    /// anything reads the settings files.
    public static func applyPending(
        in support: URL = BarShelfDirectories.applicationSupport,
        home: String = NSHomeDirectory(),
        appVersion: String,
        timeout: TimeInterval = 15,
        now: Date = Date()
    ) -> Outcome? {
        // One copy of the app at a time; the lock ends with the process.
        let lock = open(support.path, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else { return nil }
        defer { close(lock) }
        let patience = Date().addingTimeInterval(timeout + 5)
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < patience else {
                NSLog("barshelf: another copy is still importing a setup")
                return nil
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        let recovered = recover(in: support)
        if case .unfinished = recovered {
            // Another import now would lose the way back.
            discardPending(in: support)
            return recovered
        }
        let file = support.appendingPathComponent(pendingFile)
        guard let data = try? Data(contentsOf: file) else { return recovered }
        // Gone first: whatever happens next, it is never tried twice.
        guard (try? FileManager.default.removeItem(at: file)) != nil else { return recovered }
        do {
            let pending = try JSONDecoder().decode(Pending.self, from: data)
            let archive = try decode(pending.archive)
            // Quitting saves settings, which must not land on the new files.
            let deadline = Date().addingTimeInterval(timeout)
            while pending.requestedBy != getpid(), kill(pending.requestedBy, 0) == 0 {
                guard Date() < deadline else { throw Failure.stillRunning }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return .applied(backup: try archive.apply(to: support, home: home, appVersion: appVersion, now: now))
        } catch {
            NSLog("barshelf: setup import failed: \(error)")
            if FileManager.default.fileExists(atPath: support.appendingPathComponent(journalFile).path) {
                return .unfinished(backups: support.appendingPathComponent(backupsFolder))
            }
            return .failed(error as? Failure, detail: ErrorText.message(for: error))
        }
    }

    /// Undoes an import that a crash or power cut stopped half way, and
    /// clears what it had prepared.
    private static func recover(in support: URL) -> Outcome? {
        let fm = FileManager.default
        let journal = support.appendingPathComponent(journalFile)
        var outcome: Outcome?
        if fm.fileExists(atPath: journal.path) {
            let backups = support.appendingPathComponent(backupsFolder)
            do {
                let data = try Data(contentsOf: journal)
                guard let plan = try? JSONDecoder().decode(Journal.self, from: data) else {
                    // Nothing says what to undo, now or later.
                    NSLog("barshelf: the record of a setup import is damaged")
                    try fm.removeItem(at: journal)
                    return .unfinished(backups: backups)
                }
                try plan.undo(in: support)
                try fm.removeItem(at: journal)
                outcome = .failed(.interrupted, detail: "")
            } catch {
                // Kept, with what it needs, for the next start.
                NSLog("barshelf: undoing a setup import failed: \(error)")
                return .unfinished(backups: backups)
            }
        }
        for name in (try? fm.contentsOfDirectory(atPath: support.path)) ?? [] where name.hasPrefix(stagingPrefix) {
            try? fm.removeItem(at: support.appendingPathComponent(name))
        }
        return outcome
    }

    /// Returns the folder the replaced setup was moved to. It also holds that
    /// setup as an archive, unless it could not be read as one.
    func apply(to support: URL, home: String, appVersion: String, now: Date) throws -> URL {
        let fm = FileManager.default
        // A damaged or oversized setup must not keep a good one out.
        let current = try? Self.capture(from: support, home: home, appVersion: appVersion, now: now).archive

        // Written whole beside the live files first, so the swap is renames.
        let staging = support.appendingPathComponent(Self.stagingPrefix + UUID().uuidString, isDirectory: true)
        let journal = support.appendingPathComponent(Self.journalFile)
        // An unfinished swap still needs it.
        defer { if !fm.fileExists(atPath: journal.path) { try? fm.removeItem(at: staging) } }
        let widgetsRoot = staging.appendingPathComponent("widgets", isDirectory: true)
        let liveWidgets = support.appendingPathComponent("widgets", isDirectory: true)
        try fm.createDirectory(at: widgetsRoot, withIntermediateDirectories: true)
        for widget in widgets {
            let folder = widgetsRoot.appendingPathComponent(widget.folder, isDirectory: true)
            if current?.widgets.contains(widget) == true {
                // Already here: keep it with the files no archive carries.
                try fm.copyItem(at: liveWidgets.appendingPathComponent(widget.folder), to: folder)
                continue
            }
            // Fails when the disk takes two names for the same one.
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            for file in widget.files {
                let target = folder.appendingPathComponent(file.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: target, options: .withoutOverwriting)
                try fm.setAttributes([.posixPermissions: file.executable ? 0o755 : 0o644], ofItemAtPath: target.path)
            }
        }
        for copy in copies {
            try fm.createSymbolicLink(at: widgetsRoot.appendingPathComponent(copy.name),
                                      withDestinationURL: liveWidgets.appendingPathComponent(copy.folder))
        }
        for (name, data) in settings {
            var object = try Self.jsonObject(data, name: name)
            object = Self.replacingStrings(in: object) { text in
                text == Self.homeToken || text.hasPrefix(Self.homeToken + "/")
                    ? home + text.dropFirst(Self.homeToken.count) : text
            }
            let live = (try? Self.jsonObject(Data(contentsOf: support.appendingPathComponent(name)), name: name)) ?? [:]
            Self.keepLocalChoices(&object, from: live, name: name)
            let target = staging.appendingPathComponent(name)
            try Self.encode(object).write(to: target)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }

        let backup = try Self.newBackupFolder(in: support, now: now)
        try current?.write(to: backup.appendingPathComponent(Self.backupArchive))

        // Before the swap, so a crash can only cost an approval.
        let permissions = support.appendingPathComponent("permissions.json")
        let decisions = try? Data(contentsOf: permissions)
        do {
            try resetApprovals(at: permissions, staged: widgetsRoot, current: current)
            // A settings file the archive lacks stays; the ledger belongs to
            // the widgets and goes with them.
            let names = ["widgets", Self.ledger] + Self.settingsFiles.filter { settings[$0] != nil }
            try Journal(staging: staging.lastPathComponent, backup: backup.lastPathComponent, names: names,
                        staged: names.filter { fm.fileExists(atPath: staging.appendingPathComponent($0).path) })
                .swap(in: support)
        } catch {
            // Not while the new widgets may still be in place.
            if !fm.fileExists(atPath: journal.path), let decisions { try? decisions.write(to: permissions, options: .atomic) }
            throw error
        }
        return backup
    }

    /// The swap, written down before it starts so that it can be undone from
    /// wherever it stopped, by this process or the next.
    struct Journal: Codable {
        var staging: String
        var backup: String
        /// What is replaced; `staged` are those with something to put there.
        var names: [String]
        var staged: [String]

        private func places(_ name: String, in support: URL) -> (live: URL, staged: URL, backup: URL) {
            (support.appendingPathComponent(name),
             support.appendingPathComponent(staging).appendingPathComponent(name),
             support.appendingPathComponent(SetupArchive.backupsFolder)
                .appendingPathComponent(backup).appendingPathComponent(name))
        }

        func swap(in support: URL) throws {
            let fm = FileManager.default
            let journal = support.appendingPathComponent(SetupArchive.journalFile)
            // On the disk before the first move, for a power cut.
            let written = FileManager.default.enumerator(
                at: support.appendingPathComponent(staging), includingPropertiesForKeys: [.isRegularFileKey])
            while let url = written?.nextObject() as? URL {
                if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { Self.flush(url) }
            }
            try JSONEncoder().encode(self).write(to: journal, options: .atomic)
            Self.flush(journal, wholeDrive: true)
            do {
                for name in names {
                    let at = places(name, in: support)
                    if fm.fileExists(atPath: at.live.path) { try fm.moveItem(at: at.live, to: at.backup) }
                    if staged.contains(name) { try fm.moveItem(at: at.staged, to: at.live) }
                }
                try fm.removeItem(at: journal)
            } catch {
                try undo(in: support)
                try? fm.removeItem(at: journal)
                throw error
            }
        }

        private static func flush(_ url: URL, wholeDrive: Bool = false) {
            let file = open(url.path, O_RDONLY | O_CLOEXEC)
            guard file >= 0 else { return }
            if !wholeDrive || fcntl(file, F_FULLFSYNC) != 0 { fsync(file) }
            close(file)
        }

        /// Safe to repeat: each step looks at what is where. One that fails
        /// does not keep the others from being undone.
        func undo(in support: URL) throws {
            var failure: Error?
            for name in names.reversed() {
                do { try undo(name, in: support) } catch { failure = failure ?? error }
            }
            if let failure { throw failure }
        }

        private func undo(_ name: String, in support: URL) throws {
            let fm = FileManager.default
            let at = places(name, in: support)
            if staged.contains(name), !fm.fileExists(atPath: at.staged.path), fm.fileExists(atPath: at.live.path) {
                try fm.moveItem(at: at.live, to: at.staged)
            }
            guard fm.fileExists(atPath: at.backup.path) else { return }
            if fm.fileExists(atPath: at.live.path) {
                // Written by the app since; kept, but not in the way.
                try fm.moveItem(at: at.live, to: at.backup.deletingLastPathComponent()
                    .appendingPathComponent("Replaced \(UUID().uuidString) \(name)"))
            }
            try fm.moveItem(at: at.backup, to: at.live)
        }
    }

    /// What a file must not decide for this Mac.
    private static func keepLocalChoices(_ object: inout [String: Any], from live: [String: Any], name: String) {
        switch name {
        case appPreferences:
            object["launchAtLogin"] = live["launchAtLogin"] ?? false
            object["checkForUpdatesAutomatically"] = live["checkForUpdatesAutomatically"]
            object["usageCountsEnabled"] = live["usageCountsEnabled"]
        case automation:
            let same = object["source"] as? String == live["source"] as? String
            object["enabled"] = same && live["enabled"] as? Bool == true
            object["stopped"] = live["stopped"]
        case dock:
            let replaces = DockConfiguration.Mode.replace.rawValue
            if live["mode"] as? String == replaces {
                object["mode"] = replaces
            } else if object["mode"] as? String == replaces {
                object["mode"] = DockConfiguration.Mode.alongside.rawValue
            }
            object["appleDockBackup"] = live["appleDockBackup"]
            object["appleDockLayouts"] = object["appleDockLayouts"] as? Bool == true
                && live["appleDockLayouts"] as? Bool == true
        default: break
        }
    }

    /// Forgets every decision but those on widgets whose files and settings
    /// are exactly what this Mac had: an approval was for what ran here.
    private func resetApprovals(at file: URL, staged: URL, current: SetupArchive?) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        // The ids as the app will read them, from the disk: it may take
        // `Widget.json` for `widget.json`.
        var same: [String: Bool] = [:]
        for widget in widgets {
            let url = staged.appendingPathComponent(widget.folder).appendingPathComponent("widget.json")
            guard let data = try? Data(contentsOf: url), let id = try? Manifest.decode(from: data).id else { continue }
            same[id] = same[id] != false && current?.widgets.contains(widget) == true
        }
        let kept = Set(same.filter { id, isSame in
            isSame && NSDictionary(dictionary: widgetSettings(of: id))
                == NSDictionary(dictionary: current?.widgetSettings(of: id) ?? [:])
        }.keys)
        PermissionStore(fileURL: file).keepOnly(kept)
        // Read back: a store that could not save must not leave approvals.
        guard PermissionStore(fileURL: file).widgetIDs.isSubset(of: kept) else {
            throw Failure.damaged("permissions.json")
        }
    }

    /// The settings of a widget and its duplicates (`<id>--<name>`).
    private func widgetSettings(of id: String) -> [String: Any] {
        guard let data = settings[Self.widgetPreferences],
              let object = try? Self.jsonObject(data, name: Self.widgetPreferences),
              let all = object["settings"] as? [String: Any] else { return [:] }
        return all.filter { $0.key == id || $0.key.hasPrefix(id + "--") }
    }

    private static func newBackupFolder(in support: URL, now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let root = support.appendingPathComponent(backupsFolder, isDirectory: true)
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stamp = formatter.string(from: now)
        for suffix in [""] + (2...50).map({ " \($0)" }) {
            let folder = root.appendingPathComponent(stamp + suffix, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: folder.path) else { continue }
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return folder
        }
        throw CocoaError(.fileWriteFileExists)
    }

    // MARK: - JSON

    private static func jsonObject(_ data: Data, name: String) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw Failure.damaged(name) }
        return object
    }

    private static func encode(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func replacingStrings(in object: [String: Any], _ change: (String) -> String) -> [String: Any] {
        func walk(_ value: Any) -> Any {
            switch value {
            case let text as String: return change(text)
            case let list as [Any]: return list.map(walk)
            case let object as [String: Any]: return object.mapValues(walk)
            default: return value
            }
        }
        return object.mapValues(walk)
    }
}
