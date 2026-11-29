import XCTest
@testable import MenubucketCore

final class AasUsageAdapterTests: XCTestCase {
    private let fixture = """
    {
      "accounts": [
        {
          "provider": "anthropic",
          "name": "work",
          "email": "work@example.com",
          "active": true,
          "cached": true,
          "fetchedAtMs": 1752000000000,
          "plan": "max",
          "planLabel": "Max 20x",
          "headline": "5h: 12% left",
          "error": null,
          "notes": ["credential refresh failed: re-login required"],
          "meters": [
            { "label": "5h window", "usedPct": 88, "resetMs": 1752003600000 },
            { "label": "Weekly", "usedPct": 45, "resetMs": 1752300000000 }
          ]
        },
        {
          "provider": "anthropic",
          "name": "personal",
          "active": false,
          "plan": "pro",
          "meters": [
            { "label": "5h window", "usedPct": 95 }
          ]
        },
        {
          "provider": "openai",
          "name": "team",
          "active": true,
          "error": "token expired",
          "meters": []
        }
      ]
    }
    """.data(using: .utf8)!

    func testAdaptProducesExpectedStructure() throws {
        let tree = AasUsageAdapter.adapt(fixture)

        XCTAssertEqual(tree.type, "vstack")
        let children = try XCTUnwrap(tree.children)

        // Header: the worst-remaining summary only. The card header already
        // names the widget, so the body must not repeat "aas".
        let header = try XCTUnwrap(children.first)
        XCTAssertEqual(header.type, "hstack")
        XCTAssertNil(flatten(tree).first { $0.text == "aas" })
        XCTAssertNil(flatten(tree).first { $0.id == "aas-title" })
        let summary = try XCTUnwrap(header.children?.last)
        XCTAssertEqual(summary.text, "5% left")
        XCTAssertEqual(summary.foreground, "danger")

        // One section per provider, order preserved.
        let sections = children.filter { $0.type == "section" }
        XCTAssertEqual(sections.map { $0.title }, ["Claude", "OpenAI"])

        // Refresh remains available through BarShelf's per-widget controls;
        // the adapter must not duplicate it inside the widget body.
        XCTAssertFalse(flatten(tree).contains { $0.action?.type == "refresh" })
        XCTAssertNil(flatten(tree).first { $0.id == "aas-refresh" })
    }

    /// The provider marks are decorative only because a section title names
    /// the provider: every one sits inside a section titled for its provider.
    func testDecorativeProviderIconsSitInsideATitledSection() throws {
        let tree = AasUsageAdapter.adapt(fixture)
        let icons = flatten(tree).filter { $0.id?.hasSuffix("-provider-icon") == true }
        XCTAssertFalse(icons.isEmpty)
        let sections = flatten(tree).filter { $0.type == "section" }
        var placed = 0
        for section in sections {
            let title = try XCTUnwrap(section.title)
            XCTAssertFalse(title.isEmpty)
            let inside = flatten(section).filter { $0.id?.hasSuffix("-provider-icon") == true }
            XCTAssertTrue(inside.allSatisfy { $0.accessibilityLabel == "" })
            XCTAssertTrue(inside.allSatisfy { AasUsageAdapter.brandName(for: title) == $0.source?.name }, title)
            placed += inside.count
        }
        XCTAssertEqual(placed, icons.count, "no provider icon outside a titled section")
    }

    func testMeterSeverityTints() throws {
        let tree = AasUsageAdapter.adapt(fixture)
        let anthropic = try XCTUnwrap(tree.children?.first { $0.type == "section" && $0.title == "Claude" })
        let progressNodes = flatten(anthropic).filter { $0.type == "progress" }
        XCTAssertEqual(progressNodes.count, 3)

        // usedPct 88 → remaining 12 → warning; 45 → 55 → good; 95 → 5 → danger.
        XCTAssertEqual(progressNodes[0].tint, "warning")
        XCTAssertEqual(progressNodes[0].value ?? 0, 0.88, accuracy: 0.0001)
        XCTAssertEqual(progressNodes[1].tint, "good")
        XCTAssertEqual(progressNodes[2].tint, "danger")
    }

    func testAccountRowsAndErrors() throws {
        let tree = AasUsageAdapter.adapt(fixture)
        let all = flatten(tree)

        // Accounts render as dedicated cards.
        let cards = all.filter { $0.type == "card" }
        XCTAssertEqual(cards.count, 3)
        XCTAssertTrue(cards.contains { $0.tone == "warning" })
        XCTAssertTrue(cards.contains { $0.tone == "danger" })

        // Provider glyphs are vector brand marks for recognized providers.
        let providerIcons = all.filter { $0.id?.hasSuffix("-provider-icon") == true }
        XCTAssertEqual(providerIcons.map { $0.source?.kind }, ["brand", "brand", "brand"])
        XCTAssertEqual(providerIcons.map { $0.source?.name }, [
            "claude", "claude", "codex",
        ])
        // Decorative: each section's title already names the provider.
        XCTAssertEqual(providerIcons.map(\.accessibilityLabel), ["", "", ""])
        XCTAssertEqual(all.filter { $0.type == "section" }.map(\.title), ["Claude", "OpenAI"])

        // Plan badge uses planLabel when present and normalizes max labels.
        let badges = all.filter { $0.type == "badge" }
        XCTAssertTrue(badges.contains { $0.text == "MAX · 20x" })
        XCTAssertTrue(badges.contains { $0.text == "PRO" })
        XCTAssertTrue(badges.contains { $0.text == "ACTIVE" })
        XCTAssertTrue(badges.contains { $0.text == "CACHED" })

        // Cache provenance and refresh warnings from the additive aas JSON contract are visible.
        let refreshWarning = try XCTUnwrap(all.first {
            $0.text == "credential refresh failed: re-login required"
        })
        XCTAssertEqual(refreshWarning.type, "banner")
        XCTAssertEqual(refreshWarning.tone, "warning")

        // Account error rendered as a danger banner.
        let errorNode = try XCTUnwrap(all.first { $0.text == "token expired" })
        XCTAssertEqual(errorNode.type, "banner")
        XCTAssertEqual(errorNode.tone, "danger")

        // resetMs is surfaced beside the percentage (fixture timestamps are
        // in the past → "due").
        XCTAssertTrue(all.contains { node in
            node.id?.hasSuffix("-reset") == true && node.text == "due"
        })
    }

    func testMeterCellsPairIntoTopAlignedColumns() throws {
        let tree = AasUsageAdapter.adapt(fixture)
        let all = flatten(tree)

        // Account "work" has two meters → one two-column row.
        let workRow = try XCTUnwrap(all.first { $0.id?.hasSuffix("work-0-meters-0") == true })
        XCTAssertEqual(workRow.type, "hstack")
        XCTAssertEqual(workRow.alignment, "top")
        XCTAssertEqual(workRow.children?.count, 2)

        // Each cell: window label, large remaining % (severity-colored,
        // baseline-aligned with the reset time), then the bar.
        let cell = try XCTUnwrap(workRow.children?.first)
        XCTAssertEqual(cell.widthFill, true)
        XCTAssertEqual(cell.children?.first?.text, "5h window left")
        let figure = try XCTUnwrap(cell.children?[1])
        XCTAssertEqual(figure.alignment, "baseline")
        XCTAssertEqual(figure.children?.first?.text, "12%")
        XCTAssertEqual(figure.children?.first?.foreground, "warning")
        XCTAssertEqual(figure.children?.first?.size, 19)
        XCTAssertEqual(cell.children?.last?.type, "progress")

        // Account "personal" has a single meter → lone full-width cell.
        let personalRow = try XCTUnwrap(all.first { $0.id?.hasSuffix("personal-1-meters-0") == true })
        XCTAssertEqual(personalRow.children?.count, 1)
    }

    func testRemainingTimeFormatting() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func ms(_ seconds: Double) -> Double { (1_700_000_000 + seconds) * 1000 }

        XCTAssertNil(AasUsageAdapter.remainingTime(untilMs: nil, now: now))
        XCTAssertEqual(AasUsageAdapter.remainingTime(untilMs: ms(-5), now: now), "due")
        XCTAssertEqual(AasUsageAdapter.remainingTime(untilMs: ms(42 * 60), now: now), "42m")
        XCTAssertEqual(
            AasUsageAdapter.remainingTime(untilMs: ms(2 * 3600 + 10 * 60), now: now),
            "2h 10m"
        )
        XCTAssertEqual(AasUsageAdapter.remainingTime(untilMs: ms(2 * 3600), now: now), "2h")
        XCTAssertEqual(
            AasUsageAdapter.remainingTime(untilMs: ms(3 * 86400 + 9 * 3600), now: now),
            "3d 9h"
        )
        XCTAssertEqual(AasUsageAdapter.remainingTime(untilMs: ms(4 * 86400), now: now), "4d")
    }

    func testRepeatedNodesHaveStableUniqueIDs() {
        let tree = AasUsageAdapter.adapt(fixture)
        let ids = flatten(tree).compactMap { $0.id }
        XCTAssertEqual(ids.count, Set(ids).count, "duplicate node ids break SwiftUI identity")

        // Determinism: same input → same ids.
        let secondIDs = flatten(AasUsageAdapter.adapt(fixture)).compactMap { $0.id }
        XCTAssertEqual(ids, secondIDs)
    }

    func testGarbageInputYieldsDangerBanner() {
        let tree = AasUsageAdapter.adapt(Data("not json".utf8))
        XCTAssertEqual(tree.type, "banner")
        XCTAssertEqual(tree.tone, "danger")
    }

    func testEmptyAccountsYieldsEmptyState() throws {
        let tree = AasUsageAdapter.adapt(Data(#"{"accounts": []}"#.utf8))
        let empty = try XCTUnwrap(flatten(tree).first { $0.type == "empty" })
        XCTAssertEqual(empty.title, "No accounts")
        // Nothing to summarize, so no header row at all.
        XCTAssertNil(flatten(tree).first { $0.id == "aas-header" })
    }

    // MARK: - Helpers

    private func flatten(_ node: UINode) -> [UINode] {
        var result = [node]
        for child in (node.children ?? []) + (node.items ?? []) {
            result.append(contentsOf: flatten(child))
        }
        return result
    }
}
