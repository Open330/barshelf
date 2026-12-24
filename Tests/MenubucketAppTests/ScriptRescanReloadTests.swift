import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// A rescan stops every script process, and a script's timers go with it. A
/// Focus Timer that was counting must be started again, or it never rings.
@MainActor
final class ScriptRescanReloadTests: XCTestCase {
    private struct Fixture {
        let runtime: WidgetRuntime
        let supervisor: RuntimeSupervisor
        let permissions: PermissionStore
        let id: String
        let starts: URL
        let files: [URL]

        /// How many times the script's process was started.
        var startCount: Int {
            ((try? String(contentsOf: starts, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        @MainActor
        func waitForStarts(_ count: Int) async throws {
            let deadline = Date().addingTimeInterval(5)
            while startCount < count, Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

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

    private func makeFixture() throws -> Fixture {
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
        try """
        echo started >> starts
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
            starts: work.appendingPathComponent("starts"),
            files: [directory, work, root.appendingPathComponent("cache/\(id).json")]
        )
    }

    func testARunningScriptIsStartedAgainAfterARescan() async throws {
        let fixture = try makeFixture()
        try fixture.refresh()
        try await fixture.waitForStarts(1)
        XCTAssertEqual(fixture.startCount, 1)

        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(2)
        XCTAssertEqual(fixture.startCount, 2, "its timers are gone until it loads again")
        let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
        XCTAssertTrue(running)
        await fixture.cleanUp()
    }

    /// The second rescan cancels the load the first one queued.
    func testTwoRescansInARowStillLeaveItRunning() async throws {
        let fixture = try makeFixture()
        try fixture.refresh()
        try await fixture.waitForStarts(1)

        fixture.runtime.loadWidgets()
        fixture.runtime.loadWidgets()
        try await fixture.waitForStarts(2)
        let running = await fixture.supervisor.isRunning(widgetId: fixture.id)
        XCTAssertTrue(running)
        await fixture.cleanUp()
    }

    func testARescanStartsNoScriptThatWasNotRunning() async throws {
        let fixture = try makeFixture()
        fixture.runtime.loadWidgets()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(fixture.startCount, 0)
        await fixture.cleanUp()
    }

    func testARescanDoesNotRestartAScriptThatWasTurnedOffOrLostItsPermission() async throws {
        for turnOff in [true, false] {
            let fixture = try makeFixture()
            try fixture.refresh()
            try await fixture.waitForStarts(1)

            if turnOff { fixture.runtime.setWidgetDisabled(fixture.id, true) }
            else { fixture.runtime.revokePermissions(widgetID: fixture.id) }
            fixture.runtime.loadWidgets()
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertEqual(fixture.startCount, 1, turnOff ? "turned off" : "revoked")
            if turnOff { fixture.runtime.prefs.setDisabled(fixture.id, false) }
            await fixture.cleanUp()
        }
    }

    func testARescanDoesNotRestartAScriptStoppedForCrashing() async throws {
        let fixture = try makeFixture()
        try fixture.refresh()
        try await fixture.waitForStarts(1)
        await Task.yield()
        fixture.runtime.scriptStateDidChange(widgetID: fixture.id, state: .disabled(reason: "crashed 3 times"))

        fixture.runtime.loadWidgets()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(fixture.startCount, 1, "only Restart Widget starts it again")
        await fixture.cleanUp()
    }
}
