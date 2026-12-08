import AppKit
import MenubucketCore
import SwiftUI

/// One widget's card, shown from its own menu bar item or a cluster chip.
///
/// Every widget gets the same frame here, whatever it draws: a header with
/// its mark, name and freshness, the controls (its own "open" action made
/// visible, refresh, settings), the reading it shows in the menu bar large
/// beside its recent trend, then the widget's own content, and the keys at
/// the bottom. The content is the same `WidgetCardView` the shelf draws, so
/// nothing has to be maintained twice.
struct MenuBarWidgetPopover: View {
    let widget: LoadedWidget
    let runtime: WidgetRuntime
    @ObservedObject private var appPrefs: AppPrefs
    /// ← → move to the neighbouring chip (cluster layout only).
    var switchesWithArrows: Bool
    let clusterIdentity: ClusterCardIdentity?

    init(
        widget: LoadedWidget, runtime: WidgetRuntime, switchesWithArrows: Bool = false,
        clusterIdentity: ClusterCardIdentity? = nil
    ) {
        self.widget = widget
        self.runtime = runtime
        self.switchesWithArrows = switchesWithArrows
        self.clusterIdentity = clusterIdentity
        self.appPrefs = runtime.appPrefs
    }

    /// Room for two-column rows without reading as a window.
    static let width: CGFloat = 330
    /// Past this the content scrolls rather than growing off the screen.
    static let maximumHeight: CGFloat = 560

    var body: some View {
        MenuBarCardFrame(
            widget: widget,
            runtime: runtime,
            model: runtime.cardModel(for: widget.id),
            history: runtime.readingHistory,
            switchesWithArrows: switchesWithArrows,
            clusterIdentity: clusterIdentity
        )
        .frame(width: Self.width)
        .frame(maxHeight: Self.maximumHeight)
        .overlay { ToastOverlay(surface: .menuBarCard) }
        .environment(\.toastSurface, .menuBarCard)
        .environment(\.cardTextSize, appPrefs.preferences.cardTextSize)
    }
}

private struct MenuBarCardFrame: View {
    let widget: LoadedWidget
    let runtime: WidgetRuntime
    @ObservedObject var model: WidgetCardModel
    @ObservedObject var history: ReadingHistory
    let switchesWithArrows: Bool
    let clusterIdentity: ClusterCardIdentity?
    @Environment(\.cardTextSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.capturesStillFrame) private var capturesStillFrame
    @State private var readingArrived = false

    private var arrivalAnimation: Animation? {
        guard clusterIdentity != nil else { return nil }
        return Motion.chipArrival(reduceMotion: reduceMotion, stillFrame: capturesStillFrame)
    }

    private var readingStartsAtChip: Bool { !readingArrived && arrivalAnimation != nil }

    private var snapshot: WidgetSnapshot { model.snapshot }

    /// Past the same threshold that dims the menu bar item it opened from.
    /// Keep the dimmed reading in sync with the chip and explain it in the footer.
    private var isStale: Bool {
        guard snapshot.updatedAt != nil, model.overlay == nil else { return false }
        return runtime.readingIsStale(widget, updatedAt: snapshot.updatedAt)
    }

    var body: some View {
        let snapshot = model.snapshot
        let hero = heroContent
        VStack(alignment: .leading, spacing: Spacing.s) {
            header(compactReading: hero == nil && model.overlay == nil && snapshot.error == nil
                   ? clusterIdentity?.chip.value.nilIfNoReading : nil)
            if let hero {
                MenuBarCardHero(content: hero, startsAtChip: readingStartsAtChip && hero.matchesChip(clusterIdentity?.chip))
                    .opacity(isStale ? Fill.staleOpacity : 1)
            }
            // As tall as the content; a scroll view only when the content
            // does not fit, since a scroll view always takes all the height
            // it is offered and would hold the card at its maximum.
            ViewThatFits(in: .vertical) {
                content(snapshot: snapshot)
                ScrollView(.vertical) { content(snapshot: snapshot) }
            }
            footer
        }
        .padding(Spacing.s)
        .task(id: clusterIdentity?.chip.id) {
            guard let animation = arrivalAnimation else {
                readingArrived = true
                return
            }
            withTransaction(Transaction(animation: nil)) { readingArrived = false }
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(animation) { readingArrived = true }
        }
    }

    private var heroContent: MenuBarCardHero.Content? {
        guard model.overlay == nil, snapshot.error == nil else { return nil }
        let hero = MenuBarCardHero.Content(
            widget: widget, snapshot: snapshot, history: history.values[widget.id] ?? [], chip: clusterIdentity?.chip
        )
        return hero ?? MenuBarCardHero.Content.placeholder(widget: widget, snapshot: snapshot)
    }

    private func content(snapshot: WidgetSnapshot) -> some View {
        WidgetCardView(widget: widget, runtime: runtime, placement: .menuBar, menuBarSnapshot: snapshot)
            .opacity(isStale ? Fill.staleOpacity : 1)
    }

    // MARK: Header

    /// The name and freshness belong to the card and scale. The mark and
    /// icon-only controls use their usual sizes.
    private func header(compactReading: String?) -> some View {
        HStack(spacing: Spacing.xs) {
            if let clusterIdentity {
                ClusterChipFace(
                    chip: clusterIdentity.chip, color: Color(nsColor: clusterIdentity.color),
                    emphasis: .active, showsRing: false, look: clusterIdentity.look
                )
                .accessibilityHidden(true)
            } else {
                WidgetMark(widget: widget, runtime: runtime, size: 22)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(widget.displayName)
                    .cardFont(.headline)
                    .lineLimit(Typography.cardScale(textSize) > 1 ? 2 : 1)
                    .accessibilityAddTraits(.isHeader)
                if let compactReading, !compactReading.isEmpty {
                    Text(verbatim: compactReading)
                        .cardFont(.caption, weight: .semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .opacity(isStale ? Fill.staleOpacity : 1)
                        .modifier(ClusterReadingPose(startsAtChip: readingStartsAtChip))
                }
                if let updatedAt = snapshot.updatedAt, model.overlay == nil {
                    FreshnessText(updatedAt: updatedAt, staleAfter: MenuBarPolicy.stalenessThreshold(
                        interval: runtime.effectiveReadingInterval(for: widget)
                    ))
                }
            }
            Spacer(minLength: Spacing.xxs)
            if snapshot.isLoading, snapshot.viewTree != nil {
                ProgressView().controlSize(.mini)
                    .accessibilityLabel("Refreshing")
            }
            Button { runtime.requestRefresh(widgetID: widget.id, feedbackOn: .menuBarCard) } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.icon)
            .hoverHint("Refresh", key: "⌘R")
            .accessibilityLabel("Refresh \(widget.displayName)")
            Button {
                let id = widget.id
                Task { @MainActor in HubWindowController.shared.showWidgetSettings(widgetID: id) }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.icon)
            .hoverHint("Settings…", key: "⌘,")
            .accessibilityLabel("Settings for \(widget.displayName)")
        }
    }

    // MARK: Footer

    /// The whole row is tried with the action named, then with its icon
    /// alone: each at its natural width, so the name shows whenever the row
    /// has room for it beside the hints.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            footerRow(namesAction: true)
            footerRow(namesAction: false)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                primaryAction(named: true)
                if isStale { staleLabel }
                keyHints
            }
        }
    }

    private func footerRow(namesAction: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            // A button of its own, outside the combined hint element below.
            primaryAction(named: namesAction)
            if isStale { staleLabel }
            Spacer(minLength: 0)
            keyHints
        }
    }

    private var keyHints: some View {
        HStack(spacing: Spacing.xs) {
            if switchesWithArrows {
                keyHint("Other widgets", key: "← →")
            }
            keyHint("Close", key: "esc")
        }
        .cardFont(.caption2)
        .cardSecondaryInk()
        .accessibilityElement(children: .combine)
    }

    private var staleLabel: some View {
        Label {
            Text("Not updated recently")
        } icon: {
            Image(systemName: "clock.badge.exclamationmark")
                .foregroundStyle(StatusTone.warning.color)
        }
        .cardFont(.caption2)
        .cardSecondaryInk()
    }

    /// The widget's whole-card action, by name — "Open Activity Monitor" —
    /// or its icon alone.
    @ViewBuilder
    private func primaryAction(named: Bool) -> some View {
        if let action = snapshot.treeForMenuBarCard?.action, let title = PrimaryActionTitle.title(for: action) {
            let perform = {
                ActionRouter.perform(action, widgetID: widget.id, runtime: runtime, title: title, surface: .menuBarCard)
            }
            if named {
                Button(action: perform) {
                    Label(title, systemImage: "arrow.up.forward.app")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glass(.secondary))
                .controlSize(.small)
                .fixedSize()
            } else {
                Button(action: perform) {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.icon)
                .hoverHint(LocalizedStringKey(title))
                .accessibilityLabel(title)
            }
        }
    }

    private func keyHint(_ title: LocalizedStringKey, key: String) -> some View {
        HStack(spacing: Spacing.xxs) {
            KeyCap(key)
            Text(title)
        }
    }
}

/// What a widget's whole-card action does, in words, for the button that
/// makes it visible. Nil hides the button: an action without a clear name
/// stays on the card alone.
enum PrimaryActionTitle {
    static func title(for action: NodeAction) -> String? {
        switch action.type {
        case "openApp":
            guard let value = action.value ?? action.url else { return nil }
            return String(localized: "Open \(appName(value))", comment: "Button: open the app a widget belongs to")
        case "openURL":
            if let target = action.url ?? action.value,
               URL(string: target)?.scheme?.lowercased() == "x-apple.systempreferences" {
                return String(localized: "Open System Settings")
            }
            return String(localized: "Open in Browser")
        case "openFile":
            return String(localized: "Open", comment: "Button: open the file a widget shows")
        case "revealFile":
            return String(localized: "Show in Finder")
        default:
            return nil
        }
    }

    /// A bundle id or .app path as the app's name; a name stays as it is.
    static func appName(_ value: String) -> String {
        if value.hasSuffix(".app") {
            return FileManager.default.displayName(atPath: value).replacingOccurrences(of: ".app", with: "")
        }
        if value.contains("."), !value.contains(" "),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: value) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return value
    }
}

/// The widget's menu bar reading, large, with its label and recent trend —
/// the reason the card was opened, first.
struct MenuBarCardHero: View {
    struct Content: Equatable {
        let label: String
        let value: String
        /// The reading as the card draws it: a unit the menu bar writes
        /// against its number to save room ("23W") gets its space back
        /// here ("23 W"), as in the card's own rows.
        var shown: String
        let tint: String?
        let history: [Double]
        let isPercent: Bool
        /// Holding the place of a reading that has not arrived yet.
        var isPlaceholder = false

        /// Nil when the widget has nothing for the menu bar, or opted out.
        init?(widget: LoadedWidget, snapshot: WidgetSnapshot, history: [Double], chip: ClusterChip? = nil) {
            guard widget.manifest.statusItem?.popoverHero != false else { return nil }
            if let chip, chip.id != chip.widgetID {
                guard !Self.isNoReading(chip.value) else { return nil }
                label = chip.name
                value = chip.reading
                shown = Self.spacingUnit(of: chip.reading, metrics: snapshot.statusMetrics)
                tint = chip.tint?.rawValue
                isPercent = chip.fraction != nil && chip.reading.hasSuffix("%")
                // The runtime keeps a history for the widget, not for each profile.
                self.history = []
                return
            }
            // The card's reading is the chip's first one. A dash there gives
            // no hero rather than the next metric, so card and chip agree.
            // (A metric with no text at all, as Sensors' numbers, is skipped.)
            if let metric = snapshot.statusMetrics?.first(where: { !$0.value.isEmpty }) {
                guard !Self.isNoReading(metric.value) else { return nil }
                label = metric.label
                value = metric.value
                shown = Self.spacingUnit(of: metric.value, unit: metric.unit)
                tint = metric.tint ?? snapshot.statusTint
                isPercent = metric.format == "percent" || metric.value.hasSuffix("%")
            } else if let text = snapshot.statusLabel, !Self.isNoReading(text) {
                label = snapshot.statusPrefix ?? ""
                value = text
                shown = Self.spacingUnit(of: text, metrics: snapshot.statusMetrics)
                tint = snapshot.statusTint
                isPercent = text.hasSuffix("%")
            } else {
                return nil
            }
            self.history = history
            // Without a trend to add, a number the widget already shows big
            // in its own view would only be said twice.
            if history.count <= 2,
               snapshot.treeForMenuBarCard?.showsReading(value, minimumSize: Double(Typography.heroThreshold)) == true {
                return nil
            }
        }

        /// A menu bar text that stands for "no reading": nothing, or a dash
        /// (Kubernetes' "—" while kubectl fails). In the menu bar it keeps
        /// the item's place; drawn large in the card it reads as a value,
        /// so the card leads with the widget's own view (its error) instead.
        static func isNoReading(_ value: String) -> Bool {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.allSatisfy { "—–-‒―…".contains($0) }
        }

        /// "23W" with unit "W" → "23 W" (a no-break space); a sign unit
        /// ("%", "°C") and anything else stay as they are.
        static func spacingUnit(of value: String, unit: String?) -> String {
            // Latin units only ("W", "kW", "µs"); "3개" stays as written.
            guard let unit = unit?.trimmingCharacters(in: .whitespaces), let first = unit.first, first.isLetter,
                  first.unicodeScalars.allSatisfy({ $0.value < 0x0250 }),
                  value.hasSuffix(unit), value.count > unit.count,
                  value.dropLast(unit.count).last?.isNumber == true
            else { return value }
            return value.dropLast(unit.count) + "\u{00A0}" + unit
        }

        /// A reading drawn from a profile or the status label: the unit of
        /// the metric it shows (the metric with that value, else the first
        /// whose unit it ends with: Sensors' "19W" from its power metric).
        static func spacingUnit(of value: String, metrics: [StatusMetric]?) -> String {
            let metrics = metrics ?? []
            let unit = metrics.first(where: { $0.value == value })?.unit
                ?? metrics.first(where: { metric in
                    guard let unit = metric.unit, !unit.isEmpty else { return false }
                    return value.hasSuffix(unit)
                })?.unit
            return spacingUnit(of: value, unit: unit)
        }

        func matchesChip(_ chip: ClusterChip?) -> Bool {
            guard !isPlaceholder, let chip, !chip.value.isEmpty else { return false }
            return MenuBarClusterPolicy.shortValue(value) == chip.value
        }

        private init(label: String, value: String) {
            self.label = label
            self.value = value
            shown = value
            tint = nil
            history = []
            isPercent = false
            isPlaceholder = true
        }

        /// "—" and the reading's name, while a widget that shows a reading
        /// has none yet (loading, nothing yet): the card keeps its height
        /// instead of jumping when the number arrives.
        static func placeholder(widget: LoadedWidget, snapshot: WidgetSnapshot) -> Content? {
            // Only while the first view is on its way, under the loading
            // skeleton. Once the card shows anything (a view, an empty
            // state, a hint to set the widget up) it says more than a dash.
            guard snapshot.isLoading, snapshot.viewTree == nil,
                  let statusItem = widget.manifest.statusItem, statusItem.isPromotable,
                  statusItem.popoverHero != false else { return nil }
            let label = snapshot.statusPrefix
                ?? statusItem.label.map { widget.manifest.localization()?.text($0) ?? $0 }
                ?? ""
            return Content(label: label, value: "—")
        }
    }

    let content: Content
    var startsAtChip = false

    /// Colour only when the reading asks for attention; a reading in the
    /// normal range stays neutral, as everywhere else.
    private var color: Color {
        if content.isPlaceholder { return .secondary }
        switch content.tint {
        case "warning": return StatusTone.warning.color
        case "danger", "critical", "error": return StatusTone.critical.color
        default: return .primary
        }
    }

    /// Warning and critical readings say so with a shape as well as a
    /// colour, for anyone who cannot tell orange from red, or any colour.
    private var tone: StatusTone? {
        guard !content.isPlaceholder else { return nil }
        switch content.tint {
        case "warning": return .warning
        case "danger", "critical", "error": return .critical
        default: return nil
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.capturesStillFrame) private var capturesStillFrame
    @Environment(\.cardTextSize) private var textSize

    var body: some View {
        let still = reduceMotion || capturesStillFrame
        HStack(alignment: .bottom, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.hair) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    if let tone {
                        Image(systemName: tone.symbol)
                            .cardFont(.title3, weight: .semibold)
                            .foregroundStyle(tone.color)
                            .accessibilityHidden(true)
                    }
                    Text(content.shown)
                        .font(Typography.metric(.regular, scale: Typography.cardScale(textSize)))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        // Digits roll to the new reading instead of jumping.
                        .contentTransition(still ? .identity : .numericText())
                        .animation(Motion.respecting(still, Motion.quick), value: content.shown)
                        .modifier(ClusterReadingPose(startsAtChip: startsAtChip))
                }
                if !content.label.isEmpty {
                    Text(content.label)
                        .cardFont(.caption)
                        .cardSecondaryInk()
                        .lineLimit(Typography.cardScale(textSize) > 1 ? 2 : 1)
                }
            }
            .layoutPriority(1)
            if content.history.count > 2 {
                TrendLine(values: content.history, tint: color, ceiling: content.isPercent ? 100 : nil,
                          height: Spacing.xl + Spacing.s)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(Spacing.cardInset)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Fill.card))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(content.isPlaceholder
            ? Text("\(content.label) no reading yet", comment: "VoiceOver: a card's big reading before it has one")
            : Text(verbatim: [content.label, content.shown.replacingOccurrences(of: "\u{00A0}", with: " "), tone?.spokenName].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: ", ")))
    }
}

private extension String {
    /// Nil for a dash that only holds the menu bar item's place.
    var nilIfNoReading: String? { MenuBarCardHero.Content.isNoReading(self) ? nil : self }
}

/// The popover is already anchored below its chip. Bring just the reading
/// down from that edge without changing the card's measured size.
private struct ClusterReadingPose: ViewModifier {
    let startsAtChip: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(startsAtChip ? Motion.chipArrivalScale : 1, anchor: .topLeading)
            .offset(y: startsAtChip ? -Spacing.xs : 0)
            .opacity(startsAtChip ? Motion.chipArrivalOpacity : 1)
    }
}
