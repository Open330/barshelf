import XCTest
@testable import MenubucketCore

final class MenuBarClusterTests: XCTestCase {
    // MARK: - Geometry

    func testFoldedStackOverlapsAndLeavesRoomForTheIcon() {
        let geometry = ClusterGeometry(count: 5, spacing: .stacked)
        XCTAssertEqual(geometry.collapsedStep, 13)
        XCTAssertEqual(geometry.collapsedWidth, 4 * 13 + 26)
        XCTAssertEqual(geometry.itemWidth, 78 + 4 + 22)
        XCTAssertEqual(geometry.collapsedMarkX, 82)
        XCTAssertEqual(ClusterGeometry(count: 0, spacing: .stacked).itemWidth, ClusterGeometry.markWidth)
    }

    /// Apart, the discs do not overlap: a disc and a 2 pt gap from one to
    /// the next. Stacked is the default.
    func testFoldedApartEveryDiscIsWhole() {
        let geometry = ClusterGeometry(count: 5, spacing: .apart)
        XCTAssertEqual(ClusterGeometry(count: 5), ClusterGeometry(count: 5, spacing: .stacked))
        XCTAssertEqual(geometry.collapsedStep, ClusterGeometry.disc + 2)
        XCTAssertEqual(geometry.collapsedStep, 20)
        XCTAssertEqual(geometry.collapsedX(3), 60)
        XCTAssertEqual(geometry.collapsedWidth, 4 * 20 + 26)
        XCTAssertEqual(geometry.itemWidth, 106 + 4 + 22)
        XCTAssertEqual(geometry.collapsedMarkX, 110)
        XCTAssertEqual(geometry.focusShift, 1)
        XCTAssertEqual(ClusterGeometry(count: 5, spacing: .stacked).focusShift, 8)
        XCTAssertEqual(ClusterGeometry(count: 0).itemWidth, ClusterGeometry.markWidth)
        // Each disc is its own chip, and the gap belongs to the next one.
        XCTAssertEqual(geometry.collapsedIndex(at: 4), 0)
        XCTAssertEqual(geometry.collapsedIndex(at: 21.9), 0)
        XCTAssertEqual(geometry.collapsedIndex(at: 24), 1)
        XCTAssertEqual(geometry.collapsedIndex(at: 41.9), 1)
        XCTAssertEqual(geometry.collapsedIndex(at: 105), 4)
        XCTAssertNil(geometry.collapsedIndex(at: 106))
        XCTAssertEqual(geometry.pillIndex(at: 19.9, focus: nil, pill: 18), 0)
        XCTAssertEqual(geometry.pillIndex(at: 20, focus: nil, pill: 18), 1)
        XCTAssertEqual(geometry.pillIndex(at: 85, focus: nil, pill: 18), 4)
        XCTAssertNil(geometry.pillIndex(at: 106, focus: nil, pill: 18))
        let stacked = ClusterGeometry(count: 5, spacing: .stacked)
        XCTAssertEqual(stacked.pillIndex(at: 12.9, focus: nil, pill: 18), 0)
        XCTAssertEqual(stacked.pillIndex(at: 13, focus: nil, pill: 18), 1)
        XCTAssertNil(stacked.pillIndex(at: 78, focus: nil, pill: 18))
    }

    func testTheHoveredChipStaysPutWhenTheFanOpens() {
        let geometry = ClusterGeometry(count: 5)
        for anchor in 0..<5 {
            XCTAssertEqual(geometry.expandedX(anchor, anchor: anchor), geometry.collapsedX(anchor))
        }
        // Chips before the anchor move left, chips after it move right.
        XCTAssertLessThan(geometry.expandedX(0, anchor: 2), geometry.collapsedX(0))
        XCTAssertGreaterThan(geometry.expandedX(4, anchor: 2), geometry.collapsedX(4))
        XCTAssertEqual(geometry.expandedX(3, anchor: 2) - geometry.expandedX(2, anchor: 2), ClusterGeometry.expandedStep)
    }

    func testOutOfRangeAnchorsClamp() {
        let geometry = ClusterGeometry(count: 3)
        XCTAssertEqual(geometry.expandedX(0, anchor: -4), geometry.expandedX(0, anchor: 0))
        XCTAssertEqual(geometry.expandedX(0, anchor: 9), geometry.expandedX(0, anchor: 2))
    }

    func testFoldedHitTestPicksTheChipOnTop() {
        let geometry = ClusterGeometry(count: 3, spacing: .stacked)
        XCTAssertEqual(geometry.collapsedIndex(at: 5), 0)
        // 12 is inside chip 0 and chip 1: chip 0 lies over chip 1.
        XCTAssertEqual(geometry.collapsedIndex(at: 12), 0)
        // Past chip 0's disc (4...22) it is chip 1 coming out from under it.
        XCTAssertEqual(geometry.collapsedIndex(at: 24), 1)
        XCTAssertEqual(geometry.collapsedIndex(at: 51), 2)
        XCTAssertNil(geometry.collapsedIndex(at: 52))
        XCTAssertNil(geometry.collapsedIndex(at: -1))
        XCTAssertTrue(geometry.isOnMark(collapsedX: geometry.collapsedMarkX + 5))
        XCTAssertFalse(geometry.isOnMark(collapsedX: 20))
    }

    func testFannedOutHitTestHasNoDeadGaps() {
        let geometry = ClusterGeometry(count: 4)
        let anchor = 1
        let first = geometry.expandedX(0, anchor: anchor)
        var x = first
        var seen: [Int] = []
        while x <= geometry.expandedX(3, anchor: anchor) + ClusterGeometry.slot {
            let index = geometry.expandedIndex(at: x, anchor: anchor)
            XCTAssertNotNil(index, "nothing under x=\(x)")
            if let index, seen.last != index { seen.append(index) }
            x += 1
        }
        XCTAssertEqual(seen, [0, 1, 2, 3])
        XCTAssertNil(geometry.expandedIndex(at: first - 20, anchor: anchor))
        XCTAssertTrue(geometry.isOnMark(expandedX: geometry.expandedMarkX(anchor: anchor) + 3, anchor: anchor))
    }

    func testSpanCoversChipsAndIcon() {
        let geometry = ClusterGeometry(count: 3)
        let span = geometry.expandedSpan(anchor: 1)
        XCTAssertEqual(span.lowerBound, geometry.expandedX(0, anchor: 1))
        XCTAssertEqual(span.upperBound, geometry.expandedMarkX(anchor: 1) + ClusterGeometry.markWidth)
    }

    // MARK: - Chips

    func testChipsCarrySymbolRingTintAndAlert() {
        let entries = [
            MenuBarEntry(
                widgetID: "battery", name: "Battery", symbol: "battery.100",
                metrics: [StatusMetric(label: "", value: "80%", number: 80, unit: "%", tint: "good")]
            ),
            MenuBarEntry(
                widgetID: "aas", name: "aas usage", tint: .danger, label: "6% left"
            ),
            MenuBarEntry(widgetID: "k8s", name: "k8s pods", iconOverride: "🚢", label: "3 pods"),
        ]
        let chips = MenuBarClusterPolicy.chips(from: entries) { !$0.unicodeScalars.contains { $0.properties.isEmoji && $0.value > 0x2000 } }
        XCTAssertEqual(chips.map(\.widgetID), ["battery", "aas", "k8s"])

        XCTAssertEqual(chips[0].symbol, "battery.100")
        XCTAssertEqual(chips[0].fraction ?? -1, 0.8, accuracy: 0.0001)
        XCTAssertEqual(chips[0].tint, .good)
        XCTAssertFalse(chips[0].alert)

        XCTAssertNil(chips[1].symbol)
        XCTAssertEqual(chips[1].initial, "A")
        XCTAssertNil(chips[1].fraction, "\"6% left\" is not a bare percentage")
        XCTAssertTrue(chips[1].alert)

        XCTAssertNil(chips[2].symbol)
        XCTAssertEqual(chips[2].initial, "🚢")
        XCTAssertTrue(chips[2].spoken.hasPrefix("k8s pods"))
    }

    func testLabelPercentFillsTheRingAndClamps() {
        let chips = MenuBarClusterPolicy.chips(from: [
            MenuBarEntry(widgetID: "a", name: "CPU", label: "42%"),
            MenuBarEntry(widgetID: "b", name: "Disk", metrics: [StatusMetric(value: "130%", number: 130, unit: "%")]),
        ])
        XCTAssertEqual(chips[0].fraction ?? -1, 0.42, accuracy: 0.0001)
        XCTAssertEqual(chips[1].fraction, 1)
    }

    func testChipCountIsCapped() {
        let entries = (0..<20).map { MenuBarEntry(widgetID: "w\($0)", name: "W\($0)", label: "\($0)") }
        XCTAssertLessThanOrEqual(MenuBarClusterPolicy.chips(from: entries).count, MenuBarClusterPolicy.maxChips)
    }

    func testInitialSkipsPunctuation() {
        XCTAssertEqual(MenuBarClusterPolicy.initial(of: "(beta) clock"), "B")
        XCTAssertEqual(MenuBarClusterPolicy.initial(of: "…"), "•")
    }

    // MARK: - Preference

    func testLayoutDefaultsToItemsAndDecodesLeniently() throws {
        XCTAssertEqual(AppPreferences().menuBarLayout, .items)
        let cluster = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"menuBarLayout":"cluster"}"#.utf8))
        XCTAssertEqual(cluster.menuBarLayout, .cluster)
        let unknown = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"menuBarLayout":"orbit"}"#.utf8))
        XCTAssertEqual(unknown.menuBarLayout, .items)
        var prefs = AppPreferences()
        prefs.menuBarLayout = .cluster
        let roundTrip = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(roundTrip.menuBarLayout, .cluster)
    }
}

final class MenuBarClusterProfileTests: XCTestCase {
    func testProfilesSplitIntoOneChipEach() {
        let readings = [
            StatusMetric(id: "work", label: "work-01", value: "36%", number: 36, unit: "%", tint: "good"),
            StatusMetric(id: "personal", label: "personal", value: "18%", number: 18, unit: "%", tint: "warning"),
            StatusMetric(label: "team-x", value: "6%", number: 6, unit: "%", tint: "danger"),
        ]
        var entry = MenuBarEntry(widgetID: "aas", name: "aas usage", style: .metrics, metrics: readings)
        entry.profiles = true
        entry.profileMetrics = MenuBarPolicy.normalizedMetrics(readings, limit: 8)
        XCTAssertEqual(entry.metrics.count, MenuBarPolicy.maxMetrics, "the item itself still draws two")
        let chips = MenuBarClusterPolicy.chips(from: [entry, MenuBarEntry(widgetID: "b", name: "Battery", label: "80%")])
        XCTAssertEqual(chips.map(\.id), ["aas#metric:work", "aas#metric:personal", "aas#metric[2]", "b"])
        XCTAssertEqual(Set(chips.prefix(3).map(\.widgetID)), ["aas"])
        XCTAssertEqual(chips[0].name, "work-01")
        XCTAssertEqual(chips[0].initial, "W")
        XCTAssertEqual(chips[1].fraction ?? -1, 0.18, accuracy: 0.0001)
        XCTAssertEqual(chips[1].tint, .warning)
        XCTAssertTrue(chips[2].alert)
        XCTAssertEqual(chips[2].reading, "6%")
        XCTAssertTrue(chips[0].spoken.hasPrefix("aas usage"))
        // VoiceOver names a profile chip by its widget, its reading the rest.
        XCTAssertEqual(chips[0].spokenName, "aas usage")
        XCTAssertEqual(chips[0].spokenReading, String(chips[0].spoken.dropFirst("aas usage, ".count)))
        XCTAssertEqual(chips[3].spokenName, "Battery")
        XCTAssertEqual(chips[3].spokenReading, "80%")
    }

    /// Readings sharing an id, an id that looks like another reading's
    /// index, and a widget copy whose id looks like a profile's: every
    /// chip still has an id of its own.
    func testChipIDsAreUniqueAndApart() {
        let readings = [
            StatusMetric(id: "a", label: "one", value: "1"),
            StatusMetric(id: "a", label: "two", value: "2"),
            StatusMetric(label: "three", value: "3"),
            StatusMetric(id: "2", label: "four", value: "4"),
        ]
        var entry = MenuBarEntry(widgetID: "w", name: "W", style: .metrics, metrics: readings)
        entry.profiles = true
        entry.profileMetrics = readings
        let copy = MenuBarEntry(widgetID: "w#2", name: "W copy", label: "5")
        let ids = MenuBarClusterPolicy.chips(from: [entry, copy]).map(\.id)
        XCTAssertEqual(ids, ["w#metric:a", "w#metric:a~2", "w#metric[2]", "w#metric:2", "w#2"])
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testASpokenReadingIsWhatFollowsTheName() {
        XCTAssertEqual(ClusterChip(widgetID: "n", name: "Notes", initial: "N", spoken: "Notes").spokenReading, "")
        XCTAssertEqual(
            ClusterChip(widgetID: "c", name: "CPU", initial: "C", spoken: "CPU, 23%").spokenReading, "23%"
        )
        XCTAssertEqual(
            ClusterChip(widgetID: "c", name: "CPU", initial: "C", spoken: "23 percent").spokenReading, "23 percent"
        )
    }

    func testProfilesFlagIgnoredForASingleMetric() {
        var entry = MenuBarEntry(widgetID: "aas", name: "aas", metrics: [StatusMetric(label: "a", value: "1")])
        entry.profiles = true
        XCTAssertEqual(MenuBarClusterPolicy.chips(from: [entry]).map(\.id), ["aas"])
    }

    func testManifestDecodesProfiles() throws {
        let item = try JSONDecoder().decode(
            Manifest.StatusItem.self, from: Data(#"{"mode":"text","style":"metrics","profiles":true}"#.utf8)
        )
        XCTAssertEqual(item.profiles, true)
    }
}

final class MenuBarClusterFocusTests: XCTestCase {
    /// Every rule here holds for both spacings.
    private func geometries(_ count: Int) -> [ClusterGeometry] {
        ChipAppearance.Spacing.allCases.map { ClusterGeometry(count: count, spacing: $0) }
    }

    func testFocusOpensAGapOnEachSideOfTheFocusedChip() {
        for count in 2...MenuBarClusterPolicy.maxChips { for g in geometries(count) {
            XCTAssertFalse(g.hidesMark(focus: nil))
            for focus in 0..<count {
                XCTAssertTrue(g.hidesMark(focus: focus))
                for index in 1..<count {
                    let gap = g.focusedX(index, focus: focus) - g.focusedX(index - 1, focus: focus)
                    // The two gaps beside the focused chip open; the rest
                    // stay folded.
                    let opens = index == focus || index == focus + 1
                    XCTAssertEqual(gap, opens ? ClusterGeometry.revealStep : g.collapsedStep, accuracy: 0.0001)
                }
                XCTAssertLessThanOrEqual(g.focusedX(count - 1, focus: focus) + ClusterGeometry.slot, g.itemWidth, "stays inside the item")
            }
        } }
        XCTAssertFalse(ClusterGeometry(count: 1).hidesMark(focus: 0), "a lone chip keeps the icon")
    }

    func testFocusStaysPutUnderAStillPointer() {
        for count in 2...MenuBarClusterPolicy.maxChips { for g in geometries(count) {
            var x = 0.0
            while x < g.collapsedWidth {
                // Folded, the pointer picks a chip; laid out for it, the
                // pointer is still on it.
                if let first = g.focusedIndex(at: x, focus: nil) {
                    XCTAssertEqual(g.focusedIndex(at: x, focus: first), first, "count \(count) x \(x)")
                }
                x += 0.5
            }
        } }
    }

    func testTheIconStaysClickableWhileFolded() {
        let g = ClusterGeometry(count: 4)
        XCTAssertNil(g.focusedIndex(at: g.collapsedMarkX + 5, focus: nil))
    }

    func testEveryChipIsReachableSweepingAcrossFourChips() {
        let g = ClusterGeometry(count: 4)
        for direction in [1.0, -1.0] {
            // Right from the left edge folded; back left from the last chip.
            var focus: Int? = direction > 0 ? nil : 3
            var seen = Set<Int>()
            var x = direction > 0 ? 0 : g.collapsedWidth - 0.25
            while x >= 0, x < g.itemWidth {
                if let index = g.focusedIndex(at: x, focus: focus) {
                    focus = index
                    seen.insert(index)
                }
                x += 0.25 * direction
            }
            XCTAssertEqual(seen, [0, 1, 2, 3], "sweep \(direction)")
        }
    }

    func testAPillPushesItsNeighboursAndStaysUnderAStillPointer() {
        for count in 2...MenuBarClusterPolicy.maxChips { for g in geometries(count) {
            for pill in [18.0, 40, 64, 101] {
                let pills = Array(repeating: pill, count: count)
                let lead = g.hoverLead(pills: pills)
                for focus in 0..<count {
                    let xs = g.pillLayout(focus: focus, pill: pill)
                    // Inside the item, the room on its left included.
                    XCTAssertGreaterThanOrEqual(xs[0], -lead - 0.0001)
                    let end = focus == count - 1 ? xs[focus] + pill + 2 * ClusterGeometry.slotInset : xs[count - 1] + ClusterGeometry.slot
                    XCTAssertLessThanOrEqual(end, g.itemWidth + 0.0001)
                    // The pill stands apart on both sides.
                    if focus > 0 { XCTAssertEqual(xs[focus] - xs[focus - 1], ClusterGeometry.revealStep, accuracy: 0.0001) }
                    if focus < count - 1 {
                        XCTAssertEqual(xs[focus + 1] - xs[focus], pill + ClusterGeometry.revealStep - ClusterGeometry.disc, accuracy: 0.0001)
                    }
                }
                // Folded, the pointer picks a chip; laid out for it, the
                // pointer is still on it.
                var x = 0.0
                while x < g.collapsedWidth {
                    if let first = g.pillIndex(at: x, focus: nil, pill: pill) {
                        XCTAssertEqual(g.pillIndex(at: x, focus: first, pill: pill), first, "count \(count) pill \(pill) x \(x)")
                    }
                    x += 0.5
                }
            }
        } }
    }

    func testEveryChipIsReachableAlongPills() {
        let g = ClusterGeometry(count: 4)
        let pill = 64.0
        let lead = g.hoverLead(pills: Array(repeating: pill, count: 4))
        var focus: Int?
        var seen = Set<Int>()
        var x = 0.0
        while x < g.itemWidth {
            if let index = g.pillIndex(at: x, focus: focus, pill: pill) { focus = index; seen.insert(index) }
            x += 0.25
        }
        XCTAssertEqual(seen, [0, 1, 2, 3])
        seen = []
        x = g.itemWidth - 0.25
        while x >= -lead {
            if let index = g.pillIndex(at: x, focus: focus, pill: pill) { focus = index; seen.insert(index) }
            x -= 0.25
        }
        XCTAssertEqual(seen, [0, 1, 2, 3])
    }

    func testPillValueIsTheReadingWithoutItsLabel() {
        XCTAssertEqual(MenuBarClusterPolicy.shortValue(" 22% "), "22%")
        XCTAssertEqual(MenuBarClusterPolicy.shortValue("12345678901"), "123456789…")
        let quiet = MenuBarEntry(widgetID: "k", name: "Keep Awake")
        XCTAssertEqual(MenuBarClusterPolicy.pillText(quiet, reading: ""), "", "an icon-only widget has no value")
        var entry = MenuBarEntry(widgetID: "w", name: "System", metrics: [StatusMetric(label: "CPU", value: "22%")])
        XCTAssertEqual(MenuBarClusterPolicy.value(of: entry), "22%")
        entry.metrics = []
        XCTAssertNil(MenuBarClusterPolicy.value(of: entry))
    }

    func testTheChipBesideAPillIsTheOneSelectedWhereItIsDrawn() {
        for count in 2...MenuBarClusterPolicy.maxChips { for g in geometries(count) {
            for pill in [18.0, 54, 90] {
                for focus in 1..<count {
                    let xs = g.pillLayout(focus: focus, pill: pill)
                    // The middle of the visible part of the chip before the pill.
                    let discStart = xs[focus - 1] + ClusterGeometry.slotInset
                    let pillStart = xs[focus] + ClusterGeometry.slotInset
                    let visibleEnd = min(discStart + ClusterGeometry.disc, pillStart)
                    let x = (discStart + visibleEnd) / 2
                    XCTAssertEqual(g.pillIndex(at: x, focus: focus, pill: pill), focus - 1, "count \(count) pill \(pill) focus \(focus)")
                }
            }
        } }
    }
}
