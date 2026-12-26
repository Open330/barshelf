import XCTest
import MenubucketCore
@testable import MenubucketApp

/// Settings ▸ Advanced lists the widgets that need you first, so the red
/// Failing figure leads to a row near the top instead of one among dozens.
/// The rows and the figures come from one classification.
final class RefreshHistoryOrderTests: XCTestCase {
    typealias Group = AdvancedSettingsPage.RefreshHistoryGroup

    func testGroupFromOutcomeAndPermission() {
        XCTAssertEqual(Group(lastOutcomeWasSuccess: false, permission: .allowed), .failing)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: false, permission: .notNeeded), .failing)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: nil, permission: .notNeeded), .notRunYet)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: nil, permission: .allowed), .notRunYet)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: nil, permission: .notAsked), .waitingForPermission)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .allowed), .working)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .notNeeded), .working)
    }

    /// Worked, then revoked: the row says it waits for permission, and the
    /// figures count it as waiting, not working.
    func testRevokeAfterSuccessIsWaitingNotWorking() {
        let revoked = Group(lastOutcomeWasSuccess: true, permission: .notAsked)
        XCTAssertEqual(revoked, .waitingForPermission)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: true, permission: .denied), .waitingForPermission)
        let summary = AdvancedSettingsPage.refreshHistorySummary([(id: "weather", group: revoked)])
        XCTAssertEqual(summary, .init(working: 0, failing: 0, waiting: 1, firstFailingID: nil))
    }

    /// A failure whose current blocker is permission: the permission state
    /// leads (the error is stale), and the Failing figure neither counts it
    /// nor jumps to it.
    func testFailureBlockedByPermissionIsWaiting() {
        let blocked = Group(lastOutcomeWasSuccess: false, permission: .notAsked)
        XCTAssertEqual(blocked, .waitingForPermission)
        XCTAssertEqual(Group(lastOutcomeWasSuccess: false, permission: .denied), .waitingForPermission)
        let rows = AdvancedSettingsPage.refreshHistoryOrder(
            [(id: "vault", group: blocked), (id: "github", group: Group.failing)]) { $0.group }
        XCTAssertEqual(rows.map(\.id), ["github", "vault"])
        let summary = AdvancedSettingsPage.refreshHistorySummary(rows)
        XCTAssertEqual(summary, .init(working: 0, failing: 1, waiting: 1, firstFailingID: "github"))
    }

    func testFailingThenWaitingThenWorking() {
        let items: [(String, Group)] = [
            ("cpu", .working), ("weather", .notRunYet), ("github", .failing),
            ("battery", .working), ("calendar", .failing), ("vault", .waitingForPermission),
        ]
        let ordered = AdvancedSettingsPage.refreshHistoryOrder(items) { $0.1 }.map(\.0)
        // Not run and waiting for permission share a group: runtime order.
        XCTAssertEqual(ordered, ["github", "calendar", "weather", "vault", "cpu", "battery"])
    }

    func testSummaryCountsEveryGroupAndJumpsToTheFirstFailingRow() {
        let items: [(id: String, group: Group)] = [
            (id: "cpu", group: .working), (id: "weather", group: .notRunYet),
            (id: "github", group: .failing), (id: "calendar", group: .failing),
            (id: "vault", group: .waitingForPermission),
        ]
        let ordered = AdvancedSettingsPage.refreshHistoryOrder(items) { $0.group }
        XCTAssertEqual(AdvancedSettingsPage.refreshHistorySummary(ordered),
                       .init(working: 1, failing: 2, waiting: 2, firstFailingID: "github"))
        XCTAssertEqual(AdvancedSettingsPage.refreshHistorySummary([]), .init())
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

    /// A fix that lives in the widget's Settings puts Settings… first; an
    /// undeclared capability (fixed by a widget update) does not.
    func testSettingsLeadsOnlyWhenTheFixIsInSettings() {
        func leads(_ raw: String) -> Bool {
            AdvancedSettingsPage.fixLeadsToSettings(ErrorExplainer.explain(raw, context: .refresh))
        }
        XCTAssertTrue(leads("http source failed (HTTP 401)"))
        XCTAssertTrue(leads("http source failed (HTTP 403)"))
        XCTAssertTrue(leads("http source failed (HTTP 404)"))
        XCTAssertTrue(leads("path is not covered by permissions.readPaths: ~/Downloads/config.json"))
        XCTAssertFalse(leads("command not permitted by manifest allowlist: /bin/rm"))
        XCTAssertFalse(leads("http source failed (HTTP 503)"))
        XCTAssertFalse(leads("request timed out"))
        XCTAssertFalse(leads("something odd happened"))
        XCTAssertFalse(leads("process exited with exit code 1"))
    }

    func testOnlyAWorkingWidgetShowsWhatItLastFailedWith() {
        var stats = WidgetRefreshStats()
        XCTAssertNil(AdvancedSettingsPage.recoveredFailure(nil, group: .working))
        stats.recordSuccess(durationMs: nil, at: Date(timeIntervalSince1970: 50))
        XCTAssertNil(AdvancedSettingsPage.recoveredFailure(stats, group: .working), "never failed")

        stats.recordFailure(error: "timed out", durationMs: nil, at: Date(timeIntervalSince1970: 100))
        stats.recordSuccess(durationMs: nil, at: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(AdvancedSettingsPage.recoveredFailure(stats, group: .working)?.error, "timed out")
        XCTAssertEqual(AdvancedSettingsPage.recoveredFailure(stats, group: .working)?.date, Date(timeIntervalSince1970: 100))
        for group in [Group.failing, .waitingForPermission, .notRunYet] {
            XCTAssertNil(AdvancedSettingsPage.recoveredFailure(stats, group: group))
        }
    }
}
