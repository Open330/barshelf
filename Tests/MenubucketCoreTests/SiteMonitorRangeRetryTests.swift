import XCTest
@testable import MenubucketCore

/// Site Monitor's first GET asks for only the first 64 KiB. Some servers
/// answer that Range with 416 even though a plain GET works, which used to
/// read as "down". The check retries a 416 once without the Range, inside the
/// same --max-time budget and with the same size cap. These cases run the
/// real shell command against a fake curl that records its arguments, so no
/// network is touched.
final class SiteMonitorRangeRetryTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/site-monitor")
    }

    private func manifest() throws -> Manifest {
        try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widget.json")))
    }

    private func definition() throws -> WorkflowDefinition {
        try WorkflowDefinition.decode(from: Data(contentsOf: root.appendingPathComponent("workflow.json")))
    }

    private func command(settings overrides: [String: JSONValue] = [:]) throws -> [String] {
        var settings = try manifest().settingsDefaults().objectValue ?? [:]
        for (key, value) in overrides { settings[key] = value }
        let params = try WorkflowEngine.resolvedSourceParams(try definition(), settings: .object(settings))
        return params["check"]?.objectValue?["command"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    private struct Run {
        let output: String
        let calls: [[String]]
    }

    private func reading(code: String, time: String, exit: Int = 0) -> String {
        #"{"code":"\#(code)","time":"\#(time)","exit":\#(exit)}"#
    }

    /// Runs the workflow's shell command with `/usr/bin/curl` swapped for a
    /// fake: the ranged call prints `first`, the plain one prints `second`.
    private func run(first: String, second: String, timeout: Int = 10) throws -> Run {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("site-monitor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("calls.log")
        let fake = dir.appendingPathComponent("curl")
        try """
        #!/bin/sh
        for a in "$@"; do printf '%s\\037' "$a"; done >> "$FAKE_LOG"; printf '\\n' >> "$FAKE_LOG"
        for a in "$@"; do [ "$a" = --range ] && { printf '%s' "$FAKE_FIRST"; exit 0; }; done
        printf '%s' "$FAKE_SECOND"
        """.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)

        var argv = try command(settings: ["url": .string("https://example.test/"), "timeout": .number(Double(timeout))])
        XCTAssertEqual(argv.first, "/bin/sh")
        XCTAssertEqual(argv.filter { $0.contains("/usr/bin/curl") }.count, 1)
        argv = argv.map { $0.replacingOccurrences(of: "/usr/bin/curl", with: fake.path) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: argv[0])
        process.arguments = Array(argv.dropFirst())
        process.environment = ["PATH": "/usr/bin:/bin", "FAKE_LOG": log.path,
                               "FAKE_FIRST": first, "FAKE_SECOND": second]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the wrapper always exits 0")

        let logged = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let calls = logged.split(separator: "\n").map {
            $0.split(separator: "\u{1F}", omittingEmptySubsequences: false).dropLast().map(String.init)
        }
        return Run(output: String(decoding: data, as: UTF8.self), calls: calls)
    }

    private func value(after flag: String, in call: [String]) -> String? {
        guard let index = call.firstIndex(of: flag), index + 1 < call.count else { return nil }
        return call[index + 1]
    }

    func testA416IsRetriedOnceWithoutTheRangeInsideTheSameBudget() throws {
        let ok = reading(code: "200", time: "0.310")
        let run = try run(first: reading(code: "416", time: "0.200"), second: ok)
        XCTAssertEqual(run.output, ok, "the plain GET's reading is the one shown")
        XCTAssertEqual(run.calls.count, 2)
        let (ranged, plain) = (run.calls[0], run.calls[1])
        XCTAssertEqual(value(after: "--range", in: ranged), "0-65535")
        XCTAssertEqual(value(after: "--max-time", in: ranged), "10")
        XCTAssertFalse(plain.contains("--range"))
        XCTAssertEqual(value(after: "--max-time", in: plain), "9.800", "only what is left of the budget")
        for call in [ranged, plain] {
            XCTAssertEqual(value(after: "--max-filesize", in: call), "10485760")
            XCTAssertEqual(value(after: "--proto", in: call), "=http,https")
            XCTAssertEqual(value(after: "--url", in: call), "https://example.test/")
            XCTAssertEqual(value(after: "-o", in: call), "/dev/null")
            XCTAssertTrue(call.contains("--globoff"))
        }
    }

    func testOtherAnswersAreNotRetried() throws {
        for first in [reading(code: "200", time: "0.1"), reading(code: "206", time: "0.1"),
                      reading(code: "503", time: "0.1"), reading(code: "000", time: "10.0", exit: 28),
                      reading(code: "000", time: "0.0", exit: 6)] {
            let run = try run(first: first, second: reading(code: "200", time: "0.1"))
            XCTAssertEqual(run.output, first)
            XCTAssertEqual(run.calls.count, 1, first)
        }
    }

    func testNoRetryWithoutTimeLeftOrAReadableTime() throws {
        let late = reading(code: "416", time: "9.700")
        let tooLate = try run(first: late, second: reading(code: "200", time: "0.1"))
        XCTAssertEqual(tooLate.output, late, "under half a second left: keep the 416")
        XCTAssertEqual(tooLate.calls.count, 1)

        let garbled = #"{"code":"416","time":"","exit":0}"#
        let unknown = try run(first: garbled, second: reading(code: "200", time: "0.1"))
        XCTAssertEqual(unknown.calls.count, 1, "an unknown elapsed time never restarts the full budget")
        XCTAssertEqual(unknown.output, garbled)
    }

    func testARetryThatFailsIsReportedAndAnEmptyOneKeepsTheFirst() throws {
        let timedOut = reading(code: "000", time: "9.5", exit: 28)
        let failed = try run(first: reading(code: "416", time: "0.5"), second: timedOut)
        XCTAssertEqual(failed.output, timedOut)

        let first = reading(code: "416", time: "0.5")
        let empty = try run(first: first, second: "")
        XCTAssertEqual(empty.output, first)
        XCTAssertEqual(empty.calls.count, 2)
    }

    func testTheRetriedReadingIsUpAndNotADownAlert() throws {
        let online: JSONValue = .object(["available": .bool(true), "address": .string("192.168.1.20")])
        let run = try run(first: reading(code: "416", time: "0.2"), second: reading(code: "200", time: "0.310"))
        let check = try JSONDecoder().decode(JSONValue.self, from: Data(run.output.utf8))
        var settings = try manifest().settingsDefaults().objectValue ?? [:]
        settings["url"] = .string("https://example.test/")
        let output = try WorkflowEngine.evaluate(
            try definition(), sources: ["check": check, "net": .object(["network": online])],
            settings: .object(settings), storage: .object([:]),
            widget: .object(["locale": .string("en"), "requested": .bool(false)]), errors: [:]
        )
        XCTAssertEqual(output.statusLabel, "310 ms")
        XCTAssertEqual(output.alerts.first { $0.id == "down" }?.active, false)
        XCTAssertEqual(output.alerts.first { $0.id == "recovered" }?.active, true)
    }

    func testCommandAlwaysMatchesItsAllowlistAndStaysSmall() throws {
        let manifest = try manifest()
        for settings: [String: JSONValue] in [
            [:], ["url": .string("http://localhost:8080/health"), "timeout": .number(2)],
            ["url": .string("-x"), "timeout": .number(30)],
        ] {
            let argv = try command(settings: settings)
            XCTAssertNotNil(ExecAllowlist.match(command: argv, permissions: manifest.permissions?.exec), "\(settings)")
        }
        let output = try run(first: reading(code: "416", time: "0.2"), second: reading(code: "200", time: "0.3")).output
        let cap = try XCTUnwrap(manifest.permissions?.exec?.first?.maxOutputBytes)
        XCTAssertLessThan(output.utf8.count, cap)
    }
}
