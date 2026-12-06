import XCTest
@testable import MenubucketCore

/// Layout rules of bundled cards, checked on the real workflow's view tree:
/// one action layout per card (Bitwarden) and one primary reading per card
/// (Air Quality).
final class WidgetCardLayoutTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func evaluate(
        _ name: String, sources: [String: JSONValue], settings overrides: [String: JSONValue] = [:]
    ) throws -> WorkflowEngine.Output {
        let root = Self.root.appendingPathComponent("widgets/\(name)")
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widget.json")))
        let definition = try WorkflowDefinition.decode(from: Data(contentsOf: root.appendingPathComponent("workflow.json")))
        var settings = manifest.settingsDefaults().objectValue ?? [:]
        for (key, value) in overrides { settings[key] = value }
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: .object(settings),
            widget: .object(["locale": .string("en")])
        )
    }

    private func visible(_ nodes: [UINode]?) -> [UINode] {
        (nodes ?? []).filter { $0.hidden != true && $0.type != "none" }
    }

    private func all(_ node: UINode) -> [UINode] {
        [node] + visible((node.children ?? []) + (node.items ?? [])).flatMap(all)
    }

    private func buttonTitles(_ node: UINode) -> [String] {
        visible(node.children).filter { $0.type == "button" }.compactMap(\.title)
    }

    // MARK: Bitwarden

    private func bitwarden(vault: [String: JSONValue]) throws -> UINode {
        try evaluate("bitwarden", sources: [
            "bw": .object(["installed": .bool(true), "ok": .bool(true), "status": .string("locked")]),
            "vault": .object(vault),
        ]).viewTree
    }

    /// Unlock and Sign Out… share one row, their note under it; no
    /// expanding spacer between the readings and the actions.
    func testBitwardenLockedCardHasOneActionRow() throws {
        let locked = try bitwarden(vault: [
            "state": .string("locked"), "account": .string("signedIn"),
            "server": .string("https://vault.example.com"), "lastSync": .string("2026-11-01T00:00:00Z"),
        ])
        let rows = all(locked).filter { $0.type == "hstack" && visible($0.children).contains { $0.type == "button" } }
        XCTAssertEqual(rows.count, 1, "\(rows.map(buttonTitles))")
        XCTAssertEqual(rows.first.map(buttonTitles), ["Unlock", "Sign Out…"])
        XCTAssertFalse(visible(locked.children).contains { $0.type == "spacer" }, "no dead gap above the actions")
        // An empty vault error used to stay on screen as a blank caption
        // line (`coalesce(x, '')` is null, never ''): the dead gap.
        XCTAssertFalse(all(locked).contains { $0.type == "text" && ($0.text ?? "").isEmpty },
                       "no blank caption line")

        let touch = try bitwarden(vault: [
            "state": .string("locked"), "account": .string("signedIn"),
            "resumable": .bool(true), "biometry": .string("touchID"),
        ])
        let touchRows = all(touch).filter { $0.type == "hstack" && visible($0.children).contains { $0.type == "button" } }
        XCTAssertEqual(touchRows.map(buttonTitles), [["Unlock with Touch ID", "Use Password", "Sign Out…"]])

        let signedOut = try bitwarden(vault: ["state": .string("locked"), "account": .string("signedOut")])
        let signInRows = all(signedOut).filter { $0.type == "hstack" && visible($0.children).contains { $0.type == "button" } }
        XCTAssertEqual(signInRows.map(buttonTitles), [["Sign In"]], "no Sign Out… before signing in")
    }

    // MARK: Air Quality

    /// PM2.5 is the card's one hero reading; PM10 is clearly smaller.
    func testAirQualityHasOnePrimaryReading() throws {
        let tree = try evaluate("air-quality", sources: [
            "air": .object(["current": .object([
                "pm2_5": .number(6), "pm10": .number(9), "us_aqi": .number(47), "european_aqi": .number(46),
                "time": .string("2026-12-07T04:00"),
            ])]),
        ]).viewTree
        let values = all(tree).filter { $0.desktopRole == "value" }
        XCTAssertEqual(values.count, 2)
        let sizes = values.compactMap(\.size)
        XCTAssertEqual(sizes.filter { $0 >= 34 }.count, 1, "one hero: \(sizes)")
        XCTAssertEqual(values.first?.text, "6", "PM2.5 leads")
        XCTAssertLessThanOrEqual(sizes.min() ?? 0, (sizes.max() ?? 0) * 0.65, "the secondary reading reads as secondary")
    }

    // MARK: Quick Shelf

    private func row(_ tree: UINode, _ id: String) -> UINode? {
        all(tree).first { $0.id == id }
    }

    /// A cleared folder or address leaves its row out (no blank row that
    /// opens nothing); an unset label shows the path or address itself,
    /// a dotless intranet host included.
    func testQuickShelfClearedRowsHideAndUnsetLabelsFallBack() throws {
        let cleared = try evaluate("quick-shelf", sources: [:],
                                   settings: ["folderPath": .string(""), "siteURL": .string("")])
        XCTAssertNil(row(cleared.viewTree, "quick-custom-folder"))
        XCTAssertNil(row(cleared.viewTree, "quick-custom-site"))

        let unset = try evaluate("quick-shelf", sources: [:], settings: [
            "folderPath": .string("~/Projects"), "folderName": .string(""),
            "siteURL": .string("http://intranet"), "siteName": .string(""),
        ])
        let folder = try XCTUnwrap(row(unset.viewTree, "quick-custom-folder"))
        XCTAssertTrue(all(folder).contains { $0.text == "~/Projects" })
        let site = try XCTUnwrap(row(unset.viewTree, "quick-custom-site"))
        XCTAssertTrue(all(site).contains { $0.text == "http://intranet" })
        XCTAssertEqual(site.action?.url, "http://intranet")

        let named = try evaluate("quick-shelf", sources: [:], settings: ["siteName": .string("Wiki")])
        XCTAssertTrue(all(try XCTUnwrap(row(named.viewTree, "quick-custom-site"))).contains { $0.text == "Wiki" })
    }

    // MARK: coalesce(x, '') is null, never ''

    /// `coalesce` skips empty strings, so `coalesce(x, '')` with nothing in
    /// x is null: compared with '' it is never equal. That hid nothing in
    /// Bitwarden (the dead gap), kept cleared Quick Shelf rows and more.
    func testCoalesceWithEmptyFallbackIsNull() throws {
        let definition = try WorkflowDefinition.decode(from: Data(#"""
        {"schemaVersion": 1, "kind": "workflow", "sources": {},
         "transforms": {"bare": {"use": "assign", "from": "eq(coalesce(settings.x, ''), '')"},
                        "wrapped": {"use": "assign", "from": "eq(string(coalesce(settings.x, '')), '')"}},
         "view": {"type": "text", "text": "${string(transforms.bare)} ${string(transforms.wrapped)}"}}
        """#.utf8))
        let output = try WorkflowEngine.evaluate(definition, sources: [:], settings: .object([:]))
        XCTAssertEqual(output.viewTree.text, "false true")
    }

    /// No bundled workflow compares `coalesce(…, '')` with '' unwrapped,
    /// directly or through a transform that is only that.
    func testNoBundledWorkflowComparesBareCoalesceWithEmpty() throws {
        let direct = try NSRegularExpression(pattern: #"\b(eq|ne)\(coalesce\(([^()]|\([^()]*\))*?, ''\), ''\)"#)
        var offenders: [String] = []
        for folder in ["widgets", "examples"] {
            let base = Self.root.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: base.path) {
                let url = base.appendingPathComponent(name).appendingPathComponent("workflow.json")
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let range = NSRange(text.startIndex..., in: text)
                for match in direct.matches(in: text, range: range) {
                    offenders.append("\(folder)/\(name): \((text as NSString).substring(with: match.range))")
                }
                guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                      let transforms = object["transforms"] as? [String: Any] else { continue }
                for (key, value) in transforms {
                    guard let from = (value as? [String: Any])?["from"] as? String,
                          from.hasPrefix("coalesce("), from.hasSuffix(", '')") else { continue }
                    for op in ["eq", "ne"] where text.contains("\(op)(transforms.\(key), '')") {
                        offenders.append("\(folder)/\(name): transforms.\(key) = \(from)")
                    }
                }
            }
        }
        XCTAssertEqual(offenders, [], "wrap it: eq(string(coalesce(x, '')), '')")
    }
}
