import Foundation

/// What an `optional` workflow source failed with, as data the view can
/// branch on (`errors.<id>`), instead of a refresh error that replaces the
/// whole card with the host's raw message.
///
/// Only failures of the data itself are caught: being offline, a timeout, an
/// HTTP status, a command that isn't installed or exited non-zero, a missing
/// file, unreadable JSON. Anything about permissions — a command, path or
/// host the manifest does not allow — still fails the refresh, so a widget
/// can never quietly route around what the user approved.
public struct WorkflowSourceFailure: Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// No network: not connected, DNS failed, connection lost.
        case offline
        case timeout
        /// HTTP 429, or a CLI saying it was rate limited.
        case rateLimited
        /// HTTP 401/403, or a CLI asking to sign in.
        case auth
        /// HTTP 404, a file that isn't there, a command that isn't installed.
        case notFound
        /// The host answered but refused or failed (other HTTP status,
        /// connection refused).
        case unreachable
        /// A command exited non-zero for another reason.
        case exit
        /// The output was not what the source expected (bad JSON, too large).
        case invalid
    }

    public var kind: Kind
    /// HTTP status or process exit code, when there is one.
    public var code: Int?
    /// The command that was missing, for `notFound` from exec.
    public var command: String?
    /// One short line from the error (first line of stderr, clipped), for a
    /// tooltip or "Details". Not meant to be the card's headline. Raw on
    /// purpose: workflows match on it (an AppleScript `-1743`), so it is
    /// never reworded.
    public var message: String
    /// How long the source was allowed, for a host timeout (`kind: timeout`
    /// from a command the host stopped), in milliseconds.
    public var timeoutMs: Int?
    /// The same failure in words a person can read, in the app's language,
    /// when the host has them ("Took longer than 20 seconds."). Display
    /// only; `message` stays the raw text.
    public var detail: String?

    public init(kind: Kind, code: Int? = nil, command: String? = nil, message: String,
                timeoutMs: Int? = nil, detail: String? = nil) {
        self.kind = kind
        self.code = code
        self.command = command
        self.message = message
        self.timeoutMs = timeoutMs
        self.detail = detail
    }

    /// `{ "kind": …, "code": …, "command": …, "message": …, "timeoutMs": …,
    /// "detail": … }` for `errors.<id>`.
    public var value: JSONValue {
        var object: [String: JSONValue] = [
            "kind": .string(kind.rawValue),
            "message": .string(message),
        ]
        if let code { object["code"] = .number(Double(code)) }
        if let command { object["command"] = .string(command) }
        if let timeoutMs { object["timeoutMs"] = .number(Double(timeoutMs)) }
        if let detail { object["detail"] = .string(detail) }
        return .object(object)
    }

    static let messageLimit = 160

    /// The failure an optional source reports, or nil when the error must
    /// still fail the refresh (permissions, a malformed source, cancellation).
    public static func classify(_ error: Error) -> WorkflowSourceFailure? {
        if error is CancellationError { return nil }
        if let exec = error as? ExecService.ExecError {
            switch exec {
            case let .binaryNotFound(command, _):
                return .init(kind: .notFound, command: (command as NSString).lastPathComponent,
                             message: exec.errorDescription ?? "not found")
            case let .timeout(ms):
                return .init(kind: .timeout, message: exec.errorDescription ?? "timed out", timeoutMs: ms)
            case .outputTooLarge:
                return .init(kind: .invalid, message: exec.errorDescription ?? "output too large")
            case let .nonZeroExit(code, stderr):
                return .init(kind: kind(forOutput: stderr) ?? .exit, code: Int(code), message: clip(stderr))
            case .emptyCommand, .launchFailed:
                return nil
            }
        }
        if let http = error as? HttpSource.HttpSourceError {
            switch http {
            case let .httpStatus(code):
                return .init(kind: kind(forHTTPStatus: code), code: code,
                             message: http.errorDescription ?? "HTTP \(code)")
            case .invalidJSON, .responseTooLarge, .notHTTP:
                return .init(kind: .invalid, message: clip(http.errorDescription ?? "invalid response"))
            case .missingURL, .notHTTPS, .invalidURL:
                return nil
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .timedOut:
                return .init(kind: .timeout, message: url.localizedDescription)
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff:
                return .init(kind: .offline, message: url.localizedDescription)
            case .cannotConnectToHost, .secureConnectionFailed, .badServerResponse:
                return .init(kind: .unreachable, message: url.localizedDescription)
            default:
                return nil
            }
        }
        if let file = error as? FileSource.FileSourceError {
            switch file {
            case .notADirectory, .notARegularFile:
                return .init(kind: .notFound, message: file.errorDescription ?? "not found")
            case let .posix(_, code) where code == ENOENT || code == ENOTDIR:
                return .init(kind: .notFound, message: file.errorDescription ?? "not found")
            case .tooLarge:
                return .init(kind: .invalid, message: file.errorDescription ?? "too large")
            default:
                return nil
            }
        }
        if let access = error as? PersonalDataAccessError {
            // macOS's answer, like an AppleScript -1743: data the widget can
            // act on (ask again, open Privacy settings), not a manifest breach.
            return .init(kind: access.reason == .unavailable ? .unreachable : .auth, message: access.message)
        }
        if let git = error as? GitSourceError {
            // The message names the reason so a view can switch on it; git's
            // own words go in `detail` when they are all there is.
            let kind: Kind = switch git.reason {
            case .toolsMissing, .folderMissing: .notFound
            case .notRepository: .invalid
            case .failed: .exit
            }
            return .init(kind: kind, code: git.code.map(Int.init),
                         command: git.reason == .toolsMissing ? "git" : nil,
                         message: git.message,
                         detail: git.reason == .failed && !git.stderr.isEmpty ? clip(git.stderr) : nil)
        }
        if error is DecodingError {
            return .init(kind: .invalid, message: "output is not valid JSON")
        }
        // JSONSerialization's own "not JSON" error (exec output, fs.json).
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSPropertyListReadCorruptError {
            return .init(kind: .invalid, message: "output is not valid JSON")
        }
        return nil
    }

    public static func kind(forHTTPStatus code: Int) -> Kind {
        switch code {
        case 401, 403: return .auth
        case 404, 410: return .notFound
        case 429: return .rateLimited
        default: return .unreachable
        }
    }

    /// Reads a CLI's stderr for the failures people can act on. Order
    /// matters: an auth helper that can't reach the network says both.
    public static func kind(forOutput text: String) -> Kind? {
        let lower = text.lowercased()
        if offlineMarkers.contains(where: lower.contains) { return .offline }
        if authMarkers.contains(where: lower.contains) { return .auth }
        if lower.contains("rate limit") || lower.contains("too many requests") { return .rateLimited }
        if lower.contains("timed out") || lower.contains("timeout") { return .timeout }
        if lower.contains("connection refused") || lower.contains("unable to connect to the server")
            || lower.contains("cannot connect") { return .unreachable }
        return nil
    }

    static let offlineMarkers = [
        "could not resolve host", "could not resolve hostname", "no such host",
        "network is unreachable", "not connected to the internet", "temporary failure in name resolution",
        "nodename nor servname",
        // gh hides the resolver's words behind its own.
        "error connecting to", "check your internet connection",
    ]

    static let authMarkers = [
        "auth login", "not logged in", "not logged into", "login required", "please log in",
        "please login", "unauthorized", "authentication required", "authentication failed",
        "nocredentials", "unable to locate credentials", "getting credentials", "token has expired",
        "expired token", "sso session", "permission denied (publickey",
    ]

    /// First non-empty line, clipped. A Go program's log lines (klog:
    /// `E1207 03:08:25.014244   90502 memcache.go:381] …`, which kubectl
    /// prints before its own `error: …`) are passed over for the first line
    /// that is not one; when every line is, the first loses its prefix.
    static func clip(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let line = lines.first { klogPrefix(of: $0) == nil }
            ?? lines.first.map { $0.dropFirst(klogPrefix(of: $0)?.count ?? 0).trimmingCharacters(in: .whitespaces) }
            ?? ""
        return line.count > messageLimit ? String(line.prefix(messageLimit - 1)) + "…" : line
    }

    /// The klog header a line starts with (`I0102 15:04:05.000000   123 file.go:45] `), if any.
    static func klogPrefix(of line: String) -> Substring? {
        guard let match = klogHeader.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range, in: line) else { return nil }
        return line[range]
    }

    private static let klogHeader = try! NSRegularExpression(
        pattern: #"^[IWEF]\d{4} \d{2}:\d{2}:\d{2}\.\d+ +\d+ \S+:\d+\] *"#
    )
}
