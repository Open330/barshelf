import Foundation
import MenubucketCore

/// What VoiceOver says for a widget where the widget is one element: its
/// chip in the menu bar cluster, its card in the popup. Both speak the same
/// reading the menu bar draws, and its tone by `StatusTone.spokenName`, so a
/// widget sounds the same wherever it is met.
enum WidgetSpeech {
    /// The tone a reading's tint speaks as. Only the tints that ask for a
    /// look carry one; a coloured reading that is fine says nothing more.
    static func tone(for tint: MenuBarTint?) -> StatusTone? {
        switch tint {
        case .danger: return .critical
        case .warning: return .warning
        case .accent, .good, .secondary, nil: return nil
        }
    }

    /// A chip's name, as VoiceOver titles it: the widget's.
    static func chipLabel(_ chip: ClusterChip) -> String {
        chip.spokenName
    }

    /// A chip's value: its reading, the critical tone its red dot shows,
    /// and whether the reading is old, as its dimming shows
    /// ("CPU 96%, Critical, Not updated recently").
    static func chipValue(_ chip: ClusterChip) -> String {
        joined([
            chip.spokenReading,
            chip.alert ? StatusTone.critical.spokenName : "",
            chip.isStale ? String(localized: "Not updated recently") : "",
        ])
    }

    /// The name of what a chip's click does when that is not opening its
    /// card: VoiceOver offers it beside "Open widget card", by this name.
    static func clickActionName(_ action: MenuBarClickAction) -> String? {
        switch action {
        case .card: return nil
        case .refresh: return String(localized: "Refresh")
        case .open: return String(localized: "Open")
        case .hub: return String(localized: "Open BarShelf")
        }
    }

    /// A card as one element: the widget's name, then the state that stands
    /// in for its content (waiting for permission, couldn't refresh) or else
    /// its reading, then the reading's tone. "System, CPU 96%, Warning";
    /// "Today, Monday 30 November".
    static func cardSummary(name: String, reading: String?, tone: StatusTone?, state: String? = nil) -> String {
        if let state, !state.isEmpty { return joined([name, state]) }
        return joined([name, reading ?? "", tone?.spokenName ?? ""])
    }

    /// The reading a card speaks: the one its menu bar entry speaks, and its
    /// tone. Nil when the widget gives the menu bar nothing to say.
    ///
    /// The bar shortens a long label to fit; VoiceOver has the room, so a
    /// card says the widget's whole label (`fullLabel`).
    static func cardReading(_ entry: MenuBarEntry, fullLabel: String? = nil) -> (text: String, tone: StatusTone?)? {
        var entry = entry
        if entry.metrics.isEmpty, entry.label != nil,
           let full = fullLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !full.isEmpty {
            entry.label = full
        }
        let text = MenuBarPolicy.accessibilityText(entry).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return (text, tone(for: MenuBarClusterPolicy.tint(for: entry)))
    }

    /// The parts that have words, in order, as one phrase.
    static func joined(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
