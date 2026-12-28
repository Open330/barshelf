import Foundation

// MARK: - R06 공통 계약 1 — HeadlessInstaller (설치 파이프라인)

/// One installable widget found inside a fetched archive.
///
/// `sourceDirectory` points into the temporary staging area produced by
/// `HeadlessInstaller.fetchCandidates`/`fetchSession`; it stays valid until
/// the staging root is cleaned up (or the OS purges the temp directory).
public struct InstallCandidate: Equatable, Sendable {
    public let manifest: Manifest
    /// Directory containing `widget.json` (inside the extraction staging).
    public let sourceDirectory: URL
    /// Human-readable permission summary (exec / keychain / notifications).
    public let permissionSummary: [String]
    /// Optional `version` string from widget.json (display only).
    public let displayVersion: String?
    /// Path relative to the discovery root (for messages).
    public let relativePath: String
    /// See `WidgetDiscovery.Candidate.isWrappedPlugin`.
    public private(set) var isWrappedPlugin = false

    public init(
        manifest: Manifest,
        sourceDirectory: URL,
        permissionSummary: [String],
        displayVersion: String? = nil,
        relativePath: String = "."
    ) {
        self.manifest = manifest
        self.sourceDirectory = sourceDirectory
        self.permissionSummary = permissionSummary
        self.displayVersion = displayVersion
        self.relativePath = relativePath
    }

    public init(_ discovered: WidgetDiscovery.Candidate) {
        let workflow = Self.loadWorkflow(for: discovered)
        self.init(
            manifest: discovered.manifest,
            sourceDirectory: discovered.directory,
            permissionSummary: WidgetDiscovery.permissionSummary(
                for: discovered.manifest,
                workflow: workflow
            ),
            displayVersion: discovered.displayVersion,
            relativePath: discovered.relativePath
        )
        isWrappedPlugin = discovered.isWrappedPlugin
    }

    public static func loadWorkflow(
        for candidate: WidgetDiscovery.Candidate
    ) -> WorkflowDefinition? {
        guard candidate.manifest.entry.kind == "workflow" else { return nil }
        guard let url = try? WidgetEntryResolver.resolve(
            directory: candidate.directory,
            main: candidate.manifest.entry.main,
            defaultName: "workflow.json"
        ) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? WorkflowDefinition.decode(from: data)
    }

    /// "Name (id) v1.2.3" — shared display line for dialogs and CLI output.
    public var displayLine: String {
        var line = "\(manifest.name) (\(manifest.id))"
        if let displayVersion {
            line += " v\(displayVersion)"
        }
        return line
    }
}

/// Headless download → extract → discover → install pipeline (URL-install
/// v1). No UI, no AppKit — shared by the app's `WidgetInstaller` (GUI + CLI
/// mode) and the standalone `barshelf` CLI.
public enum HeadlessInstaller {
    /// Archive download cap (bytes).
    // Repo archives legitimately reach tens of MB once app assets are in the
    // zip (e.g. file-stack ships hero images/screenshots at ~50 MB), so this
    // guards memory/bandwidth abuse rather than typical repo size.
    public static let maxDownloadBytes = 128 * 1024 * 1024

    public final class InstallRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let origin: URL
        public init(origin: URL) { self.origin = origin }

        public func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let destination = request.url,
                  HeadlessInstaller.redirectAllowed(from: origin, to: destination)
            else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    /// Same-origin redirects are accepted. GitHub release/repository URLs may
    /// additionally move to GitHub's controlled download hosts.
    public static func redirectAllowed(from origin: URL, to destination: URL) -> Bool {
        guard origin.scheme?.lowercased() == "https",
              destination.scheme?.lowercased() == "https",
              let originHost = origin.host?.lowercased(),
              let destinationHost = destination.host?.lowercased()
        else { return false }
        if originHost == destinationHost {
            return (origin.port ?? 443) == (destination.port ?? 443)
        }
        let githubOrigins: Set<String> = [
            "github.com", "www.github.com", "api.github.com", "codeload.github.com"
        ]
        let githubDestinations: Set<String> = [
            "codeload.github.com", "objects.githubusercontent.com",
            "release-assets.githubusercontent.com", "raw.githubusercontent.com"
        ]
        return githubOrigins.contains(originHost) && githubDestinations.contains(destinationHost)
    }

    /// `~/Library/Application Support/barshelf/widgets` — where the app
    /// loads user-installed widgets from.
    public static var defaultWidgetsDirectory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("barshelf", isDirectory: true)
            .appendingPathComponent("widgets", isDirectory: true)
    }

    // MARK: Session (rich result: source + staging + failures)

    /// Full fetch result. Callers that need failure details / explicit
    /// staging cleanup use this instead of the plain candidate list.
    public struct Session {
        public let source: WidgetInstallSource
        /// Temporary extraction root — call `cleanup()` when done.
        public let stagingRoot: URL
        public let discovery: WidgetDiscovery.Result
        /// For a plugin install: commands its actions name that are not
        /// declared, so those buttons will be blocked (advisory).
        public var blockedPluginCommands: [String] = []

        public init(source: WidgetInstallSource, stagingRoot: URL, discovery: WidgetDiscovery.Result,
                    blockedPluginCommands: [String] = []) {
            self.source = source
            self.stagingRoot = stagingRoot
            self.discovery = discovery
            self.blockedPluginCommands = blockedPluginCommands
        }

        public var candidates: [InstallCandidate] {
            discovery.candidates.map(InstallCandidate.init)
        }

        public var failures: [WidgetDiscovery.Failure] {
            discovery.failures
        }

        public func cleanup() {
            try? FileManager.default.removeItem(at: stagingRoot)
        }
    }

    /// Fetches, extracts and discovers every installable widget behind
    /// `input` (R05 URL contract: GitHub repo / .zip / .mbw / deep link;
    /// plus local archive paths for CLI use).
    public static func fetchSession(input: String) async throws -> Session {
        if let directory = localDirectorySource(for: input) {
            return try fetchSession(directory: directory)
        }
        if let local = localArchiveSource(for: input) {
            return try await fetchSession(source: local)
        }
        if let plugin = XbarPluginInstall.localPluginFile(for: input) {
            return try fetchSession(pluginFile: plugin)
        }
        return try await fetchSession(source: WidgetInstallSource.parse(input))
    }

    /// An xbar/SwiftBar plugin file: scaffolded into a widget folder in a
    /// staging root, then discovered like any other install.
    /// - Parameter origin: where a downloaded plugin came from
    ///   (`WidgetInstallSource.pluginOrigin`).
    public static func fetchSession(pluginFile: URL, origin: String? = nil) throws -> Session {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-install-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let scaffold = try XbarPluginInstall.scaffold(pluginFile: pluginFile, into: staging, origin: origin)
            var discovery = try WidgetDiscovery.discover(under: staging, subdirectory: nil)
            for index in discovery.candidates.indices { discovery.candidates[index].isWrappedPlugin = true }
            let source = WidgetInstallSource(
                kind: .archive,
                downloadCandidates: [pluginFile.standardizedFileURL],
                subdirectory: nil,
                displayName: pluginFile.standardizedFileURL.path
            )
            return Session(source: source, stagingRoot: staging, discovery: discovery,
                           blockedPluginCommands: scaffold.undeclaredCommands)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    /// A plugin script downloaded from `source`: staged under its own name,
    /// then handled as a local plugin file. The file must start with `#!`, so
    /// a sign-in or error page served in its place is not taken for one.
    static func fetchSession(pluginData data: Data, fileName: String, source: WidgetInstallSource) throws -> Session {
        guard data.starts(with: Data("#!".utf8)) else { throw XbarPluginInstall.InstallError.notScript(fileName) }
        let download = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-plugin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: download, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: download) }
        let file = download.appendingPathComponent(fileName)
        try data.write(to: file)
        let staged = try fetchSession(pluginFile: file, origin: source.pluginOrigin)
        return Session(source: source, stagingRoot: staged.stagingRoot, discovery: staged.discovery,
                       blockedPluginCommands: staged.blockedPluginCommands)
    }

    /// Installs from a local widget directory (e.g. `barshelf install ./my-widget`).
    /// The directory is copied into a temp staging root — never discovered in
    /// place — so `Session.cleanup()` and permission-preserving copy behave
    /// exactly like the archive path and never touch the user's source.
    public static func fetchSession(directory: URL) throws -> Session {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-install-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let copy = staging.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
            try FileManager.default.copyItem(at: directory, to: copy)
            let discovery = try WidgetDiscovery.discover(under: staging, subdirectory: nil)
            let source = WidgetInstallSource(
                kind: .archive,
                downloadCandidates: [directory.standardizedFileURL],
                subdirectory: nil,
                displayName: directory.standardizedFileURL.path
            )
            return Session(source: source, stagingRoot: staging, discovery: discovery)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    /// Resolves `input` to an existing local *directory* (bare path or
    /// `file://`), or nil. Archive files fall through to `localArchiveSource`.
    static func localDirectorySource(for input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let url: URL
        if trimmed.lowercased().hasPrefix("file://") {
            guard let parsed = URL(string: trimmed), parsed.isFileURL else { return nil }
            url = parsed
        } else if !trimmed.contains("://") {
            url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        } else {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return url.standardizedFileURL
    }

    /// Tries each source candidate end-to-end (download → extract →
    /// discover). HTTP 404 and a missing discovery subdirectory both fall
    /// through to the next candidate — this is what resolves the GitHub
    /// branch-name/subpath ambiguity (`/tree/feat/x` may be branch `feat`
    /// with path `x`, or branch `feat/x`).
    public static func fetchSession(
        source: WidgetInstallSource
    ) async throws -> Session {
        if case let .plugin(fileName) = source.kind {
            guard let address = source.downloadCandidates.first else { throw HeadlessInstallError.noDownloadCandidates }
            let data = try await download(from: address, limitBytes: XbarPluginInstall.maxPluginBytes)
            return try fetchSession(pluginData: data, fileName: fileName, source: source)
        }
        var lastError: Error = HeadlessInstallError.noDownloadCandidates
        for candidate in source.candidates {
            // Subdirectory install: fetch just that folder via the GitHub
            // contents API (raw files) so a small widget in a large repo does
            // not pull the whole-repo archive (which can exceed the size cap).
            // Any failure falls through to the full-archive path below.
            if candidate.subdirectory != nil {
                do {
                    if let session = try await fetchSubdirectorySession(source: source, candidate: candidate) {
                        return session
                    }
                } catch {
                    FileHandle.standardError.write(Data("subdir-fetch failed: \(error)\n".utf8))
                }
            }

            let archive: Data
            do {
                archive = try await download(from: candidate.url)
            } catch HeadlessInstallError.httpStatus(404, let failedURL) {
                lastError = HeadlessInstallError.httpStatus(404, failedURL)
                continue
            }

            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "barshelf-install-\(UUID().uuidString)", isDirectory: true
                )
            do {
                try SafeZipExtractor.extract(zipData: archive, to: staging)
                let discovery = try WidgetDiscovery.discover(
                    under: staging, subdirectory: candidate.subdirectory
                )
                return Session(source: source, stagingRoot: staging, discovery: discovery)
            } catch let error as WidgetDiscovery.DiscoveryError {
                guard case .subdirectoryNotFound = error else {
                    try? FileManager.default.removeItem(at: staging)
                    throw error
                }
                try? FileManager.default.removeItem(at: staging)
                lastError = error
                continue
            } catch {
                try? FileManager.default.removeItem(at: staging)
                throw error
            }
        }
        throw lastError
    }

    // MARK: Subdirectory fetch (GitHub contents API)

    /// Per-fetch caps so a hostile or huge subdirectory can't blow past the
    /// download limits file-by-file.
    static let maxSubdirFiles = 64
    static let maxSubdirDepth = 6

    /// Downloads only `candidate.subdirectory` from a GitHub repo (parsed from
    /// the codeload URL) via the contents API, staging it so
    /// `WidgetDiscovery` finds the widget exactly as it would in an extracted
    /// archive. Returns nil when the candidate is not a GitHub codeload URL.
    private static func fetchSubdirectorySession(
        source: WidgetInstallSource,
        candidate: WidgetInstallSource.Candidate
    ) async throws -> Session? {
        guard let subdir = candidate.subdirectory,
              candidate.url.host == "codeload.github.com" else { return nil }
        // /{owner}/{repo}/zip/refs/heads/{branch…}
        let parts = candidate.url.path.split(separator: "/").map(String.init)
        guard parts.count >= 6, parts[2] == "zip", parts[3] == "refs", parts[4] == "heads"
        else { return nil }
        let owner = parts[0], repo = parts[1]
        let branch = parts[5...].joined(separator: "/")

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            // Stage the subdirectory's contents flat at the staging root so
            // `WidgetDiscovery` finds widget.json directly — no `{repo}-{branch}`
            // wrapper to unwrap and no subdirectory to descend.
            var fileCount = 0
            try await downloadContents(
                owner: owner, repo: repo, path: subdir, ref: branch,
                into: staging, depth: 0, fileCount: &fileCount
            )
            let discovery = try WidgetDiscovery.discover(under: staging, subdirectory: nil)
            return Session(source: source, stagingRoot: staging, discovery: discovery)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private struct ContentsEntry: Decodable {
        let name: String
        let type: String
        let downloadURL: URL?
        enum CodingKeys: String, CodingKey {
            case name, type
            case downloadURL = "download_url"
        }
    }

    /// Recursively writes a GitHub directory's files into `dest`. Bounded by
    /// `maxSubdirFiles`/`maxSubdirDepth` and the per-file download cap.
    static func downloadContents(
        owner: String, repo: String, path: String, ref: String,
        into dest: URL, depth: Int, fileCount: inout Int,
        fetch: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) },
        downloadFile: (URL) async throws -> Data = { try await download(from: $0) }
    ) async throws {
        guard depth <= maxSubdirDepth else {
            throw HeadlessInstallError.noWidgetsFound(details: ["subdirectory nesting too deep"])
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(owner)/\(repo)/contents/\(path)"
        components.queryItems = [URLQueryItem(name: "ref", value: ref)]
        guard let apiURL = components.url else { return }

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 30
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("barshelf", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        guard let http = response as? HTTPURLResponse else { throw HeadlessInstallError.notHTTP(apiURL) }
        guard http.statusCode == 200 else { throw HeadlessInstallError.httpStatus(http.statusCode, apiURL) }
        let entries = try JSONDecoder().decode([ContentsEntry].self, from: data)

        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        for entry in entries {
            if entry.type == "dir" {
                try await downloadContents(
                    owner: owner, repo: repo, path: "\(path)/\(entry.name)", ref: ref,
                    into: dest.appendingPathComponent(entry.name, isDirectory: true),
                    depth: depth + 1, fileCount: &fileCount,
                    fetch: fetch, downloadFile: downloadFile
                )
            } else if entry.type == "file", let downloadURL = entry.downloadURL {
                fileCount += 1
                guard fileCount <= maxSubdirFiles else {
                    throw HeadlessInstallError.noWidgetsFound(details: ["subdirectory has too many files"])
                }
                let bytes = try await downloadFile(downloadURL)
                try SafeZipExtractor.writeWidgetFile(bytes, to: dest.appendingPathComponent(entry.name))
            }
        }
    }

    // MARK: Contract API

    /// R06 계약 1: fetches every install candidate behind `url`. Manifest
    /// decode failures are skipped (use `fetchSession` for failure details);
    /// an empty archive throws `.noWidgetsFound`. The extraction staging the
    /// candidates point into lives in the temp directory until the OS (or an
    /// explicit `Session.cleanup()`) removes it.
    public static func fetchCandidates(
        from url: URL
    ) async throws -> [InstallCandidate] {
        let session = try await fetchSession(input: url.absoluteString)
        guard !session.discovery.candidates.isEmpty else {
            session.cleanup()
            throw HeadlessInstallError.noWidgetsFound(
                details: session.failures.map { "\($0.relativePath): \($0.reason)" }
            )
        }
        return session.candidates
    }

    /// Stages a complete candidate beside the live install, then swaps it in.
    /// Copy/validation failures therefore leave the previous widget intact.
    @discardableResult
    /// `hostVersion` is the BarShelf that will run the widget; one that needs
    /// a newer BarShelf is refused (`needsNewerHost`). Every install path goes
    /// through here, so none can skip the check. nil (a development build, or
    /// no app to ask) installs anything.
    ///
    /// `expecting` is what a person approved replacing. When given, the copy
    /// on disk is checked against it under the same lock as the swap, so an
    /// install that landed in between (the CLI, another window) is never
    /// replaced without being shown (`changedSinceConfirmation`). The check
    /// compares folder, version, link and the folder's file identity. Every
    /// install puts a new folder in place, so another build under the same
    /// version number is caught too, while a widget writing caches into its
    /// own folder is not mistaken for one.
    public static func install(
        _ candidate: InstallCandidate, into widgetsDir: URL, hostVersion: String?,
        expecting: Expectation = .anything
    ) throws -> URL {
        if let reason = candidate.manifest.incompatibility(hostVersion: hostVersion) {
            throw HeadlessInstallError.needsNewerHost(reason)
        }
        try XbarPluginInstall.verify(candidate.manifest, in: candidate.sourceDirectory)
        // The swap and its ledger record happen under the refresher's lock,
        // so the app's launch refresh never sees the new files without
        // their record.
        return try BundledWidgetRefresher.withLedgerLock(for: widgetsDir) {
            if case let .installed(approved) = expecting,
               shownCopy(of: candidate.manifest.id, in: widgetsDir) != approved {
                throw HeadlessInstallError.changedSinceConfirmation(candidate.manifest.id)
            }
            if !candidate.isWrappedPlugin, let installed = installedPackages(in: widgetsDir)[candidate.manifest.id] {
                try XbarPluginInstall.checkReplacement(of: installed.directory, with: candidate.manifest)
            }
            let installed = try installDirectory(
                from: candidate.sourceDirectory,
                to: installDestination(for: candidate.manifest.id, in: widgetsDir)
            )
            BundledWidgetRefresher.recordInstallHoldingLock(of: installed, in: widgetsDir)
            return installed
        }
    }

    /// Where an install of `id` may write, or why it may not.
    ///
    /// An update replaces the copy BarShelf runs, wherever it lives: first-run
    /// seeding names starters by folder (`today`), not by id. Writing `<id>/`
    /// beside it would leave two copies of one package, and removing the one
    /// shown would bring the other back. Refused, with the existing tree left
    /// exactly as it is:
    /// - an id that is not a plain widget id (`../x` must not leave the folder);
    /// - an installed copy that is a symbolic link — replacing it would
    ///   replace the link, and following it would write outside the folder;
    /// - a new install whose `<id>` path is already taken by something that is
    ///   not this widget (a file, a link, a broken or foreign package).
    public static func installDestination(for id: String, in widgetsDir: URL) throws -> URL {
        guard WidgetDiscovery.isValidWidgetID(id) else {
            throw HeadlessInstallError.invalidWidgetID(id)
        }
        if let installed = installedPackages(in: widgetsDir)[id] {
            guard !installed.isSymbolicLink else {
                throw HeadlessInstallError.symbolicLinkInstall(installed.directory.path)
            }
            return installed.directory
        }
        let destination = widgetsDir.appendingPathComponent(id, isDirectory: true)
        // lstat, not fileExists: a dangling link occupies the name too.
        if (try? FileManager.default.attributesOfItem(atPath: destination.path)) != nil {
            throw HeadlessInstallError.destinationOccupied(destination.path)
        }
        return destination
    }

    /// The install transaction itself: copy `source` to a hidden sibling of
    /// `destination`, check it carries a `widget.json`, then rename it over
    /// the live directory. A failure at any point removes the staging copy
    /// and restores the backup, so the previous widget survives intact.
    ///
    /// The bundled-widget refresher reuses this to update an install whose
    /// directory is not named after the widget id (first-run seeding copied
    /// starters under their *folder* name), so the destination is passed in
    /// whole rather than derived from the manifest.
    @discardableResult
    public static func installDirectory(from source: URL, to destination: URL) throws -> URL {
        let fm = FileManager.default
        let widgetsDir = destination.deletingLastPathComponent()
        try fm.createDirectory(at: widgetsDir, withIntermediateDirectories: true)

        let name = destination.lastPathComponent
        let transactionID = UUID().uuidString
        let staging = widgetsDir.appendingPathComponent(
            ".install-\(name)-\(transactionID)", isDirectory: true
        )
        let backupName = ".backup-\(name)-\(transactionID)"
        let backup = widgetsDir.appendingPathComponent(backupName, isDirectory: true)

        do {
            try fm.copyItem(at: source, to: staging)
            guard fm.fileExists(
                atPath: staging.appendingPathComponent("widget.json").path
            ) else {
                throw HeadlessInstallError.noWidgetsFound(details: ["staged widget has no widget.json"])
            }

            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(
                    destination,
                    withItemAt: staging,
                    backupItemName: backupName,
                    options: []
                )
                try? fm.removeItem(at: backup)
            } else {
                try fm.moveItem(at: staging, to: destination)
            }
        } catch {
            try? fm.removeItem(at: staging)
            if !fm.fileExists(atPath: destination.path), fm.fileExists(atPath: backup.path) {
                try? fm.moveItem(at: backup, to: destination)
            }
            throw error
        }
        return destination
    }

    /// Installed means a valid manifest with this id — not a folder name.
    public static func isInstalled(id: String, in widgetsDir: URL) -> Bool {
        installedPackages(in: widgetsDir)[id] != nil
    }

    /// What an install may replace.
    public enum Expectation: Equatable, Sendable {
        /// Whatever is installed (scripts, the CLI after its own prompt).
        case anything
        /// Exactly this copy, or nothing when nil: what a confirmation showed.
        case installed(ShownCopy?)
    }

    /// An installed copy as a confirmation showed it: the package and the
    /// file identity (device and inode) of its folder. An install swaps in a
    /// new folder, so a reinstall under the same version no longer matches.
    /// Files a running widget writes inside the folder don't change it.
    public struct ShownCopy: Equatable, Sendable {
        public let package: InstalledPackage
        let folder: FolderIdentity?

        public init(_ package: InstalledPackage) {
            self.package = package
            folder = FolderIdentity(of: package.directory)
        }
    }

    struct FolderIdentity: Equatable, Sendable {
        let device: UInt64
        let inode: UInt64

        /// Follows a link, the way BarShelf loads the package.
        init?(of url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            device = UInt64(bitPattern: Int64(info.st_dev))
            inode = UInt64(info.st_ino)
        }
    }

    /// The copy of `id` BarShelf loads, as a confirmation shows it; nil when
    /// none is installed. Take it before asking, and pass it as
    /// `.installed(_:)`.
    public static func shownCopy(of id: String, in widgetsDir: URL) -> ShownCopy? {
        installedPackages(in: widgetsDir)[id].map(ShownCopy.init)
    }

    /// The copy of a package BarShelf loads.
    public struct InstalledPackage: Equatable, Sendable {
        public let directory: URL
        public let version: String?
        /// Read for identity (BarShelf loads through links too), but never
        /// replaced by an install: see `installDestination`.
        public let isSymbolicLink: Bool
    }

    /// What installing a package over the current copy amounts to, for the
    /// confirmation wording and its default button.
    public enum Replacement: Equatable, Sendable {
        /// Nothing with this id is installed.
        case install
        /// Replaces the installed copy with the same or a newer version, or
        /// one whose order can't be told (a version missing on either side).
        case update
        /// The installed copy is strictly newer than the incoming package.
        case downgrade

        public init(installed: InstalledPackage?, incomingVersion: String?) {
            guard let installed else {
                self = .install
                return
            }
            self = SemanticVersionOrder.isNewer(installed.version, than: incomingVersion)
                ? .downgrade : .update
        }
    }

    /// The installed package for each manifest id, from one scan of
    /// `widgetsDir`'s immediate children — not a recursive walk.
    ///
    /// Chosen the way BarShelf loads widgets: entries in name order, links
    /// followed, the first whose `widget.json` decodes as that id wins,
    /// whatever the entry is called (`today` holds `dev.barshelf.today`).
    /// Never chosen:
    /// - hidden entries (install staging and backups);
    /// - `<id>--<label>` entries, folders or links, which are extra instances
    ///   of a package, not the package;
    /// - entries whose manifest is missing or invalid.
    /// A link that is the package is reported as one (`isSymbolicLink`), so
    /// the Gallery shows it installed while installs refuse to write to it.
    public static func installedPackages(
        in widgetsDir: URL, isCancelled: () -> Bool = { false }
    ) -> [String: InstalledPackage] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: widgetsDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }
        var found: [String: InstalledPackage] = [:]
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if isCancelled() { break }
            guard let data = try? Data(contentsOf: child.appendingPathComponent(WidgetDiscovery.manifestFileName)),
                  let manifest = try? Manifest.decode(from: data),
                  WidgetDiscovery.isValidWidgetID(manifest.id),
                  found[manifest.id] == nil
            else { continue }
            let name = child.lastPathComponent
            let aliasPrefix = manifest.id + "--"
            if name.hasPrefix(aliasPrefix), name.count > aliasPrefix.count { continue }
            let isLink = (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
            // Foundation may rewrite /private/var as /var while enumerating.
            // Keep the caller's URL spelling stable across first install and
            // update, while the resource checks above use the same object.
            let directory = widgetsDir.appendingPathComponent(child.lastPathComponent, isDirectory: true)
            found[manifest.id] = InstalledPackage(
                directory: directory, version: WidgetDiscovery.displayVersion(in: data), isSymbolicLink: isLink
            )
        }
        return found
    }

    // MARK: Download

    /// Tries each download candidate in order; HTTP 404 falls through to the
    /// next one (GitHub main → master fallback).
    public static func download(source: WidgetInstallSource) async throws -> Data {
        var lastError: Error = HeadlessInstallError.noDownloadCandidates
        for url in source.downloadCandidates {
            do {
                return try await download(from: url)
            } catch HeadlessInstallError.httpStatus(404, let failedURL) {
                lastError = HeadlessInstallError.httpStatus(404, failedURL)
                continue
            }
        }
        throw lastError
    }

    public static func download(from url: URL, limitBytes: Int = maxDownloadBytes) async throws -> Data {
        if url.isFileURL {
            return try readLocalArchive(at: url)
        }
        guard url.scheme?.lowercased() == "https" else {
            throw HeadlessInstallError.notHTTP(url)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let redirectGuard = InstallRedirectGuard(origin: url)
        let (bytes, response) = try await URLSession.shared.bytes(
            for: request, delegate: redirectGuard
        )
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else {
            throw HeadlessInstallError.notHTTP(url)
        }
        guard response.url?.scheme?.lowercased() == "https" else {
            throw HeadlessInstallError.notHTTP(response.url ?? url)
        }
        guard http.statusCode == 200 else {
            throw HeadlessInstallError.httpStatus(http.statusCode, url)
        }
        let expected = response.expectedContentLength
        if expected > Int64(limitBytes) {
            throw HeadlessInstallError.downloadTooLarge(limitBytes: limitBytes)
        }

        var data = Data()
        data.reserveCapacity(expected > 0 ? Int(expected) : 1 << 20)
        for try await byte in bytes {
            data.append(byte)
            if data.count > limitBytes {
                throw HeadlessInstallError.downloadTooLarge(
                    limitBytes: limitBytes
                )
            }
        }
        return data
    }

    // MARK: Local archives (barshelf install ./widget.mbw)

    /// Recognizes `file://…` URLs and existing local `.zip`/`.mbw` paths.
    /// Deep links still go through `WidgetInstallSource.parse`, which rejects
    /// the `file` scheme — local
    /// archives are only reachable from direct CLI/API input.
    static func localArchiveSource(for input: String) -> WidgetInstallSource? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let url: URL
        if trimmed.lowercased().hasPrefix("file://") {
            guard let parsed = URL(string: trimmed), parsed.isFileURL else {
                return nil
            }
            url = parsed
        } else if !trimmed.contains("://") {
            url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        } else {
            return nil
        }

        let ext = url.pathExtension.lowercased()
        guard ext == "zip" || ext == "mbw" else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        return WidgetInstallSource(
            kind: .archive,
            downloadCandidates: [url.standardizedFileURL],
            subdirectory: nil,
            displayName: url.standardizedFileURL.path
        )
    }

    private static func readLocalArchive(at url: URL) throws -> Data {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes?[.size] as? Int, size > maxDownloadBytes {
            throw HeadlessInstallError.downloadTooLarge(limitBytes: maxDownloadBytes)
        }
        return try Data(contentsOf: url)
    }
}

public enum HeadlessInstallError: Error, LocalizedError, Equatable {
    case noDownloadCandidates
    case notHTTP(URL)
    case httpStatus(Int, URL)
    case downloadTooLarge(limitBytes: Int)
    case noWidgetsFound(details: [String])
    case needsNewerHost(String)
    case invalidWidgetID(String)
    /// The installed copy is a symbolic link; BarShelf does not update
    /// through links.
    case symbolicLinkInstall(String)
    /// The `<id>` folder exists but does not hold this widget.
    case destinationOccupied(String)
    /// The installed copy of this id changed after the install was
    /// confirmed; nothing was replaced.
    case changedSinceConfirmation(String)

    public var errorDescription: String? {
        switch self {
        case let .needsNewerHost(reason):
            return reason
        case let .invalidWidgetID(id):
            return "\"\(id)\" is not a valid widget id; nothing was installed"
        case let .symbolicLinkInstall(path):
            return "\(path) is a symbolic link, which BarShelf does not update automatically. Update the folder it points to, or replace the link with the widget's folder; nothing was changed"
        case let .destinationOccupied(path):
            return "\(path) already exists but does not hold this widget. Move or remove it, then install again; nothing was changed"
        case let .changedSinceConfirmation(id):
            return "\(id) was changed by another install while this one was being confirmed; nothing was changed. Install again to see the version that is there now"
        case .noDownloadCandidates:
            return "no download URL could be derived from the input"
        case let .notHTTP(url):
            return "unexpected non-HTTP response from \(url.absoluteString)"
        case let .httpStatus(code, url):
            return "download failed (HTTP \(code)): \(url.absoluteString)"
        case let .downloadTooLarge(limit):
            return "download exceeds the \(limit / (1024 * 1024)) MB limit"
        case let .noWidgetsFound(details):
            var message = "no widget.json found in the archive"
            if !details.isEmpty {
                message += "\n" + details.joined(separator: "\n")
            }
            return message
        }
    }
}
