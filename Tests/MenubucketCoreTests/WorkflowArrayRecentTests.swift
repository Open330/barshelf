import XCTest
@testable import MenubucketCore

/// `array.recent(current, previous, limit)` — a bounded, de-duplicated
/// "seen" history built from two lists, front to back.
final class WorkflowArrayRecentTests: XCTestCase {
    private let nowMs: Double = 1_783_442_400_000

    /// Evaluates `expression` in a `store` value and returns what would be
    /// written, with `settings.cur` and `storage.prev` available.
    private func recent(
        _ expression: String, cur: JSONValue = .null, prev: JSONValue? = nil
    ) throws -> JSONValue? {
        let def = try WorkflowDefinition.decode(from: Data("""
        { "schemaVersion": 1, "sources": {},
          "view": { "type": "text", "text": "x" },
          "store": { "out": { "value": "${\(expression)}" } } }
        """.utf8))
        var storage: [String: JSONValue] = [:]
        if let prev { storage["prev"] = prev }
        let output = try WorkflowEngine.evaluate(
            def, sources: [:], settings: .object(["cur": cur]),
            storage: .object(storage), nowMs: nowMs
        )
        return output.writes.first { $0.key == "out" }?.value
    }

    private func strings(_ values: [String]) -> JSONValue { .array(values.map(JSONValue.string)) }

    func testCurrentComesFirstThenPreviousWithoutDuplicates() throws {
        let value = try recent(
            "array.recent(settings.cur, storage.prev, 10)",
            cur: strings(["c", "a", "c", "d"]), prev: strings(["a", "b", "d", "e"])
        )
        XCTAssertEqual(value, strings(["c", "a", "d", "b", "e"]))
    }

    func testLimitKeepsTheNewestEntries() throws {
        let value = try recent(
            "array.recent(settings.cur, storage.prev, 3)",
            cur: strings(["n1", "n2"]), prev: strings(["o1", "o2", "o3"])
        )
        XCTAssertEqual(value, strings(["n1", "n2", "o1"]))
    }

    func testNullOrNonArrayListsAreEmpty() throws {
        // First run: nothing stored yet.
        XCTAssertEqual(
            try recent("array.recent(settings.cur, storage.prev, 5)", cur: strings(["a"])),
            strings(["a"])
        )
        XCTAssertEqual(
            try recent("array.recent(null, storage.prev, 5)", prev: strings(["b", "b"])),
            strings(["b"])
        )
        XCTAssertEqual(try recent("array.recent(null, null, 5)"), .array([]))
        XCTAssertEqual(
            try recent("array.recent(settings.cur, 'a,b', 5)", cur: .string("a")),
            .array([])
        )
        XCTAssertEqual(try recent("array.recent()"), .array([]))
    }

    func testScalarsCountByStringFormAndOtherValuesAreSkipped() throws {
        let value = try recent(
            "array.recent(settings.cur, storage.prev, 10)",
            cur: .array([.number(42), .string("42"), .null, .string(""), .bool(true),
                         .object(["id": .string("x")]), .array([.string("y")]), .number(1.5)]),
            prev: .array([.string("true"), .string("z")])
        )
        XCTAssertEqual(value, strings(["42", "true", "1.5", "z"]))
    }

    func testLimitIsClampedSafely() throws {
        let cur = strings(["a", "b", "c"])
        let cases: [(String, JSONValue)] = [
            ("0", .array([])),
            ("-5", .array([])),
            ("-1e400", .array([])),
            ("2.9", strings(["a", "b"])),
            ("'2'", strings(["a", "b"])),
            ("1e400", cur),
            ("1e19", cur),
            ("'many'", cur),
            ("null", cur),
        ]
        for (limit, expected) in cases {
            XCTAssertEqual(
                try recent("array.recent(settings.cur, null, \(limit))", cur: cur), expected,
                "limit \(limit)"
            )
        }
        // A missing limit keeps everything, up to the cap.
        XCTAssertEqual(try recent("array.recent(settings.cur, null)", cur: cur), cur)
    }

    func testResultNeverExceedsTheCap() throws {
        let many = strings((0 ..< 1500).map { "id\($0)" })
        guard case let .array(items)? = try recent("array.recent(settings.cur, null, 1e9)", cur: many) else {
            return XCTFail("expected an array")
        }
        XCTAssertEqual(items.count, 1000)
        XCTAssertEqual(items.first, .string("id0"))
        XCTAssertEqual(items.last, .string("id999"))
    }
}
