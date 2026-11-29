import MenubucketCore
import XCTest
@testable import MenubucketApp

final class WidgetRevealRoutingTests: XCTestCase {
    func testFindsAndRevealsTheCardOnItsPopupPageBeforeAnyApproval() throws {
        let widget = try waitingWidget()
        XCTAssertTrue(PermissionStore.requiresApproval(for: widget.manifest))
        let pages = [
            WidgetPage(group: "Everyday", widgets: []),
            WidgetPage(group: "Weather", widgets: [widget]),
        ]
        var actions: [String] = []

        WidgetRevealRouting.reveal(
            widgetID: widget.id, pages: pages,
            openPopup: {
                actions.append("open page \($0)")
                return true
            },
            revealInPopup: { actions.append("reveal \($0)") },
            revealInShelf: { _ in XCTFail("The widget can be revealed in the popup") }
        )

        XCTAssertEqual(actions, ["open page 1", "reveal \(widget.id)"])
    }

    func testOpeningFailureSelectsTheWidgetOnTheShelfBoard() throws {
        let widget = try waitingWidget()
        var selected: String?
        WidgetRevealRouting.reveal(
            widgetID: widget.id, pages: [WidgetPage(group: "Weather", widgets: [widget])],
            openPopup: { _ in false },
            revealInPopup: { _ in XCTFail("A closed popup cannot reveal a card") },
            revealInShelf: { selected = $0 }
        )
        XCTAssertEqual(selected, widget.id)
    }

    func testWidgetOutsideThePopupPagesRoutesDirectlyToTheBoard() {
        var selected: String?
        WidgetRevealRouting.reveal(
            widgetID: "test.disabled", pages: [WidgetPage(group: "Weather", widgets: [])],
            openPopup: { _ in
                XCTFail("No popup page contains the card")
                return false
            },
            revealInPopup: { _ in XCTFail("There is no card to reveal") },
            revealInShelf: { selected = $0 }
        )
        XCTAssertEqual(selected, "test.disabled")
    }

    private func waitingWidget() throws -> LoadedWidget {
        let manifest = try Manifest.decode(from: Data("""
            {"schemaVersion": 1, "id": "test.weather", "name": "Weather", "version": "1.0.0",
             "entry": {"kind": "workflow", "main": "workflow.json"},
             "permissions": {"network": ["example.com"]}}
            """.utf8))
        return LoadedWidget(manifest: manifest, directory: FileManager.default.temporaryDirectory)
    }
}
