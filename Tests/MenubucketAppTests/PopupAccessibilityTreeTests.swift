import AppKit
import MenubucketCore
import SwiftUI
import XCTest
@testable import MenubucketApp

/// The popup's accessibility tree, read in process from a hosted `RootView`
/// the way VoiceOver and the AX helper (`scripts/ax-acceptance.swift`) see
/// it: only the page on screen, one page menu, and no nameless unknowns.
@MainActor
final class PopupAccessibilityTreeTests: XCTestCase {
    private struct Element {
        let role: String
        let label: String
        let title: String
    }

    override func setUp() async throws {
        // SwiftUI builds its accessibility nodes only once an assistive
        // client says it is there; this is what such a client sets. Through
        // the selector, since the attribute setter is deprecated API.
        _ = NSApplication.shared
        Self.setEnhancedUserInterface(true)
    }

    override func tearDown() async throws {
        Self.setEnhancedUserInterface(false)
    }

    private static func setEnhancedUserInterface(_ on: Bool) {
        _ = NSApp.perform(Selector(("accessibilitySetValue:forAttribute:")),
                          with: NSNumber(value: on), with: "AXEnhancedUserInterface")
    }

    func testOnlyThePageOnScreenIsInTheAccessibilityTree() throws {
        let (host, pager) = try hostedShelf()
        pager.jump(to: 1, pageCount: 3)
        settle(host)
        var tree = elements(in: host)
        XCTAssertTrue(tree.contains { $0.label == "Card b.one" }, "the page on screen")
        XCTAssertFalse(tree.contains { $0.label == "Card a.one" || $0.label == "Card a.two" }, "the page before it")
        XCTAssertFalse(tree.contains { $0.label == "Card c.one" }, "the page after it")
        // The page's scroll area and the page dots; no empty ones left by
        // the pages off screen.
        XCTAssertEqual(tree.filter { $0.role == NSAccessibility.Role.scrollArea.rawValue }.count, 2)

        pager.jump(to: 2, pageCount: 3)
        settle(host)
        tree = elements(in: host)
        XCTAssertTrue(tree.contains { $0.label == "Card c.one" })
        XCTAssertFalse(tree.contains { $0.label == "Card b.one" })
    }

    func testSearchHidesEveryPage() throws {
        let (host, pager) = try hostedShelf()
        XCTAssertTrue(elements(in: host).contains { $0.label == "Card a.one" })
        pager.requestSearch()
        settle(host)
        let tree = elements(in: host)
        XCTAssertFalse(tree.contains { $0.label.hasPrefix("Card ") }, "the shelf behind the search overlay")
        XCTAssertFalse(tree.contains { $0.title.hasPrefix("Page: ") })
    }

    func testThePageMenuIsOneMenuButton() throws {
        let (host, _) = try hostedShelf()
        let menus = elements(in: host).filter { $0.title.hasPrefix("Page: ") }
        // The regression was two buttons for one menu. Whether an offscreen
        // host exposes the menu at all varies by macOS release (the CI image
        // exposes none), so only "never more than one" is asserted.
        XCTAssertLessThanOrEqual(menus.count, 1, "\(menus)")
        XCTAssertTrue(menus.allSatisfy { $0.role == NSAccessibility.Role.menuButton.rawValue })
    }

    func testWidgetImagesAreNamedImagesOrHidden() throws {
        let (host, _) = try hostedShelf()
        let tree = elements(in: host)
        let unknown = NSAccessibility.Role.unknown.rawValue
        XCTAssertEqual(tree.filter { $0.role == unknown && $0.label.isEmpty && $0.title.isEmpty }.count, 0,
                       "every unknown element has a name: \(tree.filter { $0.role == unknown }.map(\.label))")
        let image = NSAccessibility.Role.image.rawValue
        XCTAssertTrue(tree.contains { $0.role == image && $0.label == "OpenAI" }, "a labelled brand mark")
        XCTAssertTrue(tree.contains { $0.role == image && $0.label == "G" }, "a monogram")
        XCTAssertFalse(tree.contains { $0.label == "Claude" }, "an empty label marks the image decorative")
        XCTAssertTrue(tree.contains { $0.label == "Usage" }, "a stacked meter named by its label")
    }

    func testAPageChangeIsAnnouncedWithItsPositionAndName() throws {
        let (_, _, runtime) = try hostedShelfWithRuntime()
        XCTAssertEqual(RootView.pageChangeAnnouncement(pages: runtime.pages, index: 1), "Page 2 of 3, Beta")
        XCTAssertNil(RootView.pageChangeAnnouncement(pages: runtime.pages, index: 3))
        XCTAssertNil(RootView.pageChangeAnnouncement(pages: [], index: 0))
    }

    func testPageAccessibilityFollowsTheScreenAndTheSearch() {
        XCTAssertTrue(RootView.pageIsAccessible(isCurrent: true, searchPresented: false))
        XCTAssertFalse(RootView.pageIsAccessible(isCurrent: false, searchPresented: false))
        XCTAssertFalse(RootView.pageIsAccessible(isCurrent: true, searchPresented: true))
    }

    /// The shared icon picker as Create's Details step binds it: named icon
    /// buttons in one "Icons" group, with the chosen one marked selected.
    func testCreatesIconPickerNamesItsIcons() throws {
        var choice: String? = "cube.box"
        let picker = MenuBarIconPicker(icon: Binding(get: { choice }, set: { choice = $0 }),
                                       advancedPrompt: "SF Symbol name")
        let host = NSHostingView(rootView: picker.frame(width: 320))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 320, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { window.close() }
        settle(host)
        let tree = elements(in: host)
        let button = NSAccessibility.Role.button.rawValue
        XCTAssertTrue(tree.contains { $0.label == "Icons" }, "\(tree.map(\.label))")
        XCTAssertTrue(tree.contains { $0.role == button && $0.label == "Box" })
        XCTAssertTrue(tree.contains { $0.role == button && $0.label == "Grid" })
        XCTAssertFalse(tree.contains { $0.label.hasPrefix("Icon ") }, "no raw symbol names as labels")
    }

    // MARK: - Hosting

    /// Three pages (two cards, one, one), every card drawing the same tree.
    private func hostedShelf() throws -> (NSHostingView<RootView>, PagerState) {
        let (host, pager, _) = try hostedShelfWithRuntime()
        return (host, pager)
    }

    private func hostedShelfWithRuntime() throws -> (NSHostingView<RootView>, PagerState, WidgetRuntime) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("popup-ax-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let runtime = WidgetRuntime(
            appPrefs: AppPrefs(fileURL: root.appendingPathComponent("prefs.json")),
            permissionStore: PermissionStore(fileURL: root.appendingPathComponent("permissions.json"))
        )
        func widget(_ id: String, page: String, order: Int) throws -> LoadedWidget {
            let json = #"{"schemaVersion": 1, "id": "\#(id)", "name": "Card \#(id)", "entry": {"kind": "workflow"}}"#
            var manifest = try Manifest.decode(from: Data(json.utf8))
            manifest.bucket = Manifest.Bucket(group: page, order: order, size: "M")
            return LoadedWidget(manifest: manifest, directory: root)
        }
        let widgets = [
            try widget("a.one", page: "Alpha", order: 1), try widget("a.two", page: "Alpha", order: 2),
            try widget("b.one", page: "Beta", order: 1), try widget("c.one", page: "Gamma", order: 1),
        ]
        let tree = try JSONDecoder().decode(UINode.self, from: Data(#"""
        {"type": "vstack", "children": [
          {"type": "hstack", "children": [
            {"type": "image", "source": {"kind": "brand", "name": "claude"}, "accessibilityLabel": ""},
            {"type": "text", "text": "Claude account"}
          ]},
          {"type": "image", "source": {"kind": "brand", "name": "codex"}, "accessibilityLabel": "OpenAI"},
          {"type": "image", "source": {"kind": "monogram", "monogram": "G"}},
          {"type": "image", "source": {"kind": "unsupported"}},
          {"type": "progress", "label": "Usage", "segments": [{"value": 0.3, "label": "User"}, {"value": 0.2}]}
        ]}
        """#.utf8))
        runtime.prefs.dismissWelcome()
        runtime.stagePreview(widgets: widgets, renders: widgets.map {
            WidgetSnapshot(widgetID: $0.id, viewTree: tree, updatedAt: Date())
        })
        XCTAssertEqual(runtime.pages.map(\.id), ["Alpha", "Beta", "Gamma"])

        let pager = PagerState()
        pager.maxHeight = 600
        let host = NSHostingView(rootView: RootView(runtime: runtime, pager: pager))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 360, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { window.close() }
        settle(host)
        XCTAssertTrue(elements(in: host).contains { $0.role == NSAccessibility.Role.button.rawValue },
                      "SwiftUI built the popup's accessibility tree")
        return (host, pager, runtime)
    }

    /// SwiftUI builds and updates its accessibility nodes over a few run
    /// loop turns after it is first asked for them.
    private func settle(_ host: NSView) {
        for _ in 0..<4 {
            _ = host.accessibilityChildren()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// Every element below `host`, as an AX client gets them (ignored ones
    /// replaced by their children). SwiftUI's nodes are not typed as
    /// `NSAccessibilityElementProtocol`, so they are asked by selector.
    private func elements(in host: NSView) -> [Element] {
        var found: [Element] = []
        func text(_ object: NSObject, _ name: String) -> String {
            let selector = Selector(name)
            guard object.responds(to: selector),
                  let value = object.perform(selector)?.takeUnretainedValue() else { return "" }
            if let attributed = value as? NSAttributedString { return attributed.string }
            return value as? String ?? "\(value)"
        }
        func visit(_ element: Any, depth: Int) {
            guard depth < 40, let object = element as? NSObject else { return }
            found.append(Element(
                role: text(object, "accessibilityRole"),
                label: text(object, "accessibilityLabel"),
                title: text(object, "accessibilityTitle")
            ))
            let selector = Selector(("accessibilityChildren"))
            let children = object.responds(to: selector)
                ? object.perform(selector)?.takeUnretainedValue() as? [Any] ?? []
                : []
            for child in NSAccessibility.unignoredChildren(from: children) {
                visit(child, depth: depth + 1)
            }
        }
        visit(host, depth: 0)
        return found
    }
}
