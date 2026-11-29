import MenubucketCore
import SwiftUI

/// One chip: the share ring, the coloured core with the widget's symbol or
/// initial, and a red dot when its reading needs a look. The same drawing
/// as the folded stack in the menu bar (`MenuBarController.drawChip`), in
/// the same style, colour and glyphs (`look`).
struct ClusterChipFace: View {
    enum Emphasis { case rest, near, hovered, active }

    enum Metrics {
        static let face = MenuBarController.ChipMetrics.face
        static let ring = MenuBarController.ChipMetrics.ringWidth
        /// The share arc's diameter: around the disc, a gap away.
        static let arc = face + 2 * (MenuBarController.ChipMetrics.ringGap + ring / 2)
        static let badge = MenuBarController.ChipMetrics.badge
        /// Off the menu bar there is room for a dot that holds a glyph:
        /// the peek's chip draws it larger, with an exclamation mark.
        static let alertBadge = badge + Spacing.hair
        static let badgeGlyph = alertBadge * 0.7
        static let nearScale: CGFloat = 1.03
        static let hoverScale: CGFloat = 1.08
        static let activeDisc: CGFloat = 26
    }

    let chip: ClusterChip
    let color: Color
    var emphasis: Emphasis = .rest
    /// The share arc around the disc, for the chip in focus. The folded
    /// stack in the menu bar never draws it.
    var showsRing = true
    var look = ChipAppearance()

    @Environment(\.colorScheme) private var colorScheme

    /// The menu bar's paint for this style, on this surface's light or dark.
    private var paint: MenuBarController.ChipPaint {
        MenuBarController.chipPaint(NSColor(color), look: look, dark: colorScheme == .dark)
    }

    var body: some View {
        ZStack {
            if emphasis == .active {
                // The open card's chip sits in a soft well, not a drawn ring.
                Circle()
                    .fill(Fill.pressed)
                    .frame(width: Metrics.activeDisc, height: Metrics.activeDisc)
            }
            // Only the chip in focus shows its share, so a fanned-out strip
            // is a row of clean discs rather than a row of gauges.
            if showsRing, emphasis == .hovered || emphasis == .active, let fraction = chip.fraction {
                Circle()
                    .stroke(Color.primary.opacity(MenuBarController.ChipMetrics.trackAlpha), lineWidth: Metrics.ring)
                    .frame(width: Metrics.arc, height: Metrics.arc)
                if fraction > 0 {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: Metrics.ring, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: Metrics.arc, height: Metrics.arc)
                }
            }
            let paint = paint
            Circle()
                .fill(LinearGradient(
                    colors: [Color(nsColor: paint.top), Color(nsColor: paint.fill)],
                    startPoint: .top, endPoint: .bottom
                ))
                .overlay(Circle().strokeBorder(
                    Color(nsColor: paint.rim), lineWidth: MenuBarController.ChipMetrics.rimWidth
                ))
                .frame(width: Metrics.face, height: Metrics.face)
            glyph(paint)
            if chip.alert {
                // Not colour alone: the dot carries an exclamation mark, so
                // it reads as "needs a look" without telling red apart.
                Circle()
                    .fill(StatusTone.critical.color)
                    .overlay(
                        Image(systemName: "exclamationmark")
                            .font(.system(size: Metrics.badgeGlyph, weight: .black))
                            .foregroundStyle(.white)
                    )
                    .frame(width: Metrics.alertBadge, height: Metrics.alertBadge)
                    .offset(x: Metrics.face / 2 - Metrics.badge / 3, y: -(Metrics.face / 2 - Metrics.badge / 3))
            }
        }
        .opacity(chip.isStale ? MenuBarController.ChipMetrics.staleAlpha : 1)
        .scaleEffect(scale)
        .accessibilityElement()
        .accessibilityLabel(WidgetSpeech.chipLabel(chip))
        .accessibilityValue(WidgetSpeech.chipValue(chip))
    }

    @ViewBuilder private func glyph(_ paint: MenuBarController.ChipPaint) -> some View {
        if let symbol = chip.symbol, let image = GlyphCache.shared.glyph(symbol, look: look) {
            // The menu bar's own glyph: the drawing alone, at the same
            // size, so it sits in the middle here as it does there. It is
            // white; a style with its own ink uses it as a mask.
            if let ink = paint.ink {
                Image(nsImage: image).renderingMode(.template).foregroundStyle(Color(nsColor: ink))
            } else {
                Image(nsImage: image)
            }
        } else {
            Text(chip.initial)
                .font(.system(size: look.initialPointSize, weight: .heavy, design: .rounded))
                .foregroundStyle(Color(nsColor: paint.text))
        }
    }

    private var ringColor: Color {
        chip.tint.map { Color(nsColor: MenuBarController.nsColor(for: $0)) } ?? .primary
    }

    private var scale: CGFloat {
        switch emphasis {
        case .rest: return 1
        case .near: return Metrics.nearScale
        case .hovered, .active: return Metrics.hoverScale
        }
    }
}

/// The glance under a chip the pointer rests on: the widget and its
/// reading. A click opens the card.
struct ClusterPeekView: View {
    let chip: ClusterChip
    let color: Color
    var look = ChipAppearance()

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ClusterChipFace(chip: chip, color: color, emphasis: .hovered, look: look)
            VStack(alignment: .leading, spacing: Spacing.hair / 2) {
                Text(chip.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if !chip.reading.isEmpty {
                    HStack(spacing: Spacing.xxs) {
                        if chip.alert {
                            // The tone's own symbol beside the reading, as a
                            // status row shows it.
                            Image(systemName: StatusTone.critical.symbol)
                                .font(.caption.weight(.semibold))
                        }
                        Text(chip.reading)
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .foregroundStyle(chip.tint.map { Color(nsColor: MenuBarController.nsColor(for: $0)) } ?? .primary)
                }
            }
        }
        .padding(.leading, Spacing.xxs)
        .padding(.trailing, Spacing.xs)
        .padding(.vertical, Spacing.stack)
        .fixedSize()
        .glassSurface(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .padding(Spacing.s)
        .accessibilityHidden(true)
    }
}

/// The card a chip opens: the widget's own card, swapped in place as the
/// pointer slides to another chip, so the popover keeps one hosting view.
struct ClusterCardIdentity: Equatable {
    let chip: ClusterChip
    let color: NSColor
    let look: ChipAppearance
}

final class ClusterCardModel: ObservableObject {
    struct Presentation {
        let widget: LoadedWidget
        let identity: ClusterCardIdentity
    }

    @Published var presentation: Presentation?
}

struct ClusterCardView: View {
    @ObservedObject var model: ClusterCardModel
    let runtime: WidgetRuntime

    var body: some View {
        if let presentation = model.presentation {
            MenuBarWidgetPopover(
                widget: presentation.widget, runtime: runtime, switchesWithArrows: true,
                clusterIdentity: presentation.identity
            )
            .id(presentation.identity.chip.id)
        } else {
            Color.clear.frame(width: MenuBarWidgetPopover.width, height: ControlMetrics.height)
        }
    }
}
