import Foundation

/// URL-install v1 — input parsing/normalization.
///
/// Supported inputs:
/// 1. GitHub repo URL: `https://github.com/{user}/{repo}` or
///    `https://github.com/{user}/{repo}/tree/{branch}[/{subdir}]`
/// 2. Direct archive URL: `https://…/*.zip` or `*.mbw`
/// 3. xbar/SwiftBar plugin file on GitHub: its page
///    (`https://github.com/{user}/{repo}/blob/{ref}/…/battery.5m.sh`) or its
///    raw address (`raw.githubusercontent.com`, `gist.githubusercontent.com`)
/// 4. Deep link: `barshelf://install?url=<percent-encoded-url>`
///
/// GitHub repo URLs resolve to codeload archive URLs
/// (`https://codeload.github.com/{user}/{repo}/zip/refs/heads/{branch}`);
/// when no branch is given the candidates are `main` then `master`.
public struct WidgetInstallSource: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case gitHubRepo(owner: String, repo: String, branch: String?)
        case archive
        /// One plugin script, wrapped into a widget after the download.
        case plugin(fileName: String)
    }

    /// One (archive URL, discovery subdirectory) attempt. GitHub `/tree/a/b/c`
    /// is ambiguous — the branch may be `a`, `a/b`, or `a/b/c` — so each split
    /// becomes its own candidate, tried in order.
    public struct Candidate: Equatable, Sendable {
        public var url: URL
        public var subdirectory: String?

        public init(url: URL, subdirectory: String? = nil) {
            self.url = url
            self.subdirectory = subdirectory
        }
    }

    public var kind: Kind
    /// Attempts in order: first success wins; HTTP 404 (and, for GitHub tree
    /// URLs, a missing subdirectory) falls through to the next candidate.
    public var candidates: [Candidate]
    /// Human-readable description of the source (for logs/dialogs).
    public var displayName: String

    /// Convenience views (first-candidate semantics).
    public var downloadCandidates: [URL] { candidates.map(\.url) }
    public var subdirectory: String? { candidates.first?.subdirectory }

    public init(
        kind: Kind,
        candidates: [Candidate],
        displayName: String
    ) {
        self.kind = kind
        self.candidates = candidates
        self.displayName = displayName
    }

    public init(
        kind: Kind,
        downloadCandidates: [URL],
        subdirectory: String? = nil,
        displayName: String
    ) {
        self.init(
            kind: kind,
            candidates: downloadCandidates.map {
                Candidate(url: $0, subdirectory: subdirectory)
            },
            displayName: displayName
        )
    }

    /// Which file on GitHub a plugin is, whatever branch or address form was
    /// pasted: `owner/repo/path`, or `gist:user/id/name`. The widget's id is
    /// built on it, and the person sees it when asked. Nil for other kinds.
    ///
    /// An address of one commit keeps it (`owner/repo@1a2b3c/path`): GitHub also serves a
    /// fork's commits under the original repository, so such a file need not
    /// be its owner's.
    public var pluginOrigin: String? {
        guard case .plugin = kind, let url = downloadCandidates.first, let host = url.host?.lowercased() else { return nil }
        var parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 4 else { return nil }
        let owner = parts[0].lowercased(), repo = parts[1].lowercased()
        if host == "gist.githubusercontent.com" { 
            let commit = parts.count > 4 ? "@\(parts[3])" : ""
            return "gist:\(owner)/\(repo)\(commit)/\(parts[parts.count - 1])"
        }
        parts.removeFirst(host == "raw.githubusercontent.com" ? 2 : 3)
        // GitHub's own Raw button writes a branch as `refs/heads/main`.
        if parts.count > 3, parts[0] == "refs", ["heads", "tags"].contains(parts[1]) { parts.removeFirst(2) }
        guard let ref = parts.first else { return nil }
        let commit = ref.count >= 4 && ref.allSatisfy(\.isHexDigit) || ref.contains { "~^:@".contains($0) } ? "@\(ref)" : ""
        return ([owner, repo + commit] + parts.dropFirst()).joined(separator: "/")
    }

    // MARK: - Parsing

    private static let maxDeepLinkDepth = 1
    private static let archiveExtensions: Set<String> = ["zip", "mbw"]
    private static let gitHubHosts: Set<String> = ["github.com", "www.github.com"]
    private static let gitHubFileHosts: Set<String> = ["raw.githubusercontent.com", "gist.githubusercontent.com"]
    /// Script kinds the public xbar and SwiftBar catalogs use. Other files
    /// on GitHub (a README, an image) are not offered as plugins.
    private static let pluginExtensions: Set<String> = [
        "sh", "bash", "zsh", "py", "rb", "js", "mjs", "ts", "php", "pl", "swift", "lua", "go",
    ]
    private static let deepLinkSchemes: Set<String> = ["barshelf"]

    public static func parse(_ input: String) throws -> WidgetInstallSource {
        try parse(input, deepLinkDepth: 0)
    }

    private static func parse(_ input: String, deepLinkDepth: Int) throws -> WidgetInstallSource {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WidgetInstallSourceError.emptyInput
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased()
        else {
            throw WidgetInstallSourceError.notAURL(trimmed)
        }

        if deepLinkSchemes.contains(scheme) {
            guard deepLinkDepth < Self.maxDeepLinkDepth else {
                throw WidgetInstallSourceError.nestedDeepLink(trimmed)
            }
            return try parseDeepLink(components, deepLinkDepth: deepLinkDepth)
        }

        guard scheme == "https" else {
            throw WidgetInstallSourceError.unsupportedScheme(scheme)
        }
        guard let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url else {
            throw WidgetInstallSourceError.notAURL(trimmed)
        }

        // Archive check first: covers GitHub release assets (…/releases/
        // download/v1/widget.zip) as well as arbitrary hosts.
        let ext = (url.path as NSString).pathExtension.lowercased()
        if archiveExtensions.contains(ext) {
            var download = components
            // A GitHub /owner/repo/blob/ref/file page serves HTML. Use its
            // raw download route, keeping the encoded ref, path and query.
            var path = components.percentEncodedPath.split(separator: "/", maxSplits: 4)
            if gitHubHosts.contains(host), path.count == 5, path[2] == "blob" {
                path[2] = "raw"
                download.host = "github.com"
                download.percentEncodedPath = "/" + path.joined(separator: "/")
            }
            return WidgetInstallSource(
                kind: .archive,
                downloadCandidates: [download.url ?? url],
                displayName: url.lastPathComponent
            )
        }

        if pluginExtensions.contains(ext), let plugin = pluginSource(components, host: host, url: url) {
            return plugin
        }

        if gitHubHosts.contains(host) {
            return try parseGitHubRepo(url: url)
        }

        throw WidgetInstallSourceError.unsupportedURL(trimmed)
    }

    /// A plugin script on GitHub, or nil for any other address. Only GitHub's
    /// file hosts: a script link on an arbitrary site stays unsupported.
    private static func pluginSource(_ components: URLComponents, host: String, url: URL) -> WidgetInstallSource? {
        let fileName = url.lastPathComponent
        guard isSafePluginName(fileName) else { return nil }
        // `x/../y` would show one place and download another.
        let steps = components.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? ".." }
        guard steps.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains("/") }) else { return nil }
        var download = components
        if gitHubHosts.contains(host) {
            var path = components.percentEncodedPath.split(separator: "/", maxSplits: 4)
            guard path.count == 5, path[2] == "blob" || path[2] == "raw" else { return nil }
            path[2] = "raw"
            download.host = "github.com"
            download.percentEncodedPath = "/" + path.joined(separator: "/")
        } else if !gitHubFileHosts.contains(host) {
            return nil
        }
        // A link to a line of the file (`#L10`) is still the file.
        download.fragment = nil
        guard let address = download.url else { return nil }
        return WidgetInstallSource(kind: .plugin(fileName: fileName), downloadCandidates: [address], displayName: fileName)
    }

    /// The name becomes a file and a command (`./name`), so it stays plain.
    static func isSafePluginName(_ name: String) -> Bool {
        guard let first = name.first, first != ".", first != "-", name.count <= 120 else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || "-_.+ ".contains($0) }
    }

    /// `barshelf://install?url=<percent-encoded-url>`
    private static func parseDeepLink(
        _ components: URLComponents, deepLinkDepth: Int
    ) throws -> WidgetInstallSource {
        let action = components.host?.lowercased()
            ?? components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard action == "install" else {
            throw WidgetInstallSourceError.unsupportedDeepLinkAction(action)
        }
        // URLComponents.queryItems already percent-decodes the value.
        guard let inner = components.queryItems?
            .first(where: { $0.name == "url" })?.value,
            !inner.isEmpty
        else {
            throw WidgetInstallSourceError.deepLinkMissingURL
        }
        return try parse(inner, deepLinkDepth: deepLinkDepth + 1)
    }

    /// `https://github.com/{user}/{repo}[.git][/tree/{branch}[/{subdir…}]]`
    private static func parseGitHubRepo(url: URL) throws -> WidgetInstallSource {
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else {
            throw WidgetInstallSourceError.malformedGitHubURL(url.absoluteString)
        }

        let owner = parts[0]
        var repo = parts[1]
        if repo.lowercased().hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard isValidGitHubName(owner), isValidGitHubName(repo) else {
            throw WidgetInstallSourceError.malformedGitHubURL(url.absoluteString)
        }

        var treePath: [String] = []
        if parts.count > 2 {
            guard parts[2] == "tree", parts.count >= 4 else {
                throw WidgetInstallSourceError.malformedGitHubURL(url.absoluteString)
            }
            treePath = Array(parts[3...])
        }

        func codeloadURL(branch: String) throws -> URL {
            var codeload = URLComponents()
            codeload.scheme = "https"
            codeload.host = "codeload.github.com"
            codeload.path = "/\(owner)/\(repo)/zip/refs/heads/\(branch)"
            guard let result = codeload.url else {
                throw WidgetInstallSourceError.malformedGitHubURL(url.absoluteString)
            }
            return result
        }

        // `/tree/a/b/c`: the branch/path boundary is unknowable from the URL
        // alone (branch names may contain slashes). Try every split,
        // shortest branch first.
        let candidates: [Candidate]
        if treePath.isEmpty {
            candidates = try ["main", "master"].map {
                Candidate(url: try codeloadURL(branch: $0))
            }
        } else {
            candidates = try (1...treePath.count).map { splitIndex in
                let branch = treePath[..<splitIndex].joined(separator: "/")
                let subdir = treePath[splitIndex...].joined(separator: "/")
                return Candidate(
                    url: try codeloadURL(branch: branch),
                    subdirectory: subdir.isEmpty ? nil : subdir
                )
            }
        }

        let branchDisplay = treePath.isEmpty ? nil : treePath.joined(separator: "/")
        return WidgetInstallSource(
            kind: .gitHubRepo(owner: owner, repo: repo, branch: branchDisplay),
            candidates: candidates,
            displayName: "\(owner)/\(repo)" + (branchDisplay.map { "@\($0)" } ?? "")
        )
    }

    private static func isValidGitHubName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 100, name != ".", name != ".." else {
            return false
        }
        return name.allSatisfy { char in
            char.isLetter || char.isNumber || char == "-" || char == "_" || char == "."
        }
    }
}

public enum WidgetInstallSourceError: Error, Equatable, LocalizedError {
    case emptyInput
    case notAURL(String)
    case unsupportedScheme(String)
    case unsupportedURL(String)
    case malformedGitHubURL(String)
    case unsupportedDeepLinkAction(String)
    case deepLinkMissingURL
    case nestedDeepLink(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "no URL given"
        case let .notAURL(input):
            return "not a valid URL: \(input)"
        case let .unsupportedScheme(scheme):
            return "unsupported URL scheme \"\(scheme)\" (expected https, or barshelf://install)"
        case let .unsupportedURL(input):
            return "unsupported URL: \(input) (expected a GitHub repo URL, a .zip/.mbw archive URL, or an xbar/SwiftBar plugin file on GitHub)"
        case let .malformedGitHubURL(input):
            return "malformed GitHub URL: \(input) (expected https://github.com/{user}/{repo}[/tree/{branch}[/{subdir}]])"
        case let .unsupportedDeepLinkAction(action):
            return "unsupported barshelf:// action \"\(action)\" (expected barshelf://install?url=...)"
        case .deepLinkMissingURL:
            return "barshelf://install requires a url query parameter"
        case let .nestedDeepLink(input):
            return "barshelf:// deep links cannot nest: \(input)"
        }
    }
}
