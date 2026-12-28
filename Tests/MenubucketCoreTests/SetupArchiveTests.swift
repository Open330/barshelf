import XCTest
@testable import MenubucketCore

final class SetupArchiveTests: XCTestCase {
    private var root: URL!
    private var old: URL!
    private var new: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("barshelf-setup-\(UUID().uuidString)")
        old = root.appendingPathComponent("old")
        new = root.appendingPathComponent("new")
        for directory in [old!, new!] {
            try fm.createDirectory(at: directory.appendingPathComponent("widgets"), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    // MARK: Helpers

    private func put(_ text: String, _ path: String, in support: URL) throws {
        let url = support.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func text(_ path: String, in support: URL) throws -> String {
        try String(contentsOf: support.appendingPathComponent(path), encoding: .utf8)
    }

    private func json(_ path: String, in support: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: support.appendingPathComponent(path))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func manifest(_ id: String) -> String {
        #"{"schemaVersion":1,"id":"\#(id)","name":"A","version":"1.0.0","entry":{"kind":"exec"},"permissions":{"exec":[{"command":"/bin/echo"}]}}"#
    }

    /// Exports `old` (home /Users/a) and imports into `new` (home /Users/b).
    @discardableResult
    private func transfer(change: (inout SetupArchive) -> Void = { _ in }) throws -> SetupArchive.Outcome? {
        var archive = try SetupArchive.capture(from: old, home: "/Users/a", appVersion: "1").archive
        change(&archive)
        let file = root.appendingPathComponent("My.barshelfsetup")
        try archive.write(to: file)
        try SetupArchive.read(from: file).stage(in: new, requestedBy: getpid())
        return SetupArchive.applyPending(in: new, home: "/Users/b", appVersion: "1")
    }

    private func backup(_ outcome: SetupArchive.Outcome?) throws -> URL {
        guard case .applied(let backup) = outcome else {
            XCTFail("not applied: \(String(describing: outcome))")
            throw CocoaError(.featureUnsupported)
        }
        return backup
    }

    // MARK: Moving

    func testASetupMovesToAnotherMac() throws {
        try put(manifest("dev.a"), "widgets/a/widget.json", in: old)
        try put("#!/bin/sh\necho 한글 😀\n", "widgets/a/bin/run.sh", in: old)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.appendingPathComponent("widgets/a/bin/run.sh").path)
        try put("TOKEN=1", "widgets/a/.env", in: old)
        try put(#"{"pinned":["dev.a"],"groupOrder":{"일상":0.1},"settings":{"dev.a":{"folder":"/Users/a/Work","home":"/Users/a","other":"/Users/ab","on":true,"n":3}}}"#, "prefs.json", in: old)
        try put(#"{"menuBarSymbol":"bolt"}"#, "app-prefs.json", in: old)
        try put("secret", "storage/pins.json", in: old)
        try put(manifest("dev.gone"), "widgets/gone/widget.json", in: new)
        try put(#"{"pinned":["dev.gone"]}"#, "prefs.json", in: new)

        let kept = try backup(transfer())

        XCTAssertEqual(try text("widgets/a/bin/run.sh", in: new), "#!/bin/sh\necho 한글 😀\n")
        XCTAssertTrue(fm.isExecutableFile(atPath: new.appendingPathComponent("widgets/a/bin/run.sh").path))
        XCTAssertFalse(fm.isExecutableFile(atPath: new.appendingPathComponent("widgets/a/widget.json").path))
        XCTAssertFalse(fm.fileExists(atPath: new.appendingPathComponent("widgets/a/.env").path))
        XCTAssertFalse(fm.fileExists(atPath: new.appendingPathComponent("widgets/gone").path))
        XCTAssertFalse(fm.fileExists(atPath: new.appendingPathComponent("storage").path))
        let prefs = try json("prefs.json", in: new)
        XCTAssertEqual(prefs["pinned"] as? [String], ["dev.a"])
        let settings = try XCTUnwrap((prefs["settings"] as? [String: [String: Any]])?["dev.a"])
        XCTAssertEqual(settings["folder"] as? String, "/Users/b/Work")
        XCTAssertEqual(settings["home"] as? String, "/Users/b")
        XCTAssertEqual(settings["other"] as? String, "/Users/ab", "another folder that only starts alike")
        XCTAssertEqual(settings["on"] as? Bool, true)
        XCTAssertEqual(settings["n"] as? Int, 3)
        XCTAssertEqual((prefs["groupOrder"] as? [String: Double])?["일상"], 0.1)
        XCTAssertEqual(AppPreferences.load(from: new.appendingPathComponent("app-prefs.json")).menuBarSymbol, "bolt")

        // What was there, both as it was and as a file to import.
        XCTAssertEqual(try text("widgets/gone/widget.json", in: kept), manifest("dev.gone"))
        XCTAssertEqual(try text("prefs.json", in: kept), #"{"pinned":["dev.gone"]}"#)
        XCTAssertEqual(try SetupArchive.read(from: kept.appendingPathComponent("BarShelf Setup.barshelfsetup")).widgetCount, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: new.path).filter { $0.hasPrefix(".setup") || $0.contains("pending") }, [])
        XCTAssertNil(SetupArchive.applyPending(in: new, home: "/Users/b", appVersion: "1"), "only once")
    }

    func testImportingTheBackupGoesBack() throws {
        try put(manifest("dev.a"), "widgets/a/widget.json", in: old)
        try put(manifest("dev.b"), "widgets/b/widget.json", in: new)
        try put(#"{"pinned":["dev.b"]}"#, "prefs.json", in: new)
        let kept = try backup(transfer())
        try SetupArchive.read(from: kept.appendingPathComponent("BarShelf Setup.barshelfsetup")).stage(in: new)
        _ = try backup(SetupArchive.applyPending(in: new, home: "/Users/b", appVersion: "1"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: new.appendingPathComponent("widgets").path), ["b"])
        XCTAssertEqual(try json("prefs.json", in: new)["pinned"] as? [String], ["dev.b"])
    }

    func testALinkedWidgetIsNamedNotCopied() throws {
        let elsewhere = root.appendingPathComponent("dev-checkout")
        try put(manifest("dev.l"), "widget.json", in: elsewhere)
        try fm.createSymbolicLink(at: old.appendingPathComponent("widgets/l"), withDestinationURL: elsewhere)
        let result = try SetupArchive.capture(from: old, home: "/Users/a", appVersion: "1")
        XCTAssertEqual(result.skipped, ["l"])
        XCTAssertEqual(result.archive.widgetCount, 0)
    }

    // MARK: What a file does not switch on

    func testTheMacItselfIsLeftAlone() throws {
        try put(#"{"launchAtLogin":true}"#, "app-prefs.json", in: old)
        try put(#"{"source":"remap()","enabled":true}"#, "automation.json", in: old)
        try put(#"{"mode":"replace","appleDockLayouts":true,"tileSize":40,"appleDockBackup":{"autohide":true},"profiles":[],"activeProfileID":""}"#, "dock.json", in: old)
        _ = try backup(transfer())
        XCTAssertEqual(try json("app-prefs.json", in: new)["launchAtLogin"] as? Bool, false)
        let automation = try json("automation.json", in: new)
        XCTAssertEqual(automation["enabled"] as? Bool, false)
        XCTAssertEqual(automation["source"] as? String, "remap()")
        let dock = try json("dock.json", in: new)
        XCTAssertEqual(dock["mode"] as? String, "alongside")
        XCTAssertEqual(dock["appleDockLayouts"] as? Bool, false)
        XCTAssertNil(dock["appleDockBackup"])
        XCTAssertEqual(dock["tileSize"] as? Double, 40)
    }

    func testAHiddenAppleDockCanStillComeBack() throws {
        try put(#"{"mode":"off","tileSize":40}"#, "dock.json", in: old)
        try put(#"{"mode":"replace","appleDockBackup":{"autohide":true}}"#, "dock.json", in: new)
        _ = try backup(transfer())
        let dock = try json("dock.json", in: new)
        XCTAssertEqual(dock["mode"] as? String, "replace")
        XCTAssertNotNil(dock["appleDockBackup"])
    }

    // MARK: Permission

    private func approve(_ id: String, in support: URL) throws {
        let manifest = try Manifest.decode(from: Data(manifest(id).utf8))
        PermissionStore(fileURL: support.appendingPathComponent("permissions.json")).approve(manifest)
    }

    private func isApproved(_ id: String) -> Bool {
        PermissionStore(fileURL: new.appendingPathComponent("permissions.json")).record(forWidget: id) != nil
    }

    func testOnlyUnchangedWidgetsKeepTheirPermission() throws {
        for (id, folder) in [("dev.same", "same"), ("dev.code", "code"), ("dev.set", "set")] {
            for support in [old!, new!] {
                try put(manifest(id), "widgets/\(folder)/widget.json", in: support)
                try put("echo 1", "widgets/\(folder)/run.sh", in: support)
            }
            try approve(id, in: new)
        }
        try put("echo other", "widgets/code/run.sh", in: old)
        try put(#"{"settings":{"dev.set--two":{"path":"/tmp"}}}"#, "prefs.json", in: old)
        try approve("dev.code", in: old)
        _ = try backup(transfer())
        XCTAssertTrue(isApproved("dev.same"))
        XCTAssertFalse(isApproved("dev.code"), "same permissions, other script")
        XCTAssertFalse(isApproved("dev.set"), "a duplicate's settings differ")
    }

    // MARK: Bad files

    func testPathsOutOfTheWidgetAreRefused() throws {
        try put(manifest("dev.a"), "widgets/a/widget.json", in: old)
        let archive = try SetupArchive.capture(from: old, home: "/Users/a", appVersion: "1").archive
        for path in ["../x", "/etc/x", "a/../../x", "", ".hidden", "a//b", "a/", "WIDGET.json"] {
            var bad = archive
            bad.widgets[0].files.append(.init(path: path, data: Data(), executable: false))
            XCTAssertThrowsError(try SetupArchive.decode(bad.encoded()), path)
        }
        for folder in ["..", "a/b", "", ".git", "A"] {
            var bad = archive
            bad.widgets.append(.init(folder: folder, files: []))
            XCTAssertThrowsError(try SetupArchive.decode(bad.encoded()), folder)
        }
        var bad = archive
        bad.settings["permissions.json"] = Data("{}".utf8)
        XCTAssertThrowsError(try SetupArchive.decode(bad.encoded()))
        bad = archive
        bad.settings["prefs.json"] = Data("[]".utf8)
        XCTAssertThrowsError(try SetupArchive.decode(bad.encoded()))
    }

    func testOtherAndNewerFilesAreRefused() {
        XCTAssertThrowsError(try SetupArchive.decode(Data("hello".utf8))) {
            XCTAssertEqual($0 as? SetupArchive.Failure, .notASetup)
        }
        XCTAssertThrowsError(try SetupArchive.decode(Data(#"{"format":2,"parts":[]}"#.utf8))) {
            XCTAssertEqual($0 as? SetupArchive.Failure, .newerFormat)
        }
    }

    func testAFailedSwapPutsEverythingBack() throws {
        try put(manifest("dev.a"), "widgets/a/widget.json", in: old)
        try put(#"{"pinned":["dev.a"]}"#, "prefs.json", in: old)
        try put(manifest("dev.b"), "widgets/b/widget.json", in: new)
        try put(#"{"pinned":["dev.b"]}"#, "prefs.json", in: new)
        try put(manifest("dev.a"), "widgets/a/widget.json", in: new)
        try put("mine", "widgets/a/extra.txt", in: new)
        try approve("dev.a", in: new)
        // The live file cannot be moved, after the widgets already were.
        let prefs = new.appendingPathComponent("prefs.json")
        try fm.setAttributes([.immutable: true], ofItemAtPath: prefs.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: prefs.path) }

        guard case .failed = try transfer() else { return XCTFail("moved an immutable file") }
        XCTAssertEqual(try text("widgets/b/widget.json", in: new), manifest("dev.b"))
        XCTAssertEqual(try text("widgets/a/extra.txt", in: new), "mine")
        XCTAssertEqual(try text("prefs.json", in: new), #"{"pinned":["dev.b"]}"#)
        XCTAssertTrue(isApproved("dev.a"))
    }

    func testNothingChangesWhileTheOldCopyStillRuns() throws {
        try put(manifest("dev.a"), "widgets/a/widget.json", in: old)
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate(); sleeper.waitUntilExit() }
        let archive = try SetupArchive.capture(from: old, home: "/Users/a", appVersion: "1").archive
        try archive.stage(in: new, requestedBy: sleeper.processIdentifier)
        guard case .failed = SetupArchive.applyPending(in: new, home: "/Users/b", appVersion: "1", timeout: 0.2)
        else { return XCTFail("did not wait") }
        XCTAssertFalse(fm.fileExists(atPath: new.appendingPathComponent("widgets/a").path))
        XCTAssertNil(SetupArchive.applyPending(in: new, home: "/Users/b", appVersion: "1"))
    }
}
