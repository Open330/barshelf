import AppKit
import XCTest
@testable import MenubucketApp

final class MenuBarVisibilityTests: XCTestCase {
    private typealias Area = MenuBarVisibility.ScreenArea

    /// A 1512×982 MacBook with a notch: the menu bar either side of a
    /// 200-point notch in the middle (AppKit coordinates, origin bottom left).
    private let notched = Area(
        frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
        leftOfNotch: NSRect(x: 0, y: 950, width: 656, height: 32),
        rightOfNotch: NSRect(x: 856, y: 950, width: 656, height: 32)
    )
    private let external = Area(frame: NSRect(x: 1512, y: 0, width: 2560, height: 1440))

    private func item(x: CGFloat, y: CGFloat = 950, width: CGFloat = 24) -> NSRect {
        NSRect(x: x, y: y, width: width, height: 32)
    }

    func testItemBesideTheNotchIsVisible() {
        XCTAssertTrue(MenuBarVisibility.isVisible(itemFrame: item(x: 1200), screens: [notched]))
        XCTAssertTrue(MenuBarVisibility.isVisible(itemFrame: item(x: 300), screens: [notched]))
    }

    func testItemBehindTheNotchIsHidden() {
        XCTAssertFalse(MenuBarVisibility.isVisible(itemFrame: item(x: 740), screens: [notched]))
    }

    /// What macOS 26 does with items it has no room for on a notched
    /// MacBook: parks them at the notch's right edge, mostly underneath.
    /// Measured on a 1710-point display with the notch at 751–959.
    func testItemParkedAtTheNotchEdgeIsHidden() {
        let macBook = Area(
            frame: NSRect(x: 0, y: 0, width: 1710, height: 1112),
            leftOfNotch: NSRect(x: 0, y: 1074.5, width: 751, height: 37.5),
            rightOfNotch: NSRect(x: 959, y: 1074.5, width: 751, height: 37.5)
        )
        XCTAssertFalse(MenuBarVisibility.isVisible(
            itemFrame: NSRect(x: 927, y: 1074, width: 71, height: 38), screens: [macBook]))
        XCTAssertTrue(MenuBarVisibility.isVisible(
            itemFrame: NSRect(x: 1300, y: 1074, width: 71, height: 38), screens: [macBook]))
    }

    /// Where macOS puts an item it has no room for: off every screen (seen at
    /// y = -26, below a 1440-point display, on macOS 26).
    func testItemOffEveryScreenIsHidden() {
        XCTAssertFalse(MenuBarVisibility.isVisible(itemFrame: item(x: 1838, y: -26), screens: [notched, external]))
        XCTAssertFalse(MenuBarVisibility.isVisible(itemFrame: item(x: -40), screens: [notched]))
    }

    func testItemOnAScreenWithoutANotchIsVisible() {
        XCTAssertTrue(MenuBarVisibility.isVisible(itemFrame: item(x: 3000, y: 1410), screens: [notched, external]))
    }

    /// A full-screen app or an auto-hidden menu bar slides every item above
    /// the screen; that is not "no room".
    func testItemAboveTheScreenIsNotReportedHidden() {
        XCTAssertTrue(MenuBarVisibility.isVisible(itemFrame: item(x: 1200, y: 982), screens: [notched]))
    }

    func testNotchAreasRelativeToTheirScreenAreMadeGlobal() {
        let screen = NSRect(x: 2560, y: 0, width: 1512, height: 982)
        let relative = NSRect(x: 856, y: 950, width: 656, height: 32)
        XCTAssertEqual(MenuBarVisibility.global(relative, on: screen).minX, 3416)
        let alreadyGlobal = NSRect(x: 3416, y: 950, width: 656, height: 32)
        XCTAssertEqual(MenuBarVisibility.global(alreadyGlobal, on: screen), alreadyGlobal)
    }

    func testZeroWidthItemIsHidden() {
        XCTAssertFalse(MenuBarVisibility.isVisible(itemFrame: item(x: 1200, width: 0), screens: [notched]))
    }

    @MainActor
    func testRemovingAnItemKeepsItsSavedPosition() throws {
        let suite = "menubar-position-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "NSStatusItem Preferred Position BarShelf.cpu"

        MenuBarController.keepingSavedPosition(of: "cpu", in: defaults) {}
        XCTAssertNil(defaults.object(forKey: key), "none saved, none written")

        defaults.set(312.5, forKey: key)
        MenuBarController.keepingSavedPosition(of: "cpu", in: defaults) { defaults.removeObject(forKey: key) }
        XCTAssertEqual(defaults.double(forKey: key), 312.5)

        MenuBarController.keepingSavedPosition(of: "cpu", in: defaults) { defaults.set(200.0, forKey: key) }
        XCTAssertEqual(defaults.double(forKey: key), 200, "a newer position stays")
    }

    /// Only macOS 26 and later has a switch that hides an app's item, so only
    /// there does the message send someone to it.
    @MainActor
    func testHiddenIconMessageNamesTheSwitchOnlyWhereThereIsOne() {
        let before = MenuBarHiddenBanner.mainHiddenMessage(menuBarHasSwitches: false)
        let after = MenuBarHiddenBanner.mainHiddenMessage(menuBarHasSwitches: true)
        XCTAssertFalse(before.contains("System Settings ▸ Menu Bar"))
        XCTAssertTrue(after.hasPrefix(before))
        XCTAssertTrue(after.contains("System Settings ▸ Menu Bar"))
    }
}
