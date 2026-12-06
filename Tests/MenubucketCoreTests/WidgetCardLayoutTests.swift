import XCTest
@testable import MenubucketCore

/// Layout rules of bundled cards, checked on the real workflow's view tree:
/// one action layout per card (Bitwarden) and one primary reading per card
/// (Air Quality).
final class WidgetCardLayoutTests: XCTestCase {
    private func evaluate(_ name: String, sources: [String: JSONValue]) throws -> WorkflowEngine.Output {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/\(name)")
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widget.json")))
        let definition = try WorkflowDefinition.decode(from: Data(contentsOf: root.appendingPathComponent("workflow.json")))
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: manifest.settingsDefaults(),
            widget: .object(["locale": .string("en")])
        )
    }

    private func visible(_ nodes: [UINode]?) -> [UINode] {
        (nodes ?? []).filter { $0.hidden != true && $0.type != "none" }
    }

    private func all(_ node: UINode) -> [UINode] {
        [node] + visible(node.children).flatMap(all)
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
}
