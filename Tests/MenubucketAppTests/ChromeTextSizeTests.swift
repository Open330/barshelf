import XCTest
import MenubucketCore
@testable import MenubucketApp

/// The popup's chrome follows the card text size, a step gentler; the
/// pinned waiting outline fills its card; Weather's default is offered as
/// the person's own only where it has a local name.
final class ChromeTextSizeTests: XCTestCase {
    func testChromeGrowsWithTheCardsButLess() {
        XCTAssertEqual(Typography.chromeScale(nil), 1)
        XCTAssertEqual(Typography.chromeScale(.standard), 1)
        var previous: CGFloat = 1
        for size in [AppPreferences.CardTextSize.large, .extraLarge] {
            let chrome = Typography.chromeScale(size)
            XCTAssertGreaterThan(chrome, previous, "\(size)")
            XCTAssertLessThan(chrome, Typography.cardScale(size), "the chrome stays a step under the cards: \(size)")
            previous = chrome
        }
        // The cap: the header still fits one line at the popup's width.
        XCTAssertLessThanOrEqual(Typography.chromeScale(.extraLarge), 1.3)
    }

    func testPinnedWaitingOutlineFillsItsRoom() {
        XCTAssertEqual(CardSkeleton.lines(filling: 0), 3)
        let xl = RootView.pinnedCardHeight(textSize: .extraLarge, count: 1, popupHeight: 640)
        let standard = RootView.pinnedCardHeight(textSize: .standard, count: 1, popupHeight: 640)
        XCTAssertGreaterThan(
            CardSkeleton.lines(filling: xl * WidgetCardView.waitingFillShare),
            CardSkeleton.lines(filling: standard * WidgetCardView.waitingFillShare)
        )
    }

    /// "Keep 서울" on a Korean Mac; elsewhere the default is named as the
    /// widget's default, not offered as the person's city.
    func testDefaultCityIsLocalOnlyWhereItHasALocalName() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let weather = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/weather/widget.json")))
        XCTAssertFalse(try XCTUnwrap(weather.localization(for: "ko")).placeDisplayDefaults(of: weather).isEmpty)
        XCTAssertTrue(weather.localization(for: "en")?.placeDisplayDefaults(of: weather).isEmpty ?? true)
    }
}
