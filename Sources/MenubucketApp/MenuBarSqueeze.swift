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
    /// When an app's step was last found, in system uptime.
    private var since: [String: TimeInterval] = [:]

    /// Nothing says that an icon was dragged out of the bar, so a step this
    /// old gets a fresh try the next time its app comes to the front.
    static let retryAfter: TimeInterval = 30 * 60

    var level: Level { levels[app] ?? .full }
    var isHopeless: Bool { hopeless.contains(app) }

    mutating func activated(_ app: String, now: TimeInterval) {
        self.app = app
        if let found = since[app], now - found >= Self.retryAfter { forget(app) }
    }

    /// An app quit: other apps get a fresh try when they come to the front.
    /// The one in front keeps its step, so the item does not blink each time.
    mutating func appQuit() {
        for other in Set(levels.keys).union(hopeless) where other != app || hopeless.contains(other) { forget(other) }
    }

    /// The displays, or what the person put in the bar, changed: full width
    /// gets a fresh try with every app, the one in front too.
    mutating func startOver() {
        levels = [:]
        hopeless = []
        since = [:]
    }

    private mutating func forget(_ app: String) {
        levels[app] = nil
        hopeless.remove(app)
        since[app] = nil
    }

    /// The item was seen hidden: takes the next of `steps`, the levels that
    /// would make it narrower. With none left the width goes back to normal.
    mutating func foundHidden(steps: [Level], now: TimeInterval) {
        guard !isHopeless else { return }
        since[app] = now
        if let next = steps.first(where: { $0 > level }) {
            levels[app] = next
        } else {
            levels[app] = nil
            hopeless.insert(app)
        }
    }
}
