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

extension UINode {
    /// The tree as drawn in the card a menu bar item opens (`true`) or
    /// everywhere else (`false`): nodes whose `menuBarCard` says `only` or
    /// `hide` are dropped where they do not belong. The root is always kept
    /// (its own tag is ignored): a card with no tree at all would read as
    /// never loaded and refresh forever.
    public func forMenuBarCard(_ inMenuBarCard: Bool) -> UINode {
        guard usesMenuBarCardSplit else { return self }
        var node = self
        node.children = children?.compactMap { $0.placed(inMenuBarCard) }
        node.items = items?.compactMap { $0.placed(inMenuBarCard) }
        if let child {
            node.child = child.node.placed(inMenuBarCard).map(UINodeBox.init)
        }
        return node
    }

    /// This node as drawn there, or nil when it belongs only elsewhere.
    private func placed(_ inMenuBarCard: Bool) -> UINode? {
        switch menuBarCard {
        case "only" where !inMenuBarCard, "hide" where inMenuBarCard: return nil
        default: return forMenuBarCard(inMenuBarCard)
        }
    }

    /// Whether any node in the tree is placed with `menuBarCard`, so a tree
    /// that is not split is passed through untouched.
    public var usesMenuBarCardSplit: Bool {
        if let menuBarCard, !menuBarCard.isEmpty { return true }
        if (children ?? []).contains(where: \.usesMenuBarCardSplit) { return true }
        if (items ?? []).contains(where: \.usesMenuBarCardSplit) { return true }
        return child?.node.usesMenuBarCardSplit ?? false
    }
}
