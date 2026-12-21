import XCTest
import MenubucketCore
@testable import MenubucketApp

/// A cached render keeps the language it was drawn in; after the app's
/// language changes (a relaunch), it is still drawn but counts as never
/// refreshed, so the first refresh redraws it ("App" → "앱").
@MainActor
final class SnapshotCacheLanguageTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-language-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)

    private func snapshot(_ id: String, _ text: String) -> WidgetSnapshot {
        WidgetSnapshot(widgetID: id, viewTree: UINode(type: "text", text: text), updatedAt: updatedAt, statusLabel: text)
    }

    func testTheCacheRecordsTheLanguageItWasWrittenIn() throws {
        let cache = SnapshotDiskCache(directory: directory, language: "en")
        cache.writeNow(snapshot("dev.test.quick", "App"))
        cache.waitForWrites()

        let data = try Data(contentsOf: XCTUnwrap(cache.fileURL(for: "dev.test.quick")))
        XCTAssertEqual(try WidgetSnapshot.deserialize(data).language, "en")
        // Throttled and flushed writes are stamped too.
        cache.writeThrottled(snapshot("dev.test.held", "Folder"))
        cache.flush()
        let held = try Data(contentsOf: XCTUnwrap(cache.fileURL(for: "dev.test.held")))
        XCTAssertEqual(try WidgetSnapshot.deserialize(held).language, "en")
    }

    func testTheSameLanguageKeepsTheCacheFresh() {
        let cache = SnapshotDiskCache(directory: directory, language: "ko")
        cache.writeNow(snapshot("dev.test.quick", "앱"))
        cache.waitForWrites()

        let loaded = SnapshotDiskCache(directory: directory, language: "ko").load(widgetID: "dev.test.quick")
        XCTAssertEqual(loaded?.updatedAt, updatedAt)
        XCTAssertFalse(loaded?.isStale(after: 86_400, now: updatedAt.addingTimeInterval(60)) ?? true)
    }

    func testAnotherLanguageIsDrawnButStale() {
        let english = SnapshotDiskCache(directory: directory, language: "en")
        english.writeNow(snapshot("dev.test.quick", "App"))
        english.waitForWrites()

        let loaded = SnapshotDiskCache(directory: directory, language: "ko").load(widgetID: "dev.test.quick")
        // Still drawn (no blank card) …
        XCTAssertEqual(loaded?.viewTree, UINode(type: "text", text: "App"))
        XCTAssertEqual(loaded?.statusLabel, "App")
        // … but stale whatever its window, so the first trigger redraws it.
        XCTAssertNil(loaded?.updatedAt)
        XCTAssertTrue(loaded?.isStale(after: 86_400, now: updatedAt.addingTimeInterval(60)) ?? false)
        XCTAssertTrue(WidgetRuntime.needsMenuBarPopoverRefresh(snapshot: loaded!, staleAfterSec: 86_400, now: updatedAt))
    }

    func testACacheWrittenBeforeLanguagesWereRecordedKeepsItsTime() throws {
        // A 0.7.48 cache file: no "language" key. It counts as the current
        // language, so the first launch after the update does not dim every
        // menu bar item until each refreshes.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = try snapshot("dev.test.old", "Website").serialized()
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("\"language\""))
        let cache = SnapshotDiskCache(directory: directory, language: "en")
        try old.write(to: XCTUnwrap(cache.fileURL(for: "dev.test.old")))

        let loaded = cache.load(widgetID: "dev.test.old")
        XCTAssertEqual(loaded?.viewTree, UINode(type: "text", text: "Website"))
        XCTAssertNotNil(loaded?.updatedAt)
        XCTAssertNil(loaded?.language)
    }
}
