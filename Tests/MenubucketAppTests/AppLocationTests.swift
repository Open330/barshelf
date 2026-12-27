import ServiceManagement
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

    @MainActor
    func testOpenAtLoginFollowsTheMoveAndFinishesAfterAFailure() throws {
        struct Refused: Error {}
        let suite = "barshelf-login-item-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func calls(_ status: SMAppService.Status, failing: String? = nil) -> [String] {
            var calls: [String] = []
            func call(_ name: String) throws { calls.append(name); if name == failing { throw Refused() } }
            LoginItemMove.follow(
                status: status, defaults: defaults,
                unregister: { try call("unregister") }, register: { try call("register") }
            )
            return calls
        }
        var pending: Bool { defaults.bool(forKey: LoginItemMove.pendingKey) }

        XCTAssertEqual(calls(.notRegistered), [], "off stays off")
        XCTAssertEqual(calls(.enabled), ["unregister", "register"])
        XCTAssertFalse(pending)

        // Left off half way: the next launch turns it on again.
        XCTAssertEqual(calls(.enabled, failing: "register"), ["unregister", "register"])
        XCTAssertTrue(pending)
        XCTAssertEqual(calls(.notRegistered), ["register"])
        XCTAssertFalse(pending)

        // Still naming the old copy: tried again as well.
        XCTAssertEqual(calls(.enabled, failing: "unregister"), ["unregister"])
        XCTAssertTrue(pending)

        // The user's own choice ends it.
        XCTAssertEqual(calls(.requiresApproval), [])
        XCTAssertFalse(pending)
        XCTAssertEqual(calls(.enabled, failing: "register"), ["unregister", "register"])
        LoginItemMove.userDidChoose(defaults: defaults)
        XCTAssertEqual(calls(.notRegistered), [])
    }
}
