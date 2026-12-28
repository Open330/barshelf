import Foundation

/// An error as the text BarShelf stores and shows behind Details.
///
/// Errors cross process and cache boundaries as text, and `ErrorExplainer`
/// reads that text to say what happened. macOS writes its own messages in the
/// user's language, so on their own they can be recognised only in English:
/// the domain and code go with them. `String(describing:)` has both, but also
/// the error's `userInfo`, where a failed request keeps its whole address —
/// API keys in the query included — and this text is saved to disk.
public enum ErrorText {
    private static let systemDomains: Set<String> = [
        NSURLErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain,
    ]

    public static func message(for error: Error) -> String {
        if let description = (error as? LocalizedError)?.errorDescription { return description }
        let system = error as NSError
        guard systemDomains.contains(system.domain), !(error is DecodingError), !(error is EncodingError) else {
            return String(describing: error)
        }
        var text = system.localizedDescription
        // "Unexpected character '<' around line 1": where a reply stops
        // being JSON, which the localized sentence leaves out.
        if system.domain == NSCocoaErrorDomain, system.code == NSPropertyListReadCorruptError,
           let detail = system.userInfo[NSDebugDescriptionErrorKey] as? String, detail != text {
            text += " \(detail)"
        }
        // Only the host of the address that failed.
        let host = (system.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host.map { "\($0), " } ?? ""
        return "\(text) (\(host)\(system.domain) \(system.code))"
    }

    /// The message without what the command itself printed, for a log or a
    /// file: a widget with sensitive output may print it in an error too.
    public static func withoutOutput(for error: Error) -> String {
        if case let ExecService.ExecError.nonZeroExit(code, _) = error {
            return message(for: ExecService.ExecError.nonZeroExit(code: code, stderr: ""))
        }
        return message(for: error)
    }

    /// `https://api.example.com` for an address: enough to say what was
    /// contacted, without a path or query that can hold a key.
    public static func origin(of address: String) -> String {
        guard let url = URLComponents(string: address), let host = url.host, !host.isEmpty else {
            return "an address that can’t be read"
        }
        return "\(url.scheme.map { "\($0)://" } ?? "")\(host)\(url.port.map { ":\($0)" } ?? "")"
    }

    /// The address without its query, fragment and sign-in, for the audit log.
    public static func withoutQuery(_ address: String) -> String {
        guard var url = URLComponents(string: address), url.host?.isEmpty == false else { return origin(of: address) }
        url.query = nil
        url.fragment = nil
        url.user = nil
        url.password = nil
        return url.string ?? origin(of: address)
    }
}
