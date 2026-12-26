import Foundation

/// Resolves a registry entry's free-text `requires` string (e.g. "aas CLI",
/// "Deno runtime") to a PATH-availability status for the gallery's
/// "requires" badge.
///
/// Design constraints (W1-GALLERY):
/// - **Display-only.** This never blocks or changes an install; it only tells
///   the gallery whether the underlying CLI/runtime looks present.
/// - **Cheap + cached.** Lookups are pure `FileManager` stats over the PATH
///   directories (no `Process`, no shell), and every binary result is memoized
///   so repeated SwiftUI `body` renders cost nothing after the first probe.
///   Callers should still resolve statuses off the main thread on first load
///   (see `GalleryModel`), but the underlying work is a handful of `stat(2)`s.
public final class RequirementChecker: @unchecked Sendable {
    public static let shared = RequirementChecker()

    /// Whether the requirement's binary was found on PATH.
    ///
    /// `.unknown` covers requirements we cannot map to a candidate binary
    /// (empty string, or noise-only text) — the gallery then shows the neutral
    /// "requires X" badge without a present/missing verdict.
    public enum Status: Equatable, Sendable {
        case satisfied
        case missing
        case unknown
    }

    /// PATH directories searched, mirroring `ExecService`'s discovery order so
    /// the badge matches what a widget's exec command would actually resolve.
    private static var defaultSearchDirectories: [String] {
        var directories: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            directories.append(
                contentsOf: envPath.split(separator: ":").map(String.init)
            )
        }
        directories.append(contentsOf: ExecService.fallbackPathDirectories)
        return directories.filter { !$0.isEmpty }
    }

    /// Words that describe *what kind* of dependency it is rather than the
    /// binary name; dropped when extracting candidate binaries.
    private static let noiseTokens: Set<String> = [
        "cli", "runtime", "tool", "command", "binary", "app", "the", "a",
    ]

    /// Tools whose command is not the word a requirement calls them by
    /// ("Homebrew" is `brew`), or which widgets also run from places that are
    /// not on PATH. Without these the gallery called an installed tool
    /// missing. Keyed by the lowercased requirement word; the paths are the
    /// ones the bundled widgets and the script runtime look in.
    struct KnownTool {
        var commands: [String]
        /// Absolute or `~/` paths; a `*` component stands for any folder.
        var paths: [String] = []
        /// False for a tool whose widget runs it only from `paths`: found
        /// elsewhere on PATH, it would show as installed and not work.
        var searchesPath = true
    }

    static let knownTools: [String: KnownTool] = [
        "homebrew": KnownTool(
            commands: ["brew"], paths: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"], searchesPath: false
        ),
        "bitwarden": KnownTool(commands: ["bw"], paths: [
            "~/.nvm/versions/node/*/bin/bw", "~/.volta/bin/bw", "~/.npm-global/bin/bw",
            "~/.local/bin/bw", "~/Library/pnpm/bw", "~/.bun/bin/bw",
        ]),
        "tailscale": KnownTool(commands: ["tailscale"], paths: [
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
            "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale", "/usr/bin/tailscale",
        ], searchesPath: false),
        "docker": KnownTool(commands: ["docker"], paths: [
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            "/Applications/OrbStack.app/Contents/MacOS/xbin/docker",
            "~/.docker/bin/docker", "~/.orbstack/bin/docker", "~/.rd/bin/docker",
        ]),
        "kubectl": KnownTool(commands: ["kubectl"], paths: [
            "/Applications/Docker.app/Contents/Resources/bin/kubectl",
            "~/.orbstack/bin/kubectl", "~/.rd/bin/kubectl",
        ]),
        "deno": KnownTool(
            commands: ["deno"],
            paths: DenoRuntime.discoverChain.filter { $0.hasPrefix("/") || $0.hasPrefix("~/") }
        ),
    ]

    private let lock = NSLock()
    private let searchDirectories: @Sendable () -> [String]
    /// Turns a known tool's path into the file to look for. Tests point it
    /// at a folder of their own.
    private let locate: @Sendable (String) -> String
    /// binary name (lowercased) → found on PATH.
    private var cache: [String: Bool] = [:]
    /// Prevents a probe that began before invalidation from restoring an old
    /// result after a user explicitly asks the gallery to recheck.
    private var cacheGeneration = 0

    /// `searchDirectories` is injectable for deterministic callers and tests.
    /// The default deliberately resolves PATH when a probe runs, rather than
    /// once at app launch, so an explicit gallery recheck sees a newly
    /// installed command.
    public convenience init() {
        self.init(searchDirectories: { RequirementChecker.defaultSearchDirectories })
    }

    public init(
        searchDirectories: @escaping @Sendable () -> [String],
        locate: @escaping @Sendable (String) -> String = { ($0 as NSString).expandingTildeInPath }
    ) {
        self.searchDirectories = searchDirectories
        self.locate = locate
    }

    /// Extracts candidate binary names from a free-text requirement.
    ///
    /// Heuristic: take the requirement's leading token(s) before any noise
    /// word ("CLI", "runtime", …), and offer both the verbatim and lowercased
    /// spellings (e.g. "Deno runtime" → ["Deno", "deno"], "aas CLI" → ["aas"]).
    /// Returns `[]` when nothing usable remains.
    public static func candidateBinaries(from requires: String) -> [String] {
        candidateGroups(from: requires).flatMap { $0 }
    }

    /// `A + B` means both dependencies are required, while candidates within
    /// one group are spelling variants for the same executable.
    static func candidateGroups(from requires: String) -> [[String]] {
        let groups = requires.components(
            separatedBy: CharacterSet(charactersIn: "+&,;")
        )
        return groups.compactMap { rawGroup in
            let candidates = candidatesForSingleRequirement(rawGroup)
            return candidates.isEmpty ? nil : candidates
        }
    }

    private static func candidatesForSingleRequirement(_ requires: String) -> [String] {
        let cleaned = requires
            .replacingOccurrences(
                of: "\\([^)]*\\)", with: " ", options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        var names: [String] = []
        for token in cleaned.split(whereSeparator: { $0 == " " || $0 == "/" }) {
            let word = token.trimmingCharacters(
                in: CharacterSet.alphanumerics.inverted
            )
            if word.isEmpty { continue }
            if noiseTokens.contains(word.lowercased()) {
                // A noise word ends the binary name (e.g. "aas CLI" → "aas").
                if !names.isEmpty { break }
                continue
            }
            names.append(word)
            // The first meaningful token is almost always the binary; stop so
            // trailing descriptive prose ("with a configured vault") is ignored.
            break
        }

        var candidates: [String] = []
        for name in names {
            let lower = name.lowercased()
            if !candidates.contains(name) { candidates.append(name) }
            if !candidates.contains(lower) { candidates.append(lower) }
        }
        return candidates
    }

    /// PATH status for a `requires` string. Cached per binary name.
    public func status(forRequires requires: String) -> Status {
        let groups = Self.candidateGroups(from: requires)
        guard !groups.isEmpty else { return .unknown }
        return groups.allSatisfy { group in
            group.contains(where: isAvailable)
        } ? .satisfied : .missing
    }

    /// Whether `name` resolves to an executable on PATH, or where a known
    /// tool of that name is installed (`knownTools`). Bare names only —
    /// paths/slashes are treated as their own candidate. Result is memoized.
    public func isAvailable(_ name: String) -> Bool {
        let key = name.lowercased()
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        let generation = cacheGeneration
        lock.unlock()

        let known = Self.knownTools[key]
        let directories = known?.searchesPath == false ? [] : searchDirectories()
        let found = (known?.commands ?? [name]).contains { Self.resolveOnPath($0, directories: directories) }
            || (known?.paths ?? []).contains { Self.isExecutable(pattern: locate($0)) }

        lock.lock()
        if cacheGeneration == generation {
            cache[key] = found
        }
        lock.unlock()
        return found
    }

    /// Drops all memoized results (e.g. after the user installs a CLI and
    /// re-opens the gallery).
    public func invalidateCache() {
        lock.lock()
        cache.removeAll()
        cacheGeneration &+= 1
        lock.unlock()
    }

    private static func resolveOnPath(_ name: String, directories: [String]) -> Bool {
        let fm = FileManager.default
        for directory in directories {
            let path = (directory as NSString).appendingPathComponent(name)
            if isExecutableFile(path, fm) { return true }
        }
        return false
    }

    private static func isExecutable(pattern: String) -> Bool {
        let fm = FileManager.default
        guard let star = pattern.range(of: "/*/") else { return isExecutableFile(pattern, fm) }
        let parent = String(pattern[..<star.lowerBound])
        let rest = String(pattern[star.upperBound...])
        return ((try? fm.contentsOfDirectory(atPath: parent)) ?? []).contains {
            isExecutableFile("\(parent)/\($0)/\(rest)", fm)
        }
    }

    private static func isExecutableFile(_ path: String, _ fm: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue && fm.isExecutableFile(atPath: path)
    }
}
