import SwiftUI

/// Both menu bar editors use the same curated choices. Search also matches
/// the symbol name, so typing a known name works in any app language.
struct MenuBarIconPicker: View {
    @Binding var icon: String?
    @State private var query = ""
    @State private var advancedExpanded = false

    struct Option: Identifiable {
        let symbol: String
        let name: String

        var id: String { symbol }

        func matches(_ query: String) -> Bool {
            query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
                name.localizedStandardContains(String(word)) || symbol.localizedStandardContains(String(word))
            }
        }
    }

    static let options: [Option] = [
        Option(symbol: "cpu", name: String(localized: "Processor")),
        Option(symbol: "memorychip", name: String(localized: "Memory")),
        Option(symbol: "wifi", name: String(localized: "Wi-Fi")),
        Option(symbol: "network", name: String(localized: "Network", comment: "Gallery pack name")),
        Option(symbol: "bolt.fill", name: String(localized: "Bolt")),
        Option(symbol: "chart.bar", name: String(localized: "Bar chart")),
        Option(symbol: "waveform", name: String(localized: "Waveform")),
        Option(symbol: "thermometer.medium", name: String(localized: "Thermometer")),
        Option(symbol: "battery.100percent", name: String(localized: "Battery")),
        Option(symbol: "calendar", name: String(localized: "Calendar")),
        Option(symbol: "clock", name: String(localized: "Clock")),
        Option(symbol: "bell", name: String(localized: "Bell")),
        Option(symbol: "sun.max", name: String(localized: "Sun")),
        Option(symbol: "moon", name: String(localized: "Moon")),
        Option(symbol: "star", name: String(localized: "Star")),
        Option(symbol: "heart", name: String(localized: "Heart")),
        Option(symbol: "checkmark.circle", name: String(localized: "Checkmark")),
        Option(symbol: "tag", name: String(localized: "Tag")),
        Option(symbol: "folder", name: String(localized: "Folder")),
        Option(symbol: "terminal", name: String(localized: "Terminal")),
        Option(symbol: "gearshape", name: String(localized: "Gear")),
        Option(symbol: "shield", name: String(localized: "Shield")),
        Option(symbol: "headphones", name: String(localized: "Headphones")),
        Option(symbol: "music.note", name: String(localized: "Music note")),
    ]

    private var isDefault: Bool { icon?.isEmpty != false }

    var body: some View {
        let matches = Self.options.filter { $0.matches(query) }
        VStack(alignment: .leading, spacing: Spacing.stack) {
            HStack(spacing: Spacing.stack) {
                TextField("Search icons", text: $query)
                    .textFieldStyle(.roundedBorder)
                Button {
                    icon = nil
                } label: {
                    Label("Default", systemImage: isDefault ? "checkmark.circle.fill" : "arrow.counterclockwise")
                }
                .fixedSize()
                .accessibilityAddTraits(isDefault ? .isSelected : [])
            }
            if matches.isEmpty {
                Text("No matching icons")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: ControlMetrics.height), spacing: Spacing.xxs)],
                          spacing: Spacing.xxs) {
                    ForEach(matches) { option in
                        let selected = icon == option.symbol
                        Button {
                            icon = option.symbol
                        } label: {
                            Image(systemName: option.symbol)
                                .font(.body)
                                .frame(maxWidth: .infinity)
                                .frame(height: ControlMetrics.height)
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                .background(selected ? Fill.hover : .clear,
                                            in: RoundedRectangle(cornerRadius: Radius.control))
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: Radius.control)
                                            .strokeBorder(Color.accentColor, lineWidth: Spacing.hair)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(option.name)
                    }
                }
            }
            DisclosureGroup("Advanced", isExpanded: $advancedExpanded) {
                TextField("Emoji or SF Symbol name", text: Binding(
                    get: { icon ?? "" },
                    set: { value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        icon = trimmed.isEmpty ? nil : trimmed
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .padding(.top, Spacing.xxs)
            }
            .font(.caption)
        }
        .controlSize(.small)
    }
}
