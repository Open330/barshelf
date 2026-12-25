import XCTest
@testable import MenubucketApp

@MainActor
final class UnrecognizedWidgetPrefsTests: XCTestCase {
    func testWidgetSettingsFromANewerBuildAreKeptBeforeTheFirstSave() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-unrecognized-prefs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("prefs.json")
        let original = Data(#"{"pinned": [], "settings": {}, "fromTheFuture": 1}"#.utf8)
        try original.write(to: url)

        let prefs = WidgetPrefs(fileURL: url)
        prefs.setDisabled("w", true)

        XCTAssertNotEqual(try Data(contentsOf: url), original, "saved")
        let copies = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("prefs.json.unrecognized") }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: directory.appendingPathComponent($0)) }, original)
    }
}
