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
        XCTAssertEqual(
            WidgetRevealRouting.destination(
                widgetID: widget.id, isInstalled: true, pages: pages, popupIsShown: false,
                statusItemIsVisible: true, menuBarIsVisible: true, anchorIsVisible: true
            ),
            .openPopupOnPage(1)
        )
    }

    func testOpeningResultConsumesStartPageOnSuccessAndRestoresPagerOnFailure() {
        XCTAssertEqual(
            WidgetRevealRouting.finishOpening(didOpen: true, previousPage: 2), .revealAndConsumeStartPage
        )
        XCTAssertEqual(
            WidgetRevealRouting.finishOpening(didOpen: false, previousPage: 2), .restorePageAndRevealOnShelf(2)
        )
    }

    func testWidgetOutsideThePopupPagesRoutesDirectlyToTheBoard() {
        XCTAssertEqual(
            WidgetRevealRouting.destination(
                widgetID: "test.disabled", isInstalled: true, pages: [], popupIsShown: true,
                statusItemIsVisible: true, menuBarIsVisible: true, anchorIsVisible: true
            ),
            .revealOnShelf
        )
    }

    func testUnknownWidgetOpensThePopupWithoutAReveal() {
        XCTAssertEqual(
            WidgetRevealRouting.destination(
                widgetID: "test.missing", isInstalled: false, pages: [], popupIsShown: false,
                statusItemIsVisible: true, menuBarIsVisible: true, anchorIsVisible: true
            ),
            .openPopup
        )
    }

    func testAlreadyOpenPopupCanRevealWithoutAVisibleAnchor() throws {
        let widget = try waitingWidget()
        XCTAssertEqual(
            WidgetRevealRouting.destination(
                widgetID: widget.id, isInstalled: true,
                pages: [WidgetPage(group: "Weather", widgets: [widget])], popupIsShown: true,
                statusItemIsVisible: false, menuBarIsVisible: false, anchorIsVisible: false
            ),
            .revealInPopup
        )
    }

    func testClosedPopupRequiresTheStatusItemMenuBarAndAnchorToAllBeVisible() throws {
        let widget = try waitingWidget()
        let pages = [WidgetPage(group: "Weather", widgets: [widget])]
        for (statusItem, menuBar, anchor) in [(false, true, true), (true, false, true), (true, true, false)] {
            XCTAssertEqual(
                WidgetRevealRouting.destination(
                    widgetID: widget.id, isInstalled: true, pages: pages, popupIsShown: false,
                    statusItemIsVisible: statusItem, menuBarIsVisible: menuBar, anchorIsVisible: anchor
                ),
                .revealOnShelf,
                "Status item: \(statusItem), menu bar: \(menuBar), anchor: \(anchor)"
            )
        }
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
