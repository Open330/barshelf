import AppKit
import MenubucketCore
import XCTest
@testable import MenubucketApp

/// A widget added from the Gallery lands on its own page. The next plain
/// opening of the popup starts there, once. These cover the page lookup and
/// when the note is set and cleared, not the popup itself.
final class NewWidgetOpeningTests: XCTestCase {
    func testTheNewWidgetsPageIsFoundAndAWidgetOffThePagesHasNone() {
        let pages = [
            WidgetPage(group: "Everyday", widgets: []),
            WidgetPage(group: "System", widgets: [Self.loaded("dev.test.new")]),
        ]
        XCTAssertEqual(PopupStartPage.index(ofNewWidget: "dev.test.new", pages: pages), 1)
        XCTAssertNil(PopupStartPage.index(ofNewWidget: "dev.test.off", pages: pages))
        XCTAssertNil(PopupStartPage.index(ofNewWidget: "dev.test.new", pages: []))
    }

    /// Requires a disposable Foundation home, like `WidgetRemovalPurgeTests`.
    @MainActor
    func testANewWidgetIsRememberedUntilThePopupShowsIt() throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("barshelf-quality-home-"),
              WidgetRuntime.applicationSupportDirectory.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        _ = NSApplication.shared
        let ids = ["dev.test.new-widget-a", "dev.test.new-widget-b"]
        for id in ids {
            let folder = WidgetRuntime.userWidgetsRoot.appendingPathComponent(id)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
            try JSONEncoder().encode(Self.loaded(id).manifest).write(to: folder.appendingPathComponent("widget.json"))
        }
        let prefsFile = WidgetRuntime.applicationSupportDirectory.appendingPathComponent("new-widget-prefs.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: prefsFile) }
        let runtime = WidgetRuntime(appPrefs: AppPrefs(fileURL: prefsFile))
        runtime.loadWidgets()
        XCTAssertNil(runtime.unseenNewWidgetID, "widgets found at launch are not new")

        // Added while the popup is closed: another page does not clear it.
        runtime.noteNewWidget(ids[0])
        runtime.setVisibleWidgetIDs([ids[1]])
        runtime.popupOpened()
        XCTAssertEqual(runtime.unseenNewWidgetID, ids[0])
        runtime.setVisibleWidgetIDs([ids[0]])
        XCTAssertNil(runtime.unseenNewWidgetID, "shown, so the next opening is an ordinary one")

        runtime.noteNewWidget(ids[0])
        XCTAssertNil(runtime.unseenNewWidgetID, "already on screen when it was added")

        // The page left behind by a closed popup is not on screen.
        runtime.popupClosed()
        runtime.noteNewWidget(ids[0])
        XCTAssertEqual(runtime.unseenNewWidgetID, ids[0])
        runtime.popupOpened()
        XCTAssertNil(runtime.unseenNewWidgetID)
        runtime.popupClosed()

        // Removed before anyone saw it: a later reinstall is not "new" again.
        runtime.noteNewWidget(ids[0])
        runtime.loadWidgets()
        XCTAssertEqual(runtime.unseenNewWidgetID, ids[0], "a rescan keeps it")
        try FileManager.default.removeItem(at: WidgetRuntime.userWidgetsRoot.appendingPathComponent(ids[0]))
        runtime.loadWidgets()
        XCTAssertNil(runtime.unseenNewWidgetID)
    }

    private static func loaded(_ id: String) -> LoadedWidget {
        LoadedWidget(
            manifest: Manifest(schemaVersion: 1, id: id, name: id, entry: .init(kind: "exec"),
                               source: .init(command: ["/usr/bin/true"]),
                               permissions: .init(exec: [.init(command: "/usr/bin/true")])),
            directory: FileManager.default.temporaryDirectory
        )
    }
}
