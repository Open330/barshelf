import AppKit
import MenubucketCore
import SwiftUI

/// A miniature menu bar and shelf showing what a new person gets: System's
/// CPU reading in the menu bar, and System, Today and Quick Shelf on the
/// shelf in page order (`StarterWidgetSeeder`), with sample readings.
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
            // The readings a new person has in the menu bar, as text beside
            // the mark (the default Text and Items layout).
            HStack(spacing: Spacing.xs) {
                ForEach(OnboardingWidgetSample.menuBar) { sample in
                    Text(verbatim: sample.menuBarText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
            .offset(x: Spacing.xl + Spacing.s)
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
            // One height for the row, whatever each card holds.
            HStack(alignment: .top, spacing: Spacing.stack) {
                ForEach(OnboardingWidgetSample.examples) { sample in
                    metricCard(sample)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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
            if let value = sample.value {
                MetricText(value: value, unit: sample.unit, size: .compact)
            } else {
                // A shelf has no reading: where files go instead.
                Image(systemName: "tray.and.arrow.down")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Fill.card, in: RoundedRectangle(cornerRadius: Radius.nested(in: Radius.card, inset: Spacing.xs)))
    }
}

/// The menu bar as it is now, drawn by the menu bar's own renderers in the
/// person's layout (Text and Items by default, chips in Cluster), so it
/// changes with the switches below it. Until something is in the menu bar it
/// shows what a fresh install puts there, labelled as an example.
struct OnboardingMenuBarScene: View {
    @ObservedObject var store: MenuBarStatusStore
    let markSymbol: String
    let look: ChipAppearance
    var layout: MenuBarLayout = .items
    /// A widget's chip colour, for Cluster.
    var chipColor: (String) -> NSColor? = { _ in nil }

    var body: some View {
        let live = store.entries.filter { !$0.isEmpty }
        let samples = OnboardingWidgetSample.menuBar
        let entries = live.isEmpty ? samples.map(\.entry) : live
        HStack(spacing: Spacing.l) {
            Label(live.isEmpty ? "Example" : "Preview", systemImage: "menubar.rectangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            switch layout {
            case .items:
                MenuBarItemsStrip(entries: entries, markSymbol: markSymbol)
            case .cluster:
                ClusterSettingsPreview(
                    chips: live.isEmpty ? samples.map(\.chip) : MenuBarClusterPolicy.chips(from: live) {
                        NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
                    },
                    color: { chip in
                        chipColor(chip.widgetID)
                            ?? NSColor(samples.first { $0.id == chip.widgetID }?.color ?? .accentColor)
                    },
                    markSymbol: markSymbol,
                    look: look
                )
            }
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

struct OnboardingWidgetSample: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// The manifest's `appearance.accent`, as cards draw it.
    let accent: String
    var color: Color { WidgetAppearance(accent: accent).accentColor ?? .accentColor }
    /// Nil for a widget with no reading (Quick Shelf).
    let value: String?
    var unit = ""
    var fraction: CGFloat?
    /// Shown in the menu bar on a fresh install, with this label.
    var menuBarLabel: String?

    var reading: String { (value ?? "") + unit }
    var menuBarText: String { [menuBarLabel, reading].compactMap { $0 }.joined(separator: " ") }

    /// As the shared strip draws it: "CPU 24%".
    var entry: MenuBarEntry {
        MenuBarEntry(widgetID: id, name: title, prefix: menuBarLabel, label: reading)
    }

    var chip: ClusterChip {
        ClusterChip(
            widgetID: id, name: title, symbol: symbol, initial: String(title.prefix(1)),
            fraction: fraction.map(Double.init), reading: reading, spoken: "\(title), \(reading)"
        )
    }

    /// The starters, in page order, with their manifests' icons and
    /// accents (a test holds them to the manifests). Today shows today's
    /// date; System's "CPU" is the label its menu bar reading carries.
    static var examples: [Self] {
        let day = Calendar.current.component(.day, from: Date())
        return [
            Self(id: "today", title: String(localized: "Today"), symbol: "calendar", accent: "red",
                 value: "\(day)"),
            Self(id: "system", title: String(localized: "System"), symbol: "cpu.fill", accent: "purple",
                 value: "24", unit: "%", fraction: 0.24, menuBarLabel: "CPU"),
            Self(id: "quick-shelf", title: String(localized: "Quick Shelf"), symbol: "square.grid.2x2.fill",
                 accent: "purple", value: nil),
        ]
    }

    /// The ones a fresh install puts in the menu bar.
    static var menuBar: [Self] { examples.filter { $0.menuBarLabel != nil } }
}
