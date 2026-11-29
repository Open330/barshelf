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

    func testAChipKeepsItsElementAcrossRefreshes() {
        let pool = ClusterChipElements()
        let parent = NSView()
        let first = pool.update([chip("cpu", "CPU 23%"), chip("today", "Monday")], frames: frames(2), parent: parent) { _ in }
        XCTAssertTrue(first.childrenChanged)
        XCTAssertEqual(first.elements.map(\.title), ["cpu", "today"])
        XCTAssertEqual(first.elements.map(\.spokenValue), ["CPU 23%", "Monday"])

        // The reading changes: same objects, only the changed one announced,
        // no new children list.
        let second = pool.update([chip("cpu", "CPU 96%", alert: true), chip("today", "Monday")],
                                 frames: frames(2), parent: parent) { _ in }
        XCTAssertFalse(second.childrenChanged)
        XCTAssertTrue(second.elements[0] === first.elements[0])
        XCTAssertTrue(second.elements[1] === first.elements[1])
        XCTAssertEqual(second.revalued.map(\.chipID), ["cpu"])
        XCTAssertTrue(second.retitled.isEmpty)
        XCTAssertEqual(second.elements[0].spokenValue, "CPU 96%, \(StatusTone.critical.spokenName)")

        // Nothing changed (the 2 s tick with the same text): nothing announced.
        let third = pool.update([chip("cpu", "CPU 96%", alert: true), chip("today", "Monday")],
                                frames: frames(2), parent: parent) { _ in }
        XCTAssertFalse(third.childrenChanged)
        XCTAssertTrue(third.revalued.isEmpty)
        XCTAssertTrue(third.retitled.isEmpty)
    }

    func testChipsThatMoveKeepTheirElementsAndPressAtTheirNewPlace() {
        let pool = ClusterChipElements()
        let parent = NSView()
        let first = pool.update([chip("a", "1"), chip("b", "2")], frames: frames(2), parent: parent) { _ in }
        var pressed: [(String, Int)] = []
        let moved = pool.update([chip("c", "3"), chip("b", "2"), chip("a", "1")], frames: frames(3), parent: parent) {
            pressed.append(($0.widgetID, $0.index))
        }
        XCTAssertTrue(moved.childrenChanged)
        XCTAssertTrue(moved.elements[2] === first.elements[0], "a kept its element")
        XCTAssertTrue(moved.elements[1] === first.elements[1], "b kept its element")
        XCTAssertEqual(moved.elements[2].accessibilityFrameInParentSpace(), frames(3)[2])
        XCTAssertTrue(moved.revalued.isEmpty, "moving is not a new reading")
        XCTAssertTrue(moved.elements[2].accessibilityPerformPress())
        XCTAssertEqual(pressed.first?.0, "a")
        XCTAssertEqual(pressed.first?.1, 2)

        // A chip that left and came back is a new element; the pool forgets
        // the one that left.
        _ = pool.update([chip("b", "2")], frames: frames(1), parent: parent) { _ in }
        XCTAssertNil(pool.byID["a"])
        let back = pool.update([chip("b", "2"), chip("a", "1")], frames: frames(2), parent: parent) { _ in }
        XCTAssertFalse(back.elements[1] === first.elements[0])

        pool.reset()
        XCTAssertTrue(pool.update([chip("b", "2"), chip("a", "1")], frames: frames(2), parent: parent) { _ in }
            .childrenChanged, "after a reset the parent gets its list again")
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
