import AppKit
import MenubucketCore
import SwiftUI

/// A miniature menu bar and shelf with fixed sample readings.
struct OnboardingHeroScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shelfVisible = false

    private static let height = Spacing.xl * 5 + Spacing.m
    private var showsShelf: Bool { shelfVisible || reduceMotion }

    var body: some View {
        VStack(spacing: 0) {
            menuBar
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: Spacing.hair, height: Spacing.xs)
                shelf
            }
            .opacity(showsShelf ? 1 : 0)
            .offset(y: showsShelf ? 0 : -Spacing.xxs)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.s)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: Radius.surface)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(Fill.Wash.soft), Fill.card],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.surface)
                .strokeBorder(Fill.hairline)
        }
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(Motion.respecting(reduceMotion, Motion.quick)) {
                shelfVisible = true
            }
        }
    }

    private var menuBar: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "apple.logo")
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "slider.horizontal.3")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.s)
        .frame(height: ControlMetrics.height)
        .overlay {
            HStack(spacing: -Spacing.xxs) {
                ForEach(OnboardingWidgetSample.examples) { sample in
                    Image(systemName: sample.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: ControlMetrics.keyCap, height: ControlMetrics.keyCap)
                        .background(sample.color, in: Circle())
                        .overlay(Circle().strokeBorder(Fill.hairline))
                }
            }
            .offset(x: -(Spacing.xl + Spacing.xs))
        }
        .overlay {
            OnboardingMark()
                .frame(width: ControlMetrics.height, height: ControlMetrics.smallHeight)
                .background(Color.accentColor.opacity(Fill.Wash.soft), in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .cardSurface(radius: Radius.control)
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: Spacing.stack) {
            HStack {
                Text("Everyday")
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.down")
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "magnifyingglass")
                Image(systemName: "ellipsis")
            }
            .font(.caption2.weight(.medium))
            HStack(spacing: Spacing.stack) {
                ForEach(OnboardingWidgetSample.examples) { sample in
                    metricCard(sample)
                }
            }
        }
        .padding(Spacing.xs)
        .frame(maxWidth: Spacing.xl * 11)
        .cardSurface(radius: Radius.card)
        .elevation(.control)
    }

    private func metricCard(_ sample: OnboardingWidgetSample) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xxs) {
                CardIconTile(symbol: sample.symbol, color: sample.color, size: ControlMetrics.keyCap)
                Text(verbatim: sample.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            MetricText(value: sample.value, unit: sample.unit, size: .compact)
            Capsule()
                .fill(Fill.track)
                .overlay(alignment: .leading) {
                    if let fraction = sample.fraction {
                        GeometryReader { geometry in
                            Capsule()
                                .fill(sample.color)
                                .frame(width: geometry.size.width * fraction)
                        }
                    }
                }
                .frame(height: Spacing.hair)
                .opacity(sample.fraction == nil ? 0 : 1)
        }
        .padding(Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Fill.card, in: RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xs)))
    }
}

struct OnboardingMenuBarScene: View {
    let markSymbol: String
    let look: ChipAppearance

    var body: some View {
        let examples = OnboardingWidgetSample.examples
        HStack(spacing: Spacing.l) {
            Label("Preview", systemImage: "menubar.rectangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            ClusterSettingsPreview(
                chips: examples.map(\.chip),
                color: { chip in NSColor(examples.first { $0.id == chip.id }?.color ?? .accentColor) },
                markSymbol: markSymbol,
                look: look
            )
        }
        .padding(Spacing.s)
        .cardSurface(dimmed: true)
    }
}

struct OnboardingShortcutScene: View {
    let shortcut: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "keyboard")
                .foregroundStyle(.secondary)
            Text(verbatim: shortcut)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, Spacing.xs)
                .frame(minHeight: ControlMetrics.smallHeight)
                .cardSurface(radius: Radius.control)
            Image(systemName: "arrow.right")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            OnboardingMark()
                .frame(width: Spacing.xl, height: Spacing.xl)
                .background(Color.accentColor.opacity(Fill.Wash.soft), in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xs)
        .cardSurface(dimmed: true)
        .accessibilityHidden(true)
    }
}

/// SwiftUI rendering of the app's sparkle-over-bar mark for the illustrations.
private struct OnboardingMark: View {
    var body: some View {
        VStack(spacing: Spacing.hair) {
            Image(systemName: "sparkle")
                .font(.caption.weight(.semibold))
            Capsule()
                .frame(width: ControlMetrics.keyCap, height: Spacing.hair)
        }
        .foregroundStyle(Color.accentColor)
    }
}

private struct OnboardingWidgetSample: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let value: String
    let unit: String
    var fraction: CGFloat?

    var chip: ClusterChip {
        let reading = value + unit
        return ClusterChip(
            widgetID: id, name: title, symbol: symbol, initial: String(title.prefix(1)),
            fraction: fraction.map(Double.init), reading: reading, spoken: "\(title), \(reading)"
        )
    }

    static var examples: [Self] {
        [
            Self(id: "weather", title: String(localized: "Weather"), symbol: "cloud.sun.fill", color: .blue,
                 value: "18", unit: "°"),
            Self(id: "battery", title: String(localized: "Battery"), symbol: "battery.100percent", color: .green,
                 value: "80", unit: "%", fraction: 0.8),
            Self(id: "system", title: String(localized: "System"), symbol: "cpu.fill", color: .purple,
                 value: "24", unit: "%", fraction: 0.24),
        ]
    }
}
