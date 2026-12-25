import XCTest
@testable import MenubucketCore

/// A script that stops answering, or stops reading, fails on its own: its
/// load ends with an error and every other widget goes on.
@MainActor
final class ScriptRuntimeLimitsTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-script-limits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var completions: [(generation: String, error: String?)] = []
        private var states: [ScriptWidgetState] = []

        func complete(_ generation: String, _ error: String?) {
            lock.withLock { completions.append((generation, error)) }
        }
        func change(_ state: ScriptWidgetState) { lock.withLock { states.append(state) } }

        func completion(_ generation: String) -> (generation: String, error: String?)? {
            lock.withLock { completions.first { $0.generation == generation } }
        }
        var wasDisabled: Bool {
            lock.withLock { states.contains { if case .disabled = $0 { return true } else { return false } } }
        }
    }

    private func descriptor(_ name: String) throws -> ScriptWidgetDescriptor {
        let manifest = try Manifest.decode(from: Data("""
        {"schemaVersion": 1, "id": "test.\(name)", "name": "\(name)",
         "entry": {"kind": "script", "runtime": "deno-ts@1", "main": "index.ts"},
         "permissions": {"exec": [{"command": "/bin/sleep"}]}}
        """.utf8))
        return ScriptWidgetDescriptor(manifest: manifest, directory: tempDir)
    }

    /// Each widget runs the bash script registered under its name.
    private func makeSupervisor(
        _ scripts: [String: String], events: Events = Events(),
        configure: (inout RuntimeSupervisorConfiguration) -> Void = { _ in }
    ) -> RuntimeSupervisor {
        let directory = tempDir!
        var configuration = RuntimeSupervisorConfiguration(
            makeLaunchPlan: { widget in
                let script = scripts[widget.manifest.name] ?? "exit 1"
                return ScriptLaunchPlan(executable: URL(fileURLWithPath: "/bin/bash"),
                                        arguments: ["-c", script], currentDirectory: directory)
            },
            storage: StorageService(directory: directory.appendingPathComponent("storage")),
            secrets: InMemorySecretStore()
        )
        configure(&configuration)
        return RuntimeSupervisor(configuration: configuration, events: RuntimeSupervisorEvents(
            onLoadComplete: { _, generation, error in events.complete(generation, error) },
            onStateChange: { _, state in events.change(state) }
        ))
    }

    private func lines(_ name: String) -> [String] {
        ((try? String(contentsOf: tempDir.appendingPathComponent(name), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private func wait(_ seconds: TimeInterval = 15, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
    }

    /// Answers one load, given its line in `$line`.
    private static let answerLoad = #"""
    answer() {
      generation="${line#*\"loadGeneration\":\"}"; generation="${generation%%\"*}"
      printf '{"jsonrpc":"2.0","id":99,"method":"host.load.complete","params":{"generation":"%s"}}\n' "$generation"
    }
    """#

    // MARK: - A script that never answers its load

    func testALoadThatIsNeverAnsweredFailsAndTheNextOneStartsAfresh() async throws {
        let events = Events()
        // Stuck the first time it is started, fine from then on.
        let supervisor = makeSupervisor(["stuck": Self.answerLoad + """

        echo started >> starts
        ok=; [ "$(wc -l < starts)" -gt 1 ] && ok=yes
        while IFS= read -r line; do [ -n "$ok" ] && answer; done
        """], events: events) { $0.loadTimeoutSec = 2; $0.startupTimeoutSec = 2 }
        let widget = try descriptor("stuck")

        try await supervisor.load(widget, reason: "open", loadGeneration: "first")
        try await wait { events.completion("first") != nil }
        XCTAssertNotNil(events.completion("first")?.error, "the card would show its spinner for good")
        let running = await supervisor.isRunning(widgetId: widget.id)
        XCTAssertFalse(running)

        try await supervisor.load(widget, reason: "open", loadGeneration: "second")
        try await wait { events.completion("second") != nil }
        XCTAssertNotNil(events.completion("second"))
        XCTAssertNil(events.completion("second")?.error)
        await supervisor.stopAll()
    }

    /// A slow spell is not a crash: the widget is never turned off for it.
    func testStuckLoadsDoNotTurnTheWidgetOff() async throws {
        let events = Events()
        let supervisor = makeSupervisor(
            ["stuck": "while IFS= read -r line; do :; done"], events: events
        ) { $0.loadTimeoutSec = 0.2; $0.startupTimeoutSec = 0.2 }
        let widget = try descriptor("stuck")
        for index in 0..<4 {
            try await supervisor.load(widget, reason: "open", loadGeneration: "load-\(index)")
            try await wait { events.completion("load-\(index)") != nil }
            XCTAssertNotNil(events.completion("load-\(index)")?.error)
        }
        XCTAssertFalse(events.wasDisabled)
        await supervisor.stopAll()
    }

    /// Time the host spends on the script's own request is not silence.
    func testALoadWaitingForACommandLongerThanTheLimitIsNotStuck() async throws {
        let events = Events()
        let supervisor = makeSupervisor(["slow": Self.answerLoad + #"""

        IFS= read -r line
        printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"host.exec.run","params":{"command":"/bin/sleep","args":["3"]}}'
        IFS= read -r reply
        answer
        while IFS= read -r line; do :; done
        """#], events: events) { $0.loadTimeoutSec = 2; $0.startupTimeoutSec = 2 }
        try await supervisor.load(try descriptor("slow"), reason: "open", loadGeneration: "slow")
        try await wait { events.completion("slow") != nil }
        XCTAssertNotNil(events.completion("slow"))
        XCTAssertNil(events.completion("slow")?.error)
        await supervisor.stopAll()
    }

    /// The end of a Focus Timer still rings when a load got stuck meanwhile.
    func testTimersOutliveAStuckLoad() async throws {
        let events = Events()
        let supervisor = makeSupervisor(["timer": #"""
        echo started >> starts
        while IFS= read -r line; do
          case "$line" in
            *widget.timer*) echo fired >> fired ;;
            *widget.load*) printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"host.timer.after","params":{"id":"end","delayMs":4000}}' ;;
          esac
        done
        """#], events: events) { $0.loadTimeoutSec = 2; $0.startupTimeoutSec = 2 }
        try await supervisor.load(try descriptor("timer"), reason: "open", loadGeneration: "stuck")
        try await wait { !lines("fired").isEmpty }
        XCTAssertNotNil(events.completion("stuck")?.error)
        XCTAssertEqual(lines("fired"), ["fired"])
        XCTAssertEqual(lines("starts").count, 2, "the timer starts the script again")
        await supervisor.stopAll()
    }

    /// Until its first word a process may still be starting up.
    func testANewProcessGetsLongerForItsFirstWord() async throws {
        let events = Events()
        let supervisor = makeSupervisor(["late": Self.answerLoad + """

        IFS= read -r line; sleep 1.5; answer
        while IFS= read -r line; do :; done
        """], events: events) { $0.loadTimeoutSec = 0.3; $0.startupTimeoutSec = 15 }
        try await supervisor.load(try descriptor("late"), reason: "open", loadGeneration: "first")
        try await wait { events.completion("first") != nil }
        XCTAssertNotNil(events.completion("first"))
        XCTAssertNil(events.completion("first")?.error)

        try await supervisor.load(try descriptor("late"), reason: "open", loadGeneration: "second")
        try await wait(8) { events.completion("second") != nil }
        XCTAssertNotNil(events.completion("second")?.error, "it has spoken, so the usual limit counts")
        await supervisor.stopAll()
    }

    // MARK: - A script that does not read its stdin

    func testAMessageLargerThanTheLimitLeavesRoomForSmallOnes() throws {
        let pipe = RuntimeSupervisor.makeStdinPipe()
        let input = ScriptInput(handle: pipe.fileHandleForWriting, limit: 100_000)
        defer { input.close() }
        try input.write(Data(repeating: 1, count: 400_000))
        XCTAssertNoThrow(try input.write(Data(repeating: 2, count: 1_000)))
        XCTAssertThrowsError(try input.write(Data(repeating: 3, count: 400_000)))
    }

    /// More than a pipe holds (64 KB).
    private let bigPayload = JSONValue.string(String(repeating: "x", count: 200_000))

    func testAScriptThatDoesNotReadHoldsUpNoOtherWidget() async throws {
        let events = Events()
        // Gone after 3 s, so a host that waits for it fails instead of hanging.
        let supervisor = makeSupervisor([
            "deaf": "IFS= read -r line; echo ready >> ready; exec sleep 3",
            "other": Self.answerLoad + "\nwhile IFS= read -r line; do answer; done",
        ], events: events)
        let deaf = try descriptor("deaf")
        try await supervisor.load(deaf, reason: "open")
        try await wait { !lines("ready").isEmpty }

        let payload = bigPayload
        let action = Task { try? await supervisor.sendAction(widgetId: deaf.id, actionId: "big", payload: payload) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let other = try descriptor("other")
        let load = Task { try? await supervisor.load(other, reason: "open", loadGeneration: "other") }
        try await wait(1.5) { events.completion("other") != nil }
        XCTAssertNotNil(events.completion("other"), "one widget's full pipe stopped them all")
        _ = await action.value
        _ = await load.value
        await supervisor.stopAll()
    }

    func testMessagesReachASlowReaderWholeAndInOrder() async throws {
        let supervisor = makeSupervisor(["slow": #"""
        IFS= read -r line; echo ready >> ready; sleep 0.4
        while IFS= read -r line; do
          id="${line#*\"actionId\":\"}"; echo "${id%%\"*} ${#line}" >> got
        done
        """#])
        let widget = try descriptor("slow")
        try await supervisor.load(widget, reason: "open")
        try await wait { !lines("ready").isEmpty }
        for id in ["one", "two", "three"] {
            try await supervisor.sendAction(widgetId: widget.id, actionId: id, payload: bigPayload)
        }
        try await wait(20) { lines("got").count == 3 }
        let got = lines("got").map { $0.split(separator: " ") }
        XCTAssertEqual(got.map { String($0[0]) }, ["one", "two", "three"])
        XCTAssertTrue(got.allSatisfy { (Int($0[1]) ?? 0) > 200_000 }, "\(got)")
        await supervisor.stopAll()
    }

    func testAScriptThatNeverReadsIsStoppedOnceTooMuchWaits() async throws {
        let supervisor = makeSupervisor(
            ["deaf": "IFS= read -r line; echo ready >> ready; exec sleep 3"]
        ) { $0.maxPendingStdinBytes = 300_000 }
        let widget = try descriptor("deaf")
        try await supervisor.load(widget, reason: "open")
        try await wait { !lines("ready").isEmpty }

        try await supervisor.sendAction(widgetId: widget.id, actionId: "fits", payload: bigPayload)
        do {
            try await supervisor.sendAction(widgetId: widget.id, actionId: "too much", payload: bigPayload)
            XCTFail("accepted without a limit")
        } catch {}
        let deadline = Date().addingTimeInterval(2)
        var running = true
        while running, Date() < deadline {
            running = await supervisor.isRunning(widgetId: widget.id)
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(running)
        await supervisor.stopAll()
    }

    // MARK: - While the screen is locked

    func testPausingRepeatingTimersLeavesTheOthersRunning() async throws {
        let supervisor = makeSupervisor(["timers": #"""
        while IFS= read -r line; do
          case "$line" in
            *widget.timer*tick*) echo tick >> ticks ;;
            *widget.timer*end*) echo end >> ends ;;
            *widget.load*)
              printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"host.timer.every","params":{"id":"tick","intervalMs":100}}'
              printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"host.timer.after","params":{"id":"end","delayMs":900}}' ;;
          esac
        done
        """#]) { $0.minTimerIntervalMs = 100 }
        try await supervisor.load(try descriptor("timers"), reason: "open")
        try await wait { !lines("ticks").isEmpty }
        XCTAssertFalse(lines("ticks").isEmpty)

        await supervisor.setTimerActivity(allowing: nil, pausingRepeating: true)
        try await Task.sleep(nanoseconds: 200_000_000) // one already on its way
        let paused = lines("ticks").count
        try await wait { !lines("ends").isEmpty }
        XCTAssertEqual(lines("ends"), ["end"], "the end of a focus session must still ring")
        XCTAssertEqual(lines("ticks").count, paused)

        await supervisor.setTimerActivity(allowing: nil, pausingRepeating: false)
        try await wait { lines("ticks").count > paused + 1 }
        XCTAssertGreaterThan(lines("ticks").count, paused + 1)
        await supervisor.stopAll()
    }
}
