import AppKit
import MenubucketCore
import SwiftUI

// MARK: - Card

/// One registry widget in the grid. Clicking (or Return on a focused card)
/// opens its detail page; the quick Install/Update button installs in place.
struct GalleryCard: View {
    let entry: RegistryWidgetEntry
    /// The entry's name as the shelf shows it (`GalleryEntryText.title`).
    private var displayName: String { GalleryEntryText.title(for: entry) }
    let isInstalled: Bool
    /// Registry advertises a newer version than the installed widget.json.
    let updateAvailable: Bool
    /// PATH status of `entry.requires`; `nil` while the probe is pending.
    let requirementStatus: RequirementChecker.Status?
    let install: () -> Void
    /// Opens the detail page. Nil renders a static card (screenshots).
    var openDetails: (() -> Void)?

    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    private var accent: Color {
        GalleryIconTile.accent(for: entry)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            screenshotPreview
            HStack(alignment: .top, spacing: Spacing.s) {
                GalleryIconTile(entry: entry, size: 40)
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text(displayName)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: Spacing.xxs) {
                        // Most widgets are workflows; naming that on every card is
                        // noise. A command or script runs something, which is
                        // worth a quiet word.
                        if let kind = entry.kind, kind != "workflow" {
                            GalleryTypeBadge(kind: kind)
                        }
                        if let category = entry.category, !category.isEmpty {
                            Text(GalleryEntryText.categoryLabel(category))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let version = entry.version {
                            Text("v\(version)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                installControl
            }
            if let description = GalleryEntryText.description(for: entry) {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // Two lines held even for a one-line summary, so cards
                    // in a row end at the same height.
                    .lineLimit(2, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Spacing.xxs) {
                requiresBadge
                permissionIcons
                Spacer(minLength: 0)
            }
        }
        .padding(Spacing.s)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardSurface()
        .overlay(focusRing)
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .modifier(OpensDetail(
            open: openDetails, isFocused: $isFocused, isHovered: $isHovered
        ))
        // VoiceOver reads the card as one element: name, type, status, and
        // what it needs; the default action opens details, Install is a
        // named action.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(statusText)
        .accessibilityHint(openDetails == nil ? "" : "Opens the widget’s details")
        .accessibilityAddTraits(openDetails == nil ? [] : .isButton)
        .accessibilityAction { openDetails?() }
        .accessibilityActions {
            if let title = quickActionTitle {
                Button(title, action: install)
            }
        }
    }

    @ViewBuilder
    private var focusRing: some View {
        if isFocused {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
        } else if isHovered {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var accessibilityName: String {
        var parts = [displayName]
        if let kind = entry.kind { parts.append(String(localized: "\(WidgetTypeName.name(kind)) widget", comment: "Accessibility: widget type, e.g. Command widget")) }
        if let description = GalleryEntryText.description(for: entry) { parts.append(description) }
        if let requires = entry.requires, !requires.isEmpty {
            parts.append(requirementStyle.accessibilityLabel(requires))
        }
        return parts.joined(separator: ", ")
    }

    private var statusText: String {
        GalleryCard.status(
            entry: entry, isInstalled: isInstalled, updateAvailable: updateAvailable
        )
    }

    /// Install state in words, shared with the detail page.
    static func status(
        entry: RegistryWidgetEntry, isInstalled: Bool, updateAvailable: Bool
    ) -> String {
        if updateAvailable { return String(localized: "Installed, update available") }
        if isInstalled { return String(localized: "Installed") }
        if let needs = GalleryModel.needsNewerHost(entry) { return needs }
        return String(localized: "Not installed")
    }

    private var quickActionTitle: String? {
        if updateAvailable { return String(localized: "Update", comment: "Button: install a newer version of a widget") }
        if isInstalled || GalleryModel.needsNewerHost(entry) != nil { return nil }
        return String(localized: "Install")
    }

    @ViewBuilder
    private var installControl: some View {
        // Not installed and this BarShelf would refuse it: say so rather
        // than offer Install. (Installed, it just shows Installed — the
        // newer version is held back by `updateAvailable`.)
        if let needs = GalleryModel.needsNewerHost(entry), !isInstalled {
            Text(needs)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Update BarShelf to install this widget")
        } else if updateAvailable {
            // Quiet in the grid, where every card has one; the detail
            // page, with a single action, fills it with the accent.
            // The same weight as Install and as a pack's Install All: the
            // grid's one action per card, never louder on one card.
            Button("Update", action: install)
                .buttonStyle(.glass(.secondary))
                .controlSize(.small)
                .help("A newer version is in the online widget list")
                .accessibilityLabel("Update \(displayName)")
        } else if isInstalled {
            // The same green as the detail page's status.
            Label("Installed", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(StatusTone.success.color)
                .contextMenu { Button("Reinstall", action: install) }
                .help("Installed. Reinstall from its details page or by right-clicking.")
        } else {
            Button("Install", action: install)
                .buttonStyle(.glass(.secondary))
                .controlSize(.small)
                .accessibilityLabel("Install \(displayName)")
        }
    }

    /// External requirement badge (`requires` registry field): flags widgets
    /// that need a CLI or runtime installed first (e.g. "Deno").
    ///
    /// Colour reflects the PATH probe (display-only — never blocks install),
    /// and the symbol and text carry the same verdict.
    @ViewBuilder
    private var requiresBadge: some View {
        if let requires = entry.requires,
           !requires.trimmingCharacters(in: .whitespaces).isEmpty {
            let style = requirementStyle
            Label(style.text(requires), systemImage: style.symbol)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.hair)
                .background(style.color.opacity(Fill.Wash.medium), in: Capsule())
                .foregroundStyle(style.color)
                .help(style.help(requires))
        }
    }

    private struct RequirementStyle {
        let color: Color
        let symbol: String
        let text: (String) -> String
        let help: (String) -> String
        let accessibilityLabel: (String) -> String
    }

    private var requirementStyle: RequirementStyle {
        switch requirementStatus {
        case .satisfied:
            return RequirementStyle(
                color: StatusTone.success.color,
                symbol: "checkmark.seal",
                text: { String(localized: "\($0) ready", comment: "A required tool, e.g. Deno ready") },
                help: { String(localized: "\($0) was found on your Mac") },
                accessibilityLabel: { String(localized: "needs \($0), which is installed") }
            )
        case .missing:
            return RequirementStyle(
                color: StatusTone.warning.color,
                symbol: "exclamationmark.triangle",
                text: { String(localized: "\($0) — not installed") },
                help: {
                    String(localized: "This widget needs \($0) installed on your Mac. You can still install the widget now.")
                },
                accessibilityLabel: { String(localized: "needs \($0), which is not installed") }
            )
        case .unknown, nil:
            return RequirementStyle(
                color: .secondary,
                symbol: "wrench.and.screwdriver",
                text: { String(localized: "Requires \($0)") },
                help: { String(localized: "This widget needs \($0) installed on your Mac") },
                accessibilityLabel: { String(localized: "needs \($0)") }
            )
        }
    }

    private var screenshotPreview: some View {
        GalleryWidgetPreview(entry: entry)
    }

    /// Compact permission icons; the detail page spells each one out.
    @ViewBuilder
    private var permissionIcons: some View {
        let lines = GalleryPermissionText.lines(for: entry.permissions)
        if !lines.isEmpty {
            HStack(spacing: Spacing.xxs) {
                ForEach(lines, id: \.self) { line in
                    // Symbol and word: a bare globe said nothing.
                    Label(line.label, systemImage: line.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.caption2)
                        .lineLimit(1)
                        .padding(.horizontal, Spacing.stack)
                        .padding(.vertical, Spacing.hair)
                        .background(Fill.pressed, in: Capsule())
                        .foregroundStyle(.secondary)
                        .help(line.short)
                }
            }
        }
    }
}

/// Click, hover, and keyboard focus for a card that opens a detail page.
private struct OpensDetail: ViewModifier {
    let open: (() -> Void)?
    var isFocused: FocusState<Bool>.Binding
    @Binding var isHovered: Bool

    func body(content: Content) -> some View {
        if let open {
            content
                .onTapGesture(perform: open)
                .onHover { isHovered = $0 }
                .focusable(interactions: .activate)
                .focused(isFocused)
                .focusEffectDisabled()
                .onKeyPress(.return) { open(); return .handled }
                .onKeyPress(.space) { open(); return .handled }
        } else {
            content
        }
    }
}

// MARK: - Shared pieces (card + detail page)

/// App Store-style identity tile: the entry's accent with a white glyph.
struct GalleryIconTile: View {
    let entry: RegistryWidgetEntry
    var size: CGFloat = 40

    /// The entry's registry `accent` (same vocabulary as widget
    /// `appearance.accent`), falling back to the system accent.
    static func accent(for entry: RegistryWidgetEntry) -> Color {
        WidgetAppearance(accent: entry.accent).accentColor ?? .accentColor
    }

    var body: some View {
        // The same tile a widget's card and Shelf chip carry once installed.
        CardIconTile(symbol: entry.icon ?? "app.dashed", color: Self.accent(for: entry), size: size)
    }
}

/// Command / Workflow / Script, as a tinted capsule with its name.
struct GalleryTypeBadge: View {
    let kind: String

    var body: some View {
        Pill(text: WidgetTypeName.name(kind))
    }
}

/// Registry artwork and its native fallback share one band, including while
/// the image loads. The registry supplies a single light, English screenshot.
struct GalleryWidgetPreview: View {
    let entry: RegistryWidgetEntry
    var height: CGFloat = 120

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name = GalleryEntryText.title(for: entry)
        let language = WidgetLocalization.appLanguage
        // A native sample matches every appearance and language, so it wins
        // over the single light English screenshot wherever there is one.
        let url = GalleryPreviewStandIn.hasSample(entry)
            ? nil
            : GalleryLinks.screenshotURL(entry, colorScheme: colorScheme, language: language)

        RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xs), style: .continuous)
            .fill(Fill.card)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if let url {
                    AsyncImage(url: url) { phase in
                        if case let .success(image) = phase {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .padding(Spacing.xs)
                                .accessibilityLabel("Preview of \(name)")
                        } else {
                            standIn
                        }
                    }
                } else {
                    standIn
                }
            }
            .clipShape(RoundedRectangle(
                cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xs), style: .continuous
            ))
    }

    private var standIn: some View {
        GalleryPreviewStandIn(entry: entry)
    }
}

struct GalleryPreviewStandIn: View {
    let entry: RegistryWidgetEntry

    private static let cardWidth = Spacing.xl * 7
    private static let sampleDate = Date(timeIntervalSince1970: 1_790_294_400)

    private var accent: Color { GalleryIconTile.accent(for: entry) }
    private var locale: Locale { Locale(identifier: WidgetLocalization.appLanguage) }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [accent.opacity(Fill.Wash.soft), .clear],
                startPoint: .top, endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: Spacing.stack) {
                HStack(spacing: Spacing.stack) {
                    GalleryIconTile(entry: entry, size: ControlMetrics.keyCap)
                    Text(GalleryEntryText.title(for: entry))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }

                if GalleryEntryText.isOfficial(entry), entry.id == "dev.barshelf.calendar" {
                    calendarWeek
                } else if let sample {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text(verbatim: sample.value)
                            .font(Typography.metric(.compact))
                            .tracking(Typography.metricTracking(.compact))
                            .lineLimit(1)
                            .minimumScaleFactor(Typography.compactScale)
                            .layoutPriority(1)
                        Text(verbatim: sample.context)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    // The same visual vocabulary as a shelf metric: one
                    // reading, context, and an accent for its meter.
                    if let progress = sample.progress {
                        GeometryReader { geometry in
                            Capsule()
                                .fill(accent)
                                .frame(width: geometry.size.width * progress)
                        }
                        .frame(height: Spacing.hair)
                        .background(Capsule().fill(Fill.track))
                    }
                } else if let description = GalleryEntryText.description(for: entry) {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.s)
            .frame(width: Self.cardWidth)
            .cardSurface(radius: Radius.control)
            .elevation(.control)
            .padding(Spacing.xs)
        }
        .accessibilityHidden(true)
    }

    private var calendarWeek: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let start = calendar.dateInterval(of: .weekOfYear, for: Self.sampleDate)?.start ?? Self.sampleDate
        return HStack(spacing: Spacing.xxs) {
            ForEach(0..<7) { offset in
                if let day = calendar.date(byAdding: .day, value: offset, to: start) {
                    let selected = calendar.isDate(day, inSameDayAs: Self.sampleDate)
                    VStack(spacing: Spacing.hair) {
                        Text(day.formatted(.dateTime.weekday(.narrow).locale(locale)))
                            .foregroundStyle(.secondary)
                        Text(day.formatted(.dateTime.day().locale(locale)))
                            .font(.caption.monospacedDigit().weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? accent : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xxs)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: Radius.key).fill(accent.opacity(Fill.Wash.soft))
                        }
                    }
                }
            }
        }
        .font(.caption2)
    }

    /// Whether the stand-in draws a sample reading (or the calendar week)
    /// rather than just the description.
    static func hasSample(_ entry: RegistryWidgetEntry) -> Bool {
        GalleryEntryText.isOfficial(entry)
            && (entry.id == "dev.barshelf.calendar" || GalleryPreviewStandIn(entry: entry).sample != nil)
    }

    private struct Sample {
        let value: String
        let context: String
        var progress: CGFloat?
    }

    /// Static sample data gives the preview a stable size and avoids running
    /// an installed widget, asking for access, or exposing personal data.
    private var sample: Sample? {
        guard GalleryEntryText.isOfficial(entry) else { return nil }
        let weekday = Self.sampleDate.formatted(.dateTime.weekday(.wide).locale(locale))
        switch entry.id {
        case "dev.barshelf.today":
            return Sample(
                value: Self.sampleDate.formatted(.dateTime.month(.abbreviated).day().locale(locale)),
                context: weekday
            )
        case "dev.barshelf.clock", "dev.barshelf.world-clock":
            return Sample(value: "09:41", context: weekday)
        case "dev.barshelf.weather":
            return Sample(value: "18°", context: String(localized: "Partly cloudy", comment: "Sample weather in the Gallery"))
        case "dev.barshelf.battery-meter", "dev.barshelf.bluetooth-battery":
            return Sample(value: 0.8.formatted(.percent.locale(locale)), context: "", progress: 0.8)
        case "dev.barshelf.system":
            return Sample(value: 0.24.formatted(.percent.locale(locale)), context: "CPU", progress: 0.24)
        case "dev.barshelf.sensors":
            return Sample(value: "42°", context: "CPU")
        case "dev.barshelf.air-quality":
            return Sample(value: "23", context: "PM2.5")
        case "dev.barshelf.internet-quality":
            return Sample(value: "16 ms", context: String(localized: "Latency", comment: "Sample network metric in the Gallery"))
        case "dev.barshelf.focus-timer", "dev.barshelf.break-reminder":
            return Sample(value: "25:00", context: "")
        default:
            return nil
        }
    }
}

/// Registry URLs the gallery will open or load. Only `http(s)` and `file`
/// schemes; a bare relative path (unresolvable without the registry base)
/// yields nil.
enum GalleryLinks {
    static func screenshotURL(_ entry: RegistryWidgetEntry, colorScheme: ColorScheme, language: String) -> URL? {
        guard colorScheme == .light, Locale(identifier: language).language.languageCode?.identifier == "en" else {
            return nil
        }
        return url(entry.screenshot)
    }

    static func readmeURL(_ entry: RegistryWidgetEntry) -> URL? {
        url(entry.readme)
    }

    static func homepageURL(_ entry: RegistryWidgetEntry) -> URL? {
        url(entry.homepage)
    }

    /// Where the widget is downloaded from, when that is a web page.
    static func sourceURL(_ entry: RegistryWidgetEntry) -> URL? {
        guard entry.install.bundled == nil else { return nil }
        guard let url = url(entry.install.url), url.scheme?.lowercased() != "file" else {
            return nil
        }
        return url
    }

    private static func url(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "file"
        else { return nil }
        return url
    }
}
