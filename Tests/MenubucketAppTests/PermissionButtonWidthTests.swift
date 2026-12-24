import XCTest
import AppKit
import SwiftUI
@testable import MenubucketApp
import MenubucketCore

/// A permission card's recovery button is its one next action, so its label
/// stays whole in the narrowest card it can be in: half width, at every text
/// size that has half-width cards, in English and Korean. "Open Reminders
/// Settings" read "Open Reminder…" at Default and "Open / Reminders S…" at
/// Large there; Next Meeting's "Open Calendars Settings" and Now Playing's
/// "Open Automation Settings" were as long.
final class PermissionButtonWidthTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// What a half-width card leaves its content, as the popup lays it out.
    private static let halfCardContent = (CGFloat(360) - 3 * RootView.cardGap) / 2 - 2 * Spacing.cardInset

    /// A permission state: the host's refusal of a native source, or a
    /// script's own report of one.
    private enum PermissionState {
        case failure(String)
        case source(JSONValue)
    }

    /// Every widget card that asks for access, and the states it asks in.
    private static let cases: [(widget: String, states: [(name: String, state: PermissionState)])] = [
        ("reminders", [("ask", .failure("reminders-access-not-asked")),
                       ("denied", .failure("reminders-access-denied"))]),
        ("next-meeting", [("ask", .failure("calendar-access-not-asked")),
                          ("denied", .failure("calendar-access-denied"))]),
        ("now-playing", [("denied", .source(.object(["state": .string("denied"), "app": .string("Spotify")])))]),
    ]

    private func viewTree(_ widget: String, state: PermissionState, locale: String) throws -> UINode {
        let dir = Self.root.appendingPathComponent("widgets/\(widget)")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let definition = manifest.localization(for: locale)?.workflow(workflow) ?? workflow
        var sources: [String: JSONValue] = [:]
        var errors: [String: JSONValue] = [:]
        switch state {
        case .failure(let message): errors["data"] = WorkflowSourceFailure(kind: .auth, message: message).value
        case .source(let value): sources["data"] = value
        }
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: manifest.settingsDefaults(),
            widget: .object(["locale": .string(locale), "size": .string("S")]),
            errors: errors
        ).viewTree
    }

    private func buttons(_ node: UINode) -> [UINode] {
        (node.type == "button" ? [node] : []) + ((node.children ?? []) + (node.items ?? [])).flatMap(buttons)
    }

    private func titles(_ node: UINode) -> [String] {
        [node.title].compactMap { $0 } + ((node.children ?? []) + (node.items ?? [])).flatMap(titles)
    }

    /// The app is Music or Spotify, and the two take different particles.
    func testNowPlayingAsksInKoreanThatFitsEitherApp() throws {
        for app in ["Music", "Spotify"] {
            let denied = PermissionState.source(.object(["state": .string("denied"), "app": .string(app)]))
            let found = titles(try viewTree("now-playing", state: denied, locale: "ko"))
            XCTAssertTrue(found.contains("BarShelf가 \(app)을(를) 읽도록 허용하세요"), "\(found)")
        }
    }

    /// The button's width with its label on one line.
    @MainActor
    private func oneLineWidth(_ button: UINode, title: String, size: AppPreferences.CardTextSize) throws -> CGFloat {
        var copy = button
        copy.title = title
        return NSHostingView(rootView: ViewTreeRenderer(node: copy).environment(\.cardTextSize, size)).fittingSize.width
    }

    @MainActor
    func testPermissionButtonsStayWholeAtHalfWidth() throws {
        _ = NSApplication.shared
        let sizes = AppPreferences.CardTextSize.allCases.filter(Typography.allowsHalfWidthCards)
        XCTAssertTrue(sizes.contains(.standard) && sizes.contains(.large), "\(sizes)")
        var checked = 0
        for (widget, states) in Self.cases {
            for locale in ["en", "ko"] {
                for (name, permission) in states {
                    let state = "\(widget) \(name)"
                    let found = buttons(try viewTree(widget, state: permission, locale: locale))
                    XCTAssertFalse(found.isEmpty, "\(locale) \(state)")
                    for button in found {
                        let title = try XCTUnwrap(button.title, "\(locale) \(state)")
                        for size in sizes {
                            // On one line; or, where a size lets a button wrap
                            // to two, broken at a space with each line whole
                            // (the second measured with the icon too, to err
                            // on the safe side).
                            var best = try oneLineWidth(button, title: title, size: size)
                            if Typography.cardScale(size) > 1 {
                                let words = title.split(separator: " ").map(String.init)
                                for split in words.indices.dropFirst() {
                                    best = min(best, max(
                                        try oneLineWidth(button, title: words[..<split].joined(separator: " "), size: size),
                                        try oneLineWidth(button, title: words[split...].joined(separator: " "), size: size)
                                    ))
                                }
                            }
                            XCTAssertLessThanOrEqual(best, Self.halfCardContent,
                                                     "\"\(title)\" is cut in a half-width card (\(locale), \(state), \(size))")
                            checked += 1
                        }
                    }
                }
            }
        }
        // Reminders 3 buttons, Next Meeting 3, Now Playing 2; in two
        // languages, at two or more text sizes.
        XCTAssertGreaterThanOrEqual(checked, 32)
    }
}
