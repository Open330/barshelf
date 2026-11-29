import Foundation

extension UINode {
    /// Whether the tree already shows `reading` as a big number of its own:
    /// a visible `text` node set at `minimumSize` or larger whose digits are
    /// the reading's, give or take more decimals ("₩1,335" and "₩1,335.52",
    /// "3°" and "3°"). A menu bar card leaves out its own big reading when the
    /// widget's view repeats it, so the same number is not shown twice.
    ///
    /// Only readings with a digit in them are compared; a word ("Locked",
    /// "Off") is left to the card.
    public func showsReading(_ reading: String, minimumSize: Double) -> Bool {
        guard let wanted = Self.readingDigits(reading) else { return false }
        return containsText(minimumSize: minimumSize) { text in
            guard let shown = Self.readingDigits(text) else { return false }
            return shown == wanted || shown.hasPrefix(wanted + ".")
        }
    }

    private func containsText(minimumSize: Double, where matches: (String) -> Bool) -> Bool {
        if hidden == true { return false }
        if type == KnownType.text.rawValue, let text, (size ?? 0) >= minimumSize, matches(text) {
            return true
        }
        for node in (children ?? []) + (items ?? []) {
            if node.containsText(minimumSize: minimumSize, where: matches) { return true }
        }
        return child?.node.containsText(minimumSize: minimumSize, where: matches) ?? false
    }

    /// The digits of a reading with its time and decimal separators, and
    /// nothing else: "₩1,335.52" → "1335.52", "21:46" → "21:46". Nil when
    /// there is no digit. A comma counts as a decimal separator only when
    /// it is not grouping thousands (followed by exactly three digits).
    public static func readingDigits(_ text: String) -> String? {
        let chars = Array(text)
        var out = ""
        for (index, char) in chars.enumerated() {
            if char.isASCII, char.isNumber {
                out.append(char)
            } else if char == ":" || char == "." {
                if !out.isEmpty { out.append(char) }
            } else if char == ",", !out.isEmpty {
                let rest = chars[(index + 1)...].prefix { $0.isASCII && $0.isNumber }
                if rest.count != 3 { out.append(".") }
            } else if !out.isEmpty, char != " " {
                // The first word after the number ends it ("23 µg/m³").
                if char.isLetter || char == "%" || char == "°" { break }
            }
        }
        while let last = out.last, last == "." || last == ":" { out.removeLast() }
        return out.contains(where: \.isNumber) ? out : nil
    }
}
