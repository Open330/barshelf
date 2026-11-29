import AppKit
import MenubucketCore
import SwiftUI

extension WidgetRuntime {
    /// The colour a widget's chip is drawn in: its accent, or nil for the
    /// system accent.
    func chipColor(for widgetID: String) -> NSColor? {
        guard let widget = widgets.first(where: { $0.id == widgetID }),
              let color = prefs.effectiveAppearance(for: widget.manifest, widgetID: widgetID).accentColor
        else { return nil }
        return NSColor(color)
    }
}

/// The menu bar cluster as Settings shows it: drawn by the menu bar's own
/// renderer, at rest and with a chip pointed at, so the settings never
/// describe chips the bar does not draw.
struct ClusterSettingsPreview: View {
    let chips: [ClusterChip]
    let color: (ClusterChip) -> NSColor
    /// The BarShelf icon beside the chips.
    var markSymbol: String?
    /// The chip shown pointed at.
    var focusIndex = 0
    /// How the chips look.
    var look = ChipAppearance()

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: Spacing.m) {
            frame(image(focus: nil), caption: "At rest")
            if !chips.isEmpty {
                frame(image(focus: min(focusIndex, chips.count - 1)), caption: "Pointed at")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview: \(chips.map(\.spoken).joined(separator: ", "))"))
    }

    private func frame(_ image: NSImage, caption: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Image(nsImage: image)
                .padding(.horizontal, Spacing.xs)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(Fill.card)
                )
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func image(focus: Int?) -> NSImage {
        Self.image(
            chips: chips, color: color, markSymbol: markSymbol, focus: focus, look: look,
            lead: focus == nil ? 0 : MenuBarController.clusterLead(for: chips, look: look),
            dark: colorScheme == .dark
        )
    }

    /// The cluster as the bar draws it, `lead` points of room on its left
    /// (where a pointed-at chip's pill grows into).
    static func image(
        chips: [ClusterChip], color: (ClusterChip) -> NSColor, markSymbol: String?, focus: Int?,
        look: ChipAppearance, lead: CGFloat, dark: Bool
    ) -> NSImage {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let colors = MenuBarController.clusterColors(chips, look: look, base: { id in
            chips.first { $0.widgetID == id }.map(color) ?? .controlAccentColor
        })
        let base = chips.map { ($0.id, color($0)) }
        let draw: (ClusterChip) -> NSColor = { chip in
            colors[chip.id] ?? MenuBarController.chipFace(
                base.first { $0.0 == chip.id }?.1 ?? .controlAccentColor, tone: look.tone
            )
        }
        let pill = MenuBarController.pillWidth(chips)
        let mark = BarShelfStatusIcon.image(
            for: markSymbol ?? AppPreferences.defaultMenuBarSymbol, fallback: AppPreferences.defaultMenuBarSymbol
        )
        let geometry = ClusterGeometry(count: chips.count, spacing: look.spacing)
        let positions = MenuBarController.clusterTargets(chips, focus: focus, look: look)
        return MenuBarController.clusterImage(
            chips, positions: positions, focus: focus, pill: focus == nil ? CGFloat(ClusterGeometry.disc) : pill,
            lead: lead,
            markAlpha: markSymbol == nil || geometry.hidesMark(focus: focus) ? 0 : 1,
            mark: mark, badged: false, color: draw, look: look, appearance: appearance,
            height: NSStatusBar.system.thickness
        )
    }
}

/// The menu bar as Text and Items draws it, for Settings: the BarShelf icon
/// with the shared strip beside it, then every item of its own. Drawn by the
/// menu bar's own renderers, like the cluster preview, so both layouts show
/// what the bar shows rather than a description of it. Bare images, spaced
/// as the bar spaces its items, for `MenuBarStage`.
struct MenuBarItemsStrip: View {
    let entries: [MenuBarEntry]
    /// The BarShelf icon's symbol.
    var markSymbol: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let parts = MenuBarPolicy.partition(entries)
        HStack(alignment: .center, spacing: Spacing.s * SettingsMetrics.menuBarStageZoom) {
            Image(nsImage: MenuBarStage<EmptyView>.magnified(
                Self.stripImage(parts.strip, markSymbol: markSymbol, dark: colorScheme == .dark)
            ))
            .help(Text("BarShelf icon"))
            ForEach(parts.separate, id: \.widgetID) { entry in
                let image = MenuBarStage<EmptyView>.magnified(MenuBarController.previewImage(for: entry))
                Image(nsImage: image)
                    .renderingMode(image.isTemplate ? .template : .original)
                    .help(entry.name)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview: \(spoken(parts))"))
    }

    private func spoken(_ parts: (strip: [MenuBarEntry], separate: [MenuBarEntry])) -> String {
        (parts.strip + parts.separate)
            .map { entry in
                let text = MenuBarPolicy.accessibilityText(entry)
                return text.isEmpty ? entry.name : "\(entry.name), \(text)"
            }
            .joined(separator: "; ")
    }

    /// The main item: the icon, then the strip's text in the bar's fonts and
    /// colours, resolved for the window's appearance.
    static func stripImage(_ strip: [MenuBarEntry], markSymbol: String, dark: Bool) -> NSImage {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        let height = NSStatusBar.system.thickness
        let mark = BarShelfStatusIcon.image(for: markSymbol, fallback: AppPreferences.defaultMenuBarSymbol)
        let text = MenuBarController.attributedStrip(strip)
        let side = min(height - 4, 16)
        let markSize = NSSize(width: side * max(mark.size.width, 1) / max(mark.size.height, 1), height: side)
        let textSize = text.size()
        let gap: CGFloat = text.length > 0 ? 4 : 0
        let size = NSSize(width: ceil(markSize.width + gap + textSize.width), height: height)
        return NSImage(size: size, flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                let rect = NSRect(origin: NSPoint(x: 0, y: (height - markSize.height) / 2), size: markSize)
                let tinted = NSImage(size: markSize, flipped: false) { bounds in
                    mark.draw(in: bounds)
                    NSColor.labelColor.set()
                    bounds.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: rect)
                text.draw(at: NSPoint(x: markSize.width + gap, y: (height - textSize.height) / 2))
            }
            return true
        }
    }
}

/// The cluster in the stage's menu bar, live: pointing at a chip opens it as
/// the bar does, found by the bar's own hit test. The item keeps the room a
/// pill needs on its left at rest too, so the chips stay put under the
/// pointer.
struct ClusterStageItems: View {
    let chips: [ClusterChip]
    let color: (ClusterChip) -> NSColor
    var markSymbol: String
    var look: ChipAppearance

    @Environment(\.colorScheme) private var colorScheme
    @State private var focus: Int?

    var body: some View {
        let lead = MenuBarController.clusterLead(for: chips, look: look)
        let shown = focus.flatMap { chips.indices.contains($0) ? $0 : nil }
        Image(nsImage: MenuBarStage<EmptyView>.magnified(ClusterSettingsPreview.image(
            chips: chips, color: color, markSymbol: markSymbol, focus: shown, look: look,
            lead: lead, dark: colorScheme == .dark
        )))
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                let pill = shown == nil ? ClusterGeometry.disc : Double(MenuBarController.pillWidth(chips))
                focus = ClusterGeometry(count: chips.count, spacing: look.spacing)
                    .pillIndex(at: Double(point.x / SettingsMetrics.menuBarStageZoom - lead), focus: shown, pill: pill)
            case .ended:
                focus = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview: \(chips.map(\.spoken).joined(separator: ", "))"))
    }
}

/// The menu bar as it will look, on a stand-in for the top of the screen,
/// magnified (`SettingsMetrics.menuBarStageZoom`) so the items read at the
/// size of the page's headings: the frontmost app's menu on the left,
/// BarShelf's items, then the system's own and the clock, over a wash of the
/// page's colour for the desktop. The items are the bar's own drawing, so
/// this is the page's answer to "what will it look like", in light and dark
/// alike. When the column is too narrow for all of it, the stand-ins go
/// first, the way a crowded menu bar drops the menus on its left.
struct MenuBarStage<Items: View>: View {
    var caption: LocalizedStringKey?
    @ViewBuilder var items: Items

    /// An image drawn `zoom` times its size. The bar's images draw on
    /// demand, so they are drawn again at the larger size, not stretched.
    static func magnified(_ image: NSImage, by zoom: CGFloat = SettingsMetrics.menuBarStageZoom) -> NSImage {
        let size = NSSize(width: image.size.width * zoom, height: image.size.height * zoom)
        let result = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
        result.isTemplate = image.isTemplate
        return result
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                bar(appMenu: true, clock: true)
                bar(appMenu: false, clock: true)
                bar(appMenu: false, clock: false)
                HStack {
                    Spacer(minLength: 0)
                    items
                }
            }
            .lineLimit(1)
            .font(.title)
            .padding(.horizontal, Spacing.m)
            .frame(height: NSStatusBar.system.thickness * SettingsMetrics.menuBarStageZoom)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .clipped()
            .background(.bar)
            .overlay(alignment: .bottom) { Rectangle().fill(Fill.hairline).frame(height: 1) }

            if let caption {
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.m)
                    .padding(.bottom, Spacing.xs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: SettingsMetrics.menuBarStageHeight)
        .background(
            LinearGradient(
                colors: [HubTab.menuBar.tint.opacity(Fill.Wash.strong), HubTab.menuBar.tint.opacity(Fill.Wash.soft)],
                startPoint: .top, endPoint: .bottom
            )
        )
        .clipShape(shape)
        .overlay(shape.strokeBorder(Fill.hairline))
    }

    /// One way the bar fits: with or without the app's menu and the clock.
    private func bar(appMenu: Bool, clock: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            // Stand-ins for what is not BarShelf's: quiet, and silent.
            Image(systemName: "apple.logo")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            if appMenu {
                Text(verbatim: "BarShelf")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: Spacing.m)
            items
            HStack(spacing: Spacing.m) {
                Image(systemName: "wifi")
                Image(systemName: "switch.2")
                if clock {
                    Text(Date.now, format: .dateTime.weekday(.abbreviated).hour().minute())
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
    }
}
