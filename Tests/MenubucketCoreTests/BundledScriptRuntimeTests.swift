import CryptoKit
import XCTest
@testable import MenubucketCore

/// The script widgets BarShelf ships run without Deno.
final class BundledScriptRuntimeTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("barshelf-bundled-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func widget(at directory: URL) throws -> ScriptWidgetDescriptor {
        let manifest = try Manifest.decode(from: Data(contentsOf: directory.appendingPathComponent("widget.json")))
        return ScriptWidgetDescriptor(manifest: manifest, directory: directory)
    }

    private func shippedScriptWidgets() throws -> [URL] {
        let widgets = Self.root.appendingPathComponent("widgets")
        return try FileManager.default.contentsOfDirectory(at: widgets, includingPropertiesForKeys: nil)
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("index.ts").path) }
    }

    // MARK: - Which runtime

    private let shipped = root.appendingPathComponent("widgets")
    private let host = URL(fileURLWithPath: "/usr/bin/true")

    private func installedFocusTimer() throws -> URL {
        let copy = tempDir.appendingPathComponent("installed")
        try FileManager.default.copyItem(at: shipped.appendingPathComponent("focus-timer"), to: copy)
        return copy
    }

    func testEveryShippedScriptWidgetHasACurrentBundle() throws {
        let sdk = SHA256.hash(data: try Data(contentsOf: Self.root.appendingPathComponent("sdk/mod.ts")))
            .map { String(format: "%02x", $0) }.joined()
        let widgets = try shippedScriptWidgets()
        XCTAssertFalse(widgets.isEmpty)
        for directory in widgets {
            let name = directory.lastPathComponent
            let hint = "\(name): run scripts/bundle-script-widgets.sh"
            let bundle = try XCTUnwrap(BundledScriptRuntime.bundle(for: widget(at: directory), in: shipped), hint)
            XCTAssertEqual(bundle.deletingLastPathComponent().lastPathComponent, name)
            let header = try String(contentsOf: bundle, encoding: .utf8).prefix { $0 != "\n" }
            XCTAssertTrue(header.hasSuffix(" sdk sha256:\(sdk)"), hint)
        }
    }

    func testAnEditedScriptIsNotReplacedByTheBundle() throws {
        let copy = try installedFocusTimer()
        let plan = try XCTUnwrap(BundledScriptRuntime.launchPlan(for: widget(at: copy), shipped: shipped, host: host))
        XCTAssertEqual(plan.executable, host)
        XCTAssertEqual(plan.arguments.first, BundledScriptRuntime.argument)

        let source = copy.appendingPathComponent("index.ts")
        try (String(contentsOf: source, encoding: .utf8) + "\n// mine\n").write(to: source, atomically: true, encoding: .utf8)
        XCTAssertNil(BundledScriptRuntime.launchPlan(for: try widget(at: copy), shipped: shipped, host: host))
    }

    /// A package could show one script and carry another.
    func testABundleInsideAnInstalledWidgetIsNeverRun() throws {
        let copy = try installedFocusTimer()
        let own = copy.appendingPathComponent(BundledScriptRuntime.bundleName)
        let plan = try XCTUnwrap(BundledScriptRuntime.launchPlan(for: widget(at: copy), shipped: shipped, host: host))
        let script = URL(fileURLWithPath: try XCTUnwrap(plan.arguments.last)).resolvingSymlinksInPath()
        XCTAssertEqual(script, shipped.appendingPathComponent("focus-timer/index.bundle.js").resolvingSymlinksInPath())
        XCTAssertNotEqual(script, own.resolvingSymlinksInPath())

        // Its own index.ts and a bundle whose header matches it.
        let source = Data("// harmless".utf8)
        try source.write(to: copy.appendingPathComponent("index.ts"))
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        try Data("\(BundledScriptRuntime.headerPrefix)\(digest) sdk sha256:0\nother();".utf8).write(to: own)
        XCTAssertNil(BundledScriptRuntime.launchPlan(for: try widget(at: copy), shipped: shipped, host: host))
    }

    // MARK: - Running

    /// Runs a script on its own thread, answering its requests as the app does.
    private final class Session: @unchecked Sendable {
        let input = Pipe(), output = Pipe(), errors = Pipe()
        private(set) var storage: [String: Any] = [:]
        private(set) var calls: [(method: String, params: [String: Any])] = []
        private let done = DispatchSemaphore(value: 0)
        private var exitCode: Int32 = -1
        private var buffer = Data()

        init(script: String) {
            let (i, o, e) = (input.fileHandleForReading.fileDescriptor, output.fileHandleForWriting.fileDescriptor,
                             errors.fileHandleForWriting.fileDescriptor)
            Thread.detachNewThread { [self] in
                exitCode = BundledScriptRuntime.run(script: script, name: "test.js", input: i, output: o, errors: e)
                try? output.fileHandleForWriting.close()
                try? errors.fileHandleForWriting.close()
                done.signal()
            }
        }

        func send(_ message: [String: Any]) throws {
            var line = try JSONSerialization.data(withJSONObject: message)
            line.append(UInt8(ascii: "\n"))
            try input.fileHandleForWriting.write(contentsOf: line)
        }

        private func nextLine() -> Data? {
            while true {
                if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = Data(buffer[buffer.startIndex..<end])
                    buffer = Data(buffer[buffer.index(after: end)...])
                    return line
                }
                // A failed test must not hang on a script that says nothing.
                var ready = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&ready, 1, 20_000) > 0 else { return nil }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { return nil }
                buffer.append(chunk)
            }
        }

        /// Sends a notification and answers requests up to and including `last`.
        func notify(_ method: String, _ params: [String: Any], until last: String) throws {
            try send(["jsonrpc": "2.0", "method": method, "params": params])
            while let line = nextLine() {
                let message = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
                let name = try XCTUnwrap(message["method"] as? String)
                let params = message["params"] as? [String: Any] ?? [:]
                calls.append((name, params))
                var result: Any = NSNull()
                switch name {
                case ScriptMethod.hostStorageGet: result = storage[params["key"] as? String ?? ""] ?? NSNull()
                case ScriptMethod.hostStorageSet: storage[params["key"] as? String ?? ""] = params["value"]
                case "host.storage.list": result = Array(storage.keys)
                case "host.render": result = ["revision": calls.count]
                case "host.exec.run": result = ["stdout": "복사한 글 😀", "stderr": "", "exitCode": 0]
                default: break
                }
                try send(["jsonrpc": "2.0", "id": try XCTUnwrap(message["id"]), "result": result])
                if name == last { return }
            }
            XCTFail("the script ended before \(last)")
        }

        func finish() throws -> (exitCode: Int32, errors: String) {
            try input.fileHandleForWriting.close()
            guard done.wait(timeout: .now() + 20) == .success else {
                XCTFail("a script ends when its host goes away")
                return (-1, "")
            }
            let text = try errors.fileHandleForReading.readToEnd() ?? Data()
            return (exitCode, String(decoding: text, as: UTF8.self))
        }

        func lastRender() throws -> String {
            let render = try XCTUnwrap(calls.last { $0.method == "host.render" })
            let data = try JSONSerialization.data(withJSONObject: render.params)
            // Also what the app does with it.
            XCTAssertNoThrow(try JSONDecoder().decode(RenderParams.self, from: data))
            return String(decoding: data, as: UTF8.self)
        }
    }

    private let now = 1_766_900_000_000.0

    private func load(_ session: Session, _ id: String, locale: String = "ko-KR") throws {
        try session.notify("widget.load", [
            "widgetId": id, "reason": "open", "now": now, "locale": locale, "appearance": "light",
            "settings": [String: Any](), "loadGeneration": "g",
        ], until: "host.load.complete")
    }

    func testEveryShippedScriptWidgetLoadsAndRenders() throws {
        for directory in try shippedScriptWidgets() {
            let name = directory.lastPathComponent
            let bundle = directory.appendingPathComponent(BundledScriptRuntime.bundleName)
            let session = Session(script: try String(contentsOf: bundle, encoding: .utf8))
            try load(session, name)
            XCTAssertNil(session.calls.last?.params["error"], name)
            XCTAssertFalse(try session.lastRender().isEmpty, name)
            let end = try session.finish()
            XCTAssertEqual(end.exitCode, 0, name)
            XCTAssertEqual(end.errors, "", name)
        }
    }

    func testFocusTimerStartsAndCompletes() throws {
        let bundle = Self.root.appendingPathComponent("widgets/focus-timer/index.bundle.js")
        let session = Session(script: try String(contentsOf: bundle, encoding: .utf8))
        try load(session, "focus")
        XCTAssertTrue(try session.lastRender().contains("준비"))
        try session.notify("widget.action", ["actionId": "start", "now": now], until: "host.render")
        XCTAssertTrue(try session.lastRender().contains("집중 중"))
        let timer = try XCTUnwrap(session.calls.last { $0.method == "host.timer.once" })
        XCTAssertEqual(timer.params["atMs"] as? Double, now + 25 * 60_000)
        try session.notify("widget.timer", ["id": "focus-deadline", "now": now + 25 * 60_000], until: "host.render")
        XCTAssertEqual(session.calls.last { $0.method == "host.notify.show" }?.params["title"] as? String, "집중 세션 완료")
        XCTAssertEqual(try session.finish().exitCode, 0)
    }

    func testAScriptThatCannotStartEndsWithAnError() throws {
        let session = Session(script: "missing.call();")
        let end = try session.finish()
        XCTAssertEqual(end.exitCode, 1)
        XCTAssertTrue(end.errors.contains("missing"), end.errors)
    }

    func testAScriptReachesNothingButItsHost() throws {
        let session = Session(script: """
        const names = ["fetch", "require", "process", "__write", "__deliver", "setTimeout"];
        Deno.stderr.write(new TextEncoder().encode(names.filter((n) => n in globalThis).join() + "|" + Object.keys(Deno).join()));
        """)
        XCTAssertEqual(try session.finish().errors, "|stdout,stderr,stdin")
    }

    func testEncodedTextKnowsItsLengthInBytes() throws {
        let session = Session(script: """
        const size = (text) => new TextEncoder().encode(text).length;
        Deno.stderr.write(new TextEncoder().encode(["", "ab", "é", "한글", "😀"].map(size).join()));
        """)
        XCTAssertEqual(try session.finish().errors, "0,2,2,6,4")
    }
}
