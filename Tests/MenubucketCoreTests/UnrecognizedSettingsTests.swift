import XCTest
@testable import MenubucketCore

/// Going back to an older build must not cost the settings only the newer
/// one knows: the file is kept before the first save that would drop them.
final class UnrecognizedSettingsTests: XCTestCase {
    private var directory: URL!
    private var url: URL!
    private var copy: URL { JSONFile.unrecognizedCopy(of: url) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-unrecognized-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("app-prefs.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: url) }
    private func text(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    func testAnUnknownKeyIsKeptBeforeTheFirstSave() throws {
        let original = #"{"launchAtLogin": true, "fromTheFuture": {"a": 1}}"#
        try write(original)
        var preferences = AppPreferences.load(from: url)
        XCTAssertTrue(preferences.launchAtLogin)
        XCTAssertNil(text(copy), "reading changes nothing")

        preferences.copySoundEnabled = true
        try preferences.save(to: url)
        XCTAssertEqual(text(copy), original)
        XCTAssertFalse(try XCTUnwrap(text(url)).contains("fromTheFuture"))
    }

    func testAnUnknownValueOfAKnownKeyIsKeptToo() throws {
        let original = #"{"popupHeight": "gigantic"}"#
        try write(original)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertEqual(text(copy), original)
    }

    func testALaterSaveLeavesTheCopyAlone() throws {
        let original = #"{"fromTheFuture": 1}"#
        try write(original)
        let preferences = AppPreferences.load(from: url)
        try preferences.save(to: url)
        try preferences.save(to: url)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertEqual(text(copy), original)
    }

    func testAFileThisBuildReadsInFullIsNotCopied() throws {
        var preferences = AppPreferences()
        preferences.refreshMultiplier = 1.1
        preferences.skippedUpdateVersion = "0.7.49"
        try preferences.save(to: url)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertNil(text(copy))
    }

    func testTheDockIsKeptAsWell() throws {
        let original = #"{"fromTheFuture": [1, 2]}"#
        try write(original)
        try DockConfiguration.load(from: url).save(to: url)
        XCTAssertEqual(text(copy), original)
    }
}
