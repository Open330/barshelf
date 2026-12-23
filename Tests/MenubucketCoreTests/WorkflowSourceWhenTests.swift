import XCTest
@testable import MenubucketCore

/// `when` on a workflow source (0.7.50): a falsy template skips the source
/// before its params are expanded.
final class WorkflowSourceWhenTests: XCTestCase {
    private func definition(_ json: String) throws -> WorkflowDefinition {
        try JSONDecoder().decode(WorkflowDefinition.self, from: Data(json.utf8))
    }

    private let gated = """
    {"schemaVersion":1,
     "sources":{
       "inbox":{"use":"exec","when":"${ne(settings.showNotifications, false)}",
                "with":{"command":["/usr/bin/gh","api","notifications"]}},
       "always":{"use":"value","with":{"n":1}}},
     "view":{"type":"text","text":"x"}}
    """

    func testAFalseWhenSkipsTheSourceAndLeavesItOutOfTheParams() throws {
        let def = try definition(gated)
        let settings: JSONValue = .object(["showNotifications": .bool(false)])
        let plan = try WorkflowEngine.sourcePlan(def, settings: settings)
        XCTAssertEqual(plan.skipped, ["inbox"])
        XCTAssertNil(plan.params["inbox"])
        XCTAssertEqual(plan.params["always"], .object(["n": .number(1)]))
        XCTAssertEqual(try WorkflowEngine.resolvedSourceParams(def, settings: settings), plan.params)
    }

    func testAMissingOrTrueSettingRunsTheSource() throws {
        let def = try definition(gated)
        for settings: JSONValue in [.object([:]), .object(["showNotifications": .bool(true)])] {
            let plan = try WorkflowEngine.sourcePlan(def, settings: settings)
            XCTAssertEqual(plan.skipped, [])
            XCTAssertEqual(
                plan.params["inbox"]?.objectValue?["command"],
                .array([.string("/usr/bin/gh"), .string("api"), .string("notifications")])
            )
        }
    }

    func testASkippedSourcesParamsAreNeverExpanded() throws {
        // An unterminated template would throw if it were expanded.
        let def = try definition("""
        {"schemaVersion":1,
         "sources":{"e":{"use":"exec","when":"${settings.on}","with":{"command":["${oops"]}}},
         "view":{"type":"text","text":"x"}}
        """)
        XCTAssertEqual(try WorkflowEngine.sourcePlan(def, settings: .object([:])).skipped, ["e"])
        XCTAssertThrowsError(try WorkflowEngine.sourcePlan(def, settings: .object(["on": .bool(true)])))
    }

    func testWhenUsesTheSameTruthinessAsIfAndReadsStorageAndWidget() throws {
        let cases: [(String, Bool)] = [
            ("${0}", false), ("${1}", true), ("${''}", false), ("${'x'}", true),
            ("${settings.missing}", false), ("${storage.seen}", true), ("${widget.visible}", true),
            ("${not(widget.visible)}", false),
        ]
        for (when, runs) in cases {
            let def = try definition("""
            {"schemaVersion":1,"sources":{"v":{"use":"value","when":"\(when)","with":1}},
             "view":{"type":"text","text":"x"}}
            """)
            let plan = try WorkflowEngine.sourcePlan(
                def, settings: .object([:]),
                storage: .object(["seen": .array([.string("a")])]),
                widget: .object(["visible": .bool(true)])
            )
            XCTAssertEqual(plan.skipped.isEmpty, runs, when)
            XCTAssertEqual(plan.params["v"], runs ? .number(1) : nil, when)
        }
    }

    func testAWhenThatAloneReadsWidgetVisibleMarksTheWorkflowAsVisibilityAware() throws {
        // Only `when` mentions widget.visible: opening the card must still refresh.
        let gatedByVisibility = try definition("""
        {"schemaVersion":1,
         "sources":{"v":{"use":"value","when":"${widget.visible}","with":1}},
         "view":{"type":"text","text":"x"}}
        """)
        XCTAssertTrue(gatedByVisibility.readsWidgetVisibility)

        let gatedBySetting = try definition("""
        {"schemaVersion":1,
         "sources":{"v":{"use":"value","when":"${settings.on}","with":1}},
         "view":{"type":"text","text":"x"}}
        """)
        XCTAssertFalse(gatedBySetting.readsWidgetVisibility)
    }

    func testADefinitionWithoutWhenIsUnchanged() throws {
        let json = """
        {"schemaVersion":1,
         "sources":{"e":{"use":"exec","optional":true,"with":{"command":["/bin/echo","${settings.word}"]}}},
         "view":{"type":"text","text":"x"}}
        """
        let def = try definition(json)
        XCTAssertNil(def.sources["e"]?.when)
        let plan = try WorkflowEngine.sourcePlan(def, settings: .object(["word": .string("hi")]))
        XCTAssertEqual(plan.skipped, [])
        XCTAssertEqual(plan.params["e"], .object(["command": .array([.string("/bin/echo"), .string("hi")])]))
        // Re-encoding adds no `when` key.
        let encoded = try JSONEncoder().encode(def.sources["e"])
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("when"))
    }

    func testWhenSurvivesAnEncodeDecodeRoundTrip() throws {
        let source = WorkflowDefinition.SourceDef(use: "value", with: .number(1), when: "${settings.on}")
        let decoded = try JSONDecoder().decode(
            WorkflowDefinition.SourceDef.self, from: JSONEncoder().encode(source)
        )
        XCTAssertEqual(decoded, source)
    }

    func testASkippedSourceReadsNullWithANullErrorAndStillAllowsEmpty() throws {
        let def = try definition("""
        {"schemaVersion":1,
         "sources":{"inbox":{"use":"exec","when":"${false}","with":{"command":["/usr/bin/gh"]}}},
         "view":{"type":"vstack","children":
           {"forEach":"sources.inbox.items","as":"row","template":{"type":"text","text":"${row.title}"}}},
         "empty":{"type":"text","text":"${if(eq(errors.inbox, null), 'quiet', 'failed')}"}}
        """)
        let plan = try WorkflowEngine.sourcePlan(def, settings: .object([:]))
        var sources: [String: JSONValue] = [:]
        for id in plan.skipped { sources[id] = .null }
        let output = try WorkflowEngine.evaluate(def, sources: sources, settings: .object([:]))
        XCTAssertTrue(output.usedEmpty)
        XCTAssertEqual(output.viewTree.text, "quiet")
    }
}
