import XCTest
import MenubucketCore
@testable import MenubucketApp

@MainActor
private final class GitHost: WorkflowRefresherHost {
    lazy var vaultBroker = VaultBroker()
    func workflowRefreshMayContinue(_ widget: LoadedWidget, token: NativeRefreshGate.Token) -> Bool { true }
    func effectiveReadPaths(for widget: LoadedWidget) -> [String] { [] }
    func watchWorkflowDirectory(_ directory: FileSource.AuthorizedDirectory, widgetID: String) {}
    func deliverWorkflowAlert(_ alert: WorkflowEngine.AlertSample, for widget: LoadedWidget) {}
}

/// The shipped Project Status workflow against real repositories made with
/// /usr/bin/git, through the host's `git` source.
@MainActor
final class ProjectStatusWorkflowTests: XCTestCase {
    private var root: URL!
    private var refresher: WorkflowRefresher!
    private var host: GitHost!
    private let token = NativeRefreshGate.Token(generation: 0, serial: 1)

    override func setUp() async throws {
        try XCTSkipUnless(WorkflowRefresher.gitToolsInstalled(), "needs Git from Xcode or the Command Line Tools")
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("project-status-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        host = GitHost()
        refresher = WorkflowRefresher(
            execService: ExecService(), storage: StorageService(directory: root.appendingPathComponent("storage")),
            auditLog: AuditLog(fileURL: root.appendingPathComponent("audit.log")),
            alertStates: AlertStateStore(fileURL: root.appendingPathComponent("alerts.json"))
        )
        refresher.host = host
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private var widgetDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/project-status", isDirectory: true)
    }

    @discardableResult
    private func git(_ args: String..., in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + args
        process.environment = [
            "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
            "GIT_CONFIG_NOSYSTEM": "1", "HOME": root.path, "PATH": "/usr/bin:/bin",
        ]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(args.joined(separator: " "))")
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    private func repository(_ name: String = "demo") throws -> URL {
        let repo = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try Data("one\n".utf8).write(to: repo.appendingPathComponent("a.txt"))
        try git("add", "a.txt", in: repo)
        try git("commit", "-q", "-m", "First commit", in: repo)
        return repo
    }

    private func refresh(_ directory: String, locale: String = "en") async throws -> WorkflowRender {
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: widgetDirectory.appendingPathComponent("widget.json"))
        )
        let widget = LoadedWidget(manifest: manifest, directory: widgetDirectory)
        let outcome = await refresher.refresh(
            widget: widget, workflowURL: widgetDirectory.appendingPathComponent("workflow.json"),
            settings: .object(["projectDirectory": .string(directory)]),
            widgetContext: .object(["visible": .bool(true), "locale": .string(locale)]), token: token
        )
        return try outcome.result.get()
    }

    private func words(_ node: UINode) -> [String] {
        [node.text, node.title, node.subtitle].compactMap { $0 }
            + ((node.children ?? []) + (node.items ?? [])).flatMap(words)
    }

    func testCleanRepositoryShowsBranchCommitAndRemote() async throws {
        let repo = try repository()
        try git("remote", "add", "origin", "git@github.com:example/demo.git", in: repo)
        let render = try await refresh(repo.path)
        let text = words(render.viewTree)
        XCTAssertTrue(text.contains("demo"), "\(text)")
        XCTAssertTrue(text.contains("main"))
        XCTAssertTrue(text.contains("Clean"))
        XCTAssertTrue(text.contains("No upstream"))
        XCTAssertTrue(text.contains("First commit"))
        XCTAssertTrue(text.contains("GitHub"))
        XCTAssertEqual(render.statusLabel, "main")
        XCTAssertEqual(render.statusTooltip, "demo · clean")
    }

    func testChangedFilesAndClippedMenuLabel() async throws {
        let repo = try repository()
        try git("checkout", "-q", "-b", "feature/very-long-branch-name", in: repo)
        try Data("two\n".utf8).write(to: repo.appendingPathComponent("a.txt"))
        try Data("new\n".utf8).write(to: repo.appendingPathComponent("b.txt"))
        let render = try await refresh(repo.path)
        XCTAssertTrue(words(render.viewTree).contains("2 changed"))
        XCTAssertEqual(render.statusLabel, "feature/… • 2")
        XCTAssertEqual(render.statusTooltip, "demo · 2 changed")
    }

    func testDetachedHead() async throws {
        let repo = try repository()
        let hash = try git("rev-parse", "--short=7", "HEAD", in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        try git("checkout", "-q", "--detach", in: repo)
        let render = try await refresh(repo.path)
        XCTAssertTrue(words(render.viewTree).contains("Detached @ \(hash)"))
    }

    func testFailuresBecomeCardStates() async throws {
        let plain = root.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let notRepo = words(try await refresh(plain.path).viewTree)
        XCTAssertTrue(notRepo.contains("Choose the folder that contains the project's .git in the widget settings."), "\(notRepo)")

        let missing = try await refresh(root.appendingPathComponent("gone").path)
        XCTAssertTrue(words(missing.viewTree).contains(
            "The project folder was moved or deleted. Choose it again in the widget settings."))
        XCTAssertEqual(missing.statusLabel, "—")

        let unset = try await refresh("")
        XCTAssertTrue(words(unset.viewTree).contains("Choose a project"))
    }

    func testKoreanWordsAndARepositoryWithoutCommits() async throws {
        let repo = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: repo)
        try Data("x\n".utf8).write(to: repo.appendingPathComponent("x.txt"))
        let render = try await refresh(repo.path, locale: "ko")
        let text = words(render.viewTree)
        XCTAssertTrue(text.contains("1개 변경됨"), "\(text)")
        XCTAssertTrue(text.contains("업스트림 없음"))
        XCTAssertTrue(text.contains("This repository has no commits yet."), "the static text is translated by the app's language")
        XCTAssertEqual(render.statusTooltip, "empty · 1개 변경됨")
    }

    func testFailureTooltipNamesTheFolder() async throws {
        let plain = root.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let tooltip = try await refresh(plain.path).statusTooltip
        XCTAssertEqual(tooltip, "plain")
    }

    func testDigestParsesPorcelainAndRemotes() {
        let value = GitStatusDigest.value(
            directory: "/Users/me/code/app/",
            status: "# branch.oid 0123456789abcdef\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +2 -3\n1 .M N... 100644 100644 100644 a a a.txt\n? new.txt\n",
            log: "abc1234\u{1f}Fix the thing\u{1f}1700000000\n",
            remote: "https://user:token@gitlab.example.com/team/app.git\n"
        ).objectValue
        XCTAssertEqual(value?["folder"]?.stringValue, "app")
        XCTAssertEqual(value?["ahead"]?.numberValue, 2)
        XCTAssertEqual(value?["behind"]?.numberValue, 3)
        XCTAssertEqual(value?["changed"]?.numberValue, 2)
        XCTAssertEqual(value?["commitMs"]?.numberValue, 1_700_000_000_000)
        XCTAssertEqual(value?["remoteURL"]?.stringValue, "https://gitlab.example.com/team/app")
        XCTAssertEqual(value?["github"]?.boolValue, false)
        XCTAssertEqual(GitStatusDigest.webRemote("ssh://git@github.com/o/r.git")?.url, "https://github.com/o/r")
        XCTAssertNil(GitStatusDigest.webRemote("/srv/git/repo.git"))
        XCTAssertNil(GitStatusDigest.webRemote("file:///srv/git/repo.git"))
        XCTAssertEqual(GitStatusDigest.webRemote("deploy:secret@git.example.com:team/app.git")?.url, "https://git.example.com/team/app")
        XCTAssertEqual(GitStatusDigest.webRemote("git@host.example:/abs/repo.git")?.url, "https://host.example/abs/repo")
        XCTAssertNil(GitStatusDigest.webRemote("/srv/repos@2024:old"))
        XCTAssertEqual(GitStatusDigest.value(directory: "/r", status: "# branch.oid (initial)\n# branch.head main\n", log: nil, remote: nil)
            .objectValue?["oid"]?.stringValue, "")
        XCTAssertEqual(GitSourceError.classify(stderr: "xcode-select: note: No developer tools were found", code: 1).reason, .toolsMissing)
        XCTAssertEqual(GitSourceError.classify(stderr: "fatal: not a git repository (or any of the parent directories): .git", code: 128).reason, .notRepository)
    }
}
