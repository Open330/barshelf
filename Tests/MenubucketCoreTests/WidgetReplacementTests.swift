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

    // MARK: Replacing only the approved copy

    /// `description` stands in for a different build under the same version.
    private func stagedKeepAwake(
        version: String, description: String? = nil, in root: URL
    ) throws -> InstallCandidate {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/keep-awake", isDirectory: true)
        let staging = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        let copy = staging.appendingPathComponent("keep-awake", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: copy)
        let manifestURL = copy.appendingPathComponent("widget.json")
        var manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        manifest["version"] = version
        if let description { manifest["description"] = description }
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        return InstallCandidate(try XCTUnwrap(
            WidgetDiscovery.discover(under: staging, subdirectory: nil).candidates.first
        ))
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("replacement-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// The person approved updating 1.0 to 2.0; meanwhile another install put
    /// 3.0 there. The approved replace must not overwrite 3.0.
    func testAnInstallThatLandedAfterTheConfirmationIsNotReplaced() throws {
        let root = try temporaryRoot()
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let id = "dev.barshelf.keep-awake"
        try HeadlessInstaller.install(try stagedKeepAwake(version: "1.0.0", in: root), into: widgets, hostVersion: nil)
        let approved = HeadlessInstaller.shownCopy(of: id, in: widgets)
        XCTAssertEqual(approved?.package.version, "1.0.0")

        try HeadlessInstaller.install(try stagedKeepAwake(version: "3.0.0", in: root), into: widgets, hostVersion: nil)

        XCTAssertThrowsError(try HeadlessInstaller.install(
            try stagedKeepAwake(version: "2.0.0", in: root), into: widgets, hostVersion: nil,
            expecting: .installed(approved)
        )) { error in
            XCTAssertEqual(error as? HeadlessInstallError, .changedSinceConfirmation(id))
        }
        XCTAssertEqual(HeadlessInstaller.installedPackages(in: widgets)[id]?.version, "3.0.0")
    }

    func testTheApprovedCopyIsReplaced() throws {
        let root = try temporaryRoot()
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let id = "dev.barshelf.keep-awake"
        try HeadlessInstaller.install(try stagedKeepAwake(version: "1.0.0", in: root), into: widgets, hostVersion: nil)
        let approved = HeadlessInstaller.shownCopy(of: id, in: widgets)

        try HeadlessInstaller.install(
            try stagedKeepAwake(version: "2.0.0", in: root), into: widgets, hostVersion: nil,
            expecting: .installed(approved)
        )
        XCTAssertEqual(HeadlessInstaller.installedPackages(in: widgets)[id]?.version, "2.0.0")
    }

    /// Another build under the same version landed after the confirmation:
    /// folder and version match, the files don't.
    func testADifferentBuildUnderTheApprovedVersionIsNotReplaced() throws {
        let root = try temporaryRoot()
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let id = "dev.barshelf.keep-awake"
        try HeadlessInstaller.install(try stagedKeepAwake(version: "1.0.0", in: root), into: widgets, hostVersion: nil)
        let approved = HeadlessInstaller.shownCopy(of: id, in: widgets)

        try HeadlessInstaller.install(
            try stagedKeepAwake(version: "1.0.0", description: "Another build", in: root),
            into: widgets, hostVersion: nil
        )
        XCTAssertEqual(HeadlessInstaller.shownCopy(of: id, in: widgets)?.package, approved?.package,
                       "same folder and version, so only the contents tell the copies apart")

        XCTAssertThrowsError(try HeadlessInstaller.install(
            try stagedKeepAwake(version: "2.0.0", in: root), into: widgets, hostVersion: nil,
            expecting: .installed(approved)
        )) { error in
            XCTAssertEqual(error as? HeadlessInstallError, .changedSinceConfirmation(id))
        }
        let folder = try XCTUnwrap(approved?.package.directory)
        let manifest = try Data(contentsOf: folder.appendingPathComponent("widget.json"))
        XCTAssertTrue(String(decoding: manifest, as: UTF8.self).contains("Another build"))
    }

    /// A running widget's working folder is its package: files it writes
    /// there while the alert is open don't make the copy a different one.
    func testFilesTheWidgetWritesDoNotBlockTheApprovedReplace() throws {
        let root = try temporaryRoot()
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let id = "dev.barshelf.keep-awake"
        try HeadlessInstaller.install(try stagedKeepAwake(version: "1.0.0", in: root), into: widgets, hostVersion: nil)
        let approved = HeadlessInstaller.shownCopy(of: id, in: widgets)
        let folder = try XCTUnwrap(approved?.package.directory)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("__pycache__"), withIntermediateDirectories: true
        )
        try Data("cache".utf8).write(to: folder.appendingPathComponent("state.json"))

        try HeadlessInstaller.install(
            try stagedKeepAwake(version: "2.0.0", in: root), into: widgets, hostVersion: nil,
            expecting: .installed(approved)
        )
        XCTAssertEqual(HeadlessInstaller.installedPackages(in: widgets)[id]?.version, "2.0.0")
    }

    /// A first install the person approved is refused if a copy appeared in
    /// the meantime, since that copy was never shown to them.
    func testAFirstInstallDoesNotReplaceACopyThatAppeared() throws {
        let root = try temporaryRoot()
        let widgets = root.appendingPathComponent("widgets", isDirectory: true)
        let id = "dev.barshelf.keep-awake"
        try HeadlessInstaller.install(try stagedKeepAwake(version: "3.0.0", in: root), into: widgets, hostVersion: nil)

        XCTAssertThrowsError(try HeadlessInstaller.install(
            try stagedKeepAwake(version: "2.0.0", in: root), into: widgets, hostVersion: nil,
            expecting: .installed(nil)
        )) { error in
            XCTAssertEqual(error as? HeadlessInstallError, .changedSinceConfirmation(id))
        }
        XCTAssertEqual(HeadlessInstaller.installedPackages(in: widgets)[id]?.version, "3.0.0")
    }
}
