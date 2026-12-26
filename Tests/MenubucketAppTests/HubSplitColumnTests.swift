import AppKit
import SwiftUI
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// The BarShelf window's columns stay inside it: the sidebar keeps its width
/// and the Shelf's inspector fits once it has slid in. The renderer once
/// captured the inspector halfway, the sidebar a sliver and the inspector
/// past the window's edge.
@MainActor
final class HubSplitColumnTests: XCTestCase {
    func testOverflowSpotsAColumnPastTheEdgeAndASliverSidebar() {
        func split(_ widths: [CGFloat]) -> NSSplitView {
            let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 1040, height: 720))
            split.isVertical = true
            var x: CGFloat = 0
            for width in widths {
                let column = NSView(frame: NSRect(x: x, y: 0, width: width, height: 720))
                split.addArrangedSubview(column)
                column.frame = NSRect(x: x, y: 0, width: width, height: 720)
                x += width + 1
            }
            return split
        }
        XCTAssertNil(HubScreenshotMode.splitColumnOverflow(in: split([200, 839])))
        XCTAssertNotNil(HubScreenshotMode.splitColumnOverflow(in: split([30, 1250])), "past the trailing edge")
        XCTAssertNotNil(HubScreenshotMode.splitColumnOverflow(in: split([30, 1000])), "sliver sidebar")
    }

    /// Requires a disposable Foundation home: run with CFFIXED_USER_HOME set
    /// to a barshelf-quality-home-* directory.
    func testShelfInspectorFitsBesideAFullWidthSidebar() throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("barshelf-quality-home-"),
              WidgetRuntime.applicationSupportDirectory.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        _ = NSApplication.shared
        let manifest = Manifest(schemaVersion: 1, id: "dev.test.hub-split", name: "Hub split",
                                entry: .init(kind: "workflow"))
        let folder = WidgetRuntime.userWidgetsRoot.appendingPathComponent(manifest.id)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("widget.json"))
        try Data(#"{"schemaVersion":1,"sources":{},"view":{"type":"text","text":"x"}}"#.utf8)
            .write(to: folder.appendingPathComponent("workflow.json"))

        let prefsFile = WidgetRuntime.applicationSupportDirectory.appendingPathComponent("hub-split-prefs.json")
        defer { try? FileManager.default.removeItem(at: prefsFile) }
        let prefs = AppPrefs(fileURL: prefsFile)
        let runtime = WidgetRuntime(appPrefs: prefs)
        runtime.loadWidgets()
        XCTAssertTrue(runtime.widgets.contains { $0.id == manifest.id })

        let model = HubModel(tab: .shelf)
        model.settingsWidgetID = manifest.id
        let size = NSSize(width: 1040, height: 720)
        let displayIsAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let hosting = NSHostingView(rootView: HubView(runtime: runtime, appPrefs: prefs, model: model)
            .frame(width: size.width, height: size.height)
            // Animations do not advance while the display sleeps, so the
            // inspector would stay closed. Awake, it slides in as it does in
            // the app and `settleSplitColumns` has to wait for it.
            .transaction {
                guard displayIsAsleep else { return }
                $0.animation = nil
                $0.disablesAnimations = true
            })
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        addTeardownBlock { window.close() }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        HubScreenshotMode.settleSplitColumns(in: hosting)

        XCTAssertNil(HubScreenshotMode.splitColumnOverflow(in: hosting, minimumSidebar: 180))
        let splits = Self.splitViews(in: hosting)
        // Its ideal is 200 pt; macOS releases differ by a few points (208 on
        // the CI image), so check it stays a full sidebar, not a sliver.
        XCTAssertTrue((180...240).contains(splits.first?.arrangedSubviews.first?.frame.width ?? 0),
                      "the sidebar keeps about its ideal width")
        // The detail column splits again into the board and the inspector.
        let inspector = try XCTUnwrap(splits.dropFirst().first?.arrangedSubviews.last)
        XCTAssertFalse(inspector.isHidden, "the inspector opened for the requested widget")
        XCTAssertTrue((320...480).contains(inspector.frame.width), "inspector \(inspector.frame)")
    }

    /// A new user's Shelf: the desktop tip is showing. The split view measured
    /// the tip's text at no width, asked for a page taller than the window,
    /// and on macOS 27 the whole page went past the window's edges.
    /// Requires a disposable Foundation home, as above.
    func testShelfWithTheDesktopTipFitsTheSmallestWindow() throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("barshelf-quality-home-"),
              WidgetRuntime.applicationSupportDirectory.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        _ = NSApplication.shared
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-shelf-tip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let tipKey = "desktopWidgetTipDismissed"
        let dismissed = UserDefaults.standard.object(forKey: tipKey)
        UserDefaults.standard.set(false, forKey: tipKey)
        addTeardownBlock {
            UserDefaults.standard.set(dismissed, forKey: tipKey)
            try? FileManager.default.removeItem(at: container)
        }
        let prefs = AppPrefs(fileURL: container.appendingPathComponent("prefs.json"))
        let runtime = WidgetRuntime(
            appPrefs: prefs,
            sharedShelf: SharedShelfPublisher(container: container, reload: {}, placementProbe: nil)
        )
        XCTAssertTrue(runtime.desktopWidgetsEnabled, "the tip shows only where desktop widgets work")

        // The window's minimum size (`HubWindowController`).
        let size = NSSize(width: 840, height: 560)
        let hosting = NSHostingView(rootView: HubView(runtime: runtime, appPrefs: prefs, model: HubModel(tab: .shelf)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        addTeardownBlock { @MainActor in window.close() }
        window.setContentSize(size)
        hosting.layoutSubtreeIfNeeded()

        XCTAssertLessThanOrEqual(hosting.fittingSize.height, size.height)
    }

    private static func splitViews(in view: NSView) -> [NSSplitView] {
        ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splitViews(in: $0) }
    }
}
