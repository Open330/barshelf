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

        /// The ids in it; a folder can hold more than one widget.
        var manifestIDs: Set<String> {
            Set(files.compactMap { file in
                guard (file.path as NSString).lastPathComponent == "widget.json",
                      let json = try? JSONSerialization.jsonObject(with: file.data) as? [String: Any]
                else { return nil }
                return json["id"] as? String
            })
        }
    }

    public private(set) var format: Int
    public private(set) var appVersion: String
    public private(set) var exportedAt: Date
    var settings: [String: Data]
    var widgets: [Widget]

    public var widgetCount: Int { widgets.count }

    public enum Failure: LocalizedError, Equatable {
        case notASetup
        case newerFormat
        case tooLarge
        case damaged(String)
        case stillRunning

        public var errorDescription: String? {
            switch self {
            case .notASetup: return "not a BarShelf setup file"
            case .newerFormat: return "made by a newer version of BarShelf"
            case .tooLarge: return "larger than \(SetupArchive.maxBytes / 1_048_576) MB"
            case .damaged(let detail): return "damaged: \(detail)"
            case .stillRunning: return "the other copy of BarShelf did not quit"
            }
        }
    }

    // MARK: - Export

    /// Reads the setup in `support`. `skipped` names widget folders that only
    /// link elsewhere and so are not in the archive.
    public static func capture(
        from support: URL = BarShelfDirectories.applicationSupport,
        home: String = NSHomeDirectory(),
        appVersion: String,
        now: Date = Date()
    ) throws -> (archive: SetupArchive, skipped: [String]) {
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

        var widgets: [Widget] = [], skipped: [String] = []
        var budget = Budget()
        let root = support.appendingPathComponent("widgets", isDirectory: true)
        for folder in try contents(of: root) {
            let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true { skipped.append(folder.lastPathComponent); continue }
            guard values.isDirectory == true else { continue }
            var files: [File] = []
            try collect(folder, prefix: "", into: &files, budget: &budget)
            widgets.append(Widget(folder: folder.lastPathComponent, files: files))
        }
        return (SetupArchive(format: currentFormat, appVersion: appVersion, exportedAt: now,
                             settings: settings, widgets: widgets), skipped)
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
        _ directory: URL, prefix: String, into files: inout [File], budget: inout Budget
    ) throws {
        for url in try contents(of: directory) {
            let name = url.lastPathComponent
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if name != "node_modules" { try collect(url, prefix: prefix + name + "/", into: &files, budget: &budget) }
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

    public static func discardPending(in support: URL = BarShelfDirectories.applicationSupport) {
        try? FileManager.default.removeItem(at: support.appendingPathComponent(pendingFile))
    }

    public enum Outcome: Equatable {
        /// `backup` holds the setup from before.
        case applied(backup: URL)
        /// Everything is as it was.
        /// `failure` is nil for an error of the system's.
        case failed(Failure?, detail: String)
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
        let file = support.appendingPathComponent(pendingFile)
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Gone first: whatever happens next, it is never tried twice.
        guard (try? FileManager.default.removeItem(at: file)) != nil else { return nil }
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
            return .failed(error as? Failure, detail: ErrorText.message(for: error))
        }
    }

    /// Returns the folder the replaced setup was moved to.
    func apply(to support: URL, home: String, appVersion: String, now: Date) throws -> URL {
        let fm = FileManager.default
        let (current, _) = try Self.capture(from: support, home: home, appVersion: appVersion, now: now)

        // Written whole beside the live files first, so the swap is renames.
        let staging = support.appendingPathComponent(".setup-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        let widgetsRoot = staging.appendingPathComponent("widgets", isDirectory: true)
        try fm.createDirectory(at: widgetsRoot, withIntermediateDirectories: true)
        for widget in widgets {
            let folder = widgetsRoot.appendingPathComponent(widget.folder, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in widget.files {
                let target = folder.appendingPathComponent(file.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: target)
                try fm.setAttributes([.posixPermissions: file.executable ? 0o755 : 0o644], ofItemAtPath: target.path)
            }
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
        try current.write(to: backup.appendingPathComponent("BarShelf Setup.\(Self.fileExtension)"))

        // Widgets that differ ask again: an approval was for what ran here.
        // Before the swap, so a crash can only cost an approval.
        let permissions = support.appendingPathComponent("permissions.json")
        let decisions = try? Data(contentsOf: permissions)
        do {
            try resetApprovals(at: permissions, comparedTo: current)
            // A settings file the archive lacks stays; the ledger belongs to
            // the widgets and goes with them.
            try Self.swap(["widgets", Self.ledger] + Self.settingsFiles.filter { settings[$0] != nil },
                          from: staging, into: support, backup: backup)
        } catch {
            if let decisions { try? decisions.write(to: permissions, options: .atomic) }
            throw error
        }
        return backup
    }

    /// Moves each live item to `backup` and the staged one in its place. On
    /// an error every move is undone, last first.
    private static func swap(_ names: [String], from staging: URL, into support: URL, backup: URL) throws {
        let fm = FileManager.default
        var done: [(from: URL, to: URL)] = []
        func move(_ from: URL, _ to: URL) throws {
            guard fm.fileExists(atPath: from.path) else { return }
            try fm.moveItem(at: from, to: to)
            done.append((from, to))
        }
        do {
            for name in names {
                let live = support.appendingPathComponent(name)
                try move(live, backup.appendingPathComponent(name))
                try move(staging.appendingPathComponent(name), live)
            }
        } catch {
            for step in done.reversed() { try? fm.moveItem(at: step.to, to: step.from) }
            throw error
        }
    }

    /// What a file must not switch on by itself.
    private static func keepLocalChoices(_ object: inout [String: Any], from live: [String: Any], name: String) {
        switch name {
        case appPreferences:
            object["launchAtLogin"] = live["launchAtLogin"] ?? false
        case automation:
            let same = object["source"] as? String == live["source"] as? String
            object["enabled"] = same && live["enabled"] as? Bool == true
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

    /// Forgets the decision on every widget whose files or settings are not
    /// exactly what this Mac had when it was made.
    private func resetApprovals(at file: URL, comparedTo current: SetupArchive) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let store = PermissionStore(fileURL: file)
        let ids = widgets.reduce(into: Set<String>()) { $0.formUnion($1.manifestIDs) }
        for id in ids where !isSame(id, as: current) { store.reset(widgetId: id) }
        // Read back: a store that could not save must not leave approvals.
        let saved = PermissionStore(fileURL: file)
        for id in ids where !isSame(id, as: current) && saved.record(forWidget: id) != nil {
            throw Failure.damaged("permissions.json")
        }
    }

    private func isSame(_ id: String, as other: SetupArchive) -> Bool {
        widgets.filter { $0.manifestIDs.contains(id) } == other.widgets.filter { $0.manifestIDs.contains(id) }
            && NSDictionary(dictionary: widgetSettings(of: id)) == NSDictionary(dictionary: other.widgetSettings(of: id))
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
        let root = support.appendingPathComponent("setup-backups", isDirectory: true)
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
