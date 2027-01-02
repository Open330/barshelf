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

    // MARK: macOS 27, measured on 27.3 (1024×768, menu bar 30 points)

    private let mac27 = Area(frame: NSRect(x: 0, y: 0, width: 1024, height: 768))
    private let bar27 = NSRect(x: 0, y: 738, width: 1024, height: 30)
    private let item27 = NSRect(x: 475, y: 738, width: 106, height: 30)

    /// Pushed behind «, an item keeps its old frame and is no longer drawn.
    func testItemBehindTheOverflowButtonIsHiddenThoughItsFrameIsOnScreen() {
        XCTAssertTrue(MenuBarVisibility.isVisible(itemFrame: item27, screens: [mac27]), "the frame alone cannot tell")
        XCTAssertEqual(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [mac27], menuBars: [bar27]), true)
        XCTAssertEqual(MenuBarVisibility.isHidden(itemFrame: item27, drawn: true, screens: [mac27], menuBars: [bar27]), false)
    }

    /// An item that never had room: parked below the screen, reported drawn.
    func testItemParkedBelowTheScreenIsHiddenThoughReportedDrawn() {
        let parked = NSRect(x: 0, y: -30, width: 56, height: 30)
        XCTAssertEqual(MenuBarVisibility.isHidden(itemFrame: parked, drawn: true, screens: [mac27], menuBars: [bar27]), true)
    }

    /// In front of a full-screen app nothing is drawn, for want of a menu bar.
    func testNothingIsConcludedWhileTheItemsScreenShowsNoMenuBar() {
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [mac27], menuBars: []))
        let other = Area(frame: NSRect(x: 1024, y: 0, width: 1920, height: 1080))
        let otherBar = NSRect(x: 1024, y: 1050, width: 1920, height: 30)
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [mac27, other], menuBars: [otherBar]))
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [], menuBars: [bar27]))
    }

    /// Beside a screen with its menu bar showing, a second one has a
    /// full-screen app and its items are slid above the top edge.
    func testAnItemAboveTheSecondScreenIsNotJudgedByTheFirstScreensMenuBar() {
        let other = Area(frame: NSRect(x: 1024, y: 0, width: 1920, height: 1080))
        let above = NSRect(x: 2000, y: 1080, width: 106, height: 30)
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: above, drawn: false, screens: [mac27, other], menuBars: [bar27]))
    }

    /// The same with the screens stacked: slid above the lower one, the item
    /// is at the bottom of the upper one, whose menu bar is showing.
    func testAnItemSlidOntoTheScreenAboveIsNotJudgedByItsMenuBar() {
        let upper = Area(frame: NSRect(x: 0, y: 768, width: 1920, height: 1080))
        let upperBar = NSRect(x: 0, y: 1818, width: 1920, height: 30)
        let slid = NSRect(x: 475, y: 768, width: 106, height: 30)
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: slid, drawn: false, screens: [mac27, upper], menuBars: [upperBar]))
    }

    /// A screen saver or a break timer in front of the menu bar.
    func testNothingIsConcludedWhileAWindowCoversTheItem() {
        XCTAssertNil(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [mac27], menuBars: [bar27], covers: [mac27.frame]))
        let pointer = NSRect(x: 470, y: 740, width: 28, height: 40)
        XCTAssertEqual(MenuBarVisibility.isHidden(itemFrame: item27, drawn: false, screens: [mac27], menuBars: [bar27], covers: [pointer]), true)
    }

    /// VoiceOver's clear window spans the screen for as long as it runs.
    func testVoiceOversWindowDoesNotCountAsACover() {
        XCTAssertFalse(MenuBarVisibility.canCover(owner: "com.apple.VoiceOver"))
        XCTAssertTrue(MenuBarVisibility.canCover(owner: "com.apple.ScreenSaver.Engine"))
        XCTAssertTrue(MenuBarVisibility.canCover(owner: nil))
    }

    func testANewlyHiddenItemIsReportedOnlyWhenALaterReadingAgrees() {
        XCTAssertTrue(MenuBarVisibility.conclude(true, before: false, suspectedFor: nil) == (false, true))
        XCTAssertTrue(MenuBarVisibility.conclude(true, before: false, suspectedFor: 0.5) == (false, true))
        XCTAssertTrue(MenuBarVisibility.conclude(true, before: false, suspectedFor: 2) == (true, false))
        XCTAssertTrue(MenuBarVisibility.conclude(true, before: true, suspectedFor: nil) == (true, false))
        XCTAssertTrue(MenuBarVisibility.conclude(false, before: true, suspectedFor: nil) == (false, false))
        XCTAssertTrue(MenuBarVisibility.conclude(nil, before: true, suspectedFor: 9) == (true, false))
        XCTAssertTrue(MenuBarVisibility.conclude(nil, before: false, suspectedFor: 9) == (false, false))
    }

    func testOnlyAStripAlongTheWholeTopEdgeIsAMenuBar() {
        XCTAssertTrue(MenuBarVisibility.isMenuBar(bar27, of: mac27.frame))
        XCTAssertFalse(MenuBarVisibility.isMenuBar(bar27.offsetBy(dx: 0, dy: 30), of: mac27.frame), "slid away")
        XCTAssertFalse(MenuBarVisibility.isMenuBar(mac27.frame, of: mac27.frame), "a window over the whole screen")
        XCTAssertFalse(MenuBarVisibility.isMenuBar(NSRect(x: 200, y: 738, width: 400, height: 30), of: mac27.frame))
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
        XCTAssertFalse(after.contains("«"))
        XCTAssertTrue(MenuBarHiddenBanner.mainHiddenMessage(menuBarHasSwitches: true, hasMoreButton: true).contains("«"))
    }
}
