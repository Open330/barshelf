import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// A script's timers go with its process, and a Focus Timer that was counting
/// must still ring after any widget was installed, updated or edited.
@MainActor
final class ScriptRescanReloadTests: XCTestCase {
    private struct Fixture {
        let runtime: WidgetRuntime
        let supervisor: RuntimeSupervisor
        let permissions: PermissionStore
        let id: String
        let directory: URL
        let work: URL
        var starts: URL { work.appendingPathComponent("starts") }
        let files: [URL]

        /// How many times the script's process was started.
        var startCount: Int {
            ((try? String(contentsOf: starts, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        @MainActor
        func waitForStarts(_ count: Int) async throws {
            let deadline = Date().addingTimeInterval(10)
            while startCount < count, Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

        /// Loads it, and waits until its timer (if it sets one) is accepted.
        @MainActor
        func start() async throws {
            try refresh()
            try await waitForStarts(1)
            let deadline = Date().addingTimeInterval(10)
            while !FileManager.default.fileExists(atPath: work.appendingPathComponent("ready").path), Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

        func editCode() throws {
            try Data("// edited \(UUID().uuidString)".utf8).write(to: directory.appendingPathComponent("index.ts"))
        }

        /// Long enough for a script that is started again by mistake.
        @MainActor
        func settle() async throws { try await Task.sleep(nanoseconds: 700_000_000) }

        @MainActor
        func refresh() throws {
            runtime.refresh(try XCTUnwrap(runtime.widgets.first { $0.id == id }), manual: true)
        }

        @MainActor
        func cleanUp() async {
            await supervisor.stopAll()
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func makeFixture(timer: Bool = true) throws -> Fixture {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("barshelf-quality-home-"),
              WidgetRuntime.applicationSupportDirectory.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        _ = NSApplication.shared
        let root = WidgetRuntime.applicationSupportDirectory
        let tag = UUID().uuidString.lowercased()
        let id = "dev.test.rescan.\(tag)"
        let directory = root.appendingPathComponent("widgets/rescan-\(tag)")
        let work = root.appendingPathComponent("rescan-work-\(tag)")
        for folder in [directory, work] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let manifest = Manifest(schemaVersion: 1, id: id, name: "Rescan",
                                entry: .init(kind: "script", runtime: "deno-ts@1", main: "index.ts"),
                                permissions: .init(storage: .init()))
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("widget.json"))
        try Data().write(to: directory.appendingPathComponent("index.ts"))
        let script = work.appendingPathComponent("resident.sh")
        let setTimer = timer
            ? #"printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"host.timer.after","params":{"id":"end","delayMs":600000}}'; IFS= read -r reply"#
            : ":"
        try """
        echo started >> starts
        IFS= read -r line
        \(setTimer)
        echo ready >> ready
        while IFS= read -r line; do :; done
        """.write(to: script, atomically: true, encoding: .utf8)

        let permissions = PermissionStore(fileURL: work.appendingPathComponent("permissions.json"))
        permissions.approve(manifest)
        let supervisor = RuntimeSupervisor(configuration: RuntimeSupervisorConfiguration(
            makeLaunchPlan: { _ in
                ScriptLaunchPlan(executable: URL(fileURLWithPath: "/bin/bash"),
                                 arguments: [script.path], currentDirectory: work)
            },
            storage: StorageService(directory: work.appendingPathComponent("storage")),
            secrets: InMemorySecretStore(),
            isApproved: { permissions.status(for: $0) == .approved }
        ), events: RuntimeSupervisorEvents())
        let runtime = WidgetRuntime(appPrefs: AppPrefs(fileURL: work.appendingPathComponent("app-prefs.json")),
                                    permissionStore: permissions, scriptSupervisor: supervisor)
        return Fixture(
            runtime: runtime, supervisor: supervisor, permissions: permissions, id: id,
            directory: directory, work: work,
            files: [directory, work, root.appendingPathComponent("cache/\(id).json")]
        )
    }

    // MARK: - Unchanged code: left alone

    func testARescanLeavesAScriptWithUnchangedCodeRunning() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        fixture.runtime.loadWidgets()
        // Data written into its own folder is not a change of code.
        try Data("{}".utf8).write(to: fixture.directory.appendingPathComponent("cache.json"))
        fixture.runtime.loadWidgets()
        try await fixture.settle()
        let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
        XCTAssertTrue(running, "its timers and what it holds in memory are gone")
        XCTAssertEqual(fixture.startCount, 1)
        await fixture.cleanUp()
    }

    // MARK: - Changed code: started again for its timers

    func testAScriptWithATimerIsStartedAgainWhenItsCodeChanged() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        try fixture.editCode()
        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(2)
        XCTAssertEqual(fixture.startCount, 2, "its timer is gone until it loads again")
        try await fixture.settle()
        let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
        XCTAssertTrue(running)
        await fixture.cleanUp()
    }

    /// Two files saved one after the other.
    func testTwoRescansInARowStillLeaveItRunning() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        for _ in 0..<2 {
            try fixture.editCode()
            fixture.runtime.loadWidgets()
        }
        try await fixture.waitForStarts(2)
        try await fixture.settle()
        let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
        XCTAssertTrue(running)
        await fixture.cleanUp()
    }

    func testATimerSurvivesAManifestThatWasBrokenForAMoment() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        let file = fixture.directory.appendingPathComponent("widget.json")
        let manifest = try Data(contentsOf: file)
        try Data("{ half".utf8).write(to: file)
        fixture.runtime.loadWidgets()
        try await fixture.settle()
        XCTAssertEqual(fixture.startCount, 1)
        try manifest.write(to: file)
        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(2)
        XCTAssertEqual(fixture.startCount, 2)
        await fixture.cleanUp()
    }

    /// Loading one that keeps no time would only act behind a closed shelf:
    /// Clipboard Shelf would read the clipboard.
    func testAScriptWithoutATimerIsNotStartedAgain() async throws {
        let fixture = try makeFixture(timer: false)
        try await fixture.start()
        try fixture.editCode()
        fixture.runtime.loadWidgets()
        try await fixture.settle()
        XCTAssertEqual(fixture.startCount, 1)
        await fixture.cleanUp()
    }

    /// With "pause while closed", a hidden timer may not run, so nothing is
    /// started for it until its card is seen.
    func testATimerThatMayNotRunWaitsForItsCard() async throws {
        let fixture = try makeFixture()
        fixture.runtime.appPrefs.update { $0.pauseWhenClosed = true }
        try await fixture.start()
        try fixture.editCode()
        fixture.runtime.loadWidgets()
        try await fixture.settle()
        XCTAssertEqual(fixture.startCount, 1)
        fixture.runtime.refreshMenuBarPopoverIfNeeded(
            try XCTUnwrap(fixture.runtime.widgets.first { $0.id == fixture.id }))
        try await fixture.waitForStarts(2)
        XCTAssertEqual(fixture.startCount, 2)
        await fixture.cleanUp()
    }

    /// Code saved half done, then corrected.
    func testALoadThatFailedIsTriedAgainAtTheNextRescan() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        try fixture.editCode()
        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(2)
        await fixture.supervisor.stopAll() // as if it had set no timer
        fixture.runtime.scriptLoadDidComplete(widgetID: fixture.id, rendered: false, error: "SyntaxError")
        try fixture.editCode()
        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(3)
        XCTAssertEqual(fixture.startCount, 3)
        await fixture.cleanUp()
    }

    func testTheFingerprintFollowsCodeAndNotData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fingerprint-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".lib"), withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        func fingerprint() -> String? { WidgetRuntime.scriptCodeFingerprint(in: folder, main: "main.txt") }
        try write("main.txt", "a")
        var last = try XCTUnwrap(fingerprint())
        for file in ["main.txt", ".lib/x.ts", "y.cjs", "z.wasm"] {
            try write(file, "longer \(file)")
            let next = try XCTUnwrap(fingerprint())
            XCTAssertNotEqual(next, last, file)
            last = next
        }
        for file in ["cache.json", "notes.txt"] {
            try write(file, "data")
            XCTAssertEqual(fingerprint(), last, file)
        }
    }

    /// ⌘Z after turning a widget off starts it again, and ⇧⌘Z stops it: the
    /// Shelf used to change while the script behind it did not.
    func testUndoAndRedoStartAndStopTheScript() async throws {
        let fixture = try makeFixture()
        try await fixture.start()
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        fixture.runtime.changeLayout("Turn Off", undoManager: undo) {
            fixture.runtime.setWidgetDisabled(fixture.id, true)
        }
        undo.endUndoGrouping()
        func waitUntilStopped() async throws {
            let deadline = Date().addingTimeInterval(10)
            while await fixture.supervisor.isRunning(widgetId: fixture.id), Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
            XCTAssertFalse(running)
        }
        try await waitUntilStopped()
        try await fixture.settle()

        undo.undo()
        XCTAssertFalse(fixture.runtime.prefs.isDisabled(fixture.id))
        try await fixture.waitForStarts(2)
        XCTAssertEqual(fixture.startCount, 2)

        undo.redo()
        XCTAssertTrue(fixture.runtime.prefs.isDisabled(fixture.id))
        try await waitUntilStopped()
        fixture.runtime.prefs.setDisabled(fixture.id, false)
        await fixture.cleanUp()
    }

    func testARescanStartsNoScriptThatWasNotRunning() async throws {
        let fixture = try makeFixture()
        fixture.runtime.loadWidgets()
        try await fixture.settle()
        XCTAssertEqual(fixture.startCount, 0)
        await fixture.cleanUp()
    }

    func testARescanDoesNotRestartAScriptThatWasTurnedOffOrLostItsPermission() async throws {
        for turnOff in [true, false] {
            let fixture = try makeFixture()
            try await fixture.start()
            if turnOff { fixture.runtime.setWidgetDisabled(fixture.id, true) }
            else { fixture.runtime.revokePermissions(widgetID: fixture.id) }
            try fixture.editCode()
            fixture.runtime.loadWidgets()
            try await fixture.settle()
            XCTAssertEqual(fixture.startCount, 1, turnOff ? "turned off" : "revoked")
            if turnOff { fixture.runtime.prefs.setDisabled(fixture.id, false) }
            await fixture.cleanUp()
        }
    }
}
