import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// One widget's settings, shown in the Shelf's inspector (R13 §4.2): the
/// manifest's own `settings[]` (string / integer / boolean / enum /
/// directory), its look, its menu bar item, and what it is.
///
/// Changes apply as they are made — there is no Save. Each change is one
/// step on the window's undo stack, so ⌘Z takes it back.
struct WidgetSettingsView: View {
    let widget: LoadedWidget
    @ObservedObject var runtime: WidgetRuntime
    /// Shelf actions that need a confirmation the Shelf owns.
    var onDuplicate: (() -> Void)?
    var onRemove: (() -> Void)?
    /// Observed so an open pane follows a change to the app-wide menu bar
    /// style: its preview and the values its setters compare against both
    /// include it.
    @ObservedObject private var appPrefs: AppPrefs
    @ObservedObject private var widgetPrefs: WidgetPrefs
    /// Watched so the chip preview follows the readings.
    @ObservedObject private var menuBarStore: MenuBarStatusStore
    @Environment(\.dismiss) private var dismiss

    init(
        widget: LoadedWidget,
        runtime: WidgetRuntime,
        initialTab: MenuBarSettingsTab = .look,
        page: InspectorTab = .general,
        onDuplicate: (() -> Void)? = nil,
        onRemove: (() -> Void)? = nil
    ) {
        self.widget = widget
        self.runtime = runtime
        self.onDuplicate = onDuplicate
        self.onRemove = onRemove
        _menuBarTab = State(initialValue: initialTab)
        _page = State(initialValue: page)
        _appPrefs = ObservedObject(wrappedValue: runtime.appPrefs)
        _widgetPrefs = ObservedObject(wrappedValue: runtime.prefs)
        _menuBarStore = ObservedObject(wrappedValue: runtime.menuBar)
    }

    /// The inspector's four pages.
    enum InspectorTab: String, CaseIterable, Identifiable {
        case general, look, menuBar, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return String(localized: "General", comment: "Widget inspector tab")
            case .look: return String(localized: "Look", comment: "Widget inspector tab: appearance")
            case .menuBar: return String(localized: "Menu Bar", comment: "Widget inspector tab")
            case .about: return String(localized: "About", comment: "Widget inspector tab")
            }
        }
    }

    @State private var page: InspectorTab
    @Environment(\.undoManager) private var undoManager
    /// What is saved, so a change can be told apart from a reload and undone.
    @State private var committed: Snapshot?
    @State private var pendingCommit: Task<Void, Never>?
    @State private var newPageName = ""
    @State private var askingForNewPage = false

    /// Everything the settings pane edits through its drafts.
    private struct Snapshot: Equatable {
        var values: [String: JSONValue]
        var appearance: WidgetAppearance
        var menuBar: MenuBarPlacement
    }

    @State private var values: [String: JSONValue] = [:]
    @State private var hostDirectoryKeys: Set<String> = []
    /// The theming override being edited (R12). Loaded from the effective
    /// appearance so the controls reflect the widget's current look.
    @State private var appearanceDraft = WidgetAppearance()
    /// Menu-bar promotion being edited.
    @State private var menuBarDraft = MenuBarPlacement(enabled: false)
    /// The placement as the pane opened, so Save leaves alone a placement
    /// that was changed elsewhere (App Settings' "Use These for All") while
    /// this pane never touched it.
    @State private var menuBarLoaded = MenuBarPlacement(enabled: false)
    @State private var menuBarTab: MenuBarSettingsTab
    /// This Mac's sensors, for a setting with `optionsSource: system.sensors`.
    @State private var sensorOptions: [SensorReading] = []
    /// Whether the click target resolves; nil with no target.
    @State private var clickTargetResolves: Bool?
    @State private var warningText = ""
    @State private var dangerText = ""
    @State private var showWhenText = ""
    /// Height of the scrolling settings area: the inspector's full height.
    /// A variable only so the screenshot test can render the whole pane.
    static var scrollMaxHeight: CGFloat = .infinity

    /// Titles in the app's language; keys and stored option values unchanged.
    private var entries: [Manifest.Setting] {
        let settings = (widget.manifest.settings ?? []).filter { $0.key != nil }
        return widget.manifest.localization()?.settings(settings) ?? settings
    }

    /// The widget's author default (manifest appearance over neutral). Editing
    /// the controls back to this is treated as "no override".
    private var authorBase: WidgetAppearance {
        WidgetPrefs.baseAppearance(for: widget.manifest)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Picker("Section", selection: $page) {
                ForEach(InspectorTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Widget settings section")
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    // The label column for LabeledContent rows. Not on the Menu
                    // Bar page: its grid has its own label column, and a radio
                    // group draws its options through this style too.
                    switch page {
                    case .general: generalPage.labeledContentStyle(InspectorLabeledContentStyle())
                    case .look: appearanceSection.labeledContentStyle(InspectorLabeledContentStyle())
                    case .menuBar: menuBarSection
                    case .about: aboutPage
                    }
                }
                .padding(Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                // One kind of switch on every page: label left, switch right.
                .toggleStyle(InspectorSwitchToggleStyle())
            }
            .frame(maxHeight: Self.scrollMaxHeight)
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear(perform: load)
        .onDisappear(perform: flush)
        // BarShelf is quitting or updating: save, without running the widget again.
        .onReceive(NotificationCenter.default.publisher(for: .saveChangedSettings)) { _ in
            pendingCommit?.cancel()
            commit(refreshing: false)
        }
        .onChange(of: snapshot) { scheduleCommit() }
        // An undo or redo saved these settings without this view: show them.
        .onReceive(NotificationCenter.default.publisher(for: .widgetSettingsDidChange)) { note in
            guard note.object as? String == widget.id else { return }
            pendingCommit?.cancel()
            pendingCommit = nil
            load()
        }
        // ⌘Z right after typing: save the edit first, so the undo takes back
        // that edit rather than the one before it.
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerWillUndoChange)) { note in
            guard note.object as? UndoManager === undoManager, pendingCommit != nil else { return }
            flush()
        }
        .alert("New Page", isPresented: $askingForNewPage) {
            TextField("Page name", text: $newPageName)
            Button("Move") {
                let name = newPageName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                        runtime.moveWidget(id: widget.id, toGroup: name)
                    }
                }
                newPageName = ""
            }
            Button("Cancel", role: .cancel) { newPageName = "" }
        } message: {
            Text("Move \(widget.displayName) to a new page.")
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.xs) {
            WidgetMark(widget: widget, runtime: runtime, size: 28)
            Text(widget.displayName).font(.headline)
        }
        .padding(Spacing.m)
        .accessibilityElement(children: .combine)
    }

    // MARK: - General

    @ViewBuilder
    private var generalPage: some View {
        let isEnabled = !runtime.prefs.isDisabled(widget.id)
        Toggle(isOn: Binding(
            get: { isEnabled },
            set: { show in
                runtime.changeLayout((show ? String(localized: "Show Widget") : String(localized: "Turn Off Widget")), undoManager: undoManager) {
                    runtime.setWidgetDisabled(widget.id, !show)
                }
            }
        )) {
            // Off stops the widget everywhere — popup, menu bar, desktop —
            // not just on the shelf, so the switch says so.
            Text("Widget On", comment: "Inspector switch that turns a widget on or off everywhere")
        }
        if !isEnabled {
            settingsHint(String(localized: "Turned off: it doesn't refresh and isn't in the popup."))
        }

        // A place widget's city is the one thing everyone sets: first, above
        // the page, size and timing every widget shares. Setting it by hand
        // stays below, with the widget's other options.
        if let placeEntry = Self.placeSearchEntry(entries) {
            placeSearch(placeEntry, coordinates: entries.filter { Self.isCoordinate($0) })
            Divider()
        }

        LabeledContent("Page") {
            Picker("Page", selection: Binding(
                get: { runtime.effectiveGroup(for: widget.id) },
                set: { value in
                    if value == Self.newPageTag { askingForNewPage = true } else {
                        runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                            runtime.moveWidget(id: widget.id, toGroup: value)
                        }
                    }
                }
            )) {
                ForEach(pageOptions, id: \.self) { Text(PageName.label($0)).tag($0) }
                Divider()
                Text("New Page…").tag(Self.newPageTag)
            }
            .labelsHidden()
            .fixedSize()
        }

        LabeledContent("Size") {
            Picker("Size", selection: Binding(
                get: { runtime.effectiveSize(for: widget.id).uppercased() },
                set: { size in
                    runtime.changeLayout(String(localized: "Change Size"), undoManager: undoManager) {
                        runtime.resizeWidget(id: widget.id, toSize: size == widget.size.uppercased() ? nil : size)
                    }
                }
            )) {
                ForEach(["XS", "S", "M", "L"], id: \.self) { code in
                    Text(LayoutSizeName.name(code)).tag(code)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
        columnHint(LayoutSizeName.description(runtime.effectiveSize(for: widget.id)))

        if widget.manifest.refresh?.popupOnly != true {
            LabeledContent("Update interval") {
                Picker("Update interval", selection: Binding(
                    get: { widgetPrefs.refreshIntervals[widget.id].map { max($0, SchedulePolicy.minForegroundIntervalSec) } ?? 0 },
                    set: { seconds in
                        runtime.prefs.setRefreshInterval(seconds == 0 ? nil : seconds, for: widget.id)
                        runtime.syncMenuBar()
                    }
                )) {
                    Text(widgetIntervalTitle).tag(0.0)
                    ForEach(Self.intervalOptions(current: runtime.prefs.refreshIntervals[widget.id], minimum: SchedulePolicy.minForegroundIntervalSec), id: \.self) { seconds in
                        Text(Self.intervalTitle(seconds)).tag(seconds)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if let seconds = effectiveDisplayedInterval(promoted: false) {
                columnHint(String(localized: "While its page is open in the popup: \(Self.intervalTitle(seconds).lowercased())."))
            }
            columnHint(String(localized: "Slower updates use less battery. Background and energy-saving rules still apply. A menu bar interval overrides this choice while promoted."))
        }

        if widget.isSensitive {
            // Said, so a widget that used to be on the desktop is not
            // simply missing from the list.
            settingsHint(String(localized: "Not offered as a desktop widget: what it shows is private (reminder titles, vault items, what a saved password unlocks), and the desktop is visible to anyone at this Mac. Its readings are not kept on disk either."))
        } else if widget.manifest.desktop?.offer != false {
            DisclosureGroup("Desktop widget updates") {
                Text("Desktop widgets show BarShelf’s last result. Placing one on the desktop does not keep its source running. Open its page in the popup or use Refresh to update it. To keep updating while the popup is closed, show the source in the menu bar or Dock while BarShelf runs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Divider()

        if entries.isEmpty {
            Text("This widget has no options of its own.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            let coordinates = entries.filter { Self.isCoordinate($0) }
            let placeEntry = Self.placeSearchEntry(entries)
            // A row's label is offered under what it follows ("Custom name"):
            // the app chooser, the folder, the website.
            let appLabels = Set(entries.compactMap { Self.followedLabelKey(of: $0, in: entries) })
            ForEach(entries.filter {
                !Self.isCoordinate($0) && $0.key != placeEntry?.key && !appLabels.contains($0.key ?? "")
            }, id: \.key) { entry in
                row(for: entry, key: entry.key ?? "")
            }
            // Raw latitude and longitude are rarely what anyone edits, and
            // two bare number fields read as a form to fill in. Kept, under
            // a disclosure that says what they are; with a place search, the
            // place's name too, so it can all be set by hand offline.
            if !coordinates.isEmpty {
                DisclosureGroup(placeEntry == nil ? "Exact location (latitude and longitude)" : "Set by hand (name, latitude and longitude)") {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let placeEntry, let key = placeEntry.key {
                            row(for: placeEntry, key: key)
                        }
                        ForEach(coordinates, id: \.key) { entry in
                            row(for: entry, key: entry.key ?? "")
                        }
                        settingsHint(String(localized: "Decimal degrees, as a map app shows them for a place: Seoul is 37.57, 126.98. South and west are negative."))
                    }
                    .padding(.top, Spacing.xxs)
                }
                .font(.callout)
            }
        }
    }

    /// The City row: search by name, which fills the name and coordinates.
    private func placeSearch(_ entry: Manifest.Setting, coordinates: [Manifest.Setting]) -> some View {
        let key = entry.key ?? Self.placeKey
        // Shown as the card shows it: a default place in the app's language.
        let shown = runtime.prefs.displaySettings(for: widget.manifest, widgetID: widget.id).objectValue?[key]
        let current = values[key] == entry.defaultValue ? shown?.stringValue : values[key]?.stringValue
        return PlaceSearchField(current: current ?? "") { place in
            values = Self.applying(place, to: values, placeKey: key, coordinates: coordinates)
        }
    }

    static let placeKey = "place"

    /// The text setting that labels a row opening what `entry` names (an
    /// app chooser, a folder, a website address): its `labelKey`, when
    /// that names another text setting of the widget. Unset, the label
    /// follows the app, folder or site (`WidgetPrefs.followedName`).
    static func followedLabelKey(of entry: Manifest.Setting, in entries: [Manifest.Setting]) -> String? {
        let followable = entry.looksUpApp || entry.type == "directory"
            || ((entry.type == nil || entry.type == "string") && entry.lookup == nil)
        guard followable, let labelKey = entry.labelKey, labelKey != entry.key,
              let label = entries.first(where: { $0.key == labelKey }),
              label.type == nil || label.type == "string", !label.looksUpApp else { return nil }
        return labelKey
    }

    /// Whether a save gives a place widget its location: it changed a
    /// coordinate, and latitude and longitude now form a valid pair.
    static func answersPlacePrompt(
        patch: [String: JSONValue?], values: [String: JSONValue], settings: [Manifest.Setting]
    ) -> Bool {
        let coordinates = settings.filter(isCoordinate).compactMap(\.key)
        guard placeSearchEntry(settings) != nil, coordinates.contains(where: { patch.keys.contains($0) }) else { return false }
        func degrees(_ keys: Set<String>) -> Double? {
            guard let key = coordinates.first(where: { keys.contains($0.lowercased()) }) else { return nil }
            switch values[key] {
            case .number(let number)?: return number
            case .string(let text)?: return Double(text.trimmingCharacters(in: .whitespaces))
            default: return nil
            }
        }
        guard let latitude = degrees(["lat", "latitude"]), let longitude = degrees(["lon", "lng", "longitude"]) else {
            return false
        }
        return (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    /// The setting a place search fills: one that opts in with
    /// `lookup: "place"`, beside a latitude and a longitude to fill too.
    static func placeSearchEntry(_ entries: [Manifest.Setting]) -> Manifest.Setting? {
        let keys = Set(entries.filter(isCoordinate).compactMap { $0.key?.lowercased() })
        guard !keys.isDisjoint(with: ["lat", "latitude"]),
              !keys.isDisjoint(with: ["lon", "lng", "longitude"]) else { return nil }
        return entries.first { $0.looksUpPlace && $0.key != nil }
    }

    /// `values` with a picked place written in: its name, and its
    /// coordinates in whatever form each coordinate setting takes.
    static func applying(
        _ place: GeocodedPlace, to values: [String: JSONValue], placeKey: String = placeKey,
        coordinates: [Manifest.Setting]
    ) -> [String: JSONValue] {
        var values = values
        values[placeKey] = .string(place.name)
        for entry in coordinates {
            guard let key = entry.key else { continue }
            let isLatitude = ["lat", "latitude"].contains(key.lowercased())
            let degrees = isLatitude ? place.latitude : place.longitude
            let text = isLatitude ? place.latitudeText : place.longitudeText
            values[key] = entry.type == "number" ? .number(Double(text) ?? degrees) : .string(text)
        }
        return values
    }

    /// A latitude or longitude setting, by its key.
    static func isCoordinate(_ entry: Manifest.Setting) -> Bool {
        guard entry.type == nil || entry.type == "string" || entry.type == "number" || entry.type == "integer" else { return false }
        return ["lat", "lon", "lng", "latitude", "longitude"].contains((entry.key ?? "").lowercased())
    }

    private static let newPageTag = "\u{0}new-page"

    private var pageOptions: [String] {
        var options = Set(runtime.allGroups)
        options.insert(runtime.effectiveGroup(for: widget.id))
        return options.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - About

    @ViewBuilder
    private var aboutPage: some View {
        let info = widget.packageInfo
        LabeledContent("Version", value: info.version ?? "–")
        LabeledContent("Identifier") {
            Text(widget.id).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
        if let description = info.description, !description.isEmpty {
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Divider()

        let lines = WidgetPermissionSummary.lines(for: widget.manifest)
        if lines.isEmpty {
            Label("Needs no permissions", systemImage: "checkmark.shield")
                .foregroundStyle(.secondary)
        } else {
            Text("Permissions").font(.headline)
            ForEach(lines, id: \.self) { line in
                Label(line.text, systemImage: line.symbol).font(.callout)
            }
            HStack {
                switch runtime.permissionState(for: widget) {
                case .allowed:
                    Text("Allowed").foregroundStyle(StatusTone.success.color)
                    Spacer()
                    Button("Revoke") { runtime.revokePermissions(widgetID: widget.id) }
                case .denied:
                    Text("Denied").foregroundStyle(StatusTone.critical.color)
                    Spacer()
                    Button("Allow") { runtime.approvePermissions(widgetID: widget.id) }
                case .notAsked:
                    Text("Waiting for you").foregroundStyle(StatusTone.warning.color)
                    Spacer()
                    Button("Deny") { runtime.denyPermissions(widgetID: widget.id) }
                    Button("Allow") { runtime.approvePermissions(widgetID: widget.id) }
                case .notNeeded:
                    EmptyView()
                }
            }
        }

        Divider()

        HStack {
            Button("Show in Finder") {
                if let url = runtime.widgetDirectory(for: widget.id) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            if let onDuplicate {
                Button("Duplicate…", action: onDuplicate)
                    .help("Add a second copy with its own settings")
            }
            Spacer()
            if let onRemove {
                Button("Remove…", role: .destructive, action: onRemove)
            }
        }
    }

    // MARK: - Applying changes

    private var snapshot: Snapshot {
        Snapshot(values: values, appearance: appearanceDraft, menuBar: menuBarDraft)
    }

    private func load() {
        if widget.manifest.entry.kind == "workflow",
           let url = try? WidgetEntryResolver.resolve(directory: widget.directory, main: widget.manifest.entry.main, defaultName: "workflow.json"),
           let data = try? Data(contentsOf: url), let workflow = try? WorkflowDefinition.decode(from: data) {
            hostDirectoryKeys = DirectorySettingPolicy.constrainedKeys(in: workflow)
        } else {
            hostDirectoryKeys = []
        }
        values = runtime.prefs.effectiveSettings(
            for: widget.manifest, widgetID: widget.id
        ).objectValue ?? [:]
        appearanceDraft = runtime.prefs.effectiveAppearance(
            for: widget.manifest, widgetID: widget.id
        )
        menuBarDraft = runtime.prefs.menuBarPlacement(
            for: widget.manifest, widgetID: widget.id
        )
        menuBarLoaded = menuBarDraft
        committed = snapshot
        loadDynamicOptions()
        syncAlertTexts()
        clickTargetResolves = menuBarDraft.clickTarget.map { StatusItemController.clickTargetURL($0) != nil }
    }

    /// Typing in a field should not run the widget once per keystroke; the
    /// change lands a moment after the last one.
    private func scheduleCommit() {
        pendingCommit?.cancel()
        pendingCommit = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            commit()
        }
    }

    private func flush() {
        pendingCommit?.cancel()
        pendingCommit = nil
        commit()
    }

    private func commit(refreshing: Bool = true) {
        pendingCommit = nil
        guard let previous = committed, previous != snapshot else { return }
        var current = snapshot
        current.values = DirectorySettingPolicy.saving(current.values, over: previous.values,
            settings: entries.filter { hostDirectoryKeys.contains($0.key ?? "") },
            roots: widget.manifest.permissions?.readPaths ?? [])
        guard current != previous else { return }
        Self.apply(current, over: previous, widget: widget, runtime: runtime, undoManager: undoManager,
                   refreshing: refreshing)
        menuBarLoaded = current.menuBar
        committed = current
    }

    /// Saves `current` where it differs from `previous` and registers the
    /// step that takes it back. Static, and working from the stored values
    /// rather than this view's drafts: an undo can run after the inspector
    /// has moved on to another widget or closed, when no view is left to
    /// hold the drafts. A view still showing the widget reloads from the
    /// notification.
    private static func apply(
        _ current: Snapshot, over previous: Snapshot,
        widget: LoadedWidget, runtime: WidgetRuntime, undoManager: UndoManager?,
        announce: Bool = false, refreshing: Bool = true
    ) {
        persist(current, over: previous, widget: widget, runtime: runtime)
        if refreshing { runtime.refresh(widgetID: widget.id) }
        if announce {
            NotificationCenter.default.post(name: .widgetSettingsDidChange, object: widget.id)
        }
        guard let undoManager else { return }
        // Registered during an undo, this becomes the redo, and vice versa.
        undoManager.registerUndo(withTarget: UndoAnchor.shared) { _ in
            apply(previous, over: current, widget: widget, runtime: runtime,
                  undoManager: undoManager, announce: true)
        }
        undoManager.setActionName(String(localized: "Change \(widget.displayName)"))
    }

    /// The label a picker shows for a stored option value.
    ///
    /// Falls back to the value itself, including when `optionTitles` is the
    /// wrong length — a manifest that miscounts should look unpolished, not
    /// put the wrong name on the wrong choice.
    static func optionTitle(_ option: String, in entry: Manifest.Setting) -> String {
        guard let options = entry.options,
              let titles = entry.optionTitles,
              titles.count == options.count,
              let index = options.firstIndex(of: option)
        else { return option }
        let title = titles[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? option : title
    }

    private static func persist(
        _ current: Snapshot, over previous: Snapshot, widget: LoadedWidget, runtime: WidgetRuntime
    ) {
        if current.values != previous.values {
            let settings = widget.manifest.settings ?? []
            let patch = settingsPatch(from: previous.values, to: current.values, settings: settings)
            runtime.prefs.setSettings(widgetID: widget.id, patch)
            // Coordinates typed by hand answer the card's city question too,
            // once they make a valid pair: its permission step comes next.
            if runtime.prefs.needsPlace(widget.id),
               answersPlacePrompt(patch: patch, values: current.values, settings: settings) {
                runtime.prefs.settlePlacePrompt(widget.id)
            }
        }
        if current.appearance != previous.appearance {
            // Editing everything back to the author default clears the override.
            let base = WidgetPrefs.baseAppearance(for: widget.manifest)
            runtime.prefs.setAppearanceOverride(
                current.appearance == base ? nil : current.appearance, for: widget.id
            )
        }
        if current.menuBar != previous.menuBar {
            // Only the fields this pane changed, laid over what is stored now:
            // the item may have been switched on or off from the popup while
            // the inspector was open, and that must survive an edit here.
            var placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id)
            placement.adopt(changesFrom: previous.menuBar, to: current.menuBar)
            // Storing a placement that matches the default would pin the
            // widget away from it forever.
            let menuBarBase = MenuBarPolicy.resolvedPlacement(
                stored: nil, statusItem: widget.manifest.statusItem
            )
            runtime.setMenuBarPlacement(placement == menuBarBase ? nil : placement, for: widget.id)
        }
    }

    /// What changed between two drafts, as one write: integer min/max
    /// enforced on what is stored (not on the field, so typing "1" on the
    /// way to "15" is not rewritten), and a value equal to the manifest's
    /// default stored as no override, so undoing back to a default leaves
    /// nothing behind.
    static func settingsPatch(
        from previous: [String: JSONValue], to current: [String: JSONValue], settings: [Manifest.Setting]
    ) -> [String: JSONValue?] {
        var patch: [String: JSONValue?] = [:]
        for entry in settings {
            guard let key = entry.key, current[key] != previous[key] else { continue }
            var value = current[key]
            if entry.type == "integer", let number = value?.numberValue {
                value = .number(clampedInteger(number, entry: entry))
            }
            patch[key] = .some(value == entry.defaultValue ? nil : value)
        }
        return patch
    }

    // MARK: - Menu bar section

    private var previewLayout: MenuBarEntryLayout {
        Self.menuBarPreviewLayout(widget: widget, draft: menuBarDraft)
    }

    static func menuBarPreviewLayout(widget: LoadedWidget, draft: MenuBarPlacement) -> MenuBarEntryLayout {
        MenuBarPolicy.entryLayout(statusItem: widget.manifest.statusItem, placement: draft) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
    }

    /// The widget last rendered without any status text, so promoting it would
    /// show nothing (or the icon alone) — worth saying before the user does it.
    private var publishesNoStatusText: Bool {
        let snapshot = runtime.snapshots[widget.id]
        // A metrics-only widget (Network) publishes no label but still draws.
        return snapshot?.updatedAt != nil && snapshot?.statusLabel == nil
            && (snapshot?.statusMetrics ?? []).isEmpty
    }

    /// What the menu bar will draw for the settings as they stand.
    ///
    /// Built from the draft rather than from what is currently on the bar, so
    /// the preview moves as the controls do — including before Save.
    private var previewEntry: MenuBarEntry {
        Self.menuBarPreviewEntry(
            widget: widget, snapshot: runtime.snapshots[widget.id], draft: menuBarDraft,
            globalPresentation: globalPresentation, history: runtime.menuBarHistory[widget.id]
        )
    }

    /// `previewEntry` from explicit inputs, so a test can pin what it draws.
    ///
    /// The menu bar's own entry for the draft, but for what makes it a
    /// preview: a stand-in for a reading that is not there yet, an example
    /// chart, and neither the dimming of an old reading nor a tooltip.
    static func menuBarPreviewEntry(
        widget: LoadedWidget, snapshot: WidgetSnapshot?, draft menuBarDraft: MenuBarPlacement,
        globalPresentation: MenuBarPresentation?, history own: MenuBarChartHistory?
    ) -> MenuBarEntry {
        // The preview intentionally goes through the production builder. A
        // draft is still only local state, but it must answer the same
        // questions as the status item will after Save.
        let built = MenuBarPolicy.buildEntry(MenuBarEntryInputs(
            widgetID: widget.id,
            name: widget.displayName,
            manifestIcon: widget.manifest.icon,
            statusItem: widget.manifest.statusItem,
            placement: menuBarDraft,
            globalPresentation: globalPresentation,
            snapshot: snapshot,
            isStale: false,
            tooltip: nil,
            // A widget that has never run has nothing to show, so the preview
            // stands in rather than rendering an empty box.
            placeholderLabel: "42%",
            isSymbolName: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        ))
        var applied = built.entry
        // Only what the bar will draw: an item of its own with a numeric
        // reading. Its own history when it has some; otherwise an example
        // shape, so choosing a chart shows what it looks like at once.
        if built.wantsChart, let sample = MenuBarPolicy.chartSample(applied) {
            let history = own.map { $0.values.count >= 2 && $0.series == sample.key ? $0 : nil } ?? nil
            let scale = sample.scale ?? max(sample.value * 1.5, 1)
            applied = MenuBarPolicy.applyingChart(applied, history: history ?? MenuBarChartHistory(
                series: sample.key, scale: sample.scale,
                values: exampleChart.map { $0 * scale } + [sample.value]
            ))
        }
        return applied
    }

    private var effectiveStyle: MenuBarStyle { previewLayout.style }

    private var usesOwnItem: Bool { previewLayout.separate }

    /// The menu bar shows widgets as chips: what an item shares, its text
    /// and its graph do not apply; its icon, colour, alerts and click do.
    private var isCluster: Bool { appPrefs.preferences.menuBarLayout == .cluster }

    /// The cluster as it stands, with this widget's chip showing the icon
    /// being edited; added at the end when it is not there yet and there is
    /// room. Its live entry is kept otherwise, profiles and all.
    private var previewChips: [ClusterChip] {
        var entries = menuBarStore.entries.filter { !$0.isEmpty }
        if let index = entries.firstIndex(where: { $0.widgetID == widget.id }) {
            entries[index].iconOverride = MenuBarPolicy.normalizedIcon(menuBarDraft.icon)
        } else if MenuBarPolicy.promoted(entries).count < MenuBarPolicy.maxEntries {
            entries.append(previewEntry)
        }
        return MenuBarClusterPolicy.chips(from: entries) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
    }

    private var menuBarSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs + Spacing.hair) {
            // No heading: the tab above already says "Menu Bar".
            Toggle("Show in the menu bar", isOn: Binding(
                get: { menuBarDraft.enabled },
                set: { menuBarDraft.enabled = $0 }
            ))

            if menuBarDraft.enabled {
                if isCluster {
                    let chips = previewChips
                    if let focus = chips.firstIndex(where: { $0.widgetID == widget.id }) {
                        // Top: the chips carry captions under them.
                        previewRow(alignment: .top) {
                            ClusterSettingsPreview(
                                chips: chips,
                                color: { runtime.chipColor(for: $0.widgetID) ?? .controlAccentColor },
                                markSymbol: appPrefs.preferences.menuBarSymbol,
                                focusIndex: focus,
                                look: appPrefs.preferences.menuBarChips
                            )
                        }
                    } else {
                        previewRow(alignment: .top) {
                            settingsHint(String(localized: "Not shown: at most \(MenuBarPolicy.maxEntries) widgets fit. Turn another off to make room."))
                        }
                    }
                } else {
                    menuBarPreview
                }
                menuBarControls
                // The one thing worth saying at the bottom rather than beside
                // a control, because it is about the widget, not a setting.
                // In the label column's content edge, like every hint above.
                if publishesNoStatusText {
                    columnHint(String(localized: "This widget has no value to show in the menu bar, so only its icon appears."))
                } else {
                    columnHint(String(localized: "It keeps refreshing while the popup is closed. At most \(MenuBarPolicy.maxEntries) widgets are shown."))
                }
            }
        }
    }

    /// The width of the short text fields on the Menu Bar page.
    private static let fieldWidth: CGFloat = 150

    /// Appearance for this widget. Arrangement lives on the Menu Bar page.
    @ViewBuilder
    private var clusterLookRows: some View {
        GridRow {
            settingsRowLabel("Icon")
            VStack(alignment: .leading, spacing: Spacing.stack) {
                MenuBarIconPicker(icon: $menuBarDraft.icon)
                settingsHint(String(localized: "If the widget has several chips, only the first icon changes."))
            }
        }
        GridRow {
            settingsRowLabel("Chip color")
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ChipColorMenu(accent: appearanceDraft.accent, widgetName: widget.displayName) {
                    appearanceDraft.accent = $0
                }
                settingsHint(ChipColorMenu.hint(for: appearanceDraft.accent))
            }
        }
    }

    /// The item as it will appear, drawn by the menu bar's own renderer.
    /// "Preview" and what it shows, for the item and for the chips alike.
    private func previewRow<Content: View>(
        alignment: VerticalAlignment = .center, @ViewBuilder _ content: () -> Content
    ) -> some View {
        HStack(alignment: alignment, spacing: Spacing.xs) {
            settingsRowLabel("Preview")
            VStack(alignment: .leading, spacing: Spacing.stack) {
                content()
                Button("Arrange in Menu Bar…") {
                    flush()
                    HubWindowController.shared.show(runtime: runtime, tab: .menuBar)
                }
                .controlSize(.small)
            }
        }
    }

    private var menuBarPreview: some View {
        previewRow(alignment: .top) {
            let image = MenuBarController.previewImage(for: previewEntry)
            Image(nsImage: image)
                .renderingMode(image.isTemplate ? .template : .original)
                .padding(.horizontal, Spacing.stack)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(Fill.card)
                )
        }
    }

    /// One row per question, each with its own heading — the controls used to
    /// be two unlabelled radio groups in a row, which gave four buttons and no
    /// way to tell which question either pair answered.
    private var menuBarControls: some View {
        VStack(alignment: .leading, spacing: Spacing.xs + Spacing.hair) {
            // Fourteen rows in one column had become a wall; three questions —
            // how it looks, what it reads, what it does — each get a tab.
            Picker("", selection: $menuBarTab) {
                ForEach(MenuBarSettingsTab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Menu bar settings")
            .frame(width: 260)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 10) {
                switch menuBarTab {
                case .look where isCluster:
                    clusterLookRows
                case .look:
                    GridRow {
                        settingsRowLabel("Layout")
                        Picker("Layout", selection: Binding(
                            get: { effectiveStyle },
                            set: { menuBarDraft.style = $0 }
                        )) {
                            ForEach(MenuBarStyle.allCases, id: \.self) { style in
                                Text(style.displayTitle).tag(style)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }

                    if effectiveStyle != .metrics {
                        GridRow {
                            settingsRowLabel("Label")
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                // Same three-state problem the icon has: "" is no
                                // label, nil is the widget's own, and a text field
                                // cannot say which an empty box means. The switch
                                // says it; the field shows only while it is on.
                                Toggle("Show a label", isOn: Binding(
                                    get: { menuBarDraft.label != "" },
                                    set: { menuBarDraft.label = $0 ? nil : "" }
                                ))
                                if menuBarDraft.label != "" {
                                    TextField("the widget's own", text: Binding(
                                        get: { menuBarDraft.label ?? "" },
                                        set: { menuBarDraft.label = $0.isEmpty ? nil : $0 }
                                    ))
                                    .frame(width: Self.fieldWidth)
                                    .accessibilityLabel("Label text")
                                }
                                settingsHint(
                                    effectiveStyle == .stacked
                                    ? String(localized: "Drawn above the value. Empty uses the widget's own.")
                                    : String(localized: "Drawn before the value. Empty uses the widget's own.")
                                )
                            }
                        }
                    }

                    GridRow {
                        settingsRowLabel("Icon")
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            // "" means no icon, nil means the widget's own.
                            Toggle("Show an icon", isOn: Binding(
                                get: { menuBarDraft.icon != "" },
                                set: { menuBarDraft.icon = $0 ? nil : "" }
                            ))
                            if menuBarDraft.icon != "" {
                                MenuBarIconPicker(icon: $menuBarDraft.icon)
                            }
                        }
                    }

                    GridRow {
                        settingsRowLabel("Width")
                        styleControls.width
                    }

                    GridRow {
                        settingsRowLabel("Text")
                        styleControls.textSize
                    }

                    GridRow {
                        settingsRowLabel("Graph")
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Picker("Graph", selection: Binding(
                                get: { shownPresentation.effectiveChart },
                                set: { value in
                                    let inherited = inheritedPresentation.effectiveChart
                                    setPresentation { $0.chart = value == inherited ? nil : value }
                                }
                            )) {
                                Text("None").tag(MenuBarChart.none)
                                Text("Line").tag(MenuBarChart.line)
                                Text("Bars").tag(MenuBarChart.bars)
                                Text("Gauge").tag(MenuBarChart.gauge)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 240)
                            settingsHint(usesOwnItem
                                ? String(localized: "Drawn from the item's first reading as it refreshes. Percentages use 0–100; anything else scales to its recent peak.")
                                : String(localized: "A graph needs the item's own place in the menu bar; sharing the BarShelf icon, it shows text only."))
                        }
                    }

                    GridRow {
                        settingsRowLabel("Color")
                        styleControls.color
                    }

                    // Rarely changed once set: folded away so the tab
                    // opens on the choices people make.
                    GridRow {
                        settingsRowLabel("")
                        DisclosureGroup("More text options") {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                styleControls.textFine
                                styleShortcuts
                            }
                            .padding(.top, Spacing.xxs)
                        }
                        .font(.callout)
                    }

                case .readings:
                    // Computed once per render; each resolves the whole
                    // presentation.
                    let judged = thresholdMetrics
                    let rows = editableMetricRows
                    if !judged.isEmpty || menuBarDraft.presentation?.hasThresholds == true
                        || menuBarDraft.presentation?.showWhen != nil {
                        GridRow {
                            settingsRowLabel("Alerts")
                            thresholdControls
                        }
                    }

                    if !rows.isEmpty {
                        GridRow {
                            settingsRowLabel("Metrics")
                            metricPresentationControls
                        }
                    }

                    if judged.isEmpty, rows.isEmpty,
                       menuBarDraft.presentation?.hasThresholds != true,
                       menuBarDraft.presentation?.showWhen == nil {
                        GridRow {
                            settingsRowLabel("")
                            // No snapshot is "not yet", not "never".
                            settingsHint(runtime.snapshots[widget.id]?.statusMetrics == nil
                                ? String(localized: "No reading yet. Once the widget refreshes, its alerts and rows can be set here.")
                                : String(localized: "This widget has no numeric readings to set alerts or row options for."))
                        }
                    }
                    if !rows.isEmpty, effectiveStyle != .metrics, !isCluster {
                        GridRow {
                            settingsRowLabel("")
                            settingsHint(String(localized: "Per-row labels, colors and order appear with the Two metric rows layout, on the Display tab."))
                        }
                    }
                case .behavior:
                    GridRow {
                        settingsRowLabel("Click")
                        clickControls
                    }

                    GridRow {
                        settingsRowLabel("Update")
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Picker("Update interval", selection: intervalBinding) {
                                Text(menuBarInheritedIntervalTitle).tag(0.0)
                                Divider()
                                ForEach(Self.intervalOptions(current: menuBarDraft.interval), id: \.self) { seconds in
                                    Text(Self.intervalTitle(seconds)).tag(seconds)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 180)
                            if let seconds = effectiveDisplayedInterval(promoted: true) {
                                settingsHint(String(localized: "Effective interval: \(Self.intervalTitle(seconds).lowercased())."))
                            }
                            settingsHint(String(localized: "How often this item refreshes while it is in the menu bar. Slower is lighter on battery."))
                        }
                    }

                }
                // Resets only what this tab shows: a button on Behavior must
                // not quietly wipe the graph and alerts set on the others.
                if tabHasChoices(menuBarTab) {
                    GridRow {
                        settingsRowLabel("")
                        Button("Reset \(menuBarTab.title)") { resetTab(menuBarTab) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    /// All layouts can render structured readings. Row-specific controls only
    /// affect the dedicated metric-row layout.
    @ViewBuilder
    private var metricPresentationControls: some View {
        let rows = editableMetricRows
        if rows.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.stack) {
                settingsHint(String(localized: "This widget has no metric rows to customize yet."))
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                metricFormatControls(rows.map(\.metric))
                if effectiveStyle == .metrics {
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.element.key) { offset, row in
                        metricRow(row.metric, key: row.key, at: offset, rows: rows)
                    }
                }
            }
        }
    }

    /// Keep fallback `row:n` keys attached to the original payload position.
    /// The visible editor then follows a stored order without changing what a
    /// later refresh means by an id-less row.
    private var editableMetricRows: [(key: String, metric: StatusMetric)] {
        let snapshot = runtime.snapshots[widget.id]
        let source = MenuBarPolicy.normalizedMetrics(snapshot?.statusMetrics ?? [])
        let rows = zip(MenuBarPolicy.metricKeys(source), source).enumerated().map { index, pair in
            (key: pair.0, metric: pair.1, sourceIndex: index)
        }
        // The order the bar will actually use — the user's, else the render's,
        // else the manifest's — so the editor and its arrows match the bar.
        let resolved = MenuBarPolicy.resolvedPresentation(
            user: menuBarDraft.presentation,
            global: globalPresentation,
            live: snapshot?.statusPresentation,
            manifest: MenuBarPolicy.effectiveStatusItem(widget.manifest.statusItem).presentation
        )
        let ranks = MenuBarPolicy.orderRanks(resolved.metricOrder ?? [])
        return rows.sorted { lhs, rhs in
            let leftRank = ranks[lhs.key] ?? Int.max
            let rightRank = ranks[rhs.key] ?? Int.max
            return leftRank == rightRank ? lhs.sourceIndex < rhs.sourceIndex : leftRank < rightRank
        }.map { (key: $0.key, metric: $0.metric) }
    }

    private func metricFormatControls(_ metrics: [StatusMetric]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.stack) {
            Toggle("Show values", isOn: presentationBoolBinding(\.showValues))
            Toggle("Show units", isOn: presentationBoolBinding(\.showUnits))

            if metrics.contains(where: { $0.number != nil || $0.format != nil }) {
                HStack(spacing: Spacing.xs) {
                    Text("Decimals").font(.caption).foregroundStyle(.secondary)
                    Picker("Decimals", selection: precisionBinding) {
                        Text("Auto").tag(-1)
                        Text("0").tag(0)
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                    }
                    .labelsHidden()
                    .frame(width: 105)
                }
            } else {
                settingsHint(String(localized: "This widget supplies text readings, so decimal controls do not apply."))
            }

        }
    }

    private func metricRow(
        _ metric: StatusMetric, key: String, at offset: Int,
        rows: [(key: String, metric: StatusMetric)]
    ) -> some View {
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.stack) {
                Toggle("", isOn: metricHiddenBinding(key))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel("Show \(metricRowTitle(metric, offset: offset))")
                TextField(metricRowTitle(metric, offset: offset), text: metricLabelBinding(key))
                    .frame(width: 108)
                Picker("Tint for \(metricRowTitle(metric, offset: offset))", selection: metricTintBinding(key)) {
                    Text("Auto").tag("automatic")
                    Text("Monochrome").tag("monochrome")
                    Text("Accent").tag("accent")
                    Text("Good").tag("good")
                    Text("Warning").tag("warning")
                    Text("Danger").tag("danger")
                    Text("Secondary").tag("secondary")
                }
                .labelsHidden()
                .frame(width: 104)
                Button("↑") { moveMetric(key, by: -1, rows: rows) }
                    .disabled(offset == 0)
                Button("↓") { moveMetric(key, by: 1, rows: rows) }
                    .disabled(offset == rows.count - 1)
            }
        }
    }

    private func metricRowTitle(_ metric: StatusMetric, offset: Int) -> String {
        metric.label.isEmpty ? String(localized: "Metric \(offset + 1)") : metric.label
    }

    private var inheritedPresentation: MenuBarPresentation {
        let statusItem = MenuBarPolicy.effectiveStatusItem(widget.manifest.statusItem)
        return MenuBarPolicy.resolvedPresentation(
            user: nil,
            global: globalPresentation,
            live: runtime.snapshots[widget.id]?.statusPresentation,
            manifest: statusItem.presentation
        )
    }

    private func presentationBoolBinding(_ keyPath: WritableKeyPath<MenuBarPresentation, Bool?>) -> Binding<Bool> {
        Binding(
            get: { menuBarDraft.presentation?[keyPath: keyPath] ?? inheritedPresentation[keyPath: keyPath] ?? true },
            set: { newValue in
                setPresentation { presentation in
                    let inherited = inheritedPresentation[keyPath: keyPath] ?? true
                    presentation[keyPath: keyPath] = newValue == inherited ? nil : newValue
                }
            }
        )
    }

    private var precisionBinding: Binding<Int> {
        Binding(
            get: { menuBarDraft.presentation?.precision ?? -1 },
            set: { newValue in setPresentation { $0.precision = newValue < 0 ? nil : newValue } }
        )
    }

    // MARK: Width, text and cadence

    /// What the item will actually use — the draft over the render's and the
    /// manifest's defaults. Controls show this, not the draft alone: a widget
    /// that asks for left-aligned numbers must not show the toggle as on.
    /// Setters compare against `inheritedPresentation` and store nil only for
    /// a choice equal to it; otherwise picking "right" over a widget's "left"
    /// would write nil and fall straight back to "left".
    private var shownPresentation: MenuBarPresentation {
        MenuBarPolicy.resolvedPresentation(
            user: menuBarDraft.presentation, global: globalPresentation,
            live: livePresentation, manifest: manifestPresentation
        )
    }

    /// The app-wide menu bar style, which ranks between this item's choices
    /// and the widget's.
    private var globalPresentation: MenuBarPresentation? {
        appPrefs.preferences.menuBarPresentation
    }

    private var styleControls: MenuBarStyleControls {
        MenuBarStyleControls(
            shown: shownPresentation,
            inherited: inheritedPresentation,
            usesOwnItem: usesOwnItem,
            change: { setPresentation($0) }
        )
    }

    /// Readings a threshold can be judged against.
    private var thresholdMetrics: [StatusMetric] {
        let metrics = runtime.snapshots[widget.id]?.statusMetrics ?? []
        return MenuBarPolicy.judgedMetrics(metrics).map { metrics[$0] }
    }

    @ViewBuilder
    private var thresholdControls: some View {
        let presentation = shownPresentation
        let unit = MenuBarPolicy.thresholdUnit(thresholdMetrics)
        let below = presentation.thresholdDirection == .below
        VStack(alignment: .leading, spacing: Spacing.stack) {
            Picker("Which direction is worse", selection: Binding(
                get: { presentation.thresholdDirection ?? .above },
                set: { value in setPresentation { $0.thresholdDirection = value == .above ? nil : value } }
            )) {
                Text("Higher is worse").tag(MenuBarThresholdDirection.above)
                Text("Lower is worse").tag(MenuBarThresholdDirection.below)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)
            HStack(spacing: Spacing.stack) {
                thresholdField("Warning", $warningText, \.warningAt, unit: unit)
                thresholdField("Danger", $dangerText, \.dangerAt, unit: unit)
            }
            thresholdField(below ? "Show only at or below" : "Show only at or above", $showWhenText, \.showWhen, unit: unit)
            settingsHint(presentation.hasThresholds
                ? String(localized: "Readings past a threshold turn warning or danger; the widget's own colors no longer apply. Blank turns one off.")
                : String(localized: "Blank uses the widget's own colors. A \"show only\" value hides the item until a reading gets there."))
        }
    }

    /// Text fields that write the draft on every keystroke, so Save right
    /// after typing keeps what was typed. The text is its own state: a field
    /// reformatted from the stored number could not be typed "7.5" into.
    private func thresholdField(
        _ title: LocalizedStringKey, _ text: Binding<String>,
        _ keyPath: WritableKeyPath<MenuBarPresentation, Double?>, unit: String
    ) -> some View {
        HStack(spacing: Spacing.xxs) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: Binding(
                get: { text.wrappedValue },
                set: { typed in
                    text.wrappedValue = typed
                    let trimmed = typed.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty {
                        setPresentation { $0[keyPath: keyPath] = nil }
                    } else if let value = Double(trimmed), value.isFinite {
                        setPresentation { $0[keyPath: keyPath] = value }
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 52)
            if !unit.isEmpty {
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var livePresentation: MenuBarPresentation? {
        runtime.snapshots[widget.id]?.statusPresentation
    }

    private var manifestPresentation: MenuBarPresentation? {
        MenuBarPolicy.effectiveStatusItem(widget.manifest.statusItem).presentation
    }

    private var intervalBinding: Binding<Double> {
        Binding(
            get: { menuBarDraft.interval ?? 0 },
            set: { menuBarDraft.interval = $0 == 0 ? nil : $0 }
        )
    }

    static func intervalOptions(current: Double?, minimum: Double = 1) -> [Double] {
        var choices = Set(MenuBarPlacement.intervalChoices + [300, 600, 900, 1800, 3600])
        if let current, current.isFinite, current > 0 { choices.insert(max(current, minimum)) }
        return choices.filter { $0 >= minimum }.sorted()
    }

    private var menuBarInheritedIntervalTitle: String {
        String(localized: "Follow widget interval")
    }

    private var widgetIntervalTitle: String {
        String(localized: "Default", comment: "Refresh interval: the widget's own")
    }

    private func effectiveDisplayedInterval(promoted: Bool) -> Double? {
        SchedulePolicy.effectiveInterval(
            configured: (promoted ? menuBarDraft.interval : nil)
                ?? widgetPrefs.refreshIntervals[widget.id] ?? widget.manifest.refresh?.interval,
            popupOpen: true, runInBackground: false,
            multiplier: appPrefs.preferences.refreshMultiplier,
            pauseWhenClosed: appPrefs.preferences.pauseWhenClosed, menuBarPromoted: promoted)
    }

    static func intervalTitle(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else {
            return String(localized: "Custom interval")
        }
        return seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0
            ? String(localized: "Every \(Int(seconds / 60)) min")
            : seconds == seconds.rounded()
                ? String(localized: "Every \(Int(seconds)) s", comment: "Refresh interval in seconds")
                : String(localized: "Every \(seconds.formatted(.number.precision(.fractionLength(0...3)))) s", comment: "Refresh interval in seconds")
    }

    private func metricHiddenBinding(_ key: String) -> Binding<Bool> {
        Binding(
            get: { !(resolvedMetricOverride(key)?.hidden ?? false) },
            set: { shown in
                let inheritedHidden = inheritedMetricOverride(key)?.hidden ?? false
                setMetricOverride(key) { override in
                    // A visible row still needs an explicit `false` when an
                    // author or live update hid it by default.
                    override.hidden = shown ? (inheritedHidden ? false : nil) : true
                }
            }
        )
    }

    private func metricLabelBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { resolvedMetricOverride(key)?.label ?? "" },
            set: { label in
                let inherited = inheritedMetricOverride(key)?.label
                // An emptied field means "back to the default", not "blank":
                // storing "" would wipe the row's own label.
                let trimmed = label.trimmingCharacters(in: .whitespaces)
                setMetricOverride(key) {
                    $0.label = (trimmed.isEmpty || label == inherited) ? nil : label
                }
            }
        )
    }

    private func metricTintBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { resolvedMetricOverride(key)?.tint ?? "automatic" },
            set: { tint in
                let inherited = inheritedMetricOverride(key)?.tint
                setMetricOverride(key) { $0.tint = tint == "automatic" || tint == inherited ? nil : tint }
            }
        )
    }

    /// Resolve each sparse row independently. A draft that changes one row
    /// must not make another row forget its live or author-supplied default.
    private func resolvedMetricOverride(_ key: String) -> MenuBarMetricOverride? {
        let statusItem = MenuBarPolicy.effectiveStatusItem(widget.manifest.statusItem)
        return MenuBarPolicy.resolvedPresentation(
            user: menuBarDraft.presentation,
            global: globalPresentation,
            live: runtime.snapshots[widget.id]?.statusPresentation,
            manifest: statusItem.presentation
        ).metricOverrides?[key]
    }

    private func inheritedMetricOverride(_ key: String) -> MenuBarMetricOverride? {
        inheritedPresentation.metricOverrides?[key]
    }

    private func setPresentation(_ change: (inout MenuBarPresentation) -> Void) {
        var presentation = menuBarDraft.presentation ?? MenuBarPresentation()
        change(&presentation)
        menuBarDraft.presentation = presentation
    }

    private func setMetricOverride(_ key: String, _ change: (inout MenuBarMetricOverride) -> Void) {
        setPresentation { presentation in
            var override = presentation.metricOverrides?[key] ?? MenuBarMetricOverride()
            change(&override)
            if presentation.metricOverrides == nil { presentation.metricOverrides = [:] }
            presentation.metricOverrides?[key] = override
        }
    }

    private func moveMetric(_ key: String, by delta: Int, rows: [(key: String, metric: StatusMetric)]) {
        setPresentation { presentation in
            // Start from what is on screen (unique keys, resolved order), not
            // from a stored order that may be partial or come from elsewhere.
            var order = rows.map(\.key)
            guard let index = order.firstIndex(of: key) else { return }
            let destination = index + delta
            guard order.indices.contains(destination) else { return }
            order.swapAt(index, destination)
            presentation.metricOrder = order
        }
    }

    private func settingsRowLabel(_ text: LocalizedStringKey) -> some View {
        InspectorLabel(text)
    }

    private func settingsHint(_ text: String) -> some View {
        MenuBarStyleControls.hint(text)
    }

    /// A hint under a labelled row, starting where the row's control does.
    private func columnHint(_ text: String) -> some View {
        settingsHint(text)
            .padding(.leading, InspectorMetrics.labelWidth + Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Appearance section (R12)

    /// No heading: the tab above already says "Look". Every row has its
    /// label in the inspector's label column.
    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // Top-aligned by hand: the swatches carry no text for a
            // baseline, so the label would sit by the Hex field instead.
            HStack(alignment: .top, spacing: Spacing.xs) {
                InspectorLabel("Accent")
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    FlowLayout(spacing: Spacing.stack) {
                        ForEach(AccentPalette.swatches) { swatch in
                            AccentSwatchButton(swatch: swatch, isSelected: isAccentSelected(swatch.value)) {
                                appearanceDraft.accent = swatch.value
                            }
                        }
                    }
                    HStack(spacing: Spacing.stack) {
                        Text("Custom color", comment: "Accent: label before a field for typing #RRGGBB").font(.callout).foregroundStyle(.secondary)
                        TextField("#RRGGBB", text: hexBinding)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                            .accessibilityLabel("Custom accent color (#RRGGBB)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            LabeledContent("Density") {
                Picker("Density", selection: densityBinding) {
                    Text("Regular").tag(WidgetAppearance.Density.regular)
                    Text("Compact").tag(WidgetAppearance.Density.compact)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            LabeledContent("Height") {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Picker("Height", selection: heightBinding) {
                        Text("Auto").tag(HeightPreset.fit)
                        Text("Short").tag(HeightPreset.small)
                        Text("Medium").tag(HeightPreset.medium)
                        Text("Tall").tag(HeightPreset.large)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    settingsHint(String(localized: "Auto grows the card to fit its content. Short, Medium, and Tall fix the height and scroll the rest."))
                }
            }

            Toggle("Show header", isOn: showHeaderBinding)

            Button("Reset to widget default") { appearanceDraft = authorBase }
                .buttonStyle(.glass(.secondary))
                .controlSize(.small)
        }
    }

    private func isAccentSelected(_ value: String?) -> Bool {
        AccentPalette.matches(value, appearanceDraft.accent)
    }

    private var hexBinding: Binding<String> {
        Binding(
            get: {
                guard let accent = appearanceDraft.accent, accent.hasPrefix("#") else { return "" }
                return accent
            },
            set: { text in
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    appearanceDraft.accent = nil
                } else {
                    appearanceDraft.accent = trimmed.hasPrefix("#") ? trimmed : "#" + trimmed
                }
            }
        )
    }

    private var densityBinding: Binding<WidgetAppearance.Density> {
        Binding(
            get: { appearanceDraft.density ?? .regular },
            set: { appearanceDraft.density = $0 }
        )
    }

    private var showHeaderBinding: Binding<Bool> {
        Binding(
            get: { appearanceDraft.showHeader ?? true },
            set: { appearanceDraft.showHeader = $0 }
        )
    }

    /// Fit-to-content or a fixed height preset, backing `appearance.fixedHeight`.
    private enum HeightPreset: Hashable {
        case fit, small, medium, large
        var value: Double? {
            switch self {
            case .fit: return nil
            case .small: return 140
            case .medium: return 220
            case .large: return 320
            }
        }
        init(_ height: Double?) {
            switch height {
            case .none: self = .fit
            case .some(let h) where h <= 160: self = .small
            case .some(let h) where h <= 260: self = .medium
            default: self = .large
            }
        }
    }

    private var heightBinding: Binding<HeightPreset> {
        Binding(
            get: { HeightPreset(appearanceDraft.fixedHeight) },
            set: { appearanceDraft.fixedHeight = $0.value }
        )
    }

    @ViewBuilder
    private func row(for entry: Manifest.Setting, key: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.hair) {
            control(for: entry, key: key)
            if let hint = entry.hint, !hint.isEmpty {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func control(for entry: Manifest.Setting, key: String) -> some View {
        let title = entry.title ?? entry.label ?? key
        switch entry.type {
        case "boolean":
            // A switch, label left, like every on/off row in the inspector.
            Toggle(title, isOn: Binding(
                get: { values[key]?.boolValue ?? false },
                set: { values[key] = .bool($0) }
            ))
        case "integer":
            LabeledContent(title) {
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    HStack(spacing: Spacing.xxs) {
                        TextField("", text: Binding(
                            get: { values[key]?.numberValue.map { String(Self.settingInteger($0)) } ?? "" },
                            set: { text in
                                let filtered = text.filter { $0.isNumber || $0 == "-" }
                                if filtered.isEmpty {
                                    values[key] = nil
                                } else if let number = Self.typedNumber(filtered), abs(number) <= Self.integerLimit {
                                    values[key] = .number(number)
                                }
                            }
                        ))
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(title)
                        .onSubmit {
                            if let number = values[key]?.numberValue {
                                values[key] = .number(clampedInteger(number, entry: entry))
                            }
                        }
                        Stepper("", value: integerBinding(key, entry: entry))
                            .labelsHidden()
                            .accessibilityLabel("\(title) stepper")
                    }
                    if let hint = rangeHint(for: entry) {
                        settingsHint(hint)
                    }
                }
            }
        case "number":
            // Decimals (a latitude, a price), so no stepper.
            VStack(alignment: .leading, spacing: Spacing.hair) {
                HStack {
                    Text(title).font(.callout)
                    Spacer()
                    TextField("", text: Binding(
                        get: { values[key]?.numberValue.map(Self.numberText) ?? "" },
                        set: { text in
                            let filtered = text.filter { $0.isNumber || $0 == "-" || $0 == "." }
                            if filtered.isEmpty {
                                values[key] = nil
                            } else if let number = Self.typedNumber(filtered) {
                                values[key] = .number(number)
                            }
                        }
                    ))
                    .frame(width: 90)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let number = values[key]?.numberValue {
                            values[key] = .number(min(max(number, entry.min ?? -.greatestFiniteMagnitude), entry.max ?? .greatestFiniteMagnitude))
                        }
                    }
                }
                if let hint = rangeHint(for: entry) {
                    Text(hint)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        case "enum":
            LabeledContent(title) {
                Picker(title, selection: Binding(
                    get: { values[key]?.stringValue ?? "" },
                    set: { values[key] = .string($0) }
                )) {
                    ForEach(entry.options ?? [], id: \.self) { option in
                        Text(Self.optionTitle(option, in: entry)).tag(option)
                    }
                    // A value saved before the options changed (or typed
                    // into the manifest) is still what the widget uses;
                    // show it rather than a blank picker.
                    if let stored = values[key]?.stringValue, !stored.isEmpty,
                       !(entry.options ?? []).contains(stored),
                       !dynamicOptions(for: entry, selected: stored).contains(where: { $0.value == stored }) {
                        Divider()
                        Text(stored).tag(stored)
                    }
                    let extra = dynamicOptions(for: entry, selected: values[key]?.stringValue)
                    if !extra.isEmpty {
                        Divider()
                        ForEach(extra, id: \.value) { option in
                            Text(option.title).tag(option.value)
                        }
                    }
                }
                .labelsHidden()
                .frame(maxWidth: entry.optionsSource == nil ? 180 : 220, alignment: .leading)
            }
        case "directory":
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                directoryRow(key: key, title: title)
                customNameField(for: entry, key: key, title: title)
            }
        case Manifest.Setting.secretType:
            SecretSettingField(title: title, widgetID: widget.id, key: key, runtime: runtime)
                // Another widget's field is another field: what was typed
                // here is saved here, never there.
                .id("\(widget.id)/\(key)")
        case _ where entry.looksUpApp:
            let labelEntry = followedLabelEntry(of: entry)
            AppSettingChooser(
                title: title, value: stringBinding(key),
                customName: labelEntry.map { customNameBinding($0, following: entry) }
            ) { _ in
                // A new app: its label follows it again (the manifest's
                // default stores nothing; the card names the app).
                if let labelKey = labelEntry?.key { values[labelKey] = labelEntry?.defaultValue }
            }
        default: // "string"
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                LabeledContent(title) {
                    TextField(title, text: stringBinding(key))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                }
                customNameField(for: entry, key: key, title: title)
            }
        }
    }

    /// The label setting `entry`'s row follows (`followedLabelKey`).
    private func followedLabelEntry(of entry: Manifest.Setting) -> Manifest.Setting? {
        Self.followedLabelKey(of: entry, in: entries).flatMap { labelKey in
            entries.first { $0.key == labelKey }
        }
    }

    /// "Custom name" under a folder or website whose row label follows it.
    @ViewBuilder
    private func customNameField(for entry: Manifest.Setting, key: String, title: String) -> some View {
        if let labelEntry = followedLabelEntry(of: entry) {
            CustomNameField(
                title: title,
                placeholder: WidgetPrefs.followedLabel(of: entry, label: labelEntry, value: values[key]?.stringValue ?? "") ?? "",
                name: customNameBinding(labelEntry, following: entry)
            )
        }
    }

    private func directoryRow(key: String, title: String) -> some View {
        LabeledContent(title) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack {
                    TextField("~/path", text: stringBinding(key))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(title)
                    Button("Choose…") { chooseDirectory(for: key) }
                        .controlSize(.small)
                }
                let roots = hostDirectoryKeys.contains(key) ? widget.manifest.permissions?.readPaths ?? [] : []
                if !roots.isEmpty {
                    let allowed = roots.joined(separator: ", ")
                    settingsHint(String(localized: "Allowed folders: \(allowed)"))
                    if !DirectorySettingPolicy.allows(values[key]?.stringValue ?? "", roots: roots) {
                        Label("This folder wasn’t saved. Choose a folder inside the allowed folders.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(StatusTone.warning.color)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Use Allowed Folder") { values[key] = .string(roots[0]) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    /// The options an `optionsSource` adds, plus the stored value when this
    /// Mac does not offer it (a sensor another Mac has), so the picker never
    /// shows a blank selection.
    private func dynamicOptions(
        for entry: Manifest.Setting, selected: String?
    ) -> [(value: String, title: String)] {
        guard entry.optionsSource == Manifest.Setting.sensorOptionsSource else { return [] }
        var options = sensorOptions.map { reading in
            (value: "key:\(reading.key)", title: Self.sensorOptionTitle(reading))
        }
        if let selected, let key = SensorSampler.pickedKey(selected),
           !options.contains(where: { $0.value == selected }),
           !(entry.options ?? []).contains(selected) {
            // Only a list that loaded and lacks it says "not on this Mac":
            // still loading, or a build that cannot read sensors, just names it.
            options.insert((selected, sensorOptions.isEmpty ? key : String(localized: "\(key) (not on this Mac)", comment: "A sensor this Mac does not have")), at: 0)
        }
        return options
    }

    /// A made-up recent history, as fractions of the scale, for the preview.
    static let exampleChart: [Double] = [
        0.22, 0.25, 0.31, 0.28, 0.34, 0.47, 0.52, 0.44, 0.38, 0.41, 0.36, 0.33,
        0.39, 0.58, 0.66, 0.61, 0.49, 0.42, 0.37, 0.35, 0.40, 0.45, 0.43, 0.38,
    ]

    static func sensorOptionTitle(_ reading: SensorReading) -> String {
        // Spelled out as °C: the widget may show °F, and a bare "71°" beside
        // a 160°F menu bar reads as a wrong number.
        let value = String(format: reading.kind == .temperature ? "%.0f%@" : "%.0f %@", reading.value, reading.unit)
        return "\(reading.name) · \(value)"
    }

    private func loadDynamicOptions() {
        guard entries.contains(where: { $0.optionsSource == Manifest.Setting.sensorOptionsSource }) else { return }
        Task {
            // A detail sample reads every key (~25 ms): off the main thread.
            let list = await Task.detached(priority: .userInitiated) {
                SensorSampler.shared.sample(detail: true).list
            }.value
            sensorOptions = list
        }
    }

    /// A row's label as a "Custom name": empty while it follows its app,
    /// folder or site. Written when the field commits; nothing, the default
    /// or the followed name itself goes back to the manifest's default,
    /// which stores nothing.
    private func customNameBinding(_ label: Manifest.Setting, following entry: Manifest.Setting) -> Binding<String> {
        let key = label.key ?? ""
        let followedKey = entry.key ?? ""
        return Binding(
            get: {
                ChoosableApp.customName(
                    stored: values[key]?.stringValue, defaultLabel: label.defaultValue?.stringValue,
                    appName: WidgetPrefs.followedLabel(of: entry, label: label, value: values[followedKey]?.stringValue ?? "")
                )
            },
            set: { text in
                let name = ChoosableApp.committedCustomName(
                    text, defaultLabel: label.defaultValue?.stringValue,
                    appName: WidgetPrefs.followedLabel(of: entry, label: label, value: values[followedKey]?.stringValue ?? "")
                )
                values[key] = name.map { .string($0) } ?? label.defaultValue
            }
        )
    }

    private func stringBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { values[key]?.stringValue ?? "" },
            set: { values[key] = .string($0) }
        )
    }

    /// The largest whole number JSON keeps exactly (2^53 − 1). A digit typed
    /// past it is not taken.
    static let integerLimit: Double = 9_007_199_254_740_991

    /// A typed number, or nil when it is not one. Hundreds of digits parse as
    /// infinity, which JSON cannot hold: one would stop every setting saving.
    static func typedNumber(_ text: String) -> Double? {
        Double(text).flatMap { $0.isFinite ? $0 : nil }
    }

    /// The whole number an integer setting shows, within `integerLimit`.
    static func settingInteger(_ value: Double) -> Int {
        Int.saturating(Swift.min(Swift.max(value, -integerLimit), integerLimit))
    }

    /// Rounds to an integer and clamps to the manifest's declared min/max.
    private func clampedInteger(_ value: Double, entry: Manifest.Setting) -> Double {
        Self.clampedInteger(value, entry: entry)
    }

    private static func clampedInteger(_ value: Double, entry: Manifest.Setting) -> Double {
        var result = value.rounded()
        if let min = entry.min { result = Swift.max(result, min) }
        if let max = entry.max { result = Swift.min(result, max) }
        return result
    }

    /// Stepper binding that always keeps the stored value inside the declared
    /// range — nudging can never step past min/max.
    private func integerBinding(_ key: String, entry: Manifest.Setting) -> Binding<Int> {
        Binding(
            get: {
                let current = values[key]?.numberValue ?? entry.min ?? 0
                return Self.settingInteger(clampedInteger(current, entry: entry))
            },
            set: { values[key] = .number(Double(Self.settingInteger(clampedInteger(Double($0), entry: entry)))) }
        )
    }

    /// "37.57", not "37.570000"; whole numbers without a decimal point.
    static func numberText(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e15
            ? String(Int(number))
            : String(number)
    }

    private func rangeHint(for entry: Manifest.Setting) -> String? {
        switch (entry.min, entry.max) {
        case let (min?, max?): return String(localized: "Range \(Int.saturating(min))–\(Int.saturating(max))")
        case let (min?, nil): return String(localized: "Min \(Int.saturating(min))", comment: "Minimum allowed value")
        case let (nil, max?): return String(localized: "Max \(Int.saturating(max))", comment: "Maximum allowed value")
        default: return nil
        }
    }

    @ViewBuilder
    private var clickControls: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Picker("When clicked", selection: Binding(
                get: { menuBarDraft.effectiveClickAction },
                set: { menuBarDraft.clickAction = $0 == .card ? nil : $0 }
            )) {
                Text("Show the card").tag(MenuBarClickAction.card)
                Text("Refresh").tag(MenuBarClickAction.refresh)
                Text("Open an app or link").tag(MenuBarClickAction.open)
                Text("Open BarShelf").tag(MenuBarClickAction.hub)
            }
            .labelsHidden()
            .frame(width: 180)
            if menuBarDraft.effectiveClickAction == .open {
                HStack(spacing: Spacing.stack) {
                    TextField("com.apple.ActivityMonitor or https://…", text: Binding(
                        get: { menuBarDraft.clickTarget ?? "" },
                        set: {
                            menuBarDraft.clickTarget = $0.isEmpty ? nil : $0
                            clickTargetResolves = $0.isEmpty ? nil : StatusItemController.clickTargetURL($0) != nil
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
                    Button("Choose App…") { chooseClickApp() }
                        .controlSize(.small)
                }
                // Resolved when the target changes, not on every render: it is
                // a Launch Services lookup.
                if clickTargetResolves == false {
                    settingsHint(String(localized: "Nothing on this Mac answers to that; a click will show the card instead."))
                }
            }
            settingsHint(usesOwnItem
                ? String(localized: "A right click always opens the item's menu, which can still show the card.")
                : String(localized: "Clicks belong to items with their own place in the menu bar."))
        }
    }

    /// Presets and "copy from" — whole looks in one step, over what is set.
    @ViewBuilder
    private var styleShortcuts: some View {
        let others = runtime.menuBarCandidates.filter { other in
            other.id != widget.id && runtime.prefs.menuBarPlacements[other.id] != nil
        }
        VStack(alignment: .leading, spacing: Spacing.xxs) {
        HStack(spacing: Spacing.xs) {
            Menu("Apply Preset") {
                ForEach(MenuBarPresentation.presets, id: \.name) { preset in
                    Button(MenuBarPresetName.title(preset.name)) {
                        setPresentation { $0 = $0.applying(preset: preset.presentation) }
                    }
                }
            }
            .fixedSize()
            Menu("Copy From") {
                ForEach(others, id: \.id) { other in
                    Button(other.displayName) {
                        menuBarDraft = menuBarDraft.copyingStyle(
                            layout: runtime.resolvedMenuBarStyle(for: other),
                            look: runtime.resolvedMenuBarLook(for: other)
                        )
                        syncAlertTexts()
                    }
                }
            }
            .fixedSize()
            .disabled(others.isEmpty)
        }
        .controlSize(.small)
        // Presets and copies reach past this tab: Minimal hides units, and a
        // copy takes the other item's unit setting.
        settingsHint(String(localized: "Can also change units, on the Readings tab."))
        }
    }

    /// The draft with what `tab` sets cleared back to the widget's own.
    private func resetting(_ tab: MenuBarSettingsTab, _ placement: MenuBarPlacement) -> MenuBarPlacement {
        var placement = placement
        var presentation = placement.presentation ?? MenuBarPresentation()
        switch tab {
        case .look:
            presentation = MenuBarPolicy.clearingGlobalStyle(presentation) ?? MenuBarPresentation()
            presentation.chart = nil
        case .readings:
            presentation.showValues = nil
            presentation.showUnits = nil
            presentation.precision = nil
            presentation.metricOrder = nil
            presentation.metricOverrides = nil
            presentation.warningAt = nil
            presentation.dangerAt = nil
            presentation.thresholdDirection = nil
            presentation.showWhen = nil
        case .behavior:
            placement.clickAction = nil
            placement.clickTarget = nil
            placement.interval = nil
        }
        placement.presentation = presentation == MenuBarPresentation() ? nil : presentation
        return placement
    }

    private func tabHasChoices(_ tab: MenuBarSettingsTab) -> Bool {
        resetting(tab, menuBarDraft) != menuBarDraft
    }

    private func resetTab(_ tab: MenuBarSettingsTab) {
        menuBarDraft = resetting(tab, menuBarDraft)
        syncAlertTexts()
        if tab == .behavior { clickTargetResolves = nil }
    }

    /// The alert fields from the draft — on open, and whenever the draft's
    /// alerts change other than by typing (reset, Copy From).
    /// Plain "." decimals, the same way the fields parse them back.
    private func syncAlertTexts() {
        func text(_ value: Double?) -> String {
            guard let value else { return "" }
            return value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        }
        warningText = text(menuBarDraft.presentation?.warningAt)
        dangerText = text(menuBarDraft.presentation?.dangerAt)
        showWhenText = text(menuBarDraft.presentation?.showWhen)
    }

    private func chooseClickApp() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            // The bundle id survives the app moving or updating; a path is
            // the fallback for an app without one.
            menuBarDraft.clickTarget = Bundle(url: url)?.bundleIdentifier ?? url.path
            clickTargetResolves = true
        }
    }

    /// A folder path as the file system resolves it (`~`, `..`, links),
    /// so choosing the folder already set is not a new choice.
    static func resolvedFolder(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func chooseDirectory(for key: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if hostDirectoryKeys.contains(key), let root = widget.manifest.permissions?.readPaths?.first {
            panel.directoryURL = URL(fileURLWithPath: (root as NSString).expandingTildeInPath)
        }
        if panel.runModal() == .OK, let url = panel.url,
           Self.resolvedFolder(values[key]?.stringValue ?? "") != Self.resolvedFolder(url.path) {
            values[key] = .string(url.path)
            // Another folder: its row label follows it again, as for an app.
            if let entry = entries.first(where: { $0.key == key }), let label = followedLabelEntry(of: entry),
               let labelKey = label.key {
                values[labelKey] = label.defaultValue
            }
        }
    }
}

/// The inspector's label column: every labelled row starts its control at
/// the same x, on every page.
enum InspectorMetrics {
    static let labelWidth: CGFloat = 92
}

/// A row label in the inspector's label column.
struct InspectorLabel: View {
    let text: Text

    init(_ key: LocalizedStringKey) { text = Text(key) }
    init(verbatim string: String) { text = Text(string) }

    var body: some View {
        text
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: InspectorMetrics.labelWidth, alignment: .leading)
    }
}

/// `LabeledContent` in the inspector: the label in the label column, the
/// control after it, leading-aligned.
struct InspectorLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            configuration.label
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: InspectorMetrics.labelWidth, alignment: .leading)
            configuration.content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// An on/off row in the inspector: the label on the left, the switch at
/// the trailing edge, across the full width (the rule atop Components).
struct InspectorSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            configuration.label
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .contentShape(Rectangle())
        // A switch with its label hidden drops the title from accessibility:
        // the row is one control, a toggle named by its own label.
        .accessibilityElement(children: .ignore)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// The three tabs of a widget's menu bar settings.
enum MenuBarSettingsTab: CaseIterable {
    case look, readings, behavior

    var title: String {
        switch self {
        // Not "Look": the inspector's own tab above is already called that.
        case .look: return String(localized: "Display", comment: "Menu bar settings tab: how the item or chip is drawn")
        case .readings: return String(localized: "Readings", comment: "Menu bar settings tab: the widget's values")
        case .behavior: return String(localized: "Behavior", comment: "Menu bar settings tab")
        }
    }
}

extension MenuBarStyle {
    /// `title`, in the app's language. The core's English stays for logs.
    var displayTitle: String {
        switch self {
        case .inline: return String(localized: "Label beside the value")
        case .stacked: return String(localized: "Label above the value")
        case .metrics: return String(localized: "Two metric rows")
        }
    }
}

/// A stable object to register undo actions against; SwiftUI views are
/// values and cannot be one.
private final class UndoAnchor: Sendable {
    static let shared = UndoAnchor()
}

extension Notification.Name {
    /// Posted with the widget id when its settings were saved from outside
    /// the inspector showing them (undo and redo).
    static let widgetSettingsDidChange = Notification.Name("BarShelfWidgetSettingsDidChange")
}

extension MenuBarPlacement {
    /// Takes over each field that differs between `old` and `new`, leaving
    /// every other field as it is.
    mutating func adopt(changesFrom old: MenuBarPlacement, to new: MenuBarPlacement) {
        func take<Value: Equatable>(_ keyPath: WritableKeyPath<MenuBarPlacement, Value>) {
            if old[keyPath: keyPath] != new[keyPath: keyPath] { self[keyPath: keyPath] = new[keyPath: keyPath] }
        }
        take(\.enabled)
        take(\.separate)
        take(\.order)
        take(\.icon)
        take(\.label)
        take(\.style)
        take(\.presentation)
        take(\.interval)
        take(\.clickAction)
        take(\.clickTarget)
    }
}
