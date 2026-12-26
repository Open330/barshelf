import XCTest
@testable import MenubucketCore

final class RequirementCheckerTests: XCTestCase {
    func testSingleDependencyExtraction() {
        XCTAssertEqual(RequirementChecker.candidateBinaries(from: "Deno runtime"), ["Deno", "deno"])
        XCTAssertEqual(RequirementChecker.candidateBinaries(from: "aas CLI"), ["aas"])
    }

    func testCompoundDependenciesRemainSeparateRequirements() {
        XCTAssertEqual(
            RequirementChecker.candidateGroups(from: "muxa CLI + Deno runtime"),
            [["muxa"], ["Deno", "deno"]]
        )
        XCTAssertEqual(
            RequirementChecker.candidateGroups(from: "gh CLI + Deno"),
            [["gh"], ["Deno", "deno"]]
        )
    }

    func testNoiseOnlyRequirementIsUnknown() {
        let checker = RequirementChecker()
        XCTAssertEqual(checker.status(forRequires: "CLI runtime"), .unknown)
    }

    /// "Homebrew" is `brew` and "Bitwarden CLI (bw)" is `bw`; looked up by
    /// the words themselves, both were always "not installed".
    func testToolsNamedOtherwiseThanTheirCommandAreFound() throws {
        let root = try makeRoot()
        let checker = RequirementChecker(
            searchDirectories: { [root.appendingPathComponent("bin").path] },
            locate: { root.path + "/elsewhere/" + $0 }
        )
        XCTAssertEqual(checker.status(forRequires: "Bitwarden CLI (bw)"), .missing)
        try makeExecutable(root.appendingPathComponent("bin/bw"))
        checker.invalidateCache()
        XCTAssertEqual(checker.status(forRequires: "Bitwarden CLI (bw)"), .satisfied)
    }

    /// Their widgets try fixed paths only.
    func testHomebrewAndTailscaleElsewhereOnPathAreNotEnough() throws {
        let root = try makeRoot()
        let checker = RequirementChecker(
            searchDirectories: { [root.appendingPathComponent("bin").path] },
            locate: { root.path + "/elsewhere/" + $0 }
        )
        try makeExecutable(root.appendingPathComponent("bin/brew"))
        try makeExecutable(root.appendingPathComponent("bin/tailscale"))
        XCTAssertEqual(checker.status(forRequires: "Homebrew"), .missing)
        XCTAssertEqual(checker.status(forRequires: "Tailscale app or tailscale CLI"), .missing)
    }

    func testToolsOutsidePathAreFoundWhereWidgetsRunThem() throws {
        for (requires, path) in [
            ("Tailscale app or tailscale CLI", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"),
            ("Homebrew", "/opt/homebrew/bin/brew"),
            ("Deno runtime", "~/.deno/bin/deno"),
            ("Bitwarden CLI (bw)", "~/.nvm/versions/node/v24.1.0/bin/bw"),
            ("Docker CLI", "~/.orbstack/bin/docker"),
        ] {
            let root = try makeRoot()
            let checker = RequirementChecker(searchDirectories: { [] }, locate: { root.path + "/" + $0 })
            XCTAssertEqual(checker.status(forRequires: requires), .missing)
            try makeExecutable(root.appendingPathComponent(path))
            checker.invalidateCache()
            XCTAssertEqual(checker.status(forRequires: requires), .satisfied, requires)
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-requirements-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func makeExecutable(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func testInvalidatingCacheFindsCommandInstalledAfterFirstProbe() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-requirements-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let checker = RequirementChecker(searchDirectories: { [directory.path] })

        XCTAssertEqual(checker.status(forRequires: "fixture-cli CLI"), .missing)

        let executable = directory.appendingPathComponent("fixture-cli")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: executable.path
        )
        // The first result is memoized until an explicit gallery recheck.
        XCTAssertEqual(checker.status(forRequires: "fixture-cli CLI"), .missing)
        checker.invalidateCache()
        XCTAssertEqual(checker.status(forRequires: "fixture-cli CLI"), .satisfied)
    }
}
