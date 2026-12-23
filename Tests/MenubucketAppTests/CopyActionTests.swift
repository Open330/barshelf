import AppKit
import XCTest
@testable import MenubucketApp
import MenubucketCore

/// `copyText`: what lands on the clipboard. Each test uses a pasteboard of
/// its own, never the person's clipboard.
@MainActor
final class CopyActionTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("barshelf-copy-test-\(UUID().uuidString)"))
    }

    override func tearDown() async throws { pasteboard.releaseGlobally() }

    private func press(_ action: NodeAction) {
        ActionRouter.perform(action, widgetID: "test.copy", runtime: nil, pasteboard: pasteboard)
    }

    /// A value that clears itself is a secret: clipboard managers are told.
    func testAValueThatClearsItselfIsMarkedAsASecret() {
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30))
        XCTAssertEqual(pasteboard.string(forType: .string), "728419")
        XCTAssertTrue(SecretPasteboard.holdsSecret(pasteboard))
    }

    func testAnOrdinaryCopyIsNotMarked() {
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30))
        press(NodeAction(type: "copyText", value: "192.168.0.10"))
        XCTAssertEqual(pasteboard.string(forType: .string), "192.168.0.10")
        XCTAssertFalse(SecretPasteboard.holdsSecret(pasteboard))
    }
}
