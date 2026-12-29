import XCTest
@testable import MenubucketCore

/// A plugin's `<xbar.var>` lines as the widget's settings, and those settings
/// as the plugin's environment.
final class XbarPluginVariablesTests: XCTestCase {
    private func variables(_ lines: String...) -> [Manifest.Setting] {
        XbarPlugin.variables(script: lines.map { "# <xbar.var>\($0)</xbar.var>" }.joined(separator: "\n"))
    }

    func testEachKindBecomesASetting() {
        let settings = variables(
            #"string(VAR_HOME_STATION="WIM"): Your home station code"#,
            #"number(VAR_RESULTS=5): Results per topic (1-10)."#,
            #"boolean(SHOW=true): Show it"#,
            #"select(VAR_UNIT="C"): Temperature unit. [C, F]"#,
            #"string(USERNAME): Your username"#)
        XCTAssertEqual(settings.map(\.key), ["VAR_HOME_STATION", "VAR_RESULTS", "SHOW", "VAR_UNIT", "USERNAME"])
        XCTAssertEqual(settings.map(\.type), ["string", "number", "boolean", "enum", "string"])
        XCTAssertEqual(settings.map(\.defaultValue), [.string("WIM"), .number(5), .bool(true), .string("C"), nil])
        XCTAssertEqual(settings[3].options, ["C", "F"])
        XCTAssertEqual(settings[3].title, "Temperature unit")
        XCTAssertEqual(settings[1].title, "Results per topic (1-10)")
    }

    func testLongDescriptionGoesUnderAReadableName() {
        let setting = variables(#"string(VAR_TARGET="a.b"): The fully qualified domain name or IP address to check"#)[0]
        XCTAssertEqual(setting.title, "Target")
        XCTAssertEqual(setting.hint, "The fully qualified domain name or IP address to check")
    }

    func testCredentialsAreSecretsWithoutADefault() {
        for name in ["VAR_GITHUB_TOKEN", "API_KEY", "USERTOKEN", "IMAP_PASS", "VAR_CLIENT_SECRET", "password",
                     "SSH_PASSPHRASE", "TOKEN_1", "API_KEY2", "AWS_ACCESSKEY", "BASIC_AUTH", "CREDENTIALS", "VAR_PIN", "DB_PW",
                     "WEBHOOK_URL", "SLACK_WEBHOOK", "API_TOKENS", "API_KEYS", "SECRETS", "SECRETKEY", "AUTHKEY", "DBPASS",
                     "githubPat"] {
            let setting = variables("string(\(name)=\"password\"): x")[0]
            XCTAssertEqual(setting.type, "secret", name)
            XCTAssertNil(setting.defaultValue, name)
        }
        for name in ["KEYFILE", "OA_KEYWORDS", "KEYCHAIN_SERVICE", "PASSES", "KEY_FILE", "TOKEN_NAME", "AUTHOR", "PINNED",
                     "SPINNER", "API_URL", "SORT_KEY", "PIN_TO_TOP", "AUTH_ENABLED", "WEBHOOK_PORT", "BYPASS", "VAR_LASTPASS_EMAIL"] {
            XCTAssertEqual(variables("string(\(name)=\"x\"): x")[0].type, "string", name)
        }
    }

    func testNamesTheSystemUsesAreLeftOut() {
        let lines = ["PATH", "HOME", "DYLD_INSERT_LIBRARIES", "LC_ALL", "BARSHELF", "XBARDarkMode", "BASH_ENV"]
            .map { "# <xbar.var>string(\($0)=\"x\"): x</xbar.var>" }.joined(separator: "\n")
        XCTAssertEqual(XbarPlugin.variables(script: lines), [])
        // Nor from a hand-written widget.json.
        XCTAssertEqual(XbarPlugin.environment(
            settings: [.init(key: "PATH", type: "string")], values: ["PATH": .string("/tmp")], secret: { _ in nil }), [:])
    }

    func testShellTextRepeatsAndBrokenLines() {
        let settings = variables(#"string(FILE="$HOME/.otp"): File"#, #"string(FILE="b"): Again"#, "string(: x", "list(A=1): x")
        XCTAssertEqual(settings.map(\.key), ["FILE"])
        XCTAssertNil(settings[0].defaultValue, "BarShelf does not read $HOME; the plugin does")
        XCTAssertEqual(XbarPlugin.variables(script: (0..<60).map { "<xbar.var>number(V\($0)=1): x</xbar.var>" }.joined(separator: "\n")).count,
                       XbarPlugin.maxVariables)
    }

    func testANumberTypedToGetInIsASecret() {
        XCTAssertEqual(variables("number(VAR_PIN=1234): x", "number(MAX_TOKENS=5): x").map(\.type), ["secret", "number"])
    }

    func testADefaultMayHoldParentheses() {
        let settings = variables(#"string(FORMAT="%d (%s)"): Format (short)"#, #"string(A = 'it"s' ) : A"#, "string(B=x): B", "string(C=\"open): C")
        XCTAssertEqual(settings.map(\.defaultValue), [.string("%d (%s)"), .string("it\"s"), .string("x"), .string("\"open")])
        XCTAssertEqual(settings.map(\.title), ["Format (short)", "A", "B", "C"])
    }

    /// Text made to be slow to read: it is read before anyone allowed it.
    func testHostileTextIsReadQuickly() {
        let n = 64 * 1024
        let spaces = String(repeating: " ", count: 900)
        let texts = [
            "<xbar.var>string(A=" + String(repeating: " ", count: n),
            String(repeating: "<xbar.var>", count: n / 10),
            String(repeating: "<xbar.a>", count: n / 8),
            String(repeating: "<xbar.var>string(A=\(spaces)</xbar.var>\n", count: n / 940),
            String(repeating: "<xbar.var>select(A=\"\"): \(String(repeating: "[", count: 900))</xbar.var>\n", count: n / 940),
            String(repeating: "<xbar.var>string(A=" + String(repeating: "\" ", count: 450) + "</xbar.var>\n", count: n / 940),
        ]
        let start = Date()
        for text in texts {
            _ = XbarPlugin.variables(script: text)
            _ = XbarPlugin.metadata(script: text)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    /// What a plugin with a password reads is kept off the disk.
    func testAPluginWithASecretIsSensitive() throws {
        for (name, sensitive) in [("API_TOKEN", true), ("CITY", nil)] as [(String, Bool?)] {
            let session = try HeadlessInstaller.fetchSession(
                pluginData: Data("#!/bin/sh\n# <xbar.var>string(\(name)=\"\"): x</xbar.var>\n".utf8), fileName: "a.sh",
                source: try WidgetInstallSource.parse("https://github.com/a/b/blob/main/a.sh"))
            defer { session.cleanup() }
            XCTAssertEqual(session.candidates.first?.manifest.permissions?.exec?.first?.sensitiveOutput, sensitive, name)
        }
        let error = ExecService.ExecError.nonZeroExit(code: 3, stderr: "bad token s3cret")
        XCTAssertEqual(ErrorText.withoutOutput(for: error), "exited with code 3")
    }

    func testASecretComesOnlyFromTheKeychain() {
        let settings = variables("string(API_KEY=\"\"): Key", "string(CITY=\"\"): City")
        let values: [String: JSONValue] = ["API_KEY": .string("from settings"), "CITY": .string("")]
        XCTAssertEqual(XbarPlugin.environment(settings: settings, values: values, secret: { _ in nil }), ["CITY": ""])
        XCTAssertEqual(XbarPlugin.environment(settings: settings, values: values, secret: { $0 == "API_KEY" ? "k" : nil }),
                       ["CITY": "", "API_KEY": "k"])
    }

    /// Installed as a widget, then run with what its settings make.
    func testThePluginReadsItsSettings() async throws {
        let source = try WidgetInstallSource.parse("https://github.com/a/b/blob/main/hello.1h.sh")
        let session = try HeadlessInstaller.fetchSession(pluginData: Data("""
        #!/bin/sh
        # <xbar.var>string(VAR_NAME="World"): Name</xbar.var>
        # <xbar.var>number(VAR_COUNT=2): Count</xbar.var>
        # <xbar.var>boolean(VAR_LOUD=false): Loud</xbar.var>
        # <xbar.var>string(VAR_TOKEN=""): Token</xbar.var>
        echo "$VAR_NAME $VAR_COUNT $VAR_LOUD $VAR_TOKEN"
        """.utf8), fileName: "hello.1h.sh", source: source)
        defer { session.cleanup() }
        let candidate = try XCTUnwrap(session.candidates.first)
        XCTAssertEqual(candidate.manifest.minHostVersion, "0.7.56", "an older BarShelf would not pass the settings on")
        var values = candidate.manifest.settingsDefaults().objectValue ?? [:]
        values["VAR_NAME"] = .string("a b; $(id)")
        let result = await ExecService().run(
            command: try XCTUnwrap(candidate.manifest.source?.command), discover: nil, timeoutMs: 10_000,
            workingDirectory: candidate.sourceDirectory,
            extraEnvironment: XbarPlugin.environment(
                settings: candidate.manifest.settings ?? [], values: values, secret: { _ in "s3" }))
        XCTAssertEqual(String(decoding: try result.get(), as: UTF8.self), "a b; $(id) 2 false s3\n")
    }
}
