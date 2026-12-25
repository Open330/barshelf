import Foundation
import MenubucketCore

/// A user override of a widget's manifest bucket placement. Absent fields keep
/// the manifest value; both nil means "no override" (the entry is dropped).
struct BucketOverride: Codable, Equatable {
    var group: String?
    var order: Double?
    var size: String?

    init(group: String? = nil, order: Double? = nil, size: String? = nil) {
        self.group = group
        self.order = order
        self.size = size
    }

    private enum CodingKeys: String, CodingKey { case group, order, size }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        group = c.lenient(String.self, forKey: .group)
        order = c.lenient(Double.self, forKey: .order)
        size = c.lenient(String.self, forKey: .size)
    }
}

/// User-scoped widget preferences: pinned widget ids and per-widget settings
/// overrides. Persisted as one JSON file in Application Support.
@MainActor
final class WidgetPrefs: ObservableObject {
    @Published private(set) var pinned: [String] = []
    @Published private(set) var settings: [String: [String: JSONValue]] = [:]
    /// True between first-run starter seeding and the user dismissing the
    /// one-time welcome card (R07 onboarding).
    @Published private(set) var welcomePending: Bool = false
    /// Widget ids hidden from the popup and never scheduled/refreshed (R11).
    @Published private(set) var disabled: Set<String> = []
    /// User overrides of manifest bucket placement, keyed by widget id (R11).
    @Published private(set) var bucketOverrides: [String: BucketOverride] = [:]
    /// User theming overrides, keyed by widget id (R12).
    @Published private(set) var appearanceOverrides: [String: WidgetAppearance] = [:]
    /// Explicit panel/group display order (0-based index per group name). Empty
    /// means "no manual order" — groups fall back to member order then name.
    @Published private(set) var groupOrder: [String: Double] = [:]
    /// Pages the user made by name. A page is otherwise only the name its
    /// widgets share, so it vanishes once empty; these stay, and an empty one
    /// shows an "add a widget here" card in its place.
    @Published private(set) var keptPages: [String] = []
    /// Menu-bar promotion, keyed by widget id. A widget with no entry falls
    /// back to its manifest's `statusItem.mode`.
    @Published private(set) var menuBarPlacements: [String: MenuBarPlacement] = [:]
    /// Cadence overrides for every surface; menu bar overrides take precedence.
    @Published private(set) var refreshIntervals: [String: Double] = [:]

    private let fileURL: URL

    private struct Persisted: Codable {
        var pinned: [String]
        var settings: [String: [String: JSONValue]]
        /// Optional for backward compatibility with pre-R07 prefs files.
        var welcomePending: Bool?
        /// Optional for backward compatibility with pre-R11 prefs files.
        var disabled: [String]?
        var bucketOverrides: [String: BucketOverride]?
        /// Optional for backward compatibility with pre-R12 prefs files.
        var appearanceOverrides: [String: WidgetAppearance]?
        var groupOrder: [String: Double]?
        var keptPages: [String]?
        /// Optional for backward compatibility with pre-menu-bar prefs files.
        var menuBarPlacements: [String: MenuBarPlacement]?
        var refreshIntervals: [String: Double]?
        /// Widgets still asking for their city, by the setting it goes in.
        var placePrompts: [String: String]?

        init(
            pinned: [String], settings: [String: [String: JSONValue]], welcomePending: Bool?,
            disabled: [String]?, bucketOverrides: [String: BucketOverride]?,
            appearanceOverrides: [String: WidgetAppearance]?, groupOrder: [String: Double]?,
            keptPages: [String]?, menuBarPlacements: [String: MenuBarPlacement]?,
            refreshIntervals: [String: Double]?, placePrompts: [String: String]? = nil
        ) {
            self.placePrompts = placePrompts
            self.pinned = pinned
            self.settings = settings
            self.welcomePending = welcomePending
            self.disabled = disabled
            self.bucketOverrides = bucketOverrides
            self.appearanceOverrides = appearanceOverrides
            self.groupOrder = groupOrder
            self.keptPages = keptPages
            self.menuBarPlacements = menuBarPlacements
            self.refreshIntervals = refreshIntervals
        }

        private enum CodingKeys: String, CodingKey {
            case pinned, settings, welcomePending, disabled, bucketOverrides
            case appearanceOverrides, groupOrder, keptPages, menuBarPlacements, refreshIntervals, placePrompts
        }

        /// Field by field and entry by entry: a value this build cannot read
        /// (one written by a newer build, say) costs that value, never the
        /// user's pins, pages and settings with it.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pinned = c.lenientArray(String.self, forKey: .pinned) ?? []
            settings = (c.lenientDictionary(JSONValue.self, forKey: .settings) ?? [:])
                .compactMapValues(\.objectValue)
            welcomePending = c.lenient(Bool.self, forKey: .welcomePending)
            disabled = c.lenientArray(String.self, forKey: .disabled)
            bucketOverrides = c.lenientDictionary(BucketOverride.self, forKey: .bucketOverrides)
            appearanceOverrides = c.lenientDictionary(WidgetAppearance.self, forKey: .appearanceOverrides)
            groupOrder = c.lenientDictionary(Double.self, forKey: .groupOrder)
            keptPages = c.lenientArray(String.self, forKey: .keptPages)
            menuBarPlacements = c.lenientDictionary(MenuBarPlacement.self, forKey: .menuBarPlacements)
            refreshIntervals = c.lenientDictionary(Double.self, forKey: .refreshIntervals)
            placePrompts = c.lenientDictionary(String.self, forKey: .placePrompts)
        }
    }

    func setRefreshInterval(_ interval: Double?, for id: String) {
        let normalized = interval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        guard refreshIntervals[id] != normalized else { return }
        refreshIntervals[id] = normalized
        save()
    }

    // MARK: - Group order

    func groupSortKey(_ group: String) -> Double? { groupOrder[group] }

    /// Assigns 0-based ordering indices to the given groups (top → bottom).
    func setGroupsOrder(_ orderedGroups: [String]) {
        var map: [String: Double] = [:]
        for (index, group) in orderedGroups.enumerated() { map[group] = Double(index) }
        guard map != groupOrder else { return }
        groupOrder = map
        save()
    }

    /// Default pages bundled widgets used to start on, and what they are
    /// called now. A renamed page keeps the place the user gave the old one.
    static let renamedPages = ["Demo": "Everyday"]

    /// Moves a renamed page's place (and its "kept" mark) to its new name
    /// once no widget is on the old one, unless the new name has its own.
    /// Returns true when something changed.
    @discardableResult
    func migrateRenamedPages(inUse groups: Set<String>) -> Bool {
        var order = groupOrder
        var kept = keptPages
        for (old, new) in Self.renamedPages where !groups.contains(old) {
            if let key = order.removeValue(forKey: old), order[new] == nil { order[new] = key }
            if let index = kept.firstIndex(of: old) {
                kept.remove(at: index)
                if !kept.contains(new) { kept.append(new) }
            }
        }
        guard order != groupOrder || kept != keptPages else { return false }
        groupOrder = order
        keptPages = kept
        save()
        return true
    }

    // MARK: - Kept pages

    func isKeptPage(_ name: String) -> Bool { keptPages.contains(name) }

    func setKeptPages(_ names: [String]) {
        var seen: Set<String> = []
        let unique = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard unique != keptPages else { return }
        keptPages = unique
        save()
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("barshelf/prefs.json")
        load()
    }

    // MARK: - Pins

    func isPinned(_ widgetID: String) -> Bool {
        pinned.contains(widgetID)
    }

    func togglePin(_ widgetID: String) {
        if let index = pinned.firstIndex(of: widgetID) {
            pinned.remove(at: index)
        } else {
            pinned.append(widgetID)
        }
        save()
    }

    // MARK: - Welcome card (first-run onboarding)

    /// Armed by the runtime right after starter widgets were seeded.
    func markWelcomePending() {
        guard !welcomePending else { return }
        welcomePending = true
        save()
    }

    /// The card's close button — the card never comes back.
    func dismissWelcome() {
        guard welcomePending else { return }
        welcomePending = false
        save()
    }

    // MARK: - Disabled widgets (R11)

    func isDisabled(_ id: String) -> Bool {
        disabled.contains(id)
    }

    func setDisabled(_ id: String, _ flag: Bool) {
        let changed = flag ? disabled.insert(id).inserted : (disabled.remove(id) != nil)
        guard changed else { return }
        save()
    }

    // MARK: - Bucket overrides (R11)

    func override(for id: String) -> BucketOverride? {
        bucketOverrides[id]
    }

    /// Stores a placement override; passing both fields nil clears the entry.
    func setOverride(group: String?, order: Double?, size: String? = nil, for id: String) {
        if group == nil, order == nil, size == nil {
            guard bucketOverrides.removeValue(forKey: id) != nil else { return }
        } else {
            let override = BucketOverride(group: group, order: order, size: size)
            guard bucketOverrides[id] != override else { return }
            bucketOverrides[id] = override
        }
        save()
    }

    /// Where every widget sits: its page, order, size, and whether it is on.
    /// Captured before a layout change so the change can be undone whole.
    struct LayoutState: Equatable {
        var overrides: [String: BucketOverride]
        var groupOrder: [String: Double]
        var disabled: Set<String>
        var keptPages: [String] = []
    }

    var layoutState: LayoutState {
        LayoutState(overrides: bucketOverrides, groupOrder: groupOrder, disabled: disabled, keptPages: keptPages)
    }

    func restoreLayout(_ state: LayoutState) {
        guard state != layoutState else { return }
        bucketOverrides = state.overrides
        groupOrder = state.groupOrder
        disabled = state.disabled
        keptPages = state.keptPages
        save()
    }

    /// Runs `change` as one undo step: ⌘Z puts every widget back where it
    /// was and ⇧⌘Z does it again. `restored` runs after either with the layout
    /// it replaced, so the runtime can carry out the difference.
    func changeLayout(
        _ name: String, undoManager: UndoManager?, _ change: () -> Void,
        restored: @escaping (LayoutState) -> Void = { _ in }
    ) {
        let before = layoutState
        change()
        registerLayoutUndo(name, back: before, undoManager: undoManager, restored: restored)
    }

    private func registerLayoutUndo(
        _ name: String, back target: LayoutState, undoManager: UndoManager?,
        restored: @escaping (LayoutState) -> Void
    ) {
        guard let undoManager, layoutState != target else { return }
        undoManager.registerUndo(withTarget: self) { prefs in
            let now = prefs.layoutState
            prefs.restoreLayout(target)
            restored(now)
            // Registered while undoing, so it becomes the redo (and back).
            prefs.registerLayoutUndo(name, back: now, undoManager: undoManager, restored: restored)
        }
        undoManager.setActionName(name)
    }

    /// Erases every stored trace of a widget — used by `removeWidget`.
    func removeAllState(for id: String) {
        var changed = false
        if let index = pinned.firstIndex(of: id) { pinned.remove(at: index); changed = true }
        if settings.removeValue(forKey: id) != nil { changed = true }
        if bucketOverrides.removeValue(forKey: id) != nil { changed = true }
        if disabled.remove(id) != nil { changed = true }
        if appearanceOverrides.removeValue(forKey: id) != nil { changed = true }
        if menuBarPlacements.removeValue(forKey: id) != nil { changed = true }
        if refreshIntervals.removeValue(forKey: id) != nil { changed = true }
        if placePrompts.removeValue(forKey: id) != nil { changed = true }
        if changed { save() }
    }

    // MARK: - Menu bar promotion

    /// Effective placement: the user's stored choice, else the author's
    /// `statusItem.mode`.
    func menuBarPlacement(
        for manifest: Manifest,
        widgetID: String? = nil
    ) -> MenuBarPlacement {
        MenuBarPolicy.resolvedPlacement(
            stored: menuBarPlacements[widgetID ?? manifest.id],
            statusItem: manifest.statusItem
        )
    }

    /// Stores an explicit placement. Passing `nil` clears the override so the
    /// widget follows its manifest again.
    func setMenuBarPlacement(_ placement: MenuBarPlacement?, for id: String) {
        if let placement {
            guard menuBarPlacements[id] != placement else { return }
            menuBarPlacements[id] = placement
        } else {
            guard menuBarPlacements.removeValue(forKey: id) != nil else { return }
        }
        save()
    }

    /// Several placements in one write; nil clears one, as above.
    func setMenuBarPlacements(_ changes: [String: MenuBarPlacement?]) {
        var changed = false
        for (id, placement) in changes {
            if let placement {
                guard menuBarPlacements[id] != placement else { continue }
                menuBarPlacements[id] = placement
            } else {
                guard menuBarPlacements.removeValue(forKey: id) != nil else { continue }
            }
            changed = true
        }
        if changed { save() }
    }

    // MARK: - Appearance overrides (R12)

    /// The user's stored theming override for a widget, if any.
    func appearanceOverride(for id: String) -> WidgetAppearance? {
        appearanceOverrides[id]
    }

    /// Stores a theming override; passing `nil` or an all-nil (neutral)
    /// appearance clears the entry so the widget reverts to its author default.
    func setAppearanceOverride(_ appearance: WidgetAppearance?, for id: String) {
        if let appearance, appearance != WidgetAppearance() {
            guard appearanceOverrides[id] != appearance else { return }
            appearanceOverrides[id] = appearance
        } else {
            guard appearanceOverrides.removeValue(forKey: id) != nil else { return }
        }
        save()
    }

    /// Effective theming = user override merged over the manifest's author
    /// default merged over the neutral baseline.
    static let builderWidgetPrefix = "dev.barshelf.user."

    /// The widget's look before any user override: its manifest over neutral.
    ///
    /// Builder widgets made before the card header was on by default draw
    /// their own name/icon row and say nothing about the header. Showing the
    /// card header too would print the name twice. The builder now writes
    /// `showHeader` either way, so only those older ones match.
    static func baseAppearance(for manifest: Manifest) -> WidgetAppearance {
        let neutral = WidgetAppearance()
        var base = (manifest.appearance ?? neutral).merged(over: neutral)
        if base.showHeader == nil, manifest.id.hasPrefix(builderWidgetPrefix) {
            base.showHeader = false
        }
        return base
    }

    func effectiveAppearance(
        for manifest: Manifest,
        widgetID: String? = nil
    ) -> WidgetAppearance {
        let base = Self.baseAppearance(for: manifest)
        guard let override = appearanceOverrides[widgetID ?? manifest.id] else { return base }
        return override.merged(over: base)
    }

    // MARK: - Settings overrides

    func settings(for widgetID: String) -> [String: JSONValue] {
        settings[widgetID] ?? [:]
    }

    // MARK: - Choose your city

    /// Widgets just added that still show their default place, keyed to the
    /// setting a chosen place goes in: their card asks for the city until
    /// one is picked or the default is kept.
    @Published private(set) var placePrompts: [String: String] = [:]

    func needsPlace(_ widgetID: String) -> Bool { placePrompts[widgetID] != nil }

    /// Asks for the city, unless the widget already has a location of its
    /// own: its place, or coordinates alone (carried over from another
    /// Mac or set by hand), which the default's name would contradict.
    func armPlacePrompt(_ widgetID: String, key: String, locationKeys: [String] = []) {
        let stored = settings[widgetID] ?? [:]
        guard placePrompts[widgetID] != key, ([key] + locationKeys).allSatisfy({ stored[$0] == nil }) else { return }
        placePrompts[widgetID] = key
        save()
    }

    /// The city was chosen, or the default kept: the card stops asking.
    func settlePlacePrompt(_ widgetID: String) {
        guard placePrompts.removeValue(forKey: widgetID) != nil else { return }
        save()
    }

    func setSetting(widgetID: String, key: String, value: JSONValue?) {
        setSettings(widgetID: widgetID, [key: value])
    }

    /// Several settings of one widget in one write: a picked place sets its
    /// name and both coordinates together, so a reader never sees one
    /// without the others and the file is saved once. `nil` removes that
    /// key's override, back to the manifest default.
    func setSettings(widgetID: String, _ patch: [String: JSONValue?]) {
        guard !patch.isEmpty else { return }
        var overrides = settings[widgetID] ?? [:]
        for (key, value) in patch {
            if let value { overrides[key] = value } else { overrides.removeValue(forKey: key) }
        }
        let updated = overrides.isEmpty ? nil : overrides
        // A place written by any route (the card, Settings, set by hand)
        // answers the card's question.
        let answered = placePrompts[widgetID].map { patch.keys.contains($0) } ?? false
        if answered { placePrompts.removeValue(forKey: widgetID) }
        guard updated != settings[widgetID] || answered else { return }
        settings[widgetID] = updated
        save()
    }

    /// Manifest defaults overlaid with the user's stored values: canonical,
    /// as stored and as the settings pane edits them.
    func effectiveSettings(
        for manifest: Manifest,
        widgetID: String? = nil
    ) -> JSONValue {
        var merged = manifest.settingsDefaults().objectValue ?? [:]
        for (key, value) in settings(for: widgetID ?? manifest.id) {
            merged[key] = value
        }
        return .object(merged)
    }

    /// `effectiveSettings` as a workflow shows them: a place the person never
    /// set is its default's name in the app's language ("서울", not "Seoul").
    /// For rendering only; never stored, never sent to a script.
    func displaySettings(
        for manifest: Manifest,
        widgetID: String? = nil
    ) -> JSONValue {
        var merged = effectiveSettings(for: manifest, widgetID: widgetID).objectValue ?? [:]
        let stored = settings(for: widgetID ?? manifest.id)
        for (key, value) in manifest.localization()?.placeDisplayDefaults(of: manifest) ?? [:]
        where stored[key] == nil {
            merged[key] = value
        }
        // A row label the person never set follows what the row opens, named
        // as this Mac names it, in the app's language: the app ("메모", not
        // the manifest's "Notes"), the folder ("다운로드"), the site's host.
        for (key, value) in Self.followedLabelDefaults(for: manifest, merged: merged, stored: stored) {
            merged[key] = value
        }
        return .object(merged)
    }

    /// `effectiveSettings` with an unset row label named after what it
    /// opens, for a command or script widget: the app's or folder's name is
    /// the setting's meaning, unlike a place's translated name.
    func followedLabelSettings(for manifest: Manifest, widgetID: String? = nil) -> JSONValue {
        var merged = effectiveSettings(for: manifest, widgetID: widgetID).objectValue ?? [:]
        let stored = settings(for: widgetID ?? manifest.id)
        for (key, value) in Self.followedLabelDefaults(for: manifest, merged: merged, stored: stored) {
            merged[key] = value
        }
        return .object(merged)
    }

    /// For each setting with a `labelKey` whose label is unset (empty, or
    /// the manifest's own default): the name it follows
    /// (`followedName(of:value:)`), when there is one. A website left at
    /// the manifest's own address keeps the manifest's name for it
    /// ("GitHub", not "github.com").
    static func followedLabelDefaults(
        for manifest: Manifest, merged: [String: JSONValue], stored: [String: JSONValue],
        name: (Manifest.Setting, String) -> String? = followedName(of:value:)
    ) -> [String: JSONValue] {
        let entries = manifest.settings ?? []
        var labels: [String: JSONValue] = [:]
        for entry in entries {
            guard let key = entry.key, let labelKey = WidgetSettingsView.followedLabelKey(of: entry, in: entries)
            else { continue }
            let label = (stored[labelKey]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let labelEntry = entries.first { $0.key == labelKey }
            let value = merged[key]?.stringValue ?? ""
            guard label.isEmpty || label == labelEntry?.defaultValue?.stringValue,
                  manifestLabel(of: entry, label: labelEntry, value: value) == nil,
                  // A website or folder with nothing to name it by shows
                  // its address (the workflow's fallback), never another
                  // site's default name.
                  let followed = name(entry, value) ?? (entry.looksUpApp || value.isEmpty ? nil : "") else { continue }
            labels[labelKey] = .string(followed)
        }
        return labels
    }

    /// The manifest's own label for a website still at the manifest's own
    /// address ("GitHub" for https://github.com); nil otherwise. An app's or
    /// folder's default label is not kept: their names follow the app's
    /// language ("메모", "다운로드"), a brand name does not.
    nonisolated static func manifestLabel(of entry: Manifest.Setting, label: Manifest.Setting?, value: String) -> String? {
        guard !entry.looksUpApp, entry.type != "directory",
              let address = entry.defaultValue?.stringValue, !address.isEmpty,
              value.trimmingCharacters(in: .whitespacesAndNewlines) == address,
              let name = label?.defaultValue?.stringValue, !name.isEmpty else { return nil }
        return name
    }

    /// What an unset label shows: the manifest's name for its own website,
    /// else the name it follows.
    nonisolated static func followedLabel(of entry: Manifest.Setting, label: Manifest.Setting?, value: String) -> String? {
        manifestLabel(of: entry, label: label, value: value) ?? followedName(of: entry, value: value)
    }

    /// The name a row label follows while the person gives none: a chosen
    /// app's name, a folder's name as Finder shows it (in the app's
    /// language: "다운로드"), a website's host ("github.com"). Nil when there
    /// is nothing to name (no such app, an empty value).
    nonisolated static func followedName(of entry: Manifest.Setting, value: String) -> String? {
        if entry.looksUpApp { return ChoosableApp.displayName(for: value) }
        if entry.type == "directory" { return folderName(value) }
        return siteName(value)
    }

    /// A folder's name as Finder shows it, in the app's language: one of
    /// macOS's own folders (~/Downloads, /Applications) by macOS's own
    /// names for it ("다운로드"), which `displayName` gives only in the
    /// Mac's language; a folder this Mac lacks, its last path component.
    nonisolated static func folderName(
        _ path: String, language: String = WidgetLocalization.appLanguage
    ) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = ((trimmed as NSString).expandingTildeInPath as NSString).standardizingPath
        let last = (expanded as NSString).lastPathComponent
        if isSystemFolder(expanded), let name = systemFolderNames(language)[last] {
            return name
        }
        guard FileManager.default.fileExists(atPath: expanded) else {
            return last.isEmpty || last == "/" ? nil : last
        }
        return FileManager.default.displayName(atPath: expanded)
    }

    /// The folders macOS itself names, at their own places only: a
    /// "Downloads" folder inside a project is just "Downloads".
    nonisolated static func isSystemFolder(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        let inHome = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications"]
        let atRoot = ["Applications", "Library", "System", "Users"]
        return inHome.contains { path == (home as NSString).appendingPathComponent($0) }
            || atRoot.contains { path == "/" + $0 }
    }

    nonisolated(unsafe) private static let folderNameTables = NSCache<NSString, NSDictionary>()

    /// macOS's names for its own folders in one language ("Downloads" →
    /// "다운로드"), from the system's folder localizations: the closest one
    /// it has (zh-Hans → zh_CN, en-KR → en). Read once per language.
    nonisolated static func systemFolderNames(_ language: String) -> [String: String] {
        if let cached = folderNameTables.object(forKey: language as NSString) as? [String: String] { return cached }
        var names: [String: String] = [:]
        if let bundle = Bundle(path: "/System/Library/CoreServices/SystemFolderLocalizations"),
           let localization = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [language]).first,
           let table = bundle.path(forResource: "SystemFolderLocalizations", ofType: "strings",
                                   inDirectory: nil, forLocalization: localization),
           let loaded = NSDictionary(contentsOfFile: table) as? [String: String] {
            names = loaded
        }
        folderNameTables.setObject(names as NSDictionary, forKey: language as NSString)
        return names
    }

    /// A web address's host without "www." ("github.com"), with its port
    /// when it has one ("localhost:3000"), typed with or without its
    /// scheme. Nil for anything that is not a web address.
    nonisolated static func siteName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let url = trimmed.contains("://") ? URL(string: trimmed) : URL(string: "https://" + trimmed)
        guard let url, let host = url.host, !host.isEmpty else { return nil }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return url.port.map { "\(name):\($0)" } ?? name
    }

    // MARK: - Persistence

    private func load() {
        // A file that cannot be read at all is moved aside before the
        // defaults below are ever saved over it.
        guard let persisted = JSONFile.loadSettings(Persisted.self, from: fileURL) else { return }
        pinned = persisted.pinned
        settings = persisted.settings
        welcomePending = persisted.welcomePending ?? false
        disabled = Set(persisted.disabled ?? [])
        bucketOverrides = persisted.bucketOverrides ?? [:]
        appearanceOverrides = persisted.appearanceOverrides ?? [:]
        groupOrder = persisted.groupOrder ?? [:]
        keptPages = persisted.keptPages ?? []
        menuBarPlacements = persisted.menuBarPlacements ?? [:]
        refreshIntervals = (persisted.refreshIntervals ?? [:]).filter { $0.value.isFinite && $0.value > 0 }
        placePrompts = persisted.placePrompts ?? [:]
    }

    private func save() {
        let persisted = Persisted(
            pinned: pinned, settings: settings, welcomePending: welcomePending,
            disabled: disabled.isEmpty ? nil : disabled.sorted(),
            bucketOverrides: bucketOverrides.isEmpty ? nil : bucketOverrides,
            appearanceOverrides: appearanceOverrides.isEmpty ? nil : appearanceOverrides,
            groupOrder: groupOrder.isEmpty ? nil : groupOrder,
            keptPages: keptPages.isEmpty ? nil : keptPages,
            menuBarPlacements: menuBarPlacements.isEmpty ? nil : menuBarPlacements,
            refreshIntervals: refreshIntervals.isEmpty ? nil : refreshIntervals,
            placePrompts: placePrompts.isEmpty ? nil : placePrompts
        )
        JSONFile.save(persisted, to: fileURL)
    }
}
