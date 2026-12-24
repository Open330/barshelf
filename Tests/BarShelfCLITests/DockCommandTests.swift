import XCTest
@testable import BarShelfKit
import MenubucketCore

/// `barshelf dock` (R15).
final class DockCommandTests: XCTestCase {
    private final class FakeDefaults: AppleDockDefaults {
        var values: [String: Any] = [:]
        var failWrites = false
        func value(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func synchronize() {}
        func synchronizeChanges() throws {
            if failWrites { throw AppleDockError.preferenceWriteFailed }
        }
    }

    private var fileURL: URL!

    override func setUpWithError() throws {
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("dock-cli-\(UUID().uuidString).json")
        try DockConfiguration(profiles: [
            DockProfile(id: "w", name: "Work"),
            DockProfile(id: "p", name: "Personal"),
        ]).save(to: fileURL)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    func testListMarksTheActiveProfile() {
        let text = DockCommand.list(DockConfiguration.load(from: fileURL))
        XCTAssertTrue(text.hasPrefix("* 1. Work"))
        XCTAssertTrue(text.contains("  2. Personal"))
    }

    func testUseSendsTheProfileIDToTheApp() {
        var opened: [URL] = []
        let status = DockCommand.run(
            arguments: ["use", "personal"], configurationURL: fileURL,
            openURL: { opened.append($0); return true }
        )
        XCTAssertEqual(status, 0)
        XCTAssertEqual(opened, [URL(string: "barshelf://dock?profile=p")!])
    }

    func testUseRejectsAnUnknownProfileWithoutCallingTheApp() {
        var opened = false
        let status = DockCommand.run(
            arguments: ["use", "Gaming"], configurationURL: fileURL,
            openURL: { _ in opened = true; return true }
        )
        XCTAssertEqual(status, 1)
        XCTAssertFalse(opened)
    }

    func testRestoreAppleDockUsesTheBackupAndLeavesReplaceMode() throws {
        var config = DockConfiguration.load(from: fileURL)
        config.mode = .replace
        config.appleDockBackup = AppleDockVisibility(autohide: false, autohideDelay: 0.2)
        try config.save(to: fileURL)
        let defaults = FakeDefaults()
        defaults.values[AppleDock.autohideKey] = true
        defaults.values[AppleDock.autohideDelayKey] = AppleDock.hiddenDelay

        let status = DockCommand.run(
            arguments: ["restore-apple-dock"], configurationURL: fileURL,
            appleDock: { AppleDock(defaults: defaults) {} },
            appIsRunning: { false }
        )
        XCTAssertEqual(status, 0)
        XCTAssertEqual(defaults.values[AppleDock.autohideKey] as? Bool, false)
        XCTAssertEqual(defaults.values[AppleDock.autohideDelayKey] as? Double, 0.2)
        let saved = DockConfiguration.load(from: fileURL)
        XCTAssertNil(saved.appleDockBackup)
        XCTAssertEqual(saved.mode, .alongside)
    }

    /// The command saves dock.json too, so what only a newer build knows is
    /// kept beside it here as in the app.
    func testRestoreKeepsWhatThisBuildDoesNotKnow() throws {
        let original = Data(#"""
        {"mode": "replace", "appleDockBackup": {"autohide": false, "autohideDelay": 0.2}, "fromTheFuture": 1}
        """#.utf8)
        try original.write(to: fileURL)
        let defaults = FakeDefaults()
        XCTAssertEqual(DockCommand.run(
            arguments: ["restore-apple-dock"], configurationURL: fileURL,
            appleDock: { AppleDock(defaults: defaults) {} }, appIsRunning: { false }
        ), 0)
        let directory = fileURL.deletingLastPathComponent()
        let copies = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix(fileURL.lastPathComponent + ".unrecognized") }
        defer { copies.forEach { try? FileManager.default.removeItem(at: directory.appendingPathComponent($0)) } }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: directory.appendingPathComponent($0)) }, original)
    }

    func testFailedRestoreOrConfigurationSaveRetainsTheRecoveryRecord() throws {
        for failPreferences in [false, true] {
            var config = DockConfiguration.load(from: fileURL)
            config.mode = .replace
            config.appleDockBackup = AppleDockVisibility(autohide: false, autohideDelay: 0.2)
            try config.save(to: fileURL)
            let original = try Data(contentsOf: fileURL)
            let defaults = FakeDefaults()
            defaults.failWrites = failPreferences
            let status = DockCommand.run(arguments: ["restore-apple-dock"], configurationURL: fileURL,
                appleDock: { AppleDock(defaults: defaults) {} }, appIsRunning: { false },
                saveConfiguration: { _, _ in throw CocoaError(.fileWriteUnknown) })
            XCTAssertEqual(status, 1)
            XCTAssertEqual(try Data(contentsOf: fileURL), original)
            XCTAssertEqual(DockConfiguration.load(from: fileURL).appleDockBackup, config.appleDockBackup)
        }
    }

    /// With BarShelf running the app is asked, and the file is left alone.
    func testRestoreAsksARunningApp() throws {
        var config = DockConfiguration.load(from: fileURL)
        config.mode = .replace
        try config.save(to: fileURL)
        var opened: [URL] = []
        let status = DockCommand.run(
            arguments: ["restore-apple-dock"], configurationURL: fileURL,
            openURL: { opened.append($0); return true },
            appleDock: { XCTFail("the app does this"); return AppleDock(defaults: FakeDefaults()) {} },
            appIsRunning: { true }
        )
        XCTAssertEqual(status, 0)
        XCTAssertEqual(opened, [URL(string: "barshelf://dock?restore-apple-dock")!])
        XCTAssertEqual(DockConfiguration.load(from: fileURL).mode, .replace)
    }

    /// Damages dock.json, runs the command, and checks the file is still
    /// there as it was: setting it aside is the app's to do, with a warning.
    private func runWithDamagedFile(_ arguments: [String], defaults: FakeDefaults = FakeDefaults()) throws -> Int32 {
        let damaged = Data("{\"mode\": \"replace\", ".utf8)
        try damaged.write(to: fileURL)
        let status = DockCommand.run(
            arguments: arguments, configurationURL: fileURL,
            openURL: { _ in XCTFail("nothing to ask the app"); return true },
            appleDock: { AppleDock(defaults: defaults) {} },
            appIsRunning: { false }
        )
        XCTAssertEqual(try? Data(contentsOf: fileURL), damaged)
        let siblings = try FileManager.default.contentsOfDirectory(
            atPath: fileURL.deletingLastPathComponent().path
        )
        XCTAssertEqual(siblings.filter { $0.hasPrefix(fileURL.lastPathComponent) }, [fileURL.lastPathComponent])
        return status
    }

    func testListFailsOnADamagedFileAndLeavesIt() throws {
        XCTAssertEqual(try runWithDamagedFile(["list"]), 1)
    }

    func testUseFailsOnADamagedFileAndLeavesIt() throws {
        // "Default" would match the profile a fresh configuration has.
        XCTAssertEqual(try runWithDamagedFile(["use", "Default"]), 1)
    }

    /// Without a readable backup the Dock still comes back.
    func testRestoreShowsTheDockDespiteADamagedFile() throws {
        let defaults = FakeDefaults()
        defaults.values[AppleDock.autohideKey] = true
        defaults.values[AppleDock.autohideDelayKey] = AppleDock.hiddenDelay
        XCTAssertEqual(try runWithDamagedFile(["restore-apple-dock"], defaults: defaults), 0)
        XCTAssertNil(defaults.values[AppleDock.autohideDelayKey])
    }

    /// No dock.json is a Dock never set up, not an error.
    func testListWithoutAFileShowsTheDefaultProfile() throws {
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertEqual(DockCommand.run(arguments: ["list"], configurationURL: fileURL), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testUnknownSubcommandFails() {
        XCTAssertEqual(DockCommand.run(arguments: ["fly"], configurationURL: fileURL), 1)
        XCTAssertEqual(DockCommand.run(arguments: [], configurationURL: fileURL), 1)
    }

    /// The keyboard helper is the app's executable with arguments and can
    /// outlive a crashed app; `restore-apple-dock` must not take it for the
    /// app.
    func testTheAppSelectorDoesNotMatchTheKeyboardHelper() throws {
        let pattern = try XCTUnwrap(DockCommand.appProcessArguments.last)
        let regex = try NSRegularExpression(pattern: pattern)
        func matches(_ commandLine: String) -> Bool {
            regex.firstMatch(in: commandLine, range: NSRange(commandLine.startIndex..., in: commandLine)) != nil
        }
        XCTAssertTrue(matches("/Applications/BarShelf.app/Contents/MacOS/barshelf-app"))
        XCTAssertFalse(matches("/Applications/BarShelf.app/Contents/MacOS/barshelf-app automation-helper --app-pid 4242"))
        XCTAssertTrue(DockCommand.appProcessArguments.contains("-f"))
    }
}
