import Foundation

/// How much of the main menu bar item to draw when the bar is crowded.
///
/// macOS hides a whole item it has no room for, so a long reading can take
/// the BarShelf icon with it. Giving up width step by step keeps the icon,
/// the only way into the app, on screen. The room depends on the app in
/// front (its menus share the bar), so the step is remembered per app.
struct MenuBarSqueeze: Equatable {
    enum Level: Int, Comparable {
        /// Everything the person chose.
        case full
        /// The first reading that is more than a bare number, without its label.
        case short
        /// Only the BarShelf icon.
        case icon

        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    /// The app whose menus the bar shows.
    private(set) var app = ""
    private var levels: [String: Level] = [:]
    /// Apps with which even the icon stayed hidden: width was not the
    /// reason (a menu bar manager, the switch in System Settings).
    private var hopeless: Set<String> = []

    var level: Level { levels[app] ?? .full }
    var isHopeless: Bool { hopeless.contains(app) }

    mutating func activated(_ app: String) { self.app = app }

    /// An app quit or the displays changed: other apps get a fresh try when
    /// they come to the front. The one in front keeps its step, so the item
    /// does not blink each time.
    mutating func roomMayHaveChanged() {
        levels = levels.filter { $0.key == app }
        hopeless = []
    }

    /// The item was seen hidden: takes the next of `steps`, the levels that
    /// would make it narrower. With none left the width goes back to normal.
    mutating func foundHidden(steps: [Level]) {
        guard !isHopeless else { return }
        if let next = steps.first(where: { $0 > level }) {
            levels[app] = next
        } else {
            levels[app] = nil
            hopeless.insert(app)
        }
    }
}
