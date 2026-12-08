import XCTest
@testable import MenubucketCore

final class WorkflowEngineTests: XCTestCase {
    private func definition(_ json: String) throws -> WorkflowDefinition {
        try WorkflowDefinition.decode(from: Data(json.utf8))
    }

    private let nowMs: Double = 1_783_442_400_000

    func testStatusMetricsResolveTemplatesIncludingBooleanActivity() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "text": "network" },
          "status": { "metrics": [
            { "label": "↓", "value": "${settings.down}",
              "active": "${gt(settings.down, 0)}",
              "accessibilityLabel": "Download ${settings.down}" },
            { "label": "↑", "value": "${settings.up}",
              "active": false, "tint": "secondary" }
          ] } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: [:], settings: .object([
                "down": .number(12), "up": .number(0)
            ]), nowMs: nowMs
        )
        XCTAssertEqual(output.statusMetrics, [
            StatusMetric(label: "↓", value: "12", active: true, accessibilityLabel: "Download 12"),
            StatusMetric(label: "↑", value: "0", tint: "secondary", active: false)
        ])

        let unsafePrecision = try definition("""
        { "schemaVersion": 1, "sources": {}, "view": { "type": "text", "text": "ok" },
          "status": { "metrics": [
            { "precision": 1.5 }, { "precision": 1e100 },
            { "precision": "nan" }, { "precision": "2" }
          ], "presentation": { "precision": "infinity" } } }
        """)
        let guarded = try WorkflowEngine.evaluate(unsafePrecision, sources: [:], settings: .object([:]))
        XCTAssertEqual(guarded.statusMetrics?.map(\.precision), [nil, nil, nil, 2])
        XCTAssertNil(guarded.statusPresentation?.precision)
    }

    func testSourceParamsInterpolateSettingsWithTypes() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "files": { "use": "fs.directory",
            "with": { "path": "${settings.folder}", "limit": "${settings.limit}",
                      "label": "dir: ${settings.folder}!" } } },
          "view": { "type": "divider" } }
        """)
        let params = try WorkflowEngine.resolvedSourceParams(
            def,
            settings: .object(["folder": .string("~/Downloads"), "limit": .number(12)])
        )
        let with = try XCTUnwrap(params["files"]?.objectValue)
        XCTAssertEqual(with["path"], .string("~/Downloads"))
        XCTAssertEqual(with["limit"], .number(12)) // whole-string expr keeps type
        XCTAssertEqual(with["label"], .string("dir: ~/Downloads!")) // concat → string
    }

    func testTransformChainSortFilterLimit() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "s": { "use": "exec" } },
          "transforms": {
            "kept":   { "use": "filter", "from": "$.sources.s.items", "with": { "field": "ext", "equals": "png" } },
            "sorted": { "use": "sort",   "from": "$.transforms.kept", "with": { "by": "size", "direction": "descending" } },
            "top":    { "use": "limit",  "from": "$.transforms.sorted", "with": { "count": 2 } }
          },
          "view": { "type": "list", "items": { "forEach": "$.transforms.top", "as": "f",
                    "template": { "type": "text", "id": "${f.name}", "text": "${f.name} (${f.size})" } } } }
        """)
        let items: JSONValue = .array([
            .object(["name": .string("a"), "ext": .string("png"), "size": .number(10)]),
            .object(["name": .string("b"), "ext": .string("txt"), "size": .number(99)]),
            .object(["name": .string("c"), "ext": .string("png"), "size": .number(30)]),
            .object(["name": .string("d"), "ext": .string("png"), "size": .number(20)]),
        ])
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["items": items])], settings: .object([:]), nowMs: nowMs
        )
        XCTAssertEqual(output.expandedItemCount, 2)
        let texts = output.viewTree.items?.compactMap(\.text)
        XCTAssertEqual(texts, ["c (30)", "d (20)"]) // filtered txt out, sorted desc, limit 2
        XCTAssertFalse(output.usedEmpty)
    }

    func testEmptyNodeSubstitutedWhenNoItems() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "s": { "use": "exec" } },
          "view": { "type": "list", "items": { "forEach": "$.sources.s.items", "as": "f",
                    "template": { "type": "text", "text": "${f.name}" } } },
          "empty": { "type": "empty", "title": "No files", "subtitle": "none" },
          "status": { "tooltip": "${count(sources.s.items)} items" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["items": .array([])])], settings: .object([:]), nowMs: nowMs
        )
        XCTAssertTrue(output.usedEmpty)
        XCTAssertEqual(output.viewTree.type, "empty")
        XCTAssertEqual(output.viewTree.title, "No files")
        XCTAssertEqual(output.statusTooltip, "0 items")
    }

    func testBuiltinFunctions() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "s": { "use": "exec" } },
          "view": { "type": "vstack", "children": [
            { "type": "text", "id": "base",  "text": "${file.basename(settings.folder)}" },
            { "type": "text", "id": "ext",   "text": "${file.extension(settings.folder)}" },
            { "type": "text", "id": "rel",   "text": "${date.relative(settings.past)}" },
            { "type": "text", "id": "trunc", "text": "${text.truncate(settings.long, 4)}" },
            { "type": "text", "id": "coal",  "text": "${coalesce(settings.missing, settings.folder)}" }
          ] } }
        """)
        let output = try WorkflowEngine.evaluate(
            def,
            sources: ["s": .null],
            settings: .object([
                "folder": .string("/tmp/shots/image.png"),
                "past": .number(nowMs - 3 * 60_000),
                "long": .string("abcdefgh"),
                "missing": .null,
            ]),
            nowMs: nowMs
        )
        let texts = output.viewTree.children?.compactMap(\.text)
        XCTAssertEqual(texts, ["image.png", "png", "3m ago", "abcd…", "/tmp/shots/image.png"])
    }

    func testErrorsAreSpecific() throws {
        let cyclic = try definition("""
        { "schemaVersion": 1, "sources": {},
          "transforms": { "a": { "use": "assign", "from": "$.transforms.b" },
                          "b": { "use": "assign", "from": "$.transforms.a" } },
          "view": { "type": "text", "text": "${transforms.a}" } }
        """)
        XCTAssertThrowsError(
            try WorkflowEngine.evaluate(cyclic, sources: [:], settings: .object([:]))
        ) { error in
            guard case WorkflowError.transformCycle = error else {
                return XCTFail("expected transformCycle, got \(error)")
            }
        }

        let badFunction = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "text": "${eval(settings.x)}" } }
        """)
        XCTAssertThrowsError(
            try WorkflowEngine.evaluate(badFunction, sources: [:], settings: .object([:]))
        ) { error in
            guard case WorkflowError.unknownFunction("eval") = error else {
                return XCTFail("expected unknownFunction, got \(error)")
            }
        }
    }

    // MARK: - Hardening: numeric overflow must not trap the host

    func testTruncateLimitOutOfIntRangeDoesNotCrash() throws {
        // `Double("1e400")` is +∞ and `1e19` is a representable Double that
        // exceeds Int.max — both used to trap in `Int(_:)`.
        for literal in ["1e400", "1e19", "-1e400"] {
            let def = try definition("""
            { "schemaVersion": 1, "sources": {},
              "view": { "type": "text", "id": "t", "text": "${text.truncate(settings.s, \(literal))}" } }
            """)
            let output = try WorkflowEngine.evaluate(
                def, sources: [:], settings: .object(["s": .string("hello")]), nowMs: nowMs
            )
            // A non-positive/huge limit leaves the string untouched.
            XCTAssertEqual(output.viewTree.text, "hello", "literal \(literal)")
        }
    }

    func testTextReplaceIsLiteralAndIgnoresAnEmptyFind() throws {
        let cases: [(String, String)] = [
            ("text.replace(settings.s, 'a.b', 'X')", "X-aXb-X"),
            ("text.replace(settings.s, '', 'X')", "a.b-aXb-a.b"),
            ("text.replace(settings.s, 'a.b', '')", "-aXb-"),
            ("text.replace(null, 'a', 'b')", ""),
        ]
        for (expression, expected) in cases {
            let def = try definition("""
            { "schemaVersion": 1, "sources": {},
              "view": { "type": "text", "id": "t", "text": "${\(expression)}" } }
            """)
            let output = try WorkflowEngine.evaluate(
                def, sources: [:], settings: .object(["s": .string("a.b-aXb-a.b")]), nowMs: nowMs
            )
            XCTAssertEqual(output.viewTree.text, expected, expression)
        }
    }

    func testLimitTransformCountOutOfIntRangeDoesNotCrash() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "s": { "use": "exec" } },
          "transforms": { "top": { "use": "limit", "from": "$.sources.s.items", "with": { "count": "${1e19}" } } },
          "view": { "type": "list", "items": { "forEach": "$.transforms.top", "as": "f",
                    "template": { "type": "text", "text": "${f.n}" } } } }
        """)
        let items: JSONValue = .array([.object(["n": .string("a")]), .object(["n": .string("b")])])
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["items": items])], settings: .object([:]), nowMs: nowMs
        )
        XCTAssertEqual(output.expandedItemCount, 2) // clamped to Int.max → keeps all
    }

    func testDateAndDurationFunctions() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t", "text": "${concat(date.ms('2026-11-10T02:19:15Z'), '|', date.ms('2026-11-10T02:19:15.250Z'), '|', date.ms('nope'), '|', date.ms(5), '|', date.ms(null), '|', duration.short(3930), '|', duration.short(720), '|', duration.short(40.4), '|', duration.short(-5), '|', duration.short('x'), '|', date.clock('x'))}" } }
        """)
        let output = try WorkflowEngine.evaluate(def, sources: [:], settings: .object([:]), nowMs: nowMs)
        XCTAssertEqual(output.viewTree.text, "1794277155000|1794277155250||5||1:05|12m|40s|0s||")
    }

    func testDateClockIsLocalHoursAndMinutes() throws {
        var components = DateComponents()
        components.year = 2026; components.month = 11; components.day = 10
        components.hour = 7; components.minute = 5
        let ms = try XCTUnwrap(Calendar.current.date(from: components)).timeIntervalSince1970 * 1000
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t", "text": "${date.clock(\(ms))}" } }
        """)
        XCTAssertEqual(try WorkflowEngine.evaluate(def, sources: [:], settings: .object([:]), nowMs: nowMs).viewTree.text, "07:05")
    }

    /// `template` returns its expanded `with`, so a workflow can build an
    /// object, including a mapped list, which `assign` cannot.
    func testTemplateTransformBuildsObjects() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "transforms": {
            "o": { "use": "template", "with": {
              "n": "${add(1, 2)}",
              "rows": { "forEach": "$.sources.s.items", "as": "i", "template": { "id": "${concat('r', i.k)}" } } } } },
          "view": { "type": "text", "id": "t", "text": "${concat(transforms.o.n, transforms.o.rows.1.id)}" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["items": .array([.object(["k": .string("a")]), .object(["k": .string("b")])])])],
            settings: .object([:]), nowMs: nowMs)
        XCTAssertEqual(output.viewTree.text, "3rb")
    }

    func testDateRelativeWithHugeNegativeDoesNotCrash() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t", "text": "${date.relative(-1e300)}" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: [:], settings: .object([:]), nowMs: nowMs
        )
        XCTAssertNotNil(output.viewTree.text) // finite string, no trap
    }

    /// `date.relative` speaks the card's language (`widget.locale`), so a
    /// Korean card no longer shows "5h ago".
    func testDateRelativeFollowsTheWidgetLocale() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t",
            "text": "${concat(date.relative(sub(now(), 5000)), '|', date.relative(sub(now(), 300000)), '|', date.relative(sub(now(), 18000000)), '|', date.relative(sub(now(), 1728000000)))}" } }
        """)
        func rendered(_ locale: String?) throws -> String? {
            let widget: JSONValue = locale.map { .object(["locale": .string($0)]) } ?? .object([:])
            return try WorkflowEngine.evaluate(
                def, sources: [:], settings: .object([:]), widget: widget, nowMs: nowMs
            ).viewTree.text
        }
        XCTAssertEqual(try rendered("ko"), "방금|5분 전|5시간 전|20일 전")
        XCTAssertEqual(try rendered("ko-KR"), "방금|5분 전|5시간 전|20일 전")
        XCTAssertEqual(try rendered("en"), "just now|5m ago|5h ago|20d ago")
        XCTAssertEqual(try rendered(nil), "just now|5m ago|5h ago|20d ago", "no locale stays English")
        XCTAssertEqual(try rendered("de"), "just now|5m ago|5h ago|20d ago", "a locale BarShelf has no translation for")
        XCTAssertEqual(try rendered("kok"), "just now|5m ago|5h ago|20d ago", "Konkani is not Korean")
    }

    func testDeeplyNestedExpressionThrowsInsteadOfOverflow() throws {
        // 400 levels of nesting exceeds maxDepth (256) → thrown error, not crash.
        let expr = String(repeating: "count(", count: 400) + "settings.x"
            + String(repeating: ")", count: 400)
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t", "text": "${\(expr)}" } }
        """)
        XCTAssertThrowsError(
            try WorkflowEngine.evaluate(def, sources: [:], settings: .object(["x": .array([])]), nowMs: nowMs)
        ) { error in
            guard case WorkflowError.badExpression = error else {
                return XCTFail("expected badExpression for over-deep nesting, got \(error)")
            }
        }
    }

    func testForEachScopeAndDragActionInterpolation() throws {
        let def = try definition("""
        { "schemaVersion": 1,
          "sources": { "s": { "use": "exec" } },
          "view": { "type": "list", "items": { "forEach": "$.sources.s.items", "as": "f",
            "template": { "type": "hstack", "id": "file-${f.path}",
                          "drag": { "filePath": "${f.path}" },
                          "action": { "type": "openFile", "path": "${f.path}" },
                          "children": [ { "type": "text", "text": "${f.name}" } ] } } } }
        """)
        let output = try WorkflowEngine.evaluate(
            def,
            sources: ["s": .object(["items": .array([
                .object(["path": .string("/tmp/a.txt"), "name": .string("a.txt")]),
            ])])],
            settings: .object([:]),
            nowMs: nowMs
        )
        let row = try XCTUnwrap(output.viewTree.items?.first)
        XCTAssertEqual(row.id, "file-/tmp/a.txt")
        XCTAssertEqual(row.drag?.filePath, "/tmp/a.txt")
        XCTAssertEqual(row.action?.path, "/tmp/a.txt")
    }

    // MARK: - Persistence: storage read + store writes

    func testStorageSnapshotReadableAsRoot() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "id": "t", "text": "seen ${coalesce(storage.count, 0)} times" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: [:], settings: .object([:]),
            storage: .object(["count": .number(7)]), nowMs: nowMs
        )
        XCTAssertEqual(output.viewTree.text, "seen 7 times")
    }

    func testStoreBlockProducesWritesWithTtl() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": { "s": { "use": "exec" } },
          "view": { "type": "text", "text": "${string(sources.s.n)}" },
          "store": {
            "count":  { "value": "${add(coalesce(storage.count, 0), 1)}" },
            "cached": { "value": "${sources.s.n}", "ttlSec": 60 }
          } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["n": .number(42)])], settings: .object([:]),
            storage: .object(["count": .number(4)]), nowMs: nowMs
        )
        // Deterministic (sorted-key) order: "cached" then "count".
        XCTAssertEqual(output.writes.map(\.key), ["cached", "count"])
        let byKey = Dictionary(uniqueKeysWithValues: output.writes.map { ($0.key, $0) })
        XCTAssertEqual(byKey["count"]?.value, .number(5))   // incremented from prior snapshot
        XCTAssertNil(byKey["count"]?.ttlMs)
        XCTAssertEqual(byKey["cached"]?.value, .number(42)) // whole-string expr keeps number type
        XCTAssertEqual(byKey["cached"]?.ttlMs, 60_000)      // ttlSec → ms
    }

    // MARK: - Logic: conditions, comparison, arithmetic, string literals

    func testLogicComparisonAndArithmeticFunctions() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": { "s": { "use": "exec" } },
          "view": { "type": "vstack", "children": [
            { "type": "text", "id": "if",   "text": "${if(eq(sources.s.status, 'ok'), 'good', 'bad')}" },
            { "type": "text", "id": "gt",   "text": "${string(gt(sources.s.n, 10))}" },
            { "type": "text", "id": "math", "text": "${string(add(mul(sources.s.n, 2), 1))}" },
            { "type": "text", "id": "and",  "text": "${string(and(true, gt(sources.s.n, 3)))}" },
            { "type": "text", "id": "def",  "text": "${default(sources.s.missing, 'fallback')}" },
            { "type": "text", "id": "has",  "text": "${string(contains(sources.s.status, 'o'))}" }
          ] } }
        """)
        let output = try WorkflowEngine.evaluate(
            def,
            sources: ["s": .object(["status": .string("ok"), "n": .number(21)])],
            settings: .object([:]), nowMs: nowMs
        )
        let texts = output.viewTree.children?.compactMap(\.text)
        XCTAssertEqual(texts, ["good", "true", "43", "true", "fallback", "true"])
    }

    func testArithmeticCoercesNumericStrings() throws {
        // CLI output often arrives as strings; add()/gt() should still work.
        let def = try definition("""
        { "schemaVersion": 1, "sources": { "s": { "use": "exec" } },
          "view": { "type": "text", "id": "t", "text": "${string(add(sources.s.a, sources.s.b))}" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["a": .string("40"), "b": .string("2")])],
            settings: .object([:]), nowMs: nowMs
        )
        XCTAssertEqual(output.viewTree.text, "42")
    }

    // MARK: - Conditional switch node (view modes)

    func testSwitchSelectsMatchingCase() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": {},
          "view": { "switch": "${settings.mode}",
            "cases": {
              "grid": { "type": "grid", "id": "g", "items": [] },
              "list": { "type": "list", "id": "l", "items": [] }
            },
            "default": { "type": "text", "text": "none" } } }
        """)
        let grid = try WorkflowEngine.evaluate(def, sources: [:], settings: .object(["mode": .string("grid")]))
        XCTAssertEqual(grid.viewTree.type, "grid")
        let list = try WorkflowEngine.evaluate(def, sources: [:], settings: .object(["mode": .string("list")]))
        XCTAssertEqual(list.viewTree.type, "list")
        let fallback = try WorkflowEngine.evaluate(def, sources: [:], settings: .object(["mode": .string("???")]))
        XCTAssertEqual(fallback.viewTree.text, "none")
    }

    func testSwitchDoesNotExpandUnmatchedBranch() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": { "s": { "use": "exec" } },
          "view": { "switch": "on",
            "cases": {
              "on":  { "type": "text", "text": "on" },
              "off": { "type": "list", "items": { "forEach": "$.sources.s.items", "as": "x",
                        "template": { "type": "text", "text": "${x}" } } }
            } } }
        """)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["s": .object(["items": .array([.string("a"), .string("b")])])],
            settings: .object([:])
        )
        XCTAssertEqual(output.viewTree.text, "on")
        XCTAssertEqual(output.expandedItemCount, 0) // the off-branch forEach never ran
    }

    func testBundledWorkflowSourcesResolveWithoutInterpolationErrors() throws {
        // Phase-1 interpolation of a source's `with` used to choke on shell
        // `${var}` syntax (it looks like `${expr}`). No bundled widget may throw.
        let widgetsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets")
        let dirs = try FileManager.default.contentsOfDirectory(
            at: widgetsDir, includingPropertiesForKeys: nil
        )
        var checked = 0
        for dir in dirs {
            let wf = dir.appendingPathComponent("workflow.json")
            guard FileManager.default.fileExists(atPath: wf.path) else { continue }
            let def = try WorkflowDefinition.decode(from: try Data(contentsOf: wf))
            XCTAssertNoThrow(
                try WorkflowEngine.resolvedSourceParams(def, settings: .object([:])),
                "resolvedSourceParams threw for \(dir.lastPathComponent)"
            )
            checked += 1
        }
        XCTAssertGreaterThan(checked, 5)
    }

    func testNumericPathSegmentIndexesArrays() throws {
        let def = try definition("""
        { "schemaVersion": 1, "sources": { "s": { "use": "exec" } },
          "view": { "type": "text", "id": "t", "text": "${string(sources.s.items.1.name)}" } }
        """)
        let output = try WorkflowEngine.evaluate(
            def,
            sources: ["s": .object(["items": .array([
                .object(["name": .string("a")]), .object(["name": .string("b")]),
            ])])],
            settings: .object([:])
        )
        XCTAssertEqual(output.viewTree.text, "b") // items[1].name
    }

    /// Flagship native widgets behave like real ones: clicking the whole card
    /// opens their companion app / page. Guards the declared root-level actions.
    func testWiredNativeWidgetsDeclareClickActions() throws {
        let widgetsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets")
        let expected: [String: String] = [
            "today": "openApp", "calendar": "openApp", "system": "openApp",
            "weather": "openApp", "now-playing": "openApp", "reminders": "openApp",
            "clock": "openURL", "battery-meter": "openURL", "network": "openURL",
            "stock": "openURL", "exchange": "openURL", "github-status": "openURL",
            "downloads-new": "revealFile",
        ]
        for (name, type) in expected {
            let wf = widgetsDir.appendingPathComponent(name).appendingPathComponent("workflow.json")
            let json = try JSONSerialization.jsonObject(with: try Data(contentsOf: wf))
            let types = Self.collectActionTypes(json)
            XCTAssertTrue(
                types.contains(type),
                "\(name) should declare a \(type) click action, found \(types)"
            )
        }
    }

    /// Recursively gathers every `action.type` declared anywhere in a view tree.
    private static func collectActionTypes(_ any: Any) -> Set<String> {
        var found: Set<String> = []
        if let dict = any as? [String: Any] {
            if let action = dict["action"] as? [String: Any],
               let type = action["type"] as? String {
                found.insert(type)
            }
            for value in dict.values { found.formUnion(collectActionTypes(value)) }
        } else if let array = any as? [Any] {
            for value in array { found.formUnion(collectActionTypes(value)) }
        }
        return found
    }
}

final class StorageServiceSnapshotTests: XCTestCase {
    func testSnapshotExcludesExpiredEntries() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-storage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = StorageService(directory: dir)
        let now: Double = 1_000_000

        try store.set(widgetId: "w", key: "live", value: .string("a"), ttlMs: nil, nowMs: now)
        try store.set(widgetId: "w", key: "soon", value: .string("b"), ttlMs: 100, nowMs: now)

        let before = store.snapshot(widgetId: "w", nowMs: now + 50)
        XCTAssertEqual(before["live"], .string("a"))
        XCTAssertEqual(before["soon"], .string("b"))

        let after = store.snapshot(widgetId: "w", nowMs: now + 200)
        XCTAssertEqual(after["live"], .string("a"))
        XCTAssertNil(after["soon"]) // TTL elapsed → excluded from the snapshot
    }
}

final class FileSourceTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-filesource-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, age) in [("old.txt", 300.0), ("mid.png", 200.0), ("new.pdf", 100.0), (".hidden", 50.0)] {
            let url = dir.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path
            )
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testListSortsFiltersAndLimits() throws {
        let params = try FileSource.Params(from: .object([
            "path": .string(dir.path),
            "sortBy": .string("modifiedAt"),
            "sortDirection": .string("descending"),
            "limit": .number(2),
        ]))
        let result = try FileSource.list(params)
        let names = result.objectValue?["items"]?.arrayValue?
            .compactMap { $0.objectValue?["name"]?.stringValue }
        XCTAssertEqual(names, ["new.pdf", "mid.png"]) // hidden skipped, newest first, limit 2
        let first = result.objectValue?["items"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(first?["ext"], .string("pdf"))
        XCTAssertEqual(first?["isDirectory"], .bool(false))
        XCTAssertNotNil(first?["modifiedAt"]?.numberValue)
    }

    func testTildeExpansionAndMissingDirectoryError() throws {
        let params = try FileSource.Params(from: .object(["path": .string("~/")]))
        XCTAssertFalse(params.path.hasPrefix("~"))

        let missing = try FileSource.Params(from: .object(["path": .string("/nonexistent-barshelf-test")]))
        XCTAssertThrowsError(try FileSource.list(missing))
    }

    func testLimitOutOfIntRangeDoesNotCrash() throws {
        // `1e19` is a representable Double above Int.max; `Int(_:)` would trap.
        let params = try FileSource.Params(from: .object([
            "path": .string(dir.path),
            "limit": .number(1e19),
        ]))
        XCTAssertEqual(params.limit, Int.max) // clamped, not trapped
        let result = try FileSource.list(params)
        XCTAssertNotNil(result.objectValue?["items"]?.arrayValue)
    }

    func testRecentFilesWorkflowEndToEnd() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let workflowURL = packageRoot.appendingPathComponent("widgets/recent-files/workflow.json")
        let def = try WorkflowDefinition.decode(from: try Data(contentsOf: workflowURL))

        let settings: JSONValue = .object(["folder": .string(dir.path), "limit": .number(12)])
        let params = try WorkflowEngine.resolvedSourceParams(def, settings: settings)
        let fsParams = try FileSource.Params(from: try XCTUnwrap(params["files"]))
        XCTAssertTrue(fsParams.watch)
        let listing = try FileSource.list(fsParams)

        let output = try WorkflowEngine.evaluate(
            def, sources: ["files": listing], settings: settings
        )
        XCTAssertEqual(output.expandedItemCount, 3)
        XCTAssertEqual(output.statusTooltip, "Recent files: 3 items")
        XCTAssertEqual(output.viewTree.type, "vstack")
        // Row template resolved: thumbnail source + drag + reveal action.
        let list = output.viewTree.children?.first { $0.type == "list" }
        let row = try XCTUnwrap(list?.items?.first)
        XCTAssertEqual(row.children?.first?.source?.kind, "fileThumbnail")
        XCTAssertNotNil(row.children?.first?.source?.modifiedAt)
        XCTAssertNotNil(row.drag)
    }

    func testAuthorizedListingRemainsBoundAfterSymlinkSubstitution() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-bound-list-\(UUID().uuidString)")
        let allowed = base.appendingPathComponent("allowed", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        let link = base.appendingPathComponent("selected", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: allowed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("allowed".utf8).write(to: allowed.appendingPathComponent("allowed.txt"))
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: allowed)

        let params = try FileSource.Params(from: .object(["path": .string(link.path)]))
        let directory = try FileSource.openAuthorizedDirectory(
            path: params.path, readPaths: [allowed.path]
        )

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let listing = try FileSource.list(params, in: directory)
        let names = listing.objectValue?["items"]?.arrayValue?.compactMap {
            $0.objectValue?["name"]?.stringValue
        }
        XCTAssertEqual(names, ["allowed.txt"])
        XCTAssertThrowsError(try FileSource.list(params, authorizedBy: [allowed.path])) {
            XCTAssertEqual($0 as? FileSource.FileSourceError, .unauthorizedPath(link.path))
        }
    }
}

/// Nested forEach + logic-function regression coverage. The fixture is the
/// former aas-meters workflow (the gallery widget now uses the native
/// adapter, so the definition lives inline here instead of in widgets/).
final class AasMetersWidgetTests: XCTestCase {
    private static let fixture = Data("""
    {
      "schemaVersion": 1,
      "kind": "workflow",
      "sources": {
        "data": {
          "use": "exec",
          "with": { "command": ["aas", "usage", "--json"] }
        }
      },
      "view": {
        "type": "vstack",
        "spacing": 8,
        "children": [
          {
            "type": "list",
            "spacing": 6,
            "items": {
              "forEach": "$.sources.data.accounts",
              "as": "acct",
              "template": {
                "type": "card",
                "spacing": 6,
                "children": [
                  {
                    "type": "hstack",
                    "spacing": 6,
                    "children": [
                      { "type": "text", "text": "${coalesce(acct.name, acct.email, 'account')}", "role": "body" },
                      { "type": "spacer" },
                      { "type": "badge", "text": "${coalesce(acct.provider, 'other')}", "tint": "neutral" }
                    ]
                  },
                  {
                    "type": "list",
                    "spacing": 4,
                    "items": {
                      "forEach": "acct.meters",
                      "as": "m",
                      "template": {
                        "type": "vstack",
                        "spacing": 3,
                        "children": [
                          {
                            "type": "hstack",
                            "children": [
                              { "type": "text", "text": "${coalesce(m.label, 'usage')}", "role": "caption" },
                              { "type": "spacer" },
                              {
                                "type": "text",
                                "text": "${string(round(m.usedPct, 0))}%",
                                "role": "caption",
                                "foreground": "${if(gt(m.usedPct, 90), 'danger', if(gt(m.usedPct, 70), 'warning', 'good'))}"
                              }
                            ]
                          },
                          {
                            "type": "progress",
                            "style": "linear",
                            "value": "${div(m.usedPct, 100)}",
                            "tint": "${if(gt(m.usedPct, 90), 'danger', if(gt(m.usedPct, 70), 'warning', 'good'))}"
                          }
                        ]
                      }
                    }
                  }
                ]
              }
            }
          }
        ]
      },
      "empty": {
        "type": "empty",
        "icon": "person.crop.circle.badge.questionmark",
        "title": "No accounts",
        "subtitle": "Run `aas login` to add an account."
      }
    }
    """.utf8)

    private func allNodes(ofType type: String, in node: UINode) -> [UINode] {
        var out = node.type == type ? [node] : []
        for child in (node.children ?? []) + (node.items ?? []) {
            out += allNodes(ofType: type, in: child)
        }
        return out
    }

    func testAasMetersRendersHealthColoredBars() throws {
        let def = try WorkflowDefinition.decode(from: Self.fixture)

        let payload: JSONValue = .object(["accounts": .array([
            .object([
                "provider": .string("anthropic"), "name": .string("work"),
                "meters": .array([
                    .object(["label": .string("5h"), "usedPct": .number(82)]),
                    .object(["label": .string("weekly"), "usedPct": .number(95)]),
                ]),
            ]),
            .object([
                "provider": .string("openai"), "name": .string("personal"),
                "meters": .array([]),
            ]),
        ])])

        let output = try WorkflowEngine.evaluate(
            def, sources: ["data": payload], settings: .object([:])
        )
        // 2 accounts expanded + 2 meters (first) + 0 (second) = 4.
        XCTAssertEqual(output.expandedItemCount, 4)
        XCTAssertFalse(output.usedEmpty)

        let bars = allNodes(ofType: "progress", in: output.viewTree)
        XCTAssertEqual(bars.count, 2)
        XCTAssertEqual(bars[0].value ?? 0, 0.82, accuracy: 0.0001)
        XCTAssertEqual(bars[0].tint, "warning") // 82% → warning
        XCTAssertEqual(bars[1].value ?? 0, 0.95, accuracy: 0.0001)
        XCTAssertEqual(bars[1].tint, "danger")  // 95% → danger

        let text = flattenText(output.viewTree)
        XCTAssertTrue(text.contains("work"))
        XCTAssertTrue(text.contains("anthropic"))
        XCTAssertTrue(text.contains("82%"))
        XCTAssertTrue(text.contains("95%"))
    }

    func testAasMetersEmptyState() throws {
        let def = try WorkflowDefinition.decode(from: Self.fixture)
        let output = try WorkflowEngine.evaluate(
            def, sources: ["data": .object(["accounts": .array([])])], settings: .object([:])
        )
        XCTAssertTrue(output.usedEmpty)
        XCTAssertEqual(output.viewTree.type, "empty")
    }

    private func flattenText(_ node: UINode) -> String {
        var out = node.text ?? ""
        for child in (node.children ?? []) + (node.items ?? []) {
            out += "\n" + flattenText(child)
        }
        return out
    }
}

/// The recent-files-grid widget renders files as a stashbar-style tile grid.
final class GridWidgetTests: XCTestCase {
    private func firstNode(ofType type: String, in node: UINode) -> UINode? {
        if node.type == type { return node }
        for child in (node.children ?? []) + (node.items ?? []) {
            if let found = firstNode(ofType: type, in: child) { return found }
        }
        return nil
    }

    func testRecentFilesGridProducesTappableDraggableTiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-grid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["a.png", "b.pdf", "c.txt"] {
            try Data(name.utf8).write(to: dir.appendingPathComponent(name))
        }

        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packageRoot.appendingPathComponent("widgets/recent-files-grid/workflow.json")
        let def = try WorkflowDefinition.decode(from: try Data(contentsOf: url))

        let settings: JSONValue = .object(["folder": .string(dir.path), "limit": .number(24)])
        let params = try WorkflowEngine.resolvedSourceParams(def, settings: settings)
        let listing = try FileSource.list(try FileSource.Params(from: try XCTUnwrap(params["files"])))

        // Default view mode (no setting) falls through to the grid branch.
        let output = try WorkflowEngine.evaluate(
            def, sources: ["files": listing], settings: settings
        )
        let grid = try XCTUnwrap(firstNode(ofType: "grid", in: output.viewTree))
        XCTAssertEqual(grid.items?.count, 3)                     // one tile per file
        let tile = try XCTUnwrap(grid.items?.first)
        XCTAssertNotNil(tile.drag?.filePath)                     // drag-out
        XCTAssertEqual(tile.action?.type, "openFile")           // click opens
        XCTAssertEqual(tile.children?.first?.source?.kind, "fileThumbnail")
        XCTAssertNotNil(tile.children?.last?.text)               // file name label

        // viewMode "List" switches to a row list (no grid node present).
        let listSettings: JSONValue = .object([
            "folder": .string(dir.path), "limit": .number(24), "viewMode": .string("List"),
        ])
        let listOut = try WorkflowEngine.evaluate(
            def, sources: ["files": listing], settings: listSettings
        )
        XCTAssertNil(firstNode(ofType: "grid", in: listOut.viewTree))
        let list = try XCTUnwrap(firstNode(ofType: "list", in: listOut.viewTree))
        XCTAssertEqual(list.items?.count, 3)
        XCTAssertEqual(list.items?.first?.action?.type, "openFile")
    }

    func testGridIsAKnownNodeType() {
        XCTAssertTrue(UINode(type: "grid").isKnownType)
        XCTAssertEqual(UINode(type: "grid", columns: 4).columns, 4)
    }
}

/// The Today widget renders a different native-style layout per widget size,
/// driven by a `switch` on ${widget.size}.
final class TodayWidgetTests: XCTestCase {
    private func todayDef() throws -> WorkflowDefinition {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packageRoot.appendingPathComponent("widgets/today/workflow.json")
        return try WorkflowDefinition.decode(from: try Data(contentsOf: url))
    }

    /// 2026-07-09 12:00 UTC: the 9th in every zone from UTC-10 to UTC+11.
    private let noonMs: Double = 1_783_598_400_000

    private func render(size: String) throws -> UINode {
        try WorkflowEngine.evaluate(
            try todayDef(), sources: [:], settings: .object([:]),
            widget: .object(["size": .string(size)]), nowMs: noonMs
        ).viewTree
    }

    func testSmallLayoutShowsBigDayNumber() throws {
        let tree = try render(size: "S")               // small → default branch
        XCTAssertEqual(tree.type, "vstack")
        XCTAssertEqual(tree.children?[1].text, "9")
        XCTAssertEqual(tree.children?[1].size, 46)      // large day number
    }

    func testMediumLayoutIsSideBySide() throws {
        let tree = try render(size: "M")
        XCTAssertEqual(tree.type, "hstack")
        XCTAssertEqual(tree.children?.first?.children?[1].size, 40) // day number
    }

    func testLargeLayoutHasLargestNumber() throws {
        let tree = try render(size: "L")
        XCTAssertEqual(tree.type, "vstack")
        let day = tree.children?[1].children?.first
        XCTAssertEqual(day?.text, "9")
        XCTAssertEqual(day?.size, 64)                   // largest day number
    }
}

/// The Battery widget renders a level-colored meter + glyph from one pmset
/// read, classified in the workflow.
final class BatteryWidgetTests: XCTestCase {
    private func batteryDef() throws -> WorkflowDefinition {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packageRoot.appendingPathComponent("widgets/battery-meter/workflow.json")
        return try WorkflowDefinition.decode(from: try Data(contentsOf: url))
    }

    private func firstNode(ofType type: String, in node: UINode) -> UINode? {
        if node.type == type { return node }
        for child in (node.children ?? []) + (node.items ?? []) {
            if let found = firstNode(ofType: type, in: child) { return found }
        }
        return nil
    }

    private func texts(_ node: UINode) -> [String] {
        guard node.hidden != true else { return [] }
        return [node.text, node.title, node.subtitle].compactMap { $0 }
            + ((node.children ?? []) + (node.items ?? [])).flatMap(texts)
    }

    private func evaluate(
        pct: JSONValue, state: String, detail: String = "", source: String = "Battery Power",
        time: String = "", settings: JSONValue = .object([:])
    ) throws -> WorkflowEngine.Output {
        try WorkflowEngine.evaluate(
            try batteryDef(),
            sources: ["data": .object([
                "pct": pct, "state": .string(state), "detail": .string(detail),
                "source": .string(source), "time": .string(time),
            ])],
            settings: settings
        )
    }

    private func render(pct: Double, state: String) throws -> UINode {
        try evaluate(pct: .number(pct), state: state).viewTree
    }

    func testHealthyBatteryIsGreen() throws {
        let tree = try render(pct: 80, state: "discharging")
        XCTAssertEqual(tree.children?[1].text, "80%")
        let meter = try XCTUnwrap(firstNode(ofType: "progress", in: tree))
        XCTAssertEqual(meter.value ?? 0, 0.8, accuracy: 0.0001)
        XCTAssertEqual(meter.tint, "good")
        XCTAssertEqual(firstNode(ofType: "image", in: tree)?.source?.name, "battery.75percent")
    }

    func testLowBatteryIsRed() throws {
        let tree = try render(pct: 5, state: "discharging")
        let meter = try XCTUnwrap(firstNode(ofType: "progress", in: tree))
        XCTAssertEqual(meter.tint, "danger")
        XCTAssertEqual(firstNode(ofType: "image", in: tree)?.source?.name, "battery.0percent")
    }

    /// "AC attached; not charging" contains "charging": a grep for the word
    /// called an idle plugged-in Mac Charging.
    func testPluggedInButNotChargingIsNotCharging() throws {
        let output = try evaluate(pct: .number(80), state: "AC attached", detail: "not charging", source: "AC Power")
        let shown = texts(output.viewTree)
        XCTAssertTrue(shown.contains("Not charging"), "\(shown)")
        XCTAssertFalse(shown.contains("Charging"), "\(shown)")
        XCTAssertTrue(shown.contains("Power adapter"), "\(shown)")
        XCTAssertEqual(output.statusLabel, "80%")
        XCTAssertNotEqual(output.statusIcon, "battery.100percent.bolt")
    }

    func testChargingShowsTimeUntilFull() throws {
        let output = try evaluate(pct: .number(71), state: "charging", detail: "0:48 remaining", source: "AC Power", time: "0:48")
        let shown = texts(output.viewTree)
        XCTAssertTrue(shown.contains("Charging"), "\(shown)")
        XCTAssertTrue(shown.contains("Until full"), "\(shown)")
        XCTAssertTrue(shown.contains("0:48"), "\(shown)")
        XCTAssertEqual(output.statusIcon, "battery.100percent.bolt")
    }

    func testNoBatteryIsAnEmptyStateNotRedZero() throws {
        let output = try evaluate(pct: .null, state: "", source: "AC Power")
        XCTAssertEqual(output.viewTree.type, "empty")
        XCTAssertEqual(output.viewTree.title, "No battery")
        XCTAssertEqual(output.statusLabel, "")
        XCTAssertFalse(texts(output.viewTree).contains("0%"))
    }

    func testLowAlertIsOptInAndOnlyOnBattery() throws {
        let off = try evaluate(pct: .number(10), state: "discharging")
        XCTAssertEqual(off.alerts.first?.active, false, "off by default")
        let on = JSONValue.object(["lowAlert": .bool(true), "lowPct": .number(20)])
        XCTAssertEqual(try evaluate(pct: .number(10), state: "discharging", settings: on).alerts.first?.active, true)
        XCTAssertEqual(try evaluate(pct: .number(10), state: "charging", source: "AC Power", settings: on).alerts.first?.active, false)
        XCTAssertNil(try evaluate(pct: .null, state: "", settings: on).alerts.first?.active)
        XCTAssertEqual(try evaluate(pct: .number(10), state: "discharging", settings: on).statusTint, "danger")
    }
}

/// End-to-end checks for the native clock / system / weather widgets.
final class NativeWidgetsTests: XCTestCase {
    private func def(_ name: String) throws -> WorkflowDefinition {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try WorkflowDefinition.decode(
            from: try Data(contentsOf: root.appendingPathComponent("widgets/\(name)/workflow.json"))
        )
    }

    private func allNodes(ofType type: String, in node: UINode) -> [UINode] {
        var out = node.type == type ? [node] : []
        for child in (node.children ?? []) + (node.items ?? []) {
            out += allNodes(ofType: type, in: child)
        }
        return out
    }

    private func flat(_ node: UINode) -> String {
        (node.text ?? "") + ((node.children ?? []) + (node.items ?? [])).map(flat).joined(separator: "\n")
    }

    func testClockShowsBigTime() throws {
        let ms = 1_783_598_400_000.0
        let out = try WorkflowEngine.evaluate(try def("clock"), sources: [:], settings: .object([:]), nowMs: ms)
        // The body leads with the time, from BarShelf's own clock.
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
        let timeRow = out.viewTree.children?.first
        XCTAssertEqual(timeRow?.children?.first?.text, String(format: "%02d:%02d", parts.hour!, parts.minute!))
        XCTAssertEqual(timeRow?.children?.first?.size, 44)
    }

    func testSystemMetersHealthColors() throws {
        let out = try WorkflowEngine.evaluate(
            try def("system"),
            sources: ["data": .object([
                "cpu": .object([
                    "usage": .number(30),
                    "loadAverage": .object(["1m": .number(1.25)]),
                ]),
                "memory": .object(["usage": .number(50)]),
                "disk": .object(["usage": .number(92)]),
            ])],
            settings: .object([:])
        )
        let bars = allNodes(ofType: "progress", in: out.viewTree)
        XCTAssertEqual(bars.count, 3)                               // CPU, Memory, Disk
        // CPU is split user / system; a reading in its normal range stays
        // neutral, colour is for one that needs attention.
        XCTAssertEqual(bars[0].segments?.count, 2)
        XCTAssertEqual(bars[0].segments?.first?.tint, "secondary")
        XCTAssertEqual(bars[1].tint, "secondary")                   // Memory 50 %
        XCTAssertEqual(bars[2].value ?? 0, 0.92, accuracy: 0.0001)  // Disk
        XCTAssertEqual(bars[2].tint, "danger")
        XCTAssertTrue(flat(out.viewTree).contains("1.25"))          // load average, now labelled
        XCTAssertTrue(flat(out.viewTree).contains("Load average (1 min)"))
    }

    func testSystemStatusTextFeedsTheMenuBar() throws {
        let out = try WorkflowEngine.evaluate(
            try def("system"),
            sources: ["data": .object([
                "cpu": .object([
                    "usage": .number(42.4),
                    "loadAverage": .object(["1m": .number(1)]),
                ]),
                "memory": .object(["usage": .number(61)]),
                "disk": .object(["usage": .number(14)]),
            ])],
            settings: .object([:])
        )
        XCTAssertEqual(out.statusLabel, "42%")
        XCTAssertEqual(out.statusTooltip, "CPU 42% · Memory 61% · Disk 14%")
    }

    func testSystemMenuBarLabelFollowsTheUsersSettings() throws {
        let sources: [String: JSONValue] = ["data": .object([
            "cpu": .object([
                "usage": .number(29.4), "loadAverage": .object(["1m": .number(2)]),
            ]),
            "memory": .object(["usage": .number(64.2)]),
            "disk": .object(["usage": .number(13.8)]),
        ])]
        func label(_ settings: [String: JSONValue]) throws -> String? {
            try WorkflowEngine.evaluate(
                try def("system"), sources: sources, settings: .object(settings)
            ).statusLabel
        }
        // Which metric the menu bar shows is the user's call, not the author's.
        XCTAssertEqual(try label(["menuBarMetric": .string("cpu")]), "29%")
        XCTAssertEqual(try label(["menuBarMetric": .string("memory")]), "64%")
        XCTAssertEqual(try label(["menuBarMetric": .string("disk")]), "14%")
        // The word beside the number is no longer the widget's business: it
        // comes from `status.prefix`, which every widget has and the user can
        // override or switch off. The widget used to carry its own
        // "Value only / With label" setting, which duplicated that control and
        // read "CPU CPU 23%" with both on.
        func prefix(_ settings: [String: JSONValue]) throws -> String? {
            try WorkflowEngine.evaluate(
                try def("system"), sources: sources, settings: .object(settings)
            ).statusPrefix
        }
        XCTAssertEqual(try prefix(["menuBarMetric": .string("memory")]), "RAM")
        XCTAssertEqual(try prefix(["menuBarMetric": .string("disk")]), "Disk")
        XCTAssertEqual(try prefix(["menuBarMetric": .string("cpu")]), "CPU")
        // The label stays the bare reading whatever the metric.
        XCTAssertEqual(try label(["menuBarMetric": .string("memory")]), "64%")

        // No settings at all still produces something sensible.
        XCTAssertEqual(try label([:]), "29%")
        XCTAssertEqual(try label(["menuBarMetric": .string("nonsense")]), "29%")
    }

    func testSensorsMenuBarLabelAndUnitFollowTheUsersSettings() throws {
        let sensors: JSONValue = .object([
            "available": .bool(true), "cpu": .number(50.7), "gpu": .number(44),
            "battery": .number(29.1), "peak": .number(59.7), "power": .null,
            "fans": .array([]),
        ])
        func output(_ settings: [String: JSONValue]) throws -> WorkflowEngine.Output {
            try WorkflowEngine.evaluate(
                try def("sensors"), sources: ["data": .object(["sensors": sensors])],
                settings: .object(settings)
            )
        }
        XCTAssertEqual(try output(["menuBarSensor": .string("cpu")]).statusLabel, "51°")
        XCTAssertEqual(try output(["menuBarSensor": .string("gpu")]).statusLabel, "44°")
        XCTAssertEqual(try output(["menuBarSensor": .string("battery")]).statusLabel, "29°")
        XCTAssertEqual(try output(["menuBarSensor": .string("peak")]).statusLabel, "60°")

        // Fahrenheit converts, and says which scale it is so 123 is not read
        // as a Celsius reading.
        let f = try output(["unit": .string("fahrenheit")])
        XCTAssertEqual(f.statusLabel, "123°F")
        XCTAssertEqual(f.statusTooltip, "CPU temperature 123°F")
        XCTAssertTrue(flat(f.viewTree).contains("123 °F"), "the rows say what the menu bar says")
        XCTAssertFalse(flat(f.viewTree).contains("°C"))
    }

    func testAnAbsentSensorStaysADashWhateverTheUnit() throws {
        let partial: JSONValue = .object([
            "available": .bool(true), "cpu": .number(50.7), "gpu": .null,
            "battery": .null, "peak": .number(50.7), "power": .null, "fans": .array([]),
        ])
        let out = try WorkflowEngine.evaluate(
            try def("sensors"), sources: ["data": .object(["sensors": partial])],
            settings: .object(["unit": .string("fahrenheit")])
        )
        let text = flat(out.viewTree)
        XCTAssertTrue(text.contains("123 °F"))
        XCTAssertTrue(text.contains("—"))
        // Converting a missing reading would turn "no sensor" into 32 °F.
        XCTAssertFalse(text.contains("32 °F"))
    }

    func testSensorsRendersReadingsAndDashesWhatTheMacDoesNotReport() throws {
        let out = try WorkflowEngine.evaluate(
            try def("sensors"),
            sources: ["data": .object(["sensors": .object([
                "available": .bool(true),
                "cpu": .number(45.6),
                "gpu": .null,
                "battery": .number(29.1),
                "peak": .number(51.2),
                "power": .number(17.35),
                "fans": .array([]),
            ])])],
            settings: .object([:])
        )
        let text = flat(out.viewTree)
        // Whole numbers, as the menu bar and the card's big reading say them.
        XCTAssertTrue(text.contains("46 °C"))
        XCTAssertTrue(text.contains("29 °C"))
        XCTAssertTrue(text.contains("17 W"))
        // An absent sensor is never 0 °C: its row is hidden.
        XCTAssertFalse(text.contains("0 °C"))
        let gpuRow = (out.viewTree.children ?? []).first { $0.children?.first?.text == "GPU" }
        XCTAssertEqual(gpuRow?.hidden, true)
        // A fanless Mac shows no fan row at all (it used to say "Fans none").
        XCTAssertFalse(text.contains("none"))
        XCTAssertEqual(out.statusLabel, "46°")
    }

    func testSensorsFallsBackWhenNoSensorsAreReadable() throws {
        let out = try WorkflowEngine.evaluate(
            try def("sensors"),
            sources: ["data": .object(["sensors": .object([
                "available": .bool(false),
                "cpu": .null, "gpu": .null, "battery": .null,
                "peak": .null, "power": .null, "fans": .array([]),
            ])])],
            settings: .object([:])
        )
        XCTAssertTrue(flat(out.viewTree).contains("No hardware sensors"))
        // An empty status label leaves no cell in the menu bar strip.
        XCTAssertEqual(out.statusLabel, "")
        XCTAssertEqual(out.statusTooltip, "No sensors available")
    }

    func testSensorsListsEveryFanTheMacReports() throws {
        let out = try WorkflowEngine.evaluate(
            try def("sensors"),
            sources: ["data": .object(["sensors": .object([
                "available": .bool(true),
                "cpu": .number(60), "gpu": .null, "battery": .null,
                "peak": .number(60), "power": .null,
                "fans": .array([
                    .object(["index": .number(0), "name": .string("Fan 1"), "rpm": .number(2100)]),
                    .object(["index": .number(1), "name": .string("Fan 2"), "rpm": .number(1980)]),
                ]),
            ])])],
            settings: .object([:])
        )
        let text = flat(out.viewTree)
        XCTAssertTrue(text.contains("Fan 1"))
        XCTAssertTrue(text.contains("2100 rpm"))
        XCTAssertTrue(text.contains("Fan 2"))
        XCTAssertTrue(text.contains("1980 rpm"))
    }

    func testWeatherMapsCodeToConditionAndIcon() throws {
        let out = try WorkflowEngine.evaluate(
            try def("weather"),
            sources: ["data": .object([
                "current": .object(["temperature_2m": .number(24.4), "weather_code": .number(51)]),
            ])],
            settings: .object(["place": .string("Seoul"), "lat": .string("37.57"), "lon": .string("126.98")])
        )
        let text = flat(out.viewTree)
        XCTAssertTrue(text.contains("24°"))          // rounded temperature
        XCTAssertTrue(text.contains("Rain"))          // code 51 → Rain
        XCTAssertEqual(allNodes(ofType: "image", in: out.viewTree).first?.source?.name, "cloud.rain.fill")
    }

    func testWeatherClearIcon() throws {
        let out = try WorkflowEngine.evaluate(
            try def("weather"),
            sources: ["data": .object([
                "current": .object(["temperature_2m": .number(18), "weather_code": .number(0)]),
            ])],
            settings: .object(["place": .string("X"), "lat": .string("0"), "lon": .string("0")])
        )
        XCTAssertEqual(allNodes(ofType: "image", in: out.viewTree).first?.source?.name, "sun.max.fill")
        XCTAssertTrue(flat(out.viewTree).contains("Clear"))
    }

    func testCalendarGridHighlightsToday() throws {
        // 2026-07-09 12:00 UTC; July 2026 starts on a Wednesday (3 blanks).
        let out = try WorkflowEngine.evaluate(
            try def("calendar"), sources: [:], settings: .object([:]), nowMs: 1_783_598_400_000
        )
        let grids = allNodes(ofType: "grid", in: out.viewTree)
        XCTAssertEqual(grids.count, 2)                 // weekday header + day cells
        let dayGrid = grids[1]
        XCTAssertEqual(dayGrid.columns, 7)
        XCTAssertEqual(dayGrid.items?.count, 34)       // 3 leading blanks + 31 days
        XCTAssertEqual(dayGrid.items?.first?.text, "") // blank cell
        let nine = dayGrid.items?.first { $0.text == "9" }
        XCTAssertEqual(nine?.fill, "accent")           // today gets a filled circle
        XCTAssertEqual(nine?.role, "title")            // and bold
        XCTAssertEqual(dayGrid.items?.first { $0.text == "10" }?.fill, "") // others: no circle
    }

    func testExchangeShowsRate() throws {
        let out = try WorkflowEngine.evaluate(
            try def("exchange"),
            sources: ["data": .object(["result": .string("success"), "rates": .object(["KRW": .number(1506.3)])])],
            settings: .object([:])
        )
        XCTAssertTrue(flat(out.viewTree).contains("₩1,506.30"), flat(out.viewTree))
    }

    func testNetworkShowsIP() throws {
        let out = try WorkflowEngine.evaluate(
            try def("network"),
            sources: ["data": .object(["network": .object([
                "address": .string("172.30.0.5"),
            ])])],
            settings: .object([:])
        )
        XCTAssertTrue(flat(out.viewTree).contains("172.30.0.5"))
    }

    func testSystemHasThreeMeters() throws {
        let out = try WorkflowEngine.evaluate(
            try def("system"),
            sources: ["data": .object(["disk": .number(50), "cpu": .number(20), "mem": .number(70)])],
            settings: .object([:])
        )
        XCTAssertEqual(allNodes(ofType: "progress", in: out.viewTree).count, 3) // CPU, Memory, Disk
    }

    func testStockPriceChangeAndColor() throws {
        let out = try WorkflowEngine.evaluate(
            try def("stock"),
            sources: ["data": .object(["chart": .object(["result": .array([
                .object(["meta": .object([
                    "symbol": .string("AAPL"),
                    "regularMarketPrice": .number(313.39),
                    "chartPreviousClose": .number(310.66),
                ])]),
            ])])])],
            settings: .object(["symbol": .string("AAPL")])
        )
        let text = flat(out.viewTree)
        XCTAssertTrue(text.contains("313.39"))  // price via result.0.meta (array index)
        XCTAssertTrue(text.contains("AAPL"))
        XCTAssertTrue(text.contains("▲"))        // up
        XCTAssertEqual(out.viewTree.children?.last?.foreground, "good") // green
    }

    func testNowPlayingShowsTrack() throws {
        let out = try WorkflowEngine.evaluate(
            try def("now-playing"),
            sources: ["data": .object([
                "state": .string("playing"), "app": .string("Spotify"),
                "title": .string("Bohemian \\ Rhapsody \"Live\""), "artist": .string("Queen"),
            ])],
            settings: .object([:])
        )
        XCTAssertTrue(flat(out.viewTree).contains("Bohemian \\ Rhapsody \"Live\""))
        XCTAssertTrue(flat(out.viewTree).contains("Queen"))
        XCTAssertEqual(out.viewTree.action?.value, "com.spotify.client", "opens the app that is playing")
        XCTAssertEqual(out.statusLabel, "Bohemian \\ Rhapsody \"Live\"")

        let idle = try WorkflowEngine.evaluate(
            try def("now-playing"), sources: ["data": .object(["state": .string("idle")])], settings: .object([:])
        )
        XCTAssertEqual(idle.viewTree.type, "empty")
        XCTAssertEqual(idle.viewTree.title, "Nothing playing")
        XCTAssertEqual(idle.statusLabel, "")

        let denied = try WorkflowEngine.evaluate(
            try def("now-playing"),
            sources: ["data": .object(["state": .string("denied"), "app": .string("Music")])], settings: .object([:])
        )
        XCTAssertTrue(flat(denied.viewTree).contains("Allow BarShelf to read Music") || denied.viewTree.children?.first?.title == "Allow BarShelf to read Music")
    }

    func testRemindersShowsOpenCount() throws {
        let out = try WorkflowEngine.evaluate(
            try def("reminders"),
            sources: ["data": .object(["count": .number(3)])],
            settings: .object([:])
        )
        XCTAssertTrue(flat(out.viewTree).contains("3"))
    }
}

/// End-to-end evaluation of the shipped persistence example widgets, so the
/// hand-authored nested expressions can't silently rot.
final class PersistenceWidgetTests: XCTestCase {
    private let nowMs: Double = 1_783_442_400_000

    private func widgetWorkflow(_ name: String) throws -> WorkflowDefinition {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Gallery widgets live in widgets/, unlisted samples in examples/.
        let listed = packageRoot.appendingPathComponent("widgets/\(name)/workflow.json")
        let url = FileManager.default.fileExists(atPath: listed.path)
            ? listed : packageRoot.appendingPathComponent("examples/\(name)/workflow.json")
        return try WorkflowDefinition.decode(from: try Data(contentsOf: url))
    }

    func testVisitCounterIncrementsAndPersists() throws {
        let def = try widgetWorkflow("visit-counter")
        let firstAt = nowMs - 3 * 60_000
        let output = try WorkflowEngine.evaluate(
            def, sources: [:], settings: .object([:]),
            storage: .object([
                "count": .number(2),
                "firstAt": .number(firstAt),
                "lastAt": .number(nowMs - 60_000),
            ]),
            nowMs: nowMs
        )
        // The running count renders as prior + 1.
        let valueNode = output.viewTree.children?.first?.children?.first
        XCTAssertEqual(valueNode?.text, "3")
        XCTAssertEqual(output.statusLabel, "3")

        let byKey = Dictionary(uniqueKeysWithValues: output.writes.map { ($0.key, $0.value) })
        XCTAssertEqual(byKey["count"], .number(3))
        XCTAssertEqual(byKey["firstAt"], .number(firstAt)) // preserved across visits
        XCTAssertEqual(byKey["lastAt"], .number(nowMs))     // stamped now
    }

    /// "+N since last check" used to compare against a count rewritten on
    /// every refresh, so it read +0 almost always. New files are now the
    /// ones modified after a timestamp that moves only on request.
    func testDownloadsNewCountsFilesSinceTheLastRequestedCheck() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-downloads-new-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"] {
            try Data(name.utf8).write(to: dir.appendingPathComponent(name))
        }

        let def = try widgetWorkflow("downloads-new")
        let settings: JSONValue = .object(["folder": .string(dir.path)])
        let params = try WorkflowEngine.resolvedSourceParams(def, settings: settings)
        let listing = try FileSource.list(try FileSource.Params(from: try XCTUnwrap(params["files"])))
        let now = Date().timeIntervalSince1970 * 1000
        let checkedAt = now - 3_600_000

        // Five files written after the last check: all five are new, and an
        // ordinary refresh leaves the baseline where it was.
        let output = try WorkflowEngine.evaluate(
            def, sources: ["files": listing], settings: settings,
            storage: .object(["checkedAt": .number(checkedAt)]), nowMs: now
        )
        XCTAssertEqual(output.statusLabel, "5")
        XCTAssertEqual(output.writes.first(where: { $0.key == "checkedAt" })?.value, .number(checkedAt))

        // First-ever check: the baseline is now, nothing is new yet.
        let firstRun = try WorkflowEngine.evaluate(
            def, sources: ["files": listing], settings: settings,
            storage: .object([:]), nowMs: now + 60_000
        )
        XCTAssertEqual(firstRun.statusLabel, "0")
        XCTAssertEqual(firstRun.writes.first(where: { $0.key == "checkedAt" })?.value, .number(now + 60_000))
    }

    func testConcatBuildsStringsInsideAnExpression() throws {
        let definition = WorkflowDefinition(
            sources: ["data": .init(use: "value", with: .object([
                "value": .number(43.5), "missing": .null,
            ]))],
            view: .object([
                "type": .string("vstack"),
                "children": .array([
                    .object([
                        "type": .string("text"),
                        // The unit has to live inside the branch: "— °C" would
                        // be wrong for a sensor the machine does not report.
                        "text": .string(
                            "${if(eq(sources.data.missing, null), '—', concat(string(sources.data.missing), ' °C'))}"
                        ),
                    ]),
                    .object([
                        "type": .string("text"),
                        "text": .string(
                            "${if(eq(sources.data.value, null), '—', concat(string(sources.data.value), ' °C'))}"
                        ),
                    ]),
                ]),
            ])
        )
        let output = try WorkflowEngine.evaluate(
            definition,
            sources: ["data": .object(["value": .number(43.5), "missing": .null])],
            settings: .object([:])
        )
        let children = try XCTUnwrap(output.viewTree.children)
        XCTAssertEqual(children.first?.text, "—")
        XCTAssertEqual(children.last?.text, "43.5 °C")
    }

    func testConcatCoercesEveryArgumentAndJoinsWithNothing() throws {
        let definition = WorkflowDefinition(
            sources: [:],
            view: .object([
                "type": .string("text"),
                "text": .string("${concat('a', 1, true, null, 'b')}"),
            ])
        )
        let output = try WorkflowEngine.evaluate(
            definition, sources: [:], settings: .object([:])
        )
        XCTAssertEqual(output.viewTree.text, "a1trueb")
    }


    func testStringLiteralsMayContainCommas() throws {
        // `concat` exists to join literals, and a separator literal is the
        // commonest one of all — argument splitting must not cut it in half.
        let definition = WorkflowDefinition(
            sources: [:],
            view: .object([
                "type": .string("text"),
                "text": .string("${concat('a', ', ', 'b')}"),
            ])
        )
        let output = try WorkflowEngine.evaluate(
            definition, sources: [:], settings: .object([:])
        )
        XCTAssertEqual(output.viewTree.text, "a, b")
    }

    func testCommasInsideLiteralsSurviveNestedCalls() throws {
        let definition = WorkflowDefinition(
            sources: [:],
            view: .object([
                "type": .string("text"),
                "text": .string("${concat(if(true, 'x, y', 'z'), \" · \", 'w')}"),
            ])
        )
        let output = try WorkflowEngine.evaluate(
            definition, sources: [:], settings: .object([:])
        )
        XCTAssertEqual(output.viewTree.text, "x, y · w")
    }

    func testWorkflowPrecisionRejectsFractionalHugeAndNonFiniteValues() throws {
        let definition = WorkflowDefinition(
            sources: [:],
            view: .object(["type": .string("text"), "text": .string("ok")]),
            status: .init(
                metrics: [
                    .init(precision: .number(1.5)),
                    .init(precision: .number(1e100)),
                    .init(precision: .string("nan")),
                    .init(precision: .string("2")),
                ],
                presentation: .init(precision: .string("infinity"))
            )
        )
        let output = try WorkflowEngine.evaluate(
            definition, sources: [:], settings: .object([:])
        )
        XCTAssertEqual(output.statusMetrics?.map(\.precision), [nil, nil, nil, 2])
        XCTAssertNil(output.statusPresentation?.precision)
    }

}

/// `if`, `and`, `or`, `coalesce` and `default` evaluate only what their
/// result needs — same values, less work, and a branch not taken can no
/// longer fail the whole render.
final class LazyLogicTests: XCTestCase {
    private func value(_ expression: String) throws -> JSONValue? {
        let json = """
        {"schemaVersion":1,"kind":"workflow","sources":{},
         "status":{"label":"${\(expression)}"},"view":{"type":"text","text":"x"}}
        """
        let def = try JSONDecoder().decode(WorkflowDefinition.self, from: Data(json.utf8))
        return try WorkflowEngine.evaluate(def, sources: [:], settings: .object([:])).statusLabel.map(JSONValue.string)
    }

    func testBranchesNotTakenAreNotEvaluated() throws {
        XCTAssertEqual(try value("if(true, 'yes', transforms.missing)"), .string("yes"))
        XCTAssertEqual(try value("if(false, transforms.missing, 'no')"), .string("no"))
        XCTAssertEqual(try value("string(and(false, transforms.missing))"), .string("false"))
        XCTAssertEqual(try value("string(or(true, transforms.missing))"), .string("true"))
        XCTAssertEqual(try value("coalesce('first', transforms.missing)"), .string("first"))
        XCTAssertEqual(try value("default('set', transforms.missing)"), .string("set"))
    }

    func testResultsAreUnchanged() throws {
        XCTAssertEqual(try value("if(eq(1, 2), 'a', if(eq(2, 2), 'b', 'c'))"), .string("b"))
        XCTAssertEqual(try value("coalesce(null, '', 'z')"), .string("z"))
        XCTAssertEqual(try value("string(and(true, true, false))"), .string("false"))
        XCTAssertEqual(try value("default('', 'fallback')"), .string("fallback"))
        XCTAssertThrowsError(try value("if(true, transforms.missing, 'x')"), "a branch taken still fails loudly")
    }
}
