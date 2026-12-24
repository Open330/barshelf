import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// What VoiceOver says for a chip and for a card, and that a chip's element
/// survives the refreshes that change what it says.
@MainActor
final class WidgetSpeechTests: XCTestCase {
    // MARK: - Words

    func testOnlyTintsThatAskForALookCarryATone() {
        XCTAssertEqual(WidgetSpeech.tone(for: .danger), .critical)
        XCTAssertEqual(WidgetSpeech.tone(for: .warning), .warning)
        for tint in [MenuBarTint.accent, .good, .secondary] {
            XCTAssertNil(WidgetSpeech.tone(for: tint))
        }
        XCTAssertNil(WidgetSpeech.tone(for: nil))
    }

    /// The Classic Dock speaks what its glance shows, not just the name.
    func testADockGlanceSpeaksItsReadingOrWhyItCouldNotRefresh() {
        let load = SharedShelf.Summary(value: "23%", metrics: [
            .init(label: "CPU", value: "23%"), .init(label: "Memory", value: "61%"),
            .init(label: "Disk", value: "40%"),
        ])
        XCTAssertEqual(DockWidgetGlance.spoken(name: "System", summary: load, error: nil),
                       "System, CPU 23%, Memory 61%", "the two it shows")
        XCTAssertEqual(DockWidgetGlance.spoken(name: "Today", summary: .init(value: "30"), error: nil), "Today, 30")
        XCTAssertEqual(DockWidgetGlance.spoken(name: "Notes", summary: nil, error: nil), "Notes")
        let bar = SharedShelf.Summary(metrics: [.init(label: "Memory", fraction: 0.61)])
        XCTAssertEqual(DockWidgetGlance.spoken(name: "System", summary: bar, error: nil),
                       "System, Memory \(0.61.formatted(.percent.precision(.fractionLength(0))))")

        let explanation = ErrorExplainer.explain("timed out")
        XCTAssertEqual(DockWidgetGlance.spoken(name: "System", summary: load, error: "timed out"),
                       "System, \(explanation.cause) \(explanation.fix)", "an error stands in for the reading")
    }

    func testACardSummaryIsNameReadingAndTone() {
        XCTAssertEqual(
            WidgetSpeech.cardSummary(name: "System", reading: "CPU 96%", tone: .warning),
            "System, CPU 96%, \(StatusTone.warning.spokenName)"
        )
        XCTAssertEqual(
            WidgetSpeech.cardSummary(name: "Today", reading: "Monday 30 November", tone: nil),
            "Today, Monday 30 November"
        )
        XCTAssertEqual(WidgetSpeech.cardSummary(name: "Notes", reading: nil, tone: nil), "Notes")
        XCTAssertEqual(WidgetSpeech.cardSummary(name: "Notes", reading: "  ", tone: nil), "Notes")
        // A state stands in for the reading and its tone.
        XCTAssertEqual(
            WidgetSpeech.cardSummary(name: "Mail", reading: "3", tone: .critical, state: PermissionWaiting.title),
            "Mail, \(PermissionWaiting.title)"
        )
    }

    func testACardSpeaksTheReadingItsMenuBarEntrySpeaks() {
        let snapshot = WidgetSnapshot(
            widgetID: "system", viewTree: UINode(type: "text", text: "rows"), updatedAt: Date(),
            statusMetrics: [StatusMetric(id: "cpu", label: "CPU", value: "96%", tint: "warning")]
        )
        let entry = menuBarEntry(for: snapshot)
        XCTAssertEqual(
            WidgetCardView.accessibilitySummary(name: "System", entry: entry, snapshot: snapshot, overlay: nil),
            "System, \(MenuBarPolicy.accessibilityText(entry)), \(StatusTone.warning.spokenName)"
        )
        XCTAssertTrue(MenuBarPolicy.accessibilityText(entry).contains("96%"))

        let today = WidgetSnapshot(
            widgetID: "today", viewTree: UINode(type: "text", text: "rows"), updatedAt: Date(),
            statusLabel: "Monday 30 November"
        )
        XCTAssertEqual(
            WidgetCardView.accessibilitySummary(name: "Today", entry: menuBarEntry(for: today), snapshot: today, overlay: nil),
            "Today, Monday 30 November"
        )
    }

    func testACardInAStateSaysTheState() {
        let empty = WidgetSnapshot(widgetID: "w")
        XCTAssertEqual(WidgetCardView.spokenState(overlay: .approvalNeeded([]), snapshot: empty), PermissionWaiting.title)
        XCTAssertNotNil(WidgetCardView.spokenState(overlay: .denied([]), snapshot: empty))
        XCTAssertNotNil(WidgetCardView.spokenState(overlay: .disabled(reason: "x"), snapshot: empty))
        var failed = empty
        failed.error = "boom"
        XCTAssertNotNil(WidgetCardView.spokenState(overlay: nil, snapshot: failed))
        // A failed refresh over a cached tree still speaks the cached reading.
        failed.viewTree = UINode(type: "text", text: "old")
        XCTAssertNil(WidgetCardView.spokenState(overlay: nil, snapshot: failed))
        XCTAssertNil(WidgetCardView.spokenState(overlay: nil, snapshot: empty))
    }

    func testOpenIsOfferedOnlyForACardThatOpensSomething() {
        var tree = UINode(type: "vstack")
        XCTAssertNil(WidgetCardView.openAction(of: tree, overlay: nil))
        tree.action = NodeAction(type: "openURL", url: "https://example.com")
        XCTAssertEqual(WidgetCardView.openAction(of: tree, overlay: nil)?.type, "openURL")
        XCTAssertNil(WidgetCardView.openAction(of: tree, overlay: .approvalNeeded([])))
        tree.action = NodeAction(type: "refresh")
        XCTAssertNil(WidgetCardView.openAction(of: tree, overlay: nil))
    }

    func testAChipIsTitledByItsWidgetAndValuedByItsReading() {
        let chip = ClusterChip(
            widgetID: "system", name: "System", initial: "S", alert: true, spoken: "System, CPU 96%"
        )
        XCTAssertEqual(WidgetSpeech.chipLabel(chip), "System")
        XCTAssertEqual(WidgetSpeech.chipValue(chip), "CPU 96%, \(StatusTone.critical.spokenName)")
        let quiet = ClusterChip(widgetID: "notes", name: "Notes", initial: "N", spoken: "Notes")
        XCTAssertEqual(WidgetSpeech.chipValue(quiet), "")
    }

    // MARK: - Chip elements

    private func chip(_ id: String, _ spoken: String, alert: Bool = false) -> ClusterChip {
        ClusterChip(widgetID: id, name: id, initial: "X", alert: alert, spoken: "\(id), \(spoken)")
    }

    private func frames(_ count: Int) -> [NSRect] {
        (0..<count).map { NSRect(x: CGFloat($0) * 20, y: 0, width: 20, height: 24) }
    }

    private func update(
        _ pool: ClusterChipElements, _ chips: [ClusterChip], parent: AnyObject,
        clickNames: [String: String] = [:],
        openCard: @escaping (String) -> Bool = { _ in true }, click: @escaping (String) -> Bool = { _ in true }
    ) -> ClusterChipElements.Update {
        pool.update(chips, frames: frames(chips.count), clickNames: clickNames, parent: parent,
                    openCard: openCard, click: click)
    }

    func testAChipKeepsItsElementAcrossRefreshes() {
        let pool = ClusterChipElements()
        let parent = NSView()
        let first = update(pool, [chip("cpu", "CPU 23%"), chip("today", "Monday")], parent: parent)
        XCTAssertTrue(first.childrenChanged)
        XCTAssertEqual(first.elements.map(\.title), ["cpu", "today"])
        XCTAssertEqual(first.elements.map(\.spokenValue), ["CPU 23%", "Monday"])

        // The reading changes: same objects, only the changed one announced,
        // no new children list.
        let second = update(pool, [chip("cpu", "CPU 96%", alert: true), chip("today", "Monday")], parent: parent)
        XCTAssertFalse(second.childrenChanged)
        XCTAssertTrue(second.elements[0] === first.elements[0])
        XCTAssertTrue(second.elements[1] === first.elements[1])
        XCTAssertEqual(second.revalued.map(\.chipID), ["cpu"])
        XCTAssertTrue(second.retitled.isEmpty)
        XCTAssertEqual(second.elements[0].spokenValue, "CPU 96%, \(StatusTone.critical.spokenName)")

        // Nothing changed (the 2 s tick with the same text): nothing announced.
        let third = update(pool, [chip("cpu", "CPU 96%", alert: true), chip("today", "Monday")], parent: parent)
        XCTAssertFalse(third.childrenChanged)
        XCTAssertTrue(third.revalued.isEmpty)
        XCTAssertTrue(third.retitled.isEmpty)
    }

    func testOpeningSwitchingAndClosingAChipReportOnlyChangedAXElements() {
        let pool = ClusterChipElements()
        let parent = NSView()
        let chips = [chip("cpu", "CPU 23%"), chip("memory", "61%")]
        let elements = update(pool, chips, parent: parent).elements

        XCTAssertEqual(pool.setSelection("cpu").map(\.chipID), ["cpu"])
        XCTAssertTrue(elements[0].isAccessibilitySelected())
        XCTAssertTrue(elements[0].isAccessibilityExpanded())
        XCTAssertFalse(elements[1].isAccessibilityExpanded())
        XCTAssertTrue(pool.setSelection("cpu").isEmpty)

        XCTAssertEqual(pool.setSelection("memory").map(\.chipID), ["cpu", "memory"])
        let refreshed = update(pool, Array(chips.reversed()), parent: parent)
        XCTAssertTrue(refreshed.revalued.isEmpty)
        XCTAssertFalse(elements[0].isAccessibilityExpanded())
        XCTAssertTrue(elements[1].isAccessibilityExpanded())

        XCTAssertEqual(pool.setSelection(nil).map(\.chipID), ["memory"])
        for element in elements {
            XCTAssertFalse(element.isAccessibilitySelected())
            XCTAssertFalse(element.isAccessibilityExpanded())
        }
        XCTAssertTrue(pool.setSelection(nil).isEmpty)
    }

    func testAnOldReadingSaysSoAtOnce() {
        let pool = ClusterChipElements()
        let parent = NSView()
        var cpu = chip("cpu", "CPU 23%")
        _ = update(pool, [cpu], parent: parent)
        cpu.isStale = true
        let stale = update(pool, [cpu], parent: parent)
        XCTAssertEqual(stale.revalued.map(\.chipID), ["cpu"])
        XCTAssertEqual(stale.elements[0].spokenValue, "CPU 23%, \(String(localized: "Not updated recently"))")
    }

    func testChipsThatMoveKeepTheirElementsAndPressAtTheirChip() {
        let pool = ClusterChipElements()
        let parent = NSView()
        let first = update(pool, [chip("a", "1"), chip("b", "2")], parent: parent)
        var opened: [String] = []
        let moved = update(pool, [chip("c", "3"), chip("b", "2"), chip("a", "1")], parent: parent,
                           openCard: { opened.append($0); return true })
        XCTAssertTrue(moved.childrenChanged)
        XCTAssertTrue(moved.elements[2] === first.elements[0], "a kept its element")
        XCTAssertTrue(moved.elements[1] === first.elements[1], "b kept its element")
        XCTAssertEqual(moved.elements[2].accessibilityFrameInParentSpace(), frames(3)[2])
        XCTAssertTrue(moved.revalued.isEmpty, "moving is not a new reading")
        XCTAssertTrue(moved.elements[2].accessibilityPerformPress())
        XCTAssertEqual(opened, ["a"], "a press names its chip, not a position")

        pool.reset()
        XCTAssertTrue(update(pool, [chip("b", "2"), chip("a", "1")], parent: parent).childrenChanged,
                      "after a reset the parent gets its list again")
    }

    /// VoiceOver may still hold the element of a chip that has left the
    /// bar: pressing it does nothing and says so.
    func testARetiredChipCannotBePressed() {
        let pool = ClusterChipElements()
        let parent = NSView()
        var opened: [String] = []
        let first = update(pool, [chip("a", "1"), chip("b", "2")], parent: parent,
                           openCard: { opened.append($0); return true })
        let gone = first.elements[0]
        _ = update(pool, [chip("b", "2")], parent: parent, openCard: { opened.append($0); return true })
        XCTAssertNil(pool.byID["a"])
        XCTAssertTrue(gone.isRetired)
        XCTAssertFalse(gone.accessibilityPerformPress())
        XCTAssertFalse(gone.performClick())
        XCTAssertEqual(opened, [])
        // Back again, it is a new element.
        let back = update(pool, [chip("b", "2"), chip("a", "1")], parent: parent)
        XCTAssertFalse(back.elements[1] === gone)
    }

    /// Two readings of one widget with the same id, and a copy whose id
    /// looks like a profile's: each chip gets an element of its own.
    func testChipsThatLookAlikeDoNotShareAnElement() {
        let readings = [
            StatusMetric(id: "a", label: "one", value: "1"),
            StatusMetric(id: "a", label: "two", value: "2"),
        ]
        var entry = MenuBarEntry(widgetID: "w", name: "W", style: .metrics, metrics: readings)
        entry.profiles = true
        entry.profileMetrics = readings
        let chips = MenuBarClusterPolicy.chips(from: [entry, MenuBarEntry(widgetID: "w#2", name: "Copy", label: "3")])
        let elements = update(ClusterChipElements(), chips, parent: NSView()).elements
        XCTAssertEqual(elements.count, 3)
        XCTAssertEqual(Set(elements.map(ObjectIdentifier.init)).count, 3)
    }

    /// A chip whose click refreshes (or opens a link, or the hub) still
    /// opens its card on VO-Space; the click is a named action beside it.
    func testACustomClickIsANamedActionAndPressOpensTheCard() throws {
        let pool = ClusterChipElements()
        let parent = NSView()
        var opened: [String] = [], clicked: [String] = []
        let refreshName = try XCTUnwrap(WidgetSpeech.clickActionName(.refresh))
        let result = update(
            pool, [chip("cpu", "CPU 23%"), chip("today", "Monday")], parent: parent,
            clickNames: ["cpu": refreshName],
            openCard: { opened.append($0); return true }, click: { clicked.append($0); return true }
        )
        let cpu = result.elements[0], today = result.elements[1]
        let showCard = String(localized: "Show Card")
        XCTAssertEqual(cpu.actionNames, [showCard, refreshName])
        XCTAssertEqual(today.actionNames, [showCard], "a chip whose click opens the card has nothing more")
        XCTAssertTrue(cpu.accessibilityPerformPress())
        XCTAssertEqual(opened, ["cpu"])
        XCTAssertTrue(clicked.isEmpty, "the press opens the card, not the refresh")
        let refresh = try XCTUnwrap(cpu.accessibilityCustomActions()?.last)
        XCTAssertTrue(refresh.handler?() ?? false)
        XCTAssertEqual(clicked, ["cpu"])
        XCTAssertNil(WidgetSpeech.clickActionName(.card))
        XCTAssertNotNil(WidgetSpeech.clickActionName(.open))
        XCTAssertNotNil(WidgetSpeech.clickActionName(.hub))
    }

    /// The status item's button can be replaced: the same elements move to
    /// the new one, and it is given the list.
    func testANewParentGetsTheSameElements() {
        let pool = ClusterChipElements()
        let old = NSView(), new = NSView()
        let first = update(pool, [chip("a", "1")], parent: old)
        let moved = update(pool, [chip("a", "1")], parent: new)
        XCTAssertTrue(moved.childrenChanged)
        XCTAssertTrue(moved.elements[0] === first.elements[0])
        XCTAssertTrue((moved.elements[0].accessibilityParent() as AnyObject?) === new)
    }

    // MARK: - Show in the menu bar

    func testShowingInTheMenuBarSaysWhatTheBarShows() {
        // What the promoter owns: capped, in order. A widget with eight
        // profiles fills a cluster's chips on its own.
        let profiles = (0..<8).map { StatusMetric(id: "m\($0)", label: "m\($0)", value: "\($0)") }
        var wide = MenuBarEntry(widgetID: "p", name: "P", style: .metrics, metrics: profiles)
        wide.profiles = true
        wide.profileMetrics = profiles
        let entries = [wide] + (1...4).map { MenuBarEntry(widgetID: "w\($0)", name: "W\($0)", label: "\($0)") }
        XCTAssertEqual(MenuBarShowOutcome.of("w1", owned: entries, dormant: [], layout: .items), .shown)
        XCTAssertEqual(MenuBarShowOutcome.of("w1", owned: entries, dormant: ["w1"], layout: .items),
                       .waitingForCondition)
        XCTAssertEqual(MenuBarShowOutcome.of("x", owned: entries, dormant: [], layout: .items), .noRoom)
        // In a cluster the eight chips are taken: owned, but not seen.
        XCTAssertEqual(MenuBarShowOutcome.of("w1", owned: entries, dormant: [], layout: .cluster), .noRoom)
        XCTAssertEqual(MenuBarShowOutcome.of("w1", owned: entries, dormant: ["p"], layout: .cluster), .shown)
        XCTAssertNotEqual(MenuBarShowOutcome.noRoom.announcement, MenuBarShowOutcome.shown.announcement)
        XCTAssertEqual(MenuBarShowOutcome.waitingForPermission.announcement, PermissionWaiting.title)
    }

    // MARK: - Helpers

    private func menuBarEntry(for snapshot: WidgetSnapshot) -> MenuBarEntry {
        MenuBarPolicy.buildEntry(MenuBarEntryInputs(
            widgetID: snapshot.widgetID, name: snapshot.widgetID,
            statusItem: .init(mode: "dynamic"),
            placement: MenuBarPlacement(enabled: false),
            snapshot: snapshot,
            isSymbolName: { _ in true }
        )).entry
    }
}

private extension ClusterChipElement {
    var title: String { accessibilityLabel() ?? "" }
}
