import XCTest
@testable import MenubucketCore

/// The System card's two layouts (R3-3): a new install's short card, CPU and
/// memory, with every reading still in the card its menu bar item opens; and
/// the full sheet everyone who installed earlier keeps.
final class SystemDetailTests: XCTestCase {
    private var widgetDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/system")
    }

    private func manifest() throws -> Manifest {
        try Manifest.decode(from: Data(contentsOf: widgetDirectory.appendingPathComponent("widget.json")))
    }

    /// The shipped workflow rendered as the host stores it, with the
    /// manifest's defaults under `settings`.
    private func render(_ settings: [String: String] = [:]) throws -> WidgetSnapshot {
        let definition = try WorkflowDefinition.decode(
            from: Data(contentsOf: widgetDirectory.appendingPathComponent("workflow.json"))
        )
        var merged = try manifest().settingsDefaults().objectValue ?? [:]
        for (key, value) in settings { merged[key] = .string(value) }
        let sources: [String: JSONValue] = [
            "data": .object([
                "cpu": .object(["usage": .number(23), "user": .number(15), "system": .number(8),
                                "coreMax": .number(61), "coreCount": .number(10),
                                "loadAverage": .object(["1m": .number(2.4)])]),
                "memory": .object(["usage": .number(64), "used": .number(11e9), "total": .number(17e9),
                                   "free": .number(6e9), "pressure": .string("normal")]),
                "disk": .object(["usage": .number(40), "free": .number(300e9)]),
            ]),
            "top": .object(["processes": .array([])]),
        ]
        let output = try WorkflowEngine.evaluate(
            definition, sources: sources, settings: .object(merged),
            widget: .object(["locale": .string("en"), "size": .string("M"), "visible": .bool(true)])
        )
        var snapshot = WidgetSnapshot(widgetID: "dev.barshelf.system")
        snapshot.setTree(output.viewTree)
        return snapshot
    }

    private func texts(_ node: UINode?) -> [String] {
        guard let node, node.hidden != true else { return [] }
        var out = node.text.map { [$0] } ?? []
        for child in (node.children ?? []) + (node.items ?? []) { out += texts(child) }
        return out + texts(node.child?.node)
    }

    private func heroSizes(_ node: UINode?) -> [Double] {
        guard let node, node.hidden != true else { return [] }
        var out = node.type == "text" ? node.size.map { [$0] } ?? [] : []
        for child in (node.children ?? []) + (node.items ?? []) { out += heroSizes(child) }
        return out
    }

    func testTheManifestDefaultKeepsTheFullSheet() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest.settingsDefaults().objectValue?["detail"], .string("detailed"),
                       "people who installed before the short card keep the layout they had")
        XCTAssertEqual(manifest.settings?.first(where: { $0.key == "detail" })?.options, ["simple", "detailed"])
    }

    func testDetailedShowsEveryReadingEverywhere() throws {
        let snapshot = try render()
        let shown = texts(snapshot.viewTree)
        XCTAssertTrue(shown.contains("Load average (1 min)"))
        XCTAssertTrue(shown.contains("Busiest core"))
        XCTAssertTrue(shown.contains("Pressure"))
        XCTAssertFalse(shown.contains("Memory used"), "the short card is not in the sheet")
        XCTAssertNil(snapshot.menuBarCardTree, "one tree for the page and the menu bar card")
        XCTAssertEqual(snapshot.treeForMenuBarCard, snapshot.viewTree)
        XCTAssertTrue(heroSizes(snapshot.viewTree).isEmpty, "the sheet has no big number")
    }

    func testSimpleIsOneCPUReadingAndMemory() throws {
        let snapshot = try render(["detail": "simple"])
        let shown = texts(snapshot.viewTree)
        XCTAssertEqual(shown, ["23%", "CPU", "Memory used", "64%"])
        XCTAssertEqual(heroSizes(snapshot.viewTree), [34], "CPU is the card's one big reading")
        XCTAssertTrue(snapshot.viewTree?.showsReading("23%", minimumSize: 20) == true)
    }

    func testSimpleKeepsEveryReadingInTheMenuBarCard() throws {
        let snapshot = try render(["detail": "simple"])
        let card = try XCTUnwrap(snapshot.menuBarCardTree)
        let shown = texts(card)
        XCTAssertTrue(shown.contains("Load average (1 min)"))
        XCTAssertTrue(shown.contains("Busiest core"))
        XCTAssertFalse(shown.contains("Memory used"), "the short card is left out of the menu bar card")
        XCTAssertEqual(card.action, snapshot.viewTree?.action, "both open Activity Monitor")
        XCTAssertFalse(card.showsReading("23%", minimumSize: 20),
                       "the menu bar card keeps its own big CPU reading")
    }

    func testSnapshotsWithTheMenuBarCardTreeRoundTrip() throws {
        let snapshot = try render(["detail": "simple"])
        let restored = try WidgetSnapshot.deserialize(snapshot.serialized())
        XCTAssertEqual(restored.viewTree, snapshot.viewTree)
        XCTAssertEqual(restored.menuBarCardTree, snapshot.menuBarCardTree)
    }

    // MARK: The split itself

    func testTheSplitDropsNodesWhereTheyDoNotBelong() {
        let tree = UINode(type: "vstack", children: [
            UINode(type: "text", text: "page"),
            { var n = UINode(type: "text", text: "short"); n.menuBarCard = "hide"; return n }(),
            { var n = UINode(type: "text", text: "full"); n.menuBarCard = "only"; return n }(),
            { var n = UINode(type: "text", text: "both"); n.menuBarCard = ""; return n }(),
        ])
        XCTAssertEqual(texts(tree.forMenuBarCard(false)), ["page", "short", "both"])
        XCTAssertEqual(texts(tree.forMenuBarCard(true)), ["page", "full", "both"])

        var snapshot = WidgetSnapshot(widgetID: "w")
        snapshot.setTree(tree)
        XCTAssertEqual(texts(snapshot.viewTree), ["page", "short", "both"])
        XCTAssertEqual(texts(snapshot.treeForMenuBarCard), ["page", "full", "both"])

        snapshot.setTree(UINode(type: "text", text: "plain"))
        XCTAssertNil(snapshot.menuBarCardTree, "a tree that is not split clears the old card tree")
    }

    func testATaggedRootIsNeverDropped() {
        for tag in ["only", "hide"] {
            var root = UINode(type: "vstack", children: [UINode(type: "text", text: "reading")])
            root.menuBarCard = tag
            var snapshot = WidgetSnapshot(widgetID: "w")
            snapshot.setTree(root)
            XCTAssertNotNil(snapshot.viewTree, "\(tag): a root-only tag must not leave the page with no tree")
            XCTAssertEqual(texts(snapshot.viewTree), ["reading"])
            XCTAssertEqual(texts(snapshot.treeForMenuBarCard), ["reading"])
            XCTAssertNil(snapshot.menuBarCardTree)
        }
    }

    // MARK: Seeding

    func testANewInstallsSystemStarterIsTheShortCard() {
        XCTAssertEqual(StarterWidgetSeeder.starterSettingOverrides(name: "system", stored: [:]),
                       ["detail": .string("simple")])
        XCTAssertTrue(StarterWidgetSeeder.starterSettingOverrides(
            name: "system", stored: ["detail": .string("detailed")]
        ).isEmpty, "a setting already stored is never overwritten")
        XCTAssertTrue(StarterWidgetSeeder.starterSettingOverrides(name: "today", stored: [:]).isEmpty)
        XCTAssertTrue(StarterWidgetSeeder.starterWidgetNames.contains("system"))
    }
}
