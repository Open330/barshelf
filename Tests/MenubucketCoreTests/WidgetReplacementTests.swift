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

    func testOlderPreReleaseOfTheInstalledVersionIsADowngrade() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("1.2.3"), incomingVersion: "1.2.3-1"), .downgrade)
    }

    func testBuildMetadataDoesNotMakeAVersionOlder() {
        XCTAssertEqual(HeadlessInstaller.Replacement(installed: installed("1.2.3+4"), incomingVersion: "1.2.3"), .update)
    }

    func testVersionOrderFollowsSemanticVersioningPrecedence() {
        // The example chain from semver.org, item 11.
        let chain = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
                     "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0"]
        for (older, newer) in zip(chain, chain.dropFirst()) {
            XCTAssertTrue(SemanticVersionOrder.isNewer(newer, than: older), "\(newer) > \(older)")
            XCTAssertFalse(SemanticVersionOrder.isNewer(older, than: newer), "\(older) < \(newer)")
        }
        XCTAssertEqual(SemanticVersionOrder.compare("v0.7.47", "0.7.47"), .orderedSame)
        XCTAssertEqual(SemanticVersionOrder.compare("0.7", "0.7.0"), .orderedSame)
        XCTAssertEqual(SemanticVersionOrder.compare("1.0.0+build.9", "1.0.0+build.1"), .orderedSame)
        XCTAssertTrue(SemanticVersionOrder.isNewer("1.2.3--1", than: "1.2.3-0"),
                      "-1 is a text identifier, which ranks above any number")
        XCTAssertTrue(SemanticVersionOrder.isNewer("1.0.0-99999999999999999999", than: "1.0.0-9223372036854775807"),
                      "numbers past Int.max still compare as numbers")
        XCTAssertEqual(SemanticVersionOrder.compare("0.07.1", "0.7.1"), .orderedSame)
        XCTAssertTrue(SemanticVersionOrder.isNewer("0.7.47", than: "0.7.47-dirty"),
                      "a dev build sorts before its release, as before")
    }
}

