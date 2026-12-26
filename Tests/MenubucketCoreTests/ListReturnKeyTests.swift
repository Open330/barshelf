import XCTest
@testable import MenubucketCore

/// Return in a list's search field, and when a copied value expires.
final class ListReturnKeyTests: XCTestCase {
    private func row(_ name: String, _ actions: NodeAction..., hidden: NodeAction? = nil) -> UINode {
        UINode(type: "hstack", children: [UINode(type: "text", text: name)]
            + actions.map { UINode(type: "button", title: "Go", action: $0) }
            + (hidden.map { [UINode(type: "button", hidden: true, action: $0)] } ?? []))
    }

    private let copy = NodeAction(type: "copyText", value: "1")

    func testOnlyMatchWithOneSafeActionIsPressed() {
        let rows = [row("GitHub", copy), row("GitLab", NodeAction(type: "openURL", url: "https://example.com"))]
        XCTAssertEqual(UINode.returnKeyAction(in: rows, query: "hub"), copy)
        XCTAssertEqual(UINode.returnKeyAction(in: rows, query: "lab")?.type, "openURL")
        XCTAssertNil(UINode.returnKeyAction(in: rows, query: "git"), "two matches: which one is a guess")
        XCTAssertNil(UINode.returnKeyAction(in: rows, query: "nothing"))
    }

    func testAnEmptyQueryPressesNothingEvenWithOneRow() {
        XCTAssertNil(UINode.returnKeyAction(in: [row("GitHub", copy)], query: ""))
        XCTAssertNil(UINode.returnKeyAction(in: [row("GitHub", copy)], query: "  "))
    }

    func testCommandsQuittingAndVaultActionsNeedAClick() {
        for type in ["run", "quitApp", "vaultCopy", "event", "refresh", "openSettings"] {
            XCTAssertNil(UINode.returnKeyAction(in: [row("web", NodeAction(type: type, value: "x"))], query: "web"), type)
        }
    }

    func testARowWithTwoActionsPressesNeitherButAHiddenOneDoesNotCount() {
        XCTAssertNil(UINode.returnKeyAction(
            in: [row("web", copy, NodeAction(type: "run", command: ["docker", "stop", "web"]))], query: "web"))
        XCTAssertEqual(UINode.returnKeyAction(
            in: [row("web", copy, hidden: NodeAction(type: "openURL"))], query: "web"), copy)
    }

    func testExpiryRoundTripsAndStartsAtItsMoment() throws {
        let action = try JSONDecoder().decode(NodeAction.self, from: Data(
            #"{"type":"copyText","value":"1","expiresAt":1783442430000}"#.utf8))
        XCTAssertEqual(try JSONDecoder().decode(NodeAction.self, from: JSONEncoder().encode(action)), action)
        let expiry = Date(timeIntervalSince1970: 1_783_442_430)
        XCTAssertFalse(action.isExpired(at: expiry.addingTimeInterval(-0.001)))
        XCTAssertTrue(action.isExpired(at: expiry))
        XCTAssertFalse(copy.isExpired(at: .distantFuture))
    }
}
