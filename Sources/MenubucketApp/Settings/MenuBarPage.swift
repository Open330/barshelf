import MenubucketCore
import SwiftUI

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

    init(appPrefs: AppPrefs, runtime: WidgetRuntime) {
        self.appPrefs = appPrefs
        self.runtime = runtime
        self.store = runtime.menuBar
    }

    private var isCluster: Bool { appPrefs.preferences.menuBarLayout == .cluster }

    var body: some View {
        SettingsPage(.menuBar) {
            MenuBarHiddenBanner { id in runtime.widgets.first { $0.id == id }?.displayName }
            layoutSection
            appearanceSection
            itemsSection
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
        MenuBarClusterPolicy.chips(from: store.entries.filter { !$0.isEmpty }) {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
        }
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
                    ? "One small chip per widget beside the BarShelf icon. Point at a chip to see its reading, click it to open its card, then press ← → for the others."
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
            MenuBarStage(caption: "Point at a chip to see it open, as it does in the menu bar.") {
                ClusterStageItems(
                    chips: chips,
                    color: { runtime.chipColor(for: $0.widgetID) ?? .controlAccentColor },
                    markSymbol: symbol,
                    look: appPrefs.preferences.menuBarChips
                )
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
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Appearance")
                    Text(appearanceSummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
        case .solid: String(localized: "Solid", comment: "Chip style: a disc filled with the widget's colour")
        case .soft: String(localized: "Soft", comment: "Chip style: a light wash of the widget's colour")
        case .mono: String(localized: "Mono", comment: "Chip style: no colour, the menu bar's text colour")
        }
        let tone: String = switch look.tone {
        case .vivid: String(localized: "Vivid", comment: "Chip colour strength")
        case .balanced: String(localized: "Balanced", comment: "Chip colour strength")
        case .muted: String(localized: "Muted", comment: "Chip colour strength")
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
            Text("Solid", comment: "Chip style: a disc filled with the widget's colour").tag(ChipAppearance.Style.solid)
            Text("Soft", comment: "Chip style: a light wash of the widget's colour").tag(ChipAppearance.Style.soft)
            Text("Mono", comment: "Chip style: no colour, the menu bar's text colour").tag(ChipAppearance.Style.mono)
        }
        chipChoice(
            "Colour strength",
            caption: look.style == .mono
                ? "Mono chips have no colour, so this changes nothing."
                : "Every chip gets the same lightness and strength, whichever colour its widget has.",
            selection: chipBinding(\.tone)
        ) {
            Text("Vivid", comment: "Chip colour strength").tag(ChipAppearance.Tone.vivid)
            Text("Balanced", comment: "Chip colour strength").tag(ChipAppearance.Tone.balanced)
            Text("Muted", comment: "Chip colour strength").tag(ChipAppearance.Tone.muted)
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
        case .solid: return "A disc in the widget's colour, with a white icon."
        case .soft: return "A light wash of the widget's colour, with the icon in that colour."
        case .mono: return "No colour: chips take the menu bar's text colour, like the items around them."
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
                    MenuBarItemRow(runtime: runtime, widget: widget, isCluster: isCluster)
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
                ? "Chips appear left to right in this order. At most \(MenuBarPolicy.maxEntries) widgets are shown; colours come from each widget's accent."
                : "Items that share the BarShelf icon appear next to it in this order. An item of its own can be moved by holding ⌘ and dragging it in the menu bar.")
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
        let order = runtime.menuBarMoveOrder
        let shown = runtime.menuBarWidgetIDs
        return runtime.menuBarCandidates.sorted { a, b in
            let ai = order.firstIndex(of: a.id), bi = order.firstIndex(of: b.id)
            switch (shown.contains(a.id), shown.contains(b.id)) {
            case (true, false): return true
            case (false, true): return false
            default:
                if let ai, let bi { return ai < bi }
                return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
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

/// One widget that can show a value in the menu bar.
private struct MenuBarItemRow: View {
    @ObservedObject var runtime: WidgetRuntime
    /// Watched so the reading beside the switch follows the menu bar.
    @ObservedObject var store: MenuBarStatusStore
    let widget: LoadedWidget
    /// Every item is a chip: no placement to choose, and every chip moves.
    let isCluster: Bool

    init(runtime: WidgetRuntime, widget: LoadedWidget, isCluster: Bool) {
        self.runtime = runtime
        self.store = runtime.menuBar
        self.widget = widget
        self.isCluster = isCluster
    }

    var body: some View {
        let placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id)
        let isShown = runtime.menuBarWidgetIDs.contains(widget.id)
        // Switched on but past the limit is still on: the switch says what
        // the user chose, the line under it why nothing appears.
        let isOn = isShown || placement.enabled
        VStack(alignment: .leading, spacing: Spacing.xs) {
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

            if isShown {
                HStack(spacing: Spacing.xs) {
                    if !isCluster {
                    Picker("Placement", selection: Binding(
                        get: { placement.separate },
                        set: { value in runtime.updateMenuBarPlacement(for: widget.id) { $0.separate = value } }
                    )) {
                        Text("Next to the BarShelf icon").tag(false)
                        Text("Its own item").tag(true)
                    }
                    .labelsHidden()
                    .accessibilityLabel("Placement for \(widget.displayName)")
                    .fixedSize()
                    }

                    if isCluster || !placement.separate {
                        Button {
                            runtime.moveInMenuBar(widget.id, by: -1)
                        } label: {
                            Image(systemName: "arrow.left")
                        }
                        .disabled(!runtime.canMoveInMenuBar(widget.id, by: -1))
                        .help("Move left")
                        .accessibilityLabel("Move \(widget.displayName) left")
                        Button {
                            runtime.moveInMenuBar(widget.id, by: 1)
                        } label: {
                            Image(systemName: "arrow.right")
                        }
                        .disabled(!runtime.canMoveInMenuBar(widget.id, by: 1))
                        .help("Move right")
                        .accessibilityLabel("Move \(widget.displayName) right")
                    }

                    if isCluster {
                        ClusterChipControls(runtime: runtime, widget: widget, placement: placement)
                    }

                    Spacer()
                    Button("Customize…") {
                        HubWindowController.shared.showWidgetSettings(widgetID: widget.id, page: .menuBar)
                    }
                    .help(isCluster
                        ? "Icon, alerts, and what a click does"
                        : "Label, icon, graph, alerts, and what a click does")
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, Spacing.hair)
    }

    /// What the item shows right now — or why a switched-on item shows
    /// nothing, which would otherwise look broken.
    private func reading(isOn: Bool, isShown: Bool) -> String? {
        guard isOn else { return nil }
        guard isShown else {
            // Not for an item waiting on something else (its permissions).
            guard runtime.menuBarWidgetIDs.count >= MenuBarPolicy.maxEntries else { return nil }
            return String(localized: "Not shown: at most \(MenuBarPolicy.maxEntries) widgets fit. Turn another off to make room.")
        }
        if runtime.dormantMenuBarWidgetIDs.contains(widget.id) {
            return String(localized: "Hidden until its reading reaches the level you set")
        }
        return store.entries.first { $0.widgetID == widget.id }?.label
    }
}

/// What a chip can change without leaving the page: the icon on its face and
/// the colour it is drawn in (the widget's accent, shared with its card).
private struct ClusterChipControls: View {
    @ObservedObject var runtime: WidgetRuntime
    let widget: LoadedWidget
    let placement: MenuBarPlacement

    var body: some View {
        TextField(
            "",
            text: Binding(
                get: { placement.icon ?? "" },
                set: { value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    runtime.updateMenuBarPlacement(for: widget.id) { $0.icon = trimmed.isEmpty ? nil : trimmed }
                }
            ),
            prompt: Text("Icon", comment: "Placeholder: a chip's icon (SF Symbol or emoji)")
        )
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .frame(width: 90)
        .help("An emoji, or a symbol name from SF Symbols, such as star.fill. Leave it empty for the widget’s icon.")
        .accessibilityLabel("Chip icon for \(widget.displayName)")

        let current = runtime.prefs.effectiveAppearance(for: widget.manifest, widgetID: widget.id).accent
        Menu {
            ForEach(AccentPalette.swatches) { swatch in
                Toggle(swatch.name, isOn: Binding(
                    get: { AccentPalette.matches(swatch.value, current) },
                    set: { _ in runtime.setAccent(swatch.value, for: widget.id) }
                ))
            }
        } label: {
            // A menu button draws its label through AppKit, which drops a
            // SwiftUI shape: a drawn, non-template image keeps its colour.
            Image(nsImage: ColorSwatchImage.make(NSColor(WidgetAppearance(accent: current).accentColor ?? .accentColor)))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Chip colour")
        .accessibilityLabel("Chip colour for \(widget.displayName)")
    }
}

/// A filled circle in one colour with a hairline rim, as an image a menu
/// button or menu item shows in colour.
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
