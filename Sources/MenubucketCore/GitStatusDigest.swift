import Foundation

/// The workflow `git` source's value, from the output of
/// `git status --porcelain=v2 --branch`, `git log -1 --format=%h%x1f%s%x1f%ct`
/// and `git remote get-url origin`. Pure, so the parsing is testable without
/// a repository.
public enum GitStatusDigest {
    /// `{ status: "ok", folder, path, branch, detached, oid, upstream, ahead,
    /// behind, changed, hasCommit, commitHash, commitSubject, commitMs,
    /// remoteURL, remoteHost, github }`. Strings are `""` when absent, so a
    /// workflow tests them with `eq(x, '')`.
    public static func value(directory: String, status: String, log: String?, remote: String?) -> JSONValue {
        let lines = status.split(whereSeparator: \.isNewline).map(String.init)
        func header(_ name: String) -> String? {
            let prefix = "# branch.\(name) "
            return lines.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        let head = header("head") ?? ""
        let detached = head == "(detached)"
        let fullOID = header("oid") ?? ""
        let oid = fullOID == "(initial)" ? "" : String(fullOID.prefix(7))
        var ahead = 0, behind = 0
        if let ab = header("ab") {
            for part in ab.split(separator: " ") {
                if part.hasPrefix("+") { ahead = Int(part.dropFirst()) ?? 0 }
                if part.hasPrefix("-") { behind = Int(part.dropFirst()) ?? 0 }
            }
        }
        let changed = lines.filter { !$0.hasPrefix("# ") }.count
        let commit = log.flatMap(parseCommit)
        let web = remote.flatMap(webRemote)
        return .object([
            "status": .string("ok"),
            "folder": .string(folderName(directory)),
            "path": .string(directory),
            "branch": .string(detached ? "" : head),
            "detached": .bool(detached),
            "oid": .string(oid),
            "upstream": .string(header("upstream") ?? ""),
            "ahead": .number(Double(ahead)),
            "behind": .number(Double(behind)),
            "changed": .number(Double(changed)),
            "hasCommit": .bool(commit != nil),
            "commitHash": .string(commit?.hash ?? ""),
            "commitSubject": .string(commit?.subject ?? ""),
            "commitMs": commit.map { .number($0.ms) } ?? .null,
            "remoteURL": .string(web?.url ?? ""),
            "remoteHost": .string(web?.host ?? ""),
            "github": .bool(web?.host.lowercased() == "github.com"),
        ])
    }

    /// The last path component, without a trailing slash.
    public static func folderName(_ path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        return (trimmed as NSString).lastPathComponent
    }

    static func parseCommit(_ output: String) -> (hash: String, subject: String, ms: Double)? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3, !fields[0].isEmpty, !fields[1].isEmpty,
              let seconds = Double(fields[2]), seconds.isFinite else { return nil }
        return (fields[0], fields[1], seconds * 1000)
    }

    /// The browser address of an `origin` remote, without credentials;
    /// nil for a local path or anything that isn't http(s), ssh or scp-style.
    public static func webRemote(_ remote: String) -> (url: String, host: String)? {
        var trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(".git") { trimmed.removeLast(4) }
        guard !trimmed.isEmpty else { return nil }
        // git@host:owner/repo
        if !trimmed.contains("://"), let at = trimmed.firstIndex(of: "@"),
           !trimmed[..<at].contains("/"),
           let colon = trimmed[at...].firstIndex(of: ":") {
            let host = String(trimmed[trimmed.index(after: at)..<colon])
            var path = String(trimmed[trimmed.index(after: colon)...])
            while path.hasPrefix("/") { path.removeFirst() }
            guard !host.isEmpty, !host.contains("/"), !path.isEmpty else { return nil }
            return ("https://\(host)/\(path)", host)
        }
        guard var components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
            return nil
        }
        switch components.scheme?.lowercased() {
        case "ssh":
            let path = components.path.hasPrefix("/") ? String(components.path.dropFirst()) : components.path
            guard !path.isEmpty else { return nil }
            return ("https://\(host)/\(path)", host)
        case "https", "http":
            components.user = nil
            components.password = nil
            var url = components.string ?? trimmed
            if url.hasSuffix("/") { url.removeLast() }
            return (url, host)
        default:
            return nil
        }
    }
}

/// Why the `git` source could not read the folder. Its `message` is what an
/// optional source reports in `errors.<id>.message`.
public struct GitSourceError: Error, LocalizedError, Equatable, Sendable {
    public enum Reason: String, Sendable {
        /// Apple's Command Line Tools (which carry Git) aren't installed.
        case toolsMissing = "git-tools-missing"
        /// The folder was moved or deleted.
        case folderMissing = "git-folder-missing"
        case notRepository = "git-not-repository"
        /// `git status` failed for another reason.
        case failed = "git-failed"
    }

    public var reason: Reason
    public var code: Int32?
    /// git's first line of stderr, for `failed`.
    public var stderr: String

    public init(reason: Reason, code: Int32? = nil, stderr: String = "") {
        self.reason = reason
        self.code = code
        self.stderr = stderr
    }

    public var message: String { reason.rawValue }
    public var errorDescription: String? { message }

    /// What a failed `git status` means, from its stderr.
    public static func classify(stderr: String, code: Int32?) -> GitSourceError {
        let text = stderr.lowercased()
        // /usr/bin/git is a shim: without the Command Line Tools it prints
        // "xcode-select: note: No developer tools were found…" (or "invalid
        // active developer path") instead of running Git.
        if text.contains("xcode-select") || text.contains("developer tools")
            || text.contains("active developer path") || text.contains("commandlinetools") {
            return .init(reason: .toolsMissing, code: code, stderr: stderr)
        }
        if text.contains("cannot change to") || text.contains("no such file or directory") {
            return .init(reason: .folderMissing, code: code, stderr: stderr)
        }
        if text.contains("not a git repository") {
            return .init(reason: .notRepository, code: code, stderr: stderr)
        }
        return .init(reason: .failed, code: code, stderr: stderr)
    }
}
