import Foundation

/// How promoted widgets sit in the menu bar.
public enum MenuBarLayout: String, Codable, CaseIterable, Sendable {
    /// Text beside the BarShelf icon, and an item of its own for each widget
    /// split out. How BarShelf has always drawn them.
    case items
    /// One small round chip per widget, overlapping beside the BarShelf icon.
    /// They fan out under the pointer, and each opens its own card.
    case cluster
}

/// One widget as a chip in the cluster: a coloured face with its symbol or
/// initial, a ring for a reading that is a share of something, and a dot
/// when the reading is in trouble.
public struct ClusterChip: Equatable, Sendable, Identifiable {
    /// The widget's id, or `widgetID#profile` for one of its profiles.
    public var id: String
    public var widgetID: String
    public var name: String
    /// SF Symbol for the face; nil draws `initial` instead.
    public var symbol: String?
    /// One or two characters: an emoji the user chose, or the name's first
    /// letter.
    public var initial: String
    /// 0...1 for the ring; nil when the reading is not a share of anything.
    public var fraction: Double?
    /// The reading's colour, for the ring and the peek.
    public var tint: MenuBarTint?
    /// The reading needs a look (a `danger` tint).
    public var alert: Bool
    public var isStale: Bool
    /// The reading as the strip would draw it, for the peek.
    public var reading: String
    /// The reading's value alone ("22%", "12W"), for the pill the chip
    /// grows into under the pointer. The peek names it.
    public var value: String
    /// What VoiceOver says for the chip.
    public var spoken: String
    /// The widget's name as `spoken` starts with it: what VoiceOver names
    /// the chip by, with the rest of `spoken` as its value. A profile chip's
    /// `name` is its reading's label; this stays the widget's.
    public var spokenName: String

    public init(
        id: String? = nil,
        widgetID: String, name: String, symbol: String? = nil, initial: String,
        fraction: Double? = nil, tint: MenuBarTint? = nil, alert: Bool = false,
        isStale: Bool = false, reading: String = "", value: String? = nil, spoken: String = "",
        spokenName: String? = nil
    ) {
        self.id = id ?? widgetID
        self.widgetID = widgetID
        self.name = name
        self.symbol = symbol
        self.initial = initial
        self.fraction = fraction
        self.tint = tint
        self.alert = alert
        self.isStale = isStale
        self.reading = reading
        self.value = value ?? reading
        self.spoken = spoken
        self.spokenName = spokenName ?? name
    }

    /// `spoken` without the name it starts with: the reading alone, for a
    /// VoiceOver value. Empty when the chip speaks only its name.
    public var spokenReading: String {
        let prefix = "\(spokenName), "
        if spoken.hasPrefix(prefix) { return String(spoken.dropFirst(prefix.count)) }
        return spoken == spokenName ? "" : spoken
    }
}

extension MenuBarEntry {
    /// The readings that are profiles: the full list when the runtime kept
    /// one, else the metrics the item draws.
    var profileReadings: [StatusMetric] { profileMetrics.isEmpty ? metrics : profileMetrics }
}

public enum MenuBarClusterPolicy {
    /// More than this and the fanned-out strip gets wider than most of a
    /// menu bar can spare; the rest stay on the shelf.
    public static let maxChips = 8

    /// Every promoted widget becomes a chip, split-out ones included: in a
    /// cluster there is nothing to split out from.
    ///
    /// - Parameter isSymbol: whether a name is an SF Symbol. Core cannot
    ///   ask AppKit, so the app passes the answer in.
    public static func chips(
        from entries: [MenuBarEntry], isSymbol: (String) -> Bool = { _ in true }
    ) -> [ClusterChip] {
        let all: [ClusterChip] = MenuBarPolicy.promoted(entries).flatMap { entry -> [ClusterChip] in
            if entry.profiles, entry.profileReadings.count > 1 { return profileChips(entry, isSymbol: isSymbol) }
            return [widgetChip(entry, isSymbol: isSymbol)]
        }
        return Array(uniqueIDs(all).prefix(maxChips))
    }

    /// Chip ids are what a chip is known by from one update to the next
    /// (VoiceOver's element for it, its pulse, its card), so no two may
    /// share one. Ids are made to be apart — a profile's carries `#metric:`
    /// or `#metric[n]`, never a widget copy's `#2` — and any left alike
    /// (two readings with the same id) are told apart by `~n`.
    static func uniqueIDs(_ chips: [ClusterChip]) -> [ClusterChip] {
        var seen = Set<String>()
        return chips.map { chip in
            var chip = chip
            var candidate = chip.id
            var n = 1
            while seen.contains(candidate) {
                n += 1
                candidate = "\(chip.id)~\(n)"
            }
            seen.insert(candidate)
            chip.id = candidate
            return chip
        }
    }

    /// One chip per metric of a widget whose metrics are profiles: named
    /// by the metric's label, ringed by its own share and tint.
    static func profileChips(_ entry: MenuBarEntry, isSymbol: (String) -> Bool = { _ in true }) -> [ClusterChip] {
        return entry.profileReadings.enumerated().map { index, metric in
            let override = index == 0 ? entry.iconOverride.flatMap { $0.isEmpty ? nil : $0 } : nil
            let glyph = override.flatMap { isSymbol($0) ? nil : String($0.prefix(2)) }
            let name = metric.label.isEmpty ? entry.name : metric.label
            let tint = MenuBarTint.named(metric.tint)
            let value = metric.value.isEmpty ? metric.active.map { $0 ? "●" : "○" } ?? "" : metric.value
            let spoken = metric.accessibilityLabel ?? [name, value].filter { !$0.isEmpty }.joined(separator: " ")
            var single = entry
            single.metrics = [metric]
            single.label = nil
            let symbol = override ?? metricSymbol(for: [metric.label, metric.id ?? ""])
            return ClusterChip(
                id: metric.id.map { "\(entry.widgetID)#metric:\($0)" } ?? "\(entry.widgetID)#metric[\(index)]",
                widgetID: entry.widgetID,
                name: name,
                symbol: symbol.flatMap { isSymbol($0) ? $0 : nil },
                initial: glyph ?? initial(of: name),
                fraction: fraction(for: single),
                tint: tint,
                alert: tint == .danger,
                isStale: entry.isStale,
                reading: value,
                value: shortValue(value),
                spoken: "\(entry.name), \(spoken)",
                spokenName: entry.name
            )
        }
    }

    static func widgetChip(_ entry: MenuBarEntry, isSymbol: (String) -> Bool) -> ClusterChip {
        let override = entry.iconOverride.flatMap { $0.isEmpty ? nil : $0 }
        let glyph = override.flatMap { isSymbol($0) ? nil : $0 }
        // The icon the item shows; else one that names the reading, so two
        // chips of one widget ("CPU", "RAM") tell apart; else the widget's
        // own icon even when its item shows text only.
        let candidates: [String?] = glyph == nil
            ? [override, entry.symbol, metricSymbol(for: readingNames(entry)), entry.iconSymbol]
            : []
        let symbol = candidates.lazy.compactMap { $0 }.first(where: isSymbol)
        let tint = tint(for: entry)
        let reading = MenuBarPolicy.normalizedLabel(MenuBarPolicy.entryText(entry), limit: 28) ?? ""
        let spoken = MenuBarPolicy.accessibilityText(entry)
        return ClusterChip(
            widgetID: entry.widgetID,
            name: entry.name,
            symbol: symbol,
            initial: glyph.map { String($0.prefix(2)) }
                ?? initial(of: readingNames(entry).first(where: { !$0.isEmpty }) ?? entry.name),
            fraction: fraction(for: entry),
            tint: tint,
            alert: tint == .danger,
            isStale: entry.isStale,
            reading: reading,
            value: shortValue(pillText(entry, reading: reading)),
            spoken: spoken.isEmpty ? entry.name : "\(entry.name), \(spoken)",
            spokenName: entry.name
        )
    }

    /// The first reading's value, without its label; nil when the entry
    /// has no metrics.
    static func value(of entry: MenuBarEntry) -> String? {
        guard let metric = entry.metrics.first else { return nil }
        if !metric.value.isEmpty { return metric.value }
        return metric.active.map { $0 ? "●" : "○" }
    }

    /// What the pill shows: the first reading's value, else the whole
    /// reading. Empty for a widget that shows only its icon; its pill then
    /// shows the name if it fits (`MenuBarController.drawPill`).
    static func pillText(_ entry: MenuBarEntry, reading: String) -> String {
        if let value = value(of: entry), !value.isEmpty { return value }
        return reading.trimmingCharacters(in: .whitespaces)
    }

    /// At most `valueLimit` characters, so a pill stays a pill.
    static let valueLimit = 10
    public static func shortValue(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > valueLimit else { return trimmed }
        return String(trimmed.prefix(valueLimit - 1)) + "…"
    }

    /// What names the reading, most specific first: the user's or widget's
    /// prefix ("PWR"), then the first metric's label and id.
    static func readingNames(_ entry: MenuBarEntry) -> [String] {
        [entry.prefix ?? "", entry.metrics.first?.label ?? "", entry.metrics.first?.id ?? ""]
    }

    /// SF Symbols for the readings menu bar widgets commonly show, by a
    /// word in their label. Matched on whole words, so "Memory" finds the
    /// chip but "Remember" does not.
    static let readingSymbols: [(words: Set<String>, symbol: String)] = [
        (["cpu", "load", "proc", "processor"], "cpu"),
        (["gpu"], "square.grid.3x3.fill"),
        (["ram", "mem", "memory"], "memorychip"),
        (["swap"], "arrow.left.arrow.right"),
        (["pwr", "power", "watt", "watts"], "bolt.fill"),
        (["bat", "batt", "battery"], "battery.75percent"),
        (["temp", "temperature", "heat"], "thermometer.medium"),
        (["fan", "fans", "rpm"], "fan"),
        (["disk", "ssd", "drive", "storage"], "internaldrive"),
        (["net", "network", "wifi", "lan"], "network"),
        (["down", "download", "rx"], "arrow.down"),
        (["up", "upload", "tx"], "arrow.up"),
    ]

    /// The symbol for the first name with a word this table knows.
    public static func metricSymbol(for names: [String]) -> String? {
        for name in names {
            let words = name.lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
            for word in words {
                if let match = readingSymbols.first(where: { $0.words.contains(word) }) { return match.symbol }
            }
        }
        return nil
    }

    /// For each chip, how many chips before it share its colour (keyed by
    /// `keys`). The app turns the step into a nearby hue, so chips of one
    /// widget, or of two widgets that chose the same colour, tell apart and
    /// still read as a family.
    public static func toneSteps(keys: [String]) -> [Int] {
        var seen: [String: Int] = [:]
        return keys.map { key in
            let step = seen[key, default: 0]
            seen[key] = step + 1
            return step
        }
    }

    /// The first letter that is a letter or digit, upper-cased.
    static func initial(of name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "•" }
        return String(first).uppercased()
    }

    /// The entry's own tint, else the first reading's.
    public static func tint(for entry: MenuBarEntry) -> MenuBarTint? {
        if let tint = entry.tint { return tint }
        return entry.metrics.lazy.compactMap { MenuBarTint.named($0.tint) }.first
    }

    /// A share the ring can show: the first reading that is a percentage
    /// (by its unit, format, or a trailing %), clamped to 0...1.
    static func fraction(for entry: MenuBarEntry) -> Double? {
        for metric in entry.metrics {
            let isPercent = metric.unit == "%" || metric.format == "percent"
                || metric.value.trimmingCharacters(in: .whitespaces).hasSuffix("%")
            guard isPercent else { continue }
            if let number = metric.number { return clamp(number / 100) }
            if let parsed = leadingNumber(metric.value) { return clamp(parsed / 100) }
        }
        if entry.metrics.isEmpty, let label = entry.label,
           label.trimmingCharacters(in: .whitespaces).hasSuffix("%"),
           let parsed = leadingNumber(label) {
            return clamp(parsed / 100)
        }
        return nil
    }

    static func leadingNumber(_ text: String) -> Double? {
        let digits = text.unicodeScalars.drop { !CharacterSet.decimalDigits.contains($0) }
            .prefix { CharacterSet.decimalDigits.contains($0) || $0 == "." }
        return Double(String(String.UnicodeScalarView(digits)))
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// Where each chip sits, folded and fanned out.
///
/// x is measured from the left edge of the stack. Folded, chips sit a
/// hair apart or overlap (`ChipAppearance.Spacing`), the earlier one drawn
/// on top; fanned out, they sit side by side. The
/// chip under the pointer when the fan opens stays where it was, so the
/// pointer is still on it afterwards: the strip opens around it.
public struct ClusterGeometry: Equatable, Sendable {
    public var count: Int
    /// Folded, centre to centre: a disc and a hair of gap apart, or
    /// overlapping so each chip shows this much of itself past the next.
    public var collapsedStep: Double

    /// A chip's square, including the ring around its face.
    public static let slot: Double = 26
    /// The folded step for each spacing.
    public static func foldedStep(for spacing: ChipAppearance.Spacing) -> Double {
        switch spacing {
        case .apart: return disc + 2
        case .stacked: return 13
        }
    }
    /// Fanned out: centre to centre.
    public static let expandedStep: Double = 28
    /// Between the last chip and the BarShelf icon.
    public static let markGap: Double = 4
    /// The BarShelf icon's square.
    public static let markWidth: Double = 22

    public init(count: Int, spacing: ChipAppearance.Spacing = ChipAppearance().spacing) {
        self.count = max(count, 0)
        self.collapsedStep = Self.foldedStep(for: spacing)
    }

    public func collapsedX(_ index: Int) -> Double {
        Double(index) * collapsedStep
    }

    /// Fanned out around `anchor`, which keeps its folded position.
    public func expandedX(_ index: Int, anchor: Int) -> Double {
        Double(index) * Self.expandedStep + Double(clampedAnchor(anchor)) * (collapsedStep - Self.expandedStep)
    }

    /// The stack alone, folded.
    public var collapsedWidth: Double {
        count == 0 ? 0 : Double(count - 1) * collapsedStep + Self.slot
    }

    /// The status item: the folded stack, then the BarShelf icon.
    public var itemWidth: Double {
        count == 0 ? Self.markWidth : collapsedWidth + Self.markGap + Self.markWidth
    }

    public var collapsedMarkX: Double { count == 0 ? 0 : collapsedWidth + Self.markGap }

    public func expandedMarkX(anchor: Int) -> Double {
        count == 0 ? 0 : expandedX(count - 1, anchor: anchor) + Self.slot + Self.markGap
    }

    /// Everything the fanned-out strip covers, icon included.
    public func expandedSpan(anchor: Int) -> ClosedRange<Double> {
        guard count > 0 else { return 0...Self.markWidth }
        return expandedX(0, anchor: anchor)...(expandedMarkX(anchor: anchor) + Self.markWidth)
    }

    /// The chip under `x` while folded: the topmost one, which is the
    /// earlier one where two overlap (each chip lies over the one to its
    /// right). nil over the icon or outside the stack.
    public func collapsedIndex(at x: Double) -> Int? {
        guard count > 0, x >= 0, x < collapsedWidth else { return nil }
        // A chip's own: up to its disc's trailing edge, where the next
        // chip comes out from under it.
        for index in 0..<count where x < collapsedX(index) + Self.slot - Self.slotInset {
            return index
        }
        return count - 1
    }

    /// The chip under `x` while fanned out around `anchor`: the nearest one,
    /// gaps included, so moving along the strip never falls between chips.
    public func expandedIndex(at x: Double, anchor: Int) -> Int? {
        guard count > 0 else { return nil }
        let first = expandedX(0, anchor: anchor)
        let last = expandedX(count - 1, anchor: anchor) + Self.slot
        guard x >= first - Self.markGap, x <= last + Self.markGap / 2 else { return nil }
        let raw = ((x - first - Self.slot / 2) / Self.expandedStep).rounded()
        return min(max(Int(raw), 0), count - 1)
    }

    /// Folded centre-to-centre distance that leaves a chip whole: its disc
    /// plus a hair of gap.
    public static let revealStep: Double = 21

    /// Whether the BarShelf icon steps out of the way while `focus` is
    /// uncovered, giving its room to the chips. A lone chip has nothing to
    /// make room for, so the icon stays.
    public func hidesMark(focus: Int?) -> Bool {
        guard let focus else { return false }
        return count > 1 && focus >= 0 && focus < count
    }

    /// How far the focused chip steps away from the one before it.
    public var focusShift: Double { Self.revealStep - collapsedStep }
    /// A chip's disc, inside its slot.
    public static let disc: Double = 18
    /// The slot's empty edge either side of a disc or pill.
    public static var slotInset: Double { (slot - disc) / 2 }

    /// Where every chip starts with `focus` uncovered and drawn as a pill
    /// `pill` wide (a disc's width when its reading has no room or none).
    ///
    /// A gap opens on each side of the focused chip: it steps away from the
    /// one before it, and the chips after it step away from its right end.
    /// Every other gap stays folded. The layout grows to the right first,
    /// into the hidden icon's room; what does not fit there moves the whole
    /// layout left, into room the item takes on its left while a chip is in
    /// focus (`hoverLead`). x is in stack coordinates: the folded stack
    /// starts at 0, so a negative x is in that room. nil is the plain fold.
    public func pillLayout(focus: Int?, pill: Double) -> [Double] {
        guard hidesMark(focus: focus), let focus else { return (0..<count).map(collapsedX) }
        let width = max(pill, Self.disc)
        var xs: [Double] = []
        var x = 0.0
        for index in 0..<count {
            xs.append(x)
            if index == focus - 1 {
                x += Self.revealStep
            } else if index == focus {
                x += width + Self.revealStep - Self.disc
            } else {
                x += collapsedStep
            }
        }
        let end = focus == count - 1 ? xs[focus] + width + 2 * Self.slotInset : xs[count - 1] + Self.slot
        // Fit inside the item, and keep the pill over the place its chip
        // had while folded, so a pointer that has not moved is on it.
        let cover = collapsedX(focus) - (xs[focus] + Self.slotInset)
        let shift = min(0, itemWidth - end, cover)
        return xs.map { $0 + shift }
    }

    /// The room the item takes on its left while a chip is in focus: enough
    /// for the widest pill, so the item keeps one width while the pointer
    /// moves between chips.
    public func hoverLead(pills: [Double]) -> Double {
        guard count > 1 else { return 0 }
        var lead = 0.0
        for focus in 0..<count {
            let pill = focus < pills.count ? pills[focus] : Self.disc
            lead = max(lead, -(pillLayout(focus: focus, pill: pill).first ?? 0))
        }
        // In steps of 4, so a reading that changes by a digit does not
        // nudge the menu bar.
        return (lead / 4).rounded(.up) * 4
    }

    /// The chip the pointer at stack x selects in the pill layout: the one
    /// drawn there, the focused pill over the discs and a later disc over an
    /// earlier one; between shapes, the nearest. Folded, only the stack
    /// selects a chip, so the icon stays the icon.
    public func pillIndex(at x: Double, focus: Int?, pill: Double) -> Int? {
        guard count > 0 else { return nil }
        let xs = pillLayout(focus: focus, pill: pill)
        guard hidesMark(focus: focus), let focus else {
            guard x >= 0, x < collapsedWidth else { return nil }
            return stride(from: count - 1, through: 0, by: -1).first { x >= xs[$0] }
        }
        let width = max(pill, Self.disc)
        // The drawn chips, and the stack's folded place: the pointer came
        // in over the fold, so it may still be there.
        let drawnEnd = focus == count - 1 ? xs[focus] + width + 2 * Self.slotInset : xs[count - 1] + Self.slot
        guard x >= min(xs[0], 0), x < max(drawnEnd, collapsedWidth) else { return nil }
        func span(_ index: Int) -> ClosedRange<Double> {
            let start = xs[index] + Self.slotInset
            return start...(start + (index == focus ? width : Self.disc))
        }
        if span(focus).contains(x) { return focus }
        if let drawn = stride(from: count - 1, through: 0, by: -1).first(where: { span($0).contains(x) }) {
            return drawn
        }
        func distance(_ index: Int) -> Double {
            let range = span(index)
            return x < range.lowerBound ? range.lowerBound - x : x - range.upperBound
        }
        return (0..<count).min { distance($0) < distance($1) }
    }

    /// `pillLayout` with the focused chip as a plain disc.
    public func focusedX(_ index: Int, focus: Int?) -> Double {
        let xs = pillLayout(focus: focus, pill: Self.disc)
        return xs.indices.contains(index) ? xs[index] : collapsedX(index)
    }

    /// `pillIndex` with the focused chip as a plain disc.
    public func focusedIndex(at x: Double, focus: Int?) -> Int? {
        pillIndex(at: x, focus: focus, pill: Self.disc)
    }

    /// Whether `x` is on the BarShelf icon while folded.
    public func isOnMark(collapsedX x: Double) -> Bool {
        x >= collapsedMarkX - Self.markGap / 2 && x <= collapsedMarkX + Self.markWidth
    }

    public func isOnMark(expandedX x: Double, anchor: Int) -> Bool {
        let mark = expandedMarkX(anchor: anchor)
        return x >= mark - Self.markGap / 2 && x <= mark + Self.markWidth
    }

    private func clampedAnchor(_ anchor: Int) -> Int {
        count == 0 ? 0 : min(max(anchor, 0), count - 1)
    }
}
