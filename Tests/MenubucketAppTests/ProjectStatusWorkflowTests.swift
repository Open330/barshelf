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
        XCTAssertTrue(words(render.viewTree).contains("2 changes"))
        XCTAssertEqual(render.statusLabel, "feature/… • 2")
        XCTAssertEqual(render.statusTooltip, "demo · 2 changes")
    }

    /// The count is git status entries under --untracked-files=normal, so a
    /// new folder of three files is one change, and the card says so.
    func testNewFolderCountsAsOneChangeAndTheCardSaysSo() async throws {
        let repo = try repository()
        let folder = repo.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a.md", "b.md", "c.md"] {
            try Data("x\n".utf8).write(to: folder.appendingPathComponent(name))
        }
        let render = try await refresh(repo.path)
        let text = words(render.viewTree)
        XCTAssertTrue(text.contains("1 change"), "\(text)")
        XCTAssertFalse(text.contains(where: { $0.contains("file") }), "the count is not a file count: \(text)")
        XCTAssertTrue(text.contains("A new folder counts as one"), "\(text)")
        XCTAssertEqual(render.statusLabel, "main • 1")
        XCTAssertEqual(render.statusTooltip, "demo · 1 change")

        let korean = try await refresh(repo.path, locale: "ko")
        XCTAssertTrue(words(korean.viewTree).contains("변경 1개"))
        XCTAssertEqual(korean.statusTooltip, "demo · 변경 1개")

        try Data("y\n".utf8).write(to: repo.appendingPathComponent("a.txt"))
        let mixed = try await refresh(repo.path)
        XCTAssertTrue(words(mixed.viewTree).contains("2 changes"), "a modified file and a new folder")
    }

    func testCleanCardHasNoFolderNoteAndStatusStaysOnNormalUntrackedMode() async throws {
        let repo = try repository()
        let text = words(try await refresh(repo.path).viewTree)
        XCTAssertFalse(text.contains("A new folder counts as one"), "\(text)")

        let raw = try JSONSerialization.jsonObject(
            with: Data(contentsOf: widgetDirectory.appendingPathComponent("widget.json"))
        ) as? [String: Any]
        let exec = (raw?["permissions"] as? [String: Any])?["exec"] as? [[String: Any]]
        let shapes = exec?.first?["allowedArgs"] as? [[String]] ?? []
        XCTAssertTrue(shapes.contains(["-C", "*", "status", "--porcelain=v2", "--branch", "--untracked-files=normal"]),
                      "installed copies granted this exact argv; changing it re-prompts and walks untracked trees")
        XCTAssertFalse(shapes.flatMap { $0 }.contains("--untracked-files=all"))
        XCTAssertEqual(raw?["version"] as? String, "0.3.4", "the Settings button ships after 0.3.3 (0.7.53)")
        let ko = (raw?["localizations"] as? [String: Any])?["ko"] as? [String: String]
        XCTAssertEqual(ko?["A new folder counts as one"], "새 폴더는 1개로 셉니다")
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
        XCTAssertTrue(text.contains("변경 1개"), "\(text)")
        XCTAssertTrue(text.contains("업스트림 없음"))
        XCTAssertTrue(text.contains("This repository has no commits yet."), "the static text is translated by the app's language")
        XCTAssertEqual(render.statusTooltip, "empty · 변경 1개")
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

/// The `ok` card at half width (`widget.size` S), evaluated from synthetic
/// sources: round 10 found the branch tile reading "feat/gi…", the
/// upstream "origin/feat/git-source · a…" and the buttons "Fi…" / "Refr…".
final class ProjectStatusHalfWidthTests: XCTestCase {
    private var widgetDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/project-status", isDirectory: true)
    }

    private func git(remote: String, github: Bool) -> JSONValue {
        .object([
            "status": .string("ok"), "folder": .string("barshelf"), "path": .string("/Users/example/barshelf"),
            "branch": .string("feat/git-source"), "detached": .bool(false), "oid": .string("7441e30"),
            "upstream": .string("origin/feat/git-source"), "ahead": .number(2), "behind": .number(1),
            "changed": .number(3), "hasCommit": .bool(true), "commitHash": .string("7441e30"),
            "commitSubject": .string("Read Git projects natively"), "commitMs": .number(1_700_000_000_000),
            "remoteURL": .string(remote), "remoteHost": .string(""), "github": .bool(github),
        ])
    }

    /// The card in `locale`, with widget.json's localization applied as the
    /// host does.
    private func tree(size: String, locale: String = "en", remote: String = "", github: Bool = false,
                      errors: [String: JSONValue] = [:]) throws -> UINode {
        let manifest = try Manifest.decode(
            from: Data(contentsOf: widgetDirectory.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(
            from: Data(contentsOf: widgetDirectory.appendingPathComponent("workflow.json")))
        let definition = manifest.localization(for: locale)?.workflow(workflow) ?? workflow
        let sources: [String: JSONValue] = errors.isEmpty ? ["git": git(remote: remote, github: github)] : [:]
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: .object(["projectDirectory": .string("/Users/example/barshelf")]),
            widget: .object(["locale": .string(locale), "size": .string(size)]), errors: errors
        ).viewTree
    }

    /// The words the tests look for, per language.
    private static let words: [String: [String: String]] = [
        "en": ["changed": "3 changes", "Branch": "Branch", "Working tree": "Working tree", "Upstream": "Upstream",
               "fetch": "origin/feat/git-source · as of the last fetch", "Finder": "Finder", "Refresh": "Refresh",
               "GitHub": "GitHub", "Remote": "Remote"],
        "ko": ["changed": "변경 3개", "Branch": "브랜치", "Working tree": "작업 트리", "Upstream": "업스트림",
               "fetch": "origin/feat/git-source · 마지막 fetch 기준", "Finder": "Finder", "Refresh": "새로고침",
               "GitHub": "GitHub", "Remote": "원격"],
    ]

    private func all(_ node: UINode) -> [UINode] {
        [node] + ((node.children ?? []) + (node.items ?? [])).flatMap(all)
    }

    func testValuesAreNotHeldToOneLineAndTilesStackAtHalfWidth() throws {
        for (locale, word) in Self.words {
            let half = try tree(size: "S", locale: locale)
            let nodes = all(half)
            // Each value once: the branch only in its tile, the count only in
            // the Working tree tile.
            XCTAssertEqual(nodes.filter { $0.text == "feat/git-source" }.count, 1, locale)
            XCTAssertEqual(nodes.filter { $0.text == word["changed"] }.count, 1, locale)
            for key in ["changed", "Branch", "Working tree", "Upstream", "fetch"] {
                let text = try XCTUnwrap(word[key])
                let node = try XCTUnwrap(nodes.first { $0.text == text }, "\(locale): \(text)")
                XCTAssertNotEqual(node.lineLimit, 1, "\(text) is cut to one line at half width (\(locale))")
            }
            XCTAssertNotEqual(try XCTUnwrap(nodes.first { $0.text == "feat/git-source" }).lineLimit, 1, locale)
            // The Branch and Working tree tiles: one under another at half
            // width, side by side at full width.
            func tiles(_ nodes: [UINode]) -> UINode? {
                nodes.first { node in
                    node.children?.count == 2 && node.children?.allSatisfy { $0.type == "card" } == true
                        && all(node).contains { $0.text == word["Branch"] }
                }
            }
            XCTAssertEqual(tiles(nodes)?.type, "vstack", "two tiles side by side cut both at half width (\(locale))")
            XCTAssertEqual(tiles(all(try tree(size: "M", locale: locale)))?.type, "hstack", locale)
        }
    }

    /// A row of buttons alone stacks them when they do not fit side by
    /// side (`NodeView.actionRow`); any other part in the row (a `none`
    /// left by a missing remote) made it a plain row that cut them.
    func testButtonRowsCanStackWithAndWithoutARemote() throws {
        for (locale, word) in Self.words {
            for (remote, github) in [("", false), ("https://github.com/o/r", true), ("https://git.example.com/o/r", false)] {
                let rows = all(try tree(size: "S", locale: locale, remote: remote, github: github))
                    .filter { $0.type == "hstack" && $0.children?.contains { $0.type == "button" } == true }
                XCTAssertFalse(rows.isEmpty)
                for row in rows { XCTAssertNotNil(NodeView.actionRow(row), "\(locale) remote \(remote)") }
                let shown = rows.flatMap { $0.children ?? [] }.filter { $0.hidden != true }.compactMap(\.title)
                let expected = remote.isEmpty ? ["Finder", "Refresh"] : ["Finder", github ? "GitHub" : "Remote", "Refresh"]
                XCTAssertEqual(shown, expected.map { word[$0]! }, locale)
            }
            let tools = all(try tree(size: "S", locale: locale,
                                     errors: ["git": WorkflowSourceFailure(kind: .notFound, message: "git-tools-missing").value]))
            for row in tools where row.type == "hstack" { XCTAssertNotNil(NodeView.actionRow(row), locale) }
            // The command's flag never splits from its dashes ("-- / install"),
            // in the Korean sentence too.
            let banner = try XCTUnwrap(tools.first { $0.text?.contains("xcode-") == true }?.text, locale)
            XCTAssertTrue(banner.contains("xcode-\u{2060}select -\u{2060}-\u{2060}install"), "\(locale): \(banner)")
            XCTAssertEqual(banner.hasPrefix("Git은"), locale == "ko", "\(locale) banner untranslated: \(banner)")
        }
    }
}
