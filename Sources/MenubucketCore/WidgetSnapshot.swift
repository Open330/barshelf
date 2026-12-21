import Foundation

/// Per-widget runtime state, including the last-good render.
///
/// Invariant: `viewTree` holds the most recent *successful* render and is never
/// cleared by a failure — failures only set `error` (rendered as a banner over
/// the cached tree). The snapshot (minus transient `isLoading`) serializes to
/// JSON for the on-disk render cache.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public var widgetID: String
    /// Last successful view tree ("UI never blanks").
    public var viewTree: UINode?
    /// The tree the card a menu bar item opens draws, when the widget placed
    /// nodes with `menuBarCard` and it differs from `viewTree`; nil
    /// otherwise. Set both with `setTree(_:)`.
    public var menuBarCardTree: UINode?
    /// When `viewTree` was last successfully produced.
    public var updatedAt: Date?
    /// Latest failure message, if the most recent refresh failed.
    public var error: String?
    /// Live menu-bar text the widget computed with this render (a workflow's
    /// `status.label`, or a script's `host.render` status). Cached with the
    /// snapshot so a promoted widget has something to draw at cold start,
    /// before its first refresh completes.
    public var statusLabel: String?
    /// Last structured menu-bar readings. Optional for render-cache backward
    /// compatibility with snapshots written before metrics existed.
    public var statusMetrics: [StatusMetric]?
    /// Menu-bar text drawn before `statusLabel`, when the widget emits one.
    public var statusPrefix: String?
    /// SF Symbol the widget asked for on its last refresh.
    public var statusIcon: String?
    /// Semantic colour the widget asked for on its last refresh.
    public var statusTint: String?
    /// Last live display preferences, cached with the status values.
    public var statusPresentation: MenuBarPresentation?
    /// Longer form for the menu-bar tooltip (`status.tooltip`).
    public var statusTooltip: String?
    /// What the widget says is wrong (`status.problem`), though it refreshed.
    public var statusProblem: String?
    /// True only for a widget-supplied, explicitly redacted fallback tree.
    /// Optional so caches written before this field existed still decode.
    public var safeForSensitiveCache: Bool?
    /// The app language (`WidgetLocalization.appLanguage`) the cached render
    /// was made in, stamped by the render cache when it writes the snapshot.
    /// A cache read back in another language is drawn but counts as never
    /// refreshed, so its first refresh redraws it in the current language.
    /// Nil in memory and in caches written before 0.7.49.
    public var language: String?
    /// Transient — not persisted.
    public var isLoading: Bool = false

    private enum CodingKeys: String, CodingKey {
        case widgetID, viewTree, menuBarCardTree, updatedAt, error, safeForSensitiveCache
        case statusLabel, statusMetrics, statusTooltip, statusPrefix, statusIcon, statusTint, statusPresentation
        case statusProblem, language
    }

    public init(
        widgetID: String,
        viewTree: UINode? = nil,
        updatedAt: Date? = nil,
        error: String? = nil,
        statusLabel: String? = nil,
        statusMetrics: [StatusMetric]? = nil,
        statusTooltip: String? = nil,
        statusPrefix: String? = nil,
        statusIcon: String? = nil,
        statusTint: String? = nil,
        statusPresentation: MenuBarPresentation? = nil,
        safeForSensitiveCache: Bool? = nil,
        isLoading: Bool = false
    ) {
        self.widgetID = widgetID
        self.viewTree = viewTree
        self.updatedAt = updatedAt
        self.error = error
        self.statusLabel = statusLabel
        self.statusMetrics = statusMetrics
        self.statusTooltip = statusTooltip
        self.statusPrefix = statusPrefix
        self.statusIcon = statusIcon
        self.statusTint = statusTint
        self.statusPresentation = statusPresentation
        self.safeForSensitiveCache = safeForSensitiveCache
        self.isLoading = isLoading
    }

    /// Stores a freshly rendered tree (the root is never dropped, whatever
    /// its own `menuBarCard` says): `viewTree` gets what the page, search
    /// and desktop widgets show, `menuBarCardTree` what the menu bar card
    /// shows when that is different.
    public mutating func setTree(_ tree: UINode?) {
        guard let tree, tree.usesMenuBarCardSplit else {
            viewTree = tree
            menuBarCardTree = nil
            return
        }
        viewTree = tree.forMenuBarCard(false)
        let card = tree.forMenuBarCard(true)
        menuBarCardTree = card == viewTree ? nil : card
    }

    /// What the card a menu bar item opens draws.
    public var treeForMenuBarCard: UINode? { menuBarCardTree ?? viewTree }

    /// True when a refresh should run given the widget's staleness policy.
    /// `nil` staleAfterSec means "always stale" (refresh every trigger).
    public func isStale(after staleAfterSec: Double?, now: Date = Date()) -> Bool {
        guard let updatedAt else { return true }
        guard let staleAfterSec else { return true }
        return now.timeIntervalSince(updatedAt) > staleAfterSec
    }

    // MARK: - Render cache serialization

    public func serialized() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func deserialize(_ data: Data) throws -> WidgetSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var snapshot = try decoder.decode(WidgetSnapshot.self, from: data)
        snapshot.isLoading = false
        return snapshot
    }
}
