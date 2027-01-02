import AppKit
import MenubucketCore
import XCTest
@testable import MenubucketApp

@MainActor
final class MenuBarSqueezeTests: XCTestCase {
    private let steps: [MenuBarSqueeze.Level] = [.short, .icon]

    func testGivesUpWidthStepByStepAndRemembersItPerApp() {
        var squeeze = MenuBarSqueeze()
        squeeze.activated("safari")
        squeeze.foundHidden(steps: steps)
        XCTAssertEqual(squeeze.level, .short)
        squeeze.foundHidden(steps: steps)
        XCTAssertEqual(squeeze.level, .icon)

        squeeze.activated("finder")
        XCTAssertEqual(squeeze.level, .full, "another app's menus leave other room")
        squeeze.activated("safari")
        XCTAssertEqual(squeeze.level, .icon, "no second round of hiding")
    }

    func testGoesBackToFullWidthWhenTheIconAloneIsHiddenToo() {
        var squeeze = MenuBarSqueeze()
        squeeze.activated("safari")
        for _ in 0..<3 { squeeze.foundHidden(steps: steps) }
        XCTAssertTrue(squeeze.isHopeless)
        XCTAssertEqual(squeeze.level, .full)
        squeeze.foundHidden(steps: steps)
        XCTAssertEqual(squeeze.level, .full, "does not start over")
        squeeze.roomMayHaveChanged()
        XCTAssertFalse(squeeze.isHopeless)
    }

    func testRoomChangeKeepsOnlyTheAppInFront() {
        var squeeze = MenuBarSqueeze()
        for app in ["finder", "safari"] {
            squeeze.activated(app)
            squeeze.foundHidden(steps: steps)
        }
        squeeze.roomMayHaveChanged()
        XCTAssertEqual(squeeze.level, .short)
        squeeze.activated("finder")
        XCTAssertEqual(squeeze.level, .full)
    }

    func testShortKeepsTheFirstReadingWithoutItsLabel() {
        let entries = [
            MenuBarEntry(widgetID: "blank", name: "Blank", label: ""),
            MenuBarEntry(widgetID: "next", name: "Next Meeting", prefix: "Meeting", label: "in 4m"),
            MenuBarEntry(widgetID: "cpu", name: "System", label: "42%"),
        ]
        let text = { MenuBarController.attributedStrip(MenuBarController.squeezed(entries, to: $0)).string }
        XCTAssertEqual(text(.full), "Meeting in 4m · 42%")
        XCTAssertEqual(text(.short), "in 4m")
        XCTAssertEqual(text(.icon), "")
    }

    func testShortPassesOverABareNumber() {
        let downloads = MenuBarEntry(widgetID: "downloads", name: "Downloads", label: "0")
        let next = MenuBarEntry(widgetID: "next", name: "Next Meeting", prefix: "Meeting", label: "in 4m")
        XCTAssertEqual(MenuBarController.squeezed([downloads, next], to: .short).map(\.widgetID), ["next"])
        XCTAssertTrue(MenuBarController.squeezed([downloads], to: .short).isEmpty)
    }
}
