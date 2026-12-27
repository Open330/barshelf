import XCTest
@testable import MenubucketApp

final class AppLocationTests: XCTestCase {
    private func shouldMove(_ path: String) -> Bool {
        AppLocation.shouldMove(
            appURL: URL(fileURLWithPath: path), downloads: URL(fileURLWithPath: "/Users/someone/Downloads")
        )
    }

    func testACopyOpenedFromWhereItWasDownloadedShouldMove() {
        XCTAssertTrue(shouldMove("/private/var/folders/ab/cd/T/AppTranslocation/0A1B/d/BarShelf.app"))
        XCTAssertTrue(shouldMove("/Users/someone/Downloads/BarShelf.app"))
        XCTAssertTrue(shouldMove("/Users/someone/Downloads/BarShelf-0.7.53-arm64/BarShelf.app"))
    }

    func testOtherPlacesAreLeftAlone() {
        XCTAssertFalse(shouldMove("/Applications/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/Applications/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/Downloads2/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/barshelf/dist/BarShelf.app"))
        // `swift run`: no bundle at all.
        XCTAssertFalse(shouldMove("/Users/someone/Downloads/barshelf/.build/debug"))
    }

    private func moved(from previous: String?, to path: String) -> Bool {
        AppLocation.movedToApplications(
            from: previous, appURL: URL(fileURLWithPath: path), home: URL(fileURLWithPath: "/Users/someone")
        )
    }

    func testACopyInApplicationsFollowsTheDownloadedOne() {
        let translocated = "/private/var/folders/ab/cd/T/AppTranslocation/0A1B/d/BarShelf.app"
        XCTAssertTrue(moved(from: "/Users/someone/Downloads/BarShelf.app", to: "/Applications/BarShelf.app"))
        XCTAssertTrue(moved(from: translocated, to: "/Applications/BarShelf.app"))
        XCTAssertTrue(moved(from: translocated, to: "/Users/someone/Applications/BarShelf.app"))
    }

    func testAnOrdinaryLaunchIsNotAMove() {
        XCTAssertFalse(moved(from: nil, to: "/Applications/BarShelf.app"))
        XCTAssertFalse(moved(from: "/Applications/BarShelf.app", to: "/Applications/BarShelf.app"))
        XCTAssertFalse(moved(from: "/Applications/BarShelf.app", to: "/Users/someone/Downloads/BarShelf.app"))
        XCTAssertFalse(moved(from: "/Users/someone/Downloads/BarShelf.app", to: "/Users/someone/barshelf/dist/BarShelf.app"))
    }

    func testOpenAtLoginIsRegisteredAgainOnlyWhenItIsOn() {
        struct Refused: Error {}
        func calls(isOn: Bool, unregisterFails: Bool = false) -> [String] {
            var calls: [String] = []
            LoginItemMove.follow(
                isOn: isOn,
                unregister: { calls.append("unregister"); if unregisterFails { throw Refused() } },
                register: { calls.append("register") }
            )
            return calls
        }
        XCTAssertEqual(calls(isOn: true), ["unregister", "register"])
        XCTAssertEqual(calls(isOn: false), [])
        XCTAssertEqual(calls(isOn: true, unregisterFails: true), ["unregister"])
    }
}
