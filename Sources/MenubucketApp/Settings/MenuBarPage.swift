import CoreTransferable
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// Everything about the menu bar in one place (R13 §3.2): which widgets show
/// a value there, in what order, on the shared BarShelf item or their own,
/// and the style every item uses unless a widget sets its own. Per-widget
/// fine-tuning (label, icon, graph, alerts, click action) stays with the
/// widget's own settings, linked from each row.
///
/// The page leads with the bar itself (`MenuBarStage`), as large as the
/// column: what the settings make is the thing worth looking at, so there are
/// no summary figures; how many items are in use is a line beside the list
/// it counts. The layout choice is right under the bar it changes, and how
/// the items look folds into one Appearance group.
///
/// As a cluster every item is a chip: where an item goes and the text styles
/// do not apply, so they are not offered.
struct MenuBarPage: View {
    @ObservedObject var appPrefs: AppPrefs
    @ObservedObject var runtime: WidgetRuntime
    /// Watched so the preview follows the readings.
    @ObservedObject private var store: MenuBarStatusStore
    /// Remembered, so styling one session opens the group for the next.
    @AppStorage("settings.menuBar.appearanceExpanded") private var appearanceExpanded = false
    private let previewsChipInspector: Bool
    private let previewsChipDrag: Bool

    init(
        appPrefs: AppPrefs, runtime: WidgetRuntime,
        previewsChipInspector: Bool = false, previewsChipDrag: Bool = false
    ) {
        self.appPrefs = appPrefs
        self.runtime = runtime
        self.store = runtime.menuBar
        self.previewsChipInspector = previewsChipInspector
        self.previewsChipDrag = previewsChipDrag
    }

    private var isCluster: Bool { appPrefs.preferences.menuBarLayout == .cluster }

    var body: some View {
        SettingsPage(.menuBar) {
            MenuBarHiddenBanner { id in runtime.widgets.first { $0.id == id }?.displayName }
            layoutSection
            appearanceSection
            itemsSection
        }
        .overlay(alignment: .topTrailing) {
            // The screenshot host captures its own window, so include the
            // popover's actual content in that window for this one fixture.
            if previewsChipInspector, let chip = chips.first, let widget = widget(for: chip) {
                ClusterChipInspector(runtime: runtime, widget: widget)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.card))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Fill.hairline))
                    .elevation(.float)
                    .padding(.top, 2 * SettingsMetrics.menuBarStageHeight)
                    .padding(.trailing, Spacing.l)
            }
        }
    }

    /// How many of the menu bar's places are in use, and — when any — how
    /// many items wait hidden for their alert level.
    private var usage: String {
        let owned = runtime.menuBarWidgetIDs.count
        let dormant = runtime.dormantMenuBarWidgetIDs.count
        let max = MenuBarPolicy.maxEntries
        return dormant > 0
            ? String(localized: "\(owned) of \(max) in use, \(dormant) waiting for an alert", comment: "Menu Bar: places used of the most allowed, and items hidden until their reading reaches the level set")
            : String(localized: "\(owned) of \(max) shown", comment: "Menu Bar: widgets in the menu bar of the most allowed")
    }

    /// The chips the bar draws now.
    private var chips: [ClusterChip] {
        MenuBarController.clusterChips(for: store.entries)
    }

    private func widget(for chip: ClusterChip) -> LoadedWidget? {
        runtime.widgets.first { $0.id == chip.widgetID }
    }

    // MARK: - Layout

    /// The bar as it will look, then the layout that shapes it: a radio
    /// group (`Components.swift`, choices), like the Dock's mode.
    private var layoutSection: some View {
        Section {
            stage
            Picker(selection: Binding(
                get: { appPrefs.preferences.menuBarLayout },
                set: { value in appPrefs.update { $0.menuBarLayout = value } }
            )) {
                Text("Text and Items").tag(MenuBarLayout.items)
                Text("Cluster").tag(MenuBarLayout.cluster)
            } label: {
                Text("Show widgets as")
                Text(isCluster
                    ? "In the menu bar, point at a chip to see its reading. Click to open its card, then use ← → to browse cards."
                    : "Readings as text beside the BarShelf icon, or as items of their own.")
            }
            .pickerStyle(.radioGroup)
            .accessibilityLabel("Show widgets as")
            if isCluster {
                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.menuBarPulse },
                    set: { value in appPrefs.update { $0.menuBarPulse = value } }
                )) {
                    Text("Wave when a widget changes")
                    Text("The chips come forward one by one when a reading turns to a warning, switches on or off, or changes its icon. At most once every three minutes; never for a number that just ticks.")
                }
            }
        }
    }

    /// Both layouts drawn by the bar's own renderers, so switching between
    /// them shows the difference rather than describing it.
    @ViewBuilder
    private var stage: some View {
        let entries = store.entries.filter { !$0.isEmpty }
        let symbol = appPrefs.preferences.menuBarSymbol
        if entries.isEmpty {
            MenuBarStage(caption: "Nothing in the menu bar yet. Switch on a widget below.") {
                MenuBarItemsStrip(entries: [], markSymbol: symbol)
            }
        } else if isCluster {
            let visibleChips = chips
            MenuBarStage(caption: "Drag to reorder. Tab selects a chip, ⌥⌘←/→ moves it, and Return opens its settings.") {
                ClusterStageItems(
                    chips: visibleChips,
                    color: { runtime.chipColor(for: $0.widgetID) ?? .controlAccentColor },
                    markSymbol: symbol,
                    look: appPrefs.preferences.menuBarChips,
                    previewSelection: previewsChipInspector ? visibleChips.first?.id : nil,
                    previewsDrag: previewsChipDrag,
                    move: { id, target in
                        runtime.moveVisibleMenuBarWidget(id, before: target, visibleIDs: visibleChips.map(\.widgetID))
                    }
                ) { chip in
                    if let widget = widget(for: chip) {
                        ClusterChipInspector(runtime: runtime, widget: widget)
                    }
                }
            }
        } else {
            MenuBarStage(caption: "Your menu bar as it is now. Changes below show here at once.") {
                MenuBarItemsStrip(entries: entries, markSymbol: symbol)
            }
        }
    }

    // MARK: - Appearance

    /// How the items look, folded into one group under the bar that shows
    /// it: the chips' look as a cluster, the text style as Text and Items.
    private var appearanceSection: some View {
        Section {
            DisclosureGroup(isExpanded: $appearanceExpanded) {
                // One stack, spaced: a disclosure's rows in a grouped form
                // get no separators of their own.
                VStack(alignment: .leading, spacing: Spacing.m) {
                    if isCluster { chipControls } else { styleControls }
                }
                .padding(.top, Spacing.s)
                .padding(.bottom, Spacing.xxs)
            } label: {
                // The whole row opens it, not only the small arrow. VoiceOver
                // has the arrow, which says whether it is open.
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Appearance")
                    Text(appearanceSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { appearanceExpanded.toggle() } }
            }
        }
    }

    /// The group's choices in one line, so a folded group still says what
    /// it holds.
    private var appearanceSummary: String {
        guard isCluster else {
            return appPrefs.preferences.menuBarPresentation == nil
                ? String(localized: "Width, text, and color for every item: the default style", comment: "Menu Bar ▸ Appearance, folded: the app-wide item style is untouched")
                : String(localized: "Width, text, and color for every item: your own style", comment: "Menu Bar ▸ Appearance, folded: the app-wide item style was changed")
        }
        let look = appPrefs.preferences.menuBarChips
        let style: String = switch look.style {
        case .solid: String(localized: "Solid", comment: "Chip style: a disc filled with the widget's color")
        case .soft: String(localized: "Soft", comment: "Chip style: a light wash of the widget's color")
        case .mono: String(localized: "Mono", comment: "Chip style: no color, the menu bar's text color")
        }
        let tone: String = switch look.tone {
        case .vivid: String(localized: "Vivid", comment: "Chip color strength")
        case .balanced: String(localized: "Balanced", comment: "Chip color strength")
        case .muted: String(localized: "Muted", comment: "Chip color strength")
        }
        let spacing: String = switch look.spacing {
        case .stacked: String(localized: "Stacked", comment: "Chip spacing: overlapping")
        case .apart: String(localized: "Apart", comment: "Chip spacing: side by side")
        }
        return (look.style == .mono ? [style, spacing] : [style, tone, spacing]).joined(separator: " · ")
    }

    /// The chips' look. Values of a look, so segmented controls
    /// (`Components.swift`, choices), with a line under the ones that need
    /// saying.
    @ViewBuilder
    private var chipControls: some View {
        let look = appPrefs.preferences.menuBarChips
        chipChoice("Style", caption: styleCaption(look.style), selection: chipBinding(\.style)) {
            Text("Solid", comment: "Chip style: a disc filled with the widget's color").tag(ChipAppearance.Style.solid)
            Text("Soft", comment: "Chip style: a light wash of the widget's color").tag(ChipAppearance.Style.soft)
            Text("Mono", comment: "Chip style: no color, the menu bar's text color").tag(ChipAppearance.Style.mono)
        }
        chipChoice(
            "Color strength",
            caption: look.style == .mono
                ? "Mono chips have no color, so this changes nothing."
                : "Every chip gets the same lightness and strength, whichever color its widget has.",
            selection: chipBinding(\.tone)
        ) {
            Text("Vivid", comment: "Chip color strength").tag(ChipAppearance.Tone.vivid)
            Text("Balanced", comment: "Chip color strength").tag(ChipAppearance.Tone.balanced)
            Text("Muted", comment: "Chip color strength").tag(ChipAppearance.Tone.muted)
        }
        .disabled(look.style == .mono)
        chipChoice(
            "Icons",
            caption: look.glyphSet == .simple
                ? "Plain filled icons for common readings such as CPU, memory, and battery. Other chips keep their SF Symbol."
                : "Every chip shows an SF Symbol.",
            selection: chipBinding(\.glyphSet)
        ) {
            Text("Simple", comment: "Chip icons: BarShelf's plain filled icons").tag(ChipAppearance.GlyphSet.simple)
            Text("SF Symbols").tag(ChipAppearance.GlyphSet.symbols)
        }
        chipChoice("Icon size", caption: nil, selection: chipBinding(\.glyphSize)) {
            Text("Small").tag(ChipAppearance.GlyphSize.small)
            Text("Medium").tag(ChipAppearance.GlyphSize.medium)
            Text("Large").tag(ChipAppearance.GlyphSize.large)
        }
        chipChoice(
            "Spacing",
            caption: look.spacing == .apart
                ? "Chips sit side by side, each one whole."
                : "Chips overlap to save room, each one over the next.",
            selection: chipBinding(\.spacing)
        ) {
            Text("Stacked", comment: "Chip spacing: overlapping").tag(ChipAppearance.Spacing.stacked)
            Text("Apart", comment: "Chip spacing: side by side").tag(ChipAppearance.Spacing.apart)
        }
    }

    private func styleCaption(_ style: ChipAppearance.Style) -> LocalizedStringKey {
        switch style {
        case .solid: return "A disc in the widget's color, with a white icon."
        case .soft: return "A light wash of the widget's color, with the icon in that color."
        case .mono: return "No color: chips take the menu bar's text color, like the items around them."
        }
    }

    private func chipBinding<Value>(_ keyPath: WritableKeyPath<ChipAppearance, Value>) -> Binding<Value> {
        Binding(
            get: { appPrefs.preferences.menuBarChips[keyPath: keyPath] },
            set: { value in appPrefs.update { $0.menuBarChips[keyPath: keyPath] = value } }
        )
    }

    /// One look's values as a segmented control, with what the chosen one
    /// does underneath: under the row, not under the label, where the
    /// control would squeeze it into a narrow column.
    private func chipChoice<Value: Hashable, Options: View>(
        _ title: LocalizedStringKey, caption: LocalizedStringKey?, selection: Binding<Value>,
        @ViewBuilder options: () -> Options
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Picker(selection: selection) {
                options()
            } label: {
                Text(title)
            }
            .pickerStyle(.segmented)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Items

    @ViewBuilder
    private var itemsSection: some View {
        let candidates = orderedCandidates
        Section {
            if candidates.isEmpty {
                Text("None of your widgets can show a value in the menu bar. Widgets like System, Battery, and Weather can.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(candidates) { widget in
                    MenuBarItemRow(
                        runtime: runtime, store: store, widget: widget, isCluster: isCluster,
                        sharedOrder: isCluster ? [] : MenuBarPolicy.partition(store.entries).strip.map(\.widgetID)
                    )
                }
            }
            addWidgetRow
        } header: {
            // The count beside the list it counts, not as a figure of its own.
            HStack(alignment: .firstTextBaseline) {
                Text("In the Menu Bar")
                    .settingsSectionTitle()
                Spacer(minLength: Spacing.s)
                Text(usage)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        } footer: {
            Text(isCluster
                ? "Chips appear left to right in this order. At most \(MenuBarPolicy.maxEntries) widgets are shown; colors come from each widget's accent."
                : "Drag the handles to reorder widgets next to the BarShelf icon. To move a widget that sits on its own, hold ⌘ and drag it in the menu bar.")
                .formFooter()
        }
    }

    /// Widgets whose author did not offer a menu bar reading can still show
    /// their icon and status there; the list above only carries the ones that
    /// did, so the rest are added from here rather than only from each
    /// widget's own settings.
    @ViewBuilder
    private var addWidgetRow: some View {
        let others = runtime.menuBarAddableWidgets
        let full = runtime.menuBarWidgetIDs.count >= MenuBarPolicy.maxEntries
        LabeledContent {
            Menu("Add Widget") {
                ForEach(others) { widget in
                    Button(widget.displayName) {
                        runtime.updateMenuBarPlacement(for: widget.id) { $0.enabled = true }
                    }
                }
            }
            .fixedSize()
            .disabled(others.isEmpty || full)
        } label: {
            Text("Another widget")
            Text(full
                ? "The menu bar is full. Turn an item off to make room."
                : others.isEmpty
                    ? "Every widget on your shelf is listed above."
                    : "Widgets that publish no reading show their icon, and their status once they have one.")
        }
    }

    /// Shown items first, in the order they appear in the bar, then the rest
    /// by name.
    private var orderedCandidates: [LoadedWidget] {
        let order = runtime.ownedMenuBarEntries.map(\.widgetID)
        return runtime.menuBarCandidates.sorted { a, b in
            let ai = order.firstIndex(of: a.id), bi = order.firstIndex(of: b.id)
            switch (ai, bi) {
            case let (ai?, bi?): return ai < bi
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
            }
        }
    }

    // MARK: - Style

    /// The style every item uses unless its own settings change it, and the
    /// items that do.
    @ViewBuilder
    private var styleControls: some View {
        let stored = appPrefs.preferences.menuBarPresentation
        let controls = MenuBarStyleControls(
            shown: MenuBarPolicy.resolvedPresentation(user: nil, global: stored, live: nil, manifest: nil),
            inherited: nil,
            usesOwnItem: nil,
            change: { edit in
                appPrefs.update { preferences in
                    var presentation = preferences.menuBarPresentation ?? MenuBarPresentation()
                    edit(&presentation)
                    preferences.menuBarPresentation = presentation
                }
            }
        )
        styleRow("Width") { controls.width }
        styleRow("Text") { controls.text }
        styleRow("Color") { controls.color }
        styleRow("Presets") {
            HStack(spacing: Spacing.xs) {
                ForEach(MenuBarPresentation.appWidePresets, id: \.name) { preset in
                    Button(MenuBarPresetName.title(preset.name)) {
                        appPrefs.update { preferences in
                            preferences.menuBarPresentation = (preferences.menuBarPresentation
                                ?? MenuBarPresentation()).applying(preset: preset.presentation)
                        }
                    }
                }
                if stored != nil {
                    Spacer()
                    Button("Restore Default Style") {
                        appPrefs.update { $0.menuBarPresentation = nil }
                    }
                }
            }
        }
        let overriding = runtime.widgetsOverridingMenuBarStyle
        if !overriding.isEmpty {
            LabeledContent {
                Button("Use the Style for All") { runtime.clearItemMenuBarStyles() }
            } label: {
                Text("Items With Their Own Style")
                Text("\(overriding.map(\.displayName).joined(separator: ", ")) set their own width, text, or color. Their labels, icons, and row order stay either way.")
            }
        }
    }

    // Stacked rather than LabeledContent: a grouped form pushes the control
    // to the trailing edge, which tears these wide controls apart.
    private func styleRow<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A style preset's name as the app shows it. The core keeps the English
/// name as the preset's identity.
enum MenuBarPresetName {
    static func title(_ name: String) -> String {
        switch name {
        case "Compact": return String(localized: "Compact", comment: "Menu bar style preset")
        case "Steady": return String(localized: "Steady", comment: "Menu bar style preset: values keep a fixed width")
        case "Bold": return String(localized: "Bold", comment: "Menu bar style preset")
        case "Minimal": return String(localized: "Minimal", comment: "Menu bar style preset")
        case "Graph": return String(localized: "Graph", comment: "Menu bar style preset")
        default: return name
        }
    }
}

private struct MenuBarRowDrag: Codable, Transferable {
    let widgetID: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.barshelf.menu-bar-row"))
    }
}

/// One widget that can show a value in the menu bar.
private struct MenuBarItemRow: View {
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var store: MenuBarStatusStore
    let widget: LoadedWidget
    let isCluster: Bool
    let sharedOrder: [String]
    @State private var dropTargeted = false

    var body: some View {
        let placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id)
        let isShown = runtime.menuBarWidgetIDs.contains(widget.id)
        let isOn = isShown || placement.enabled
        HStack(spacing: Spacing.xs) {
            if !isCluster {
                Group {
                    if sharedOrder.contains(widget.id) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .draggable(MenuBarRowDrag(widgetID: widget.id))
                            .help("Drag to reorder")
                    } else {
                        Color.clear
                    }
                }
                .frame(width: ControlMetrics.smallHeight, height: ControlMetrics.smallHeight)
                .accessibilityHidden(true)
            }
            Toggle(isOn: Binding(
                get: { isOn },
                set: { value in runtime.updateMenuBarPlacement(for: widget.id) { $0.enabled = value } }
            )) {
                HStack(spacing: Spacing.xs) {
                    WidgetMark(widget: widget, runtime: runtime)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(widget.displayName)
                        if let reading = reading(isOn: isOn, isShown: isShown) {
                            Text(reading)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if isShown, !isCluster {
                itemActions(placement)
            }
        }
        .padding(.vertical, Spacing.hair)
        .overlay(alignment: .leading) {
            if dropTargeted, sharedOrder.contains(widget.id) {
                Capsule().fill(Color.accentColor)
                    .frame(width: Spacing.hair)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .dropDestination(for: MenuBarRowDrag.self) { payload, _ in
            guard let source = payload.first?.widgetID,
                  let from = sharedOrder.firstIndex(of: source),
                  let to = sharedOrder.firstIndex(of: widget.id), from != to else { return false }
            let insertion = from < to ? to + 1 : to
            let before = sharedOrder.indices.contains(insertion) ? sharedOrder[insertion] : nil
            return runtime.moveVisibleMenuBarWidget(source, before: before, visibleIDs: sharedOrder)
        } isTargeted: { dropTargeted = $0 }
    }

    private func itemActions(_ placement: MenuBarPlacement) -> some View {
        let layout = MenuBarPolicy.entryLayout(statusItem: widget.manifest.statusItem, placement: placement) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
        let needsOwnItem = layout.style == .stacked || layout.style == .metrics
        return Menu {
            Picker("Placement", selection: Binding(
                get: { layout.separate },
                set: { value in runtime.updateMenuBarPlacement(for: widget.id) { $0.separate = value } }
            )) {
                Text("Next to the BarShelf icon").tag(false)
                Text("Its own item").tag(true)
            }
            .disabled(!layout.canShareStrip || needsOwnItem)
            if !layout.canShareStrip {
                Text("This widget shows no text, and an icon cannot join the shared strip.")
            } else if needsOwnItem {
                Text("Two rows need their own item.")
            }
            if let index = sharedOrder.firstIndex(of: widget.id) {
                Divider()
                Button("Move Left") { move(from: index, by: -1) }.disabled(index == 0)
                Button("Move Right") { move(from: index, by: 1) }.disabled(index == sharedOrder.count - 1)
            }
            Button("Widget Settings…") {
                HubWindowController.shared.showWidgetSettings(widgetID: widget.id, page: .menuBar)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions for \(widget.displayName)")
    }

    private func move(from index: Int, by offset: Int) {
        guard sharedOrder.indices.contains(index + offset) else { return }
        let insertion = offset < 0 ? index - 1 : index + 2
        let before = sharedOrder.indices.contains(insertion) ? sharedOrder[insertion] : nil
        runtime.moveVisibleMenuBarWidget(widget.id, before: before, visibleIDs: sharedOrder)
    }

    /// What the item shows now, or why a switched-on item shows nothing.
    private func reading(isOn: Bool, isShown: Bool) -> String? {
        guard isOn else { return nil }
        guard isShown else {
            guard runtime.menuBarWidgetIDs.count >= MenuBarPolicy.maxEntries else { return nil }
            return String(localized: "Not shown: at most \(MenuBarPolicy.maxEntries) widgets fit. Turn another off to make room.")
        }
        if runtime.dormantMenuBarWidgetIDs.contains(widget.id) {
            return String(localized: "Hidden until its reading reaches the level you set")
        }
        if isCluster, MenuBarController.isCutFromCluster(widget.id, entries: store.entries) {
            return String(localized: "Not shown: at most \(MenuBarClusterPolicy.maxChips) chips fit. Turn another off to make room.")
        }
        return store.entries.first { $0.widgetID == widget.id }?.label
    }
}

private struct ClusterChipInspector: View {
    @ObservedObject var runtime: WidgetRuntime
    let widget: LoadedWidget
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label {
                Text(widget.displayName).font(.headline)
            } icon: {
                WidgetMark(widget: widget, runtime: runtime)
            }
            .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Spacing.stack) {
                Text("Icon", comment: "Menu bar chip appearance field")
                    .font(.callout.weight(.medium))
                MenuBarIconPicker(icon: Binding(
                    get: { runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id).icon },
                    set: { icon in runtime.updateMenuBarPlacement(for: widget.id) { $0.icon = icon } }
                ))
                Text("If the widget has several chips, only the first icon changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Spacing.stack) {
                LabeledContent("Chip color") { colorMenu }
                Text(ChipColorMenu.hint(for: runtime.prefs.effectiveAppearance(for: widget.manifest, widgetID: widget.id).accent))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            Button("Widget Settings…") {
                dismiss()
                HubWindowController.shared.showWidgetSettings(widgetID: widget.id, page: .menuBar)
            }
        }
        .padding(Spacing.m)
        .frame(width: SettingsMetrics.contentWidth / 2)
    }

    private var colorMenu: some View {
        ChipColorMenu(
            accent: runtime.prefs.effectiveAppearance(for: widget.manifest, widgetID: widget.id).accent,
            widgetName: widget.displayName
        ) { runtime.setAccent($0, for: widget.id) }
    }
}

/// The chip's color, which is the widget's accent: one pop-up for the chip
/// popover on the Menu Bar page and the widget's own Menu Bar tab.
struct ChipColorMenu: View {
    let accent: String?
    let widgetName: String
    let choose: (String?) -> Void

    /// The swatch `accent` names, or nil for a custom #RRGGBB color.
    static func swatch(for accent: String?) -> AccentPalette.Swatch? {
        AccentPalette.swatches.first { AccentPalette.matches($0.value, accent) }
    }

    static func hint(for accent: String?) -> String {
        let base = String(localized: "The widget's accent color, also used on its card.",
                          comment: "Under the Chip color pop-up")
        guard swatch(for: accent) == nil else { return base }
        return base + " " + String(localized: "Custom colors are on the Look tab.",
                                   comment: "Under the Chip color pop-up when the accent is a #RRGGBB color")
    }

    var body: some View {
        let color = WidgetAppearance(accent: accent).accentColor ?? .accentColor
        Menu {
            ForEach(AccentPalette.swatches) { swatch in
                Toggle(swatch.name, isOn: Binding(
                    get: { AccentPalette.matches(swatch.value, accent) },
                    set: { _ in choose(swatch.value) }
                ))
            }
        } label: {
            Image(nsImage: ColorSwatchImage.make(NSColor(color)))
        }
        .fixedSize()
        .accessibilityLabel("Chip color for \(widgetName)")
        .accessibilityValue(Self.swatch(for: accent)?.name ?? accent ?? "")
    }
}

/// A filled circle in one color with a hairline rim, as an image a menu
/// button or menu item shows in color.
enum ColorSwatchImage {
    static func make(_ color: NSColor, diameter: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            color.setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}
