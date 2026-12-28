import Foundation

/// `<xbar.var>type(NAME=default): description [options]</xbar.var>`: the
/// values a plugin asks the person for. They become the widget's settings,
/// and reach the plugin as environment variables, as in xbar.
extension XbarPlugin {
    /// More than any plugin in xbar's catalog declares.
    static let maxVariables = 40

    /// The settings a plugin's text declares, in order. A variable BarShelf
    /// cannot pass on (`isUsableVariable`) or cannot read is left out.
    public static func variables(script: String) -> [Manifest.Setting] {
        let tag = #/<(?:xbar|bitbar|swiftbar)\.var>(.*?)</(?:xbar|bitbar|swiftbar)\.var>/#
        let body = #/^\s*(string|number|boolean|select)\(\s*(\w+)\s*(?:=\s*(.*?))?\s*\)\s*:?\s*(.*?)\s*$/#
        var settings: [Manifest.Setting] = []
        var seen: Set<String> = []
        for match in script.prefix(64 * 1024).matches(of: tag) {
            guard settings.count < maxVariables, let parts = match.1.wholeMatch(of: body) else { continue }
            let name = String(parts.2)
            guard isUsableVariable(name), seen.insert(name).inserted else { continue }
            settings.append(setting(
                kind: String(parts.1), name: name,
                fallback: parts.3.map { unquoted(String($0)) }, text: String(parts.4)))
        }
        return settings
    }

    private static func setting(kind: String, name: String, fallback: String?, text: String) -> Manifest.Setting {
        var description = text
        var options: [String] = []
        if kind == "select", let list = text.firstMatch(of: #/\[([^\[\]]*)\]\s*$/#) {
            options = list.1.split(separator: ",").map { unquoted($0.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.isEmpty }
            description = String(text[..<list.range.lowerBound])
        }
        description = description.trimmingCharacters(in: .whitespaces)
        if description.hasSuffix(".") { description.removeLast() }

        // A short description reads as a label; a long one goes under it.
        let fits = !description.isEmpty && description.count <= 40
        var setting = Manifest.Setting(key: name)
        setting.title = fits ? description : readableName(name)
        setting.hint = fits || description.isEmpty ? nil : description
        // `$HOME/…` is for a shell to read; the plugin's own fallback does.
        let value = fallback.flatMap { $0.contains("$") ? nil : $0 }
        switch kind {
        case "boolean":
            setting.type = "boolean"
            setting.defaultValue = .bool(value?.lowercased() == "true")
        case "number":
            setting.type = "number"
            setting.defaultValue = value.flatMap(Double.init).flatMap { $0.isFinite ? .number($0) : nil }
        case "select" where !options.isEmpty:
            setting.type = "enum"
            setting.options = options
            setting.defaultValue = .string(value ?? options[0])
        case _ where isSecret(name):
            // No default: a placeholder such as "password" is not a secret.
            setting.type = Manifest.Setting.secretType
        default:
            setting.type = "string"
            setting.defaultValue = value.map(JSONValue.string)
        }
        return setting
    }

    /// Whether a variable holds a credential, by the last word of its name
    /// (`VAR_GITHUB_TOKEN`, `API_KEY`, `USERTOKEN`; not `KEYFILE`).
    static func isSecret(_ name: String) -> Bool {
        let last = name.uppercased().split(separator: "_").last.map(String.init) ?? ""
        return ["KEY", "PASS", "PASSWD", "PAT", "COOKIE", "SESSION"].contains(last)
            || ["TOKEN", "PASSWORD", "SECRET", "APIKEY"].contains { last.hasSuffix($0) }
    }

    /// `VAR_HOME_STATION` → `Home station`.
    static func readableName(_ name: String) -> String {
        var words = name.split(separator: "_").map(String.init)
        if words.count > 1, words[0].uppercased() == "VAR" { words.removeFirst() }
        let text = words.joined(separator: " ").lowercased()
        return text.isEmpty ? name : text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Whether a plugin's variable may be set: a plain name that is not one
    /// the system, the shell or BarShelf gives every command.
    static func isUsableVariable(_ name: String) -> Bool {
        guard name.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]{0,63}/#) != nil else { return false }
        let upper = name.uppercased()
        let reserved: Set<String> = [
            "PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "PWD", "IFS", "ENV", "BASH_ENV", "LANG",
            "XBARDARKMODE", "OS_APPEARANCE",
        ]
        return !reserved.contains(upper)
            && !["LC_", "DYLD_", "LD_", "BARSHELF"].contains { upper.hasPrefix($0) }
    }

    private static func unquoted(_ text: String) -> String {
        for quote in ["\"", "'"] where text.count >= 2 && text.hasPrefix(quote) && text.hasSuffix(quote) {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    /// The environment a plugin's settings make. `values` is the widget's
    /// settings (defaults under what the person saved); a secret comes from
    /// `secret`, never from `values`. One with no value is not set.
    public static func environment(
        settings: [Manifest.Setting], values: [String: JSONValue], secret: (String) -> String?
    ) -> [String: String] {
        var out: [String: String] = [:]
        for setting in settings {
            guard let name = setting.key, isUsableVariable(name) else { continue }
            let text: String?
            if setting.type == Manifest.Setting.secretType {
                text = secret(name).flatMap { $0.isEmpty ? nil : $0 }
            } else {
                switch values[name] {
                case let .string(value)?: text = value
                case let .bool(value)?: text = value ? "true" : "false"
                case let .number(value)?: text = numberText(value)
                default: text = nil
                }
            }
            // A NUL ends the value early wherever it is read.
            if let text, !text.contains("\0") { out[name] = text }
        }
        return out
    }

    private static func numberText(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}
