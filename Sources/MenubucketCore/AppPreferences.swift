import Foundation

/// App-level preferences persisted at
/// `~/Library/Application Support/barshelf/app-prefs.json` (R08 contract C3).
///
/// Pure Codable model (UI-free, unit-testable). The app-side `AppPrefs`
/// ObservableObject wraps this for live updates; missing keys decode to their
/// defaults so files written by older builds keep loading.
public struct AppPreferences: Codable, Equatable, Sendable {
    /// SF Symbol shown in the menu bar status item.
    public var menuBarSymbol: String
    /// Global refresh multiplier (0.5 / 1 / 2 / 4) applied to every widget's
    /// `interval` and `staleAfter` judgment.
    public var refreshMultiplier: Double
    /// Battery saver: while the popup is closed *all* scheduling stops,
    /// `runInBackground` widgets included.
    public var pauseWhenClosed: Bool
    /// `SMAppService.mainApp` registration mirror.
    public var launchAtLogin: Bool
    /// Optional audible confirmation after copying; visual feedback is always shown.
    public var copySoundEnabled: Bool
    /// The popup opens on the page it was last on, across relaunches too.
    /// Off: it always opens on its first page.
    public var popupRemembersPage: Bool
    /// When true a global hotkey toggles the popup (R11). The hotkey itself is
    /// registered app-side; this model only persists the preference.
    public var popupHotkeyEnabled: Bool
    /// Lowercase modifiers + key joined by "+" (e.g. "cmd+shift+b"). Persisted
    /// verbatim; parsing/registration happens app-side.
    public var popupHotkey: String
    /// How every menu bar item looks unless its own settings say otherwise:
    /// width, digits, alignment, text size and weight, colour. Sits
    /// between an item's own choices and the widget's defaults. Only the
    /// style fields are honoured (`MenuBarPolicy.globalStyle`); precision,
    /// ordering and per-row overrides mean something only for one widget.
    public var menuBarPresentation: MenuBarPresentation?
    /// Look for a new release shortly after launch. A manual check from the
    /// menu or Settings works either way.
    public var checkForUpdatesAutomatically: Bool
    /// A release the user chose to skip: the automatic check stays quiet
    /// about it, and speaks up again for anything newer.
    public var skippedUpdateVersion: String?
    /// The tallest the popup grows before its pages scroll.
    public var popupHeight: PopupHeight
    public var cardTextSize: CardTextSize
    /// The user's chosen expansion of More Tools in the Hub sidebar.
    public var hubMoreToolsExpanded: Bool
    /// Promoted widgets as text and items of their own, or as one cluster of
    /// chips beside the BarShelf icon.
    public var menuBarLayout: MenuBarLayout
    /// In the cluster, a wave through the chips when one's state changes
    /// (`ClusterPulse`).
    public var menuBarPulse: Bool
    /// How the cluster's chips look (`ChipAppearance`).
    public var menuBarChips: ChipAppearance
    /// Count, on this Mac only, how often the shelf opens and each widget is
    /// seen or used (`UsageStore`). Nothing is ever sent anywhere.
    public var usageCountsEnabled: Bool

    public enum CardTextSize: String, Codable, CaseIterable, Sendable {
        case standard, large, extraLarge
    }

    public enum PopupHeight: String, Codable, CaseIterable, Sendable {
        /// 560 pt: a page of everyday cards without scrolling.
        case standard
        /// 640 pt.
        case tall
        /// As tall as the screen allows.
        case fitScreen

        /// The cap in points; nil for "the screen decides".
        public var points: Double? {
            switch self {
            case .standard: return 560
            case .tall: return 640
            case .fitScreen: return nil
            }
        }
    }

    public static let defaultMenuBarSymbol = "barshelf.logo"
    public static let defaultPopupHotkey = "cmd+shift+b"

    public init(
        menuBarSymbol: String = AppPreferences.defaultMenuBarSymbol,
        refreshMultiplier: Double = 1,
        pauseWhenClosed: Bool = false,
        launchAtLogin: Bool = false,
        popupHotkeyEnabled: Bool = false,
        popupHotkey: String = AppPreferences.defaultPopupHotkey,
        copySoundEnabled: Bool = false,
        menuBarPresentation: MenuBarPresentation? = nil,
        checkForUpdatesAutomatically: Bool = true,
        skippedUpdateVersion: String? = nil,
        popupHeight: PopupHeight = .standard,
        cardTextSize: CardTextSize = .standard,
        menuBarLayout: MenuBarLayout = .items,
        menuBarPulse: Bool = true,
        menuBarChips: ChipAppearance = ChipAppearance(),
        usageCountsEnabled: Bool = true,
        popupRemembersPage: Bool = true,
        hubMoreToolsExpanded: Bool = false
    ) {
        self.menuBarSymbol = menuBarSymbol
        self.refreshMultiplier = refreshMultiplier
        self.pauseWhenClosed = pauseWhenClosed
        self.launchAtLogin = launchAtLogin
        self.copySoundEnabled = copySoundEnabled
        self.popupHotkeyEnabled = popupHotkeyEnabled
        self.popupHotkey = popupHotkey
        self.menuBarPresentation = menuBarPresentation
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
        self.skippedUpdateVersion = skippedUpdateVersion
        self.popupHeight = popupHeight
        self.cardTextSize = cardTextSize
        self.menuBarLayout = menuBarLayout
        self.menuBarPulse = menuBarPulse
        self.menuBarChips = menuBarChips
        self.usageCountsEnabled = usageCountsEnabled
        self.popupRemembersPage = popupRemembersPage
        self.hubMoreToolsExpanded = hubMoreToolsExpanded
        normalize()
    }

    /// Brings every field into its allowed range: a blank symbol or hotkey
    /// falls back to the default (a blank status item would make the app
    /// unreachable), the multiplier snaps to the allowed steps, and the
    /// menu bar block keeps only its style fields. The one place these rules
    /// live, so an edit through `AppPrefs.update` cannot skip them and a new
    /// preference does not have to be threaded through a field-by-field copy.
    public mutating func normalize() {
        let symbol = menuBarSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        menuBarSymbol = symbol.isEmpty ? Self.defaultMenuBarSymbol : symbol
        refreshMultiplier = SchedulePolicy.normalizedRefreshMultiplier(refreshMultiplier)
        let hotkey = popupHotkey.trimmingCharacters(in: .whitespacesAndNewlines)
        popupHotkey = hotkey.isEmpty ? Self.defaultPopupHotkey : hotkey
        menuBarPresentation = MenuBarPolicy.globalStyle(menuBarPresentation)
        let skipped = skippedUpdateVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        skippedUpdateVersion = (skipped?.isEmpty == false) ? skipped : nil
    }

    /// Lenient decoding: absent keys fall back to defaults, the multiplier is
    /// snapped to the allowed steps, an empty symbol falls back to the
    /// default (a blank status item would make the app unreachable).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        menuBarSymbol = container.lenient(String.self, forKey: .menuBarSymbol)
            ?? Self.defaultMenuBarSymbol
        refreshMultiplier = container.lenient(Double.self, forKey: .refreshMultiplier) ?? 1
        pauseWhenClosed = container.lenient(Bool.self, forKey: .pauseWhenClosed) ?? false
        launchAtLogin = container.lenient(Bool.self, forKey: .launchAtLogin) ?? false
        copySoundEnabled = container.lenient(Bool.self, forKey: .copySoundEnabled) ?? false
        popupHotkeyEnabled = container.lenient(Bool.self, forKey: .popupHotkeyEnabled) ?? false
        popupHotkey = container.lenient(String.self, forKey: .popupHotkey)
            ?? Self.defaultPopupHotkey
        // A malformed block must not cost the user every other preference.
        menuBarPresentation = (try? container.decodeIfPresent(
            MenuBarPresentation.self, forKey: .menuBarPresentation
        )) ?? nil
        checkForUpdatesAutomatically = container.lenient(Bool.self, forKey: .checkForUpdatesAutomatically) ?? true
        skippedUpdateVersion = container.lenient(String.self, forKey: .skippedUpdateVersion)
        // An unknown value from a newer build falls back rather than failing
        // the whole file.
        popupHeight = (try? container.decodeIfPresent(PopupHeight.self, forKey: .popupHeight)) ?? .standard
        cardTextSize = container.lenient(CardTextSize.self, forKey: .cardTextSize) ?? .standard
        hubMoreToolsExpanded = container.lenient(Bool.self, forKey: .hubMoreToolsExpanded) ?? false
        menuBarLayout = (try? container.decodeIfPresent(MenuBarLayout.self, forKey: .menuBarLayout)) ?? .items
        menuBarPulse = (try? container.decodeIfPresent(Bool.self, forKey: .menuBarPulse)) ?? true
        // Lenient inside too; a block that is not an object is the defaults.
        menuBarChips = (try? container.decodeIfPresent(ChipAppearance.self, forKey: .menuBarChips)) ?? ChipAppearance()
        usageCountsEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .usageCountsEnabled)) ?? true
        popupRemembersPage = container.lenient(Bool.self, forKey: .popupRemembersPage) ?? true
        normalize()
    }

    // MARK: - File persistence

    public static func load(from fileURL: URL) -> AppPreferences {
        JSONFile.loadSettings(AppPreferences.self, from: fileURL) ?? AppPreferences()
    }

    /// Best-effort atomic write (creates the parent directory).
    public func save(to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try JSONFile.write(self, to: fileURL, encoder: encoder)
    }
}
