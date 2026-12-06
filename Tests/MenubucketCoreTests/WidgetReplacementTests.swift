import XCTest
@testable import MenubucketCore

final class WidgetReplacementTests: XCTestCase {
    private func installed(_ version: String?) -> HeadlessInstaller.InstalledPackage {
        HeadlessInstaller.InstalledPackage(
            directory: URL(fileURLWithPath: "/tmp/widgets/weather", isDirectory: true),
            version: version,
            isSymbolicLink: false
        )
    }

    func testNothingInstalledIsAnInstall() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: nil, incomingVersion: "0.3.0"), .install)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: nil, incomingVersion: nil), .install)
    }

    func testSameOrNewerIncomingIsAnUpdate() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.3.0"), incomingVersion: "0.3.0"), .update)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.3.0"), incomingVersion: "0.3.1"), .update)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.9.0"), incomingVersion: "0.10.0"), .update,
                       "components compare as numbers, not text")
    }

    func testOlderIncomingIsADowngrade() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.3.2"), incomingVersion: "0.3.1"), .downgrade)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.10.0"), incomingVersion: "0.9.0"), .downgrade)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("1.0"), incomingVersion: "1.0-beta"), .downgrade,
                       "a release outranks its pre-release")
    }

    func testUnknownVersionOnEitherSideIsNotCalledOlder() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed(nil), incomingVersion: "0.3.0"), .update)
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("0.3.0"), incomingVersion: nil), .update)
    }
}
