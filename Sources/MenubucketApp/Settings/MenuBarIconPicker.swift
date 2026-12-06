import AppKit
import SwiftUI

/// Both menu bar editors and Create's Details step use the same curated
/// choices. Search also matches the symbol name, so typing a known name works
/// in any app language. `nil` is "Default": whatever the caller falls back to.
struct MenuBarIconPicker: View {
    @Binding var icon: String?
    /// The free-text disclosure's title and prompt.
    var advancedTitle: LocalizedStringKey = "Advanced"
    var advancedPrompt: LocalizedStringKey = "Emoji or SF Symbol name"
    /// A widget's own icon takes SF Symbols only: show the typed name's glyph
    /// and say when it names none.
    var symbolsOnly = false
    /// Rows shown before the grid scrolls; nil shows every icon.
    var maxGridRows: Int?
    @State private var query = ""
    @State private var advancedExpanded = false
    @State private var gridColumns = 1
    @FocusState private var focusedSymbol: String?

    struct Option: Identifiable {
        let symbol: String
        let name: String
        var keywords = ""

        var id: String { symbol }

        func matches(_ query: String) -> Bool {
            query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
                let term = String(word)
                return name.localizedStandardContains(term) || symbol.localizedStandardContains(term)
                    || keywords.localizedStandardContains(term)
            }
        }
    }

    static let options: [Option] = [
        Option(symbol: "square.grid.2x2", name: String(localized: "Grid"),
               keywords: String(localized: "squares tiles widget", comment: "Icon picker search keywords")),
        Option(symbol: "cpu", name: String(localized: "Processor"),
               keywords: String(localized: "CPU usage chip system", comment: "Icon picker search keywords")),
        Option(symbol: "memorychip", name: String(localized: "Memory"),
               keywords: String(localized: "RAM usage system", comment: "Icon picker search keywords")),
        Option(symbol: "wifi", name: String(localized: "Wi-Fi"),
               keywords: String(localized: "WiFi wireless internet", comment: "Icon picker search keywords")),
        Option(symbol: "network", name: String(localized: "Network", comment: "Gallery pack name"),
               keywords: String(localized: "data ethernet connection", comment: "Icon picker search keywords")),
        Option(symbol: "bolt.fill", name: String(localized: "Bolt"),
               keywords: String(localized: "power energy lightning", comment: "Icon picker search keywords")),
        Option(symbol: "chart.bar", name: String(localized: "Bar chart"),
               keywords: String(localized: "graph plots statistics", comment: "Icon picker search keywords")),
        Option(symbol: "chart.line.uptrend.xyaxis", name: String(localized: "Trend chart"),
               keywords: String(localized: "growth graph timeline metrics", comment: "Icon picker search keywords")),
        Option(symbol: "waveform", name: String(localized: "Waveform"),
               keywords: String(localized: "signal frequency audio", comment: "Icon picker search keywords")),
        Option(symbol: "thermometer.medium", name: String(localized: "Thermometer"),
               keywords: String(localized: "temperature heat degrees", comment: "Icon picker search keywords")),
        Option(symbol: "gauge.with.dots.needle.50percent", name: String(localized: "Gauge"),
               keywords: String(localized: "meter speed dial level", comment: "Icon picker search keywords")),
        Option(symbol: "battery.100percent", name: String(localized: "Battery"),
               keywords: String(localized: "charge power percentage", comment: "Icon picker search keywords")),
        Option(symbol: "internaldrive", name: String(localized: "Drive"),
               keywords: String(localized: "disk storage SSD space", comment: "Icon picker search keywords")),
        Option(symbol: "calendar", name: String(localized: "Calendar"),
               keywords: String(localized: "date schedule events", comment: "Icon picker search keywords")),
        Option(symbol: "clock", name: String(localized: "Clock"),
               keywords: String(localized: "time timer watch", comment: "Icon picker search keywords")),
        Option(symbol: "bell", name: String(localized: "Bell"),
               keywords: String(localized: "alert notification alarm", comment: "Icon picker search keywords")),
        Option(symbol: "cloud.sun", name: String(localized: "Weather"),
               keywords: String(localized: "forecast cloud sun rain", comment: "Icon picker search keywords")),
        Option(symbol: "sun.max", name: String(localized: "Sun"),
               keywords: String(localized: "daylight brightness sunny", comment: "Icon picker search keywords")),
        Option(symbol: "checkmark.circle", name: String(localized: "Checkmark"),
               keywords: String(localized: "done complete success", comment: "Icon picker search keywords")),
        Option(symbol: "cube.box", name: String(localized: "Box"),
               keywords: String(localized: "package container delivery", comment: "Icon picker search keywords")),
        Option(symbol: "tag", name: String(localized: "Tag"),
               keywords: String(localized: "label price version", comment: "Icon picker search keywords")),
        Option(symbol: "folder", name: String(localized: "Folder"),
               keywords: String(localized: "files directory", comment: "Icon picker search keywords")),
        Option(symbol: "terminal", name: String(localized: "Terminal"),
               keywords: String(localized: "command shell console", comment: "Icon picker search keywords")),
        Option(symbol: "gearshape", name: String(localized: "Gear"),
               keywords: String(localized: "settings preferences configuration", comment: "Icon picker search keywords")),
        Option(symbol: "shield", name: String(localized: "Shield"),
               keywords: String(localized: "security privacy protection", comment: "Icon picker search keywords")),
        Option(symbol: "headphones", name: String(localized: "Headphones"),
               keywords: String(localized: "listen sound audio", comment: "Icon picker search keywords")),
        Option(symbol: "music.note", name: String(localized: "Music note"),
               keywords: String(localized: "song media player", comment: "Icon picker search keywords")),
        Option(symbol: "speaker.wave.2", name: String(localized: "Speaker"),
               keywords: String(localized: "sound volume audio", comment: "Icon picker search keywords")),
        Option(symbol: "keyboard", name: String(localized: "Keyboard"),
               keywords: String(localized: "keys input typing shortcut", comment: "Icon picker search keywords")),
        Option(symbol: "sparkles", name: String(localized: "Sparkles"),
               keywords: String(localized: "magic stars highlight", comment: "Icon picker search keywords")),
    ]

    private var isDefault: Bool { icon?.isEmpty != false }

    var customIcon: String? {
        guard let icon, !icon.isEmpty, !Self.options.contains(where: { $0.symbol == icon }) else { return nil }
        return icon
    }

    func chooseDefault() { icon = nil }

    /// The typed name, when only SF Symbols count and it names none.
    var unknownSymbol: String? {
        guard symbolsOnly, let customIcon,
              NSImage(systemSymbolName: customIcon, accessibilityDescription: nil) == nil else { return nil }
        return customIcon
    }

    var advancedIcon: Binding<String> {
        Binding(
            get: { icon ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                icon = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    var body: some View {
        let matches = Self.options.filter { $0.matches(query) }
        VStack(alignment: .leading, spacing: Spacing.stack) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.stack) {
                    searchField.frame(minWidth: 4 * ControlMetrics.height)
                    selectionControls
                }
                VStack(alignment: .leading, spacing: Spacing.stack) {
                    searchField
                    selectionControls
                }
            }
            if matches.isEmpty {
                Text("No matching icons")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let maxGridRows {
                // Room for the rows and half of the next, so the cut-off
                // row says the grid scrolls.
                let rowsHeight = (Double(maxGridRows) + 0.5) * (ControlMetrics.height + Spacing.xxs)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        iconGrid(matches)
                    }
                    .frame(maxHeight: rowsHeight)
                    .onChange(of: focusedSymbol) { _, symbol in
                        if let symbol { withAnimation { proxy.scrollTo(symbol) } }
                    }
                }
            } else {
                iconGrid(matches)
            }
            DisclosureGroup(advancedTitle, isExpanded: $advancedExpanded) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.stack) {
                        TextField(advancedPrompt, text: advancedIcon)
                            .textFieldStyle(.roundedBorder)
                        if symbolsOnly, let typed = icon, !typed.isEmpty {
                            Image(systemName: unknownSymbol == nil ? typed : "questionmark.square.dashed")
                                .font(.body)
                                .frame(width: ControlMetrics.height, height: ControlMetrics.height)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    if unknownSymbol != nil {
                        Text("Unknown symbol. The default icon is used until the name matches an SF Symbol.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, Spacing.xxs)
            }
            .font(.caption)
        }
        .controlSize(.small)
        .onAppear { advancedExpanded = customIcon != nil }
        .onChange(of: customIcon) { previous, current in
            if previous == nil && current != nil { advancedExpanded = true }
        }
    }

    private var searchField: some View {
        TextField("Search icons", text: $query).textFieldStyle(.roundedBorder)
    }

    private var selectionControls: some View {
        HStack(spacing: Spacing.stack) {
            if let customIcon {
                Text("Custom: \(customIcon)")
                    .font(.caption)
                    .lineLimit(1)
                    .help(Text(verbatim: customIcon))
            }
            Button(action: chooseDefault) {
                Label("Default", systemImage: isDefault ? "checkmark.circle.fill" : "arrow.counterclockwise")
            }
            .fixedSize()
            .accessibilityAddTraits(isDefault ? .isSelected : [])
        }
    }

    private func iconGrid(_ matches: [Option]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: ControlMetrics.height), spacing: Spacing.xxs)],
                  spacing: Spacing.xxs) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, option in
                let selected = icon == option.symbol
                let focused = focusedSymbol == option.symbol
                Button {
                    icon = option.symbol
                    focusedSymbol = option.symbol
                } label: {
                    Image(systemName: option.symbol)
                        .font(.body)
                        .frame(maxWidth: .infinity)
                        .frame(height: ControlMetrics.height)
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        .background(selected ? Fill.hover : .clear,
                                    in: RoundedRectangle(cornerRadius: Radius.control))
                        .overlay {
                            if selected || focused {
                                RoundedRectangle(cornerRadius: Radius.control)
                                    .strokeBorder(Color.accentColor,
                                                  lineWidth: focused ? ControlMetrics.selectionRing : Spacing.hair)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focusedSymbol, equals: option.symbol)
                .focusEffectDisabled()
                .onMoveCommand { direction in
                    if let next = Self.move(from: index, direction: direction, columns: gridColumns, count: matches.count) {
                        focusedSymbol = matches[next].symbol
                    }
                }
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(option.name)
            }
        }
        .onGeometryChange(for: Int.self, of: { proxy in
            max(1, Int((proxy.size.width + Spacing.xxs) / (ControlMetrics.height + Spacing.xxs)))
        }) { gridColumns = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icons")
    }

    static func move(from index: Int, direction: MoveCommandDirection, columns: Int, count: Int) -> Int? {
        guard columns > 0, (0..<count).contains(index) else { return nil }
        let next: Int
        switch direction {
        case .left: next = index % columns == 0 ? index : index - 1
        case .right: next = index % columns == columns - 1 ? index : index + 1
        case .up: next = index - columns
        case .down: next = index + columns
        @unknown default: return nil
        }
        return next != index && (0..<count).contains(next) ? next : nil
    }
}
