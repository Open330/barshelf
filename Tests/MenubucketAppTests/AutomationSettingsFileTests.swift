import XCTest
@testable import BarShelfAutomation
@testable import MenubucketApp

/// automation.json holds a script the user wrote: no save may be the end of
/// one this build could not read.
@MainActor
final class AutomationSettingsFileTests: XCTestCase {
    private var directory: URL!
    private var url: URL { directory.appendingPathComponent("automation.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-automation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func others() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0 != "automation.json" }
    }

    func testAFileThatCannotBeReadIsSetAsideBeforeASaveReplacesIt() throws {
        let original = Data(#"{"source": "// mine", "enabled": "#.utf8)
        try original.write(to: url)
        let controller = AutomationController(fileURL: url)
        XCTAssertTrue(try XCTUnwrap(controller.message).contains("corrupt"), "says where the script will be")
        XCTAssertEqual(try Data(contentsOf: url), original, "reading leaves it alone")
        XCTAssertEqual(try others(), [])

        controller.disable()
        XCTAssertFalse(try JSONDecoder().decode(
            AutomationController.Configuration.self, from: Data(contentsOf: url)).enabled)
        let kept = try others()
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try kept.first.map { try Data(contentsOf: directory.appendingPathComponent($0)) }, original)

        controller.disable()
        XCTAssertEqual(try others(), kept, "once")
    }

    func testWhatOnlyANewerBuildKnowsIsKept() throws {
        let original = Data(#"{"source": "// mine", "enabled": false, "scripts": ["// second"]}"#.utf8)
        try original.write(to: url)
        let controller = AutomationController(fileURL: url)
        XCTAssertEqual(controller.source, "// mine")
        controller.disable()
        let kept = try others()
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try kept.first.map { try Data(contentsOf: directory.appendingPathComponent($0)) }, original)
    }

    func testAFileReadInFullIsNotCopied() throws {
        try Data(#"{"source": "// mine", "enabled": true}"#.utf8).write(to: url)
        AutomationController(fileURL: url).disable()
        XCTAssertEqual(try others(), [])
    }
}
