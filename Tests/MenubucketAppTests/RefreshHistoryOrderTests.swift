import XCTest
@testable import MenubucketApp

/// Settings ▸ Advanced lists the widgets that need you first, so the red
/// Failing figure leads to a row near the top instead of one among dozens.
final class RefreshHistoryOrderTests: XCTestCase {
    typealias Group = AdvancedSettingsPage.RefreshHistoryGroup

    func testGroupFromOutcomeAndPermission() {
        XCTAssertEqual(Group(lastOutcomeWasSuccess: false, permission: .allowed), .failing)
        // A failure stays a failure even while it waits for permission: the
        // row offers Allow… as its fix.
        XCTAssertEqual(Group(lastOutcomeWasSuccess: false, permission: .notAsked), .failing)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: nil, permission: .notNeeded), .waiting)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: nil, permission: .allowed), .waiting)
        // Worked once, but will not run again until allowed.
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .notAsked), .waiting)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .denied), .waiting)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .allowed), .working)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .notNeeded), .working)
    }

    func testFailingThenWaitingThenWorking() {
        let items: [(String, Group)] = [
            ("cpu", .working), ("weather", .waiting), ("github", .failing),
            ("battery", .working), ("calendar", .failing), ("vault", .waiting),
        ]
        let ordered = AdvancedSettingsPage.refreshHistoryOrder(items) { $0.1 }.map(\.0)
        XCTAssertEqual(ordered, ["github", "calendar", "weather", "vault", "cpu", "battery"])
    }

    /// Within a group the runtime's order stays, even across many equal keys.
    func testOrderIsStableWithinGroups() {
        let items = (0..<200).map { index in (index, index % 3 == 0 ? Group.failing : .working) }
        let ordered = AdvancedSettingsPage.refreshHistoryOrder(items) { $0.1 }.map(\.0)
        let failing = items.filter { $0.1 == .failing }.map(\.0)
        let working = items.filter { $0.1 == .working }.map(\.0)
        XCTAssertEqual(ordered, failing + working)
    }

    func testEmptyAndAllWorkingAreUnchanged() {
        XCTAssertEqual(AdvancedSettingsPage.refreshHistoryOrder([Int]()) { _ in .working }, [])
        XCTAssertEqual(AdvancedSettingsPage.refreshHistoryOrder([3, 1, 2]) { _ in .working }, [3, 1, 2])
    }
}
