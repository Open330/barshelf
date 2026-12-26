import XCTest
@testable import MenubucketApp
import MenubucketCore

/// Raw refresh errors, as the runtime stores them, become a cause and a fix.
final class ErrorExplainerTests: XCTestCase {
    private func kind(_ raw: String) -> ErrorExplanation.Kind {
        ErrorExplainer.explain(raw).kind
    }

    func testCommandNotFoundNamesTheCommand() {
        XCTAssertEqual(
            kind("'gh' not found (searched: /opt/homebrew/bin, /usr/local/bin, /usr/bin)"),
            .commandNotFound("gh")
        )
        XCTAssertEqual(kind("zsh: command not found: jq"), .commandNotFound("jq"))
        XCTAssertEqual(kind("env: kubectl: No such file or directory"), .commandNotFound("kubectl"))
        XCTAssertTrue(ErrorExplainer.explain("'gh' not found (searched: )").cause.contains("gh"))
    }

    /// A missing data file was called a command to install with Homebrew.
    func testAMissingFileIsNotAMissingCommand() {
        XCTAssertEqual(kind("cat: /x/notes.txt: No such file or directory"), .fileNotFound("/x/notes.txt"))
        XCTAssertEqual(kind("ls: /x/My Notes/a.md: No such file or directory"), .fileNotFound("/x/My Notes/a.md"))
        XCTAssertEqual(kind("exited with code 1: cat: notes.txt: No such file or directory"), .fileNotFound("notes.txt"))
        XCTAssertEqual(
            kind("python3: can't open file '/x/report.py': [Errno 2] No such file or directory"),
            .fileNotFound("/x/report.py")
        )
        XCTAssertEqual(kind("connection to server failed: No such file or directory"), .fileNotFound(nil))
        XCTAssertTrue(ErrorExplainer.explain("cat: /x/notes.txt: No such file or directory").cause.contains("/x/notes.txt"))
    }

    func testAMissingCommandIsNotAMissingFile() {
        XCTAssertEqual(kind("xargs: gh: No such file or directory"), .commandNotFound("gh"))
        XCTAssertEqual(kind("error: cannot run delta: No such file or directory"), .commandNotFound("delta"))
        XCTAssertEqual(kind("/bin/sh: /opt/homebrew/bin/gh: No such file or directory"),
                       .commandNotFound("/opt/homebrew/bin/gh"))
        XCTAssertEqual(kind("bash: line 1: /opt/homebrew/bin/gh: No such file or directory"),
                       .commandNotFound("/opt/homebrew/bin/gh"))
        XCTAssertEqual(kind("/bin/sh: /x/notes.txt: No such file or directory"), .fileNotFound("/x/notes.txt"))
        XCTAssertEqual(kind("bash: /x/run: /usr/bin/python: bad interpreter: No such file or directory"),
                       .commandNotFound("/usr/bin/python"))
        XCTAssertEqual(kind("zsh: ./run: bad interpreter: /usr/bin/python: no such file or directory"),
                       .commandNotFound("/usr/bin/python"))
        XCTAssertEqual(kind("FileNotFoundError: [Errno 2] No such file or directory: 'gh'"), .commandNotFound("gh"))
        XCTAssertEqual(kind("FileNotFoundError: [Errno 2] No such file or directory: '/x/a b.txt'"),
                       .fileNotFound("/x/a b.txt"))
    }

    func testAMissingFileKeepsItsWholeName() {
        XCTAssertEqual(kind("cat: My Notes/a.md: No such file or directory"), .fileNotFound("My Notes/a.md"))
        XCTAssertEqual(kind("cat: It's here.txt: No such file or directory"), .fileNotFound("It's here.txt"))
        XCTAssertEqual(kind("exited with code 1: cat: notes: No such file or directory"), .fileNotFound("notes"))
    }

    func testSignInBeatsTheTimeoutInAURL() {
        // kubectl prints the API URL with ?timeout=8s when the AWS login lapsed.
        XCTAssertEqual(kind("""
        exited with code 1: aws: [ERROR]: An error occurred (NoCredentials): Unable to locate credentials.
        Get "https://x.eks.amazonaws.com/api?timeout=8s": getting credentials: exec: executable aws failed
        """), .signInRequired)
        XCTAssertEqual(kind("exited with code 4: To get started with GitHub CLI, please run:  gh auth login"), .signInRequired)
        XCTAssertEqual(kind("API rate limit exceeded for user"), .rateLimited)
    }

    func testTimeout() {
        XCTAssertEqual(kind("timed out after 5000 ms"), .timedOut)
        XCTAssertEqual(kind("The request timed out."), .timedOut)
    }

    func testHTTPStatusGetsAStatusSpecificFix() {
        XCTAssertEqual(kind("http source failed (HTTP 404)"), .httpStatus(404))
        XCTAssertEqual(kind("HTTP 503"), .httpStatus(503))
        let unauthorized = ErrorExplainer.explain("http source failed (HTTP 401)")
        XCTAssertEqual(unauthorized.kind, .httpStatus(401))
        XCTAssertTrue(unauthorized.fix.contains("token"))
    }

    func testNetworkUnreachable() {
        XCTAssertEqual(kind("The Internet connection appears to be offline."), .networkUnreachable)
        XCTAssertEqual(kind("A server with the specified hostname could not be found."), .networkUnreachable)
        XCTAssertEqual(kind("Could not connect to the server."), .networkUnreachable)
    }

    func testInvalidJSON() {
        XCTAssertEqual(kind("http response is not valid JSON: unexpected end of input"), .invalidJSON)
        XCTAssertEqual(
            kind("The data couldn’t be read because it isn’t in the correct format."),
            .invalidJSON
        )
    }

    func testPermissionDenied() {
        XCTAssertEqual(kind("command not permitted by manifest allowlist: /bin/rm"), .manifestPermissionDenied)
        XCTAssertEqual(kind("open: Operation not permitted"), .permissionDenied)
        XCTAssertEqual(kind("cat: /etc/secret: Permission denied"), .permissionDenied)
        XCTAssertEqual(kind("config.json: Permission denied"), .permissionDenied)
        XCTAssertEqual(kind("path is not covered by permissions.readPaths: ~/Downloads/config.json"), .manifestPermissionDenied)
        let folder = ErrorExplainer.explain("path is not covered by permissions.readPaths: ~/Documents")
        XCTAssertTrue(folder.fix.contains("Allowed folders"))
        XCTAssertFalse(folder.fix.contains("ask its author"))
        XCTAssertEqual(kind("exited with code 2: missing config.json"), .exitCode(2))
    }

    func testMissingScriptRuntimeGetsSpecificRecovery() {
        let explanation = ErrorExplainer.explain("Deno runtime not found. Install Deno: brew install deno")
        XCTAssertEqual(explanation.kind, .commandNotFound("deno"))
        XCTAssertTrue(explanation.fix.contains("brew install deno"))
        XCTAssertTrue(explanation.fix.contains("deno.com"), "not everyone has Homebrew")
        XCTAssertTrue(explanation.fix.contains("Only script widgets need Deno"))
    }

    func testAMissingKnownToolNamesItsOwnDownloadPage() {
        for raw in ["'gh' not found (searched: /opt/homebrew/bin, /usr/local/bin, /usr/bin)",
                    "/bin/sh: /opt/homebrew/bin/gh: No such file or directory"] {
            let fix = ErrorExplainer.explain(raw).fix
            XCTAssertTrue(fix.contains("cli.github.com"), fix)
            XCTAssertTrue(fix.contains("brew install gh"), fix)
        }
        XCTAssertFalse(ErrorExplainer.explain("'muxa' not found (searched: /usr/bin)").fix.contains("brew install"))
    }

    func testNonZeroExitKeepsTheCode() {
        XCTAssertEqual(kind("exited with code 2: usage: foo [-h]"), .exitCode(2))
        XCTAssertEqual(kind("script exited with status 1"), .exitCode(1))
        XCTAssertTrue(ErrorExplainer.explain("exited with code 127").cause.contains("127"))
    }

    /// macOS answers in the user's language; the code after it does not.
    func testSystemErrorsAreRecognisedInAnyLanguage() {
        XCTAssertEqual(kind("서버에 연결할 수 없습니다. (api.example.com, NSURLErrorDomain -1004)"), .networkUnreachable)
        XCTAssertEqual(kind("요청한 시간이 초과되었습니다. (api.example.com, NSURLErrorDomain -1001)"), .timedOut)
        XCTAssertEqual(kind("‘a.json’ 파일을 볼 수 있는 권한이 없기 때문에 열 수 없습니다. (NSCocoaErrorDomain 257)"), .permissionDenied)
        XCTAssertEqual(kind("올바른 포맷이 아니기 때문에 해당 데이터를 읽을 수 없습니다. (NSCocoaErrorDomain 3840)"), .invalidJSON)
        XCTAssertEqual(ErrorExplainer.explain("서버에 연결할 수 없습니다. (example.com, NSURLErrorDomain -1004)", context: .install).kind,
                       .networkUnreachable)
        XCTAssertEqual(ErrorExplainer.explain("요청한 시간이 초과되었습니다. (NSURLErrorDomain -1001)", context: .update).kind, .timedOut)
        XCTAssertEqual(ErrorExplainer.explain("‘x’ 폴더에 저장할 수 있는 권한이 없습니다. (NSCocoaErrorDomain 513)", context: .save).kind,
                       .permissionDenied)
        // Not the connection's fault.
        for code in [NSURLErrorCancelled, NSURLErrorUnsupportedURL, NSURLErrorAppTransportSecurityRequiresSecureConnection] {
            XCTAssertEqual(ErrorExplainer.explain("x (NSURLErrorDomain \(code))", context: .install).kind, .generic, "\(code)")
        }
        XCTAssertEqual(kind("x (example.com, NSURLErrorDomain \(NSURLErrorServerCertificateUntrusted))"), .networkUnreachable)
        // How snapshots cached by earlier versions read.
        XCTAssertEqual(kind("Error Domain=NSURLErrorDomain Code=-1001 \"요청한 시간이 초과되었습니다.\""), .timedOut)
    }

    /// A folder that was moved said only "couldn't refresh".
    func testAMissingWidgetFolderIsNamedAndLeadsToSettings() {
        for raw in ["not a directory: \(NSHomeDirectory())/Old Downloads",
                    "filesystem access failed for \(NSHomeDirectory())/Old Downloads: No such file or directory"] {
            let explanation = ErrorExplainer.explain(raw)
            XCTAssertEqual(explanation.kind, .fileNotFound("~/Old Downloads"))
            XCTAssertTrue(explanation.fixIsInWidgetSettings)
        }
        // A link or socket that is there: fs.json refuses it.
        XCTAssertEqual(kind("not a regular file: /x/status.json"), .generic)
        XCTAssertNotEqual(kind("exited with code 1: cd: not a directory: notes"), .fileNotFound("notes"))
    }

    func testAnythingElseIsGenericButStillHasAFix() {
        let explanation = ErrorExplainer.explain("script exited unexpectedly")
        XCTAssertEqual(explanation.kind, .generic)
        XCTAssertFalse(explanation.cause.isEmpty)
        XCTAssertFalse(explanation.fix.isEmpty)
    }

    func testEveryExplanationIsOneLine() {
        for raw in [
            "'gh' not found (searched: /usr/bin)", "timed out after 1 ms", "HTTP 500",
            "offline", "not valid JSON", "Permission denied", "exited with code 3", "boom",
        ] {
            let explanation = ErrorExplainer.explain(raw)
            XCTAssertFalse(explanation.cause.contains("\n"), raw)
            XCTAssertFalse(explanation.fix.contains("\n"), raw)
        }
    }

    /// What a script widget's JSON.parse throws in JavaScriptCore and V8.
    func testScriptJSONParseErrorsReadAsUnreadableData() {
        XCTAssertEqual(ErrorExplainer.explain("SyntaxError: Unexpected end of JSON input").kind, .invalidJSON)
        XCTAssertEqual(ErrorExplainer.explain("SyntaxError: Unexpected token } in JSON at position 5").kind, .invalidJSON)
        XCTAssertEqual(ErrorExplainer.explain("SyntaxError: JSON.parse: unexpected character").kind, .invalidJSON)
    }

    // MARK: Contexts

    /// The classification is shared; only the words naming what failed
    /// change, so an install never says "this widget couldn't refresh".
    func testContextsNameWhatFailed() {
        let refresh = ErrorExplainer.explain("boom")
        let install = ErrorExplainer.explain("boom", context: .install)
        let update = ErrorExplainer.explain("boom", context: .update)
        let action = ErrorExplainer.explain("boom", context: .action)
        let save = ErrorExplainer.explain("boom", context: .save)
        XCTAssertEqual(Set([refresh.cause, install.cause, update.cause, action.cause, save.cause]).count, 5)
        XCTAssertFalse(install.cause.lowercased().contains("refresh"))
        XCTAssertEqual(install.kind, .generic)
    }

    func testDownloadHTTPErrorsSpeakOfTheLinkNotTheWidgetsSettings() {
        let install = ErrorExplainer.explain("HTTP 404", context: .install)
        XCTAssertEqual(install.kind, .httpStatus(404))
        XCTAssertFalse(install.fix.contains("Settings"))
        XCTAssertTrue(install.fix.contains("link"))
        XCTAssertTrue(ErrorExplainer.explain("HTTP 503", context: .update).cause.contains("503"))
        XCTAssertEqual(ErrorExplainer.explain("The request timed out.", context: .install).kind, .timedOut)
        XCTAssertFalse(ErrorExplainer.explain("The request timed out.", context: .install).cause.contains("widget"))
    }

    /// Widget-shaped advice ("install the command", "the data format
    /// changed") never reaches an install, an update check or a save.
    func testWidgetAdviceStaysOutOfOtherContexts() {
        for context: ErrorExplainer.Context in [.install, .update, .save] {
            // A save has its own permission wording (its settings file).
            let raws = ["zsh: command not found: gh", "not valid JSON", "exited with code 2"]
                + (context == .save ? [] : ["Permission denied"])
            for raw in raws {
                XCTAssertEqual(ErrorExplainer.explain(raw, context: context).kind, .generic, "\(context) \(raw)")
            }
        }
        XCTAssertEqual(ErrorExplainer.explain("zsh: command not found: gh", context: .refresh).kind, .commandNotFound("gh"))
        XCTAssertEqual(ErrorExplainer.explain("The Internet connection appears to be offline.", context: .save).kind, .generic)
        XCTAssertEqual(ErrorExplainer.explain("The Internet connection appears to be offline.", context: .install).kind, .networkUnreachable)
        XCTAssertEqual(ErrorExplainer.explain("not valid JSON", context: .install).cause,
                       ErrorExplainer.explain("boom", context: .install).cause)
    }

    /// What a workflow sees for a host timeout: the raw message it can
    /// match on, and a `detail` it can show, without milliseconds.
    func testTimeoutFailureKeepsTheRawMessageAndAddsAPlainDetail() throws {
        let failure = try XCTUnwrap(WorkflowSourceFailure.classify(ExecService.ExecError.timeout(ms: 20_000)))
        let value = try XCTUnwrap(ErrorExplainer.describing(failure, language: "en").value.objectValue)
        XCTAssertEqual(value["kind"], .string("timeout"))
        XCTAssertEqual(value["message"], .string("timed out after 20000 ms"))
        XCTAssertEqual(value["timeoutMs"], .number(20_000))
        let detail = try XCTUnwrap(value["detail"]?.stringValue)
        XCTAssertTrue(detail.contains("20 seconds"), detail)
        XCTAssertFalse(detail.contains("ms"), detail)
        XCTAssertEqual(ErrorExplainer.spokenDuration(milliseconds: 20_000, locale: Locale(identifier: "ko")), "20초")
        XCTAssertEqual(ErrorExplainer.spokenDuration(milliseconds: 400, locale: Locale(identifier: "en")), "1 second")
    }

    /// A command's own stderr that happens to say "timed out after … ms" is
    /// the command's words, kept whole: its exit code and markers intact,
    /// and no host timeout detail.
    func testStderrMentioningATimeoutIsLeftAsItIs() throws {
        let stderr = "execution error: Reminders got an error: timed out after 5000 ms (-1712)"
        let failure = try XCTUnwrap(WorkflowSourceFailure.classify(
            ExecService.ExecError.nonZeroExit(code: 1, stderr: stderr)
        ))
        let value = try XCTUnwrap(ErrorExplainer.describing(failure, language: "en").value.objectValue)
        XCTAssertEqual(value["message"], .string(stderr))
        XCTAssertEqual(value["code"], .number(1))
        XCTAssertNil(value["detail"])
        XCTAssertNil(value["timeoutMs"])
    }
}
