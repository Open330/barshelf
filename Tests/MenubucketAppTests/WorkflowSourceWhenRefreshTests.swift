import XCTest
import MenubucketCore
@testable import MenubucketApp

@MainActor
private final class WhenStubHost: WorkflowRefresherHost {
    lazy var vaultBroker = VaultBroker()
    func workflowRefreshMayContinue(_ widget: LoadedWidget, token: NativeRefreshGate.Token) -> Bool { true }
    func effectiveReadPaths(for widget: LoadedWidget) -> [String] { [] }
    func watchWorkflowDirectory(_ directory: FileSource.AuthorizedDirectory, widgetID: String) {}
    func deliverWorkflowAlert(_ alert: WorkflowEngine.AlertSample, for widget: LoadedWidget) {}
}

/// A source whose `when` reads false never runs: no command, no audit entry,
/// and the view sees `null` for both `sources.<id>` and `errors.<id>`.
@MainActor
final class WorkflowSourceWhenRefreshTests: XCTestCase {
    private var directory: URL!
    private var host: WhenStubHost!
    private var auditURL: URL!
    private var refresher: WorkflowRefresher!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("workflow-when-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        host = WhenStubHost()
        auditURL = directory.appendingPathComponent("audit.log")
        refresher = WorkflowRefresher(
            execService: ExecService(),
            storage: StorageService(directory: directory.appendingPathComponent("storage", isDirectory: true)),
            auditLog: AuditLog(fileURL: auditURL),
            alertStates: AlertStateStore(fileURL: directory.appendingPathComponent("alert-state.json"))
        )
        refresher.host = host
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let workflow = #"""
    {"schemaVersion":1,
     "sources":{"e":{"use":"exec","when":"${ne(settings.showNotifications, false)}",
                     "with":{"command":["/bin/echo","{\"n\":7}"]}}},
     "view":{"type":"text",
             "text":"${if(eq(sources.e, null), 'skipped', string(sources.e.n))}/${if(eq(errors.e, null), 'none', 'error')}"}}
    """#

    private func refresh(_ workflow: String, permissions: String, settings: JSONValue) async throws -> WorkflowRefreshOutcome {
        let json = #"{"schemaVersion":1,"id":"dev.test.when","name":"When","entry":{"kind":"workflow"},"permissions":\#(permissions)}"#
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        let folder = directory.appendingPathComponent("dev.test.when", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("workflow.json")
        try Data(workflow.utf8).write(to: url)
        return await refresher.refresh(
            widget: LoadedWidget(manifest: manifest, directory: folder), workflowURL: url, settings: settings,
            widgetContext: .object(["visible": .bool(true)]),
            token: NativeRefreshGate.Token(generation: 0, serial: 1)
        )
    }

    private func auditEvents() -> [String] {
        let text = (try? String(contentsOf: auditURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { line in
            (try? JSONValue.parse(Data(line.utf8)))?.objectValue?["event"]?.stringValue
        }
    }

    private let allowed = #"{"exec":[{"command":"/bin/echo"}]}"#

    func testAFalseWhenRunsNothingAndReadsNull() async throws {
        let outcome = try await refresh(workflow, permissions: allowed, settings: .object(["showNotifications": .bool(false)]))
        XCTAssertEqual(try outcome.result.get().viewTree.text, "skipped/none")
        XCTAssertEqual(auditEvents(), [], "a skipped exec source is never launched or audited")
    }

    func testAMissingSettingRunsTheCommand() async throws {
        let outcome = try await refresh(workflow, permissions: allowed, settings: .object([:]))
        XCTAssertEqual(try outcome.result.get().viewTree.text, "7/none")
        XCTAssertEqual(auditEvents(), ["exec.run"])
    }

    func testASkippedSourceIsNotEvenPermissionChecked() async throws {
        // Off the allowlist: running it would fail the refresh and audit a block.
        let skipped = try await refresh(workflow, permissions: "{}", settings: .object(["showNotifications": .bool(false)]))
        XCTAssertEqual(try skipped.result.get().viewTree.text, "skipped/none")
        XCTAssertEqual(auditEvents(), [])

        let ran = try await refresh(workflow, permissions: "{}", settings: .object(["showNotifications": .bool(true)]))
        XCTAssertThrowsError(try ran.result.get())
        XCTAssertEqual(auditEvents(), ["exec.blocked"])
    }
}
