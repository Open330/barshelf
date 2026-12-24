import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

@MainActor
final class MenuBarControllerTests: XCTestCase {
    private func entry(
        _ id: String,
        label: String?,
        isStale: Bool = false
    ) -> MenuBarEntry {
        MenuBarEntry(widgetID: id, name: id, label: label, isStale: isStale)
    }

    func testStripJoinsLabelsWithTheSeparator() {
        let strip = MenuBarController.attributedStrip([
            entry("cpu", label: "42%"), entry("temp", label: "58°"),
        ])
        XCTAssertEqual(strip.string, "42% · 58°")
    }

    func testStripSkipsEntriesWithNoLabel() {
        let strip = MenuBarController.attributedStrip([
            entry("cpu", label: "42%"),
            entry("icononly", label: nil),
            entry("blank", label: ""),
            entry("temp", label: "58°"),
        ])
        // No dangling separators for the cells that draw nothing.
        XCTAssertEqual(strip.string, "42% · 58°")
    }

    func testStaleEntriesAreDimmedSoAFrozenValueIsNotMistakenForALiveOne() {
        let strip = MenuBarController.attributedStrip([
            entry("fresh", label: "42%"), entry("frozen", label: "58°", isStale: true),
        ])
        let fresh = strip.attribute(
            .foregroundColor, at: strip.string.distance(
                from: strip.string.startIndex, to: strip.string.startIndex
            ), effectiveRange: nil
        ) as? NSColor
        let frozenIndex = try? XCTUnwrap(strip.string.range(of: "58°")).lowerBound
        let frozenOffset = frozenIndex.map {
            strip.string.distance(from: strip.string.startIndex, to: $0)
        } ?? 0
        let frozen = strip.attribute(
            .foregroundColor, at: frozenOffset, effectiveRange: nil
        ) as? NSColor

        XCTAssertEqual(fresh, .labelColor)
        XCTAssertEqual(frozen, .tertiaryLabelColor)
        XCTAssertNotEqual(fresh, frozen)
    }

    /// The strip sits at the menu bar's own size so it does not look like
    /// another app's item, but heavier than menu text and with figures that
    /// do not jitter — it is a reading, not a title.
    func testStripMatchesTheMenuBarSizeButNotItsWeight() throws {
        let strip = MenuBarController.attributedStrip([entry("cpu", label: "42%")])
        let font = try XCTUnwrap(strip.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font, MenuBarController.stripFont)
        XCTAssertEqual(font.pointSize, MenuBarController.statusFont.pointSize)
        XCTAssertNotEqual(font, MenuBarController.statusFont, "the weight should differ")
    }

    /// Digits must not shift sideways as a value changes, which is what a
    /// proportional font does to a number that ticks.
    func testTheStripUsesMonospacedFigures() {
        let font = MenuBarController.stripFont
        let one = NSAttributedString(string: "1", attributes: [.font: font]).size().width
        let eight = NSAttributedString(string: "8", attributes: [.font: font]).size().width
        XCTAssertEqual(one, eight, accuracy: 0.01)
    }

    func testEmptyStripRendersNothing() {
        XCTAssertEqual(MenuBarController.attributedStrip([]).string, "")
        XCTAssertEqual(
            MenuBarController.attributedStrip([entry("icononly", label: nil)]).string, ""
        )
    }

    func testSeparateItemLayoutFollowsWhatTheEntryActuallyHas() {
        XCTAssertEqual(
            MenuBarController.imagePosition(hasImage: true, hasLabel: true), .imageLeading
        )
        XCTAssertEqual(
            MenuBarController.imagePosition(hasImage: true, hasLabel: false), .imageOnly
        )
        XCTAssertEqual(
            MenuBarController.imagePosition(hasImage: false, hasLabel: true), .noImage
        )
    }

    func testStatusStoreSuppressesPublishesForUnchangedEntries() {
        let store = MenuBarStatusStore()
        let entries = [entry("cpu", label: "42%")]
        store.apply(entries)
        XCTAssertEqual(store.promotedWidgetIDs, ["cpu"])

        var publishes = 0
        let cancellable = store.objectWillChange.sink { _ in publishes += 1 }
        store.apply(entries)
        XCTAssertEqual(publishes, 0, "an unchanged sample must not republish")
        store.apply([entry("cpu", label: "43%")])
        XCTAssertEqual(publishes, 1)
        cancellable.cancel()
    }

    func testPromotedSetIsCappedSoUndrawnWidgetsDoNotKeepPolling() {
        let store = MenuBarStatusStore()
        store.apply((0..<8).map { entry("w\($0)", label: "\($0)%") })
        // The scheduler takes this set and exempts it from the closed-popup
        // floor, so it must never exceed what the bar actually shows.
        XCTAssertEqual(store.promotedWidgetIDs.count, MenuBarPolicy.maxEntries)
        XCTAssertEqual(
            store.promotedWidgetIDs,
            Set((0..<MenuBarPolicy.maxEntries).map { "w\($0)" })
        )
        XCTAssertEqual(store.drawableEntries.map(\.widgetID), (0..<MenuBarPolicy.maxEntries).map { "w\($0)" })
    }

    func testAWidgetWithNoLabelYetStaysInThePromotedSet() {
        let store = MenuBarStatusStore()
        store.apply([entry("pending", label: nil)])
        // It needs its refresh to produce a first label.
        XCTAssertEqual(store.promotedWidgetIDs, ["pending"])
        XCTAssertTrue(store.drawableEntries.isEmpty)
        XCTAssertEqual(MenuBarController.attributedStrip(store.entries).string, "")
    }

    func testAWidgetPastTheClustersChipsIsCutOff() {
        let profiles = (0..<MenuBarClusterPolicy.maxChips).map {
            StatusMetric(id: "m\($0)", label: "m\($0)", value: "\($0)")
        }
        var wide = MenuBarEntry(widgetID: "wide", name: "Wide", style: .metrics, metrics: profiles)
        wide.profiles = true
        wide.profileMetrics = profiles
        let plain = entry("plain", label: "42%")
        XCTAssertTrue(MenuBarController.isCutFromCluster("plain", entries: [wide, plain]))
        XCTAssertFalse(MenuBarController.isCutFromCluster("wide", entries: [wide, plain]))
        XCTAssertFalse(MenuBarController.isCutFromCluster("plain", entries: [plain, wide]))
        XCTAssertFalse(MenuBarController.isCutFromCluster("blank", entries: [wide, entry("blank", label: nil)]),
                       "nothing to show yet is not a lack of room")
        XCTAssertFalse(MenuBarController.isCutFromCluster("absent", entries: [wide]))
    }

    func testReadingMenuKeepsOrderAndTargetsWidgetCopiesByID() {
        let items = StatusItemController.readingMenuItems([
            MenuBarEntry(widgetID: "clock--home", name: "Clock · Home", label: "9:41"),
            MenuBarEntry(widgetID: "shelf", name: "Quick Shelf", symbol: "square.grid.2x2"),
            MenuBarEntry(widgetID: "clock--work", name: "Clock · Work", label: "17:41"),
        ])
        XCTAssertEqual(items.map(\.title), ["Clock · Home — 9:41", "Quick Shelf", "Clock · Work — 17:41"])
        XCTAssertEqual(items.map(\.widgetID), ["clock--home", "shelf", "clock--work"])
    }

    func testACardClosesOnlyWhenItsOwnItemGoesAway() {
        var separate = entry("cpu", label: "42%")
        separate.separate = true
        let other = entry("temp", label: "58°")
        func loses(_ entries: [MenuBarEntry], hasOwnItem: Bool = true) -> Bool {
            StatusItemController.cardLosesItsItem("cpu", hasOwnItem: hasOwnItem, entries: entries)
        }
        XCTAssertFalse(loses([separate, other]), "a new reading keeps the card")
        XCTAssertTrue(loses([other]), "removed or hidden by its level")
        XCTAssertTrue(loses([entry("cpu", label: "42%"), other]), "merged into the strip")
        XCTAssertFalse(loses([other], hasOwnItem: false), "the card hangs off the BarShelf icon")
    }
}

/// A tooltip that moves while the drawn reading does not must not redraw the
/// item — the System widget's tooltip names CPU, memory and disk, so without
/// this the RAM item repainted every time CPU changed.
@MainActor
final class MenuBarRedrawDecisionTests: XCTestCase {
    private func entry(label: String, tooltip: String, stale: Bool = false) -> MenuBarEntry {
        MenuBarEntry(
            widgetID: "dev.barshelf.system--ram", name: "System",
            symbol: "memorychip", prefix: "RAM", style: .stacked,
            label: label, tooltip: tooltip, isStale: stale, separate: true
        )
    }

    func testATooltipOnlyChangeDrawsTheSame() {
        XCTAssertTrue(MenuBarController.drawsIdentically(
            entry(label: "62%", tooltip: "CPU 12% · Memory 62%"),
            entry(label: "62%", tooltip: "CPU 31% · Memory 62%")
        ))
    }

    func testAnythingDrawnStillRedraws() {
        let base = entry(label: "62%", tooltip: "t")
        XCTAssertFalse(MenuBarController.drawsIdentically(base, entry(label: "63%", tooltip: "t")))
        XCTAssertFalse(MenuBarController.drawsIdentically(
            base, entry(label: "62%", tooltip: "t", stale: true)
        ), "going stale dims the item")
        var tinted = base
        tinted.tint = .warning
        XCTAssertFalse(MenuBarController.drawsIdentically(base, tinted))
    }

    // MARK: - Cluster tones

    func testChipsOfOneColourGetTonesThatStayReadable() throws {
        let orange = NSColor.systemOrange
        let chips = [
            ClusterChip(widgetID: "sensors", name: "Sensors", initial: "S"),
            ClusterChip(widgetID: "awake", name: "Keep Awake", initial: "K"),
            ClusterChip(widgetID: "cpu", name: "CPU", initial: "C"),
        ]
        let colors = MenuBarController.clusterColors(chips) { $0 == "cpu" ? .systemBlue : orange }
        // The first of a colour keeps it; another colour is left alone.
        // (As a disc's face: the chosen colour, calmer.)
        XCTAssertEqual(colors["sensors"]?.usingColorSpace(.sRGB), MenuBarController.chipFace(orange).usingColorSpace(.sRGB))
        XCTAssertEqual(colors["cpu"]?.usingColorSpace(.sRGB), MenuBarController.chipFace(.systemBlue).usingColorSpace(.sRGB))
        // The second turns, and is no lighter than the first (white glyph).
        let turned = try XCTUnwrap(colors["awake"]?.usingColorSpace(.sRGB))
        XCTAssertNotEqual(turned, MenuBarController.chipFace(orange).usingColorSpace(.sRGB))
        XCTAssertLessThanOrEqual(
            MenuBarController.luminance(turned),
            MenuBarController.luminance(orange) + MenuBarController.toneLuminanceSlack + 0.01
        )
    }

    private func hsb(_ color: NSColor) -> (hue: CGFloat, brightness: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.usingColorSpace(.sRGB)!.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h * 360, b)
    }

    func testPurpleTurnsToMagenta() {
        let purple = NSColor(hue: 285 / 360, saturation: 0.75, brightness: 0.85, alpha: 1)
        let second = hsb(MenuBarController.toned(purple, step: 1))
        XCTAssertEqual(second.hue, 315, accuracy: 1)
        XCTAssertEqual(second.brightness, 0.85, accuracy: 0.02, "no darkening needed")
    }

    func testOrangeNeitherGoesMuddyNorRedButDarker() {
        // Orange +30° is yellow (too much darkening, olive); −30° is red.
        let orange = NSColor(hue: 28 / 360, saturation: 0.9, brightness: 1, alpha: 1)
        let second = hsb(MenuBarController.toned(orange, step: 1))
        let third = hsb(MenuBarController.toned(orange, step: 2))
        XCTAssertEqual(second.hue, 28, accuracy: 1)
        XCTAssertEqual(third.hue, 28, accuracy: 1)
        XCTAssertEqual(second.brightness, 1 - MenuBarController.toneFallbackStep, accuracy: 0.01)
        XCTAssertLessThan(third.brightness, second.brightness - 0.1, "the third stays apart from the second")
    }

    func testNoTwoStepsOfAColourMatch() {
        // A refused turn must not borrow the next step's turn.
        for degrees in stride(from: 0, to: 360, by: 15) {
            let base = NSColor(hue: CGFloat(degrees) / 360, saturation: 0.8, brightness: 0.9, alpha: 1)
            let tones = (0..<5).map { hsb(MenuBarController.toned(base, step: $0)) }
            for i in tones.indices {
                for j in tones.indices where j > i {
                    let hueGap = min(abs(tones[i].hue - tones[j].hue), 360 - abs(tones[i].hue - tones[j].hue))
                    XCTAssertTrue(hueGap > 10 || abs(tones[i].brightness - tones[j].brightness) > 0.1,
                                  "base \(degrees)°: steps \(i) and \(j) match")
                }
            }
        }
    }

    func testARedColourMayStillTurn() {
        let red = NSColor(hue: 0, saturation: 0.8, brightness: 0.9, alpha: 1)
        // −30° from red stays near red, and is allowed: only new red is avoided.
        let third = hsb(MenuBarController.toned(red, step: 2))
        XCTAssertEqual(third.hue, 330, accuracy: 1)
    }

    func testGreyChipsStepInBrightness() {
        let grey = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        let toned = MenuBarController.toned(grey, step: 1).usingColorSpace(.sRGB)!
        XCTAssertNotEqual(toned.redComponent, 0.5, accuracy: 0.05)
    }

    /// A disc is filled with its widget's colour brought to the tone's
    /// lightness and strength (`ChipColor`; `ChipColorTests` has the
    /// numbers): the hue is the widget's, and grey stays grey.
    func testAChipsFaceIsItsWidgetsColourInTheTone() throws {
        for base in [NSColor.systemPurple, .systemOrange, .systemBlue, .systemGreen, .systemPink, .systemYellow] {
            let chosen = ChipColor.oklch(try XCTUnwrap(ChipColor.rgb(base)))
            let face = ChipColor.oklch(try XCTUnwrap(ChipColor.rgb(MenuBarController.chipFace(base))))
            let gap = abs(face.h - chosen.h)
            XCTAssertLessThan(min(gap, 2 * .pi - gap), 0.04, "the hue is the widget's")
            XCTAssertEqual(face.l, ChipColor.face(.balanced).l, accuracy: 0.01)
            XCTAssertLessThanOrEqual(face.c, ChipColor.face(.balanced).c + 0.005)
        }
        let grey = ChipColor.oklch(try XCTUnwrap(ChipColor.rgb(MenuBarController.chipFace(.systemGray))))
        XCTAssertLessThan(grey.c, ChipColor.greyChroma)
        XCTAssertEqual(grey.l, ChipColor.face(.balanced).l, accuracy: 0.01)
    }
}

