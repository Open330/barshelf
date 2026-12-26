import XCTest
@testable import MenubucketCore

final class RefreshStatsTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("refresh-stats-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testRecordsSuccessFailureAndDurations() {
        let store = RefreshStatsStore(persistDebounce: 0)
        let first = Date(timeIntervalSince1970: 100)
        let second = Date(timeIntervalSince1970: 200)

        store.recordSuccess(widgetID: "w", durationMs: 20, at: first)
        store.recordFailure(widgetID: "w", error: "boom", durationMs: 40, at: second)

        let stats = store.stats(for: "w")
        XCTAssertEqual(stats?.successCount, 1)
        XCTAssertEqual(stats?.failureCount, 1)
        XCTAssertEqual(stats?.lastSuccessAt, first)
        XCTAssertEqual(stats?.lastRefreshAt, second)
        XCTAssertEqual(stats?.lastError, "boom")
        XCTAssertEqual(stats?.lastDurationMs, 40)
        XCTAssertEqual(stats?.averageDurationMs, 30)
        XCTAssertEqual(stats?.lastOutcomeWasSuccess, false)
    }

    func testSuccessClearsLastError() {
        let store = RefreshStatsStore(persistDebounce: 0)

        store.recordFailure(widgetID: "w", error: nil)
        store.recordSuccess(widgetID: "w")

        let stats = store.stats(for: "w")
        XCTAssertEqual(stats?.failureCount, 1)
        XCTAssertEqual(stats?.successCount, 1)
        XCTAssertNil(stats?.lastError)
        XCTAssertEqual(stats?.lastOutcomeWasSuccess, true)
    }

    func testARecoveredFailureIsKeptUntilTheNextOne() {
        var stats = WidgetRefreshStats()
        stats.recordFailure(error: "first", durationMs: nil, at: Date(timeIntervalSince1970: 100))
        XCTAssertNil(stats.recoveredError, "still failing: lastError says why")

        stats.recordSuccess(durationMs: nil, at: Date(timeIntervalSince1970: 200))
        stats.recordSuccess(durationMs: nil, at: Date(timeIntervalSince1970: 300))
        XCTAssertNil(stats.lastError)
        XCTAssertEqual(stats.recoveredError, "first")
        XCTAssertEqual(stats.recoveredErrorAt, Date(timeIntervalSince1970: 100), "when it failed, not when it recovered")

        stats.recordFailure(error: "second", durationMs: nil, at: Date(timeIntervalSince1970: 400))
        stats.recordSuccess(durationMs: nil, at: Date(timeIntervalSince1970: 500))
        XCTAssertEqual(stats.recoveredError, "second")
        XCTAssertEqual(stats.recoveredErrorAt, Date(timeIntervalSince1970: 400))
    }

    func testARecoveredFailureIsNotLeftOnDisk() throws {
        let fileURL = tempDir.appendingPathComponent("refresh-stats.json")
        try Data(#"{"w":{"successCount":3,"failureCount":1,"totalDurationMs":0,"durationSampleCount":0,"lastRefreshAt":"2026-12-22T08:33:43Z","lastError":"boom"}}"#.utf8)
            .write(to: fileURL)

        let store = RefreshStatsStore(fileURL: fileURL, persistDebounce: 0)
        XCTAssertEqual(store.stats(for: "w")?.successCount, 3)
        store.recordSuccess(widgetID: "w")

        // Failing when the app quit, working after: the reason still shows.
        XCTAssertEqual(store.stats(for: "w")?.recoveredError, "boom")
        XCTAssertNotNil(store.stats(for: "w")?.recoveredErrorAt)

        let written = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(written.contains("boom"), "an error can carry a command's output")
        let reloaded = RefreshStatsStore(fileURL: fileURL, persistDebounce: 0).stats(for: "w")
        XCTAssertEqual(reloaded?.successCount, 4)
        XCTAssertEqual(reloaded?.failureCount, 1)
        XCTAssertNil(reloaded?.recoveredError)
    }

    func testPersistsAndRetainsStats() {
        let fileURL = tempDir.appendingPathComponent("refresh-stats.json")
        let store = RefreshStatsStore(fileURL: fileURL, persistDebounce: 0)

        store.recordSuccess(widgetID: "keep", durationMs: 10)
        store.recordFailure(widgetID: "drop", error: "gone")
        store.retain(widgetIDs: ["keep"])

        let reloaded = RefreshStatsStore(fileURL: fileURL, persistDebounce: 0)
        XCTAssertNotNil(reloaded.stats(for: "keep"))
        XCTAssertNil(reloaded.stats(for: "drop"))
    }
}
