import AppKit
import SwiftUI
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

    /// Quitting (an update restarts BarShelf too) must not leave a code behind:
    /// nothing would clear it any more.
    func testACopiedCodeGoesWhenBarShelfQuits() {
        // Centers of its own: the real notifications would reach the whole app.
        let app = NotificationCenter(), session = NotificationCenter(), workspace = NotificationCenter()
        let secret = CopiedSecret(app: app, session: session, workspace: workspace)
        for (center, name) in [(app, NSApplication.willTerminateNotification),
                               (session, CopiedSecret.screenIsLocked),
                               (workspace, NSWorkspace.willSleepNotification)] {
            secret.copy("728419", to: pasteboard, clearAfter: 30)
            XCTAssertEqual(pasteboard.string(forType: .string), "728419")
            center.post(name: name, object: nil)
            XCTAssertNil(pasteboard.string(forType: .string), name.rawValue)
        }

        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30))
        press(NodeAction(type: "copyText", value: "192.168.0.10"))
        CopiedSecret.shared.clear()
        XCTAssertEqual(pasteboard.string(forType: .string), "192.168.0.10", "a newer copy stays")
    }

    func testACopiedCodeGoesAfterItsTime() async throws {
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 1))
        XCTAssertEqual(pasteboard.string(forType: .string), "728419")
        let deadline = Date().addingTimeInterval(10)
        while pasteboard.string(forType: .string) != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(pasteboard.string(forType: .string))
    }

    func testAnOrdinaryCopyIsNotMarked() {
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30))
        press(NodeAction(type: "copyText", value: "192.168.0.10"))
        XCTAssertEqual(pasteboard.string(forType: .string), "192.168.0.10")
        XCTAssertFalse(SecretPasteboard.holdsSecret(pasteboard))
    }

    func testAnExpiredCodeIsNotCopied() {
        press(NodeAction(type: "copyText", value: "before"))
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30,
                         expiresAt: Date().timeIntervalSince1970 * 1000 - 1))
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        press(NodeAction(type: "copyText", value: "728419", clearAfterSec: 30,
                         expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000))
        XCTAssertEqual(pasteboard.string(forType: .string), "728419")
    }

    /// Drawn before, at and after its moment: only an expired code is faded.
    func testAnExpiredCodeIsDrawnFaded() throws {
        let expiry = Date(timeIntervalSince1970: 1_783_442_435)
        let button = UINode(type: "button", title: "728 419", action: NodeAction(
            type: "copyText", value: "728419", expiresAt: expiry.timeIntervalSince1970 * 1000))
        func darkest(at now: Date, name: String) throws -> CGFloat {
            let renderer = ImageRenderer(content: ViewTreeRenderer(node: button)
                .environment(\.widgetPinnedNow, now)
                .padding(Spacing.s)
                .background(Color.white)
                .environment(\.colorScheme, .light))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            if let folder = ProcessInfo.processInfo.environment["BARSHELF_SHOT_DIR"] {
                try bitmap.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("code-\(name).png"))
            }
            var darkest: CGFloat = 1
            for x in 0..<bitmap.pixelsWide {
                for y in 0..<bitmap.pixelsHigh {
                    let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                    darkest = min(darkest, color?.brightnessComponent ?? 1)
                }
            }
            return darkest
        }
        let fresh = try darkest(at: expiry.addingTimeInterval(-1), name: "fresh")
        let expired = try darkest(at: expiry, name: "expired")
        XCTAssertLessThan(fresh, 0.35, "the code is drawn in full ink")
        XCTAssertGreaterThan(expired, fresh + 0.2, "an expired code is faded")
        XCTAssertLessThan(expired, 0.75, "and still readable")
    }
}
