import Foundation

/// `<xbar.var>type(NAME=default): description [options]</xbar.var>`: the
/// values a plugin asks the person for. They become the widget's settings,
/// and reach the plugin as environment variables, as in xbar.
extension XbarPlugin {
    /// More than any plugin in xbar's catalog declares.
    static let maxVariables = 40

    /// A longer line is not a variable; the longest in the catalog is 300.
    static let maxVariableLineBytes = 1000

    /// The settings a plugin's text declares, in order. A variable BarShelf
    /// cannot pass on (`isUsableVariable`) or cannot read is left out.
    ///
    /// Read line by line with plain searches, in time that grows with the
    /// text: a downloaded script is read before anyone has allowed it.
    public static func variables(script: String) -> [Manifest.Setting] {
        var settings: [Manifest.Setting] = []
        var seen: Set<String> = []
        for line in script.prefix(64 * 1024).split(whereSeparator: \.isNewline) where line.utf8.count <= maxVariableLineBytes {
            for declaration in declarations(in: line) {
                guard settings.count < maxVariables else { return settings }
                guard let parts = parse(declaration), isUsableVariable(parts.name), seen.insert(parts.name).inserted else { continue }
                settings.append(setting(kind: parts.kind, name: parts.name, fallback: parts.fallback, text: parts.text))
            }
        }
        return settings
    }

    /// What stands between each `<xbar.var>` and `</xbar.var>` of a line.
    private static func declarations(in line: Substring) -> [Substring] {
        var found: [Substring] = []
        for family in ["xbar", "bitbar", "swiftbar"] {
            var rest = line
            while let open = rest.range(of: "<\(family).var>"),
                  let close = rest[open.upperBound...].range(of: "</\(family).var>") {
                found.append(rest[open.upperBound..<close.lowerBound])
                rest = rest[close.upperBound...]
            }
        }
        return found
    }

    /// `type(NAME=default): description`. A quoted default ends at the quote
    /// before the closing parenthesis, so it may hold one itself.
    private static func parse(_ declaration: Substring) -> (kind: String, name: String, fallback: String?, text: String)? {
        guard let open = declaration.firstIndex(of: "(") else { return nil }
        let kind = trimmed(declaration[..<open])
        guard ["string", "number", "boolean", "select"].contains(kind) else { return nil }
        var rest = declaration[declaration.index(after: open)...].drop(while: \.isWhitespace)
        let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        rest = rest.dropFirst(name.count).drop(while: \.isWhitespace)
        var fallback: String?
        if rest.first == "=" {
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            if let quoted = quotedDefault(rest) {
                (fallback, rest) = quoted
            } else {
                guard let close = rest.firstIndex(of: ")") else { return nil }
                fallback = unquoted(trimmed(rest[..<close]))
                rest = rest[close...]
            }
        }
        guard !name.isEmpty, rest.first == ")" else { return nil }
        rest = rest.dropFirst().drop(while: \.isWhitespace)
        if rest.first == ":" { rest = rest.dropFirst() }
        return (kind, name, fallback, trimmed(rest))
    }

    /// The text of a default in quotes and the rest from its `)`, or nil when
    /// it does not start with a quote or is never closed.
    private static func quotedDefault(_ text: Substring) -> (String?, Substring)? {
        guard let quote = text.first, quote == "\"" || quote == "'" else { return nil }
        let start = text.index(after: text.startIndex)
        var search = text[start...]
        while let end = search.firstIndex(of: quote) {
            search = search[search.index(after: end)...]
            let after = search.prefix(while: \.isWhitespace).endIndex
            if after < text.endIndex, text[after] == ")" { return (String(text[start..<end]), text[after...]) }
        }
        return nil
    }

    private static func trimmed(_ text: some StringProtocol) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// Someone else's text as one short line: no control characters, nothing
    /// that turns the writing direction, cut at `limit`.
    static func plainText(_ text: String, limit: Int) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(limit * 8) {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: out.append(" ")
            default:
                switch scalar.value {
                case 0x200E, 0x200F, 0x061C, 0x202A...0x202E, 0x2066...0x2069: break
                default: out.append(scalar)
                }
            }
        }
        let line = String(out).trimmingCharacters(in: .whitespaces)
        return line.count > limit ? line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    private static func setting(kind: String, name: String, fallback: String?, text: String) -> Manifest.Setting {
        var description = text
        var options: [String] = []
        if kind == "select", text.hasSuffix("]"), let open = text.lastIndex(of: "[") {
            options = text[text.index(after: open)...].dropLast().split(separator: ",").map { unquoted(trimmed($0)) }
                .filter { !$0.isEmpty }
            description = String(text[..<open])
        }
        description = plainText(description, limit: 200)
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
        case "number" where !isPIN(name):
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

    /// Whether a variable holds a credential, by the words of its name
    /// (`VAR_GITHUB_TOKEN`, `API_KEY2`, `USERTOKEN`, `WEBHOOK_URL`). One
    /// that says something about a credential (`KEY_FILE`, `TOKEN_NAME`,
    /// `KEYCHAIN_SERVICE`) does not hold it. When in doubt it is one: the
    /// cost is a value typed once more, not one left in a settings file.
    static func isSecret(_ name: String) -> Bool {
        let words = words(of: name)
        let last = words.last ?? ""
        let about: Set<String> = [
            "FILE", "PATH", "DIR", "SERVICE", "NAME", "ACCOUNT", "USER", "TYPE", "METHOD", "HOST", "PORT", "ID",
            "LENGTH", "COUNT", "LIMIT", "TIMEOUT", "ENABLED", "TOP", "EMAIL", "BIN",
        ]
        if about.contains(last) { return false }
        if words.contains(where: { $0.hasPrefix("WEBHOOK") }) { return true }
        if last == "URL" { return false }
        if last == "KEY", words.count > 1, ["SORT", "HOT", "PRIMARY"].contains(words[words.count - 2]) { return false }
        let whole: Set<String> = [
            "KEY", "KEYS", "PASSWD", "PASSCODE", "PWD", "PW", "PIN", "PAT", "COOKIE", "COOKIES", "SESSION", "AUTH", "OAUTH",
            "BEARER", "JWT", "CREDENTIAL", "CREDENTIALS", "CREDS",
        ]
        let endings = ["TOKEN", "PASSWORD", "PASSPHRASE", "SECRET", "APIKEY", "ACCESSKEY", "PRIVATEKEY", "SECRETKEY", "AUTHKEY"]
        return words.contains { word in
            whole.contains(word) || (word.hasSuffix("PASS") && !["BYPASS", "COMPASS", "LASTPASS"].contains(word))
                || endings.contains { word.hasSuffix($0) || word.hasSuffix($0 + "S") }
        }
    }

    /// A number that is typed to get in, not one to count with.
    private static func isPIN(_ name: String) -> Bool {
        isSecret(name) && words(of: name).contains { $0 == "PIN" || $0.hasPrefix("PASS") }
    }

    /// `githubPat2` → `GITHUB`, `PAT`.
    private static func words(of name: String) -> [String] {
        var spaced = ""
        for character in name {
            if character.isUppercase, spaced.last?.isLowercase == true { spaced.append("_") }
            spaced.append(character)
        }
        var words = spaced.uppercased().split(separator: "_").map { word -> String in
            var word = String(word)
            while word.last?.isNumber == true { word.removeLast() }
            return word
        }
        words.removeAll(where: \.isEmpty)
        return words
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
