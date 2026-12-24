import XCTest
@testable import MenubucketCore

/// Going back to an older build must not cost the settings only the newer
/// one knows: the file is kept before the first save that would drop them.
final class UnrecognizedSettingsTests: XCTestCase {
    private var directory: URL!
    private var url: URL!

    /// What the kept copies hold, oldest first.
    private func copies() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix(url.lastPathComponent + ".unrecognized") }
            .sorted()
            .map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }
    }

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
        XCTAssertEqual(try copies(), [], "reading changes nothing")

        preferences.copySoundEnabled = true
        try preferences.save(to: url)
        XCTAssertEqual(try copies(), [original])
        XCTAssertFalse(try XCTUnwrap(text(url)).contains("fromTheFuture"))
    }

    func testAnUnknownValueOfAKnownKeyIsKeptToo() throws {
        let original = #"{"popupHeight": "gigantic"}"#
        try write(original)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    func testALaterSaveLeavesTheCopyAlone() throws {
        let original = #"{"fromTheFuture": 1}"#
        try write(original)
        let preferences = AppPreferences.load(from: url)
        try preferences.save(to: url)
        try preferences.save(to: url)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    func testAFileThisBuildReadsInFullIsNotCopied() throws {
        var preferences = AppPreferences()
        preferences.refreshMultiplier = 2
        preferences.skippedUpdateVersion = "0.7.49"
        try preferences.save(to: url)
        try AppPreferences.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [])
    }

    func testTheDockIsKeptAsWell() throws {
        let original = #"{"fromTheFuture": [1, 2]}"#
        try write(original)
        try DockConfiguration.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    /// Up and down again: the newer build saved its own values at their
    /// defaults in between, and that must not replace the copy that has them.
    func testASecondDowngradeKeepsTheFirstCopyToo() throws {
        let rich = #"{"fromTheFuture": {"a": 1}}"#
        let poor = #"{"fromTheFuture": {}}"#
        for original in [rich, poor, rich] {
            try write(original)
            try AppPreferences.load(from: url).save(to: url)
        }
        XCTAssertEqual(Set(try copies()), [rich, poor])
        XCTAssertEqual(try copies().count, 2, "the same contents are kept once")
    }

    /// A save that cannot keep the copy changes nothing, and the next one
    /// tries again.
    func testAFailedCopyIsTriedAgain() throws {
        let original = #"{"fromTheFuture": 1}"#
        try write(original)
        let preferences = AppPreferences.load(from: url)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try preferences.save(to: url))
        XCTAssertEqual(text(url), original)

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try preferences.save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    func testADroppedListItemIsKept() throws {
        let original = #"{"profiles": [{"id": "a", "name": "A", "symbol": "star", "items": []}, 7]}"#
        try write(original)
        try DockConfiguration.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    func testAnUnknownNestedKeyIsKept() throws {
        let original = #"{"profiles": [{"id": "a", "name": "A", "symbol": "star", "items": [], "glow": true}]}"#
        try write(original)
        try DockConfiguration.load(from: url).save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    /// A number JSON readers disagree on: what cannot be compared is kept.
    func testAFileThatCannotBeComparedIsKept() throws {
        let original = #"{"profiles": [1e400]}"#
        try write(original)
        let configuration = DockConfiguration.load(from: url)
        try XCTSkipUnless(text(url) == original, "this system's decoder refuses the whole file, which is then set aside")
        try configuration.save(to: url)
        XCTAssertEqual(try copies(), [original])
    }

    func testTheCopyIsReadableByTheUserAlone() throws {
        try write(#"{"fromTheFuture": 1}"#)
        try AppPreferences.load(from: url).save(to: url)
        let name = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: directory.path)
            .first { $0.contains(".unrecognized") })
        let attributes = try FileManager.default.attributesOfItem(
            atPath: directory.appendingPathComponent(name).path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    }
}
