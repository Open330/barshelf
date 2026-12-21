import XCTest
@testable import MenubucketCore

/// The shipped Project Status "Last commit" tile: at half width the short
/// hash leaves the label's row ("Last / commit" beside it before) for the
/// line with the commit's time; full width keeps it as a badge.
final class ProjectStatusCommitTileTests: XCTestCase {
    private func tile(size: String, locale: String = "en") throws -> UINode {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/project-status", isDirectory: true)
        var workflow = try WorkflowDefinition.decode(from: Data(contentsOf: directory.appendingPathComponent("workflow.json")))
        if locale == "ko" {
            let manifest = try Manifest.decode(from: Data(contentsOf: directory.appendingPathComponent("widget.json")))
            workflow = try XCTUnwrap(manifest.localization(for: "ko")).workflow(workflow)
        }
        let git: JSONValue = .object([
            "status": .string("ok"), "folder": .string("barshelf"), "path": .string("/Users/example/barshelf"),
            "branch": .string("main"), "detached": .bool(false), "oid": .string("511b378"),
            "upstream": .string(""), "ahead": .number(0), "behind": .number(0), "changed": .number(0),
            "hasCommit": .bool(true), "commitHash": .string("511b378"), "commitSubject": .string("Ship it"),
            "commitMs": .number(1_796_730_900_000), "remoteURL": .string(""), "remoteHost": .string(""), "github": .bool(false),
        ])
        let tree = try WorkflowEngine.evaluate(
            workflow, sources: ["git": git], settings: .object(["projectDirectory": .string("/Users/example/barshelf")]),
            widget: .object(["locale": .string(locale), "size": .string(size)]), nowMs: 1_796_731_200_000
        ).viewTree
        func walk(_ node: UINode) -> [UINode] { [node] + (node.children ?? []).flatMap(walk) }
        let label = locale == "ko" ? "마지막 커밋" : "Last commit"
        return try XCTUnwrap(walk(tree).first { $0.children?.first?.children?.first?.text == label })
    }

    private func visible(_ node: UINode) -> [UINode] {
        node.hidden == true ? [] : [node] + (node.children ?? []).flatMap(visible)
    }

    func testHalfWidthMovesTheHashUnderTheSubject() throws {
        for locale in ["en", "ko"] {
            let half = try tile(size: "S", locale: locale)
            let header = try XCTUnwrap(half.children?.first)
            // The label alone on its row.
            XCTAssertEqual(visible(header).count, 2, locale)
            XCTAssertFalse(visible(half).contains { $0.type == "badge" }, locale)
            let when = try XCTUnwrap(half.children?.last?.text)
            XCTAssertTrue(when.hasPrefix("511b378 · "), "\(locale): \(when)")
        }
    }

    func testFullWidthKeepsTheBadge() throws {
        let full = try tile(size: "M")
        XCTAssertTrue(visible(full).contains { $0.type == "badge" && $0.text == "511b378" })
        XCTAssertFalse(try XCTUnwrap(full.children?.last?.text).contains("511b378"))
    }
}
