import AppKit
import MenubucketCore
import XCTest
@testable import MenubucketApp

@MainActor
final class MenuBarSqueezeTests: XCTestCase {
    private let steps: [MenuBarSqueeze.Level] = [.short, .icon]

    func testGivesUpWidthStepByStepAndRemembersItPerApp() {
        var squeeze = MenuBarSqueeze()
        squeeze.activated("safari", now: 0)
        squeeze.foundHidden(steps: steps, now: 0)
        XCTAssertEqual(squeeze.level, .short)
        squeeze.foundHidden(steps: steps, now: 0)
        XCTAssertEqual(squeeze.level, .icon)

        squeeze.activated("finder", now: 0)
        XCTAssertEqual(squeeze.level, .full, "another app's menus leave other room")
        squeeze.activated("safari", now: 0)
        XCTAssertEqual(squeeze.level, .icon, "no second round of hiding")
    }

    func testGoesBackToFullWidthWhenTheIconAloneIsHiddenToo() {
        var squeeze = MenuBarSqueeze()
        squeeze.activated("safari", now: 0)
        for _ in 0..<3 { squeeze.foundHidden(steps: steps, now: 0) }
        XCTAssertTrue(squeeze.isHopeless)
        XCTAssertEqual(squeeze.level, .full)
        squeeze.foundHidden(steps: steps, now: 0)
        XCTAssertEqual(squeeze.level, .full, "does not start over")
        squeeze.appQuit()
        XCTAssertFalse(squeeze.isHopeless)
    }

    func testAnAppThatQuitsLeavesTheOneInFrontAlone() {
        var squeeze = MenuBarSqueeze()
        for app in ["finder", "safari"] {
            squeeze.activated(app, now: 0)
            squeeze.foundHidden(steps: steps, now: 0)
        }
        squeeze.appQuit()
        XCTAssertEqual(squeeze.level, .short)
        squeeze.activated("finder", now: 0)
        XCTAssertEqual(squeeze.level, .full)
    }

    func testAnotherDisplayOrOtherReadingsStartOverInFrontToo() {
        var squeeze = MenuBarSqueeze()
        for app in ["finder", "safari"] {
            squeeze.activated(app, now: 0)
            squeeze.foundHidden(steps: steps, now: 0)
        }
        squeeze.startOver()
        XCTAssertEqual(squeeze.level, .full)
        squeeze.foundHidden(steps: steps, now: 0)
        XCTAssertEqual(squeeze.level, .short, "still no room: gives up width again")
    }

    func testAnOldStepGetsAFreshTryWhenItsAppComesBack() {
        var squeeze = MenuBarSqueeze()
        squeeze.activated("safari", now: 0)
        squeeze.foundHidden(steps: steps, now: 100)
        squeeze.activated("finder", now: 200)
        squeeze.activated("safari", now: 99 + MenuBarSqueeze.retryAfter)
        XCTAssertEqual(squeeze.level, .short)
        squeeze.activated("safari", now: 100 + MenuBarSqueeze.retryAfter)
        XCTAssertEqual(squeeze.level, .full)

        for _ in 0..<3 { squeeze.foundHidden(steps: steps, now: 5000) }
        XCTAssertTrue(squeeze.isHopeless)
        squeeze.activated("safari", now: 5000 + MenuBarSqueeze.retryAfter)
        XCTAssertFalse(squeeze.isHopeless, "width may be the reason by now")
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
