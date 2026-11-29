import MenubucketCore
import SwiftUI
import XCTest
@testable import MenubucketApp

final class CardTextSizeTests: XCTestCase {
    func testCardScaleAndHalfWidthPolicy() {
        XCTAssertEqual(Typography.cardScale(nil), 1)
        XCTAssertEqual(Typography.cardScale(.standard), 1)
        XCTAssertEqual(Typography.cardScale(.large), 1.25)
        XCTAssertEqual(Typography.cardScale(.extraLarge), 1.5)
        XCTAssertTrue(Typography.allowsHalfWidthCards(.standard))
        XCTAssertTrue(Typography.allowsHalfWidthCards(.large))
        XCTAssertFalse(Typography.allowsHalfWidthCards(.extraLarge))
    }

    func testLargerTextComposesWithCompactDensity() {
        XCTAssertEqual(Typography.widgetScale(.standard, compact: true), 0.85, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.large, compact: true), 1.0625, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.extraLarge, compact: true), 1.275, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.extraLarge, compact: false), 1.5, accuracy: 0.001)
    }

    func testExtraLargeReflowsSmallCardsInPageOrder() {
        let cards = ["S1", "S2", "S3", "M4", "S5"]
        let isHalfWidth: (String) -> Bool = { $0.hasPrefix("S") }
        XCTAssertEqual(RootView.cardRows(cards, textSize: .large, isHalfWidth: isHalfWidth),
                       [["S1", "S2"], ["S3"], ["M4"], ["S5"]])
        XCTAssertEqual(RootView.cardRows(cards, textSize: .extraLarge, isHalfWidth: isHalfWidth),
                       cards.map { [$0] })
    }

    func testPinnedCardsGrowWithoutDisplacingThePage() {
        XCTAssertEqual(RootView.pinnedCardHeight(textSize: .standard, count: 1, popupHeight: 480), 130)
        XCTAssertEqual(RootView.pinnedCardHeight(textSize: .extraLarge, count: 1, popupHeight: 480), 195)
        let twoPinnedHeight = RootView.pinnedCardHeight(textSize: .extraLarge, count: 2, popupHeight: 480)
        XCTAssertGreaterThan(twoPinnedHeight, 130)
        XCTAssertLessThan(2 * twoPinnedHeight, 320)
    }

    @MainActor
    func testReadableInkIsLimitedToCardText() {
        let caption = UINode(type: "text", text: "Mon", role: "caption", foreground: "tertiary")
        let secondary = UINode(type: "text", text: "Context", foreground: "secondary")
        XCTAssertEqual(NodeView.textInk(for: caption, textSize: .standard, contrast: .standard),
                       Fill.cardSecondaryInk(contrast: .standard))
        XCTAssertEqual(NodeView.textInk(for: secondary, textSize: .extraLarge, contrast: .increased),
                       Fill.cardSecondaryInk(contrast: .increased))
        XCTAssertEqual(NodeView.textInk(for: secondary, textSize: nil, contrast: .standard), .secondary)
        XCTAssertEqual(NodeView.textInk(for: caption, textSize: nil, contrast: .standard),
                       nodeColor("tertiary"))
    }

    func testPreferenceRoundTripsAndDefaultsForOlderFiles() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let preferences = AppPreferences(cardTextSize: .extraLarge)
        XCTAssertEqual(try decoder.decode(AppPreferences.self, from: encoder.encode(preferences)), preferences)
        for json in ["{}", #"{"cardTextSize":"unknown","popupHeight":"tall"}"#] {
            let decoded = try decoder.decode(AppPreferences.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.cardTextSize, .standard)
        }
    }
}
