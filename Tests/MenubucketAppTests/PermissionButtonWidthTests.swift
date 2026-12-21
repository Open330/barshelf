import XCTest
import AppKit
import SwiftUI
@testable import MenubucketApp
import MenubucketCore

/// A permission card's recovery button is its one next action, so its label
/// stays whole in the narrowest card it can be in: half width, at every text
/// size that has half-width cards, in English and Korean. "Open Reminders
/// Settings" read "Open Reminder…" at Default and "Open / Reminders S…" at
/// Large there.
final class PermissionButtonWidthTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// What a half-width card leaves its content, as the popup lays it out.
    private static let halfCardContent = (CGFloat(360) - 3 * RootView.cardGap) / 2 - 2 * Spacing.cardInset

    private func viewTree(_ widget: String, failure message: String, locale: String) throws -> UINode {
        let dir = Self.root.appendingPathComponent("widgets/\(widget)")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let definition = manifest.localization(for: locale)?.workflow(workflow) ?? workflow
        return try WorkflowEngine.evaluate(
            definition, sources: [:], settings: manifest.settingsDefaults(),
            widget: .object(["locale": .string(locale), "size": .string("S")]),
            errors: ["data": WorkflowSourceFailure(kind: .auth, message: message).value]
        ).viewTree
    }

    private func buttons(_ node: UINode) -> [UINode] {
        (node.type == "button" ? [node] : []) + ((node.children ?? []) + (node.items ?? [])).flatMap(buttons)
    }

    /// The button's width with its label on one line.
    @MainActor
    private func oneLineWidth(_ button: UINode, title: String, size: AppPreferences.CardTextSize) throws -> CGFloat {
        var copy = button
        copy.title = title
        return NSHostingView(rootView: ViewTreeRenderer(node: copy).environment(\.cardTextSize, size)).fittingSize.width
    }

    @MainActor
    func testRemindersPermissionButtonsStayWholeAtHalfWidth() throws {
        _ = NSApplication.shared
        let sizes = AppPreferences.CardTextSize.allCases.filter(Typography.allowsHalfWidthCards)
        XCTAssertTrue(sizes.contains(.standard) && sizes.contains(.large), "\(sizes)")
        var checked = 0
        for locale in ["en", "ko"] {
            for state in ["reminders-access-not-asked", "reminders-access-denied"] {
                let found = buttons(try viewTree("reminders", failure: state, locale: locale))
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
        XCTAssertGreaterThanOrEqual(checked, 12)
    }
}
