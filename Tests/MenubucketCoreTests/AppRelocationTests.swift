import Foundation
import XCTest
@testable import MenubucketCore

final class AppRelocationTests: XCTestCase {
    private var root: URL!
    private var app: URL!
    private var applications: URL!
    private let quarantine = "com.apple.quarantine"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-relocation-\(UUID().uuidString)")
        app = root.appendingPathComponent("Downloads/BarShelf.app")
        applications = root.appendingPathComponent("Applications")
        let binary = app.appendingPathComponent("Contents/MacOS/barshelf-app")
        for folder in [binary.deletingLastPathComponent(), applications!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("binary".utf8).write(to: binary)
        for path in [app.path, binary.path] {
            XCTAssertEqual(setxattr(path, quarantine, "0081;0;Safari;", 14, 0, 0), 0)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: applications.path)
        try FileManager.default.removeItem(at: root)
    }

    private func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, quarantine, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private func assertFails(_ expected: AppRelocation.Failure, team: String? = nil, line: UInt = #line) {
        XCTAssertThrowsError(try AppRelocation.copy(app: app, to: applications, team: team), line: line) {
            XCTAssertEqual($0 as? AppRelocation.Failure, expected, line: line)
        }
    }

    func testCopiesTheAppAndLeavesTheDownloadedOne() throws {
        let copy = try AppRelocation.copy(app: app, to: applications, team: nil)
        XCTAssertEqual(copy.path, applications.appendingPathComponent("BarShelf.app").path)
        let binary = copy.appendingPathComponent("Contents/MacOS/barshelf-app")
        XCTAssertEqual(try String(contentsOf: binary, encoding: .utf8), "binary")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        // Nothing vouched for this build: macOS still gets to ask.
        XCTAssertTrue(isQuarantined(copy))
    }

    func testNeverReplacesAnAppAlreadyThere() throws {
        let existing = applications.appendingPathComponent("BarShelf.app")
        try Data("other".utf8).write(to: existing)
        assertFails(.alreadyThere)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "other")
    }

    /// Unzipping a second download names it "BarShelf 2.app".
    func testARenamedDownloadStillFindsTheAppAlreadyThere() throws {
        let renamed = root.appendingPathComponent("Downloads/BarShelf 2.app")
        try FileManager.default.moveItem(at: app, to: renamed)
        app = renamed
        let copy = try AppRelocation.copy(app: app, to: applications, team: nil)
        XCTAssertEqual(copy.lastPathComponent, "BarShelf.app")
        assertFails(.alreadyThere)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: applications.path), ["BarShelf.app"])
    }

    func testQuarantineComesOffTheAppAndEverythingInIt() {
        let binary = app.appendingPathComponent("Contents/MacOS/barshelf-app")
        XCTAssertTrue(isQuarantined(app) && isQuarantined(binary))
        AppRelocation.removeQuarantine(from: app)
        XCTAssertFalse(isQuarantined(app))
        XCTAssertFalse(isQuarantined(binary))
    }

    func testAFolderThisUserCannotWriteToIsSaidSo() throws {
        try XCTSkipIf(geteuid() == 0, "root can write anywhere")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: applications.path)
        assertFails(.notWritable)
    }

    func testACopyNotSignedByTheTeamIsNotPutThere() throws {
        XCTAssertThrowsError(try AppRelocation.copy(app: app, to: applications, team: "ABCDE12345")) {
            guard case .signatureRejected = $0 as? AppRelocation.Failure else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: applications.path), [])
    }
}
