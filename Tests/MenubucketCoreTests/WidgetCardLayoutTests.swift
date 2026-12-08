import XCTest
@testable import MenubucketCore

/// Layout rules of bundled cards, checked on the real workflow's view tree:
/// one action layout per card (Bitwarden) and one primary reading per card
/// (Air Quality).
final class WidgetCardLayoutTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func evaluate(
        _ name: String, sources: [String: JSONValue], settings overrides: [String: JSONValue] = [:],
        locale: String = "en"
    ) throws -> WorkflowEngine.Output {
        let root = Self.root.appendingPathComponent("widgets/\(name)")
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widget.json")))
        let definition = try WorkflowDefinition.decode(from: Data(contentsOf: root.appendingPathComponent("workflow.json")))
        var settings = manifest.settingsDefaults().objectValue ?? [:]
        for (key, value) in overrides { settings[key] = value }
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: .object(settings),
            widget: .object(["locale": .string(locale)])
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

    /// The note under the actions is shown, and VoiceOver reads it there,
    /// once: Unlock carries no hint repeating it. And the card leads with
    /// its own "Locked" title: no big hero saying it again above.
    func testBitwardenSaysUnlocksNoteOnce() throws {
        let locked = try bitwarden(vault: ["state": .string("locked"), "account": .string("signedIn")])
        let unlock = try XCTUnwrap(all(locked).first { $0.type == "button" && $0.title == "Unlock" })
        let note = "BarShelf asks for your master password and keeps only the session."
        XCTAssertNil(unlock.accessibility?.hint, "the caption right after says it")
        XCTAssertNil(unlock.accessibility, "its title names it")
        XCTAssertEqual(all(locked).filter { $0.type == "text" && $0.text == note }.count, 1, "shown under the row")

        let touch = try bitwarden(vault: [
            "state": .string("locked"), "account": .string("signedIn"),
            "resumable": .bool(true), "biometry": .string("touchID"),
        ])
        let touchUnlock = try XCTUnwrap(all(touch).first { $0.type == "button" && $0.title == "Unlock with Touch ID" })
        XCTAssertNil(touchUnlock.accessibility?.hint)
        XCTAssertTrue(all(touch).contains {
            $0.type == "text" && $0.text == "Unlocking happens in BarShelf's own prompt. This widget never sees a password."
        })

        let manifest = try Manifest.decode(from: Data(contentsOf: Self.root.appendingPathComponent("widgets/bitwarden/widget.json")))
        XCTAssertEqual(manifest.statusItem?.popoverHero, false, "the card's title already says Locked")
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

    private func airQuality(pm25: Double, pm10: Double) throws -> UINode {
        try evaluate("air-quality", sources: [
            "air": .object(["current": .object([
                "pm2_5": .number(pm25), "pm10": .number(pm10), "us_aqi": .number(47), "european_aqi": .number(46),
                "time": .string("2026-12-07T04:00"),
            ])]),
        ]).viewTree
    }

    /// Both captions sit at the bottom of their columns, on one baseline.
    /// Each value says its own grade once, under it: no badge saying
    /// PM2.5's again, and the desktop widget's items keep their grades.
    func testAirQualityCaptionsShareABaselineAndEachSayItsGrade() throws {
        let good = try airQuality(pm25: 6, pm10: 9)
        let row = try XCTUnwrap(all(good).first { node in
            node.type == "hstack" && visible(node.children).filter { $0.desktopRole == "item" }.count == 2
        })
        XCTAssertEqual(row.alignment, "bottom", "the columns' last lines line up")
        let columns = visible(row.children).filter { $0.desktopRole == "item" }
        for column in columns {
            let last = try XCTUnwrap(visible(column.children).last)
            XCTAssertTrue(all(last).allSatisfy { $0.size == nil }, "each column ends on its caption line")
            XCTAssertTrue(all(last).contains { $0.desktopRole == "title" })
        }
        XCTAssertFalse(all(good).contains { $0.type == "badge" }, "the grade is said under its value")

        let mixed = try airQuality(pm25: 6, pm10: 45)
        let details = all(mixed).filter { $0.desktopRole == "detail" }.compactMap(\.text)
        XCTAssertEqual(details, ["µg/m³ · Good", "µg/m³ · Moderate"])
        let items = columns.map { SharedShelf.authorRoles(in: $0) }
        XCTAssertEqual(items.map { $0["detail"] }, ["µg/m³ · Good", "µg/m³ · Good"], "the desktop shows each grade")

        // VoiceOver: the place, then each reading's name before its number.
        XCTAssertEqual(mixed.accessibilityLabel, "Seoul, PM2.5 6 µg/m³ Good, PM10 45 µg/m³ Moderate")
    }

    // MARK: World Clock

    /// The bundled cities read in Korean on a Korean card, menu bar
    /// included; a name the person typed stays as typed.
    func testWorldClockNamesTheBundledCitiesInKorean() throws {
        let zone: JSONValue = .object([
            "time": .string("09:30"), "hour": .number(109), "ymd": .number(20261207), "wd": .number(1),
            "off": .string("+0900"),
        ])
        let clock: [String: JSONValue] = ["clock": .object([
            "local": zone, "z1": zone, "z2": zone, "z3": zone, "z4": zone, "z5": .null,
        ])]
        func labels(_ output: WorkflowEngine.Output) -> [String] {
            all(output.viewTree).compactMap(\.text).filter { !$0.contains(":") && !$0.contains("·") }
        }
        let ko = try evaluate("world-clock", sources: clock, locale: "ko")
        let koLabels = labels(ko)
        for city in ["서울", "샌프란시스코", "뉴욕", "런던"] {
            XCTAssertTrue(koLabels.contains(city), "\(city) in \(koLabels)")
        }
        XCTAssertEqual(ko.statusPrefix, "샌프란시스코", "the menu bar's city too")

        let en = try evaluate("world-clock", sources: clock)
        XCTAssertTrue(labels(en).contains("Seoul"))

        let typed = try evaluate("world-clock", sources: clock, settings: ["label1": .string("Home")], locale: "ko")
        XCTAssertTrue(labels(typed).contains("Home"))

        // "Seoul" kept as the name of another zone is the person's word.
        let moved = try evaluate("world-clock", sources: clock, settings: ["zone1": .string("Asia/Tokyo")], locale: "ko")
        XCTAssertTrue(labels(moved).contains("Seoul"), "\(labels(moved))")
        XCTAssertFalse(labels(moved).contains("서울"))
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
