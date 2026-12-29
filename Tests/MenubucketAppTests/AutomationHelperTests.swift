import XCTest
@testable import BarShelfAutomation

/// The app/helper channel, with both ends in this process: a real request
/// file, status file and Darwin notifications under names of their own.
@MainActor
final class AutomationHelperTests: XCTestCase {
    private final class StubEngine: AutomationRunning {
        var report: ((String) -> Void)?
        var permissionLost: (() -> Void)?
        var runtimeFailed: ((String) -> Void)?
        var inputSourceStatusChanged: ((AutomationInputSource.Status) -> Void)?
        var startError: Error?
        private(set) var started = 0
        private(set) var stopped = 0
        func start() throws {
            if let startError { throw startError }
            started += 1
        }
        func stop() { stopped += 1 }
    }

    private var directory: URL!
    private var channel: AutomationHelperChannel!
    /// The lock a real helper holds for as long as it runs. The tests'
    /// "helper" is this process, so the test holds it.
    private var helperLock: Int32 = -1

    private func holdHelperLock() {
        helperLock = open(channel.lockURL.path, O_CREAT | O_RDWR, 0o600)
        XCTAssertEqual(flock(helperLock, LOCK_EX | LOCK_NB), 0)
    }

    private func releaseHelperLock() {
        if helperLock >= 0 { close(helperLock) }
        helperLock = -1
    }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        channel = AutomationHelperChannel(directory: directory, prefix: "dev.barshelf.test.\(UUID().uuidString)")
        holdHelperLock()
    }

    override func tearDownWithError() throws {
        releaseHelperLock()
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeServer(engine given: StubEngine? = nil, owner: Int32 = 4242)
        -> (AutomationHelperServer, AutomationController) {
        let engine: StubEngine
        if let given { engine = given } else { engine = StubEngine() }
        let controller = AutomationController(
            fileURL: directory.appendingPathComponent("automation.json"),
            makeEngine: { _ in engine }, isTrusted: { true }, hammerspoonRunning: { false })
        return (AutomationHelperServer(controller: controller, channel: channel, ownerPID: owner, build: "test"), controller)
    }

    private func readStatus() throws -> AutomationHelperStatus {
        try XCTUnwrap(channel.read(AutomationHelperStatus.self, from: channel.statusURL))
    }

    func testApplyStartsTheExtensionAndReportsItsShortcuts() throws {
        let engine = StubEngine()
        let (server, controller) = makeServer(engine: engine)
        server.start()
        XCTAssertFalse(try readStatus().isRunning)

        let request = AutomationHelperRequest(kind: .apply, appPID: 4242, source: AutomationScript.example)
        server.handle(request)

        let status = try readStatus()
        XCTAssertEqual(status.reply, .init(id: request.id, ok: true))
        XCTAssertTrue(status.isRunning)
        XCTAssertTrue(status.enabled)
        XCTAssertEqual(status.source, AutomationScript.example)
        XCTAssertEqual(status.bindings.count, try AutomationScript(source: AutomationScript.example).bindings.count)
        XCTAssertEqual(engine.started, 1)
        XCTAssertTrue(controller.isRunning)
    }

    func testAFailedApplyAnswersNoAndCarriesTheReason() throws {
        let engine = StubEngine()
        engine.startError = AutomationFailure("no tap")
        let (server, _) = makeServer(engine: engine)
        server.start()
        let request = AutomationHelperRequest(kind: .apply, appPID: 4242, source: AutomationScript.example)
        server.handle(request)
        let status = try readStatus()
        XCTAssertEqual(status.reply, .init(id: request.id, ok: false))
        XCTAssertFalse(status.isRunning)
        XCTAssertEqual(status.message, "no tap")
    }

    func testStopIsObeyedOnlyFromTheOwner() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine)
        var stopped = 0
        server.stopped = { stopped += 1 }
        server.start()
        server.handle(.init(kind: .apply, appPID: 4242, source: AutomationScript.example))

        // An app that is quitting after its successor (7777) took over.
        server.handle(.init(kind: .adopt, appPID: 7777))
        server.handle(.init(kind: .stop, appPID: 4242))
        XCTAssertEqual(stopped, 0)
        XCTAssertTrue(try readStatus().isRunning)

        server.handle(.init(kind: .stop, appPID: 7777))
        XCTAssertEqual(stopped, 1)
        XCTAssertFalse(try readStatus().isRunning)
        XCTAssertEqual(engine.stopped, 1)
    }

    func testAdoptionTellsTheProcessWhomToWatch() {
        let (server, _) = makeServer()
        var watched: [Int32] = []
        server.ownerChanged = { watched.append($0) }
        server.start()
        server.handle(.init(kind: .adopt, appPID: 4242))
        server.handle(.init(kind: .adopt, appPID: 9001))
        XCTAssertEqual(watched, [9001])
        XCTAssertEqual(server.ownerPID, 9001)
    }

    func testARequestLeftInTheFileFromBeforeIsIgnored() throws {
        let engine = StubEngine()
        let stale = AutomationHelperRequest(kind: .apply, appPID: 1, source: AutomationScript.example,
                                            sentAt: Date().addingTimeInterval(-3600))
        try channel.write(stale, to: channel.requestURL)
        let (server, _) = makeServer(engine: engine)
        server.start()
        XCTAssertEqual(engine.started, 0)
        XCTAssertEqual(server.ownerPID, 4242)
        XCTAssertNil(try readStatus().reply)
    }

    func testTheSameRequestIsHandledOnce() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine)
        server.start()
        try channel.write(AutomationHelperRequest(kind: .apply, appPID: 4242, source: AutomationScript.example),
                          to: channel.requestURL)
        server.handlePendingRequest()
        server.handlePendingRequest()
        XCTAssertEqual(engine.started, 1)
    }

    /// The client adopts a live helper of its build and applies through the
    /// real files and notifications.
    func testClientAdoptsALiveHelperAndAppliesThroughTheChannel() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine, owner: 1)
        server.start()

        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "test", appPID: 31337)
        var seen: [AutomationHelperStatus] = []
        client.onStatus = { seen.append($0) }

        XCTAssertTrue(client.ensureRunning())
        XCTAssertEqual(server.ownerPID, 31337, "the helper now answers to this app")

        let status = try XCTUnwrap(client.apply(source: AutomationScript.example))
        XCTAssertEqual(status.reply?.ok, true)
        XCTAssertTrue(status.isRunning)
        XCTAssertEqual(engine.started, 1)
        XCTAssertEqual(seen.last, status)
    }

    /// What the Automation page is bound to, when the extension runs in the
    /// helper: the app's controller mirrors it and stops it on Disable.
    func testAppControllerMirrorsTheHelperAndStopsItOnDisable() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine, owner: 1)
        var helperStopped = 0
        server.stopped = { helperStopped += 1 }
        server.start()

        var forced: [Int32] = []
        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "test", appPID: 31337,
                                            exitTimeout: 0.2, forceQuit: { forced.append($0) })
        let appDirectory = directory.appendingPathComponent("app", isDirectory: true)
        let app = AutomationController(
            fileURL: appDirectory.appendingPathComponent("automation.json"),
            makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { true }, hammerspoonRunning: { false })
        app.useHelper(client)

        XCTAssertTrue(app.apply(source: AutomationScript.example, enabled: true))
        XCTAssertTrue(app.isRunning)
        XCTAssertEqual(app.source, AutomationScript.example)
        XCTAssertEqual(app.activeBindings.count, try AutomationScript(source: AutomationScript.example).bindings.count)
        XCTAssertFalse(InAppHotkeys.shared.automation.isEmpty, "the dock's keys give way to the extension's")

        app.disable()
        XCTAssertEqual(helperStopped, 1)
        XCTAssertFalse(app.isRunning)
        XCTAssertFalse(app.isEnabledAtLaunch)
        XCTAssertTrue(InAppHotkeys.shared.automation.isEmpty)
        // In this test the "helper" is the test process, which does not
        // exit; the client then falls back to forcing it, through the hook.
        XCTAssertEqual(forced, [getpid()])
    }

    /// The helper comes up before macOS allows BarShelf and stays, not
    /// running anything. Allowing it must start the saved extension there.
    func testAllowingBarShelfStartsTheExtensionInAHelperThatIsWaiting() throws {
        let file = directory.appendingPathComponent("automation.json")
        try JSONEncoder().encode(AutomationController.Configuration(source: AutomationScript.example, enabled: true))
            .write(to: file)
        var trusted = false
        let engine = StubEngine()
        let server = AutomationHelperServer(
            controller: AutomationController(fileURL: file, makeEngine: { _ in engine },
                                             isTrusted: { trusted }, hammerspoonRunning: { false }),
            channel: channel, ownerPID: 1, build: "test")
        server.start()
        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "test", appPID: 31337)
        let app = AutomationController(
            fileURL: file, makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { trusted }, hammerspoonRunning: { false })
        app.useHelper(client)
        app.startAtLaunch()
        XCTAssertFalse(app.isRunning)
        XCTAssertEqual(engine.started, 0)

        app.presentAccessibilityHelper = { allowed in
            trusted = true
            allowed(true)
        }
        app.requestAccessibility()
        XCTAssertTrue(app.isRunning)
        XCTAssertEqual(engine.started, 1)
        XCTAssertNil(app.message)
    }

    /// Saving a script that cannot start, after the helper was gone: the new
    /// helper runs the script saved before, and must be left running.
    func testAScriptThatCannotStartLeavesTheOldOneRunning() throws {
        let file = directory.appendingPathComponent("automation.json")
        try JSONEncoder().encode(AutomationController.Configuration(source: AutomationScript.example, enabled: true))
            .write(to: file)
        let app = AutomationController(
            fileURL: file, makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { true }, hammerspoonRunning: { false })
        app.useHelper(AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                             channel: channel, build: "test", appPID: 31337))
        app.startAtLaunch()
        XCTAssertTrue(app.stoppedByItself, "no helper to run it")

        let old = StubEngine(), broken = StubEngine()
        broken.startError = AutomationFailure("the shortcut is taken")
        var engines = [old, broken]
        let server = AutomationHelperServer(
            controller: AutomationController(fileURL: file, makeEngine: { _ in engines.removeFirst() },
                                             isTrusted: { true }, hammerspoonRunning: { false }),
            channel: channel, ownerPID: 1, build: "test")
        server.start()
        XCTAssertFalse(app.saveScript(AutomationScript.example + "\n// edited"))
        XCTAssertTrue(app.isRunning)
        XCTAssertEqual(old.started, old.stopped + 1, "still running")
        XCTAssertEqual(app.source, AutomationScript.example)
        XCTAssertNotNil(app.message)
        app.disable()
    }

    /// The shipped app: the helper notices the loss, the app shows it. With
    /// the permission back the app must not go on repeating it, even when the
    /// helper's report comes in late.
    func testALossReportedByTheHelperIsTakenBackWhenThePermissionReturns() throws {
        let file = directory.appendingPathComponent("automation.json")
        try JSONEncoder().encode(AutomationController.Configuration(source: AutomationScript.example, enabled: true))
            .write(to: file)
        var trusted = true
        let engine = StubEngine()
        let server = AutomationHelperServer(
            controller: AutomationController(fileURL: file, makeEngine: { _ in engine },
                                             isTrusted: { trusted }, hammerspoonRunning: { false }),
            channel: channel, ownerPID: 1, build: "test")
        server.start()
        let app = AutomationController(
            fileURL: file, makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { trusted }, hammerspoonRunning: { false })
        app.useHelper(AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                             channel: channel, build: "test", appPID: 31337))
        app.startAtLaunch()
        XCTAssertTrue(app.isRunning)
        func loseIt() {
            engine.permissionLost?()
            let limit = Date().addingTimeInterval(5)
            while app.isRunning, Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertFalse(app.isRunning)
        }

        trusted = false
        loseIt()
        XCTAssertEqual(app.message, AutomationController.permissionLostMessage)
        trusted = true
        app.permissionMayHaveChanged()
        XCTAssertEqual(app.message, AutomationController.permissionBackMessage)
        XCTAssertFalse(app.isRunning, "turned off by the loss")
        XCTAssertTrue(app.stoppedByItself, "still off")
        XCTAssertTrue(app.apply(source: app.source, enabled: true))
        XCTAssertFalse(app.stoppedByItself)
        XCTAssertNil(app.message)

        // The report arrives when the permission is already back.
        loseIt()
        XCTAssertEqual(app.message, AutomationController.permissionBackMessage)
    }

    /// The helper keeps the last refusal ("add Safari") and would send it
    /// again with its next report, after the person has dealt with it.
    func testARefusalDealtWithIsNotRepeatedByTheHelper() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine, owner: 1)
        server.start()
        let app = AutomationController(
            fileURL: directory.appendingPathComponent("app/automation.json"),
            makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { true }, hammerspoonRunning: { false })
        app.useHelper(AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                             channel: channel, build: "test", appPID: 31337))
        XCTAssertTrue(app.apply(source: AutomationScript.example, enabled: true))
        func wait(_ done: () -> Bool) {
            let limit = Date().addingTimeInterval(5)
            while !done(), Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertTrue(done())
        }
        engine.report?("add Safari")
        wait { app.message == "add Safari" }

        // Another app instance cannot clear it.
        server.handle(.init(kind: .dismissMessage, appPID: 5))
        XCTAssertEqual(try readStatus().message, "add Safari")

        app.presentAccessibilityHelper = { $0(true) }
        app.requestAccessibility()
        XCTAssertNil(app.message)
        engine.inputSourceStatusChanged?(.changed)
        wait { app.inputSourceStatus == .changed }
        XCTAssertNil(app.message)
        XCTAssertTrue(app.isRunning)
        XCTAssertEqual(engine.started, 1)

        // An import clears the message in the app only.
        engine.report?("add Mail")
        wait { app.message == "add Mail" }
        let script = directory.appendingPathComponent("import.js")
        try AutomationScript.example.write(to: script, atomically: true, encoding: .utf8)
        XCTAssertNotNil(app.importFile(script))
        app.requestAccessibility()
        XCTAssertNil(try readStatus().message)
    }

    /// Turning the extension off waits for the helper. A permission that
    /// arrives meanwhile must not start it again.
    func testAPermissionGivenWhileTurningOffDoesNotStartTheExtension() throws {
        let file = directory.appendingPathComponent("automation.json")
        try JSONEncoder().encode(AutomationController.Configuration(source: AutomationScript.example, enabled: true))
            .write(to: file)
        var trusted = false
        let engine = StubEngine()
        let server = AutomationHelperServer(
            controller: AutomationController(fileURL: file, makeEngine: { _ in engine },
                                             isTrusted: { trusted }, hammerspoonRunning: { false }),
            channel: channel, ownerPID: 1, build: "test")
        server.start()
        let app = AutomationController(
            fileURL: file, makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { trusted }, hammerspoonRunning: { false })
        app.useHelper(AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                             channel: channel, build: "test", appPID: 31337,
                                             exitTimeout: 0.2, forceQuit: { _ in }))
        app.startAtLaunch()
        XCTAssertEqual(app.message, AutomationController.permissionNeededMessage)
        var seen = 0
        server.stopped = {
            seen += 1
            trusted = true
            app.permissionMayHaveChanged()
        }
        app.disable()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(seen, 1)
        XCTAssertEqual(engine.started, 0)
        XCTAssertFalse(app.isRunning)
        XCTAssertFalse(app.isEnabledAtLaunch)
        XCTAssertNil(app.message)
    }

    /// An update starts the new build before the old one quits. The old
    /// app has seen the helper's new owner in its status; quitting must not
    /// stop the helper on that owner's behalf.
    func testAnAppThatLostTheHelperToItsSuccessorDoesNotStopItOnQuit() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine, owner: 1)
        var helperStopped = 0
        server.stopped = { helperStopped += 1 }
        server.start()

        var forced: [Int32] = []
        func client(_ pid: Int32) -> AutomationHelperClient {
            AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"), channel: channel,
                                   build: "test", appPID: pid, exitTimeout: 0.2, forceQuit: { forced.append($0) })
        }
        let old = client(1001)
        XCTAssertTrue(old.ensureRunning())
        XCTAssertNotNil(old.apply(source: AutomationScript.example))

        let successor = client(2002)
        XCTAssertTrue(successor.ensureRunning())
        XCTAssertEqual(server.ownerPID, 2002)
        // The old app hears about the new owner like everyone else.
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(old.status?.ownerPID, 2002)

        old.stop()
        XCTAssertEqual(helperStopped, 0)
        XCTAssertTrue(forced.isEmpty)
        XCTAssertTrue(try readStatus().isRunning)

        successor.stop()
        XCTAssertEqual(helperStopped, 1)
    }

    /// A status file outlives its helper, and after a restart its pid can be
    /// anyone's. Without the helper's lock it is not a helper: not adopted,
    /// and above all not signalled.
    func testALeftoverStatusFileIsNotTakenForAHelper() throws {
        let (server, _) = makeServer(owner: 1)
        server.start()                       // writes a status naming this (live) process
        releaseHelperLock()                  // …but no helper is running
        XCTAssertFalse(channel.helperHoldsLock)
        XCTAssertNil(channel.liveStatus())

        var forced: [Int32] = []
        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "another build", appPID: 31337,
                                            exitTimeout: 0.2, forceQuit: { forced.append($0) })
        let started = Date()
        XCTAssertFalse(client.ensureRunning(), "/usr/bin/false is no helper")
        XCTAssertTrue(forced.isEmpty, "the pid in a leftover file must never be signalled")
        XCTAssertEqual(server.ownerPID, 1, "and it was not asked to adopt")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "a helper that exits at once is not waited for")
    }

    /// The app could not read automation.json; the helper has since written a
    /// good one. Turning the extension off must not treat that as damaged.
    func testAFileTheHelperWroteIsNotSetAsideAsDamaged() throws {
        let engine = StubEngine()
        let (server, _) = makeServer(engine: engine, owner: 1)
        server.start()
        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "test", appPID: 31337,
                                            exitTimeout: 0.2, forceQuit: { _ in })
        let appDirectory = directory.appendingPathComponent("app-damaged", isDirectory: true)
        try FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)
        let url = appDirectory.appendingPathComponent("automation.json")
        try Data("{".utf8).write(to: url)
        let app = AutomationController(
            fileURL: url,
            makeEngine: { _ in XCTFail("the app must not run the engine itself"); return StubEngine() },
            isTrusted: { true }, hammerspoonRunning: { false })
        app.useHelper(client)

        // The test server saves elsewhere; stand in for its save.
        try JSONEncoder().encode(AutomationController.Configuration(
            source: AutomationScript.example, enabled: true)).write(to: url)
        XCTAssertTrue(app.apply(source: AutomationScript.example, enabled: true))
        app.disable()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: appDirectory.path), ["automation.json"])
    }

    func testRetiringRemovesTheStatusFile() throws {
        let (server, _) = makeServer()
        server.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: channel.statusURL.path))
        server.retire()
        XCTAssertFalse(FileManager.default.fileExists(atPath: channel.statusURL.path))
    }

    func testOnlyTheAppsOwnExecutableCountsAsItsHelper() {
        let own = URL(fileURLWithPath: CommandLine.arguments[0])
        let mine = Bundle.main.executableURL ?? own
        XCTAssertTrue(AutomationHelperChannel.process(getpid(), runs: mine))
        XCTAssertFalse(AutomationHelperChannel.process(getpid(), runs: URL(fileURLWithPath: "/bin/ls")))
        XCTAssertFalse(AutomationHelperChannel.process(1, runs: mine), "launchd is not ours")
    }

    /// Another app instance's fresh request (an update runs two apps for a
    /// moment) survives this app starting a helper.
    func testStartingAHelperLeavesAnotherAppsRequestAlone() throws {
        releaseHelperLock()
        let theirs = AutomationHelperRequest(kind: .apply, appPID: 2002, source: AutomationScript.example)
        try channel.write(theirs, to: channel.requestURL)
        let client = AutomationHelperClient(executable: URL(fileURLWithPath: "/usr/bin/false"),
                                            channel: channel, build: "test", appPID: 1001, exitTimeout: 0.2)
        XCTAssertFalse(client.ensureRunning())
        XCTAssertEqual(channel.read(AutomationHelperRequest.self, from: channel.requestURL), theirs)
    }

    func testStatusRoundTripsTheInputSourceState() {
        for state in [AutomationInputSource.Status.idle, .checking, .changed, .needsAttention("F18 is off")] {
            let (name, message) = AutomationHelperStatus.encode(state)
            let status = AutomationHelperStatus(pid: 1, ownerPID: 2, build: "b", isRunning: true, enabled: true,
                source: "", message: nil, bindings: [], inputSource: name, inputSourceMessage: message, reply: nil)
            XCTAssertEqual(status.inputSourceStatus, state)
        }
    }
}
